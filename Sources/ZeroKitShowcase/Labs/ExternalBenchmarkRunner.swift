import AppKit
import Foundation

/// Runs the real standalone Release benchmark processes (`BenchZeroKit`, `LegendMarkdown.app`,
/// `BenchAppKit`, `BenchSwiftUI`) directly from `ZeroKitShowcase.app`, positioning their windows
/// cleanly on screen for either a Sequential Verified 4-Way Suite or a Side-by-Side Live Race.
@MainActor
public final class ExternalBenchmarkRunner {
    public enum Framework: String, CaseIterable, Identifiable, Sendable {
        case zerokit
        case legendlist
        case appkit
        case swiftui

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .zerokit: return "ZeroKit (Metal)"
            case .legendlist: return "LegendList (RN)"
            case .appkit: return "AppKit (NSTableView)"
            case .swiftui: return "SwiftUI (LazyVStack)"
            }
        }

        public var shortName: String {
            switch self {
            case .zerokit: return "ZeroKit"
            case .legendlist: return "LegendList"
            case .appkit: return "AppKit"
            case .swiftui: return "SwiftUI"
            }
        }
    }

    public struct PhaseStats: Decodable, Sendable {
        public let frames: Int
        public let durationSec: Double
        public let fps: Double
        public let p50Ms: Double
        public let p95Ms: Double
        public let p99Ms: Double
        public let maxMs: Double
        public let workP50Ms: Double
        public let workP95Ms: Double
        public let workMaxMs: Double
        public let droppedFrames: Int
    }

    public struct Report: Decodable, Sendable {
        public let framework: String
        public let fixturePath: String
        public let fixtureBytes: Int
        public let blockCount: Int
        public let coldOpenToFirstFrameMs: Double
        public let indexMs: Double
        public let scrubPhase: PhaseStats
        public let blankFrames: Int
        public let resizePhase: PhaseStats
        public let searchMatches: Int
        public let searchMs: Double
        public let nsViewCount: Int
        public let peakFootprintMiB: Double
        public let settledFootprintMiB: Double
    }

    public enum RowState: Sendable {
        case idle
        case queued
        case running(pid: Int32, startedAt: CFTimeInterval)
        case completed(Report)
        case timedOut(seconds: Double)
        case failed(String)
        case unavailable(String)
    }

    public struct HelperPaths: Sendable {
        public let benchZeroKit: URL?
        public let benchAppKit: URL?
        public let benchSwiftUI: URL?
        public let benchGenFixtures: URL?
        public let legendMarkdownBin: URL?
        public let legendHarnessDylib: URL?
    }

    public private(set) var selectedSizeMB: Int = 100
    public private(set) var isRunning: Bool = false
    public private(set) var statusMessage: String = "Launch real separate Release processes to measure cold open, scrub blanks, resize p95 & isolated RAM."
    public private(set) var activeModeLabel: String = ""
    public private(set) var lastRunWasRace: Bool = false
    public private(set) var rowStatesBySize: [Int: [Framework: RowState]] = [
        10: [:],
        100: [:]
    ]

    public var onUpdate: (() -> Void)?

    private var activeProcesses: [Process] = []
    private var runGeneration: UInt64 = 0
    private var pollTimer: Timer?

    public init() {
        refreshAvailability()
    }

    public func setSizeMB(_ mb: Int) {
        guard mb == 10 || mb == 100 else { return }
        selectedSizeMB = mb
        refreshAvailability()
        onUpdate?()
    }

    public func state(for fw: Framework) -> RowState {
        rowStatesBySize[selectedSizeMB]?[fw] ?? .idle
    }

    public func isHelperAvailable(_ fw: Framework) -> Bool {
        let h = resolveHelpers()
        switch fw {
        case .zerokit: return h.benchZeroKit != nil
        case .legendlist: return h.legendMarkdownBin != nil && h.legendHarnessDylib != nil
        case .appkit: return h.benchAppKit != nil
        case .swiftui: return h.benchSwiftUI != nil
        }
    }

    private static var repoRootURL: URL {
        // Sources/ZeroKitShowcase/Labs/ExternalBenchmarkRunner.swift -> repo root (4 levels up)
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    public func resolveHelpers() -> HelperPaths {
        let fm = FileManager.default
        let bundleHelpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let devRelease = Self.repoRootURL.appendingPathComponent("Benchmarks/MarkdownBench/.build/release", isDirectory: true)
        let envLegendApp = ProcessInfo.processInfo.environment["LEGEND_MARKDOWN_APP"].map { URL(fileURLWithPath: $0, isDirectory: true) }

        func findExec(_ name: String) -> URL? {
            let bundled = bundleHelpers.appendingPathComponent(name)
            if fm.isExecutableFile(atPath: bundled.path) { return bundled }
            let dev = devRelease.appendingPathComponent(name)
            if fm.isExecutableFile(atPath: dev.path) { return dev }
            return nil
        }

        func findFile(_ name: String) -> URL? {
            let bundled = bundleHelpers.appendingPathComponent(name)
            if fm.fileExists(atPath: bundled.path) { return bundled }
            let dev = devRelease.appendingPathComponent(name)
            if fm.fileExists(atPath: dev.path) { return dev }
            return nil
        }

        let legendBin: URL? = {
            var candidates: [URL] = [
                bundleHelpers.appendingPathComponent("LegendMarkdown.app/Contents/MacOS/LegendMarkdown")
            ]
            if let envApp = envLegendApp {
                candidates.append(envApp.appendingPathComponent("Contents/MacOS/LegendMarkdown"))
            }
            return candidates.first { fm.isExecutableFile(atPath: $0.path) }
        }()

        return HelperPaths(
            benchZeroKit: findExec("BenchZeroKit"),
            benchAppKit: findExec("BenchAppKit"),
            benchSwiftUI: findExec("BenchSwiftUI"),
            benchGenFixtures: findExec("BenchGenFixtures"),
            legendMarkdownBin: legendBin,
            legendHarnessDylib: findFile("libBenchLegendMarkdown.dylib")
        )
    }

    private func refreshAvailability() {
        for mb in [10, 100] {
            var map = rowStatesBySize[mb] ?? [:]
            for fw in Framework.allCases {
                if case .idle = (map[fw] ?? .idle), !isHelperAvailable(fw) {
                    map[fw] = .unavailable("Not bundled")
                }
            }
            rowStatesBySize[mb] = map
        }
    }

    public func stop() {
        runGeneration &+= 1
        let procs = activeProcesses
        activeProcesses.removeAll()
        for p in procs where p.isRunning {
            p.terminate()
        }
        pollTimer?.invalidate()
        pollTimer = nil
        if isRunning {
            isRunning = false
            activeModeLabel = ""
            statusMessage = "Benchmark cancelled."
            for fw in Framework.allCases {
                if let st = rowStatesBySize[selectedSizeMB]?[fw] {
                    switch st {
                    case .running, .queued:
                        rowStatesBySize[selectedSizeMB]?[fw] = .idle
                    default:
                        break
                    }
                }
            }
            onUpdate?()
        }
    }

    /// Runs ZeroKit → LegendList → AppKit → SwiftUI strictly one-by-one in a pinned center stage window
    /// so every app gets 100% isolated CPU/GPU, cold open, and physical footprint measurements.
    public func runSequentialSuite(anchorWindow: NSWindow?) {
        stop()
        let sizeMB = selectedSizeMB
        let helpers = resolveHelpers()
        let gen = runGeneration
        isRunning = true
        lastRunWasRace = false
        activeModeLabel = "4-Way Verified (\(sizeMB) MB)"
        statusMessage = "Preparing synthetic \(sizeMB) MB Markdown fixture…"

        var initialStates: [Framework: RowState] = [:]
        for fw in Framework.allCases {
            initialStates[fw] = isHelperAvailable(fw) ? .queued : .unavailable("Helper not bundled")
        }
        rowStatesBySize[sizeMB] = initialStates
        startPollTimer()
        onUpdate?()

        let screenFrame = (anchorWindow?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1512, height: 920)
        let stageW = min(1120.0, max(760.0, floor(screenFrame.width - 80)))
        let stageH = min(760.0, max(540.0, floor(screenFrame.height - 96)))
        let stageX = floor(screenFrame.minX + (screenFrame.width - stageW) * 0.5)
        let stageY = floor(screenFrame.minY + (screenFrame.height - stageH) * 0.5)
        let stageRect = NSRect(x: stageX, y: stageY, width: stageW, height: stageH)
        let minResizeW = min(820.0, max(560.0, floor(stageW * 0.72)))
        let maxResizeW = min(1440.0, max(stageW, floor(screenFrame.width - 40)))

        Task { [weak self] in
            guard let self else { return }
            guard let fixtureURL = await self.ensureFixtureAsync(sizeMB: sizeMB, helpers: helpers) else {
                guard self.runGeneration == gen else { return }
                self.finishRun(message: "Could not locate or generate synthetic-\(sizeMB)mb.md (missing BenchGenFixtures).", reactivate: anchorWindow)
                return
            }
            guard self.runGeneration == gen else { return }

            var completedCount = 0
            var failedCount = 0
            for fw in Framework.allCases {
                guard self.runGeneration == gen else { return }
                guard self.isHelperAvailable(fw) else { continue }
                self.statusMessage = "Running \(fw.displayName) on \(sizeMB) MB (isolated process)…"
                self.onUpdate?()
                let result = await self.launchSingleHelper(
                    framework: fw,
                    fixtureURL: fixtureURL,
                    helpers: helpers,
                    stageFrame: stageRect,
                    resizeMinW: minResizeW,
                    resizeMaxW: maxResizeW,
                    skipActivate: false,
                    timeoutSec: 38.0,
                    generation: gen,
                    sizeMB: sizeMB
                )
                guard self.runGeneration == gen else { return }
                self.rowStatesBySize[sizeMB]?[fw] = result
                if case .completed = result { completedCount += 1 } else { failedCount += 1 }
                self.onUpdate?()
                try? await Task.sleep(for: .milliseconds(450))
            }

            guard self.runGeneration == gen else { return }
            let summaryMsg = failedCount == 0
                ? "Completed \(completedCount)-way \(sizeMB) MB suite (isolated Release processes)."
                : "Suite finished on \(sizeMB) MB: \(completedCount) completed, \(failedCount) failed/timed out."
            self.finishRun(message: summaryMsg, reactivate: anchorWindow)
        }
    }

    /// Launches ZeroKit (left half) AND the selected rival (right half) at the exact same instant
    /// as two real separate OS processes for a live side-by-side race on screen.
    public func runHeadToHeadRace(rival: Framework, anchorWindow: NSWindow?) {
        guard rival != .zerokit else { return }
        stop()
        let sizeMB = selectedSizeMB
        let helpers = resolveHelpers()
        guard isHelperAvailable(.zerokit) && isHelperAvailable(rival) else {
            statusMessage = "Missing helper binary for ZeroKit or \(rival.shortName)."
            onUpdate?()
            return
        }

        let gen = runGeneration
        isRunning = true
        lastRunWasRace = true
        activeModeLabel = "Live Race: ZeroKit vs \(rival.shortName) (\(sizeMB) MB)"
        statusMessage = "Preparing \(sizeMB) MB fixture for simultaneous side-by-side race…"

        rowStatesBySize[sizeMB]?[.zerokit] = .queued
        rowStatesBySize[sizeMB]?[rival] = .queued
        startPollTimer()
        onUpdate?()

        let screenFrame = (anchorWindow?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1512, height: 920)
        let gutter: CGFloat = 16
        let outerPad: CGFloat = 14
        let halfW = max(460.0, floor((screenFrame.width - outerPad * 2 - gutter) * 0.5))
        let stageH = min(780.0, max(520.0, floor(screenFrame.height - 72)))
        let stageY = floor(screenFrame.minY + (screenFrame.height - stageH) * 0.5)
        let leftRect = NSRect(x: screenFrame.minX + outerPad, y: stageY, width: halfW, height: stageH)
        let rightRect = NSRect(x: leftRect.maxX + gutter, y: stageY, width: halfW, height: stageH)
        let minResizeW = max(380.0, floor(halfW * 0.68))
        let maxResizeW = halfW

        Task { [weak self] in
            guard let self else { return }
            guard let fixtureURL = await self.ensureFixtureAsync(sizeMB: sizeMB, helpers: helpers) else {
                guard self.runGeneration == gen else { return }
                self.finishRun(message: "Could not locate or generate synthetic-\(sizeMB)mb.md.", reactivate: anchorWindow)
                return
            }
            guard self.runGeneration == gen else { return }

            self.statusMessage = "Racing ZeroKit (left) vs \(rival.shortName) (right) live on \(sizeMB) MB…"
            self.onUpdate?()

            async let leftRes = self.launchSingleHelper(
                framework: .zerokit,
                fixtureURL: fixtureURL,
                helpers: helpers,
                stageFrame: leftRect,
                resizeMinW: minResizeW,
                resizeMaxW: maxResizeW,
                skipActivate: false,
                timeoutSec: 38.0,
                generation: gen,
                sizeMB: sizeMB
            )
            async let rightRes = self.launchSingleHelper(
                framework: rival,
                fixtureURL: fixtureURL,
                helpers: helpers,
                stageFrame: rightRect,
                resizeMinW: minResizeW,
                resizeMaxW: maxResizeW,
                skipActivate: true,
                timeoutSec: 38.0,
                generation: gen,
                sizeMB: sizeMB
            )

            let (rLeft, rRight) = await (leftRes, rightRes)
            guard self.runGeneration == gen else { return }
            self.rowStatesBySize[sizeMB]?[.zerokit] = rLeft
            self.rowStatesBySize[sizeMB]?[rival] = rRight
            self.finishRun(message: "Side-by-side race complete: ZeroKit vs \(rival.shortName) (\(sizeMB) MB).", reactivate: anchorWindow)
        }
    }

    private func startPollTimer() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.onUpdate?()
            }
        }
    }

    private func finishRun(message: String, reactivate window: NSWindow?) {
        pollTimer?.invalidate()
        pollTimer = nil
        isRunning = false
        activeModeLabel = ""
        statusMessage = message
        onUpdate?()
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func ensureFixtureAsync(sizeMB: Int, helpers: HelperPaths) async -> URL? {
        let expectedBytes = sizeMB * 1024 * 1024
        let cacheDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/ZeroKitShowcase/fixtures", isDirectory: true)
        let targetURL = cacheDir.appendingPathComponent("synthetic-\(sizeMB)mb.md")
        let fm = FileManager.default

        if let attrs = try? fm.attributesOfItem(atPath: targetURL.path),
           let sz = (attrs[.size] as? NSNumber)?.intValue,
           sz == expectedBytes {
            return targetURL
        }

        // Check pre-generated repo fixture first for instant copy
        let repoFixture = Self.repoRootURL.appendingPathComponent("Benchmarks/fixtures/synthetic-\(sizeMB)mb.md")
        if let attrs = try? fm.attributesOfItem(atPath: repoFixture.path),
           let sz = (attrs[.size] as? NSNumber)?.intValue,
           sz == expectedBytes {
            try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            try? fm.removeItem(at: targetURL)
            if (try? fm.copyItem(at: repoFixture, to: targetURL)) != nil {
                return targetURL
            }
            return repoFixture
        }

        guard let genBin = helpers.benchGenFixtures else { return nil }
        try? fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = genBin
                p.arguments = [cacheDir.path]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do {
                    try p.run()
                    p.waitUntilExit()
                    if p.terminationStatus == 0 && FileManager.default.fileExists(atPath: targetURL.path) {
                        cont.resume(returning: targetURL)
                    } else {
                        cont.resume(returning: nil)
                    }
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func launchSingleHelper(
        framework: Framework,
        fixtureURL: URL,
        helpers: HelperPaths,
        stageFrame: NSRect,
        resizeMinW: CGFloat,
        resizeMaxW: CGFloat,
        skipActivate: Bool,
        timeoutSec: Double,
        generation: UInt64,
        sizeMB: Int
    ) async -> RowState {
        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerokit-showcase-bench", isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let outURL = outDir.appendingPathComponent("\(framework.rawValue)_\(sizeMB)mb_\(UUID().uuidString).json")
        try? FileManager.default.removeItem(at: outURL)

        let proc = Process()
        var env = ProcessInfo.processInfo.environment
        env["BENCH_WINDOW_FRAME"] = String(format: "%.0f,%.0f,%.0f,%.0f", stageFrame.minX, stageFrame.minY, stageFrame.width, stageFrame.height)
        env["BENCH_RESIZE_RANGE"] = String(format: "%.0f,%.0f", resizeMinW, resizeMaxW)
        if skipActivate {
            env["BENCH_SKIP_ACTIVATE"] = "1"
        } else {
            env.removeValue(forKey: "BENCH_SKIP_ACTIVATE")
        }

        var cleanLegendHome: URL? = nil
        switch framework {
        case .zerokit:
            guard let bin = helpers.benchZeroKit else { return .unavailable("Missing BenchZeroKit") }
            proc.executableURL = bin
            proc.arguments = ["--file", fixtureURL.path, "--out", outURL.path]
        case .appkit:
            guard let bin = helpers.benchAppKit else { return .unavailable("Missing BenchAppKit") }
            proc.executableURL = bin
            proc.arguments = ["--file", fixtureURL.path, "--out", outURL.path]
        case .swiftui:
            guard let bin = helpers.benchSwiftUI else { return .unavailable("Missing BenchSwiftUI") }
            proc.executableURL = bin
            proc.arguments = ["--file", fixtureURL.path, "--out", outURL.path]
        case .legendlist:
            guard let bin = helpers.legendMarkdownBin, let dylib = helpers.legendHarnessDylib else {
                return .unavailable("Missing LegendMarkdown.app")
            }
            // Isolated temp HOME prevents LegendMarkdown from restoring previously saved windows/tabs
            // (which would otherwise open 2 windows!) and never touches the user's real LegendMarkdown data.
            let isolatedHome = outDir.appendingPathComponent("legend-home-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: isolatedHome, withIntermediateDirectories: true)
            cleanLegendHome = isolatedHome
            proc.executableURL = bin
            proc.arguments = ["-ApplePersistenceIgnoreState", "YES", fixtureURL.path]
            env["HOME"] = isolatedHome.path
            env["ZEROKIT_LEGEND_BENCH_OUT"] = outURL.path
            env["ZEROKIT_LEGEND_BENCH_FILE"] = fixtureURL.path
            env["DYLD_INSERT_LIBRARIES"] = dylib.path
        }

        defer {
            try? FileManager.default.removeItem(at: outURL)
            if let cleanLegendHome {
                try? FileManager.default.removeItem(at: cleanLegendHome)
            }
        }

        proc.environment = env
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        // Continuously drain stderr asynchronously so a verbose helper can never deadlock on a full pipe buffer
        final class StderrBuffer: @unchecked Sendable {
            private let lock = NSLock()
            private var bytes = Data()
            func append(_ d: Data) {
                lock.lock(); defer { lock.unlock() }
                if bytes.count < 8192 { bytes.append(d.prefix(8192 - bytes.count)) }
            }
            func snapshot() -> Data { lock.lock(); defer { lock.unlock() }; return bytes }
        }
        let errBuf = StderrBuffer()
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                errBuf.append(chunk)
            }
        }
        defer { errPipe.fileHandleForReading.readabilityHandler = nil }

        let startedAt = CACurrentMediaTime()
        let didTimeout: Bool = await withCheckedContinuation { cont in
            let lock = NSLock()
            var finished = false

            let finish: (Bool) -> Void = { timedOut in
                lock.lock()
                defer { lock.unlock() }
                if finished { return }
                finished = true
                cont.resume(returning: timedOut)
            }

            proc.terminationHandler = { _ in
                finish(false)
            }

            do {
                try proc.run()
            } catch {
                finish(false)
                return
            }

            activeProcesses.append(proc)
            rowStatesBySize[sizeMB]?[framework] = .running(pid: proc.processIdentifier, startedAt: startedAt)
            onUpdate?()

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSec) {
                if proc.isRunning {
                    proc.terminate()
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                        if proc.isRunning {
                            kill(proc.processIdentifier, SIGKILL)
                        }
                    }
                    finish(true)
                }
            }
        }

        activeProcesses.removeAll { $0 === proc }
        if runGeneration != generation {
            return .idle
        }
        if didTimeout {
            return .timedOut(seconds: timeoutSec)
        }
        guard let data = try? Data(contentsOf: outURL),
              let report = try? JSONDecoder().decode(Report.self, from: data) else {
            let snippet = String(data: errBuf.snapshot(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .suffix(120) ?? "rc=\(proc.terminationStatus)"
            return .failed(String(snippet))
        }
        return .completed(report)
    }
}
