import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #7: Multi-Select & Lasso/Marquee Grid.
///
/// Demonstrates `SelectionModel<String>` + `FlexLayout.computeAutoGrid` + GPU marquee glass selection box:
/// - Click, `⌘`-click toggle, `⇧`-click contiguous range, `⇧⌘`-click union range
/// - Drag on background to draw a live Liquid Glass / accent marquee lasso (supports plain, `⇧` union, `⌘` toggle)
/// - Full 2D arrow-key traversal (`←/→/↑/↓` + `⇧`-Arrow range extension) & `⌘A` Select All / `⎋` Clear
public final class MarqueeSelectableGridBlueprint {
    public struct Tile: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String
        public let accent: SIMD4<Float>

        public init(id: String, title: String, subtitle: String, accent: SIMD4<Float>) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.accent = accent
        }
    }

    public var tiles: [Tile]
    public var selection = SelectionModel<String>()
    public private(set) var lastColumns: Int = 4
    public private(set) var lastItemFrames: [(id: String, rectPt: CGRect)] = []
    public private(set) var lastGridRectPt: CGRect = .zero

    public init(tiles: [Tile] = MarqueeSelectableGridBlueprint.sampleTiles()) {
        self.tiles = tiles
    }

    public static func sampleTiles() -> [Tile] {
        let colors: [SIMD4<Float>] = [
            SIMD4(0.18, 0.56, 0.98, 1),
            SIMD4(0.24, 0.80, 0.62, 1),
            SIMD4(0.95, 0.42, 0.64, 1),
            SIMD4(0.96, 0.68, 0.22, 1),
            SIMD4(0.62, 0.46, 0.98, 1),
            SIMD4(0.18, 0.78, 0.88, 1)
        ]
        return (0..<16).map { i in
            Tile(
                id: "tile_\(i)",
                title: "Asset \(String(format: "%02d", i + 1))",
                subtitle: i % 2 == 0 ? "Display P3 · HDR" : "120 Hz · Metal",
                accent: colors[i % colors.count]
            )
        }
    }

    public var orderedIDs: [String] { tiles.map(\.id) }

    /// Handles pointer-down inside the grid: clicks on a tile update selection with `⌘`/`⇧` rules;
    /// drags starting on empty grid space begin a live marquee lasso!
    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint, modifiers: KeyModifiers = []) -> Bool {
        guard lastGridRectPt.contains(pointPt) else { return false }
        if let hit = lastItemFrames.first(where: { $0.rectPt.contains(pointPt) }) {
            selection.handleClick(id: hit.id, orderedIDs: orderedIDs, modifiers: modifiers)
            return true
        }
        selection.beginMarquee(at: pointPt, modifiers: modifiers)
        return true
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        guard selection.isMarqueeActive else { return }
        let clamped = CGPoint(
            x: max(lastGridRectPt.minX, min(lastGridRectPt.maxX, pointPt.x)),
            y: max(lastGridRectPt.minY, min(lastGridRectPt.maxY, pointPt.y))
        )
        selection.updateMarquee(to: clamped, itemFrames: lastItemFrames)
    }

    public func handlePointerUp() {
        selection.endMarquee()
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        if KeyChord.cmd("a").matches(event) {
            selection.selectAll(orderedIDs: orderedIDs)
            return true
        }
        if KeyChord.escape.matches(event) {
            if selection.isMarqueeActive {
                selection.cancelMarquee()
                return true
            }
            guard !selection.isEmpty else { return false }
            selection.clearSelection()
            return true
        }
        if KeyChord.leftArrow.matches(event) {
            return selection.moveFocus(.left, orderedIDs: orderedIDs, columns: lastColumns, extendSelection: false) != nil
        }
        if KeyChord(trigger: .keyCode(123), modifiers: [.shift]).matches(event) {
            return selection.moveFocus(.left, orderedIDs: orderedIDs, columns: lastColumns, extendSelection: true) != nil
        }
        if KeyChord.rightArrow.matches(event) {
            return selection.moveFocus(.right, orderedIDs: orderedIDs, columns: lastColumns, extendSelection: false) != nil
        }
        if KeyChord(trigger: .keyCode(124), modifiers: [.shift]).matches(event) {
            return selection.moveFocus(.right, orderedIDs: orderedIDs, columns: lastColumns, extendSelection: true) != nil
        }
        if KeyChord.upArrow.matches(event) {
            return selection.moveFocus(.up, orderedIDs: orderedIDs, columns: lastColumns, extendSelection: false) != nil
        }
        if KeyChord(trigger: .keyCode(126), modifiers: [.shift]).matches(event) {
            return selection.moveFocus(.up, orderedIDs: orderedIDs, columns: lastColumns, extendSelection: true) != nil
        }
        if KeyChord.downArrow.matches(event) {
            return selection.moveFocus(.down, orderedIDs: orderedIDs, columns: lastColumns, extendSelection: false) != nil
        }
        if KeyChord(trigger: .keyCode(125), modifiers: [.shift]).matches(event) {
            return selection.moveFocus(.down, orderedIDs: orderedIDs, columns: lastColumns, extendSelection: true) != nil
        }
        return false
    }

    public func draw(into ctx: RenderContext, boundsPt: CGRect, hoveredID: String?) {
        lastGridRectPt = boundsPt
        let pad: CGFloat = 14
        let inner = boundsPt.insetBy(dx: pad, dy: pad)
        guard inner.width > 40, inner.height > 40 else { return }

        let grid = FlexLayout.computeAutoGrid(
            itemCount: tiles.count,
            minColumnWidth: 132,
            maxColumns: 6,
            gapX: 12,
            gapY: 12,
            aspectRatio: 1.32,
            in: inner
        )
        lastColumns = max(1, grid.columns)
        var frames: [(id: String, rectPt: CGRect)] = []
        frames.reserveCapacity(tiles.count)

        for (idx, tile) in tiles.enumerated() where idx < grid.rects.count {
            let rect = grid.rects[idx]
            let visibleRect = rect.intersection(boundsPt)
            if !visibleRect.isEmpty {
                frames.append((tile.id, visibleRect))
            }
            let isSel = selection.isSelected(tile.id)
            let isFocus = selection.focusID == tile.id
            let isHover = hoveredID == tile.id

            let fill = isSel
                ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, ctx.palette.isLight ? 0.16 : 0.24)
                : (isHover ? ctx.palette.surfaceElevated : ctx.palette.surface)
            let border = isSel ? ctx.palette.accent : (isFocus ? ctx.palette.borderStrong : ctx.palette.border)
            let bw: Float = isSel ? 2.0 : (isHover ? 1.0 : 0.5)

            ctx.addRect(rect, radiusPt: 12, fill: fill, border: border, borderWidthPt: bw, clipPt: boundsPt, layer: .baseChrome)
            let swatch = CGRect(x: rect.minX + 10, y: rect.minY + 10, width: max(12, rect.width - 20), height: max(18, rect.height - 54))
            ctx.addRect(swatch, radiusPt: 8, fill: tile.accent, fillBottom: SIMD4(tile.accent.x * 0.55, tile.accent.y * 0.55, tile.accent.z * 0.72, 1.0), clipPt: boundsPt, layer: .baseChrome)
            ctx.drawText(tile.title, xPt: Float(rect.minX + 10), yPt: Float(swatch.maxY + 8), role: .semibold, sizePt: 12.5, color: ctx.palette.textPrimary, maxWidthPt: rect.width - 20, clipPt: boundsPt, layer: .baseChrome)
            ctx.drawText(tile.subtitle, xPt: Float(rect.minX + 10), yPt: Float(swatch.maxY + 25), role: .regular, sizePt: 10.5, color: ctx.palette.textSecondary, maxWidthPt: rect.width - 20, clipPt: boundsPt, layer: .baseChrome)

            if isSel {
                let badge = CGRect(x: rect.maxX - 24, y: rect.minY + 14, width: 16, height: 16)
                ctx.addRect(badge, radiusPt: 8, fill: ctx.palette.accent, clipPt: boundsPt, layer: .baseChrome)
                let checkInk = Theme.filledForeground(on: ctx.palette.accent, increaseContrast: ctx.increaseContrast)
                ctx.drawSymbol("checkmark", centerXPt: Float(badge.midX), centerYPt: Float(badge.midY), pointSize: 9, role: .bold, color: checkInk, clipPt: boundsPt, layer: .baseChrome)
            }
            ctx.registerHit(HitRegion(id: tile.id, rectPt: rect, clipRectPt: boundsPt, zOrder: 20, role: .button, label: tile.title, value: isSel ? "selected" : "", isSelected: isSel))
        }
        lastItemFrames = frames

        // Live GPU marquee lasso overlay
        if let mRect = selection.marqueeRectPt, mRect.width > 1 || mRect.height > 1 {
            let ac = ctx.palette.accent
            ctx.addRect(
                mRect,
                radiusPt: 4,
                fill: SIMD4(ac.x, ac.y, ac.z, 0.16),
                border: SIMD4(ac.x, ac.y, ac.z, 0.88),
                borderWidthPt: 1.25,
                clipPt: boundsPt,
                layer: .overlay
            )
        }
    }
}
