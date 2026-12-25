import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #14: Drag-and-Drop Multi-Column Kanban Board.
///
/// Built purely from `ZeroKitCore` (zero AppKit/UIKit/SwiftUI):
/// - Multi-column task board (`Backlog`, `In Progress`, `Review`, `Shipped`) with independent column vertical scroll + board horizontal scroll
/// - Direct GPU drag-and-drop across columns with live insertion drop-slot indicator and lifted floating card with drop shadow
/// - Coalesced `ZeroKitUndoStack<BoardState>` (`⌘Z` / `⇧⌘Z`) + `ZeroKitShortcutRouter`
/// - Respects `ctx.theme`, `ctx.themeRadius(_:)`, and `ZeroKitTheme.accessibleForeground(on:)`
public final class KanbanBoardBlueprint {
    public enum Priority: String, CaseIterable, Equatable, Sendable {
        case low = "Low"
        case medium = "Med"
        case high = "High"
        case urgent = "Urgent"
    }

    public struct Card: Equatable, Sendable {
        public let id: String
        public var title: String
        public var tag: String
        public var priority: Priority

        public init(id: String, title: String, tag: String, priority: Priority) {
            self.id = id
            self.title = title
            self.tag = tag
            self.priority = priority
        }
    }

    public struct Column: Equatable, Sendable {
        public let id: String
        public var title: String
        public var cards: [Card]

        public init(id: String, title: String, cards: [Card]) {
            self.id = id
            self.title = title
            self.cards = cards
        }
    }

    public struct BoardState: Equatable, Sendable {
        public var columns: [Column]

        public init(columns: [Column]) {
            self.columns = columns
        }
    }

    public var history: ZeroKitUndoStack<BoardState>
    public let shortcuts = ZeroKitShortcutRouter()
    public var scrollX = ScrollAxisState()
    public var columnScrollY: [String: ScrollAxisState] = [:]
    public var selectedCardID: String? = nil

    public private(set) var draggingCardID: String? = nil
    public private(set) var dragPointerPt: CGPoint = .zero
    public private(set) var dropTargetColumnID: String? = nil
    public private(set) var dropTargetIndex: Int = 0

    private var dragGrabOffsetPt: CGPoint = .zero
    private var dragOriginColumnID: String? = nil
    private var dragCardSnapshot: Card? = nil
    private var cardRects: [String: (colID: String, index: Int, rect: CGRect)] = [:]
    private var columnBodyRects: [String: CGRect] = [:]
    private var activeScrollColumnID: String? = nil
    private var nextCardCounter: Int = 100
    private var usedCardIDs: Set<String> = []

    public var state: BoardState { history.current }

    public init(initialState: BoardState? = nil) {
        let sanitized = Self.sanitizeBoard(initialState ?? Self.sampleBoard())
        self.history = ZeroKitUndoStack(initial: sanitized)
        for col in sanitized.columns {
            columnScrollY[col.id] = ScrollAxisState()
            for card in col.cards {
                usedCardIDs.insert(card.id)
            }
        }
        registerDefaultShortcuts()
    }

    private static func sanitizeBoard(_ raw: BoardState) -> BoardState {
        var seenCols = Set<String>()
        var seenCards = Set<String>()
        var cleanCols: [Column] = []
        for col in raw.columns {
            guard !col.id.isEmpty, seenCols.insert(col.id).inserted else { continue }
            var cleanCards: [Card] = []
            for card in col.cards {
                guard !card.id.isEmpty, seenCards.insert(card.id).inserted else { continue }
                cleanCards.append(card)
            }
            cleanCols.append(Column(id: col.id, title: col.title, cards: cleanCards))
        }
        return BoardState(columns: cleanCols)
    }

    public static func sampleBoard() -> BoardState {
        BoardState(columns: [
            Column(id: "backlog", title: "Backlog", cards: [
                Card(id: "kb_1", title: "HDR tone-map calibration for XDR", tag: "Metal", priority: .medium),
                Card(id: "kb_2", title: "Offline blueprint registry JSON schema", tag: "CLI", priority: .low),
                Card(id: "kb_3", title: "Custom VoiceOver rotor grouping", tag: "AX", priority: .medium)
            ]),
            Column(id: "progress", title: "In Progress", cards: [
                Card(id: "kb_4", title: "ZeroKitTheme design token presets", tag: "Design", priority: .high),
                Card(id: "kb_5", title: "100k-row virtualized data table", tag: "Layout", priority: .urgent)
            ]),
            Column(id: "review", title: "Review", cards: [
                Card(id: "kb_6", title: "Kanban cross-column drag preview", tag: "Physics", priority: .high)
            ]),
            Column(id: "shipped", title: "Shipped", cards: [
                Card(id: "kb_7", title: "O(log L) UTF-16 piece-table buffer", tag: "Text", priority: .high),
                Card(id: "kb_8", title: "tldraw-style infinite canvas + GPU wave", tag: "Canvas", priority: .urgent)
            ])
        ])
    }

    private func registerDefaultShortcuts() {
        shortcuts.register(id: "kanban.undo", title: "Undo Board Move", category: "Board", chord: .cmd("z")) { [weak self] in
            _ = self?.undo()
        }
        shortcuts.register(id: "kanban.redo", title: "Redo Board Move", category: "Board", chord: .cmdShift("z")) { [weak self] in
            _ = self?.redo()
        }
    }

    @discardableResult
    public func undo() -> Bool {
        cancelDrag()
        return history.undo() != nil
    }

    @discardableResult
    public func redo() -> Bool {
        cancelDrag()
        return history.redo() != nil
    }

    public func addCard(toColumnID colID: String, title: String? = nil, tag: String = "Feature", priority: Priority = .medium) {
        cancelDrag()
        var next = history.current
        guard let idx = next.columns.firstIndex(where: { $0.id == colID }) else { return }
        // Guarantee globally unique card ID across restored boards & undo/redo history
        for col in next.columns {
            for c in col.cards { usedCardIDs.insert(c.id) }
        }
        var cid = ""
        repeat {
            nextCardCounter += 1
            cid = "kb_\(nextCardCounter)"
        } while usedCardIDs.contains(cid)
        usedCardIDs.insert(cid)
        let card = Card(id: cid, title: title ?? "New Metal Task #\(nextCardCounter)", tag: tag, priority: priority)
        next.columns[idx].cards.insert(card, at: 0)
        history.record(next, label: "Add Card")
        selectedCardID = cid
    }

    @discardableResult
    public func moveCard(id cardID: String, toColumnID targetColID: String, atIndex rawTargetIndex: Int) -> Bool {
        var next = history.current
        guard let srcColIdx = next.columns.firstIndex(where: { $0.cards.contains(where: { $0.id == cardID }) }),
              let srcCardIdx = next.columns[srcColIdx].cards.firstIndex(where: { $0.id == cardID }),
              let dstColIdx = next.columns.firstIndex(where: { $0.id == targetColID }) else {
            return false
        }
        let card = next.columns[srcColIdx].cards.remove(at: srcCardIdx)
        var adjustedIndex = max(0, rawTargetIndex)
        if srcColIdx == dstColIdx && srcCardIdx < adjustedIndex {
            adjustedIndex -= 1
        }
        adjustedIndex = max(0, min(next.columns[dstColIdx].cards.count, adjustedIndex))
        next.columns[dstColIdx].cards.insert(card, at: adjustedIndex)
        if next == history.current { return false }
        history.record(next, label: "Move Card")
        return true
    }

    @discardableResult
    public func step(dt: Float) -> Bool {
        var animating = scrollX.step(dt: dt)
        for key in columnScrollY.keys {
            if var s = columnScrollY[key] {
                if s.step(dt: dt) { animating = true }
                columnScrollY[key] = s
            }
        }
        return animating
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        if id.hasPrefix("kb_add_") {
            let colID = String(id.dropFirst("kb_add_".count))
            addCard(toColumnID: colID)
            return true
        }
        if id.hasPrefix("kb_card_") {
            selectedCardID = String(id.dropFirst("kb_card_".count))
            return true
        }
        return false
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        shortcuts.dispatch(event, activeScopes: ["global"]) != nil
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        for (cardID, info) in cardRects where info.rect.contains(pointPt) {
            selectedCardID = cardID
            draggingCardID = cardID
            dragOriginColumnID = info.colID
            dragPointerPt = pointPt
            dragGrabOffsetPt = CGPoint(x: pointPt.x - info.rect.minX, y: pointPt.y - info.rect.minY)
            if let col = state.columns.first(where: { $0.id == info.colID }),
               let card = col.cards.first(where: { $0.id == cardID }) {
                dragCardSnapshot = card
            }
            updateDropTarget(for: pointPt)
            return true
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        guard draggingCardID != nil else { return }
        dragPointerPt = pointPt
        updateDropTarget(for: pointPt)
    }

    public func handlePointerUp() {
        guard let cid = draggingCardID else { return }
        updateDropTarget(for: dragPointerPt)
        if let targetCol = dropTargetColumnID {
            _ = moveCard(id: cid, toColumnID: targetCol, atIndex: dropTargetIndex)
        }
        cancelDrag()
    }

    public func cancelDrag() {
        draggingCardID = nil
        dragOriginColumnID = nil
        dragCardSnapshot = nil
        dropTargetColumnID = nil
        dropTargetIndex = 0
    }

    /// Resolves and latches the active scroll column for a trackpad gesture so bounce recovery never strands an overscrolled column.
    public func targetScrollColumnID(at pointPt: CGPoint?, isGestureStart: Bool, isGestureEnd: Bool) -> String? {
        if isGestureStart || activeScrollColumnID == nil {
            if let pt = pointPt {
                for (cid, rect) in columnBodyRects where rect.contains(pt) {
                    activeScrollColumnID = cid
                    break
                }
            }
            if activeScrollColumnID == nil {
                activeScrollColumnID = state.columns.first?.id
            }
        }
        let resolved = activeScrollColumnID
        if isGestureEnd {
            activeScrollColumnID = nil
        }
        return resolved
    }

    /// Applies phase-accurate vertical scrolling to the column under `pointPt` (or the latched gesture column).
    public func handleVerticalScroll(
        at pointPt: CGPoint?,
        deltaY: Float,
        isTouchMayBegin: Bool = false,
        isTouchActive: Bool = false,
        isTouchEnded: Bool = false,
        isMomentum: Bool = false,
        isMomentumEnded: Bool = false,
        isDiscrete: Bool = true,
        now: CFAbsoluteTime = 0
    ) {
        let isStart = isTouchMayBegin || (isTouchActive && activeScrollColumnID == nil) || isDiscrete
        let isEnd = isTouchEnded || isMomentumEnded || isDiscrete
        guard let cid = targetScrollColumnID(at: pointPt, isGestureStart: isStart, isGestureEnd: isEnd) else { return }
        var axis = columnScrollY[cid] ?? ScrollAxisState()
        axis.applyScrollInput(
            delta: deltaY,
            isTouchActive: isTouchActive,
            isTouchEnded: isTouchEnded,
            isMomentum: isMomentum,
            isMomentumEnded: isMomentumEnded,
            isDiscrete: isDiscrete,
            isTouchMayBegin: isTouchMayBegin,
            allowBounce: true,
            now: now
        )
        columnScrollY[cid] = axis
        if draggingCardID != nil {
            updateDropTarget(for: dragPointerPt)
        }
    }

    private func updateDropTarget(for pointPt: CGPoint) {
        // Pick column whose body rect contains pointPt.x (or nearest column horizontally)
        var bestColID: String? = nil
        var bestDist: CGFloat = .greatestFiniteMagnitude
        for col in state.columns {
            guard let body = columnBodyRects[col.id] else { continue }
            if pointPt.x >= body.minX && pointPt.x <= body.maxX {
                bestColID = col.id
                break
            }
            let dist = min(abs(pointPt.x - body.minX), abs(pointPt.x - body.maxX))
            if dist < bestDist {
                bestDist = dist
                bestColID = col.id
            }
        }
        guard let colID = bestColID, let col = state.columns.first(where: { $0.id == colID }) else { return }
        dropTargetColumnID = colID

        // Compute insertion index from each card's vertical midpoint so dropping over the lower half inserts AFTER it.
        let body = columnBodyRects[colID] ?? .zero
        let scrollOffset = CGFloat(columnScrollY[colID]?.offset ?? 0)
        let cardH: CGFloat = 84
        let cardGap: CGFloat = 10
        let pitch = cardH + cardGap
        let relY = pointPt.y - body.minY + scrollOffset
        var idx = 0
        for i in 0..<col.cards.count {
            let midY = CGFloat(i) * pitch + cardH * 0.5
            if relY >= midY {
                idx = i + 1
            } else {
                break
            }
        }
        dropTargetIndex = max(0, min(col.cards.count, idx))
    }

    private func priorityColor(_ p: Priority, pal: ZeroKitPalette) -> SIMD4<Float> {
        switch p {
        case .urgent: return pal.danger
        case .high:   return pal.warn
        case .medium: return pal.accent
        case .low:    return pal.good
        }
    }

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String? = nil,
        focusedID: String? = nil
    ) {
        let pal = ctx.palette
        ctx.addRect(boundsPt, radiusPt: ctx.themeRadius(14), fill: pal.canvasBg, border: pal.border, borderWidthPt: 0.75, layer: .baseChrome)
        ctx.registerScrollZone(id: "kanban_board_h", rectPt: boundsPt, isHorizontal: true)

        cardRects.removeAll(keepingCapacity: true)
        columnBodyRects.removeAll(keepingCapacity: true)

        let colGap: CGFloat = 14
        let pad: CGFloat = 14
        let colCount = max(1, state.columns.count)
        let colW = max(236, min(300, (boundsPt.width - pad * 2 - colGap * CGFloat(colCount - 1)) / CGFloat(colCount)))
        let totalBoardW = pad * 2 + CGFloat(colCount) * colW + CGFloat(colCount - 1) * colGap
        scrollX.updateExtents(content: Float(totalBoardW), viewport: Float(max(1, boundsPt.width)))

        let cardH: CGFloat = 84
        let cardGap: CGFloat = 10

        for (ci, col) in state.columns.enumerated() {
            let x = boundsPt.minX + pad + CGFloat(ci) * (colW + colGap) - CGFloat(scrollX.offset)
            let colRect = CGRect(x: x, y: boundsPt.minY + pad, width: colW, height: max(80, boundsPt.height - pad * 2))
            guard colRect.maxX > boundsPt.minX && colRect.minX < boundsPt.maxX else { continue }

            let colClip = colRect.intersection(boundsPt)
            ctx.addRect(colRect, radiusPt: ctx.themeRadius(14), fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.75, clipPt: boundsPt, layer: .baseChrome)

            // Column Header (40pt)
            let headerR = CGRect(x: colRect.minX, y: colRect.minY, width: colRect.width, height: 40)
            ctx.drawText("\(col.title) (\(col.cards.count))", xPt: Float(headerR.minX + 12), yPt: Float(headerR.minY + 12), role: .semibold, sizePt: 13, color: pal.textPrimary, maxWidthPt: max(40, headerR.width - 52), clipPt: colClip, layer: .baseChrome)

            let addBtn = CGRect(x: headerR.maxX - 32, y: headerR.minY + 8, width: 24, height: 24)
            let addID = "kb_add_\(col.id)"
            let addVis = addBtn.intersection(colClip)
            if addVis.width >= 10 && addVis.height >= 10 {
                ctx.addRect(addBtn, radiusPt: ctx.themeRadius(7), fill: hoveredID == addID ? pal.surfaceElevated : pal.surface, border: pal.border, borderWidthPt: 0.5, clipPt: colClip, layer: .baseChrome)
                ctx.drawSymbol("plus", centerXPt: Float(addBtn.midX), centerYPt: Float(addBtn.midY), pointSize: 11, role: .semibold, color: pal.textSecondary, layer: .baseChrome)
                ctx.registerHit(HitRegion(id: addID, rectPt: addVis, clipRectPt: colClip, zOrder: 50, role: .button, label: "Add card to \(col.title)", isFocused: focusedID == addID, cursor: .pointingHand))
            }

            // Column Cards Body
            let bodyRect = CGRect(x: colRect.minX + 8, y: headerR.maxY + 2, width: max(20, colRect.width - 16), height: max(10, colRect.maxY - headerR.maxY - 10))
            let bodyClip = bodyRect.intersection(boundsPt)
            columnBodyRects[col.id] = bodyClip

            var axis = columnScrollY[col.id] ?? ScrollAxisState()
            let contentH = Float(CGFloat(col.cards.count) * (cardH + cardGap) + 24)
            axis.updateExtents(content: contentH, viewport: Float(max(1, bodyRect.height)))
            columnScrollY[col.id] = axis

            var y = bodyRect.minY - CGFloat(axis.offset)
            let isDropCol = (draggingCardID != nil && dropTargetColumnID == col.id)

            for (idx, card) in col.cards.enumerated() {
                if isDropCol && dropTargetIndex == idx {
                    let slot = CGRect(x: bodyRect.minX + 2, y: y, width: max(12, bodyRect.width - 4), height: 4)
                    ctx.addRect(slot, radiusPt: 2, fill: pal.accent, clipPt: bodyClip, layer: .baseChrome)
                    y += 10
                }

                let cr = CGRect(x: bodyRect.minX, y: y, width: bodyRect.width, height: cardH)
                y += cardH + cardGap
                guard cr.maxY > bodyClip.minY && cr.minY < bodyClip.maxY else { continue }

                let isDraggingThis = (draggingCardID == card.id)
                let hid = "kb_card_\(card.id)"
                let isSel = (selectedCardID == card.id)
                let isHov = (hoveredID == hid)
                let isFoc = (focusedID == hid)

                if isDraggingThis {
                    ctx.addRect(cr, radiusPt: ctx.themeRadius(11), fill: pal.accentSoft, border: pal.accent, borderWidthPt: 1.0, clipPt: bodyClip, layer: .baseChrome)
                } else {
                    let fill = isHov ? pal.surfaceElevated : pal.surface
                    let border = isFoc || isSel ? pal.accent : pal.border
                    ctx.addRect(cr, radiusPt: ctx.themeRadius(11), fill: fill, border: border, borderWidthPt: (isFoc || isSel) ? 1.5 : 0.75, clipPt: bodyClip, layer: .baseChrome)
                    drawCardContents(card, in: cr, clipPt: bodyClip, ctx: ctx, layer: .baseChrome)
                }

                let vis = cr.intersection(bodyClip)
                if vis.width >= 10 && vis.height >= 10 {
                    cardRects[card.id] = (col.id, idx, vis)
                    ctx.registerHit(HitRegion(id: hid, rectPt: vis, clipRectPt: bodyClip, zOrder: 30, role: .button, label: card.title, value: "\(col.title) · \(card.priority.rawValue)", isSelected: isSel, isFocused: isFoc, cursor: .openHand))
                }
            }

            if isDropCol && dropTargetIndex >= col.cards.count {
                let slot = CGRect(x: bodyRect.minX + 2, y: y, width: max(12, bodyRect.width - 4), height: 4)
                ctx.addRect(slot, radiusPt: 2, fill: pal.accent, clipPt: bodyClip, layer: .baseChrome)
            }
        }

        // Floating Dragged Card Preview on .overlay
        if let snap = dragCardSnapshot, draggingCardID != nil {
            let floatW = max(180, colW - 16)
            let floatRect = CGRect(
                x: dragPointerPt.x - dragGrabOffsetPt.x,
                y: dragPointerPt.y - dragGrabOffsetPt.y,
                width: floatW,
                height: cardH
            )
            let r = ctx.themeRadius(12)
            ctx.addSoftShadow(floatRect, radiusPt: r, sigmaPt: 18, offsetYPt: 10, color: SIMD4(0, 0, 0, pal.isLight ? 0.22 : 0.48), layer: .overlay)
            ctx.addLiquidGlass(floatRect, radiusPt: r, border: pal.accent, borderWidthPt: 1.25, strength: ctx.themeGlassStrength(0.95), layer: .overlay)
            drawCardContents(snap, in: floatRect, clipPt: floatRect, ctx: ctx, layer: .overlay)
        }
    }

    private func drawCardContents(_ card: Card, in cr: CGRect, clipPt: CGRect, ctx: RenderContext, layer: RenderLayer) {
        let pal = ctx.palette
        ctx.drawText(card.title, xPt: Float(cr.minX + 11), yPt: Float(cr.minY + 10), role: .semibold, sizePt: 12.5, color: pal.textPrimary, maxWidthPt: max(20, cr.width - 22), clipPt: clipPt, layer: layer)

        // Tag pill
        let tagW = CGFloat(card.tag.count * 7 + 16)
        let tagR = CGRect(x: cr.minX + 11, y: cr.maxY - 28, width: tagW, height: 19)
        ctx.addRect(tagR, radiusPt: ctx.themeRadius(6), fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clipPt, layer: layer)
        ctx.drawText(card.tag, xPt: Float(tagR.minX + 7), yPt: Float(tagR.minY + 3), role: .medium, sizePt: 10.5, color: pal.textSecondary, clipPt: clipPt, layer: layer)

        // Priority badge
        let priColor = priorityColor(card.priority, pal: pal)
        let priW = CGFloat(card.priority.rawValue.count * 7 + 16)
        let priR = CGRect(x: cr.maxX - priW - 10, y: cr.maxY - 28, width: priW, height: 19)
        if priR.minX > tagR.maxX + 6 {
            let priInk = ZeroKitTheme.accessibleForeground(on: priColor)
            ctx.addRect(priR, radiusPt: ctx.themeRadius(6), fill: priColor, clipPt: clipPt, layer: layer)
            ctx.drawText(card.priority.rawValue, xPt: Float(priR.minX + 7), yPt: Float(priR.minY + 3), role: .semibold, sizePt: 10.5, color: priInk, clipPt: clipPt, layer: layer)
        }
    }
}
