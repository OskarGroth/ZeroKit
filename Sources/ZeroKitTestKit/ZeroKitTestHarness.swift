#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
@_exported import ZeroKitCore
@_exported import ZeroKitMac
import simd

/// Structured result of a headless invariant audit performed by `ZeroKitTestHarness`.
public struct ZeroKitInvariantReport: Sendable {
    public var passed: Bool { violations.isEmpty }
    public let violations: [String]
    public let ghostClickDiagnostics: [RenderScene.GhostClickDiagnostic]
    public let cpuEncodeMs: Double
    public let hitRegionCount: Int
    public let interactiveRegionCount: Int

    public init(
        violations: [String],
        ghostClickDiagnostics: [RenderScene.GhostClickDiagnostic],
        cpuEncodeMs: Double,
        hitRegionCount: Int,
        interactiveRegionCount: Int
    ) {
        self.violations = violations
        self.ghostClickDiagnostics = ghostClickDiagnostics
        self.cpuEncodeMs = cpuEncodeMs
        self.hitRegionCount = hitRegionCount
        self.interactiveRegionCount = interactiveRegionCount
    }
}

/// Result of a synthetic semantic click inside `ZeroKitTestHarness`.
public struct ZeroKitSyntheticClickResult: Sendable {
    public let targetID: String
    public let pointPt: CGPoint
    public let diagnostic: RenderScene.GhostClickDiagnostic
    public let dispatched: Bool
    public let visibleFocusedIDAfterClick: String?
}

/// Deterministic headless verification & Apple-parity test harness for any ZeroKit macOS app or controller.
///
/// Drives a real offscreen `ZeroKitCanvasView` + `Compositor` at Retina resolution with synthetic
/// mouse clicks, drags, phase-accurate macOS trackpad scrolls + momentum, keyboard Tab navigation,
/// text/IME input, and live viewport resize — with built-in ghost-click, focus-ring discipline,
/// scroll-bounce monotonicity, VoiceOver AX tree, and 120 Hz encode budget invariant checks.
@MainActor
public final class ZeroKitTestHarness {
    public let canvasView: ZeroKitCanvasView
    /// Strongly retains the active controller so inline `try ZeroKitTestHarness(controller: MyController())`
    /// never loses its controller on the canvas's `weak var controller` reference.
    private var retainedController: ZeroKitPageController?
    public var controller: ZeroKitPageController? {
        get { canvasView.controller }
        set {
            retainedController = newValue
            canvasView.controller = newValue
            lastImage = nil
            lastScene = nil
            lastMetrics = nil
            sceneStale = true
        }
    }
    public var scale: Float
    public private(set) var lastImage: CGImage?
    public private(set) var lastScene: RenderScene?
    public private(set) var lastMetrics: PerfMetrics?
    private var simTime: CFTimeInterval = 1.0
    private var sceneStale: Bool = true

    public init(
        controller: ZeroKitPageController,
        viewportPt: CGSize = CGSize(width: 1280, height: 820),
        scale: Float = 2.0,
        isLightMode: Bool = false,
        shaderOverride: ShaderLibraryOverride? = nil
    ) throws {
        let view = try ZeroKitCanvasView(frame: CGRect(origin: .zero, size: viewportPt), shaderOverride: shaderOverride)
        view.followSystemAppearance = false
        view.isLightMode = isLightMode
        self.retainedController = controller
        view.controller = controller
        self.canvasView = view
        self.scale = scale
    }

    /// Lightweight closure-based initializer for quick headless XCTest scenes without defining a custom `ZeroKitPageController` class.
    public convenience init(
        viewportPt: CGSize = CGSize(width: 1280, height: 820),
        scale: Float = 2.0,
        isLightMode: Bool = false,
        shaderOverride: ShaderLibraryOverride? = nil,
        buildScene: @escaping @MainActor (RenderContext, CGSize, String?, String?, String?) -> Void,
        onAction: (@MainActor (String) -> Void)? = nil
    ) throws {
        final class InlineController: ZeroKitPageController {
            let buildFn: @MainActor (RenderContext, CGSize, String?, String?, String?) -> Void
            let actionFn: (@MainActor (String) -> Void)?
            init(
                buildFn: @escaping @MainActor (RenderContext, CGSize, String?, String?, String?) -> Void,
                actionFn: (@MainActor (String) -> Void)?
            ) {
                self.buildFn = buildFn
                self.actionFn = actionFn
            }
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
                buildFn(ctx, viewportPt, hoveredID, nil, focusedID)
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                actionFn?(id)
            }
        }
        try self.init(
            controller: InlineController(buildFn: buildScene, actionFn: onAction),
            viewportPt: viewportPt,
            scale: scale,
            isLightMode: isLightMode,
            shaderOverride: shaderOverride
        )
    }

    /// Renders one deterministic offscreen Retina Metal frame and updates `lastImage`/`lastScene`/`lastMetrics`.
    @discardableResult
    public func renderFrame(stepDt: Float? = nil) throws -> (image: CGImage, scene: RenderScene, metrics: PerfMetrics) {
        if let dt = stepDt, dt > 0 {
            simTime += CFTimeInterval(dt)
            _ = controller?.step(dt: dt, viewportPt: canvasView.bounds.size, now: simTime)
            canvasView.stepAnimationsForTesting(dt: dt)
        }
        let snap = try canvasView.captureHeadlessSnapshot(scaleOverride: scale, timeOverride: Float(simTime))
        self.lastImage = snap.image
        self.lastScene = snap.scene
        self.lastMetrics = snap.metrics
        self.sceneStale = false
        return snap
    }

    /// Advances controller & canvas spring physics deterministically for `frames` steps at `dt` seconds.
    @discardableResult
    public func step(frames: Int, dt: Float = 1.0 / 120.0) -> Bool {
        var stillAnimating = false
        for _ in 0..<max(0, frames) {
            simTime += CFTimeInterval(dt)
            let cAnim = controller?.step(dt: dt, viewportPt: canvasView.bounds.size, now: simTime) ?? false
            canvasView.stepAnimationsForTesting(dt: dt)
            stillAnimating = cAnim
        }
        if frames > 0 { sceneStale = true }
        return stillAnimating
    }

    /// Resizes the headless canvas viewport and optionally renders immediately.
    @discardableResult
    public func resize(to newSize: CGSize, render: Bool = true) throws -> (image: CGImage, scene: RenderScene, metrics: PerfMetrics)? {
        canvasView.frame = CGRect(origin: .zero, size: newSize)
        sceneStale = true
        guard render else { return nil }
        return try renderFrame(stepDt: 1.0 / 120.0)
    }

    /// Synthesizes a mouse click on a semantic `HitRegion` by `id` or `actionID`.
    /// Checks ghost-click reachability first, clears keyboard-driven focus ring (matching real macOS clicks),
    /// and dispatches pointer/action callbacks cleanly.
    @discardableResult
    public func click(
        id targetID: String,
        clickCount: Int = 1,
        modifiers: KeyModifiers = []
    ) throws -> ZeroKitSyntheticClickResult {
        let scene: RenderScene
        if !sceneStale, let existing = lastScene {
            scene = existing
        } else {
            scene = try renderFrame().scene
        }
        guard let target = scene.hitRegions.first(where: { $0.id == targetID || $0.actionID == targetID }) else {
            let diag = RenderScene.diagnoseClick(in: scene.hitRegions, at: .zero, intendedTargetID: targetID)
            return ZeroKitSyntheticClickResult(
                targetID: targetID,
                pointPt: .zero,
                diagnostic: diag,
                dispatched: false,
                visibleFocusedIDAfterClick: canvasView.visibleFocusedElementID
            )
        }
        let pt = target.screenCenterPt
        let minZ = canvasView.activeModalMinZOrder
        let eligibleRegions = minZ.map { mz in scene.hitRegions.filter { $0.zOrder >= mz } } ?? scene.hitRegions
        let diag = RenderScene.diagnoseClick(in: eligibleRegions, at: pt, intendedTargetID: target.id)
        let dispatched = dispatchSyntheticClick(at: pt, scene: scene, clickCount: clickCount, modifiers: modifiers)
        sceneStale = true
        return ZeroKitSyntheticClickResult(
            targetID: target.id,
            pointPt: pt,
            diagnostic: diag,
            dispatched: dispatched,
            visibleFocusedIDAfterClick: canvasView.visibleFocusedElementID
        )
    }

    /// Synthesizes a mouse click at an explicit point in canvas points.
    @discardableResult
    public func click(at pointPt: CGPoint, clickCount: Int = 1, modifiers: KeyModifiers = []) throws -> Bool {
        let scene: RenderScene
        if !sceneStale, let existing = lastScene {
            scene = existing
        } else {
            scene = try renderFrame().scene
        }
        let dispatched = dispatchSyntheticClick(at: pointPt, scene: scene, clickCount: clickCount, modifiers: modifiers)
        sceneStale = true
        return dispatched
    }

    private func dispatchSyntheticClick(
        at pt: CGPoint,
        scene: RenderScene,
        clickCount: Int,
        modifiers: KeyModifiers
    ) -> Bool {
        guard let ctrl = controller else { return false }
        // Mouse clicks clear keyboard-driven focus rings (matching real ZeroKitCanvasView.mouseDown)
        canvasView.setKeyboardFocus(to: nil)
        if ctrl.handlePointerDown(pointPt: pt, clickCount: clickCount, modifiers: modifiers) {
            ctrl.handlePointerUp(pointPt: pt)
            if let activeTextID = ctrl.activeTextInputContext?.id {
                canvasView.focusedElementID = activeTextID
            }
            return true
        }
        guard let hit = scene.hitTest(pointPt: pt, minZOrder: canvasView.activeModalMinZOrder) else {
            return false
        }
        canvasView.focusedElementID = hit.id
        ctrl.handleAction(id: hit.actionID, pointPt: pt, modifiers: modifiers, clickCount: clickCount)
        return true
    }

    /// Synthesizes a smooth pointer drag from `start` to `end` over `steps` increments.
    public func drag(from start: CGPoint, to end: CGPoint, steps: Int = 10, modifiers: KeyModifiers = []) {
        guard let ctrl = controller else { return }
        _ = ctrl.handlePointerDown(pointPt: start, clickCount: 1, modifiers: modifiers)
        let count = max(1, steps)
        for i in 1...count {
            let t = CGFloat(i) / CGFloat(count)
            let pt = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            ctrl.handlePointerDrag(pointPt: pt)
            _ = step(frames: 1)
        }
        ctrl.handlePointerUp(pointPt: end)
        sceneStale = true
    }

    /// Synthesizes a phase-accurate macOS trackpad vertical scroll gesture + momentum decay,
    /// returning an optional sampled offset trace for monotonicity / rubber-band parity verification.
    @discardableResult
    public func scrollTrackpad(
        deltaYPerFrame: Float,
        fingerFrames: Int = 12,
        momentumFrames: Int = 24,
        momentumDecay: Float = 0.90,
        dt: Float = 1.0 / 120.0,
        sampleOffset: (() -> Float)? = nil
    ) -> [Float] {
        guard let ctrl = controller else { return [] }
        let vp = canvasView.bounds.size
        var trace: [Float] = []

        let fCount = max(1, fingerFrames)
        for i in 0..<fCount {
            let phase: NSEvent.Phase = (i == 0) ? .began : .changed
            ctrl.handleVerticalScroll(deltaY: deltaYPerFrame, phase: phase, momentumPhase: [], isPrecise: true, viewportPt: vp)
            _ = step(frames: 1, dt: dt)
            if let s = sampleOffset { trace.append(s()) }
        }
        ctrl.handleVerticalScroll(deltaY: 0, phase: .ended, momentumPhase: [], isPrecise: true, viewportPt: vp)
        _ = step(frames: 1, dt: dt)
        if let s = sampleOffset { trace.append(s()) }

        var momDelta = deltaYPerFrame * momentumDecay
        for i in 0..<max(0, momentumFrames) {
            let mPhase: NSEvent.Phase = (i == 0) ? .began : .changed
            ctrl.handleVerticalScroll(deltaY: momDelta, phase: [], momentumPhase: mPhase, isPrecise: true, viewportPt: vp)
            _ = step(frames: 1, dt: dt)
            if let s = sampleOffset { trace.append(s()) }
            momDelta *= momentumDecay
        }
        if momentumFrames > 0 {
            ctrl.handleVerticalScroll(deltaY: 0, phase: [], momentumPhase: .ended, isPrecise: true, viewportPt: vp)
            _ = step(frames: 1, dt: dt)
            if let s = sampleOffset { trace.append(s()) }
        }
        return trace
    }

    /// Advances keyboard focus via synthetic Tab / Shift+Tab, activating keyboard-driven focus ring visibility.
    @discardableResult
    public func pressTab(backward: Bool = false) throws -> String? {
        let scene: RenderScene
        if !sceneStale, let existing = lastScene {
            scene = existing
        } else {
            scene = try renderFrame().scene
        }
        let minZ = canvasView.activeModalMinZOrder
        let focusable = scene.hitRegions.filter { r in
            guard r.isEnabled && r.isInteractive else { return false }
            if let minZ, r.zOrder < minZ { return false }
            switch r.role {
            case .button, .toggle, .toggleChip, .tab, .radioButton, .slider, .textField, .textArea, .searchField, .link, .pageDot, .disclosure:
                return true
            default:
                return false
            }
        }
        guard !focusable.isEmpty else {
            canvasView.setKeyboardFocus(to: nil)
            return nil
        }
        let current = canvasView.focusedElementID
        let nextIdx: Int
        if let cur = current, let idx = focusable.firstIndex(where: { $0.id == cur }) {
            nextIdx = backward ? (idx - 1 + focusable.count) % focusable.count : (idx + 1) % focusable.count
        } else {
            nextIdx = backward ? (focusable.count - 1) : 0
        }
        let nextID = focusable[nextIdx].id
        _ = canvasView.scrollElementToVisible(id: nextID)
        canvasView.setKeyboardFocus(to: nextID)
        sceneStale = true
        return nextID
    }

    /// Inserts text into the active `textInputDelegate` or `activeTextInputContext`.
    public func typeText(_ text: String) {
        if let ti = controller?.textInputDelegate, controller?.activeTextInputContext == nil {
            ti.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            sceneStale = true
            return
        }
        controller?.mutateActiveTextEditor { editor in
            editor.insertText(text)
        }
        sceneStale = true
    }

    /// Dispatches a synthetic `KeyEvent` matching `ZeroKitCanvasView.keyDown` IME-first Escape precedence:
    /// Escape during active IME composition cancels marked text first (restoring pre-composition text)
    /// before invoking `controller.handleKeyDown`.
    @discardableResult
    public func pressKey(
        keyCode: UInt16,
        characters: String = "",
        modifiers: KeyModifiers = []
    ) -> Bool {
        let activeTextBefore = controller?.activeTextInputContext
        let hasTextDelegate = (controller?.textInputDelegate != nil)
        if keyCode == 53 && (activeTextBefore != nil || hasTextDelegate) && canvasView.hasMarkedText() {
            canvasView.setMarkedText(
                "",
                selectedRange: NSRange(location: 0, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            sceneStale = true
            return true
        }
        let ev = KeyEvent(
            keyCode: keyCode,
            characters: characters,
            charactersIgnoringModifiers: characters,
            modifiers: modifiers
        )
        let handled = controller?.handleKeyDown(ev) ?? false
        if handled {
            if let activeID = controller?.activeTextInputContext?.id {
                canvasView.focusedElementID = activeID
            } else if activeTextBefore != nil {
                canvasView.focusedElementID = nil
            }
        }
        sceneStale = true
        return handled
    }

    // MARK: - Built-in ZeroKit Invariant Auditors

    /// Runs a comprehensive invariant audit on the latest (or freshly rendered) frame:
    /// - Zero ghost clicks on active interactive controls (respecting `activeModalMinZOrder`)
    /// - Valid finite Accessibility geometry & non-empty labels on interactive elements
    /// - 120 Hz CPU encode budget (`<= maxCpuEncodeMs`, default `8.33ms`)
    public func auditInvariants(
        maxCpuEncodeMs: Double = 8.33,
        checkAccessibilityLabels: Bool = true,
        ignoredOcclusionIDs: Set<String> = []
    ) throws -> ZeroKitInvariantReport {
        let snap = try renderFrame()
        let scene = snap.scene
        let metrics = snap.metrics
        let minZ = canvasView.activeModalMinZOrder

        var violations: [String] = []
        var ghostDiags: [RenderScene.GhostClickDiagnostic] = []

        if metrics.cpuEncodeMs > maxCpuEncodeMs {
            violations.append(String(format: "CPU encode budget exceeded: %.2fms > %.2fms", metrics.cpuEncodeMs, maxCpuEncodeMs))
        }

        let interactive = scene.hitRegions.filter { r in
            guard r.isEnabled && r.isInteractive else { return false }
            if let minZ, r.zOrder < minZ { return false }
            return true
        }

        for r in interactive {
            if !r.rectPt.origin.x.isFinite || !r.rectPt.origin.y.isFinite || r.rectPt.width <= 0 || r.rectPt.height <= 0 {
                violations.append("Invalid HitRegion geometry for '\(r.id)': \(r.rectPt)")
                continue
            }
            if checkAccessibilityLabels && r.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                violations.append("Interactive HitRegion '\(r.id)' has empty accessibility label")
            }
            if !ignoredOcclusionIDs.contains(r.id) {
                let pt = r.screenCenterPt
                let insideClip = r.clipRectPt.map { $0.contains(pt) } ?? true
                let insideViewport = CGRect(origin: .zero, size: scene.viewportPt).contains(pt)
                if insideClip && insideViewport {
                    let diag = RenderScene.diagnoseClick(in: scene.hitRegions, at: pt, intendedTargetID: r.id)
                    if !diag.reachable && diag.actualWinner != r.id && diag.actualWinner != r.actionID {
                        ghostDiags.append(diag)
                        violations.append("Ghost-click occlusion on '\(r.id)': intercepted by '\(diag.interceptedBy ?? diag.actualWinner ?? "unknown")' (\(diag.reason))")
                    }
                }
            }
        }

        return ZeroKitInvariantReport(
            violations: violations,
            ghostClickDiagnostics: ghostDiags,
            cpuEncodeMs: metrics.cpuEncodeMs,
            hitRegionCount: scene.hitRegions.count,
            interactiveRegionCount: interactive.count
        )
    }

    /// Verifies that a rubber-band bounce recovery trace back toward `boundary` is strictly monotonic
    /// (zero tug-of-war stutter or direction reversals once the gesture releases).
    public static func auditRubberBandMonotonicity(
        recoveryOffsets: [Float],
        toward boundary: Float,
        tolerance: Float = 0.05
    ) -> [String] {
        guard recoveryOffsets.count >= 3 else { return [] }
        var violations: [String] = []
        var prevDist = abs(recoveryOffsets[0] - boundary)
        var wasApproaching = false
        for i in 1..<recoveryOffsets.count {
            let dist = abs(recoveryOffsets[i] - boundary)
            if dist < prevDist - tolerance {
                wasApproaching = true
            } else if wasApproaching && dist > prevDist + tolerance {
                violations.append(String(format: "Rubber-band bounce stutter/reversal at step %d: dist %.2f -> %.2f", i, prevDist, dist))
            }
            prevDist = dist
        }
        return violations
    }
}

/// Pixel-level visual regression, WCAG contrast, and Apple parity oracle utilities for headless `CGImage` renders.
public enum ZeroKitPixelOracle {
    /// Exact WCAG 2.1 relative luminance for an sRGB color in `[0...1]`.
    public static func relativeLuminance(_ rgba: SIMD4<Float>) -> Float {
        func lin(_ c: Float) -> Float {
            let v = max(0, min(1, c))
            return v <= 0.03928 ? (v / 12.92) : powf((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(rgba.x) + 0.7152 * lin(rgba.y) + 0.0722 * lin(rgba.z)
    }

    /// Exact WCAG 2.1 contrast ratio (`1.0 ... 21.0`). Standard text requires `>= 4.5`; large text / UI requires `>= 3.0`.
    public static func wcagContrastRatio(foreground: SIMD4<Float>, background: SIMD4<Float>) -> Float {
        let a = max(0, min(1, foreground.w))
        let blended = SIMD4<Float>(
            foreground.x * a + background.x * (1 - a),
            foreground.y * a + background.y * (1 - a),
            foreground.z * a + background.z * (1 - a),
            1.0
        )
        let l1 = relativeLuminance(blended)
        let l2 = relativeLuminance(background)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// Extracts RGBA8 pixel bytes for deterministic sampling & image diffing.
    private static func rgbaBytes(of image: CGImage) -> (bytes: [UInt8], width: Int, height: Int)? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (bytes, w, h)
    }

    /// Samples a single pixel at top-left pixel coordinates `(x, y)` in `[0...1]` RGBA.
    public static func samplePixel(in image: CGImage, x: Int, y: Int) -> SIMD4<Float>? {
        guard let data = rgbaBytes(of: image),
              x >= 0, x < data.width, y >= 0, y < data.height else { return nil }
        let idx = (y * data.width + x) * 4
        return SIMD4<Float>(
            Float(data.bytes[idx]) / 255.0,
            Float(data.bytes[idx + 1]) / 255.0,
            Float(data.bytes[idx + 2]) / 255.0,
            Float(data.bytes[idx + 3]) / 255.0
        )
    }

    /// Computes mean RGB luminance `[0...1]` inside `rectPx` (or the entire image if `nil`).
    public static func averageLuminance(in image: CGImage, rectPx: CGRect? = nil) -> Float {
        guard let data = rgbaBytes(of: image) else { return 0 }
        let bounds = CGRect(x: 0, y: 0, width: data.width, height: data.height)
        let r = (rectPx ?? bounds).intersection(bounds)
        guard !r.isNull, !r.isEmpty, r.origin.x.isFinite, r.origin.y.isFinite, r.width.isFinite, r.height.isFinite else {
            return 0
        }
        let x0 = max(0, Int(floor(r.minX)))
        let y0 = max(0, Int(floor(r.minY)))
        let x1 = min(data.width, Int(ceil(r.maxX)))
        let y1 = min(data.height, Int(ceil(r.maxY)))
        guard x1 > x0, y1 > y0 else { return 0 }
        var sum: Double = 0
        var count = 0
        for y in y0..<y1 {
            let row = y * data.width * 4
            for x in x0..<x1 {
                let i = row + x * 4
                let luma = 0.2126 * Double(data.bytes[i]) + 0.7152 * Double(data.bytes[i + 1]) + 0.0722 * Double(data.bytes[i + 2])
                sum += luma / 255.0
                count += 1
            }
        }
        return count > 0 ? Float(sum / Double(count)) : 0
    }

    /// Computes normalized Mean Absolute Error (`0.0` = identical, `1.0` = maximally different) between two same-sized images.
    public static func meanAbsoluteError(between a: CGImage, and b: CGImage) -> Float? {
        guard a.width == b.width, a.height == b.height,
              let da = rgbaBytes(of: a), let db = rgbaBytes(of: b) else { return nil }
        let n = da.bytes.count
        guard n > 0 else { return 0 }
        var sum: UInt64 = 0
        for i in 0..<n {
            let diff = Int(da.bytes[i]) - Int(db.bytes[i])
            sum += UInt64(diff < 0 ? -diff : diff)
        }
        return Float(Double(sum) / (Double(n) * 255.0))
    }

    /// Policy controlling whether `verifyGoldenPNG(...)` records or overwrites golden baselines.
    public enum GoldenRecordPolicy: Sendable, Equatable {
        /// Never record; always compare against an existing golden PNG.
        case never
        /// Record only when the golden PNG does not yet exist (exclusive creation; never overwrites).
        case ifMissing
        /// Always write/overwrite the golden PNG.
        case always
        /// Honor `ZEROKIT_RECORD_GOLDENS=1` in the process environment; otherwise compare only.
        case environment
    }

    /// Errors thrown by `verifyGoldenPNG(...)` on I/O, integrity, or PNG codec failure.
    public enum GoldenError: Error, LocalizedError {
        case missingGolden(URL)
        case unreadableGolden(URL)
        case pngEncodingFailed
        case aliasingOutputPath(golden: URL, diff: URL)
        case symlinkDestination(URL)

        public var errorDescription: String? {
            switch self {
            case .missingGolden(let url):
                return "Missing golden PNG at \(url.path) (set ZEROKIT_RECORD_GOLDENS=1 or recordPolicy: .ifMissing to record)"
            case .unreadableGolden(let url):
                return "Failed to decode or validate golden PNG integrity at \(url.path)"
            case .pngEncodingFailed:
                return "Failed to encode CGImage as PNG"
            case .aliasingOutputPath(let golden, let diff):
                return "Refusing to write diff heatmap to the same path as golden baseline: \(golden.path) == \(diff.path)"
            case .symlinkDestination(let url):
                return "Refusing to write golden/diff PNG through symlink destination: \(url.path)"
            }
        }
    }

    /// Detailed result of a per-pixel visual regression comparison, including an optional diff heatmap `CGImage`.
    public struct VisualDiffResult: @unchecked Sendable {
        public let passed: Bool
        public let dimensionsMatched: Bool
        public let recordedGolden: Bool
        public let mae: Float
        public let maxChannelError: Float
        public let mismatchedPixels: Int
        public let totalPixels: Int
        public let mismatchedPixelFraction: Float
        public let diffHeatmap: CGImage?
        public let summary: String
    }

    /// Encodes a `CGImage` as lossless PNG data using ImageIO.
    public static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Strict PNG chunk & IEEE CRC-32 validator rejecting truncated IDAT streams, corrupt chunks, and missing IEND.
    /// Prevents ImageIO's permissive partial-image rasterization from producing false-pass transparent pixels.
    public static func validatePNGIntegrity(_ data: Data) -> Bool {
        let sig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard data.count >= 8 + 12 + 12 else { return false }
        return data.withUnsafeBytes { rawBuf -> Bool in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
            let total = data.count
            for i in 0..<8 where ptr[i] != sig[i] { return false }

            func crc32(_ start: Int, _ length: Int) -> UInt32 {
                var crc: UInt32 = 0xFFFF_FFFF
                for i in start..<(start + length) {
                    crc ^= UInt32(ptr[i])
                    for _ in 0..<8 {
                        let mask = UInt32(bitPattern: -Int32(crc & 1))
                        crc = (crc >> 1) ^ (0xEDB8_8320 & mask)
                    }
                }
                return ~crc
            }

            var offset = 8
            var sawIHDR = false
            var sawIDAT = false
            var sawIEND = false

            while offset + 12 <= total {
                let lenU32 = (UInt32(ptr[offset]) << 24)
                    | (UInt32(ptr[offset + 1]) << 16)
                    | (UInt32(ptr[offset + 2]) << 8)
                    | UInt32(ptr[offset + 3])
                // PNG chunk length is 31-bit unsigned (<= 0x7FFF_FFFF)
                guard lenU32 <= 0x7FFF_FFFF else { return false }
                let len = Int(lenU32)
                let typeStart = offset + 4
                let dataStart = offset + 8
                let crcStart = dataStart + len
                guard crcStart >= dataStart, crcStart + 4 <= total else { return false }

                let expectedCRC = (UInt32(ptr[crcStart]) << 24)
                    | (UInt32(ptr[crcStart + 1]) << 16)
                    | (UInt32(ptr[crcStart + 2]) << 8)
                    | UInt32(ptr[crcStart + 3])
                if crc32(typeStart, 4 + len) != expectedCRC { return false }

                let t0 = ptr[typeStart], t1 = ptr[typeStart + 1], t2 = ptr[typeStart + 2], t3 = ptr[typeStart + 3]
                if !sawIHDR {
                    // First chunk must be IHDR (13 bytes)
                    guard t0 == 0x49, t1 == 0x48, t2 == 0x44, t3 == 0x52, len == 13 else { return false }
                    sawIHDR = true
                } else if t0 == 0x49 && t1 == 0x44 && t2 == 0x41 && t3 == 0x54 {
                    sawIDAT = true
                } else if t0 == 0x49 && t1 == 0x45 && t2 == 0x4E && t3 == 0x44 {
                    guard len == 0 else { return false }
                    sawIEND = true
                    offset = crcStart + 4
                    break
                }
                offset = crcStart + 4
            }
            return sawIHDR && sawIDAT && sawIEND && offset == total
        }
    }

    /// Decodes a validated PNG from raw bytes into a `CGImage` (rejects truncated or CRC-corrupted PNG files).
    public static func decodePNG(from data: Data) -> CGImage? {
        guard validatePNGIntegrity(data),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(src) == .statusComplete else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Performs a per-pixel visual regression diff between `reference` and `actual`, optionally generating
    /// a high-contrast Display P3 diff heatmap (`unchanged` = 28% dimmed grayscale context, `changed` = bright magenta/red).
    public static func diffImages(
        reference: CGImage,
        actual: CGImage,
        channelTolerance: UInt8 = 2,
        maxMAE: Float = 0.005,
        maxMismatchFraction: Float = 0.002,
        renderDiffHeatmap: Bool = true
    ) -> VisualDiffResult {
        let safeMaxMAE = maxMAE.isFinite ? max(0, maxMAE) : 0.005
        let safeMaxFrac = maxMismatchFraction.isFinite ? max(0, min(1, maxMismatchFraction)) : 0.002
        guard reference.width == actual.width, reference.height == actual.height,
              let refData = rgbaBytes(of: reference),
              let actData = rgbaBytes(of: actual) else {
            let total = max(1, actual.width * actual.height)
            return VisualDiffResult(
                passed: false,
                dimensionsMatched: false,
                recordedGolden: false,
                mae: 1.0,
                maxChannelError: 1.0,
                mismatchedPixels: total,
                totalPixels: total,
                mismatchedPixelFraction: 1.0,
                diffHeatmap: nil,
                summary: "Dimension mismatch: reference=\(reference.width)x\(reference.height) vs actual=\(actual.width)x\(actual.height)"
            )
        }

        let w = refData.width
        let h = refData.height
        let totalPixels = w * h
        guard totalPixels > 0 else {
            return VisualDiffResult(
                passed: true,
                dimensionsMatched: true,
                recordedGolden: false,
                mae: 0,
                maxChannelError: 0,
                mismatchedPixels: 0,
                totalPixels: 0,
                mismatchedPixelFraction: 0,
                diffHeatmap: nil,
                summary: "Empty 0x0 image"
            )
        }

        let tol = Int(channelTolerance)
        var absSum: UInt64 = 0
        var maxChanDiff: Int = 0
        var mismatched = 0
        var heat = renderDiffHeatmap ? [UInt8](repeating: 0, count: totalPixels * 4) : []

        for p in 0..<totalPixels {
            let i = p * 4
            let dr = abs(Int(refData.bytes[i]) - Int(actData.bytes[i]))
            let dg = abs(Int(refData.bytes[i + 1]) - Int(actData.bytes[i + 1]))
            let db = abs(Int(refData.bytes[i + 2]) - Int(actData.bytes[i + 2]))
            let da = abs(Int(refData.bytes[i + 3]) - Int(actData.bytes[i + 3]))
            absSum += UInt64(dr + dg + db + da)
            let pMax = max(max(dr, dg), max(db, da))
            if pMax > maxChanDiff { maxChanDiff = pMax }
            if pMax > tol {
                mismatched += 1
                if renderDiffHeatmap {
                    // Boost visibility of subtle 3/255 diffs while ramping severe diffs from magenta -> crimson
                    let severity = min(1.0, Float(pMax) / 64.0)
                    heat[i] = 255
                    heat[i + 1] = UInt8(max(0, min(255, Int((1.0 - severity) * 48.0))))
                    heat[i + 2] = UInt8(max(0, min(255, Int((1.0 - severity) * 200.0 + 32.0))))
                    heat[i + 3] = 255
                }
            } else if renderDiffHeatmap {
                let luma = (77 * Int(actData.bytes[i]) + 150 * Int(actData.bytes[i + 1]) + 29 * Int(actData.bytes[i + 2])) >> 8
                let dim = UInt8((luma * 72) >> 8)
                heat[i] = dim
                heat[i + 1] = dim
                heat[i + 2] = dim
                heat[i + 3] = 255
            }
        }

        let mae = Float(Double(absSum) / (Double(totalPixels) * 4.0 * 255.0))
        let maxErr = Float(maxChanDiff) / 255.0
        let mismatchFrac = Float(mismatched) / Float(totalPixels)
        let passed = (mae <= safeMaxMAE) && (mismatchFrac <= safeMaxFrac)

        var heatmapImg: CGImage? = nil
        if renderDiffHeatmap {
            let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            if let provider = CGDataProvider(data: Data(heat) as CFData) {
                heatmapImg = CGImage(
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bitsPerPixel: 32,
                    bytesPerRow: w * 4,
                    space: cs,
                    bitmapInfo: bitmapInfo,
                    provider: provider,
                    decode: nil,
                    shouldInterpolate: false,
                    intent: .defaultIntent
                )
            }
        }

        let summary = String(
            format: "%@ (MAE=%.5f <= %.5f, mismatched=%d/%d [%.3f%% <= %.3f%%], maxErr=%.3f)",
            passed ? "PASS" : "FAIL",
            mae, safeMaxMAE,
            mismatched, totalPixels,
            mismatchFrac * 100, safeMaxFrac * 100,
            maxErr
        )
        return VisualDiffResult(
            passed: passed,
            dimensionsMatched: true,
            recordedGolden: false,
            mae: mae,
            maxChannelError: maxErr,
            mismatchedPixels: mismatched,
            totalPixels: totalPixels,
            mismatchedPixelFraction: mismatchFrac,
            diffHeatmap: heatmapImg,
            summary: summary
        )
    }

    private static func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private static func canonicalPathForAliasingCheck(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        return parent.appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
    }

    /// Compares `actual` against a golden PNG file on disk.
    /// Rejects truncated/corrupt golden PNGs, symlink write destinations, and `diffOutputURL == goldenURL` aliasing.
    public static func verifyGoldenPNG(
        actual: CGImage,
        goldenURL: URL,
        recordPolicy: GoldenRecordPolicy = .environment,
        channelTolerance: UInt8 = 2,
        maxMAE: Float = 0.005,
        maxMismatchFraction: Float = 0.002,
        diffOutputURL: URL? = nil
    ) throws -> VisualDiffResult {
        if let outURL = diffOutputURL {
            if canonicalPathForAliasingCheck(goldenURL) == canonicalPathForAliasingCheck(outURL) {
                throw GoldenError.aliasingOutputPath(golden: goldenURL, diff: outURL)
            }
            if isSymlink(outURL) {
                throw GoldenError.symlinkDestination(outURL)
            }
        }

        let fm = FileManager.default
        let envRecord = (ProcessInfo.processInfo.environment["ZEROKIT_RECORD_GOLDENS"] == "1")
        let exists = fm.fileExists(atPath: goldenURL.path)

        let shouldForceWrite = (recordPolicy == .always) || (recordPolicy == .environment && envRecord)
        let shouldCreateIfMissing = (recordPolicy == .ifMissing) && !exists

        if shouldForceWrite || shouldCreateIfMissing {
            if isSymlink(goldenURL) {
                throw GoldenError.symlinkDestination(goldenURL)
            }
            guard let png = encodePNG(actual) else { throw GoldenError.pngEncodingFailed }
            try fm.createDirectory(at: goldenURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let writeOpts: Data.WritingOptions = shouldForceWrite ? [.atomic] : [.withoutOverwriting]
            try png.write(to: goldenURL, options: writeOpts)
            let total = actual.width * actual.height
            return VisualDiffResult(
                passed: true,
                dimensionsMatched: true,
                recordedGolden: true,
                mae: 0,
                maxChannelError: 0,
                mismatchedPixels: 0,
                totalPixels: total,
                mismatchedPixelFraction: 0,
                diffHeatmap: nil,
                summary: "RECORDED golden PNG (\(actual.width)x\(actual.height)) -> \(goldenURL.lastPathComponent)"
            )
        }

        guard exists else { throw GoldenError.missingGolden(goldenURL) }
        let refBytes = try Data(contentsOf: goldenURL)
        guard let refImage = decodePNG(from: refBytes) else {
            throw GoldenError.unreadableGolden(goldenURL)
        }

        let result = diffImages(
            reference: refImage,
            actual: actual,
            channelTolerance: channelTolerance,
            maxMAE: maxMAE,
            maxMismatchFraction: maxMismatchFraction,
            renderDiffHeatmap: true
        )
        if !result.passed, let outURL = diffOutputURL, let heat = result.diffHeatmap, let png = encodePNG(heat) {
            try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: outURL, options: .atomic)
        }
        return result
    }
}

public extension ZeroKitTestHarness {
    /// Renders one headless 2× Retina frame and verifies it against a golden PNG baseline, optionally writing
    /// a Display P3 diff heatmap PNG on failure.
    func verifyGoldenPNG(
        at goldenURL: URL,
        recordPolicy: ZeroKitPixelOracle.GoldenRecordPolicy = .environment,
        channelTolerance: UInt8 = 2,
        maxMAE: Float = 0.005,
        maxMismatchFraction: Float = 0.002,
        diffOutputURL: URL? = nil,
        stepDt: Float? = nil
    ) throws -> ZeroKitPixelOracle.VisualDiffResult {
        let (image, _, _) = try renderFrame(stepDt: stepDt)
        return try ZeroKitPixelOracle.verifyGoldenPNG(
            actual: image,
            goldenURL: goldenURL,
            recordPolicy: recordPolicy,
            channelTolerance: channelTolerance,
            maxMAE: maxMAE,
            maxMismatchFraction: maxMismatchFraction,
            diffOutputURL: diffOutputURL
        )
    }
}
#endif
