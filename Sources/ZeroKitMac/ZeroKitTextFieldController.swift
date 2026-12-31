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
    public private(set) var verticalScrollPt: CGFloat = 0
    public var lineHeightMultiplier: CGFloat = 1.35
    public private(set) var lastLayout: TextEditorLayout?
    public private(set) var lastTextAreaRectPt: CGRect = .zero
    public private(set) var lastFieldRectPt: CGRect = .zero

    /// Whether wrapped multiline CoreText layout is active (`allowsNewlines && !isSecure`).
    public var isMultiline: Bool { allowsNewlines && !isSecure }

    public weak var canvasView: ZeroKitCanvasView?
    private weak var cachedAtlas: GlyphAtlas?
    /// Most recent `RenderContext.textScale` observed during `drawTextContents(into:)`, used to keep
    /// caret/selection/hit-test/IME geometry and rendered glyphs locked at the exact same scaled font size
    /// without double-scaling when `ctx.textScale != 1.0`.
    private var cachedTextScale: CGFloat = 1.0
    public var onTextChanged: ((String) -> Void)?

    private var effectiveFontSizePt: CGFloat {
        max(1.0, fontSizePt * cachedTextScale)
    }
    public var onEditingChanged: ((Bool) -> Void)?
    public var onSubmit: ((String) -> Void)?
    public var onCancel: (() -> Void)?

    private var isDraggingSelection: Bool = false
    private var dragAnchorUTF16: Int = 0
    private var dragWordAnchorRange: Range<Int> = 0..<0
    private var dragSelectionGranularity: Int = 1 // 1 = char, 2 = word, 3 = all
    /// Full provisional UTF-16 span touched during an active (potentially multi-stage) IME composition.
    private var provisionalSpanUTF16: Range<Int>?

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
            verticalScrollPt = 0
            editorState.scrollX = 0
            editorState.scrollY = 0
            provisionalSpanUTF16 = nil
            lastLayout = nil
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
        verticalScrollPt = 0
        editorState.scrollX = 0
        editorState.scrollY = 0
        provisionalSpanUTF16 = nil
        lastLayout = nil
        if editorState.text != prev {
            onTextChanged?(editorState.text)
        }
        canvasView?.requestRender(immediateWake: true)
    }

    /// Computes wrapped CoreText layout height for `widthPt` (useful for auto-growing multiline composers).
    public func contentHeightPt(forWidth widthPt: CGFloat, atlas: GlyphAtlas? = nil) -> CGFloat {
        let effSize = effectiveFontSizePt
        guard let resolvedAtlas = atlas ?? cachedAtlas ?? canvasView?.compositor.atlas else {
            return ceil(effSize * lineHeightMultiplier)
        }
        let lh = resolvedAtlas.lineHeight(role: fontRole, sizePt: effSize, multiplier: lineHeightMultiplier)
        let layout = TextEditorLayout.compute(
            text: displayString,
            atlas: resolvedAtlas,
            role: fontRole,
            fontSizePt: effSize,
            lineHeightPt: lh,
            maxWidthPt: Float(max(24, widthPt)),
            multiline: isMultiline
        )
        return CGFloat(max(lh, layout.totalHeightPt))
    }

    /// Scrolls a multiline field vertically by `deltaY` points (matching macOS natural scroll convention where
    /// negative `deltaY` scrolls down toward later lines).
    public func handleVerticalScroll(deltaY: Float) {
        guard isMultiline, lastTextAreaRectPt.height > 4 else { return }
        let layout = currentLayout(forWidth: lastTextAreaRectPt.width)
        let totalH = layout?.totalHeightPt ?? Float(lastTextAreaRectPt.height)
        let maxY = max(0, totalH - Float(lastTextAreaRectPt.height))
        editorState.scrollY = max(0, min(maxY, editorState.scrollY - deltaY))
        verticalScrollPt = CGFloat(editorState.scrollY)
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
        let effSize = effectiveFontSizePt
        let font: NSFont
        switch fontRole {
        case .mono, .monoMedium:
            font = NSFont.monospacedSystemFont(ofSize: effSize, weight: weight)
        default:
            font = NSFont.systemFont(ofSize: effSize, weight: weight)
        }
        let attr = NSAttributedString(string: displayString, attributes: [.font: font])
        return CTLineCreateWithAttributedString(attr)
    }

    private func resolvedAtlas() -> GlyphAtlas? {
        cachedAtlas ?? canvasView?.compositor.atlas
    }

    private func currentLayout(forWidth widthPt: CGFloat? = nil) -> TextEditorLayout? {
        guard let atlas = resolvedAtlas() else { return nil }
        let w = max(24, Float(widthPt ?? (lastTextAreaRectPt.width > 12 ? lastTextAreaRectPt.width : 320)))
        let shown = displayString
        let effSize = effectiveFontSizePt
        let lh = atlas.lineHeight(role: fontRole, sizePt: effSize, multiplier: lineHeightMultiplier)
        if let cached = lastLayout,
           cached.sourceText.utf16.elementsEqual(shown.utf16),
           abs(cached.maxWidthPt - w) < 0.5,
           cached.role == fontRole,
           abs(cached.fontSizePt - effSize) < 0.01,
           abs(cached.lineHeightPt - lh) < 0.01 {
            return cached
        }
        let computed = TextEditorLayout.compute(
            text: shown,
            atlas: atlas,
            role: fontRole,
            fontSizePt: effSize,
            lineHeightPt: lh,
            maxWidthPt: w,
            multiline: isMultiline
        )
        lastLayout = computed
        return computed
    }

    public func xOffsetPt(forUTF16Index utf16Index: Int) -> CGFloat {
        let dispIdx = displayUTF16Index(forPlainUTF16: utf16Index)
        let disp = displayString
        let nsLen = (disp as NSString).length
        let clamped = max(0, min(nsLen, dispIdx))
        if let atlas = resolvedAtlas() {
            if isMultiline, let layout = currentLayout() {
                return CGFloat(layout.caretPoint(forUTF16: clamped, atlas: atlas).xPt)
            }
            return atlas.xOffset(in: disp, utf16Index: clamped, role: fontRole, sizePt: effectiveFontSizePt)
        }
        let line = makeCTLine()
        return CTLineGetOffsetForStringIndex(line, clamped, nil)
    }

    private func utf16Index(atViewPoint pt: CGPoint) -> Int {
        let nsLen = (editorState.text as NSString).length
        if isMultiline, let atlas = resolvedAtlas(), let layout = currentLayout() {
            let localX = max(0, pt.x - lastTextAreaRectPt.minX + horizontalScrollPt)
            let localY = max(0, pt.y - lastTextAreaRectPt.minY + verticalScrollPt)
            let rawDisp = layout.utf16Offset(atLocalPoint: CGPoint(x: localX, y: localY), atlas: atlas)
            let plain = plainUTF16Index(forDisplayUTF16: rawDisp)
            return max(0, min(nsLen, plain))
        }
        let localX = max(0, pt.x - lastTextAreaRectPt.minX + horizontalScrollPt)
        let disp = displayString
        let rawDisp: Int
        if let atlas = resolvedAtlas() {
            rawDisp = atlas.characterIndex(in: disp, atXPt: localX, role: fontRole, sizePt: effectiveFontSizePt)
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
            if isMultiline, let layout = currentLayout(), !layout.lines.isEmpty {
                let localY = max(0, pt.y - lastTextAreaRectPt.minY + verticalScrollPt)
                let lineIdx = max(0, min(layout.lines.count - 1, Int(floorf(Float(localY) / max(1, layout.lineHeightPt)))))
                let lineRange = layout.lines[lineIdx].utf16Range
                editorState.setSelection(utf16Range: lineRange, anchor: lineRange.lowerBound)
                dragWordAnchorRange = editorState.selectionUTF16
                dragAnchorUTF16 = editorState.selectionUTF16.lowerBound
            } else {
                editorState.perform(.selectAll)
                dragAnchorUTF16 = 0
            }
            dragSelectionGranularity = 3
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
            if isMultiline, let layout = currentLayout(), !layout.lines.isEmpty {
                let localY = max(0, pt.y - lastTextAreaRectPt.minY + verticalScrollPt)
                let lineIdx = max(0, min(layout.lines.count - 1, Int(floorf(Float(localY) / max(1, layout.lineHeightPt)))))
                let curLine = layout.lines[lineIdx].utf16Range
                let lo = min(dragWordAnchorRange.lowerBound, curLine.lowerBound)
                let hi = max(dragWordAnchorRange.upperBound, curLine.upperBound)
                let anchor = (curLine.lowerBound < dragWordAnchorRange.lowerBound) ? dragWordAnchorRange.upperBound : dragWordAnchorRange.lowerBound
                editorState.setSelection(utf16Range: lo..<hi, anchor: anchor)
                ensureCaretVisible()
                canvasView?.requestRender(immediateWake: true)
            } else {
                editorState.perform(.selectAll)
            }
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
        if isMultiline, let atlas = resolvedAtlas(), let layout = currentLayout(forWidth: lastTextAreaRectPt.width) {
            editorState.ensureCaretVisible(
                viewportWidth: Float(lastTextAreaRectPt.width),
                viewportHeight: Float(max(CGFloat(layout.lineHeightPt), lastTextAreaRectPt.height)),
                layout: layout,
                atlas: atlas,
                multiline: true
            )
            horizontalScrollPt = CGFloat(editorState.scrollX)
            verticalScrollPt = CGFloat(editorState.scrollY)
            return
        }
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
        verticalScrollPt = 0
        editorState.scrollX = Float(horizontalScrollPt)
        editorState.scrollY = 0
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
        let span = provisionalSpanUTF16 ?? editorState.markedRangeUTF16
        provisionalSpanUTF16 = nil
        guard let markedR = span else {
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
        let cleaned = allowsNewlines ? raw : raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let prev = editorState.text
        let ns = prev as NSString
        let activeProvisional = provisionalSpanUTF16 ?? editorState.markedRangeUTF16
        provisionalSpanUTF16 = nil

        let effectiveRange: Range<Int>
        if replacementRange.location != NSNotFound {
            effectiveRange = plainRange(forExternalNSRange: replacementRange)
        } else if let mr = activeProvisional {
            effectiveRange = mr
        } else {
            effectiveRange = editorState.selectionUTF16
        }

        // When committing with an explicit replacementRange during an active IME composition
        // that exceeds maxLength, clamp ONLY the provisional region + replacement while preserving
        // any untouched committed text (including intervening text in disjoint replacements).
        if replacementRange.location != NSNotFound, let prov = activeProvisional, let maxLen = maxLength {
            let pLo = max(0, min(ns.length, prov.lowerBound))
            let pHi = max(pLo, min(ns.length, prov.upperBound))
            let rLo = effectiveRange.lowerBound
            let rHi = effectiveRange.upperBound
            let proposedPrefix = ns.substring(with: NSRange(location: 0, length: rLo))
            let proposedSuffix = ns.substring(with: NSRange(location: rHi, length: ns.length - rHi))
            let proposedTotal = proposedPrefix.count + cleaned.count + proposedSuffix.count
            if proposedTotal > maxLen {
                let uLo = min(pLo, rLo)
                let uHi = max(pHi, rHi)
                let beforeUnion = ns.substring(with: NSRange(location: 0, length: uLo))
                let afterUnion = ns.substring(with: NSRange(location: uHi, length: ns.length - uHi))
                let budget = max(0, maxLen - (beforeUnion.count + afterUnion.count))
                let merged: String
                let caretOffsetInMergedUTF16: Int
                if rHi <= pLo {
                    // Replacement strictly before provisional span; preserve intervening committed text [rHi..<pLo]
                    let between = ns.substring(with: NSRange(location: rHi, length: pLo - rHi))
                    let replCap = max(0, budget - between.count)
                    let clampedRepl = String(cleaned.prefix(replCap))
                    let provStr = ns.substring(with: NSRange(location: pLo, length: pHi - pLo))
                    let provCap = max(0, budget - clampedRepl.count - between.count)
                    merged = clampedRepl + between + String(provStr.prefix(provCap))
                    caretOffsetInMergedUTF16 = (clampedRepl as NSString).length
                } else if rLo >= pHi {
                    // Replacement strictly after provisional span; preserve intervening committed text [pHi..<rLo]
                    let between = ns.substring(with: NSRange(location: pHi, length: rLo - pHi))
                    let replCap = max(0, budget - between.count)
                    let clampedRepl = String(cleaned.prefix(replCap))
                    let provStr = ns.substring(with: NSRange(location: pLo, length: pHi - pLo))
                    let provCap = max(0, budget - between.count - clampedRepl.count)
                    let clampedProv = String(provStr.prefix(provCap))
                    merged = clampedProv + between + clampedRepl
                    caretOffsetInMergedUTF16 = (merged as NSString).length
                } else {
                    // Overlapping replacement inside/across provisional span: keep replacement up to budget, drop excess provisional tail
                    let clampedRepl = String(cleaned.prefix(budget))
                    let tailCap = max(0, budget - clampedRepl.count)
                    let provTail = rHi < pHi ? ns.substring(with: NSRange(location: rHi, length: pHi - rHi)) : ""
                    merged = clampedRepl + String(provTail.prefix(tailCap))
                    caretOffsetInMergedUTF16 = (clampedRepl as NSString).length
                }
                editorState.insertText(merged, replacementRangeUTF16: uLo..<uHi)
                let caretPos = min(editorState.utf16Length, uLo + caretOffsetInMergedUTF16)
                editorState.setSelection(utf16Range: caretPos..<caretPos, anchor: caretPos)
                ensureCaretVisible()
                if editorState.text != prev {
                    onTextChanged?(editorState.text)
                }
                canvasView?.requestRender(immediateWake: true)
                return
            }
        }

        var str = cleaned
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
        let prevSpan = provisionalSpanUTF16 ?? editorState.markedRangeUTF16
        let repl: Range<Int>? = (replacementRange.location != NSNotFound) ? plainRange(forExternalNSRange: replacementRange) : nil
        let targetRange = repl ?? editorState.markedRangeUTF16 ?? editorState.selectionUTF16
        let deltaUTF16 = (sanitized as NSString).length - targetRange.count
        let selStart = selectedRange.location == NSNotFound ? (sanitized as NSString).length : max(0, selectedRange.location)
        let selEnd = selStart + max(0, selectedRange.length)
        editorState.setMarkedText(sanitized, selectedRangeRelative: selStart..<selEnd, replacementRangeUTF16: repl, clauses: isSecure ? [] : clauses)
        if let mr = editorState.markedRangeUTF16 {
            if let old = prevSpan {
                let adjustedOldLo = targetRange.upperBound <= old.lowerBound ? old.lowerBound + deltaUTF16 : min(old.lowerBound, targetRange.lowerBound)
                let adjustedOldHi = targetRange.lowerBound <= old.upperBound ? max(targetRange.lowerBound, old.upperBound + deltaUTF16) : old.upperBound
                let newLo = max(0, min(editorState.utf16Length, min(mr.lowerBound, adjustedOldLo)))
                let newHi = max(newLo, min(editorState.utf16Length, max(mr.upperBound, adjustedOldHi)))
                provisionalSpanUTF16 = newLo..<newHi
            } else {
                provisionalSpanUTF16 = mr
            }
        } else {
            provisionalSpanUTF16 = nil
        }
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
        provisionalSpanUTF16 = nil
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
        if isMultiline, let atlas = resolvedAtlas(), let layout = currentLayout(forWidth: lastTextAreaRectPt.width) {
            let startIdx = plainR.lowerBound
            let lineIdx = layout.lineIndex(forUTF16: startIdx)
            let line = layout.lines[lineIdx]
            let localStart = max(0, min((line.text as NSString).length, startIdx - line.utf16Range.lowerBound))
            let endOnLine = max(startIdx, min(plainR.upperBound, line.utf16Range.upperBound))
            actualRange?.pointee = externalNSRange(forPlainRange: startIdx..<endOnLine)
            let localEnd = max(localStart, min((line.text as NSString).length, endOnLine - line.utf16Range.lowerBound))
            let effSize = effectiveFontSizePt
            let rawX0 = lastTextAreaRectPt.minX + atlas.xOffset(in: line.text, utf16Index: localStart, role: fontRole, sizePt: effSize) - horizontalScrollPt
            let rawX1 = lastTextAreaRectPt.minX + atlas.xOffset(in: line.text, utf16Index: localEnd, role: fontRole, sizePt: effSize) - horizontalScrollPt
            let minBoundX = lastTextAreaRectPt.minX
            let maxBoundX = max(minBoundX, lastTextAreaRectPt.maxX)
            let x0 = max(minBoundX, min(maxBoundX, rawX0))
            let x1 = max(x0, min(maxBoundX, rawX1))
            let lineY = lastTextAreaRectPt.minY + CGFloat(line.yPt) - verticalScrollPt
            let clampedY = max(lastTextAreaRectPt.minY, min(lastTextAreaRectPt.maxY - CGFloat(line.heightPt), lineY))
            return CGRect(x: x0, y: clampedY, width: max(2, x1 - x0), height: max(14, CGFloat(line.heightPt)))
        }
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
        verticalScrollPt = 0
        editorState.scrollX = 0
        editorState.scrollY = 0
        lastLayout = nil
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
        let atlas = resolvedAtlas()
        let activeLayout = isMultiline ? currentLayout() : nil
        var handled = true
        switch selector {
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)):
            editorState.perform(.moveLeft, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)):
            editorState.perform(.moveRight, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveUp(_:)):
            if isMultiline {
                editorState.perform(.moveUp, layout: activeLayout, atlas: atlas)
            } else {
                editorState.perform(.moveToBeginningOfDocument)
            }
        case #selector(NSResponder.moveDown(_:)):
            if isMultiline {
                editorState.perform(.moveDown, layout: activeLayout, atlas: atlas)
            } else {
                editorState.perform(.moveToEndOfDocument)
            }
        case #selector(NSResponder.moveUpAndModifySelection(_:)):
            if isMultiline {
                editorState.perform(.moveUpAndModifySelection, layout: activeLayout, atlas: atlas)
            } else {
                editorState.perform(.moveToBeginningOfDocumentAndModifySelection)
            }
        case #selector(NSResponder.moveDownAndModifySelection(_:)):
            if isMultiline {
                editorState.perform(.moveDownAndModifySelection, layout: activeLayout, atlas: atlas)
            } else {
                editorState.perform(.moveToEndOfDocumentAndModifySelection)
            }
        case #selector(NSResponder.pageUp(_:)):
            guard isMultiline else { handled = false; break }
            editorState.perform(.pageUp, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.pageDown(_:)):
            guard isMultiline else { handled = false; break }
            editorState.perform(.pageDown, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveBackwardAndModifySelection(_:)):
            editorState.perform(.moveLeftAndModifySelection, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveForwardAndModifySelection(_:)):
            editorState.perform(.moveRightAndModifySelection, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveWordLeft(_:)), #selector(NSResponder.moveWordBackward(_:)):
            editorState.perform(.moveWordLeft, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveWordRight(_:)), #selector(NSResponder.moveWordForward(_:)):
            editorState.perform(.moveWordRight, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveWordLeftAndModifySelection(_:)), #selector(NSResponder.moveWordBackwardAndModifySelection(_:)):
            editorState.perform(.moveWordLeftAndModifySelection, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveWordRightAndModifySelection(_:)), #selector(NSResponder.moveWordForwardAndModifySelection(_:)):
            editorState.perform(.moveWordRightAndModifySelection, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)), #selector(NSResponder.moveToBeginningOfParagraph(_:)):
            editorState.perform(.moveToBeginningOfLine, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)), #selector(NSResponder.moveToEndOfParagraph(_:)):
            editorState.perform(.moveToEndOfLine, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveToBeginningOfDocument(_:)):
            editorState.perform(.moveToBeginningOfDocument, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveToEndOfDocument(_:)):
            editorState.perform(.moveToEndOfDocument, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)):
            editorState.perform(.moveToBeginningOfLineAndModifySelection, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)):
            editorState.perform(.moveToEndOfLineAndModifySelection, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)):
            editorState.perform(.moveToBeginningOfDocumentAndModifySelection, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)):
            editorState.perform(.moveToEndOfDocumentAndModifySelection, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteBackwardByDecomposingPreviousCharacter(_:)):
            editorState.perform(.deleteBackward, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.deleteForward(_:)):
            editorState.perform(.deleteForward, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.deleteWordBackward(_:)):
            editorState.perform(.deleteWordBackward, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.deleteWordForward(_:)):
            editorState.perform(.deleteWordForward, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.deleteToBeginningOfLine(_:)):
            editorState.perform(.deleteToBeginningOfLine, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.deleteToEndOfLine(_:)), #selector(NSResponder.deleteToEndOfParagraph(_:)):
            editorState.perform(.deleteToEndOfLine, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.yank(_:)):
            editorState.perform(.yank, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.transpose(_:)):
            editorState.perform(.transpose, layout: activeLayout, atlas: atlas)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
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
            if editorState.hasMarkedText {
                commitMarkedTextEnforcingMaxLength()
            }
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
        let newScale = CGFloat(max(0.75, ctx.textScale))
        let scaleChanged = abs(newScale - cachedTextScale) > 0.001
        cachedTextScale = newScale
        let effSize = effectiveFontSizePt
        let sizeChanged = scaleChanged || abs(textRect.width - lastTextAreaRectPt.width) > 0.5 || abs(textRect.height - lastTextAreaRectPt.height) > 0.5
        lastFieldRectPt = fieldRect
        lastTextAreaRectPt = textRect
        let clip = textRect

        if isMultiline, let layout = currentLayout(forWidth: textRect.width) {
            if sizeChanged {
                ensureCaretVisible()
            } else {
                let maxY = max(0, layout.totalHeightPt - Float(textRect.height))
                editorState.scrollY = max(0, min(maxY, editorState.scrollY))
                verticalScrollPt = CGFloat(editorState.scrollY)
            }

            let shown = displayString
            if shown.isEmpty {
                if !placeholder.isEmpty {
                    ctx.drawText(placeholder, xPt: Float(textRect.minX), yPt: Float(textRect.minY), role: fontRole, sizePt: effSize, color: placeholderColor, maxWidthPt: textRect.width, clipPt: clip, layer: layer, applyTextScale: false)
                }
            } else {
                // Multi-rect selection highlight across wrapped visual lines
                if isEditing && !editorState.selectionUTF16.isEmpty {
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, editorState.selectionUTF16.lowerBound)
                        let hi = min(line.utf16Range.upperBound, editorState.selectionUTF16.upperBound)
                        let crossesLineEnd = editorState.selectionUTF16.upperBound > line.utf16Range.upperBound
                            && editorState.selectionUTF16.lowerBound <= line.utf16Range.upperBound
                        guard hi > lo || crossesLineEnd else { continue }
                        let x0 = ctx.atlas.xOffset(in: line.text, utf16Index: max(0, lo - line.utf16Range.lowerBound), role: fontRole, sizePt: effSize)
                        let rawX1 = ctx.atlas.xOffset(in: line.text, utf16Index: max(0, hi - line.utf16Range.lowerBound), role: fontRole, sizePt: effSize)
                        let x1 = crossesLineEnd ? max(rawX1, x0 + 6) : rawX1
                        let y = textRect.minY + CGFloat(line.yPt) - verticalScrollPt
                        if y + CGFloat(line.heightPt) < textRect.minY - 4 || y > textRect.maxY + 4 { continue }
                        let selR = CGRect(x: textRect.minX + x0, y: y, width: max(3, x1 - x0), height: CGFloat(line.heightPt))
                        ctx.addRect(selR, radiusPt: 3, fill: selectionColor, clipPt: clip, layer: layer)
                    }
                }

                // Multi-line IME clause underlines
                if isEditing, let markedR = editorState.markedRangeUTF16, !markedR.isEmpty {
                    let clauses: [(range: Range<Int>, active: Bool)] = editorState.markedClauses.isEmpty
                        ? [(markedR, true)]
                        : editorState.markedClauses.map { ((markedR.lowerBound + $0.relativeUTF16Range.lowerBound)..<(markedR.lowerBound + $0.relativeUTF16Range.upperBound), $0.isActive) }
                    for clause in clauses {
                        let h: CGFloat = clause.active ? 2.0 : 1.0
                        let col = clause.active ? caretColor : SIMD4<Float>(textColor.x, textColor.y, textColor.z, 0.55)
                        for line in layout.lines {
                            let lo = max(line.utf16Range.lowerBound, clause.range.lowerBound)
                            let hi = min(line.utf16Range.upperBound, clause.range.upperBound)
                            guard hi > lo else { continue }
                            let x0 = ctx.atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: fontRole, sizePt: effSize)
                            let x1 = ctx.atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: fontRole, sizePt: effSize)
                            let y = textRect.minY + CGFloat(line.yPt) - verticalScrollPt + CGFloat(line.heightPt) - h - 1
                            if y + h < textRect.minY - 4 || y > textRect.maxY + 4 { continue }
                            ctx.addRect(CGRect(x: textRect.minX + x0, y: y, width: max(2, x1 - x0), height: h), fill: col, clipPt: clip, layer: layer)
                        }
                    }
                }

                // Visible wrapped visual lines
                for line in layout.lines {
                    let y = textRect.minY + CGFloat(line.yPt) - verticalScrollPt
                    if y + CGFloat(line.heightPt) < textRect.minY - 8 || y > textRect.maxY + 8 { continue }
                    if !line.text.isEmpty {
                        ctx.drawText(line.text, xPt: Float(textRect.minX), yPt: Float(y), role: fontRole, sizePt: effSize, color: textColor, clipPt: clip, layer: layer, applyTextScale: false)
                    }
                }
            }

            // Multiline caret
            if isEditing && caretVisible && editorState.selectionUTF16.isEmpty {
                let pt = layout.caretPoint(forUTF16: editorState.caretUTF16, atlas: ctx.atlas)
                let cx = textRect.minX + CGFloat(pt.xPt)
                let cy = textRect.minY + CGFloat(pt.yPt) - verticalScrollPt
                let caretR = CGRect(x: round(cx), y: cy + 1, width: 1.5, height: max(12, CGFloat(layout.lineHeightPt) - 2))
                ctx.addRect(caretR, radiusPt: 0.75, fill: caretColor, clipPt: clip, layer: layer)
            }
            return
        }

        if sizeChanged {
            ensureCaretVisible()
        }
        let textY = Float(textRect.midY - effSize * 0.58)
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
                ctx.drawText(placeholder, xPt: Float(textRect.minX), yPt: textY, role: fontRole, sizePt: effSize, color: placeholderColor, clipPt: clip, layer: layer, applyTextScale: false)
            }
        } else {
            ctx.drawText(shown, xPt: Float(originX), yPt: textY, role: fontRole, sizePt: effSize, color: textColor, clipPt: clip, layer: layer, applyTextScale: false)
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
