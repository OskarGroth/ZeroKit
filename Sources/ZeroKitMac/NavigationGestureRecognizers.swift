#if os(macOS)
import Foundation
import ZeroKitCore

/// Phase abstraction for precise trackpad scroll events (strictly AppKit/UIKit-free).
public enum TrackpadScrollGesturePhase: Equatable, Sendable {
    case began
    case changed
    case ended
    case cancelled
    case none
}

/// Pure edge-triggered Force Touch (`stage == 1 -> stage >= 2`) transition detector with a
/// once-per-press latch so sustained deep pressure (or `2 -> 1 -> 2` oscillation before release)
/// never re-triggers until the finger lifts (`stage <= 0`).
public struct ForceTouchStageLatch: Equatable, Sendable {
    public private(set) var lastStage: Int = 0
    public private(set) var hasTriggeredForCurrentPress: Bool = false

    public init() {}

    public mutating func reset() {
        lastStage = 0
        hasTriggeredForCurrentPress = false
    }

    /// Processes a Force Touch `stage` (`0` = released, `1` = primary click, `2+` = deep click).
    /// Returns `true` strictly once on a clean `stage == 1 -> stage >= 2` transition per press.
    @discardableResult
    public mutating func update(stage: Int) -> Bool {
        if stage <= 0 {
            lastStage = 0
            hasTriggeredForCurrentPress = false
            return false
        }
        let shouldFire = !hasTriggeredForCurrentPress && lastStage == 1 && stage >= 2
        if shouldFire {
            hasTriggeredForCurrentPress = true
        }
        lastStage = stage
        return shouldFire
    }
}

/// Discriminates an intentional two-finger rightward trackpad swipe-back from normal vertical
/// scrolling, leftward swipes, non-zero horizontal scroll offsets, and post-release momentum flings.
///
/// Honors `isDirectionInvertedFromDevice` (macOS Natural Scrolling vs. Traditional Scrolling),
/// ignores non-precise mouse wheels and momentum phases, yields cleanly to horizontally scrollable
/// regions, and exposes normalized `progress` (`0...1`) for interactive edge-indicator feedback.
public struct TrackpadSwipeBackRecognizer: Equatable, Sendable {
    /// Minimum physical rightward horizontal travel in points to trigger swipe-back.
    public let triggerThresholdPt: Double
    /// Minimum horizontal-to-vertical dominance ratio (`accumulatedRightX > accumulatedAbsY * ratio`).
    public let horizontalDominanceRatio: Double

    public private(set) var isTracking: Bool = false
    public private(set) var accumulatedRightX: Double = 0
    public private(set) var accumulatedAbsY: Double = 0
    public private(set) var isDisqualified: Bool = false
    public private(set) var hasTriggeredForGesture: Bool = false

    /// Normalized swipe-back progress in `0...1` while actively tracking an eligible rightward swipe.
    public var progress: Double {
        guard isTracking, !isDisqualified else { return 0 }
        return min(1.0, max(0.0, accumulatedRightX / triggerThresholdPt))
    }

    public init(
        triggerThresholdPt: Double = 54.0,
        horizontalDominanceRatio: Double = 1.6
    ) {
        self.triggerThresholdPt = max(16.0, triggerThresholdPt)
        self.horizontalDominanceRatio = max(1.0, horizontalDominanceRatio)
    }

    public mutating func reset() {
        isTracking = false
        accumulatedRightX = 0
        accumulatedAbsY = 0
        isDisqualified = false
        hasTriggeredForGesture = false
    }

    /// Processes one scroll event and returns `true` strictly once per gesture when a clean
    /// rightward two-finger swipe-back crosses `triggerThresholdPt`.
    ///
    /// - Parameters:
    ///   - deltaX: Raw `NSEvent.scrollingDeltaX`.
    ///   - deltaY: Raw `NSEvent.scrollingDeltaY`.
    ///   - isDirectionInvertedFromDevice: `NSEvent.isDirectionInvertedFromDevice` (`true` for macOS Natural Scrolling).
    ///   - hasPreciseDeltas: `NSEvent.hasPreciseScrollingDeltas` (must be `true`; discrete mouse wheels are ignored).
    ///   - phase: Touch phase of the scroll gesture.
    ///   - isMomentum: `true` if `NSEvent.momentumPhase != []` (always ignored).
    ///   - isEligibleSurface: `true` iff the pointer hovers an unwindable surface (and NOT a horizontally scrollable region).
    ///   - horizontalScrollOriginX: Current horizontal scroll offset of the hovered surface (`<= 0.5` required).
    @discardableResult
    public mutating func processScroll(
        deltaX: Double,
        deltaY: Double,
        isDirectionInvertedFromDevice: Bool,
        hasPreciseDeltas: Bool,
        phase: TrackpadScrollGesturePhase,
        isMomentum: Bool,
        isEligibleSurface: Bool,
        horizontalScrollOriginX: Double = 0
    ) -> Bool {
        if isMomentum || !hasPreciseDeltas {
            return false
        }

        switch phase {
        case .began:
            reset()
            guard isEligibleSurface, horizontalScrollOriginX <= 0.5 else {
                isDisqualified = true
                return false
            }
            isTracking = true

        case .changed:
            if !isTracking {
                guard isEligibleSurface, horizontalScrollOriginX <= 0.5 else {
                    isDisqualified = true
                    return false
                }
                isTracking = true
            }

        case .ended:
            let didTrigger = evaluatePendingDelta(
                deltaX: deltaX,
                deltaY: deltaY,
                isDirectionInvertedFromDevice: isDirectionInvertedFromDevice,
                isEligibleSurface: isEligibleSurface,
                horizontalScrollOriginX: horizontalScrollOriginX
            )
            reset()
            return didTrigger

        case .cancelled:
            reset()
            return false

        case .none:
            return false
        }

        return evaluatePendingDelta(
            deltaX: deltaX,
            deltaY: deltaY,
            isDirectionInvertedFromDevice: isDirectionInvertedFromDevice,
            isEligibleSurface: isEligibleSurface,
            horizontalScrollOriginX: horizontalScrollOriginX
        )
    }

    private mutating func evaluatePendingDelta(
        deltaX: Double,
        deltaY: Double,
        isDirectionInvertedFromDevice: Bool,
        isEligibleSurface: Bool,
        horizontalScrollOriginX: Double
    ) -> Bool {
        guard isTracking, !isDisqualified, !hasTriggeredForGesture else {
            return false
        }
        guard isEligibleSurface, horizontalScrollOriginX <= 0.5 else {
            isDisqualified = true
            return false
        }

        // Physical rightward finger motion is positive in both Natural and Traditional scrolling.
        let physicalRightDeltaX = isDirectionInvertedFromDevice ? deltaX : -deltaX
        accumulatedRightX += physicalRightDeltaX
        accumulatedAbsY += abs(deltaY)

        // Disqualify immediately if the user is scrolling vertically or swiping clearly leftward.
        if accumulatedAbsY > 18.0 && accumulatedAbsY > abs(accumulatedRightX) * 0.85 {
            isDisqualified = true
            return false
        }
        if accumulatedRightX < -18.0 {
            isDisqualified = true
            return false
        }

        if accumulatedRightX >= triggerThresholdPt
            && accumulatedRightX > accumulatedAbsY * horizontalDominanceRatio {
            hasTriggeredForGesture = true
            return true
        }
        return false
    }
}

#endif
