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
        pressedID: String? = nil,
        liftProgress: Float? = nil,
        stretch: SIMD2<Float> = SIMD2<Float>(1, 1),
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25
    ) {
        guard !behavior.items.isEmpty, rectPt.width > 4, rectPt.height > 4 else { return }
        let pal = ctx.palette
        let targetLayer = layer ?? (style == .tabs && ctx.activeLayer.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : ctx.activeLayer)
        let count = behavior.items.count
        let effectivePressedID = pressedID ?? ctx.pressedElementID
        let hitPressedIndex: Int? = (!behavior.isPressed)
            ? behavior.items.firstIndex(where: { !$0.isDisabled && behavior.hitID(forItemID: $0.id) == effectivePressedID })
            : nil
        let clampedSel = max(0, min(count - 1, hitPressedIndex ?? behavior.visualSelectedIndex))
        let indicatorPos = max(0, min(Float(count - 1), springIndex ?? Float(clampedSel)))
        let isKey = ctx.isWindowKey
        let isFlatTabs = (style == .tabs) && (!isKey || ctx.reduceTransparency)
        let anyTabPressed = (style == .tabs) && isKey && !isFlatTabs && !ctx.suppressesGlassLiftLens && (
            behavior.isPressed || behavior.items.contains(where: { behavior.hitID(forItemID: $0.id) == effectivePressedID })
        )
        let lift: Float = (style == .tabs && !isFlatTabs && !ctx.suppressesGlassLiftLens)
            ? max(0, min(1, liftProgress ?? (anyTabPressed ? 1.0 : 0.0)))
            : 0.0
        let effStretch: SIMD2<Float> = (style == .tabs && lift > 0.01 && !ctx.reduceMotion)
            ? stretch
            : SIMD2<Float>(1, 1)

        let outerRect = rectPt
        let outerR = (style == .tabs)
            ? Float(outerRect.height * 0.5)
            : min(Float(rectPt.height) * 0.5, ctx.themeRadius(10))
        let pad: CGFloat = 2.5
        let innerR = Theme.concentricRadius(outerPt: outerR, insetPt: Float(pad))

        if style == .tabs {
            if isFlatTabs {
                let flatFill = pal.isLight
                    ? SIMD4<Float>(0.941, 0.941, 0.941, 1.0)
                    : SIMD4<Float>(0.196, 0.196, 0.196, 1.0)
                let flatBorder = ctx.increaseContrast
                    ? pal.borderStrong
                    : (pal.isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24))
                ctx.addRect(outerRect, radiusPt: outerR, fill: flatFill, border: flatBorder, borderWidthPt: ctx.increaseContrast ? 1.0 : 0.5, clipPt: clipPt, layer: targetLayer)
            } else {
                ctx.addSoftShadow(
                    outerRect,
                    radiusPt: outerR,
                    sigmaPt: 4.5,
                    offsetYPt: 6.5,
                    color: SIMD4<Float>(0, 0, 0, pal.isLight ? 0.022 : 0.060),
                    occluderOpaque: true,
                    clipPt: clipPt,
                    layer: targetLayer
                )
                ctx.addLiquidGlass(
                    outerRect,
                    radiusPt: outerR,
                    border: ctx.increaseContrast ? pal.borderStrong : .zero,
                    borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0,
                    strength: ctx.themeGlassStrength(1.0),
                    clipPt: clipPt,
                    layer: targetLayer
                )
            }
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
        var pillRect = segmentRect(at: CGFloat(indicatorPos))
        if style == .tabs, let scrubX = behavior.scrubCenterXPt, behavior.isDragging {
            pillRect = CGRect(x: scrubX - pillRect.width * 0.5, y: pillRect.minY, width: pillRect.width, height: pillRect.height)
        }

        if style == .tabs {
            let restAlphaScale: Float = isFlatTabs ? 1.0 : (pal.isLight ? (1.0 - lift) : (1.0 - lift * (behavior.isDragging ? 0.91 : 0.78)))
            if restAlphaScale > 0.01 {
                let pillFill: SIMD4<Float>
                if isFlatTabs {
                    pillFill = pal.isLight
                        ? SIMD4<Float>(0.863, 0.863, 0.863, 1.0)
                        : SIMD4<Float>(0.275, 0.275, 0.275, 1.0)
                } else if pal.isLight {
                    pillFill = SIMD4<Float>(0, 0, 0, (anyTabPressed ? 0.125 : 0.082) * restAlphaScale)
                } else {
                    pillFill = SIMD4<Float>(1, 1, 1, (anyTabPressed ? 0.155 : 0.105) * restAlphaScale)
                }
                ctx.addRect(pillRect, radiusPt: Float(pillRect.height * 0.5), fill: pillFill, clipPt: clipPt, layer: targetLayer)
            }
        } else {
            ctx.addSoftShadow(pillRect, radiusPt: innerR, sigmaPt: 3, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.14), clipPt: clipPt, layer: targetLayer)
            ctx.addRect(pillRect, radiusPt: innerR, fill: pal.surfaceElevated, border: pal.border, borderWidthPt: 0.5, clipPt: clipPt, layer: targetLayer)
        }

        let fontSize: CGFloat = 12
        let axRole: AXRole = (style == .tabs) ? .tab : .radioButton

        let gPrim = ctx.glassInk(.primary)
        let gUnsel = gPrim.withOpacity(0.84)
        for (i, item) in behavior.items.enumerated() {
            let hitID = behavior.hitID(forItemID: item.id)
            let segRect = segmentRect(at: CGFloat(i))
            let isSel = (item.id == behavior.selectedID)
            let isHov = isKey && (hoveredID == hitID)
            let isFoc = isKey && (focusedID == hitID)
            let alphaMul: Float = item.isDisabled ? 0.42 : 1.0
            let labelInk: Ink
            if style == .tabs && !isFlatTabs {
                labelInk = (isSel || isHov ? gPrim : gUnsel).withOpacity(alphaMul)
            } else if style == .tabs && !isKey {
                labelInk = .solid(pal.isLight ? SIMD4<Float>(0, 0, 0, 0.36 * alphaMul) : SIMD4<Float>(1, 1, 1, 0.38 * alphaMul))
            } else {
                labelInk = ctx.ink(isSel || isHov ? .primary : .secondary, on: .palette).withOpacity(alphaMul)
            }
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

        if style == .tabs && lift > 0.004 {
            let expandX: CGFloat = (pad + 3.84) * CGFloat(lift)
            let expandY: CGFloat = (pad + 2.30) * CGFloat(lift)
            var lensRect = pillRect.insetBy(dx: -expandX, dy: -expandY)
            if abs(effStretch.x - 1.0) > 0.001 || abs(effStretch.y - 1.0) > 0.001 {
                let nw = lensRect.width * CGFloat(effStretch.x)
                let nh = lensRect.height * CGFloat(effStretch.y)
                lensRect = CGRect(x: lensRect.midX - nw * 0.5, y: lensRect.midY - nh * 0.5, width: nw, height: nh)
            }
            ctx.addLiftLens(
                lensRect,
                radiusPt: Float(lensRect.height * 0.5),
                style: .selectionPill,
                lift: lift,
                clipPt: clipPt,
                layer: targetLayer
            )
        }
    }
}
