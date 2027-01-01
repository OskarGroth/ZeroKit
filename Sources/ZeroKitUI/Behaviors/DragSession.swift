import CoreGraphics
import ZeroKitCore

/// Allocation-free pointer drag lifecycle shared by continuous controls: origin, movement, and tap-vs-drag threshold.
/// Values, clamping, and rollback stay with the owning behavior.
public struct DragSession: Equatable, Sendable {
    public private(set) var origin: CGPoint = .zero
    public private(set) var previousPoint: CGPoint = .zero
    public private(set) var currentPoint: CGPoint = .zero
    /// Distance the pointer must exceed before the press becomes a drag.
    public var thresholdPt: CGFloat
    /// Restricts the threshold to one axis so cross-axis jitter still counts as a tap. `nil` measures any direction.
    public var axis: ControlOrientation?
    /// Latches `true` once the threshold is exceeded, and stays `true` if the pointer returns to `origin`.
    public private(set) var moved: Bool = false
    public private(set) var isActive: Bool = false

    public init(thresholdPt: CGFloat = 3, axis: ControlOrientation? = nil) {
        self.thresholdPt = max(0, thresholdPt)
        self.axis = axis
    }

    /// Offset from `origin` to `currentPoint`.
    public var translation: CGSize {
        CGSize(width: currentPoint.x - origin.x, height: currentPoint.y - origin.y)
    }

    /// Offset from `previousPoint` to `currentPoint`.
    public var delta: CGSize {
        CGSize(width: currentPoint.x - previousPoint.x, height: currentPoint.y - previousPoint.y)
    }

    public mutating func begin(at point: CGPoint) {
        origin = point
        previousPoint = point
        currentPoint = point
        moved = false
        isActive = true
    }

    /// Tracks the pointer; returns `true` while the press counts as a drag.
    @discardableResult
    public mutating func update(to point: CGPoint) -> Bool {
        guard isActive else { return false }
        previousPoint = currentPoint
        currentPoint = point
        if !moved {
            let distance: CGFloat = switch axis {
            case .horizontal: abs(translation.width)
            case .vertical: abs(translation.height)
            case nil: hypot(translation.width, translation.height)
            }
            moved = distance > thresholdPt
        }
        return moved
    }

    /// Ends the session; returns `true` when it was a drag rather than a tap.
    @discardableResult
    public mutating func end() -> Bool {
        let wasDrag = isActive && moved
        cancel()
        return wasDrag
    }

    /// Ends the session and discards its movement.
    public mutating func cancel() {
        isActive = false
        moved = false
    }
}
