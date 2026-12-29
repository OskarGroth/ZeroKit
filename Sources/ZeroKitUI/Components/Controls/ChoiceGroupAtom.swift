import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `ChoiceGroupAtom` (`zerokit add segmented` / `zerokit add tabs`).
///
/// Pure `ZeroKitCore` skin backed directly by headless `ChoiceGroupBehavior`.
/// Registers a single roving `focusGroupID` so Tab enters the group once and Arrow/Home/End/Typeahead
/// navigate across enabled items cleanly on macOS, iOS, and headless verification.
public enum ChoiceGroupAtom {
    public enum Style: String, Sendable {
        case segmented
        case tabs
    }

    public static func draw(
        into ctx: RenderContext,
        behavior: ChoiceGroupBehavior,
        rectPt: CGRect,
        style: Style = .segmented,
        springIndex: Float? = nil,
        hoveredID: String? = nil,
        focusedID: String? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) {
        guard !behavior.items.isEmpty, rectPt.width > 4, rectPt.height > 4 else { return }
        let pal = ctx.palette
        let targetLayer = layer ?? (style == .tabs && ctx.activeLayer.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : ctx.activeLayer)
        let count = behavior.items.count
        let clampedSel = max(0, min(count - 1, behavior.selectedIndex))
        let indicatorPos = max(0, min(Float(count - 1), springIndex ?? Float(clampedSel)))

        let outerR = min(Float(rectPt.height) * 0.5, ctx.themeRadius(style == .tabs ? 12 : 10))
        let pad: CGFloat = 2.5
        let innerR = Theme.concentricRadius(outerPt: outerR, insetPt: Float(pad))

        if style == .tabs {
            ctx.addSoftShadow(
                rectPt,
                radiusPt: outerR,
                sigmaPt: 10,
                offsetYPt: 4,
                color: SIMD4<Float>(0, 0, 0, ctx.isLightMode ? 0.08 : 0.24),
                occluderOpaque: true,
                clipPt: clipPt,
                layer: targetLayer
            )
            ctx.addLiquidGlass(rectPt, radiusPt: outerR, strength: ctx.themeGlassStrength(1.0), clipPt: clipPt, layer: targetLayer)
        } else {
            ctx.addRect(rectPt, radiusPt: outerR, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.6, clipPt: clipPt, layer: targetLayer)
        }

        let segW = max(1, (rectPt.width - pad * 2) / CGFloat(count))
        let pillRect = CGRect(
            x: rectPt.minX + pad + segW * CGFloat(indicatorPos),
            y: rectPt.minY + pad,
            width: segW,
            height: max(1, rectPt.height - pad * 2)
        )
        ctx.addSoftShadow(pillRect, radiusPt: innerR, sigmaPt: 3, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.14), clipPt: clipPt, layer: targetLayer)
        ctx.addRect(pillRect, radiusPt: innerR, fill: pal.surfaceElevated, border: pal.border, borderWidthPt: 0.5, clipPt: clipPt, layer: targetLayer)

        let fontSize: CGFloat = 12
        let axRole: AXRole = (style == .tabs) ? .tab : .radioButton

        let gPrim = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
        let gSec = GlyphVibrancy.glassSecondary(isLightMode: ctx.isLightMode)
        for (i, item) in behavior.items.enumerated() {
            let hitID = behavior.hitID(forItemID: item.id)
            let segRect = CGRect(x: rectPt.minX + pad + segW * CGFloat(i), y: rectPt.minY + pad, width: segW, height: pillRect.height)
            let isSel = (item.id == behavior.selectedID)
            let isHov = (hoveredID == hitID)
            let isFoc = (focusedID == hitID)
            let alphaMul: Float = item.isDisabled ? 0.42 : 1.0
            let useGlassVib = (style == .tabs && !isSel)
            let baseCol: SIMD4<Float>
            let vib: GlyphVibrancy
            if useGlassVib {
                let g = isHov ? gPrim : gSec
                baseCol = g.color
                vib = g.vibrancy
            } else {
                baseCol = isSel ? pal.textPrimary : (isHov ? pal.textPrimary : pal.textSecondary)
                vib = .none
            }
            let textCol = SIMD4<Float>(baseCol.x, baseCol.y, baseCol.z, baseCol.w * alphaMul)
            if isFoc {
                ctx.addRect(segRect.insetBy(dx: -1.5, dy: -1.5), radiusPt: innerR + 1.5, fill: .zero, border: pal.accent, borderWidthPt: 2.0, clipPt: clipPt, layer: targetLayer)
            }
            let availW = max(0, segRect.width - 8)
            let role: FontRole = isSel ? .semibold : .medium
            let tw = min(availW, ctx.measureWidth(item.label, role: role, sizePt: fontSize, applyTextScale: true))
            if availW >= 6 {
                let segClip = clipPt.map { $0.intersection(segRect) } ?? segRect
                let textY = ctx.centeredTextOriginY(centerYPt: segRect.midY, role: role, sizePt: fontSize, applyTextScale: true)
                ctx.drawText(
                    item.label,
                    xPt: Float(max(segRect.minX + 4, segRect.midX - tw * 0.5)),
                    yPt: textY,
                    role: role,
                    sizePt: fontSize,
                    color: textCol,
                    maxWidthPt: availW,
                    clipPt: segClip,
                    layer: targetLayer,
                    vibrancy: vib,
                    applyTextScale: true
                )
            }
            ctx.registerHit(HitRegion(
                id: hitID,
                rectPt: segRect,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: axRole,
                label: item.label,
                groupID: behavior.groupID,
                isSelected: isSel,
                isFocused: isFoc,
                isEnabled: !item.isDisabled,
                cursor: item.isDisabled ? .arrow : .pointingHand,
                suppressDefaultFocusRing: true,
                focusGroupID: behavior.groupID
            ))
        }
    }
}
