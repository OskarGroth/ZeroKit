import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `ZKSliderAtom` (`zerokit add slider`).
///
/// Pure `ZeroKitCore` skin backed directly by headless `SliderBehavior`.
/// Uses `behavior.knobRect(in:)` so visual knob geometry and pointer hit-testing are mathematically identical,
/// and exports structured `numericValue` + `numericRange` to VoiceOver & `--agent-inspect`.
public enum ZKSliderAtom {
    @discardableResult
    public static func draw(
        into ctx: RenderContext,
        behavior: SliderBehavior,
        label: String,
        rectPt: CGRect,
        valueText: String? = nil,
        isHovered: Bool = false,
        isFocused: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let norm = behavior.normalized
        let displayText = valueText ?? String(format: "%.0f%%", norm * 100)
        let alphaMul: Float = behavior.isDisabled ? 0.45 : 1.0

        let topY = rectPt.minY + 2
        let valW = ctx.measureWidth(displayText, role: .mono, sizePt: 11.5)
        let labelMaxW = max(0, rectPt.width - valW - 10)
        if labelMaxW >= 8 {
            ctx.drawText(label, xPt: Float(rectPt.minX), yPt: Float(topY), role: .medium, sizePt: 12.5, color: SIMD4(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul), maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer, applyTextScale: true)
        }
        ctx.drawText(displayText, xPt: Float(rectPt.maxX - valW), yPt: Float(topY + 1), role: .mono, sizePt: 11.5, color: pal.textSecondary, clipPt: clipPt, layer: targetLayer, applyTextScale: true)

        let trackH: CGFloat = 6
        let knobH: CGFloat = 16
        let trackY = rectPt.maxY - knobH * 0.5 - trackH * 0.5 - 2
        let trackRect = CGRect(x: rectPt.minX, y: trackY, width: rectPt.width, height: trackH)
        let trackBg = pal.isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.12 * alphaMul)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.14 * alphaMul)
        ctx.addRect(trackRect, radiusPt: Float(trackH * 0.5), fill: trackBg, clipPt: clipPt, layer: targetLayer)

        let knobRect = behavior.knobRect(in: trackRect, knobHeightPt: knobH)
        let fillW = max(trackH, knobRect.midX - trackRect.minX)
        let fillRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: min(trackRect.width, fillW), height: trackH)
        ctx.addRect(fillRect, radiusPt: Float(trackH * 0.5), fill: SIMD4(pal.accent.x, pal.accent.y, pal.accent.z, alphaMul), clipPt: clipPt, layer: targetLayer)

        ctx.addSoftShadow(knobRect, radiusPt: Float(knobH * 0.5), sigmaPt: behavior.isDragging ? 7 : 4, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.24 * alphaMul), clipPt: clipPt, layer: targetLayer)
        let knobFill = SIMD4<Float>(1, 1, 1, (behavior.isDragging ? 0.92 : 0.98) * alphaMul)
        ctx.addRect(knobRect, radiusPt: Float(knobH * 0.5), fill: knobFill, border: isHovered || behavior.isDragging ? pal.accent : pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: targetLayer)

        let hitRect = CGRect(x: trackRect.minX, y: knobRect.minY - 4, width: trackRect.width, height: knobRect.height + 8)
        ctx.registerHit(HitRegion(
            id: behavior.id,
            rectPt: hitRect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .slider,
            label: label,
            value: displayText,
            isFocused: isFocused,
            isEnabled: !behavior.isDisabled,
            cursor: behavior.isDisabled ? .arrow : .pointingHand,
            numericValue: Double(behavior.value),
            numericRange: behavior.numericRange
        ))
        return trackRect
    }
}
