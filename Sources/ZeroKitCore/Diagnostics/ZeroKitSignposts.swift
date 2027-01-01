import Foundation
import OSLog

/// Low-overhead Instruments `OSSignposter` telemetry for the ZeroKit render pipeline.
///
/// Correlates synchronous CPU phases (`Frame.Build`, `Frame.Acquire`, `Frame.Encode`,
/// `Upload.TextureBatch`) and asynchronous GPU/presentation milestones (`Frame.GPU`,
/// `Frame.Presented`, `Frame.Dropped`, `Text.AtlasUpload`, `Idle.Reclaim`) directly on
/// Apple Instruments' WindowServer and AGX Metal timelines across macOS 14+ and iOS 17+.
///
/// Every entry point checks `OSSignposter.isEnabled` before formatting metadata so
/// steady-state 120 Hz loops incur zero heap allocations and near-zero overhead when
/// tracing is not active. Asynchronous milestones intentionally use point events rather
/// than open intervals so aborted, error, or synchronous `presentsWithTransaction` frames
/// can never leak dangling spans in Instruments.
public enum ZeroKitSignposts {
    public static let subsystem = "dev.zerokit.render"
    public static let category = "FramePipeline"

    private static let signposter = OSSignposter(subsystem: subsystem, category: category)

    /// Fast atomic check indicating whether Instruments or `log` is actively recording
    /// signposts for `dev.zerokit.render`.
    @inline(__always)
    public static var isEnabled: Bool {
        signposter.isEnabled
    }

    // MARK: - Synchronous CPU Intervals

    @inline(__always)
    public static func beginFrameBuild() -> OSSignpostIntervalState? {
        guard signposter.isEnabled else { return nil }
        return signposter.beginInterval("Frame.Build", id: signposter.makeSignpostID())
    }

    @inline(__always)
    public static func endFrameBuild(
        _ state: OSSignpostIntervalState?,
        uiInstances: Int,
        cards: Int,
        glyphQuads: Int
    ) {
        guard let state else { return }
        signposter.endInterval(
            "Frame.Build",
            state,
            "ui=\(uiInstances, privacy: .public) cards=\(cards, privacy: .public) glyphs=\(glyphQuads, privacy: .public)"
        )
    }

    @inline(__always)
    public static func beginDrawableAcquire() -> OSSignpostIntervalState? {
        guard signposter.isEnabled else { return nil }
        return signposter.beginInterval("Frame.Acquire", id: signposter.makeSignpostID())
    }

    @inline(__always)
    public static func endDrawableAcquire(
        _ state: OSSignpostIntervalState?,
        acquired: Bool
    ) {
        guard let state else { return }
        signposter.endInterval(
            "Frame.Acquire",
            state,
            "acquired=\(acquired ? 1 : 0, privacy: .public)"
        )
    }

    @inline(__always)
    public static func beginEncode() -> OSSignpostIntervalState? {
        guard signposter.isEnabled else { return nil }
        return signposter.beginInterval("Frame.Encode", id: signposter.makeSignpostID())
    }

    @inline(__always)
    public static func endEncode(
        _ state: OSSignpostIntervalState?,
        submissionID: UInt64,
        drawCalls: Int,
        submitted: Bool,
        syncPresent: Bool
    ) {
        guard let state else { return }
        signposter.endInterval(
            "Frame.Encode",
            state,
            "id=\(submissionID, privacy: .public) draws=\(drawCalls, privacy: .public) submitted=\(submitted ? 1 : 0, privacy: .public) sync=\(syncPresent ? 1 : 0, privacy: .public)"
        )
    }

    @inline(__always)
    public static func beginTextureUploadBatch(count: Int, bytes: Int) -> OSSignpostIntervalState? {
        guard signposter.isEnabled else { return nil }
        return signposter.beginInterval(
            "Upload.TextureBatch",
            id: signposter.makeSignpostID(),
            "count=\(count, privacy: .public) bytes=\(bytes, privacy: .public)"
        )
    }

    @inline(__always)
    public static func endTextureUploadBatch(
        _ state: OSSignpostIntervalState?,
        submitted: Bool
    ) {
        guard let state else { return }
        signposter.endInterval(
            "Upload.TextureBatch",
            state,
            "submitted=\(submitted ? 1 : 0, privacy: .public)"
        )
    }

    // MARK: - Asynchronous & Discrete Point Events

    @inline(__always)
    public static func emitGPUCompleted(submissionID: UInt64, gpuMs: Double) {
        guard signposter.isEnabled else { return }
        signposter.emitEvent(
            "Frame.GPU",
            "id=\(submissionID, privacy: .public) gpuMs=\(gpuMs, format: .fixed(precision: 3), privacy: .public)"
        )
    }

    @inline(__always)
    public static func emitGPUError(submissionID: UInt64) {
        guard signposter.isEnabled else { return }
        signposter.emitEvent(
            "Frame.GPU",
            "id=\(submissionID, privacy: .public) error=1"
        )
    }

    @inline(__always)
    public static func emitPresented(submissionID: UInt64, intervalMs: Double) {
        guard signposter.isEnabled else { return }
        signposter.emitEvent(
            "Frame.Presented",
            "id=\(submissionID, privacy: .public) dtMs=\(intervalMs, format: .fixed(precision: 3), privacy: .public)"
        )
    }

    @inline(__always)
    public static func emitDropped(
        reason: StaticString,
        submissionID: UInt64 = 0,
        missedFrames: Int = 1,
        intervalMs: Double = 0,
        vsyncMs: Double = 0
    ) {
        guard signposter.isEnabled else { return }
        signposter.emitEvent(
            "Frame.Dropped",
            "reason=\(reason, privacy: .public) id=\(submissionID, privacy: .public) missed=\(missedFrames, privacy: .public) dtMs=\(intervalMs, format: .fixed(precision: 3), privacy: .public) vsyncMs=\(vsyncMs, format: .fixed(precision: 3), privacy: .public)"
        )
    }

    @inline(__always)
    public static func emitTextAtlasUpload(
        glyphCount: Int,
        cachedTotal: Int,
        resets: Int
    ) {
        guard signposter.isEnabled else { return }
        signposter.emitEvent(
            "Text.AtlasUpload",
            "glyphs=\(glyphCount, privacy: .public) cached=\(cachedTotal, privacy: .public) resets=\(resets, privacy: .public)"
        )
    }

    @inline(__always)
    public static func emitIdleReclaim(purgeCount: Int) {
        guard signposter.isEnabled else { return }
        signposter.emitEvent(
            "Idle.Reclaim",
            "purges=\(purgeCount, privacy: .public)"
        )
    }
}
