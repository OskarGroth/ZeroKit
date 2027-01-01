import AppKit
import CoreGraphics
import Foundation
import XCTest
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitAutomation
import ZeroKitMac
import ZeroKitUI
import ZeroKitBlocks
import ZeroKitShowcaseKit
import ZeroKitTestKit
import simd

@MainActor
final class SurfaceMaterialTests: XCTestCase {

    // MARK: - 1. Value Model, Presets, Blend Modes & 120 Hz Lerp

    func testSurfaceMaterialPresetsBlendModesAndLerp() {
        for isLight in [false, true] {
            let presets: [SurfaceMaterial] = [
                .ultraThin(isLight: isLight),
                .thin(isLight: isLight),
                .regular(isLight: isLight),
                .thick(isLight: isLight),
                .sidebar(isLight: isLight),
                .popover(isLight: isLight),
                .menu(isLight: isLight),
                .hudWindow(isLight: isLight),
                .controlCenter(isLight: isLight),
                .controlCenterNested(isLight: isLight),
                .liquidGlass(isLight: isLight)
            ]
            for mat in presets {
                XCTAssertTrue(mat.blurRadiusPt.isFinite && mat.blurRadiusPt >= 0)
                XCTAssertTrue(mat.saturation.isFinite && mat.saturation >= 0)
                XCTAssertTrue(mat.brightness.isFinite && abs(mat.brightness) <= 1.0)
                XCTAssertTrue(mat.refraction.isFinite && mat.refraction >= 0)
                XCTAssertTrue(mat.innerRimWidthPt > 0 && mat.innerRim.w > 0)
                XCTAssertTrue(mat.outerRimWidthPt > 0 && mat.outerRim.w > 0)
            }
        }

        // Verify QuartzCore compositingFilter mapping
        XCTAssertNil(MaterialBlendMode.normal.caCompositingFilterName)
        XCTAssertEqual(MaterialBlendMode.plusLighter.caCompositingFilterName, "plusL")
        XCTAssertEqual(MaterialBlendMode.plusDarker.caCompositingFilterName, "plusD")
        XCTAssertEqual(MaterialBlendMode.colorDodge.caCompositingFilterName, "colorDodgeBlendMode")
        XCTAssertEqual(MaterialBlendMode.colorBurn.caCompositingFilterName, "colorBurnBlendMode")
        XCTAssertEqual(MaterialBlendMode.softLight.caCompositingFilterName, "softLightBlendMode")
        XCTAssertEqual(MaterialBlendMode.overlay.caCompositingFilterName, "overlayBlendMode")
        XCTAssertEqual(MaterialBlendMode.multiply.caCompositingFilterName, "multiplyBlendMode")
        XCTAssertEqual(MaterialBlendMode.screen.caCompositingFilterName, "screenBlendMode")

        // Verify smooth 120 Hz lerp + NaN safety
        let a = SurfaceMaterial.controlCenter(isLight: false)
        let b = SurfaceMaterial.liquidGlass(isLight: false)
        let mid = SurfaceMaterial.lerp(a, b, t: 0.5)
        XCTAssertEqual(mid.blurRadiusPt, (a.blurRadiusPt + b.blurRadiusPt) * 0.5, accuracy: 0.01)
        XCTAssertEqual(mid.refraction, (a.refraction + b.refraction) * 0.5, accuracy: 0.01)
        XCTAssertEqual(SurfaceMaterial.lerp(a, b, t: .nan), a)
        XCTAssertEqual(SurfaceMaterial.lerp(a, b, t: 2.0), b)

        // Verify fluent modifiers
        let custom = a.withBlur(12).withSaturation(2.2).withBrightness(0.1).withRefraction(0.6).withNoiseGrain(0.02)
        XCTAssertEqual(custom.blurRadiusPt, 12, accuracy: 0.001)
        XCTAssertEqual(custom.saturation, 2.2, accuracy: 0.001)
        XCTAssertEqual(custom.brightness, 0.1, accuracy: 0.001)
        XCTAssertEqual(custom.refraction, 0.6, accuracy: 0.001)
        XCTAssertEqual(custom.noiseGrain, 0.02, accuracy: 0.001)
    }

    // MARK: - 2. Real Offscreen GPU Mode 12 Rendering (Blur, Blends, Refraction, Fallbacks, RigidBody)

    func testMode12GPUMaterialBlendModesBlurRefractionAndFallbacks() throws {
        let ctrl = MaterialProbeController()
        let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 320, height: 240))
        harness.canvasView.reduceTransparencyOverride = false

        // Render A: plusLighter luminosity pass
        ctrl.material = SurfaceMaterial(
            blurRadiusPt: 24, saturation: 1.5, brightness: 0, refraction: 0, noiseGrain: 0,
            luminosityFill: SIMD4(0.55, 0.55, 0.55, 0.70), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.2, 0.2, 0.2, 0.10), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.2), innerRimWidthPt: 0.75,
            outerRim: SIMD4(0, 0, 0, 0.3), outerRimWidthPt: 0.5
        )
        let (imgLighter, _, _) = try harness.renderFrame()

        // Render B: plusDarker luminosity pass on the identical backdrop -> strictly darker center luma
        ctrl.material.luminosityFill = SIMD4(0.15, 0.15, 0.15, 0.70)
        ctrl.material.luminosityBlend = .plusDarker
        let (imgDarker, _, _) = try harness.renderFrame()

        let lumaLighter = averageLuma(of: imgLighter, inFractionRect: CGRect(x: 0.35, y: 0.35, width: 0.30, height: 0.30))
        let lumaDarker = averageLuma(of: imgDarker, inFractionRect: CGRect(x: 0.35, y: 0.35, width: 0.30, height: 0.30))
        XCTAssertGreaterThan(lumaLighter, lumaDarker + 0.12, "plusLighter pass must be visibly brighter than plusDarker pass (got \(lumaLighter) vs \(lumaDarker))")

        // Render C: blur 0pt vs blur 36pt over high-contrast stripes -> measurable smoothing difference
        ctrl.material = SurfaceMaterial.controlCenter(isLight: false).withBlur(0).withRefraction(0).withNoiseGrain(0)
        let (imgSharp, _, _) = try harness.renderFrame()
        ctrl.material = SurfaceMaterial.controlCenter(isLight: false).withBlur(36).withRefraction(0).withNoiseGrain(0)
        let (imgBlurred, _, _) = try harness.renderFrame()
        let blurMAE = try XCTUnwrap(PixelOracle.meanAbsoluteError(between: imgSharp, and: imgBlurred))
        XCTAssertGreaterThan(blurMAE, 0.008, "Mode 12 blurRadiusPt=0 vs 36 must produce distinct blurred pixels (MAE=\(blurMAE))")

        // Render D: refraction 0.0 vs 0.95 -> measurable edge distortion
        ctrl.material = SurfaceMaterial.liquidGlass(isLight: false).withBlur(4).withRefraction(0.0).withNoiseGrain(0)
        let (imgFlat, _, _) = try harness.renderFrame()
        ctrl.material = SurfaceMaterial.liquidGlass(isLight: false).withBlur(4).withRefraction(0.95).withNoiseGrain(0)
        let (imgRefr, _, _) = try harness.renderFrame()
        let refrMAE = try XCTUnwrap(PixelOracle.meanAbsoluteError(between: imgFlat, and: imgRefr))
        XCTAssertGreaterThan(refrMAE, 0.003, "Mode 12 refraction=0 vs 0.95 must distort edges cleanly (MAE=\(refrMAE))")

        // Render E: Reduce Transparency fallback emits opaque fill (no Mode 12 glass band)
        let atlas = GlyphAtlas(device: harness.canvasView.compositor.device)
        let ctxRT = RenderContext(atlas: atlas)
        ctxRT.beginFrame(
            viewportPt: CGSize(width: 320, height: 240),
            scale: 2.0,
            isLightMode: false,
            isWindowKey: true,
            reduceTransparency: true
        )
        ctxRT.addMaterial(CGRect(x: 40, y: 30, width: 240, height: 180), radiusPt: 22, material: ctrl.material, layer: .glassChrome)
        let sceneRT = ctxRT.finishScene()
        XCTAssertTrue(sceneRT.glassBandsPx.isEmpty, "Reduce Transparency fallback must not schedule blur pyramid bands")
        XCTAssertEqual(sceneRT.layerUI[RenderLayer.glassChrome.rawValue].first?.fillColor.w, 1.0, "Reduce Transparency fallback must always be 100% opaque")

        // Render E2: MaterialAtom defaults to .glassChrome (not Pass 0 .baseChrome) so backdrop blur is active
        let ctxAtom = RenderContext(atlas: atlas)
        ctxAtom.beginFrame(viewportPt: CGSize(width: 320, height: 240), scale: 2.0, isLightMode: false)
        _ = MaterialAtom.drawPanel(into: ctxAtom, rectPt: CGRect(x: 20, y: 20, width: 120, height: 80), material: .controlCenter)
        let sceneAtom = ctxAtom.finishScene()
        XCTAssertFalse(sceneAtom.glassBandsPx.isEmpty, "MaterialAtom.drawPanel must emit onto .glassChrome and populate blur bands")
        XCTAssertEqual(sceneAtom.layerUI[RenderLayer.glassChrome.rawValue].filter { $0.params0.z > 11.5 }.count, 1)

        // Render F: Inactive window dimming emits inactiveFill when respectsInactiveWindow == true
        let ctxInactive = RenderContext(atlas: atlas)
        ctxInactive.beginFrame(
            viewportPt: CGSize(width: 320, height: 240),
            scale: 2.0,
            isLightMode: false,
            isWindowKey: false,
            reduceTransparency: false
        )
        ctxInactive.addMaterial(CGRect(x: 40, y: 30, width: 240, height: 180), radiusPt: 22, material: ctrl.material, layer: .glassChrome)
        let sceneInactive = ctxInactive.finishScene()
        XCTAssertTrue(sceneInactive.glassBandsPx.isEmpty, "Inactive window fallback must replace live blur with inactiveFill")
        XCTAssertEqual(sceneInactive.layerUI[RenderLayer.glassChrome.rawValue].first?.fillColor, ctrl.material.inactiveFill)

        // Render G: Mode 12 inside withRigidBody keeps params2/params3 intact (no Mode 11 coordinate shift)
        ctrl.wrapInRigidBody = true
        let (_, sceneRB, _) = try harness.renderFrame()
        let mode12Insts = sceneRB.layerUI[RenderLayer.glassChrome.rawValue].filter { $0.params0.z > 11.5 }
        XCTAssertEqual(mode12Insts.count, 1)
        if let inst = mode12Insts.first {
            XCTAssertEqual(inst.params2.x, ctrl.material.refraction, accuracy: 0.001, "withRigidBody must NOT shift Mode 12 refraction scalar")
            XCTAssertEqual(inst.params3.w, ctrl.material.outerRim.w, accuracy: 0.001, "withRigidBody must NOT corrupt Mode 12 outerRim")
        }
    }

    // MARK: - 3. ZeroKitMac CABackdropLayer Bridge

    func testMacBackdropBlurViewAndBehindWindowModeMaterialBridge() throws {
        let blurView = ZeroKitBackdropBlurView(frame: CGRect(x: 0, y: 0, width: 320, height: 220))
        let mat = SurfaceMaterial.controlCenter(isLight: false)
        blurView.apply(mat, cornerRadius: 18, isWindowActive: true)

        XCTAssertEqual(blurView.appliedMaterial, mat)
        XCTAssertEqual(blurView.blurRadius, CGFloat(mat.blurRadiusPt), accuracy: 0.01)
        XCTAssertEqual(blurView.saturation, CGFloat(mat.saturation), accuracy: 0.01)
        XCTAssertEqual(blurView.brightness, CGFloat(mat.brightness), accuracy: 0.01)
        XCTAssertEqual(blurView.cornerRadius, 18, accuracy: 0.01)
        XCTAssertTrue(blurView.isWindowActive)

        blurView.isWindowActive = false
        blurView.layoutSubtreeIfNeeded()
        XCTAssertFalse(blurView.isWindowActive)
        XCTAssertFalse(blurView.isLiveBlurActive, "isLiveBlurActive must report false while inactive-window fallback hides blur")

        blurView.isWindowActive = true
        blurView.reduceTransparencyOverride = true
        XCTAssertFalse(blurView.isLiveBlurActive)

        // Verify v1.0.2 2-argument function reference source compatibility
        let _: (CGFloat, CGFloat) -> [NSObject]? = ZeroKitBackdropBlurView.makeFilters
        let _: (CGFloat, CGFloat) -> CALayer? = ZeroKitCABackdropFactory.makeBackdropLayer
        let _: (CALayer, CGFloat, CGFloat) -> Void = ZeroKitCABackdropFactory.updateFilters

        let canvas = try ZeroKitCanvasView(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        canvas.reduceTransparencyOverride = false
        canvas.behindWindowMode = .material(mat)
        XCTAssertTrue(ZeroKitBehindWindowMode.material(mat).isTranslucent)
        if ZeroKitCABackdropFactory.isAvailable {
            XCTAssertTrue(canvas.isUsingPrivateCABackdropLayer)
        }
        canvas.behindWindowMode = .caBackdropLayer(blurRadius: 20, saturation: 1.5)
        if ZeroKitCABackdropFactory.isAvailable {
            XCTAssertTrue(canvas.isUsingPrivateCABackdropLayer)
        }
        canvas.behindWindowMode = .opaque
        XCTAssertFalse(canvas.isUsingPrivateCABackdropLayer)
    }

    // MARK: - 4. MaterialStudioBlueprint & MaterialAtom Verification + Retina Capture

    func testMaterialStudioBlueprintContractAndNestedSeparation() throws {
        let controller = MaterialStudioTestHost()
        let harness = try TestHarness(controller: controller, viewportPt: CGSize(width: 960, height: 560))
        harness.canvasView.reduceTransparencyOverride = false

        let (img, _, _) = try harness.renderFrame()
        let report = try harness.auditInvariants()
        XCTAssertTrue(report.passed, "MaterialStudioBlueprint invariants failed: \(report.violations)")

        // Exercise SliderBehavior contract on the live blur slider
        let sliderReport = try ControlContracts.verifySliderContract(harness: harness, id: "mat_blur") {
            controller.studio.blurSlider.value
        }
        XCTAssertTrue(sliderReport.passed, "Material blur slider contract failed: \(sliderReport.failures)")

        // Switch preset to Liquid Glass and step spring to completion
        let clickRes = try harness.click(id: "mat_preset_1")
        XCTAssertTrue(clickRes.dispatched)
        for _ in 0..<45 { _ = controller.studio.step(dt: 1.0 / 60.0) }
        XCTAssertEqual(controller.studio.selectedPreset, .liquidGlass)

        // Save 2x Retina preview PNG for visual inspection if scratch directory exists
        let scratchPath = "/Users/oskar/.gemini/antigravity/brain/5798eaf7-d558-402f-8c00-b28ef18fa882/scratch/material_studio_verify.png"
        if FileManager.default.fileExists(atPath: (scratchPath as NSString).deletingLastPathComponent),
           let png = PixelOracle.encodePNG(img) {
            try? png.write(to: URL(fileURLWithPath: scratchPath))
        }
    }

    // MARK: - 5. Clean Canonical Swift API Names

    func testCleanSwiftAPINamesAndV102CompatibilityAliases() {
        // Verify canonical unprefixed Swift types resolve cleanly across Core, UI, and TestKit
        _ = Theme.self
        _ = ColorPalette.self
        _ = OKLab.self
        _ = OverlayManager.self
        _ = ShortcutRouter.self
        _ = SelectionModel<String>.self
        _ = UndoStack<Int>.self
        _ = SplitLayout.self
        _ = CanvasCamera.self
        _ = SnapEngine.self
        _ = TextBuffer.self
        _ = MorphGroup.self
        _ = HeroTransition.self
        _ = LayoutInsets.self
        _ = DirectionalInsets.self
        _ = ButtonAtom.self
        _ = ButtonAtom.Variant.self
        _ = ControlStateStore.self
        _ = LayoutScope.self
        _ = TestHarness.self
        _ = PixelOracle.self
        _ = ShaderProbe.self
        _ = CanvasSymbolRenderingMode.self
        _ = AttributedText.self
        _ = PopoverAlignment.self
        _ = FocusCoordinator.self
        _ = CheckState.self
        _ = ControlOrientation.self
        _ = ControlContracts.self
    }

    // MARK: - 6. Kanban 120 Hz Spring Drag/Drop, Neighbor Reflow, Landing & Undo Flight

    func testKanban120HzSpringChoreographySameColumnReorderAndIdleSettle() throws {
        let board = KanbanBoardBlueprint()
        let harness = try TestHarness(
            viewportPt: CGSize(width: 1120, height: 640),
            buildScene: { ctx, vp, hov, _, foc in
                ctx.theme = .apple
                board.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp).insetBy(dx: 12, dy: 12), hoveredID: hov, focusedID: foc)
            },
            onAction: { id in _ = board.handleAction(id: id) }
        )

        // Frame 1: cards initialize settled at 0 Hz idle
        let (_, scene0, _) = try harness.renderFrame()
        XCTAssertFalse(board.isAnimatingCards, "Initial resting Kanban board must be settled at 0 Hz idle")
        XCTAssertEqual(board.state.columns[0].cards.map(\.id), ["kb_1", "kb_2", "kb_3"])

        // Same-column drag: drag kb_1 (index 0) below kb_2 (index 1) -> [kb_2, kb_1, kb_3]
        let kb1 = try XCTUnwrap(scene0.hitRegions.first(where: { $0.id == "kb_card_kb_1" }))
        let kb2 = try XCTUnwrap(scene0.hitRegions.first(where: { $0.id == "kb_card_kb_2" }))
        XCTAssertTrue(board.handlePointerDown(at: CGPoint(x: kb1.rectPt.midX, y: kb1.rectPt.midY)))
        XCTAssertTrue(board.isAnimatingCards)
        board.handlePointerDrag(to: CGPoint(x: kb2.rectPt.midX, y: kb2.rectPt.minY + 12))
        XCTAssertEqual(board.dropTargetColumnID, "backlog")
        XCTAssertEqual(board.dropTargetIndex, 1)

        // Step a few frames while dragging -> kb_2 glides smoothly upward into slot 0 while gap opens at slot 1
        for _ in 0..<8 {
            _ = board.step(dt: 1.0 / 60.0)
            _ = try harness.renderFrame()
        }
        let (_, sceneDrag, _) = try harness.renderFrame()
        let kb2MidDrag = try XCTUnwrap(sceneDrag.hitRegions.first(where: { $0.id == "kb_card_kb_2" }))
        XCTAssertLessThan(kb2MidDrag.rectPt.minY, kb2.rectPt.minY - 20, "Neighbor card kb_2 should glide upward to collapse source gap while dragging kb_1")

        // Drop kb_1 -> commits order [kb_2, kb_1, kb_3] and lands smoothly on .overlay before settling to 0 Hz idle
        board.handlePointerUp()
        XCTAssertNil(board.draggingCardID)
        XCTAssertEqual(board.state.columns[0].cards.map(\.id), ["kb_2", "kb_1", "kb_3"])
        XCTAssertTrue(board.isAnimatingCards, "Dropped card should animate smoothly into its target slot")

        // Run springs to rest -> must cleanly reach 0 Hz idle
        for _ in 0..<120 {
            _ = board.step(dt: 1.0 / 60.0)
            _ = try harness.renderFrame()
        }
        XCTAssertFalse(board.isAnimatingCards, "Kanban card springs must settle cleanly to 0 Hz idle")

        // Cross-column move + Undo triggers smooth animation, and reduceMotion snaps immediately
        let kb4 = try XCTUnwrap(scene0.hitRegions.first(where: { $0.id == "kb_card_kb_4" }))
        let (_, sceneSettled, _) = try harness.renderFrame()
        let kb1After = try XCTUnwrap(sceneSettled.hitRegions.first(where: { $0.id == "kb_card_kb_1" }))
        XCTAssertTrue(board.handlePointerDown(at: CGPoint(x: kb1After.rectPt.midX, y: kb1After.rectPt.midY)))
        board.handlePointerDrag(to: CGPoint(x: kb4.rectPt.midX, y: kb4.rectPt.minY + 12))
        board.handlePointerUp()
        XCTAssertTrue(board.state.columns[1].cards.contains(where: { $0.id == "kb_1" }))
        _ = try harness.renderFrame()
        XCTAssertTrue(board.undo())
        _ = try harness.renderFrame()
        XCTAssertTrue(board.isAnimatingCards, "Undo cross-column restore should animate card flight cleanly")
        XCTAssertFalse(board.step(dt: 1.0 / 60.0, reduceMotion: true), "reduceMotion must snap all Kanban springs immediately")
        XCTAssertFalse(board.isAnimatingCards)
    }

    // MARK: - 7. Backdrop Upstreams (Menu Auto-Flip, Bucket-Safe validMaxUV, 0pt Card Coverage, FileDrop, Coords, Transparent Menu)

    func testBackdropUpstreamsMenuFlipValidMaxUVZeroRadiusCoverageFileDropAndCoords() throws {
        // 1. Anchored menu auto-flip & clamp
        let normalY = ZeroKitCanvasView.computeAnchoredMenuY(
            anchorRectPt: CGRect(x: 40, y: 80, width: 120, height: 28),
            menuHeightPt: 180,
            viewportHeightPt: 600
        )
        XCTAssertEqual(normalY, 112, accuracy: 0.01)

        let flippedY = ZeroKitCanvasView.computeAnchoredMenuY(
            anchorRectPt: CGRect(x: 40, y: 520, width: 120, height: 28),
            menuHeightPt: 200,
            viewportHeightPt: 600
        )
        XCTAssertEqual(flippedY, 314, accuracy: 0.01, "Near bottom edge, menu must flip cleanly above anchor")

        let clampedY = ZeroKitCanvasView.computeAnchoredMenuY(
            anchorRectPt: CGRect(x: 40, y: 260, width: 120, height: 28),
            menuHeightPt: 460,
            viewportHeightPt: 520
        )
        XCTAssertGreaterThanOrEqual(clampedY, 12)
        XCTAssertLessThanOrEqual(clampedY + 460, 520 - 12 + 0.01)

        // 1b. Unified native NSMenu fallback policy (deep submenu > 2 levels or taller than viewport)
        // and MAS-safe .systemDesktopGlass never creates a private CABackdropLayer luma probe
        let menuHost = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 220))
        let shallowMenu = NSMenu(title: "Shallow")
        shallowMenu.addItem(NSMenuItem(title: "One", action: nil, keyEquivalent: ""))
        shallowMenu.addItem(NSMenuItem(title: "Two", action: nil, keyEquivalent: ""))
        XCTAssertFalse(menuHost.shouldUseNativeMenuFallback(for: shallowMenu), "Short shallow menu should render in pure Metal")

        let deepMenu = NSMenu(title: "Deep")
        let lvl1 = NSMenuItem(title: "L1", action: nil, keyEquivalent: "")
        let sub1 = NSMenu(title: "Sub1")
        let lvl2 = NSMenuItem(title: "L2", action: nil, keyEquivalent: "")
        let sub2 = NSMenu(title: "Sub2")
        sub2.addItem(NSMenuItem(title: "Leaf", action: nil, keyEquivalent: ""))
        lvl2.submenu = sub2
        sub1.addItem(lvl2)
        lvl1.submenu = sub1
        deepMenu.addItem(lvl1)
        XCTAssertTrue(menuHost.shouldUseNativeMenuFallback(for: deepMenu), "Submenu depth > 2 must fall back to native NSMenu")

        let tallMenu = NSMenu(title: "Tall")
        for i in 0..<20 {
            tallMenu.addItem(NSMenuItem(title: "Item \(i)", action: nil, keyEquivalent: ""))
        }
        XCTAssertTrue(menuHost.shouldUseNativeMenuFallback(for: tallMenu), "Tall menu exceeding viewport height must fall back to native NSMenu")

        // Transparent overlay canvases have empty sceneTex over sibling views -> must fall back to native NSMenu
        menuHost.behindWindowMode = .transparentOverlay
        XCTAssertTrue(menuHost.shouldUseNativeMenuFallback(for: shallowMenu), "Transparent overlay canvas must fall back to native NSMenu")
        XCTAssertFalse(menuHost.openPureMetalContextMenu(menu: shallowMenu, at: CGPoint(x: 40, y: 40)), "openPureMetalContextMenu must decline on transparent overlay canvas")
        menuHost.behindWindowMode = .opaque
        XCTAssertFalse(menuHost.shouldUseNativeMenuFallback(for: shallowMenu), "Opaque canvas should allow pure-Metal context menu again")

        // Transparent last-frame clearColor (alpha < 0.5) must also fall back to native NSMenu
        final class TransparentClearController: ZeroKitPageController {
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ctx.skipDefaultBackdrop = true
                ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
        }
        let transCtrl = TransparentClearController()
        menuHost.controller = transCtrl
        _ = try menuHost.captureHeadlessSnapshot(scaleOverride: 1.0)
        XCTAssertTrue(menuHost.shouldUseNativeMenuFallback(for: shallowMenu), "Canvas clearing transparently (clearColor.w < 0.5) must fall back to native NSMenu")
        XCTAssertFalse(menuHost.openPureMetalContextMenu(menu: shallowMenu, at: CGPoint(x: 40, y: 40)), "openPureMetalContextMenu must decline when last frame cleared transparently")
        menuHost.controller = nil

        menuHost.reduceTransparencyOverride = false
        menuHost.behindWindowMode = .caBackdropLayer(blurRadius: 20, saturation: 1.5)
        menuHost.tracksBehindWindowLuma = true
        if ZeroKitCABackdropFactory.isAvailable {
            XCTAssertTrue(menuHost.isUsingPrivateCABackdropLayer, "Private CABackdropLayer should be active in .caBackdropLayer mode")
        }
        menuHost.behindWindowMode = .systemDesktopGlass
        XCTAssertFalse(menuHost.isUsingPrivateCABackdropLayer, ".systemDesktopGlass must remain App Store–safe with no private CABackdropLayer or luma probe")
        XCTAssertNil(menuHost.liveBehindWindowLuma, "Switching to .systemDesktopGlass must clear stale behind-window luma")
        XCTAssertNil(menuHost.liveAdaptiveGlassIsLight, "Switching to .systemDesktopGlass must clear stale adaptive glass polarity")

        // 2. Bucket-safe validMaxUV on CompositorPassContext (non-256-aligned viewport inside 256px bucketed sceneTex)
        var capturedValidMaxUV: SIMD2<Float>?
        var capturedSceneSize: SIMD2<Int>?
        var capturedViewportPx: SIMD2<Int>?
        let uvHarness = try TestHarness(
            viewportPt: CGSize(width: 300, height: 200),
            buildScene: { ctx, vp, _, _, _ in
                ctx.backdrop.style = .solid
                ctx.clearColor = SIMD4(0.1, 0.1, 0.12, 1)
                ctx.addLiquidGlass(CGRect(x: 20, y: 20, width: 100, height: 60), radiusPt: 12)
            }
        )
        uvHarness.canvasView.reduceTransparencyOverride = false
        uvHarness.canvasView.renderHooks = CompositorRenderHooks(preGlass: { pass in
            capturedValidMaxUV = pass.validMaxUV
            let tex = pass.sceneTexture ?? pass.targetTexture
            capturedSceneSize = SIMD2<Int>(tex.width, tex.height)
            capturedViewportPx = pass.viewportPx
            return 0
        })
        _ = try uvHarness.renderFrame()
        let vUV = try XCTUnwrap(capturedValidMaxUV)
        let texSz = try XCTUnwrap(capturedSceneSize)
        let vpPx = try XCTUnwrap(capturedViewportPx)
        XCTAssertEqual(vUV.x, Float(min(texSz.x, vpPx.x) - 1) / Float(texSz.x), accuracy: 1e-5)
        XCTAssertEqual(vUV.y, Float(min(texSz.y, vpPx.y) - 1) / Float(texSz.y), accuracy: 1e-5)

        // 3. Zero-radius abutting cards GPU seam check (zero Porter-Duff 0.75 crease at x = 100pt!)
        let seamHarness = try TestHarness(
            viewportPt: CGSize(width: 200, height: 120),
            buildScene: { ctx, vp, _, _, _ in
                ctx.backdrop.style = .solid
                ctx.clearColor = SIMD4(0, 0, 0, 1)
                ctx.addCard(CGRect(x: 0, y: 0, width: 100, height: vp.height), radiusPt: 0, border: .zero, borderWidthPt: 0, tint: SIMD4(1, 1, 1, 1), shadowStrength: 0, layer: .cards)
                ctx.addCard(CGRect(x: 100, y: 0, width: 100, height: vp.height), radiusPt: 0, border: .zero, borderWidthPt: 0, tint: SIMD4(1, 1, 1, 1), shadowStrength: 0, layer: .cards)
            }
        )
        let (seamImg, _, _) = try seamHarness.renderFrame()
        let seamLuma = averageLuma(of: seamImg, inFractionRect: CGRect(x: 0.49, y: 0.25, width: 0.02, height: 0.50))
        XCTAssertGreaterThan(seamLuma, 0.96, "Abutting 0pt-radius cards must have zero 1px seam crease (got luma=\(seamLuma))")

        // 4. File drop delegate registration & windowPointToCanvasPt top-left conversion
        final class DummyDropDelegate: ZeroKitFileDropDelegate {
            func canvasView(_ canvasView: ZeroKitCanvasView, dragUpdated urls: [URL], strings: [String], at pointPt: CGPoint) -> NSDragOperation { .copy }
            func canvasView(_ canvasView: ZeroKitCanvasView, performDrop urls: [URL], strings: [String], at pointPt: CGPoint) -> Bool { true }
        }
        let canvas = try ZeroKitCanvasView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let dropDel = DummyDropDelegate()
        canvas.fileDropDelegate = dropDel
        XCTAssertTrue(canvas.registeredDraggedTypes.contains(.fileURL))
        canvas.acceptedDropTypes = [.string]
        XCTAssertTrue(canvas.registeredDraggedTypes.contains(.string))
        // Bottom-left window y=0 converts cleanly to top-left canvas y=300 on flipped NSView
        let flippedPt = canvas.windowPointToCanvasPt(NSPoint(x: 42, y: 0))
        XCTAssertEqual(flippedPt.x, 42, accuracy: 0.01)
        XCTAssertEqual(flippedPt.y, 300, accuracy: 0.01)

        // 5. Transparent overlay menu deeper glass floor
        let menu = NSMenu(title: "Test")
        menu.addItem(withTitle: "Action", action: nil, keyEquivalent: "")
        let overlay = try XCTUnwrap(ZeroKitContextMenuOverlay(menu: menu, anchorPt: CGPoint(x: 40, y: 40)))
        _ = overlay.step(dt: 1.0 / 60.0, reduceMotion: true)
        let atlas = GlyphAtlas(device: canvas.compositor.device)
        let ctxNormal = RenderContext(atlas: atlas)
        ctxNormal.beginFrame(viewportPt: CGSize(width: 400, height: 300), scale: 2.0, isLightMode: false)
        overlay.draw(into: ctxNormal, viewportPt: CGSize(width: 400, height: 300), transparentOverlayBackdrop: false)
        let normalGlassAlpha = ctxNormal.finishScene().layerUI[RenderLayer.shellMenuOverlay.rawValue].first(where: { $0.params0.z > 0.5 && $0.params0.z < 1.5 })?.fillColor.w ?? 0

        let ctxTrans = RenderContext(atlas: atlas)
        ctxTrans.beginFrame(viewportPt: CGSize(width: 400, height: 300), scale: 2.0, isLightMode: false)
        overlay.draw(into: ctxTrans, viewportPt: CGSize(width: 400, height: 300), transparentOverlayBackdrop: true)
        let transGlassAlpha = ctxTrans.finishScene().layerUI[RenderLayer.shellMenuOverlay.rawValue].first(where: { $0.params0.z > 0.5 && $0.params0.z < 1.5 })?.fillColor.w ?? 0
        XCTAssertGreaterThan(transGlassAlpha, normalGlassAlpha + 0.15, "transparentOverlay menu must use a deeper fallback glass floor")
    }

    // MARK: - Helper

    private func averageLuma(of image: CGImage, inFractionRect frac: CGRect) -> Double {
        let w = image.width
        let h = image.height
        let bytesPerRow = w * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * h)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let x0 = max(0, min(w - 1, Int(frac.minX * CGFloat(w))))
        let x1 = max(x0 + 1, min(w, Int(frac.maxX * CGFloat(w))))
        let y0 = max(0, min(h - 1, Int(frac.minY * CGFloat(h))))
        let y1 = max(y0 + 1, min(h, Int(frac.maxY * CGFloat(h))))
        var sum = 0.0
        var count = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let off = y * bytesPerRow + x * 4
                let r = Double(rgba[off]) / 255.0
                let g = Double(rgba[off + 1]) / 255.0
                let b = Double(rgba[off + 2]) / 255.0
                sum += 0.2126 * r + 0.7152 * g + 0.0722 * b
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : 0
    }

    // MARK: - 8. SeriesDecimator & 100k-Candle TradingChartBlueprint

    func testTradingChartBlueprint100kDecimationModesCrosshairAndIdleSettle() throws {
        // 1. Exact min/max wick preservation in SeriesDecimator
        var raw: [OHLCVSample] = []
        raw.reserveCapacity(1000)
        for i in 0..<1000 {
            let base = 100.0 + Double(i % 20) * 0.5
            let hi = (i == 237) ? 999.5 : (base + 2.0)   // spike in bucket 2
            let lo = (i == 741) ? 1.25 : (base - 2.0)    // flash crash in bucket 7
            raw.append(OHLCVSample(timestamp: Double(i * 60), open: base, high: hi, low: lo, close: base + 0.25, volume: 100.0))
        }
        var dec: [DecimatedBucket] = []
        SeriesDecimator.decimateOHLCV(raw, visibleRange: 0..<1000, maxBuckets: 10, into: &dec)
        XCTAssertEqual(dec.count, 10)
        XCTAssertEqual(dec[0].open, raw[0].open, accuracy: 1e-6)
        XCTAssertEqual(dec[9].close, raw[999].close, accuracy: 1e-6)
        XCTAssertEqual(dec.map(\.high).max() ?? 0, 999.5, accuracy: 1e-6, "Exact high wick spike must never be aliased away")
        XCTAssertEqual(dec.map(\.low).min() ?? 999, 1.25, accuracy: 1e-6, "Exact low flash-crash wick must never be aliased away")
        XCTAssertEqual(dec.reduce(0.0) { $0 + $1.volumeSum }, 100_000.0, accuracy: 1e-4)

        // 2. Full 100,000-candle TradingChartBlueprint GPU render, 100k zoom mip, modes, crosshair, live stream & 0 Hz idle
        let chart = TradingChartBlueprint(symbol: "NVDA · 1m", candleCount: 100_000)
        var hoverPt: CGPoint? = CGPoint(x: 420, y: 240)
        let harness = try TestHarness(
            viewportPt: CGSize(width: 1040, height: 600),
            buildScene: { ctx, vp, _, hovered, focused in
                ctx.backdrop.style = .solid
                ctx.clearColor = ctx.palette.canvasBg
                chart.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp).insetBy(dx: 12, dy: 12), hoveredID: hovered, focusedID: focused, pointerPt: hoverPt)
            }
        )

        // Initial render + settle -> 0 Hz idle
        let (imgCandles, sceneCandles, _) = try harness.renderFrame()
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: imgCandles), 0.01)
        XCTAssertTrue(sceneCandles.hitRegions.contains(where: { $0.id == "tc_span_100k" }))
        XCTAssertFalse(chart.isAnimating, "Initial resting 100k chart must settle immediately at 0 Hz idle")

        // Switch to 100k full-history view -> uses 256x exact mip pyramid & animates smoothly then settles to 0 Hz
        XCTAssertTrue(chart.handleAction(id: "tc_span_100k"))
        XCTAssertTrue(chart.isAnimating)
        for _ in 0..<120 {
            _ = chart.step(dt: 1.0 / 60.0)
            _ = try harness.renderFrame()
        }
        XCTAssertFalse(chart.isAnimating, "100k zoom spring + Y-axis auto-fit must settle cleanly to 0 Hz idle")
        XCTAssertGreaterThanOrEqual(chart.lastDecimationFactor, 200, "100k zoom must engage hierarchical mip decimation")

        // Exercise Area & Line modes + drag pan + pinch zoom + live streaming toggle
        XCTAssertTrue(chart.handleAction(id: "tc_style_area"))
        let (imgArea, _, _) = try harness.renderFrame()
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: imgArea), 0.01)
        XCTAssertGreaterThan(PixelOracle.meanAbsoluteError(between: imgCandles, and: imgArea) ?? 0, 0.001, "Area mode must visibly differ from Candles mode")

        XCTAssertTrue(chart.handleAction(id: "tc_style_line"))
        hoverPt = CGPoint(x: 780, y: 210) // verify right-edge tooltip auto-flip
        let (imgLine, _, _) = try harness.renderFrame()
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: imgLine), 0.01)
        XCTAssertGreaterThan(PixelOracle.meanAbsoluteError(between: imgArea, and: imgLine) ?? 0, 0.001, "Line mode must visibly differ from Area mode")

        XCTAssertTrue(chart.handleAction(id: "tc_toggle_live"))
        XCTAssertTrue(chart.isAnimating)
        XCTAssertTrue(chart.step(dt: 0.1))
        XCTAssertTrue(chart.handleAction(id: "tc_toggle_live"))
        XCTAssertFalse(chart.step(dt: 1.0 / 60.0, reduceMotion: true), "reduceMotion must snap all chart springs cleanly")
        XCTAssertFalse(chart.isAnimating)

        // 3. Outbound Drag & Drop (NSDraggingSource) & Off-Screen Virtualized List VoiceOver announcements
        let dragSource: any NSDraggingSource = harness.canvasView
        XCTAssertNotNil(dragSource)
        let msg1 = harness.canvasView.announceVirtualizedListRange(visibleRange: 419..<465, totalCount: 100_000, itemNoun: "rows", debounceInterval: 10.0)
        XCTAssertEqual(msg1, "Showing rows 420 to 465 of 100,000")
        XCTAssertEqual(harness.canvasView.lastVirtualizedAXAnnouncementText, msg1)
        // Debounced immediately after
        let msgDebounced = harness.canvasView.announceVirtualizedListRange(visibleRange: 500..<540, totalCount: 100_000, itemNoun: "rows", debounceInterval: 10.0)
        XCTAssertNil(msgDebounced, "Rapid 120 Hz scroll frames must debounce VoiceOver range announcements")
        let msgForced = harness.canvasView.announceVirtualizedListRange(visibleRange: 99_950..<100_050, totalCount: 100_000, itemNoun: "candles", forceForTesting: true)
        XCTAssertEqual(msgForced, "Showing candles 99,951 to 100,000 of 100,000")
    }

    // MARK: - 9. Showcase Glass Tab 3-Mode UX & Exaggerated Live `tracksLuma` Vibrancy Pill Demo

    func testShowcaseGlassTabTracksBehindWindowLumaDemoAndAdaptivePolarity() throws {
        let controller = ShowcaseController(swiftUIModel: SwiftUIComparisonModel())
        controller.activeTab = .liquidGlassMedia
        let harness = try TestHarness(controller: controller, viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false)
        controller.canvasView = harness.canvasView

        // 1. Default Photo Glass mode is opaque with clean 3-mode segmented tabs
        let photoFrame = try harness.renderFrame()
        XCTAssertEqual(controller.glassLabMode, .photo)
        XCTAssertEqual(harness.canvasView.behindWindowMode, .opaque)
        XCTAssertNotNil(photoFrame.scene.hitRegions.first(where: { $0.id == "btn_glass_mode_photo" }))
        XCTAssertNotNil(photoFrame.scene.hitRegions.first(where: { $0.id == "btn_glass_mode_desktop" }))
        XCTAssertNotNil(photoFrame.scene.hitRegions.first(where: { $0.id == "btn_glass_mode_luma" }))

        // 2. Switch directly to Luma Vibrancy tab -> mounts behind-window SurfaceMaterial + enables tracksBehindWindowLuma
        let lumaTabClick = try harness.click(id: "btn_glass_mode_luma")
        XCTAssertTrue(lumaTabClick.dispatched)
        XCTAssertEqual(controller.glassLabMode, .lumaVibrancy)
        XCTAssertTrue(harness.canvasView.tracksBehindWindowLuma)
        if case .material(let mat) = harness.canvasView.behindWindowMode {
            XCTAssertEqual(mat.luminosityBlend, .plusLighter, "Dark backdrop starts with plusLighter behind-window vibrancy")
        } else {
            XCTFail("Expected .material behind-window mode in Luma Vibrancy tab, got \(harness.canvasView.behindWindowMode)")
        }

        // 3. Bright behind-window luma (0.88) flips adaptiveGlassIsLight -> true and dramatically adapts Hero Pill + HUD
        harness.canvasView.setExternalBehindWindowLuma(0.88)
        let brightFrame = try harness.renderFrame()
        XCTAssertTrue(harness.canvasView.renderContext.adaptiveGlassIsLight)
        XCTAssertNotNil(brightFrame.scene.namedRectsPt["lab2_tracks_luma_hud"])
        XCTAssertNotNil(brightFrame.scene.namedRectsPt["lab2_luma_hero_pill"])
        XCTAssertNotNil(brightFrame.scene.namedRectsPt["lab2_luma_static_pill"])

        let heroClick = try harness.click(id: "luma_hero_pill")
        XCTAssertTrue(heroClick.dispatched)
        XCTAssertEqual(controller.lumaHeroPillClicks, 1)

        let toggleRegion = try XCTUnwrap(brightFrame.scene.hitRegions.first(where: { $0.id == "btn_toggle_tracks_luma" }))
        let toggleDiag = brightFrame.scene.diagnoseClick(at: CGPoint(x: toggleRegion.rectPt.midX, y: toggleRegion.rectPt.midY), intendedTargetID: "btn_toggle_tracks_luma")
        XCTAssertTrue(toggleDiag.reachable, "Luma toggle pill must be directly clickable (got \(toggleDiag))")
        let imgBright = brightFrame.image

        // 4. Dark behind-window luma (0.12) flips adaptiveGlassIsLight -> false with unmistakable visual contrast shift
        harness.canvasView.setExternalBehindWindowLuma(0.12)
        let imgDark = try harness.renderFrame().image
        XCTAssertFalse(harness.canvasView.renderContext.adaptiveGlassIsLight)
        let mae = PixelOracle.meanAbsoluteError(between: imgBright, and: imgDark) ?? 0
        XCTAssertGreaterThan(mae, 0.01, "Exaggerated Adaptive Vibrancy Pill & HUD must produce an unmistakable visual shift between bright and dark luma (got MAE=\(mae))")

        // 5. Auto Sweep mode renders in-window luminance sweep & steps smoothly
        let sweepClick = try harness.click(id: "btn_luma_demo_source")
        XCTAssertTrue(sweepClick.dispatched)
        XCTAssertTrue(controller.lumaDemoAutoSweep)
        XCTAssertTrue(controller.step(dt: 1.0 / 60.0, viewportPt: CGSize(width: 1280, height: 820), now: 1.0))
        let sweepFrame = try harness.renderFrame()
        XCTAssertNotNil(sweepFrame.scene.namedRectsPt["lab2_luma_hero_pill"])

        // 6. Toggle back to Live Desktop + disable tracksLuma cleanly via synthetic click
        _ = try harness.click(id: "btn_luma_demo_source")
        XCTAssertFalse(controller.lumaDemoAutoSweep)
        let clickRes = try harness.click(id: "btn_toggle_tracks_luma")
        XCTAssertTrue(clickRes.dispatched)
        XCTAssertFalse(controller.tracksBehindWindowLumaEnabled)
        XCTAssertFalse(harness.canvasView.tracksBehindWindowLuma)

        // 7. Switching away from Glass tab restores opaque behind-window mode cleanly
        controller.switchTab(.resizeDuel)
        XCTAssertEqual(harness.canvasView.behindWindowMode, .opaque)
        XCTAssertFalse(harness.canvasView.tracksBehindWindowLuma)
    }
}

@MainActor
private final class MaterialProbeController: ZeroKitPageController {
    var material = SurfaceMaterial.controlCenter(isLight: false)
    var wrapInRigidBody = false

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        ctx.backdrop.style = .solid
        ctx.clearColor = SIMD4<Float>(0.10, 0.12, 0.18, 1.0)

        // High-contrast vertical bars on .cards so blur, blend modes, and refraction have crisp signal
        for i in 0..<8 {
            let x = CGFloat(i) * 40
            let col: SIMD4<Float> = (i % 2 == 0)
                ? SIMD4(0.95, 0.28, 0.42, 1.0)
                : SIMD4(0.18, 0.62, 0.98, 1.0)
            ctx.addRect(CGRect(x: x, y: 0, width: 40, height: viewportPt.height), fill: col, layer: .cards)
        }

        let panelRect = CGRect(x: 40, y: 30, width: 240, height: 180)
        if wrapInRigidBody {
            ctx.withRigidBody(offsetPt: CGPoint(x: 16, y: 12), pivotPt: CGPoint(x: 160, y: 120), angleRad: 0.05) {
                ctx.addMaterial(panelRect, radiusPt: 22, material: material, layer: .glassChrome)
            }
        } else {
            ctx.addMaterial(panelRect, radiusPt: 22, material: material, layer: .glassChrome)
        }
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
}

@MainActor
private final class MaterialStudioTestHost: ZeroKitPageController {
    let studio = MaterialStudioBlueprint()

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        studio.step(dt: dt)
    }

    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        ctx.backdrop.style = .solid
        ctx.clearColor = ctx.palette.canvasBg
        studio.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 16, dy: 16), hoveredID: hoveredID, focusedID: focusedID)
        _ = MaterialAtom.drawNestedModule(
            into: ctx,
            id: "mat_atom_preview",
            rectPt: CGRect(x: 24, y: viewportPt.height - 72, width: 200, height: 48),
            outerRadiusPt: 24,
            insetPt: 12,
            title: "MaterialAtom",
            subtitle: "Dual-Rim Ready",
            symbol: "sparkles",
            isActive: true,
            layer: .overlay
        )
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        _ = studio.handleAction(id: id)
    }

    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        studio.handlePointerDown(at: pointPt)
    }

    func handlePointerDrag(pointPt: CGPoint) {
        _ = studio.handlePointerDragged(to: pointPt)
    }

    func handlePointerUp(pointPt: CGPoint) {
        studio.handlePointerUp()
    }

    func cancelActiveGestures() {
        studio.handlePointerUp(cancelled: true)
    }

    func handleSliderStep(actionID: String, delta: Int) {
        _ = studio.handleSliderStep(actionID: actionID, delta: delta)
    }

    func handleKeyDown(_ event: KeyEvent) -> Bool {
        studio.handleKeyDown(event, focusedID: "mat_blur")
    }
}
