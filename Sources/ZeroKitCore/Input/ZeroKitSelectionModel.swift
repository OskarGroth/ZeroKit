import CoreGraphics
import Foundation

/// Platform-pure multi-selection & lasso/marquee selection engine for grids, lists, calendars, and creative canvases.
///
/// Mirrors native macOS Finder / Photos selection semantics:
/// - Click: single select + anchor/focus update
/// - `⌘`-click: toggle item membership
/// - `⇧`-click: contiguous range selection from `anchorID` (`⇧⌘` unions the range)
/// - Arrow keys (1D list or 2D grid): clamped navigation + `⇧`-Arrow range extension
/// - Marquee / lasso drag: live rectangular intersection (including 1D drags) with `.replace`, `.union` (`⇧`), or `.toggle` (`⌘`) modes and rollback via `cancelMarquee()`
/// Compatibility alias for `SelectionModel`.
public typealias ZeroKitSelectionModel<ID: Hashable & Sendable> = SelectionModel<ID>

public struct SelectionModel<ID: Hashable & Sendable>: Sendable {
    public enum MoveDirection: Sendable {
        case left, right, up, down, home, end
    }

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
        let isShift = modifiers.contains(.shift)
        let isCmd = modifiers.contains(.command)

        if isShift {
            let startID = anchorID ?? focusID ?? id
            if let aIdx = orderedIDs.firstIndex(of: startID),
               let bIdx = orderedIDs.firstIndex(of: id) {
                let lo = min(aIdx, bIdx)
                let hi = max(aIdx, bIdx)
                let rangeSet = Set(orderedIDs[lo...hi])
                if isCmd {
                    selectedIDs.formUnion(rangeSet)
                } else {
                    selectedIDs = rangeSet
                }
            } else {
                selectedIDs.insert(id)
            }
            if anchorID == nil { anchorID = startID }
            focusID = id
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

        selectedIDs = [id]
        anchorID = id
        focusID = id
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
        guard !orderedIDs.isEmpty else { return nil }
        let cols = max(1, columns)
        let currentIdx = focusID.flatMap { orderedIDs.firstIndex(of: $0) }
        let targetIdx: Int

        if let idx = currentIdx {
            switch direction {
            case .left:
                targetIdx = max(0, idx - 1)
            case .right:
                targetIdx = min(orderedIDs.count - 1, idx + 1)
            case .up:
                targetIdx = (idx - cols >= 0) ? (idx - cols) : idx
            case .down:
                targetIdx = (idx + cols < orderedIDs.count) ? (idx + cols) : idx
            case .home:
                targetIdx = 0
            case .end:
                targetIdx = orderedIDs.count - 1
            }
        } else {
            switch direction {
            case .end, .left, .up:
                targetIdx = orderedIDs.count - 1
            case .home, .right, .down:
                targetIdx = 0
            }
        }

        let nextID = orderedIDs[targetIdx]
        if extendSelection {
            let startID = anchorID ?? focusID ?? nextID
            if let aIdx = orderedIDs.firstIndex(of: startID) {
                let lo = min(aIdx, targetIdx)
                let hi = max(aIdx, targetIdx)
                selectedIDs = Set(orderedIDs[lo...hi])
            } else {
                selectedIDs = [nextID]
            }
            if anchorID == nil { anchorID = startID }
            focusID = nextID
        } else {
            selectedIDs = [nextID]
            anchorID = nextID
            focusID = nextID
        }
        return nextID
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
