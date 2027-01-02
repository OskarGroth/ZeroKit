import CoreGraphics
import Darwin
import Foundation
import Metal
import QuartzCore
import os
import simd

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
    public var onGpuCompleted: (@Sendable (Double) -> Void)?
    /// Fired when a submitted command buffer finishes on the GPU with its exact submission token
    /// and GPU duration (`nil` if hardware timestamps were unavailable).
    public var onFrameCompleted: (@Sendable (_ submissionID: UInt64, _ gpuExecMs: Double?) -> Void)?
    /// Fired from Metal's completion handler when a live display command buffer terminates with `.error`.
    public var onCommandBufferError: (@Sendable (_ submissionID: UInt64, _ error: Error?) -> Void)?
    /// Internal host hook fired from Metal's completion handler ONLY when a live display command buffer
    /// completes successfully (`.completed`), allowing canvas hosts to reset retry counters without
    /// clobbering user-supplied `onFrameCompleted` callbacks.
    public var onLiveSubmissionCompleted: (@Sendable (_ submissionID: UInt64) -> Void)?
    /// Fired when a presented live `CAMetalDrawable` reports its hardware `presentedTime` (seconds)
    /// along with the exact `submissionID` that encoded that drawable.
    public var onDrawablePresented: (@Sendable (_ presentedTime: CFTimeInterval, _ submissionID: UInt64) -> Void)?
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
    private var _sceneTexPopulatedInLastFrame: Bool = false
    private var sceneTexPopulatedInLastFrame: Bool {
        get {
            metricsLock.lock()
            defer { metricsLock.unlock() }
            return _sceneTexPopulatedInLastFrame
        }
        set {
            metricsLock.lock()
            _sceneTexPopulatedInLastFrame = newValue
            metricsLock.unlock()
        }
    }
    private var lastObservedAtlasUploadCount: Int = 0
    private var activeInFlightSubmissions: Int = 0
    private var pendingIdleReclaim: Bool = false
    private var idleReclaimGeneration: UInt64 = 0
    public private(set) var isEncodingFrameGraph: Bool = false

    // 256px-bucketed offscreen targets: crisp sceneTex + 6-level rgba16Float 13-tap variable-blur mip pyramid
    private var bucketSizePx: (Int, Int) = (0, 0)
    private var activeOffscreenPx: (Int, Int) = (0, 0)
    private var sceneTex: MTLTexture?
    private var externalSceneTex: MTLTexture?
    private var depthTex: MTLTexture?
    private var glassMipTex: MTLTexture?
    private var glassMipViews: [MTLTexture] = []
    private var lensBackdropTextures: [Int: MTLTexture] = [:]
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

    /// Exact Metal `allocatedSize` sum of all live compositor-owned offscreen targets
    /// (`sceneTex`, `depthTex`, `glassMipTex`, `cachedOffscreenDstTex`). Drops to `0` after `releaseOffscreenTargets()`.
    public var offscreenTargetAllocatedBytes: Int {
        (sceneTex?.allocatedSize ?? 0)
            + (externalSceneTex?.allocatedSize ?? 0)
            + (depthTex?.allocatedSize ?? 0)
            + (glassMipTex?.allocatedSize ?? 0)
            + lensBackdropTextures.values.reduce(0) { $0 + $1.allocatedSize }
            + (cachedOffscreenDstTex?.allocatedSize ?? 0)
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
        self.lastObservedAtlasUploadCount = sharedRes.atlas.uploadCount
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

    /// Initializes a `Compositor` bound to an explicit `CompositorSharedResources`,
    /// sharing one `GlyphAtlas`, `MTLCommandQueue`, PSO cache, and `TexturePool` across windows/popovers.
    public init(resources: CompositorSharedResources, symbolRasterizer: SymbolRasterizer? = nil) throws {
        if let r = symbolRasterizer {
            resources.atlas.installSymbolRasterizerIfAbsent(r)
        }
        self.resources = resources
        self.lastObservedAtlasUploadCount = resources.atlas.uploadCount
        for i in 0..<3 {
            guard let ub = resources.device.makeBuffer(length: uiCaps[i] * MemoryLayout<UIInstanceGPU>.stride, options: .storageModeShared),
                  let cb = resources.device.makeBuffer(length: cardCaps[i] * MemoryLayout<CardInstanceGPU>.stride, options: .storageModeShared),
                  let gb = resources.device.makeBuffer(length: glyphCaps[i] * MemoryLayout<GlyphInstanceGPU>.stride, options: .storageModeShared) else {
                throw CompositorError.failedToCreateOffscreenTarget
            }
            uiBuffers[i] = ub
            cardBuffers[i] = cb
            glyphBuffers[i] = gb
        }
        self.resources.registerCompositor(self)
    }

    deinit {
        resources.unregisterCompositor(self)
    }

    public func releaseOffscreenTargets() {
        metricsLock.lock()
        releaseOffscreenTargetsLocked()
        metricsLock.unlock()
    }

    private func releaseOffscreenTargetsLocked() {
        sceneTex = nil
        externalSceneTex = nil
        depthTex = nil
        glassMipTex = nil
        glassMipViews.removeAll(keepingCapacity: false)
        lensBackdropTextures.removeAll(keepingCapacity: false)
        cachedOffscreenDstTex = nil
        bucketSizePx = (0, 0)
        activeOffscreenPx = (0, 0)
        offscreenTargetsVolatile = false
        _sceneTexPopulatedInLastFrame = false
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
        let resPool = resources
        beginInFlightSubmission(cancelsPendingIdleReclaim: false)
        cmdBuf.addCompletedHandler { [weak self] cb in
            resPool.clearCommittedCommandBuffer(cb)
            self?.endInFlightSubmission()
        }
        guard resPool.commitCommandBufferIfActive(cmdBuf) else {
            endInFlightSubmission()
            return nil
        }
        cmdBuf.waitUntilScheduled()
        return dst
    }

    /// Renders a standalone one-shot Pass 0 snapshot (backdrop/aurora + layers `0...2` without `.glassChrome`/`.shellChrome`/`.overlay`)
    /// from `scene` into a fresh `.private` `MTLTexture` (`usage: [.renderTarget, .shaderRead]`).
    /// Works identically for both single-pass and multi-pass pages. The render is scheduled on this compositor's FIFO
    /// `commandQueue` (immediately safe to sample on the same compositor/queue without a CPU stall).
    /// Returns `nil` defensively if `scene.releaseGeometryStorage()` was already called or if `GlyphAtlas` was reset since `scene` was built.
    public func snapshotSceneTexture(from scene: RenderScene) -> MTLTexture? {
        guard !resources.isGPUWorkSuspended, !isEncodingFrameGraph else { return nil }
        isEncodingFrameGraph = true
        defer { isEncodingFrameGraph = false }
        _ = wakeFromIdleMemoryReclaim()
        guard scene.hasRetainedGeometry,
              scene.atlasGeneration == atlas.generation else {
            return nil
        }
        guard let dims = Self.checkedPhysicalDimensions(for: scene, minDimension: 1) else { return nil }
        let pxW = dims.width
        let pxH = dims.height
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
        beginInFlightSubmission()
        var handedOffInFlightToCompletion = false
        defer {
            if !handedOffInFlightToCompletion {
                endInFlightSubmission()
            }
        }
        let slot = ringSlot
        guard let staging = uploadBuffers(scene: scene, slot: slot) else {
            inflightSemaphore.signal()
            return nil
        }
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
        guard let enc0 = cmdBuf.makeRenderCommandEncoder(descriptor: pass0) else {
            inflightSemaphore.signal()
            return nil
        }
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
        let resPool = resources
        cmdBuf.addCompletedHandler { [weak self] cb in
            _ = retainedRefs
            resPool.clearCommittedCommandBuffer(cb)
            sem.signal()
            self?.endInFlightSubmission()
        }
        guard resPool.commitCommandBufferIfActive(cmdBuf) else {
            sem.signal()
            return nil
        }
        handedOffInFlightToCompletion = true
        ringSlot = (ringSlot + 1) % 3
        cmdBuf.waitUntilScheduled()
        return dst
    }

    private func beginInFlightSubmission(cancelsPendingIdleReclaim: Bool = true) {
        metricsLock.lock()
        activeInFlightSubmissions += 1
        if cancelsPendingIdleReclaim {
            pendingIdleReclaim = false
            idleReclaimGeneration &+= 1
        }
        metricsLock.unlock()
    }

    private func endInFlightSubmission() {
        metricsLock.lock()
        activeInFlightSubmissions = max(0, activeInFlightSubmissions - 1)
        let shouldRunDeferred = (activeInFlightSubmissions == 0 && pendingIdleReclaim)
        let expectedGen = idleReclaimGeneration
        metricsLock.unlock()
        if shouldRunDeferred {
            DispatchQueue.main.async { [weak self] in
                self?.applyDeferredIdleMemoryReclaim(expectedGeneration: expectedGen)
            }
        }
    }

    private func applyDeferredIdleMemoryReclaim(expectedGeneration: UInt64) {
        metricsLock.lock()
        guard activeInFlightSubmissions == 0, pendingIdleReclaim, idleReclaimGeneration == expectedGeneration else {
            metricsLock.unlock()
            return
        }
        pendingIdleReclaim = false
        markOffscreenTargetsVolatileLocked()
        let purgeCount = idlePurgeCount
        resources.markCompositorIdle(self)
        metricsLock.unlock()
        ZeroKitSignposts.emitIdleReclaim(purgeCount: purgeCount)
        DispatchQueue.global(qos: .utility).async {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    private func markOffscreenTargetsVolatileLocked() {
        if !offscreenTargetsVolatile {
            _ = sceneTex?.setPurgeableState(.volatile)
            _ = externalSceneTex?.setPurgeableState(.volatile)
            _ = glassMipTex?.setPurgeableState(.volatile)
            _ = depthTex?.setPurgeableState(.volatile)
            for tex in lensBackdropTextures.values {
                _ = tex.setPurgeableState(.volatile)
            }
            offscreenTargetsVolatile = true
        }
        idlePurgeCount += 1
    }

    /// Reclaims idle GPU & allocator memory ~1.5s after display-link pause:
    /// marks transient offscreen blur targets and glyph atlas pages `.volatile` so macOS
    /// can reclaim VRAM under pressure without losing live state or forcing 17 MiB reallocations
    /// on brief reading pauses, and nudges `malloc_zone_pressure_relief`.
    /// Safely defers reclamation if async GPU command buffers are still in flight.
    public func enterIdleMemoryReclaim() {
        metricsLock.lock()
        if activeInFlightSubmissions > 0 {
            pendingIdleReclaim = true
            metricsLock.unlock()
            return
        }
        pendingIdleReclaim = false
        idleReclaimGeneration &+= 1
        markOffscreenTargetsVolatileLocked()
        let purgeCount = idlePurgeCount
        resources.markCompositorIdle(self)
        metricsLock.unlock()
        ZeroKitSignposts.emitIdleReclaim(purgeCount: purgeCount)
        DispatchQueue.global(qos: .utility).async {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// Restores offscreen targets & atlas pages to `.nonVolatile` before encoding; automatically recovers if purged.
    /// Returns `true` when offscreen targets had been purged by the OS and were released for fresh reallocation.
    @discardableResult
    public func wakeFromIdleMemoryReclaim() -> Bool {
        metricsLock.lock()
        pendingIdleReclaim = false
        idleReclaimGeneration &+= 1
        var targetsPurged = false
        if offscreenTargetsVolatile {
            offscreenTargetsVolatile = false
            let sPrev = sceneTex?.setPurgeableState(.nonVolatile)
            let extPrev = externalSceneTex?.setPurgeableState(.nonVolatile)
            let gPrev = glassMipTex?.setPurgeableState(.nonVolatile)
            let dPrev = depthTex?.setPurgeableState(.nonVolatile)
            if extPrev == .empty {
                externalSceneTex = nil
            }
            if dPrev == .empty {
                depthTex = nil
            }
            var purgedLensKeys: [Int] = []
            for (k, tex) in lensBackdropTextures {
                if tex.setPurgeableState(.nonVolatile) == .empty {
                    purgedLensKeys.append(k)
                }
            }
            for k in purgedLensKeys {
                lensBackdropTextures.removeValue(forKey: k)
            }
            if sPrev == .empty || gPrev == .empty {
                releaseOffscreenTargetsLocked()
                targetsPurged = true
            }
        }
        resources.markCompositorActive(self)
        metricsLock.unlock()
        return targetsPurged
    }

    public func trimOversizedTargets(currentPxW: Int, currentPxH: Int) {
        let bW = bucketDimension(currentPxW)
        let bH = bucketDimension(currentPxH)
        if bucketSizePx.0 - bW > 512 || bucketSizePx.1 - bH > 512 {
            releaseOffscreenTargets()
        } else {
            if let dTex = depthTex, (dTex.width != currentPxW || dTex.height != currentPxH) {
                depthTex = nil
            }
            if !lensBackdropTextures.isEmpty {
                let staleKeys = lensBackdropTextures.compactMap { (k, tex) -> Int? in
                    (tex.width > currentPxW + 512 || tex.height > currentPxH + 512) ? k : nil
                }
                for k in staleKeys {
                    lensBackdropTextures.removeValue(forKey: k)
                }
            }
        }
    }

    private func bucketDimension(_ px: Int) -> Int {
        max(256, ((max(1, px) + 255) / 256) * 256)
    }

    private func lensBucketDimension(_ px: Int) -> Int {
        max(64, ((max(1, px) + 63) / 64) * 64)
    }

    private func ensureLensBackdropTexture(
        for hostLayer: Int,
        widthPx: Int,
        heightPx: Int,
        format: MTLPixelFormat
    ) -> MTLTexture? {
        let reqW = max(4, widthPx)
        let reqH = max(4, heightPx)
        let bW = lensBucketDimension(reqW)
        let bH = lensBucketDimension(reqH)
        if let existing = lensBackdropTextures[hostLayer],
           existing.pixelFormat == format,
           existing.width >= reqW,
           existing.height >= reqH,
           existing.width - bW <= 256,
           existing.height - bH <= 256 {
            return existing
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format,
            width: bW,
            height: bH,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let created = device.makeTexture(descriptor: desc) else {
            return nil
        }
        lensBackdropTextures[hostLayer] = created
        targetAllocationCount += 1
        return created
    }

    private func ensureOffscreenTargets(pxW: Int, pxH: Int, sceneFormat: MTLPixelFormat = .bgra8Unorm) {
        metricsLock.lock()
        pendingIdleReclaim = false
        idleReclaimGeneration &+= 1
        if offscreenTargetsVolatile {
            offscreenTargetsVolatile = false
            let sPrev = sceneTex?.setPurgeableState(.nonVolatile)
            let extPrev = externalSceneTex?.setPurgeableState(.nonVolatile)
            let gPrev = glassMipTex?.setPurgeableState(.nonVolatile)
            let dPrev = depthTex?.setPurgeableState(.nonVolatile)
            if extPrev == .empty {
                externalSceneTex = nil
            }
            if dPrev == .empty {
                depthTex = nil
            }
            var purgedLensKeys: [Int] = []
            for (k, tex) in lensBackdropTextures {
                if tex.setPurgeableState(.nonVolatile) == .empty {
                    purgedLensKeys.append(k)
                }
            }
            for k in purgedLensKeys {
                lensBackdropTextures.removeValue(forKey: k)
            }
            if sPrev == .empty || gPrev == .empty {
                releaseOffscreenTargetsLocked()
            }
            resources.markCompositorActive(self)
        }
        metricsLock.unlock()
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
        externalSceneTex = nil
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
        expectedVsyncMs: Double = 8.333,
        isIdleFinalFrame: Bool = false
    ) -> PerfMetrics {
        guard !isEncodingFrameGraph else {
            var skipped = lastMetrics
            skipped.wasSubmitted = false
            return skipped
        }
        isEncodingFrameGraph = true
        defer { isEncodingFrameGraph = false }
        _ = wakeFromIdleMemoryReclaim()
        guard scene.hasRetainedGeometry, scene.atlasGeneration == atlas.generation else {
            var skipped = lastMetrics
            skipped.wasSubmitted = false
            return skipped
        }
        let waitResult = inflightSemaphore.wait(timeout: .now() + .milliseconds(20))
        if waitResult == .timedOut {
            ZeroKitSignposts.emitDropped(reason: "inflight_timeout", vsyncMs: expectedVsyncMs)
            var skipped = lastMetrics
            skipped.wasSubmitted = false
            return skipped
        }
        let t0 = CACurrentMediaTime()
        let encodeSignpost = ZeroKitSignposts.beginEncode()
        var signpostSubmissionID: UInt64 = 0
        var signpostDrawCalls = 0
        var signpostSubmitted = false
        defer {
            ZeroKitSignposts.endEncode(
                encodeSignpost,
                submissionID: signpostSubmissionID,
                drawCalls: signpostDrawCalls,
                submitted: signpostSubmitted,
                syncPresent: presentsWithTransaction
            )
        }
        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            inflightSemaphore.signal()
            var skipped = lastMetrics
            skipped.wasSubmitted = false
            return skipped
        }
        beginInFlightSubmission()
        var handedOffInFlightToCompletion = false
        defer {
            if !handedOffInFlightToCompletion {
                endInFlightSubmission()
            }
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
        let drawCalls = graph.drawCalls
        signpostDrawCalls = drawCalls

        let retainedRefs = collectRetainedRefs(scene)
        let sem = self.inflightSemaphore
        let resPool = self.resources
        let timingSlot = timingRing.reserveSubmissionSlot()
        signpostSubmissionID = timingSlot.generation

        #if !targetEnvironment(simulator)
        if !presentsWithTransaction {
            let ring = self.timingRing
            let submissionID = timingSlot.generation
            let presentedHook = self.onDrawablePresented
            let trackCadence = !isIdleFinalFrame
            drawable.addPresentedHandler { presentedDrawable in
                if trackCadence {
                    let result = ring.recordPresentedWithResult(slot: timingSlot, time: presentedDrawable.presentedTime, expectedVsyncMs: expectedVsyncMs)
                    if result.recorded {
                        ZeroKitSignposts.emitPresented(submissionID: submissionID, intervalMs: result.intervalMs)
                        if result.missedFrames > 0 {
                            ZeroKitSignposts.emitDropped(
                                reason: "vsync_missed",
                                submissionID: submissionID,
                                missedFrames: result.missedFrames,
                                intervalMs: result.intervalMs,
                                vsyncMs: expectedVsyncMs
                            )
                        }
                    }
                }
                presentedHook?(presentedDrawable.presentedTime, submissionID)
            }
            if isIdleFinalFrame {
                timingRing.resetPresentedBaseline()
            }
        } else {
            // Synchronous transaction resize breaks async presentation cadence;
            // reset baseline so the next async presentation never produces phantom drops.
            timingRing.resetPresentedBaseline()
        }
        #else
        if presentsWithTransaction || isIdleFinalFrame {
            timingRing.resetPresentedBaseline()
        }
        #endif

        // Publish submission identity & Pass 0 snapshot validity BEFORE `commit()` so even an
        // early asynchronous completion handler observes the exact matching `submissionID`.
        metricsLock.lock()
        let prevSubmissionID = _lastMetrics.submissionID
        let prevSceneTexPopulated = _sceneTexPopulatedInLastFrame
        _lastMetrics.submissionID = timingSlot.generation
        _sceneTexPopulatedInLastFrame = graph.populatedSceneTex
        metricsLock.unlock()

        cmdBuf.addCompletedHandler { [weak self] cb in
            _ = retainedRefs
            resPool.clearCommittedCommandBuffer(cb)
            sem.signal()
            guard let self else { return }
            defer { self.endInFlightSubmission() }
            if cb.status == .error {
                let err = cb.error
                ZeroKitSignposts.emitGPUError(submissionID: timingSlot.generation)
                os_log(.error, "ZeroKit Compositor command buffer #%llu failed: %{public}@", timingSlot.generation, String(describing: err))
                self.metricsLock.lock()
                if self._lastMetrics.submissionID == timingSlot.generation {
                    self._lastMetrics.gpuTimingValid = false
                    self._sceneTexPopulatedInLastFrame = false
                }
                self.metricsLock.unlock()
                self.onCommandBufferError?(timingSlot.generation, err)
                self.onFrameCompleted?(timingSlot.generation, nil)
            } else if cb.status == .completed && cb.gpuEndTime > cb.gpuStartTime {
                let gpuMs = (cb.gpuEndTime - cb.gpuStartTime) * 1000.0
                ZeroKitSignposts.emitGPUCompleted(submissionID: timingSlot.generation, gpuMs: gpuMs)
                self.metricsLock.lock()
                if timingSlot.generation >= self._lastMetrics.lastCompletedGpuSubmissionID {
                    self._lastMetrics.lastCompletedGpuMs = gpuMs
                    self._lastMetrics.lastCompletedGpuSubmissionID = timingSlot.generation
                }
                if self._lastMetrics.submissionID == timingSlot.generation {
                    self._lastMetrics.gpuExecMs = gpuMs
                    self._lastMetrics.gpuTimingValid = true
                }
                self.metricsLock.unlock()
                self.timingRing.recordGpuExecution(slot: timingSlot, gpuMs: gpuMs)
                self.onLiveSubmissionCompleted?(timingSlot.generation)
                self.onGpuCompleted?(gpuMs)
                self.onFrameCompleted?(timingSlot.generation, gpuMs)
            } else {
                self.metricsLock.lock()
                if self._lastMetrics.submissionID == timingSlot.generation {
                    self._lastMetrics.gpuTimingValid = false
                }
                self.metricsLock.unlock()
                if cb.status == .completed {
                    self.onLiveSubmissionCompleted?(timingSlot.generation)
                }
                self.onFrameCompleted?(timingSlot.generation, nil)
            }
        }

        let committed: Bool
        if presentsWithTransaction {
            committed = resPool.commitCommandBufferIfActive(cmdBuf)
            if committed {
                cmdBuf.waitUntilScheduled()
                drawable.present()
            }
        } else {
            committed = resPool.commitCommandBufferIfActive(cmdBuf) {
                cmdBuf.present(drawable)
            }
        }
        guard committed else {
            metricsLock.lock()
            if _lastMetrics.submissionID == timingSlot.generation {
                _lastMetrics.submissionID = prevSubmissionID
                _sceneTexPopulatedInLastFrame = prevSceneTexPopulated
            }
            metricsLock.unlock()
            sem.signal()
            return PerfMetrics(
                submissionID: prevSubmissionID,
                cpuEncodeMs: (CACurrentMediaTime() - t0) * 1000.0,
                drawableWaitMs: drawableWaitMs,
                offscreenTargetAllocations: targetAllocationCount,
                ringBufferBytes: totalRingBufferBytes,
                cachedGlyphs: atlas.cachedGlyphCount,
                atlasResets: atlas.resetCount,
                offscreenAllocatedBytes: offscreenTargetAllocatedBytes,
                wasSubmitted: false,
                psoArchiveLoaded: resources.psoArchiveLoadedFromDisk,
                idlePurgeCount: idlePurgeCount
            )
        }
        #if targetEnvironment(simulator)
        // Simulator lacks hardware `addPresentedHandler`; report estimated presentation ONLY after
        // successful command-buffer commit so rejected submissions never fire spurious callbacks.
        if !presentsWithTransaction {
            let nowT = CACurrentMediaTime()
            if !isIdleFinalFrame {
                let result = timingRing.recordPresentedWithResult(slot: timingSlot, time: nowT, expectedVsyncMs: expectedVsyncMs)
                if result.recorded {
                    ZeroKitSignposts.emitPresented(submissionID: timingSlot.generation, intervalMs: result.intervalMs)
                    if result.missedFrames > 0 {
                        ZeroKitSignposts.emitDropped(
                            reason: "vsync_missed",
                            submissionID: timingSlot.generation,
                            missedFrames: result.missedFrames,
                            intervalMs: result.intervalMs,
                            vsyncMs: expectedVsyncMs
                        )
                    }
                }
            }
            onDrawablePresented?(nowT, timingSlot.generation)
        }
        #endif
        handedOffInFlightToCompletion = true
        signpostSubmitted = true
        ringSlot = (ringSlot + 1) % 3

        let cpuMs = (CACurrentMediaTime() - t0) * 1000.0
        let currentUploads = atlas.uploadCount
        let frameAtlasUploads = max(0, currentUploads - lastObservedAtlasUploadCount)
        lastObservedAtlasUploadCount = currentUploads
        metricsLock.lock()
        let prevCompletedGpuMs = _lastMetrics.lastCompletedGpuMs
        let prevCompletedGpuID = _lastMetrics.lastCompletedGpuSubmissionID
        // Do not attribute a prior frame's GPU duration to this submission's `gpuExecMs`.
        // `lastCompletedGpuMs` + `lastCompletedGpuSubmissionID` remain available for HUD readouts,
        // while `gpuExecMs`/`gpuTimingValid` only populate once this exact `submissionID` completes.
        let alreadyCompletedForThisSlot = (prevCompletedGpuID == timingSlot.generation && prevCompletedGpuMs > 0)
        let m = PerfMetrics(
            submissionID: timingSlot.generation,
            cpuEncodeMs: cpuMs,
            gpuExecMs: alreadyCompletedForThisSlot ? prevCompletedGpuMs : 0,
            drawableWaitMs: drawableWaitMs,
            gpuTimingValid: alreadyCompletedForThisSlot,
            lastCompletedGpuMs: prevCompletedGpuMs,
            lastCompletedGpuSubmissionID: prevCompletedGpuID,
            drawCalls: drawCalls,
            uiInstances: scene.totalUIInstances,
            cardCount: scene.totalCards,
            glyphQuads: scene.totalGlyphQuads,
            offscreenTargetAllocations: targetAllocationCount,
            ringBufferBytes: totalRingBufferBytes,
            cachedGlyphs: atlas.cachedGlyphCount,
            atlasResets: atlas.resetCount,
            atlasUploads: frameAtlasUploads,
            blurPyramidPasses: graph.blurPyramidPasses,
            offscreenAllocatedBytes: offscreenTargetAllocatedBytes,
            wasSubmitted: true,
            psoArchiveLoaded: resources.psoArchiveLoadedFromDisk,
            idlePurgeCount: idlePurgeCount
        )
        _lastMetrics = m
        metricsLock.unlock()
        if frameAtlasUploads > 0 {
            ZeroKitSignposts.emitTextAtlasUpload(
                glyphCount: frameAtlasUploads,
                cachedTotal: m.cachedGlyphs,
                resets: m.atlasResets
            )
        }
        timingRing.finishSubmission(slot: timingSlot, cpuMs: cpuMs, drawableWaitMs: drawableWaitMs)
        return m
    }

    /// Headless deterministic offscreen render returning an `MTLTexture` + GPU timing.
    /// When `waitUntilCompleted` is `true` (default), allocates CPU-accessible storage and blocks until GPU completion
    /// (reporting exact `gpuExecMs`). When `false`, tries an immediate non-blocking semaphore acquire before allocating
    /// a GPU-only `.private` texture, commits without waiting, and signals `inflightSemaphore` on GPU completion.
    /// When `isolateFromLiveCanvas` is `true`, suppresses `onSceneTextureReady` hooks and never marks the offscreen
    /// render as the live canvas's `snapshotSceneTexture()` fast-blit source.
    /// Supported `pixelFormat` values are `.bgra8Unorm` and `.rgba16Float`.
    public func encodeOffscreenTexture(
        scene: RenderScene,
        widthPx: Int,
        heightPx: Int,
        pixelFormat: MTLPixelFormat = .bgra8Unorm,
        waitUntilCompleted: Bool = true,
        isolateFromLiveCanvas: Bool = false
    ) -> (texture: MTLTexture, gpuExecMs: Double)? {
        guard !resources.isGPUWorkSuspended, !isEncodingFrameGraph else { return nil }
        guard pixelFormat == .bgra8Unorm || pixelFormat == .rgba16Float else { return nil }
        guard widthPx >= 1, heightPx >= 1, widthPx <= 16384, heightPx <= 16384 else { return nil }
        guard Self.checkedPhysicalDimensions(for: scene, minDimension: 1) != nil else { return nil }
        isEncodingFrameGraph = true
        defer { isEncodingFrameGraph = false }
        _ = wakeFromIdleMemoryReclaim()
        guard scene.hasRetainedGeometry, scene.atlasGeneration == atlas.generation else { return nil }
        let waitResult = waitUntilCompleted
            ? inflightSemaphore.wait(timeout: .now() + .milliseconds(500))
            : inflightSemaphore.wait(timeout: .now())
        guard waitResult == .success else { return nil }

        let pxW = max(4, widthPx)
        let pxH = max(4, heightPx)
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: pxW,
            height: pxH,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = waitUntilCompleted ? device.zkCPUAccessibleTextureStorageMode : .private
        guard let dstTex = device.makeTexture(descriptor: desc),
              let cmdBuf = commandQueue.makeCommandBuffer() else {
            inflightSemaphore.signal()
            return nil
        }

        beginInFlightSubmission()
        var handedOffInFlightToCompletion = false
        defer {
            if !handedOffInFlightToCompletion {
                endInFlightSubmission()
            }
        }

        // Always invalidate Pass 0 snapshot validity before offscreen encoding so a single-pass
        // offscreen render or failed/isolated capture can never leave an obsolete `sceneTex`
        // marked valid for `snapshotSceneTexture()`.
        sceneTexPopulatedInLastFrame = false
        let slot = ringSlot
        let graph = encodeFrameGraph(
            scene: scene,
            dstTex: dstTex,
            cmdBuf: cmdBuf,
            slot: slot,
            suppressSceneReadyHook: isolateFromLiveCanvas
        )
        guard graph.succeeded else {
            inflightSemaphore.signal()
            return nil
        }
        #if os(macOS)
        if waitUntilCompleted && dstTex.storageMode == .managed {
            guard let blit = cmdBuf.makeBlitCommandEncoder() else {
                inflightSemaphore.signal()
                return nil
            }
            blit.synchronize(resource: dstTex)
            blit.endEncoding()
        }
        #endif
        let sem = inflightSemaphore
        let retainedRefs = collectRetainedRefs(scene)
        let resPool = resources
        cmdBuf.addCompletedHandler { [weak self] cb in
            _ = retainedRefs
            resPool.clearCommittedCommandBuffer(cb)
            if !waitUntilCompleted {
                sem.signal()
            }
            self?.endInFlightSubmission()
        }
        guard resPool.commitCommandBufferIfActive(cmdBuf) else {
            sem.signal()
            return nil
        }
        handedOffInFlightToCompletion = true
        ringSlot = (ringSlot + 1) % 3
        if !waitUntilCompleted {
            lastObservedAtlasUploadCount = atlas.uploadCount
            return (dstTex, 0.0)
        }
        defer { sem.signal() }
        cmdBuf.waitUntilCompleted()

        guard cmdBuf.status == .completed, cmdBuf.error == nil else {
            return nil
        }
        if !isolateFromLiveCanvas {
            sceneTexPopulatedInLastFrame = graph.populatedSceneTex
        }

        let validGPU = (cmdBuf.gpuEndTime > cmdBuf.gpuStartTime)
        let gpuMs = validGPU ? (cmdBuf.gpuEndTime - cmdBuf.gpuStartTime) * 1000.0 : 0.0
        lastObservedAtlasUploadCount = atlas.uploadCount
        return (dstTex, gpuMs)
    }

    /// Headless deterministic offscreen render returning a 2x Retina Display P3 `CGImage` + exact GPU timing.
    public func encodeOffscreen(scene: RenderScene) throws -> (image: CGImage, metrics: PerfMetrics) {
        guard !resources.isGPUWorkSuspended, !isEncodingFrameGraph else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        isEncodingFrameGraph = true
        defer { isEncodingFrameGraph = false }
        _ = wakeFromIdleMemoryReclaim()
        guard scene.hasRetainedGeometry, scene.atlasGeneration == atlas.generation else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        guard let dims = Self.checkedPhysicalDimensions(for: scene, minDimension: 4) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        let pxW = dims.width
        let pxH = dims.height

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
            desc.storageMode = device.zkCPUAccessibleTextureStorageMode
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

        beginInFlightSubmission()
        defer { endInFlightSubmission() }

        let slot = ringSlot
        let t0 = CACurrentMediaTime()
        sceneTexPopulatedInLastFrame = false
        let graph = encodeFrameGraph(scene: scene, dstTex: dstTex, cmdBuf: cmdBuf, slot: slot)
        guard graph.succeeded else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        #if os(macOS)
        if dstTex.storageMode == .managed {
            guard let blit = cmdBuf.makeBlitCommandEncoder() else {
                throw CompositorError.failedToCreateOffscreenTarget
            }
            blit.synchronize(resource: dstTex)
            blit.endEncoding()
        }
        #endif
        let drawCalls = graph.drawCalls
        let retainedRefs = collectRetainedRefs(scene)
        let resPool = resources
        cmdBuf.addCompletedHandler { cb in
            _ = retainedRefs
            resPool.clearCommittedCommandBuffer(cb)
        }
        guard resPool.commitCommandBufferIfActive(cmdBuf) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        ringSlot = (ringSlot + 1) % 3
        // Measure CPU submission latency BEFORE blocking on GPU completion
        let cpuSubmitMs = (CACurrentMediaTime() - t0) * 1000.0
        cmdBuf.waitUntilCompleted()

        guard cmdBuf.status == .completed, cmdBuf.error == nil else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        sceneTexPopulatedInLastFrame = graph.populatedSceneTex

        let validGPU = (cmdBuf.gpuEndTime > cmdBuf.gpuStartTime)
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

        let currentUploads = atlas.uploadCount
        let frameAtlasUploads = max(0, currentUploads - lastObservedAtlasUploadCount)
        lastObservedAtlasUploadCount = currentUploads
        metricsLock.lock()
        let prevCompletedGpuMs = _lastMetrics.lastCompletedGpuMs
        let prevCompletedGpuID = _lastMetrics.lastCompletedGpuSubmissionID
        let metrics = PerfMetrics(
            submissionID: _lastMetrics.submissionID,
            cpuEncodeMs: cpuSubmitMs,
            gpuExecMs: gpuMs,
            gpuTimingValid: validGPU,
            lastCompletedGpuMs: prevCompletedGpuMs,
            lastCompletedGpuSubmissionID: prevCompletedGpuID,
            drawCalls: drawCalls,
            uiInstances: scene.totalUIInstances,
            cardCount: scene.totalCards,
            glyphQuads: scene.totalGlyphQuads,
            offscreenTargetAllocations: targetAllocationCount,
            ringBufferBytes: totalRingBufferBytes,
            cachedGlyphs: atlas.cachedGlyphCount,
            atlasResets: atlas.resetCount,
            atlasUploads: frameAtlasUploads,
            blurPyramidPasses: graph.blurPyramidPasses,
            offscreenAllocatedBytes: offscreenTargetAllocatedBytes,
            wasSubmitted: true
        )
        _lastMetrics = metrics
        metricsLock.unlock()
        return (cgImage, metrics)
    }

    /// Validates and computes clamped physical pixel dimensions for an offscreen render target.
    private static func checkedPhysicalDimensions(for scene: RenderScene, minDimension: Int) -> (width: Int, height: Int)? {
        let rawW = Double(scene.viewportPt.width) * Double(scene.scale)
        let rawH = Double(scene.viewportPt.height) * Double(scene.scale)
        guard rawW.isFinite, rawH.isFinite, rawW > 0, rawH > 0, rawW <= 16384, rawH <= 16384 else {
            return nil
        }
        return (
            width: max(minDimension, min(16384, Int(rawW.rounded()))),
            height: max(minDimension, min(16384, Int(rawH.rounded())))
        )
    }

    /// Renders `scene` into an offscreen `.rgba16Float` half-float target and reads back linear/extended
    /// `Float` RGBA channels (`4 * width * height`), enabling exact verification of HDR/EDR values `> 1.0`.
    public func encodeOffscreenHalfFloat(scene: RenderScene) throws -> (rgbaFloat: [Float], width: Int, height: Int, metrics: PerfMetrics) {
        guard !resources.isGPUWorkSuspended, !isEncodingFrameGraph else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        isEncodingFrameGraph = true
        defer { isEncodingFrameGraph = false }
        _ = wakeFromIdleMemoryReclaim()
        guard scene.hasRetainedGeometry, scene.atlasGeneration == atlas.generation else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        guard let dims = Self.checkedPhysicalDimensions(for: scene, minDimension: 4) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        let pxW = dims.width
        let pxH = dims.height

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: pxW,
            height: pxH,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = device.zkCPUAccessibleTextureStorageMode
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
        beginInFlightSubmission()
        defer { endInFlightSubmission() }
        let slot = ringSlot

        sceneTexPopulatedInLastFrame = false
        let graph = encodeFrameGraph(scene: scene, dstTex: dstTex, cmdBuf: cmdBuf, slot: slot, suppressSceneReadyHook: true)
        guard graph.succeeded else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        #if os(macOS)
        if dstTex.storageMode == .managed {
            guard let blit = cmdBuf.makeBlitCommandEncoder() else {
                throw CompositorError.failedToCreateOffscreenTarget
            }
            blit.synchronize(resource: dstTex)
            blit.endEncoding()
        }
        #endif
        let drawCalls = graph.drawCalls
        let retainedRefs = collectRetainedRefs(scene)
        let resPool = resources
        cmdBuf.addCompletedHandler { cb in
            _ = retainedRefs
            resPool.clearCommittedCommandBuffer(cb)
        }
        guard resPool.commitCommandBufferIfActive(cmdBuf) else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        ringSlot = (ringSlot + 1) % 3
        let cpuSubmitMs = (CACurrentMediaTime() - t0) * 1000.0
        cmdBuf.waitUntilCompleted()

        guard cmdBuf.status == .completed, cmdBuf.error == nil else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        sceneTexPopulatedInLastFrame = graph.populatedSceneTex

        let validGPU = (cmdBuf.gpuEndTime > cmdBuf.gpuStartTime)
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

        let currentUploads = atlas.uploadCount
        let frameAtlasUploads = max(0, currentUploads - lastObservedAtlasUploadCount)
        lastObservedAtlasUploadCount = currentUploads
        metricsLock.lock()
        let prevCompletedGpuMs = _lastMetrics.lastCompletedGpuMs
        let prevCompletedGpuID = _lastMetrics.lastCompletedGpuSubmissionID
        let metrics = PerfMetrics(
            submissionID: _lastMetrics.submissionID,
            cpuEncodeMs: cpuSubmitMs,
            gpuExecMs: gpuMs,
            gpuTimingValid: validGPU,
            lastCompletedGpuMs: prevCompletedGpuMs,
            lastCompletedGpuSubmissionID: prevCompletedGpuID,
            drawCalls: drawCalls,
            uiInstances: scene.totalUIInstances,
            cardCount: scene.totalCards,
            glyphQuads: scene.totalGlyphQuads,
            offscreenTargetAllocations: targetAllocationCount,
            ringBufferBytes: totalRingBufferBytes,
            cachedGlyphs: atlas.cachedGlyphCount,
            atlasResets: atlas.resetCount,
            atlasUploads: frameAtlasUploads,
            blurPyramidPasses: graph.blurPyramidPasses,
            offscreenAllocatedBytes: offscreenTargetAllocatedBytes + dstTex.allocatedSize,
            wasSubmitted: true
        )
        _lastMetrics = metrics
        metricsLock.unlock()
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
    @_spi(ZeroKitGPU) public func encodeGlyphSlicePasses(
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
        slot: Int,
        suppressSceneReadyHook: Bool = false
    ) -> (drawCalls: Int, blurPyramidPasses: Int, populatedSceneTex: Bool, succeeded: Bool) {
        let pxW = dstTex.width
        let pxH = dstTex.height
        let dstFmt = dstTex.pixelFormat
        // Match intermediate sceneTex precision strictly to `dstFmt` so 8-bit headless snapshots (`encodeOffscreen`)
        // remain bit-identical across SDR and XDR hosts regardless of `compositor.enableEDR`, while `.rgba16Float`
        // live XDR drawables and half-float offscreen renders preserve full EDR precision end-to-end.
        let sceneFmt: MTLPixelFormat = (dstFmt == .rgba16Float) ? .rgba16Float : .bgra8Unorm
        let res = SIMD2<Float>(Float(pxW), Float(pxH))
        guard let staging = uploadBuffers(scene: scene, slot: slot) else {
            return (0, 0, false, false)
        }
        activeStaging = staging
        defer { activeStaging = nil }
        var drawCalls = 0
        var blurPyramidPasses = 0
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
                return (drawCalls, blurPyramidPasses, false, false)
            }
            var encActive = true
            currentEnc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            if !didCustomBg {
                if scene.aurora.enabled {
                    guard resources.auroraPipeline(for: dstFmt) != nil else {
                        currentEnc.endEncoding()
                        return (drawCalls, blurPyramidPasses, false, false)
                    }
                    drawCalls += encodeAurora(enc: currentEnc, scene: scene, res: res, pixelFormat: dstFmt)
                } else if !scene.skipDefaultBackdrop {
                    guard resources.backdropPipeline(for: dstFmt) != nil else {
                        currentEnc.endEncoding()
                        return (drawCalls, blurPyramidPasses, false, false)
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
                    return (drawCalls, blurPyramidPasses, false, false)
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
                    return (drawCalls, blurPyramidPasses, false, false)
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
            return (drawCalls, blurPyramidPasses, false, true)
        }

        // Multi-pass optical Liquid Glass path with 256px-bucketed offscreen targets
        ensureOffscreenTargets(pxW: pxW, pxH: pxH, sceneFormat: sceneFmt)
        guard let sTex = sceneTex,
              let gMip = glassMipTex,
              glassMipViews.count == gMip.mipmapLevelCount else {
            return (drawCalls, blurPyramidPasses, false, false)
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
            return (drawCalls, blurPyramidPasses, false, false)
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

        if !suppressSceneReadyHook, let onSceneReady = onSceneTextureReady {
            onSceneReady(cmdBuf, sTex, SIMD2<Int>(pxW, pxH))
        }

        // Pass 1: Apple QuartzCore variable_blur mip pyramid (skipped when offscreen sceneTex is only needed for strip capture)
        var activeGlassMip: MTLTexture
        var activeSceneTex: MTLTexture = sTex
        if scene.needsBlurPyramid {
            let glassSrcTex = scene.externalGlassBackdropTexture ?? sTex
            let glassUVOrigin: SIMD2<Float>
            let glassUVScale: SIMD2<Float>
            let glassSrcMaxUV: SIMD2<Float>
            let glassCopyOffset: Float
            if let ext = scene.externalGlassBackdropTexture {
                let extW = max(1.0, Float(ext.width))
                let extH = max(1.0, Float(ext.height))
                glassUVOrigin = SIMD2<Float>(scene.externalGlassBackdropOffsetPx.x / extW, scene.externalGlassBackdropOffsetPx.y / extH)
                // `uiSurfaceVertex` multiplies `screenUV * uvScale`, so the active viewport sits in `[0..uvScale]` of `gMip`.
                // Incorporating the publisher-to-consumer scale ratio ensures 1× captures of 2× publishers (or vice versa)
                // advance across the exact corresponding publisher region and expand the mip-0 box filter footprint accordingly.
                let scaleRatio: Float = (scene.externalGlassBackdropScale > 0.01 && scene.scale > 0.01)
                    ? (scene.externalGlassBackdropScale / scene.scale)
                    : 1.0
                glassUVScale = SIMD2<Float>((Float(sTex.width) * scaleRatio) / extW, (Float(sTex.height) * scaleRatio) / extH)
                glassCopyOffset = max(0.5, min(4.0, scaleRatio))
                let validW = scene.externalGlassBackdropSizePx.x > 0 ? scene.externalGlassBackdropSizePx.x : extW
                let validH = scene.externalGlassBackdropSizePx.y > 0 ? scene.externalGlassBackdropSizePx.y : extH
                glassSrcMaxUV = SIMD2<Float>(min(1.0, validW / extW), min(1.0, validH / extH))
            } else {
                glassUVOrigin = .zero
                glassUVScale = SIMD2<Float>(1.0, 1.0)
                glassSrcMaxUV = uvScale
                glassCopyOffset = 1.0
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
                copyOffset: glassCopyOffset,
                opaqueBgRGB: scene.externalGlassBackdropOpaqueFallbackRGB
            )
            drawCalls += pyramid.draws
            if pyramid.valid { blurPyramidPasses += 1 }
            activeGlassMip = pyramid.valid ? gMip : resources.fallbackTexture

            // Pass 1b (external backdrop + sharp `sceneTex` consumer): populate a canvas-aligned
            // full-res copy of the overlapping external backdrop region so Modes 4/7/10/12
            // (`ClearControlLens`, low-blur `SurfaceMaterial`, crystal `LiquidField`/metaballs)
            // sample the external backdrop cleanly regardless of pixel format, offset, or fallback RGB.
            if let ext = scene.externalGlassBackdropTexture,
               scene.needsSharpSceneTexture,
               let copyPSO = resources.appleBlurCopyPipeline(for: sceneFmt) {
                let extScene: MTLTexture?
                if let existing = externalSceneTex,
                   existing.width == sTex.width,
                   existing.height == sTex.height,
                   existing.pixelFormat == sceneFmt {
                    extScene = existing
                } else {
                    let extDesc = MTLTextureDescriptor.texture2DDescriptor(
                        pixelFormat: sceneFmt,
                        width: sTex.width,
                        height: sTex.height,
                        mipmapped: false
                    )
                    extDesc.usage = [.renderTarget, .shaderRead]
                    extDesc.storageMode = .private
                    let created = device.makeTexture(descriptor: extDesc)
                    externalSceneTex = created
                    extScene = created
                }
                if let dstExtScene = extScene {
                    let copyDesc = MTLRenderPassDescriptor()
                    copyDesc.colorAttachments[0].texture = dstExtScene
                    copyDesc.colorAttachments[0].loadAction = .dontCare
                    copyDesc.colorAttachments[0].storeAction = .store
                    if let copyEnc = cmdBuf.makeRenderCommandEncoder(descriptor: copyDesc) {
                        copyEnc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(sTex.width), height: Double(sTex.height), znear: 0, zfar: 1))
                        copyEnc.setRenderPipelineState(copyPSO)
                        var u = BlurUniformsGPU(
                            texelSize: SIMD2<Float>(1.0 / Float(ext.width), 1.0 / Float(ext.height)),
                            maxUV: glassSrcMaxUV,
                            offset: 0.0,
                            uvOrigin: glassUVOrigin,
                            uvScale: glassUVScale,
                            opaqueBgRGB: scene.externalGlassBackdropOpaqueFallbackRGB
                        )
                        copyEnc.setFragmentBytes(&u, length: MemoryLayout<BlurUniformsGPU>.stride, index: 0)
                        copyEnc.setFragmentTexture(ext, index: 0)
                        copyEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                        copyEnc.endEncoding()
                        drawCalls += 1
                        activeSceneTex = dstExtScene
                    }
                }
            }
        } else {
            activeGlassMip = resources.fallbackTexture
        }

        @inline(__always)
        func clampIntPx(_ v: Float, lo: Int, hi: Int, useCeil: Bool) -> Int {
            guard v.isFinite else { return lo }
            let rounded = useCeil ? ceilf(v) : floorf(v)
            return Int(max(Float(lo), min(Float(hi), rounded)))
        }

        @inline(__always)
        func pocketBoundsPx(for pocket: ScrollEdgePocketConfig) -> (scissor: MTLScissorRect, boundsX: SIMD2<Float>, boundsY: SIMD2<Float>, hasOverlappingCutout: Bool) {
            let s = scene.scale.isFinite ? max(1.0, scene.scale) : 1.0
            switch pocket.edge {
            case .top:
                let minX = clampIntPx(pocket.leadingInsetPt * s, lo: 0, hi: pxW, useCeil: false)
                let maxX = clampIntPx((Float(scene.viewportPt.width) - pocket.trailingInsetPt) * s, lo: minX, hi: pxW, useCeil: true)
                let bandH = clampIntPx(pocket.pocketExtentPt * s, lo: 0, hi: pxH, useCeil: true)
                let hasCutout = scene.cutouts.contains { c in
                    c.rectPx.y < Float(bandH) && c.rectPx.x < Float(maxX) && (c.rectPx.x + c.rectPx.z) > Float(minX)
                }
                return (
                    MTLScissorRect(x: minX, y: 0, width: max(0, maxX - minX), height: bandH),
                    SIMD2<Float>(Float(minX), Float(maxX)),
                    SIMD2<Float>(0, Float(bandH)),
                    hasCutout
                )
            case .bottom:
                let minX = clampIntPx(pocket.leadingInsetPt * s, lo: 0, hi: pxW, useCeil: false)
                let maxX = clampIntPx((Float(scene.viewportPt.width) - pocket.trailingInsetPt) * s, lo: minX, hi: pxW, useCeil: true)
                let bandH = clampIntPx(pocket.pocketExtentPt * s, lo: 0, hi: pxH, useCeil: true)
                let minY = max(0, pxH - bandH)
                let hasCutout = scene.cutouts.contains { c in
                    (c.rectPx.y + c.rectPx.w) > Float(minY) && c.rectPx.x < Float(maxX) && (c.rectPx.x + c.rectPx.z) > Float(minX)
                }
                return (
                    MTLScissorRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, pxH - minY)),
                    SIMD2<Float>(Float(minX), Float(maxX)),
                    SIMD2<Float>(Float(minY), Float(pxH)),
                    hasCutout
                )
            case .leading:
                let minY = clampIntPx(pocket.leadingInsetPt * s, lo: 0, hi: pxH, useCeil: false)
                let maxY = clampIntPx((Float(scene.viewportPt.height) - pocket.trailingInsetPt) * s, lo: minY, hi: pxH, useCeil: true)
                let bandW = clampIntPx(pocket.pocketExtentPt * s, lo: 0, hi: pxW, useCeil: true)
                let hasCutout = scene.cutouts.contains { c in
                    c.rectPx.x < Float(bandW) && c.rectPx.y < Float(maxY) && (c.rectPx.y + c.rectPx.w) > Float(minY)
                }
                return (
                    MTLScissorRect(x: 0, y: minY, width: bandW, height: max(0, maxY - minY)),
                    SIMD2<Float>(0, Float(bandW)),
                    SIMD2<Float>(Float(minY), Float(maxY)),
                    hasCutout
                )
            case .trailing:
                let minY = clampIntPx(pocket.leadingInsetPt * s, lo: 0, hi: pxH, useCeil: false)
                let maxY = clampIntPx((Float(scene.viewportPt.height) - pocket.trailingInsetPt) * s, lo: minY, hi: pxH, useCeil: true)
                let bandW = clampIntPx(pocket.pocketExtentPt * s, lo: 0, hi: pxW, useCeil: true)
                let minX = max(0, pxW - bandW)
                let hasCutout = scene.cutouts.contains { c in
                    (c.rectPx.x + c.rectPx.z) > Float(minX) && c.rectPx.y < Float(maxY) && (c.rectPx.y + c.rectPx.w) > Float(minY)
                }
                return (
                    MTLScissorRect(x: minX, y: minY, width: max(0, pxW - minX), height: max(0, maxY - minY)),
                    SIMD2<Float>(Float(minX), Float(pxW)),
                    SIMD2<Float>(Float(minY), Float(maxY)),
                    hasCutout
                )
            }
        }

        @inline(__always)
        func makePocketUniforms(for pocket: ScrollEdgePocketConfig, boundsX: SIMD2<Float>, boundsY: SIMD2<Float>) -> ScrollEdgePocketUniformsGPU {
            let s = scene.scale
            return ScrollEdgePocketUniformsGPU(
                resolution: res,
                uvScale: uvScale,
                boundsX: boundsX,
                cutoffPt: pocket.barHeightPt * 0.72,
                maskSigmaPt: pocket.maskSigmaPt,
                backingScale: s,
                intensity: pocket.intensity,
                isLightMode: (pocket.isLightModeOverride ?? scene.isLightMode) ? 1.0 : 0.0,
                edgeFeatherPx: pocket.horizontalFeatherPt * s,
                tintColor: pocket.tintColor,
                edgeMode: Float(pocket.edge.rawValue),
                boundsY: boundsY
            )
        }

        @inline(__always)
        func encodeScrollPocketIntoSceneTex(_ pocket: ScrollEdgePocketConfig) -> (baked: Bool, scissor: MTLScissorRect) {
            let bounds = pocketBoundsPx(for: pocket)
            guard scene.needsBlurPyramid,
                  scene.externalGlassBackdropTexture == nil,
                  bounds.scissor.width > 0,
                  bounds.scissor.height > 0,
                  !bounds.hasOverlappingCutout else {
                return (false, bounds.scissor)
            }
            let pocketPass = makeLoadRenderPass(texture: sTex)
            guard let pEnc = cmdBuf.makeRenderCommandEncoder(descriptor: pocketPass) else {
                return (false, bounds.scissor)
            }
            var baked = false
            pEnc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
            pEnc.setScissorRect(bounds.scissor)
            var edgeU = makePocketUniforms(for: pocket, boundsX: bounds.boundsX, boundsY: bounds.boundsY)
            if let pocketPSO = resources.scrollEdgePocketPipeline(for: sceneFmt) {
                pEnc.setRenderPipelineState(pocketPSO)
                pEnc.setFragmentTexture(activeGlassMip, index: 0)
                // Never bind `sTex` as texture(1) while `sTex` is the active render target!
                pEnc.setFragmentTexture(resources.fallbackTexture, index: 1)
                pEnc.setFragmentBytes(&edgeU, length: MemoryLayout<ScrollEdgePocketUniformsGPU>.stride, index: 0)
                pEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                drawCalls += 1
                baked = true
            }
            pEnc.endEncoding()
            return (baked, bounds.scissor)
        }

        @inline(__always)
        func encodeScrollPocketOnDestination(enc: MTLRenderCommandEncoder, pocket: ScrollEdgePocketConfig) {
            let bounds = pocketBoundsPx(for: pocket)
            guard bounds.scissor.width > 0,
                  bounds.scissor.height > 0,
                  let pocketPSO = resources.scrollEdgePocketPipeline(for: dstFmt) else { return }
            enc.setScissorRect(bounds.scissor)
            var edgeU = makePocketUniforms(for: pocket, boundsX: bounds.boundsX, boundsY: bounds.boundsY)
            enc.setRenderPipelineState(pocketPSO)
            enc.setFragmentTexture(activeGlassMip, index: 0)
            enc.setFragmentTexture(sTex, index: 1)
            enc.setFragmentBytes(&edgeU, length: MemoryLayout<ScrollEdgePocketUniformsGPU>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: pxW, height: pxH))
            drawCalls += 1
        }

        @inline(__always)
        func layerHasGeometry(_ layerIdx: Int) -> Bool {
            guard layerIdx >= 0, layerIdx < scene.layerUI.count else { return false }
            if !scene.layerUI[layerIdx].isEmpty || !scene.layerCards[layerIdx].isEmpty { return true }
            if scene.layerGlyphs[layerIdx].contains(where: { !$0.isEmpty }) { return true }
            if scene.layerVibrantLighterGlyphs[layerIdx].contains(where: { !$0.isEmpty }) { return true }
            if scene.layerVibrantDarkerGlyphs[layerIdx].contains(where: { !$0.isEmpty }) { return true }
            return false
        }

        @inline(__always)
        func layerHasUpperGlass(_ layerIdx: Int) -> Bool {
            guard layerIdx < scene.layerUI.count else { return false }
            return !scene.layerUI[layerIdx].isEmpty
        }

        let activePockets = scene.effectiveScrollEdgePockets.filter { $0.intensity.isFinite && $0.intensity > 0.002 }
        let beforeGlassPockets = activePockets.filter { $0.placement == .beforeGlassChrome }
        let afterGlassPockets = activePockets.filter { $0.placement == .afterGlassChrome }
        let blurHaloPx: Float = 512.0
        let hasActiveStage3D = scene.stage3D.amount > 0.0001
        let hasAnyUpperGlass = hasActiveStage3D
            || layerHasUpperGlass(RenderLayer.promotedCard.rawValue)
            || layerHasUpperGlass(RenderLayer.overlay.rawValue)
            || layerHasUpperGlass(RenderLayer.menuOverlay.rawValue)
            || layerHasUpperGlass(RenderLayer.shellGlassChrome.rawValue)
            || layerHasUpperGlass(RenderLayer.shellOverlay.rawValue)
            || layerHasUpperGlass(RenderLayer.shellMenuOverlay.rawValue)

        // Pass 1.5a: Encode `.beforeGlassChrome` scroll-edge pockets FIRST against Pass 1 `activeGlassMip`
        // (Layers 0..2 only — guaranteeing before-glass pockets NEVER blur Layer 3 chrome, even when combined
        // with `.afterGlassChrome` pockets on another edge!).
        var fallbackBeforePockets: [ScrollEdgePocketConfig] = []
        var fallbackAfterPockets: [ScrollEdgePocketConfig] = []
        var needsBeforePocketBlurRefresh = false
        for pocket in beforeGlassPockets {
            let resPocket = encodeScrollPocketIntoSceneTex(pocket)
            if resPocket.baked {
                let sc = resPocket.scissor
                if !afterGlassPockets.isEmpty || hasActiveStage3D || scene.glassBandsPx.contains(where: { band in
                    band.y < Float(sc.y + sc.height) + blurHaloPx
                        && (band.y + band.w) > Float(sc.y) - blurHaloPx
                        && band.x < Float(sc.x + sc.width) + blurHaloPx
                        && (band.x + band.z) > Float(sc.x) - blurHaloPx
                }) {
                    needsBeforePocketBlurRefresh = true
                }
            } else {
                fallbackBeforePockets.append(pocket)
            }
        }
        if needsBeforePocketBlurRefresh {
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
            if refreshed.valid { blurPyramidPasses += 1 }
            activeGlassMip = refreshed.valid ? gMip : resources.fallbackTexture
        }

        // Resolve blit PSO BEFORE Pass 1.75 / Pass 2 so any pipeline failure fails cleanly.
        guard let blitPSO = resources.blitPipeline(for: dstFmt) else {
            return (drawCalls, blurPyramidPasses, false, false)
        }

        // Pass 1.75 helper (Self-Refracting Lift Lens ROI Prepass — ZERO cost & ZERO allocations when idle):
        // Captures each active lifted lens host layer's tight ROI (parent glass capsule, track, labels, ticks —
        // excluding the lifted lens itself and any fading opaque thumb) into a 64px-bucketed `.private` texture.
        // When `withOrderedGroup` slices exist on the host layer, partitions lenses by owning slice so each
        // lens refracts ONLY earlier/same-slice content and renders strictly before subsequent ordered groups.
        var hostLiftPlans: [Int: HostLiftPlan] = [:]
        var groupedLenses: [Int: [LiftLensRecord]] = [:]
        for rec in scene.liftLenses where rec.hostLayer >= RenderLayer.glassChrome.rawValue && rec.hostLayer < RenderLayer.allCases.count {
            groupedLenses[rec.hostLayer, default: []].append(rec)
        }
        var bakedGlassChromeIntoSceneTex = false

        func buildROISlicePlan(
            hostLayer: Int,
            textureSlotKey: Int,
            records: [LiftLensRecord],
            maxOrderedSliceIndex: Int?,
            priorSlicePlans: [Int: SliceLiftPlan]
        ) -> SliceLiftPlan? {
            guard let roiBlitPSO = resources.blitPipeline(for: sceneFmt), !records.isEmpty else { return nil }
            var minX = Float.greatestFiniteMagnitude
            var minY = Float.greatestFiniteMagnitude
            var maxX: Float = -Float.greatestFiniteMagnitude
            var maxY: Float = -Float.greatestFiniteMagnitude
            var snapshotSkip = Set<Int>()
            var deferredOrdered: [Int] = []
            var deferredSet = Set<Int>()
            for rec in records {
                let r = rec.roiRectPx
                guard r.x.isFinite, r.y.isFinite, r.z.isFinite, r.w.isFinite, r.z > 0, r.w > 0 else { continue }
                minX = min(minX, r.x)
                minY = min(minY, r.y)
                maxX = max(maxX, r.x + r.z)
                maxY = max(maxY, r.y + r.w)
                for idx in rec.lensUIIndices {
                    snapshotSkip.insert(idx)
                    if deferredSet.insert(idx).inserted {
                        deferredOrdered.append(idx)
                    }
                }
                for idx in rec.excludeFromSnapshotUIIndices {
                    snapshotSkip.insert(idx)
                }
            }
            guard !deferredOrdered.isEmpty,
                  minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite,
                  maxX > minX, maxY > minY else {
                return nil
            }
            deferredOrdered.sort()
            // Clamp in Float space BEFORE Int conversion so offscreen / extreme finite coordinates never trap.
            let fMinX = max(0.0, min(Float(pxW), floorf(minX)))
            let fMinY = max(0.0, min(Float(pxH), floorf(minY)))
            let fMaxX = max(0.0, min(Float(pxW), ceilf(maxX)))
            let fMaxY = max(0.0, min(Float(pxH), ceilf(maxY)))
            guard (fMaxX - fMinX) >= 2.0, (fMaxY - fMinY) >= 2.0 else { return nil }
            let roiMinX = Int(fMinX)
            let roiMinY = Int(fMinY)
            let roiMaxX = Int(fMaxX)
            let roiMaxY = Int(fMaxY)
            let roiW = roiMaxX - roiMinX
            let roiH = roiMaxY - roiMinY
            guard roiW >= 2, roiH >= 2,
                  let lensTex = ensureLensBackdropTexture(for: textureSlotKey, widthPx: roiW, heightPx: roiH, format: sceneFmt) else {
                return nil
            }
            let roiPass = makeRenderPass(texture: lensTex, clear: SIMD4<Float>(0, 0, 0, 0))
            guard let rEnc = cmdBuf.makeRenderCommandEncoder(descriptor: roiPass) else { return nil }
            rEnc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(roiW), height: Double(roiH), znear: 0, zfar: 1))
            rEnc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: roiW, height: roiH))
            // Seed ROI from `activeSceneTex` (preserving Pass 0 + any baked `.beforeGlassChrome` / Layer 3 backdrop)
            rEnc.setRenderPipelineState(roiBlitPSO)
            let srcTexW = Float(max(1, activeSceneTex.width))
            let srcTexH = Float(max(1, activeSceneTex.height))
            var roiBlitU = BlitUniformsGPU(
                uvScale: SIMD2<Float>(Float(roiW) / srcTexW, Float(roiH) / srcTexH),
                uvOrigin: SIMD2<Float>(Float(roiMinX) / srcTexW, Float(roiMinY) / srcTexH)
            )
            rEnc.setFragmentBytes(&roiBlitU, length: MemoryLayout<BlitUniformsGPU>.stride, index: 0)
            rEnc.setFragmentTexture(activeSceneTex, index: 0)
            rEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            drawCalls += 1

            let targetRectPx = SIMD4<Float>(Float(roiMinX), Float(roiMinY), Float(roiW), Float(roiH))
            var hostSkip = snapshotSkip
            for (_, pPlan) in priorSlicePlans {
                hostSkip.formUnion(pPlan.deferredLensSet)
            }
            for l in RenderLayer.glassChrome.rawValue...hostLayer {
                if l == RenderLayer.glassChrome.rawValue && bakedGlassChromeIntoSceneTex { continue }
                if l == RenderLayer.promotedCard.rawValue && scene.compositePromotedCardIntoBlurPyramid { continue }
                if l == hostLayer {
                    drawCalls += encodeLayer(
                        enc: rEnc,
                        layerIdx: l,
                        scene: scene,
                        staging: staging,
                        res: res,
                        uvScale: uvScale,
                        glassMipTex: activeGlassMip,
                        sceneTex: activeSceneTex,
                        pixelFormat: sceneFmt,
                        targetRectPx: targetRectPx,
                        skipUIIndices: hostSkip,
                        maxOrderedSliceIndex: maxOrderedSliceIndex,
                        orderedSliceLiftPlans: priorSlicePlans.isEmpty ? nil : priorSlicePlans
                    )
                } else if let prevPlan = hostLiftPlans[l] {
                    drawCalls += encodeLayer(
                        enc: rEnc,
                        layerIdx: l,
                        scene: scene,
                        staging: staging,
                        res: res,
                        uvScale: uvScale,
                        glassMipTex: activeGlassMip,
                        sceneTex: activeSceneTex,
                        pixelFormat: sceneFmt,
                        targetRectPx: targetRectPx,
                        skipUIIndices: prevPlan.allDeferredSet,
                        deferredLiftIndices: prevPlan.wholeLayerPlan?.deferredLensIndices ?? [],
                        lensBackdropTex: prevPlan.wholeLayerPlan?.lensTex,
                        lensBackdropRectPx: prevPlan.wholeLayerPlan?.backdropRectPx ?? .zero,
                        lensBackdropValidPx: prevPlan.wholeLayerPlan?.backdropValidPx ?? .zero,
                        orderedSliceLiftPlans: prevPlan.slicePlans.isEmpty ? nil : prevPlan.slicePlans
                    )
                } else {
                    drawCalls += encodeLayer(
                        enc: rEnc,
                        layerIdx: l,
                        scene: scene,
                        staging: staging,
                        res: res,
                        uvScale: uvScale,
                        glassMipTex: activeGlassMip,
                        sceneTex: activeSceneTex,
                        pixelFormat: sceneFmt,
                        targetRectPx: targetRectPx
                    )
                }
            }
            rEnc.endEncoding()
            return SliceLiftPlan(
                lensTex: lensTex,
                backdropRectPx: SIMD4<Float>(Float(roiMinX), Float(roiMinY), Float(lensTex.width), Float(lensTex.height)),
                backdropValidPx: SIMD4<Float>(Float(roiW), Float(roiH), 0, 0),
                deferredLensIndices: deferredOrdered,
                deferredLensSet: deferredSet
            )
        }

        func buildHostLiftPlan(for hostLayer: Int) {
            guard let records = groupedLenses[hostLayer], !records.isEmpty else { return }
            let orderedGroups = hostLayer < scene.layerOrderedGroups.count ? scene.layerOrderedGroups[hostLayer] : []
            if orderedGroups.isEmpty {
                if let plan = buildROISlicePlan(
                    hostLayer: hostLayer,
                    textureSlotKey: hostLayer,
                    records: records,
                    maxOrderedSliceIndex: nil,
                    priorSlicePlans: [:]
                ) {
                    hostLiftPlans[hostLayer] = HostLiftPlan(
                        wholeLayerPlan: plan,
                        slicePlans: [:],
                        allDeferredSet: plan.deferredLensSet
                    )
                }
            } else {
                var bySlice: [Int: [LiftLensRecord]] = [:]
                let fallbackSlice = orderedGroups.count - 1
                for rec in records {
                    let primaryIdx = rec.lensUIIndices.last ?? rec.lensUIIndices.first ?? -1
                    let sliceIdx = orderedGroups.firstIndex(where: { $0.uiRange.contains(primaryIdx) }) ?? fallbackSlice
                    bySlice[sliceIdx, default: []].append(rec)
                }
                var builtSlicePlans: [Int: SliceLiftPlan] = [:]
                var allDeferred = Set<Int>()
                for sliceIdx in bySlice.keys.sorted() {
                    guard let sliceRecs = bySlice[sliceIdx] else { continue }
                    let slotKey = (hostLayer + 1) * 1024 + sliceIdx
                    if let sp = buildROISlicePlan(
                        hostLayer: hostLayer,
                        textureSlotKey: slotKey,
                        records: sliceRecs,
                        maxOrderedSliceIndex: sliceIdx,
                        priorSlicePlans: builtSlicePlans
                    ) {
                        builtSlicePlans[sliceIdx] = sp
                        allDeferred.formUnion(sp.deferredLensSet)
                    }
                }
                if !builtSlicePlans.isEmpty {
                    hostLiftPlans[hostLayer] = HostLiftPlan(
                        wholeLayerPlan: nil,
                        slicePlans: builtSlicePlans,
                        allDeferredSet: allDeferred
                    )
                }
            }
        }

        // Pass 1.75a: Build Layer 3 (`.glassChrome`) lifted lens plan BEFORE Pass 1.25b so even when Layer 3
        // hosts an active lifted lens, `.afterGlassChrome` pockets still receive the complete Layer 3 bake!
        if groupedLenses[RenderLayer.glassChrome.rawValue] != nil {
            buildHostLiftPlan(for: RenderLayer.glassChrome.rawValue)
        }

        // Pass 1.25b & Pass 1.5b (`.afterGlassChrome` pockets): Bake Layer 3 (including any lifted lenses!)
        // into `sTex`, rebuild `activeGlassMip`, then bake `.afterGlassChrome` pockets into `sTex`.
        if !afterGlassPockets.isEmpty {
            if scene.needsBlurPyramid, scene.externalGlassBackdropTexture == nil {
                if layerHasGeometry(RenderLayer.glassChrome.rawValue) {
                    let l3Pass = makeLoadRenderPass(texture: sTex)
                    if let l3Enc = cmdBuf.makeRenderCommandEncoder(descriptor: l3Pass) {
                        l3Enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
                        if let l3Plan = hostLiftPlans[RenderLayer.glassChrome.rawValue] {
                            drawCalls += encodeLayer(
                                enc: l3Enc,
                                layerIdx: RenderLayer.glassChrome.rawValue,
                                scene: scene,
                                staging: staging,
                                res: res,
                                uvScale: uvScale,
                                glassMipTex: activeGlassMip,
                                // Never bind `sTex` as texture(1) while `sTex` is the active render target!
                                sceneTex: activeGlassMip,
                                pixelFormat: sceneFmt,
                                skipUIIndices: l3Plan.allDeferredSet,
                                deferredLiftIndices: l3Plan.wholeLayerPlan?.deferredLensIndices ?? [],
                                lensBackdropTex: l3Plan.wholeLayerPlan?.lensTex,
                                lensBackdropRectPx: l3Plan.wholeLayerPlan?.backdropRectPx ?? .zero,
                                lensBackdropValidPx: l3Plan.wholeLayerPlan?.backdropValidPx ?? .zero,
                                orderedSliceLiftPlans: l3Plan.slicePlans.isEmpty ? nil : l3Plan.slicePlans
                            )
                        } else {
                            drawCalls += encodeLayer(
                                enc: l3Enc,
                                layerIdx: RenderLayer.glassChrome.rawValue,
                                scene: scene,
                                staging: staging,
                                res: res,
                                uvScale: uvScale,
                                glassMipTex: activeGlassMip,
                                sceneTex: activeGlassMip,
                                pixelFormat: sceneFmt
                            )
                        }
                        l3Enc.endEncoding()
                        bakedGlassChromeIntoSceneTex = true

                        let rebuilt = encodeAppleBlurPyramid(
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
                        drawCalls += rebuilt.draws
                        if rebuilt.valid { blurPyramidPasses += 1 }
                        activeGlassMip = rebuilt.valid ? gMip : resources.fallbackTexture
                    }
                }
                var needsAfterPocketBlurRefresh = false
                for pocket in afterGlassPockets {
                    let resPocket = encodeScrollPocketIntoSceneTex(pocket)
                    if resPocket.baked {
                        if hasAnyUpperGlass {
                            let sc = resPocket.scissor
                            if hasActiveStage3D || scene.glassBandsPx.contains(where: { band in
                                band.y < Float(sc.y + sc.height) + blurHaloPx
                                    && (band.y + band.w) > Float(sc.y) - blurHaloPx
                                    && band.x < Float(sc.x + sc.width) + blurHaloPx
                                    && (band.x + band.z) > Float(sc.x) - blurHaloPx
                            }) {
                                needsAfterPocketBlurRefresh = true
                            }
                        }
                    } else {
                        fallbackAfterPockets.append(pocket)
                    }
                }
                if needsAfterPocketBlurRefresh {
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
                    if refreshed.valid { blurPyramidPasses += 1 }
                    activeGlassMip = refreshed.valid ? gMip : resources.fallbackTexture
                }
            } else {
                fallbackAfterPockets.append(contentsOf: afterGlassPockets)
            }
        }

        // Pass 1.75b: Build lifted lens plans for upper layers (`> .glassChrome`) in ascending layer order.
        for hostLayer in groupedLenses.keys.sorted() where hostLayer > RenderLayer.glassChrome.rawValue {
            buildHostLiftPlan(for: hostLayer)
        }

        @inline(__always)
        func encodeLayerWithLiftPlan(enc: MTLRenderCommandEncoder, layerIdx: Int) -> Int {
            if let plan = hostLiftPlans[layerIdx] {
                return encodeLayer(
                    enc: enc,
                    layerIdx: layerIdx,
                    scene: scene,
                    staging: staging,
                    res: res,
                    uvScale: uvScale,
                    glassMipTex: activeGlassMip,
                    sceneTex: activeSceneTex,
                    pixelFormat: dstFmt,
                    skipUIIndices: plan.allDeferredSet,
                    deferredLiftIndices: plan.wholeLayerPlan?.deferredLensIndices ?? [],
                    lensBackdropTex: plan.wholeLayerPlan?.lensTex,
                    lensBackdropRectPx: plan.wholeLayerPlan?.backdropRectPx ?? .zero,
                    lensBackdropValidPx: plan.wholeLayerPlan?.backdropValidPx ?? .zero,
                    orderedSliceLiftPlans: plan.slicePlans.isEmpty ? nil : plan.slicePlans
                )
            }
            return encodeLayer(
                enc: enc,
                layerIdx: layerIdx,
                scene: scene,
                staging: staging,
                res: res,
                uvScale: uvScale,
                glassMipTex: activeGlassMip,
                sceneTex: activeSceneTex,
                pixelFormat: dstFmt
            )
        }

        // Pass 2: Blit crisp sceneTex -> dstTex + cutouts + scrollEdgePockets (fallback) + remaining layers 3..9 + optional postGlass
        let pass2 = makeRenderPass(texture: dstTex, clear: nil)
        guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: pass2) else {
            return (drawCalls, blurPyramidPasses, false, false)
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

            // Fallback for `.beforeGlassChrome` pockets when an external backdrop or overlapping cutout prevented Pass 1.5 baking.
            for pocket in fallbackBeforePockets {
                encodeScrollPocketOnDestination(enc: enc, pocket: pocket)
            }

            // Layer 3 (.glassChrome) — skip if already baked into `sceneTex` in Pass 1.25.
            if !bakedGlassChromeIntoSceneTex {
                drawCalls += encodeLayerWithLiftPlan(enc: enc, layerIdx: RenderLayer.glassChrome.rawValue)
            }

            // Fallback for `.afterGlassChrome` pockets.
            for pocket in fallbackAfterPockets {
                encodeScrollPocketOnDestination(enc: enc, pocket: pocket)
            }

            // Layer 4 (.promotedCard; skip if already composited into Pass 0 blur pyramid)
            if !scene.compositePromotedCardIntoBlurPyramid {
                drawCalls += encodeLayerWithLiftPlan(enc: enc, layerIdx: RenderLayer.promotedCard.rawValue)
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
                    return (drawCalls, blurPyramidPasses, false, false)
                }
                encB.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(pxW), height: Double(pxH), znear: 0, zfar: 1))
                for layerIdx in 5..<RenderLayer.allCases.count {
                    drawCalls += encodeLayerWithLiftPlan(enc: encB, layerIdx: layerIdx)
                }
                encB.endEncoding()
            } else {
                for layerIdx in 5..<RenderLayer.allCases.count {
                    drawCalls += encodeLayerWithLiftPlan(enc: enc, layerIdx: layerIdx)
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

        return (drawCalls, blurPyramidPasses, true, true)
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
        copyOffset: Float = 1.0,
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
                offset: copyOffset,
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

    private struct SliceLiftPlan {
        let lensTex: MTLTexture
        let backdropRectPx: SIMD4<Float>
        let backdropValidPx: SIMD4<Float>
        let deferredLensIndices: [Int]
        let deferredLensSet: Set<Int>
    }

    private struct HostLiftPlan {
        let wholeLayerPlan: SliceLiftPlan?
        let slicePlans: [Int: SliceLiftPlan]
        let allDeferredSet: Set<Int>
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
        pixelFormat: MTLPixelFormat = .bgra8Unorm,
        targetRectPx: SIMD4<Float> = .zero,
        skipUIIndices: Set<Int>? = nil,
        deferredLiftIndices: [Int] = [],
        lensBackdropTex: MTLTexture? = nil,
        lensBackdropRectPx: SIMD4<Float> = .zero,
        lensBackdropValidPx: SIMD4<Float> = .zero,
        maxOrderedSliceIndex: Int? = nil,
        orderedSliceLiftPlans: [Int: SliceLiftPlan]? = nil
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
            stage3D1: s3d1,
            targetRectPx: targetRectPx
        )

        // 1. UI Surfaces helper (batched into contiguous solid-fast-path, vibrancy & liquidField runs)
        let uiRange = staging.uiRanges[layerIdx]
        let vibs = layerIdx < scene.layerUIVibrancy.count ? scene.layerUIVibrancy[layerIdx] : []
        let uiItems = layerIdx < scene.layerUI.count ? scene.layerUI[layerIdx] : []
        let hasMultiLiquidFields = scene.liquidFields.count > 1 && uiItems.count == uiRange.count
        let hasVibrancyRuns = vibs.count == uiRange.count && vibs.contains(where: { $0 != .none })
        let canUseSolidFastPath = scene.allowFastSolidUIPath
            && uiItems.count == uiRange.count
            && resources.hasUISolidFragment

        @inline(__always)
        func isFastSolidCandidate(_ inst: UIInstanceGPU) -> Bool {
            // Pure Mode 0 without custom material tags (`params2.y`); `evaluateMode0SolidUI` handles gradient modes 0..4
            return inst.params0.z <= 0.5 && inst.params2.y < 0.5 && inst.params1.y <= 4.5
        }

        func encodeUISlice(_ subRange: Range<Int>, activeSceneTexture: MTLTexture) {
            guard !subRange.isEmpty else { return }
            enc.setVertexBytes(&layerFrameU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
            enc.setFragmentTexture(glassMipTex, index: 0)
            enc.setFragmentTexture(activeSceneTexture, index: 1)

            // Check if the entire subRange is pure Mode 0 solid/gradient quads (common case for tables/sheets/editors -> 1 lean draw call!)
            var allSolid = canUseSolidFastPath && !hasVibrancyRuns
            var anySolid = false
            if canUseSolidFastPath {
                for idx in subRange {
                    let isSolid = isFastSolidCandidate(uiItems[idx])
                    if isSolid { anySolid = true } else { allSolid = false }
                    if anySolid && !allSolid { break }
                }
            }
            if allSolid, let solidPSO = resources.uiSolidPipeline(for: pixelFormat, vibrancy: .none) {
                enc.setRenderPipelineState(solidPSO)
                let byteOffset = (uiRange.start + subRange.lowerBound) * MemoryLayout<UIInstanceGPU>.stride
                enc.setVertexBuffer(staging.uiBuffer, offset: byteOffset, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: subRange.count)
                draws += 1
                return
            }

            if hasVibrancyRuns || hasMultiLiquidFields || anySolid {
                var activeFieldIdx = -1
                var activeVib: GlyphVibrancy? = nil
                var activeIsSolid: Bool? = nil
                var i = subRange.lowerBound
                while i < subRange.upperBound {
                    let v: GlyphVibrancy = hasVibrancyRuns ? vibs[i] : .none
                    let wantSolid: Bool = canUseSolidFastPath && isFastSolidCandidate(uiItems[i])
                    let fIdx: Int = {
                        guard !wantSolid, hasMultiLiquidFields else { return activeFieldIdx >= 0 ? activeFieldIdx : 0 }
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
                        let nextSolid: Bool = canUseSolidFastPath && isFastSolidCandidate(uiItems[j])
                        if nextSolid != wantSolid { break }
                        if !wantSolid && hasMultiLiquidFields {
                            let nextInst = uiItems[j]
                            if nextInst.params0.z > 9.5 && nextInst.params0.z < 10.5 {
                                let nextF = Int(nextInst.params2.y + 0.5)
                                let clampedNext = (nextF >= 0 && nextF < scene.liquidFields.count) ? nextF : 0
                                if clampedNext != fIdx { break }
                            }
                        }
                        j += 1
                    }
                    // Optional specialization: if solid PSO is unavailable, seamlessly fall back to general UI PSO
                    // with full fragment bindings so geometry is NEVER dropped.
                    var effectiveSolid = wantSolid
                    var resolvedPSO: MTLRenderPipelineState? = nil
                    if wantSolid, let sp = resources.uiSolidPipeline(for: pixelFormat, vibrancy: v) {
                        resolvedPSO = sp
                    } else {
                        effectiveSolid = false
                        resolvedPSO = resources.uiPipeline(for: pixelFormat, vibrancy: v)
                    }
                    guard let pso = resolvedPSO else {
                        i = j
                        continue
                    }
                    if activeVib != v || activeIsSolid != effectiveSolid {
                        enc.setRenderPipelineState(pso)
                        activeVib = v
                        activeIsSolid = effectiveSolid
                    }
                    if !effectiveSolid && activeFieldIdx != fIdx {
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

        func encodeUIRange(_ subRange: Range<Int>) {
            guard !subRange.isEmpty else { return }
            guard let skips = skipUIIndices, !skips.isEmpty else {
                encodeUISlice(subRange, activeSceneTexture: sceneTex)
                return
            }
            var runStart = subRange.lowerBound
            for idx in subRange {
                if skips.contains(idx) {
                    if idx > runStart {
                        encodeUISlice(runStart..<idx, activeSceneTexture: sceneTex)
                    }
                    runStart = idx + 1
                }
            }
            if runStart < subRange.upperBound {
                encodeUISlice(runStart..<subRange.upperBound, activeSceneTexture: sceneTex)
            }
        }

        // 2. 3D Media Cards helper (v2: bounded 8-slot multi-texture batching; v1: legacy 176-byte single-texture fallback for external ShaderLibraryOverride)
        struct CardInstanceGPUv1 {
            var rect: SIMD4<Float>
            var clipRect: SIMD4<Float>
            var uvRect: SIMD4<Float>
            var borderColor: SIMD4<Float>
            var tintColor: SIMD4<Float>
            var params0: SIMD4<Float>
            var params1: SIMD4<Float>
            var params2: SIMD4<Float>
            var params3: SIMD4<Float>
            var params4: SIMD4<Float>
            var xform: SIMD4<Float>
        }
        let cards = scene.layerCards[layerIdx]
        let cardBaseIdx = staging.cardStarts[layerIdx]
        let cardPtr = staging.cardBuffer.contents().assumingMemoryBound(to: CardInstanceGPU.self)
        let useV2CardBatching = resources.cardShaderInterfaceVersion >= 2
        func encodeCardRange(_ subRange: Range<Int>) {
            guard !subRange.isEmpty, let cardPSO = resources.cardPipeline(for: pixelFormat) else { return }
            enc.setRenderPipelineState(cardPSO)
            enc.setVertexBytes(&layerFrameU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
            let fallback = resources.fallbackTexture
            if !useV2CardBatching {
                // Chunk legacy v1 batches to <= 23 instances (23 * 176B = 4048B <= 4096B)
                // so `setVertexBytes` always succeeds with zero dynamic buffer allocations.
                let maxV1Chunk = max(1, 4096 / MemoryLayout<CardInstanceGPUv1>.stride)
                var i = subRange.lowerBound
                while i < subRange.upperBound {
                    let first = cards[i]
                    var j = i + 1
                    while j < subRange.upperBound &&
                            (j - i) < maxV1Chunk &&
                            cards[j].rgbaTexture === first.rgbaTexture &&
                            cards[j].videoYTexture === first.videoYTexture &&
                            cards[j].videoCbCrTexture === first.videoCbCrTexture {
                        j += 1
                    }
                    let legacyBatch: [CardInstanceGPUv1] = (i..<j).map { idx in
                        let c = cardPtr[cardBaseIdx + idx]
                        return CardInstanceGPUv1(
                            rect: c.rect, clipRect: c.clipRect, uvRect: c.uvRect,
                            borderColor: c.borderColor, tintColor: c.tintColor,
                            params0: c.params0, params1: c.params1, params2: c.params2,
                            params3: c.params3, params4: c.params4, xform: c.xform
                        )
                    }
                    legacyBatch.withUnsafeBytes { raw in
                        guard let base = raw.baseAddress else { return }
                        enc.setVertexBytes(base, length: raw.count, index: 0)
                        enc.setFragmentTexture(first.rgbaTexture ?? fallback, index: 0)
                        enc.setFragmentTexture(first.videoYTexture ?? fallback, index: 1)
                        enc.setFragmentTexture(first.videoCbCrTexture ?? fallback, index: 2)
                        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: legacyBatch.count)
                        draws += 1
                    }
                    i = j
                }
                return
            }
            var slotTextures: [MTLTexture?] = Array(repeating: nil, count: 8)
            var i = subRange.lowerBound
            while i < subRange.upperBound {
                let first = cards[i]
                var usedSlots = 0
                for s in 0..<8 { slotTextures[s] = fallback }
                var j = i
                while j < subRange.upperBound &&
                        cards[j].videoYTexture === first.videoYTexture &&
                        cards[j].videoCbCrTexture === first.videoCbCrTexture {
                    let tex = cards[j].rgbaTexture ?? fallback
                    var assignedSlot: Int? = nil
                    for s in 0..<usedSlots {
                        if slotTextures[s] === tex {
                            assignedSlot = s
                            break
                        }
                    }
                    if let slot = assignedSlot {
                        cardPtr[cardBaseIdx + j].texMeta.x = UInt32(slot)
                    } else if usedSlots < 8 {
                        slotTextures[usedSlots] = tex
                        cardPtr[cardBaseIdx + j].texMeta.x = UInt32(usedSlots)
                        usedSlots += 1
                    } else {
                        break
                    }
                    j += 1
                }
                let byteOffset = (cardBaseIdx + i) * MemoryLayout<CardInstanceGPU>.stride
                enc.setVertexBuffer(staging.cardBuffer, offset: byteOffset, index: 0)
                enc.setFragmentTextures(slotTextures, range: 0..<8)
                enc.setFragmentTexture(first.videoYTexture ?? fallback, index: 8)
                enc.setFragmentTexture(first.videoCbCrTexture ?? fallback, index: 9)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: j - i)
                draws += 1
                i = j
            }
        }

        // 3. Retina Glyphs & SF Symbols helper (1 instanced draw call per active atlas page + vibrancy blend mode)
        //    When `suppressDefaultGlyphPass` is true on a 3D layer, the host owns glyph rendering via `renderHooks`.
        let pageBatches = staging.glyphRanges[layerIdx]
        let allowDefaultGlyphs = !(layerUses3D && s3d.suppressDefaultGlyphPass)
        func encodeGlyphBatches(_ batches: [GlyphBatchRange]) {
            guard allowDefaultGlyphs && !batches.isEmpty else { return }

            var activeVibrancy: GlyphVibrancy? = nil
            enc.setVertexBytes(&layerFrameU, length: MemoryLayout<UIFrameUniformsGPU>.stride, index: 1)
            for batch in batches where batch.count > 0 && batch.pageIndex < atlas.pages.count {
                if activeVibrancy != batch.vibrancy {
                    guard let glyphPSO = resources.glyphPipeline(for: pixelFormat, vibrancy: batch.vibrancy) else { continue }
                    enc.setRenderPipelineState(glyphPSO)
                    activeVibrancy = batch.vibrancy
                }
                let byteOffset = batch.start * MemoryLayout<GlyphInstanceGPU>.stride
                enc.setVertexBuffer(staging.glyphBuffer, offset: byteOffset, index: 0)
                enc.setFragmentTexture(atlas.pages[batch.pageIndex], index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: batch.count)
                draws += 1
            }
        }

        func encodeDeferredLensRun(
            indices: [Int],
            tex: MTLTexture?,
            rectPx: SIMD4<Float>,
            validPx: SIMD4<Float>
        ) {
            guard !indices.isEmpty else { return }
            layerFrameU.lensBackdropRectPx = rectPx
            layerFrameU.lensBackdropValidPx = validPx
            let activeLensTex = tex ?? sceneTex
            var runStart = -1
            var runEnd = -1
            for idx in indices where idx >= 0 && idx < uiRange.count {
                if runStart < 0 {
                    runStart = idx
                    runEnd = idx + 1
                } else if idx == runEnd {
                    runEnd = idx + 1
                } else {
                    encodeUISlice(runStart..<runEnd, activeSceneTexture: activeLensTex)
                    runStart = idx
                    runEnd = idx + 1
                }
            }
            if runStart >= 0 && runEnd > runStart {
                encodeUISlice(runStart..<runEnd, activeSceneTexture: activeLensTex)
            }
            layerFrameU.lensBackdropRectPx = .zero
            layerFrameU.lensBackdropValidPx = .zero
        }

        let orderedGroups = layerIdx < scene.layerOrderedGroups.count ? scene.layerOrderedGroups[layerIdx] : []
        if orderedGroups.isEmpty {
            // Fast batched path: 0 overhead on standard layers.
            if uiRange.count > 0 { encodeUIRange(0..<uiRange.count) }
            if !cards.isEmpty { encodeCardRange(0..<cards.count) }
            encodeGlyphBatches(pageBatches)
            encodeDeferredLensRun(
                indices: deferredLiftIndices,
                tex: lensBackdropTex,
                rectPx: lensBackdropRectPx,
                validPx: lensBackdropValidPx
            )
        } else {
            // Atomic ordered-group path: each slice draws UI → Cards → Glyphs → slice-owned lifted lenses strictly in order.
            var sliceBatches: [GlyphBatchRange] = []
            sliceBatches.reserveCapacity(pageBatches.count)
            for (sliceIdx, slice) in orderedGroups.enumerated() {
                if let maxSlice = maxOrderedSliceIndex, sliceIdx > maxSlice { break }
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

                if let sp = orderedSliceLiftPlans?[sliceIdx] {
                    encodeDeferredLensRun(
                        indices: sp.deferredLensIndices,
                        tex: sp.lensTex,
                        rectPx: sp.backdropRectPx,
                        validPx: sp.backdropValidPx
                    )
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
