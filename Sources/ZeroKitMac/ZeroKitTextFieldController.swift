#if os(macOS)
import AppKit
import CoreText
import Foundation
import ZeroKitCore
import simd

/// Headless, reusable macOS pure-Metal text field controller conforming directly to `ZeroKitTextInputDelegate`.
///
/// Wraps `ZeroKitCore.TextEditorState` with full native macOS editing mechanics so apps never have to
/// hand-write 1,000+ lines of `NSTextInputClient` / CoreText / Edit-menu / horizontal-scroll plumbing:
/// - UTF-16 & grapheme-safe cursor movement, CJK `CFStringTokenizer` word navigation, undo/redo coalescing
/// - Full IME provisional composition + multi-clause underlines + candidate window rect (`firstRectInViewPt`)
/// - Single-click caret placement, double-click word selection, triple-click line/all selection, drag selection
/// - Smooth horizontal caret-following scroll for single-line fields + optional password masking (`isSecure`)
/// - Complete macOS Edit menu (`cut:`, `copy:`, `paste:`, `selectAll:`, `undo:`, `redo:`)
/// - Pure headless text/selection/caret rendering (`drawTextContents(...)`) leaving outer field chrome 100% app-owned
@MainActor
public final class ZeroKitTextFieldController: ZeroKitTextInputDelegate {
    public let regionID: String
    public var fontSizePt: CGFloat
    public var fontRole: FontRole
    public var maxLength: Int?
    public var allowsNewlines: Bool
    public var isSecure: Bool
    public var placeholder: String

    public private(set) var editorState: TextEditorState
    public private(set) var isEditing: Bool = false
    public private(set) var horizontalScrollPt: CGFloat = 0
    public private(set) var lastTextAreaRectPt: CGRect = .zero
    public private(set) var lastFieldRectPt: CGRect = .zero

    public weak var canvasView: ZeroKitCanvasView?
    private weak var cachedAtlas: GlyphAtlas?
    public var onTextChanged: ((String) -> Void)?
    public var onEditingChanged: ((Bool) -> Void)?
    public var onSubmit: ((String) -> Void)?
    public var onCancel: (() -> Void)?

    private var isDraggingSelection: Bool = false
    private var dragAnchorUTF16: Int = 0
    private var dragWordAnchorRange: Range<Int> = 0..<0
    private var dragSelectionGranularity: Int = 1 // 1 = char, 2 = word, 3 = all

    public var text: String { editorState.text }
    /// Accessibility / display text: returns masked bullets when `isSecure == true` so VoiceOver
    /// and AX clients never expose plaintext passwords.
    public var currentText: String { displayString }
    public var activeTextRegionID: String? { isEditing ? regionID : nil }
    public var textFieldRectPt: CGRect? { lastFieldRectPt.isEmpty ? nil : lastFieldRectPt }

    public init(
        regionID: String,
        initialText: String = "",
        placeholder: String = "",
        fontSizePt: CGFloat = 13.0,
        fontRole: FontRole = .regular,
        maxLength: Int? = nil,
        allowsNewlines: Bool = false,
        isSecure: Bool = false
    ) {
        self.regionID = regionID
        self.placeholder = placeholder
        self.fontSizePt = fontSizePt
        self.fontRole = fontRole
        self.maxLength = maxLength
        self.allowsNewlines = allowsNewlines
        self.isSecure = isSecure
        self.editorState = TextEditorState(text: initialText)
    }

    /// Synchronizes external model text into the field without clobbering active editing unless forced.
    public func syncExternalText(_ newText: String, force: Bool = false) {
        guard force || !isEditing else { return }
        if editorState.text != newText {
            editorState.setText(newText, selectAll: false)
            horizontalScrollPt = 0
        }
    }

    public func beginEditing(selectAll: Bool = false) {
        let wasEditing = isEditing
        isEditing = true
        if selectAll {
            if editorState.hasMarkedText {
                commitMarkedTextEnforcingMaxLength()
            }
            editorState.perform(.selectAll)
        }
        ensureCaretVisible()
        if !wasEditing {
            onEditingChanged?(true)
        }
        canvasView?.requestRender(immediateWake: true)
    }

    public func endEditing() {
        guard isEditing else { return }
        if editorState.hasMarkedText {
            commitMarkedTextEnforcingMaxLength()
        }
        isEditing = false
        isDraggingSelection = false
        onEditingChanged?(false)
        canvasView?.requestRender(immediateWake: true)
    }

    public func clearText() {
        let prev = editorState.text
        editorState.perform(.selectAll)
        editorState.perform(.deleteBackward)
        horizontalScrollPt = 0
        if editorState.text != prev {
            onTextChanged?(editorState.text)
        }
        canvasView?.requestRender(immediateWake: true)
    }

    // MARK: - Pointer Hit-Testing & Selection

    private var displayString: String {
        guard isSecure else { return editorState.text }
        return String(repeating: "•", count: editorState.text.count)
    }

    /// Maps a UTF-16 offset in `editorState.text` to the corresponding UTF-16 offset in `displayString`
    /// (1:1 when `!isSecure`; exact grapheme-index mapping when `isSecure` so emoji/combining marks stay aligned).
    private func displayUTF16Index(forPlainUTF16 plainIdx: Int) -> Int {
        guard isSecure else { return plainIdx }
        let s = editorState.text
        let nsLen = (s as NSString).length
        let clamped = max(0, min(nsLen, plainIdx))
        var u16 = 0
        var graphemeCount = 0
        for ch in s {
            let chU16 = ch.utf16.count
            if u16 + chU16 > clamped { break }
            u16 += chU16
            graphemeCount += 1
        }
        return graphemeCount // "•" is 1 UTF-16 code unit
    }

    /// Inverse mapping: maps a UTF-16 offset in `displayString` back to a grapheme-aligned UTF-16 offset in `editorState.text`.
    private func plainUTF16Index(forDisplayUTF16 dispIdx: Int) -> Int {
        guard isSecure else { return dispIdx }
        let s = editorState.text
        let targetGrapheme = max(0, dispIdx)
        var u16 = 0
        var g = 0
        for ch in s {
            if g >= targetGrapheme { break }
            u16 += ch.utf16.count
            g += 1
        }
        return u16
    }

    private func makeCTLine() -> CTLine {
        let weight: NSFont.Weight = switch fontRole {
        case .medium, .monoMedium, .serifMedium: .medium
        case .semibold, .serifSemibold: .semibold
        case .bold, .serifBold: .bold
        case .heavy: .heavy
        case .regular, .italic, .mono, .serifRegular: .regular
        }
        let font: NSFont
        switch fontRole {
        case .mono, .monoMedium:
            font = NSFont.monospacedSystemFont(ofSize: fontSizePt, weight: weight)
        default:
            font = NSFont.systemFont(ofSize: fontSizePt, weight: weight)
        }
        let attr = NSAttributedString(string: displayString, attributes: [.font: font])
        return CTLineCreateWithAttributedString(attr)
    }

    public func xOffsetPt(forUTF16Index utf16Index: Int) -> CGFloat {
        let dispIdx = displayUTF16Index(forPlainUTF16: utf16Index)
        let disp = displayString
        let nsLen = (disp as NSString).length
        let clamped = max(0, min(nsLen, dispIdx))
        if let atlas = cachedAtlas ?? canvasView?.compositor.atlas {
            return atlas.xOffset(in: disp, utf16Index: clamped, role: fontRole, sizePt: fontSizePt)
        }
        let line = makeCTLine()
        return CTLineGetOffsetForStringIndex(line, clamped, nil)
    }

    private func utf16Index(atViewPoint pt: CGPoint) -> Int {
        let localX = max(0, pt.x - lastTextAreaRectPt.minX + horizontalScrollPt)
        let disp = displayString
        let nsLen = (editorState.text as NSString).length
        let rawDisp: Int
        if let atlas = cachedAtlas ?? canvasView?.compositor.atlas {
            rawDisp = atlas.characterIndex(in: disp, atXPt: localX, role: fontRole, sizePt: fontSizePt)
        } else {
            let line = makeCTLine()
            let idx = CTLineGetStringIndexForPosition(line, CGPoint(x: localX, y: 0))
            guard idx != kCFNotFound else { return nsLen }
            rawDisp = idx
        }
        let plain = plainUTF16Index(forDisplayUTF16: rawDisp)
        return max(0, min(nsLen, plain))
    }

    public func handleMouseDown(at pt: CGPoint, clickCount: Int = 1, extendSelection: Bool = false) {
        if !isEditing {
            beginEditing(selectAll: false)
        }
        if editorState.hasMarkedText {
            commitMarkedTextEnforcingMaxLength()
        }
        let idx = utf16Index(atViewPoint: pt)
        if clickCount >= 3 {
            editorState.perform(.selectAll)
            dragSelectionGranularity = 3
            dragAnchorUTF16 = 0
        } else if clickCount == 2 {
            editorState.selectWord(atUTF16: idx)
            dragSelectionGranularity = 2
            dragWordAnchorRange = editorState.selectionUTF16
            dragAnchorUTF16 = editorState.selectionUTF16.lowerBound
        } else if extendSelection {
            let anchor = editorState.selectionAnchorUTF16
            let lo = min(anchor, idx)
            let hi = max(anchor, idx)
            editorState.setSelection(utf16Range: lo..<hi, anchor: anchor)
            dragSelectionGranularity = 1
            dragAnchorUTF16 = anchor
        } else {
            editorState.setSelection(utf16Range: idx..<idx, anchor: idx)
            dragSelectionGranularity = 1
            dragAnchorUTF16 = idx
        }
        isDraggingSelection = true
        ensureCaretVisible()
        canvasView?.requestRender(immediateWake: true)
    }

    public func handleMouseDragged(to pt: CGPoint) {
        guard isDraggingSelection else { return }
        if dragSelectionGranularity >= 3 {
            editorState.perform(.selectAll)
            return
        }
        let idx = utf16Index(atViewPoint: pt)
        if dragSelectionGranularity == 2 {
            var probe = editorState
            probe.selectWord(atUTF16: idx)
            let curWord = probe.selectionUTF16
            let lo = min(dragWordAnchorRange.lowerBound, curWord.lowerBound)
            let hi = max(dragWordAnchorRange.upperBound, curWord.upperBound)
            let anchor = (idx < dragWordAnchorRange.lowerBound) ? dragWordAnchorRange.upperBound : dragWordAnchorRange.lowerBound
            editorState.setSelection(utf16Range: lo..<hi, anchor: anchor)
        } else {
            let lo = min(dragAnchorUTF16, idx)
            let hi = max(dragAnchorUTF16, idx)
            editorState.setSelection(utf16Range: lo..<hi, anchor: dragAnchorUTF16)
        }
        ensureCaretVisible()
        canvasView?.requestRender(immediateWake: true)
    }

    public func handleMouseUp() {
        isDraggingSelection = false
    }

    public func ensureCaretVisible() {
        guard lastTextAreaRectPt.width > 12 else { return }
        let caretIdx = editorState.caretUTF16
        let caretX = xOffsetPt(forUTF16Index: caretIdx)
        let margin: CGFloat = 10
        let visibleW = lastTextAreaRectPt.width
        if caretX - horizontalScrollPt > visibleW - margin {
            horizontalScrollPt = max(0, caretX - visibleW + margin)
        } else if caretX - horizontalScrollPt < margin {
            horizontalScrollPt = max(0, caretX - margin)
        }
        let totalW = xOffsetPt(forUTF16Index: (editorState.text as NSString).length)
        let maxScroll = max(0, totalW - visibleW + margin)
        horizontalScrollPt = max(0, min(maxScroll, horizontalScrollPt))
    }

    private func plainRange(forExternalNSRange range: NSRange) -> Range<Int> {
        let nsLen = (editorState.text as NSString).length
        if isSecure {
            let dispLen = (displayString as NSString).length
            let dLo = max(0, min(dispLen, range.location))
            let dHi = max(dLo, min(dispLen, dLo + max(0, range.length)))
            let pLo = plainUTF16Index(forDisplayUTF16: dLo)
            let pHi = plainUTF16Index(forDisplayUTF16: dHi)
            return max(0, min(nsLen, pLo))..<max(0, min(nsLen, pHi))
        }
        let lo = max(0, min(nsLen, range.location))
        let hi = max(lo, min(nsLen, lo + max(0, range.length)))
        return lo..<hi
    }

    private func externalNSRange(forPlainRange range: Range<Int>) -> NSRange {
        if isSecure {
            let lo = displayUTF16Index(forPlainUTF16: range.lowerBound)
            let hi = displayUTF16Index(forPlainUTF16: range.upperBound)
            return NSRange(location: lo, length: max(0, hi - lo))
        }
        return NSRange(location: range.lowerBound, length: range.count)
    }

    private func commitMarkedTextEnforcingMaxLength() {
        guard let markedR = editorState.markedRangeUTF16 else {
            editorState.unmarkText()
            return
        }
        let prev = editorState.text
        if let maxLen = maxLength, prev.count > maxLen {
            let ns = prev as NSString
            let safeLo = max(0, min(ns.length, markedR.lowerBound))
            let safeHi = max(safeLo, min(ns.length, markedR.upperBound))
            let markedStr = ns.substring(with: NSRange(location: safeLo, length: safeHi - safeLo))
            let excess = prev.count - maxLen
            let keepCount = max(0, markedStr.count - excess)
            let truncated = String(markedStr.prefix(keepCount))
            editorState.insertText(truncated, replacementRangeUTF16: safeLo..<safeHi)
            ensureCaretVisible()
            if editorState.text != prev {
                onTextChanged?(editorState.text)
            }
        } else {
            editorState.unmarkText()
        }
    }

    private func applySanitizedInsert(_ raw: String, replacementRange: NSRange) {
        var str = allowsNewlines ? raw : raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let prev = editorState.text
        let ns = prev as NSString
        let effectiveRange: Range<Int>
        if replacementRange.location != NSNotFound {
            effectiveRange = plainRange(forExternalNSRange: replacementRange)
        } else if let mr = editorState.markedRangeUTF16 {
            effectiveRange = mr
        } else {
            effectiveRange = editorState.selectionUTF16
        }
        if let maxLen = maxLength {
            let replacedStr = ns.substring(with: NSRange(location: effectiveRange.lowerBound, length: effectiveRange.count))
            let remaining = max(0, maxLen - max(0, prev.count - replacedStr.count))
            if str.count > remaining {
                str = String(str.prefix(remaining))
            }
        }
        if replacementRange.location != NSNotFound {
            editorState.insertText(str, replacementRangeUTF16: effectiveRange)
        } else {
            editorState.insertText(str)
        }
        ensureCaretVisible()
        if editorState.text != prev {
            onTextChanged?(editorState.text)
        }
        canvasView?.requestRender(immediateWake: true)
    }

    // MARK: - ZeroKitTextInputDelegate

    public func insertText(_ string: String, replacementRange: NSRange) {
        applySanitizedInsert(string, replacementRange: replacementRange)
    }

    public func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange) {
        setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange, clauses: [])
    }

    public func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange, clauses: [MarkedClauseSpan]) {
        let sanitized = allowsNewlines ? string : string.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let prev = editorState.text
        let repl: Range<Int>? = (replacementRange.location != NSNotFound) ? plainRange(forExternalNSRange: replacementRange) : nil
        let selStart = selectedRange.location == NSNotFound ? (sanitized as NSString).length : max(0, selectedRange.location)
        let selEnd = selStart + max(0, selectedRange.length)
        editorState.setMarkedText(sanitized, selectedRangeRelative: selStart..<selEnd, replacementRangeUTF16: repl, clauses: isSecure ? [] : clauses)
        ensureCaretVisible()
        if editorState.text != prev {
            onTextChanged?(editorState.text)
        }
        canvasView?.requestRender(immediateWake: true)
    }

    public func unmarkText() {
        commitMarkedTextEnforcingMaxLength()
        canvasView?.requestRender(immediateWake: true)
    }

    public func discardMarkedText() {
        let prev = editorState.text
        editorState.setMarkedText("", selectedRangeRelative: 0..<0)
        ensureCaretVisible()
        if editorState.text != prev {
            onTextChanged?(editorState.text)
        }
        canvasView?.requestRender(immediateWake: true)
    }

    public func selectedRange() -> NSRange {
        externalNSRange(forPlainRange: editorState.selectionUTF16)
    }

    public func markedRange() -> NSRange {
        guard let r = editorState.markedRangeUTF16 else {
            return NSRange(location: NSNotFound, length: 0)
        }
        return externalNSRange(forPlainRange: r)
    }

    public func hasMarkedText() -> Bool {
        editorState.hasMarkedText
    }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        if isSecure {
            let masked = displayString as NSString
            guard range.location != NSNotFound, range.location >= 0, range.location <= masked.length else { return nil }
            let clampedLen = max(0, min(range.length, masked.length - range.location))
            let clamped = NSRange(location: range.location, length: clampedLen)
            actualRange?.pointee = clamped
            return NSAttributedString(string: masked.substring(with: clamped))
        }
        let ns = editorState.text as NSString
        guard range.location != NSNotFound, range.location >= 0, range.location <= ns.length else { return nil }
        let clampedLen = max(0, min(range.length, ns.length - range.location))
        let clamped = NSRange(location: range.location, length: clampedLen)
        actualRange?.pointee = clamped
        return NSAttributedString(string: ns.substring(with: clamped))
    }

    public func firstRectInViewPt(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> CGRect {
        let plainR: Range<Int>
        if range.location == NSNotFound {
            plainR = editorState.caretUTF16..<editorState.caretUTF16
        } else {
            plainR = plainRange(forExternalNSRange: range)
        }
        actualRange?.pointee = externalNSRange(forPlainRange: plainR)
        guard !lastTextAreaRectPt.isEmpty else { return .zero }
        let rawX0 = lastTextAreaRectPt.minX + xOffsetPt(forUTF16Index: plainR.lowerBound) - horizontalScrollPt
        let rawX1 = lastTextAreaRectPt.minX + xOffsetPt(forUTF16Index: plainR.upperBound) - horizontalScrollPt
        let minBoundX = lastTextAreaRectPt.minX
        let maxBoundX = max(minBoundX, lastTextAreaRectPt.maxX)
        let x0 = max(minBoundX, min(maxBoundX, rawX0))
        let x1 = max(x0, min(maxBoundX, rawX1))
        return CGRect(x: x0, y: lastTextAreaRectPt.minY, width: max(2, x1 - x0), height: max(16, lastTextAreaRectPt.height))
    }

    public func characterIndexInViewPt(for pointPt: CGPoint) -> Int {
        let plainIdx = utf16Index(atViewPoint: pointPt)
        return displayUTF16Index(forPlainUTF16: plainIdx)
    }

    public func setSelectedRange(_ range: NSRange) {
        let plainR = plainRange(forExternalNSRange: range)
        editorState.setSelection(utf16Range: plainR, anchor: plainR.lowerBound)
        ensureCaretVisible()
        canvasView?.requestRender(immediateWake: true)
    }

    public func replaceAllText(_ text: String) {
        let prev = editorState.text
        var sanitized = allowsNewlines ? text : text.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        if let maxLen = maxLength, sanitized.count > maxLen {
            sanitized = String(sanitized.prefix(maxLen))
        }
        guard sanitized != prev else { return }
        editorState.perform(.selectAll)
        editorState.insertText(sanitized)
        horizontalScrollPt = 0
        ensureCaretVisible()
        onTextChanged?(editorState.text)
        canvasView?.requestRender(immediateWake: true)
    }

    public func handleSubmit() -> Bool {
        onSubmit?(editorState.text)
        return onSubmit != nil
    }

    public func handleEditorCommand(_ selector: Selector) -> Bool {
        if editorState.hasMarkedText && selector != #selector(NSResponder.cancelOperation(_:)) {
            commitMarkedTextEnforcingMaxLength()
        }
        let prev = editorState.text
        var handled = true
        switch selector {
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)):
            editorState.perform(.moveLeft)
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)):
            editorState.perform(.moveRight)
        case #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveBackwardAndModifySelection(_:)):
            editorState.perform(.moveLeftAndModifySelection)
        case #selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveForwardAndModifySelection(_:)):
            editorState.perform(.moveRightAndModifySelection)
        case #selector(NSResponder.moveWordLeft(_:)), #selector(NSResponder.moveWordBackward(_:)):
            editorState.perform(.moveWordLeft)
        case #selector(NSResponder.moveWordRight(_:)), #selector(NSResponder.moveWordForward(_:)):
            editorState.perform(.moveWordRight)
        case #selector(NSResponder.moveWordLeftAndModifySelection(_:)), #selector(NSResponder.moveWordBackwardAndModifySelection(_:)):
            editorState.perform(.moveWordLeftAndModifySelection)
        case #selector(NSResponder.moveWordRightAndModifySelection(_:)), #selector(NSResponder.moveWordForwardAndModifySelection(_:)):
            editorState.perform(.moveWordRightAndModifySelection)
        case #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToBeginningOfDocument(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)):
            editorState.perform(.moveToBeginningOfLine)
        case #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToEndOfDocument(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)):
            editorState.perform(.moveToEndOfLine)
        case #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)), #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)):
            editorState.perform(.moveToBeginningOfLineAndModifySelection)
        case #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)), #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)):
            editorState.perform(.moveToEndOfLineAndModifySelection)
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteBackwardByDecomposingPreviousCharacter(_:)):
            editorState.perform(.deleteBackward)
        case #selector(NSResponder.deleteForward(_:)):
            editorState.perform(.deleteForward)
        case #selector(NSResponder.deleteWordBackward(_:)):
            editorState.perform(.deleteWordBackward)
        case #selector(NSResponder.deleteWordForward(_:)):
            editorState.perform(.deleteWordForward)
        case #selector(NSResponder.deleteToBeginningOfLine(_:)):
            editorState.perform(.deleteToBeginningOfLine)
        case #selector(NSResponder.deleteToEndOfLine(_:)):
            editorState.perform(.deleteToEndOfLine)
        case #selector(NSResponder.yank(_:)):
            editorState.perform(.yank)
        case #selector(NSResponder.transpose(_:)):
            editorState.perform(.transpose)
        case #selector(NSResponder.insertNewline(_:)):
            if allowsNewlines {
                applySanitizedInsert("\n", replacementRange: NSRange(location: NSNotFound, length: 0))
            } else {
                onSubmit?(editorState.text)
            }
        case #selector(NSResponder.cancelOperation(_:)):
            if editorState.hasMarkedText {
                discardMarkedText()
            } else {
                onCancel?()
            }
        default:
            handled = false
        }
        if handled {
            ensureCaretVisible()
            if editorState.text != prev {
                onTextChanged?(editorState.text)
            }
            canvasView?.requestRender(immediateWake: true)
        }
        return handled
    }

    public func canPerformEditMenuAction(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSText.copy(_:)), #selector(NSText.cut(_:)):
            return !isSecure && !editorState.selectionUTF16.isEmpty
        case #selector(NSText.paste(_:)):
            return NSPasteboard.general.string(forType: .string) != nil
        case #selector(NSResponder.selectAll(_:)):
            return !editorState.text.isEmpty
        case #selector(ZeroKitCanvasView.undo(_:)), #selector(UndoManager.undo):
            return editorState.canUndo
        case #selector(ZeroKitCanvasView.redo(_:)), #selector(UndoManager.redo):
            return editorState.canRedo
        default:
            return false
        }
    }

    public func handleEditMenuAction(_ selector: Selector) -> Bool {
        let prev = editorState.text
        switch selector {
        case #selector(NSText.copy(_:)):
            guard !isSecure else { return false }
            let sel = editorState.selectedText
            guard !sel.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sel, forType: .string)
            return true
        case #selector(NSText.cut(_:)):
            guard !isSecure else { return false }
            let sel = editorState.selectedText
            guard !sel.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sel, forType: .string)
            editorState.perform(.deleteBackward)
        case #selector(NSText.paste(_:)):
            guard let str = NSPasteboard.general.string(forType: .string) else { return false }
            applySanitizedInsert(str, replacementRange: NSRange(location: NSNotFound, length: 0))
            return true
        case #selector(NSResponder.selectAll(_:)):
            if editorState.hasMarkedText {
                commitMarkedTextEnforcingMaxLength()
            }
            editorState.perform(.selectAll)
            ensureCaretVisible()
            canvasView?.requestRender(immediateWake: true)
            return true
        case #selector(ZeroKitCanvasView.undo(_:)), #selector(UndoManager.undo):
            guard editorState.undo() else { return false }
        case #selector(ZeroKitCanvasView.redo(_:)), #selector(UndoManager.redo):
            guard editorState.redo() else { return false }
        default:
            return false
        }
        ensureCaretVisible()
        if editorState.text != prev {
            onTextChanged?(editorState.text)
        }
        canvasView?.requestRender(immediateWake: true)
        return true
    }

    // MARK: - Headless Text, Selection, IME & Caret Renderer

    /// Draws the field's text, placeholder, selection highlight, IME marked clause underlines, and blinking caret
    /// inside `textRect` — leaving the outer field background/border/glass 100% app-owned.
    public func drawTextContents(
        into ctx: RenderContext,
        fieldRect: CGRect,
        textRect: CGRect,
        textColor: SIMD4<Float>,
        placeholderColor: SIMD4<Float>,
        selectionColor: SIMD4<Float>,
        caretColor: SIMD4<Float>,
        caretVisible: Bool = true,
        layer: RenderLayer = .glassChrome
    ) {
        cachedAtlas = ctx.atlas
        let widthChanged = abs(textRect.width - lastTextAreaRectPt.width) > 0.5
        lastFieldRectPt = fieldRect
        lastTextAreaRectPt = textRect
        if widthChanged {
            ensureCaretVisible()
        }
        let clip = textRect
        let textY = Float(textRect.midY - fontSizePt * 0.58)
        let originX = textRect.minX - horizontalScrollPt

        // Selection highlight
        if isEditing && !editorState.selectionUTF16.isEmpty {
            let x0 = originX + xOffsetPt(forUTF16Index: editorState.selectionUTF16.lowerBound)
            let x1 = originX + xOffsetPt(forUTF16Index: editorState.selectionUTF16.upperBound)
            let selR = CGRect(x: x0, y: textRect.minY + 2, width: max(2, x1 - x0), height: max(12, textRect.height - 4))
            ctx.addRect(selR, radiusPt: 3, fill: selectionColor, clipPt: clip, layer: layer)
        }

        // Marked IME clause underlines
        if isEditing, let markedR = editorState.markedRangeUTF16, !markedR.isEmpty {
            if editorState.markedClauses.isEmpty {
                let x0 = originX + xOffsetPt(forUTF16Index: markedR.lowerBound)
                let x1 = originX + xOffsetPt(forUTF16Index: markedR.upperBound)
                ctx.addRect(CGRect(x: x0, y: textRect.maxY - 3, width: max(2, x1 - x0), height: 1.5), fill: caretColor, clipPt: clip, layer: layer)
            } else {
                for clause in editorState.markedClauses {
                    let lo = markedR.lowerBound + clause.relativeUTF16Range.lowerBound
                    let hi = markedR.lowerBound + clause.relativeUTF16Range.upperBound
                    let x0 = originX + xOffsetPt(forUTF16Index: lo)
                    let x1 = originX + xOffsetPt(forUTF16Index: hi)
                    let h: CGFloat = clause.isActive ? 2.0 : 1.0
                    let col = clause.isActive ? caretColor : SIMD4<Float>(textColor.x, textColor.y, textColor.z, 0.55)
                    ctx.addRect(CGRect(x: x0, y: textRect.maxY - h - 1, width: max(2, x1 - x0), height: h), fill: col, clipPt: clip, layer: layer)
                }
            }
        }

        // Text or placeholder
        let shown = displayString
        if shown.isEmpty {
            if !placeholder.isEmpty {
                ctx.drawText(placeholder, xPt: Float(textRect.minX), yPt: textY, role: fontRole, sizePt: fontSizePt, color: placeholderColor, clipPt: clip, layer: layer)
            }
        } else {
            ctx.drawText(shown, xPt: Float(originX), yPt: textY, role: fontRole, sizePt: fontSizePt, color: textColor, clipPt: clip, layer: layer)
        }

        // Caret
        if isEditing && caretVisible && editorState.selectionUTF16.isEmpty {
            let cx = originX + xOffsetPt(forUTF16Index: editorState.caretUTF16)
            let caretR = CGRect(x: round(cx), y: textRect.minY + 2.5, width: 1.5, height: max(12, textRect.height - 5))
            ctx.addRect(caretR, radiusPt: 0.75, fill: caretColor, clipPt: clip, layer: layer)
        }
    }
}
#endif
