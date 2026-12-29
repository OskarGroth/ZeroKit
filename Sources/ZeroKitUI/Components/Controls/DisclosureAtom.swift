import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `DisclosureAtom` (`zerokit add disclosure`).
///
/// Pure `ZeroKitCore` collapsible card backed directly by headless `DisclosureBehavior`.
/// Uses scoped `withClip` + `withOpacity` for smooth 120 Hz reveal and exports `HitRegion.isExpanded`.
public enum DisclosureAtom {
    @discardableResult
    public static func draw(
        into ctx: RenderContext,
        behavior: DisclosureBehavior,
        title: String,
        subtitle: String? = nil,
        originPt: CGPoint,
        widthPt: CGFloat,
        headerHeightPt: CGFloat = 40,
        expandedBodyHeightPt: CGFloat,
        isHovered: Bool = false,
        isFocused: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 25,
        body: (_ bodyRectPt: CGRect) -> Void
    ) -> CGFloat {
        let pal = ctx.palette
        let targetLayer = layer ?? ctx.activeLayer
        let t = behavior.progress
        let totalH = headerHeightPt + expandedBodyHeightPt * CGFloat(t)
        let cardRect = CGRect(x: originPt.x, y: originPt.y, width: widthPt, height: totalH)
        let r = ctx.themeRadius(12)
        ctx.addSoftShadow(cardRect, radiusPt: r, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, pal.isLight ? 0.08 : 0.24), clipPt: clipPt, layer: targetLayer)
        ctx.addRect(cardRect, radiusPt: r, fill: pal.surface, border: pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: targetLayer)

        let headerRect = CGRect(x: originPt.x, y: originPt.y, width: widthPt, height: headerHeightPt)
        if isHovered && !behavior.isDisabled {
            ctx.addRect(headerRect.insetBy(dx: 2, dy: 2), radiusPt: ctx.themeRadius(10), fill: SIMD4(pal.surfaceSubtle.x, pal.surfaceSubtle.y, pal.surfaceSubtle.z, 0.55), clipPt: clipPt, layer: targetLayer)
        }
        let alphaMul: Float = behavior.isDisabled ? 0.45 : 1.0
        let primaryCol = SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, pal.textPrimary.w * alphaMul)
        if let sub = subtitle {
            let titleY = ctx.centeredTextOriginY(centerYPt: headerRect.midY - 7.5, role: .semibold, sizePt: 13, applyTextScale: false)
            let subY = ctx.centeredTextOriginY(centerYPt: headerRect.midY + 7.5, role: .regular, sizePt: 11, applyTextScale: false)
            ctx.drawText(title, xPt: Float(headerRect.minX + 12), yPt: titleY, role: .semibold, sizePt: 13, color: primaryCol, maxWidthPt: max(40, widthPt - 44), clipPt: clipPt, layer: targetLayer)
            ctx.drawText(sub, xPt: Float(headerRect.minX + 12), yPt: subY, role: .regular, sizePt: 11, color: pal.textSecondary, maxWidthPt: max(40, widthPt - 44), clipPt: clipPt, layer: targetLayer)
        } else {
            let titleY = ctx.centeredTextOriginY(centerYPt: headerRect.midY, role: .semibold, sizePt: 13, applyTextScale: false)
            ctx.drawText(title, xPt: Float(headerRect.minX + 12), yPt: titleY, role: .semibold, sizePt: 13, color: primaryCol, maxWidthPt: max(40, widthPt - 44), clipPt: clipPt, layer: targetLayer)
        }
        ctx.drawSymbol(
            behavior.isExpanded ? "chevron.down" : "chevron.right",
            centerXPt: Float(headerRect.maxX - 18),
            centerYPt: Float(headerRect.midY),
            pointSize: 11,
            role: .semibold,
            color: pal.textSecondary,
            clipPt: clipPt,
            layer: targetLayer
        )

        ctx.registerHit(HitRegion(
            id: behavior.id,
            rectPt: headerRect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .disclosure,
            label: title,
            value: behavior.isExpanded ? "Expanded" : "Collapsed",
            isSelected: behavior.isExpanded,
            isFocused: isFocused,
            isEnabled: !behavior.isDisabled,
            cursor: behavior.isDisabled ? .arrow : .pointingHand,
            isExpanded: behavior.isExpanded
        ))

        if t > 0.02 {
            let bodyClip = CGRect(x: originPt.x, y: headerRect.maxY, width: widthPt, height: max(0, totalH - headerHeightPt))
            let combinedClip = clipPt.map { $0.intersection(bodyClip) } ?? bodyClip
            let bodyRect = CGRect(x: originPt.x + 12, y: headerRect.maxY + 4, width: max(20, widthPt - 24), height: max(0, expandedBodyHeightPt - 10))
            ctx.withClip(combinedClip) {
                ctx.withOpacity(t) {
                    body(bodyRect)
                }
            }
        }
        return totalH
    }
}
