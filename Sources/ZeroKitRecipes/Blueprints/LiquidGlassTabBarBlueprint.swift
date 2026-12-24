import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Blueprint 2: Authentic macOS 27.2 Liquid Glass Floating Tab Bar (~115 LOC).
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app and customize freely.
/// Demonstrates:
/// - Single continuous Liquid Glass track capsule + 120 Hz `ZeroKitMorphGroup` gliding selected pill
/// - Hardware `GlyphVibrancy.glassPrimary` / `glassSecondary` labels over glass
/// - Native macOS focus-ring discipline (ring only on keyboard/VoiceOver focus, never mouse clicks)
public final class LiquidGlassTabBarBlueprint {
    public struct Tab: Equatable, Sendable {
        public let id: String
        public let title: String
        public let symbol: String?

        public init(id: String, title: String, symbol: String? = nil) {
            self.id = id
            self.title = title
            self.symbol = symbol
        }
    }

    public var tabs: [Tab]
    public var selectedID: String
    private let morph = ZeroKitMorphGroup(response: 0.22, dampingFraction: 0.86)

    public init(tabs: [Tab], selectedID: String? = nil) {
        self.tabs = tabs
        self.selectedID = selectedID ?? tabs.first?.id ?? ""
    }

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        morph.step(dt: dt, reduceMotion: reduceMotion)
    }

    /// Draws the centered floating Liquid Glass tab bar and returns its outer frame in points.
    @discardableResult
    public func draw(
        into ctx: RenderContext,
        centerXPt: CGFloat,
        topYPt: CGFloat = 12,
        hoveredID: String?,
        focusedID: String?,
        reduceMotion: Bool = false
    ) -> CGRect {
        guard !tabs.isEmpty else { return .zero }
        morph.beginFrame()

        let barH: CGFloat = 38
        let inset: CGFloat = 3.5
        let segH: CGFloat = barH - inset * 2
        let padX: CGFloat = 16

        var widths: [CGFloat] = []
        widths.reserveCapacity(tabs.count)
        for tab in tabs {
            let textW = ctx.atlas.measureWidth(text: tab.title, role: .semibold, sizePt: 13)
            let symW: CGFloat = tab.symbol != nil ? 19 : 0
            widths.append(ceil(textW + symW + padX * 2))
        }
        let totalW = widths.reduce(0, +) + inset * 2
        let trackRect = CGRect(x: round(centerXPt - totalW * 0.5), y: topYPt, width: totalW, height: barH)

        // Outer Liquid Glass track capsule
        ctx.addSoftShadow(trackRect, radiusPt: Float(barH * 0.5), sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, ctx.isLightMode ? 0.12 : 0.30))
        ctx.addLiquidGlass(trackRect, radiusPt: Float(barH * 0.5), strength: 1.0, layer: .glassChrome)

        // Compute segment rects and resolve the gliding active pill
        var segRects: [CGRect] = []
        segRects.reserveCapacity(tabs.count)
        var x = trackRect.minX + inset
        var activeTarget: CGRect?
        for (i, tab) in tabs.enumerated() {
            let r = CGRect(x: x, y: trackRect.minY + inset, width: widths[i], height: segH)
            segRects.append(r)
            if tab.id == selectedID { activeTarget = r }
            x += widths[i]
        }

        if let target = activeTarget {
            let morphed = morph.resolve(id: "glass_tab_pill", targetRect: target, targetRadiusPt: Float(segH * 0.5), reduceMotion: reduceMotion)
            let pillFill = ctx.isLightMode
                ? SIMD4<Float>(1.0, 1.0, 1.0, 0.90)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.19)
            let pillBorder = ctx.isLightMode
                ? SIMD4<Float>(0.0, 0.0, 0.0, 0.08)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.22)
            ctx.addRect(morphed.rect, radiusPt: morphed.radiusPt, fill: pillFill, border: pillBorder, borderWidthPt: 0.5, layer: .glassChrome)
        }

        let primaryVib = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
        let secondaryVib = GlyphVibrancy.glassSecondary(isLightMode: ctx.isLightMode)

        for (i, tab) in tabs.enumerated() {
            let r = segRects[i]
            let hitID = "tab.\(tab.id)"
            let isSel = (tab.id == selectedID)
            let isHov = (hoveredID == hitID)
            let isFoc = (focusedID == hitID)

            if !isSel && isHov {
                let hFill = ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.05) : SIMD4<Float>(1, 1, 1, 0.08)
                ctx.addRect(r, radiusPt: Float(segH * 0.5), fill: hFill, layer: .glassChrome)
            }
            if isFoc {
                ctx.addRect(r.insetBy(dx: -1.5, dy: -1.5), radiusPt: Float(segH * 0.5 + 1.5), fill: .zero, border: ctx.palette.accent, borderWidthPt: 2.0, layer: .glassChrome)
            }

            let labelStyle = isSel ? primaryVib : secondaryVib
            let textW = ctx.atlas.measureWidth(text: tab.title, role: isSel ? .semibold : .medium, sizePt: 13)
            let symW: CGFloat = tab.symbol != nil ? 18 : 0
            let contentW = textW + symW
            let startX = r.midX - contentW * 0.5

            if let sym = tab.symbol {
                ctx.drawSymbol(sym, centerXPt: Float(startX + 7), centerYPt: Float(r.midY), pointSize: 12.5, role: isSel ? .semibold : .medium, color: labelStyle.color, layer: .glassChrome, vibrancy: labelStyle.vibrancy)
            }
            ctx.drawText(
                tab.title,
                xPt: Float(startX + symW),
                yPt: Float(r.midY - 7.5),
                role: isSel ? .semibold : .medium,
                sizePt: 13,
                color: labelStyle.color,
                layer: .glassChrome,
                vibrancy: labelStyle.vibrancy
            )

            ctx.registerHit(HitRegion(
                id: hitID,
                rectPt: r,
                zOrder: 340,
                role: .tab,
                label: tab.title,
                isSelected: isSel,
                isFocused: isFoc,
                cursor: .pointingHand
            ))
        }

        return trackRect
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        guard id.hasPrefix("tab.") else { return false }
        let key = String(id.dropFirst("tab.".count))
        guard tabs.contains(where: { $0.id == key }) else { return false }
        selectedID = key
        return true
    }
}
