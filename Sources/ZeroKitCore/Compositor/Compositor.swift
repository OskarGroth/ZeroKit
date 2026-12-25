import CoreGraphics
import Darwin
import Foundation
import Metal
import QuartzCore
import simd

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
        guard time > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if lastPresentedTime > 0 {
            let deltaMs = (time - lastPresentedTime) * 1000.0
            if deltaMs > 0.5 && deltaMs < 250.0 {
                let prevIdx = (writeIndex + samples.count - 1) % samples.count
                samples[prevIdx].presentedIntervalMs = deltaMs
                let isDrop = deltaMs > max(18.0, expectedVsyncMs * 1.65)
                samples[prevIdx].dropped = isDrop
                if isDrop { totalDropped += 1 }
            }
        }
        lastPresentedTime = time
    }

    public func resetPresentedBaseline() {
        lock.lock()
        lastPresentedTime = 0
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
    public var cpuEncodeMs: Double = 0
    public var gpuExecMs: Double = 0
    public var drawableWaitMs: Double = 0
    public var gpuTimingValid: Bool = false
    public var drawCalls: Int = 0
    public var uiInstances: Int = 0
    public var cardCount: Int = 0
    public var glyphQuads: Int = 0
    public var offscreenTargetAllocations: Int = 0
    public var ringBufferBytes: Int = 0
    public var cachedGlyphs: Int = 0
    public var atlasResets: Int = 0
    public var wasSubmitted: Bool = false
    public var psoArchiveLoaded: Bool = false
    public var idlePurgeCount: Int = 0

    public init(
        cpuEncodeMs: Double = 0,
        gpuExecMs: Double = 0,
        drawableWaitMs: Double = 0,
        gpuTimingValid: Bool = false,
        drawCalls: Int = 0,
        uiInstances: Int = 0,
        cardCount: Int = 0,
        glyphQuads: Int = 0,
        offscreenTargetAllocations: Int = 0,
        ringBufferBytes: Int = 0,
        cachedGlyphs: Int = 0,
        atlasResets: Int = 0,
        wasSubmitted: Bool = false,
        psoArchiveLoaded: Bool = false,
        idlePurgeCount: Int = 0
    ) {
        self.cpuEncodeMs = cpuEncodeMs
        self.gpuExecMs = gpuExecMs
        self.drawableWaitMs = drawableWaitMs
        self.gpuTimingValid = gpuTimingValid
        self.drawCalls = drawCalls
        self.uiInstances = uiInstances
        self.cardCount = cardCount
        self.glyphQuads = glyphQuads
        self.offscreenTargetAllocations = offscreenTargetAllocations
        self.ringBufferBytes = ringBufferBytes
        self.cachedGlyphs = cachedGlyphs
        self.atlasResets = atlasResets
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
public typealias ZeroKitSharedPool = CompositorSharedResources

/// Live snapshot of multi-window GPU resource sharing health across a `ZeroKitSharedPool`.
public struct ZeroKitPoolStats: Sendable, Equatable {
    public let registeredCanvases: Int
    public let activeCanvases: Int
    public let cachedGlyphs: Int
    public let texturePoolBytes: Int
    public let isAtlasVolatile: Bool
}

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
    private nonisolated(unsafe) static var cache: [CacheKey: CompositorSharedResources] = [:]
    private nonisolated(unsafe) static var defaultShaderOverride: ShaderLibraryOverride?

    /// Registers a process-wide default shader library override (pass `nil` to restore pure `ZeroKitCore` shaders).
    public static func registerShaderOverride(_ override: ShaderLibraryOverride?) {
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

    /// Returns a process/pool-shared `TexturePool` backed by this pool's `device` and `commandQueue`,
    /// avoiding duplicate decoded image textures across multiple windows and popovers.
    public func sharedTexturePool(maxBudgetMB: Int = 128) -> TexturePool {
        psoLock.lock()
        defer { psoLock.unlock() }
        if let existing = _sharedTexturePool {
            return existing
        }
        let pool = TexturePool(device: device, commandQueue: commandQueue, maxBudgetMB: max(16, maxBudgetMB))
        _sharedTexturePool = pool
        return pool
    }

    /// Live diagnostic snapshot of canvases, glyphs, and textures sharing this GPU pool.
    public func poolStats() -> ZeroKitPoolStats {
        psoLock.lock()
        let reg = registeredCompositorIDs.count
        let act = activeCompositorIDs.count
        let vol = _isAtlasVolatile
        let texPool = _sharedTexturePool
        psoLock.unlock()
        return ZeroKitPoolStats(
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
        let allIdle = activeCompositorIDs.isEmpty
        if allIdle && !_isAtlasVolatile {
            _isAtlasVolatile = true
            atlas.setIdlePurgeable(true)
        }
        let texPool = allIdle ? _sharedTexturePool : nil
        psoLock.unlock()
        texPool?.trim(toFraction: 0.5)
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
        let allIdle = activeCompositorIDs.isEmpty
        if allIdle && !_isAtlasVolatile {
            _isAtlasVolatile = true
            atlas.setIdlePurgeable(true)
        }
        let texPool = allIdle ? _sharedTexturePool : nil
        psoLock.unlock()
        texPool?.trim(toFraction: 0.5)
    }

    private var _backdropPipeline: MTLRenderPipelineState?
    private var _auroraPipeline: MTLRenderPipelineState?
    private var _appleBlurCopyPipeline: MTLRenderPipelineState?
    private var _appleBlurDownsamplePipeline: MTLRenderPipelineState?
    private var _blitPipeline: MTLRenderPipelineState?
    private var _scrollEdgePocketPipeline: MTLRenderPipelineState?
    private var _cutoutPipeline: MTLRenderPipelineState?
    private var _cardPipeline: MTLRenderPipelineState?
    private var _uiPipeline: MTLRenderPipelineState?
    private var _uiVibrantLighterPipeline: MTLRenderPipelineState?
    private var _uiVibrantDarkerPipeline: MTLRenderPipelineState?
    private var _glyphPipeline: MTLRenderPipelineState?
    private var _glyphDepthPipeline: MTLRenderPipelineState?
    private var _glyphVibrantLighterPipeline: MTLRenderPipelineState?
    private var _glyphVibrantDarkerPipeline: MTLRenderPipelineState?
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
        pixelFormat: MTLPixelFormat,
        depthFormat: MTLPixelFormat = .invalid
    ) -> MTLRenderPipelineState? {
        let fullKey = "\(key)-fmt\(pixelFormat.rawValue)-d\(depthFormat.rawValue)"
        psoLock.lock()
        if let existing = formatPipelines[fullKey] {
            psoLock.unlock()
            return existing
        }
        psoLock.unlock()
        var tmp: MTLRenderPipelineState? = nil
        guard let pso = lazyPipeline(
            &tmp,
            key: fullKey,
            vertex: vertex,
            fragment: fragment,
            blending: blending,
            eraseBlend: eraseBlend,
            vibrantBlend: vibrantBlend,
            pixelFormat: pixelFormat,
            depthFormat: depthFormat
        ) else {
            return nil
        }
        psoLock.lock()
        formatPipelines[fullKey] = pso
        psoLock.unlock()
        return pso
    }

    public var backdropPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_backdropPipeline, key: "backdrop", vertex: "fullscreenVertex", fragment: "livingBackdropFragment", blending: false)
    }
    public var auroraPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_auroraPipeline, key: "aurora", vertex: "fullscreenVertex", fragment: "auroraBackgroundFragment", blending: false)
    }
    public var appleBlurCopyPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_appleBlurCopyPipeline, key: "appleBlurCopy", vertex: "fullscreenVertex", fragment: "appleBlurCopyFragment", blending: false, pixelFormat: .rgba16Float)
    }
    public var appleBlurDownsamplePipeline: MTLRenderPipelineState? {
        lazyPipeline(&_appleBlurDownsamplePipeline, key: "appleBlurDownsample", vertex: "fullscreenVertex", fragment: "appleBlurDownsampleFragment", blending: false, pixelFormat: .rgba16Float)
    }
    public var blitPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_blitPipeline, key: "blit", vertex: "fullscreenVertex", fragment: "blitFragment", blending: false)
    }
    public var scrollEdgePocketPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_scrollEdgePocketPipeline, key: "scrollEdgePocket", vertex: "fullscreenVertex", fragment: "scrollEdgePocketFragment", blending: true)
    }
    public var cutoutPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_cutoutPipeline, key: "cutout", vertex: "fullscreenVertex", fragment: "liveCutoutFragment", blending: false, eraseBlend: true)
    }
    public var cardPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_cardPipeline, key: "card", vertex: cardVertexFunctionName, fragment: cardFragmentFunctionName, blending: true)
    }
    public var uiPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_uiPipeline, key: "ui", vertex: "uiSurfaceVertex", fragment: "uiSurfaceFragment", blending: true)
    }
    public var uiVibrantLighterPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_uiVibrantLighterPipeline, key: "uiVibrantLighter", vertex: "uiSurfaceVertex", fragment: "uiSurfaceFragment", blending: true, vibrantBlend: .plusLighter)
    }
    public var uiVibrantDarkerPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_uiVibrantDarkerPipeline, key: "uiVibrantDarker", vertex: "uiSurfaceVertex", fragment: "uiSurfaceFragment", blending: true, vibrantBlend: .plusDarker)
    }
    public var glyphPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_glyphPipeline, key: "glyph", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true)
    }
    public var glyphDepthPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_glyphDepthPipeline, key: "glyphDepth", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, depthFormat: .depth32Float)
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
        lazyPipeline(&_glyphVibrantLighterPipeline, key: "glyphVibrantLighter", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, vibrantBlend: .plusLighter)
    }
    public var glyphVibrantDarkerPipeline: MTLRenderPipelineState? {
        lazyPipeline(&_glyphVibrantDarkerPipeline, key: "glyphVibrantDarker", vertex: "glyphQuadVertex", fragment: "glyphQuadFragment", blending: true, vibrantBlend: .plusDarker)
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
        fbDesc.storageMode = .shared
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
        self.precompiledMetallibLoaded = usedPrecompiled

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

    private func lazyPipeline(
        _ slot: inout MTLRenderPipelineState?,
        key: String,
        vertex: String,
        fragment: String,
        blending: Bool,
        eraseBlend: Bool = false,
        vibrantBlend: GlyphVibrancy = .none,
        pixelFormat: MTLPixelFormat = .bgra8Unorm,
        depthFormat: MTLPixelFormat = .invalid
    ) -> MTLRenderPipelineState? {
        psoLock.lock()
        if let existing = slot {
            psoLock.unlock()
            return existing
        }
        guard let vf = library.makeFunction(name: vertex),
              let ff = library.makeFunction(name: fragment) else {
            psoLock.unlock()
            return nil
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vf
        desc.fragmentFunction = ff
        if depthFormat != .invalid {
            desc.depthAttachmentPixelFormat = depthFormat
        }
        guard let att = desc.colorAttachments[0] else {
            psoLock.unlock()
            return nil
        }
        att.pixelFormat = pixelFormat
        if eraseBlend {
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
        if let arch = loadedArchive {
            desc.binaryArchives = [arch]
            if let cached = try? device.makeRenderPipelineState(descriptor: desc, options: [.failOnBinaryArchiveMiss], reflection: nil) {
                pso = cached
            } else {
                missedArchive = true
                desc.binaryArchives = nil
                guard let compiled = try? device.makeRenderPipelineState(descriptor: desc) else {
                    psoLock.unlock()
                    return nil
                }
                pso = compiled
            }
        } else {
            missedArchive = true
            guard let compiled = try? device.makeRenderPipelineState(descriptor: desc) else {
                psoLock.unlock()
                return nil
            }
            pso = compiled
        }
        slot = pso
        if let copyDesc = desc.copy() as? MTLRenderPipelineDescriptor {
            copyDesc.binaryArchives = nil
            compiledDescriptors[key] = copyDesc
        }
        if missedArchive, let dstURL = archiveURL {
            if !archiveSaveScheduled {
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
        }
        psoLock.unlock()
        return pso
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

/// Multi-pass 120Hz Metal compositor with:
/// - 256px-bucketed `.private` offscreen targets (zero VRAM reallocs inside resize buckets)
/// - Lazy offscreen skip when no Liquid Glass / Sky Smoke is visible
/// - Triple-buffered dynamically-growing + post-burst hysteresis-shrinking ring buffers
/// - 6-level 13-tap Gaussian mip pyramid at 0.25× Retina for optical Liquid Glass blur & EdgeBleed
/// - Headless `encodeOffscreen` for deterministic 10ms agent snapshots & XCTest pixel verification
public final class Compositor {
    public let resources: CompositorSharedResources
    public var device: MTLDevice { resources.device }
    public var commandQueue: MTLCommandQueue { resources.commandQueue }
    public var atlas: GlyphAtlas { resources.atlas }

    public private(set) var targetAllocationCount: Int = 0
    public private(set) var idlePurgeCount: Int = 0
    public let timingRing = FrameTimingRing(capacity: 128)
    private let metricsLock = NSLock()
    private var _lastMetrics = PerfMetrics()
    public var lastMetrics: PerfMetrics {
        metricsLock.lock()
        defer { metricsLock.unlock() }
        return _lastMetrics
    }
    public var onGpuCompleted: ((Double) -> Void)?
    /// When `true`, offscreen scene targets use 16-bit half-float (`.rgba16Float`) so Extended Dynamic Range
    /// (HDR) highlights and Liquid Glass specular gleams > 1.0 pass cleanly to EDR-enabled Metal drawables.
    public var enableEDR: Bool = false
    /// Optional custom Metal pass hooks (`preGlass`, `postGlass`, `overlay`).
    public var renderHooks = CompositorRenderHooks()
    /// Internal/host hook fired on multi-pass frames right after Pass 0 + `preGlass` finish rendering
    /// into `sceneTexture`, allowing zero-copy GPU blits (e.g. `ZeroKitBackdropShare`) without
    /// clobbering user `renderHooks`.
    public var onSceneTextureReady: ((MTLCommandBuffer, MTLTexture, SIMD2<Int>) -> Void)?

    // Triple-buffered ring buffers with post-burst hysteresis shrink
    private let inflightSemaphore = DispatchSemaphore(value: 3)
    private var ringSlot: Int = 0
    private var uiBuffers: [MTLBuffer?] = [nil, nil, nil]
    private var cardBuffers: [MTLBuffer?] = [nil, nil, nil]
    private var glyphBuffers: [MTLBuffer?] = [nil, nil, nil]
    private var uiCaps: [Int] = [128, 128, 128]
    private var cardCaps: [Int] = [32, 32, 32]
    private var glyphCaps: [Int] = [512, 512, 512]
    private var uiLowStreak: [Int] = [0, 0, 0]
    private var cardLowStreak: [Int] = [0, 0, 0]
    private var glyphLowStreak: [Int] = [0, 0, 0]

    private let minUICap = 128
    private let minCardCap = 32
    private let minGlyphCap = 512
    private let shrinkHysteresisFrames = 16
    private var offscreenTargetsVolatile: Bool = false
    private var sceneTexPopulatedInLastFrame: Bool = false

    // 256px-bucketed offscreen targets: crisp sceneTex + 6-level rgba16Float 13-tap variable-blur mip pyramid
    private var bucketSizePx: (Int, Int) = (0, 0)
    private var activeOffscreenPx: (Int, Int) = (0, 0)
    private var sceneTex: MTLTexture?
    private var depthTex: MTLTexture?
    private var glassMipTex: MTLTexture?
    private var glassMipViews: [MTLTexture] = []
    private var cachedOffscreenDstTex: MTLTexture?
    private var activeStaging: StagingLayout?

    public var hasAllocatedOffscreenTargets: Bool { sceneTex != nil || glassMipTex != nil }
    public var offscreenTargetSizePx: (width: Int, height: Int) { (activeOffscreenPx.0, activeOffscreenPx.1) }
    public var offscreenTargetCapacityPx: (width: Int, height: Int) { (bucketSizePx.0, bucketSizePx.1) }
    public var blurMip0SizePx: (width: Int, height: Int)? { glassMipTex.map { ($0.width, $0.height) } }
    public var glassMipLevelCount: Int { glassMipViews.count }

    private let displayP3 = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    public var totalRingBufferBytes: Int {
        uiBuffers.reduce(0) { $0 + ($1?.length ?? 0) }
            + cardBuffers.reduce(0) { $0 + ($1?.length ?? 0) }
            + glyphBuffers.reduce(0) { $0 + ($1?.length ?? 0) }
    }

    public init(
        device: MTLDevice,
        symbolRasterizer: SymbolRasterizer? = nil,
        shaderOverride: ShaderLibraryOverride? = nil
    ) throws {
        let sharedRes = try CompositorSharedResources.shared(
            for: device,
            symbolRasterizer: symbolRasterizer,
            shaderOverride: shaderOverride
        )
        self.resources = sharedRes
        for i in 0..<3 {
            guard let ub = sharedRes.device.makeBuffer(length: uiCaps[i] * MemoryLayout<UIInstanceGPU>.stride, options: .storageModeShared),
                  let cb = sharedRes.device.makeBuffer(length: cardCaps[i] * MemoryLayout<CardInstanceGPU>.stride, options: .storageModeShared),
                  let gb = sharedRes.device.makeBuffer(length: glyphCaps[i] * MemoryLayout<GlyphInstanceGPU>.stride, options: .storageModeShared) else {
                throw CompositorError.failedToCreateOffscreenTarget
            }
            uiBuffers[i] = ub
            cardBuffers[i] = cb
            glyphBuffers[i] = gb
        }
        self.resources.registerCompositor(self)
    }

    /// Initializes a `Compositor` bound to an explicit `ZeroKitSharedPool` (`CompositorSharedResources`),
    /// sharing one `GlyphAtlas`, `MTLCommandQueue`, PSO cache, and `TexturePool` across windows/popovers.
    public init(resources: CompositorSharedResources, symbolRasterizer: SymbolRasterizer? = nil) {
        if let r = symbolRasterizer {
            resources.atlas.installSymbolRasterizerIfAbsent(r)
        }
        self.resources = resources
        for i in 0..<3 {
            uiBuffers[i] = resources.device.makeBuffer(length: uiCaps[i] * MemoryLayout<UIInstanceGPU>.stride, options: .storageModeShared)
            cardBuffers[i] = resources.device.makeBuffer(length: cardCaps[i] * MemoryLayout<CardInstanceGPU>.stride, options: .storageModeShared)
            glyphBuffers[i] = resources.device.makeBuffer(length: glyphCaps[i] * MemoryLayout<GlyphInstanceGPU>.stride, options: .storageModeShared)
        }
        self.resources.registerCompositor(self)
    }

    deinit {
        resources.unregisterCompositor(self)
    }

    public func releaseOffscreenTargets() {
        sceneTex = nil
        depthTex = nil
        glassMipTex = nil
        glassMipViews.removeAll(keepingCapacity: false)
        cachedOffscreenDstTex = nil
        bucketSizePx = (0, 0)
        activeOffscreenPx = (0, 0)
        offscreenTargetsVolatile = false
        sceneTexPopulatedInLastFrame = false
    }

    /// Captures a cheap GPU blit snapshot of the last Pass 0 `sceneTex` (backdrop + layers 0...2 without shell chrome)
    /// into a standalone `.private` `MTLTexture` (`usage: [.shaderRead]`).
    ///
    /// Designed for one-shot navigation transitions (e.g. freezing, dimming, and gently scaling down an outgoing page
    /// behind an expanding Card → Detail morph as a single quad with zero CPU readback and zero controller side effects).
    /// The copy is scheduled on this compositor's FIFO `commandQueue`, so the returned texture is immediately safe to
    /// sample in subsequent frames on this compositor (and any work on the same queue) without stalling the CPU.
    /// Returns `nil` if the last committed frame did not populate `sceneTex` (e.g. single-pass frame with no Liquid Glass) —
    /// use `snapshotSceneTexture(from:)` or `ZeroKitCanvasView.snapshotSceneTexture()` for guaranteed fallback capture.
    public func snapshotSceneTexture() -> MTLTexture? {
        guard sceneTexPopulatedInLastFrame,
              !offscreenTargetsVolatile,
              let src = sceneTex,
              activeOffscreenPx.0 > 0,
              activeOffscreenPx.1 > 0,
              activeOffscreenPx.0 <= src.width,
              activeOffscreenPx.1 <= src.height else {
            return nil
        }
        let w = activeOffscreenPx.0
        let h = activeOffscreenPx.1
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: src.pixelFormat,
            width: w,
            height: h,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .private
        guard let dst = device.makeTexture(descriptor: desc),
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let blit = cmdBuf.makeBlitCommandEncoder() else {
            return nil
        }
        blit.copy(
            from: src,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1),
            to: dst,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.endEncoding()
        cmdBuf.commit()
        cmdBuf.waitUntilScheduled()
        return dst
    }

    /// Renders a standalone one-shot Pass 0 snapshot (backdrop/aurora + layers `0...2` without `.glassChrome`/`.shellChrome`/`.overlay`)
    /// from `scene` into a fresh `.private` `MTLTexture` (`usage: [.renderTarget, .shaderRead]`).
    /// Works identically for both single-pass and multi-pass pages. The render is scheduled on this compositor's FIFO
    /// `commandQueue` (immediately safe to sample on the same compositor/queue without a CPU stall).
    /// Returns `nil` defensively if `scene.releaseGeometryStorage()` was already called or if `GlyphAtlas` was reset since `scene` was built.
    public func snapshotSceneTexture(from scene: RenderScene) -> MTLTexture? {
        _ = wakeFromIdleMemoryReclaim()
        guard scene.hasRetainedGeometry,
              scene.atlasGeneration == atlas.generation else {
            return nil
        }
        let pxW = max(1, Int((Float(scene.viewportPt.width) * scene.scale).rounded()))
        let pxH = max(1, Int((Float(scene.viewportPt.height) * scene.scale).rounded()))
        let fmt: MTLPixelFormat = enableEDR ? .rgba16Float : .bgra8Unorm
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: fmt,
            width: pxW,
            height: pxH,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let dst = device.makeTexture(descriptor: desc) else { return nil }

        let waitResult = inflightSemaphore.wait(timeout: .now() + .milliseconds(500))
        guard waitResult == .success else { return nil }
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            inflightSemaphore.signal()
            return nil
        }
        let slot = ringSlot
        guard let staging = uploadBuffers(scene: scene, slot: slot) else {
            inflightSemaphore.signal()
            return nil
        }
        ringSlot = (ringSlot + 1) % 3
        activeStaging = staging
        defer { activeStaging = nil }
        let res = SIMD2<Float>(Float(pxW), Float(pxH))
        let uvScale = SIMD2<Float>(1, 1)

        var didCustomBg = false
        if let bgHook = renderHooks.background {
            let bgDraws = bgHook(CompositorPassContext(
                phase: .background,
                commandBuffer: cmdBuf,
                sceneTexture: dst,
                targetTexture: dst,
                glassMipTexture: nil,
                viewportPx: SIMD2<Int>(pxW, pxH),
                uvScale: uvScale,
                scale: scene.scale,
                scene: scene,
                compositor: self
            ))
            if bgDraws > 0 { didCustomBg = true }
        }
        let pass0 = didCustomBg
            ? makeLoadRenderPass(texture: dst)
            : makeRenderPass(texture: dst, clear: scene.aurora.enabled ? nil : scene.clearColor)
        if let enc0 = cmdBuf.makeRenderCommandEncoder(descriptor: pass0) {
            enc0.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            if !didCustomBg {
                if scene.aurora.enabled {
                    _ = encodeAurora(enc: enc0, scene: scene, res: res, pixelFormat: fmt)
                } else if !scene.skipDefaultBackdrop {
                    _ = encodeBackdrop(enc: enc0, backdrop: scene.backdrop, res: res, pixelFormat: fmt)
                }
            }
            let pass0Layers = scene.compositePromotedCardIntoBlurPyramid ? [0, 1, 2, RenderLayer.promotedCard.rawValue] : [0, 1, 2]
            for layerIdx in pass0Layers {
                _ = encodeLayer(
                    enc: enc0,
                    layerIdx: layerIdx,
                    scene: scene,
                    staging: staging,
                    res: res,
                    uvScale: uvScale,
                    glassMipTex: resources.fallbackTexture,
                    sceneTex: resources.fallbackTexture,
                    pixelFormat: fmt
                )
            }
            enc0.endEncoding()
        }
        if let preGlass = renderHooks.preGlass {
            _ = preGlass(CompositorPassContext(
                phase: .preGlass,
                commandBuffer: cmdBuf,
                sceneTexture: dst,
                targetTexture: dst,
                glassMipTexture: nil,
                viewportPx: SIMD2<Int>(pxW, pxH),
                uvScale: uvScale,
                scale: scene.scale,
                scene: scene,
                compositor: self
            ))
        }
        let sem = inflightSemaphore
        let retainedRefs = collectRetainedRefs(scene)
        cmdBuf.addCompletedHandler { _ in
            _ = retainedRefs
            sem.signal()
        }
        cmdBuf.commit()
        cmdBuf.waitUntilScheduled()
        return dst
    }

    /// Reclaims idle GPU & allocator memory ~1.5s after display-link pause:
    /// marks transient offscreen blur targets and glyph atlas pages `.volatile` so macOS
    /// can reclaim VRAM under pressure without losing live state or forcing 17 MiB reallocations
    /// on brief reading pauses, and nudges `malloc_zone_pressure_relief`.
    public func enterIdleMemoryReclaim() {
        if !offscreenTargetsVolatile {
            _ = sceneTex?.setPurgeableState(.volatile)
            _ = glassMipTex?.setPurgeableState(.volatile)
            offscreenTargetsVolatile = true
        }
        resources.markCompositorIdle(self)
        idlePurgeCount += 1
        DispatchQueue.global(qos: .utility).async {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// Restores offscreen targets & atlas pages to `.nonVolatile` before encoding; automatically recovers if purged.
    @discardableResult
    public func wakeFromIdleMemoryReclaim() -> Bool {
        if offscreenTargetsVolatile {
            offscreenTargetsVolatile = false
            let sPrev = sceneTex?.setPurgeableState(.nonVolatile)
            let gPrev = glassMipTex?.setPurgeableState(.nonVolatile)
            if sPrev == .empty || gPrev == .empty {
                releaseOffscreenTargets()
            }
        }
        resources.markCompositorActive(self)
        return false
    }

    public func trimOversizedTargets(currentPxW: Int, currentPxH: Int) {
        let bW = bucketDimension(currentPxW)
        let bH = bucketDimension(currentPxH)
        if bucketSizePx.0 - bW > 512 || bucketSizePx.1 - bH > 512 {
            releaseOffscreenTargets()
        }
    }

    private func bucketDimension(_ px: Int) -> Int {
        max(256, ((max(1, px) + 255) / 256) * 256)
    }

    private func ensureOffscreenTargets(pxW: Int, pxH: Int, sceneFormat: MTLPixelFormat = .bgra8Unorm) {
        if offscreenTargetsVolatile {
            offscreenTargetsVolatile = false
            let sPrev = sceneTex?.setPurgeableState(.nonVolatile)
            let gPrev = glassMipTex?.setPurgeableState(.nonVolatile)
            if sPrev == .empty || gPrev == .empty {
                releaseOffscreenTargets()
            }
        }
        activeOffscreenPx = (pxW, pxH)
        let bW = bucketDimension(pxW)
        let bH = bucketDimension(pxH)
        if let existingScene = sceneTex, existingScene.pixelFormat == sceneFormat,
           let existingMip = glassMipTex,
           glassMipViews.count == existingMip.mipmapLevelCount,
           bucketSizePx.0 >= pxW && bucketSizePx.1 >= pxH &&
            bucketSizePx.0 - bW <= 512 && bucketSizePx.1 - bH <= 512 {
            return
        }
        let sDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: sceneFormat,
            width: max(4, bW),
            height: max(4, bH),
            mipmapped: false
        )
        sDesc.usage = [.renderTarget, .shaderRead]
        sDesc.storageMode = .private
        guard let newSceneTex = device.makeTexture(descriptor: sDesc) else {
            releaseOffscreenTargets()
            return
        }

        // 0.25× Retina mipmapped 16-bit half-float variable-blur pyramid (6 mip levels: Mip 5 sigma ≈ 70.2pt)
        let mip0W = max(16, bW / 4)
        let mip0H = max(16, bH / 4)
        let mDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: mip0W,
            height: mip0H,
            mipmapped: true
        )
        let maxLevels = Int(floor(log2(Double(max(mip0W, mip0H))))) + 1
        mDesc.mipmapLevelCount = min(6, max(1, maxLevels))
        mDesc.usage = [.renderTarget, .shaderRead]
        mDesc.storageMode = .private
        guard let mipTex = device.makeTexture(descriptor: mDesc) else {
            releaseOffscreenTargets()
            return
        }
        var newMipViews: [MTLTexture] = []
        newMipViews.reserveCapacity(mipTex.mipmapLevelCount)
        for lvl in 0..<mipTex.mipmapLevelCount {
            guard let view = mipTex.makeTextureView(
                pixelFormat: .rgba16Float,
                textureType: .type2D,
                levels: lvl..<(lvl + 1),
                slices: 0..<1
            ) else {
                releaseOffscreenTargets()
                return
            }
            newMipViews.append(view)
        }
        sceneTex = newSceneTex
        glassMipTex = mipTex
        glassMipViews = newMipViews
        bucketSizePx = (bW, bH)
        targetAllocationCount += 1
    }

    /// Encodes `scene` directly into a `CAMetalDrawable` (supports synchronous `presentsWithTransaction` resize lock).
    @discardableResult
    public func encode(
        scene: RenderScene,
        drawable: CAMetalDrawable,
        presentsWithTransaction: Bool = false,
        drawableWaitMs: Double = 0,
        expectedVsyncMs: Double = 8.333
    ) -> PerfMetrics {
        guard scene.hasRetainedGeometry, scene.atlasGeneration == atlas.generation else {
            var skipped = lastMetrics
            skipped.wasSubmitted = false
            return skipped
        }
        let waitResult = inflightSemaphore.wait(timeout: .now() + .milliseconds(20))
        if waitResult == .timedOut {
            var skipped = lastMetrics
            skipped.wasSubmitted = false
            return skipped
        }
        let t0 = CACurrentMediaTime()
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            inflightSemaphore.signal()
            var skipped = lastMetrics
            skipped.wasSubmitted = false
            return skipped
        }
        let slot = ringSlot

        let dstTex = drawable.texture
        sceneTexPopulatedInLastFrame = false
        let graph = encodeFrameGraph(scene: scene, dstTex: dstTex, cmdBuf: cmdBuf, slot: slot)
        guard graph.succeeded else {
            inflightSemaphore.signal()
            var skipped = lastMetrics
            skipped.wasSubmitted = false
            return skipped
        }
        ringSlot = (ringSlot + 1) % 3
        let drawCalls = graph.drawCalls

        #if !targetEnvironment(simulator)
        if !presentsWithTransaction {
            let ring = self.timingRing
            drawable.addPresentedHandler { presentedDrawable in
                ring.recordPresented(time: presentedDrawable.presentedTime, expectedVsyncMs: expectedVsyncMs)
            }
        }
        #else
        if !presentsWithTransaction {
            timingRing.recordPresented(time: CACurrentMediaTime(), expectedVsyncMs: expectedVsyncMs)
        }
        #endif

        let retainedRefs = collectRetainedRefs(scene)
        let sem = self.inflightSemaphore
        let timingSlot = timingRing.reserveSubmissionSlot()
        cmdBuf.addCompletedHandler { [weak self] cb in
            _ = retainedRefs
            sem.signal()
            guard let self else { return }
            if cb.status == .completed && cb.gpuEndTime > cb.gpuStartTime {
                let gpuMs = (cb.gpuEndTime - cb.gpuStartTime) * 1000.0
                self.metricsLock.lock()
                self._lastMetrics.gpuExecMs = gpuMs
                self._lastMetrics.gpuTimingValid = true
                self.metricsLock.unlock()
                self.timingRing.recordGpuExecution(slot: timingSlot, gpuMs: gpuMs)
                self.onGpuCompleted?(gpuMs)
            } else {
                self.metricsLock.lock()
                self._lastMetrics.gpuTimingValid = false
                self.metricsLock.unlock()
            }
        }

        if presentsWithTransaction {
            cmdBuf.commit()
            sceneTexPopulatedInLastFrame = graph.populatedSceneTex
            cmdBuf.waitUntilScheduled()
            drawable.present()
        } else {
            cmdBuf.present(drawable)
            cmdBuf.commit()
            sceneTexPopulatedInLastFrame = graph.populatedSceneTex
        }

        let cpuMs = (CACurrentMediaTime() - t0) * 1000.0
        metricsLock.lock()
        var m = _lastMetrics
        m.cpuEncodeMs = cpuMs
        m.drawableWaitMs = drawableWaitMs
        m.drawCalls = drawCalls
        m.uiInstances = scene.totalUIInstances
        m.cardCount = scene.totalCards
        m.glyphQuads = scene.totalGlyphQuads
        m.offscreenTargetAllocations = targetAllocationCount
        m.ringBufferBytes = totalRingBufferBytes
        m.cachedGlyphs = atlas.cachedGlyphCount
        m.atlasResets = atlas.resetCount
        m.wasSubmitted = true
        m.psoArchiveLoaded = resources.psoArchiveLoadedFromDisk
        m.idlePurgeCount = idlePurgeCount
        _lastMetrics = m
        metricsLock.unlock()
        timingRing.finishSubmission(slot: timingSlot, cpuMs: cpuMs, drawableWaitMs: drawableWaitMs)
        return m
    }

    /// Headless deterministic offscreen render returning a shared `MTLTexture` + exact GPU timing.
    public func encodeOffscreenTexture(
        scene: RenderScene,
        widthPx: Int,
        heightPx: Int
    ) -> (texture: MTLTexture, gpuExecMs: Double)? {
        guard scene.hasRetainedGeometry, scene.atlasGeneration == atlas.generation else { return nil }
        let pxW = max(4, widthPx)
        let pxH = max(4, heightPx)
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: pxW,
            height: pxH,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let dstTex = device.makeTexture(descriptor: desc) else { return nil }
        guard let cmdBuf = commandQueue.makeCommandBuffer() else { return nil }
        let waitResult = inflightSemaphore.wait(timeout: .now() + .milliseconds(500))
        guard waitResult == .success else { return nil }
        defer { inflightSemaphore.signal() }

        let slot = ringSlot
        sceneTexPopulatedInLastFrame = false
        let graph = encodeFrameGraph(scene: scene, dstTex: dstTex, cmdBuf: cmdBuf, slot: slot)
        guard graph.succeeded else { return nil }
        ringSlot = (ringSlot + 1) % 3
        cmdBuf.commit()
        sceneTexPopulatedInLastFrame = graph.populatedSceneTex
        cmdBuf.waitUntilCompleted()

        let validGPU = (cmdBuf.status == .completed && cmdBuf.gpuEndTime > cmdBuf.gpuStartTime)
        let gpuMs = validGPU ? (cmdBuf.gpuEndTime - cmdBuf.gpuStartTime) * 1000.0 : 0.0
        return (dstTex, gpuMs)
    }

    /// Headless deterministic offscreen render returning a 2x Retina Display P3 `CGImage` + exact GPU timing.
    public func encodeOffscreen(scene: RenderScene) throws -> (image: CGImage, metrics: PerfMetrics) {
        guard scene.hasRetainedGeometry, scene.atlasGeneration == atlas.generation else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        let pxW = max(4, Int((Float(scene.viewportPt.width) * scene.scale).rounded()))
        let pxH = max(4, Int((Float(scene.viewportPt.height) * scene.scale).rounded()))

        let dstTex: MTLTexture
        if let existing = cachedOffscreenDstTex, existing.width == pxW, existing.height == pxH {
            dstTex = existing
        } else {
            cachedOffscreenDstTex = nil
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: pxW,
                height: pxH,
                mipmapped: false
            )
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .shared
            guard let created = device.makeTexture(descriptor: desc) else {
                throw CompositorError.failedToCreateOffscreenTarget
            }
            cachedOffscreenDstTex = created
            dstTex = created
        }
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw CompositorError.failedToCreateOffscreenTarget
        }

        // Never advance ringSlot or overwrite shared ring buffers without holding an in-flight permit!
        let waitResult = inflightSemaphore.wait(timeout: .now() + .milliseconds(500))
        guard waitResult == .success else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        defer { inflightSemaphore.signal() }

        let slot = ringSlot
        let t0 = CACurrentMediaTime()
        sceneTexPopulatedInLastFrame = false
        let graph = encodeFrameGraph(scene: scene, dstTex: dstTex, cmdBuf: cmdBuf, slot: slot)
        guard graph.succeeded else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        ringSlot = (ringSlot + 1) % 3
        let drawCalls = graph.drawCalls
        cmdBuf.commit()
        sceneTexPopulatedInLastFrame = graph.populatedSceneTex
        // Measure CPU submission latency BEFORE blocking on GPU completion
        let cpuSubmitMs = (CACurrentMediaTime() - t0) * 1000.0
        cmdBuf.waitUntilCompleted()

        let validGPU = (cmdBuf.status == .completed && cmdBuf.gpuEndTime > cmdBuf.gpuStartTime)
        let gpuMs = validGPU ? (cmdBuf.gpuEndTime - cmdBuf.gpuStartTime) * 1000.0 : 0.0

        let bytesPerRow = pxW * 4
        var data = Data(count: pxH * bytesPerRow)
        data.withUnsafeMutableBytes { rawBuf in
            if let base = rawBuf.baseAddress {
                dstTex.getBytes(base, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, pxW, pxH), mipmapLevel: 0)
            }
        }
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bytesPerRow,
                space: displayP3,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }

        let metrics = PerfMetrics(
            cpuEncodeMs: cpuSubmitMs,
            gpuExecMs: gpuMs,
            gpuTimingValid: validGPU,
            drawCalls: drawCalls,
            uiInstances: scene.totalUIInstances,
            cardCount: scene.totalCards,
            glyphQuads: scene.totalGlyphQuads,
            offscreenTargetAllocations: targetAllocationCount,
            ringBufferBytes: totalRingBufferBytes,
            cachedGlyphs: atlas.cachedGlyphCount,
            atlasResets: atlas.resetCount,
            wasSubmitted: true
        )
        metricsLock.lock()
        _lastMetrics = metrics
        metricsLock.unlock()
        return (cgImage, metrics)
    }

    /// Renders `scene` into an offscreen `.rgba16Float` half-float target and reads back linear/extended
    /// `Float` RGBA channels (`4 * width * height`), enabling exact verification of HDR/EDR values `> 1.0`.
    public func encodeOffscreenHalfFloat(scene: RenderScene) throws -> (rgbaFloat: [Float], width: Int, height: Int, metrics: PerfMetrics) {
        guard scene.hasRetainedGeometry, scene.atlasGeneration == atlas.generation else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        let pxW = max(4, Int((scene.viewportPt.width * CGFloat(scene.scale)).rounded()))
        let pxH = max(4, Int((scene.viewportPt.height * CGFloat(scene.scale)).rounded()))

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: pxW,
            height: pxH,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let dstTex = device.makeTexture(descriptor: desc) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }

        let waitResult = inflightSemaphore.wait(timeout: .now() + .milliseconds(500))
        guard waitResult == .success else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        defer { inflightSemaphore.signal() }

        let t0 = CACurrentMediaTime()
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw CompositorError.failedToCreateCommandQueue
        }
        let slot = ringSlot

        sceneTexPopulatedInLastFrame = false
        let graph = encodeFrameGraph(scene: scene, dstTex: dstTex, cmdBuf: cmdBuf, slot: slot)
        guard graph.succeeded else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        ringSlot = (ringSlot + 1) % 3
        let drawCalls = graph.drawCalls
        cmdBuf.commit()
        sceneTexPopulatedInLastFrame = graph.populatedSceneTex
        let cpuSubmitMs = (CACurrentMediaTime() - t0) * 1000.0
        cmdBuf.waitUntilCompleted()

        let validGPU = (cmdBuf.status == .completed && cmdBuf.gpuEndTime > cmdBuf.gpuStartTime)
        let gpuMs = validGPU ? (cmdBuf.gpuEndTime - cmdBuf.gpuStartTime) * 1000.0 : 0

        let count = pxW * pxH * 4
        var out = [Float]()
        out.reserveCapacity(count)
        #if arch(arm64)
        var rawF16 = [Float16](repeating: 0, count: count)
        let bytesPerRow = pxW * 4 * MemoryLayout<Float16>.stride
        rawF16.withUnsafeMutableBytes { ptr in
            dstTex.getBytes(ptr.baseAddress!, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, pxW, pxH), mipmapLevel: 0)
        }
        for v in rawF16 {
            out.append(Float(v))
        }
        #else
        var rawU16 = [UInt16](repeating: 0, count: count)
        let bytesPerRow = pxW * 4 * MemoryLayout<UInt16>.stride
        rawU16.withUnsafeMutableBytes { ptr in
            dstTex.getBytes(ptr.baseAddress!, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, pxW, pxH), mipmapLevel: 0)
        }
        for bits in rawU16 {
            out.append(Self.decodeFloat16Bits(bits))
        }
        #endif

        let metrics = PerfMetrics(
            cpuEncodeMs: cpuSubmitMs,
            gpuExecMs: gpuMs,
            gpuTimingValid: validGPU,
            drawCalls: drawCalls,
            uiInstances: scene.totalUIInstances,
            cardCount: scene.totalCards,
            glyphQuads: scene.totalGlyphQuads,
            offscreenTargetAllocations: targetAllocationCount,
            ringBufferBytes: totalRingBufferBytes,
            cachedGlyphs: atlas.cachedGlyphCount,
            atlasResets: atlas.resetCount,
            wasSubmitted: true
        )
        return (out, pxW, pxH, metrics)
    }

    /// Pure-Swift IEEE-754 binary16 (`Float16`) to `Float` decoder used on architectures without `Float16`
    /// (such as macOS `x86_64` universal archive slices). Handles normals, subnormals, ±0, ±Inf, and NaN.
    public static func decodeFloat16Bits(_ bits: UInt16) -> Float {
        let sign: UInt32 = UInt32(bits & 0x8000) << 16
        let exp: UInt32 = UInt32((bits >> 10) & 0x1F)
        let mant: UInt32 = UInt32(bits & 0x03FF)
        if exp == 0 {
            if mant == 0 {
                return Float(bitPattern: sign)
            }
            // Subnormal half-float: (-1)^sign * mant * 2^-24
            let mag = ldexpf(Float(mant), -24)
            return sign != 0 ? -mag : mag
        }
        if exp == 0x1F {
            if mant == 0 {
                return Float(bitPattern: sign | 0x7F80_0000) // ±Inf
            }
            return Float(bitPattern: sign | 0x7FC0_0000 | (mant << 13)) // Quiet NaN preserving payload
        }
        let f32Exp: UInt32 = (exp + (127 - 15)) << 23
        let f32Mant: UInt32 = mant << 13
        return Float(bitPattern: sign | f32Exp | f32Mant)
    }

    /// Encodes all staged glyph batches for `layer` with custom per-slice `stage3D2` uniforms
    /// into `targetTexture`, optionally using a lazily-allocated `.depth32Float` depth buffer for 3D extrusion passes.
    /// Call from inside `CompositorRenderHooks` (`preGlass`, `postGlass`, or `overlay`).
    @discardableResult
    public func encodeGlyphSlicePasses(
        commandBuffer: MTLCommandBuffer,
        targetTexture: MTLTexture,
        layer: RenderLayer,
        viewportPx: SIMD2<Int>,
        uvScale: SIMD2<Float>,
        scene: RenderScene,
        slices: [(stage3D2: SIMD4<Float>, vibrancy: GlyphVibrancy?)],
        useDepthBuffer: Bool = false
    ) -> Int {
        guard !slices.isEmpty,
              let staging = activeStaging else {
            return 0
        }
        let layerIdx = layer.rawValue
        let batches = staging.glyphRanges[layerIdx]
        guard !batches.isEmpty else { return 0 }

        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = targetTexture
        passDesc.colorAttachments[0].loadAction = .load
        passDesc.colorAttachments[0].storeAction = .store
        if useDepthBuffer {
            if depthTex == nil || depthTex?.width != targetTexture.width || depthTex?.height != targetTexture.height {
                let dDesc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .depth32Float,
                    width: targetTexture.width,
                    height: targetTexture.height,
                    mipmapped: false
                )
                dDesc.usage = [.renderTarget]
                dDesc.storageMode = .private
                depthTex = device.makeTexture(descriptor: dDesc)
            }
            guard let dTex = depthTex else { return 0 }
            passDesc.depthAttachment.texture = dTex
            passDesc.depthAttachment.loadAction = .clear
            passDesc.depthAttachment.clearDepth = 1.0
            passDesc.depthAttachment.storeAction = .dontCare
        }

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else {
            return 0
        }
        enc.setViewport(MTLViewport(
            originX: 0,
            originY: 0,
            width: Double(viewportPx.x),
            height: Double(viewportPx.y),
            znear: 0,
            zfar: 1
        ))

        let s3d = scene.stage3D
        let layerUses3D = s3d.isActive(forLayer: layerIdx)
        let s3d0 = layerUses3D
            ? SIMD4<Float>(s3d.centerPt.x * scene.scale, s3d.centerPt.y * scene.scale, s3d.perspDistPt * scene.scale, s3d.scaleFactor)
            : .zero
        let s3d1 = layerUses3D
            ? SIMD4<Float>(s3d.pitchRad, s3d.yawRad, s3d.foldRad, s3d.amount)
            : .zero
        let baseFrameU = UIFrameUniformsGPU(
            resolution: SIMD2<Float>(Float(viewportPx.x), Float(viewportPx.y)),
            uvScale: uvScale,
            aux: SIMD4<Float>(scene.styleAuxParams.x, scene.isLightMode ? 1.0 : 0.0, scene.scale, scene.styleAuxParams.y),
            stage3D0: s3d0,
            stage3D1: s3d1
        )

        var draws = 0
        if useDepthBuffer {
            if let depthPSO = resources.glyphDepthPipeline(for: targetTexture.pixelFormat) {
                enc.setRenderPipelineState(depthPSO)
                if let depthState = resources.glyphDepthStencilWrite {
                    enc.setDepthStencilState(depthState)
                }
                for slice in slices {
                    var passU = baseFrameU
                    passU.stage3D2 = slice.stage3D2
                    enc.setVertexBytes(&passU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
                    for batch in batches where batch.count > 0 && batch.pageIndex < atlas.pages.count {
                        let byteOffset = batch.start * MemoryLayout<GlyphInstanceGPU>.stride
                        enc.setVertexBuffer(staging.glyphBuffer, offset: byteOffset, index: 0)
                        enc.setFragmentTexture(atlas.pages[batch.pageIndex], index: 0)
                        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: batch.count)
                        draws += 1
                    }
                }
            }
        } else {
            var activeVibrancy: GlyphVibrancy? = nil
            for slice in slices {
                var passU = baseFrameU
                passU.stage3D2 = slice.stage3D2
                enc.setVertexBytes(&passU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
                for batch in batches where batch.count > 0 && batch.pageIndex < atlas.pages.count {
                    let targetVib: GlyphVibrancy = slice.vibrancy ?? batch.vibrancy
                    if activeVibrancy != targetVib {
                        guard let glyphPSO = resources.glyphPipeline(for: targetTexture.pixelFormat, vibrancy: targetVib) else { continue }
                        enc.setRenderPipelineState(glyphPSO)
                        activeVibrancy = targetVib
                    }
                    let byteOffset = batch.start * MemoryLayout<GlyphInstanceGPU>.stride
                    enc.setVertexBuffer(staging.glyphBuffer, offset: byteOffset, index: 0)
                    enc.setFragmentTexture(atlas.pages[batch.pageIndex], index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: batch.count)
                    draws += 1
                }
            }
        }
        enc.endEncoding()
        return draws
    }

    // MARK: - Core Multi-Pass Frame Graph

    private func encodeFrameGraph(
        scene: RenderScene,
        dstTex: MTLTexture,
        cmdBuf: MTLCommandBuffer,
        slot: Int
    ) -> (drawCalls: Int, populatedSceneTex: Bool, succeeded: Bool) {
        let pxW = dstTex.width
        let pxH = dstTex.height
        let dstFmt = dstTex.pixelFormat
        let sceneFmt: MTLPixelFormat = (enableEDR || dstFmt == .rgba16Float) ? .rgba16Float : .bgra8Unorm
        let res = SIMD2<Float>(Float(pxW), Float(pxH))
        guard let staging = uploadBuffers(scene: scene, slot: slot) else {
            return (0, false, false)
        }
        activeStaging = staging
        defer { activeStaging = nil }
        var drawCalls = 0
        let hooks = renderHooks

        if !scene.needsOffscreenSceneTexture {
            // Fast single-pass path (zero offscreen VRAM allocations when no glass is present)
            // Deterministic hook order matching multi-pass:
            //   backdrop + layers 0...2 -> preGlass -> cutouts + layers 3...4 -> postGlass -> layer 5 (.overlay) -> overlay
            func singlePassCtx(_ phase: CompositorHookPhase) -> CompositorPassContext {
                CompositorPassContext(
                    phase: phase,
                    commandBuffer: cmdBuf,
                    sceneTexture: nil,
                    targetTexture: dstTex,
                    glassMipTexture: nil,
                    viewportPx: SIMD2<Int>(pxW, pxH),
                    uvScale: SIMD2<Float>(1, 1),
                    scale: scene.scale,
                    scene: scene,
                    compositor: self
                )
            }
            var didCustomBg = false
            if let bgHook = hooks.background {
                let bgDraws = bgHook(singlePassCtx(.background))
                if bgDraws > 0 {
                    drawCalls += bgDraws
                    didCustomBg = true
                }
            }
            let passDesc = didCustomBg
                ? makeLoadRenderPass(texture: dstTex)
                : makeRenderPass(texture: dstTex, clear: scene.aurora.enabled ? nil : scene.clearColor)
            guard var currentEnc = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) else {
                return (drawCalls, false, false)
            }
            var encActive = true
            currentEnc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            if !didCustomBg {
                if scene.aurora.enabled {
                    guard resources.auroraPipeline(for: dstFmt) != nil else {
                        currentEnc.endEncoding()
                        return (drawCalls, false, false)
                    }
                    drawCalls += encodeAurora(enc: currentEnc, scene: scene, res: res, pixelFormat: dstFmt)
                } else if !scene.skipDefaultBackdrop {
                    guard resources.backdropPipeline(for: dstFmt) != nil else {
                        currentEnc.endEncoding()
                        return (drawCalls, false, false)
                    }
                    drawCalls += encodeBackdrop(enc: currentEnc, backdrop: scene.backdrop, res: res, pixelFormat: dstFmt)
                }
            }
            for layerIdx in 0...2 {
                drawCalls += encodeLayer(
                    enc: currentEnc,
                    layerIdx: layerIdx,
                    scene: scene,
                    staging: staging,
                    res: res,
                    uvScale: SIMD2<Float>(1, 1),
                    glassMipTex: resources.fallbackTexture,
                    sceneTex: resources.fallbackTexture,
                    pixelFormat: dstFmt
                )
            }
            if let preGlass = hooks.preGlass {
                currentEnc.endEncoding()
                encActive = false
                drawCalls += preGlass(singlePassCtx(.preGlass))
                let passMid = makeLoadRenderPass(texture: dstTex)
                guard let reopened = cmdBuf.makeRenderCommandEncoder(descriptor: passMid) else {
                    return (drawCalls, false, false)
                }
                currentEnc = reopened
                encActive = true
                currentEnc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            }
            for cutout in scene.cutouts {
                drawCalls += encodeCutout(enc: currentEnc, cutout: cutout, res: res, pixelFormat: dstFmt)
            }
            for layerIdx in 3...4 {
                drawCalls += encodeLayer(
                    enc: currentEnc,
                    layerIdx: layerIdx,
                    scene: scene,
                    staging: staging,
                    res: res,
                    uvScale: SIMD2<Float>(1, 1),
                    glassMipTex: resources.fallbackTexture,
                    sceneTex: resources.fallbackTexture,
                    pixelFormat: dstFmt
                )
            }
            if let postGlass = hooks.postGlass {
                currentEnc.endEncoding()
                encActive = false
                drawCalls += postGlass(singlePassCtx(.postGlass))
                let passOverlay = makeLoadRenderPass(texture: dstTex)
                guard let reopened = cmdBuf.makeRenderCommandEncoder(descriptor: passOverlay) else {
                    return (drawCalls, false, false)
                }
                currentEnc = reopened
                encActive = true
                currentEnc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            }
            for layerIdx in 5..<RenderLayer.allCases.count {
                drawCalls += encodeLayer(
                    enc: currentEnc,
                    layerIdx: layerIdx,
                    scene: scene,
                    staging: staging,
                    res: res,
                    uvScale: SIMD2<Float>(1, 1),
                    glassMipTex: resources.fallbackTexture,
                    sceneTex: resources.fallbackTexture,
                    pixelFormat: dstFmt
                )
            }
            if encActive {
                currentEnc.endEncoding()
            }
            if let overlay = hooks.overlay {
                drawCalls += overlay(singlePassCtx(.overlay))
            }
            return (drawCalls, false, true)
        }

        // Multi-pass optical Liquid Glass path with 256px-bucketed offscreen targets
        ensureOffscreenTargets(pxW: pxW, pxH: pxH, sceneFormat: sceneFmt)
        guard let sTex = sceneTex,
              let gMip = glassMipTex,
              glassMipViews.count == gMip.mipmapLevelCount else {
            return (drawCalls, false, false)
        }

        let uvScale = SIMD2<Float>(Float(pxW) / Float(sTex.width), Float(pxH) / Float(sTex.height))

        // Pass 0: Optional custom background / Backdrop / Aurora + layers 0..2 (plus `.promotedCard` when unified 1-NSView shell refracts it!) into sceneTex
        var didCustomBg = false
        if let bgHook = hooks.background {
            let bgDraws = bgHook(CompositorPassContext(
                phase: .background,
                commandBuffer: cmdBuf,
                sceneTexture: sTex,
                targetTexture: dstTex,
                glassMipTexture: nil,
                viewportPx: SIMD2<Int>(pxW, pxH),
                uvScale: uvScale,
                scale: scene.scale,
                scene: scene,
                compositor: self
            ))
            if bgDraws > 0 {
                drawCalls += bgDraws
                didCustomBg = true
            }
        }
        let pass0 = didCustomBg
            ? makeLoadRenderPass(texture: sTex)
            : makeRenderPass(texture: sTex, clear: scene.aurora.enabled ? nil : scene.clearColor)
        guard let enc0 = cmdBuf.makeRenderCommandEncoder(descriptor: pass0) else {
            return (drawCalls, false, false)
        }
        enc0.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
        if !didCustomBg {
            if scene.aurora.enabled {
                drawCalls += encodeAurora(enc: enc0, scene: scene, res: res, pixelFormat: sceneFmt)
            } else if !scene.skipDefaultBackdrop {
                drawCalls += encodeBackdrop(enc: enc0, backdrop: scene.backdrop, res: res, pixelFormat: sceneFmt)
            }
        }
        let pass0Layers = scene.compositePromotedCardIntoBlurPyramid ? [0, 1, 2, RenderLayer.promotedCard.rawValue] : [0, 1, 2]
        for layerIdx in pass0Layers {
            drawCalls += encodeLayer(
                enc: enc0,
                layerIdx: layerIdx,
                scene: scene,
                staging: staging,
                res: res,
                uvScale: uvScale,
                glassMipTex: resources.fallbackTexture,
                sceneTex: resources.fallbackTexture,
                pixelFormat: sceneFmt
            )
        }
        enc0.endEncoding()

        // Optional preGlass custom Metal pass hook (renders into sceneTex BEFORE blur pyramid!)
        if let preGlass = hooks.preGlass {
            drawCalls += preGlass(CompositorPassContext(
                phase: .preGlass,
                commandBuffer: cmdBuf,
                sceneTexture: sTex,
                targetTexture: dstTex,
                glassMipTexture: nil,
                viewportPx: SIMD2<Int>(pxW, pxH),
                uvScale: uvScale,
                scale: scene.scale,
                scene: scene,
                compositor: self
            ))
        }

        if let onSceneReady = onSceneTextureReady {
            onSceneReady(cmdBuf, sTex, SIMD2<Int>(pxW, pxH))
        }

        // Pass 1: Apple QuartzCore variable_blur mip pyramid (skipped when offscreen sceneTex is only needed for strip capture)
        var activeGlassMip: MTLTexture
        if scene.needsBlurPyramid {
            let glassSrcTex = scene.externalGlassBackdropTexture ?? sTex
            let glassUVOrigin: SIMD2<Float>
            let glassUVScale: SIMD2<Float>
            let glassSrcMaxUV: SIMD2<Float>
            if let ext = scene.externalGlassBackdropTexture {
                let extW = max(1.0, Float(ext.width))
                let extH = max(1.0, Float(ext.height))
                glassUVOrigin = SIMD2<Float>(scene.externalGlassBackdropOffsetPx.x / extW, scene.externalGlassBackdropOffsetPx.y / extH)
                // `uiSurfaceVertex` multiplies `screenUV * uvScale`, so the active viewport sits in `[0..uvScale]` of `gMip`.
                // Scaling by `bucketSize / extSize` maps `in.uv = uvScale` cleanly to `uvOrigin + (pxW/extW, pxH/extH)`.
                glassUVScale = SIMD2<Float>(Float(sTex.width) / extW, Float(sTex.height) / extH)
                let validW = scene.externalGlassBackdropSizePx.x > 0 ? scene.externalGlassBackdropSizePx.x : extW
                let validH = scene.externalGlassBackdropSizePx.y > 0 ? scene.externalGlassBackdropSizePx.y : extH
                glassSrcMaxUV = SIMD2<Float>(min(1.0, validW / extW), min(1.0, validH / extH))
            } else {
                glassUVOrigin = .zero
                glassUVScale = SIMD2<Float>(1.0, 1.0)
                glassSrcMaxUV = uvScale
            }
            let pyramid = encodeAppleBlurPyramid(
                cmdBuf: cmdBuf,
                sceneTex: glassSrcTex,
                glassMipTex: gMip,
                mipViews: glassMipViews,
                uvOrigin: glassUVOrigin,
                uvScale: glassUVScale,
                srcMaxUV: glassSrcMaxUV,
                mipMaxUV: uvScale,
                opaqueBgRGB: scene.externalGlassBackdropOpaqueFallbackRGB
            )
            drawCalls += pyramid.draws
            activeGlassMip = pyramid.valid ? gMip : resources.fallbackTexture
        } else {
            activeGlassMip = resources.fallbackTexture
        }

        // Pass 1.5: Composite macOS 26/27 NSScrollPocket soft top blur directly into `sceneTex` and refresh
        // `glassMipTex` before Pass 2 whenever no cutout overlaps the pocket band (and no external backdrop
        // override is active). That way floating `.glassChrome` Liquid Glass pills refract the softly dissolved
        // pocket instead of raw un-darkened scrolled content punching straight back through the dark scrim.
        var appliedScrollPocketToSceneTex = false
        if let pocket = scene.scrollEdgePocket,
           pocket.intensity > 0.002,
           scene.needsBlurPyramid,
           scene.externalGlassBackdropTexture == nil {
            let s = scene.scale
            let minXPx = max(0, min(pxW, Int(floorf(pocket.leadingInsetPt * s))))
            let maxXPx = max(minXPx, min(pxW, Int(ceilf((Float(scene.viewportPt.width) - pocket.trailingInsetPt) * s))))
            let bandHPx = max(0, min(pxH, Int(ceilf(pocket.pocketExtentPt * s))))
            let hasOverlappingCutout = scene.cutouts.contains { $0.rectPx.y < Float(bandHPx) }
            if maxXPx > minXPx && bandHPx > 0 && !hasOverlappingCutout {
                let pocketPass = makeLoadRenderPass(texture: sTex)
                if let pEnc = cmdBuf.makeRenderCommandEncoder(descriptor: pocketPass) {
                    pEnc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
                    pEnc.setScissorRect(MTLScissorRect(x: minXPx, y: 0, width: maxXPx - minXPx, height: bandHPx))
                    var edgeU = ScrollEdgePocketUniformsGPU(
                        resolution: res,
                        uvScale: uvScale,
                        boundsX: SIMD2<Float>(Float(minXPx), Float(maxXPx)),
                        cutoffPt: pocket.barHeightPt * 0.72,
                        maskSigmaPt: pocket.maskSigmaPt,
                        backingScale: s,
                        intensity: pocket.intensity,
                        isLightMode: (pocket.isLightModeOverride ?? scene.isLightMode) ? 1.0 : 0.0,
                        edgeFeatherPx: pocket.horizontalFeatherPt * s,
                        tintColor: pocket.tintColor
                    )
                    if let pocketPSO = resources.scrollEdgePocketPipeline(for: sceneFmt) {
                        pEnc.setRenderPipelineState(pocketPSO)
                        pEnc.setFragmentTexture(activeGlassMip, index: 0)
                        // Never bind `sTex` as texture(1) while `sTex` is the active render target!
                        pEnc.setFragmentTexture(resources.fallbackTexture, index: 1)
                        pEnc.setFragmentBytes(&edgeU, length: MemoryLayout<ScrollEdgePocketUniformsGPU>.stride, index: 0)
                        pEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                        drawCalls += 1
                        appliedScrollPocketToSceneTex = true
                    }
                    pEnc.endEncoding()
                    if appliedScrollPocketToSceneTex {
                        let refreshed = encodeAppleBlurPyramid(
                            cmdBuf: cmdBuf,
                            sceneTex: sTex,
                            glassMipTex: gMip,
                            mipViews: glassMipViews,
                            uvOrigin: .zero,
                            uvScale: SIMD2<Float>(1.0, 1.0),
                            srcMaxUV: uvScale,
                            mipMaxUV: uvScale,
                            opaqueBgRGB: .zero
                        )
                        drawCalls += refreshed.draws
                        activeGlassMip = refreshed.valid ? gMip : resources.fallbackTexture
                    }
                }
            }
        }

        // Pass 2: Blit crisp sceneTex -> dstTex + cutouts + scrollEdgePocket (fallback) + optional postGlass + layers 3..5
        let pass2 = makeRenderPass(texture: dstTex, clear: nil)
        guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: pass2),
              let blitPSO = resources.blitPipeline(for: dstFmt) else {
            return (drawCalls, false, false)
        }
        do {
            enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            enc.setRenderPipelineState(blitPSO)
            var blitU = BlitUniformsGPU(uvScale: uvScale)
            enc.setFragmentBytes(&blitU, length: MemoryLayout<BlitUniformsGPU>.stride, index: 0)
            enc.setFragmentTexture(sTex, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            drawCalls += 1

            for cutout in scene.cutouts {
                drawCalls += encodeCutout(enc: enc, cutout: cutout, res: res, pixelFormat: dstFmt)
            }

            // Fallback when an external backdrop or overlapping cutout prevented Pass 1.5 baking into `sceneTex`.
            if !appliedScrollPocketToSceneTex, let pocket = scene.scrollEdgePocket, pocket.intensity > 0.002 {
                let s = scene.scale
                let minXPx = max(0, min(pxW, Int(floorf(pocket.leadingInsetPt * s))))
                let maxXPx = max(minXPx, min(pxW, Int(ceilf((Float(scene.viewportPt.width) - pocket.trailingInsetPt) * s))))
                let bandHPx = max(0, min(pxH, Int(ceilf(pocket.pocketExtentPt * s))))
                if maxXPx > minXPx && bandHPx > 0,
                   let pocketPSO = resources.scrollEdgePocketPipeline(for: dstFmt) {
                    enc.setScissorRect(MTLScissorRect(x: minXPx, y: 0, width: maxXPx - minXPx, height: bandHPx))
                    var edgeU = ScrollEdgePocketUniformsGPU(
                        resolution: res,
                        uvScale: uvScale,
                        boundsX: SIMD2<Float>(Float(minXPx), Float(maxXPx)),
                        cutoffPt: pocket.barHeightPt * 0.72,
                        maskSigmaPt: pocket.maskSigmaPt,
                        backingScale: s,
                        intensity: pocket.intensity,
                        isLightMode: (pocket.isLightModeOverride ?? scene.isLightMode) ? 1.0 : 0.0,
                        edgeFeatherPx: pocket.horizontalFeatherPt * s,
                        tintColor: pocket.tintColor
                    )
                    enc.setRenderPipelineState(pocketPSO)
                    enc.setFragmentTexture(activeGlassMip, index: 0)
                    enc.setFragmentTexture(sTex, index: 1)
                    enc.setFragmentBytes(&edgeU, length: MemoryLayout<ScrollEdgePocketUniformsGPU>.stride, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    enc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: pxW, height: pxH))
                    drawCalls += 1
                }
            }

            // Layers 3..4 (.glassChrome & .promotedCard; skip .promotedCard if already composited into Pass 0 blur pyramid)
            let prePostGlassLayers = scene.compositePromotedCardIntoBlurPyramid ? [RenderLayer.glassChrome.rawValue] : [3, 4]
            for layerIdx in prePostGlassLayers {
                drawCalls += encodeLayer(
                    enc: enc,
                    layerIdx: layerIdx,
                    scene: scene,
                    staging: staging,
                    res: res,
                    uvScale: uvScale,
                    glassMipTex: activeGlassMip,
                    sceneTex: sTex,
                    pixelFormat: dstFmt
                )
            }

            if let postGlass = hooks.postGlass {
                enc.endEncoding()
                drawCalls += postGlass(CompositorPassContext(
                    phase: .postGlass,
                    commandBuffer: cmdBuf,
                    sceneTexture: sTex,
                    targetTexture: dstTex,
                    glassMipTexture: activeGlassMip,
                    viewportPx: SIMD2<Int>(pxW, pxH),
                    uvScale: uvScale,
                    scale: scene.scale,
                    scene: scene,
                    compositor: self
                ))
                let pass2b = makeLoadRenderPass(texture: dstTex)
                guard let encB = cmdBuf.makeRenderCommandEncoder(descriptor: pass2b) else {
                    return (drawCalls, false, false)
                }
                encB.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
                for layerIdx in 5..<RenderLayer.allCases.count {
                    drawCalls += encodeLayer(
                        enc: encB,
                        layerIdx: layerIdx,
                        scene: scene,
                        staging: staging,
                        res: res,
                        uvScale: uvScale,
                        glassMipTex: activeGlassMip,
                        sceneTex: sTex,
                        pixelFormat: dstFmt
                    )
                }
                encB.endEncoding()
            } else {
                for layerIdx in 5..<RenderLayer.allCases.count {
                    drawCalls += encodeLayer(
                        enc: enc,
                        layerIdx: layerIdx,
                        scene: scene,
                        staging: staging,
                        res: res,
                        uvScale: uvScale,
                        glassMipTex: activeGlassMip,
                        sceneTex: sTex,
                        pixelFormat: dstFmt
                    )
                }
                enc.endEncoding()
            }
        }

        if let overlay = hooks.overlay {
            drawCalls += overlay(CompositorPassContext(
                phase: .overlay,
                commandBuffer: cmdBuf,
                sceneTexture: sTex,
                targetTexture: dstTex,
                glassMipTexture: activeGlassMip,
                viewportPx: SIMD2<Int>(pxW, pxH),
                uvScale: uvScale,
                scale: scene.scale,
                scene: scene,
                compositor: self
            ))
        }

        return (drawCalls, true, true)
    }

    private func encodeBackdrop(enc: MTLRenderCommandEncoder, backdrop: BackdropUniformsGPU, res: SIMD2<Float>, pixelFormat: MTLPixelFormat = .bgra8Unorm) -> Int {
        guard let pso = resources.backdropPipeline(for: pixelFormat) else { return 0 }
        var u = backdrop
        u.resolution = res
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: MemoryLayout<BackdropUniformsGPU>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return 1
    }

    private func encodeAurora(enc: MTLRenderCommandEncoder, scene: RenderScene, res: SIMD2<Float>, pixelFormat: MTLPixelFormat = .bgra8Unorm) -> Int {
        guard let pso = resources.auroraPipeline(for: pixelFormat) else { return 0 }
        let base = scene.aurora.baseColorOverride
            ?? (scene.isLightMode ? SIMD4<Float>(0.973, 0.969, 0.961, 1.0) : SIMD4<Float>(0.039, 0.039, 0.043, 1.0))
        var u = AuroraUniformsGPU(
            resolution: res,
            baseColor: base,
            tintColor: scene.aurora.tintColor,
            secondaryTintColor: scene.aurora.secondaryTintColor,
            leadingInsetPx: Float(scene.aurora.leadingInsetPt) * scene.scale,
            backingScale: scene.scale,
            isLightMode: scene.isLightMode ? 1.0 : 0.0,
            intensity: scene.aurora.intensity
        )
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: MemoryLayout<AuroraUniformsGPU>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return 1
    }

    private func encodeCutout(enc: MTLRenderCommandEncoder, cutout: BehindWindowCutout, res: SIMD2<Float>, pixelFormat: MTLPixelFormat = .bgra8Unorm) -> Int {
        guard let pso = resources.cutoutPipeline(for: pixelFormat) else { return 0 }
        var u = CutoutUniformsGPU(
            rect: cutout.rectPx,
            resolution: res,
            radiusPx: cutout.radiusPx,
            opacity: cutout.opacity,
            bottomFadePx: cutout.bottomFadePx,
            bottomCutoffPx: cutout.bottomCutoffPx
        )
        enc.setRenderPipelineState(pso)
        enc.setFragmentBytes(&u, length: MemoryLayout<CutoutUniformsGPU>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return 1
    }

    private func encodeAppleBlurPyramid(
        cmdBuf: MTLCommandBuffer,
        sceneTex: MTLTexture,
        glassMipTex: MTLTexture,
        mipViews: [MTLTexture],
        uvOrigin: SIMD2<Float> = .zero,
        uvScale: SIMD2<Float>,
        srcMaxUV: SIMD2<Float>,
        mipMaxUV: SIMD2<Float>,
        opaqueBgRGB: SIMD4<Float> = .zero
    ) -> (draws: Int, valid: Bool) {
        var draws = 0
        let mipCount = glassMipTex.mipmapLevelCount
        guard mipCount >= 1, mipViews.count == mipCount,
              let copyPSO = resources.appleBlurCopyPipeline,
              let downPSO = resources.appleBlurDownsamplePipeline else { return (0, false) }

        // Mip 0: 4x4 box-averaged 0.25x capture from full-res sceneTex (clamping source border!)
        // Always fill 100% of every mip level (no scissor with `.dontCare`) and abort on any encoder
        // creation failure so uninitialized rgba16Float texels are never sampled downstream.
        do {
            let desc = MTLRenderPassDescriptor()
            desc.colorAttachments[0].texture = mipViews[0]
            desc.colorAttachments[0].loadAction = .dontCare
            desc.colorAttachments[0].storeAction = .store
            guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: desc) else {
                return (draws, false)
            }
            enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(glassMipTex.width), height: Double(glassMipTex.height), znear: 0, zfar: 1))
            enc.setRenderPipelineState(copyPSO)
            var u = BlurUniformsGPU(
                texelSize: SIMD2<Float>(1.0 / Float(sceneTex.width), 1.0 / Float(sceneTex.height)),
                maxUV: srcMaxUV,
                offset: 1.0,
                uvOrigin: uvOrigin,
                uvScale: uvScale,
                opaqueBgRGB: opaqueBgRGB
            )
            enc.setFragmentBytes(&u, length: MemoryLayout<BlurUniformsGPU>.stride, index: 0)
            enc.setFragmentTexture(sceneTex, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            draws += 1
        }

        // Mips 1..<mipCount: 13-tap Gaussian mipmap downsample pyramid (clamping internal bucket `mipMaxUV`!)
        for dstMip in 1..<mipCount {
            let srcW = max(1, glassMipTex.width >> (dstMip - 1))
            let srcH = max(1, glassMipTex.height >> (dstMip - 1))
            let dstW = max(1, glassMipTex.width >> dstMip)
            let dstH = max(1, glassMipTex.height >> dstMip)
            let desc = MTLRenderPassDescriptor()
            desc.colorAttachments[0].texture = mipViews[dstMip]
            desc.colorAttachments[0].loadAction = .dontCare
            desc.colorAttachments[0].storeAction = .store
            guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: desc) else {
                return (draws, false)
            }
            enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(dstW), height: Double(dstH), znear: 0, zfar: 1))
            enc.setRenderPipelineState(downPSO)
            var u = BlurUniformsGPU(
                texelSize: SIMD2<Float>(1.0 / Float(srcW), 1.0 / Float(srcH)),
                maxUV: mipMaxUV,
                offset: 1.0
            )
            enc.setFragmentBytes(&u, length: MemoryLayout<BlurUniformsGPU>.stride, index: 0)
            enc.setFragmentTexture(mipViews[dstMip - 1], index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            draws += 1
        }

        return (draws, true)
    }

    private func encodeLayer(
        enc: MTLRenderCommandEncoder,
        layerIdx: Int,
        scene: RenderScene,
        staging: StagingLayout,
        res: SIMD2<Float>,
        uvScale: SIMD2<Float>,
        glassMipTex: MTLTexture,
        sceneTex: MTLTexture,
        pixelFormat: MTLPixelFormat = .bgra8Unorm
    ) -> Int {
        guard layerIdx >= 0,
              layerIdx < staging.uiRanges.count,
              layerIdx < staging.cardStarts.count,
              layerIdx < staging.glyphRanges.count,
              layerIdx < scene.layerCards.count else { return 0 }
        var draws = 0

        let s3d = scene.stage3D
        let layerUses3D = s3d.isActive(forLayer: layerIdx)
        let s3d0 = layerUses3D
            ? SIMD4<Float>(s3d.centerPt.x * scene.scale, s3d.centerPt.y * scene.scale, s3d.perspDistPt * scene.scale, s3d.scaleFactor)
            : .zero
        let s3d1 = layerUses3D
            ? SIMD4<Float>(s3d.pitchRad, s3d.yawRad, s3d.foldRad, s3d.amount)
            : .zero
        var layerFrameU = UIFrameUniformsGPU(
            resolution: res,
            uvScale: uvScale,
            aux: SIMD4<Float>(scene.styleAuxParams.x, scene.isLightMode ? 1.0 : 0.0, scene.scale, scene.styleAuxParams.y),
            stage3D0: s3d0,
            stage3D1: s3d1
        )

        // 1. UI Surfaces helper (batched into contiguous vibrancy & liquidField runs — 1 draw call in the common case)
        let uiRange = staging.uiRanges[layerIdx]
        let vibs = layerIdx < scene.layerUIVibrancy.count ? scene.layerUIVibrancy[layerIdx] : []
        let uiItems = layerIdx < scene.layerUI.count ? scene.layerUI[layerIdx] : []
        let hasMultiLiquidFields = scene.liquidFields.count > 1 && uiItems.count == uiRange.count
        let hasVibrancyRuns = vibs.count == uiRange.count && vibs.contains(where: { $0 != .none })

        func encodeUIRange(_ subRange: Range<Int>) {
            guard !subRange.isEmpty else { return }
            enc.setVertexBytes(&layerFrameU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
            enc.setFragmentTexture(glassMipTex, index: 0)
            enc.setFragmentTexture(sceneTex, index: 1)

            if hasVibrancyRuns || hasMultiLiquidFields {
                var activeFieldIdx = -1
                var activeVib: GlyphVibrancy? = nil
                var i = subRange.lowerBound
                while i < subRange.upperBound {
                    let v: GlyphVibrancy = hasVibrancyRuns ? vibs[i] : .none
                    let fIdx: Int = {
                        guard hasMultiLiquidFields else { return 0 }
                        let inst = uiItems[i]
                        if inst.params0.z > 9.5 && inst.params0.z < 10.5 {
                            let idx = Int(inst.params2.y + 0.5)
                            return (idx >= 0 && idx < scene.liquidFields.count) ? idx : 0
                        }
                        return activeFieldIdx >= 0 ? activeFieldIdx : 0
                    }()
                    var j = i + 1
                    while j < subRange.upperBound {
                        let nextV: GlyphVibrancy = hasVibrancyRuns ? vibs[j] : .none
                        if nextV != v { break }
                        if hasMultiLiquidFields {
                            let nextInst = uiItems[j]
                            if nextInst.params0.z > 9.5 && nextInst.params0.z < 10.5 {
                                let nextF = Int(nextInst.params2.y + 0.5)
                                let clampedNext = (nextF >= 0 && nextF < scene.liquidFields.count) ? nextF : 0
                                if clampedNext != fIdx { break }
                            }
                        }
                        j += 1
                    }
                    if activeVib != v {
                        guard let uiPSO = resources.uiPipeline(for: pixelFormat, vibrancy: v) else {
                            i = j
                            continue
                        }
                        enc.setRenderPipelineState(uiPSO)
                        activeVib = v
                    }
                    if activeFieldIdx != fIdx {
                        var lf = (fIdx >= 0 && fIdx < scene.liquidFields.count) ? scene.liquidFields[fIdx] : scene.liquidField
                        enc.setFragmentBytes(&lf, length: MemoryLayout<LiquidFieldUniformsGPU>.stride, index: 0)
                        activeFieldIdx = fIdx
                    }
                    let byteOffset = (uiRange.start + i) * MemoryLayout<UIInstanceGPU>.stride
                    enc.setVertexBuffer(staging.uiBuffer, offset: byteOffset, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: j - i)
                    draws += 1
                    i = j
                }
            } else {
                guard let uiPSO = resources.uiPipeline(for: pixelFormat, vibrancy: .none) else { return }
                var lf = scene.liquidFields.first ?? scene.liquidField
                enc.setFragmentBytes(&lf, length: MemoryLayout<LiquidFieldUniformsGPU>.stride, index: 0)
                enc.setRenderPipelineState(uiPSO)
                let byteOffset = (uiRange.start + subRange.lowerBound) * MemoryLayout<UIInstanceGPU>.stride
                enc.setVertexBuffer(staging.uiBuffer, offset: byteOffset, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: subRange.count)
                draws += 1
            }
        }

        // 2. 3D Media Cards helper (batched when consecutive cards share textures)
        let cards = scene.layerCards[layerIdx]
        let cardBaseIdx = staging.cardStarts[layerIdx]
        func encodeCardRange(_ subRange: Range<Int>) {
            guard !subRange.isEmpty, let cardPSO = resources.cardPipeline(for: pixelFormat) else { return }
            enc.setRenderPipelineState(cardPSO)
            enc.setVertexBytes(&layerFrameU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
            var i = subRange.lowerBound
            while i < subRange.upperBound {
                let first = cards[i]
                var j = i + 1
                while j < subRange.upperBound &&
                        cards[j].rgbaTexture === first.rgbaTexture &&
                        cards[j].videoYTexture === first.videoYTexture &&
                        cards[j].videoCbCrTexture === first.videoCbCrTexture {
                    j += 1
                }
                let byteOffset = (cardBaseIdx + i) * MemoryLayout<CardInstanceGPU>.stride
                enc.setVertexBuffer(staging.cardBuffer, offset: byteOffset, index: 0)
                enc.setFragmentTexture(first.rgbaTexture ?? resources.fallbackTexture, index: 0)
                enc.setFragmentTexture(first.videoYTexture ?? resources.fallbackTexture, index: 1)
                enc.setFragmentTexture(first.videoCbCrTexture ?? resources.fallbackTexture, index: 2)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: j - i)
                draws += 1
                i = j
            }
        }

        // 3. Retina Glyphs & SF Symbols helper (1 instanced draw call per active atlas page + vibrancy blend mode)
        //    When `suppressDefaultGlyphPass` is true on a 3D layer, the host owns glyph rendering via `renderHooks`.
        let pageBatches = staging.glyphRanges[layerIdx]
        let allowDefaultGlyphs = !(layerUses3D && s3d.suppressDefaultGlyphPass)
        let extrudePx = (layerUses3D && s3d.glyphExtrudeDepthPt > 0.05) ? (s3d.glyphExtrudeDepthPt * scene.scale) : 0.0
        func encodeGlyphBatches(_ batches: [GlyphBatchRange]) {
            guard allowDefaultGlyphs && !batches.isEmpty else { return }

            func drawGlyphPass(stage3D2: SIMD4<Float>, overrideVibrancy: GlyphVibrancy? = nil) {
                var passU = layerFrameU
                passU.stage3D2 = stage3D2
                var activeVibrancy: GlyphVibrancy? = nil
                enc.setVertexBytes(&passU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
                for batch in batches where batch.count > 0 && batch.pageIndex < atlas.pages.count {
                    let targetVib: GlyphVibrancy = overrideVibrancy ?? batch.vibrancy
                    if activeVibrancy != targetVib {
                        guard let glyphPSO = resources.glyphPipeline(for: pixelFormat, vibrancy: targetVib) else { continue }
                        enc.setRenderPipelineState(glyphPSO)
                        activeVibrancy = targetVib
                    }
                    let byteOffset = batch.start * MemoryLayout<GlyphInstanceGPU>.stride
                    enc.setVertexBuffer(staging.glyphBuffer, offset: byteOffset, index: 0)
                    enc.setFragmentTexture(atlas.pages[batch.pageIndex], index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: batch.count)
                    draws += 1
                }
            }

            if extrudePx > 0.1 {
                let t3D = s3d.amount
                // Standard 3D letterpress extrusion (cast shadow + 12 side-wall slices + top face)
                drawGlyphPass(stage3D2: SIMD4<Float>(0.0, -1.0, 1.8 * scene.scale * t3D, 2.6 * scene.scale * t3D), overrideVibrancy: GlyphVibrancy.none)
                let sliceCount = 12
                for sIdx in 0..<sliceCount {
                    let h = Float(sIdx + 1) / Float(sliceCount + 1)
                    drawGlyphPass(stage3D2: SIMD4<Float>(h * extrudePx, h, 0.0, 0.0), overrideVibrancy: GlyphVibrancy.none)
                }
                drawGlyphPass(stage3D2: SIMD4<Float>(extrudePx, 0.0, 0.0, 0.0), overrideVibrancy: nil)
            } else {
                drawGlyphPass(stage3D2: .zero, overrideVibrancy: nil)
            }
        }

        let orderedGroups = layerIdx < scene.layerOrderedGroups.count ? scene.layerOrderedGroups[layerIdx] : []
        if orderedGroups.isEmpty {
            // Fast batched path: 0 overhead on standard layers.
            if uiRange.count > 0 { encodeUIRange(0..<uiRange.count) }
            if !cards.isEmpty { encodeCardRange(0..<cards.count) }
            encodeGlyphBatches(pageBatches)
        } else {
            // Atomic ordered-group path: each slice draws UI → Cards → Glyphs strictly in order.
            var sliceBatches: [GlyphBatchRange] = []
            sliceBatches.reserveCapacity(pageBatches.count)
            for slice in orderedGroups {
                let uLo = max(0, min(uiRange.count, slice.uiRange.lowerBound))
                let uHi = max(uLo, min(uiRange.count, slice.uiRange.upperBound))
                if uHi > uLo { encodeUIRange(uLo..<uHi) }

                let cLo = max(0, min(cards.count, slice.cardRange.lowerBound))
                let cHi = max(cLo, min(cards.count, slice.cardRange.upperBound))
                if cHi > cLo { encodeCardRange(cLo..<cHi) }

                if allowDefaultGlyphs && !pageBatches.isEmpty {
                    sliceBatches.removeAll(keepingCapacity: true)
                    for batch in pageBatches {
                        let ranges: [Range<Int>]
                        switch batch.vibrancy {
                        case .none: ranges = slice.glyphRanges
                        case .plusLighter: ranges = slice.vibrantLighterRanges
                        case .plusDarker: ranges = slice.vibrantDarkerRanges
                        }
                        guard batch.pageIndex < ranges.count else { continue }
                        let rawR = ranges[batch.pageIndex]
                        let gLo = max(0, min(batch.count, rawR.lowerBound))
                        let gHi = max(gLo, min(batch.count, rawR.upperBound))
                        if gHi > gLo {
                            sliceBatches.append(GlyphBatchRange(
                                pageIndex: batch.pageIndex,
                                start: batch.start + gLo,
                                count: gHi - gLo,
                                vibrancy: batch.vibrancy
                            ))
                        }
                    }
                    if !sliceBatches.isEmpty {
                        encodeGlyphBatches(sliceBatches)
                    }
                }
            }
        }

        return draws
    }

    private func makeRenderPass(texture: MTLTexture, clear: SIMD4<Float>?) -> MTLRenderPassDescriptor {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = texture
        if let c = clear {
            d.colorAttachments[0].loadAction = .clear
            d.colorAttachments[0].clearColor = MTLClearColor(red: Double(c.x), green: Double(c.y), blue: Double(c.z), alpha: Double(c.w))
        } else {
            d.colorAttachments[0].loadAction = .dontCare
        }
        d.colorAttachments[0].storeAction = .store
        return d
    }

    private func makeLoadRenderPass(texture: MTLTexture) -> MTLRenderPassDescriptor {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = texture
        d.colorAttachments[0].loadAction = .load
        d.colorAttachments[0].storeAction = .store
        return d
    }

    // MARK: - Dynamically-Growing + Post-Burst Shrinking Ring Buffer Upload

    private struct StagingRange {
        let start: Int
        let count: Int
    }
    private struct GlyphBatchRange {
        let pageIndex: Int
        let start: Int
        let count: Int
        let vibrancy: GlyphVibrancy
    }
    private struct StagingLayout {
        let uiBuffer: MTLBuffer
        let cardBuffer: MTLBuffer
        let glyphBuffer: MTLBuffer
        let uiRanges: [StagingRange]
        let cardStarts: [Int]
        let glyphRanges: [[GlyphBatchRange]]
    }

    private func uploadBuffers(scene: RenderScene, slot: Int) -> StagingLayout? {
        let totalUI = scene.totalUIInstances
        let totalCards = scene.totalCards
        let totalGlyphInstances = scene.totalGlyphQuads

        // Dynamic grow + post-burst hysteresis shrink (nil-safe under memory pressure)
        if uiBuffers[slot] == nil || totalUI > uiCaps[slot] {
            var newCap = max(minUICap, uiCaps[slot])
            while newCap < totalUI { newCap *= 2 }
            guard let buf = device.makeBuffer(length: newCap * MemoryLayout<UIInstanceGPU>.stride, options: .storageModeShared) else {
                return nil
            }
            uiCaps[slot] = newCap
            uiBuffers[slot] = buf
            uiLowStreak[slot] = 0
        } else if uiCaps[slot] > minUICap && totalUI < uiCaps[slot] / 4 {
            uiLowStreak[slot] += 1
            if uiLowStreak[slot] >= shrinkHysteresisFrames {
                let newCap = max(minUICap, uiCaps[slot] / 2)
                if let buf = device.makeBuffer(length: newCap * MemoryLayout<UIInstanceGPU>.stride, options: .storageModeShared) {
                    uiCaps[slot] = newCap
                    uiBuffers[slot] = buf
                }
                uiLowStreak[slot] = 0
            }
        } else {
            uiLowStreak[slot] = 0
        }

        if cardBuffers[slot] == nil || totalCards > cardCaps[slot] {
            var newCap = max(minCardCap, cardCaps[slot])
            while newCap < totalCards { newCap *= 2 }
            guard let buf = device.makeBuffer(length: newCap * MemoryLayout<CardInstanceGPU>.stride, options: .storageModeShared) else {
                return nil
            }
            cardCaps[slot] = newCap
            cardBuffers[slot] = buf
            cardLowStreak[slot] = 0
        } else if cardCaps[slot] > minCardCap && totalCards < cardCaps[slot] / 4 {
            cardLowStreak[slot] += 1
            if cardLowStreak[slot] >= shrinkHysteresisFrames {
                let newCap = max(minCardCap, cardCaps[slot] / 2)
                if let buf = device.makeBuffer(length: newCap * MemoryLayout<CardInstanceGPU>.stride, options: .storageModeShared) {
                    cardCaps[slot] = newCap
                    cardBuffers[slot] = buf
                }
                cardLowStreak[slot] = 0
            }
        } else {
            cardLowStreak[slot] = 0
        }

        if glyphBuffers[slot] == nil || totalGlyphInstances > glyphCaps[slot] {
            var newCap = max(minGlyphCap, glyphCaps[slot])
            while newCap < totalGlyphInstances { newCap *= 2 }
            guard let buf = device.makeBuffer(length: newCap * MemoryLayout<GlyphInstanceGPU>.stride, options: .storageModeShared) else {
                return nil
            }
            glyphCaps[slot] = newCap
            glyphBuffers[slot] = buf
            glyphLowStreak[slot] = 0
        } else if glyphCaps[slot] > minGlyphCap && totalGlyphInstances < glyphCaps[slot] / 4 {
            glyphLowStreak[slot] += 1
            if glyphLowStreak[slot] >= shrinkHysteresisFrames {
                let newCap = max(minGlyphCap, glyphCaps[slot] / 2)
                if let buf = device.makeBuffer(length: newCap * MemoryLayout<GlyphInstanceGPU>.stride, options: .storageModeShared) {
                    glyphCaps[slot] = newCap
                    glyphBuffers[slot] = buf
                }
                glyphLowStreak[slot] = 0
            }
        } else {
            glyphLowStreak[slot] = 0
        }

        guard let uiBuf = uiBuffers[slot],
              let cardBuf = cardBuffers[slot],
              let glyphBuf = glyphBuffers[slot] else {
            return nil
        }

        let uiPtr = uiBuf.contents().assumingMemoryBound(to: UIInstanceGPU.self)
        var uiCursor = 0
        var uiRanges: [StagingRange] = []
        for layer in scene.layerUI {
            uiRanges.append(StagingRange(start: uiCursor, count: layer.count))
            if !layer.isEmpty {
                layer.withUnsafeBufferPointer { src in
                    if let base = src.baseAddress {
                        uiPtr.advanced(by: uiCursor).update(from: base, count: src.count)
                    }
                }
                uiCursor += layer.count
            }
        }

        let cardPtr = cardBuf.contents().assumingMemoryBound(to: CardInstanceGPU.self)
        var cardCursor = 0
        var cardStarts: [Int] = []
        for layer in scene.layerCards {
            cardStarts.append(cardCursor)
            for cmd in layer {
                cardPtr[cardCursor] = cmd.instance
                cardCursor += 1
            }
        }

        let glyphPtr = glyphBuf.contents().assumingMemoryBound(to: GlyphInstanceGPU.self)
        var glyphCursor = 0
        var glyphRanges: [[GlyphBatchRange]] = []
        let layerCount = scene.layerGlyphs.count
        for layerIdx in 0..<layerCount {
            var batches: [GlyphBatchRange] = []
            func appendPages(_ pageList: [[GlyphInstanceGPU]], vibrancy: GlyphVibrancy) {
                for (pageIdx, instances) in pageList.enumerated() where !instances.isEmpty {
                    batches.append(GlyphBatchRange(pageIndex: pageIdx, start: glyphCursor, count: instances.count, vibrancy: vibrancy))
                    instances.withUnsafeBufferPointer { src in
                        if let base = src.baseAddress {
                            glyphPtr.advanced(by: glyphCursor).update(from: base, count: src.count)
                        }
                    }
                    glyphCursor += instances.count
                }
            }
            appendPages(scene.layerGlyphs[layerIdx], vibrancy: .none)
            appendPages(scene.layerVibrantLighterGlyphs[layerIdx], vibrancy: .plusLighter)
            appendPages(scene.layerVibrantDarkerGlyphs[layerIdx], vibrancy: .plusDarker)
            glyphRanges.append(batches)
        }

        return StagingLayout(
            uiBuffer: uiBuf,
            cardBuffer: cardBuf,
            glyphBuffer: glyphBuf,
            uiRanges: uiRanges,
            cardStarts: cardStarts,
            glyphRanges: glyphRanges
        )
    }

    private func collectRetainedRefs(_ scene: RenderScene) -> [AnyObject] {
        var refs: [AnyObject] = scene.retainedFrameRefs
        if let payload = scene.userPayload {
            refs.append(payload)
        }
        for layer in scene.layerCards {
            for cmd in layer where !cmd.retainedRefs.isEmpty {
                refs.append(contentsOf: cmd.retainedRefs)
            }
        }
        return refs
    }
}
