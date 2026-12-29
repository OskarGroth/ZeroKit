import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `ButtonAtom` (`zerokit add button`).
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI). Supports 5 variants (`.primary`, `.secondary`,
/// `.destructive`, `.ghost`, `.glass`), Dynamic Type auto-scaling, Apple HIG ink contrast, SF Symbols,
/// and keyboard focus rings.
public enum ButtonAtom {
    public enum Variant: String, CaseIterable, Sendable {
        case primary, secondary, destructive, ghost, glass
    }

    public static func filledInk(for bg: SIMD4<Float>) -> SIMD4<Float> {
        let luma = 0.2126 * bg.x + 0.7152 * bg.y + 0.0722 * bg.z
        return luma > 0.50 ? SIMD4<Float>(0.06, 0.07, 0.10, 0.96) : SIMD4<Float>(1, 1, 1, 0.98)
    }

    @discardableResult
    public static func draw(
        into ctx: RenderContext,
        id: String,
        title: String,
        symbol: String? = nil,
        variant: Variant = .secondary,
        cornerRadiusPt: Float? = nil,
        rectPt: CGRect,
        isHovered: Bool = false,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isDisabled: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        let targetLayer = layer ?? (variant == .glass && ctx.activeLayer.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : ctx.activeLayer)
        let defaultR = min(Float(rectPt.height) * 0.5, ctx.themeRadius(9))
        let radius = cornerRadiusPt.map { ctx.themeRadius($0) } ?? defaultR
        let alphaMul: Float = isDisabled ? 0.45 : 1.0
        let delta: Float = isDisabled ? 0 : (isPressed ? -0.07 : (isHovered ? 0.05 : 0))

        func shift(_ col: SIMD4<Float>, by d: Float) -> SIMD4<Float> {
            let shifted = d == 0 ? col : OKLab.shiftLightness(col, deltaL: d)
            return SIMD4<Float>(shifted.x, shifted.y, shifted.z, shifted.w * alphaMul)
        }

        let textColor: SIMD4<Float>
        switch variant {
        case .primary:
            ctx.addRect(rectPt, radiusPt: radius, fill: shift(pal.accent, by: delta), clipPt: clipPt, layer: targetLayer)
            textColor = filledInk(for: pal.accent)
        case .destructive:
            ctx.addRect(rectPt, radiusPt: radius, fill: shift(pal.danger, by: delta), clipPt: clipPt, layer: targetLayer)
            textColor = filledInk(for: pal.danger)
        case .secondary:
            let fill = shift(isHovered ? pal.surfaceElevated : pal.surfaceSubtle, by: delta * 0.5)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, border: pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: targetLayer)
            textColor = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        case .ghost:
            if isHovered || isPressed {
                let fill = SIMD4<Float>(pal.surfaceSubtle.x, pal.surfaceSubtle.y, pal.surfaceSubtle.z, (isPressed ? 0.85 : 0.55) * alphaMul)
                ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            }
            textColor = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        case .glass:
            ctx.addLiquidGlass(
                rectPt,
                radiusPt: radius,
                tint: pal.glassTint,
                border: pal.glassBorder,
                borderWidthPt: 0.75,
                strength: ctx.themeGlassStrength(isHovered ? 1.1 : 1.0),
                clipPt: clipPt,
                layer: targetLayer
            )
            textColor = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        }

        let fontSize: CGFloat = 12.5
        let symW: CGFloat = symbol != nil ? 16 : 0
        let availTextW = max(0, rectPt.width - 16 - symW)
        let textW = min(availTextW, ctx.measureWidth(title, role: .medium, sizePt: fontSize))
        let startX = max(rectPt.minX + 8, rectPt.midX - (textW + symW) * 0.5)
        let btnClip = clipPt.map { $0.intersection(rectPt) } ?? rectPt
        if let sym = symbol {
            ctx.drawSymbol(sym, centerXPt: Float(startX + 6), centerYPt: Float(rectPt.midY), pointSize: 12, role: .semibold, color: textColor, clipPt: btnClip, layer: targetLayer)
        }
        let lineH = CGFloat(ctx.lineHeightPt(role: .medium, sizePt: fontSize, multiplier: 1.15))
        if availTextW >= 8 {
            ctx.drawText(title, xPt: Float(startX + symW), yPt: Float(rectPt.midY - lineH * 0.5 + 1), role: .medium, sizePt: fontSize, color: textColor, maxWidthPt: availTextW, clipPt: btnClip, layer: targetLayer, applyTextScale: true)
        }

        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .button,
            label: title,
            isFocused: isFocused,
            isEnabled: !isDisabled,
            cursor: isDisabled ? .arrow : .pointingHand
        ))
        return rectPt
    }
}
