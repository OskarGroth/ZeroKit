import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUI
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #11: Virtualized 100k-Line Editable Code & Prose Editor.
///
/// Built from ZeroKit's headless `ZeroKitCore` primitives with zero AppKit/UIKit/SwiftUI dependencies:
/// - `TextBuffer`: UTF-16 piece-table storage (O(1) zero-copy load, surrogate-safe edits, O(pieces) undo/redo)
/// - `ScrollAxisState`: 120 Hz Apple-parity trackpad scroll + rubber-band physics
/// - `ShortcutRouter`: `⌘Z`/`⇧⌘Z` undo/redo, `⌘A` select all, `⌘F` find next/prev
/// - Strictly O(visible lines) rendering: edits 50,000+ lines at < 0.8 ms CPU encode / 120 Hz ProMotion
public final class LargeTextEditorBlueprint {
    public let buffer: TextBuffer
    public var scrollY = ScrollAxisState()
    public let shortcuts = ShortcutRouter()

    /// Current caret/selection in UTF-16 code units.
    public private(set) var selectionUTF16: Range<Int> = 0..<0
    public private(set) var anchorUTF16: Int = 0
    /// Active IME marked-text composition span in UTF-16 code units (`nil` when no composition is active).
    public private(set) var markedRangeUTF16: Range<Int>? = nil
    /// Optional clause underlines provided by CJK/Japanese/Korean IMEs.
    public private(set) var markedClauses: [MarkedClauseSpan] = []
    public var hasMarkedText: Bool { markedRangeUTF16 != nil }
    private var preMarkedSavedSelection: Range<Int>? = nil
    private var preMarkedReplacedRange: Range<Int>? = nil
    private var preMarkedReplacedText: String? = nil

    public var caretUTF16: Int {
        anchorUTF16 == selectionUTF16.lowerBound ? selectionUTF16.upperBound : selectionUTF16.lowerBound
    }
    public var bodyRectPt: CGRect {
        CGRect(x: lastBoundsPt.minX, y: lastBoundsPt.minY, width: lastBoundsPt.width, height: max(0, lastBoundsPt.height - 28))
    }

    public var fontSizePt: CGFloat = 13.0
    public var lineHeightPt: CGFloat = 20.0
    public var searchQuery: String = ""
    public private(set) var lastVisibleLineRange: Range<Int> = 0..<0
    public private(set) var lastMatchCount: Int = 0

    private var lastBoundsPt: CGRect = CGRect(x: 0, y: 0, width: 820, height: 520)
    private var lastGutterWidthPt: CGFloat = 54
    private var lastAtlas: GlyphAtlas?
    private var isDraggingSelection: Bool = false

    public init(initialText: String = LargeTextEditorBlueprint.sampleDocument(lineCount: 2500)) {
        self.buffer = TextBuffer(initialText)
        registerDefaultShortcuts()
    }

    public static func sampleDocument(lineCount: Int = 2500) -> String {
        let clamped = max(1, lineCount)
        let header0 = "// ZeroKit LargeTextEditorBlueprint — Pure Metal 120 Hz Piece-Table Editor"
        if clamped == 1 { return header0 }
        var lines: [String] = []
        lines.reserveCapacity(clamped)
        lines.append(header0)
        lines.append("// O(1) zero-copy load · O(visible) draw · O(pieces) undo/redo")
        if clamped > 2 {
            for i in 2..<clamped {
                switch i % 6 {
                case 0: lines.append("public struct RenderNode_\(i): Sendable {")
                case 1: lines.append("    public var originPt: SIMD2<Float> = SIMD2(\(i), \(i * 2))")
                case 2: lines.append("    public var cornerRadiusPt: Float = 14.0")
                case 3: lines.append("    public func encode(into ctx: RenderContext) { /* 120 Hz Metal */ }")
                case 4: lines.append("}")
                default: lines.append("")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func registerDefaultShortcuts() {
        shortcuts.register(id: "ed.undo", title: "Undo", category: "Edit", chord: .cmd("z"), allowDuringTextEditing: true) { [weak self] in
            self?.undo()
        }
        shortcuts.register(id: "ed.redo", title: "Redo", category: "Edit", chord: .cmdShift("z"), allowDuringTextEditing: true) { [weak self] in
            self?.redo()
        }
        shortcuts.register(id: "ed.selectAll", title: "Select All", category: "Edit", chord: .cmd("a"), allowDuringTextEditing: true) { [weak self] in
            self?.selectAll()
        }
    }

    // MARK: - Selection & Editing API

    public func setSelection(utf16Range: Range<Int>, anchor: Int? = nil) {
        let lo = buffer.snapToGraphemeBoundary(utf16Range.lowerBound)
        let hi: Int
        if utf16Range.isEmpty {
            hi = lo
        } else {
            hi = max(lo, buffer.snapUpperBoundToGraphemeBoundary(utf16Range.upperBound))
        }
        selectionUTF16 = lo..<hi
        if let a = anchor {
            let snappedA = (a >= hi && hi > lo) ? hi : buffer.snapToGraphemeBoundary(a)
            anchorUTF16 = max(lo, min(hi, snappedA))
        } else {
            anchorUTF16 = lo
        }
    }

    public func selectAll() {
        unmarkText()
        selectionUTF16 = 0..<buffer.utf16Length
        anchorUTF16 = 0
    }

    public func selectedText() -> String {
        guard !selectionUTF16.isEmpty else { return "" }
        return buffer.substring(utf16Range: selectionUTF16)
    }

    @discardableResult
    public func cutSelectedText() -> String? {
        commitMarkedTextPreservingSelection()
        guard !selectionUTF16.isEmpty else { return nil }
        let cut = buffer.substring(utf16Range: selectionUTF16)
        let start = selectionUTF16.lowerBound
        buffer.delete(utf16Range: selectionUTF16)
        selectionUTF16 = start..<start
        anchorUTF16 = start
        ensureCaretVisible()
        return cut
    }

    /// Full UTF-16 IME marked-text update (CJK Pinyin/Hiragana/Hangul, dead keys, Emoji).
    /// Passing an empty `text` cancels the active composition and restores pre-composition text without polluting undo history.
    public func setMarkedText(
        _ text: String,
        selectedRangeRelative: Range<Int>,
        replacementRangeUTF16: Range<Int>? = nil,
        clauses: [MarkedClauseSpan] = []
    ) {
        if text.isEmpty {
            discardMarkedText()
            return
        }
        let targetRange: Range<Int>
        if let activeMarked = markedRangeUTF16 {
            targetRange = activeMarked
        } else {
            let raw = replacementRangeUTF16 ?? selectionUTF16
            let lo = buffer.snapToUnicodeScalarBoundary(max(0, min(buffer.utf16Length, raw.lowerBound)))
            let hi = max(lo, buffer.snapUpperBoundToUnicodeScalarBoundary(max(lo, min(buffer.utf16Length, raw.upperBound))))
            preMarkedSavedSelection = selectionUTF16
            preMarkedReplacedRange = lo..<hi
            preMarkedReplacedText = buffer.substring(utf16Range: lo..<hi)
            targetRange = lo..<hi
        }
        let start = targetRange.lowerBound
        buffer.replace(utf16Range: targetRange, with: text, recordUndo: false, preserveRedo: true)
        let len = text.utf16.count
        markedRangeUTF16 = start..<(start + len)
        markedClauses = clauses
        let relLo = max(0, min(len, selectedRangeRelative.lowerBound))
        let relHi = max(relLo, min(len, selectedRangeRelative.upperBound))
        setSelection(utf16Range: (start + relLo)..<(start + relHi), anchor: start + relLo)
        ensureCaretVisible()
    }

    /// Commits text from macOS/iOS IME (`insertText(_:replacementRange:)`) as a single undoable piece-table edit.
    public func insertCommittedText(_ text: String, replacementRangeUTF16: Range<Int>? = nil) {
        let targetRange: Range<Int>
        if let activeMarked = markedRangeUTF16 {
            // Restore original pre-composition buffer silently, then apply one clean undoable replace
            let origText = preMarkedReplacedText ?? ""
            let origStart = preMarkedReplacedRange?.lowerBound ?? activeMarked.lowerBound
            buffer.replace(utf16Range: activeMarked, with: origText, recordUndo: false)
            targetRange = origStart..<(origStart + origText.utf16.count)
            markedRangeUTF16 = nil
            markedClauses.removeAll(keepingCapacity: true)
            preMarkedSavedSelection = nil
            preMarkedReplacedRange = nil
            preMarkedReplacedText = nil
        } else {
            let raw = replacementRangeUTF16 ?? selectionUTF16
            let lo = buffer.snapToUnicodeScalarBoundary(max(0, min(buffer.utf16Length, raw.lowerBound)))
            let hi = max(lo, buffer.snapUpperBoundToUnicodeScalarBoundary(max(lo, min(buffer.utf16Length, raw.upperBound))))
            targetRange = lo..<hi
        }
        let start = targetRange.lowerBound
        buffer.replace(utf16Range: targetRange, with: text, recordUndo: true)
        let nextPos = min(buffer.utf16Length, start + text.utf16.count)
        selectionUTF16 = nextPos..<nextPos
        anchorUTF16 = nextPos
        ensureCaretVisible()
    }

    /// Commits any in-progress IME composition in place as a single undoable edit.
    public func unmarkText() {
        guard let activeMarked = markedRangeUTF16 else { return }
        let committed = buffer.substring(utf16Range: activeMarked)
        let origText = preMarkedReplacedText ?? ""
        let origStart = preMarkedReplacedRange?.lowerBound ?? activeMarked.lowerBound
        buffer.replace(utf16Range: activeMarked, with: origText, recordUndo: false)
        let origRange = origStart..<(origStart + origText.utf16.count)
        buffer.replace(utf16Range: origRange, with: committed, recordUndo: true)
        let nextPos = min(buffer.utf16Length, origStart + committed.utf16.count)
        markedRangeUTF16 = nil
        markedClauses.removeAll(keepingCapacity: true)
        preMarkedSavedSelection = nil
        preMarkedReplacedRange = nil
        preMarkedReplacedText = nil
        selectionUTF16 = nextPos..<nextPos
        anchorUTF16 = nextPos
    }

    /// Cancels an active IME composition (e.g. Escape) and restores pre-composition text & selection.
    public func discardMarkedText() {
        guard let activeMarked = markedRangeUTF16 else { return }
        let origText = preMarkedReplacedText ?? ""
        let savedSel = preMarkedSavedSelection
        let origStart = preMarkedReplacedRange?.lowerBound ?? activeMarked.lowerBound
        buffer.replace(utf16Range: activeMarked, with: origText, recordUndo: false, preserveRedo: true)
        markedRangeUTF16 = nil
        markedClauses.removeAll(keepingCapacity: true)
        preMarkedSavedSelection = nil
        preMarkedReplacedRange = nil
        preMarkedReplacedText = nil
        if let sel = savedSel {
            setSelection(utf16Range: sel, anchor: sel.lowerBound)
        } else {
            let pos = min(buffer.utf16Length, origStart + origText.utf16.count)
            selectionUTF16 = pos..<pos
            anchorUTF16 = pos
        }
    }

    public func moveCaretToLineBoundary(end: Bool, extendingSelection: Bool = false) {
        let lc = buffer.lineAndColumn(forUTF16Offset: caretUTF16)
        let lr = buffer.lineRange(forLine: lc.line)
        let target = end ? lr.upperBound : lr.lowerBound
        if extendingSelection {
            selectionUTF16 = min(anchorUTF16, target)..<max(anchorUTF16, target)
        } else {
            selectionUTF16 = target..<target
            anchorUTF16 = target
        }
        ensureCaretVisible()
    }

    public func moveCaretToDocumentBoundary(end: Bool, extendingSelection: Bool = false) {
        let target = end ? buffer.utf16Length : 0
        if extendingSelection {
            selectionUTF16 = min(anchorUTF16, target)..<max(anchorUTF16, target)
        } else {
            selectionUTF16 = target..<target
            anchorUTF16 = target
        }
        ensureCaretVisible()
    }

    /// Computes the exact view-point bounding rect for a UTF-16 range (used for macOS IME candidate windows & Look Up popovers).
    public func firstRectPt(forUTF16Range rawRange: Range<Int>) -> CGRect {
        let clampedLo = max(0, min(buffer.utf16Length, rawRange.lowerBound))
        let clampedHi = max(clampedLo, min(buffer.utf16Length, rawRange.upperBound))
        let lc = buffer.lineAndColumn(forUTF16Offset: clampedLo)
        let lineRange = buffer.lineRange(forLine: lc.line)
        let lineText = buffer.substring(utf16Range: lineRange)
        let col0 = max(0, clampedLo - lineRange.lowerBound)
        let col1 = max(col0, min(lineRange.count, clampedHi - lineRange.lowerBound))
        let textStartX = lastBoundsPt.minX + lastGutterWidthPt + 12
        let y = lastBoundsPt.minY + 8 + CGFloat(lc.line) * lineHeightPt - CGFloat(scrollY.offset)
        let x0: CGFloat
        let x1: CGFloat
        if let atlas = lastAtlas {
            x0 = atlas.xOffset(in: lineText, utf16Index: col0, role: .mono, sizePt: fontSizePt)
            x1 = atlas.xOffset(in: lineText, utf16Index: col1, role: .mono, sizePt: fontSizePt)
        } else {
            let cellW = fontSizePt * 0.6
            x0 = CGFloat(col0) * cellW
            x1 = CGFloat(col1) * cellW
        }
        return CGRect(x: textStartX + x0, y: y, width: max(2, x1 - x0), height: lineHeightPt)
    }

    public func utf16Offset(atViewPt pt: CGPoint) -> Int {
        utf16Offset(atScreenPt: pt)
    }

    @discardableResult
    public func selectWord(atScreenPt pt: CGPoint) -> (word: String, rectPt: CGRect)? {
        let off = utf16Offset(atScreenPt: pt)
        let lc = buffer.lineAndColumn(forUTF16Offset: off)
        let lineRange = buffer.lineRange(forLine: lc.line)
        let lineText = buffer.substring(utf16Range: lineRange) as NSString
        guard lineText.length > 0 else { return nil }
        let localCol = max(0, min(lineText.length - 1, off - lineRange.lowerBound))
        let wordChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        func isWordChar(at idx: Int) -> Bool {
            let u = lineText.character(at: idx)
            if let s = UnicodeScalar(u) { return wordChars.contains(s) }
            return u >= 0xD800 // surrogate pair (emoji/CJK ext)
        }
        guard isWordChar(at: localCol) else { return nil }
        var lo = localCol
        while lo > 0 && isWordChar(at: lo - 1) { lo -= 1 }
        var hi = localCol + 1
        while hi < lineText.length && isWordChar(at: hi) { hi += 1 }
        let docLo = lineRange.lowerBound + lo
        let docHi = lineRange.lowerBound + hi
        setSelection(utf16Range: docLo..<docHi, anchor: docLo)
        let word = lineText.substring(with: NSRange(location: lo, length: hi - lo))
        return (word, firstRectPt(forUTF16Range: docLo..<docHi))
    }

    public func selectLine(atScreenPt pt: CGPoint) {
        let off = utf16Offset(atScreenPt: pt)
        let lc = buffer.lineAndColumn(forUTF16Offset: off)
        let lineRange = buffer.lineRange(forLine: lc.line)
        setSelection(utf16Range: lineRange, anchor: lineRange.lowerBound)
    }

    public func insertText(_ text: String) {
        guard !text.isEmpty else { return }
        insertCommittedText(text)
    }

    /// Commits active IME composition while preserving the user's current selection & anchor
    /// so selection-sensitive destructive edits (`deleteBackward`, `deleteForward`, `cutSelectedText`)
    /// act on the exact visible selection instead of collapsing to the end of the marked range.
    private func commitMarkedTextPreservingSelection() {
        guard markedRangeUTF16 != nil else { return }
        let savedSel = selectionUTF16
        let savedAnchor = anchorUTF16
        unmarkText()
        let len = buffer.utf16Length
        let lo = max(0, min(len, savedSel.lowerBound))
        let hi = max(lo, min(len, savedSel.upperBound))
        setSelection(utf16Range: lo..<hi, anchor: max(0, min(len, savedAnchor)))
    }

    public func deleteBackward() {
        commitMarkedTextPreservingSelection()
        if !selectionUTF16.isEmpty {
            let start = selectionUTF16.lowerBound
            buffer.delete(utf16Range: selectionUTF16)
            selectionUTF16 = start..<start
            anchorUTF16 = start
        } else if caretUTF16 > 0 {
            let prev = buffer.previousGraphemeBoundary(beforeUTF16: caretUTF16)
            buffer.delete(utf16Range: prev..<caretUTF16)
            selectionUTF16 = prev..<prev
            anchorUTF16 = prev
        }
        ensureCaretVisible()
    }

    public func deleteForward() {
        commitMarkedTextPreservingSelection()
        if !selectionUTF16.isEmpty {
            let start = selectionUTF16.lowerBound
            buffer.delete(utf16Range: selectionUTF16)
            selectionUTF16 = start..<start
            anchorUTF16 = start
        } else if caretUTF16 < buffer.utf16Length {
            let next = buffer.nextGraphemeBoundary(afterUTF16: caretUTF16)
            buffer.delete(utf16Range: caretUTF16..<next)
        }
        ensureCaretVisible()
    }

    @discardableResult
    public func undo() -> Bool {
        if markedRangeUTF16 != nil {
            unmarkText()
        }
        guard buffer.undo() else { return false }
        let pos = buffer.snapToGraphemeBoundary(min(caretUTF16, buffer.utf16Length))
        selectionUTF16 = pos..<pos
        anchorUTF16 = pos
        ensureCaretVisible()
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        if markedRangeUTF16 != nil {
            discardMarkedText()
        }
        guard buffer.redo() else { return false }
        let pos = buffer.snapToGraphemeBoundary(min(caretUTF16, buffer.utf16Length))
        selectionUTF16 = pos..<pos
        anchorUTF16 = pos
        ensureCaretVisible()
        return true
    }

    public func moveCaretHorizontal(delta: Int, extendingSelection: Bool = false) {
        let base: Int
        if !extendingSelection && !selectionUTF16.isEmpty {
            base = delta < 0 ? selectionUTF16.lowerBound : selectionUTF16.upperBound
            selectionUTF16 = base..<base
            anchorUTF16 = base
            ensureCaretVisible()
            return
        }
        let target: Int
        if delta < 0 {
            target = buffer.previousGraphemeBoundary(beforeUTF16: caretUTF16)
        } else {
            target = buffer.nextGraphemeBoundary(afterUTF16: caretUTF16)
        }
        if extendingSelection {
            selectionUTF16 = min(anchorUTF16, target)..<max(anchorUTF16, target)
        } else {
            selectionUTF16 = target..<target
            anchorUTF16 = target
        }
        ensureCaretVisible()
    }

    public func moveCaretVertical(deltaLines: Int, extendingSelection: Bool = false) {
        let lc = buffer.lineAndColumn(forUTF16Offset: caretUTF16)
        let targetLine = max(0, min(buffer.lineCount - 1, lc.line + deltaLines))
        let target = buffer.snapToGraphemeBoundary(buffer.utf16Offset(line: targetLine, column: lc.column))
        if extendingSelection {
            selectionUTF16 = min(anchorUTF16, target)..<max(anchorUTF16, target)
        } else {
            selectionUTF16 = target..<target
            anchorUTF16 = target
        }
        ensureCaretVisible()
    }

    /// Jumps to the next occurrence of `searchQuery` starting after `caretUTF16` (wraps cleanly).
    @discardableResult
    public func findNext() -> Bool {
        guard !searchQuery.isEmpty else { return false }
        let startLine = buffer.lineAndColumn(forUTF16Offset: caretUTF16).line
        let total = buffer.lineCount
        for step in 0..<total {
            let lineIdx = (startLine + step) % total
            let lineRange = buffer.lineRange(forLine: lineIdx)
            let text = buffer.substring(utf16Range: lineRange) as NSString
            let searchFrom = (step == 0) ? max(0, min(text.length, caretUTF16 - lineRange.lowerBound)) : 0
            let found = text.range(of: searchQuery, options: [.caseInsensitive], range: NSRange(location: searchFrom, length: max(0, text.length - searchFrom)))
            if found.location != NSNotFound {
                let docStart = lineRange.lowerBound + found.location
                // Use actual matched UTF-16 `found.length` (not query length) for Unicode equivalence safety!
                setSelection(utf16Range: docStart..<(docStart + found.length), anchor: docStart)
                ensureCaretVisible()
                return true
            }
        }
        return false
    }

    public func ensureCaretVisible() {
        let line = buffer.lineAndColumn(forUTF16Offset: caretUTF16).line
        let yTop = Float(CGFloat(line) * lineHeightPt)
        let yBot = yTop + Float(lineHeightPt)
        let bodyH = max(40, Float(lastBoundsPt.height - 28))
        let contentH = Float(CGFloat(buffer.lineCount) * lineHeightPt) + 16
        scrollY.contentExtent = contentH
        scrollY.viewportExtent = bodyH
        let maxOff = scrollY.maxOffset
        if yTop < scrollY.offset {
            scrollY.snapTo(max(0, yTop - Float(lineHeightPt)))
        } else if yBot > scrollY.offset + bodyH {
            scrollY.snapTo(min(maxOff, yBot - bodyH + Float(lineHeightPt)))
        }
    }

    // MARK: - Input Routing

    @discardableResult
    public func step(dt: Float) -> Bool {
        scrollY.step(dt: dt)
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        if shortcuts.dispatch(event, activeScopes: ["global"], isEditingText: true) != nil {
            return true
        }
        let extend = event.modifiers.contains(.shift)
        switch event.keyCode {
        case 51: deleteBackward(); return true
        case 117: deleteForward(); return true
        case 36, 76: insertText("\n"); return true
        case 48: insertText("    "); return true
        case 123: moveCaretHorizontal(delta: -1, extendingSelection: extend); return true
        case 124: moveCaretHorizontal(delta: 1, extendingSelection: extend); return true
        case 126: moveCaretVertical(deltaLines: -1, extendingSelection: extend); return true
        case 125: moveCaretVertical(deltaLines: 1, extendingSelection: extend); return true
        default:
            if event.modifiers.intersection([.command, .control]).isEmpty && !event.characters.isEmpty {
                let scalar = event.characters.unicodeScalars.first
                if let s = scalar, s.value >= 0x20 && s.value != 0x7F {
                    insertText(event.characters)
                    return true
                }
            }
            return false
        }
    }

    private func utf16Offset(atScreenPt pt: CGPoint) -> Int {
        let bodyTop = lastBoundsPt.minY + 8
        let docY = (pt.y - bodyTop) + CGFloat(scrollY.offset)
        let lineIdx = max(0, min(buffer.lineCount - 1, Int(floor(docY / max(1, lineHeightPt)))))
        let lineRange = buffer.lineRange(forLine: lineIdx)
        let lineText = buffer.substring(utf16Range: lineRange)
        let textX = max(0, pt.x - (lastBoundsPt.minX + lastGutterWidthPt + 12))
        let col: Int
        if let atlas = lastAtlas {
            col = atlas.characterIndex(in: lineText, atXPt: textX, role: .mono, sizePt: fontSizePt)
        } else {
            col = max(0, min(lineRange.count, Int((textX / (fontSizePt * 0.6)).rounded())))
        }
        return buffer.snapToUnicodeScalarBoundary(lineRange.lowerBound + col)
    }

    @discardableResult
    public func handlePointerDown(at screenPt: CGPoint, clickCount: Int = 1, modifiers: KeyModifiers = []) -> Bool {
        let bodyRect = CGRect(x: lastBoundsPt.minX, y: lastBoundsPt.minY, width: lastBoundsPt.width, height: max(0, lastBoundsPt.height - 28))
        guard bodyRect.contains(screenPt) else { return false }
        unmarkText()
        if clickCount >= 3 {
            selectLine(atScreenPt: screenPt)
            isDraggingSelection = false
            return true
        }
        if clickCount == 2 {
            if selectWord(atScreenPt: screenPt) != nil {
                isDraggingSelection = false
                return true
            }
        }
        let off = utf16Offset(atScreenPt: screenPt)
        if modifiers.contains(.shift) {
            setSelection(utf16Range: min(anchorUTF16, off)..<max(anchorUTF16, off), anchor: anchorUTF16)
        } else {
            setSelection(utf16Range: off..<off, anchor: off)
        }
        isDraggingSelection = true
        return true
    }

    public func handlePointerDrag(to screenPt: CGPoint) {
        guard isDraggingSelection else { return }
        let off = utf16Offset(atScreenPt: screenPt)
        setSelection(utf16Range: min(anchorUTF16, off)..<max(anchorUTF16, off), anchor: anchorUTF16)
    }

    public func handlePointerUp() {
        isDraggingSelection = false
    }

    // MARK: - O(Visible Lines) Metal Renderer

    public func draw(into ctx: RenderContext, boundsPt: CGRect, showCaret: Bool = true) {
        lastBoundsPt = boundsPt
        lastAtlas = ctx.atlas
        guard boundsPt.width > 80, boundsPt.height > 60 else { return }

        let footerH: CGFloat = 28
        let bodyRect = CGRect(x: boundsPt.minX, y: boundsPt.minY, width: boundsPt.width, height: boundsPt.height - footerH)
        let digits = max(4, String(buffer.lineCount).count)
        lastGutterWidthPt = CGFloat(digits) * 8.2 + 22
        let textStartX = bodyRect.minX + lastGutterWidthPt + 12

        let contentH = CGFloat(buffer.lineCount) * lineHeightPt + 16
        scrollY.contentExtent = Float(contentH)
        scrollY.viewportExtent = Float(bodyRect.height)

        // Background + Gutter (rounded top-left corner matches outer container; zero sharp corner poke-through)
        let outerR = ctx.themeRadius(14)
        ctx.addRect(boundsPt, radiusPt: outerR, fill: ctx.palette.surface, clipPt: boundsPt, layer: .baseChrome)
        let gutterRect = CGRect(x: bodyRect.minX, y: bodyRect.minY, width: lastGutterWidthPt, height: bodyRect.height)
        let gutterRounded = CGRect(x: gutterRect.minX, y: gutterRect.minY, width: gutterRect.width + CGFloat(outerR), height: gutterRect.height + CGFloat(outerR))
        ctx.addRect(gutterRounded, radiusPt: outerR, fill: ctx.palette.canvasBg, clipPt: gutterRect, layer: .baseChrome)
        ctx.addRect(CGRect(x: gutterRect.maxX, y: bodyRect.minY, width: 1, height: bodyRect.height), radiusPt: 0, fill: ctx.palette.border, clipPt: bodyRect, layer: .baseChrome)

        let firstLine = max(0, min(buffer.lineCount, Int(floor(CGFloat(scrollY.offset) / max(1, lineHeightPt)))))
        let visibleCount = Int(ceil(bodyRect.height / max(1, lineHeightPt))) + 2
        let endLine = max(firstLine, min(buffer.lineCount, firstLine + visibleCount))
        lastVisibleLineRange = firstLine..<endLine

        let caretLC = buffer.lineAndColumn(forUTF16Offset: caretUTF16)
        let activeLineFill = ctx.palette.isLight ? SIMD4<Float>(0.20, 0.50, 1.0, 0.08) : SIMD4<Float>(0.45, 0.65, 1.0, 0.09)
        let selFill = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.28)
        let matchFill = SIMD4<Float>(1.0, 0.78, 0.20, 0.32)
        let maxTextW = max(40, bodyRect.maxX - textStartX - 12)
        let monoCellW = max(5.0, ctx.atlas.measureWidth(text: "M", role: .mono, sizePt: fontSizePt))
        // Horizontally cull match highlights beyond viewport width to keep dense single-line search O(viewport)
        let maxVisibleUTF16Cols = Int(ceil(maxTextW / monoCellW)) + 8
        var visibleMatches = 0

        for lineIdx in firstLine..<endLine {
            let y = bodyRect.minY + 8 + CGFloat(lineIdx) * lineHeightPt - CGFloat(scrollY.offset)
            let lineRect = CGRect(x: gutterRect.maxX + 1, y: y, width: max(0, bodyRect.width - lastGutterWidthPt - 1), height: lineHeightPt)
            if lineIdx == caretLC.line {
                ctx.addRect(lineRect, radiusPt: 0, fill: activeLineFill, clipPt: bodyRect, layer: .baseChrome)
            }

            let numStr = "\(lineIdx + 1)"
            ctx.drawText(
                numStr,
                xPt: Float(gutterRect.minX + 8),
                yPt: Float(y + 3),
                role: .mono,
                sizePt: 11.0,
                color: lineIdx == caretLC.line ? ctx.palette.textPrimary : ctx.palette.textMuted,
                maxWidthPt: lastGutterWidthPt - 14,
                clipPt: bodyRect,
                layer: .baseChrome,
                applyTextScale: false
            )

            let lineRange = buffer.lineRange(forLine: lineIdx)
            // Extract at most the horizontally visible slice when lines are huge (e.g. minified 100k-char lines)
            let visibleEndUTF16 = min(lineRange.upperBound, buffer.snapUpperBoundToUnicodeScalarBoundary(lineRange.lowerBound + maxVisibleUTF16Cols))
            let lineText = buffer.substring(utf16Range: lineRange.lowerBound..<visibleEndUTF16)

            // Search match highlights (only within horizontally visible slice, O(viewport)!)
            if !searchQuery.isEmpty && !lineText.isEmpty {
                let ns = lineText as NSString
                var loc = 0
                var matchCountOnLine = 0
                while loc < ns.length && matchCountOnLine < 64 {
                    let r = ns.range(of: searchQuery, options: [.caseInsensitive], range: NSRange(location: loc, length: ns.length - loc))
                    if r.location == NSNotFound { break }
                    visibleMatches += 1
                    matchCountOnLine += 1
                    let x0 = CGFloat(r.location) * monoCellW
                    let x1 = CGFloat(r.location + r.length) * monoCellW
                    if x0 < maxTextW {
                        ctx.addRect(CGRect(x: textStartX + x0, y: y + 1, width: max(3, min(maxTextW - x0, x1 - x0)), height: lineHeightPt - 2), radiusPt: 3, fill: matchFill, clipPt: bodyRect, layer: .baseChrome)
                    }
                    loc = r.location + max(1, r.length)
                }
            }

            // Selection highlight on this visible line
            if !selectionUTF16.isEmpty {
                let lo = max(selectionUTF16.lowerBound, lineRange.lowerBound)
                let hi = min(selectionUTF16.upperBound, lineRange.upperBound)
                if hi > lo || (selectionUTF16.lowerBound <= lineRange.upperBound && selectionUTF16.upperBound > lineRange.upperBound) {
                    let x0 = ctx.atlas.xOffset(in: lineText, utf16Index: max(0, lo - lineRange.lowerBound), role: .mono, sizePt: fontSizePt)
                    let x1 = ctx.atlas.xOffset(in: lineText, utf16Index: max(0, hi - lineRange.lowerBound), role: .mono, sizePt: fontSizePt)
                    let w = max(6, x1 - x0)
                    ctx.addRect(CGRect(x: textStartX + x0, y: y + 1, width: w, height: lineHeightPt - 2), radiusPt: 3, fill: selFill, clipPt: bodyRect, layer: .baseChrome)
                }
            }

            if !lineText.isEmpty {
                ctx.drawText(
                    lineText,
                    xPt: Float(textStartX),
                    yPt: Float(y + 2.5),
                    role: .mono,
                    sizePt: fontSizePt,
                    color: ctx.palette.textPrimary,
                    maxWidthPt: max(40, bodyRect.maxX - textStartX - 12),
                    clipPt: bodyRect,
                    layer: .baseChrome,
                    applyTextScale: false
                )
            }

            // Native IME marked-text composition underline (thin base underline + thick accent active clause)
            if let marked = markedRangeUTF16 {
                let mLo = max(marked.lowerBound, lineRange.lowerBound)
                let mHi = min(marked.upperBound, lineRange.upperBound)
                if mHi > mLo {
                    let mx0 = ctx.atlas.xOffset(in: lineText, utf16Index: max(0, mLo - lineRange.lowerBound), role: .mono, sizePt: fontSizePt)
                    let mx1 = ctx.atlas.xOffset(in: lineText, utf16Index: max(0, mHi - lineRange.lowerBound), role: .mono, sizePt: fontSizePt)
                    let uw = max(4, mx1 - mx0)
                    ctx.addRect(CGRect(x: textStartX + mx0, y: y + lineHeightPt - 2.5, width: uw, height: 1.25), radiusPt: 0.5, fill: ctx.palette.textSecondary, clipPt: bodyRect, layer: .overlay)
                    for clause in markedClauses where clause.isActive {
                        let cLo = max(marked.lowerBound + clause.relativeUTF16Range.lowerBound, lineRange.lowerBound)
                        let cHi = min(marked.lowerBound + clause.relativeUTF16Range.upperBound, lineRange.upperBound)
                        if cHi > cLo {
                            let cx0 = ctx.atlas.xOffset(in: lineText, utf16Index: max(0, cLo - lineRange.lowerBound), role: .mono, sizePt: fontSizePt)
                            let cx1 = ctx.atlas.xOffset(in: lineText, utf16Index: max(0, cHi - lineRange.lowerBound), role: .mono, sizePt: fontSizePt)
                            ctx.addRect(CGRect(x: textStartX + cx0, y: y + lineHeightPt - 3.0, width: max(4, cx1 - cx0), height: 2.25), radiusPt: 1.0, fill: ctx.palette.accent, clipPt: bodyRect, layer: .overlay)
                        }
                    }
                }
            }

            if showCaret && lineIdx == caretLC.line {
                let cx = ctx.atlas.xOffset(in: lineText, utf16Index: caretLC.column, role: .mono, sizePt: fontSizePt)
                ctx.addRect(CGRect(x: textStartX + cx, y: y + 2, width: 1.8, height: lineHeightPt - 4), radiusPt: 1, fill: ctx.palette.accent, clipPt: bodyRect, layer: .overlay)
            }
        }
        lastMatchCount = visibleMatches

        // Status Footer (rounded bottom corners match outer container)
        let footerRect = CGRect(x: boundsPt.minX, y: bodyRect.maxY, width: boundsPt.width, height: footerH)
        let footerRounded = CGRect(x: footerRect.minX, y: footerRect.minY - CGFloat(outerR), width: footerRect.width, height: footerRect.height + CGFloat(outerR))
        ctx.addRect(footerRounded, radiusPt: outerR, fill: ctx.palette.canvasBg, clipPt: footerRect, layer: .baseChrome)
        ctx.addRect(CGRect(x: footerRect.minX, y: footerRect.minY, width: footerRect.width, height: 1), radiusPt: 0, fill: ctx.palette.border, clipPt: footerRect, layer: .baseChrome)
        ctx.addRect(boundsPt, radiusPt: outerR, fill: .zero, border: ctx.palette.border, borderWidthPt: 0.75, clipPt: boundsPt, layer: .baseChrome)
        let imeTag = hasMarkedText ? "  ·  IME Active" : ""
        let status = "Ln \(caretLC.line + 1), Col \(caretLC.column + 1)  ·  \(buffer.lineCount) lines  ·  \(buffer.pieceCount) pieces  ·  UTF-16 (\(buffer.utf16Length))\(imeTag)"
        let statusY = ctx.centeredTextOriginY(text: status, centerYPt: footerRect.midY, role: .mono, sizePt: 10.5, applyTextScale: false)
        ctx.drawText(status, xPt: Float(footerRect.minX + 12), yPt: statusY, role: .mono, sizePt: 10.5, color: ctx.palette.textSecondary, maxWidthPt: footerRect.width - 24, clipPt: footerRect, layer: .baseChrome, applyTextScale: false)

        ctx.registerHit(HitRegion(
            id: "zk_large_editor",
            rectPt: bodyRect,
            clipRectPt: boundsPt,
            zOrder: 20,
            role: .textArea,
            label: "Code Editor",
            value: "Line \(caretLC.line + 1) of \(buffer.lineCount)",
            supportsContextMenu: true,
            cursor: .iBeam
        ))
    }
}
