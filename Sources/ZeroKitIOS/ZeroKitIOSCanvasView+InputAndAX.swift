#if os(iOS)
import CoreGraphics
import Foundation
import UIKit
import ZeroKitCore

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

private func zkSafeScalarRange(_ range: NSRange, in text: String) -> NSRange {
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
    func handleCopy() -> String? {
        let ns = currentText as NSString
        let safe = zkSafeScalarRange(selectedRangeUTF16, in: currentText)
        return safe.length > 0 ? ns.substring(with: safe) : nil
    }
    func handleCut() -> String? {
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

    func text(in range: UITextRange) -> String? {
        guard let md = markedDelegate, let r = range as? ZeroKitIOSTextRange else { return nil }
        let safe = zkSafeScalarRange(r.nsRange, in: md.currentText)
        return (md.currentText as NSString).substring(with: safe)
    }

    func replace(_ range: UITextRange, withText text: String) {
        guard let md = markedDelegate, let r = range as? ZeroKitIOSTextRange else { return }
        let safe = zkSafeScalarRange(r.nsRange, in: md.currentText)
        _inputDelegate?.textWillChange(self)
        _inputDelegate?.selectionWillChange(self)
        md.replaceUTF16Range(safe, withText: text)
        _inputDelegate?.selectionDidChange(self)
        _inputDelegate?.textDidChange(self)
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
            _inputDelegate?.selectionWillChange(self)
            md.selectedRangeUTF16 = safe
            _inputDelegate?.selectionDidChange(self)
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
        // Never commit provisional IME text into a non-marked delegate (prevents duplicate CJK output).
        guard let md = markedDelegate else { return }
        let markedLen = ((markedText ?? "") as NSString).length
        let clampedSel = zkSafeScalarRange(selectedRange, in: markedText ?? "")
        let boundedSel = NSRange(
            location: min(markedLen, clampedSel.location),
            length: min(max(0, markedLen - clampedSel.location), clampedSel.length)
        )
        _inputDelegate?.textWillChange(self)
        _inputDelegate?.selectionWillChange(self)
        md.setMarkedText(markedText, selectedRange: boundedSel)
        _inputDelegate?.selectionDidChange(self)
        _inputDelegate?.textDidChange(self)
        requestRender(immediateWake: true)
    }

    func unmarkText() {
        guard let md = markedDelegate else { return }
        _inputDelegate?.textWillChange(self)
        md.unmarkText()
        _inputDelegate?.textDidChange(self)
        requestRender(immediateWake: true)
    }

    var beginningOfDocument: UITextPosition { ZeroKitIOSTextPosition(offset: 0) }
    var endOfDocument: UITextPosition { ZeroKitIOSTextPosition(offset: currentTextLengthUTF16) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let a = fromPosition as? ZeroKitIOSTextPosition, let b = toPosition as? ZeroKitIOSTextPosition else {
            return nil
        }
        let len = currentTextLengthUTF16
        return ZeroKitIOSTextRange(
            start: ZeroKitIOSTextPosition(offset: max(0, min(len, a.offset))),
            end: ZeroKitIOSTextPosition(offset: max(0, min(len, b.offset)))
        )
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let p = position as? ZeroKitIOSTextPosition else { return nil }
        let (target, overflow) = p.offset.addingReportingOverflow(offset)
        guard !overflow, target >= 0, target <= currentTextLengthUTF16 else { return nil }
        return ZeroKitIOSTextPosition(offset: target)
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left, .up:
            guard offset != Int.min else { return nil }
            return self.position(from: position, offset: -offset)
        case .right, .down:
            return self.position(from: position, offset: offset)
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
        let startR = md.caretRectInViewPt(forUTF16Offset: safe.location)
        let endR = md.caretRectInViewPt(forUTF16Offset: safe.location + safe.length)
        return startR.union(endR)
    }

    func caretRect(for position: UITextPosition) -> CGRect {
        guard let md = markedDelegate, let p = position as? ZeroKitIOSTextPosition else { return .zero }
        let clamped = zkClampScalarBoundaryUTF16(p.offset, in: md.currentText as NSString)
        return md.caretRectInViewPt(forUTF16Offset: clamped)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        []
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
        guard let pos = closestPosition(to: point) as? ZeroKitIOSTextPosition else { return nil }
        return ZeroKitIOSTextRange(location: pos.offset, length: 0)
    }

    // MARK: - Standard Responder Edit Actions (Cut / Copy / Paste / Select All)

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if let md = markedDelegate {
            let safeSel = zkSafeScalarRange(md.selectedRangeUTF16, in: md.currentText)
            if action == #selector(copy(_:)) || action == #selector(cut(_:)) {
                return safeSel.length > 0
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
        if let s = markedDelegate?.handleCopy() {
            UIPasteboard.general.string = s
        }
    }

    override func cut(_ sender: Any?) {
        guard let md = markedDelegate else { return }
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
                if let nextID = ZeroKitFocusCoordinator.nextTabFocus(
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
            } else if let scene = lastScene, let fid = focusedElementID,
                      (keyCode == 123 || keyCode == 124 || keyCode == 125 || keyCode == 126 || keyCode == 115 || keyCode == 119) {
                let isRTL = (effectiveUserInterfaceLayoutDirection == .rightToLeft)
                let target: HitRegion? = switch keyCode {
                case 123: ZeroKitFocusCoordinator.moveWithinFocusGroup(in: scene, currentID: fid, delta: isRTL ? 1 : -1, minZOrder: controller?.modalMinZOrder)
                case 124: ZeroKitFocusCoordinator.moveWithinFocusGroup(in: scene, currentID: fid, delta: isRTL ? -1 : 1, minZOrder: controller?.modalMinZOrder)
                case 126: ZeroKitFocusCoordinator.moveWithinFocusGroup(in: scene, currentID: fid, delta: -1, minZOrder: controller?.modalMinZOrder)
                case 125: ZeroKitFocusCoordinator.moveWithinFocusGroup(in: scene, currentID: fid, delta: 1, minZOrder: controller?.modalMinZOrder)
                case 115: ZeroKitFocusCoordinator.edgeOfFocusGroup(in: scene, currentID: fid, toEnd: false, minZOrder: controller?.modalMinZOrder)
                case 119: ZeroKitFocusCoordinator.edgeOfFocusGroup(in: scene, currentID: fid, toEnd: true, minZOrder: controller?.modalMinZOrder)
                default: nil
                }
                if let nextRegion = target {
                    focusedElementID = nextRegion.id
                    if nextRegion.role == .radioButton || nextRegion.role == .tab {
                        controller?.handleTap(id: nextRegion.actionID, pointPt: nextRegion.screenCenterPt)
                    }
                    handledAny = true
                } else {
                    unhandled.insert(press)
                }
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
    /// so `ZeroKitShortcutRouter` & pure-`ZeroKitCore` controllers handle hardware keyboards identically on both OSes.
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
    internal weak var hostView: ZeroKitIOSCanvasView?
    private var activeTouchID: ObjectIdentifier?

    public init(_ sceneController: ZeroKitSceneController) {
        self.sceneController = sceneController
    }

    public func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
        sceneController.step(dt: dt, viewportPt: viewportPt, now: now)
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
        let insets = ZeroKitEdgeInsets(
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
    }

    public func handleTap(id: String, pointPt: CGPoint) {
        sceneController.handleAction(id: id, pointPt: pointPt, modifiers: [], clickCount: 1)
    }

    public func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
        guard activeTouchID == nil else { return false }
        if sceneController.handlePointerDown(pointPt: pointPt, clickCount: 1, modifiers: []) {
            activeTouchID = id
            return true
        }
        return false
    }

    public func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
        guard activeTouchID == id else { return }
        sceneController.handlePointerDrag(pointPt: pointPt)
    }

    public func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
        guard activeTouchID == id else { return }
        activeTouchID = nil
        sceneController.handlePointerUp(pointPt: pointPt, cancelled: cancelled)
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

    public var modalMinZOrder: Int? { sceneController.modalMinZOrder }

    public func handleHover(id: String?, pointerPt: CGPoint?) {
        sceneController.handleHover(id: id, pointerPt: pointerPt)
    }

    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        sceneController.handleKeyDown(event)
    }

    public func handleAccessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        let vp = hostView?.bounds.size ?? CGSize(width: 390, height: 844)
        let pageY = Float(max(120, vp.height * 0.7))
        let pageX = Float(max(120, vp.width * 0.7))
        switch direction {
        case .down:
            sceneController.handleScroll(deltaX: 0, deltaY: pageY, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: true, viewportPt: vp)
            return true
        case .up:
            sceneController.handleScroll(deltaX: 0, deltaY: -pageY, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: true, viewportPt: vp)
            return true
        case .right:
            sceneController.handleScroll(deltaX: pageX, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: true, viewportPt: vp)
            return true
        case .left:
            sceneController.handleScroll(deltaX: -pageX, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: true, viewportPt: vp)
            return true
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
