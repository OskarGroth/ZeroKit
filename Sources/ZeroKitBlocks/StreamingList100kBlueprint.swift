import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUI
import simd

/// Copy-and-own Blueprint 6: 100,000-Row Virtualized Streaming List (~125 LOC).
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy this file into your app and customize freely.
/// Demonstrates:
/// - `VirtualListLayout` O(log N) prefix-sum binary search across 100,000 variable-height rows
/// - Apple-calibrated `ScrollAxisState` rubber-band bounce + top scroll-edge glass pocket
/// - Zero cell recycling, zero `NSView`/`UIView` allocations, O(visible) GPU instances per frame
public final class StreamingList100kBlueprint {
    public struct Row: Sendable {
        public let id: Int
        public let title: String
        public let subtitle: String
        public let heightPt: Float
        public var flagged: Bool

        public init(id: Int, title: String, subtitle: String, heightPt: Float, flagged: Bool = false) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.heightPt = heightPt
            self.flagged = flagged
        }
    }

    public private(set) var rows: [Row] = []
    public var scroll = ScrollAxisState()
    public var selectedRowID: Int? = nil
    private var listLayout = VirtualListLayout()

    public init(count: Int = 100_000) {
        rows.reserveCapacity(count)
        let heights: [Float] = [52, 64, 56, 72]
        for i in 0..<max(0, count) {
            rows.append(Row(
                id: i,
                title: "Event Stream Entry #\(i + 1)",
                subtitle: "Zero-copy virtualized row · O(log N) binary-searched viewport culling",
                heightPt: heights[i % heights.count],
                flagged: (i % 19 == 0)
            ))
        }
        listLayout.rebuild(heights: rows.map(\.heightPt), spacing: 6)
    }

    /// Appends a live streaming row in O(1) time without rebuilding the prefix-sum table or disturbing scroll position.
    public func appendLiveRow(title: String, subtitle: String) {
        let nextID = rows.count
        rows.append(Row(id: nextID, title: title, subtitle: subtitle, heightPt: 58))
        listLayout.append(height: 58)
    }

    @discardableResult
    public func step(dt: Float) -> Bool {
        scroll.step(dt: dt)
    }

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        topHeaderHeightPt: CGFloat = 52,
        hoveredID: String?,
        focusedID: String?
    ) {
        let vpH = Float(max(1, boundsPt.height))
        scroll.viewportExtent = vpH
        scroll.contentExtent = listLayout.totalHeight + Float(topHeaderHeightPt) + 24

        let scrollY = scroll.offset
        ctx.configureTopScrollEdgeEffect(scrollOffsetY: CGFloat(scrollY), barHeightPt: topHeaderHeightPt)

        let visible = listLayout.visibleRange(
            scrollOffsetY: scrollY - Float(topHeaderHeightPt),
            viewportHeight: vpH,
            overscan: 140
        )

        for idx in visible {
            let row = rows[idx]
            let y = boundsPt.minY + topHeaderHeightPt + 8 + CGFloat(listLayout.topY(for: idx) - scrollY)
            let r = CGRect(x: boundsPt.minX + 16, y: y, width: max(40, boundsPt.width - 32), height: CGFloat(row.heightPt))
            guard r.maxY >= boundsPt.minY && r.minY <= boundsPt.maxY else { continue }

            let hitID = "stream_row.\(row.id)"
            let isSel = (selectedRowID == row.id)
            let isHov = (hoveredID == hitID)
            let isFoc = (focusedID == hitID)

            let fill = isSel ? ctx.palette.accentSoft : (isHov ? ctx.palette.surfaceElevated : ctx.palette.surface)
            let border = isFoc ? ctx.palette.accent : (isSel ? ctx.palette.accent : ctx.palette.border)
            ctx.addRect(r, radiusPt: 11, fill: fill, border: border, borderWidthPt: isFoc ? 2.0 : 0.75, clipPt: boundsPt)

            ctx.drawText(row.title, xPt: Float(r.minX + 14), yPt: Float(r.minY + 10), role: .semibold, sizePt: 13.5, color: ctx.palette.textPrimary, clipPt: boundsPt)
            ctx.drawText(row.subtitle, xPt: Float(r.minX + 14), yPt: Float(r.minY + 30), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: max(40, r.width - 64), clipPt: boundsPt)

            if row.flagged {
                ctx.drawSymbol("flag.fill", centerXPt: Float(r.maxX - 22), centerYPt: Float(r.midY), pointSize: 12, role: .semibold, color: ctx.palette.warn, clipPt: boundsPt)
            }

            ctx.registerHit(HitRegion(
                id: hitID,
                rectPt: r,
                clipRectPt: boundsPt,
                zOrder: 30,
                role: .row,
                label: row.title,
                value: row.flagged ? "Flagged" : nil,
                isSelected: isSel,
                isFocused: isFoc,
                cursor: .pointingHand
            ))
        }
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        guard id.hasPrefix("stream_row."), let idx = Int(id.dropFirst("stream_row.".count)), rows.indices.contains(idx) else {
            return false
        }
        selectedRowID = idx
        rows[idx].flagged.toggle()
        return true
    }
}
