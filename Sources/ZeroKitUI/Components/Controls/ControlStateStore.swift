import CoreGraphics
import Foundation
import ZeroKitCore

/// Unified keyed 120 Hz animation state store for ZeroKitUI controls (`MacOSControls`, `*Atom`, custom micro-interactions).
///
/// Keeps spring animations (switch travel, LiftLayer glass lens inflation, segmented indicators, disclosure cards)
/// decoupled from draw calls while guaranteeing true `0 Hz` idle settle once all springs rest.
public final class ControlStateStore {
    private var springs: [String: Spring1D] = [:]

    public init() {}

    /// Reads or lazily initializes a keyed spring (stiffness/damping), updating its target for the current frame.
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
        if var existing = springs[id] {
            existing.stiffness = safeStiff
            existing.damping = safeDamp
            if reduceMotion || !existing.value.isFinite || !existing.velocity.isFinite {
                existing.snap(to: safeTarget)
            } else {
                existing.target = safeTarget
            }
            springs[id] = existing
            return existing.value
        }
        let initial = Spring1D(value: safeTarget, target: safeTarget, stiffness: safeStiff, damping: safeDamp)
        springs[id] = initial
        return initial.value
    }

    /// Reads or lazily initializes an Apple-calibrated `(response, dampingFraction)` keyed spring.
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
        if var existing = springs[id] {
            if reduceMotion || !existing.value.isFinite || !existing.velocity.isFinite {
                existing.snap(to: safeTarget)
            } else {
                existing.target = safeTarget
            }
            springs[id] = existing
            return existing.value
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

    /// Resolves (or lazily seeds) the live `[0, 1]` macOS 27 toggle switch travel spring for `id`.
    public func resolveSwitchProgress(id: String, isOn: Bool, reduceMotion: Bool = false) -> Float {
        let val = spring(
            id: "__zk_switch_\(id)",
            target: isOn ? 1.0 : 0.0,
            response: 0.24,
            dampingFraction: 0.84,
            epsilon: 0.002,
            reduceMotion: reduceMotion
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

    /// Snaps a keyed spring immediately to `value` with zero velocity.
    public func snap(id: String, to value: Float, stiffness: Float = 500, damping: Float = 36) {
        let safe = value.isFinite ? value : 0
        let safeStiff = stiffness.isFinite ? max(1, min(10_000, stiffness)) : 500
        let safeDamp = damping.isFinite ? max(1, min(1_000, damping)) : 36
        springs[id] = Spring1D(value: safe, target: safe, stiffness: safeStiff, damping: safeDamp)
    }

    /// Removes cached spring state for a single control `id` (including namespaced switch/lift springs).
    public func remove(id: String) {
        springs.removeValue(forKey: id)
        springs.removeValue(forKey: "__zk_switch_\(id)")
        springs.removeValue(forKey: "__zk_lift_\(id)")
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
            return false
        }
    }

    /// `true` when every tracked control spring is settled (0 Hz idle).
    public var isSettled: Bool {
        springs.values.allSatisfy(\.isSettled)
    }

    /// Steps every active spring in the store; returns `true` only while at least one spring is still moving.
    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        let safeDt = max(0, min(0.05, dt.isFinite ? dt : 0))
        var active = false
        for key in Array(springs.keys) {
            guard var sp = springs[key] else { continue }
            if !sp.value.isFinite || !sp.velocity.isFinite || !sp.target.isFinite {
                sp.snap(to: sp.target.isFinite ? sp.target : 0)
                springs[key] = sp
                continue
            }
            if reduceMotion {
                if abs(sp.value - sp.target) > 1e-4 || abs(sp.velocity) > 1e-4 {
                    sp.snap(to: sp.target)
                    springs[key] = sp
                }
            } else if sp.step(dt: safeDt) {
                springs[key] = sp
                active = true
            } else {
                springs[key] = sp
            }
        }
        return active
    }

    /// Removes all stored animation state.
    public func reset() {
        springs.removeAll(keepingCapacity: true)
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
