import CoreGraphics
import Foundation

/// Platform-pure multi-selection & lasso/marquee selection engine for grids, lists, calendars, and creative canvases.
///
/// Mirrors native macOS Finder / Photos selection semantics:
/// - Click: single select + anchor/focus update
/// - `⌘`-click: toggle item membership
/// - `⇧`-click: contiguous range selection from `anchorID` (`⇧⌘` unions the range)
/// - Arrow keys (1D list or 2D grid): clamped navigation + `⇧`-Arrow range extension
/// - Indexed overloads (`idAt` / `indexOf`) navigate 100,000-row collections without building an `[ID]`
/// - Marquee / lasso drag: live rectangular intersection (including 1D drags) with `.replace`, `.union` (`⇧`), or `.toggle` (`⌘`) modes and rollback via `cancelMarquee()`
/// Compatibility alias for `SelectionModel`.

public struct SelectionModel<ID: Hashable & Sendable>: Sendable {
    public typealias MoveDirection = CollectionMoveDirection

    public enum MarqueeMode: Equatable, Sendable {
        case replace
        case union
        case toggle
    }

    public private(set) var selectedIDs: Set<ID> = []
    public private(set) var anchorID: ID? = nil
    public private(set) var focusID: ID? = nil

    public private(set) var marqueeOriginPt: CGPoint? = nil
    public private(set) var marqueeCurrentPt: CGPoint? = nil
    public private(set) var marqueeMode: MarqueeMode = .replace
    private var marqueeBaseSelection: Set<ID> = []
    private var marqueeBaseAnchorID: ID? = nil
    private var marqueeBaseFocusID: ID? = nil

    public init() {}

    public var isEmpty: Bool { selectedIDs.isEmpty }
    public var count: Int { selectedIDs.count }
    public var isMarqueeActive: Bool { marqueeOriginPt != nil }

    /// Normalized positive-size marquee rectangle while dragging, or `nil` when inactive.
    public var marqueeRectPt: CGRect? {
        guard let a = marqueeOriginPt, let b = marqueeCurrentPt else { return nil }
        return CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(b.x - a.x),
            height: abs(b.y - a.y)
        )
    }

    public func isSelected(_ id: ID) -> Bool {
        selectedIDs.contains(id)
    }

    /// Handles a pointer click on `id` within `orderedIDs` using standard macOS `⌘`/`⇧` modifiers.
    public mutating func handleClick(
        id: ID,
        orderedIDs: [ID],
        modifiers: KeyModifiers = []
    ) {
        click(id, count: orderedIDs.count, modifiers: modifiers, idAt: { orderedIDs[$0] }, indexOf: { orderedIDs.firstIndex(of: $0) })
    }

    /// Handles a pointer click on the item at `index`, reading only the IDs a `⇧`-range covers.
    public mutating func handleClick(
        index: Int,
        count: Int,
        modifiers: KeyModifiers = [],
        idAt: (Int) -> ID,
        indexOf: (ID) -> Int?
    ) {
        guard index >= 0, index < count else { return }
        click(idAt(index), count: count, modifiers: modifiers, idAt: idAt, indexOf: indexOf)
    }

    private mutating func click(
        _ id: ID,
        count: Int,
        modifiers: KeyModifiers,
        idAt: (Int) -> ID,
        indexOf: (ID) -> Int?
    ) {
        let isCmd = modifiers.contains(.command)
        if modifiers.contains(.shift) {
            let valid = 0..<count
            if let start = indexOf(anchorID ?? focusID ?? id), let end = indexOf(id), valid ~= start, valid ~= end {
                selectRange(from: start, through: end, idAt: idAt, additive: isCmd)
            } else {
                selectedIDs.insert(id)
                if anchorID == nil { anchorID = focusID ?? id }
                focusID = id
            }
            return
        }

        if isCmd {
            if selectedIDs.contains(id) {
                selectedIDs.remove(id)
            } else {
                selectedIDs.insert(id)
            }
            anchorID = id
            focusID = id
            return
        }

        select(id)
    }

    /// Selects every item between `start` and `end` in either order, anchoring at `start` and focusing `end`.
    /// `additive` keeps the existing selection. Both indices must be valid for `idAt`.
    public mutating func selectRange(
        from start: Int,
        through end: Int,
        idAt: (Int) -> ID,
        additive: Bool = false
    ) {
        let range = min(start, end)...max(start, end)
        if !additive { selectedIDs = Set(minimumCapacity: range.count) }
        for index in range { selectedIDs.insert(idAt(index)) }
        anchorID = idAt(start)
        focusID = idAt(end)
    }

    public mutating func select(_ id: ID) {
        selectedIDs = [id]
        anchorID = id
        focusID = id
    }

    public mutating func selectAll(orderedIDs: [ID]) {
        selectedIDs = Set(orderedIDs)
        if orderedIDs.isEmpty {
            anchorID = nil
            focusID = nil
        } else {
            if let a = anchorID, !selectedIDs.contains(a) { anchorID = nil }
            if let f = focusID, !selectedIDs.contains(f) { focusID = nil }
            if anchorID == nil { anchorID = orderedIDs.first }
            if focusID == nil { focusID = orderedIDs.last }
        }
    }

    public mutating func clearSelection() {
        selectedIDs.removeAll(keepingCapacity: true)
        anchorID = nil
        focusID = nil
    }

    /// Drops any IDs no longer present in `validIDs` and clears dangling `anchorID` / `focusID`.
    public mutating func prune(validIDs: Set<ID>) {
        selectedIDs.formIntersection(validIDs)
        if let a = anchorID, !validIDs.contains(a) { anchorID = nil }
        if let f = focusID, !validIDs.contains(f) { focusID = nil }
    }

    /// Navigates focus across a 1D list (`columns == 1`) or 2D grid (`columns > 1`),
    /// optionally extending the contiguous selection range when `extendSelection == true`.
    @discardableResult
    public mutating func moveFocus(
        _ direction: MoveDirection,
        orderedIDs: [ID],
        columns: Int = 1,
        extendSelection: Bool = false
    ) -> ID? {
        moveFocus(
            direction, count: orderedIDs.count, columns: columns, extendSelection: extendSelection,
            idAt: { orderedIDs[$0] }, indexOf: { orderedIDs.firstIndex(of: $0) }
        )
    }

    /// Indexed form of `moveFocus(_:orderedIDs:columns:extendSelection:)` for large collections.
    ///
    /// `isDisabled` items are never landed on, but a `⇧`-extended range still spans them. Returns the focused ID, or
    /// `nil` when the collection has no enabled item.
    @discardableResult
    public mutating func moveFocus(
        _ direction: MoveDirection,
        count: Int,
        columns: Int = 1,
        pageRows: Int = 10,
        extendSelection: Bool = false,
        wrapRow: Bool = true,
        isDisabled: ((Int) -> Bool)? = nil,
        idAt: (Int) -> ID,
        indexOf: (ID) -> Int?
    ) -> ID? {
        guard let target = CollectionNavigation.gridIndex(
            from: focusID.flatMap(indexOf), moving: direction, count: count, columns: columns,
            pageRows: pageRows, wrapRow: wrapRow, isDisabled: isDisabled
        ) else { return nil }
        if extendSelection {
            let anchor = (anchorID ?? focusID).flatMap(indexOf) ?? target
            selectRange(from: (0..<count).contains(anchor) ? anchor : target, through: target, idAt: idAt)
        } else {
            select(idAt(target))
        }
        return focusID
    }

    // MARK: - Live Lasso / Marquee Drag Selection

    /// Closed-interval AABB overlap so 1D horizontal/vertical drags (`width == 0 || height == 0`) still hit items cleanly.
    @inline(__always)
    private static func closedBoxIntersects(_ a: CGRect, _ b: CGRect) -> Bool {
        a.maxX >= b.minX && a.minX <= b.maxX && a.maxY >= b.minY && a.minY <= b.maxY
    }

    public mutating func beginMarquee(at pointPt: CGPoint, modifiers: KeyModifiers = []) {
        marqueeOriginPt = pointPt
        marqueeCurrentPt = pointPt
        marqueeBaseSelection = selectedIDs
        marqueeBaseAnchorID = anchorID
        marqueeBaseFocusID = focusID
        if modifiers.contains(.command) {
            marqueeMode = .toggle
        } else if modifiers.contains(.shift) {
            marqueeMode = .union
        } else {
            marqueeMode = .replace
            selectedIDs.removeAll(keepingCapacity: true)
            anchorID = nil
            focusID = nil
        }
    }

    public mutating func updateMarquee(
        to pointPt: CGPoint,
        itemFrames: [(id: ID, rectPt: CGRect)]
    ) {
        guard marqueeOriginPt != nil else { return }
        marqueeCurrentPt = pointPt
        guard let box = marqueeRectPt else { return }
        var hitSet = Set<ID>()
        var firstHit: ID?
        var lastHit: ID?
        for item in itemFrames where !item.rectPt.isEmpty && Self.closedBoxIntersects(box, item.rectPt) {
            hitSet.insert(item.id)
            if firstHit == nil { firstHit = item.id }
            lastHit = item.id
        }
        switch marqueeMode {
        case .replace:
            selectedIDs = hitSet
            anchorID = firstHit
            focusID = lastHit
        case .union:
            selectedIDs = marqueeBaseSelection.union(hitSet)
            anchorID = marqueeBaseAnchorID ?? firstHit
            focusID = lastHit ?? marqueeBaseFocusID
        case .toggle:
            selectedIDs = marqueeBaseSelection.symmetricDifference(hitSet)
            if selectedIDs.isEmpty {
                anchorID = nil
                focusID = nil
            } else {
                anchorID = (marqueeBaseAnchorID.flatMap { selectedIDs.contains($0) ? $0 : nil }) ?? firstHit
                focusID = (lastHit.flatMap { selectedIDs.contains($0) ? $0 : nil }) ?? marqueeBaseFocusID
            }
        }
    }

    public mutating func endMarquee() {
        marqueeOriginPt = nil
        marqueeCurrentPt = nil
        marqueeBaseSelection.removeAll(keepingCapacity: true)
        marqueeBaseAnchorID = nil
        marqueeBaseFocusID = nil
    }

    /// Cancels an active marquee drag (e.g. on Escape or window resign) and restores the pre-marquee selection cleanly.
    public mutating func cancelMarquee() {
        guard marqueeOriginPt != nil else { return }
        selectedIDs = marqueeBaseSelection
        anchorID = marqueeBaseAnchorID
        focusID = marqueeBaseFocusID
        endMarquee()
    }
}
