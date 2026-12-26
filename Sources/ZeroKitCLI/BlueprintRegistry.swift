import Darwin
import Foundation
import Metal
import ZeroKitCore

extension ZeroKitCLI {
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
        "KanbanBoardBlueprint": ("kanban", "Drag-and-drop multi-column Kanban board with live drop-slot preview, independent column scroll & undo/redo.", ["ZeroKitUndoStack", "ScrollAxisState", "ZeroKitShortcutRouter", "ZeroKitTheme"]),
        "FormControlsBlueprint": ("form-controls", "Native macOS/iOS form controls & spring-animated DisclosureCard (toggles, slider, segmented picker, popup trigger, auto focus rings).", ["Spring1D", "ZeroKitOKLab", "ZeroKitTheme", "RenderContext"]),
        "ComponentsGalleryBlueprint": ("components", "Interactive shadcn/ui-for-Metal gallery exercising all 8 ZeroKitComponents controls + ZeroKitTypography (SF Pro/Mono/New York/Rounded, tnum, ZeroKitAttributedText links, multi-tone SF Symbols).", ["ZeroKitComponents", "ZeroKitControlStateStore", "ZeroKitTypography", "ZeroKitAttributedText"])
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

    /// Companion `ZeroKitRecipes` source files required by blueprints that compose shared controls
    /// so `zerokit add` and `zerokit init --blueprint` always produce standalone-compiling targets.
    static func companionSources(forBlueprintName name: String) -> [URL] {
        switch name {
        case "ComponentsGalleryBlueprint":
            return [repoRootURL().appendingPathComponent("Sources/ZeroKitRecipes/Controls/ZeroKitComponents.swift")]
        default:
            return []
        }
    }

    static func copyBlueprintFile(src: URL, toDir destDir: URL, force: Bool) -> Int32 {
        if let err = preflightBlueprintCopy(src: src, toDir: destDir, force: force) {
            fputs("\(err)\n", stderr)
            return 1
        }
        let blueprintName = src.deletingPathExtension().lastPathComponent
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
            let payload = try Data(contentsOf: src)
            try writeFileNoFollow(payload, to: dst, force: force)
            print("Added \(src.lastPathComponent) -> \(dst.path)")
            for comp in companions {
                let compDst = destDir.appendingPathComponent(comp.lastPathComponent)
                if FileManager.default.fileExists(atPath: compDst.path) && !force {
                    continue
                }
                let compPayload = try Data(contentsOf: comp)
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
        guard !positional.isEmpty else {
            fputs("Usage: swift run zerokit add <Name|Slug> [<Name|Slug> ...] [<DestDir>] [--force]\n", stderr)
            fputs("Example: swift run zerokit add whiteboard data-table kanban ./Sources/MyApp/Blueprints\n", stderr)
            return 2
        }
        let list = discoverBlueprints()
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let manifestInCWD = ZeroKitManifest.findManifestURL(startingAt: cwdURL)

        let queries: [String]
        let destDir: URL
        if positional.count == 1 {
            guard let mURL = manifestInCWD, let manifest = ZeroKitManifest.load(from: mURL) else {
                fputs("Usage: swift run zerokit add <Name|Slug> [<Name|Slug> ...] <DestDir> [--force]\n", stderr)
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
                  resolveBlueprint(query: positional.last!, in: list) != nil,
                  !positional.last!.contains("/") {
            // Every positional argument matched a blueprint slug -> use validated blueprintsDir from zerokit.json!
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
            // Reject ambiguous bare slug typos when inside a manifest project (explicit dest paths should contain "/" or exist)
            if manifestInCWD != nil && !destPath.contains("/") && !FileManager.default.fileExists(atPath: destPath) {
                fputs("Unknown blueprint slug '\(destPath)' (pass a path containing '/' such as './\(destPath)' to target a new directory).\n", stderr)
                return 2
            }
            destDir = URL(fileURLWithPath: destPath, isDirectory: true)
        }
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
        // Preflight manifest (if any) BEFORE writing any blueprint files to disk
        let owningManifestURL = ZeroKitManifest.findManifestURL(startingAt: destDir)
        let owningManifest = owningManifestURL.flatMap { ZeroKitManifest.load(from: $0) }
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
            if let mURL = owningManifestURL, var manifest = owningManifest {
                let projectRoot = mURL.deletingLastPathComponent().standardizedFileURL
                let rootPrefix = projectRoot.path.hasSuffix("/") ? projectRoot.path : (projectRoot.path + "/")
                let destStd = destDir.standardizedFileURL
                for item in staged {
                    let dstPath = destStd.appendingPathComponent(item.match.meta.filename).path
                    let relPath: String? = dstPath.hasPrefix(rootPrefix) ? String(dstPath.dropFirst(rootPrefix.count)) : nil
                    manifest.upsertBlueprint(
                        name: item.match.name,
                        slug: item.match.meta.slug,
                        filename: item.match.meta.filename,
                        relativePath: relPath,
                        payload: item.payload
                    )
                }
                let encoded = try manifest.encodedJSON()
                try writeFileNoFollow(encoded, to: mURL, force: true)
                print("Updated \(mURL.path)")
            }
        } catch {
            fputs("Copy failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
        print("You now own 100% of \(matches.count == 1 ? matches[0].meta.filename : "\(matches.count) blueprints") — reshape layout, shaders, and tokens freely.")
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
                targets = manifest.blueprints.filter {
                    $0.name.lowercased() == q || $0.slug.lowercased() == q
                }
                if targets.isEmpty {
                    fputs("Blueprint '\(singleQuery)' is not tracked in \(mURL.path).\n", stderr)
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
            fputs("Example: swift run zerokit diff whiteboard ./Sources/MyApp/Blueprints/InfiniteCanvasWhiteboardBlueprint.swift\n", stderr)
            return 2
        }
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
        guard lstat(localPath, &st) == 0 else {
            fputs("Local blueprint file not found: \(localPath)\n", stderr)
            return 2
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            fputs("Refusing to diff non-regular or symlinked file: \(localPath)\n", stderr)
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
