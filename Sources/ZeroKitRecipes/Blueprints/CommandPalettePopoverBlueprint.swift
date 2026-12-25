import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Blueprint 4: Command Palette (`⌘K`) + Anchored Liquid Glass Popover (~145 LOC).
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app and customize freely.
/// Demonstrates:
/// - `ZeroKitOverlayManager` monotonic modal stack + `anchoredPopoverRect` auto-flip placement
/// - Fast substring filtering + keyboard Up/Down/Return/Escape navigation
/// - Pure-Metal Liquid Glass surface + hardware vibrancy text + VoiceOver modal Z-order gating
public final class CommandPalettePopoverBlueprint {
    public struct Command: Equatable, Sendable {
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

    public var overlays = ZeroKitOverlayManager()
    public var commands: [Command]
    public var query: String = ""
    public var highlightedIndex: Int = 0
    public var popoverAnchorRectPt: CGRect? = nil
    public var onExecute: ((Command) -> Void)?

    public var isPaletteOpen: Bool { overlays.contains(id: "palette") }
    public var isPopoverOpen: Bool { overlays.contains(id: "popover") }
    public var modalMinZOrder: Int? { overlays.activeModalMinZOrder }

    public var filteredCommands: [Command] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return commands }
        return commands.filter { $0.title.lowercased().contains(q) || $0.id.lowercased().contains(q) }
    }

    public init(commands: [Command] = [
        Command(id: "new_doc", title: "New Document", shortcut: "⌘N", symbol: "doc.badge.plus"),
        Command(id: "toggle_sidebar", title: "Toggle Sidebar", shortcut: "⌥⌘S", symbol: "sidebar.leading"),
        Command(id: "toggle_theme", title: "Toggle Appearance", shortcut: "⇧⌘L", symbol: "circle.lefthalf.filled"),
        Command(id: "export_png", title: "Export Retina Snapshot", shortcut: "⇧⌘E", symbol: "camera"),
        Command(id: "preferences", title: "Open Preferences", shortcut: "⌘,", symbol: "gearshape")
    ]) {
        self.commands = commands
    }

    public func togglePalette() {
        if isPaletteOpen {
            overlays.dismiss(id: "palette")
        } else {
            query = ""
            highlightedIndex = 0
            overlays.present(id: "palette", kind: .modal, dismissOnClickOutside: true, dismissOnEscape: true)
        }
    }

    public func togglePopover(anchorRectPt: CGRect) {
        if isPopoverOpen {
            overlays.dismiss(id: "popover")
        } else {
            popoverAnchorRectPt = anchorRectPt
            overlays.present(id: "popover", kind: .popover, dismissOnClickOutside: true, dismissOnEscape: true)
        }
    }

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        overlays.step(dt: dt, reduceMotion: reduceMotion)
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        if event.modifiers.contains(.command) && event.charactersIgnoringModifiers.lowercased() == "k" {
            togglePalette()
            return true
        }
        if event.keyCode == 53 { // Escape
            return overlays.handleEscape().handled
        }
        guard isPaletteOpen, overlays.topModal?.id == "palette" else { return false }
        let visibleList = Array(filteredCommands.prefix(7))
        if event.keyCode == 125 && !visibleList.isEmpty { // Down
            highlightedIndex = (highlightedIndex + 1) % visibleList.count
            return true
        }
        if event.keyCode == 126 && !visibleList.isEmpty { // Up
            highlightedIndex = (highlightedIndex - 1 + visibleList.count) % visibleList.count
            return true
        }
        if event.keyCode == 36 && visibleList.indices.contains(highlightedIndex) { // Return
            let cmd = visibleList[highlightedIndex]
            overlays.dismiss(id: "palette")
            onExecute?(cmd)
            return true
        }
        if event.keyCode == 51 && !query.isEmpty { // Backspace
            query.removeLast()
            highlightedIndex = 0
            return true
        }
        if !event.characters.isEmpty && !event.modifiers.contains(.command) && !event.modifiers.contains(.control) {
            query.append(event.characters)
            highlightedIndex = 0
            return true
        }
        return false
    }

    public func draw(into ctx: RenderContext, viewportPt: CGSize, hoveredID: String?) {
        // 1. Anchored Popover (auto-flips cleanly within viewport bounds)
        if let pop = overlays.entry(id: "popover"), let anchor = popoverAnchorRectPt {
            let p = pop.progress
            let popSize = CGSize(width: 240, height: 118)
            let placement = ZeroKitOverlayManager.anchoredPopoverRect(
                anchor: anchor,
                size: popSize,
                viewport: viewportPt,
                preferredEdge: .bottom
            )
            let popRect = placement.rectPt
            overlays.updateContentRect(id: "popover", rectPt: popRect)
            ctx.addSoftShadow(popRect, radiusPt: 14, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.28 * p), layer: .overlay)
            ctx.addLiquidGlass(popRect, radiusPt: 14, opacity: p, layer: .overlay)
            let label = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
            ctx.drawText("Anchored Liquid Glass Popover", xPt: Float(popRect.minX + 14), yPt: Float(popRect.minY + 14), role: .semibold, sizePt: 13, color: label.color, layer: .overlay, vibrancy: label.vibrancy)
            ctx.drawText("Auto-flips near window edges and dismisses cleanly on Escape or click-outside.", xPt: Float(popRect.minX + 14), yPt: Float(popRect.minY + 40), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: popRect.width - 28, layer: .overlay)
        }

        // 2. Centered Command Palette
        if let pal = overlays.entry(id: "palette") {
            let p = pal.progress
            let list = filteredCommands
            let rowH: CGFloat = 38
            let headerH: CGFloat = 48
            let w: CGFloat = min(520, viewportPt.width - 48)
            let h: CGFloat = headerH + CGFloat(max(1, min(7, list.count))) * rowH + 14
            let rect = CGRect(x: round((viewportPt.width - w) * 0.5), y: round(viewportPt.height * 0.16), width: w, height: h)
            overlays.updateContentRect(id: "palette", rectPt: rect)

            ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: SIMD4(0, 0, 0, 0.28 * p), layer: .overlay)
            ctx.addSoftShadow(rect, radiusPt: 18, sigmaPt: 26, offsetYPt: 14, color: SIMD4(0, 0, 0, 0.42 * p), layer: .overlay)
            ctx.addLiquidGlass(rect, radiusPt: 18, opacity: p, layer: .overlay)

            ctx.drawSymbol("magnifyingglass", centerXPt: Float(rect.minX + 24), centerYPt: Float(rect.minY + headerH * 0.5), pointSize: 14, role: .medium, color: ctx.palette.textSecondary, layer: .overlay)
            let qText = query.isEmpty ? "Type a command..." : query
            ctx.drawText(qText, xPt: Float(rect.minX + 44), yPt: Float(rect.minY + 15), role: .regular, sizePt: 15, color: query.isEmpty ? ctx.palette.textMuted : ctx.palette.textPrimary, layer: .overlay)
            ctx.addRect(CGRect(x: rect.minX + 12, y: rect.minY + headerH, width: rect.width - 24, height: 0.75), fill: ctx.palette.border, layer: .overlay)

            for (idx, cmd) in list.prefix(7).enumerated() {
                let rowR = CGRect(x: rect.minX + 8, y: rect.minY + headerH + 6 + CGFloat(idx) * rowH, width: rect.width - 16, height: rowH - 2)
                let hitID = "palette.\(cmd.id)"
                let active = (idx == highlightedIndex) || (hoveredID == hitID)
                if active {
                    ctx.addRect(rowR, radiusPt: 10, fill: ctx.palette.accentSoft, layer: .overlay)
                }
                ctx.drawSymbol(cmd.symbol, centerXPt: Float(rowR.minX + 20), centerYPt: Float(rowR.midY), pointSize: 13.5, role: .medium, color: active ? ctx.palette.accent : ctx.palette.textSecondary, layer: .overlay)
                ctx.drawText(cmd.title, xPt: Float(rowR.minX + 38), yPt: Float(rowR.midY - 7.5), role: .medium, sizePt: 13.5, color: ctx.palette.textPrimary, layer: .overlay)
                if !cmd.shortcut.isEmpty {
                    let sw = ctx.atlas.measureWidth(text: cmd.shortcut, role: .mono, sizePt: 11.5)
                    ctx.drawText(cmd.shortcut, xPt: Float(rowR.maxX - sw - 12), yPt: Float(rowR.midY - 6.5), role: .mono, sizePt: 11.5, color: ctx.palette.textMuted, layer: .overlay)
                }
                if !pal.isDismissing {
                    ctx.registerHit(HitRegion(id: hitID, rectPt: rowR, zOrder: pal.baseZOrder + 20, role: .button, label: cmd.title, cursor: .pointingHand))
                }
            }
        }
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        guard id.hasPrefix("palette.") else { return false }
        let key = String(id.dropFirst("palette.".count))
        guard let cmd = commands.first(where: { $0.id == key }) else { return false }
        overlays.dismiss(id: "palette")
        onExecute?(cmd)
        return true
    }
}
