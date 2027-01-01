#if os(macOS)
import AppKit
import Foundation
import ZeroKitCore

/// Unified `ZeroKitTextInputDelegate` adapter wrapping a controller's `ActiveTextInputContext` + `TextEditorState`.
/// Ensures `ZeroKitCanvasView`'s `NSTextInputClient` and Edit menu actions execute through ONE code path.
@MainActor
private final class ActiveTextEditorInputAdapter: ZeroKitTextInputDelegate {
    private let ctx: ActiveTextInputContext?
    private unowned let canvas: ZeroKitCanvasView
    private let controller: ZeroKitPageController
    private let secure: Bool

    init(ctx: ActiveTextInputContext?, canvas: ZeroKitCanvasView, controller: ZeroKitPageController, isSecure: Bool) {
        self.ctx = ctx
        self.canvas = canvas
        self.controller = controller
        self.secure = isSecure
    }

    var activeTextRegionID: String? { ctx?.id }
    var textFieldRectPt: CGRect? { ctx?.rectPt }
    var currentText: String { controller.readActiveTextEditor()?.text ?? "" }
    var isSecure: Bool { secure }

    func insertText(_ string: String, replacementRange: NSRange) {
        let rep: Range<Int>? = (replacementRange.location != NSNotFound)
            ? replacementRange.location..<(replacementRange.location + replacementRange.length)
            : nil
        controller.mutateActiveTextEditor { editor in
            editor.insertText(string, replacementRangeUTF16: rep)
        }
        canvas.ensureActiveEditorCaretVisible()
    }

    func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange) {
        setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange, clauses: [])
    }

    func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange, clauses: [MarkedClauseSpan]) {
        let selRel = selectedRange.location..<(selectedRange.location + selectedRange.length)
        let rep: Range<Int>? = (replacementRange.location != NSNotFound)
            ? replacementRange.location..<(replacementRange.location + replacementRange.length)
            : nil
        controller.mutateActiveTextEditor { editor in
            editor.setMarkedText(string, selectedRangeRelative: selRel, replacementRangeUTF16: rep, clauses: clauses)
        }
        canvas.ensureActiveEditorCaretVisible()
    }

    func unmarkText() {
        controller.mutateActiveTextEditor { $0.unmarkText() }
    }

    func discardMarkedText() {
        controller.mutateActiveTextEditor { $0.setMarkedText("", selectedRangeRelative: 0..<0) }
    }

    func selectedRange() -> NSRange {
        guard let ed = controller.readActiveTextEditor() else { return NSRange(location: 0, length: 0) }
        return NSRange(location: ed.selectionUTF16.lowerBound, length: ed.selectionUTF16.count)
    }

    func markedRange() -> NSRange {
        guard let mr = controller.readActiveTextEditor()?.markedRangeUTF16 else {
            return NSRange(location: NSNotFound, length: 0)
        }
        return NSRange(location: mr.lowerBound, length: mr.count)
    }

    func hasMarkedText() -> Bool {
        controller.readActiveTextEditor()?.hasMarkedText ?? false
    }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard let ed = controller.readActiveTextEditor(), range.location != NSNotFound else { return nil }
        let len = ed.utf16Length
        let lo = max(0, min(len, range.location))
        let hi = max(lo, min(len, range.location + range.length))
        actualRange?.pointee = NSRange(location: lo, length: hi - lo)
        if secure {
            return NSAttributedString(string: String(repeating: "•", count: hi - lo))
        }
        return NSAttributedString(string: ed.substring(inUTF16Range: lo..<hi))
    }

    func firstRectInViewPt(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> CGRect {
        guard let ctx, let ed = controller.readActiveTextEditor() else { return .zero }
        let pos = max(0, min(ed.utf16Length, range.location == NSNotFound ? ed.caretUTF16 : range.location))
        let endPos = max(pos, min(ed.utf16Length, pos + max(0, range.length)))
        let p0 = ctx.layout.caretPoint(forUTF16: pos, atlas: canvas.compositor.atlas)
        let p1 = ctx.layout.caretPoint(forUTF16: endPos, atlas: canvas.compositor.atlas)
        let sameLine = (p0.lineIndex == p1.lineIndex)
        let padX = ctx.textPadXPt
        let padY: CGFloat = ctx.textPadYPt ?? (ctx.multiline ? 10 : max(4, (ctx.rectPt.height - CGFloat(ctx.layout.lineHeightPt)) * 0.5))
        let minXPt = sameLine ? min(p0.xPt, p1.xPt) : p0.xPt
        let maxXPt = sameLine ? max(p0.xPt, p1.xPt) : p0.xPt
        let rawX = ctx.rectPt.minX + padX + CGFloat(minXPt - ed.scrollX)
        let rawY = ctx.rectPt.minY + padY + CGFloat(p0.yPt - ed.scrollY)
        let clampedX = max(ctx.rectPt.minX + 4, min(ctx.rectPt.maxX - 4, rawX))
        let clampedY = max(ctx.rectPt.minY + 2, min(ctx.rectPt.maxY - CGFloat(ctx.layout.lineHeightPt), rawY))
        let width = sameLine ? max(2, CGFloat(maxXPt - minXPt)) : max(2, ctx.rectPt.maxX - clampedX - 8)
        actualRange?.pointee = NSRange(location: pos, length: sameLine ? (endPos - pos) : 0)
        return CGRect(x: clampedX, y: clampedY, width: width, height: CGFloat(ctx.layout.lineHeightPt))
    }

    func characterIndexInViewPt(for pointPt: CGPoint) -> Int {
        guard let ctx, let ed = controller.readActiveTextEditor() else { return NSNotFound }
        let padX = ctx.textPadXPt
        let padY: CGFloat = ctx.textPadYPt ?? (ctx.multiline ? 10 : max(4, (ctx.rectPt.height - CGFloat(ctx.layout.lineHeightPt)) * 0.5))
        let localPt = CGPoint(x: pointPt.x - ctx.rectPt.minX - padX + CGFloat(ed.scrollX), y: pointPt.y - ctx.rectPt.minY - padY + CGFloat(ed.scrollY))
        return ctx.layout.utf16Offset(atLocalPoint: localPt, atlas: canvas.compositor.atlas)
    }

    func handleEditorCommand(_ selector: Selector) -> Bool {
        guard let ctx else { return false }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if ctx.multiline {
                controller.mutateActiveTextEditor { $0.perform(.insertNewline, layout: ctx.layout, atlas: canvas.compositor.atlas) }
            } else {
                controller.handleTextInputSubmit()
            }
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            if hasMarkedText() {
                canvas.inputContext?.discardMarkedText()
                discardMarkedText()
                return true
            }
            return false
        }
        if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            if ctx.multiline {
                controller.mutateActiveTextEditor { $0.perform(.insertNewline, layout: ctx.layout, atlas: canvas.compositor.atlas) }
                return true
            }
            return false
        }
        let cmd: TextEditorCommand? = switch selector {
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)): .moveLeft
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)): .moveRight
        case #selector(NSResponder.moveUp(_:)): .moveUp
        case #selector(NSResponder.moveDown(_:)): .moveDown
        case #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveBackwardAndModifySelection(_:)): .moveLeftAndModifySelection
        case #selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveForwardAndModifySelection(_:)): .moveRightAndModifySelection
        case #selector(NSResponder.moveUpAndModifySelection(_:)): .moveUpAndModifySelection
        case #selector(NSResponder.moveDownAndModifySelection(_:)): .moveDownAndModifySelection
        case #selector(NSResponder.moveWordLeft(_:)), #selector(NSResponder.moveWordBackward(_:)): .moveWordLeft
        case #selector(NSResponder.moveWordRight(_:)), #selector(NSResponder.moveWordForward(_:)): .moveWordRight
        case #selector(NSResponder.moveWordLeftAndModifySelection(_:)), #selector(NSResponder.moveWordBackwardAndModifySelection(_:)): .moveWordLeftAndModifySelection
        case #selector(NSResponder.moveWordRightAndModifySelection(_:)), #selector(NSResponder.moveWordForwardAndModifySelection(_:)): .moveWordRightAndModifySelection
        case #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)), #selector(NSResponder.moveToBeginningOfParagraph(_:)): .moveToBeginningOfLine
        case #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)), #selector(NSResponder.moveToEndOfParagraph(_:)): .moveToEndOfLine
        case #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)): .moveToBeginningOfLineAndModifySelection
        case #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)): .moveToEndOfLineAndModifySelection
        case #selector(NSResponder.moveToBeginningOfDocument(_:)): .moveToBeginningOfDocument
        case #selector(NSResponder.moveToEndOfDocument(_:)): .moveToEndOfDocument
        case #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)): .moveToBeginningOfDocumentAndModifySelection
        case #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)): .moveToEndOfDocumentAndModifySelection
        case #selector(NSResponder.insertTab(_:)): ctx.multiline ? .insertTab : nil
        case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): .pageUp
        case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): .pageDown
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteBackwardByDecomposingPreviousCharacter(_:)): .deleteBackward
        case #selector(NSResponder.deleteForward(_:)): .deleteForward
        case #selector(NSResponder.deleteWordBackward(_:)): .deleteWordBackward
        case #selector(NSResponder.deleteWordForward(_:)): .deleteWordForward
        case #selector(NSResponder.deleteToBeginningOfLine(_:)), #selector(NSResponder.deleteToBeginningOfParagraph(_:)): .deleteToBeginningOfLine
        case #selector(NSResponder.deleteToEndOfLine(_:)): .deleteToEndOfLine
        case #selector(NSResponder.deleteToEndOfParagraph(_:)): .deleteToEndOfParagraph
        case #selector(NSResponder.yank(_:)): .yank
        case #selector(NSResponder.transpose(_:)): .transpose
        case #selector(NSResponder.selectAll(_:)): .selectAll
        default: nil
        }
        guard let cmd else { return false }
        controller.mutateActiveTextEditor { $0.perform(cmd, layout: ctx.layout, atlas: canvas.compositor.atlas) }
        return true
    }

    func handleEditMenuAction(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSText.copy(_:)):
            guard !secure, let ed = controller.readActiveTextEditor(), !ed.selectedText.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ed.selectedText, forType: .string)
            return true
        case #selector(NSText.cut(_:)):
            guard !secure, let ed = controller.readActiveTextEditor(), !ed.selectedText.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ed.selectedText, forType: .string)
            controller.mutateActiveTextEditor { $0.perform(.deleteBackward) }
            canvas.ensureActiveEditorCaretVisible()
            return true
        case #selector(NSText.paste(_:)):
            guard let raw = NSPasteboard.general.string(forType: .string), !raw.isEmpty else { return false }
            let multiline = ctx?.multiline ?? true
            let s = multiline ? raw : raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            controller.mutateActiveTextEditor { $0.insertText(s) }
            canvas.ensureActiveEditorCaretVisible()
            return true
        case #selector(NSResponder.selectAll(_:)):
            controller.mutateActiveTextEditor { $0.perform(.selectAll) }
            canvas.ensureActiveEditorCaretVisible()
            return true
        case #selector(UndoManager.undo):
            controller.mutateActiveTextEditor { _ = $0.undo() }
            canvas.ensureActiveEditorCaretVisible()
            return true
        case #selector(UndoManager.redo):
            controller.mutateActiveTextEditor { _ = $0.redo() }
            canvas.ensureActiveEditorCaretVisible()
            return true
        default:
            return false
        }
    }

    func canPerformEditMenuAction(_ selector: Selector) -> Bool {
        guard let ed = controller.readActiveTextEditor() else { return false }
        switch selector {
        case #selector(NSText.copy(_:)), #selector(NSText.cut(_:)):
            return !secure && !ed.selectedText.isEmpty
        case #selector(NSText.paste(_:)):
            return NSPasteboard.general.string(forType: .string) != nil
        case #selector(UndoManager.undo):
            return ed.canUndo
        case #selector(UndoManager.redo):
            return ed.canRedo
        case #selector(NSResponder.selectAll(_:)):
            return !ed.text.isEmpty
        default:
            return true
        }
    }

    func setSelectedRange(_ range: NSRange) {
        guard range.location != NSNotFound else { return }
        controller.mutateActiveTextEditor { ed in
            let lo = max(0, min(ed.utf16Length, range.location))
            let hi = max(lo, min(ed.utf16Length, range.location + range.length))
            ed.setSelection(utf16Range: lo..<hi)
        }
    }

    func replaceAllText(_ text: String) {
        controller.mutateActiveTextEditor { $0.setText(text) }
    }

    func handleSubmit() -> Bool {
        controller.handleTextInputSubmit()
        return true
    }
}

extension ZeroKitCanvasView {
    // MARK: - Unified Active Text Input Endpoint

    private var isActiveTextEditorSecure: Bool {
        if controller?.activeTextInputContext?.isSecure == true { return true }
        guard let activeID = controller?.activeTextInputContext?.id,
              let regions = lastScene?.hitRegions else { return false }
        if let exact = regions.first(where: { $0.id == activeID }) {
            return exact.isSecure
        }
        // Fail closed if multiple regions share `actionID`: any secure match enforces protection.
        return regions.contains(where: { $0.actionID == activeID && $0.isSecure })
    }

    /// Resolves the single active text-input endpoint (`TextFieldGroup` / `ActiveTextInputContext` /
    /// pre-layout `readActiveTextEditor` adapter, or custom `ZeroKitTextInputDelegate`) so IME and
    /// Edit menu actions share one code path.
    private func activeTextInputEndpoint() -> ZeroKitTextInputDelegate? {
        guard let controller else { return nil }
        if let ctx = controller.activeTextInputContext {
            return ActiveTextEditorInputAdapter(ctx: ctx, canvas: self, controller: controller, isSecure: isActiveTextEditorSecure)
        }
        if let delegate = controller.textInputDelegate {
            return delegate
        }
        if controller.readActiveTextEditor() != nil {
            return ActiveTextEditorInputAdapter(ctx: nil, canvas: self, controller: controller, isSecure: isActiveTextEditorSecure)
        }
        return nil
    }

    // MARK: - Pure-Metal NSTextInputClient (CJK IME, Dead Keys, Dictation, Emoji)

    public func insertText(_ string: Any, replacementRange: NSRange) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        let str: String
        if let attr = string as? NSAttributedString { str = attr.string }
        else if let s = string as? String { str = s }
        else { return }

        guard let endpoint = activeTextInputEndpoint() else { return }
        endpoint.insertText(str, replacementRange: replacementRange)
        requestRender()
    }

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        let str: String
        var clauses: [MarkedClauseSpan] = []
        if let attr = string as? NSAttributedString {
            str = attr.string
            attr.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: attr.length), options: []) { val, range, _ in
                let style = (val as? Int) ?? 0
                let isActive = (style & NSUnderlineStyle.thick.rawValue) != 0
                clauses.append(MarkedClauseSpan(relativeUTF16Range: range.location..<(range.location + range.length), isActive: isActive))
            }
        } else if let s = string as? String {
            str = s
        } else {
            return
        }

        guard let endpoint = activeTextInputEndpoint() else { return }
        endpoint.setMarkedText(str, selectedRange: selectedRange, replacementRange: replacementRange, clauses: clauses)
        requestRender()
    }

    public func unmarkText() {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        guard let endpoint = activeTextInputEndpoint() else { return }
        endpoint.unmarkText()
        requestRender()
    }

    public func selectedRange() -> NSRange {
        // Never return NSNotFound when a text client is queried — third-party CJK IMEs
        // (Sogou, WeType, Rime, Apple Pinyin) can abort candidate placement on NSNotFound.
        activeTextInputEndpoint()?.selectedRange() ?? NSRange(location: 0, length: 0)
    }

    public func markedRange() -> NSRange {
        activeTextInputEndpoint()?.markedRange() ?? NSRange(location: NSNotFound, length: 0)
    }

    public func hasMarkedText() -> Bool {
        activeTextInputEndpoint()?.hasMarkedText() ?? false
    }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        activeTextInputEndpoint()?.attributedSubstring(forProposedRange: range, actualRange: actualRange)
    }

    public func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        [.underlineStyle, .markedClauseSegment]
    }

    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let win = window, let endpoint = activeTextInputEndpoint() else { return .zero }
        let viewRect = endpoint.firstRectInViewPt(forCharacterRange: range, actualRange: actualRange)
        return win.convertToScreen(convert(viewRect, to: nil))
    }

    public func characterIndex(for point: NSPoint) -> Int {
        guard let win = window, let endpoint = activeTextInputEndpoint() else { return NSNotFound }
        let winPt = win.convertPoint(fromScreen: point)
        let viewPt = convert(winPt, from: nil)
        return endpoint.characterIndexInViewPt(for: viewPt)
    }

    public override func doCommand(by selector: Selector) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        if let endpoint = activeTextInputEndpoint() {
            if endpoint.handleEditorCommand(selector) {
                requestRender()
                return
            }
            // When an `ActiveTextInputContext` is active, unhandled editor commands stay scoped to the field.
            if controller?.activeTextInputContext != nil {
                return
            }
        }
        var nextFocus = focusedElementID
        if controller?.handleCommandSelector(selector, focusedElementID: &nextFocus) == true {
            focusedElementID = nextFocus
            requestRender()
        }
    }

    // MARK: - Standard macOS Edit Menu Actions

    @objc public func copy(_ sender: Any?) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        if let endpoint = activeTextInputEndpoint() {
            if endpoint.isSecure { return }
            if endpoint.handleEditMenuAction(#selector(NSText.copy(_:))) {
                requestRender()
                return
            }
        }
        _ = controller?.copyReadOnlySelection()
    }

    @objc public func cut(_ sender: Any?) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        if let endpoint = activeTextInputEndpoint() {
            if endpoint.isSecure { return }
            if controller?.activeTextInputContext == nil && controller?.textInputDelegate != nil {
                discardIMEIfNeeded()
            }
            if endpoint.handleEditMenuAction(#selector(NSText.cut(_:))) {
                requestRender()
            }
        }
    }

    @objc public func paste(_ sender: Any?) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        if controller?.activeTextInputContext == nil && controller?.textInputDelegate != nil {
            discardIMEIfNeeded()
        }
        if let endpoint = activeTextInputEndpoint(), endpoint.handleEditMenuAction(#selector(NSText.paste(_:))) {
            requestRender()
        }
    }

    @objc public override func selectAll(_ sender: Any?) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        if let endpoint = activeTextInputEndpoint(), endpoint.handleEditMenuAction(#selector(NSResponder.selectAll(_:))) {
            requestRender()
            return
        }
        super.selectAll(sender)
    }

    private static let defaultUndoMenuItemTitle: String = UndoManager().undoMenuItemTitle
    private static let defaultRedoMenuItemTitle: String = UndoManager().redoMenuItemTitle

    /// Resolves a host undo/redo target following AppKit's action dispatch order beyond `self`:
    /// superviews / view controllers → custom `NSWindow` override → `window.delegate` →
    /// `window.windowController` → `window.windowController.document`.
    /// Base `NSWindow`'s built-in `undo:`/`redo:` is intentionally skipped here so delegate/controller/document
    /// overrides win first, before falling back cleanly to `undoManager`.
    private func resolveHostUndoTarget(for action: Selector) -> AnyObject? {
        var visited = Set<ObjectIdentifier>()
        visited.insert(ObjectIdentifier(self))

        let hostWindow = window
        var cur = nextResponder
        while let responder = cur {
            if let hostWindow, responder === hostWindow {
                break
            }
            let id = ObjectIdentifier(responder)
            if visited.insert(id).inserted, responder.responds(to: action) {
                return responder
            }
            cur = responder.nextResponder
        }
        if let win = hostWindow {
            let winClass: AnyClass = type(of: win)
            if winClass != NSWindow.self,
               class_getMethodImplementation(winClass, action) != class_getMethodImplementation(NSWindow.self, action) {
                return win
            }
            if let delegate = win.delegate {
                let delObj: AnyObject = delegate
                let delID = ObjectIdentifier(delObj)
                if visited.insert(delID).inserted, delegate.responds(to: action) {
                    return delObj
                }
            }
            if let wc = win.windowController {
                let wcID = ObjectIdentifier(wc)
                if visited.insert(wcID).inserted, wc.responds(to: action) {
                    return wc
                }
                if let doc = wc.document as? NSObjectProtocol {
                    let docObj: AnyObject = doc
                    let docID = ObjectIdentifier(docObj)
                    if visited.insert(docID).inserted, doc.responds(to: action) {
                        return docObj
                    }
                }
            }
        }
        return nil
    }

    private func validateHostUndoTarget(_ target: AnyObject, menuItem: NSMenuItem, defaultTitle: String) -> Bool {
        menuItem.title = defaultTitle
        if let validator = target as? NSMenuItemValidation {
            return validator.validateMenuItem(menuItem)
        }
        if let uiValidator = target as? NSUserInterfaceValidations {
            return uiValidator.validateUserInterfaceItem(menuItem)
        }
        return true
    }

    @objc public func undo(_ sender: Any?) {
        if let endpoint = activeTextInputEndpoint() {
            guard !interactionSuspendedByGPUFailure else {
                probeGPURecoveryIfNeeded()
                return
            }
            if controller?.activeTextInputContext == nil && controller?.textInputDelegate != nil, hasMarkedText() {
                inputContext?.discardMarkedText()
            }
            if endpoint.handleEditMenuAction(#selector(UndoManager.undo)) {
                requestRender()
            }
            return
        }
        if let target = resolveHostUndoTarget(for: #selector(undo(_:))) {
            _ = target.perform(#selector(undo(_:)), with: sender)
            return
        }
        undoManager?.undo()
    }

    @objc public func redo(_ sender: Any?) {
        if let endpoint = activeTextInputEndpoint() {
            guard !interactionSuspendedByGPUFailure else {
                probeGPURecoveryIfNeeded()
                return
            }
            if controller?.activeTextInputContext == nil && controller?.textInputDelegate != nil, hasMarkedText() {
                inputContext?.discardMarkedText()
            }
            if endpoint.handleEditMenuAction(#selector(UndoManager.redo)) {
                requestRender()
            }
            return
        }
        if let target = resolveHostUndoTarget(for: #selector(redo(_:))) {
            _ = target.perform(#selector(redo(_:)), with: sender)
            return
        }
        undoManager?.redo()
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return false }
        let endpoint = activeTextInputEndpoint()
        if action == #selector(undo(_:)) || action == #selector(UndoManager.undo) {
            if let endpoint {
                menuItem.title = Self.defaultUndoMenuItemTitle
                if interactionSuspendedByGPUFailure { return false }
                return endpoint.canPerformEditMenuAction(#selector(UndoManager.undo))
            }
            if let target = resolveHostUndoTarget(for: #selector(undo(_:))) {
                return validateHostUndoTarget(target, menuItem: menuItem, defaultTitle: Self.defaultUndoMenuItemTitle)
            }
            if let um = undoManager {
                menuItem.title = um.undoMenuItemTitle
                return um.canUndo
            }
            menuItem.title = Self.defaultUndoMenuItemTitle
            return false
        }
        if action == #selector(redo(_:)) || action == #selector(UndoManager.redo) {
            if let endpoint {
                menuItem.title = Self.defaultRedoMenuItemTitle
                if interactionSuspendedByGPUFailure { return false }
                return endpoint.canPerformEditMenuAction(#selector(UndoManager.redo))
            }
            if let target = resolveHostUndoTarget(for: #selector(redo(_:))) {
                return validateHostUndoTarget(target, menuItem: menuItem, defaultTitle: Self.defaultRedoMenuItemTitle)
            }
            if let um = undoManager {
                menuItem.title = um.redoMenuItemTitle
                return um.canRedo
            }
            menuItem.title = Self.defaultRedoMenuItemTitle
            return false
        }
        if interactionSuspendedByGPUFailure { return false }
        if action == #selector(copy(_:)) {
            if let endpoint {
                if endpoint.isSecure { return false }
                if endpoint.canPerformEditMenuAction(#selector(NSText.copy(_:))) { return true }
            }
            return controller?.canCopyReadOnlySelection() ?? false
        }
        guard let endpoint else { return false }
        switch action {
        case #selector(cut(_:)):
            return !endpoint.isSecure && endpoint.canPerformEditMenuAction(action)
        case #selector(paste(_:)), #selector(selectAll(_:)):
            return endpoint.canPerformEditMenuAction(action)
        default:
            return controller?.activeTextInputContext != nil
        }
    }

    // MARK: - Lazy NSAccessibility Delegation

    public override func isAccessibilityElement() -> Bool { false }
    public override func accessibilityRole() -> NSAccessibility.Role? { controller?.accessibilityContainerRole ?? .group }
    public override func accessibilityLabel() -> String? { controller?.accessibilityPageTitle }
    public override func accessibilityChildren() -> [Any]? { axBridge.children() }
    public override func accessibilityHitTest(_ point: NSPoint) -> Any? { axBridge.hitTest(point) ?? self }
    public override var accessibilityFocusedUIElement: Any? {
        guard isKeyboardFocusable else { return nil }
        return axBridge.focusedElement() ?? self
    }
    public override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] { axBridge.customRotors() }

    public func setKeyboardFocus(to elementID: String?) {
        if elementID != nil && !isKeyboardFocusable {
            return
        }
        focusIsKeyboardDriven = (elementID != nil)
        focusedElementID = elementID
        axBridge.postFocusChanged(for: elementID)
        requestRender()
    }

    public func performAccessibilityPress(regionID: String, actionID: String? = nil, centerPt: CGPoint) {
        let targetAction = actionID ?? regionID
        guard isActionAllowedByActiveModal(actionID: targetAction) else { return }
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu, !menu.isDismissing {
            applyContextMenuResult(menu.activateItem(forActionID: targetAction))
            return
        }
        if isKeyboardFocusable {
            focusedElementID = regionID
        }
        controller?.handleAction(id: targetAction, pointPt: centerPt, modifiers: [], clickCount: 1)
        requestRender()
    }

    public func presentContextMenu(forActionID actionID: String, atViewPoint pt: CGPoint) -> Bool {
        guard isActionAllowedByActiveModal(actionID: actionID) else { return false }
        let hit = lastScene?.hitRegions.first(where: { $0.actionID == actionID || $0.id == actionID })
        guard let menu = controller?.contextMenu(at: pt, hit: hit, defaultMenu: nil), !menu.items.isEmpty else {
            return false
        }
        return presentContextMenuOrNative(menu, at: pt)
    }

    public func performCarouselStep(sectionID: String, delta: Int) {
        controller?.handleCarouselStep(sectionID: sectionID, delta: delta)
        requestRender()
    }

    public func performSliderStep(actionID: String, delta: Int) {
        guard isActionAllowedByActiveModal(actionID: actionID) else { return }
        controller?.handleSliderStep(actionID: actionID, delta: delta)
        requestRender()
    }

    public func scrollElementToVisible(id elementID: String) -> Bool {
        guard let controller else { return false }
        let scrolled = controller.scrollRegionToVisible(regionID: elementID, viewportPt: bounds.size)
        if scrolled { requestRender() }
        return scrolled
    }

    public func accessibilityCustomActions(for actionID: String, supportsContextMenu: Bool) -> [NSAccessibilityCustomAction] {
        guard let controller, isActionAllowedByActiveModal(actionID: actionID) else { return [] }
        let explicit = controller.accessibilityCustomActions(for: actionID)
        if !explicit.isEmpty {
            return explicit.map { entry in
                NSAccessibilityCustomAction(name: entry.name) { [weak self] in
                    guard let self, self.isActionAllowedByActiveModal(actionID: actionID) else { return false }
                    return entry.handler()
                }
            }
        }
        let hit = lastScene?.hitRegions.first(where: { $0.actionID == actionID || $0.id == actionID })
        guard supportsContextMenu, let menu = controller.contextMenu(at: hit?.screenCenterPt ?? .zero, hit: hit, defaultMenu: nil) else { return [] }
        var actions: [NSAccessibilityCustomAction] = []
        for item in menu.items where !item.isSeparatorItem && !item.isHidden && !item.hasSubmenu && item.isEnabled && !item.title.isEmpty {
            let capturedAction = item.action
            let capturedTarget = item.target
            let capturedItem = item
            actions.append(NSAccessibilityCustomAction(name: item.title) { [weak self] in
                guard let self, self.isActionAllowedByActiveModal(actionID: actionID) else { return false }
                if let action = capturedAction {
                    NSApp.sendAction(action, to: capturedTarget, from: capturedItem)
                    return true
                }
                return false
            })
        }
        return actions
    }

    public func notifyAccessibilityLayoutChanged() {
        axBridge.postLayoutChanged()
    }

    public func postAccessibilityAnnouncement(_ message: String, priority: NSAccessibilityPriorityLevel = .medium) {
        axBridge.postAnnouncement(message, priority: priority)
    }

    /// Announces the currently visible range of a virtualized list/table/document to VoiceOver
    /// (e.g. `"Showing rows 420 to 465 of 100,000"`), debounced so 120 Hz scrolling never floods speech.
    @discardableResult
    public func announceVirtualizedListRange(
        visibleRange: Range<Int>,
        totalCount: Int,
        itemNoun: String = "rows",
        debounceInterval: TimeInterval = 0.45,
        forceForTesting: Bool = false
    ) -> String? {
        guard totalCount > 0, !visibleRange.isEmpty else { return nil }
        let clampedLo = max(0, min(totalCount - 1, visibleRange.lowerBound))
        let clampedHi = max(clampedLo + 1, min(totalCount, visibleRange.upperBound))
        let clamped = clampedLo..<clampedHi
        let now = CACurrentMediaTime()
        if !forceForTesting {
            if lastVirtualizedAXRange == clamped { return nil }
            if (now - lastVirtualizedAXAnnouncementTime) < debounceInterval { return nil }
        }
        lastVirtualizedAXRange = clamped
        lastVirtualizedAXAnnouncementTime = now
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        let loStr = fmt.string(from: NSNumber(value: clamped.lowerBound + 1)) ?? "\(clamped.lowerBound + 1)"
        let hiStr = fmt.string(from: NSNumber(value: clamped.upperBound)) ?? "\(clamped.upperBound)"
        let totStr = fmt.string(from: NSNumber(value: totalCount)) ?? "\(totalCount)"
        let message = "Showing \(itemNoun) \(loStr) to \(hiStr) of \(totStr)"
        lastVirtualizedAXAnnouncementText = message
        axBridge.postAnnouncement(message, priority: .medium)
        return message
    }

    // MARK: - Outbound Cross-App Drag & Drop (NSDraggingSource)

    /// Starts a native macOS outbound cross-app drag session (`beginDraggingSession(with:event:source:)`)
    /// from ZeroKit's top-left point space, converting `draggingFramePt` and `endedAt` automatically.
    @discardableResult
    public func beginOutboundDrag(
        items: [NSPasteboardWriting],
        previewImage: NSImage? = nil,
        draggingFramePt: CGRect,
        event: NSEvent? = nil,
        sourceOperationMask: NSDragOperation = [.copy],
        onEnded: ((NSDragOperation, CGPoint) -> Void)? = nil
    ) -> NSDraggingSession? {
        guard !items.isEmpty else { return nil }
        let dragEvent = event ?? NSApp.currentEvent
        guard let dragEvent else { return nil }

        let fallbackImg: NSImage = previewImage ?? {
            let sz = NSSize(width: max(24, min(220, draggingFramePt.width)), height: max(20, min(140, draggingFramePt.height)))
            let img = NSImage(size: sz)
            img.lockFocus()
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: NSRect(origin: .zero, size: sz), xRadius: 8, yRadius: 8).fill()
            NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
            let strokePath = NSBezierPath(roundedRect: NSRect(origin: .zero, size: sz).insetBy(dx: 0.75, dy: 0.75), xRadius: 8, yRadius: 8)
            strokePath.lineWidth = 1.5
            strokePath.stroke()
            img.unlockFocus()
            return img
        }()

        let draggingItems: [NSDraggingItem] = items.enumerated().map { idx, writer in
            let item = NSDraggingItem(pasteboardWriter: writer)
            let offset = CGFloat(min(idx, 4)) * 4.0
            let frame = draggingFramePt.offsetBy(dx: offset, dy: offset)
            item.setDraggingFrame(frame, contents: fallbackImg)
            return item
        }
        activeOutboundDragMask = sourceOperationMask
        activeOutboundDragEnded = onEnded
        return beginDraggingSession(with: draggingItems, event: dragEvent, source: self)
    }

    /// Convenience helper for dragging one or more file URLs out of a ZeroKit canvas into Finder or other macOS apps.
    @discardableResult
    public func beginFileDrag(
        urls: [URL],
        previewImage: NSImage? = nil,
        draggingFramePt: CGRect,
        event: NSEvent? = nil,
        sourceOperationMask: NSDragOperation = [.copy, .move],
        onEnded: ((NSDragOperation, CGPoint) -> Void)? = nil
    ) -> NSDraggingSession? {
        let writers: [NSPasteboardWriting] = urls.map { $0 as NSURL }
        return beginOutboundDrag(
            items: writers,
            previewImage: previewImage,
            draggingFramePt: draggingFramePt,
            event: event,
            sourceOperationMask: sourceOperationMask,
            onEnded: onEnded
        )
    }

    /// Convenience helper for dragging plain text out of a ZeroKit canvas into other macOS apps.
    @discardableResult
    public func beginTextDrag(
        _ text: String,
        previewImage: NSImage? = nil,
        draggingFramePt: CGRect,
        event: NSEvent? = nil,
        sourceOperationMask: NSDragOperation = [.copy],
        onEnded: ((NSDragOperation, CGPoint) -> Void)? = nil
    ) -> NSDraggingSession? {
        guard !text.isEmpty else { return nil }
        return beginOutboundDrag(
            items: [text as NSString],
            previewImage: previewImage,
            draggingFramePt: draggingFramePt,
            event: event,
            sourceOperationMask: sourceOperationMask,
            onEnded: onEnded
        )
    }

    // MARK: - NSDraggingDestination

    private func extractDragPayload(from info: NSDraggingInfo) -> (urls: [URL], strings: [String], pointPt: CGPoint) {
        let pb = info.draggingPasteboard
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: false]) as? [URL]) ?? []
        let strings = (pb.readObjects(forClasses: [NSString.self], options: nil) as? [String]) ?? []
        let pt = convert(info.draggingLocation, from: nil)
        return (urls, strings, pt)
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let dropDelegate = fileDropDelegate {
            let payload = extractDragPayload(from: sender)
            let op = dropDelegate.canvasView(self, dragUpdated: payload.urls, strings: payload.strings, at: payload.pointPt)
            requestRender(immediateWake: true)
            return op
        }
        guard let controller, !controller.acceptedDragTypes.isEmpty else { return [] }
        let payload = extractDragPayload(from: sender)
        let op = controller.handleDragUpdated(urls: payload.urls, strings: payload.strings, pointPt: payload.pointPt)
        requestRender(immediateWake: true)
        return op
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let dropDelegate = fileDropDelegate {
            let payload = extractDragPayload(from: sender)
            let op = dropDelegate.canvasView(self, dragUpdated: payload.urls, strings: payload.strings, at: payload.pointPt)
            requestRender()
            return op
        }
        guard let controller, !controller.acceptedDragTypes.isEmpty else { return [] }
        let payload = extractDragPayload(from: sender)
        let op = controller.handleDragUpdated(urls: payload.urls, strings: payload.strings, pointPt: payload.pointPt)
        requestRender()
        return op
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        if let dropDelegate = fileDropDelegate {
            dropDelegate.canvasViewDragExited(self)
            requestRender()
            return
        }
        controller?.handleDragExited()
        requestRender()
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let dropDelegate = fileDropDelegate {
            let payload = extractDragPayload(from: sender)
            let ok = dropDelegate.canvasView(self, performDrop: payload.urls, strings: payload.strings, at: payload.pointPt)
            requestRender(immediateWake: true)
            return ok
        }
        guard let controller, !controller.acceptedDragTypes.isEmpty else { return false }
        let payload = extractDragPayload(from: sender)
        let ok = controller.handlePerformDrop(urls: payload.urls, strings: payload.strings, pointPt: payload.pointPt)
        requestRender(immediateWake: true)
        return ok
    }
}

extension ZeroKitCanvasView: NSDraggingSource {
    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        activeOutboundDragMask
    }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let canvasPt = screenPointToCanvasPt(screenPoint) ?? .zero
        let cb = activeOutboundDragEnded
        activeOutboundDragEnded = nil
        cb?(operation, canvasPt)
        requestRender()
    }
}
#endif
