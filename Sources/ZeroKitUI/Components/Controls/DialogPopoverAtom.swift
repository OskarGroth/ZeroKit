import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `DialogPopoverAtom` (`zerokit add dialog` / `popover` / `tooltip` / `toast`).
///
/// Pure `ZeroKitCore` Liquid Glass overlay primitives backed directly by `OverlayManager`.
public enum DialogPopoverAtom {
    /// Renders a centered modal dialog/sheet over a dim scrim with automatic `contentRectPt` registration.
    @discardableResult
    public static func drawDialog(
        into ctx: RenderContext,
        overlays: inout OverlayManager,
        id: String,
        title: String,
        subtitle: String? = nil,
        sizePt: CGSize,
        viewportPt: CGSize,
        body: (_ bodyRectPt: CGRect, _ baseZOrder: Int) -> Void
    ) -> CGRect? {
        guard let entry = overlays.entry(id: id) else { return nil }
        let p = entry.progress
        let w = min(sizePt.width, max(240, viewportPt.width - 48))
        let h = min(sizePt.height, max(140, viewportPt.height - 64))
        let rect = CGRect(
            x: round((viewportPt.width - w) * 0.5),
            y: round((viewportPt.height - h) * 0.5),
            width: w,
            height: h
        )
        overlays.updateContentRect(id: id, rectPt: rect)

        ctx.withLayer(.overlay) {
            ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: SIMD4(0, 0, 0, 0.34 * p))
            ctx.addSoftShadow(rect, radiusPt: ctx.themeRadius(18), sigmaPt: 26, offsetYPt: 14, color: SIMD4(0, 0, 0, 0.42 * p), occluderOpaque: true)
            ctx.addLiquidGlass(rect, radiusPt: ctx.themeRadius(18), opacity: p)
            let gPrim = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
            let gSec = GlyphVibrancy.glassSecondary(isLightMode: ctx.isLightMode)
            ctx.withOpacity(p) {
                ctx.drawText(title, xPt: Float(rect.minX + 18), yPt: Float(rect.minY + 16), role: .semibold, sizePt: 15, color: gPrim.color, maxWidthPt: rect.width - 36, vibrancy: gPrim.vibrancy)
                let bodyTop: CGFloat
                if let sub = subtitle, !sub.isEmpty {
                    ctx.drawText(sub, xPt: Float(rect.minX + 18), yPt: Float(rect.minY + 38), role: .regular, sizePt: 12, color: gSec.color, maxWidthPt: rect.width - 36, vibrancy: gSec.vibrancy)
                    bodyTop = rect.minY + 62
                } else {
                    bodyTop = rect.minY + 46
                }
                let bodyRect = CGRect(x: rect.minX + 18, y: bodyTop, width: max(40, rect.width - 36), height: max(20, rect.maxY - bodyTop - 16))
                if entry.isDismissing {
                    ctx.withHitsDisabled { body(bodyRect, entry.baseZOrder) }
                } else {
                    body(bodyRect, entry.baseZOrder)
                }
            }
        }
        return rect
    }

    /// Renders an anchored auto-flipping, viewport-shrinking Liquid Glass popover.
    @discardableResult
    public static func drawPopover(
        into ctx: RenderContext,
        overlays: inout OverlayManager,
        id: String,
        anchorRectPt: CGRect,
        preferredSizePt: CGSize,
        viewportPt: CGSize,
        preferredEdge: PopoverEdge = .bottom,
        alignment: PopoverAlignment = .center,
        body: (_ placement: PopoverPlacement, _ baseZOrder: Int) -> Void
    ) -> PopoverPlacement? {
        guard let entry = overlays.entry(id: id) else { return nil }
        let p = entry.progress
        let placement = OverlayManager.anchoredPopoverRect(
            anchor: anchorRectPt,
            size: preferredSizePt,
            viewport: viewportPt,
            preferredEdge: preferredEdge,
            alignment: alignment
        )
        overlays.updateContentRect(id: id, rectPt: placement.rectPt)
        ctx.withLayer(.overlay) {
            ctx.addSoftShadow(placement.rectPt, radiusPt: ctx.themeRadius(14), sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.28 * p), occluderOpaque: true)
            ctx.addLiquidGlass(placement.rectPt, radiusPt: ctx.themeRadius(14), opacity: p)
            ctx.withOpacity(p) {
                if entry.isDismissing {
                    ctx.withHitsDisabled { body(placement, entry.baseZOrder) }
                } else {
                    body(placement, entry.baseZOrder)
                }
            }
        }
        return placement
    }

    /// Renders a compact non-modal tooltip anchored to `anchorRectPt`.
    @discardableResult
    public static func drawTooltip(
        into ctx: RenderContext,
        text: String,
        anchorRectPt: CGRect,
        viewportPt: CGSize,
        preferredEdge: PopoverEdge = .top
    ) -> CGRect {
        let fontSize: CGFloat = 11.5
        let tw = min(260, ctx.measureWidth(text, role: .medium, sizePt: fontSize))
        let lh = CGFloat(ctx.lineHeightPt(role: .medium, sizePt: fontSize, multiplier: 1.25))
        let size = CGSize(width: tw + 18, height: lh + 10)
        let placement = OverlayManager.anchoredPopoverRect(
            anchor: anchorRectPt,
            size: size,
            viewport: viewportPt,
            preferredEdge: preferredEdge,
            gapPt: 6
        )
        let r = placement.rectPt
        ctx.withLayer(.overlay) {
            ctx.addSoftShadow(r, radiusPt: 8, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, 0.24), occluderOpaque: true)
            ctx.addLiquidGlass(r, radiusPt: 8)
            let gPrim = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
            let textY = ctx.centeredTextOriginY(centerYPt: r.midY, role: .medium, sizePt: fontSize, applyTextScale: true)
            ctx.drawText(text, xPt: Float(r.minX + 9), yPt: textY, role: .medium, sizePt: fontSize, color: gPrim.color, maxWidthPt: r.width - 18, vibrancy: gPrim.vibrancy, applyTextScale: true)
        }
        return r
    }

    /// Renders a non-modal floating toast banner anchored at the bottom-trailing corner.
    @discardableResult
    public static func drawToast(
        into ctx: RenderContext,
        title: String,
        symbol: String = "checkmark.circle.fill",
        viewportPt: CGSize,
        progress: Float = 1.0
    ) -> CGRect {
        let p = max(0, min(1, progress))
        let fontSize: CGFloat = 12.5
        let tw = min(320, ctx.measureWidth(title, role: .medium, sizePt: fontSize))
        let w = tw + 46
        let h: CGFloat = 38
        let slideY = CGFloat(1 - p) * 14
        let rect = CGRect(x: viewportPt.width - w - 18, y: viewportPt.height - h - 18 + slideY, width: w, height: h)
        ctx.withLayer(.overlay) {
            ctx.withOpacity(p) {
                ctx.addSoftShadow(rect, radiusPt: 12, sigmaPt: 16, offsetYPt: 6, color: SIMD4(0, 0, 0, 0.30), occluderOpaque: true)
                ctx.addLiquidGlass(rect, radiusPt: 12)
                let gPrim = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
                ctx.drawSymbol(symbol, centerXPt: Float(rect.minX + 18), centerYPt: Float(rect.midY), pointSize: 13.5, role: .semibold, color: ctx.palette.accent)
                let textY = ctx.centeredTextOriginY(centerYPt: rect.midY, role: .medium, sizePt: fontSize, applyTextScale: true)
                ctx.drawText(title, xPt: Float(rect.minX + 34), yPt: textY, role: .medium, sizePt: fontSize, color: gPrim.color, maxWidthPt: w - 44, vibrancy: gPrim.vibrancy, applyTextScale: true)
            }
        }
        return rect
    }
}
