import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Chrome Component: Floating Liquid Glass Sidebar + Content Shell.
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app (`zerokit add sidebar`)
/// and customize freely.
/// Demonstrates:
/// - Authentic macOS 27 `sidebarGlass` floating panel with smooth 120 Hz spring collapse
/// - `MorphGroup` 120 Hz gliding active-row capsule
/// - `HitRegion` + VoiceOver AX registration + keyboard focus ring discipline
public final class FloatingSidebar {
    public struct NavItem: Equatable, Sendable {
        public let id: String
        public let title: String
        public let symbol: String
        public let badge: String?

        public init(id: String, title: String, symbol: String, badge: String? = nil) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.badge = badge
        }
    }

    public enum SurfaceStyle: Sendable {
        /// Authentic macOS 27 `sidebarGlass` floating panel with soft shadow.
        case sidebarGlass
        /// Crisp matte surface panel (`palette.surface` + hairline border) for embedded master-detail panes.
        case solid
    }

    public enum SelectionStyle: Sendable {
        /// macOS accented selection pill (`palette.accent` + `Theme.filledForeground` ink).
        case accent
        /// Subtle translucent selection capsule (`0.085` dark / `0.13` light) with accented symbol.
        case subtleGlass
    }

    /// Draws the canonical sidebar panel surface (`sidebarGlass` or `solid`) in `panelRect`.
    public static func drawPanel(
        into ctx: RenderContext,
        rect panelRect: CGRect,
        surface: SurfaceStyle = .sidebarGlass,
        radiusPt: Float = 14,
        opacity: Float = 1.0,
        layer: RenderLayer? = nil
    ) {
        let r = ctx.themeRadius(radiusPt)
        switch surface {
        case .sidebarGlass:
            let targetLayer = layer ?? .glassChrome
            if ctx.isWindowKey && !ctx.reduceTransparency {
                ctx.addSoftShadow(panelRect, radiusPt: r, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, ctx.palette.isLight ? 0.12 : 0.30), opacity: opacity, occluderOpaque: true, layer: targetLayer)
            }
            ctx.addAppleWindowMaterial(
                panelRect,
                radiusPt: r,
                variant: .sidebarGlass,
                border: ctx.palette.glassBorder,
                borderWidthPt: 0.75,
                opacity: opacity,
                layer: targetLayer
            )
        case .solid:
            let targetLayer = layer ?? .baseChrome
            ctx.addRect(
                panelRect,
                radiusPt: r,
                fill: ctx.palette.surface,
                border: ctx.palette.border,
                borderWidthPt: 0.75,
                opacity: opacity,
                layer: targetLayer
            )
        }
    }

    /// Draws an uppercase section header inside a sidebar list.
    public static func drawSectionHeader(
        into ctx: RenderContext,
        title: String,
        rect: CGRect,
        clipPt: CGRect,
        layer: RenderLayer = .baseChrome
    ) {
        let hdrY = ctx.centeredTextOriginY(text: title, centerYPt: rect.midY, role: .semibold, sizePt: 10, applyTextScale: false)
        ctx.drawText(
            title,
            xPt: Float(rect.minX + 2),
            yPt: hdrY,
            role: .semibold,
            sizePt: 10,
            trackingPt: 0.5,
            color: ctx.palette.textMuted,
            maxWidthPt: max(12, rect.width - 4),
            clipPt: clipPt,
            layer: layer
        )
    }

    /// Canonical selectable sidebar row primitive: unified selection fill, hover highlight,
    /// `Theme.filledForeground` HIG ink contrast, SF Symbol alignment, `centeredTextOriginY`,
    /// optional badge pill, focus ring, and semantic `.tab` `HitRegion`.
    public static func drawRow(
        into ctx: RenderContext,
        id: String,
        title: String,
        symbol: String,
        badge: String? = nil,
        rect: CGRect,
        clipPt: CGRect,
        isSelected: Bool,
        isHovered: Bool,
        isFocused: Bool,
        selectionStyle: SelectionStyle = .accent,
        drawSelectionBackground: Bool = true,
        accentUnselectedSymbol: Bool = false,
        fontSizePt: CGFloat = 13,
        symbolSizePt: CGFloat = 13,
        radiusPt: Float = 9,
        opacity: Float = 1.0,
        layer: RenderLayer = .glassChrome,
        zOrder: Int = 80
    ) {
        let pal = ctx.palette
        let rowR = ctx.themeRadius(radiusPt)
        if drawSelectionBackground && isSelected {
            let selFill: SIMD4<Float>
            switch selectionStyle {
            case .accent:
                selFill = pal.accent
            case .subtleGlass:
                selFill = pal.isLight
                    ? SIMD4<Float>(0, 0, 0, 0.085 * opacity)
                    : SIMD4<Float>(1, 1, 1, 0.13 * opacity)
            }
            ctx.addRect(rect, radiusPt: rowR, fill: selFill, opacity: selectionStyle == .accent ? opacity : 1.0, clipPt: clipPt, layer: layer)
        } else if !isSelected && isHovered {
            let hoverFill = (layer == .glassChrome)
                ? (pal.isLight ? SIMD4<Float>(0, 0, 0, 0.045 * opacity) : SIMD4<Float>(1, 1, 1, 0.06 * opacity))
                : pal.surfaceElevated
            ctx.addRect(rect, radiusPt: rowR, fill: hoverFill, clipPt: clipPt, layer: layer)
        }

        if isFocused {
            ctx.addRect(rect.insetBy(dx: -1.5, dy: -1.5), radiusPt: rowR + 1.5, fill: .zero, border: pal.accent, borderWidthPt: 2.0, clipPt: clipPt, layer: layer)
        }

        let role: FontRole = isSelected ? .semibold : .medium
        let useGlassVib = (layer.rawValue >= RenderLayer.glassChrome.rawValue) && ctx.isWindowKey && !ctx.reduceTransparency
        let textInkVal: Ink
        let symInkVal: Ink
        if isSelected {
            switch selectionStyle {
            case .accent:
                let fg = Theme.filledForeground(on: pal.accent, increaseContrast: ctx.increaseContrast)
                textInkVal = .solid(fg)
                symInkVal = .solid(fg)
            case .subtleGlass:
                textInkVal = useGlassVib ? ctx.glassInk(.primary) : .solid(pal.textPrimary)
                symInkVal = .solid(pal.accent)
            }
        } else {
            if useGlassVib {
                textInkVal = (selectionStyle == .subtleGlass) ? ctx.glassInk(.secondary) : ctx.glassInk(.primary)
                symInkVal = accentUnselectedSymbol ? .solid(pal.accent) : ctx.glassInk(.secondary)
            } else {
                textInkVal = .solid((selectionStyle == .subtleGlass) ? pal.textSecondary : pal.textPrimary)
                symInkVal = .solid(accentUnselectedSymbol ? pal.accent : pal.textSecondary)
            }
        }

        ctx.drawSymbol(
            symbol,
            centerXPt: Float(rect.minX + 16),
            centerYPt: Float(rect.midY),
            pointSize: symbolSizePt,
            role: role,
            ink: symInkVal,
            clipPt: clipPt,
            layer: layer
        )

        var badgeReserve: CGFloat = 0
        if let badge, !badge.isEmpty {
            let bw = ctx.atlas.measureWidth(text: badge, role: .medium, sizePt: 11) + 12
            let br = CGRect(x: rect.maxX - bw - 6, y: rect.midY - 9, width: bw, height: 18)
            ctx.addRect(br, radiusPt: 9, fill: pal.surfaceSubtle, clipPt: clipPt, layer: layer)
            let badgeY = ctx.centeredTextOriginY(text: badge, centerYPt: br.midY, role: .medium, sizePt: 11, applyTextScale: false)
            ctx.drawText(badge, xPt: Float(br.minX + 6), yPt: badgeY, role: .medium, sizePt: 11, color: pal.textSecondary, clipPt: clipPt, layer: layer)
            badgeReserve = bw + 10
        }

        let titleY = ctx.centeredTextOriginY(text: title, centerYPt: rect.midY, role: role, sizePt: fontSizePt, applyTextScale: false)
        ctx.drawText(
            title,
            xPt: Float(rect.minX + 32),
            yPt: titleY,
            role: role,
            sizePt: fontSizePt,
            ink: textInkVal,
            maxWidthPt: max(16, rect.width - 38 - badgeReserve),
            clipPt: clipPt,
            layer: layer
        )

        let visHit = rect.intersection(clipPt)
        if visHit.height >= 8 {
            ctx.registerHit(HitRegion(
                id: id,
                rectPt: visHit,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: .tab,
                label: title,
                value: badge,
                isSelected: isSelected,
                isFocused: isFocused,
                cursor: .pointingHand,
                suppressDefaultFocusRing: true
            ))
        }
    }

    public var items: [NavItem]
    public var selectedID: String
    public var isCollapsed: Bool = false {
        didSet { widthSpring.target = isCollapsed ? 0 : expandedWidthPt }
    }
    public let expandedWidthPt: Float

    private var widthSpring: Spring1D
    private let morph = MorphGroup(response: 0.24, dampingFraction: 0.88)

    public var currentSidebarClearancePt: CGFloat {
        let w = CGFloat(max(0, widthSpring.value))
        return w > 1 ? (w + 16) : 0
    }

    public init(
        items: [NavItem],
        selectedID: String? = nil,
        expandedWidthPt: Float = 224
    ) {
        self.items = items
        self.selectedID = selectedID ?? items.first?.id ?? ""
        self.expandedWidthPt = expandedWidthPt
        self.widthSpring = Spring1D.apple(response: 0.28, dampingFraction: 0.90, initial: expandedWidthPt, epsilon: 0.1)
    }

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        if reduceMotion {
            widthSpring.snap(to: widthSpring.target)
            _ = morph.step(dt: dt, reduceMotion: true)
            return false
        }
        let a = widthSpring.step(dt: dt)
        let b = morph.step(dt: dt, reduceMotion: false)
        return a || b
    }

    /// Renders the floating Liquid Glass sidebar on `.glassChrome` and returns the remaining content frame.
    @discardableResult
    public func draw(
        into ctx: RenderContext,
        viewportPt: CGSize,
        hoveredID: String?,
        focusedID: String?,
        topInsetPt: CGFloat = 12,
        reduceMotion: Bool = false
    ) -> CGRect {
        morph.beginFrame()
        let visW = CGFloat(max(0, widthSpring.value))
        let margin: CGFloat = 12
        let contentX = visW > 1 ? (margin + visW + margin) : margin
        let contentRect = CGRect(
            x: contentX,
            y: topInsetPt,
            width: max(0, viewportPt.width - contentX - margin),
            height: max(0, viewportPt.height - topInsetPt - margin)
        )

        guard visW > 8 else { return contentRect }

        let panelRect = CGRect(
            x: margin - (CGFloat(expandedWidthPt) - visW),
            y: topInsetPt,
            width: CGFloat(expandedWidthPt),
            height: max(120, viewportPt.height - topInsetPt - margin)
        )
        let opacity = Float(min(1.0, visW / max(1.0, CGFloat(expandedWidthPt) * 0.45)))

        Self.drawPanel(into: ctx, rect: panelRect, surface: .sidebarGlass, radiusPt: 18, opacity: opacity, layer: .glassChrome)

        let rowH: CGFloat = 34
        let rowPadX: CGFloat = 10
        var y = panelRect.minY + 14

        // First pass: resolve gliding active capsule rect
        var selectedRowRect: CGRect?
        for (i, item) in items.enumerated() {
            let r = CGRect(x: panelRect.minX + rowPadX, y: y + CGFloat(i) * (rowH + 4), width: panelRect.width - rowPadX * 2, height: rowH)
            if item.id == selectedID { selectedRowRect = r }
        }
        if let target = selectedRowRect {
            let morphed = morph.resolve(id: "sidebar_active_pill", targetRect: target, targetRadiusPt: 10, reduceMotion: reduceMotion)
            let pillFill = ctx.palette.isLight
                ? SIMD4<Float>(0, 0, 0, 0.085 * opacity)
                : SIMD4<Float>(1, 1, 1, 0.13 * opacity)
            ctx.addRect(morphed.rect, radiusPt: morphed.radiusPt, fill: pillFill, clipPt: panelRect, layer: .glassChrome)
        }

        // Second pass: canonical selectable rows (labels, SF symbols, badges, focus rings, semantic HitRegions)
        for item in items {
            let r = CGRect(x: panelRect.minX + rowPadX, y: y, width: panelRect.width - rowPadX * 2, height: rowH)
            let pid = "sidebar.\(item.id)"
            Self.drawRow(
                into: ctx,
                id: pid,
                title: item.title,
                symbol: item.symbol,
                badge: item.badge,
                rect: r,
                clipPt: panelRect,
                isSelected: item.id == selectedID,
                isHovered: hoveredID == pid,
                isFocused: focusedID == pid,
                selectionStyle: .subtleGlass,
                drawSelectionBackground: false,
                fontSizePt: 13,
                symbolSizePt: 13.5,
                radiusPt: 10,
                opacity: opacity,
                layer: .glassChrome,
                zOrder: 320
            )
            y += rowH + 4
        }

        return contentRect
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        guard id.hasPrefix("sidebar.") else { return false }
        let key = String(id.dropFirst("sidebar.".count))
        guard items.contains(where: { $0.id == key }) else { return false }
        selectedID = key
        return true
    }
}
