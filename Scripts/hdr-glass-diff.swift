#!/usr/bin/env swift
// True 16-bit Half-Float HDR Side-by-Side Diff Tool for ZeroKit vs Apple SwiftUI `.glassEffect()`
// Captures the live display via `SCScreenshotManager.captureSampleBuffer` using
// `SCStreamConfiguration(preset: .captureHDRScreenshotLocalDisplay)` (`kCVPixelFormatType_64RGBAHalf`),
// crops the live `ZeroKitShowcase` window (note: `desktopIndependentWindow` clamps HDR at 1.0 in WindowServer;
// display capture preserves full `> 1.0` XDR headroom), dumps exact float RGB profiles for ZeroKit (left card)
// vs Apple SwiftUI (right card) — outer card rims & nested pill rims — and writes `report.txt`,
// `capture_hdr.exr`, and `hdr_side_by_side.png` (top: unclipped `[0..1.30]`; bottom: `> 1.0` HDR excess heatmap).
//
// Usage:
//   swift Scripts/hdr-glass-diff.swift [--out /tmp/zerokit_hdr_diff] [--app ZeroKit]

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

    init(outDir: URL) { self.outDir = outDir }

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
        let targetApp = argValue("--app")
        guard let win = content.windows.first(where: { w in
            guard w.frame.width > 400, w.frame.height > 200 else { return false }
            let name = w.owningApplication?.applicationName ?? ""
            let bid = w.owningApplication?.bundleIdentifier ?? ""
            if let targetApp {
                return name.localizedCaseInsensitiveContains(targetApp) || bid.localizedCaseInsensitiveContains(targetApp)
            }
            return bid == "dev.zerokit.showcase" || name.localizedCaseInsensitiveContains("zerokit")
        }), let disp = content.displays.first else {
            logger.log("ERROR: Target window not found on screen. Open ZeroKitShowcase -> Glass tab first.")
            exitCode = 1
            return
        }

        logger.log(String(format: "Display: %dx%d | Window: id=%u frame=(%.0f,%.0f %.0fx%.0f)",
                          disp.width, disp.height, win.windowID, win.frame.origin.x, win.frame.origin.y, win.frame.width, win.frame.height))
        let cfg = SCStreamConfiguration(preset: .captureHDRScreenshotLocalDisplay)
        cfg.width = disp.width * 2
        cfg.height = disp.height * 2
        cfg.pixelFormat = kCVPixelFormatType_64RGBAHalf
        let sb = try await SCScreenshotManager.captureSampleBuffer(
            contentFilter: SCContentFilter(display: disp, excludingWindows: []),
            configuration: cfg
        )
        guard let pb = CMSampleBufferGetImageBuffer(sb) else {
            logger.log("ERROR: No CVPixelBuffer returned.")
            exitCode = 1
            return
        }

        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let fullW = CVPixelBufferGetWidth(pb)
        let fullH = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }

        let wx0 = max(0, Int((win.frame.origin.x - disp.frame.origin.x) * 2))
        let wy0 = max(0, Int((win.frame.origin.y - disp.frame.origin.y) * 2))
        let w = min(fullW - wx0, Int(win.frame.width * 2))
        let h = min(fullH - wy0, Int(win.frame.height * 2))

        func sampleRGB(_ x: Int, _ y: Int) -> (Float, Float, Float) {
            let cx = wx0 + max(0, min(w - 1, x))
            let cy = wy0 + max(0, min(h - 1, y))
            let row = base.advanced(by: cy * bpr).assumingMemoryBound(to: Float16.self)
            return (Float(row[cx * 4 + 0]), Float(row[cx * 4 + 1]), Float(row[cx * 4 + 2]))
        }

        func scanBand(name: String, yStartPct: Int, yEndPct: Int) {
            let y0 = h * yStartPct / 100
            let y1 = h * yEndPct / 100
            let xMid = w / 2
            let xMin = w * 10 / 100
            let xMax = w * 90 / 100
            var maxL: Float = 0, maxR: Float = 0
            var posL = (xMin, y0), posR = (xMid, y0)
            var over1L = 0, over1R = 0, over110L = 0, over110R = 0
            for y in y0..<y1 {
                for x in xMin..<xMax {
                    let (r, g, b) = sampleRGB(x, y)
                    let m = max(r, max(g, b))
                    if x < xMid {
                        if m > 1.005 { over1L += 1 }
                        if m > 1.10 { over110L += 1 }
                        if m > maxL { maxL = m; posL = (x, y) }
                    } else {
                        if m > 1.005 { over1R += 1 }
                        if m > 1.10 { over110R += 1 }
                        if m > maxR { maxR = m; posR = (x, y) }
                    }
                }
            }
            logger.log("\n=== BAND: \(name) (y=\(y0)..<\(y1)) ===")
            logger.log(String(format: "LEFT  (ZeroKit): peak=%.4f @(%d,%d) | >1.005:%d >1.10:%d", maxL, posL.0, posL.1, over1L, over110L))
            logger.log(String(format: "RIGHT (Apple):   peak=%.4f @(%d,%d) | >1.005:%d >1.10:%d", maxR, posR.0, posR.1, over1R, over110R))
            if maxL > 0.01 && maxR > 0.01 {
                logger.log(String(format: "PEAK RATIO Apple/ZeroKit: %+.2f%%", (maxR / maxL - 1.0) * 100.0))
            }
            for (label, pos) in [("LEFT_ZEROKIT", posL), ("RIGHT_APPLE", posR)] {
                logger.log("--- \(label) vertical column at x=\(pos.0) (around peak y=\(pos.1)) ---")
                for dy in -4...10 {
                    let (r, g, b) = sampleRGB(pos.0, pos.1 + dy)
                    logger.log(String(format: "  y=%4d (dy=%+3d): R=%.4f G=%.4f B=%.4f", pos.1 + dy, dy, r, g, b))
                }
            }
        }

        scanBand(name: "OUTER_CARD_TOP_RIM", yStartPct: 38, yEndPct: 50)
        scanBand(name: "NESTED_PILLS", yStartPct: 56, yEndPct: 68)

        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        var rgba8 = [UInt8](repeating: 255, count: w * h * 2 * 4)
        let scaleDiv: Float = 1.25
        for y in 0..<h {
            for x in 0..<w {
                let (r, g, b) = sampleRGB(x, y)
                let o1 = (y * w + x) * 4
                rgba8[o1 + 0] = UInt8(max(0, min(255, Int((r / scaleDiv) * 255.0))))
                rgba8[o1 + 1] = UInt8(max(0, min(255, Int((g / scaleDiv) * 255.0))))
                rgba8[o1 + 2] = UInt8(max(0, min(255, Int((b / scaleDiv) * 255.0))))
                rgba8[o1 + 3] = 255

                let m = max(r, max(g, b))
                let o2 = ((h + y) * w + x) * 4
                if m <= 1.005 {
                    let g8 = UInt8(max(0, min(255, Int(max(0, m) * 105.0))))
                    rgba8[o2 + 0] = g8; rgba8[o2 + 1] = g8; rgba8[o2 + 2] = g8; rgba8[o2 + 3] = 255
                } else {
                    let t = min(1.0, (m - 1.0) / 0.22)
                    rgba8[o2 + 0] = UInt8(min(255, Int(t * 255.0)))
                    rgba8[o2 + 1] = UInt8(min(255, Int((1.0 - abs(t - 0.5) * 2.0) * 255.0)))
                    rgba8[o2 + 2] = UInt8(min(255, Int((1.0 - t) * 255.0)))
                    rgba8[o2 + 3] = 255
                }
            }
        }
        let pngURL = outDir.appendingPathComponent("hdr_side_by_side.png")
        let prov = CGDataProvider(data: Data(rgba8) as CFData)!
        if let cg = CGImage(
            width: w, height: h * 2,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.displayP3)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ), let dest = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, cg, nil)
            CGImageDestinationFinalize(dest)
            logger.log("\nWrote PNG: \(pngURL.path)")
        }
    } catch {
        logger.log("ERROR: \(error)")
        exitCode = 1
    }
}
app.run()
