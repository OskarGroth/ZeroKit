import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUI
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #14: Drag-and-Drop Multi-Column Kanban Board.
///
/// Built purely from `ZeroKitCore` (zero AppKit/UIKit/SwiftUI):
/// - Multi-column task board (`Backlog`, `In Progress`, `Review`, `Shipped`) with independent column vertical scroll + board horizontal scroll
/// - 120 Hz spring-animated card choreography:
///   - Live full-card gap opening in the target column & smooth collapse in the source column while dragging
///   - Tactile lifted floating card (`scale 1.0 -> 1.035`, deepening shadow, velocity-driven tilt via `withRigidBody`)
///   - Velocity-preserving spring landing onto the target slot on drop (and smooth cross-column flight on Undo/Redo)
///   - Smooth spring pop-in when adding cards and zero-lag scroll compensation (`0 Hz` idle once settled)
/// - Coalesced `UndoStack<BoardState>` (`⌘Z` / `⇧⌘Z`) + `ShortcutRouter`
/// - Respects `ctx.theme`, `ctx.themeRadius(_:)`, and `Theme.accessibleForeground(on:)`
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

    private struct CardMotion {
        var x: Spring1D
        var y: Spring1D
        var lift: Spring1D
        var tiltRad: Spring1D
        var scale: Spring1D
        var opacity: Spring1D
        var lastColumnID: String
        var isOverlayFlight: Bool
    }

    public var history: UndoStack<BoardState>
    public let shortcuts = ShortcutRouter()
    public var scrollX = ScrollAxisState()
    public var columnScrollY: [String: ScrollAxisState] = [:]
    public var selectedCardID: String? = nil

    public private(set) var draggingCardID: String? = nil
    public private(set) var dragPointerPt: CGPoint = .zero
    public private(set) var dropTargetColumnID: String? = nil
    public private(set) var dropTargetIndex: Int = 0

    /// True while any card is actively animating (drag lift, neighbor reflow, landing flight, or card pop-in).
    public var isAnimatingCards: Bool {
        if draggingCardID != nil { return true }
        for m in cardMotions.values {
            if m.isOverlayFlight || !Self.isMotionSettled(m) { return true }
        }
        return dropSlotOpacity.value > 0.005 || abs(dropSlotOpacity.value - dropSlotOpacity.target) > 0.005
    }

    private var dragGrabOffsetPt: CGPoint = .zero
    private var dragOriginColumnID: String? = nil
    private var dragCardSnapshot: Card? = nil
    private var dragVelocityPtPerSec: CGPoint = .zero
    private var lastDragSamplePt: CGPoint = .zero
    private var lastDragSampleTime: CFAbsoluteTime = 0

    private var cardRects: [String: (colID: String, index: Int, rect: CGRect)] = [:]
    private var columnBodyRects: [String: CGRect] = [:]
    private var activeScrollColumnID: String? = nil
    private var nextCardCounter: Int = 100
    private var usedCardIDs: Set<String> = []

    // 120 Hz spring motion state per card + drop-slot indicator
    private var cardMotions: [String: CardMotion] = [:]
    private var dropSlotX = Spring1D(value: 0, target: 0, stiffness: 320, damping: 28)
    private var dropSlotY = Spring1D(value: 0, target: 0, stiffness: 320, damping: 28)
    private var dropSlotOpacity = Spring1D(value: 0, target: 0, stiffness: 300, damping: 26)
    private var dropSlotInitialized: Bool = false
    private var lastDropSlotColumnID: String? = nil
    private var lastDropSlotWidth: CGFloat = 0
    private var pendingPopInCardIDs: Set<String> = []
    private var lastBoundsPt: CGRect = .zero
    private var lastScrollXOffset: Float = 0
    private var lastColumnScrollOffsets: [String: Float] = [:]

    private static let cardHeightPt: CGFloat = 84
    private static let cardGapPt: CGFloat = 10
    private static let posStiffness: Float = 240
    private static let posDamping: Float = 23
    private static let liftStiffness: Float = 260
    private static let liftDamping: Float = 24
    private static let tiltStiffness: Float = 210
    private static let tiltDamping: Float = 20

    public var state: BoardState { history.current }

    public init(initialState: BoardState? = nil) {
        let sanitized = Self.sanitizeBoard(initialState ?? Self.sampleBoard())
        self.history = UndoStack(initial: sanitized)
        for col in sanitized.columns {
            columnScrollY[col.id] = ScrollAxisState()
            for card in col.cards {
                usedCardIDs.insert(card.id)
            }
        }
        registerDefaultShortcuts()
    }

    private static func isMotionSettled(_ m: CardMotion) -> Bool {
        abs(m.x.value - m.x.target) < 0.25 && abs(m.x.velocity) < 1.5
            && abs(m.y.value - m.y.target) < 0.25 && abs(m.y.velocity) < 1.5
            && abs(m.lift.value - m.lift.target) < 0.004 && abs(m.lift.velocity) < 0.05
            && abs(m.tiltRad.value - m.tiltRad.target) < 0.001 && abs(m.tiltRad.velocity) < 0.02
            && abs(m.scale.value - m.scale.target) < 0.002 && abs(m.scale.velocity) < 0.02
            && abs(m.opacity.value - m.opacity.target) < 0.004 && abs(m.opacity.velocity) < 0.05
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
                Card(id: "kb_4", title: "Theme design token presets", tag: "Design", priority: .high),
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
        pendingPopInCardIDs.insert(cid)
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
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        let safeDt = max(0, min(0.05, dt.isFinite ? dt : 0))
        var animating = scrollX.step(dt: safeDt)
        for key in columnScrollY.keys {
            if var s = columnScrollY[key] {
                if s.step(dt: safeDt) { animating = true }
                columnScrollY[key] = s
            }
        }

        // Decay drag velocity smoothly when pointer pauses mid-drag so tilt levels back to 0°
        if draggingCardID != nil {
            let decay = expf(-safeDt * 14.0)
            dragVelocityPtPerSec.x *= CGFloat(decay)
            dragVelocityPtPerSec.y *= CGFloat(decay)
            if abs(dragVelocityPtPerSec.x) < 1 { dragVelocityPtPerSec.x = 0 }
            if abs(dragVelocityPtPerSec.y) < 1 { dragVelocityPtPerSec.y = 0 }
        }

        // Step drop-slot indicator springs
        if reduceMotion {
            dropSlotX.snap(to: dropSlotX.target)
            dropSlotY.snap(to: dropSlotY.target)
            dropSlotOpacity.snap(to: dropSlotOpacity.target)
        } else {
            if dropSlotX.step(dt: safeDt) { animating = true }
            if dropSlotY.step(dt: safeDt) { animating = true }
            if dropSlotOpacity.step(dt: safeDt) { animating = true }
        }

        // Step every card's position, lift, tilt, scale, and pop-in opacity springs
        for id in cardMotions.keys {
            guard var m = cardMotions[id] else { continue }
            let isDragged = (id == draggingCardID)
            if isDragged {
                let targetTilt: Float = reduceMotion ? 0 : max(-0.075, min(0.075, Float(dragVelocityPtPerSec.x) * 0.00014))
                m.tiltRad.target = targetTilt
                m.lift.target = 1.0
                m.scale.target = reduceMotion ? 1.0 : 1.045
                m.opacity.target = 1.0
            } else {
                m.tiltRad.target = 0
                m.lift.target = 0
                m.scale.target = 1.0
                m.opacity.target = 1.0
            }

            if reduceMotion {
                m.x.snap(to: m.x.target)
                m.y.snap(to: m.y.target)
                m.lift.snap(to: m.lift.target)
                m.tiltRad.snap(to: m.tiltRad.target)
                m.scale.snap(to: m.scale.target)
                m.opacity.snap(to: m.opacity.target)
                if !isDragged { m.isOverlayFlight = false }
            } else {
                var moved = false
                if !isDragged {
                    if m.x.step(dt: safeDt) { moved = true }
                    if m.y.step(dt: safeDt) { moved = true }
                }
                if m.lift.step(dt: safeDt) { moved = true }
                if m.tiltRad.step(dt: safeDt) { moved = true }
                if m.scale.step(dt: safeDt) { moved = true }
                if m.opacity.step(dt: safeDt) { moved = true }
                if !isDragged && m.isOverlayFlight && Self.isMotionSettled(m) {
                    m.isOverlayFlight = false
                }
                if moved || isDragged || m.isOverlayFlight {
                    animating = true
                }
            }
            cardMotions[id] = m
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

    /// Returns the dragged card to its slot, if any; the eventual pointer-up then commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        guard draggingCardID != nil else { return false }
        cancelDrag()
        return true
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        if event.keyCode == 53, cancelLiveDrag() { return true }
        return shortcuts.dispatch(event, activeScopes: ["global"]) != nil
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        // Prefer any card currently in overlay flight if clicked mid-air, then standard column cards
        let orderedEntries = cardRects.sorted { a, b in
            let aFly = cardMotions[a.key]?.isOverlayFlight == true
            let bFly = cardMotions[b.key]?.isOverlayFlight == true
            if aFly != bFly { return aFly }
            return a.value.index < b.value.index
        }
        for (cardID, info) in orderedEntries where info.rect.contains(pointPt) {
            selectedCardID = cardID
            draggingCardID = cardID
            dragOriginColumnID = info.colID
            dragPointerPt = pointPt
            lastDragSamplePt = pointPt
            lastDragSampleTime = CFAbsoluteTimeGetCurrent()
            dragVelocityPtPerSec = .zero
            dragGrabOffsetPt = CGPoint(x: pointPt.x - info.rect.minX, y: pointPt.y - info.rect.minY)
            if let col = state.columns.first(where: { $0.id == info.colID }),
               let card = col.cards.first(where: { $0.id == cardID }) {
                dragCardSnapshot = card
            }
            // Seed or elevate card's motion state from its live visual rect
            if var m = cardMotions[cardID] {
                m.x.snap(to: Float(info.rect.minX))
                m.y.snap(to: Float(info.rect.minY))
                m.lift.target = 1.0
                m.scale.target = 1.045
                m.isOverlayFlight = true
                cardMotions[cardID] = m
            } else {
                cardMotions[cardID] = CardMotion(
                    x: Spring1D(value: Float(info.rect.minX), target: Float(info.rect.minX), stiffness: Self.posStiffness, damping: Self.posDamping),
                    y: Spring1D(value: Float(info.rect.minY), target: Float(info.rect.minY), stiffness: Self.posStiffness, damping: Self.posDamping),
                    lift: Spring1D(value: 0, target: 1, stiffness: Self.liftStiffness, damping: Self.liftDamping),
                    tiltRad: Spring1D(value: 0, target: 0, stiffness: Self.tiltStiffness, damping: Self.tiltDamping),
                    scale: Spring1D(value: 1, target: 1.045, stiffness: Self.liftStiffness, damping: Self.liftDamping),
                    opacity: Spring1D(value: 1, target: 1, stiffness: 360, damping: 32),
                    lastColumnID: info.colID,
                    isOverlayFlight: true
                )
            }
            dropSlotInitialized = false
            dropSlotOpacity.target = 1.0
            updateDropTarget(for: pointPt)
            return true
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        guard let cid = draggingCardID else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let dt = max(1.0 / 240.0, min(0.05, now - lastDragSampleTime))
        let instVx = (pointPt.x - lastDragSamplePt.x) / CGFloat(dt)
        let instVy = (pointPt.y - lastDragSamplePt.y) / CGFloat(dt)
        dragVelocityPtPerSec.x = dragVelocityPtPerSec.x * 0.55 + max(-2200, min(2200, instVx)) * 0.45
        dragVelocityPtPerSec.y = dragVelocityPtPerSec.y * 0.55 + max(-2200, min(2200, instVy)) * 0.45
        lastDragSamplePt = pointPt
        lastDragSampleTime = now

        dragPointerPt = pointPt
        if var m = cardMotions[cid] {
            let fx = Float(pointPt.x - dragGrabOffsetPt.x)
            let fy = Float(pointPt.y - dragGrabOffsetPt.y)
            m.x.value = fx
            m.x.target = fx
            m.y.value = fy
            m.y.target = fy
            cardMotions[cid] = m
        }
        updateDropTarget(for: pointPt)
    }

    private func slotOriginPt(columnID colID: String, slotIndex: Int) -> CGPoint? {
        guard let body = columnBodyRects[colID] else { return nil }
        let scrollOffset = CGFloat(columnScrollY[colID]?.offset ?? 0)
        let pitch = Self.cardHeightPt + Self.cardGapPt
        return CGPoint(x: body.minX, y: body.minY - scrollOffset + CGFloat(slotIndex) * pitch)
    }

    public func handlePointerUp() {
        guard let cid = draggingCardID else { return }
        updateDropTarget(for: dragPointerPt)

        // Preserve floating position + hand off cursor release velocity into the landing spring!
        let releaseX = Float(dragPointerPt.x - dragGrabOffsetPt.x)
        let releaseY = Float(dragPointerPt.y - dragGrabOffsetPt.y)
        let releaseVx = Float(max(-1600, min(1600, dragVelocityPtPerSec.x))) * 0.45
        let releaseVy = Float(max(-1600, min(1600, dragVelocityPtPerSec.y))) * 0.45

        if let targetCol = dropTargetColumnID {
            let rawIndex: Int
            if targetCol == dragOriginColumnID,
               let col = state.columns.first(where: { $0.id == targetCol }),
               let srcIdx = col.cards.firstIndex(where: { $0.id == cid }) {
                rawIndex = (srcIdx < dropTargetIndex) ? (dropTargetIndex + 1) : dropTargetIndex
            } else {
                rawIndex = dropTargetIndex
            }
            _ = moveCard(id: cid, toColumnID: targetCol, atIndex: rawIndex)
        }

        // Resolve the card's committed slot origin immediately so the very first post-release
        // step() accelerates straight toward the destination (zero 1-frame stall or backward pull).
        var destColID: String? = nil
        var destOrigin: CGPoint? = nil
        for col in state.columns {
            if let idx = col.cards.firstIndex(where: { $0.id == cid }) {
                destColID = col.id
                destOrigin = slotOriginPt(columnID: col.id, slotIndex: idx)
                break
            }
        }

        if var m = cardMotions[cid] {
            m.x.value = releaseX
            m.x.velocity = releaseVx
            m.y.value = releaseY
            m.y.velocity = releaseVy
            if let dst = destOrigin {
                m.x.target = Float(dst.x)
                m.y.target = Float(dst.y)
            }
            if let dc = destColID {
                m.lastColumnID = dc
            }
            // Subtle tactile settle cushion even when dropped directly on top of the open slot
            if let dst = destOrigin, hypot(CGFloat(releaseX) - dst.x, CGFloat(releaseY) - dst.y) < 10 {
                m.scale.velocity = min(m.scale.velocity, -0.30)
            }
            m.lift.target = 0
            m.scale.target = 1.0
            m.tiltRad.target = 0
            m.isOverlayFlight = true
            cardMotions[cid] = m
        }
        cancelDrag()
    }

    public func cancelDrag() {
        if let cid = draggingCardID, var m = cardMotions[cid] {
            m.lift.target = 0
            m.scale.target = 1.0
            m.tiltRad.target = 0
            m.isOverlayFlight = true
            cardMotions[cid] = m
        }
        draggingCardID = nil
        dragOriginColumnID = nil
        dragCardSnapshot = nil
        dropTargetColumnID = nil
        dropTargetIndex = 0
        dragVelocityPtPerSec = .zero
        dropSlotOpacity.target = 0
        dropSlotInitialized = false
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

        // Compute visual insertion slot among non-dragged cards so the opened gap never flickers
        let remainingCount = col.cards.reduce(0) { $0 + ($1.id == draggingCardID ? 0 : 1) }
        let body = columnBodyRects[colID] ?? .zero
        let scrollOffset = CGFloat(columnScrollY[colID]?.offset ?? 0)
        let pitch = Self.cardHeightPt + Self.cardGapPt
        // Use the floating card's vertical center (not cursor tip) for natural feel regardless of grab offset
        let cardCenterY = (pointPt.y - dragGrabOffsetPt.y) + Self.cardHeightPt * 0.5
        let relY = cardCenterY - body.minY + scrollOffset
        var idx = 0
        for i in 0..<remainingCount {
            let midY = CGFloat(i) * pitch + Self.cardHeightPt * 0.5
            if relY >= midY {
                idx = i + 1
            } else {
                break
            }
        }
        dropTargetIndex = max(0, min(remainingCount, idx))
    }

    private func priorityColor(_ p: Priority, pal: ColorPalette) -> SIMD4<Float> {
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

        let cardH = Self.cardHeightPt
        let cardGap = Self.cardGapPt
        let pitch = cardH + cardGap
        let boundsResized = !lastBoundsPt.isEmpty && (abs(lastBoundsPt.width - boundsPt.width) > 0.5 || abs(lastBoundsPt.minX - boundsPt.minX) > 0.5 || abs(lastBoundsPt.minY - boundsPt.minY) > 0.5)
        let deltaScrollX = scrollX.offset - lastScrollXOffset
        lastScrollXOffset = scrollX.offset
        lastBoundsPt = boundsPt

        // Prune motion entries for cards no longer in the board
        var liveCardIDs = Set<String>()
        for col in state.columns {
            for c in col.cards { liveCardIDs.insert(c.id) }
        }
        cardMotions = cardMotions.filter { liveCardIDs.contains($0.key) }

        struct DeferredOverlayCard {
            let card: Card
            let rect: CGRect
            let motion: CardMotion
            let isDragged: Bool
            let isSelected: Bool
            let isHovered: Bool
            let isFocused: Bool
            let colTitle: String
            let colID: String
            let index: Int
        }
        var overlayCards: [DeferredOverlayCard] = []

        for (ci, col) in state.columns.enumerated() {
            let x = boundsPt.minX + pad + CGFloat(ci) * (colW + colGap) - CGFloat(scrollX.offset)
            let colRect = CGRect(x: x, y: boundsPt.minY + pad, width: colW, height: max(80, boundsPt.height - pad * 2))

            let colClip = colRect.intersection(boundsPt)
            let colVisible = colRect.maxX > boundsPt.minX && colRect.minX < boundsPt.maxX
            let isDropCol = (draggingCardID != nil && dropTargetColumnID == col.id)

            if colVisible {
                let colBorder = isDropCol ? pal.accent : pal.border
                ctx.addRect(colRect, radiusPt: ctx.themeRadius(14), fill: pal.surfaceSubtle, border: colBorder, borderWidthPt: isDropCol ? 1.0 : 0.75, clipPt: boundsPt, layer: .baseChrome)

                // Column Header (40pt)
                let headerR = CGRect(x: colRect.minX, y: colRect.minY, width: colRect.width, height: 40)
                let displayCount: Int
                if let dragID = draggingCardID {
                    let hasDragged = col.cards.contains(where: { $0.id == dragID })
                    if isDropCol && !hasDragged {
                        displayCount = col.cards.count + 1
                    } else if !isDropCol && hasDragged {
                        displayCount = max(0, col.cards.count - 1)
                    } else {
                        displayCount = col.cards.count
                    }
                } else {
                    displayCount = col.cards.count
                }
                ctx.drawText("\(col.title) (\(displayCount))", xPt: Float(headerR.minX + 12), yPt: Float(headerR.minY + 12), role: .semibold, sizePt: 13, color: pal.textPrimary, maxWidthPt: max(40, headerR.width - 52), clipPt: colClip, layer: .baseChrome)

                let addBtn = CGRect(x: headerR.maxX - 32, y: headerR.minY + 8, width: 24, height: 24)
                let addID = "kb_add_\(col.id)"
                let addVis = addBtn.intersection(colClip)
                if addVis.width >= 10 && addVis.height >= 10 {
                    ctx.addRect(addBtn, radiusPt: ctx.themeRadius(7), fill: hoveredID == addID ? pal.surfaceElevated : pal.surface, border: pal.border, borderWidthPt: 0.5, clipPt: colClip, layer: .baseChrome)
                    ctx.drawSymbol("plus", centerXPt: Float(addBtn.midX), centerYPt: Float(addBtn.midY), pointSize: 11, role: .semibold, color: pal.textSecondary, clipPt: colClip, layer: .baseChrome)
                    ctx.registerHit(HitRegion(id: addID, rectPt: addVis, clipRectPt: colClip, zOrder: 50, role: .button, label: "Add card to \(col.title)", isFocused: focusedID == addID, cursor: .pointingHand))
                }
            }

            // Column Cards Body
            let bodyRect = CGRect(x: colRect.minX + 8, y: colRect.minY + 42, width: max(20, colRect.width - 16), height: max(10, colRect.height - 50))
            let bodyClip = bodyRect.intersection(boundsPt)
            columnBodyRects[col.id] = bodyClip

            var axis = columnScrollY[col.id] ?? ScrollAxisState()
            let remainingCount = col.cards.reduce(0) { $0 + ($1.id == draggingCardID ? 0 : 1) }
            let slotCount = remainingCount + (isDropCol ? 1 : 0)
            let contentH = Float(CGFloat(slotCount) * pitch + 24)
            axis.updateExtents(content: contentH, viewport: Float(max(1, bodyRect.height)))
            columnScrollY[col.id] = axis

            let prevColScroll = lastColumnScrollOffsets[col.id] ?? axis.offset
            let deltaScrollY = axis.offset - prevColScroll
            lastColumnScrollOffsets[col.id] = axis.offset

            // Smoothly animated full-card drop-slot ghost in target column (also fades out cleanly after release)
            if isDropCol && colVisible {
                let targetSlotX = Float(bodyRect.minX)
                let targetSlotY = Float(bodyRect.minY - CGFloat(axis.offset) + CGFloat(dropTargetIndex) * pitch)
                if !dropSlotInitialized {
                    dropSlotX.snap(to: targetSlotX)
                    dropSlotY.snap(to: targetSlotY)
                    dropSlotInitialized = true
                } else {
                    dropSlotX.value -= deltaScrollX
                    dropSlotY.value -= deltaScrollY
                    dropSlotX.target = targetSlotX
                    dropSlotY.target = targetSlotY
                }
                lastDropSlotColumnID = col.id
                lastDropSlotWidth = bodyRect.width
                dropSlotOpacity.target = 1.0
            }
            if colVisible && lastDropSlotColumnID == col.id {
                let slotAlpha = max(0, min(1, dropSlotOpacity.value))
                if slotAlpha > 0.01 {
                    let slotW = lastDropSlotWidth > 10 ? lastDropSlotWidth : bodyRect.width
                    let slotRect = CGRect(x: CGFloat(dropSlotX.value), y: CGFloat(dropSlotY.value), width: slotW, height: cardH)
                    if slotRect.maxY > bodyClip.minY && slotRect.minY < bodyClip.maxY {
                        let fillCol = SIMD4<Float>(pal.accentSoft.x, pal.accentSoft.y, pal.accentSoft.z, pal.accentSoft.w * 0.85 * slotAlpha)
                        let borderCol = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.72 * slotAlpha)
                        ctx.addRect(slotRect, radiusPt: ctx.themeRadius(11), fill: fillCol, border: borderCol, borderWidthPt: 1.25, clipPt: bodyClip, layer: .baseChrome)
                    }
                } else if draggingCardID == nil {
                    lastDropSlotColumnID = nil
                }
            }

            // Lay out every card in this column with live gap opening + smooth 120 Hz springs
            var visualSlot = 0
            for (idx, card) in col.cards.enumerated() {
                let isDraggingThis = (draggingCardID == card.id)
                if isDraggingThis {
                    // Dragged card is drawn floating on .overlay; skip its space in the source column so neighbors collapse smoothly
                    continue
                }
                if isDropCol && visualSlot == dropTargetIndex {
                    visualSlot += 1
                }
                let targetX = Float(bodyRect.minX)
                let targetY = Float(bodyRect.minY - CGFloat(axis.offset) + CGFloat(visualSlot) * pitch)
                visualSlot += 1

                var motion: CardMotion
                if var existing = cardMotions[card.id] {
                    // Scroll compensation: shift resting/column cards 1:1 with finger scroll (zero lag)
                    if !existing.isOverlayFlight {
                        existing.x.value -= deltaScrollX
                        existing.y.value -= deltaScrollY
                    }
                    // Cross-column move (e.g. Undo / Redo / programmatic moveCard): fly above columns on .overlay!
                    if existing.lastColumnID != col.id {
                        existing.isOverlayFlight = true
                        existing.lastColumnID = col.id
                    }
                    if boundsResized && !existing.isOverlayFlight && Self.isMotionSettled(existing) {
                        existing.x.snap(to: targetX)
                        existing.y.snap(to: targetY)
                    } else {
                        existing.x.target = targetX
                        existing.y.target = targetY
                    }
                    motion = existing
                } else {
                    let isNewPopIn = pendingPopInCardIDs.remove(card.id) != nil
                    motion = CardMotion(
                        x: Spring1D(value: targetX, target: targetX, stiffness: Self.posStiffness, damping: Self.posDamping),
                        y: Spring1D(value: targetY, target: targetY, stiffness: Self.posStiffness, damping: Self.posDamping),
                        lift: Spring1D(value: 0, target: 0, stiffness: Self.liftStiffness, damping: Self.liftDamping),
                        tiltRad: Spring1D(value: 0, target: 0, stiffness: Self.tiltStiffness, damping: Self.tiltDamping),
                        scale: Spring1D(value: isNewPopIn ? 0.92 : 1.0, target: 1.0, stiffness: 460, damping: 32),
                        opacity: Spring1D(value: isNewPopIn ? 0.0 : 1.0, target: 1.0, stiffness: 360, damping: 30),
                        lastColumnID: col.id,
                        isOverlayFlight: false
                    )
                }
                cardMotions[card.id] = motion

                let cr = CGRect(x: CGFloat(motion.x.value), y: CGFloat(motion.y.value), width: bodyRect.width, height: cardH)
                let hid = "kb_card_\(card.id)"
                let isSel = (selectedCardID == card.id)
                let isHov = (hoveredID == hid)
                let isFoc = (focusedID == hid)

                if motion.isOverlayFlight {
                    overlayCards.append(DeferredOverlayCard(
                        card: card,
                        rect: cr,
                        motion: motion,
                        isDragged: false,
                        isSelected: isSel,
                        isHovered: isHov,
                        isFocused: isFoc,
                        colTitle: col.title,
                        colID: col.id,
                        index: idx
                    ))
                    continue
                }

                guard colVisible && cr.maxY > bodyClip.minY && cr.minY < bodyClip.maxY else { continue }

                let cardAlpha = max(0, min(1, motion.opacity.value))
                let cardScale = max(0.85, min(1.1, motion.scale.value))
                let fill = isHov ? pal.surfaceElevated : pal.surface
                let border = isFoc || isSel ? pal.accent : pal.border
                let drawBody = {
                    ctx.addRect(cr, radiusPt: ctx.themeRadius(11), fill: fill, border: border, borderWidthPt: (isFoc || isSel) ? 1.5 : 0.75, clipPt: bodyClip, layer: .baseChrome)
                    self.drawCardContents(card, in: cr, clipPt: bodyClip, ctx: ctx, layer: .baseChrome)
                }

                if abs(cardScale - 1.0) > 0.002 || cardAlpha < 0.995 {
                    ctx.withOpacity(cardAlpha) {
                        ctx.withRigidBody(offsetPt: .zero, pivotPt: CGPoint(x: cr.midX, y: cr.midY), angleRad: 0, scale: cardScale) {
                            drawBody()
                        }
                    }
                } else {
                    drawBody()
                }

                let vis = cr.intersection(bodyClip)
                if vis.width >= 10 && vis.height >= 10 {
                    cardRects[card.id] = (col.id, idx, vis)
                    ctx.registerHit(HitRegion(id: hid, rectPt: vis, clipRectPt: bodyClip, zOrder: 30, role: .button, label: card.title, value: "\(col.title) · \(card.priority.rawValue)", isSelected: isSel, isFocused: isFoc, cursor: .openHand))
                }
            }
        }

        // Draw landing / cross-column flying cards atomically on .overlay (below actively dragged card)
        for item in overlayCards {
            let m = item.motion
            let lift = max(0, min(1, m.lift.value))
            let cardScale = max(0.9, min(1.1, m.scale.value))
            let r = ctx.themeRadius(11 + lift)
            let cr = item.rect
            let pivot = CGPoint(x: cr.midX, y: cr.midY)

            ctx.withOrderedGroup(layer: .overlay) {
                ctx.withRigidBody(offsetPt: .zero, pivotPt: pivot, angleRad: m.tiltRad.value, scale: cardScale) {
                    if lift > 0.02 {
                        let shadAlpha = (pal.isLight ? 0.24 : 0.48) * lift
                        ctx.addSoftShadow(cr, radiusPt: r, sigmaPt: 4 + 18 * lift, offsetYPt: 2 + 10 * lift, color: SIMD4(0, 0, 0, shadAlpha), clipPt: boundsPt, layer: .overlay)
                    } else {
                        ctx.addSoftShadow(cr, radiusPt: r, sigmaPt: 8, offsetYPt: 3, color: SIMD4(0, 0, 0, pal.isLight ? 0.10 : 0.26), clipPt: boundsPt, layer: .overlay)
                    }
                    let fill = item.isHovered ? pal.surfaceElevated : pal.surface
                    let border = (item.isFocused || item.isSelected || lift > 0.15) ? pal.accent : pal.border
                    // Smoothly crossfade lifted Liquid Glass into the resting solid surface (zero hard pop on release)
                    let solidAlpha = max(0, min(1, 1.0 - lift * 0.72))
                    ctx.addRect(
                        cr,
                        radiusPt: r,
                        fill: SIMD4(fill.x, fill.y, fill.z, fill.w * solidAlpha),
                        border: border,
                        borderWidthPt: 0.75 + 0.55 * lift,
                        clipPt: boundsPt,
                        layer: .overlay
                    )
                    if lift > 0.03 {
                        ctx.withOpacity(lift) {
                            ctx.addLiquidGlass(cr, radiusPt: r, border: pal.accent, borderWidthPt: 1.25 * lift, strength: ctx.themeGlassStrength(0.95 * lift), clipPt: boundsPt, layer: .overlay)
                        }
                    }
                    self.drawCardContents(item.card, in: cr, clipPt: boundsPt, ctx: ctx, layer: .overlay)
                }
            }

            let vis = cr.intersection(boundsPt)
            if vis.width >= 10 && vis.height >= 10 {
                cardRects[item.card.id] = (item.colID, item.index, vis)
                ctx.registerHit(HitRegion(id: "kb_card_\(item.card.id)", rectPt: vis, clipRectPt: boundsPt, zOrder: 70, role: .button, label: item.card.title, value: "\(item.colTitle) · \(item.card.priority.rawValue)", isSelected: item.isSelected, isFocused: item.isFocused, cursor: .openHand))
            }
        }

        // Actively Dragged Floating Card on .overlay (topmost atomic group with lift scale + velocity tilt + Liquid Glass)
        if let snap = dragCardSnapshot, let dragID = draggingCardID {
            let floatW = max(180, colW - 16)
            let m = cardMotions[dragID]
            let fx = m.map { CGFloat($0.x.value) } ?? (dragPointerPt.x - dragGrabOffsetPt.x)
            let fy = m.map { CGFloat($0.y.value) } ?? (dragPointerPt.y - dragGrabOffsetPt.y)
            let floatRect = CGRect(x: fx, y: fy, width: floatW, height: cardH)
            let lift = max(0, min(1, m?.lift.value ?? 1.0))
            let scale = max(1.0, min(1.08, m?.scale.value ?? 1.035))
            let tilt = m?.tiltRad.value ?? 0
            let r = ctx.themeRadius(12)
            let pivot = CGPoint(x: floatRect.midX, y: floatRect.midY)

            ctx.withOrderedGroup(layer: .overlay) {
                ctx.withRigidBody(offsetPt: .zero, pivotPt: pivot, angleRad: tilt, scale: scale) {
                    ctx.addSoftShadow(floatRect, radiusPt: r, sigmaPt: 6 + 16 * lift, offsetYPt: 3 + 9 * lift, color: SIMD4(0, 0, 0, (pal.isLight ? 0.24 : 0.50) * max(0.35, lift)), occluderOpaque: true, layer: .overlay)
                    ctx.addLiquidGlass(floatRect, radiusPt: r, border: pal.accent, borderWidthPt: 1.25, strength: ctx.themeGlassStrength(1.0), layer: .overlay)
                    self.drawCardContents(snap, in: floatRect, clipPt: floatRect, ctx: ctx, layer: .overlay, isOnGlass: true)
                }
            }
        }
    }

    private func drawCardContents(_ card: Card, in cr: CGRect, clipPt: CGRect, ctx: RenderContext, layer: RenderLayer, isOnGlass: Bool = false) {
        let pal = ctx.palette
        let titleInk = isOnGlass ? ctx.glassInk(.primary) : ctx.ink(.primary, on: .palette)
        ctx.drawText(card.title, xPt: Float(cr.minX + 11), yPt: Float(cr.minY + 10), role: .semibold, sizePt: 12.5, ink: titleInk, maxWidthPt: max(20, cr.width - 22), clipPt: clipPt, layer: layer)

        // Tag pill
        let tagTextW = ctx.measureWidth(card.tag, role: .medium, sizePt: 10.5, applyTextScale: false)
        let tagW = ceil(tagTextW) + 14
        let tagR = CGRect(x: cr.minX + 11, y: cr.maxY - 28, width: tagW, height: 19)
        ctx.addRect(tagR, radiusPt: ctx.themeRadius(6), fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clipPt, layer: layer)
        let tagY = ctx.centeredTextOriginY(text: card.tag, centerYPt: tagR.midY, role: .medium, sizePt: 10.5, applyTextScale: false)
        ctx.drawText(card.tag, xPt: Float(tagR.midX - tagTextW * 0.5), yPt: tagY, role: .medium, sizePt: 10.5, color: pal.textSecondary, clipPt: clipPt, layer: layer)

        // Priority badge
        let priColor = priorityColor(card.priority, pal: pal)
        let priTextW = ctx.measureWidth(card.priority.rawValue, role: .semibold, sizePt: 10.5, applyTextScale: false)
        let priW = ceil(priTextW) + 14
        let priR = CGRect(x: cr.maxX - priW - 10, y: cr.maxY - 28, width: priW, height: 19)
        if priR.minX > tagR.maxX + 6 {
            let priInk = Theme.filledForeground(on: priColor, increaseContrast: ctx.increaseContrast)
            ctx.addRect(priR, radiusPt: ctx.themeRadius(6), fill: priColor, clipPt: clipPt, layer: layer)
            let priY = ctx.centeredTextOriginY(text: card.priority.rawValue, centerYPt: priR.midY, role: .semibold, sizePt: 10.5, applyTextScale: false)
            ctx.drawText(card.priority.rawValue, xPt: Float(priR.midX - priTextW * 0.5), yPt: priY, role: .semibold, sizePt: 10.5, color: priInk, clipPt: clipPt, layer: layer)
        }
    }
}
