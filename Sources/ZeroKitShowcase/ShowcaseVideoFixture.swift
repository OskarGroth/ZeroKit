import CoreVideo
import Foundation

/// Synthetic offline `420v` (`kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`) video fixture generator
/// for `ZeroKitShowcase` and unit tests, exercising `ZeroKitCore`'s zero-copy `CVMetalTextureCache`
/// Rec.709 -> Display P3 GPU pipeline without bundling external video files.
public enum ShowcaseVideoFixture {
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
