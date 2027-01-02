import Darwin
import Foundation
import Metal
import ZeroKitCore

extension ZeroKitCLI {
    // MARK: - Copy-and-Own Blueprints Registry (`shadcn` Metadata + Copy/Add/Init)

    struct ComponentMeta: Codable {
        let name: String
        let category: String // "control" | "chrome"
        let slugs: [String]
        let summary: String
        let behavior: String
        let filename: String
        let lines: Int
    }

    static let controlCatalog: [String: (slugs: [String], summary: String, behavior: String)] = [
        "ButtonAtom": (["button"], "5-variant Metal button (.primary/.secondary/.destructive/.ghost/.glass) with Dynamic Type & HIG ink contrast.", "HitRegion(.button)"),
        "ToggleAtom": (["switch", "checkbox", "toggle"], "Liquid Glass capsule switch & tri-state (.off/.on/.mixed) checkbox.", "ToggleBehavior"),
        "SliderAtom": (["slider"], "Continuous/stepped Metal slider with unified knob/pointer geometry and VoiceOver range export.", "SliderBehavior"),
        "ChoiceGroupAtom": (["segmented", "tabs", "choice-group"], "Spring-gliding segmented control & glass tab bar with roving focusGroupID and typeahead.", "ChoiceGroupBehavior"),
        "TextInputAtom": (["textfield", "textarea", "text-input"], "Single-line input and wrapped multiline textarea with multi-rect selection, multi-clause IME, and error state.", "TextEditorState + TextEditorLayout"),
        "DisclosureAtom": (["disclosure"], "120 Hz spring-animated collapsible disclosure card with scoped clip/opacity and AX expanded state.", "DisclosureBehavior"),
        "DialogPopoverAtom": (["dialog", "popover", "tooltip", "toast"], "Modal dialog scrim, auto-flipping/shrinking Liquid Glass popover, tooltip, and toast banner.", "OverlayManager"),
        "ComboboxAtom": (["combobox", "select"], "Searchable Liquid Glass combobox & command palette with fuzzy search, scrollable results, and IME.", "ComboboxBehavior + TextEditorState"),
        "MaterialAtom": (["material", "materials", "vibrancy"], "Programmable optical SurfaceMaterial recipes (NSVisualEffectView, Control Center dual-rim nested tiles, Liquid Glass) with 120 Hz morphing.", "SurfaceMaterial + Mode 12")
    ]

    static let chromeCatalog: [String: (slugs: [String], legacyNames: [String], summary: String, primitives: [String])] = [
        "WindowToolbar": (["window-toolbar", "toolbar"], ["WindowToolbarBlueprint"], "Native macOS 26/27 3-zone Liquid Glass window toolbar with traffic-light clearance, grouped glass buttons, 120 Hz gliding tab bar, inactive-window flattening, drag-region check, and scroll-edge pocket.", ["MorphGroup", "AXContainer", "RenderContext"]),
        "LiquidGlassTabBar": (["tab-bar", "glass-tab-bar"], ["LiquidGlassTabBarBlueprint"], "1:1 macOS 27 Liquid Glass floating tab bar with 120 Hz gliding borderless selection pill, keyboard focus halo, and inactive-window flattening.", ["MorphGroup", "RenderContext"]),
        "FloatingSidebar": (["sidebar", "floating-sidebar"], ["FloatingSidebarShellBlueprint", "FloatingSidebarShell"], "Floating Liquid Glass translucent macOS sidebar shell with 120 Hz collapsible spring rail and gliding active row.", ["FlexLayout", "Spring1D", "MorphGroup"]),
        "CommandPalette": (["command-palette"], ["CommandPalettePopoverBlueprint", "CommandPalettePopover"], "Fuzzy-searchable Cmd+K modal command palette with keyboard navigation, anchored popover, and focus restoration.", ["OverlayManager", "ComboboxBehavior", "ShortcutRouter"]),
        "SplitView": (["split-view", "split-inspector"], ["SplitInspectorBlueprint", "SplitInspector"], "Draggable resizable 2-pane split layout with 120 Hz collapsible inspector spring and coalesced undo/redo.", ["SplitLayout", "UndoStack", "ShortcutRouter"]),
        "GlassEffectContainer": (["glass-container", "glass-morph"], [], "Apple macOS 26/27 Liquid Glass morph container uniting neighboring glass capsules or morphing a glass button into a search pill or popover via smooth-min SDF metaball blending.", ["RenderContext", "LiquidField"])
    ]

    /// Right-pads a string without ever truncating long slug lists.
    static func padRight(_ raw: String, minWidth: Int) -> String {
        if raw.count >= minWidth { return raw + "  " }
        return raw + String(repeating: " ", count: minWidth - raw.count)
    }

    /// Inspects `destDir` and (optionally) any project manifest locations for legacy `<LegacyName>.swift`
    /// files that would conflict with a renamed Chrome component's compatibility `typealias`.
    /// Returns regular-file conflicts and an error string if any conflicting path is a directory/symlink.
    static func inspectLegacyConflicts(
        forComponentName name: String,
        in destDir: URL,
        manifestURL: URL? = nil,
        manifest: ZeroKitManifest? = nil
    ) -> (regularFiles: [URL], unsupportedError: String?) {
        var legacyNames = chromeCatalog[name]?.legacyNames ?? []
        if name == "ComponentsGalleryBlueprint" || name == "ControlStateStore" {
            legacyNames.append("ZeroKitComponents")
        }
        guard !legacyNames.isEmpty else { return ([], nil) }
        var candidates: [URL] = []
        var seenPaths = Set<String>()

        func appendCandidate(_ url: URL) {
            let std = url.standardizedFileURL.path
            guard seenPaths.insert(std).inserted else { return }
            candidates.append(url)
        }

        for legacy in legacyNames where legacy.hasSuffix("Blueprint") || legacy == "ZeroKitComponents" {
            appendCandidate(destDir.appendingPathComponent("\(legacy).swift"))
        }

        // Also detect legacy files tracked elsewhere inside the same project manifest (e.g. `Blueprints/FloatingSidebarShellBlueprint.swift`
        // when adding `Components/FloatingSidebar.swift`) so duplicate declarations never break compilation.
        if let mURL = manifestURL, let mf = manifest {
            let projectRoot = mURL.deletingLastPathComponent().standardizedFileURL
            let legacySet = Set(legacyNames.map { $0.lowercased() })
            for entry in mf.blueprints where legacySet.contains(entry.name.lowercased()) {
                if let rel = entry.relativePath {
                    guard let resolved = ZeroKitManifest.validatedRelativeSubpath(rel, under: projectRoot) else {
                        return ([], "Refusing to migrate legacy manifest entry '\(entry.name)' with invalid or symlinked path '\(rel)'.")
                    }
                    appendCandidate(resolved)
                } else {
                    guard let bpRoot = ZeroKitManifest.validatedRelativeSubpath(mf.blueprintsDir, under: projectRoot),
                          let safeName = ZeroKitManifest.validatedSingleFilename(entry.filename) else {
                        return ([], "Refusing to migrate legacy manifest entry '\(entry.name)' with invalid blueprintsDir/filename.")
                    }
                    appendCandidate(bpRoot.appendingPathComponent(safeName))
                }
            }
        }

        var regularFiles: [URL] = []
        for candidate in candidates {
            var st = stat()
            guard lstat(candidate.path, &st) == 0 else { continue }
            let kind = st.st_mode & S_IFMT
            if kind == S_IFREG {
                regularFiles.append(candidate)
            } else {
                return ([], "Refusing to migrate non-regular legacy path '\(candidate.path)' (directory or symlink). Remove or resolve it manually before adding \(name).swift.")
            }
        }
        return (regularFiles, nil)
    }

    /// Safely removes verified regular legacy files *after* their replacement has been written cleanly.
    static func removeVerifiedLegacyFiles(_ files: [URL]) throws {
        for legacy in files {
            var st = stat()
            guard lstat(legacy.path, &st) == 0 else { continue }
            guard (st.st_mode & S_IFMT) == S_IFREG else {
                throw NSError(domain: "ZeroKitCLI", code: Int(EPERM), userInfo: [
                    NSLocalizedDescriptionKey: "Refusing to delete non-regular legacy path: \(legacy.path)"
                ])
            }
            if Darwin.unlink(legacy.path) != 0 && errno != ENOENT {
                throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [
                    NSLocalizedDescriptionKey: "Failed to remove legacy file \(legacy.path): \(String(cString: strerror(errno)))"
                ])
            }
        }
    }

    static func discoverComponents() -> [(name: String, url: URL, meta: ComponentMeta)] {
        let base = repoRootURL().appendingPathComponent("Sources/ZeroKitUI/Components")
        var out: [(name: String, url: URL, meta: ComponentMeta)] = []

        let controlsDir = base.appendingPathComponent("Controls")
        if let entries = try? FileManager.default.contentsOfDirectory(at: controlsDir, includingPropertiesForKeys: nil) {
            let controls = entries
                .filter { $0.lastPathComponent.hasSuffix("Atom.swift") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
                .map { url -> (name: String, url: URL, meta: ComponentMeta) in
                    let name = url.deletingPathExtension().lastPathComponent
                    let info = controlCatalog[name]
                    let defaultSlug = name.replacingOccurrences(of: "Atom", with: "").lowercased()
                    let lineCount = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0
                    let meta = ComponentMeta(
                        name: name,
                        category: "control",
                        slugs: info?.slugs ?? [defaultSlug],
                        summary: info?.summary ?? "Pure-ZeroKitCore copy-and-own UI control.",
                        behavior: info?.behavior ?? "ZeroKitCore",
                        filename: url.lastPathComponent,
                        lines: lineCount
                    )
                    return (name: name, url: url, meta: meta)
                }
            out.append(contentsOf: controls)
        }

        let chromeDir = base.appendingPathComponent("Chrome")
        if let entries = try? FileManager.default.contentsOfDirectory(at: chromeDir, includingPropertiesForKeys: nil) {
            let chrome = entries
                .filter { $0.pathExtension == "swift" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
                .map { url -> (name: String, url: URL, meta: ComponentMeta) in
                    let name = url.deletingPathExtension().lastPathComponent
                    let info = chromeCatalog[name]
                    let defaultSlug = name.lowercased()
                    let lineCount = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0
                    let meta = ComponentMeta(
                        name: name,
                        category: "chrome",
                        slugs: info?.slugs ?? [defaultSlug],
                        summary: info?.summary ?? "Pure-ZeroKitCore copy-and-own window chrome component.",
                        behavior: info?.primitives.joined(separator: " + ") ?? "ZeroKitCore",
                        filename: url.lastPathComponent,
                        lines: lineCount
                    )
                    return (name: name, url: url, meta: meta)
                }
            out.append(contentsOf: chrome)
        }

        return out
    }

    static func resolveComponent(query rawQuery: String, in list: [(name: String, url: URL, meta: ComponentMeta)]) -> (name: String, url: URL, meta: ComponentMeta)? {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return list.first { item in
            if item.name.lowercased() == q || item.meta.slugs.contains(where: { $0.lowercased() == q }) {
                return true
            }
            if let chrome = chromeCatalog[item.name],
               chrome.legacyNames.contains(where: { $0.lowercased() == q }) {
                return true
            }
            return false
        }
    }

    static func runComponents(_ args: [String]) -> Int32 {
        let list = discoverComponents()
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
            let controls = list.filter { $0.meta.category == "control" }
            let chrome = list.filter { $0.meta.category == "chrome" }
            print("Copy-and-own ZeroKit Components (\(list.count) pure-ZeroKitCore files):")
            print("\n  Controls (\(controls.count)):")
            for c in controls {
                let slugsStr = padRight(c.meta.slugs.joined(separator: ", "), minWidth: 32)
                print("    - \(slugsStr)\(c.name) (\(c.meta.lines) lines)  [\(c.meta.behavior)]")
            }
            print("\n  Window & Navigation Chrome (\(chrome.count)):")
            for c in chrome {
                let slugsStr = padRight(c.meta.slugs.joined(separator: ", "), minWidth: 32)
                print("    - \(slugsStr)\(c.name) (\(c.meta.lines) lines)  [\(c.meta.behavior)]")
            }
            print("\nAdd:  swift run zerokit add button window-toolbar sidebar <DestDir> [--dry-run] [--json]")
            return 0
        default:
            fputs("Unknown components subcommand '\(sub)'. Use: list [--json]\n", stderr)
            return 2
        }
    }

    static func runAtoms(_ args: [String]) -> Int32 {
        runComponents(args)
    }

    struct BlueprintMeta: Codable {
        let name: String
        let slug: String
        let summary: String
        let primitives: [String]
        let platforms: [String]
        let lines: Int
        let filename: String
    }

    static let blockCatalog: [String: (slug: String, summary: String, primitives: [String])] = [
        "InfiniteCanvasNodeGraphBlueprint": ("node-graph", "Infinite-canvas shader/workflow node graph with Bezier wires, marquee selection, and undo.", ["CanvasCamera", "SelectionModel", "UndoStack", "Mode 11 Bezier"]),
        "InfiniteCanvasWhiteboardBlueprint": ("whiteboard", "tldraw-style infinite canvas with shapes, sticky notes, bound Bezier arrows, freehand ink, smart snap guides, minimap & JSON.", ["CanvasCamera", "SnapEngine", "SelectionModel", "UndoStack", "ShortcutRouter"]),
        "LargeTextEditorBlueprint": ("editor", "Virtualized 100k-line editable code/prose editor on an O(log L) UTF-16 piece-table with gutter, find & undo.", ["TextBuffer", "ScrollAxisState", "ShortcutRouter"]),
        "MarqueeSelectableGridBlueprint": ("marquee-grid", "Responsive auto-grid with 2D keyboard navigation, Cmd/Shift multi-select, and marquee lasso.", ["SelectionModel", "FlexLayout", "ScrollAxisState"]),
        "MasonryHeroLightboxBlueprint": ("masonry", "Variable-aspect masonry photo gallery with 120 Hz shared-element hero lightbox zoom.", ["MasonryLayout", "MorphGroup", "TexturePool"]),
        "NativeInspectorFormBlueprint": ("inspector", "Native macOS inspector panel with grouped sections, sliders, toggles, and segmented controls.", ["FlexLayout", "RenderContext", "ColorPalette"]),
        "StreamingList100kBlueprint": ("streaming-list", "100k-row variable-height virtualized streaming feed with zero-drift anchor lock.", ["VirtualListLayout", "ScrollAxisState", "RenderContext"]),
        "DataTableVirtualBlueprint": ("data-table", "Virtualized 100k-row multi-column sortable, resizable-column data table with sticky header & keyboard nav.", ["ScrollAxisState", "SelectionModel", "ResizeBehavior", "ShortcutRouter", "Theme"]),
        "SettingsWindowBlueprint": ("settings", "Native macOS Settings window with glass sidebar categories, grouped controls, and live Theme switcher.", ["Theme", "ScrollAxisState", "RenderContext"]),
        "KanbanBoardBlueprint": ("kanban", "Drag-and-drop multi-column Kanban board with live drop-slot preview, independent column scroll & undo/redo.", ["UndoStack", "ScrollAxisState", "ShortcutRouter", "Theme"]),
        "FormControlsBlueprint": ("form-controls", "Native macOS/iOS form controls & spring-animated DisclosureCard (toggles, slider, segmented picker, popup trigger, auto focus rings).", ["Spring1D", "OKLab", "Theme", "RenderContext"]),
        "ComponentsGalleryBlueprint": ("components", "Interactive shadcn/ui-for-Metal gallery exercising all 8 Components controls + Typography (SF Pro/Mono/New York/Rounded, tnum, AttributedText links, multi-tone SF Symbols).", ["Components", "ControlStateStore", "FontRegistry", "AttributedText"]),
        "MaterialStudioBlueprint": ("material-studio", "Interactive programmable optical material studio with Control Center nested dual-rim modules, live blur/saturation/refraction/grain sliders, blend modes, and 120 Hz spring morphing.", ["SurfaceMaterial", "MaterialBlendMode", "SliderBehavior", "Mode 12"]),
        "StampStudioBlueprint": ("stamp-studio", "Wet-ink & gyro-reactive metallic foil stamp book showcasing custom Metal ShaderEffect passes, 6 Apple-inspired commemorative stamps, capillary paper bleed, drying gloss, and Champagne/Rose/Silver/Holo foil shimmer.", ["ShaderEffect", "CompositorRenderHooks", "SliderBehavior", "CoreMotion Gyro"]),
        "TradingChartBlueprint": ("trading-chart", "100,000-candle real-time Metal trading chart with 2-level exact min/max mip decimation, GPU-instanced candles & volume, Mode 11 analytical EMA/Area overlays, pinch-zoom/pan, magnetic crosshair, and Liquid Glass OHLCV tooltip.", ["SeriesDecimator", "Spring1D", "Mode 11", "FontRegistry"]),
        "DiffViewerBlueprint": ("diff-viewer", "Split/Unified code diff viewer with Mode 5 GPU analytical cubic Bezier ribbons, multi-language zero-regex syntax highlighting, draggable Liquid Glass zipper handle, and per-hunk Accept/Reject undo stack.", ["DiffSyntaxHighlighter", "Mode 5 Bezier Ribbon", "Spring1D", "UndoStack"]),
        "BehaviorsSkinProofBlueprint": ("behaviors-proof", "One set of headless behaviors driving four live-reactive Metal skins in sync (native Liquid Glass, Swiss editorial, studio rack hardware, phosphor CRT oscilloscope), with per-skin thumb geometry, Escape rollback, roving focus, and typeahead.", ["ToggleBehavior", "SliderBehavior", "ChoiceGroupBehavior", "SelectionModel", "TypeaheadState"]),
        "TerminalBlueprint": ("terminal", "Pure-Metal VT100 / xterm-256color / 24-bit TrueColor terminal emulator with bounded ring scrollback, coalesced GPU cell runs, OSC 133 command blocks, and interactive command prompt.", ["ZeroKitTerminalEmulator", "ScrollAxisState", "RenderContext"])
    ]

    static func discoverBlocks() -> [(name: String, url: URL, meta: BlueprintMeta)] {
        let dir = repoRootURL().appendingPathComponent("Sources/ZeroKitBlocks")
        guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return entries
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let name = url.deletingPathExtension().lastPathComponent
                let info = blockCatalog[name]
                let defaultSlug = name
                    .replacingOccurrences(of: "Blueprint", with: "")
                    .lowercased()
                let lineCount = (try? String(contentsOf: url, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0
                let meta = BlueprintMeta(
                    name: name,
                    slug: info?.slug ?? defaultSlug,
                    summary: info?.summary ?? "Pure-ZeroKitCore copy-and-own UI block.",
                    primitives: info?.primitives ?? ["ZeroKitCore"],
                    platforms: ["macOS 14+", "iOS 17+"],
                    lines: lineCount,
                    filename: url.lastPathComponent
                )
                return (name: name, url: url, meta: meta)
            }
    }

    /// Backwards-compatible alias returning all Blocks (used by scaffolder & legacy callers).
    static func discoverBlueprints() -> [(name: String, url: URL, meta: BlueprintMeta)] {
        discoverBlocks()
    }

    static func resolveBlueprint(query rawQuery: String, in list: [(name: String, url: URL, meta: BlueprintMeta)]) -> (name: String, url: URL, meta: BlueprintMeta)? {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q == "canvas" {
            if let wb = list.first(where: { $0.name == "InfiniteCanvasWhiteboardBlueprint" }) { return wb }
        }
        if let match = list.first(where: {
            $0.name.lowercased() == q
                || $0.meta.slug.lowercased() == q
                || $0.name.replacingOccurrences(of: "Blueprint", with: "").lowercased() == q
        }) {
            return match
        }
        // Fallback: allow chrome components (e.g. `window-toolbar`, `tab-bar`, `sidebar`) to resolve through `init --block` / `blocks show`.
        let chromeComponents = discoverComponents().filter { $0.meta.category == "chrome" }
        if let comp = resolveComponent(query: q, in: chromeComponents) {
            let meta = BlueprintMeta(
                name: comp.name,
                slug: comp.meta.slugs.first ?? q,
                summary: comp.meta.summary,
                primitives: chromeCatalog[comp.name]?.primitives ?? ["ZeroKitCore"],
                platforms: ["macOS 14+", "iOS 17+"],
                lines: comp.meta.lines,
                filename: comp.meta.filename
            )
            return (name: comp.name, url: comp.url, meta: meta)
        }
        return nil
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

    /// Opens (and optionally creates) `dirURL` component-by-component using `openat` + `O_DIRECTORY | O_NOFOLLOW`
    /// so no symlinked directory component or race-time directory replacement can escape the destination tree.
    /// Allows macOS's standard root aliases `/tmp`, `/var`, `/etc` by opening `/private/...` directly.
    static func openVerifiedDirFD(for dirURL: URL, createMissing: Bool) throws -> Int32 {
        var stdPath = dirURL.standardizedFileURL.path
        for alias in ["/tmp", "/var", "/etc"] {
            if stdPath == alias || stdPath.hasPrefix(alias + "/") {
                stdPath = "/private" + stdPath
                break
            }
        }
        let comps = URL(fileURLWithPath: stdPath).pathComponents.dropFirst()
        var curFD = open("/", O_RDONLY | O_DIRECTORY)
        guard curFD >= 0 else {
            let errStr = String(cString: strerror(errno))
            throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to open root directory: \(errStr)"])
        }
        var curPath = ""
        for comp in comps {
            curPath += "/\(comp)"
            var nextFD = openat(curFD, comp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            if nextFD < 0 && errno == ENOENT && createMissing {
                if mkdirat(curFD, comp, mode_t(0o755)) != 0 && errno != EEXIST {
                    let err = errno
                    close(curFD)
                    throw NSError(domain: "ZeroKitCLI", code: Int(err), userInfo: [NSLocalizedDescriptionKey: "Failed to create directory \(curPath): \(String(cString: strerror(err)))"])
                }
                nextFD = openat(curFD, comp, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            }
            if nextFD < 0 {
                let err = errno
                close(curFD)
                if err == ELOOP || err == ENOTDIR {
                    throw NSError(domain: "ZeroKitCLI", code: Int(err), userInfo: [NSLocalizedDescriptionKey: "Refusing to write through symlinked or non-directory component: \(curPath)"])
                }
                throw NSError(domain: "ZeroKitCLI", code: Int(err), userInfo: [NSLocalizedDescriptionKey: "Failed to open directory \(curPath): \(String(cString: strerror(err)))"])
            }
            close(curFD)
            curFD = nextFD
        }
        return curFD
    }

    /// Writes `data` to `dst` using descriptor-relative `openat` / `fstatat` / `renameat` (`O_NOFOLLOW`),
    /// eliminating pathname TOCTOU races, rejecting symlinks & multiply-linked hardlinks (`st_nlink > 1`),
    /// using `O_EXCL` when `!force`, and atomic sibling temp-file + `renameat` when `force`.
    static func writeFileNoFollow(_ data: Data, to dst: URL, force: Bool) throws {
        let parentDir = dst.deletingLastPathComponent()
        let filename = dst.lastPathComponent
        let dirFD = try openVerifiedDirFD(for: parentDir, createMissing: true)
        defer { close(dirFD) }

        var existingStat = stat()
        if fstatat(dirFD, filename, &existingStat, AT_SYMLINK_NOFOLLOW) == 0 {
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
            let fd = openat(dirFD, filename, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o644))
            guard fd >= 0 else {
                let errStr = String(cString: strerror(errno))
                throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to open \(dst.path): \(errStr)"])
            }
            defer { close(fd) }
            try writeBytesToFD(fd, dst.path)
            return
        }

        // Force overwrite: stage into a unique sibling temp file inside dirFD and atomically renameat
        let tmpName = ".\(filename).zk_tmp_\(ProcessInfo.processInfo.processIdentifier)_\(UUID().uuidString.prefix(8))"
        let fd = openat(dirFD, tmpName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o644))
        guard fd >= 0 else {
            let errStr = String(cString: strerror(errno))
            throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to stage temp file \(tmpName): \(errStr)"])
        }
        do {
            try writeBytesToFD(fd, tmpName)
            close(fd)
            if renameat(dirFD, tmpName, dirFD, filename) != 0 {
                let errStr = String(cString: strerror(errno))
                unlinkat(dirFD, tmpName, 0)
                throw NSError(domain: "ZeroKitCLI", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed atomic replace \(dst.path): \(errStr)"])
            }
        } catch {
            close(fd)
            unlinkat(dirFD, tmpName, 0)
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

    /// Companion `ZeroKitUI` source files required by blueprints that compose shared controls
    /// so `zerokit add` and `zerokit init --blueprint` always produce standalone-compiling targets.
    static func companionSources(forBlueprintName name: String) -> [URL] {
        switch name {
        case "ComponentsGalleryBlueprint":
            let root = repoRootURL()
            return [
                "Sources/ZeroKitUI/Components/Controls/ControlStateStore.swift",
                "Sources/ZeroKitUI/Components/Controls/ButtonAtom.swift",
                "Sources/ZeroKitUI/Components/Controls/ToggleAtom.swift",
                "Sources/ZeroKitUI/Components/Controls/SliderAtom.swift",
                "Sources/ZeroKitUI/Components/Controls/DisclosureAtom.swift",
                "Sources/ZeroKitUI/Components/Controls/TextInputAtom.swift",
                "Sources/ZeroKitUI/Components/Controls/MacOSControls.swift"
            ].map { root.appendingPathComponent($0) }
        case "SliderAtom", "ToggleAtom", "SplitView":
            let root = repoRootURL()
            return [
                "Sources/ZeroKitUI/Components/Controls/ControlStateStore.swift",
                "Sources/ZeroKitUI/Components/Controls/MacOSControls.swift"
            ].map { root.appendingPathComponent($0) }
        case "FormControlsBlueprint", "NativeInspectorFormBlueprint", "BehaviorsSkinProofBlueprint":
            let root = repoRootURL()
            return [
                "Sources/ZeroKitUI/Components/Controls/ControlStateStore.swift",
                "Sources/ZeroKitUI/Components/Controls/MacOSControls.swift"
            ].map { root.appendingPathComponent($0) }
        case "SettingsWindowBlueprint":
            let root = repoRootURL()
            return [
                "Sources/ZeroKitUI/Components/Controls/ControlStateStore.swift",
                "Sources/ZeroKitUI/Components/Controls/MacOSControls.swift",
                "Sources/ZeroKitUI/Components/Chrome/FloatingSidebar.swift"
            ].map { root.appendingPathComponent($0) }
        case "CommandPalette":
            return [repoRootURL().appendingPathComponent("Sources/ZeroKitUI/Components/Controls/ComboboxAtom.swift")]
        case "DataTableVirtualBlueprint", "DiffViewerBlueprint", "TerminalBlueprint", "TradingChartBlueprint":
            let root = repoRootURL()
            return [
                "Sources/ZeroKitUI/Components/Controls/ButtonAtom.swift"
            ].map { root.appendingPathComponent($0) }
        case "MaterialStudioBlueprint", "StampStudioBlueprint":
            let root = repoRootURL()
            return [
                "Sources/ZeroKitUI/Components/Controls/ControlStateStore.swift",
                "Sources/ZeroKitUI/Components/Controls/SliderAtom.swift",
                "Sources/ZeroKitUI/Components/Controls/MacOSControls.swift"
            ].map { root.appendingPathComponent($0) }
        default:
            return []
        }
    }

    /// Loads a copy-and-own component or block source file for copying into an external app target.
    /// Components stored inside `Sources/ZeroKitUI/` cannot `import ZeroKitUI` in-tree, so when copied
    /// into an external app module we inject `import ZeroKitUI` right after `import ZeroKitCore`.
    static func loadCopiedBlueprintPayload(from url: URL) throws -> Data {
        let raw = try Data(contentsOf: url)
        guard url.pathExtension == "swift",
              let text = String(data: raw, encoding: .utf8),
              text.contains("import ZeroKitCore"),
              !text.contains("import ZeroKitUI"),
              let range = text.range(of: "import ZeroKitCore\n") else {
            return raw
        }
        var rewritten = text
        rewritten.insert(contentsOf: "import ZeroKitUI\n", at: range.upperBound)
        return Data(rewritten.utf8)
    }

    static func copyBlueprintFile(src: URL, toDir destDir: URL, force: Bool) -> Int32 {
        if let err = preflightBlueprintCopy(src: src, toDir: destDir, force: force) {
            fputs("\(err)\n", stderr)
            return 1
        }
        let blueprintName = src.deletingPathExtension().lastPathComponent
        let owningManifestURL = ZeroKitManifest.findManifestURL(startingAt: destDir)
        let owningManifest = owningManifestURL.flatMap { ZeroKitManifest.load(from: $0) }
        let legacyCheck = inspectLegacyConflicts(forComponentName: blueprintName, in: destDir, manifestURL: owningManifestURL, manifest: owningManifest)
        if let unsupportedErr = legacyCheck.unsupportedError {
            fputs("\(unsupportedErr)\n", stderr)
            return 1
        }
        if !legacyCheck.regularFiles.isEmpty && !force {
            let names = legacyCheck.regularFiles.map(\.path).joined(separator: ", ")
            fputs("Legacy file conflict: \(names) would duplicate typealias in \(src.lastPathComponent). Remove the legacy file or pass --force to migrate cleanly.\n", stderr)
            return 1
        }
        let companions = companionSources(forBlueprintName: blueprintName)
        for comp in companions {
            let compDst = destDir.appendingPathComponent(comp.lastPathComponent)
            if FileManager.default.fileExists(atPath: compDst.path) && !force {
                continue
            }
            if let err = preflightBlueprintCopy(src: comp, toDir: destDir, force: force) {
                fputs("\(err)\n", stderr)
                return 1
            }
        }
        do {
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            let dst = destDir.appendingPathComponent(src.lastPathComponent)
            let payload = try loadCopiedBlueprintPayload(from: src)
            // Write replacement FIRST so a failed write never deletes the user's original legacy file.
            try writeFileNoFollow(payload, to: dst, force: force)
            if !legacyCheck.regularFiles.isEmpty {
                try removeVerifiedLegacyFiles(legacyCheck.regularFiles)
                for legacy in legacyCheck.regularFiles {
                    print("Migrated legacy \(legacy.lastPathComponent) -> \(src.lastPathComponent)")
                }
            }
            print("Added \(src.lastPathComponent) -> \(dst.path)")
            for comp in companions {
                let compDst = destDir.appendingPathComponent(comp.lastPathComponent)
                if FileManager.default.fileExists(atPath: compDst.path) && !force {
                    continue
                }
                let compPayload = try loadCopiedBlueprintPayload(from: comp)
                try writeFileNoFollow(compPayload, to: compDst, force: force)
                print("Added companion \(comp.lastPathComponent) -> \(compDst.path)")
            }
            return 0
        } catch {
            fputs("Copy failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    static func runAdd(_ args: [String]) -> Int32 {
        var force = false
        var dryRun = false
        var asJSON = false
        var positional: [String] = []
        for a in args {
            if a == "--force" {
                force = true
            } else if a == "--dry-run" {
                dryRun = true
            } else if a == "--json" {
                asJSON = true
            } else if a.hasPrefix("--") {
                fputs("Unknown option '\(a)'.\n", stderr)
                return 2
            } else {
                positional.append(a)
            }
        }
        guard !positional.isEmpty else {
            fputs("Usage: swift run zerokit add <Atom|Blueprint> [...] [<DestDir>] [--force] [--dry-run] [--json]\n", stderr)
            fputs("Example: swift run zerokit add button slider dialog combobox ./Sources/MyApp/Components\n", stderr)
            return 2
        }
        let bpList = discoverBlocks()
        let compList = discoverComponents()
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let manifestInCWD = ZeroKitManifest.findManifestURL(startingAt: cwdURL)

        func matchesAnyRegistryItem(_ q: String) -> Bool {
            resolveComponent(query: q, in: compList) != nil || resolveBlueprint(query: q, in: bpList) != nil
        }

        let queries: [String]
        let destDir: URL
        if positional.count == 1 {
            guard let mURL = manifestInCWD, let manifest = ZeroKitManifest.load(from: mURL) else {
                fputs("Usage: swift run zerokit add <Atom|Blueprint> [...] <DestDir> [--force] [--dry-run] [--json]\n", stderr)
                fputs("(Or run inside a directory containing a valid zerokit.json to omit <DestDir>.)\n", stderr)
                return 2
            }
            guard let safeDir = ZeroKitManifest.validatedRelativeSubpath(manifest.blueprintsDir, under: mURL.deletingLastPathComponent()) else {
                fputs("Refusing unsafe blueprintsDir '\(manifest.blueprintsDir)' in \(mURL.path).\n", stderr)
                return 1
            }
            queries = positional
            destDir = safeDir
        } else if let mURL = manifestInCWD,
                  let manifest = ZeroKitManifest.load(from: mURL),
                  matchesAnyRegistryItem(positional.last!),
                  !positional.last!.contains("/") {
            guard let safeDir = ZeroKitManifest.validatedRelativeSubpath(manifest.blueprintsDir, under: mURL.deletingLastPathComponent()) else {
                fputs("Refusing unsafe blueprintsDir '\(manifest.blueprintsDir)' in \(mURL.path).\n", stderr)
                return 1
            }
            queries = positional
            destDir = safeDir
        } else {
            queries = Array(positional.dropLast())
            let destPath = positional.last!
            guard !containsControlCharacters(destPath) else {
                fputs("Destination path contains invalid control characters.\n", stderr)
                return 2
            }
            if manifestInCWD != nil && !destPath.contains("/") && !FileManager.default.fileExists(atPath: destPath) {
                fputs("Unknown component or blueprint slug '\(destPath)' (pass a path containing '/' such as './\(destPath)' to target a new directory).\n", stderr)
                return 2
            }
            destDir = URL(fileURLWithPath: destPath, isDirectory: true)
        }

        struct PlannedFile {
            let name: String
            let slug: String
            let kind: String // "atom" | "component" | "block" | "companion"
            let summary: String
            let primitives: [String]
            let srcURL: URL
            let payload: Data
            let legacyFilesToRemove: [URL]
            let legacyNames: [String]
        }

        let owningManifestURL = ZeroKitManifest.findManifestURL(startingAt: destDir)
        let owningManifest = owningManifestURL.flatMap { ZeroKitManifest.load(from: $0) }

        var planned: [PlannedFile] = []
        var seenFilenames = Set<String>()
        for q in queries {
            if let comp = resolveComponent(query: q, in: compList) {
                guard seenFilenames.insert(comp.meta.filename).inserted else { continue }
                if let err = preflightBlueprintCopy(src: comp.url, toDir: destDir, force: force) {
                    fputs("\(err)\n", stderr)
                    return 1
                }
                let legacyCheck = inspectLegacyConflicts(forComponentName: comp.name, in: destDir, manifestURL: owningManifestURL, manifest: owningManifest)
                if let unsupportedErr = legacyCheck.unsupportedError {
                    fputs("\(unsupportedErr)\n", stderr)
                    return 1
                }
                if !legacyCheck.regularFiles.isEmpty && !force {
                    let names = legacyCheck.regularFiles.map(\.path).joined(separator: ", ")
                    fputs("Legacy file conflict: \(names) would duplicate typealias in \(comp.meta.filename). Remove the legacy file or pass --force to migrate cleanly.\n", stderr)
                    return 1
                }
                guard let data = try? loadCopiedBlueprintPayload(from: comp.url) else {
                    fputs("Failed to read source component \(comp.meta.filename)\n", stderr)
                    return 1
                }
                planned.append(PlannedFile(
                    name: comp.name,
                    slug: comp.meta.slugs.first ?? q.lowercased(),
                    kind: comp.meta.category == "chrome" ? "component" : "atom",
                    summary: comp.meta.summary,
                    primitives: [comp.meta.behavior],
                    srcURL: comp.url,
                    payload: data,
                    legacyFilesToRemove: legacyCheck.regularFiles,
                    legacyNames: chromeCatalog[comp.name]?.legacyNames ?? []
                ))
                for companion in companionSources(forBlueprintName: comp.name) {
                    guard seenFilenames.insert(companion.lastPathComponent).inserted else { continue }
                    let compDst = destDir.appendingPathComponent(companion.lastPathComponent)
                    if FileManager.default.fileExists(atPath: compDst.path) && !force { continue }
                    if let err = preflightBlueprintCopy(src: companion, toDir: destDir, force: force) {
                        fputs("\(err)\n", stderr)
                        return 1
                    }
                    guard let compData = try? loadCopiedBlueprintPayload(from: companion) else {
                        fputs("Failed to read companion source \(companion.lastPathComponent)\n", stderr)
                        return 1
                    }
                    let compName = companion.deletingPathExtension().lastPathComponent
                    planned.append(PlannedFile(
                        name: compName,
                        slug: compName.lowercased(),
                        kind: "companion",
                        summary: "Companion control dependency for \(comp.name)",
                        primitives: ["ZeroKitCore"],
                        srcURL: companion,
                        payload: compData,
                        legacyFilesToRemove: [],
                        legacyNames: []
                    ))
                }
            } else if let bp = resolveBlueprint(query: q, in: bpList) {
                guard seenFilenames.insert(bp.meta.filename).inserted else { continue }
                if let err = preflightBlueprintCopy(src: bp.url, toDir: destDir, force: force) {
                    fputs("\(err)\n", stderr)
                    return 1
                }
                let legacyCheck = inspectLegacyConflicts(forComponentName: bp.name, in: destDir, manifestURL: owningManifestURL, manifest: owningManifest)
                if let unsupportedErr = legacyCheck.unsupportedError {
                    fputs("\(unsupportedErr)\n", stderr)
                    return 1
                }
                if !legacyCheck.regularFiles.isEmpty && !force {
                    let names = legacyCheck.regularFiles.map(\.path).joined(separator: ", ")
                    fputs("Legacy file conflict: \(names) would duplicate symbols in \(bp.meta.filename). Remove the legacy file or pass --force to migrate cleanly.\n", stderr)
                    return 1
                }
                guard let data = try? loadCopiedBlueprintPayload(from: bp.url) else {
                    fputs("Failed to read source block \(bp.meta.filename)\n", stderr)
                    return 1
                }
                planned.append(PlannedFile(
                    name: bp.name,
                    slug: bp.meta.slug,
                    kind: "block",
                    summary: bp.meta.summary,
                    primitives: bp.meta.primitives,
                    srcURL: bp.url,
                    payload: data,
                    legacyFilesToRemove: legacyCheck.regularFiles,
                    legacyNames: []
                ))
                for comp in companionSources(forBlueprintName: bp.name) {
                    guard seenFilenames.insert(comp.lastPathComponent).inserted else { continue }
                    let compDst = destDir.appendingPathComponent(comp.lastPathComponent)
                    if FileManager.default.fileExists(atPath: compDst.path) && !force { continue }
                    if let err = preflightBlueprintCopy(src: comp, toDir: destDir, force: force) {
                        fputs("\(err)\n", stderr)
                        return 1
                    }
                    guard let compData = try? loadCopiedBlueprintPayload(from: comp) else {
                        fputs("Failed to read companion source \(comp.lastPathComponent)\n", stderr)
                        return 1
                    }
                    let compName = comp.deletingPathExtension().lastPathComponent
                    planned.append(PlannedFile(
                        name: compName,
                        slug: compName.lowercased(),
                        kind: "companion",
                        summary: "Companion control dependency for \(bp.name)",
                        primitives: ["ZeroKitCore"],
                        srcURL: comp,
                        payload: compData,
                        legacyFilesToRemove: [],
                        legacyNames: []
                    ))
                }
            } else {
                fputs("Component or block '\(q)' not found. Run `swift run zerokit components list` or `swift run zerokit blocks list`.\n", stderr)
                return 1
            }
        }

        if dryRun {
            if asJSON {
                let items: [[String: Any]] = planned.map { item in
                    [
                        "name": item.name,
                        "slug": item.slug,
                        "kind": item.kind,
                        "filename": item.srcURL.lastPathComponent,
                        "destination": destDir.appendingPathComponent(item.srcURL.lastPathComponent).path,
                        "sha256": ZeroKitManifest.sha256Hex(item.payload),
                        "primitives": item.primitives
                    ]
                }
                let out: [String: Any] = ["dryRun": true, "destinationDir": destDir.path, "files": items]
                if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]),
                   let s = String(data: d, encoding: .utf8) {
                    print(s)
                }
            } else {
                print("Dry run — would write \(planned.count) file(s) into \(destDir.path):")
                for item in planned {
                    print("  [\(item.kind)] \(item.srcURL.lastPathComponent) -> \(destDir.appendingPathComponent(item.srcURL.lastPathComponent).path)")
                }
            }
            return 0
        }

        do {
            try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
            for item in planned {
                let dst = destDir.appendingPathComponent(item.srcURL.lastPathComponent)
                // Write replacement FIRST so a failed write never removes the user's legacy file.
                try writeFileNoFollow(item.payload, to: dst, force: force)
                if !item.legacyFilesToRemove.isEmpty {
                    try removeVerifiedLegacyFiles(item.legacyFilesToRemove)
                    if !asJSON {
                        for legacy in item.legacyFilesToRemove {
                            print("Migrated legacy \(legacy.lastPathComponent) -> \(item.srcURL.lastPathComponent)")
                        }
                    }
                }
                if !asJSON {
                    print("Added \(item.srcURL.lastPathComponent) -> \(dst.path)")
                    if item.kind != "companion" {
                        print("  Summary:    \(item.summary)")
                        print("  Primitives: \(item.primitives.joined(separator: ", "))")
                    }
                }
            }
            if let mURL = owningManifestURL, var manifest = owningManifest {
                let projectRoot = mURL.deletingLastPathComponent().standardizedFileURL
                let rootPrefix = projectRoot.path.hasSuffix("/") ? projectRoot.path : (projectRoot.path + "/")
                let destStd = destDir.standardizedFileURL
                for item in planned {
                    let filename = item.srcURL.lastPathComponent
                    let dstPath = destStd.appendingPathComponent(filename).path
                    let relPath: String? = dstPath.hasPrefix(rootPrefix) ? String(dstPath.dropFirst(rootPrefix.count)) : nil
                    manifest.upsertBlueprint(
                        name: item.name,
                        slug: item.slug,
                        filename: filename,
                        relativePath: relPath,
                        payload: item.payload,
                        replacingLegacyNames: item.legacyNames
                    )
                }
                let encoded = try manifest.encodedJSON()
                try writeFileNoFollow(encoded, to: mURL, force: true)
                if !asJSON {
                    print("Updated \(mURL.path)")
                }
            }
        } catch {
            fputs("Copy failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
        if asJSON {
            let items: [[String: Any]] = planned.map { item in
                [
                    "name": item.name,
                    "slug": item.slug,
                    "kind": item.kind,
                    "filename": item.srcURL.lastPathComponent,
                    "destination": destDir.appendingPathComponent(item.srcURL.lastPathComponent).path,
                    "sha256": ZeroKitManifest.sha256Hex(item.payload),
                    "primitives": item.primitives
                ]
            }
            let out: [String: Any] = ["dryRun": false, "destinationDir": destDir.path, "files": items]
            if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]),
               let s = String(data: d, encoding: .utf8) {
                print(s)
            }
        } else {
            print("You now own 100% of \(planned.count == 1 ? planned[0].srcURL.lastPathComponent : "\(planned.count) files") — reshape layout, shaders, and tokens freely.")
        }
        return 0
    }

    static func runDiff(_ args: [String]) -> Int32 {
        let list = discoverBlueprints()
        // Manifest-driven diff when called with 0 args (all tracked blueprints) or 1 arg (<slug>) inside a project with zerokit.json
        if args.isEmpty || (args.count == 1 && !args[0].hasPrefix("--")) {
            let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            guard let mURL = ZeroKitManifest.findManifestURL(startingAt: cwdURL),
                  let manifest = ZeroKitManifest.load(from: mURL) else {
                fputs("Usage: swift run zerokit diff <Name|Slug> <LocalFile.swift>\n", stderr)
                fputs("       swift run zerokit diff [<Name|Slug>]   (inside a directory with zerokit.json)\n", stderr)
                return 2
            }
            let projectRoot = mURL.deletingLastPathComponent().standardizedFileURL
            guard let bpRoot = ZeroKitManifest.validatedRelativeSubpath(manifest.blueprintsDir, under: projectRoot) else {
                fputs("Refusing unsafe blueprintsDir '\(manifest.blueprintsDir)' in \(mURL.path).\n", stderr)
                return 2
            }
            let targets: [ZeroKitManifest.BlueprintEntry]
            if let singleQuery = args.first {
                let q = singleQuery.lowercased()
                let compList = discoverComponents()
                var matchNames = Set<String>([q])
                var matchSlugs = Set<String>([q])
                if let comp = resolveComponent(query: singleQuery, in: compList) {
                    matchNames.insert(comp.name.lowercased())
                    for s in comp.meta.slugs { matchSlugs.insert(s.lowercased()) }
                    for leg in chromeCatalog[comp.name]?.legacyNames ?? [] { matchNames.insert(leg.lowercased()) }
                } else if let bp = resolveBlueprint(query: singleQuery, in: list) {
                    matchNames.insert(bp.name.lowercased())
                    matchSlugs.insert(bp.meta.slug.lowercased())
                }
                targets = manifest.blueprints.filter {
                    matchNames.contains($0.name.lowercased()) || matchSlugs.contains($0.slug.lowercased())
                }
                if targets.isEmpty {
                    fputs("Component or block '\(singleQuery)' is not tracked in \(mURL.path).\n", stderr)
                    return 2
                }
            } else {
                targets = manifest.blueprints
            }
            if targets.isEmpty {
                print("No blueprints tracked in \(mURL.path).")
                return 0
            }
            var anyDiff: Int32 = 0
            for entry in targets {
                let localURL: URL
                if let rel = entry.relativePath, !rel.isEmpty {
                    guard let validated = ZeroKitManifest.validatedRelativeSubpath(rel, under: projectRoot) else {
                        fputs("Refusing unsafe relativePath '\(rel)' in \(mURL.path).\n", stderr)
                        return 2
                    }
                    localURL = validated
                } else {
                    guard let safeName = ZeroKitManifest.validatedSingleFilename(entry.filename) else {
                        fputs("Refusing unsafe filename '\(entry.filename)' in \(mURL.path).\n", stderr)
                        return 2
                    }
                    localURL = bpRoot.appendingPathComponent(safeName)
                }
                let code = runDiff([entry.slug, localURL.path])
                if code == 2 { return 2 }
                if code == 1 { anyDiff = 1 }
            }
            return anyDiff
        }

        guard args.count == 2, !args[0].hasPrefix("--"), !args[1].hasPrefix("--") else {
            fputs("Usage: swift run zerokit diff <Name|Slug> <LocalFile.swift>\n", stderr)
            fputs("Example: swift run zerokit diff slider ./Sources/MyApp/Blueprints/SliderAtom.swift\n", stderr)
            return 2
        }
        let compList = discoverComponents()
        let upstreamURL: URL
        let upstreamFilename: String
        if let comp = resolveComponent(query: args[0], in: compList) {
            upstreamURL = comp.url
            upstreamFilename = comp.meta.filename
        } else if let bp = resolveBlueprint(query: args[0], in: list) {
            upstreamURL = bp.url
            upstreamFilename = bp.meta.filename
        } else if args[0].lowercased() == "controlstatestore" || args[0].lowercased() == "controlstatestore.swift" {
            upstreamURL = repoRootURL().appendingPathComponent("Sources/ZeroKitUI/Components/Controls/ControlStateStore.swift")
            upstreamFilename = "ControlStateStore.swift"
        } else if args[0].lowercased() == "macoscontrols" || args[0].lowercased() == "macoscontrols.swift" {
            upstreamURL = repoRootURL().appendingPathComponent("Sources/ZeroKitUI/Components/Controls/MacOSControls.swift")
            upstreamFilename = "MacOSControls.swift"
        } else {
            fputs("Component or block '\(args[0])' not found. Run `swift run zerokit components list` or `swift run zerokit blocks list`.\n", stderr)
            return 2
        }
        let localPath = args[1]
        guard !containsControlCharacters(localPath) else {
            fputs("Local file path contains invalid control characters.\n", stderr)
            return 2
        }
        var st = stat()
        guard lstat(localPath, &st) == 0 else {
            fputs("Local file not found: \(localPath)\n", stderr)
            return 2
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            fputs("Refusing to diff non-regular or symlinked file: \(localPath)\n", stderr)
            return 2
        }

        let tmpUpstream = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("zerokit-diff-\(UUID().uuidString)-\(upstreamFilename)")
        defer { try? FileManager.default.removeItem(at: tmpUpstream) }
        do {
            let expectedPayload = try loadCopiedBlueprintPayload(from: upstreamURL)
            try expectedPayload.write(to: tmpUpstream, options: .atomic)
        } catch {
            fputs("Failed to stage upstream blueprint \(upstreamFilename): \(error.localizedDescription)\n", stderr)
            return 2
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/diff")
        proc.arguments = [
            "-u",
            "--label", "upstream/\(upstreamFilename)",
            "--label", "local/\(URL(fileURLWithPath: localPath).lastPathComponent)",
            "--",
            tmpUpstream.path,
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
                print("Identical to upstream \(upstreamFilename) (0 lines changed).")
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
            "ZeroKit", "ZeroKitCore", "ZeroKitMac", "ZeroKitIOS", "ZeroKitTestKit", "ZeroKitUI", "ZeroKitAutomation", "ZeroKitLintCore"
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

    static func parseSemver(_ raw: String) -> (major: Int, minor: Int, patch: Int, normalized: String)? {
        let trimmed = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let maj = Int(parts[0]), let min = Int(parts[1]), let pat = Int(parts[2]),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
            return nil
        }
        return (maj, min, pat, trimmed)
    }

    static func runBlocks(_ args: [String]) -> Int32 {
        let list = discoverBlocks()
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
            print("Copy-and-own ZeroKit Blocks (\(list.count) full-screen pure-ZeroKitCore modules):")
            for bp in list {
                let paddedSlug = padRight(bp.meta.slug, minWidth: 20)
                print("  - \(paddedSlug)\(bp.name) (\(bp.meta.lines) lines)")
            }
            print("\nAdd:     swift run zerokit add <Slug|Name> <DestDir>")
            print("Info:    swift run zerokit blocks info <Slug|Name>")
            print("JSON:    swift run zerokit blocks list --json")
            return 0
        case "info":
            guard let query = args.dropFirst().first else {
                fputs("Usage: swift run zerokit blocks info <Name|Slug>\n", stderr)
                return 2
            }
            guard let match = resolveBlueprint(query: query, in: list) else {
                fputs("Block '\(query)' not found. Run `swift run zerokit blocks list`.\n", stderr)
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
                fputs("Usage: swift run zerokit blocks show <Name|Slug>\n", stderr)
                return 2
            }
            guard let match = resolveBlueprint(query: query, in: list) else {
                fputs("Block '\(query)' not found. Run `swift run zerokit blocks list`.\n", stderr)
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
                fputs("Usage: swift run zerokit blocks copy <Name|Slug> <DestDir> [--force]\n", stderr)
                return 2
            }
            let query = positional[0]
            let destDir = URL(fileURLWithPath: positional[1], isDirectory: true)
            guard let match = resolveBlueprint(query: query, in: list) else {
                fputs("Block '\(query)' not found. Run `swift run zerokit blocks list`.\n", stderr)
                return 1
            }
            return copyBlueprintFile(src: match.url, toDir: destDir, force: force)
        default:
            fputs("Unknown blocks subcommand '\(sub)'. Use: list [--json] | info <Name> | show <Name> | copy <Name> <DestDir>\n", stderr)
            return 2
        }
    }

    static func runBlueprints(_ args: [String]) -> Int32 {
        runBlocks(args)
    }
}
