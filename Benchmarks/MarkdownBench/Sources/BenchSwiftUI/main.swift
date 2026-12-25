import AppKit
import BenchShared
import Foundation
import QuartzCore
import SwiftUI

@MainActor
final class SwiftUIBenchModel: ObservableObject {
    let doc: BenchMarkdownDoc
    @Published var scrollTarget: Int? = nil

    init(doc: BenchMarkdownDoc) {
        self.doc = doc
    }
}

struct SwiftUIMarkdownBenchView: View {
    @ObservedObject var model: SwiftUIBenchModel

    var body: some View {
        // SwiftUI.List eagerly walks all 543k rows on macOS (+320 MB/s -> >3 GB OOM before frame 1);
        // ScrollView + LazyVStack is the only SwiftUI container able to open the 100 MB fixture.
        // Keep the 49k-543k ForEach inside a non-observing child view so changing `scrollTarget`
        // never invalidates or re-diffs the entire LazyVStack body on every vsync!
        ScrollViewReader { proxy in
            ScrollView {
                SwiftUIMarkdownListBody(doc: model.doc)
            }
            .onChange(of: model.scrollTarget) { _, target in
                if let target {
                    proxy.scrollTo(target, anchor: .top)
                }
            }
        }
        .background(Color(red: 0.055, green: 0.060, blue: 0.075))
        .preferredColorScheme(.dark)
    }
}

private struct SwiftUIMarkdownListBody: View {
    let doc: BenchMarkdownDoc

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(0..<doc.blocks.count, id: \.self) { i in
                let blk = doc.blocks[i]
                let txt = doc.decodeBlock(i)
                SwiftUIBenchBlockRow(block: blk, text: txt)
                    .id(i)
            }
        }
        .padding(24)
    }
}

private enum BenchCodeRegex {
    static let type = try! NSRegularExpression(pattern: #"\b[A-Z][A-Za-z0-9_]*\b"#)
    static let keyword = try! NSRegularExpression(pattern: #"\b(let|var|const|func|function|return|if|else|for|while|in|guard|struct|class|enum|interface|type|export|private|public|readonly|import|from|new|async|await|true|false|nil|null)\b"#)
    static let number = try! NSRegularExpression(pattern: #"\b[0-9]+(\.[0-9]+)?\b"#)
    static let string = try! NSRegularExpression(pattern: #"(`[^`]*`|"[^"]*"|'[^']*')"#)
    static let comment = try! NSRegularExpression(pattern: #"//[^\n]*"#)
}

private func benchHighlightCode(_ code: String) -> AttributedString {
    var result = AttributedString(code)
    result.foregroundColor = Color.white.opacity(0.88)
    let kwColor = Color(red: 0.99, green: 0.44, blue: 0.69)
    let strColor = Color(red: 0.99, green: 0.50, blue: 0.44)
    let cmtColor = Color(red: 0.52, green: 0.58, blue: 0.65)
    let numColor = Color(red: 0.82, green: 0.75, blue: 0.41)
    let typeColor = Color(red: 0.47, green: 0.83, blue: 0.96)
    let ns = code as NSString
    let fullRange = NSRange(location: 0, length: ns.length)
    func applyRegex(_ re: NSRegularExpression, color: Color) {
        for m in re.matches(in: code, range: fullRange) {
            if let r = Range(m.range, in: code),
               let ar0 = AttributedString.Index(r.lowerBound, within: result),
               let ar1 = AttributedString.Index(r.upperBound, within: result) {
                result[ar0..<ar1].foregroundColor = color
            }
        }
    }
    applyRegex(BenchCodeRegex.type, color: typeColor)
    applyRegex(BenchCodeRegex.keyword, color: kwColor)
    applyRegex(BenchCodeRegex.number, color: numColor)
    applyRegex(BenchCodeRegex.string, color: strColor)
    applyRegex(BenchCodeRegex.comment, color: cmtColor)
    return result
}

struct SwiftUIBenchBlockRow: View {
    let block: BenchBlock
    let text: String

    private func inlineMarkdown(_ raw: String) -> AttributedString {
        var opts = AttributedString.MarkdownParsingOptions()
        opts.interpretedSyntax = .inlineOnlyPreservingWhitespace
        guard var attr = try? AttributedString(markdown: raw, options: opts) else {
            return AttributedString(raw)
        }
        for run in attr.runs where run.inlinePresentationIntent?.contains(.code) == true {
            attr[run.range].font = .system(size: 11.5, design: .monospaced)
            attr[run.range].backgroundColor = Color.white.opacity(0.11)
        }
        return attr
    }

    var body: some View {
        Group {
            switch block.kind {
            case .h1:
                Text(text.drop(while: { $0 == "#" || $0 == " " }))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.top, 8)
            case .h2:
                Text(text.drop(while: { $0 == "#" || $0 == " " }))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.top, 6)
            case .h3:
                Text(text.drop(while: { $0 == "#" || $0 == " " }))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.blue)
                    .padding(.top, 4)
            case .codeBlock:
                VStack(alignment: .leading, spacing: 4) {
                    Text(block.lang)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(benchHighlightCode(text))
                        .font(.system(size: 11.5, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            case .quote:
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.blue.opacity(0.7)).frame(width: 3)
                    Text(inlineMarkdown(String(text.drop(while: { $0 == ">" || $0 == " " }))))
                        .font(.system(size: 12.5))
                        .italic()
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            case .divider:
                Divider().padding(.vertical, 4)
            default:
                Text(inlineMarkdown(text))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
final class SwiftUIBenchRunner: NSObject, NSApplicationDelegate {
    private let processStart = CACurrentMediaTime()
    private let fixtureURL: URL
    private let outputJSON: URL?
    private let stageConfig = BenchTelemetry.windowStageConfig()
    private var model: SwiftUIBenchModel?
    private var window: NSWindow?
    private var hostView: NSHostingView<SwiftUIMarkdownBenchView>?
    private var displayLink: CADisplayLink?

    private enum Phase { case scrub, resize, settle }
    private var phase: Phase = .scrub
    private var phaseStart: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0
    private var scrubIntervals: [Double] = []
    private var scrubWork: [Double] = []
    private var scrubCPUWork: [Double] = []
    private var resizeIntervals: [Double] = []
    private var resizeWork: [Double] = []
    private var resizeCPUWork: [Double] = []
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
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let doc = try BenchMarkdownDoc(fileURL: fixtureURL)
            let m = SwiftUIBenchModel(doc: doc)
            self.model = m

            let initW = stageConfig.frame?.width ?? 1120
            let initH = stageConfig.frame?.height ?? 760
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: initW, height: initH),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "MarkdownBench — SwiftUI"
            win.appearance = NSAppearance(named: .darkAqua)
            let host = NSHostingView(rootView: SwiftUIMarkdownBenchView(model: m))
            win.contentView = host
            self.window = win
            self.hostView = host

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
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            firstFrameMs = (CACurrentMediaTime() - processStart) * 1000.0
            peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB())

            phase = .scrub
            phaseStart = CACurrentMediaTime()
            lastTick = phaseStart
            let dl = host.displayLink(target: self, selector: #selector(onVSync(_:)))
            dl.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            if let fps = win.screen?.maximumFramesPerSecond, fps > 0 { vsyncMs = 1000.0 / Double(fps) }
            dl.add(to: .main, forMode: .common)
            self.displayLink = dl
        } catch {
            fputs("BenchSwiftUI error: \(error)\n", stderr)
            exit(1)
        }
    }

    @objc private func onVSync(_ link: CADisplayLink) {
        guard let m = model, let win = window, let host = hostView else { return }
        let now = CACurrentMediaTime()
        let dtMs = (now - lastTick) * 1000.0
        lastTick = now
        tickIndex += 1
        if tickIndex % 15 == 0 { peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB()) }

        switch phase {
        case .scrub:
            let elapsed = now - phaseStart
            if tickIndex > 1 { scrubIntervals.append(dtMs) }
            if elapsed >= 3.0 {
                scrubDur = elapsed
                phase = .resize
                phaseStart = now
                lastTick = now
                tickIndex = 0
                return
            }
            let frac: Float = (elapsed < 1.5) ? Float(0.5 - 0.5 * cos(elapsed * 4.2)) : teleports[max(0, Int((elapsed - 1.5) / 0.033333)) % teleports.count]
            let w0 = CACurrentMediaTime()
            let c0 = BenchTelemetry.threadCPUTimeMs()
            let targetRow = min(max(0, m.doc.blocks.count - 1), Int(frac * Float(max(1, m.doc.blocks.count - 1))))
            m.scrollTarget = targetRow
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            scrubWork.append((CACurrentMediaTime() - w0) * 1000.0)
            scrubCPUWork.append(max(0.0, BenchTelemetry.threadCPUTimeMs() - c0))

        case .resize:
            let elapsed = now - phaseStart
            if tickIndex > 1 { resizeIntervals.append(dtMs) }
            if elapsed >= 3.0 {
                resizeDur = elapsed
                let f = win.frame
                let baseW = stageConfig.frame?.width ?? 1120
                let baseH = stageConfig.frame?.height ?? 760
                win.setFrame(NSRect(x: stageConfig.frame?.minX ?? f.minX, y: stageConfig.frame?.minY ?? f.minY, width: baseW, height: baseH), display: true, animate: false)
                let (hits, ms) = m.doc.searchASCIIICase("pageCache")
                searchMatches = hits.count
                searchMs = ms
                peakMiB = max(peakMiB, BenchTelemetry.physicalFootprintMiB())
                link.invalidate()
                displayLink = nil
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
            host.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            resizeWork.append((CACurrentMediaTime() - w0) * 1000.0)
            resizeCPUWork.append(max(0.0, BenchTelemetry.threadCPUTimeMs() - c0))

        case .settle:
            break
        }
    }

    private func finishAndExit() {
        guard let m = model else { exit(1) }
        let settled = BenchTelemetry.physicalFootprintMiB()
        let report = BenchRunReport(
            framework: "SwiftUI",
            fixturePath: fixtureURL.path,
            fixtureBytes: m.doc.rawUTF8.count,
            blockCount: m.doc.blocks.count,
            coldOpenToFirstFrameMs: firstFrameMs,
            indexMs: m.doc.indexMs,
            scrubPhase: FrameStats.compute(intervalsMs: scrubIntervals, workMs: scrubWork, cpuWorkMs: scrubCPUWork, durationSec: scrubDur, vsyncMs: vsyncMs),
            blankFrames: -1,
            resizePhase: FrameStats.compute(intervalsMs: resizeIntervals, workMs: resizeWork, cpuWorkMs: resizeCPUWork, durationSec: resizeDur, vsyncMs: vsyncMs),
            searchMatches: searchMatches,
            searchMs: searchMs,
            nsViewCount: BenchTelemetry.countNSViews(in: window),
            peakFootprintMiB: max(peakMiB, settled),
            settledFootprintMiB: settled
        )
        BenchTelemetry.writeReport(report, to: outputJSON)
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let (fileURL, outURL) = BenchTelemetry.parseArgs()
    let app = NSApplication.shared
    let runner = SwiftUIBenchRunner(fixtureURL: fileURL, outputJSON: outURL)
    app.delegate = runner
    app.setActivationPolicy(.regular)
    app.run()
}
