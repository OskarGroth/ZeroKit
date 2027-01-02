import AppKit
import CoreGraphics
import Foundation
import Metal
import SwiftUI
import XCTest
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitAutomation
import ZeroKitMac
import ZeroKitUI
import ZeroKitBlocks
@_spi(ZeroKitGPU) @testable import ZeroKitShowcaseKit
import simd

final class ZeroKitTests: XCTestCase {

    /// Shared virtualized GitHub Actions macOS VMs have 2–4× CPU/GPU jitter in Debug `-Onone` builds;
    /// local Apple Silicon runs keep strict 1.0× 120 Hz timing budgets.
    private static var ciTimeScale: Double {
        ProcessInfo.processInfo.environment["CI"] != nil ? 4.0 : 1.0
    }

    private func requireMetalDevice() throws -> MTLDevice {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        return dev
    }

    private func extractRGBA(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    // 1. Strict AppKit-free Core purity check
    func testZeroKitCoreHasZeroAppKitOrSwiftUIImports() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let coreDir = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ZeroKitCore")
        let enumerator = FileManager.default.enumerator(at: coreDir, includingPropertiesForKeys: nil)!
        var checked = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let content = try String(contentsOf: url, encoding: .utf8)
            checked += 1
            let lines = content.components(separatedBy: .newlines)
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                for forbidden in ["import AppKit", "import UIKit", "import SwiftUI"] {
                    XCTAssertFalse(trimmed.hasPrefix(forbidden), "\(url.lastPathComponent) must not contain '\(forbidden)'")
                }
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 8, "Expected at least 8 Swift files in ZeroKitCore")
    }

    // 1b. Strict Core architectural purity: zero Showcase, Era, Controls, or AR desk leakage in Sources/ZeroKitCore/
    func testZeroKitCoreHasZeroShowcaseLeakage() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let coreDir = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ZeroKitCore")
        let forbiddenTokens = [
            "AppleUIEra",
            "MacOSControls",
            "UIPrimitives",
            "arDeskHorizon",
            "arCrystalStrength",
            "eraBeachball",
            "eraProgress",
            "eraTimeline",
            "mac1984Bayer",
            "aquaGelShade",
            "leopard2007Shade",
            "platinum1997Shade",
            "ios6GlossShade",
            "addMorphingIconSprite",
            "reflectionFade",
            "invert1Bit",
            "mediaMode > 4.5",
            "addCrystalSphere3D",
            "addSkySmoke",
            "menuBarProgressiveScrim",
            "OHLCVSample",
            "Calendar36kLab",
            "MobileMarkdown100MBLab",
            "StreamingTranscriptLab",
            "ProcessTelemetry"
        ]
        let enumerator = FileManager.default.enumerator(at: coreDir, includingPropertiesForKeys: nil)!
        var checked = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            if url.lastPathComponent == "ZeroKitCompiledShaders.swift" || url.lastPathComponent == "ZeroKitLinter.swift" { continue }
            let content = try String(contentsOf: url, encoding: .utf8)
            checked += 1
            for token in forbiddenTokens {
                XCTAssertFalse(
                    content.contains(token),
                    "\(url.lastPathComponent) in Sources/ZeroKitCore/ must not reference showcase token '\(token)'"
                )
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 8, "Expected at least 8 hand-written Swift files in ZeroKitCore")
    }

    // 1b2. ZeroKitUI purity: zero AppKit/UIKit/SwiftUI, zero historical era logic, zero Showcase labs
    func testZeroKitUIPurity() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let uiDir = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ZeroKitUI")
        let forbiddenGlobal = [
            "import AppKit",
            "import UIKit",
            "import SwiftUI",
            "AppleUIEra",
            "eraProgress",
            "isEra1984",
            "is1984",
            "MacOSControlsHistorical",
            "lab14_canvas_hscroll",
            "Calendar36kLab",
            "MobileMarkdown100MBLab",
            "StreamingTranscriptLab"
        ]
        let enumerator = FileManager.default.enumerator(at: uiDir, includingPropertiesForKeys: nil)!
        var checked = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let content = try String(contentsOf: url, encoding: .utf8)
            checked += 1
            for token in forbiddenGlobal {
                XCTAssertFalse(
                    content.contains(token),
                    "\(url.lastPathComponent) in Sources/ZeroKitUI/ must not reference '\(token)'"
                )
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 5, "Expected at least 5 Swift files in ZeroKitUI")

        // Verify ZeroKitBlocks purity (0 AppKit/UIKit/SwiftUI)
        let blocksDir = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ZeroKitBlocks")
        let blocksEnum = FileManager.default.enumerator(at: blocksDir, includingPropertiesForKeys: nil)!
        var blocksChecked = 0
        for case let url as URL in blocksEnum where url.pathExtension == "swift" {
            let content = try String(contentsOf: url, encoding: .utf8)
            blocksChecked += 1
            for token in ["import AppKit", "import UIKit", "import SwiftUI"] {
                XCTAssertFalse(content.contains(token), "\(url.lastPathComponent) in Sources/ZeroKitBlocks/ must not reference '\(token)'")
            }
        }
        XCTAssertEqual(blocksChecked, 18, "Expected 18 copy-and-own Blocks in Sources/ZeroKitBlocks")

        // Verify 0 un-gated public *GPU structs leak in Sources/ZeroKitCore (all GPU ABI structs must be @_spi(ZeroKitGPU))
        let coreDir = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ZeroKitCore")
        let coreEnum = FileManager.default.enumerator(at: coreDir, includingPropertiesForKeys: nil)!
        for case let url as URL in coreEnum where url.pathExtension == "swift" {
            let content = try String(contentsOf: url, encoding: .utf8)
            for line in content.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("public struct ") && trimmed.contains("GPU") && !trimmed.contains("@_spi(ZeroKitGPU)") {
                    XCTFail("\(url.lastPathComponent) exposes un-gated GPU ABI struct: \(trimmed)")
                }
            }
        }

        // Verify ZeroKitTestKit does not use @_exported import
        let harnessURL = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ZeroKitTestKit/ZeroKitTestHarness.swift")
        let harnessText = try String(contentsOf: harnessURL, encoding: .utf8)
        XCTAssertFalse(harnessText.contains("@_exported import"), "ZeroKitTestKit must not leak @_exported imports")
        // Verify exact Apple AX role constants AND 1:1 parity between Inspector and VoiceOver AXBridge
        let expectedRoles: [AXRole: String] = [
            .button: "AXButton",
            .toggle: "AXCheckBox",
            .toggleChip: "AXCheckBox",
            .tab: "AXRadioButton",
            .radioButton: "AXRadioButton",
            .pageDot: "AXRadioButton",
            .disclosure: "AXDisclosureTriangle",
            .carousel: "AXIncrementor",
            .slider: "AXSlider",
            .popUpButton: "AXPopUpButton",
            .menu: "AXMenu",
            .menuItem: "AXMenuItem",
            .progressIndicator: "AXProgressIndicator",
            .link: "AXLink",
            .image: "AXImage",
            .table: "AXTable",
            .cell: "AXCell",
            .textField: "AXTextField",
            .searchField: "AXTextField",
            .textArea: "AXTextArea",
            .card: "AXGroup",
            .group: "AXGroup",
            .scrollArea: "AXScrollArea",
            .list: "AXList",
            .row: "AXRow",
            .heading: "AXHeading",
            .staticText: "AXStaticText"
        ]
        XCTAssertEqual(expectedRoles.count, AXRole.allCases.count, "Every AXRole must have an explicit Apple AX constant expectation")
        for role in AXRole.allCases {
            let expected = try XCTUnwrap(expectedRoles[role])
            XCTAssertEqual(role.axRoleName, expected, "AXRole.\(role).axRoleName mismatch")
            XCTAssertEqual(InspectorOverlay.axRoleName(for: role), expected, "InspectorOverlay role mismatch for \(role)")
            XCTAssertEqual(ZeroKitAXElement.exportedRoleName(for: role), expected, "ZeroKitAXElement role mismatch for \(role)")
        }
    }

    // 1b3. Registry-driven isolated standalone compiler matrix: EVERY Component (14) + Block (18)
    //      must typecheck against ZeroKitCore + ZeroKitUI in BOTH Swift 5 & Swift 6.
    @MainActor
    func testCopyAndOwnBlueprintsCompileStandaloneAgainstCoreAndUI() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fm = FileManager.default

        // Discover all copy-and-own Components (*Atom.swift in Controls/, *.swift in Chrome/) & Blocks (*.swift in ZeroKitBlocks/)
        let controlsDir = root.appendingPathComponent("Sources/ZeroKitUI/Components/Controls")
        let chromeDir = root.appendingPathComponent("Sources/ZeroKitUI/Components/Chrome")
        let blocksDir = root.appendingPathComponent("Sources/ZeroKitBlocks")

        let controlAtoms = try fm.contentsOfDirectory(at: controlsDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.deletingPathExtension().lastPathComponent.hasSuffix("Atom") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let chromeComponents = try fm.contentsOfDirectory(at: chromeDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let blocks = try fm.contentsOfDirectory(at: blocksDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        XCTAssertGreaterThanOrEqual(controlAtoms.count, 9, "Expected at least 9 control atoms")
        XCTAssertGreaterThanOrEqual(chromeComponents.count, 5, "Expected at least 5 chrome components")
        XCTAssertGreaterThanOrEqual(blocks.count, 18, "Expected at least 18 blocks")

        // Parse companionSources(forBlueprintName:) from BlueprintRegistry.swift so the test tracks the exact CLI registry
        let registrySrc = try String(
            contentsOf: root.appendingPathComponent("Sources/ZeroKitCLI/BlueprintRegistry.swift"),
            encoding: .utf8
        )
        var companionMap: [String: [String]] = [:]
        if let fnStart = registrySrc.range(of: "static func companionSources(forBlueprintName name: String) -> [URL]"),
           let fnEnd = registrySrc.range(of: "static func copyBlueprintFile(", range: fnStart.upperBound..<registrySrc.endIndex) {
            let body = String(registrySrc[fnStart.upperBound..<fnEnd.lowerBound])
            var currentNames: [String] = []
            for rawLine in body.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("case ") {
                    currentNames = []
                    let quoted = line.split(separator: "\"")
                    var idx = 1
                    while idx < quoted.count {
                        currentNames.append(String(quoted[idx]))
                        idx += 2
                    }
                } else if line.hasPrefix("default:") {
                    currentNames = []
                } else if !currentNames.isEmpty, line.contains("\"Sources/") {
                    let quoted = line.split(separator: "\"", omittingEmptySubsequences: false)
                    if quoted.count >= 2 {
                        let relPath = String(quoted[1])
                        for n in currentNames {
                            companionMap[n, default: []].append(relPath)
                        }
                    }
                }
            }
        }
        XCTAssertFalse(companionMap.isEmpty, "Failed to parse companionSources from BlueprintRegistry.swift")

        let allEntries: [URL] = controlAtoms + chromeComponents + blocks
        for entryURL in allEntries {
            let content = try String(contentsOf: entryURL, encoding: .utf8)
            XCTAssertFalse(content.contains("lab14_canvas_hscroll"), "\(entryURL.lastPathComponent) must not embed Showcase lab IDs")
            XCTAssertFalse(content.contains("ctx.button("), "\(entryURL.lastPathComponent) must not rely on ZeroKitUI UIPrimitives.button")
            if entryURL.path.contains("/Components/Chrome/") || entryURL.path.contains("/Components/Controls/") {
                XCTAssertFalse(content.contains("import ZeroKitUI"), "\(entryURL.lastPathComponent) must not self-import ZeroKitUI in-tree")
            }
        }

        // Build an isolated ZeroKitCore + ZeroKitUI module search directory.
        // SwiftBuild (Xcode 27) places `.swiftmodule` directly in `productsDir`, whereas classic SwiftPM (Xcode 26)
        // places them inside `productsDir/Modules/`.
        let bundleURL = Bundle(for: ZeroKitTests.self).bundleURL
        let productsDir = bundleURL.deletingLastPathComponent()
        let candidateModuleDirs = [
            productsDir,
            productsDir.appendingPathComponent("Modules", isDirectory: true)
        ]
        let moduleSearchDir = candidateModuleDirs.first {
            fm.fileExists(atPath: $0.appendingPathComponent("ZeroKitCore.swiftmodule").path)
        } ?? productsDir
        let coreModuleURL = moduleSearchDir.appendingPathComponent("ZeroKitCore.swiftmodule")
        XCTAssertTrue(
            fm.fileExists(atPath: coreModuleURL.path),
            "Expected built ZeroKitCore.swiftmodule in \(candidateModuleDirs.map(\.path).joined(separator: " or ")) — standalone matrix must never skip silently"
        )
        let coreAndUIDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("zerokit-core-ui-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: coreAndUIDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: coreAndUIDir) }

        for item in try fm.contentsOfDirectory(at: moduleSearchDir, includingPropertiesForKeys: nil) {
            let name = item.lastPathComponent
            if (name.hasPrefix("ZeroKitCore.") || name.hasPrefix("ZeroKitUI.")) && !name.hasSuffix(".o") && !name.hasSuffix(".a") {
                try fm.createSymbolicLink(at: coreAndUIDir.appendingPathComponent(name), withDestinationURL: item)
            }
        }

        // Prepare copied-blueprint views (adding `import ZeroKitUI` to files copied out of `ZeroKitUI/Components/`
        // just as `zerokit blueprints add` / `zerokit init` does).
        let copiedStageDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("zerokit-copied-stage-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: copiedStageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: copiedStageDir) }
        func stagedCopyPath(for url: URL) throws -> String {
            let dst = copiedStageDir.appendingPathComponent(url.lastPathComponent)
            if !fm.fileExists(atPath: dst.path) {
                var text = try String(contentsOf: url, encoding: .utf8)
                if text.contains("import ZeroKitCore") && !text.contains("import ZeroKitUI"),
                   let range = text.range(of: "import ZeroKitCore\n") {
                    text.insert(contentsOf: "import ZeroKitUI\n", at: range.upperBound)
                }
                try text.write(to: dst, atomically: true, encoding: .utf8)
            }
            return dst.path
        }

        let sdkPath = coreAndUIDir.path
        let runTypecheck: @Sendable ([String], String) -> (Int32, String) = { files, swiftVersion in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            proc.arguments = [
                "swiftc", "-typecheck",
                "-swift-version", swiftVersion,
                "-I", sdkPath
            ] + files
            let errPipe = Pipe()
            proc.standardError = errPipe
            do {
                try proc.run()
                // Drain stderr pipe BEFORE waitUntilExit() so verbose diagnostics can never fill the pipe buffer and deadlock.
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                let errText = String(data: errData, encoding: .utf8) ?? ""
                return (proc.terminationStatus, errText)
            } catch {
                return (-1, "\(error)")
            }
        }

        // Typecheck every single Component & Block with its exact registry companions in Swift 5 AND Swift 6!
        struct CheckJob: Sendable {
            let label: String
            let files: [String]
            let swiftVersion: String
        }
        var jobs: [CheckJob] = []
        for entryURL in allEntries {
            let name = entryURL.deletingPathExtension().lastPathComponent
            let companions = (companionMap[name] ?? []).map { root.appendingPathComponent($0) }
            for compURL in companions {
                XCTAssertTrue(fm.fileExists(atPath: compURL.path), "Missing companion \(compURL.path) for \(name)")
            }
            let fileList = try [stagedCopyPath(for: entryURL)] + companions.map { try stagedCopyPath(for: $0) }
            jobs.append(CheckJob(label: "\(name) [Swift 5]", files: fileList, swiftVersion: "5"))
            jobs.append(CheckJob(label: "\(name) [Swift 6]", files: fileList, swiftVersion: "6"))
        }

        let resultsLock = NSLock()
        var failures: [String] = []
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
        for job in jobs {
            queue.addOperation {
                let (status, err) = runTypecheck(job.files, job.swiftVersion)
                if status != 0 {
                    resultsLock.lock()
                    failures.append("\(job.label) failed (exit \(status)):\n\(err)")
                    resultsLock.unlock()
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        XCTAssertTrue(failures.isEmpty, "Standalone ZeroKitCore+ZeroKitUI compilation failures (\(failures.count)/\(jobs.count)):\n" + failures.joined(separator: "\n---\n"))

        // Also verify the documented README scaffold command (`--block material-studio --theme apple --platform both`)
        // emits ButtonAtom.swift and compiles BOTH `MyStudioCore` AND the macOS `MyStudio` executable host cleanly
        // (guarding against `MyStudioCore.ButtonAtom` vs `ZeroKitUI.ButtonAtom` ambiguity) in Swift 5 and Swift 6!
        let cliBin = productsDir.appendingPathComponent("zerokit")
        if fm.isExecutableFile(atPath: cliBin.path) {
            let scaffoldDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("zerokit-scaffold-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: scaffoldDir) }
            let initProc = Process()
            initProc.executableURL = cliBin
            initProc.arguments = [
                "init", "MyStudio", scaffoldDir.path,
                "--block", "material-studio", "--theme", "apple", "--platform", "both",
                "--zeroKitPath", root.path
            ]
            let initErr = Pipe()
            initProc.standardError = initErr
            try initProc.run()
            let initErrData = initErr.fileHandleForReading.readDataToEndOfFile()
            initProc.waitUntilExit()
            XCTAssertEqual(initProc.terminationStatus, 0, "README scaffold command failed: \(String(data: initErrData, encoding: .utf8) ?? "")")

            let coreSrcDir = scaffoldDir.appendingPathComponent("Sources/MyStudioCore")
            let btnAtomFile = coreSrcDir.appendingPathComponent("Blueprints/ButtonAtom.swift")
            XCTAssertTrue(fm.fileExists(atPath: btnAtomFile.path), "Scaffolded shared core referencing ButtonAtom.draw must include ButtonAtom.swift")
            var scaffoldCoreFiles: [String] = []
            if let enumerator = fm.enumerator(at: coreSrcDir, includingPropertiesForKeys: nil) {
                for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
                    scaffoldCoreFiles.append(fileURL.path)
                }
            }
            XCTAssertGreaterThanOrEqual(scaffoldCoreFiles.count, 3)
            for ver in ["5", "6"] {
                let (st, err) = runTypecheck(scaffoldCoreFiles, ver)
                XCTAssertEqual(st, 0, "Scaffolded MyStudioCore failed Swift \(ver) standalone compile:\n\(err)")
            }

            // Emit MyStudioCore.swiftmodule and typecheck the generated macOS host target (`Sources/MyStudio`)
            // against ZeroKitCore + ZeroKitUI + ZeroKitMac + ZeroKitAutomation + MyStudioCore to catch cross-module ambiguities!
            let hostModDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("zerokit-host-mods-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: hostModDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: hostModDir) }
            for item in try fm.contentsOfDirectory(at: moduleSearchDir, includingPropertiesForKeys: nil) {
                let name = item.lastPathComponent
                if (name.hasPrefix("ZeroKitCore.") || name.hasPrefix("ZeroKitUI.") || name.hasPrefix("ZeroKitMac.") || name.hasPrefix("ZeroKitAutomation."))
                    && !name.hasSuffix(".o") && !name.hasSuffix(".a") {
                    try fm.createSymbolicLink(at: hostModDir.appendingPathComponent(name), withDestinationURL: item)
                }
            }
            let emitCore = Process()
            emitCore.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            emitCore.arguments = [
                "swiftc", "-emit-module", "-module-name", "MyStudioCore",
                "-swift-version", "6", "-I", hostModDir.path,
                "-emit-module-path", hostModDir.appendingPathComponent("MyStudioCore.swiftmodule").path
            ] + scaffoldCoreFiles
            let emitPipe = Pipe()
            emitCore.standardError = emitPipe
            try emitCore.run()
            let emitErr = String(data: emitPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            emitCore.waitUntilExit()
            XCTAssertEqual(emitCore.terminationStatus, 0, "Failed to emit MyStudioCore.swiftmodule:\n\(emitErr)")

            let macHostDir = scaffoldDir.appendingPathComponent("Sources/MyStudio")
            var macHostFiles: [String] = []
            if let enumerator = fm.enumerator(at: macHostDir, includingPropertiesForKeys: nil) {
                for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
                    macHostFiles.append(fileURL.path)
                }
            }
            XCTAssertFalse(macHostFiles.isEmpty)
            let checkMacHost = Process()
            checkMacHost.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            checkMacHost.arguments = [
                "swiftc", "-typecheck", "-parse-as-library", "-module-name", "MyStudio",
                "-swift-version", "6", "-I", hostModDir.path
            ] + macHostFiles
            let macHostPipe = Pipe()
            checkMacHost.standardError = macHostPipe
            try checkMacHost.run()
            let macHostErr = String(data: macHostPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            checkMacHost.waitUntilExit()
            XCTAssertEqual(checkMacHost.terminationStatus, 0, "Generated macOS host MyStudio failed typecheck against MyStudioCore + ZeroKitUI:\n\(macHostErr)")

            // Generated iOS hosts must forward hardware keys, or Escape can never cancel a live drag
            for (block, forward) in [
                ("settings", "settings.handleKeyDown(event)"),
                ("whiteboard", "canvas.handleKeyDown(event)"),
                ("components", "gallery.handleKeyDown(event, focusedID: canvasView?.focusedElementID)"),
                ("form-controls", "form.handleKeyDown(event, focusedID: canvasView?.focusedElementID)")
            ] {
                let dir = scaffoldDir.appendingPathComponent(block, isDirectory: true)
                let proc = Process()
                proc.executableURL = cliBin
                proc.arguments = ["init", "KeyApp", dir.path, "--block", block, "--platform", "ios", "--zeroKitPath", root.path]
                proc.standardOutput = FileHandle.nullDevice
                try proc.run()
                proc.waitUntilExit()
                XCTAssertEqual(proc.terminationStatus, 0, block)
                let host = (fm.enumerator(at: dir, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
                    .filter { $0.pathExtension == "swift" }
                    .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
                    .first { $0.contains("KeyAppIOSController: ZeroKitIOSPageController") }
                XCTAssertTrue(host?.contains(forward) == true, "\(block): iOS host drops hardware keys")
            }
        }

        // Verify Calendar36kLab.recordStressFrame never fabricates 0 ms GPU samples when GPU timing is nil
        let cal = Calendar36kLab()
        cal.startStressTest(now: 0)
        cal.recordStressFrame(cpuMs: 1.5, gpuMs: nil)
        cal.recordStressFrame(cpuMs: 2.0, gpuMs: 1.2)
        cal.stopStressTest()
        let summary = try XCTUnwrap(cal.lastStressSummary)
        XCTAssertEqual(summary.frames, 2)
        XCTAssertEqual(summary.gpuP50Ms, 1.2, accuracy: 0.001, "Missing GPU timing must not be recorded as 0 ms")
    }

    // 1b4. PR 1 Hardening Regressions: Terminal alt-screen resize + streaming UTF-8,
    //      LargeTextEditor IME cancellation, DiffViewer concurrent cache, CommandPalette/Combobox compact bounds & focus.
    @MainActor
    func testPR1BlockCrashDataLossAndOverlayHardening() throws {
        // 1. Terminal alternate-screen resize must resize savedPrimaryScreen and never OOB on exit
        let term = ZeroKitTerminalEmulator(cols: 20, rows: 4)
        term.feed("primary")
        term.feed("\u{1B}[?1049h") // enter alternate screen
        term.resize(cols: 40, rows: 8)
        term.feed("\u{1B}[?1049l") // exit alternate screen
        term.feed("\u{1B}[8;40H")  // move cursor to final cell (row 7, col 39)
        term.feed("Z")
        let snap = term.snapshot()
        XCTAssertEqual(snap.cols, 40)
        XCTAssertEqual(snap.rows, 8)
        XCTAssertEqual(snap.lines.count, 8)
        XCTAssertEqual(snap.lines[7].count, 40)
        XCTAssertEqual(snap.lines[7][39].char, "Z")

        // 2. Terminal streaming UTF-8 split byte-by-byte across Data chunks must decode cleanly (zero U+FFFD)
        let utf8Term = ZeroKitTerminalEmulator(cols: 40, rows: 4)
        let rawBytes = Array("café 🚀 日本".utf8)
        for byte in rawBytes {
            utf8Term.feed(Data([byte]))
        }
        let utf8Snap = utf8Term.snapshot()
        let renderedLine = utf8Snap.lines[0].map(\.char).joined().trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(renderedLine, "café 🚀 日本")

        // 2b. Terminal RFC 3629 restricted invalid prefixes flush U+FFFD immediately without waiting for more chunks,
        //     and flushPendingUTF8() flushes trailing truncated sequences at EOF.
        let invalidUtf8Term = ZeroKitTerminalEmulator(cols: 40, rows: 4)
        invalidUtf8Term.feed(Data([0xE0, 0x80])) // overlong 3-byte prefix
        invalidUtf8Term.feed(Data([0xED, 0xA0])) // UTF-16 surrogate half prefix
        invalidUtf8Term.feed(Data([0xF0, 0x80])) // overlong 4-byte prefix
        invalidUtf8Term.feed(Data([0xF4, 0x90])) // > U+10FFFF prefix
        let invalidLine = invalidUtf8Term.snapshot().lines[0].map(\.char).joined().trimmingCharacters(in: .whitespaces)
        XCTAssertFalse(invalidLine.isEmpty, "Already-invalid RFC 3629 UTF-8 prefixes must flush immediately")
        XCTAssertTrue(invalidLine.allSatisfy { $0 == "\u{FFFD}" })

        let eofTerm = ZeroKitTerminalEmulator(cols: 40, rows: 4)
        eofTerm.feed(Data([0xE2, 0x82])) // truncated €
        XCTAssertEqual(eofTerm.snapshot().lines[0].map(\.char).joined().trimmingCharacters(in: .whitespaces), "")
        eofTerm.flushPendingUTF8()
        XCTAssertEqual(eofTerm.snapshot().lines[0].map(\.char).joined().trimmingCharacters(in: .whitespaces), "\u{FFFD}")

        // 3. LargeTextEditor IME cancellation after destructive edit must NEVER lose document text
        let ed = LargeTextEditorBlueprint(initialText: "AB")
        ed.setSelection(utf16Range: 1..<1)
        ed.setMarkedText("x", selectedRangeRelative: 1..<1)
        XCTAssertEqual(ed.buffer.substring(utf16Range: 0..<ed.buffer.utf16Length), "AxB")
        ed.deleteBackward()
        XCTAssertEqual(ed.buffer.substring(utf16Range: 0..<ed.buffer.utf16Length), "AB")
        ed.discardMarkedText()
        XCTAssertEqual(ed.buffer.substring(utf16Range: 0..<ed.buffer.utf16Length), "AB", "discardMarkedText after deleteBackward must not erase surrounding text")

        // 3b. Selection-preserving IME commit for deleteForward & cutSelectedText, and redo preservation on IME cancel
        ed.setSelection(utf16Range: 1..<1)
        ed.setMarkedText("x", selectedRangeRelative: 0..<1)
        ed.deleteForward()
        XCTAssertEqual(ed.buffer.substring(utf16Range: 0..<ed.buffer.utf16Length), "AB", "deleteForward must delete the selected marked range rather than 'B'")

        ed.setSelection(utf16Range: 1..<1)
        ed.setMarkedText("x", selectedRangeRelative: 0..<1)
        let cut = ed.cutSelectedText()
        XCTAssertEqual(cut, "x", "cutSelectedText must return the selected marked text")
        XCTAssertEqual(ed.buffer.substring(utf16Range: 0..<ed.buffer.utf16Length), "AB")

        // Create redo history, then start & cancel IME -> redo stack must survive intact
        ed.setSelection(utf16Range: 2..<2)
        ed.insertText("C")
        XCTAssertTrue(ed.undo())
        XCTAssertTrue(ed.buffer.canRedo)
        ed.setSelection(utf16Range: 1..<1)
        ed.setMarkedText("z", selectedRangeRelative: 1..<1)
        ed.discardMarkedText()
        XCTAssertEqual(ed.buffer.substring(utf16Range: 0..<ed.buffer.utf16Length), "AB")
        XCTAssertTrue(ed.buffer.canRedo, "Starting and cancelling IME composition must preserve existing redo stack")

        // Also verify undo() during active IME cleanly reverts composition to "AB"
        ed.setSelection(utf16Range: 1..<1)
        ed.setMarkedText("y", selectedRangeRelative: 1..<1)
        XCTAssertTrue(ed.undo())
        XCTAssertEqual(ed.buffer.substring(utf16Range: 0..<ed.buffer.utf16Length), "AB")
        XCTAssertFalse(ed.hasMarkedText)

        // 4. DiffSyntaxHighlighter concurrent tokenization via synchronized store
        let group = DispatchGroup()
        for idx in 0..<8 {
            group.enter()
            DispatchQueue.global().async {
                for n in 0..<40 {
                    let spans = DiffSyntaxHighlighter.tokenize(line: "let value\(idx)_\(n) = \"hello\" // note", fileExtension: "swift")
                    XCTAssertFalse(spans.isEmpty)
                }
                group.leave()
            }
        }
        group.wait()

        // 5. CommandPalette pointer activation restores saved focus ID (matching keyboard Return)
        let palette = CommandPalette(commands: (0..<12).map {
            CommandPalette.Command(id: "cmd_\($0)", title: "Command \($0)", shortcut: "⌘\($0)")
        })
        var restoredFocusID: String?
        var executedID: String?
        palette.onRestoreFocus = { restoredFocusID = $0 }
        palette.onExecute = { executedID = $0.id }
        palette.togglePalette(savedFocusID: "editor_main")
        XCTAssertTrue(palette.handleAction(id: "palette.cmd_3"))
        XCTAssertEqual(executedID, "cmd_3")
        XCTAssertEqual(restoredFocusID, "editor_main", "Pointer activation in CommandPalette must restore saved focus")

        // 6. CommandPalette & ComboboxAtom compact viewport height clamps rows inside viewport bounds
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let compactVP = CGSize(width: 420, height: 180)
        palette.togglePalette()
        _ = palette.step(dt: 0.5)
        let ctx = RenderContext(atlas: comp.atlas)
        ctx.beginFrame(viewportPt: compactVP, scale: 2.0, isLightMode: true)
        palette.draw(into: ctx, viewportPt: compactVP, hoveredID: nil)
        let palScene = ctx.finishScene()
        let palHits = palScene.hitRegions.filter { $0.id.hasPrefix("palette.") }
        XCTAssertFalse(palHits.isEmpty)
        for hit in palHits {
            XCTAssertLessThanOrEqual(hit.rectPt.maxY, compactVP.height, "CommandPalette row \(hit.id) overflowed compact viewport")
        }

        var overlays = OverlayManager()
        overlays.present(id: "combo", kind: .modal)
        _ = overlays.step(dt: 0.5)
        var combo = ComboboxBehavior(items: (0..<12).map { ComboboxAtom.Option(id: "opt_\($0)", title: "Option \($0)") }) { $0.title }
        combo.highlightedIndex = 6
        let ctx2 = RenderContext(atlas: comp.atlas)
        ctx2.beginFrame(viewportPt: compactVP, scale: 2.0, isLightMode: true)
        let geom: (CGRect, CGRect)? = ComboboxAtom.draw(into: ctx2, behavior: combo, overlays: &overlays, overlayID: "combo", viewportPt: compactVP)
        let comboScene = ctx2.finishScene()
        let panelRect = try XCTUnwrap(geom?.0)
        XCTAssertLessThanOrEqual(panelRect.maxY, compactVP.height, "ComboboxAtom panel must stay inside compact viewport")
        XCTAssertTrue(comboScene.hitRegions.contains(where: { $0.id == "combo.opt_6" }), "Highlighted row must scroll into compact visible slice")

        // 6b. Sweep EVERY integer height 78...160 (including the former 120-125pt transition) to guarantee
        //     zero dead zones where CommandPalette or ComboboxAtom drops to 0 visible rows; also verify
        //     ComboboxAtom IME marked-text underline stays inside inputRect at 2.0x Dynamic Type.
        for h in 78...160 {
            let vp = CGSize(width: 240, height: CGFloat(h))
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true)
            palette.draw(into: ctx, viewportPt: vp, hoveredID: nil)
            let s = ctx.finishScene()
            let hits = s.hitRegions.filter { $0.id.hasPrefix("palette.") }
            XCTAssertFalse(hits.isEmpty, "CommandPalette must expose >=1 row at height \(h)pt (no dead zone)")
            for hit in hits {
                XCTAssertLessThanOrEqual(hit.rectPt.maxX, vp.width)
                XCTAssertLessThanOrEqual(hit.rectPt.maxY, vp.height)
            }
        }
        let tinyVP = CGSize(width: 200, height: 90)
        ctx.beginFrame(viewportPt: tinyVP, scale: 2.0, isLightMode: true)
        palette.draw(into: ctx, viewportPt: tinyVP, hoveredID: nil)
        let tinyPalScene = ctx.finishScene()
        let tinyPalHits = tinyPalScene.hitRegions.filter { $0.id.hasPrefix("palette.") }
        XCTAssertFalse(tinyPalHits.isEmpty, "Compact 200×90 CommandPalette must expose at least one visible result row")
        if let palRect = palette.overlays.entry(id: "palette")?.contentRectPt {
            XCTAssertGreaterThanOrEqual(palRect.minX, 0)
            XCTAssertLessThanOrEqual(palRect.maxX, tinyVP.width)
            XCTAssertGreaterThanOrEqual(palRect.minY, 0)
            XCTAssertLessThanOrEqual(palRect.maxY, tinyVP.height)
        }
        for hit in tinyPalHits {
            XCTAssertLessThanOrEqual(hit.rectPt.maxX, tinyVP.width)
            XCTAssertLessThanOrEqual(hit.rectPt.maxY, tinyVP.height)
        }

        // ComboboxAtom IME marked-text underline at textScale = 2.0 stays inside inputRect
        var imeCombo = combo
        imeCombo.editor.setMarkedText("ni", selectedRangeRelative: 2..<2)
        ctx2.beginFrame(viewportPt: CGSize(width: 420, height: 260), scale: 2.0, isLightMode: true, textScale: 2.0)
        let imeGeom = ComboboxAtom.draw(into: ctx2, behavior: imeCombo, overlays: &overlays, overlayID: "combo", viewportPt: CGSize(width: 420, height: 260))
        let imeScene = ctx2.finishScene()
        let imeInputRect = try XCTUnwrap(imeGeom?.inputRectPt)
        let accentUnderlines = imeScene.layerUI[RenderLayer.overlay.rawValue].filter { abs($0.rect.w - 3.0) < 0.6 } // 1.5pt * 2x scale
        XCTAssertFalse(accentUnderlines.isEmpty, "ComboboxAtom must draw IME underline")
        for u in accentUnderlines {
            XCTAssertLessThanOrEqual(CGFloat(u.rect.y + u.rect.w) / 2.0, imeInputRect.maxY + 0.5, "IME underline must stay inside inputRect at 2.0x Dynamic Type")
        }

        // At 200×44 (no room for any result row), Return must NOT execute an invisible command
        executedID = nil
        let microVP = CGSize(width: 200, height: 44)
        ctx.beginFrame(viewportPt: microVP, scale: 2.0, isLightMode: true)
        palette.draw(into: ctx, viewportPt: microVP, hoveredID: nil)
        let microPalScene = ctx.finishScene()
        XCTAssertTrue(microPalScene.hitRegions.filter { $0.id.hasPrefix("palette.") }.isEmpty)
        XCTAssertFalse(palette.handleKeyDown(KeyEvent(keyCode: 36, characters: "\r", modifiers: [])), "Return must not execute an invisible command when 0 rows can fit")
        XCTAssertNil(executedID)

        // 6c. Dynamic Type textScale = 2.0 must keep fixed-grid LargeTextEditorBlueprint & TerminalBlueprint glyphs locked to cell metrics
        let dtEditor = LargeTextEditorBlueprint(initialText: "let alpha = 42\nlet beta = 99")
        let dtTerm = TerminalBlueprint()
        let dtVP = CGSize(width: 640, height: 360)
        ctx.beginFrame(viewportPt: dtVP, scale: 2.0, isLightMode: false, textScale: 1.0)
        dtEditor.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: dtVP))
        let edScene1x = ctx.finishScene()
        ctx.beginFrame(viewportPt: dtVP, scale: 2.0, isLightMode: false, textScale: 2.0)
        dtEditor.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: dtVP))
        let edScene2x = ctx.finishScene()
        let edGlyph1xMaxH = edScene1x.layerGlyphs[RenderLayer.baseChrome.rawValue].flatMap { $0 }.map(\.rect.w).max() ?? 0
        let edGlyph2xMaxH = edScene2x.layerGlyphs[RenderLayer.baseChrome.rawValue].flatMap { $0 }.map(\.rect.w).max() ?? 0
        XCTAssertEqual(edGlyph1xMaxH, edGlyph2xMaxH, accuracy: 1.0, "Fixed-grid LargeTextEditorBlueprint glyphs must not drift from caret/selection metrics under Dynamic Type 2.0x")

        // Warm up once so TerminalBlueprint settles its auto-fit cols/rows before comparing 1x vs 2x textScale
        ctx.beginFrame(viewportPt: dtVP, scale: 2.0, isLightMode: false, textScale: 1.0)
        dtTerm.draw(into: ctx, rect: CGRect(origin: .zero, size: dtVP), hoveredID: nil, focusedID: nil)
        _ = ctx.finishScene()

        ctx.beginFrame(viewportPt: dtVP, scale: 2.0, isLightMode: false, textScale: 1.0)
        dtTerm.draw(into: ctx, rect: CGRect(origin: .zero, size: dtVP), hoveredID: nil, focusedID: nil)
        let termScene1x = ctx.finishScene()
        ctx.beginFrame(viewportPt: dtVP, scale: 2.0, isLightMode: false, textScale: 2.0)
        dtTerm.draw(into: ctx, rect: CGRect(origin: .zero, size: dtVP), hoveredID: nil, focusedID: nil)
        let termScene2x = ctx.finishScene()
        let termGlyph1xMaxH = termScene1x.layerGlyphs[RenderLayer.baseChrome.rawValue].flatMap { $0 }.filter { $0.rect.y >= 110 }.map(\.rect.w).max() ?? 0
        let termGlyph2xMaxH = termScene2x.layerGlyphs[RenderLayer.baseChrome.rawValue].flatMap { $0 }.filter { $0.rect.y >= 110 }.map(\.rect.w).max() ?? 0
        XCTAssertGreaterThan(termGlyph1xMaxH, 5.0)
        XCTAssertEqual(termGlyph1xMaxH, termGlyph2xMaxH, accuracy: 1.0, "Fixed-grid TerminalBlueprint cell glyphs must not blow past cell dimensions under Dynamic Type 2.0x")

        ctx2.beginFrame(viewportPt: tinyVP, scale: 2.0, isLightMode: true)
        let tinyComboGeom = ComboboxAtom.draw(into: ctx2, behavior: combo, overlays: &overlays, overlayID: "combo", viewportPt: tinyVP)
        let tinyComboScene = ctx2.finishScene()
        let tinyPanelRect = try XCTUnwrap(tinyComboGeom?.panelRectPt)
        let tinyComboHits = tinyComboScene.hitRegions.filter { $0.id.hasPrefix("combo.") }
        XCTAssertFalse(tinyComboHits.isEmpty, "Compact 200×90 ComboboxAtom must expose at least one visible option row")
        XCTAssertGreaterThanOrEqual(tinyPanelRect.minX, 0)
        XCTAssertLessThanOrEqual(tinyPanelRect.maxX, tinyVP.width)
        XCTAssertGreaterThanOrEqual(tinyPanelRect.minY, 0)
        XCTAssertLessThanOrEqual(tinyPanelRect.maxY, tinyVP.height)
        for hit in tinyComboHits {
            XCTAssertLessThanOrEqual(hit.rectPt.maxX, tinyVP.width)
            XCTAssertLessThanOrEqual(hit.rectPt.maxY, tinyVP.height)
        }
    }

    // 1b5. PR 2 Engine-Room Metal Reliability:
    //      TexturePool suspension gate + upload failure backoff, Compositor wake-before-validate,
    //      concurrent double-checked PSO compile, and macOS controller-detach cleanup without idle spin.
    @MainActor
    func testPR2EngineRoomReliability() throws {
        let dev = try requireMetalDevice()

        // 1. Concurrent double-checked PSO compilation on fresh isolated pool
        let isoPool = try CompositorSharedResources.makeIsolated(for: dev)
        nonisolated(unsafe) let concurrentPool = isoPool
        let psoGroup = DispatchGroup()
        let psoLock = NSLock()
        var psoResults: [ObjectIdentifier] = []
        for _ in 0..<8 {
            psoGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                if let pso = concurrentPool.uiPipeline(for: .rgba16Float, vibrancy: .plusLighter) {
                    psoLock.lock()
                    psoResults.append(ObjectIdentifier(pso))
                    psoLock.unlock()
                }
                psoGroup.leave()
            }
        }
        psoGroup.wait()
        XCTAssertEqual(psoResults.count, 8, "All concurrent callers must receive compiled PSO")
        XCTAssertEqual(Set(psoResults).count, 1, "Double-checked locking must converge to a single cached PSO instance")

        // 1b. Default-format (.bgra8Unorm) concurrent PSO getters must also compile thread-safely without exclusive-access races
        var defaultPsoResults: [ObjectIdentifier] = []
        for _ in 0..<8 {
            psoGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                if let pso = concurrentPool.uiPipeline {
                    psoLock.lock()
                    defaultPsoResults.append(ObjectIdentifier(pso))
                    psoLock.unlock()
                }
                psoGroup.leave()
            }
        }
        psoGroup.wait()
        XCTAssertEqual(defaultPsoResults.count, 8)
        XCTAssertEqual(Set(defaultPsoResults).count, 1)

        // 1c. Lazily created sharedTexturePool() after suspendGPUWork() must inherit suspended state immediately
        let suspendedFirstPool = try CompositorSharedResources.makeIsolated(for: dev)
        suspendedFirstPool.suspendGPUWork()
        XCTAssertTrue(suspendedFirstPool.sharedTexturePool().isGPUWorkSuspended, "Lazily created TexturePool must inherit suspended GPU state")
        suspendedFirstPool.resumeGPUWork()
        XCTAssertFalse(suspendedFirstPool.sharedTexturePool().isGPUWorkSuspended)

        // 2. Compositor wake-before-validate rejects stale scene after idle + atlas generation bump
        let isoComp = try Compositor(resources: isoPool)
        let ctx = RenderContext(atlas: isoComp.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 240, height: 160), scale: 2.0, isLightMode: true)
        ctx.drawText("WakeCheck", xPt: 16, yPt: 16, role: .regular, sizePt: 14, ink: ctx.ink(.primary))
        let sceneBeforeIdle = ctx.finishScene()
        isoComp.enterIdleMemoryReclaim()
        // Encode directly without manual wake — must wake resources automatically and succeed while atlas gen matches
        let res = isoComp.encodeOffscreenTexture(scene: sceneBeforeIdle, widthPx: 120, heightPx: 80)
        XCTAssertNotNil(res, "Public encodeOffscreenTexture must wake idle compositor cleanly")
        XCTAssertFalse(isoPool.poolStats().isAtlasVolatile, "Shared atlas must be non-volatile after public encode wake")

        // 3. TexturePool suspension gate blocks synchronous & async submissions until resumed
        let pool = isoPool.sharedTexturePool(maxBudgetMB: 64)
        let cs = CGColorSpaceCreateDeviceRGB()
        var px: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255]
        let cgCtx = try XCTUnwrap(CGContext(
            data: &px, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let tinyImg = try XCTUnwrap(cgCtx.makeImage())

        isoPool.suspendGPUWork()
        XCTAssertTrue(pool.isGPUWorkSuspended)
        XCTAssertNil(pool.uploadCGImage(tinyImg, forKey: "suspended_sync"), "Sync upload must refuse Metal submission while suspended")
        // Compositor offscreen & snapshot paths must ALSO honor GPU suspension without leaking semaphore permits
        XCTAssertNil(isoComp.encodeOffscreenTexture(scene: sceneBeforeIdle, widthPx: 120, heightPx: 80), "encodeOffscreenTexture must refuse GPU submission while suspended")
        XCTAssertNil(isoComp.snapshotSceneTexture(from: sceneBeforeIdle), "snapshotSceneTexture(from:) must refuse GPU submission while suspended")
        XCTAssertThrowsError(try isoComp.encodeOffscreen(scene: sceneBeforeIdle), "encodeOffscreen must refuse GPU submission while suspended")
        XCTAssertThrowsError(try isoComp.encodeOffscreenHalfFloat(scene: sceneBeforeIdle), "encodeOffscreenHalfFloat must refuse GPU submission while suspended")
        isoPool.resumeGPUWork()
        XCTAssertFalse(pool.isGPUWorkSuspended)
        XCTAssertNotNil(isoComp.encodeOffscreenTexture(scene: sceneBeforeIdle, widthPx: 120, heightPx: 80), "encodeOffscreenTexture must recover cleanly after resumeGPUWork()")
        let uploaded = pool.uploadCGImage(tinyImg, forKey: "resumed_sync")
        XCTAssertNotNil(uploaded, "Sync upload must succeed after resumeGPUWork()")

        // 3b. requestCGImage honors recent-failure backoff, and updateCGImage clears stale failure backoff
        let failExpectation = expectation(description: "Missing file request enters failure backoff")
        var recoveryExpectation: XCTestExpectation? = nil
        pool.onTextureReady = { key in
            if key == "backoff_key" {
                if let rec = recoveryExpectation {
                    recoveryExpectation = nil
                    rec.fulfill()
                } else {
                    failExpectation.fulfill()
                }
            }
        }
        pool.requestFile(key: "backoff_key", url: URL(fileURLWithPath: "/nonexistent/zerokit_missing_\(UUID().uuidString).png"))
        wait(for: [failExpectation], timeout: 3.0)
        XCTAssertTrue(pool.isRecentlyFailed(for: "backoff_key"))
        pool.requestCGImage(key: "backoff_key", cgImage: tinyImg)
        XCTAssertFalse(pool.isLoading(for: "backoff_key"), "requestCGImage must honor recent-failure backoff instead of re-entering work every frame")
        let recExp = expectation(description: "updateCGImage clears backoff and uploads texture")
        recoveryExpectation = recExp
        pool.updateCGImage(key: "backoff_key", cgImage: tinyImg)
        XCTAssertFalse(pool.isRecentlyFailed(for: "backoff_key"), "updateCGImage must clear stale failure backoff")
        wait(for: [recExp], timeout: 3.0)
        XCTAssertNotNil(pool.entry(for: "backoff_key"))

        // 4. macOS ZeroKitCanvasView controller detachment + GPU retry cap reset ONLY on confirmed completion
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 320, height: 200), sharedPool: isoPool)
        final class MinimalSceneCtrl: ZeroKitSceneController {
            var pointerDownCount = 0
            var cancelCount = 0
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, input: ZeroKitFrameInput) {
                ctx.addRect(CGRect(x: 10, y: 10, width: 60, height: 30), fill: SIMD4(0.2, 0.4, 0.8, 1))
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
                pointerDownCount += 1
                return true
            }
            func handlePointerUp(pointPt: CGPoint, cancelled: Bool) {
                if cancelled { cancelCount += 1 }
            }
        }
        let sc = MinimalSceneCtrl()
        canvas.setSceneController(sc)
        XCTAssertNotNil(canvas.controller)
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        XCTAssertNotNil(canvas.lastScene)
        // Start an active pointer drag BEFORE GPU retries exhaust, and verify GPU-failure suspension cancels it cleanly
        if let downEvt = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: CGPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ) {
            canvas.mouseDown(with: downEvt)
            XCTAssertEqual(sc.pointerDownCount, 1)
        }
        let curSubID = canvas.compositor.lastMetrics.submissionID
        for _ in 0..<5 {
            canvas.compositor.onCommandBufferError?(curSubID, nil)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(canvas.consecutiveCommandBufferErrors, 3, "GPU retry counter must saturate at 3 errors and never reset before completion")
        XCTAssertNil(canvas.lastScene, "Exhausted unrecoverable GPU failure with no prior completed scene must clear lastScene so invisible controls cannot receive clicks")
        XCTAssertEqual(sc.cancelCount, 1, "Entering GPU-failure suspension must cancel any in-flight drag gesture")
        if let syntheticMouse = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: CGPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1
        ) {
            canvas.mouseDown(with: syntheticMouse)
            XCTAssertEqual(sc.pointerDownCount, 1, "Raw pointer events must be blocked while interaction is suspended after exhausted GPU failure")
        }
        canvas.compositor.onLiveSubmissionCompleted?(curSubID &+ 1)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(canvas.consecutiveCommandBufferErrors, 0, "Confirmed GPU completion must reset consecutiveCommandBufferErrors")
        // Verify interaction resumes cleanly after GPU recovery
        if let recoverMouse = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: CGPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 1
        ) {
            canvas.mouseDown(with: recoverMouse)
            XCTAssertEqual(sc.pointerDownCount, 2, "Pointer interaction must resume cleanly after GPU recovery")
        }
        // Verify active IME composition is cancelled cleanly on GPU suspension and unmarkText() cannot commit while suspended
        final class IMESceneCtrl: ZeroKitPageController {
            var editor = TextEditorState(text: "Hello")
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {}
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            func readActiveTextEditor() -> TextEditorState? { editor }
            func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { mutate(&editor) }
        }
        let imeCtrl = IMESceneCtrl()
        imeCtrl.editor.setSelection(utf16Range: 0..<5)
        imeCtrl.editor.setMarkedText("ni", selectedRangeRelative: 2..<2)
        XCTAssertEqual(imeCtrl.editor.text, "ni")
        canvas.controller = imeCtrl
        let imeSubID = canvas.compositor.lastMetrics.submissionID
        for _ in 0..<5 {
            canvas.compositor.onCommandBufferError?(imeSubID, nil)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertFalse(imeCtrl.editor.hasMarkedText, "Entering GPU suspension must cancel active IME composition")
        XCTAssertEqual(imeCtrl.editor.text, "Hello", "Cancelling IME on GPU suspension must restore original replaced text instead of committing provisional text")
        canvas.unmarkText()
        XCTAssertEqual(imeCtrl.editor.text, "Hello")
        canvas.compositor.onLiveSubmissionCompleted?(imeSubID &+ 1)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        canvas.setSceneController(nil)
        XCTAssertNil(canvas.controller, "Detaching scene controller must clear controller cleanly")
    }

    // 1c. Custom Metal render-pass hooks: exact deterministic order on BOTH multi-pass AND single-pass paths
    //     backdrop + layers 0...2 -> preGlass -> (blur pyramid + blit) -> cutouts + layers 3...4 -> postGlass -> layer 5 (.overlay) -> overlay
    func testCompositorRenderHooksPreGlassPostGlassAndOverlay() throws {
        let dev = try requireMetalDevice()
        CompositorSharedResources.registerShaderOverride(nil)
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 240, height: 160)

        func clearTexture(_ tex: MTLTexture, in cmdBuf: MTLCommandBuffer, r: Double, g: Double, b: Double, a: Double = 1.0) -> Int {
            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = tex
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].clearColor = MTLClearColor(red: r, green: g, blue: b, alpha: a)
            rpd.colorAttachments[0].storeAction = .store
            guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) else { return 0 }
            enc.endEncoding()
            return 1
        }

        // --- A. Multi-pass (needsBlurPyramid == true): preGlass refracted by Liquid Glass ---
        var order: [String] = []
        var sawSceneTexInPreGlass = false
        var sawMipInPostGlass = false
        var sawMipInOverlay = false
        comp.renderHooks = CompositorRenderHooks(
            preGlass: { pass in
                order.append("preGlass")
                sawSceneTexInPreGlass = (pass.sceneTexture != nil && pass.glassMipTexture == nil)
                guard let tex = pass.sceneTexture else { return 0 }
                return clearTexture(tex, in: pass.commandBuffer, r: 0.92, g: 0.52, b: 0.14)
            },
            postGlass: { pass in
                order.append("postGlass")
                sawMipInPostGlass = (pass.glassMipTexture != nil)
                return 0
            },
            overlay: { pass in
                order.append("overlay")
                sawMipInOverlay = (pass.glassMipTexture != nil)
                return 0
            }
        )
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        ctx.addLiquidGlass(CGRect(x: 40, y: 30, width: 160, height: 100), radiusPt: 20, layer: .glassChrome)
        let (imgMulti, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        XCTAssertEqual(order, ["preGlass", "postGlass", "overlay"])
        XCTAssertTrue(sawSceneTexInPreGlass, "preGlass must receive sceneTexture before blur pyramid")
        XCTAssertTrue(sawMipInPostGlass, "postGlass must receive populated glassMipTexture")
        XCTAssertTrue(sawMipInOverlay, "overlay must receive populated glassMipTexture")
        let pxMulti = extractRGBA(imgMulti)
        let midOff = ((imgMulti.height / 2) * imgMulti.width + (imgMulti.width / 2)) * 4
        XCTAssertGreaterThan(Int(pxMulti[midOff]), Int(pxMulti[midOff + 2]) + 25, "Liquid Glass must refract/blur custom preGlass Metal output")

        // --- B. Multi-pass postGlass sits strictly AFTER layer 3 (.glassChrome) and BEFORE layer 5 (.overlay) ---
        comp.renderHooks = CompositorRenderHooks(
            postGlass: { pass in
                // Clear targetTexture to solid magenta AFTER layer 3 glassChrome and BEFORE layer 5 overlay
                clearTexture(pass.targetTexture, in: pass.commandBuffer, r: 0.85, g: 0.10, b: 0.85, a: 1.0)
            }
        )
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        ctx.addLiquidGlass(CGRect(x: 20, y: 20, width: 80, height: 80), radiusPt: 12, layer: .glassChrome)
        // Layer 5 overlay rect in right half must sit ON TOP of postGlass magenta!
        ctx.addRect(CGRect(x: 140, y: 40, width: 80, height: 80), fill: SIMD4(0.10, 0.90, 0.25, 1.0), layer: .overlay)
        let (imgMultiPost, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let pxMultiPost = extractRGBA(imgMultiPost)
        // Left side (x=60pt -> 120px, y=60pt -> 120px) had layer 3 glass -> overwritten by postGlass magenta!
        let leftOff = (120 * imgMultiPost.width + 120) * 4
        XCTAssertGreaterThan(Int(pxMultiPost[leftOff]), 180, "Multi-pass postGlass must draw AFTER layer 3 (.glassChrome)")
        XCTAssertLessThan(Int(pxMultiPost[leftOff + 1]), 60, "Multi-pass postGlass magenta must overwrite layer 3 (.glassChrome)")
        // Right side (x=180pt -> 360px, y=80pt -> 160px) has layer 5 overlay -> sits ON TOP of postGlass!
        let rightOff = (160 * imgMultiPost.width + 360) * 4
        XCTAssertGreaterThan(Int(pxMultiPost[rightOff + 1]), 190, "Layer 5 (.overlay) must draw AFTER multi-pass postGlass")

        // --- C. Single-pass (needsBlurPyramid == false): cutouts & layers 3...4 run BEFORE postGlass; layer 5 runs AFTER postGlass; overlay runs LAST ---
        order.removeAll()
        comp.renderHooks = CompositorRenderHooks(
            preGlass: { pass in
                order.append("preGlass")
                XCTAssertNil(pass.sceneTexture)
                XCTAssertNil(pass.glassMipTexture)
                return clearTexture(pass.targetTexture, in: pass.commandBuffer, r: 0.90, g: 0.20, b: 0.10, a: 1.0)
            },
            postGlass: { pass in
                order.append("postGlass")
                // Clear to opaque blue AFTER cutout + layer 3: if cutout ran after postGlass, alpha would be punched to 0!
                return clearTexture(pass.targetTexture, in: pass.commandBuffer, r: 0.10, g: 0.25, b: 0.92, a: 1.0)
            },
            overlay: { pass in
                order.append("overlay")
                return 0
            }
        )
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        ctx.addAlphaCutout(CGRect(x: 20, y: 20, width: 80, height: 80), radiusPt: 10)
        ctx.addRect(CGRect(x: 20, y: 20, width: 80, height: 80), fill: SIMD4(0.95, 0.95, 0.10, 1.0), layer: .glassChrome)
        ctx.addRect(CGRect(x: 140, y: 40, width: 80, height: 80), fill: SIMD4(0.10, 0.92, 0.25, 1.0), layer: .overlay)
        let singleScene = ctx.finishScene()
        XCTAssertFalse(singleScene.needsBlurPyramid, "Test scene must exercise the single-pass path")
        let (imgSingle, _) = try comp.encodeOffscreen(scene: singleScene)
        XCTAssertEqual(order, ["preGlass", "postGlass", "overlay"])
        let pxSingle = extractRGBA(imgSingle)
        // Left region (x=60pt -> 120px, y=60pt -> 120px): cutout + layer 3 ran BEFORE postGlass -> must be opaque postGlass blue (NOT alpha=0 or yellow)!
        let sLeft = (120 * imgSingle.width + 120) * 4
        XCTAssertGreaterThan(Int(pxSingle[sLeft + 3]), 240, "Single-pass cutout must run BEFORE postGlass (must not erase postGlass)")
        XCTAssertGreaterThan(Int(pxSingle[sLeft + 2]), 200, "Single-pass postGlass must run AFTER layer 3 (.glassChrome)")
        XCTAssertLessThan(Int(pxSingle[sLeft]), 60, "Single-pass postGlass blue must overwrite layer 3 yellow")
        // Right region (x=180pt -> 360px, y=80pt -> 160px): layer 5 (.overlay) runs AFTER postGlass -> must be green!
        let sRight = (160 * imgSingle.width + 360) * 4
        XCTAssertGreaterThan(Int(pxSingle[sRight + 1]), 190, "Layer 5 (.overlay) must run AFTER single-pass postGlass")

        // --- D. Overlay hook runs strictly AFTER layer 5 (.overlay) on single-pass ---
        comp.renderHooks = CompositorRenderHooks(
            overlay: { pass in
                clearTexture(pass.targetTexture, in: pass.commandBuffer, r: 0.96, g: 0.82, b: 0.12, a: 1.0)
            }
        )
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        ctx.addRect(CGRect(x: 140, y: 40, width: 80, height: 80), fill: SIMD4(0.10, 0.10, 0.90, 1.0), layer: .overlay)
        let (imgSingleOv, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let pxSingleOv = extractRGBA(imgSingleOv)
        let ovOff = (160 * imgSingleOv.width + 360) * 4
        XCTAssertGreaterThan(Int(pxSingleOv[ovOff]), 210, "overlay hook must draw strictly AFTER layer 5 (.overlay)")
        XCTAssertGreaterThan(Int(pxSingleOv[ovOff + 1]), 180, "overlay hook gold must overwrite layer 5 blue")
    }

    // 2. 1:1 Apple Liquid Glass Dark & Light optical parity
    func testMultiPassLiquidGlassOffscreenRenderAndDarkLightLuminance() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 480, height: 320)

        func avgCenterLuma(isLight: Bool) throws -> Double {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0.5)
            ctx.backdrop.style = .vividPrism
            ctx.addLiquidGlass(CGRect(x: 120, y: 90, width: 240, height: 140), radiusPt: 24, layer: .glassChrome)
            let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
            let px = extractRGBA(img)
            var sum = 0.0, count = 0.0
            for y in 260..<380 {
                for x in 360..<600 {
                    let off = (y * img.width + x) * 4
                    let luma = 0.2126 * Double(px[off]) + 0.7152 * Double(px[off + 1]) + 0.0722 * Double(px[off + 2])
                    sum += luma
                    count += 1
                }
            }
            return sum / max(1, count)
        }

        let darkLuma = try avgCenterLuma(isLight: false)
        let lightLuma = try avgCenterLuma(isLight: true)
        XCTAssertGreaterThan(darkLuma, 15.0, "Dark Liquid Glass should refract vibrant backdrop")
        XCTAssertGreaterThan(lightLuma, darkLuma + 45.0, "Light Liquid Glass FaceColorMatrix should be substantially brighter than Dark")
    }

    // 3. Homogeneous 3D perspective card zero-bend collinearity (< 0.75px max deviation)
    func test3DCardPerspectiveCorrectZeroBendCollinearity() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)

        // Create a crisp vertical white-stripe RGBA texture to measure straightness under 3D tilt
        let texW = 256, texH = 256
        var texBytes = [UInt8](repeating: 0, count: texW * texH * 4)
        for y in 0..<texH {
            for x in 0..<texW {
                let off = (y * texW + x) * 4
                let isWhite = x >= 120 && x <= 136
                texBytes[off] = isWhite ? 255 : 20
                texBytes[off + 1] = isWhite ? 255 : 20
                texBytes[off + 2] = isWhite ? 255 : 20
                texBytes[off + 3] = 255
            }
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: texW, height: texH, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        let stripeTex = dev.makeTexture(descriptor: desc)!
        stripeTex.replace(region: MTLRegionMake2D(0, 0, texW, texH), mipmapLevel: 0, withBytes: texBytes, bytesPerRow: texW * 4)

        let vp = CGSize(width: 400, height: 320)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        ctx.addCard(
            CGRect(x: 80, y: 50, width: 240, height: 220),
            radiusPt: 16,
            hoverAmount: 1.0,
            tiltNorm: SIMD2<Float>(0.9, -0.85),
            maxTiltRad: 0.16,
            liftScale: 1.04,
            shadowStrength: 0,
            rgbaTexture: stripeTex,
            layer: .cards
        )
        let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let px = extractRGBA(img)

        var centers: [(Double, Double)] = []
        for y in stride(from: 180, to: 460, by: 8) {
            var sumX = 0.0, cnt = 0.0
            for x in 200..<600 {
                let off = (y * img.width + x) * 4
                if px[off] > 200 {
                    sumX += Double(x)
                    cnt += 1
                }
            }
            if cnt > 4 { centers.append((Double(y), sumX / cnt)) }
        }
        XCTAssertGreaterThan(centers.count, 15)
        let p0 = centers.first!, p1 = centers.last!
        var maxDev = 0.0
        for (y, x) in centers {
            let t = (y - p0.0) / max(1.0, p1.0 - p0.0)
            let expectedX = p0.1 + t * (p1.1 - p0.1)
            maxDev = max(maxDev, abs(x - expectedX))
        }
        XCTAssertLessThan(maxDev, 0.75, "Tilted 3D card must keep straight lines collinear (zero affine diagonal crease); got \(maxDev)px")
    }

    // 4. Zero-copy biplanar YCbCr 420v hardware video rendering
    func testZeroCopyBiplanar420vVideoTextureRendering() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let video = VideoTextureProvider(device: dev)
        let pb = try XCTUnwrap(ShowcaseVideoFixture.makeProcedural420vBuffer(width: 256, height: 144, phase: 1.25))
        let frame = try XCTUnwrap(video.textures(from: pb))

        let ctx = RenderContext(atlas: comp.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 320, height: 200), scale: 2.0, isLightMode: false, time: 0)
        ctx.addCard(CGRect(x: 20, y: 20, width: 280, height: 160), radiusPt: 14, videoFrame: frame, layer: .cards)
        let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let px = extractRGBA(img)
        var nonDarkCount = 0
        for i in stride(from: 0, to: px.count, by: 16) {
            if Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2]) > 140 {
                nonDarkCount += 1
            }
        }
        XCTAssertGreaterThan(nonDarkCount, 1000, "420v biplanar YCbCr video frame must render vibrant Display P3 pixels")
    }

    // 5. 256px-bucketed targets: zero VRAM reallocations during rapid drag-resize inside a bucket
    func test256pxBucketedTargetsZeroReallocDuringRapidResize() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)

        // All sizes strictly inside the (1280 x 1024) 256px bucket (1040..1216px x 780..890px)
        for step in 0..<12 {
            let vp = CGSize(width: CGFloat(520 + step * 8), height: CGFloat(390 + step * 5))
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
            ctx.addLiquidGlass(CGRect(x: 20, y: 20, width: 180, height: 40), radiusPt: 20, layer: .glassChrome)
            _ = try comp.encodeOffscreen(scene: ctx.finishScene())
        }
        XCTAssertEqual(comp.targetAllocationCount, 1, "Rapid resizes inside one 256px bucket must allocate offscreen targets only once")
    }

    // 6. Post-burst ring buffer hysteresis shrinking
    func testPostBurstRingBufferHysteresisShrink() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 400, height: 300)

        // Trigger UI buffer growth past initial 512 instances
        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false, time: 0)
        for i in 0..<1400 {
            ctx.addRect(CGRect(x: CGFloat(i % 40) * 8, y: CGFloat(i / 40) * 8, width: 6, height: 6), fill: SIMD4(1, 1, 1, 0.4))
        }
        _ = try comp.encodeOffscreen(scene: ctx.finishScene())
        let peakBytes = comp.totalRingBufferBytes

        // 60 calm frames across 3 ring slots (> 16 low-usage streak per slot)
        for _ in 0..<60 {
            ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false, time: 0)
            ctx.addRect(CGRect(x: 10, y: 10, width: 20, height: 20), fill: SIMD4(1, 1, 1, 1))
            _ = try comp.encodeOffscreen(scene: ctx.finishScene())
        }
        XCTAssertLessThan(comp.totalRingBufferBytes, peakBytes, "Ring buffers should shrink after sustained calm frames")
    }

    // 7. Multilingual GlyphAtlas + SF Symbols + zero resets
    func testMultilingualGlyphAtlasAndSFSymbolsAndZeroResets() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let samples = [
            "ZeroKit 120Hz Metal UI",
            "Ångström Örebro Älvsjö",
            "日本語のテキスト描画",
            "直接使用 Metal 渲染",
            "واجهة مستخدم سريعة",
            "Emoji 🚀 🫧 🎨 ⚡️"
        ]
        for s in samples {
            let line = atlas.shapeLine(text: s, role: .regular, sizePt: 14, scale: 2.0)
            XCTAssertFalse(line.glyphs.isEmpty, "Failed to shape '\(s)'")
            XCTAssertGreaterThan(line.widthPt, 10)
        }
        let sym = atlas.symbolEntry(name: "sparkles", pointSize: 16, role: .semibold, scale: 2.0)
        XCTAssertNotNil(sym, "SF Symbol rasterizer should populate atlas entry")
        XCTAssertEqual(atlas.resetCount, 0)
    }

    // 8. FlexLayout + O(log N) 10,000-row VirtualListLayout
    func testFlexLayoutAndVirtualList10kLogarithmicCulling() {
        let box = LayoutBox(
            id: "root",
            axis: .horizontal,
            gap: 10,
            padding: .all(10),
            children: [
                LayoutBox(id: "left", width: 200),
                LayoutBox(id: "right", flexGrow: 1)
            ]
        )
        let res = FlexLayout.compute(box, in: CGRect(x: 0, y: 0, width: 1000, height: 500))
        XCTAssertEqual(res.rect("left")?.width ?? 0, 200, accuracy: 0.5)
        XCTAssertEqual(res.rect("right")?.width ?? 0, 770, accuracy: 0.5)

        var vl = VirtualListLayout()
        vl.rebuild(heights: (0..<10_000).map { $0 % 3 == 0 ? 110 : 72 }, spacing: 8)
        let midY = vl.topY(for: 5000)
        let vis = vl.visibleRange(scrollOffsetY: midY, viewportHeight: 700, overscan: 80)
        XCTAssertTrue(vis.contains(5000))
        XCTAssertLessThan(vis.count, 20, "10,000-row virtualizer should cull to only ~10-15 visible rows")
    }

    // 9. Spring velocity preservation & scroll rubber-banding
    func testSpringVelocityPreservationAndScrollRubberBand() {
        var s = Spring1D.apple(response: 0.30, dampingFraction: 0.85, initial: 0)
        s.animate(to: 1.0)
        for _ in 0..<15 { _ = s.step(dt: 1.0 / 120.0) }
        let velBeforeReverse = s.velocity
        XCTAssertGreaterThan(velBeforeReverse, 0.5)
        s.animate(to: 0.0)
        XCTAssertEqual(s.velocity, velBeforeReverse, accuracy: 1e-4, "Interrupting a spring mid-flight must preserve velocity")

        var scroll = ScrollAxisState()
        scroll.updateExtents(content: 2000, viewport: 600)
        scroll.applyDelta(-120, isPreciseTrackpad: true, isGestureBegan: true, isGestureEnded: false)
        XCTAssertLessThan(scroll.offset, 0, "Overscrolling past top should rubber-band smoothly")
        scroll.endGesture()
        for _ in 0..<120 { _ = scroll.step(dt: 1.0 / 120.0) }
        XCTAssertEqual(scroll.offset, 0, accuracy: 0.5, "Rubber-band should settle back cleanly to 0")
    }

    // 10. Pure-Metal TextEditorState: CJK IME clauses, dead-key cancel, undo/redo, kill-ring
    func testTextEditorUTF16CJKIMECancelUndoRedoAndKillRing() {
        var ed = TextEditorState(text: "Hello world")
        ed.perform(.moveWordLeft)
        XCTAssertEqual(ed.caretUTF16, 6)

        // CJK IME composition & dead-key cancel restores original text intact
        ed.setMarkedText("にほんご", selectedRangeRelative: 0..<4, clauses: [MarkedClauseSpan(relativeUTF16Range: 0..<4, isActive: true)])
        XCTAssertTrue(ed.hasMarkedText)
        XCTAssertEqual(ed.text, "Hello にほんごworld")
        ed.setMarkedText("", selectedRangeRelative: 0..<0)
        XCTAssertFalse(ed.hasMarkedText)
        XCTAssertEqual(ed.text, "Hello world", "Cancelling IME composition must restore pre-composition text")

        // Commit Japanese + Emoji + Undo/Redo + Emacs kill-ring
        ed.insertText("🚀 ")
        XCTAssertEqual(ed.text, "Hello 🚀 world")
        XCTAssertTrue(ed.undo())
        XCTAssertEqual(ed.text, "Hello world")
        XCTAssertTrue(ed.redo())
        XCTAssertEqual(ed.text, "Hello 🚀 world")

        ed.perform(.deleteToEndOfLine)
        XCTAssertEqual(ed.text, "Hello 🚀 ")
        ed.perform(.yank)
        XCTAssertEqual(ed.text, "Hello 🚀 world")
    }

    // 11. ZeroKitCanvasView synchronous live-resize lock & lazy Accessibility projection
    @MainActor
    func testCanvasViewSynchronousLiveResizeLockAndAXProjection() throws {
        final class MiniController: ZeroKitPageController {
            var pressedID: String?
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ButtonAtom.draw(into: ctx, id: "btn_test", title: "Click Me", variant: .primary, rectPt: CGRect(x: 20, y: 20, width: 120, height: 34))
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                pressedID = id
            }
        }

        let dev = try requireMetalDevice()
        let win = ZeroKitWindow(contentRect: NSRect(x: 40, y: 40, width: 640, height: 420), title: "Test")
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 640, height: 420), device: dev)
        let ctrl = MiniController()
        canvas.controller = ctrl
        win.contentView = canvas

        // Simulate live resize
        canvas.setFrameSize(NSSize(width: 680, height: 440))
        canvas.setFrameSize(NSSize(width: 720, height: 460))
        XCTAssertGreaterThanOrEqual(canvas.synchronousResizeFrames, 2)
        XCTAssertEqual(canvas.subviews.count, 0, "ZeroKitCanvasView must host 0 AppKit child widgets")
        XCTAssertEqual(canvas.axBridge.axBuildCount, 0, "AX bridge must stay strictly lazy (0 builds before query)")

        let axChildren = try XCTUnwrap(canvas.accessibilityChildren() as? [ZeroKitAXElement])
        XCTAssertEqual(canvas.axBridge.axBuildCount, 1)
        let btn = try XCTUnwrap(axChildren.first { $0.regionID == "btn_test" })
        XCTAssertEqual(btn.accessibilityRole(), .button)
        XCTAssertTrue(btn.accessibilityPerformPress())
        XCTAssertEqual(ctrl.pressedID, "btn_test")
    }

    // 12. 2560x1600 Retina multi-pass GPU performance budget & deterministic Agent JSON snapshot
    func testAgentHeadlessSnapshotDeterminismAnd2560x1600PerformanceBudget() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 1280, height: 800)

        var gpuMs: [Double] = []
        var firstJSON = ""
        for i in 0..<22 {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.5)
            ctx.backdrop.style = .vividPrism
            for c in 0..<18 {
                let col = c % 6, row = c / 6
                let r = CGRect(x: 24 + CGFloat(col) * 204, y: 90 + CGFloat(row) * 220, width: 192, height: 200)
                ctx.addCard(r, radiusPt: 16, proceduralSeed: Float(c + 1) * 0.4, layer: .cards)
                ctx.drawText("Card #\(c + 1)", xPt: Float(r.minX + 12), yPt: Float(r.maxY - 28), role: .semibold, sizePt: 12, color: SIMD4(1, 1, 1, 0.95), layer: .cardOverlays)
            }
            ctx.addLiquidGlass(CGRect(x: 40, y: 16, width: 1200, height: 44), radiusPt: 22, layer: .glassChrome)
            ButtonAtom.draw(into: ctx, id: "snap_btn", title: "Agent Verified", variant: .glass, rectPt: CGRect(x: 540, y: 22, width: 200, height: 32), layer: .glassChrome)
            let scene = ctx.finishScene()
            if i == 0 {
                firstJSON = scene.dumpSceneJSON()
            } else if i == 1 {
                XCTAssertEqual(scene.dumpSceneJSON(), firstJSON, "Agent headless scene JSON must be 100% deterministic")
            }
            let (_, m) = try comp.encodeOffscreen(scene: scene)
            if i >= 2 && m.gpuTimingValid { gpuMs.append(m.gpuExecMs) }
        }
        guard !gpuMs.isEmpty else {
            XCTFail("Offscreen Metal GPU timestamps must be valid on Apple Silicon")
            return
        }
        let sorted = gpuMs.sorted()
        let p50 = sorted[sorted.count / 2]
        let budgetMs = (Self.ciTimeScale > 1.0 ? 12.0 : 6.0) * Self.ciTimeScale
        XCTAssertLessThan(p50, budgetMs, "2560x1600 multi-pass GPU p50 must comfortably beat 8.33ms 120Hz budget (CI paravirtualized GPU budget \(budgetMs)ms); got \(p50)ms")

        // Deterministic resource-count & isolated-pool teardown contracts (zero wall-clock jitter):
        let isoPool = try CompositorSharedResources.makeIsolated(for: dev)
        let isoComp = try Compositor(resources: isoPool)
        let isoCtx = RenderContext(atlas: isoComp.atlas)

        // Cold frame with scrollEdgePocket + glass strictly outside full 512px mip-5 support (y=400pt @ 2x = 800px > 176+512+48=736px): 1 blur pass
        isoCtx.beginFrame(viewportPt: CGSize(width: 640, height: 600), scale: 2.0, isLightMode: false, time: 0.2)
        isoCtx.setScrollEdgePocket(barHeightPt: 52, pocketExtentPt: 88, intensity: 1.0)
        isoCtx.drawText("Deterministic Budget Probe", xPt: 24, yPt: 200, role: .semibold, sizePt: 14, color: SIMD4(1, 1, 1, 1), layer: .baseChrome)
        isoCtx.addLiquidGlass(CGRect(x: 40, y: 400, width: 220, height: 54), radiusPt: 18, layer: .glassChrome)
        let coldScene = isoCtx.finishScene()
        let (_, mCold) = try isoComp.encodeOffscreen(scene: coldScene)
        XCTAssertGreaterThan(mCold.atlasUploads, 0, "Cold frame must record real glyph atlas uploads")
        XCTAssertEqual(mCold.blurPyramidPasses, 1, "Scroll pocket with glass outside 512px mip-5 support must run 1 blur pyramid")
        XCTAssertGreaterThan(mCold.offscreenAllocatedBytes, 0)

        // Re-encoding a retained scene incurs 0 glyph uploads
        let (_, mRetained) = try isoComp.encodeOffscreen(scene: coldScene)
        XCTAssertEqual(mRetained.atlasUploads, 0, "Re-encoding a retained scene must report 0 glyph uploads")

        // Warmed steady-state frame: 0 glyph uploads, identical drawCalls, 1 blur pass
        isoCtx.beginFrame(viewportPt: CGSize(width: 640, height: 600), scale: 2.0, isLightMode: false, time: 0.3)
        isoCtx.setScrollEdgePocket(barHeightPt: 52, pocketExtentPt: 88, intensity: 1.0)
        isoCtx.drawText("Deterministic Budget Probe", xPt: 24, yPt: 200, role: .semibold, sizePt: 14, color: SIMD4(1, 1, 1, 1), layer: .baseChrome)
        isoCtx.addLiquidGlass(CGRect(x: 40, y: 400, width: 220, height: 54), radiusPt: 18, layer: .glassChrome)
        let (_, mWarm) = try isoComp.encodeOffscreen(scene: isoCtx.finishScene())
        XCTAssertEqual(mWarm.atlasUploads, 0, "Warmed steady-state frame must incur zero glyph uploads")
        XCTAssertEqual(mWarm.drawCalls, mCold.drawCalls, "Steady-state draw calls must be deterministic")
        XCTAssertEqual(mWarm.blurPyramidPasses, 1)

        // Pocket-only scene (no glass chrome) also runs exactly 1 blur pass
        isoCtx.beginFrame(viewportPt: CGSize(width: 640, height: 600), scale: 2.0, isLightMode: false, time: 0.35)
        isoCtx.setScrollEdgePocket(barHeightPt: 52, pocketExtentPt: 88, intensity: 1.0)
        let (_, mPocketOnly) = try isoComp.encodeOffscreen(scene: isoCtx.finishScene())
        XCTAssertEqual(mPocketOnly.blurPyramidPasses, 1, "Pocket-only scene with no glass chrome must run 1 blur pyramid")

        // Glass within 512px mip-5 support refreshes the blur pyramid (2 passes)
        isoCtx.beginFrame(viewportPt: CGSize(width: 640, height: 600), scale: 2.0, isLightMode: false, time: 0.4)
        isoCtx.setScrollEdgePocket(barHeightPt: 52, pocketExtentPt: 88, intensity: 1.0)
        isoCtx.addLiquidGlass(CGRect(x: 40, y: 120, width: 220, height: 44), radiusPt: 18, layer: .glassChrome)
        let (_, mOverlap) = try isoComp.encodeOffscreen(scene: isoCtx.finishScene())
        XCTAssertEqual(mOverlap.blurPyramidPasses, 2, "Glass within the pocket mip-5 halo must refresh the blur pyramid")

        // Empty-scissor pocket (zero extent) does not trigger a blur pyramid
        isoCtx.beginFrame(viewportPt: CGSize(width: 640, height: 600), scale: 2.0, isLightMode: false, time: 0.5)
        isoCtx.setScrollEdgePocket(barHeightPt: 52, pocketExtentPt: 0, intensity: 1.0)
        let (_, mEmptyPocket) = try isoComp.encodeOffscreen(scene: isoCtx.finishScene())
        XCTAssertEqual(mEmptyPocket.blurPyramidPasses, 0, "Zero-extent pocket must stay single-pass (0 blur passes)")

        // Single-pass half-float encode accounts for its destination texture bytes and updates lastMetrics
        isoComp.releaseOffscreenTargets()
        XCTAssertEqual(isoComp.offscreenTargetAllocatedBytes, 0, "releaseOffscreenTargets must reclaim all compositor-owned offscreen VRAM")
        isoCtx.beginFrame(viewportPt: CGSize(width: 128, height: 128), scale: 1.0, isLightMode: false, time: 0.6)
        isoCtx.addRect(CGRect(x: 0, y: 0, width: 128, height: 128), fill: SIMD4(0.2, 0.3, 0.4, 1), layer: .baseChrome)
        let (_, _, _, mHalf) = try isoComp.encodeOffscreenHalfFloat(scene: isoCtx.finishScene())
        XCTAssertGreaterThan(mHalf.offscreenAllocatedBytes, 0, "Half-float encode must account for its destination texture allocation")
        XCTAssertEqual(isoComp.lastMetrics.offscreenAllocatedBytes, mHalf.offscreenAllocatedBytes)
    }

    // 13. Real-time SDF Liquid Glass Metaball fusion & Mode-5 GPU Cubic Bezier Ribbon
    func testLiquidMetaballFusionAndBezierRibbonShaders() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 480, height: 320)

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.4)
        ctx.backdrop.style = .vividPrism
        ctx.addBezierRibbon(
            in: CGRect(x: 40, y: 20, width: 120, height: 260),
            leftY0Pt: 60, leftY1Pt: 130,
            rightY0Pt: 150, rightY1Pt: 230,
            fill: SIMD4<Float>(0.2, 0.85, 0.45, 0.55),
            rim: SIMD4<Float>(0.3, 0.95, 0.6, 0.9),
            layer: .baseChrome
        )
        // Two overlapping/bridging Liquid Glass pills fused by smoothK=40
        ctx.addLiquidField(
            boundsPt: CGRect(x: 140, y: 90, width: 240, height: 140),
            shapes: [
                (centerPt: SIMD2<Float>(230, 150), halfSizePt: SIMD2<Float>(70, 40), radiusPt: 40, angleRad: 0),
                (centerPt: SIMD2<Float>(315, 160), halfSizePt: SIMD2<Float>(45, 45), radiusPt: 45, angleRad: 0)
            ],
            smoothKPt: 40,
            layer: .glassChrome
        )
        let (img, m) = try comp.encodeOffscreen(scene: ctx.finishScene())
        XCTAssertEqual(img.width, 960)
        XCTAssertEqual(img.height, 640)
        XCTAssertGreaterThan(m.drawCalls, 5)
    }

    // 14. Structured Agent Ghost-Click diagnostic detects z-order interception and confirms fix
    func testGhostClickDiagnosticDetectsHigherZOrderInterceptionAndFix() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev)
        let ctx = RenderContext(atlas: atlas)
        let vp = CGSize(width: 400, height: 300)
        let btnRect = CGRect(x: 100, y: 120, width: 200, height: 40)
        let probePt = CGPoint(x: btnRect.midX, y: btnRect.midY)

        // Buggy frame: invisible overlay with higher zOrder intercepts `checkout.submit`
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ButtonAtom.draw(into: ctx, id: "checkout.submit", title: "Checkout", rectPt: btnRect, zOrder: 10)
        ctx.registerHit(HitRegion(id: "overlay.blocker", rectPt: btnRect.insetBy(dx: -8, dy: -8), zOrder: 40, role: .group, label: "Blocker"))
        let diagBug = ctx.finishScene().diagnoseClick(at: probePt, intendedTargetID: "checkout.submit")
        XCTAssertFalse(diagBug.reachable)
        XCTAssertEqual(diagBug.interceptedBy, "overlay.blocker")
        XCTAssertEqual(diagBug.reason, "higherZOrder")

        // Fixed frame: blocker removed -> click succeeds
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ButtonAtom.draw(into: ctx, id: "checkout.submit", title: "Checkout", rectPt: btnRect, zOrder: 10)
        let diagFixed = ctx.finishScene().diagnoseClick(at: probePt, intendedTargetID: "checkout.submit")
        XCTAssertTrue(diagFixed.reachable)
        XCTAssertNil(diagFixed.interceptedBy)
        XCTAssertEqual(diagFixed.reason, "ok")
    }

    // 15. Double-precision Spring1D settles cleanly at large pixel coordinates (no Float32 ULP stall)
    func testSpring1DDoublePrecisionSettlesAtLargeCoordinates() {
        for target: Float in [537.2, 4821.75] {
            var sp = Spring1D.apple(response: 0.34, dampingFraction: 0.84, initial: 0)
            sp.animate(to: target)
            var stillActive = true
            for _ in 0..<360 { // 3 seconds at 120Hz
                stillActive = sp.step(dt: 1.0 / 120.0)
                if !stillActive { break }
            }
            XCTAssertFalse(stillActive, "Spring1D must settle cleanly to 0 Hz at large target \(target)")
            XCTAssertTrue(sp.isSettled)
            XCTAssertEqual(sp.position, target, accuracy: 0.001)
        }
    }

    // 16. Multi-space wrap UTF-16 alignment, CJK word jump, selection-only deleteWordBackward, and clean IME cancel undo
    func testTextEditorMultiSpaceWrapCJKWordJumpSelectionDeleteAndIMECancelUndo() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev)

        // Exact UTF-16 ranges across multiple consecutive spaces on soft wrap
        let sample = "alpha   beta    gamma   delta"
        let layout = TextEditorLayout.compute(
            text: sample,
            atlas: atlas,
            role: .mono,
            fontSizePt: 13,
            lineHeightPt: 18,
            maxWidthPt: 88,
            multiline: true
        )
        let reconstructed = layout.lines.map(\.text).joined()
        XCTAssertEqual(reconstructed, sample, "Exact CTTypesetter UTF-16 wrap must preserve every character & space")
        for line in layout.lines {
            let slice = (sample as NSString).substring(with: NSRange(location: line.utf16Range.lowerBound, length: line.utf16Range.count))
            XCTAssertEqual(slice, line.text, "Visual line UTF-16 range must match source substring 1:1")
        }

        // deleteWordBackward with active selection deletes ONLY the selection
        var ed = TextEditorState(text: "hello world swift")
        ed.setSelection(utf16Range: 6..<11, anchor: 6) // "world"
        ed.perform(.deleteWordBackward)
        XCTAssertEqual(ed.text, "hello  swift")

        // Cancelling IME composition must not leave a spurious undo snapshot
        var imeEd = TextEditorState(text: "base")
        XCTAssertFalse(imeEd.canUndo)
        imeEd.setMarkedText("にほん", selectedRangeRelative: 0..<3)
        imeEd.setMarkedText("", selectedRangeRelative: 0..<0)
        XCTAssertEqual(imeEd.text, "base")
        XCTAssertFalse(imeEd.canUndo, "Cancelling IME must pop its pre-composition undo snapshot")

        // CJK word boundary jump via CFStringTokenizer
        var cjkEd = TextEditorState(text: "日本語のテキスト入力")
        cjkEd.perform(.moveWordLeft)
        XCTAssertGreaterThan(cjkEd.caretUTF16, 0, "CFStringTokenizer should step by CJK word rather than jumping all the way to 0")
        XCTAssertLessThan(cjkEd.caretUTF16, cjkEd.utf16Length)
    }

    // 17. TexturePool Display P3 upload, mipmaps, and LRU budget eviction
    func testTexturePoolDisplayP3UploadMipmapsAndLRUEviction() throws {
        let dev = try requireMetalDevice()
        let queue = try XCTUnwrap(dev.makeCommandQueue())
        let pool = TexturePool(device: dev, commandQueue: queue, maxBudgetMB: 16)

        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let cgCtx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        cgCtx.setFillColor(red: 0.2, green: 0.6, blue: 0.95, alpha: 1.0)
        cgCtx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let img = try XCTUnwrap(cgCtx.makeImage())

        let tex = try XCTUnwrap(pool.uploadCGImage(img, forKey: "card_1", generateMipmaps: true))
        XCTAssertEqual(tex.width, 64)
        XCTAssertGreaterThan(tex.mipmapLevelCount, 1)
        XCTAssertNotNil(pool.texture(forKey: "card_1"))
        XCTAssertGreaterThan(pool.allocatedBytes, 0)

        pool.trim(toFraction: 0.0)
        XCTAssertEqual(pool.textureCount, 0)
        XCTAssertEqual(pool.allocatedBytes, 0)
    }

    // 18. NativeTextSelection cross-line copy & search matches
    func testNativeTextSelectionCrossLineCopyAndSearchMatches() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev)
        let sel = NativeTextSelection()
        sel.beginFrame()
        sel.register(SelectableLine(blockID: "p1", lineOrdinal: 0, text: "ZeroKit Metal", rectPt: CGRect(x: 10, y: 10, width: 200, height: 18), role: .regular, sizePt: 13, trailingJoin: .space))
        sel.register(SelectableLine(blockID: "p1", lineOrdinal: 1, text: "UI engine", rectPt: CGRect(x: 10, y: 30, width: 200, height: 18), role: .regular, sizePt: 13, trailingJoin: .newline))

        XCTAssertTrue(sel.beginDrag(at: CGPoint(x: 10, y: 18), atlas: atlas))
        sel.updateDrag(at: CGPoint(x: 190, y: 38), atlas: atlas)
        sel.endDrag()
        XCTAssertTrue(sel.hasSelection)
        XCTAssertEqual(sel.selectedText(), "ZeroKit Metal UI engine")
        XCTAssertEqual(sel.selectionRects(atlas: atlas).count, 2)

        sel.searchQuery = "metal"
        XCTAssertEqual(sel.searchMatchRects(atlas: atlas).count, 1)
    }

    // 19. System Reduce Transparency & Increase Contrast accessibility modes
    func testReduceTransparencySkipsBlurPyramidAndIncreaseContrastBoostsBorders() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev)
        let ctx = RenderContext(atlas: atlas)

        ctx.beginFrame(viewportPt: CGSize(width: 400, height: 300), scale: 2.0, isLightMode: false, time: 0, reduceTransparency: true, increaseContrast: true)
        ctx.addLiquidGlass(CGRect(x: 20, y: 20, width: 200, height: 60), radiusPt: 16, layer: .glassChrome)
        let scene = ctx.finishScene()
        XCTAssertFalse(scene.needsBlurPyramid, "Reduce Transparency must replace refractive glass with opaque high-legibility surface and skip blur pyramid")

        let normalPal = ColorPalette.resolved(isLight: false, reduceTransparency: false, increaseContrast: false)
        let hiContrastPal = ColorPalette.resolved(isLight: false, reduceTransparency: false, increaseContrast: true)
        XCTAssertGreaterThan(hiContrastPal.border.w, normalPal.border.w)
    }

    // 20. NSAccessibility text protocol getters & per-generation AX tree caching
    @MainActor
    func testAccessibilityTextProtocolAndGenerationCaching() throws {
        final class EditorController: ZeroKitPageController {
            var ed = TextEditorState(text: "ZeroKit AX Line 1\nSecond line here")
            var activeCtx: ActiveTextInputContext?
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                let r = CGRect(x: 20, y: 20, width: 400, height: 140)
                let layout = ctx.textEditor(id: "ax_ed", rect: r, state: ed, placeholder: "Editor", isFocused: true, axRole: .textArea)
                activeCtx = ActiveTextInputContext(id: "ax_ed", rectPt: r, layout: layout, multiline: true)
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            var activeTextInputContext: ActiveTextInputContext? { activeCtx }
            func readActiveTextEditor() -> TextEditorState? { ed }
            func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { mutate(&ed) }
        }

        let dev = try requireMetalDevice()
        let win = ZeroKitWindow(contentRect: NSRect(x: 20, y: 20, width: 500, height: 300), title: "AX Text Test")
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 500, height: 300), device: dev)
        let ctrl = EditorController()
        canvas.controller = ctrl
        win.contentView = canvas
        canvas.setFrameSize(NSSize(width: 500, height: 300))

        // Repeated queries on the same sceneGeneration must reuse cached AX tree (axBuildCount stays 1)
        let kids1 = try XCTUnwrap(canvas.accessibilityChildren() as? [ZeroKitAXElement])
        let kids2 = try XCTUnwrap(canvas.accessibilityChildren() as? [ZeroKitAXElement])
        XCTAssertEqual(kids1.count, kids2.count)
        XCTAssertEqual(canvas.axBridge.axBuildCount, 1, "AX bridge should cache elements per sceneGeneration")

        let edAX = try XCTUnwrap(kids1.first { $0.regionID == "ax_ed" })
        XCTAssertEqual(edAX.accessibilityRole(), .textArea)
        XCTAssertEqual(edAX.accessibilityNumberOfCharacters(), ctrl.ed.utf16Length)
        XCTAssertEqual(edAX.accessibilityString(for: NSRange(location: 0, length: 7)), "ZeroKit")
        edAX.setAccessibilitySelectedTextRange(NSRange(location: 0, length: 7))
        XCTAssertEqual(edAX.accessibilitySelectedText(), "ZeroKit")
        XCTAssertEqual(edAX.accessibilityRange(forLine: 0), NSRange(location: 0, length: 17))

        // Verify internal AX tree rebuild preserves selection, IME marked text, and undo history intact
        ctrl.ed.insertText("!")
        ctrl.ed.setMarkedText("あ", selectedRangeRelative: 0..<1)
        let savedSelection = ctrl.ed.selectionUTF16
        canvas.setFrameSize(NSSize(width: 504, height: 300))
        _ = canvas.accessibilityChildren()
        XCTAssertTrue(ctrl.ed.hasMarkedText, "Internal AX sync must never wipe active IME marked text")
        XCTAssertEqual(ctrl.ed.selectionUTF16, savedSelection, "Internal AX sync must preserve selection")
        XCTAssertTrue(edAX.accessibilityFrame(for: NSRange(location: NSNotFound, length: 0)).width >= 0, "NSNotFound range must never overflow")
    }

    // 21. GPU SDF behind-window cutout punches exact transparent alpha hole while preserving exterior opacity
    func testBehindWindowSDFCutoutPunchesTransparentAlphaHole() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 400, height: 300)

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        ctx.addAlphaCutout(CGRect(x: 100, y: 80, width: 200, height: 120), radiusPt: 20, opacity: 1.0)
        let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let px = extractRGBA(img)

        // Outside cutout (pt 20, 20 -> px 40, 40): fully opaque (alpha == 255)
        let outOff = (40 * img.width + 40) * 4
        XCTAssertEqual(px[outOff + 3], 255, "Canvas outside behind-window cutout must stay opaque")

        // Inside cutout center (pt 200, 140 -> px 400, 280): cleanly erased to transparent (alpha == 0)
        let inOff = (280 * img.width + 400) * 4
        XCTAssertEqual(px[inOff + 3], 0, "Inside behind-window SDF cutout must punch alpha to 0 for desktop glass")
    }

    // 22. Hybrid behind-window modes: CABackdropLayer stays strictly 1 NSView, systemDesktopGlass & opaque toggle cleanly
    @MainActor
    func testBehindWindowBackdropModesAndCABackdropKeepsSingleNSView() throws {
        let dev = try requireMetalDevice()
        let win = ZeroKitWindow(contentRect: NSRect(x: 40, y: 40, width: 640, height: 420), title: "Backdrop Test")
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 640, height: 420), device: dev)
        win.contentView = canvas

        // Default opaque mode
        XCTAssertTrue(canvas.metalLayer.isOpaque)
        XCTAssertTrue(win.isOpaque)
        XCTAssertEqual(ProcessTelemetry.totalWindowNSViewCount(for: canvas.window), 1)

        let sysReduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

        // Private CABackdropLayer mode: translucent Metal + WindowServer blur with STILL 1 NSView total
        // (or clean opaque fallback when macOS Reduce Transparency is enabled on headless CI VMs).
        canvas.behindWindowMode = .caBackdropLayer(blurRadius: 28, saturation: 1.8)
        if sysReduceTransparency {
            XCTAssertTrue(canvas.metalLayer.isOpaque)
            XCTAssertTrue(win.isOpaque)
            XCTAssertFalse(canvas.isUsingPrivateCABackdropLayer)
            XCTAssertEqual(ProcessTelemetry.totalWindowNSViewCount(for: canvas.window), 1)
        } else {
            XCTAssertFalse(canvas.metalLayer.isOpaque)
            XCTAssertFalse(win.isOpaque)
            if ZeroKitCABackdropFactory.isAvailable {
                XCTAssertTrue(canvas.isUsingPrivateCABackdropLayer)
                XCTAssertEqual(ProcessTelemetry.totalWindowNSViewCount(for: canvas.window), 1, "CABackdropLayer must keep total window NSView count at 1")
            }
        }

        // Public macOS Desktop Glass mode (NSGlassEffectView on macOS 26+ / NSVisualEffectView on macOS 14-25)
        canvas.behindWindowMode = .systemDesktopGlass
        if sysReduceTransparency {
            XCTAssertTrue(canvas.metalLayer.isOpaque)
            XCTAssertTrue(win.isOpaque)
        } else {
            XCTAssertFalse(canvas.metalLayer.isOpaque)
            XCTAssertFalse(win.isOpaque)
        }
        XCTAssertFalse(canvas.isUsingPrivateCABackdropLayer)

        // Clean return to opaque
        canvas.behindWindowMode = .opaque
        XCTAssertTrue(canvas.metalLayer.isOpaque)
        XCTAssertTrue(win.isOpaque)
        XCTAssertEqual(ProcessTelemetry.totalWindowNSViewCount(for: canvas.window), 1)
    }

    // 23. 1:1 Metal NSScrollPocket blurs & softens top pocket band while leaving lower content crisp
    func testScrollEdgePocketBlursTopBandAndLeavesLowerContentCrisp() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 400, height: 300)

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        // High-contrast vertical stripes from y=0 to y=300
        for i in 0..<20 {
            let col: SIMD4<Float> = (i % 2 == 0) ? SIMD4(1, 1, 1, 1) : SIMD4(0.05, 0.05, 0.08, 1)
            ctx.addRect(CGRect(x: CGFloat(i) * 20, y: 0, width: 20, height: 300), fill: col, layer: .cards)
        }
        ctx.setScrollEdgePocket(barHeightPt: 64, pocketExtentPt: 112, intensity: 1.0)
        let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let px = extractRGBA(img)

        func rowContrast(yPx: Int) -> Double {
            var minL = 255.0, maxL = 0.0
            for x in stride(from: 40, to: img.width - 40, by: 4) {
                let off = (yPx * img.width + x) * 4
                let l = 0.2126 * Double(px[off]) + 0.7152 * Double(px[off + 1]) + 0.0722 * Double(px[off + 2])
                minL = min(minL, l)
                maxL = max(maxL, l)
            }
            return maxL - minL
        }

        let topPocketContrast = rowContrast(yPx: 24)    // y=12pt (inside top pocket)
        let lowerContentContrast = rowContrast(yPx: 440) // y=220pt (outside pocket)
        XCTAssertGreaterThan(lowerContentContrast, 200.0, "Content below scroll pocket must stay razor-sharp")
        XCTAssertLessThan(topPocketContrast, lowerContentContrast * 0.45, "Top NSScrollPocket band must substantially blur and soften scrolled content")

        // Verify floating `.glassChrome` Liquid Glass pills sitting inside the top scroll pocket
        // refract the pocketed surface (not raw un-darkened full-contrast stripes punching through!).
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        for i in 0..<20 {
            let col: SIMD4<Float> = (i % 2 == 0) ? SIMD4(1, 1, 1, 1) : SIMD4(0.05, 0.05, 0.08, 1)
            ctx.addRect(CGRect(x: CGFloat(i) * 20, y: 0, width: 20, height: 300), fill: col, layer: .cards)
        }
        ctx.setScrollEdgePocket(barHeightPt: 64, pocketExtentPt: 112, intensity: 1.0)
        ctx.addLiquidGlass(CGRect(x: 40, y: 8, width: 320, height: 30), radiusPt: 15, layer: .glassChrome)
        let (glassImg, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let gpx = extractRGBA(glassImg)
        var minGL = 255.0, maxGL = 0.0
        for x in stride(from: 120, to: glassImg.width - 120, by: 4) {
            let off = (46 * glassImg.width + x) * 4 // y=23pt (center of glass pill inside pocket)
            let l = 0.2126 * Double(gpx[off]) + 0.7152 * Double(gpx[off + 1]) + 0.0722 * Double(gpx[off + 2])
            minGL = min(minGL, l)
            maxGL = max(maxGL, l)
        }
        XCTAssertLessThan(maxGL - minGL, 45.0, "Glass pill inside active ScrollEdgePocket must refract the pocketed blur rather than raw un-scrimmed stripes")
    }

    // 24. Zero-copy UTF-8 block prefix-sum virtualization & O(log N) binary search accuracy
    func testLargeVirtualizerLogarithmicLookupAndZeroGapSequence() {
        var vl = VirtualListLayout()
        let count = 250_000
        let heights = (0..<count).map { Float(28 + ($0 % 7) * 18) }
        vl.rebuild(heights: heights, spacing: 6)
        XCTAssertEqual(vl.count, count)
        for frac in [0.0, 0.15, 0.42, 0.78, 0.99] {
            let y = vl.totalHeight * Float(frac)
            let range = vl.visibleRange(scrollOffsetY: y, viewportHeight: 800, overscan: 60)
            XCTAssertFalse(range.isEmpty, "Visible range must never be empty at scroll fraction \(frac)")
            XCTAssertLessThan(range.count, 40, "Must cull 250k blocks to only visible slice")
        }
    }

    // 25. Million Cells zoom-out from AMJ1024 at 60Hz & 120Hz + interrupted mid-flight zoom + scrollbar gutter guard
    @MainActor
    func testMillionCellsZoomOutFromAMJ1024NeverCrashesAndRejectsScrollbarGutter() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: atlas)
        let lab = MillionCellSheetLab()
        let stage = CGRect(x: 0, y: 62, width: 1280, height: 758)

        // Start in 1M Overview and build once to establish overview rect & extents
        lab.zoomSpring.snap(to: 0.0)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, device: dev)
        _ = ctx.finishScene()

        // Dive directly to bottom-right corner near AMJ1024!
        let ov = lab.lastOverviewRectPt
        XCTAssertTrue(lab.handlePointerDown(pointPt: CGPoint(x: ov.maxX - 2, y: ov.maxY - 2), clickCount: 1))
        XCTAssertGreaterThan(lab.selectedCol, 990)
        XCTAssertGreaterThan(lab.selectedRow, 990)

        // Settle zoom-in completely at 120Hz
        for i in 0..<180 {
            _ = lab.step(dt: 1.0 / 120.0)
            ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: Float(i) / 120.0)
            lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, device: dev)
            _ = ctx.finishScene()
        }
        XCTAssertGreaterThan(lab.zoomSpring.position, 0.98)

        // Trigger reverse zoom to 1M Overview at 60Hz AND 120Hz (previously trapped with firstCol > lastCol!)
        XCTAssertTrue(lab.handleAction(id: "lab8_zoom_overview"))
        for dt: Float in [1.0 / 60.0, 1.0 / 120.0] {
            lab.zoomSpring.snap(to: 1.0)
            _ = lab.handleAction(id: "lab8_zoom_overview")
            for f in 0..<45 {
                _ = lab.step(dt: dt)
                ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: Float(f) * dt)
                lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, device: dev)
                _ = ctx.finishScene()
                // Interrupt mid-flight back to cells and reverse again
                if f == 8 { _ = lab.handleAction(id: "lab8_zoom_cells") }
                if f == 14 { _ = lab.handleAction(id: "lab8_zoom_overview") }
            }
        }

        // Scrollbar gutter clicks (within 18pt of right/bottom edge) must NOT select cells!
        lab.zoomSpring.snap(to: 1.0)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 1.0)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, device: dev)
        _ = ctx.finishScene()
        let prevRow = lab.selectedRow
        let prevCol = lab.selectedCol
        let gutterRight = CGPoint(x: lab.gridRectPt.maxX - 4, y: lab.gridRectPt.midY)
        let gutterBottom = CGPoint(x: lab.gridRectPt.midX, y: lab.gridRectPt.maxY - 4)
        XCTAssertFalse(lab.handlePointerDown(pointPt: gutterRight, clickCount: 1))
        XCTAssertFalse(lab.handlePointerDown(pointPt: gutterBottom, clickCount: 1))
        XCTAssertEqual(lab.selectedRow, prevRow)
        XCTAssertEqual(lab.selectedCol, prevCol)

        // Overflowing & malformed formula inputs must NEVER trap!
        XCTAssertNil(MillionCellSheetLab.parseCellRef("AAAAAAAAAAAAAA1"))
        XCTAssertNil(MillionCellSheetLab.parseCellRef("A99999999999999999999"))
        XCTAssertNil(MillionCellSheetLab.parseCellRef("AMK1"))
        XCTAssertEqual(MillionCellSheetLab.parseCellRef("AMJ1024")?.col, 1023)
        XCTAssertEqual(MillionCellSheetLab.parseCellRef("AMJ1024")?.row, 1023)
        lab.selectedRow = 4
        lab.selectedCol = 4
        lab.isEditingCell = true
        lab.formulaEditor.setText("=AAAAAAAAAAAAAA1 + SUM(AAAAAAAAAAAAAA1:ZZZZZZZZZZZZZZ9)")
        lab.commitFormulaEdit()
        XCTAssertEqual(lab.cellValue(row: 4, col: 4), 0.0, accuracy: 0.0001)

        // Diamond-DAG formula references (=A1+A1, =A1*A1) must NOT trigger false circular dependency errors,
        // while true cycles (=D1 <-> =E1) must still terminate safely!
        lab.selectedRow = 0; lab.selectedCol = 0; lab.isEditingCell = true
        lab.formulaEditor.setText("=2")
        lab.commitFormulaEdit()
        lab.selectedRow = 0; lab.selectedCol = 1; lab.isEditingCell = true
        lab.formulaEditor.setText("=A1+A1")
        lab.commitFormulaEdit()
        lab.selectedRow = 0; lab.selectedCol = 2; lab.isEditingCell = true
        lab.formulaEditor.setText("=A1*A1")
        lab.commitFormulaEdit()
        XCTAssertEqual(lab.cellValue(row: 0, col: 0), 2.0, accuracy: 0.0001)
        XCTAssertEqual(lab.cellValue(row: 0, col: 1), 4.0, accuracy: 0.0001, "=A1+A1 must evaluate to 4, not 2")
        XCTAssertEqual(lab.cellValue(row: 0, col: 2), 4.0, accuracy: 0.0001, "=A1*A1 must evaluate to 4, not 0")

        // True cycle safety (D1 = =E1, E1 = =D1) — explicit .cycleError propagation!
        lab.selectedRow = 0; lab.selectedCol = 3; lab.isEditingCell = true
        lab.formulaEditor.setText("=E1"); lab.commitFormulaEdit()
        lab.selectedRow = 0; lab.selectedCol = 4; lab.isEditingCell = true
        lab.formulaEditor.setText("=D1"); lab.commitFormulaEdit()
        XCTAssertEqual(lab.evaluateCell(row: 0, col: 3), .cycleError)
        XCTAssertEqual(lab.cellValue(row: 0, col: 3), 0.0, accuracy: 0.0001)

        // Adversarial 30-level acyclic diamond DAG (A2=A1+A1 .. A30=A29+A29): MUST evaluate in O(N) via memoization!
        let dagLab = MillionCellSheetLab()
        dagLab.selectedRow = 0; dagLab.selectedCol = 0; dagLab.isEditingCell = true
        dagLab.formulaEditor.setText("=2"); dagLab.commitFormulaEdit()
        for r in 1..<30 {
            dagLab.selectedRow = r; dagLab.selectedCol = 0; dagLab.isEditingCell = true
            dagLab.formulaEditor.setText("=A\(r)+A\(r)"); dagLab.commitFormulaEdit()
        }
        let tDag0 = CACurrentMediaTime()
        let dagRes = dagLab.evaluateCell(row: 29, col: 0)
        let dagMs = (CACurrentMediaTime() - tDag0) * 1000.0
        XCTAssertEqual(dagRes, .value(pow(2.0, 30.0)), "30-level diamond DAG must evaluate exact 2^30 via memoization")
        XCTAssertLessThan(dagMs, 50.0 * Self.ciTimeScale, "Memoized 30-level diamond DAG must complete in milliseconds, got \(dagMs)ms")

        // Adversarial 8-cell mutually recursive 4096-cell range storm (A1..H1 each =SUM(A1:AMJ4)):
        // MUST propagate .cycleError instantaneously instead of hanging!
        let stormLab = MillionCellSheetLab()
        for c in 0..<8 {
            stormLab.selectedRow = 0; stormLab.selectedCol = c; stormLab.isEditingCell = true
            stormLab.formulaEditor.setText("=SUM(A1:AMJ4)"); stormLab.commitFormulaEdit()
        }
        let tStorm0 = CACurrentMediaTime()
        let stormRes = stormLab.evaluateCell(row: 0, col: 0)
        let stormMs = (CACurrentMediaTime() - tStorm0) * 1000.0
        XCTAssertEqual(stormRes, .cycleError, "Self-referencing 4096-cell range storm must propagate .cycleError")
        XCTAssertLessThan(stormMs, 50.0 * Self.ciTimeScale, "Cyclic range storm must terminate immediately, got \(stormMs)ms")

        // Adversarial acyclic multi-range budget storm (A10..F10 each summing disjoint 4096-cell ranges, G10=SUM(A10:F10)):
        // MUST terminate cleanly within step budget instead of freezing main thread!
        let budgetLab = MillionCellSheetLab()
        for c in 0..<6 {
            let rStart = 20 + c * 4
            let rEnd = rStart + 3
            budgetLab.selectedRow = 9; budgetLab.selectedCol = c; budgetLab.isEditingCell = true
            budgetLab.formulaEditor.setText("=SUM(A\(rStart):AMJ\(rEnd))"); budgetLab.commitFormulaEdit()
        }
        budgetLab.selectedRow = 9; budgetLab.selectedCol = 6; budgetLab.isEditingCell = true
        budgetLab.formulaEditor.setText("=SUM(A10:F10)"); budgetLab.commitFormulaEdit()
        let tBudget0 = CACurrentMediaTime()
        let budgetRes = budgetLab.evaluateCell(row: 9, col: 6)
        let budgetMs = (CACurrentMediaTime() - tBudget0) * 1000.0
        XCTAssertEqual(budgetRes, .budgetExceeded, "Excessive multi-range traversal must terminate cleanly with .budgetExceeded")
        XCTAssertLessThan(budgetMs, 100.0 * Self.ciTimeScale, "Budget-capped multi-range formula must not stall main thread, got \(budgetMs)ms")

        // Viewport-independent evaluation: heavy formula cells must NEVER corrupt adjacent ordinary/formula cells,
        // and grid / overview / direct evaluateCell must agree 100%!
        let isoLab = MillionCellSheetLab()
        for c in 0..<8 {
            isoLab.selectedRow = 0; isoLab.selectedCol = c; isoLab.isEditingCell = true
            isoLab.formulaEditor.setText("=SUM(A20:AMJ23)"); isoLab.commitFormulaEdit()
        }
        isoLab.selectedRow = 0; isoLab.selectedCol = 8; isoLab.isEditingCell = true
        isoLab.formulaEditor.setText("42"); isoLab.commitFormulaEdit()
        isoLab.selectedRow = 0; isoLab.selectedCol = 9; isoLab.isEditingCell = true
        isoLab.formulaEditor.setText("=2"); isoLab.commitFormulaEdit()
        isoLab.zoomSpring.snap(to: 1.0)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 1.0)
        isoLab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, device: dev)
        _ = ctx.finishScene()
        let refSum = isoLab.evaluateCell(row: 0, col: 0)
        if case .value(let v0) = refSum {
            XCTAssertGreaterThan(v0, 100.0)
            for c in 1..<8 {
                XCTAssertEqual(isoLab.evaluateCell(row: 0, col: c), refSum, "All A1..H1 must evaluate identically without shared-budget corruption")
            }
        } else {
            XCTFail("A1 =SUM(A20:AMJ23) should succeed within per-cell budget; got \(refSum)")
        }
        XCTAssertEqual(isoLab.evaluateCell(row: 0, col: 8), .value(42.0), "Ordinary numeric cell I1 must never fail after formula evaluations")
        XCTAssertEqual(isoLab.evaluateCell(row: 0, col: 9), .value(2.0), "Simple formula cell J1 must never fail after heavy formula evaluations")
        // Verify budget-storm G10 remains .budgetExceeded identically across grid render, overview, and direct evaluation!
        budgetLab.selectedRow = 9; budgetLab.selectedCol = 7; budgetLab.isEditingCell = true
        budgetLab.formulaEditor.setText("42"); budgetLab.commitFormulaEdit()
        budgetLab.zoomSpring.snap(to: 1.0)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 1.1)
        budgetLab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, device: dev)
        _ = ctx.finishScene()
        XCTAssertEqual(budgetLab.evaluateCell(row: 9, col: 6), .budgetExceeded, "Grid render must not alter G10's canonical .budgetExceeded result")
        XCTAssertEqual(budgetLab.evaluateCell(row: 9, col: 7), .value(42.0), "Adjacent numeric cell H10 must remain readable after G10 exceeds budget")

        // Focused formula bar must emit a visible caret rect when editing
        lab.selectedRow = 0; lab.selectedCol = 1; lab.isEditingCell = true
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 1.5)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, showCaret: true, device: dev)
        let formulaScene = ctx.finishScene()
        let formulaCarets = formulaScene.layerUI[RenderLayer.baseChrome.rawValue].filter { $0.rect.z > 2.5 && $0.rect.z < 4.5 && $0.rect.w > 20 }
        XCTAssertFalse(formulaCarets.isEmpty, "Focused spreadsheet formula bar must render a visible insertion caret")

        // Arrow keys mid-zoom must target logical full-scale cell coordinates and advance scrollX target cleanly
        lab.isEditingCell = false
        lab.zoomSpring.snap(to: 0.65)
        lab.zoomSpring.animate(to: 1.0)
        lab.selectedCol = 500
        let startScrollX = Float(500) * 86.0 - lab.scrollX.viewportExtent + 86.0
        lab.scrollX.snapTo(startScrollX)
        XCTAssertTrue(lab.handleArrowKey(keyCode: 124)) // Right -> col 501 (just past right viewport edge!)
        XCTAssertEqual(lab.selectedCol, 501)
        for _ in 0..<15 { _ = lab.step(dt: 1.0 / 60.0) }
        XCTAssertGreaterThan(lab.scrollX.offset, startScrollX, "Pressing Right past viewport edge mid-zoom must advance logical scrollX forward, not backward")
    }

    // 26. Lists Split-SwiftUI search lifecycle on REAL ZeroKitCanvasView: long-query paste, horizontal caret scroll, async results, & resize!
    @MainActor
    func testLists820ptSplitSearchStaysVisibleThroughoutQueryLifecycle() throws {
        let dev = try requireMetalDevice()
        let win = ZeroKitWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640), title: "ListsSearchVerify")
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.hostWindow = win
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 820, height: 640), device: dev)
        canvas.controller = ctrl
        ctrl.canvasView = canvas
        win.contentView = canvas

        ctrl.activeTab = .virtualFeedPinch
        ctrl.showSwiftUIFeedTwin = true
        ctrl.lab3Markdown.switchMode(.feed100k)
        ctrl.lab3Markdown.isSearchFocused = true

        func renderAndVerifySearchCaret(widthPt: CGFloat, expectScrollX: Bool, contextMsg: String) throws {
            win.setContentSize(NSSize(width: widthPt, height: 640))
            canvas.frame = NSRect(x: 0, y: 0, width: widthPt, height: 640)
            let snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
            let sctx = try XCTUnwrap(ctrl.lab3Markdown.activeSearchContext, "Missing activeSearchContext (\(contextMsg))")
            XCTAssertTrue(snap.scene.hitRegions.contains(where: { $0.id == "lab3_md_search" }), contextMsg)
            let editableW = sctx.rectPt.width - 24 - sctx.trailingInsetPt
            if sctx.trailingInsetPt > 0 {
                XCTAssertGreaterThanOrEqual(editableW, 92.0, "Actual editable width must be >= 92pt whenever badge is displayed (\(contextMsg))")
            }
            if expectScrollX {
                XCTAssertGreaterThan(ctrl.lab3Markdown.searchEditor.scrollX, 0, "Long query must trigger horizontal caret scrolling (\(contextMsg))")
            }
            let innerMinXPx = Float((sctx.rectPt.minX + 12) * 2.0)
            let innerMaxXPx = Float((sctx.rectPt.maxX - 12 - sctx.trailingInsetPt) * 2.0)
            let caretRects = snap.scene.layerUI[RenderLayer.glassChrome.rawValue].filter { $0.rect.z > 2.5 && $0.rect.z < 4.5 && $0.rect.w > 20 }
            XCTAssertFalse(caretRects.isEmpty, "Focused search caret must render (\(contextMsg))")
            if let caret = caretRects.first {
                XCTAssertGreaterThanOrEqual(caret.rect.x, innerMinXPx - 1.0, "Caret must not clip off left edge (\(contextMsg))")
                XCTAssertLessThanOrEqual(caret.rect.x + caret.rect.z, innerMaxXPx + 1.0, "Caret must stay strictly inside editable clip clear of badge (\(contextMsg))")
            }
        }

        // 1. Empty search field at 820pt split width
        try renderAndVerifySearchCaret(widthPt: 820, expectScrollX: false, contextMsg: "820pt empty feed search")
        let emptySnap = try canvas.captureHeadlessSnapshot()
        XCTAssertEqual(emptySnap.scene.hitRegions.first(where: { $0.id == "lab3_auto_scrub" })?.label, "Start 5s test")

        // 2. Paste a long matching sentence via REAL ZeroKitCanvasView.paste(_:) into empty search field!
        let prevPaste = NSPasteboard.general.string(forType: .string)
        defer {
            NSPasteboard.general.clearContents()
            if let prev = prevPaste { NSPasteboard.general.setString(prev, forType: .string) }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("Lofoten fjord aurora long verification query string with horizontal overflow exceeding even wide split search fields across every viewport", forType: .string)
        canvas.paste(nil)
        try renderAndVerifySearchCaret(widthPt: 820, expectScrollX: true, contextMsg: "820pt after long-query paste")

        // 3. Resize populated field from 1280pt -> 820pt -> caret must re-scroll and stay strictly inside editable clip!
        try renderAndVerifySearchCaret(widthPt: 1280, expectScrollX: true, contextMsg: "1280pt populated search")
        try renderAndVerifySearchCaret(widthPt: 820, expectScrollX: true, contextMsg: "820pt after shrinking window width")

        // 4. Async 10 MB Markdown search: paste a long matching query containing "pageCache", wait for REAL background search results!
        ctrl.lab3Markdown.switchMode(.doc10MB)
        ctrl.lab3Markdown.isSearchFocused = true
        try renderAndVerifySearchCaret(widthPt: 820, expectScrollX: false, contextMsg: "820pt empty 10MB doc search")
        let longMatch = "pageCache"
        ctrl.lab3Markdown.searchEditor.setText(longMatch)
        _ = try canvas.captureHeadlessSnapshot() // kicks off async background search
        let deadline = Date().addingTimeInterval(3.0)
        while ctrl.lab3Markdown.isSearchingInBackground && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(ctrl.lab3Markdown.isSearchingInBackground)
        XCTAssertFalse(ctrl.lab3Markdown.searchMatchBlocks.isEmpty, "Async 10 MB search for 'pageCache' must populate matches")
        // Now paste a long non-matching suffix & also test real async completion with long matching phrase present in corpus
        let sampleBlock = ctrl.lab3Markdown.plainBlockText(at: 0) ?? "pageCache"
        let longCorpusQuery = String(sampleBlock.prefix(64))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(longCorpusQuery, forType: .string)
        ctrl.lab3Markdown.searchEditor.setText("")
        canvas.paste(nil)
        _ = try canvas.captureHeadlessSnapshot()
        let deadline2 = Date().addingTimeInterval(3.0)
        while ctrl.lab3Markdown.isSearchingInBackground && Date() < deadline2 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        try renderAndVerifySearchCaret(widthPt: 820, expectScrollX: true, contextMsg: "820pt after async 10MB search results arrive")

        // 5. Cancelling a 10 MB background search on leave must allow re-scheduling upon return!
        ctrl.lab3Markdown.searchEditor.setText("pageCache")
        ctrl.lab3Markdown.scheduleBackgroundSearch(query: "pageCache")
        ctrl.lab3Markdown.releaseHeavyBufferIfNeeded()
        XCTAssertFalse(ctrl.lab3Markdown.isSearchingInBackground)
        _ = try canvas.captureHeadlessSnapshot()
        XCTAssertTrue(ctrl.lab3Markdown.isSearchingInBackground || !ctrl.lab3Markdown.searchMatchBlocks.isEmpty, "Returning to a 10 MB doc after cancelling an in-flight search must reschedule the active query")
    }

    // 27. Entire generated 10 MB Markdown corpus is neutral technical prose & shared twinBlock matches raw buffer + visible file-error banner!
    @MainActor
    func testMarkdownCorpusIsNeutralAndTwinSharesBlocks() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: atlas)
        let lab = Markdown100MBLab(initialPreset: .mb10, startInFeed: false)
        XCTAssertGreaterThan(lab.blocks.count, 50_000)
        // Verify the ENTIRE 10 MB buffer (zero partial sampling!) contains no competitor or ZeroKit marketing terms
        let fullText = String(decoding: lab.rawUTF8, as: UTF8.self)
        for forbidden in ["FlatList", "FlashList", "LegendList", "ZeroKit"] {
            XCTAssertFalse(fullText.contains(forbidden), "Generated benchmark Markdown corpus must not mention '\(forbidden)'")
        }
        let hits = lab.runFullBufferSearchSync(query: "pageCache")
        XCTAssertGreaterThan(hits, 5_000, "Neutral systems term 'pageCache' must match across generated corpus")
        for idx in [0, 1, 2, 3, 42, 1000, lab.blocks.count - 1] {
            let blk = lab.twinBlock(at: idx)
            if blk.kind != .divider {
                XCTAssertFalse(blk.text.isEmpty, "SwiftUI twin must decode real shared block #\(idx) directly from rawUTF8")
            }
        }
        XCTAssertGreaterThan(Markdown100MBLab.maxSupportedFileBytes, 100 * 1024 * 1024)
        XCTAssertLessThan(Markdown100MBLab.maxSupportedFileBytes, Int(UInt32.max))

        // Exercise actual file-size boundary rejection (0-byte empty file and >1 GiB sparse file) + ALWAYS-VISIBLE error banner!
        let tmpDir = FileManager.default.temporaryDirectory
        let emptyURL = tmpDir.appendingPathComponent("zk_empty_\(UUID().uuidString).md")
        let hugeURL = tmpDir.appendingPathComponent("zk_huge_\(UUID().uuidString).md")
        let validURL = tmpDir.appendingPathComponent("zk_valid_\(UUID().uuidString).md")
        defer {
            try? FileManager.default.removeItem(at: emptyURL)
            try? FileManager.default.removeItem(at: hugeURL)
            try? FileManager.default.removeItem(at: validURL)
        }
        FileManager.default.createFile(atPath: emptyURL.path, contents: Data())
        lab.loadMarkdownFile(at: emptyURL)
        XCTAssertNotNil(lab.lastFileError, "0-byte Markdown file must be rejected with visible error feedback")

        // Verify error banner renders EVEN when search query is populated and at narrow 820pt split width!
        lab.searchEditor.setText("pageCache")
        for w: CGFloat in [1280, 820] {
            ctx.beginFrame(viewportPt: CGSize(width: w, height: 640), scale: 2.0, isLightMode: false, time: 0)
            lab.buildScene(ctx: ctx, rect: CGRect(x: 0, y: 62, width: w, height: 578), hoveredID: nil, showSwiftUITwin: w == 820, isIdleSuspended: false, showCaret: false, device: dev)
            let errScene = ctx.finishScene()
            XCTAssertTrue(errScene.hitRegions.contains(where: { $0.id == "lab3_dismiss_file_error" }), "File rejection banner must render visibly at \(w)pt even when search is populated")
        }
        XCTAssertTrue(lab.handleAction(id: "lab3_dismiss_file_error"))
        XCTAssertNil(lab.lastFileError)

        FileManager.default.createFile(atPath: hugeURL.path, contents: Data())
        let fh = try FileHandle(forWritingTo: hugeURL)
        try fh.truncate(atOffset: UInt64(Markdown100MBLab.maxSupportedFileBytes) + 1)
        try fh.close()
        let hugeAttrs = try FileManager.default.attributesOfItem(atPath: hugeURL.path)
        let hugeSize = (hugeAttrs[.size] as? NSNumber)?.intValue ?? 0
        XCTAssertGreaterThan(hugeSize, Markdown100MBLab.maxSupportedFileBytes, "Sparse test file must genuinely exceed 1 GiB limit")
        lab.loadMarkdownFile(at: hugeURL)
        XCTAssertNotNil(lab.lastFileError, ">1 GiB Markdown file must be rejected with visible error feedback")

        try Data("# Valid Custom File\n\nParagraph text.\n".utf8).write(to: validURL)
        lab.loadMarkdownFile(at: validURL)
        XCTAssertNil(lab.lastFileError, "Valid custom Markdown file must clear error state and load cleanly")
        XCTAssertTrue(lab.isCustomFile)
    }

    // 28. Shatter settled intact renders as 1 seamless card (zero internal grid seams) & exploded emits 144 unique spatially ordered UV shards!
    @MainActor
    func testShatter16x9UVSlicesAreUniqueAndOrdered() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let lab = BeyondCoreAnimationLab()
        lab.mode = .shardDissolve
        lab.isDisintegrated = false
        let stage = CGRect(x: 0, y: 62, width: 1280, height: 758)

        // 1. Settled intact: must render as 1 continuous card with ZERO internal shard seams!
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, device: dev)
        let intactScene = ctx.finishScene()
        XCTAssertEqual(intactScene.layerQuads[RenderLayer.cards.rawValue].count, 1, "Settled intact photo must render as 1 continuous card to prevent internal antialiasing seams")
        let (intactImg, _) = try comp.encodeOffscreen(scene: intactScene)
        XCTAssertEqual(intactImg.width, 2560)

        // 2. Exploded: must emit all 16x9 = 144 unique spatially ordered UV slices!
        _ = lab.handleAction(id: "lab7_toggle_shatter")
        _ = lab.step(dt: 1.0 / 60.0, viewportPt: CGSize(width: 1280, height: 820), now: 0.1)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0.1)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, pointerPt: nil, device: dev)
        let scene = ctx.finishScene()
        let cards = scene.layerQuads[RenderLayer.cards.rawValue]
        XCTAssertEqual(cards.count, 144, "Shatter must emit exactly 16x9 = 144 photo shards when exploded")

        var seen = Set<String>()
        for row in 0..<9 {
            for col in 0..<16 {
                let idx = row * 16 + col
                let uv = cards[idx].instance.uvRect
                XCTAssertLessThan(uv.x, uv.z)
                XCTAssertLessThan(uv.y, uv.w)
                XCTAssertGreaterThanOrEqual(uv.x, -0.001)
                XCTAssertLessThanOrEqual(uv.z, 1.001)
                XCTAssertGreaterThanOrEqual(uv.y, -0.001)
                XCTAssertLessThanOrEqual(uv.w, 1.001)
                if col > 0 {
                    let prevU1 = cards[idx - 1].instance.uvRect.z
                    XCTAssertEqual(uv.x, prevU1, accuracy: 0.0005, "Adjacent horizontal shards must share exact UV seam")
                }
                if row > 0 {
                    let prevV1 = cards[idx - 16].instance.uvRect.w
                    XCTAssertEqual(uv.y, prevV1, accuracy: 0.0005, "Adjacent vertical shards must share exact UV seam")
                }
                seen.insert(String(format: "%.4f,%.4f,%.4f,%.4f", uv.x, uv.y, uv.z, uv.w))
            }
        }
        XCTAssertEqual(seen.count, 144, "Every single one of the 144 shards must carry a unique UV slice")
    }

    // 29. Compositor submission flag + REAL ⌘K lifecycle: focus restoration, visual selection == Return parity, & Blind Test SwiftUI host!
    @MainActor
    func testCompositorTracksSubmissionFlagAndBlindTestHidesUnderCommandPalette() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        XCTAssertFalse(PerfMetrics().wasSubmitted, "Unsubmitted default PerfMetrics must report wasSubmitted == false")
        ctx.beginFrame(viewportPt: CGSize(width: 320, height: 240), scale: 2.0, isLightMode: false, time: 0)
        ctx.addRect(CGRect(x: 20, y: 20, width: 100, height: 100), fill: SIMD4(0.2, 0.5, 0.9, 1))
        let (_, m) = try comp.encodeOffscreen(scene: ctx.finishScene())
        XCTAssertTrue(m.wasSubmitted, "Completed offscreen Metal encode must report wasSubmitted == true")

        // A. Real ⌘K open -> 0-match Return & Escape dismissal MUST restore underlying Text editor focus!
        let textModel = SwiftUIComparisonModel()
        let textCtrl = ShowcaseController(swiftUIModel: textModel)
        textCtrl.switchTab(.textImeAccessibility)
        textCtrl.focusedEditorID = "lab4_main_editor"
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0)
        textCtrl.buildScene(ctx: ctx, viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        _ = ctx.finishScene()
        XCTAssertEqual(textCtrl.activeTextInputContext?.id, "lab4_main_editor")

        // Open via REAL ⌘K keyDown; pressing ⌘F while palette is open must NOT hijack underlying Text focus!
        XCTAssertTrue(textCtrl.handleKeyDown(KeyEvent(keyCode: 40, characters: "k", charactersIgnoringModifiers: "k", modifiers: .command)))
        XCTAssertTrue(textCtrl.showCommandPalette)
        XCTAssertEqual(textCtrl.focusedEditorID, "cmd_palette_input")
        XCTAssertTrue(textCtrl.handleKeyDown(KeyEvent(keyCode: 3, characters: "f", charactersIgnoringModifiers: "f", modifiers: .command)))
        XCTAssertEqual(textCtrl.focusedEditorID, "cmd_palette_input", "⌘F while Command Palette is open must not mutate underlying Text editor focus")
        textCtrl.mutateActiveTextEditor { $0.insertText("nonexistent_xyz") }
        textCtrl.handleTextInputSubmit()
        XCTAssertFalse(textCtrl.showCommandPalette)
        XCTAssertEqual(textCtrl.focusedEditorID, "lab4_main_editor", "Dismissing ⌘K via 0-match Return must restore underlying Text editor focus")
        // Rebuild frame & verify activeTextInputContext resolves and accepts continued typing!
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0.1)
        textCtrl.buildScene(ctx: ctx, viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        _ = ctx.finishScene()
        XCTAssertEqual(textCtrl.activeTextInputContext?.id, "lab4_main_editor")
        let beforeLen = textCtrl.mainEditor.text.count
        textCtrl.mutateActiveTextEditor { $0.insertText("!") }
        XCTAssertEqual(textCtrl.mainEditor.text.count, beforeLen + 1, "Continued typing after ⌘K dismiss must insert into mainEditor")

        // Repeat with Escape dismissal!
        XCTAssertTrue(textCtrl.handleKeyDown(KeyEvent(keyCode: 40, characters: "k", charactersIgnoringModifiers: "k", modifiers: .command)))
        XCTAssertTrue(textCtrl.handleKeyDown(KeyEvent(keyCode: 53, characters: "", charactersIgnoringModifiers: "", modifiers: [])))
        XCTAssertFalse(textCtrl.showCommandPalette)
        XCTAssertEqual(textCtrl.focusedEditorID, "lab4_main_editor", "Dismissing ⌘K via Escape must restore underlying Text editor focus")

        // B. Hovering a palette command MUST match visual highlight AND Return execution!
        XCTAssertTrue(textCtrl.handleKeyDown(KeyEvent(keyCode: 40, characters: "k", charactersIgnoringModifiers: "k", modifiers: .command)))
        textCtrl.handleHover(id: "cmd_tab_5", pointerPt: nil) // Collection Grid
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0.2)
        textCtrl.buildScene(ctx: ctx, viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, hoveredID: "cmd_tab_5", focusedID: nil, pointerPt: nil)
        let palScene = ctx.finishScene()
        let selectedRows = palScene.hitRegions.filter { $0.id.hasPrefix("cmd_") && $0.id != "cmd_palette_input" && $0.isSelected }
        XCTAssertEqual(selectedRows.map(\.id), ["cmd_tab_5"], "Only the hovered/active palette row may be visually highlighted")
        textCtrl.handleTextInputSubmit()
        XCTAssertEqual(textCtrl.activeTab, .collectionGrid, "Pressing Return must activate the exact visually highlighted command")

        // C. Blind Test with REAL NSHostingView unmount/remount callback + native ZeroKitCanvasView NSEvent routing!
        if #available(macOS 26.0, *) {
            let win = ZeroKitWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820), title: "BlindTestVerify")
            let model = SwiftUIComparisonModel()
            let ctrl = ShowcaseController(swiftUIModel: model)
            ctrl.hostWindow = win
            let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), device: dev)
            canvas.controller = ctrl
            ctrl.canvasView = canvas
            let swiftUIHost = NSHostingView(rootView: SwiftUIComparisonView(model: model))
            swiftUIHost.frame = canvas.bounds
            win.contentView = canvas
            // Wire the exact production removal/remount callback from main.swift!
            ctrl.onSwiftUIModeChanged = { mode in
                if mode == .hidden {
                    swiftUIHost.removeFromSuperview()
                } else if swiftUIHost.superview == nil {
                    canvas.addSubview(swiftUIHost)
                }
            }

            ctrl.activeTab = .liquidGlassMedia
            ctrl.glassBlindTest = true
            ctrl.glassBlindRevealed = false
            ctrl.syncSwiftUITwin()
            XCTAssertEqual(model.mode, .nativeGlassAB)
            XCTAssertTrue(swiftUIHost.superview === canvas, "SwiftUI host must be mounted during Blind Test")

            // Open via REAL NSEvent routed through ZeroKitCanvasView.keyDown(with:) -> BOTH substrates hide & host unmounts!
            let cmdK = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: win.windowNumber, context: nil, characters: "k",
                charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40
            ))
            canvas.keyDown(with: cmdK)
            XCTAssertTrue(ctrl.showCommandPalette)
            XCTAssertEqual(model.mode, .hidden)
            XCTAssertNil(swiftUIHost.superview, "Opening ⌘K via native NSEvent must unmount SwiftUI Blind Test host")
            let hiddenSnap = try canvas.captureHeadlessSnapshot()
            XCTAssertNil(hiddenSnap.scene.namedRectsPt["lab2_liquid_glass_deck"], "Opening ⌘K during an unrevealed Blind Test must hide ZeroKit's Metal glass substrate symmetrically with SwiftUI")

            // Type zero-match query via native insertText & submit via native Return doCommand -> MUST dismiss & remount host!
            canvas.insertText("zzzzzz", replacementRange: NSRange(location: NSNotFound, length: 0))
            canvas.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            XCTAssertFalse(ctrl.showCommandPalette)
            XCTAssertEqual(model.mode, .nativeGlassAB, "Dismissing ⌘K via native Return with 0 matches must restore SwiftUI Blind Test host cleanly")
            XCTAssertTrue(swiftUIHost.superview === canvas, "Dismissing ⌘K via native Return must remount SwiftUI Blind Test host")
        }
    }

    // 30. Living Reflow renders 100% of all words across EVERY window size (820x560 through 1280x820) & multiple orb positions!
    @MainActor
    func testLivingReflowRendersEveryWordAtFullAndMinimumWindowSize() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: atlas)
        let motion = BeyondCoreAnimationLab()
        motion.mode = .reflow
        let lab = LivingTextAndXRayLab()
        lab.subMode = .livingText

        let sizes: [CGSize] = [
            CGSize(width: 820, height: 560),
            CGSize(width: 820, height: 640),
            CGSize(width: 956, height: 696),
            CGSize(width: 1024, height: 720),
            CGSize(width: 1200, height: 750),
            CGSize(width: 1280, height: 820)
        ]
        for size in sizes {
            let content = CGRect(x: 0, y: 62, width: size.width, height: size.height - 62)
            ctx.beginFrame(viewportPt: size, scale: 2.0, isLightMode: false, time: 0)
            motion.buildScene(ctx: ctx, rect: content, hoveredID: nil, pointerPt: nil, device: dev)
            // Test both center-gutter orb AND shifted off-center orb!
            for orbXFrac: Float in [0.50, 0.35, 0.65] {
                lab.orbCenter = SIMD2<Float>(Float(motion.stageRectPt.minX) + Float(motion.stageRectPt.width) * orbXFrac, Float(motion.stageRectPt.midY))
                ctx.beginFrame(viewportPt: size, scale: 2.0, isLightMode: false, time: 0)
                lab.buildEmbeddedLivingText(ctx: ctx, bar: motion.lastBarRectPt, stage: motion.stageRectPt, hoveredID: nil)
                _ = ctx.finishScene()
                XCTAssertGreaterThan(lab.totalWordCount, 250)
                XCTAssertEqual(lab.lastRenderedWordCount, lab.totalWordCount, "Every single word must render at \(size) (orbX=\(orbXFrac)) without silent paragraph loss")
            }
        }
        // Verify physics/hit-test orbRadius syncs to the compact preset visual orb radius at 820x560!
        let minSize = CGSize(width: 820, height: 560)
        let minContent = CGRect(x: 0, y: 62, width: minSize.width, height: minSize.height - 62)
        ctx.beginFrame(viewportPt: minSize, scale: 2.0, isLightMode: false, time: 0)
        motion.buildScene(ctx: ctx, rect: minContent, hoveredID: nil, pointerPt: nil, device: dev)
        lab.orbCenter = SIMD2<Float>(Float(motion.stageRectPt.midX), Float(motion.stageRectPt.midY))
        ctx.beginFrame(viewportPt: minSize, scale: 2.0, isLightMode: false, time: 0)
        lab.buildEmbeddedLivingText(ctx: ctx, bar: motion.lastBarRectPt, stage: motion.stageRectPt, hoveredID: nil)
        _ = ctx.finishScene()
        XCTAssertLessThan(lab.orbRadius, 55.0, "Compact 820x560 Reflow preset must update orbRadius to match visual orb size")
        let farPt = CGPoint(x: CGFloat(lab.orbCenter.x + lab.orbRadius + 20), y: CGFloat(lab.orbCenter.y))
        XCTAssertFalse(lab.isNearOrb(pointPt: farPt), "Hit-testing must respect the active preset's visual orb radius")
    }

    // 31. Markdown selection stays anchored in stable document coordinates across virtualization scroll & copy!
    @MainActor
    func testMarkdownSelectionRemainsExactAfterScrollingFarAway() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: atlas)
        let lab = Markdown100MBLab(initialPreset: .mb10, startInFeed: false)
        let stage = CGRect(x: 0, y: 62, width: 1280, height: 758)

        // Frame 1 at top of document (offset 0)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, showCaret: false, device: dev)
        _ = ctx.finishScene()
        guard let firstLine = lab.textSelection.lines.first(where: { $0.text.count > 12 }) else {
            XCTFail("Expected selectable lines in 10 MB Markdown view")
            return
        }
        let startPt = CGPoint(x: firstLine.rectPt.minX + 4, y: firstLine.rectPt.midY)
        let endPt = CGPoint(x: firstLine.rectPt.maxX - 4, y: firstLine.rectPt.midY)
        XCTAssertTrue(lab.textSelection.beginDrag(at: startPt, atlas: atlas))
        lab.textSelection.updateDrag(at: endPt, atlas: atlas)
        lab.textSelection.endDrag()
        let selectedBeforeScroll = lab.selectedDocumentText()
        XCTAssertFalse(selectedBeforeScroll.isEmpty)
        XCTAssertFalse(lab.textSelection.selectionRects(atlas: atlas).isEmpty)

        // Scroll far down (completely virtualizing the originally selected block off-screen!)
        lab.scroll.snapTo(min(lab.scroll.maxOffset, 120_000))
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0.1)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, showCaret: false, device: dev)
        _ = ctx.finishScene()

        // 1. Must NOT highlight unrelated lines at the new scroll position!
        XCTAssertTrue(lab.textSelection.selectionRects(atlas: atlas).isEmpty, "Scrolling far away must not highlight unrelated virtualized lines")
        // 2. Copying (⌘C) must still return the EXACT originally selected document text!
        XCTAssertEqual(lab.selectedDocumentText(), selectedBeforeScroll, "Copying after scrolling away must resolve the exact original document selection")

        // 3. Scroll back to top -> highlight must reappear cleanly on the original block!
        lab.scroll.snapTo(0)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0.2)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, showCaret: false, device: dev)
        _ = ctx.finishScene()
        XCTAssertFalse(lab.textSelection.selectionRects(atlas: atlas).isEmpty, "Scrolling back to the original block must restore its selection highlight")

        // 4. Pixel-exact styled-run drag across a padded inline `pageCache` code chip must copy exact "pageCache" (NOT "ageCache")!
        if let codeLine = lab.textSelection.lines.first(where: { $0.runs.contains(where: { $0.text == "pageCache" }) }),
           let codeRun = codeLine.runs.first(where: { $0.text == "pageCache" }) {
            let glyphStart = codeLine.rectPt.minX + codeRun.xOffsetPt + codeRun.textInsetPt
            let glyphWidth = atlas.measureWidth(text: codeRun.text, role: codeRun.role, sizePt: codeRun.sizePt)
            XCTAssertTrue(lab.textSelection.beginDrag(at: CGPoint(x: glyphStart + 0.5, y: codeLine.rectPt.midY), atlas: atlas))
            lab.textSelection.updateDrag(at: CGPoint(x: glyphStart + glyphWidth - 0.5, y: codeLine.rectPt.midY), atlas: atlas)
            lab.textSelection.endDrag()
            XCTAssertEqual(lab.selectedDocumentText(), "pageCache", "Dragging across actual rendered inline code chip glyphs must copy exact 'pageCache'")
            // Must remain exact after scrolling far away too!
            lab.scroll.snapTo(min(lab.scroll.maxOffset, 120_000))
            ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0.3)
            lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, showCaret: false, device: dev)
            _ = ctx.finishScene()
            XCTAssertEqual(lab.selectedDocumentText(), "pageCache", "Exact inline code chip selection must persist across virtualization")
        } else {
            XCTFail("Expected visible rich line containing inline code chip 'pageCache'")
        }

        // 5. Large multi-thousand-block selection (>8,192 blocks) must NOT silently truncate the final block!
        let targetEndBlock = 8_200
        let lastBlockText = try XCTUnwrap(lab.plainBlockText(at: targetEndBlock))
        lab.textSelection.anchor = TextSelectionAnchor(blockIndex: 0, utf16Offset: 0)
        lab.textSelection.head = TextSelectionAnchor(blockIndex: targetEndBlock, utf16Offset: (lastBlockText as NSString).length)
        let hugeCopy = lab.selectedDocumentText()
        XCTAssertTrue(hugeCopy.hasSuffix(lastBlockText), "Large selection spanning 8,201 blocks must include the final block without silent truncation")
    }

    // 33. Exact Markdown chunk height / locateBlock / blockTopY / search navigation & end-of-doc reachability on 512 short bullets + 10 MB corpus!
    @MainActor
    func testMarkdownChunkHeightsMatchBlockPositionsForSearchNavigationAndDocumentEnd() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: atlas)

        // A. Reproduce 512 short bullet items (- item 001 .. - item 512) at 840pt reading width
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("zk_bullets_\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        let bullets = (1...512).map { String(format: "- item %03d", $0) }.joined(separator: "\n")
        try Data(bullets.utf8).write(to: tmpURL)

        let lab = Markdown100MBLab(initialPreset: .mb10, startInFeed: false)
        lab.loadMarkdownFile(at: tmpURL)
        XCTAssertEqual(lab.blocks.count, 512)
        let stage = CGRect(x: 0, y: 62, width: 1280, height: 758)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, showCaret: false, device: dev)
        _ = ctx.finishScene()

        // Every single block's blockTopY must round-trip through locateBlock with 0 drift (including chunk boundary 255/256/511)!
        for idx in 0..<lab.blocks.count {
            let y = lab.blockTopY(for: idx, widthPt: 840, fontScale: 1.0)
            let hit = lab.locateBlock(atY: y, widthPt: 840, fontScale: 1.0)
            XCTAssertEqual(hit.blockIndex, idx, "locateBlock(blockTopY(\(idx))) must resolve to exact block \(idx), got \(hit.blockIndex)")
        }

        // Search for "item 250" -> jumpToMatch -> block 249 MUST be inside the rendered visible block range!
        let matches = lab.runFullBufferSearchSync(query: "item 250")
        XCTAssertEqual(matches, 1)
        XCTAssertEqual(lab.searchMatchBlocks, [249])
        lab.jumpToMatch(delta: 0)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0.1)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, showCaret: false, device: dev)
        _ = ctx.finishScene()
        XCTAssertTrue(lab.lastVisibleBlockRange.contains(249), "Jumping to 'item 250' (block 249) must display block 249 inside visible range \(lab.lastVisibleBlockRange)")

        // Scroll to very bottom -> final block 511 ("item 512") MUST be reachable and visible!
        lab.scroll.snapTo(lab.scroll.maxOffset)
        ctx.beginFrame(viewportPt: CGSize(width: 1280, height: 820), scale: 2.0, isLightMode: false, time: 0.2)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, showCaret: false, device: dev)
        _ = ctx.finishScene()
        XCTAssertTrue(lab.lastVisibleBlockRange.contains(511), "Scrolling to maxOffset must reach final block 511; visible range was \(lab.lastVisibleBlockRange)")

        // B. Verify ALL 15,179 'pageCache' matches on the 10 MB built-in corpus resolve with ZERO overshoots!
        let lab10 = Markdown100MBLab(initialPreset: .mb10, startInFeed: false)
        lab10.recomputeChunkPrefixSums(widthPt: 840, fontScale: 1.0)
        let hitCount = lab10.runFullBufferSearchSync(query: "pageCache")
        XCTAssertGreaterThan(hitCount, 5_000)
        for bIdx in lab10.searchMatchBlocks {
            let y = lab10.blockTopY(for: bIdx, widthPt: 840, fontScale: 1.0)
            let hit = lab10.locateBlock(atY: y, widthPt: 840, fontScale: 1.0)
            XCTAssertEqual(hit.blockIndex, bIdx, "10 MB match block \(bIdx) must not overshoot on locateBlock")
        }
    }

    // 32. Motion controls NEVER overlap at 820pt minimum width & exploded Shatter settles to 0 Hz under a stationary pointer!
    @MainActor
    func testMotionToolbarHasZeroOverlapAt820ptAndShatterSettlesUnderStationaryPointer() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: atlas)
        let motion = BeyondCoreAnimationLab()
        let living = LivingTextAndXRayLab()
        let minVP = CGSize(width: 820, height: 560)
        let content = CGRect(x: 0, y: 62, width: minVP.width, height: minVP.height - 62)

        for mode in BeyondCoreAnimationLab.Mode.allCases {
            motion.mode = mode
            ctx.beginFrame(viewportPt: minVP, scale: 2.0, isLightMode: false, time: 0)
            motion.buildScene(ctx: ctx, rect: content, hoveredID: nil, pointerPt: nil, device: dev)
            if mode == .reflow {
                living.buildEmbeddedLivingText(ctx: ctx, bar: motion.lastBarRectPt, stage: motion.stageRectPt, hoveredID: nil)
            }
            let scene = ctx.finishScene()
            let toolbarHits = scene.hitRegions.filter { $0.rectPt.minY < motion.lastBarRectPt.maxY + 2 }
            XCTAssertGreaterThanOrEqual(toolbarHits.count, 5, "Mode \(mode.rawValue) must render mode tabs + action controls")
            for i in 0..<toolbarHits.count {
                for j in (i + 1)..<toolbarHits.count {
                    XCTAssertFalse(
                        toolbarHits[i].rectPt.intersects(toolbarHits[j].rectPt),
                        "Motion toolbar overlap in \(mode.rawValue) at 820pt between '\(toolbarHits[i].id)' (\(toolbarHits[i].rectPt)) and '\(toolbarHits[j].id)' (\(toolbarHits[j].rectPt))"
                    )
                }
            }
        }

        // Exploded Shatter with a stationary pointer parked on the floor MUST settle cleanly to inactive (0 Hz)!
        motion.mode = .shardDissolve
        ctx.beginFrame(viewportPt: minVP, scale: 2.0, isLightMode: false, time: 0)
        motion.buildScene(ctx: ctx, rect: content, hoveredID: nil, pointerPt: nil, device: dev)
        _ = ctx.finishScene()
        _ = motion.handleAction(id: "lab7_toggle_shatter")
        let stationaryPt = CGPoint(x: motion.stageRectPt.midX, y: motion.stageRectPt.maxY - 24)
        var t: CFTimeInterval = 0
        var stillActive = true
        for stepIdx in 0..<600 {
            t += 1.0 / 60.0
            if stepIdx == 0 {
                ctx.beginFrame(viewportPt: minVP, scale: 2.0, isLightMode: false, time: Float(t))
                motion.buildScene(ctx: ctx, rect: content, hoveredID: nil, pointerPt: stationaryPt, device: dev)
                _ = ctx.finishScene()
            }
            stillActive = motion.step(dt: 1.0 / 60.0, viewportPt: minVP, now: t)
            if !stillActive { break }
        }
        XCTAssertFalse(stillActive, "Exploded Shatter shards must settle to 0 Hz idle even when a stationary pointer rests over the floor")
    }

    func testAppleLiquidGlassCalibrationAndPixelParity() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        // Explicitly validate the 100% pure ZeroKitCore shader library (independent of test order).
        CompositorSharedResources.registerShaderOverride(nil)
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 640, height: 360)
        let cardRect = CGRect(x: 100, y: 82, width: 440, height: 196)

        // 1. Self-contained calibration assertions on synthetic ramps + color blocks (runs everywhere!)
        func renderRamp(isLight: Bool) throws -> [UInt8] {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0)
            ctx.backdrop.style = .solid
            ctx.backdrop.baseColor = SIMD4<Float>(0, 0, 0, 1)
            // 6 vertical color/gray bands behind the glass card
            let bands: [SIMD4<Float>] = [
                SIMD4<Float>(0.25, 0.25, 0.25, 1),
                SIMD4<Float>(0.50, 0.50, 0.50, 1),
                SIMD4<Float>(0.75, 0.75, 0.75, 1),
                SIMD4<Float>(1.00, 1.00, 1.00, 1),
                SIMD4<Float>(0.87, 0.50, 0.28, 1), // orange
                SIMD4<Float>(0.36, 0.58, 0.94, 1)  // blue
            ]
            let bw = vp.width / CGFloat(bands.count)
            for (i, col) in bands.enumerated() {
                ctx.addRect(CGRect(x: CGFloat(i) * bw, y: 0, width: bw + 1, height: vp.height), fill: col, layer: .baseChrome)
            }
            ctx.addSoftShadow(cardRect, radiusPt: 24, sigmaPt: 24, offsetYPt: 8, color: SIMD4<Float>(0, 0, 0, isLight ? 0.12 : 0.18), layer: .glassChrome)
            ctx.addLiquidGlass(cardRect, radiusPt: 24, layer: .glassChrome)
            let scene = ctx.finishScene()
            let (img, _) = try comp.encodeOffscreen(scene: scene)
            var rgba = [UInt8](repeating: 0, count: img.width * img.height * 4)
            let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            rgba.withUnsafeMutableBytes { ptr in
                if let c = CGContext(
                    data: ptr.baseAddress, width: img.width, height: img.height,
                    bitsPerComponent: 8, bytesPerRow: img.width * 4, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) {
                    c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
                }
            }
            return rgba
        }

        let darkBytes = try renderRamp(isLight: false)
        let lightBytes = try renderRamp(isLight: true)
        func pxRGB(_ bytes: [UInt8], x: Int, y: Int) -> (Float, Float, Float) {
            let off = (y * 1280 + x) * 4
            return (Float(bytes[off]) / 255.0, Float(bytes[off + 1]) / 255.0, Float(bytes[off + 2]) / 255.0)
        }

        // Verify Apple parabolic MaxLuma compression in Dark mode: white (1.0) compresses to <= 0.75 gray!
        let dGray50 = pxRGB(darkBytes, x: 320, y: 360)
        let dGray75 = pxRGB(darkBytes, x: 533, y: 360)
        let dWhite  = pxRGB(darkBytes, x: 746, y: 360)
        XCTAssertGreaterThan(dGray75.0, dGray50.0, "Dark glass 0.75 gray must exceed 0.50 gray")
        XCTAssertLessThanOrEqual(dWhite.0, dGray75.0 + 0.015, "Apple MaxLuma(0.35) parabolic compression must cap pure white at or below 0.75 gray")
        XCTAssertGreaterThan(dGray50.0, 0.38, "Dark glass 0.50 gray must match Apple's ~0.44 luminance")
        XCTAssertLessThan(dGray50.0, 0.50, "Dark glass 0.50 gray must stay below 0.50")

        // Verify Apple top rim highlight (CASDFKeyFillHighlightEffect + vibrantColorMatrix) lifts top edge over interior!
        let dTopEdge = pxRGB(darkBytes, x: 533, y: 164)
        let dBelowTop = pxRGB(darkBytes, x: 533, y: 196)
        XCTAssertGreaterThan(dTopEdge.0 - dBelowTop.0, 0.08, "Active Apple top specular rim must visibly lift top edge")

        // Verify Light Mode decoupled luminance/chrominance matrix preserves vivid orange saturation (R - B > 0.30)!
        let lOrange = pxRGB(lightBytes, x: 960, y: 360)
        let lGray50 = pxRGB(lightBytes, x: 320, y: 360)
        XCTAssertGreaterThan(lGray50.0, 0.72, "Light glass 0.50 gray must lift into Apple's ~0.78 luminous range")
        XCTAssertGreaterThan(lOrange.0 - lOrange.2, 0.30, "Light glass decoupled chroma matrix must preserve vivid orange tint without washout")

        // 2. When live-captured macOS 26/27 Apple ground-truth PNGs are provided via ZEROKIT_APPLE_GT_DIR, verify GPU MAE < 3.0 / 255!
        if let gtDir = ProcessInfo.processInfo.environment["ZEROKIT_APPLE_GT_DIR"],
           FileManager.default.fileExists(atPath: "\(gtDir)/tokyoDark_bg.png") {
            let scenes: [(String, Bool)] = [
                ("tokyoDark", true), ("tokyoLight", false), ("prismLight", false),
                ("rampDark", true), ("rampLight", false), ("gridDark", true)
            ]
            for (name, isDark) in scenes {
                guard let bgSrc = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(gtDir)/\(name)_bg.png") as CFURL, nil),
                      let bgCG = CGImageSourceCreateImageAtIndex(bgSrc, 0, nil),
                      let glSrc = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(gtDir)/\(name)_glass.png") as CFURL, nil),
                      let glCG = CGImageSourceCreateImageAtIndex(glSrc, 0, nil) else { continue }

                let w = bgCG.width, h = bgCG.height
                func rawBGRA(_ img: CGImage) -> [UInt8] {
                    var buf = [UInt8](repeating: 0, count: w * h * 4)
                    let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
                    buf.withUnsafeMutableBytes { ptr in
                        if let c = CGContext(
                            data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
                        ) {
                            c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                        }
                    }
                    return buf
                }
                let bgBytes = rawBGRA(bgCG)
                let glBytes = rawBGRA(glCG)

                let tDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
                tDesc.usage = [.shaderRead]
                tDesc.storageMode = .shared
                let bgTex = dev.makeTexture(descriptor: tDesc)!
                bgBytes.withUnsafeBytes { ptr in
                    bgTex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: ptr.baseAddress!, bytesPerRow: w * 4)
                }

                ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: !isDark, time: 0)
                ctx.backdrop.style = .solid
                ctx.addCard(CGRect(origin: .zero, size: vp), radiusPt: 0, borderWidthPt: 0, shadowStrength: 0, rgbaTexture: bgTex, layer: .cards)
                ctx.addSoftShadow(cardRect, radiusPt: 24, sigmaPt: 24, offsetYPt: 8, color: SIMD4<Float>(0, 0, 0, isDark ? 0.18 : 0.12), layer: .glassChrome)
                ctx.addLiquidGlass(cardRect, radiusPt: 24, layer: .glassChrome)
                let scene = ctx.finishScene()
                let (zkCG, _) = try comp.encodeOffscreen(scene: scene)
                let zkBytes = rawBGRA(zkCG)

                var sumAbs: Double = 0
                var sumSq: Double = 0
                var sumSigned: Double = 0
                var count: Double = 0
                var rimAbs: Double = 0
                var rimCount: Double = 0
                for y in 164..<556 {
                    for x in 200..<1080 {
                        let off = (y * w + x) * 4
                        let isRim = (y < 170 || y >= 550 || x < 206 || x >= 1074)
                        for ch in 0..<3 {
                            let diff = Double(zkBytes[off + ch]) - Double(glBytes[off + ch])
                            sumAbs += abs(diff)
                            sumSq += diff * diff
                            sumSigned += diff
                            count += 1
                            if isRim {
                                rimAbs += abs(diff)
                                rimCount += 1
                            }
                        }
                    }
                }
                let mae = sumAbs / count
                let rimMae = rimAbs / max(1, rimCount)
                let rmse = sqrt(sumSq / count)
                let bias = sumSigned / count
                print("GPU vs Apple GT [\(name)]: MAE=\(String(format: "%.2f", mae))/255  RimMAE=\(String(format: "%.2f", rimMae))/255  RMSE=\(String(format: "%.2f", rmse))/255  bias=\(String(format: "%+.2f", bias))/255")
                XCTAssertLessThan(mae, 0.80, "ZeroKit Metal GPU Liquid Glass must match Apple live GT within 0.80/255 MAE on \(name) (got \(mae))")
                XCTAssertLessThan(rimMae, 1.00, "ZeroKit Metal GPU Liquid Glass Rim ROI must match Apple live GT within 1.00/255 MAE on \(name) (got \(rimMae))")
            }
        }
    }

    // 35. Real GPU Zero-Blanking Torture Test + O(N/256) Reflow Verification on 100 MB Markdown!
    @MainActor
    func testMarkdown100MBZeroBlankingDuringTeleportAndFastScrub() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)

        let lab = Markdown100MBLab()
        lab.loadPreset(.mb100)
        XCTAssertGreaterThan(lab.rawUTF8.count, 95 * 1024 * 1024, "100 MB preset must generate >= 95 MB UTF-8")
        XCTAssertGreaterThan(lab.blocks.count, 300_000, "100 MB varied corpus must index > 300k blocks")

        // Verify true O(N/256) live resize reflow on 100 MB is sub-millisecond (even in debug builds < 5 ms!)
        lab.recomputeChunkPrefixSums(widthPt: 640, fontScale: 1.0)
        lab.recomputeChunkPrefixSums(widthPt: 520, fontScale: 1.15)
        print("100 MB O(N/256) chunk reflow (\(lab.blocks.count) blocks): \(String(format: "%.3f", lab.lastReflowMs)) ms")
        XCTAssertLessThan(lab.lastReflowMs, 5.0 * Self.ciTimeScale, "O(N/256) 100 MB reflow must stay well under 5 ms (got \(lab.lastReflowMs) ms)")

        // Render 24 violent teleport & fast-scrub frames on real Metal GPU and verify ZERO blank frames
        // by inspecting GPU readback pixels across top, middle, and bottom thirds of the reading viewport!
        let vp = CGSize(width: 960, height: 640)
        let stage = CGRect(x: 0, y: 54, width: 960, height: 550)
        let jumpFractions: [Float] = [
            0.0, 0.99, 0.12, 0.87, 0.50, 1.0, 0.01, 0.95,
            0.25, 0.75, 0.33, 0.66, 0.05, 0.98, 0.42, 0.58,
            0.15, 0.85, 0.22, 0.78, 0.48, 0.52, 0.995, 0.0
        ]

        // Warm up initial extent
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, device: dev)
        _ = ctx.finishScene()
        lab.blankFrameCount = 0

        for (stepIdx, frac) in jumpFractions.enumerated() {
            lab.scroll.snapTo(lab.scroll.maxOffset * frac)
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: Float(stepIdx) * 0.016)
            ctx.backdrop.style = .solid
            lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, device: dev)
            let scene = ctx.finishScene()
            XCTAssertFalse(lab.lastVisibleBlockRange.isEmpty, "Teleport \(frac) must emit visible blocks")

            let (cgImg, _) = try comp.encodeOffscreen(scene: scene)
            let w = cgImg.width
            let h = cgImg.height
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            rgba.withUnsafeMutableBytes { ptr in
                if let c = CGContext(
                    data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                ) {
                    c.draw(cgImg, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            let x0 = Int(Double(w) * 0.15)
            let x1 = Int(Double(w) * 0.85)
            let yA = Int(Double(h) * 0.22)
            let yB = Int(Double(h) * 0.44)
            let yC = Int(Double(h) * 0.66)
            let yD = Int(Double(h) * 0.88)
            let bandRanges: [(Int, Int)] = [(yA, yB), (yB, yC), (yC, yD)]
            var activeBands = 0
            for (by0, by1) in bandRanges {
                var litPixels = 0
                for y in stride(from: by0, to: by1, by: 2) {
                    for x in stride(from: x0, to: x1, by: 2) {
                        let off = (y * w + x) * 4
                        let luma = Int(rgba[off]) + Int(rgba[off + 1]) + Int(rgba[off + 2])
                        if luma > 135 { litPixels += 1 }
                    }
                }
                if litPixels >= 40 { activeBands += 1 }
            }
            XCTAssertGreaterThanOrEqual(activeBands, 2, "Frame \(stepIdx) at frac=\(frac) must render non-blank text across viewport bands (got \(activeBands)/3)")
        }
        XCTAssertEqual(lab.blankFrameCount, 0, "ZeroKit 100 MB Markdown must report 0 blank frames across all 24 violent teleports")
        lab.releaseHeavyBufferIfNeeded()
    }

    // 36. Verify FrameTimingRing, idle purge recovery, and CJK IME selectedRange safety
    @MainActor
    func testIdlePurgeCaretSettleAndTimingRing() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let atlas = comp.atlas

        // 1. Precompiled `.metallib` loaded cleanly (zero runtime MSL parse/compile!)
        XCTAssertTrue(comp.resources.precompiledMetallibLoaded, "ZeroKitCore must load build-time precompiled ZeroKit.metallib")

        // 2. FrameTimingRing p50 / p95 / p99 + dropped frame detection
        let ring = FrameTimingRing()
        var t: CFTimeInterval = 100.0
        for i in 0..<40 {
            ring.recordSubmission(cpuMs: 0.4, gpuMs: 1.8, drawableWaitMs: 0.3)
            let dt = (i == 39) ? 0.022 : 0.00833 // 22ms at 120Hz (8.333ms) = 2 missed VSync deadlines
            t += dt
            ring.recordPresented(time: t, expectedVsyncMs: 8.333)
        }
        let summary = ring.summary()
        XCTAssertEqual(summary.sampleCount, 40)
        XCTAssertEqual(summary.droppedFrames, 2)
        XCTAssertGreaterThan(summary.p99PresentedMs, 20.0)
        XCTAssertLessThan(summary.p50PresentedMs, 9.0)

        // 2. GlyphAtlas volatile purgeable -> re-rasterize recovery + Compositor idle memory reclaim
        _ = atlas.shapeLine(text: "ZeroKit Optical Smoothing 1234", role: .regular, sizePt: 14, scale: 2.0)
        XCTAssertGreaterThan(atlas.cachedGlyphCount, 0)
        comp.enterIdleMemoryReclaim()
        comp.wakeFromIdleMemoryReclaim()
        let runAfterWake = atlas.shapeLine(text: "ZeroKit Optical Smoothing 1234", role: .regular, sizePt: 14, scale: 2.0)
        XCTAssertFalse(runAfterWake.glyphs.isEmpty, "GlyphAtlas must stay usable immediately after idle purgeable wake")

        // 3. ZeroKitCanvasView NSTextInputClient.selectedRange() never returns NSNotFound (CJK IME safety)
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), device: dev)
        XCTAssertNotEqual(canvas.selectedRange().location, NSNotFound, "selectedRange() must return (0,0) rather than NSNotFound when unfocused")
    }

    /// Verifies full lazy VoiceOver AX hierarchy on `Lists` (both 100k Feed AXList->AXRow and
    /// 10 MB Markdown AXScrollArea->AXHeading/AXStaticText/Copy AXButton) with zero overhead when unqueried.
    @MainActor
    func testListsFullVoiceOverAccessibilityHierarchyAndValues() throws {
        let dev = try requireMetalDevice()
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1120, height: 760), device: dev)
        let ctrl = ShowcaseController(swiftUIModel: SwiftUIComparisonModel())
        ctrl.activeTab = .virtualFeedPinch
        ctrl.canvasView = canvas
        canvas.controller = ctrl
        win.contentView = canvas

        // 1. Render 100k Feed mode — strictly lazy AX bridge must have 0 builds until queried!
        ctrl.lab3Markdown.switchMode(.feed100k)
        XCTAssertTrue(canvas.renderNowSynchronously(settleIdle: true))
        XCTAssertEqual(canvas.axBridge.axBuildCount, 0, "AX tree must stay strictly lazy (0 builds) when VoiceOver has not queried it")

        let feedTop = canvas.axBridge.children().compactMap { $0 as? ZeroKitAXElement }
        XCTAssertEqual(canvas.axBridge.axBuildCount, 1)
        let feedContainer = feedTop.first { $0.regionID == "lab3_feed" }
        XCTAssertNotNil(feedContainer, "100k Activity Feed must expose AXList container `lab3_feed`")
        XCTAssertEqual(feedContainer?.accessibilityRole(), .list)
        let feedRows = (feedContainer?.accessibilityChildren() as? [ZeroKitAXElement]) ?? []
        XCTAssertGreaterThanOrEqual(feedRows.count, 3, "AXList container must expose visible AXRow children")
        XCTAssertEqual(feedRows.first?.accessibilityRole(), .row)
        XCTAssertFalse((feedRows.first?.accessibilityValue() as? String ?? "").isEmpty, "AXRow must expose readable text value")

        // 2. Switch to 10 MB Markdown mode — must expose AXScrollArea -> AXHeading + AXStaticText + Copy AXButton!
        ctrl.lab3Markdown.switchMode(.doc10MB)
        XCTAssertTrue(canvas.renderNowSynchronously(settleIdle: true))
        let mdTop = canvas.axBridge.children().compactMap { $0 as? ZeroKitAXElement }
        let docContainer = mdTop.first { $0.regionID == "lab3_document" }
        XCTAssertNotNil(docContainer, "Markdown list must expose AXScrollArea container `lab3_document`")
        XCTAssertEqual(docContainer?.accessibilityRole(), .scrollArea)

        let docChildren = (docContainer?.accessibilityChildren() as? [ZeroKitAXElement]) ?? []
        let headings = docChildren.filter { $0.accessibilityRole()?.rawValue == "AXHeading" }
        let staticTexts = docChildren.filter { $0.accessibilityRole() == .staticText }
        XCTAssertGreaterThanOrEqual(headings.count, 1, "Markdown AXScrollArea must expose visible AXHeading elements")
        XCTAssertGreaterThanOrEqual(staticTexts.count, 2, "Markdown AXScrollArea must expose paragraph/quote/bullet/code AXStaticText elements")
        for st in staticTexts {
            XCTAssertGreaterThan(st.accessibilityNumberOfCharacters(), 0, "Every staticText block must report non-zero characters to VoiceOver")
            XCTAssertFalse((st.accessibilityString(for: NSRange(location: 0, length: min(12, st.accessibilityNumberOfCharacters()))) ?? "").isEmpty)
        }

        // 3. Passive AXScrollArea / AXStaticText must NEVER intercept pointer hit-testing on interactive buttons!
        if let scene = canvas.lastScene,
           let copyHit = scene.hitRegions.first(where: { $0.id.hasPrefix("lab3_copy_") }) {
            let center = CGPoint(x: copyHit.rectPt.midX, y: copyHit.rectPt.midY)
            let pointerWinner = scene.hitTest(pointPt: center)
            XCTAssertEqual(pointerWinner?.id, copyHit.id, "Interactive Copy button must win pointer hitTest over passive AXScrollArea/AXStaticText")
        }

        // 4. scrollRegionToVisible scrolls document cleanly when VoiceOver focuses a far block
        let prevOffset = ctrl.lab3Markdown.scroll.offset
        XCTAssertTrue(ctrl.scrollRegionToVisible(regionID: "md_b_200", viewportPt: CGSize(width: 960, height: 640)))
        XCTAssertGreaterThan(ctrl.lab3Markdown.scroll.offset, prevOffset + 500, "scrollRegionToVisible must jump scroll offset to target block")
    }

    // 38. Verify Lists scrollbar knob preserves grab-offset and freezes dragMaxOffset (0 late shift while holding!)
    @MainActor
    func testListsScrollbarKnobGrabAndHoldHasZeroLateShift() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let lab = Markdown100MBLab(initialPreset: .mb10, startInFeed: false)
        let vp = CGSize(width: 960, height: 640)
        let stage = CGRect(x: 0, y: 54, width: 960, height: 550)

        // Render initial frame at top (offset = 0)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, device: dev)
        _ = ctx.finishScene()

        // Track X is at stage.maxX - 12 (width 8 -> midX = stage.maxX - 8), thumb starts at listClip.minY + 6
        let trackX = stage.maxX - 8
        let thumbMidY = stage.minY + 56 + 6 + 16 // middle of the 32pt thumb at top
        let offsetBeforeGrab = lab.scroll.offset
        XCTAssertTrue(lab.handlePointerDown(pointPt: CGPoint(x: trackX, y: thumbMidY)))
        XCTAssertEqual(lab.scroll.offset, offsetBeforeGrab, accuracy: 0.01, "Grabbing the middle of the knob must NOT jump scroll.offset")

        // Drag knob to ~45% down the track, then render so newly visible Markdown blocks patch totalContentHeight
        let targetDragY = stage.minY + 56 + 240
        lab.handlePointerDrag(pointPt: CGPoint(x: trackX, y: targetDragY))
        let offsetAfterDrag = lab.scroll.offset
        XCTAssertGreaterThan(offsetAfterDrag, 10_000, "Dragging knob halfway down 10 MB doc must scroll deep into document")

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.016)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, device: dev)
        _ = ctx.finishScene()

        // Simulate holding the knob down: another frame + repeated held-pointer drag at same Y must produce ZERO shift!
        lab.handlePointerDrag(pointPt: CGPoint(x: trackX, y: targetDragY))
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.032)
        lab.buildScene(ctx: ctx, rect: stage, hoveredID: nil, showSwiftUITwin: false, isIdleSuspended: false, device: dev)
        _ = ctx.finishScene()

        XCTAssertEqual(lab.scroll.offset, offsetAfterDrag, accuracy: 0.01, "Holding the knob down after exact height patching must produce ZERO late scroll shift")
        lab.handlePointerUp()
        XCTAssertEqual(lab.scroll.offset, offsetAfterDrag, accuracy: 0.01, "Releasing the knob must NOT shift scroll.offset")
    }

    // 39. Verify 1:1 macOS 27 Controls lab press-tracking, discrete ticks, Pop-Up Menu, and SwiftUI sync
    @MainActor
    func testMacOS27ControlsLabInteractionsPopUpMenuAndBidirectionalSync() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)
        let ctx = RenderContext(atlas: comp.atlas)
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.activeTab = .macOSControls
        let vp = CGSize(width: 1280, height: 820)

        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let scene = ctx.finishScene()

        // 1. Authentic AppKit button press-cancel: mouseDown inside Primary, mouseUp outside -> 0 clicks!
        let primaryHit = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_btn_primary" })
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: primaryHit.rectPt.midX, y: primaryHit.rectPt.midY), scene: scene))
        ctrl.lab11Controls.handlePointerUp(pointPt: CGPoint(x: 10, y: 10), scene: scene)
        XCTAssertEqual(ctrl.lab11Controls.buttonClicks, 0, "Releasing pointer outside pressed button must cancel click like NSButton")

        // 2. Press & release inside Primary -> increments clicks and syncs to SwiftUI model
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: primaryHit.rectPt.midX, y: primaryHit.rectPt.midY), scene: scene))
        ctrl.lab11Controls.handlePointerUp(pointPt: CGPoint(x: primaryHit.rectPt.midX, y: primaryHit.rectPt.midY), scene: scene)
        XCTAssertEqual(ctrl.lab11Controls.buttonClicks, 1)
        XCTAssertEqual(model.ctrlButtonClicks, 1)

        // 3. Pop-Up button opens floating Metal menu; selecting item updates both Metal & SwiftUI
        let popHit = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_popup" })
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: popHit.rectPt.midX, y: popHit.rectPt.midY), scene: scene))
        XCTAssertTrue(ctrl.lab11Controls.isPopUpMenuOpen)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.016)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let menuScene = ctx.finishScene()
        let item2 = try XCTUnwrap(menuScene.hitRegions.first { $0.id == "ctrl_popup_item_2" })
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: item2.rectPt.midX, y: item2.rectPt.midY), scene: menuScene))
        XCTAssertFalse(ctrl.lab11Controls.isPopUpMenuOpen)
        XCTAssertEqual(ctrl.lab11Controls.popUpSelectedIndex, 2)
        XCTAssertEqual(model.ctrlPopUp, "SwiftUI")

        // 3b. Escape cancels a live drag through both Showcase routes; the later release commits nothing
        let lab = ctrl.lab11Controls
        let sliderRect = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_slider_cont" }).rectPt
        let swRect = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_sw_on" }).rectPt
        let escape = KeyEvent(keyCode: 53)
        let (startValue, startOn) = (lab.sliderContinuous, lab.switchOn)
        ctrl.lab15Blueprints.active = .controls
        for tab in [ctrl.activeTab, .blueprints] {
            ctrl.activeTab = tab
            let end = CGPoint(x: sliderRect.maxX - 6, y: sliderRect.midY)
            XCTAssertTrue(ctrl.handlePointerDown(pointPt: CGPoint(x: sliderRect.minX + 20, y: end.y), clickCount: 1, modifiers: []))
            XCTAssertTrue(ctrl.handlePointerDown(pointPt: end, clickCount: 1, modifiers: []), "Repeated down keeps the rollback value")
            XCTAssertGreaterThan(lab.sliderContinuous, 0.9)
            XCTAssertTrue(ctrl.handleKeyDown(escape))
            XCTAssertEqual(lab.sliderContinuous, startValue, accuracy: 1e-5)
            ctrl.handlePointerDrag(pointPt: end)
            ctrl.handlePointerUp(pointPt: end)
            XCTAssertEqual(lab.sliderContinuous, startValue, accuracy: 1e-5)

            let from = CGPoint(x: swRect.midX, y: swRect.midY)
            let to = CGPoint(x: from.x + (startOn ? -18 : 18), y: from.y)
            XCTAssertTrue(ctrl.handlePointerDown(pointPt: from, clickCount: 1, modifiers: []))
            ctrl.handlePointerDrag(pointPt: to)
            XCTAssertTrue(ctrl.handleKeyDown(escape))
            ctrl.handlePointerUp(pointPt: to)
            XCTAssertEqual(lab.switchOn, startOn)

            // Pressing a second control rolls back the first instead of stranding its preview
            let tickRect = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_slider_tick" }).rectPt
            let startStep = lab.sliderDiscreteStep
            XCTAssertTrue(ctrl.handlePointerDown(pointPt: end, clickCount: 1, modifiers: []))
            XCTAssertTrue(ctrl.handlePointerDown(pointPt: CGPoint(x: tickRect.maxX - 6, y: tickRect.midY), clickCount: 1, modifiers: []))
            XCTAssertEqual(lab.sliderContinuous, startValue, accuracy: 1e-5)
            XCTAssertEqual(lab.sliderDiscreteStep, 5)
            XCTAssertTrue(ctrl.handlePointerDown(pointPt: from, clickCount: 1, modifiers: []))
            XCTAssertEqual(lab.sliderDiscreteStep, startStep)
            XCTAssertTrue(ctrl.handleKeyDown(escape))

            // Escape releases a pressed button before closing the popover; the later release does not click
            ctrl.showTelemetryPopover = true
            let btn = CGPoint(x: primaryHit.rectPt.midX, y: primaryHit.rectPt.midY)
            let clicks = lab.buttonClicks
            XCTAssertTrue(lab.handlePointerDown(pointPt: btn, scene: scene))
            XCTAssertEqual(lab.pressedControlID, "ctrl_btn_primary")
            XCTAssertTrue(ctrl.handleKeyDown(escape))
            XCTAssertNil(lab.pressedControlID)
            XCTAssertTrue(ctrl.showTelemetryPopover)
            lab.handlePointerUp(pointPt: btn, scene: scene)
            XCTAssertEqual(lab.buttonClicks, clicks)
            XCTAssertTrue(ctrl.handleKeyDown(escape))
            XCTAssertFalse(ctrl.showTelemetryPopover)
        }

        // 3c. Blueprint drags also win Escape over the telemetry popover
        ctrl.lab15Blueprints.active = .formControls
        ctrl.activeTab = .blueprints
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.032)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let blur = try XCTUnwrap(ctx.finishScene().hitRegions.first { $0.id == "form.slider.blur" }).rectPt
        let form = ctrl.lab15Blueprints.formControls
        let startBlur = form.blurIntensity
        ctrl.showTelemetryPopover = true
        XCTAssertTrue(ctrl.handlePointerDown(pointPt: CGPoint(x: blur.minX + 12, y: blur.midY), clickCount: 1, modifiers: []))
        XCTAssertNotEqual(form.blurIntensity, startBlur)
        XCTAssertTrue(ctrl.handleKeyDown(escape))
        XCTAssertEqual(form.blurIntensity, startBlur, accuracy: 1e-5)
        XCTAssertTrue(ctrl.showTelemetryPopover)
        XCTAssertTrue(ctrl.handleKeyDown(escape))
        XCTAssertFalse(ctrl.showTelemetryPopover)
        ctrl.lab15Blueprints.active = .controls
        XCTAssertTrue(lab.handleAction(id: "ctrl_popup"))
        XCTAssertTrue(ctrl.lab15Blueprints.handleKeyDown(escape), "Gallery route must forward keys to the controls lab")
        XCTAssertFalse(lab.isPopUpMenuOpen)
        ctrl.activeTab = .macOSControls

        // 4. Active vs Inactive window metrics match macOS 27 blue vs graphite
        let activeMetrics = MacOSControlMetrics(isLight: false, isWindowActive: true)
        let inactiveMetrics = MacOSControlMetrics(isLight: false, isWindowActive: false)
        XCTAssertGreaterThan(activeMetrics.accentBlue.z - activeMetrics.accentBlue.x, 0.5, "Active macOS accent must be vivid blue")
        XCTAssertLessThan(abs(inactiveMetrics.accentBlue.z - inactiveMetrics.accentBlue.x), 0.05, "Inactive window accent must desaturate to neutral graphite")

        // 5. Dark Aqua mouseDown lightens controls; Light Aqua mouseDown darkens controls (exact macOS 27 rule!)
        let darkM = MacOSControlMetrics(isLight: false, isWindowActive: true)
        let lightM = MacOSControlMetrics(isLight: true, isWindowActive: true)
        let darkBg: Float = 30.0 / 255.0
        let lightBg: Float = 1.0
        let darkSecRest = darkBg * (1 - darkM.controlFill.w) + darkM.controlFill.x * darkM.controlFill.w
        let darkSecPress = darkBg * (1 - darkM.controlFillPressed.w) + darkM.controlFillPressed.x * darkM.controlFillPressed.w
        let lightSecRest = lightBg * (1 - lightM.controlFill.w) + lightM.controlFill.x * lightM.controlFill.w
        let lightSecPress = lightBg * (1 - lightM.controlFillPressed.w) + lightM.controlFillPressed.x * lightM.controlFillPressed.w
        XCTAssertGreaterThan(darkM.accentBluePressed.x, darkM.accentBlue.x, "Dark Aqua pressed Primary must lighten")
        XCTAssertGreaterThan(darkM.destructiveRedPressed.y, darkM.destructiveRed.y, "Dark Aqua pressed Delete must lighten")
        XCTAssertGreaterThan(darkSecPress, darkSecRest, "Dark Aqua pressed Secondary must lighten")
        XCTAssertLessThan(lightM.accentBluePressed.z, lightM.accentBlue.z, "Light Aqua pressed Primary must darken")
        XCTAssertLessThan(lightM.destructiveRedPressed.x, lightM.destructiveRed.x, "Light Aqua pressed Delete must darken")
        XCTAssertLessThan(lightSecPress, lightSecRest, "Light Aqua pressed Secondary must darken")

        // 6. Controls lab rests at 0 Hz idle by default (spinner paused)
        XCTAssertFalse(ctrl.lab11Controls.step(dt: 1.0 / 60.0), "Controls lab must rest at 0 Hz idle until interacted with")

        // 7. Segmented control commits on mouseUp inside (NOT mouseDown)
        let seg3 = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_seg_3" })
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: seg3.rectPt.midX, y: seg3.rectPt.midY), scene: scene))
        XCTAssertEqual(ctrl.lab11Controls.segmentedSelected, 1, "Segmented control must NOT commit until mouseUp")
        ctrl.lab11Controls.handlePointerUp(pointPt: CGPoint(x: seg3.rectPt.midX, y: seg3.rectPt.midY), scene: scene)
        XCTAssertEqual(ctrl.lab11Controls.segmentedSelected, 3, "Segmented control must commit on mouseUp inside segment")

        // 8. Full TextField selection: click caret, drag select, double-click word, triple-click all
        let fieldHit = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_field_primary" })
        let fieldY = fieldHit.rectPt.midY
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: fieldHit.rectPt.minX + 10, y: fieldY), scene: scene, clickCount: 1, atlas: comp.atlas))
        let startCaret = ctrl.lab11Controls.primaryField.caretUTF16
        XCTAssertLessThan(startCaret, 3, "Clicking left edge of TextField must place caret near start, not end")
        ctrl.lab11Controls.handlePointerDrag(pointPt: CGPoint(x: fieldHit.rectPt.minX + 70, y: fieldY), atlas: comp.atlas)
        XCTAssertFalse(ctrl.lab11Controls.primaryField.selectionUTF16.isEmpty, "Dragging inside TextField must select characters")
        ctrl.lab11Controls.handlePointerUp(pointPt: CGPoint(x: fieldHit.rectPt.minX + 70, y: fieldY), scene: scene)
        // Double-click word selection
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: fieldHit.rectPt.minX + 20, y: fieldY), scene: scene, clickCount: 2, atlas: comp.atlas))
        XCTAssertEqual(ctrl.lab11Controls.primaryField.selectedText, "ZeroKit", "Double-clicking word in TextField must select 'ZeroKit'")
        // Triple-click select-all
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: fieldHit.rectPt.minX + 20, y: fieldY), scene: scene, clickCount: 3, atlas: comp.atlas))
        XCTAssertEqual(ctrl.lab11Controls.primaryField.selectedText, "ZeroKit Metal", "Triple-clicking TextField must select all text")

        // 9. Pressed Switch emits Mode 7 clear Liquid Glass LiftLayer lens on .glassChrome (and falls back under Reduce Transparency)
        let swHit = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_sw_on" })
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: swHit.rectPt.maxX - 18, y: swHit.rectPt.midY), scene: scene))
        for _ in 0..<20 { _ = ctrl.lab11Controls.step(dt: 1.0 / 60.0) }
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.2)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let liftedScene = ctx.finishScene()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            // Headless CI VMs often enable Reduce Transparency globally: verify Lab 11 emits the opaque
            // fallback thumb on .glassChrome AND explicitly verify Mode 7 lens when reduceTransparency == false.
            let hasOpaqueFallbackThumb = liftedScene.layerUI[RenderLayer.glassChrome.rawValue].contains { $0.params0.z < 0.5 && $0.fillColor.w > 0.9 }
            XCTAssertTrue(hasOpaqueFallbackThumb, "Under Reduce Transparency, pressed macSwitch must emit opaque fallback thumb on .glassChrome")
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.2, reduceTransparency: false)
            _ = ctx.macSwitch(id: "sw_direct", origin: CGPoint(x: 40, y: 40), progress: 1.0, liftProgress: 1.0, isOn: true, isPressed: true)
            let directScene = ctx.finishScene()
            XCTAssertTrue(directScene.layerUI[RenderLayer.glassChrome.rawValue].contains { $0.params0.z > 6.5 }, "macSwitch with reduceTransparency == false must emit Mode 7 Liquid Glass LiftLayer lens on .glassChrome")
        } else {
            let hasGlassLens = liftedScene.layerUI[RenderLayer.glassChrome.rawValue].contains { $0.params0.z > 6.5 }
            XCTAssertTrue(hasGlassLens, "Pressing macSwitch must emit Mode 7 Liquid Glass LiftLayer lens on .glassChrome")
        }

        // Optional state-sheet capture for visual & independent-agent verification
        if let outDir = ProcessInfo.processInfo.environment["ZEROKIT_CAPTURE_CTRL_STATES"] {
            let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            func export(_ name: String, _ isLight: Bool, _ setup: () -> Void) throws {
                setup()
                ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0.3)
                ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: isLight, hoveredID: nil, focusedID: nil, pointerPt: nil)
                let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
                if let dest = CGImageDestinationCreateWithURL(dirURL.appendingPathComponent("\(name).png") as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, img, nil)
                    CGImageDestinationFinalize(dest)
                }
            }
            // Capture pressed Switch LiftLayer + focused TextField selection ("ZeroKit") + dragged Slider LiftLayer!
            try export("ctrl_pressed_dark", false) {
                ctrl.lab11Controls.simIncreaseContrast = false
                ctrl.lab11Controls.simDifferentiateWithoutColor = false
                ctrl.lab11Controls.simReduceTransparency = false
                ctrl.lab11Controls.focusedFieldID = "ctrl_field_primary"
                ctrl.lab11Controls.primaryField.setSelection(utf16Range: 0..<7, anchor: 0)
            }
            try export("ctrl_pressed_light", true) {}
            // Also capture dragged Slider LiftLayer!
            ctrl.lab11Controls.handlePointerUp(pointPt: CGPoint(x: swHit.rectPt.maxX - 18, y: swHit.rectPt.midY), scene: liftedScene)
            let slHit = try XCTUnwrap(scene.hitRegions.first { $0.id == "ctrl_slider_cont" })
            _ = ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: slHit.rectPt.midX, y: slHit.rectPt.midY), scene: scene)
            for _ in 0..<20 { _ = ctrl.lab11Controls.step(dt: 1.0 / 60.0) }
            try export("ctrl_slider_glass_dark", false) {}
            try export("ctrl_slider_glass_light", true) {}
            ctrl.lab11Controls.handlePointerUp(pointPt: CGPoint(x: slHit.rectPt.midX, y: slHit.rectPt.midY), scene: scene)
            // Capture Increase Contrast + On/Off Labels AX mode!
            try export("ctrl_ax_dark", false) {
                ctrl.lab11Controls.simIncreaseContrast = true
                ctrl.lab11Controls.simDifferentiateWithoutColor = true
                ctrl.lab11Controls.simReduceTransparency = false
                ctrl.lab11Controls.focusedFieldID = "ctrl_field_primary"
                ctrl.lab11Controls.primaryField.setSelection(utf16Range: 0..<7, anchor: 0)
            }
            try export("ctrl_ax_light", true) {}
            ctrl.lab11Controls.simIncreaseContrast = false
            ctrl.lab11Controls.simDifferentiateWithoutColor = false
            // Re-press switch for remaining assertion below
            _ = ctrl.lab11Controls.handlePointerDown(pointPt: CGPoint(x: swHit.rectPt.maxX - 18, y: swHit.rectPt.midY), scene: scene)
            for _ in 0..<20 { _ = ctrl.lab11Controls.step(dt: 1.0 / 60.0) }
        }

        // Verify Reduce Transparency suppresses Mode 7 glass lens cleanly
        ctrl.lab11Controls.simReduceTransparency = true
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.25)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let rtScene = ctx.finishScene()
        XCTAssertFalse(rtScene.layerUI[RenderLayer.glassChrome.rawValue].contains { $0.params0.z > 6.5 }, "Reduce Transparency must replace Mode 7 glass lens with opaque capsule")
        ctrl.lab11Controls.simReduceTransparency = false
        ctrl.lab11Controls.handlePointerUp(pointPt: CGPoint(x: swHit.rectPt.maxX - 18, y: swHit.rectPt.midY), scene: liftedScene)
    }

    // 40. Swipe Actions: real canvas scrollWheel lifecycle (.mayBegin/.began/.changed/.ended/.cancelled/momentum/stateless),
    //     open-detent 11pt nudge safety, Undo hit priority over row 7, modal ⌘K blocking, tab-switch cancel, & zero atlas churn!
    @MainActor
    func testSwipeActionsSingleRowIsolationNaturalDirectionAndZeroAtlasChurn() throws {
        let dev = try requireMetalDevice()
        let vp = CGSize(width: 1120, height: 760)
        let win = ZeroKitWindow(contentRect: NSRect(origin: .zero, size: vp), title: "SwipeTest")
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        let canvas = try ZeroKitCanvasView(frame: NSRect(origin: .zero, size: vp), device: dev)
        canvas.controller = ctrl
        ctrl.canvasView = canvas
        ctrl.hostWindow = win
        win.contentView = canvas
        win.makeFirstResponder(canvas)

        ctrl.switchTab(.beyondCoreAnimation)
        ctrl.lab7Motion.mode = .springChoreography

        func renderFrame() throws -> RenderScene {
            try canvas.captureHeadlessSnapshot().scene
        }

        _ = try renderFrame()
        let r0 = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0))
        let r1Init = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 1))
        let cursorOverRow0 = CGPoint(x: r0.rectPt.midX, y: r0.rectPt.midY)

        // 1. Real trackpad .mayBegin -> .began -> .changed -> .ended (zero-delta terminal) via canvas.processScrollEvent
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .mayBegin, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .began, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 30, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .changed, momentumPhase: [])
        let r0Mid = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0))
        XCTAssertLessThan(r0Mid.offsetX, -20, "Two-finger swipe left must slide the foreground card left")

        // Pull past full-swipe delete threshold (-228pt) and lift with zero-delta .ended
        for _ in 0..<8 {
            canvas.processScrollEvent(deltaX: 32, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .changed, momentumPhase: [])
        }
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .ended, momentumPhase: [])
        XCTAssertFalse(ctrl.lab7Motion.isSwipeTrackpadGestureActive)
        XCTAssertTrue(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).isDismissed, "Full-swipe left must dismiss Row 0")

        // Collapse Row 0 so Row 1 slides directly under cursorOverRow0
        for stepIdx in 1...45 {
            _ = ctrl.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: vp, now: Double(stepIdx) / 60.0)
            _ = try renderFrame()
        }
        let r1AfterCollapse = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 1))
        XCTAssertTrue(r1AfterCollapse.rectPt.contains(cursorOverRow0), "Row 1 must now occupy Row 0's slot")

        // 2. Blast 25 macOS post-flick momentum events through canvas.processScrollEvent -> Row 1..7 MUST remain untouched!
        canvas.processScrollEvent(deltaX: 28, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: [], momentumPhase: .began)
        for _ in 0..<24 {
            canvas.processScrollEvent(deltaX: 28, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: [], momentumPhase: .changed)
        }
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: [], momentumPhase: .ended)
        for idx in 1..<ctrl.lab7Motion.swipeRowCount {
            let snap = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: idx))
            XCTAssertFalse(snap.isDismissed, "Post-flick momentum must never dismiss adjacent row \(idx)")
            XCTAssertEqual(snap.offsetX, 0, accuracy: 0.01, "Post-flick momentum must never nudge adjacent row \(idx)")
        }

        // 3. Undo toast sits directly above Row 7 at 1120x760 -> clicking Undo must NOT be stolen by Row 7!
        let sceneWithToast = try renderFrame()
        let undoHit = try XCTUnwrap(sceneWithToast.hitRegions.first { $0.id == "lab7_swipe_undo" })
        let undoPt = CGPoint(x: undoHit.rectPt.midX, y: undoHit.rectPt.midY)
        XCTAssertFalse(ctrl.handlePointerDown(pointPt: undoPt, clickCount: 1, modifiers: []), "Underlying row must never steal mouseDown over Undo toast")
        XCTAssertEqual(sceneWithToast.hitTest(pointPt: undoPt)?.id, "lab7_swipe_undo")
        ctrl.handleAction(id: "lab7_swipe_undo", pointPt: undoPt, modifiers: [], clickCount: 1)
        let r0Restored = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0))
        XCTAssertFalse(r0Restored.isDismissed, "Undo must restore Row 0")
        XCTAssertEqual(r0Restored.offsetX, 0, accuracy: 0.01, "Restored Row 0 must snap offsetX to 0 without flashing trays")
        for stepIdx in 1...45 {
            _ = ctrl.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: vp, now: 2.0 + Double(stepIdx) / 60.0)
        }
        _ = try renderFrame()

        // 4. Cancelled swipe beyond BOTH full thresholds (-228pt and +156pt) must NEVER commit Delete or Pin!
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .began, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 280, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .changed, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .cancelled, momentumPhase: [])
        XCTAssertFalse(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).isDismissed, "Cancelled left swipe must never Delete")
        XCTAssertEqual(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).targetX, 0, accuracy: 0.1)

        let row0PinnedBefore = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).isPinned
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .began, momentumPhase: [])
        canvas.processScrollEvent(deltaX: -200, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .changed, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .cancelled, momentumPhase: [])
        XCTAssertEqual(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).isPinned, row0PinnedBefore, "Cancelled right swipe must never toggle Pin")

        // 5. Open left detent (-156pt), then nudge just -11pt and lift -> MUST NOT accidentally trigger Delete!
        for stepIdx in 1...40 { _ = ctrl.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: vp, now: 3.0 + Double(stepIdx) / 60.0) }
        _ = try renderFrame()
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .began, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 80, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .changed, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .ended, momentumPhase: [])
        for stepIdx in 1...40 { _ = ctrl.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: vp, now: 4.0 + Double(stepIdx) / 60.0) }
        XCTAssertEqual(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).offsetX, -156.0, accuracy: 2.0)

        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .began, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 11, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .changed, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .ended, momentumPhase: [])
        XCTAssertFalse(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).isDismissed, "A tiny 11pt nudge on an already-open detent must never accidentally Delete")

        // 6. Tapping open row's foreground card closes it cleanly to 0; switching tabs mid-swipe cancels ownership
        _ = try renderFrame()
        let r0Open = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0))
        let tapPt = CGPoint(x: r0Open.rectPt.minX + 32, y: r0Open.rectPt.midY)
        XCTAssertTrue(ctrl.lab7Motion.handlePointerDown(pointPt: tapPt))
        ctrl.lab7Motion.handlePointerUp()
        XCTAssertEqual(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).targetX, 0.0, accuracy: 0.1)

        // Mid-gesture tab switch cancels active swipe gesture cleanly (row is not frozen!)
        for stepIdx in 1...40 { _ = ctrl.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: vp, now: 5.0 + Double(stepIdx) / 60.0) }
        _ = try renderFrame()
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .began, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 70, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .changed, momentumPhase: [])
        XCTAssertTrue(ctrl.lab7Motion.isSwipeTrackpadGestureActive)
        ctrl.switchTab(.textImeAccessibility)
        XCTAssertFalse(ctrl.lab7Motion.isSwipeTrackpadGestureActive, "Switching tabs mid-swipe must release row ownership")
        ctrl.switchTab(.beyondCoreAnimation)

        // 7. Modal ⌘K Command Palette blocks underlying horizontal swipe scroll completely!
        for stepIdx in 1...40 { _ = ctrl.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: vp, now: 6.0 + Double(stepIdx) / 60.0) }
        _ = try renderFrame()
        ctrl.openCommandPalette()
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .began, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 260, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .changed, momentumPhase: [])
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow0, isPrecise: true, phase: .ended, momentumPhase: [])
        XCTAssertFalse(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 0)).isDismissed, "Swiping while ⌘K palette is open must never affect underlying inbox rows")
        ctrl.dismissCommandPalette()

        // 8. Phase-less precise stream stays grouped into ONE gesture until finishStatelessScrollGesture()
        let r1Rect = try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 1)).rectPt
        let cursorOverRow1 = CGPoint(x: r1Rect.midX, y: r1Rect.midY)
        canvas.processScrollEvent(deltaX: -20, deltaY: 0, locationPt: cursorOverRow1, isPrecise: true, phase: [], momentumPhase: [])
        canvas.processScrollEvent(deltaX: -20, deltaY: 0, locationPt: cursorOverRow1, isPrecise: true, phase: [], momentumPhase: [])
        canvas.processScrollEvent(deltaX: -20, deltaY: 0, locationPt: cursorOverRow1, isPrecise: true, phase: [], momentumPhase: [])
        XCTAssertTrue(ctrl.lab7Motion.isSwipeTrackpadGestureActive, "Phase-less precise packets must remain grouped in one gesture")
        XCTAssertGreaterThan(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 1)).offsetX, 50)
        canvas.finishStatelessScrollGesture()
        XCTAssertFalse(ctrl.lab7Motion.isSwipeTrackpadGestureActive)
        XCTAssertEqual(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 1)).targetX, 86.0, accuracy: 0.5)
        XCTAssertEqual(try XCTUnwrap(ctrl.lab7Motion.swipeRowSnapshot(at: 1)).isPinned, r1Init.isPinned)

        // 9. Sweep BOTH Pin-side AND Delete-side morphs across 20 frames -> ZERO GlyphAtlas symbol churn & clean 0 Hz settle!
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow1, isPrecise: true, phase: .began, momentumPhase: [])
        canvas.processScrollEvent(deltaX: -120, deltaY: 0, locationPt: cursorOverRow1, isPrecise: true, phase: .changed, momentumPhase: [])
        _ = try renderFrame()
        canvas.processScrollEvent(deltaX: 390, deltaY: 0, locationPt: cursorOverRow1, isPrecise: true, phase: .changed, momentumPhase: [])
        _ = try renderFrame()
        let symbolsAfterWarmup = canvas.compositor.atlas.cachedSymbolCount
        for stepIdx in 1...20 {
            _ = ctrl.lab7Motion.step(dt: 1.0 / 120.0, viewportPt: vp, now: 7.0 + Double(stepIdx) / 120.0)
            _ = try renderFrame()
        }
        XCTAssertEqual(canvas.compositor.atlas.cachedSymbolCount, symbolsAfterWarmup, "Animating Pin/Delete icon scale must use GPU drawScale with zero per-frame GlyphAtlas churn")
        canvas.processScrollEvent(deltaX: 0, deltaY: 0, locationPt: cursorOverRow1, isPrecise: true, phase: .cancelled, momentumPhase: [])

        // Settle all springs and verify 0 Hz idle return
        var stillAnimating = true
        for stepIdx in 1...180 {
            stillAnimating = ctrl.lab7Motion.step(dt: 1.0 / 60.0, viewportPt: vp, now: 8.0 + Double(stepIdx) / 60.0)
            if !stillAnimating { break }
        }
        XCTAssertFalse(stillAnimating, "Swipe lab must settle cleanly to 0 Hz idle after animations finish")
    }

    // 41. Text Demo: ⌘F performKeyEquivalent, exact modifiers, IME composition safety, Escape/Return, badge inset, & SwiftUI guard
    @MainActor
    func testTextTabCmdFPerformKeyEquivalentAndSearchInput() throws {
        let dev = try requireMetalDevice()
        let win = ZeroKitWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 780), title: "CmdFTest")
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 1200, height: 780), device: dev)
        canvas.controller = ctrl
        ctrl.canvasView = canvas
        ctrl.hostWindow = win
        win.contentView = canvas
        win.makeFirstResponder(canvas)

        ctrl.switchTab(.textImeAccessibility)
        _ = try canvas.captureHeadlessSnapshot()
        XCTAssertEqual(ctrl.focusedEditorID, "lab4_main_editor")

        // 1. Ctrl+Cmd+F must NOT hijack plain ⌘F
        let ctrlCmdF = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .control],
            timestamp: 0, windowNumber: win.windowNumber, context: nil,
            characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3
        ))
        XCTAssertFalse(canvas.performKeyEquivalent(with: ctrlCmdF), "Ctrl+Cmd+F must not falsely match ⌘F")
        XCTAssertEqual(ctrl.focusedEditorID, "lab4_main_editor")

        // 2. Active IME composition in mainEditor is cleanly unmarked when pressing ⌘F
        canvas.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(ctrl.mainEditor.hasMarkedText)

        let cmdF = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command],
            timestamp: 0, windowNumber: win.windowNumber, context: nil,
            characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3
        ))
        XCTAssertTrue(canvas.performKeyEquivalent(with: cmdF), "ZeroKitCanvasView.performKeyEquivalent must intercept ⌘F on Text tab")
        XCTAssertFalse(ctrl.mainEditor.hasMarkedText, "⌘F must resolve/unmark outgoing mainEditor IME composition")
        XCTAssertEqual(ctrl.focusedEditorID, "lab4_search_field")
        XCTAssertEqual(canvas.focusedElementID, "lab4_search_field", "⌘F must sync accessibility focusedElementID")

        // 3. Type into search field -> match badge reserves trailingInsetPt!
        canvas.insertText("ZeroKit", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(ctrl.searchEditor.text, "ZeroKit")
        _ = try canvas.captureHeadlessSnapshot()
        XCTAssertGreaterThan(ctrl.activeTextInputContext?.trailingInsetPt ?? 0, 40, "Visible match badge must reserve trailingInsetPt")

        // 4. Pressing Return in search field jumps to & selects match in mainEditor
        ctrl.handleTextInputSubmit()
        XCTAssertGreaterThan(ctrl.mainEditor.selectionUTF16.count, 0, "Return in Text search must select matching text in mainEditor")

        // 5. Pressing ⌘F again with non-empty query selects all text for instant overtype
        ctrl.searchEditor.setSelection(utf16Range: 0..<0, anchor: 0)
        XCTAssertTrue(canvas.performKeyEquivalent(with: cmdF))
        XCTAssertEqual(ctrl.searchEditor.selectionUTF16, 0..<ctrl.searchEditor.utf16Length, "⌘F must select all existing search text")

        // 6. Escape during active IME composition in search field cancels composition FIRST without switching focus!
        canvas.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(ctrl.searchEditor.hasMarkedText)
        let escEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: win.windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        canvas.keyDown(with: escEvent)
        XCTAssertFalse(ctrl.searchEditor.hasMarkedText, "First Escape during IME composition must cancel marked text")
        XCTAssertEqual(ctrl.searchEditor.text, "ZeroKit", "Cancelling IME composition via Escape must restore pre-composition text intact")
        XCTAssertEqual(ctrl.focusedEditorID, "lab4_search_field", "First Escape during IME composition must keep search focused")

        // 7. Second Escape (no marked text) returns BOTH logical and VoiceOver focus to main editor!
        canvas.keyDown(with: escEvent)
        XCTAssertEqual(ctrl.focusedEditorID, "lab4_main_editor")
        XCTAssertEqual(canvas.focusedElementID, "lab4_main_editor", "Escape must keep VoiceOver focusedElementID in sync")

        // 8. When an embedded child NSView/NSTextView owns firstResponder (e.g. SwiftUI Controls twin), ⌘F must NOT be stolen!
        let childTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        canvas.addSubview(childTextView)
        win.makeFirstResponder(childTextView)
        XCTAssertFalse(canvas.performKeyEquivalent(with: cmdF), "performKeyEquivalent must not steal ⌘F from an embedded SwiftUI/AppKit text view")
        childTextView.removeFromSuperview()
        win.makeFirstResponder(canvas)
    }

    // 42. 40-Year Apple UI Era Time-Slider: weights partition unity, 2026 == bit-for-bit identity, and all 5 eras render cleanly
    func testAppleUIEraWeightsMorphingAndExact2026Identity() throws {
        for step in 0...50 {
            let p = Float(step) * 0.1
            let w = AppleUIEra.weights(for: p)
            let sum = w.w0 + w.w1 + w.w2 + w.w3 + w.w4 + w.w5
            XCTAssertEqual(sum, 1.0, accuracy: 1e-5, "Era weights must sum to 1.0 at p=\(p)")
            for tl in [AppleUIEraTimeline.macOS, AppleUIEraTimeline.iOS] {
                let sw = AppleUIEra.semanticWeights(for: p, timeline: tl)
                let sSum = sw.w84 + sw.w97 + sw.w01 + sw.w07 + sw.w12 + sw.w14 + sw.w26
                XCTAssertEqual(sSum, 1.0, accuracy: 1e-5, "Semantic era weights must sum to 1.0 for \(tl) at p=\(p)")
            }
        }
        XCTAssertEqual(AppleUIEra.semanticWeights(for: 1.0, timeline: .macOS).w97, 1.0, accuracy: 1e-5, "macOS stop 1 must be 1997 Platinum")
        XCTAssertEqual(AppleUIEra.semanticWeights(for: 2.0, timeline: .macOS).w01, 1.0, accuracy: 1e-5, "macOS stop 2 must be 2001 Aqua")
        XCTAssertEqual(AppleUIEra.semanticWeights(for: 3.0, timeline: .macOS).w07, 1.0, accuracy: 1e-5, "macOS stop 3 must be 2009 Snow Leopard")
        XCTAssertEqual(AppleUIEra.semanticWeights(for: 4.0, timeline: .macOS).w14, 1.0, accuracy: 1e-5, "macOS stop 4 must be 2014 Yosemite")
        XCTAssertEqual(AppleUIEra.semanticWeights(for: 1.0, timeline: .iOS).w01, 1.0, accuracy: 1e-5, "iOS stop 1 must be 2001 Aqua")
        XCTAssertEqual(AppleUIEra.semanticWeights(for: 2.0, timeline: .iOS).w07, 1.0, accuracy: 1e-5, "iOS stop 2 must be 2007 iPhone OS 1")
        XCTAssertEqual(AppleUIEra.semanticWeights(for: 3.0, timeline: .iOS).w12, 1.0, accuracy: 1e-5, "iOS stop 3 must be 2012 iOS 6")
        XCTAssertEqual(AppleUIEra.morphRadius(19, rectPt: CGRect(x: 0, y: 0, width: 200, height: 38), eraProgress: AppleUIEra.maxProgress), 19, accuracy: 1e-5)
        XCTAssertEqual(AppleUIEra.morphRadius(19, rectPt: CGRect(x: 0, y: 0, width: 200, height: 38), eraProgress: 0.0), 0, accuracy: 1e-5)

        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 320, height: 220)

        func renderEra(_ era: Float) throws -> [UInt8] {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0.25, eraProgress: era)
            ctx.backdrop.style = .contours
            ctx.addLiquidGlass(CGRect(x: 40, y: 40, width: 240, height: 54), radiusPt: 27, layer: .glassChrome)
            ctx.drawText("ZeroKit", xPt: 60, yPt: 58, role: .semibold, sizePt: 14, color: ctx.palette.textPrimary, layer: .glassChrome)
            let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
            return extractRGBA(img)
        }

        let pxDefault = try renderEra(AppleUIEra.maxProgress)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0.25)
        ctx.backdrop.style = .contours
        ctx.addLiquidGlass(CGRect(x: 40, y: 40, width: 240, height: 54), radiusPt: 27, layer: .glassChrome)
        ctx.drawText("ZeroKit", xPt: 60, yPt: 58, role: .semibold, sizePt: 14, color: ctx.palette.textPrimary, layer: .glassChrome)
        let (imgOmitted, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        XCTAssertEqual(pxDefault, extractRGBA(imgOmitted), "eraProgress == 5.0 must match default 2026 Liquid Glass bit-for-bit")

        let px1984 = try renderEra(0.0)
        let px1997 = try renderEra(1.0)
        let px2001 = try renderEra(2.0)
        let px2007 = try renderEra(3.0)
        let px2014 = try renderEra(4.0)
        XCTAssertNotEqual(px1984, pxDefault)
        XCTAssertNotEqual(px1997, pxDefault)
        XCTAssertNotEqual(px2001, pxDefault)
        XCTAssertNotEqual(px2007, pxDefault)
        XCTAssertNotEqual(px2014, pxDefault)
        XCTAssertNotEqual(px2001, px2007)

        XCTAssertEqual(AppleUIEra.semanticWeights(for: 4.999, timeline: .macOS).w26, 1.0, accuracy: 0, "eraProgress >= identityThreshold must resolve to exact 2026 identity")
        XCTAssertEqual(AppleUIEra.semanticWeights(for: 4.999, timeline: .macOS).w14, 0.0, accuracy: 0, "eraProgress >= identityThreshold must zero out all historical weights")
        let px4999 = try renderEra(AppleUIEra.identityThreshold)
        XCTAssertEqual(px4999, pxDefault, "Rendered 4.999 must match 5.0 2026 Liquid Glass bit-for-bit")

        // Verify 2014 OS X Yosemite respects Dark Mode vs Light Mode (both palette & GPU pixels!)
        let yosPalDark = AppleUIEra.palette(isLight: false, eraProgress: 4.0, timeline: .macOS)
        let yosPalLight = AppleUIEra.palette(isLight: true, eraProgress: 4.0, timeline: .macOS)
        XCTAssertFalse(yosPalDark.isLight, "Yosemite Dark Mode palette must report isLight == false")
        XCTAssertTrue(yosPalLight.isLight, "Yosemite Light Mode palette must report isLight == true")
        XCTAssertLessThan(yosPalDark.canvasBg.x, 0.25, "Yosemite Dark Mode canvasBg must be dark")
        XCTAssertGreaterThan(yosPalDark.textPrimary.x, 0.85, "Yosemite Dark Mode textPrimary must be bright")
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.25, eraProgress: 4.0)
        ctx.backdrop.style = .contours
        ctx.addLiquidGlass(CGRect(x: 40, y: 40, width: 240, height: 54), radiusPt: 27, layer: .glassChrome)
        ctx.drawText("ZeroKit", xPt: 60, yPt: 58, role: .semibold, sizePt: 14, color: ctx.palette.textPrimary, layer: .glassChrome)
        let (imgYosDark, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let pxYosDark = extractRGBA(imgYosDark)
        XCTAssertNotEqual(pxYosDark, px2014, "Yosemite Dark Mode pixels must differ from Yosemite Light Mode")
        // Average luminance of Yosemite Dark Mode frame must be significantly darker than Yosemite Light Mode!
        let darkMean = Double(stride(from: 0, to: pxYosDark.count, by: 4).reduce(0) { $0 + Int(pxYosDark[$1]) }) / Double(pxYosDark.count / 4)
        let lightMean = Double(stride(from: 0, to: px2014.count, by: 4).reduce(0) { $0 + Int(px2014[$1]) }) / Double(px2014.count / 4)
        XCTAssertLessThan(darkMean, 70.0, "Yosemite Dark Mode average red channel should be dark (<70)")
        XCTAssertGreaterThan(lightMean, 180.0, "Yosemite Light Mode average red channel should be bright (>180)")
    }

    // 43. Time Machine: 100% clickability (push buttons, pop-up over slider, all 8 menu bar dropdowns, year stops, dock) + seamless continuous 6-era & mid-transition rendering
    @MainActor
    func testTimeMachineClickabilityMenusAndContinuousDock() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)
        let ctx = RenderContext(atlas: comp.atlas)
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.switchTab(.timeMachine)
        let vp = CGSize(width: 1280, height: 820)

        func buildAndHit(_ era: Float, hovered: String? = nil) -> RenderScene {
            ctrl.lab12TimeMachine.eraProgress = era
            _ = ctrl.lab12TimeMachine.step(dt: 1.0 / 60.0, pointerPt: nil, device: dev)
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.25, eraProgress: era)
            ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: hovered, focusedID: nil, pointerPt: nil)
            return ctx.finishScene()
        }

        // 1. Verify 2026 + all 5 historical eras + 5 mid-transitions encode cleanly offscreen
        for p: Float in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0] {
            let scene = buildAndHit(p)
            let (img, m) = try comp.encodeOffscreen(scene: scene)
            XCTAssertTrue(m.wasSubmitted)
            XCTAssertEqual(img.width, 2560)
        }

        // 2. Push buttons: press tracks pressedControlID & mouseUp fires once with clear feedback
        var scene = buildAndHit(2.0)
        let primaryHit = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "tm_set_btn_primary" }))
        let primaryCenter = CGPoint(x: primaryHit.rectPt.midX, y: primaryHit.rectPt.midY)
        XCTAssertEqual(scene.hitTest(pointPt: primaryCenter)?.id, "tm_set_btn_primary", "Primary button must be top-most hit target")
        XCTAssertTrue(ctrl.lab12TimeMachine.handlePointerDown(at: primaryCenter, hitID: "tm_set_btn_primary", clickCount: 1))
        XCTAssertEqual(ctrl.lab12TimeMachine.pressedControlID, "tm_set_btn_primary")
        XCTAssertTrue(ctrl.lab12TimeMachine.handlePointerUp())
        XCTAssertNil(ctrl.lab12TimeMachine.pressedControlID)
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsPrimaryClicks, 1)
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsActionNote, "Primary")

        // Secondary & Delete
        let secHit = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "tm_set_btn_secondary" }))
        let secCenter = CGPoint(x: secHit.rectPt.midX, y: secHit.rectPt.midY)
        XCTAssertTrue(ctrl.lab12TimeMachine.handlePointerDown(at: secCenter, hitID: "tm_set_btn_secondary", clickCount: 1))
        XCTAssertTrue(ctrl.lab12TimeMachine.handlePointerUp())
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsPrimaryClicks, 2)
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsActionNote, "Secondary")

        let delHit = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "tm_set_btn_delete" }))
        let delCenter = CGPoint(x: delHit.rectPt.midX, y: delHit.rectPt.midY)
        XCTAssertTrue(ctrl.lab12TimeMachine.handlePointerDown(at: delCenter, hitID: "tm_set_btn_delete", clickCount: 1))
        XCTAssertTrue(ctrl.lab12TimeMachine.handlePointerUp())
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsPrimaryClicks, 0)
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsActionNote, "Reset")

        // 3. Pop-Up Menu over Slider MUST NOT let underlying slider steal clicks!
        let sliderBefore = ctrl.lab12TimeMachine.settingsSlider
        let tmSlider = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "tm_set_slider" })).rectPt
        XCTAssertTrue(ctrl.lab12TimeMachine.handlePointerDown(at: CGPoint(x: tmSlider.minX + 20, y: tmSlider.minY + 12), hitID: "tm_set_slider", clickCount: 1))
        XCTAssertNotEqual(ctrl.lab12TimeMachine.settingsSlider, sliderBefore)
        ctrl.activeTab = .timeMachine
        XCTAssertTrue(ctrl.handleKeyDown(KeyEvent(keyCode: 53)), "Escape must cancel the live Time Machine slider")
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsSlider, sliderBefore)
        XCTAssertFalse(ctrl.lab12TimeMachine.handlePointerUp(), "Release after Escape must not commit")
        XCTAssertTrue(ctrl.lab12TimeMachine.handlePointerDown(at: primaryCenter, hitID: "tm_set_btn_primary", clickCount: 1))
        XCTAssertTrue(ctrl.handleKeyDown(KeyEvent(keyCode: 53)), "Escape must release a pressed push button")
        XCTAssertNil(ctrl.lab12TimeMachine.pressedControlID)
        XCTAssertFalse(ctrl.lab12TimeMachine.handlePointerUp(pointPt: primaryCenter, scene: scene))
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsPrimaryClicks, 0)
        XCTAssertTrue(ctrl.lab12TimeMachine.handleAction(id: "tm_set_popup"))
        XCTAssertTrue(ctrl.lab12TimeMachine.settingsPopUpOpen)
        scene = buildAndHit(2.0)
        let quartzHit = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "tm_set_popup_item_1" }))
        let quartzPt = CGPoint(x: quartzHit.rectPt.midX, y: quartzHit.rectPt.midY)
        XCTAssertEqual(scene.hitTest(pointPt: quartzPt)?.id, "tm_set_popup_item_1", "Open pop-up item must win hit-test above slider")
        XCTAssertFalse(ctrl.lab12TimeMachine.handlePointerDown(at: quartzPt, hitID: "tm_set_popup_item_1", clickCount: 1), "PointerDown on open pop-up item must defer to handleAction, NOT drag slider")
        XCTAssertTrue(ctrl.lab12TimeMachine.handleAction(id: "tm_set_popup_item_1"))
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsPopUpIdx, 1)
        XCTAssertFalse(ctrl.lab12TimeMachine.settingsPopUpOpen)
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsSlider, sliderBefore, accuracy: 1e-5, "Clicking pop-up menu item must NOT move the slider underneath")

        // 4. All 8 Menu Bar items open dropdowns & Sync Style syncs host chrome
        scene = buildAndHit(3.0)
        for key in ["apple", "finder", "file", "edit", "view", "go", "window", "help"] {
            let menuID = "tm_menu_\(key)"
            let hit = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == menuID }), "Missing Menu Bar hit region \(menuID)")
            let pt = CGPoint(x: hit.rectPt.midX, y: hit.rectPt.midY)
            XCTAssertFalse(ctrl.lab12TimeMachine.handlePointerDown(at: pt, hitID: menuID, clickCount: 1))
            XCTAssertTrue(ctrl.lab12TimeMachine.handleAction(id: menuID))
            XCTAssertEqual(ctrl.lab12TimeMachine.openMenuID, key)
        }
        // Menu Bar Sync Style action syncs host controller showEraScrubber & eraProgress
        ctrl.handleAction(id: "tm_dd_sync_style", pointPt: .zero, modifiers: [], clickCount: 1)
        XCTAssertTrue(ctrl.lab12TimeMachine.temporalVortexEnabled)
        XCTAssertTrue(ctrl.showEraScrubber)
        XCTAssertEqual(ctrl.eraProgress, 3.0, accuracy: 1e-4)

        // 5. Year stops beat eraTrackRect & snap cleanly
        scene = buildAndHit(3.0)
        let stop0 = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "tm_era_0" }))
        let stop0Pt = CGPoint(x: stop0.rectPt.midX, y: stop0.rectPt.midY)
        XCTAssertFalse(ctrl.lab12TimeMachine.handlePointerDown(at: stop0Pt, hitID: "tm_era_0", clickCount: 1))
        ctrl.handleAction(id: "tm_era_0", pointPt: stop0Pt, modifiers: [], clickCount: 1)
        XCTAssertEqual(ctrl.lab12TimeMachine.eraProgress, 0.0, accuracy: 1e-4)
        XCTAssertEqual(ctrl.eraProgress, 0.0, accuracy: 1e-4)

        // 6. 1997 Control Strip modules route to authentic Sound / Monitors / Power actions
        scene = buildAndHit(1.0)
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "tm_cs_sound" }))
        XCTAssertTrue(ctrl.lab12TimeMachine.handleAction(id: "tm_cs_sound"))
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsSegment, 2)
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsActionNote, "Sound")
        XCTAssertTrue(ctrl.lab12TimeMachine.handleAction(id: "tm_cs_monitors"))
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsSegment, 1)
        XCTAssertTrue(ctrl.lab12TimeMachine.handleAction(id: "tm_cs_power"))
        XCTAssertEqual(ctrl.lab12TimeMachine.settingsSegment, 0)
    }

    // 44. 120 Hz Streaming Agent Transcript: deterministic 200+ tok/s replay, zero-drift scroll anchoring on above-viewport tool expansion, and live diff Accept/Reject
    @MainActor
    func testStreamingTranscriptZeroDriftAnchorAndDiffActions() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)
        let ctx = RenderContext(atlas: comp.atlas)
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.switchTab(.virtualFeedPinch)
        ctrl.lab3Markdown.switchMode(.stream)
        let st = ctrl.lab3Markdown.streamingTranscript
        let vp = CGSize(width: 1280, height: 820)

        func renderFrame() throws -> RenderScene {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: Float(st.elapsedSec))
            ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
            let scene = ctx.finishScene()
            let (_, m) = try comp.encodeOffscreen(scene: scene)
            XCTAssertTrue(m.wasSubmitted)
            return scene
        }

        // Advance replay so Markdown + diff are partially streamed while earlier tool cards are collapsed
        _ = try renderFrame()
        for _ in 0..<180 {
            _ = st.step(dt: 1.0 / 120.0)
        }
        _ = try renderFrame()
        XCTAssertGreaterThan(st.totalStreamedTokens, 80, "Replay must stream tokens deterministically")

        // Scroll partway down past the tool cards so tool_read_comp is ABOVE the viewport, disengaging auto-follow
        st.isAutoFollow = false
        st.scroll.snapTo(min(st.scroll.maxOffset, 220))
        st.captureScrollAnchor()
        let anchorID = "stream_asst_1"
        let yBefore = try XCTUnwrap(st.anchorScreenY(for: anchorID))

        // Trigger an out-of-order tool card expansion ABOVE the viewport -> scroll offset must compensate with 0.0 pt drift!
        XCTAssertTrue(st.triggerAboveViewportExpansion())
        let yAfter = try XCTUnwrap(st.anchorScreenY(for: anchorID))
        XCTAssertEqual(yAfter, yBefore, accuracy: 0.25, "Above-viewport tool expansion must preserve anchored message Y to < 0.25 pt")
        XCTAssertLessThan(st.maxAnchorDriftPt, 0.5)

        // Advance more so diff is revealed and test interactive Accept / Reject buttons with zero ghost-click occlusion
        for _ in 0..<180 {
            _ = st.step(dt: 1.0 / 120.0)
        }
        st.isAutoFollow = true
        st.scroll.snapTo(st.scroll.maxOffset)
        let scene = try renderFrame()
        let acceptHit = try XCTUnwrap(scene.hitRegions.first(where: { $0.id == "stream_diff_accept" }))
        let diag = scene.diagnoseClick(at: CGPoint(x: acceptHit.rectPt.midX, y: acceptHit.rectPt.midY), intendedTargetID: "stream_diff_accept")
        XCTAssertTrue(diag.reachable, "Diff Accept button must be reachable with zero occlusion: \(diag.reason)")
        XCTAssertTrue(ctrl.lab3Markdown.handleAction(id: "stream_diff_accept"))
        XCTAssertEqual(st.entries.first(where: { $0.id == "stream_diff_1" })?.diffDecision, .accepted)
        XCTAssertTrue(ctrl.lab3Markdown.handleAction(id: "stream_diff_reject"))
        XCTAssertEqual(st.entries.first(where: { $0.id == "stream_diff_1" })?.diffDecision, .rejected)
    }

    // 45. Motion -> Reflow Seamless 2D <-> 3D Open-Book Perspective Projection, Exact Ray-Plane Unprojection & Live 3D Editing
    @MainActor
    func testReflow3DOpenBookProjectionRoundTripAndLiveEditing() throws {
        // 1. Exact closed-form mathematical round-trip across BOTH hinged book pages (left & right of spine) and elevated orb plane
        let stage3D = StagePerspective3D(
            amount: 1.0,
            centerPt: SIMD2<Float>(640, 440),
            pitchRad: 0.50,
            yawRad: 0.14,
            foldRad: 0.145,
            scaleFactor: 0.905,
            perspDistPt: 1450.0
        )
        let testPoints: [(CGPoint, Float)] = [
            (CGPoint(x: 240, y: 260), 0),    // Left page upper-left
            (CGPoint(x: 590, y: 580), 0),    // Left page near spine
            (CGPoint(x: 690, y: 280), 0),    // Right page near spine
            (CGPoint(x: 1020, y: 610), 0),   // Right page lower-right
            (CGPoint(x: 420, y: 400), 58.0), // Elevated 3D orb over left page
            (CGPoint(x: 840, y: 450), 58.0)  // Elevated 3D orb over right page
        ]
        for (pt, lift) in testPoints {
            let proj = stage3D.project(pagePt: pt, liftZPt: lift)
            let back = stage3D.unproject(screenPt: proj.screenPt, liftZPt: lift)
            XCTAssertEqual(Double(back.x), Double(pt.x), accuracy: 0.05, "3D unproject X drift at (\(pt.x),\(pt.y), lift=\(lift))")
            XCTAssertEqual(Double(back.y), Double(pt.y), accuracy: 0.05, "3D unproject Y drift at (\(pt.x),\(pt.y), lift=\(lift))")
        }

        // 2. Full Metal offscreen render of Motion -> Reflow in 3D mode + live click-to-edit on the tilted 3D page
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)
        let ctx = RenderContext(atlas: comp.atlas)
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.switchTab(.beyondCoreAnimation)
        ctrl.lab7Motion.mode = .reflow
        ctrl.lab10Living.set3DMode(true, immediate: true)

        let vp = CGSize(width: 1280, height: 820)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 1.0)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: CGPoint(x: 780, y: 420))
        let scene = ctx.finishScene()
        let activeStage3D = try XCTUnwrap((scene.sceneAttachments[ObjectIdentifier(ShowcaseScenePayload.self)] as? ShowcaseScenePayload)?.stage3D)
        XCTAssertGreaterThan(activeStage3D.amount, 0.99, "3D mode must activate GPU stage3D transform")
        let (tex, metrics) = try comp.encodeOffscreen(scene: scene)
        XCTAssertTrue(metrics.wasSubmitted)
        XCTAssertGreaterThan(tex.width, 0)
        XCTAssertLessThan(metrics.cpuEncodeMs, 8.33 * Self.ciTimeScale, "3D open-book Reflow must encode well within 120 Hz budget")

        // Click a projected word on the tilted 3D right page -> must focus editor and place caret live!
        let rightPageTarget = CGPoint(x: 820, y: 310)
        let projectedClick = ctrl.lab10Living.activeStage3D.project(pagePt: rightPageTarget, liftZPt: 0).screenPt
        XCTAssertTrue(ctrl.lab10Living.handlePointerDown(pointPt: projectedClick, clickCount: 1, atlas: comp.atlas))
        XCTAssertTrue(ctrl.lab10Living.isTextFocused, "Clicking on the 3D tilted book page must focus live text editing")
        XCTAssertGreaterThan(ctrl.lab10Living.textEditor.caretUTF16, 0, "Clicking the right column in 3D must place caret into right-column prose")
    }

    // 46. Live-Component Window Shatter: real UI pills detach with 2D rigid-body rotation/gravity and stay 100% clickable on the floor!
    @MainActor
    func testWindowShatterLiveComponentsFallRotateAndStayClickable() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)
        let ctx = RenderContext(atlas: comp.atlas)
        let model = SwiftUIComparisonModel()
        let ctrl = ShowcaseController(swiftUIModel: model)
        ctrl.switchTab(.beyondCoreAnimation)
        ctrl.lab7Motion.mode = .shardDissolve

        let winSize = CGSize(width: 1280, height: 820)
        let screenSize = CGSize(width: 1600, height: 1000)

        // Frame 0 intact: captures exact home rects of all live pills
        ctx.beginFrame(viewportPt: winSize, scale: 2.0, isLightMode: false, time: 0.0)
        ctrl.buildScene(ctx: ctx, viewportPt: winSize, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let intactScene = ctx.finishScene()
        let intactReform = try XCTUnwrap(intactScene.hitRegions.first(where: { $0.id == "lab7_toggle_shatter_window" }))

        // Trigger full-screen live-component window shatter
        let winOrigin = CGPoint(x: 160, y: 80)
        ctrl.beginWindowShatter(windowOriginPt: winOrigin, windowSizePt: winSize, canvasSizePt: screenSize)
        XCTAssertEqual(ctrl.windowShatter.phase, .shattered)
        XCTAssertEqual(ctrl.windowShatter.backingSquares.count, 96, "Window backing must shatter into 12x8=96 beveled squares")

        // Frame 0 shattered (before any physics step): every control must sit at EXACT screen-locked position (0.0 px teleport!)
        ctx.beginFrame(viewportPt: screenSize, scale: 2.0, isLightMode: false, time: 0.0)
        ctrl.buildScene(ctx: ctx, viewportPt: screenSize, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let frame0Shattered = ctx.finishScene()
        let frame0Reform = try XCTUnwrap(frame0Shattered.hitRegions.first(where: { $0.id == "lab7_toggle_shatter_window" }))
        XCTAssertEqual(frame0Reform.rectPt.minX, intactReform.rectPt.minX + winOrigin.x, accuracy: 0.5, "Frame 0 must not teleport horizontally")
        XCTAssertEqual(frame0Reform.rectPt.minY, intactReform.rectPt.minY + winOrigin.y, accuracy: 0.5, "Frame 0 must not teleport vertically")

        // Step calm low-G physics 2.0s (240 frames) so live UI pills float gracefully down toward screen floor
        for i in 0..<240 {
            _ = ctrl.step(dt: 1.0 / 120.0, viewportPt: screenSize, now: Double(i) / 120.0)
        }
        ctx.beginFrame(viewportPt: screenSize, scale: 2.0, isLightMode: false, time: 2.0)
        ctrl.buildScene(ctx: ctx, viewportPt: screenSize, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let shatteredScene = ctx.finishScene()
        let (_, metrics) = try comp.encodeOffscreen(scene: shatteredScene)
        XCTAssertTrue(metrics.wasSubmitted)
        XCTAssertLessThan(metrics.cpuEncodeMs, 8.33 * Self.ciTimeScale)

        // Verify the real live Reform Window button fell down AND rotated AND its rotated screenCenterPt + AX bounds match!
        let reformHit = try XCTUnwrap(shatteredScene.hitRegions.first(where: { $0.id == "lab7_toggle_shatter_window" }))
        XCTAssertGreaterThan(reformHit.screenCenterPt.y, 400, "Live Reform Window button must float down toward bottom of screen")
        let winner = shatteredScene.hitTest(pointPt: reformHit.screenCenterPt)
        XCTAssertEqual(winner?.id, "lab7_toggle_shatter_window", "Rotated fallen Reform Window button must remain 100% live & clickable!")
        XCTAssertTrue(reformHit.screenBoundingRectPt.contains(reformHit.screenCenterPt), "Rotated AX screenBoundingRectPt must enclose rotated screenCenterPt")

        // Verify zero-jitter floor settling & unified floor height (all live bodies settle to screenSize.height - 22 - restFloorLiftY!)
        var settledIdle = false
        for i in 240..<960 {
            if !ctrl.windowShatter.step(dt: 1.0 / 120.0, pointerPt: nil).active {
                settledIdle = true
                break
            }
            _ = i
        }
        XCTAssertTrue(settledIdle, "Shattered pills & backing squares must settle cleanly to 0 Hz rest with zero floor jitter")
        let expectedFloorY = Float(screenSize.height) - 22.0
        for (_, b) in ctrl.windowShatter.bodies {
            let hw = Float(b.homeRectPt.width) * 0.5
            let hh = Float(b.homeRectPt.height) * 0.5
            let effH = abs(hw * sinf(b.angle)) + abs(hh * cosf(b.angle))
            let bottom = Float(b.homeRectPt.midY) + b.offset.y + effH
            XCTAssertEqual(bottom + b.restFloorLiftY, expectedFloorY, accuracy: 1.0, "Body \(b.id) must settle on the unified full-screen floor")
        }

        // Rebuild scene at final settled floor coordinates so drag & marble hit tests inspect exact resting coordinates
        ctx.beginFrame(viewportPt: screenSize, scale: 2.0, isLightMode: false, time: 6.0)
        ctrl.buildScene(ctx: ctx, viewportPt: screenSize, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let settledScene = ctx.finishScene()
        let settledReformHit = try XCTUnwrap(settledScene.hitRegions.first(where: { $0.id == "lab7_toggle_shatter_window" }))

        // Verify the 3 detached macOS stoplight marbles are live, hit-testable, and draggable!
        for marbleActionID in ["outer_win_close", "outer_win_mini", "outer_win_zoom"] {
            let mHit = try XCTUnwrap(settledScene.hitRegions.first(where: { $0.id == marbleActionID }), "Detached marble \(marbleActionID) must register HitRegion")
            XCTAssertEqual(settledScene.hitTest(pointPt: mHit.screenCenterPt)?.id, marbleActionID)
        }
        let closeMarbleHit = try XCTUnwrap(settledScene.hitRegions.first(where: { $0.id == "outer_win_close" }))
        let mBefore = try XCTUnwrap(ctrl.windowShatter.trafficMarbles.first(where: { $0.id == "tl_close" }))
        XCTAssertTrue(ctrl.handlePointerDown(pointPt: closeMarbleHit.screenCenterPt, clickCount: 1, modifiers: []))
        ctrl.handlePointerDrag(pointPt: CGPoint(x: closeMarbleHit.screenCenterPt.x + 28, y: closeMarbleHit.screenCenterPt.y - 22))
        ctrl.handlePointerUp(pointPt: CGPoint(x: closeMarbleHit.screenCenterPt.x + 28, y: closeMarbleHit.screenCenterPt.y - 22))
        let mAfter = try XCTUnwrap(ctrl.windowShatter.trafficMarbles.first(where: { $0.id == "tl_close" }))
        XCTAssertGreaterThan(hypot(mAfter.x - mBefore.x, mAfter.y - mBefore.y), 15.0, "Detached traffic-light marble must be draggable")
        XCTAssertEqual(ctrl.windowShatter.phase, .shattered, "Dragging marble > 6pt must fling without firing close")

        // Verify transparentOverlay keeps metalLayer & window transparent even when attached to a live NSWindow!
        let overlayWin = NSWindow(contentRect: NSRect(origin: .zero, size: CGSize(width: 400, height: 300)), styleMask: [.borderless], backing: .buffered, defer: false)
        let overlayCanvas = try ZeroKitCanvasView(frame: NSRect(origin: .zero, size: CGSize(width: 400, height: 300)), device: dev)
        overlayCanvas.behindWindowMode = .transparentOverlay
        overlayWin.contentView = overlayCanvas
        XCTAssertFalse(overlayCanvas.metalLayer.isOpaque, "transparentOverlay must keep CAMetalLayer transparent after viewDidMoveToWindow")
        XCTAssertFalse(overlayWin.isOpaque, "transparentOverlay must keep overlay NSWindow transparent over macOS desktop")
        XCTAssertTrue(overlayCanvas.acceptsFirstMouse(for: nil), "transparentOverlay must accept first mouse click when backgrounded")

        // Verify grab-and-fling drag moves a fallen pill and releases cleanly without freezing grabbedBodyID!
        let dragStart = settledReformHit.screenCenterPt
        let bodyBeforeDrag = try XCTUnwrap(ctrl.windowShatter.bodies["btn_shatter_window"])
        XCTAssertTrue(ctrl.handlePointerDown(pointPt: dragStart, clickCount: 1, modifiers: []), "Pointer down on fallen pill must capture drag")
        XCTAssertTrue(ctrl.windowShatter.isDraggingBody)
        ctrl.handlePointerDrag(pointPt: CGPoint(x: dragStart.x + 36, y: dragStart.y - 24))
        ctrl.handlePointerUp(pointPt: CGPoint(x: dragStart.x + 36, y: dragStart.y - 24))
        XCTAssertFalse(ctrl.windowShatter.isDraggingBody, "Pointer up must release grabbedBodyID so body is never frozen")
        XCTAssertEqual(ctrl.windowShatter.phase, .shattered, "Dragging (> 6pt) Reform Window must fling it without firing click")
        let bodyAfterDrag = try XCTUnwrap(ctrl.windowShatter.bodies["btn_shatter_window"])
        XCTAssertGreaterThan(hypot(bodyAfterDrag.offset.x - bodyBeforeDrag.offset.x, bodyAfterDrag.offset.y - bodyBeforeDrag.offset.y), 20.0, "Dragging must move the fallen rigid body")

        // Verify interrupted drag (key-window loss -> cancelActiveGestures) clears grabbedBodyID cleanly without firing click
        let dragPt2 = CGPoint(x: dragStart.x + 36, y: dragStart.y - 24)
        XCTAssertTrue(ctrl.handlePointerDown(pointPt: dragPt2, clickCount: 1, modifiers: []))
        XCTAssertTrue(ctrl.windowShatter.isDraggingBody)
        ctrl.cancelActiveGestures()
        XCTAssertFalse(ctrl.windowShatter.isDraggingBody, "cancelActiveGestures must clear grabbedBodyID so interrupted drags never freeze a body")
        XCTAssertEqual(ctrl.windowShatter.phase, .shattered)

        // Clicking another fallen tab while shattered must trigger reverse choreography reform
        // (window backing + photo first, live UI controls 1.5s later) and switch tab once intact!
        ctrl.handleAction(id: "tab_glass", pointPt: settledReformHit.screenCenterPt, modifiers: [], clickCount: 1)
        XCTAssertEqual(ctrl.windowShatter.phase, .reforming, "Navigating to another tab while shattered must auto-reform")
        XCTAssertEqual(ctrl.activeTab, .beyondCoreAnimation, "Destination tab content must wait until reform completes")
        for i in 0..<480 {
            _ = ctrl.step(dt: 1.0 / 120.0, viewportPt: screenSize, now: 8.0 + Double(i) / 120.0)
        }
        XCTAssertEqual(ctrl.windowShatter.phase, .intact, "Reforming must glide backing + photo then live controls cleanly back to .intact")
        XCTAssertEqual(ctrl.activeTab, .liquidGlassMedia, "Destination tab must activate automatically once reform finishes")
    }

    // 47. 36,500-Event / 12-Calendar / 365-Day Continuous Metal Calendar (Zero Cell Recycling, 0 MB Block Cache)
    @MainActor
    func testCalendar36kEventsOverlapOvernightAnd120HzFrameBudget() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let ctrl = ShowcaseController(swiftUIModel: SwiftUIComparisonModel())
        ctrl.activeTab = .collectionGrid
        ctrl.lab6Grid.viewMode = .calendar

        let cal = ctrl.lab13Calendar
        cal.ensureDataLoaded()
        XCTAssertEqual(cal.events.count, 36_500, "Calendar must generate exact 36,500 events (100/day × 365 days)")
        XCTAssertEqual(Calendar36kLab.calendars.count, 12, "Calendar must expose 12 distinct color-coded calendars")
        XCTAssertGreaterThan(cal.events.filter { $0.isOvernight }.count, 1_500, "Calendar must include overnight events crossing midnight")

        let vp = CGSize(width: 1280, height: 820)
        // Render initial 7D week view + verify visible cards, zero ghost clicks, and offscreen Metal render
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let scene = ctx.finishScene()
        XCTAssertGreaterThan(cal.lastRenderedCardCount, 100, "7-day week view must render dense visible event cards")
        let (_, metrics) = try comp.encodeOffscreen(scene: scene)
        XCTAssertLessThan(metrics.cpuEncodeMs, 8.33 * Self.ciTimeScale, "36.5k calendar initial frame must encode under 8.33 ms (got \(metrics.cpuEncodeMs) ms)")

        // Verify toggling calendars triggers smooth fade/reflow animation and reduces visible events cleanly
        let beforeVis = cal.lastVisibleEventCount
        XCTAssertTrue(cal.handleAction(id: "lab13_cal_0"))
        XCTAssertTrue(cal.handleAction(id: "lab13_cal_1"))
        XCTAssertTrue(cal.isAnimating, "Toggling calendar filters must animate fade/scale and overlap-lane reflow")
        for i in 1...40 {
            _ = cal.step(dt: 1.0 / 60.0, now: 0.05 + Double(i) / 60.0)
        }
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0.8)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: true, hoveredID: nil, focusedID: nil, pointerPt: nil)
        _ = ctx.finishScene()
        XCTAssertLessThan(cal.lastVisibleEventCount, beforeVis, "Disabling calendars must immediately reduce visible event count")

        // Verify zero-drift log-space preset zoom (7D -> 1D -> 14D) and multi-event pinch hold anchored day rock-steady!
        let anchorBeforeZoom = cal.currentDayAt(viewportFrac: 0.5)
        cal.setVisibleDaysPreset(1.0)
        for i in 1...45 {
            _ = cal.step(dt: 1.0 / 120.0, now: 0.9 + Double(i) / 120.0)
            let midDay = cal.currentDayAt(viewportFrac: 0.5)
            XCTAssertEqual(midDay, anchorBeforeZoom, accuracy: 0.02, "7D->1D preset zoom must keep center day locked (frame \(i))")
        }
        cal.setVisibleDaysPreset(14.0)
        for i in 1...45 {
            _ = cal.step(dt: 1.0 / 120.0, now: 1.3 + Double(i) / 120.0)
            let midDay = cal.currentDayAt(viewportFrac: 0.5)
            XCTAssertEqual(midDay, anchorBeforeZoom, accuracy: 0.02, "1D->14D preset zoom must keep center day locked (frame \(i))")
        }
        // Multiple rapid pinch events between frames (simulating 240 Hz trackpad magnify) must not jump!
        let pinchPt = CGPoint(x: 460, y: 400)
        let pinchFrac = Float((pinchPt.x - 76.0) / (1280.0 - 36.0 - 58.0 - 11.0))
        let anchorPinch = cal.currentDayAt(viewportFrac: pinchFrac)
        cal.handlePinch(delta: 0.18, pointerPt: pinchPt)
        cal.handlePinch(delta: 0.18, pointerPt: pinchPt)
        cal.handlePinch(delta: -0.12, pointerPt: pinchPt)
        XCTAssertEqual(cal.currentDayAt(viewportFrac: pinchFrac), anchorPinch, accuracy: 0.02, "Rapid back-to-back pinch events must stay anchored at cursor")

        // Restore ALL 12 calendars (single All toggle from 10/12 -> 12/12!) and verify full 12-calendar stress run
        XCTAssertTrue(cal.handleAction(id: "lab13_cal_all"))
        XCTAssertEqual(cal.enabledCalendarsMask, 0x0FFF, "Single All toggle from partial mask must re-enable all 12 calendars")
        cal.startStressTest(now: 2.0)
        XCTAssertEqual(cal.enabledCalendarsMask, 0x0FFF, "Stress test must enforce all 12 calendars enabled")
        for i in 1...60 {
            let t = 2.0 + Double(i) * (5.0 / 60.0)
            let t0 = CACurrentMediaTime()
            _ = cal.step(dt: 1.0 / 60.0, now: t)
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: Float(t))
            ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
            let s = ctx.finishScene()
            let buildMs = (CACurrentMediaTime() - t0) * 1000.0
            if i % 15 == 0 {
                let (_, m) = try comp.encodeOffscreen(scene: s)
                cal.recordStressFrame(cpuMs: buildMs + m.cpuEncodeMs, gpuMs: m.gpuExecMs)
                XCTAssertLessThan(m.cpuEncodeMs, 8.33 * Self.ciTimeScale, "Stress frame \(i) CPU encode exceeded 8.33 ms")
            }
        }
        cal.stopStressTest()
        let summary = try XCTUnwrap(cal.lastStressSummary)
        XCTAssertGreaterThan(summary.frames, 0)
        XCTAssertGreaterThan(cal.events.filter { $0.durationMinutes >= 1440 }.count, 300, "Dataset must include full-day 24h events")
    }

    @MainActor
    func testMobileStreamAnchorPreservesMomentumAndZeroDrift() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)
        let lab = StreamingTranscriptLab()
        lab.isCompactMobile = true
        lab.advanceForDemo(seconds: 3.5)

        let vp = CGRect(x: 0, y: 0, width: 402, height: 610)
        func renderFrame(era: Float = 5.0) -> RenderScene {
            ctx.beginFrame(viewportPt: CGSize(width: 402, height: 874), scale: 3.0, isLightMode: false, time: 1.0)
            ctx.setEraProgress(era)
            lab.buildCompactMobileScene(ctx: ctx, viewport: vp, pressedID: nil)
            return ctx.finishScene()
        }
        _ = renderFrame()

        // Scroll up so user is reading stream_asst_1 / stream_diff_1 below completed tool cards
        lab.handleTouchScroll(deltaY: -260, began: true, ended: false)
        lab.handleTouchScroll(deltaY: 0, began: false, ended: true, releaseVelocityY: 0)
        XCTAssertFalse(lab.isAutoFollow, "Scrolling up must disengage tail auto-follow")
        XCTAssertEqual(lab.scroll.velocity, 0, accuracy: 0.01, "Slow release must clear stale velocity")

        // 1. Stationary above-viewport tool expansion/collapse -> exact 0.0 pt drift
        let beforeY = lab.anchorScreenY(for: "stream_asst_1")
        XCTAssertTrue(lab.triggerAboveViewportExpansion(), "Must find a tool card strictly above viewport to expand/collapse")
        let afterY = lab.anchorScreenY(for: "stream_asst_1")
        if let b = beforeY, let a = afterY {
            XCTAssertEqual(a, b, accuracy: 0.02, "Stationary above-viewport tool expansion must maintain 0.0 pt anchor drift")
        }
        XCTAssertEqual(lab.maxAnchorDriftPt, 0.0, accuracy: 0.02)

        // 2. Active touch drag must NOT be ended by above-viewport tool expansion!
        lab.handleTouchScroll(deltaY: -20, began: true, ended: false)
        XCTAssertTrue(lab.scroll.isGestureActive)
        _ = lab.triggerAboveViewportExpansion()
        XCTAssertTrue(lab.scroll.isGestureActive, "Anchor compensation must NOT cancel an active touch drag")
        lab.handleTouchScroll(deltaY: 0, began: false, ended: true, releaseVelocityY: -420)
        XCTAssertEqual(lab.scroll.velocity, -420, accuracy: 0.5, "Fast fling must carry momentum")

        // 3. Decelerating fling momentum must NOT be zeroed by above-viewport tool expansion!
        _ = lab.triggerAboveViewportExpansion()
        XCTAssertLessThan(lab.scroll.velocity, -350, "Anchor compensation must preserve active fling momentum")

        // 4. Touching moving content immediately stops stale fling momentum!
        lab.handleTouchScroll(deltaY: 0, began: true, ended: false)
        XCTAssertEqual(lab.scroll.velocity, 0, accuracy: 0.01, "Touching moving transcript must immediately arrest momentum")
        lab.handleTouchScroll(deltaY: 0, began: false, ended: true, releaseVelocityY: 0)
        XCTAssertEqual(lab.scroll.velocity, 0, accuracy: 0.01, "Lifting stationary finger must NOT resume old fling")

        // 5. Verify compact 89pt landscape viewport reaches the live tail without clipping!
        let landscapeVP = CGRect(x: 0, y: 146, width: 667, height: 89)
        ctx.beginFrame(viewportPt: CGSize(width: 667, height: 375), scale: 2.0, isLightMode: false, time: 1.0)
        ctx.setEraProgress(5.0)
        lab.buildCompactMobileScene(ctx: ctx, viewport: landscapeVP, pressedID: nil)
        _ = ctx.finishScene()
        XCTAssertTrue(lab.handleAction(id: "stream_jump_live"))
        XCTAssertEqual(lab.scroll.viewportExtent, 89.0, accuracy: 0.5, "Compact landscape Stream must use actual 89pt viewport height, not 200pt desktop floor")
        XCTAssertEqual(lab.scroll.offset, lab.scroll.maxOffset, accuracy: 0.5)
        ctx.beginFrame(viewportPt: CGSize(width: 667, height: 375), scale: 2.0, isLightMode: false, time: 1.0)
        ctx.setEraProgress(5.0)
        lab.buildCompactMobileScene(ctx: ctx, viewport: landscapeVP, pressedID: nil)
        let landScene = ctx.finishScene()
        // Final revealed card bottom AND its final prose line / cursor (~34pt above card bottom) must be 100% inside the 89pt landscape viewport!
        let lastCard = try XCTUnwrap(
            landScene.hitRegions.filter({ $0.groupID == "stream_transcript_scroll" }).max(by: { $0.rectPt.maxY < $1.rectPt.maxY }),
            "Expected visible transcript cards in 89pt landscape viewport"
        )
        XCTAssertLessThanOrEqual(lastCard.rectPt.maxY, landscapeVP.maxY + 1.0, "Final Stream card bottom must fit inside 89pt landscape viewport")
        XCTAssertGreaterThanOrEqual(lastCard.rectPt.maxY - 34.0, landscapeVP.minY + 10.0, "Final prose line and streaming cursor must sit cleanly inside the 89pt landscape viewport (not clipped above top)")

        // 6. Verify 4.999 == 5.0 pixel-identical mobile Stream offscreen GPU render!
        let (img4999, _) = try comp.encodeOffscreen(scene: renderFrame(era: 4.999))
        let (img5000, _) = try comp.encodeOffscreen(scene: renderFrame(era: 5.0))
        XCTAssertEqual(extractRGBA(img4999), extractRGBA(img5000), "4.999 must render pixel-identically to 5.0 in mobile Stream")
    }

    @MainActor
    func testMobileCalendarInterruptedZoomInspectorAndNonOverlapping7D() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)
        let cal = Calendar36kLab()
        cal.configureForMobile(defaultVisibleDays: 1.0, defaultHourHeight: 66.0)

        let cardR = CGRect(x: 14, y: 170, width: 374, height: 530)
        func renderCal(era: Float = 5.0) -> RenderScene {
            ctx.beginFrame(viewportPt: CGSize(width: 402, height: 874), scale: 3.0, isLightMode: false, time: 1.0)
            ctx.setEraProgress(era)
            cal.buildMobileScene(ctx: ctx, gridCardRect: cardR, pressedID: nil)
            return ctx.finishScene()
        }
        _ = renderCal()

        // 1. Reproduce Astra's P0 crash scenario: 1D -> tap 7D -> immediately grab & hold at ~42 ms!
        cal.setVisibleDaysPreset(7.0)
        for i in 1...5 {
            _ = cal.step(dt: 1.0 / 120.0, now: Double(i) / 120.0)
        }
        cal.handleTouchPan2D(deltaX: 0, deltaY: 0, began: true, ended: false)
        for i in 6...30 {
            _ = cal.step(dt: 1.0 / 120.0, now: Double(i) / 120.0)
            _ = renderCal() // Must NEVER crash with out-of-bounds dayHeaders indexing!
        }
        cal.handleTouchPan2D(deltaX: 0, deltaY: 0, began: false, ended: true, releaseVelX: -500, releaseVelY: -300)
        XCTAssertLessThan(cal.scrollX.velocity, -400)
        // Touching moving calendar must immediately stop stale momentum
        cal.handleTouchPan2D(deltaX: 0, deltaY: 0, began: true, ended: false)
        XCTAssertEqual(cal.scrollX.velocity, 0, accuracy: 0.01)
        XCTAssertEqual(cal.scrollY.velocity, 0, accuracy: 0.01)
        cal.handleTouchPan2D(deltaX: 0, deltaY: 0, began: false, ended: true, releaseVelX: 0, releaseVelY: 0)
        XCTAssertEqual(cal.scrollX.velocity, 0, accuracy: 0.01)

        // 2. Verify Event Inspector full-surface hit isolation above underlying events
        cal.configureForMobile(defaultVisibleDays: 3.0, defaultHourHeight: 66.0)
        cal.selectDemoMiddayEvent()
        let inspScene = renderCal()
        let inspR = cal.inspectorRect
        XCTAssertFalse(inspR.isEmpty)
        let bgHit = inspScene.hitTest(pointPt: CGPoint(x: inspR.minX + 40, y: inspR.midY))
        XCTAssertEqual(bgHit?.id, "lab13_insp_bg", "Tapping inspector title/background must be consumed by inspector, never underlying event!")

        // 3. Verify 7D mobile event hit regions NEVER overlap horizontally within the same day & overlapping time!
        cal.selectedEventID = nil
        cal.configureForMobile(defaultVisibleDays: 7.0, defaultHourHeight: 66.0)
        let scene7D = renderCal()
        let evHits = scene7D.hitRegions.filter { $0.id.hasPrefix("lab13_ev_") }
        XCTAssertGreaterThan(evHits.count, 50)
        for i in 0..<evHits.count {
            let a = evHits[i].rectPt
            for j in (i + 1)..<evHits.count {
                let b = evHits[j].rectPt
                if a.minY < b.maxY - 0.5 && b.minY < a.maxY - 0.5 {
                    let overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                    XCTAssertLessThanOrEqual(overlapX, 0.05, "7D event hit regions must never horizontally overlap (\(evHits[i].id) vs \(evHits[j].id): \(overlapX)pt)")
                }
            }
        }

        // 4. Verify Today during an in-flight 1D->7D preset zoom lands on May 11 (todayDayIndex)!
        cal.configureForMobile(defaultVisibleDays: 1.0, defaultHourHeight: 66.0)
        _ = renderCal()
        cal.setVisibleDaysPreset(7.0)
        for i in 1...5 {
            _ = cal.step(dt: 1.0 / 120.0, now: 1.0 + Double(i) / 120.0)
        }
        cal.jumpToToday()
        for i in 1...90 {
            _ = cal.step(dt: 1.0 / 120.0, now: 1.1 + Double(i) / 120.0)
        }
        let landedDay = cal.currentDayAt(viewportFrac: 0.0)
        XCTAssertEqual(landedDay, Float(Calendar36kLab.todayDayIndex), accuracy: 0.25, "Today during preset zoom must land on May 11")

        // 5. Verify disabling a calendar, scrolling offscreen, and re-enabling before fade completes cleans exitingByDay!
        cal.configureForMobile(defaultVisibleDays: 3.0, defaultHourHeight: 66.0)
        _ = renderCal()
        XCTAssertTrue(cal.handleAction(id: "lab13_cal_0")) // disable calendar 0
        _ = cal.step(dt: 1.0 / 60.0, now: 2.0)
        cal.handleTouchPan2D(deltaX: 1200, deltaY: 0, began: true, ended: false)
        cal.handleTouchPan2D(deltaX: 0, deltaY: 0, began: false, ended: true, releaseVelX: 0, releaseVelY: 0)
        _ = renderCal()
        XCTAssertTrue(cal.handleAction(id: "lab13_cal_0")) // re-enable calendar 0 while original day is offscreen
        for i in 1...120 {
            _ = cal.step(dt: 1.0 / 60.0, now: 2.1 + Double(i) / 60.0)
        }
        XCTAssertFalse(cal.isAnimating, "Re-enabling a calendar after scrolling offscreen must not leave exitingByDay stuck animating")
        let afterReenable = renderCal()
        XCTAssertGreaterThan(afterReenable.hitRegions.filter { $0.id.hasPrefix("lab13_ev_") }.count, 10, "Event interactivity must be restored")

        // 6. Verify compact landscape bounds keep gridViewport and inspector strictly inside cardR!
        let landscapeCard = CGRect(x: 14, y: 140, width: 639, height: 100)
        cal.selectDemoMiddayEvent()
        ctx.beginFrame(viewportPt: CGSize(width: 667, height: 375), scale: 2.0, isLightMode: false, time: 1.0)
        ctx.setEraProgress(5.0)
        cal.buildMobileScene(ctx: ctx, gridCardRect: landscapeCard, pressedID: nil)
        _ = ctx.finishScene()
        XCTAssertLessThanOrEqual(cal.gridViewportRect.maxY, landscapeCard.maxY + 0.5)
        XCTAssertLessThanOrEqual(cal.inspectorRect.maxY, landscapeCard.maxY + 0.5)

        // 7. Verify 4.999 == 5.0 pixel-identical mobile Calendar offscreen GPU render!
        let (img4999, _) = try comp.encodeOffscreen(scene: renderCal(era: 4.999))
        let (img5000, _) = try comp.encodeOffscreen(scene: renderCal(era: 5.0))
        XCTAssertEqual(extractRGBA(img4999), extractRGBA(img5000), "4.999 must render pixel-identically to 5.0 in mobile Calendar")
    }

    @MainActor
    func testMobileMarkdown100MBParallelIndexDoublePrecisionAndEviction() throws {
        // Pure CPU test (NO Metal required!): exercises >4 MB multi-core parallel indexer,
        // async off-main loading, 65M pt DoubleScrollAxis settle at 20/30/60/120 Hz + irregular frames,
        // locateBlock idempotency at 680pt, partial-chunk eviction positional stability,
        // exact-size structurally complete Markdown epilogue, and End=1.0 bottom pinning.
        let lab = MobileMarkdown100MBLab()
        XCTAssertEqual(MobileMarkdown100MBLab.defaultTargetBytes, 100 * 1024 * 1024)

        // 1. Verify DoubleScrollAxis bottom overscroll at 100 MB scale (65,000,000 pt) settles to 0.0 pt at 120/60/30/20 Hz & irregular dt!
        for rate in [120.0, 60.0, 30.0, 20.0] {
            var axis = DoubleScrollAxis()
            axis.updateExtents(content: 65_000_000.0, viewport: 520.0)
            axis.snapTo(axis.maxOffset)
            let before1pt = axis.offset
            axis.applyDelta(1.0, isGestureBegan: true, isGestureEnded: false)
            XCTAssertGreaterThan(axis.offset, before1pt, "DoubleScrollAxis must preserve sub-4pt drags at 65M pt")
            axis.applyDelta(120.0, isGestureBegan: false, isGestureEnded: true)
            XCTAssertGreaterThan(axis.offset, axis.maxOffset)
            var settled = false
            let dt = Float(1.0 / rate)
            for _ in 0..<Int(rate * 4.0) {
                if !axis.step(dt: dt) {
                    settled = true
                    break
                }
            }
            XCTAssertTrue(settled, "65M pt bottom overscroll must settle cleanly at \(rate) Hz")
            XCTAssertEqual(axis.offset, axis.maxOffset, accuracy: 0.01, "Final offset must land exactly on maxOffset at \(rate) Hz")
        }
        // Irregular frame dt stress (mix of 1/20s, 1/120s, 1/30s)
        do {
            var axis = DoubleScrollAxis()
            axis.updateExtents(content: 65_000_000.0, viewport: 520.0)
            axis.snapTo(axis.maxOffset)
            axis.applyDelta(140.0, isGestureBegan: true, isGestureEnded: true)
            let dts: [Float] = [1.0 / 20.0, 1.0 / 120.0, 1.0 / 30.0, 1.0 / 60.0]
            var settled = false
            for i in 0..<240 {
                if !axis.step(dt: dts[i % dts.count]) { settled = true; break }
            }
            XCTAssertTrue(settled)
            XCTAssertEqual(axis.offset, axis.maxOffset, accuracy: 0.01)
        }

        // 2. Async load a 5 MB corpus (> 4 MB threshold -> exercises multi-core parallel NEON memchr indexer + background chunk builder!)
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("zerokit_unit_md_5mb_\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        let targetBytes = 5 * 1024 * 1024
        let exp = expectation(description: "Async 5 MB parallel Markdown load")
        lab.ensureLoadedAsync(targetBytes: targetBytes, url: tmpURL) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 10.0)

        XCTAssertTrue(lab.isLoaded)
        XCTAssertEqual(lab.byteCount, targetBytes)
        XCTAssertGreaterThan(lab.blocks.count, 25_000)
        XCTAssertGreaterThan(lab.chunks.count, 100)
        XCTAssertGreaterThan(lab.totalLines, 80_000)
        XCTAssertFalse(lab.decodeBlock(0).isEmpty)

        // Verify structurally complete Markdown epilogue (exact byte count, ends with newline, no unclosed code fence or truncated word!)
        let lastBlockText = lab.decodeBlock(lab.blocks.count - 1).trimmingCharacters(in: .whitespaces)
        let prevBlockText = lab.decodeBlock(lab.blocks.count - 2)
        XCTAssertTrue(prevBlockText.contains("End of ZeroKit Markdown Corpus") || lastBlockText.contains("End of ZeroKit Markdown Corpus"), "Corpus must end with a complete epilogue heading")
        XCTAssertTrue(lastBlockText.hasSuffix("."), "Final corpus paragraph must end cleanly on a sentence boundary, got: \(lastBlockText)")
        XCTAssertNotEqual(lab.blocks.last?.kind, .codeBlock, "Exact-size corpus must never terminate inside an unclosed code fence")
        XCTAssertFalse(lab.step(dt: 1.0 / 120.0), "Settled lab must rest at 0 Hz Idle")

        // 3. Verify locateBlock idempotency at 680 pt width (must not jump 255 -> 266!)
        lab.recomputeChunkPrefixSums(widthPt: 680.0)
        let probeY = lab.chunks[0].totalHeight - 10.0
        let hitA = lab.locateBlock(atY: probeY, widthPt: 680.0)
        let hitB = lab.locateBlock(atY: probeY, widthPt: 680.0)
        XCTAssertEqual(hitA.blockIndex, hitB.blockIndex, "locateBlock must be idempotent across chunk boundary sync")
        XCTAssertEqual(hitA.blockTopY, hitB.blockTopY, accuracy: 0.01)

        // 4. Verify GENUINE partial-chunk eviction (populate BOTH sides of eviction boundary in chunk 1!)
        let layoutW: Float = 340.0
        lab.recomputeChunkPrefixSums(widthPt: layoutW)
        _ = lab.patchMeasuredHeight(blockIndex: 300, exactH: 215.0, widthPt: layoutW) // chunk 1, dist 450 >= 384 (EVICTED!)
        _ = lab.patchMeasuredHeight(blockIndex: 500, exactH: 94.0, widthPt: layoutW)  // chunk 1, dist 250 < 384 (RETAINED!)
        let anchorBefore = lab.blockTopY(for: 750, widthPt: layoutW)
        lab.scroll.updateExtents(content: 10.0 + lab.totalContentHeight + 24.0, viewport: 520.0)
        lab.scroll.snapTo(anchorBefore + 10.0)
        lab.evictDistantMeasurements(keepingNear: 750, widthPt: layoutW)
        XCTAssertTrue(lab.chunks[1].exactSynced, "Partially evicted chunk 1 must stay exactSynced via retained rebuild")
        let anchorAfter = lab.blockTopY(for: 750, widthPt: layoutW)
        XCTAssertEqual(anchorAfter + 10.0, lab.scroll.offset, accuracy: 0.01, "Anchor scroll offset must absorb exact partial eviction delta")
        let posAfterEvict = lab.blockTopY(for: 500, widthPt: layoutW)
        let posOnResync = lab.blockTopY(for: 500, widthPt: layoutW)
        XCTAssertEqual(posAfterEvict, posOnResync, accuracy: 0.001, "Partially evicted chunk must preserve retained block position with zero drift")
        var sumY: Double = 0
        for c in 0..<lab.chunks.count {
            XCTAssertEqual(lab.chunks[c].yStart, sumY, accuracy: 0.01, "Chunk \(c) yStart must match cumulative sum after eviction")
            sumY += lab.chunks[c].totalHeight
        }
        XCTAssertEqual(lab.totalContentHeight, sumY, accuracy: 0.01)

        // 5. Verify End (1.0) pinning survives orientation width reflow & Auto-Scrub toggles cleanly
        lab.jumpToFraction(1.0)
        XCTAssertTrue(lab.isPinnedToBottom)
        XCTAssertEqual(lab.scrollFraction, 1.0, accuracy: 0.0001)
        lab.recomputeChunkPrefixSums(widthPt: 680.0)
        XCTAssertEqual(lab.scrollFraction, 1.0, accuracy: 0.0001, "Bottom-pinned End must remain at 100% after orientation reflow")
        let bottomHit = lab.locateBlock(atY: max(0, lab.scroll.offset + 500.0 - 10.0), widthPt: 680.0)
        XCTAssertGreaterThanOrEqual(bottomHit.blockIndex, lab.blocks.count - 16, "End (1.0) must land on the final blocks of the corpus")

        XCTAssertTrue(lab.handleAction(id: "ios_md_scrub"))
        XCTAssertTrue(lab.step(dt: 1.0 / 120.0))
        XCTAssertTrue(lab.handleAction(id: "ios_md_scrub"))
        XCTAssertFalse(lab.step(dt: 1.0 / 120.0))

        // 6. Verify deterministic mmap cleanup
        lab.releaseMappedBuffer()
        XCTAssertNil(lab.mappedBuffer)
        XCTAssertTrue(lab.blocks.isEmpty)
        XCTAssertEqual(lab.loadState, .idle)
    }

    @MainActor
    func testMobileMarkdown100MBGPUIdentityAndEras() throws {
        try XCTSkipUnless(MTLCreateSystemDefaultDevice() != nil, "Metal device required for GPU rendering verification")
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, shaderOverride: ShowcaseShaderSource.libraryOverride)
        comp.renderHooks = ShowcaseRenderHooks.makeARExtrusionHooks()
        let ctx = RenderContext(atlas: comp.atlas)
        let lab = MobileMarkdown100MBLab()

        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("zerokit_unit_md_gpu_\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        let targetBytes = 2 * 1024 * 1024
        XCTAssertTrue(lab.loadSynchronously(targetBytes: targetBytes, url: tmpURL))

        let portraitVP = CGRect(x: 0, y: 180, width: 393, height: 520)
        func renderMD(vp: CGRect, screen: CGSize, era: Float, light: Bool, safeL: CGFloat = 0, safeR: CGFloat = 0) -> RenderScene {
            ctx.beginFrame(viewportPt: screen, scale: 2.0, isLightMode: light, time: 1.0)
            ctx.setEraProgress(era, timeline: .iOS)
            let theme: MobileMarkdown100MBLab.MobileTheme = era < 0.5
                ? .init(cardIsLight: true, isMonochrome: true, useContinuousCorners: false, softShadow: false, paperFill: SIMD4(1, 1, 1, 1), paperBorder: SIMD4(0, 0, 0, 1), paperRadius: 0, paperBorderW: 1.25)
                : .modern(isLightMode: light)
            lab.buildCompactMobileScene(
                ctx: ctx,
                viewport: vp,
                isLightMode: light,
                theme: theme,
                horizontalSafeInsetLeft: safeL,
                horizontalSafeInsetRight: safeR
            )
            return ctx.finishScene()
        }

        // 1. Render ALL 6 iOS eras in BOTH Dark AND Light (12 combos!) across Top / Mid / End (1.0) with zero blanks!
        for frac: Double in [0.0, 0.5, 1.0] {
            lab.jumpToFraction(frac)
            for era: Float in [0.0, 1.0, 2.0, 3.0, 4.0, 5.0] {
                for light in [false, true] {
                    _ = renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: era, light: light)
                    XCTAssertGreaterThan(lab.lastDrawnBlockCount, 0, "Visible blocks must be drawn at frac \(frac) era \(era) light \(light)")
                }
            }
        }
        XCTAssertEqual(lab.blankFrameCount, 0, "Zero blank frames allowed during 0%->100% scrubs across all 6 eras Dark & Light")
        XCTAssertTrue(lab.isPinnedToBottom)
        XCTAssertEqual(lab.scrollFraction, 1.0, accuracy: 0.0001, "End (1.0) must stay pinned at 100% after redraws")
        XCTAssertEqual(lab.lastVisibleBlockRange.upperBound, lab.blocks.count, "End (1.0) must draw right to the final block")

        // 2. Verify thumb grab -> redraw (34pt -> 44pt thumb expansion!) -> stationary drag produces ZERO scroll jump!
        lab.jumpToFraction(0.5)
        _ = renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 5.0, light: false)
        let beforeGrab = lab.scroll.offset
        let grabPt = CGPoint(x: lab.scrubThumbRect.midX, y: lab.scrubThumbRect.minY + lab.scrubThumbRect.height * 0.72)
        lab.beginThumbScrub(at: grabPt)
        // Redraw with isDraggingThumb == true so thumb expands from 34pt to 44pt!
        _ = renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 5.0, light: false)
        // Stationary drag at exact same finger location must produce 0.0 pt displacement!
        lab.updateThumbScrub(at: grabPt)
        XCTAssertEqual(lab.scroll.offset, beforeGrab, accuracy: 0.01, "Stationary drag after thumb expansion (34->44pt) must produce 0.0 pt jump")
        lab.updateThumbScrub(at: CGPoint(x: lab.scrubThumbRect.midX, y: lab.scrubTrackRect.maxY + 40))
        _ = renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 5.0, light: false)
        XCTAssertEqual(lab.scrollFraction, 1.0, accuracy: 0.0001, "Dragging thumb to bottom of track must stay pinned at 100% after redraw")
        lab.endThumbScrub()

        // 2b. Verify stationary thumb grab 500 pt before End produces 0.0 pt jump (NO false 0.9999 pin!)
        lab.jumpToFraction(1.0)
        _ = renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 5.0, light: false)
        lab.handleTouchScroll(deltaY: 0, began: true, ended: false)
        lab.handleTouchScroll(deltaY: -500, began: false, ended: false)
        lab.handleTouchScroll(deltaY: 0, began: false, ended: true)
        _ = renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 5.0, light: false)
        XCTAssertFalse(lab.isPinnedToBottom)
        let nearEndOffset = lab.scroll.offset
        let nearEndPt = CGPoint(x: lab.scrubThumbRect.midX, y: lab.scrubThumbRect.midY)
        lab.beginThumbScrub(at: nearEndPt)
        _ = renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 5.0, light: false)
        lab.updateThumbScrub(at: nearEndPt)
        XCTAssertEqual(lab.scroll.offset, nearEndOffset, accuracy: 0.01, "Stationary thumb grab 500pt before End must produce 0.0 pt jump")
        XCTAssertFalse(lab.isPinnedToBottom)
        lab.endThumbScrub()

        // 2c. Verify backward scroll across a previously unresolved chunk NEVER jumps forward (P1-02)!
        let wideVP = CGRect(x: 0, y: 120, width: 746, height: 167)
        lab.recomputeChunkPrefixSums(widthPt: 680.0)
        let chunkTarget = min(20, max(2, lab.chunks.count - 2))
        lab.scroll.updateExtents(content: 10.0 + lab.totalContentHeight + 24.0, viewport: 165.0)
        lab.scroll.snapTo(10.0 + lab.chunks[chunkTarget].yStart)
        _ = renderMD(vp: wideVP, screen: CGSize(width: 746, height: 393), era: 5.0, light: false)
        let firstBeforeBack = lab.lastVisibleBlockRange.lowerBound
        lab.handleTouchScroll(deltaY: 0, began: true, ended: false)
        lab.handleTouchScroll(deltaY: -1, began: false, ended: false)
        _ = renderMD(vp: wideVP, screen: CGSize(width: 746, height: 393), era: 5.0, light: false)
        lab.handleTouchScroll(deltaY: 0, began: false, ended: true)
        XCTAssertLessThanOrEqual(lab.lastVisibleBlockRange.lowerBound, firstBeforeBack, "Scrolling backward 1pt across an unresolved chunk must NEVER jump forward")

        // 2d. Verify hard downward flick from Top in compact 167pt landscape viewport produces ZERO blank frames (P2-04)!
        lab.jumpToFraction(0.0)
        _ = renderMD(vp: wideVP, screen: CGSize(width: 746, height: 393), era: 5.0, light: false)
        lab.handleTouchScroll(deltaY: 0, began: true, ended: false)
        lab.handleTouchScroll(deltaY: -70, began: false, ended: false)
        _ = renderMD(vp: wideVP, screen: CGSize(width: 746, height: 393), era: 5.0, light: false)
        lab.handleTouchScroll(deltaY: -100, began: false, ended: false)
        _ = renderMD(vp: wideVP, screen: CGSize(width: 746, height: 393), era: 5.0, light: false)
        lab.handleTouchScroll(deltaY: 0, began: false, ended: true, releaseVelocityY: -5010)
        for _ in 0..<8 {
            _ = lab.step(dt: 1.0 / 60.0)
            _ = renderMD(vp: wideVP, screen: CGSize(width: 746, height: 393), era: 5.0, light: false)
        }
        XCTAssertEqual(lab.blankFrameCount, 0, "Hard overscroll flick in 167pt compact landscape must never produce a blank frame")

        // 3. Verify measured character-boundary wrap for long identifiers, URLs, strings, and Unicode!
        let maxCodeW: Float = 260.0
        let trickyLines = [
            "let ultraLongIdentifierNameWithoutAnySpacesForZeroKitMetalPipelineValidationCheck = 42",
            "const endpoint = \"https://spec.zerokit.dev/architecture/zero-copy-mmap-chunked-reflow/v2/report?mode=120hz&verify=true\"",
            "let unicodeBanner = \"ZeroKit日本語テスト高速レンダリング検証文字列コンテナ境界チェック\""
        ]
        for rawLine in trickyLines {
            let wrapped = lab.wrapCodeForTesting(raw: rawLine, maxLineWidthPt: maxCodeW, atlas: comp.atlas)
            XCTAssertGreaterThan(wrapped.count, 1, "Oversized code token must wrap onto multiple lines: \(rawLine)")
            let rejoined = wrapped.enumerated().map { idx, s in idx == 0 ? s : (s.hasPrefix("  ") ? String(s.dropFirst(2)) : s) }.joined()
            XCTAssertEqual(rejoined, rawLine, "Wrapping must preserve 100% of characters without silent loss")
            for wl in wrapped {
                let w = Float(comp.atlas.measureWidth(text: wl, role: .mono, sizePt: 10.5))
                XCTAssertLessThanOrEqual(w, maxCodeW + 14.0, "Wrapped code line must fit within code clip width: \(wl)")
            }
        }

        // 4. Verify compact landscape viewport with horizontal safe areas (Dynamic Island / notch) draws cleanly!
        let landscapeVP = CGRect(x: 0, y: 120, width: 852, height: 150)
        _ = renderMD(vp: landscapeVP, screen: CGSize(width: 852, height: 393), era: 5.0, light: false, safeL: 59, safeR: 59)
        XCTAssertGreaterThan(lab.lastDrawnBlockCount, 0)
        XCTAssertLessThanOrEqual(lab.scrubTrackRect.maxX, 852 - 59, "Landscape fast-scrubber must respect right safe-area inset")

        // 5. Verify 4.999 == 5.0 exact GPU pixel identity in BOTH Dark & Light AND Portrait & Landscape!
        lab.jumpToFraction(0.5)
        for light in [false, true] {
            _ = renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 5.0, light: light)
            let (img4999, _) = try comp.encodeOffscreen(scene: renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 4.999, light: light))
            let (img5000, _) = try comp.encodeOffscreen(scene: renderMD(vp: portraitVP, screen: CGSize(width: 393, height: 852), era: 5.0, light: light))
            XCTAssertEqual(extractRGBA(img4999), extractRGBA(img5000), "4.999 must render pixel-identically to 5.0 in Markdown (light=\(light))")
        }

        // 6. Verify 4.999 == 5.0 exact GPU pixel identity for 3D Book + Extruded 3D AR + Rotated Shards + Landscape on iOS timeline!
        func render3DAndShards(vp: CGSize, arMode: Bool, era: Float, light: Bool) -> RenderScene {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: light, time: 1.0)
            ctx.setEraProgress(era, timeline: .iOS)
            let layer: RenderLayer = arMode ? .cardOverlays : .baseChrome
            ctx.stage3D = StagePerspective3D(
                amount: 1.0,
                centerPt: SIMD2<Float>(Float(vp.width * 0.5), Float(vp.height * 0.5)),
                pitchRad: arMode ? 0.03 : 0.34,
                yawRad: arMode ? -0.22 : 0.14,
                foldRad: arMode ? 0.0 : 0.13,
                scaleFactor: arMode ? 1.02 : 0.84,
                perspDistPt: 680,
                glyphExtrudeDepthPt: arMode ? 10.0 : 0.0,
                effectStrength: arMode ? 1.0 : 0.0,
                reflectionPlaneYPt: arMode ? Float(vp.height * 0.78) : 0.0,
                suppressDefaultGlyphPass: arMode,
                layerMask: 1 << layer.rawValue
            )
            if !arMode {
                ctx.addRect(CGRect(x: 32, y: 100, width: vp.width - 64, height: vp.height - 200), radiusPt: 10, fill: light ? SIMD4(0.99, 0.985, 0.97, 1) : SIMD4(0.11, 0.115, 0.13, 1), layer: layer, bypassStyleTransform: true)
            }
            ctx.drawText("Living Typography", xPt: 48, yPt: 140, role: .serifMedium, sizePt: 20.0, color: (arMode || !light) ? SIMD4(0.97, 0.985, 1.0, 0.99) : SIMD4(0.1, 0.1, 0.12, 1), layer: layer)
            ctx.withTransform(offsetPt: .zero, pivotPt: CGPoint(x: 160, y: vp.height * 0.62), angleRad: 0.42) {
                ctx.addRect(CGRect(x: 136, y: vp.height * 0.62 - 24, width: 48, height: 48), radiusPt: 4, fill: SIMD4(0.24, 0.56, 0.92, 0.95), border: SIMD4(1, 1, 1, 0.28), borderWidthPt: 0.6, layer: .cards)
            }
            ctx.addLiquidGlass(CGRect(x: 20, y: vp.height - 84, width: vp.width - 40, height: 56), radiusPt: 28, layer: .glassChrome)
            return ctx.finishScene()
        }
        for (vp, arMode) in [(CGSize(width: 393, height: 852), false), (CGSize(width: 393, height: 852), true), (CGSize(width: 852, height: 393), true)] {
            for light in [false, true] {
                let (b4999, _) = try comp.encodeOffscreen(scene: render3DAndShards(vp: vp, arMode: arMode, era: 4.999, light: light))
                let (b5000, _) = try comp.encodeOffscreen(scene: render3DAndShards(vp: vp, arMode: arMode, era: 5.0, light: light))
                XCTAssertEqual(extractRGBA(b4999), extractRGBA(b5000), "4.999 must render pixel-identically to 5.0 (vp=\(vp), ar=\(arMode), light=\(light))")
            }
        }

        lab.releaseMappedBuffer()
    }

    func testPortraitStagePerspective3DRoundTrip() {
        let book3D = StagePerspective3D(
            amount: 1.0,
            centerPt: SIMD2<Float>(201, 420),
            pitchRad: 0.34,
            yawRad: 0.14,
            foldRad: 0.12,
            scaleFactor: 0.84,
            perspDistPt: 680,
            glyphExtrudeDepthPt: 0,
            effectStrength: 0,
            reflectionPlaneYPt: 0,
            layerMask: 1 << RenderLayer.baseChrome.rawValue
        )
        for pt in [CGPoint(x: 110, y: 280), CGPoint(x: 201, y: 420), CGPoint(x: 295, y: 540)] {
            let proj = book3D.project(pagePt: pt, liftZPt: 2.0)
            let inv = book3D.unproject(screenPt: proj.screenPt, liftZPt: 2.0)
            XCTAssertEqual(Double(inv.x), Double(pt.x), accuracy: 0.15)
            XCTAssertEqual(Double(inv.y), Double(pt.y), accuracy: 0.15)
        }

        // Exhaustive fixed-hinge 6-vertex 3D Book containment check across ALL reachable (yaw, pitch) poses!
        let stage = CGRect(x: 14, y: 150, width: 374, height: 572) // iPhone 18 Pro 402x874 stage above y=724 Era Timeline!
        let bookRect = stage.insetBy(dx: 4, dy: 4)
        let target = stage.insetBy(dx: 5, dy: 5)
        let hinge = SIMD2<Float>(Float(bookRect.midX), Float(bookRect.midY))
        let boardPad: CGFloat = 5.0
        let slabH: CGFloat = 6.0
        let xL = bookRect.minX - boardPad, xM = bookRect.midX, xR = bookRect.maxX + boardPad
        let yT = bookRect.minY - boardPad * 0.55, yB = max(bookRect.maxY + boardPad * 1.35, bookRect.maxY + slabH)
        let vertices = [
            CGPoint(x: xL, y: yT), CGPoint(x: xM, y: yT), CGPoint(x: xR, y: yT),
            CGPoint(x: xL, y: yB), CGPoint(x: xM, y: yB), CGPoint(x: xR, y: yB)
        ]
        for yaw: Float in stride(from: -0.56, through: 0.56, by: 0.14) {
            for pitch: Float in stride(from: 0.14, through: 0.56, by: 0.10) {
                var scale: Float = 0.90
                let availL = CGFloat(hinge.x) - target.minX
                let availR = target.maxX - CGFloat(hinge.x)
                let availT = CGFloat(hinge.y) - target.minY
                let availB = target.maxY - CGFloat(hinge.y)
                for _ in 0..<3 {
                    let cand = StagePerspective3D(amount: 1.0, centerPt: hinge, pitchRad: pitch, yawRad: yaw, foldRad: 0.13, scaleFactor: scale, perspDistPt: 643, glyphExtrudeDepthPt: 0, effectStrength: 0, reflectionPlaneYPt: 0, layerMask: 1 << RenderLayer.baseChrome.rawValue)
                    var ratio: CGFloat = 1.0
                    for v in vertices {
                        let p = cand.project(pagePt: v).screenPt
                        let dx = p.x - CGFloat(hinge.x), dy = p.y - CGFloat(hinge.y)
                        if dx < -0.5 { ratio = min(ratio, availL / (-dx)) }
                        if dx > 0.5 { ratio = min(ratio, availR / dx) }
                        if dy < -0.5 { ratio = min(ratio, availT / (-dy)) }
                        if dy > 0.5 { ratio = min(ratio, availB / dy) }
                    }
                    if ratio >= 0.999 { break }
                    scale = max(0.32, scale * Float(ratio * 0.992))
                }
                let fitted = StagePerspective3D(amount: 1.0, centerPt: hinge, pitchRad: pitch, yawRad: yaw, foldRad: 0.13, scaleFactor: scale, perspDistPt: 643, glyphExtrudeDepthPt: 0, effectStrength: 0, reflectionPlaneYPt: 0, layerMask: 1 << RenderLayer.baseChrome.rawValue)
                for v in vertices {
                    let p = fitted.project(pagePt: v).screenPt
                    XCTAssertGreaterThanOrEqual(p.x, target.minX - 0.5, "Book vertex clipped left at yaw=\(yaw) pitch=\(pitch)")
                    XCTAssertLessThanOrEqual(p.x, target.maxX + 0.5, "Book vertex clipped right at yaw=\(yaw) pitch=\(pitch)")
                    XCTAssertGreaterThanOrEqual(p.y, target.minY - 0.5, "Book vertex clipped top at yaw=\(yaw) pitch=\(pitch)")
                    XCTAssertLessThanOrEqual(p.y, target.maxY + 0.5, "Book vertex clipped bottom into Era Timeline at yaw=\(yaw) pitch=\(pitch)")
                }
            }
        }

        // Exhaustive 8-corner extruded 3D AR containment check across ALL reachable (yaw, pitch) poses!
        let arCenter = SIMD2<Float>(Float(stage.midX), Float(stage.midY))
        let arTarget = stage.insetBy(dx: 6, dy: 6)
        let arBox = CGRect(x: stage.midX - 158, y: stage.minY + 30, width: 316, height: 390)
        let arCorners = [
            CGPoint(x: arBox.minX, y: arBox.minY), CGPoint(x: arBox.maxX, y: arBox.minY),
            CGPoint(x: arBox.minX, y: arBox.maxY), CGPoint(x: arBox.maxX, y: arBox.maxY)
        ]
        for yaw: Float in stride(from: -0.58, through: 0.20, by: 0.13) {
            for pitch: Float in stride(from: -0.17, through: 0.19, by: 0.09) {
                var scale: Float = 1.03
                let availL = CGFloat(arCenter.x) - arTarget.minX
                let availR = arTarget.maxX - CGFloat(arCenter.x)
                let availT = CGFloat(arCenter.y) - arTarget.minY
                let availB = arTarget.maxY - CGFloat(arCenter.y)
                for _ in 0..<3 {
                    let cand = StagePerspective3D(amount: 1.0, centerPt: arCenter, pitchRad: pitch, yawRad: yaw, foldRad: 0, scaleFactor: scale, perspDistPt: 643, glyphExtrudeDepthPt: 9.5, effectStrength: 1.0, reflectionPlaneYPt: 596, layerMask: 1 << RenderLayer.cardOverlays.rawValue)
                    var ratio: CGFloat = 1.0
                    for liftZ in [Float(0.0), Float(9.5)] {
                        for c in arCorners {
                            let p = cand.project(pagePt: c, liftZPt: liftZ).screenPt
                            let dx = p.x - CGFloat(arCenter.x), dy = p.y - CGFloat(arCenter.y)
                            if dx < -0.5 { ratio = min(ratio, availL / (-dx)) }
                            if dx > 0.5 { ratio = min(ratio, availR / dx) }
                            if dy < -0.5 { ratio = min(ratio, availT / (-dy)) }
                            if dy > 0.5 { ratio = min(ratio, availB / dy) }
                        }
                    }
                    if ratio >= 0.999 { break }
                    scale = max(0.45, scale * Float(ratio * 0.99))
                }
                let fittedAR = StagePerspective3D(amount: 1.0, centerPt: arCenter, pitchRad: pitch, yawRad: yaw, foldRad: 0, scaleFactor: scale, perspDistPt: 643, glyphExtrudeDepthPt: 9.5, effectStrength: 1.0, reflectionPlaneYPt: 596, layerMask: 1 << RenderLayer.cardOverlays.rawValue)
                for liftZ in [Float(0.0), Float(9.5)] {
                    for c in arCorners {
                        let p = fittedAR.project(pagePt: c, liftZPt: liftZ).screenPt
                        XCTAssertGreaterThanOrEqual(p.y, arTarget.minY - 0.5, "Extruded AR title clipped top at yaw=\(yaw) pitch=\(pitch) liftZ=\(liftZ)")
                        XCTAssertGreaterThanOrEqual(p.x, arTarget.minX - 0.5, "Extruded AR title clipped left at yaw=\(yaw) pitch=\(pitch)")
                        XCTAssertLessThanOrEqual(p.x, arTarget.maxX + 0.5, "Extruded AR title clipped right at yaw=\(yaw) pitch=\(pitch)")
                    }
                }
            }
        }

        // Book <-> AR crossfade union containment check (P1-01): ALL 14 union vertices (6 book + 8 extruded AR) stay inside stage!
        for (t3D, tAR) in [(Float(0.513), Float(0.437)), (Float(0.346), Float(0.600)), (Float(0.219), Float(0.730))] {
            let tAREase = tAR * tAR * (3.0 - 2.0 * tAR)
            let eff = max(t3D, tAR)
            let pitch = 0.34 * t3D + 0.03 * tAREase + 0.20 * eff
            let yaw = -0.22 * tAREase + 0.34 * eff
            let fold = 0.13 * t3D
            let extrude = 9.5 * tAREase
            var unionPts: [(CGPoint, Float)] = vertices.map { ($0, 0.0) }
            for liftZ in [Float(0.0), extrude] {
                for c in arCorners { unionPts.append((c, liftZ)) }
            }
            var scale: Float = 1.03
            let availL = CGFloat(hinge.x) - target.minX
            let availR = target.maxX - CGFloat(hinge.x)
            let availT = CGFloat(hinge.y) - target.minY
            let availB = target.maxY - CGFloat(hinge.y)
            for _ in 0..<3 {
                let cand = StagePerspective3D(amount: eff, centerPt: hinge, pitchRad: pitch, yawRad: yaw, foldRad: fold, scaleFactor: scale, perspDistPt: 643, glyphExtrudeDepthPt: extrude, effectStrength: tAREase, reflectionPlaneYPt: 596, layerMask: 1 << RenderLayer.cardOverlays.rawValue)
                var ratio: CGFloat = 1.0
                for (pt, lz) in unionPts {
                    let p = cand.project(pagePt: pt, liftZPt: lz).screenPt
                    let dx = p.x - CGFloat(hinge.x), dy = p.y - CGFloat(hinge.y)
                    if dx < -0.5 { ratio = min(ratio, availL / (-dx)) }
                    if dx > 0.5 { ratio = min(ratio, availR / dx) }
                    if dy < -0.5 { ratio = min(ratio, availT / (-dy)) }
                    if dy > 0.5 { ratio = min(ratio, availB / dy) }
                }
                if ratio >= 0.999 { break }
                scale = max(0.32, scale * Float(ratio * 0.992))
            }
            let fittedCross = StagePerspective3D(amount: eff, centerPt: hinge, pitchRad: pitch, yawRad: yaw, foldRad: fold, scaleFactor: scale, perspDistPt: 643, glyphExtrudeDepthPt: extrude, effectStrength: tAREase, reflectionPlaneYPt: 596, layerMask: 1 << RenderLayer.cardOverlays.rawValue)
            for (pt, lz) in unionPts {
                let p = fittedCross.project(pagePt: pt, liftZPt: lz).screenPt
                XCTAssertGreaterThanOrEqual(p.x, target.minX - 0.5, "Crossfade clipped left at t3D=\(t3D) tAR=\(tAR)")
                XCTAssertLessThanOrEqual(p.x, target.maxX + 0.5, "Crossfade clipped right at t3D=\(t3D) tAR=\(tAR)")
                XCTAssertGreaterThanOrEqual(p.y, target.minY - 0.5, "Crossfade clipped top at t3D=\(t3D) tAR=\(tAR)")
                XCTAssertLessThanOrEqual(p.y, target.maxY + 0.5, "Crossfade clipped bottom into Era Timeline at t3D=\(t3D) tAR=\(tAR)")
            }
        }
    }

    // 56. Regression invariants for Time Machine 2026 outer backdrop, 1984 buttons/tracks, 1997 circular orb shadow, and 2009 Snow Leopard active buttons
    @MainActor
    func testShowcaseEraVisualRegressionInvariants() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: ShowcaseShaderSource.libraryOverride)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 1280, height: 820)

        // 1. Time Machine (no Sync Style, Dark Mode) must encode pad0 == 0.0 (2026 modern backdrop), NOT 5.0 (1984 checkerboard)
        let ctrl = ShowcaseController(swiftUIModel: SwiftUIComparisonModel())
        ctrl.activeTab = .timeMachine
        ctrl.lab12TimeMachine.eraProgress = AppleUIEra.maxProgress
        ctrl.lab12TimeMachine.temporalVortexEnabled = false
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.25)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let tmScene = ctx.finishScene()
        XCTAssertEqual(tmScene.backdrop.pad0, 0.0, accuracy: 1e-5, "Time Machine without Sync Style must keep outer backdrop.pad0 == 0.0 (2026 modern)")

        // 2. 1984 thin slider track stays black in morphFill (never turns white on white)
        let trackRect = CGRect(x: 120, y: 80, width: 540, height: 5)
        let morphedTrack = AppleUIEra.morphFill(SIMD4<Float>(0, 0, 0, 1), eraProgress: 0.0, isLightMode: false, timeline: .macOS, rectPt: trackRect)
        XCTAssertLessThan(morphedTrack.x + morphedTrack.y + morphedTrack.z, 0.1, "1984 thin dark slider track must remain dark ink")

        // 3. 1984 eraButton hover/primary emits dark background + crisp white glyphs (never white-on-white)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.25, eraProgress: 0.0, eraTimeline: .macOS)
        ctx.eraButton(id: "t84", rect: CGRect(x: 20, y: 20, width: 84, height: 30), label: "Tour", style: .primary, isHovered: true, layer: .glassChrome)
        let s84 = ctx.finishScene()
        let btnInst84 = try XCTUnwrap(s84.layerUI[RenderLayer.glassChrome.rawValue].first)
        XCTAssertLessThan(btnInst84.fillColor.x, 0.25, "1984 hovered primary button must stay dark")
        let glyph84 = try XCTUnwrap(s84.layerGlyphs[RenderLayer.glassChrome.rawValue].flatMap { $0 }.first)
        XCTAssertGreaterThan(glyph84.color.x, 0.9, "1984 hovered primary button label must be crisp white")

        // 4. 2009 Snow Leopard active accent button renders authentic dark-slate (chroma < 0.05), never glowing cyan-blue Aqua
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.25, eraProgress: 3.0, eraTimeline: .macOS)
        ctx.eraButton(id: "sl_acc", rect: CGRect(x: 20, y: 20, width: 96, height: 28), label: "Swipe", style: .accent, isSelected: true, layer: .glassChrome)
        let s09 = ctx.finishScene()
        let slBody = s09.layerUI[RenderLayer.glassChrome.rawValue].first { abs($0.rect.x - 40) < 1 && abs($0.rect.y - 40) < 1 }
        let body = try XCTUnwrap(slBody)
        let chroma09 = max(body.fillColor.x, max(body.fillColor.y, body.fillColor.z)) - min(body.fillColor.x, min(body.fillColor.y, body.fillColor.z))
        XCTAssertLessThan(chroma09, 0.05, "2009 Snow Leopard active toolbar button must be neutral dark-slate, not blue Aqua")

        // 5. 1997 Reflow spinning ball cast shadow keeps circular radius (never morphed to 2pt Platinum square)
        ctrl.activeTab = .beyondCoreAnimation
        ctrl.lab7Motion.mode = .reflow
        ctrl.eraProgress = 1.0
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.25, eraProgress: 1.0, eraTimeline: .macOS)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let s97 = ctx.finishScene()
        let orbShadows = s97.layerUI[RenderLayer.cards.rawValue].filter { abs($0.params0.z - 3.0) < 0.1 }
        XCTAssertFalse(orbShadows.isEmpty, "1997 Reflow must emit circular orb soft shadow")
        for sh in orbShadows {
            XCTAssertGreaterThan(sh.params0.x, 30.0, "1997 Reflow spinning ball shadow must keep circular corner radius, not 2pt Platinum square")
        }

        // 6. Real ZeroKitWindow routes leftMouseDown over hidden native stoplights directly to ZeroKitCanvasView (not swallowed by NSTitlebarView!)
        let win = ZeroKitWindow(contentRect: NSRect(x: 100, y: 100, width: 900, height: 640), title: "Stoplight Test")
        let cv = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 900, height: 640))
        final class StoplightSpyController: ZeroKitPageController {
            var lastActionID: String?
            var targetRect: CGRect = .zero
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ctx.registerHit(HitRegion(id: "outer_win_zoom", rectPt: targetRect.insetBy(dx: -3, dy: -3), zOrder: 120, role: .button, label: "Zoom Window"))
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                lastActionID = id
            }
        }
        let spy = StoplightSpyController()
        cv.controller = spy
        win.contentView = cv
        win.layoutIfNeeded()
        win.applyEraChrome(eraProgress: 3.0, timeline: .macOS)
        let stoplights = win.nativeStoplightFrames(in: cv)
        XCTAssertEqual(stoplights.count, 3, "ZeroKitWindow must report all 3 native stoplight frames")
        spy.targetRect = stoplights[2]
        _ = try cv.captureHeadlessSnapshot(scaleOverride: 2.0)
        let winLoc = cv.convert(CGPoint(x: stoplights[2].midX, y: stoplights[2].midY), to: nil)
        let outsideLoc = cv.convert(CGPoint(x: 450, y: 300), to: nil)
        func makeMouseEvt(_ type: NSEvent.EventType, loc: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type,
                location: loc,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: win.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 1.0
            ))
        }
        // 6a. Authentic macOS button tracking: mouseDown arms pressed state without firing yet;
        // dragging out unhighlights, releasing outside cancels, dragging back in re-highlights, releasing inside fires!
        win.sendEvent(try makeMouseEvt(.leftMouseDown, loc: winLoc))
        XCTAssertNil(spy.lastActionID, "Button must NOT fire on mouseDown")
        XCTAssertEqual(cv.pressedElementID, "outer_win_zoom", "Button must highlight while pressed inside")
        win.sendEvent(try makeMouseEvt(.leftMouseDragged, loc: outsideLoc))
        XCTAssertNil(cv.pressedElementID, "Button must unhighlight when pointer leaves bounds while pressed")
        win.sendEvent(try makeMouseEvt(.leftMouseUp, loc: outsideLoc))
        XCTAssertNil(spy.lastActionID, "Releasing outside button bounds must cancel click")

        win.sendEvent(try makeMouseEvt(.leftMouseDown, loc: winLoc))
        XCTAssertEqual(cv.pressedElementID, "outer_win_zoom")
        win.sendEvent(try makeMouseEvt(.leftMouseDragged, loc: outsideLoc))
        XCTAssertNil(cv.pressedElementID)
        win.sendEvent(try makeMouseEvt(.leftMouseDragged, loc: winLoc))
        XCTAssertEqual(cv.pressedElementID, "outer_win_zoom", "Re-entering button bounds while pressed must re-highlight")
        win.sendEvent(try makeMouseEvt(.leftMouseUp, loc: winLoc))
        XCTAssertNil(cv.pressedElementID)
        XCTAssertEqual(spy.lastActionID, "outer_win_zoom", "Releasing inside hidden native stoplight region must dispatch outer_win_zoom")
        win.close()

        // 7. Lab11_MacOSControls authentic NSButtonCell drag-out / re-enter tracking state
        ctrl.activeTab = .macOSControls
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0.25)
        ctrl.buildScene(ctx: ctx, viewportPt: vp, scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: nil)
        let ctrlScene = ctx.finishScene()
        let priHit = try XCTUnwrap(ctrlScene.hitRegions.first(where: { $0.id == "ctrl_btn_primary" }))
        let priPt = CGPoint(x: priHit.rectPt.midX, y: priHit.rectPt.midY)
        let awayPt = CGPoint(x: 10, y: 10)
        let clicksBefore = ctrl.lab11Controls.buttonClicks
        XCTAssertTrue(ctrl.lab11Controls.handlePointerDown(pointPt: priPt, scene: ctrlScene))
        XCTAssertEqual(ctrl.lab11Controls.pressedControlID, "ctrl_btn_primary")
        XCTAssertEqual(ctrl.lab11Controls.buttonClicks, clicksBefore, "Primary button must NOT fire on mouseDown")
        ctrl.lab11Controls.handlePointerDrag(pointPt: awayPt, scene: ctrlScene)
        XCTAssertNil(ctrl.lab11Controls.pressedControlID, "Primary button must unhighlight when mouse leaves while pressed")
        ctrl.lab11Controls.handlePointerDrag(pointPt: priPt, scene: ctrlScene)
        XCTAssertEqual(ctrl.lab11Controls.pressedControlID, "ctrl_btn_primary", "Primary button must re-highlight when mouse re-enters while pressed")
        ctrl.lab11Controls.handlePointerDrag(pointPt: awayPt, scene: ctrlScene)
        ctrl.lab11Controls.handlePointerUp(pointPt: awayPt, scene: ctrlScene)
        XCTAssertEqual(ctrl.lab11Controls.buttonClicks, clicksBefore, "Releasing outside Primary button must cancel click")
    }

    // 57. GPU struct ABI parity + Aurora background shader offscreen render
    @MainActor
    func testAuroraUniforms80ByteABIAndOffscreenRender() throws {
        XCTAssertEqual(MemoryLayout<BlurUniformsGPU>.stride, 64, "BlurUniformsGPU must be 64 bytes matching MSL")
        XCTAssertEqual(MemoryLayout<CutoutUniformsGPU>.stride, 48, "CutoutUniformsGPU must be 48 bytes matching MSL")
        XCTAssertEqual(MemoryLayout<GlyphInstanceGPU>.stride, 96, "GlyphInstanceGPU must be 96 bytes matching MSL (-32B after stripping cardTransform0/1)")

        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 320, height: 200), scale: 2.0, isLightMode: false, time: 0.5)
        ctx.skipDefaultBackdrop = true
        ctx.addAuroraBackdrop(AuroraBackgroundState(
            enabled: true,
            tintColor: SIMD4<Float>(0.22, 0.52, 0.94, 0.45),
            secondaryTintColor: SIMD4<Float>(0.68, 0.28, 0.86, 0.35),
            baseColorOverride: SIMD4<Float>(0.05, 0.06, 0.09, 1.0),
            intensity: 1.0
        ))
        // Foreground panel drawn AFTER Aurora on the same `.baseChrome` layer must composite strictly ABOVE Aurora.
        ctx.addRect(
            CGRect(x: 110, y: 60, width: 100, height: 80),
            radiusPt: 0,
            fill: SIMD4<Float>(0.96, 0.78, 0.14, 1.0),
            layer: .baseChrome
        )
        let scene = ctx.finishScene()
        let (img, _) = try comp.encodeOffscreen(scene: scene)
        let rgba = extractRGBA(img)
        // Verify Aurora actually painted colorful non-black gradients across the framebuffer
        let topLeftIdx = (Int(Double(img.height) * 0.15) * img.width + Int(Double(img.width) * 0.12)) * 4
        let topRightIdx = (Int(Double(img.height) * 0.15) * img.width + Int(Double(img.width) * 0.86)) * 4
        let topBlue = Int(rgba[topLeftIdx + 2])
        let topRightRed = Int(rgba[topRightIdx])
        XCTAssertGreaterThan(topBlue, 20, "Aurora primary blue wash must illuminate top-left")
        XCTAssertGreaterThan(topRightRed, 15, "Aurora secondary purple/magenta wash must illuminate top-right")
        // Verify foreground panel at center (160, 100)pt = (320, 200)px was NOT occluded by Aurora
        let centerIdx = (Int(Double(img.height) * 0.50) * img.width + Int(Double(img.width) * 0.50)) * 4
        XCTAssertGreaterThan(Int(rgba[centerIdx]), 210, "Foreground panel red channel must appear above Aurora")
        XCTAssertGreaterThan(Int(rgba[centerIdx + 1]), 170, "Foreground panel green channel must appear above Aurora")
        XCTAssertLessThan(Int(rgba[centerIdx + 2]), 70, "Foreground panel blue channel must not be overwritten by Aurora")
    }

    @MainActor
    func testAstraAuditEngineLifecycleAndCustomQuadContracts() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)

        // 1. Oversized (> 4096 B) custom quad fragmentUniforms + shaderExtensionUniforms bind cleanly via MTLBuffer fallback.
        let largeQuadShader = """
        #include <metal_stdlib>
        using namespace metal;
        struct TexturedQuadInstance {
            float4 rect; float4 clipRect; float4 uvRect; float4 borderColor; float4 tintColor;
            float4 params0; float4 params1; float4 params2; float4 params3; float4 params4; float4 xform; uint4 texMeta;
        };
        struct UIFrameUniforms { float2 resolution; float2 uvScale; float4 flags; };
        struct LargeOut { float4 position [[position]]; float2 uv; };
        vertex LargeOut largeQuadVert(
            uint vid [[vertex_id]], uint iid [[instance_id]],
            constant TexturedQuadInstance* quads [[buffer(0)]],
            constant UIFrameUniforms& frame [[buffer(1)]]
        ) {
            const float2 corners[6] = { {0,0}, {1,0}, {0,1}, {1,0}, {1,1}, {0,1} };
            float2 c = corners[vid];
            TexturedQuadInstance q = quads[iid];
            float2 pos = q.rect.xy + c * q.rect.zw;
            float2 ndc = (pos / frame.resolution) * 2.0 - 1.0;
            ndc.y = -ndc.y;
            LargeOut out;
            out.position = float4(ndc, 0.0, 1.0);
            out.uv = c;
            return out;
        }
        fragment float4 largeQuadFrag(
            LargeOut in [[stage_in]],
            constant float4* lut [[buffer(0)]],
            texture2d<float> glassMip [[texture(10)]],
            texture2d<float> sharpScene [[texture(11)]]
        ) {
            // Index 400 = byte offset 6400 (> 4096-byte Metal inline limit!)
            float4 fromLUT = lut[400];
            constexpr sampler s(mag_filter::linear, min_filter::linear);
            float4 bg = sharpScene.sample(s, in.uv * 0.5);
            return float4(max(fromLUT.rgb, bg.rgb * 0.0), 1.0);
        }
        fragment float4 sampleSharpFrag(
            LargeOut in [[stage_in]],
            texture2d<float> glassMip [[texture(10)]],
            texture2d<float> sharpScene [[texture(11)]]
        ) {
            constexpr sampler s(mag_filter::linear, min_filter::linear);
            return float4(sharpScene.sample(s, float2(0.1, 0.1)).rgb, 1.0);
        }
        fragment float4 sampleGlassFrag(
            LargeOut in [[stage_in]],
            texture2d<float> glassMip [[texture(10)]],
            texture2d<float> sharpScene [[texture(11)]]
        ) {
            constexpr sampler s(mag_filter::linear, min_filter::linear);
            return float4(glassMip.sample(s, float2(0.1, 0.1), level(0.0)).rgb, 1.0);
        }
        """
        let largePipe = CustomQuadPipeline(label: "LargeUniformQuad", mslSource: largeQuadShader, vertexFunction: "largeQuadVert", fragmentFunction: "largeQuadFrag", includeZeroKitCoreHelpers: false)
        let sharpPipe = CustomQuadPipeline(label: "SharpOnlyQuad", mslSource: largeQuadShader, vertexFunction: "largeQuadVert", fragmentFunction: "sampleSharpFrag", includeZeroKitCoreHelpers: false)
        let glassPipe = CustomQuadPipeline(label: "GlassAutoLayerQuad", mslSource: largeQuadShader, vertexFunction: "largeQuadVert", fragmentFunction: "sampleGlassFrag", includeZeroKitCoreHelpers: false)

        var lut = [SIMD4<Float>](repeating: SIMD4<Float>(0, 0, 0, 1), count: 512) // 8192 bytes!
        lut[400] = SIMD4<Float>(0.2, 0.9, 0.3, 1.0)
        let lutBytes = lut.withUnsafeBytes { Array($0) }
        XCTAssertEqual(lutBytes.count, 8192)

        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        ctx.shaderExtensionUniforms = [UInt8](repeating: 0, count: 6144)
        ctx.addCustomQuad(pipeline: largePipe, rectPt: CGRect(x: 0, y: 0, width: 64, height: 64), fragmentUniforms: lutBytes, layer: .cards)
        let (largeImg, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let largeRGBA = extractRGBA(largeImg)
        let mid = (32 * largeImg.width + 32) * 4
        XCTAssertGreaterThan(Int(largeRGBA[mid + 1]), 200, "Oversized 8192B uniform buffer must reach fragment shader cleanly")

        // 2a. Custom quad with `requestsGlassBackdrop: true` and omitted `layer` auto-routes to `.glassChrome` and samples real blurred scene.
        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0.9, 0.1, 0.1, 1.0)
        ctx.addCustomQuad(pipeline: glassPipe, rectPt: CGRect(x: 0, y: 0, width: 64, height: 64), requestsGlassBackdrop: true)
        let glassScene = ctx.finishScene()
        XCTAssertEqual(glassScene.layerQuads[RenderLayer.glassChrome.rawValue].count, 1, "requestsGlassBackdrop must default to post-blur layer")
        let (glassImg, _) = try comp.encodeOffscreen(scene: glassScene)
        let glassRGBA = extractRGBA(glassImg)
        XCTAssertGreaterThan(Int(glassRGBA[(32 * glassImg.width + 32) * 4]), 180, "Auto-routed glass quad must sample red scene via glassMipTex")

        // 2b. Sharp-only custom quad (`requestsSharpSceneTexture: true, requestsGlassBackdrop: false`) forces offscreen `sTex` and samples real sharp backdrop (including external backdrop without blur pyramid).
        let extDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
        extDesc.usage = [.shaderRead]
        let extTex = try XCTUnwrap(dev.makeTexture(descriptor: extDesc))
        var extBytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
        for i in stride(from: 0, to: extBytes.count, by: 4) { extBytes[i] = 240; extBytes[i+1] = 220; extBytes[i+2] = 10; extBytes[i+3] = 255 } // cyan BGRA
        extTex.replace(region: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0, withBytes: extBytes, bytesPerRow: 64 * 4)

        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 1)
        ctx.externalGlassBackdropTexture = extTex
        ctx.externalGlassBackdropSizePx = SIMD2<Float>(64, 64)
        ctx.addCustomQuad(pipeline: sharpPipe, rectPt: CGRect(x: 0, y: 0, width: 64, height: 64), requestsSharpSceneTexture: true)
        let sharpScene = ctx.finishScene()
        XCTAssertTrue(sharpScene.needsSharpSceneTexture)
        XCTAssertTrue(sharpScene.needsOffscreenSceneTexture)
        XCTAssertFalse(sharpScene.needsBlurPyramid)
        let (sharpImg, _) = try comp.encodeOffscreen(scene: sharpScene)
        let sharpRGBA = extractRGBA(sharpImg)
        XCTAssertGreaterThan(Int(sharpRGBA[(32 * sharpImg.width + 32) * 4 + 2]), 200, "Sharp-only quad must sample cyan external backdrop without requiring blur pyramid")

        // 3. Collapsed `withTransform(scale: 0)` rolls back sharp-texture demand from pruned liquid fields.
        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.withTransform(pivotPt: CGPoint(x: 60, y: 40), scale: 0.0) {
            ctx.addLiquidField(
                boundsPt: CGRect(x: 0, y: 0, width: 120, height: 80),
                shapes: [(centerPt: SIMD2<Float>(60, 40), halfSizePt: SIMD2<Float>(24, 16), radiusPt: 12, angleRad: 0)],
                frost: 0.05,
                layer: .glassChrome
            )
        }
        XCTAssertFalse(ctx.finishScene().needsSharpSceneTexture, "Collapsed transform must prune liquid field sharp-texture demand")

        // 4. `finishScene()` finalization hooks are strictly idempotent within a frame generation.
        ctx.beginFrame(viewportPt: CGSize(width: 100, height: 100), scale: 1.0, isLightMode: false, time: 0)
        var preRuns = 0
        var postRuns = 0
        ctx.registerPreFinishHook { c in
            preRuns += 1
            c.addRect(CGRect(x: 10, y: 10, width: 20, height: 20), radiusPt: 0, fill: SIMD4<Float>(1, 0, 0, 1), layer: .baseChrome)
        }
        ctx.registerPostEmitHook { c in
            postRuns += 1
            c.mutatePendingGeometry { ui, _, _, _, _, _, _, _ in
                if !ui[0].isEmpty { ui[0][0].fillColor.y += 0.25 }
            }
        }
        let s1 = ctx.finishScene()
        let s2 = ctx.finishScene()
        XCTAssertEqual(preRuns, 1, "preFinishHook must execute once per frameGeneration")
        XCTAssertEqual(postRuns, 1, "postEmitHook must execute once per frameGeneration")
        XCTAssertEqual(s1.layerUI[0].count, 1)
        XCTAssertEqual(s2.layerUI[0].count, 1)
        XCTAssertEqual(s2.layerUI[0][0].fillColor.y, Float(0.25), accuracy: 0.001, "postEmitHook must not apply twice on repeated finishScene()")

        // 5. Explicit `releaseFrameResources()` + `releaseGeometryStorage()` release transient frame references cleanly.
        final class Token {}
        struct FrameKey {}
        struct AttachKey {}
        struct PersistKey {}
        weak var weakFrame: Token?
        weak var weakAttach: Token?
        weak var weakHookCapture: Token?
        weak var weakPersist: Token?
        var releasedScene: RenderScene
        do {
            let fTok = Token()
            let aTok = Token()
            let hTok = Token()
            let pTok = Token()
            weakFrame = fTok
            weakAttach = aTok
            weakHookCapture = hTok
            weakPersist = pTok
            ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
            ctx.extensionStorage[ObjectIdentifier(PersistKey.self)] = pTok
            ctx.frameStorage[ObjectIdentifier(FrameKey.self)] = fTok
            ctx.sceneAttachments[ObjectIdentifier(AttachKey.self)] = aTok
            ctx.registerPreFinishHook { _ in _ = hTok }
            releasedScene = ctx.finishScene()
            ctx.releaseFrameResources()
        }
        XCTAssertNil(weakFrame, "frameStorage must be released by releaseFrameResources()")
        XCTAssertNil(weakHookCapture, "per-frame hook closures must be released by releaseFrameResources()")
        XCTAssertNotNil(weakAttach, "sceneAttachments stays alive on RenderScene until releaseGeometryStorage()")
        releasedScene.releaseGeometryStorage()
        XCTAssertNil(weakAttach, "sceneAttachments must be released by releaseGeometryStorage()")
        XCTAssertNotNil(weakPersist, "persistent extensionStorage must survive releaseFrameResources()")
        ctx.extensionStorage.removeValue(forKey: ObjectIdentifier(PersistKey.self))
    }

    // 58. TexturePool O(1) LRU eviction + ambient primary/secondary swatches
    func testTexturePoolAmbientSwatchesO1LRUAndEviction() throws {
        let dev = try requireMetalDevice()
        let queue = try XCTUnwrap(dev.makeCommandQueue())
        let pool = TexturePool(device: dev, commandQueue: queue, maxBudgetMB: 16)
        pool.maxBudgetBytes = 1_000_000

        func makeSolidCGImage(r: UInt8, g: UInt8, b: UInt8, size: Int = 256) -> CGImage {
            let cs = CGColorSpaceCreateDeviceRGB()
            let ctx = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.setFillColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            return ctx.makeImage()!
        }

        XCTAssertNotNil(pool.uploadCGImage(makeSolidCGImage(r: 230, g: 60, b: 40), forKey: "img_red"))
        let e1 = pool.entry(for: "img_red")
        XCTAssertNotNil(e1)
        XCTAssertGreaterThan(e1?.ambientPrimary.x ?? 0, 0.65, "Ambient primary swatch must reflect dominant red hue")
        XCTAssertNotNil(pool.uploadCGImage(makeSolidCGImage(r: 40, g: 90, b: 230), forKey: "img_blue"))
        // Touch img_red so img_blue becomes LRU, then insert 4 more 256x256 images (~350KB each w/ mips) to trigger LRU eviction
        _ = pool.texture(forKey: "img_red")
        for i in 0..<4 {
            _ = pool.uploadCGImage(makeSolidCGImage(r: 30, g: 200, b: 80), forKey: "img_green_\(i)")
        }
        XCTAssertLessThanOrEqual(pool.allocatedBytes, 1_100_000, "O(1) LRU eviction must keep pool within 1 MB budget")
        XCTAssertNil(pool.entry(for: "img_blue"), "Least-recently-used key img_blue should be evicted first")
    }

    // 59. Pure-Metal Liquid Glass context menu + modal AX trapping + VoiceOver slider/carousel increment/decrement
    @MainActor
    func testPureMetalContextMenuModalAXTrapAndVoiceOverSliderIncrement() throws {
        final class SliderAndMenuController: ZeroKitPageController {
            var sliderValue: Int = 50
            var carouselIndex: Int = 0
            var bgClicks: Int = 0
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
                ctx.registerHit(HitRegion(
                    id: "bg_btn",
                    actionID: "bg_btn",
                    rectPt: CGRect(x: 20, y: 20, width: 120, height: 32),
                    zOrder: 10,
                    role: .button,
                    label: "Background Button"
                ))
                ctx.registerHit(HitRegion(
                    id: "vol_slider",
                    actionID: "vol_slider",
                    rectPt: CGRect(x: 20, y: 70, width: 180, height: 24),
                    zOrder: 10,
                    role: .slider,
                    label: "Volume",
                    value: "\(sliderValue)%"
                ))
                ctx.registerHit(HitRegion(
                    id: "hero_carousel",
                    actionID: "hero_carousel",
                    rectPt: CGRect(x: 20, y: 110, width: 220, height: 40),
                    zOrder: 10,
                    role: .carousel,
                    label: "Featured",
                    adjustableGroupID: "featured"
                ))
            }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                if id == "bg_btn" { bgClicks += 1 }
            }
            func handleSliderStep(actionID: String, delta: Int) {
                if actionID == "vol_slider" { sliderValue += delta * 5 }
            }
            func handleAdjustableStep(groupID: String, delta: Int) {
                if groupID == "featured" { carouselIndex += delta }
            }
        }

        let dev = try requireMetalDevice()
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 640, height: 420), device: dev)
        let ctrl = SliderAndMenuController()
        canvas.controller = ctrl
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)

        let kids = try XCTUnwrap(canvas.accessibilityChildren() as? [ZeroKitAXElement])
        let sliderAX = try XCTUnwrap(kids.first(where: { $0.regionID == "vol_slider" }))
        let carouselAX = try XCTUnwrap(kids.first(where: { $0.regionID == "hero_carousel" }))
        let bgAX = try XCTUnwrap(kids.first(where: { $0.regionID == "bg_btn" }))

        // VoiceOver slider increment/decrement (fixes surviving slider AX bug!)
        XCTAssertTrue(sliderAX.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformIncrement)))
        XCTAssertTrue(sliderAX.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformDecrement)))
        XCTAssertTrue(sliderAX.accessibilityPerformIncrement())
        XCTAssertEqual(ctrl.sliderValue, 55)
        XCTAssertTrue(sliderAX.accessibilityPerformDecrement())
        XCTAssertEqual(ctrl.sliderValue, 50)

        // VoiceOver carousel increment/decrement
        XCTAssertTrue(carouselAX.accessibilityPerformIncrement())
        XCTAssertEqual(ctrl.carouselIndex, 1)

        // Pure-Metal Context Menu opens at zOrder 9100 -> traps AX tree, blocks stale background AX press,
        // AND VoiceOver AXPress on a menu item invokes its target/action and dismisses the menu!
        final class MenuTarget: NSObject {
            var fired = 0
            @objc func fire() { fired += 1 }
        }
        let target = MenuTarget()
        let menu = NSMenu(title: "Test")
        let item1 = NSMenuItem(title: "Action One", action: #selector(MenuTarget.fire), keyEquivalent: "")
        item1.target = target
        item1.zeroKitSymbolName = "star.fill"
        menu.addItem(item1)
        XCTAssertTrue(canvas.openPureMetalContextMenu(menu: menu, at: CGPoint(x: 100, y: 100)))
        XCTAssertEqual(canvas.activeModalMinZOrder, 9100)
        canvas.stepAnimationsForTesting(dt: 1.0 / 30.0)
        _ = try canvas.captureHeadlessSnapshot(scaleOverride: 2.0)
        // Stale background element captured BEFORE menu opened must be rejected by live modal gate!
        XCTAssertFalse(bgAX.accessibilityPerformPress(), "Stale background AX element must not fire while context menu is open")
        XCTAssertEqual(ctrl.bgClicks, 0)
        // Rebuilt AX tree must only expose the menu container (not background buttons)
        let modalChildren = canvas.accessibilityChildren() ?? []
        let menuContainer = try XCTUnwrap(modalChildren.compactMap { $0 as? ZeroKitAXContainerElement }.first(where: { $0.id == "ax-context-menu-root" }))
        XCTAssertFalse(modalChildren.contains(where: { ($0 as? ZeroKitAXElement)?.regionID == "bg_btn" }))
        let menuItems = try XCTUnwrap(menuContainer.accessibilityChildren() as? [ZeroKitAXElement])
        let actionOneAX = try XCTUnwrap(menuItems.first(where: { $0.accessibilityTitle() == "Action One" }))
        XCTAssertTrue(actionOneAX.accessibilityPerformPress(), "VoiceOver AXPress on a pure-Metal context menu item must succeed")
        XCTAssertEqual(target.fired, 1, "VoiceOver AXPress on a pure-Metal context menu item must invoke its NSMenuItem target/action")
        canvas.dismissContextMenu(animated: false)
        XCTAssertNil(canvas.activeModalMinZOrder)
        // Clearing controller must drop lastScene immediately so stale elements cannot be rebuilt under new epoch
        canvas.controller = nil
        XCTAssertNil(canvas.lastScene)
    }

    @MainActor
    func testUndoCoalescingBoundaryScrollEdgeFlagAndGpuTimingSummary() throws {
        // 1. Typing immediately after Undo must NOT coalesce onto stale timestamp and MUST clear redoStack
        var ed = TextEditorState()
        let t0: TimeInterval = 100.0
        ed.insertText("a", now: t0)
        ed.insertText("b", now: t0 + 0.05)
        XCTAssertEqual(ed.text, "ab")
        XCTAssertTrue(ed.undo(now: t0 + 0.10))
        XCTAssertEqual(ed.text, "")
        XCTAssertTrue(ed.canRedo)
        // Re-seed two distinct snapshots: "" -> "a" -> "ab", undo to "a", then immediately type "c" within 750ms
        var ed2 = TextEditorState()
        ed2.insertText("a", now: t0)
        ed2.insertText("b", now: t0 + 1.0) // non-coalesced (>0.75s) -> stack has ["", "a"]
        XCTAssertEqual(ed2.text, "ab")
        XCTAssertTrue(ed2.undo(now: t0 + 1.05))
        XCTAssertEqual(ed2.text, "a")
        XCTAssertTrue(ed2.canRedo)
        ed2.insertText("c", now: t0 + 1.10) // within 0.10s of prior insert!
        XCTAssertEqual(ed2.text, "ac")
        XCTAssertFalse(ed2.canRedo, "Typing immediately after Undo must clear Redo history")
        XCTAssertTrue(ed2.undo(now: t0 + 1.15))
        XCTAssertEqual(ed2.text, "a", "Undo after post-undo edit must restore 'a', not ''")

        // 2. RenderContext.didConfigureScrollEdgeEffect tracks explicit configuration and resets per frame
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev)
        let ctx = RenderContext(atlas: atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 800, height: 600), scale: 2.0, isLightMode: true)
        XCTAssertFalse(ctx.didConfigureScrollEdgeEffect)
        ctx.configureTopScrollEdgeEffect(scrollOffsetY: 32, barHeightPt: 52, isLightModeOverride: false)
        XCTAssertTrue(ctx.didConfigureScrollEdgeEffect)
        XCTAssertEqual(ctx.finishScene().scrollEdgePocket?.isLightModeOverride, false)
        ctx.beginFrame(viewportPt: CGSize(width: 800, height: 600), scale: 2.0, isLightMode: true)
        XCTAssertFalse(ctx.didConfigureScrollEdgeEffect, "didConfigureScrollEdgeEffect must reset on beginFrame")

        // 3. FrameTimingRing computes true avgGpuMs & p95GpuMs independent of presented intervals
        let ring = FrameTimingRing(capacity: 32)
        for i in 1...20 {
            ring.recordSubmission(cpuMs: 0.4, gpuMs: Double(i) * 0.1, drawableWaitMs: 0.1)
            ring.recordPresented(time: Double(i) * 0.0166, expectedVsyncMs: 8.333)
        }
        let summary = ring.summary()
        XCTAssertGreaterThan(summary.p95PresentedMs, 15.0)
        XCTAssertLessThan(summary.p95GpuMs, 2.5, "p95GpuMs must reflect GPU execution time, not 16.6ms presentation intervals")
        XCTAssertEqual(summary.avgGpuMs, 1.05, accuracy: 0.05)

        // 4. Pipelined out-of-order GPU completions bind to their exact reserved frame slot
        let pipeRing = FrameTimingRing(capacity: 16)
        let s1 = pipeRing.reserveSubmissionSlot()
        let s2 = pipeRing.reserveSubmissionSlot()
        pipeRing.recordGpuExecution(slot: s1, gpuMs: 20.0)
        pipeRing.recordGpuExecution(slot: s2, gpuMs: 2.0)
        let pipeSummary = pipeRing.summary()
        XCTAssertEqual(pipeSummary.avgGpuMs, 11.0, accuracy: 0.01)
        XCTAssertEqual(pipeSummary.p95GpuMs, 20.0, accuracy: 0.01)

        // 5. Caret movement resets undo coalescing, and cancelling IME preserves redoStack
        var ed3 = TextEditorState()
        ed3.insertText("a", now: t0)
        ed3.insertText("b", now: t0 + 0.05)
        ed3.perform(.moveLeft, now: t0 + 0.10)
        ed3.insertText("c", now: t0 + 0.15)
        XCTAssertEqual(ed3.text, "acb")
        XCTAssertTrue(ed3.undo(now: t0 + 0.20))
        XCTAssertEqual(ed3.text, "ab", "Undo must stop at caret-movement boundary instead of wiping 'ab'")
        XCTAssertTrue(ed3.canRedo)
        ed3.setMarkedText("x", selectedRangeRelative: 1..<1, now: t0 + 0.25)
        ed3.setMarkedText("", selectedRangeRelative: 0..<0, now: t0 + 0.30)
        XCTAssertEqual(ed3.text, "ab")
        XCTAssertTrue(ed3.canRedo, "Cancelling IME composition must preserve existing redo history")
    }

    // 61. Live macOS global Liquid Glass opacity/tint setting (`NSGlassTintAmount`: 0.0 Clear -> 0.5 Default -> 1.0 Max Tinted)
    func testGlobalGlassTintAmountMatchesAppleClearDefaultAndTintedRanges() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 240, height: 120)

        func measureGlass(isLight: Bool, tintAmt: Float) throws -> (meanLuma: Double, contrast: Double) {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight, time: 0, glassTintAmount: tintAmt)
            ctx.backdrop.style = .solid
            // High-contrast vertical stripes behind the glass capsule so refraction clarity & frost tint are directly measurable
            for i in 0..<12 {
                let c: SIMD4<Float> = (i % 2 == 0) ? SIMD4(0.95, 0.95, 0.98, 1) : SIMD4(0.06, 0.07, 0.10, 1)
                ctx.addRect(CGRect(x: CGFloat(i) * 20, y: 0, width: 20, height: 120), fill: c, layer: .cards)
            }
            ctx.addLiquidGlass(CGRect(x: 20, y: 40, width: 200, height: 38), radiusPt: 19, layer: .glassChrome)
            let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
            let px = extractRGBA(img)
            var sumL = 0.0, count = 0.0, minL = 255.0, maxL = 0.0
            let yPx = 118 // y=59pt center of glass pill
            for x in stride(from: 80, to: img.width - 80, by: 2) {
                let off = (yPx * img.width + x) * 4
                let l = 0.2126 * Double(px[off]) + 0.7152 * Double(px[off + 1]) + 0.0722 * Double(px[off + 2])
                sumL += l
                count += 1
                minL = min(minL, l)
                maxL = max(maxL, l)
            }
            return (sumL / max(1, count), maxL - minL)
        }

        // Light mode: Clear (0.0) < Default (0.5) < Max Tinted (1.0) in white frost luminance, while contrast drops monotonically
        let lClear = try measureGlass(isLight: true, tintAmt: 0.0)
        let lDefault = try measureGlass(isLight: true, tintAmt: 0.5)
        let lTinted = try measureGlass(isLight: true, tintAmt: 1.0)
        XCTAssertLessThan(lClear.meanLuma + 5.0, lDefault.meanLuma, "Light Default (0.5) must be more frosted than Clear (0.0)")
        XCTAssertLessThan(lDefault.meanLuma + 10.0, lTinted.meanLuma, "Light Max Tinted (1.0) must be more opaque/frosted than Default (0.5)")
        XCTAssertGreaterThan(lClear.contrast, lTinted.contrast + 10.0, "Light Max Tinted (1.0) must soften stripe contrast vs Clear (0.0)")

        // Dark mode: Clear (0.0) keeps sharper backdrop contrast than Max Tinted (1.0), and Max Tinted pulls toward charcoal frost
        let dClear = try measureGlass(isLight: false, tintAmt: 0.0)
        let dDefault = try measureGlass(isLight: false, tintAmt: 0.5)
        let dTinted = try measureGlass(isLight: false, tintAmt: 1.0)
        XCTAssertGreaterThan(dClear.contrast, dTinted.contrast + 8.0, "Dark Max Tinted (1.0) must soften stripe contrast vs Clear (0.0)")
        XCTAssertGreaterThan(dDefault.contrast, dTinted.contrast + 5.0, "Dark Max Tinted (1.0) must add charcoal frost vs Default (0.5)")
    }

    // 62. 1:1 Apple macOS NSScrollView rubber-band parity (_NSElasticDeltaForTimeDelta + macOS trackpad stretch)
    func testAppleNSScrollViewRubberBandParityAndZeroMomentumStutter() {
        // 1) Calibrated macOS trackpad hyperbolic stretch (c = 0.25, d = 240 on 900pt viewport):
        //    200pt raw -> ~41.4pt, 400pt raw -> ~70.6pt, and 1:1 inward reversal (Apple ScrollingEffectsController.mm).
        var scroll = ScrollAxisState()
        scroll.updateExtents(content: 10_000, viewport: 900)
        var t: CFAbsoluteTime = 100.0
        for _ in 0..<20 {
            scroll.applyScrollInput(delta: -10, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false, now: t)
            t += 1.0 / 120.0
        }
        XCTAssertEqual(-scroll.offset, 41.38, accuracy: 0.5, "200pt trackpad pull on 900pt viewport must match calibrated macOS stretch (~41.4pt)")
        for _ in 0..<20 {
            scroll.applyScrollInput(delta: -10, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false, now: t)
            t += 1.0 / 120.0
        }
        XCTAssertEqual(-scroll.offset, 70.59, accuracy: 0.5, "400pt trackpad pull on 900pt viewport must match calibrated macOS stretch (~70.6pt)")

        // Inward reversal (`opposesStretch`): tracks 1:1 back toward 0 cleanly (Apple ScrollingEffectsController.mm:498)
        let stretchedBeforeBack = scroll.offset
        scroll.applyScrollInput(delta: 10, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false, now: t)
        XCTAssertEqual(scroll.offset, stretchedBeforeBack + 10.0, accuracy: 0.05, "Reversing finger inward while stretched must track 1:1 back toward boundary")

        // 2) Zero-velocity release matches exact Apple AppKit `_NSElasticDeltaForTimeDelta`: over(t) = over0 * exp(-12.5 * t)
        scroll.snapTo(0)
        for _ in 0..<40 {
            t += 1.0 / 120.0
            scroll.applyScrollInput(delta: -10, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false, now: t)
        }
        let y0 = scroll.offset
        t += 0.10 // pause fingers so release velocity is 0
        scroll.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, now: t)
        // Step 12 frames = 0.100s at 120Hz -> must match y0 * exp(-1.25) = y0 * 0.286505 (AppKit exact!)
        for _ in 0..<12 { _ = scroll.step(dt: 1.0 / 120.0) }
        XCTAssertEqual(scroll.offset, y0 * expf(-1.25), accuracy: 0.5, "Static release snap-back must match Apple _NSElasticDeltaForTimeDelta exp(-12.5*t) at t=0.100s")

        // 3) Momentum fling hitting top edge: matches exact Apple `_NSElasticDeltaForTimeDelta(0, -2400, t)`:
        //    peaks at t = 1/12.5 = 0.080s around ~22-26pt (NOT 88pt!), with ZERO tug-of-war stutter!
        scroll.snapTo(150)
        t += 1.0
        var mDelta: Float = -20.0 // -2400 pt/s at 120Hz
        var prevOffset = scroll.offset
        var enteredOverscroll = false
        var hitPeak = false
        var peakOffset: Float = 0
        var peakStep = 0
        var overscrollStartStep = 0
        var directionFlipsDuringReturn = 0
        for stepIdx in 0..<120 {
            t += 1.0 / 120.0
            scroll.applyScrollInput(delta: mDelta, isTouchActive: false, isTouchEnded: false, isMomentum: true, isMomentumEnded: false, isDiscrete: false, now: t)
            _ = scroll.step(dt: 1.0 / 120.0)
            if scroll.offset < 0 && !enteredOverscroll {
                enteredOverscroll = true
                overscrollStartStep = stepIdx
            }
            if enteredOverscroll {
                if scroll.offset < peakOffset {
                    peakOffset = scroll.offset
                    peakStep = stepIdx
                }
                if !hitPeak && scroll.offset > prevOffset + 0.05 {
                    hitPeak = true
                } else if hitPeak && scroll.offset < prevOffset - 0.05 {
                    // Any outward regression while returning means momentum is fighting the bounce spring!
                    directionFlipsDuringReturn += 1
                }
            }
            prevOffset = scroll.offset
            mDelta *= 0.985
        }
        XCTAssertTrue(enteredOverscroll, "Momentum fling into top edge must enter rubber-band overscroll")
        XCTAssertEqual(directionFlipsDuringReturn, 0, "Trailing OS momentum events must NEVER fight the bounce-back spring (0 stutter flips)")
        let peakElapsedSec = Double(peakStep - overscrollStartStep) / 120.0
        XCTAssertEqual(peakElapsedSec, 0.080, accuracy: 0.025, "Apple _NSElasticDeltaForTimeDelta momentum bounce must peak near t = 1/12.5 = 0.080s")
        XCTAssertGreaterThan(-peakOffset, 15.0, "2400 pt/s fling must produce natural ~22pt Apple bounce depth")
        XCTAssertLessThan(-peakOffset, 35.0, "2400 pt/s fling must stay tightly bounded around Apple's 21.9pt _NSElasticDeltaForTimeDelta peak")

        // 4) Resting two fingers (.mayBegin) mid-bounce must immediately catch & freeze the offset
        scroll.snapTo(0)
        for _ in 0..<40 {
            t += 1.0 / 120.0
            scroll.applyScrollInput(delta: -10, isTouchActive: true, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false, now: t)
        }
        t += 0.10
        scroll.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, now: t)
        for _ in 0..<4 { _ = scroll.step(dt: 1.0 / 120.0) }
        let caughtOffset = scroll.offset
        XCTAssertLessThan(caughtOffset, -20.0)
        t += 0.05
        scroll.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: false, isMomentum: false, isMomentumEnded: false, isDiscrete: false, isTouchMayBegin: true, now: t)
        for _ in 0..<10 { _ = scroll.step(dt: 1.0 / 120.0) }
        XCTAssertEqual(scroll.offset, caughtOffset, accuracy: 0.01, "Resting two fingers (.mayBegin) mid-bounce must freeze offset cleanly")
        // Lifting without moving (.cancelled -> isTouchEnded) resumes smooth return to 0
        t += 0.05
        scroll.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, now: t)
        for _ in 0..<120 { _ = scroll.step(dt: 1.0 / 120.0) }
        XCTAssertEqual(scroll.offset, 0, accuracy: 0.25, "Canceling mid-bounce hold must settle smoothly back to 0")
    }

    @MainActor
    func testInfiniteCanvasWhiteboardHUDVibrancyContrastInLightAndDarkModes() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let wb = InfiniteCanvasWhiteboardBlueprint()
        let vp = CGSize(width: 1280, height: 800)
        let scale: CGFloat = 2.0

        func lumaStats(in img: CGImage, rectPt: CGRect) -> (minLuma: Double, maxLuma: Double) {
            let w = img.width
            let h = img.height
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let bctx = CGContext(
                data: &rgba,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return (1, 0) }
            bctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            let x0 = max(0, Int((rectPt.minX * scale).rounded(.down)))
            let x1 = min(w - 1, Int((rectPt.maxX * scale).rounded(.up)))
            let y0 = max(0, Int((rectPt.minY * scale).rounded(.down)))
            let y1 = min(h - 1, Int((rectPt.maxY * scale).rounded(.up)))
            var minL = 1.0
            var maxL = 0.0
            for y in y0...y1 {
                for x in x0...x1 {
                    let off = (y * w + x) * 4
                    let l = (0.2126 * Double(rgba[off]) + 0.7152 * Double(rgba[off + 1]) + 0.0722 * Double(rgba[off + 2])) / 255.0
                    minL = min(minL, l)
                    maxL = max(maxL, l)
                }
            }
            return (minL, maxL)
        }

        for isLight in [true, false] {
            ctx.beginFrame(viewportPt: vp, scale: Float(scale), isLightMode: isLight, time: 0)
            wb.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: vp), hoveredID: nil, focusedID: nil)
            let scene = ctx.finishScene()
            let (img, _) = try comp.encodeOffscreen(scene: scene)

            let zoomReset = try XCTUnwrap(scene.hitRegions.first { $0.id == "wb_zoom_reset" })
            let fitBtn = try XCTUnwrap(scene.hitRegions.first { $0.id == "wb_fit_all" })
            let handBtn = try XCTUnwrap(scene.hitRegions.first { $0.id == "wb_tool_hand" })
            let handSublabelRect = CGRect(x: handBtn.rectPt.minX + 2, y: handBtn.rectPt.minY + 21, width: handBtn.rectPt.width - 4, height: handBtn.rectPt.height - 22)

            let zoomStats = lumaStats(in: img, rectPt: zoomReset.rectPt)
            let fitStats = lumaStats(in: img, rectPt: fitBtn.rectPt)
            let subStats = lumaStats(in: img, rectPt: handSublabelRect)

            if isLight {
                XCTAssertLessThan(zoomStats.minLuma, 0.35, "Light Mode zoom % label must use .plusDarker vibrancy and stay clearly dark (got minLuma=\(zoomStats.minLuma))")
                XCTAssertLessThan(fitStats.minLuma, 0.35, "Light Mode Fit label must use .plusDarker vibrancy and stay clearly dark (got minLuma=\(fitStats.minLuma))")
                XCTAssertLessThan(subStats.minLuma, 0.45, "Light Mode dock sublabel must stay crisp and legible (got minLuma=\(subStats.minLuma))")
            } else {
                XCTAssertGreaterThan(zoomStats.maxLuma, 0.72, "Dark Mode zoom % label must stay bright over glass (got maxLuma=\(zoomStats.maxLuma))")
                XCTAssertGreaterThan(fitStats.maxLuma, 0.72, "Dark Mode Fit label must stay bright over glass (got maxLuma=\(fitStats.maxLuma))")
                XCTAssertGreaterThan(subStats.maxLuma, 0.58, "Dark Mode dock sublabel must use .plusLighter vibrancy and stay clearly readable (got maxLuma=\(subStats.maxLuma))")
            }
        }
    }

    func testZeroKitCoreTypographyHasZeroPrivateCoreTextAttributeStrings() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let typoURL = root.appendingPathComponent("Sources/ZeroKitCore/Typography/ZeroKitTypography.swift")
        let src = try String(contentsOf: typoURL, encoding: .utf8)
        XCTAssertFalse(src.contains("NSCTFontUIUsageAttribute"), "ZeroKitTypography must not reference private NSCTFontUIUsageAttribute")
        XCTAssertFalse(src.contains("CTFontMonospacedUsage"), "ZeroKitTypography must not reference private CTFont*Usage strings")
        XCTAssertFalse(src.contains("CTFontSerifUsage"), "ZeroKitTypography must not reference private CTFont*Usage strings")
        XCTAssertFalse(src.contains("CTFontRoundedUsage"), "ZeroKitTypography must not reference private CTFont*Usage strings")

        // Verify all FontDesign fallbacks still resolve valid CTFonts even with no platform resolver
        for design in FontDesign.allCases {
            let desc = FontDescriptor(design: design, weight: 0.0)
            let ctFont = desc.makeCTFont(sizePt: 14)
            XCTAssertGreaterThan(CTFontGetSize(ctFont), 13.5, "FontDesign.\(design) must resolve a valid CTFont")
        }
    }

    func testTexturePoolBatchesBurstUploadsIntoSingleCommandBuffer() throws {
        let dev = try requireMetalDevice()
        let queue = try XCTUnwrap(dev.makeCommandQueue())
        let pool = TexturePool(device: dev, commandQueue: queue, maxBudgetMB: 64)

        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        var images: [CGImage] = []
        for i in 0..<12 {
            let cgCtx = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 128 * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let f = CGFloat(i + 1) / 13.0
            cgCtx.setFillColor(red: f, green: 1.0 - f * 0.5, blue: 0.35 + f * 0.4, alpha: 1.0)
            cgCtx.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
            images.append(try XCTUnwrap(cgCtx.makeImage()))
        }

        // Suspend GPU submission so all 12 parallel decodes land in UploadScheduler.pending before commit
        pool.suspendGPUWork()
        var readyKeys: Set<String> = []
        let allReady = expectation(description: "all 12 burst textures uploaded")
        pool.onTextureReady = { key in
            readyKeys.insert(key)
            if readyKeys.count == 12 {
                allReady.fulfill()
            }
        }
        for i in 0..<12 {
            pool.requestCGImage(key: "burst_\(i)", cgImage: images[i], maxPixelDimension: 128)
        }

        // Wait deterministically for all 12 CPU decodes to queue into UploadScheduler while suspended
        let deadline = Date().addingTimeInterval(5.0)
        while pool.pendingUploadCount < 12 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(pool.pendingUploadCount, 12, "All 12 decoded bitmaps should queue while GPU uploads are suspended")
        XCTAssertEqual(pool.submittedUploadCommandBufferCount, 0, "No upload command buffers may be submitted while suspended")

        // Resume and verify all 12 upload in a single batched MTLCommandBuffer
        pool.resumeGPUWork()
        wait(for: [allReady], timeout: 5.0)

        XCTAssertEqual(pool.submittedUploadCommandBufferCount, 1, "12 queued burst uploads must batch into 1 single MTLCommandBuffer instead of 12 sequential GPU round-trips")
        XCTAssertEqual(pool.textureCount, 12)
        for i in 0..<12 {
            let tex = try XCTUnwrap(pool.texture(forKey: "burst_\(i)"))
            XCTAssertEqual(tex.width, 128)
            XCTAssertGreaterThan(tex.mipmapLevelCount, 1)
        }
    }

    func testScrollEdgePocketAfterGlassChromeDissolvesPageGlassAndPreservesShellGlass() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let vp = CGSize(width: 400, height: 300)

        func rowStats(_ img: CGImage, yPx: Int) -> (avgR: Double, avgB: Double, redContrast: Double) {
            let px = extractRGBA(img)
            var sumR = 0.0, sumB = 0.0, count = 0
            var minR = 255.0, maxR = 0.0
            for xPx in stride(from: 60, to: img.width - 60, by: 4) {
                let off = (yPx * img.width + xPx) * 4
                let r = Double(px[off])
                let b = Double(px[off + 2])
                sumR += r
                sumB += b
                minR = min(minR, r)
                maxR = max(maxR, r)
                count += 1
            }
            return (sumR / Double(max(1, count)), sumB / Double(max(1, count)), maxR - minR)
        }

        // Helper: dark Layer 1 background with high-contrast alternating red/cyan Layer 3 `.glassChrome` pills
        // spanning from top pocket (y=0) down into lower crisp content (y=260).
        func drawLayer3Stripes(placement: ScrollEdgePocketPlacement) throws -> CGImage {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
            ctx.backdrop.style = .solid
            ctx.addRect(CGRect(x: 0, y: 0, width: 400, height: 300), fill: SIMD4(0.02, 0.02, 0.03, 1.0), layer: .cards)
            for i in 0..<20 {
                let col: SIMD4<Float> = (i % 2 == 0)
                    ? SIMD4(1.0, 0.14, 0.14, 1.0)
                    : SIMD4(0.14, 0.90, 1.0, 1.0)
                ctx.addRect(CGRect(x: CGFloat(i) * 20, y: 0, width: 20, height: 280), fill: col, layer: .glassChrome)
            }
            ctx.setScrollEdgePocket(barHeightPt: 64, pocketExtentPt: 112, intensity: 1.0, placement: placement)
            let (img, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
            return img
        }

        // Frame A: default `.beforeGlassChrome` -> Layer 3 `.glassChrome` stays razor-sharp ABOVE the top pocket
        let beforeImg = try drawLayer3Stripes(placement: .beforeGlassChrome)
        let beforeTop = rowStats(beforeImg, yPx: 28) // y=14pt (inside top pocket)
        XCTAssertGreaterThan(beforeTop.redContrast, 180.0, "Default .beforeGlassChrome keeps Layer 3 .glassChrome sharp above the pocket")

        // Frame B: `.afterGlassChrome` -> Layer 3 `.glassChrome` is genuinely blurred by the top pocket:
        // 1) Horizontal stripe contrast drops sharply (blurred, not sharp above pocket), AND
        // 2) Layer 3's actual red+cyan color energy survives into the blur (NOT overwritten by blurred black Layer 1 background!).
        let afterImg = try drawLayer3Stripes(placement: .afterGlassChrome)
        let afterTop = rowStats(afterImg, yPx: 28)    // y=14pt (inside top pocket)
        let afterLower = rowStats(afterImg, yPx: 440) // y=220pt (below pocket, must stay razor-sharp)
        XCTAssertGreaterThan(afterLower.redContrast, 180.0, "Layer 3 .glassChrome below the pocket must stay razor-sharp")
        XCTAssertLessThan(afterTop.redContrast, beforeTop.redContrast * 0.45, ".afterGlassChrome must genuinely blur Layer 3 .glassChrome inside the top pocket (beforeContrast=\(beforeTop.redContrast), afterContrast=\(afterTop.redContrast))")
        XCTAssertGreaterThan(afterTop.avgR, 55.0, ".afterGlassChrome must blur Layer 3's own pixels rather than painting blurred black Layers 0..2 background over them (avgR=\(afterTop.avgR))")
        XCTAssertGreaterThan(afterTop.avgB, 55.0, ".afterGlassChrome must preserve Layer 3 cyan color energy inside the pocket blur (avgB=\(afterTop.avgB))")

        // Frame C: `.afterGlassChrome` with `.shellGlassChrome` toolbar pill over high-contrast stripes ->
        // shell toolbar glass sits crisp ABOVE the pocket and refracts the pocket-softened blur (not raw stripes!)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0)
        ctx.backdrop.style = .solid
        for i in 0..<20 {
            let col: SIMD4<Float> = (i % 2 == 0) ? SIMD4(1, 1, 1, 1) : SIMD4(0.05, 0.05, 0.08, 1)
            ctx.addRect(CGRect(x: CGFloat(i) * 20, y: 0, width: 20, height: 300), fill: col, layer: .cards)
        }
        ctx.addRect(CGRect(x: 40, y: 6, width: 140, height: 24), radiusPt: 12, fill: SIMD4(1.0, 0.12, 0.12, 1.0), layer: .glassChrome)
        ctx.setScrollEdgePocket(barHeightPt: 64, pocketExtentPt: 112, intensity: 1.0, placement: .afterGlassChrome)
        ctx.addLiquidGlass(CGRect(x: 40, y: 8, width: 320, height: 30), radiusPt: 15, layer: .shellGlassChrome)
        let (shellImg, _) = try comp.encodeOffscreen(scene: ctx.finishScene())
        let spx = extractRGBA(shellImg)
        var minSL = 255.0, maxSL = 0.0
        for x in stride(from: 120, to: shellImg.width - 120, by: 4) {
            let off = (46 * shellImg.width + x) * 4 // y=23pt (center of .shellGlassChrome toolbar pill)
            let l = 0.2126 * Double(spx[off]) + 0.7152 * Double(spx[off + 1]) + 0.0722 * Double(spx[off + 2])
            minSL = min(minSL, l)
            maxSL = max(maxSL, l)
        }
        XCTAssertLessThan(maxSL - minSL, 45.0, ".shellGlassChrome pill above an .afterGlassChrome pocket must refract the pocket-softened blur rather than raw stripes (got contrast=\(maxSL - minSL))")
    }

    @MainActor
    func testTextFieldControllerTextScaleMatchesCaretAndAvoidsDoubleScaling() throws {
        let dev = try requireMetalDevice()
        let atlas = GlyphAtlas(device: dev)
        let ctx = RenderContext(atlas: atlas)
        let vp = CGSize(width: 480, height: 120)
        let fieldRect = CGRect(x: 20, y: 20, width: 420, height: 40)
        let textRect = fieldRect.insetBy(dx: 10, dy: 6)

        let field = ZeroKitTextFieldController(
            regionID: "scaled_field",
            initialText: "ZeroKit Metal Search",
            fontSizePt: 13.0,
            fontRole: .regular
        )
        field.beginEditing(selectAll: false)

        // 1. Render at 1.0x textScale
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, textScale: 1.0)
        field.drawTextContents(
            into: ctx,
            fieldRect: fieldRect,
            textRect: textRect,
            textColor: SIMD4(1, 1, 1, 1),
            placeholderColor: SIMD4(1, 1, 1, 0.5),
            selectionColor: SIMD4(0.2, 0.5, 1, 0.4),
            caretColor: SIMD4(1, 1, 1, 1),
            layer: .glassChrome
        )
        let scene1x = ctx.finishScene()
        let utf16Len = (field.text as NSString).length
        let caret1x = field.xOffsetPt(forUTF16Index: utf16Len)
        let glyphs1x = scene1x.layerGlyphs[RenderLayer.glassChrome.rawValue].flatMap { $0 }
        let maxGlyphRight1x = glyphs1x.map { CGFloat($0.rect.x + $0.rect.z) / 2.0 }.max() ?? 0
        let glyphSpan1x = maxGlyphRight1x - textRect.minX

        // 2. Render at 1.5x system textScale — drawn glyphs AND caret xOffsetPt must BOTH scale by ~1.5x (not 1.5x^2 or 1.0x!)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false, time: 0, textScale: 1.5)
        field.drawTextContents(
            into: ctx,
            fieldRect: fieldRect,
            textRect: textRect,
            textColor: SIMD4(1, 1, 1, 1),
            placeholderColor: SIMD4(1, 1, 1, 0.5),
            selectionColor: SIMD4(0.2, 0.5, 1, 0.4),
            caretColor: SIMD4(1, 1, 1, 1),
            layer: .glassChrome
        )
        let scene15x = ctx.finishScene()
        let caret15x = field.xOffsetPt(forUTF16Index: utf16Len)
        let glyphs15x = scene15x.layerGlyphs[RenderLayer.glassChrome.rawValue].flatMap { $0 }
        let maxGlyphRight15x = glyphs15x.map { CGFloat($0.rect.x + $0.rect.z) / 2.0 }.max() ?? 0
        let glyphSpan15x = maxGlyphRight15x - textRect.minX

        let caretRatio = caret15x / max(1, caret1x)
        let glyphRatio = glyphSpan15x / max(1, glyphSpan1x)
        XCTAssertGreaterThan(caretRatio, 1.35, "Caret xOffsetPt must scale up when ctx.textScale == 1.5 (got ratio=\(caretRatio))")
        XCTAssertLessThan(caretRatio, 1.65, "Caret xOffsetPt must not double-scale (got ratio=\(caretRatio))")
        XCTAssertLessThan(abs(glyphRatio - caretRatio), 0.08, "Rendered text width ratio (\(glyphRatio)) must match caret xOffsetPt ratio (\(caretRatio)) with zero double-scaling")
        XCTAssertLessThan(abs(glyphSpan15x - caret15x), 6.0, "End-of-string caret (\(caret15x)pt) must sit right at rendered glyph end (\(glyphSpan15x)pt) under textScale=1.5")

        // 3. Click hit-testing at end of scaled text must land at utf16Len (not overshoot from unscaled metrics)
        let hitIdx = field.characterIndexInViewPt(for: CGPoint(x: textRect.minX + caret15x - 1.0, y: textRect.midY))
        XCTAssertGreaterThanOrEqual(hitIdx, utf16Len - 1, "Hit-testing at end of 1.5x scaled text must resolve near the end (got \(hitIdx)/\(utf16Len))")
    }
}
