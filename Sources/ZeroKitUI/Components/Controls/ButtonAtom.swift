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

    @discardableResult
    public static func draw(
        into ctx: RenderContext,
        id: String,
        title: String,
        symbol: String? = nil,
        variant: Variant = .secondary,
        customFill: SIMD4<Float>? = nil,
        cornerRadiusPt: Float? = nil,
        rectPt: CGRect,
        isHovered: Bool = false,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isSelected: Bool = false,
        isDisabled: Bool = false,
        pressProgress: Float? = nil,
        rippleProgress: Float = 0.0,
        pointerPt: CGPoint? = nil,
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
        let rawPressed = isPressed || (ctx.pressedElementID == id)
        let delta: Float = isDisabled ? 0 : (rawPressed ? -0.07 : (isHovered ? 0.05 : 0))

        func shift(_ col: SIMD4<Float>, by d: Float) -> SIMD4<Float> {
            let shifted = d == 0 ? col : OKLab.shiftLightness(col, deltaL: d)
            return SIMD4<Float>(shifted.x, shifted.y, shifted.z, shifted.w * alphaMul)
        }

        let labelInk: Ink
        switch variant {
        case .primary:
            let fill = shift(customFill ?? pal.accent, by: delta)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            labelInk = ctx.ink(.primary, on: .filled(fill)).withOpacity(alphaMul)
        case .destructive:
            let fill = shift(customFill ?? pal.danger, by: delta)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            labelInk = ctx.ink(.primary, on: .filled(fill)).withOpacity(alphaMul)
        case .secondary:
            let fill = shift(customFill ?? (isHovered ? pal.surfaceElevated : pal.surfaceSubtle), by: delta * 0.5)
            ctx.addRect(rectPt, radiusPt: radius, fill: fill, border: pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: targetLayer)
            if customFill != nil {
                labelInk = ctx.ink(.primary, on: .filled(fill)).withOpacity(alphaMul)
            } else {
                labelInk = ctx.ink(.primary, on: .palette).withOpacity(alphaMul)
            }
        case .ghost:
            if isHovered || isPressed {
                let baseA: Float = pal.surfaceSubtle.w < 0.5 ? (isPressed ? 0.14 : 0.08) : (isPressed ? 0.85 : 0.55)
                let fill = SIMD4<Float>(pal.surfaceSubtle.x, pal.surfaceSubtle.y, pal.surfaceSubtle.z, baseA * alphaMul)
                ctx.addRect(rectPt, radiusPt: radius, fill: fill, clipPt: clipPt, layer: targetLayer)
            }
            labelInk = ctx.ink(.primary, on: .palette).withOpacity(alphaMul)
        case .glass:
            let isKey = ctx.isWindowKey
            let isFlatGlass = !isKey || ctx.reduceTransparency
            let effHovered = isKey && !isDisabled && isHovered
            let effPressed = isKey && !isDisabled && rawPressed
            let pPress: Float = (isKey && !isDisabled && !isFlatGlass)
                ? max(0, min(1, pressProgress ?? (effPressed ? 1.0 : 0.0)))
                : 0.0
            let effRipple: Float = (isKey && !isDisabled && !isFlatGlass && !ctx.reduceMotion && rippleProgress.isFinite)
                ? max(0, min(1, rippleProgress))
                : 0.0
            // Exact live macOS 27.0.1 `.buttonStyle(.glass)` uniform press scale: `1 + (2.5 / max(w, h)) * pPress`.
            let pressScale: CGFloat = (pPress > 0.002 && !ctx.reduceMotion)
                ? (1.0 + (2.5 / max(rectPt.width, rectPt.height, 1.0)) * CGFloat(pPress))
                : 1.0
            let glassRect: CGRect = (pressScale > 1.0001)
                ? CGRect(
                    x: rectPt.midX - rectPt.width * pressScale * 0.5,
                    y: rectPt.midY - rectPt.height * pressScale * 0.5,
                    width: rectPt.width * pressScale,
                    height: rectPt.height * pressScale
                )
                : rectPt
            let glassR: Float = (pressScale > 1.0001)
                ? min(Float(glassRect.height) * 0.5, radius * Float(pressScale))
                : radius
            let focusBorder: SIMD4<Float>? = (isFocused && isKey)
                ? SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.92)
                : nil

            if isFlatGlass {
                var flatFill: SIMD4<Float>
                if isKey && effPressed {
                    flatFill = pal.isLight ? SIMD4<Float>(0.82, 0.82, 0.82, alphaMul) : SIMD4<Float>(0.32, 0.32, 0.32, alphaMul)
                } else if isKey && effHovered {
                    flatFill = pal.isLight ? SIMD4<Float>(0.90, 0.90, 0.90, alphaMul) : SIMD4<Float>(0.24, 0.24, 0.24, alphaMul)
                } else {
                    flatFill = pal.isLight ? SIMD4<Float>(0.941, 0.941, 0.941, alphaMul) : SIMD4<Float>(0.196, 0.196, 0.196, alphaMul)
                }
                if let tint = customFill, tint.w > 0.001 {
                    let a = max(0, min(1, tint.w))
                    flatFill = SIMD4<Float>(
                        flatFill.x * (1 - a) + tint.x * a,
                        flatFill.y * (1 - a) + tint.y * a,
                        flatFill.z * (1 - a) + tint.z * a,
                        max(flatFill.w, a * alphaMul)
                    )
                }
                let flatBorder = focusBorder ?? (ctx.increaseContrast
                    ? pal.borderStrong
                    : (pal.isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24)))
                ctx.addRect(
                    glassRect,
                    radiusPt: glassR,
                    fill: flatFill,
                    border: flatBorder,
                    borderWidthPt: focusBorder != nil ? 2.0 : (ctx.increaseContrast ? 1.0 : 0.5),
                    clipPt: clipPt,
                    layer: targetLayer
                )
                let flatInkAlpha: Float = isKey ? alphaMul : (0.38 * alphaMul)
                labelInk = ctx.ink(.primary, on: .palette).withOpacity(flatInkAlpha)
            } else {
                // Exact live macOS 27.0.1 `.buttonStyle(.glass)`:
                // - Rest & Hover: pure Liquid Glass (zero artificial hover bloom on macOS 27).
                // - Press: `interactiveBloom = 1.0 + pPress` (`±0.080` vibrant press wash + Sat 1.20 shimmer + `0.75*H` pointer glow).
                // - Release: `interactiveRipple` expands the radial glow `1x -> 4x` while fading smoothly to `0 Hz` idle.
                let bloom: Float = (pPress > 0.002) ? (1.0 + pPress) : 0.0
                ctx.addSoftShadow(
                    glassRect,
                    radiusPt: glassR,
                    sigmaPt: 4.5,
                    offsetYPt: 6.5,
                    color: SIMD4<Float>(0, 0, 0, pal.isLight ? 0.022 : 0.060),
                    opacity: alphaMul,
                    occluderOpaque: true,
                    clipPt: clipPt,
                    layer: targetLayer
                )
                ctx.addLiquidGlass(
                    glassRect,
                    radiusPt: glassR,
                    tint: customFill,
                    border: focusBorder ?? (ctx.increaseContrast ? pal.borderStrong : nil),
                    borderWidthPt: focusBorder != nil ? 2.0 : (ctx.increaseContrast ? 1.0 : 0.0),
                    strength: ctx.themeGlassStrength(1.0),
                    opacity: alphaMul,
                    interactiveBloom: bloom,
                    interactivePointerPt: pointerPt ?? ctx.pointerPositionPt,
                    interactiveRipple: effRipple,
                    clipPt: clipPt,
                    layer: targetLayer
                )
                labelInk = ctx.glassInk(.primary).withOpacity(alphaMul)
            }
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
            ctx.drawSymbol(sym, centerXPt: Float(startX + symWidth * 0.5), centerYPt: Float(rectPt.midY), pointSize: symPt, role: .semibold, ink: labelInk, clipPt: btnClip, layer: targetLayer)
        }
        if !title.isEmpty && availTextW >= 8 {
            let textY = ctx.centeredTextOriginY(text: title, centerYPt: rectPt.midY, role: .medium, sizePt: fontSize, applyTextScale: true)
            ctx.drawText(title, xPt: Float(startX + iconLeadW), yPt: textY, role: .medium, sizePt: fontSize, ink: labelInk, maxWidthPt: availTextW, clipPt: btnClip, layer: targetLayer, applyTextScale: true)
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
