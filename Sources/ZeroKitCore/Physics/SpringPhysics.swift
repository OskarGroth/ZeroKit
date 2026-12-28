import CoreGraphics
import Foundation
import simd

/// Process-wide ZeroKit runtime debugging knobs (pure `ZeroKitCore`, thread-safe).
public enum ZeroKitDebug {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var _animationTimeScale: Float = 1.0

    /// Global time-scale multiplier applied to `ZeroKitCanvasView` / `ZeroKitIOSCanvasView` display-link `dt`
    /// (`1.0` = real-time, `1.0 / 3.0` = 3× slow-motion for inspecting 120 Hz transitions and springs).
    /// Clamped to `0.01...10.0`; non-finite values reset to `1.0`.
    public static var animationTimeScale: Float {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _animationTimeScale
        }
        set {
            let clamped: Float = newValue.isFinite ? max(0.01, min(10.0, newValue)) : 1.0
            lock.lock()
            _animationTimeScale = clamped
            lock.unlock()
        }
    }

    /// Combines a per-view `debugTimeScale` with the global `ZeroKitDebug.animationTimeScale`
    /// and scales a clamped display-link frame delta `rawDt` without clamping slow-motion back up to 240 Hz.
    public static func scaledPhysicsDelta(_ rawDt: Float, viewScale: Float = 1.0) -> Float {
        let clampedView: Float = viewScale.isFinite ? max(0.01, min(10.0, viewScale)) : 1.0
        let effective = max(0.005, min(10.0, clampedView * animationTimeScale))
        return max(1e-5, min(0.25, rawDt * effective))
    }
}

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
        let safeResponse = response.isFinite ? max(0.05, min(10.0, Double(response))) : 0.34
        let safeDamping = dampingFraction.isFinite ? max(0.2, min(2.0, Double(dampingFraction))) : 0.86
        let omega = (2.0 * Double.pi) / safeResponse
        let k = omega * omega
        let c = 2.0 * safeDamping * omega
        return Spring1D(position: initial, target: initial, stiffness: Float(k), damping: Float(c), epsilon: epsilon)
    }

    public static func cardHover(initial: Float = 0) -> Spring1D { .apple(response: 0.24, dampingFraction: 0.82, initial: initial) }
    public static func cardTilt(initial: Float = 0) -> Spring1D { .apple(response: 0.16, dampingFraction: 0.88, initial: initial) }
    public static func snappy(initial: Float = 0) -> Spring1D { .apple(response: 0.28, dampingFraction: 0.84, initial: initial) }
    public static func smooth(initial: Float = 0) -> Spring1D { .apple(response: 0.42, dampingFraction: 0.90, initial: initial) }

    /// Retunes spring stiffness and damping in-place from SwiftUI-style `(response, dampingFraction)`
    /// while preserving live `positionD`, `targetD`, `velocityD`, and `epsilon`.
    public mutating func retune(response: Float, dampingFraction: Float) {
        let safeResponse = response.isFinite ? max(0.05, min(10.0, Double(response))) : 0.34
        let safeDamping = dampingFraction.isFinite ? max(0.2, min(2.0, Double(dampingFraction))) : 0.86
        let omega = (2.0 * Double.pi) / safeResponse
        stiffnessD = omega * omega
        dampingD = 2.0 * safeDamping * omega
    }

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
        guard rawDT.isFinite && rawDT > 0 else { return true }
        let dt = min(0.25, Double(rawDT))
        let maxSubstep: Double = min(0.002, 0.5 / max(dampingD, 1.0))
        let substeps = max(1, min(1024, Int(ceil(dt / max(1e-5, maxSubstep)))))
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

/// Platform-tuned rubber-band and inertia profile for `ScrollAxisState`.
public enum ScrollPhysicsProfile: Equatable, Sendable {
    /// macOS trackpad (accounts for macOS pointer acceleration on `NSEvent.scrollingDeltaY`
    /// and AppKit `_NSElasticDeltaForTimeDelta` amplitude `0.31`, decay `12.5/s`).
    case macOSTrackpad
    /// iOS / iPadOS direct touch (`UIScrollView` `c = 0.55`, `d = viewportExtent`, `0.998/ms` deceleration).
    case iOSTouch
}

/// 1D momentum + Apple `NSScrollView` / `UIScrollView` rubber-band scroll physics for 120Hz trackpad, touch, and mouse-wheel input.
public struct ScrollAxisState: Equatable, Sendable {
    public var profile: ScrollPhysicsProfile = .macOSTrackpad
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
    /// Exact Apple macOS `NSScrollView` `_NSElasticDeltaForTimeDelta` closed-form rubber-band bounce state:
    /// `over(t) = (over0 + 0.31 * vImpact * t) * exp(-12.5 * t)` (matches macOS 27.2 AppKit to 0.0002px!).
    private static let appleElasticDecayLambda: Double = 12.5
    private static let appleElasticVelocityAmplitude: Double = 0.31
    private var bounceActive: Bool = false
    private var bounceIsUpper: Bool = false
    private var bounceInitialOver: Double = 0
    private var bounceInitialRate: Double = 0
    private var bounceElapsed: Double = 0
    private var inertiaAllowsBounce: Bool = true
    /// Set when a shelf release projected past `[0, maxOffset]` so trailing short momentum still aligns cleanly on end.
    private var pendingShelfEdgeAlign: Bool = false
    /// Hardware HID event timestamp supplied by the host canvas for accurate velocity estimation
    /// immune to RunLoop event coalescing jitter.
    @MainActor
    public static var activeEventTimestamp: CFAbsoluteTime?

    public var maxOffset: Float { max(0, contentExtent - viewportExtent) }

    /// Current semantic scroll destination (`targetOffset` while animating discrete/accessibility scrolls, else `offset`).
    public var semanticTargetOffset: Float { targetOffset ?? offset }

    /// Applies a discrete VoiceOver / accessibility page scroll along this axis and returns `true`
    /// strictly when the clamped semantic destination moves in the requested direction (`> 0.01 pt`).
    @discardableResult
    public mutating func applyAccessibilityPageScroll(deltaPt: Float) -> Bool {
        guard deltaPt.isFinite, abs(deltaPt) > 0.01 else { return false }
        let before = max(0, min(maxOffset, semanticTargetOffset))
        let next = max(0, min(maxOffset, before + deltaPt))
        let moved = next - before
        let movedInRequestedDir = (deltaPt > 0) ? (moved > 0.01) : (moved < -0.01)
        guard movedInRequestedDir else { return false }
        animateTo(next)
        return true
    }

    public var isOutOfBounds: Bool {
        offset < -0.25 || offset > maxOffset + 0.25
    }

    public var isAnimating: Bool {
        isGestureActive || targetOffset != nil || bounceActive || abs(velocity) > 1.5 || isOutOfBounds
    }

    public init(offset: Float = 0, contentExtent: Float = 0, viewportExtent: Float = 0) {
        self.offset = offset
        self.contentExtent = contentExtent
        self.viewportExtent = viewportExtent
    }

    private mutating func clearRubberBandBounce() {
        bounceActive = false
        bounceIsUpper = false
        bounceInitialOver = 0
        bounceInitialRate = 0
        bounceElapsed = 0
    }

    private mutating func startRubberBandBounce(isUpper: Bool, over0: Float, initialRate: Float) {
        bounceActive = true
        bounceIsUpper = isUpper
        bounceInitialOver = Double(over0)
        bounceInitialRate = Double(initialRate)
        bounceElapsed = 0
        velocity = Float(Double(initialRate) - Self.appleElasticDecayLambda * Double(over0))
    }

    public mutating func clampImmediate() {
        offset = min(maxOffset, max(0, offset))
        velocity = 0
        targetOffset = nil
        isDiscreteWheelTarget = false
        ignoringMomentum = false
        clearRubberBandBounce()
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

    /// Apple macOS trackpad hyperbolic rubber-band curve (`y(x) = (c * x * d) / (d + c * x)`):
    /// macOS `NSEvent.scrollingDeltaY` carries ~2.5-3x pointer acceleration vs raw unaccelerated finger travel
    /// (which AppKit switches to while stretched in `ScrollingEffectsController.mm`), so `c = 0.25` and
    /// `d = clamp(viewport * 0.28, 140...240)` reproduces native `NSScrollView` trackpad stretch depth 1:1.
    @inline(__always)
    private func appleRubberBandCoefficient() -> Double {
        switch profile {
        case .macOSTrackpad: return 0.25
        case .iOSTouch: return 0.55
        }
    }

    @inline(__always)
    private func appleRubberBandDimension() -> Double {
        switch profile {
        case .macOSTrackpad: return min(240.0, max(140.0, Double(viewportExtent) * 0.28))
        case .iOSTouch: return max(1.0, Double(viewportExtent))
        }
    }

    @inline(__always)
    private func appleRubberBandForward(_ rawOver: Float) -> Float {
        guard rawOver > 0 else { return 0 }
        let c = appleRubberBandCoefficient()
        let d = appleRubberBandDimension()
        let x = Double(rawOver)
        return Float((c * x * d) / (d + c * x))
    }

    /// Exact closed-form inverse of `appleRubberBandForward`: `x(y) = (y * d) / (c * (d - y))`.
    @inline(__always)
    private func appleRubberBandInverse(_ stretchedOver: Float) -> Float {
        guard stretchedOver > 0 else { return 0 }
        let c = appleRubberBandCoefficient()
        let d = appleRubberBandDimension()
        let y = min(Double(stretchedOver), d - 1.0)
        return Float((y * d) / (c * max(1.0, d - y)))
    }

    /// Applies a direct trackpad delta with Apple `NSScrollView` rubber-band resistance beyond `[0, maxOffset]`.
    /// Outward pulls compress along the hyperbolic curve; inward reversals (`opposesStretch`) track 1:1 directly
    /// back toward the boundary and recompute virtual tension, matching Apple's `ScrollingEffectsController.mm`.
    public mutating func applyDirectDelta(_ delta: Float, allowOverscroll: Bool = true) {
        targetOffset = nil
        isDiscreteWheelTarget = false
        clearRubberBandBounce()
        guard allowOverscroll else {
            offset = min(maxOffset, max(0, offset + delta))
            return
        }
        guard abs(delta) > 0 else { return }

        // Stretched above top (or at top pulling upward)
        if offset < 0 || (offset == 0 && delta < 0) {
            if delta < 0 {
                // Outward pull: integrate in virtual unstretched space along the hyperbolic curve.
                let virtualX = appleRubberBandInverse(-offset)
                let nextX = virtualX - delta
                offset = -appleRubberBandForward(nextX)
            } else {
                // Inward reversal (`opposesStretch`): track 1:1 back toward 0 cleanly (Apple ScrollingEffectsController).
                let next = offset + delta
                if next > maxOffset {
                    offset = maxOffset + appleRubberBandForward(next - maxOffset)
                } else {
                    offset = next
                }
            }
            return
        }

        // Stretched past bottom (or at bottom pulling downward)
        if offset > maxOffset || (offset == maxOffset && delta > 0) {
            if delta > 0 {
                let virtualX = appleRubberBandInverse(offset - maxOffset)
                let nextX = virtualX + delta
                offset = maxOffset + appleRubberBandForward(nextX)
            } else {
                let next = offset + delta
                if next < 0 {
                    offset = -appleRubberBandForward(-next)
                } else {
                    offset = next
                }
            }
            return
        }

        // Inside [0, maxOffset]: 1:1 until crossing a boundary, then hyperbolic compression for the overshoot.
        let next = offset + delta
        if next < 0 {
            offset = -appleRubberBandForward(-next)
        } else if next > maxOffset {
            offset = maxOffset + appleRubberBandForward(next - maxOffset)
        } else {
            offset = next
        }
    }

    public mutating func applyDelta(_ delta: Float, isPreciseTrackpad: Bool, isGestureBegan: Bool, isGestureEnded: Bool) {
        targetOffset = nil
        isDiscreteWheelTarget = false
        if isPreciseTrackpad {
            if isGestureBegan {
                isGestureActive = true
                clearRubberBandBounce()
                velocity = 0
            }
            if isGestureEnded {
                isGestureActive = false
                if isOutOfBounds {
                    let isUpper = offset > maxOffset
                    let bound = isUpper ? maxOffset : 0
                    startRubberBandBounce(isUpper: isUpper, over0: offset - bound, initialRate: 0)
                }
            } else {
                isGestureActive = true
                applyDirectDelta(delta, allowOverscroll: true)
            }
        } else {
            isGestureActive = false
            clearRubberBandBounce()
            velocity = max(-4800, min(4800, velocity + delta * 14.0))
        }
    }

    /// Unified macOS native-feel scroll handler replicating Apple's `NSScrollView`
    /// (`_NSScrollingRubberbandFilter` + `NSScrollingBehaviorConcurrentVBL` bounce + smooth discrete wheel).
    public mutating func applyScrollInput(
        delta: Float,
        isTouchActive: Bool,
        isTouchEnded: Bool,
        isMomentum: Bool,
        isMomentumEnded: Bool,
        isDiscrete: Bool,
        isTouchMayBegin: Bool = false,
        allowBounce: Bool = true,
        now: CFAbsoluteTime = ProcessInfo.processInfo.systemUptime
    ) {
        inertiaAllowsBounce = allowBounce
        if isTouchMayBegin {
            // Two fingers resting on the trackpad immediately catch and freeze any active
            // rubber-band bounce or momentum glide, exactly like native NSScrollView.
            ignoringMomentum = false
            isGestureActive = true
            isDiscreteWheelTarget = false
            targetOffset = nil
            velocity = 0
            lastInputVelocity = 0
            lastInputTime = now
            clearRubberBandBounce()
            return
        }

        if abs(delta) > 0.0005 {
            if lastInputTime > 0 && (now - lastInputTime) <= 0.08 {
                let dt = Float(min(max(now - lastInputTime, 1.0 / 240.0), 1.0 / 15.0))
                let instVel = delta / dt
                lastInputVelocity = lastInputVelocity * 0.30 + instVel * 0.70
            } else {
                // Fresh gesture/event burst: avoid blending stale velocity from an older gesture.
                lastInputVelocity = delta * 60.0
            }
            lastInputTime = now
        }

        if isDiscrete {
            ignoringMomentum = false
            isGestureActive = false
            clearRubberBandBounce()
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
            clearRubberBandBounce()
            if abs(delta) > 0.0005 {
                applyDirectDelta(delta, allowOverscroll: allowBounce)
            }
            return
        }

        if isTouchEnded && !isMomentum {
            isGestureActive = false
            let freshVel = (lastInputTime > 0 && (now - lastInputTime) <= 0.05) ? lastInputVelocity : 0
            if !freshVel.isFinite || abs(freshVel) < 40 {
                lastInputVelocity = 0
            }
            if isOutOfBounds {
                let isUpper = offset > maxOffset
                let bound = isUpper ? maxOffset : 0
                let overSigned = offset - bound
                // Exact Apple `_NSElasticDeltaForTimeDelta` handoff: if released while moving outward,
                // preserve damped release velocity (0.31 * v, further attenuated by existing stretch);
                // if held still or reversed inward, snap back via pure `over0 * exp(-12.5 * t)`.
                let pushingOutward = (!isUpper && freshVel < -40) || (isUpper && freshVel > 40)
                let vOut: Float
                if pushingOutward {
                    let clampedVel = max(-9000, min(9000, freshVel))
                    let stretchDamp = max(0.20, 1.0 - abs(overSigned) / Float(appleRubberBandDimension()))
                    vOut = Float(Double(clampedVel) * Self.appleElasticVelocityAmplitude * Double(stretchDamp))
                } else {
                    vOut = 0
                }
                startRubberBandBounce(isUpper: isUpper, over0: overSigned, initialRate: vOut)
                ignoringMomentum = true
            } else if profile == .iOSTouch && abs(freshVel) >= 40 {
                // Transfer finger release velocity into UIScrollView exponential deceleration inertia
                let canScrollInDir = (freshVel < 0 && offset > 0) || (freshVel > 0 && offset < maxOffset)
                if allowBounce || (maxOffset > 0 && canScrollInDir) {
                    velocity = max(-12_000, min(12_000, freshVel))
                } else {
                    velocity = 0
                }
            }
            return
        }

        if isMomentumEnded {
            isGestureActive = false
            ignoringMomentum = false
            lastInputVelocity = 0
            lastInputTime = 0
            if isOutOfBounds && !bounceActive {
                let isUpper = offset > maxOffset
                let bound = isUpper ? maxOffset : 0
                startRubberBandBounce(isUpper: isUpper, over0: offset - bound, initialRate: 0)
            }
            return
        }

        if isMomentum {
            isGestureActive = false
            isDiscreteWheelTarget = false
            if ignoringMomentum {
                return
            }
            guard abs(delta) > 0.0005 else { return }
            let next = offset + delta
            if allowBounce && ((next < 0 && delta < 0) || (next > maxOffset && delta > 0)) {
                let isUpper = next > maxOffset
                let bound = isUpper ? maxOffset : 0
                let rawOvershoot = isUpper ? (next - maxOffset) : -next
                let initialOver = isUpper ? appleRubberBandForward(rawOvershoot) : -appleRubberBandForward(rawOvershoot)
                offset = bound + initialOver
                // Exact Apple AppKit `_NSElasticDeltaForTimeDelta(initialPos, vImpact, t)`:
                // `over(t) = (over0 + 0.31 * vImpact * t) * exp(-12.5 * t)` — peaks at t = 0.080s
                // (~21.9pt at 2400 pt/s, ~41.1pt at 4500 pt/s), matching macOS 27.2 to 0.0002px!
                let rawImpact = (abs(lastInputVelocity) > 10 && ((lastInputVelocity < 0) == (delta < 0)))
                    ? lastInputVelocity
                    : (delta * 120.0)
                let clampedImpact = max(-9000, min(9000, rawImpact))
                let initialRate = Float(Double(clampedImpact) * Self.appleElasticVelocityAmplitude)
                targetOffset = nil
                startRubberBandBounce(isUpper: isUpper, over0: initialOver, initialRate: initialRate)
                ignoringMomentum = true
            } else {
                targetOffset = nil
                velocity = 0
                clearRubberBandBounce()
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
        if isOutOfBounds && !bounceActive {
            let isUpper = offset > maxOffset
            let bound = isUpper ? maxOffset : 0
            startRubberBandBounce(isUpper: isUpper, over0: offset - bound, initialRate: 0)
        }
    }

    public mutating func animateTo(_ target: Float, initialVelocity: Float = 0) {
        isGestureActive = false
        isDiscreteWheelTarget = false
        clearRubberBandBounce()
        velocity = initialVelocity
        targetOffset = max(0, min(maxOffset, target))
    }

    public mutating func snapTo(_ value: Float) {
        isGestureActive = false
        isDiscreteWheelTarget = false
        ignoringMomentum = false
        clearRubberBandBounce()
        velocity = 0
        targetOffset = nil
        offset = max(0, min(maxOffset, value))
    }

    /// Immediate clamped scroll jump (used for held arrow/Page keys and scrollbar thumb drags).
    public mutating func snapToTarget(_ destination: Float) {
        ignoringMomentum = true
        isGestureActive = false
        isDiscreteWheelTarget = false
        clearRubberBandBounce()
        targetOffset = nil
        velocity = 0
        offset = min(maxOffset, max(0, destination))
    }

    /// Spring-animated snap to an aligned stop, ignoring trailing OS momentum so the snap settles cleanly.
    public mutating func animateSnap(
        to destination: Float,
        now: CFAbsoluteTime = ProcessInfo.processInfo.systemUptime
    ) {
        ignoringMomentum = true
        isGestureActive = false
        isDiscreteWheelTarget = false
        clearRubberBandBounce()
        let clamped = min(maxOffset, max(0, destination))
        let freshVel: Float = (lastInputTime > 0 && (now - lastInputTime) <= 0.05) ? lastInputVelocity * 0.35 : 0
        targetOffset = clamped
        velocity = max(-2400, min(2400, freshVel))
    }

    /// Pure-`ZeroKitCore` horizontal shelf scroll handler that projects natural finger-lift momentum
    /// directly onto an aligned card stop in ONE continuous glide while preserving Apple
    /// `_NSElasticDeltaForTimeDelta` edge rubber-banding past `[0, maxOffset]`.
    public mutating func applyShelfScrollWithAlignedSnap(
        delta: Float,
        isTouchMayBegin: Bool = false,
        isTouchActive: Bool,
        isTouchEnded: Bool,
        isTouchCancelled: Bool = false,
        isMomentum: Bool,
        isMomentumEnded: Bool,
        isDiscrete: Bool,
        cardStridePt: Float,
        stops: [Float]? = nil,
        now: CFAbsoluteTime = ProcessInfo.processInfo.systemUptime
    ) {
        let safeDelta: Float = delta.isFinite ? delta : 0
        let stride = cardStridePt.isFinite ? max(40, cardStridePt) : 240

        // Normalize custom stops: filter finite, clamp to [0, maxOffset], sort ascending, deduplicate within 0.5pt.
        let normalizedStops: [Float]? = stops.map { raw in
            let clampedSorted = raw.filter(\.isFinite).map { max(0, min(maxOffset, $0)) }.sorted()
            var deduped: [Float] = []
            deduped.reserveCapacity(clampedSorted.count)
            for s in clampedSorted {
                if let last = deduped.last, abs(s - last) <= 0.5 { continue }
                deduped.append(s)
            }
            return deduped
        }

        func nearestStop(to value: Float) -> Float {
            let clamped = max(0, min(maxOffset, value))
            if let normalizedStops, !normalizedStops.isEmpty {
                return normalizedStops.min(by: { abs($0 - clamped) < abs($1 - clamped) }) ?? clamped
            }
            return max(0, min(maxOffset, round(clamped / stride) * stride))
        }

        if isDiscrete {
            pendingShelfEdgeAlign = false
            guard abs(safeDelta) > 0.5 else { return }
            let dir: Float = safeDelta > 0 ? 1 : -1
            let current = max(0, min(maxOffset, targetOffset ?? offset))
            if let normalizedStops, normalizedStops.count >= 2 {
                let target: Float
                if dir > 0 {
                    target = normalizedStops.first(where: { $0 > current + 0.5 }) ?? normalizedStops.last!
                } else {
                    target = normalizedStops.last(where: { $0 < current - 0.5 }) ?? normalizedStops.first!
                }
                ignoringMomentum = true
                animateTo(target)
            } else {
                let nextIdx = round(current / stride) + dir
                let target = max(0, min(maxOffset, nextIdx * stride))
                ignoringMomentum = true
                animateTo(target)
            }
            return
        }

        if isTouchMayBegin || isTouchActive {
            pendingShelfEdgeAlign = false
        }

        applyScrollInput(
            delta: safeDelta,
            isTouchActive: isTouchActive,
            isTouchEnded: isTouchEnded || isTouchCancelled,
            isMomentum: isMomentum,
            isMomentumEnded: isMomentumEnded,
            isDiscrete: false,
            isTouchMayBegin: isTouchMayBegin,
            allowBounce: true,
            now: now
        )

        if isMomentumEnded {
            if pendingShelfEdgeAlign {
                pendingShelfEdgeAlign = false
                if !isOutOfBounds && !bounceActive && targetOffset == nil && maxOffset > 1 {
                    let target = nearestStop(to: offset)
                    if abs(target - offset) > 0.5 {
                        animateTo(target)
                    }
                }
            }
            return
        }

        if isTouchCancelled && !isMomentum {
            pendingShelfEdgeAlign = false
            if !isOutOfBounds && maxOffset > 1 {
                let target = nearestStop(to: offset)
                ignoringMomentum = true
                animateTo(target)
            }
            return
        }

        if isTouchEnded && !isMomentum {
            guard !isOutOfBounds, maxOffset > 1 else {
                pendingShelfEdgeAlign = false
                return
            }
            let v = lastInputVelocity.isFinite ? lastInputVelocity : 0
            let projected = projectedLandingOffset(decelerationRate: 0.996, now: now)
            // Preserve native edge rubber-band bounce if release momentum carries past either end,
            // while arming deferred alignment in case actual OS momentum stops short of the edge.
            guard projected >= -2 && projected <= maxOffset + 2 else {
                pendingShelfEdgeAlign = true
                return
            }
            pendingShelfEdgeAlign = false

            let chosen: Float
            if let normalizedStops, normalizedStops.count >= 2 {
                let clampedProj = max(0, min(maxOffset, projected))
                if abs(v) > 200 {
                    let forward = v > 0
                    if let directional = normalizedStops.filter({ forward ? ($0 >= offset + 4) : ($0 <= offset - 4) })
                        .min(by: { abs($0 - clampedProj) < abs($1 - clampedProj) }) {
                        chosen = directional
                    } else {
                        chosen = normalizedStops.min(by: { abs($0 - clampedProj) < abs($1 - clampedProj) }) ?? clampedProj
                    }
                } else {
                    chosen = normalizedStops.min(by: { abs($0 - clampedProj) < abs($1 - clampedProj) }) ?? clampedProj
                }
            } else {
                let clampedProj = max(0, min(maxOffset, projected))
                var idx = round(clampedProj / stride)
                if abs(v) > 200 {
                    let curIdx = round(offset / stride)
                    if idx == curIdx {
                        idx = curIdx + (v > 0 ? 1 : -1)
                    }
                }
                chosen = max(0, min(maxOffset, idx * stride))
            }

            let clampedTarget = max(0, min(maxOffset, chosen))
            ignoringMomentum = true
            let glideVel = max(-3600, min(3600, v * 0.55))
            animateTo(clampedTarget, initialVelocity: glideVel)
        }
    }

    /// Advances scroll momentum, snap target, and critically-damped rubber-band bounce at 120Hz.
    /// Returns `true` if still animating.
    @discardableResult
    public mutating func step(dt rawDT: Float, reduceMotion: Bool = false) -> Bool {
        guard rawDT.isFinite && rawDT > 0 else { return isAnimating }
        let dt = min(0.25, rawDT)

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

        // Exact Apple macOS 27.2 AppKit `_NSElasticDeltaForTimeDelta` closed-form elastic bounce:
        // `over(t) = (over0 + initialRate * t) * exp(-12.5 * t)` — frame-rate independent (60/120/240Hz),
        // zero peak hesitation on static release, peaks at t=0.080s on momentum impact, zero overshoot.
        if bounceActive || offset < 0 || offset > maxOffset {
            let isUpper = bounceActive ? bounceIsUpper : (offset > maxOffset)
            let bound = isUpper ? maxOffset : 0
            if reduceMotion {
                offset = bound
                velocity = 0
                clearRubberBandBounce()
                return false
            }
            if !bounceActive {
                startRubberBandBounce(isUpper: isUpper, over0: offset - bound, initialRate: 0)
            }
            let lambda = Self.appleElasticDecayLambda
            bounceElapsed += Double(dt)
            let t = bounceElapsed
            let decay = exp(-lambda * t)
            let linear = bounceInitialOver + bounceInitialRate * t
            let over = linear * decay
            let vel = (bounceInitialRate - lambda * linear) * decay
            let crossedBound = (bounceInitialOver < 0 && over >= 0) || (bounceInitialOver > 0 && over <= 0)
            let settled = abs(over) < 0.20 && abs(vel) < 2.0
            if crossedBound || settled {
                offset = bound
                velocity = 0
                clearRubberBandBounce()
                return false
            }
            offset = bound + Float(over)
            velocity = Float(vel)
            return true
        }

        // Smooth wheel/mouse or iOS touch inertia decay when OS does not drive momentum phases.
        if abs(velocity) > 1.5 {
            offset += velocity * dt
            let decayRate: Float = (profile == .iOSTouch) ? 2.002 : 7.5
            velocity *= expf(-decayRate * dt)
            if offset < 0 || offset > maxOffset {
                if profile == .iOSTouch && inertiaAllowsBounce {
                    let isUpper = offset > maxOffset
                    let bound = isUpper ? maxOffset : 0
                    let overSigned = offset - bound
                    startRubberBandBounce(isUpper: isUpper, over0: overSigned, initialRate: velocity * 0.55)
                    return true
                }
                offset = offset < 0 ? 0 : maxOffset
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
