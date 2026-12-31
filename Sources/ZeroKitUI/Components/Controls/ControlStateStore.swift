import CoreGraphics
import Foundation
import ZeroKitCore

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
    private var springs: [String: Spring1D] = [:]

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
        // Mutates values in place through dictionary indices: no key snapshot, no re-hashing, no allocation per tick.
        var i = springs.startIndex
        while i != springs.endIndex {
            if Self.advance(&springs.values[i], dt: safeDt, reduceMotion: reduceMotion) { active = true }
            springs.formIndex(after: &i)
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
