import Darwin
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
        ZeroKit CLI — shadcn/ui + Radix for Native Metal (macOS & iOS)

        Commands:
          swift run zerokit init <AppName> <DestDir> [--blueprint <Name|Slug>] [--theme <Preset>] [--force]
          swift run zerokit add <Name|Slug> [<Name|Slug> ...] <DestDir> [--force]
          swift run zerokit diff <Name|Slug> <LocalFile.swift>
          swift run zerokit blueprints [list [--json] | info <Name|Slug> | show <Name|Slug> | copy <Name|Slug> <DestDir>]
          swift run zerokit docs [quickstart | themes | shaders | input | testing | invariants | edr]
          swift run zerokit doctor [--json]
          swift run zerokit checklist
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
            Package.swift (`// swift-tools-version: 5.10`, macOS 14+ / iOS 17+):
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
            `Compositor` is non-isolated (safe to construct/render offscreen on any thread); `ZeroKitCanvasView` & `ZeroKitTestHarness` are `@MainActor`.

            Minimal macOS controller (`ZeroKitPageController`):
              @MainActor final class MyController: ZeroKitPageController {
                  func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
                  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                  hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                      ctx.addRect(CGRect(origin: .zero, size: viewportPt), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                      ctx.registerHit(HitRegion(id: "btn", rectPt: CGRect(x: 20, y: 20, width: 120, height: 36), role: .button, label: "Go"))
                  }
                  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
              }
              let canvas = try ZeroKitCanvasView(frame: rect)
              canvas.controller = myController

            Copy-and-own pure-ZeroKitCore blueprints (`shadcn` workflow):
              swift run zerokit init MyApp ./MyApp --blueprint whiteboard --theme graphite
              swift run zerokit add whiteboard ./MyApp/Sources/MyApp/Blueprints
              swift run zerokit blueprints list --json
            Topics:
              swift run zerokit docs themes | shaders | input | testing | invariants | edr
            """)
        case "themes", "theme":
            print("""
            ZeroKit Composable Design Tokens (`ZeroKitTheme` — shadcn/ui for Metal)
            -----------------------------------------------------------------------
            Set `ctx.theme` inside `buildScene` or on `canvasView.renderContext.theme`:
              ctx.theme = .apple        // Default calibrated macOS 26 / iOS 26 Liquid Glass
              ctx.theme = .graphite     // Crisp neutral slate (Linear / Raycast / Xcode feel, radiusScale 0.72)
              ctx.theme = .editorial    // Warm paper & espresso ink (Notion / Craft / reading apps)
              ctx.theme = .midnightOLED // Pure #000000 OLED canvas + electric sapphire accents
              ctx.theme = .highContrast // Crisp WCAG AAA opaque surfaces & strong borders
            Helpers:
              ctx.palette               // Resolved `ZeroKitPalette` (canvasBg, surface, accent, textPrimary, border, ...)
              ctx.themeRadius(14)       // Scales corner radius by `ctx.theme.radiusScale`
              ZeroKitTheme.allPresets   // Iterate all 5 built-in presets for a live theme switcher
            """)
        case "shaders":
            print("""
            ZeroKit Custom Shaders, GPU Compute & Mode 11 Vectors
            -----------------------------------------------------
            1) Explicit GPU Compute (`ZeroKitComputeKernel` + `ZeroKitStorageBuffer<T: BitwiseCopyable>`):
               Buffer slots: `buffers[0..<N]` -> `[[buffer(0..N-1)]]`, `uniforms` -> `[[buffer(uniformBufferIndex ?? N)]]`,
               `textures[0..<M]` -> `[[texture(0..M-1)]]`. `#include <metal_stdlib>` is auto-prepended.
                 struct Params { var scale: Float; var bias: Float }
                 let inBuf  = try ZeroKitStorageBuffer<Float>(device: dev, elements: [1, 2, 3, 4])
                 let outBuf = try ZeroKitStorageBuffer<Float>(device: dev, count: 4, repeating: 0)
                 let kernel = try ZeroKitComputeKernel(device: dev, mslSource: \"\"\"
                     struct Params { float scale; float bias; };
                     kernel void saxpy(device const float* src [[buffer(0)]], device float* dst [[buffer(1)]],
                                       constant Params& p [[buffer(2)]], uint i [[thread_position_in_grid]]) {
                         dst[i] = src[i] * p.scale + p.bias;
                     }
                 \"\"\", kernelFunction: "saxpy")
                 try kernel.runSync1D(commandQueue: q, count: 4, buffers: [inBuf.buffer, outBuf.buffer], uniforms: Params(scale: 2, bias: 1))
                 let values: [Float] = outBuf.snapshot() // in-frame: kernel.dispatch1D(commandBuffer: pass.commandBuffer, ...)

            2) Explicit Custom Fragment Pass (`ZeroKitShaderEffect` + `CompositorRenderHooks`):
               Injected vertex output struct (`[[stage_in]]`):
                 struct ZeroKitEffectVertexOut { float4 position [[position]]; float2 uv; float2 pixelPos; };
               Uniforms bind at `[[buffer(0)]]`; `#include <metal_stdlib>` is auto-prepended; `blendMode` defaults to `.alpha`.
               Hooks (`background`, `preGlass`, `postGlass`, `overlay`) return `Int` (draw count):
                 let compositor = try Compositor(device: dev)
                 let fx = try ZeroKitShaderEffect(device: compositor.device, mslSource: \"\"\"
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
            - `var camera = ZeroKitCanvasCamera(originWorldPt: CGPoint, zoom: Float, minZoom: Float, maxZoom: Float)` (`struct`, value type):
                worldToScreen(_: CGPoint/CGRect) / screenToWorld(_: CGPoint/CGRect)
                pan(byScreenDelta: CGPoint) / endPan(velocityScreenPtPerSec: SIMD2<Float>) / zoom(by: Float, aroundScreenPt: CGPoint)
                setZoom(_: Float, aroundScreenPt: CGPoint, animated: Bool) / fitToWorldRect(_: CGRect, viewportPt: CGSize, paddingPt: CGFloat, animated: Bool)
                visibleWorldRect(viewportPt: CGSize, overscanPt: CGFloat) -> CGRect / adaptiveGridStep(baseWorldStep: CGFloat, minScreenStepPt: CGFloat) -> CGFloat
                step(dt: Float, reduceMotion: Bool) -> Bool
            - `ZeroKitSnapEngine`: Figma/tldraw magnetic alignment & smart-guide solver (`snapMove(candidateRect:targets:thresholdWorldPt:)`, `snapEdge(...)`).
            - `ZeroKitOverlayManager`: modal/sheet/popover/dialog stack, `activeModalMinZOrder`, Escape boundary, focus save/restore.
            - `ZeroKitShortcutRouter` + `ZeroKitKeyChord` (`.cmd("z")`, `.cmdShift("z")`, `.escape`): layered scopes, conflict detection, badges (`⇧⌘Z`).
            - `ZeroKitSelectionModel<ID>`: click, `⌘`-toggle, `⇧`-range, 1D/2D arrows, 1D/2D marquee lasso + `cancelMarquee()`.
            - `ZeroKitUndoStack<State>`: bounded undo/redo with uptime coalescing and post-undo boundary sealing.
            - `ZeroKitSplitLayout`: horizontal/vertical draggable split pane with 120 Hz collapsible spring.
            - `ZeroKitTextBuffer`: pure-ZeroKitCore UTF-16 piece-table large text buffer (O(1) zero-copy load, line index, O(pieces) undo/redo).
            - `ZeroKitTextFieldController` (macOS): reusable IME/CJK, secure Unicode masking, undo/redo, GlyphAtlas parity.
            - Accessibility: `announceForAccessibility(_:)`, `accessibilityCustomActions(for:)` (macOS & iOS), and macOS VoiceOver Custom Rotors (`ZeroKitAXRotorKind` / `accessibilityCustomRotors`).
            """)
        case "testing":
            print("""
            ZeroKit Agent Verification & GPU Probing (`import ZeroKitTestKit`)
            ------------------------------------------------------------------
            `import ZeroKitTestKit` re-exports `ZeroKitCore` and `ZeroKitMac` (including `ZeroKitPageController`).

            1) IEEE-754 `.rgba32Float` GPU Math Oracle (`ZeroKitShaderProbe`):
               `evaluate1D` injects `uint idx`, `float u` ([0,1]), `float2 uv`, and optional `ZeroKitShaderSource.source` helpers:
                 let probe = try ZeroKitShaderProbe()
                 let out: [SIMD4<Float>] = try probe.evaluate1D(sampleCount: 16, includeZeroKitCoreHelpers: false) {
                     \"\"\"
                     float x = float(idx) * 0.25;
                     return float4(x * x, sin(x), -x, 1.0);
                     \"\"\"
                 }
                 try ZeroKitShaderProbe.assertClose(out[4], expected: SIMD4(1, sin(1), -1, 1), tolerance: 1e-5, label: "x^2")
               Also: `evaluate(mslSource:fragmentFunction:width:height:uniforms:includeZeroKitCoreHelpers:)`.

            2) Deterministic Headless UI Harness (`@MainActor ZeroKitTestHarness`):
                 let harness = try ZeroKitTestHarness(viewportPt: CGSize(width: 640, height: 400), buildScene: { ctx, vp, _, _, _ in
                     ctx.addRect(CGRect(origin: .zero, size: vp), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                     ctx.addRect(CGRect(x: 20, y: 20, width: 120, height: 40), radiusPt: 10, fill: ctx.palette.accent, layer: .baseChrome)
                     ctx.registerHit(HitRegion(id: "ok", rectPt: CGRect(x: 20, y: 20, width: 120, height: 40), role: .button, label: "OK"))
                 }, onAction: { id in /* handle click */ })
                 let (img, scene, metrics) = try harness.renderFrame()
                 let report = try harness.auditInvariants() // ZeroKitInvariantReport (.passed, .violations, .cpuEncodeMs)
                 let click = try harness.click(id: "ok")    // ZeroKitSyntheticClickResult (.dispatched, .targetID, .pointPt)
                 // samplePixel takes PIXEL coords (default harness scale = 2.0, so pt * Int(harness.scale)):
                 let px: SIMD4<Float>? = ZeroKitPixelOracle.samplePixel(in: img, x: 160, y: 80) // RGBA in 0..1
               Also: `init(controller:viewportPt:scale:isLightMode:shaderOverride:)`, `pressTab()`, `scrollTrackpad(...)`, `drag(...)`.

            3) Universal MCP: `Scripts/zerokit-mcp.py` (`ZEROKIT_APP_BINARY=/path/to/MyApp.app`).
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
            print("Unknown docs topic '\(topic ?? "")'. Available: quickstart, themes, shaders, input, testing, invariants, edr")
        }
    }

    // MARK: - Copy-and-Own Blueprints Registry (`shadcn` Metadata + Copy/Add/Init)

    struct BlueprintMeta: Codable {
        let name: String
        let slug: String
        let summary: String
        let primitives: [String]
        let platforms: [String]
        let lines: Int
        let filename: String
    }

    static let blueprintCatalog: [String: (slug: String, summary: String, primitives: [String])] = [
        "CommandPalettePopoverBlueprint": ("command-palette", "Fuzzy-searchable Cmd+K modal command palette with keyboard selection and backdrop dismissal.", ["ZeroKitOverlayManager", "TextEditorState", "ZeroKitShortcutRouter"]),
        "FloatingSidebarShellBlueprint": ("sidebar", "Floating Liquid Glass translucent macOS sidebar shell with collapsible spring rail.", ["FlexLayout", "Spring1D", "RenderContext"]),
        "InfiniteCanvasNodeGraphBlueprint": ("node-graph", "Infinite-canvas shader/workflow node graph with Bezier wires, marquee selection, and undo.", ["ZeroKitCanvasCamera", "ZeroKitSelectionModel", "ZeroKitUndoStack", "Mode 11 Bezier"]),
        "InfiniteCanvasWhiteboardBlueprint": ("whiteboard", "tldraw-style infinite canvas with shapes, sticky notes, bound Bezier arrows, freehand ink, smart snap guides, minimap & JSON.", ["ZeroKitCanvasCamera", "ZeroKitSnapEngine", "ZeroKitSelectionModel", "ZeroKitUndoStack", "ZeroKitShortcutRouter"]),
        "LargeTextEditorBlueprint": ("editor", "Virtualized 100k-line editable code/prose editor on an O(log L) UTF-16 piece-table with gutter, find & undo.", ["ZeroKitTextBuffer", "ScrollAxisState", "ZeroKitShortcutRouter"]),
        "LiquidGlassTabBarBlueprint": ("tab-bar", "Elastic Liquid Glass pill tab bar with smooth selection indicator spring and keyboard focus.", ["Spring1D", "LiquidGlassMorphField", "RenderContext"]),
        "MarqueeSelectableGridBlueprint": ("marquee-grid", "Responsive auto-grid with 2D keyboard navigation, Cmd/Shift multi-select, and marquee lasso.", ["ZeroKitSelectionModel", "FlexLayout", "ScrollAxisState"]),
        "MasonryHeroLightboxBlueprint": ("masonry", "Variable-aspect masonry photo gallery with 120 Hz shared-element hero lightbox zoom.", ["MasonryLayout", "ZeroKitMorphGroup", "TexturePool"]),
        "NativeInspectorFormBlueprint": ("inspector", "Native macOS inspector panel with grouped sections, sliders, toggles, and segmented controls.", ["FlexLayout", "RenderContext", "ZeroKitPalette"]),
        "SplitInspectorBlueprint": ("split-inspector", "Draggable resizable 2-pane split layout with 120 Hz collapsible inspector spring.", ["ZeroKitSplitLayout", "Spring1D", "RenderContext"]),
        "StreamingList100kBlueprint": ("streaming-list", "100k-row variable-height virtualized streaming feed with zero-drift anchor lock.", ["VirtualListLayout", "ScrollAxisState", "RenderContext"]),
        "DataTableVirtualBlueprint": ("data-table", "Virtualized 100k-row multi-column sortable, resizable-column data table with sticky header & keyboard nav.", ["ScrollAxisState", "ZeroKitSelectionModel", "ZeroKitShortcutRouter", "ZeroKitTheme"]),
        "SettingsWindowBlueprint": ("settings", "Native macOS Settings window with glass sidebar categories, grouped controls, and live ZeroKitTheme switcher.", ["ZeroKitTheme", "ScrollAxisState", "RenderContext"]),
        "KanbanBoardBlueprint": ("kanban", "Drag-and-drop multi-column Kanban board with live drop-slot preview, independent column scroll & undo/redo.", ["ZeroKitUndoStack", "ScrollAxisState", "ZeroKitShortcutRouter", "ZeroKitTheme"])
    ]

    static func discoverBlueprints() -> [(name: String, url: URL, meta: BlueprintMeta)] {
        let dir = repoRootURL().appendingPathComponent("Sources/ZeroKitRecipes/Blueprints")
        guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return entries
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let name = url.deletingPathExtension().lastPathComponent
                let info = blueprintCatalog[name]
                let defaultSlug = name
                    .replacingOccurrences(of: "Blueprint", with: "")
                    .lowercased()
                let lineCount = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0
                let meta = BlueprintMeta(
                    name: name,
                    slug: info?.slug ?? defaultSlug,
                    summary: info?.summary ?? "Pure-ZeroKitCore copy-and-own UI blueprint.",
                    primitives: info?.primitives ?? ["ZeroKitCore"],
                    platforms: ["macOS 14+", "iOS 17+"],
                    lines: lineCount,
                    filename: url.lastPathComponent
                )
                return (name: name, url: url, meta: meta)
            }
    }

    static func resolveBlueprint(query rawQuery: String, in list: [(name: String, url: URL, meta: BlueprintMeta)]) -> (name: String, url: URL, meta: BlueprintMeta)? {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q == "canvas" {
            if let wb = list.first(where: { $0.name == "InfiniteCanvasWhiteboardBlueprint" }) { return wb }
        }
        return list.first {
            $0.name.lowercased() == q
                || $0.meta.slug.lowercased() == q
                || $0.name.replacingOccurrences(of: "Blueprint", with: "").lowercased() == q
        }
    }

    static func containsControlCharacters(_ raw: String) -> Bool {
        raw.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    static func shellQuote(_ raw: String) -> String {
        let escaped = raw.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    static func isSymlinkPath(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// Verifies that no existing component along `dir` relative to `base` (inclusive) is a symlink.
    static func validateNoSymlinkComponents(from base: URL, to dir: URL) -> String? {
        let baseStd = base.standardizedFileURL
        let dirStd = dir.standardizedFileURL
        if isSymlinkPath(baseStd.path) {
            return "Refusing to write through symlinked root directory: \(baseStd.path)"
        }
        let baseComps = baseStd.pathComponents
        let dirComps = dirStd.pathComponents
        guard dirComps.count >= baseComps.count && Array(dirComps.prefix(baseComps.count)) == baseComps else {
            return "Target path escapes destination root: \(dirStd.path)"
        }
        var cur = baseStd
        for comp in dirComps.dropFirst(baseComps.count) {
            cur = cur.appendingPathComponent(comp, isDirectory: true)
            if isSymlinkPath(cur.path) {
                return "Refusing to write through symlinked directory component: \(cur.path)"
            }
        }
        return nil
    }

    /// Rejects any user-created symlinked ancestor component in `destDir` (allowing macOS's standard
    /// system root aliases `/tmp -> /private/tmp`, `/var -> /private/var`, `/etc -> /private/etc`).
    static func validateDestDirNoSymlinks(_ destDir: URL) -> String? {
        let std = destDir.standardizedFileURL
        let comps = std.pathComponents
        var cur = URL(fileURLWithPath: "/", isDirectory: true)
        let systemRootAliases: Set<String> = ["/tmp", "/var", "/etc"]
        for comp in comps.dropFirst() {
            cur = cur.appendingPathComponent(comp, isDirectory: true)
            let p = cur.path
            if systemRootAliases.contains(p) { continue }
            if isSymlinkPath(p) {
                return "Refusing to write through symlinked directory component: \(p)"
            }
        }
        return nil
    }

    /// Writes `data` to `dst` safely: rejects symlinks & multiply-linked hardlinks (`st_nlink > 1`),
    /// uses exclusive creation (`O_EXCL | O_NOFOLLOW`) when `!force`, and atomic temp-file + `rename` when `force`.
    static func writeFileNoFollow(_ data: Data, to dst: URL, force: Bool) throws {
        var existingStat = stat()
        if lstat(dst.path, &existingStat) == 0 {
            if (existingStat.st_mode & S_IFMT) == S_IFLNK {
                throw NSError(domain: "ZeroKitCLI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Refusing to overwrite symlink: \(dst.path)"])
            }
            if (existingStat.st_mode & S_IFMT) == S_IFDIR {
                throw NSError(domain: "ZeroKitCLI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Refusing to overwrite directory: \(dst.path)"])
            }
            if existingStat.st_nlink > 1 {
                throw NSError(domain: "ZeroKitCLI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Refusing to overwrite multiply-linked hardlink file: \(dst.path)"])
            }
            guard force else {
                throw NSError(domain: "ZeroKitCLI", code: 1, userInfo: [NSLocalizedDescriptionKey: "Destination already exists: \(dst.path) (pass --force to overwrite)"])
            }
        }

        let writeBytesToFD: (Int32, String) throws -> Void = { fd, label in
            try data.withUnsafeBytes { rawBuf in
                guard let basePtr = rawBuf.baseAddress else { return }
                var remaining = rawBuf.count
                var offset = 0
                while remaining > 0 {
                    let written = Darwin.write(fd, basePtr.advanced(by: offset), remaining)
                    if written < 0 {
                        if errno == EINTR { continue }
                        let errStr = String(cString: strerror(errno))
                        throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed writing \(label): \(errStr)"])
                    }
                    remaining -= written
                    offset += written
                }
            }
        }

        if !force {
            let fd = open(dst.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o644))
            guard fd >= 0 else {
                let errStr = String(cString: strerror(errno))
                throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to open \(dst.path): \(errStr)"])
            }
            defer { close(fd) }
            try writeBytesToFD(fd, dst.path)
            return
        }

        // Force overwrite: stage into a unique sibling temp file and atomically rename (never truncates in-place!)
        let tmpName = ".\(dst.lastPathComponent).zk_tmp_\(ProcessInfo.processInfo.processIdentifier)_\(UUID().uuidString.prefix(8))"
        let tmpURL = dst.deletingLastPathComponent().appendingPathComponent(tmpName)
        let fd = open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o644))
        guard fd >= 0 else {
            let errStr = String(cString: strerror(errno))
            throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to stage temp file \(tmpURL.path): \(errStr)"])
        }
        do {
            try writeBytesToFD(fd, tmpURL.path)
            close(fd)
            if Darwin.rename(tmpURL.path, dst.path) != 0 {
                let errStr = String(cString: strerror(errno))
                unlink(tmpURL.path)
                throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed atomic replace \(dst.path): \(errStr)"])
            }
        } catch {
            close(fd)
            unlink(tmpURL.path)
            throw error
        }
    }

    static func preflightBlueprintCopy(src: URL, toDir destDir: URL, force: Bool) -> String? {
        if containsControlCharacters(destDir.path) {
            return "Destination path contains control characters."
        }
        if let symErr = validateDestDirNoSymlinks(destDir) {
            return symErr
        }
        let dst = destDir.appendingPathComponent(src.lastPathComponent)
        var st = stat()
        if lstat(dst.path, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                return "Refusing to overwrite symlink at \(dst.path)"
            }
            if (st.st_mode & S_IFMT) == S_IFDIR {
                return "Refusing to overwrite directory at \(dst.path)"
            }
            if st.st_nlink > 1 {
                return "Refusing to overwrite multiply-linked hardlink at \(dst.path)"
            }
            if let srcID = try? src.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
               let dstID = try? dst.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
               srcID.isEqual(dstID) {
                return "Refusing to copy blueprint onto itself or a hard link of itself: \(dst.path)"
            }
            if !force {
                return "Destination already exists: \(dst.path) (pass --force to overwrite)"
            }
        }
        let canonSrc = src.standardizedFileURL.resolvingSymlinksInPath()
        let canonDst = dst.standardizedFileURL.resolvingSymlinksInPath()
        if canonSrc == canonDst {
            return "Refusing to copy blueprint onto itself: \(canonDst.path)"
        }
        return nil
    }

    static func copyBlueprintFile(src: URL, toDir destDir: URL, force: Bool) -> Int32 {
        if let err = preflightBlueprintCopy(src: src, toDir: destDir, force: force) {
            fputs("\(err)\n", stderr)
            return 1
        }
        do {
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let dst = destDir.appendingPathComponent(src.lastPathComponent)
            let payload = try Data(contentsOf: src)
            try writeFileNoFollow(payload, to: dst, force: force)
            print("Added \(src.lastPathComponent) -> \(dst.path)")
            return 0
        } catch {
            fputs("Copy failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    static func runAdd(_ args: [String]) -> Int32 {
        var force = false
        var positional: [String] = []
        for a in args {
            if a == "--force" {
                force = true
            } else if a.hasPrefix("--") {
                fputs("Unknown option '\(a)'.\n", stderr)
                return 2
            } else {
                positional.append(a)
            }
        }
        guard positional.count >= 2 else {
            fputs("Usage: swift run zerokit add <Name|Slug> [<Name|Slug> ...] <DestDir> [--force]\n", stderr)
            fputs("Example: swift run zerokit add whiteboard data-table kanban ./Sources/MyApp/Blueprints\n", stderr)
            return 2
        }
        let queries = Array(positional.dropLast())
        let destPath = positional.last!
        guard !containsControlCharacters(destPath) else {
            fputs("Destination path contains invalid control characters.\n", stderr)
            return 2
        }
        let list = discoverBlueprints()
        var matches: [(name: String, url: URL, meta: BlueprintMeta)] = []
        var seenNames = Set<String>()
        for q in queries {
            guard let match = resolveBlueprint(query: q, in: list) else {
                fputs("Blueprint '\(q)' not found. Run `swift run zerokit blueprints list`.\n", stderr)
                return 1
            }
            if seenNames.insert(match.name).inserted {
                matches.append(match)
            }
        }
        let destDir = URL(fileURLWithPath: destPath, isDirectory: true)
        // Preflight EVERY blueprint and stage ALL payloads in memory before mutating disk
        var staged: [(match: (name: String, url: URL, meta: BlueprintMeta), payload: Data)] = []
        for m in matches {
            if let err = preflightBlueprintCopy(src: m.url, toDir: destDir, force: force) {
                fputs("\(err)\n", stderr)
                return 1
            }
            do {
                let data = try Data(contentsOf: m.url)
                staged.append((m, data))
            } catch {
                fputs("Failed to read source blueprint \(m.url.lastPathComponent): \(error.localizedDescription)\n", stderr)
                return 1
            }
        }
        do {
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            for item in staged {
                let dst = destDir.appendingPathComponent(item.match.url.lastPathComponent)
                try writeFileNoFollow(item.payload, to: dst, force: force)
                print("Added \(item.match.url.lastPathComponent) -> \(dst.path)")
                print("  Summary:    \(item.match.meta.summary)")
                print("  Primitives: \(item.match.meta.primitives.joined(separator: ", "))")
            }
        } catch {
            fputs("Copy failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
        print("You now own 100% of \(matches.count == 1 ? matches[0].meta.filename : "\(matches.count) blueprints") — reshape layout, shaders, and tokens freely.")
        return 0
    }

    static func runDiff(_ args: [String]) -> Int32 {
        guard args.count == 2, !args[0].hasPrefix("--"), !args[1].hasPrefix("--") else {
            fputs("Usage: swift run zerokit diff <Name|Slug> <LocalFile.swift>\n", stderr)
            fputs("Example: swift run zerokit diff whiteboard ./Sources/MyApp/Blueprints/InfiniteCanvasWhiteboardBlueprint.swift\n", stderr)
            return 2
        }
        let list = discoverBlueprints()
        guard let match = resolveBlueprint(query: args[0], in: list) else {
            fputs("Blueprint '\(args[0])' not found. Run `swift run zerokit blueprints list`.\n", stderr)
            return 2
        }
        let localPath = args[1]
        guard !containsControlCharacters(localPath) else {
            fputs("Local file path contains invalid control characters.\n", stderr)
            return 2
        }
        var st = stat()
        guard stat(localPath, &st) == 0 else {
            fputs("Local blueprint file not found: \(localPath)\n", stderr)
            return 2
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            fputs("Refusing to diff non-regular file (directory/FIFO/device): \(localPath)\n", stderr)
            return 2
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/diff")
        proc.arguments = [
            "-u",
            "--label", "upstream/\(match.meta.filename)",
            "--label", "local/\(URL(fileURLWithPath: localPath).lastPathComponent)",
            "--",
            match.url.path,
            localPath
        ]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        do {
            try proc.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                print("Identical to upstream \(match.meta.filename) (0 lines changed).")
                return 0
            } else if proc.terminationStatus == 1 {
                if let text = String(data: outData, encoding: .utf8) {
                    print(text, terminator: "")
                }
                return 1
            } else {
                if let errText = String(data: errData, encoding: .utf8), !errText.isEmpty {
                    fputs(errText, stderr)
                }
                return 2
            }
        } catch {
            fputs("Failed to execute diff: \(error.localizedDescription)\n", stderr)
            return 2
        }
    }

    static func isValidSwiftIdentifier(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64 else { return false }
        let keywords: Set<String> = [
            "class", "struct", "enum", "protocol", "func", "var", "let", "import", "return",
            "switch", "case", "default", "for", "while", "if", "else", "guard", "self", "Self", "nil", "true", "false",
            "ZeroKit", "ZeroKitCore", "ZeroKitMac", "ZeroKitIOS", "ZeroKitTestKit", "ZeroKitRecipes"
        ]
        guard !keywords.contains(name) else { return false }
        let scalars = Array(name.unicodeScalars)
        guard let first = scalars.first,
              (first >= "A" && first <= "Z") || (first >= "a" && first <= "z") else { return false }
        for s in scalars.dropFirst() {
            let ok = (s >= "A" && s <= "Z") || (s >= "a" && s <= "z") || (s >= "0" && s <= "9") || s == "_"
            if !ok { return false }
        }
        return true
    }

    static func swiftStringLiteral(_ raw: String) -> String {
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func runInit(_ args: [String]) -> Int32 {
        var force = false
        var blueprintArg: String? = nil
        var themeArg: String = "apple"
        var zeroKitPathArg: String? = nil
        var positional: [String] = []

        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "--force" {
                force = true
                i += 1
            } else if a == "--blueprint" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { fputs("Missing value for --blueprint.\n", stderr); return 2 }
                blueprintArg = args[i + 1]
                i += 2
            } else if a == "--theme" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { fputs("Missing value for --theme.\n", stderr); return 2 }
                themeArg = args[i + 1]
                i += 2
            } else if a == "--zeroKitPath" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { fputs("Missing value for --zeroKitPath.\n", stderr); return 2 }
                zeroKitPathArg = args[i + 1]
                i += 2
            } else if a.hasPrefix("--") {
                fputs("Unknown option '\(a)'.\n", stderr)
                return 2
            } else {
                positional.append(a)
                i += 1
            }
        }

        guard positional.count == 2 else {
            fputs("Usage: swift run zerokit init <AppName> <DestDir> [--blueprint <Name|Slug>] [--theme <apple|graphite|editorial|midnightOLED|highContrast>] [--zeroKitPath <Path>] [--force]\n", stderr)
            return 2
        }

        let appName = positional[0]
        guard isValidSwiftIdentifier(appName) else {
            fputs("Invalid AppName '\(appName)'. Use a valid Swift identifier (letters, digits, underscore; starting with a letter).\n", stderr)
            return 2
        }
        guard !containsControlCharacters(positional[1]) else {
            fputs("Destination path contains invalid control characters.\n", stderr)
            return 2
        }
        if let zkArg = zeroKitPathArg, containsControlCharacters(zkArg) {
            fputs("--zeroKitPath contains invalid control characters.\n", stderr)
            return 2
        }

        let validThemes: [String: String] = [
            "apple": ".apple",
            "graphite": ".graphite",
            "editorial": ".editorial",
            "midnightoled": ".midnightOLED",
            "midnight_oled": ".midnightOLED",
            "highcontrast": ".highContrast",
            "high_contrast": ".highContrast"
        ]
        guard let themeExpr = validThemes[themeArg.lowercased()] else {
            fputs("Invalid --theme '\(themeArg)'. Choose: apple, graphite, editorial, midnightOLED, highContrast.\n", stderr)
            return 2
        }

        let allBlueprints = discoverBlueprints()
        var chosenBP: (name: String, url: URL, meta: BlueprintMeta)? = nil
        if let bpQuery = blueprintArg {
            guard let match = resolveBlueprint(query: bpQuery, in: allBlueprints) else {
                fputs("Blueprint '\(bpQuery)' not found. Run `swift run zerokit blueprints list`.\n", stderr)
                return 1
            }
            chosenBP = match
        }

        let destRoot = URL(fileURLWithPath: positional[1], isDirectory: true).standardizedFileURL
        let canonDest = destRoot.resolvingSymlinksInPath().path
        let canonRepo = repoRootURL().standardizedFileURL.resolvingSymlinksInPath().path
        let zkURL = (zeroKitPathArg.map { URL(fileURLWithPath: $0).standardizedFileURL } ?? repoRootURL().standardizedFileURL)
        let zkPath = zkURL.path
        let zkPackageIdentity = zkURL.lastPathComponent

        // Refuse scaffolding directly inside ZeroKit's own repository tree
        if canonDest == canonRepo || canonDest.hasPrefix(canonRepo + "/") {
            fputs("Refusing to scaffold app inside ZeroKit repository: \(canonDest)\n", stderr)
            return 1
        }

        let srcDir = destRoot.appendingPathComponent("Sources/\(appName)", isDirectory: true)
        let testDir = destRoot.appendingPathComponent("Tests/\(appName)Tests", isDirectory: true)
        let bpDir = srcDir.appendingPathComponent("Blueprints", isDirectory: true)

        // Reject any symlinked directory component along all target directories before creating/writing anything
        for dirToCheck in [srcDir, testDir] + (chosenBP != nil ? [bpDir] : []) {
            if let symErr = validateNoSymlinkComponents(from: destRoot, to: dirToCheck) {
                fputs("\(symErr)\n", stderr)
                return 1
            }
        }

        let pkgFile = destRoot.appendingPathComponent("Package.swift")
        let mainFile = srcDir.appendingPathComponent("main.swift")
        let testFile = testDir.appendingPathComponent("\(appName)Tests.swift")
        let agentsFile = destRoot.appendingPathComponent("AGENTS.md")
        var plannedOutputs: [URL] = [pkgFile, mainFile, testFile, agentsFile]
        if let bp = chosenBP {
            plannedOutputs.append(bpDir.appendingPathComponent(bp.url.lastPathComponent))
        }

        // Preflight every output file before touching disk
        for outURL in plannedOutputs {
            if isSymlinkPath(outURL.path) {
                fputs("Refusing to overwrite symlink: \(outURL.path)\n", stderr)
                return 1
            }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: outURL.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    fputs("Refusing to overwrite directory: \(outURL.path)\n", stderr)
                    return 1
                }
                if !force {
                    fputs("Target file already exists: \(outURL.path) (pass --force to overwrite)\n", stderr)
                    return 1
                }
            }
        }

        do {
            try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)

            if let bp = chosenBP {
                let rc = copyBlueprintFile(src: bp.url, toDir: bpDir, force: force)
                guard rc == 0 else { return rc }
            }

            let packageSwift = """
            // swift-tools-version: 5.10
            import PackageDescription

            let package = Package(
                name: \(swiftStringLiteral(appName)),
                platforms: [.macOS(.v14)],
                dependencies: [
                    .package(path: \(swiftStringLiteral(zkPath)))
                ],
                targets: [
                    .executableTarget(
                        name: \(swiftStringLiteral(appName)),
                        dependencies: [
                            .product(name: "ZeroKitCore", package: \(swiftStringLiteral(zkPackageIdentity))),
                            .product(name: "ZeroKitMac", package: \(swiftStringLiteral(zkPackageIdentity)))
                        ]
                    ),
                    .testTarget(
                        name: \(swiftStringLiteral("\(appName)Tests")),
                        dependencies: [
                            .product(name: "ZeroKitCore", package: \(swiftStringLiteral(zkPackageIdentity))),
                            .product(name: "ZeroKitTestKit", package: \(swiftStringLiteral(zkPackageIdentity)))
                        ]
                    )
                ]
            )
            """

            let controllerSnippet: String
            if let bp = chosenBP, bp.name == "InfiniteCanvasWhiteboardBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let canvas = InfiniteCanvasWhiteboardBlueprint()
                    weak var canvasView: ZeroKitCanvasView?
                    var lastPointerPt: CGPoint?

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        canvas.step(dt: dt, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        lastPointerPt = pointerPt
                        ctx.theme = \(themeExpr)
                        canvas.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt), hoveredID: hoveredID, focusedID: focusedID)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        _ = canvas.handleAction(id: id)
                    }

                    func handleHover(id: String?, pointerPt: CGPoint?) {
                        lastPointerPt = pointerPt
                    }

                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
                        canvas.handlePointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers)
                    }

                    func handlePointerDrag(pointPt: CGPoint) {
                        canvas.handlePointerDrag(to: pointPt)
                    }

                    func handlePointerUp(pointPt: CGPoint) {
                        canvas.handlePointerUp()
                    }

                    func cancelActiveGestures() {
                        canvas.cancelPointerGesture()
                    }

                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        canvas.handleScroll(deltaX: 0, deltaY: deltaY, pointerPt: lastPointerPt, isCommandHeld: NSEvent.modifierFlags.contains(.command))
                    }

                    func handleHorizontalScroll(zoneID: String, deltaX: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        canvas.handleScroll(deltaX: deltaX, deltaY: 0, pointerPt: lastPointerPt, isCommandHeld: NSEvent.modifierFlags.contains(.command))
                    }

                    func handleKeyDown(_ event: KeyEvent) -> Bool {
                        canvas.handleKeyDown(event)
                    }

                    func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {
                        canvas.handlePinch(magnificationDelta: magnificationDelta, pointerPt: lastPointerPt)
                    }

                    var activeTextInputContext: ActiveTextInputContext? {
                        guard let eid = canvas.editingShapeID, let rect = canvas.editingTextRectPt, let atlas = canvasView?.compositor.atlas else { return nil }
                        let fSize = max(8.5, 13.0 * CGFloat(canvas.camera.zoom))
                        let layout = TextEditorLayout.compute(
                            text: canvas.textEditor.text,
                            atlas: atlas,
                            role: .regular,
                            fontSizePt: fSize,
                            lineHeightPt: max(Float(12), Float(17.5) * canvas.camera.zoom),
                            maxWidthPt: max(40, Float(rect.width)),
                            multiline: true
                        )
                        return ActiveTextInputContext(id: eid, rectPt: rect, layout: layout, multiline: true)
                    }

                    func readActiveTextEditor() -> TextEditorState? {
                        canvas.editingShapeID != nil ? canvas.textEditor : nil
                    }

                    func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) {
                        guard canvas.editingShapeID != nil else { return }
                        mutate(&canvas.textEditor)
                        canvas.syncInlineEditFromEditor()
                    }
                }
                """
            } else if let bp = chosenBP, bp.name == "LargeTextEditorBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let editor = LargeTextEditorBlueprint()
                    weak var canvasView: ZeroKitCanvasView?

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        editor.step(dt: dt)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        ctx.theme = \(themeExpr)
                        editor.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 16, dy: 16))
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}

                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
                        editor.handlePointerDown(at: pointPt, modifiers: modifiers)
                    }

                    func handlePointerDrag(pointPt: CGPoint) { editor.handlePointerDrag(to: pointPt) }
                    func handlePointerUp(pointPt: CGPoint) { editor.handlePointerUp() }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        editor.scrollY.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase)
                    }
                    func handleKeyDown(_ event: KeyEvent) -> Bool { editor.handleKeyDown(event) }
                }
                """
            } else if let bp = chosenBP, bp.name == "DataTableVirtualBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let table = DataTableVirtualBlueprint(rowCount: 100_000)
                    weak var canvasView: ZeroKitCanvasView?

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        table.step(dt: dt)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        ctx.theme = \(themeExpr)
                        table.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 16, dy: 16), hoveredID: hoveredID, focusedID: focusedID)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        _ = table.handleAction(id: id, modifiers: modifiers)
                    }

                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
                        table.handlePointerDown(at: pointPt, clickCount: clickCount)
                    }

                    func handlePointerDrag(pointPt: CGPoint) { table.handlePointerDrag(to: pointPt) }
                    func handlePointerUp(pointPt: CGPoint) { table.handlePointerUp() }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        table.scrollY.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase)
                    }
                    func handleKeyDown(_ event: KeyEvent) -> Bool { table.handleKeyDown(event) }
                }
                """
            } else if let bp = chosenBP, bp.name == "SettingsWindowBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let settings = SettingsWindowBlueprint(initialTheme: \(themeExpr))
                    weak var canvasView: ZeroKitCanvasView?

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        settings.step(dt: dt)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        settings.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 16, dy: 16), hoveredID: hoveredID, focusedID: focusedID)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        _ = settings.handleAction(id: id)
                    }

                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
                        settings.handlePointerDown(at: pointPt)
                    }

                    func handlePointerDrag(pointPt: CGPoint) { settings.handlePointerDrag(to: pointPt) }
                    func handlePointerUp(pointPt: CGPoint) { settings.handlePointerUp() }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        settings.scrollY.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase)
                    }
                }
                """
            } else if let bp = chosenBP, bp.name == "KanbanBoardBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let board = KanbanBoardBlueprint()
                    weak var canvasView: ZeroKitCanvasView?
                    var lastPointerPt: CGPoint?

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        board.step(dt: dt)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        lastPointerPt = pointerPt
                        ctx.theme = \(themeExpr)
                        board.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 16, dy: 16), hoveredID: hoveredID, focusedID: focusedID)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        _ = board.handleAction(id: id)
                    }

                    func handleHover(id: String?, pointerPt: CGPoint?) { lastPointerPt = pointerPt }
                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { board.handlePointerDown(at: pointPt) }
                    func handlePointerDrag(pointPt: CGPoint) { board.handlePointerDrag(to: pointPt) }
                    func handlePointerUp(pointPt: CGPoint) { board.handlePointerUp() }
                    func cancelActiveGestures() { board.cancelDrag() }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        board.handleVerticalScroll(
                            at: lastPointerPt,
                            deltaY: deltaY,
                            isTouchMayBegin: phase == .mayBegin,
                            isTouchActive: phase == .began || phase == .changed,
                            isTouchEnded: phase == .ended || phase == .cancelled,
                            isMomentum: momentumPhase == .began || momentumPhase == .changed,
                            isMomentumEnded: momentumPhase == .ended || momentumPhase == .cancelled,
                            isDiscrete: phase == [] && momentumPhase == [],
                            now: ProcessInfo.processInfo.systemUptime
                        )
                    }
                    func handleHorizontalScroll(zoneID: String, deltaX: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        board.scrollX.applyScrollInput(delta: deltaX, phase: phase, momentumPhase: momentumPhase)
                    }
                    func handleKeyDown(_ event: KeyEvent) -> Bool { board.handleKeyDown(event) }
                }
                """
            } else {
                let bpNote = chosenBP.map { "// Copied blueprint ready in Sources/\(appName)/Blueprints/\($0.meta.filename)\n" } ?? ""
                controllerSnippet = """
                \(bpNote)@MainActor
                final class AppController: ZeroKitPageController {
                    weak var canvasView: ZeroKitCanvasView?
                    var activeTheme: ZeroKitTheme = \(themeExpr)
                    let inspector = ZeroKitInspectorOverlay()
                    var counter: Int = 0

                    init() {
                        inspector.onThemeCycle = { [weak self] next in self?.activeTheme = next }
                    }

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        ctx.theme = activeTheme
                        ctx.addRect(CGRect(origin: .zero, size: viewportPt), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                        let card = CGRect(x: 40, y: 40, width: min(440, viewportPt.width - 80), height: 186)
                        let r = ctx.themeRadius(18)
                        ctx.addSoftShadow(card, radiusPt: r, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.25), layer: .glassChrome)
                        ctx.addLiquidGlass(card, radiusPt: r, border: ctx.palette.glassBorder, borderWidthPt: 0.75, layer: .glassChrome)
                        ctx.drawText(\(swiftStringLiteral(appName)), xPt: Float(card.minX + 24), yPt: Float(card.minY + 28), role: .semibold, sizePt: 20, color: ctx.palette.textPrimary, layer: .glassChrome)
                        ctx.drawText("1 NSView · Pure Metal · ⌥⌘I Inspector · Clicks: \\(counter)", xPt: Float(card.minX + 24), yPt: Float(card.minY + 62), role: .regular, sizePt: 13, color: ctx.palette.textSecondary, layer: .glassChrome)

                        let btn = CGRect(x: card.minX + 24, y: card.minY + 112, width: 148, height: 36)
                        let btnR = ctx.themeRadius(10)
                        let btnInk = ZeroKitTheme.accessibleForeground(on: ctx.palette.accent)
                        ctx.addRect(btn, radiusPt: btnR, fill: ctx.palette.accent, border: focusedID == "btn_inc" ? btnInk : .zero, borderWidthPt: focusedID == "btn_inc" ? 1.5 : 0, layer: .glassChrome)
                        ctx.drawText("Increment", xPt: Float(btn.minX + 36), yPt: Float(btn.minY + 10), role: .semibold, sizePt: 13, color: btnInk, layer: .glassChrome)
                        ctx.registerHit(HitRegion(id: "btn_inc", rectPt: btn, zOrder: 40, role: .button, label: "Increment Counter"))

                        inspector.draw(into: ctx, viewportPt: viewportPt, hoveredID: hoveredID, pointerPt: pointerPt)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        if inspector.handleAction(id: id, currentTheme: activeTheme) { return }
                        if id == "btn_inc" { counter += 1 }
                    }

                    func handleKeyDown(_ event: KeyEvent) -> Bool {
                        inspector.handleKeyDown(event)
                    }
                }
                """
            }

            let mainSwift = """
            import AppKit
            import ZeroKitCore
            import ZeroKitMac
            import simd

            \(controllerSnippet)

            @MainActor
            final class AppDelegate: NSObject, NSApplicationDelegate {
                var window: NSWindow?
                let controller = AppController()

                func applicationDidFinishLaunching(_ notification: Notification) {
                    let frame = NSRect(x: 0, y: 0, width: 1120, height: 740)
                    let win = NSWindow(
                        contentRect: frame,
                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                        backing: .buffered,
                        defer: false
                    )
                    win.title = \(swiftStringLiteral(appName))
                    win.center()
                    do {
                        let canvas = try ZeroKitCanvasView(frame: frame)
                        canvas.controller = controller
                        controller.canvasView = canvas
                        win.contentView = canvas
                    } catch {
                        fatalError("Failed to initialize ZeroKitCanvasView: \\(error)")
                    }
                    win.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                    self.window = win
                }

                func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
            }

            MainActor.assumeIsolated {
                let app = NSApplication.shared
                app.setActivationPolicy(.regular)
                let delegate = AppDelegate()
                app.delegate = delegate
                app.run()
            }
            """

            let testSwift = """
            import XCTest
            import ZeroKitTestKit

            final class \(appName)Tests: XCTestCase {
                @MainActor
                func testHeadlessRenderAndInvariants() throws {
                    var clicks = 0
                    let harness = try ZeroKitTestHarness(
                        viewportPt: CGSize(width: 960, height: 640),
                        buildScene: { ctx, vp, _, _, _ in
                            ctx.theme = \(themeExpr)
                            ctx.addRect(CGRect(origin: .zero, size: vp), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                            let btn = CGRect(x: 40, y: 40, width: 140, height: 38)
                            ctx.addRect(btn, radiusPt: ctx.themeRadius(10), fill: ctx.palette.accent, layer: .baseChrome)
                            ctx.registerHit(HitRegion(id: "primary_cta", rectPt: btn, role: .button, label: "Primary Action"))
                        },
                        onAction: { id in
                            if id == "primary_cta" { clicks += 1 }
                        }
                    )
                    let (img, _, metrics) = try harness.renderFrame()
                    let report = try harness.auditInvariants()
                    XCTAssertTrue(report.passed, "Invariant violations: \\(report.violations)")
                    XCTAssertLessThan(metrics.cpuEncodeMs, 8.33)
                    XCTAssertGreaterThan(ZeroKitPixelOracle.averageLuminance(in: img), 0.001)

                    let click = try harness.click(id: "primary_cta")
                    XCTAssertTrue(click.dispatched)
                    XCTAssertEqual(clicks, 1)
                }
            }
            """

            let quotedZK = shellQuote(zkPath)
            let quotedDest = shellQuote(destRoot.path)
            let agentsMD = """
            # \(appName) — ZeroKit Metal UI App

            - **Kit, not framework:** Share `ZeroKitCore` + `ZeroKitMac` via SwiftPM; own all UI code inside `Sources/\(appName)/`.
            - **Add copy-and-own blueprints:** `swift run --package-path \(quotedZK) zerokit add <slug> Sources/\(appName)/Blueprints`
            - **Offline docs:** `swift run --package-path \(quotedZK) zerokit docs quickstart | themes | shaders | input | testing`
            - **Verify headless invariants:** `swift test` (checks 0 ghost clicks, VoiceOver AX projection, and <= 8.33 ms 120 Hz encode).
            """

            try writeFileNoFollow(Data(packageSwift.utf8), to: pkgFile, force: force)
            try writeFileNoFollow(Data(mainSwift.utf8), to: mainFile, force: force)
            try writeFileNoFollow(Data(testSwift.utf8), to: testFile, force: force)
            try writeFileNoFollow(Data(agentsMD.utf8), to: agentsFile, force: force)

            print("Scaffolded ZeroKit app '\(appName)' at \(destRoot.path)")
            if let bp = chosenBP {
                print("  Blueprint: \(bp.name) (owned in Sources/\(appName)/Blueprints/\(bp.meta.filename))")
            }
            print("  Theme:     \(themeExpr)")
            print("\nNext steps:")
            print("  cd \(quotedDest)")
            print("  swift test")
            print("  swift run")
            return 0
        } catch {
            fputs("Scaffold failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    static func runBlueprints(_ args: [String]) -> Int32 {
        let list = discoverBlueprints()
        let sub = args.first ?? "list"
        switch sub {
        case "list":
            if args.contains("--json") {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let data = try? enc.encode(list.map(\.meta)), let json = String(data: data, encoding: .utf8) {
                    print(json)
                    return 0
                }
                return 1
            }
            print("Copy-and-own ZeroKit Blueprints (\(list.count) pure ZeroKitCore files):")
            for bp in list {
                let paddedSlug = bp.meta.slug.padding(toLength: 18, withPad: " ", startingAt: 0)
                print("  - \(paddedSlug)  \(bp.name) (\(bp.meta.lines) lines)")
            }
            print("\nAdd:     swift run zerokit add <Slug|Name> <DestDir>")
            print("Info:    swift run zerokit blueprints info <Slug|Name>")
            print("JSON:    swift run zerokit blueprints list --json")
            return 0
        case "info":
            guard let query = args.dropFirst().first else {
                fputs("Usage: swift run zerokit blueprints info <Name|Slug>\n", stderr)
                return 2
            }
            guard let match = resolveBlueprint(query: query, in: list) else {
                fputs("Blueprint '\(query)' not found. Run `swift run zerokit blueprints list`.\n", stderr)
                return 1
            }
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(match.meta), let json = String(data: data, encoding: .utf8) {
                print(json)
                return 0
            }
            return 1
        case "show":
            guard let query = args.dropFirst().first else {
                fputs("Usage: swift run zerokit blueprints show <Name|Slug>\n", stderr)
                return 2
            }
            guard let match = resolveBlueprint(query: query, in: list) else {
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
            var force = false
            var positional: [String] = []
            for a in args.dropFirst() {
                if a == "--force" {
                    force = true
                } else if a.hasPrefix("--") {
                    fputs("Unknown option '\(a)'.\n", stderr)
                    return 2
                } else {
                    positional.append(a)
                }
            }
            guard positional.count == 2 else {
                fputs("Usage: swift run zerokit blueprints copy <Name|Slug> <DestDir> [--force]\n", stderr)
                return 2
            }
            let query = positional[0]
            let destDir = URL(fileURLWithPath: positional[1], isDirectory: true)
            guard let match = resolveBlueprint(query: query, in: list) else {
                fputs("Blueprint '\(query)' not found. Run `swift run zerokit blueprints list`.\n", stderr)
                return 1
            }
            return copyBlueprintFile(src: match.url, toDir: destDir, force: force)
        default:
            fputs("Unknown blueprints subcommand '\(sub)'. Use: list [--json] | info <Name> | show <Name> | copy <Name> <DestDir>\n", stderr)
            return 2
        }
    }
}
