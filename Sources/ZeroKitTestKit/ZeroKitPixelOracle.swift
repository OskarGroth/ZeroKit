import CoreGraphics
import Foundation
import ImageIO
import ZeroKitCore
import simd

/// Pixel-level visual regression, WCAG contrast, and Apple parity oracle utilities for headless `CGImage` renders.
/// Platform-pure (compiles on both macOS and iOS).
/// Compatibility alias for `PixelOracle`.
public typealias ZeroKitPixelOracle = PixelOracle

public enum PixelOracle {
    /// Exact WCAG 2.1 relative luminance for an sRGB color in `[0...1]`.
    public static func relativeLuminance(_ rgba: SIMD4<Float>) -> Float {
        func lin(_ c: Float) -> Float {
            let v = max(0, min(1, c))
            return v <= 0.03928 ? (v / 12.92) : powf((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(rgba.x) + 0.7152 * lin(rgba.y) + 0.0722 * lin(rgba.z)
    }

    /// Exact WCAG 2.1 contrast ratio (`1.0 ... 21.0`). Standard text requires `>= 4.5`; large text / UI requires `>= 3.0`.
    public static func wcagContrastRatio(foreground: SIMD4<Float>, background: SIMD4<Float>) -> Float {
        let a = max(0, min(1, foreground.w))
        let blended = SIMD4<Float>(
            foreground.x * a + background.x * (1 - a),
            foreground.y * a + background.y * (1 - a),
            foreground.z * a + background.z * (1 - a),
            1.0
        )
        let l1 = relativeLuminance(blended)
        let l2 = relativeLuminance(background)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// Extracts RGBA8 pixel bytes for deterministic sampling & image diffing.
    private static func rgbaBytes(of image: CGImage) -> (bytes: [UInt8], width: Int, height: Int)? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (bytes, w, h)
    }

    /// Samples a single pixel at top-left pixel coordinates `(x, y)` in `[0...1]` RGBA.
    public static func samplePixel(in image: CGImage, x: Int, y: Int) -> SIMD4<Float>? {
        guard let data = rgbaBytes(of: image),
              x >= 0, x < data.width, y >= 0, y < data.height else { return nil }
        let idx = (y * data.width + x) * 4
        return SIMD4<Float>(
            Float(data.bytes[idx]) / 255.0,
            Float(data.bytes[idx + 1]) / 255.0,
            Float(data.bytes[idx + 2]) / 255.0,
            Float(data.bytes[idx + 3]) / 255.0
        )
    }

    /// Computes mean RGB luminance `[0...1]` inside `rectPx` (or the entire image if `nil`).
    public static func averageLuminance(in image: CGImage, rectPx: CGRect? = nil) -> Float {
        guard let data = rgbaBytes(of: image) else { return 0 }
        let bounds = CGRect(x: 0, y: 0, width: data.width, height: data.height)
        let r = (rectPx ?? bounds).intersection(bounds)
        guard !r.isNull, !r.isEmpty, r.origin.x.isFinite, r.origin.y.isFinite, r.width.isFinite, r.height.isFinite else {
            return 0
        }
        let x0 = max(0, Int(floor(r.minX)))
        let y0 = max(0, Int(floor(r.minY)))
        let x1 = min(data.width, Int(ceil(r.maxX)))
        let y1 = min(data.height, Int(ceil(r.maxY)))
        guard x1 > x0, y1 > y0 else { return 0 }
        var sum: Double = 0
        var count = 0
        for y in y0..<y1 {
            let row = y * data.width * 4
            for x in x0..<x1 {
                let i = row + x * 4
                let luma = 0.2126 * Double(data.bytes[i]) + 0.7152 * Double(data.bytes[i + 1]) + 0.0722 * Double(data.bytes[i + 2])
                sum += luma / 255.0
                count += 1
            }
        }
        return count > 0 ? Float(sum / Double(count)) : 0
    }

    /// Computes normalized Mean Absolute Error (`0.0` = identical, `1.0` = maximally different) between two same-sized images.
    public static func meanAbsoluteError(between a: CGImage, and b: CGImage) -> Float? {
        guard a.width == b.width, a.height == b.height,
              let da = rgbaBytes(of: a), let db = rgbaBytes(of: b) else { return nil }
        let n = da.bytes.count
        guard n > 0 else { return 0 }
        var sum: UInt64 = 0
        for i in 0..<n {
            let diff = Int(da.bytes[i]) - Int(db.bytes[i])
            sum += UInt64(diff < 0 ? -diff : diff)
        }
        return Float(Double(sum) / (Double(n) * 255.0))
    }

    /// Policy controlling whether `verifyGoldenPNG(...)` records or overwrites golden baselines.
    public enum GoldenRecordPolicy: Sendable, Equatable {
        case never
        case ifMissing
        case always
        case environment
    }

    /// Errors thrown by `verifyGoldenPNG(...)` on I/O, integrity, or PNG codec failure.
    public enum GoldenError: Error, LocalizedError {
        case missingGolden(URL)
        case unreadableGolden(URL)
        case pngEncodingFailed
        case aliasingOutputPath(golden: URL, diff: URL)
        case symlinkDestination(URL)

        public var errorDescription: String? {
            switch self {
            case .missingGolden(let url):
                return "Missing golden PNG at \(url.path) (set ZEROKIT_RECORD_GOLDENS=1 or recordPolicy: .ifMissing to record)"
            case .unreadableGolden(let url):
                return "Failed to decode or validate golden PNG integrity at \(url.path)"
            case .pngEncodingFailed:
                return "Failed to encode CGImage as PNG"
            case .aliasingOutputPath(let golden, let diff):
                return "Refusing to write diff heatmap to the same path as golden baseline: \(golden.path) == \(diff.path)"
            case .symlinkDestination(let url):
                return "Refusing to write golden/diff PNG through symlink destination: \(url.path)"
            }
        }
    }

    /// Detailed result of a per-pixel visual regression comparison, including an optional diff heatmap `CGImage`.
    public struct VisualDiffResult: @unchecked Sendable {
        public let passed: Bool
        public let dimensionsMatched: Bool
        public let recordedGolden: Bool
        public let mae: Float
        public let maxChannelError: Float
        public let mismatchedPixels: Int
        public let totalPixels: Int
        public let mismatchedPixelFraction: Float
        public let diffHeatmap: CGImage?
        public let summary: String
    }

    /// Encodes a `CGImage` as lossless PNG data using ImageIO.
    public static func encodePNG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Strict PNG chunk & IEEE CRC-32 validator rejecting truncated IDAT streams, corrupt chunks, and missing IEND.
    public static func validatePNGIntegrity(_ data: Data) -> Bool {
        let sig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard data.count >= 8 + 12 + 12 else { return false }
        return data.withUnsafeBytes { rawBuf -> Bool in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
            let total = data.count
            for i in 0..<8 where ptr[i] != sig[i] { return false }

            func crc32(_ start: Int, _ length: Int) -> UInt32 {
                var crc: UInt32 = 0xFFFF_FFFF
                for i in start..<(start + length) {
                    crc ^= UInt32(ptr[i])
                    for _ in 0..<8 {
                        let mask = UInt32(bitPattern: -Int32(crc & 1))
                        crc = (crc >> 1) ^ (0xEDB8_8320 & mask)
                    }
                }
                return ~crc
            }

            var offset = 8
            var sawIHDR = false
            var sawIDAT = false
            var sawIEND = false

            while offset + 12 <= total {
                let lenU32 = (UInt32(ptr[offset]) << 24)
                    | (UInt32(ptr[offset + 1]) << 16)
                    | (UInt32(ptr[offset + 2]) << 8)
                    | UInt32(ptr[offset + 3])
                guard lenU32 <= 0x7FFF_FFFF else { return false }
                let len = Int(lenU32)
                let typeStart = offset + 4
                let dataStart = offset + 8
                let crcStart = dataStart + len
                guard crcStart >= dataStart, crcStart + 4 <= total else { return false }

                let expectedCRC = (UInt32(ptr[crcStart]) << 24)
                    | (UInt32(ptr[crcStart + 1]) << 16)
                    | (UInt32(ptr[crcStart + 2]) << 8)
                    | UInt32(ptr[crcStart + 3])
                if crc32(typeStart, 4 + len) != expectedCRC { return false }

                let t0 = ptr[typeStart], t1 = ptr[typeStart + 1], t2 = ptr[typeStart + 2], t3 = ptr[typeStart + 3]
                if !sawIHDR {
                    guard t0 == 0x49, t1 == 0x48, t2 == 0x44, t3 == 0x52, len == 13 else { return false }
                    sawIHDR = true
                } else if t0 == 0x49 && t1 == 0x44 && t2 == 0x41 && t3 == 0x54 {
                    sawIDAT = true
                } else if t0 == 0x49 && t1 == 0x45 && t2 == 0x4E && t3 == 0x44 {
                    guard len == 0 else { return false }
                    sawIEND = true
                    offset = crcStart + 4
                    break
                }
                offset = crcStart + 4
            }
            return sawIHDR && sawIDAT && sawIEND && offset == total
        }
    }

    /// Decodes a validated PNG from raw bytes into a `CGImage` (rejects truncated or CRC-corrupted PNG files).
    public static func decodePNG(from data: Data) -> CGImage? {
        guard validatePNGIntegrity(data),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(src) == .statusComplete else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Performs a per-pixel visual regression diff between `reference` and `actual`.
    public static func diffImages(
        reference: CGImage,
        actual: CGImage,
        channelTolerance: UInt8 = 2,
        maxMAE: Float = 0.005,
        maxMismatchFraction: Float = 0.002,
        renderDiffHeatmap: Bool = true
    ) -> VisualDiffResult {
        let safeMaxMAE = maxMAE.isFinite ? max(0, maxMAE) : 0.005
        let safeMaxFrac = maxMismatchFraction.isFinite ? max(0, min(1, maxMismatchFraction)) : 0.002
        guard reference.width == actual.width, reference.height == actual.height,
              let refData = rgbaBytes(of: reference),
              let actData = rgbaBytes(of: actual) else {
            let total = max(1, actual.width * actual.height)
            return VisualDiffResult(
                passed: false,
                dimensionsMatched: false,
                recordedGolden: false,
                mae: 1.0,
                maxChannelError: 1.0,
                mismatchedPixels: total,
                totalPixels: total,
                mismatchedPixelFraction: 1.0,
                diffHeatmap: nil,
                summary: "Dimension mismatch: reference=\(reference.width)x\(reference.height) vs actual=\(actual.width)x\(actual.height)"
            )
        }

        let w = refData.width
        let h = refData.height
        let totalPixels = w * h
        guard totalPixels > 0 else {
            return VisualDiffResult(
                passed: true,
                dimensionsMatched: true,
                recordedGolden: false,
                mae: 0,
                maxChannelError: 0,
                mismatchedPixels: 0,
                totalPixels: 0,
                mismatchedPixelFraction: 0,
                diffHeatmap: nil,
                summary: "Empty 0x0 image"
            )
        }

        let tol = Int(channelTolerance)
        var absSum: UInt64 = 0
        var maxChanDiff: Int = 0
        var mismatched = 0
        var heat = renderDiffHeatmap ? [UInt8](repeating: 0, count: totalPixels * 4) : []

        for p in 0..<totalPixels {
            let i = p * 4
            let dr = abs(Int(refData.bytes[i]) - Int(actData.bytes[i]))
            let dg = abs(Int(refData.bytes[i + 1]) - Int(actData.bytes[i + 1]))
            let db = abs(Int(refData.bytes[i + 2]) - Int(actData.bytes[i + 2]))
            let da = abs(Int(refData.bytes[i + 3]) - Int(actData.bytes[i + 3]))
            absSum += UInt64(dr + dg + db + da)
            let pMax = max(max(dr, dg), max(db, da))
            if pMax > maxChanDiff { maxChanDiff = pMax }
            if pMax > tol {
                mismatched += 1
                if renderDiffHeatmap {
                    let severity = min(1.0, Float(pMax) / 64.0)
                    heat[i] = 255
                    heat[i + 1] = UInt8(max(0, min(255, Int((1.0 - severity) * 48.0))))
                    heat[i + 2] = UInt8(max(0, min(255, Int((1.0 - severity) * 200.0 + 32.0))))
                    heat[i + 3] = 255
                }
            } else if renderDiffHeatmap {
                let luma = (77 * Int(actData.bytes[i]) + 150 * Int(actData.bytes[i + 1]) + 29 * Int(actData.bytes[i + 2])) >> 8
                let dim = UInt8((luma * 72) >> 8)
                heat[i] = dim
                heat[i + 1] = dim
                heat[i + 2] = dim
                heat[i + 3] = 255
            }
        }

        let mae = Float(Double(absSum) / (Double(totalPixels) * 4.0 * 255.0))
        let maxErr = Float(maxChanDiff) / 255.0
        let mismatchFrac = Float(mismatched) / Float(totalPixels)
        let passed = (mae <= safeMaxMAE) && (mismatchFrac <= safeMaxFrac)

        var heatmapImg: CGImage? = nil
        if renderDiffHeatmap {
            let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            if let provider = CGDataProvider(data: Data(heat) as CFData) {
                heatmapImg = CGImage(
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bitsPerPixel: 32,
                    bytesPerRow: w * 4,
                    space: cs,
                    bitmapInfo: bitmapInfo,
                    provider: provider,
                    decode: nil,
                    shouldInterpolate: false,
                    intent: .defaultIntent
                )
            }
        }

        let summary = String(
            format: "%@ (MAE=%.5f <= %.5f, mismatched=%d/%d [%.3f%% <= %.3f%%], maxErr=%.3f)",
            passed ? "PASS" : "FAIL",
            mae, safeMaxMAE,
            mismatched, totalPixels,
            mismatchFrac * 100, safeMaxFrac * 100,
            maxErr
        )
        return VisualDiffResult(
            passed: passed,
            dimensionsMatched: true,
            recordedGolden: false,
            mae: mae,
            maxChannelError: maxErr,
            mismatchedPixels: mismatched,
            totalPixels: totalPixels,
            mismatchedPixelFraction: mismatchFrac,
            diffHeatmap: heatmapImg,
            summary: summary
        )
    }

    private static func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private static func canonicalPathForAliasingCheck(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        return parent.appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
    }

    /// Compares `actual` against a golden PNG file on disk.
    public static func verifyGoldenPNG(
        actual: CGImage,
        goldenURL: URL,
        recordPolicy: GoldenRecordPolicy = .environment,
        channelTolerance: UInt8 = 2,
        maxMAE: Float = 0.005,
        maxMismatchFraction: Float = 0.002,
        diffOutputURL: URL? = nil
    ) throws -> VisualDiffResult {
        if let outURL = diffOutputURL {
            if canonicalPathForAliasingCheck(goldenURL) == canonicalPathForAliasingCheck(outURL) {
                throw GoldenError.aliasingOutputPath(golden: goldenURL, diff: outURL)
            }
            if isSymlink(outURL) {
                throw GoldenError.symlinkDestination(outURL)
            }
        }

        let fm = FileManager.default
        let envRecord = (ProcessInfo.processInfo.environment["ZEROKIT_RECORD_GOLDENS"] == "1")
        let exists = fm.fileExists(atPath: goldenURL.path)

        let shouldForceWrite = (recordPolicy == .always) || (recordPolicy == .environment && envRecord)
        let shouldCreateIfMissing = (recordPolicy == .ifMissing) && !exists

        if shouldForceWrite || shouldCreateIfMissing {
            if isSymlink(goldenURL) {
                throw GoldenError.symlinkDestination(goldenURL)
            }
            guard let png = encodePNG(actual) else { throw GoldenError.pngEncodingFailed }
            try fm.createDirectory(at: goldenURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let writeOpts: Data.WritingOptions = shouldForceWrite ? [.atomic] : [.withoutOverwriting]
            try png.write(to: goldenURL, options: writeOpts)
            let total = actual.width * actual.height
            return VisualDiffResult(
                passed: true,
                dimensionsMatched: true,
                recordedGolden: true,
                mae: 0,
                maxChannelError: 0,
                mismatchedPixels: 0,
                totalPixels: total,
                mismatchedPixelFraction: 0,
                diffHeatmap: nil,
                summary: "RECORDED golden PNG (\(actual.width)x\(actual.height)) -> \(goldenURL.lastPathComponent)"
            )
        }

        guard exists else { throw GoldenError.missingGolden(goldenURL) }
        let refBytes = try Data(contentsOf: goldenURL)
        guard let refImage = decodePNG(from: refBytes) else {
            throw GoldenError.unreadableGolden(goldenURL)
        }

        let result = diffImages(
            reference: refImage,
            actual: actual,
            channelTolerance: channelTolerance,
            maxMAE: maxMAE,
            maxMismatchFraction: maxMismatchFraction,
            renderDiffHeatmap: true
        )
        if !result.passed, let outURL = diffOutputURL, let heat = result.diffHeatmap, let png = encodePNG(heat) {
            try fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: outURL, options: .atomic)
        }
        return result
    }
}
