#if os(iOS)
import CoreGraphics
import Foundation
import UIKit
import ZeroKitCore

/// Annotated per-line or per-run selection geometry fragment supporting multiline & RTL text.
public struct ZeroKitIOSTextSelectionFragment: Equatable, Sendable {
    public let rect: CGRect
    public let isRTL: Bool
    public let containsStart: Bool
    public let containsEnd: Bool

    public init(rect: CGRect, isRTL: Bool = false, containsStart: Bool, containsEnd: Bool) {
        self.rect = rect
        self.isRTL = isRTL
        self.containsStart = containsStart
        self.containsEnd = containsEnd
    }
}

/// Optional full `UITextInput` marked-text / CJK IME / selection delegate extending `ZeroKitIOSTextInputDelegate`.
/// Conform your controller's text delegate to this protocol for native iOS CJK IME, dead keys,
/// Dictation, caret geometry, tap-to-position, and `UIEditMenuInteraction` Cut/Copy/Paste/Select All.
@MainActor
public protocol ZeroKitIOSMarkedTextInputDelegate: ZeroKitIOSTextInputDelegate {
    var currentText: String { get }
    var selectedRangeUTF16: NSRange { get set }
    var markedRangeUTF16: NSRange? { get }
    func setMarkedText(_ markedText: String?, selectedRange: NSRange)
    func unmarkText()
    func replaceUTF16Range(_ range: NSRange, withText text: String)
    func caretRectInViewPt(forUTF16Offset offset: Int) -> CGRect
    func selectionRectsInViewPt(forUTF16Range range: NSRange) -> [CGRect]
    func selectionFragmentsInViewPt(forUTF16Range range: NSRange) -> [ZeroKitIOSTextSelectionFragment]
    func closestUTF16Offset(toViewPt pointPt: CGPoint) -> Int
    func handleCopy() -> String?
    func handleCut() -> String?
    func handlePaste(_ text: String)
    func handleSelectAll()
}

private func zkClampScalarBoundaryUTF16(_ rawOffset: Int, in ns: NSString) -> Int {
    let len = ns.length
    let c = max(0, min(len, rawOffset))
    guard c > 0, c < len else { return c }
    let unit = ns.character(at: c)
    // Low surrogate in [0xDC00...0xDFFF] -> snap back to lead surrogate
    if unit >= 0xDC00 && unit <= 0xDFFF {
        let prev = ns.character(at: c - 1)
        if prev >= 0xD800 && prev <= 0xDBFF {
            return c - 1
        }
    }
    return c
}

internal func zkSafeScalarRange(_ range: NSRange, in text: String) -> NSRange {
    let ns = text as NSString
    let len = ns.length
    guard range.location != NSNotFound else { return NSRange(location: len, length: 0) }
    let rawLoc = max(0, min(len, range.location))
    let rawLen = max(0, range.length)
    let (sum, overflow) = rawLoc.addingReportingOverflow(rawLen)
    let rawEnd = overflow ? len : min(len, sum)
    let lo = zkClampScalarBoundaryUTF16(rawLoc, in: ns)
    let hi: Int
    if rawEnd == rawLoc {
        hi = lo
    } else {
        var snappedHi = zkClampScalarBoundaryUTF16(rawEnd, in: ns)
        if snappedHi < rawEnd && rawEnd < len {
            snappedHi = min(len, rawEnd + 1)
        }
        hi = max(lo, snappedHi)
    }
    return NSRange(location: lo, length: hi - lo)
}

public extension ZeroKitIOSMarkedTextInputDelegate {
    func selectionRectsInViewPt(forUTF16Range range: NSRange) -> [CGRect] {
        let safe = zkSafeScalarRange(range, in: currentText)
        guard safe.length > 0 else { return [] }
        let startR = caretRectInViewPt(forUTF16Offset: safe.location)
        let endR = caretRectInViewPt(forUTF16Offset: safe.location + safe.length)
        // Guard against narrow vertical strips when multiline carets share X on different lines.
        if abs(startR.minY - endR.minY) > max(startR.height, endR.height) * 0.5 {
            return [startR, endR].filter { !$0.isNull && !$0.isEmpty }
        }
        let union = startR.union(endR)
        return union.isNull || union.isEmpty ? [] : [union]
    }
    func selectionFragmentsInViewPt(forUTF16Range range: NSRange) -> [ZeroKitIOSTextSelectionFragment] {
        let rects = selectionRectsInViewPt(forUTF16Range: range).filter { !$0.isNull && !$0.isEmpty }
        return rects.enumerated().map { idx, r in
            ZeroKitIOSTextSelectionFragment(rect: r, isRTL: false, containsStart: idx == 0, containsEnd: idx == rects.count - 1)
        }
    }
    func handleCopy() -> String? {
        guard !isSecureTextEntry else { return nil }
        let ns = currentText as NSString
        let safe = zkSafeScalarRange(selectedRangeUTF16, in: currentText)
        return safe.length > 0 ? ns.substring(with: safe) : nil
    }
    func handleCut() -> String? {
        guard !isSecureTextEntry else { return nil }
        let ns = currentText as NSString
        let safe = zkSafeScalarRange(selectedRangeUTF16, in: currentText)
        guard safe.length > 0 else { return nil }
        let copied = ns.substring(with: safe)
        replaceUTF16Range(safe, withText: "")
        return copied
    }
    func handlePaste(_ text: String) {
        let safe = zkSafeScalarRange(selectedRangeUTF16, in: currentText)
        replaceUTF16Range(safe, withText: text)
    }
    func handleSelectAll() {
        selectedRangeUTF16 = NSRange(location: 0, length: (currentText as NSString).length)
    }
}

/// UTF-16 offset position backing `ZeroKitIOSCanvasView`'s `UITextInput` conformance.
public final class ZeroKitIOSTextPosition: UITextPosition {
    public let offset: Int
    public init(offset: Int) {
        self.offset = max(0, offset)
        super.init()
    }
}

/// UTF-16 range backing `ZeroKitIOSCanvasView`'s `UITextInput` conformance.
public final class ZeroKitIOSTextRange: UITextRange {
    public let startPos: ZeroKitIOSTextPosition
    public let endPos: ZeroKitIOSTextPosition

    public init(location: Int, length: Int) {
        let s = max(0, location)
        let safeLen = max(0, length)
        let (endVal, overflow) = s.addingReportingOverflow(safeLen)
        let e = overflow ? Int.max : max(s, endVal)
        self.startPos = ZeroKitIOSTextPosition(offset: s)
        self.endPos = ZeroKitIOSTextPosition(offset: e)
        super.init()
    }

    public init(start: ZeroKitIOSTextPosition, end: ZeroKitIOSTextPosition) {
        if start.offset <= end.offset {
            self.startPos = start
            self.endPos = end
        } else {
            self.startPos = end
            self.endPos = start
        }
        super.init()
    }

    public override var start: UITextPosition { startPos }
    public override var end: UITextPosition { endPos }
    public override var isEmpty: Bool { startPos.offset == endPos.offset }
    public var nsRange: NSRange { NSRange(location: startPos.offset, length: max(0, endPos.offset - startPos.offset)) }
}

/// Concrete `UITextSelectionRect` backing `ZeroKitIOSCanvasView.selectionRects(for:)`.
public final class ZeroKitIOSTextSelectionRect: UITextSelectionRect {
    private let _rect: CGRect
    private let _writingDirection: NSWritingDirection
    private let _containsStart: Bool
    private let _containsEnd: Bool
    private let _isVertical: Bool

    public init(
        rect: CGRect,
        writingDirection: NSWritingDirection = .leftToRight,
        containsStart: Bool,
        containsEnd: Bool,
        isVertical: Bool = false
    ) {
        self._rect = rect
        self._writingDirection = writingDirection
        self._containsStart = containsStart
        self._containsEnd = containsEnd
        self._isVertical = isVertical
        super.init()
    }

    public override var rect: CGRect { _rect }
    public override var writingDirection: NSWritingDirection { _writingDirection }
    public override var containsStart: Bool { _containsStart }
    public override var containsEnd: Bool { _containsEnd }
    public override var isVertical: Bool { _isVertical }
}

// MARK: - Full UITextInput (CJK IME, Marked Text, Selection, Caret Geometry & Edit Menu)

public extension ZeroKitIOSCanvasView {
    private var markedDelegate: ZeroKitIOSMarkedTextInputDelegate? {
        controller?.textInputDelegate as? ZeroKitIOSMarkedTextInputDelegate
    }

    private var currentTextLengthUTF16: Int {
        guard let md = markedDelegate else { return 0 }
        return (md.currentText as NSString).length
    }

    /// Presents the native iOS/iPadOS `UIEditMenuInteraction` (Cut / Copy / Paste / Select All) at `sourcePointPt`.
    func showEditMenu(at sourcePointPt: CGPoint) {
        let config = UIEditMenuConfiguration(identifier: nil, sourcePoint: sourcePointPt)
        editMenuInteraction?.presentEditMenu(with: config)
    }

    /// Wraps a non-UIKit programmatic text/selection mutation so UIKit's `inputDelegate` stays synchronized.
    func notifyProgrammaticTextChange(textChanged: Bool = true, selectionChanged: Bool = true, _ mutation: () -> Void) {
        if textChanged { _inputDelegate?.textWillChange(self) }
        if selectionChanged { _inputDelegate?.selectionWillChange(self) }
        mutation()
        if selectionChanged { _inputDelegate?.selectionDidChange(self) }
        if textChanged { _inputDelegate?.textDidChange(self) }
        requestRender(immediateWake: true)
    }

    func text(in range: UITextRange) -> String? {
        guard let md = markedDelegate, let r = range as? ZeroKitIOSTextRange else { return nil }
        let safe = zkSafeScalarRange(r.nsRange, in: md.currentText)
        if effectiveSecureTextEntry {
            // Preserve exact UTF-16 length parity with UITextPosition offsets while never exposing plaintext.
            return String(repeating: "•", count: safe.length)
        }
        return (md.currentText as NSString).substring(with: safe)
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard let md = markedDelegate, let r = range as? ZeroKitIOSTextRange else { return }
        let safe = zkSafeScalarRange(r.nsRange, in: md.currentText)
        // Per Apple UITextInput docs, do NOT echo inputDelegate text/selection notifications on UIKit-originated edits.
        md.replaceUTF16Range(safe, withText: text)
        requestRender(immediateWake: true)
    }

    var selectedTextRange: UITextRange? {
        get {
            guard let md = markedDelegate else { return nil }
            let safe = zkSafeScalarRange(md.selectedRangeUTF16, in: md.currentText)
            return ZeroKitIOSTextRange(location: safe.location, length: safe.length)
        }
        set {
            guard let md = markedDelegate, let r = newValue as? ZeroKitIOSTextRange else { return }
            let safe = zkSafeScalarRange(r.nsRange, in: md.currentText)
            md.selectedRangeUTF16 = safe
            requestRender(immediateWake: true)
        }
    }

    var markedTextRange: UITextRange? {
        guard let md = markedDelegate, let mr = md.markedRangeUTF16, mr.location != NSNotFound, mr.length > 0 else {
            return nil
        }
        let safe = zkSafeScalarRange(mr, in: md.currentText)
        guard safe.length > 0 else { return nil }
        return ZeroKitIOSTextRange(location: safe.location, length: safe.length)
    }

    var markedTextStyle: [NSAttributedString.Key: Any]? {
        get { _markedTextStyle }
        set { _markedTextStyle = newValue }
    }

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        guard let md = markedDelegate else { return }
        if effectiveSecureTextEntry {
            // Never store provisional IME text in a secure field; notify UIKit's inputDelegate so
            // CJK IME engines reset their composition state instead of leaving a ghost underline.
            _inputDelegate?.textWillChange(self)
            _inputDelegate?.selectionWillChange(self)
            md.unmarkText()
            _inputDelegate?.selectionDidChange(self)
            _inputDelegate?.textDidChange(self)
            requestRender(immediateWake: true)
            return
        }
        let markedLen = ((markedText ?? "") as NSString).length
        let clampedSel = zkSafeScalarRange(selectedRange, in: markedText ?? "")
        let boundedSel = NSRange(
            location: min(markedLen, clampedSel.location),
            length: min(max(0, markedLen - clampedSel.location), clampedSel.length)
        )
        md.setMarkedText(markedText, selectedRange: boundedSel)
        requestRender(immediateWake: true)
    }

    func unmarkText() {
        guard let md = markedDelegate else { return }
        md.unmarkText()
        requestRender(immediateWake: true)
    }

    var beginningOfDocument: UITextPosition { ZeroKitIOSTextPosition(offset: 0) }
    var endOfDocument: UITextPosition { ZeroKitIOSTextPosition(offset: currentTextLengthUTF16) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let a = fromPosition as? ZeroKitIOSTextPosition, let b = toPosition as? ZeroKitIOSTextPosition else {
            return nil
        }
        let len = currentTextLengthUTF16
        let clampedA: Int
        let clampedB: Int
        if let md = markedDelegate {
            let ns = md.currentText as NSString
            clampedA = zkClampScalarBoundaryUTF16(a.offset, in: ns)
            clampedB = zkClampScalarBoundaryUTF16(b.offset, in: ns)
        } else {
            clampedA = max(0, min(len, a.offset))
            clampedB = max(0, min(len, b.offset))
        }
        return ZeroKitIOSTextRange(
            start: ZeroKitIOSTextPosition(offset: clampedA),
            end: ZeroKitIOSTextPosition(offset: clampedB)
        )
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let p = position as? ZeroKitIOSTextPosition else { return nil }
        let (rawTarget, overflow) = p.offset.addingReportingOverflow(offset)
        let len = currentTextLengthUTF16
        guard !overflow, rawTarget >= 0, rawTarget <= len else { return nil }
        guard let md = markedDelegate else {
            return ZeroKitIOSTextPosition(offset: rawTarget)
        }
        let ns = md.currentText as NSString
        var snapped = zkClampScalarBoundaryUTF16(rawTarget, in: ns)
        if offset > 0 && snapped < rawTarget {
            // Forward stepping landed inside a surrogate pair: advance cleanly past the trailing low surrogate.
            snapped = min(len, rawTarget + 1)
        }
        return ZeroKitIOSTextPosition(offset: snapped)
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left:
            guard offset != Int.min else { return nil }
            return self.position(from: position, offset: -offset)
        case .right:
            return self.position(from: position, offset: offset)
        case .up, .down:
            guard let p = position as? ZeroKitIOSTextPosition, let md = markedDelegate, offset >= 0 else {
                return nil
            }
            if offset == 0 { return p }
            let startRect = md.caretRectInViewPt(forUTF16Offset: p.offset)
            let lineH = max(12.0, startRect.height)
            let dy = (direction == .up ? -1.0 : 1.0) * lineH * CGFloat(offset)
            let targetPt = CGPoint(x: startRect.midX, y: startRect.midY + dy)
            let rawOff = md.closestUTF16Offset(toViewPt: targetPt)
            let snapped = zkClampScalarBoundaryUTF16(rawOff, in: md.currentText as NSString)
            return ZeroKitIOSTextPosition(offset: snapped)
        @unknown default:
            return self.position(from: position, offset: offset)
        }
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        guard let a = position as? ZeroKitIOSTextPosition, let b = other as? ZeroKitIOSTextPosition else {
            return .orderedSame
        }
        if a.offset < b.offset { return .orderedAscending }
        if a.offset > b.offset { return .orderedDescending }
        return .orderedSame
    }

    func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
        guard let a = from as? ZeroKitIOSTextPosition, let b = toPosition as? ZeroKitIOSTextPosition else {
            return 0
        }
        let (diff, overflow) = b.offset.subtractingReportingOverflow(a.offset)
        return overflow ? 0 : diff
    }

    var inputDelegate: UITextInputDelegate? {
        get { _inputDelegate }
        set { _inputDelegate = newValue }
    }

    var tokenizer: UITextInputTokenizer { _tokenizer }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        guard let r = range as? ZeroKitIOSTextRange else { return nil }
        switch direction {
        case .left, .up: return r.startPos
        case .right, .down: return r.endPos
        @unknown default: return r.endPos
        }
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let p = position as? ZeroKitIOSTextPosition else { return nil }
        let len = currentTextLengthUTF16
        let clamped = max(0, min(len, p.offset))
        switch direction {
        case .left, .up:
            return ZeroKitIOSTextRange(location: 0, length: clamped)
        case .right, .down:
            return ZeroKitIOSTextRange(location: clamped, length: max(0, len - clamped))
        @unknown default:
            return ZeroKitIOSTextRange(location: clamped, length: 0)
        }
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection) -> NSWritingDirection {
        effectiveUserInterfaceLayoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
    }

    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    func firstRect(for range: UITextRange) -> CGRect {
        guard let md = markedDelegate, let r = range as? ZeroKitIOSTextRange else { return .zero }
        let safe = zkSafeScalarRange(r.nsRange, in: md.currentText)
        if safe.length > 0 {
            let validFrags = md.selectionFragmentsInViewPt(forUTF16Range: safe).filter { !$0.rect.isNull && !$0.rect.isEmpty }
            if let startFrag = validFrags.first(where: { $0.containsStart }) ?? validFrags.first {
                return startFrag.rect
            }
        }
        return md.caretRectInViewPt(forUTF16Offset: safe.location)
    }

    func caretRect(for position: UITextPosition) -> CGRect {
        guard let md = markedDelegate, let p = position as? ZeroKitIOSTextPosition else { return .zero }
        let clamped = zkClampScalarBoundaryUTF16(p.offset, in: md.currentText as NSString)
        return md.caretRectInViewPt(forUTF16Offset: clamped)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        guard let md = markedDelegate, let r = range as? ZeroKitIOSTextRange else { return [] }
        let safe = zkSafeScalarRange(r.nsRange, in: md.currentText)
        guard safe.length > 0 else { return [] }
        let frags = md.selectionFragmentsInViewPt(forUTF16Range: safe).filter { !$0.rect.isNull && !$0.rect.isEmpty }
        guard !frags.isEmpty else { return [] }
        return frags.map { frag in
            ZeroKitIOSTextSelectionRect(
                rect: frag.rect,
                writingDirection: frag.isRTL ? .rightToLeft : .leftToRight,
                containsStart: frag.containsStart,
                containsEnd: frag.containsEnd,
                isVertical: false
            )
        }
    }

    func closestPosition(to point: CGPoint) -> UITextPosition? {
        guard let md = markedDelegate else { return ZeroKitIOSTextPosition(offset: 0) }
        let clamped = zkClampScalarBoundaryUTF16(md.closestUTF16Offset(toViewPt: point), in: md.currentText as NSString)
        return ZeroKitIOSTextPosition(offset: clamped)
    }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
        guard let md = markedDelegate,
              let r = range as? ZeroKitIOSTextRange,
              let pos = closestPosition(to: point) as? ZeroKitIOSTextPosition else {
            return nil
        }
        let safe = zkSafeScalarRange(r.nsRange, in: md.currentText)
        let clamped = max(safe.location, min(safe.location + safe.length, pos.offset))
        return ZeroKitIOSTextPosition(offset: zkClampScalarBoundaryUTF16(clamped, in: md.currentText as NSString))
    }

    func characterRange(at point: CGPoint) -> UITextRange? {
        guard let md = markedDelegate,
              let pos = closestPosition(to: point) as? ZeroKitIOSTextPosition else {
            return nil
        }
        let ns = md.currentText as NSString
        guard ns.length > 0 else {
            return ZeroKitIOSTextRange(location: 0, length: 0)
        }
        let idx = min(ns.length - 1, max(0, pos.offset))
        let composed = ns.rangeOfComposedCharacterSequence(at: idx)
        return ZeroKitIOSTextRange(location: composed.location, length: composed.length)
    }

    // MARK: - Standard Responder Edit Actions (Cut / Copy / Paste / Select All)

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if let md = markedDelegate {
            let safeSel = zkSafeScalarRange(md.selectedRangeUTF16, in: md.currentText)
            if action == #selector(copy(_:)) || action == #selector(cut(_:)) {
                return !effectiveSecureTextEntry && safeSel.length > 0
            }
            if action == #selector(paste(_:)) {
                return UIPasteboard.general.hasStrings
            }
            if action == #selector(selectAll(_:)) {
                return !md.currentText.isEmpty
            }
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func copy(_ sender: Any?) {
        guard let md = markedDelegate, !effectiveSecureTextEntry else { return }
        if let s = md.handleCopy() {
            UIPasteboard.general.string = s
        }
    }

    override func cut(_ sender: Any?) {
        guard let md = markedDelegate, !effectiveSecureTextEntry else { return }
        _inputDelegate?.textWillChange(self)
        _inputDelegate?.selectionWillChange(self)
        if let s = md.handleCut() {
            UIPasteboard.general.string = s
        }
        _inputDelegate?.selectionDidChange(self)
        _inputDelegate?.textDidChange(self)
        requestRender(immediateWake: true)
    }

    override func paste(_ sender: Any?) {
        guard let md = markedDelegate, let s = UIPasteboard.general.string else { return }
        _inputDelegate?.textWillChange(self)
        _inputDelegate?.selectionWillChange(self)
        md.handlePaste(s)
        _inputDelegate?.selectionDidChange(self)
        _inputDelegate?.textDidChange(self)
        requestRender(immediateWake: true)
    }

    override func selectAll(_ sender: Any?) {
        guard let md = markedDelegate else { return }
        _inputDelegate?.selectionWillChange(self)
        md.handleSelectAll()
        _inputDelegate?.selectionDidChange(self)
        requestRender(immediateWake: true)
    }

    // MARK: - iPadOS / Hardware Keyboard Routing (`pressesBegan` -> `ZeroKitCore.KeyEvent`)

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled: Set<UIPress> = []
        var handledAny = false
        for press in presses {
            guard let uiKey = press.key else {
                unhandled.insert(press)
                continue
            }
            var mods: KeyModifiers = []
            if uiKey.modifierFlags.contains(.command) { mods.insert(.command) }
            if uiKey.modifierFlags.contains(.shift) { mods.insert(.shift) }
            if uiKey.modifierFlags.contains(.alternate) { mods.insert(.option) }
            if uiKey.modifierFlags.contains(.control) { mods.insert(.control) }
            let keyCode = Self.mapUIKeyCode(uiKey)
            let keyEvent = KeyEvent(
                keyCode: keyCode,
                characters: uiKey.characters,
                charactersIgnoringModifiers: uiKey.charactersIgnoringModifiers,
                modifiers: mods
            )
            if controller?.handleKeyDown(keyEvent) == true {
                handledAny = true
            } else if keyCode == 48, let scene = lastScene {
                let backward = mods.contains(.shift)
                if let nextID = FocusCoordinator.nextTabFocus(
                    in: scene,
                    currentID: focusedElementID,
                    backward: backward,
                    minZOrder: controller?.modalMinZOrder,
                    requireVisibleGeometry: true
                ) {
                    focusedElementID = nextID
                    handledAny = true
                } else {
                    unhandled.insert(press)
                }
            } else if controller?.textInputDelegate == nil, let scene = lastScene, let fid = focusedElementID,
                      let next = FocusCoordinator.resolveKey(
                          keyEvent,
                          in: scene,
                          focusedID: fid,
                          typeahead: &focusTypeahead,
                          now: press.timestamp,
                          isRTL: effectiveUserInterfaceLayoutDirection == .rightToLeft,
                          minZOrder: controller?.modalMinZOrder
                      ) {
                focusedElementID = next.region.id
                if next.activates {
                    controller?.handleTap(id: next.region.actionID, pointPt: next.region.screenCenterPt)
                }
                handledAny = true
            } else if (keyCode == 36 || keyCode == 49),
                      controller?.textInputDelegate == nil,
                      let scene = lastScene,
                      let fid = focusedElementID,
                      let region = scene.hitRegions.first(where: { r in
                          guard r.id == fid && r.isEnabled else { return false }
                          if let minZ = controller?.modalMinZOrder, r.zOrder < minZ { return false }
                          return true
                      }) {
                controller?.handleTap(id: region.actionID, pointPt: region.screenCenterPt)
                handledAny = true
            } else {
                unhandled.insert(press)
            }
        }
        if handledAny {
            requestRender(immediateWake: true)
        }
        if !unhandled.isEmpty {
            super.pressesBegan(unhandled, with: event)
        }
    }

    /// Maps iPadOS/iOS hardware `UIKeyboardHIDUsage` codes to canonical macOS virtual key codes
    /// so `ShortcutRouter` & pure-`ZeroKitCore` controllers handle hardware keyboards identically on both OSes.
    private static func mapUIKeyCode(_ uiKey: UIKey) -> UInt16 {
        switch uiKey.keyCode {
        case .keyboardReturnOrEnter, .keypadEnter: return 36
        case .keyboardEscape: return 53
        case .keyboardDeleteOrBackspace: return 51
        case .keyboardDeleteForward: return 117
        case .keyboardTab: return 48
        case .keyboardSpacebar: return 49
        case .keyboardLeftArrow: return 123
        case .keyboardRightArrow: return 124
        case .keyboardDownArrow: return 125
        case .keyboardUpArrow: return 126
        case .keyboardHome: return 115
        case .keyboardEnd: return 119
        case .keyboardPageUp: return 116
        case .keyboardPageDown: return 121
        default: return 0xFFFF
        }
    }
}

/// Adapter bridging a pure-`ZeroKitCore` `ZeroKitSceneController` onto iOS `ZeroKitIOSPageController`.
@MainActor
public final class ZeroKitIOSSceneControllerAdapter: ZeroKitIOSPageController {
    public let sceneController: ZeroKitSceneController
    internal weak var hostView: ZeroKitIOSCanvasView? {
        didSet {
            textFieldGroupDelegate?.canvasView = hostView
            syncTextInputFocusIfNeeded()
        }
    }
    private var activeTouchID: ObjectIdentifier?
    private var textFieldGroupDelegate: ZeroKitIOSTextFieldGroupDelegate?
    private weak var lastSyncedGroup: TextFieldGroup?
    private var lastSyncedFieldID: String?
    private var lastSyncedSecure: Bool = false
    private var lastSyncedKeyboardKind: TextFieldKeyboardKind = .default
    private var lastSyncedReturnKeyKind: TextFieldReturnKeyKind = .default

    public init(_ sceneController: ZeroKitSceneController) {
        self.sceneController = sceneController
    }

    public var textInputDelegate: ZeroKitIOSTextInputDelegate? {
        guard let group = sceneController.textFieldGroup, group.focusedFieldID != nil else { return nil }
        if textFieldGroupDelegate?.group !== group {
            textFieldGroupDelegate = ZeroKitIOSTextFieldGroupDelegate(group: group, canvasView: hostView)
        } else {
            textFieldGroupDelegate?.canvasView = hostView
        }
        return textFieldGroupDelegate
    }

    /// Synchronizes UIKit's first-responder state, software keyboard `inputView`, and `UITextInputTraits`
    /// whenever the wrapped pure-`ZeroKitCore` `sceneController.textFieldGroup` enters, switches, or leaves focus.
    public func syncTextInputFocusIfNeeded() {
        guard let host = hostView, host.controller === self else { return }
        let group = sceneController.textFieldGroup
        let fid = group?.focusedFieldID
        let desc = group?.focusedDescriptor
        let sec = desc?.isSecure ?? false
        let kb = desc?.keyboardKind ?? .default
        let rk = desc?.returnKeyKind ?? .default
        let needsResponder = (fid != nil && host.window != nil && !host.isFirstResponder)

        let changed = (group !== lastSyncedGroup)
            || (fid != lastSyncedFieldID)
            || (sec != lastSyncedSecure)
            || (kb != lastSyncedKeyboardKind)
            || (rk != lastSyncedReturnKeyKind)
            || needsResponder
        guard changed else { return }

        lastSyncedGroup = group
        lastSyncedFieldID = fid
        lastSyncedSecure = sec
        lastSyncedKeyboardKind = kb
        lastSyncedReturnKeyKind = rk

        if let group, fid != nil {
            if textFieldGroupDelegate?.group !== group {
                textFieldGroupDelegate = ZeroKitIOSTextFieldGroupDelegate(group: group, canvasView: host)
            } else {
                textFieldGroupDelegate?.canvasView = host
            }
            if host.window != nil && !host.isFirstResponder {
                _ = host.becomeFirstResponder()
            }
            host.refreshTextInputTraits()
        } else {
            host.refreshTextInputTraits()
        }
    }

    public func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
        let anim = sceneController.step(dt: dt, viewportPt: viewportPt, now: now)
        syncTextInputFocusIfNeeded()
        return anim
    }

    public func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        safeArea: UIEdgeInsets,
        scale: Float,
        isLightMode: Bool,
        activeTouchPt: CGPoint?,
        pressedID: String?
    ) {
        let insets = DirectionalInsets(
            top: safeArea.top,
            leading: ctx.isRTL ? safeArea.right : safeArea.left,
            bottom: safeArea.bottom,
            trailing: ctx.isRTL ? safeArea.left : safeArea.right
        )
        let input = ZeroKitFrameInput(
            viewportPt: viewportPt,
            safeArea: insets,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hostView?.hoveredElementID,
            focusedID: hostView?.focusedElementID,
            pressedID: pressedID,
            pointerPt: activeTouchPt ?? hostView?.lastHoverPt
        )
        sceneController.buildScene(ctx: ctx, input: input)
        syncTextInputFocusIfNeeded()
    }

    public func handleTap(id: String, pointPt: CGPoint) {
        sceneController.handleAction(id: id, pointPt: pointPt, modifiers: [], clickCount: 1)
        syncTextInputFocusIfNeeded()
    }

    public func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
        guard activeTouchID == nil else { return false }
        let handled = sceneController.handlePointerDown(pointPt: pointPt, clickCount: 1, modifiers: [])
        if handled {
            activeTouchID = id
        }
        syncTextInputFocusIfNeeded()
        return handled
    }

    public func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
        guard activeTouchID == id else { return }
        sceneController.handlePointerDrag(pointPt: pointPt)
        syncTextInputFocusIfNeeded()
    }

    public func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
        guard activeTouchID == id else { return }
        activeTouchID = nil
        sceneController.handlePointerUp(pointPt: pointPt, cancelled: cancelled)
        syncTextInputFocusIfNeeded()
    }

    public func shouldAllowPinch(at pointPt: CGPoint) -> Bool { true }

    public func handlePinch(delta: Float, centerPt: CGPoint, began: Bool, ended: Bool) {
        if began, activeTouchID != nil {
            activeTouchID = nil
            sceneController.handlePointerUp(pointPt: centerPt, cancelled: true)
        }
        sceneController.handlePinch(
            magnificationDelta: exp2f(delta) - 1.0,
            centerPt: centerPt,
            began: began,
            ended: ended
        )
    }

    public func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
        sceneController.handleScroll(
            deltaX: deltaX,
            deltaY: deltaY,
            isGestureActive: isGestureActive,
            isGestureEnded: isGestureEnded,
            isMomentum: isMomentum,
            isDiscrete: isDiscrete,
            viewportPt: viewportPt
        )
    }

    public func handleModalOutsideTap(at pointPt: CGPoint) -> Bool {
        let handled = sceneController.handlePointerDown(pointPt: pointPt, clickCount: 1, modifiers: [])
        syncTextInputFocusIfNeeded()
        return handled
    }

    public var modalMinZOrder: Int? { sceneController.modalMinZOrder }

    public func handleHover(id: String?, pointerPt: CGPoint?) {
        sceneController.handleHover(id: id, pointerPt: pointerPt)
    }

    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        let handled = sceneController.handleKeyDown(event)
        syncTextInputFocusIfNeeded()
        return handled
    }

    public func handleAccessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        let vp = hostView?.bounds.size ?? CGSize(width: 390, height: 844)
        let pageY = Float(max(120, vp.height * 0.7))
        let pageX = Float(max(120, vp.width * 0.7))
        switch direction {
        case .down:
            return sceneController.handleAccessibilityScroll(deltaX: 0, deltaY: pageY, viewportPt: vp)
        case .up:
            return sceneController.handleAccessibilityScroll(deltaX: 0, deltaY: -pageY, viewportPt: vp)
        case .left:
            // On iOS VoiceOver (LTR UIScrollView convention), 3-finger swipe left advances to next page (+X).
            return sceneController.handleAccessibilityScroll(deltaX: pageX, deltaY: 0, viewportPt: vp)
        case .right:
            // On iOS VoiceOver (LTR UIScrollView convention), 3-finger swipe right reveals previous page (-X).
            return sceneController.handleAccessibilityScroll(deltaX: -pageX, deltaY: 0, viewportPt: vp)
        default:
            return false
        }
    }

    public func handleAccessibilityIncrement(id: String) {
        sceneController.handleAccessibilityIncrement(id: id)
    }

    public func handleAccessibilityDecrement(id: String) {
        sceneController.handleAccessibilityDecrement(id: id)
    }
}
#endif
