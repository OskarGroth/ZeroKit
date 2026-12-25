#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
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

    /// Dispatches a synthetic `KeyEvent` to `controller.handleKeyDown`.
    @discardableResult
    public func pressKey(
        keyCode: UInt16,
        characters: String = "",
        modifiers: KeyModifiers = []
    ) -> Bool {
        let ev = KeyEvent(
            keyCode: keyCode,
            characters: characters,
            charactersIgnoringModifiers: characters,
            modifiers: modifiers
        )
        let handled = controller?.handleKeyDown(ev) ?? false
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
}
#endif
