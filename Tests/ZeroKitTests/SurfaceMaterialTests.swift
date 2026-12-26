import AppKit
import CoreGraphics
import Foundation
import XCTest
import ZeroKitCore
import ZeroKitMac
import ZeroKitRecipes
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

    // MARK: - 5. Clean Swift API Naming & v1.0.2 Compatibility Aliases

    func testCleanSwiftAPINamesAndV102CompatibilityAliases() {
        XCTAssertTrue(Theme.self == ZeroKitTheme.self)
        XCTAssertTrue(ColorPalette.self == ZeroKitPalette.self)
        XCTAssertTrue(OKLab.self == ZeroKitOKLab.self)
        XCTAssertTrue(OverlayManager.self == ZeroKitOverlayManager.self)
        XCTAssertTrue(ShortcutRouter.self == ZeroKitShortcutRouter.self)
        XCTAssertTrue(SelectionModel<String>.self == ZeroKitSelectionModel<String>.self)
        XCTAssertTrue(UndoStack<Int>.self == ZeroKitUndoStack<Int>.self)
        XCTAssertTrue(SplitLayout.self == ZeroKitSplitLayout.self)
        XCTAssertTrue(CanvasCamera.self == ZeroKitCanvasCamera.self)
        XCTAssertTrue(SnapEngine.self == ZeroKitSnapEngine.self)
        XCTAssertTrue(TextBuffer.self == ZeroKitTextBuffer.self)
        XCTAssertTrue(MorphGroup.self == ZeroKitMorphGroup.self)
        XCTAssertTrue(HeroTransition.self == ZeroKitHeroTransition.self)
        XCTAssertTrue(LayoutInsets.self == ZKEdgeInsets.self)
        XCTAssertTrue(DirectionalInsets.self == ZeroKitEdgeInsets.self)
        XCTAssertTrue(Components.self == ZeroKitComponents.self)
        XCTAssertTrue(ButtonVariant.self == ZKButtonVariant.self)
        XCTAssertTrue(ControlStateStore.self == ZeroKitControlStateStore.self)
        XCTAssertTrue(TestHarness.self == ZeroKitTestHarness.self)
        XCTAssertTrue(PixelOracle.self == ZeroKitPixelOracle.self)
        XCTAssertTrue(ShaderProbe.self == ZeroKitShaderProbe.self)
        XCTAssertTrue(CanvasSymbolRenderingMode.self == ZeroKitSymbolRenderingMode.self)
        XCTAssertTrue(AttributedText.self == ZeroKitAttributedText.self)
        XCTAssertTrue(PopoverAlignment.self == ZeroKitPopoverAlignment.self)
        XCTAssertTrue(FocusCoordinator.self == ZeroKitFocusCoordinator.self)
        XCTAssertTrue(CheckState.self == ZeroKitCheckState.self)
        XCTAssertTrue(ControlOrientation.self == ZeroKitOrientation.self)
        XCTAssertTrue(ControlContracts.self == ZeroKitControlContracts.self)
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
        ctx.backdrop.style = BackdropStyle.solid.rawValue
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
        ctx.backdrop.style = BackdropStyle.solid.rawValue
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

    func handleSliderStep(actionID: String, delta: Int) {
        _ = studio.handleSliderStep(actionID: actionID, delta: delta)
    }

    func handleKeyDown(_ event: KeyEvent) -> Bool {
        studio.handleKeyDown(event, focusedID: "mat_blur")
    }
}
