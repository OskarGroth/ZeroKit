import Foundation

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
