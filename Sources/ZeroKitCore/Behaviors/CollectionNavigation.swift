import Foundation

/// Orientation for roving keyboard controls and navigation axes.
public enum ControlOrientation: Equatable, Hashable, Codable, Sendable {
    case horizontal
    case vertical
}

/// One keyboard step through a list or grid.
public enum CollectionMoveDirection: UInt8, Equatable, Hashable, Sendable {
    case left, right, up, down, home, end, pageUp, pageDown

    /// Page keys stay with the enclosing scroll view when a small roving group is focused.
    public var isPage: Bool { self == .pageUp || self == .pageDown }
}

/// Index movement shared by `SelectionModel`, `FocusCoordinator`, `ChoiceGroupBehavior` and `ComboboxBehavior`.
///
/// Works on indices alone, so a 100,000-row table navigates without building an array of its rows.
public enum CollectionNavigation {
    /// Maps an arrow, Home/End or PageUp/PageDown key to a direction. `isRTL` flips Left and Right only.
    public static func direction(forKeyCode keyCode: UInt16, isRTL: Bool = false) -> CollectionMoveDirection? {
        switch keyCode {
        case 123: return isRTL ? .right : .left
        case 124: return isRTL ? .left : .right
        case 125: return .down
        case 126: return .up
        case 115: return .home
        case 119: return .end
        case 116: return .pageUp
        case 121: return .pageDown
        default: return nil
        }
    }

    /// Target index in a 1D list, or `nil` when the list is empty, fully disabled, or `direction` is an arrow
    /// across `orientation` (`nil` accepts both axes).
    ///
    /// Returns `current` when there is nowhere to go, or the nearest enabled index if `current` is itself disabled.
    /// A `nil` or stale `current` enters from the nearest edge.
    public static func listIndex(
        from current: Int?,
        moving direction: CollectionMoveDirection,
        count: Int,
        orientation: ControlOrientation? = nil,
        loop: Bool = false,
        pageRows: Int = 10,
        isDisabled: ((Int) -> Bool)? = nil
    ) -> Int? {
        switch direction {
        case .left, .right: if orientation == .vertical { return nil }
        case .up, .down: if orientation == .horizontal { return nil }
        case .home, .end, .pageUp, .pageDown: break
        }
        return gridIndex(
            from: current, moving: direction, count: count, columns: 1, pageRows: pageRows,
            loopRows: loop, loopColumns: loop, isDisabled: isDisabled
        )
    }

    /// Target index in a row-major grid whose last row may be short, or `nil` when it is empty or fully disabled.
    ///
    /// - `wrapRow`: Left/Right continue onto the adjacent row instead of stopping at the row edge.
    /// - `loopColumns`: Left/Right loop, across the whole grid with `wrapRow` and within the row without it.
    /// - `loopRows`: Up/Down loop within their column. Page moves always clamp.
    public static func gridIndex(
        from current: Int?,
        moving direction: CollectionMoveDirection,
        count: Int,
        columns: Int,
        pageRows: Int = 10,
        loopRows: Bool = false,
        loopColumns: Bool = false,
        wrapRow: Bool = true,
        isDisabled: ((Int) -> Bool)? = nil
    ) -> Int? {
        guard count > 0 else { return nil }
        let all = Lane(start: 0, stride: 1, count: count)
        guard let current, current >= 0, current < count else {
            switch direction {
            case .left, .up, .pageUp, .end: return all.firstEnabled(from: count - 1, step: -1, isDisabled)
            case .right, .down, .pageDown, .home: return all.firstEnabled(from: 0, step: 1, isDisabled)
            }
        }

        let cols = max(1, columns)
        let column = current % cols
        let columnLane = Lane(start: column, stride: cols, count: (count - 1 - column) / cols + 1)
        let row = current / cols
        let target: Int?
        switch direction {
        case .home:
            target = all.firstEnabled(from: 0, step: 1, isDisabled)
        case .end:
            target = all.firstEnabled(from: count - 1, step: -1, isDisabled)
        case .left, .right:
            let rowStart = current - column
            let lane = wrapRow ? all : Lane(start: rowStart, stride: 1, count: min(cols, count - rowStart))
            target = lane.neighbor(of: wrapRow ? current : column, step: direction == .left ? -1 : 1, loop: loopColumns, isDisabled)
        case .up, .down:
            target = columnLane.neighbor(of: row, step: direction == .up ? -1 : 1, loop: loopRows, isDisabled)
        case .pageUp, .pageDown:
            let step = direction == .pageUp ? -1 : 1
            let jump = min(max(1, pageRows), columnLane.count)
            let landing = max(0, min(columnLane.count - 1, row + step * jump))
            target = columnLane.firstEnabled(from: landing, step: step, isDisabled)
                ?? columnLane.firstEnabled(from: landing, step: -step, until: row, isDisabled)
        }
        if let target { return target }
        guard isDisabled?(current) == true else { return current }
        let back: Int
        switch direction {
        case .left, .up, .pageUp, .home: back = 1
        case .right, .down, .pageDown, .end: back = -1
        }
        return all.firstEnabled(from: current, step: back, isDisabled) ?? all.firstEnabled(from: current, step: -back, isDisabled)
    }

    /// Evenly spaced indices along one axis: the whole list, a row, or a column.
    private struct Lane {
        let start: Int
        let stride: Int
        let count: Int

        /// First enabled index from `position`, stopping before `limit` or at the lane's edge.
        func firstEnabled(from position: Int, step: Int, until limit: Int? = nil, _ isDisabled: ((Int) -> Bool)?) -> Int? {
            var p = position
            while p >= 0, p < count, p != limit {
                let index = start + p * stride
                if isDisabled?(index) != true { return index }
                p += step
            }
            return nil
        }

        func neighbor(of position: Int, step: Int, loop: Bool, _ isDisabled: ((Int) -> Bool)?) -> Int? {
            if let next = firstEnabled(from: position + step, step: step, isDisabled) { return next }
            return loop ? firstEnabled(from: step > 0 ? 0 : count - 1, step: step, until: position, isDisabled) : nil
        }
    }
}

/// Buffered type-to-select for lists, menus and roving focus groups.
///
/// Keys typed within `timeoutSeconds` of each other build a prefix (`"de"` finds "Delete"), and one letter
/// repeated (`"a"`, `"a"`) steps through the items starting with it. The caller supplies the clock.
public struct TypeaheadState: Equatable, Sendable {
    public var timeoutSeconds: Double
    /// Lowercased characters typed so far.
    public private(set) var query: String = ""
    public private(set) var lastTimestamp: Double = -.infinity
    private var scope: String?

    public init(timeoutSeconds: Double = 0.5) {
        self.timeoutSeconds = timeoutSeconds
    }

    public mutating func reset() {
        query = ""
        lastTimestamp = -.infinity
        scope = nil
    }

    /// Buffers a printable key and returns `true`, or returns `false` for Command/Control chords, function keys,
    /// and a Space that would start the query (Space activates the focused item).
    ///
    /// Typing in a different `scope` (such as another focus group) starts over.
    @discardableResult
    public mutating func append(_ event: KeyEvent, now: Double, scope: String? = nil) -> Bool {
        guard event.modifiers.isDisjoint(with: [.command, .control]) else { return false }
        let typed = event.charactersIgnoringModifiers
        guard let ch = typed.first, typed.index(after: typed.startIndex) == typed.endIndex,
              ch.unicodeScalars.allSatisfy({ Self.isPrintable($0) }) else { return false }
        let elapsed = now - lastTimestamp
        let continues = !query.isEmpty && scope == self.scope && elapsed >= 0 && elapsed <= timeoutSeconds
        guard continues || !ch.isWhitespace else { return false }
        if !continues { query = "" }
        query += ch.lowercased()
        lastTimestamp = now
        self.scope = scope
        return true
    }

    /// Index of the item matching `query`, wrapping past the end, or `nil`.
    ///
    /// A single or repeated letter searches after `currentIndex`; a longer prefix may keep the current item.
    public func matchIndex(
        count: Int,
        currentIndex: Int?,
        labelAt: (Int) -> String,
        isDisabled: ((Int) -> Bool)? = nil
    ) -> Int? {
        guard let first = query.first else { return nil }
        let cycles = query.allSatisfy { $0 == first }
        return Self.firstIndex(
            withPrefix: cycles ? String(first) : query, count: count,
            from: currentIndex.map { cycles ? $0 + 1 : $0 } ?? 0,
            labelAt: labelAt, isDisabled: isDisabled
        )
    }

    /// `append` then `matchIndex`. A Space that extends no label is left unbuffered so it can still activate.
    public mutating func handleKey(
        _ event: KeyEvent,
        now: Double,
        scope: String? = nil,
        count: Int,
        currentIndex: Int?,
        labelAt: (Int) -> String,
        isDisabled: ((Int) -> Bool)? = nil
    ) -> Int? {
        var next = self
        guard next.append(event, now: now, scope: scope) else { return nil }
        let match = next.matchIndex(count: count, currentIndex: currentIndex, labelAt: labelAt, isDisabled: isDisabled)
        if match != nil || next.query.last?.isWhitespace != true { self = next }
        return match
    }

    /// Wrapping search from `start` for a label beginning with `prefix`, which must already be lowercased.
    static func firstIndex(
        withPrefix prefix: String,
        count: Int,
        from start: Int,
        labelAt: (Int) -> String,
        isDisabled: ((Int) -> Bool)? = nil
    ) -> Int? {
        guard count > 0, !prefix.isEmpty else { return nil }
        let origin = max(0, start) % count
        for offset in 0..<count {
            let index = (origin + offset) % count
            if isDisabled?(index) != true, label(labelAt(index), hasPrefix: prefix) { return index }
        }
        return nil
    }

    /// Case-insensitive prefix test that never copies `label`.
    private static func label(_ label: String, hasPrefix prefix: String) -> Bool {
        var rest = Substring(prefix)
        for ch in label {
            if rest.isEmpty { return true }
            let lower = ch.lowercased()
            guard rest.hasPrefix(lower) else { return false }
            rest = rest.dropFirst(lower.count)
        }
        return rest.isEmpty
    }

    /// Rejects control characters and the private-use scalars AppKit reports for arrows and function keys.
    private static func isPrintable(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
    }
}
