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
/// - `ZeroKitMorphGroup` 120 Hz gliding active-row capsule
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

    public var items: [NavItem]
    public var selectedID: String
    public var isCollapsed: Bool = false {
        didSet { widthSpring.target = isCollapsed ? 0 : expandedWidthPt }
    }
    public let expandedWidthPt: Float

    private var widthSpring: Spring1D
    private let morph = ZeroKitMorphGroup(response: 0.24, dampingFraction: 0.88)

    public var currentSidebarClearancePt: CGFloat {
        let w = CGFloat(max(0, widthSpring.value))
        return w > 1 ? (w + 16) : 0
    }

    public init(
        items: [NavItem] = [
            NavItem(id: "home", title: "Home", symbol: "house"),
            NavItem(id: "explore", title: "Explore", symbol: "sparkles"),
            NavItem(id: "library", title: "Library", symbol: "square.grid.2x2", badge: "24"),
            NavItem(id: "favorites", title: "Favorites", symbol: "heart"),
            NavItem(id: "settings", title: "Settings", symbol: "gearshape")
        ],
        expandedWidthPt: Float = 224
    ) {
        self.items = items
        self.selectedID = items.first?.id ?? "home"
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

        ctx.addSoftShadow(panelRect, radiusPt: 18, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, ctx.isLightMode ? 0.14 : 0.34), opacity: opacity)
        ctx.addAppleWindowMaterial(
            panelRect,
            radiusPt: 18,
            variant: .sidebarGlass,
            border: ctx.palette.glassBorder,
            borderWidthPt: 0.75,
            opacity: opacity,
            layer: .glassChrome
        )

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
            let pillFill = ctx.isLightMode
                ? SIMD4<Float>(0, 0, 0, 0.085 * opacity)
                : SIMD4<Float>(1, 1, 1, 0.13 * opacity)
            ctx.addRect(morphed.rect, radiusPt: morphed.radiusPt, fill: pillFill, clipPt: panelRect, layer: .glassChrome)
        }

        // Second pass: row labels, SF symbols, badges, and semantic HitRegions
        for item in items {
            let r = CGRect(x: panelRect.minX + rowPadX, y: y, width: panelRect.width - rowPadX * 2, height: rowH)
            let isSel = (item.id == selectedID)
            let isHov = (hoveredID == "sidebar.\(item.id)")
            let isFoc = (focusedID == "sidebar.\(item.id)")

            if !isSel && isHov {
                let hoverFill = ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.045 * opacity) : SIMD4<Float>(1, 1, 1, 0.06 * opacity)
                ctx.addRect(r, radiusPt: 10, fill: hoverFill, clipPt: panelRect, layer: .glassChrome)
            }
            if isFoc {
                ctx.addRect(r.insetBy(dx: -1.5, dy: -1.5), radiusPt: 11.5, fill: .zero, border: ctx.palette.accent, borderWidthPt: 2.0, clipPt: panelRect, layer: .glassChrome)
            }

            let fg = isSel ? ctx.palette.textPrimary : ctx.palette.textSecondary
            ctx.drawSymbol(item.symbol, centerXPt: Float(r.minX + 18), centerYPt: Float(r.midY), pointSize: 13.5, role: isSel ? .semibold : .medium, color: isSel ? ctx.palette.accent : fg, clipPt: panelRect, layer: .glassChrome)
            ctx.drawText(item.title, xPt: Float(r.minX + 34), yPt: Float(r.midY - 7.5), role: isSel ? .semibold : .medium, sizePt: 13, color: fg, clipPt: panelRect, layer: .glassChrome)

            if let badge = item.badge {
                let bw = ctx.atlas.measureWidth(text: badge, role: .medium, sizePt: 11) + 12
                let br = CGRect(x: r.maxX - bw - 6, y: r.midY - 9, width: bw, height: 18)
                ctx.addRect(br, radiusPt: 9, fill: ctx.palette.surfaceSubtle, clipPt: panelRect, layer: .glassChrome)
                ctx.drawText(badge, xPt: Float(br.minX + 6), yPt: Float(br.midY - 6.5), role: .medium, sizePt: 11, color: ctx.palette.textSecondary, clipPt: panelRect, layer: .glassChrome)
            }

            ctx.registerHit(HitRegion(
                id: "sidebar.\(item.id)",
                rectPt: r,
                clipRectPt: panelRect,
                zOrder: 320,
                role: .tab,
                label: item.title,
                value: item.badge,
                isSelected: isSel,
                isFocused: isFoc,
                cursor: .pointingHand
            ))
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

/// Compatibility alias for `FloatingSidebar`.
public typealias FloatingSidebarShellBlueprint = FloatingSidebar
