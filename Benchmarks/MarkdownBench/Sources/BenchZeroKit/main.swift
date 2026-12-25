import AppKit
import BenchShared
import Foundation
import QuartzCore
import ZeroKitCore
import ZeroKitMac
import ZeroKitShowcaseKit
import simd

@MainActor
final class ZeroKitBenchController: ZeroKitPageController {
    let lab: Markdown100MBLab
    weak var canvas: ZeroKitCanvasView?
    weak var window: NSWindow?
    var hasRenderedFirstFrame = false
    var onFirstFrame: (() -> Void)?

    init(preindexed: Markdown100MBLab.PreindexedMarkdown) {
        self.lab = Markdown100MBLab(empty: true)
        self.lab.showToolbar = false
        self.lab.installPreindexed(preindexed)
    }

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        lab.step(dt: dt)
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}

    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        ctx.backdrop.style = BackdropStyle.solid.rawValue
        ctx.backdrop.baseColor = ctx.palette.canvasBg
        lab.buildScene(
            ctx: ctx,
            rect: CGRect(origin: .zero, size: viewportPt),
            hoveredID: nil,
            showSwiftUITwin: false,
            isIdleSuspended: false,
            showCaret: false,
            isScrollTestRunning: true,
            device: canvas?.compositor.device
        )
        if !hasRenderedFirstFrame {
            hasRenderedFirstFrame = true
            onFirstFrame?()
        }
    }
}

@MainActor
final class BenchRunner: NSObject, NSApplicationDelegate {
    private let processStart = CACurrentMediaTime()
    private let fixtureURL: URL
    private let outputJSON: URL?
    private let stageConfig = BenchTelemetry.windowStageConfig()
    private var window: NSWindow?
    private var canvas: ZeroKitCanvasView?
    private var controller: ZeroKitBenchController?
    private var displayLink: CADisplayLink?

    private enum Phase { case warmupFirst, scrub, resize, settle, done }
    private var phase: Phase = .warmupFirst
    private var phaseStart: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private var scrubIntervals: [Double] = []
    private var scrubWork: [Double] = []
    private var scrubCPUWork: [Double] = []
    private var resizeIntervals: [Double] = []
    private var resizeWork: [Double] = []
    private var resizeCPUWork: [Double] = []
    private var scrubBlankFrames: Int = 0
    private var scrubRingSummary: FrameTimingSummary?
    private var resizeRingSummary: FrameTimingSummary?
    private var vsyncMs: Double = 16.667
    private var scrubDur: Double = 0
    private var resizeDur: Double = 0
    private var firstFrameMs: Double = 0
    private var peakMiB: Double = 0
    private var searchMatches: Int = 0
    private var searchMs: Double = 0
    private var tickIndex: Int = 0

    private let teleports: [Float] = [
        0.0, 0.99, 0.12, 0.87, 0.50, 0.995, 0.03, 0.94,
        0.25, 0.78, 0.36, 0.64, 0.01, 0.97, 0.44, 0.56
    ]

    init(fixtureURL: URL, outputJSON: URL?) {
        self.fixtureURL = fixtureURL
        self.outputJSON = outputJSON
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let prof = ProcessInfo.processInfo.environment["ZEROKIT_PROFILE_STARTUP"] == "1"
        func pmark(_ s: String) {
            if prof { fputs(String(format: "[Prof] %6.2f ms  %@\n", (CACurrentMediaTime() - processStart) * 1000.0, s), stderr) }
        }
        pmark("didFinishLaunching")
        do {
            let initW = stageConfig.frame?.width ?? 1120
            let initH = stageConfig.frame?.height ?? 760
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: initW, height: initH),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "MarkdownBench — ZeroKit"
            pmark("NSWindow.init")
            let cv = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: initW, height: initH))
            pmark("ZeroKitCanvasView.init (precomp=\(cv.compositor.resources.precompiledMetallibLoaded) arch=\(cv.compositor.resources.psoArchiveLoadedFromDisk))")
            guard let pre = Markdown100MBLab.preindexMarkdownFile(at: fixtureURL) else {
                throw NSError(domain: "BenchZeroKit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to preindex \(fixtureURL.path)"])
            }
            let ctrl = ZeroKitBenchController(preindexed: pre)
            pmark("indexed (indexMs=\(String(format: "%.1f", ctrl.lab.coldIndexMs)) blocks=\(ctrl.lab.blocks.count))")
            cv.followSystemAppearance = false
            cv.isLightMode = false
            cv.controller = ctrl
            ctrl.canvas = cv
            ctrl.window = win
            win.contentView = cv
            self.window = win
            self.canvas = cv
            self.controller = ctrl

            ctrl.onFirstFrame = { [weak self] in
                guard let self, self.firstFrameMs == 0 else { return }
                self.firstFrameMs = (CACurrentMediaTime() - self.processStart) * 1000.0
            }

            if let stageFrame = stageConfig.frame {
                win.setFrame(stageFrame, display: false, animate: false)
            } else {
                win.center()
            }
            win.orderFrontRegardless()
            if !stageConfig.skipActivate {
                win.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            pmark("makeKeyAndOrderFront")
            // Pause internal displayLink so BenchRunner's CADisplayLink owns single-submit pacing,
            // and record coldOpenToFirstFrameMs strictly AFTER synchronous render submission completes
            // (matching AppKit's post-displayIfNeeded() milestone).
            _ = cv.renderNowSynchronously(settleIdle: true)
            firstFrameMs = (CACurrentMediaTime() - processStart) * 1000.0
            cv.settleIdleIfInactive(renderFinalIdleFrame: false)
            pmark("firstFrameRendered")
            peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB())

            // Start scrub phase on CADisplayLink with clean per-phase presentation & GPU timing ring
            ctrl.lab.blankFrameCount = 0
            cv.compositor.timingRing.reset()
            phase = .scrub
            phaseStart = CACurrentMediaTime()
            lastTick = phaseStart
            let dl = cv.displayLink(target: self, selector: #selector(onVSync(_:)))
            dl.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            if let fps = win.screen?.maximumFramesPerSecond, fps > 0 { vsyncMs = 1000.0 / Double(fps) }
            dl.add(to: .main, forMode: .common)
            self.displayLink = dl
        } catch {
            fputs("BenchZeroKit error: \(error)\n", stderr)
            exit(1)
        }
    }

    @objc private func onVSync(_ link: CADisplayLink) {
        guard let ctrl = controller, let cv = canvas, let win = window else { return }
        let now = CACurrentMediaTime()
        let dtMs = (now - lastTick) * 1000.0
        lastTick = now
        tickIndex += 1
        if tickIndex % 15 == 0 {
            peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB())
        }

        switch phase {
        case .scrub:
            let elapsed = now - phaseStart
            if tickIndex > 1 { scrubIntervals.append(dtMs) }
            if elapsed >= 3.0 {
                scrubDur = elapsed
                scrubBlankFrames = ctrl.lab.blankFrameCount
                scrubRingSummary = cv.compositor.timingRing.summary()
                cv.compositor.timingRing.reset()
                phase = .resize
                phaseStart = now
                lastTick = now
                tickIndex = 0
                cv.isProgrammaticLiveResize = true
                return
            }
            let frac: Float
            if elapsed < 1.5 {
                frac = Float(0.5 - 0.5 * cos(elapsed * 4.2))
            } else {
                let slot = max(0, Int((elapsed - 1.5) / 0.033333))
                frac = teleports[slot % teleports.count]
            }
            // Single synchronous GPU frame submit per vsync (never resets presentation baseline mid-phase!).
            // Measure BOTH unadjusted wall time AND Darwin CLOCK_THREAD_CPUTIME_ID identically across all frameworks.
            let w0 = CACurrentMediaTime()
            let c0 = BenchTelemetry.threadCPUTimeMs()
            ctrl.lab.scroll.snapTo(ctrl.lab.scroll.maxOffset * frac)
            let submitted = cv.renderNowSynchronously(settleIdle: false)
            let wallMs = (CACurrentMediaTime() - w0) * 1000.0
            let cpuMs = max(0.0, BenchTelemetry.threadCPUTimeMs() - c0)
            if submitted {
                scrubWork.append(wallMs)
                scrubCPUWork.append(cpuMs)
            }

        case .resize:
            let elapsed = now - phaseStart
            if tickIndex > 1 { resizeIntervals.append(dtMs) }
            if elapsed >= 3.0 {
                resizeDur = elapsed
                resizeRingSummary = cv.compositor.timingRing.summary()
                cv.isProgrammaticLiveResize = false
                let f = win.frame
                let baseW = stageConfig.frame?.width ?? 1120
                let baseH = stageConfig.frame?.height ?? 760
                win.setFrame(NSRect(x: stageConfig.frame?.minX ?? f.minX, y: stageConfig.frame?.minY ?? f.minY, width: baseW, height: baseH), display: true, animate: false)
                // Run full-buffer search
                let tS0 = CACurrentMediaTime()
                searchMatches = ctrl.lab.runFullBufferSearchSync(query: "pageCache")
                searchMs = (CACurrentMediaTime() - tS0) * 1000.0
                peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB())

                // Settle idle for 2.0s before measuring settled physical footprint
                link.invalidate()
                displayLink = nil
                cv.settleIdleIfInactive(renderFinalIdleFrame: true)
                phase = .settle
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.finishAndExit()
                }
                return
            }
            let wave = 0.5 - 0.5 * cos(elapsed * 3.4)
            let targetW = round(stageConfig.resizeMinW + wave * (stageConfig.resizeMaxW - stageConfig.resizeMinW))
            let f = win.frame
            let baseH = stageConfig.frame?.height ?? 760
            let w0 = CACurrentMediaTime()
            let c0 = BenchTelemetry.threadCPUTimeMs()
            win.setFrame(NSRect(x: stageConfig.frame?.minX ?? f.minX, y: stageConfig.frame?.minY ?? f.minY, width: targetW, height: baseH), display: true, animate: false)
            resizeWork.append((CACurrentMediaTime() - w0) * 1000.0)
            resizeCPUWork.append(max(0.0, BenchTelemetry.threadCPUTimeMs() - c0))

        default:
            break
        }
    }

    private func finishAndExit() {
        guard let ctrl = controller else { exit(1) }
        let settled = BenchTelemetry.physicalFootprintMiB()
        let scrubRing = scrubRingSummary
        let resizeRing = resizeRingSummary ?? canvas?.compositor.timingRing.summary()
        let hasPresented = (scrubRing?.p50PresentedMs ?? 0) > 0
        let report = BenchRunReport(
            framework: "ZeroKit",
            fixturePath: fixtureURL.path,
            fixtureBytes: ctrl.lab.rawUTF8.count,
            blockCount: ctrl.lab.blocks.count,
            coldOpenToFirstFrameMs: firstFrameMs,
            indexMs: ctrl.lab.coldIndexMs,
            scrubPhase: FrameStats.compute(intervalsMs: scrubIntervals, workMs: scrubWork, cpuWorkMs: scrubCPUWork, durationSec: scrubDur, vsyncMs: vsyncMs),
            blankFrames: scrubBlankFrames,
            resizePhase: FrameStats.compute(intervalsMs: resizeIntervals, workMs: resizeWork, cpuWorkMs: resizeCPUWork, durationSec: resizeDur, vsyncMs: vsyncMs),
            searchMatches: searchMatches,
            searchMs: searchMs,
            nsViewCount: BenchTelemetry.countNSViews(in: window),
            peakFootprintMiB: max(peakMiB, settled),
            settledFootprintMiB: settled,
            presentedP50Ms: hasPresented ? scrubRing?.p50PresentedMs : nil,
            presentedP95Ms: hasPresented ? scrubRing?.p95PresentedMs : nil,
            presentedP99Ms: hasPresented ? scrubRing?.p99PresentedMs : nil,
            presentedDroppedFrames: hasPresented ? scrubRing?.droppedFrames : nil,
            scrubAvgGpuMs: (scrubRing?.avgGpuMs ?? 0) > 0 ? scrubRing?.avgGpuMs : nil,
            scrubP95GpuMs: (scrubRing?.p95GpuMs ?? 0) > 0 ? scrubRing?.p95GpuMs : nil,
            avgGpuMs: (resizeRing?.avgGpuMs ?? 0) > 0 ? resizeRing?.avgGpuMs : nil,
            p95GpuMs: (resizeRing?.p95GpuMs ?? 0) > 0 ? resizeRing?.p95GpuMs : nil
        )
        BenchTelemetry.writeReport(report, to: outputJSON)
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let (fileURL, outURL) = BenchTelemetry.parseArgs()
    let app = NSApplication.shared
    let runner = BenchRunner(fixtureURL: fileURL, outputJSON: outURL)
    app.delegate = runner
    app.setActivationPolicy(.regular)
    app.run()
}
