import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `ToggleAtom` (`zerokit add switch` / `zerokit add checkbox`).
///
/// Thin row layout backed directly by headless `ToggleBehavior` and calibrated `MacOSControls`
/// (single source of truth for 54×24pt continuous squircle track, 32×20pt thumb, and 50×31pt `LiftLayer` glass lens).
public enum ToggleAtom {
    /// Draws a macOS 27 toggle switch row backed by `ToggleBehavior` + `MacOSControls.drawSwitch`.
    /// Returns the switch track rect: store it and pass it to `ToggleBehavior.handlePointerDown(at:hitRect:clipRect:)`.
    @discardableResult
    public static func drawSwitch(
        into ctx: RenderContext,
        behavior: ToggleBehavior,
        label: String,
        subtitle: String? = nil,
        rectPt: CGRect,
        springProgress: Float? = nil,
        state: ControlStateStore? = nil,
        isFocused: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let alphaMul: Float = behavior.isDisabled ? 0.45 : 1.0

        let switchW = MacOSControls.switchTrackSizePt.width
        let labelMaxW = max(0, rectPt.width - switchW - 12)
        let primaryCol = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)

        if labelMaxW >= 8 {
            if let sub = subtitle, !sub.isEmpty {
                let lblY = ctx.centeredTextOriginY(centerYPt: rectPt.midY - 7.5, role: .medium, sizePt: 13, applyTextScale: false)
                let subY = ctx.centeredTextOriginY(centerYPt: rectPt.midY + 7.5, role: .regular, sizePt: 11, applyTextScale: false)
                ctx.drawText(label, xPt: Float(rectPt.minX), yPt: lblY, role: .medium, sizePt: 13, color: primaryCol, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer)
                ctx.drawText(sub, xPt: Float(rectPt.minX), yPt: subY, role: .regular, sizePt: 11, color: pal.textSecondary, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer)
            } else {
                let lblY = ctx.centeredTextOriginY(centerYPt: rectPt.midY, role: .medium, sizePt: 13, applyTextScale: true)
                ctx.drawText(label, xPt: Float(rectPt.minX), yPt: lblY, role: .medium, sizePt: 13, color: primaryCol, maxWidthPt: labelMaxW, clipPt: clipPt, layer: targetLayer, applyTextScale: true)
            }
        }

        let trackRect = MacOSControls.drawSwitch(
            into: ctx,
            id: behavior.id,
            rectPt: rectPt,
            isOn: behavior.isOn,
            progress: springProgress,
            dragProgress: behavior.dragProgress,
            overscrollPt: behavior.overscrollPt,
            velocityPtPerSec: behavior.dragVelocityPtPerSec,
            isPressed: behavior.isPressed,
            isFocused: isFocused,
            isEnabled: !behavior.isDisabled,
            state: state,
            clipPt: clipPt,
            layer: targetLayer,
            zOrder: zOrder,
            registerHit: false
        )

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

    /// Draws a tri-state macOS 27 checkbox (`.off`, `.on`, `.mixed`) backed by `ToggleBehavior` + `MacOSControls.drawCheckbox`.
    @discardableResult
    public static func drawCheckbox(
        into ctx: RenderContext,
        behavior: ToggleBehavior,
        label: String,
        rectPt: CGRect,
        isFocused: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) -> CGRect {
        let targetLayer = layer ?? ctx.activeLayer
        let macState: MacCheckboxState = switch behavior.state {
        case .off: .off
        case .on: .on
        case .mixed: .mixed
        }
        let origin = CGPoint(x: rectPt.minX, y: round(rectPt.midY - 9.0))
        _ = MacOSControls.drawCheckbox(
            into: ctx,
            id: behavior.id,
            origin: origin,
            label: label,
            state: macState,
            isPressed: ctx.pressedElementID == behavior.id,
            isFocused: isFocused,
            isEnabled: !behavior.isDisabled,
            clipPt: clipPt,
            layer: targetLayer,
            zOrder: zOrder
        )
        return CGRect(x: origin.x, y: origin.y + 1.0, width: 16.0, height: 16.0)
    }
}
