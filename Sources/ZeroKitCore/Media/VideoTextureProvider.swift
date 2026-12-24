import AVFoundation
import CoreVideo
import Foundation
import Metal
import QuartzCore

/// Zero-copy biplanar YCbCr (`420v`) hardware video -> Metal texture bridge using `CVMetalTextureCache`,
/// supporting both stateless `CVPixelBuffer` wrapping and multi-slot seamless `AVQueuePlayer` + `AVPlayerLooper`
/// playback with native-FPS idle frame pacing.
///
/// Important AVFoundation detail: `AVPlayerLooper` clones its `templateItem` into `looper.loopingPlayerItems`
/// and does NOT copy `AVPlayerItemVideoOutput` attachments onto the clones. Every cloned item (and any newly
/// active `player.currentItem`) receives its own `AVPlayerItemVideoOutput` so frames stream continuously
/// across seamless loops without stalling after iteration 1.
public final class VideoTextureProvider: @unchecked Sendable {
    public struct VideoFrameTextures {
        public let yTexture: MTLTexture
        public let cbCrTexture: MTLTexture
        /// Retained `CVMetalTexture` backing objects to keep alive until GPU command-buffer completion.
        public let retainedRefs: [AnyObject]
        public let width: Int
        public let height: Int
        public let firstFrameAt: CFAbsoluteTime

        public var pixelWidth: Int { width }
        public var pixelHeight: Int { height }
        public var yRef: AnyObject? { retainedRefs.first }
        public var cbCrRef: AnyObject? { retainedRefs.count > 1 ? retainedRefs[1] : nil }

        public init(
            yTexture: MTLTexture,
            cbCrTexture: MTLTexture,
            retainedRefs: [AnyObject],
            width: Int,
            height: Int,
            firstFrameAt: CFAbsoluteTime = 0
        ) {
            self.yTexture = yTexture
            self.cbCrTexture = cbCrTexture
            self.retainedRefs = retainedRefs
            self.width = width
            self.height = height
            self.firstFrameAt = firstFrameAt
        }
    }

    @MainActor
    private final class Slot {
        let id: String
        let player: AVQueuePlayer
        let looper: AVPlayerLooper
        private var outputsByItem: [ObjectIdentifier: AVPlayerItemVideoOutput] = [:]
        var latestY: CVMetalTexture?
        var latestCbCr: CVMetalTexture?
        var latestWidth: Int = 0
        var latestHeight: Int = 0
        var firstFrameAt: CFAbsoluteTime?
        var isPausedByVisibility: Bool = false
        var isPausedByOffscreen: Bool = false

        var isFailed: Bool {
            looper.status == .failed || player.currentItem?.status == .failed
        }

        var isActivelyPlaying: Bool {
            !isPausedByVisibility && !isPausedByOffscreen && !isFailed
        }

        private static let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]

        init(id: String, url: URL) {
            self.id = id
            let templateItem = AVPlayerItem(url: url)
            let queuePlayer = AVQueuePlayer()
            queuePlayer.isMuted = true
            queuePlayer.actionAtItemEnd = .advance
            queuePlayer.automaticallyWaitsToMinimizeStalling = false
            self.looper = AVPlayerLooper(player: queuePlayer, templateItem: templateItem)
            self.player = queuePlayer

            for loopItem in looper.loopingPlayerItems {
                _ = ensureOutput(for: loopItem)
            }
            if let current = queuePlayer.currentItem {
                _ = ensureOutput(for: current)
            }
        }

        @discardableResult
        func ensureOutput(for item: AVPlayerItem) -> AVPlayerItemVideoOutput {
            let key = ObjectIdentifier(item)
            if let existing = outputsByItem[key] {
                return existing
            }
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: Self.pixelBufferAttributes)
            output.suppressesPlayerRendering = true
            item.add(output)
            outputsByItem[key] = output
            return output
        }

        func activeOutput() -> AVPlayerItemVideoOutput? {
            if let current = player.currentItem {
                return ensureOutput(for: current)
            }
            if let first = looper.loopingPlayerItems.first {
                return ensureOutput(for: first)
            }
            return nil
        }

        func attachedOutputCount() -> Int {
            outputsByItem.count
        }

        func play() {
            guard isActivelyPlaying else { return }
            player.play()
        }

        func pause() {
            player.pause()
        }

        func stop() {
            player.pause()
            // Remove outputs BEFORE disableLooping() clears looper.loopingPlayerItems!
            for item in looper.loopingPlayerItems {
                if let output = outputsByItem.removeValue(forKey: ObjectIdentifier(item)) {
                    item.remove(output)
                }
            }
            if let current = player.currentItem,
               let output = outputsByItem.removeValue(forKey: ObjectIdentifier(current)) {
                current.remove(output)
            }
            outputsByItem.removeAll()
            looper.disableLooping()
            player.removeAllItems()
            latestY = nil
            latestCbCr = nil
        }
    }

    public let device: MTLDevice
    private var textureCache: CVMetalTextureCache?
    @MainActor private var slots: [String: Slot] = [:]
    @MainActor private var isWindowVisible: Bool = true
    @MainActor private var framesSinceFlush: Int = 0

    public init(device: MTLDevice) {
        self.device = device
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        self.textureCache = cache
    }

    /// Zero-copy wraps a biplanar `kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange` (`420v`)
    /// `CVPixelBuffer` directly into `.r8Unorm` (Y) and `.rg8Unorm` (CbCr) Metal textures.
    public func textures(from pixelBuffer: CVPixelBuffer) -> VideoFrameTextures? {
        guard let cache = textureCache else { return nil }
        guard CVPixelBufferGetPlaneCount(pixelBuffer) >= 2 else { return nil }

        let yW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let yH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let uvW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
        let uvH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        guard yW > 0, yH > 0, uvW > 0, uvH > 0 else { return nil }

        var cvY: CVMetalTexture?
        var cvCbCr: CVMetalTexture?
        let statusY = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, cache, pixelBuffer, nil, .r8Unorm, yW, yH, 0, &cvY
        )
        let statusUV = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, cache, pixelBuffer, nil, .rg8Unorm, uvW, uvH, 1, &cvCbCr
        )
        guard statusY == kCVReturnSuccess,
              statusUV == kCVReturnSuccess,
              let cvY,
              let cvCbCr,
              let yTex = CVMetalTextureGetTexture(cvY),
              let uvTex = CVMetalTextureGetTexture(cvCbCr) else {
            return nil
        }

        return VideoFrameTextures(
            yTexture: yTex,
            cbCrTexture: uvTex,
            retainedRefs: [cvY, cvCbCr],
            width: yW,
            height: yH
        )
    }

    public func flushCache() {
        if let cache = textureCache {
            CVMetalTextureCacheFlush(cache, 0)
        }
    }

    // MARK: - Multi-Slot Seamless Looping Playback

    @MainActor
    public var hasActivePlayingVideo: Bool {
        isWindowVisible && slots.values.contains(where: \.isActivelyPlaying)
    }

    @MainActor
    public func setSlotOffscreenPaused(_ slotKey: String, paused: Bool) {
        guard let slot = slots[slotKey], slot.isPausedByOffscreen != paused else { return }
        slot.isPausedByOffscreen = paused
        if slot.isActivelyPlaying { slot.play() } else { slot.pause() }
    }

    /// Returns `true` only when at least one active video slot has a newly decoded frame ready
    /// for `hostTime`, allowing idle video playback to pace at native 24–30 fps instead of 120 Hz.
    @MainActor
    public func hasNewVideoFrame(at hostTime: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        guard isWindowVisible else { return false }
        for slot in slots.values where slot.isActivelyPlaying {
            guard let output = slot.activeOutput() else { continue }
            let itemTime = output.itemTime(forHostTime: hostTime)
            if itemTime.isValid && output.hasNewPixelBuffer(forItemTime: itemTime) {
                return true
            }
            if slot.latestY == nil {
                return true
            }
        }
        return false
    }

    @MainActor
    public func setWindowVisible(_ visible: Bool) {
        guard isWindowVisible != visible else { return }
        isWindowVisible = visible
        for slot in slots.values {
            slot.isPausedByVisibility = !visible
            if visible { slot.play() } else { slot.pause() }
        }
    }

    @MainActor
    public func activeMediaID(for slotKey: String) -> String? {
        slots[slotKey]?.id
    }

    @MainActor
    public func attachedOutputCount(for slotKey: String) -> Int {
        slots[slotKey]?.attachedOutputCount() ?? 0
    }

    @MainActor
    public func start(slotKey: String, mediaID: String, url: URL) {
        if let existing = slots[slotKey], existing.id == mediaID {
            existing.isPausedByVisibility = !isWindowVisible
            if isWindowVisible { existing.play() }
            return
        }
        stop(slotKey: slotKey)
        let slot = Slot(id: mediaID, url: url)
        slot.isPausedByVisibility = !isWindowVisible
        slots[slotKey] = slot
        if isWindowVisible {
            slot.play()
        }
    }

    @MainActor
    public func stop(slotKey: String) {
        guard let existing = slots.removeValue(forKey: slotKey) else { return }
        existing.stop()
        if slots.isEmpty, let cache = textureCache {
            CVMetalTextureCacheFlush(cache, 0)
        }
    }

    @MainActor
    public func stopAll() {
        for slot in slots.values {
            slot.stop()
        }
        slots.removeAll()
        if let cache = textureCache {
            CVMetalTextureCacheFlush(cache, 0)
        }
    }

    /// Polls the latest hardware-decoded frame for `slotKey` at zero CPU copy cost and binds its
    /// Y and CbCr planes directly to Metal textures.
    @MainActor
    public func currentTextures(
        for slotKey: String,
        mediaID: String,
        hostTime: CFTimeInterval = CACurrentMediaTime()
    ) -> VideoFrameTextures? {
        guard let slot = slots[slotKey], slot.id == mediaID, !slot.isFailed, let cache = textureCache else {
            return nil
        }

        if let output = slot.activeOutput() {
            let itemTime = output.itemTime(forHostTime: hostTime)
            if itemTime.isValid,
               output.hasNewPixelBuffer(forItemTime: itemTime),
               let pixelBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil),
               CVPixelBufferGetPlaneCount(pixelBuffer) >= 2 {
                let yW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
                let yH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
                let uvW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
                let uvH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
                if yW > 0, yH > 0, uvW > 0, uvH > 0 {
                    var cvY: CVMetalTexture?
                    var cvCbCr: CVMetalTexture?
                    let s0 = CVMetalTextureCacheCreateTextureFromImage(
                        kCFAllocatorDefault, cache, pixelBuffer, nil,
                        .r8Unorm, yW, yH, 0, &cvY
                    )
                    let s1 = CVMetalTextureCacheCreateTextureFromImage(
                        kCFAllocatorDefault, cache, pixelBuffer, nil,
                        .rg8Unorm, uvW, uvH, 1, &cvCbCr
                    )
                    if s0 == kCVReturnSuccess, s1 == kCVReturnSuccess, let y = cvY, let uv = cvCbCr {
                        slot.latestY = y
                        slot.latestCbCr = uv
                        slot.latestWidth = yW
                        slot.latestHeight = yH
                        if slot.firstFrameAt == nil {
                            slot.firstFrameAt = CFAbsoluteTimeGetCurrent()
                        }
                        framesSinceFlush += 1
                        if framesSinceFlush >= 60 {
                            framesSinceFlush = 0
                            CVMetalTextureCacheFlush(cache, 0)
                        }
                    }
                }
            }
        }

        guard let cvY = slot.latestY,
              let cvCbCr = slot.latestCbCr,
              let yTex = CVMetalTextureGetTexture(cvY),
              let uvTex = CVMetalTextureGetTexture(cvCbCr),
              let firstAt = slot.firstFrameAt else {
            return nil
        }

        return VideoFrameTextures(
            yTexture: yTex,
            cbCrTexture: uvTex,
            retainedRefs: [cvY, cvCbCr],
            width: slot.latestWidth,
            height: slot.latestHeight,
            firstFrameAt: firstAt
        )
    }
}
