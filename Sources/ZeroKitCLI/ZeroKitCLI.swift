import Darwin
import Foundation
import Metal
import ZeroKitCore
import ZeroKitLintCore

/// Agent-first offline CLI bundled directly inside the ZeroKit SwiftPM package.
/// Run `swift run zerokit` to discover doctor checks, offline docs, pre-ship checklist, and copy-and-own blueprints.
@main
struct ZeroKitCLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            printUsage()
            return
        }
        switch cmd {
        case "help", "-h", "--help":
            printUsage()
        case "init":
            exit(runInit(Array(args.dropFirst())))
        case "add":
            exit(runAdd(Array(args.dropFirst())))
        case "diff":
            exit(runDiff(Array(args.dropFirst())))
        case "doctor":
            let asJSON = args.contains("--json")
            exit(runDoctor(asJSON: asJSON))
        case "checklist":
            printChecklist()
        case "docs":
            printDocs(topic: args.dropFirst().first)
        case "verify":
            exit(runVerify(Array(args.dropFirst())))
        case "lint":
            exit(runLint(Array(args.dropFirst())))
        case "perf":
            exit(runPerf(Array(args.dropFirst())))
        case "build":
            exit(runBuild(Array(args.dropFirst())))
        case "ios":
            exit(runIOS(Array(args.dropFirst())))
        case "components":
            exit(runComponents(Array(args.dropFirst())))
        case "blocks":
            exit(runBlocks(Array(args.dropFirst())))
        case "atoms":
            exit(runAtoms(Array(args.dropFirst())))
        case "blueprints":
            exit(runBlocks(Array(args.dropFirst())))
        default:
            fputs("Unknown command: \(cmd)\n\n", stderr)
            printUsage()
            exit(2)
        }
    }

    static func printUsage() {
        print("""
        ZeroKit CLI — shadcn/ui + Base UI for Native Metal (macOS & iOS)

        Commands:
          swift run zerokit init <AppName> <DestDir> [--template <window|menubar>] [--block <Name|Slug>] [--theme <Preset>] [--platform <macos|ios|both>] [--remote [--ref <branch|semver>]] [--force]
          swift run zerokit add <Component|Block> [...] [<DestDir>] [--force] [--dry-run] [--json]
          swift run zerokit diff [<Name|Slug> [<LocalFile.swift>]]                    (omitting args diffs all tracked files in zerokit.json)
          swift run zerokit components [list [--json]]                                (reusable controls + window chrome: button, slider, window-toolbar, sidebar…)
          swift run zerokit blocks [list [--json] | info <Name|Slug> | show <Name|Slug> | copy <Name|Slug> <DestDir>]
          swift run zerokit verify [<ProjectDir>] [--json]                            (runs zerokit lint + swift test + --agent-inspect / iOS sim build)
          swift run zerokit lint [<ProjectDir>] [--json]                              (zero-dep architecture & polarity linter; silent when clean)
          swift run zerokit perf [--scenario glass|scroll|resize|cards|all] [--frames N] [--baseline PATH] [--save-baseline PATH] [--threshold-pct N] [--json]
          swift run zerokit build [<ProjectDir>] [--release] [--menubar] [--name NAME] [--bundle-id ID] [--version X.Y.Z] [--build-number N] [--sign ID] [--notarize PROFILE] [--json]
          swift run zerokit ios <doctor|sim|test|release> [<ProjectDir>] [--no-launch] [--json]
          swift run zerokit docs [quickstart | themes | shaders | input | testing | invariants | edr]
          swift run zerokit doctor [--json]
          swift run zerokit checklist

        Compatibility aliases: `atoms` -> `components`, `blueprints` -> `blocks`, `--blueprint` -> `--block`.
        """)
    }

    // MARK: - Zero-Dependency Static Linter (`zerokit lint`)

    static func runLint(_ args: [String]) -> Int32 {
        var asJSON = false
        var projectDirArg: String? = nil
        for a in args {
            if a == "--json" {
                asJSON = true
            } else if a.hasPrefix("--") {
                fputs("Unknown option '\(a)'.\n", stderr)
                return 2
            } else if projectDirArg == nil {
                projectDirArg = a
            } else {
                fputs("Usage: swift run zerokit lint [<ProjectDir>] [--json]\n", stderr)
                return 2
            }
        }
        let targetDir = projectDirArg.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true).standardizedFileURL
        let report = ZeroKitLinter.lint(rootURL: targetDir)
        if asJSON {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } else if !report.diagnostics.isEmpty {
            for d in report.diagnostics {
                fputs("\(d.formatted)\n", stderr)
            }
        }
        return report.passed ? 0 : 1
    }

    // MARK: - Executable Project Verification (`zerokit verify`)

    static func runShell(_ executable: String, _ arguments: [String], cwd: URL) -> (exitCode: Int32, stdout: String, stderr: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        p.currentDirectoryURL = cwd
        let outP = Pipe()
        let errP = Pipe()
        p.standardOutput = outP
        p.standardError = errP
        do {
            try p.run()
            let group = DispatchGroup()
            var outD = Data()
            var errD = Data()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                outD = outP.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                errD = errP.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            p.waitUntilExit()
            group.wait()
            return (p.terminationStatus, String(data: outD, encoding: .utf8) ?? "", String(data: errD, encoding: .utf8) ?? "")
        } catch {
            return (1, "", error.localizedDescription)
        }
    }

    static func runVerify(_ args: [String]) -> Int32 {
        var asJSON = false
        var projectDirArg: String? = nil
        for a in args {
            if a == "--json" {
                asJSON = true
            } else if a.hasPrefix("--") {
                fputs("Unknown option '\(a)'.\n", stderr)
                return 2
            } else if projectDirArg == nil {
                projectDirArg = a
            } else {
                fputs("Usage: swift run zerokit verify [<ProjectDir>] [--json]\n", stderr)
                return 2
            }
        }
        let targetDir = projectDirArg.map { URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL }
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true).standardizedFileURL
        let manifestURL = targetDir.appendingPathComponent(ZeroKitManifest.filename)
        let manifest = ZeroKitManifest.load(from: manifestURL)

        var steps: [[String: Any]] = []
        var allPassed = true

        func extractFailureLines(stdout: String, stderr: String) -> [String] {
            let combined = (stdout + "\n" + stderr).split(separator: "\n", omittingEmptySubsequences: true)
            let matches = combined.map(String.init).filter { line in
                let lower = line.lowercased()
                return lower.contains("error:") || lower.contains("xctest") || lower.contains("xctassert") || lower.contains("failed") || lower.contains("violation")
            }
            return Array(matches.prefix(24))
        }

        // 0. Run static `zerokit lint` first (fast, zero-dep)
        let lintReport = ZeroKitLinter.lint(rootURL: targetDir)
        if !lintReport.passed { allPassed = false }
        var lintStep: [String: Any] = [
            "step": "zerokit_lint",
            "passed": lintReport.passed,
            "filesScanned": lintReport.filesScanned,
            "errorCount": lintReport.errorCount,
            "warningCount": lintReport.warningCount
        ]
        if !lintReport.diagnostics.isEmpty {
            lintStep["diagnostics"] = lintReport.diagnostics.map(\.formatted)
        }
        steps.append(lintStep)

        // 1. Run `swift test` in targetDir (skip host swift test for iOS-only manifests, which verify via iOS Simulator below)
        if manifest?.platform != "ios" {
            let testRes = runShell("/usr/bin/env", ["swift", "test"], cwd: targetDir)
            let testOK = (testRes.exitCode == 0)
            if !testOK { allPassed = false }
            var testStep: [String: Any] = [
                "step": "swift_test",
                "passed": testOK,
                "exitCode": Int(testRes.exitCode),
                "tail": String((testOK ? testRes.stdout : (testRes.stdout + "\n" + testRes.stderr)).suffix(1200))
            ]
            if !testOK {
                testStep["failures"] = extractFailureLines(stdout: testRes.stdout, stderr: testRes.stderr)
            }
            steps.append(testStep)
        }

        // 2. If `zerokit.json` names a macOS app executable, run `--agent-inspect --assert-invariants`
        if let m = manifest, m.platform != "ios" {
            let inspectRes = runShell("/usr/bin/env", ["swift", "run", m.appName, "--agent-inspect", "--assert-invariants"], cwd: targetDir)
            let inspectOK = (inspectRes.exitCode == 0)
            if !inspectOK { allPassed = false }
            var inspectStep: [String: Any] = [
                "step": "agent_inspect",
                "appName": m.appName,
                "passed": inspectOK,
                "exitCode": Int(inspectRes.exitCode),
                "tail": String((inspectOK ? inspectRes.stdout : (inspectRes.stderr + "\n" + inspectRes.stdout)).suffix(1200))
            ]
            if !inspectOK {
                inspectStep["failures"] = extractFailureLines(stdout: inspectRes.stdout, stderr: inspectRes.stderr)
            }
            steps.append(inspectStep)
        }

        // 3. If `zerokit.json` targets iOS (`ios` or `both`), verify iOS Simulator compilation!
        if let m = manifest, (m.platform == "ios" || m.platform == "both") {
            let iosAppName = (m.platform == "ios") ? m.appName : "\(m.appName)IOS"
            let simSDK = runShell("/usr/bin/xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"])
            if simSDK.code == 0 && !simSDK.out.isEmpty {
                let iosCode = runIOSSim(projectDir: targetDir, noLaunch: true, asJSON: false, silent: asJSON)
                let iosOK = (iosCode == 0)
                if !iosOK { allPassed = false }
                steps.append([
                    "step": "ios_simulator_build",
                    "appName": iosAppName,
                    "passed": iosOK,
                    "exitCode": Int(iosCode)
                ])
            } else {
                allPassed = false
                steps.append([
                    "step": "ios_simulator_build",
                    "appName": iosAppName,
                    "passed": false,
                    "reason": "iphonesimulator SDK unavailable"
                ])
            }
        }

        if asJSON {
            let payload: [String: Any] = [
                "projectDir": targetDir.path,
                "passed": allPassed,
                "steps": steps
            ]
            if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let s = String(data: d, encoding: .utf8) {
                print(s)
            }
        } else {
            print("ZeroKit Verify (\(targetDir.lastPathComponent)): \(allPassed ? "PASS" : "FAIL")")
            for s in steps {
                let name = s["step"] as? String ?? "step"
                let ok = (s["passed"] as? Bool) == true
                print("  [\(ok ? "PASS" : "FAIL")] \(name)")
            }
        }
        return allPassed ? 0 : 1
    }

    // MARK: - Repo Root Discovery (Works from Package Root, Subdirectory, ZEROKIT_ROOT, or Installed Binary)

    private static func isZeroKitRepoRoot(_ url: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: url.appendingPathComponent("Package.swift").path)
            && fm.fileExists(atPath: url.appendingPathComponent("Sources/ZeroKitBlocks").path)
            && fm.fileExists(atPath: url.appendingPathComponent("Sources/ZeroKitUI/Components").path)
    }

    static func repoRootURL() -> URL {
        // 1. Explicit ZEROKIT_ROOT environment override
        if let envRoot = ProcessInfo.processInfo.environment["ZEROKIT_ROOT"], !envRoot.isEmpty {
            let u = URL(fileURLWithPath: envRoot, isDirectory: true).standardizedFileURL
            if isZeroKitRepoRoot(u) { return u }
        }
        // 2. Relative to this compiled source file (`.../Sources/ZeroKitCLI/ZeroKitCLI.swift` -> repo root)
        let fileURL = URL(fileURLWithPath: #filePath)
        let candidate = fileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if isZeroKitRepoRoot(candidate) {
            return candidate
        }
        // 3. Walk ancestors of executable path when invoked with a path (handles `.build/.../zerokit` or symlinked installs)
        if let exeArg = CommandLine.arguments.first, exeArg.contains("/") {
            var cur = URL(fileURLWithPath: exeArg).resolvingSymlinksInPath().deletingLastPathComponent()
            for _ in 0..<8 {
                if isZeroKitRepoRoot(cur) { return cur }
                let parent = cur.deletingLastPathComponent()
                if parent.path == cur.path { break }
                cur = parent
            }
        }
        // 4. Walk ancestors of current working directory
        var cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true).standardizedFileURL
        for _ in 0..<6 {
            if isZeroKitRepoRoot(cwd) { return cwd }
            let parent = cwd.deletingLastPathComponent()
            if parent.path == cwd.path { break }
            cwd = parent
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }

    static func fnv1a64(_ string: String) -> UInt64 {
        var h: UInt64 = 14695981039346656037
        for b in string.utf8 {
            h ^= UInt64(b)
            h &*= 1099511628211
        }
        return h
    }

    // MARK: - Doctor

    struct DoctorCheck: Codable {
        let name: String
        let status: String // PASS | WARN | FAIL
        let detail: String
    }

    static func runShell(_ launchPath: String, _ arguments: [String]) -> (code: Int32, out: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            let group = DispatchGroup()
            var data = Data()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                data = pipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            proc.waitUntilExit()
            group.wait()
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (proc.terminationStatus, text)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    static func runDoctor(asJSON: Bool) -> Int32 {
        var checks: [DoctorCheck] = []
        let root = repoRootURL()

        // 1. Metal GPU Device
        if let dev = MTLCreateSystemDefaultDevice() {
            checks.append(DoctorCheck(
                name: "metal_gpu",
                status: "PASS",
                detail: "\(dev.name) (unifiedMemory=\(dev.hasUnifiedMemory), maxTex=\(dev.supportsFamily(.apple7) ? "16384" : "8192"))"
            ))
        } else {
            checks.append(DoctorCheck(
                name: "metal_gpu",
                status: "FAIL",
                detail: "MTLCreateSystemDefaultDevice() returned nil — GPU tests cannot execute here."
            ))
        }

        // 2. ZeroKitCore Precompiled Metallib Hash Sync
        let liveHash = fnv1a64(ZeroKitShaderSource.source)
        let compiledHash = ZeroKitCompiledShaders.sourceHash
        if liveHash == compiledHash {
            checks.append(DoctorCheck(
                name: "core_metallib_sync",
                status: "PASS",
                detail: String(format: "FNV-1a=0x%016llx (%d bytes embedded)", compiledHash, ZeroKitCompiledShaders.byteCount)
            ))
        } else {
            checks.append(DoctorCheck(
                name: "core_metallib_sync",
                status: "FAIL",
                detail: String(format: "MISMATCH: ZeroKitShaderSource.source=0x%016llx != ZeroKitCompiledShaders=0x%016llx. Run ./Scripts/compile-metallib.sh", liveHash, compiledHash)
            ))
        }

        // 3. xcrun metal compiler
        let metalVer = runShell("/usr/bin/xcrun", ["metal", "--version"])
        if metalVer.code == 0 {
            let firstLine = metalVer.out.components(separatedBy: .newlines).first ?? "ok"
            checks.append(DoctorCheck(name: "xcrun_metal", status: "PASS", detail: firstLine))
        } else {
            checks.append(DoctorCheck(name: "xcrun_metal", status: "WARN", detail: "xcrun metal unavailable: \(metalVer.out)"))
        }

        // 4. iOS Simulator SDK
        let iosSDK = runShell("/usr/bin/xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"])
        if iosSDK.code == 0 && !iosSDK.out.isEmpty {
            checks.append(DoctorCheck(name: "ios_simulator_sdk", status: "PASS", detail: iosSDK.out))
        } else {
            checks.append(DoctorCheck(name: "ios_simulator_sdk", status: "WARN", detail: "iphonesimulator SDK not installed (macOS still builds fine)"))
        }

        // 5. Components, Blocks & MCP wrapper
        let comps = discoverComponents()
        let controlCount = comps.filter { $0.meta.category == "control" }.count
        let chromeCount = comps.filter { $0.meta.category == "chrome" }.count
        checks.append(DoctorCheck(
            name: "components_registry",
            status: (controlCount > 0 && chromeCount > 0) ? "PASS" : "WARN",
            detail: "\(comps.count) pure Swift+Metal components available (\(controlCount) controls, \(chromeCount) chrome; require ZeroKitCore + ZeroKitUI)"
        ))

        let blockDir = root.appendingPathComponent("Sources/ZeroKitBlocks")
        let blockFiles = (try? FileManager.default.contentsOfDirectory(atPath: blockDir.path))?.filter { $0.hasSuffix(".swift") }.sorted() ?? []
        checks.append(DoctorCheck(
            name: "blocks_registry",
            status: blockFiles.isEmpty ? "WARN" : "PASS",
            detail: "\(blockFiles.count) copy-and-own blocks available (require ZeroKitCore + ZeroKitUI)"
        ))

        let mcpPath = root.appendingPathComponent("Scripts/zerokit-mcp.py").path
        if FileManager.default.fileExists(atPath: mcpPath) {
            let pyCheck = runShell("/usr/bin/python3", ["-m", "py_compile", mcpPath])
            checks.append(DoctorCheck(
                name: "zerokit_mcp",
                status: pyCheck.code == 0 ? "PASS" : "FAIL",
                detail: pyCheck.code == 0 ? "Scripts/zerokit-mcp.py valid (Python 3)" : pyCheck.out
            ))
        } else {
            checks.append(DoctorCheck(name: "zerokit_mcp", status: "WARN", detail: "Scripts/zerokit-mcp.py not found in package root"))
        }

        let hasFail = checks.contains { $0.status == "FAIL" }
        if asJSON {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(checks), let json = String(data: data, encoding: .utf8) {
                print(json)
            }
        } else {
            print("ZeroKit Environment Doctor:")
            for c in checks {
                let badge = c.status == "PASS" ? "[PASS]" : (c.status == "WARN" ? "[WARN]" : "[FAIL]")
                print("  \(badge) \(c.name): \(c.detail)")
            }
        }
        return hasFail ? 1 : 0
    }

    // MARK: - Checklist

    static func printChecklist() {
        print("""
        ZeroKit Pre-Ship Verification Checklist
        =======================================
        1. Purity: Zero `import AppKit`, `UIKit`, or `SwiftUI` in `ZeroKitCore` or `ZeroKitUI`.
        2. Shaders: If any `.swift` MSL changed, run `./Scripts/compile-metallib.sh` and verify `swift run zerokit doctor`.
        3. GPU Math: Test non-trivial MSL helpers directly in `.rgba32Float` via `ShaderProbe`.
        4. Headless UI Invariants: Run `TestHarness.auditInvariants()` (0 ghost clicks, valid VoiceOver AX, <= 8.33 ms CPU encode).
        5. Focus Discipline: Mouse clicks clear visible focus rings; only Tab/Shift+Tab reveals them; modal overlays trap focus & VoiceOver via `modalMinZOrder`.
        6. 0 Hz Idle: Confirm `step(dt:)` returns `false` once springs/ripples settle so `CADisplayLink` pauses at 0 Hz.
        7. EDR Safety: Keep SDR mode bit-for-bit clamped <= 1.0; verify `.rgba16Float` headroom via `Compositor.encodeOffscreenHalfFloat`.
        8. Cross-Platform & Zero Warnings:
             swift test
             ./Scripts/build-ios-sim.sh --no-launch
             ./Scripts/build-app.sh
        """)
    }

    // MARK: - Offline Version-Locked Docs

    static func printDocs(topic: String?) {
        switch topic?.lowercased() {
        case nil, "quickstart":
            print("""
            ZeroKit Quickstart (Kit, Not Framework)
            ---------------------------------------
            Package.swift (`// swift-tools-version: 6.0`, macOS 14+ / iOS 17+):
              platforms: [.macOS(.v14), .iOS(.v17)]
              dependencies: [.package(path: "/path/to/ZeroKit")] // or Git URL
              targets: [
                .executableTarget(name: "MyApp", dependencies: [
                  .product(name: "ZeroKitCore", package: "ZeroKit"),
                  .product(name: "ZeroKitMac", package: "ZeroKit"),
                ]),
                .testTarget(name: "MyAppTests", dependencies: [
                  .product(name: "ZeroKitCore", package: "ZeroKit"),
                  .product(name: "ZeroKitTestKit", package: "ZeroKit"), // re-exports ZeroKitCore + ZeroKitMac
                ]),
              ]
            Common `ctx.palette` tokens (`SIMD4<Float>`): `.canvasBg`, `.surface`, `.accent`, `.border`, `.textPrimary`, `.textSecondary`, `.textMuted`.
            `Compositor` is non-isolated (safe to construct/render offscreen on any thread); `ZeroKitCanvasView` & `TestHarness` are `@MainActor`.

            Minimal macOS controller (`ZeroKitPageController`, with copy-and-own `ButtonAtom` from `zerokit init` / `zerokit add button`):
              @MainActor final class MyController: ZeroKitPageController {
                  func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
                  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                  hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                      ctx.addRect(CGRect(origin: .zero, size: viewportPt), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                      ButtonAtom.draw(into: ctx, id: "btn_go", title: "Go", variant: .primary, rectPt: CGRect(x: 20, y: 20, width: 120, height: 36), isHovered: hoveredID == "btn_go", isPressed: ctx.pressedElementID == "btn_go", isFocused: focusedID == "btn_go")
                  }
                  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
              }
              let canvas = try ZeroKitCanvasView(frame: rect)
              canvas.controller = myController

            3-Tier Component Model (`ZeroKitCore` -> `ZeroKitUI` -> `ZeroKitBlocks`):
              1. Share `ZeroKitCore` + `ZeroKitMac`/`ZeroKitIOS` via SwiftPM (compositor, shaders, focus/IME/AX, behaviors).
              2. Use `ZeroKitUI` (controls & chrome: ButtonAtom, ToggleAtom, SliderAtom, MacOSControls, WindowToolbar, FloatingSidebar, SplitView...) either via `import ZeroKitUI` OR copy-and-own via `zerokit add` (auto-copies companions).
              3. Copy full-screen blocks from `Sources/ZeroKitBlocks/` (internal target, NOT exported by `ZeroKitUI`) via `zerokit init --block` or `zerokit add`.
              Liquid Glass rule: call `ctx.addLiquidGlass(rect, radiusPt:)` with default `tint: nil, border: nil`, and draw foreground text/symbols with atomic `ctx.glassInk(.primary)` / `ctx.glassInk(.secondary)` (`ctx.ink(_:on: .glass)`). Always read `ctx.palette.isLight` (not `ctx.hostIsLightMode`) in UI components and blocks.

            Copy-and-own components & blocks (`ZeroKitCore` + `ZeroKitUI` `shadcn` workflow):
              swift run zerokit init MyApp ./MyApp --block whiteboard --theme graphite
              swift run zerokit add button window-toolbar sidebar ./MyApp/Sources/MyApp/Components
              swift run zerokit components list --json
              swift run zerokit blocks list --json
            Topics:
              swift run zerokit docs themes | shaders | input | testing | invariants | edr
            """)
        case "themes", "theme":
            print("""
            ZeroKit Composable Design Tokens (`Theme` — shadcn/ui for Metal)
            -----------------------------------------------------------------------
            Set `ctx.theme` inside `buildScene` or on `canvasView.renderContext.theme`:
              ctx.theme = .apple        // Default calibrated macOS 26 / iOS 26 Liquid Glass
              ctx.theme = .monochrome   // Ceramic Obsidian Dark / Opal Light monochrome neutral theme
              ctx.theme = .graphite     // Crisp neutral slate (Linear / Raycast / Xcode feel, radiusScale 0.72)
              ctx.theme = .editorial    // Warm paper & espresso ink (Notion / Craft / reading apps)
              ctx.theme = .midnightOLED // Pure #000000 OLED canvas + electric sapphire accents
              ctx.theme = .highContrast // Crisp WCAG AAA opaque surfaces & strong borders
            Helpers:
              ctx.palette               // Resolved `ColorPalette` (canvasBg, surface, accent, textPrimary, border, ...)
              ctx.themeRadius(14)       // Scales corner radius by `ctx.theme.radiusScale`
              Theme.allPresets   // Iterate all 13 built-in presets (incl. monochrome + macOS accent themes) for a live switcher
              ControlSurfaceTokens      // Optional per-token overrides on Theme or MacOSControls.draw*
            """)
        case "shaders":
            print("""
            ZeroKit Custom Shaders, GPU Compute & Mode 11 Vectors
            -----------------------------------------------------
            1) Explicit GPU Compute (`ComputeKernel` + `StorageBuffer<T: BitwiseCopyable>`):
               Buffer slots: `buffers[0..<N]` -> `[[buffer(0..N-1)]]`, `uniforms` -> `[[buffer(uniformBufferIndex ?? N)]]`,
               `textures[0..<M]` -> `[[texture(0..M-1)]]`. `#include <metal_stdlib>` is auto-prepended.
                 struct Params { var scale: Float; var bias: Float }
                 let inBuf  = try StorageBuffer<Float>(device: dev, elements: [1, 2, 3, 4])
                 let outBuf = try StorageBuffer<Float>(device: dev, count: 4, repeating: 0)
                 let kernel = try ComputeKernel(device: dev, mslSource: \"\"\"
                     struct Params { float scale; float bias; };
                     kernel void saxpy(device const float* src [[buffer(0)]], device float* dst [[buffer(1)]],
                                       constant Params& p [[buffer(2)]], uint i [[thread_position_in_grid]]) {
                         dst[i] = src[i] * p.scale + p.bias;
                     }
                 \"\"\", kernelFunction: "saxpy")
                 try kernel.runSync1D(commandQueue: q, count: 4, buffers: [inBuf.buffer, outBuf.buffer], uniforms: Params(scale: 2, bias: 1))
                 let values: [Float] = outBuf.snapshot() // in-frame: kernel.dispatch1D(commandBuffer: pass.commandBuffer, ...)

            2) Explicit Custom Fragment Pass (`ShaderEffect` + `CompositorRenderHooks`):
               Injected vertex output struct (`[[stage_in]]`):
                 struct ZeroKitEffectVertexOut { float4 position [[position]]; float2 uv; float2 pixelPos; };
               Uniforms bind at `[[buffer(0)]]`; `#include <metal_stdlib>` is auto-prepended; `blendMode` defaults to `.alpha`.
               Hooks (`background`, `preGlass`, `postGlass`, `overlay`) return `Int` (draw count):
                 let compositor = try Compositor(device: dev)
                 let fx = try ShaderEffect(device: compositor.device, mslSource: \"\"\"
                     struct Params { float4 tint; };
                     fragment float4 myFx(ZeroKitEffectVertexOut in [[stage_in]], constant Params& p [[buffer(0)]]) { return p.tint; }
                 \"\"\", fragmentFunction: "myFx", blendMode: .alpha)
                 compositor.renderHooks.overlay = { pass in
                     fx.encode(into: pass, uniforms: Params(tint: SIMD4(1.5, 0.2, 0.4, 1.0)))
                 }
               Offscreen scene render (`rgbaFloat: [Float]` is flat `w * h * 4` RGBA):
                 let ctx = RenderContext(atlas: compositor.atlas)
                 ctx.beginFrame(viewportPt: CGSize(width: 256, height: 256), scale: 2, isLightMode: false, time: 0)
                 let scene = ctx.finishScene()
                 let (rgbaFloat, w, h, _) = try compositor.encodeOffscreenHalfFloat(scene: scene) // or try compositor.encodeOffscreen(scene: scene) -> (CGImage, PerfMetrics)

            3) Analytical GPU Vectors (Mode 11, 1 draw call):
               `ctx.addLine`, `ctx.addPolyline`, `ctx.addCubicBezier`, `ctx.addArc(..., dashPt:)`,
               `ctx.addAreaFill`, `ctx.addSparkline(..., fillTopColor:)`.
               Never compile core MSL at runtime: run `./Scripts/compile-metallib.sh` after editing core shaders.
            """)
        case "input":
            print("""
            ZeroKit Headless Input, Camera & Layout Primitives (100% Pure ZeroKitCore)
            --------------------------------------------------------------------------
            - `var camera = CanvasCamera(originWorldPt: CGPoint, zoom: Float, minZoom: Float, maxZoom: Float)` (`struct`, value type):
                worldToScreen(_: CGPoint/CGRect) / screenToWorld(_: CGPoint/CGRect)
                pan(byScreenDelta: CGPoint) / endPan(velocityScreenPtPerSec: SIMD2<Float>) / zoom(by: Float, aroundScreenPt: CGPoint)
                setZoom(_: Float, aroundScreenPt: CGPoint, animated: Bool) / fitToWorldRect(_: CGRect, viewportPt: CGSize, paddingPt: CGFloat, animated: Bool)
                visibleWorldRect(viewportPt: CGSize, overscanPt: CGFloat) -> CGRect / adaptiveGridStep(baseWorldStep: CGFloat, minScreenStepPt: CGFloat) -> CGFloat
                step(dt: Float, reduceMotion: Bool) -> Bool
            - `SnapEngine`: Figma/tldraw magnetic alignment & smart-guide solver (`snapMove(candidateRect:targets:thresholdWorldPt:)`, `snapEdge(...)`).
            - `OverlayManager`: modal/sheet/popover/dialog stack, `activeModalMinZOrder`, Escape boundary, focus save/restore.
            - `ShortcutRouter` + `KeyChord` (`.cmd("z")`, `.cmdShift("z")`, `.escape`): layered scopes, conflict detection, badges (`⇧⌘Z`).
            - `SelectionModel<ID>`: click, `⌘`-toggle, `⇧`-range, 1D/2D arrows, 1D/2D marquee lasso + `cancelMarquee()`.
            - `UndoStack<State>`: bounded undo/redo with uptime coalescing and post-undo boundary sealing.
            - `SplitLayout`: horizontal/vertical draggable split pane with 120 Hz collapsible spring.
            - `ResizeBehavior`: divider/column resize behind `SplitLayout`: limits, double-click reset, Escape rollback (all behaviors: `Docs/BEHAVIORS.md`).
            - `TextBuffer`: pure-ZeroKitCore UTF-16 piece-table large text buffer (O(1) zero-copy load, line index, O(pieces) undo/redo).
            - `ZeroKitTextFieldController` (macOS): reusable IME/CJK, secure Unicode masking, undo/redo, GlyphAtlas parity.
            - Accessibility: `announceForAccessibility(_:)`, `accessibilityCustomActions(for:)` (macOS & iOS), and macOS VoiceOver Custom Rotors (`ZeroKitAXRotorKind` / `accessibilityCustomRotors`).
            """)
        case "testing":
            print("""
            ZeroKit Agent Verification & GPU Probing (`import ZeroKitTestKit`)
            ------------------------------------------------------------------
            `import ZeroKitTestKit` re-exports `ZeroKitCore` and `ZeroKitMac` (including `ZeroKitPageController`).

            1) IEEE-754 `.rgba32Float` GPU Math Oracle (`ShaderProbe`):
               `evaluate1D` injects `uint idx`, `float u` ([0,1]), `float2 uv`, and optional `ZeroKitShaderSource.source` helpers:
                 let probe = try ShaderProbe()
                 let out: [SIMD4<Float>] = try probe.evaluate1D(sampleCount: 16, includeZeroKitCoreHelpers: false) {
                     \"\"\"
                     float x = float(idx) * 0.25;
                     return float4(x * x, sin(x), -x, 1.0);
                     \"\"\"
                 }
                 try ShaderProbe.assertClose(out[4], expected: SIMD4(1, sin(1), -1, 1), tolerance: 1e-5, label: "x^2")
               Also: `evaluate(mslSource:fragmentFunction:width:height:uniforms:includeZeroKitCoreHelpers:)`.

            2) Deterministic Headless UI Harness (`@MainActor TestHarness`):
                 let harness = try TestHarness(viewportPt: CGSize(width: 640, height: 400), buildScene: { ctx, vp, _, _, _ in
                     ctx.addRect(CGRect(origin: .zero, size: vp), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                     ctx.addRect(CGRect(x: 20, y: 20, width: 120, height: 40), radiusPt: 10, fill: ctx.palette.accent, layer: .baseChrome)
                     ctx.registerHit(HitRegion(id: "ok", rectPt: CGRect(x: 20, y: 20, width: 120, height: 40), role: .button, label: "OK"))
                 }, onAction: { id in /* handle click */ })
                 let (img, scene, metrics) = try harness.renderFrame()
                 let report = try harness.auditInvariants() // InvariantReport (.passed, .violations, .cpuEncodeMs)
                 let click = try harness.click(id: "ok")    // SyntheticClickResult (.dispatched, .targetID, .pointPt)
                 // samplePixel takes PIXEL coords (default harness scale = 2.0, so pt * Int(harness.scale)):
                 let px: SIMD4<Float>? = PixelOracle.samplePixel(in: img, x: 160, y: 80) // RGBA in 0..1
               Also: `init(controller:viewportPt:scale:isLightMode:shaderOverride:)`, `pressTab()`, `scrollTrackpad(...)`, `drag(...)`.

            3) Universal MCP: `Scripts/zerokit-mcp.py` (`ZEROKIT_APP_BINARY=/path/to/MyApp.app`).
            """)
        case "edr":
            print("""
            ZeroKit EDR / XDR High Dynamic Range
            ------------------------------------
            - `ZeroKitCanvasView` auto-enables `.rgba16Float` + `wantsExtendedDynamicRangeContent = true` on XDR displays (`autoEnableEDROnXDRDisplays = true`, or override via `enableEDR`).
            - Automatic macOS 27.2 Liquid Glass XDR (`RenderContext.appleGlassXDRFactor`, `inputMaxHeadroom = 1.2`) lifts Light `MaxLuma` `0.94 -> 1.0`, `glassBackground.inputClamp` (`1.06961` Light / `1.308311` Dark), and `vibrantColorMatrix.inputClamp` `1.0 -> 1.2`.
            - Explicit `edrSpecularBoost: 0.0` forces strict SDR clamping (`<= 1.0`) even on XDR displays; explicit `> 0` adds artistic rim glint; Mode 0 rects & Mode 11 vectors also emit > 1.0 into XDR headroom.
            - Custom `CompositorRenderHooks` must key pipelines & scratch textures on `pass.activePixelFormat` via `CompositorFormatPipelineCache` and `CompositorFormatTextureCache` (never hardcode `.bgra8Unorm`).
            - Verify EDR values deterministically on GPU via `Compositor.encodeOffscreenHalfFloat(scene:)`.
            """)
        case "invariants":
            printChecklist()
        default:
            print("Unknown docs topic '\(topic ?? "")'. Available: quickstart, themes, shaders, input, testing, invariants, edr")
        }
    }

}
