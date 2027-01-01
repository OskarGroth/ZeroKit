import Darwin
import Foundation
import Metal
import ZeroKitCore

extension ZeroKitCLI {
    static func runInit(_ args: [String]) -> Int32 {
        var force = false
        var useRemote = false
        var remoteRef: String = "main"
        var platformArg: String = "macos"
        var templateArg: String = "window"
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
            } else if a == "--remote" {
                useRemote = true
                i += 1
            } else if a == "--ref" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { fputs("Missing value for --ref.\n", stderr); return 2 }
                remoteRef = args[i + 1]
                i += 2
            } else if a == "--platform" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { fputs("Missing value for --platform.\n", stderr); return 2 }
                platformArg = args[i + 1]
                i += 2
            } else if a == "--template" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { fputs("Missing value for --template.\n", stderr); return 2 }
                templateArg = args[i + 1]
                i += 2
            } else if a == "--block" || a == "--blueprint" {
                guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { fputs("Missing value for \(a).\n", stderr); return 2 }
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
            fputs("Usage: swift run zerokit init <AppName> <DestDir> [--template <window|menubar>] [--block <Name|Slug>] [--theme <apple|monochrome|graphite|editorial|midnightOLED|highContrast>] [--platform <macos|ios|both>] [--remote [--ref <branch|semver>]] [--zeroKitPath <Path>] [--force]\n", stderr)
            return 2
        }

        if useRemote && zeroKitPathArg != nil {
            fputs("Cannot combine --remote with --zeroKitPath.\n", stderr)
            return 2
        }
        guard !containsControlCharacters(remoteRef), !remoteRef.contains(where: \.isWhitespace), !remoteRef.isEmpty else {
            fputs("Invalid --ref '\(remoteRef)'.\n", stderr)
            return 2
        }
        if useRemote, let sem = parseSemver(remoteRef) {
            if sem.major < 2 {
                fputs("Incompatible ZeroKit release '\(remoteRef)': generated apps require ZeroKit >= 2.0.0 (or --ref main) for BackdropConfig, modular ZeroKitPageController, and unified Atoms.\n", stderr)
                return 2
            }
        }

        let platform = platformArg.lowercased()
        guard ["macos", "ios", "both"].contains(platform) else {
            fputs("Invalid --platform '\(platformArg)'. Choose: macos, ios, both.\n", stderr)
            return 2
        }
        let template = templateArg.lowercased()
        guard ["window", "menubar"].contains(template) else {
            fputs("Invalid --template '\(templateArg)'. Choose: window, menubar.\n", stderr)
            return 2
        }
        if useRemote && template == "menubar", let sem = parseSemver(remoteRef) {
            if sem.major == 0 && (sem.minor < 2 || (sem.minor == 2 && sem.patch < 1)) {
                fputs("Incompatible ZeroKit release '\(remoteRef)': --template menubar requires ZeroKit >= 0.2.1 (or --ref main) for ZeroKitPopoverViewController(backdropBlurView:).\n", stderr)
                return 2
            }
        }
        if template == "menubar" && platform != "macos" {
            fputs("Template 'menubar' is macOS-only (received --platform \(platform)).\n", stderr)
            return 2
        }
        if template == "menubar" && blueprintArg == nil {
            blueprintArg = "form-controls"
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
            "monochrome": ".monochrome",
            "mono": ".monochrome",
            "graphite": ".graphite",
            "editorial": ".editorial",
            "midnightoled": ".midnightOLED",
            "midnight_oled": ".midnightOLED",
            "highcontrast": ".highContrast",
            "high_contrast": ".highContrast",
            "irispurple": ".irisPurple",
            "iris_purple": ".irisPurple",
            "purple": ".irisPurple",
            "sakurapink": ".sakuraPink",
            "sakura_pink": ".sakuraPink",
            "pink": ".sakuraPink",
            "crimsonred": ".crimsonRed",
            "crimson_red": ".crimsonRed",
            "red": ".crimsonRed",
            "amberorange": ".amberOrange",
            "amber_orange": ".amberOrange",
            "orange": ".amberOrange",
            "solargold": ".solarGold",
            "solar_gold": ".solarGold",
            "yellow": ".solarGold",
            "gold": ".solarGold",
            "emeraldgreen": ".emeraldGreen",
            "emerald_green": ".emeraldGreen",
            "green": ".emeraldGreen",
            "pacificteal": ".pacificTeal",
            "pacific_teal": ".pacificTeal",
            "teal": ".pacificTeal"
        ]
        guard let themeExpr = validThemes[themeArg.lowercased()] else {
            fputs("Invalid --theme '\(themeArg)'. Choose: apple, monochrome, graphite, editorial, midnightOLED, highContrast, irisPurple, sakuraPink, crimsonRed, amberOrange, solarGold, emeraldGreen, pacificTeal.\n", stderr)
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
        // Validate canonical resolved blueprint + companion compatibility AFTER template defaults & alias resolution.
        if useRemote, let sem = parseSemver(remoteRef) {
            if sem.major < 2 {
                fputs("Incompatible ZeroKit release '\(remoteRef)': ZeroKit CLI scaffolds require ZeroKit >= 2.0.0.\n", stderr)
                return 2
            }
            if sem.major == 2 && sem.minor == 0 {
                // Only blocks (and their companions) verified unmodified since v2.0.1 compile cleanly against ZeroKit 2.0.x.
                // Blocks added/updated after v2.0.1 depend on Behaviors/ControlBehaviors/CollectionNavigation/ResizeBehavior v2.1 APIs.
                let v201CompatibleBlocks: Set<String> = [
                    "DiffViewerBlueprint",
                    "TerminalBlueprint",
                    "TradingChartBlueprint",
                    "InfiniteCanvasNodeGraphBlueprint",
                    "LargeTextEditorBlueprint",
                    "MasonryHeroLightboxBlueprint",
                    "StreamingList100kBlueprint"
                ]
                if let bp = chosenBP, !v201CompatibleBlocks.contains(bp.name) {
                    fputs("Incompatible ZeroKit release '\(remoteRef)': block '\(bp.name)' and its companions require ZeroKit >= 2.1.0 (or --ref main).\n", stderr)
                    return 2
                }
            }
        }
        let includesMac = (platform == "macos" || platform == "both")
        let includesIOS = (platform == "ios" || platform == "both")
        let hasSharedCore = (platform == "both")

        let specializedMacHosts: Set<String> = [
            "InfiniteCanvasWhiteboardBlueprint", "LargeTextEditorBlueprint", "DataTableVirtualBlueprint",
            "SettingsWindowBlueprint", "TradingChartBlueprint", "DiffViewerBlueprint",
            "TerminalBlueprint", "KanbanBoardBlueprint", "ComponentsGalleryBlueprint", "FormControlsBlueprint"
        ]
        let specializedIOSHosts: Set<String> = [
            "SettingsWindowBlueprint", "InfiniteCanvasWhiteboardBlueprint",
            "ComponentsGalleryBlueprint", "FormControlsBlueprint"
        ]
        let macUsesStarterButton = includesMac && (
            chosenBP == nil
            || (template == "menubar" && chosenBP?.name != "FormControlsBlueprint")
            || (template != "menubar" && !specializedMacHosts.contains(chosenBP!.name))
        )
        let iosUsesStarterButton = includesIOS && !hasSharedCore && (
            chosenBP == nil || !specializedIOSHosts.contains(chosenBP!.name)
        )
        let needsStarterButtonAtom = hasSharedCore || macUsesStarterButton || iosUsesStarterButton
        let starterButtonAtom: (name: String, url: URL, meta: ComponentMeta)? = {
            guard needsStarterButtonAtom else { return nil }
            if let bp = chosenBP {
                if bp.name == "ButtonAtom" || companionSources(forBlueprintName: bp.name).contains(where: { $0.lastPathComponent == "ButtonAtom.swift" }) {
                    return nil
                }
            }
            return discoverComponents().first(where: { $0.name == "ButtonAtom" })
        }()

        let destRoot = URL(fileURLWithPath: positional[1], isDirectory: true).standardizedFileURL
        if let rootSymErr = validateDestDirNoSymlinks(destRoot) {
            fputs("\(rootSymErr)\n", stderr)
            return 1
        }
        let canonDest = destRoot.resolvingSymlinksInPath().path
        let canonRepo = repoRootURL().standardizedFileURL.resolvingSymlinksInPath().path
        let zkURL = (zeroKitPathArg.map { URL(fileURLWithPath: $0).standardizedFileURL } ?? repoRootURL().standardizedFileURL)
        let zkPath = zkURL.path
        let zkPackageIdentity = useRemote ? "ZeroKit" : zkURL.lastPathComponent
        let packageDepLine: String = {
            if useRemote {
                if let sem = parseSemver(remoteRef) {
                    return ".package(url: \"https://github.com/OskarGroth/ZeroKit.git\", from: \(swiftStringLiteral(sem.normalized)))"
                }
                return ".package(url: \"https://github.com/OskarGroth/ZeroKit.git\", branch: \(swiftStringLiteral(remoteRef)))"
            }
            return ".package(path: \(swiftStringLiteral(zkPath)))"
        }()

        // Refuse scaffolding directly inside ZeroKit's own repository tree
        if canonDest == canonRepo || canonDest.hasPrefix(canonRepo + "/") {
            fputs("Refusing to scaffold app inside ZeroKit repository: \(canonDest)\n", stderr)
            return 1
        }

        let coreDir = destRoot.appendingPathComponent("Sources/\(appName)Core", isDirectory: true)
        let macSrcDir = destRoot.appendingPathComponent("Sources/\(appName)", isDirectory: true)
        let iosSrcDir = destRoot.appendingPathComponent("Sources/\(appName)IOS", isDirectory: true)
        let testDir = destRoot.appendingPathComponent("Tests/\(appName)Tests", isDirectory: true)
        let iosTestDir = destRoot.appendingPathComponent("Tests/\(appName)IOSTests", isDirectory: true)
        let bpOwnerDir: URL = hasSharedCore ? coreDir : (includesMac ? macSrcDir : iosSrcDir)
        let bpDir = bpOwnerDir.appendingPathComponent("Blueprints", isDirectory: true)

        var dirsToCreate: [URL] = []
        if hasSharedCore { dirsToCreate.append(coreDir) }
        if includesMac { dirsToCreate.append(macSrcDir); dirsToCreate.append(testDir) }
        if includesIOS { dirsToCreate.append(iosSrcDir); dirsToCreate.append(iosTestDir) }
        if chosenBP != nil || starterButtonAtom != nil { dirsToCreate.append(bpDir) }

        // Reject any symlinked directory component along all target directories before creating/writing anything
        for dirToCheck in dirsToCreate {
            if let symErr = validateNoSymlinkComponents(from: destRoot, to: dirToCheck) {
                fputs("\(symErr)\n", stderr)
                return 1
            }
        }

        let pkgFile = destRoot.appendingPathComponent("Package.swift")
        let manifestFile = destRoot.appendingPathComponent(ZeroKitManifest.filename)
        let coreSceneFile = coreDir.appendingPathComponent("\(appName)Scene.swift")
        let macMainFile = macSrcDir.appendingPathComponent("\(appName)App.swift")
        let iosHostFile = iosSrcDir.appendingPathComponent("\(appName)IOSViewController.swift")
        let testFile = testDir.appendingPathComponent("\(appName)Tests.swift")
        let iosTestFile = iosTestDir.appendingPathComponent("\(appName)IOSTests.swift")
        let agentsFile = destRoot.appendingPathComponent("AGENTS.md")

        var plannedOutputs: [URL] = [pkgFile, manifestFile, agentsFile]
        if hasSharedCore { plannedOutputs.append(coreSceneFile) }
        if includesMac { plannedOutputs.append(macMainFile); plannedOutputs.append(testFile) }
        if includesIOS { plannedOutputs.append(iosHostFile); plannedOutputs.append(iosTestFile) }
        if let bp = chosenBP {
            plannedOutputs.append(bpDir.appendingPathComponent(bp.url.lastPathComponent))
            for comp in companionSources(forBlueprintName: bp.name) {
                plannedOutputs.append(bpDir.appendingPathComponent(comp.lastPathComponent))
            }
        }
        if let btnAtom = starterButtonAtom {
            plannedOutputs.append(bpDir.appendingPathComponent(btnAtom.url.lastPathComponent))
        }

        // Preflight every output file before touching disk
        for outURL in plannedOutputs {
            var st = stat()
            if lstat(outURL.path, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFLNK {
                    fputs("Refusing to overwrite symlink: \(outURL.path)\n", stderr)
                    return 1
                }
                if (st.st_mode & S_IFMT) == S_IFDIR {
                    fputs("Refusing to overwrite directory: \(outURL.path)\n", stderr)
                    return 1
                }
                if st.st_nlink > 1 {
                    fputs("Refusing to overwrite multiply-linked hardlink: \(outURL.path)\n", stderr)
                    return 1
                }
                if !force {
                    fputs("Target file already exists: \(outURL.path) (pass --force to overwrite)\n", stderr)
                    return 1
                }
            }
        }

        // Stage blueprint + companion source payloads in memory before touching disk
        var stagedBlueprintData: Data? = nil
        var stagedCompanions: [(url: URL, data: Data)] = []
        var stagedStarterButtonData: Data? = nil
        var stagedLegacyFilesToRemove: [URL] = []
        if let bp = chosenBP {
            if let err = preflightBlueprintCopy(src: bp.url, toDir: bpDir, force: force) {
                fputs("\(err)\n", stderr)
                return 1
            }
            let existingManifest = ZeroKitManifest.load(from: manifestFile)
            let legacyCheck = inspectLegacyConflicts(
                forComponentName: bp.name,
                in: bpDir,
                manifestURL: existingManifest != nil ? manifestFile : nil,
                manifest: existingManifest
            )
            if let unsupportedErr = legacyCheck.unsupportedError {
                fputs("\(unsupportedErr)\n", stderr)
                return 1
            }
            if !legacyCheck.regularFiles.isEmpty && !force {
                let names = legacyCheck.regularFiles.map(\.path).joined(separator: ", ")
                fputs("Legacy file conflict: \(names) would duplicate typealias in \(bp.meta.filename). Remove the legacy file or pass --force to migrate cleanly.\n", stderr)
                return 1
            }
            stagedLegacyFilesToRemove = legacyCheck.regularFiles
            do {
                stagedBlueprintData = try loadCopiedBlueprintPayload(from: bp.url)
                for comp in companionSources(forBlueprintName: bp.name) {
                    if let err = preflightBlueprintCopy(src: comp, toDir: bpDir, force: force) {
                        fputs("\(err)\n", stderr)
                        return 1
                    }
                    stagedCompanions.append((comp, try loadCopiedBlueprintPayload(from: comp)))
                }
            } catch {
                fputs("Failed to read source blueprint: \(error.localizedDescription)\n", stderr)
                return 1
            }
        }
        if let btnAtom = starterButtonAtom {
            if let err = preflightBlueprintCopy(src: btnAtom.url, toDir: bpDir, force: force) {
                fputs("\(err)\n", stderr)
                return 1
            }
            do {
                stagedStarterButtonData = try loadCopiedBlueprintPayload(from: btnAtom.url)
            } catch {
                fputs("Failed to read starter ButtonAtom: \(error.localizedDescription)\n", stderr)
                return 1
            }
        }

        do {
            for d in dirsToCreate {
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            }

            if let bp = chosenBP, let bpData = stagedBlueprintData {
                let dst = bpDir.appendingPathComponent(bp.url.lastPathComponent)
                try writeFileNoFollow(bpData, to: dst, force: force)
                if !stagedLegacyFilesToRemove.isEmpty {
                    try removeVerifiedLegacyFiles(stagedLegacyFilesToRemove)
                    for legacy in stagedLegacyFilesToRemove {
                        print("Migrated legacy \(legacy.lastPathComponent) -> \(bp.url.lastPathComponent)")
                    }
                }
                print("Added \(bp.url.lastPathComponent) -> \(dst.path)")
                for comp in stagedCompanions {
                    let compDst = bpDir.appendingPathComponent(comp.url.lastPathComponent)
                    try writeFileNoFollow(comp.data, to: compDst, force: force)
                    print("Added companion \(comp.url.lastPathComponent) -> \(compDst.path)")
                }
            }
            if let btnAtom = starterButtonAtom, let btnData = stagedStarterButtonData {
                let dst = bpDir.appendingPathComponent(btnAtom.url.lastPathComponent)
                try writeFileNoFollow(btnData, to: dst, force: force)
                print("Added \(btnAtom.url.lastPathComponent) -> \(dst.path)")
            }

            let platformsLine: String = {
                switch platform {
                case "ios": return "[.iOS(.v17)]"
                case "both": return "[.macOS(.v14), .iOS(.v17)]"
                default: return "[.macOS(.v14)]"
                }
            }()

            let productsBlock: String = {
                switch platform {
                case "ios":
                    return """
                        products: [
                            .library(name: \(swiftStringLiteral("\(appName)IOS")), targets: [\(swiftStringLiteral("\(appName)IOS"))])
                        ],

                    """
                case "both":
                    return """
                        products: [
                            .executable(name: \(swiftStringLiteral(appName)), targets: [\(swiftStringLiteral(appName))]),
                            .library(name: \(swiftStringLiteral("\(appName)Core")), targets: [\(swiftStringLiteral("\(appName)Core"))]),
                            .library(name: \(swiftStringLiteral("\(appName)IOS")), targets: [\(swiftStringLiteral("\(appName)IOS"))])
                        ],

                    """
                default:
                    return ""
                }
            }()

            var targetBlocks: [String] = []
            if hasSharedCore {
                targetBlocks.append("""
                        .target(
                            name: \(swiftStringLiteral("\(appName)Core")),
                            dependencies: [
                                .product(name: "ZeroKitCore", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitUI", package: \(swiftStringLiteral(zkPackageIdentity)))
                            ]
                        )
                """)
            }
            if includesMac {
                let coreDep = hasSharedCore ? "                \(swiftStringLiteral("\(appName)Core")),\n" : ""
                targetBlocks.append("""
                        .executableTarget(
                            name: \(swiftStringLiteral(appName)),
                            dependencies: [
                \(coreDep)                .product(name: "ZeroKitCore", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitUI", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitMac", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitAutomation", package: \(swiftStringLiteral(zkPackageIdentity)))
                            ]
                        )
                """)
            }
            if includesIOS {
                let coreDep = hasSharedCore ? "                \(swiftStringLiteral("\(appName)Core")),\n" : ""
                targetBlocks.append("""
                        .target(
                            name: \(swiftStringLiteral("\(appName)IOS")),
                            dependencies: [
                \(coreDep)                .product(name: "ZeroKitCore", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitUI", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitIOS", package: \(swiftStringLiteral(zkPackageIdentity)), condition: .when(platforms: [.iOS]))
                            ]
                        )
                """)
            }
            if includesIOS {
                let coreDep = hasSharedCore ? "                \(swiftStringLiteral("\(appName)Core")),\n" : ""
                targetBlocks.append("""
                        .testTarget(
                            name: \(swiftStringLiteral("\(appName)IOSTests")),
                            dependencies: [
                                \(swiftStringLiteral("\(appName)IOS")),
                \(coreDep)                .product(name: "ZeroKitCore", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitUI", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitIOS", package: \(swiftStringLiteral(zkPackageIdentity)), condition: .when(platforms: [.iOS]))
                            ]
                        )
                """)
            }
            if includesMac {
                let coreDep = hasSharedCore ? "                \(swiftStringLiteral("\(appName)Core")),\n" : ""
                targetBlocks.append("""
                        .testTarget(
                            name: \(swiftStringLiteral("\(appName)Tests")),
                            dependencies: [
                                \(swiftStringLiteral(appName)),
                \(coreDep)                .product(name: "ZeroKitCore", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitUI", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitAutomation", package: \(swiftStringLiteral(zkPackageIdentity))),
                                .product(name: "ZeroKitTestKit", package: \(swiftStringLiteral(zkPackageIdentity)))
                            ]
                        )
                """)
            }

            let packageSwift = """
            // swift-tools-version: 6.0
            import PackageDescription

            let package = Package(
                name: \(swiftStringLiteral(appName)),
                platforms: \(platformsLine),
            \(productsBlock)    dependencies: [
                    \(packageDepLine)
                ],
                targets: [
            \(targetBlocks.joined(separator: ",\n"))
                ],
                swiftLanguageModes: [.v5]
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
                    func cancelActiveGestures() { table.handlePointerUp(cancelled: true) }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        table.scrollY.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase)
                    }
                    func handleSliderStep(actionID: String, delta: Int) { table.handleSliderStep(id: actionID, delta: delta) }
                    func handleKeyDown(_ event: KeyEvent) -> Bool { table.handleKeyDown(event, focusedID: canvasView?.focusedElementID) }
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
                    func cancelActiveGestures() { settings.handlePointerUp(cancelled: true) }
                    func handleKeyDown(_ event: KeyEvent) -> Bool { settings.handleKeyDown(event) }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        settings.scrollY.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase)
                    }
                }
                """
            } else if let bp = chosenBP, bp.name == "TradingChartBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let chart = TradingChartBlueprint()
                    weak var canvasView: ZeroKitCanvasView?
                    var lastPointerPt: CGPoint?

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        chart.step(dt: dt)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        lastPointerPt = pointerPt
                        ctx.theme = \(themeExpr)
                        chart.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 16, dy: 16), hoveredID: hoveredID, focusedID: focusedID, pointerPt: pointerPt)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        _ = chart.handleAction(id: id)
                    }

                    func handleHover(id: String?, pointerPt: CGPoint?) { lastPointerPt = pointerPt }
                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { chart.handlePointerDown(at: pointPt) }
                    func handlePointerDrag(pointPt: CGPoint) { chart.handlePointerDrag(to: pointPt) }
                    func handlePointerUp(pointPt: CGPoint) { chart.handlePointerUp() }
                    func cancelActiveGestures() { chart.handlePointerUp() }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        chart.handleVerticalScroll(deltaY: deltaY, pointerPt: lastPointerPt)
                    }
                    func handleHorizontalScroll(zoneID: String, deltaX: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        chart.handleHorizontalScroll(deltaX: deltaX)
                    }
                    func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {
                        chart.handlePinch(magnificationDelta: magnificationDelta, pointerPt: lastPointerPt)
                    }
                    func handleKeyDown(_ event: KeyEvent) -> Bool { chart.handleKeyDown(event) }
                }
                """
            } else if let bp = chosenBP, bp.name == "DiffViewerBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let diff = DiffViewerBlueprint()
                    weak var canvasView: ZeroKitCanvasView?

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        diff.step(dt: dt)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        ctx.theme = \(themeExpr)
                        diff.draw(into: ctx, rect: CGRect(origin: .zero, size: viewportPt), hoveredID: hoveredID, focusedID: focusedID)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        _ = diff.handleAction(id: id)
                    }

                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { diff.handlePointerDown(pointPt: pointPt) }
                    func handlePointerDrag(pointPt: CGPoint) { _ = diff.handlePointerDrag(pointPt: pointPt) }
                    func handlePointerUp(pointPt: CGPoint) { _ = diff.handlePointerUp() }
                    func cancelActiveGestures() { _ = diff.handlePointerUp() }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        diff.scroll.applyScrollInput(delta: deltaY, phase: isPrecise ? phase : [], momentumPhase: isPrecise ? momentumPhase : [])
                    }
                    func handleKeyDown(_ event: KeyEvent) -> Bool {
                        diff.handleKeyDown(
                            keyCode: event.keyCode,
                            characters: event.charactersIgnoringModifiers,
                            command: event.modifiers.contains(.command),
                            shift: event.modifiers.contains(.shift)
                        )
                    }
                }
                """
            } else if let bp = chosenBP, bp.name == "TerminalBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let terminal = TerminalBlueprint()
                    weak var canvasView: ZeroKitCanvasView?

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        terminal.step(dt: dt)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        ctx.theme = \(themeExpr)
                        terminal.draw(into: ctx, rect: CGRect(origin: .zero, size: viewportPt), hoveredID: hoveredID, focusedID: focusedID)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        _ = terminal.handleAction(id: id)
                    }

                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        terminal.scroll.applyScrollInput(delta: deltaY, phase: isPrecise ? phase : [], momentumPhase: isPrecise ? momentumPhase : [])
                        let maxOff = max(0, terminal.scroll.contentExtent - terminal.scroll.viewportExtent)
                        terminal.isAutoFollow = (maxOff - terminal.scroll.offset) <= 12
                    }
                    func handleKeyDown(_ event: KeyEvent) -> Bool {
                        terminal.handleKeyDown(
                            keyCode: event.keyCode,
                            characters: event.characters,
                            command: event.modifiers.contains(.command)
                        )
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
            } else if let bp = chosenBP, bp.name == "ComponentsGalleryBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: ZeroKitPageController {
                    let gallery = ComponentsGalleryBlueprint()
                    let inspector = InspectorOverlay()
                    var activeTheme: Theme = \(themeExpr)
                    weak var canvasView: ZeroKitCanvasView?

                    init() {
                        inspector.onThemeCycle = { [weak self] next in self?.activeTheme = next }
                    }

                    var activeTextInputContext: ActiveTextInputContext? {
                        guard gallery.isSpecimenFocused, let layout = gallery.lastTextFieldLayout else { return nil }
                        return ActiveTextInputContext(id: "zk_cg_textfield_specimen", rectPt: gallery.lastTextFieldRectPt, layout: layout, multiline: false)
                    }

                    func readActiveTextEditor() -> TextEditorState? {
                        gallery.isSpecimenFocused ? gallery.specimenEditor : nil
                    }

                    func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) {
                        guard gallery.isSpecimenFocused else { return }
                        mutate(&gallery.specimenEditor)
                    }

                    func handleAccessibilityFocusChanged(to elementID: String?) {
                        let shouldFocus = (elementID == "zk_cg_textfield_specimen")
                        if gallery.isSpecimenFocused && !shouldFocus {
                            gallery.specimenEditor.unmarkText()
                        }
                        gallery.isSpecimenFocused = shouldFocus
                    }

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        gallery.step(dt: dt, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        ctx.theme = activeTheme
                        ctx.backdrop.style = .solid
                        ctx.backdrop.baseColor = ctx.palette.canvasBg
                        gallery.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 12, dy: 12), hoveredID: hoveredID, focusedID: focusedID)
                        inspector.draw(into: ctx, viewportPt: viewportPt, hoveredID: hoveredID, pointerPt: pointerPt)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        if inspector.handleAction(id: id, currentTheme: activeTheme) { return }
                        _ = gallery.handleAction(id: id)
                    }

                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
                        gallery.handlePointerDown(at: pointPt)
                    }
                    func handlePointerDrag(pointPt: CGPoint) { gallery.handlePointerDrag(to: pointPt) }
                    func handlePointerUp(pointPt: CGPoint) { gallery.handlePointerUp() }
                    func cancelActiveGestures() { gallery.handlePointerUp(cancelled: true) }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        gallery.scrollY.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase)
                    }
                    func handleSliderStep(actionID: String, delta: Int) {
                        _ = gallery.handleSliderStep(id: actionID, delta: delta)
                    }
                    func handleKeyDown(_ event: KeyEvent) -> Bool {
                        if inspector.handleKeyDown(event) { return true }
                        return gallery.handleKeyDown(event, focusedID: canvasView?.focusedElementID)
                    }
                }
                """
            } else if let bp = chosenBP, bp.name == "FormControlsBlueprint" {
                controllerSnippet = """
                @MainActor
                final class AppController: NSObject, ZeroKitPageController {
                    let form = FormControlsBlueprint()
                    let inspector = InspectorOverlay()
                    var activeTheme: Theme = \(themeExpr)
                    weak var canvasView: ZeroKitCanvasView?

                    override init() {
                        super.init()
                        inspector.onThemeCycle = { [weak self] next in self?.activeTheme = next }
                        form.onOpenPopUpMenu = { [weak self] anchorRect, options, selectedIndex in
                            self?.openProfileMenu(anchorRectPt: anchorRect, options: options, selectedIndex: selectedIndex)
                        }
                    }

                    private func openProfileMenu(anchorRectPt: CGRect, options: [String], selectedIndex: Int) {
                        guard let cv = canvasView else { return }
                        let menu = NSMenu(title: "Display Target")
                        for (idx, title) in options.enumerated() {
                            let item = NSMenuItem(title: title, action: #selector(selectProfileItem(_:)), keyEquivalent: "")
                            item.target = self
                            item.tag = idx
                            item.state = (idx == selectedIndex) ? .on : .off
                            menu.addItem(item)
                        }
                        cv.openAnchoredGlassMenu(menu, anchorRectPt: anchorRectPt)
                    }

                    @objc private func selectProfileItem(_ sender: NSMenuItem) {
                        form.selectProfile(index: sender.tag)
                        canvasView?.requestRender(immediateWake: true)
                    }

                    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                        form.step(dt: dt, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                    }

                    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                    hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                        ctx.theme = activeTheme
                        ctx.addRect(CGRect(origin: .zero, size: viewportPt), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                        let cardW = min(460, max(280, viewportPt.width - 48))
                        let cardH = max(120, viewportPt.height - 48)
                        let cardRect = CGRect(x: (viewportPt.width - cardW) * 0.5, y: 24, width: cardW, height: cardH)
                        form.draw(into: ctx, boundsPt: cardRect, hoveredID: hoveredID, focusedID: focusedID)
                        inspector.draw(into: ctx, viewportPt: viewportPt, hoveredID: hoveredID, pointerPt: pointerPt)
                    }

                    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                        if inspector.handleAction(id: id, currentTheme: activeTheme) { return }
                        _ = form.handleAction(id: id)
                    }

                    func handleSliderStep(actionID: String, delta: Int) {
                        _ = form.handleSliderStep(id: actionID, delta: delta)
                    }

                    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { form.handlePointerDown(at: pointPt) }
                    func handlePointerDrag(pointPt: CGPoint) { form.handlePointerDrag(to: pointPt) }
                    func handlePointerUp(pointPt: CGPoint) { form.handlePointerUp() }
                    func cancelActiveGestures() { form.handlePointerUp(cancelled: true) }
                    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                        form.scrollY.applyScrollInput(delta: deltaY, phase: isPrecise ? phase : [], momentumPhase: isPrecise ? momentumPhase : [])
                    }
                    func handleKeyDown(_ event: KeyEvent) -> Bool {
                        if inspector.handleKeyDown(event) { return true }
                        return form.handleKeyDown(event, focusedID: canvasView?.focusedElementID)
                    }
                }
                """
            } else {
                let bpNote = chosenBP.map { "// Copied blueprint ready in Sources/\(appName)/Blueprints/\($0.meta.filename)\n" } ?? ""
                controllerSnippet = """
                \(bpNote)@MainActor
                final class AppController: ZeroKitPageController {
                    weak var canvasView: ZeroKitCanvasView?
                    var activeTheme: Theme = \(themeExpr)
                    let inspector = InspectorOverlay()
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
                        ctx.addSoftShadow(card, radiusPt: r, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.25), occluderOpaque: true, layer: .glassChrome)
                        ctx.addLiquidGlass(card, radiusPt: r, layer: .glassChrome)
                        let gPrim = ctx.glassInk(.primary)
                        let gSec = ctx.glassInk(.secondary)
                        ctx.drawText(\(swiftStringLiteral(appName)), xPt: Float(card.minX + 24), yPt: Float(card.minY + 28), style: .title, ink: gPrim, layer: .glassChrome)
                        ctx.drawText("1 NSView · Pure Metal · ⌥⌘I Inspector · Clicks: \\(counter)", xPt: Float(card.minX + 24), yPt: Float(card.minY + 62), style: .body, ink: gSec, layer: .glassChrome)

                        let btn = CGRect(x: card.minX + 24, y: card.minY + 112, width: 148, height: 36)
                        ButtonAtom.draw(
                            into: ctx,
                            id: "btn_inc",
                            title: "Increment",
                            variant: .primary,
                            cornerRadiusPt: 10,
                            rectPt: btn,
                            isHovered: hoveredID == "btn_inc",
                            isPressed: ctx.pressedElementID == "btn_inc",
                            isFocused: focusedID == "btn_inc",
                            layer: .glassChrome,
                            zOrder: 40
                        )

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

            let coreImport = hasSharedCore ? "import \(appName)Core\n" : ""
            let mainSwift: String
            if template == "menubar" {
                let useFormBP = (chosenBP?.name == "FormControlsBlueprint")
                let menubarControllerBody: String
                if useFormBP {
                    menubarControllerBody = """
                    @MainActor
                    final class MenuBarPopoverController: NSObject, ZeroKitPageController {
                        let form = FormControlsBlueprint(transparentBackdrop: true)
                        let inspector = InspectorOverlay()
                        var activeTheme: Theme = \(themeExpr)
                        weak var popoverVC: ZeroKitPopoverViewController?

                        override init() {
                            super.init()
                            inspector.onThemeCycle = { [weak self] next in self?.activeTheme = next }
                            form.onOpenPopUpMenu = { [weak self] anchorRect, options, selectedIndex in
                                self?.openProfileMenu(anchorRectPt: anchorRect, options: options, selectedIndex: selectedIndex)
                            }
                        }

                        private func openProfileMenu(anchorRectPt: CGRect, options: [String], selectedIndex: Int) {
                            guard let cv = popoverVC?.canvasView else { return }
                            let menu = NSMenu(title: "Display Target")
                            for (idx, title) in options.enumerated() {
                                let item = NSMenuItem(title: title, action: #selector(selectProfileItem(_:)), keyEquivalent: "")
                                item.target = self
                                item.tag = idx
                                item.state = (idx == selectedIndex) ? .on : .off
                                menu.addItem(item)
                            }
                            cv.openAnchoredGlassMenu(menu, anchorRectPt: anchorRectPt)
                        }

                        @objc private func selectProfileItem(_ sender: NSMenuItem) {
                            form.selectProfile(index: sender.tag)
                            popoverVC?.canvasView?.requestRender(immediateWake: true)
                        }

                        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
                            let active = form.step(dt: dt, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                            popoverVC?.updatePreferredHeight(form.preferredHeightPt())
                            return active
                        }

                        func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                        hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                            ctx.theme = activeTheme
                            ctx.skipDefaultBackdrop = true
                            ctx.clearColor = .zero
                            form.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt), hoveredID: hoveredID, focusedID: focusedID)
                            popoverVC?.updatePreferredHeight(form.lastContentHeightPt)
                            inspector.draw(into: ctx, viewportPt: viewportPt, hoveredID: hoveredID, pointerPt: pointerPt)
                        }

                        func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                            if inspector.handleAction(id: id, currentTheme: activeTheme) { return }
                            _ = form.handleAction(id: id)
                        }

                        func handleSliderStep(actionID: String, delta: Int) {
                            _ = form.handleSliderStep(id: actionID, delta: delta)
                        }

                        func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
                            form.handlePointerDown(at: pointPt)
                        }

                        func handlePointerDrag(pointPt: CGPoint) { form.handlePointerDrag(to: pointPt) }
                        func handlePointerUp(pointPt: CGPoint) { form.handlePointerUp() }
                        func cancelActiveGestures() { form.handlePointerUp(cancelled: true) }

                        func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
                            form.scrollY.applyScrollInput(delta: deltaY, phase: isPrecise ? phase : [], momentumPhase: isPrecise ? momentumPhase : [])
                        }

                        func handleKeyDown(_ event: KeyEvent) -> Bool {
                            if event.keyCode == 53 { // Escape dismisses popover cleanly
                                popoverVC?.requestDismiss()
                                return true
                            }
                            if inspector.handleKeyDown(event) { return true }
                            return form.handleKeyDown(event, focusedID: popoverVC?.canvasView?.focusedElementID)
                        }
                    }
                    """
                } else {
                    let bpNote = chosenBP.map { "// Copied blueprint ready in Sources/\(appName)/Blueprints/\($0.meta.filename)\n" } ?? ""
                    menubarControllerBody = """
                    \(bpNote)@MainActor
                    final class MenuBarPopoverController: ZeroKitPageController {
                        let inspector = InspectorOverlay()
                        var activeTheme: Theme = \(themeExpr)
                        weak var popoverVC: ZeroKitPopoverViewController?
                        var counter: Int = 0

                        init() {
                            inspector.onThemeCycle = { [weak self] next in self?.activeTheme = next }
                        }

                        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

                        func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool,
                                        hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                            ctx.theme = activeTheme
                            ctx.drawsDefaultFocusRing = true
                            ctx.skipDefaultBackdrop = true
                            ctx.clearColor = .zero
                            let ink = ctx.adaptiveGlassInk(.primary)
                            let sec = ctx.adaptiveGlassInk(.secondary)
                            ctx.drawText(\(swiftStringLiteral(appName)), xPt: 18, yPt: 18, style: .headline, ink: ink, layer: .baseChrome)
                            ctx.drawText("120 Hz Metal Menu Bar Popover · Clicks: \\(counter)", xPt: 18, yPt: 42, style: .secondaryLabel, ink: sec, layer: .baseChrome)
                            let btn = CGRect(x: 18, y: 76, width: 140, height: 32)
                            ButtonAtom.draw(
                                into: ctx,
                                id: "btn_inc",
                                title: "Increment",
                                variant: .primary,
                                cornerRadiusPt: 8,
                                rectPt: btn,
                                isHovered: hoveredID == "btn_inc",
                                isPressed: ctx.pressedElementID == "btn_inc",
                                isFocused: focusedID == "btn_inc",
                                layer: .baseChrome,
                                zOrder: 40
                            )
                            inspector.draw(into: ctx, viewportPt: viewportPt, hoveredID: hoveredID, pointerPt: pointerPt)
                        }

                        func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                            if inspector.handleAction(id: id, currentTheme: activeTheme) { return }
                            if id == "btn_inc" { counter += 1 }
                        }

                        func handleKeyDown(_ event: KeyEvent) -> Bool {
                            if event.keyCode == 53 { popoverVC?.requestDismiss(); return true }
                            return inspector.handleKeyDown(event)
                        }
                    }
                    """
                }
                let initialHeightExpr = useFormBP ? "controller.form.preferredHeightPt()" : "136"
                let inspectHeightExpr = useFormBP ? "420" : "240"
                mainSwift = """
                import AppKit
                \(coreImport)import ZeroKitCore
                import ZeroKitUI
                import ZeroKitMac
                import ZeroKitAutomation
                import simd

                \(menubarControllerBody)

                @MainActor
                final class MenuBarAppDelegate: NSObject, NSApplicationDelegate {
                    private var statusItem: NSStatusItem?
                    private let popover = NSPopover()
                    private let controller = MenuBarPopoverController()
                    private var popoverVC: ZeroKitPopoverViewController?

                    func applicationDidFinishLaunching(_ notification: Notification) {
                        let blurView = ZeroKitBackdropBlurView(
                            blurRadius: 28,
                            saturation: 1.45,
                            backdropScale: 0.5,
                            reduceTransparencyFallbackColor: NSColor.windowBackgroundColor
                        )
                        blurView.tracksLuma = true
                        blurView.windowServerAware = true

                        let vc = ZeroKitPopoverViewController(
                            controller: controller,
                            initialSize: NSSize(width: 348, height: \(initialHeightExpr)),
                            autoBecomeFirstResponder: true,
                            behindWindowMode: .transparentOverlay,
                            hostingPopover: popover,
                            backdropBlurView: blurView
                        )
                        controller.popoverVC = vc
                        self.popoverVC = vc

                        popover.behavior = .transient
                        popover.animates = true
                        popover.contentViewController = vc
                        popover.contentSize = vc.preferredContentSize

                        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                        if let button = item.button {
                            button.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: \(swiftStringLiteral(appName)))
                            button.action = #selector(togglePopover(_:))
                            button.target = self
                        }
                        self.statusItem = item
                    }

                    @objc private func togglePopover(_ sender: AnyObject?) {
                        guard let button = statusItem?.button else { return }
                        if popover.isShown {
                            popover.performClose(sender)
                        } else {
                            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    }
                }

                @main
                enum \(appName)Entry {
                    @MainActor
                    static func main() {
                        if ZeroKitAgentInspect.runIfRequested(
                            defaultSize: CGSize(width: 348, height: \(inspectHeightExpr)),
                            makeController: { MenuBarPopoverController() }
                        ) {
                            exit(0)
                        }
                        let app = NSApplication.shared
                        app.setActivationPolicy(.accessory)
                        let delegate = MenuBarAppDelegate()
                        app.delegate = delegate
                        app.run()
                    }
                }
                """
            } else {
                mainSwift = """
            import AppKit
            \(coreImport)import ZeroKitCore
            import ZeroKitUI
            import ZeroKitMac
            import ZeroKitAutomation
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

            @main
            enum \(appName)Entry {
                @MainActor
                static func main() {
                    if ZeroKitAgentInspect.runIfRequested(
                        defaultSize: CGSize(width: 1120, height: 740),
                        makeController: { AppController() },
                        configure: { canvas, ctrl, _ in
                            if let appCtrl = ctrl as? AppController {
                                appCtrl.canvasView = canvas
                            }
                        }
                    ) {
                        exit(0)
                    }
                    let app = NSApplication.shared
                    app.setActivationPolicy(.regular)
                    let delegate = AppDelegate()
                    app.delegate = delegate
                    app.run()
                }
            }
            """
            }

            let sharedCoreSceneSwift = """
            import CoreGraphics
            import Foundation
            import ZeroKitCore
            import ZeroKitUI
            import simd

            /// Pure-`ZeroKitCore` shared scene module compiled on both macOS and iOS (zero AppKit/UIKit/SwiftUI).
            public final class \(appName)SharedScene {
                public var activeTheme: Theme = \(themeExpr)
                public var counter: Int = 0

                public init() {}

                public func draw(into ctx: RenderContext, boundsPt: CGRect, hoveredID: String? = nil, focusedID: String? = nil) {
                    ctx.theme = activeTheme
                    ctx.addRect(boundsPt, radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                    let card = CGRect(x: boundsPt.minX + 24, y: boundsPt.minY + 24, width: min(440, max(200, boundsPt.width - 48)), height: 186)
                    let r = ctx.themeRadius(18)
                    ctx.addSoftShadow(card, radiusPt: r, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.25), occluderOpaque: true, layer: .glassChrome)
                    ctx.addLiquidGlass(card, radiusPt: r, layer: .glassChrome)
                    let gPrim = ctx.glassInk(.primary)
                    let gSec = ctx.glassInk(.secondary)
                    ctx.drawText(\(swiftStringLiteral(appName)), xPt: Float(card.minX + 22), yPt: Float(card.minY + 26), style: .title, ink: gPrim, layer: .glassChrome)
                    ctx.drawText("Shared Pure Metal Core · macOS + iOS · Clicks: \\(counter)", xPt: Float(card.minX + 22), yPt: Float(card.minY + 58), style: .body, ink: gSec, layer: .glassChrome)

                    let btn = CGRect(x: card.minX + 22, y: card.minY + 110, width: 148, height: 36)
                    ButtonAtom.draw(
                        into: ctx,
                        id: "btn_inc",
                        title: "Increment",
                        variant: .primary,
                        cornerRadiusPt: 10,
                        rectPt: btn,
                        isHovered: hoveredID == "btn_inc",
                        isPressed: ctx.pressedElementID == "btn_inc",
                        isFocused: focusedID == "btn_inc",
                        layer: .glassChrome,
                        zOrder: 40
                    )
                }

                @discardableResult
                public func handleAction(id: String) -> Bool {
                    if id == "btn_inc" { counter += 1; return true }
                    return false
                }
            }
            """

            let iosControllerBody: String = {
                if let bp = chosenBP, bp.name == "SettingsWindowBlueprint" {
                    return """
                    public let settings = SettingsWindowBlueprint(initialTheme: \(themeExpr))
                    private var activeControlTouchID: ObjectIdentifier? = nil

                    public func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
                        settings.scrollY.profile = .iOSTouch
                        return settings.step(dt: dt)
                    }

                    public func buildScene(ctx: RenderContext, viewportPt: CGSize, safeArea: UIEdgeInsets, scale: Float, isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {
                        let safeRect = CGRect(x: safeArea.left + 8, y: safeArea.top + 8, width: max(120, viewportPt.width - safeArea.left - safeArea.right - 16), height: max(120, viewportPt.height - safeArea.top - safeArea.bottom - 16))
                        settings.draw(into: ctx, boundsPt: safeRect, hoveredID: pressedID)
                    }

                    public func handleTap(id: String, pointPt: CGPoint) {
                        _ = settings.handleAction(id: id)
                    }
                    public func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
                        guard activeControlTouchID == nil else { return false }
                        if settings.handlePointerDown(at: pointPt) {
                            activeControlTouchID = id
                            return true
                        }
                        return false
                    }
                    public func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
                        guard activeControlTouchID == id else { return }
                        settings.handlePointerDrag(to: pointPt)
                    }
                    public func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
                        guard activeControlTouchID == id else { return }
                        activeControlTouchID = nil
                        settings.handlePointerUp(cancelled: cancelled)
                    }
                    public func handleKeyDown(_ event: KeyEvent) -> Bool { settings.handleKeyDown(event) }
                    public func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
                        settings.scrollY.profile = .iOSTouch
                        settings.scrollY.applyScrollInput(delta: deltaY, isTouchActive: isGestureActive, isTouchEnded: isGestureEnded, isMomentum: isMomentum, isMomentumEnded: false, isDiscrete: isDiscrete, now: CACurrentMediaTime())
                    }
                    """
                } else if let bp = chosenBP, bp.name == "InfiniteCanvasWhiteboardBlueprint" {
                    return """
                    public let canvas = InfiniteCanvasWhiteboardBlueprint()
                    private var activeTouchID: ObjectIdentifier? = nil
                    private var isPinching: Bool = false

                    public func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
                        canvas.step(dt: dt, reduceMotion: UIAccessibility.isReduceMotionEnabled)
                    }

                    public func buildScene(ctx: RenderContext, viewportPt: CGSize, safeArea: UIEdgeInsets, scale: Float, isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {
                        ctx.theme = \(themeExpr)
                        let safeRect = CGRect(x: safeArea.left, y: safeArea.top, width: max(120, viewportPt.width - safeArea.left - safeArea.right), height: max(120, viewportPt.height - safeArea.top - safeArea.bottom))
                        canvas.draw(into: ctx, boundsPt: safeRect, hoveredID: pressedID)
                    }

                    public func handleTap(id: String, pointPt: CGPoint) { _ = canvas.handleAction(id: id) }
                    public func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
                        if isPinching { return false }
                        if activeTouchID != nil {
                            // Second simultaneous finger arrived -> cancel in-flight single-finger draw/drag before pinch
                            canvas.cancelPointerGesture()
                            activeTouchID = nil
                            return false
                        }
                        if canvas.handlePointerDown(at: pointPt) {
                            activeTouchID = id
                            return true
                        }
                        return false
                    }
                    public func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
                        guard !isPinching, activeTouchID == id else { return }
                        canvas.handlePointerDrag(to: pointPt)
                    }
                    public func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
                        guard activeTouchID == id else { return }
                        activeTouchID = nil
                        if cancelled || isPinching {
                            canvas.cancelPointerGesture()
                        } else {
                            canvas.handlePointerUp()
                        }
                    }
                    public func handleKeyDown(_ event: KeyEvent) -> Bool { canvas.handleKeyDown(event) }
                    public func shouldAllowPinch(at pointPt: CGPoint) -> Bool { true }
                    public func handlePinch(delta: Float, centerPt: CGPoint, began: Bool, ended: Bool) {
                        if began {
                            isPinching = true
                            activeTouchID = nil
                            canvas.cancelPointerGesture()
                        }
                        canvas.handlePinch(magnificationDelta: exp2f(delta) - 1.0, pointerPt: centerPt)
                        if ended { isPinching = false }
                    }
                    """
                } else if let bp = chosenBP, bp.name == "ComponentsGalleryBlueprint" {
                    return """
                    public let gallery = ComponentsGalleryBlueprint()
                    private var activeControlTouchID: ObjectIdentifier? = nil

                    public func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
                        gallery.scrollY.profile = .iOSTouch
                        return gallery.step(dt: dt, reduceMotion: UIAccessibility.isReduceMotionEnabled)
                    }

                    public func buildScene(ctx: RenderContext, viewportPt: CGSize, safeArea: UIEdgeInsets, scale: Float, isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {
                        ctx.theme = \(themeExpr)
                        let safeRect = CGRect(x: safeArea.left + 8, y: safeArea.top + 8, width: max(220, viewportPt.width - safeArea.left - safeArea.right - 16), height: max(120, viewportPt.height - safeArea.top - safeArea.bottom - 16))
                        gallery.draw(into: ctx, boundsPt: safeRect, hoveredID: pressedID, focusedID: canvasView?.focusedElementID)
                    }

                    public func handleTap(id: String, pointPt: CGPoint) {
                        _ = gallery.handleAction(id: id)
                    }
                    public func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
                        guard activeControlTouchID == nil else { return false }
                        if gallery.handlePointerDown(at: pointPt) {
                            activeControlTouchID = id
                            return true
                        }
                        return false
                    }
                    public func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
                        guard activeControlTouchID == id else { return }
                        gallery.handlePointerDrag(to: pointPt)
                    }
                    public func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
                        guard activeControlTouchID == id else { return }
                        activeControlTouchID = nil
                        gallery.handlePointerUp(cancelled: cancelled)
                    }
                    public func handleKeyDown(_ event: KeyEvent) -> Bool { gallery.handleKeyDown(event, focusedID: canvasView?.focusedElementID) }
                    public func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
                        gallery.scrollY.profile = .iOSTouch
                        gallery.scrollY.applyScrollInput(delta: deltaY, isTouchActive: isGestureActive, isTouchEnded: isGestureEnded, isMomentum: isMomentum, isMomentumEnded: false, isDiscrete: isDiscrete, now: CACurrentMediaTime())
                    }
                    public func handleAccessibilityIncrement(id: String) { _ = gallery.handleSliderStep(id: id, delta: 1) }
                    public func handleAccessibilityDecrement(id: String) { _ = gallery.handleSliderStep(id: id, delta: -1) }
                    """
                } else if let bp = chosenBP, bp.name == "FormControlsBlueprint" {
                    return """
                    public let form = FormControlsBlueprint()
                    private var activeControlTouchID: ObjectIdentifier? = nil

                    public func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
                        form.scrollY.profile = .iOSTouch
                        return form.step(dt: dt, reduceMotion: UIAccessibility.isReduceMotionEnabled)
                    }

                    public func buildScene(ctx: RenderContext, viewportPt: CGSize, safeArea: UIEdgeInsets, scale: Float, isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {
                        ctx.theme = \(themeExpr)
                        let safeRect = CGRect(x: safeArea.left + 8, y: safeArea.top + 8, width: max(220, viewportPt.width - safeArea.left - safeArea.right - 16), height: max(120, viewportPt.height - safeArea.top - safeArea.bottom - 16))
                        form.draw(into: ctx, boundsPt: safeRect, hoveredID: pressedID, focusedID: canvasView?.focusedElementID)
                    }

                    public func handleTap(id: String, pointPt: CGPoint) {
                        _ = form.handleAction(id: id)
                    }
                    public func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
                        guard activeControlTouchID == nil else { return false }
                        if form.handlePointerDown(at: pointPt) {
                            activeControlTouchID = id
                            return true
                        }
                        return false
                    }
                    public func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
                        guard activeControlTouchID == id else { return }
                        form.handlePointerDrag(to: pointPt)
                    }
                    public func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
                        guard activeControlTouchID == id else { return }
                        activeControlTouchID = nil
                        form.handlePointerUp(cancelled: cancelled)
                    }
                    public func handleKeyDown(_ event: KeyEvent) -> Bool { form.handleKeyDown(event, focusedID: canvasView?.focusedElementID) }
                    public func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
                        form.scrollY.profile = .iOSTouch
                        form.scrollY.applyScrollInput(delta: deltaY, isTouchActive: isGestureActive, isTouchEnded: isGestureEnded, isMomentum: isMomentum, isMomentumEnded: false, isDiscrete: isDiscrete, now: CACurrentMediaTime())
                    }
                    public func handleAccessibilityIncrement(id: String) { _ = form.handleSliderStep(id: id, delta: 1) }
                    public func handleAccessibilityDecrement(id: String) { _ = form.handleSliderStep(id: id, delta: -1) }
                    """
                } else if hasSharedCore {
                    return """
                    public let scene = \(appName)SharedScene()

                    public func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool { false }

                    public func buildScene(ctx: RenderContext, viewportPt: CGSize, safeArea: UIEdgeInsets, scale: Float, isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {
                        let safeRect = CGRect(x: safeArea.left, y: safeArea.top, width: max(120, viewportPt.width - safeArea.left - safeArea.right), height: max(120, viewportPt.height - safeArea.top - safeArea.bottom))
                        scene.draw(into: ctx, boundsPt: safeRect)
                    }

                    public func handleTap(id: String, pointPt: CGPoint) { _ = scene.handleAction(id: id) }
                    """
                } else {
                    return """
                    public var counter: Int = 0

                    public func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool { false }

                    public func buildScene(ctx: RenderContext, viewportPt: CGSize, safeArea: UIEdgeInsets, scale: Float, isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {
                        ctx.theme = \(themeExpr)
                        ctx.addRect(CGRect(origin: .zero, size: viewportPt), radiusPt: 0, fill: ctx.palette.canvasBg, layer: .baseChrome)
                        let card = CGRect(x: safeArea.left + 20, y: safeArea.top + 24, width: max(200, viewportPt.width - safeArea.left - safeArea.right - 40), height: 176)
                        let r = ctx.themeRadius(18)
                        ctx.addSoftShadow(card, radiusPt: r, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.25), occluderOpaque: true, layer: .glassChrome)
                        ctx.addLiquidGlass(card, radiusPt: r, layer: .glassChrome)
                        let gPrim = ctx.glassInk(.primary)
                        let gSec = ctx.glassInk(.secondary)
                        ctx.drawText(\(swiftStringLiteral(appName)), xPt: Float(card.minX + 20), yPt: Float(card.minY + 24), style: .title, ink: gPrim, layer: .glassChrome)
                        ctx.drawText("1 UIView · Pure Metal · Taps: \\(counter)", xPt: Float(card.minX + 20), yPt: Float(card.minY + 56), style: .body, ink: gSec, layer: .glassChrome)
                        let btn = CGRect(x: card.minX + 20, y: card.minY + 104, width: 148, height: 38)
                        ButtonAtom.draw(
                            into: ctx,
                            id: "btn_inc",
                            title: "Increment",
                            variant: .primary,
                            cornerRadiusPt: 10,
                            rectPt: btn,
                            isPressed: pressedID == "btn_inc",
                            layer: .glassChrome,
                            zOrder: 40
                        )
                    }

                    public func handleTap(id: String, pointPt: CGPoint) {
                        if id == "btn_inc" { counter += 1 }
                    }
                    """
                }
            }()

            let iosHostSwift = """
            #if canImport(UIKit)
            import UIKit
            \(coreImport)import ZeroKitCore
            import ZeroKitUI
            import ZeroKitIOS
            import simd

            @MainActor
            public final class \(appName)IOSController: ZeroKitIOSPageController {
                public weak var canvasView: ZeroKitIOSCanvasView?

                public init() {}

            \(iosControllerBody)
            }

            @MainActor
            public final class \(appName)IOSViewController: UIViewController {
                private let controller = \(appName)IOSController()
                private var canvasView: ZeroKitIOSCanvasView?

                public override func viewDidLoad() {
                    super.viewDidLoad()
                    do {
                        let canvas = try ZeroKitIOSCanvasView(frame: view.bounds)
                        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                        canvas.controller = controller
                        controller.canvasView = canvas
                        view.addSubview(canvas)
                        self.canvasView = canvas
                    } catch {
                        fatalError("Failed to initialize ZeroKitIOSCanvasView: \\(error)")
                    }
                }
            }
            #endif
            """

            let iosTestSwift = """
            import XCTest
            #if os(iOS)
            import UIKit
            import ZeroKitCore
            import ZeroKitIOS
            @testable import \(appName)IOS

            final class \(appName)IOSTests: XCTestCase {
                @MainActor
                func testIOSControllerBuildsSceneAndRespondsToTap() throws {
                    let ctrl = \(appName)IOSController()
                    let canvas = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
                    canvas.controller = ctrl
                    ctrl.canvasView = canvas
                    let ctx = RenderContext(atlas: canvas.sharedPool.atlas)
                    ctx.beginFrame(viewportPt: CGSize(width: 393, height: 852), scale: 3.0, isLightMode: false, time: 0)
                    ctrl.buildScene(
                        ctx: ctx,
                        viewportPt: CGSize(width: 393, height: 852),
                        safeArea: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0),
                        scale: 3.0,
                        isLightMode: false,
                        activeTouchPt: nil,
                        pressedID: nil
                    )
                    let scene = ctx.finishScene()
                    let firstInteractive = try XCTUnwrap(
                        scene.hitRegions.first(where: { $0.isEnabled && $0.isInteractive }),
                        "Expected iOS controller to emit at least one interactive HitRegion"
                    )
                    ctrl.handleTap(id: firstInteractive.actionID, pointPt: firstInteractive.screenCenterPt)
                    ctx.beginFrame(viewportPt: CGSize(width: 393, height: 852), scale: 3.0, isLightMode: false, time: 0.05)
                    ctrl.buildScene(
                        ctx: ctx,
                        viewportPt: CGSize(width: 393, height: 852),
                        safeArea: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0),
                        scale: 3.0,
                        isLightMode: false,
                        activeTouchPt: nil,
                        pressedID: nil
                    )
                    let afterScene = ctx.finishScene()
                    XCTAssertFalse(afterScene.hitRegions.isEmpty)\((!hasSharedCore && chosenBP == nil) ? "\n                    XCTAssertEqual(ctrl.counter, 1, \"Expected starter tap to increment counter\")" : "")
                }
            }
            #endif
            """

            let testViewportSize = template == "menubar" ? "CGSize(width: 348, height: 420)" : "CGSize(width: 960, height: 640)"
            let testControllerInit = template == "menubar"
                ? "let controller = MenuBarPopoverController()"
                : "let controller = AppController()"
            let testAttachCanvas = template == "menubar"
                ? ""
                : "controller.canvasView = harness.canvasView\n"
            let testSwift = """
            import XCTest
            import ZeroKitTestKit
            @testable import \(appName)

            final class \(appName)Tests: XCTestCase {
                @MainActor
                func testAppControllerHeadlessRenderInvariantsAndInteraction() throws {
                    \(testControllerInit)
                    let harness = try TestHarness(
                        controller: controller,
                        viewportPt: \(testViewportSize)
                    )
                    \(testAttachCanvas)
                    for isLight in [false, true] {
                        harness.canvasView.isLightMode = isLight
                        let (img, _, metrics) = try harness.renderFrame()
                        let report = try harness.auditInvariants()
                        XCTAssertTrue(report.passed, "Invariant violations (light=\\(isLight)): \\(report.violations)")
                        XCTAssertLessThan(metrics.cpuEncodeMs, 8.33)
                        XCTAssertGreaterThan(PixelOracle.averageLuminance(in: img), 0.001)
                    }
                    harness.canvasView.isLightMode = false
                    let (_, scene, _) = try harness.renderFrame()

                    // Exercise a real interactive HitRegion emitted by the generated controller
                    let firstInteractive = try XCTUnwrap(
                        scene.hitRegions.first(where: {
                            $0.isEnabled && $0.isInteractive && $0.role != .group && $0.role != .staticText && $0.role != .heading && $0.role != .image
                        }),
                        "Expected generated controller to emit at least one interactive HitRegion"
                    )
                    let click = try harness.click(id: firstInteractive.id)
                    XCTAssertTrue(click.dispatched, "Expected click on '\\(firstInteractive.id)' to dispatch cleanly")
                }
            }
            """

            let quotedZK = shellQuote(zkPath)
            let quotedDest = shellQuote(destRoot.path)
            let bpRelDir = hasSharedCore ? "Sources/\(appName)Core/Blueprints" : (includesMac ? "Sources/\(appName)/Blueprints" : "Sources/\(appName)IOS/Blueprints")
            let cliPrefix = useRemote ? "swift run zerokit" : "swift run --package-path \(quotedZK) zerokit"
            let defaultBundleSlug = appName.lowercased().filter { $0.isLetter || $0.isNumber }
            var manifest = ZeroKitManifest(
                appName: appName,
                platform: platform,
                template: template,
                theme: themeArg,
                blueprintsDir: bpRelDir,
                blueprints: [],
                bundleId: "dev.zerokit.\(defaultBundleSlug.isEmpty ? "app" : defaultBundleSlug)",
                minMacOS: includesMac ? "14.0" : nil,
                minIOS: includesIOS ? "17.0" : nil
            )
            if let bp = chosenBP, let bpData = stagedBlueprintData {
                manifest.upsertBlueprint(name: bp.name, slug: bp.meta.slug, filename: bp.meta.filename, payload: bpData)
                for comp in stagedCompanions {
                    let compName = comp.url.deletingPathExtension().lastPathComponent
                    manifest.upsertBlueprint(name: compName, slug: compName.lowercased(), filename: comp.url.lastPathComponent, payload: comp.data)
                }
            }
            if let btnAtom = starterButtonAtom, let btnData = stagedStarterButtonData {
                manifest.upsertBlueprint(name: btnAtom.name, slug: btnAtom.meta.slugs.first ?? "button", filename: btnAtom.meta.filename, payload: btnData)
            }
            let manifestJSON = try manifest.encodedJSON()
            let verifyLines: String = includesMac
                ? """
                - **AI Headless Inspection:** `swift run \(appName) --agent-inspect --assert-invariants`
                - **Verify headless invariants:** `swift test` (exercises real `AppController`, 0 ghost clicks, VoiceOver AX, <= 8.33 ms 120 Hz encode).
                """
                : """
                - **Build for iOS Simulator:** `xcodebuild -scheme \(appName) -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO`
                - **Verify pure-Metal invariants:** Run `\(cliPrefix) ios sim` or open `Package.swift` in Xcode targeting an iOS 17+ Simulator / device.
                """
            let agentsMD = """
            # \(appName) — ZeroKit Metal UI App (\(platform))

            - **Kit, not framework:** Share `ZeroKitCore` + `ZeroKitMac`/`ZeroKitIOS` via SwiftPM; own all UI code inside `Sources/`.
            - **Project manifest:** `zerokit.json` tracks installed blueprints + SHA-256 hashes.
            - **Add copy-and-own blueprints:** `\(cliPrefix) add <slug...>` (auto-uses `blueprintsDir` from `zerokit.json`)
            - **Diff customized blueprints vs upstream:** `\(cliPrefix) diff`
            - **Live Metal DevTools:** Press `⌥⌘I` (`InspectorOverlay`) for hit-region wireframes & ghost-click alerts.
            \(verifyLines)
            """

            try writeFileNoFollow(Data(packageSwift.utf8), to: pkgFile, force: force)
            try writeFileNoFollow(manifestJSON, to: manifestFile, force: force)
            if hasSharedCore {
                try writeFileNoFollow(Data(sharedCoreSceneSwift.utf8), to: coreSceneFile, force: force)
            }
            if includesMac {
                try writeFileNoFollow(Data(mainSwift.utf8), to: macMainFile, force: force)
                try writeFileNoFollow(Data(testSwift.utf8), to: testFile, force: force)
            }
            if includesIOS {
                try writeFileNoFollow(Data(iosHostSwift.utf8), to: iosHostFile, force: force)
                try writeFileNoFollow(Data(iosTestSwift.utf8), to: iosTestFile, force: force)
            }
            try writeFileNoFollow(Data(agentsMD.utf8), to: agentsFile, force: force)

            print("Scaffolded ZeroKit app '\(appName)' (\(platform), template: \(template)) at \(destRoot.path)")
            if let bp = chosenBP {
                print("  Blueprint: \(bp.name) (owned in \(bpRelDir)/\(bp.meta.filename))")
            }
            print("  Theme:     \(themeExpr)")
            print("  ZeroKit:   \(useRemote ? "https://github.com/OskarGroth/ZeroKit.git (\(remoteRef))" : zkPath)")
            print("\nNext steps:")
            print("  cd \(quotedDest)")
            if includesMac {
                print("  swift test")
                print("  swift run")
            } else {
                print("  # Open Package.swift in Xcode targeting an iOS 17+ Simulator / device")
            }
            return 0
        } catch {
            fputs("Scaffold failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

}
