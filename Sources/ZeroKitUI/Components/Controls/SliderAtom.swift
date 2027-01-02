import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `SliderAtom` (`zerokit add slider`).
///
/// Backed directly by headless `SliderBehavior` and calibrated `MacOSControls.drawSlider`
/// (single source of truth for macOS 27 continuous track, 20×16pt oblong capsule thumb, and 26×21pt `LiftLayer` glass lens on drag),
/// exporting structured `numericValue` + `numericRange` to VoiceOver & `--agent-inspect`.
public enum SliderAtom {
    /// Returns the track rect: store it and pass it to `SliderBehavior.handlePointerDown/Drag(trackRect:)`.
    @discardableResult
    public static func draw(
        into ctx: RenderContext,
        behavior: SliderBehavior,
        label: String,
        rectPt: CGRect,
        valueText: String? = nil,
        state: ControlStateStore? = nil,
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

        let sliderRect = CGRect(x: rectPt.minX, y: rectPt.maxY - 18, width: rectPt.width, height: 16)
        let trackRect = MacOSControls.drawSlider(
            into: ctx,
            id: behavior.id,
            rectPt: sliderRect,
            value: norm,
            knobWidthPt: behavior.knobWidthPt,
            label: label,
            isDragging: behavior.isDragging,
            overscrollPt: behavior.overscrollPt,
            velocityPtPerSec: behavior.dragVelocityPtPerSec,
            isFocused: isFocused,
            isEnabled: !behavior.isDisabled,
            state: state,
            clipPt: clipPt,
            layer: targetLayer,
            zOrder: zOrder,
            registerHit: false
        )

        // Override the registered hit region with exact SliderBehavior numericValue / numericRange & valueText
        let hitRect = CGRect(x: sliderRect.minX, y: sliderRect.minY - 4, width: sliderRect.width, height: sliderRect.height + 8)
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
