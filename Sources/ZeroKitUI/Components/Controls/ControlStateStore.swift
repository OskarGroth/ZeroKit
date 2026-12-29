import CoreGraphics
import Foundation
import ZeroKitCore

/// Unified keyed 120 Hz animation state store for ZeroKitUI controls (`MacOSControls`, `*Atom`, custom micro-interactions).
///
/// Keeps spring animations (switch travel, LiftLayer glass lens inflation, segmented indicators, disclosure cards)
/// decoupled from draw calls while guaranteeing true `0 Hz` idle settle once all springs rest.
public final class ControlStateStore {
    private struct RegisteredSwitch {
        var trackRect: CGRect
        var clipRect: CGRect?
        var isOn: Bool
        var isEnabled: Bool
    }

    private struct ActiveSwitchDrag {
        let id: String
        let trackRect: CGRect
        let startX: CGFloat
        let startOn: Bool
        var progress: Float
        var moved: Bool
    }

    private var springs: [String: Spring1D] = [:]
    private var switches: [String: RegisteredSwitch] = [:]
    private var activeSwitchDrag: ActiveSwitchDrag? = nil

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

    /// Clears registered switch hit rects at the start of each frame before re-emitting visible switches.
    /// Does not cancel an active in-progress switch drag.
    public func clearSwitchGeometry() {
        switches.removeAll(keepingCapacity: true)
    }

    /// Registers the rendered track rect for a macOS 27 toggle switch so `handleSwitchPointerDown/Drag/Up`
    /// can drive smooth thumb dragging and `LiftLayer` clear Liquid Glass lens inflation automatically.
    public func registerSwitchGeometry(
        id: String,
        trackRect: CGRect,
        isOn: Bool,
        isEnabled: Bool,
        clipRect: CGRect? = nil
    ) {
        switches[id] = RegisteredSwitch(trackRect: trackRect, clipRect: clipRect, isOn: isOn, isEnabled: isEnabled)
    }

    /// `true` while the user is actively pressing or dragging any registered toggle switch (or a specific `id`).
    public func isDraggingSwitch(id: String? = nil) -> Bool {
        guard let drag = activeSwitchDrag else { return false }
        return id == nil || drag.id == id
    }

    /// Begins pressing/dragging a registered toggle switch if `pointPt` hits its track; returns `true` when claimed.
    @discardableResult
    public func handleSwitchPointerDown(at pointPt: CGPoint) -> Bool {
        for (id, info) in switches {
            guard info.isEnabled else { continue }
            let hit = info.trackRect.insetBy(dx: -4, dy: -4)
            let clipped = info.clipRect.map { hit.intersection($0) } ?? hit
            guard !clipped.isEmpty, clipped.contains(pointPt) else { continue }
            activeSwitchDrag = ActiveSwitchDrag(
                id: id,
                trackRect: info.trackRect,
                startX: pointPt.x,
                startOn: info.isOn,
                progress: info.isOn ? 1.0 : 0.0,
                moved: false
            )
            return true
        }
        return false
    }

    /// Updates the active dragged toggle switch's live thumb progress; returns `true` while a switch drag is active.
    @discardableResult
    public func handleSwitchPointerDrag(to pointPt: CGPoint) -> Bool {
        guard var drag = activeSwitchDrag else { return false }
        if abs(pointPt.x - drag.startX) > 3.0 {
            drag.moved = true
        }
        if drag.moved {
            let travel = max(1.0, drag.trackRect.width - 36.0)
            let base: Float = drag.startOn ? 1.0 : 0.0
            let delta = Float((pointPt.x - drag.startX) / travel)
            drag.progress = max(0.0, min(1.0, base + delta))
            snap(id: "__zk_switch_\(drag.id)", to: drag.progress)
        }
        activeSwitchDrag = drag
        return true
    }

    /// Ends the active switch press/drag and returns `(id, newValue)` when a switch was being tracked.
    /// Tap without dragging toggles `!startOn`; dragging commits `progress >= 0.5`.
    @discardableResult
    public func handleSwitchPointerUp(cancelled: Bool = false) -> (id: String, newValue: Bool)? {
        guard let drag = activeSwitchDrag else { return nil }
        activeSwitchDrag = nil
        guard !cancelled, let info = switches[drag.id], info.isEnabled else {
            return nil
        }
        let nextValue = drag.moved ? (drag.progress >= 0.5) : !drag.startOn
        // Seed switch spring at the exact current thumb position so it settles smoothly to nextValue
        if var sp = springs["__zk_switch_\(drag.id)"] {
            sp.value = drag.progress
            sp.velocity = 0
            sp.target = nextValue ? 1.0 : 0.0
            springs["__zk_switch_\(drag.id)"] = sp
        }
        return (drag.id, nextValue)
    }

    /// Resolves (or lazily seeds) the live `[0, 1]` macOS 27 toggle switch travel spring for `id`.
    public func resolveSwitchProgress(id: String, isOn: Bool, reduceMotion: Bool = false) -> Float {
        if let drag = activeSwitchDrag, drag.id == id {
            return drag.progress
        }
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
        let activeLift = isLifted || (activeSwitchDrag?.id == id)
        let val = spring(
            id: "__zk_lift_\(id)",
            target: activeLift ? 1.0 : 0.0,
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
        switches.removeValue(forKey: id)
        if activeSwitchDrag?.id == id {
            activeSwitchDrag = nil
        }
    }

    /// Drops any spring keys not present in `activeKeys` to keep dynamic lists memory-bounded.
    public func prune(keeping activeKeys: Set<String>) {
        switches = switches.filter { activeKeys.contains($0.key) }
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
        switches.removeAll(keepingCapacity: true)
        activeSwitchDrag = nil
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
