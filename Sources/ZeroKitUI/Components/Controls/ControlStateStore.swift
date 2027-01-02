import CoreGraphics
import Foundation
import ZeroKitCore

/// Resolved spring-animated press + post-release `1x -> 4x` expanding glow ripple state for interactive
/// Liquid Glass buttons (`.buttonStyle(.glass)` & `.glassEffect(.regular.interactive())`).
public struct GlassPressPresentation: Equatable, Sendable {
    /// Spring-animated `[0, 1]` press progress driving uniform `1 + 2.5 / max(w, h)` swell and `±0.080` press wash.
    public let pressProgress: Float
    /// Post-release `[0, 1]` radial glow dissipation progress (`0` = pressed `1x` radius, `0..1` = expanding `1x -> 4x` fade).
    public let rippleProgress: Float
    /// Latched pointer coordinates in points (stays valid after mouse-up so the release ripple expands from the release point).
    public let pointerPt: CGPoint?

    public init(pressProgress: Float, rippleProgress: Float, pointerPt: CGPoint?) {
        self.pressProgress = pressProgress
        self.rippleProgress = rippleProgress
        self.pointerPt = pointerPt
    }
}

/// Keyed cache of presentation springs for ZeroKitUI controls (`MacOSControls`, `*Atom`, custom micro-interactions):
/// switch travel, `LiftLayer` lens inflation, segmented indicators, disclosure cards.
///
/// Contract:
/// - Holds springs and nothing else. Values, hit-testing, and drag state belong to `ToggleBehavior` / `SliderBehavior`
///   and flow in one direction, as arguments; the store never writes back to them.
/// - Skins call `spring` / `resolve*` while drawing. That lazily creates the keyed spring and syncs its target to the
///   value being drawn. A cached spring is written only when its target, stiffness, or damping changes — or when reduce
///   motion / a pinned thumb / non-finite state snaps its value or velocity — and drawing never advances time.
///   `response` / `dampingFraction` springs keep the tuning they were created with.
/// - Only `step(dt:)` advances springs. It returns `false` once all of them rest, so the host can idle at `0 Hz`.
/// - Under reduce motion, or while a switch thumb is pinned to the pointer, syncing also moves the spring straight
///   to its target, as does a non-finite value or velocity. That still changes only what is drawn.
public final class ControlStateStore {
    private struct GlassRippleState {
        var wasPressed: Bool = false
        var rippleT: Float = 0.0
        var active: Bool = false
        var lastPointerPt: CGPoint? = nil
    }

    private var springs: [String: Spring1D] = [:]
    private var glassRipples: [String: GlassRippleState] = [:]

    public init() {}

    /// Reads or lazily initializes a keyed spring, syncing its target, stiffness, and damping to the arguments.
    /// Writes nothing when all three are unchanged and no reduce-motion or non-finite snap is needed.
    @discardableResult
    public func spring(
        id: String,
        target: Float,
        stiffness: Float = 500,
        damping: Float = 36,
        reduceMotion: Bool = false
    ) -> Float {
        let safeTarget = target.isFinite ? target : 0
        let safeStiff = stiffness.isFinite ? max(1, min(10_000, stiffness)) : 500
        let safeDamp = damping.isFinite ? max(1, min(1_000, damping)) : 36
        if let i = springs.index(forKey: id) {
            if springs.values[i].stiffness != safeStiff { springs.values[i].stiffness = safeStiff }
            if springs.values[i].damping != safeDamp { springs.values[i].damping = safeDamp }
            return syncTarget(at: i, to: safeTarget, snaps: reduceMotion)
        }
        let initial = Spring1D(value: safeTarget, target: safeTarget, stiffness: safeStiff, damping: safeDamp)
        springs[id] = initial
        return initial.value
    }

    /// Reads or lazily initializes an Apple-calibrated `(response, dampingFraction)` keyed spring, syncing its target.
    /// `response`, `dampingFraction`, and `epsilon` apply only when the spring is created.
    @discardableResult
    public func spring(
        id: String,
        target: Float,
        response: Float,
        dampingFraction: Float,
        epsilon: Float = 0.002,
        reduceMotion: Bool = false
    ) -> Float {
        let safeTarget = target.isFinite ? target : 0
        if let i = springs.index(forKey: id) {
            return syncTarget(at: i, to: safeTarget, snaps: reduceMotion)
        }
        let initial = Spring1D.apple(
            response: response,
            dampingFraction: dampingFraction,
            initial: safeTarget,
            epsilon: epsilon
        )
        springs[id] = initial
        return initial.value
    }

    /// Points an existing spring at `target`, writing only when something differs. Never advances time.
    private func syncTarget(at i: Dictionary<String, Spring1D>.Index, to target: Float, snaps: Bool) -> Float {
        let current = springs.values[i]
        if snaps || !current.value.isFinite || !current.velocity.isFinite {
            if current.value != target || current.target != target || current.velocity != 0 {
                springs.values[i].snap(to: target)
            }
            return target
        }
        if current.target != target { springs.values[i].target = target }
        return current.value
    }

    /// Resolves (or lazily seeds) the live `[0, 1]` switch thumb travel for `id`.
    /// A non-nil `dragProgress` (`ToggleBehavior.dragProgress`) pins the thumb to the pointer; once it returns
    /// to `nil`, the spring settles from that exact position to `isOn`.
    public func resolveSwitchProgress(
        id: String,
        isOn: Bool,
        dragProgress: Float? = nil,
        reduceMotion: Bool = false
    ) -> Float {
        let val = spring(
            id: "__zk_switch_\(id)",
            target: dragProgress ?? (isOn ? 1.0 : 0.0),
            response: 0.24,
            dampingFraction: 0.84,
            epsilon: 0.002,
            reduceMotion: reduceMotion || dragProgress != nil
        )
        return max(0.0, min(1.0, val))
    }

    /// Resolves (or lazily seeds) the live `[0, 1]` `LiftLayer` glass-lens inflation spring for `id`.
    public func resolveLift(id: String, isLifted: Bool, reduceMotion: Bool = false) -> Float {
        let val = spring(
            id: "__zk_lift_\(id)",
            target: isLifted ? 1.0 : 0.0,
            response: 0.18,
            dampingFraction: 0.86,
            epsilon: 0.003,
            reduceMotion: reduceMotion
        )
        return max(0.0, min(1.0, val))
    }

    /// Resolves an auto-settling volume-preserving horizontal velocity stretch `(scaleX, scaleY)` for a
    /// lifted Liquid Glass droplet while scrubbing, snapping cleanly to `(1, 1)` under Reduce Motion and
    /// settling back to `(1, 1)` at `0 Hz` idle once the drag ends.
    public func resolveVelocityStretch(
        id: String,
        velocityPtPerSec: Float,
        isActive: Bool,
        reduceMotion: Bool = false
    ) -> SIMD2<Float> {
        guard !reduceMotion else {
            _ = spring(id: "__zk_stretch_\(id)", target: 0, response: 0.24, dampingFraction: 0.68, epsilon: 0.002, reduceMotion: true)
            return SIMD2<Float>(1, 1)
        }
        let speed = isActive && velocityPtPerSec.isFinite ? min(1.0, abs(velocityPtPerSec) / 900.0) : 0.0
        let targetStretch = speed * 0.14
        let s = max(-0.08, min(0.18, spring(
            id: "__zk_stretch_\(id)",
            target: targetStretch,
            response: 0.24,
            dampingFraction: 0.68,
            epsilon: 0.002,
            reduceMotion: false
        )))
        return SIMD2<Float>(1.0 + s, max(0.86, 1.0 - s * 0.42))
    }

    /// Resolves spring-animated press (`0...1`) and post-release `1x -> 4x` radial ripple dissipation (`0...1`)
    /// for interactive Liquid Glass buttons (`ButtonAtom(.glass)` / `.glassEffect(.regular.interactive())`).
    /// Under Reduce Motion, snaps cleanly without ripple animation; settles to `0 Hz` idle once complete.
    public func resolveGlassPress(
        id: String,
        isPressed: Bool,
        pointerPt: CGPoint? = nil,
        reduceMotion: Bool = false
    ) -> GlassPressPresentation {
        let press = max(0, min(1, spring(
            id: "__zk_gpress_\(id)",
            target: isPressed ? 1.0 : 0.0,
            response: 0.20,
            dampingFraction: 0.84,
            epsilon: 0.003,
            reduceMotion: reduceMotion
        )))
        var st = glassRipples[id] ?? GlassRippleState()
        if isPressed {
            if let pt = pointerPt, pt.x.isFinite, pt.y.isFinite {
                st.lastPointerPt = pt
            }
            st.rippleT = 0.0
            st.active = false
        } else if st.wasPressed && !reduceMotion {
            // Pointer just released: trigger exact macOS 27 `1x -> 4x` expanding glow dissipation (~0.28s)
            st.rippleT = 0.01
            st.active = true
        } else if reduceMotion {
            st.rippleT = 0.0
            st.active = false
        }
        st.wasPressed = isPressed
        glassRipples[id] = st
        return GlassPressPresentation(
            pressProgress: press,
            rippleProgress: st.active ? st.rippleT : 0.0,
            pointerPt: isPressed ? (pointerPt ?? st.lastPointerPt) : st.lastPointerPt
        )
    }

    /// Snaps a keyed spring immediately to `value` with zero velocity.
    public func snap(id: String, to value: Float, stiffness: Float = 500, damping: Float = 36) {
        let safe = value.isFinite ? value : 0
        let safeStiff = stiffness.isFinite ? max(1, min(10_000, stiffness)) : 500
        let safeDamp = damping.isFinite ? max(1, min(1_000, damping)) : 36
        springs[id] = Spring1D(value: safe, target: safe, stiffness: safeStiff, damping: safeDamp)
    }

    /// Removes cached spring state for a single control `id` (including namespaced switch/lift/stretch/glass-press springs).
    public func remove(id: String) {
        springs.removeValue(forKey: id)
        springs.removeValue(forKey: "__zk_switch_\(id)")
        springs.removeValue(forKey: "__zk_lift_\(id)")
        springs.removeValue(forKey: "__zk_stretch_\(id)")
        springs.removeValue(forKey: "__zk_gpress_\(id)")
        glassRipples.removeValue(forKey: id)
    }

    /// Drops any spring keys not present in `activeKeys` to keep dynamic lists memory-bounded.
    public func prune(keeping activeKeys: Set<String>) {
        springs = springs.filter { key, _ in
            if activeKeys.contains(key) { return true }
            if key.hasPrefix("__zk_switch_") {
                return activeKeys.contains(String(key.dropFirst("__zk_switch_".count)))
            }
            if key.hasPrefix("__zk_lift_") {
                return activeKeys.contains(String(key.dropFirst("__zk_lift_".count)))
            }
            if key.hasPrefix("__zk_stretch_") {
                return activeKeys.contains(String(key.dropFirst("__zk_stretch_".count)))
            }
            if key.hasPrefix("__zk_gpress_") {
                return activeKeys.contains(String(key.dropFirst("__zk_gpress_".count)))
            }
            return false
        }
        glassRipples = glassRipples.filter { activeKeys.contains($0.key) }
    }

    /// `true` when every tracked control spring and glass ripple is settled (0 Hz idle).
    public var isSettled: Bool {
        springs.values.allSatisfy(\.isSettled) && !glassRipples.values.contains(where: \.active)
    }

    /// Steps every active spring and glass ripple in the store; returns `true` only while animating.
    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        let safeDt = max(0, min(0.05, dt.isFinite ? dt : 0))
        var active = false
        // Mutates values in place through dictionary indices: no key snapshot, no re-hashing, no allocation per tick.
        var i = springs.startIndex
        while i != springs.endIndex {
            if Self.advance(&springs.values[i], dt: safeDt, reduceMotion: reduceMotion) { active = true }
            springs.formIndex(after: &i)
        }
        var r = glassRipples.startIndex
        while r != glassRipples.endIndex {
            if glassRipples.values[r].active {
                if reduceMotion {
                    glassRipples.values[r].active = false
                    glassRipples.values[r].rippleT = 0.0
                } else {
                    glassRipples.values[r].rippleT += safeDt / 0.28
                    if glassRipples.values[r].rippleT >= 1.0 {
                        glassRipples.values[r].rippleT = 0.0
                        glassRipples.values[r].active = false
                    } else {
                        active = true
                    }
                }
            }
            glassRipples.formIndex(after: &r)
        }
        return active
    }

    /// Advances one spring; returns `true` while it is still moving.
    private static func advance(_ sp: inout Spring1D, dt: Float, reduceMotion: Bool) -> Bool {
        if !sp.value.isFinite || !sp.velocity.isFinite || !sp.target.isFinite {
            sp.snap(to: sp.target.isFinite ? sp.target : 0)
            return false
        }
        if reduceMotion {
            sp.snap(to: sp.target)
            return false
        }
        return sp.step(dt: dt)
    }

    /// Removes all stored animation state.
    public func reset() {
        springs.removeAll(keepingCapacity: true)
        glassRipples.removeAll(keepingCapacity: true)
    }
}

/// Ergonomic `FlexLayout` draw scope resolving named layout rects against `RenderContext` once per frame.
public struct LayoutScope {
    public let resolved: ResolvedRect

    public init(ctx: RenderContext, root: LayoutBox, in boundsPt: CGRect, isRTL: Bool? = nil) {
        self.resolved = ctx.computeLayout(root, in: boundsPt, isRTL: isRTL ?? ctx.isRTL)
    }

    /// Looks up a child layout box's resolved frame in points by `id`.
    public func rect(_ id: String) -> CGRect {
        resolved.rect(id) ?? .zero
    }
}
