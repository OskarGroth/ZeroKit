import CoreGraphics
import Foundation
import simd

public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let shift   = KeyModifiers(rawValue: 1 << 0)
    public static let control = KeyModifiers(rawValue: 1 << 1)
    public static let option  = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)
}

public struct KeyEvent: Equatable, Sendable {
    public let keyCode: UInt16
    public let characters: String
    public let charactersIgnoringModifiers: String
    public let modifiers: KeyModifiers
    public let isRepeat: Bool

    public init(
        keyCode: UInt16,
        characters: String = "",
        charactersIgnoringModifiers: String = "",
        modifiers: KeyModifiers = [],
        isRepeat: Bool = false
    ) {
        self.keyCode = keyCode
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }
}

public enum TextEditorCommand: Equatable, Sendable {
    case moveLeft, moveRight, moveUp, moveDown
    case moveLeftAndModifySelection, moveRightAndModifySelection
    case moveUpAndModifySelection, moveDownAndModifySelection
    case moveWordLeft, moveWordRight
    case moveWordLeftAndModifySelection, moveWordRightAndModifySelection
    case moveToBeginningOfLine, moveToEndOfLine
    case moveToBeginningOfLineAndModifySelection, moveToEndOfLineAndModifySelection
    case moveToBeginningOfDocument, moveToEndOfDocument
    case moveToBeginningOfDocumentAndModifySelection, moveToEndOfDocumentAndModifySelection
    case deleteBackward, deleteForward
    case deleteWordBackward, deleteWordForward
    case deleteToBeginningOfLine, deleteToEndOfLine, deleteToEndOfParagraph
    case yank, transpose
    case selectAll, insertNewline, insertTab
    case pageUp, pageDown
    case undo, redo
}

public struct MarkedClauseSpan: Equatable, Sendable {
    public let relativeUTF16Range: Range<Int>
    public let isActive: Bool

    public init(relativeUTF16Range: Range<Int>, isActive: Bool) {
        self.relativeUTF16Range = relativeUTF16Range
        self.isActive = isActive
    }
}

public struct TextEditorVisualLine: Equatable, Sendable {
    public let text: String
    public let utf16Range: Range<Int>
    public let yPt: Float
    public let heightPt: Float
}

public struct TextEditorLayout: Equatable, Sendable {
    public let sourceText: String
    public let maxWidthPt: Float
    public let role: FontRole
    public let fontSizePt: CGFloat
    public let lineHeightPt: Float
    public let lines: [TextEditorVisualLine]
    public let totalHeightPt: Float

    public static func empty(role: FontRole = .regular, fontSizePt: CGFloat = 13, lineHeightPt: Float = 16) -> TextEditorLayout {
        TextEditorLayout(
            sourceText: "",
            maxWidthPt: 0,
            role: role,
            fontSizePt: fontSizePt,
            lineHeightPt: lineHeightPt,
            lines: [TextEditorVisualLine(text: "", utf16Range: 0..<0, yPt: 0, heightPt: lineHeightPt)],
            totalHeightPt: lineHeightPt
        )
    }

    public static func compute(
        text: String,
        atlas: GlyphAtlas,
        role: FontRole,
        fontSizePt: CGFloat,
        lineHeightPt: Float,
        maxWidthPt: Float,
        multiline: Bool = true
    ) -> TextEditorLayout {
        let safeW = max(24, maxWidthPt)
        if !multiline {
            let len = (text as NSString).length
            let line = TextEditorVisualLine(text: text, utf16Range: 0..<len, yPt: 0, heightPt: lineHeightPt)
            return TextEditorLayout(
                sourceText: text,
                maxWidthPt: safeW,
                role: role,
                fontSizePt: fontSizePt,
                lineHeightPt: lineHeightPt,
                lines: [line],
                totalHeightPt: lineHeightPt
            )
        }

        let ns = text as NSString
        let totalLen = ns.length
        var lines: [TextEditorVisualLine] = []
        var y: Float = 0
        var paraStart = 0

        while paraStart <= totalLen {
            let nlRange = ns.range(of: "\n", options: [], range: NSRange(location: paraStart, length: totalLen - paraStart))
            let paraEnd = (nlRange.location == NSNotFound) ? totalLen : nlRange.location
            let paraText = ns.substring(with: NSRange(location: paraStart, length: paraEnd - paraStart))

            if paraText.isEmpty {
                lines.append(TextEditorVisualLine(text: "", utf16Range: paraStart..<paraStart, yPt: y, heightPt: lineHeightPt))
                y += lineHeightPt
            } else {
                // Exact CoreText CTTypesetter UTF-16 ranges — immune to multi-space or tab drift
                let wrapped = atlas.wrapParagraphRanges(paraText: paraText, role: role, sizePt: fontSizePt, maxWidthPt: CGFloat(safeW))
                for w in wrapped {
                    let absRange = (paraStart + w.localUTF16Range.lowerBound)..<(paraStart + w.localUTF16Range.upperBound)
                    lines.append(TextEditorVisualLine(text: w.text, utf16Range: absRange, yPt: y, heightPt: lineHeightPt))
                    y += lineHeightPt
                }
            }

            if nlRange.location == NSNotFound { break }
            paraStart = nlRange.location + 1
        }

        if lines.isEmpty {
            lines.append(TextEditorVisualLine(text: "", utf16Range: 0..<0, yPt: 0, heightPt: lineHeightPt))
            y = lineHeightPt
        }

        return TextEditorLayout(
            sourceText: text,
            maxWidthPt: safeW,
            role: role,
            fontSizePt: fontSizePt,
            lineHeightPt: lineHeightPt,
            lines: lines,
            totalHeightPt: y
        )
    }

    public func lineIndex(forUTF16 offset: Int) -> Int {
        for (i, line) in lines.enumerated() {
            if offset >= line.utf16Range.lowerBound && offset <= line.utf16Range.upperBound {
                // Prefer next line if this is an exact boundary and next starts here
                if offset == line.utf16Range.upperBound && i + 1 < lines.count && lines[i + 1].utf16Range.lowerBound == offset {
                    return i + 1
                }
                return i
            }
        }
        return max(0, lines.count - 1)
    }

    public func caretPoint(forUTF16 offset: Int, atlas: GlyphAtlas) -> (xPt: Float, yPt: Float, lineIndex: Int) {
        let idx = lineIndex(forUTF16: offset)
        let line = lines[idx]
        let local = max(0, min((line.text as NSString).length, offset - line.utf16Range.lowerBound))
        let x = Float(atlas.xOffset(in: line.text, utf16Index: local, role: role, sizePt: fontSizePt))
        return (x, line.yPt, idx)
    }

    public func utf16Offset(atLocalPoint pt: CGPoint, atlas: GlyphAtlas) -> Int {
        guard !lines.isEmpty else { return 0 }
        let idx = max(0, min(lines.count - 1, Int(floorf(Float(pt.y) / max(1, lineHeightPt)))))
        let line = lines[idx]
        let local = atlas.characterIndex(in: line.text, atXPt: pt.x, role: role, sizePt: fontSizePt)
        return line.utf16Range.lowerBound + local
    }
}

/// Pure AppKit-free UTF-16/grapheme-safe text editor engine supporting macOS `NSTextInputClient` IME,
/// multi-clause CJK underlines, dead-key cancel restoration, coalesced undo/redo, Emacs kill-ring (`⌃K`/`⌃Y`),
/// anchor-preserving word/line selection, and scrollable multiline viewports.
public struct TextEditorState: Equatable, Sendable {
    private struct Snapshot: Equatable, Sendable {
        let text: String
        let selectionUTF16: Range<Int>
        let anchorUTF16: Int
    }

    public private(set) var text: String
    public private(set) var selectionUTF16: Range<Int>
    public private(set) var selectionAnchorUTF16: Int
    public private(set) var markedRangeUTF16: Range<Int>?
    public private(set) var markedSelectedRangeUTF16: Range<Int> = 0..<0
    public private(set) var markedClauses: [MarkedClauseSpan] = []
    public var preferredCaretXPt: Float?
    public var scrollX: Float = 0
    public var scrollY: Float = 0
    public var lastEditWallTime: TimeInterval

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var lastCoalescedInsertTime: TimeInterval? = nil
    private var preCompositionText: String?
    private var preCompositionSelection: Range<Int>?
    private var preCompositionRedoStack: [Snapshot]?
    private var killBuffer: String = ""

    public var utf16Length: Int { (text as NSString).length }
    public var caretUTF16: Int {
        selectionAnchorUTF16 == selectionUTF16.lowerBound ? selectionUTF16.upperBound : selectionUTF16.lowerBound
    }
    public var hasMarkedText: Bool { markedRangeUTF16 != nil }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public init(text: String = "", now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        self.text = text
        let len = (text as NSString).length
        self.selectionUTF16 = len..<len
        self.selectionAnchorUTF16 = len
        self.lastEditWallTime = now
    }

    public mutating func setText(_ newText: String, selectAll: Bool = false, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        text = newText
        let len = (newText as NSString).length
        selectionUTF16 = selectAll ? 0..<len : len..<len
        selectionAnchorUTF16 = selectAll ? 0 : len
        markedRangeUTF16 = nil
        markedClauses = []
        preCompositionText = nil
        preCompositionSelection = nil
        preCompositionRedoStack = nil
        undoStack.removeAll()
        redoStack.removeAll()
        lastCoalescedInsertTime = nil
        lastEditWallTime = now
    }

    public var selectedText: String {
        guard !selectionUTF16.isEmpty else { return "" }
        let ns = text as NSString
        let lo = max(0, min(ns.length, selectionUTF16.lowerBound))
        let hi = max(lo, min(ns.length, selectionUTF16.upperBound))
        return ns.substring(with: NSRange(location: lo, length: hi - lo))
    }

    public func substring(inUTF16Range range: Range<Int>) -> String {
        let ns = text as NSString
        let lo = max(0, min(ns.length, range.lowerBound))
        let hi = max(lo, min(ns.length, range.upperBound))
        return ns.substring(with: NSRange(location: lo, length: hi - lo))
    }

    /// Strips any `\r\n`, `\n`, or `\r` newline scalars in-place (replacing each break with `" "`)
    /// while preserving `undoStack`, `redoStack`, and the remapped selection / caret / anchor offsets.
    public mutating func normalizeSingleLinePreservingUndo() {
        guard text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) else { return }
        func mapOffset(_ rawUTF16: Int) -> Int {
            let prefix = substring(inUTF16Range: 0..<max(0, min(utf16Length, rawUTF16)))
            let cleaned = prefix
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
            return (cleaned as NSString).length
        }
        let newLo = mapOffset(selectionUTF16.lowerBound)
        let newHi = mapOffset(selectionUTF16.upperBound)
        let newAnchor = mapOffset(selectionAnchorUTF16)
        let newMarked: Range<Int>? = markedRangeUTF16.map { mr in
            let mLo = mapOffset(mr.lowerBound)
            let mHi = mapOffset(mr.upperBound)
            return min(mLo, mHi)..<max(mLo, mHi)
        }
        text = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        let len = utf16Length
        let lo = max(0, min(len, min(newLo, newHi)))
        let hi = max(lo, min(len, max(newLo, newHi)))
        selectionUTF16 = lo..<hi
        selectionAnchorUTF16 = max(lo, min(hi, newAnchor))
        if let nm = newMarked {
            let mLo = max(0, min(len, nm.lowerBound))
            let mHi = max(mLo, min(len, nm.upperBound))
            markedRangeUTF16 = (mHi > mLo) ? (mLo..<mHi) : nil
        }
        // Also normalize any stored undo/redo snapshots so undoing never reintroduces raw newlines.
        for i in undoStack.indices where undoStack[i].text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
            let cleanSnap = undoStack[i].text
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
            let sLen = (cleanSnap as NSString).length
            let sLo = max(0, min(sLen, undoStack[i].selectionUTF16.lowerBound))
            let sHi = max(sLo, min(sLen, undoStack[i].selectionUTF16.upperBound))
            let sAnchor = max(sLo, min(sHi, undoStack[i].anchorUTF16))
            undoStack[i] = Snapshot(text: cleanSnap, selectionUTF16: sLo..<sHi, anchorUTF16: sAnchor)
        }
        for i in redoStack.indices where redoStack[i].text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
            let cleanSnap = redoStack[i].text
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
            let sLen = (cleanSnap as NSString).length
            let sLo = max(0, min(sLen, redoStack[i].selectionUTF16.lowerBound))
            let sHi = max(sLo, min(sLen, redoStack[i].selectionUTF16.upperBound))
            let sAnchor = max(sLo, min(sHi, redoStack[i].anchorUTF16))
            redoStack[i] = Snapshot(text: cleanSnap, selectionUTF16: sLo..<sHi, anchorUTF16: sAnchor)
        }
    }

    // MARK: - Grapheme-Safe Navigation Helpers

    private func clampGrapheme(_ utf16Offset: Int) -> Int {
        let ns = text as NSString
        let clamped = max(0, min(ns.length, utf16Offset))
        if clamped == 0 || clamped == ns.length { return clamped }
        let r = ns.rangeOfComposedCharacterSequence(at: clamped)
        if clamped > r.location && clamped < r.location + r.length {
            return r.location
        }
        return clamped
    }

    private func prevGrapheme(from offset: Int) -> Int {
        guard offset > 0 else { return 0 }
        let ns = text as NSString
        let clamped = min(ns.length, offset)
        let r = ns.rangeOfComposedCharacterSequence(at: clamped - 1)
        return r.location
    }

    private func nextGrapheme(from offset: Int) -> Int {
        let ns = text as NSString
        guard offset < ns.length else { return ns.length }
        let r = ns.rangeOfComposedCharacterSequence(at: max(0, offset))
        return min(ns.length, r.location + max(1, r.length))
    }

    private func containsNonLatinScript(_ str: String) -> Bool {
        for scalar in str.unicodeScalars {
            let v = scalar.value
            // CJK Unified Ideographs, Hiragana, Katakana, Hangul, Thai, Arabic, Hebrew, Devanagari
            if (v >= 0x0590 && v <= 0x0EFF) || (v >= 0x3000 && v <= 0x9FFF) || (v >= 0xAC00 && v <= 0xD7AF) {
                return true
            }
        }
        return false
    }

    private func tokenizerWordRanges() -> [Range<Int>] {
        let cfStr = text as CFString
        let fullRange = CFRange(location: 0, length: CFStringGetLength(cfStr))
        guard fullRange.length > 0,
              let tok = CFStringTokenizerCreate(kCFAllocatorDefault, cfStr, fullRange, kCFStringTokenizerUnitWordBoundary, Locale.current as CFLocale) else {
            return []
        }
        var ranges: [Range<Int>] = []
        var tokenType = CFStringTokenizerAdvanceToNextToken(tok)
        while tokenType != [] {
            let r = CFStringTokenizerGetCurrentTokenRange(tok)
            if r.location != kCFNotFound && r.length > 0 {
                ranges.append(r.location..<(r.location + r.length))
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tok)
        }
        return ranges
    }

    private func wordStart(before offset: Int) -> Int {
        let ns = text as NSString
        var i = max(0, min(ns.length, offset))
        guard i > 0 else { return 0 }
        if containsNonLatinScript(text) {
            let ws = CharacterSet.whitespacesAndNewlines
            let ranges = tokenizerWordRanges()
            for r in ranges.reversed() where r.lowerBound < i {
                let s = ns.substring(with: NSRange(location: r.lowerBound, length: r.count))
                if s.unicodeScalars.allSatisfy({ ws.contains($0) }) { continue }
                return r.lowerBound
            }
            return 0
        }
        let ws = CharacterSet.whitespacesAndNewlines
        let word = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        while i > 0 {
            let p = prevGrapheme(from: i)
            let s = ns.substring(with: NSRange(location: p, length: i - p))
            if s.unicodeScalars.allSatisfy({ ws.contains($0) }) { i = p } else { break }
        }
        guard i > 0 else { return 0 }
        let firstP = prevGrapheme(from: i)
        let firstS = ns.substring(with: NSRange(location: firstP, length: i - firstP))
        let isWord = firstS.unicodeScalars.contains { word.contains($0) }
        while i > 0 {
            let p = prevGrapheme(from: i)
            let s = ns.substring(with: NSRange(location: p, length: i - p))
            let match = isWord ? s.unicodeScalars.contains { word.contains($0) }
                               : (!s.unicodeScalars.allSatisfy { ws.contains($0) } && !s.unicodeScalars.contains { word.contains($0) })
            if match { i = p } else { break }
        }
        return i
    }

    private func wordEnd(after offset: Int) -> Int {
        let ns = text as NSString
        var i = max(0, min(ns.length, offset))
        guard i < ns.length else { return ns.length }
        if containsNonLatinScript(text) {
            let ws = CharacterSet.whitespacesAndNewlines
            let ranges = tokenizerWordRanges()
            for r in ranges where r.upperBound > i {
                let s = ns.substring(with: NSRange(location: r.lowerBound, length: r.count))
                if s.unicodeScalars.allSatisfy({ ws.contains($0) }) { continue }
                return r.upperBound
            }
            return ns.length
        }
        let ws = CharacterSet.whitespacesAndNewlines
        let word = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        while i < ns.length {
            let n = nextGrapheme(from: i)
            let s = ns.substring(with: NSRange(location: i, length: n - i))
            if s.unicodeScalars.allSatisfy({ ws.contains($0) }) { i = n } else { break }
        }
        guard i < ns.length else { return ns.length }
        let firstN = nextGrapheme(from: i)
        let firstS = ns.substring(with: NSRange(location: i, length: firstN - i))
        let isWord = firstS.unicodeScalars.contains { word.contains($0) }
        while i < ns.length {
            let n = nextGrapheme(from: i)
            let s = ns.substring(with: NSRange(location: i, length: n - i))
            let match = isWord ? s.unicodeScalars.contains { word.contains($0) }
                               : (!s.unicodeScalars.allSatisfy { ws.contains($0) } && !s.unicodeScalars.contains { word.contains($0) })
            if match { i = n } else { break }
        }
        return i
    }

    // MARK: - Undo / Redo

    private mutating func pushUndoSnapshot(coalesce: Bool, now: TimeInterval) {
        if coalesce, !undoStack.isEmpty, let lastT = lastCoalescedInsertTime, (now - lastT) < 0.75 {
            lastCoalescedInsertTime = now
            return
        }
        let snap = Snapshot(text: text, selectionUTF16: selectionUTF16, anchorUTF16: selectionAnchorUTF16)
        if undoStack.last != snap {
            undoStack.append(snap)
            if undoStack.count > 128 { undoStack.removeFirst() }
        }
        redoStack.removeAll()
        lastCoalescedInsertTime = coalesce ? now : nil
    }

    public mutating func undo(now: TimeInterval = Date().timeIntervalSinceReferenceDate) -> Bool {
        unmarkText()
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(Snapshot(text: text, selectionUTF16: selectionUTF16, anchorUTF16: selectionAnchorUTF16))
        text = prev.text
        selectionUTF16 = prev.selectionUTF16
        selectionAnchorUTF16 = prev.anchorUTF16
        preferredCaretXPt = nil
        lastCoalescedInsertTime = nil
        lastEditWallTime = now
        return true
    }

    public mutating func redo(now: TimeInterval = Date().timeIntervalSinceReferenceDate) -> Bool {
        unmarkText()
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(Snapshot(text: text, selectionUTF16: selectionUTF16, anchorUTF16: selectionAnchorUTF16))
        text = next.text
        selectionUTF16 = next.selectionUTF16
        selectionAnchorUTF16 = next.anchorUTF16
        preferredCaretXPt = nil
        lastCoalescedInsertTime = nil
        lastEditWallTime = now
        return true
    }

    // MARK: - IME & Text Mutation (`NSTextInputClient` Semantics)

    public mutating func insertText(
        _ string: String,
        replacementRangeUTF16: Range<Int>? = nil,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) {
        let targetRange: Range<Int>
        if let rr = replacementRangeUTF16 {
            let len = utf16Length
            let lo = max(0, min(len, rr.lowerBound))
            let hi = max(lo, min(len, rr.upperBound))
            targetRange = lo..<hi
        } else if let mr = markedRangeUTF16 {
            targetRange = mr
        } else {
            targetRange = selectionUTF16
        }

        // When committing an active IME composition (`markedRangeUTF16 != nil`), `setMarkedText` already pushed
        // the exact pre-composition snapshot, so skip pushing a duplicate snapshot of the provisional marked string.
        if markedRangeUTF16 == nil {
            let coalesce = (targetRange.isEmpty && string.count == 1 && string != "\n")
            pushUndoSnapshot(coalesce: coalesce, now: now)
        }

        let ns = text as NSString
        text = ns.replacingCharacters(
            in: NSRange(location: targetRange.lowerBound, length: targetRange.count),
            with: string
        )
        let newPos = targetRange.lowerBound + (string as NSString).length
        selectionUTF16 = newPos..<newPos
        selectionAnchorUTF16 = newPos
        markedRangeUTF16 = nil
        markedSelectedRangeUTF16 = 0..<0
        markedClauses = []
        preCompositionText = nil
        preCompositionSelection = nil
        preCompositionRedoStack = nil
        preferredCaretXPt = nil
        lastEditWallTime = now
    }

    public mutating func setMarkedText(
        _ string: String,
        selectedRangeRelative: Range<Int>,
        replacementRangeUTF16: Range<Int>? = nil,
        clauses: [MarkedClauseSpan] = [],
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) {
        if markedRangeUTF16 == nil {
            preCompositionText = text
            preCompositionSelection = selectionUTF16
            preCompositionRedoStack = redoStack
            pushUndoSnapshot(coalesce: false, now: now)
        }

        let targetRange: Range<Int>
        if let rr = replacementRangeUTF16 {
            let len = utf16Length
            let lo = max(0, min(len, rr.lowerBound))
            let hi = max(lo, min(len, rr.upperBound))
            targetRange = lo..<hi
        } else if let mr = markedRangeUTF16 {
            targetRange = mr
        } else {
            targetRange = selectionUTF16
        }

        if string.isEmpty {
            // Cancel composition safely: restore pre-composition text without leaving a spurious undo entry
            if let saved = preCompositionText, let savedSel = preCompositionSelection {
                text = saved
                selectionUTF16 = savedSel
                selectionAnchorUTF16 = savedSel.lowerBound
                if let last = undoStack.last, last.text == saved && last.selectionUTF16 == savedSel {
                    undoStack.removeLast()
                }
                if let savedRedo = preCompositionRedoStack {
                    redoStack = savedRedo
                }
            } else {
                let ns = text as NSString
                text = ns.replacingCharacters(in: NSRange(location: targetRange.lowerBound, length: targetRange.count), with: "")
                selectionUTF16 = targetRange.lowerBound..<targetRange.lowerBound
                selectionAnchorUTF16 = targetRange.lowerBound
            }
            markedRangeUTF16 = nil
            markedSelectedRangeUTF16 = 0..<0
            markedClauses = []
            preCompositionText = nil
            preCompositionSelection = nil
            preCompositionRedoStack = nil
            lastEditWallTime = now
            return
        }

        let ns = text as NSString
        text = ns.replacingCharacters(in: NSRange(location: targetRange.lowerBound, length: targetRange.count), with: string)
        let strLen = (string as NSString).length
        let mrStart = targetRange.lowerBound
        let mrEnd = mrStart + strLen
        markedRangeUTF16 = mrStart..<mrEnd
        let relLo = max(0, min(strLen, selectedRangeRelative.lowerBound))
        let relHi = max(relLo, min(strLen, selectedRangeRelative.upperBound))
        markedSelectedRangeUTF16 = relLo..<relHi
        markedClauses = clauses
        selectionUTF16 = (mrStart + relLo)..<(mrStart + relHi)
        selectionAnchorUTF16 = mrStart + relLo
        preferredCaretXPt = nil
        lastEditWallTime = now
    }

    public mutating func unmarkText() {
        markedRangeUTF16 = nil
        markedSelectedRangeUTF16 = 0..<0
        markedClauses = []
        preCompositionText = nil
        preCompositionSelection = nil
        preCompositionRedoStack = nil
    }

    public mutating func setSelection(utf16Range: Range<Int>, anchor: Int? = nil, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        let lo = clampGrapheme(utf16Range.lowerBound)
        let hi = clampGrapheme(max(lo, utf16Range.upperBound))
        selectionUTF16 = lo..<hi
        selectionAnchorUTF16 = clampGrapheme(anchor ?? lo)
        preferredCaretXPt = nil
        lastCoalescedInsertTime = nil
        lastEditWallTime = now
    }

    public mutating func selectWord(atUTF16 offset: Int, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        let lo = wordStart(before: nextGrapheme(from: offset))
        let hi = wordEnd(after: lo)
        setSelection(utf16Range: lo..<hi, anchor: lo, now: now)
    }

    public mutating func selectLine(atUTF16 offset: Int, layout: TextEditorLayout? = nil, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        let lo = lineStartOffset(for: offset, layout: layout)
        let hi = lineEndOffset(for: offset, layout: layout)
        setSelection(utf16Range: lo..<hi, anchor: lo, now: now)
    }

    /// Ensures the active caret remains inside the visible inner viewport by adjusting `scrollX`/`scrollY`.
    public mutating func ensureCaretVisible(
        viewportWidth: Float,
        viewportHeight: Float,
        layout: TextEditorLayout,
        atlas: GlyphAtlas,
        multiline: Bool
    ) {
        let pt = layout.caretPoint(forUTF16: caretUTF16, atlas: atlas)
        if multiline {
            let maxY = max(0, layout.totalHeightPt - viewportHeight)
            scrollY = max(0, min(maxY, scrollY))
            if pt.yPt < scrollY {
                scrollY = max(0, pt.yPt - 4)
            } else if pt.yPt + layout.lineHeightPt > scrollY + viewportHeight {
                scrollY = min(maxY, pt.yPt + layout.lineHeightPt - viewportHeight + 4)
            }
            scrollX = 0
        } else {
            let lineW = layout.lines.first.map { Float(atlas.measureWidth(text: $0.text, role: layout.role, sizePt: layout.fontSizePt)) } ?? 0
            let maxX = max(0, lineW - viewportWidth + 12)
            scrollX = max(0, min(maxX, scrollX))
            if pt.xPt < scrollX + 4 {
                scrollX = max(0, pt.xPt - 12)
            } else if pt.xPt > scrollX + viewportWidth - 8 {
                scrollX = min(maxX, pt.xPt - viewportWidth + 16)
            }
            scrollY = 0
        }
    }

    // MARK: - Command Execution

    public mutating func perform(
        _ command: TextEditorCommand,
        layout: TextEditorLayout? = nil,
        atlas: GlyphAtlas? = nil,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) {
        let len = utf16Length
        switch command {
        case .undo:
            _ = undo(now: now)
        case .redo:
            _ = redo(now: now)
        case .selectAll:
            unmarkText()
            setSelection(utf16Range: 0..<len, anchor: 0, now: now)
        case .insertNewline:
            insertText("\n", now: now)
        case .insertTab:
            insertText("    ", now: now)
        case .pageUp, .pageDown:
            if let layout, let atlas {
                let jump = (command == .pageUp) ? -8 : 8
                let caret = caretUTF16
                let pt = layout.caretPoint(forUTF16: caret, atlas: atlas)
                let nextLine = max(0, min(layout.lines.count - 1, pt.lineIndex + jump))
                let target = layout.lines[nextLine]
                let local = atlas.characterIndex(in: target.text, atXPt: CGFloat(pt.xPt), role: layout.role, sizePt: layout.fontSizePt)
                let pos = target.utf16Range.lowerBound + local
                setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
            }
        case .moveLeft:
            let pos = selectionUTF16.isEmpty ? prevGrapheme(from: selectionUTF16.lowerBound) : selectionUTF16.lowerBound
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveRight:
            let pos = selectionUTF16.isEmpty ? nextGrapheme(from: selectionUTF16.upperBound) : selectionUTF16.upperBound
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveLeftAndModifySelection:
            let newHead = prevGrapheme(from: caretUTF16)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveRightAndModifySelection:
            let newHead = nextGrapheme(from: caretUTF16)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveWordLeft:
            let pos = wordStart(before: selectionUTF16.lowerBound)
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveWordRight:
            let pos = wordEnd(after: selectionUTF16.upperBound)
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveWordLeftAndModifySelection:
            let newHead = wordStart(before: caretUTF16)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveWordRightAndModifySelection:
            let newHead = wordEnd(after: caretUTF16)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveToBeginningOfDocument:
            setSelection(utf16Range: 0..<0, anchor: 0, now: now)
        case .moveToEndOfDocument:
            setSelection(utf16Range: len..<len, anchor: len, now: now)
        case .moveToBeginningOfDocumentAndModifySelection:
            setSelection(utf16Range: 0..<selectionAnchorUTF16, anchor: selectionAnchorUTF16, now: now)
        case .moveToEndOfDocumentAndModifySelection:
            setSelection(utf16Range: selectionAnchorUTF16..<len, anchor: selectionAnchorUTF16, now: now)
        case .moveToBeginningOfLine:
            let pos = lineStartOffset(for: caretUTF16, layout: layout)
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveToEndOfLine:
            let pos = lineEndOffset(for: caretUTF16, layout: layout)
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveToBeginningOfLineAndModifySelection:
            let newHead = lineStartOffset(for: caretUTF16, layout: layout)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveToEndOfLineAndModifySelection:
            let newHead = lineEndOffset(for: caretUTF16, layout: layout)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveUp, .moveDown, .moveUpAndModifySelection, .moveDownAndModifySelection:
            let delta = (command == .moveUp || command == .moveUpAndModifySelection) ? -1 : 1
            let modify = (command == .moveUpAndModifySelection || command == .moveDownAndModifySelection)
            if let layout, let atlas {
                let caret = caretUTF16
                let pt = layout.caretPoint(forUTF16: caret, atlas: atlas)
                let stickyX = preferredCaretXPt ?? pt.xPt
                let nextLine = pt.lineIndex + delta
                let newHead: Int
                if nextLine < 0 {
                    newHead = 0
                } else if nextLine >= layout.lines.count {
                    newHead = len
                } else {
                    let target = layout.lines[nextLine]
                    let local = atlas.characterIndex(in: target.text, atXPt: CGFloat(stickyX), role: layout.role, sizePt: layout.fontSizePt)
                    newHead = target.utf16Range.lowerBound + local
                }
                if modify {
                    setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
                } else {
                    setSelection(utf16Range: newHead..<newHead, anchor: newHead, now: now)
                }
                preferredCaretXPt = stickyX
            }
        case .deleteBackward:
            if !selectionUTF16.isEmpty {
                insertText("", replacementRangeUTF16: selectionUTF16, now: now)
            } else if selectionUTF16.lowerBound > 0 {
                let p = prevGrapheme(from: selectionUTF16.lowerBound)
                insertText("", replacementRangeUTF16: p..<selectionUTF16.lowerBound, now: now)
            }
        case .deleteForward:
            if !selectionUTF16.isEmpty {
                insertText("", replacementRangeUTF16: selectionUTF16, now: now)
            } else if selectionUTF16.upperBound < len {
                let n = nextGrapheme(from: selectionUTF16.upperBound)
                insertText("", replacementRangeUTF16: selectionUTF16.upperBound..<n, now: now)
            }
        case .deleteWordBackward:
            if !selectionUTF16.isEmpty {
                insertText("", replacementRangeUTF16: selectionUTF16, now: now)
            } else {
                let p = wordStart(before: selectionUTF16.lowerBound)
                insertText("", replacementRangeUTF16: p..<selectionUTF16.lowerBound, now: now)
            }
        case .deleteWordForward:
            if !selectionUTF16.isEmpty {
                insertText("", replacementRangeUTF16: selectionUTF16, now: now)
            } else {
                let n = wordEnd(after: selectionUTF16.upperBound)
                insertText("", replacementRangeUTF16: selectionUTF16.upperBound..<n, now: now)
            }
        case .deleteToBeginningOfLine:
            let s = lineStartOffset(for: selectionUTF16.lowerBound, layout: layout)
            insertText("", replacementRangeUTF16: s..<selectionUTF16.upperBound, now: now)
        case .deleteToEndOfLine, .deleteToEndOfParagraph:
            let range: Range<Int>
            if !selectionUTF16.isEmpty {
                range = selectionUTF16
            } else {
                let e = lineEndOffset(for: selectionUTF16.lowerBound, layout: layout)
                range = selectionUTF16.lowerBound..<max(selectionUTF16.lowerBound, e)
            }
            if !range.isEmpty {
                killBuffer = substring(inUTF16Range: range)
                insertText("", replacementRangeUTF16: range, now: now)
            }
        case .yank:
            if !killBuffer.isEmpty {
                insertText(killBuffer, now: now)
            }
        case .transpose:
            guard selectionUTF16.isEmpty else { return }
            let pos = selectionUTF16.lowerBound
            guard pos > 0 && pos < len else { return }
            let left = prevGrapheme(from: pos)
            let right = nextGrapheme(from: pos)
            let a = substring(inUTF16Range: left..<pos)
            let b = substring(inUTF16Range: pos..<right)
            insertText(b + a, replacementRangeUTF16: left..<right, now: now)
        }
    }

    private func lineStartOffset(for offset: Int, layout: TextEditorLayout?) -> Int {
        if let layout {
            return layout.lines[layout.lineIndex(forUTF16: offset)].utf16Range.lowerBound
        }
        let ns = text as NSString
        let search = NSRange(location: 0, length: max(0, min(ns.length, offset)))
        let nl = ns.range(of: "\n", options: .backwards, range: search)
        return nl.location == NSNotFound ? 0 : nl.location + 1
    }

    private func lineEndOffset(for offset: Int, layout: TextEditorLayout?) -> Int {
        if let layout {
            return layout.lines[layout.lineIndex(forUTF16: offset)].utf16Range.upperBound
        }
        let ns = text as NSString
        let clamped = max(0, min(ns.length, offset))
        let nl = ns.range(of: "\n", options: [], range: NSRange(location: clamped, length: ns.length - clamped))
        return nl.location == NSNotFound ? ns.length : nl.location
    }
}
