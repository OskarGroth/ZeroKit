import Foundation
import Metal
import ZeroKitCore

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
        case "doctor":
            let asJSON = args.contains("--json")
            exit(runDoctor(asJSON: asJSON))
        case "checklist":
            printChecklist()
        case "docs":
            printDocs(topic: args.dropFirst().first)
        case "blueprints":
            exit(runBlueprints(Array(args.dropFirst())))
        default:
            fputs("Unknown command: \(cmd)\n\n", stderr)
            printUsage()
            exit(2)
        }
    }

    static func printUsage() {
        print("""
        ZeroKit CLI — Kit, not framework (Native Metal UI for macOS & iOS)

        Commands:
          swift run zerokit doctor [--json]
          swift run zerokit checklist
          swift run zerokit docs [quickstart | shaders | input | testing | invariants | edr]
          swift run zerokit blueprints [list | show <Name> | copy <Name> <DestDir>]
        """)
    }

    // MARK: - Repo Root Discovery (Works from Package Root or Subdirectory)

    static func repoRootURL() -> URL {
        // Resolve relative to this compiled source file first (`.../Sources/ZeroKitCLI/main.swift` -> repo root)
        let fileURL = URL(fileURLWithPath: #filePath)
        let candidate = fileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("Package.swift").path) {
            return candidate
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
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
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

        // 5. Blueprints & MCP wrapper
        let bpDir = root.appendingPathComponent("Sources/ZeroKitRecipes/Blueprints")
        let bpFiles = (try? FileManager.default.contentsOfDirectory(atPath: bpDir.path))?.filter { $0.hasSuffix(".swift") }.sorted() ?? []
        checks.append(DoctorCheck(
            name: "blueprints_registry",
            status: bpFiles.isEmpty ? "WARN" : "PASS",
            detail: "\(bpFiles.count) pure-ZeroKitCore blueprints available"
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
        1. Purity: Zero `import AppKit`, `UIKit`, or `SwiftUI` in `ZeroKitCore` or `ZeroKitRecipes`.
        2. Shaders: If any `.swift` MSL changed, run `./Scripts/compile-metallib.sh` and verify `swift run zerokit doctor`.
        3. GPU Math: Test non-trivial MSL helpers directly in `.rgba32Float` via `ZeroKitShaderProbe`.
        4. Headless UI Invariants: Run `ZeroKitTestHarness.auditInvariants()` (0 ghost clicks, valid VoiceOver AX, <= 8.33 ms CPU encode).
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
            - Share the core: import `ZeroKitCore` + `ZeroKitMac` (or `ZeroKitIOS`).
            - Copy-and-own UI: `swift run zerokit blueprints list` to inspect or copy pure-`ZeroKitCore` blueprints.
            - Minimal macOS app: host one `ZeroKitCanvasView`, set `canvasView.controller = myController`,
              implement `step(dt:viewportPt:now:)` and `buildScene(ctx:...)`.
            - Topics: `swift run zerokit docs shaders | input | testing | invariants | edr`
            """)
        case "shaders":
            print("""
            ZeroKit Custom Shaders & Mode 11 Vectors
            ----------------------------------------
            - Analytical GPU vectors (1 draw call): `ctx.addLine`, `ctx.addPolyline`, `ctx.addCubicBezier`,
              `ctx.addArc(..., dashPt:)`, `ctx.addAreaFill`, `ctx.addSparkline(..., fillTopColor:)`.
            - Multi-field Liquid Glass SDF: `LiquidGlassMorphField` (multiple independent clusters per frame).
            - Explicit custom MSL passes: use `ZeroKitShaderEffect(device:mslSource:fragmentFunction:)` inside
              `canvasView.renderHooks` (`preGlass` / `postGlass` / `overlay`). Declare your own `struct Params` at `[[buffer(0)]]`.
            - Never compile core MSL at runtime: run `./Scripts/compile-metallib.sh` after editing core shaders.
            """)
        case "input":
            print("""
            ZeroKit Headless Input & Layout Primitives (100% Pure ZeroKitCore)
            ------------------------------------------------------------------
            - `ZeroKitOverlayManager`: modal/sheet/popover/dialog stack, `activeModalMinZOrder`, protected Escape boundary, focus save/restore, auto-flipping popover placement.
            - `ZeroKitShortcutRouter` + `ZeroKitKeyChord`: exact modifiers, macOS Shift+symbol normalization, layered scopes, text-editing gating, conflict detection, glyph badges (`⇧⌘Z`).
            - `ZeroKitSelectionModel<ID>`: click, `⌘`-toggle, `⇧`-range, 1D/2D arrows, 1D/2D closed-AABB marquee lasso + `cancelMarquee()`.
            - `ZeroKitUndoStack<State>`: bounded undo/redo with uptime coalescing and automatic post-undo boundary sealing.
            - `ZeroKitSplitLayout`: horizontal/vertical draggable split pane with 120 Hz collapsible spring.
            - `ZeroKitTextFieldController` (macOS): reusable IME/CJK, secure Unicode masking, undo/redo, GlyphAtlas parity.
            """)
        case "testing":
            print("""
            ZeroKit Agent Verification & GPU Probing (`import ZeroKitTestKit`)
            ------------------------------------------------------------------
            - `ZeroKitTestHarness`: offscreen Retina clicks, drags, trackpad scroll + momentum, Tab focus, IME typing,
              `auditInvariants()` (ghost clicks, AX tree, <= 8.33 ms budget), and `ZeroKitPixelOracle` (Display P3 MAE/luma).
            - `ZeroKitShaderProbe`: `.rgba32Float` IEEE-754 GPU math unit tests (call live `ZeroKitShaders.source` helpers
              directly on the GPU and assert exact floats without 8-bit quantization).
            - Universal MCP: `Scripts/zerokit-mcp.py` (`ZEROKIT_APP_BINARY=/path/to/MyApp.app`).
            """)
        case "edr":
            print("""
            ZeroKit EDR / XDR High Dynamic Range
            ------------------------------------
            - Set `canvasView.enableEDR = true` (switches `CAMetalLayer` to `.rgba16Float` + `wantsExtendedDynamicRangeContent = true`).
            - Mode 0 rects, Mode 11 vector strokes/arcs/glows, and Mode 1/10 Liquid Glass (`edrSpecularBoost: 0.55`)
              emit linear values > 1.0 into XDR headroom while keeping SDR (`edrSpecularBoost == 0`) 100% clamped <= 1.0.
            - Verify EDR values deterministically on GPU via `Compositor.encodeOffscreenHalfFloat(scene:)`.
            """)
        case "invariants":
            printChecklist()
        default:
            print("Unknown docs topic '\(topic ?? "")'. Available: quickstart, shaders, input, testing, invariants, edr")
        }
    }

    // MARK: - Copy-and-Own Blueprints Registry

    static func discoverBlueprints() -> [(name: String, url: URL)] {
        let dir = repoRootURL().appendingPathComponent("Sources/ZeroKitRecipes/Blueprints")
        guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return entries
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { (name: $0.deletingPathExtension().lastPathComponent, url: $0) }
    }

    static func runBlueprints(_ args: [String]) -> Int32 {
        let list = discoverBlueprints()
        let sub = args.first ?? "list"
        switch sub {
        case "list":
            print("Copy-and-own ZeroKit Blueprints (\(list.count) pure ZeroKitCore files):")
            for bp in list {
                print("  - \(bp.name)")
            }
            print("\nInspect: swift run zerokit blueprints show <Name>")
            print("Copy:    swift run zerokit blueprints copy <Name> <DestDir>")
            return 0
        case "show":
            guard let query = args.dropFirst().first else {
                fputs("Usage: swift run zerokit blueprints show <Name>\n", stderr)
                return 2
            }
            guard let match = list.first(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) else {
                fputs("Blueprint '\(query)' not found. Run `swift run zerokit blueprints list`.\n", stderr)
                return 1
            }
            if let text = try? String(contentsOf: match.url, encoding: .utf8) {
                print(text)
                return 0
            }
            fputs("Failed to read \(match.url.path)\n", stderr)
            return 1
        case "copy":
            let force = args.contains("--force")
            let positional = args.filter { $0 != "--force" }
            guard positional.count >= 3 else {
                fputs("Usage: swift run zerokit blueprints copy <Name> <DestDir> [--force]\n", stderr)
                return 2
            }
            let query = positional[1]
            let destDir = URL(fileURLWithPath: positional[2], isDirectory: true)
            // Strict match against discovered blueprint names eliminates any path traversal.
            guard let match = list.first(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) else {
                fputs("Blueprint '\(query)' not found. Run `swift run zerokit blueprints list`.\n", stderr)
                return 1
            }
            do {
                try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
                let dst = destDir.appendingPathComponent(match.url.lastPathComponent)
                let canonSrc = match.url.standardizedFileURL.resolvingSymlinksInPath()
                let canonDst = dst.standardizedFileURL.resolvingSymlinksInPath()
                if canonSrc == canonDst {
                    fputs("Refusing to copy blueprint onto itself: \(canonDst.path)\n", stderr)
                    return 1
                }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dst.path, isDirectory: &isDir) {
                    if isDir.boolValue {
                        fputs("Refusing to overwrite directory at \(dst.path)\n", stderr)
                        return 1
                    }
                    // Compare filesystem identities (st_dev + st_ino) to reject hard-linked copies onto the source file.
                    if let srcID = try? match.url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
                       let dstID = try? dst.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
                       srcID.isEqual(dstID) {
                        fputs("Refusing to copy blueprint onto a hard link of itself: \(dst.path)\n", stderr)
                        return 1
                    }
                    guard force else {
                        fputs("Destination already exists: \(dst.path) (pass --force to overwrite)\n", stderr)
                        return 1
                    }
                }
                // Read source fully first and commit via atomic replacement so a failed read/write never destroys dst.
                let payload = try Data(contentsOf: match.url)
                try payload.write(to: dst, options: .atomic)
                print("Copied \(match.url.lastPathComponent) -> \(dst.path)")
                return 0
            } catch {
                fputs("Copy failed: \(error.localizedDescription)\n", stderr)
                return 1
            }
        default:
            fputs("Unknown blueprints subcommand '\(sub)'. Use: list | show <Name> | copy <Name> <DestDir>\n", stderr)
            return 2
        }
    }
}
