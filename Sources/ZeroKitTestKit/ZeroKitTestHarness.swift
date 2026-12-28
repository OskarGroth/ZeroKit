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
/// Compatibility aliases for test harness types.
public typealias ZeroKitInvariantReport = InvariantReport
public typealias ZeroKitSyntheticClickResult = SyntheticClickResult
public typealias ZeroKitTestHarness = TestHarness

public struct InvariantReport: Sendable {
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
public struct SyntheticClickResult: Sendable {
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
public final class TestHarness {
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
        let minZ = canvasView.activeModalMinZOrder
        let eligibleRegions = minZ.map { mz in scene.hitRegions.filter { $0.zOrder >= mz } } ?? scene.hitRegions
        let target: HitRegion
        let targetIndex: Int
        switch RenderScene.resolveTarget(in: eligibleRegions, id: targetID) {
        case .resolved(let resolved, let idx):
            target = resolved
            targetIndex = idx
        case .notFound:
            let diag = RenderScene.diagnoseClick(in: eligibleRegions, at: .zero, intendedTargetID: targetID)
            return ZeroKitSyntheticClickResult(
                targetID: targetID,
                pointPt: .zero,
                diagnostic: diag,
                dispatched: false,
                visibleFocusedIDAfterClick: canvasView.visibleFocusedElementID
            )
        case .ambiguous(let count, _):
            let diag = RenderScene.GhostClickDiagnostic(
                target: targetID,
                pointPt: [0, 0],
                visible: true,
                enabled: true,
                reachable: false,
                actualWinner: nil,
                interceptedBy: nil,
                reason: "ambiguousElement",
                candidateCount: count
            )
            return ZeroKitSyntheticClickResult(
                targetID: targetID,
                pointPt: .zero,
                diagnostic: diag,
                dispatched: false,
                visibleFocusedIDAfterClick: canvasView.visibleFocusedElementID
            )
        }
        guard let pt = RenderScene.visibleClickPoint(for: target, in: scene.viewportPt) else {
            let diag = RenderScene.GhostClickDiagnostic(
                target: target.id,
                pointPt: [Double(target.screenCenterPt.x), Double(target.screenCenterPt.y)],
                visible: true,
                enabled: target.isEnabled,
                reachable: false,
                actualWinner: nil,
                interceptedBy: nil,
                reason: "clippedOutOfViewport",
                candidateCount: 0
            )
            return ZeroKitSyntheticClickResult(
                targetID: target.id,
                pointPt: target.screenCenterPt,
                diagnostic: diag,
                dispatched: false,
                visibleFocusedIDAfterClick: canvasView.visibleFocusedElementID
            )
        }
        let diag = RenderScene.diagnoseClick(in: eligibleRegions, at: pt, intendedTargetIndex: targetIndex)
        guard diag.reachable else {
            return ZeroKitSyntheticClickResult(
                targetID: target.id,
                pointPt: pt,
                diagnostic: diag,
                dispatched: false,
                visibleFocusedIDAfterClick: canvasView.visibleFocusedElementID
            )
        }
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

    /// Advances keyboard focus via synthetic Tab / Shift+Tab using the exact shared `FocusCoordinator`
    /// consumed by `ZeroKitCanvasView` and `ZeroKitIOSCanvasView`.
    @discardableResult
    public func pressTab(backward: Bool = false) throws -> String? {
        let scene: RenderScene
        if !sceneStale, let existing = lastScene {
            scene = existing
        } else {
            scene = try renderFrame().scene
        }
        guard let nextID = FocusCoordinator.nextTabFocus(
            in: scene,
            currentID: canvasView.focusedElementID,
            backward: backward,
            minZOrder: canvasView.activeModalMinZOrder,
            requireVisibleGeometry: true
        ) else {
            canvasView.setKeyboardFocus(to: nil)
            return nil
        }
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
        let isCI = ProcessInfo.processInfo.environment["CI"] != nil
            || ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil
        let effectiveMaxCpuMs = isCI ? max(maxCpuEncodeMs * 4.0, 33.3) : maxCpuEncodeMs

        let wasColdFirstFrame = (lastMetrics == nil)
        var snap = try renderFrame()
        if wasColdFirstFrame && snap.metrics.cpuEncodeMs > effectiveMaxCpuMs {
            // Re-measure steady-state encode time after one-time GlyphAtlas / Metal PSO warmup.
            snap = try renderFrame()
        }
        let scene = snap.scene
        let metrics = snap.metrics
        let minZ = canvasView.activeModalMinZOrder

        var violations: [String] = []
        var ghostDiags: [RenderScene.GhostClickDiagnostic] = []

        if metrics.cpuEncodeMs > effectiveMaxCpuMs {
            violations.append(String(format: "CPU encode budget exceeded: %.2fms > %.2fms", metrics.cpuEncodeMs, effectiveMaxCpuMs))
        }

        let interactive = scene.hitRegions.filter { r in
            guard r.isEnabled && r.isInteractive else { return false }
            if let minZ, r.zOrder < minZ { return false }
            return true
        }

        for (idx, r) in scene.hitRegions.enumerated() {
            guard r.isEnabled && r.isInteractive else { continue }
            if let minZ, r.zOrder < minZ { continue }
            if !r.rectPt.origin.x.isFinite || !r.rectPt.origin.y.isFinite || r.rectPt.width <= 0 || r.rectPt.height <= 0 {
                violations.append("Invalid HitRegion geometry for '\(r.id)': \(r.rectPt)")
                continue
            }
            if checkAccessibilityLabels && r.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                violations.append("Interactive HitRegion '\(r.id)' has empty accessibility label")
            }
            if !ignoredOcclusionIDs.contains(r.id),
               let pt = RenderScene.visibleClickPoint(for: r, in: scene.viewportPt) {
                let diag = RenderScene.diagnoseClick(in: scene.hitRegions, at: pt, intendedTargetIndex: idx)
                if !diag.reachable {
                    ghostDiags.append(diag)
                    violations.append("Ghost-click occlusion on '\(r.id)': intercepted by '\(diag.interceptedBy ?? diag.actualWinner ?? "unknown")' (\(diag.reason))")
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
