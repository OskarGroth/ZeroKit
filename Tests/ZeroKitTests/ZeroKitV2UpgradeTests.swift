import CoreGraphics
import Foundation
import Metal
import XCTest
import ZeroKitCore
import ZeroKitMac
import ZeroKitRecipes
import ZeroKitTestKit
import simd

/// End-to-end verification suite covering Tiers 1–5:
/// - Tier 1: ZeroKitOverlayManager, ZeroKitTextFieldController, ZeroKitBackdropShare, ZKEdgeInsets
/// - Tier 2: System accent + inactive dimming, iOS vs macOS ScrollPhysicsProfile, modal tooltip gating
/// - Tier 3: ZeroKitTestHarness (click/Tab/scroll/resize/invariants) + ZeroKitPixelOracle (WCAG/MAE)
/// - Tier 4: ZeroKitMorphGroup, LiquidGlassMorphField, Mode 11 GPU vector paths/arcs, EDR rgba16Float, MasonryLayout
/// - Tier 5: All 6 copy-and-own Agent Blueprints
@MainActor
final class ZeroKitV2UpgradeTests: XCTestCase {

    // MARK: - Tier 1: Headless Primitives

    func testOverlayManagerStackZOrderEscapeClickOutsideAndAutoFlipPopover() {
        var mgr = ZeroKitOverlayManager()
        XCTAssertFalse(mgr.hasAnyOverlay)
        XCTAssertNil(mgr.activeModalMinZOrder)

        mgr.present(id: "popover", kind: .popover)
        mgr.present(id: "dialog", kind: .dialog, savedFocusID: "btn_open", dismissOnClickOutside: true, dismissOnEscape: true)

        XCTAssertEqual(mgr.activeModalMinZOrder, mgr.entry(id: "dialog")?.baseZOrder)
        XCTAssertGreaterThan(mgr.entry(id: "dialog")!.baseZOrder, mgr.entry(id: "popover")!.baseZOrder)

        mgr.updateContentRect(id: "dialog", rectPt: CGRect(x: 400, y: 250, width: 480, height: 320))
        let inside = mgr.handlePointerDown(at: CGPoint(x: 500, y: 300))
        XCTAssertFalse(inside.consumed)
        XCTAssertNil(inside.dismissedID)

        let outside = mgr.handlePointerDown(at: CGPoint(x: 10, y: 10))
        XCTAssertTrue(outside.consumed)
        XCTAssertEqual(outside.dismissedID, "dialog")
        XCTAssertEqual(outside.restoredFocusID, "btn_open")

        // Step closing spring to completion
        for _ in 0..<120 { _ = mgr.step(dt: 1.0 / 120.0) }
        XCTAssertFalse(mgr.contains(id: "dialog"))
        XCTAssertTrue(mgr.contains(id: "popover"))
        let esc = mgr.handleEscape()
        XCTAssertTrue(esc.handled)
        XCTAssertEqual(esc.dismissedID, "popover")
        for _ in 0..<120 { _ = mgr.step(dt: 1.0 / 120.0) }
        XCTAssertFalse(mgr.hasAnyOverlay)

        // Anchored popover near bottom-right corner auto-flips above anchor and clamps horizontally inside viewport
        let placement = ZeroKitOverlayManager.anchoredPopoverRect(
            anchor: CGRect(x: 1180, y: 780, width: 80, height: 30),
            size: CGSize(width: 240, height: 140),
            viewport: CGSize(width: 1280, height: 820),
            preferredEdge: .bottom
        )
        XCTAssertEqual(placement.resolvedEdge, .top)
        XCTAssertLessThanOrEqual(placement.rectPt.maxY, 780)
        XCTAssertLessThanOrEqual(placement.rectPt.maxX, 1280 - 12 + 0.1)
        XCTAssertGreaterThanOrEqual(placement.rectPt.minX, 12 - 0.1)
    }

    func testTextFieldControllerEditingIMEUndoSecureAndEditMenu() {
        let field = ZeroKitTextFieldController(regionID: "search_field", placeholder: "Search...", maxLength: 16)
        var changes: [String] = []
        var submitted: String?
        field.onTextChanged = { changes.append($0) }
        field.onSubmit = { submitted = $0 }

        field.beginEditing()
        XCTAssertEqual(field.activeTextRegionID, "search_field")

        field.insertText("Hello ZeroKit", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(field.text, "Hello ZeroKit")

        // Enforce maxLength (16)
        field.insertText(" Extra Long Suffix", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(field.text.count, 16)

        // IME marked text + cancel restores cleanly
        let beforeIME = field.text
        field.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(field.hasMarkedText())
        field.discardMarkedText()
        XCTAssertFalse(field.hasMarkedText())
        XCTAssertEqual(field.text, beforeIME)

        // Undo / Redo + Submit
        XCTAssertTrue(field.handleEditMenuAction(#selector(UndoManager.undo)))
        XCTAssertEqual(field.text, "Hello ZeroKit")
        XCTAssertTrue(field.handleSubmit())
        XCTAssertEqual(submitted, "Hello ZeroKit")
        XCTAssertFalse(changes.isEmpty)

        // Secure field blocks copy/cut
        field.isSecure = true
        field.beginEditing(selectAll: true)
        XCTAssertFalse(field.canPerformEditMenuAction(#selector(NSText.copy(_:))))
        XCTAssertFalse(field.canPerformEditMenuAction(#selector(NSText.cut(_:))))
    }

    func testBackdropShareOffsetMathAndTextureAllocation() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let share = ZeroKitBackdropShare()
        var wokeCount = 0
        let token = share.addObserver { wokeCount += 1 }
        defer { share.removeObserver(token) }

        let tex = share.ensureTexture(device: dev, widthPx: 1200, heightPx: 800)
        XCTAssertNotNil(tex)
        XCTAssertGreaterThanOrEqual(tex!.width, 1200)
        XCTAssertGreaterThanOrEqual(tex!.height, 800)

        share.publish(widthPx: 1200, heightPx: 800, scale: 2.0, publisherFrameInWindowPt: CGRect(x: 0, y: 0, width: 600, height: 400))
        XCTAssertEqual(wokeCount, 1)

        // Consumer floating 20pt from left, 10pt below top of publisher (window coords: y=340..390 -> top offset = 10pt = 20px)
        let offsetPx = share.consumerOffsetPx(consumerFrameInWindowPt: CGRect(x: 20, y: 340, width: 200, height: 50))
        XCTAssertEqual(offsetPx.x, 40, accuracy: 0.01)
        XCTAssertEqual(offsetPx.y, 20, accuracy: 0.01)
    }

    // MARK: - Tier 2: System Accent + iOS Touch Scroll Profile

    func testSystemAccentOverrideAndInactiveWindowGraphiteDimming() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)
        let customPurple = SIMD4<Float>(0.64, 0.22, 0.86, 1.0)

        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 300), scale: 2, isLightMode: false, time: 0, isWindowKey: true, systemAccentColor: customPurple)
        XCTAssertEqual(ctx.palette.accent.x, customPurple.x, accuracy: 0.001)
        XCTAssertEqual(ctx.palette.accent.z, customPurple.z, accuracy: 0.001)

        // Inactive window desaturates accent cleanly toward neutral graphite
        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 300), scale: 2, isLightMode: false, time: 0, isWindowKey: false, systemAccentColor: customPurple)
        XCTAssertLessThan(abs(ctx.palette.accent.x - ctx.palette.accent.y), 0.03)
        XCTAssertLessThan(abs(ctx.palette.accent.z - ctx.palette.accent.y), 0.05)
    }

    func testIOSTouchScrollProfileDecelerationAndMonotonicBounce() {
        var axis = ScrollAxisState()
        axis.profile = .iOSTouch
        axis.viewportExtent = 800
        axis.contentExtent = 1800
        // Pull past top edge and release
        axis.applyScrollInput(delta: -120, phase: .began, momentumPhase: [])
        axis.applyScrollInput(delta: -120, phase: .changed, momentumPhase: [])
        let stretched = axis.offset
        XCTAssertLessThan(stretched, -10)
        XCTAssertGreaterThan(stretched, -240) // rubber-banded below raw 240pt drag
        axis.applyScrollInput(delta: 0, phase: .ended, momentumPhase: [])

        var trace: [Float] = [axis.offset]
        for _ in 0..<180 {
            _ = axis.step(dt: 1.0 / 120.0)
            trace.append(axis.offset)
        }
        XCTAssertEqual(axis.offset, 0, accuracy: 0.5)
        let violations = ZeroKitTestHarness.auditRubberBandMonotonicity(recoveryOffsets: trace, toward: 0)
        XCTAssertTrue(violations.isEmpty, "Unexpected iOS bounce stutter: \(violations)")
    }

    // MARK: - Tier 3 + Tier 4 + Tier 5: ZeroKitTestHarness, Mode 11 Vectors, EDR, Morph, Masonry, Blueprints

    private final class TierVerificationController: ZeroKitPageController {
        let sidebar = FloatingSidebarShellBlueprint()
        let tabBar = LiquidGlassTabBarBlueprint(tabs: [
            .init(id: "inspector", title: "Inspector", symbol: "slider.horizontal.3"),
            .init(id: "masonry", title: "Masonry", symbol: "square.grid.2x2"),
            .init(id: "stream", title: "100k List", symbol: "list.bullet")
        ])
        let masonry = MasonryHeroLightboxBlueprint(count: 64)
        let inspector = NativeInspectorFormBlueprint()
        let stream = StreamingList100kBlueprint(count: 10_000)
        let palette = CommandPalettePopoverBlueprint()
        let liquidMorph = LiquidGlassMorphField(smoothKPt: 24, frost: 0.7)

        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
            let a = sidebar.step(dt: dt)
            let b = tabBar.step(dt: dt)
            let c = masonry.step(dt: dt, viewportPt: viewportPt)
            let d = stream.step(dt: dt)
            let e = palette.step(dt: dt)
            let f = liquidMorph.step(dt: dt)
            return a || b || c || d || e || f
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
            let contentRect = sidebar.draw(into: ctx, viewportPt: viewportPt, hoveredID: hoveredID, focusedID: focusedID, topInsetPt: 14)
            let tabFrame = tabBar.draw(into: ctx, centerXPt: contentRect.midX, topYPt: 14, hoveredID: hoveredID, focusedID: focusedID)
            let bodyRect = CGRect(x: contentRect.minX, y: tabFrame.maxY + 12, width: contentRect.width, height: max(80, viewportPt.height - tabFrame.maxY - 24))

            switch tabBar.selectedID {
            case "masonry":
                masonry.draw(into: ctx, boundsPt: bodyRect, hoveredID: hoveredID, focusedID: focusedID)
            case "stream":
                stream.draw(into: ctx, boundsPt: bodyRect, topHeaderHeightPt: 8, hoveredID: hoveredID, focusedID: focusedID)
            default:
                inspector.draw(into: ctx, boundsPt: bodyRect, hoveredID: hoveredID, focusedID: focusedID)
                // Also render LiquidGlassMorphField + Mode 11 Bezier curve at bottom of inspector
                liquidMorph.beginFrame()
                liquidMorph.addCapsule(CGRect(x: bodyRect.minX + 24, y: bodyRect.maxY - 70, width: 120, height: 40))
                liquidMorph.addCapsule(CGRect(x: bodyRect.minX + 126, y: bodyRect.maxY - 70, width: 120, height: 40))
                liquidMorph.draw(into: ctx, layer: .glassChrome)
                ctx.addCubicBezier(
                    from: CGPoint(x: bodyRect.minX + 280, y: bodyRect.maxY - 40),
                    control1: CGPoint(x: bodyRect.minX + 340, y: bodyRect.maxY - 90),
                    control2: CGPoint(x: bodyRect.minX + 400, y: bodyRect.maxY - 10),
                    to: CGPoint(x: bodyRect.minX + 480, y: bodyRect.maxY - 50),
                    widthPt: 2.5,
                    color: SIMD4(1.4, 0.5, 0.9, 1.0), // HDR > 1.0 color!
                    glowRadiusPt: 4.0
                )
            }
            palette.draw(into: ctx, viewportPt: viewportPt, hoveredID: hoveredID)
        }

        func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
            if palette.handleAction(id: id) { return }
            if sidebar.handleAction(id: id) { return }
            if tabBar.handleAction(id: id) { return }
            if inspector.handleAction(id: id) { return }
            if masonry.handleAction(id: id) { return }
            _ = stream.handleAction(id: id)
        }

        var modalMinZOrder: Int? {
            palette.modalMinZOrder ?? masonry.overlays.activeModalMinZOrder
        }
    }

    func testTestHarnessBlueprintsFocusDisciplineMode11VectorsAndEDR() throws {
        let ctrl = TierVerificationController()
        let harness = try ZeroKitTestHarness(controller: ctrl, viewportPt: CGSize(width: 1180, height: 760), scale: 2.0, isLightMode: false)

        // 1. Render initial Inspector blueprint + Mode 11 vector gauges + LiquidGlassMorphField
        let report1 = try harness.auditInvariants(maxCpuEncodeMs: 25.0)
        XCTAssertTrue(report1.passed, "Invariant violations on Inspector blueprint: \(report1.violations)")
        XCTAssertGreaterThan(report1.interactiveRegionCount, 5)

        // 2. Focus ring discipline: mouse click leaves visibleFocusedElementID == nil; Tab shows focus ring
        let clickRes = try harness.click(id: "inspector.edr")
        XCTAssertTrue(clickRes.dispatched)
        XCTAssertTrue(clickRes.diagnostic.reachable)
        XCTAssertNil(clickRes.visibleFocusedIDAfterClick, "Mouse click must NOT leave a sticky visual focus ring")
        XCTAssertFalse(ctrl.inspector.enableEDRHeadroom)

        let tabbedID = try harness.pressTab()
        XCTAssertNotNil(tabbedID)
        XCTAssertEqual(harness.canvasView.visibleFocusedElementID, tabbedID)

        // 3. Switch to Masonry blueprint & open Hero Lightbox morph
        _ = try harness.click(id: "tab.masonry")
        _ = harness.step(frames: 30)
        let masonryReport = try harness.auditInvariants(maxCpuEncodeMs: 25.0)
        XCTAssertTrue(masonryReport.passed, "Masonry blueprint violations: \(masonryReport.violations)")

        _ = try harness.click(id: "masonry.0")
        _ = harness.step(frames: 20)
        XCTAssertEqual(ctrl.masonry.openCardIndex, 0)
        let lbReport = try harness.auditInvariants(maxCpuEncodeMs: 25.0)
        XCTAssertTrue(lbReport.passed, "Lightbox overlay violations: \(lbReport.violations)")

        // 4. Switch to 100k Streaming List blueprint & verify EDR mode renders cleanly offscreen
        _ = try harness.click(id: "lightbox.close")
        _ = harness.step(frames: 60)
        _ = try harness.click(id: "tab.stream")
        harness.canvasView.enableEDR = true
        let edrSnap = try harness.renderFrame(stepDt: 1.0 / 120.0)
        XCTAssertEqual(edrSnap.image.width, 1180 * 2)
        XCTAssertGreaterThan(ZeroKitPixelOracle.averageLuminance(in: edrSnap.image), 0.01)

        // 5. WCAG contrast & PixelOracle sanity
        let contrast = ZeroKitPixelOracle.wcagContrastRatio(
            foreground: SIMD4(1, 1, 1, 1),
            background: SIMD4(0.05, 0.05, 0.06, 1)
        )
        XCTAssertGreaterThan(contrast, 18.0)
        XCTAssertEqual(ZeroKitPixelOracle.meanAbsoluteError(between: edrSnap.image, and: edrSnap.image) ?? 1, 0, accuracy: 1e-6)
    }

    func testMode11AnalyticalArcAndLineRasterizePixelsAndMasonry10kCulling() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)

        // Blank dark canvas vs bright Mode 11 arc + polyline -> measurable pixel delta
        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 240), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0, 0, 0, 1)
        let blankScene = ctx.finishScene()
        let (blankImg, _) = try comp.encodeOffscreen(scene: blankScene)

        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 240), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0, 0, 0, 1)
        ctx.addArc(centerPt: CGPoint(x: 120, y: 120), radiusPt: 60, startAngleRad: -.pi * 0.5, sweepAngleRad: .pi * 1.5, widthPt: 8, color: SIMD4(0.2, 0.9, 1.0, 1.0))
        ctx.addLine(from: CGPoint(x: 30, y: 200), to: CGPoint(x: 210, y: 40), widthPt: 4, color: SIMD4(1.0, 0.4, 0.2, 1.0), dashPt: (10, 6, 0))
        let vecScene = ctx.finishScene()
        let (vecImg, _) = try comp.encodeOffscreen(scene: vecScene)

        let mae = ZeroKitPixelOracle.meanAbsoluteError(between: blankImg, and: vecImg) ?? 0
        XCTAssertGreaterThan(mae, 0.02, "Mode 11 GPU vector arc + dashed line must rasterize visible pixels")

        // MasonryLayout O(log N + K) exact culling parity against brute force on 10,000 items
        var masonry = MasonryLayout()
        let ratios = (0..<10_000).map { i -> Float in [0.7, 1.0, 1.35, 0.85, 1.6][i % 5] }
        masonry.rebuild(aspectRatios: ratios, containerWidth: 1200, minColumnWidth: 200, maxColumns: 6, gapX: 12, gapY: 12)
        XCTAssertEqual(masonry.count, 10_000)
        XCTAssertGreaterThan(masonry.totalHeight, 100_000)

        let probeY: Float = 50_000
        let probeH: Float = 900
        let fast = Set(masonry.visibleItems(scrollOffsetY: probeY, viewportHeight: probeH, overscan: 100).map(\.index))
        let brute = Set(masonry.items.filter { Float($0.frame.maxY) >= (probeY - 100) && Float($0.frame.minY) <= (probeY + probeH + 100) }.map(\.index))
        XCTAssertEqual(fast, brute, "MasonryLayout O(log N + K) prefix-max culling must match brute-force visibility 100%")
        XCTAssertLessThan(fast.count, 120)
    }

    func testEDRHalfFloatHeadroomMultiFieldLiquidSDFSplitLayoutAndSecureUnicode() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let comp = try Compositor(device: dev)
        comp.enableEDR = true
        let ctx = RenderContext(atlas: comp.atlas)

        // 1. Real GPU half-float (.rgba16Float) readback proving HDR > 1.0 headroom on Mode 0 + Mode 11
        ctx.beginFrame(viewportPt: CGSize(width: 200, height: 200), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0, 0, 0, 1)
        ctx.addRect(CGRect(x: 20, y: 20, width: 60, height: 60), radiusPt: 10, fill: SIMD4(1.8, 0.4, 0.2, 1.0))
        ctx.addArc(centerPt: CGPoint(x: 140, y: 120), radiusPt: 34, startAngleRad: 0, sweepAngleRad: .pi * 1.5, widthPt: 8, color: SIMD4(0.3, 1.9, 1.4, 1.0))
        let hdrScene = ctx.finishScene()
        let (rgbaF, _, _, _) = try comp.encodeOffscreenHalfFloat(scene: hdrScene)
        var maxR: Float = 0, maxG: Float = 0
        for i in stride(from: 0, to: rgbaF.count, by: 4) {
            if rgbaF[i] > maxR { maxR = rgbaF[i] }
            if rgbaF[i + 1] > maxG { maxG = rgbaF[i + 1] }
        }
        XCTAssertGreaterThan(maxR, 1.5, "EDR half-float Mode 0 rect must preserve HDR R > 1.5 (got \(maxR))")
        XCTAssertGreaterThan(maxG, 1.5, "EDR half-float Mode 11 arc must preserve HDR G > 1.5 (got \(maxG))")

        // 2. Dual independent LiquidGlassMorphField clusters in the SAME frame (zero overwrites)
        comp.enableEDR = false
        let fA = LiquidGlassMorphField(smoothKPt: 20, frost: 0.7)
        let fB = LiquidGlassMorphField(smoothKPt: 20, frost: 0.7)
        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 200), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0.1, 0.15, 0.25, 1)
        ctx.addRect(CGRect(x: 0, y: 0, width: 400, height: 200), fill: SIMD4(0.85, 0.25, 0.35, 1), fillBottom: SIMD4(0.2, 0.75, 0.9, 1))
        fA.beginFrame()
        fA.addCapsule(CGRect(x: 20, y: 70, width: 100, height: 50))
        fA.draw(into: ctx, layer: .glassChrome)
        fB.beginFrame()
        fB.addCapsule(CGRect(x: 280, y: 70, width: 100, height: 50))
        fB.draw(into: ctx, layer: .glassChrome)
        let dualScene = ctx.finishScene()
        XCTAssertEqual(dualScene.liquidFields.count, 2)
        let (dualImg, _) = try comp.encodeOffscreen(scene: dualScene)
        XCTAssertEqual(dualImg.width, 800)

        // 3. ZeroKitSplitLayout clamping, dragging, collapse spring, and double-click reset
        var split = ZeroKitSplitLayout(axis: .horizontal, initialLeadingPt: 260, minLeadingPt: 160, maxLeadingPt: 480, minTrailingPt: 200)
        let b = CGRect(x: 0, y: 0, width: 900, height: 600)
        let f0 = split.resolve(in: b)
        XCTAssertEqual(f0.leadingRect.width, 260, accuracy: 0.1)
        XCTAssertTrue(split.handlePointerDown(at: CGPoint(x: f0.dividerHitRect.midX, y: 200), clickCount: 1))
        split.handlePointerDrag(to: CGPoint(x: 420, y: 200))
        split.handlePointerUp()
        XCTAssertEqual(split.resolve(in: b).leadingRect.width, 420, accuracy: 1.0)
        XCTAssertTrue(split.handlePointerDown(at: CGPoint(x: split.resolve(in: b).dividerHitRect.midX, y: 200), clickCount: 2))
        XCTAssertEqual(split.resolve(in: b).leadingRect.width, 260, accuracy: 0.1)

        // 4. Secure Unicode password field: masks AX/IME plaintext + preserves grapheme/UTF-16 alignment + IME maxLength
        let sec = ZeroKitTextFieldController(regionID: "pw", maxLength: 5, isSecure: true)
        sec.beginEditing()
        sec.insertText("a🚀b", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(sec.text, "a🚀b")
        XCTAssertEqual(sec.currentText, "•••")
        XCTAssertEqual(sec.selectedRange(), NSRange(location: 3, length: 0))
        XCTAssertEqual(sec.attributedSubstring(forProposedRange: NSRange(location: 0, length: 3), actualRange: nil)?.string, "•••")
        // Selecting 3rd displayed bullet {2, 1} must select "b" (NOT "🚀")
        sec.setSelectedRange(NSRange(location: 2, length: 1))
        XCTAssertEqual(sec.editorState.selectedText, "b")
        // Successive secure IME updates must replace provisional span (not duplicate into "nni你")
        sec.clearText()
        sec.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        sec.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        sec.insertText("你", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(sec.text, "你")

        // Non-secure IME commit near maxLength via insertText, unmarkText, AND endEditing must preserve trailing text
        let ime = ZeroKitTextFieldController(regionID: "cjk", maxLength: 5)
        ime.beginEditing()
        ime.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        ime.insertText("你好", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(ime.text, "你好")

        // abcd + compose "你好" between b and c (maxLength=5) -> unmarkText() must yield "ab你cd"
        let imeUnmark = ZeroKitTextFieldController(regionID: "cjk_u", maxLength: 5)
        imeUnmark.beginEditing()
        imeUnmark.insertText("abcd", replacementRange: NSRange(location: NSNotFound, length: 0))
        imeUnmark.setSelectedRange(NSRange(location: 2, length: 0))
        imeUnmark.setMarkedText("你好", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        imeUnmark.unmarkText()
        XCTAssertEqual(imeUnmark.text, "ab你cd")

        // Same via endEditing() must also yield "ab你cd"
        let imeEnd = ZeroKitTextFieldController(regionID: "cjk_e", maxLength: 5)
        imeEnd.beginEditing()
        imeEnd.insertText("abcd", replacementRange: NSRange(location: NSNotFound, length: 0))
        imeEnd.setSelectedRange(NSRange(location: 2, length: 0))
        imeEnd.setMarkedText("你好", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        imeEnd.endEditing()
        XCTAssertEqual(imeEnd.text, "ab你cd")

        // 5. Overlay Escape must NOT cross a protected modal boundary (`dismissOnEscape: false`)
        //    and dismissing an underlying modal must repair the upper modal's savedFocusID chain.
        var ov = ZeroKitOverlayManager()
        ov.present(id: "modalA", kind: .modal, savedFocusID: "root_btn", dismissOnEscape: true, animated: false)
        ov.present(id: "dialogB", kind: .dialog, savedFocusID: "inside_A", dismissOnEscape: false, animated: false)
        let escBlocked = ov.handleEscape(animated: false)
        XCTAssertTrue(escBlocked.handled)
        XCTAssertNil(escBlocked.dismissedID)
        XCTAssertTrue(ov.contains(id: "modalA"), "Protected dialogB must block Escape from dismissing modalA underneath")
        let dismissedA = ov.dismiss(id: "modalA", animated: false)
        XCTAssertNil(dismissedA)
        let dismissedB = ov.dismiss(id: "dialogB", animated: false)
        XCTAssertEqual(dismissedB, "root_btn", "Closing dialogB after modalA disappeared must restore root_btn, not stale inside_A")

        // 6. CommandPalettePopoverBlueprint must ignore Return when popover is on top of palette
        let paletteBP = CommandPalettePopoverBlueprint()
        var executedCmd: String?
        paletteBP.onExecute = { executedCmd = $0.title }
        paletteBP.togglePalette()
        paletteBP.togglePopover(anchorRectPt: CGRect(x: 40, y: 40, width: 100, height: 30))
        let handledBehindPopover = paletteBP.handleKeyDown(KeyEvent(keyCode: 36, characters: "\r", charactersIgnoringModifiers: "\r", modifiers: []))
        XCTAssertFalse(handledBehindPopover)
        XCTAssertNil(executedCmd, "Return must not execute palette command while popover sits above palette")

        // 7. ScrollAxisState iOS inertia must obey allowBounce: false (zero overscroll when content <= viewport)
        var iosNoBounce = ScrollAxisState(offset: 0, contentExtent: 500, viewportExtent: 800)
        iosNoBounce.profile = .iOSTouch
        iosNoBounce.applyScrollInput(delta: 40, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false, allowBounce: false, now: 1.0)
        iosNoBounce.applyScrollInput(delta: 40, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false, allowBounce: false, now: 1.016)
        iosNoBounce.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, allowBounce: false, now: 1.020)
        for _ in 0..<30 {
            _ = iosNoBounce.step(dt: 1.0 / 120.0)
            XCTAssertEqual(iosNoBounce.offset, 0, accuracy: 0.001, "iOS inertia with allowBounce: false must never overscroll")
        }
    }
}
