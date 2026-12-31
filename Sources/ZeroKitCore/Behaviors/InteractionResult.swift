/// Where a value change originated. Behaviors leave `InteractionResult.source` `nil` when they cannot know
/// (pointer and touch hosts share the same entry points); callers may stamp it.
public enum ChangeSource: UInt8, Equatable, Hashable, Sendable {
    case pointer
    case touch
    case keyboard
    case accessibility
    case paste
    case programmatic
    case agent
}

/// Lifecycle phase of a continuous interaction (slider scrub, switch drag, divider resize).
public enum InteractionPhase: UInt8, Equatable, Hashable, Sendable {
    case began
    case changed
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
    public var source: ChangeSource?

    public init(handled: Bool, valueChanged: Bool, phase: InteractionPhase?, source: ChangeSource? = nil) {
        self.handled = handled
        self.valueChanged = valueChanged
        self.phase = phase
        self.source = source
    }

    /// The behavior did not own the event (e.g. pointer-up with no active drag).
    public static let ignored = InteractionResult(handled: false, valueChanged: false, phase: nil)

    /// The behavior captured the pointer; the value has not changed yet.
    public static func began(source: ChangeSource? = nil) -> InteractionResult {
        InteractionResult(handled: true, valueChanged: false, phase: .began, source: source)
    }

    public static func committed(valueChanged: Bool, source: ChangeSource? = nil) -> InteractionResult {
        InteractionResult(handled: true, valueChanged: valueChanged, phase: .committed, source: source)
    }

    public static func cancelled(valueChanged: Bool, source: ChangeSource? = nil) -> InteractionResult {
        InteractionResult(handled: true, valueChanged: valueChanged, phase: .cancelled, source: source)
    }

    public var isCommitted: Bool { phase == .committed }
    public var isCancelled: Bool { phase == .cancelled }
}
