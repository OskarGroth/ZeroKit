import CoreGraphics
import Foundation

// MARK: - Shared Fail-Closed Sensitivity Registry

/// Shared fail-closed sensitivity resolver used consistently across headless inspection and
/// screenshot/video redaction so sensitive regions, aliases (across both active and suppressed
/// hit regions), active editors, and delegates remain redacted across transitions.
public struct ZeroKitSensitivityRegistry: Sendable {
    public private(set) var knownSensitiveIDs: Set<String> = []
    /// Persistent `ObjectIdentifier` bit-patterns of `ZeroKitTextInputDelegate` instances observed as
    /// secure, so delegate-only editors without an `activeTextRegionID` remain masked across transitions.
    public private(set) var knownSensitiveDelegateIDs: Set<UInt> = []

    public init() {}

    public mutating func record(
        scene: RenderScene,
        activeTextInputID: String? = nil,
        activeTextInputIsSensitive: Bool = false,
        delegateIsSecure: Bool = false,
        delegateRegionID: String? = nil,
        delegateIdentity: UInt? = nil,
        focusedElementID: String? = nil
    ) {
        let allRegions = scene.hitRegions + scene.suppressedHitRegions
        knownSensitiveIDs.formUnion(scene.inspectorRedactedRegionIDs)
        for r in allRegions where r.isSecure || r.redactInInspector {
            knownSensitiveIDs.insert(r.id)
            knownSensitiveIDs.insert(r.actionID)
        }
        if activeTextInputIsSensitive, let id = activeTextInputID {
            knownSensitiveIDs.insert(id)
        }
        if delegateIsSecure, let did = delegateIdentity {
            knownSensitiveDelegateIDs.insert(did)
        }
        // Resolve effective delegate sensitivity from both current security AND historical delegate identity
        // BEFORE populating region IDs and computing transitive alias closure.
        let effectiveDelegateSensitive = delegateIsSecure
            || (delegateIdentity.map { knownSensitiveDelegateIDs.contains($0) } ?? false)
            || (delegateRegionID.map { knownSensitiveIDs.contains($0) } ?? false)
        if effectiveDelegateSensitive {
            if let did = delegateIdentity {
                knownSensitiveDelegateIDs.insert(did)
            }
            if let id = delegateRegionID {
                knownSensitiveIDs.insert(id)
            } else {
                // Fail closed when a secure delegate omits its region ID.
                if let activeID = activeTextInputID { knownSensitiveIDs.insert(activeID) }
                if let focusedID = focusedElementID { knownSensitiveIDs.insert(focusedID) }
                for r in allRegions where r.isFocused || r.role == .textField || r.role == .textArea || r.role == .searchField {
                    knownSensitiveIDs.insert(r.id)
                    knownSensitiveIDs.insert(r.actionID)
                }
            }
        }
        // Propagate sensitivity transitively across both active and suppressed regions sharing id/actionID aliases.
        var changed = true
        while changed {
            changed = false
            for r in allRegions where knownSensitiveIDs.contains(r.id) || knownSensitiveIDs.contains(r.actionID) {
                if knownSensitiveIDs.insert(r.id).inserted { changed = true }
                if knownSensitiveIDs.insert(r.actionID).inserted { changed = true }
            }
        }
    }

    public func isDelegateSensitive(
        delegateIsSecure: Bool = false,
        delegateRegionID: String? = nil,
        delegateIdentity: UInt? = nil,
        in scene: RenderScene?
    ) -> Bool {
        if delegateIsSecure { return true }
        if let did = delegateIdentity, knownSensitiveDelegateIDs.contains(did) { return true }
        if let id = delegateRegionID, isIDSensitive(id, in: scene) { return true }
        return false
    }

    public func isIDSensitive(_ candidateID: String, in scene: RenderScene?) -> Bool {
        if knownSensitiveIDs.contains(candidateID) { return true }
        guard let scene else { return false }
        if scene.inspectorRedactedRegionIDs.contains(candidateID) { return true }
        for r in scene.hitRegions where (r.id == candidateID || r.actionID == candidateID) && (r.isSecure || r.redactInInspector) {
            return true
        }
        for r in scene.suppressedHitRegions where (r.id == candidateID || r.actionID == candidateID) && (r.isSecure || r.redactInInspector) {
            return true
        }
        return false
    }

    /// O(1) finalized set-membership check for callers that have already called `record(scene:)`
    /// (avoids O(N²) scans across large scenes while preserving full transitive alias closure).
    @inline(__always)
    public func isRecordedRegionSensitive(_ r: HitRegion) -> Bool {
        r.isSecure || r.redactInInspector || knownSensitiveIDs.contains(r.id) || knownSensitiveIDs.contains(r.actionID)
    }

    public func isRegionSensitive(_ r: HitRegion, in scene: RenderScene?) -> Bool {
        if r.isSecure || r.redactInInspector { return true }
        return isIDSensitive(r.id, in: scene) || isIDSensitive(r.actionID, in: scene)
    }

    public func isActiveInputSensitive(
        scene: RenderScene?,
        activeTextInputID: String? = nil,
        activeTextInputIsSensitive: Bool = false,
        delegateIsSecure: Bool = false,
        delegateRegionID: String? = nil,
        delegateIdentity: UInt? = nil,
        focusedElementID: String? = nil
    ) -> Bool {
        if activeTextInputIsSensitive || isDelegateSensitive(
            delegateIsSecure: delegateIsSecure,
            delegateRegionID: delegateRegionID,
            delegateIdentity: delegateIdentity,
            in: scene
        ) {
            return true
        }
        if let id = activeTextInputID, isIDSensitive(id, in: scene) { return true }
        if let id = focusedElementID, isIDSensitive(id, in: scene) { return true }
        if let scene {
            for r in scene.hitRegions + scene.suppressedHitRegions where r.isFocused && isRegionSensitive(r, in: scene) {
                return true
            }
        }
        return false
    }
}

// MARK: - Unified Interaction Target & Pointer State Machine

/// Platform-neutral interaction surface implemented by macOS `ZeroKitCanvasView` so live mouse input,
/// `TestHarness`, and `--agent-inspect` execute identical hit-testing, `NSButton`-style press-track-release
/// tracking, controller drag claims, and action dispatch semantics.
@MainActor
public protocol ZeroKitInteractionTarget: AnyObject {
    var currentScene: RenderScene? { get }
    var activeModalMinZOrder: Int? { get }
    var viewportPt: CGSize { get }
    var isKeyboardFocusable: Bool { get }
    var focusedElementID: String? { get set }
    var hoveredElementID: String? { get }
    var pointerPt: CGPoint? { get }
    var activeTextInputElementID: String? { get }
    var isActiveTextInputSecure: Bool { get }

    func setDriverPointer(_ pt: CGPoint?, hoveredID: String?)
    func clearKeyboardFocusRing()
    func isWindowDragRegion(pointPt: CGPoint) -> Bool
    func dispatchPointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool
    func dispatchPointerDrag(pointPt: CGPoint)
    func dispatchPointerUp(pointPt: CGPoint, cancelled: Bool)
    func dispatchHover(id: String?, pointerPt: CGPoint?)
    func dispatchAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int)
    func requestDriverRender(immediateWake: Bool)
}

public extension ZeroKitInteractionTarget {
    var isActiveTextInputSecure: Bool {
        guard let scene = currentScene else { return false }
        if let activeID = activeTextInputElementID {
            if scene.inspectorRedactedRegionIDs.contains(activeID) { return true }
            if let region = scene.hitRegions.first(where: { $0.id == activeID }) {
                return region.isSecure || region.redactInInspector
            }
        }
        if let fid = focusedElementID {
            if scene.inspectorRedactedRegionIDs.contains(fid) { return true }
            if let region = scene.hitRegions.first(where: { $0.id == fid }) {
                return region.isSecure || region.redactInInspector
            }
        }
        return false
    }

    func isWindowDragRegion(pointPt: CGPoint) -> Bool { false }
}

/// Shared pointer-tracking state machine guaranteeing parity across real macOS mouse input,
/// `TestHarness`, and `--agent-inspect`.
@MainActor
public final class ZeroKitPointerTracker {
    public enum DownOutcome: Equatable, Sendable {
        case claimedByController
        case trackingHit(id: String, actionID: String)
        case dispatchedImmediateAction(id: String, actionID: String)
        case windowDragRegion
        case missed
    }

    public enum UpOutcome: Equatable, Sendable {
        case endedControllerDrag
        case activatedTrackedHit(id: String, actionID: String)
        case cancelledTrackedHit(id: String)
        case none
    }

    public private(set) var isPointerDragging: Bool = false
    public private(set) var trackingHitID: String?
    public private(set) var trackingHitActionID: String?
    public private(set) var trackingHitRole: AXRole?
    public private(set) var trackingMouseDownPt: CGPoint = .zero
    public private(set) var trackingHitModifiers: KeyModifiers = []
    public private(set) var trackingHitClickCount: Int = 1
    public private(set) var isTrackingHitInside: Bool = false

    /// Maximum pointer movement allowed on `.card` regions before a press cancels click activation.
    public var cardDragTolerancePt: CGFloat = 5.0

    public var pressedElementID: String? {
        isTrackingHitInside ? trackingHitID : nil
    }

    public var isTrackingButton: Bool {
        trackingHitID != nil
    }

    public init() {}

    /// Roles that follow native macOS `NSButton` press-track-release semantics: highlight on down,
    /// unhighlight when dragged outside, and fire action on up only if released inside bounds.
    public static func tracksPointerUpAction(_ role: AXRole) -> Bool {
        switch role {
        case .button, .toggle, .toggleChip, .tab, .radioButton, .link, .pageDot, .disclosure, .card:
            return true
        default:
            return false
        }
    }

    public func reset() {
        isPointerDragging = false
        trackingHitID = nil
        trackingHitActionID = nil
        trackingHitRole = nil
        trackingMouseDownPt = .zero
        trackingHitModifiers = []
        trackingHitClickCount = 1
        isTrackingHitInside = false
    }

    /// Cancels any active drag or tracked press, invoking `dispatchPointerUp(..., cancelled: true)`
    /// only if the controller actually claimed the pointer-down.
    public func cancel(at pointPt: CGPoint = .zero, on target: ZeroKitInteractionTarget) {
        let wasDragging = isPointerDragging
        reset()
        if wasDragging {
            target.dispatchPointerUp(pointPt: pointPt, cancelled: true)
        }
    }

    @discardableResult
    public func pointerDown(
        at pointPt: CGPoint,
        clickCount: Int = 1,
        modifiers: KeyModifiers = [],
        on target: ZeroKitInteractionTarget
    ) -> DownOutcome {
        target.setDriverPointer(pointPt, hoveredID: target.hoveredElementID)
        target.clearKeyboardFocusRing()

        let minZ = target.activeModalMinZOrder
        let initialHit = target.currentScene?.hitTest(pointPt: pointPt, minZOrder: minZ)

        // Always give the controller first crack at `dispatchPointerDown` with real clickCount & modifiers
        // (supporting both `OverlayManager` click-outside dismissal AND modal-owned canvas drags without HitRegions),
        // while guaranteeing matching drag/release/cancel tracking for every claim.
        if target.dispatchPointerDown(pointPt: pointPt, clickCount: clickCount, modifiers: modifiers) {
            isPointerDragging = true
            trackingMouseDownPt = pointPt
            if target.isKeyboardFocusable {
                if let activeID = target.activeTextInputElementID {
                    target.focusedElementID = activeID
                } else if let initialHit {
                    target.focusedElementID = initialHit.id
                }
            }
            target.requestDriverRender(immediateWake: true)
            return .claimedByController
        }

        if minZ != nil && initialHit == nil {
            return .missed
        }

        if let hit = initialHit {
            if target.activeModalMinZOrder == nil && hit.role == .group && target.isWindowDragRegion(pointPt: pointPt) {
                return .windowDragRegion
            }
            if target.isKeyboardFocusable {
                target.focusedElementID = hit.id
            }
            if Self.tracksPointerUpAction(hit.role) && hit.isEnabled {
                trackingHitID = hit.id
                trackingHitActionID = hit.actionID
                trackingHitRole = hit.role
                trackingMouseDownPt = pointPt
                trackingHitModifiers = modifiers
                trackingHitClickCount = clickCount
                isTrackingHitInside = true
                target.setDriverPointer(pointPt, hoveredID: hit.actionID)
                target.requestDriverRender(immediateWake: true)
                return .trackingHit(id: hit.id, actionID: hit.actionID)
            }
            target.dispatchAction(id: hit.actionID, pointPt: pointPt, modifiers: modifiers, clickCount: clickCount)
            target.requestDriverRender(immediateWake: true)
            return .dispatchedImmediateAction(id: hit.id, actionID: hit.actionID)
        }

        if target.activeModalMinZOrder == nil && target.isWindowDragRegion(pointPt: pointPt) {
            return .windowDragRegion
        }
        return .missed
    }

    public func pointerMove(to pointPt: CGPoint, on target: ZeroKitInteractionTarget) {
        if let tid = trackingHitID {
            let tAction = trackingHitActionID ?? tid
            let inside: Bool
            if trackingHitRole == .card && hypot(pointPt.x - trackingMouseDownPt.x, pointPt.y - trackingMouseDownPt.y) > cardDragTolerancePt {
                inside = false
            } else {
                inside = (target.currentScene?.hitTest(pointPt: pointPt, minZOrder: target.activeModalMinZOrder)?.id == tid)
            }
            if inside != isTrackingHitInside || target.hoveredElementID != (inside ? tAction : nil) {
                isTrackingHitInside = inside
                target.setDriverPointer(pointPt, hoveredID: inside ? tAction : nil)
                target.requestDriverRender(immediateWake: true)
            } else {
                target.setDriverPointer(pointPt, hoveredID: target.hoveredElementID)
                if inside {
                    // Keep pointer-localized interactive glass glow tracking the cursor at 120 Hz while dragging inside a pressed button.
                    target.requestDriverRender(immediateWake: false)
                }
            }
            return
        }
        if isPointerDragging {
            target.setDriverPointer(pointPt, hoveredID: target.hoveredElementID)
            target.dispatchPointerDrag(pointPt: pointPt)
            target.requestDriverRender(immediateWake: false)
            return
        }
        let hit = target.currentScene?.hitTest(pointPt: pointPt, minZOrder: target.activeModalMinZOrder)
        target.setDriverPointer(pointPt, hoveredID: hit?.actionID)
        target.dispatchHover(id: hit?.actionID, pointerPt: pointPt)
    }

    @discardableResult
    public func pointerUp(
        at pointPt: CGPoint,
        cancelled: Bool = false,
        on target: ZeroKitInteractionTarget
    ) -> UpOutcome {
        if let tid = trackingHitID {
            let actionID = trackingHitActionID ?? tid
            let mods = trackingHitModifiers
            let clicks = trackingHitClickCount
            let role = trackingHitRole
            let downPt = trackingMouseDownPt
            trackingHitID = nil
            trackingHitActionID = nil
            trackingHitRole = nil
            isTrackingHitInside = false
            let hitNow = target.currentScene?.hitTest(pointPt: pointPt, minZOrder: target.activeModalMinZOrder)
            target.setDriverPointer(pointPt, hoveredID: hitNow?.actionID)
            let withinCardDragLimit = (role != .card) || (hypot(pointPt.x - downPt.x, pointPt.y - downPt.y) <= cardDragTolerancePt)
            if !cancelled && hitNow?.id == tid && withinCardDragLimit {
                target.dispatchAction(id: actionID, pointPt: pointPt, modifiers: mods, clickCount: clicks)
                target.requestDriverRender(immediateWake: true)
                return .activatedTrackedHit(id: tid, actionID: actionID)
            }
            target.requestDriverRender(immediateWake: true)
            return .cancelledTrackedHit(id: tid)
        }
        if isPointerDragging {
            isPointerDragging = false
            target.setDriverPointer(pointPt, hoveredID: target.hoveredElementID)
            target.dispatchPointerUp(pointPt: pointPt, cancelled: cancelled)
            target.requestDriverRender(immediateWake: false)
            return .endedControllerDrag
        }
        target.setDriverPointer(pointPt, hoveredID: target.hoveredElementID)
        return .none
    }

    /// Executes a complete click (`pointerDown` + `pointerUp`) through the exact same state machine
    /// used by live user input, ensuring `dispatchPointerUp` is NEVER called unless `dispatchPointerDown`
    /// actually claimed the interaction.
    @discardableResult
    public func click(
        at pointPt: CGPoint,
        clickCount: Int = 1,
        modifiers: KeyModifiers = [],
        on target: ZeroKitInteractionTarget
    ) -> Bool {
        let down = pointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers, on: target)
        switch down {
        case .claimedByController:
            _ = pointerUp(at: pointPt, cancelled: false, on: target)
            return true
        case .trackingHit:
            let up = pointerUp(at: pointPt, cancelled: false, on: target)
            if case .activatedTrackedHit = up { return true }
            return false
        case .dispatchedImmediateAction:
            return true
        case .windowDragRegion, .missed:
            return false
        }
    }

    /// Executes a smooth multi-step drag only when `dispatchPointerDown` accepts the gesture.
    /// Does NOT trigger immediate click actions on controls that reject drag claims.
    @discardableResult
    public func drag(
        from startPt: CGPoint,
        to endPt: CGPoint,
        steps: Int = 12,
        modifiers: KeyModifiers = [],
        on target: ZeroKitInteractionTarget,
        onStep: ((_ stepIndex: Int, _ totalSteps: Int, _ pointPt: CGPoint) -> Void)? = nil
    ) -> Bool {
        let count = max(1, min(600, steps))
        target.setDriverPointer(startPt, hoveredID: target.hoveredElementID)
        target.clearKeyboardFocusRing()
        let minZ = target.activeModalMinZOrder
        let initialHit = target.currentScene?.hitTest(pointPt: startPt, minZOrder: minZ)
        // Share exact controller-first claim semantics with `pointerDown` so modal-owned canvas drags
        // without HitRegions work identically across live input, `TestHarness.drag`, and `--agent-inspect`.
        guard target.dispatchPointerDown(pointPt: startPt, clickCount: 1, modifiers: modifiers) else {
            return false
        }
        isPointerDragging = true
        trackingMouseDownPt = startPt
        if target.isKeyboardFocusable {
            if let activeID = target.activeTextInputElementID {
                target.focusedElementID = activeID
            } else if let initialHit {
                target.focusedElementID = initialHit.id
            }
        }
        target.requestDriverRender(immediateWake: true)
        for i in 1...count {
            guard isPointerDragging else { return false }
            let u = Double(i) / Double(count)
            let smooth = u * u * (3.0 - 2.0 * u)
            let pt = CGPoint(
                x: startPt.x + (endPt.x - startPt.x) * smooth,
                y: startPt.y + (endPt.y - startPt.y) * smooth
            )
            pointerMove(to: pt, on: target)
            onStep?(i, count, pt)
        }
        guard isPointerDragging else { return false }
        _ = pointerUp(at: endPt, cancelled: false, on: target)
        return true
    }
}

// MARK: - Input-to-Presentation Latency Ring

/// Thread-safe bounded latency ring measuring hardware input-event timestamp to Metal
/// `MTLDrawable.presentedTime` latency in milliseconds (`p50` / `p95` / `max`).
///
/// Associates each pending input event with the exact GPU `submissionID` that incorporates it
/// so overlapping pipelined drawables never consume a later input's timestamp or clear it on
/// out-of-order/delayed callbacks.
public final class ZeroKitInputLatencyTracker: @unchecked Sendable {
    public struct Summary: Equatable, Sendable {
        public let sampleCount: Int
        public let p50Ms: Double
        public let p95Ms: Double
        public let maxMs: Double
    }

    private let lock = NSLock()
    private let capacity: Int
    private var samplesMs: [Double] = []
    private var writeIndex: Int = 0
    private var pendingInputTimestamp: CFTimeInterval?
    private var submissionInputs: [UInt64: CFTimeInterval] = [:]
    private var earlyPresentations: [UInt64: CFTimeInterval] = [:]

    public init(capacity: Int = 128) {
        self.capacity = max(8, capacity)
        self.samplesMs.reserveCapacity(self.capacity)
    }

    private func recordDeltaLocked(inputT: CFTimeInterval, presentedT: CFTimeInterval) {
        let deltaMs = (presentedT - inputT) * 1000.0
        guard deltaMs >= 0.0, deltaMs <= 1000.0 else { return }
        if samplesMs.count < capacity {
            samplesMs.append(deltaMs)
        } else {
            samplesMs[writeIndex] = deltaMs
            writeIndex = (writeIndex + 1) % capacity
        }
    }

    /// Marks the hardware timestamp of an incoming pointer/touch/key event.
    public func markInput(timestamp: CFTimeInterval) {
        guard timestamp.isFinite, timestamp > 0 else { return }
        lock.lock()
        pendingInputTimestamp = timestamp
        lock.unlock()
    }

    /// Attaches any pending input timestamp to the GPU frame submission that rendered the response.
    /// Reconciles immediately if that `submissionID` already fired an early/synchronous presentation callback.
    public func bindPendingInput(toSubmissionID submissionID: UInt64) {
        guard submissionID > 0 else { return }
        lock.lock()
        if let inputT = pendingInputTimestamp {
            pendingInputTimestamp = nil
            if let earlyPresentedT = earlyPresentations.removeValue(forKey: submissionID) {
                recordDeltaLocked(inputT: inputT, presentedT: earlyPresentedT)
            } else {
                submissionInputs[submissionID] = inputT
                if submissionInputs.count > 32 {
                    let oldest = submissionInputs.keys.sorted().prefix(submissionInputs.count - 32)
                    for k in oldest { submissionInputs.removeValue(forKey: k) }
                }
            }
        } else {
            earlyPresentations.removeValue(forKey: submissionID)
        }
        lock.unlock()
    }

    /// Records `presentedTimestamp` from `MTLDrawable.addPresentedHandler` for an exact `submissionID`.
    /// Older in-flight submissions without a bound input are ignored without touching newer pending inputs;
    /// early callbacks arriving before `bindPendingInput` are buffered by `submissionID` for reconciliation.
    public func recordPresentation(submissionID: UInt64, presentedTimestamp: CFTimeInterval) {
        guard submissionID > 0, presentedTimestamp.isFinite, presentedTimestamp > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if let inputT = submissionInputs.removeValue(forKey: submissionID) {
            recordDeltaLocked(inputT: inputT, presentedT: presentedTimestamp)
            return
        }
        // Only stash as an early presentation if a pending input could still bind to this submission.
        if pendingInputTimestamp != nil {
            earlyPresentations[submissionID] = presentedTimestamp
            if earlyPresentations.count > 32 {
                let oldest = earlyPresentations.keys.sorted().prefix(earlyPresentations.count - 32)
                for k in oldest { earlyPresentations.removeValue(forKey: k) }
            }
        }
    }

    /// Convenience single-frame presentation helper when no pipelined `submissionID` is tracked.
    /// Does NOT clear `pendingInputTimestamp` if `presentedTimestamp < inputT` (stale earlier frame).
    public func recordPresentation(presentedTimestamp: CFTimeInterval) {
        guard presentedTimestamp.isFinite, presentedTimestamp > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let inputT = pendingInputTimestamp else { return }
        let deltaMs = (presentedTimestamp - inputT) * 1000.0
        guard deltaMs >= 0.0 else { return }
        pendingInputTimestamp = nil
        recordDeltaLocked(inputT: inputT, presentedT: presentedTimestamp)
    }

    public func reset() {
        lock.lock()
        samplesMs.removeAll(keepingCapacity: true)
        writeIndex = 0
        pendingInputTimestamp = nil
        submissionInputs.removeAll(keepingCapacity: true)
        earlyPresentations.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    public func summary() -> Summary {
        lock.lock()
        let copy = samplesMs
        lock.unlock()
        guard !copy.isEmpty else {
            return Summary(sampleCount: 0, p50Ms: 0, p95Ms: 0, maxMs: 0)
        }
        let sorted = copy.sorted()
        let p50 = sorted[Int(Double(sorted.count - 1) * 0.50)]
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        return Summary(sampleCount: sorted.count, p50Ms: p50, p95Ms: p95, maxMs: sorted.last ?? 0)
    }
}
