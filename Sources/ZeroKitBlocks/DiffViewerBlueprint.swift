import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

// MARK: - Pure-Swift Zero-Regex Syntax Highlighter

/// Semantic token categories for GPU diff and code rendering.
public enum DiffSyntaxTokenKind: Equatable, Hashable, Sendable {
    case plain
    case keyword
    case typeName
    case string
    case number
    case comment
    case property
}

/// Contiguous slice of a source line tagged with a `DiffSyntaxTokenKind`.
public struct DiffSyntaxSpan: Equatable, Sendable {
    public let text: String
    public let kind: DiffSyntaxTokenKind

    public init(text: String, kind: DiffSyntaxTokenKind) {
        self.text = text
        self.kind = kind
    }
}

/// Fast, AppKit-free, zero-regex syntax tokenizer with bounded LRU line cache
/// for Swift, TypeScript/JS, C/C++/Metal, JSON, Python, Rust, and Bash.
public enum DiffSyntaxHighlighter {
    private enum Language: Hashable {
        case swift, tsJs, cCppMetal, json, python, rust, bash, generic
    }

    private struct CacheKey: Hashable {
        let lang: Language
        let line: String
    }

    private struct CacheEntry {
        let spans: [DiffSyntaxSpan]
        var tick: UInt64
    }

    private final class SyntaxCacheStore: @unchecked Sendable {
        private let lock = NSLock()
        private var cache: [CacheKey: CacheEntry] = [:]
        private var tick: UInt64 = 0

        func get(for key: CacheKey) -> [DiffSyntaxSpan]? {
            lock.lock()
            defer { lock.unlock() }
            guard var hit = cache[key] else { return nil }
            tick &+= 1
            hit.tick = tick
            cache[key] = hit
            return hit.spans
        }

        func set(_ spans: [DiffSyntaxSpan], for key: CacheKey, maxEntries: Int) {
            lock.lock()
            defer { lock.unlock() }
            if cache.count >= maxEntries {
                let target = (maxEntries * 3) / 4
                let victims = cache.sorted { $0.value.tick < $1.value.tick }.prefix(cache.count - target)
                for (k, _) in victims { cache.removeValue(forKey: k) }
            }
            tick &+= 1
            cache[key] = CacheEntry(spans: spans, tick: tick)
        }
    }

    private static let cacheStore = SyntaxCacheStore()
    public static let maxCachedLines: Int = 2048
    public static let maxCachedLineUTF8Bytes: Int = 512

    public static func tokenize(line: String, fileExtension: String) -> [DiffSyntaxSpan] {
        guard !line.isEmpty else { return [] }
        let lang = resolveLanguage(fileExtension)
        let shouldCache = line.utf8.count <= maxCachedLineUTF8Bytes
        let key = shouldCache ? CacheKey(lang: lang, line: line) : nil

        if let key, let hit = cacheStore.get(for: key) {
            return hit
        }

        let spans = (lang == .json) ? tokenizeJSON(line) : tokenizeGeneral(line, lang: lang)

        if let key {
            cacheStore.set(spans, for: key, maxEntries: maxCachedLines)
        }
        return spans
    }

    public static func color(for kind: DiffSyntaxTokenKind, isLight: Bool) -> SIMD4<Float> {
        if isLight {
            switch kind {
            case .plain:    return SIMD4(0.14, 0.16, 0.20, 1.0)
            case .keyword:  return SIMD4(0.62, 0.14, 0.48, 1.0)
            case .typeName: return SIMD4(0.07, 0.42, 0.58, 1.0)
            case .string:   return SIMD4(0.74, 0.20, 0.14, 1.0)
            case .number:   return SIMD4(0.14, 0.34, 0.78, 1.0)
            case .comment:  return SIMD4(0.42, 0.47, 0.53, 1.0)
            case .property: return SIMD4(0.36, 0.26, 0.66, 1.0)
            }
        } else {
            switch kind {
            case .plain:    return SIMD4(0.88, 0.90, 0.94, 1.0)
            case .keyword:  return SIMD4(0.99, 0.48, 0.70, 1.0)
            case .typeName: return SIMD4(0.56, 0.85, 0.98, 1.0)
            case .string:   return SIMD4(0.99, 0.56, 0.45, 1.0)
            case .number:   return SIMD4(0.82, 0.76, 0.99, 1.0)
            case .comment:  return SIMD4(0.50, 0.55, 0.62, 1.0)
            case .property: return SIMD4(0.68, 0.84, 0.98, 1.0)
            }
        }
    }

    private static func resolveLanguage(_ rawExt: String) -> Language {
        let ext = rawExt.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        switch ext {
        case "swift": return .swift
        case "ts", "tsx", "js", "jsx", "mjs", "cjs": return .tsJs
        case "c", "h", "cc", "cpp", "hpp", "m", "mm", "metal", "msl": return .cCppMetal
        case "json", "jsonc": return .json
        case "py": return .python
        case "rs": return .rust
        case "sh", "bash", "zsh": return .bash
        default: return .generic
        }
    }

    private static func tokenizeJSON(_ line: String) -> [DiffSyntaxSpan] {
        var spans: [DiffSyntaxSpan] = []
        var i = line.startIndex
        let end = line.endIndex
        func emit(_ text: Substring, _ kind: DiffSyntaxTokenKind) {
            guard !text.isEmpty else { return }
            let s = String(text)
            if kind == .plain, let last = spans.last, last.kind == .plain {
                spans[spans.count - 1] = DiffSyntaxSpan(text: last.text + s, kind: .plain)
            } else {
                spans.append(DiffSyntaxSpan(text: s, kind: kind))
            }
        }
        while i < end {
            let ch = line[i]
            if ch == "\"" {
                let tokEnd = scanQuotedString(line, from: i, quote: "\"")
                var probe = tokEnd
                while probe < end && (line[probe] == " " || line[probe] == "\t") {
                    probe = line.index(after: probe)
                }
                let isKey = probe < end && line[probe] == ":"
                emit(line[i..<tokEnd], isKey ? .property : .string)
                i = tokEnd
                continue
            }
            if (ch == "-" || (ch.isASCII && ch.isNumber)),
               let next = (ch == "-" ? line.index(after: i) : i) as String.Index?,
               next < end, line[next].isASCII, line[next].isNumber {
                let tokEnd = scanNumber(line, from: next)
                emit(line[i..<tokEnd], .number)
                i = tokEnd
                continue
            }
            if isIdentStart(ch) {
                var cur = line.index(after: i)
                while cur < end && isIdentContinue(line[cur]) { cur = line.index(after: cur) }
                let word = line[i..<cur]
                if word == "true" || word == "false" || word == "null" {
                    emit(word, .keyword)
                } else {
                    emit(word, .plain)
                }
                i = cur
                continue
            }
            let next = line.index(after: i)
            emit(line[i..<next], .plain)
            i = next
        }
        return spans
    }

    private static func tokenizeGeneral(_ line: String, lang: Language) -> [DiffSyntaxSpan] {
        let keywords = keywordSet(for: lang)
        let types = typeSet(for: lang)
        let usesHashComment = (lang == .python || lang == .bash)
        let usesSlashComment = !usesHashComment
        let allowsBacktick = (lang == .tsJs || lang == .bash)
        let allowsSingleQuote = (lang != .swift && lang != .rust)

        var spans: [DiffSyntaxSpan] = []
        spans.reserveCapacity(12)
        func emit(_ text: Substring, _ kind: DiffSyntaxTokenKind) {
            guard !text.isEmpty else { return }
            let s = String(text)
            if kind == .plain, let last = spans.last, last.kind == .plain {
                spans[spans.count - 1] = DiffSyntaxSpan(text: last.text + s, kind: .plain)
            } else {
                spans.append(DiffSyntaxSpan(text: s, kind: kind))
            }
        }

        var i = line.startIndex
        let end = line.endIndex
        var prevNonSpace: Character? = nil

        while i < end {
            let ch = line[i]
            let next = line.index(after: i)

            if usesSlashComment && ch == "/" && next < end && line[next] == "/" {
                emit(line[i..<end], .comment)
                break
            }
            if usesSlashComment && ch == "/" && next < end && line[next] == "*" {
                var cur = line.index(after: next)
                while cur < end {
                    let after = line.index(after: cur)
                    if line[cur] == "*" && after < end && line[after] == "/" {
                        cur = line.index(after: after)
                        break
                    }
                    cur = after
                }
                emit(line[i..<cur], .comment)
                i = cur
                continue
            }
            if ch == "#" {
                if usesHashComment {
                    emit(line[i..<end], .comment)
                    break
                } else if lang == .cCppMetal || lang == .swift {
                    var cur = next
                    while cur < end && isIdentContinue(line[cur]) { cur = line.index(after: cur) }
                    if cur > next {
                        emit(line[i..<cur], .keyword)
                        prevNonSpace = line[line.index(before: cur)]
                        i = cur
                        continue
                    }
                }
            }
            if ch == "\"" || (allowsSingleQuote && ch == "'") || (allowsBacktick && ch == "`") {
                let tokEnd = scanQuotedString(line, from: i, quote: ch)
                emit(line[i..<tokEnd], .string)
                prevNonSpace = ch
                i = tokEnd
                continue
            }
            if ch == "@" && (lang == .swift || lang == .python || lang == .tsJs) && next < end && isIdentStart(line[next]) {
                var cur = next
                while cur < end && isIdentContinue(line[cur]) { cur = line.index(after: cur) }
                emit(line[i..<cur], .property)
                prevNonSpace = line[line.index(before: cur)]
                i = cur
                continue
            }
            if ch.isASCII && ch.isNumber {
                let tokEnd = scanNumber(line, from: i)
                emit(line[i..<tokEnd], .number)
                prevNonSpace = line[line.index(before: tokEnd)]
                i = tokEnd
                continue
            }
            if isIdentStart(ch) {
                var cur = next
                while cur < end && isIdentContinue(line[cur]) { cur = line.index(after: cur) }
                let word = String(line[i..<cur])
                let kind: DiffSyntaxTokenKind
                if keywords.contains(word) {
                    kind = .keyword
                } else if types.contains(word) || (word.first?.isUppercase == true && word.count > 1 && prevNonSpace != ".") {
                    kind = .typeName
                } else if prevNonSpace == "." {
                    kind = .property
                } else {
                    kind = .plain
                }
                emit(line[i..<cur], kind)
                prevNonSpace = line[line.index(before: cur)]
                i = cur
                continue
            }
            if !ch.isWhitespace { prevNonSpace = ch }
            emit(line[i..<next], .plain)
            i = next
        }
        return spans
    }

    private static func scanQuotedString(_ line: String, from start: String.Index, quote: Character) -> String.Index {
        var cur = line.index(after: start)
        let end = line.endIndex
        var escaped = false
        while cur < end {
            let ch = line[cur]
            cur = line.index(after: cur)
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == quote {
                break
            }
        }
        return cur
    }

    private static func scanNumber(_ line: String, from start: String.Index) -> String.Index {
        var cur = start
        let end = line.endIndex
        while cur < end {
            let c = line[cur]
            if c.isASCII && (c.isNumber || c == "." || c == "_" || c == "x" || c == "X"
                             || (c >= "a" && c <= "f") || (c >= "A" && c <= "F")) {
                cur = line.index(after: cur)
            } else {
                break
            }
        }
        return cur
    }

    private static func isIdentStart(_ ch: Character) -> Bool {
        ch == "_" || ch.isLetter
    }

    private static func isIdentContinue(_ ch: Character) -> Bool {
        ch == "_" || ch.isLetter || ch.isNumber
    }

    private static func keywordSet(for lang: Language) -> Set<String> {
        switch lang {
        case .swift:
            return ["import", "struct", "class", "enum", "protocol", "extension", "func", "let", "var",
                    "public", "private", "fileprivate", "internal", "static", "mutating", "override",
                    "return", "if", "else", "guard", "switch", "case", "default", "for", "in", "while",
                    "break", "continue", "true", "false", "nil", "self", "Self", "init", "defer",
                    "async", "await", "throws", "throw", "try", "catch", "where", "some", "any", "inout"]
        case .tsJs:
            return ["import", "export", "from", "const", "let", "var", "function", "return", "if", "else",
                    "switch", "case", "default", "for", "of", "in", "while", "async", "await", "try",
                    "catch", "throw", "new", "class", "interface", "type", "extends", "implements",
                    "readonly", "true", "false", "null", "undefined", "this"]
        case .cCppMetal:
            return ["struct", "const", "constexpr", "static", "inline", "return", "if", "else", "for",
                    "while", "switch", "case", "break", "continue", "true", "false", "nullptr",
                    "vertex", "fragment", "kernel", "device", "constant", "thread", "threadgroup",
                    "using", "namespace", "template", "typename", "void", "auto"]
        case .python:
            return ["def", "class", "return", "if", "elif", "else", "for", "in", "while", "import",
                    "from", "as", "with", "try", "except", "finally", "raise", "pass", "break",
                    "continue", "True", "False", "None", "and", "or", "not", "is", "lambda", "async", "await"]
        case .rust:
            return ["fn", "let", "mut", "pub", "struct", "enum", "impl", "trait", "for", "in", "while",
                    "loop", "if", "else", "match", "return", "use", "mod", "crate", "self", "Self",
                    "true", "false", "where", "async", "await", "unsafe", "const", "static"]
        case .bash:
            return ["if", "then", "else", "elif", "fi", "for", "do", "done", "while", "case", "esac",
                    "function", "return", "local", "export", "set", "exit", "echo", "true", "false"]
        default:
            return ["if", "else", "for", "while", "return", "true", "false", "null", "let", "var", "func"]
        }
    }

    private static func typeSet(for lang: Language) -> Set<String> {
        switch lang {
        case .swift:
            return ["Int", "UInt", "Float", "Double", "Bool", "String", "Substring", "CGFloat", "CGRect",
                    "CGPoint", "CGSize", "SIMD2", "SIMD3", "SIMD4", "Array", "Dictionary", "Set", "Data", "URL"]
        case .cCppMetal:
            return ["float", "float2", "float3", "float4", "half", "half2", "half4", "int", "uint",
                    "uint2", "uint3", "uint4", "bool", "size_t", "texture2d", "sampler"]
        case .tsJs:
            return ["string", "number", "boolean", "void", "unknown", "never", "Promise", "Record", "Uint8Array"]
        case .rust:
            return ["usize", "isize", "u8", "u16", "u32", "u64", "i32", "i64", "f32", "f64", "bool",
                    "String", "Vec", "Option", "Result"]
        default:
            return []
        }
    }
}

// MARK: - Copy-and-Own Pure-Metal DiffViewerBlueprint

/// Production copy-and-own code diff viewer built on pure `ZeroKitCore`:
/// - Mode 5 GPU analytical cubic Bezier ribbons (`ctx.addBezierRibbon`) connecting split left/right hunks
/// - 120 Hz velocity-preserving `Spring1D` Split ↔ Unified morph with draggable Liquid Glass zipper handle
/// - Multi-language zero-regex syntax highlighting (`DiffSyntaxHighlighter`)
/// - Per-hunk Accept / Reject / Revert wired to `UndoStack` (`⌘Z` / `⇧⌘Z`)
/// - Multi-file tabs, tabular line numbers, `+N / -M` badges, keyboard hunk jump (`J`/`K`, `Space`), and `0 Hz` idle settle.
///
/// Copy into your project with `swift run zerokit add diff-viewer <DestDir>`.
public final class DiffViewerBlueprint {
    public enum HunkDecision: String, Equatable, Sendable {
        case pending
        case accepted
        case rejected
    }

    public struct DiffHunk: Equatable, Sendable {
        public let id: String
        public let title: String
        public let leftStartLine: Int
        public let rightStartLine: Int
        public let originalLeftLines: [String]
        public let rightLines: [String]
        public var decision: HunkDecision

        public var isChanged: Bool {
            originalLeftLines != rightLines
        }

        public var isActiveDiff: Bool {
            isChanged && decision == .pending
        }

        public var effectiveLeftLines: [String] {
            switch decision {
            case .accepted: return rightLines
            case .pending, .rejected: return originalLeftLines
            }
        }

        public init(
            id: String,
            title: String,
            leftStartLine: Int,
            rightStartLine: Int,
            leftLines: [String],
            rightLines: [String],
            decision: HunkDecision = .pending
        ) {
            self.id = id
            self.title = title
            self.leftStartLine = leftStartLine
            self.rightStartLine = rightStartLine
            self.originalLeftLines = leftLines
            self.rightLines = rightLines
            self.decision = decision
        }
    }

    public struct DiffFile: Equatable, Sendable {
        public let id: String
        public let path: String
        public let fileExtension: String
        public var hunks: [DiffHunk]

        public var additions: Int {
            hunks.filter(\.isChanged).reduce(0) { $0 + $1.rightLines.count }
        }

        public var deletions: Int {
            hunks.filter(\.isChanged).reduce(0) { $0 + $1.originalLeftLines.count }
        }

        public var pendingHunkCount: Int {
            hunks.filter(\.isActiveDiff).count
        }

        public init(id: String, path: String, fileExtension: String, hunks: [DiffHunk]) {
            self.id = id
            self.path = path
            self.fileExtension = fileExtension
            self.hunks = hunks
        }
    }

    public var files: [DiffFile]
    public var activeFileIndex: Int = 0
    public var focusedHunkIndex: Int = 0
    public var zipSpring = Spring1D.apple(response: 0.42, dampingFraction: 0.85, initial: 0) // 0 = Split, 1 = Unified
    public var scroll = ScrollAxisState()
    public var undoStack: UndoStack<[DiffFile]>

    private var isDraggingZipper = false
    private var dragStartX: Float = 0
    private var dragStartZipT: Float = 0
    private var stageRectPt: CGRect = .zero
    private var lastHandleRectPt: CGRect = .zero
    private var hunkTopOffsetsPt: [String: Float] = [:]

    public var activeFile: DiffFile {
        files[min(max(0, activeFileIndex), max(0, files.count - 1))]
    }

    public var isUnified: Bool { zipSpring.target > 0.5 }

    public init(files: [DiffFile]? = nil) {
        let resolved = files ?? Self.sampleFiles()
        self.files = resolved
        self.undoStack = UndoStack(initial: resolved)
    }

    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var active = false
        if reduceMotion {
            if abs(zipSpring.position - zipSpring.target) > 0.001 {
                zipSpring.snap(to: zipSpring.target)
                active = true
            }
        } else if zipSpring.step(dt: dt) {
            active = true
        }
        if scroll.step(dt: dt) { active = true }
        return active
    }

    public func toggleUnified() {
        zipSpring.animate(to: zipSpring.target > 0.5 ? 0.0 : 1.0)
    }

    public func setDecision(_ newDecision: HunkDecision, forHunkID hunkID: String) {
        guard activeFileIndex >= 0 && activeFileIndex < files.count else { return }
        guard let hIdx = files[activeFileIndex].hunks.firstIndex(where: { $0.id == hunkID }) else { return }
        let old = files[activeFileIndex].hunks[hIdx].decision
        guard old != newDecision else { return }
        files[activeFileIndex].hunks[hIdx].decision = newDecision
        undoStack.record(files, label: "\(newDecision.rawValue.capitalized) hunk \(hunkID)")
    }

    public func undo() -> Bool {
        guard let prev = undoStack.undo() else { return false }
        files = prev
        return true
    }

    public func redo() -> Bool {
        guard let next = undoStack.redo() else { return false }
        files = next
        return true
    }

    public func jumpHunk(delta: Int) {
        let changed = activeFile.hunks.filter(\.isChanged)
        guard !changed.isEmpty else { return }
        focusedHunkIndex = (focusedHunkIndex + delta % changed.count + changed.count) % changed.count
        let targetID = changed[focusedHunkIndex].id
        if let y = hunkTopOffsetsPt[targetID] {
            let maxOff = max(0, scroll.contentExtent - scroll.viewportExtent)
            scroll.offset = min(max(0, y - 24), maxOff)
        }
    }

    public func draw(
        into ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        focusedID: String?
    ) {
        let pal = ctx.palette
        let pad: CGFloat = 14
        let zipT = max(0, min(1, zipSpring.position))
        let file = activeFile
        let compact = rect.width < 680

        // 1. Top Toolbar: File Tabs + Mode / Undo / Reset controls
        let barRect = CGRect(x: rect.minX + pad, y: rect.minY + 8, width: max(200, rect.width - pad * 2), height: 38)
        ctx.addRect(barRect, radiusPt: ctx.themeRadius(10), fill: pal.surface, border: pal.border, borderWidthPt: 0.6, clipPt: rect, layer: .baseChrome)

        // Right-aligned toolbar actions
        var rightX = barRect.maxX - 8
        let resetW: CGFloat = 62
        let resetR = CGRect(x: rightX - resetW, y: barRect.minY + 6, width: resetW, height: 26)
        drawPillButton(ctx, id: "dv_reset", rect: resetR, label: "Reset", isActive: false, isHovered: hoveredID == "dv_reset", isFocused: focusedID == "dv_reset", clipPt: barRect)
        rightX = resetR.minX - 6

        let undoW: CGFloat = 58
        let undoR = CGRect(x: rightX - undoW, y: barRect.minY + 6, width: undoW, height: 26)
        drawPillButton(ctx, id: "dv_undo", rect: undoR, label: "Undo", isActive: false, isHovered: hoveredID == "dv_undo", isFocused: focusedID == "dv_undo", enabled: undoStack.canUndo, clipPt: barRect)
        rightX = undoR.minX - 6

        let modeW: CGFloat = compact ? 74 : 112
        let modeR = CGRect(x: rightX - modeW, y: barRect.minY + 6, width: modeW, height: 26)
        drawPillButton(ctx, id: "dv_toggle_mode", rect: modeR, label: isUnified ? "Split View" : "Unified", isActive: true, isHovered: hoveredID == "dv_toggle_mode", isFocused: focusedID == "dv_toggle_mode", clipPt: barRect)
        rightX = modeR.minX - 10

        // File selector pills on left
        var fx = barRect.minX + 8
        for (fi, f) in files.enumerated() {
            let label = compact ? (f.path.split(separator: "/").last.map(String.init) ?? f.path) : f.path
            let w = min(180, CGFloat(label.count) * 6.8 + 44)
            if fx + w > rightX { break }
            let pillR = CGRect(x: fx, y: barRect.minY + 6, width: w, height: 26)
            let isSel = (fi == activeFileIndex)
            let pid = "dv_file_\(fi)"
            let fill = isSel ? pal.surfaceElevated : (hoveredID == pid ? pal.surfaceSubtle : SIMD4<Float>(0, 0, 0, 0))
            ctx.addRect(pillR, radiusPt: ctx.themeRadius(7), fill: fill, border: isSel ? pal.borderStrong : .zero, borderWidthPt: 0.6, clipPt: barRect, layer: .baseChrome)
            ctx.drawText(label, xPt: Float(pillR.minX + 9), yPt: Float(pillR.minY + 6.5), role: isSel ? .semibold : .regular, sizePt: 11.5, color: isSel ? pal.textPrimary : pal.textSecondary, maxWidthPt: pillR.width - 40, clipPt: pillR, layer: .baseChrome)
            ctx.drawText("+\(f.additions)", xPt: Float(pillR.maxX - 30), yPt: Float(pillR.minY + 7), role: .monoMedium, sizePt: 10, color: pal.good, clipPt: pillR, layer: .baseChrome)
            ctx.registerHit(HitRegion(id: pid, rectPt: pillR, clipRectPt: barRect, zOrder: 40, role: .tab, label: "Diff file \(f.path)", isSelected: isSel, isFocused: focusedID == pid, cursor: .pointingHand))
            fx += w + 4
        }

        // 2. Main Diff Stage with Split <-> Unified Spring Morph + Mode 5 Bezier Ribbons
        let stage = CGRect(x: rect.minX + pad, y: barRect.maxY + 10, width: max(200, rect.width - pad * 2), height: max(180, rect.maxY - barRect.maxY - 22))
        stageRectPt = stage
        ctx.recordNamedRect("dv_stage", rectPt: stage)

        let maxGutter: CGFloat = compact ? 36 : 76
        let unifiedW = min(stage.width - 16, 1020)
        let unifiedX = stage.midX - unifiedW * 0.5

        let leftX: CGFloat
        let rightXPane: CGFloat
        let paneW: CGFloat
        if zipT < 0.65 {
            let phase = CGFloat(zipT / 0.65)
            let curGutter = maxGutter * (1.0 - phase)
            paneW = max(100, (stage.width - curGutter) * 0.5)
            leftX = stage.minX
            rightXPane = stage.minX + paneW + curGutter
        } else {
            let phase = CGFloat((zipT - 0.65) / 0.35)
            let midW = stage.width * 0.5
            paneW = midW + (unifiedW - midW) * phase
            leftX = stage.minX + (unifiedX - stage.minX) * phase
            rightXPane = (stage.minX + midW) + (unifiedX - (stage.minX + midW)) * phase
        }

        let leftPane = CGRect(x: leftX, y: stage.minY, width: paneW, height: stage.height)
        let rightPane = CGRect(x: rightXPane, y: stage.minY, width: paneW, height: stage.height)
        let ribbonW = max(0, rightPane.minX - leftPane.maxX)

        ctx.addRect(leftPane, radiusPt: ctx.themeRadius(12), fill: pal.surface, border: pal.borderStrong, borderWidthPt: 0.7, clipPt: stage, layer: .baseChrome)
        if zipT < 0.96 {
            ctx.addRect(rightPane, radiusPt: ctx.themeRadius(12), fill: pal.surface, border: pal.borderStrong, borderWidthPt: 0.7, opacity: 1.0 - zipT, clipPt: stage, layer: .baseChrome)
        }

        // Pane headers
        let headerH: CGFloat = 30
        ctx.drawText(
            zipT > 0.65 ? "Unified · \(file.path)  (+\(file.additions) / -\(file.deletions))" : "Before · \(file.path)",
            xPt: Float(leftPane.minX + 12),
            yPt: Float(leftPane.minY + 8),
            role: .semibold,
            sizePt: 11.5,
            color: pal.textSecondary,
            maxWidthPt: leftPane.width - 24,
            clipPt: leftPane,
            layer: .baseChrome
        )
        if zipT < 0.75 {
            ctx.drawText(
                "After · \(file.pendingHunkCount) pending",
                xPt: Float(rightPane.minX + 12),
                yPt: Float(rightPane.minY + 8),
                role: .semibold,
                sizePt: 11.5,
                color: file.pendingHunkCount == 0 ? pal.good : pal.accent,
                opacity: 1.0 - zipT * 1.3,
                maxWidthPt: rightPane.width - 24,
                clipPt: rightPane,
                layer: .baseChrome
            )
        }

        let codeClip = CGRect(x: stage.minX, y: stage.minY + headerH, width: stage.width, height: max(40, stage.height - headerH))
        let lineH: Float = 22
        let gutterNumW: CGFloat = 36
        let delBg = SIMD4<Float>(0.92, 0.24, 0.30, pal.isLight ? 0.13 : 0.20)
        let insBg = SIMD4<Float>(0.18, 0.78, 0.44, pal.isLight ? 0.13 : 0.20)
        let accBg = SIMD4<Float>(0.18, 0.78, 0.44, pal.isLight ? 0.08 : 0.11)
        let ribbonFill = SIMD4<Float>(0.20, 0.80, 0.52, pal.isLight ? 0.24 : 0.34)
        let ribbonRim = SIMD4<Float>(0.26, 0.88, 0.56, 0.85)

        var splitY: Float = 10
        var unifiedY: Float = 10
        hunkTopOffsetsPt.removeAll(keepingCapacity: true)

        for hunk in file.hunks {
            let activeDiff = hunk.isActiveDiff
            let leftLines = hunk.effectiveLeftLines
            let rightLines = hunk.rightLines
            let leftH = Float(leftLines.count) * lineH
            let rightH = Float(rightLines.count) * lineH

            let splitTop = splitY
            let unifiedDelTop = unifiedY
            let unifiedInsTop = activeDiff ? (unifiedY + leftH) : unifiedY

            let leftDrawY = splitTop + (unifiedDelTop - splitTop) * zipT
            let rightDrawY = splitTop + (unifiedInsTop - splitTop) * zipT
            hunkTopOffsetsPt[hunk.id] = leftDrawY

            // Mode-5 GPU Analytical Cubic Bezier Ribbon connecting Left -> Right hunk!
            if activeDiff && ribbonW > 2.0 {
                let ribbonBounds = CGRect(x: leftPane.maxX, y: codeClip.minY, width: ribbonW, height: codeClip.height)
                ctx.addBezierRibbon(
                    in: ribbonBounds,
                    leftY0Pt: Float(codeClip.minY) + leftDrawY - scroll.offset,
                    leftY1Pt: Float(codeClip.minY) + leftDrawY + leftH - scroll.offset,
                    rightY0Pt: Float(codeClip.minY) + rightDrawY - scroll.offset,
                    rightY1Pt: Float(codeClip.minY) + rightDrawY + rightH - scroll.offset,
                    fill: ribbonFill,
                    rim: ribbonRim,
                    opacity: max(0, 1.0 - zipT * 1.4),
                    clipPt: codeClip,
                    layer: .baseChrome
                )
            }

            // Left pane lines
            for (li, line) in leftLines.enumerated() {
                let y = Float(codeClip.minY) + leftDrawY + Float(li) * lineH - scroll.offset
                if y + lineH < Float(codeClip.minY) || y > Float(codeClip.maxY) { continue }
                let rowR = CGRect(x: leftPane.minX + 6, y: CGFloat(y), width: max(40, leftPane.width - 12), height: CGFloat(lineH - 1))
                if activeDiff {
                    ctx.addRect(rowR, radiusPt: 4, fill: delBg, clipPt: codeClip, layer: .baseChrome)
                } else if hunk.decision == .accepted {
                    ctx.addRect(rowR, radiusPt: 4, fill: accBg, clipPt: codeClip, layer: .baseChrome)
                }
                let lineNum = String(hunk.leftStartLine + li)
                ctx.drawText(lineNum, xPt: Float(rowR.minX + 6), yPt: y + 4, role: .mono, sizePt: 10.5, color: pal.textMuted, clipPt: codeClip, layer: .baseChrome)
                let marker = activeDiff ? "−" : (hunk.decision == .accepted ? "✓" : " ")
                let markerColor = activeDiff ? pal.danger : (hunk.decision == .accepted ? pal.good : pal.textMuted)
                ctx.drawText(marker, xPt: Float(rowR.minX + gutterNumW - 6), yPt: y + 4, role: .monoMedium, sizePt: 11, color: markerColor, clipPt: codeClip, layer: .baseChrome)
                drawHighlightedLine(ctx, line: line, ext: file.fileExtension, xPt: Float(rowR.minX + gutterNumW + 6), yPt: y + 4, maxWidthPt: max(20, rowR.width - gutterNumW - 14), opacity: 1.0, clipPt: codeClip)
            }

            // Right pane lines (fades out identical context in Unified mode, slides below deletions for insertions)
            let rightAlpha: Float = activeDiff ? 1.0 : (1.0 - zipT)
            if rightAlpha > 0.02 {
                for (ri, line) in rightLines.enumerated() {
                    let y = Float(codeClip.minY) + rightDrawY + Float(ri) * lineH - scroll.offset
                    if y + lineH < Float(codeClip.minY) || y > Float(codeClip.maxY) { continue }
                    let rowR = CGRect(x: rightPane.minX + 6, y: CGFloat(y), width: max(40, rightPane.width - 12), height: CGFloat(lineH - 1))
                    if activeDiff {
                        ctx.addRect(rowR, radiusPt: 4, fill: insBg, opacity: rightAlpha, clipPt: codeClip, layer: .baseChrome)
                    } else if hunk.decision == .accepted {
                        ctx.addRect(rowR, radiusPt: 4, fill: accBg, opacity: rightAlpha, clipPt: codeClip, layer: .baseChrome)
                    }
                    let lineNum = String(hunk.rightStartLine + ri)
                    ctx.drawText(lineNum, xPt: Float(rowR.minX + 6), yPt: y + 4, role: .mono, sizePt: 10.5, color: pal.textMuted, opacity: rightAlpha, clipPt: codeClip, layer: .baseChrome)
                    let marker = activeDiff ? "+" : " "
                    ctx.drawText(marker, xPt: Float(rowR.minX + gutterNumW - 6), yPt: y + 4, role: .monoMedium, sizePt: 11, color: activeDiff ? pal.good : pal.textMuted, opacity: rightAlpha, clipPt: codeClip, layer: .baseChrome)
                    let rightReserve: CGFloat = (activeDiff && ri == 0) ? 132 : 14
                    drawHighlightedLine(ctx, line: line, ext: file.fileExtension, xPt: Float(rowR.minX + gutterNumW + 6), yPt: y + 4, maxWidthPt: max(20, rowR.width - gutterNumW - rightReserve), opacity: rightAlpha, clipPt: codeClip)
                }

                // Inline Accept / Reject pills on the first line of each pending changed hunk
                if activeDiff {
                    let btnY = CGFloat(Float(codeClip.minY) + rightDrawY - scroll.offset + 1)
                    if btnY + 20 >= codeClip.minY && btnY <= codeClip.maxY {
                        let accR = CGRect(x: rightPane.maxX - 124, y: btnY, width: 58, height: 20)
                        let rejR = CGRect(x: rightPane.maxX - 62, y: btnY, width: 52, height: 20)
                        let accID = "dv_accept_\(hunk.id)"
                        let rejID = "dv_reject_\(hunk.id)"
                        drawInlineAction(ctx, id: accID, rect: accR, label: "Accept", fill: pal.good, isHovered: hoveredID == accID, isFocused: focusedID == accID, clipPt: codeClip)
                        drawInlineAction(ctx, id: rejID, rect: rejR, label: "Reject", fill: pal.danger, isHovered: hoveredID == rejID, isFocused: focusedID == rejID, clipPt: codeClip)
                    }
                }
            }

            let splitStep = max(leftH, rightH) + 12
            splitY += splitStep
            unifiedY += (activeDiff ? (leftH + rightH) : leftH) + 12
        }

        let totalContent = max(splitY, unifiedY) + 32
        scroll.updateExtents(content: totalContent, viewport: Float(codeClip.height))
        if totalContent > Float(codeClip.height) + 4 {
            ctx.scrollbar(
                id: "sb_diff_viewer",
                trackRect: CGRect(x: stage.maxX - 8, y: codeClip.minY + 4, width: 6, height: max(24, codeClip.height - 8)),
                contentExtent: totalContent,
                viewportExtent: Float(codeClip.height),
                scrollOffset: scroll.offset,
                isHovered: hoveredID == "sb_diff_viewer",
                layer: .overlay
            )
        }

        // Draggable Floating Liquid Glass Zipper Handle at the Split Seam
        let handleX = (leftPane.maxX + rightPane.minX) * 0.5
        let handleRect = CGRect(x: handleX - 20, y: stage.midY - 28, width: 40, height: 56)
        lastHandleRectPt = handleRect
        ctx.addSoftShadow(handleRect, radiusPt: 20, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, pal.isLight ? 0.14 : 0.34), occluderOpaque: true, layer: .glassChrome)
        ctx.addLiquidGlass(handleRect, radiusPt: 20, layer: .glassChrome)
        ctx.drawSymbol("chevron.left.and.chevron.right", centerXPt: Float(handleRect.midX), centerYPt: Float(handleRect.midY - 7), pointSize: 11.5, role: .bold, color: pal.accent, layer: .glassChrome)
        let pctLabel = "\(Int((zipT * 100).rounded()))%"
        let pctW = ctx.measureWidth(pctLabel, role: .monoMedium, sizePt: 9.5, applyTextScale: false)
        let pctY = ctx.centeredTextOriginY(text: pctLabel, centerYPt: handleRect.midY + 11, role: .monoMedium, sizePt: 9.5, applyTextScale: false)
        let gPrim = GlyphVibrancy.glassPrimary(isLightMode: ctx.palette.isLight)
        ctx.drawText(pctLabel, xPt: Float(handleRect.midX - pctW * 0.5), yPt: pctY, role: .monoMedium, sizePt: 9.5, color: gPrim.color, layer: .glassChrome, vibrancy: gPrim.vibrancy)
        ctx.registerHit(HitRegion(id: "dv_zipper_handle", rectPt: handleRect, clipRectPt: stage, zOrder: 70, role: .slider, label: "Split to Unified Diff Zipper", value: "\(Int((zipT * 100).rounded()))%", isFocused: focusedID == "dv_zipper_handle", cursor: .resizeLeftRight))
    }

    private func drawHighlightedLine(
        _ ctx: RenderContext,
        line: String,
        ext: String,
        xPt: Float,
        yPt: Float,
        maxWidthPt: CGFloat,
        opacity: Float,
        clipPt: CGRect
    ) {
        let spans = DiffSyntaxHighlighter.tokenize(line: line, fileExtension: ext)
        var cursorX = xPt
        let limitX = xPt + Float(maxWidthPt)
        for span in spans {
            if cursorX >= limitX { break }
            let col = DiffSyntaxHighlighter.color(for: span.kind, isLight: ctx.palette.isLight)
            let remain = CGFloat(limitX - cursorX)
            ctx.drawText(span.text, xPt: cursorX, yPt: yPt, role: .mono, sizePt: 11.5, color: col, opacity: opacity, maxWidthPt: remain, clipPt: clipPt, layer: .baseChrome)
            cursorX += Float(ctx.atlas.measureWidth(text: span.text, role: .mono, sizePt: 11.5))
        }
    }

    private func drawPillButton(
        _ ctx: RenderContext,
        id: String,
        rect: CGRect,
        label: String,
        isActive: Bool,
        isHovered: Bool,
        isFocused: Bool,
        enabled: Bool = true,
        clipPt: CGRect
    ) {
        ButtonAtom.draw(
            into: ctx,
            id: id,
            title: label,
            variant: isActive ? .primary : .secondary,
            cornerRadiusPt: 7,
            rectPt: rect,
            isHovered: isHovered,
            isPressed: ctx.pressedElementID == id,
            isFocused: isFocused,
            isSelected: isActive,
            isDisabled: !enabled,
            fontSizePt: 11.5,
            clipPt: clipPt,
            layer: .baseChrome,
            zOrder: 50
        )
    }

    private func drawInlineAction(
        _ ctx: RenderContext,
        id: String,
        rect: CGRect,
        label: String,
        fill: SIMD4<Float>,
        isHovered: Bool,
        isFocused: Bool,
        clipPt: CGRect
    ) {
        let alpha: Float = isHovered ? 0.96 : 0.84
        let bg = SIMD4<Float>(fill.x, fill.y, fill.z, alpha)
        let ink = Theme.filledForeground(on: fill, increaseContrast: ctx.increaseContrast)
        ctx.addRect(rect, radiusPt: 10, fill: bg, clipPt: clipPt, layer: .cardOverlays)
        let textW = min(rect.width - 10, ctx.measureWidth(label, role: .semibold, sizePt: 10, applyTextScale: false))
        let textX = Float(rect.midX - textW * 0.5)
        let textY = ctx.centeredTextOriginY(text: label, centerYPt: rect.midY, role: .semibold, sizePt: 10, applyTextScale: false)
        ctx.drawText(label, xPt: textX, yPt: textY, role: .semibold, sizePt: 10, color: ink, maxWidthPt: max(8, rect.width - 10), clipPt: rect, layer: .cardOverlays)
        ctx.registerHit(HitRegion(id: id, rectPt: rect, clipRectPt: clipPt, zOrder: 60, role: .button, label: label, isFocused: isFocused, cursor: .pointingHand))
    }

    // MARK: - Interaction Handlers

    public func handleAction(id: String) -> Bool {
        if id == "dv_toggle_mode" || id == "dv_zipper_handle" {
            toggleUnified()
            return true
        }
        if id == "dv_undo" {
            return undo()
        }
        if id == "dv_reset" {
            for fi in files.indices {
                for hi in files[fi].hunks.indices {
                    files[fi].hunks[hi].decision = .pending
                }
            }
            undoStack = UndoStack(initial: files)
            return true
        }
        if id.hasPrefix("dv_file_"), let idx = Int(id.dropFirst("dv_file_".count)), idx >= 0, idx < files.count {
            activeFileIndex = idx
            focusedHunkIndex = 0
            scroll.offset = 0
            return true
        }
        if id.hasPrefix("dv_accept_") {
            setDecision(.accepted, forHunkID: String(id.dropFirst("dv_accept_".count)))
            return true
        }
        if id.hasPrefix("dv_reject_") {
            setDecision(.rejected, forHunkID: String(id.dropFirst("dv_reject_".count)))
            return true
        }
        return false
    }

    public func handlePointerDown(pointPt: CGPoint) -> Bool {
        guard stageRectPt.contains(pointPt) else { return false }
        if lastHandleRectPt.insetBy(dx: -14, dy: -14).contains(pointPt) {
            isDraggingZipper = true
            dragStartX = Float(pointPt.x)
            dragStartZipT = zipSpring.position
            return true
        }
        return false
    }

    public func handlePointerDrag(pointPt: CGPoint) -> Bool {
        guard isDraggingZipper else { return false }
        let span = max(120.0, Float(stageRectPt.width * 0.28))
        let delta = Float(pointPt.x) - dragStartX
        zipSpring.snap(to: max(0, min(1, dragStartZipT + delta / span)))
        return true
    }

    public func handlePointerUp() -> Bool {
        guard isDraggingZipper else { return false }
        isDraggingZipper = false
        zipSpring.animate(to: zipSpring.position > 0.45 ? 1.0 : 0.0)
        return true
    }

    public func handleScroll(deltaYPt: Float, isMomentum: Bool = false) {
        if !isMomentum {
            scroll.applyDirectDelta(-deltaYPt, allowOverscroll: false)
        }
    }

    public func handleKeyDown(keyCode: UInt16, characters: String?, command: Bool, shift: Bool) -> Bool {
        if command, let c = characters?.lowercased(), c == "z" {
            return shift ? redo() : undo()
        }
        if keyCode == 49 { // Space
            toggleUnified()
            return true
        }
        if let c = characters?.lowercased() {
            if c == "j" { jumpHunk(delta: 1); return true }
            if c == "k" { jumpHunk(delta: -1); return true }
        }
        return false
    }

    // MARK: - Sample Files

    public static func sampleFiles() -> [DiffFile] {
        [
            DiffFile(
                id: "compositor",
                path: "Compositor.swift",
                fileExtension: "swift",
                hunks: [
                    DiffHunk(
                        id: "c_0",
                        title: "Context: Target Allocation",
                        leftStartLine: 410,
                        rightStartLine: 410,
                        leftLines: [
                            "public final class Compositor {",
                            "    private var sceneTex: MTLTexture?"
                        ],
                        rightLines: [
                            "public final class Compositor {",
                            "    private var sceneTex: MTLTexture?"
                        ]
                    ),
                    DiffHunk(
                        id: "c_1",
                        title: "Hunk 1 · Bucket-Safe UV Clamping",
                        leftStartLine: 418,
                        rightStartLine: 418,
                        leftLines: [
                            "    // Raw 1.0 UV samples stale padding beyond viewportPx",
                            "    let uvMax = SIMD2<Float>(1.0, 1.0)",
                            "    encoder.setFragmentBytes(&uvMax, length: 8, index: 2)"
                        ],
                        rightLines: [
                            "    // Clamp sampling to active viewport inside 256px bucket",
                            "    let validMaxUV = (min(texSize, viewportPx) - 1.0) / texSize",
                            "    let ctx = CompositorExtensionContext(validMaxUV: validMaxUV)",
                            "    encoder.setFragmentBytes(&validMaxUV, length: 8, index: 2)"
                        ]
                    ),
                    DiffHunk(
                        id: "c_2",
                        title: "Context: Pass 1 Blur",
                        leftStartLine: 432,
                        rightStartLine: 433,
                        leftLines: [
                            "    // 6-mip Dual-Kawase blur pyramid",
                            "    encodeBlurPyramid(commandBuffer: cmdBuf, source: sceneTex)"
                        ],
                        rightLines: [
                            "    // 6-mip Dual-Kawase blur pyramid",
                            "    encodeBlurPyramid(commandBuffer: cmdBuf, source: sceneTex)"
                        ]
                    ),
                    DiffHunk(
                        id: "c_3",
                        title: "Hunk 2 · 0 Hz Idle Suspend",
                        leftStartLine: 451,
                        rightStartLine: 452,
                        leftLines: [
                            "    // Continuous 60 Hz polling wastes GPU power",
                            "    displayLink.isPaused = false"
                        ],
                        rightLines: [
                            "    // Suspend display link cleanly after animations settle",
                            "    if !needsFrame && idleSeconds >= 1.2 {",
                            "        displayLink.isPaused = true",
                            "    }"
                        ]
                    )
                ]
            ),
            DiffFile(
                id: "shaders",
                path: "ZeroKitShaders.metal",
                fileExtension: "metal",
                hunks: [
                    DiffHunk(
                        id: "m_0",
                        title: "Context: Vertex Output",
                        leftStartLine: 112,
                        rightStartLine: 112,
                        leftLines: [
                            "struct CardVertexOut {",
                            "    float4 position [[position]];",
                            "    float2 uv;"
                        ],
                        rightLines: [
                            "struct CardVertexOut {",
                            "    float4 position [[position]];",
                            "    float2 uv;"
                        ]
                    ),
                    DiffHunk(
                        id: "m_1",
                        title: "Hunk 1 · Dual-Layer Shadow + TPDF Dither",
                        leftStartLine: 128,
                        rightStartLine: 128,
                        leftLines: [
                            "    float shadow = exp(-dist * dist / (2.0 * sigma * sigma));",
                            "    return float4(col.rgb, col.a * shadow);"
                        ],
                        rightLines: [
                            "    float contact = exp(-dist * dist / (2.0 * tightSigma * tightSigma));",
                            "    float ambient = exp(-dist * dist / (2.0 * wideSigma * wideSigma));",
                            "    float dither = (tpdfNoise(in.position.xy) - 0.5) / 255.0;",
                            "    return float4(col.rgb + dither, col.a * (0.45 * contact + 0.55 * ambient));"
                        ]
                    )
                ]
            ),
            DiffFile(
                id: "stream",
                path: "stream-client.ts",
                fileExtension: "ts",
                hunks: [
                    DiffHunk(
                        id: "t_0",
                        title: "Context: Token Reader",
                        leftStartLine: 24,
                        rightStartLine: 24,
                        leftLines: [
                            "export async function consumeTokens(stream: ReadableStream<Uint8Array>) {",
                            "  const decoder = new TextDecoder();"
                        ],
                        rightLines: [
                            "export async function consumeTokens(stream: ReadableStream<Uint8Array>) {",
                            "  const decoder = new TextDecoder();"
                        ]
                    ),
                    DiffHunk(
                        id: "t_1",
                        title: "Hunk 1 · Stable Prefix Split",
                        leftStartLine: 30,
                        rightStartLine: 30,
                        leftLines: [
                            "  buffer += decoder.decode(chunk, { stream: true });",
                            "  renderFullMarkdown(buffer); // O(N) per token"
                        ],
                        rightLines: [
                            "  buffer += decoder.decode(chunk, { stream: true });",
                            "  const splitAt = findStableSplitUTF8(buffer, committedOffset);",
                            "  committedOffset = splitAt;",
                            "  renderIncrementalTail(buffer.slice(splitAt)); // O(tail)"
                        ]
                    )
                ]
            )
        ]
    }
}
