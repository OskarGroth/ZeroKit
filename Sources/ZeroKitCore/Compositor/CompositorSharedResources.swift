import CoreGraphics
import Darwin
import Foundation
import Metal
import QuartzCore
import simd

public extension MTLDevice {
    /// CPU-accessible `MTLTexture` storage mode: `.shared` on Apple Silicon / iOS unified memory,
    /// `.managed` on discrete macOS GPUs (where `.shared` is illegal for `MTLTexture`).
    @inline(__always)
    var zkCPUAccessibleTextureStorageMode: MTLStorageMode {
        #if os(macOS)
        return hasUnifiedMemory ? .shared : .managed
        #else
        return .shared
        #endif
    }
}

/// Zero-allocation 128-frame rolling ring buffer tracking real `CAMetalDrawable.presentedTime`
/// cadence, `nextDrawable()` wait stalls, CPU encode time, and GPU execution time.
public struct FrameTimingSample: Sendable {
    public var cpuMs: Double = 0
    public var gpuMs: Double = 0
    public var drawableWaitMs: Double = 0
    public var presentedIntervalMs: Double = 0
    public var dropped: Bool = false

    public init(cpuMs: Double = 0, gpuMs: Double = 0, drawableWaitMs: Double = 0, presentedIntervalMs: Double = 0, dropped: Bool = false) {
        self.cpuMs = cpuMs
        self.gpuMs = gpuMs
        self.drawableWaitMs = drawableWaitMs
        self.presentedIntervalMs = presentedIntervalMs
        self.dropped = dropped
    }
}

public struct FrameTimingSummary: Sendable {
    public var sampleCount: Int = 0
    public var p50PresentedMs: Double = 0
    public var p95PresentedMs: Double = 0
    public var p99PresentedMs: Double = 0
    public var avgGpuMs: Double = 0
    public var p95GpuMs: Double = 0
    public var maxDrawableWaitMs: Double = 0
    public var droppedFrames: Int = 0

    public init() {}
}

public final class FrameTimingRing {
    private let lock = NSLock()
    private var samples: [FrameTimingSample]
    private var writeIndex: Int = 0
    private var totalSubmissions: UInt64 = 0
    private var slotGenerations: [UInt64]
    private var count: Int = 0
    private var lastPresentedTime: CFTimeInterval = 0
    private var totalDropped: Int = 0

    public init(capacity: Int = 128) {
        let cap = max(16, capacity)
        self.samples = Array(repeating: FrameTimingSample(), count: cap)
        self.slotGenerations = Array(repeating: 0, count: cap)
    }

    /// Reserves a ring slot for an in-flight command buffer so its asynchronous GPU completion
    /// handler records `gpuMs` onto the exact frame that submitted it (even when pipelined).
    public func reserveSubmissionSlot() -> (index: Int, generation: UInt64) {
        lock.lock()
        let idx = writeIndex
        totalSubmissions &+= 1
        let gen = totalSubmissions
        samples[idx] = FrameTimingSample()
        slotGenerations[idx] = gen
        writeIndex = (writeIndex + 1) % samples.count
        if count < samples.count { count += 1 }
        lock.unlock()
        return (idx, gen)
    }

    public func finishSubmission(slot: (index: Int, generation: UInt64), cpuMs: Double, drawableWaitMs: Double) {
        lock.lock()
        if slot.index >= 0 && slot.index < samples.count && slotGenerations[slot.index] == slot.generation {
            samples[slot.index].cpuMs = cpuMs
            samples[slot.index].drawableWaitMs = drawableWaitMs
        }
        lock.unlock()
    }

    public func recordSubmission(cpuMs: Double, gpuMs: Double, drawableWaitMs: Double) {
        lock.lock()
        let idx = writeIndex
        totalSubmissions &+= 1
        samples[idx] = FrameTimingSample(cpuMs: cpuMs, gpuMs: gpuMs, drawableWaitMs: drawableWaitMs)
        slotGenerations[idx] = totalSubmissions
        writeIndex = (writeIndex + 1) % samples.count
        if count < samples.count { count += 1 }
        lock.unlock()
    }

    public func recordGpuExecution(slot: (index: Int, generation: UInt64), gpuMs: Double) {
        guard gpuMs > 0 && gpuMs.isFinite else { return }
        lock.lock()
        if slot.index >= 0 && slot.index < samples.count && slotGenerations[slot.index] == slot.generation {
            samples[slot.index].gpuMs = gpuMs
        }
        lock.unlock()
    }

    public func recordPresented(time: CFTimeInterval, expectedVsyncMs: Double = 8.333) {
        _ = recordPresentedWithResult(slot: nil, time: time, expectedVsyncMs: expectedVsyncMs)
    }

    /// Records a monotonic presentation timestamp onto the exact generation-checked submission slot
    /// (when supplied), estimating missed refresh intervals (`floor(dt / vsync - 0.5)`) with
    /// finite-value validation, out-of-order rejection, and saturating integer accumulation.
    public func recordPresented(slot: (index: Int, generation: UInt64)?, time: CFTimeInterval, expectedVsyncMs: Double = 8.333) {
        _ = recordPresentedWithResult(slot: slot, time: time, expectedVsyncMs: expectedVsyncMs)
    }

    /// Internal / SPI variant returning whether the timestamp was accepted plus its measured
    /// interval and missed-vsync count so callers can emit signposts strictly outside `lock`.
    @_spi(ZeroKitGPU)
    public func recordPresentedWithResult(
        slot: (index: Int, generation: UInt64)?,
        time: CFTimeInterval,
        expectedVsyncMs: Double = 8.333
    ) -> (recorded: Bool, intervalMs: Double, missedFrames: Int) {
        guard time.isFinite && time > 0 else { return (false, 0, 0) }
        let safeVsync = (expectedVsyncMs.isFinite && expectedVsyncMs >= 1.0) ? expectedVsyncMs : 8.333
        lock.lock()
        defer { lock.unlock() }
        // If a submission slot was provided, reject stale/post-reset callbacks BEFORE updating
        // `lastPresentedTime` or `totalDropped` so late async handlers cannot corrupt a new session.
        let targetIdx: Int?
        if let s = slot {
            guard s.index >= 0 && s.index < samples.count && slotGenerations[s.index] == s.generation else {
                return (false, 0, 0)
            }
            targetIdx = s.index
        } else if count > 0 {
            targetIdx = (writeIndex + samples.count - 1) % samples.count
        } else {
            targetIdx = nil
        }
        var recordedDeltaMs: Double = 0
        var recordedMissed = 0
        if lastPresentedTime > 0 {
            // Reject out-of-order / non-monotonic presentation callbacks so the baseline never moves backwards
            guard time > lastPresentedTime else { return (false, 0, 0) }
            let deltaMs = (time - lastPresentedTime) * 1000.0
            if deltaMs.isFinite && deltaMs > 0.5 {
                recordedDeltaMs = deltaMs
                let missed: Int
                if deltaMs >= (safeVsync * 1.5 - 1e-6) {
                    let rawMissed = floor((deltaMs / safeVsync) - 0.5 + 1e-9)
                    if rawMissed.isFinite && rawMissed >= 1.0 {
                        missed = Int(min(100_000.0, rawMissed))
                    } else {
                        missed = 1
                    }
                } else {
                    missed = 0
                }
                recordedMissed = missed
                if let idx = targetIdx {
                    samples[idx].presentedIntervalMs = deltaMs
                    samples[idx].dropped = (missed > 0)
                }
                if missed > 0 {
                    totalDropped = min(Int.max - missed, totalDropped) + missed
                }
            }
        }
        lastPresentedTime = time
        return (true, recordedDeltaMs, recordedMissed)
    }

    public func resetPresentedBaseline() {
        lock.lock()
        lastPresentedTime = 0
        lock.unlock()
    }

    /// Clears rolling samples, presentation baseline, and drop counters (useful at benchmark phase boundaries).
    public func reset() {
        lock.lock()
        for i in 0..<samples.count {
            samples[i] = FrameTimingSample()
            slotGenerations[i] = 0
        }
        writeIndex = 0
        count = 0
        lastPresentedTime = 0
        totalDropped = 0
        lock.unlock()
    }

    public func summary() -> FrameTimingSummary {
        lock.lock()
        let n = count
        let snapshot = Array(samples.prefix(n))
        let drops = totalDropped
        lock.unlock()

        var out = FrameTimingSummary()
        out.sampleCount = n
        out.droppedFrames = drops
        guard n > 0 else { return out }

        var intervals: [Double] = []
        intervals.reserveCapacity(n)
        var gpus: [Double] = []
        gpus.reserveCapacity(n)
        var maxWait: Double = 0
        for s in snapshot {
            if s.drawableWaitMs > maxWait { maxWait = s.drawableWaitMs }
            if s.presentedIntervalMs > 0.5 { intervals.append(s.presentedIntervalMs) }
            if s.gpuMs > 0 && s.gpuMs.isFinite { gpus.append(s.gpuMs) }
        }
        out.maxDrawableWaitMs = maxWait
        if !intervals.isEmpty {
            intervals.sort()
            func pct(_ p: Double) -> Double {
                let i = min(intervals.count - 1, max(0, Int((Double(intervals.count - 1) * p).rounded())))
                return intervals[i]
            }
            out.p50PresentedMs = pct(0.50)
            out.p95PresentedMs = pct(0.95)
            out.p99PresentedMs = pct(0.99)
        }
        if !gpus.isEmpty {
            let sum = gpus.reduce(0, +)
            out.avgGpuMs = sum / Double(gpus.count)
            gpus.sort()
            let p95Idx = min(gpus.count - 1, max(0, Int((Double(gpus.count - 1) * 0.95).rounded())))
            out.p95GpuMs = gpus[p95Idx]
        }
        return out
    }
}

public struct PerfMetrics: Sendable {
    public var submissionID: UInt64 = 0
    public var cpuEncodeMs: Double = 0
    public var gpuExecMs: Double = 0
    public var drawableWaitMs: Double = 0
    public var gpuTimingValid: Bool = false
    /// Most recently completed GPU command buffer execution time (may belong to an earlier `lastCompletedGpuSubmissionID`).
    public var lastCompletedGpuMs: Double = 0
    public var lastCompletedGpuSubmissionID: UInt64 = 0
    public var drawCalls: Int = 0
    public var uiInstances: Int = 0
    public var cardCount: Int = 0
    public var glyphQuads: Int = 0
    public var offscreenTargetAllocations: Int = 0
    public var ringBufferBytes: Int = 0
    public var cachedGlyphs: Int = 0
    public var atlasResets: Int = 0
    public var atlasUploads: Int = 0
    public var blurPyramidPasses: Int = 0
    public var offscreenAllocatedBytes: Int = 0
    public var wasSubmitted: Bool = false
    public var psoArchiveLoaded: Bool = false
    public var idlePurgeCount: Int = 0

    public init(
        submissionID: UInt64 = 0,
        cpuEncodeMs: Double = 0,
        gpuExecMs: Double = 0,
        drawableWaitMs: Double = 0,
        gpuTimingValid: Bool = false,
        lastCompletedGpuMs: Double = 0,
        lastCompletedGpuSubmissionID: UInt64 = 0,
        drawCalls: Int = 0,
        uiInstances: Int = 0,
        cardCount: Int = 0,
        glyphQuads: Int = 0,
        offscreenTargetAllocations: Int = 0,
        ringBufferBytes: Int = 0,
        cachedGlyphs: Int = 0,
        atlasResets: Int = 0,
        atlasUploads: Int = 0,
        blurPyramidPasses: Int = 0,
        offscreenAllocatedBytes: Int = 0,
        wasSubmitted: Bool = false,
        psoArchiveLoaded: Bool = false,
        idlePurgeCount: Int = 0
    ) {
        self.submissionID = submissionID
        self.cpuEncodeMs = cpuEncodeMs
        self.gpuExecMs = gpuExecMs
        self.drawableWaitMs = drawableWaitMs
        self.gpuTimingValid = gpuTimingValid
        self.lastCompletedGpuMs = lastCompletedGpuMs
        self.lastCompletedGpuSubmissionID = lastCompletedGpuSubmissionID
        self.drawCalls = drawCalls
        self.uiInstances = uiInstances
        self.cardCount = cardCount
        self.glyphQuads = glyphQuads
        self.offscreenTargetAllocations = offscreenTargetAllocations
        self.ringBufferBytes = ringBufferBytes
        self.cachedGlyphs = cachedGlyphs
        self.atlasResets = atlasResets
        self.atlasUploads = atlasUploads
        self.blurPyramidPasses = blurPyramidPasses
        self.offscreenAllocatedBytes = offscreenAllocatedBytes
        self.wasSubmitted = wasSubmitted
        self.psoArchiveLoaded = psoArchiveLoaded
        self.idlePurgeCount = idlePurgeCount
    }
}

public enum CompositorError: Error {
    case failedToCreateCommandQueue
    case failedToCompileShaders(String)
    case failedToCreatePipeline(String)
    case failedToCreateOffscreenTarget
}

/// Optional custom/extended Metal shader library override (with optional build-time precompiled `.metallib` provider)
/// so host apps or showcases can supply extended shader variants without polluting `ZeroKitCore`'s default `.metallib`.
public struct ShaderLibraryOverride: Sendable {
    public let source: String
    public let sourceHash: UInt64
    public let precompiledDataProvider: @Sendable (UInt64) -> DispatchData?
    public let cardVertexFunction: String
    public let cardFragmentFunction: String

    public init(
        source: String,
        sourceHash: UInt64? = nil,
        cardVertexFunction: String = "cardSurfaceVertex",
        cardFragmentFunction: String = "cardSurfaceFragment",
        precompiledDataProvider: @escaping @Sendable (UInt64) -> DispatchData? = { _ in nil }
    ) {
        self.source = source
        self.sourceHash = sourceHash ?? CompositorSharedResources.fnv64(source)
        self.cardVertexFunction = cardVertexFunction
        self.cardFragmentFunction = cardFragmentFunction
        self.precompiledDataProvider = precompiledDataProvider
    }
}

/// Phase of `CompositorRenderHooks` in which a custom Metal pass is executing.
public enum CompositorHookPhase: Equatable, Sendable {
    case background
    case preGlass
    case postGlass
    case overlay
}

/// Live Metal pass context supplied to `CompositorRenderHooks` (`background`, `preGlass`, `postGlass`, `overlay`),
/// enabling apps to inject custom Metal rendering (e.g. 3D starfields, meshes, particle sims, depth-buffered passes)
/// directly into ZeroKit's single command buffer before or after Liquid Glass compositing.
public struct CompositorPassContext {
    public let phase: CompositorHookPhase
    public let commandBuffer: MTLCommandBuffer
    /// Offscreen scene texture (`nil` on the fast single-pass path when no Liquid Glass blur pyramid is active).
    public let sceneTexture: MTLTexture?
    /// Final presentation or offscreen target texture.
    public let targetTexture: MTLTexture
    /// 6-level `.rgba16Float` optical blur pyramid (`nil` during `background`/`preGlass` or on single-pass frames).
    public let glassMipTexture: MTLTexture?
    public let viewportPx: SIMD2<Int>
    public let uvScale: SIMD2<Float>
    public let scale: Float
    public let scene: RenderScene
    public let compositor: Compositor

    /// The canonical texture this hook phase should draw into:
    /// `sceneTexture ?? targetTexture` for `.background` / `.preGlass` (so Liquid Glass refracts it),
    /// and `targetTexture` for `.postGlass` / `.overlay` (so output composites cleanly on top).
    public var activeTargetTexture: MTLTexture {
        switch phase {
        case .background, .preGlass:
            return sceneTexture ?? targetTexture
        case .postGlass, .overlay:
            return targetTexture
        }
    }

    /// Pixel format of `activeTargetTexture` (`.bgra8Unorm` on SDR displays, `.rgba16Float` on XDR/EDR displays).
    /// Always key custom `MTLRenderPipelineState`s and scratch textures on this format so hooks seamlessly
    /// survive live SDR ↔ XDR display transitions.
    public var activePixelFormat: MTLPixelFormat {
        activeTargetTexture.pixelFormat
    }

    /// `true` when `activeTargetTexture` is half-float Extended Dynamic Range (`.rgba16Float`).
    public var isEDR: Bool {
        activePixelFormat == .rgba16Float
    }

    /// Creates a load/store `MTLRenderPassDescriptor` targeting `texture ?? activeTargetTexture`.
    public func makeLoadRenderPassDescriptor(texture: MTLTexture? = nil) -> MTLRenderPassDescriptor {
        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = texture ?? activeTargetTexture
        desc.colorAttachments[0].loadAction = .load
        desc.colorAttachments[0].storeAction = .store
        return desc
    }

    /// Validates that a custom pipeline's compiled `colorAttachments[0].pixelFormat` matches `activePixelFormat`.
    /// Returns `true` when compatible; in `DEBUG` builds triggers an `assertionFailure` with an actionable XDR fix hint.
    @discardableResult
    public func validateTargetFormat(_ pipelinePixelFormat: MTLPixelFormat, label: String = "CompositorRenderHook") -> Bool {
        let expected = activePixelFormat
        if pipelinePixelFormat != expected {
            assertionFailure(
                "ZeroKit XDR format mismatch in \(label): pipeline compiled for \(pipelinePixelFormat.rawValue) "
                    + "but activeTargetTexture is \(expected.rawValue) (isEDR=\(isEDR)). "
                    + "Key pipelines by ctx.activePixelFormat via CompositorFormatPipelineCache."
            )
            return false
        }
        return true
    }

    /// Bucket-safe maximum UV coordinate for sampling `sceneTexture` (or `targetTexture` when `sceneTexture == nil`)
    /// without reading past `viewportPx` into 256px-bucketed VRAM padding: `(min(texSize, viewportPx) - 1) / texSize`.
    public var validMaxUV: SIMD2<Float> {
        let tex = sceneTexture ?? targetTexture
        let texW = max(1, tex.width)
        let texH = max(1, tex.height)
        let validW = max(1, min(texW, viewportPx.x))
        let validH = max(1, min(texH, viewportPx.y))
        return SIMD2<Float>(
            Float(max(0, validW - 1)) / Float(texW),
            Float(max(0, validH - 1)) / Float(texH)
        )
    }
}

/// Thread-safe, `(MTLDevice, MTLPixelFormat)`-keyed render pipeline cache for `CompositorRenderHooks` extensions.
///
/// Because ZeroKit automatically uses `.rgba16Float` on XDR displays and `.bgra8Unorm` on SDR displays
/// (and switches live when moving windows between screens), custom hooks should resolve pipelines via
/// `cache.pipeline(for: ctx) { pixelFormat in ... }` instead of hardcoding `.bgra8Unorm`.
/// Serializes first-time builds per `(device, pixelFormat)` so concurrent misses compile strictly once.
public final class CompositorFormatPipelineCache: @unchecked Sendable {
    private struct Key: Hashable {
        let deviceID: ObjectIdentifier
        let pixelFormat: MTLPixelFormat
    }

    private let lock = NSLock()
    private var cache: [Key: MTLRenderPipelineState] = [:]

    public init() {}

    /// Returns the cached pipeline for `(device, pixelFormat)`, compiling and caching it strictly once on first request.
    public func pipeline(
        for pixelFormat: MTLPixelFormat,
        device: MTLDevice,
        build: (MTLPixelFormat) throws -> MTLRenderPipelineState
    ) rethrows -> MTLRenderPipelineState {
        let key = Key(deviceID: ObjectIdentifier(device as AnyObject), pixelFormat: pixelFormat)
        lock.lock()
        defer { lock.unlock() }
        if let existing = cache[key] {
            return existing
        }
        let built = try build(pixelFormat)
        cache[key] = built
        return built
    }

    /// Convenience overload keyed directly on `ctx.activeTargetTexture.device` and `ctx.activePixelFormat`.
    public func pipeline(
        for ctx: CompositorPassContext,
        build: (MTLPixelFormat) throws -> MTLRenderPipelineState
    ) rethrows -> MTLRenderPipelineState {
        try pipeline(for: ctx.activePixelFormat, device: ctx.activeTargetTexture.device, build: build)
    }

    /// Number of cached `(device, pixelFormat)` variants currently compiled.
    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return cache.count
    }

    /// Removes all cached pipelines.
    public func clear() {
        lock.lock()
        cache.removeAll(keepingCapacity: false)
        lock.unlock()
    }
}

/// Thread-safe, device-, format-, and size-keyed scratch texture cache for `CompositorRenderHooks` extensions.
///
/// Automatically reallocates when `ctx.activePixelFormat` switches between `.bgra8Unorm` (SDR) and
/// `.rgba16Float` (XDR), when the Metal device changes, or when the viewport resizes.
public final class CompositorFormatTextureCache: @unchecked Sendable {
    private let lock = NSLock()
    private var texture: MTLTexture?
    private var deviceID: ObjectIdentifier?
    private var width: Int = 0
    private var height: Int = 0
    private var pixelFormat: MTLPixelFormat = .invalid
    private var usage: MTLTextureUsage = []
    private var storageMode: MTLStorageMode = .private

    public init() {}

    /// Returns a reusable private scratch texture matching `(device, width, height, pixelFormat, usage, storageMode)`,
    /// reallocating only when device, dimensions, format, usage, or storage mode change.
    public func scratchTexture(
        device: MTLDevice,
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat,
        usage: MTLTextureUsage = [.renderTarget, .shaderRead],
        storageMode: MTLStorageMode = .private,
        label: String? = nil
    ) -> MTLTexture? {
        let w = max(1, width)
        let h = max(1, height)
        let devID = ObjectIdentifier(device as AnyObject)
        lock.lock()
        defer { lock.unlock() }
        if let existing = texture,
           self.deviceID == devID,
           self.width == w,
           self.height == h,
           self.pixelFormat == pixelFormat,
           self.usage == usage,
           self.storageMode == storageMode {
            return existing
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: w, height: h, mipmapped: false)
        desc.usage = usage
        desc.storageMode = storageMode
        guard let created = device.makeTexture(descriptor: desc) else { return nil }
        if let label { created.label = label }
        self.texture = created
        self.deviceID = devID
        self.width = w
        self.height = h
        self.pixelFormat = pixelFormat
        self.usage = usage
        self.storageMode = storageMode
        return created
    }

    /// Convenience overload matching `ctx.activeTargetTexture`'s exact device, dimensions, and `activePixelFormat`.
    public func scratchTexture(
        matching ctx: CompositorPassContext,
        usage: MTLTextureUsage = [.renderTarget, .shaderRead],
        storageMode: MTLStorageMode = .private,
        label: String? = nil
    ) -> MTLTexture? {
        let target = ctx.activeTargetTexture
        return scratchTexture(
            device: target.device,
            width: target.width,
            height: target.height,
            pixelFormat: target.pixelFormat,
            usage: usage,
            storageMode: storageMode,
            label: label
        )
    }

    /// Releases any cached scratch texture.
    public func clear() {
        lock.lock()
        texture = nil
        deviceID = nil
        width = 0
        height = 0
        pixelFormat = .invalid
        usage = []
        lock.unlock()
    }
}

/// Custom Metal render-pass hooks injected into `Compositor`'s frame graph (identical order on single-pass and multi-pass):
/// - `preGlass`: Runs right after layers `0...2` and **before** the 6-mip Liquid Glass blur pyramid (multi-pass) or cutouts/layers `3...4` (single-pass) —
///   anything drawn into `sceneTexture ?? targetTexture` is automatically blurred & refracted by ZeroKit Liquid Glass!
/// - `postGlass`: Runs right after cutouts, `scrollEdgePocket`, and layers `3...4` (`.glassChrome`, `.promotedCard`),
///   and strictly **before** layer `5` (`.overlay`), rendering into `targetTexture`.
/// - `overlay`: Runs after all ZeroKit layers (`0...5`) finish, rendering final custom overlays into `targetTexture`.
public struct CompositorRenderHooks {
    public var background: ((CompositorPassContext) -> Int)?
    public var preGlass: ((CompositorPassContext) -> Int)?
    public var postGlass: ((CompositorPassContext) -> Int)?
    public var overlay: ((CompositorPassContext) -> Int)?

    public init(
        background: ((CompositorPassContext) -> Int)? = nil,
        preGlass: ((CompositorPassContext) -> Int)? = nil,
        postGlass: ((CompositorPassContext) -> Int)? = nil,
        overlay: ((CompositorPassContext) -> Int)? = nil
    ) {
        self.background = background
        self.preGlass = preGlass
        self.postGlass = postGlass
        self.overlay = overlay
    }

    public var hasAnyHook: Bool {
        background != nil || preGlass != nil || postGlass != nil || overlay != nil
    }
}

/// Ergonomic alias for sharing one `GlyphAtlas`, `MTLCommandQueue`, compiled PSOs, binary archive,
/// and `TexturePool` across multiple windows, sheets, and popovers.

/// Live snapshot of multi-window GPU resource sharing health across a `CompositorSharedResources`.
public struct CompositorPoolStats: Sendable, Equatable {
    public let registeredCanvases: Int
    public let activeCanvases: Int
    public let cachedGlyphs: Int
    public let texturePoolBytes: Int
    public let isAtlasVolatile: Bool
}

/// Compatibility alias for `CompositorPoolStats`.

/// Device-keyed singleton sharing compiled `MTLRenderPipelineState`s, command queue,
/// fallback dummy textures, shared `TexturePool`, and the multi-page `GlyphAtlas` across any number of windows/canvases.
public final class CompositorSharedResources {
    private struct CacheKey: Hashable {
        let registryID: UInt64
        let shaderHash: UInt64
        let cardVertexFunction: String
        let cardFragmentFunction: String
    }

    private static let lock = NSLock()
    private static let precompiledLibLock = NSLock()
    private nonisolated(unsafe) static var cache: [CacheKey: CompositorSharedResources] = [:]
    private nonisolated(unsafe) static var precompiledCoreLibByDevice: [UInt64: MTLLibrary] = [:]
    private nonisolated(unsafe) static var defaultShaderOverride: ShaderLibraryOverride?

    internal static func cachePrecompiledCoreLibrary(_ library: MTLLibrary, for device: MTLDevice) {
        precompiledLibLock.lock()
        precompiledCoreLibByDevice[device.registryID] = library
        precompiledLibLock.unlock()
    }

    internal static func precompiledCoreLibrary(for device: MTLDevice) -> MTLLibrary? {
        precompiledLibLock.lock()
        if let cached = precompiledCoreLibByDevice[device.registryID] {
            precompiledLibLock.unlock()
            return cached
        }
        precompiledLibLock.unlock()
        let srcHash = fnv64(ZeroKitShaderSource.source)
        guard let data = ZeroKitCompiledShaders.makeDispatchDataIfCurrent(expectedSourceHash: srcHash),
              let lib = try? device.makeLibrary(data: data) else {
            return nil
        }
        cachePrecompiledCoreLibrary(lib, for: device)
        return lib
    }

    /// Registers a process-wide default shader library override (pass `nil` to restore pure `ZeroKitCore` shaders).
    @_spi(ZeroKitGPU) public static func registerShaderOverride(_ override: ShaderLibraryOverride?) {
        lock.lock()
        defaultShaderOverride = override
        lock.unlock()
    }

    public static func fnv64(_ text: String) -> UInt64 {
        var h: UInt64 = 14695981039346656037
        let prime: UInt64 = 1099511628211
        for b in text.utf8 {
            h ^= UInt64(b)
            h &*= prime
        }
        return h
    }

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public let atlas: GlyphAtlas
    public let fallbackTexture: MTLTexture
    public let library: MTLLibrary
    public let hasUISolidFragment: Bool
    private let cardVertexFunctionName: String
    private let cardFragmentFunctionName: String
    private let psoLock = NSLock()
    private let archiveSaveQueue = DispatchQueue(label: "dev.zerokit.pso-archive", qos: .utility)
    private var loadedArchive: MTLBinaryArchive?
    private let archiveURL: URL?
    private var archiveSaveScheduled = false
    private var compiledDescriptors: [String: MTLRenderPipelineDescriptor] = [:]
    private var activeCompositorIDs: Set<ObjectIdentifier> = []
    private var registeredCompositorIDs: Set<ObjectIdentifier> = []
    private var _sharedTexturePool: TexturePool?
    private var _isAtlasVolatile: Bool = false
    private var _isGPUWorkSuspended: Bool = false
    private var _inFlightBuffers: [MTLCommandBuffer] = []

    /// Returns a process/pool-shared `TexturePool` backed by this pool's `device` and `commandQueue`,
    /// avoiding duplicate decoded image textures across multiple windows and popovers.
    public func sharedTexturePool(maxBudgetMB: Int = 128) -> TexturePool {
        psoLock.lock()
        if let existing = _sharedTexturePool {
            psoLock.unlock()
            return existing
        }
        let pool = TexturePool(device: device, commandQueue: commandQueue, maxBudgetMB: max(16, maxBudgetMB))
        if _isGPUWorkSuspended {
            // Apply inherited suspension BEFORE publishing `_sharedTexturePool` while holding `psoLock`
            // so no concurrent caller or foreground resume can observe an unsuspended pool.
            _ = pool.beginSuspendGPUWork()
        }
        _sharedTexturePool = pool
        psoLock.unlock()
        return pool
    }

    /// Atomically verifies GPU work is not suspended, tracks `cb` for lifecycle drain, optionally runs
    /// `beforeCommit` (e.g. `cb.present(drawable)`), and commits `cb` under `psoLock`.
    /// Returns `false` without committing if GPU work is currently suspended.
    internal func commitCommandBufferIfActive(_ cb: MTLCommandBuffer, beforeCommit: (() -> Void)? = nil) -> Bool {
        psoLock.lock()
        if _isGPUWorkSuspended {
            psoLock.unlock()
            return false
        }
        if _isAtlasVolatile {
            _isAtlasVolatile = false
            atlas.setIdlePurgeable(false)
        }
        _inFlightBuffers.append(cb)
        beforeCommit?()
        cb.commit()
        psoLock.unlock()
        return true
    }

    internal func clearCommittedCommandBuffer(_ cb: MTLCommandBuffer) {
        psoLock.lock()
        _inFlightBuffers.removeAll { $0 === cb }
        let shouldScheduleReclaim = activeCompositorIDs.isEmpty && _inFlightBuffers.isEmpty && !_isAtlasVolatile
        psoLock.unlock()
        if shouldScheduleReclaim {
            scheduleIdleAtlasReclaimOnMain()
        }
    }

    private func scheduleIdleAtlasReclaimOnMain() {
        if Thread.isMainThread {
            reclaimIdleAtlasOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.reclaimIdleAtlasOnMain()
            }
        }
    }

    private func reclaimIdleAtlasOnMain() {
        psoLock.lock()
        let allIdle = activeCompositorIDs.isEmpty && _inFlightBuffers.isEmpty
        if allIdle && !_isAtlasVolatile {
            _isAtlasVolatile = true
            atlas.setIdlePurgeable(true)
        }
        let texPool = allIdle ? _sharedTexturePool : nil
        psoLock.unlock()
        texPool?.trim(toFraction: 0.5)
    }

    /// Halts new async/sync GPU submissions on both this compositor pool and its shared `TexturePool`
    /// (including any lazily created later) and waits for all currently committed buffers to be scheduled.
    /// Flag transitions are serialized under `psoLock`; all GPU waits occur outside the lock.
    public func suspendGPUWork() {
        psoLock.lock()
        _isGPUWorkSuspended = true
        let pendingUploadCmd = _sharedTexturePool?.beginSuspendGPUWork()
        let pendingCmds = _inFlightBuffers
        psoLock.unlock()
        pendingUploadCmd?.waitUntilScheduled()
        for cmd in pendingCmds {
            cmd.waitUntilScheduled()
        }
    }

    /// Resumes queued GPU submissions on both this compositor pool and its shared `TexturePool`.
    /// Serialized under `psoLock` with `suspendGPUWork()` so concurrent calls cannot invert texture pool state.
    public func resumeGPUWork() {
        psoLock.lock()
        _isGPUWorkSuspended = false
        _sharedTexturePool?.resumeGPUWork()
        psoLock.unlock()
    }

    /// Returns `true` while shared GPU submissions are suspended for background execution.
    public var isGPUWorkSuspended: Bool {
        psoLock.lock()
        defer { psoLock.unlock() }
        return _isGPUWorkSuspended
    }

    /// Live diagnostic snapshot of canvases, glyphs, and textures sharing this GPU pool.
    public func poolStats() -> CompositorPoolStats {
        psoLock.lock()
        let reg = registeredCompositorIDs.count
        let act = activeCompositorIDs.count
        let vol = _isAtlasVolatile
        let texPool = _sharedTexturePool
        psoLock.unlock()
        return CompositorPoolStats(
            registeredCanvases: reg,
            activeCanvases: act,
            cachedGlyphs: atlas.cachedGlyphCount,
            texturePoolBytes: texPool?.allocatedBytes ?? 0,
            isAtlasVolatile: vol
        )
    }

    public func registerCompositor(_ compositor: Compositor) {
        psoLock.lock()
        let id = ObjectIdentifier(compositor)
        registeredCompositorIDs.insert(id)
        activeCompositorIDs.insert(id)
        if _isAtlasVolatile {
            _isAtlasVolatile = false
            atlas.setIdlePurgeable(false)
        }
        psoLock.unlock()
    }

    public func unregisterCompositor(_ compositor: Compositor) {
        psoLock.lock()
        let id = ObjectIdentifier(compositor)
        registeredCompositorIDs.remove(id)
        activeCompositorIDs.remove(id)
        let shouldReclaim = activeCompositorIDs.isEmpty && _inFlightBuffers.isEmpty && !_isAtlasVolatile
        psoLock.unlock()
        if shouldReclaim {
            scheduleIdleAtlasReclaimOnMain()
        }
    }

    public func markCompositorActive(_ compositor: Compositor) {
        psoLock.lock()
        activeCompositorIDs.insert(ObjectIdentifier(compositor))
        if _isAtlasVolatile {
            _isAtlasVolatile = false
            atlas.setIdlePurgeable(false)
        }
        psoLock.unlock()
    }

    public func markCompositorIdle(_ compositor: Compositor) {
        psoLock.lock()
        activeCompositorIDs.remove(ObjectIdentifier(compositor))
        let allIdle = activeCompositorIDs.isEmpty && _inFlightBuffers.isEmpty
        if allIdle && !_isAtlasVolatile {
            _isAtlasVolatile = true
            atlas.setIdlePurgeable(true)
        }
        let texPool = allIdle ? _sharedTexturePool : nil
        psoLock.unlock()
        texPool?.trim(toFraction: 0.5)
    }

    private var _glyphDepthStencilWrite: MTLDepthStencilState?
    private var formatPipelines: [String: MTLRenderPipelineState] = [:]

    public func backdropPipeline(for pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        pixelFormat == .bgra8Unorm ? backdropPipeline : cachedFormatPipeline(key: "backdrop", vertex: "fullscreenVertex", fragment: "livingBackdropFragment", blending: false, pixelFormat: pixelFormat)
    }
    public func auroraPipeline(for pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        pixelFormat == .bgra8Unorm ? auroraPipeline : cachedFormatPipeline(key: "aurora", vertex: "fullscreenVertex", fragment: "auroraBackgroundFragment", blending: false, pixelFormat: pixelFormat)
    }
    public func blitPipeline(for pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        pixelFormat == .bgra8Unorm ? blitPipeline : cachedFormatPipeline(key: "blit", vertex: "fullscreenVertex", fragment: "blitFragment", blending: false, pixelFormat: pixelFormat)
    }
    public func scrollEdgePocketPipeline(for pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        pixelFormat == .bgra8Unorm ? scrollEdgePocketPipeline : cachedFormatPipeline(key: "scrollEdgePocket", vertex: "fullscreenVertex", fragment: "scrollEdgePocketFragment", blending: true, pixelFormat: pixelFormat)
    }
    public func cutoutPipeline(for pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        pixelFormat == .bgra8Unorm ? cutoutPipeline : cachedFormatPipeline(key: "cutout", vertex: "fullscreenVertex", fragment: "liveCutoutFragment", blending: false, eraseBlend: true, pixelFormat: pixelFormat)
    }
    public func cardPipeline(for pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        pixelFormat == .bgra8Unorm ? cardPipeline : cachedFormatPipeline(key: "card", vertex: cardVertexFunctionName, fragment: cardFragmentFunctionName, blending: true, pixelFormat: pixelFormat)
    }
    public func uiPipeline(for pixelFormat: MTLPixelFormat, vibrancy: GlyphVibrancy = .none) -> MTLRenderPipelineState? {
        if pixelFormat == .bgra8Unorm {
            switch vibrancy {
            case .none: return uiPipeline
            case .plusLighter: return uiVibrantLighterPipeline
            case .plusDarker: return uiVibrantDarkerPipeline
            }
        }
        return cachedFormatPipeline(key: "ui-\(vibrancy.rawValue)", vertex: "uiSurfaceVertex", fragment: "uiSurfaceFragment", blending: true, vibrantBlend: vibrancy, pixelFormat: pixelFormat)
    }
    public func uiSolidPipeline(for pixelFormat: MTLPixelFormat, vibrancy: GlyphVibrancy = .none) -> MTLRenderPipelineState? {
        if pixelFormat == .bgra8Unorm {
            switch vibrancy {
            case .none: return uiSolidPipeline
            case .plusLighter: return uiSolidVibrantLighterPipeline
            case .plusDarker: return uiSolidVibrantDarkerPipeline
            }
        }
        return cachedFormatPipeline(key: "uiSolid-\(vibrancy.rawValue)", vertex: "uiSurfaceVertex", fragment: "uiSolidFragment", blending: true, vibrantBlend: vibrancy, pixelFormat: pixelFormat)
    }
    public func glyphDepthPipeline(for pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        pixelFormat == .bgra8Unorm
            ? glyphDepthPipeline
            : cachedFormatPipeline(key: "glyphDepth", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, pixelFormat: pixelFormat, depthFormat: .depth32Float)
    }
    public func glyphPipeline(for pixelFormat: MTLPixelFormat, vibrancy: GlyphVibrancy = .none) -> MTLRenderPipelineState? {
        if pixelFormat == .bgra8Unorm {
            switch vibrancy {
            case .none: return glyphPipeline
            case .plusLighter: return glyphVibrantLighterPipeline
            case .plusDarker: return glyphVibrantDarkerPipeline
            }
        }
        return cachedFormatPipeline(key: "glyph-\(vibrancy.rawValue)", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, vibrantBlend: vibrancy, pixelFormat: pixelFormat)
    }

    private func cachedFormatPipeline(
        key: String,
        vertex: String,
        fragment: String,
        blending: Bool,
        eraseBlend: Bool = false,
        vibrantBlend: GlyphVibrancy = .none,
        pixelFormat: MTLPixelFormat = .bgra8Unorm,
        depthFormat: MTLPixelFormat = .invalid
    ) -> MTLRenderPipelineState? {
        let fullKey = "\(key)-fmt\(pixelFormat.rawValue)-d\(depthFormat.rawValue)"
        // Double-checked locking over `formatPipelines` with zero `inout` shared storage
        // so concurrent callers never violate Swift exclusive-access rules or hold `psoLock` across compile.
        psoLock.lock()
        if let existing = formatPipelines[fullKey] {
            psoLock.unlock()
            return existing
        }
        let archiveSnapshot = loadedArchive
        psoLock.unlock()

        guard let compiled = compilePipeline(
            vertex: vertex,
            fragment: fragment,
            blending: blending,
            eraseBlend: eraseBlend,
            vibrantBlend: vibrantBlend,
            pixelFormat: pixelFormat,
            depthFormat: depthFormat,
            archiveSnapshot: archiveSnapshot
        ) else {
            return nil
        }

        psoLock.lock()
        if let existing = formatPipelines[fullKey] {
            psoLock.unlock()
            return existing
        }
        formatPipelines[fullKey] = compiled.pso
        if let copyDesc = compiled.descriptor.copy() as? MTLRenderPipelineDescriptor {
            copyDesc.binaryArchives = nil
            compiledDescriptors[fullKey] = copyDesc
        }
        if compiled.missedArchive {
            scheduleArchiveSaveLocked()
        }
        psoLock.unlock()
        return compiled.pso
    }

    public var backdropPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "backdrop", vertex: "fullscreenVertex", fragment: "livingBackdropFragment", blending: false)
    }
    public var auroraPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "aurora", vertex: "fullscreenVertex", fragment: "auroraBackgroundFragment", blending: false)
    }
    public var appleBlurCopyPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "appleBlurCopy", vertex: "fullscreenVertex", fragment: "appleBlurCopyFragment", blending: false, pixelFormat: .rgba16Float)
    }
    public func appleBlurCopyPipeline(for pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState? {
        pixelFormat == .rgba16Float
            ? appleBlurCopyPipeline
            : cachedFormatPipeline(key: "appleBlurCopy", vertex: "fullscreenVertex", fragment: "appleBlurCopyFragment", blending: false, pixelFormat: pixelFormat)
    }
    public var appleBlurDownsamplePipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "appleBlurDownsample", vertex: "fullscreenVertex", fragment: "appleBlurDownsampleFragment", blending: false, pixelFormat: .rgba16Float)
    }
    public var blitPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "blit", vertex: "fullscreenVertex", fragment: "blitFragment", blending: false)
    }
    public var scrollEdgePocketPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "scrollEdgePocket", vertex: "fullscreenVertex", fragment: "scrollEdgePocketFragment", blending: true)
    }
    public var cutoutPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "cutout", vertex: "fullscreenVertex", fragment: "liveCutoutFragment", blending: false, eraseBlend: true)
    }
    public var cardPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "card", vertex: cardVertexFunctionName, fragment: cardFragmentFunctionName, blending: true)
    }
    public var uiPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "ui", vertex: "uiSurfaceVertex", fragment: "uiSurfaceFragment", blending: true)
    }
    public var uiVibrantLighterPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "uiVibrantLighter", vertex: "uiSurfaceVertex", fragment: "uiSurfaceFragment", blending: true, vibrantBlend: .plusLighter)
    }
    public var uiVibrantDarkerPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "uiVibrantDarker", vertex: "uiSurfaceVertex", fragment: "uiSurfaceFragment", blending: true, vibrantBlend: .plusDarker)
    }
    public var uiSolidPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "uiSolid", vertex: "uiSurfaceVertex", fragment: "uiSolidFragment", blending: true)
    }
    public var uiSolidVibrantLighterPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "uiSolidVibrantLighter", vertex: "uiSurfaceVertex", fragment: "uiSolidFragment", blending: true, vibrantBlend: .plusLighter)
    }
    public var uiSolidVibrantDarkerPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "uiSolidVibrantDarker", vertex: "uiSurfaceVertex", fragment: "uiSolidFragment", blending: true, vibrantBlend: .plusDarker)
    }
    public var glyphPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "glyph", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true)
    }
    public var glyphDepthPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "glyphDepth", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, depthFormat: .depth32Float)
    }
    public var glyphDepthStencilWrite: MTLDepthStencilState? {
        psoLock.lock()
        defer { psoLock.unlock() }
        if let existing = _glyphDepthStencilWrite { return existing }
        let d = MTLDepthStencilDescriptor()
        d.depthCompareFunction = .lessEqual
        d.isDepthWriteEnabled = true
        guard let state = device.makeDepthStencilState(descriptor: d) else { return nil }
        _glyphDepthStencilWrite = state
        return state
    }
    public var glyphVibrantLighterPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "glyphVibrantLighter", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, vibrantBlend: .plusLighter)
    }
    public var glyphVibrantDarkerPipeline: MTLRenderPipelineState? {
        cachedFormatPipeline(key: "glyphVibrantDarker", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, vibrantBlend: .plusDarker)
    }

    public let psoArchiveLoadedFromDisk: Bool
    public let precompiledMetallibLoaded: Bool

    public static func shared(
        for device: MTLDevice,
        symbolRasterizer: SymbolRasterizer? = nil,
        shaderOverride: ShaderLibraryOverride? = nil
    ) throws -> CompositorSharedResources {
        lock.lock()
        defer { lock.unlock() }
        let activeOverride = shaderOverride ?? defaultShaderOverride
        let srcHash = activeOverride?.sourceHash ?? Self.shaderSourceFNV64()
        let cardVF = activeOverride?.cardVertexFunction ?? "cardSurfaceVertex"
        let cardFF = activeOverride?.cardFragmentFunction ?? "cardSurfaceFragment"
        let key = CacheKey(
            registryID: device.registryID,
            shaderHash: srcHash,
            cardVertexFunction: cardVF,
            cardFragmentFunction: cardFF
        )
        if let existing = cache[key] {
            if let r = symbolRasterizer {
                existing.atlas.installSymbolRasterizerIfAbsent(r)
            }
            return existing
        }
        let created = try CompositorSharedResources(
            device: device,
            symbolRasterizer: symbolRasterizer,
            shaderOverride: activeOverride,
            sourceHash: srcHash
        )
        cache[key] = created
        return created
    }

    /// Creates an isolated, non-singleton GPU resource pool (useful for dedicated multi-window groups or deterministic tests).
    public static func makeIsolated(
        for device: MTLDevice,
        symbolRasterizer: SymbolRasterizer? = nil,
        shaderOverride: ShaderLibraryOverride? = nil
    ) throws -> CompositorSharedResources {
        let activeOverride: ShaderLibraryOverride?
        if let explicit = shaderOverride {
            activeOverride = explicit
        } else {
            lock.lock()
            activeOverride = defaultShaderOverride
            lock.unlock()
        }
        let srcHash = activeOverride?.sourceHash ?? Self.shaderSourceFNV64()
        return try CompositorSharedResources(
            device: device,
            symbolRasterizer: symbolRasterizer,
            shaderOverride: activeOverride,
            sourceHash: srcHash
        )
    }

    private init(
        device: MTLDevice,
        symbolRasterizer: SymbolRasterizer?,
        shaderOverride: ShaderLibraryOverride?,
        sourceHash srcHash: UInt64
    ) throws {
        self.device = device
        self.cardVertexFunctionName = shaderOverride?.cardVertexFunction ?? "cardSurfaceVertex"
        self.cardFragmentFunctionName = shaderOverride?.cardFragmentFunction ?? "cardSurfaceFragment"
        guard let queue = device.makeCommandQueue() else {
            throw CompositorError.failedToCreateCommandQueue
        }
        self.commandQueue = queue
        self.atlas = GlyphAtlas(device: device, pageSize: 2048, symbolRasterizer: symbolRasterizer)

        // 2x2 zeroed fallback texture preventing Metal nil-binding & read/write aliasing hazards
        let fbDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 2, height: 2, mipmapped: false)
        fbDesc.usage = [.shaderRead]
        fbDesc.storageMode = device.zkCPUAccessibleTextureStorageMode
        guard let fb = device.makeTexture(descriptor: fbDesc) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        let zeros = [UInt8](repeating: 0, count: 16)
        fb.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: zeros, bytesPerRow: 8)
        self.fallbackTexture = fb

        // Prefer build-time precompiled `.metallib` (0 runtime MSL compiler heap, ~120ms faster launch!)
        // Verified by exact FNV-1a hash against shader source; falls back to runtime compile if edited.
        let shaderSource = shaderOverride?.source ?? ZeroKitShaderSource.source
        let precompiledData = shaderOverride?.precompiledDataProvider(srcHash)
            ?? (shaderOverride == nil ? ZeroKitCompiledShaders.makeDispatchDataIfCurrent(expectedSourceHash: srcHash) : nil)
        let library: MTLLibrary
        var usedPrecompiled = false
        if let precompiled = precompiledData,
           let preLib = try? device.makeLibrary(data: precompiled) {
            library = preLib
            usedPrecompiled = true
        } else {
            let opts = MTLCompileOptions()
            // Use IEEE-safe math so NaN/Inf guards in .rgba16Float blur passes remain valid
            if #available(macOS 15.0, iOS 18.0, *) {
                opts.mathMode = .safe
            } else {
                opts.fastMathEnabled = false
            }
            do {
                library = try device.makeLibrary(source: shaderSource, options: opts)
            } catch {
                throw CompositorError.failedToCompileShaders("\(error)")
            }
        }
        // Fail fast with a clean typed error instead of crashing mid-frame if a custom shader override omits required entrypoints.
        // Note: `uiSolidFragment` is intentionally OPTIONAL so third-party v0.3.0 shader overrides remain 100% compatible.
        let requiredFunctions = [
            "fullscreenVertex", "livingBackdropFragment", "auroraBackgroundFragment",
            "appleBlurCopyFragment", "appleBlurDownsampleFragment", "blitFragment",
            "scrollEdgePocketFragment", "liveCutoutFragment",
            self.cardVertexFunctionName, self.cardFragmentFunctionName,
            "uiSurfaceVertex", "uiSurfaceFragment",
            "glyphQuadVertex", "glyphQuadFragment"
        ]
        for fnName in requiredFunctions {
            if library.makeFunction(name: fnName) == nil {
                throw CompositorError.failedToCompileShaders("Missing required Metal shader function '\(fnName)'")
            }
        }
        self.library = library
        self.hasUISolidFragment = (library.makeFunction(name: "uiSolidFragment") != nil)
        self.precompiledMetallibLoaded = usedPrecompiled
        if shaderOverride == nil && usedPrecompiled {
            Self.cachePrecompiledCoreLibrary(library, for: device)
        }

        // Disk-cached MTLBinaryArchive keyed by (shader source hash, card function names, GPU registryID, OS version)
        // skips AGX shader ISA compilation on warm launches; pipelines themselves are created LAZILY on first use!
        // Note: iOS Simulator Metal devices lack a physical slice ID and assert inside serialize(to:), so disable archive persistence on Simulator.
        #if targetEnvironment(simulator)
        self.archiveURL = nil
        self.loadedArchive = nil
        self.psoArchiveLoadedFromDisk = false
        #else
        let url = Self.psoArchiveURL(
            for: device,
            sourceHash: srcHash,
            cardVertex: self.cardVertexFunctionName,
            cardFragment: self.cardFragmentFunctionName
        )
        self.archiveURL = url
        var archive: MTLBinaryArchive? = nil
        if let url, FileManager.default.isReadableFile(atPath: url.path) {
            let bad = MTLBinaryArchiveDescriptor()
            bad.url = url
            archive = try? device.makeBinaryArchive(descriptor: bad)
        }
        self.loadedArchive = archive
        self.psoArchiveLoadedFromDisk = (archive != nil)
        #endif
    }

    private func compilePipeline(
        vertex: String,
        fragment: String,
        blending: Bool,
        eraseBlend: Bool,
        vibrantBlend: GlyphVibrancy,
        pixelFormat: MTLPixelFormat,
        depthFormat: MTLPixelFormat,
        archiveSnapshot: MTLBinaryArchive?
    ) -> (pso: MTLRenderPipelineState, descriptor: MTLRenderPipelineDescriptor, missedArchive: Bool)? {
        guard let vf = library.makeFunction(name: vertex) else {
            return nil
        }
        // On floating-point EDR targets (`.rgba16Float`), fixed-function `.add` / `.reverseSubtract` never clamps,
        // allowing Dark Mode `.plusLighter` vibrant text on glass to exceed 1.0 HDR and Light Mode `.plusDarker` to
        // underflow below 0.0. On Apple Silicon GPUs, bind the tile-memory programmable-blending variant (`[[color(0)]]`)
        // which matches CoreAnimation `vibrantColorMatrix` (`inputClamp = 1`) with zero extra passes.
        let useProgrammableVibrantClamp: Bool = {
            guard pixelFormat == .rgba16Float, vibrantBlend != .none, device.supportsFamily(.apple1) else {
                return false
            }
            let suffix = (vibrantBlend == .plusLighter) ? "PlusLighter" : "PlusDarker"
            return library.makeFunction(name: fragment + suffix) != nil
        }()
        let resolvedFragmentName: String = {
            guard useProgrammableVibrantClamp else { return fragment }
            return fragment + ((vibrantBlend == .plusLighter) ? "PlusLighter" : "PlusDarker")
        }()
        guard let ff = library.makeFunction(name: resolvedFragmentName) else {
            return nil
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vf
        desc.fragmentFunction = ff
        if depthFormat != .invalid {
            desc.depthAttachmentPixelFormat = depthFormat
        }
        guard let att = desc.colorAttachments[0] else {
            return nil
        }
        att.pixelFormat = pixelFormat
        if useProgrammableVibrantClamp {
            att.isBlendingEnabled = false
        } else if eraseBlend {
            att.isBlendingEnabled = true
            att.sourceRGBBlendFactor = .zero
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .zero
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        } else if vibrantBlend == .plusLighter {
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .one
            att.alphaBlendOperation = .add
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        } else if vibrantBlend == .plusDarker {
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .reverseSubtract
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .one
            att.alphaBlendOperation = .add
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        } else if blending {
            att.isBlendingEnabled = true
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        let pso: MTLRenderPipelineState
        var missedArchive = false
        if let arch = archiveSnapshot {
            desc.binaryArchives = [arch]
            if let cached = try? device.makeRenderPipelineState(descriptor: desc, options: [.failOnBinaryArchiveMiss], reflection: nil) {
                pso = cached
            } else {
                missedArchive = true
                desc.binaryArchives = nil
                guard let compiled = try? device.makeRenderPipelineState(descriptor: desc) else {
                    return nil
                }
                pso = compiled
            }
        } else {
            missedArchive = true
            guard let compiled = try? device.makeRenderPipelineState(descriptor: desc) else {
                return nil
            }
            pso = compiled
        }
        return (pso, desc, missedArchive)
    }

    private func scheduleArchiveSaveLocked() {
        guard let dstURL = archiveURL, !archiveSaveScheduled else { return }
        archiveSaveScheduled = true
        let dev = device
        archiveSaveQueue.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self else { return }
            self.psoLock.lock()
            let descs = Array(self.compiledDescriptors.values)
            self.archiveSaveScheduled = false
            self.psoLock.unlock()
            guard !descs.isEmpty else { return }
            let bad = MTLBinaryArchiveDescriptor()
            if FileManager.default.isReadableFile(atPath: dstURL.path) {
                bad.url = dstURL
            }
            guard let arch = (try? dev.makeBinaryArchive(descriptor: bad))
                    ?? (try? dev.makeBinaryArchive(descriptor: MTLBinaryArchiveDescriptor())) else { return }
            var addedAny = false
            for pd in descs {
                guard let copy = pd.copy() as? MTLRenderPipelineDescriptor else { continue }
                copy.binaryArchives = nil
                if (try? arch.addRenderPipelineFunctions(descriptor: copy)) != nil {
                    addedAny = true
                }
            }
            guard addedAny else { return }
            let tmpURL = dstURL.appendingPathExtension("tmp.\(getpid()).\(UUID().uuidString.prefix(6))")
            do {
                try arch.serialize(to: tmpURL)
                _ = try FileManager.default.replaceItemAt(dstURL, withItemAt: tmpURL)
                self.psoLock.lock()
                self.loadedArchive = arch
                self.psoLock.unlock()
            } catch {
                try? FileManager.default.removeItem(at: tmpURL)
            }
        }
    }

    private static func shaderSourceFNV64() -> UInt64 {
        fnv64(ZeroKitShaderSource.source)
    }

    private static func psoArchiveURL(
        for device: MTLDevice,
        sourceHash: UInt64,
        cardVertex: String = "cardSurfaceVertex",
        cardFragment: String = "cardSurfaceFragment"
    ) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("ZeroKit", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var h = sourceHash
        let prime: UInt64 = 1099511628211
        h ^= device.registryID
        h &*= prime
        for b in cardVertex.utf8 { h ^= UInt64(b); h &*= prime }
        h ^= 0xFF; h &*= prime
        for b in cardFragment.utf8 { h ^= UInt64(b); h &*= prime }
        for b in ProcessInfo.processInfo.operatingSystemVersionString.utf8 {
            h ^= UInt64(b)
            h &*= prime
        }
        return dir.appendingPathComponent(String(format: "pso-%016llx.metallibcache", h))
    }
}

