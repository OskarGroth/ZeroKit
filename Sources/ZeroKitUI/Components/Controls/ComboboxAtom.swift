import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `ComboboxAtom` (`zerokit add combobox` / `zerokit add select`).
///
/// Pure `ZeroKitCore` searchable dropdown / command palette skin backed directly by headless
/// `ComboboxBehavior` + `TextEditorState` + `OverlayManager` (full IME composition, scored
/// fuzzy+substring matching, scrollable results beyond `maxVisibleRows`, and focus restoration).
public enum ComboboxAtom {
    public struct Option: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let shortcut: String
        public let symbol: String

        public init(id: String, title: String, shortcut: String = "", symbol: String = "command") {
            self.id = id
            self.title = title
            self.shortcut = shortcut
            self.symbol = symbol
        }
    }

    @discardableResult
    public static func draw(
        into ctx: RenderContext,
        behavior: ComboboxBehavior<Option>,
        overlays: inout OverlayManager,
        overlayID: String,
        placeholder: String = "Type to filter...",
        viewportPt: CGSize,
        hoveredID: String? = nil,
        caretVisible: Bool = true
    ) -> (panelRectPt: CGRect, inputRectPt: CGRect)? {
        guard let entry = overlays.entry(id: overlayID) else { return nil }
        let p = entry.progress
        let rowH: CGFloat = 38
        let headerH: CGFloat = 48
        let bottomPad: CGFloat = 14
        let hMargin: CGFloat = viewportPt.width >= 288 ? 24 : 8
        let vMargin: CGFloat = min(12, max(0, floor(viewportPt.height * 0.08)))
        let w: CGFloat = min(520, max(0, viewportPt.width - hMargin * 2))
        let maxPanelH: CGFloat = max(0, viewportPt.height - vMargin * 2)
        let availRowsH: CGFloat = max(0, maxPanelH - headerH - bottomPad)
        let maxFitRows: Int = Int(floor(availRowsH / rowH))
        let slice: (items: [Option], startIndex: Int, totalCount: Int) = maxFitRows > 0 ? behavior.visibleSlice(maxRows: maxFitRows) : ([], 0, 0)
        let desiredH: CGFloat = maxFitRows > 0
            ? headerH + CGFloat(max(1, slice.items.count)) * rowH + bottomPad
            : headerH + bottomPad
        let h: CGFloat = min(maxPanelH, desiredH)
        let topY: CGFloat = max(vMargin, min(round(viewportPt.height * 0.16), viewportPt.height - vMargin - h))
        let rect = CGRect(x: round((viewportPt.width - w) * 0.5), y: topY, width: w, height: h)
        let effectiveHeaderH = min(headerH, rect.height)
        let inputRect = CGRect(x: rect.minX + 40, y: rect.minY + 8, width: max(0, rect.width - 56), height: max(0, effectiveHeaderH - 16))
        overlays.updateContentRect(id: overlayID, rectPt: rect)

        ctx.withLayer(.overlay) {
            ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: SIMD4(0, 0, 0, 0.28 * p))
            ctx.addSoftShadow(rect, radiusPt: 18, sigmaPt: 26, offsetYPt: 14, color: SIMD4(0, 0, 0, 0.42 * p), occluderOpaque: true)
            ctx.addLiquidGlass(rect, radiusPt: 18, opacity: p)
            let gPrim = ctx.glassInk(.primary)
            let gSec = ctx.glassInk(.secondary)
            ctx.withOpacity(p) {
                ctx.drawSymbol("magnifyingglass", centerXPt: Float(rect.minX + 24), centerYPt: Float(rect.minY + effectiveHeaderH * 0.5), pointSize: 14, role: .medium, ink: gSec)
                let fontSize: CGFloat = 15
                let lh = ctx.lineHeightPt(role: .regular, sizePt: fontSize, multiplier: 1.2)
                let textY = ctx.centeredTextOriginY(centerYPt: inputRect.midY, role: .regular, sizePt: fontSize, applyTextScale: true)
                if inputRect.width > 8 && inputRect.height > 8 {
                    if behavior.query.isEmpty {
                        ctx.drawText(placeholder, xPt: Float(inputRect.minX), yPt: textY, role: .regular, sizePt: fontSize, ink: gSec, maxWidthPt: inputRect.width, clipPt: inputRect, applyTextScale: true)
                    } else {
                        ctx.drawText(behavior.query, xPt: Float(inputRect.minX), yPt: textY, role: .regular, sizePt: fontSize, ink: gPrim, clipPt: inputRect, applyTextScale: true)
                        if let marked = behavior.editor.markedRangeUTF16, !marked.isEmpty {
                            let scaled = CGFloat(ctx.scaledPt(Float(fontSize)))
                            let x0 = ctx.atlas.xOffset(in: behavior.query, utf16Index: marked.lowerBound, role: .regular, sizePt: scaled)
                            let x1 = ctx.atlas.xOffset(in: behavior.query, utf16Index: marked.upperBound, role: .regular, sizePt: scaled)
                            ctx.addRect(CGRect(x: inputRect.minX + x0, y: CGFloat(textY + lh - 1.5), width: max(2, x1 - x0), height: 1.5), fill: ctx.palette.accent, clipPt: inputRect)
                        }
                    }
                    if caretVisible && behavior.editor.selectionUTF16.isEmpty {
                        let scaled = CGFloat(ctx.scaledPt(Float(fontSize)))
                        let cx = ctx.atlas.xOffset(in: behavior.query, utf16Index: behavior.editor.caretUTF16, role: .regular, sizePt: scaled)
                        ctx.addRect(CGRect(x: inputRect.minX + cx, y: CGFloat(textY), width: 1.5, height: CGFloat(lh)), radiusPt: 0.75, fill: ctx.palette.accent, clipPt: inputRect)
                    }
                }
                if rect.height > headerH + 1 {
                    ctx.addRect(CGRect(x: rect.minX + 12, y: rect.minY + headerH, width: max(0, rect.width - 24), height: 0.75), fill: ctx.palette.border)
                }

                if maxFitRows > 0 {
                    if slice.items.isEmpty {
                        if rect.minY + headerH + 28 <= rect.maxY {
                            ctx.drawText("No matching items", xPt: Float(rect.minX + 18), yPt: Float(rect.minY + headerH + 14), role: .regular, sizePt: 13, ink: gSec, clipPt: rect)
                        }
                    } else {
                        for (localIdx, opt) in slice.items.enumerated() {
                            let globalIdx = slice.startIndex + localIdx
                            let rowR = CGRect(x: rect.minX + 8, y: rect.minY + headerH + 6 + CGFloat(localIdx) * rowH, width: max(0, rect.width - 16), height: rowH - 2)
                            guard rowR.width > 0 && rowR.maxY <= rect.maxY else { break }
                            let hitID = "\(overlayID).\(opt.id)"
                            let active = (globalIdx == behavior.highlightedIndex) || (hoveredID == hitID)
                            if active {
                                ctx.addRect(rowR, radiusPt: 10, fill: ctx.palette.accentSoft)
                            }
                            ctx.drawSymbol(opt.symbol, centerXPt: Float(rowR.minX + 20), centerYPt: Float(rowR.midY), pointSize: 13.5, role: .medium, ink: active ? ctx.ink(.accent) : gSec)
                            let rowTitleY = ctx.centeredTextOriginY(centerYPt: rowR.midY, role: .medium, sizePt: 13.5, applyTextScale: false)
                            ctx.drawText(opt.title, xPt: Float(rowR.minX + 38), yPt: rowTitleY, role: .medium, sizePt: 13.5, ink: gPrim, maxWidthPt: max(20, rowR.width - 54), clipPt: rowR, applyTextScale: false)
                            if !opt.shortcut.isEmpty && rowR.width > 120 {
                                let sw = ctx.measureWidth(opt.shortcut, role: .mono, sizePt: 11.5, applyTextScale: true)
                                let shortY = ctx.centeredTextOriginY(centerYPt: rowR.midY, role: .mono, sizePt: 11.5, applyTextScale: true)
                                ctx.drawText(opt.shortcut, xPt: Float(rowR.maxX - sw - 12), yPt: shortY, role: .mono, sizePt: 11.5, ink: gSec, clipPt: rowR, applyTextScale: true)
                            }
                            if !entry.isDismissing {
                                ctx.registerHit(HitRegion(
                                    id: hitID,
                                    rectPt: rowR,
                                    zOrder: entry.baseZOrder + 20,
                                    role: .menuItem,
                                    label: opt.title,
                                    groupID: overlayID,
                                    isSelected: globalIdx == behavior.highlightedIndex,
                                    cursor: .pointingHand,
                                    focusGroupID: overlayID
                                ))
                            }
                        }
                    }
                }
            }
        }
        return (rect, inputRect)
    }
}
