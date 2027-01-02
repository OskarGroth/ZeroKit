#if os(iOS)
import CoreGraphics
import Foundation
import UIKit
import ZeroKitCore

/// Ready-to-use `ZeroKitIOSMarkedTextInputDelegate` wrapping a pure-`ZeroKitCore` `TextFieldGroup`.
///
/// Return this delegate from your `ZeroKitIOSPageController.textInputDelegate` whenever
/// `group.focusedFieldID != nil` to get full multi-field `UITextInput` CJK IME, selection,
/// Cut/Copy/Paste, `isSecureTextEntry` password masking, and automatic `UIKeyboardType` /
/// `UIReturnKeyType` trait refresh across all fields in the group.
@MainActor
public final class ZeroKitIOSTextFieldGroupDelegate: ZeroKitIOSMarkedTextInputDelegate {
    public let group: TextFieldGroup
    public weak var canvasView: ZeroKitIOSCanvasView?

    private var lastTraitFieldID: String?

    public init(group: TextFieldGroup, canvasView: ZeroKitIOSCanvasView? = nil) {
        self.group = group
        self.canvasView = canvasView
    }

    /// Focuses `id` in `group` and automatically refreshes UIKit keyboard/secure traits on `canvasView`.
    @discardableResult
    public func focusField(_ id: String?, selectAll: Bool = false) -> Bool {
        let prevID = group.focusedFieldID
        let ok = group.focus(id, selectAll: selectAll)
        if prevID != group.focusedFieldID {
            syncTraitsIfNeeded()
        }
        canvasView?.requestRender(immediateWake: true)
        return ok
    }

    /// Refreshes UIKit's `UITextInputTraits` and `inputView` when entering, switching, or leaving fields
    /// (including `isSecure`, `keyboardKind`, or `returnKeyKind` transitions).
    public func syncTraitsIfNeeded() {
        let cur = group.focusedFieldID
        guard cur != lastTraitFieldID else { return }
        lastTraitFieldID = cur
        if cur != nil, let cv = canvasView, !cv.isFirstResponder {
            _ = cv.becomeFirstResponder()
        }
        canvasView?.refreshTextInputTraits()
    }

    // MARK: - ZeroKitIOSTextInputDelegate

    public var hasText: Bool {
        !(group.readActiveEditor()?.text.isEmpty ?? true)
    }

    public var isSecureTextEntry: Bool {
        group.focusedDescriptor?.isSecure ?? false
    }

    public var keyboardType: UIKeyboardType {
        switch group.focusedDescriptor?.keyboardKind ?? .default {
        case .default: return .default
        case .url: return .URL
        case .email: return .emailAddress
        case .number: return .numberPad
        case .ascii: return .asciiCapable
        case .webSearch: return .webSearch
        }
    }

    public var returnKeyType: UIReturnKeyType {
        switch group.focusedDescriptor?.returnKeyKind ?? .default {
        case .default: return .default
        case .done: return .done
        case .go: return .go
        case .next: return .next
        case .search: return .search
        case .send: return .send
        }
    }

    /// Adjusts `scrollX` / `scrollY` on the focused field so the caret remains inside the visible clip rect.
    public func ensureActiveCaretVisible() {
        guard let id = group.focusedFieldID,
              let desc = group.descriptor(for: id),
              let geom = group.renderedGeometry(for: id),
              let atlas = canvasView?.compositor.atlas else { return }
        let padX: CGFloat = geom.textPadXPt
        let padY: CGFloat = geom.textPadYPt ?? (desc.multiline ? 8 : 4)
        let innerW = max(12, Float(geom.rectPt.width - padX * 2 - geom.trailingInsetPt))
        let innerH = max(12, Float(geom.rectPt.height - padY * 2))
        let scaledSize = geom.layout.fontSizePt > 1 ? geom.layout.fontSizePt : UIFontMetrics.default.scaledValue(for: desc.fontSizePt)
        group.mutateEditor(id: id) { ed in
            let displayText = desc.isSecure ? String(repeating: "•", count: ed.text.utf16.count) : ed.text
            let layout = TextEditorLayout.compute(
                text: displayText,
                atlas: atlas,
                role: desc.fontRole,
                fontSizePt: scaledSize,
                lineHeightPt: geom.layout.lineHeightPt,
                maxWidthPt: innerW,
                multiline: desc.multiline
            )
            let pt = layout.caretPoint(forUTF16: ed.caretUTF16, atlas: atlas)
            if !desc.multiline {
                if pt.xPt - ed.scrollX > innerW - 6 {
                    ed.scrollX = max(0, pt.xPt - innerW + 16)
                } else if pt.xPt - ed.scrollX < 4 {
                    ed.scrollX = max(0, pt.xPt - 12)
                }
            } else {
                let lineH = max(12, geom.layout.lineHeightPt)
                if pt.yPt + lineH - ed.scrollY > innerH {
                    ed.scrollY = max(0, pt.yPt + lineH - innerH)
                } else if pt.yPt - ed.scrollY < 0 {
                    ed.scrollY = max(0, pt.yPt)
                }
            }
        }
    }

    public func insertText(_ text: String) {
        group.mutateActiveEditor { ed in
            ed.insertText(text)
        }
        ensureActiveCaretVisible()
        canvasView?.requestRender(immediateWake: true)
    }

    public func deleteBackward() {
        group.mutateActiveEditor { ed in
            ed.perform(.deleteBackward)
        }
        ensureActiveCaretVisible()
        canvasView?.requestRender(immediateWake: true)
    }

    public func handleReturnKey() {
        if let desc = group.focusedDescriptor, desc.multiline {
            group.mutateActiveEditor { ed in
                ed.insertText("\n")
            }
            ensureActiveCaretVisible()
        } else if group.focusedDescriptor?.returnKeyKind == .next {
            _ = group.focusNext(wrap: false, selectAll: false)
            syncTraitsIfNeeded()
        } else {
            group.submitFocused()
        }
        canvasView?.requestRender(immediateWake: true)
    }

    // MARK: - ZeroKitIOSMarkedTextInputDelegate

    public var currentText: String {
        group.readActiveEditor()?.text ?? ""
    }

    public var selectedRangeUTF16: NSRange {
        get {
            guard let ed = group.readActiveEditor() else { return NSRange(location: 0, length: 0) }
            return NSRange(location: ed.selectionUTF16.lowerBound, length: ed.selectionUTF16.count)
        }
        set {
            guard newValue.location != NSNotFound else { return }
            group.mutateActiveEditor { ed in
                let len = ed.utf16Length
                let lo = max(0, min(len, newValue.location))
                let hi = max(lo, min(len, lo + max(0, newValue.length)))
                ed.setSelection(utf16Range: lo..<hi, anchor: lo)
            }
            ensureActiveCaretVisible()
        }
    }

    public var markedRangeUTF16: NSRange? {
        guard let mr = group.readActiveEditor()?.markedRangeUTF16, !mr.isEmpty else { return nil }
        return NSRange(location: mr.lowerBound, length: mr.count)
    }

    public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        let str = markedText ?? ""
        let selLo = max(0, selectedRange.location == NSNotFound ? (str as NSString).length : selectedRange.location)
        let selHi = selLo + max(0, selectedRange.length)
        group.mutateActiveEditor { ed in
            ed.setMarkedText(str, selectedRangeRelative: selLo..<selHi)
        }
        ensureActiveCaretVisible()
        canvasView?.requestRender(immediateWake: true)
    }

    public func unmarkText() {
        group.mutateActiveEditor { $0.unmarkText() }
        ensureActiveCaretVisible()
        canvasView?.requestRender(immediateWake: true)
    }

    public func replaceUTF16Range(_ range: NSRange, withText text: String) {
        guard range.location != NSNotFound else {
            insertText(text)
            return
        }
        let lo = max(0, range.location)
        let hi = lo + max(0, range.length)
        group.mutateActiveEditor { ed in
            ed.insertText(text, replacementRangeUTF16: lo..<hi)
        }
        ensureActiveCaretVisible()
        canvasView?.requestRender(immediateWake: true)
    }

    public func caretRectInViewPt(forUTF16Offset offset: Int) -> CGRect {
        guard let id = group.focusedFieldID,
              let geom = group.renderedGeometry(for: id),
              let ed = group.editorState(for: id),
              let atlas = canvasView?.compositor.atlas else {
            return .zero
        }
        let clamped = max(0, min(ed.utf16Length, offset))
        let pt = geom.layout.caretPoint(forUTF16: clamped, atlas: atlas)
        let padX: CGFloat = geom.textPadXPt
        let padY: CGFloat = geom.textPadYPt ?? ((group.focusedDescriptor?.multiline == true)
            ? 8
            : max(2, (geom.rectPt.height - CGFloat(geom.layout.lineHeightPt)) * 0.5))
        return CGRect(
            x: geom.rectPt.minX + padX + CGFloat(pt.xPt - ed.scrollX),
            y: geom.rectPt.minY + padY + CGFloat(pt.yPt - ed.scrollY),
            width: 2,
            height: max(12, CGFloat(geom.layout.lineHeightPt))
        )
    }

    public func closestUTF16Offset(toViewPt pointPt: CGPoint) -> Int {
        guard let id = group.focusedFieldID,
              let geom = group.renderedGeometry(for: id),
              let ed = group.editorState(for: id),
              let atlas = canvasView?.compositor.atlas else {
            return 0
        }
        let padX: CGFloat = geom.textPadXPt
        let padY: CGFloat = geom.textPadYPt ?? ((group.focusedDescriptor?.multiline == true)
            ? 8
            : max(2, (geom.rectPt.height - CGFloat(geom.layout.lineHeightPt)) * 0.5))
        let localPt = CGPoint(
            x: pointPt.x - geom.rectPt.minX - padX + CGFloat(ed.scrollX),
            y: pointPt.y - geom.rectPt.minY - padY + CGFloat(ed.scrollY)
        )
        return geom.layout.utf16Offset(atLocalPoint: localPt, atlas: atlas)
    }

    public func selectionRectsInViewPt(forUTF16Range range: NSRange) -> [CGRect] {
        selectionFragmentsInViewPt(forUTF16Range: range).map(\.rect)
    }

    public func selectionFragmentsInViewPt(forUTF16Range range: NSRange) -> [ZeroKitIOSTextSelectionFragment] {
        guard let id = group.focusedFieldID,
              let geom = group.renderedGeometry(for: id),
              let ed = group.editorState(for: id),
              let atlas = canvasView?.compositor.atlas else {
            return []
        }
        let safe = zkSafeScalarRange(range, in: ed.text)
        guard safe.length > 0 else { return [] }
        let selStart = safe.location
        let selEnd = safe.location + safe.length
        let padX: CGFloat = geom.textPadXPt
        let padY: CGFloat = geom.textPadYPt ?? ((group.focusedDescriptor?.multiline == true)
            ? 8
            : max(2, (geom.rectPt.height - CGFloat(geom.layout.lineHeightPt)) * 0.5))
        let layout = geom.layout
        let isRTL = (canvasView?.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        var fragments: [ZeroKitIOSTextSelectionFragment] = []

        for (lineIdx, line) in layout.lines.enumerated() {
            let lineLo = line.utf16Range.lowerBound
            let lineHi = line.utf16Range.upperBound
            let overlapLo = max(selStart, lineLo)
            let overlapHi = min(selEnd, lineHi)
            let nextLineLo = (lineIdx + 1 < layout.lines.count) ? layout.lines[lineIdx + 1].utf16Range.lowerBound : ed.utf16Length
            let isSoftWrap = (lineIdx + 1 < layout.lines.count) && (nextLineLo == lineHi)
            let hasHardNewline = !isSoftWrap && (nextLineLo > lineHi)
            let lineEndWithNewline = hasHardNewline ? nextLineLo : lineHi
            let includesNewline = hasHardNewline && (selStart <= lineHi && selEnd > lineHi)
            guard overlapLo < overlapHi || includesNewline else { continue }
            let localStart = max(0, overlapLo - lineLo)
            let localEnd = max(localStart, overlapHi - lineLo)
            let x0 = atlas.xOffset(in: line.text, utf16Index: localStart, role: layout.role, sizePt: layout.fontSizePt)
            let x1 = atlas.xOffset(in: line.text, utf16Index: localEnd, role: layout.role, sizePt: layout.fontSizePt)
            let minX = min(x0, x1)
            let spanW = abs(x1 - x0)
            let rectW = max(2, includesNewline ? max(spanW, 6) : spanW)
            let rawRect = CGRect(
                x: geom.rectPt.minX + padX + minX - CGFloat(ed.scrollX),
                y: geom.rectPt.minY + padY + CGFloat(line.yPt - ed.scrollY),
                width: rectW,
                height: max(12, CGFloat(line.heightPt))
            )
            let clipped = rawRect.intersection(geom.rectPt)
            guard !clipped.isNull && !clipped.isEmpty else { continue }
            let containsStart = selStart >= lineLo && (isSoftWrap ? selStart < lineHi : selStart <= lineHi)
            let containsEnd = isSoftWrap
                ? (selEnd > lineLo && selEnd <= lineHi)
                : (selEnd >= lineLo && selEnd <= lineEndWithNewline)
            fragments.append(ZeroKitIOSTextSelectionFragment(
                rect: clipped,
                isRTL: isRTL,
                containsStart: containsStart,
                containsEnd: containsEnd
            ))
        }
        return fragments
    }
}
#endif
