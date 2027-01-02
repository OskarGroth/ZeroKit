import CoreGraphics
import Foundation
import Metal
import XCTest
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitAutomation
@testable import ZeroKitMac
import ZeroKitUI
import ZeroKitBlocks
import ZeroKitShowcaseKit
import ZeroKitTestKit
import simd

/// End-to-end verification suite covering Tiers 1–5:
/// - Tier 1: OverlayManager, ZeroKitTextFieldController, ZeroKitBackdropShare, LayoutInsets
/// - Tier 2: System accent + inactive dimming, iOS vs macOS ScrollPhysicsProfile, modal tooltip gating
/// - Tier 3: TestHarness (click/Tab/scroll/resize/invariants) + PixelOracle (WCAG/MAE)
/// - Tier 4: MorphGroup, LiquidGlassMorphField, Mode 11 GPU vector paths/arcs, EDR rgba16Float, MasonryLayout
/// - Tier 5: All 6 copy-and-own Agent Blueprints
@MainActor
final class ZeroKitV2UpgradeTests: XCTestCase {

    /// Shared virtualized GitHub Actions macOS VMs have 2–4× CPU/GPU jitter in Debug `-Onone` builds;
    /// local Apple Silicon runs keep strict 1.0× 120 Hz timing budgets.
    private static var ciTimeScale: Double {
        ProcessInfo.processInfo.environment["CI"] != nil ? 4.0 : 1.0
    }

    // MARK: - Tier 1: Headless Primitives

    func testOverlayManagerStackZOrderEscapeClickOutsideAndAutoFlipPopover() {
        var mgr = OverlayManager()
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
        let placement = OverlayManager.anchoredPopoverRect(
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
        let violations = TestHarness.auditRubberBandMonotonicity(recoveryOffsets: trace, toward: 0)
        XCTAssertTrue(violations.isEmpty, "Unexpected iOS bounce stutter: \(violations)")
    }

    // MARK: - Tier 3 + Tier 4 + Tier 5: TestHarness, Mode 11 Vectors, EDR, Morph, Masonry, Blueprints

    private final class TierVerificationController: ZeroKitPageController {
        let sidebar = FloatingSidebar(items: [
            .init(id: "home", title: "Home", symbol: "house"),
            .init(id: "explore", title: "Explore", symbol: "sparkles"),
            .init(id: "library", title: "Library", symbol: "square.grid.2x2", badge: "24"),
            .init(id: "favorites", title: "Favorites", symbol: "heart"),
            .init(id: "settings", title: "Settings", symbol: "gearshape")
        ])
        let tabBar = LiquidGlassTabBar(tabs: [
            .init(id: "inspector", title: "Inspector", symbol: "slider.horizontal.3"),
            .init(id: "masonry", title: "Masonry", symbol: "square.grid.2x2"),
            .init(id: "stream", title: "100k List", symbol: "list.bullet")
        ])
        let masonry = MasonryHeroLightboxBlueprint(count: 64)
        let inspector = NativeInspectorFormBlueprint()
        let stream = StreamingList100kBlueprint(count: 10_000)
        let palette = CommandPalette(commands: [
            .init(id: "new_doc", title: "New Document", shortcut: "⌘N", symbol: "doc.badge.plus"),
            .init(id: "toggle_sidebar", title: "Toggle Sidebar", shortcut: "⌥⌘S", symbol: "sidebar.leading"),
            .init(id: "toggle_theme", title: "Toggle Appearance", shortcut: "⇧⌘L", symbol: "circle.lefthalf.filled")
        ])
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
            ctx.backdrop.style = .solid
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
        let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 1180, height: 760), scale: 2.0, isLightMode: false)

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
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: edrSnap.image), 0.01)

        // 5. WCAG contrast & PixelOracle sanity
        let contrast = PixelOracle.wcagContrastRatio(
            foreground: SIMD4(1, 1, 1, 1),
            background: SIMD4(0.05, 0.05, 0.06, 1)
        )
        XCTAssertGreaterThan(contrast, 18.0)
        XCTAssertEqual(PixelOracle.meanAbsoluteError(between: edrSnap.image, and: edrSnap.image) ?? 1, 0, accuracy: 1e-6)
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

        let mae = PixelOracle.meanAbsoluteError(between: blankImg, and: vecImg) ?? 0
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
        XCTAssertEqual(dualScene.layerQuads[RenderLayer.glassChrome.rawValue].count, 2)
        let (dualImg, _) = try comp.encodeOffscreen(scene: dualScene)
        XCTAssertEqual(dualImg.width, 800)

        // 3. SplitLayout clamping, dragging, collapse spring, and double-click reset
        var split = SplitLayout(axis: .horizontal, initialLeadingPt: 260, minLeadingPt: 160, maxLeadingPt: 480, minTrailingPt: 200)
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

        // Same via Select All + endEditing() must also yield "ab你cd" (never bypass maxLength!)
        let imeSelAll = ZeroKitTextFieldController(regionID: "cjk_sa", maxLength: 5)
        imeSelAll.beginEditing()
        imeSelAll.insertText("abcd", replacementRange: NSRange(location: NSNotFound, length: 0))
        imeSelAll.setSelectedRange(NSRange(location: 2, length: 0))
        imeSelAll.setMarkedText("你好", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        _ = imeSelAll.handleEditMenuAction(#selector(NSResponder.selectAll(_:)))
        imeSelAll.endEditing()
        XCTAssertEqual(imeSelAll.text, "ab你cd")

        // 5. Overlay Escape must NOT cross a protected modal boundary (`dismissOnEscape: false`)
        //    and dismissing an underlying modal must repair the upper modal's savedFocusID chain.
        var ov = OverlayManager()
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

        // 6. CommandPalette must ignore Return when popover is on top of palette
        let paletteBP = CommandPalette(commands: [
            .init(id: "new_doc", title: "New Document", shortcut: "⌘N", symbol: "doc.badge.plus"),
            .init(id: "prefs", title: "Preferences", shortcut: "⌘,", symbol: "gearshape")
        ])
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

    func testWave2ShortcutRouterSelectionModelUndoStackMode11V2AndEDRGlass() throws {
        // 1. ShortcutRouter: exact modifiers, Shift+symbol normalization, scope precedence, text-editing gating, conflicts & badges
        let router = ShortcutRouter()
        var fired: [String] = []
        router.register(id: "undo", title: "Undo", chord: .cmd("z"), scope: "global") { fired.append("undo") }
        router.register(id: "redo", title: "Redo", chord: .cmdShift("z"), scope: "global") { fired.append("redo") }
        router.register(id: "cmd_k", title: "Command Palette", chord: .cmd("k"), scope: "global", allowDuringTextEditing: true) { fired.append("cmd_k") }
        router.register(id: "shift_1", title: "Preset 1", chord: .cmdShift("1"), scope: "global") { fired.append("shift_1") }
        router.register(id: "modal_esc", title: "Close Modal", chord: .escape, scope: "modal") { fired.append("modal_esc") }
        router.register(id: "global_esc", title: "Clear", chord: .escape, scope: "global") { fired.append("global_esc") }
        router.register(id: "bare_j", title: "Next", chord: .key("j"), scope: "global") { fired.append("bare_j") }
        router.register(id: "dup_undo", title: "Dup", chord: .cmd("z"), scope: "global", priority: -1) { fired.append("dup") }

        XCTAssertEqual(KeyChord.cmdShift("z").displayBadge, "⇧⌘Z")
        XCTAssertEqual(KeyChord.cmdOpt("s").displayBadge, "⌥⌘S")
        XCTAssertEqual(router.conflicts(inScope: "global").count, 1)

        // Cmd+Z vs Shift+Cmd+Z must never collide; Shift+Cmd+1 matches AppKit's "!" charactersIgnoringModifiers
        let evCmdZ = KeyEvent(keyCode: 6, characters: "z", charactersIgnoringModifiers: "z", modifiers: [.command])
        let evShiftCmdZ = KeyEvent(keyCode: 6, characters: "Z", charactersIgnoringModifiers: "z", modifiers: [.command, .shift])
        let evShiftCmd1 = KeyEvent(keyCode: 18, characters: "!", charactersIgnoringModifiers: "!", modifiers: [.command, .shift])
        let evCmdK = KeyEvent(keyCode: 40, characters: "k", charactersIgnoringModifiers: "k", modifiers: [.command])
        XCTAssertEqual(router.dispatch(evCmdZ), "undo")
        XCTAssertEqual(router.dispatch(evShiftCmdZ), "redo")
        XCTAssertEqual(router.dispatch(evShiftCmd1), "shift_1")
        // Modal scope beats global scope & descriptors deduplicate shadowed Escape chord
        let evEsc = KeyEvent(keyCode: 53)
        XCTAssertEqual(router.dispatch(evEsc, activeScopes: ["modal", "global"]), "modal_esc")
        XCTAssertEqual(router.descriptors(activeScopes: ["modal", "global"]).filter { $0.chord == .escape }.map(\.id), ["modal_esc"])
        // Global ⌘Z & bare keys suppressed during text editing by default, while opt-in ⌘K and Escape still fire
        let evJ = KeyEvent(keyCode: 38, characters: "j", charactersIgnoringModifiers: "j", modifiers: [])
        XCTAssertNil(router.dispatch(evJ, isEditingText: true))
        XCTAssertNil(router.dispatch(evCmdZ, isEditingText: true))
        XCTAssertEqual(router.dispatch(evCmdK, isEditingText: true), "cmd_k")
        XCTAssertEqual(router.dispatch(evJ, isEditingText: false), "bare_j")
        XCTAssertEqual(fired, ["undo", "redo", "shift_1", "modal_esc", "cmd_k", "bare_j"])

        // 2. SelectionModel: click, Cmd-toggle, Shift-range, 2D arrow traversal, 1D marquee & cancelMarquee rollback
        let ids = (0..<8).map { "i\($0)" }
        var sel = SelectionModel<String>()
        sel.handleClick(id: "i1", orderedIDs: ids)
        sel.handleClick(id: "i3", orderedIDs: ids, modifiers: [.shift])
        XCTAssertEqual(sel.selectedIDs, Set(["i1", "i2", "i3"]))
        sel.handleClick(id: "i2", orderedIDs: ids, modifiers: [.command])
        XCTAssertEqual(sel.selectedIDs, Set(["i1", "i3"]))
        sel.moveFocus(.down, orderedIDs: ids, columns: 4, extendSelection: false)
        XCTAssertEqual(sel.focusID, "i6")
        sel.moveFocus(.right, orderedIDs: ids, columns: 4, extendSelection: true)
        XCTAssertEqual(sel.selectedIDs, Set(["i6", "i7"]))

        // Indexed form over 100k rows: same semantics, reading only the IDs it lands on or selects
        var reads = 0
        var big = SelectionModel<Int>()
        func moveBig(_ direction: CollectionMoveDirection, extend: Bool = false) -> Int? {
            big.moveFocus(direction, count: 100_000, pageRows: 25, extendSelection: extend, isDisabled: { $0 == 26 },
                          idAt: { reads += 1; return $0 * 10 }, indexOf: { $0 / 10 })
        }
        XCTAssertEqual(moveBig(.end), 999_990)
        XCTAssertEqual(moveBig(.pageUp), 999_740)
        XCTAssertEqual(moveBig(.home), 0)
        XCTAssertEqual(moveBig(.pageDown), 250)
        XCTAssertEqual(moveBig(.down), 270, "Disabled rows are skipped")
        XCTAssertEqual(moveBig(.pageDown, extend: true), 520)
        XCTAssertEqual(big.count, 26)
        XCTAssertEqual(moveBig(.pageUp, extend: true), 270)
        XCTAssertEqual(big.selectedIDs, [270], "A shrinking range drops rows past the new focus")
        big.handleClick(index: 40, count: 100_000, modifiers: [.shift], idAt: { reads += 1; return $0 * 10 }, indexOf: { $0 / 10 })
        XCTAssertEqual(big.count, 14)
        big.handleClick(index: 90_000, count: 100_000, modifiers: [.command], idAt: { reads += 1; return $0 * 10 }, indexOf: { $0 / 10 })
        XCTAssertEqual(big.count, 15)
        big.handleClick(index: 100_000, count: 100_000, idAt: { $0 * 10 }, indexOf: { $0 / 10 })
        XCTAssertEqual(big.count, 15, "Out-of-range clicks are ignored")
        XCTAssertLessThan(reads, 100)

        let frames = ids.enumerated().map { (i, id) in (id: id, rectPt: CGRect(x: CGFloat((i % 4) * 100), y: CGFloat((i / 4) * 100), width: 80, height: 80)) }
        // 1D strictly horizontal marquee drag (height == 0) must still intersect tiles cleanly
        sel.beginMarquee(at: CGPoint(x: 10, y: 40))
        sel.updateMarquee(to: CGPoint(x: 240, y: 40), itemFrames: frames)
        XCTAssertEqual(sel.selectedIDs, Set(["i0", "i1", "i2"]))
        // Cancelling marquee restores pre-marquee selection cleanly
        sel.cancelMarquee()
        XCTAssertEqual(sel.selectedIDs, Set(["i6", "i7"]))

        sel.beginMarquee(at: CGPoint(x: 10, y: 10))
        sel.updateMarquee(to: CGPoint(x: 150, y: 150), itemFrames: frames)
        sel.endMarquee()
        XCTAssertEqual(sel.selectedIDs, Set(["i0", "i1", "i4", "i5"]))
        sel.beginMarquee(at: CGPoint(x: 210, y: 10), modifiers: [.shift])
        sel.updateMarquee(to: CGPoint(x: 250, y: 50), itemFrames: frames)
        sel.endMarquee()
        XCTAssertEqual(sel.selectedIDs, Set(["i0", "i1", "i2", "i4", "i5"]))

        // 3. UndoStack: time-window coalescing, post-undo boundary sealing, undo/redo & default uptime timestamp
        var undo = UndoStack(initial: 0, maxDepth: 20, coalesceWindowSeconds: 0.5)
        undo.record(1, label: "Exposure", coalesceKey: "exp", timestamp: 1.0)
        undo.record(2, label: "Other", coalesceKey: "other", timestamp: 1.1)
        XCTAssertEqual(undo.undo(), 1)
        undo.record(3, label: "Exposure", coalesceKey: "exp", timestamp: 1.2)
        XCTAssertEqual(undo.undo(), 1, "Post-undo edit must never coalesce across an undo boundary into state 0")
        XCTAssertEqual(undo.undo(), 0)

        var coalesced = UndoStack(initial: 10, maxDepth: 20, coalesceWindowSeconds: 0.5)
        coalesced.record(20, label: "Drag", coalesceKey: "slider", timestamp: 1.0)
        coalesced.record(30, label: "Drag", coalesceKey: "slider", timestamp: 1.1)
        coalesced.record(40, label: "Drag", coalesceKey: "slider", timestamp: 1.2)
        XCTAssertEqual(coalesced.undoCount, 1, "Rapid drags with same coalesceKey must coalesce to 1 undo step")
        XCTAssertEqual(coalesced.undo(), 10)
        XCTAssertEqual(coalesced.redo(), 40)
        coalesced.sealCoalescingBoundary()
        coalesced.record(50, label: "Drag 2", coalesceKey: "slider", timestamp: 1.25)
        XCTAssertEqual(coalesced.undoCount, 2)

        // 4. New Blueprints #7 & #8 end-to-end interactions (including default-timestamp 120-update drag coalescing!)
        let gridBP = MarqueeSelectableGridBlueprint()
        let splitBP = SplitView()
        XCTAssertTrue(splitBP.handleKeyDown(KeyEvent(keyCode: 1, characters: "s", charactersIgnoringModifiers: "s", modifiers: [.command, .option])))
        XCTAssertTrue(splitBP.state.sidebarCollapsed)
        XCTAssertTrue(splitBP.handleKeyDown(evCmdZ))
        XCTAssertFalse(splitBP.state.sidebarCollapsed)
        XCTAssertTrue(gridBP.handleKeyDown(KeyEvent(keyCode: 0, characters: "a", charactersIgnoringModifiers: "a", modifiers: [.command])))
        XCTAssertEqual(gridBP.selection.count, gridBP.tiles.count)
        gridBP.selection.clearSelection()
        XCTAssertTrue(gridBP.handleKeyDown(KeyEvent(keyCode: 124)))
        XCTAssertTrue(gridBP.handleKeyDown(KeyEvent(keyCode: 125, modifiers: [.shift])))
        XCTAssertEqual(gridBP.selection.count, gridBP.lastColumns + 1)
        XCTAssertFalse(gridBP.handleKeyDown(KeyEvent(keyCode: 125, modifiers: [.command])), "Command+arrow stays available to the host")

        // 120 slider drag updates with omitted timestamps must coalesce to 1 undo checkpoint!
        var sliderCtx: RenderContext?
        if let dev = MTLCreateSystemDefaultDevice(), let compTmp = try? Compositor(device: dev) {
            let c = RenderContext(atlas: compTmp.atlas)
            c.beginFrame(viewportPt: CGSize(width: 800, height: 600), scale: 2.0, isLightMode: false, time: 0)
            splitBP.draw(into: c, boundsPt: CGRect(x: 0, y: 0, width: 800, height: 600), hoveredID: nil)
            _ = c.finishScene()
            sliderCtx = c
            _ = splitBP.handlePointerDown(at: CGPoint(x: 50, y: 74))
            for step in 1...120 {
                splitBP.handlePointerDrag(to: CGPoint(x: 50 + CGFloat(step), y: 74))
            }
            splitBP.handlePointerUp()
            XCTAssertEqual(splitBP.history.undoCount, 1, "120 slider drag updates with default timestamps must coalesce to 1 checkpoint")
            XCTAssertTrue(splitBP.undo())
            XCTAssertEqual(splitBP.state.exposure, 0.5, accuracy: 0.001)
        }
        _ = sliderCtx

        // 5. GPU Verification: Mode 11 v2 dashed arc + area-fill sparkline + Mode 1/10 EDR glass specular boost > 1.0
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)

        // Render baseline vs Mode 11 area-fill sparkline + dashed arc
        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 180), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0.05, 0.06, 0.08, 1.0)
        let blankS = ctx.finishScene()
        let (blankImg, _) = try comp.encodeOffscreen(scene: blankS)

        // Render line-only sparkline + solid arc vs area-fill sparkline + dashed arc to verify both Mode 11 v2 features independently
        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 180), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0.05, 0.06, 0.08, 1.0)
        ctx.addArc(centerPt: CGPoint(x: 60, y: 90), radiusPt: 38, startAngleRad: 0, sweepAngleRad: .pi * 2, widthPt: 4, color: SIMD4(0.3, 0.9, 1.0, 1.0))
        ctx.addSparkline(
            values: [0.1, 0.8, 0.35, 0.92, 0.55, 0.98],
            in: CGRect(x: 115, y: 30, width: 110, height: 120),
            widthPt: 2.0,
            color: SIMD4(0.2, 0.85, 1.0, 1.0)
        )
        let lineOnlyS = ctx.finishScene()
        let (lineOnlyImg, _) = try comp.encodeOffscreen(scene: lineOnlyS)

        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 180), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0.05, 0.06, 0.08, 1.0)
        ctx.addArc(centerPt: CGPoint(x: 60, y: 90), radiusPt: 38, startAngleRad: 0, sweepAngleRad: .pi * 2, widthPt: 4, color: SIMD4(0.3, 0.9, 1.0, 1.0), dashPt: (8, 6, 3))
        ctx.addSparkline(
            values: [0.1, 0.8, 0.35, 0.92, 0.55, 0.98],
            in: CGRect(x: 115, y: 30, width: 110, height: 120),
            widthPt: 2.0,
            color: SIMD4(0.2, 0.85, 1.0, 1.0),
            fillTopColor: SIMD4(0.2, 0.85, 1.0, 0.45),
            fillBottomColor: SIMD4(0.2, 0.85, 1.0, 0.0)
        )
        let vec2S = ctx.finishScene()
        let (vec2Img, _) = try comp.encodeOffscreen(scene: vec2S)
        let mae = PixelOracle.meanAbsoluteError(between: blankImg, and: vec2Img) ?? 0
        let diffFillDash = PixelOracle.meanAbsoluteError(between: lineOnlyImg, and: vec2Img) ?? 0
        XCTAssertGreaterThan(mae, 0.015, "Dashed arc + area-fill sparkline must rasterize visibly")
        XCTAssertGreaterThan(diffFillDash, 0.010, "Dashed arc + gradient area-fill must visibly differ from solid arc + line-only sparkline")

        // Verify EDR Liquid Glass specular boost extends rim pixels > 1.0 in .rgba16Float while SDR stays <= 1.0
        comp.enableEDR = true
        ctx.beginFrame(viewportPt: CGSize(width: 220, height: 140), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0.7, 0.7, 0.7, 1.0)
        ctx.addRect(CGRect(x: 0, y: 0, width: 220, height: 140), fill: SIMD4(0.85, 0.85, 0.85, 1.0), layer: .cards)
        ctx.addLiquidGlass(CGRect(x: 30, y: 30, width: 160, height: 80), radiusPt: 24, strength: 1.0, edrSpecularBoost: 0.65, layer: .glassChrome)
        let edrGlassS = ctx.finishScene()
        let (rgbaEDR, _, _, _) = try comp.encodeOffscreenHalfFloat(scene: edrGlassS)
        let maxChan = rgbaEDR.max() ?? 0
        XCTAssertGreaterThan(maxChan, 1.15, "Mode 1 Liquid Glass with edrSpecularBoost must emit specular rim > 1.15 in rgba16Float (got \(maxChan))")

        // Verify SDR Mode 1 Liquid Glass (edrSpecularBoost == 0) remains strictly clamped <= 1.01
        ctx.beginFrame(viewportPt: CGSize(width: 220, height: 140), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0.7, 0.7, 0.7, 1.0)
        ctx.addRect(CGRect(x: 0, y: 0, width: 220, height: 140), fill: SIMD4(0.85, 0.85, 0.85, 1.0), layer: .cards)
        ctx.addLiquidGlass(CGRect(x: 30, y: 30, width: 160, height: 80), radiusPt: 24, strength: 1.0, edrSpecularBoost: 0.0, layer: .glassChrome)
        let sdrGlassS = ctx.finishScene()
        let (rgbaSDR, _, _, _) = try comp.encodeOffscreenHalfFloat(scene: sdrGlassS)
        let maxSDR = rgbaSDR.max() ?? 0
        XCTAssertLessThanOrEqual(maxSDR, 1.01, "Mode 1 Liquid Glass with edrSpecularBoost=0 must remain SDR-clamped <= 1.0")

        // Also render Blueprints #7 and #8 into a real Metal scene to prove zero crashes & valid hit regions
        ctx.beginFrame(viewportPt: CGSize(width: 900, height: 600), scale: 2.0, isLightMode: false, time: 0)
        gridBP.draw(into: ctx, boundsPt: CGRect(x: 0, y: 0, width: 450, height: 600), hoveredID: nil)
        splitBP.draw(into: ctx, boundsPt: CGRect(x: 450, y: 0, width: 450, height: 600), hoveredID: nil)
        let bpScene = ctx.finishScene()
        XCTAssertGreaterThanOrEqual(bpScene.hitRegions.count, 16)
    }

    func testWave3ShaderProbeFloat32MathOracleAndExplicitShaderEffect() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }

        // 1. ShaderProbe (.rgba32Float): directly execute live ZeroKitShaders.source helpers on GPU
        let probe = try ShaderProbe(device: dev)
        let sdfOut = try probe.evaluate1D(sampleCount: 4, includeZeroKitCoreHelpers: true) {
            """
            float2 halfSz = float2(20.0, 20.0);
            float r = 8.0;
            if (idx == 0u) {
                // Center of 40x40 box -> exact interior distance -20.0
                float3 s = appleSupercircleSDF(float2(0.0, 0.0), halfSz, r);
                return float4(s.x, s.y, s.z, 1.0);
            } else if (idx == 1u) {
                // Right boundary -> d == 0.0, outward normal (+1, 0)
                float3 s = appleSupercircleSDF(float2(20.0, 0.0), halfSz, r);
                return float4(s.x, s.y, s.z, 1.0);
            } else if (idx == 2u) {
                // 10pt outside right boundary -> d == +10.0, normal (+1, 0)
                float3 s = appleSupercircleSDF(float2(30.0, 0.0), halfSz, r);
                return float4(s.x, s.y, s.z, 1.0);
            } else {
                // Exact 3x3 vibrant rim matrix check on (0.5, 0.25, 0.1)
                float3 rim = appleVibrantRimColor(float3(0.5, 0.25, 0.1));
                return float4(rim, 1.0);
            }
            """
        }
        XCTAssertEqual(sdfOut.count, 4)
        XCTAssertEqual(sdfOut[0].x, -20.0, accuracy: 1e-3, "Supercircle SDF at center must be exact -20.0 (signed .rgba32Float)")
        try ShaderProbe.assertClose(sdfOut[1], expected: SIMD4(0.0, 1.0, 0.0, 1.0), tolerance: 1e-3, label: "supercircle_edge")
        try ShaderProbe.assertClose(sdfOut[2], expected: SIMD4(10.0, 1.0, 0.0, 1.0), tolerance: 1e-3, label: "supercircle_outside")

        // Independent Swift reference calculation for appleVibrantRimColor(0.5, 0.25, 0.1)
        let refR: Float = 0.5 * 1.1202 + 0.25 * (-0.1894) + 0.1 * (-0.0190) + 0.1471
        let refG: Float = 0.5 * (-0.0563) + 0.25 * 0.9871 + 0.1 * (-0.0191) + 0.1471
        let refB: Float = 0.5 * (-0.0563) + 0.25 * (-0.1893) + 0.1 * 1.1574 + 0.1471
        try ShaderProbe.assertClose(sdfOut[3], expected: SIMD4(refR, refG, refB, 1.0), tolerance: 1e-4, label: "vibrant_rim_matrix")

        // 2. Explicit ShaderEffect: user-declared Params struct, .rgba32Float probe + CompositorRenderHooks (SDR & EDR!)
        struct ExplicitEffectParams {
            var color: SIMD4<Float>
            var gain: Float
            var _pad0: Float = 0
            var _pad1: Float = 0
            var _pad2: Float = 0
        }
        let effectMSL = """
        struct ExplicitEffectParams {
            float4 color;
            float gain;
            float _pad0;
            float _pad1;
            float _pad2;
        };
        fragment float4 customWaveEffect(
            ZeroKitEffectVertexOut in [[stage_in]],
            constant ExplicitEffectParams& params [[buffer(0)]]
        ) {
            return float4(params.color.rgb * params.gain, params.color.a);
        }
        """
        let effect = try ShaderEffect(device: dev, mslSource: effectMSL, fragmentFunction: "customWaveEffect", blendMode: .opaque)
        let queue = try XCTUnwrap(dev.makeCommandQueue())
        let f32 = try effect.encodeOffscreenFloat32(
            commandQueue: queue,
            width: 4,
            height: 2,
            uniforms: ExplicitEffectParams(color: SIMD4(-0.5, 1.25, 0.75, 1.0), gain: 2.0)
        )
        XCTAssertEqual(f32.count, 8)
        try ShaderProbe.assertClose(f32[0], expected: SIMD4(-1.0, 2.5, 1.5, 1.0), tolerance: 1e-4, label: "explicit_shader_effect_f32")

        // Wire into CompositorRenderHooks.preGlass in EDR (.rgba16Float) mode and verify HDR output > 1.5!
        let comp = try Compositor(device: dev)
        comp.enableEDR = true
        comp.renderHooks = CompositorRenderHooks(preGlass: { pass in
            effect.encode(into: pass, uniforms: ExplicitEffectParams(color: SIMD4(0.9, 0.4, 0.2, 1.0), gain: 2.0))
        })
        let ctx = RenderContext(atlas: comp.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0, 0, 0, 1)
        let hookScene = ctx.finishScene()
        let (hdrOut, _, _, _) = try comp.encodeOffscreenHalfFloat(scene: hookScene)
        let maxR = stride(from: 0, to: hdrOut.count, by: 4).map { hdrOut[$0] }.max() ?? 0
        XCTAssertGreaterThan(maxR, 1.7, "ShaderEffect in preGlass EDR hook must emit HDR R > 1.7 (got \(maxR))")

        // 3. Verify ShaderEffect in multi-pass `.overlay` hook writes to targetTexture (visible above glass!)
        //    AND unpadded struct (size < stride) copies safely without out-of-bounds reads, AND NaN expected fails assertClose.
        struct UnpaddedParams {
            var color: SIMD4<Float>
            var gain: Float // size=20, stride=32!
        }
        let unpaddedMSL = """
        struct UnpaddedParams {
            float4 color;
            float gain;
        };
        fragment float4 overlayBannerEffect(
            ZeroKitEffectVertexOut in [[stage_in]],
            constant UnpaddedParams& params [[buffer(0)]]
        ) {
            return float4(params.color.rgb * params.gain, params.color.a);
        }
        """
        let overlayEff = try ShaderEffect(device: dev, mslSource: unpaddedMSL, fragmentFunction: "overlayBannerEffect", blendMode: .opaque)
        comp.enableEDR = false
        comp.renderHooks = CompositorRenderHooks(overlay: { pass in
            overlayEff.encode(into: pass, uniforms: UnpaddedParams(color: SIMD4(0.2, 0.9, 0.3, 1.0), gain: 1.0))
        })
        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0, 0, 0, 1)
        // Force multi-pass pipeline by emitting Liquid Glass, then overlay hook MUST still render visibly on top!
        ctx.addLiquidGlass(CGRect(x: 8, y: 8, width: 48, height: 48), radiusPt: 10, layer: .glassChrome)
        let multiOverlayScene = ctx.finishScene()
        let (ovImg, _) = try comp.encodeOffscreen(scene: multiOverlayScene)
        let ovLuma = PixelOracle.averageLuminance(in: ovImg)
        XCTAssertGreaterThan(ovLuma, 0.45, "Multi-pass .overlay hook must render into targetTexture (not stale sceneTexture)")

        // assertClose must reject NaN expected or negative tolerance
        XCTAssertThrowsError(try ShaderProbe.assertClose(SIMD4(1, 0, 0, 1), expected: SIMD4(.nan, 0, 0, 1)))
        XCTAssertThrowsError(try ShaderProbe.assertClose(SIMD4(1, 0, 0, 1), expected: SIMD4(1, 0, 0, 1), tolerance: -0.1))
    }

    func testWave4ComputeKernelCanvasCameraNodeGraphAndAXAnnouncements() throws {
        // 1. CanvasCamera: cursor-anchored zoom invariance, pan inertia -> 0 Hz idle, fitToWorldRect & LOD grid
        var cam = CanvasCamera(originWorldPt: CGPoint(x: 100, y: 50), zoom: 1.0)
        let pivot = CGPoint(x: 320, y: 180)
        let worldBefore = cam.screenToWorld(pivot)
        cam.zoom(by: 2.5, aroundScreenPt: pivot)
        let worldAfter1 = cam.screenToWorld(pivot)
        XCTAssertEqual(worldBefore.x, worldAfter1.x, accuracy: 1e-3, "Cursor-anchored zoom must preserve world X under cursor")
        XCTAssertEqual(worldBefore.y, worldAfter1.y, accuracy: 1e-3, "Cursor-anchored zoom must preserve world Y under cursor")
        cam.zoom(by: 0.2, aroundScreenPt: pivot)
        let worldAfter2 = cam.screenToWorld(pivot)
        XCTAssertEqual(worldBefore.x, worldAfter2.x, accuracy: 1e-3)
        XCTAssertEqual(worldBefore.y, worldAfter2.y, accuracy: 1e-3)

        // Pan inertia must coast and settle cleanly to isAnimating == false (0 Hz idle)
        cam.endPan(velocityScreenPtPerSec: SIMD2<Float>(600, -400))
        XCTAssertTrue(cam.isAnimating)
        for _ in 0..<240 { _ = cam.step(dt: 1.0 / 120.0) }
        XCTAssertFalse(cam.isAnimating, "Camera inertia must settle cleanly to 0 Hz idle")

        // Adaptive grid step keeps on-screen pitch >= minScreenStepPt
        cam.setZoom(0.15, aroundScreenPt: .zero, animated: false)
        let gridW = cam.adaptiveGridStep(baseWorldStep: 32, minScreenStepPt: 18)
        XCTAssertGreaterThanOrEqual(gridW * CGFloat(cam.zoom), 18.0)

        // 2. InfiniteCanvasNodeGraphBlueprint (#9): drag node + coalesced undo/redo + marquee + Fit All
        let graph = InfiniteCanvasNodeGraphBlueprint()
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)
        let graphBounds = CGRect(x: 0, y: 0, width: 960, height: 600)
        ctx.beginFrame(viewportPt: graphBounds.size, scale: 2.0, isLightMode: false, time: 0)
        graph.draw(into: ctx, boundsPt: graphBounds, hoveredID: nil)
        let gScene = ctx.finishScene()
        XCTAssertEqual(gScene.hitRegions.count, graph.nodes.count)

        let origPos = graph.nodes[0].positionWorldPt
        let nodeCenterScreen = graph.camera.worldToScreen(CGPoint(x: origPos.x + 40, y: origPos.y + 30))
        XCTAssertTrue(graph.handlePointerDown(at: nodeCenterScreen))
        for step in 1...10 {
            graph.handlePointerDrag(to: CGPoint(x: nodeCenterScreen.x + CGFloat(step * 5), y: nodeCenterScreen.y))
        }
        graph.handlePointerUp()
        XCTAssertEqual(graph.nodes[0].positionWorldPt.x, origPos.x + 50, accuracy: 0.5)
        XCTAssertEqual(graph.history.undoCount, 1, "Continuous node drag must coalesce to 1 undo step")
        XCTAssertTrue(graph.handleKeyDown(KeyEvent(keyCode: 6, characters: "z", charactersIgnoringModifiers: "z", modifiers: [.command])))
        XCTAssertEqual(graph.nodes[0].positionWorldPt.x, origPos.x, accuracy: 0.5)
        XCTAssertTrue(graph.handleKeyDown(KeyEvent(keyCode: 6, characters: "Z", charactersIgnoringModifiers: "z", modifiers: [.command, .shift])))
        XCTAssertEqual(graph.nodes[0].positionWorldPt.x, origPos.x + 50, accuracy: 0.5)

        // 3. ComputeKernel + StorageBuffer: real 1D Metal GPU compute with unpadded struct (size < stride)
        struct ComputeParams {
            var bias: SIMD4<Float>
            var scale: Float // size=20, stride=32
        }
        let computeMSL = """
        struct ComputeParams {
            float4 bias;
            float scale;
        };
        kernel void affineVec4(
            device const float4* src [[buffer(0)]],
            device float4* dst [[buffer(1)]],
            constant ComputeParams& p [[buffer(2)]],
            uint gid [[thread_position_in_grid]]
        ) {
            if (gid >= 1024u) return;
            dst[gid] = src[gid] * p.scale + p.bias;
        }
        """
        let kernel = try ComputeKernel(device: dev, mslSource: computeMSL, kernelFunction: "affineVec4")
        let inVals = (0..<1024).map { i in SIMD4<Float>(Float(i), -Float(i) * 0.5, 1.0, 2.0) }
        let srcBuf = try StorageBuffer<SIMD4<Float>>(device: dev, elements: inVals)
        let dstBuf = try StorageBuffer<SIMD4<Float>>(device: dev, count: 1024, repeating: .zero)
        let queue = try XCTUnwrap(dev.makeCommandQueue())
        try kernel.runSync1D(
            commandQueue: queue,
            count: 1024,
            buffers: [srcBuf.buffer, dstBuf.buffer],
            uniforms: ComputeParams(bias: SIMD4(10, -2, 0.5, 0), scale: 3.0)
        )
        let outVals = dstBuf.snapshot()
        XCTAssertEqual(outVals.count, 1024)
        try ShaderProbe.assertClose(outVals[0], expected: SIMD4(10, -2, 3.5, 6.0), tolerance: 1e-4, label: "compute_0")
        try ShaderProbe.assertClose(outVals[513], expected: SIMD4(513 * 3 + 10, -513 * 1.5 - 2, 3.5, 6.0), tolerance: 1e-3, label: "compute_513")

        // 4. ComputeKernel 2D texture generation inside CompositorRenderHooks.preGlass refracted by Liquid Glass
        let texMSL = """
        kernel void fillGradientTex(
            texture2d<float, access::write> outTex [[texture(0)]],
            uint2 gid [[thread_position_in_grid]]
        ) {
            if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) return;
            float2 uv = float2(gid) / float2(max(1u, outTex.get_width()), max(1u, outTex.get_height()));
            outTex.write(float4(uv.x, uv.y, 0.85, 1.0), gid);
        }
        """
        let texKernel = try ComputeKernel(device: dev, mslSource: texMSL, kernelFunction: "fillGradientTex")
        let tDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 64, height: 64, mipmapped: false)
        tDesc.usage = [.shaderWrite, .shaderRead]
        tDesc.storageMode = .private
        let genTex = try XCTUnwrap(dev.makeTexture(descriptor: tDesc))
        let blitEff = try ShaderEffect(
            device: dev,
            mslSource: """
            fragment float4 sampleGen(ZeroKitEffectVertexOut in [[stage_in]], texture2d<float> t [[texture(0)]]) {
                constexpr sampler s(mag_filter::linear, min_filter::linear);
                return t.sample(s, in.uv);
            }
            """,
            fragmentFunction: "sampleGen",
            blendMode: .opaque
        )
        comp.renderHooks = CompositorRenderHooks(preGlass: { pass in
            _ = texKernel.dispatch2D(commandBuffer: pass.commandBuffer, width: 64, height: 64, textures: [genTex])
            return blitEff.encode(into: pass, textures: [genTex])
        })
        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.addLiquidGlass(CGRect(x: 8, y: 8, width: 48, height: 48), radiusPt: 12, layer: .glassChrome)
        let computeGlassScene = ctx.finishScene()
        let (cgImg, _) = try comp.encodeOffscreen(scene: computeGlassScene)
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: cgImg), 0.15)

        // 5. VoiceOver live announcement hook on ZeroKitCanvasView
        let canvas = try ZeroKitCanvasView(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        var announced: (String, NSAccessibilityPriorityLevel)?
        canvas.axBridge.onAnnouncementPosted = { msg, prio in announced = (msg, prio) }
        canvas.announceForAccessibility("Graph fitted to 100%", priority: .high)
        XCTAssertEqual(announced?.0, "Graph fitted to 100%")
        XCTAssertEqual(announced?.1, .high)

        // 6. Wave 4 Astra hardening invariants: storage bounds, camera NaN/large-world precision,
        //    duplicate node IDs, offscreen Bézier culling, and inline TestHarness initializer
        XCTAssertThrowsError(try StorageBuffer<Float>(device: dev, count: -1, repeating: 0))
        let zeroBuf = try StorageBuffer<Float>(device: dev, count: 0, repeating: 1.0)
        XCTAssertEqual(zeroBuf.count, 0)
        XCTAssertTrue(zeroBuf.snapshot().isEmpty)

        var badCam = CanvasCamera(originWorldPt: CGPoint(x: 100, y: 200), zoom: 1.0)
        badCam.pan(byScreenDelta: CGPoint(x: CGFloat.nan, y: 10))
        badCam.setZoom(.nan, aroundScreenPt: CGPoint(x: 50, y: 50), animated: true)
        badCam.animateTo(originWorldPt: CGPoint(x: CGFloat.infinity, y: 0), zoom: 2.0)
        XCTAssertFalse(badCam.isAnimating, "Non-finite camera inputs must never trap renderer in infinite animation")
        XCTAssertEqual(badCam.originWorldPt.x, 100, accuracy: 1e-6)

        // Large-world Double-precision spring fit (would lose ~2pt precision if truncated to Float32!)
        var bigCam = CanvasCamera(originWorldPt: CGPoint(x: 20_000_000, y: 20_000_000), zoom: 1.0)
        let farTarget = CGRect(x: 20_000_500.25, y: 20_000_250.75, width: 200, height: 100)
        bigCam.fitToWorldRect(farTarget, viewportPt: CGSize(width: 800, height: 600), paddingPt: 40, animated: true)
        _ = bigCam.step(dt: 1.0 / 120.0, reduceMotion: true)
        let centerScreen = bigCam.worldToScreen(CGPoint(x: farTarget.midX, y: farTarget.midY))
        XCTAssertEqual(centerScreen.x, 400, accuracy: 0.05)
        XCTAssertEqual(centerScreen.y, 300, accuracy: 0.05)

        // Duplicate node IDs + 200 offscreen edges must not trap or emit offscreen Bézier quads
        let dupNodes = [
            InfiniteCanvasNodeGraphBlueprint.Node(id: "dup", title: "A", subtitle: "1", positionWorldPt: CGPoint(x: 10_000, y: 10_000)),
            InfiniteCanvasNodeGraphBlueprint.Node(id: "dup", title: "B", subtitle: "2", positionWorldPt: CGPoint(x: 10_400, y: 10_000)),
            InfiniteCanvasNodeGraphBlueprint.Node(id: "far2", title: "C", subtitle: "3", positionWorldPt: CGPoint(x: 10_800, y: 10_000))
        ]
        let offscreenEdges = (0..<200).map { _ in InfiniteCanvasNodeGraphBlueprint.Edge(from: "dup", to: "far2") }
        let cullGraph = InfiniteCanvasNodeGraphBlueprint(nodes: dupNodes, edges: offscreenEdges)
        XCTAssertEqual(cullGraph.nodes.count, 2, "Duplicate node IDs must deduplicate on init")
        ctx.beginFrame(viewportPt: CGSize(width: 600, height: 400), scale: 1.0, isLightMode: false, time: 0)
        cullGraph.draw(into: ctx, boundsPt: CGRect(x: 0, y: 0, width: 600, height: 400), hoveredID: nil)
        let culledScene = ctx.finishScene()
        // Only background rect + dot grid — ZERO Bézier segments (would be 200 * 24 = 4800 if unculled!)
        XCTAssertLessThan(culledScene.cachedTotalUIInstances, 1000, "Offscreen Bézier edges must be culled before 24-segment subdivision")

        // Inline closure-based TestHarness convenience init
        var inlineClicked = ""
        let inlineHarness = try TestHarness(
            viewportPt: CGSize(width: 320, height: 200),
            buildScene: { rctx, vp, _, _, _ in
                rctx.addRect(CGRect(origin: .zero, size: vp), radiusPt: 0, fill: rctx.palette.canvasBg, layer: .baseChrome)
                rctx.addRect(CGRect(x: 20, y: 20, width: 100, height: 36), radiusPt: 8, fill: rctx.palette.accent, layer: .baseChrome)
                rctx.registerHit(HitRegion(id: "inline_ok", rectPt: CGRect(x: 20, y: 20, width: 100, height: 36), role: .button, label: "OK"))
            },
            onAction: { id in inlineClicked = id }
        )
        let _ = try inlineHarness.renderFrame()
        let rep = try inlineHarness.auditInvariants()
        XCTAssertTrue(rep.passed, "Inline harness invariants failed: \(rep.violations)")
        let clickRes = try inlineHarness.click(id: "inline_ok")
        XCTAssertTrue(clickRes.dispatched)
        XCTAssertEqual(inlineClicked, "inline_ok")
    }

    @MainActor
    func testWave5TextBufferWhiteboardAndVoiceOverRotors() throws {
        // 1. TextBuffer UTF-16 piece-table engine (insert, delete, replace, surrogate safety, line index, O(pieces) undo/redo, 5 MB speed)
        let buf = TextBuffer("Hello\nWorld\nZeroKit 🚀")
        XCTAssertEqual(buf.lineCount, 3)
        XCTAssertEqual(buf.lineText(forLine: 0), "Hello")
        XCTAssertEqual(buf.lineText(forLine: 1), "World")
        XCTAssertEqual(buf.lineText(forLine: 2), "ZeroKit 🚀")
        XCTAssertEqual(buf.lineAndColumn(forUTF16Offset: 6).line, 1)
        XCTAssertEqual(buf.lineAndColumn(forUTF16Offset: 6).column, 0)
        XCTAssertEqual(buf.utf16Offset(line: 2, column: 8), 20)
        // Surrogate-pair boundary safety (🚀 starts at UTF-16 offset 20, trailing surrogate at 21)
        XCTAssertEqual(buf.snapToUnicodeScalarBoundary(21), 20)

        buf.insert(" Native", atUTF16: 5)
        XCTAssertEqual(buf.lineText(forLine: 0), "Hello Native")
        buf.replace(utf16Range: 13..<18, with: "Metal\n120Hz")
        XCTAssertEqual(buf.lineCount, 4)
        XCTAssertEqual(buf.lineText(forLine: 1), "Metal")
        XCTAssertEqual(buf.lineText(forLine: 2), "120Hz")
        XCTAssertTrue(buf.undo())
        XCTAssertEqual(buf.lineCount, 3)
        XCTAssertEqual(buf.lineText(forLine: 1), "World")
        XCTAssertTrue(buf.redo())
        XCTAssertEqual(buf.lineCount, 4)

        // 5 MB document O(1) load + 50 mid-file edits stay under 15 ms with compact piece table
        let bigLine = String(repeating: "ZeroKit Metal Piece Table 120Hz ", count: 4) + "\n"
        let bigDoc = String(repeating: bigLine, count: 40_000) // ~5.1 MB, 40,000 lines
        let bigBuf = TextBuffer(bigDoc)
        XCTAssertEqual(bigBuf.lineCount, 40_001)
        let t0 = CFAbsoluteTimeGetCurrent()
        for i in 0..<50 {
            bigBuf.insert("x", atUTF16: 2_500_000 + i)
        }
        let editMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        XCTAssertLessThan(editMs, 25.0 * Self.ciTimeScale, "50 sequential mid-file inserts into 5 MB buffer took \(editMs)ms")
        XCTAssertLessThan(bigBuf.pieceCount, 12, "Adjacent appends must coalesce into one .added piece")

        // 2. Blueprint #10: tldraw-style InfiniteCanvasWhiteboardBlueprint (tools, bound arrows, resize, freehand ink, undo/redo, +500 culling)
        let wb = InfiniteCanvasWhiteboardBlueprint()
        let harness = try TestHarness(
            viewportPt: CGSize(width: 1200, height: 760),
            buildScene: { ctx, vp, hoveredID, _, focusedID in
                wb.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp), hoveredID: hoveredID, focusedID: focusedID)
            },
            onAction: { id in _ = wb.handleAction(id: id) }
        )
        let (_, _, initialMetrics) = try harness.renderFrame()
        let rep = try harness.auditInvariants()
        XCTAssertTrue(rep.passed, "InfiniteCanvasWhiteboardBlueprint invariants failed: \(rep.violations)")
        XCTAssertLessThan(initialMetrics.cpuEncodeMs, 8.33 * Self.ciTimeScale)

        // Tool switching via shortcut & sticky note creation + undo
        XCTAssertTrue(wb.handleKeyDown(KeyEvent(keyCode: 45, characters: "n", charactersIgnoringModifiers: "n", modifiers: [])))
        XCTAssertEqual(wb.activeTool, .stickyNote)
        let countBefore = wb.state.shapes.count
        XCTAssertTrue(wb.handlePointerDown(at: CGPoint(x: 600, y: 360), clickCount: 1))
        XCTAssertEqual(wb.state.shapes.count, countBefore + 1)
        XCTAssertTrue(wb.handleAction(id: "wb_undo"))
        XCTAssertEqual(wb.state.shapes.count, countBefore)
        XCTAssertTrue(wb.handleAction(id: "wb_redo"))
        XCTAssertEqual(wb.state.shapes.count, countBefore + 1)

        // +500 Stress City viewport culling & 120 Hz encode budget
        wb.spawnStressCity(count: 500)
        let (_, _, stressMetrics) = try harness.renderFrame()
        XCTAssertGreaterThan(wb.lastTotalCount, 500)
        XCTAssertLessThan(wb.lastVisibleCount, 180, "500-shape stress city must cull offscreen shapes & arrows")
        XCTAssertLessThan(stressMetrics.cpuEncodeMs, 8.33 * Self.ciTimeScale)

        // 3. macOS VoiceOver Custom Rotors (Headings + Links + filterString + next/previous)
        let rotorHarness = try TestHarness(
            viewportPt: CGSize(width: 640, height: 400),
            buildScene: { ctx, vp, _, _, _ in
                ctx.addRect(CGRect(origin: .zero, size: vp), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "h_intro", rectPt: CGRect(x: 20, y: 20, width: 200, height: 28), role: .heading, label: "Introduction"))
                ctx.registerHit(HitRegion(id: "h_metal", rectPt: CGRect(x: 20, y: 80, width: 200, height: 28), role: .heading, label: "Metal Compositor"))
                ctx.registerHit(HitRegion(id: "link_docs", rectPt: CGRect(x: 20, y: 140, width: 160, height: 24), role: .link, label: "ZeroKit Docs"))
            }
        )
        _ = try rotorHarness.renderFrame()
        let rotors = rotorHarness.canvasView.accessibilityCustomRotors()
        XCTAssertEqual(rotors.count, 3)

        let nextParams = NSAccessibilityCustomRotor.SearchParameters()
        nextParams.searchDirection = .next
        let firstHeading = rotorHarness.canvasView.axBridge.searchRotor(kind: .headings, parameters: nextParams)
        XCTAssertEqual((firstHeading?.targetElement as? ZeroKitAXElement)?.regionID, "h_intro")

        nextParams.currentItem = firstHeading
        let secondHeading = rotorHarness.canvasView.axBridge.searchRotor(kind: .headings, parameters: nextParams)
        XCTAssertEqual((secondHeading?.targetElement as? ZeroKitAXElement)?.regionID, "h_metal")

        let prevParams = NSAccessibilityCustomRotor.SearchParameters()
        prevParams.searchDirection = .previous
        prevParams.currentItem = secondHeading
        let backHeading = rotorHarness.canvasView.axBridge.searchRotor(kind: .headings, parameters: prevParams)
        XCTAssertEqual((backHeading?.targetElement as? ZeroKitAXElement)?.regionID, "h_intro")

        let filterParams = NSAccessibilityCustomRotor.SearchParameters()
        filterParams.searchDirection = .next
        filterParams.filterString = "docs"
        let linkHit = rotorHarness.canvasView.axBridge.searchRotor(kind: .links, parameters: filterParams)
        XCTAssertEqual((linkHit?.targetElement as? ZeroKitAXElement)?.regionID, "link_docs")

        // 4. Wave 5 Astra hardening invariants: surrogate-safe edits, non-undo redo clear,
        //    provisional arrow cancel preserves redo, globally unique IDs across reloaded boards, stale rotor press rejection
        let emoBuf = TextBuffer("🚀")
        emoBuf.insert("x", atUTF16: 1) // splits surrogate -> snaps cleanly to 0
        XCTAssertEqual(emoBuf.fullString(), "x🚀")
        let redoBuf = TextBuffer("a")
        redoBuf.insert("b", atUTF16: 1)
        XCTAssertTrue(redoBuf.undo())
        redoBuf.insert("c", atUTF16: 1, recordUndo: false)
        XCTAssertFalse(redoBuf.canRedo, "Non-undo mutation must clear stale redo stack")
        XCTAssertEqual(redoBuf.fullString(), "ac")

        // Cancelled zero-length arrow must preserve redo stack!
        let wbRedo = InfiniteCanvasWhiteboardBlueprint()
        _ = wbRedo.handleKeyDown(KeyEvent(keyCode: 45, characters: "n", charactersIgnoringModifiers: "n", modifiers: []))
        _ = wbRedo.handlePointerDown(at: CGPoint(x: 500, y: 300), clickCount: 1)
        _ = wbRedo.handleAction(id: "wb_undo")
        XCTAssertTrue(wbRedo.history.canRedo)
        _ = wbRedo.handleAction(id: "wb_tool_arrow")
        _ = wbRedo.handlePointerDown(at: CGPoint(x: 500, y: 300), clickCount: 1)
        wbRedo.handlePointerUp() // zero-length tap cancelled
        XCTAssertTrue(wbRedo.history.canRedo, "Cancelled arrow must NOT wipe redo history")

        // Reloaded board containing rect_101 must never generate duplicate IDs
        let reloaded = InfiniteCanvasWhiteboardBlueprint(initialState: .init(
            shapes: [.init(id: "rect_101", kind: .rectangle, frameWorldPt: CGRect(x: 0, y: 0, width: 100, height: 80))],
            arrows: [],
            strokes: []
        ))
        _ = reloaded.handleAction(id: "wb_tool_rectangle")
        _ = reloaded.handlePointerDown(at: CGPoint(x: 300, y: 300), clickCount: 1)
        reloaded.handlePointerUp()
        let ids = reloaded.state.allItemIDs
        XCTAssertEqual(ids.count, Set(ids).count, "All whiteboard IDs must stay globally unique after reload")
    }

    @MainActor
    func testWave6SnapEngineMinimapJSONAndGPUWaveCanvas() throws {
        // 1. SnapEngine magnetic move & edge resize alignment guides
        let sibling = CGRect(x: 300, y: 200, width: 160, height: 100) // minX=300, midX=380, maxX=460, minY=200, midY=250, maxY=300
        let moving = CGRect(x: 304, y: 410, width: 160, height: 80)   // 4pt away from sibling.minX=300
        let snapRes = SnapEngine.snapMove(candidateRect: moving, targets: [sibling], thresholdWorldPt: 6.5)
        XCTAssertEqual(snapRes.snappedRect.minX, 300, accuracy: 1e-4, "Moving shape must magnetically snap left edge to sibling")
        XCTAssertEqual(snapRes.guides.count, 1)
        XCTAssertEqual(snapRes.guides.first?.axis, .vertical)
        XCTAssertEqual(snapRes.guides.first?.positionWorldPt ?? -1, 300, accuracy: 1e-4)

        let edgeSnap = SnapEngine.snapEdge(valueWorldPt: 457, axis: .vertical, targets: [sibling], thresholdWorldPt: 6.5, activeSpanMin: 400, activeSpanMax: 480)
        XCTAssertEqual(edgeSnap.snappedValue, 460, accuracy: 1e-4)
        XCTAssertNotNil(edgeSnap.guide)

        // Non-finite inputs must never produce NaN guides
        let nanSnap = SnapEngine.snapMove(candidateRect: CGRect(x: CGFloat.nan, y: 0, width: 100, height: 50), targets: [sibling], thresholdWorldPt: 6.5)
        XCTAssertTrue(nanSnap.guides.isEmpty)

        // 2. Whiteboard JSON export/import roundtrip + Minimap interaction + GPU backdrop toggle
        let wb = InfiniteCanvasWhiteboardBlueprint()
        let json = try XCTUnwrap(wb.exportJSON())
        XCTAssertTrue(json.contains("card_core"))
        let wb2 = InfiniteCanvasWhiteboardBlueprint(initialState: .init(shapes: [], arrows: [], strokes: []))
        XCTAssertTrue(wb2.importJSON(json))
        XCTAssertEqual(wb2.state.shapes.count, wb.state.shapes.count)
        XCTAssertEqual(wb2.state.arrows.count, wb.state.arrows.count)
        XCTAssertEqual(wb2.state.strokes.count, wb.state.strokes.count)
        XCTAssertFalse(wb2.importJSON("{invalid json"))

        // Minimap click jumps camera cleanly
        let harness = try TestHarness(
            viewportPt: CGSize(width: 1200, height: 760),
            buildScene: { ctx, vp, hoveredID, _, focusedID in
                wb.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp), hoveredID: hoveredID, focusedID: focusedID)
            },
            onAction: { id in _ = wb.handleAction(id: id) }
        )
        _ = try harness.renderFrame()
        let rep = try harness.auditInvariants()
        XCTAssertTrue(rep.passed, "Canvas with minimap & GPU pill invariants failed: \(rep.violations)")
        let beforeOrigin = wb.camera.originWorldPt
        // Click top-left corner inside minimap (bounds 1200x760 -> minimap at x: 1020..1184, y: 640..744)
        XCTAssertTrue(wb.handlePointerDown(at: CGPoint(x: 1036, y: 656)))
        wb.handlePointerUp()
        XCTAssertNotEqual(wb.camera.originWorldPt.x, beforeOrigin.x, "Clicking minimap must jump camera position")

        // 3. GPU Wave Compute Backdrop renders non-black refracted Liquid Glass scene on Apple Silicon GPU
        let gpuCtrl = ShowcaseController(swiftUIModel: SwiftUIComparisonModel())
        gpuCtrl.activeTab = .infiniteCanvas
        gpuCtrl.lab14Canvas.gpuBackdropEnabled = true
        gpuCtrl.canvasGPUWave.time = 1.4
        let gpuHarness = try TestHarness(controller: gpuCtrl, viewportPt: CGSize(width: 960, height: 600), scale: 1.0)
        gpuCtrl.canvasView = gpuHarness.canvasView
        // Warmed up on canvasView.didSet -> even Frame 1 encodes cleanly under 120 Hz budget!
        let (gpuImg, _, gpuMetrics) = try gpuHarness.renderFrame()
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: gpuImg), 0.08, "Live GPU compute wave backdrop must render visible wave field behind Liquid Glass cards")
        XCTAssertLessThan(gpuMetrics.cpuEncodeMs, 8.33 * Self.ciTimeScale)

        // 4. Wave 6 Astra hardening: extreme coordinate & negative-size JSON rejection + cancelled gesture rollback + compact phone HUD non-overlap
        let badHugeJSON = """
        {"shapes":[{"id":"huge","kind":"rectangle","frameWorldPt":[[1e20,1e20],[100,100]],"colorIndex":0,"fillStyle":0,"text":""}],"arrows":[],"strokes":[]}
        """
        XCTAssertFalse(wb2.importJSON(badHugeJSON), "Extreme out-of-range coordinates must be rejected before history mutation")
        let badNegJSON = """
        {"shapes":[{"id":"neg","kind":"rectangle","frameWorldPt":[[100,100],[-44,44]],"colorIndex":0,"fillStyle":0,"text":""}],"arrows":[],"strokes":[]}
        """
        XCTAssertFalse(wb2.importJSON(badNegJSON), "Negative-width rectangles must be rejected on JSON import")

        // Cancelled rectangle creation must NOT commit any shape or pollute undo/redo!
        let cancelWB = InfiniteCanvasWhiteboardBlueprint()
        let baseShapeCount = cancelWB.state.shapes.count
        _ = cancelWB.handleAction(id: "wb_tool_rectangle")
        XCTAssertTrue(cancelWB.handlePointerDown(at: CGPoint(x: 400, y: 300)))
        cancelWB.cancelPointerGesture()
        XCTAssertEqual(cancelWB.state.shapes.count, baseShapeCount, "Cancelled shape gesture must not commit")
        XCTAssertFalse(cancelWB.history.canUndo, "Cancelled provisional shape must not pollute undo stack")

        // Compact 390pt iPhone viewport must have zero overlapping HUD buttons (0 ghost clicks!)
        let phoneWB = InfiniteCanvasWhiteboardBlueprint()
        let phoneHarness = try TestHarness(
            viewportPt: CGSize(width: 390, height: 680),
            buildScene: { ctx, vp, hov, _, foc in
                phoneWB.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp), hoveredID: hov, focusedID: foc)
            },
            onAction: { id in _ = phoneWB.handleAction(id: id) }
        )
        _ = try phoneHarness.renderFrame()
        let phoneRep = try phoneHarness.auditInvariants()
        XCTAssertTrue(phoneRep.passed, "Compact 390pt iPhone Canvas HUD invariants failed: \(phoneRep.violations)")
    }

    @MainActor
    func testWave7LargeTextEditorBlueprintCanvasNudgeAndZOrder() throws {
        // 1. Blueprint #11: LargeTextEditorBlueprint (25,000 lines, O(visible) draw, live insert/delete/undo/find)
        let doc = LargeTextEditorBlueprint.sampleDocument(lineCount: 25_000)
        let editor = LargeTextEditorBlueprint(initialText: doc)
        XCTAssertEqual(editor.buffer.lineCount, 25_000)

        let edHarness = try TestHarness(
            viewportPt: CGSize(width: 840, height: 520),
            buildScene: { ctx, vp, _, _, _ in
                editor.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp))
            }
        )
        let (_, _, edMetrics) = try edHarness.renderFrame()
        let edRep = try edHarness.auditInvariants()
        XCTAssertTrue(edRep.passed, "LargeTextEditorBlueprint invariants failed: \(edRep.violations)")
        XCTAssertLessThan(editor.lastVisibleLineRange.count, 40, "Must only draw visible lines out of 25,000")
        XCTAssertLessThan(edMetrics.cpuEncodeMs, 8.33 * Self.ciTimeScale)

        // Live editing + undo + findNext
        editor.insertText("/* Metal */ ")
        XCTAssertTrue(editor.buffer.lineText(forLine: 0).hasPrefix("/* Metal */ "))
        XCTAssertTrue(editor.undo())
        XCTAssertFalse(editor.buffer.lineText(forLine: 0).hasPrefix("/* Metal */ "))
        editor.searchQuery = "RenderNode_12000"
        let tFind = CFAbsoluteTimeGetCurrent()
        XCTAssertTrue(editor.findNext())
        let findMs = (CFAbsoluteTimeGetCurrent() - tFind) * 1000.0
        XCTAssertLessThan(findMs, 150.0 * Self.ciTimeScale, "Indexed piece-table findNext across 12,000 lines took \(findMs)ms")
        XCTAssertEqual(editor.buffer.lineAndColumn(forUTF16Offset: editor.selectionUTF16.lowerBound).line, 12_000)

        // Single-line sample doc + overscroll safety + partial surrogate selection safety
        XCTAssertFalse(LargeTextEditorBlueprint.sampleDocument(lineCount: 1).isEmpty)
        let surEd = LargeTextEditorBlueprint(initialText: "A🚀")
        surEd.setSelection(utf16Range: 1..<2) // partial surrogate -> expands cleanly to full emoji 1..<3
        XCTAssertEqual(surEd.selectionUTF16, 1..<3)
        surEd.deleteBackward()
        XCTAssertEqual(surEd.buffer.fullString(), "A", "Deleting partial-surrogate selection must delete emoji, not preceding A")

        // 2. InfiniteCanvasWhiteboardBlueprint keyboard Arrow nudge (1pt & Shift+10pt) + stratum-preserving Z-order Cmd+] / Cmd+[
        let wb = InfiniteCanvasWhiteboardBlueprint()
        wb.selection.handleClick(id: "card_core", orderedIDs: wb.state.allItemIDs, modifiers: [])
        let origX = try XCTUnwrap(wb.state.shapes.first(where: { $0.id == "card_core" })?.frameWorldPt.minX)
        XCTAssertTrue(wb.handleKeyDown(KeyEvent(keyCode: 124, characters: "", charactersIgnoringModifiers: "", modifiers: []))) // Right +1
        XCTAssertEqual(wb.state.shapes.first(where: { $0.id == "card_core" })?.frameWorldPt.minX ?? -1, origX + 1, accuracy: 1e-4)
        XCTAssertTrue(wb.handleKeyDown(KeyEvent(keyCode: 124, characters: "", charactersIgnoringModifiers: "", modifiers: .shift))) // Shift+Right +10
        XCTAssertEqual(wb.state.shapes.first(where: { $0.id == "card_core" })?.frameWorldPt.minX ?? -1, origX + 11, accuracy: 1e-4)

        // Bring Forward (Cmd+]) moves card_core to top of regular shape stratum; Send Backward (Cmd+[) returns it behind siblings while keeping frame_arch in frame stratum
        XCTAssertTrue(wb.handleKeyDown(KeyEvent(keyCode: 30, characters: "]", charactersIgnoringModifiers: "]", modifiers: .command)))
        let regAfterFwd = wb.state.shapes.filter { $0.kind != .frame }
        XCTAssertEqual(regAfterFwd.last?.id, "card_core")
        XCTAssertTrue(wb.handleKeyDown(KeyEvent(keyCode: 33, characters: "[", charactersIgnoringModifiers: "[", modifiers: .command)))
        let regAfterBack = wb.state.shapes.filter { $0.kind != .frame }
        XCTAssertEqual(regAfterBack.first?.id, "card_core")
        XCTAssertEqual(wb.state.shapes.first?.id, "frame_arch", "Frames stay in frame stratum")
        XCTAssertTrue(wb.handleAction(id: "wb_undo"))
        XCTAssertEqual(wb.state.shapes.filter { $0.kind != .frame }.last?.id, "card_core")
        // Sending an already-backmost card backward must be a no-op that preserves redo!
        wb.selection.handleClick(id: "card_camera", orderedIDs: wb.state.allItemIDs, modifiers: [])
        XCTAssertTrue(wb.history.canRedo)
        wb.reorderSelection(forward: false)
        XCTAssertTrue(wb.history.canRedo, "No-op reorder must not destroy redo stack")
    }

    @MainActor
    func testWave8ZeroKitThemeTokensAndLivePaletteSwitching() throws {
        // 1. All 13 built-in presets (6 core + 7 macOS accent themes) resolve cleanly across Dark/Light & Accessibility
        XCTAssertEqual(Theme.allPresets.count, 13)
        for preset in Theme.allPresets {
            let dark = preset.resolvePalette(isLight: false)
            let light = preset.resolvePalette(isLight: true)
            XCTAssertFalse(dark.isLight)
            XCTAssertTrue(light.isLight)
            XCTAssertGreaterThanOrEqual(preset.radius(16), 0)
            XCTAssertEqual(preset.radius(-10), 0)
            XCTAssertEqual(preset.radius(.nan), 0)

            let accessible = preset.resolvePalette(isLight: false, reduceTransparency: true, increaseContrast: true)
            XCTAssertEqual(accessible.surface.w, 1.0, accuracy: 1e-4, "Reduce Transparency must force opaque surface on \(preset.id)")
            XCTAssertGreaterThanOrEqual(Theme.contrastRatio(accessible.textPrimary, accessible.canvasBg), 7.0)
            XCTAssertGreaterThanOrEqual(Theme.contrastRatio(accessible.textSecondary, accessible.canvasBg), 7.0)
            XCTAssertGreaterThanOrEqual(Theme.contrastRatio(accessible.textMuted, accessible.canvasBg), 7.0)

            // Accessible foreground on accent must guarantee >= 4.5:1 WCAG AA contrast across every preset
            for pal in [dark, light] {
                let fg = Theme.accessibleForeground(on: pal.accent)
                XCTAssertGreaterThanOrEqual(
                    Theme.contrastRatio(fg, pal.accent), 4.5,
                    "Accessible foreground on \(preset.id) (\(pal.isLight ? "light" : "dark")) accent failed 4.5:1"
                )
            }
        }

        // High-Contrast preset must strictly satisfy WCAG AAA (>= 7.0:1) across primary, secondary & muted text in Dark & Light
        for isLight in [false, true] {
            let hc = Theme.highContrast.resolvePalette(isLight: isLight)
            XCTAssertGreaterThanOrEqual(Theme.contrastRatio(hc.textPrimary, hc.canvasBg), 7.0)
            XCTAssertGreaterThanOrEqual(Theme.contrastRatio(hc.textSecondary, hc.canvasBg), 7.0)
            XCTAssertGreaterThanOrEqual(Theme.contrastRatio(hc.textMuted, hc.canvasBg), 7.0)
        }

        // Non-finite init parameters clamp cleanly
        let weird = Theme(id: "weird", displayName: "Weird", radiusScale: .nan, glassStrength: -.infinity)
        XCTAssertEqual(weird.radiusScale, 1.0)
        XCTAssertEqual(weird.glassStrength, 1.0)

        // 2. Setting ctx.theme INSIDE buildScene immediately updates ctx.palette & rendered pixels on Frame 1!
        var activeTheme: Theme = .midnightOLED
        var previewRadius: Float = -1
        let harness = try TestHarness(
            viewportPt: CGSize(width: 240, height: 160),
            buildScene: { ctx, vp, _, _, _ in
                ctx.theme = activeTheme
                ctx.skipDefaultBackdrop = true
                ctx.addRect(CGRect(origin: .zero, size: vp), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                ctx.withTheme(.graphite) {
                    previewRadius = ctx.themeRadius(20)
                }
            }
        )
        harness.canvasView.isLightMode = false
        let (oledImg, _, _) = try harness.renderFrame()
        XCTAssertEqual(previewRadius, 20.0 * Theme.graphite.radiusScale, accuracy: 1e-3)
        XCTAssertLessThan(PixelOracle.averageLuminance(in: oledImg), 0.01, "Midnight OLED dark canvas must render pure black")

        activeTheme = .editorial
        harness.canvasView.isLightMode = true
        let (paperImg, _, _) = try harness.renderFrame()
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: paperImg), 0.85, "Warm Paper light canvas must render warm bright paper")
    }

    @MainActor
    func testWave9DataTableVirtualAndSettingsWindowBlueprints() throws {
        // 1. Blueprint #12: DataTableVirtualBlueprint (100,000 rows, O(visible) draw, sort, filter, resize, keyboard nav)
        let table = DataTableVirtualBlueprint(rowCount: 100_000)
        XCTAssertEqual(table.rows.count, 100_000)
        XCTAssertEqual(table.filteredIndices.count, 100_000)

        let dtHarness = try TestHarness(
            viewportPt: CGSize(width: 960, height: 560),
            buildScene: { ctx, vp, hov, _, foc in
                ctx.theme = .graphite
                table.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp).insetBy(dx: 12, dy: 12), hoveredID: hov, focusedID: foc)
            },
            onAction: { id in _ = table.handleAction(id: id) }
        )
        let (_, _, dtMetrics) = try dtHarness.renderFrame()
        let dtRep = try dtHarness.auditInvariants()
        XCTAssertTrue(dtRep.passed, "DataTableVirtualBlueprint invariants failed: \(dtRep.violations)")
        XCTAssertLessThan(table.lastVisibleRowRange.count, 30, "100k table must draw strictly O(visible rows)")
        XCTAssertLessThan(dtMetrics.cpuEncodeMs, 8.33 * Self.ciTimeScale)

        // Scroll mid-table and verify zero ghost clicks between body rows and sticky header
        table.scrollY.offset = 50_000
        _ = try dtHarness.renderFrame()
        let midRep = try dtHarness.auditInvariants()
        XCTAssertTrue(midRep.passed, "Scrolled DataTableVirtualBlueprint invariants failed: \(midRep.violations)")

        // Click sort by latency (asc then desc) + status filter + search
        let sortClick = try dtHarness.click(id: "dt_sort_p95 (ms)")
        XCTAssertTrue(sortClick.dispatched)
        XCTAssertEqual(table.sortColumn, .latency)
        XCTAssertTrue(table.sortAscending)
        let firstLat = table.rows[table.filteredIndices[0]].latencyMs
        let lastLat = table.rows[table.filteredIndices[table.filteredIndices.count - 1]].latencyMs
        XCTAssertLessThanOrEqual(firstLat, lastLat)

        let incClick = try dtHarness.click(id: "dt_filter_incident")
        XCTAssertTrue(incClick.dispatched)
        XCTAssertEqual(table.statusFilter, .incident)
        XCTAssertGreaterThan(table.filteredIndices.count, 1000)
        XCTAssertTrue(table.filteredIndices.prefix(20).allSatisfy { table.rows[$0].status == .incident })

        // Keyboard navigation (Down, End, Home, Esc) + Astra regressions (Shift-click across scroll, stale row after filter, End with active wheel target)
        XCTAssertTrue(table.handleKeyDown(KeyEvent(keyCode: 125, characters: "", charactersIgnoringModifiers: "", modifiers: [])))
        XCTAssertEqual(table.selection.count, 1)
        table.scrollY.animateTo(500) // pending target must be cancelled by End jump!
        XCTAssertTrue(table.handleKeyDown(KeyEvent(keyCode: 119, characters: "", charactersIgnoringModifiers: "", modifiers: []))) // End
        XCTAssertEqual(table.selection.focusID, table.rows[table.filteredIndices.last!].id)
        for _ in 0..<60 { _ = table.step(dt: 1.0 / 120.0) }
        XCTAssertGreaterThan(table.scrollY.offset, 10_000, "End jump must not snap back to stale scroll target")

        // Shift-click across scrolled gap selects the entire contiguous filtered range (not just 2 rows!)
        let row0ID = table.rows[table.filteredIndices[0]].id
        let row50ID = table.rows[table.filteredIndices[50]].id
        XCTAssertTrue(table.handleAction(id: "dt_row_\(row0ID)", modifiers: []))
        XCTAssertTrue(table.handleAction(id: "dt_row_\(row50ID)", modifiers: [.shift]))
        XCTAssertEqual(table.selection.count, 51, "Shift-click across scrolled gap must select all 51 rows")

        // PageDown and Shift+PageDown step by the rows that fit, keep focus visible, and leave Left/Right to the host
        XCTAssertTrue(table.handleAction(id: "dt_row_\(row0ID)", modifiers: []))
        XCTAssertTrue(table.handleKeyDown(KeyEvent(keyCode: 121)))
        let page = try XCTUnwrap(table.filteredIndices.prefix(60).firstIndex { table.rows[$0].id == table.selection.focusID })
        XCTAssertGreaterThan(page, 5)
        XCTAssertEqual(table.selection.count, 1)
        XCTAssertTrue(table.handleKeyDown(KeyEvent(keyCode: 121, modifiers: [.shift])))
        XCTAssertEqual(table.selection.count, page + 1)
        XCTAssertEqual(table.selection.focusID, table.rows[table.filteredIndices[page * 2]].id)
        XCTAssertGreaterThan(table.scrollY.offset, 0)
        XCTAssertFalse(table.handleKeyDown(KeyEvent(keyCode: 124)))
        for modifiers in [KeyModifiers(), .shift] {
            table.selection.clearSelection()
            XCTAssertTrue(table.handleKeyDown(KeyEvent(keyCode: 121, modifiers: modifiers)))
            XCTAssertEqual(table.selection.selectedIDs, [table.rows[table.filteredIndices[page]].id], "PageDown without focus lands one page down")
        }
        XCTAssertTrue(table.handleAction(id: "dt_row_\(row0ID)", modifiers: []))

        // Filtering invalidates stale visible range and prunes hidden rows without trapping
        table.statusFilter = .healthy
        XCTAssertTrue(table.lastVisibleRowRange.isEmpty)
        XCTAssertFalse(table.handleAction(id: "dt_row_\(row0ID)", modifiers: []), "Filtered-out row action must be ignored safely")
        XCTAssertTrue(table.selection.isEmpty, "Selections filtered out must be pruned")

        XCTAssertTrue(table.handleKeyDown(KeyEvent(keyCode: 53, characters: "", charactersIgnoringModifiers: "", modifiers: []))) // Esc
        XCTAssertTrue(table.selection.isEmpty)

        // 2. Blueprint #13: SettingsWindowBlueprint (desktop + compact + live Theme switching + controls)
        let settings = SettingsWindowBlueprint(initialTheme: .apple)
        var switchedThemes: [String] = []
        settings.onThemeChanged = { switchedThemes.append($0.id) }

        let setHarness = try TestHarness(
            viewportPt: CGSize(width: 880, height: 560),
            buildScene: { ctx, vp, hov, _, foc in
                settings.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp).insetBy(dx: 12, dy: 12), hoveredID: hov, focusedID: foc)
            },
            onAction: { id in _ = settings.handleAction(id: id) }
        )
        _ = try setHarness.renderFrame()
        let setRep = try setHarness.auditInvariants()
        XCTAssertTrue(setRep.passed, "SettingsWindowBlueprint desktop invariants failed: \(setRep.violations)")

        // Click Midnight OLED swatch -> live theme switch & dark canvas
        let oledClick = try setHarness.click(id: "settings_theme_midnight_oled")
        XCTAssertTrue(oledClick.dispatched)
        XCTAssertEqual(settings.prefs.selectedTheme.id, "midnight_oled")
        XCTAssertEqual(switchedThemes, ["midnight_oled"])
        let (oledSetImg, _, _) = try setHarness.renderFrame()

        // Switch to Warm Paper in Light Mode -> markedly brighter rendered canvas
        let paperClick = try setHarness.click(id: "settings_theme_editorial")
        XCTAssertTrue(paperClick.dispatched)
        setHarness.canvasView.isLightMode = true
        let (paperSetImg, _, _) = try setHarness.renderFrame()
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: paperSetImg), PixelOracle.averageLuminance(in: oledSetImg) + 0.5)

        // Switch to Performance category & toggle EDR switch
        XCTAssertNil(settings.glassTintOverride, "Settings Liquid Glass Tint must follow macOS System Settings by default")
        XCTAssertEqual(settings.prefs.glassOpacity, setHarness.canvasView.glassTintAmount, accuracy: 0.001, "Settings slider must mirror macOS glassTintAmount by default")
        settings.glassTintOverride = 0.92
        _ = try setHarness.renderFrame()
        XCTAssertEqual(settings.prefs.glassOpacity, 0.92, accuracy: 0.001)
        XCTAssertTrue(try setHarness.click(id: "settings_btn_glass_system").dispatched)
        XCTAssertNil(settings.glassTintOverride, "Clicking System reset button must return slider to macOS System Settings")

        XCTAssertTrue(try setHarness.click(id: "settings_cat_Performance").dispatched)
        _ = try setHarness.renderFrame()
        let prevEDR = settings.prefs.enableEDRSpecular
        XCTAssertTrue(try setHarness.click(id: "settings_toggle_edr").dispatched)
        XCTAssertEqual(settings.prefs.enableEDRSpecular, !prevEDR)

        // Compact 390pt viewport invariants
        let compactSettings = SettingsWindowBlueprint(initialTheme: .graphite)
        let compactHarness = try TestHarness(
            viewportPt: CGSize(width: 390, height: 680),
            buildScene: { ctx, vp, hov, _, foc in
                compactSettings.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp), hoveredID: hov, focusedID: foc)
            },
            onAction: { id in _ = compactSettings.handleAction(id: id) }
        )
        _ = try compactHarness.renderFrame()
        let compactRep = try compactHarness.auditInvariants()
        XCTAssertTrue(compactRep.passed, "SettingsWindowBlueprint compact invariants failed: \(compactRep.violations)")
    }

    @MainActor
    func testWave10InspectorOverlayAndKanbanBoardBlueprint() throws {
        // 1. InspectorOverlay: toggle via ⌥⌘I, live ghost-click occlusion alert, theme cycling, clean HUD invariants
        let inspector = InspectorOverlay(isEnabled: false)
        XCTAssertTrue(inspector.handleKeyDown(KeyEvent(keyCode: 34, characters: "i", charactersIgnoringModifiers: "i", modifiers: [.command, .option])))
        XCTAssertTrue(inspector.isEnabled)

        var cycledTheme: Theme = .apple
        inspector.onThemeCycle = { cycledTheme = $0 }
        var emitBlocker = true

        let inspHarness = try TestHarness(
            viewportPt: CGSize(width: 720, height: 460),
            buildScene: { ctx, vp, hov, _, _ in
                ctx.theme = cycledTheme
                ctx.addRect(CGRect(origin: .zero, size: vp), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                let btn = CGRect(x: 40, y: 40, width: 120, height: 36)
                ctx.addRect(btn, radiusPt: 8, fill: ctx.palette.accent, layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "ok_btn", rectPt: btn, zOrder: 10, role: .button, label: "OK"))
                if emitBlocker {
                    ctx.registerHit(HitRegion(id: "ghost_blocker", rectPt: btn.insetBy(dx: -6, dy: -6), zOrder: 50, role: .button, label: "Blocker"))
                }
                inspector.draw(into: ctx, viewportPt: vp, hoveredID: hov, pointerPt: nil)
            },
            onAction: { id in _ = inspector.handleAction(id: id, currentTheme: cycledTheme) }
        )
        _ = try inspHarness.renderFrame()
        XCTAssertEqual(inspector.lastHitCount, 2)
        XCTAssertEqual(inspector.lastOccludedIDs, ["ok_btn"], "Inspector must detect higher-zOrder ghost-click occlusion")

        // Remove blocker -> 0 ghost alerts, AND clicking "Theme ↻" cycles to .graphite!
        emitBlocker = false
        _ = try inspHarness.renderFrame()
        XCTAssertTrue(inspector.lastOccludedIDs.isEmpty)
        let rep = try inspHarness.auditInvariants()
        XCTAssertTrue(rep.passed, "Inspector overlay invariants failed: \(rep.violations)")
        XCTAssertTrue(try inspHarness.click(id: "zk_insp_theme").dispatched)
        XCTAssertEqual(cycledTheme.id, "graphite")
        XCTAssertTrue(try inspHarness.click(id: "zk_insp_close").dispatched)
        XCTAssertFalse(inspector.isEnabled)

        // 2. Blueprint #14: KanbanBoardBlueprint (4 columns, add card, cross-column drag-and-drop, undo/redo, zero ghost clicks)
        let board = KanbanBoardBlueprint()
        XCTAssertEqual(board.state.columns.count, 4)
        let initialBacklog = board.state.columns[0].cards.count
        let initialProgress = board.state.columns[1].cards.count

        let kbHarness = try TestHarness(
            viewportPt: CGSize(width: 1120, height: 640),
            buildScene: { ctx, vp, hov, _, foc in
                ctx.theme = .graphite
                board.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp).insetBy(dx: 12, dy: 12), hoveredID: hov, focusedID: foc)
            },
            onAction: { id in _ = board.handleAction(id: id) }
        )
        let (_, kbScene, kbMetrics) = try kbHarness.renderFrame()
        let kbRep = try kbHarness.auditInvariants()
        XCTAssertTrue(kbRep.passed, "KanbanBoardBlueprint invariants failed: \(kbRep.violations)")
        XCTAssertLessThan(kbMetrics.cpuEncodeMs, 8.33 * Self.ciTimeScale)

        // Click '+' button on Backlog -> inserts new card + undoable
        XCTAssertTrue(try kbHarness.click(id: "kb_add_backlog").dispatched)
        XCTAssertEqual(board.state.columns[0].cards.count, initialBacklog + 1)

        // Drag card kb_1 from Backlog into In Progress column
        let kb1Hit = try XCTUnwrap(kbScene.hitRegions.first(where: { $0.id == "kb_card_kb_1" }))
        let kb4Hit = try XCTUnwrap(kbScene.hitRegions.first(where: { $0.id == "kb_card_kb_4" }))
        _ = try kbHarness.renderFrame() // refresh card rects after add
        XCTAssertTrue(board.handlePointerDown(at: CGPoint(x: kb1Hit.rectPt.midX, y: kb1Hit.rectPt.midY)))
        board.handlePointerDrag(to: CGPoint(x: kb4Hit.rectPt.midX, y: kb4Hit.rectPt.midY))
        XCTAssertNotNil(board.draggingCardID)
        XCTAssertEqual(board.dropTargetColumnID, "progress")
        _ = try kbHarness.renderFrame() // renders floating glass dragged card on .overlay
        board.handlePointerUp()
        XCTAssertNil(board.draggingCardID)
        XCTAssertEqual(board.state.columns[1].cards.count, initialProgress + 1)

        // Cmd+Z undo restores previous column counts; Shift+Cmd+Z redo re-applies
        XCTAssertTrue(board.handleKeyDown(KeyEvent(keyCode: 6, characters: "z", charactersIgnoringModifiers: "z", modifiers: [.command])))
        XCTAssertEqual(board.state.columns[1].cards.count, initialProgress)
        XCTAssertTrue(board.handleKeyDown(KeyEvent(keyCode: 6, characters: "Z", charactersIgnoringModifiers: "z", modifiers: [.command, .shift])))
        XCTAssertEqual(board.state.columns[1].cards.count, initialProgress + 1)

        // Wave 10 Astra regressions: horizontal scroll zone registered, unique IDs on restored board, same-column midpoint reorder
        XCTAssertTrue(kbScene.scrollZones.contains(where: { $0.id == "kanban_board_h" && $0.isHorizontal }))
        let restored = KanbanBoardBlueprint(initialState: .init(columns: [
            .init(id: "c1", title: "Col", cards: [
                .init(id: "kb_101", title: "Existing 101", tag: "T", priority: .low),
                .init(id: "kb_101", title: "Duplicate 101", tag: "T", priority: .low)
            ])
        ]))
        XCTAssertEqual(restored.state.columns[0].cards.count, 1, "Duplicate card IDs must be deduplicated on init")
        restored.addCard(toColumnID: "c1", title: "Fresh")
        XCTAssertEqual(Set(restored.state.columns[0].cards.map(\.id)).count, 2, "addCard must never collide with restored IDs")
    }

    @MainActor
    func testWave11BlueprintsGalleryAndGlobalInspectorInShowcase() throws {
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.activeTab = .blueprints
        let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 1280, height: 820))

        // Every interactive blueprint inside Showcase's Blueprints Gallery passes headless invariants cleanly
        for bp in BlueprintsGalleryLab.ActiveBlueprint.allCases {
            ctrl.lab15Blueprints.active = bp
            _ = try harness.renderFrame()
            let rep = try harness.auditInvariants(ignoredOcclusionIDs: ["top_glass_nav_bg", "top_glass_util_bg", "window_toolbar_bg"])
            XCTAssertTrue(rep.passed, "Showcase Blueprints Gallery '\(bp.rawValue)' invariants failed: \(rep.violations)")
        }

        // Clicking a Theme swatch inside Settings live-updates ShowcaseController.activeTheme
        ctrl.lab15Blueprints.active = .settings
        _ = try harness.renderFrame()
        XCTAssertTrue(try harness.click(id: "settings_theme_midnight_oled").dispatched)
        XCTAssertEqual(ctrl.activeTheme.id, "midnight_oled")

        // Global ⌥⌘I Metal DevTools Inspector works on Showcase, reports 0 ghost alerts, & cycles activeTheme live
        XCTAssertFalse(ctrl.inspectorOverlay.isEnabled)
        XCTAssertTrue(try harness.click(id: "bp_gal_inspect").dispatched)
        XCTAssertTrue(ctrl.inspectorOverlay.isEnabled)
        _ = try harness.renderFrame()
        XCTAssertTrue(ctrl.inspectorOverlay.lastOccludedIDs.isEmpty, "Showcase Blueprints tab must have 0 ghost-click alerts in Inspector: \(ctrl.inspectorOverlay.lastOccludedIDs)")
        XCTAssertTrue(try harness.click(id: "zk_insp_theme").dispatched)
        XCTAssertEqual(ctrl.activeTheme.id, "high_contrast")
        XCTAssertEqual(ctrl.lab15Blueprints.settings.prefs.selectedTheme.id, "high_contrast")
        XCTAssertTrue(ctrl.handleKeyDown(KeyEvent(keyCode: 34, characters: "i", charactersIgnoringModifiers: "i", modifiers: [.command, .option])))
        XCTAssertFalse(ctrl.inspectorOverlay.isEnabled)

        // Wave 11 Astra regressions: narrow 840pt top nav bar must not overlap utility buttons, and Inspector is suppressed under Command Palette
        let narrowHarness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 840, height: 640))
        _ = try narrowHarness.renderFrame()
        let narrowRep = try narrowHarness.auditInvariants(ignoredOcclusionIDs: ["top_glass_nav_bg", "top_glass_util_bg"])
        XCTAssertTrue(narrowRep.passed, "Narrow 840pt Showcase top bar invariants failed: \(narrowRep.violations)")

        ctrl.inspectorOverlay.isEnabled = true
        ctrl.openCommandPalette()
        let (_, palScene, _) = try harness.renderFrame()
        XCTAssertFalse(palScene.hitRegions.contains(where: { $0.id.hasPrefix("zk_insp_") }), "Inspector HUD must be suppressed while Command Palette is open")
        ctrl.dismissCommandPalette()
    }

    @MainActor
    func testWave12BackdropUpstreamPrimitivesAndHosts() throws {
        // --- Part A: Pure CPU & AppKit tests (run even without a Metal GPU) ---

        // 1. OKLab round-trip, perceptual interpolation, shiftLightness, NaN safety & concentricRadius
        let coral = SIMD3<Float>(0.92, 0.34, 0.28)
        let roundTrip = OKLab.okLabToSRGB(OKLab.sRGBToOKLab(coral))
        XCTAssertEqual(roundTrip.x, coral.x, accuracy: 0.002)
        XCTAssertEqual(roundTrip.y, coral.y, accuracy: 0.002)
        XCTAssertEqual(roundTrip.z, coral.z, accuracy: 0.002)
        let blue = SIMD3<Float>(0.08, 0.32, 0.96)
        let yellow = SIMD3<Float>(0.98, 0.86, 0.14)
        let midOKLab = OKLab.lerpRGB(blue, yellow, t: 0.5)
        XCTAssertTrue(midOKLab.x.isFinite && midOKLab.y.isFinite && midOKLab.z.isFinite)
        let midRGBA = OKLab.lerpRGBA(SIMD4(blue, 0.2), SIMD4(yellow, 0.8), t: 0.5)
        XCTAssertEqual(midRGBA.w, 0.5, accuracy: 0.001)
        let lighter = OKLab.shiftLightness(SIMD4(coral, 0.9), deltaL: 0.12)
        XCTAssertGreaterThan(OKLab.sRGBToOKLab(SIMD3(lighter.x, lighter.y, lighter.z)).x,
                             OKLab.sRGBToOKLab(coral).x)
        XCTAssertEqual(lighter.w, 0.9, accuracy: 0.001)
        let nanSafe = OKLab.lerpRGBA(SIMD4(.nan, 0.5, 0.5, .nan), SIMD4(1, 1, 1, 1), t: .nan)
        XCTAssertTrue(nanSafe.x.isFinite && nanSafe.y.isFinite && nanSafe.z.isFinite && nanSafe.w.isFinite)

        XCTAssertEqual(Theme.concentricRadius(outerPt: 18, insetPt: 8, minPt: 4), 10)
        XCTAssertEqual(Theme.concentricRadius(outerPt: 6, insetPt: 8, minPt: 4), 4)
        XCTAssertEqual(Theme.concentricRadius(outerPt: .nan, insetPt: 4, minPt: 4), 4)

        // 2. IEEE-754 binary16 decoder (x86_64 Float16 fallback) — exact across normals, subnormals, HDR, ±0, ±Inf, NaN
        XCTAssertEqual(Compositor.decodeFloat16Bits(0x0000), 0.0)
        XCTAssertEqual(Compositor.decodeFloat16Bits(0x8000).sign, .minus)
        XCTAssertEqual(Compositor.decodeFloat16Bits(0x3C00), 1.0)
        XCTAssertEqual(Compositor.decodeFloat16Bits(0xC100), -2.5)
        XCTAssertEqual(Compositor.decodeFloat16Bits(0x7BFF), 65504.0)
        XCTAssertEqual(Compositor.decodeFloat16Bits(0x0001), ldexpf(1.0, -24), accuracy: 1e-10)
        XCTAssertEqual(Compositor.decodeFloat16Bits(0x03FF), ldexpf(1023.0, -24), accuracy: 1e-8)
        XCTAssertTrue(Compositor.decodeFloat16Bits(0x7C00).isInfinite && Compositor.decodeFloat16Bits(0x7C00) > 0)
        XCTAssertTrue(Compositor.decodeFloat16Bits(0xFC00).isInfinite && Compositor.decodeFloat16Bits(0xFC00) < 0)
        XCTAssertTrue(Compositor.decodeFloat16Bits(0x7E00).isNaN)
        #if arch(arm64)
        for sample: Float in [0.0, 0.25, 0.5, 1.0, 1.75, -3.5, 42.25, 1024.0] {
            let f16 = Float16(sample)
            XCTAssertEqual(Compositor.decodeFloat16Bits(f16.bitPattern), Float(f16), accuracy: 1e-6)
        }
        #endif

        // 3. ScrollAxisState.applyShelfScrollWithAlignedSnap (Astra #7 & #8: unsorted/duplicate stops, short momentum tail, NaN terminal)
        var shelf = ScrollAxisState(offset: 0, contentExtent: 1200, viewportExtent: 400)
        let messyStops: [Float] = [0, 400, .nan, 200, 200, 600, 800]
        var expected: [Float] = [200, 400, 600, 800]
        for expStop in expected {
            shelf.applyShelfScrollWithAlignedSnap(
                delta: 20, isTouchActive: false, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: true,
                cardStridePt: 200, stops: messyStops, now: 10.0
            )
            XCTAssertEqual(shelf.targetOffset, expStop, "Unsorted/duplicate stops must still advance cleanly to \(expStop)")
        }
        expected = [600, 400]
        for expStop in expected {
            shelf.applyShelfScrollWithAlignedSnap(
                delta: -20, isTouchActive: false, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: true,
                cardStridePt: 200, stops: messyStops, now: 11.0
            )
            XCTAssertEqual(shelf.targetOffset, expStop)
        }

        // Trackpad flick inside bounds projects to an aligned stop in one glide
        let stops: [Float] = [0, 200, 400, 600, 800]
        shelf.snapTo(120)
        shelf.applyShelfScrollWithAlignedSnap(
            delta: 30, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 20.00
        )
        shelf.applyShelfScrollWithAlignedSnap(
            delta: 30, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 20.02
        )
        shelf.applyShelfScrollWithAlignedSnap(
            delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 20.03
        )
        let snappedTarget = try XCTUnwrap(shelf.targetOffset)
        XCTAssertTrue(stops.contains(snappedTarget), "Projected shelf release target \(snappedTarget) must align to stops")
        XCTAssertGreaterThan(snappedTarget, 200)
        XCTAssertTrue(shelf.ignoringMomentum)

        // Projected overshoot preserves edge bounce, AND if momentum ends short of boundary, deferred align settles to nearest stop (Astra #8)
        shelf.snapTo(660)
        shelf.applyShelfScrollWithAlignedSnap(
            delta: 10, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 30.00
        )
        shelf.applyShelfScrollWithAlignedSnap(
            delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 30.01
        )
        XCTAssertNil(shelf.targetOffset, "Past-end shelf flick must preserve edge rubber-band bounce")
        shelf.applyShelfScrollWithAlignedSnap(
            delta: 45, isTouchActive: false, isTouchEnded: false, isMomentum: true, isMomentumEnded: false, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 30.03
        )
        shelf.applyShelfScrollWithAlignedSnap(
            delta: 0, isTouchActive: false, isTouchEnded: false, isMomentum: false, isMomentumEnded: true, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 30.05
        )
        XCTAssertEqual(shelf.targetOffset, 800, "Short momentum tail after projected overshoot must settle cleanly to nearest stop")

        // NaN delta on terminal .ended must still clear isGestureActive (Astra #8)
        shelf.snapTo(200)
        shelf.applyShelfScrollWithAlignedSnap(
            delta: 10, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 40.00
        )
        XCTAssertTrue(shelf.isGestureActive)
        shelf.applyShelfScrollWithAlignedSnap(
            delta: .nan, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false,
            cardStridePt: 200, stops: stops, now: 40.02
        )
        XCTAssertFalse(shelf.isGestureActive, "NaN delta on terminal touch-ended must still clear isGestureActive")

        // 4. ZeroKitPopoverViewController host ergonomics (Astra #10: external width preservation + hostingPopover sync)
        let dummyCtrl = MinimalWave12PopoverController()
        var dismissed = false
        let popover = NSPopover()
        let popVC = ZeroKitPopoverViewController(
            controller: dummyCtrl,
            initialSize: NSSize(width: 300, height: 140),
            hostingPopover: popover,
            onRequestDismiss: { dismissed = true }
        )
        popover.contentViewController = popVC
        popVC.loadView()
        XCTAssertEqual(popVC.behindWindowMode, .transparentOverlay)
        XCTAssertTrue(popVC.autoBecomeFirstResponder)
        if MTLCreateSystemDefaultDevice() != nil {
            XCTAssertEqual(popVC.canvasView?.behindWindowMode, .transparentOverlay)
        } else {
            XCTAssertNotNil(popVC.view)
        }
        XCTAssertEqual(popVC.preferredContentSize, NSSize(width: 300, height: 140))
        popVC.minContentHeightPt = 60
        popVC.maxContentHeightPt = 400
        popVC.updatePreferredHeight(220, deferToNextRunLoop: false)
        XCTAssertEqual(popVC.preferredContentSize, NSSize(width: 300, height: 220))
        XCTAssertEqual(popover.contentSize, NSSize(width: 300, height: 220), "hostingPopover.contentSize must stay in sync")
        popVC.preferredContentSize = NSSize(width: 480, height: 240)
        popVC.updatePreferredHeight(270, deferToNextRunLoop: false)
        XCTAssertEqual(popVC.preferredContentSize, NSSize(width: 480, height: 270), "updatePreferredHeight must preserve externally updated width")
        popVC.updatePreferredHeight(9999, deferToNextRunLoop: false)
        XCTAssertEqual(popVC.preferredContentSize.height, 400, "Height must clamp to maxContentHeightPt")
        popVC.updatePreferredHeight(.nan, deferToNextRunLoop: false)
        XCTAssertEqual(popVC.preferredContentSize.height, 400, "NaN height must be ignored")
        popVC.requestDismiss()
        XCTAssertTrue(dismissed)

        // 5. ZeroKitBackdropBlurView (Astra #11: non-reversed top-to-bottom feather direction + unmasked opaque Reduce Transparency fallback)
        let blurView = ZeroKitBackdropBlurView(
            frame: NSRect(x: 0, y: 0, width: 320, height: 240),
            featherStartPt: 40,
            featherFullPt: 120,
            tintColor: NSColor.black.withAlphaComponent(0.12),
            darkeningScrimAlpha: 0.40
        )
        XCTAssertTrue(blurView.isFlipped)
        XCTAssertNil(blurView.hitTest(NSPoint(x: 50, y: 50)), "Backdrop blur view must be pure click-through")
        blurView.reduceTransparencyOverride = true
        blurView.layout()
        XCTAssertFalse(blurView.isLiveBlurActive)
        // Verify Reduce Transparency fallback is 100% opaque (unmasked) at feather start (Y=45)
        let rtLayer = try XCTUnwrap(blurView.layer)
        func sampleLayerAlpha(_ layer: CALayer, yFromTop: Int) -> UInt8 {
            let w = 16, h = 240
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            if let cg = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                // Flip CGContext so row 0 corresponds to top of flipped NSView (y=0)
                cg.translateBy(x: 0, y: CGFloat(h))
                cg.scaleBy(x: 1, y: -1)
                layer.render(in: cg)
            }
            let row = max(0, min(h - 1, yFromTop))
            return buf[(row * w + 8) * 4 + 3]
        }
        XCTAssertEqual(sampleLayerAlpha(rtLayer, yFromTop: 45), 255, "Reduce Transparency fallback must be fully opaque even inside the feather zone")

        blurView.reduceTransparencyOverride = false
        blurView.layout()
        XCTAssertTrue(blurView.isLiveBlurActive)
        // Verify feather direction is clear at top (Y=44) -> opaque at bottom (Y=200), NOT reversed!
        let topFeatherAlpha = sampleLayerAlpha(rtLayer, yFromTop: 44)
        let bottomFeatherAlpha = sampleLayerAlpha(rtLayer, yFromTop: 200)
        XCTAssertLessThan(topFeatherAlpha, bottomFeatherAlpha, "Feather must ramp from clear at top (Y=44, a=\(topFeatherAlpha)) to opaque at bottom (Y=200, a=\(bottomFeatherAlpha))")

        // 6. ZeroKitCanvasView.openAnchoredGlassMenu:
        //    - transparentOverlay canvases must request native NSMenu fallback (no sceneTex backdrop)
        //    - opaque canvases open pure-Metal overlay for fitting menus and detect overflow for tall menus
        if let popCanvas = popVC.canvasView {
            let emptyMenu = NSMenu()
            XCTAssertFalse(popCanvas.openAnchoredGlassMenu(emptyMenu, anchorRectPt: CGRect(x: 20, y: 20, width: 80, height: 24)))
            let anchoredMenu = NSMenu()
            anchoredMenu.addItem(NSMenuItem(title: "Refresh", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "r"))
            XCTAssertTrue(popCanvas.shouldUseNativeMenuFallback(for: anchoredMenu))
        }
        if let opaqueCanvas = try? ZeroKitCanvasView(frame: CGRect(x: 0, y: 0, width: 320, height: 260)) {
            let anchoredMenu = NSMenu()
            anchoredMenu.addItem(NSMenuItem(title: "Refresh", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "r"))
            XCTAssertFalse(opaqueCanvas.shouldUseNativeMenuFallback(for: anchoredMenu))
            XCTAssertTrue(opaqueCanvas.openAnchoredGlassMenu(anchoredMenu, anchorRectPt: CGRect(x: 20, y: 100, width: 80, height: 24), openAbove: true))
            XCTAssertTrue(opaqueCanvas.isContextMenuOpen)
            opaqueCanvas.dismissContextMenu(animated: false)
            XCTAssertFalse(opaqueCanvas.isContextMenuOpen)
        }
        let tallMenu = NSMenu()
        for i in 1...8 {
            tallMenu.addItem(NSMenuItem(title: "Command \(i)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
        }
        let tightFit = ZeroKitContextMenuOverlay.measureMenuFit(menu: tallMenu, viewportPt: CGSize(width: 300, height: 140))
        XCTAssertTrue(tightFit.hasRows)
        XCTAssertFalse(tightFit.fitsAllCommands, "8-item menu in 140pt viewport must trigger native AppKit fallback instead of clipping commands")
    }

    @MainActor
    func testWave12MetalGPURasterizationAndAutoTextScale() throws {
        // --- Part B: Metal GPU rasterization, rigid-body Mode 11, zero-seam convex polygon, auto text scale & focus rings ---
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in headless environment")
        }
        let atlas = GlyphAtlas(device: device)
        let ctx = RenderContext(atlas: atlas)

        // 1. Auto-scaled text measurement matches drawText(..., applyTextScale: true) identically (Astra #3)
        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 300), scale: 2.0, isLightMode: false, time: 0, textScale: 1.0)
        let w1 = ctx.measureWidth("Dynamic Type Clipping Test", role: .regular, sizePt: 13)
        let lh1 = ctx.lineHeightPt(role: .regular, sizePt: 13)
        let wrap1 = ctx.wrapLines("Dynamic Type Clipping Test with enough words to wrap nicely", role: .regular, sizePt: 13, maxWidthPt: 160)
        XCTAssertEqual(ctx.accentColor, ctx.palette.accent)
        XCTAssertEqual(ctx.primaryTextColor, ctx.palette.textPrimary)
        XCTAssertEqual(ctx.secondaryTextColor, ctx.palette.textSecondary)
        XCTAssertEqual(ctx.mutedTextColor, ctx.palette.textMuted)
        _ = ctx.finishScene()

        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 300), scale: 2.0, isLightMode: false, time: 0, textScale: 1.5)
        let w15 = ctx.measureWidth("Dynamic Type Clipping Test", role: .regular, sizePt: 13)
        let drawnW15 = CGFloat(ctx.drawText("Dynamic Type Clipping Test", xPt: 10, yPt: 10, role: .regular, sizePt: 13, color: ctx.primaryTextColor, applyTextScale: true))
        let w15Unscaled = ctx.measureWidth("Dynamic Type Clipping Test", role: .regular, sizePt: 13, applyTextScale: false)
        let lh15 = ctx.lineHeightPt(role: .regular, sizePt: 13)
        let wrap15 = ctx.wrapLines("Dynamic Type Clipping Test with enough words to wrap nicely", role: .regular, sizePt: 13, maxWidthPt: 160)
        XCTAssertGreaterThan(w15, w1 * 1.35, "ctx.measureWidth must automatically scale by ctx.textScale")
        XCTAssertEqual(Double(drawnW15), Double(w15), accuracy: 0.25, "drawText(applyTextScale: true) must match ctx.measureWidth exactly")
        XCTAssertEqual(w15Unscaled, w1, accuracy: 0.01)
        XCTAssertGreaterThan(lh15, lh1 * 1.35, "ctx.lineHeightPt must automatically scale by ctx.textScale")
        XCTAssertGreaterThanOrEqual(wrap15.count, wrap1.count)
        _ = ctx.finishScene()

        // 2. Non-finite geometry rejection (Astra #4) + indeterminate progress auto-spin (Astra #5)
        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 180), scale: 2.0, isLightMode: false, time: 1.25, reduceMotion: false)
        ctx.addConvexPolygon([CGPoint(x: 10, y: 10), CGPoint(x: CGFloat.nan, y: 20), CGPoint(x: 30, y: 30)], fill: SIMD4(1, 0, 0, 1), border: SIMD4(1, 1, 1, 1), borderWidthPt: 2)
        ctx.addProgressRing(centerPt: CGPoint(x: CGFloat.nan, y: 40), radiusPt: 12, progress: 0.5, showsStopSquare: true)
        XCTAssertEqual(ctx.finishScene().totalUIInstances, 0, "Invalid/NaN polygon or progress ring must emit 0 GPU instances")

        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 180), scale: 2.0, isLightMode: false, time: 1.25, reduceMotion: false)
        ctx.addProgressRing(centerPt: CGPoint(x: 50, y: 50), radiusPt: 12)
        let spinScene = ctx.finishScene()
        XCTAssertTrue(spinScene.isAnimating, "Default indeterminate addProgressRing must mark scene.isAnimating = true")

        // 3. Automatic focus ring: shell layer preservation, modal Z-gating, and idempotent finishScene() (Astra #6)
        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 180), scale: 2.0, isLightMode: false, time: 0)
        ctx.drawsDefaultFocusRing = true
        ctx.activeModalMinZOrder = 100
        ctx.registerHit(HitRegion(id: "bg_blocked", rectPt: CGRect(x: 10, y: 10, width: 40, height: 24), zOrder: 10, isFocused: true))
        ctx.withSubCanvas(offsetPt: .zero, zOrderOffset: 150, remapToShell: true) {
            ctx.registerHit(HitRegion(id: "shell_modal_btn", rectPt: CGRect(x: 80, y: 20, width: 60, height: 28), zOrder: 10, isFocused: true))
        }
        let s1 = ctx.finishScene()
        let s2 = ctx.finishScene()
        XCTAssertEqual(s1.layerUI[RenderLayer.overlay.rawValue].count, 0, "Background region below activeModalMinZOrder must not draw a focus ring")
        XCTAssertEqual(s1.layerUI[RenderLayer.shellOverlay.rawValue].count, 1, "Sub-canvas shell region must emit its focus ring into .shellOverlay")
        XCTAssertEqual(s2.layerUI[RenderLayer.shellOverlay.rawValue].count, 1, "Calling finishScene() twice must be idempotent")

        // 4. GPU pixel rasterization: triangle, rigid-body translated+rotated triangle (Astra #1), zero-seam convex square diagonal (Astra #2), progress ring & focus ring
        let comp = try Compositor(device: device)
        let gpuCtx = RenderContext(atlas: comp.atlas)
        comp.enableEDR = true
        let vp = CGSize(width: 300, height: 220)
        gpuCtx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        gpuCtx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        gpuCtx.skipDefaultBackdrop = true
        gpuCtx.drawsDefaultFocusRing = true

        // Filled green triangle with inner white border
        gpuCtx.addTriangle(
            CGPoint(x: 60, y: 20),
            CGPoint(x: 100, y: 90),
            CGPoint(x: 20, y: 90),
            fill: SIMD4<Float>(0.1, 0.95, 0.2, 1.0),
            border: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
            borderWidthPt: 2.0,
            layer: .baseChrome
        )

        // Zero-seam translucent convex square (120,20)-(180,20)-(180,80)-(120,80) — diagonal passes directly through (150, 50)!
        gpuCtx.addConvexPolygon(
            [CGPoint(x: 120, y: 20), CGPoint(x: 180, y: 20), CGPoint(x: 180, y: 80), CGPoint(x: 120, y: 80)],
            fill: SIMD4<Float>(0.0, 0.0, 1.0, 0.5),
            layer: .baseChrome
        )

        // Rigid-body translated & 90°-rotated triangle: local (0,-20),(20,20),(-20,20) around (0,0), shifted to (240, 55), rotated +90°
        gpuCtx.withTransform(offsetPt: CGPoint(x: 240, y: 55), pivotPt: .zero, angleRad: Float.pi * 0.5) {
            gpuCtx.addTriangle(
                CGPoint(x: 0, y: -20),
                CGPoint(x: 20, y: 20),
                CGPoint(x: -20, y: 20),
                fill: SIMD4<Float>(1.0, 0.2, 0.2, 1.0),
                layer: .baseChrome
            )
        }

        // Progress ring (determinate 50% + stop square) centered at (60, 155)
        gpuCtx.addProgressRing(
            centerPt: CGPoint(x: 60, y: 155),
            radiusPt: 16,
            strokeWidthPt: 3.0,
            progress: 0.5,
            showsStopSquare: true,
            color: SIMD4<Float>(1.0, 0.85, 0.1, 1.0),
            trackColor: SIMD4<Float>(0.3, 0.3, 0.3, 0.5),
            layer: .baseChrome
        )

        // Automatic focus ring
        let focusRect = CGRect(x: 165, y: 140, width: 52, height: 28)
        gpuCtx.registerHit(HitRegion(id: "auto_focus_btn", rectPt: focusRect, zOrder: 10, role: .button, label: "Auto Focus", isFocused: true, focusRingCornerRadiusPt: 6))
        gpuCtx.registerHit(HitRegion(id: "suppressed_focus_btn", rectPt: CGRect(x: 10, y: 10, width: 30, height: 20), zOrder: 10, role: .button, label: "Suppressed", isFocused: true, suppressDefaultFocusRing: true))

        let scene = gpuCtx.finishScene()
        XCTAssertEqual(scene.layerUI[RenderLayer.overlay.rawValue].count, 1)

        let (rgba, pxW, pxH, _) = try comp.encodeOffscreenHalfFloat(scene: scene)
        func pixel(_ ptX: Int, _ ptY: Int) -> (r: Float, g: Float, b: Float, a: Float) {
            let x = min(pxW - 1, max(0, ptX * 2))
            let y = min(pxH - 1, max(0, ptY * 2))
            let idx = (y * pxW + x) * 4
            return (rgba[idx], rgba[idx + 1], rgba[idx + 2], rgba[idx + 3])
        }
        let triInside = pixel(60, 65)
        let triBorderBottom = pixel(60, 89)
        let triOutside = pixel(22, 25)
        XCTAssertGreaterThan(triInside.g, 0.75, "Triangle interior must be brightly filled green (got \(triInside))")
        XCTAssertGreaterThan(triBorderBottom.r, 0.75, "Triangle inner white border must rasterize along edge (got \(triBorderBottom))")
        XCTAssertLessThan(triOutside.g, 0.05, "Pixel outside triangle must stay clear black")

        // Translucent 0.5-alpha square on black background: interior AND shared diagonal pixel (150, 50) must BOTH equal ~0.50 (zero seam dip or double-blend!)
        let sqOffDiag = pixel(135, 50)
        let sqOnDiag = pixel(150, 50)
        XCTAssertEqual(sqOffDiag.b, 0.5, accuracy: 0.04, "Translucent square interior must blend cleanly to 0.5 blue")
        XCTAssertEqual(sqOnDiag.b, 0.5, accuracy: 0.04, "Shared internal diagonal pixel must have ZERO seam dip or double-blend (got \(sqOnDiag))")

        // Rigid-body translated & rotated triangle: centroid (0, 6.7) rotated +90° -> (-6.7, 0) + (240, 55) = (233, 55)
        let rigidTri = pixel(233, 55)
        XCTAssertGreaterThan(rigidTri.r, 0.80, "Rigid-body translated & rotated triangle must rasterize at transformed screen coordinates (got \(rigidTri))")

        let ringCenterStop = pixel(60, 155)
        let ringRightArc = pixel(76, 155)
        let ringEdge = pixel(163, 154)
        XCTAssertGreaterThan(ringCenterStop.r, 0.75, "Progress ring stop square must render at center")
        XCTAssertGreaterThan(ringRightArc.r, 0.60, "Progress ring 50% sweep must light 3-o'clock arc")
        XCTAssertGreaterThan(ringEdge.r + ringEdge.g + ringEdge.b, 0.45, "Automatic focus ring must render on .overlay outside focused HitRegion")
    }

    @MainActor
    func testWave13TracksLumaCrossCompositionVibrancy() throws {
        // 1. ZeroKitBackdropLumaObserver: deadband (0 Hz idle), hysteresis (anti-flicker), NaN safety & ObjC selector
        var events: [(Float, Bool)] = []
        let obs = ZeroKitBackdropLumaObserver(initialIsLight: false) { luma, isLight in
            events.append((luma, isLight))
        }
        obs.ingestLuma(.nan)
        obs.ingestLuma(.infinity)
        XCTAssertNil(obs.currentLuma, "Non-finite luma samples must be ignored")

        // Initial dark backdrop
        let activeLayer = CALayer()
        obs.activeLayer = activeLayer
        obs.backdropLayer(activeLayer, didChangeLuma: 0.20)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.last?.0 ?? -1, 0.20, accuracy: 0.001)
        XCTAssertEqual(events.last?.1, false)

        // Late callback from a detached layer must be ignored (Astra teardown hardening)
        obs.backdropLayer(CALayer(), didChangeLuma: 0.95)
        XCTAssertEqual(events.count, 1, "Late callback from inactive/detached CALayer must be ignored")

        // Sub-deadband jitter must NOT trigger a redraw
        obs.ingestLuma(0.205)
        XCTAssertEqual(events.count, 1, "Sub-deadband luma jitter must preserve 0 Hz idle")

        // Mid-tone 0.52 stays dark (below 0.58 dark->light hysteresis threshold)
        obs.ingestLuma(0.52)
        XCTAssertEqual(events.count, 2)
        XCTAssertFalse(obs.isLightBackdrop)

        // Bright backdrop 0.65 flips to light
        obs.ingestLuma(0.65)
        XCTAssertTrue(obs.isLightBackdrop)

        // Mid-tone 0.50 stays light (above 0.46 light->dark hysteresis threshold — zero flicker!)
        obs.ingestLuma(0.50)
        XCTAssertTrue(obs.isLightBackdrop)

        // Dark backdrop 0.35 flips back to dark
        obs.ingestLuma(0.35)
        XCTAssertFalse(obs.isLightBackdrop)

        // 2. ZeroKitBackdropBlurView tracksLuma & windowServerAware wiring
        let blurView = ZeroKitBackdropBlurView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))
        blurView.windowServerAware = true
        blurView.tracksLuma = true
        XCTAssertTrue(blurView.tracksLuma)
        blurView.tracksLuma = false
        XCTAssertNil(blurView.currentLuma)

        // 3. RenderContext adaptiveGlassVibrancy, midtone contrast boost & external luma hysteresis + NaN safety (Astra #1)
        if let device = MTLCreateSystemDefaultDevice() {
            let atlas = GlyphAtlas(device: device)
            let ctx = RenderContext(atlas: atlas)

            // Dark OS appearance, bright behind-window desktop (luma = 0.88) -> flips vibrancy to .plusDarker!
            ctx.beginFrame(viewportPt: CGSize(width: 200, height: 120), scale: 2.0, isLightMode: false, behindWindowLuma: 0.88)
            XCTAssertEqual(ctx.behindWindowLuma ?? -1, 0.88, accuracy: 0.001)
            XCTAssertTrue(ctx.adaptiveGlassIsLight)
            XCTAssertEqual(ctx.adaptiveGlassInk(.primary).vibrancy, .plusDarker)
            let brightTint = ctx.adaptiveGlassTint()
            _ = ctx.finishScene()

            // Mid-tone danger zone (luma = 0.50) boosts contrast/scrim alpha smoothly
            ctx.beginFrame(viewportPt: CGSize(width: 200, height: 120), scale: 2.0, isLightMode: false, behindWindowLuma: 0.50)
            XCTAssertEqual(ctx.adaptiveMidtoneContrastBoost, 1.0, accuracy: 0.001)
            let midTint = ctx.adaptiveGlassTint()
            _ = ctx.finishScene()

            // Light OS appearance, dark behind-window video (luma = 0.12) -> flips vibrancy to .plusLighter!
            ctx.beginFrame(viewportPt: CGSize(width: 200, height: 120), scale: 2.0, isLightMode: true, behindWindowLuma: 0.12)
            XCTAssertFalse(ctx.adaptiveGlassIsLight)
            XCTAssertEqual(ctx.adaptiveGlassInk(.primary).vibrancy, .plusLighter)
            let darkTint = ctx.adaptiveGlassTint()
            _ = ctx.finishScene()
            XCTAssertGreaterThan(brightTint.x, darkTint.x + 0.4, "adaptiveGlassTint must adapt smoothly across behindWindowLuma")
            XCTAssertGreaterThan(midTint.w, darkTint.w + 0.05, "Mid-tone luma must boost glass scrim alpha for legibility")

            // ZeroKitCanvasView wiring: externalBehindWindowLuma uses hysteresis (no 0.54<->0.56 flicker) and ignores NaN (Astra #1)
            let ctrl = MinimalWave12PopoverController()
            let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 240, height: 140))
            canvas.controller = ctrl
            canvas.behindWindowMode = .transparentOverlay
            canvas.tracksBehindWindowLuma = true
            canvas.externalBehindWindowLuma = 0.20
            _ = try canvas.captureHeadlessSnapshot()
            XCTAssertFalse(canvas.renderContext.adaptiveGlassIsLight)
            canvas.externalBehindWindowLuma = 0.56
            _ = try canvas.captureHeadlessSnapshot()
            XCTAssertFalse(canvas.renderContext.adaptiveGlassIsLight, "External luma 0.56 must stay dark under hysteresis (< 0.58)")
            canvas.externalBehindWindowLuma = 0.90
            _ = try canvas.captureHeadlessSnapshot()
            XCTAssertEqual(canvas.renderContext.behindWindowLuma ?? -1, 0.90, accuracy: 0.001)
            XCTAssertTrue(canvas.renderContext.adaptiveGlassIsLight)
            canvas.externalBehindWindowLuma = 0.50
            _ = try canvas.captureHeadlessSnapshot()
            XCTAssertTrue(canvas.renderContext.adaptiveGlassIsLight, "External luma 0.50 must stay light under hysteresis (> 0.46)")
            // NaN external luma must NOT override fallback polarity
            canvas.isLightMode = true
            canvas.externalBehindWindowLuma = .nan
            _ = try canvas.captureHeadlessSnapshot()
            XCTAssertNil(canvas.renderContext.behindWindowLuma)
            XCTAssertTrue(canvas.renderContext.adaptiveGlassIsLight, "NaN external luma must cleanly fall back to isLightMode")
            canvas.tracksBehindWindowLuma = false
            canvas.behindWindowMode = .opaque
        }
    }

    /// Pure CPU synthetic golden PNG verification test (runs on GPU-less CI runners too; Astra #2, #3, #4, #5, #7).
    func testWave13GoldenVisualDiffSyntheticCPU() throws {
        func makeSolidP3Image(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) throws -> CGImage {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            for p in 0..<(width * height) {
                bytes[p * 4] = r
                bytes[p * 4 + 1] = g
                bytes[p * 4 + 2] = b
                bytes[p * 4 + 3] = a
            }
            let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
            return try XCTUnwrap(CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            ))
        }

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("zerokit-golden-cpu-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let goldenURL = tmpDir.appendingPathComponent("red.png")
        let diffURL = tmpDir.appendingPathComponent("diff.png")

        let red = try makeSolidP3Image(width: 64, height: 64, r: 240, g: 30, b: 30)
        let transparent = try makeSolidP3Image(width: 64, height: 64, r: 0, g: 0, b: 0, a: 0)

        // Record deterministically with .ifMissing (immune to ZEROKIT_RECORD_GOLDENS=1; Astra #5)
        let rec = try PixelOracle.verifyGoldenPNG(actual: red, goldenURL: goldenURL, recordPolicy: .ifMissing)
        XCTAssertTrue(rec.recordedGolden && rec.passed)

        // Astra #4: aliasing diffOutputURL == goldenURL must throw instead of clobbering baseline
        XCTAssertThrowsError(try PixelOracle.verifyGoldenPNG(actual: transparent, goldenURL: goldenURL, recordPolicy: .never, diffOutputURL: goldenURL))

        // Astra #2: truncated PNG must fail integrity check instead of silently rasterizing transparent & false-passing!
        let validPNG = try Data(contentsOf: goldenURL)
        let truncatedURL = tmpDir.appendingPathComponent("truncated.png")
        try validPNG.prefix(max(16, validPNG.count - 24)).write(to: truncatedURL)
        XCTAssertFalse(PixelOracle.validatePNGIntegrity(Data(validPNG.prefix(max(16, validPNG.count - 24)))))
        XCTAssertThrowsError(try PixelOracle.verifyGoldenPNG(actual: transparent, goldenURL: truncatedURL, recordPolicy: .never))

        // Astra #3: Display P3 heatmap red channel must round-trip cleanly > 0.98
        let diffRes = try PixelOracle.verifyGoldenPNG(actual: transparent, goldenURL: goldenURL, recordPolicy: .never, diffOutputURL: diffURL)
        XCTAssertFalse(diffRes.passed)
        let heatImg = try XCTUnwrap(PixelOracle.decodePNG(from: Data(contentsOf: diffURL)))
        let px = try XCTUnwrap(PixelOracle.samplePixel(in: heatImg, x: 32, y: 32))
        XCTAssertGreaterThan(px.x, 0.98, "Display P3 diff heatmap changed pixel must round-trip with R > 0.98 (got \(px))")
    }

    @MainActor
    func testWave13GoldenVisualDiffAndHeatmapExport() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available for golden PNG rendering")
        }
        var accentOverride = SIMD4<Float>(0.15, 0.55, 1.0, 1.0)
        let harness = try TestHarness(
            viewportPt: CGSize(width: 200, height: 120),
            buildScene: { ctx, vp, _, _, _ in
                ctx.skipDefaultBackdrop = true
                ctx.clearColor = SIMD4<Float>(0.08, 0.09, 0.11, 1.0)
                ctx.addRect(CGRect(x: 30, y: 30, width: 140, height: 60), radiusPt: 12, fill: accentOverride, layer: .baseChrome)
            }
        )

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("zerokit-golden-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let goldenURL = tmpDir.appendingPathComponent("card_baseline.png")
        let diffURL = tmpDir.appendingPathComponent("card_diff.png")

        // 1. Missing golden with .never throws GoldenError.missingGolden (immune to ZEROKIT_RECORD_GOLDENS)
        XCTAssertThrowsError(try harness.verifyGoldenPNG(at: goldenURL, recordPolicy: .never))

        // 2. Record golden baseline
        let rec = try harness.verifyGoldenPNG(at: goldenURL, recordPolicy: .ifMissing)
        XCTAssertTrue(rec.passed)
        XCTAssertTrue(rec.recordedGolden)
        XCTAssertTrue(FileManager.default.fileExists(atPath: goldenURL.path))

        // 3. Re-render identical frame -> exact 0.0 MAE pass
        let pass = try harness.verifyGoldenPNG(at: goldenURL, recordPolicy: .never, diffOutputURL: diffURL)
        XCTAssertTrue(pass.passed, pass.summary)
        XCTAssertEqual(pass.mae, 0, accuracy: 0.0001)
        XCTAssertEqual(pass.mismatchedPixels, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: diffURL.path), "Diff heatmap must not be written when test passes")

        // 4. Mutate fill color -> fails and exports a valid Display P3 magenta/red diff heatmap PNG!
        accentOverride = SIMD4<Float>(0.98, 0.22, 0.28, 1.0)
        let fail = try harness.verifyGoldenPNG(at: goldenURL, recordPolicy: .never, maxMAE: 0.005, maxMismatchFraction: 0.002, diffOutputURL: diffURL)
        XCTAssertFalse(fail.passed)
        XCTAssertTrue(fail.dimensionsMatched)
        XCTAssertGreaterThan(fail.mae, 0.05)
        XCTAssertGreaterThan(fail.mismatchedPixels, 10_000)
        XCTAssertTrue(FileManager.default.fileExists(atPath: diffURL.path), "Diff heatmap PNG must be exported on failure")
        let heatData = try Data(contentsOf: diffURL)
        let heatImg = try XCTUnwrap(PixelOracle.decodePNG(from: heatData))
        let changedPx = try XCTUnwrap(PixelOracle.samplePixel(in: heatImg, x: 200, y: 120))
        let unchangedPx = try XCTUnwrap(PixelOracle.samplePixel(in: heatImg, x: 8, y: 8))
        XCTAssertGreaterThan(changedPx.x, 0.98, "Changed region in Display P3 diff heatmap must highlight bright red/magenta")
        XCTAssertLessThan(unchangedPx.x, 0.25, "Unchanged background in diff heatmap must stay dimmed grayscale")

        // 5. Dimension mismatch detected cleanly
        let smallHarness = try TestHarness(
            viewportPt: CGSize(width: 100, height: 80),
            buildScene: { ctx, _, _, _, _ in
                ctx.skipDefaultBackdrop = true
                ctx.clearColor = SIMD4(0, 0, 0, 1)
            }
        )
        let dimFail = try smallHarness.verifyGoldenPNG(at: goldenURL, recordPolicy: .never)
        XCTAssertFalse(dimFail.passed)
        XCTAssertFalse(dimFail.dimensionsMatched)
    }

    @MainActor
    func testLiquidGlassMorphFieldShadowPaddingAndLab7InteractiveRipples() throws {
        // 1. Verify LiquidGlassMorphField.draw() auto-bounds include >= 40pt bottom shadow padding
        //    so Mode 10's +9pt offset + 22pt shadow falloff never clips.
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let atlas = GlyphAtlas(device: dev)
        let ctx = RenderContext(atlas: atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 600, height: 400), scale: 1.0, isLightMode: false, time: 0)
        let field = LiquidGlassMorphField(smoothKPt: 22, frost: 0.24)
        field.beginFrame()
        let pillRect = CGRect(x: 100, y: 120, width: 200, height: 44)
        field.addCapsule(pillRect, radiusPt: 22)
        field.draw(into: ctx)
        let scene = ctx.finishScene()
        let glassQuads = scene.layerQuads[RenderLayer.glassChrome.rawValue]
        let liquidCmd = try XCTUnwrap(glassQuads.first(where: { $0.customPipeline === ZeroKitUIPipelines.liquidField }))
        let quadBottomY = CGFloat(liquidCmd.instance.rect.y + liquidCmd.instance.rect.w)
        let bottomPad = quadBottomY - pillRect.maxY
        XCTAssertGreaterThanOrEqual(bottomPad, 40.0, "LiquidField auto-bounds must pad >= 40pt below shape for unclipped drop shadow (got \(bottomPad))")

        // 2. Verify Lab7 Vector & EDR registers BOTH Field #1 and Field #2 hit regions and responds to clicks
        let lab = BeyondCoreAnimationLab()
        lab.mode = .vectorEDR
        let vp = CGSize(width: 1100, height: 740)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.1)
        lab.buildScene(ctx: ctx, rect: CGRect(origin: .zero, size: vp), hoveredID: nil, pointerPt: nil, device: dev)
        let labScene = ctx.finishScene()
        let hitA = try XCTUnwrap(labScene.hitRegions.first(where: { $0.id == "lab7_vector_ripple_a" }), "Multi-Field SDF #1 must register a clickable hit region")
        let hitB = try XCTUnwrap(labScene.hitRegions.first(where: { $0.id == "lab7_vector_ripple" }), "Field #2 must register a clickable hit region")

        XCTAssertTrue(lab.handlePointerDown(pointPt: CGPoint(x: hitA.rectPt.midX, y: hitA.rectPt.midY)))
        XCTAssertTrue(lab.step(dt: 1.0 / 60.0, viewportPt: vp, now: 1.0), "Clicking Field #1 must animate capillary ripple")
        XCTAssertTrue(lab.handlePointerDown(pointPt: CGPoint(x: hitB.rectPt.midX, y: hitB.rectPt.midY)))
        XCTAssertTrue(lab.step(dt: 1.0 / 60.0, viewportPt: vp, now: 1.1), "Clicking Field #2 must animate capillary ripple")
    }

    @MainActor
    func testWave14FormControlsBlueprintPopoverBlurAndMenuBarStarter() throws {
        // 1. Pure-ZeroKitCore FormControlsBlueprint: Dark & Light mode + transparent backdrop invariants
        let form = FormControlsBlueprint(transparentBackdrop: false)
        let harness = try TestHarness(
            viewportPt: CGSize(width: 420, height: 520),
            buildScene: { ctx, vp, _, _, _ in
                form.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp), hoveredID: nil, focusedID: nil)
            },
            onAction: { id in
                _ = form.handleAction(id: id)
            }
        )
        let darkReport = try harness.auditInvariants()
        XCTAssertTrue(darkReport.passed, "FormControlsBlueprint Dark invariants failed: \(darkReport.violations)")
        let (_, sceneCollapsed, _) = try harness.renderFrame()
        XCTAssertNil(sceneCollapsed.hitRegions.first(where: { $0.id == "form.toggle.stats" }), "Collapsed disclosure body toggle must not register hidden hit regions")
        let collapsedH = form.lastContentHeightPt

        // Toggle switch via click + spring settle to 0 Hz
        XCTAssertTrue(form.launchAtLogin)
        let togClick = try harness.click(id: "form.toggle.launch")
        XCTAssertTrue(togClick.dispatched)
        XCTAssertFalse(form.launchAtLogin)
        XCTAssertTrue(form.step(dt: 1.0 / 120.0), "Toggle spring must animate after state change")
        var settled = false
        for _ in 0..<240 {
            if !form.step(dt: 1.0 / 120.0) { settled = true; break }
        }
        XCTAssertTrue(settled, "FormControlsBlueprint springs must settle to 0 Hz idle")

        // Spring-animated DisclosureCard expands height smoothly and reveals hidden toggle
        let discClick = try harness.click(id: "form.disclosure.advanced")
        XCTAssertTrue(discClick.dispatched)
        XCTAssertTrue(form.isDisclosureExpanded)
        XCTAssertTrue(form.step(dt: 1.0 / 60.0), "DisclosureCard spring must animate")
        for _ in 0..<240 { _ = form.step(dt: 1.0 / 120.0) }
        let (_, sceneExpanded, _) = try harness.renderFrame()
        XCTAssertGreaterThan(form.lastContentHeightPt, collapsedH + 60, "Expanded DisclosureCard must grow dynamic content height")
        XCTAssertNotNil(sceneExpanded.hitRegions.first(where: { $0.id == "form.toggle.stats" }), "Expanded disclosure body toggle must become interactive")
        let expandedReport = try harness.auditInvariants()
        XCTAssertTrue(expandedReport.passed, "Expanded FormControlsBlueprint invariants failed: \(expandedReport.violations)")

        // Reduce motion snaps immediately with 0 animation frames
        _ = form.handleAction(id: "form.disclosure.advanced")
        XCTAssertFalse(form.step(dt: 1.0 / 60.0, reduceMotion: true))
        XCTAssertEqual(form.preferredHeightPt(), collapsedH, accuracy: 1.5)

        // Keyboard slider nudging & segmented arrows (Space/Return intentionally returns false -> canvas validated focus)
        let beforeBlur = form.blurIntensity
        XCTAssertTrue(form.handleKeyDown(KeyEvent(keyCode: 124, characters: "", modifiers: []), focusedID: "form.slider.blur"))
        XCTAssertGreaterThan(form.blurIntensity, beforeBlur)
        XCTAssertTrue(form.handleKeyDown(KeyEvent(keyCode: 115, characters: "", modifiers: []), focusedID: "form.slider.blur"))
        XCTAssertEqual(form.blurIntensity, 0, accuracy: 0.001)
        XCTAssertFalse(form.handleKeyDown(KeyEvent(keyCode: 49, characters: " ", modifiers: []), focusedID: "form.toggle.stats"), "Space must delegate to ZeroKitCanvasView's live focus validator, never stale/hidden IDs")

        // Astra P1 regressions: NaN/Inf blur sanitization, invalid public index bounds, VoiceOver slider step, short-viewport scrolling
        form.setBlurIntensity(.nan)
        XCTAssertTrue(form.blurIntensity.isFinite && form.blurIntensity == 0)
        form.setBlurIntensity(.infinity)
        XCTAssertTrue(form.blurIntensity.isFinite && form.blurIntensity == 0)
        XCTAssertTrue(form.handleSliderStep(id: "form.slider.blur", delta: 2))
        XCTAssertEqual(form.blurIntensity, 0.10, accuracy: 0.001)
        XCTAssertTrue(form.handleSliderStep(id: "form.slider.blur", delta: -1))
        XCTAssertEqual(form.blurIntensity, 0.05, accuracy: 0.001)

        form.appearanceIndex = Int.max
        let appearanceCount = try harness.renderFrame().scene.hitRegions.filter { $0.focusGroupID == "form.seg.appearance" }.count
        harness.canvasView.setKeyboardFocus(to: "form.seg.appearance.\(appearanceCount - 1)")
        XCTAssertTrue(harness.pressKey(keyCode: 123))
        XCTAssertEqual(form.appearanceIndex, appearanceCount - 2)
        XCTAssertEqual(harness.canvasView.focusedElementID, "form.seg.appearance.\(appearanceCount - 2)", "Focus must move along with the selection")
        form.selectedProfileIndex = -2
        form.onOpenPopUpMenu = nil
        XCTAssertTrue(form.handleAction(id: "form.popup.profile"))
        XCTAssertEqual(form.selectedProfileIndex, 1)

        // PopUp trigger callback + anchor rect
        var capturedAnchor: CGRect = .zero
        form.onOpenPopUpMenu = { rect, _, _ in capturedAnchor = rect }
        _ = form.handleAction(id: "form.popup.profile")
        XCTAssertGreaterThan(capturedAnchor.width, 80)
        form.onOpenPopUpMenu = nil

        // Short-viewport bounded scrolling & auto-scroll focused footer button into view
        let shortHarness = try TestHarness(
            viewportPt: CGSize(width: 360, height: 260),
            buildScene: { ctx, vp, _, _, _ in
                form.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp), hoveredID: nil, focusedID: "form.btn.apply")
            }
        )
        _ = try shortHarness.renderFrame()
        let (_, shortScene, _) = try shortHarness.renderFrame()
        XCTAssertGreaterThan(form.scrollY.offset, 40, "Focusing off-screen Apply button on a short viewport must scroll it into view")
        XCTAssertNotNil(shortScene.hitRegions.first(where: { $0.id == "form.btn.apply" }))
        let shortReport = try shortHarness.auditInvariants()
        XCTAssertTrue(shortReport.passed, "Short-viewport FormControlsBlueprint invariants failed: \(shortReport.violations)")
        form.scrollY.offset = 0

        // Light mode + transparent backdrop vibrancy invariants
        form.transparentBackdrop = true
        let lightHarness = try TestHarness(
            viewportPt: CGSize(width: 360, height: 520),
            isLightMode: true,
            buildScene: { ctx, vp, _, _, _ in
                form.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp), hoveredID: nil, focusedID: nil)
            }
        )
        _ = try lightHarness.renderFrame() // Warm fresh GlyphAtlas before timing steady-state 120 Hz encode budget
        let lightReport = try lightHarness.auditInvariants()
        XCTAssertTrue(lightReport.passed, "FormControlsBlueprint Light+Transparent invariants failed: \(lightReport.violations)")

        // 2. ZeroKitPopoverViewController with mounted ZeroKitBackdropBlurView (blur behind Metal + luma forwarding!)
        let blurView = ZeroKitBackdropBlurView(blurRadius: 24, saturation: 1.35)
        let popCtrl = MinimalWave12PopoverController()
        let popVC = ZeroKitPopoverViewController(
            controller: popCtrl,
            initialSize: NSSize(width: 348, height: 360),
            backdropBlurView: blurView
        )
        _ = popVC.view
        XCTAssertEqual(popVC.view.subviews.count, 2, "Container view must host [backdropBlurView, canvasView]")
        XCTAssertTrue(popVC.view.subviews.first === blurView, "ZeroKitBackdropBlurView must sit behind ZeroKitCanvasView")
        XCTAssertTrue(popVC.view.subviews.last === popVC.canvasView)
        var userHookCalled = false
        let existingForward = blurView.onLumaChanged
        blurView.onLumaChanged = { luma, isLight in
            userHookCalled = true
            existingForward?(luma, isLight)
        }
        blurView.onLumaChanged?(0.78, true)
        XCTAssertTrue(userHookCalled)
        XCTAssertEqual(popVC.canvasView?.externalBehindWindowLuma ?? -1, 0.78, accuracy: 0.001)
        XCTAssertEqual(popVC.canvasView?.externalAdaptiveGlassIsLight, true)
    }

    @MainActor
    func testWave15MultiWindowZeroKitSharedPoolSharingAndIdleRefcount() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let pool = try CompositorSharedResources.makeIsolated(for: dev)
        XCTAssertEqual(pool.poolStats().registeredCanvases, 0)

        let canvasA = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), sharedPool: pool)
        let canvasB = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), sharedPool: pool)
        let popVC = ZeroKitPopoverViewController(
            controller: MinimalWave12PopoverController(),
            initialSize: NSSize(width: 300, height: 200),
            sharedPool: pool
        )
        _ = popVC.view
        let canvasC = try XCTUnwrap(popVC.canvasView)

        // All 3 canvases share the EXACT same GlyphAtlas, MTLCommandQueue, and TexturePool!
        XCTAssertTrue(canvasA.compositor.atlas === canvasB.compositor.atlas)
        XCTAssertTrue(canvasA.compositor.atlas === canvasC.compositor.atlas)
        XCTAssertTrue(canvasA.compositor.commandQueue === canvasC.compositor.commandQueue)
        XCTAssertTrue(canvasA.sharedTexturePool === canvasB.sharedTexturePool)
        XCTAssertTrue(canvasA.sharedTexturePool === canvasC.sharedTexturePool)

        var stats = pool.poolStats()
        XCTAssertEqual(stats.registeredCanvases, 3)
        XCTAssertEqual(stats.activeCanvases, 3)
        XCTAssertFalse(stats.isAtlasVolatile)

        // Putting 2 of 3 canvases idle must NOT mark the shared atlas volatile while canvasC is active
        canvasA.compositor.enterIdleMemoryReclaim()
        canvasB.compositor.enterIdleMemoryReclaim()
        stats = pool.poolStats()
        XCTAssertEqual(stats.activeCanvases, 1)
        XCTAssertFalse(stats.isAtlasVolatile, "Shared GlyphAtlas must remain non-volatile while any window/popover is active")

        // Once all 3 canvases go idle, shared atlas enters volatile reclaim cleanly
        canvasC.compositor.enterIdleMemoryReclaim()
        stats = pool.poolStats()
        XCTAssertEqual(stats.activeCanvases, 0)
        XCTAssertTrue(stats.isAtlasVolatile)

        // Waking 1 canvas immediately restores non-volatile state
        canvasA.compositor.wakeFromIdleMemoryReclaim()
        stats = pool.poolStats()
        XCTAssertEqual(stats.activeCanvases, 1)
        XCTAssertFalse(stats.isAtlasVolatile)
    }

    @MainActor
    func testWave15FlexLayoutV2WrapIntrinsicTextAndRTL() throws {
        // 1. Horizontal flex-wrap with intrinsic root height (bounds.height = 0)
        let wrapRoot = LayoutBox(
            id: "wrap_root",
            axis: .horizontal,
            wrap: .wrap,
            gap: 8,
            crossGap: 10,
            padding: .all(12),
            align: .start,
            children: [
                LayoutBox(id: "c0", width: 80, height: 28),
                LayoutBox(id: "c1", width: 90, height: 28),
                LayoutBox(id: "c2", width: 70, height: 28),
                LayoutBox(id: "c3", width: 85, height: 28)
            ]
        )
        // Inner width = 220 - 24 = 196. Line 1: c0(80) + 8 + c1(90) = 178 <= 196. Line 2: c2(70) + 8 + c3(85) = 163 <= 196.
        let wrapped = FlexLayout.compute(wrapRoot, in: CGRect(x: 0, y: 0, width: 220, height: 0))
        XCTAssertEqual(wrapped.frame.height, 12 + 28 + 10 + 28 + 12, accuracy: 0.5)
        let c0 = try XCTUnwrap(wrapped.rect("c0"))
        let c1 = try XCTUnwrap(wrapped.rect("c1"))
        let c2 = try XCTUnwrap(wrapped.rect("c2"))
        let c3 = try XCTUnwrap(wrapped.rect("c3"))
        XCTAssertEqual(c0.minX, 12, accuracy: 0.5)
        XCTAssertEqual(c1.minX, 100, accuracy: 0.5)
        XCTAssertEqual(c0.minY, 12, accuracy: 0.5)
        XCTAssertEqual(c2.minX, 12, accuracy: 0.5)
        XCTAssertEqual(c2.minY, 50, accuracy: 0.5)
        XCTAssertEqual(c3.minX, 90, accuracy: 0.5)

        // 2. RTL horizontal mirroring (asymmetric padding + wrapped lines + vertical column cross-align)
        let rtlRow = LayoutBox(
            id: "rtl_row",
            axis: .horizontal,
            gap: 8,
            padding: LayoutInsets(top: 6, right: 20, bottom: 6, left: 10),
            align: .center,
            justify: .start,
            children: [
                LayoutBox(id: "first", width: 40, height: 24),
                LayoutBox(id: "second", width: 50, height: 24)
            ]
        )
        let rtlRes = FlexLayout.compute(rtlRow, in: CGRect(x: 0, y: 0, width: 200, height: 40), isRTL: true)
        let firstRTL = try XCTUnwrap(rtlRes.rect("first"))
        let secondRTL = try XCTUnwrap(rtlRes.rect("second"))
        XCTAssertEqual(firstRTL.maxX, 180, accuracy: 0.5, "RTL first child must hug right padding (200 - 20 = 180)")
        XCTAssertEqual(firstRTL.minX, 140, accuracy: 0.5)
        XCTAssertEqual(secondRTL.maxX, 132, accuracy: 0.5, "RTL second child must sit 8pt to the left of first child")
        XCTAssertEqual(secondRTL.minX, 82, accuracy: 0.5)

        let rtlCol = LayoutBox(
            id: "rtl_col",
            axis: .vertical,
            padding: LayoutInsets(top: 0, right: 20, bottom: 0, left: 10),
            align: .start,
            children: [
                LayoutBox(id: "lead", width: 60, height: 20),
                LayoutBox(id: "trail", width: 60, height: 20, alignSelf: .end)
            ]
        )
        let rtlColRes = FlexLayout.compute(rtlCol, in: CGRect(x: 0, y: 0, width: 200, height: 80), isRTL: true)
        XCTAssertEqual(try XCTUnwrap(rtlColRes.rect("lead")).maxX, 180, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(rtlColRes.rect("trail")).minX, 10, accuracy: 0.5)

        // RTL grid mirrors column 0 to right edge
        let rtlGrid = FlexLayout.computeGrid(itemCount: 3, columns: 3, gapX: 10, gapY: 10, itemHeight: 40, in: CGRect(x: 0, y: 0, width: 200, height: 100), isRTL: true)
        XCTAssertEqual(rtlGrid[0].maxX, 200, accuracy: 0.5)
        XCTAssertGreaterThan(rtlGrid[0].minX, rtlGrid[1].minX)
        XCTAssertEqual(rtlGrid[2].minX, 0, accuracy: 0.5)

        // 3. NaN/Inf resilience (never produces NaN geometry)
        let nanBox = LayoutBox(
            id: "nan_root",
            axis: .horizontal,
            wrap: .wrap,
            gap: .nan,
            padding: LayoutInsets(top: .infinity, right: -5, bottom: .nan, left: 4),
            children: [
                LayoutBox(id: "a", width: .nan, height: .infinity, minWidth: 20, minHeight: 16, flexGrow: .nan)
            ]
        )
        let nanRes = FlexLayout.compute(nanBox, in: CGRect(x: 0, y: 0, width: 120, height: 60))
        let aRect = try XCTUnwrap(nanRes.rect("a"))
        XCTAssertTrue(aRect.minX.isFinite && aRect.minY.isFinite && aRect.width.isFinite && aRect.height.isFinite)

        // 3b. Pure-CPU Astra P1 regressions:
        // (a) Aspect-ratio wrapping items (2 x width:80, aspectRatio:1 in 100pt container) never overlap or yield height 0!
        let arWrap = LayoutBox(
            id: "ar_wrap",
            axis: .horizontal,
            wrap: .wrap,
            gap: 8,
            crossGap: 10,
            children: [
                LayoutBox(id: "sq0", width: 80, aspectRatio: 1.0),
                LayoutBox(id: "sq1", width: 80, aspectRatio: 1.0)
            ]
        )
        let arSolved = FlexLayout.compute(arWrap, in: CGRect(x: 0, y: 0, width: 100, height: 0))
        XCTAssertEqual(arSolved.frame.height, 80 + 10 + 80, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(arSolved.rect("sq0")).height, 80, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(arSolved.rect("sq1")).minY, 90, accuracy: 0.5)

        // (b) Vertical RTL wrapping produces non-overlapping right-to-left columns!
        let vWrapRTL = LayoutBox(
            id: "v_wrap_rtl",
            axis: .vertical,
            wrap: .wrap,
            gap: 6,
            crossGap: 10,
            children: [
                LayoutBox(id: "v0", width: 60, height: 40),
                LayoutBox(id: "v1", width: 60, height: 40),
                LayoutBox(id: "v2", width: 50, height: 40)
            ]
        )
        let vRTLSolved = FlexLayout.compute(vWrapRTL, in: CGRect(x: 0, y: 0, width: 200, height: 90), isRTL: true)
        let v0 = try XCTUnwrap(vRTLSolved.rect("v0"))
        let v2 = try XCTUnwrap(vRTLSolved.rect("v2"))
        XCTAssertEqual(v0.maxX, 200, accuracy: 0.5)
        XCTAssertEqual(v2.maxX, 200 - 60 - 10, accuracy: 0.5, "Second RTL wrapped column must sit cleanly to the left of column 0 without overlap")

        // (c) Iterative CSS Flexbox constraint redistribution (100pt row: minWidth 80 + flexGrow:1 child with width:80 inner = 80 + 20!)
        let redistRow = LayoutBox(
            id: "redist",
            axis: .horizontal,
            children: [
                LayoutBox(id: "fixed_min", height: 24, minWidth: 80),
                LayoutBox(id: "grow_wrap", height: 24, flexGrow: 1, children: [LayoutBox(width: 80, height: 24)])
            ]
        )
        let redistSolved = FlexLayout.compute(redistRow, in: CGRect(x: 0, y: 0, width: 100, height: 24))
        XCTAssertEqual(try XCTUnwrap(redistSolved.rect("fixed_min")).width, 80, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(redistSolved.rect("grow_wrap")).width, 20, accuracy: 0.5)

        // 4. Intrinsic GlyphAtlas + Dynamic Type text measurement via RenderContext.computeLayout
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let atlas = GlyphAtlas(device: dev)
        let ctx = RenderContext(atlas: atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 300), scale: 2.0, isLightMode: false, time: 0, textScale: 1.0)
        let cardBox = LayoutBox(
            id: "card",
            axis: .vertical,
            gap: 8,
            padding: .all(12),
            children: [
                LayoutBox(
                    id: "chips",
                    axis: .horizontal,
                    wrap: .wrap,
                    gap: 6,
                    crossGap: 6,
                    align: .start,
                    children: [
                        LayoutBox.text(id: "chip_metal", "Direct-to-Metal", role: .semibold, sizePt: 12, maxLines: 1, horizontalPaddingPt: 10, verticalPaddingPt: 4),
                        LayoutBox.text(id: "chip_glass", "Liquid Glass", role: .semibold, sizePt: 12, maxLines: 1, horizontalPaddingPt: 10, verticalPaddingPt: 4),
                        LayoutBox.text(id: "chip_rtl", "Automatic RTL", role: .semibold, sizePt: 12, maxLines: 1, horizontalPaddingPt: 10, verticalPaddingPt: 4)
                    ]
                ),
                LayoutBox.text(id: "body", "ZeroKit measures and wraps real CoreText lines inside FlexLayout so localized cards never overflow or clip.", role: .regular, sizePt: 12, maxLines: 0)
            ]
        )
        let solved1x = ctx.computeLayout(cardBox, in: CGRect(x: 0, y: 0, width: 220, height: 0))
        let bodyNode1x = try XCTUnwrap(solved1x.node("body"))
        XCTAssertGreaterThan((bodyNode1x.textMeasurement?.lines.count ?? 0), 2, "Narrow 196pt inner width must wrap body copy into multiple lines")
        let chipMetal1x = try XCTUnwrap(solved1x.rect("chip_metal"))
        let chipRtl1x = try XCTUnwrap(solved1x.rect("chip_rtl"))
        XCTAssertGreaterThan(chipRtl1x.minY, chipMetal1x.minY, "Third chip must wrap cleanly onto line 2 inside 196pt inner width")
        XCTAssertGreaterThan(bodyNode1x.frame.minY, chipRtl1x.maxY, "Wrapped chip container must push body text down automatically")

        // Larger Dynamic Type textScale grows intrinsic layout height automatically!
        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 300), scale: 2.0, isLightMode: false, time: 0, textScale: 1.5)
        let solved15x = ctx.computeLayout(cardBox, in: CGRect(x: 0, y: 0, width: 220, height: 0))
        XCTAssertGreaterThan(solved15x.frame.height, solved1x.frame.height + 24, "Dynamic Type textScale=1.5 must grow intrinsic card height")

        // 5. GPU/GlyphAtlas Astra P1 regressions:
        // (d) Shrinking multiline text in a row remeasures height at allocated width BEFORE line/parent height & stretch!
        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 300), scale: 2.0, isLightMode: false, time: 0, textScale: 1.0)
        let shrinkRow = LayoutBox(
            id: "shrink_row",
            axis: .horizontal,
            children: [
                LayoutBox.text(id: "shrink_txt", "Long wrapped caption that needs extra lines when squeezed beside a fixed sibling.", role: .regular, sizePt: 13, maxLines: 0, flexShrink: 1),
                LayoutBox(id: "fixed_sib", width: 100, height: 24, flexShrink: 0)
            ]
        )
        let shrinkSolved = ctx.computeLayout(shrinkRow, in: CGRect(x: 0, y: 0, width: 190, height: 0))
        let shrinkNode = try XCTUnwrap(shrinkSolved.node("shrink_txt"))
        let measuredH = try XCTUnwrap(shrinkNode.textMeasurement?.sizePt.height)
        XCTAssertGreaterThanOrEqual(shrinkNode.frame.height + 0.5, measuredH, "Shrunk text frame height must accommodate its remeasured wrapped height")
        XCTAssertGreaterThanOrEqual(shrinkSolved.frame.height + 0.5, measuredH)

        // (e) Exact drawWrappedText height parity + empty string zero height + non-finite tracking/size safety
        let sixLines = "L1\nL2\nL3\nL4\nL5\nL6"
        let parityBox = LayoutBox.text(id: "six", sixLines, role: .regular, sizePt: 13, maxLines: 0, applyTextScale: true)
        let paritySolved = ctx.computeLayout(parityBox, in: CGRect(x: 0, y: 0, width: 200, height: 0))
        let drawnH = ctx.drawWrappedText(sixLines, xPt: 0, yPt: 0, maxWidthPt: 200, role: .regular, sizePt: 13, lineSpacingPt: 3, maxLines: 0, color: SIMD4(1, 1, 1, 1), applyTextScale: true)
        XCTAssertEqual(Float(paritySolved.frame.height), ceilf(drawnH), accuracy: 1.5, "computeLayout text height must match drawWrappedText")

        let emptySolved = ctx.computeLayout(LayoutBox.text(id: "empty", "", role: .regular, sizePt: 13, maxLines: 0), in: CGRect(x: 0, y: 0, width: 200, height: 0))
        XCTAssertEqual(emptySolved.frame.height, 0, accuracy: 0.01)

        // Non-finite tracking & extreme size never trap in GlyphAtlas
        let safeExtreme = ctx.computeLayout(
            LayoutBox.text(id: "bad_num", "Hello", role: .regular, sizePt: 1e20, maxLines: 1, trackingPt: .nan),
            in: CGRect(x: 0, y: 0, width: 200, height: 0)
        )
        XCTAssertTrue(safeExtreme.frame.height.isFinite && safeExtreme.frame.height > 0)
    }

    @MainActor
    func testWave15SeededBehavioralFuzzOverlayFocusIMEShortcuts() throws {
        struct SplitMix64 {
            var state: UInt64
            mutating func next() -> UInt64 {
                state &+= 0x9E3779B97F4A7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
                z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
                return z ^ (z >> 31)
            }
            mutating func int(in range: Range<Int>) -> Int {
                range.lowerBound + Int(next() % UInt64(range.count))
            }
        }

        let seeds: [UInt64] = [0x2026_0001, 0x2026_0002, 0x2026_0003, 0x2026_0004, 0x2026_0005]
        for seed in seeds {
            var rng = SplitMix64(state: seed)
            let ctrl = BehavioralFuzzController()
            let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 640, height: 420))
            _ = try harness.renderFrame()
            var trace: [String] = []
            func ctxMsg(_ detail: String) -> String {
                "seed=0x\(String(seed, radix: 16)) step=\(trace.count) \(detail)\ntrace=\(trace.suffix(12).joined(separator: " -> "))"
            }

            for _ in 0..<120 {
                let op = rng.int(in: 0..<11)
                switch op {
                case 0: // Present dismissible popover
                    trace.append("present(popover)")
                    ctrl.overlays.present(id: "popover", kind: .popover, savedFocusID: harness.canvasView.focusedElementID, animated: false)
                    ctrl.overlays.updateContentRect(id: "popover", rectPt: ctrl.popoverRect)

                case 1: // Present protected modal (trapsFocus && !dismissOnEscape && !dismissOnClickOutside)
                    trace.append("present(protected)")
                    ctrl.overlays.present(
                        id: "protected",
                        kind: .dialog,
                        savedFocusID: harness.canvasView.focusedElementID,
                        dismissOnClickOutside: false,
                        dismissOnEscape: false,
                        trapsFocus: true,
                        animated: false
                    )
                    ctrl.overlays.updateContentRect(id: "protected", rectPt: ctrl.protectedRect)

                case 2: // Present non-modal toast
                    trace.append("present(toast)")
                    ctrl.overlays.present(id: "toast", kind: .toast, animated: false)

                case 3: // Focus editor & insert plain text
                    trace.append("focusEditor+insert")
                    ctrl.isEditorFocused = true
                    harness.canvasView.focusedElementID = "fuzz.editor"
                    let beforeText = ctrl.editor.text
                    ctrl.editor.insertText("a")
                    XCTAssertNotEqual(ctrl.editor.text, beforeText, ctxMsg("insertText must mutate editor"))

                case 4: // Start or update IME marked composition on focused editor
                    trace.append("ime.setMarked")
                    if !ctrl.isEditorFocused {
                        ctrl.isEditorFocused = true
                        harness.canvasView.focusedElementID = "fuzz.editor"
                    }
                    let committedBefore = ctrl.editor.hasMarkedText ? ctrl.lastPreCompositionText : ctrl.editor.text
                    if !ctrl.editor.hasMarkedText {
                        ctrl.lastPreCompositionText = committedBefore
                    }
                    harness.canvasView.setMarkedText(
                        "nihao",
                        selectedRange: NSRange(location: 5, length: 0),
                        replacementRange: NSRange(location: NSNotFound, length: 0)
                    )
                    XCTAssertTrue(harness.canvasView.hasMarkedText(), ctxMsg("IME marked text must be active"))

                case 5: // Escape via TestHarness.pressKey (must verify IME-first + protected modal boundary!)
                    let hadIME = ctrl.isEditorFocused && harness.canvasView.hasMarkedText()
                    let stackBefore = ctrl.overlays.stack.map(\.id)
                    let protectedTop = ctrl.overlays.topModal?.id == "protected"
                    let shortcutsBefore = ctrl.shortcutHits.count
                    trace.append("pressKey(Esc,ime=\(hadIME),top=\(ctrl.overlays.topModal?.id ?? "none"))")
                    let handled = harness.pressKey(keyCode: 53, characters: "\u{1B}")
                    if hadIME {
                        XCTAssertTrue(handled, ctxMsg("IME-first Escape must be handled"))
                        XCTAssertFalse(harness.canvasView.hasMarkedText(), ctxMsg("IME-first Escape must clear marked text"))
                        XCTAssertEqual(ctrl.editor.text, ctrl.lastPreCompositionText, ctxMsg("IME-first Escape must restore pre-composition text"))
                        XCTAssertEqual(ctrl.overlays.stack.map(\.id), stackBefore, ctxMsg("IME-first Escape must NOT dismiss overlays"))
                        XCTAssertEqual(ctrl.shortcutHits.count, shortcutsBefore, ctxMsg("IME-first Escape must NOT fire shortcuts"))
                    } else if protectedTop {
                        XCTAssertTrue(handled, ctxMsg("Protected modal must consume Escape"))
                        XCTAssertEqual(ctrl.overlays.stack.map(\.id), stackBefore, ctxMsg("Protected modal must shield lower overlays from Escape"))
                        XCTAssertEqual(ctrl.shortcutHits.count, shortcutsBefore, ctxMsg("Protected modal must prevent global shortcuts on Escape"))
                    }

                case 6: // Click background control (must NEVER fire while any modal traps focus!)
                    let hadModal = ctrl.overlays.hasActiveModal
                    let bgBefore = ctrl.bgActionCount
                    trace.append("click(bg,modal=\(hadModal))")
                    _ = try harness.renderFrame()
                    _ = try harness.click(at: CGPoint(x: ctrl.bgButtonRect.midX, y: ctrl.bgButtonRect.midY))
                    if hadModal {
                        XCTAssertEqual(ctrl.bgActionCount, bgBefore, ctxMsg("Background button must NEVER fire behind an active modal"))
                    }

                case 7: // Tab / Shift+Tab focus loop (must stay trapped at zOrder >= activeModalMinZOrder!)
                    let backward = (rng.next() & 1) == 1
                    trace.append(backward ? "shiftTab" : "tab")
                    let focused = try harness.pressTab(backward: backward)
                    if let minZ = harness.canvasView.activeModalMinZOrder,
                       let fid = focused,
                       let scene = harness.lastScene,
                       let reg = scene.hitRegions.first(where: { $0.id == fid }) {
                        XCTAssertGreaterThanOrEqual(reg.zOrder, minZ, ctxMsg("Tab focus leaked below modalMinZOrder (\(reg.id) z=\(reg.zOrder) < \(minZ))"))
                    }

                case 8: // Dispatch non-editing-safe shortcut (Cmd+Z / 'g') — must NEVER fire while editing text!
                    let editing = ctrl.isEditorFocused
                    let hitsBefore = ctrl.shortcutHits.count
                    trace.append("pressKey(g,editing=\(editing))")
                    _ = harness.pressKey(keyCode: 5, characters: "g")
                    if editing {
                        XCTAssertEqual(ctrl.shortcutHits.count, hitsBefore, ctxMsg("Non-text-safe shortcut 'g' hijacked active text editor"))
                    }

                case 9: // Explicitly dismiss protected modal or blur editor
                    if ctrl.overlays.contains(id: "protected") {
                        trace.append("dismiss(protected)")
                        if let restored = ctrl.overlays.dismiss(id: "protected", animated: false) {
                            harness.canvasView.focusedElementID = restored
                        }
                    } else {
                        trace.append("blurEditor")
                        if ctrl.editor.hasMarkedText {
                            ctrl.editor.unmarkText()
                        }
                        ctrl.isEditorFocused = false
                    }

                default: // Render frame & check monotonic overlay stack Z-order invariant
                    trace.append("renderFrame")
                    _ = try harness.renderFrame()
                }

                // Universal overlay stack Z-order monotonicity invariant after every step
                let zOrders = ctrl.overlays.stack.map(\.baseZOrder)
                if zOrders.count > 1 {
                    for i in 1..<zOrders.count {
                        XCTAssertGreaterThan(zOrders[i], zOrders[i - 1], ctxMsg("Overlay stack Z-order must remain strictly ascending"))
                    }
                }
            }

            // Final teardown invariant
            ctrl.overlays.dismissAll(animated: false)
            XCTAssertFalse(ctrl.overlays.hasActiveModal, ctxMsg("dismissAll must clear active modals"))
            XCTAssertNil(ctrl.overlays.activeModalMinZOrder, ctxMsg("dismissAll must clear activeModalMinZOrder"))
        }
    }

    @MainActor
    func testWave16AddCardActiveLayerScopedClipOpacityRigidScaleZoomGuardAndSnapshot() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let compositor = try Compositor(device: device)
        let ctx = RenderContext(atlas: compositor.atlas)
        let vp = CGSize(width: 400, height: 300)

        // 1. RenderContext.addCard obeys ctx.activeLayer (default .cards when activeLayer == .baseChrome)
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.addCard(CGRect(x: 10, y: 10, width: 80, height: 60), radiusPt: 8, tint: SIMD4<Float>(1, 0, 0, 1))
        ctx.withLayer(.overlay) {
            ctx.addCard(CGRect(x: 100, y: 10, width: 80, height: 60), radiusPt: 8, tint: SIMD4<Float>(0, 1, 0, 1))
            ctx.addCard(CGRect(x: 200, y: 10, width: 80, height: 60), radiusPt: 8, tint: SIMD4<Float>(0, 0, 1, 1), layer: .promotedCard)
        }
        let layerScene = ctx.finishScene()
        XCTAssertEqual(layerScene.layerQuads[RenderLayer.cards.rawValue].count, 1, "Default addCard must emit into .cards")
        XCTAssertEqual(layerScene.layerQuads[RenderLayer.overlay.rawValue].count, 1, "addCard inside withLayer(.overlay) must emit into .overlay")
        XCTAssertEqual(layerScene.layerQuads[RenderLayer.promotedCard.rawValue].count, 1, "Explicit layer: on addCard must still override activeLayer")

        // 2. Scoped withClip(_:) + withOpacity(_:) + withSubCanvas alignment
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.withClip(CGRect(x: 20, y: 20, width: 100, height: 100)) {
            ctx.withClip(CGRect(x: 50, y: 40, width: 100, height: 100)) {
                // Intersection = (50, 40, 70, 80)
                ctx.addRect(CGRect(x: 0, y: 0, width: 200, height: 200), fill: SIMD4<Float>(1, 1, 1, 1), layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "clipped_hit", rectPt: CGRect(x: 0, y: 0, width: 200, height: 200), zOrder: 10))
            }
            ctx.withClip(CGRect(x: 200, y: 200, width: 50, height: 50)) {
                // Disjoint -> reject-all clip sentinel
                ctx.addRect(CGRect(x: 0, y: 0, width: 200, height: 200), fill: SIMD4<Float>(1, 0, 0, 1), layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "disjoint_hit", rectPt: CGRect(x: 0, y: 0, width: 200, height: 200), zOrder: 20))
            }
            ctx.withSubCanvas(offsetPt: CGPoint(x: 30, y: 10)) {
                // Outer clip (20,20,100,100) shifted to local (-10,10,100,100), intersected with local (0,0,40,40)
                // -> local (0,10,40,30) -> screen (30,20,40,30)
                ctx.withClip(CGRect(x: 0, y: 0, width: 40, height: 40)) {
                    ctx.addRect(CGRect(x: 0, y: 0, width: 40, height: 40), fill: SIMD4<Float>(0, 1, 0, 1), layer: .cards)
                }
            }
        }
        ctx.withOpacity(0.5) {
            ctx.withOpacity(0.5) {
                ctx.addRect(CGRect(x: 10, y: 10, width: 40, height: 40), fill: SIMD4<Float>(1, 1, 1, 1), opacity: 1.0, layer: .overlay)
                ctx.addCard(CGRect(x: 10, y: 10, width: 40, height: 40), radiusPt: 4, tint: SIMD4<Float>(1, 1, 1, 1), opacity: 1.0, layer: .overlay)
            }
            ctx.withOpacity(0.0) {
                ctx.addRect(CGRect(x: 10, y: 10, width: 40, height: 40), fill: SIMD4<Float>(1, 1, 1, 1), layer: .shellOverlay)
                ctx.addLiquidGlass(CGRect(x: 10, y: 10, width: 80, height: 40), radiusPt: 12, layer: .glassChrome)
            }
        }
        let clipOpScene = ctx.finishScene()
        XCTAssertEqual(clipOpScene.layerUI[RenderLayer.baseChrome.rawValue].count, 2)
        XCTAssertEqual(clipOpScene.layerUI[RenderLayer.baseChrome.rawValue][0].clipRect, SIMD4<Float>(50, 40, 70, 80))
        XCTAssertLessThan(clipOpScene.layerUI[RenderLayer.baseChrome.rawValue][1].clipRect.x, -500_000, "Disjoint nested clips must emit reject-all sentinel")
        XCTAssertEqual(clipOpScene.layerUI[RenderLayer.cards.rawValue][0].clipRect, SIMD4<Float>(30, 20, 40, 30), "withClip inside withSubCanvas must not double-offset")
        XCTAssertEqual(clipOpScene.hitTest(pointPt: CGPoint(x: 60, y: 50))?.id, "clipped_hit")
        XCTAssertNil(clipOpScene.hitTest(pointPt: CGPoint(x: 30, y: 30)), "Point outside intersected clip must not hit")
        XCTAssertEqual(clipOpScene.layerUI[RenderLayer.overlay.rawValue].first?.params0.w ?? -1, 0.25, accuracy: 1e-4)
        XCTAssertEqual(clipOpScene.layerQuads[RenderLayer.overlay.rawValue].first?.instance.params0.w ?? -1, 0.25, accuracy: 1e-4)
        XCTAssertEqual(clipOpScene.layerUI[RenderLayer.shellOverlay.rawValue].count, 0, "withOpacity(0) must skip emitting UI instances")
        XCTAssertTrue(clipOpScene.glassBandsPx.isEmpty, "withOpacity(0) must not emit glass blur bands")

        // 3. GPU-verified withTransform(scale:) + nested scale + outer withClip + scale==0 pruning
        let pivot = CGPoint(x: 200, y: 150)
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        ctx.withClip(CGRect(x: 185, y: 100, width: 100, height: 100)) {
            ctx.withTransform(pivotPt: pivot, scale: 0.5) {
                // Original 100x100 centered at (200,150) -> scaled 50x50 covering x:[175..225], y:[125..175]
                // Clipped by outer screen clip x:[185..285] -> visible x:[185..225], y:[125..175]
                ctx.addRect(CGRect(x: 150, y: 100, width: 100, height: 100), fill: SIMD4<Float>(1, 0, 0, 1), layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "scaled_btn", rectPt: CGRect(x: 150, y: 100, width: 100, height: 100), zOrder: 10))
                ctx.withTransform(pivotPt: pivot, scale: 0.5) {
                    // Nested 0.5 * 0.5 = 0.25 -> 25x25 covering x:[187.5..212.5]
                    ctx.registerHit(HitRegion(id: "nested_scaled_btn", rectPt: CGRect(x: 150, y: 100, width: 100, height: 100), zOrder: 20))
                }
            }
        }
        ctx.withTransform(pivotPt: pivot, scale: 0.0) {
            ctx.addRect(CGRect(x: 10, y: 10, width: 40, height: 40), fill: SIMD4<Float>(0, 1, 0, 1), layer: .cards)
            ctx.registerHit(HitRegion(id: "zero_scaled_btn", rectPt: CGRect(x: 10, y: 10, width: 40, height: 40), zOrder: 30))
        }
        let scaleScene = ctx.finishScene()
        XCTAssertEqual(scaleScene.layerUI[RenderLayer.cards.rawValue].count, 0, "scale == 0 must prune emitted geometry")
        XCTAssertNil(scaleScene.hitRegions.first(where: { $0.id == "zero_scaled_btn" }), "scale == 0 must prune emitted hit regions")
        XCTAssertEqual(scaleScene.hitTest(pointPt: CGPoint(x: 200, y: 150))?.id, "nested_scaled_btn")
        XCTAssertEqual(scaleScene.hitTest(pointPt: CGPoint(x: 220, y: 150))?.id, "scaled_btn")
        XCTAssertNil(scaleScene.hitTest(pointPt: CGPoint(x: 180, y: 150)), "Outer screen clip x>=185 must clip scaled HitRegion")
        XCTAssertNil(scaleScene.hitTest(pointPt: CGPoint(x: 240, y: 150)), "Point outside 0.5x scaled rect (maxX=225) must miss")
        let nestedHit = try XCTUnwrap(scaleScene.hitRegions.first(where: { $0.id == "nested_scaled_btn" }))
        XCTAssertEqual(nestedHit.bodyScale, 0.25, accuracy: 1e-4)
        XCTAssertEqual(nestedHit.screenBoundingRectPt.width, 25.0, accuracy: 1e-3)

        let (scaledImg, _) = try compositor.encodeOffscreen(scene: scaleScene)
        let insidePx = try XCTUnwrap(PixelOracle.samplePixel(in: scaledImg, x: 200, y: 150))
        let outerClippedPx = try XCTUnwrap(PixelOracle.samplePixel(in: scaledImg, x: 180, y: 150))
        let outsideScaledPx = try XCTUnwrap(PixelOracle.samplePixel(in: scaledImg, x: 240, y: 150))
        XCTAssertGreaterThan(insidePx.x, 0.8, "Center of 0.5x scaled red rect must render red on GPU")
        XCTAssertLessThan(outerClippedPx.x, 0.1, "Outer screen clip must clip scaled rect pixels at x=180")
        XCTAssertLessThan(outsideScaledPx.x, 0.1, "Pixels at x=240 (inside unscaled 100x100, outside 0.5x 50x50) must stay black")

        // 4. ZeroKitCanvasView double-click zoom guard
        let guardHarness = try TestHarness(
            viewportPt: vp,
            scale: 1.0,
            buildScene: { ctx, size, _, _, _ in
                ctx.skipDefaultBackdrop = true
                ctx.clearColor = SIMD4<Float>(0, 0.8, 0, 1)
                ctx.addRect(CGRect(origin: .zero, size: size), fill: SIMD4<Float>(0, 0.8, 0, 1), layer: .baseChrome)
            }
        )
        let cv = guardHarness.canvasView
        XCTAssertFalse(cv.shouldSuppressWindowDragDoubleClick(at: CGPoint(x: 40, y: 20), timestamp: 10.0, clickCount: 2))
        cv.recordInteractiveControlClick(at: CGPoint(x: 40, y: 20), timestamp: 10.0)
        XCTAssertTrue(cv.shouldSuppressWindowDragDoubleClick(at: CGPoint(x: 50, y: 24), timestamp: 10.15, clickCount: 2), "Rapid double-click within 28pt of just-clicked control must suppress titlebar zoom")
        XCTAssertFalse(cv.shouldSuppressWindowDragDoubleClick(at: CGPoint(x: 50, y: 24), timestamp: 10.15, clickCount: 1), "Single-click must not be suppressed")
        XCTAssertFalse(cv.shouldSuppressWindowDragDoubleClick(at: CGPoint(x: 100, y: 20), timestamp: 10.15, clickCount: 2), "Double-click > 28pt away must not be suppressed")
        XCTAssertFalse(cv.shouldSuppressWindowDragDoubleClick(at: CGPoint(x: 42, y: 20), timestamp: 10.0 + NSEvent.doubleClickInterval + 0.1, clickCount: 2), "Double-click after NSEvent.doubleClickInterval must not be suppressed")

        // 5. One-shot compositor.snapshotSceneTexture() (multi-pass fast blit) & snapshotSceneTexture(from:) (single-pass fallback)
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        // Pass 0 content (red rect)
        ctx.addRect(CGRect(x: 0, y: 0, width: 400, height: 300), fill: SIMD4<Float>(0.9, 0.1, 0.1, 1), layer: .baseChrome)
        // Glass trigger + .overlay modal (blue rect covering center — must NOT appear in Pass 0 snapshot!)
        ctx.addLiquidGlass(CGRect(x: 20, y: 20, width: 60, height: 30), radiusPt: 10, layer: .glassChrome)
        ctx.addRect(CGRect(x: 100, y: 75, width: 200, height: 150), fill: SIMD4<Float>(0.1, 0.2, 0.95, 1), layer: .overlay)
        let multiPassScene = ctx.finishScene()
        _ = try compositor.encodeOffscreen(scene: multiPassScene)

        let fastSnap = try XCTUnwrap(compositor.snapshotSceneTexture(), "Multi-pass frame must support zero-re-render GPU blit snapshot")
        XCTAssertEqual(fastSnap.width, 400)
        XCTAssertEqual(fastSnap.height, 300)

        // Composite snapshot back as a single quad into a fresh frame and inspect pixels
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        ctx.addCard(CGRect(origin: .zero, size: vp), radiusPt: 0, rgbaTexture: fastSnap, layer: .cards)
        let replayImg = try compositor.encodeOffscreen(scene: ctx.finishScene()).image
        let snapCenter = try XCTUnwrap(PixelOracle.samplePixel(in: replayImg, x: 200, y: 150))
        XCTAssertGreaterThan(snapCenter.x, 0.7, "Pass 0 snapshot must preserve outgoing page content")
        XCTAssertLessThan(snapCenter.z, 0.25, "Pass 0 snapshot must exclude .overlay / shell chrome")

        // Single-pass frame must invalidate stale sceneTex blit and work via snapshotSceneTexture(from:)
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0.05, 0.85, 0.15, 1)
        ctx.addRect(CGRect(origin: .zero, size: vp), fill: SIMD4<Float>(0.05, 0.85, 0.15, 1), layer: .baseChrome)
        let singlePassScene = ctx.finishScene()
        _ = try compositor.encodeOffscreen(scene: singlePassScene)
        XCTAssertNil(compositor.snapshotSceneTexture(), "Single-pass frame must NOT return stale sceneTex from an earlier multi-pass page")
        let fallbackSnap = try XCTUnwrap(compositor.snapshotSceneTexture(from: singlePassScene))
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.addCard(CGRect(origin: .zero, size: vp), radiusPt: 0, rgbaTexture: fallbackSnap, layer: .cards)
        let fallbackImg = try compositor.encodeOffscreen(scene: ctx.finishScene()).image
        let fbCenter = try XCTUnwrap(PixelOracle.samplePixel(in: fallbackImg, x: 200, y: 150))
        XCTAssertGreaterThan(fbCenter.y, 0.7, "Single-pass fallback snapshot must render Pass 0 green page accurately")

        // ZeroKitCanvasView convenience wrapper automatically falls back to lastScene on single-pass pages,
        // AND must survive production `releaseGeometryStorage()` without crashing (Astra P0.1)!
        _ = try guardHarness.renderFrame()
        var released = singlePassScene
        released.releaseGeometryStorage()
        XCTAssertFalse(released.hasRetainedGeometry)
        XCTAssertNil(compositor.snapshotSceneTexture(from: released), "Defensive guard must reject released scene instead of crashing")
        guardHarness.canvasView.releaseLastSceneGeometryForTesting()
        let viewSnap = try XCTUnwrap(guardHarness.canvasView.snapshotSceneTexture(), "Canvas snapshot must cleanly rebuild when lastScene geometry was released")
        XCTAssertEqual(viewSnap.width, 400)
        XCTAssertEqual(viewSnap.height, 300)

        // 6. Astra P1.1 (semaphore deinit safety), P1.3 (rotated inner clip), P1.4 (nested tiny scale collapse), P1.5 (subcanvas metaball), P2.3 (null-clipped glass), P2.8 (gesture/window-scoped guard)
        do {
            let ephemeralCompositor = try Compositor(device: device)
            let snap = ephemeralCompositor.snapshotSceneTexture(from: singlePassScene)
            XCTAssertNotNil(snap, "Ephemeral compositor snapshot must not SIGTRAP on immediate deinit")
        }

        // P1.3: Rotated inner clip (+90 deg clockwise around (200,150)):
        // Full rect x:[150..250], y:[100..200], inner clip right half x:[200..250], y:[100..200].
        // After +90 deg rotation around (200,150): local (225, 150) -> screen (200, 175) [INSIDE clip],
        // local (175, 150) -> screen (200, 125) [CLIPPED OUT]!
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        ctx.withTransform(pivotPt: pivot, angleRad: Float.pi * 0.5) {
            ctx.withClip(CGRect(x: 200, y: 100, width: 50, height: 100)) {
                ctx.addRect(CGRect(x: 150, y: 100, width: 100, height: 100), fill: SIMD4<Float>(0, 0.9, 1, 1), layer: .baseChrome)
                ctx.registerHit(HitRegion(id: "rot_clipped_hit", rectPt: CGRect(x: 150, y: 100, width: 100, height: 100), zOrder: 10))
            }
        }
        // P1.4: Nested small scales 0.02 * 0.02 = 0.0004 must collapse, NEVER resurrect to 1.0!
        ctx.withTransform(pivotPt: pivot, scale: 0.02) {
            ctx.withTransform(pivotPt: pivot, scale: 0.02) {
                ctx.registerHit(HitRegion(id: "tiny_nested_hit", rectPt: CGRect(x: 100, y: 50, width: 200, height: 200), zOrder: 50))
            }
        }
        // P2.3: Fully clipped glass inside withClip(.null) must NOT trigger blur pyramid!
        ctx.withClip(.null) {
            ctx.addLiquidGlass(CGRect(x: 10, y: 10, width: 80, height: 40), radiusPt: 10, layer: .glassChrome)
        }
        let rotScene = ctx.finishScene()
        XCTAssertTrue(rotScene.glassBandsPx.isEmpty, "Glass inside withClip(.null) must not emit blur bands")
        let tinyHit = try XCTUnwrap(rotScene.hitRegions.first(where: { $0.id == "tiny_nested_hit" }))
        XCTAssertEqual(tinyHit.bodyScale, 0.0, accuracy: 1e-6, "Composed scale <= 0.001 must collapse to 0, never resurrect to 1.0")
        XCTAssertFalse(tinyHit.containsScreenPoint(pivot))
        XCTAssertEqual(tinyHit.screenBoundingRectPt, .zero)
        XCTAssertEqual(rotScene.hitTest(pointPt: CGPoint(x: 200, y: 175))?.id, "rot_clipped_hit", "Unclipped half of rotated hit region must hit")
        XCTAssertNil(rotScene.hitTest(pointPt: CGPoint(x: 200, y: 125)), "Clipped half of rotated hit region must miss")
        let (rotImg, _) = try compositor.encodeOffscreen(scene: rotScene)
        let rotVisiblePx = try XCTUnwrap(PixelOracle.samplePixel(in: rotImg, x: 200, y: 175))
        let rotClippedPx = try XCTUnwrap(PixelOracle.samplePixel(in: rotImg, x: 200, y: 125))
        XCTAssertGreaterThan(rotVisiblePx.z, 0.8, "Unclipped rotated half must render cyan on GPU")
        XCTAssertLessThan(rotClippedPx.z, 0.1, "Clipped rotated half must be discarded by local-space fragment clip")

        // P1.5: addLiquidField must include subCanvasOffsetPt + withRigidBody shift
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false)
        ctx.withSubCanvas(offsetPt: CGPoint(x: 50, y: 20)) {
            ctx.withTransform(offsetPt: CGPoint(x: 10, y: 5), pivotPt: .zero) {
                ctx.addLiquidField(
                    boundsPt: CGRect(x: 0, y: 0, width: 120, height: 60),
                    shapes: [
                        (centerPt: SIMD2<Float>(20, 20), halfSizePt: SIMD2<Float>(20, 20), radiusPt: 10, angleRad: 0),
                        (centerPt: SIMD2<Float>(70, 20), halfSizePt: SIMD2<Float>(20, 20), radiusPt: 10, angleRad: 0)
                    ]
                )
            }
        }
        let metaScene = ctx.finishScene()
        let lfCmd = try XCTUnwrap(metaScene.layerQuads[RenderLayer.glassChrome.rawValue].first)
        // Bounds origin (0,0) shifted by subCanvasOffset (50,20) + withTransform (10,5) = (60,25), with rect-local shape0 at (20,20) -> world (80,45)!
        XCTAssertEqual(lfCmd.instance.rect.x, 60, accuracy: 0.5, "LiquidField quad origin X must include subCanvasOffset + withTransform offset (0+50+10=60)")
        XCTAssertEqual(lfCmd.instance.rect.y, 25, accuracy: 0.5, "LiquidField quad origin Y must include subCanvasOffset + withTransform offset (0+20+5=25)")

        // P2.8: Timestamp 0.0 validity + clearInteractiveControlClick resets guard
        cv.recordInteractiveControlClick(at: CGPoint(x: 30, y: 15), timestamp: 0.0)
        XCTAssertTrue(cv.shouldSuppressWindowDragDoubleClick(at: CGPoint(x: 32, y: 15), timestamp: 0.1, clickCount: 2))
        cv.clearInteractiveControlClick()
        XCTAssertFalse(cv.shouldSuppressWindowDragDoubleClick(at: CGPoint(x: 32, y: 15), timestamp: 0.1, clickCount: 2))

        // 7. Single-quad analytical GPU Cubic Bezier SDF (Mode 11 SubMode 4): 1 instance, smooth gradient, zero joint beads
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0.08, 0.08, 0.09, 1.0)
        ctx.addCubicBezier(
            from: CGPoint(x: 80, y: 240),
            control1: CGPoint(x: 200, y: 240),
            control2: CGPoint(x: 120, y: 60),
            to: CGPoint(x: 260, y: 60),
            widthPt: 3.0,
            color: SIMD4<Float>(0.2, 0.92, 0.55, 1.0),
            endColor: SIMD4<Float>(0.98, 0.65, 0.2, 1.0),
            glowRadiusPt: 4.0,
            layer: .baseChrome
        )
        let bezScene = ctx.finishScene()
        XCTAssertEqual(bezScene.layerUI[RenderLayer.baseChrome.rawValue].count, 1, "addCubicBezier must emit 1 single analytical GPU quad (zero segment overlap beads)")
        let (bezImg, _) = try compositor.encodeOffscreen(scene: bezScene)
        // Evaluate midpoint B(0.5) = 0.125*p0 + 0.375*p1 + 0.375*p2 + 0.125*p3 = (162.5, 150) -> px (325, 300)
        let midPx = try XCTUnwrap(PixelOracle.samplePixel(in: bezImg, x: 325, y: 300))
        XCTAssertGreaterThan(midPx.x, 0.45, "Midpoint of green->amber Bezier must smoothly blend red channel")
        XCTAssertGreaterThan(midPx.y, 0.65, "Midpoint of green->amber Bezier must stay bright green/yellow")

        // 8. Inspector overlap avoidance + AX audit + LargeTextEditorBlueprint CJK/IME lifecycle
        let insp = InspectorOverlay(isEnabled: true)
        ctx.beginFrame(viewportPt: CGSize(width: 1100, height: 700), scale: 1.0, isLightMode: false)
        ctx.registerHit(HitRegion(id: "labeled_btn", rectPt: CGRect(x: 20, y: 20, width: 80, height: 28), role: .button, label: "Save"))
        ctx.registerHit(HitRegion(id: "unlabeled_btn", rectPt: CGRect(x: 120, y: 20, width: 80, height: 28), role: .button, label: ""))
        let perfRect = CGRect(x: 768, y: 444, width: 316, height: 216)
        insp.draw(into: ctx, viewportPt: CGSize(width: 1100, height: 700), hoveredID: "labeled_btn", pointerPt: CGPoint(x: 40, y: 30), avoidBottomRightRectPt: perfRect)
        _ = ctx.finishScene()
        XCTAssertFalse(insp.lastHudRectPt.intersects(perfRect), "ZeroKit Inspector HUD must never overlap Performance & Power HUD")
        XCTAssertEqual(insp.lastUnlabeledAXIDs, ["unlabeled_btn"], "Inspector AX audit must detect unlabeled interactive controls")
        XCTAssertEqual(InspectorOverlay.axRoleName(for: .slider), "AXSlider")

        let cjkEd = LargeTextEditorBlueprint(initialText: "hello world")
        cjkEd.setSelection(utf16Range: 6..<11) // "world"
        cjkEd.setMarkedText("nihao", selectedRangeRelative: 5..<5)
        XCTAssertTrue(cjkEd.hasMarkedText)
        XCTAssertEqual(cjkEd.buffer.fullString(), "hello nihao")
        cjkEd.discardMarkedText() // Escape cancels IME -> restores "world"!
        XCTAssertFalse(cjkEd.hasMarkedText)
        XCTAssertEqual(cjkEd.buffer.fullString(), "hello world")
        cjkEd.setMarkedText("nihao", selectedRangeRelative: 5..<5)
        cjkEd.insertCommittedText("你好")
        XCTAssertFalse(cjkEd.hasMarkedText)
        XCTAssertEqual(cjkEd.buffer.fullString(), "hello 你好")
        XCTAssertTrue(cjkEd.undo(), "Committed CJK phrase must undo atomically in one step")
        XCTAssertEqual(cjkEd.buffer.fullString(), "hello world")
    }

    @MainActor
    func testWave17OrderedGroupsPageTransitionMorphVelocityHeroTransitionPocketFeatherAndTimeScale() throws {
        // 1. ZeroKitDebug.animationTimeScale & ZeroKitCanvasView.debugTimeScale (CPU-safe, runs even without GPU)
        defer { ZeroKitDebug.animationTimeScale = 1.0 }
        ZeroKitDebug.animationTimeScale = 0.0001
        XCTAssertEqual(ZeroKitDebug.animationTimeScale, 0.01, accuracy: 1e-5)
        ZeroKitDebug.animationTimeScale = 50.0
        XCTAssertEqual(ZeroKitDebug.animationTimeScale, 10.0, accuracy: 1e-5)
        ZeroKitDebug.animationTimeScale = .nan
        XCTAssertEqual(ZeroKitDebug.animationTimeScale, 1.0, accuracy: 1e-5)

        let raw120: Float = 1.0 / 120.0
        let slow3x = ZeroKitDebug.scaledPhysicsDelta(raw120, viewScale: 1.0 / 3.0)
        XCTAssertEqual(slow3x, raw120 / 3.0, accuracy: 1e-5, "3x slow-mo at 120Hz must not clamp back up to 1/240s")

        // Astra P1.1 regression: real Spring1D.step & ScrollAxisState.step must preserve slow-mo & fast-forward proportionality
        var displacements: [Float] = []
        for scaleVal: Float in [0.01, 1.0 / 3.0, 0.5, 1.0, 6.0, 10.0] {
            var sp = Spring1D.apple(response: 0.30, dampingFraction: 0.86, initial: 0)
            sp.target = 100
            _ = sp.step(dt: ZeroKitDebug.scaledPhysicsDelta(raw120, viewScale: scaleVal))
            displacements.append(sp.position)
        }
        for i in 1..<displacements.count {
            XCTAssertGreaterThan(displacements[i], displacements[i - 1], "Spring displacement must strictly increase with timeScale (\(displacements))")
        }

        ZeroKitDebug.animationTimeScale = 0.5
        XCTAssertEqual(ZeroKitDebug.scaledPhysicsDelta(raw120, viewScale: 1.0 / 3.0), raw120 / 6.0, accuracy: 1e-5)
        ZeroKitDebug.animationTimeScale = 1.0

        // 2. MorphGroup.resolve(..., seedFrom:) preserves velocity across cross-ID handoffs
        let morph = MorphGroup(response: 0.30, dampingFraction: 0.86)
        morph.beginFrame()
        _ = morph.resolve(id: "src", targetRect: CGRect(x: 0, y: 20, width: 100, height: 100), targetRadiusPt: 12)
        _ = morph.resolve(id: "src", targetRect: CGRect(x: 400, y: 220, width: 300, height: 240), targetRadiusPt: 24)
        for _ in 0..<5 {
            _ = morph.step(dt: 1.0 / 120.0)
        }
        let srcVel = try XCTUnwrap(morph.velocity(for: "src"))
        XCTAssertGreaterThan(srcVel.dx, 200, "Source morph track must have substantial positive X velocity mid-flight")
        let srcFrame = morph.resolve(id: "src", targetRect: CGRect(x: 400, y: 220, width: 300, height: 240), targetRadiusPt: 24)

        let seeded = morph.resolve(id: "dst_seeded", targetRect: CGRect(x: 400, y: 220, width: 300, height: 240), targetRadiusPt: 24, seedFrom: "src")
        let dstVel = try XCTUnwrap(morph.velocity(for: "dst_seeded"))
        XCTAssertEqual(dstVel.dx, srcVel.dx, accuracy: 0.05, "seedFrom must preserve X velocity")
        XCTAssertEqual(dstVel.dy, srcVel.dy, accuracy: 0.05, "seedFrom must preserve Y velocity")
        XCTAssertEqual(dstVel.dw, srcVel.dw, accuracy: 0.05, "seedFrom must preserve width velocity")
        XCTAssertEqual(dstVel.dh, srcVel.dh, accuracy: 0.05, "seedFrom must preserve height velocity")
        XCTAssertEqual(dstVel.dr, srcVel.dr, accuracy: 0.05, "seedFrom must preserve radius velocity")
        XCTAssertEqual(seeded.rect.origin.x, srcFrame.rect.origin.x, accuracy: 0.05)

        // Compare 1 step of velocity-seeded handoff vs a zero-velocity control starting at the exact same rect
        let ctrlMorph = MorphGroup(response: 0.30, dampingFraction: 0.86)
        ctrlMorph.snap(id: "zero_vel", to: srcFrame.rect, radiusPt: srcFrame.radiusPt)
        _ = ctrlMorph.resolve(id: "zero_vel", targetRect: CGRect(x: 400, y: 220, width: 300, height: 240), targetRadiusPt: 24)
        _ = morph.step(dt: 1.0 / 60.0)
        _ = ctrlMorph.step(dt: 1.0 / 60.0)
        let afterSeeded = morph.resolve(id: "dst_seeded", targetRect: CGRect(x: 400, y: 220, width: 300, height: 240), targetRadiusPt: 24)
        let afterZero = ctrlMorph.resolve(id: "zero_vel", targetRect: CGRect(x: 400, y: 220, width: 300, height: 240), targetRadiusPt: 24)
        XCTAssertGreaterThan(afterSeeded.rect.origin.x, afterZero.rect.origin.x + 2.0, "Velocity-preserved handoff must carry momentum on the next step")

        // Reduce Motion still snaps immediately with 0 velocity
        let rmFrame = morph.resolve(id: "rm_dst", targetRect: CGRect(x: 500, y: 100, width: 200, height: 150), targetRadiusPt: 8, seedFrom: "src", reduceMotion: true)
        XCTAssertEqual(rmFrame.rect.origin.x, 500, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(morph.velocity(for: "rm_dst")).dx, 0, accuracy: 0.001)

        // 3. Bidirectional multi-flight interruptible HeroTransition
        let hero = HeroTransition(response: 0.24, dampingFraction: 0.88)
        let srcA = CGRect(x: 20, y: 40, width: 140, height: 100)
        let srcB = CGRect(x: 200, y: 40, width: 140, height: 100)
        let dest = CGRect(x: 0, y: 0, width: 800, height: 600)

        hero.present(id: "cardA", fromRect: srcA, fromRadiusPt: 14, toRect: dest, toRadiusPt: 0)
        XCTAssertEqual(hero.presentedID, "cardA")
        for _ in 0..<8 { _ = hero.step(dt: 1.0 / 120.0) }
        let midA = try XCTUnwrap(hero.flight(for: "cardA"))
        XCTAssertEqual(midA.phase, .presenting)
        XCTAssertGreaterThan(midA.progress, 0.05)
        XCTAssertLessThan(midA.progress, 0.95)

        // Click Card B while Card A is mid-flight -> Card A reverses to .dismissing, both active back-to-front
        hero.present(id: "cardB", fromRect: srcB, fromRadiusPt: 14, toRect: dest, toRadiusPt: 0)
        XCTAssertEqual(hero.presentedID, "cardB")
        XCTAssertEqual(hero.activeFlights.map(\.id), ["cardA", "cardB"])
        XCTAssertEqual(hero.flight(for: "cardA")?.phase, .dismissing)
        XCTAssertEqual(hero.flight(for: "cardB")?.phase, .presenting)

        for _ in 0..<5 { _ = hero.step(dt: 1.0 / 120.0) }
        let aBeforeReclick = try XCTUnwrap(hero.flight(for: "cardA")).rect.width
        // Re-click Card A mid-dismiss -> rises back to front without jumping back to srcA
        hero.present(id: "cardA", fromRect: srcA, fromRadiusPt: 14, toRect: dest, toRadiusPt: 0)
        XCTAssertEqual(hero.activeFlights.map(\.id), ["cardB", "cardA"])
        XCTAssertEqual(hero.flight(for: "cardA")?.phase, .presenting)
        XCTAssertEqual(try XCTUnwrap(hero.flight(for: "cardA")).rect.width, aBeforeReclick, accuracy: 0.01)

        // Step until settled -> dismissing cardB auto-cleans, cardA reaches .presented
        for _ in 0..<240 {
            if !hero.step(dt: 1.0 / 120.0) { break }
        }
        XCTAssertFalse(hero.isAnimating)
        XCTAssertEqual(hero.activeFlights.map(\.id), ["cardA"])
        XCTAssertEqual(hero.flight(for: "cardA")?.phase, .presented)

        // Interactive dismiss scrub -> cancel -> snap back, then commit dismiss -> auto-remove
        hero.beginInteractiveDismiss(id: "cardA")
        hero.updateInteractiveDismiss(id: "cardA", progress: 0.45)
        XCTAssertEqual(try XCTUnwrap(hero.flight(for: "cardA")).progress, 0.45, accuracy: 0.001)
        hero.finishInteractiveDismiss(id: "cardA", shouldDismiss: false, velocityProgress: 3.0)
        for _ in 0..<240 {
            if !hero.step(dt: 1.0 / 120.0) { break }
        }
        XCTAssertEqual(hero.flight(for: "cardA")?.phase, .presented)

        hero.beginInteractiveDismiss(id: "cardA")
        hero.updateInteractiveDismiss(id: "cardA", progress: 0.35)
        hero.finishInteractiveDismiss(id: "cardA", shouldDismiss: true, velocityProgress: -4.0)
        for _ in 0..<240 {
            if !hero.step(dt: 1.0 / 120.0) { break }
        }
        XCTAssertTrue(hero.activeFlights.isEmpty, "Settled dismissing hero flight must auto-remove")

        // Reduce Motion present & dismiss snap cleanly (Astra P1.4: clears already-dismissing flights too!)
        hero.present(id: "rmOld", fromRect: srcA, toRect: dest)
        hero.dismiss(id: "rmOld")
        hero.present(id: "rmCard", fromRect: srcB, toRect: dest, reduceMotion: true)
        XCTAssertEqual(hero.activeFlights.map(\.id), ["rmCard"], "present(..., reduceMotion: true) must clear already-dismissing flights immediately")
        XCTAssertEqual(hero.flight(for: "rmCard")?.phase, .presented)
        XCTAssertFalse(hero.isAnimating)
        hero.dismissActive(reduceMotion: true)
        XCTAssertTrue(hero.activeFlights.isEmpty)

        // Astra P1.3 regression: stale interactive callbacks on an interrupted flight must be safely ignored
        hero.present(id: "staleA", fromRect: srcA, toRect: dest, reduceMotion: true)
        hero.beginInteractiveDismiss(id: "staleA")
        hero.present(id: "staleB", fromRect: srcB, toRect: dest)
        hero.updateInteractiveDismiss(id: "staleA", progress: 0.5)
        hero.finishInteractiveDismiss(id: "staleA", shouldDismiss: false, velocityProgress: 2.0)
        XCTAssertEqual(hero.flight(for: "staleA")?.phase, .dismissing, "Stale finishInteractiveDismiss must never resurrect interrupted flight")
        XCTAssertEqual(hero.flight(for: "staleA")?.isInteractive, false)
        // Astra P1.5 regression: CGRect.null / NaN geometry must not poison springs
        hero.dismiss(id: "staleA", toRect: .null, toRadiusPt: .nan)
        for _ in 0..<240 { if !hero.step(dt: 1.0 / 120.0) { break } }
        XCTAssertEqual(hero.activeFlights.map(\.id), ["staleB"], "Interrupted staleA must settle & auto-remove even after CGRect.null dismiss")

        // Astra P0.3 regression: StagePerspective3D.layerMask supports all layers including .shellGlassChrome (8)
        let shell3D = StagePerspective3D(
            amount: 1.0,
            centerPt: SIMD2<Float>(400, 300),
            pitchRad: 0.1,
            yawRad: 0.1,
            foldRad: 0,
            layerMask: 1 << UInt16(RenderLayer.shellGlassChrome.rawValue)
        )
        XCTAssertTrue(shell3D.isActive(forLayer: RenderLayer.shellGlassChrome.rawValue))

        // --- GPU-backed verification ---
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal GPU unavailable")
        }
        let compositor = try Compositor(device: device)
        let ctx = RenderContext(atlas: compositor.atlas)

        // Verify ZeroKitCanvasView debugTimeScale property
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        canvas.debugTimeScale = 1.0 / 3.0
        XCTAssertEqual(canvas.effectiveAnimationTimeScale, 1.0 / 3.0, accuracy: 1e-5)
        ZeroKitDebug.animationTimeScale = 0.5
        XCTAssertEqual(canvas.effectiveAnimationTimeScale, 1.0 / 6.0, accuracy: 1e-5)
        ZeroKitDebug.animationTimeScale = 1.0

        // 4. configureTopScrollEdgeEffect floatingSidebar default vs standard sidebar inset
        ctx.beginFrame(viewportPt: CGSize(width: 600, height: 200), scale: 1.0, isLightMode: false, leadingSafeAreaPt: 210)
        ctx.configureTopScrollEdgeEffect(scrollOffsetY: 40, barHeightPt: 60, floatingSidebar: true)
        let floatScene = ctx.finishScene()
        XCTAssertEqual(floatScene.scrollEdgePocket?.leadingInsetPt ?? -1, 0, accuracy: 0.01, "floatingSidebar: true must default leadingInsetPt to 0")
        XCTAssertEqual(floatScene.scrollEdgePocket?.horizontalFeatherPt ?? -1, 16.0, accuracy: 0.01)

        ctx.beginFrame(viewportPt: CGSize(width: 600, height: 200), scale: 1.0, isLightMode: false, leadingSafeAreaPt: 210)
        ctx.configureTopScrollEdgeEffect(scrollOffsetY: 40, barHeightPt: 60, floatingSidebar: false)
        let standardScene = ctx.finishScene()
        XCTAssertEqual(standardScene.scrollEdgePocket?.leadingInsetPt ?? -1, 210, accuracy: 0.01)

        // 5. GPU pixel readback: horizontal feather on scrollEdgePocketFragment eliminates hard vertical seam
        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 140), scale: 1.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(x: 0, y: 0, width: 300, height: 140), fill: SIMD4<Float>(0.96, 0.96, 0.96, 1.0), layer: .baseChrome)
        ctx.setScrollEdgePocket(
            barHeightPt: 90,
            pocketExtentPt: 130,
            leadingInsetPt: 100,
            trailingInsetPt: 0,
            intensity: 1.0,
            maskSigmaPt: 16.0,
            horizontalFeatherPt: 32.0,
            tintColor: SIMD4<Float>(0.02, 0.02, 0.04, 0.85),
            isLightModeOverride: false
        )
        let pocketScene = ctx.finishScene()
        let (pocketImg, _) = try compositor.encodeOffscreen(scene: pocketScene)
        let pxOutside = try XCTUnwrap(PixelOracle.samplePixel(in: pocketImg, x: 92, y: 20))
        let pxFeatherStart = try XCTUnwrap(PixelOracle.samplePixel(in: pocketImg, x: 106, y: 20))
        let pxFeatherMid = try XCTUnwrap(PixelOracle.samplePixel(in: pocketImg, x: 116, y: 20))
        let pxInside = try XCTUnwrap(PixelOracle.samplePixel(in: pocketImg, x: 160, y: 20))
        let luma: (SIMD4<Float>) -> Float = { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z }
        XCTAssertGreaterThan(luma(pxOutside), 0.90, "Pixels left of leadingInsetPt must stay un-darkened")
        XCTAssertGreaterThan(luma(pxFeatherStart), luma(pxFeatherMid) + 0.08, "Feather ramp must darken smoothly from inset edge toward midpoint")
        XCTAssertGreaterThan(luma(pxFeatherMid), luma(pxInside) + 0.08, "Feather midpoint must be brighter than full pocket interior")
        XCTAssertLessThan(luma(pxInside), 0.45, "Pocket interior must be darkened by scroll-edge pocket")

        // 6. GPU pixel readback: .menuOverlay sits between .overlay and .shellGlassChrome, AND
        //    ctx.withOrderedGroup composites overlapping Card B surface strictly ON TOP OF Card A glyphs!
        func makeSolidTexture(rgba: (UInt8, UInt8, UInt8, UInt8)) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 2, height: 2, mipmapped: false)
            desc.usage = [.shaderRead]
            let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
            var pixels: [UInt8] = [
                rgba.2, rgba.1, rgba.0, rgba.3, rgba.2, rgba.1, rgba.0, rgba.3,
                rgba.2, rgba.1, rgba.0, rgba.3, rgba.2, rgba.1, rgba.0, rgba.3
            ]
            tex.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: &pixels, bytesPerRow: 8)
            return tex
        }
        let blueCardTex = try makeSolidTexture(rgba: (20, 40, 210, 255))
        let orangeCardTex = try makeSolidTexture(rgba: (245, 115, 15, 255))

        ctx.beginFrame(viewportPt: CGSize(width: 280, height: 200), scale: 1.0, isLightMode: false)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(x: 0, y: 0, width: 280, height: 200), fill: SIMD4<Float>(0.05, 0.05, 0.06, 1.0), layer: .baseChrome)
        // Layer 5 (.overlay): bright red background that .menuOverlay must draw ABOVE
        ctx.addRect(CGRect(x: 20, y: 20, width: 240, height: 160), fill: SIMD4<Float>(0.95, 0.08, 0.08, 1.0), layer: .overlay)

        // Layer 6 (.menuOverlay) with two overlapping ordered groups:
        // Group 1 (Card A, dismissing): blue card + dense bright green glyphs right across the center
        ctx.withOrderedGroup(layer: .menuOverlay) {
            ctx.addCard(CGRect(x: 30, y: 30, width: 200, height: 130), radiusPt: 0, rgbaTexture: blueCardTex)
            ctx.drawText("MMMMMM", xPt: 42, yPt: 55, role: .heavy, sizePt: 44, color: SIMD4<Float>(0.0, 1.0, 0.0, 1.0))
        }
        // Group 2 (Card B, presenting on top): solid orange card overlapping Card A's green glyphs
        ctx.withOrderedGroup(layer: .menuOverlay) {
            ctx.addCard(CGRect(x: 30, y: 30, width: 200, height: 130), radiusPt: 0, rgbaTexture: orangeCardTex)
        }
        // Collapsed rigid body inside .menuOverlay must prune cleanly without corrupting ordered groups
        ctx.withTransform(pivotPt: CGPoint(x: 100, y: 100), scale: 0.0) {
            ctx.withOrderedGroup(layer: .menuOverlay) {
                ctx.addRect(CGRect(x: 30, y: 30, width: 200, height: 130), fill: SIMD4<Float>(1, 0, 1, 1))
            }
        }
        // Layer 7 (.shellGlassChrome): solid cyan badge that must draw ABOVE .menuOverlay
        ctx.addRect(CGRect(x: 185, y: 115, width: 40, height: 40), fill: SIMD4<Float>(0.0, 0.92, 0.98, 1.0), layer: .shellGlassChrome)

        let ogScene1 = ctx.finishScene()
        let ogScene2 = ctx.finishScene() // idempotency check
        XCTAssertEqual(ogScene1.layerOrderedGroups[RenderLayer.menuOverlay.rawValue].count, 2)
        XCTAssertEqual(ogScene2.layerOrderedGroups[RenderLayer.menuOverlay.rawValue].count, 2, "finishScene() must remain idempotent for ordered groups")
        XCTAssertTrue(ogScene1.layerOrderedGroups[RenderLayer.baseChrome.rawValue].isEmpty, "Layers without withOrderedGroup must stay on zero-overhead fast path")
        XCTAssertTrue(ogScene1.layerOrderedGroups[RenderLayer.overlay.rawValue].isEmpty)

        let (ogImg, _) = try compositor.encodeOffscreen(scene: ogScene1)
        // Sample across Card A's glyph area (x=55..155, y=65..95) — EVERY pixel must be Card B orange (zero green glyph bleed!)
        for sy in stride(from: 65, through: 95, by: 6) {
            for sx in stride(from: 55, through: 155, by: 10) {
                let p = try XCTUnwrap(PixelOracle.samplePixel(in: ogImg, x: sx, y: sy))
                XCTAssertGreaterThan(p.x, 0.85, "Card B orange must fully occlude Card A green glyphs at (\(sx),\(sy)), got \(p)")
                XCTAssertLessThan(p.y, 0.60, "Card A bright green glyph must NOT bleed over Card B card at (\(sx),\(sy)), got \(p)")
                XCTAssertLessThan(p.z, 0.15, "Card A blue must NOT bleed over Card B card at (\(sx),\(sy)), got \(p)")
            }
        }
        // Sample .shellGlassChrome cyan badge at (205, 135) -> must sit ABOVE .menuOverlay
        let shellPx = try XCTUnwrap(PixelOracle.samplePixel(in: ogImg, x: 205, y: 135))
        XCTAssertLessThan(shellPx.x, 0.15, ".shellGlassChrome cyan must render above .menuOverlay, got \(shellPx)")
        XCTAssertGreaterThan(shellPx.y, 0.80)
        XCTAssertGreaterThan(shellPx.z, 0.85)

        // Astra P0.1 + P0.2 regressions: first nested ordered group preserves outer boundary, and
        // unrelated cross-layer groups do NOT split another layer's open ordered group!
        ctx.beginFrame(viewportPt: CGSize(width: 200, height: 200), scale: 1.0, isLightMode: false)
        ctx.drawText("A", xPt: 20, yPt: 20, sizePt: 20, color: SIMD4(1, 0, 0, 1), layer: .menuOverlay) // ungrouped prefix
        ctx.withOrderedGroup(layer: .menuOverlay) {
            ctx.addRect(CGRect(x: 10, y: 10, width: 60, height: 60), fill: SIMD4(0, 1, 0, 1)) // outer slice
            ctx.withOrderedGroup(layer: .menuOverlay) {
                ctx.addRect(CGRect(x: 20, y: 20, width: 40, height: 40), fill: SIMD4(0, 0, 1, 1)) // inner slice
            }
        }
        let nestedScene = ctx.finishScene()
        let nestedSlices = nestedScene.layerOrderedGroups[RenderLayer.menuOverlay.rawValue]
        XCTAssertEqual(nestedSlices.count, 3, "Ungrouped prefix + outer + inner must produce 3 separate slices (never merge prefix with outer)")
        XCTAssertEqual(nestedSlices[0].uiRange.count, 0)
        XCTAssertEqual(nestedSlices[1].uiRange, 0..<1)
        XCTAssertEqual(nestedSlices[2].uiRange, 1..<2)

        ctx.beginFrame(viewportPt: CGSize(width: 200, height: 200), scale: 1.0, isLightMode: false)
        ctx.withOrderedGroup(layer: .menuOverlay) {
            ctx.drawText("T", xPt: 20, yPt: 20, sizePt: 20, color: SIMD4(1, 1, 1, 1))
            ctx.withOrderedGroup(layer: .overlay) {
                ctx.addRect(CGRect(x: 0, y: 0, width: 10, height: 10), fill: SIMD4(1, 0, 0, 1))
            }
            ctx.addRect(CGRect(x: 10, y: 10, width: 40, height: 40), fill: SIMD4(0, 0, 1, 1))
        }
        let crossLayerScene = ctx.finishScene()
        XCTAssertEqual(crossLayerScene.layerOrderedGroups[RenderLayer.menuOverlay.rawValue].count, 1, "Unrelated .overlay group must NOT split open .menuOverlay group")

        // Pre-existing P0 regression: passing a geometry-released RenderScene to encodeOffscreen throws cleanly instead of trapping OOB
        var released = ogScene1
        released.releaseGeometryStorage()
        XCTAssertThrowsError(try compositor.encodeOffscreen(scene: released))

        // Wave 17b: HeroTransition reverseInPlace / recatchForward, addCard skipMediaFade + clock-epoch guard + tint.w,
        // and ZeroKitBackdropBlurView live-resize lifecycle.

        // reverseInPlace & recatchForward on HeroTransition
        hero.reset()
        hero.present(id: "revCard", fromRect: srcA, toRect: dest)
        for _ in 0..<6 { _ = hero.step(dt: 1.0 / 120.0) }
        hero.reverseInPlace()
        XCTAssertEqual(hero.flight(for: "revCard")?.phase, .dismissing)
        XCTAssertTrue(hero.recatchForward(id: "revCard"))
        XCTAssertEqual(hero.flight(for: "revCard")?.phase, .presenting)
        XCTAssertFalse(hero.recatchForward(id: "missing_id"))

        // Clock-epoch guard: TexturePool CFAbsoluteTime loadedAt vs CACurrentMediaTime now must never get stuck at 0!
        let absLoadedAt = CFAbsoluteTimeGetCurrent() - 0.50 // loaded 0.5s ago -> already 100% faded in!
        let uptimeNow: CFTimeInterval = 12345.0             // CACurrentMediaTime-scale uptime (wrong epoch)
        let epochSafe = RenderContext.resolveMediaFade(loadedAt: absLoadedAt, now: uptimeNow, duration: 0.22)
        XCTAssertEqual(epochSafe.fade, 1.0, accuracy: 0.001, "Mixed CFAbsoluteTime/CACurrentMediaTime epochs must auto-align instead of clamping to 0")
        XCTAssertFalse(epochSafe.isAnimating)
        let midFade = RenderContext.resolveMediaFade(loadedAt: CFAbsoluteTimeGetCurrent() - 0.08, now: uptimeNow, duration: 0.22)
        XCTAssertGreaterThan(midFade.fade, 0.2)
        XCTAssertLessThan(midFade.fade, 0.99)
        XCTAssertTrue(midFade.isAnimating)
        let skipped = RenderContext.resolveMediaFade(loadedAt: CFAbsoluteTimeGetCurrent(), now: CFAbsoluteTimeGetCurrent(), duration: 0.22, skipMediaFade: true)
        XCTAssertEqual(skipped.fade, 1.0)
        XCTAssertFalse(skipped.isAnimating)

        // GPU pixel test: addCard honors tint.w on solid placeholder cards (translucent placeholder lets white backdrop show through)
        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 120), scale: 1.0, isLightMode: true)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(x: 0, y: 0, width: 120, height: 120), fill: SIMD4<Float>(1, 1, 1, 1), layer: .baseChrome)
        ctx.addCard(
            CGRect(x: 20, y: 20, width: 80, height: 80),
            radiusPt: 0,
            border: .zero,
            borderWidthPt: 0,
            tint: SIMD4<Float>(0, 0, 0, 0.25),
            shadowStrength: 0,
            layer: .cards
        )
        let (phImg, _) = try compositor.encodeOffscreen(scene: ctx.finishScene())
        let phPx = try XCTUnwrap(PixelOracle.samplePixel(in: phImg, x: 60, y: 60))
        XCTAssertGreaterThan(phPx.x, 0.65, "addCard must honor tint.w=0.25 over white background (~0.75 gray), got \(phPx)")
        XCTAssertLessThan(phPx.x, 0.85, "addCard tint.w=0.25 must still darken white background, got \(phPx)")

        // ZeroKitBackdropBlurView live-resize hooks stay clean & reset stretch state on end
        let blurView = ZeroKitBackdropBlurView(
            frame: NSRect(x: 0, y: 0, width: 320, height: 200),
            featherStartPt: 100,
            featherFullPt: 160
        )
        blurView.viewWillStartLiveResize()
        blurView.setFrameSize(NSSize(width: 480, height: 280))
        blurView.viewDidEndLiveResize()
        XCTAssertFalse(blurView.isUsingLiveResizeMaskStretch)
    }

    // MARK: - Wave 18 (v0.3.0): Universal AgentInspect, Read-Only Markdown, Grapheme Editing, NaN-Safe Blur & Self-Loop Bezier

    func testMarkdown100MBReadOnlyFilePreserved() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerokit_user_doc_\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let userContent = "# My Precious Document\n\nDo NOT overwrite this user file.\n"
        try userContent.write(to: tmp, atomically: true, encoding: .utf8)

        let lab = MobileMarkdown100MBLab()
        XCTAssertTrue(lab.loadSynchronously(targetBytes: 256 * 1024, url: tmp))
        let afterBytes = try String(contentsOf: tmp, encoding: .utf8)
        XCTAssertEqual(afterBytes, userContent, "Passing an existing user URL must NEVER overwrite it with synthetic Markdown")
        XCTAssertGreaterThanOrEqual(lab.blocks.count, 2)

        let returned = MobileMarkdown100MBLab.ensureCorpusFileOnDisk(targetBytes: 256 * 1024, url: tmp)
        XCTAssertEqual(returned, tmp)
        XCTAssertEqual(try String(contentsOf: tmp, encoding: .utf8), userContent)
    }

    func testLargeTextEditorGraphemeClusterBoundaries() throws {
        let editor = LargeTextEditorBlueprint(initialText: "")
        let sample = "A👨‍👩‍👧‍👦e\u{0301}B"
        editor.insertText(sample)
        XCTAssertEqual(editor.buffer.substring(utf16Range: 0..<editor.buffer.utf16Length), sample)
        XCTAssertEqual(editor.caretUTF16, sample.utf16.count)

        // Delete backward removes 1 whole grapheme cluster per press: "B", then "é", then "👨‍👩‍👧‍👦"
        editor.deleteBackward()
        XCTAssertEqual(editor.buffer.substring(utf16Range: 0..<editor.buffer.utf16Length), "A👨‍👩‍👧‍👦e\u{0301}")
        editor.deleteBackward()
        XCTAssertEqual(editor.buffer.substring(utf16Range: 0..<editor.buffer.utf16Length), "A👨‍👩‍👧‍👦")
        editor.deleteBackward()
        XCTAssertEqual(editor.buffer.substring(utf16Range: 0..<editor.buffer.utf16Length), "A")

        // Forward movement & deleteForward also respect grapheme clusters
        editor.insertText("👨‍👩‍👧‍👦e\u{0301}Z")
        editor.setSelection(utf16Range: 1..<1, anchor: 1) // right after "A"
        editor.moveCaretHorizontal(delta: 1)
        XCTAssertEqual(editor.caretUTF16, 1 + "👨‍👩‍👧‍👦".utf16.count)
        editor.deleteForward() // removes "é" as a single cluster
        XCTAssertEqual(editor.buffer.substring(utf16Range: 0..<editor.buffer.utf16Length), "A👨‍👩‍👧‍👦Z")

        // setSelection inside a combining mark sequence snaps to whole grapheme boundary (never splits e + combining acute)
        editor.insertText("e\u{0301}")
        let eEnd = editor.caretUTF16
        editor.setSelection(utf16Range: (eEnd - 1)..<(eEnd - 1)) // attempted mid-cluster offset between 'e' and '\u{0301}'
        XCTAssertEqual(editor.caretUTF16, eEnd - 2, "setSelection must snap mid-combining-mark caret to cluster start")
    }

    @MainActor
    func testWave18UniversalAgentInspectAndGPUCorrectness() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }

        // 1. Universal ZeroKitAgentInspect works for ANY ZeroKitPageController without ShowcaseApp
        let ctrl = MinimalWave18InspectController()
        let tmpPNG = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerokit_agent_inspect_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmpPNG) }
        let res = try ZeroKitAgentInspect.inspect(
            arguments: [
                "App", "--agent-inspect", "--size", "640x420",
                "--screenshot", tmpPNG.path,
                "--actions", #"[{"op":"click","id":"btn_ping"},{"op":"step","frames":2}]"#
            ],
            device: device,
            makeController: { ctrl }
        )
        XCTAssertTrue(res.allInvariantsPassed, "Universal AgentInspect invariants failed: \(res.report["invariants"] ?? "")")
        XCTAssertEqual(ctrl.clicks, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpPNG.path))
        let axProj = try XCTUnwrap(res.report["axProjection"] as? [String: Any])
        XCTAssertGreaterThan((axProj["totalNodeCount"] as? Int) ?? 0, 1, "Landmark AXContainer + child element must both serialize")

        // Out-of-range JSON coordinates (1e30) must fail cleanly without trapping
        let badCoordsRes = try ZeroKitAgentInspect.inspect(
            arguments: ["App", "--agent-inspect", "--actions", #"[{"op":"click","x":1e30,"y":0}]"#],
            device: device,
            makeController: { MinimalWave18InspectController() }
        )
        XCTAssertFalse(badCoordsRes.allInvariantsPassed)

        // 1b. Secure field redaction (including numeric values & failed-type omission),
        // unified target refusal codes (ambiguousElement / targetCovered), and compact --view projections
        let secCtrl = MinimalWave18InspectController()
        secCtrl.includeSecureField = true
        secCtrl.includeStaticLabel = true
        let secFull = try ZeroKitAgentInspect.inspect(
            arguments: [
                "App", "--agent-inspect", "--size", "640x420", "--view", "full",
                "--actions", #"[{"op":"click","id":"pin_field"},{"op":"type","text":"TopSecret99"}]"#
            ],
            device: device,
            makeController: { secCtrl }
        )
        XCTAssertTrue(secFull.allInvariantsPassed)
        XCTAssertEqual(secCtrl.secureEditor.text, "TopSecret99")
        let fullJSONText = String(decoding: secFull.jsonData, as: UTF8.self)
        XCTAssertFalse(fullJSONText.contains("TopSecret99"), "AgentInspect JSON must never leak plaintext for isSecure fields")
        let secLog = try XCTUnwrap(secFull.report["actionLog"] as? [[String: Any]])
        let pinChange = try XCTUnwrap((secLog[1]["changes"] as? [[String: Any]])?.first { ($0["id"] as? String) == "pin_field" })
        XCTAssertEqual(pinChange["value"] as? [String: String], ["from": "", "to": String(repeating: "•", count: 11)])
        XCTAssertEqual(pinChange["redacted"] as? Bool, true)
        XCTAssertFalse(fullJSONText.contains("4242"), "AgentInspect JSON must not emit numericValue for isSecure fields")
        XCTAssertFalse(secFull.finalSnapshot.scene.dumpSceneJSON().contains("TopSecret99"), "dumpSceneJSON must mask isSecure values")

        // Failed type (no active editor) must omit submitted text so refused clicks before typing never leak secrets
        let failedTypeRes = try ZeroKitAgentInspect.inspect(
            arguments: [
                "App", "--agent-inspect", "--size", "640x420",
                "--actions", #"[{"op":"type","text":"LeakedPin123"}]"#
            ],
            device: device,
            makeController: { MinimalWave18InspectController() }
        )
        XCTAssertFalse(failedTypeRes.allInvariantsPassed)
        XCTAssertFalse(String(decoding: failedTypeRes.jsonData, as: UTF8.self).contains("LeakedPin123"), "Failed type action must omit raw text")

        let secNav = try ZeroKitAgentInspect.inspect(
            arguments: ["App", "--agent-inspect", "--size", "640x420", "--view", "navigation"],
            device: device,
            makeController: {
                let c = MinimalWave18InspectController()
                c.includeSecureField = true
                c.includeStaticLabel = true
                c.secureEditor.insertText("HiddenPin")
                return c
            }
        )
        let secRead = try ZeroKitAgentInspect.inspect(
            arguments: ["App", "--agent-inspect", "--size", "640x420", "--view", "reading"],
            device: device,
            makeController: {
                let c = MinimalWave18InspectController()
                c.includeSecureField = true
                c.includeStaticLabel = true
                c.secureEditor.insertText("HiddenPin")
                return c
            }
        )
        XCTAssertNil(secNav.report["hitRegions"], "Compact navigation view must omit verbose hitRegions")
        XCTAssertLessThan(secNav.jsonData.count, secFull.jsonData.count, "Compact navigation JSON must be smaller than full JSON")
        let navRows = try XCTUnwrap(secNav.report["elements"] as? [String])
        let readRows = try XCTUnwrap(secRead.report["elements"] as? [String])
        XCTAssertFalse(navRows.contains(where: { $0.hasPrefix("lbl_status|") }), "Navigation view must exclude non-interactive text")
        XCTAssertTrue(readRows.contains(where: { $0.hasPrefix("lbl_status|") }), "Reading view must include non-interactive visible text")
        XCTAssertFalse(String(decoding: secRead.jsonData, as: UTF8.self).contains("HiddenPin"), "Compact reading view must redact secure values")
        XCTAssertFalse(String(decoding: secRead.jsonData, as: UTF8.self).contains("4242"), "Compact reading view must omit secure numericValue")

        // Duplicate target IDs & occluded targets refuse dispatch with typed refusal codes in both AgentInspect and TestHarness
        let ambCtrl = MinimalWave18InspectController()
        ambCtrl.includeDuplicates = true
        ambCtrl.includeOccludedTarget = true
        let ambInspect = try ZeroKitAgentInspect.inspect(
            arguments: [
                "App", "--agent-inspect", "--size", "640x420",
                "--actions", #"[{"op":"click","id":"dup_btn"},{"op":"click","id":"occluded_btn"},{"op":"hover","id":"occluded_btn"}]"#
            ],
            device: device,
            makeController: { ambCtrl }
        )
        XCTAssertFalse(ambInspect.allInvariantsPassed)
        XCTAssertEqual(ambCtrl.clicks, 0, "AgentInspect must refuse dispatch for ambiguous and occluded targets")
        XCTAssertEqual(ambCtrl.blockerClicks, 0, "AgentInspect must never click blocker_overlay when intended target is covered")
        let ambLog = try XCTUnwrap(ambInspect.report["actionLog"] as? [[String: Any]])
        XCTAssertEqual(ambLog[0]["errorCode"] as? String, RenderScene.AgentRefusalCode.ambiguousElement.rawValue)
        XCTAssertEqual(ambLog[1]["errorCode"] as? String, RenderScene.AgentRefusalCode.targetCovered.rawValue)
        XCTAssertEqual(ambLog[2]["errorCode"] as? String, RenderScene.AgentRefusalCode.targetCovered.rawValue)

        let ambHarness = try TestHarness(controller: ambCtrl, viewportPt: CGSize(width: 640, height: 420))
        _ = try ambHarness.renderFrame()
        let dupClick = try ambHarness.click(id: "dup_btn")
        XCTAssertFalse(dupClick.dispatched)
        XCTAssertEqual(dupClick.diagnostic.refusalCode, RenderScene.AgentRefusalCode.ambiguousElement)
        let occClick = try ambHarness.click(id: "occluded_btn")
        XCTAssertFalse(occClick.dispatched)
        XCTAssertEqual(occClick.diagnostic.refusalCode, RenderScene.AgentRefusalCode.targetCovered)
        XCTAssertEqual(ambCtrl.clicks, 0, "TestHarness must refuse dispatch when target is ambiguous or occluded")
        XCTAssertEqual(ambCtrl.blockerClicks, 0, "TestHarness must not dispatch to blocker_overlay")
        let ambInvariants = try XCTUnwrap((ambInspect.report["invariants"] as? [String: Any])?["checks"] as? [[String: Any]])
        let allActCheck = try XCTUnwrap(ambInvariants.first(where: { ($0["name"] as? String) == "all_actions_succeeded" }))
        XCTAssertEqual(allActCheck["passed"] as? Bool, false, "Refused clicks must mark all_actions_succeeded as false")

        // Exact Sutherland-Hodgman rotated/clipped geometry check (45-deg rotated square around (100,100))
        let rotCornerIn = HitRegion(
            id: "rot_in",
            rectPt: CGRect(x: 50, y: 50, width: 100, height: 100),
            clipRectPt: CGRect(x: 30, y: 30, width: 40, height: 40),
            bodyPivotPt: CGPoint(x: 100, y: 100),
            bodyAngleRad: .pi / 4
        )
        let rotCornerPt = RenderScene.visibleClickPoint(for: rotCornerIn, in: CGSize(width: 300, height: 300))
        XCTAssertNotNil(rotCornerPt, "Rotated region with corner overlap inside [30,70]^2 must produce an exact interior click point")
        if let p = rotCornerPt {
            XCTAssertTrue(rotCornerIn.containsScreenPoint(p))
            XCTAssertTrue(CGRect(x: 30, y: 30, width: 40, height: 40).contains(p))
        }
        let rotCornerMiss = HitRegion(
            id: "rot_miss",
            rectPt: CGRect(x: 50, y: 50, width: 100, height: 100),
            clipRectPt: CGRect(x: 30, y: 30, width: 30, height: 30),
            bodyPivotPt: CGPoint(x: 100, y: 100),
            bodyAngleRad: .pi / 4
        )
        XCTAssertNil(RenderScene.visibleClickPoint(for: rotCornerMiss, in: CGSize(width: 300, height: 300)), "Disjoint [30,60]^2 clip on 45-deg rotated square must return nil")

        // 2. ShaderLibraryOverride validation throws typed error on missing entrypoint (never fatalError)
        let badOverride = ShaderLibraryOverride(
            source: ZeroKitShaderSource.source,
            cardVertexFunction: "nonexistentCardVertexFn",
            cardFragmentFunction: "cardSurfaceFragment"
        )
        XCTAssertThrowsError(try CompositorSharedResources.makeIsolated(for: device, shaderOverride: badOverride))

        // 3. Self-looping Cubic Bezier SDF (Astra counterexample): (0,0),(2000,2000),(0,2000),(600,100)
        // True curve passes within ~0.10px of (496.5, 566.5) on the second branch!
        let comp = try Compositor(device: device)
        let ctx = RenderContext(atlas: comp.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 700, height: 700), scale: 1.0, isLightMode: false, time: 0)
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        ctx.skipDefaultBackdrop = true
        ctx.addCubicBezier(
            from: CGPoint(x: 0, y: 0),
            control1: CGPoint(x: 2000, y: 2000),
            control2: CGPoint(x: 0, y: 2000),
            to: CGPoint(x: 600, y: 100),
            widthPt: 4.0,
            color: SIMD4<Float>(0, 1, 0, 1),
            layer: .baseChrome
        )
        let bezScene = ctx.finishScene()
        let (bezRGBA, bezW, bezH, _) = try comp.encodeOffscreenHalfFloat(scene: bezScene)
        let pxIdx = (566 * bezW + 496) * 4
        XCTAssertGreaterThan(bezW, 500)
        XCTAssertGreaterThan(bezH, 600)
        XCTAssertGreaterThan(bezRGBA[pxIdx + 1], 0.5, "Self-loop cubic Bezier must resolve the closest branch at (496,566), got G=\(bezRGBA[pxIdx + 1])")

        // 3b. Astra's second Cubic Bezier counterexample: (0,0),(500,500),(1700,1200),(0,200) at (873.5, 700.5)
        ctx.beginFrame(viewportPt: CGSize(width: 1000, height: 800), scale: 1.0, isLightMode: false, time: 0)
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        ctx.skipDefaultBackdrop = true
        ctx.addCubicBezier(
            from: CGPoint(x: 0, y: 0),
            control1: CGPoint(x: 500, y: 500),
            control2: CGPoint(x: 1700, y: 1200),
            to: CGPoint(x: 0, y: 200),
            widthPt: 4.0,
            color: SIMD4<Float>(0, 1, 0, 1),
            layer: .baseChrome
        )
        let (bez2RGBA, bez2W, _, _) = try comp.encodeOffscreenHalfFloat(scene: ctx.finishScene())
        let px2Idx = (700 * bez2W + 873) * 4
        XCTAssertGreaterThan(bez2RGBA[px2Idx + 1], 0.5, "Astra hairpin Bezier must resolve closest branch at (873,700), got G=\(bez2RGBA[px2Idx + 1])")

        // 4. NaN-injected .rgba16Float scene texture through Liquid Glass blur pyramid produces strictly finite output
        let nanTexDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 64, height: 64, mipmapped: false)
        nanTexDesc.usage = [.shaderRead]
        nanTexDesc.storageMode = .shared
        let nanTex = try XCTUnwrap(device.makeTexture(descriptor: nanTexDesc))
        #if arch(arm64)
        var rawF16 = [Float16](repeating: Float16(0.5), count: 64 * 64 * 4)
        for y in 24..<40 {
            for x in 24..<40 {
                let idx = (y * 64 + x) * 4
                rawF16[idx] = .nan
                rawF16[idx + 1] = .infinity
                rawF16[idx + 2] = -.infinity
                rawF16[idx + 3] = 1.0
            }
        }
        rawF16.withUnsafeBytes { ptr in
            nanTex.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: 64 * 4 * MemoryLayout<Float16>.stride)
        }
        #endif
        comp.enableEDR = true
        ctx.beginFrame(viewportPt: CGSize(width: 128, height: 128), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.addCard(CGRect(x: 0, y: 0, width: 128, height: 128), radiusPt: 0, rgbaTexture: nanTex, layer: .cards)
        ctx.addLiquidGlass(CGRect(x: 16, y: 16, width: 96, height: 96), radiusPt: 16, layer: .glassChrome)
        let nanScene = ctx.finishScene()
        let (glassRGBA, _, _, _) = try comp.encodeOffscreenHalfFloat(scene: nanScene)
        var nonFiniteCount = 0
        for v in glassRGBA where !v.isFinite {
            nonFiniteCount += 1
        }
        XCTAssertEqual(nonFiniteCount, 0, "Liquid Glass blur pyramid must sanitize NaN/Inf texels without poisoning output")

        // 5. Atlas generation mismatch guard on encodeOffscreen
        ctx.beginFrame(viewportPt: CGSize(width: 128, height: 128), scale: 1.0, isLightMode: false, time: 0)
        ctx.drawText("Atlas Guard", xPt: 8, yPt: 8, role: .regular, sizePt: 13, color: SIMD4(1, 1, 1, 1))
        let staleScene = ctx.finishScene()
        comp.atlas.invalidateAllGlyphs()
        XCTAssertThrowsError(try comp.encodeOffscreen(scene: staleScene))
    }

    // MARK: - Wave 19 (v0.4.0): Modular Shaders, Specialized Solid PSO, Custom Fonts, Rich Text & O(log P) Piece Index

    func testWave19IndexedPieceBufferCorrectnessCPU() throws {
        var ref = "Line 0\nLine 1\nLine 2\nLine 3\n"
        let buf = TextBuffer(ref)
        var rng: UInt64 = 0x5EED_0400_C0DE
        func nextRand(_ bound: Int) -> Int {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Int((rng >> 33) % UInt64(max(1, bound)))
        }
        for step in 0..<250 {
            let op = nextRand(5)
            if op <= 1 {
                let off = nextRand(buf.utf16Length + 1)
                let ins = (step % 3 == 0) ? "abc\n" : "xy"
                buf.insert(ins, atUTF16: off)
                let idx = ref.utf16.index(ref.utf16.startIndex, offsetBy: off)
                ref.insert(contentsOf: ins, at: idx)
            } else if op == 2 && buf.utf16Length > 2 {
                let lo = nextRand(buf.utf16Length - 1)
                let len = min(buf.utf16Length - lo, 1 + nextRand(4))
                buf.delete(utf16Range: lo..<(lo + len))
                let s = ref.utf16.index(ref.utf16.startIndex, offsetBy: lo)
                let e = ref.utf16.index(s, offsetBy: len)
                ref.removeSubrange(s..<e)
            } else if op == 3 && buf.utf16Length > 2 {
                let lo = nextRand(buf.utf16Length - 1)
                let len = min(buf.utf16Length - lo, 1 + nextRand(3))
                buf.replace(utf16Range: lo..<(lo + len), with: "R\n")
                let s = ref.utf16.index(ref.utf16.startIndex, offsetBy: lo)
                let e = ref.utf16.index(s, offsetBy: len)
                ref.replaceSubrange(s..<e, with: "R\n")
            } else {
                // Verify O(log P) lineStartOffset & lineAndColumn agree with reference string
                XCTAssertEqual(buf.fullString(), ref)
                let lines = ref.split(separator: "\n", omittingEmptySubsequences: false)
                XCTAssertEqual(buf.lineCount, lines.count)
                var expectedStart = 0
                for (li, line) in lines.enumerated() {
                    XCTAssertEqual(buf.lineStartOffset(forLine: li), expectedStart)
                    let lc = buf.lineAndColumn(forUTF16Offset: expectedStart)
                    XCTAssertEqual(lc.line, li)
                    XCTAssertEqual(lc.column, 0)
                    expectedStart += line.utf16.count + 1
                }
            }
        }
        XCTAssertEqual(buf.fullString(), ref)
        XCTAssertTrue(buf.undo())
        XCTAssertTrue(buf.redo())
        XCTAssertEqual(buf.fullString(), ref)

        // Surrogate-pair empty-range safety & CRLF single-grapheme handling
        let uniBuf = TextBuffer("A😀B")
        uniBuf.delete(utf16Range: 2..<2)
        XCTAssertEqual(uniBuf.fullString(), "A😀B", "Empty range inside surrogate pair must not delete emoji")
        uniBuf.replace(utf16Range: 2..<2, with: "X")
        XCTAssertEqual(uniBuf.fullString(), "AX😀B", "Empty replacement inside surrogate pair must insert at scalar boundary without deleting emoji")
        let crlfBuf = TextBuffer("hello\r\nworld")
        XCTAssertEqual(crlfBuf.lineText(forLine: 0), "hello", "lineText must strip trailing CR in CRLF files")
        XCTAssertEqual(crlfBuf.previousGraphemeBoundary(beforeUTF16: 7), 5, "Backward grapheme step after CRLF must step over both CR and LF")
    }

    @MainActor
    func testWave19ModularShadersSolidPSOPrecompiledCustomFontsAndRichText() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }

        // 1. Modular shader single-source-of-truth & Showcase inherits Core shared fragments verbatim
        XCTAssertTrue(ZeroKitShaderSource.source.contains("fragment float4 uiSolidFragment("))
        XCTAssertTrue(ShowcaseShaderSource.source.hasPrefix(ZeroKitShaderSource.sharedHeaderAndMath))
        XCTAssertTrue(ShowcaseShaderSource.source.contains(ZeroKitShaderSource.sharedCorePasses))
        XCTAssertTrue(ShowcaseShaderSource.source.contains(ZeroKitShaderSource.uiSolidFragmentSource))
        XCTAssertEqual(CompositorSharedResources.fnv64(ZeroKitShaderSource.source), ZeroKitCompiledShaders.sourceHash, "ZeroKitCore precompiled .metallib must match live shader source")
        XCTAssertEqual(ZeroKitUIShaderSource.sourceHash, ZeroKitUICompiledShaders.sourceHash, "ZeroKitUI precompiled .metallib must match live shader source")
        XCTAssertEqual(ShowcaseShaderSource.sourceHash, ShowcaseCompiledShaders.sourceHash, "ZeroKitShowcase precompiled .metallib must match live shader source")

        // 2. Specialized uiSolidPipeline renders Mode 0 solid + gradient + border quads with exact parity
        MacFontResolver.installIfNeeded()
        let comp = try Compositor(device: device, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        comp.atlas.installStyledSymbolRasterizerIfAbsent(MacSymbolRasterizer.styledRasterizer)
        XCTAssertNotNil(comp.resources.uiSolidPipeline)
        let ctx = RenderContext(atlas: comp.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 160), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(x: 0, y: 0, width: 240, height: 160), radiusPt: 0, fill: SIMD4(0.1, 0.1, 0.15, 1), layer: .baseChrome)
        ctx.addRect(CGRect(x: 20, y: 20, width: 100, height: 60), radiusPt: 12, fill: SIMD4(0.2, 0.6, 0.9, 1), border: SIMD4(1, 1, 1, 0.8), borderWidthPt: 1.5, layer: .baseChrome)
        ctx.addRect(CGRect(x: 130, y: 20, width: 80, height: 1), radiusPt: 0, fill: SIMD4(0.9, 0.2, 0.2, 1), layer: .baseChrome)
        let solidScene = ctx.finishScene()
        XCTAssertFalse(solidScene.disableFastUIPaths)
        let (solidImg, solidMetrics) = try comp.encodeOffscreen(scene: solidScene)
        XCTAssertGreaterThan(solidMetrics.drawCalls, 0)
        let centerPx = try XCTUnwrap(PixelOracle.samplePixel(in: solidImg, x: 140, y: 100))
        XCTAssertGreaterThan(centerPx.z, 0.7, "Specialized uiSolidFragment must render accurate solid blue fill, got \(centerPx)")

        // Verify exact framebuffer parity between specialized uiSolidFragment and general uiSurfaceFragment
        var generalScene = solidScene
        generalScene.disableFastUIPaths = true
        let (generalImg, _) = try comp.encodeOffscreen(scene: generalScene)
        let parity = PixelOracle.diffImages(
            reference: solidImg,
            actual: generalImg,
            channelTolerance: 1,
            maxMAE: 0.001,
            maxMismatchFraction: 0.0
        )
        XCTAssertTrue(parity.passed, "Specialized uiSolidFragment must match general Mode 0 pixel-for-pixel: \(parity.summary)")

        // 3. Precompiled MTLLibrary binding (pulling precompiled _zkEffectQuadVertex) & strict binary archive miss
        let preLibSrc = """
        #include <metal_stdlib>
        using namespace metal;
        struct ZeroKitEffectVertexOut { float4 position [[position]]; float2 uv; float2 pixelPos; };
        fragment float4 precompiledTint(ZeroKitEffectVertexOut in [[stage_in]]) {
            return float4(0.25, 0.75, 0.5, 1.0);
        }
        kernel void precompiledDouble(device float* buf [[buffer(0)]], uint gid [[thread_position_in_grid]]) {
            buf[gid] = buf[gid] * 2.0;
        }
        """
        let preLib = try device.makeLibrary(source: preLibSrc, options: nil)
        let effect = try ShaderEffect(device: device, library: preLib, fragmentFunction: "precompiledTint", blendMode: .opaque)
        let fxPixels = try effect.encodeOffscreenFloat32(commandQueue: comp.commandQueue, width: 8, height: 8, uniforms: SIMD4<Float>.zero)
        XCTAssertEqual(fxPixels[0].x, 0.25, accuracy: 0.01)
        XCTAssertEqual(fxPixels[0].y, 0.75, accuracy: 0.01)
        XCTAssertEqual(fxPixels[0].z, 0.50, accuracy: 0.01)

        let emptyArchive = try device.makeBinaryArchive(descriptor: MTLBinaryArchiveDescriptor())
        XCTAssertThrowsError(
            try ComputeKernel(device: device, library: preLib, kernelFunction: "precompiledDouble", binaryArchive: emptyArchive, strictBinaryArchive: true),
            "strictBinaryArchive: true must throw on binary archive miss"
        )

        let kernel = try ComputeKernel(device: device, library: preLib, kernelFunction: "precompiledDouble")
        let storage = try StorageBuffer<Float>(device: device, elements: [1.5, 3.0, 4.5, 6.0])
        try kernel.runSync1D(commandQueue: comp.commandQueue, count: 4, buffers: [storage.buffer])
        XCTAssertEqual(storage.snapshot(), [3.0, 6.0, 9.0, 12.0])

        // 4. Real system font designs via MacFontResolver (SF Mono, New York, SF Pro Rounded), tabular digits, RTL attributed text, & palette SF Symbols
        let monoFont = comp.atlas.font(descriptor: .system(design: .monospaced), sizePt: 14)
        let monoPS = CTFontCopyPostScriptName(monoFont) as String
        XCTAssertTrue(CTFontGetSymbolicTraits(monoFont).contains(.traitMonoSpace))
        XCTAssertTrue(monoPS.localizedCaseInsensitiveContains("Mono"), "Expected real SF Mono face, got \(monoPS)")
        let serifFont = comp.atlas.font(descriptor: .system(design: .serif), sizePt: 14)
        let serifPS = CTFontCopyPostScriptName(serifFont) as String
        XCTAssertTrue(serifPS.localizedCaseInsensitiveContains("NewYork") || serifPS.localizedCaseInsensitiveContains("Serif"), "Expected real New York serif face, got \(serifPS)")
        let roundedFont = comp.atlas.font(descriptor: .system(weight: 0.4, design: .rounded), sizePt: 14)
        let roundedPS = CTFontCopyPostScriptName(roundedFont) as String
        XCTAssertTrue(roundedPS.localizedCaseInsensitiveContains("Rounded"), "Expected real SF Pro Rounded face, got \(roundedPS)")

        let tabDesc = FontDescriptor.system(weight: 0.0, design: .default, tabularDigits: true)
        let w1111 = comp.atlas.measureWidth(text: "1111", descriptor: tabDesc, sizePt: 16)
        let w8888 = comp.atlas.measureWidth(text: "8888", descriptor: tabDesc, sizePt: 16)
        XCTAssertEqual(w1111, w8888, accuracy: 0.5, "Tabular digits must align 1111 and 8888 to equal width")

        // RTL attributed layout must honor CTFrameGetLineOrigins (right-aligned inside 280pt box)
        let rtlRich = AttributedText([
            TextSpan("שלום", font: .system(weight: 0.0), sizePt: 14, color: SIMD4(1, 1, 1, 1), linkID: "rtl_link")
        ])
        let rtlLayout = comp.atlas.layoutAttributedText(rtlRich, maxWidthPt: 280, scale: 2.0, isRTL: true)
        XCTAssertEqual(rtlLayout.links.count, 1)
        XCTAssertGreaterThan(rtlLayout.links[0].rectPt.minX, 150, "RTL attributed paragraph must apply CoreText line origin X, got \(rtlLayout.links[0].rectPt)")

        let rich = AttributedText([
            TextSpan("Hello ", font: .system(weight: 0.0), sizePt: 14, color: SIMD4(1, 1, 1, 1)),
            TextSpan("Metal", font: .system(weight: 0.4, design: .rounded), sizePt: 14, color: SIMD4(0.3, 0.7, 1, 1), underline: true, linkID: "link_metal"),
            TextSpan(" `code`", font: .system(design: .monospaced), sizePt: 13, color: SIMD4(0.9, 0.9, 0.6, 1), backgroundColor: SIMD4(1, 1, 1, 0.14))
        ])
        ctx.beginFrame(viewportPt: CGSize(width: 320, height: 140), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.addRect(CGRect(x: 0, y: 0, width: 320, height: 140), fill: SIMD4(0.05, 0.06, 0.08, 1), layer: .baseChrome)
        let richLayout = ctx.drawAttributedText(rich, xPt: 16, yPt: 16, maxWidthPt: 280, layer: .baseChrome, registerLinkHitRegions: true)
        _ = ctx.drawAttributedText(rich, xPt: 16, yPt: 44, maxWidthPt: 280, layer: .baseChrome, registerLinkHitRegions: true)
        XCTAssertEqual(richLayout.links.count, 1)
        let linkRect = richLayout.links[0].rectPt
        XCTAssertEqual(richLayout.hitTestLink(at: CGPoint(x: linkRect.midX, y: linkRect.midY)), "link_metal")
        XCTAssertNil(richLayout.hitTestLink(at: CGPoint(x: 0, y: 0)))

        let drewPaletteSym = ctx.drawSymbol(
            "star.fill",
            centerXPt: 40,
            centerYPt: 90,
            pointSize: 22,
            color: SIMD4(1, 1, 1, 1),
            layer: .baseChrome,
            renderingMode: .palette([SIMD4(1, 0.8, 0.1, 1), SIMD4(0.9, 0.3, 0.2, 1)])
        )
        XCTAssertTrue(drewPaletteSym)
        let symEntry = try XCTUnwrap(comp.atlas.symbolEntry(name: "star.fill", pointSize: 22, role: .medium, scale: 2.0, renderingMode: .palette([SIMD4(1, 0.8, 0.1, 1), SIMD4(0.9, 0.3, 0.2, 1)])))
        XCTAssertFalse(symEntry.isR8, "Palette/multicolor SF Symbols must rasterize onto RGBA color atlas pages")
        let richScene = ctx.finishScene()
        let linkHits = richScene.hitRegions.filter { $0.role == .link }
        XCTAssertEqual(linkHits.count, 2)
        XCTAssertNotEqual(linkHits[0].id, linkHits[1].id, "Links across multiple paragraphs must have distinct HitRegion IDs")
        XCTAssertEqual(linkHits[0].label, "Metal", "Link accessibility label must use visible text, not internal linkID")
        let (richImg, _) = try comp.encodeOffscreen(scene: richScene)
        XCTAssertTrue(ZeroKitAgentInspect.verifyNonBlankFramebuffer(richImg).passed)
    }

    @MainActor
    func testWave20UnifiedShadcnComponentsAndCrossPlatformSceneController() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available")
        }

        final class DemoUnifiedController: ZeroKitSceneController {
            let state = ControlStateStore()
            var toggled = false
            var slider = SliderBehavior(id: "w20_sl", value: 0.45, range: 0...1, step: 0.1)
            var segIndex = 0
            var disclosure = DisclosureBehavior(id: "w20_disc", isExpanded: false)
            var expanded: Bool {
                get { disclosure.isExpanded }
                set { disclosure.isExpanded = newValue }
            }
            var editor = TextEditorState(text: "Metal")
            var clicks = 0
            var lastReduceMotion = false

            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                let s1 = state.step(dt: dt)
                let s2 = disclosure.step(dt: dt, reduceMotion: lastReduceMotion)
                return s1 || s2
            }

            func buildScene(ctx: RenderContext, input: ZeroKitFrameInput) {
                lastReduceMotion = ctx.reduceMotion
                ctx.drawsDefaultFocusRing = true
                ctx.addRect(CGRect(origin: .zero, size: input.viewportPt), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                let root = LayoutBox(id: "root", axis: .vertical, gap: 12, padding: .all(20), children: [
                    LayoutBox(id: "card", axis: .vertical, gap: 10, padding: .all(14), align: .stretch, width: 360, children: [
                        LayoutBox(id: "btn", height: 34),
                        LayoutBox(id: "sw", height: 32),
                        LayoutBox(id: "sl", height: 40),
                        LayoutBox(id: "seg", height: 30),
                        LayoutBox(id: "pop", height: 30),
                        LayoutBox(id: "tf", height: 32)
                    ])
                ])
                let scope = LayoutScope(ctx: ctx, root: root, in: CGRect(origin: .zero, size: input.viewportPt))
                ctx.addRect(scope.rect("card"), radiusPt: ctx.themeRadius(14), fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.75, layer: .baseChrome)
                ButtonAtom.draw(into: ctx, id: "w20_btn", title: "Deploy", symbol: "bolt.fill", variant: .primary, rectPt: scope.rect("btn"), isHovered: input.hoveredID == "w20_btn", layer: .baseChrome)
                let swP = state.resolveSwitchProgress(id: "w20_sw", isOn: toggled, reduceMotion: ctx.reduceMotion)
                ToggleAtom.drawSwitch(into: ctx, behavior: ToggleBehavior(id: "w20_sw", state: toggled ? .on : .off), label: "EDR Headroom", rectPt: scope.rect("sw"), springProgress: swP, layer: .baseChrome)
                SliderAtom.draw(into: ctx, behavior: slider, label: "Blur Radius", rectPt: scope.rect("sl"), layer: .baseChrome)
                let segBeh = ChoiceGroupBehavior(groupID: "w20_seg", items: [ChoiceGroupBehavior.Item(id: "0", label: "Auto"), ChoiceGroupBehavior.Item(id: "1", label: "Dark"), ChoiceGroupBehavior.Item(id: "2", label: "Light")], selectedID: "\(segIndex)")
                let segP = state.spring(id: "w20_seg", target: Float(segIndex), reduceMotion: ctx.reduceMotion)
                ChoiceGroupAtom.draw(into: ctx, behavior: segBeh, rectPt: scope.rect("seg"), springIndex: segP, hoveredID: input.hoveredID, layer: .baseChrome)
                MacOSControls.drawPopUpButton(into: ctx, id: "w20_pop", rectPt: scope.rect("pop"), selectedTitle: "Apple Silicon", layer: .baseChrome)
                TextInputAtom.draw(into: ctx, id: "w20_tf", editor: editor, placeholder: "Name", rectPt: scope.rect("tf"), isFocused: input.focusedID == "w20_tf", layer: .baseChrome)
                _ = DisclosureAtom.draw(
                    into: ctx,
                    behavior: disclosure,
                    title: "Advanced",
                    originPt: CGPoint(x: 400, y: 20),
                    widthPt: 260,
                    expandedBodyHeightPt: 60,
                    layer: .baseChrome
                ) { bodyRect in
                    ctx.drawText("120 Hz Metal", xPt: Float(bodyRect.minX), yPt: Float(bodyRect.minY + 8), role: .regular, sizePt: 12, color: ctx.palette.textSecondary, layer: .baseChrome)
                }
            }

            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                switch id {
                case "w20_btn": clicks += 1
                case "w20_sw": toggled.toggle()
                case "w20_seg_1": segIndex = 1
                case "w20_disc": disclosure.toggle()
                default: break
                }
            }

            func handleAccessibilityIncrement(id: String) {
                if id == "w20_sl" { _ = slider.stepBy(1) }
            }
        }

        let unified = DemoUnifiedController()
        let adapter = ZeroKitMacSceneControllerAdapter(unified)
        let harness = try TestHarness(controller: adapter, viewportPt: CGSize(width: 720, height: 420))
        let (img, scene, _) = try harness.renderFrame()
        let report = try harness.auditInvariants()
        XCTAssertTrue(report.passed, "Components scene must pass all invariants: \(report.violations)")
        XCTAssertTrue(ZeroKitAgentInspect.verifyNonBlankFramebuffer(img).passed)
        XCTAssertNotNil(scene.hitRegions.first { $0.id == "w20_btn" && $0.role == .button })
        XCTAssertNotNil(scene.hitRegions.first { $0.id == "w20_sw" && $0.role == .toggle })
        XCTAssertNotNil(scene.hitRegions.first { $0.id == "w20_sl" && $0.role == .slider })
        XCTAssertNotNil(scene.hitRegions.first { $0.id == "w20_seg_1" && $0.role == .radioButton })
        XCTAssertNotNil(scene.hitRegions.first { $0.id == "w20_pop" && $0.role == .popUpButton })
        XCTAssertNotNil(scene.hitRegions.first { $0.id == "w20_tf" && $0.role == .textField })
        XCTAssertNotNil(scene.hitRegions.first { $0.id == "w20_disc" && $0.role == .disclosure })

        XCTAssertTrue(try harness.click(id: "w20_btn").dispatched)
        XCTAssertEqual(unified.clicks, 1)
        XCTAssertTrue(try harness.click(id: "w20_sw").dispatched)
        XCTAssertTrue(unified.toggled)
        XCTAssertTrue(try harness.click(id: "w20_disc").dispatched)
        XCTAssertTrue(unified.expanded)

        // Rebuild scene so springs receive their updated targets, then step until settled (0 Hz idle guarantee)
        _ = try harness.renderFrame()
        var steppedFrames = 0
        var stillMoving = true
        for _ in 0..<240 {
            steppedFrames += 1
            stillMoving = unified.step(dt: 1.0 / 120.0, viewportPt: CGSize(width: 720, height: 420), now: 0)
            if !stillMoving { break }
        }
        if harness.canvasView.reduceMotion {
            XCTAssertEqual(steppedFrames, 1, "When OS Reduce Motion is enabled, switch & disclosure must snap immediately in 1 step")
        } else {
            XCTAssertGreaterThan(steppedFrames, 5, "Toggling switch & disclosure must animate over multiple frames before settling")
        }
        XCTAssertFalse(stillMoving, "ControlStateStore springs must settle cleanly to 0 Hz idle")

        // Deterministic Reduce-Motion=false spring verification independent of host OS accessibility settings
        let detStore = ControlStateStore()
        _ = detStore.spring(id: "det_sw", target: 0, reduceMotion: false)
        _ = detStore.spring(id: "det_sw", target: 1, reduceMotion: false)
        var detFrames = 0
        var detMoving = true
        for _ in 0..<240 {
            detFrames += 1
            detMoving = detStore.step(dt: 1.0 / 120.0)
            if !detMoving { break }
        }
        XCTAssertGreaterThan(detFrames, 5, "ControlStateStore must animate over multiple frames when reduceMotion=false")
        XCTAssertFalse(detMoving, "ControlStateStore must settle cleanly to 0 Hz idle")
    }

    func testWave21FrameTimingRingExactMissedVSyncAccounting() {
        let ring = FrameTimingRing(capacity: 64)
        let vsync120 = 1000.0 / 120.0 // 8.3333 ms

        // 1. Steady 120 Hz cadence -> 0 missed VSync deadlines
        var t: CFTimeInterval = 10.0
        for _ in 0..<10 {
            let slot = ring.reserveSubmissionSlot()
            ring.finishSubmission(slot: slot, cpuMs: 0.4, drawableWaitMs: 0.1)
            ring.recordGpuExecution(slot: slot, gpuMs: 1.2)
            ring.recordPresented(time: t, expectedVsyncMs: vsync120)
            t += vsync120 / 1000.0
        }
        var sum = ring.summary()
        XCTAssertEqual(sum.droppedFrames, 0, "Steady 120 Hz presentation must report 0 missed VSyncs")
        XCTAssertEqual(sum.avgGpuMs, 1.2, accuracy: 0.01)
        XCTAssertEqual(sum.p95GpuMs, 1.2, accuracy: 0.01)

        // 2. Single 1-frame hitch (16.67 ms at 120 Hz) -> 1 missed VSync; 100 ms stall -> 11 missed VSyncs (NEVER 1!)
        let ring2 = FrameTimingRing(capacity: 64)
        let s0 = ring2.reserveSubmissionSlot()
        ring2.recordGpuExecution(slot: s0, gpuMs: 1.0)
        ring2.recordPresented(time: 100.000, expectedVsyncMs: vsync120)

        // +16.667 ms (2 VSync intervals) => 1 missed VSync
        let s1 = ring2.reserveSubmissionSlot()
        ring2.recordGpuExecution(slot: s1, gpuMs: 2.0)
        ring2.recordPresented(time: 100.000 + (2.0 * vsync120 / 1000.0), expectedVsyncMs: vsync120)
        XCTAssertEqual(ring2.summary().droppedFrames, 1, "A 2x VSync interval must count 1 missed frame")

        // +100.0 ms stall at 120 Hz => floor((100 - 4.1667) / 8.3333) = 11 missed VSyncs (NEVER 1!)
        let s2 = ring2.reserveSubmissionSlot()
        ring2.recordGpuExecution(slot: s2, gpuMs: 5.0)
        ring2.recordPresented(time: 100.000 + (2.0 * vsync120 / 1000.0) + 0.100, expectedVsyncMs: vsync120)
        XCTAssertEqual(ring2.summary().droppedFrames, 1 + 11, "A 100 ms stall at 120 Hz must count 11 missed VSyncs, not 1")

        // 3. Idle pause with resetPresentedBaseline() must NOT count as dropped frames
        ring2.resetPresentedBaseline()
        let s3 = ring2.reserveSubmissionSlot()
        ring2.recordGpuExecution(slot: s3, gpuMs: 0.9)
        ring2.recordPresented(time: 102.500, expectedVsyncMs: vsync120)
        XCTAssertEqual(ring2.summary().droppedFrames, 12, "Resuming after 0 Hz idle reset must not add false drops")

        // 4. 60 Hz display: 50.0 ms stall = floor((50 / 16.667) - 0.5) = 2 missed VSyncs
        let ring60 = FrameTimingRing(capacity: 32)
        let vsync60 = 1000.0 / 60.0
        _ = ring60.reserveSubmissionSlot()
        ring60.recordPresented(time: 50.000, expectedVsyncMs: vsync60)
        _ = ring60.reserveSubmissionSlot()
        ring60.recordPresented(time: 50.050, expectedVsyncMs: vsync60)
        sum = ring60.summary()
        XCTAssertEqual(sum.droppedFrames, 2, "A 50 ms stall at 60 Hz must count 2 missed VSyncs")

        // 5. Wave 4 Astra regressions: exact 1.5x boundary, NaN/Inf/non-monotonic rejection,
        //    invalid vsyncMs fallback, active >5s stall (no 5s drop blind spot), pipelined slot attribution, & reset()
        let edgeRing = FrameTimingRing(capacity: 32)
        let p0 = edgeRing.reserveSubmissionSlot()
        let p1 = edgeRing.reserveSubmissionSlot()
        edgeRing.recordPresented(slot: p0, time: 200.000, expectedVsyncMs: vsync60)
        // Public recordPresented overloads must preserve their Void return-type callback signature
        let _: (CFTimeInterval, Double) -> Void = edgeRing.recordPresented(time:expectedVsyncMs:)
        let _: ((index: Int, generation: UInt64)?, CFTimeInterval, Double) -> Void = edgeRing.recordPresented(slot:time:expectedVsyncMs:)

        // NaN, +Inf, negative, and out-of-order timestamps must be ignored without corrupting baseline
        XCTAssertFalse(edgeRing.recordPresentedWithResult(slot: p1, time: .nan, expectedVsyncMs: vsync60).recorded)
        XCTAssertFalse(edgeRing.recordPresentedWithResult(slot: p1, time: .infinity, expectedVsyncMs: vsync60).recorded)
        XCTAssertFalse(edgeRing.recordPresentedWithResult(slot: p1, time: 199.900, expectedVsyncMs: vsync60).recorded)
        XCTAssertEqual(edgeRing.summary().droppedFrames, 0, "Invalid or out-of-order timestamps must not add drops or move baseline backwards")

        // Exact 1.5x VSync boundary (25.0 ms at 60 Hz) counts 1 missed interval, and invalid vsyncMs=0 falls back to 8.333ms (never 1ms!)
        let boundary = edgeRing.recordPresentedWithResult(slot: p1, time: 200.025, expectedVsyncMs: vsync60)
        XCTAssertTrue(boundary.recorded)
        XCTAssertEqual(boundary.missedFrames, 1)
        XCTAssertEqual(boundary.intervalMs, 25.0, accuracy: 0.01)
        XCTAssertEqual(edgeRing.summary().droppedFrames, 1, "Exact 1.5x VSync interval (25ms at 60Hz) must count 1 missed interval")

        // Active 6.0-second stall (>5s!) must still be counted, capped safely without trapping
        let p2 = edgeRing.reserveSubmissionSlot()
        edgeRing.recordPresented(slot: p2, time: 206.025, expectedVsyncMs: vsync60)
        XCTAssertGreaterThanOrEqual(edgeRing.summary().droppedFrames, 359, "Active >5s stalls must not be silently ignored")

        // reset() clears samples, baseline, and drop totals cleanly — and stale pre-reset presentation callbacks are rejected!
        let staleSlot = p2
        edgeRing.reset()
        let resetSum = edgeRing.summary()
        XCTAssertEqual(resetSum.sampleCount, 0)
        XCTAssertEqual(resetSum.droppedFrames, 0)
        XCTAssertEqual(resetSum.p50PresentedMs, 0)

        let fresh0 = edgeRing.reserveSubmissionSlot()
        XCTAssertTrue(edgeRing.recordPresentedWithResult(slot: fresh0, time: 300.000, expectedVsyncMs: vsync60).recorded)
        // Late stale callback from pre-reset slot must NOT corrupt baseline or add phantom drops!
        XCTAssertFalse(edgeRing.recordPresentedWithResult(slot: staleSlot, time: 301.000, expectedVsyncMs: vsync60).recorded)
        XCTAssertEqual(edgeRing.summary().droppedFrames, 0, "Stale presentation callback after reset() must be ignored")

        // Exercise signpost API paths safely (nil-safe when tracing is disabled)
        XCTAssertEqual(ZeroKitSignposts.subsystem, "dev.zerokit.render")
        XCTAssertEqual(ZeroKitSignposts.category, "FramePipeline")
        ZeroKitSignposts.endFrameBuild(ZeroKitSignposts.beginFrameBuild(), uiInstances: 1, cards: 0, glyphQuads: 2)
        ZeroKitSignposts.endDrawableAcquire(ZeroKitSignposts.beginDrawableAcquire(), acquired: true)
        ZeroKitSignposts.endEncode(ZeroKitSignposts.beginEncode(), submissionID: 1, drawCalls: 1, submitted: true, syncPresent: false)
        ZeroKitSignposts.endTextureUploadBatch(ZeroKitSignposts.beginTextureUploadBatch(count: 1, bytes: 64), submitted: true)
        ZeroKitSignposts.emitGPUCompleted(submissionID: 1, gpuMs: 0.5)
        ZeroKitSignposts.emitGPUError(submissionID: 1)
        ZeroKitSignposts.emitPresented(submissionID: 1, intervalMs: 8.333)
        ZeroKitSignposts.emitDropped(reason: "vsync_missed", submissionID: 1, missedFrames: 1, intervalMs: 25.0, vsyncMs: 16.667)
        ZeroKitSignposts.emitTextAtlasUpload(glyphCount: 3, cachedTotal: 10, resets: 0)
        ZeroKitSignposts.emitIdleReclaim(purgeCount: 1)
    }

    @MainActor
    func testWave22ComponentsGalleryBlueprintAndShowcaseIntegration() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in headless environment")
        }
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.activeTab = .blueprints
        XCTAssertEqual(ctrl.lab15Blueprints.active, .components, "Blueprints gallery should open on Components & Type by default")

        let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 1280, height: 820))
        let (darkImg, scene, _) = try harness.renderFrame()
        let darkRep = try harness.auditInvariants(ignoredOcclusionIDs: ["top_glass_nav_bg", "top_glass_util_bg"])
        XCTAssertTrue(darkRep.passed, "ComponentsGalleryBlueprint Dark Mode invariants failed: \(darkRep.violations)")
        XCTAssertTrue(ZeroKitAgentInspect.verifyNonBlankFramebuffer(darkImg).passed)

        // Verify all 8 composable controls + attributed links are hit-registered
        let expectedIDs = [
            "zk_cg_btn_primary", "zk_cg_btn_secondary", "zk_cg_btn_destructive", "zk_cg_btn_ghost", "zk_cg_btn_glass",
            "zk_cg_sw_ticker", "zk_cg_sw_disabled", "zk_cg_slider_radius",
            "zk_cg_seg_density_0", "zk_cg_seg_density_1", "zk_cg_seg_density_2",
            "zk_cg_popup_backend", "zk_cg_textfield_specimen", "zk_cg_disclosure",
            "zk_cg_link_core", "zk_cg_link_cli"
        ]
        for eid in expectedIDs {
            XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == eid || $0.actionID == eid }), "Missing HitRegion '\(eid)' in ComponentsGalleryBlueprint")
        }

        // Verify non-standard intermediate weights (e.g. 0.10) resolve genuine New York serif via MacFontResolver
        let intermediateSerif = FontDescriptor.system(weight: 0.10, design: .serif).makeCTFont(sizePt: 15)
        let intermediateSerifFamily = CTFontCopyFamilyName(intermediateSerif) as String
        XCTAssertTrue(
            intermediateSerifFamily.localizedCaseInsensitiveContains("New York")
                || intermediateSerifFamily.localizedCaseInsensitiveContains("Serif"),
            "Intermediate weight (0.10) serif descriptor must resolve New York / system serif (got '\(intermediateSerifFamily)')"
        )

        // Verify scrolled-off controls cannot capture ghost pointer-down clicks outside viewport
        ctrl.lab15Blueprints.components.isSpecimenFocused = true
        let outsideClick = ctrl.lab15Blueprints.components.handlePointerDown(at: CGPoint(x: 120, y: 12))
        XCTAssertFalse(outsideClick, "Clicks above the scroll viewport must never be captured by scrolled-off controls")
        XCTAssertFalse(ctrl.lab15Blueprints.components.isSpecimenFocused, "Clicking outside viewport must blur specimen text field")

        // Verify Tab/AX focus transition clears stale isSpecimenFocused so keyboard input does not leak into specimen editor
        ctrl.lab15Blueprints.components.isSpecimenFocused = true
        XCTAssertNotNil(ctrl.readActiveTextEditor())
        ctrl.handleAccessibilityFocusChanged(to: "zk_cg_btn_primary")
        XCTAssertFalse(ctrl.lab15Blueprints.components.isSpecimenFocused, "Tab/AX focus move away from text field must clear isSpecimenFocused")
        XCTAssertNil(ctrl.readActiveTextEditor(), "Unfocused specimen field must not remain active text editor")

        // True 0 Hz idle at rest
        XCTAssertFalse(ctrl.lab15Blueprints.components.step(dt: 1.0 / 120.0), "Components gallery must settle at 0 Hz idle by default")

        // Interactive clicks: glass button, segmented, disclosure, clickable attributed link, slider VoiceOver step
        XCTAssertTrue(try harness.click(id: "zk_cg_btn_glass").dispatched)
        XCTAssertEqual(ctrl.lab15Blueprints.components.buttonClickCount, 1)
        XCTAssertTrue(try harness.click(id: "zk_cg_seg_density_2").dispatched)
        XCTAssertEqual(ctrl.lab15Blueprints.components.densityIndex, 2)
        XCTAssertTrue(try harness.click(id: "zk_cg_link_core").dispatched)
        XCTAssertEqual(ctrl.lab15Blueprints.components.statusMessage, "Link clicked: ZeroKitCore")
        XCTAssertTrue(try harness.click(id: "zk_cg_link_cli").dispatched)
        XCTAssertEqual(ctrl.lab15Blueprints.components.statusMessage, "Link clicked: zerokit add components")
        XCTAssertTrue(ctrl.lab15Blueprints.handleSliderStep(actionID: "zk_cg_slider_radius", delta: 2))
        XCTAssertEqual(ctrl.lab15Blueprints.components.radiusScalePreview, 1.2, accuracy: 0.001)

        // Toggle disabled switch -> buttons refuse clicks until re-enabled
        XCTAssertTrue(try harness.click(id: "zk_cg_sw_disabled").dispatched)
        XCTAssertTrue(ctrl.lab15Blueprints.components.disableDemoControls)
        _ = try harness.renderFrame()
        let prevClicks = ctrl.lab15Blueprints.components.buttonClickCount
        _ = ctrl.lab15Blueprints.components.handleAction(id: "zk_cg_btn_primary")
        XCTAssertEqual(ctrl.lab15Blueprints.components.buttonClickCount, prevClicks)
        XCTAssertTrue(try harness.click(id: "zk_cg_sw_disabled").dispatched)
        XCTAssertFalse(ctrl.lab15Blueprints.components.disableDemoControls)

        // Light Mode + compact 840pt responsive stacking pass all invariants
        harness.canvasView.isLightMode = true
        let (lightImg, _, _) = try harness.renderFrame()
        let lightRep = try harness.auditInvariants(ignoredOcclusionIDs: ["top_glass_nav_bg", "top_glass_util_bg"])
        XCTAssertTrue(lightRep.passed, "ComponentsGalleryBlueprint Light Mode invariants failed: \(lightRep.violations)")
        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: lightImg), PixelOracle.averageLuminance(in: darkImg) + 0.35)

        let narrowHarness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 840, height: 640))
        _ = try narrowHarness.renderFrame()
        let narrowRep = try narrowHarness.auditInvariants(ignoredOcclusionIDs: ["top_glass_nav_bg", "top_glass_util_bg"])
        XCTAssertTrue(narrowRep.passed, "ComponentsGalleryBlueprint narrow 840pt invariants failed: \(narrowRep.violations)")
    }

    func testUnifiedUIKitMasterDetailSidebarControlsIntegration() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in headless environment")
        }
        XCTAssertTrue(ShowcaseTab.primaryTabs.contains(.blueprints))
        XCTAssertFalse(ShowcaseTab.primaryTabs.contains(.macOSControls), "Controls must be unified inside the UI Kit master-detail sidebar instead of a duplicate top tab")

        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.switchTab(.blueprints)
        XCTAssertEqual(ctrl.activeTab, .blueprints)
        XCTAssertEqual(ctrl.lab15Blueprints.active, .components)

        let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 1280, height: 820))
        ctrl.canvasView = harness.canvasView
        _ = try harness.renderFrame()

        // Switch via sidebar hit target to Native Controls
        XCTAssertTrue(try harness.click(id: "bp_gal_tab_controls").dispatched)
        XCTAssertEqual(ctrl.lab15Blueprints.active, .controls)
        let (_, controlsScene, _) = try harness.renderFrame()
        let rep = try harness.auditInvariants(ignoredOcclusionIDs: ["top_glass_nav_bg", "top_glass_util_bg", "window_toolbar_bg"])
        XCTAssertTrue(rep.passed, "Unified UI Kit Native Controls invariants failed: \(rep.violations)")
        XCTAssertNotNil(controlsScene.hitRegions.first(where: { $0.id == "ctrl_btn_primary" }))
        XCTAssertNotNil(controlsScene.hitRegions.first(where: { $0.id == "ctrl_sw_on" }))
        XCTAssertNotNil(controlsScene.hitRegions.first(where: { $0.id == "ctrl_seg_1" }))

        // Clicking a controls button inside the detail stage increments buttonClicks
        let beforeClicks = ctrl.lab11Controls.buttonClicks
        XCTAssertTrue(try harness.click(id: "ctrl_btn_primary").dispatched)
        XCTAssertEqual(ctrl.lab11Controls.buttonClicks, beforeClicks + 1)

        // Direct semantic action (keyboard/VoiceOver) toggles switches & increments buttons cleanly
        let beforeSw = ctrl.lab11Controls.switchOn
        XCTAssertTrue(ctrl.lab15Blueprints.handleAction(id: "ctrl_sw_on"))
        XCTAssertEqual(ctrl.lab11Controls.switchOn, !beforeSw)

        // Programmatic switchTab(.macOSControls) routes cleanly into UI Kit -> Native Controls
        ctrl.switchTab(.collectionGrid)
        ctrl.switchTab(.macOSControls)
        XCTAssertEqual(ctrl.activeTab, .blueprints)
        XCTAssertEqual(ctrl.lab15Blueprints.active, .controls)
    }

    @MainActor
    func testElasticMagnificationRubberBandSteppingAndRenderContext() throws {
        // 1. Pure elastic zoom-in nudge + asymptotic tanh resistance + spring rubber-band settle to 0 Hz idle
        var mag = ElasticMagnification()
        XCTAssertEqual(mag.scale, 1.0, accuracy: 1e-5)
        XCTAssertFalse(mag.isActive)
        XCTAssertFalse(mag.isVisualTransformActive)

        let noSteps = mag.handlePinch(magnificationDelta: 0.35, began: true, ended: false, anchorPt: CGPoint(x: 400, y: 300))
        XCTAssertTrue(noSteps.isEmpty)
        XCTAssertTrue(mag.isTracking)
        XCTAssertTrue(mag.isVisualTransformActive)
        XCTAssertGreaterThan(mag.scale, 1.01)
        XCTAssertLessThan(mag.scale, 1.03)

        // Heavy over-pinch saturates asymptotically strictly within 1.0 + maxElasticScale (1.03)
        _ = mag.handlePinch(magnificationDelta: 10.0, began: false, ended: false)
        XCTAssertLessThanOrEqual(mag.scale, 1.0301)
        XCTAssertGreaterThan(mag.scale, 1.028)

        // Non-finite input must not poison scale
        _ = mag.handlePinch(magnificationDelta: .nan, began: false, ended: false)
        XCTAssertTrue(mag.scale.isFinite)

        // Release triggers damped spring rebound back to 1.0 and settles cleanly to isActive == false (0 Hz idle)
        _ = mag.handlePinch(magnificationDelta: 0, began: false, ended: true)
        XCTAssertFalse(mag.isTracking)
        XCTAssertTrue(mag.isActive)
        var settled = false
        for _ in 0..<240 {
            if !mag.step(dt: 1.0 / 120.0) {
                settled = true
                break
            }
        }
        XCTAssertTrue(settled, "ElasticMagnification rebound spring must settle cleanly for 0 Hz idle")
        XCTAssertEqual(mag.scale, 1.0, accuracy: 0.0005)
        XCTAssertFalse(mag.isActive)
        XCTAssertFalse(mag.isVisualTransformActive)

        // 2. Stepped density zoom (in + out) + single-event boundary clamp without overstepping
        var cols = 3
        var stepped = ElasticMagnification()
        let ev1 = stepped.handlePinch(magnificationDelta: 1.2, began: true, ended: false, onStep: { dir in
            let next = cols - dir
            guard next >= 2 && next <= 10 else { return false }
            cols = next
            return true
        })
        XCTAssertEqual(ev1.count, 1, "Single large delta at 3 cols must step once to 2 cols and rubber-band the remainder")
        XCTAssertEqual(ev1[0].direction, 1)
        XCTAssertTrue(ev1[0].didStep)
        XCTAssertTrue(ev1[0].shouldTriggerHaptic)
        XCTAssertEqual(cols, 2)
        for _ in 0..<40 { _ = stepped.step(dt: 1.0 / 120.0) }
        XCTAssertGreaterThan(stepped.scale, 1.01)
        XCTAssertLessThanOrEqual(stepped.scale, 1.0301)

        // Zoom-out (-1) steps cleanly back to 3 cols
        _ = stepped.handlePinch(magnificationDelta: 0, began: false, ended: true)
        let evOut = stepped.handlePinch(magnificationDelta: -0.6, began: true, ended: false, onStep: { dir in
            let next = cols - dir
            guard next >= 2 && next <= 10 else { return false }
            cols = next
            return true
        })
        XCTAssertEqual(evOut.count, 1)
        XCTAssertEqual(evOut[0].direction, -1)
        XCTAssertEqual(cols, 3)

        // Underdamped spring must never exceed documented 1.0 ± maxElasticScale bound
        var underdamped = ElasticMagnification(maxElasticScale: 0.03, stepThreshold: 0.5, stiffness: 420, damping: 4.0)
        var udCols = 3
        _ = underdamped.handlePinch(magnificationDelta: 3.5, began: true, ended: false, onStep: { dir in
            let next = udCols - dir
            guard next >= 2 && next <= 10 else { return false }
            udCols = next
            return true
        })
        for _ in 0..<120 {
            _ = underdamped.step(dt: 1.0 / 120.0)
            XCTAssertLessThanOrEqual(underdamped.scale, 1.03 + 1e-6, "Scale must stay strictly within 1.0 + maxElasticScale even when underdamped")
            XCTAssertGreaterThanOrEqual(underdamped.scale, 0.97 - 1e-6, "Scale must stay strictly within 1.0 - maxElasticScale even when underdamped")
        }

        // 3. Reduce Motion suppresses elastic scale (including mid-gesture toggle) while preserving discrete stepping
        var rm = ElasticMagnification()
        var rmCols = 4
        let rmSteps = rm.handlePinch(magnificationDelta: 0.6, began: true, ended: false, reduceMotion: true, onStep: { dir in
            let next = rmCols - dir
            guard next >= 2 && next <= 10 else { return false }
            rmCols = next
            return true
        })
        XCTAssertEqual(rmSteps.count, 1)
        XCTAssertEqual(rmCols, 3)
        XCTAssertEqual(rm.scale, 1.0, accuracy: 1e-5)
        XCTAssertFalse(rm.isVisualTransformActive)

        var rmMid = ElasticMagnification()
        _ = rmMid.handlePinch(magnificationDelta: 0.4, began: true, ended: false)
        XCTAssertTrue(rmMid.isVisualTransformActive)
        XCTAssertTrue(rmMid.step(dt: 1.0 / 120.0, reduceMotion: true))
        XCTAssertEqual(rmMid.scale, 1.0, accuracy: 1e-5, "Enabling Reduce Motion mid-pinch must immediately snap visual scale to 1.0")
        XCTAssertFalse(rmMid.isVisualTransformActive)

        // Custom epsilon keeps isActive and isVisualTransformActive consistent on release
        var coarse = ElasticMagnification(maxElasticScale: 0.03, stepThreshold: 0.5, epsilon: 0.01)
        _ = coarse.handlePinch(magnificationDelta: 0.08, began: true, ended: false)
        XCTAssertLessThan(abs(coarse.scale - 1.0), 0.01)
        _ = coarse.handlePinch(magnificationDelta: 0, began: false, ended: true)
        XCTAssertFalse(coarse.isActive)
        XCTAssertFalse(coarse.isVisualTransformActive)
        XCTAssertEqual(coarse.scale, 1.0, accuracy: 1e-6)

        // 4. RenderContext.withElasticMagnification scales GPU primitives & HitRegions cleanly (and is a no-op at 1.0)
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in headless environment")
        }
        let atlas = GlyphAtlas(device: device)
        let ctx = RenderContext(atlas: atlas)
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        var activeMag = ElasticMagnification(maxElasticScale: 0.05)
        _ = activeMag.handlePinch(magnificationDelta: 2.0, began: true, ended: false)
        XCTAssertGreaterThan(activeMag.scale, 1.04)

        ctx.beginFrame(viewportPt: bounds.size, scale: 2.0, isLightMode: false, time: 0)
        ctx.withElasticMagnification(activeMag, in: bounds) {
            ctx.addRect(CGRect(x: 100, y: 100, width: 80, height: 40), radiusPt: 8, fill: SIMD4(1, 1, 1, 1), layer: .cards)
            ctx.registerHit(HitRegion(id: "zoom_card", rectPt: CGRect(x: 100, y: 100, width: 80, height: 40), zOrder: 5, role: .card, label: "Zoom Card"))
        }
        let scene = ctx.finishScene()
        let uiInst = try XCTUnwrap(scene.layerUI[RenderLayer.cards.rawValue].first)
        XCTAssertEqual(uiInst.xform.w, activeMag.scale, accuracy: 1e-4, "withElasticMagnification must encode uniform GPU scale via xform.w")
        let hit = try XCTUnwrap(scene.hitRegions.first { $0.id == "zoom_card" })
        XCTAssertEqual(hit.bodyScale, activeMag.scale, accuracy: 1e-4, "HitRegion must carry matching rigid-body scale")
        XCTAssertEqual(hit.bodyPivotPt.x, bounds.midX, accuracy: 1e-3)
        XCTAssertEqual(hit.bodyPivotPt.y, bounds.midY, accuracy: 1e-3)

        // 5. Gallery pinch density step clears stale video hover (0 Hz idle), Lightbox dismissal gates pinch,
        //    and Command Palette terminates active pinch springs across Gallery, Markdown, and Million Cells
        let gridLab = CollectionGridLab()
        gridLab.handleHover(id: "col_4", pointerPt: CGPoint(x: 200, y: 200))
        XCTAssertTrue(gridLab.hasActiveVideo, "Hovering video card col_4 should activate video playback")
        gridLab.handlePinch(magnificationDelta: 0.7, phase: .began, pointerPt: CGPoint(x: 200, y: 200))
        XCTAssertFalse(gridLab.hasActiveVideo, "Density step reflow must clear stale video hover so display link can return to 0 Hz idle")

        // While hero lightbox is still closing (target=0, position>0.005), pinch must not mutate gallery density
        gridLab.expandedItemID = "col_0"
        gridLab.heroExpandSpring.snap(to: 0.5)
        gridLab.heroExpandSpring.animate(to: 0.0)
        let sizeDuringDismiss = gridLab.thumbnailSizeNorm
        gridLab.handlePinch(magnificationDelta: 0.8, phase: .began, pointerPt: CGPoint(x: 200, y: 200))
        XCTAssertEqual(gridLab.thumbnailSizeNorm, sizeDuringDismiss, accuracy: 1e-6, "Pinch must remain gated while hero lightbox is dismissing")
        XCTAssertFalse(gridLab.magnification.isActive)

        let showcaseCtrl = ShowcaseController(swiftUIModel: SwiftUIComparisonModel())
        showcaseCtrl.activeTab = .collectionGrid
        showcaseCtrl.lab6Grid.viewMode = .gallery
        showcaseCtrl.handlePinch(magnificationDelta: 0.25, phase: .began, timestamp: 1.0)
        XCTAssertTrue(showcaseCtrl.lab6Grid.magnification.isTracking)
        showcaseCtrl.openCommandPalette()
        XCTAssertFalse(showcaseCtrl.lab6Grid.magnification.isActive, "Opening command palette must reset active gallery magnification")
        let sizeBeforeModalPinch = showcaseCtrl.lab6Grid.thumbnailSizeNorm
        showcaseCtrl.handlePinch(magnificationDelta: 0.8, phase: .began, timestamp: 2.0)
        XCTAssertFalse(showcaseCtrl.lab6Grid.magnification.isActive, "Command palette modal must suppress underlying gallery pinch")
        XCTAssertEqual(showcaseCtrl.lab6Grid.thumbnailSizeNorm, sizeBeforeModalPinch, accuracy: 1e-6)
        showcaseCtrl.dismissCommandPalette()

        // Opening Command Palette mid-pinch on Markdown or Million Cells must release gesture-driven springs (0 Hz idle)
        showcaseCtrl.activeTab = .virtualFeedPinch
        showcaseCtrl.handlePinch(magnificationDelta: 0.2, phase: .began, timestamp: 3.0)
        XCTAssertTrue(showcaseCtrl.lab3Markdown.fontScaleSpring.isGestureDriven)
        showcaseCtrl.openCommandPalette()
        XCTAssertFalse(showcaseCtrl.lab3Markdown.fontScaleSpring.isGestureDriven, "Command palette must terminate active Markdown pinch spring")
        showcaseCtrl.dismissCommandPalette()

        showcaseCtrl.activeTab = .millionCellSheet
        showcaseCtrl.handlePinch(magnificationDelta: 0.2, phase: .began, timestamp: 4.0)
        XCTAssertTrue(showcaseCtrl.lab8Sheet.zoomSpring.isGestureDriven)
        showcaseCtrl.openCommandPalette()
        XCTAssertFalse(showcaseCtrl.lab8Sheet.zoomSpring.isGestureDriven, "Command palette must terminate active Million Cells pinch spring")
    }
}

@MainActor
private final class MinimalWave18InspectController: ZeroKitPageController {
    var clicks = 0
    var blockerClicks = 0
    var includeSecureField = false
    var includeStaticLabel = false
    var includeDuplicates = false
    var includeOccludedTarget = false
    var secureEditor = TextEditorState(text: "")
    var secureFocused = false
    private var cachedAtlas: GlyphAtlas?

    var activeTextInputContext: ActiveTextInputContext? {
        guard includeSecureField, secureFocused, let atlas = cachedAtlas else { return nil }
        let rect = CGRect(x: 40, y: 100, width: 200, height: 34)
        let layout = TextEditorLayout.compute(
            text: secureEditor.text,
            atlas: atlas,
            role: .regular,
            fontSizePt: 13,
            lineHeightPt: 18,
            maxWidthPt: Float(rect.width - 16),
            multiline: false
        )
        return ActiveTextInputContext(id: "pin_field", rectPt: rect, layout: layout, multiline: false)
    }

    func readActiveTextEditor() -> TextEditorState? {
        (includeSecureField && secureFocused) ? secureEditor : nil
    }

    func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) {
        guard includeSecureField && secureFocused else { return }
        mutate(&secureEditor)
    }

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        cachedAtlas = ctx.atlas
        ctx.addRect(CGRect(origin: .zero, size: viewportPt), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
        ctx.registerAXContainer(AXContainer(id: "main_landmark", rectPt: CGRect(origin: .zero, size: viewportPt), role: .toolbar, label: "Main Area"))
        let btn = CGRect(x: 40, y: 40, width: 160, height: 40)
        ctx.addRect(btn, radiusPt: 10, fill: ctx.palette.accent, layer: .glassChrome)
        ctx.drawText("Ping (\(clicks))", xPt: 60, yPt: 52, role: .semibold, sizePt: 14, color: SIMD4(1, 1, 1, 1), layer: .glassChrome)
        ctx.registerHit(HitRegion(id: "btn_ping", rectPt: btn, zOrder: 20, role: .button, label: "Ping Button", groupID: "main_landmark"))
        if includeSecureField {
            let pinRect = CGRect(x: 40, y: 100, width: 200, height: 34)
            ctx.addRect(pinRect, radiusPt: 8, fill: ctx.palette.surfaceElevated, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: "pin_field", rectPt: pinRect, zOrder: 20, role: .textField, label: "PIN", value: secureEditor.text, groupID: "main_landmark", numericValue: 4242, isSecure: true))
        }
        if includeStaticLabel {
            let lblRect = CGRect(x: 40, y: 150, width: 220, height: 24)
            ctx.registerHit(HitRegion(id: "lbl_status", rectPt: lblRect, zOrder: 10, role: .staticText, label: "Ready Status", value: "Online", isInteractive: false))
        }
        if includeDuplicates {
            ctx.registerHit(HitRegion(id: "dup_btn", rectPt: CGRect(x: 260, y: 40, width: 90, height: 32), zOrder: 20, role: .button, label: "Dup A"))
            ctx.registerHit(HitRegion(id: "dup_btn", rectPt: CGRect(x: 360, y: 40, width: 90, height: 32), zOrder: 20, role: .button, label: "Dup B"))
        }
        if includeOccludedTarget {
            let occ = CGRect(x: 260, y: 100, width: 140, height: 36)
            ctx.registerHit(HitRegion(id: "occluded_btn", rectPt: occ, zOrder: 20, role: .button, label: "Hidden Button"))
            ctx.registerHit(HitRegion(id: "blocker_overlay", rectPt: occ, zOrder: 40, role: .button, label: "Blocker"))
        }
    }
    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if id == "btn_ping" || id == "dup_btn" || id == "occluded_btn" { clicks += 1 }
        if id == "blocker_overlay" { blockerClicks += 1 }
        if id == "pin_field" { secureFocused = true }
    }
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        if includeSecureField && CGRect(x: 40, y: 100, width: 200, height: 34).contains(pointPt) {
            secureFocused = true
            return true
        }
        return false
    }
    func handlePointerDrag(pointPt: CGPoint) {}
    func handlePointerUp(pointPt: CGPoint) {}
    func handleHover(id: String?, pointerPt: CGPoint?) {}
    func handleKeyDown(_ event: KeyEvent) -> Bool { false }
}

@MainActor
private final class BehavioralFuzzController: ZeroKitPageController {
    var overlays = OverlayManager()
    let shortcuts = ShortcutRouter()
    var editor = TextEditorState(text: "hello")
    var isEditorFocused: Bool = false
    var lastPreCompositionText: String = "hello"
    var bgActionCount: Int = 0
    var shortcutHits: [String] = []

    let bgButtonRect = CGRect(x: 24, y: 24, width: 120, height: 32)
    let editorRect = CGRect(x: 24, y: 76, width: 220, height: 32)
    let popoverRect = CGRect(x: 280, y: 60, width: 200, height: 140)
    let protectedRect = CGRect(x: 200, y: 120, width: 240, height: 150)

    private var cachedAtlas: GlyphAtlas?

    init() {
        shortcuts.register(id: "global_g", title: "Go", chord: .key("g"), scope: "global", allowDuringTextEditing: false) { [weak self] in
            self?.shortcutHits.append("global_g")
        }
        shortcuts.register(id: "global_esc", title: "Cancel", chord: .escape, scope: "global", allowDuringTextEditing: false) { [weak self] in
            self?.shortcutHits.append("global_esc")
        }
    }

    var modalMinZOrder: Int? { overlays.activeModalMinZOrder }

    var activeTextInputContext: ActiveTextInputContext? {
        guard isEditorFocused, let atlas = cachedAtlas else { return nil }
        let layout = TextEditorLayout.compute(
            text: editor.text,
            atlas: atlas,
            role: .regular,
            fontSizePt: 13,
            lineHeightPt: 18,
            maxWidthPt: Float(editorRect.width - 16),
            multiline: false
        )
        return ActiveTextInputContext(id: "fuzz.editor", rectPt: editorRect, layout: layout, multiline: false)
    }

    func readActiveTextEditor() -> TextEditorState? {
        isEditorFocused ? editor : nil
    }

    func mutateActiveTextEditor(_ body: (inout TextEditorState) -> Void) {
        guard isEditorFocused else { return }
        body(&editor)
    }

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        cachedAtlas = ctx.atlas
        ctx.addRect(bgButtonRect, radiusPt: 8, fill: ctx.palette.surface, layer: .baseChrome)
        ctx.registerHit(HitRegion(id: "fuzz.bg", rectPt: bgButtonRect, zOrder: 10, role: .button, label: "Background"))
        ctx.addRect(editorRect, radiusPt: 8, fill: ctx.palette.surface, layer: .baseChrome)
        ctx.registerHit(HitRegion(id: "fuzz.editor", rectPt: editorRect, zOrder: 10, role: .textField, label: "Editor", value: editor.text))

        for entry in overlays.stack where !entry.isDismissing {
            if entry.id == "popover" {
                ctx.addRect(popoverRect, radiusPt: 12, fill: ctx.palette.surface, layer: .glassChrome)
                let btn = CGRect(x: popoverRect.minX + 16, y: popoverRect.minY + 16, width: 120, height: 30)
                ctx.registerHit(HitRegion(id: "fuzz.popover.btn", rectPt: btn, zOrder: entry.baseZOrder + 10, role: .button, label: "Popover Action"))
            } else if entry.id == "protected" {
                ctx.addRect(protectedRect, radiusPt: 12, fill: ctx.palette.surface, layer: .glassChrome)
                let btn = CGRect(x: protectedRect.minX + 16, y: protectedRect.minY + 16, width: 120, height: 30)
                ctx.registerHit(HitRegion(id: "fuzz.protected.btn", rectPt: btn, zOrder: entry.baseZOrder + 10, role: .button, label: "Protected Action"))
            }
        }
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if id == "fuzz.bg" { bgActionCount += 1 }
        if id == "fuzz.editor" { isEditorFocused = true }
    }

    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        let res = overlays.handlePointerDown(at: pointPt, animated: false)
        return res.consumed
    }

    func handlePointerDrag(pointPt: CGPoint) {}
    func handlePointerUp(pointPt: CGPoint) {}
    func handleHover(id: String?, pointerPt: CGPoint?) {}

    func handleKeyDown(_ event: KeyEvent) -> Bool {
        if event.keyCode == 53 {
            let esc = overlays.handleEscape(animated: false)
            if esc.handled { return true }
        }
        let scopes = overlays.hasActiveModal ? ["modal"] : ["global"]
        return shortcuts.dispatch(event, activeScopes: scopes, isEditingText: isEditorFocused) != nil
    }
}

@MainActor
private final class MinimalWave12PopoverController: ZeroKitPageController {
    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        ctx.addRect(CGRect(origin: .zero, size: viewportPt), radiusPt: 12, fill: ctx.palette.surface, layer: .baseChrome)
    }
    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { false }
    func handlePointerDrag(pointPt: CGPoint) {}
    func handlePointerUp(pointPt: CGPoint) {}
    func handleHover(id: String?, pointerPt: CGPoint?) {}
    func handleKeyDown(_ event: KeyEvent) -> Bool { false }
}
