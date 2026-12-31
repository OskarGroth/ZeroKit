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
    private final class WeakItemBox {
        weak var item: AVPlayerItem?
        init(_ item: AVPlayerItem) { self.item = item }
    }

    @MainActor
    private final class Slot {
        let id: String
        let player: AVPlayer
        let looper: AVPlayerLooper?
        let ownsPlayback: Bool
        let isLooping: Bool
        let isMuted: Bool
        var suppressesPlayerRendering: Bool
        private var externalItem: AVPlayerItem?
        private var outputsByItem: [ObjectIdentifier: AVPlayerItemVideoOutput] = [:]
        private var attachedItems: [ObjectIdentifier: WeakItemBox] = [:]
        private nonisolated(unsafe) var endObserver: NSObjectProtocol?
        var latestY: CVMetalTexture?
        var latestCbCr: CVMetalTexture?
        var latestWidth: Int = 0
        var latestHeight: Int = 0
        var firstFrameAt: CFAbsoluteTime?
        var isPausedByVisibility: Bool = false
        var isPausedByOffscreen: Bool = false
        private var wantsPlayback: Bool = false
        private var needsRewindOnResume: Bool = false
        private var rewindSnapshotTime: CMTime? = nil
        private var rewindSnapshotItem: WeakItemBox? = nil
        private var isRewindSeekInFlight: Bool = false
        private var seekGeneration: UInt64 = 0

        var isFailed: Bool {
            if let looper, looper.status == .failed { return true }
            if let current = player.currentItem {
                return current.status == .failed
            }
            return externalItem?.status == .failed
        }

        var isActivelyPlaying: Bool {
            guard !isPausedByVisibility && !isPausedByOffscreen && !isFailed else { return false }
            return player.timeControlStatus != .paused
        }

        private static let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]

        init(id: String, url: URL, loop: Bool = true, isMuted: Bool = true) {
            self.id = id
            self.ownsPlayback = true
            self.isLooping = loop
            self.isMuted = isMuted
            self.suppressesPlayerRendering = true
            let isRemote = !url.isFileURL
            let templateItem = AVPlayerItem(url: url)
            if loop && !isRemote {
                // Local file URLs use AVQueuePlayer + AVPlayerLooper for true gapless looping.
                let queuePlayer = AVQueuePlayer()
                queuePlayer.isMuted = isMuted
                queuePlayer.actionAtItemEnd = .advance
                queuePlayer.automaticallyWaitsToMinimizeStalling = false
                let looper = AVPlayerLooper(player: queuePlayer, templateItem: templateItem)
                self.looper = looper
                self.player = queuePlayer
                for loopItem in looper.loopingPlayerItems {
                    _ = ensureOutput(for: loopItem)
                }
                if let current = queuePlayer.currentItem {
                    _ = ensureOutput(for: current)
                }
            } else {
                // Remote/HLS streams (and non-looping items) use a single AVPlayer; AVPlayerLooper
                // clones items and stalls/fails on HLS/network streams.
                let singlePlayer = AVPlayer(playerItem: templateItem)
                singlePlayer.isMuted = isMuted
                singlePlayer.actionAtItemEnd = loop ? .none : .pause
                singlePlayer.automaticallyWaitsToMinimizeStalling = isRemote
                self.looper = nil
                self.player = singlePlayer
                self.externalItem = templateItem
                _ = ensureOutput(for: templateItem)
                if loop {
                    self.endObserver = NotificationCenter.default.addObserver(
                        forName: .AVPlayerItemDidPlayToEndTime,
                        object: templateItem,
                        queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated {
                            self?.handleRemoteItemDidPlayToEnd()
                        }
                    }
                }
            }
        }

        private func rewindTargetTime(for item: AVPlayerItem?) -> CMTime? {
            guard let item else { return nil }
            for value in item.seekableTimeRanges {
                let range = value.timeRangeValue
                guard range.start.isValid, !range.start.isIndefinite,
                      range.duration.isValid, !range.duration.isIndefinite,
                      CMTimeGetSeconds(range.duration) > 0 else { continue }
                return CMTimeCompare(range.start, .zero) >= 0 ? range.start : .zero
            }
            let duration = item.duration
            if duration.isValid && !duration.isIndefinite && CMTimeGetSeconds(duration) > 0 {
                return .zero
            }
            return nil
        }

        private func markNeedsRewindOnResume() {
            needsRewindOnResume = true
            let cur = player.currentTime()
            rewindSnapshotTime = (cur.isValid && !cur.isIndefinite) ? cur : nil
            rewindSnapshotItem = player.currentItem.map(WeakItemBox.init)
        }

        private func clearDeferredRewind() {
            needsRewindOnResume = false
            rewindSnapshotTime = nil
            rewindSnapshotItem = nil
        }

        private func callerMovedAwayFromRewindPosition() -> Bool {
            if let snapItem = rewindSnapshotItem?.item,
               let curItem = player.currentItem,
               snapItem !== curItem {
                return true
            }
            if let snap = rewindSnapshotTime {
                let cur = player.currentTime()
                if cur.isValid && !cur.isIndefinite && CMTimeCompare(cur, snap) != 0 {
                    return true
                }
            }
            return false
        }

        private func handleRemoteItemDidPlayToEnd() {
            guard ownsPlayback, isLooping, !isFailed else { return }
            if isPausedByVisibility || isPausedByOffscreen {
                markNeedsRewindOnResume()
                return
            }
            let currentlyPlaying = (player.timeControlStatus != .paused)
            wantsPlayback = currentlyPlaying
            guard currentlyPlaying else {
                markNeedsRewindOnResume()
                return
            }
            guard let target = rewindTargetTime(for: player.currentItem) else { return }
            rewindAndResumeIfIntended(to: target)
        }

        private func rewindAndResumeIfIntended(to target: CMTime) {
            clearDeferredRewind()
            isRewindSeekInFlight = true
            seekGeneration &+= 1
            let expectedGen = seekGeneration
            player.seek(to: target) { [weak self] finished in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.seekGeneration == expectedGen else { return }
                    self.isRewindSeekInFlight = false
                    // If `finished == false` while `seekGeneration` still matches, a caller-initiated seek
                    // superseded this loop rewind — do not set `needsRewindOnResume` and overwrite their position.
                    guard finished else { return }
                    guard self.ownsPlayback,
                          self.wantsPlayback,
                          !self.isPausedByVisibility,
                          !self.isPausedByOffscreen,
                          !self.isFailed,
                          self.player.timeControlStatus != .paused else { return }
                    self.player.play()
                }
            }
        }

        deinit {
            if let obs = endObserver {
                NotificationCenter.default.removeObserver(obs)
                endObserver = nil
            }
        }

        init(id: String, externalPlayer: AVPlayer, item: AVPlayerItem, suppressesPlayerRendering: Bool = true) {
            self.id = id
            self.ownsPlayback = false
            self.isLooping = false
            self.isMuted = externalPlayer.isMuted
            self.suppressesPlayerRendering = suppressesPlayerRendering
            self.player = externalPlayer
            self.looper = nil
            self.externalItem = item
            _ = ensureOutput(for: item, suppressesPlayerRendering: suppressesPlayerRendering)
        }

        func updateExternalItem(_ item: AVPlayerItem, suppressesPlayerRendering: Bool) {
            self.externalItem = item
            self.suppressesPlayerRendering = suppressesPlayerRendering
            _ = ensureOutput(for: item, suppressesPlayerRendering: suppressesPlayerRendering)
        }

        @discardableResult
        func ensureOutput(for item: AVPlayerItem, suppressesPlayerRendering: Bool? = nil) -> AVPlayerItemVideoOutput {
            let suppress = suppressesPlayerRendering ?? self.suppressesPlayerRendering
            let key = ObjectIdentifier(item)
            if let existing = outputsByItem[key], attachedItems[key]?.item === item {
                existing.suppressesPlayerRendering = suppress
                return existing
            }
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: Self.pixelBufferAttributes)
            output.suppressesPlayerRendering = suppress
            item.add(output)
            outputsByItem[key] = output
            attachedItems[key] = WeakItemBox(item)
            return output
        }

        func activeOutput() -> AVPlayerItemVideoOutput? {
            if let current = player.currentItem {
                return ensureOutput(for: current)
            }
            if let externalItem {
                return ensureOutput(for: externalItem)
            }
            if let first = looper?.loopingPlayerItems.first {
                return ensureOutput(for: first)
            }
            return nil
        }

        func attachedOutputCount() -> Int {
            outputsByItem.count
        }

        func play() {
            guard ownsPlayback else { return }
            wantsPlayback = true
            guard !isPausedByVisibility, !isPausedByOffscreen, !isFailed else { return }
            if needsRewindOnResume {
                if callerMovedAwayFromRewindPosition() {
                    clearDeferredRewind()
                } else if let target = rewindTargetTime(for: player.currentItem) {
                    player.play()
                    rewindAndResumeIfIntended(to: target)
                    return
                } else {
                    clearDeferredRewind()
                }
            }
            player.play()
        }

        func suspendForHostState() {
            guard ownsPlayback else { return }
            // Reconcile direct caller `player.play()` / `player.pause()` only on the first active host
            // suspension so overlapping offscreen + visibility suspends never clobber playback intent.
            if !isPausedByVisibility && !isPausedByOffscreen {
                wantsPlayback = (player.timeControlStatus != .paused)
            }
            if isRewindSeekInFlight {
                isRewindSeekInFlight = false
                if wantsPlayback && !isFailed {
                    markNeedsRewindOnResume()
                }
            }
            seekGeneration &+= 1
            player.pause()
        }

        func resumeIfIntended() {
            guard ownsPlayback, wantsPlayback else { return }
            play()
        }

        func pause(clearPlaybackIntent: Bool = true) {
            guard ownsPlayback else { return }
            if clearPlaybackIntent {
                wantsPlayback = false
            }
            isRewindSeekInFlight = false
            seekGeneration &+= 1
            player.pause()
        }

        func stop() {
            wantsPlayback = false
            clearDeferredRewind()
            isRewindSeekInFlight = false
            seekGeneration &+= 1
            if let obs = endObserver {
                NotificationCenter.default.removeObserver(obs)
                endObserver = nil
            }
            if ownsPlayback {
                player.pause()
            }
            // Remove outputs from EVERY item we ever attached to BEFORE disabling looper.
            for (key, output) in outputsByItem {
                if let item = attachedItems[key]?.item {
                    item.remove(output)
                }
            }
            if let looper {
                for item in looper.loopingPlayerItems {
                    if let output = outputsByItem.removeValue(forKey: ObjectIdentifier(item)) {
                        item.remove(output)
                    }
                }
            }
            if let ext = externalItem,
               let output = outputsByItem.removeValue(forKey: ObjectIdentifier(ext)) {
                ext.remove(output)
            }
            if let current = player.currentItem,
               let output = outputsByItem.removeValue(forKey: ObjectIdentifier(current)) {
                current.remove(output)
            }
            outputsByItem.removeAll()
            attachedItems.removeAll()
            looper?.disableLooping()
            if ownsPlayback, let q = player as? AVQueuePlayer {
                q.removeAllItems()
            } else if ownsPlayback {
                player.replaceCurrentItem(with: nil)
            }
            externalItem = nil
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
        if paused {
            slot.suspendForHostState()
            slot.isPausedByOffscreen = true
        } else {
            slot.isPausedByOffscreen = false
            slot.resumeIfIntended()
        }
    }

    /// Returns `true` only when at least one active video slot has a newly decoded frame ready
    /// for `hostTime`, allowing idle video playback to pace at native 24–30 fps instead of 120 Hz.
    @MainActor
    public func hasNewVideoFrame(at hostTime: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        guard isWindowVisible else { return false }
        for slot in slots.values where !slot.isPausedByVisibility && !slot.isPausedByOffscreen && !slot.isFailed {
            guard let output = slot.activeOutput() else { continue }
            let itemTime = output.itemTime(forHostTime: hostTime)
            if itemTime.isValid && !itemTime.isIndefinite && output.hasNewPixelBuffer(forItemTime: itemTime) {
                return true
            }
            let curTime = slot.player.currentTime()
            if curTime.isValid && !curTime.isIndefinite && output.hasNewPixelBuffer(forItemTime: curTime) {
                return true
            }
            if slot.latestY == nil && slot.isActivelyPlaying {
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
            if visible {
                slot.isPausedByVisibility = false
                slot.resumeIfIntended()
            } else {
                slot.suspendForHostState()
                slot.isPausedByVisibility = true
            }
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

    /// Returns the underlying `AVPlayer` for `slotKey` (for volume/mute/time observation or seeking).
    /// To pause or resume owned slots deterministically across window-visibility and offscreen suspension cycles,
    /// prefer `pause(slotKey:)` and `resume(slotKey:)`.
    @MainActor
    public func player(for slotKey: String) -> AVPlayer? {
        slots[slotKey]?.player
    }

    /// Explicitly pauses an owned slot and clears its saved playback intent, even if the slot is currently
    /// suspended by window visibility or offscreen state.
    @MainActor
    public func pause(slotKey: String) {
        slots[slotKey]?.pause(clearPlaybackIntent: true)
    }

    /// Explicitly marks an owned slot as intending to play, resuming immediately when visible & onscreen
    /// or automatically once host suspension clears.
    @MainActor
    public func resume(slotKey: String) {
        slots[slotKey]?.play()
    }

    @MainActor
    public func start(slotKey: String, mediaID: String, url: URL, loop: Bool = true, isMuted: Bool = true) {
        if let existing = slots[slotKey],
           existing.id == mediaID,
           existing.ownsPlayback,
           existing.isLooping == loop,
           existing.isMuted == isMuted {
            existing.isPausedByVisibility = !isWindowVisible
            existing.play()
            return
        }
        stop(slotKey: slotKey)
        let slot = Slot(id: mediaID, url: url, loop: loop, isMuted: isMuted)
        slot.isPausedByVisibility = !isWindowVisible
        slots[slotKey] = slot
        slot.play()
    }

    /// Attaches a zero-copy `420v` NV12 `AVPlayerItemVideoOutput` directly onto a caller-owned `AVPlayer` and
    /// `AVPlayerItem` so interactive / seekable / audio-enabled video pages render straight into Metal with zero
    /// `AVPlayerLayer` subviews and without fighting caller playback controls.
    @MainActor
    public func attachExternal(
        slotKey: String,
        mediaID: String,
        player: AVPlayer,
        item: AVPlayerItem,
        suppressesPlayerRendering: Bool = true
    ) {
        if let existing = slots[slotKey], existing.id == mediaID, !existing.ownsPlayback, existing.player === player {
            existing.updateExternalItem(item, suppressesPlayerRendering: suppressesPlayerRendering)
            return
        }
        stop(slotKey: slotKey)
        let slot = Slot(id: mediaID, externalPlayer: player, item: item, suppressesPlayerRendering: suppressesPlayerRendering)
        slot.isPausedByVisibility = !isWindowVisible
        slots[slotKey] = slot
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
            var fetchedBuffer: CVPixelBuffer? = nil
            if itemTime.isValid && !itemTime.isIndefinite && output.hasNewPixelBuffer(forItemTime: itemTime) {
                fetchedBuffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil)
            }
            if fetchedBuffer == nil {
                // Fallback for prerolled/buffering owned players, paused external players (exact seek,
                // frame-step), or when `copyPixelBuffer(forItemTime: itemTime)` returns nil.
                let curTime = slot.player.currentTime()
                if curTime.isValid && !curTime.isIndefinite && output.hasNewPixelBuffer(forItemTime: curTime) {
                    fetchedBuffer = output.copyPixelBuffer(forItemTime: curTime, itemTimeForDisplay: nil)
                }
            }
            if let pixelBuffer = fetchedBuffer,
               let wrapped = textures(from: pixelBuffer),
               wrapped.retainedRefs.count >= 2 {
                slot.latestY = (wrapped.retainedRefs[0] as! CVMetalTexture)
                slot.latestCbCr = (wrapped.retainedRefs[1] as! CVMetalTexture)
                slot.latestWidth = wrapped.width
                slot.latestHeight = wrapped.height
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
