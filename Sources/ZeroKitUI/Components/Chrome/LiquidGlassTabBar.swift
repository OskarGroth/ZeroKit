import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Chrome Component: Authentic macOS 27.2 Liquid Glass Floating Tab Bar.
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app (`zerokit add tab-bar`)
/// and customize freely.
/// Calibrated 1:1 against live macOS 27 WindowServer Light & Dark captures across active, hovered,
/// pressed, keyboard-focused, and inactive window (`!ctx.isWindowKey`) states.
public final class LiquidGlassTabBar {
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
    private let morph = MorphGroup(response: 0.22, dampingFraction: 0.86)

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
        pressedID: String? = nil,
        reduceMotion: Bool = false
    ) -> CGRect {
        guard !tabs.isEmpty else { return .zero }
        morph.beginFrame()

        let effectivePressedID = pressedID ?? ctx.pressedElementID
        let effReduceMotion = reduceMotion || ctx.reduceMotion
        let barH: CGFloat = 36
        let inset: CGFloat = 4.0
        let segH: CGFloat = barH - inset * 2
        let segR: Float = Float(segH * 0.5)
        let padX: CGFloat = 14
        let isLight = ctx.palette.isLight
        let isKey = ctx.isWindowKey
        let isFlatChrome = !isKey || ctx.reduceTransparency

        var widths: [CGFloat] = []
        widths.reserveCapacity(tabs.count)
        for tab in tabs {
            let textW = ctx.atlas.measureWidth(text: tab.title, role: .regular, sizePt: 13)
            let symW: CGFloat = tab.symbol != nil ? 18 : 0
            widths.append(ceil(max(56, textW + symW + padX * 2)))
        }
        let totalW = widths.reduce(0, +) + inset * 2
        let trackRect = CGRect(x: round(centerXPt - totalW * 0.5), y: topYPt, width: totalW, height: barH)

        // Outer macOS 27 Liquid Glass track capsule (flattens cleanly when !isWindowKey or Reduce Transparency).
        if isFlatChrome {
            let flatFill = isLight
                ? SIMD4<Float>(0.941, 0.941, 0.941, 1.0)
                : SIMD4<Float>(0.196, 0.196, 0.196, 1.0)
            let flatBorder = ctx.increaseContrast
                ? ctx.palette.borderStrong
                : (isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24))
            ctx.addRect(trackRect, radiusPt: Float(barH * 0.5), fill: flatFill, border: flatBorder, borderWidthPt: ctx.increaseContrast ? 1.0 : 0.5, layer: .glassChrome)
        } else {
            ctx.addSoftShadow(
                trackRect,
                radiusPt: Float(barH * 0.5),
                sigmaPt: 4.5,
                offsetYPt: 6.5,
                color: SIMD4(0, 0, 0, isLight ? 0.022 : 0.060),
                occluderOpaque: true,
                layer: .glassChrome
            )
            ctx.addLiquidGlass(
                trackRect,
                radiusPt: Float(barH * 0.5),
                border: ctx.increaseContrast ? ctx.palette.borderStrong : .zero,
                borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0,
                strength: ctx.themeGlassStrength(1.0),
                layer: .glassChrome
            )
        }

        // Compute segment rects (mirrored right-to-left in RTL so logical order matches FocusCoordinator horizontal roving)
        var segRects: [CGRect] = []
        segRects.reserveCapacity(tabs.count)
        var x = ctx.isRTL ? (trackRect.maxX - inset) : (trackRect.minX + inset)
        var activeTarget: CGRect?
        var activeHitID: String?
        for (i, tab) in tabs.enumerated() {
            let segX = ctx.isRTL ? (x - widths[i]) : x
            let r = CGRect(x: segX, y: trackRect.minY + inset, width: widths[i], height: segH)
            segRects.append(r)
            if tab.id == selectedID {
                activeTarget = r
                activeHitID = "tab.\(tab.id)"
            }
            if ctx.isRTL { x -= widths[i] } else { x += widths[i] }
        }

        // Borderless macOS 27 selected pill (exact Light L=230 / Dark L=80 active; Light L=220 / Dark L=70 inactive).
        if let target = activeTarget {
            let isSelPrs = isKey && (effectivePressedID == activeHitID)
            let morphed = morph.resolve(id: "glass_tab_pill", targetRect: target, targetRadiusPt: segR, reduceMotion: effReduceMotion)
            let pillFill: SIMD4<Float>
            if isFlatChrome {
                if isKey && isSelPrs {
                    pillFill = isLight
                        ? SIMD4<Float>(0.81, 0.81, 0.81, 1.0)
                        : SIMD4<Float>(0.33, 0.33, 0.33, 1.0)
                } else {
                    pillFill = isLight
                        ? SIMD4<Float>(0.863, 0.863, 0.863, 1.0)
                        : SIMD4<Float>(0.275, 0.275, 0.275, 1.0)
                }
            } else if isLight {
                pillFill = SIMD4<Float>(0, 0, 0, isSelPrs ? 0.125 : 0.082)
            } else {
                pillFill = SIMD4<Float>(1, 1, 1, isSelPrs ? 0.155 : 0.105)
            }
            ctx.addRect(morphed.rect, radiusPt: morphed.radiusPt, fill: pillFill, layer: .glassChrome)
        }

        for (i, tab) in tabs.enumerated() {
            let r = segRects[i]
            let hitID = "tab.\(tab.id)"
            let isSel = (tab.id == selectedID)
            let isHov = isKey && (hoveredID == hitID)
            let isPrs = isKey && (effectivePressedID == hitID)
            let isFoc = isKey && (focusedID == hitID)

            if !isSel && (isHov || isPrs) {
                let hFill = isLight
                    ? SIMD4<Float>(0, 0, 0, isPrs ? 0.085 : 0.042)
                    : SIMD4<Float>(1, 1, 1, isPrs ? 0.105 : 0.055)
                ctx.addRect(r, radiusPt: segR, fill: hFill, layer: .glassChrome)
            }
            if isFoc {
                let a = ctx.palette.accent
                ctx.addRect(r.insetBy(dx: -1.5, dy: -1.5), radiusPt: segR + 1.5, fill: .zero, border: SIMD4<Float>(a.x, a.y, a.z, isLight ? 0.50 : 0.46), borderWidthPt: 3.0, layer: .glassChrome)
            }

            let inkCol: SIMD4<Float>
            if !isKey {
                inkCol = isLight ? SIMD4<Float>(0, 0, 0, 0.36) : SIMD4<Float>(1, 1, 1, 0.38)
            } else if isLight {
                inkCol = SIMD4<Float>(0, 0, 0, (isSel || isHov) ? 0.90 : 0.86)
            } else {
                inkCol = SIMD4<Float>(1, 1, 1, (isSel || isHov) ? 0.94 : 0.86)
            }

            let hasTitle = !tab.title.isEmpty
            let textW = hasTitle ? ctx.atlas.measureWidth(text: tab.title, role: .regular, sizePt: 13) : 0
            let rawSymW = tab.symbol.map { ctx.measureSymbolSize($0, pointSize: 12.5, role: .regular).width } ?? 0
            let symW: CGFloat = rawSymW > 0 ? min(16, max(10, rawSymW)) : 0
            let symGap: CGFloat = (symW > 0 && hasTitle) ? 5.0 : 0
            let iconLeadW = symW + symGap
            let contentW = iconLeadW + textW
            let startX = r.midX - contentW * 0.5

            let symCenterX: CGFloat = ctx.isRTL
                ? (startX + textW + symGap + symW * 0.5)
                : (startX + symW * 0.5)
            let textX: CGFloat = ctx.isRTL ? startX : (startX + iconLeadW)

            if let sym = tab.symbol, symW > 0 {
                ctx.drawSymbol(sym, centerXPt: Float(symCenterX), centerYPt: Float(r.midY), pointSize: 12.5, role: .regular, color: inkCol, layer: .glassChrome)
            }
            if hasTitle {
                let tabTextY = ctx.centeredTextOriginY(centerYPt: r.midY, role: .regular, sizePt: 13, applyTextScale: false)
                ctx.drawText(
                    tab.title,
                    xPt: Float(textX),
                    yPt: tabTextY,
                    role: .regular,
                    sizePt: 13,
                    color: inkCol,
                    layer: .glassChrome,
                    applyTextScale: false
                )
            }

            ctx.registerHit(HitRegion(
                id: hitID,
                rectPt: r,
                zOrder: 340,
                role: .tab,
                label: tab.title,
                isSelected: isSel,
                isFocused: isFoc,
                cursor: .pointingHand,
                suppressDefaultFocusRing: true,
                focusGroupID: "glass_tab_bar"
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
