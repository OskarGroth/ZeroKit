import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `ZKToggleAtom` (`zerokit add switch` / `zerokit add checkbox`).
///
/// Pure `ZeroKitCore` skin backed directly by headless `ToggleBehavior` (supporting `.off`, `.on`, `.mixed`).
public enum ZKToggleAtom {
    /// Draws a macOS Liquid Glass capsule toggle switch backed by `ToggleBehavior`.
    @discardableResult
    public static func drawSwitch(
        into ctx: RenderContext,
        behavior: ToggleBehavior,
        label: String,
        subtitle: String? = nil,
        rectPt: CGRect,
        springProgress: Float? = nil,
        isHovered: Bool = false,
        isFocused: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let t = max(0, min(1, springProgress ?? (behavior.isOn ? 1 : 0)))
        let alphaMul: Float = behavior.isDisabled ? 0.45 : 1.0

        let switchW: CGFloat = 44
        let switchH: CGFloat = 24
        let trackRect = CGRect(x: rectPt.maxX - switchW, y: rectPt.midY - switchH * 0.5, width: switchW, height: switchH)
        let labelMaxW = max(0, trackRect.minX - rectPt.minX - 12)
        let primaryCol = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)

        if labelMaxW >= 8 {
            if let sub = subtitle, !sub.isEmpty {
                ctx.drawText(label, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY - 14), role: .medium, sizePt: 13, color: primaryCol, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer)
                ctx.drawText(sub, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY + 2), role: .regular, sizePt: 11, color: pal.textSecondary, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer)
            } else {
                let lh = CGFloat(ctx.lineHeightPt(role: .medium, sizePt: 13, multiplier: 1.15))
                ctx.drawText(label, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY - lh * 0.5 + 1), role: .medium, sizePt: 13, color: primaryCol, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer, applyTextScale: true)
            }
        }

        let offTrack = pal.isLight
            ? SIMD4<Float>(0.78, 0.79, 0.82, 0.92 * alphaMul)
            : SIMD4<Float>(0.26, 0.27, 0.30, 0.92 * alphaMul)
        let onTrack = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, alphaMul)
        let trackColor = ZeroKitOKLab.lerpRGBA(offTrack, onTrack, t: t)
        let trackBorder = isHovered && !behavior.isDisabled ? pal.borderStrong : pal.border
        ctx.addRect(trackRect, radiusPt: Float(switchH * 0.5), fill: trackColor, border: trackBorder, borderWidthPt: 0.6, clipPt: clipPt, layer: targetLayer)

        let inset: CGFloat = 2
        let knobH = switchH - inset * 2
        let knobW = knobH + 4
        let travel = switchW - inset * 2 - knobW
        let knobRect = CGRect(x: trackRect.minX + inset + travel * CGFloat(t), y: trackRect.minY + inset, width: knobW, height: knobH)
        ctx.addSoftShadow(knobRect, radiusPt: Float(knobH * 0.5), sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.22 * alphaMul), clipPt: clipPt, layer: targetLayer)
        ctx.addRect(knobRect, radiusPt: Float(knobH * 0.5), fill: SIMD4(1, 1, 1, 0.98 * alphaMul), clipPt: clipPt, layer: targetLayer)

        ctx.registerHit(HitRegion(
            id: behavior.id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .toggle,
            label: label,
            value: behavior.state.axValueString,
            isSelected: behavior.isOn,
            isFocused: isFocused,
            isEnabled: !behavior.isDisabled,
            cursor: behavior.isDisabled ? .arrow : .pointingHand
        ))
        return trackRect
    }

    /// Draws a tri-state checkbox (`.off`, `.on`, `.mixed`) backed by `ToggleBehavior`.
    @discardableResult
    public static func drawCheckbox(
        into ctx: RenderContext,
        behavior: ToggleBehavior,
        label: String,
        rectPt: CGRect,
        isHovered: Bool = false,
        isFocused: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let alphaMul: Float = behavior.isDisabled ? 0.45 : 1.0
        let boxSize: CGFloat = 17
        let boxRect = CGRect(x: rectPt.minX, y: rectPt.midY - boxSize * 0.5, width: boxSize, height: boxSize)
        let active = (behavior.state != .off)
        let fill: SIMD4<Float> = active
            ? SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, alphaMul)
            : (isHovered ? pal.surfaceElevated : pal.surfaceSubtle)
        let border = active ? .zero : (isHovered ? pal.borderStrong : pal.border)
        ctx.addRect(boxRect, radiusPt: min(5, ctx.themeRadius(5)), fill: fill, border: border, borderWidthPt: active ? 0 : 0.9, continuous: true, clipPt: clipPt, layer: targetLayer)

        if active {
            let luma = 0.2126 * pal.accent.x + 0.7152 * pal.accent.y + 0.0722 * pal.accent.z
            let ink = luma > 0.50 ? SIMD4<Float>(0.06, 0.07, 0.10, alphaMul) : SIMD4<Float>(1, 1, 1, alphaMul)
            let sym = (behavior.state == .mixed) ? "minus" : "checkmark"
            ctx.drawSymbol(sym, centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.midY), pointSize: 10, role: .bold, color: ink, clipPt: clipPt, layer: targetLayer)
        }

        let textX = boxRect.maxX + 8
        let maxW = max(0, rectPt.maxX - textX)
        if maxW >= 8 {
            let lh = CGFloat(ctx.lineHeightPt(role: .regular, sizePt: 13, multiplier: 1.15))
            let col = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
            ctx.drawText(label, xPt: Float(textX), yPt: Float(rectPt.midY - lh * 0.5 + 1), role: .regular, sizePt: 13, color: col, maxWidthPt: maxW, clipPt: clipPt, layer: targetLayer, applyTextScale: true)
        }

        ctx.registerHit(HitRegion(
            id: behavior.id,
            rectPt: rectPt,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .toggle,
            label: label,
            value: behavior.state.axValueString,
            isSelected: behavior.isOn,
            isFocused: isFocused,
            isEnabled: !behavior.isDisabled,
            cursor: behavior.isDisabled ? .arrow : .pointingHand
        ))
        return boxRect
    }
}
