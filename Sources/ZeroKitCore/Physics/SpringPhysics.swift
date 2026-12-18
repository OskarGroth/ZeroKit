import CoreGraphics
import Foundation
import simd

/// Interruptible 120Hz velocity-preserving damped harmonic spring (`F = -k(x - target) - c*v`)
/// using <= 2ms substepped semi-implicit Euler integration in Float64 (`Double`) for unconditional
/// stability across 60–120Hz and zero Float32 ULP quantization stalls at large pixel coordinates.
public struct Spring1D: Sendable {
    public var positionD: Double
    public var velocityD: Double
    public var targetD: Double
    public var stiffnessD: Double
    public var dampingD: Double
    public private(set) var isGestureDriven: Bool = false
    private var lastGestureTime: Double = 0

    public var position: Float {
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

    public init(position: Float = 0, target: Float = 0, stiffness: Float = 280, damping: Float = 28) {
        self.positionD = Double(position)
        self.velocityD = 0
        self.targetD = Double(target)
        self.stiffnessD = Double(stiffness)
        self.dampingD = Double(damping)
    }

    public static func apple(response: Float = 0.34, dampingFraction: Float = 0.86, initial: Float = 0) -> Spring1D {
        let omega = (2.0 * Double.pi) / max(Double(response), 0.05)
        let k = omega * omega
        let c = 2.0 * Double(dampingFraction) * omega
        return Spring1D(position: initial, target: initial, stiffness: Float(k), damping: Float(c))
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
        let posTol = max(0.0005, abs(targetD) * 1e-6)
        return abs(positionD - targetD) < posTol && abs(velocityD) < 0.001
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

/// 1D momentum + hyperbolic rubber-band scroll physics for 120Hz trackpad and mouse-wheel input.
public struct ScrollAxisState: Sendable {
    public var offset: Float = 0
    public var velocity: Float = 0
    public var contentExtent: Float = 0
    public var viewportExtent: Float = 0
    public private(set) var isGestureActive: Bool = false
    private var animatedTarget: Float?

    public var maxOffset: Float { max(0, contentExtent - viewportExtent) }

    public init() {}

    public mutating func updateExtents(content: Float, viewport: Float) {
        let newContent = max(0, content)
        let newViewport = max(1, viewport)
        let extentsChanged = abs(newContent - contentExtent) > 0.5 || abs(newViewport - viewportExtent) > 0.5
        contentExtent = newContent
        viewportExtent = newViewport
        if !isGestureActive && extentsChanged {
            offset = max(0, min(maxOffset, offset))
            if let t = animatedTarget {
                animatedTarget = max(0, min(maxOffset, t))
            }
        }
    }

    public mutating func applyDelta(_ delta: Float, isPreciseTrackpad: Bool, isGestureBegan: Bool, isGestureEnded: Bool) {
        animatedTarget = nil
        if isPreciseTrackpad {
            if isGestureBegan { isGestureActive = true }
            if isGestureEnded {
                isGestureActive = false
            } else {
                isGestureActive = true
                // Apply smooth progressive resistance ONLY to outward delta (never re-compress existing offset,
                // which would push backwards and stutter during edge rubber-banding!).
                if (offset <= 0 && delta < 0) || (offset >= maxOffset && delta > 0) {
                    let over = offset < 0 ? -offset : max(0, offset - maxOffset)
                    let limit = max(140, viewportExtent * 0.36)
                    let resistance = 1.0 / (1.0 + (over / limit) * 2.4)
                    offset += delta * max(0.06, resistance)
                } else {
                    offset += delta
                }
            }
        } else {
            // Discrete mouse wheel impulse (clamped so rapid wheel clicks stay controllable)
            isGestureActive = false
            velocity = max(-4800, min(4800, velocity + delta * 14.0))
        }
    }

    public mutating func endGesture() {
        isGestureActive = false
    }

    public mutating func animateTo(_ target: Float) {
        isGestureActive = false
        velocity = 0
        animatedTarget = max(0, min(maxOffset, target))
    }

    public mutating func snapTo(_ value: Float) {
        isGestureActive = false
        velocity = 0
        animatedTarget = nil
        offset = max(0, min(maxOffset, value))
    }

    /// Returns `true` if still animating.
    @discardableResult
    public mutating func step(dt rawDT: Float) -> Bool {
        let dt = max(1.0 / 240.0, min(1.0 / 20.0, rawDT))

        if let target = animatedTarget {
            let diff = target - offset
            if abs(diff) < 0.25 {
                offset = target
                animatedTarget = nil
                return false
            }
            offset += diff * (1.0 - expf(-16.0 * dt))
            return true
        }

        if isGestureActive {
            return false
        }

        var active = false
        if abs(velocity) > 0.5 {
            offset += velocity * dt
            velocity *= expf(-7.5 * dt)
            active = true
        } else {
            velocity = 0
        }

        // Rubber-band spring return if overscrolled
        if offset < 0 {
            offset += (0 - offset) * (1.0 - expf(-18.0 * dt))
            velocity *= expf(-12.0 * dt)
            if abs(offset) < 0.2 { offset = 0 } else { active = true }
        } else if offset > maxOffset {
            offset += (maxOffset - offset) * (1.0 - expf(-18.0 * dt))
            velocity *= expf(-12.0 * dt)
            if abs(offset - maxOffset) < 0.2 { offset = maxOffset } else { active = true }
        }

        return active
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
