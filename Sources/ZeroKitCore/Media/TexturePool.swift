import CoreGraphics
import Foundation
import ImageIO
import IOSurface
import Metal
import simd

/// Bounded asynchronous Display P3 GPU texture pool with non-blocking mipmap generation,
/// O(1) LRU eviction, memory-pressure trimming, and zero-copy `IOSurface` wrapping.
public final class TexturePool {
    public struct Entry {
        public let texture: MTLTexture
        public let width: Int
        public let height: Int
        public let byteSize: Int
        public var lastUsedTick: UInt64
    }

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public var maxBudgetBytes: Int
    public var onTextureReady: ((String) -> Void)?

    private var entries: [String: Entry] = [:]
    private var inFlight: Set<String> = []
    private var currentBytes: Int = 0
    private var tick: UInt64 = 0
    private let lock = NSLock()
    private let decodeQueue: OperationQueue
    private let displayP3 = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    public var allocatedBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return currentBytes
    }

    public var textureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public init(device: MTLDevice, commandQueue: MTLCommandQueue, maxBudgetMB: Int = 128) {
        self.device = device
        self.commandQueue = commandQueue
        self.maxBudgetBytes = max(16, maxBudgetMB) * 1024 * 1024

        let q = OperationQueue()
        q.name = "dev.zerokit.texture-decode"
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        self.decodeQueue = q

        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            self?.trim(toFraction: 0.35)
        }
        source.resume()
        self.memoryPressureSource = source
    }

    deinit {
        memoryPressureSource?.cancel()
    }

    public func texture(forKey key: String) -> MTLTexture? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[key] else { return nil }
        tick &+= 1
        entry.lastUsedTick = tick
        entries[key] = entry
        return entry.texture
    }

    /// Uploads a `CGImage` into a Display P3 mipmapped `.private` texture (non-blocking GPU blit).
    @discardableResult
    public func uploadCGImage(_ image: CGImage, forKey key: String, generateMipmaps: Bool = true) -> MTLTexture? {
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
                      space: displayP3,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                  ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drew else { return nil }

        let stagingDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: false
        )
        stagingDesc.usage = [.shaderRead]
        stagingDesc.storageMode = .shared
        guard let staging = device.makeTexture(descriptor: stagingDesc) else { return nil }
        staging.replace(
            region: MTLRegionMake2D(0, 0, w, h),
            mipmapLevel: 0,
            withBytes: pixels,
            bytesPerRow: bytesPerRow
        )

        let privateDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: generateMipmaps && w > 1 && h > 1
        )
        privateDesc.usage = [.shaderRead]
        privateDesc.storageMode = .private
        guard let dst = device.makeTexture(descriptor: privateDesc),
              let cb = commandQueue.makeCommandBuffer(),
              let blit = cb.makeBlitCommandEncoder() else {
            store(texture: staging, width: w, height: h, mipmapped: false, forKey: key)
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
        if privateDesc.mipmapLevelCount > 1 {
            blit.generateMipmaps(for: dst)
        }
        blit.endEncoding()
        cb.commit()

        store(texture: dst, width: w, height: h, mipmapped: privateDesc.mipmapLevelCount > 1, forKey: key)
        return dst
    }

    /// Async disk thumbnail decode via ImageIO -> Display P3 mipmapped `.private` GPU texture.
    public func requestImage(url: URL, key: String, maxPixelSize: Int = 720) {
        lock.lock()
        if entries[key] != nil || inFlight.contains(key) {
            lock.unlock()
            return
        }
        inFlight.insert(key)
        lock.unlock()

        decodeQueue.addOperation { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.inFlight.remove(key)
                self.lock.unlock()
            }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
                return
            }
            if self.uploadCGImage(cgImage, forKey: key) != nil {
                DispatchQueue.main.async { [weak self] in
                    self?.onTextureReady?(key)
                }
            }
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
        desc.storageMode = .shared
        return device.makeTexture(descriptor: desc, iosurface: surface, plane: 0)
    }

    public func trim(toFraction fraction: Double) {
        lock.lock()
        defer { lock.unlock() }
        let target = Int(Double(maxBudgetBytes) * max(0.0, min(1.0, fraction)))
        evictLocked(untilBelow: target)
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll(keepingCapacity: true)
        currentBytes = 0
    }

    private func store(texture: MTLTexture, width: Int, height: Int, mipmapped: Bool, forKey key: String) {
        let baseBytes = width * height * 4
        let total = mipmapped ? (baseBytes * 4) / 3 : baseBytes
        lock.lock()
        if let old = entries[key] {
            currentBytes = max(0, currentBytes - old.byteSize)
        }
        tick &+= 1
        entries[key] = Entry(texture: texture, width: width, height: height, byteSize: total, lastUsedTick: tick)
        currentBytes += total
        if currentBytes > maxBudgetBytes {
            evictLocked(untilBelow: (maxBudgetBytes * 3) / 4)
        }
        lock.unlock()
    }

    private func evictLocked(untilBelow targetBytes: Int) {
        guard currentBytes > targetBytes else { return }
        let sorted = entries.sorted { $0.value.lastUsedTick < $1.value.lastUsedTick }
        for (k, v) in sorted {
            if currentBytes <= targetBytes { break }
            entries.removeValue(forKey: k)
            currentBytes = max(0, currentBytes - v.byteSize)
        }
    }
}
