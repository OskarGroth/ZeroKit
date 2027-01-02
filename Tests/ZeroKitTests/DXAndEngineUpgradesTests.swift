import AVFoundation
import CoreGraphics
import Foundation
@testable import ZeroKitAutomation
import Metal
import XCTest
@_spi(ZeroKitGPU) @testable import ZeroKitCore
@_spi(ZeroKitAutomation) @testable import ZeroKitMac
import ZeroKitUI
import ZeroKitShowcaseKit
import ZeroKitTestKit
import simd

final class DXAndEngineUpgradesTests: XCTestCase {
    // MARK: - Helpers

    @MainActor
    private final class PointerParityController: ZeroKitPageController {
        var pointerDownCount = 0
        var pointerUpCount = 0
        var claimPointerDown = false
        var actionClicks: [String] = []
        var pinchActiveDeltaTotal: Float = 0
        var pinchEndedCount = 0
        var settleRemaining = 3

        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
            if settleRemaining > 0 {
                settleRemaining -= 1
                return settleRemaining > 0
            }
            return false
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
            ctx.backdrop.baseColor = SIMD4<Float>(0.1, 0.11, 0.14, 1)

            let btnRect = CGRect(x: 40, y: 40, width: 160, height: 44)
            ctx.addRect(btnRect, radiusPt: 10, fill: SIMD4<Float>(0.2, 0.5, 0.95, 1))
            ctx.registerHit(HitRegion(id: "btn_primary", rectPt: btnRect, zOrder: 10, role: .button, label: "Primary"))

            let cardRect = CGRect(x: 40, y: 120, width: 180, height: 100)
            ctx.addRect(cardRect, radiusPt: 12, fill: SIMD4<Float>(0.18, 0.2, 0.25, 1))
            ctx.registerHit(HitRegion(id: "card_item", rectPt: cardRect, zOrder: 10, role: .card, label: "Card"))

            let immediateRect = CGRect(x: 240, y: 40, width: 160, height: 44)
            ctx.addRect(immediateRect, radiusPt: 8, fill: SIMD4<Float>(0.22, 0.24, 0.30, 1))
            ctx.registerHit(HitRegion(id: "field_plain", rectPt: immediateRect, zOrder: 10, role: .textField, label: "Field"))
        }

        func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
            pointerDownCount += 1
            return claimPointerDown
        }

        func handlePointerUp(pointPt: CGPoint) {
            pointerUpCount += 1
        }

        func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
            actionClicks.append(id)
        }

        // Mirrors Lab8_MillionCellSheet / Lab3_Markdown100MB: ignores delta on `.ended`!
        func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {
            if phase == .ended || phase == .cancelled {
                pinchEndedCount += 1
                return
            }
            pinchActiveDeltaTotal += magnificationDelta
        }
    }

    @MainActor
    private final class ModalOverlayController: ZeroKitPageController {
        var overlays = OverlayManager()
        var bgClicks = 0
        var modalClicks = 0
        let modalRect = CGRect(x: 160, y: 100, width: 160, height: 120)

        var modalMinZOrder: Int? { overlays.activeModalMinZOrder }

        func presentModal(id: String, dismissOnClickOutside: Bool) {
            overlays.present(
                id: id,
                kind: .popover,
                dismissOnClickOutside: dismissOnClickOutside,
                trapsFocus: true,
                animated: false
            )
            overlays.updateContentRect(id: id, rectPt: modalRect)
        }

        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
            overlays.step(dt: dt)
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
            ctx.backdrop.baseColor = SIMD4<Float>(0.1, 0.12, 0.16, 1)
            let bgBtn = CGRect(x: 20, y: 20, width: 100, height: 40)
            ctx.addRect(bgBtn, radiusPt: 8, fill: SIMD4<Float>(0.2, 0.4, 0.8, 1))
            ctx.registerHit(HitRegion(id: "bg_btn", rectPt: bgBtn, zOrder: 10, role: .button, label: "Background"))

            if let minZ = overlays.activeModalMinZOrder {
                ctx.addRect(modalRect, radiusPt: 12, fill: SIMD4<Float>(0.25, 0.27, 0.33, 1), layer: .overlay)
                ctx.registerHit(HitRegion(id: "modal_btn", rectPt: modalRect, zOrder: minZ + 10, role: .button, label: "Modal Action"))
            }
        }

        func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
            overlays.handlePointerDown(at: pointPt, animated: false).consumed
        }

        func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
            if id == "bg_btn" { bgClicks += 1 }
            if id == "modal_btn" { modalClicks += 1 }
        }
    }

    @MainActor
    private final class RedactionTransitionController: ZeroKitPageController {
        var markSecretSecure = true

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
            ctx.backdrop.baseColor = SIMD4<Float>(0.08, 0.09, 0.12, 1)
            let toggleRect = CGRect(x: 20, y: 20, width: 120, height: 36)
            ctx.addRect(toggleRect, radiusPt: 8, fill: SIMD4<Float>(0.2, 0.55, 0.9, 1))
            ctx.registerHit(HitRegion(id: "btn_toggle_secure", rectPt: toggleRect, zOrder: 10, role: .button, label: "Toggle"))

            // Bright magenta secret box whose `isSecure` flag turns false after click, testing historical registry consistency.
            let secretRect = CGRect(x: 40, y: 80, width: 180, height: 48)
            ctx.addRect(secretRect, radiusPt: 0, fill: SIMD4<Float>(1.0, 0.0, 1.0, 1.0))
            ctx.registerHit(HitRegion(
                id: "secret_token",
                rectPt: secretRect,
                zOrder: 10,
                role: .textField,
                label: "Secret",
                value: "TOP_SECRET_42",
                isSecure: markSecretSecure
            ))
        }

        func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
            if id == "btn_toggle_secure" {
                markSecretSecure = false
            }
        }
    }

    private func makeSolidTexture(device: MTLDevice, rgba: (UInt8, UInt8, UInt8, UInt8), size: Int = 8) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = device.zkCPUAccessibleTextureStorageMode
        let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        for p in 0..<(size * size) {
            bytes[p * 4 + 0] = rgba.0
            bytes[p * 4 + 1] = rgba.1
            bytes[p * 4 + 2] = rgba.2
            bytes[p * 4 + 3] = rgba.3
        }
        tex.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: bytes, bytesPerRow: size * 4)
        return tex
    }

    private func readRGBA(from image: CGImage, x: Int, y: Int) throws -> (UInt8, UInt8, UInt8, UInt8) {
        let w = image.width
        let h = image.height
        XCTAssertTrue(x >= 0 && x < w && y >= 0 && y < h, "Pixel (\(x),\(y)) out of bounds for \(w)x\(h)")
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: w * 4,
                    space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else {
                return false
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else {
            XCTFail("Failed to allocate CGContext")
            return (0, 0, 0, 0)
        }
        let off = (y * w + x) * 4
        return (buf[off], buf[off + 1], buf[off + 2], buf[off + 3])
    }

    private func countMagentaPixels(in image: CGImage) -> Int {
        let w = image.width
        let h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: w * 4,
                    space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else {
                return false
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return -1 }
        var count = 0
        for i in stride(from: 0, to: buf.count, by: 4) {
            if buf[i] > 180 && buf[i + 1] < 80 && buf[i + 2] > 180 {
                count += 1
            }
        }
        return count
    }

    private func makeSolidCGImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i + 0] = r
            bytes[i + 1] = g
            bytes[i + 2] = b
            bytes[i + 3] = a
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
    }

    private func loadPNG(at url: URL) throws -> CGImage {
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
    }

    // MARK: - 1. Unified Pointer Tracker, Modal Outside Dismissal & Pinch Parity

    @MainActor
    func testUnifiedPointerTrackerParityBoundsCancellationAndSingleStepPinch() throws {
        let ctrl = PointerParityController()
        let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 480, height: 360))
        XCTAssertEqual(harness.framesDrawn, 0)
        _ = try harness.renderFrame()
        XCTAssertEqual(harness.framesDrawn, 1)

        // 1. Clicking a button when controller does NOT claim pointerDown must NEVER invoke handlePointerUp.
        let res = try harness.click(id: "btn_primary")
        XCTAssertTrue(res.dispatched)
        XCTAssertEqual(ctrl.pointerDownCount, 1)
        XCTAssertEqual(ctrl.pointerUpCount, 0)
        XCTAssertEqual(ctrl.actionClicks, ["btn_primary"])

        // 2. Dragging outside a tracked button unhighlights & cancels activation on release (NSButton parity).
        let tracker = ZeroKitPointerTracker()
        let down = tracker.pointerDown(at: CGPoint(x: 100, y: 60), on: harness.canvasView)
        XCTAssertEqual(down, .trackingHit(id: "btn_primary", actionID: "btn_primary"))
        XCTAssertEqual(tracker.pressedElementID, "btn_primary")
        tracker.pointerMove(to: CGPoint(x: 420, y: 300), on: harness.canvasView)
        XCTAssertNil(tracker.pressedElementID)
        XCTAssertEqual(tracker.pointerUp(at: CGPoint(x: 420, y: 300), on: harness.canvasView), .cancelledTrackedHit(id: "btn_primary"))
        XCTAssertEqual(ctrl.actionClicks.count, 1)

        // 3. Dragging a .card more than 5pt before release cancels card activation.
        _ = tracker.pointerDown(at: CGPoint(x: 100, y: 160), on: harness.canvasView)
        tracker.pointerMove(to: CGPoint(x: 120, y: 160), on: harness.canvasView)
        XCTAssertEqual(tracker.pointerUp(at: CGPoint(x: 120, y: 160), on: harness.canvasView), .cancelledTrackedHit(id: "card_item"))

        // 4. Rejected drag on a non-tracking control must NOT fire an immediate click action.
        ctrl.claimPointerDown = false
        XCTAssertFalse(harness.canvasView.dispatchUnifiedDrag(
            from: CGPoint(x: 300, y: 60),
            to: CGPoint(x: 360, y: 60),
            steps: 4
        ))
        XCTAssertEqual(ctrl.actionClicks, ["btn_primary"])

        // 5. Mouse click clears visual keyboard focus ring while preserving logical focus.
        harness.canvasView.focusIsKeyboardDriven = true
        harness.canvasView.focusedElementID = "btn_primary"
        XCTAssertEqual(harness.canvasView.visibleFocusedElementID, "btn_primary")
        _ = harness.canvasView.dispatchUnifiedClick(at: CGPoint(x: 100, y: 60))
        XCTAssertFalse(harness.canvasView.focusIsKeyboardDriven)
        XCTAssertEqual(harness.canvasView.focusedElementID, "btn_primary")
        XCTAssertNil(harness.canvasView.visibleFocusedElementID)

        // 6. Even a 1-step pinch must deliver its full delta BEFORE the separate zero-delta `.ended` event!
        ctrl.settleRemaining = 3
        XCTAssertEqual(harness.settle(maxFrames: 20), 3)
        harness.pinch(magnificationDelta: 0.4, steps: 1)
        XCTAssertEqual(ctrl.pinchActiveDeltaTotal, 0.4, accuracy: 0.001, "1-step pinch must not lose its delta on .ended")
        XCTAssertEqual(ctrl.pinchEndedCount, 1)
    }

    @MainActor
    func testUnifiedPointerTrackerModalDismissibleAndProtectedOverlays() throws {
        let ctrl = ModalOverlayController()
        let harness = try TestHarness(controller: ctrl, viewportPt: CGSize(width: 480, height: 320))

        // 1. Dismissible modal: clicking outside dismisses the modal AND never leaks click to background button.
        ctrl.presentModal(id: "pop_dismissible", dismissOnClickOutside: true)
        _ = try harness.renderFrame()
        XCTAssertNotNil(ctrl.modalMinZOrder)
        let outsideClick = harness.canvasView.dispatchUnifiedClick(at: CGPoint(x: 60, y: 40)) // directly over bg_btn!
        XCTAssertTrue(outsideClick)
        XCTAssertNil(ctrl.modalMinZOrder, "Dismissible modal must close on outside click via handlePointerDown")
        XCTAssertEqual(ctrl.bgClicks, 0, "Background button behind modal must NOT receive click")

        // 2. Protected modal (`dismissOnClickOutside: false`): stays open AND still traps background controls.
        ctrl.presentModal(id: "pop_protected", dismissOnClickOutside: false)
        _ = try harness.renderFrame()
        _ = harness.canvasView.dispatchUnifiedClick(at: CGPoint(x: 60, y: 40))
        XCTAssertNotNil(ctrl.modalMinZOrder, "Protected modal must remain open on outside click")
        XCTAssertEqual(ctrl.bgClicks, 0, "Background button behind protected modal must remain trapped")

        // 3. Clicking inside the modal still activates the modal's own control.
        _ = harness.canvasView.dispatchUnifiedClick(at: CGPoint(x: 240, y: 160))
        XCTAssertEqual(ctrl.modalClicks, 1)

        // 4. Modal with custom draggable area (no HitRegion) claiming pointerDown MUST receive
        //    original clickCount/modifiers AND matching drag, release, and cancel callbacks.
        final class ModalDragController: ZeroKitPageController {
            var downMeta: (clicks: Int, mods: KeyModifiers)?
            var dragCount = 0
            var upCount = 0
            var cancelCount = 0
            var modalMinZOrder: Int? { 200 }
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ctx.backdrop.style = .solid
                ctx.backdrop.baseColor = SIMD4<Float>(0.1, 0.1, 0.12, 1)
            }
            func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
                downMeta = (clickCount, modifiers)
                return true
            }
            func handlePointerDrag(pointPt: CGPoint) { dragCount += 1 }
            func handlePointerUp(pointPt: CGPoint) { upCount += 1 }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            func cancelActiveGestures() { cancelCount += 1 }
        }
        let modalDrag = ModalDragController()
        let modalHarness = try TestHarness(controller: modalDrag, viewportPt: CGSize(width: 320, height: 240))
        _ = try modalHarness.renderFrame()
        let tracker = ZeroKitPointerTracker()
        XCTAssertEqual(tracker.pointerDown(at: CGPoint(x: 50, y: 50), clickCount: 2, modifiers: [.shift], on: modalHarness.canvasView), .claimedByController)
        XCTAssertEqual(modalDrag.downMeta?.clicks, 2)
        XCTAssertEqual(modalDrag.downMeta?.mods, [.shift])
        tracker.pointerMove(to: CGPoint(x: 90, y: 50), on: modalHarness.canvasView)
        XCTAssertEqual(modalDrag.dragCount, 1)
        XCTAssertEqual(tracker.pointerUp(at: CGPoint(x: 90, y: 50), on: modalHarness.canvasView), .endedControllerDrag)
        XCTAssertEqual(modalDrag.upCount, 1)

        // Cancel path also delivers matching cancellation.
        XCTAssertEqual(tracker.pointerDown(at: CGPoint(x: 50, y: 50), on: modalHarness.canvasView), .claimedByController)
        tracker.cancel(at: CGPoint(x: 60, y: 50), on: modalHarness.canvasView)
        XCTAssertEqual(modalDrag.cancelCount, 1)

        // Synthetic harness.drag() must ALSO honor controller-claimed modal drags without HitRegions!
        let prevDrags = modalDrag.dragCount
        let prevUps = modalDrag.upCount
        XCTAssertTrue(modalHarness.drag(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 110, y: 80), steps: 4))
        XCTAssertEqual(modalDrag.dragCount, prevDrags + 4)
        XCTAssertEqual(modalDrag.upCount, prevUps + 1)
    }

    func testInputLatencyTrackerSubmissionScopedOverlappingPresentations() {
        let tracker = ZeroKitInputLatencyTracker(capacity: 16)
        XCTAssertEqual(tracker.summary().sampleCount, 0)

        // Submission #1 is already in flight with no input. Input arrives at t=10.000 and binds to submission #2.
        tracker.markInput(timestamp: 10.000)
        tracker.bindPendingInput(toSubmissionID: 2)
        // Earlier submission #1 presents at t=10.002 — must NOT steal submission #2's input!
        tracker.recordPresentation(submissionID: 1, presentedTimestamp: 10.002)
        XCTAssertEqual(tracker.summary().sampleCount, 0)

        // Submission #2 presents at t=10.009 — records exact 9.0ms latency.
        tracker.recordPresentation(submissionID: 2, presentedTimestamp: 10.009)
        XCTAssertEqual(tracker.summary().sampleCount, 1)
        XCTAssertEqual(tracker.summary().p50Ms, 9.0, accuracy: 0.01)

        // Convenience unbound path: stale earlier timestamp (< inputT) must NOT clear the pending input.
        tracker.markInput(timestamp: 20.000)
        tracker.recordPresentation(presentedTimestamp: 19.995) // stale earlier frame
        XCTAssertEqual(tracker.summary().sampleCount, 1)
        tracker.recordPresentation(presentedTimestamp: 20.005) // real frame
        XCTAssertEqual(tracker.summary().sampleCount, 2)
        XCTAssertEqual(tracker.summary().p50Ms, 5.0, accuracy: 0.01)
        XCTAssertEqual(tracker.summary().maxMs, 9.0, accuracy: 0.01)

        // Early/synchronous presentation arriving BEFORE bindPendingInput must reconcile cleanly!
        tracker.markInput(timestamp: 30.000)
        tracker.recordPresentation(submissionID: 7, presentedTimestamp: 30.007)
        XCTAssertEqual(tracker.summary().sampleCount, 2)
        tracker.bindPendingInput(toSubmissionID: 7)
        XCTAssertEqual(tracker.summary().sampleCount, 3)
        XCTAssertEqual(tracker.summary().p50Ms, 7.0, accuracy: 0.01)

        tracker.reset()
        XCTAssertEqual(tracker.summary().sampleCount, 0)
    }

    // MARK: - 2. Zero-Permission Native Movie Recorder (All Frames, Transparent Clear, Mid-Encode Cancel)

    func testMovieRecorderDecodesAllFramesClearsTransparentBuffersAndPreservesFileOnMidEncodeCancel() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zk-movie-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let frames = [
            try makeSolidCGImage(width: 160, height: 120, r: 240, g: 30, b: 30, a: 255),  // opaque red
            try makeSolidCGImage(width: 160, height: 120, r: 30, g: 220, b: 40, a: 255),  // opaque green
            try makeSolidCGImage(width: 160, height: 120, r: 0, g: 0, b: 0, a: 0),        // fully transparent!
        ]

        for ext in ["mov", "mp4"] {
            let outURL = tmpDir.appendingPathComponent("clip.\(ext)")
            let rec = try ZeroKitMovieRecorder(outputURL: outURL, width: 160, height: 120, fps: 30)
            for (idx, img) in frames.enumerated() {
                try rec.append(image: img, timestampSec: Double(idx) / 30.0)
            }
            try rec.finish()
            XCTAssertEqual(rec.writtenFrameCount, 3)

            let asset = AVURLAsset(url: outURL)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero

            let f0 = try readRGBA(from: try gen.copyCGImage(at: CMTime(value: 0, timescale: 30), actualTime: nil), x: 80, y: 60)
            XCTAssertGreaterThan(Int(f0.0), 180, "Frame 0 in \(ext) expected red, got \(f0)")
            XCTAssertLessThan(Int(f0.1), 80)

            let f1 = try readRGBA(from: try gen.copyCGImage(at: CMTime(value: 1, timescale: 30), actualTime: nil), x: 80, y: 60)
            XCTAssertGreaterThan(Int(f1.1), 160, "Frame 1 in \(ext) expected green, got \(f1)")
            XCTAssertLessThan(Int(f1.0), 90)

            // Frame 2 is fully transparent: recycled pixel buffer MUST be cleared to opaque black (zero prior green/red bleed).
            let f2 = try readRGBA(from: try gen.copyCGImage(at: CMTime(value: 2, timescale: 30), actualTime: nil), x: 80, y: 60)
            XCTAssertLessThan(Int(f2.0), 25, "Transparent frame 2 in \(ext) leaked previous red pixels: \(f2)")
            XCTAssertLessThan(Int(f2.1), 25, "Transparent frame 2 in \(ext) leaked previous green pixels: \(f2)")
            XCTAssertLessThan(Int(f2.2), 25, "Transparent frame 2 in \(ext) leaked previous blue pixels: \(f2)")
        }

        // Reject directory output path cleanly.
        XCTAssertThrowsError(try ZeroKitMovieRecorder(outputURL: tmpDir, width: 160, height: 120, fps: 30))

        // Reject overflowed (1e21 -> +infinity CMTime), negative, duplicate, and decreasing timestamps with typed Swift errors (never ObjC crash!).
        let tsURL = tmpDir.appendingPathComponent("ts_guard.mov")
        let tsRec = try ZeroKitMovieRecorder(outputURL: tsURL, width: 160, height: 120, fps: 30)
        XCTAssertThrowsError(try tsRec.append(image: frames[0], timestampSec: 1e21))
        XCTAssertThrowsError(try tsRec.append(image: frames[0], timestampSec: -1.0))
        try tsRec.append(image: frames[0], timestampSec: 0.5)
        XCTAssertThrowsError(try tsRec.append(image: frames[1], timestampSec: 0.5)) // duplicate
        XCTAssertThrowsError(try tsRec.append(image: frames[1], timestampSec: 0.25)) // decreasing
        // Mixing explicit timing followed by automatic timing must advance monotonically from lastAppendedPTS.
        try tsRec.append(image: frames[1], timestampSec: nil)
        XCTAssertEqual(tsRec.writtenFrameCount, 2)
        tsRec.cancel()

        // Cancelling AFTER encoding frames has started must still preserve any pre-existing destination file untouched.
        let existingURL = tmpDir.appendingPathComponent("preserve.mov")
        let sentinel = Data("sentinel-bytes".utf8)
        try sentinel.write(to: existingURL)
        let midCancel = try ZeroKitMovieRecorder(outputURL: existingURL, width: 160, height: 120, fps: 30)
        try midCancel.append(image: frames[0], timestampSec: 0.0)
        try midCancel.append(image: frames[1], timestampSec: 1.0 / 30.0)
        midCancel.cancel()
        XCTAssertEqual(try Data(contentsOf: existingURL), sentinel)
    }

    // MARK: - 3. 8-Slot Multi-Texture Card Batching & Complete Fail-Closed Metal Reflection ABI

    func testEightSlotCardBatchingAndExactPerCardPixels() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pool = try CompositorSharedResources.makeIsolated(for: device)
        XCTAssertEqual(pool.cardShaderInterfaceVersion, 2)
        let comp = try Compositor(resources: pool)

        let palette: [(UInt8, UInt8, UInt8, UInt8)] = [
            (255, 20, 20, 255), (20, 255, 20, 255), (20, 20, 255, 255), (255, 255, 20, 255),
            (255, 20, 255, 255), (20, 255, 255, 255), (255, 140, 20, 255), (140, 20, 255, 255),
            (20, 180, 120, 255), (220, 220, 220, 255), (180, 80, 40, 255), (60, 140, 240, 255),
            (240, 90, 150, 255), (120, 220, 40, 255), (90, 90, 210, 255), (210, 180, 90, 255),
        ]
        let textures = try palette.map { try makeSolidTexture(device: device, rgba: $0) }

        func renderCardCount(_ count: Int) throws -> (CGImage, PerfMetrics) {
            let ctx = RenderContext(atlas: pool.atlas)
            ctx.beginFrame(viewportPt: CGSize(width: 640, height: 120), scale: 1.0, isLightMode: false, time: 0)
            ctx.backdrop.style = .solid
            ctx.backdrop.baseColor = SIMD4<Float>(0, 0, 0, 1)
            for i in 0..<count {
                ctx.addCard(
                    CGRect(x: CGFloat(i * 36 + 8), y: 20, width: 28, height: 80),
                    radiusPt: 0,
                    rgbaTexture: textures[i],
                    skipMediaFade: true
                )
            }
            return try comp.encodeOffscreen(scene: ctx.finishScene())
        }

        let (_, m0) = try renderCardCount(0)
        let (img8, m8) = try renderCardCount(8)
        let (_, m9) = try renderCardCount(9)
        let (img16, m16) = try renderCardCount(16)

        XCTAssertEqual(m8.drawCalls - m0.drawCalls, 1)
        XCTAssertEqual(m9.drawCalls - m0.drawCalls, 2)
        XCTAssertEqual(m16.drawCalls - m0.drawCalls, 2)

        for i in 0..<8 {
            let px = try readRGBA(from: img8, x: i * 36 + 22, y: 60)
            let exp = palette[i]
            XCTAssertTrue(abs(Int(px.0) - Int(exp.0)) <= 6 && abs(Int(px.1) - Int(exp.1)) <= 6 && abs(Int(px.2) - Int(exp.2)) <= 6,
                          "Card \(i) expected \(exp), got \(px)")
        }
        for i in 0..<16 {
            let px = try readRGBA(from: img16, x: i * 36 + 22, y: 60)
            let exp = palette[i]
            XCTAssertTrue(abs(Int(px.0) - Int(exp.0)) <= 6 && abs(Int(px.1) - Int(exp.1)) <= 6 && abs(Int(px.2) - Int(exp.2)) <= 6,
                          "Card \(i) in 16-card frame expected \(exp), got \(px)")
        }
    }

    func testMetalReflectionABIDetectionV2OnlyAndStrictCompilableRejections() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())

        func assertReflectionRejection(
            override: ShaderLibraryOverride,
            expectedSubstring: String,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            do {
                _ = try CompositorSharedResources.makeIsolated(for: device, shaderOverride: override)
                XCTFail("Expected ABI rejection containing '\(expectedSubstring)'", file: file, line: line)
            } catch {
                let msg = "\(error)"
                XCTAssertTrue(
                    msg.contains(expectedSubstring),
                    "Expected reflection error containing '\(expectedSubstring)', got: \(msg)",
                    file: file,
                    line: line
                )
            }
        }

        // 1. Extended built-in v2 shader override auto-detects v2.
        let v2Pool = try CompositorSharedResources.makeIsolated(
            for: device,
            shaderOverride: ShaderLibraryOverride(source: ZeroKitShaderSource.source + "\n// v2 extended\n")
        )
        XCTAssertEqual(v2Pool.cardShaderInterfaceVersion, 2)

        // 2. Unsupported legacy v1 scalar texture(0) shader is strictly rejected (clean v2-only ABI).
        let legacyV1Extra = """
        struct LegacyCardInstanceV1 {
            float4 rect; float4 clipRect; float4 uvRect; float4 borderColor; float4 tintColor;
            float4 params0; float4 params1; float4 params2; float4 params3; float4 params4; float4 xform;
        };
        vertex TexturedQuadVertexOut legacyCardVertexV1(
            uint vid [[vertex_id]],
            uint iid [[instance_id]],
            constant LegacyCardInstanceV1* cards [[buffer(0)]],
            constant UIFrameUniforms& u [[buffer(1)]]
        ) {
            const float2 corners[6] = { {0,0}, {1,0}, {0,1}, {1,0}, {1,1}, {0,1} };
            float2 c = corners[vid];
            LegacyCardInstanceV1 card = cards[iid];
            float2 posPx = card.rect.xy + c * card.rect.zw;
            float2 ndc = (posPx / u.resolution) * 2.0 - 1.0;
            ndc.y = -ndc.y;
            TexturedQuadVertexOut out = {};
            out.position = float4(ndc, 0.0, 1.0);
            out.cardUV = c;
            return out;
        }
        fragment float4 legacyCardFragmentV1(
            TexturedQuadVertexOut in [[stage_in]],
            texture2d<float> rgbaTex [[texture(0)]],
            texture2d<float> videoY [[texture(1)]],
            texture2d<float> videoCbCr [[texture(2)]]
        ) {
            constexpr sampler s(mag_filter::linear, min_filter::linear);
            float4 c = rgbaTex.sample(s, in.cardUV);
            float dummy = videoY.sample(s, in.cardUV).r * 0.0 + videoCbCr.sample(s, in.cardUV).r * 0.0;
            return float4(c.rgb + dummy, 1.0);
        }
        """
        assertReflectionRejection(
            override: ShaderLibraryOverride(
                source: ZeroKitShaderSource.source + "\n" + legacyV1Extra,
                cardVertexFunction: "legacyCardVertexV1",
                cardFragmentFunction: "legacyCardFragmentV1"
            ),
            expectedSubstring: "array length 1"
        )

        // 3. Compilable negative fixture: unsupported array<texture2d<float>, 16>.
        assertReflectionRejection(
            override: ShaderLibraryOverride(
                source: ZeroKitShaderSource.source + """
                \nfragment float4 badLenCardFrag(
                    TexturedQuadVertexOut in [[stage_in]],
                    array<texture2d<float>, 16> rgbaTex [[texture(0)]]
                ) {
                    constexpr sampler s(mag_filter::linear, min_filter::linear);
                    return rgbaTex[0].sample(s, in.cardUV);
                }
                """,
                cardVertexFunction: "texturedQuadVertex",
                cardFragmentFunction: "badLenCardFrag"
            ),
            expectedSubstring: "array length 16"
        )

        // 4. Compilable negative fixture: displaced v2 video bindings at texture(10)/texture(11).
        assertReflectionRejection(
            override: ShaderLibraryOverride(
                source: ZeroKitShaderSource.source + """
                \nfragment float4 displacedVideoCardFrag(
                    TexturedQuadVertexOut in [[stage_in]],
                    array<texture2d<float>, 8> rgbaTex [[texture(0)]],
                    texture2d<float> videoY [[texture(10)]],
                    texture2d<float> videoCbCr [[texture(11)]]
                ) {
                    constexpr sampler s(mag_filter::linear, min_filter::linear);
                    return rgbaTex[0].sample(s, in.cardUV) + videoY.sample(s, in.cardUV) * 0.0 + videoCbCr.sample(s, in.cardUV) * 0.0;
                }
                """,
                cardVertexFunction: "texturedQuadVertex",
                cardFragmentFunction: "displacedVideoCardFrag"
            ),
            expectedSubstring: "unsupported v2 texture(10)"
        )

        // 5. Compilable negative fixture: extra unbound fragment buffer rejected!
        assertReflectionRejection(
            override: ShaderLibraryOverride(
                source: ZeroKitShaderSource.source + """
                \nfragment float4 extraBufCardFrag(
                    TexturedQuadVertexOut in [[stage_in]],
                    array<texture2d<float>, 8> rgbaTex [[texture(0)]],
                    constant float4& extraTint [[buffer(0)]]
                ) {
                    constexpr sampler s(mag_filter::linear, min_filter::linear);
                    return rgbaTex[0].sample(s, in.cardUV) * extraTint;
                }
                """,
                cardVertexFunction: "texturedQuadVertex",
                cardFragmentFunction: "extraBufCardFrag"
            ),
            expectedSubstring: "non-texture binding"
        )

        // 6. Compilable negative fixture: non-float texture2d<uint> rejected!
        assertReflectionRejection(
            override: ShaderLibraryOverride(
                source: ZeroKitShaderSource.source + """
                \nfragment float4 uintTexCardFrag(
                    TexturedQuadVertexOut in [[stage_in]],
                    array<texture2d<uint>, 8> rgbaTex [[texture(0)]]
                ) {
                    uint4 v = rgbaTex[0].read(uint2(0, 0));
                    return float4(v) / 255.0;
                }
                """,
                cardVertexFunction: "texturedQuadVertex",
                cardFragmentFunction: "uintTexCardFrag"
            ),
            expectedSubstring: "non-depth texture2d<float>"
        )

        // 7. Compilable negative fixture: 176B vertex paired with v2 fragment!
        assertReflectionRejection(
            override: ShaderLibraryOverride(
                source: ZeroKitShaderSource.source + "\n" + legacyV1Extra,
                cardVertexFunction: "legacyCardVertexV1",
                cardFragmentFunction: "texturedQuadFragment"
            ),
            expectedSubstring: "ABI mismatch"
        )

        // 8. Compilable negative fixture: same 80B buffer(1) size, incompatible uniform struct member layout!
        assertReflectionRejection(
            override: ShaderLibraryOverride(
                source: ZeroKitShaderSource.source + """
                \nstruct BadFrameUniforms {
                    uint4 a; uint4 b; uint4 c; uint4 d; uint4 e;
                };
                vertex TexturedQuadVertexOut badUniformCardVertex(
                    uint vid [[vertex_id]],
                    uint iid [[instance_id]],
                    constant TexturedQuadInstance* cards [[buffer(0)]],
                    constant BadFrameUniforms& u [[buffer(1)]]
                ) {
                    TexturedQuadVertexOut out = {};
                    TexturedQuadInstance c = cards[iid];
                    out.position = float4(c.rect.xy + float(u.a.x) * 0.0, 0.0, 1.0);
                    return out;
                }
                """,
                cardVertexFunction: "badUniformCardVertex",
                cardFragmentFunction: "texturedQuadFragment"
            ),
            expectedSubstring: "buffer(1) struct has 5 members"
        )

        // 9. Compilable negative fixture: sampled depth2d<float> at texture(0) rejected!
        assertReflectionRejection(
            override: ShaderLibraryOverride(
                source: ZeroKitShaderSource.source + "\n" + legacyV1Extra + """
                \nfragment float4 depthCardFrag(
                    TexturedQuadVertexOut in [[stage_in]],
                    depth2d<float> depthTex [[texture(0)]]
                ) {
                    constexpr sampler s(mag_filter::linear, min_filter::linear);
                    float d = depthTex.sample(s, in.cardUV);
                    return float4(d, d, d, 1.0);
                }
                """,
                cardVertexFunction: "legacyCardVertexV1",
                cardFragmentFunction: "depthCardFrag"
            ),
            expectedSubstring: "non-depth texture2d<float>"
        )
    }

    // MARK: - 4. Offscreen Dimension Safety, Extreme ScrollEdgePocket, Non-Blank Check

    @MainActor
    func testOffscreenDimensionSafetyExtremePocketAndNonBlankCheck() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pool = try CompositorSharedResources.makeIsolated(for: device)
        let comp = try Compositor(resources: pool)

        // 1. All 4 offscreen paths cleanly reject non-finite / oversized scene dimensions
        //    (passing VALID explicit 100x100 widthPx/heightPx to encodeOffscreenTexture so scene validation is exercised!).
        for badSize in [CGSize(width: CGFloat.nan, height: 100), CGSize(width: CGFloat.infinity, height: 100), CGSize(width: 20000, height: 100)] {
            let ctx = RenderContext(atlas: pool.atlas)
            ctx.beginFrame(viewportPt: badSize, scale: 2.0, isLightMode: false, time: 0)
            let badScene = ctx.finishScene()
            XCTAssertThrowsError(try comp.encodeOffscreen(scene: badScene))
            XCTAssertThrowsError(try comp.encodeOffscreenHalfFloat(scene: badScene))
            XCTAssertNil(comp.encodeOffscreenTexture(scene: badScene, widthPx: 100, heightPx: 100, waitUntilCompleted: true))
            XCTAssertNil(comp.snapshotSceneTexture(from: badScene))
        }

        // 2. Extreme ScrollEdgePocketConfig (pocketExtentPt = .greatestFiniteMagnitude) must NEVER trap in Float->Int!
        let pocketCtx = RenderContext(atlas: pool.atlas)
        pocketCtx.beginFrame(viewportPt: CGSize(width: 320, height: 240), scale: 2.0, isLightMode: false, time: 0)
        pocketCtx.backdrop.style = .solid
        pocketCtx.backdrop.baseColor = SIMD4<Float>(0.15, 0.25, 0.45, 1)
        pocketCtx.addRect(CGRect(x: 20, y: 20, width: 280, height: 200), radiusPt: 12, fill: SIMD4<Float>(0.3, 0.6, 0.9, 1))
        pocketCtx.setScrollEdgePocket(barHeightPt: 52, pocketExtentPt: .greatestFiniteMagnitude, intensity: 1.0)
        let pocketScene = pocketCtx.finishScene()
        XCTAssertNotNil(pocketScene.resolvedScrollEdgePocketBoundsPx())
        let (pocketImg, _) = try comp.encodeOffscreen(scene: pocketScene)
        XCTAssertTrue(RenderScene.verifyNonBlankCGImage(pocketImg))

        // 3. captureHeadlessSnapshot rejects out-of-range scaleOverride cleanly & renders with strongly retained controller.
        let strongCtrl = PointerParityController()
        let canvas = try ZeroKitCanvasView(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        canvas.controller = strongCtrl
        XCTAssertThrowsError(try canvas.captureHeadlessSnapshot(scaleOverride: .nan))
        XCTAssertThrowsError(try canvas.captureHeadlessSnapshot(scaleOverride: 99.0))
        let (goodImg, goodScene, _) = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        XCTAssertFalse(goodScene.hitRegions.isEmpty)
        XCTAssertTrue(RenderScene.verifyNonBlankCGImage(goodImg))

        // 4. verifyNonBlankCGImage rejects a solid-black blank image.
        let blackImg = try makeSolidCGImage(width: 64, height: 64, r: 0, g: 0, b: 0)
        XCTAssertFalse(RenderScene.verifyNonBlankCGImage(blackImg))
    }

    // MARK: - 5. End-to-End Inspector Redaction Consistency, Movie Frame Count & Click Dispatch Honesty

    @MainActor
    func testAgentInspectUnifiedSensitivityHistoryAcrossPNGMovieAndJSONAndEmptyClickFailure() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zk-inspect-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let framesDir = tmpDir.appendingPathComponent("frames", isDirectory: true)
        let movieURL = tmpDir.appendingPathComponent("capture.mov")
        let finalPNG = tmpDir.appendingPathComponent("final.png")

        // Action sequence:
        // 1. Click btn_toggle_secure (flips secret_token.isSecure -> false).
        // 2. Record 3 frames to BOTH PNG dir and .mov.
        // 3. Click empty space (300, 260) — must record ok=false, dispatched=false, and fail all_actions_succeeded!
        let actions: [[String: Any]] = [
            ["op": "click", "id": "btn_toggle_secure"],
            ["op": "record", "frames": 3, "fps": 30, "dir": framesDir.path, "output": movieURL.path],
            ["op": "click", "x": 300.0, "y": 260.0],
        ]
        let actionsJSON = try String(data: JSONSerialization.data(withJSONObject: actions), encoding: .utf8)!
        let result = try ZeroKitAgentInspect.inspect(
            arguments: [
                "test",
                "--agent-inspect",
                "--screenshot", finalPNG.path,
                "--actions", actionsJSON,
            ],
            defaultSize: CGSize(width: 340, height: 280),
            defaultScale: 2.0,
            makeController: { RedactionTransitionController() }
        )

        // 1. Both inspector JSON AND standalone `finalSnapshot.scene.dumpSceneJSON()` must mask the secret even after `isSecure` became false!
        let jsonStr = String(data: result.jsonData, encoding: .utf8) ?? ""
        XCTAssertFalse(jsonStr.contains("TOP_SECRET_42"), "Semantic JSON leaked previously-secure secret value")
        let standaloneDump = result.finalSnapshot.scene.dumpSceneJSON()
        XCTAssertFalse(standaloneDump.contains("TOP_SECRET_42"), "Standalone dumpSceneJSON() leaked previously-secure secret value")

        // 2. Final screenshot PNG, recorded frame PNGs, AND decoded movie frames must ALL have 0 magenta pixels!
        XCTAssertEqual(countMagentaPixels(in: try loadPNG(at: finalPNG)), 0, "Final screenshot leaked secret pixels")
        for idx in 0..<3 {
            let pngURL = framesDir.appendingPathComponent(String(format: "frame_%05d.png", idx))
            XCTAssertEqual(countMagentaPixels(in: try loadPNG(at: pngURL)), 0, "Recorded PNG #\(idx) leaked secret pixels")
        }
        let movieAsset = AVURLAsset(url: movieURL)
        let gen = AVAssetImageGenerator(asset: movieAsset)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        for idx in 0..<3 {
            let frameImg = try gen.copyCGImage(at: CMTime(value: CMTimeValue(idx), timescale: 30), actualTime: nil)
            XCTAssertEqual(countMagentaPixels(in: frameImg), 0, "Recorded movie frame #\(idx) leaked secret pixels")
        }

        // 3. Coordinate click on empty space must report ok=false & dispatched=false and fail all_actions_succeeded.
        let actionLog = try XCTUnwrap(result.report["actionLog"] as? [[String: Any]])
        let emptyClick = try XCTUnwrap(actionLog.last)
        XCTAssertEqual(emptyClick["ok"] as? Bool, false)
        XCTAssertEqual(emptyClick["dispatched"] as? Bool, false)
        let invariants = try XCTUnwrap(result.report["invariants"] as? [String: Any])
        let checks = try XCTUnwrap(invariants["checks"] as? [[String: Any]])
        let allActionsCheck = try XCTUnwrap(checks.first(where: { ($0["name"] as? String) == "all_actions_succeeded" }))
        XCTAssertEqual(allActionsCheck["passed"] as? Bool, false)
        XCTAssertFalse(result.allInvariantsPassed)

        // 4. Movie-only recording must report exact `totalFrames == 2` (not 0!).
        let movieOnlyURL = tmpDir.appendingPathComponent("movie_only.mov")
        let movieOnlyActions = try String(data: JSONSerialization.data(withJSONObject: [
            ["op": "record", "frames": 2, "fps": 30, "output": movieOnlyURL.path]
        ]), encoding: .utf8)!
        let movieOnlyRes = try ZeroKitAgentInspect.inspect(
            arguments: ["test", "--agent-inspect", "--actions", movieOnlyActions],
            defaultSize: CGSize(width: 340, height: 280),
            defaultScale: 2.0,
            makeController: { RedactionTransitionController() }
        )
        let movieOnlyLog = try XCTUnwrap(movieOnlyRes.report["actionLog"] as? [[String: Any]])
        XCTAssertEqual(movieOnlyLog.first?["totalFrames"] as? Int, 2)

        // 5. Output path collision between `--screenshot` and `record` movie output must fail cleanly
        //    AND preserve any pre-existing file at that path untouched.
        let collidingURL = tmpDir.appendingPathComponent("collide.mov")
        let sentinelBytes = Data("EXISTING_RECORDING_DO_NOT_OVERWRITE".utf8)
        try sentinelBytes.write(to: collidingURL)
        let collideActions = try String(data: JSONSerialization.data(withJSONObject: [
            ["op": "record", "frames": 2, "fps": 30, "output": collidingURL.path]
        ]), encoding: .utf8)!
        let collideRes = try ZeroKitAgentInspect.inspect(
            arguments: ["test", "--agent-inspect", "--screenshot", collidingURL.path, "--actions", collideActions],
            defaultSize: CGSize(width: 340, height: 280),
            defaultScale: 2.0,
            makeController: { RedactionTransitionController() }
        )
        let collideLog = try XCTUnwrap(collideRes.report["actionLog"] as? [[String: Any]])
        XCTAssertEqual(collideLog.first?["ok"] as? Bool, false)
        XCTAssertEqual(collideLog.first?["reason"] as? String, "outputPathCollisionWithScreenshot")
        XCTAssertFalse(collideRes.allInvariantsPassed)
        XCTAssertEqual(try Data(contentsOf: collidingURL), sentinelBytes, "Colliding screenshot must NOT overwrite existing file")
    }

    // MARK: - 6. Fractional Sliver, Rotated Suppressed & Transitive Alias Redaction

    @MainActor
    func testOutwardRoundedSliverAndRotatedSuppressedRedaction() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pool = try CompositorSharedResources.makeIsolated(for: device)
        let comp = try Compositor(resources: pool)

        for scale: Float in [1.0, 2.0, 3.0] {
            let ctx = RenderContext(atlas: pool.atlas)
            ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: scale, isLightMode: false, time: 0)
            ctx.backdrop.style = .solid
            ctx.backdrop.baseColor = SIMD4<Float>(0.08, 0.08, 0.1, 1)
            let sliver = CGRect(x: 19.3, y: 24.7, width: 41.4, height: 1.2)
            ctx.addRect(sliver, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
            ctx.registerHit(HitRegion(id: "sliver_sec", rectPt: sliver, zOrder: 10, role: .textField, label: "Secret", isSecure: true))
            let scene = ctx.finishScene()
            let (rawImg, _) = try comp.encodeOffscreen(scene: scene)
            XCTAssertGreaterThan(countMagentaPixels(in: rawImg), 0)
            let redacted = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawImg, scene: scene, scaleOverride: CGFloat(scale))
            XCTAssertEqual(countMagentaPixels(in: redacted), 0, "Fractional sliver leaked magenta at scale \(scale)")
        }

        var registry = ZeroKitSensitivityRegistry()
        let baseRect = CGRect(x: 60, y: 60, width: 120, height: 36)

        let ctx1 = RenderContext(atlas: pool.atlas)
        ctx1.beginFrame(viewportPt: CGSize(width: 260, height: 220), scale: 2.0, isLightMode: false, time: 0)
        ctx1.registerHit(HitRegion(id: "rot_secret", actionID: "rot_action", rectPt: baseRect, zOrder: 10, role: .textField, label: "Token", isSecure: true))
        registry.record(scene: ctx1.finishScene())

        let ctx2 = RenderContext(atlas: pool.atlas)
        ctx2.beginFrame(viewportPt: CGSize(width: 260, height: 220), scale: 2.0, isLightMode: false, time: 1)
        ctx2.backdrop.style = .solid
        ctx2.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        ctx2.withClip(CGRect(x: 40, y: 40, width: 180, height: 140)) {
            ctx2.withTransform(offsetPt: CGPoint(x: 10, y: 20), pivotPt: CGPoint(x: 120, y: 78), angleRad: 0.55) {
                ctx2.addRect(baseRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                ctx2.withHitsDisabled {
                    ctx2.registerHit(HitRegion(id: "rot_secret", actionID: "rot_action", rectPt: baseRect, zOrder: 10, role: .textField, label: "Token", isSecure: false))
                }
            }
        }
        let scene2 = ctx2.finishScene()
        XCTAssertTrue(scene2.hitRegions.isEmpty)
        XCTAssertEqual(scene2.suppressedHitRegions.count, 1)
        let (rawRot, _) = try comp.encodeOffscreen(scene: scene2)
        XCTAssertGreaterThan(countMagentaPixels(in: rawRot), 0)
        let redactedRot = try ZeroKitAgentInspect.redactScreenshotIfNeeded(
            rawRot,
            scene: scene2,
            sensitivityRegistry: registry,
            scaleOverride: 2.0
        )
        XCTAssertEqual(countMagentaPixels(in: redactedRot), 0)

        // Nested cancelling rotations (+0.5 then -0.5 rad) with an inner local clip and a narrower
        // outer screen clip that cuts right through the magenta rect: final bodyAngleRad == 0,
        // yet localClipRectPt is retained, so conservativeRedactionRectPt must still mask every pixel!
        let ctx3 = RenderContext(atlas: pool.atlas)
        ctx3.beginFrame(viewportPt: CGSize(width: 260, height: 220), scale: 2.0, isLightMode: false, time: 2)
        ctx3.backdrop.style = .solid
        ctx3.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        let nestedRect = CGRect(x: 60, y: 80, width: 120, height: 40)
        ctx3.withClip(CGRect(x: 60, y: 80, width: 40, height: 40)) { // narrower outer clip cutting right through nestedRect!
            ctx3.withTransform(offsetPt: .zero, pivotPt: CGPoint(x: 120, y: 100), angleRad: -0.5) {
                ctx3.withTransform(offsetPt: .zero, pivotPt: CGPoint(x: 120, y: 100), angleRad: 0.5) {
                    ctx3.withClip(CGRect(x: 50, y: 70, width: 140, height: 60)) {
                        ctx3.addRect(nestedRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                        ctx3.registerHit(HitRegion(id: "nested_sec", rectPt: nestedRect, zOrder: 10, role: .textField, label: "Nested", isSecure: true))
                    }
                }
            }
        }
        let scene3 = ctx3.finishScene()
        let nestedHit = try XCTUnwrap(scene3.hitRegions.first)
        XCTAssertLessThan(abs(nestedHit.bodyAngleRad), 1e-4, "Rotations should cancel to ~0 rad")
        XCTAssertNotNil(nestedHit.localClipRectPt, "Inner clip must be retained in local space")
        let (rawNested, _) = try comp.encodeOffscreen(scene: scene3)
        XCTAssertGreaterThan(countMagentaPixels(in: rawNested), 0)
        let redactedNested = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawNested, scene: scene3, scaleOverride: 2.0)
        XCTAssertEqual(countMagentaPixels(in: redactedNested), 0, "Nested cancelling rotations leaked magenta pixels")

        // Intermediate narrow clip BETWEEN outer (-0.5 rad) and inner (+0.5 rad) rigid bodies:
        // GPU preserves the inner wide local clip and discards the intermediate clip, so the entire
        // magenta field renders — conservativeRedactionRectPt must compute unclipped rectPt bounds!
        let ctx4 = RenderContext(atlas: pool.atlas)
        ctx4.beginFrame(viewportPt: CGSize(width: 260, height: 220), scale: 2.0, isLightMode: false, time: 3)
        ctx4.backdrop.style = .solid
        ctx4.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        let interRect = CGRect(x: 60, y: 80, width: 120, height: 40)
        ctx4.withTransform(offsetPt: .zero, pivotPt: CGPoint(x: 120, y: 100), angleRad: -0.5) {
            ctx4.withClip(CGRect(x: 60, y: 80, width: 40, height: 40)) { // narrow intermediate clip (1/3 width)!
                ctx4.withTransform(offsetPt: .zero, pivotPt: CGPoint(x: 120, y: 100), angleRad: 0.5) {
                    ctx4.withClip(CGRect(x: 50, y: 70, width: 140, height: 60)) { // wide inner clip covering full field
                        ctx4.addRect(interRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                        ctx4.registerHit(HitRegion(id: "inter_sec", rectPt: interRect, zOrder: 10, role: .textField, label: "Inter", isSecure: true))
                    }
                }
            }
        }
        let scene4 = ctx4.finishScene()
        let (rawInter, _) = try comp.encodeOffscreen(scene: scene4)
        XCTAssertGreaterThan(countMagentaPixels(in: rawInter), 0)
        let redactedInter = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawInter, scene: scene4, scaleOverride: 2.0)
        XCTAssertEqual(countMagentaPixels(in: redactedInter), 0, "Intermediate clip between nested rotations leaked magenta pixels")

        // Default-argument public redactScreenshotIfNeeded(image, scene:) must ALSO mask unflagged aliases sharing actionID!
        let ctxAlias = RenderContext(atlas: pool.atlas)
        ctxAlias.beginFrame(viewportPt: CGSize(width: 220, height: 140), scale: 2.0, isLightMode: false, time: 0)
        ctxAlias.backdrop.style = .solid
        ctxAlias.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        let origR = CGRect(x: 20, y: 20, width: 160, height: 32)
        let aliasR = CGRect(x: 20, y: 72, width: 160, height: 32)
        ctxAlias.addRect(origR, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
        ctxAlias.addRect(aliasR, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
        ctxAlias.registerHit(HitRegion(id: "sec_orig", actionID: "shared_tok", rectPt: origR, zOrder: 10, role: .textField, label: "Orig", isSecure: true))
        ctxAlias.registerHit(HitRegion(id: "sec_alias", actionID: "shared_tok", rectPt: aliasR, zOrder: 10, role: .textField, label: "Alias", isSecure: false))
        let aliasScene = ctxAlias.finishScene()
        let (rawAliasImg, _) = try comp.encodeOffscreen(scene: aliasScene)
        XCTAssertGreaterThan(countMagentaPixels(in: rawAliasImg), 0)
        let redactedAliasDefault = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawAliasImg, scene: aliasScene)
        XCTAssertEqual(countMagentaPixels(in: redactedAliasDefault), 0, "Default redactScreenshotIfNeeded leaked unflagged alias pixels")

        // Nested scales (0.02 -> 0.02 -> 2500 == 1.0 net scale around a common pivot):
        // intermediate scale 0.0004 must NOT permanently collapse hit-region bodyScale to 0!
        let ctxScale = RenderContext(atlas: pool.atlas)
        ctxScale.beginFrame(viewportPt: CGSize(width: 240, height: 180), scale: 2.0, isLightMode: false, time: 0)
        ctxScale.backdrop.style = .solid
        ctxScale.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        let scaleRect = CGRect(x: 60, y: 60, width: 120, height: 48)
        let pivot = CGPoint(x: 120, y: 84)
        ctxScale.withTransform(offsetPt: .zero, pivotPt: pivot, angleRad: 0, scale: 2500) {
            ctxScale.withTransform(offsetPt: .zero, pivotPt: pivot, angleRad: 0, scale: 0.02) {
                ctxScale.withTransform(offsetPt: .zero, pivotPt: pivot, angleRad: 0, scale: 0.02) {
                    ctxScale.addRect(scaleRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                    ctxScale.registerHit(HitRegion(id: "nested_scale_sec", rectPt: scaleRect, zOrder: 10, role: .textField, label: "Scaled", isSecure: true))
                }
            }
        }
        let scaleScene = ctxScale.finishScene()
        let (rawScaleImg, _) = try comp.encodeOffscreen(scene: scaleScene)
        XCTAssertGreaterThan(countMagentaPixels(in: rawScaleImg), 0)
        let redactedScaleImg = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawScaleImg, scene: scaleScene, scaleOverride: 2.0)
        XCTAssertEqual(countMagentaPixels(in: redactedScaleImg), 0, "Nested 0.02 * 0.02 * 2500 scale leaked magenta pixels")

        // Nested sub-threshold scales (0.03 * 0.03 = 0.0009 <= 0.001) on a huge primitive:
        // bodyScale collapses to 0 for hit-testing, while GPU still rasterizes a 36x36pt magenta rect —
        // rawBodyScale must keep redaction intact with 0 leaked magenta pixels!
        let ctxTiny = RenderContext(atlas: pool.atlas)
        ctxTiny.beginFrame(viewportPt: CGSize(width: 240, height: 180), scale: 2.0, isLightMode: false, time: 0)
        ctxTiny.backdrop.style = .solid
        ctxTiny.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        let hugeRect = CGRect(x: -19880, y: -19916, width: 40000, height: 40000)
        ctxTiny.withTransform(offsetPt: .zero, pivotPt: pivot, angleRad: 0, scale: 0.03) {
            ctxTiny.withTransform(offsetPt: .zero, pivotPt: pivot, angleRad: 0, scale: 0.03) {
                ctxTiny.addRect(hugeRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                ctxTiny.registerHit(HitRegion(id: "tiny_large_sec", rectPt: hugeRect, zOrder: 10, role: .textField, label: "TinyLarge", isSecure: true))
            }
        }
        let tinyScene = ctxTiny.finishScene()
        let tinyHit = try XCTUnwrap(tinyScene.hitRegions.first)
        XCTAssertEqual(tinyHit.bodyScale, 0.0, accuracy: 1e-6)
        XCTAssertGreaterThan(tinyHit.rawBodyScale, 0.0005)
        let (rawTinyImg, _) = try comp.encodeOffscreen(scene: tinyScene)
        XCTAssertGreaterThan(countMagentaPixels(in: rawTinyImg), 0, "GPU should rasterize 40000 * 0.0009 = 36pt rect")
        let redactedTinyImg = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawTinyImg, scene: tinyScene, scaleOverride: 2.0)
        XCTAssertEqual(countMagentaPixels(in: redactedTinyImg), 0, "Sub-threshold 0.03 * 0.03 huge rect leaked magenta pixels")

        // Near-1.0 composed scale (0.50004 * 2.0 = 1.00008, within 1e-4 but > 1e-5 Metal threshold)
        // around a far pivot x=100000 shifts an x=40 edge by ~8pt — CPU redaction bounds must apply
        // the exact same scale threshold so 0 pixels leak!
        let ctxNearOne = RenderContext(atlas: pool.atlas)
        ctxNearOne.beginFrame(viewportPt: CGSize(width: 240, height: 140), scale: 2.0, isLightMode: false, time: 0)
        ctxNearOne.backdrop.style = .solid
        ctxNearOne.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        let farPivot = CGPoint(x: 100_000, y: 70)
        let nearOneRect = CGRect(x: 40, y: 40, width: 100, height: 40)
        ctxNearOne.withTransform(offsetPt: .zero, pivotPt: farPivot, angleRad: 0, scale: 2.0) {
            ctxNearOne.withTransform(offsetPt: .zero, pivotPt: farPivot, angleRad: 0, scale: 0.50004) {
                ctxNearOne.addRect(nearOneRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                ctxNearOne.registerHit(HitRegion(id: "near_one_sec", rectPt: nearOneRect, zOrder: 10, role: .textField, label: "NearOne", isSecure: true))
            }
        }
        let nearOneScene = ctxNearOne.finishScene()
        let nearOneHit = try XCTUnwrap(nearOneScene.hitRegions.first)
        // Verify hit-testing, center, and visible click target all agree with the ~8pt GPU shift (x=40 -> x=32)!
        XCTAssertLessThan(nearOneHit.screenCenterPt.x, nearOneRect.midX - 5.0)
        XCTAssertTrue(nearOneHit.containsScreenPoint(nearOneHit.screenCenterPt))
        XCTAssertFalse(nearOneHit.containsScreenPoint(CGPoint(x: nearOneRect.maxX - 2.0, y: nearOneRect.midY)))
        let nearOneTarget = try XCTUnwrap(RenderScene.visibleClickPoint(for: nearOneHit, in: nearOneScene.viewportPt))
        XCTAssertLessThan(nearOneTarget.x, nearOneRect.midX - 5.0)
        let (rawNearOne, _) = try comp.encodeOffscreen(scene: nearOneScene)
        XCTAssertGreaterThan(countMagentaPixels(in: rawNearOne), 0)
        let redactedNearOne = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawNearOne, scene: nearOneScene, scaleOverride: 2.0)
        XCTAssertEqual(countMagentaPixels(in: redactedNearOne), 0, "Near-1.0 scale around far pivot leaked magenta pixels")

        // Sub-1e-5 composed scale (0.500004 * 2.0 = 1.000008, <= 1e-5 Metal threshold) around a far pivot
        // x=1_000_000 leaves the Metal primitive stationary — CPU redaction bounds must NOT shift away from
        // the stationary pixels and expose an unredacted strip!
        let ctxSubThreshold = RenderContext(atlas: pool.atlas)
        ctxSubThreshold.beginFrame(viewportPt: CGSize(width: 240, height: 140), scale: 2.0, isLightMode: false, time: 0)
        ctxSubThreshold.backdrop.style = .solid
        ctxSubThreshold.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        let ultraFarPivot = CGPoint(x: 1_000_000, y: 70)
        ctxSubThreshold.withTransform(offsetPt: .zero, pivotPt: ultraFarPivot, angleRad: 0, scale: 2.0) {
            ctxSubThreshold.withTransform(offsetPt: .zero, pivotPt: ultraFarPivot, angleRad: 0, scale: 0.500004) {
                ctxSubThreshold.addRect(nearOneRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                ctxSubThreshold.registerHit(HitRegion(id: "sub_thresh_sec", rectPt: nearOneRect, zOrder: 10, role: .textField, label: "SubThresh", isSecure: true))
            }
        }
        let subThreshScene = ctxSubThreshold.finishScene()
        let (rawSubThresh, _) = try comp.encodeOffscreen(scene: subThreshScene)
        XCTAssertGreaterThan(countMagentaPixels(in: rawSubThresh), 0)
        let redactedSubThresh = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawSubThresh, scene: subThreshScene, scaleOverride: 2.0)
        XCTAssertEqual(countMagentaPixels(in: redactedSubThresh), 0, "Sub-1e-5 scale around far pivot leaked stationary magenta strip")

        // Outer sub-1e-4 rotation (0.00009 rad) paired with outer scale 2.0 + inner scale 0.5 around x=1_000_000:
        // GPU discards the sub-1e-4 rotation so the rect stays stationary; nested HitRegion composition MUST
        // also discard the sub-1e-4 rotation so neither redaction nor hit-testing drifts by ~90pt vertically!
        let ctxSubAngle = RenderContext(atlas: pool.atlas)
        ctxSubAngle.beginFrame(viewportPt: CGSize(width: 240, height: 140), scale: 2.0, isLightMode: false, time: 0)
        ctxSubAngle.backdrop.style = .solid
        ctxSubAngle.backdrop.baseColor = SIMD4<Float>(0.05, 0.06, 0.08, 1)
        ctxSubAngle.withTransform(offsetPt: .zero, pivotPt: ultraFarPivot, angleRad: 0.00009, scale: 2.0) {
            ctxSubAngle.withTransform(offsetPt: .zero, pivotPt: ultraFarPivot, angleRad: 0, scale: 0.5) {
                ctxSubAngle.addRect(nearOneRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                ctxSubAngle.registerHit(HitRegion(id: "sub_angle_sec", rectPt: nearOneRect, zOrder: 10, role: .textField, label: "SubAngle", isSecure: true))
            }
        }
        let subAngleScene = ctxSubAngle.finishScene()
        let subAngleHit = try XCTUnwrap(subAngleScene.hitRegions.first)
        XCTAssertEqual(subAngleHit.bodyAngleRad, 0.0, accuracy: 1e-6)
        XCTAssertEqual(subAngleHit.screenCenterPt.y, nearOneRect.midY, accuracy: 0.5)
        let (rawSubAngle, _) = try comp.encodeOffscreen(scene: subAngleScene)
        XCTAssertGreaterThan(countMagentaPixels(in: rawSubAngle), 0)
        let redactedSubAngle = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawSubAngle, scene: subAngleScene, scaleOverride: 2.0)
        XCTAssertEqual(countMagentaPixels(in: redactedSubAngle), 0, "Nested sub-1e-4 outer angle around far pivot leaked stationary magenta pixels")
    }

    @MainActor
    func testActiveEditorHistoricalSensitivityWithoutHitRegionAndSafeEraNearestAndSceneAdapterPinch() throws {
        // 1. Active editor initially redactInInspector=true, then flips false WITHOUT registering any hit region:
        //    collectActiveSecureRects MUST still redact its rectPt via sensitivityRegistry!
        final class EditorOnlyController: ZeroKitPageController {
            var redactFlag = true
            let editorRect = CGRect(x: 30, y: 50, width: 160, height: 32)
            var activeTextInputContext: ActiveTextInputContext? {
                ActiveTextInputContext(
                    id: "editor_secret",
                    rectPt: editorRect,
                    layout: TextEditorLayout(
                        sourceText: "API_KEY_999",
                        maxWidthPt: 160,
                        role: .regular,
                        fontSizePt: 13,
                        lineHeightPt: 20,
                        lines: [],
                        totalHeightPt: 20
                    ),
                    multiline: false,
                    isSecure: false,
                    redactInInspector: redactFlag
                )
            }
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ctx.backdrop.style = .solid
                ctx.backdrop.baseColor = SIMD4<Float>(0.08, 0.08, 0.1, 1)
                ctx.addRect(editorRect, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                // Intentionally register NO HitRegion!
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
        }
        let editorCtrl = EditorOnlyController()
        let canvas = try ZeroKitCanvasView(frame: CGRect(x: 0, y: 0, width: 240, height: 140))
        canvas.controller = editorCtrl
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0) // records editor_secret as sensitive
        editorCtrl.redactFlag = false // reveal transition!
        let (rawImg, scene2, _) = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        XCTAssertTrue(scene2.hitRegions.isEmpty)
        let extraRects = try ZeroKitAgentInspect.collectActiveSecureRects(
            controller: editorCtrl,
            scene: scene2,
            focusedID: nil,
            sensitivityRegistry: canvas.sensitivityRegistry
        )
        XCTAssertEqual(extraRects, [editorCtrl.editorRect])
        // Standalone redactScreenshotIfNeeded(rawImg, scene: scene2) WITHOUT extraRedactedRectsPt or
        // sensitivityRegistry must STILL redact the active editor via geometry persisted in scene2!
        let redactedStandalone = try ZeroKitAgentInspect.redactScreenshotIfNeeded(rawImg, scene: scene2)
        XCTAssertEqual(countMagentaPixels(in: redactedStandalone), 0)

        // Fail-closed standalone redaction when a secure delegate supplies NO geometry and NO region ID!
        final class UnresolvedSecureDelegate: ZeroKitTextInputDelegate {
            var isSecure: Bool { true }
            var textFieldRectPt: CGRect? { nil }
            var activeTextRegionID: String? { nil }
            func insertText(_ string: String, replacementRange: NSRange) {}
            func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange) {}
            func unmarkText() {}
            func discardMarkedText() {}
            func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
            func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
            func hasMarkedText() -> Bool { false }
            func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
            func firstRectInViewPt(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> CGRect { .zero }
            func characterIndexInViewPt(for pointPt: CGPoint) -> Int { 0 }
            func handleEditorCommand(_ selector: Selector) -> Bool { false }
        }
        final class UnresolvedDelegateCtrl: ZeroKitPageController {
            let del = UnresolvedSecureDelegate()
            var textInputDelegate: ZeroKitTextInputDelegate? { del }
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ctx.backdrop.style = .solid
                ctx.backdrop.baseColor = SIMD4<Float>(0.1, 0.1, 0.12, 1)
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
        }
        let unresCtrl = UnresolvedDelegateCtrl()
        let unresCanvas = try ZeroKitCanvasView(frame: CGRect(x: 0, y: 0, width: 200, height: 120))
        unresCanvas.controller = unresCtrl
        let (unresImg, unresScene, _) = try unresCanvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        XCTAssertTrue(unresScene.hasUnresolvedSensitiveGeometry)
        XCTAssertThrowsError(try ZeroKitAgentInspect.redactScreenshotIfNeeded(unresImg, scene: unresScene))
        // Even with unrelated non-empty extraRedactedRectsPt, unresolved sensitive geometry MUST still fail closed!
        XCTAssertThrowsError(try ZeroKitAgentInspect.redactScreenshotIfNeeded(
            unresImg,
            scene: unresScene,
            extraRedactedRectsPt: [CGRect(x: 0, y: 0, width: 10, height: 10)]
        ))

        // 2. AppleUIEra.nearest must safely handle extreme / non-finite values without trapping.
        XCTAssertEqual(AppleUIEra.nearest(to: 1e30), .era5)
        XCTAssertEqual(AppleUIEra.nearest(to: -1e30), .era0)
        XCTAssertEqual(AppleUIEra.nearest(to: .nan), .era5)

        // 3. ZeroKitMacSceneAdapter synthetic pinch forwards explicit centerPt even before any mouse move!
        final class PinchSceneCtrl: ZeroKitSceneController {
            var lastPinchCenter: CGPoint = .zero
            var totalPinchDelta: Float = 0
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, input: ZeroKitFrameInput) {}
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            func handlePinch(magnificationDelta: Float, centerPt: CGPoint, began: Bool, ended: Bool) {
                lastPinchCenter = centerPt
                if !ended { totalPinchDelta += magnificationDelta }
            }
        }
        let sc = PinchSceneCtrl()
        let adapter = ZeroKitMacSceneControllerAdapter(sc)
        let harness = try TestHarness(controller: adapter, viewportPt: CGSize(width: 400, height: 300))
        let requestedCenter = CGPoint(x: 275, y: 140)
        harness.pinch(magnificationDelta: 0.25, at: requestedCenter, steps: 1)
        XCTAssertEqual(sc.lastPinchCenter, requestedCenter)
        XCTAssertEqual(sc.totalPinchDelta, 0.25, accuracy: 0.001)

        // 4. Delegate-only editor WITHOUT activeTextRegionID that flips isSecure true -> false
        //    AND then introduces a newly-emitted unflagged semantic region (`activeTextRegionID = "revealed_field"`)
        //    MUST remain masked across PNG, decoded movie frames, and full/reading/navigation JSON exports!
        final class RevealDelegate: ZeroKitTextInputDelegate {
            var isSecure = true
            var textFieldRectPt: CGRect? = CGRect(x: 30, y: 70, width: 160, height: 36)
            var activeTextRegionID: String? { isSecure ? nil : "revealed_field" }
            var typed = ""
            func insertText(_ string: String, replacementRange: NSRange) { typed += string }
            func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange) {}
            func unmarkText() {}
            func discardMarkedText() {}
            func selectedRange() -> NSRange { NSRange(location: typed.utf16.count, length: 0) }
            func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
            func hasMarkedText() -> Bool { false }
            func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
            func firstRectInViewPt(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> CGRect { textFieldRectPt ?? .zero }
            func characterIndexInViewPt(for pointPt: CGPoint) -> Int { 0 }
            func handleEditorCommand(_ selector: Selector) -> Bool { false }
        }
        final class DelegateOnlyController: ZeroKitPageController {
            let del = RevealDelegate()
            var textInputDelegate: ZeroKitTextInputDelegate? { del }
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ctx.backdrop.style = .solid
                ctx.backdrop.baseColor = SIMD4<Float>(0.08, 0.08, 0.1, 1)
                let btn = CGRect(x: 20, y: 16, width: 100, height: 32)
                ctx.addRect(btn, radiusPt: 6, fill: SIMD4<Float>(0.2, 0.5, 0.9, 1))
                ctx.registerHit(HitRegion(id: "btn_reveal", rectPt: btn, zOrder: 10, role: .button, label: "Reveal"))
                if let r = del.textFieldRectPt {
                    ctx.addRect(r, radiusPt: 0, fill: SIMD4<Float>(1, 0, 1, 1))
                    if !del.isSecure {
                        // Newly emitted unflagged region after reveal: historical delegate identity MUST propagate to it!
                        ctx.registerHit(HitRegion(
                            id: "revealed_field",
                            rectPt: r,
                            zOrder: 10,
                            role: .textField,
                            label: "REVEALED_LABEL_99",
                            value: "REVEALED_PLAINTEXT_99",
                            isSecure: false
                        ))
                    }
                }
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                if id == "btn_reveal" { del.isSecure = false }
            }
        }
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zk-del-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let delMovie = tmpDir.appendingPathComponent("del.mov")
        let delPNG = tmpDir.appendingPathComponent("del.png")
        let delActions = try String(data: JSONSerialization.data(withJSONObject: [
            ["op": "click", "id": "btn_reveal"],
            ["op": "type", "text": "DELEGATE_SECRET_XYZ"],
            ["op": "record", "frames": 2, "fps": 30, "output": delMovie.path],
        ]), encoding: .utf8)!
        for viewMode in ["full", "reading", "navigation"] {
            let delRes = try ZeroKitAgentInspect.inspect(
                arguments: [
                    "test", "--agent-inspect",
                    "--view", viewMode,
                    "--screenshot", delPNG.path,
                    "--actions", delActions
                ],
                defaultSize: CGSize(width: 240, height: 140),
                defaultScale: 2.0,
                makeController: { DelegateOnlyController() }
            )
            let delJSON = String(data: delRes.jsonData, encoding: .utf8) ?? ""
            XCTAssertFalse(delJSON.contains("DELEGATE_SECRET_XYZ"), "Delegate-only reveal leaked typed text in \(viewMode) JSON")
            XCTAssertFalse(delJSON.contains("REVEALED_PLAINTEXT_99"), "Delegate-only reveal leaked newly emitted region value in \(viewMode) JSON")
            XCTAssertFalse(delJSON.contains("REVEALED_LABEL_99"), "Delegate-only reveal leaked newly emitted region label in \(viewMode) JSON")
        }
        XCTAssertEqual(countMagentaPixels(in: try loadPNG(at: delPNG)), 0, "Delegate-only reveal leaked pixels in PNG")
        let delGen = AVAssetImageGenerator(asset: AVURLAsset(url: delMovie))
        delGen.requestedTimeToleranceBefore = .zero
        delGen.requestedTimeToleranceAfter = .zero
        let delFrame0 = try delGen.copyCGImage(at: CMTime(value: 0, timescale: 30), actualTime: nil)
        XCTAssertEqual(countMagentaPixels(in: delFrame0), 0, "Delegate-only reveal leaked pixels in movie")

        // 5. Core dumpSceneJSON masks aliased sensitive regions AND labels.
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pool = try CompositorSharedResources.makeIsolated(for: device)
        let dumpCtx = RenderContext(atlas: pool.atlas)
        dumpCtx.beginFrame(viewportPt: CGSize(width: 200, height: 120), scale: 2.0, isLightMode: false, time: 0)
        dumpCtx.registerHit(HitRegion(id: "sec_orig", actionID: "shared_tok", rectPt: CGRect(x: 10, y: 10, width: 60, height: 24), zOrder: 10, label: "SecretLabel123", value: "VAL_A", isSecure: true))
        dumpCtx.registerHit(HitRegion(id: "sec_alias", actionID: "shared_tok", rectPt: CGRect(x: 10, y: 40, width: 60, height: 24), zOrder: 10, label: "AliasLabel456", value: "VAL_B", isSecure: false))
        let dumped = dumpCtx.finishScene().dumpSceneJSON()
        XCTAssertFalse(dumped.contains("SecretLabel123"))
        XCTAssertFalse(dumped.contains("VAL_A"))
        XCTAssertFalse(dumped.contains("AliasLabel456"))
        XCTAssertFalse(dumped.contains("VAL_B"))

        // 6. Delegate with isSecure==false & activeTextRegionID==nil editing a controller-focused
        //    `redactInInspector: true` region (without canvas-level focus) MUST redact typed text in JSON!
        final class NonSecureFocusedDelegate: ZeroKitTextInputDelegate {
            var isSecure: Bool { false }
            var textFieldRectPt: CGRect? = CGRect(x: 20, y: 40, width: 160, height: 32)
            var activeTextRegionID: String? { nil }
            var typed = ""
            func insertText(_ string: String, replacementRange: NSRange) { typed += string }
            func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange) {}
            func unmarkText() {}
            func discardMarkedText() {}
            func selectedRange() -> NSRange { NSRange(location: typed.utf16.count, length: 0) }
            func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
            func hasMarkedText() -> Bool { false }
            func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
            func firstRectInViewPt(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> CGRect { textFieldRectPt ?? .zero }
            func characterIndexInViewPt(for pointPt: CGPoint) -> Int { 0 }
            func handleEditorCommand(_ selector: Selector) -> Bool { false }
        }
        final class FocusedRedactController: ZeroKitPageController {
            let del = NonSecureFocusedDelegate()
            var textInputDelegate: ZeroKitTextInputDelegate? { del }
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ctx.backdrop.style = .solid
                ctx.backdrop.baseColor = SIMD4<Float>(0.08, 0.08, 0.1, 1)
                let r = CGRect(x: 20, y: 40, width: 160, height: 32)
                ctx.addRect(r, radiusPt: 4, fill: SIMD4<Float>(0.2, 0.2, 0.3, 1))
                ctx.registerHit(HitRegion(
                    id: "api_key_field",
                    rectPt: r,
                    zOrder: 10,
                    role: .textField,
                    label: "API Key",
                    value: del.typed,
                    isFocused: true,
                    isSecure: false,
                    redactInInspector: true
                ))
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
        }
        let typeActions = try String(data: JSONSerialization.data(withJSONObject: [
            ["op": "type", "text": "SAMPLE_MASKED_888"]
        ]), encoding: .utf8)!
        let focusedRes = try ZeroKitAgentInspect.inspect(
            arguments: ["test", "--agent-inspect", "--actions", typeActions],
            defaultSize: CGSize(width: 240, height: 120),
            defaultScale: 2.0,
            makeController: { FocusedRedactController() }
        )
        let focusedJSON = String(data: focusedRes.jsonData, encoding: .utf8) ?? ""
        XCTAssertFalse(focusedJSON.contains("SAMPLE_MASKED_888"), "Delegate typing into controller-focused redactInInspector field leaked into JSON")
    }

    func testSensitivityRegistryTransitiveAliasClosureAcrossActiveAndSuppressedRegions() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pool = try CompositorSharedResources.makeIsolated(for: device)
        let ctx = RenderContext(atlas: pool.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 200, height: 200), scale: 2.0, isLightMode: false, time: 0)
        ctx.withHitsDisabled {
            ctx.registerHit(HitRegion(id: "idA", actionID: "alias_AB", rectPt: CGRect(x: 10, y: 10, width: 40, height: 20), zOrder: 10, isSecure: true))
            ctx.registerHit(HitRegion(id: "alias_BC", actionID: "idC_leaf", rectPt: CGRect(x: 10, y: 70, width: 40, height: 20), zOrder: 10, isSecure: false))
        }
        ctx.registerHit(HitRegion(id: "alias_AB", actionID: "alias_BC", rectPt: CGRect(x: 10, y: 40, width: 40, height: 20), zOrder: 10, isSecure: false))
        let scene = ctx.finishScene()

        var reg = ZeroKitSensitivityRegistry()
        reg.record(scene: scene)

        XCTAssertTrue(reg.isIDSensitive("idA", in: scene))
        XCTAssertTrue(reg.isIDSensitive("alias_AB", in: scene))
        XCTAssertTrue(reg.isIDSensitive("alias_BC", in: scene))
        XCTAssertTrue(reg.isIDSensitive("idC_leaf", in: scene))
        XCTAssertFalse(reg.isIDSensitive("unrelated_id", in: scene))
    }

    // MARK: - 7. CLI Subcommands (`perf`, `init --template menubar --remote`, `build`, `ios`)

    func testCLISubcommandsPerfInitBuildAndIOS() throws {
        let fm = FileManager.default
        let productsDir = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let cliBin = productsDir.appendingPathComponent("zerokit")
        try XCTSkipUnless(fm.isExecutableFile(atPath: cliBin.path), "zerokit CLI binary not present alongside test bundle")

        func runCLI(_ args: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
            let p = Process()
            p.executableURL = cliBin
            p.arguments = args
            let outPipe = Pipe()
            let errPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = errPipe
            try p.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (
                p.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        }

        // 1. `zerokit perf` runs live Metal scenario benchmark and rejects out-of-range `--frames`.
        let perfOK = try runCLI(["perf", "--scenario", "cards", "--frames", "5", "--json"])
        XCTAssertEqual(perfOK.status, 0, "zerokit perf failed: \(perfOK.stderr)")
        let perfJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(perfOK.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(perfJSON["passed"] as? Bool, true)
        let scenarios = try XCTUnwrap(perfJSON["scenarios"] as? [[String: Any]])
        XCTAssertEqual(scenarios.first?["scenario"] as? String, "cards")
        let perfBad = try runCLI(["perf", "--frames", "1"])
        XCTAssertNotEqual(perfBad.status, 0)

        // 2. `zerokit init --template menubar --remote --ref main` scaffolds remote branch + menubar app,
        //    `--block settings --remote --ref v2.0.1` pins tag, and unsafe path traversal names are rejected.
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("zk-cli-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }
        let barDir = tmpDir.appendingPathComponent("MyBar", isDirectory: true)
        let initOK = try runCLI(["init", "MyBar", barDir.path, "--template", "menubar", "--remote", "--ref", "main"])
        XCTAssertEqual(initOK.status, 0, "zerokit init --template menubar failed: \(initOK.stderr)")
        let pkgSwift = try String(contentsOf: barDir.appendingPathComponent("Package.swift"), encoding: .utf8)
        XCTAssertTrue(pkgSwift.contains("branch: \"main\""), "Expected remote branch main in Package.swift:\n\(pkgSwift)")
        let mainSwift = try String(contentsOf: barDir.appendingPathComponent("Sources/MyBar/MyBarApp.swift"), encoding: .utf8)
        XCTAssertTrue(mainSwift.contains("NSStatusBar"))

        let tagDir = tmpDir.appendingPathComponent("MyTagApp", isDirectory: true)
        let initTag = try runCLI(["init", "MyTagApp", tagDir.path, "--block", "settings", "--remote", "--ref", "v2.2.0"])
        XCTAssertEqual(initTag.status, 0, "zerokit init --remote --ref v2.2.0 failed: \(initTag.stderr)")
        let tagPkg = try String(contentsOf: tagDir.appendingPathComponent("Package.swift"), encoding: .utf8)
        XCTAssertTrue(tagPkg.contains("2.2.0"), "Expected semver 2.2.0 in Package.swift:\n\(tagPkg)")
        let v2Dir = tmpDir.appendingPathComponent("OldV21", isDirectory: true)
        let initV21 = try runCLI(["init", "OldV21", v2Dir.path, "--block", "settings", "--remote", "--ref", "v2.1.0"])
        XCTAssertNotEqual(initV21.status, 0, "v2.2 CLI must reject incompatible v2.1.0 remote ref before writing files")
        XCTAssertFalse(fm.fileExists(atPath: v2Dir.path), "Rejected remote ref must not create destination directory")
        let initOldRef = try runCLI(["init", "MyOldApp", tmpDir.appendingPathComponent("Old").path, "--block", "settings", "--remote", "--ref", "v2.0.1"])
        XCTAssertNotEqual(initOldRef.status, 0)

        let initBadName = try runCLI(["init", "../InvalidApp", tmpDir.appendingPathComponent("Bad").path])
        XCTAssertNotEqual(initBadName.status, 0)

        // 3. `zerokit build` rejects unsafe single-component `--name` traversal and unknown flags.
        let buildBad = try runCLI(["build", barDir.path, "--name", "../BadName"])
        XCTAssertNotEqual(buildBad.status, 0)

        // 4. `zerokit ios doctor --json` succeeds with structured JSON; unknown subcommand fails.
        let iosDoc = try runCLI(["ios", "doctor", "--json"])
        XCTAssertEqual(iosDoc.status, 0, "zerokit ios doctor failed: \(iosDoc.stderr)")
        let iosJSON = try JSONSerialization.jsonObject(with: Data(iosDoc.stdout.utf8))
        XCTAssertNotNil(iosJSON)
        let iosBad = try runCLI(["ios", "not-a-subcommand"])
        XCTAssertNotEqual(iosBad.status, 0)
    }

    // MARK: - 11. Astra Audit Regressions (Time Machine Icon Morph, Sharp Scene + After-Glass Pocket, Large Uniforms, GlassEffectContainer & Outer Backdrop Lock)

    @MainActor
    func testTimeMachineIconMorphInversionAndOuterBackdropLock() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pool = try CompositorSharedResources.makeIsolated(for: device, shaderOverride: ShowcaseShaderSource.libraryOverride)
        let comp = try Compositor(resources: pool)

        func makeSolidTex(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 16, height: 16, mipmapped: false)
            desc.usage = [.shaderRead]
            let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
            var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
            for i in stride(from: 0, to: pixels.count, by: 4) {
                pixels[i] = r; pixels[i + 1] = g; pixels[i + 2] = b; pixels[i + 3] = a
            }
            tex.replace(region: MTLRegionMake2D(0, 0, 16, 16), mipmapLevel: 0, withBytes: pixels, bytesPerRow: 16 * 4)
            return tex
        }

        let redTex = try makeSolidTex(r: 235, g: 30, b: 30)
        let blueTex = try makeSolidTex(r: 30, g: 40, b: 235)
        let blackTex = try makeSolidTex(r: 10, g: 10, b: 10)

        func sampleCenterRGB(_ img: CGImage) -> (r: Int, g: Int, b: Int) {
            let w = img.width, h = img.height
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            rgba.withUnsafeMutableBytes { buf in
                if let base = buf.baseAddress,
                   let cg = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    cg.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            let off = ((h / 2) * w + (w / 2)) * 4
            return (Int(rgba[off]), Int(rgba[off + 1]), Int(rgba[off + 2]))
        }

        func renderMorph(_ t: Float) throws -> (r: Int, g: Int, b: Int) {
            let ctx = RenderContext(atlas: pool.atlas)
            ctx.beginFrame(viewportPt: CGSize(width: 120, height: 120), scale: 1.0, isLightMode: false, time: 0)
            ctx.backdrop.style = .solid
            ctx.backdrop.baseColor = SIMD4<Float>(0, 0, 0, 1)
            ctx.addMorphingIconSprite(CGRect(x: 20, y: 20, width: 80, height: 80), textureA: redTex, textureB: blueTex, morphT: t, layer: .overlay)
            let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
            return sampleCenterRGB(img)
        }

        let px0 = try renderMorph(0.0)
        let pxMid = try renderMorph(0.5)
        let px1 = try renderMorph(1.0)
        XCTAssertGreaterThan(px0.r, 180, "morphT=0 must sample texture A (red), got \(px0)")
        XCTAssertLessThan(px0.b, 80, "morphT=0 must stay red, got \(px0)")
        XCTAssertGreaterThan(pxMid.r, 60, "morphT=0.5 must blend texture A and B, got \(pxMid)")
        XCTAssertGreaterThan(pxMid.b, 60, "morphT=0.5 must blend texture A and B, got \(pxMid)")
        XCTAssertGreaterThan(px1.b, 180, "morphT=1 must sample texture B (blue), got \(px1)")
        XCTAssertLessThan(px1.r, 80, "morphT=1 must stay blue, got \(px1)")

        // Selected 1984 1-bit icon inversion must invert dark icon pixels to bright white!
        let invCtx = RenderContext(atlas: pool.atlas)
        invCtx.beginFrame(viewportPt: CGSize(width: 120, height: 120), scale: 1.0, isLightMode: false, time: 0)
        invCtx.backdrop.style = .solid
        invCtx.backdrop.baseColor = SIMD4<Float>(0, 0, 0, 1)
        invCtx.addShowcaseIconSprite(CGRect(x: 20, y: 20, width: 80, height: 80), texture: blackTex, invert1Bit: true, layer: .overlay)
        let (invImg, _) = try comp.encodeOffscreen(scene: invCtx.finishScene())
        let invPx = sampleCenterRGB(invImg)
        XCTAssertGreaterThan(invPx.r, 200, "invert1Bit must invert black icon to white, got \(invPx)")

        // Time Machine modern outer-backdrop lock must survive finishScene() post-emit hooks!
        let lockCtx = RenderContext(atlas: pool.atlas)
        lockCtx.beginFrame(viewportPt: CGSize(width: 320, height: 240), scale: 1.0, isLightMode: false, time: 0, eraProgress: 0.0, eraTimeline: .macOS)
        lockCtx.lockModernOuterBackdrop = true
        lockCtx.backdropAuxParams.x = 0.0
        let lockedScene = lockCtx.finishScene()
        XCTAssertEqual(lockedScene.backdrop.pad0, 0.0, accuracy: 1e-5, "lockModernOuterBackdrop must keep retro backdrop param at 0 through finishScene()")
    }

    @MainActor
    func testAfterGlassPocketPreservesSharpSceneTextureLargeUniformsAndMorphTint() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pool = try CompositorSharedResources.makeIsolated(for: device)
        let comp = try Compositor(resources: pool)

        // Custom quad shader that samples `sceneTex` at slot 11 and scales brightness by a large (>4096 B) uniform table!
        let msl = ZeroKitShaderSource.sharedHeaderAndMath + "\n" + #"""
        struct ProbeOut {
            float4 position [[position]];
            float2 sampleUV;
        };
        vertex ProbeOut sharpProbeVertex(
            uint vid [[vertex_id]],
            uint iid [[instance_id]],
            const device TexturedQuadInstance* instances [[buffer(0)]],
            constant UIFrameUniforms& frame [[buffer(1)]]
        ) {
            constexpr float2 kC[6] = {
                float2(0,0), float2(1,0), float2(0,1),
                float2(1,0), float2(1,1), float2(0,1)
            };
            TexturedQuadInstance inst = instances[iid];
            float2 px = inst.rect.xy + kC[vid] * inst.rect.zw;
            float2 res = max(frame.resolution, float2(1.0));
            ProbeOut out;
            out.position = float4(zkScreenPxToTargetNDC(px, res, frame), 0.0, 1.0);
            out.sampleUV = (px / res) * frame.uvScale;
            return out;
        }
        fragment float4 sharpProbeFragment(
            ProbeOut in [[stage_in]],
            constant float4* bigLUT [[buffer(0)]],
            texture2d<float> sceneTex [[texture(11)]]
        ) {
            constexpr sampler s(address::clamp_to_edge, filter::nearest);
            float3 sc = sceneTex.sample(s, in.sampleUV).rgb;
            return float4(saturate(sc * bigLUT[300].rgb), 1.0);
        }
        """#
        let lib = try device.makeLibrary(source: msl, options: nil)
        let probePipeline = CustomQuadPipeline(
            label: "Test.SharpSceneProbe",
            vertexFunction: "sharpProbeVertex",
            fragmentFunction: "sharpProbeFragment",
            libraryProvider: { _ in lib }
        )

        var bigLUT = [SIMD4<Float>](repeating: SIMD4<Float>(0, 0, 0, 1), count: 384) // 6,144 B > 4,096 B!
        bigLUT[300] = SIMD4<Float>(1, 0, 0, 1) // Non-identity red channel mask proves probe drew AND read >4096 B buffer!
        let lutBytes = bigLUT.withUnsafeMutableBytes { Array($0) }
        XCTAssertGreaterThan(lutBytes.count, 4096)

        let ctx = RenderContext(atlas: pool.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 240), scale: 1.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        ctx.backdrop.baseColor = SIMD4<Float>(0, 0, 0, 1)
        // High-frequency 1-px vertical white/black stripe pattern in the lower region (y in 140..220)
        for x in stride(from: 20, to: 220, by: 2) {
            ctx.addRect(CGRect(x: x, y: 140, width: 1, height: 80), fill: SIMD4<Float>(1, 1, 1, 1), layer: .baseChrome)
        }
        // Top `.afterGlassChrome` scroll pocket + Layer 3 glass pill (forces Pass 1.25b Layer-3 bake into `sTex`!)
        ctx.setScrollEdgePocket(edge: .top, barHeightPt: 40, pocketExtentPt: 56, intensity: 1.0, placement: .afterGlassChrome)
        ctx.addLiquidGlass(CGRect(x: 20, y: 10, width: 100, height: 28), radiusPt: 14, layer: .glassChrome)
        // Layer 3 custom quad requesting sharp sceneTex at slot 11 + >4096 B uniform buffer
        ctx.addCustomQuad(
            pipeline: probePipeline,
            rectPt: CGRect(x: 20, y: 140, width: 200, height: 80),
            fragmentUniforms: lutBytes,
            requestsGlassBackdrop: false,
            requestsSharpSceneTexture: true,
            layer: .glassChrome
        )
        let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let w = img.width, h = img.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        rgba.withUnsafeMutableBytes { buf in
            if let base = buf.baseAddress,
               let cg = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                cg.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        // Adjacent columns x=60 (white stripe -> red via bigLUT[300]) and x=61 (black gap) at y=180 must preserve
        // BOTH full-resolution contrast AND the non-identity red LUT tint from >4,096 B buffer!
        let whiteOff = (180 * w + 60) * 4
        let whiteR = Int(rgba[whiteOff])
        let whiteG = Int(rgba[whiteOff + 1])
        let whiteB = Int(rgba[whiteOff + 2])
        let blackR = Int(rgba[(180 * w + 61) * 4])
        XCTAssertGreaterThan(whiteR - blackR, 180, "Layer 3 requestsSharpSceneTexture under .afterGlassChrome pocket must receive sharp full-res sceneTex (got whiteR=\(whiteR), blackR=\(blackR))")
        XCTAssertLessThan(whiteG, 25, "Probe quad must apply non-identity bigLUT[300] (>4096 B buffer) to suppress G channel (got G=\(whiteG))")
        XCTAssertLessThan(whiteB, 25, "Probe quad must apply non-identity bigLUT[300] (>4096 B buffer) to suppress B channel (got B=\(whiteB))")

        // Verify GlassEffectContainer.drawMorph preserves tint, themeGlassStrength, and sharp-scene request for clear morphs!
        let mCtx = RenderContext(atlas: pool.atlas)
        mCtx.theme = Theme(id: "custom-glass", displayName: "Custom Glass", glassStrength: 0.65)
        mCtx.beginFrame(viewportPt: CGSize(width: 240, height: 120), scale: 2.0, isLightMode: false, time: 0)
        let customTint = SIMD4<Float>(0.2, 0.5, 0.9, 0.08)
        GlassEffectContainer.drawMorph(
            into: mCtx,
            from: .init(rectPt: CGRect(x: 20, y: 30, width: 44, height: 44)),
            to: .init(rectPt: CGRect(x: 80, y: 30, width: 120, height: 44)),
            progress: 0.5,
            tint: customTint
        )
        let mScene = mCtx.finishScene()
        let morphQuad = try XCTUnwrap(mScene.layerQuads[RenderLayer.glassChrome.rawValue].first)
        XCTAssertEqual(morphQuad.instance.tintColor.x, customTint.x, accuracy: 1e-4)
        XCTAssertEqual(morphQuad.instance.tintColor.w, customTint.w, accuracy: 1e-4)
        XCTAssertEqual(morphQuad.instance.params1.y, 0.65, accuracy: 1e-4, "GlassEffectContainer.drawMorph must honor theme.glassStrengthScale")
        XCTAssertTrue(morphQuad.requestsSharpSceneTexture, "Clear morph (tint.w < 0.125) must request sharp scene texture")
    }
}
