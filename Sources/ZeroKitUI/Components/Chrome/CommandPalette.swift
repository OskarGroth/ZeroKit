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
    public typealias Command = ComboboxAtom.Option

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
        set { combobox.items = newValue }
    }
    public var query: String {
        get { combobox.editor.text }
        set { combobox.editor.setText(newValue, selectAll: false) }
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
    /// Tracks how many result rows were actually displayable in the last `draw(...)` call (`nil` before first draw).
    private var lastRenderedRowCount: Int? = nil

    public func togglePalette(savedFocusID: String? = nil) {
        if isPaletteOpen {
            lastRenderedRowCount = nil
            if let restored = overlays.dismiss(id: "palette") {
                onRestoreFocus?(restored)
            }
        } else {
            combobox.reset()
            lastRenderedRowCount = nil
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
        switch combobox.handleKeyDown(event) {
        case .handled:
            return true
        case .submit(let itemIndex):
            guard lastRenderedRowCount != 0 else { return false } // Never run a command the viewport is too short to show
            let command = combobox.items[itemIndex]
            lastRenderedRowCount = nil
            if let restored = overlays.dismiss(id: "palette") {
                onRestoreFocus?(restored)
            }
            onExecute?(command)
            return true
        case .ignored:
            if event.keyCode == 36 { return false }
        }
        if event.keyCode == 51 { // Backspace via TextEditorState
            combobox.editor.perform(.deleteBackward)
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
            let popScale: Float = ctx.reduceMotion ? 1.0 : (0.96 + 0.04 * p)
            ctx.withRigidBody(pivotPt: CGPoint(x: popRect.midX, y: popRect.midY), scale: popScale) {
                if !ctx.reduceTransparency {
                    ctx.addSoftShadow(popRect, radiusPt: 14, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.28 * p), occluderOpaque: true, layer: .overlay)
                }
                ctx.addLiquidGlass(popRect, radiusPt: 14, opacity: p, layer: .overlay)
                ctx.withOpacity(p) {
                    if let popoverContent {
                        if pop.isDismissing {
                            ctx.withHitsDisabled { popoverContent(ctx, popRect) }
                        } else {
                            popoverContent(ctx, popRect)
                        }
                    } else {
                        let label = ctx.glassInk(.primary)
                        let subLabel = ctx.glassInk(.secondary)
                        if !popoverTitle.isEmpty {
                            ctx.drawText(popoverTitle, xPt: Float(popRect.minX + 14), yPt: Float(popRect.minY + 14), role: .semibold, sizePt: 13, ink: label, layer: .overlay)
                        }
                        if !popoverBody.isEmpty {
                            ctx.drawText(popoverBody, xPt: Float(popRect.minX + 14), yPt: Float(popRect.minY + 40), role: .regular, sizePt: 11.5, ink: subLabel, maxWidthPt: popRect.width - 28, layer: .overlay)
                        }
                    }
                }
            }
        }

        // 2. Centered Command Palette
        let hitCountBefore = ctx.hitRegions.count
        if ComboboxAtom.draw(
            into: ctx,
            behavior: combobox,
            overlays: &overlays,
            overlayID: "palette",
            placeholder: "Type a command...",
            viewportPt: viewportPt,
            hoveredID: hoveredID
        ) != nil {
            lastRenderedRowCount = ctx.hitRegions.count - hitCountBefore // One hit region per visible row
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
