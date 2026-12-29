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

    public static func filledInk(for bg: SIMD4<Float>, increaseContrast: Bool = false) -> SIMD4<Float> {
        Theme.filledForeground(on: bg, increaseContrast: increaseContrast)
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
        isSelected: Bool = false,
        isDisabled: Bool = false,
        fontSizePt: CGFloat = 12.5,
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
        var textVibrancy: GlyphVibrancy = .none
        switch variant {
        case .primary:
            let fill = shift(pal.accent, by: delta)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            let ink = Theme.filledForeground(on: fill, increaseContrast: ctx.increaseContrast)
            textColor = SIMD4<Float>(ink.x, ink.y, ink.z, ink.w * alphaMul)
        case .destructive:
            let fill = shift(pal.danger, by: delta)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            let ink = Theme.filledForeground(on: fill, increaseContrast: ctx.increaseContrast)
            textColor = SIMD4<Float>(ink.x, ink.y, ink.z, ink.w * alphaMul)
        case .secondary:
            let fill = shift(isHovered ? pal.surfaceElevated : pal.surfaceSubtle, by: delta * 0.5)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, border: pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: targetLayer)
            textColor = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        case .ghost:
            if isHovered || isPressed {
                let baseA: Float = pal.surfaceSubtle.w < 0.5 ? (isPressed ? 0.14 : 0.08) : (isPressed ? 0.85 : 0.55)
                let fill = SIMD4<Float>(pal.surfaceSubtle.x, pal.surfaceSubtle.y, pal.surfaceSubtle.z, baseA * alphaMul)
                ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            }
            textColor = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        case .glass:
            // Pure canonical Apple Liquid Glass (zero opaque `glassTint` washout, zero flat `glassBorder` stroke).
            let glassStateTint: SIMD4<Float>?
            if isPressed {
                glassStateTint = ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.12)
            } else if isHovered {
                glassStateTint = ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.04) : SIMD4<Float>(1, 1, 1, 0.06)
            } else {
                glassStateTint = nil
            }
            let focusBorder: SIMD4<Float>? = isFocused
                ? SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.92)
                : nil
            ctx.addSoftShadow(
                rectPt,
                radiusPt: radius,
                sigmaPt: 8,
                offsetYPt: 3,
                color: SIMD4<Float>(0, 0, 0, ctx.isLightMode ? 0.08 : 0.24),
                opacity: alphaMul,
                occluderOpaque: true,
                clipPt: clipPt,
                layer: targetLayer
            )
            ctx.addLiquidGlass(
                rectPt,
                radiusPt: radius,
                tint: glassStateTint,
                border: focusBorder,
                borderWidthPt: isFocused ? 2.0 : 0.0,
                strength: ctx.themeGlassStrength(1.0),
                opacity: alphaMul,
                clipPt: clipPt,
                layer: targetLayer
            )
            let gv = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
            textColor = SIMD4<Float>(gv.color.x, gv.color.y, gv.color.z, gv.color.w * alphaMul)
            textVibrancy = gv.vibrancy
        }

        let fontSize: CGFloat = fontSizePt
        let symPt: CGFloat = max(10.0, fontSizePt - 0.5)
        let rawSymW: CGFloat = symbol.map { ctx.measureSymbolSize($0, pointSize: symPt, role: .semibold).width } ?? 0
        let symWidth: CGFloat = rawSymW > 0 ? min(18, max(8, rawSymW)) : 0
        let symGap: CGFloat = (symWidth > 0 && !title.isEmpty) ? 5.0 : 0
        let iconLeadW = symWidth + symGap
        let availTextW = max(0, rectPt.width - 16 - iconLeadW)
        let textW = title.isEmpty ? 0 : min(availTextW, ctx.measureWidth(title, role: .medium, sizePt: fontSize, applyTextScale: true))
        let totalW = iconLeadW + textW
        let startX = max(rectPt.minX + 8, rectPt.midX - totalW * 0.5)
        let btnClip = clipPt.map { $0.intersection(rectPt) } ?? rectPt
        if let sym = symbol, symWidth > 0 {
            ctx.drawSymbol(sym, centerXPt: Float(startX + symWidth * 0.5), centerYPt: Float(rectPt.midY), pointSize: symPt, role: .semibold, color: textColor, clipPt: btnClip, layer: targetLayer, vibrancy: textVibrancy)
        }
        if !title.isEmpty && availTextW >= 8 {
            let textY = ctx.centeredTextOriginY(text: title, centerYPt: rectPt.midY, role: .medium, sizePt: fontSize, applyTextScale: true)
            ctx.drawText(title, xPt: Float(startX + iconLeadW), yPt: textY, role: .medium, sizePt: fontSize, color: textColor, maxWidthPt: availTextW, clipPt: btnClip, layer: targetLayer, vibrancy: textVibrancy, applyTextScale: true)
        }

        if isFocused && variant != .glass {
            let ringCol = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.90)
            ctx.addRect(
                rectPt.insetBy(dx: -2.0, dy: -2.0),
                radiusPt: radius + 2.0,
                fill: .zero,
                border: ringCol,
                borderWidthPt: 2.0,
                clipPt: clipPt,
                layer: targetLayer
            )
        }

        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .button,
            label: title,
            isSelected: isSelected,
            isFocused: isFocused,
            isEnabled: !isDisabled,
            cursor: isDisabled ? .arrow : .pointingHand,
            suppressDefaultFocusRing: true
        ))
        return rectPt
    }
}
