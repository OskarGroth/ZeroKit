import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `ChoiceGroupAtom` (`zerokit add segmented` / `zerokit add tabs`).
///
/// Pure `ZeroKitCore` skin backed directly by headless `ChoiceGroupBehavior`.
/// Registers a single roving `focusGroupID` so Tab enters the group once and Arrow/Home/End/Typeahead
/// navigate across enabled items cleanly on macOS, iOS, and headless verification.
/// Items and the indicator mirror when `ctx.isRTL`, so Left/Right always rove toward the item on that side.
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
                color: SIMD4<Float>(0, 0, 0, pal.isLight ? 0.08 : 0.24),
                occluderOpaque: true,
                clipPt: clipPt,
                layer: targetLayer
            )
            ctx.addLiquidGlass(rectPt, radiusPt: outerR, strength: ctx.themeGlassStrength(1.0), clipPt: clipPt, layer: targetLayer)
        } else {
            ctx.addRect(rectPt, radiusPt: outerR, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.6, clipPt: clipPt, layer: targetLayer)
        }

        let segW = max(1, (rectPt.width - pad * 2) / CGFloat(count))
        func segmentRect(at position: CGFloat) -> CGRect {
            ctx.rtlRect(CGRect(
                x: rectPt.minX + pad + segW * position,
                y: rectPt.minY + pad,
                width: segW,
                height: max(1, rectPt.height - pad * 2)
            ), in: rectPt)
        }
        let pillRect = segmentRect(at: CGFloat(indicatorPos))
        ctx.addSoftShadow(pillRect, radiusPt: innerR, sigmaPt: 3, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.14), clipPt: clipPt, layer: targetLayer)
        ctx.addRect(pillRect, radiusPt: innerR, fill: pal.surfaceElevated, border: pal.border, borderWidthPt: 0.5, clipPt: clipPt, layer: targetLayer)

        let fontSize: CGFloat = 12
        let axRole: AXRole = (style == .tabs) ? .tab : .radioButton

        let gPrim = ctx.glassInk(.primary)
        let gSec = ctx.glassInk(.secondary)
        for (i, item) in behavior.items.enumerated() {
            let hitID = behavior.hitID(forItemID: item.id)
            let segRect = segmentRect(at: CGFloat(i))
            let isSel = (item.id == behavior.selectedID)
            let isHov = (hoveredID == hitID)
            let isFoc = (focusedID == hitID)
            let alphaMul: Float = item.isDisabled ? 0.42 : 1.0
            let useGlassVib = (style == .tabs && !isSel)
            let labelInk: Ink = useGlassVib
                ? (isHov ? gPrim : gSec).withOpacity(alphaMul)
                : ctx.ink(isSel || isHov ? .primary : .secondary, on: .palette).withOpacity(alphaMul)
            if isFoc {
                ctx.addRect(segRect.insetBy(dx: -1.5, dy: -1.5), radiusPt: innerR + 1.5, fill: .zero, border: pal.accent, borderWidthPt: 2.0, clipPt: clipPt, layer: targetLayer)
            }
            let availW = max(0, segRect.width - 8)
            let role: FontRole = isSel ? .semibold : .medium
            if availW >= 6 {
                ctx.drawLabel(
                    item.label,
                    in: segRect,
                    role: role,
                    sizePt: fontSize,
                    ink: labelInk,
                    alignment: .center,
                    horizontalInsetPt: 4,
                    clipPt: clipPt,
                    layer: targetLayer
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
