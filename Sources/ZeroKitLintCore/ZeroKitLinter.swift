#if os(macOS)
import Foundation

// MARK: - Zero-Dependency Static Architecture & Guardrail Linter (`zerokit lint`)

/// Fast, deterministic, zero-dependency static Swift scanner shared by `zerokit lint`, `zerokit verify`,
/// and `ZeroKitTests`. Uses a proper Swift lexical pass (handling line comments, nested block comments,
/// standard strings, raw strings `#"..."#`, and multiline strings `"""..."""`) so documentation comments
/// never trigger false positives.
public enum ZeroKitLinter {
    public enum Severity: String, Codable, Sendable {
        case error
        case warning
    }

    public struct Diagnostic: Codable, Sendable, Equatable {
        public let rule: String
        public let severity: Severity
        public let file: String
        public let line: Int
        public let column: Int
        public let message: String
        public let fix: String

        public init(
            rule: String,
            severity: Severity,
            file: String,
            line: Int,
            column: Int,
            message: String,
            fix: String
        ) {
            self.rule = rule
            self.severity = severity
            self.file = file
            self.line = line
            self.column = column
            self.message = message
            self.fix = fix
        }

        public var formatted: String {
            "\(file):\(line):\(column): \(severity.rawValue) [\(rule)] \(message) — \(fix)"
        }
    }

    public struct Report: Codable, Sendable {
        public let rootPath: String
        public let filesScanned: Int
        public let diagnostics: [Diagnostic]

        public var errorCount: Int { diagnostics.filter { $0.severity == .error }.count }
        public var warningCount: Int { diagnostics.filter { $0.severity == .warning }.count }
        public var passed: Bool { errorCount == 0 }
    }

    public struct FileContext: Sendable {
        public let relativePath: String
        public let isZeroKitRepo: Bool

        public init(relativePath: String, isZeroKitRepo: Bool) {
            self.relativePath = relativePath
            self.isZeroKitRepo = isZeroKitRepo
        }
    }

    // MARK: - Public Entry Points

    /// Scans all Swift sources under `rootURL` (auto-detecting whether `rootURL` is the ZeroKit repo or a downstream app).
    public static func lint(rootURL: URL) -> Report {
        let fm = FileManager.default
        let stdRoot = rootURL.standardizedFileURL
        let isZeroKitRepo =
            fm.fileExists(atPath: stdRoot.appendingPathComponent("Sources/ZeroKitCore").path) &&
            fm.fileExists(atPath: stdRoot.appendingPathComponent("Sources/ZeroKitUI").path) &&
            fm.fileExists(atPath: stdRoot.appendingPathComponent("Sources/ZeroKitBlocks").path)

        var scanRoots: [URL] = []
        let sourcesDir = stdRoot.appendingPathComponent("Sources", isDirectory: true)
        if fm.fileExists(atPath: sourcesDir.path) {
            scanRoots.append(sourcesDir)
        }
        if isZeroKitRepo {
            let iosExample = stdRoot.appendingPathComponent("Examples/iOSShowcase", isDirectory: true)
            if fm.fileExists(atPath: iosExample.path) {
                scanRoots.append(iosExample)
            }
        }
        if scanRoots.isEmpty {
            scanRoots.append(stdRoot)
        }

        var files: [URL] = []
        for dir in scanRoots {
            if let e = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let url as URL in e where url.pathExtension == "swift" {
                    let path = url.path
                    if path.contains("/.build/") || path.contains("/DerivedData/") { continue }
                    files.append(url)
                }
            }
        }
        files.sort { $0.path < $1.path }

        let rootPrefix = stdRoot.path.hasSuffix("/") ? stdRoot.path : (stdRoot.path + "/")
        var allDiags: [Diagnostic] = []
        var scanned = 0
        for url in files {
            guard let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let rel = url.path.hasPrefix(rootPrefix) ? String(url.path.dropFirst(rootPrefix.count)) : url.lastPathComponent
            scanned += 1
            allDiags.append(contentsOf: lintSource(source, context: FileContext(relativePath: rel, isZeroKitRepo: isZeroKitRepo)))
        }
        return Report(rootPath: stdRoot.path, filesScanned: scanned, diagnostics: allDiags)
    }

    /// Scans a single Swift source string with explicit `FileContext` (ideal for deterministic unit tests).
    public static func lintSource(_ source: String, context: FileContext) -> [Diagnostic] {
        let rel = context.relativePath
        let filename = URL(fileURLWithPath: rel).lastPathComponent
        // Skip generated precompiled shader blobs and the linter itself.
        if filename == "ZeroKitCompiledShaders.swift"
            || filename == "ZeroKitUICompiledShaders.swift"
            || filename == "ShowcaseCompiledShaders.swift"
            || filename == "ZeroKitLinter.swift" {
            return []
        }

        let isCore = rel.hasPrefix("Sources/ZeroKitCore/")
        let isUI = rel.hasPrefix("Sources/ZeroKitUI/")
        let isBlocks = rel.hasPrefix("Sources/ZeroKitBlocks/")
        let isIOS = rel.hasPrefix("Sources/ZeroKitIOS/") || rel.hasPrefix("Examples/iOSShowcase/")
        let isShowcase = rel.hasPrefix("Sources/ZeroKitShowcase/") || rel.hasPrefix("Examples/iOSShowcase/")
        let isMacHost = rel.hasPrefix("Sources/ZeroKitMac/")
        let isCLI = rel.hasPrefix("Sources/ZeroKitCLI/")

        let lexed = lexSwift(source)
        let rawLines = source.components(separatedBy: "\n")
        var diagnostics: [Diagnostic] = []

        func isAllowed(_ rule: String, line: Int) -> Bool {
            let marker = "zk:allow(\(rule))"
            if line >= 1 && line <= rawLines.count && rawLines[line - 1].contains(marker) {
                return true
            }
            if line >= 2 && line - 1 <= rawLines.count && rawLines[line - 2].contains(marker) {
                return true
            }
            return false
        }

        func emit(rule: String, severity: Severity = .error, line: Int, column: Int, message: String, fix: String) {
            guard !isAllowed(rule, line: line) else { return }
            diagnostics.append(Diagnostic(rule: rule, severity: severity, file: rel, line: line, column: column, message: message, fix: fix))
        }

        // Rule 1: `forbidden-ui-import` — pure Swift + Metal targets must never import AppKit/UIKit/SwiftUI.
        if isCore || isUI || isBlocks {
            let forbiddenImports = ["AppKit", "UIKit", "SwiftUI"]
            for lineInfo in lexed.codeLines {
                let trimmed = lineInfo.code.trimmingCharacters(in: .whitespaces)
                for mod in forbiddenImports {
                    if trimmed == "import \(mod)" || trimmed.hasPrefix("import \(mod) ") || trimmed.hasPrefix("import \(mod);") {
                        let col = (lineInfo.code.range(of: "import")?.lowerBound.utf16Offset(in: lineInfo.code) ?? 0) + 1
                        emit(
                            rule: "forbidden-ui-import",
                            line: lineInfo.line,
                            column: col,
                            message: "Pure Metal module must not import \(mod)",
                            fix: "Remove `import \(mod)` and keep UI/Core code strictly pure Swift + Metal."
                        )
                    }
                }
            }
        }

        // Rule 2: `showcase-era-leak` — ZeroKitCore, ZeroKitUI, and ZeroKitBlocks must not reference Showcase/Era/UI creep tokens.
        if isCore || isUI || isBlocks {
            let coreForbidden = [
                "AppleUIEra", "MacOSControls", "UIPrimitives", "arDeskHorizon", "arCrystalStrength",
                "eraBeachball", "eraProgress", "eraTimeline", "mac1984Bayer", "aquaGelShade",
                "leopard2007Shade", "platinum1997Shade", "ios6GlossShade", "addMorphingIconSprite",
                "reflectionFade", "invert1Bit", "addCrystalSphere3D", "addSkySmoke",
                "menuBarProgressiveScrim", "OHLCVSample", "Calendar36kLab",
                "MobileMarkdown100MBLab", "StreamingTranscriptLab", "ProcessTelemetry",
                // Clean-Engine v3.0 purity locks (must stay in ZeroKitUI / ZeroKitAutomation / ZeroKitShowcase)
                "RenderStyleTransform", "StagePerspective3D", "addCard", "addBezierRibbon",
                "addLiquidField", "addAuroraBackdrop", "AuroraBackgroundState",
                "addProgressRing", "addSparkline", "addActivitySpinner",
                "ColorPalette", "ControlSurfaceTokens", "ZeroKitLinter",
                "InspectorOverlay", "ZeroKitAgentInspect", "caCompositingFilterName",
                "carouselSectionID"
            ]
            let uiForbidden = [
                "AppleUIEra", "eraProgress", "isEra1984", "is1984",
                "MacOSControlsHistorical", "lab14_canvas_hscroll",
                "Calendar36kLab", "MobileMarkdown100MBLab", "StreamingTranscriptLab"
            ]
            let blocksForbidden = ["AppleUIEra", "eraProgress", "MacOSControlsHistorical", "lab14_canvas_hscroll"]
            let tokens = isCore ? coreForbidden : (isUI ? uiForbidden : blocksForbidden)
            for lineInfo in lexed.codeLines {
                for tok in tokens {
                    if let col = findIdentifier(tok, in: lineInfo.code) {
                        emit(
                            rule: "showcase-era-leak",
                            line: lineInfo.line,
                            column: col,
                            message: "Non-core / Showcase symbol '\(tok)' leaked into reusable module",
                            fix: "Keep UI recipes, Design System, DevTools, and Showcase transforms outside ZeroKitCore."
                        )
                    }
                }
            }
        }

        // Rule 3: `gpu-abi-spi` — public *GPU structs in ZeroKitCore must be gated with @_spi(ZeroKitGPU).
        if isCore {
            for idx in 0..<lexed.codeLines.count {
                let lineInfo = lexed.codeLines[idx]
                let trimmed = lineInfo.code.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("public struct ") && trimmed.contains("GPU") && !trimmed.contains("@_spi(ZeroKitGPU)") {
                    let prevHasSPI = idx > 0 && lexed.codeLines[idx - 1].code.contains("@_spi(ZeroKitGPU)")
                    if !prevHasSPI {
                        emit(
                            rule: "gpu-abi-spi",
                            line: lineInfo.line,
                            column: 1,
                            message: "Public GPU ABI struct lacks @_spi(ZeroKitGPU) gate",
                            fix: "Prefix the declaration with `@_spi(ZeroKitGPU)`."
                        )
                    }
                }
            }
        }

        // Rule 4: `private-apple-symbol` — banned private Apple API string literals in iOS-linked or downstream code.
        let checkPrivateStrings = isCore || isUI || isBlocks || isIOS || !context.isZeroKitRepo
        if checkPrivateStrings {
            let bannedPrivateLiterals: [String] = [
                "NSCTFont" + "UIUsageAttribute",
                "CTFont" + "MonospacedUsage",
                "CTFont" + "SerifUsage",
                "CTFont" + "RoundedUsage",
                "CABackdrop" + "Layer",
                "CA" + "Filter",
                "vibrant" + "ColorMatrix",
                "NSGlass" + "EffectView",
                "_NS" + "Glass"
            ]
            for lit in lexed.stringLiterals {
                for banned in bannedPrivateLiterals where lit.value.contains(banned) {
                    emit(
                        rule: "private-apple-symbol",
                        line: lit.line,
                        column: lit.column,
                        message: "Private Apple API string literal '\(banned)' detected in iOS-linked target",
                        fix: "Use public CoreText/Metal/ZeroKit APIs only (never ship private UIKit/QuartzCore/CoreText symbols)."
                    )
                }
            }
        }

        // Rule 5: `host-polarity` — UI, Blocks, and downstream app scenes must read `ctx.palette.isLight` or `ctx.glassInk(...)`,
        // never OS host appearance (`ctx.hostIsLightMode` / `ctx.isLightMode`).
        let checkHostPolarity = (isUI && filename != "RenderContext+DesignSystem.swift") || isBlocks || (!context.isZeroKitRepo && !isMacHost && !isCLI)
        if checkHostPolarity && !isShowcase {
            for lineInfo in lexed.codeLines {
                if let col = findMemberAccess("hostIsLightMode", in: lineInfo.code) {
                    emit(
                        rule: "host-polarity",
                        line: lineInfo.line,
                        column: col,
                        message: "UI/Block code reads host OS polarity `.hostIsLightMode` instead of resolved palette polarity",
                        fix: "Use `ctx.palette.isLight` for surface/control decisions or `ctx.glassInk(.primary)` / `ctx.ink(_:on:)` for foregrounds."
                    )
                } else if let col = findReceiverMemberAccess(receiver: "ctx", member: "isLightMode", in: lineInfo.code) {
                    emit(
                        rule: "host-polarity",
                        line: lineInfo.line,
                        column: col,
                        message: "Legacy `ctx.isLightMode` access in UI/Block code",
                        fix: "Use `ctx.palette.isLight` or `ctx.glassInk(.primary)`."
                    )
                }
            }
        }

        // Rule 6: `texture-storage-shared` — unconditional `.storageMode = .shared` on MTLTextureDescriptor breaks discrete macOS GPUs.
        if filename != "CompositorSharedResources.swift" {
            // Track simple `#if os(macOS)` / `#if !os(macOS)` / `#if os(iOS)` nesting so iOS-only branches are allowed.
            enum PlatformBranch { case macOnly, nonMacOnly, other }
            var branchStack: [PlatformBranch] = []
            for lineInfo in lexed.codeLines {
                let trimmed = lineInfo.code.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#if ") {
                    if trimmed.contains("!os(macOS)") || trimmed.contains("os(iOS)") || trimmed.contains("os(visionOS)") {
                        branchStack.append(.nonMacOnly)
                    } else if trimmed.contains("os(macOS)") {
                        branchStack.append(.macOnly)
                    } else {
                        branchStack.append(.other)
                    }
                    continue
                } else if trimmed.hasPrefix("#else") {
                    if let last = branchStack.popLast() {
                        switch last {
                        case .macOnly: branchStack.append(.nonMacOnly)
                        case .nonMacOnly: branchStack.append(.macOnly)
                        case .other: branchStack.append(.other)
                        }
                    }
                    continue
                } else if trimmed.hasPrefix("#endif") {
                    _ = branchStack.popLast()
                    continue
                }

                let inNonMacBranch = branchStack.contains(.nonMacOnly)
                if !inNonMacBranch, let col = findTextureStorageShared(in: lineInfo.code) {
                    emit(
                        rule: "texture-storage-shared",
                        line: lineInfo.line,
                        column: col,
                        message: "Unconditional `.storageMode = .shared` on MTLTextureDescriptor fails on discrete macOS GPUs",
                        fix: "Use `device.zkCPUAccessibleTextureStorageMode` (selects `.shared` on unified memory / iOS and `.managed` on discrete macOS GPUs)."
                    )
                }
            }
        }

        // Rule 7: `inverted-scroll-delta` — `ZeroKitCanvasView` already negates `NSEvent.scrollingDeltaY/X` once
        // (honoring macOS Natural vs. Traditional scrolling); passing `delta: -deltaY` / `-deltaX` into
        // `ScrollAxisState.applyScrollInput` or `applyShelfScrollWithAlignedSnap` double-negates it and inverts scrolling for all users.
        for idx in 0..<lexed.codeLines.count {
            let lineInfo = lexed.codeLines[idx]
            if let match = findInvertedScrollDelta(in: lineInfo.code, previousLines: lexed.codeLines, index: idx) {
                guard !isAllowed("inverted-scroll-delta", line: match.callLine) else { continue }
                emit(
                    rule: "inverted-scroll-delta",
                    line: lineInfo.line,
                    column: match.column,
                    message: "Double-negated `delta: -\(match.identifier)` in `\(match.callName)` inverts scrolling for all users",
                    fix: "Pass `delta: \(match.identifier)` directly (`ZeroKitCanvasView` already sign-normalizes scroll deltas for Natural vs. Traditional scrolling), or add `// zk:allow(inverted-scroll-delta)` if an explicit inversion is intentional."
                )
            }
        }

        return diagnostics
    }

    // MARK: - Minimal Dependency-Free Swift Lexer

    private struct CodeLine {
        let line: Int
        let code: String
    }

    private struct StringLiteralToken {
        let line: Int
        let column: Int
        let value: String
    }

    private struct LexResult {
        let codeLines: [CodeLine]
        let stringLiterals: [StringLiteralToken]
    }

    private static func lexSwift(_ source: String) -> LexResult {
        let chars = Array(source)
        let n = chars.count
        var i = 0
        var line = 1
        var col = 1

        var codeLines: [CodeLine] = []
        var currentLineBuf = ""
        var literals: [StringLiteralToken] = []

        func flushLine() {
            codeLines.append(CodeLine(line: line, code: currentLineBuf))
            currentLineBuf = ""
        }

        @inline(__always)
        func advance(_ count: Int = 1) {
            for _ in 0..<count where i < n {
                if chars[i] == "\n" {
                    line += 1
                    col = 1
                } else {
                    col += 1
                }
                i += 1
            }
        }

        while i < n {
            let c = chars[i]

            // Newline
            if c == "\n" {
                flushLine()
                advance()
                continue
            }

            // Line comment `// ...`
            if c == "/" && i + 1 < n && chars[i + 1] == "/" {
                while i < n && chars[i] != "\n" {
                    advance()
                }
                continue
            }

            // Nested block comment `/* ... */`
            if c == "/" && i + 1 < n && chars[i + 1] == "*" {
                var depth = 1
                advance(2)
                while i < n && depth > 0 {
                    if chars[i] == "/" && i + 1 < n && chars[i + 1] == "*" {
                        depth += 1
                        advance(2)
                    } else if chars[i] == "*" && i + 1 < n && chars[i + 1] == "/" {
                        depth -= 1
                        advance(2)
                    } else if chars[i] == "\n" {
                        flushLine()
                        advance()
                    } else {
                        advance()
                    }
                }
                continue
            }

            // Raw string `#"..."#` / `###"""..."""###` or standard string `"..."` / `"""..."""`
            var hashCount = 0
            if c == "#" {
                var j = i
                while j < n && chars[j] == "#" {
                    hashCount += 1
                    j += 1
                }
                if j >= n || chars[j] != "\"" {
                    hashCount = 0
                }
            }

            if c == "\"" || hashCount > 0 {
                let startLine = line
                let startCol = col
                advance(hashCount)
                let isMultiline = (i + 2 < n && chars[i] == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"")
                advance(isMultiline ? 3 : 1)

                var value = ""
                currentLineBuf.append("\"\"")
                while i < n {
                    if isMultiline {
                        if chars[i] == "\"" && i + 2 < n && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                            var matchedHashes = true
                            for h in 0..<hashCount {
                                if i + 3 + h >= n || chars[i + 3 + h] != "#" {
                                    matchedHashes = false
                                    break
                                }
                            }
                            if matchedHashes {
                                advance(3 + hashCount)
                                break
                            }
                        }
                        if chars[i] == "\n" {
                            value.append("\n")
                            flushLine()
                            advance()
                        } else {
                            value.append(chars[i])
                            advance()
                        }
                    } else {
                        if chars[i] == "\\" && hashCount == 0 {
                            if i + 1 < n {
                                value.append(chars[i])
                                value.append(chars[i + 1])
                                advance(2)
                            } else {
                                advance()
                            }
                            continue
                        }
                        if chars[i] == "\"" {
                            var matchedHashes = true
                            for h in 0..<hashCount {
                                if i + 1 + h >= n || chars[i + 1 + h] != "#" {
                                    matchedHashes = false
                                    break
                                }
                            }
                            if matchedHashes {
                                advance(1 + hashCount)
                                break
                            }
                        }
                        if chars[i] == "\n" {
                            flushLine()
                            advance()
                            break
                        }
                        value.append(chars[i])
                        advance()
                    }
                }
                if !value.isEmpty {
                    literals.append(StringLiteralToken(line: startLine, column: startCol, value: value))
                }
                continue
            }

            currentLineBuf.append(c)
            advance()
        }
        flushLine()
        return LexResult(codeLines: codeLines, stringLiterals: literals)
    }

    // MARK: - Token Matching Helpers

    private static func isIdentChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_"
    }

    private static func findIdentifier(_ ident: String, in code: String) -> Int? {
        var searchStart = code.startIndex
        while let range = code.range(of: ident, range: searchStart..<code.endIndex) {
            let leftOK = (range.lowerBound == code.startIndex) || !isIdentChar(code[code.index(before: range.lowerBound)])
            let rightOK = (range.upperBound == code.endIndex) || !isIdentChar(code[range.upperBound])
            if leftOK && rightOK {
                return code.distance(from: code.startIndex, to: range.lowerBound) + 1
            }
            searchStart = range.upperBound
        }
        return nil
    }

    private static func findMemberAccess(_ member: String, in code: String) -> Int? {
        let needle = ".\(member)"
        var searchStart = code.startIndex
        while let range = code.range(of: needle, range: searchStart..<code.endIndex) {
            let rightOK = (range.upperBound == code.endIndex) || !isIdentChar(code[range.upperBound])
            if rightOK {
                return code.distance(from: code.startIndex, to: range.lowerBound) + 1
            }
            searchStart = range.upperBound
        }
        return nil
    }

    private static func findReceiverMemberAccess(receiver: String, member: String, in code: String) -> Int? {
        let needle = "\(receiver).\(member)"
        var searchStart = code.startIndex
        while let range = code.range(of: needle, range: searchStart..<code.endIndex) {
            let leftOK = (range.lowerBound == code.startIndex) || !isIdentChar(code[code.index(before: range.lowerBound)])
            let rightOK = (range.upperBound == code.endIndex) || !isIdentChar(code[range.upperBound])
            if leftOK && rightOK {
                return code.distance(from: code.startIndex, to: range.lowerBound) + 1
            }
            searchStart = range.upperBound
        }
        return nil
    }

    private static func findTextureStorageShared(in code: String) -> Int? {
        var searchStart = code.startIndex
        while let range = code.range(of: ".storageMode", range: searchStart..<code.endIndex) {
            let after = code[range.upperBound...]
            let trimmed = after.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("=") && !trimmed.hasPrefix("==") {
                let rhs = trimmed.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
                if rhs.hasPrefix(".shared") || rhs.hasPrefix("MTLStorageMode.shared") {
                    return code.distance(from: code.startIndex, to: range.lowerBound) + 1
                }
            }
            searchStart = range.upperBound
        }
        return nil
    }

    private static func findInvertedScrollDelta(
        in code: String,
        previousLines: [CodeLine],
        index: Int
    ) -> (column: Int, identifier: String, callName: String, callLine: Int)? {
        let scrollCallNames = ["applyScrollInput", "applyShelfScrollWithAlignedSnap"]

        func findUnclosedScrollCall(in fragment: Substring) -> (name: String, openDepth: Int)? {
            var bestMatch: (name: String, openIdx: String.Index)?
            for name in scrollCallNames {
                let needle = "\(name)("
                var s = fragment.startIndex
                while let r = fragment.range(of: needle, range: s..<fragment.endIndex) {
                    let leftOK = (r.lowerBound == fragment.startIndex) || !isIdentChar(fragment[fragment.index(before: r.lowerBound)])
                    if leftOK {
                        let openIdx = fragment.index(before: r.upperBound)
                        if bestMatch == nil || openIdx > bestMatch!.openIdx {
                            bestMatch = (name, openIdx)
                        }
                    }
                    s = r.upperBound
                }
            }
            guard let best = bestMatch else { return nil }
            var depth = 0
            for ch in fragment[best.openIdx...] {
                if ch == "(" { depth += 1 }
                else if ch == ")" {
                    depth -= 1
                    if depth <= 0 { return nil }
                }
            }
            return depth > 0 ? (best.name, depth) : nil
        }

        var searchStart = code.startIndex
        while let deltaRange = code.range(of: "delta:", range: searchStart..<code.endIndex) {
            let leftOK = (deltaRange.lowerBound == code.startIndex) || !isIdentChar(code[code.index(before: deltaRange.lowerBound)])
            if leftOK {
                var rest = code[deltaRange.upperBound...].drop(while: { $0 == " " || $0 == "\t" })
                while rest.hasPrefix("(") {
                    rest = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
                }
                if rest.hasPrefix("-") {
                    var afterMinus = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
                    while afterMinus.hasPrefix("(") {
                        afterMinus = afterMinus.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
                    }
                    for ident in ["deltaY", "deltaX"] {
                        if afterMinus.hasPrefix(ident) {
                            let endIdx = afterMinus.index(afterMinus.startIndex, offsetBy: ident.count)
                            let rightOK = (endIdx == afterMinus.endIndex) || !isIdentChar(afterMinus[endIdx])
                            if rightOK {
                                let prefixSameLine = code[..<deltaRange.lowerBound]
                                if let same = findUnclosedScrollCall(in: prefixSameLine) {
                                    let col = code.distance(from: code.startIndex, to: deltaRange.lowerBound) + 1
                                    return (col, ident, same.name, previousLines[index].line)
                                }
                                // Multi-line call: walk up to 2 preceding lines and verify paren balance from the call's `(` through `delta:`.
                                let low = max(0, index - 2)
                                for p in stride(from: index - 1, through: low, by: -1) {
                                    let prevCode = previousLines[p].code
                                    if let prevMatch = findUnclosedScrollCall(in: prevCode[...]) {
                                        var depth = prevMatch.openDepth
                                        var closedBeforeDelta = false
                                        for mid in (p + 1)..<index {
                                            for ch in previousLines[mid].code {
                                                if ch == "(" { depth += 1 }
                                                else if ch == ")" {
                                                    depth -= 1
                                                    if depth <= 0 { closedBeforeDelta = true; break }
                                                }
                                            }
                                            if closedBeforeDelta { break }
                                        }
                                        if !closedBeforeDelta {
                                            for ch in prefixSameLine {
                                                if ch == "(" { depth += 1 }
                                                else if ch == ")" {
                                                    depth -= 1
                                                    if depth <= 0 { closedBeforeDelta = true; break }
                                                }
                                            }
                                        }
                                        if !closedBeforeDelta && depth > 0 {
                                            let col = code.distance(from: code.startIndex, to: deltaRange.lowerBound) + 1
                                            return (col, ident, prevMatch.name, previousLines[p].line)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            searchStart = deltaRange.upperBound
        }
        return nil
    }
}
#endif
