import AVFoundation
import CoreVideo
import Foundation
import Metal

/// Zero-copy biplanar YCbCr (`420v`) hardware video -> Metal texture bridge using `CVMetalTextureCache`.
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
}
