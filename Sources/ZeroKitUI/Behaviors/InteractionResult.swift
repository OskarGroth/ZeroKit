import ZeroKitCore
/// Lifecycle phase of a continuous interaction (slider scrub, switch drag, divider resize).
public enum InteractionPhase: UInt8, Equatable, Hashable, Sendable {
    case began
    case committed
    case cancelled
}

/// Allocation-free outcome of a behavior event.
///
/// Persist or seal undo on `isCommitted`; restore app state on `isCancelled`.
public struct InteractionResult: Equatable, Sendable {
    /// `true` when the behavior owned the event.
    public var handled: Bool
    /// `.committed`: the final value differs from the pre-interaction value.
    /// `.cancelled`: rolling back moved the live value.
    public var valueChanged: Bool
    public var phase: InteractionPhase?

    public init(handled: Bool, valueChanged: Bool, phase: InteractionPhase?) {
        self.handled = handled
        self.valueChanged = valueChanged
        self.phase = phase
    }

    /// The behavior did not own the event (e.g. pointer-up with no active drag).
    public static let ignored = InteractionResult(handled: false, valueChanged: false, phase: nil)

    /// The behavior captured the pointer; the value has not changed yet.
    public static func began() -> InteractionResult {
        InteractionResult(handled: true, valueChanged: false, phase: .began)
    }

    public static func committed(valueChanged: Bool) -> InteractionResult {
        InteractionResult(handled: true, valueChanged: valueChanged, phase: .committed)
    }

    public static func cancelled(valueChanged: Bool) -> InteractionResult {
        InteractionResult(handled: true, valueChanged: valueChanged, phase: .cancelled)
    }

    public var isCommitted: Bool { phase == .committed }
    public var isCancelled: Bool { phase == .cancelled }
}
