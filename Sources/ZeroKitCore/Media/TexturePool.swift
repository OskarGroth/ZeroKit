import CoreGraphics
import Foundation
import ImageIO
import IOSurface
@preconcurrency import Metal
import simd

/// Bounded asynchronous Display P3 GPU texture pool with non-blocking mipmap uploads (32 MiB hard
/// backpressure cap), true O(1) intrusive doubly-linked-list LRU eviction, failure backoff, ambient
/// color swatch extraction, memory-pressure trimming, and zero-copy `IOSurface` wrapping.
public final class TexturePool: @unchecked Sendable {
    public struct Entry: @unchecked Sendable {
        public let texture: MTLTexture
        public let width: Int
        public let height: Int
        public let byteSize: Int
        public var lastUsedTick: UInt64
        public let loadedAt: CFAbsoluteTime
        public let averageColor: SIMD4<Float>
        /// Chroma-weighted primary & secondary ambient swatches extracted during decode for GPU Aurora.
        public let ambientPrimary: SIMD3<Float>
        public let ambientSecondary: SIMD3<Float>

        public var pixelWidth: Int { width }
        public var pixelHeight: Int { height }
        public var byteCost: Int { byteSize }

        public init(
            texture: MTLTexture,
            width: Int,
            height: Int,
            byteSize: Int,
            lastUsedTick: UInt64 = 0,
            loadedAt: CFAbsoluteTime = 0,
            averageColor: SIMD4<Float> = SIMD4<Float>(0.05, 0.05, 0.07, 1.0),
            ambientPrimary: SIMD3<Float> = SIMD3<Float>(0.24, 0.42, 0.78),
            ambientSecondary: SIMD3<Float> = SIMD3<Float>(0.38, 0.28, 0.68)
        ) {
            self.texture = texture
            self.width = width
            self.height = height
            self.byteSize = byteSize
            self.lastUsedTick = lastUsedTick
            self.loadedAt = loadedAt
            self.averageColor = averageColor
            self.ambientPrimary = ambientPrimary
            self.ambientSecondary = ambientSecondary
        }

        public init(
            texture: MTLTexture,
            pixelWidth: Int,
            pixelHeight: Int,
            byteCost: Int,
            loadedAt: CFAbsoluteTime,
            averageColor: SIMD4<Float>,
            ambientPrimary: SIMD3<Float> = SIMD3<Float>(0.24, 0.42, 0.78),
            ambientSecondary: SIMD3<Float> = SIMD3<Float>(0.38, 0.28, 0.68)
        ) {
            self.init(
                texture: texture,
                width: pixelWidth,
                height: pixelHeight,
                byteSize: byteCost,
                lastUsedTick: 0,
                loadedAt: loadedAt,
                averageColor: averageColor,
                ambientPrimary: ambientPrimary,
                ambientSecondary: ambientSecondary
            )
        }
    }

    private final class LRUNode {
        let key: String
        var entry: Entry
        weak var prev: LRUNode?
        var next: LRUNode?

        init(key: String, entry: Entry) {
            self.key = key
            self.entry = entry
        }
    }

    private final class CancellationFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var _cancelled = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return _cancelled
        }

        func cancel() {
            lock.lock()
            _cancelled = true
            lock.unlock()
        }
    }

    private struct InFlightRequest {
        let cancelFlag: CancellationFlag
        let task: Task<Void, Never>?
    }

    private struct DecodedBitmap: Sendable {
        let bgra: [UInt8]
        let width: Int
        let height: Int
        let averageColor: SIMD4<Float>
        let ambientPrimary: SIMD3<Float>
        let ambientSecondary: SIMD3<Float>
    }

    private struct PendingUpload: @unchecked Sendable {
        let key: String
        let flag: CancellationFlag
        let preserveLoadedAt: Bool
        let bitmap: DecodedBitmap
        let completion: @Sendable (Entry?) -> Void
    }

    /// Non-blocking async GPU upload scheduler: batches up to `maxBatchCount` ready uploads into a
    /// single `MTLCommandBuffer` + `MTLBlitCommandEncoder` (max 1 upload command buffer in flight at
    /// a time without blocking decode worker threads, with a strict 64 MiB byte cap).
    private final class UploadScheduler: @unchecked Sendable {
        private static let maxBatchCount: Int = 16
        private let device: MTLDevice
        private let queue: MTLCommandQueue
        private let uploadQueue = DispatchQueue(label: "dev.zerokit.texture-upload", qos: .userInitiated)
        private let lock = NSLock()
        private var pending: [PendingUpload?] = []
        private var headIndex: Int = 0
        private var pendingBytes: Int = 0
        private var activeUploadBytes: Int = 0
        private var unacknowledgedBytes: Int = 0
        private let maxPendingBytes: Int = TexturePool.maxSingleUploadBytes
        private var isUploading: Bool = false
        private var isSuspended: Bool = false
        private var lastCommittedBuffer: MTLCommandBuffer?
        private var _submittedCommandBufferCount: Int = 0

        var submittedCommandBufferCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return _submittedCommandBufferCount
        }

        var pendingJobCount: Int {
            lock.lock()
            defer { lock.unlock() }
            var count = 0
            for idx in headIndex..<pending.count {
                if pending[idx] != nil { count += 1 }
            }
            return count
        }

        init(device: MTLDevice, queue: MTLCommandQueue) {
            self.device = device
            self.queue = queue
        }

        var suspended: Bool {
            lock.lock()
            defer { lock.unlock() }
            return isSuspended
        }

        func beginSuspend() -> MTLCommandBuffer? {
            lock.lock()
            isSuspended = true
            let pendingCmd = lastCommittedBuffer
            lock.unlock()
            return pendingCmd
        }

        func suspend() {
            beginSuspend()?.waitUntilScheduled()
        }

        func resume() {
            lock.lock()
            isSuspended = false
            let shouldStart = !isUploading && headIndex < pending.count && (activeUploadBytes + unacknowledgedBytes) < maxPendingBytes
            if shouldStart { isUploading = true }
            lock.unlock()
            if shouldStart {
                uploadQueue.async { [weak self] in self?.drainNext() }
            }
        }

        func cancelAll() {
            lock.lock()
            let dropped = pending.compactMap { $0 }
            pending.removeAll(keepingCapacity: false)
            headIndex = 0
            pendingBytes = 0
            isUploading = false
            lock.unlock()
            for job in dropped {
                job.flag.cancel()
                job.completion(nil)
            }
        }

        /// Atomically checks the suspension gate, commits a synchronous upload buffer while tracked as
        /// `lastCommittedBuffer`, waits for GPU completion, and returns `true` only if `.completed`.
        func commitSynchronous(_ cb: MTLCommandBuffer) -> Bool {
            lock.lock()
            if isSuspended {
                lock.unlock()
                return false
            }
            lastCommittedBuffer = cb
            cb.commit()
            lock.unlock()
            cb.waitUntilCompleted()
            lock.lock()
            if lastCommittedBuffer === cb {
                lastCommittedBuffer = nil
            }
            lock.unlock()
            return cb.status == .completed && cb.error == nil
        }

        private func makeTextureDescriptors(width: Int, height: Int) -> (staging: MTLTextureDescriptor, privateTex: MTLTextureDescriptor, mipCount: Int) {
            let mipCount = max(1, min(6, Int(floor(log2(Double(max(width, height))))) + 1))
            let stagingDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: width,
                height: height,
                mipmapped: false
            )
            stagingDesc.storageMode = device.zkCPUAccessibleTextureStorageMode
            stagingDesc.usage = [.shaderRead]

            let privateDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: width,
                height: height,
                mipmapped: mipCount > 1
            )
            privateDesc.mipmapLevelCount = mipCount
            privateDesc.storageMode = .private
            privateDesc.usage = [.shaderRead]
            return (stagingDesc, privateDesc, mipCount)
        }

        private func exactActiveBytes(for bitmap: DecodedBitmap) -> Int {
            let descs = makeTextureDescriptors(width: bitmap.width, height: bitmap.height)
            let stagingEst = max(bitmap.bgra.count, device.heapTextureSizeAndAlign(descriptor: descs.staging).size)
            let privateRaw = Int(ceil(Double(bitmap.width * bitmap.height * 4) * (descs.mipCount > 1 ? 1.34 : 1.0)))
            let privateEst = max(privateRaw, device.heapTextureSizeAndAlign(descriptor: descs.privateTex).size)
            return stagingEst + privateEst
        }

        func enqueue(_ job: PendingUpload) {
            let pendingCost = job.bitmap.bgra.count
            let activeEstimate = exactActiveBytes(for: job.bitmap)
            guard pendingCost <= maxPendingBytes, activeEstimate <= maxPendingBytes else {
                job.completion(nil)
                return
            }

            var dropped: [PendingUpload] = []
            var admitted = true
            lock.lock()
            while pendingBytes + activeUploadBytes + unacknowledgedBytes + pendingCost > maxPendingBytes && headIndex < pending.count {
                if let old = pending[headIndex] {
                    pending[headIndex] = nil
                    pendingBytes = max(0, pendingBytes - old.bitmap.bgra.count)
                    dropped.append(old)
                }
                headIndex += 1
            }
            if headIndex >= pending.count {
                pending.removeAll(keepingCapacity: true)
                headIndex = 0
                pendingBytes = 0
            } else if headIndex > 32 {
                pending.removeFirst(headIndex)
                headIndex = 0
            }
            if pendingBytes + activeUploadBytes + unacknowledgedBytes + pendingCost > maxPendingBytes {
                admitted = false
            } else {
                pending.append(job)
                pendingBytes += pendingCost
            }
            let shouldStart = admitted && !isSuspended && !isUploading && (activeUploadBytes + unacknowledgedBytes) < maxPendingBytes
            if shouldStart { isUploading = true }
            lock.unlock()

            for old in dropped { old.completion(nil) }
            if !admitted {
                job.completion(nil)
                return
            }
            if shouldStart {
                uploadQueue.async { [weak self] in self?.drainNext() }
            }
        }

        func acknowledgeCompletion(bytes: Int) {
            lock.lock()
            unacknowledgedBytes = max(0, unacknowledgedBytes - bytes)
            let shouldResume = !isSuspended && !isUploading && headIndex < pending.count && (activeUploadBytes + unacknowledgedBytes) < maxPendingBytes
            if shouldResume { isUploading = true }
            lock.unlock()
            if shouldResume {
                uploadQueue.async { [weak self] in self?.drainNext() }
            }
        }

        private func drainNext() {
            while true {
                var cancelledJobs: [PendingUpload] = []
                var evictedForHeadroom: [PendingUpload] = []
                var batch: [(job: PendingUpload, reservedEst: Int)] = []
                var batchReservedBytes = 0

                lock.lock()
                if isSuspended {
                    isUploading = false
                    lock.unlock()
                    return
                }
                while headIndex < pending.count && batch.count < Self.maxBatchCount {
                    guard let candidate = pending[headIndex] else {
                        headIndex += 1
                        continue
                    }
                    if candidate.flag.isCancelled {
                        pending[headIndex] = nil
                        headIndex += 1
                        pendingBytes = max(0, pendingBytes - candidate.bitmap.bgra.count)
                        cancelledJobs.append(candidate)
                        continue
                    }
                    let pendingCost = candidate.bitmap.bgra.count
                    let activeEst = exactActiveBytes(for: candidate.bitmap)
                    let projectedActive = activeUploadBytes + unacknowledgedBytes + batchReservedBytes + activeEst
                    if projectedActive > maxPendingBytes {
                        if batch.isEmpty {
                            isUploading = false
                            lock.unlock()
                            for c in cancelledJobs { c.completion(nil) }
                            return
                        }
                        break
                    }
                    // For 2nd+ items in the batch, avoid pulling an extra item if doing so would force
                    // eviction of remaining queued items; leave it in `pending` for the next batch instead.
                    let projectedPending = max(0, pendingBytes - pendingCost)
                    if !batch.isEmpty && (projectedPending + projectedActive > maxPendingBytes) {
                        break
                    }
                    pending[headIndex] = nil
                    headIndex += 1
                    pendingBytes = projectedPending
                    batch.append((job: candidate, reservedEst: activeEst))
                    batchReservedBytes += activeEst
                }
                if !batch.isEmpty {
                    while pendingBytes + activeUploadBytes + batchReservedBytes + unacknowledgedBytes > maxPendingBytes && headIndex < pending.count {
                        if let extra = pending[headIndex] {
                            pending[headIndex] = nil
                            pendingBytes = max(0, pendingBytes - extra.bitmap.bgra.count)
                            evictedForHeadroom.append(extra)
                        }
                        headIndex += 1
                    }
                }
                if headIndex >= pending.count {
                    pending.removeAll(keepingCapacity: true)
                    headIndex = 0
                    pendingBytes = 0
                } else if headIndex > 32 {
                    pending.removeFirst(headIndex)
                    headIndex = 0
                }
                guard !batch.isEmpty else {
                    isUploading = false
                    lock.unlock()
                    for c in cancelledJobs { c.completion(nil) }
                    for old in evictedForHeadroom { old.completion(nil) }
                    return
                }
                activeUploadBytes += batchReservedBytes
                lock.unlock()

                for c in cancelledJobs { c.completion(nil) }
                for old in evictedForHeadroom { old.completion(nil) }

                let outcome = submitBatch(batch, totalReservedBudgetBytes: batchReservedBytes)
                switch outcome {
                case .submitted, .suspendedRequeued:
                    return
                case .failed:
                    continue
                }
            }
        }

        private enum SubmitOutcome {
            case submitted
            case suspendedRequeued
            case failed
        }

        private struct PreparedBatchItem {
            let job: PendingUpload
            let staging: MTLTexture
            let privateTex: MTLTexture
            let mipCount: Int
            let privateByteCost: Int
            let actualActiveBytes: Int
        }

        private func requeueAtFrontLocked(_ jobs: [PendingUpload]) {
            guard !jobs.isEmpty else { return }
            var addedBytes = 0
            for job in jobs { addedBytes += job.bitmap.bgra.count }
            if headIndex >= jobs.count {
                for (offset, job) in jobs.enumerated() {
                    pending[headIndex - jobs.count + offset] = job
                }
                headIndex -= jobs.count
            } else {
                pending.insert(contentsOf: jobs.map { Optional($0) }, at: headIndex)
            }
            pendingBytes += addedBytes
        }

        private func submitBatch(
            _ batch: [(job: PendingUpload, reservedEst: Int)],
            totalReservedBudgetBytes: Int
        ) -> SubmitOutcome {
            var prepared: [PreparedBatchItem] = []
            prepared.reserveCapacity(batch.count)
            var failedJobs: [PendingUpload] = []

            for item in batch {
                let job = item.job
                if job.flag.isCancelled {
                    failedJobs.append(job)
                    continue
                }
                let bmp = job.bitmap
                let descs = makeTextureDescriptors(width: bmp.width, height: bmp.height)
                guard let staging = device.makeTexture(descriptor: descs.staging),
                      let privateTex = device.makeTexture(descriptor: descs.privateTex) else {
                    failedJobs.append(job)
                    continue
                }
                let estimatedPrivateBytes = Int(ceil(Double(bmp.width * bmp.height * 4) * (descs.mipCount > 1 ? 1.34 : 1.0)))
                let privateByteCost = max(estimatedPrivateBytes, privateTex.allocatedSize)
                let stagingByteCost = max(bmp.bgra.count, staging.allocatedSize)
                prepared.append(PreparedBatchItem(
                    job: job,
                    staging: staging,
                    privateTex: privateTex,
                    mipCount: descs.mipCount,
                    privateByteCost: privateByteCost,
                    actualActiveBytes: stagingByteCost + privateByteCost
                ))
            }

            if prepared.isEmpty {
                lock.lock()
                activeUploadBytes = max(0, activeUploadBytes - totalReservedBudgetBytes)
                lock.unlock()
                for job in failedJobs { job.completion(nil) }
                return .failed
            }

            var admitted: [PreparedBatchItem] = []
            admitted.reserveCapacity(prepared.count)
            var admittedActiveBytes = 0
            var evictedOverflow: [PendingUpload] = []

            lock.lock()
            let baseActive = max(0, activeUploadBytes - totalReservedBudgetBytes)
            if isSuspended {
                activeUploadBytes = baseActive
                isUploading = false
                requeueAtFrontLocked(prepared.map(\.job))
                lock.unlock()
                for job in failedJobs { job.completion(nil) }
                return .suspendedRequeued
            }

            var overflowToRequeue: [PendingUpload] = []
            for item in prepared {
                let nextActive = baseActive + unacknowledgedBytes + admittedActiveBytes + item.actualActiveBytes
                if nextActive > maxPendingBytes {
                    if admitted.isEmpty {
                        // Even the single front item's exact allocatedSize exceeds the budget: fail it.
                        failedJobs.append(item.job)
                        continue
                    }
                    overflowToRequeue.append(item.job)
                    continue
                }
                if !admitted.isEmpty && (pendingBytes + nextActive > maxPendingBytes) {
                    overflowToRequeue.append(item.job)
                    continue
                }
                admitted.append(item)
                admittedActiveBytes += item.actualActiveBytes
            }

            if !overflowToRequeue.isEmpty {
                requeueAtFrontLocked(overflowToRequeue)
            }

            if admitted.isEmpty {
                activeUploadBytes = baseActive
                lock.unlock()
                for job in failedJobs { job.completion(nil) }
                return .failed
            }

            while pendingBytes + baseActive + admittedActiveBytes + unacknowledgedBytes > maxPendingBytes && headIndex < pending.count {
                if let extra = pending[headIndex] {
                    pending[headIndex] = nil
                    pendingBytes = max(0, pendingBytes - extra.bitmap.bgra.count)
                    evictedOverflow.append(extra)
                }
                headIndex += 1
            }
            activeUploadBytes = baseActive + admittedActiveBytes
            lock.unlock()

            for job in failedJobs { job.completion(nil) }
            for old in evictedOverflow { old.completion(nil) }

            let uploadSignpost = ZeroKitSignposts.beginTextureUploadBatch(
                count: admitted.count,
                bytes: admittedActiveBytes
            )
            var uploadSubmitted = false
            defer {
                ZeroKitSignposts.endTextureUploadBatch(uploadSignpost, submitted: uploadSubmitted)
            }

            guard let cmdBuf = queue.makeCommandBuffer(),
                  let blit = cmdBuf.makeBlitCommandEncoder() else {
                lock.lock()
                activeUploadBytes = max(0, activeUploadBytes - admittedActiveBytes)
                lock.unlock()
                for item in admitted { item.job.completion(nil) }
                return .failed
            }

            for item in admitted {
                let bmp = item.job.bitmap
                item.staging.replace(
                    region: MTLRegionMake2D(0, 0, bmp.width, bmp.height),
                    mipmapLevel: 0,
                    withBytes: bmp.bgra,
                    bytesPerRow: bmp.width * 4
                )
                blit.copy(
                    from: item.staging,
                    sourceSlice: 0,
                    sourceLevel: 0,
                    sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                    sourceSize: MTLSize(width: bmp.width, height: bmp.height, depth: 1),
                    to: item.privateTex,
                    destinationSlice: 0,
                    destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
                if item.mipCount > 1 {
                    blit.generateMipmaps(for: item.privateTex)
                }
            }
            blit.endEncoding()

            struct CompletedMeta: @unchecked Sendable {
                let job: PendingUpload
                let width: Int
                let height: Int
                let privateByteCost: Int
                let averageColor: SIMD4<Float>
                let ambientPrimary: SIMD3<Float>
                let ambientSecondary: SIMD3<Float>
            }

            let metas = admitted.map { item in
                CompletedMeta(
                    job: item.job,
                    width: item.job.bitmap.width,
                    height: item.job.bitmap.height,
                    privateByteCost: item.privateByteCost,
                    averageColor: item.job.bitmap.averageColor,
                    ambientPrimary: item.job.bitmap.ambientPrimary,
                    ambientSecondary: item.job.bitmap.ambientSecondary
                )
            }
            var stagingRefs: [MTLTexture]? = admitted.map(\.staging)
            var privateRefs: [MTLTexture]? = admitted.map(\.privateTex)
            let batchActualBytes = admittedActiveBytes

            cmdBuf.addCompletedHandler { [weak self] cb in
                stagingRefs = nil
                _ = stagingRefs
                let textures = privateRefs ?? []
                privateRefs = nil
                let cmdSucceeded = (cb.status == .completed)
                var succeededPrivateBytes = 0
                var results: [(PendingUpload, Entry?)] = []
                results.reserveCapacity(metas.count)
                for idx in 0..<metas.count {
                    let meta = metas[idx]
                    let ok = cmdSucceeded && !meta.job.flag.isCancelled && idx < textures.count
                    if ok {
                        succeededPrivateBytes += meta.privateByteCost
                        results.append((
                            meta.job,
                            Entry(
                                texture: textures[idx],
                                width: meta.width,
                                height: meta.height,
                                byteSize: meta.privateByteCost,
                                loadedAt: 0,
                                averageColor: meta.averageColor,
                                ambientPrimary: meta.ambientPrimary,
                                ambientSecondary: meta.ambientSecondary
                            )
                        ))
                    } else {
                        results.append((meta.job, nil))
                    }
                }
                if let self {
                    self.lock.lock()
                    self.activeUploadBytes = max(0, self.activeUploadBytes - batchActualBytes)
                    if self.lastCommittedBuffer === cb {
                        self.lastCommittedBuffer = nil
                    }
                    self.unacknowledgedBytes += succeededPrivateBytes
                    self.lock.unlock()
                }
                for (job, entry) in results {
                    job.completion(entry)
                }
                if let self {
                    self.uploadQueue.async { [weak self] in self?.drainNext() }
                }
            }

            lock.lock()
            if isSuspended {
                activeUploadBytes = max(0, activeUploadBytes - admittedActiveBytes)
                isUploading = false
                requeueAtFrontLocked(admitted.map(\.job))
                lock.unlock()
                return .suspendedRequeued
            }
            lastCommittedBuffer = cmdBuf
            _submittedCommandBufferCount += 1
            cmdBuf.commit()
            lock.unlock()
            uploadSubmitted = true
            return .submitted
        }
    }

    /// Maximum combined staging + private mipmapped memory budget allowed for a single async GPU upload (64 MiB,
    /// comfortably accommodating 2048×2048 BGRA images with full mip chains).
    public static let maxSingleUploadBytes: Int = 64 * 1024 * 1024

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public var maxBudgetBytes: Int
    /// Invoked on the main queue whenever a newly decoded texture arrives or fails so 0Hz idle canvases wake cleanly.
    public var onTextureReady: ((String) -> Void)?
    /// Key prefixes exempt from `cancelPending(except:)` (e.g. shell-level ambient wallpaper decodes).
    public var protectedPendingPrefixes: [String] = []

    /// Marks uploads suspended without blocking and returns any in-flight upload command buffer
    /// so callers holding a higher-level lock can wait for scheduling outside the lock.
    internal func beginSuspendGPUWork() -> MTLCommandBuffer? {
        uploadScheduler.beginSuspend()
    }

    /// Suspends all new async/sync GPU texture uploads and waits for the last committed upload command buffer
    /// to be scheduled (Apple Metal background-execution requirement).
    public func suspendGPUWork() {
        uploadScheduler.suspend()
    }

    /// Resumes queued GPU texture uploads after returning to foreground.
    public func resumeGPUWork() {
        uploadScheduler.resume()
    }

    /// Returns `true` while GPU uploads are suspended for background execution.
    public var isGPUWorkSuspended: Bool {
        uploadScheduler.suspended
    }

    /// Total async GPU upload command buffers submitted by this pool (diagnostic/test telemetry).
    @_spi(ZeroKitGPU) public var submittedUploadCommandBufferCount: Int {
        uploadScheduler.submittedCommandBufferCount
    }

    /// Number of decoded bitmaps currently queued in `UploadScheduler` awaiting GPU submission.
    @_spi(ZeroKitGPU) public var pendingUploadCount: Int {
        uploadScheduler.pendingJobCount
    }

    private var entries: [String: LRUNode] = [:]
    private var lruHead: LRUNode?
    private var lruTail: LRUNode?
    private var inFlight: [String: InFlightRequest] = [:]
    private var failedAt: [String: CFAbsoluteTime] = [:]
    private static let failureBackoffSeconds: CFAbsoluteTime = 30.0
    private var currentBytes: Int = 0
    private var tick: UInt64 = 0
    private var ioSurfaceWrappers: [String: MTLTexture] = [:]
    private let lock = NSLock()
    private let decodeQueue: OperationQueue
    private let uploadScheduler: UploadScheduler
    private static let displayP3ColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    public var allocatedBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return currentBytes
    }
    public var cachedBytes: Int { allocatedBytes }

    public var textureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }
    public var cachedCount: Int { textureCount }

    public init(device: MTLDevice, commandQueue: MTLCommandQueue, maxBudgetMB: Int = 128) {
        self.device = device
        self.commandQueue = commandQueue
        self.maxBudgetBytes = max(8, maxBudgetMB) * 1024 * 1024
        self.uploadScheduler = UploadScheduler(device: device, queue: commandQueue)

        let q = OperationQueue()
        q.name = "dev.zerokit.texture-decode"
        let cpuCount = ProcessInfo.processInfo.activeProcessorCount
        #if os(macOS)
        q.maxConcurrentOperationCount = min(max(4, cpuCount - 2), 8)
        #else
        q.maxConcurrentOperationCount = min(max(4, cpuCount), 6)
        #endif
        q.qualityOfService = .userInitiated
        self.decodeQueue = q

        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let fraction = source.data.contains(.critical) ? 0.25 : 0.50
            self.trim(toFraction: fraction)
        }
        source.resume()
        self.memoryPressureSource = source
    }

    deinit {
        memoryPressureSource?.cancel()
        uploadScheduler.cancelAll()
    }

    /// True O(1) cache lookup and intrusive doubly-linked list promotion.
    public func entry(for key: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let node = entries[key] else { return nil }
        tick &+= 1
        node.entry.lastUsedTick = tick
        moveToHeadLocked(node)
        return node.entry
    }

    public func texture(forKey key: String) -> MTLTexture? {
        entry(for: key)?.texture
    }

    public func hasEntry(for key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[key] != nil
    }

    public func isLoading(for key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return inFlight[key] != nil
    }

    public var hasInFlightRequests: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !inFlight.isEmpty
    }

    public func isRecentlyFailed(for key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isRecentlyFailedLocked(for: key)
    }

    private func isRecentlyFailedLocked(for key: String) -> Bool {
        guard let ts = failedAt[key] else { return false }
        if CFAbsoluteTimeGetCurrent() - ts < Self.failureBackoffSeconds {
            return true
        }
        failedAt.removeValue(forKey: key)
        return false
    }

    /// Uploads a `CGImage` synchronously into a Display P3 mipmapped `.private` texture.
    @discardableResult
    public func uploadCGImage(_ image: CGImage, forKey key: String, generateMipmaps: Bool = true) -> MTLTexture? {
        guard !uploadScheduler.suspended else { return nil }
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }

        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: h * bytesPerRow)
        let drew = pixels.withUnsafeMutableBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: Self.displayP3ColorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                  ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return nil }

        let sampled = Self.sampleDominantAndAmbientColors(bgra: pixels, width: w, height: h)

        let stagingDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: false
        )
        stagingDesc.usage = [.shaderRead]
        stagingDesc.storageMode = device.zkCPUAccessibleTextureStorageMode
        guard let staging = device.makeTexture(descriptor: stagingDesc) else { return nil }
        staging.replace(
            region: MTLRegionMake2D(0, 0, w, h),
            mipmapLevel: 0,
            withBytes: pixels,
            bytesPerRow: bytesPerRow
        )

        let mipCount = generateMipmaps && w > 1 && h > 1
            ? max(1, min(6, Int(floor(log2(Double(max(w, h))))) + 1))
            : 1
        let privateDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: mipCount > 1
        )
        privateDesc.mipmapLevelCount = mipCount
        privateDesc.usage = [.shaderRead]
        privateDesc.storageMode = .private
        let now = CFAbsoluteTimeGetCurrent()
        guard let dst = device.makeTexture(descriptor: privateDesc),
              let cb = commandQueue.makeCommandBuffer(),
              let blit = cb.makeBlitCommandEncoder() else {
            let cost = max(w * h * 4, staging.allocatedSize)
            storeEntry(
                Entry(
                    texture: staging,
                    width: w,
                    height: h,
                    byteSize: cost,
                    loadedAt: now,
                    averageColor: sampled.average,
                    ambientPrimary: sampled.primary,
                    ambientSecondary: sampled.secondary
                ),
                forKey: key
            )
            return staging
        }
        blit.copy(
            from: staging,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: w, height: h, depth: 1),
            to: dst,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        if mipCount > 1 {
            blit.generateMipmaps(for: dst)
        }
        blit.endEncoding()
        guard uploadScheduler.commitSynchronous(cb) else {
            return nil
        }

        let baseBytes = w * h * 4
        let estimated = mipCount > 1 ? Int(ceil(Double(baseBytes) * 1.34)) : baseBytes
        let total = max(estimated, dst.allocatedSize)
        storeEntry(
            Entry(
                texture: dst,
                width: w,
                height: h,
                byteSize: total,
                loadedAt: now,
                averageColor: sampled.average,
                ambientPrimary: sampled.primary,
                ambientSecondary: sampled.secondary
            ),
            forKey: key
        )
        return dst
    }

    /// Async disk thumbnail decode via ImageIO -> Display P3 mipmapped `.private` GPU texture.
    public func requestImage(url: URL, key: String, maxPixelSize: Int = 720) {
        requestFile(key: key, url: url, maxPixelDimension: maxPixelSize)
    }

    /// Requests an async decode & non-blocking GPU mipmap upload from a file URL.
    public func requestFile(
        key: String,
        url: URL,
        maxPixelDimension: Int = 1024,
        priority: TaskPriority = .userInitiated
    ) {
        guard !key.isEmpty else { return }
        lock.lock()
        guard entries[key] == nil, inFlight[key] == nil, !isRecentlyFailedLocked(for: key) else {
            lock.unlock()
            return
        }
        let flag = CancellationFlag()
        inFlight[key] = InFlightRequest(cancelFlag: flag, task: nil)
        lock.unlock()
        scheduleDecodeAndUpload(key: key, flag: flag, preserveLoadedAt: false) {
            Self.decodeFileToBGRA(url: url, maxPixelDimension: maxPixelDimension)
        }
    }

    /// Requests an async fetch (caller-supplied URL loader) + bounded off-thread decode + non-blocking GPU upload.
    public func requestAsync(
        key: String,
        maxPixelDimension: Int = 1024,
        priority: TaskPriority = .userInitiated,
        fetch: @escaping @Sendable () async -> URL?
    ) {
        guard !key.isEmpty else { return }
        lock.lock()
        guard entries[key] == nil, inFlight[key] == nil, !isRecentlyFailedLocked(for: key) else {
            lock.unlock()
            return
        }
        let flag = CancellationFlag()
        let task = Task(priority: priority) { [weak self] in
            let url = await fetch()
            guard let self else { return }
            if flag.isCancelled || url == nil {
                if self.completeFailedFetch(key: key, flag: flag) {
                    DispatchQueue.main.async { [weak self] in self?.onTextureReady?(key) }
                }
                return
            }
            if let url {
                self.scheduleDecodeAndUpload(key: key, flag: flag, preserveLoadedAt: false) {
                    Self.decodeFileToBGRA(url: url, maxPixelDimension: maxPixelDimension)
                }
            }
        }
        inFlight[key] = InFlightRequest(cancelFlag: flag, task: task)
        lock.unlock()
    }

    private func completeFailedFetch(key: String, flag: CancellationFlag) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard inFlight[key]?.cancelFlag === flag else { return false }
        inFlight.removeValue(forKey: key)
        if !flag.isCancelled {
            failedAt[key] = CFAbsoluteTimeGetCurrent()
            return true
        }
        return false
    }

    /// Uploads an already-in-memory `CGImage` off the main thread (no-op if already cached).
    public func requestCGImage(
        key: String,
        cgImage: CGImage,
        maxPixelDimension: Int = 1024,
        priority: TaskPriority = .userInitiated
    ) {
        guard !key.isEmpty else { return }
        lock.lock()
        guard entries[key] == nil, inFlight[key] == nil, !isRecentlyFailedLocked(for: key) else {
            lock.unlock()
            return
        }
        let flag = CancellationFlag()
        inFlight[key] = InFlightRequest(cancelFlag: flag, task: nil)
        lock.unlock()
        scheduleDecodeAndUpload(key: key, flag: flag, preserveLoadedAt: false) {
            Self.renderCGImageToBGRA(cgImage, maxPixelDimension: maxPixelDimension)
        }
    }

    /// Replaces an existing cached texture in-place without stalling the main thread or resetting fade-in timestamps.
    public func updateCGImage(
        key: String,
        cgImage: CGImage,
        maxPixelDimension: Int = 320
    ) {
        guard !key.isEmpty else { return }
        lock.lock()
        guard inFlight[key] == nil else {
            lock.unlock()
            return
        }
        failedAt.removeValue(forKey: key)
        let flag = CancellationFlag()
        inFlight[key] = InFlightRequest(cancelFlag: flag, task: nil)
        lock.unlock()
        scheduleDecodeAndUpload(key: key, flag: flag, preserveLoadedAt: true) {
            Self.renderCGImageToBGRA(cgImage, maxPixelDimension: maxPixelDimension)
        }
    }

    /// Zero-copy `IOSurface` -> `MTLTexture` binding (zero CPU readback).
    public func wrapIOSurface(_ surface: IOSurfaceRef, pixelFormat: MTLPixelFormat = .bgra8Unorm) -> MTLTexture? {
        let w = IOSurfaceGetWidth(surface)
        let h = IOSurfaceGetHeight(surface)
        guard w > 0, h > 0 else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: w,
            height: h,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = device.zkCPUAccessibleTextureStorageMode
        return device.makeTexture(descriptor: desc, iosurface: surface, plane: 0)
    }

    /// Keyed zero-copy `IOSurface` -> `MTLTexture` binding for live interactive scenes.
    public func wrapIOSurface(_ surface: IOSurfaceRef, key: String, pixelFormat: MTLPixelFormat = .bgra8Unorm) -> MTLTexture? {
        guard let tex = wrapIOSurface(surface, pixelFormat: pixelFormat) else { return nil }
        lock.lock()
        ioSurfaceWrappers[key] = tex
        lock.unlock()
        return tex
    }

    public func liveSurfaceTexture(for key: String) -> MTLTexture? {
        lock.lock()
        defer { lock.unlock() }
        return ioSurfaceWrappers[key]
    }

    public func clearLiveSurface(for key: String) {
        lock.lock()
        ioSurfaceWrappers.removeValue(forKey: key)
        lock.unlock()
    }

    public func invalidate(key: String) {
        var taskToCancel: Task<Void, Never>?
        lock.lock()
        if let req = inFlight.removeValue(forKey: key) {
            req.cancelFlag.cancel()
            taskToCancel = req.task
        }
        if let removed = entries.removeValue(forKey: key) {
            unlinkLocked(removed)
            currentBytes = max(0, currentBytes - removed.entry.byteSize)
        }
        failedAt.removeValue(forKey: key)
        lock.unlock()
        taskToCancel?.cancel()
    }

    /// Cancels offscreen in-flight decodes so rapid scrolling prioritizes currently visible items.
    public func cancelPending(except activeKeys: Set<String>, protectedPrefixes: [String]? = nil) {
        var tasksToCancel: [Task<Void, Never>] = []
        lock.lock()
        let prefixes = protectedPrefixes ?? protectedPendingPrefixes
        for (key, req) in inFlight where !activeKeys.contains(key) {
            if prefixes.contains(where: { key.hasPrefix($0) }) { continue }
            req.cancelFlag.cancel()
            if let t = req.task { tasksToCancel.append(t) }
            inFlight.removeValue(forKey: key)
        }
        lock.unlock()
        for t in tasksToCancel { t.cancel() }
    }

    public func trim(toFraction fraction: Double) {
        lock.lock()
        defer { lock.unlock() }
        let target = Int(Double(maxBudgetBytes) * max(0.0, min(1.0, fraction)))
        evictLocked(untilBelow: target)
    }

    public func removeAll() {
        evictAll()
    }

    public func evictAll() {
        var tasksToCancel: [Task<Void, Never>] = []
        lock.lock()
        for req in inFlight.values {
            req.cancelFlag.cancel()
            if let t = req.task { tasksToCancel.append(t) }
        }
        inFlight.removeAll()
        var cursor = lruHead
        while let node = cursor {
            let next = node.next
            node.prev = nil
            node.next = nil
            cursor = next
        }
        entries.removeAll(keepingCapacity: true)
        lruHead = nil
        lruTail = nil
        ioSurfaceWrappers.removeAll()
        failedAt.removeAll()
        currentBytes = 0
        lock.unlock()
        for t in tasksToCancel { t.cancel() }
    }

    // MARK: - Internal Bounded Decode + Non-Blocking GPU Blit

    private func scheduleDecodeAndUpload(
        key: String,
        flag: CancellationFlag,
        preserveLoadedAt: Bool,
        produceBitmap: @escaping @Sendable () -> DecodedBitmap?
    ) {
        decodeQueue.addOperation { [weak self] in
            autoreleasepool {
                guard let self else { return }
                let scheduler = self.uploadScheduler
                guard !flag.isCancelled else {
                    self.lock.lock()
                    if self.inFlight[key]?.cancelFlag === flag {
                        self.inFlight.removeValue(forKey: key)
                    }
                    self.lock.unlock()
                    return
                }

                let bitmap = produceBitmap()
                guard !flag.isCancelled, let bmp = bitmap else {
                    var notifyFailure = false
                    self.lock.lock()
                    if self.inFlight[key]?.cancelFlag === flag {
                        self.inFlight.removeValue(forKey: key)
                        if !flag.isCancelled {
                            self.failedAt[key] = CFAbsoluteTimeGetCurrent()
                            notifyFailure = true
                        }
                    }
                    self.lock.unlock()
                    if notifyFailure {
                        DispatchQueue.main.async { [weak self] in self?.onTextureReady?(key) }
                    }
                    return
                }

                scheduler.enqueue(PendingUpload(
                    key: key,
                    flag: flag,
                    preserveLoadedAt: preserveLoadedAt,
                    bitmap: bmp,
                    completion: { [weak self, weak scheduler] uploaded in
                        let ackBytes = uploaded?.byteSize ?? 0
                        DispatchQueue.main.async { [weak self, weak scheduler] in
                            defer {
                                if ackBytes > 0 {
                                    scheduler?.acknowledgeCompletion(bytes: ackBytes)
                                }
                            }
                            guard let self else { return }
                            var shouldNotify = false
                            self.lock.lock()
                            let matchesInFlight = (self.inFlight[key]?.cancelFlag === flag)
                            if matchesInFlight {
                                self.inFlight.removeValue(forKey: key)
                            }
                            if !flag.isCancelled, let uploaded {
                                let loadedAt = preserveLoadedAt ? (self.entries[key]?.entry.loadedAt ?? 0) : CFAbsoluteTimeGetCurrent()
                                let finalEntry = Entry(
                                    texture: uploaded.texture,
                                    width: uploaded.width,
                                    height: uploaded.height,
                                    byteSize: uploaded.byteSize,
                                    loadedAt: loadedAt,
                                    averageColor: uploaded.averageColor,
                                    ambientPrimary: uploaded.ambientPrimary,
                                    ambientSecondary: uploaded.ambientSecondary
                                )
                                self.failedAt.removeValue(forKey: key)
                                self.storeEntryLocked(finalEntry, forKey: key)
                                shouldNotify = true
                            } else if !flag.isCancelled && matchesInFlight {
                                // Non-cancelled GPU upload failure: enter backoff and notify listeners
                                // so placeholders/idle canvases wake cleanly instead of stranding or thrashing.
                                self.failedAt[key] = CFAbsoluteTimeGetCurrent()
                                shouldNotify = true
                            }
                            self.lock.unlock()
                            if shouldNotify {
                                self.onTextureReady?(key)
                            }
                        }
                    }
                ))
            }
        }
    }

    private func insertAtHeadLocked(_ node: LRUNode) {
        node.prev = nil
        node.next = lruHead
        lruHead?.prev = node
        lruHead = node
        if lruTail == nil {
            lruTail = node
        }
    }

    private func unlinkLocked(_ node: LRUNode) {
        let p = node.prev
        let n = node.next
        if let p { p.next = n } else { lruHead = n }
        if let n { n.prev = p } else { lruTail = p }
        node.prev = nil
        node.next = nil
    }

    private func moveToHeadLocked(_ node: LRUNode) {
        guard lruHead !== node else { return }
        unlinkLocked(node)
        insertAtHeadLocked(node)
    }

    private func storeEntry(_ entry: Entry, forKey key: String) {
        lock.lock()
        storeEntryLocked(entry, forKey: key)
        lock.unlock()
    }

    private func storeEntryLocked(_ entry: Entry, forKey key: String) {
        var nextEntry = entry
        tick &+= 1
        nextEntry.lastUsedTick = tick
        if let existing = entries[key] {
            currentBytes = max(0, currentBytes - existing.entry.byteSize)
            existing.entry = nextEntry
            moveToHeadLocked(existing)
        } else {
            let node = LRUNode(key: key, entry: nextEntry)
            entries[key] = node
            insertAtHeadLocked(node)
        }
        currentBytes += nextEntry.byteSize
        if currentBytes > maxBudgetBytes {
            evictLocked(untilBelow: maxBudgetBytes, preserving: key)
        }
    }

    /// True O(1)-per-eviction LRU pop from tail (zero sorting, zero temporary array allocations).
    private func evictLocked(untilBelow targetBytes: Int, preserving protectedKey: String? = nil) {
        var cursor = lruTail
        while currentBytes > targetBytes, let victim = cursor {
            cursor = victim.prev
            if victim.key == protectedKey { continue }
            unlinkLocked(victim)
            entries.removeValue(forKey: victim.key)
            currentBytes = max(0, currentBytes - victim.entry.byteSize)
        }
    }

    private static func decodeFileToBGRA(url: URL, maxPixelDimension: Int) -> DecodedBitmap? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelDimension)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        return renderCGImageToBGRA(cgImage, maxPixelDimension: maxPixelDimension)
    }

    private static func renderCGImageToBGRA(_ cgImage: CGImage, maxPixelDimension: Int) -> DecodedBitmap? {
        let srcW = cgImage.width
        let srcH = cgImage.height
        guard srcW > 0, srcH > 0 else { return nil }

        let maxDim = max(64, maxPixelDimension)
        let scale = min(1.0, Double(maxDim) / Double(max(srcW, srcH)))
        let dstW = max(1, Int((Double(srcW) * scale).rounded()))
        let dstH = max(1, Int((Double(srcH) * scale).rounded()))

        let bytesPerRow = dstW * 4
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * dstH)
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        let rendered = bgra.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: dstW,
                      height: dstH,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: displayP3ColorSpace,
                      bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
            return true
        }
        guard rendered else { return nil }

        let sampled = sampleDominantAndAmbientColors(bgra: bgra, width: dstW, height: dstH)
        return DecodedBitmap(
            bgra: bgra,
            width: dstW,
            height: dstH,
            averageColor: sampled.average,
            ambientPrimary: sampled.primary,
            ambientSecondary: sampled.secondary
        )
    }

    private static func normalizeAmbientSwatch(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        let maxC = max(rgb.x, max(rgb.y, rgb.z))
        let minC = min(rgb.x, min(rgb.y, rgb.z))
        let chroma = maxC - minC
        if chroma < 0.035 {
            return SIMD3<Float>(0.36, 0.40, 0.48)
        }
        let luma = max(0.001, 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z)
        let targetLuma: Float = max(0.42, min(0.62, luma * 0.55 + 0.28))
        var scaled = rgb * (targetLuma / luma)
        let newLuma = 0.2126 * scaled.x + 0.7152 * scaled.y + 0.0722 * scaled.z
        scaled = SIMD3<Float>(repeating: newLuma) + (scaled - SIMD3<Float>(repeating: newLuma)) * 1.18
        return simd_clamp(scaled, SIMD3<Float>(repeating: 0.06), SIMD3<Float>(repeating: 0.96))
    }

    private static func sampleDominantAndAmbientColors(
        bgra: [UInt8],
        width: Int,
        height: Int
    ) -> (average: SIMD4<Float>, primary: SIMD3<Float>, secondary: SIMD3<Float>) {
        let stepX = max(1, width / 16)
        let stepY = max(1, height / 16)
        let halfW = max(1, width / 2)
        var sumR: Float = 0
        var sumG: Float = 0
        var sumB: Float = 0
        var count: Float = 0

        var leftSum = SIMD3<Float>.zero
        var leftW: Float = 0
        var rightSum = SIMD3<Float>.zero
        var rightW: Float = 0

        var y = 0
        while y < height {
            var x = 0
            while x < width {
                let idx = (y * width + x) * 4
                if idx + 2 < bgra.count {
                    let b = Float(bgra[idx]) / 255.0
                    let g = Float(bgra[idx + 1]) / 255.0
                    let r = Float(bgra[idx + 2]) / 255.0
                    sumB += b
                    sumG += g
                    sumR += r
                    count += 1

                    let maxC = max(r, max(g, b))
                    let minC = min(r, min(g, b))
                    let chroma = maxC - minC
                    let w: Float = 0.06 + chroma * chroma * 4.0
                    let rgb = SIMD3<Float>(r, g, b)
                    if x < halfW {
                        leftSum += rgb * w
                        leftW += w
                    } else {
                        rightSum += rgb * w
                        rightW += w
                    }
                }
                x += stepX
            }
            y += stepY
        }
        guard count > 0 else {
            let fallback = SIMD3<Float>(0.24, 0.42, 0.78)
            return (SIMD4<Float>(0.05, 0.05, 0.07, 1.0), fallback, SIMD3<Float>(0.42, 0.28, 0.68))
        }
        let r = (sumR / count) * 0.28 + 0.025
        let g = (sumG / count) * 0.28 + 0.025
        let b = (sumB / count) * 0.28 + 0.032
        let avg = SIMD4<Float>(r, g, b, 1.0)

        let totalW = leftW + rightW
        let totalRGB = totalW > 0 ? (leftSum + rightSum) / totalW : SIMD3<Float>(sumR / count, sumG / count, sumB / count)
        let leftRGB = leftW > 0 ? leftSum / leftW : totalRGB
        let rightRGB = rightW > 0 ? rightSum / rightW : totalRGB

        let primary = normalizeAmbientSwatch(leftRGB * 0.65 + totalRGB * 0.35)
        let secondary = normalizeAmbientSwatch(rightRGB * 0.75 + totalRGB * 0.25)
        return (avg, primary, secondary)
    }
}
