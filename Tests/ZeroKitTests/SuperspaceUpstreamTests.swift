#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import XCTest
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitAutomation
import ZeroKitShowcaseKit
import ZeroKitMac
import ZeroKitUI
import ZeroKitBlocks
import ZeroKitTestKit

@MainActor
final class SuperspaceUpstreamTests: XCTestCase {

    // MARK: - 1. Fenwick BIT VirtualListLayout + Concurrent-Scroll-Safe Anchor Restore

    func testVirtualListLayoutFenwickBITMutationsAndConcurrentScrollSafeAnchor() {
        var layout = VirtualListLayout()
        var refHeights: [Float] = (0..<2_000).map { i in Float(24 + (i * 17) % 96) }
        let spacing: Float = 6
        layout.rebuild(heights: refHeights, spacing: spacing)

        func refTopY(_ idx: Int) -> Float {
            var y: Double = 0
            for i in 0..<idx {
                y += Double(refHeights[i]) + Double(spacing)
            }
            return Float(y)
        }
        func refTotal() -> Float {
            guard !refHeights.isEmpty else { return 0 }
            let sum = refHeights.reduce(0.0) { $0 + Double($1) }
            return Float(sum + Double(max(0, refHeights.count - 1)) * Double(spacing))
        }

        XCTAssertEqual(layout.count, refHeights.count)
        XCTAssertEqual(layout.totalHeight, refTotal(), accuracy: 0.05)

        // 1. Mid-list O(log N) mutations + appends compared against exact reference
        var rng: UInt64 = 0x9E3779B97F4A7C15
        func nextRand() -> Int {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Int((rng >> 33) & 0x7FFF_FFFF)
        }

        for step in 0..<400 {
            if step % 10 == 0 {
                let h = Float(20 + nextRand() % 180)
                layout.append(height: h)
                refHeights.append(h)
            } else {
                let idx = nextRand() % refHeights.count
                let newH = Float(18 + nextRand() % 240)
                let delta = layout.updateHeight(at: idx, to: newH)
                XCTAssertEqual(delta, newH - refHeights[idx], accuracy: 1e-4)
                refHeights[idx] = newH
            }
        }

        XCTAssertEqual(layout.count, refHeights.count)
        XCTAssertEqual(layout.totalHeight, refTotal(), accuracy: 0.1)

        // Spot-check topY, bottomY, index(atY:), and visibleRange against exact ground truth
        for idx in [0, 1, 17, 511, 512, 1024, refHeights.count - 1] {
            let expectedTop = refTopY(idx)
            XCTAssertEqual(layout.topY(for: idx), expectedTop, accuracy: 0.05)
            XCTAssertEqual(layout.height(for: idx), refHeights[idx], accuracy: 1e-4)
            XCTAssertEqual(layout.index(atY: expectedTop + 1.0), idx)
        }

        let probeScroll: Float = refTopY(640) + 12
        let vis = layout.visibleRange(scrollOffsetY: probeScroll, viewportHeight: 520, overscan: 80)
        XCTAssertTrue(vis.contains(640))
        XCTAssertGreaterThan(vis.count, 3)

        // 2. Concurrent-scroll-safe anchor compensation:
        //    User is looking at row 500 (+14pt into it). Row 120 above expands by +200pt,
        //    AND concurrently the user scrolled down by +35pt during the same frame.
        let viewportH: Float = 600
        let initialScroll = layout.topY(for: 500) + 14.0
        let anchor = layout.captureAnchor(scrollOffsetY: initialScroll, viewportHeight: viewportH)
        XCTAssertFalse(anchor.isPinnedToBottom)
        XCTAssertEqual(anchor.index, 500)

        let deltaAbove = layout.updateHeight(at: 120, to: layout.height(for: 120) + 200.0)
        XCTAssertEqual(deltaAbove, 200.0, accuracy: 0.01)

        let concurrentUserScroll = initialScroll + 35.0
        let restored = layout.restoredScrollOffset(
            from: anchor,
            currentScrollOffsetY: concurrentUserScroll,
            viewportHeight: viewportH
        )
        // Expected: original scroll + 200pt expansion above + 35pt concurrent user delta!
        XCTAssertEqual(restored, initialScroll + 200.0 + 35.0, accuracy: 0.1)

        // 3. Bottom-pinned stream stays pinned when new rows append, UNLESS user scrolls upward concurrently
        let bottomScroll = max(0, layout.totalHeight - viewportH)
        let bottomAnchor = layout.captureAnchor(scrollOffsetY: bottomScroll, viewportHeight: viewportH)
        XCTAssertTrue(bottomAnchor.isPinnedToBottom)
        layout.append(height: 120)
        let stayedPinned = layout.restoredScrollOffset(
            from: bottomAnchor,
            currentScrollOffsetY: bottomScroll,
            viewportHeight: viewportH
        )
        XCTAssertEqual(stayedPinned, layout.totalHeight - viewportH, accuracy: 0.1)

        // Now user concurrently scrolled UP by 40pt -> must NOT be yanked back to bottom!
        let escapedBottom = layout.restoredScrollOffset(
            from: bottomAnchor,
            currentScrollOffsetY: bottomScroll - 40.0,
            viewportHeight: viewportH
        )
        XCTAssertLessThan(escapedBottom, layout.totalHeight - viewportH - 35.0)
    }

    // MARK: - 2. Standard macOS Navigation Gesture Recognizers

    func testTrackpadSwipeBackRecognizerAndForceTouchStageLatch() {
        // A. ForceTouchStageLatch: fires strictly once on 1 -> 2, ignores 2 -> 1 -> 2 oscillation until 0
        var latch = ForceTouchStageLatch()
        XCTAssertFalse(latch.update(stage: 1))
        XCTAssertTrue(latch.update(stage: 2))
        XCTAssertFalse(latch.update(stage: 2))
        XCTAssertFalse(latch.update(stage: 1))
        XCTAssertFalse(latch.update(stage: 2), "Oscillation 2 -> 1 -> 2 before lift must NOT re-trigger")
        XCTAssertFalse(latch.update(stage: 0))
        XCTAssertFalse(latch.update(stage: 1))
        XCTAssertTrue(latch.update(stage: 2), "Fresh press after release must trigger again")

        // B. TrackpadSwipeBackRecognizer: Natural scrolling rightward triggers strictly once
        var rec = TrackpadSwipeBackRecognizer(triggerThresholdPt: 50, horizontalDominanceRatio: 1.5)
        XCTAssertFalse(rec.processScroll(deltaX: 20, deltaY: 2, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .began, isMomentum: false, isEligibleSurface: true))
        XCTAssertGreaterThan(rec.progress, 0.35)
        XCTAssertTrue(rec.processScroll(deltaX: 35, deltaY: 1, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .changed, isMomentum: false, isEligibleSurface: true))
        XCTAssertFalse(rec.processScroll(deltaX: 30, deltaY: 0, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .changed, isMomentum: false, isEligibleSurface: true), "Must trigger at most once per gesture")
        XCTAssertFalse(rec.processScroll(deltaX: 10, deltaY: 0, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .ended, isMomentum: false, isEligibleSurface: true))

        // C. Traditional scrolling (`isDirectionInvertedFromDevice == false`) uses negative deltaX for rightward motion
        XCTAssertFalse(rec.processScroll(deltaX: -25, deltaY: 0, isDirectionInvertedFromDevice: false, hasPreciseDeltas: true, phase: .began, isMomentum: false, isEligibleSurface: true))
        XCTAssertTrue(rec.processScroll(deltaX: -30, deltaY: 0, isDirectionInvertedFromDevice: false, hasPreciseDeltas: true, phase: .ended, isMomentum: false, isEligibleSurface: true))

        // D. Momentum, non-precise mouse wheel, non-zero horizontal origin, ineligible surface, and cancelled phase NEVER trigger
        XCTAssertFalse(rec.processScroll(deltaX: 90, deltaY: 0, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .changed, isMomentum: true, isEligibleSurface: true))
        XCTAssertFalse(rec.processScroll(deltaX: 90, deltaY: 0, isDirectionInvertedFromDevice: true, hasPreciseDeltas: false, phase: .began, isMomentum: false, isEligibleSurface: true))
        XCTAssertFalse(rec.processScroll(deltaX: 90, deltaY: 0, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .began, isMomentum: false, isEligibleSurface: true, horizontalScrollOriginX: 12.0))
        XCTAssertFalse(rec.processScroll(deltaX: 90, deltaY: 0, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .began, isMomentum: false, isEligibleSurface: false))
        rec.reset()
        XCTAssertFalse(rec.processScroll(deltaX: 30, deltaY: 0, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .began, isMomentum: false, isEligibleSurface: true))
        XCTAssertFalse(rec.processScroll(deltaX: 40, deltaY: 0, isDirectionInvertedFromDevice: true, hasPreciseDeltas: true, phase: .cancelled, isMomentum: false, isEligibleSurface: true), "Cancelled gesture must NEVER fire")
    }

    // MARK: - 3. Live PID AXUIElement IPC Verification Helper

    func testAXProcessProbeGracefulUntrustedAndLiveIPCContract() throws {
        let harness = try TestHarness(viewportPt: CGSize(width: 640, height: 420), scale: 2.0) { ctx, vp, hovered, focused, _ in
            let r = CGRect(x: 24, y: 24, width: 160, height: 34)
            ctx.addRect(r, radiusPt: 8, fill: ctx.palette.accent)
            ctx.drawText("Save", xPt: 40, yPt: 34, role: .semibold, sizePt: 13, color: SIMD4(1, 1, 1, 1))
            ctx.registerHit(HitRegion(id: "ax_probe_save", rectPt: r, zOrder: 10, role: .button, label: "Save Document", isFocused: focused == "ax_probe_save"))
        }

        let res = harness.auditLiveAXProcess(
            requiredIdentifiers: [],
            forbiddenValueSubstrings: ["TOP_SECRET_CREDENTIAL_999"],
            requireTrusted: false
        )
        switch res.status {
        case .passed:
            XCTAssertGreaterThan(res.inspectedElementCount, 0)
            XCTAssertTrue(res.violations.isEmpty)
        case .skippedUntrusted:
            XCTAssertFalse(res.isProcessTrusted)
            XCTAssertTrue(res.violations.isEmpty)
            let strict = harness.auditLiveAXProcess(requireTrusted: true)
            XCTAssertEqual(strict.status, .failed)
            XCTAssertFalse(strict.violations.isEmpty)
        case .skippedUnavailable:
            // Headless `xctest` runners without a launched NSApplication WindowServer session
            // return kAXErrorCannotComplete / kAXErrorAPIDisabled cleanly rather than flaking.
            XCTAssertNotNil(res.axErrorCode)
            XCTAssertTrue(res.violations.isEmpty)
        case .failed:
            XCTFail("Live AX IPC audit failed: \(res.violations)")
        }

        // Deterministic evaluation checks: role/id presence, focus assertion, and secure-redaction leak detection
        let saveSnap = AXProcessElementSnapshot(role: "AXButton", title: "Save", identifier: "ax_probe_save", isEnabled: true, isFocused: true)
        let secretSnap = AXProcessElementSnapshot(role: "AXTextField", subrole: "AXSecureTextField", identifier: "pair_code", value: "••••••", isEnabled: true)
        let okEval = ZeroKitAXProcessProbe.evaluate(
            elements: [saveSnap, secretSnap],
            focusedElement: saveSnap,
            requiredIdentifiers: ["ax_probe_save", "pair_code"],
            requiredRoles: ["AXButton", "AXTextField"],
            forbiddenValueSubstrings: ["s3cr3t-token"],
            expectedFocusedIdentifier: "ax_probe_save"
        )
        XCTAssertTrue(okEval.passed, "Expected clean evaluation: \(okEval.violations)")

        let leakedSnap = AXProcessElementSnapshot(role: "AXTextField", subrole: "AXSecureTextField", identifier: "pair_code", value: "s3cr3t-token", isEnabled: true)
        let badEval = ZeroKitAXProcessProbe.evaluate(
            elements: [saveSnap, leakedSnap],
            focusedElement: saveSnap,
            requiredIdentifiers: ["ax_probe_save", "missing_btn"],
            forbiddenValueSubstrings: ["s3cr3t-token"],
            expectedFocusedIdentifier: "other_focus"
        )
        XCTAssertEqual(badEval.status, .failed)
        XCTAssertEqual(badEval.violations.count, 3)
    }

    // MARK: - 4. Stable-Prefix Markdown Streaming Splitter

    func testMarkdownStreamingSplitterBoundariesFencesTablesAndCRFallback() {
        let doc = """
        First paragraph with **bold** and `code`.

        ```swift
        func hello() {
            print("hi")
        }
        ```

        | Col A | Col B |
        | --- | --- |
        | 1 | 2 |

        Still streaming tail without blank line
        """

        guard let split1 = MarkdownStreamingSplitter.splitStableAndTail(doc) else {
            return XCTFail("Expected clean UTF-8 split on LF markdown")
        }
        XCTAssertTrue(split1.stablePrefix.contains("First paragraph"))
        XCTAssertTrue(split1.stablePrefix.contains("func hello()"))
        XCTAssertTrue(split1.stablePrefix.contains("| 1 | 2 |"))
        XCTAssertEqual(String(split1.activeTail), "Still streaming tail without blank line")

        // Unclosed fence must NEVER split inside the fence!
        let unclosedFence = "Intro.\n\n```swift\nlet a = 1\n\nlet b = 2"
        guard let splitFence = MarkdownStreamingSplitter.splitStableAndTail(unclosedFence) else {
            return XCTFail("Expected valid split before unclosed fence")
        }
        XCTAssertEqual(String(splitFence.stablePrefix), "Intro.\n\n")
        XCTAssertTrue(splitFence.activeTail.hasPrefix("```swift"))

        // Incremental continuation from previous stable offset advances cleanly when tail closes
        let extended = doc + "\n\nNext active tail"
        guard let split2 = MarkdownStreamingSplitter.splitStableAndTail(extended, fromUTF8Offset: split1.nextStableOffset) else {
            return XCTFail("Expected incremental split advancement")
        }
        XCTAssertGreaterThan(split2.nextStableOffset, split1.nextStableOffset)
        XCTAssertEqual(String(split2.activeTail), "Next active tail")

        // CRLF safely triggers fallbackFullParse
        let crlf = "Line 1\r\n\r\nLine 2"
        XCTAssertEqual(MarkdownStreamingSplitter.findStableStreamingSplitUTF8Offset(crlf), .fallbackFullParse)
    }

    // MARK: - 5. DiffViewerBlueprint (Mode 5 Bezier Ribbons + Syntax Highlighter + Undo) & TerminalBlueprint (VT100/ANSI)

    func testDiffViewerBlueprintMode5RibbonsSyntaxAndUndoContract() throws {
        // Syntax highlighter sanity across Swift, MSL, JSON, TypeScript
        let swiftSpans = DiffSyntaxHighlighter.tokenize(line: "public let count: Int = 42 // ok", fileExtension: "swift")
        XCTAssertTrue(swiftSpans.contains { $0.kind == .keyword && $0.text == "public" })
        XCTAssertTrue(swiftSpans.contains { $0.kind == .typeName && $0.text == "Int" })
        XCTAssertTrue(swiftSpans.contains { $0.kind == .number && $0.text == "42" })
        XCTAssertTrue(swiftSpans.contains { $0.kind == .comment })

        let jsonSpans = DiffSyntaxHighlighter.tokenize(line: "  \"passed\": true", fileExtension: "json")
        XCTAssertTrue(jsonSpans.contains { $0.kind == .property && $0.text == "\"passed\"" })
        XCTAssertTrue(jsonSpans.contains { $0.kind == .keyword && $0.text == "true" })

        let diff = DiffViewerBlueprint()
        let harness = try TestHarness(viewportPt: CGSize(width: 1120, height: 700), scale: 2.0, buildScene: { ctx, vp, hovered, focused, _ in
            diff.draw(into: ctx, rect: CGRect(origin: .zero, size: vp), hoveredID: hovered, focusedID: focused)
        }, onAction: { id in
            _ = diff.handleAction(id: id)
        })

        let report = try harness.auditInvariants()
        XCTAssertTrue(report.passed, "DiffViewerBlueprint invariants failed: \(report.violations)")

        // Accept hunk -> pending count drops -> Undo restores it!
        let initialPending = diff.activeFile.pendingHunkCount
        XCTAssertGreaterThan(initialPending, 0)
        XCTAssertTrue(diff.handleAction(id: "dv_accept_c_1"))
        XCTAssertEqual(diff.activeFile.pendingHunkCount, initialPending - 1)
        XCTAssertTrue(diff.undo())
        XCTAssertEqual(diff.activeFile.pendingHunkCount, initialPending)
        XCTAssertTrue(diff.redo())
        XCTAssertEqual(diff.activeFile.pendingHunkCount, initialPending - 1)

        // Toggle Split <-> Unified and step spring to 0 Hz settle
        XCTAssertFalse(diff.isUnified)
        diff.toggleUnified()
        XCTAssertTrue(diff.isUnified)
        var settled = false
        for _ in 0..<180 {
            if !diff.step(dt: 1.0 / 60.0) { settled = true; break }
        }
        XCTAssertTrue(settled, "DiffViewerBlueprint zip spring must settle cleanly to 0 Hz idle")
        _ = try harness.renderFrame()
    }

    func testTerminalBlueprintVT100EmulatorOSC133AndGPUContract() throws {
        // 1. Emulator parser: SGR TrueColor, 256-color, cursor move, alt screen, OSC 7 + OSC 133
        let emu = ZeroKitTerminalEmulator(cols: 40, rows: 8, scrollbackCapacity: 20)
        emu.feed("\u{1B}]2;Build Shell\u{07}\u{1B}]7;file://localhost/tmp/zk\u{07}")
        emu.feed("\u{1B}]133;A\u{07}\u{1B}[38;2;12;200;90mOK\u{1B}[0m\r\n\u{1B}]133;D;0\u{07}")
        let snap1 = emu.snapshot()
        XCTAssertEqual(snap1.title, "Build Shell")
        XCTAssertEqual(snap1.currentWorkingDirectory, "/tmp/zk")
        XCTAssertEqual(snap1.commandBlocks.count, 1)
        XCTAssertEqual(snap1.commandBlocks.first?.exitCode, 0)
        XCTAssertEqual(snap1.lines[0][0].char, "O")
        XCTAssertEqual(snap1.lines[0][0].fg.y, 200.0 / 255.0, accuracy: 0.01)

        // Alternate screen preserves primary screen on exit
        emu.feed("\u{1B}[?1049hALT")
        XCTAssertEqual(emu.snapshot().lines[0][0].char, "A")
        emu.feed("\u{1B}[?1049l")
        XCTAssertEqual(emu.snapshot().lines[0][0].char, "O")

        // 2. Full TerminalBlueprint GPU render + preset switching + interactive command + 0 Hz idle settle
        let term = TerminalBlueprint()
        let harness = try TestHarness(viewportPt: CGSize(width: 960, height: 600), scale: 2.0, buildScene: { ctx, vp, hovered, focused, _ in
            term.draw(into: ctx, rect: CGRect(origin: .zero, size: vp), hoveredID: hovered, focusedID: focused)
        }, onAction: { id in
            _ = term.handleAction(id: id)
        })

        let report = try harness.auditInvariants()
        XCTAssertTrue(report.passed, "TerminalBlueprint invariants failed: \(report.violations)")

        XCTAssertTrue(term.handleAction(id: "term_preset_colors"))
        _ = try harness.renderFrame()
        term.runCommand("zerokit verify")
        let snapAfter = term.emulator.snapshot()
        let allText = snapAfter.lines.map { $0.map(\.char).joined() }.joined(separator: "\n")
        XCTAssertTrue(allText.contains("[PASS]"))

        // Settle cursor idle timer to 0 Hz
        var settled = false
        for _ in 0..<240 {
            if !term.step(dt: 1.0 / 60.0) { settled = true; break }
        }
        XCTAssertTrue(settled, "TerminalBlueprint must settle cleanly to 0 Hz idle")
    }

    // MARK: - 6. ZeroKitBackdropBlurView Reduce Transparency tracksLuma Clear & Recovery

    func testBackdropBlurViewDisablesAndClearsLumaUnderReduceTransparency() {
        let blurView = ZeroKitBackdropBlurView(frame: CGRect(x: 0, y: 0, width: 240, height: 120))
        var clearedCount = 0
        var lastChange: (Float, Bool)?
        blurView.onLumaChanged = { luma, isLight in lastChange = (luma, isLight) }
        blurView.onLumaCleared = { clearedCount += 1 }

        blurView.reduceTransparencyOverride = false
        blurView.tracksLuma = true
        blurView.ingestLumaSampleForTesting(0.86)
        XCTAssertEqual(blurView.currentLuma ?? -1, 0.86, accuracy: 0.001)
        XCTAssertEqual(blurView.isLightBackdrop, true)
        XCTAssertEqual(lastChange?.1, true)
        XCTAssertEqual(clearedCount, 0)

        // Enabling Reduce Transparency must immediately stop tracking and clear stale polarity
        blurView.reduceTransparencyOverride = true
        XCTAssertNil(blurView.currentLuma, "Reduce Transparency must clear stale currentLuma")
        XCTAssertNil(blurView.isLightBackdrop, "Reduce Transparency must clear stale isLightBackdrop")
        XCTAssertEqual(clearedCount, 1, "onLumaCleared must fire once when Reduce Transparency invalidates luma")

        // Late in-flight WindowServer delegate callbacks arriving while disabled MUST be rejected
        blurView.simulateLateBackdropCallbackForTesting(0.92)
        XCTAssertNil(blurView.currentLuma, "Late backdropLayer(_:didChangeLuma:) must never repopulate cleared luma")
        XCTAssertNil(blurView.isLightBackdrop)
        XCTAssertEqual(clearedCount, 1)

        // Turning Reduce Transparency back off re-enables tracking cleanly
        blurView.reduceTransparencyOverride = false
        blurView.ingestLumaSampleForTesting(0.18)
        XCTAssertEqual(blurView.currentLuma ?? -1, 0.18, accuracy: 0.001)
        XCTAssertEqual(blurView.isLightBackdrop, false)

        // Inactive-window fallback with an applied SurfaceMaterial hides live blur and clears luma
        blurView.apply(.controlCenter(isLight: false))
        blurView.isWindowActive = true
        blurView.ingestLumaSampleForTesting(0.84)
        XCTAssertEqual(blurView.isLightBackdrop, true)
        blurView.isWindowActive = false
        XCTAssertFalse(blurView.isLiveBlurActive)
        XCTAssertNil(blurView.currentLuma, "Inactive material fallback must clear stale luma")
        XCTAssertEqual(clearedCount, 2)

        // Popover forwarding clears canvasView externalBehindWindowLuma on onLumaCleared
        final class DummyPopoverController: ZeroKitPageController {
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {}
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
        }
        let popBlur = ZeroKitBackdropBlurView(frame: CGRect(x: 0, y: 0, width: 200, height: 120))
        popBlur.reduceTransparencyOverride = false
        popBlur.tracksLuma = true
        let popVC = ZeroKitPopoverViewController(
            controller: DummyPopoverController(),
            initialSize: CGSize(width: 200, height: 120),
            backdropBlurView: popBlur
        )
        _ = popVC.view
        popBlur.ingestLumaSampleForTesting(0.88)
        XCTAssertEqual(popVC.canvasView?.externalBehindWindowLuma ?? -1, 0.88, accuracy: 0.001)
        popBlur.reduceTransparencyOverride = true
        XCTAssertNil(popVC.canvasView?.externalBehindWindowLuma, "Popover must clear stale externalBehindWindowLuma when Reduce Transparency clears blurView luma")
    }

    // MARK: - 7. ZeroKitSceneController Accessibility Scroll (Real ScrollAxisState + Legacy Compat) & Secure TextField

    func testSceneControllerAccessibilityScrollReturnsFalseAtClampedBoundaries() throws {
        @MainActor
        final class ScrollAxisScene: ZeroKitSceneController {
            var scrollY = ScrollAxisState(offset: 0, contentExtent: 1200, viewportExtent: 700) // maxOffset = 500
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { scrollY.step(dt: dt) }
            func buildScene(ctx: RenderContext, input: ZeroKitFrameInput) {}
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            func currentScrollOffsetPt() -> CGPoint? { CGPoint(x: 0, y: CGFloat(scrollY.semanticTargetOffset)) }
            func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
                _ = scrollY.applyAccessibilityPageScroll(deltaPt: deltaY)
            }
        }

        @MainActor
        final class LegacyScrollScene: ZeroKitSceneController {
            var receivedDeltaY: Float = 0
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, input: ZeroKitFrameInput) {}
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
                receivedDeltaY += deltaY
            }
        }

        let vp = CGSize(width: 390, height: 700)
        let bounded = ScrollAxisScene()
        // Already at top (0) -> scrolling up must return false so VoiceOver plays boundary bump
        XCTAssertFalse(bounded.handleAccessibilityScroll(deltaX: 0, deltaY: -300, viewportPt: vp))
        // Discrete animated scroll down moves targetOffset 0 -> 300 even before step() runs -> returns true!
        XCTAssertTrue(bounded.handleAccessibilityScroll(deltaX: 0, deltaY: 300, viewportPt: vp))
        XCTAssertEqual(bounded.scrollY.semanticTargetOffset, 300, accuracy: 0.01)
        // Repeated scroll while animation is pending advances 300 -> 500 (clamped) -> returns true
        XCTAssertTrue(bounded.handleAccessibilityScroll(deltaX: 0, deltaY: 300, viewportPt: vp))
        XCTAssertEqual(bounded.scrollY.semanticTargetOffset, 500, accuracy: 0.01)
        // Now clamped at bottom (500) -> scrolling down again must return false
        XCTAssertFalse(bounded.handleAccessibilityScroll(deltaX: 0, deltaY: 300, viewportPt: vp))
        // Reversal from bottom 500 -> 200 -> returns true
        XCTAssertTrue(bounded.handleAccessibilityScroll(deltaX: 0, deltaY: -300, viewportPt: vp))
        XCTAssertEqual(bounded.scrollY.semanticTargetOffset, 200, accuracy: 0.01)

        // Static / offset-less scene must NOT falsely tell VoiceOver that it scrolled
        let staticScene = LegacyScrollScene()
        XCTAssertFalse(staticScene.handleAccessibilityScroll(deltaX: 0, deltaY: 250, viewportPt: vp))
        XCTAssertEqual(staticScene.receivedDeltaY, 0, accuracy: 0.01)

        // Secure drawTextField masks both rendered text and HitRegion accessibility value
        let secretEditor = TextEditorState(text: "hunter2")
        let harness = try TestHarness(viewportPt: CGSize(width: 400, height: 120), scale: 2.0) { ctx, _, hovered, focused, _ in
            TextInputAtom.draw(
                into: ctx,
                id: "sec_pin",
                editor: secretEditor,
                placeholder: "Password",
                label: "Pairing Code",
                rectPt: CGRect(x: 20, y: 36, width: 260, height: 36),
                isFocused: focused == "sec_pin",
                isHovered: hovered == "sec_pin",
                isSecure: true
            )
        }
        let frame = try harness.renderFrame()
        let secHit = try XCTUnwrap(frame.scene.hitRegions.first(where: { $0.id == "sec_pin" }))
        XCTAssertTrue(secHit.isSecure)
        XCTAssertEqual(secHit.value, "•••••••")
        XCTAssertFalse(secHit.value?.contains("hunter2") ?? true)
    }
}
#endif
