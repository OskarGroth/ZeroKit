import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Chrome Component: Command Palette (`⌘K`) + Anchored Liquid Glass Popover.
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app (`zerokit add command-palette`)
/// and customize freely.
/// Demonstrates:
/// - `OverlayManager` monotonic modal stack + `anchoredPopoverRect` auto-flip/shrink + focus restoration
/// - `ComboboxBehavior` backed by `TextEditorState` (IME-safe editing, scored fuzzy+substring search, scrollable results)
/// - `ShortcutRouter` (`⌘K`) + pure-Metal Liquid Glass surface + VoiceOver modal Z-order gating
public final class CommandPalette {
    public struct Command: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let shortcut: String
        public let symbol: String

        public init(id: String, title: String, shortcut: String = "", symbol: String = "command") {
            self.id = id
            self.title = title
            self.shortcut = shortcut
            self.symbol = symbol
        }
    }

    public var overlays = OverlayManager()
    public var combobox: ComboboxBehavior<Command>
    public let shortcuts = ShortcutRouter()
    public var popoverAnchorRectPt: CGRect? = nil
    public var popoverTitle: String = ""
    public var popoverBody: String = ""
    public var popoverSizePt: CGSize = CGSize(width: 240, height: 118)
    public var popoverContent: ((RenderContext, CGRect) -> Void)?
    public var onExecute: ((Command) -> Void)?
    public var onRestoreFocus: ((String) -> Void)?

    public var commands: [Command] {
        get { combobox.items }
        set {
            combobox.items = newValue
            combobox.clampHighlightAndScroll()
        }
    }
    public var query: String {
        get { combobox.editor.text }
        set {
            combobox.editor.setText(newValue, selectAll: false)
            combobox.highlightedIndex = 0
            combobox.scrollTopIndex = 0
        }
    }
    public var highlightedIndex: Int {
        get { combobox.highlightedIndex }
        set {
            combobox.highlightedIndex = newValue
            combobox.clampHighlightAndScroll()
        }
    }

    public var isPaletteOpen: Bool { overlays.contains(id: "palette") }
    public var isPopoverOpen: Bool { overlays.contains(id: "popover") }
    public var modalMinZOrder: Int? { overlays.activeModalMinZOrder }
    public var filteredCommands: [Command] { combobox.filteredItems }

    public init(commands: [Command] = []) {
        self.combobox = ComboboxBehavior(items: commands, maxVisibleRows: 7) { $0.title }
        self.shortcuts.register(
            ShortcutDescriptor(
                id: "toggle_palette",
                title: "Toggle Command Palette",
                chord: .cmd("k"),
                allowDuringTextEditing: true
            )
        ) { [weak self] in
            self?.togglePalette(savedFocusID: self?.pendingSavedFocusID)
        }
    }

    private var pendingSavedFocusID: String? = nil

    public func togglePalette(savedFocusID: String? = nil) {
        if isPaletteOpen {
            if let restored = overlays.dismiss(id: "palette") {
                onRestoreFocus?(restored)
            }
        } else {
            combobox.reset()
            overlays.present(id: "palette", kind: .modal, savedFocusID: savedFocusID, dismissOnClickOutside: true, dismissOnEscape: true)
        }
    }

    public func togglePopover(anchorRectPt: CGRect, savedFocusID: String? = nil) {
        if isPopoverOpen {
            if let restored = overlays.dismiss(id: "popover") {
                onRestoreFocus?(restored)
            }
        } else {
            popoverAnchorRectPt = anchorRectPt
            overlays.present(id: "popover", kind: .popover, savedFocusID: savedFocusID, dismissOnClickOutside: true, dismissOnEscape: true)
        }
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        let res = overlays.handlePointerDown(at: pointPt)
        if let restored = res.restoredFocusID {
            onRestoreFocus?(restored)
        }
        return res.consumed
    }

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        overlays.step(dt: dt, reduceMotion: reduceMotion)
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String? = nil) -> Bool {
        pendingSavedFocusID = focusedID
        if shortcuts.dispatch(event, isEditingText: isPaletteOpen) != nil {
            pendingSavedFocusID = nil
            return true
        }
        pendingSavedFocusID = nil
        if event.keyCode == 53 { // Escape (IME-first if marked composition is active)
            if isPaletteOpen && combobox.editor.hasMarkedText {
                combobox.editor.setMarkedText("", selectedRangeRelative: 0..<0)
                return true
            }
            let esc = overlays.handleEscape()
            if let restored = esc.restoredFocusID {
                onRestoreFocus?(restored)
            }
            return esc.handled
        }
        guard isPaletteOpen, overlays.topModal?.id == "palette" else { return false }
        if event.keyCode == 125 { // Down
            combobox.moveHighlight(by: 1)
            return true
        }
        if event.keyCode == 126 { // Up
            combobox.moveHighlight(by: -1)
            return true
        }
        if event.keyCode == 115 { // Home
            combobox.highlightedIndex = 0
            combobox.clampHighlightAndScroll()
            return true
        }
        if event.keyCode == 119 { // End
            combobox.highlightedIndex = max(0, combobox.filteredItems.count - 1)
            combobox.clampHighlightAndScroll()
            return true
        }
        if event.keyCode == 36 { // Return (commit active IME composition first without executing!)
            if combobox.editor.hasMarkedText {
                combobox.editor.unmarkText()
                return true
            }
            if let cmd = combobox.highlightedItem() {
                if let restored = overlays.dismiss(id: "palette") {
                    onRestoreFocus?(restored)
                }
                onExecute?(cmd)
                return true
            }
            return false
        }
        if event.keyCode == 51 { // Backspace via TextEditorState
            combobox.editor.perform(.deleteBackward)
            combobox.highlightedIndex = 0
            combobox.scrollTopIndex = 0
            return true
        }
        if event.keyCode == 123 { // Left caret
            combobox.editor.perform(.moveLeft)
            return true
        }
        if event.keyCode == 124 { // Right caret
            combobox.editor.perform(.moveRight)
            return true
        }
        // Reject control characters / function keys so Tab, F-keys, etc. never leak into query text
        let printable = event.characters.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F && !($0.value >= 0xF700 && $0.value <= 0xF8FF) }
        if !printable.isEmpty && !event.modifiers.contains(.command) && !event.modifiers.contains(.control) {
            combobox.editor.insertText(String(String.UnicodeScalarView(printable)))
            combobox.highlightedIndex = 0
            combobox.scrollTopIndex = 0
            return true
        }
        return false
    }

    public func draw(into ctx: RenderContext, viewportPt: CGSize, hoveredID: String?) {
        // 1. Anchored Popover (auto-flips cleanly within viewport bounds)
        if let pop = overlays.entry(id: "popover"), let anchor = popoverAnchorRectPt {
            let p = pop.progress
            let placement = OverlayManager.anchoredPopoverRect(
                anchor: anchor,
                size: popoverSizePt,
                viewport: viewportPt,
                preferredEdge: .bottom
            )
            let popRect = placement.rectPt
            overlays.updateContentRect(id: "popover", rectPt: popRect)
            ctx.addSoftShadow(popRect, radiusPt: 14, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.28 * p), occluderOpaque: true, layer: .overlay)
            ctx.addLiquidGlass(popRect, radiusPt: 14, opacity: p, layer: .overlay)
            if let popoverContent {
                popoverContent(ctx, popRect)
            } else {
                let label = GlyphVibrancy.glassPrimary(isLightMode: ctx.palette.isLight)
                let subLabel = GlyphVibrancy.glassSecondary(isLightMode: ctx.palette.isLight)
                if !popoverTitle.isEmpty {
                    ctx.drawText(popoverTitle, xPt: Float(popRect.minX + 14), yPt: Float(popRect.minY + 14), role: .semibold, sizePt: 13, color: label.color, layer: .overlay, vibrancy: label.vibrancy)
                }
                if !popoverBody.isEmpty {
                    ctx.drawText(popoverBody, xPt: Float(popRect.minX + 14), yPt: Float(popRect.minY + 40), role: .regular, sizePt: 11.5, color: subLabel.color, maxWidthPt: popRect.width - 28, layer: .overlay, vibrancy: subLabel.vibrancy)
                }
            }
        }

        // 2. Centered Command Palette
        if let pal = overlays.entry(id: "palette") {
            let p = pal.progress
            let rowH: CGFloat = 38
            let headerH: CGFloat = 48
            let bottomPad: CGFloat = 14
            let topY: CGFloat = round(min(viewportPt.height * 0.16, max(12, viewportPt.height - (headerH + rowH + bottomPad + 12))))
            let availRowsH = max(rowH, viewportPt.height - topY - 12 - headerH - bottomPad)
            let maxFitRows = max(1, Int(floor(availRowsH / rowH)))
            let slice = combobox.visibleSlice(maxRows: maxFitRows)
            let w: CGFloat = min(520, max(240, viewportPt.width - 48))
            let h: CGFloat = headerH + CGFloat(max(1, slice.items.count)) * rowH + bottomPad
            let rect = CGRect(x: round((viewportPt.width - w) * 0.5), y: topY, width: w, height: h)
            overlays.updateContentRect(id: "palette", rectPt: rect)

            ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: SIMD4(0, 0, 0, 0.28 * p), layer: .overlay)
            ctx.addSoftShadow(rect, radiusPt: 18, sigmaPt: 26, offsetYPt: 14, color: SIMD4(0, 0, 0, 0.42 * p), occluderOpaque: true, layer: .overlay)
            ctx.addLiquidGlass(rect, radiusPt: 18, opacity: p, layer: .overlay)

            let gPrim = GlyphVibrancy.glassPrimary(isLightMode: ctx.palette.isLight)
            let gSec = GlyphVibrancy.glassSecondary(isLightMode: ctx.palette.isLight)
            ctx.drawSymbol("magnifyingglass", centerXPt: Float(rect.minX + 24), centerYPt: Float(rect.minY + headerH * 0.5), pointSize: 14, role: .medium, color: gSec.color, layer: .overlay, vibrancy: gSec.vibrancy)
            let qText = query.isEmpty ? "Type a command..." : query
            let qTextY = ctx.centeredTextOriginY(centerYPt: rect.minY + headerH * 0.5, role: .regular, sizePt: 15, applyTextScale: false)
            let qInk = query.isEmpty ? gSec : gPrim
            ctx.drawText(qText, xPt: Float(rect.minX + 44), yPt: qTextY, role: .regular, sizePt: 15, color: qInk.color, layer: .overlay, vibrancy: qInk.vibrancy)
            ctx.addRect(CGRect(x: rect.minX + 12, y: rect.minY + headerH, width: rect.width - 24, height: 0.75), fill: ctx.palette.border, layer: .overlay)

            for (localIdx, cmd) in slice.items.enumerated() {
                let globalIdx = slice.startIndex + localIdx
                let rowR = CGRect(x: rect.minX + 8, y: rect.minY + headerH + 6 + CGFloat(localIdx) * rowH, width: rect.width - 16, height: rowH - 2)
                let hitID = "palette.\(cmd.id)"
                let active = (globalIdx == highlightedIndex) || (hoveredID == hitID)
                if active {
                    ctx.addRect(rowR, radiusPt: 10, fill: ctx.palette.accentSoft, layer: .overlay)
                }
                ctx.drawSymbol(cmd.symbol, centerXPt: Float(rowR.minX + 20), centerYPt: Float(rowR.midY), pointSize: 13.5, role: .medium, color: active ? ctx.palette.accent : gSec.color, layer: .overlay, vibrancy: active ? .none : gSec.vibrancy)
                let rowTitleY = ctx.centeredTextOriginY(centerYPt: rowR.midY, role: .medium, sizePt: 13.5, applyTextScale: false)
                ctx.drawText(cmd.title, xPt: Float(rowR.minX + 38), yPt: rowTitleY, role: .medium, sizePt: 13.5, color: gPrim.color, layer: .overlay, vibrancy: gPrim.vibrancy)
                if !cmd.shortcut.isEmpty {
                    let sw = ctx.measureWidth(cmd.shortcut, role: .mono, sizePt: 11.5, applyTextScale: true)
                    let shortY = ctx.centeredTextOriginY(centerYPt: rowR.midY, role: .mono, sizePt: 11.5, applyTextScale: true)
                    ctx.drawText(cmd.shortcut, xPt: Float(rowR.maxX - sw - 12), yPt: shortY, role: .mono, sizePt: 11.5, color: gSec.color, layer: .overlay, vibrancy: gSec.vibrancy, applyTextScale: true)
                }
                if !pal.isDismissing {
                    ctx.registerHit(HitRegion(id: hitID, rectPt: rowR, zOrder: pal.baseZOrder + 20, role: .menuItem, label: cmd.title, groupID: "palette", isSelected: globalIdx == highlightedIndex, cursor: .pointingHand, focusGroupID: "palette"))
                }
            }
        }
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        guard id.hasPrefix("palette.") else { return false }
        let key = String(id.dropFirst("palette.".count))
        guard let cmd = commands.first(where: { $0.id == key }) else { return false }
        if let restored = overlays.dismiss(id: "palette") {
            onRestoreFocus?(restored)
        }
        onExecute?(cmd)
        return true
    }
}
