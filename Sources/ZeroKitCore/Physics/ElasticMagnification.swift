import CoreGraphics
import Foundation

/// Elastic pinch-to-magnify physics primitive with asymptotic `tanh` rubber-band resistance,
/// optional discrete density stepping, and a 120 Hz damped-spring rebound back to `1.0×`.
///
/// Supports two interaction modes out of the box:
/// 1. **Pure elastic zoom nudge** (`onStep == nil` or returning `false`): pinching smoothly
///    stretches content up to `1.0 ± maxElasticScale` (default `±3%`) via `tanh` resistance
///    around the viewport center (or optional `anchorPt`), then rubber-bands back to `1.0×` on release.
/// 2. **Stepped density zoom with elastic boundaries** (`onStep` returning `true` while a
///    zoom-in `+1` or zoom-out `-1` density step is applied): accumulates magnification
///    progress with live elastic preview, invokes `onStep(direction)` when crossing
///    `±stepThreshold` (default `0.5`), rebounds smoothly after each step, and falls back to
///    asymptotic rubber-banding at min/max bounds.
///
/// Integrates directly with `RenderContext.withElasticMagnification(_:in:pivotPt:_:)` so
/// UI rects, Liquid Glass, cards, Retina glyphs, and `HitRegion`s scale elastically on the GPU
/// with zero `GlyphAtlas` churn, and settles cleanly to `isActive == false` for `0 Hz` idle.
public struct ElasticMagnification: Equatable, Sendable {
    /// Discrete density/zoom step emitted when accumulated pinch crosses `±stepThreshold`.
    public struct StepEvent: Equatable, Sendable {
        /// `+1` for zoom in (larger items / fewer columns), `-1` for zoom out (smaller items / more columns).
        public let direction: Int
        /// `true` when the gesture crossed `stepThreshold` and `canStep(direction)` allowed the step.
        public let didStep: Bool
        /// Recommends a subtle alignment haptic tick on the host platform (e.g. `.alignment`).
        public let shouldTriggerHaptic: Bool

        public init(direction: Int, didStep: Bool, shouldTriggerHaptic: Bool) {
            self.direction = direction
            self.didStep = didStep
            self.shouldTriggerHaptic = shouldTriggerHaptic
        }
    }

    /// Maximum asymptotic scale offset from `1.0` (default `0.03` = `±3%`).
    public var maxElasticScale: Float
    /// Accumulated magnification delta required to trigger one discrete step (default `0.5`).
    public var stepThreshold: Float
    /// Current accumulated pinch remainder (reset on gesture begin/end).
    public private(set) var remainder: Float = 0
    /// `true` while a pinch gesture is actively tracking.
    public private(set) var isTracking: Bool = false
    /// Optional pinch center captured from the latest gesture event (in points).
    public private(set) var anchorPt: CGPoint? = nil

    private var spring: Spring1D
    private var isSpringReboundingDuringGesture: Bool = false

    private static let maxStepsPerEvent = 4
    private static let maxClampedRemainder: Float = 100.0
    private static let defaultSettleEpsilon: Float = 0.00025

    /// Current visual scale factor (`1.0` at rest; strictly bounded within `1.0 ± maxElasticScale`).
    public var scale: Float {
        let safeMax = maxElasticScale.isFinite ? max(0.0, min(0.25, maxElasticScale)) : 0.03
        let s = spring.position
        guard s.isFinite else { return 1.0 }
        return max(1.0 - safeMax, min(1.0 + safeMax, s))
    }

    /// `true` while the visual scale differs meaningfully from `1.0` (guards zero-cost render fast path).
    public var isVisualTransformActive: Bool {
        abs(scale - 1.0) > Self.defaultSettleEpsilon
    }

    /// `true` while either tracking a live pinch or settling the rebound spring back to `1.0`.
    /// Returns `false` once settled so hosts can suspend `CADisplayLink` to `0 Hz` idle.
    public var isActive: Bool {
        isTracking
            || abs(spring.positionD - spring.targetD) > Double(spring.epsilon)
            || abs(spring.velocityD) > Double(spring.epsilon) * 4.0
    }

    /// Creates an elastic magnification controller tuned for macOS/iOS trackpad and touch pinch.
    /// Defaults (`maxElasticScale: 0.03`, `stepThreshold: 0.5`, `stiffness: 420`, `damping: 31`,
    /// ζ ≈ 0.756) deliver a subtle ±3% asymptotic zoom nudge with a crisp tactile rubber-band settle.
    public init(
        maxElasticScale: Float = 0.03,
        stepThreshold: Float = 0.5,
        stiffness: Float = 420.0,
        damping: Float = 31.0,
        epsilon: Float = 0.00025
    ) {
        let safeMax = maxElasticScale.isFinite ? max(0.0, min(0.25, maxElasticScale)) : 0.03
        let safeThreshold = stepThreshold.isFinite ? max(0.05, stepThreshold) : 0.5
        let safeStiffness = stiffness.isFinite ? max(20.0, min(4000.0, stiffness)) : 420.0
        let safeDamping = damping.isFinite ? max(4.0, min(400.0, damping)) : 31.0
        let safeEpsilon = epsilon.isFinite ? max(1e-5, min(0.01, epsilon)) : 0.00025
        self.maxElasticScale = safeMax
        self.stepThreshold = safeThreshold
        self.spring = Spring1D(
            position: 1.0,
            target: 1.0,
            stiffness: safeStiffness,
            damping: safeDamping,
            epsilon: safeEpsilon
        )
    }

    /// Processes an incremental pinch magnification delta (`0` = no change, `+` = zoom in, `-` = zoom out).
    ///
    /// - Parameters:
    ///   - magnificationDelta: Incremental relative scale delta from the gesture recognizer.
    ///   - began: `true` on the opening event of a pinch gesture.
    ///   - ended: `true` when the gesture ends or is cancelled (triggers rubber-band rebound to `1.0`).
    ///   - anchorPt: Optional live gesture center in view points.
    ///   - reduceMotion: When `true`, suppresses elastic visual scaling and snaps cleanly to `1.0`
    ///     while still allowing discrete `onStep` density changes.
    ///   - onStep: Optional callback invoked whenever accumulated pinch crosses `±stepThreshold`
    ///     with `direction` (`+1` zoom in, `-1` zoom out). Apply the step and return `true` if
    ///     accepted, or return `false` at a boundary to immediately engage asymptotic rubber-banding.
    /// - Returns: Discrete `StepEvent`s applied during this event (empty when rubber-banding).
    @discardableResult
    public mutating func handlePinch(
        magnificationDelta: Float,
        began: Bool,
        ended: Bool,
        anchorPt: CGPoint? = nil,
        reduceMotion: Bool = false,
        onStep: ((Int) -> Bool)? = nil
    ) -> [StepEvent] {
        let delta: Float = magnificationDelta.isFinite ? magnificationDelta : 0
        let safeThreshold = stepThreshold.isFinite ? max(0.05, stepThreshold) : 0.5
        let safeMax = maxElasticScale.isFinite ? max(0.0, min(0.25, maxElasticScale)) : 0.03

        if let pt = anchorPt, pt.x.isFinite, pt.y.isFinite {
            self.anchorPt = pt
        }

        if began {
            isTracking = true
            isSpringReboundingDuringGesture = false
            remainder = 0
        }

        if ended {
            let wasTracking = isTracking
            isTracking = false
            isSpringReboundingDuringGesture = false
            remainder = 0
            let clampedCurrent = scale
            if reduceMotion || (!wasTracking && abs(clampedCurrent - 1.0) <= spring.epsilon) {
                spring.snap(to: 1.0)
            } else {
                spring.snap(to: clampedCurrent)
                spring.animate(to: 1.0)
            }
            return []
        }

        if !isTracking {
            isTracking = true
        }

        remainder = max(-Self.maxClampedRemainder, min(Self.maxClampedRemainder, remainder + delta))

        var events: [StepEvent] = []
        if let onStep {
            var stepsTaken = 0
            while stepsTaken < Self.maxStepsPerEvent && abs(remainder) >= safeThreshold {
                let dir = remainder > 0 ? 1 : -1
                if onStep(dir) {
                    events.append(StepEvent(direction: dir, didStep: true, shouldTriggerHaptic: true))
                    remainder -= Float(dir) * safeThreshold
                    stepsTaken += 1
                } else {
                    break
                }
            }
        }

        let previewScale: Float = reduceMotion
            ? 1.0
            : (1.0 + tanhf(remainder / safeThreshold) * safeMax)

        if reduceMotion {
            isSpringReboundingDuringGesture = false
            spring.snap(to: 1.0)
        } else if !events.isEmpty {
            // Smoothly spring-settle from the pre-step elastic peak to the post-step preview
            // instead of popping in a single frame while fingers remain on the trackpad.
            let clampedCurrent = scale
            if abs(clampedCurrent - previewScale) > max(spring.epsilon * 3.0, 0.0008) {
                spring.snap(to: clampedCurrent)
                spring.animate(to: previewScale)
                isSpringReboundingDuringGesture = true
            } else {
                isSpringReboundingDuringGesture = false
                spring.snap(to: previewScale)
            }
        } else if isSpringReboundingDuringGesture {
            spring.target = previewScale
            if abs(spring.position - previewScale) <= max(spring.epsilon * 3.0, 0.0008) {
                isSpringReboundingDuringGesture = false
                spring.snap(to: previewScale)
            }
        } else {
            spring.snap(to: previewScale)
        }

        return events
    }

    /// Advances the rebound spring by `dt` seconds. Returns `true` while still active so the host
    /// keeps rendering until settled at `1.0` (`false` enables `0 Hz` idle suspension).
    @discardableResult
    public mutating func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        if reduceMotion {
            if !isTracking {
                isSpringReboundingDuringGesture = false
                spring.snap(to: 1.0)
            }
            return isTracking
        }
        if isTracking {
            if isSpringReboundingDuringGesture {
                let stillMoving = spring.step(dt: dt)
                if !stillMoving {
                    isSpringReboundingDuringGesture = false
                }
                return true
            }
            return true
        }
        let stillMoving = spring.step(dt: dt)
        if !stillMoving {
            spring.snap(to: 1.0)
            anchorPt = nil
        }
        return stillMoving
    }

    /// Immediately cancels any active gesture or rebound and snaps cleanly back to `1.0`.
    public mutating func reset() {
        remainder = 0
        isTracking = false
        isSpringReboundingDuringGesture = false
        anchorPt = nil
        spring.snap(to: 1.0)
    }
}
