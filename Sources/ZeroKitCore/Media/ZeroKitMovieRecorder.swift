import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

/// Zero-permission native H.264 `.mov`/`.mp4` recorder encoding `CGImage` frames directly from
/// ZeroKit's Metal compositor without requiring macOS Screen Recording permissions or external tools.
public final class ZeroKitMovieRecorder {
    public enum RecorderError: Error, LocalizedError {
        case invalidDimensions
        case invalidDestination(String)
        case writerSetupFailed(String)
        case pixelBufferCreationFailed
        case appendFailed(String)
        case cancelled

        public var errorDescription: String? {
            switch self {
            case .invalidDimensions: return "Movie width and height must be between 2 and 8192 pixels."
            case .invalidDestination(let msg): return "Invalid movie output destination: \(msg)"
            case .writerSetupFailed(let msg): return "AVAssetWriter setup failed: \(msg)"
            case .pixelBufferCreationFailed: return "Failed to create CVPixelBuffer for video frame."
            case .appendFailed(let msg): return "Failed to append frame to movie: \(msg)"
            case .cancelled: return "Movie recording was cancelled."
            }
        }
    }

    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let destinationURL: URL
    private let tempURL: URL
    private let width: Int
    private let height: Int
    private let fps: Int32
    private var frameCount: Int64 = 0
    private var lastAppendedPTS: CMTime?
    private var started: Bool = false
    private var finished: Bool = false
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    public var writtenFrameCount: Int { Int(frameCount) }

    public init(outputURL: URL, width: Int, height: Int, fps: Int = 60, bitrate: Int? = nil) throws {
        guard width >= 2, height >= 2, width <= 8192, height <= 8192 else {
            throw RecorderError.invalidDimensions
        }
        // H.264 requires even dimensions
        let evenW = max(2, width & ~1)
        let evenH = max(2, height & ~1)
        self.width = evenW
        self.height = evenH
        self.fps = Int32(max(1, min(120, fps)))
        self.destinationURL = outputURL.standardizedFileURL

        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: destinationURL.path, isDirectory: &isDir), isDir.boolValue {
            throw RecorderError.invalidDestination("Destination path is an existing directory: \(destinationURL.path)")
        }
        let parent = destinationURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }

        let ext = destinationURL.pathExtension.lowercased()
        let fileType: AVFileType = (ext == "mp4") ? .mp4 : .mov
        let safeExt = (ext == "mp4") ? "mp4" : "mov"
        let tempURL = parent.appendingPathComponent(".zerokit-movie-\(UUID().uuidString).\(safeExt)")
        self.tempURL = tempURL
        let writer = try AVAssetWriter(outputURL: tempURL, fileType: fileType)

        let pixelRate: Int64 = Int64(evenW) * Int64(evenH) * 6
        let clampedDefaultBitrate = Int(max(Int64(4_000_000), min(Int64(28_000_000), pixelRate)))
        let targetBitrate = bitrate.map { max(250_000, min(100_000_000, $0)) } ?? clampedDefaultBitrate
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: evenW,
            AVVideoHeightKey: evenH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else {
            throw RecorderError.writerSetupFailed("Cannot add H.264 video input")
        }
        writer.add(input)

        let poolAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: evenW,
            kCVPixelBufferHeightKey as String: evenH,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: poolAttrs
        )

        self.writer = writer
        self.input = input
        self.adaptor = adaptor
    }

    deinit {
        if !finished {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: tempURL)
        }
    }

    /// Appends a single `CGImage` frame at an optional explicit presentation time (seconds);
    /// when `timestampSec` is `nil`, advances deterministically by `1 / fps`.
    public func append(image: CGImage, timestampSec: Double? = nil, shouldCancel: (() -> Bool)? = nil) throws {
        guard !finished else { return }
        if shouldCancel?() == true {
            cancel()
            throw RecorderError.cancelled
        }
        if !started {
            guard writer.startWriting() else {
                throw RecorderError.writerSetupFailed(writer.error?.localizedDescription ?? "unknown")
            }
            writer.startSession(atSourceTime: .zero)
            started = true
        }

        let waitDeadline = Date().addingTimeInterval(5.0)
        while !input.isReadyForMoreMediaData && Date() < waitDeadline {
            if shouldCancel?() == true {
                cancel()
                throw RecorderError.cancelled
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
        guard input.isReadyForMoreMediaData else {
            throw RecorderError.appendFailed("AVAssetWriterInput timed out waiting for readiness")
        }

        var pixelBuffer: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
        } else {
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                nil,
                &pixelBuffer
            )
        }
        guard let pb = pixelBuffer else {
            throw RecorderError.pixelBufferCreationFailed
        }

        guard CVPixelBufferLockBaseAddress(pb, []) == kCVReturnSuccess else {
            throw RecorderError.pixelBufferCreationFailed
        }
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        guard let baseAddr = CVPixelBufferGetBaseAddress(pb) else {
            throw RecorderError.pixelBufferCreationFailed
        }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let cgCtx = CGContext(
            data: baseAddr,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw RecorderError.pixelBufferCreationFailed
        }
        let boundsRect = CGRect(x: 0, y: 0, width: width, height: height)
        // Clear recycled pixel buffers to opaque black so transparent frames never retain prior pixels.
        cgCtx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        cgCtx.fill(boundsRect)
        cgCtx.interpolationQuality = .high
        cgCtx.draw(image, in: boundsRect)

        let pts: CMTime
        if let ts = timestampSec {
            // Validate finite, non-negative, bounded seconds AND numeric CMTime before calling AVAssetWriter
            // so overflowed values (e.g. 1e21 -> +infinity CMTime) throw a typed Swift error instead of an ObjC exception.
            guard ts.isFinite, ts >= 0.0, ts <= 86_400.0 * 365.0 else {
                throw RecorderError.appendFailed("Invalid presentation timestamp: \(ts)")
            }
            let converted = CMTime(seconds: ts, preferredTimescale: 600)
            guard converted.isValid && converted.isNumeric && !converted.isIndefinite else {
                throw RecorderError.appendFailed("Non-numeric CMTime for timestamp: \(ts)")
            }
            pts = converted
        } else if let prevPTS = lastAppendedPTS {
            // Advance monotonically from `lastAppendedPTS` when automatic timing follows explicit timing.
            pts = CMTimeAdd(prevPTS, CMTime(value: 1, timescale: fps))
        } else {
            pts = CMTime(value: frameCount, timescale: fps)
        }
        if let prevPTS = lastAppendedPTS, CMTimeCompare(pts, prevPTS) <= 0 {
            throw RecorderError.appendFailed("Non-increasing presentation timestamp (\(CMTimeGetSeconds(pts))s <= \(CMTimeGetSeconds(prevPTS))s)")
        }
        guard adaptor.append(pb, withPresentationTime: pts) else {
            throw RecorderError.appendFailed(writer.error?.localizedDescription ?? "append returned false")
        }
        lastAppendedPTS = pts
        frameCount += 1
    }

    /// Cancels an in-progress recording and removes any staged temporary file immediately.
    public func cancel() {
        guard !finished else { return }
        finished = true
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: tempURL)
    }

    /// Finalizes and flushes the `.mov`/`.mp4` container synchronously, atomically promoting the
    /// staged temporary file to `outputURL` ONLY when `writer.status == .completed` and not cancelled.
    public func finish(shouldCancel: (() -> Bool)? = nil) throws {
        guard !finished else { return }
        finished = true
        let fm = FileManager.default
        defer {
            if fm.fileExists(atPath: tempURL.path) {
                try? fm.removeItem(at: tempURL)
            }
        }
        if shouldCancel?() == true {
            writer.cancelWriting()
            throw RecorderError.cancelled
        }
        guard started else {
            return
        }
        input.markAsFinished()
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting {
            sem.signal()
        }
        sem.wait()
        if shouldCancel?() == true {
            throw RecorderError.cancelled
        }
        guard writer.status == .completed else {
            throw RecorderError.appendFailed(writer.error?.localizedDescription ?? "finishWriting did not complete (status=\(writer.status.rawValue))")
        }
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: destinationURL.path, isDirectory: &isDir) {
            if isDir.boolValue {
                throw RecorderError.invalidDestination("Destination path is an existing directory: \(destinationURL.path)")
            }
            _ = try fm.replaceItemAt(destinationURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destinationURL)
        }
    }
}
