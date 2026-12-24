import CoreGraphics
import Foundation
import simd

/// Interruptible 120Hz velocity-preserving damped harmonic spring (`F = -k(x - target) - c*v`)
/// using <= 2ms substepped semi-implicit Euler integration in Float64 (`Double`) for unconditional
/// stability across 60–120Hz and zero Float32 ULP quantization stalls at large pixel coordinates.
public struct Spring1D: Equatable, Sendable {
    public var positionD: Double
    public var velocityD: Double
    public var targetD: Double
    public var stiffnessD: Double
    public var dampingD: Double
    public var epsilon: Float = 0.0005
    public private(set) var isGestureDriven: Bool = false
    private var lastGestureTime: Double = 0

    public var position: Float {
        get { Float(positionD) }
        set { positionD = Double(newValue) }
    }
    /// Convenience alias for `position`.
    public var value: Float {
        get { Float(positionD) }
        set { positionD = Double(newValue) }
    }
    public var velocity: Float {
        get { Float(velocityD) }
        set { velocityD = Double(newValue) }
    }
    public var target: Float {
        get { Float(targetD) }
        set { targetD = Double(newValue) }
    }
    public var stiffness: Float {
        get { Float(stiffnessD) }
        set { stiffnessD = Double(newValue) }
    }
    public var damping: Float {
        get { Float(dampingD) }
        set { dampingD = Double(newValue) }
    }

    public init(position: Float = 0, target: Float = 0, stiffness: Float = 280, damping: Float = 28, epsilon: Float = 0.0005) {
        self.positionD = Double(position)
        self.velocityD = 0
        self.targetD = Double(target)
        self.stiffnessD = Double(stiffness)
        self.dampingD = Double(damping)
        self.epsilon = epsilon
    }

    public init(
        value: Float,
        target: Float? = nil,
        velocity: Float = 0,
        stiffness: Float = 320,
        damping: Float = 32,
        epsilon: Float = 0.0005
    ) {
        self.positionD = Double(value)
        self.velocityD = Double(velocity)
        self.targetD = Double(target ?? value)
        self.stiffnessD = Double(stiffness)
        self.dampingD = Double(damping)
        self.epsilon = epsilon
    }

    /// SwiftUI-equivalent spring parameterized by `(response, dampingFraction)`.
    public static func apple(
        response: Float = 0.34,
        dampingFraction: Float = 0.86,
        initial: Float = 0,
        epsilon: Float = 0.0005
    ) -> Spring1D {
        let omega = (2.0 * Double.pi) / max(Double(response), 0.05)
        let k = omega * omega
        let c = 2.0 * Double(dampingFraction) * omega
        return Spring1D(position: initial, target: initial, stiffness: Float(k), damping: Float(c), epsilon: epsilon)
    }

    public static func cardHover(initial: Float = 0) -> Spring1D { .apple(response: 0.24, dampingFraction: 0.82, initial: initial) }
    public static func cardTilt(initial: Float = 0) -> Spring1D { .apple(response: 0.16, dampingFraction: 0.88, initial: initial) }
    public static func snappy(initial: Float = 0) -> Spring1D { .apple(response: 0.28, dampingFraction: 0.84, initial: initial) }
    public static func smooth(initial: Float = 0) -> Spring1D { .apple(response: 0.42, dampingFraction: 0.90, initial: initial) }

    public mutating func animate(to newTarget: Float, impulseVelocity: Float? = nil) {
        isGestureDriven = false
        targetD = Double(newTarget)
        if let v = impulseVelocity { velocityD = Double(v) }
    }

    public mutating func snap(to value: Float) {
        isGestureDriven = false
        let d = Double(value)
        positionD = d
        targetD = d
        velocityD = 0
    }

    public mutating func trackGesture(delta: Float, timestamp: Double, minVal: Float = 0, maxVal: Float = 1) {
        if !isGestureDriven {
            isGestureDriven = true
            lastGestureTime = timestamp
        }
        let dt = max(0.002, min(0.05, timestamp - lastGestureTime))
        lastGestureTime = timestamp
        let minD = Double(minVal), maxD = Double(maxVal), deltaD = Double(delta)
        let resisting = (positionD < minD && deltaD < 0) || (positionD > maxD && deltaD > 0)
        let applied = deltaD * (resisting ? 0.22 : 1.0)
        positionD = max(minD - 0.08, min(maxD + 0.08, positionD + applied))
        let instVel = applied / dt
        velocityD = velocityD * 0.42 + instVel * 0.58
    }

    @discardableResult
    public mutating func endGesture(snapTargets: (Float, Float) = (0, 1), velocityProjectionSec: Float = 0.14) -> Float {
        isGestureDriven = false
        let projected = positionD + velocityD * Double(velocityProjectionSec)
        let mid = (Double(snapTargets.0) + Double(snapTargets.1)) * 0.5
        let chosen = projected >= mid ? snapTargets.1 : snapTargets.0
        targetD = Double(chosen)
        velocityD = max(-9.0, min(9.0, velocityD))
        return chosen
    }

    public var isSettled: Bool {
        if isGestureDriven { return false }
        let posTol = max(Double(epsilon), abs(targetD) * 1e-6)
        let velTol = posTol * 10.0
        return abs(positionD - targetD) <= posTol && abs(velocityD) <= velTol
    }

    /// Steps the spring forward by `dt` seconds. Returns `true` if still animating.
    @discardableResult
    public mutating func step(dt rawDT: Float) -> Bool {
        if isGestureDriven { return true }
        if isSettled {
            positionD = targetD
            velocityD = 0
            return false
        }
        let dt = max(1.0 / 240.0, min(1.0 / 20.0, Double(rawDT)))
        let maxSubstep: Double = 0.002
        let substeps = max(1, Int(ceil(dt / maxSubstep)))
        let h = dt / Double(substeps)
        for _ in 0..<substeps {
            let force = -stiffnessD * (positionD - targetD) - dampingD * velocityD
            velocityD += force * h
            positionD += velocityD * h
        }
        if isSettled {
            positionD = targetD
            velocityD = 0
            return false
        }
        return true
    }
}

public enum ScrollAxisLock: Equatable, Sendable {
    case undecided
    case vertical
    case horizontal(zoneID: String)
}

/// 1D momentum + Apple `NSScrollView` hyperbolic rubber-band scroll physics for 120Hz trackpad and mouse-wheel input.
public struct ScrollAxisState: Equatable, Sendable {
    public var offset: Float = 0
    public var velocity: Float = 0
    public var contentExtent: Float = 0
    public var viewportExtent: Float = 0
    public var targetOffset: Float? = nil
    public var isGestureActive: Bool = false
    /// Tracks whether incoming OS momentum events should be ignored (e.g. after hitting an edge
    /// and handing off to the rubber-band bounce spring, or after snapping to an aligned target).
    public var ignoringMomentum: Bool = false
    /// Instantaneous velocity estimated from recent trackpad/momentum deltas (pt/s).
    public private(set) var lastInputVelocity: Float = 0
    private var lastInputTime: CFAbsoluteTime = 0
    /// When true, `targetOffset` was set by a discrete mouse-wheel notch (snappier critically-damped spring).
    private var isDiscreteWheelTarget: Bool = false
    /// Hardware HID event timestamp supplied by the host canvas for accurate velocity estimation
    /// immune to RunLoop event coalescing jitter.
    @MainActor
    public static var activeEventTimestamp: CFAbsoluteTime?

    public var maxOffset: Float { max(0, contentExtent - viewportExtent) }

    public var isOutOfBounds: Bool {
        offset < -0.25 || offset > maxOffset + 0.25
    }

    public var isAnimating: Bool {
        isGestureActive || targetOffset != nil || abs(velocity) > 1.5 || isOutOfBounds
    }

    public init(offset: Float = 0, contentExtent: Float = 0, viewportExtent: Float = 0) {
        self.offset = offset
        self.contentExtent = contentExtent
        self.viewportExtent = viewportExtent
    }

    public mutating func clampImmediate() {
        offset = min(maxOffset, max(0, offset))
        velocity = 0
        targetOffset = nil
        isDiscreteWheelTarget = false
    }

    /// Updates content/viewport extents and clamps cleanly when extents change (e.g. window resize)
    /// without killing an active rubber-band bounce or momentum edge bounce.
    public mutating func updateExtents(content: Float, viewport: Float) {
        let newContent = max(0, content)
        let newViewport = max(1, viewport)
        let oldMax = maxOffset
        let extentsChanged = abs(newContent - contentExtent) > 0.5 || abs(newViewport - viewportExtent) > 0.5
        contentExtent = newContent
        viewportExtent = newViewport
        let newMax = maxOffset
        if extentsChanged && !isGestureActive {
            if let t = targetOffset {
                targetOffset = max(0, min(newMax, t))
            } else if offset < 0 && newMax <= 0 {
                offset = 0
                velocity = 0
            } else if offset > newMax && offset <= oldMax + 0.5 {
                offset = newMax
                velocity = 0
            } else if offset < 0 && abs(velocity) <= 1.5 {
                offset = 0
                velocity = 0
            }
        }
    }

    /// Apple `NSScrollView` rubber-band step (`y(x) = (c * x * d) / (d + c * x)` with `c = 0.55`):
    /// integrates outward deltas via the exact closed-form inverse so repeated pulls remain strictly
    /// monotonic and match native macOS elastic tension from the very first pixel past the edge.
    @inline(__always)
    private func appleRubberBandAdvance(currentOver: Float, outwardDelta: Float) -> Float {
        let c: Float = 0.55
        let d = min(380, max(180, viewportExtent * 0.42))
        let over = max(0, min(currentOver, d - 1.0))
        let virtualX = (over * d) / (c * max(1.0, d - over))
        let nextX = virtualX + outwardDelta
        let nextOver = (c * nextX * d) / (d + c * nextX)
        return max(outwardDelta * 0.04, nextOver - over)
    }

    /// Applies a direct trackpad delta with Apple `NSScrollView` rubber-band resistance beyond `[0, maxOffset]`.
    /// Never re-compresses existing offset (which would fight the user's fingers backwards on every tick).
    public mutating func applyDirectDelta(_ delta: Float, allowOverscroll: Bool = true) {
        targetOffset = nil
        isDiscreteWheelTarget = false
        if allowOverscroll {
            if (offset <= 0 && delta < 0) || (offset >= maxOffset && delta > 0) {
                let over = offset < 0 ? -offset : max(0, offset - maxOffset)
                let resistedDelta = appleRubberBandAdvance(currentOver: over, outwardDelta: abs(delta))
                offset += delta < 0 ? -resistedDelta : resistedDelta
                return
            }
            let next = offset + delta
            if offset >= 0 && next < 0 {
                let resisted = appleRubberBandAdvance(currentOver: 0, outwardDelta: -next)
                offset = -resisted
            } else if offset <= maxOffset && next > maxOffset {
                let resisted = appleRubberBandAdvance(currentOver: 0, outwardDelta: next - maxOffset)
                offset = maxOffset + resisted
            } else if offset < 0 && next > maxOffset {
                let resisted = appleRubberBandAdvance(currentOver: 0, outwardDelta: next - maxOffset)
                offset = maxOffset + resisted
            } else if offset > maxOffset && next < 0 {
                let resisted = appleRubberBandAdvance(currentOver: 0, outwardDelta: -next)
                offset = -resisted
            } else {
                offset = next
            }
        } else {
            offset = min(maxOffset, max(0, offset + delta))
        }
    }

    public mutating func applyDelta(_ delta: Float, isPreciseTrackpad: Bool, isGestureBegan: Bool, isGestureEnded: Bool) {
        targetOffset = nil
        isDiscreteWheelTarget = false
        if isPreciseTrackpad {
            if isGestureBegan { isGestureActive = true }
            if isGestureEnded {
                isGestureActive = false
            } else {
                isGestureActive = true
                applyDirectDelta(delta, allowOverscroll: true)
            }
        } else {
            isGestureActive = false
            velocity = max(-4800, min(4800, velocity + delta * 14.0))
        }
    }

    /// Unified macOS native-feel scroll handler for precise trackpad gestures, momentum edge-bounce,
    /// and smoothed discrete mouse-wheel notches (eliminates wall-stops, 1-frame snap-backs, and hard jumps).
    public mutating func applyScrollInput(
        delta: Float,
        isTouchActive: Bool,
        isTouchEnded: Bool,
        isMomentum: Bool,
        isMomentumEnded: Bool,
        isDiscrete: Bool,
        allowBounce: Bool = true,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) {
        let dt = (lastInputTime > 0) ? Float(min(max(now - lastInputTime, 1.0 / 240.0), 1.0 / 15.0)) : (1.0 / 120.0)
        if abs(delta) > 0.001 {
            let instVel = delta / dt
            lastInputVelocity = lastInputVelocity * 0.35 + instVel * 0.65
            lastInputTime = now
        }

        if isDiscrete {
            ignoringMomentum = false
            isGestureActive = false
            if abs(delta) > 0.001 {
                let base = targetOffset ?? offset
                let nextTarget = min(maxOffset, max(0, base + delta))
                if abs(nextTarget - offset) > 0.25 {
                    isDiscreteWheelTarget = true
                    targetOffset = nextTarget
                } else {
                    offset = nextTarget
                    targetOffset = nil
                    isDiscreteWheelTarget = false
                }
            }
            return
        }

        if isTouchActive {
            ignoringMomentum = false
            isGestureActive = true
            isDiscreteWheelTarget = false
            velocity = 0
            if abs(delta) > 0.001 {
                applyDirectDelta(delta, allowOverscroll: allowBounce)
            }
            return
        }

        if isTouchEnded && !isMomentum {
            isGestureActive = false
            if lastInputTime > 0 && (now - lastInputTime) > 0.05 {
                lastInputVelocity = 0
            }
            if isOutOfBounds {
                ignoringMomentum = true
            }
            return
        }

        if isMomentumEnded {
            isGestureActive = false
            ignoringMomentum = false
            lastInputVelocity = 0
            return
        }

        if isMomentum {
            isGestureActive = false
            isDiscreteWheelTarget = false
            if ignoringMomentum {
                return
            }
            guard abs(delta) > 0.001 else { return }
            let next = offset + delta
            if allowBounce && (next < 0 || next > maxOffset) {
                applyDirectDelta(delta, allowOverscroll: true)
                velocity = max(-2800, min(2800, lastInputVelocity * 0.50))
                targetOffset = nil
                ignoringMomentum = true
            } else {
                targetOffset = nil
                velocity = 0
                offset = min(maxOffset, max(0, next))
            }
            return
        }
    }

    /// Projects natural macOS scroll deceleration landing offset (`v / (1000 * -ln(decelerationRate))`).
    public func projectedLandingOffset(
        decelerationRate: Float = 0.998,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) -> Float {
        if lastInputTime > 0 && (now - lastInputTime) > 0.05 {
            return offset
        }
        let rate = max(0.95, min(0.9995, decelerationRate))
        let travel = (lastInputVelocity / 1000.0) * rate / (1.0 - rate)
        return offset + travel
    }

    public mutating func endGesture() {
        isGestureActive = false
    }

    public mutating func animateTo(_ target: Float, initialVelocity: Float = 0) {
        isGestureActive = false
        isDiscreteWheelTarget = false
        velocity = initialVelocity
        targetOffset = max(0, min(maxOffset, target))
    }

    public mutating func snapTo(_ value: Float) {
        isGestureActive = false
        isDiscreteWheelTarget = false
        velocity = 0
        targetOffset = nil
        offset = max(0, min(maxOffset, value))
    }

    /// Immediate clamped scroll jump (used for held arrow/Page keys and scrollbar thumb drags).
    public mutating func snapToTarget(_ destination: Float) {
        ignoringMomentum = true
        isGestureActive = false
        isDiscreteWheelTarget = false
        targetOffset = nil
        velocity = 0
        offset = min(maxOffset, max(0, destination))
    }

    /// Spring-animated snap to an aligned stop, ignoring trailing OS momentum so the snap settles cleanly.
    public mutating func animateSnap(
        to destination: Float,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) {
        ignoringMomentum = true
        isGestureActive = false
        isDiscreteWheelTarget = false
        let clamped = min(maxOffset, max(0, destination))
        let freshVel: Float = (lastInputTime > 0 && (now - lastInputTime) <= 0.05) ? lastInputVelocity * 0.35 : 0
        targetOffset = clamped
        velocity = max(-2400, min(2400, freshVel))
    }

    /// Advances scroll momentum, snap target, and critically-damped rubber-band bounce at 120Hz.
    /// Returns `true` if still animating.
    @discardableResult
    public mutating func step(dt rawDT: Float, reduceMotion: Bool = false) -> Bool {
        let dt = max(1.0 / 240.0, min(1.0 / 20.0, rawDT))

        if let target = targetOffset {
            let clampedTarget = min(maxOffset, max(0, target))
            if reduceMotion {
                offset = clampedTarget
                velocity = 0
                targetOffset = nil
                isDiscreteWheelTarget = false
                return false
            }
            let stiffness: Float = isDiscreteWheelTarget ? 529.0 : 256.0
            let damping: Float = isDiscreteWheelTarget ? 46.0 : 32.0
            var spring = Spring1D(value: offset, target: clampedTarget, velocity: velocity, stiffness: stiffness, damping: damping, epsilon: 0.25)
            let active = spring.step(dt: dt)
            offset = spring.value
            velocity = spring.velocity
            if !active {
                offset = clampedTarget
                velocity = 0
                targetOffset = nil
                isDiscreteWheelTarget = false
            }
            return active
        }

        if isGestureActive {
            return false
        }

        // Critically-damped NSScrollView rubber-band return (zeta = 1.0, zero overshoot back into content!).
        if offset < 0 || offset > maxOffset {
            let wasBelow = offset < 0
            let bound = wasBelow ? 0 : maxOffset
            if reduceMotion {
                offset = bound
                velocity = 0
                return false
            }
            var spring = Spring1D(value: offset, target: bound, velocity: velocity, stiffness: 324.0, damping: 36.0, epsilon: 0.25)
            let active = spring.step(dt: dt)
            offset = spring.value
            velocity = spring.velocity
            if !active || (wasBelow && offset >= 0 && velocity >= 0) || (!wasBelow && offset <= maxOffset && velocity <= 0) {
                offset = bound
                velocity = 0
                return false
            }
            return true
        }

        // Smooth wheel/mouse inertia decay when OS does not drive momentum phases.
        if abs(velocity) > 1.5 {
            offset += velocity * dt
            velocity *= expf(-7.5 * dt)
            if offset < 0 {
                offset = 0
                velocity = 0
                return false
            } else if offset > maxOffset {
                offset = maxOffset
                velocity = 0
                return false
            }
            if abs(velocity) <= 1.5 {
                velocity = 0
                return false
            }
            return true
        }

        velocity = 0
        return false
    }
}

/// Generic per-card hover & 3D tilt spring bank.
public final class HoverAnimator {
    public struct State {
        public var hover = Spring1D.cardHover()
        public var tiltX = Spring1D.cardTilt()
        public var tiltY = Spring1D.cardTilt()
    }

    private var states: [String: State] = [:]

    public init() {}

    public func update(hoveredID: String?, pointerPt: CGPoint?, cardRects: [String: CGRect]) {
        for key in states.keys where key != hoveredID {
            states[key]?.hover.animate(to: 0)
            states[key]?.tiltX.animate(to: 0)
            states[key]?.tiltY.animate(to: 0)
        }
        if let id = hoveredID, let rect = cardRects[id], rect.width > 1, rect.height > 1 {
            var st = states[id] ?? State()
            st.hover.animate(to: 1)
            if let pt = pointerPt {
                let nx = max(-1, min(1, Float((pt.x - rect.midX) / (rect.width * 0.5))))
                let ny = max(-1, min(1, Float((pt.y - rect.midY) / (rect.height * 0.5))))
                st.tiltX.animate(to: nx)
                st.tiltY.animate(to: ny)
            }
            states[id] = st
        }
    }

    public func step(dt: Float) -> Bool {
        var anyActive = false
        var deadKeys: [String] = []
        for (key, var st) in states {
            let a = st.hover.step(dt: dt)
            let b = st.tiltX.step(dt: dt)
            let c = st.tiltY.step(dt: dt)
            states[key] = st
            if a || b || c {
                anyActive = true
            } else if st.hover.position < 0.001 {
                deadKeys.append(key)
            }
        }
        for k in deadKeys { states.removeValue(forKey: k) }
        return anyActive
    }

    public func hoverAmount(for id: String) -> Float { states[id]?.hover.position ?? 0 }
    public func tiltNorm(for id: String) -> SIMD2<Float> {
        guard let st = states[id] else { return .zero }
        return SIMD2<Float>(st.tiltX.position, st.tiltY.position)
    }
}
