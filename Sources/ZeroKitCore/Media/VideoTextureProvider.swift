import AVFoundation
import CoreVideo
import Foundation
import Metal

/// Zero-copy biplanar YCbCr (`420v`) hardware video -> Metal texture bridge using `CVMetalTextureCache`.
///
/// Works with both real `AVPlayer` / `AVPlayerLooper` video streams AND synthesized `420v`
/// `CVPixelBuffer` streams (so demos & tests can exercise the exact biplanar GPU path with zero external assets).
public final class VideoTextureProvider {
    public struct VideoFrameTextures {
        public let yTexture: MTLTexture
        public let cbCrTexture: MTLTexture
        /// Retained `CVMetalTexture` backing objects to keep alive until GPU command-buffer completion.
        public let retainedRefs: [AnyObject]
        public let width: Int
        public let height: Int
    }

    public let device: MTLDevice
    private var textureCache: CVMetalTextureCache?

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

    /// Generates an authentic `kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange` (`420v`) IOSurface-backed
    /// `CVPixelBuffer` animated at `phase` seconds — lets the showcase & unit tests exercise the real
    /// zero-copy `CVMetalTextureCache` -> Rec.709 -> Display P3 GPU pipeline completely offline.
    public static func makeProcedural420vBuffer(width: Int = 320, height: Int = 180, phase: Float) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true
        ]
        var pb: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attrs as CFDictionary,
            &pb
        )
        guard status == kCVReturnSuccess, let pb else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        if let yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
            let yStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let yPtr = yBase.assumingMemoryBound(to: UInt8.self)
            let invW = 1.0 / Float(max(1, width - 1))
            let invH = 1.0 / Float(max(1, height - 1))
            for row in 0..<height {
                let ny = Float(row) * invH
                let rowOff = row * yStride
                let wy = sinf(ny * 3.8 - phase * 0.9)
                for col in 0..<width {
                    let nx = Float(col) * invW
                    let wave = 0.40 + 0.26 * sinf(nx * 4.2 + phase * 1.1 + wy) + 0.18 * cosf((nx - ny * 0.8) * 5.2 + phase * 1.4)
                    // Video range Y: [16..235] — deep editorial studio dynamic range
                    let yVal = Int(16.0 + max(0.06, min(0.92, wave)) * 219.0)
                    yPtr[rowOff + col] = UInt8(clamping: yVal)
                }
            }
        }

        let uvW = CVPixelBufferGetWidthOfPlane(pb, 1)
        let uvH = CVPixelBufferGetHeightOfPlane(pb, 1)
        if let uvBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
            let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            let uvPtr = uvBase.assumingMemoryBound(to: UInt8.self)
            let invW = 1.0 / Float(max(1, uvW - 1))
            let invH = 1.0 / Float(max(1, uvH - 1))
            for row in 0..<uvH {
                let ny = Float(row) * invH
                let rowOff = row * uvStride
                for col in 0..<uvW {
                    let nx = Float(col) * invW
                    // Refined cobalt-sapphire / dusk-violet / warm-amber keynote lightfield (zero neon green!)
                    let cb = 0.62 + 0.16 * sinf(nx * 3.4 + phase * 0.8 + ny * 1.8)
                    let cr = 0.48 + 0.17 * cosf(ny * 3.6 - phase * 0.95 + nx * 2.1)
                    // Video range CbCr: [16..240]
                    uvPtr[rowOff + col * 2] = UInt8(clamping: Int(16.0 + max(0.0, min(1.0, cb)) * 224.0))
                    uvPtr[rowOff + col * 2 + 1] = UInt8(clamping: Int(16.0 + max(0.0, min(1.0, cr)) * 224.0))
                }
            }
        }

        return pb
    }
}
