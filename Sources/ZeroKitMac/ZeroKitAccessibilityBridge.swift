#if os(macOS)
import AppKit
import Foundation
import ZeroKitCore

/// Strictly lazy on-demand semantic `NSAccessibility` projector for `ZeroKitCanvasView`.
/// Zero allocations happen on 120Hz render frames when no Accessibility client is active,
/// and rebuilt trees are cached per `sceneGeneration` so repeated queries are O(1).
@MainActor
public final class ZeroKitAccessibilityBridge {
    public weak var hostView: ZeroKitCanvasView?
    private var elementCache: [String: ZeroKitAXElement] = [:]
    private var orderedElements: [ZeroKitAXElement] = []
    private var lastBuiltGeneration: UInt64 = 0
    public private(set) var axBuildCount: Int = 0
    public private(set) var hasBeenQueried: Bool = false

    public init(hostView: ZeroKitCanvasView) {
        self.hostView = hostView
    }

    public func children() -> [Any] {
        hasBeenQueried = true
        rebuildIfNeeded()
        return orderedElements
    }

    /// Returns the freshest `HitRegion` for `id` after ensuring the AX tree matches the current `sceneGeneration`.
    public func currentRegion(for id: String) -> HitRegion? {
        rebuildIfNeeded()
        return elementCache[id]?.region
    }

    public func hitTest(_ screenPoint: NSPoint) -> Any? {
        hasBeenQueried = true
        rebuildIfNeeded()
        guard let host = hostView, let win = host.window else { return nil }
        let winPt = win.convertPoint(fromScreen: screenPoint)
        let localPt = host.convert(winPt, from: nil)
        if let hit = host.lastScene?.hitTest(pointPt: localPt, includeNonInteractive: true),
           let el = elementCache[hit.id] {
            return el
        }
        return nil
    }

    public func focusedElement() -> Any? {
        hasBeenQueried = true
        rebuildIfNeeded()
        guard let fid = hostView?.focusedElementID ?? hostView?.controller?.activeTextInputContext?.id else {
            return nil
        }
        return elementCache[fid]
    }

    public func notifyFocusChanged() {
        guard hasBeenQueried, let host = hostView else { return }
        rebuildIfNeeded()
        let target: Any = focusedElement() ?? host
        NSAccessibility.post(element: target, notification: .focusedUIElementChanged)
    }

    public func notifyValueChanged(regionID: String) {
        guard hasBeenQueried else { return }
        rebuildIfNeeded()
        if let el = elementCache[regionID] {
            NSAccessibility.post(element: el, notification: .valueChanged)
        }
    }

    public func notifySelectedTextChanged(regionID: String) {
        guard hasBeenQueried else { return }
        rebuildIfNeeded()
        if let el = elementCache[regionID] {
            NSAccessibility.post(element: el, notification: .selectedTextChanged)
        }
    }

    public func notifyLayoutChanged() {
        guard hasBeenQueried, let host = hostView else { return }
        NSAccessibility.post(element: host, notification: .layoutChanged)
    }

    private func rebuildIfNeeded() {
        guard let host = hostView, let scene = host.lastScene else {
            orderedElements.removeAll()
            lastBuiltGeneration = 0
            return
        }
        if lastBuiltGeneration == host.sceneGeneration && !orderedElements.isEmpty {
            return
        }
        lastBuiltGeneration = host.sceneGeneration
        axBuildCount += 1
        var seen = Set<String>()
        var next: [ZeroKitAXElement] = []
        next.reserveCapacity(scene.hitRegions.count)

        let modalTrapped = host.controller?.isModalOverlayOpen ?? false
        var activeRegions: [HitRegion] = []
        activeRegions.reserveCapacity(scene.hitRegions.count)
        for region in scene.hitRegions {
            if modalTrapped && region.zOrder < 190 { continue }
            guard region.rectPt.width >= 2, region.rectPt.height >= 2 else { continue }
            if let clip = region.clipRectPt {
                let inter = region.rectPt.intersection(clip)
                if inter.isNull || inter.width < 2 || inter.height < 2 { continue }
            }
            seen.insert(region.id)
            activeRegions.append(region)
            let el: ZeroKitAXElement
            if let cached = elementCache[region.id] {
                el = cached
            } else {
                el = ZeroKitAXElement(id: region.id, hostView: host)
                elementCache[region.id] = el
            }
            el.update(from: region, parent: host)
        }

        // Assemble true hierarchical parent -> children AX tree using `groupID` (e.g. AXScrollArea / AXList -> rows/blocks)
        var childrenByContainer: [String: [ZeroKitAXElement]] = [:]
        for region in activeRegions {
            guard let el = elementCache[region.id] else { continue }
            if let gid = region.groupID, gid != region.id, let parentEl = elementCache[gid] {
                el.setAccessibilityParent(parentEl)
                childrenByContainer[gid, default: []].append(el)
            } else {
                el.setAccessibilityParent(host)
                next.append(el)
            }
        }
        for region in activeRegions {
            guard let el = elementCache[region.id] else { continue }
            if let kids = childrenByContainer[region.id], !kids.isEmpty {
                el.setAccessibilityChildren(kids)
            } else {
                el.setAccessibilityChildren(nil)
            }
        }

        for (id, oldEl) in elementCache where !seen.contains(id) {
            oldEl.invalidate()
        }
        elementCache = elementCache.filter { seen.contains($0.key) }
        orderedElements = next
    }
}

/// Semantic macOS `NSAccessibilityElement` projected directly from a `ZeroKitCore.HitRegion`,
/// including real `NSAccessibility` text-editing getters & range-to-screen-frame conversion for VoiceOver.
@MainActor
public final class ZeroKitAXElement: NSAccessibilityElement {
    public let regionID: String
    private weak var hostView: ZeroKitCanvasView?
    fileprivate var region: HitRegion?
    private var isValid: Bool = true

    public init(id: String, hostView: ZeroKitCanvasView) {
        self.regionID = id
        self.hostView = hostView
        super.init()
    }

    public func invalidate() {
        isValid = false
        region = nil
    }

    public func update(from region: HitRegion, parent: Any? = nil) {
        self.isValid = true
        self.region = region
        setAccessibilityParent(parent ?? hostView)
        setAccessibilityIdentifier(region.id)
        setAccessibilityLabel(region.label)
        setAccessibilityEnabled(region.isEnabled)
        setAccessibilityRole(Self.mapRole(region.role))
        switch region.role {
        case .toggle: setAccessibilitySubrole(.switch)
        case .searchField: setAccessibilitySubrole(.searchField)
        default: setAccessibilitySubrole(nil)
        }
        if let val = region.value {
            super.setAccessibilityValue(val)
        } else if region.role == .staticText || region.role == .heading {
            super.setAccessibilityValue(region.label)
        } else if region.role == .toggle {
            super.setAccessibilityValue(region.isSelected ? 1 : 0)
        } else {
            super.setAccessibilityValue(nil)
        }
        if region.role == .heading {
            setAccessibilityTitle(region.label)
        }
    }

    public override func accessibilityFrame() -> NSRect {
        guard isValid, let host = hostView, let win = host.window,
              let r = host.axBridge.currentRegion(for: regionID) ?? region else { return .zero }
        let baseRect = r.screenBoundingRectPt
        let clipped = r.clipRectPt.map { baseRect.intersection($0) } ?? baseRect
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return .zero }
        let inWin = host.convert(clipped, to: nil)
        return win.convertToScreen(inWin)
    }

    public override func isAccessibilityFocused() -> Bool {
        guard isValid, let host = hostView else { return false }
        return host.focusedElementID == regionID
    }

    public override func setAccessibilityFocused(_ focused: Bool) {
        guard isValid, let host = hostView else { return }
        if focused {
            host.focusedElementID = regionID
            _ = host.controller?.scrollRegionToVisible(regionID: regionID)
            host.requestRender()
        } else if host.focusedElementID == regionID {
            host.focusedElementID = nil
            host.requestRender()
        }
    }

    public override func accessibilityPerformPress() -> Bool {
        guard isValid, let host = hostView,
              let r = host.axBridge.currentRegion(for: regionID) ?? region, r.isEnabled else { return false }
        host.performAccessibilityPress(regionID: r.id, centerPt: r.screenCenterPt)
        return true
    }

    public override func accessibilityPerformConfirm() -> Bool {
        guard isValid, let host = hostView else { return false }
        if host.controller?.activeTextInputContext?.id == regionID {
            host.controller?.handleTextInputSubmit()
            host.requestRender()
            return true
        }
        return accessibilityPerformPress()
    }

    public override func setAccessibilityValue(_ value: Any?) {
        super.setAccessibilityValue(value)
        guard isValid, let str = value as? String, let host = hostView,
              host.controller?.activeTextInputContext?.id == regionID else { return }
        host.controller?.mutateActiveTextEditor { editor in
            editor.setText(str)
        }
        host.requestRender()
    }

    public override func setAccessibilitySelectedText(_ selectedText: String?) {
        guard isValid, let str = selectedText, let host = hostView,
              host.controller?.activeTextInputContext?.id == regionID else { return }
        host.controller?.mutateActiveTextEditor { editor in
            editor.insertText(str)
        }
        host.requestRender()
    }

    // MARK: - Native macOS Accessibility Text Protocol (VoiceOver / Screen Readers)

    private func textContext() -> (state: TextEditorState, ctx: ActiveTextInputContext, atlas: GlyphAtlas)? {
        guard let host = hostView,
              let r = region,
              r.role == .textField || r.role == .textArea || r.role == .searchField,
              let pair = host.controller?.textEditorContext(forRegionID: regionID) else {
            return nil
        }
        return (pair.state, pair.ctx, host.compositor.atlas)
    }

    public override func accessibilityNumberOfCharacters() -> Int {
        if let tc = textContext() { return tc.state.utf16Length }
        let text = region?.value ?? ((region?.role == .staticText || region?.role == .heading) ? region?.label : nil)
        return (text as NSString?)?.length ?? 0
    }

    public override func accessibilitySelectedText() -> String? {
        textContext()?.state.selectedText
    }

    public override func accessibilitySelectedTextRange() -> NSRange {
        guard let tc = textContext() else { return NSRange(location: 0, length: 0) }
        return NSRange(location: tc.state.selectionUTF16.lowerBound, length: tc.state.selectionUTF16.count)
    }

    public override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        guard let host = hostView, range.location != NSNotFound, range.location >= 0,
              host.controller?.activeTextInputContext?.id == regionID else { return }
        host.controller?.mutateActiveTextEditor { editor in
            let len = editor.utf16Length
            let lo = max(0, min(len, range.location))
            let add = max(0, min(len - lo, range.length))
            let hi = lo + add
            editor.setSelection(utf16Range: lo..<hi, anchor: lo)
        }
        host.requestRender()
    }

    public override func accessibilityVisibleCharacterRange() -> NSRange {
        NSRange(location: 0, length: accessibilityNumberOfCharacters())
    }

    public override func accessibilityString(for range: NSRange) -> String? {
        guard range.location != NSNotFound, range.location >= 0 else { return nil }
        if let tc = textContext() {
            let len = tc.state.utf16Length
            let lo = max(0, min(len, range.location))
            let add = max(0, min(len - lo, range.length))
            return tc.state.substring(inUTF16Range: lo..<(lo + add))
        }
        let fallback = region?.value ?? ((region?.role == .staticText || region?.role == .heading) ? region?.label : nil)
        guard let val = fallback as NSString? else { return nil }
        let lo = max(0, min(val.length, range.location))
        let add = max(0, min(val.length - lo, range.length))
        return val.substring(with: NSRange(location: lo, length: add))
    }

    public override func accessibilityLine(for index: Int) -> Int {
        guard let tc = textContext() else { return 0 }
        return tc.ctx.layout.lineIndex(forUTF16: index)
    }

    public override func accessibilityRange(forLine line: Int) -> NSRange {
        guard let tc = textContext(), line >= 0, line < tc.ctx.layout.lines.count else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let r = tc.ctx.layout.lines[line].utf16Range
        return NSRange(location: r.lowerBound, length: r.count)
    }

    public override func accessibilityFrame(for range: NSRange) -> NSRect {
        guard let host = hostView, let win = host.window, let tc = textContext(),
              range.location != NSNotFound, range.location >= 0 else {
            return accessibilityFrame()
        }
        let len = tc.state.utf16Length
        let lo = max(0, min(len, range.location))
        let span = max(1, max(0, range.length))
        let hi = lo + min(span, len - lo)
        let p0 = tc.ctx.layout.caretPoint(forUTF16: lo, atlas: tc.atlas)
        let p1 = tc.ctx.layout.caretPoint(forUTF16: hi, atlas: tc.atlas)
        let x = tc.ctx.rectPt.minX + 12 + CGFloat(min(p0.xPt, p1.xPt) - tc.state.scrollX)
        let y = tc.ctx.rectPt.minY + 10 + CGFloat(min(p0.yPt, p1.yPt) - tc.state.scrollY)
        let w = max(6.0, CGFloat(abs(p1.xPt - p0.xPt)))
        let h = max(CGFloat(tc.ctx.layout.lineHeightPt), CGFloat(abs(p1.yPt - p0.yPt)) + CGFloat(tc.ctx.layout.lineHeightPt))
        let inWin = host.convert(NSRect(x: x, y: y, width: w, height: h), to: nil)
        return win.convertToScreen(inWin)
    }

    public static func mapRole(_ role: AXRole) -> NSAccessibility.Role {
        switch role {
        case .button: return .button
        case .toggle: return .checkBox
        case .tab: return .radioButton
        case .slider: return .slider
        case .popUpButton: return .popUpButton
        case .menu: return .menu
        case .menuItem: return .menuItem
        case .progressIndicator: return .progressIndicator
        case .link: return .link
        case .image: return .image
        case .table: return .table
        case .cell: return .cell
        case .textField, .searchField: return .textField
        case .textArea: return .textArea
        case .card, .group: return .group
        case .scrollArea: return .scrollArea
        case .list: return .list
        case .row: return .row
        case .heading: return NSAccessibility.Role(rawValue: "AXHeading")
        case .staticText: return .staticText
        }
    }

    /// Exact exported AppKit `NSAccessibility.Role` string (`AXRadioButton`, `AXTextArea`, etc.).
    public static func exportedRoleName(for role: AXRole) -> String {
        mapRole(role).rawValue
    }
}
#endif
