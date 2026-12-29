#!/usr/bin/env swift
// True 16-bit Half-Float HDR Side-by-Side Diff Tool for ZeroKit vs Apple SwiftUI `.glassEffect()`
// Captures the live `ZeroKitShowcase` window directly from WindowServer in `kCVPixelFormatType_64RGBAHalf`
// (`captureDynamicRange = .hdrLocalDisplay`, `extendedDisplayP3`), dumps exact encoded + physical-linear
// luminance profiles for ZeroKit (left card) vs Apple SwiftUI (right card) — for both the outer card
// rim and nested pill rim — and writes `report.txt`, `capture_hdr.exr`, and `hdr_side_by_side.png`
// to `/tmp/zerokit_hdr_diff/`.
//
// Usage (run locally on an XDR Mac, or via ZeroKitHDRDiff.app once Screen Recording is enabled):
//   swift Scripts/hdr-glass-diff.swift [--out /tmp/zerokit_hdr_diff]

import AppKit
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

func argValue(_ flag: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

final class ReportLog: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    let outDir: URL

    init(outDir: URL) {
        self.outDir = outDir
    }

    func log(_ msg: String) {
        print(msg)
        lock.lock()
        lines.append(msg)
        lock.unlock()
    }

    func flush() {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        lock.lock()
        let text = lines.joined(separator: "\n") + "\n"
        lock.unlock()
        try? text.write(to: outDir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }
}

@available(macOS 15.0, *)
final class HDRGrabber: NSObject, SCStreamOutput, @unchecked Sendable {
    let outDir: URL
    let logger: ReportLog
    private let lock = NSLock()
    private var done = false
    private var continuation: CheckedContinuation<Bool, Never>?

    init(outDir: URL, logger: ReportLog) {
        self.outDir = outDir
        self.logger = logger
    }

    func waitForFrame(timeoutSeconds: Double) async -> Bool {
        await withCheckedContinuation { cont in
            lock.lock()
            if done {
                lock.unlock()
                cont.resume(returning: true)
                return
            }
            continuation = cont
            lock.unlock()

            DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                self?.finish(captured: false)
            }
        }
    }

    private func finish(captured: Bool) {
        lock.lock()
        let cont = continuation
        continuation = nil
        done = true
        lock.unlock()
        cont?.resume(returning: captured)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        if done {
            lock.unlock()
            return
        }
        done = true
        lock.unlock()

        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            finish(captured: true)
        }

        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        let cs = CVBufferCopyAttachment(pb, kCVImageBufferCGColorSpaceKey, nil)
        let csDesc = String(describing: cs)
        let isLinearCS = csDesc.localizedCaseInsensitiveContains("linear")
        logger.log(String(format: "Captured HDR frame: %dx%d bpr=%d fmt=0x%08x linearCS=%@ cs=%@", w, h, bpr, fmt, isLinearCS ? "true" : "false", csDesc))

        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }

        func sampleRGB(_ x: Int, _ y: Int) -> (Float, Float, Float) {
            let cx = max(0, min(w - 1, x))
            let cy = max(0, min(h - 1, y))
            let row = base.advanced(by: cy * bpr).assumingMemoryBound(to: Float16.self)
            return (Float(row[cx * 4 + 0]), Float(row[cx * 4 + 1]), Float(row[cx * 4 + 2]))
        }

        func toLinearP3(_ v: Float) -> Float {
            if isLinearCS { return v }
            let s: Float = v < 0 ? -1 : 1
            let a = abs(v)
            if a <= 0.04045 { return s * (a / 12.92) }
            return s * powf((a + 0.055) / 1.055, 2.4)
        }

        func scanBand(name: String, yStartPct: Int, yEndPct: Int) {
            let y0 = h * yStartPct / 100
            let y1 = h * yEndPct / 100
            let xMid = w / 2
            let xMin = w * 8 / 100
            let xMax = w * 92 / 100

            var maxL: Float = 0, maxR: Float = 0
            var posL = (xMin, y0), posR = (xMid, y0)
            var over1L = 0, over1R = 0

            for y in y0..<y1 {
                let row = base.advanced(by: y * bpr).assumingMemoryBound(to: Float16.self)
                for x in xMin..<xMax {
                    let r = Float(row[x * 4 + 0])
                    let g = Float(row[x * 4 + 1])
                    let b = Float(row[x * 4 + 2])
                    let m = max(r, max(g, b))
                    if x < xMid {
                        if m > 1.005 { over1L += 1 }
                        if m > maxL { maxL = m; posL = (x, y) }
                    } else {
                        if m > 1.005 { over1R += 1 }
                        if m > maxR { maxR = m; posR = (x, y) }
                    }
                }
            }

            logger.log("\n=== BAND: \(name) (y=\(y0)..<\(y1)) ===")
            logger.log(String(format: "LEFT  (ZeroKit): peak=%.4f (lin %.4f) at (%d,%d), pixels>1.005=%d", maxL, toLinearP3(maxL), posL.0, posL.1, over1L))
            logger.log(String(format: "RIGHT (Apple):   peak=%.4f (lin %.4f) at (%d,%d), pixels>1.005=%d", maxR, toLinearP3(maxR), posR.0, posR.1, over1R))
            if maxL > 0.01 && maxR > 0.01 {
                logger.log(String(format: "PEAK RATIO Apple/ZeroKit: raw=%+.2f%%  linear=%+.2f%%", (maxR / maxL - 1.0) * 100.0, (toLinearP3(maxR) / toLinearP3(maxL) - 1.0) * 100.0))
            }

            for (label, pos) in [("LEFT_ZEROKIT", posL), ("RIGHT_APPLE", posR)] {
                logger.log("--- \(label) vertical column at x=\(pos.0) (around peak y=\(pos.1)) ---")
                for dy in -5...10 {
                    let (r, g, b) = sampleRGB(pos.0, pos.1 + dy)
                    let linG = toLinearP3(g)
                    logger.log(String(format: "  y=%4d (dy=%+3d): R=%.4f G=%.4f B=%.4f  | linG=%.4f", pos.1 + dy, dy, r, g, b, linG))
                }
            }
        }

        // 1. Full card + pill region
        scanBand(name: "FULL_GLASS_AREA", yStartPct: 24, yEndPct: 88)
        // 2. Outer card top rim
        scanBand(name: "OUTER_CARD_TOP_RIM", yStartPct: 24, yEndPct: 50)
        // 3. Nested bottom pills (Regular Glass / Center Card)
        scanBand(name: "NESTED_PILLS", yStartPct: 58, yEndPct: 86)

        // Write raw 16-bit float OpenEXR + HDR headroom visualization PNG (maps [0..1.35] cleanly so >1.0 HDR is visible!)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let ciCtx = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!])
        let ciImg = CIImage(cvPixelBuffer: pb)
        let exrURL = outDir.appendingPathComponent("capture_hdr.exr")
        try? ciCtx.writeOpenEXRRepresentation(of: ciImg, to: exrURL, options: [:])

        // Build side-by-side 2x visualization PNG:
        // Top half: scaled 0..1.30 -> 0..255 (preserves full HDR rim headroom without clipping at 1.0!)
        // Bottom half: HDR-excess heatmap (gray <= 1.0, blue->green->red for 1.00..1.25)
        let y0 = h * 24 / 100
        let y1 = h * 88 / 100
        let cropW = w
        let cropH = max(1, y1 - y0)
        var rgba8 = [UInt8](repeating: 255, count: cropW * cropH * 2 * 4)
        let scaleDiv: Float = 1.30
        for y in 0..<cropH {
            let srcRow = base.advanced(by: (y0 + y) * bpr).assumingMemoryBound(to: Float16.self)
            for x in 0..<cropW {
                let r = Float(srcRow[x * 4 + 0])
                let g = Float(srcRow[x * 4 + 1])
                let b = Float(srcRow[x * 4 + 2])
                let o1 = (y * cropW + x) * 4
                rgba8[o1 + 0] = UInt8(max(0, min(255, Int((r / scaleDiv) * 255.0))))
                rgba8[o1 + 1] = UInt8(max(0, min(255, Int((g / scaleDiv) * 255.0))))
                rgba8[o1 + 2] = UInt8(max(0, min(255, Int((b / scaleDiv) * 255.0))))
                rgba8[o1 + 3] = 255

                let m = max(r, max(g, b))
                let o2 = ((cropH + y) * cropW + x) * 4
                if m <= 1.002 {
                    let g8 = UInt8(max(0, min(255, Int(max(0, m) * 90.0))))
                    rgba8[o2 + 0] = g8; rgba8[o2 + 1] = g8; rgba8[o2 + 2] = g8; rgba8[o2 + 3] = 255
                } else {
                    let t = min(1.0, (m - 1.0) / 0.25)
                    rgba8[o2 + 0] = UInt8(min(255, Int(t * 255.0)))
                    rgba8[o2 + 1] = UInt8(min(255, Int((1.0 - abs(t - 0.5) * 2.0) * 255.0)))
                    rgba8[o2 + 2] = UInt8(min(255, Int((1.0 - t) * 255.0)))
                    rgba8[o2 + 3] = 255
                }
            }
        }
        let pngURL = outDir.appendingPathComponent("hdr_side_by_side.png")
        let provider = CGDataProvider(data: Data(rgba8) as CFData)!
        if let cg = CGImage(
            width: cropW, height: cropH * 2,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: cropW * 4,
            space: CGColorSpace(name: CGColorSpace.displayP3)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ), let dest = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, cg, nil)
            CGImageDestinationFinalize(dest)
            logger.log("\nWrote EXR: \(exrURL.path)")
            logger.log("Wrote PNG: \(pngURL.path)")
        }
    }
}

guard #available(macOS 15.0, *) else {
    fputs("Requires macOS 15.0+\n", stderr)
    exit(1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let outDir = URL(fileURLWithPath: argValue("--out") ?? "/tmp/zerokit_hdr_diff")
let logger = ReportLog(outDir: outDir)
logger.log("Timestamp: \(ISO8601DateFormatter().string(from: Date()))")
if let scr = NSScreen.main {
    logger.log(String(format: "Display EDR: cur=%.3f pot=%.3f", scr.maximumExtendedDynamicRangeColorComponentValue, scr.maximumPotentialExtendedDynamicRangeColorComponentValue))
}

let safetyTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
safetyTimer.schedule(deadline: .now() + 12.0)
safetyTimer.setEventHandler {
    logger.log("ERROR: Global capture timeout (12s).")
    logger.flush()
    exit(2)
}
safetyTimer.resume()

Task {
    var exitCode: Int32 = 0
    defer {
        logger.flush()
        exit(exitCode)
    }
    do {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
            logger.log("PERMISSION_REQUIRED: Screen Recording is not yet granted for this app/process. Enable it in System Settings -> Privacy & Security -> Screen & System Audio Recording and re-run.")
            exitCode = 3
            return
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let win = content.windows.first(where: { $0.owningApplication?.applicationName == "ZeroKitShowcase" && $0.frame.width > 400 }) else {
            logger.log("ERROR: ZeroKitShowcase window not found on screen. Open ZeroKitShowcase -> Glass tab first.")
            exitCode = 1
            return
        }
        logger.log(String(format: "Target window: id=%u frame=(%.0f,%.0f %.0fx%.0f)", win.windowID, win.frame.origin.x, win.frame.origin.y, win.frame.width, win.frame.height))
        let filter = SCContentFilter(desktopIndependentWindow: win)
        let cfg = SCStreamConfiguration()
        cfg.width = Int(win.frame.width * 2)
        cfg.height = Int(win.frame.height * 2)
        cfg.pixelFormat = kCVPixelFormatType_64RGBAHalf
        cfg.captureDynamicRange = .hdrLocalDisplay
        cfg.colorSpaceName = CGColorSpace.extendedDisplayP3
        cfg.scalesToFit = false

        let grabber = HDRGrabber(outDir: outDir, logger: logger)
        let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
        try stream.addStreamOutput(grabber, type: .screen, sampleHandlerQueue: DispatchQueue(label: "zerokit.hdr.diff"))
        try await stream.startCapture()
        let gotFrame = await grabber.waitForFrame(timeoutSeconds: 5.0)
        try await stream.stopCapture()
        if !gotFrame {
            logger.log("ERROR: Timed out waiting for HDR frame from SCStream.")
            exitCode = 1
        }
    } catch {
        logger.log("ERROR: \(error)")
        exitCode = 1
    }
}
app.run()
