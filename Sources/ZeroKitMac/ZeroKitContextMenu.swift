#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ObjectiveC
import ZeroKitCore
import simd

// MARK: - NSMenuItem Pure-Metal Styling Metadata

private nonisolated(unsafe) var kZeroKitMenuSymbolNameKey: UInt8 = 0
private nonisolated(unsafe) var kZeroKitMenuDestructiveKey: UInt8 = 0

public extension NSMenuItem {
    /// Optional SF Symbol name rendered in the leading icon column of `ZeroKitContextMenuOverlay`.
    var zeroKitSymbolName: String? {
        get { objc_getAssociatedObject(self, &kZeroKitMenuSymbolNameKey) as? String }
        set { objc_setAssociatedObject(self, &kZeroKitMenuSymbolNameKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }

    /// Marks the item as destructive (tinted crimson in `ZeroKitContextMenuOverlay`).
    var zeroKitIsDestructive: Bool {
        get { (objc_getAssociatedObject(self, &kZeroKitMenuDestructiveKey) as? Bool) ?? false }
        set { objc_setAssociatedObject(self, &kZeroKitMenuDestructiveKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

// MARK: - Pure-Metal Apple Liquid Glass Context Menu (120Hz, Zero Run-Loop Freeze)

/// Renders any `NSMenu` directly in pure Metal as an authentic macOS 26/27 Apple Liquid Glass
/// context menu with real optical backdrop refraction, cascading submenus, SF Symbols, subtitles,
/// keyboard shortcuts, full `↑↓←→⏎⎋` navigation, and click-hold-drag-release muscle memory —
/// without blocking the main run loop or stalling 120Hz ProMotion rendering.
@MainActor
public final class ZeroKitContextMenuOverlay {
    public struct MenuRow {
        public let id: String
        public let nsItem: NSMenuItem
        public let title: String
        public let subtitle: String?
        public let symbolName: String?
        public let isDestructive: Bool
        public let isSeparator: Bool
        public let isEnabled: Bool
        public let shortcutText: String?
        public let submenuRows: [MenuRow]?

        public var isSelectable: Bool {
            !isSeparator && isEnabled
        }
    }

    private struct LaidOutPanel {
        let rows: [MenuRow]
        let panelRect: CGRect
        let rowRects: [CGRect]
        let hasLeadingColumn: Bool
    }

    public enum EventResult {
        case consumed
        case dismiss
        case activate(NSMenuItem)
    }

    private let rootRows: [MenuRow]
    public let anchorPt: CGPoint
    private let openedAt: CFTimeInterval
    private var openSpring: Spring1D
    private var submenuSpring: Spring1D

    private var hoveredRootIndex: Int?
    private var openSubmenuParentIndex: Int?
    private var hoveredSubmenuIndex: Int?
    private var focusInSubmenu: Bool = false
    private var rightDragDistance: CGFloat = 0
    private var leftDragDistance: CGFloat = 0
    private var isTrackingLeftPress: Bool = false
    private var openedViaControlClick: Bool = false
    private var isClosing: Bool = false
    private var submenuGraceAnchorPt: CGPoint?
    private var submenuGraceEnteredAt: CFTimeInterval = 0

    // Cached layout from last `draw` / `ensureLayout` so pointer & key events hit exact geometry
    private var cachedRootPanel: LaidOutPanel?
    private var cachedSubmenuPanel: LaidOutPanel?
    private var lastViewportPt: CGSize = .zero
    private var lastScale: Float = 2.0
    private var lastIsRTL: Bool = false

    public var isEmpty: Bool {
        rootRows.isEmpty
    }

    public var isDismissing: Bool { isClosing }
    public var isFinishedClosing: Bool { isClosing && openSpring.value <= 0.015 }

    public var rootPanelRectPt: CGRect {
        cachedRootPanel?.panelRect ?? .zero
    }

    public var submenuPanelRectPt: CGRect? {
        cachedSubmenuPanel?.panelRect
    }

    public var highlightedRootIndex: Int? {
        hoveredRootIndex
    }

    public var highlightedSubmenuIndex: Int? {
        hoveredSubmenuIndex
    }

    public init?(
        menu: NSMenu,
        anchorPt: CGPoint,
        openedAt: CFTimeInterval = CACurrentMediaTime(),
        openedViaControlClick: Bool = false
    ) {
        let parsed = Self.parseRows(from: menu, prefix: "root")
        guard !parsed.isEmpty else { return nil }
        self.rootRows = parsed
        self.anchorPt = anchorPt
        self.openedAt = openedAt
        self.openedViaControlClick = openedViaControlClick
        // Snappy macOS 26 Liquid Glass pop (~110ms settle, critically damped)
        self.openSpring = Spring1D(value: 0.0, target: 1.0, velocity: 0, stiffness: 680, damping: 48, epsilon: 0.002)
        self.submenuSpring = Spring1D(value: 1.0, target: 1.0, velocity: 0, stiffness: 680, damping: 48, epsilon: 0.002)
    }

    public func beginDismiss() {
        guard !isClosing else { return }
        isClosing = true
        openSpring.stiffness = 780
        openSpring.damping = 54
        openSpring.target = 0.0
    }

    private static func parseRows(from menu: NSMenu, prefix: String) -> [MenuRow] {
        var raw: [MenuRow] = []
        raw.reserveCapacity(menu.items.count)
        for (i, item) in menu.items.enumerated() where !item.isHidden {
            if item.isSeparatorItem {
                raw.append(MenuRow(
                    id: "\(prefix):sep:\(i)",
                    nsItem: item,
                    title: "",
                    subtitle: nil,
                    symbolName: nil,
                    isDestructive: false,
                    isSeparator: true,
                    isEnabled: false,
                    shortcutText: nil,
                    submenuRows: nil
                ))
                continue
            }
            var subtitle: String?
            if #available(macOS 14.4, *) {
                if let sub = item.subtitle, !sub.isEmpty {
                    subtitle = sub
                }
            }
            let symbolName: String?
            if item.state == .on {
                symbolName = "checkmark"
            } else if let custom = item.zeroKitSymbolName, !custom.isEmpty {
                symbolName = custom
            } else {
                symbolName = nil
            }
            let subRows: [MenuRow]? = item.submenu.flatMap { sub in
                let parsed = parseRows(from: sub, prefix: "\(prefix):sub\(i)")
                return parsed.isEmpty ? nil : parsed
            }
            let enabled = item.isEnabled && (item.action != nil || subRows != nil)
            let shortcut = formatShortcut(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
            raw.append(MenuRow(
                id: "\(prefix):item:\(i)",
                nsItem: item,
                title: item.title,
                subtitle: subtitle,
                symbolName: symbolName,
                isDestructive: item.zeroKitIsDestructive,
                isSeparator: false,
                isEnabled: enabled,
                shortcutText: shortcut,
                submenuRows: subRows
            ))
        }

        // Collapse leading, trailing, and consecutive separators (exact AppKit NSMenu hygiene)
        var cleaned: [MenuRow] = []
        cleaned.reserveCapacity(raw.count)
        for row in raw {
            if row.isSeparator {
                if cleaned.isEmpty || cleaned.last?.isSeparator == true { continue }
            }
            cleaned.append(row)
        }
        while cleaned.last?.isSeparator == true {
            cleaned.removeLast()
        }
        return cleaned
    }

    private static func formatShortcut(key: String, modifiers: NSEvent.ModifierFlags) -> String? {
        guard !key.isEmpty else { return nil }
        var out = ""
        if modifiers.contains(.control) { out += "⌃" }
        if modifiers.contains(.option) { out += "⌥" }
        if modifiers.contains(.shift) { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        switch key {
        case "\r": out += "↩"
        case "\u{08}", "\u{7F}": out += "⌫"
        case "\u{1B}": out += "⎋"
        case " ": out += "Space"
        default: out += key.uppercased()
        }
        return out
    }

    // MARK: - Animation Step

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool) -> Bool {
        if reduceMotion {
            openSpring.snap(to: isClosing ? 0.0 : 1.0)
            submenuSpring.snap(to: 1.0)
            return false
        }
        let a = openSpring.step(dt: dt)
        let b = submenuSpring.step(dt: dt)
        return a || b
    }

    public var isAnimating: Bool {
        !openSpring.isSettled || !submenuSpring.isSettled
    }

    // MARK: - Layout

    private static let panelInsetPt: CGFloat = 10
    private static let panelPadYPt: CGFloat = 5
    private static let rowInsetXPt: CGFloat = 5
    private static let rowHeightStandardPt: CGFloat = 25
    private static let rowHeightSubtitlePt: CGFloat = 38
    private static let rowHeightSeparatorPt: CGFloat = 9
    private static let leadingIconColumnPt: CGFloat = 22
    private static let minWidthPt: CGFloat = 186
    private static let maxWidthPt: CGFloat = 310

    /// Measures exact normalized panel height (matching `parseRows` + `layoutPanel`) and checks whether
    /// both the root menu and every level-2 submenu fit inside `viewportPt` without clipping any command.
    public static func measureMenuFit(menu: NSMenu, viewportPt: CGSize) -> (rootHeightPt: CGFloat, fitsAllCommands: Bool, hasRows: Bool) {
        let rows = parseRows(from: menu, prefix: "measure")
        guard !rows.isEmpty else { return (0, false, false) }
        func panelHeight(for list: [MenuRow]) -> CGFloat {
            var total = panelPadYPt * 2
            for row in list {
                if row.isSeparator {
                    total += rowHeightSeparatorPt
                } else {
                    total += (row.subtitle != nil) ? rowHeightSubtitlePt : rowHeightStandardPt
                }
            }
            return total
        }
        let maxVisibleH = max(0, viewportPt.height - panelInsetPt * 2)
        let rootH = panelHeight(for: rows)
        var fits = (viewportPt.width >= minWidthPt + panelInsetPt * 2) && (rootH <= maxVisibleH + 0.5)
        if fits {
            for row in rows {
                if let sub = row.submenuRows, panelHeight(for: sub) > maxVisibleH + 0.5 {
                    fits = false
                    break
                }
            }
        }
        return (rootH, fits, true)
    }

    private func layoutPanel(
        rows: [MenuRow],
        desiredOrigin: CGPoint,
        parentRowRectForSubmenu: CGRect?,
        atlas: GlyphAtlas,
        viewportPt: CGSize,
        scale: Float,
        isRTL: Bool
    ) -> LaidOutPanel {
        let hasLeading = rows.contains { !$0.isSeparator && $0.symbolName != nil }
        let titleSizePt: CGFloat = 13.0
        let subtitleSizePt: CGFloat = 10.5
        let shortcutSizePt: CGFloat = 12.0

        var maxContentW: CGFloat = Self.minWidthPt
        var totalH: CGFloat = Self.panelPadYPt * 2
        var heights: [CGFloat] = []
        heights.reserveCapacity(rows.count)

        for row in rows {
            if row.isSeparator {
                heights.append(Self.rowHeightSeparatorPt)
                totalH += Self.rowHeightSeparatorPt
                continue
            }
            let h = (row.subtitle != nil) ? Self.rowHeightSubtitlePt : Self.rowHeightStandardPt
            heights.append(h)
            totalH += h

            let titleW = atlas.measureWidth(text: row.title, role: .regular, sizePt: titleSizePt)
            let subW: CGFloat = row.subtitle.map {
                atlas.measureWidth(text: $0, role: .regular, sizePt: subtitleSizePt)
            } ?? 0
            let trailW: CGFloat
            if row.submenuRows != nil {
                trailW = 20
            } else if let sc = row.shortcutText {
                trailW = atlas.measureWidth(text: sc, role: .regular, sizePt: shortcutSizePt) + 16
            } else {
                trailW = 0
            }
            let leadW: CGFloat = hasLeading ? Self.leadingIconColumnPt : 0
            let neededW = Self.rowInsetXPt * 2 + 12 + leadW + max(titleW, subW) + trailW + 12
            if neededW > maxContentW {
                maxContentW = neededW
            }
        }

        let maxAllowedW = max(120, viewportPt.width - Self.panelInsetPt * 2)
        let panelW = min(Self.maxWidthPt, min(maxAllowedW, ceil(maxContentW)))
        let panelH = min(max(44, viewportPt.height - Self.panelInsetPt * 2), totalH)

        var x: CGFloat
        var y: CGFloat
        if let parentRow = parentRowRectForSubmenu {
            let rightX = parentRow.maxX + 2
            let leftX = parentRow.minX - panelW - 2
            if isRTL {
                x = (leftX >= Self.panelInsetPt) ? leftX : rightX
            } else {
                x = (rightX + panelW <= viewportPt.width - Self.panelInsetPt) ? rightX : leftX
            }
            y = parentRow.minY - Self.panelPadYPt
        } else {
            if isRTL {
                let leftCandidate = desiredOrigin.x - panelW
                x = (leftCandidate >= Self.panelInsetPt) ? leftCandidate : desiredOrigin.x
            } else {
                if desiredOrigin.x + panelW <= viewportPt.width - Self.panelInsetPt {
                    x = desiredOrigin.x
                } else {
                    x = desiredOrigin.x - panelW
                }
            }
            if desiredOrigin.y + panelH <= viewportPt.height - Self.panelInsetPt {
                y = desiredOrigin.y
            } else {
                y = desiredOrigin.y - panelH
            }
        }

        x = max(Self.panelInsetPt, min(viewportPt.width - panelW - Self.panelInsetPt, x))
        y = max(Self.panelInsetPt, min(viewportPt.height - panelH - Self.panelInsetPt, y))
        let panelRect = CGRect(x: floor(x), y: floor(y), width: panelW, height: panelH)

        var rowRects: [CGRect] = []
        rowRects.reserveCapacity(rows.count)
        var cursorY = panelRect.minY + Self.panelPadYPt
        for h in heights {
            rowRects.append(CGRect(
                x: panelRect.minX + Self.rowInsetXPt,
                y: cursorY,
                width: panelW - Self.rowInsetXPt * 2,
                height: h
            ))
            cursorY += h
        }
        return LaidOutPanel(rows: rows, panelRect: panelRect, rowRects: rowRects, hasLeadingColumn: hasLeading)
    }

    private func ensureLayout(atlas: GlyphAtlas, viewportPt: CGSize, scale: Float, isRTL: Bool) {
        lastViewportPt = viewportPt
        lastScale = scale
        lastIsRTL = isRTL
        let root = layoutPanel(
            rows: rootRows,
            desiredOrigin: anchorPt,
            parentRowRectForSubmenu: nil,
            atlas: atlas,
            viewportPt: viewportPt,
            scale: scale,
            isRTL: isRTL
        )
        cachedRootPanel = root

        if let subParentIdx = openSubmenuParentIndex,
           subParentIdx < root.rows.count,
           let subRows = root.rows[subParentIdx].submenuRows {
            cachedSubmenuPanel = layoutPanel(
                rows: subRows,
                desiredOrigin: .zero,
                parentRowRectForSubmenu: root.rowRects[subParentIdx],
                atlas: atlas,
                viewportPt: viewportPt,
                scale: scale,
                isRTL: isRTL
            )
        } else {
            cachedSubmenuPanel = nil
        }
    }

    // MARK: - Pure-Metal 1:1 Apple Liquid Glass Rendering

    public func draw(into ctx: RenderContext, viewportPt: CGSize, transparentOverlayBackdrop: Bool = false) {
        guard viewportPt.width > 1, viewportPt.height > 1 else { return }
        ensureLayout(atlas: ctx.atlas, viewportPt: viewportPt, scale: ctx.scale, isRTL: ctx.isRTL)
        guard let root = cachedRootPanel else { return }

        if isAnimating {
            ctx.isAnimating = true
        }

        ctx.withLayer(.shellMenuOverlay) {
            // Full-viewport click-absorbing scrim hit region (zOrder: 9000) while open (skip while fading out).
            if !isClosing {
                ctx.registerHit(HitRegion(
                    id: "ax-context-menu-scrim",
                    actionID: "__context_menu_dismiss__",
                    rectPt: CGRect(origin: .zero, size: viewportPt),
                    zOrder: 9000,
                    role: .group,
                    label: "Dismiss menu",
                    isInteractive: true,
                    cursor: .arrow
                ))
            }

            let reveal = max(0.0, min(1.0, openSpring.value))
            drawPanel(
                root,
                ctx: ctx,
                hoveredIndex: hoveredRootIndex,
                openSubmenuIndex: openSubmenuParentIndex,
                revealProgress: reveal,
                anchor: anchorPt,
                containerID: "ax-context-menu-root",
                zOrderBase: 9100,
                transparentOverlayBackdrop: transparentOverlayBackdrop
            )

            if let sub = cachedSubmenuPanel,
               let parentIdx = openSubmenuParentIndex,
               parentIdx < root.rowRects.count {
                let subReveal = max(0.0, min(1.0, submenuSpring.value)) * reveal
                let subAnchor = CGPoint(x: sub.panelRect.minX, y: root.rowRects[parentIdx].midY)
                drawPanel(
                    sub,
                    ctx: ctx,
                    hoveredIndex: hoveredSubmenuIndex,
                    openSubmenuIndex: nil,
                    revealProgress: subReveal,
                    anchor: subAnchor,
                    containerID: "ax-context-menu-sub",
                    zOrderBase: 9200,
                    transparentOverlayBackdrop: transparentOverlayBackdrop
                )
            }
        }
    }

    private func drawPanel(
        _ panel: LaidOutPanel,
        ctx: RenderContext,
        hoveredIndex: Int?,
        openSubmenuIndex: Int?,
        revealProgress: Float,
        anchor: CGPoint,
        containerID: String,
        zOrderBase: Int,
        transparentOverlayBackdrop: Bool
    ) {
        guard revealProgress > 0.01 else { return }
        let isLight = ctx.isLightMode
        let isRTL = ctx.isRTL
        let scaleFactor = CGFloat(0.955 + 0.045 * revealProgress)
        let alpha = revealProgress

        // Subtle anchor-pinned scale pop matching macOS 26 NSMenu reveal
        let rect: CGRect
        if abs(scaleFactor - 1.0) > 0.001 {
            let ax = max(panel.panelRect.minX, min(panel.panelRect.maxX, anchor.x))
            let ay = max(panel.panelRect.minY, min(panel.panelRect.maxY, anchor.y))
            rect = CGRect(
                x: ax + (panel.panelRect.minX - ax) * scaleFactor,
                y: ay + (panel.panelRect.minY - ay) * scaleFactor,
                width: panel.panelRect.width * scaleFactor,
                height: panel.panelRect.height * scaleFactor
            )
        } else {
            rect = panel.panelRect
        }

        ctx.registerAXContainer(AXContainer(
            id: containerID,
            rectPt: rect,
            role: .menu,
            label: "Context Menu"
        ))

        let radiusPt: Float = 13.0

        // 1. Soft macOS 26 ambient drop shadow behind the floating glass menu
        if !ctx.reduceTransparency {
            ctx.addSoftShadow(
                rect,
                radiusPt: radiusPt,
                sigmaPt: 26,
                offsetYPt: 7,
                color: SIMD4<Float>(0, 0, 0, isLight ? 0.16 : 0.40),
                opacity: alpha,
                occluderOpaque: true,
                layer: .shellMenuOverlay
            )
        }

        // 2. True optical Apple Liquid Glass panel (triggers scissored Pass-1 blur ONLY over `rect`!)
        // When `behindWindowMode == .transparentOverlay` (`sceneTex.a == 0` over AppKit video/CALayerHost),
        // deepen the fallback glass tint floor so menus remain crisply legible with zero washout.
        // In-window menus use pure canonical Apple Regular Liquid Glass (`tint: nil`, `border: nil`).
        let glassTint: SIMD4<Float>?
        let glassBorder: SIMD4<Float>?
        let glassBorderW: Float
        if transparentOverlayBackdrop {
            glassTint = isLight
                ? SIMD4<Float>(0.96, 0.965, 0.98, 0.80)
                : SIMD4<Float>(0.12, 0.125, 0.148, 0.78)
            glassBorder = isLight
                ? SIMD4<Float>(0.0, 0.0, 0.0, 0.14)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.24)
            glassBorderW = 0.75
        } else {
            glassTint = nil
            glassBorder = nil
            glassBorderW = 0.0
        }
        ctx.addLiquidGlass(
            rect,
            radiusPt: radiusPt,
            tint: glassTint,
            border: glassBorder,
            borderWidthPt: glassBorderW,
            strength: 1.0,
            opacity: alpha,
            layer: .shellMenuOverlay
        )

        // 3. Rows (accent pill highlight, SF Symbols, titles, macOS 14.4+ subtitles, shortcuts, chevrons)
        let accent = Self.systemAccentColor()
        let destructiveRed = SIMD4<Float>(1.0, 0.27, 0.26, 1.0)
        let primaryText = isLight ? SIMD4<Float>(0.08, 0.08, 0.10, 0.95) : SIMD4<Float>(0.97, 0.97, 0.99, 0.95)
        let secondaryText = isLight ? SIMD4<Float>(0.18, 0.18, 0.22, 0.62) : SIMD4<Float>(0.92, 0.92, 0.96, 0.58)
        let disabledText = isLight ? SIMD4<Float>(0.16, 0.16, 0.20, 0.36) : SIMD4<Float>(0.92, 0.92, 0.96, 0.34)
        let sepColor = isLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.10) : SIMD4<Float>(1.0, 1.0, 1.0, 0.12)
        let whiteText = SIMD4<Float>(1.0, 1.0, 1.0, 0.98)
        let whiteSub = SIMD4<Float>(1.0, 1.0, 1.0, 0.78)
        let passiveSubmenuFill = isLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.07) : SIMD4<Float>(1.0, 1.0, 1.0, 0.10)

        let titleSizePt: CGFloat = 13.0
        let subtitleSizePt: CGFloat = 10.5
        let shortcutSizePt: CGFloat = 12.0

        for (idx, row) in panel.rows.enumerated() {
            let baseRowRect = panel.rowRects[idx]
            let rowRect: CGRect
            if abs(scaleFactor - 1.0) > 0.001 {
                rowRect = CGRect(
                    x: rect.minX + (baseRowRect.minX - panel.panelRect.minX) * scaleFactor,
                    y: rect.minY + (baseRowRect.minY - panel.panelRect.minY) * scaleFactor,
                    width: baseRowRect.width * scaleFactor,
                    height: baseRowRect.height * scaleFactor
                )
            } else {
                rowRect = baseRowRect
            }

            if row.isSeparator {
                let sepY = floor(rowRect.midY)
                ctx.addRect(
                    CGRect(x: rowRect.minX + 9, y: sepY, width: max(1, rowRect.width - 18), height: 1),
                    fill: sepColor,
                    opacity: alpha,
                    clipPt: rect,
                    layer: .shellMenuOverlay
                )
                continue
            }

            let isHovered = (hoveredIndex == idx) && row.isSelectable
            let isSubmenuParent = (openSubmenuIndex == idx) && !isHovered

            if isHovered {
                let pillFill = row.isDestructive
                    ? SIMD4<Float>(0.92, 0.24, 0.24, 0.90)
                    : SIMD4<Float>(accent.x, accent.y, accent.z, 0.88)
                ctx.addRect(
                    rowRect,
                    radiusPt: 7.0,
                    fill: pillFill,
                    opacity: alpha,
                    clipPt: rect,
                    layer: .shellMenuOverlay
                )
            } else if isSubmenuParent {
                ctx.addRect(
                    rowRect,
                    radiusPt: 7.0,
                    fill: passiveSubmenuFill,
                    opacity: alpha,
                    clipPt: rect,
                    layer: .shellMenuOverlay
                )
            }

            let fgColor: SIMD4<Float>
            let subColor: SIMD4<Float>
            if !row.isEnabled {
                fgColor = disabledText
                subColor = disabledText
            } else if isHovered {
                fgColor = whiteText
                subColor = whiteSub
            } else if row.isDestructive {
                fgColor = destructiveRed
                subColor = secondaryText
            } else {
                fgColor = primaryText
                subColor = secondaryText
            }

            let useGlassVib = !transparentOverlayBackdrop && !ctx.reduceTransparency && !isHovered && !isSubmenuParent && row.isEnabled && !row.isDestructive
            let useSubGlassVib = !transparentOverlayBackdrop && !ctx.reduceTransparency && !isHovered && !isSubmenuParent && row.isEnabled
            let fgDrawColor: SIMD4<Float> = useGlassVib
                ? (isLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.95, 0.95, 0.95, 1.0))
                : fgColor
            let fgVib: GlyphVibrancy = useGlassVib ? (isLight ? .plusDarker : .plusLighter) : .none
            let subDrawColor: SIMD4<Float> = useSubGlassVib
                ? (isLight ? SIMD4<Float>(0.40, 0.40, 0.40, 1.0) : SIMD4<Float>(0.30, 0.30, 0.30, 1.0))
                : subColor
            let subVib: GlyphVibrancy = useSubGlassVib ? (isLight ? .plusDarker : .plusLighter) : .none

            let padX: CGFloat = 10
            let leadOffset: CGFloat = panel.hasLeadingColumn ? Self.leadingIconColumnPt : 0
            let iconCenterX = isRTL ? (rowRect.maxX - padX - 7) : (rowRect.minX + padX + 7)
            let iconCenterY = (row.subtitle != nil) ? (rowRect.minY + 13) : rowRect.midY

            if let sym = row.symbolName {
                _ = ctx.drawSymbol(
                    sym,
                    centerXPt: Float(iconCenterX),
                    centerYPt: Float(iconCenterY),
                    pointSize: sym == "checkmark" ? 11.0 : 12.5,
                    role: sym == "checkmark" ? .bold : .medium,
                    color: fgDrawColor,
                    opacity: alpha,
                    clipPt: rect,
                    layer: .shellMenuOverlay,
                    vibrancy: fgVib
                )
            }

            // Trailing shortcut or submenu chevron
            var trailingReserve: CGFloat = padX
            if row.submenuRows != nil {
                let chevX = isRTL ? (rowRect.minX + padX + 4) : (rowRect.maxX - padX - 4)
                _ = ctx.drawSymbol(
                    isRTL ? "chevron.left" : "chevron.right",
                    centerXPt: Float(chevX),
                    centerYPt: Float(rowRect.midY),
                    pointSize: 10.0,
                    role: .semibold,
                    color: isHovered ? whiteText : subDrawColor,
                    opacity: alpha,
                    clipPt: rect,
                    layer: .shellMenuOverlay,
                    vibrancy: isHovered ? .none : subVib
                )
                trailingReserve += 16
            } else if let shortcut = row.shortcutText {
                let sw = ctx.atlas.measureWidth(text: shortcut, role: .regular, sizePt: shortcutSizePt)
                let sx = isRTL ? (rowRect.minX + padX) : (rowRect.maxX - padX - sw)
                _ = ctx.drawText(
                    shortcut,
                    xPt: Float(sx),
                    yPt: Float(rowRect.minY + (rowRect.height - 15) * 0.5),
                    role: .regular,
                    sizePt: shortcutSizePt,
                    color: isHovered ? whiteSub : subDrawColor,
                    opacity: alpha,
                    clipPt: rect,
                    layer: .shellMenuOverlay,
                    vibrancy: isHovered ? .none : subVib
                )
                trailingReserve += sw + 12
            }

            let maxTextW = max(30, rowRect.width - padX - leadOffset - trailingReserve)
            let fittedTitle = ctx.atlas.truncateSingleLine(text: row.title, role: .regular, sizePt: titleSizePt, maxWidthPt: maxTextW)
            let titleW = ctx.atlas.measureWidth(text: fittedTitle, role: .regular, sizePt: titleSizePt)
            let titleX = isRTL
                ? (rowRect.maxX - padX - leadOffset - titleW)
                : (rowRect.minX + padX + leadOffset)
            let titleY = (row.subtitle != nil)
                ? (rowRect.minY + 4.5)
                : (rowRect.minY + (rowRect.height - 16) * 0.5)

            _ = ctx.drawText(
                fittedTitle,
                xPt: Float(titleX),
                yPt: Float(titleY),
                role: .regular,
                sizePt: titleSizePt,
                color: fgDrawColor,
                opacity: alpha,
                clipPt: rect,
                layer: .shellMenuOverlay,
                vibrancy: fgVib
            )

            if let subtitle = row.subtitle {
                let fittedSub = ctx.atlas.truncateSingleLine(text: subtitle, role: .regular, sizePt: subtitleSizePt, maxWidthPt: maxTextW)
                let subW = ctx.atlas.measureWidth(text: fittedSub, role: .regular, sizePt: subtitleSizePt)
                let subX = isRTL
                    ? (rowRect.maxX - padX - leadOffset - subW)
                    : (rowRect.minX + padX + leadOffset)
                _ = ctx.drawText(
                    fittedSub,
                    xPt: Float(subX),
                    yPt: Float(rowRect.minY + 21.0),
                    role: .regular,
                    sizePt: subtitleSizePt,
                    color: subDrawColor,
                    opacity: alpha,
                    clipPt: rect,
                    layer: .shellMenuOverlay,
                    vibrancy: subVib
                )
            }

            if !isClosing {
                ctx.registerHit(HitRegion(
                    id: "ax-\(row.id)",
                    actionID: row.id,
                    rectPt: rowRect,
                    clipRectPt: rect,
                    zOrder: zOrderBase + idx,
                    role: .menuItem,
                    label: row.title,
                    help: row.subtitle,
                    groupID: containerID,
                    isSelected: isHovered,
                    isEnabled: row.isEnabled,
                    isInteractive: row.isSelectable,
                    cursor: .arrow
                ))
            }
        }
    }

    // MARK: - Pointer & Keyboard Interaction

    public func contains(_ pt: CGPoint) -> Bool {
        if let root = cachedRootPanel, root.panelRect.contains(pt) { return true }
        if let sub = cachedSubmenuPanel, sub.panelRect.contains(pt) { return true }
        return false
    }

    @discardableResult
    public func handlePointerMoved(to pt: CGPoint) -> Bool {
        let prevRoot = hoveredRootIndex
        let prevSubParent = openSubmenuParentIndex
        let prevSub = hoveredSubmenuIndex

        if let sub = cachedSubmenuPanel, sub.panelRect.contains(pt) {
            focusInSubmenu = true
            submenuGraceAnchorPt = nil
            hoveredSubmenuIndex = hitRowIndex(in: sub, at: pt)
            hoveredRootIndex = nil
            return prevRoot != hoveredRootIndex || prevSub != hoveredSubmenuIndex
        }

        if let root = cachedRootPanel, root.panelRect.contains(pt) {
            focusInSubmenu = false
            hoveredSubmenuIndex = nil
            let hitIdx = hitRowIndex(in: root, at: pt)
            hoveredRootIndex = hitIdx
            if let hitIdx, root.rows[hitIdx].submenuRows != nil {
                submenuGraceAnchorPt = pt
                submenuGraceEnteredAt = CACurrentMediaTime()
                if openSubmenuParentIndex != hitIdx {
                    openSubmenuParentIndex = hitIdx
                    submenuSpring = Spring1D(value: 0.0, target: 1.0, velocity: 0, stiffness: 680, damping: 48, epsilon: 0.002)
                }
            } else if let sub = cachedSubmenuPanel,
                      let anchor = submenuGraceAnchorPt,
                      (CACurrentMediaTime() - submenuGraceEnteredAt) < 0.28,
                      Self.isInsideSubmenuTriangle(pt: pt, apex: anchor, targetRect: sub.panelRect) {
                // Keep open submenu alive while pointer moves diagonally through the safe triangle toward it!
            } else {
                submenuGraceAnchorPt = nil
                openSubmenuParentIndex = nil
                cachedSubmenuPanel = nil
            }
            return prevRoot != hoveredRootIndex || prevSubParent != openSubmenuParentIndex || prevSub != hoveredSubmenuIndex
        }

        hoveredRootIndex = nil
        hoveredSubmenuIndex = nil
        return prevRoot != nil || prevSub != nil
    }

    private static func isInsideSubmenuTriangle(pt: CGPoint, apex: CGPoint, targetRect: CGRect) -> Bool {
        let edgeX = (targetRect.minX >= apex.x) ? targetRect.minX : targetRect.maxX
        let b = CGPoint(x: edgeX, y: targetRect.minY - 8)
        let c = CGPoint(x: edgeX, y: targetRect.maxY + 8)
        func cross(_ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) -> CGFloat {
            (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
        }
        let d1 = cross(pt, apex, b)
        let d2 = cross(pt, b, c)
        let d3 = cross(pt, c, apex)
        let hasNeg = (d1 < 0) || (d2 < 0) || (d3 < 0)
        let hasPos = (d1 > 0) || (d2 > 0) || (d3 > 0)
        return !(hasNeg && hasPos)
    }

    /// Direct-activate click helper (used by unit tests); `ZeroKitCanvasView` uses `handleLeftMouseDown`/`Dragged`/`Up`
    /// for native macOS slide-off-to-cancel & Control-click drag-release muscle memory.
    public func handleMouseDown(at pt: CGPoint) -> EventResult {
        _ = handlePointerMoved(to: pt)
        if let sub = cachedSubmenuPanel, sub.panelRect.contains(pt) {
            if let idx = hitRowIndex(in: sub, at: pt), sub.rows[idx].isSelectable {
                return .activate(sub.rows[idx].nsItem)
            }
            return .consumed
        }
        if let root = cachedRootPanel, root.panelRect.contains(pt) {
            if let idx = hitRowIndex(in: root, at: pt), root.rows[idx].isSelectable {
                if root.rows[idx].submenuRows != nil {
                    openSubmenuParentIndex = idx
                    focusInSubmenu = true
                    return .consumed
                }
                return .activate(root.rows[idx].nsItem)
            }
            return .consumed
        }
        return .dismiss
    }

    public func handleLeftMouseDown(at pt: CGPoint) -> EventResult {
        _ = handlePointerMoved(to: pt)
        if contains(pt) {
            isTrackingLeftPress = true
            openedViaControlClick = false
            leftDragDistance = 0
            if let root = cachedRootPanel, root.panelRect.contains(pt),
               let idx = hitRowIndex(in: root, at: pt), root.rows[idx].submenuRows != nil {
                openSubmenuParentIndex = idx
                focusInSubmenu = true
            }
            return .consumed
        }
        return .dismiss
    }

    public func handleLeftMouseDragged(to pt: CGPoint) -> Bool {
        let dist = hypot(pt.x - anchorPt.x, pt.y - anchorPt.y)
        leftDragDistance = max(leftDragDistance, dist)
        return handlePointerMoved(to: pt)
    }

    public func handleLeftMouseUp(at pt: CGPoint, now: CFTimeInterval = CACurrentMediaTime()) -> EventResult {
        _ = handlePointerMoved(to: pt)
        let wasCtrl = openedViaControlClick
        let wasPress = isTrackingLeftPress
        openedViaControlClick = false
        isTrackingLeftPress = false
        if wasCtrl {
            let heldLongEnough = (now - openedAt) > 0.22 || leftDragDistance > 5.0
            guard heldLongEnough else { return .consumed }
        } else if !wasPress {
            return .consumed
        }
        if let sub = cachedSubmenuPanel, sub.panelRect.contains(pt),
           let idx = hitRowIndex(in: sub, at: pt), sub.rows[idx].isSelectable {
            return .activate(sub.rows[idx].nsItem)
        }
        if let root = cachedRootPanel, root.panelRect.contains(pt),
           let idx = hitRowIndex(in: root, at: pt), root.rows[idx].isSelectable,
           root.rows[idx].submenuRows == nil {
            return .activate(root.rows[idx].nsItem)
        }
        // Sliding off a menu item on mouseUp cancels cleanly (native macOS NSMenu behavior!)
        return wasCtrl ? .dismiss : .consumed
    }

    public func handleRightMouseDragged(to pt: CGPoint) -> Bool {
        let dist = hypot(pt.x - anchorPt.x, pt.y - anchorPt.y)
        rightDragDistance = max(rightDragDistance, dist)
        return handlePointerMoved(to: pt)
    }

    public func handleRightMouseUp(at pt: CGPoint, now: CFTimeInterval = CACurrentMediaTime()) -> EventResult {
        _ = handlePointerMoved(to: pt)
        let heldLongEnough = (now - openedAt) > 0.22 || rightDragDistance > 5.0
        guard heldLongEnough else {
            return .consumed
        }
        if let sub = cachedSubmenuPanel, sub.panelRect.contains(pt),
           let idx = hitRowIndex(in: sub, at: pt), sub.rows[idx].isSelectable {
            return .activate(sub.rows[idx].nsItem)
        }
        if let root = cachedRootPanel, root.panelRect.contains(pt),
           let idx = hitRowIndex(in: root, at: pt), root.rows[idx].isSelectable,
           root.rows[idx].submenuRows == nil {
            return .activate(root.rows[idx].nsItem)
        }
        return .dismiss
    }

    public func handleKeyDown(_ event: NSEvent) -> EventResult {
        switch Int(event.keyCode) {
        case 53: // Escape
            return .dismiss
        case 126: // Up Arrow
            stepSelection(delta: -1)
            return .consumed
        case 125: // Down Arrow
            stepSelection(delta: 1)
            return .consumed
        case 124: // Right Arrow (open submenu in LTR, close in RTL)
            if lastIsRTL { closeSubmenuFocus() } else { openSubmenuFocus() }
            return .consumed
        case 123: // Left Arrow (close submenu in LTR, open in RTL)
            if lastIsRTL { openSubmenuFocus() } else { closeSubmenuFocus() }
            return .consumed
        case 36, 76, 49: // Return, Enter, Space
            if focusInSubmenu, let sub = cachedSubmenuPanel, let idx = hoveredSubmenuIndex,
               idx < sub.rows.count, sub.rows[idx].isSelectable {
                return .activate(sub.rows[idx].nsItem)
            }
            if let idx = hoveredRootIndex, idx < rootRows.count, rootRows[idx].isSelectable {
                if rootRows[idx].submenuRows != nil {
                    openSubmenuFocus()
                    return .consumed
                }
                return .activate(rootRows[idx].nsItem)
            }
            return .dismiss
        default:
            return .consumed
        }
    }

    private func openSubmenuFocus() {
        guard !focusInSubmenu, let idx = hoveredRootIndex, idx < rootRows.count,
              let subRows = rootRows[idx].submenuRows else { return }
        openSubmenuParentIndex = idx
        focusInSubmenu = true
        hoveredSubmenuIndex = subRows.firstIndex(where: \.isSelectable)
        submenuSpring = Spring1D(value: 0.0, target: 1.0, velocity: 0, stiffness: 680, damping: 48, epsilon: 0.002)
    }

    private func closeSubmenuFocus() {
        guard focusInSubmenu else { return }
        focusInSubmenu = false
        hoveredRootIndex = openSubmenuParentIndex
        openSubmenuParentIndex = nil
        hoveredSubmenuIndex = nil
        cachedSubmenuPanel = nil
    }

    private func stepSelection(delta: Int) {
        if focusInSubmenu, let sub = cachedSubmenuPanel {
            hoveredSubmenuIndex = nextSelectableIndex(in: sub.rows, current: hoveredSubmenuIndex, delta: delta)
            return
        }
        hoveredRootIndex = nextSelectableIndex(in: rootRows, current: hoveredRootIndex, delta: delta)
        if let idx = hoveredRootIndex, rootRows[idx].submenuRows == nil {
            openSubmenuParentIndex = nil
            cachedSubmenuPanel = nil
        }
    }

    private func nextSelectableIndex(in rows: [MenuRow], current: Int?, delta: Int) -> Int? {
        let valid = rows.indices.filter { rows[$0].isSelectable }
        guard !valid.isEmpty else { return nil }
        guard let current, let pos = valid.firstIndex(of: current) else {
            return delta > 0 ? valid.first : valid.last
        }
        let nextPos = (pos + delta + valid.count) % valid.count
        return valid[nextPos]
    }

    private func hitRowIndex(in panel: LaidOutPanel, at pt: CGPoint) -> Int? {
        for (idx, rect) in panel.rowRects.enumerated() where rect.contains(pt) {
            return panel.rows[idx].isSelectable ? idx : nil
        }
        return nil
    }

    /// Resolves and activates a menu row by its generated hit-region `actionID` (used by VoiceOver `AXPress`).
    public func activateItem(forActionID actionID: String) -> EventResult {
        if actionID == "__context_menu_dismiss__" {
            beginDismiss()
            return .dismiss
        }
        if let sub = cachedSubmenuPanel {
            for (idx, row) in sub.rows.enumerated() where row.id == actionID {
                guard row.isSelectable else { return .consumed }
                hoveredSubmenuIndex = idx
                beginDismiss()
                return .activate(row.nsItem)
            }
        }
        for (idx, row) in rootRows.enumerated() where row.id == actionID {
            guard row.isSelectable else { return .consumed }
            hoveredRootIndex = idx
            if let subRows = row.submenuRows, !subRows.isEmpty {
                openSubmenuParentIndex = idx
                focusInSubmenu = true
                hoveredSubmenuIndex = nextSelectableIndex(in: subRows, current: nil, delta: 1)
                return .consumed
            }
            beginDismiss()
            return .activate(row.nsItem)
        }
        return .consumed
    }

    /// Invokes the underlying `NSMenuItem`'s target/action through AppKit's standard responder chain.
    public static func invoke(_ item: NSMenuItem) {
        guard item.isEnabled, let action = item.action else { return }
        _ = NSApp.sendAction(action, to: item.target, from: item)
    }

    private static func systemAccentColor() -> SIMD4<Float> {
        let c = NSColor.controlAccentColor.usingColorSpace(.displayP3)
            ?? NSColor.controlAccentColor.usingColorSpace(.sRGB)
            ?? NSColor.systemBlue
        return SIMD4<Float>(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent), 1.0)
    }
}
#endif
