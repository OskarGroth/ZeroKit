import CoreGraphics
import Foundation

/// Compatibility aliases for control behavior enums.

/// Canonical tri-state toggle/checkbox value (headless Base UI contract).
public enum CheckState: Int, Equatable, Hashable, Codable, Sendable {
    case off = 0
    case on = 1
    case mixed = 2

    public var isOn: Bool { self == .on }

    /// Standard AX numeric string (`"0"`, `"1"`, `"2"`).
    public var axValueString: String { String(rawValue) }
}

/// Orientation for roving keyboard controls (`SliderBehavior`, `ChoiceGroupBehavior`).
public enum ControlOrientation: Equatable, Hashable, Codable, Sendable {
    case horizontal
    case vertical
}

// MARK: - SliderBehavior

/// Pure-`ZeroKitCore` headless slider state machine ("Base UI for Metal").
///
/// Owns clamping, snapping, single shared forward/inverse knob geometry (preventing endpoint click jumps),
/// drag tracking, Escape-to-cancel rollback, keyboard stepping (`←/→/↑/↓`, `Shift`, `Home`/`End`, `PageUp`/`PageDown`),
/// and VoiceOver increment/decrement — leaving 100% of Metal rendering to any app or copy-and-own skin.
public struct SliderBehavior: Equatable, Sendable {
    public let id: String
    public var value: Float
    public var range: ClosedRange<Float>
    public var step: Float
    public var largeStep: Float
    public var knobWidthPt: CGFloat
    public var isDisabled: Bool
    public private(set) var isDragging: Bool = false
    private var valueBeforeDrag: Float?

    public init(
        id: String,
        value: Float,
        range: ClosedRange<Float> = 0...1,
        step: Float = 0.05,
        largeStep: Float? = nil,
        knobWidthPt: CGFloat = 24,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.range = range
        self.step = max(0, step)
        let span = max(1e-6, range.upperBound - range.lowerBound)
        self.largeStep = max(self.step, largeStep ?? (span * 0.1))
        self.knobWidthPt = max(4, knobWidthPt)
        self.isDisabled = isDisabled
        self.value = Self.clamp(value, to: range)
    }

    public static func clamp(_ v: Float, to range: ClosedRange<Float>) -> Float {
        guard v.isFinite else { return range.lowerBound }
        return max(range.lowerBound, min(range.upperBound, v))
    }

    /// Normalized `[0, 1]` position of `value` within `range`.
    public var normalized: Float {
        let lo = Double(range.lowerBound)
        let hi = Double(range.upperBound)
        let span = hi - lo
        guard span > 0 && span.isFinite else { return 0 }
        let safe = value.isFinite ? Double(value) : lo
        return Float(max(0.0, min(1.0, (safe - lo) / span)))
    }

    /// Forward geometry: computes the knob rect inside `trackRect` using `knobWidthPt`.
    public func knobRect(in trackRect: CGRect, knobHeightPt: CGFloat = 16) -> CGRect {
        let usable = max(0, trackRect.width - knobWidthPt)
        let x = trackRect.minX + usable * CGFloat(normalized)
        return CGRect(x: x, y: trackRect.midY - knobHeightPt * 0.5, width: knobWidthPt, height: knobHeightPt)
    }

    /// Inverse geometry: maps a pointer X coordinate to normalized `[0, 1]` matching `knobRect(in:)`.
    /// Clicking the center of the knob at any position (including 0% or 100%) produces zero jump.
    public func normalizedValue(forPointerX xPt: CGFloat, in trackRect: CGRect) -> Float {
        let usable = max(1, trackRect.width - knobWidthPt)
        let halfKnob = knobWidthPt * 0.5
        let raw = (xPt - (trackRect.minX + halfKnob)) / usable
        return Float(max(0.0, min(1.0, raw)))
    }

    /// Sets `value` from a normalized `[0, 1]` ratio, clamping to `range`.
    @discardableResult
    public mutating func setNormalized(_ norm: Float, snapToStep: Bool = false) -> Bool {
        guard !isDisabled else { return false }
        let clampedNorm = max(0, min(1, norm.isFinite ? norm : 0))
        let span = range.upperBound - range.lowerBound
        var candidate = range.lowerBound + span * clampedNorm
        if snapToStep && step > 0 {
            let steps = ((candidate - range.lowerBound) / step).rounded()
            candidate = range.lowerBound + steps * step
        }
        let next = Self.clamp(candidate, to: range)
        let changed = abs(next - value) > 1e-6
        value = next
        return changed
    }

    /// Begins pointer tracking if `pointPt` lands inside `trackRect` (expanded vertically by `hitPaddingY`).
    @discardableResult
    public mutating func handlePointerDown(
        at pointPt: CGPoint,
        trackRect: CGRect,
        viewportClip: CGRect? = nil,
        hitPaddingX: CGFloat = 8,
        hitPaddingY: CGFloat = 12,
        snapToStep: Bool = false
    ) -> Bool {
        guard !isDisabled, !trackRect.isEmpty else { return false }
        var hit = trackRect.insetBy(dx: -hitPaddingX, dy: -hitPaddingY)
        if let clip = viewportClip {
            hit = hit.intersection(clip)
        }
        guard !hit.isNull, !hit.isEmpty, hit.contains(pointPt) else { return false }
        isDragging = true
        valueBeforeDrag = value
        let n = normalizedValue(forPointerX: pointPt.x, in: trackRect)
        _ = setNormalized(n, snapToStep: snapToStep)
        return true
    }

    /// Updates value while dragging. Returns `true` if value changed.
    @discardableResult
    public mutating func handlePointerDrag(
        to pointPt: CGPoint,
        trackRect: CGRect,
        snapToStep: Bool = false
    ) -> Bool {
        guard isDragging, !isDisabled, !trackRect.isEmpty else { return false }
        let n = normalizedValue(forPointerX: pointPt.x, in: trackRect)
        return setNormalized(n, snapToStep: snapToStep)
    }

    /// Ends pointer drag; when `cancelled == true`, restores the pre-drag value.
    @discardableResult
    public mutating func handlePointerUp(cancelled: Bool = false) -> Bool {
        guard isDragging else { return false }
        isDragging = false
        if cancelled, let prev = valueBeforeDrag {
            valueBeforeDrag = nil
            let changed = abs(value - prev) > 1e-6
            value = prev
            return changed
        }
        valueBeforeDrag = nil
        return false
    }

    /// Steps the slider by `delta` steps (positive = increment, negative = decrement; used by keyboard & VoiceOver).
    @discardableResult
    public mutating func stepBy(_ delta: Int, large: Bool = false) -> Bool {
        guard !isDisabled, delta != 0 else { return false }
        let unit = large ? largeStep : (step > 0 ? step : (range.upperBound - range.lowerBound) * 0.05)
        let next = Self.clamp(value + Float(delta) * unit, to: range)
        let changed = abs(next - value) > 1e-6
        value = next
        return changed
    }

    /// Handles canonical slider keys (`←/→/↑/↓`, `Shift` large step, `Home`/`End`, `PageUp`/`PageDown`, `Escape` cancel drag).
    @discardableResult
    public mutating func handleKeyDown(_ event: KeyEvent, isFocused: Bool) -> Bool {
        guard isFocused, !isDisabled else { return false }
        if event.keyCode == 53 && isDragging { // Escape cancels active drag
            _ = handlePointerUp(cancelled: true)
            return true
        }
        let large = event.modifiers.contains(.shift)
        switch event.keyCode {
        case 123, 125: // Left / Down
            _ = stepBy(-1, large: large)
            return true
        case 124, 126: // Right / Up
            _ = stepBy(1, large: large)
            return true
        case 115: // Home
            value = range.lowerBound
            return true
        case 119: // End
            value = range.upperBound
            return true
        case 116: // PageUp
            _ = stepBy(1, large: true)
            return true
        case 121: // PageDown
            _ = stepBy(-1, large: true)
            return true
        default:
            return false
        }
    }

    public var numericRange: ClosedRange<Double> {
        Double(range.lowerBound)...Double(range.upperBound)
    }
}

// MARK: - ToggleBehavior (Switch & Checkbox)

/// Pure-`ZeroKitCore` headless toggle/checkbox behavior supporting `.off`, `.on`, and `.mixed`.
public struct ToggleBehavior: Equatable, Sendable {
    public let id: String
    public var state: CheckState
    public var isDisabled: Bool
    public var isPressed: Bool = false

    public var isOn: Bool {
        get { state == .on }
        set { state = newValue ? .on : .off }
    }

    public init(id: String, state: CheckState = .off, isDisabled: Bool = false) {
        self.id = id
        self.state = state
        self.isDisabled = isDisabled
    }

    public init(id: String, isOn: Bool, isDisabled: Bool = false) {
        self.init(id: id, state: isOn ? .on : .off, isDisabled: isDisabled)
    }

    @discardableResult
    public mutating func toggle() -> Bool {
        guard !isDisabled else { return false }
        state = (state == .on) ? .off : .on
        return true
    }

    @discardableResult
    public mutating func handleKeyDown(_ event: KeyEvent, isFocused: Bool) -> Bool {
        guard isFocused, !isDisabled else { return false }
        if event.keyCode == 49 || event.keyCode == 36 { // Space or Return
            return toggle()
        }
        return false
    }
}

// MARK: - ChoiceGroupBehavior (Segmented, Tabs, RadioGroup)

/// Pure-`ZeroKitCore` headless roving-selection behavior powering Segmented controls, Tab bars, and Radio groups.
public struct ChoiceGroupBehavior: Equatable, Sendable {
    public struct Item: Equatable, Hashable, Sendable {
        public let id: String
        public let label: String
        public var isDisabled: Bool

        public init(id: String, label: String, isDisabled: Bool = false) {
            self.id = id
            self.label = label
            self.isDisabled = isDisabled
        }
    }

    public let groupID: String
    public var items: [Item]
    public var selectedID: String
    public var orientation: ControlOrientation
    public var loop: Bool
    public var activateOnFocus: Bool

    public init(
        groupID: String,
        items: [Item],
        selectedID: String? = nil,
        orientation: ControlOrientation = .horizontal,
        loop: Bool = true,
        activateOnFocus: Bool = true
    ) {
        self.groupID = groupID
        self.items = items
        self.orientation = orientation
        self.loop = loop
        self.activateOnFocus = activateOnFocus
        if let sel = selectedID, items.contains(where: { $0.id == sel }) {
            self.selectedID = sel
        } else {
            self.selectedID = items.first(where: { !$0.isDisabled })?.id ?? items.first?.id ?? ""
        }
    }

    public var selectedIndex: Int {
        items.firstIndex(where: { $0.id == selectedID }) ?? 0
    }

    public func hitID(forItemID itemID: String) -> String {
        "\(groupID)_\(itemID)"
    }

    public func itemID(forHitID hitID: String) -> String? {
        let prefix = "\(groupID)_"
        guard hitID.hasPrefix(prefix) else { return nil }
        let suffix = String(hitID.dropFirst(prefix.count))
        return items.contains(where: { $0.id == suffix }) ? suffix : nil
    }

    @discardableResult
    public mutating func select(id: String) -> Bool {
        guard let item = items.first(where: { $0.id == id }), !item.isDisabled else { return false }
        let changed = (selectedID != id)
        selectedID = id
        return changed
    }

    @discardableResult
    public mutating func select(index: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        return select(id: items[index].id)
    }

    /// Moves focus/selection by `delta` skipping disabled items. Returns the newly targeted hit ID.
    public mutating func move(fromHitID currentHitID: String, delta: Int) -> String? {
        let enabled = items.filter { !$0.isDisabled }
        guard enabled.count > 1 else { return nil }
        let curItemID = itemID(forHitID: currentHitID) ?? selectedID
        guard let idx = enabled.firstIndex(where: { $0.id == curItemID }) else { return nil }
        let nextIdx: Int
        if loop {
            nextIdx = ((idx + delta) % enabled.count + enabled.count) % enabled.count
        } else {
            nextIdx = max(0, min(enabled.count - 1, idx + delta))
        }
        let target = enabled[nextIdx]
        if activateOnFocus {
            selectedID = target.id
        }
        return hitID(forItemID: target.id)
    }

    /// Handles roving arrow keys (`←/→` or `↑/↓`), `Home`/`End`, `Space`/`Return`, and single-char prefix typeahead.
    /// Returns the new focused hit ID if handled.
    public mutating func handleKeyDown(
        _ event: KeyEvent,
        focusedHitID: String?,
        isRTL: Bool = false
    ) -> (handled: Bool, newFocusedHitID: String?) {
        guard let curHit = focusedHitID, let curItemID = itemID(forHitID: curHit) else {
            return (false, nil)
        }
        let prevKey: UInt16 = (orientation == .horizontal) ? (isRTL ? 124 : 123) : 126
        let nextKey: UInt16 = (orientation == .horizontal) ? (isRTL ? 123 : 124) : 125

        if event.keyCode == prevKey {
            if let next = move(fromHitID: curHit, delta: -1) {
                return (true, next)
            }
            return (true, curHit)
        }
        if event.keyCode == nextKey {
            if let next = move(fromHitID: curHit, delta: 1) {
                return (true, next)
            }
            return (true, curHit)
        }
        if event.keyCode == 115 { // Home
            if let first = items.first(where: { !$0.isDisabled }) {
                if activateOnFocus { selectedID = first.id }
                return (true, hitID(forItemID: first.id))
            }
        }
        if event.keyCode == 119 { // End
            if let last = items.last(where: { !$0.isDisabled }) {
                if activateOnFocus { selectedID = last.id }
                return (true, hitID(forItemID: last.id))
            }
        }
        if event.keyCode == 49 || event.keyCode == 36 { // Space / Return
            _ = select(id: curItemID)
            return (true, curHit)
        }
        // Single-character prefix typeahead (no Command/Control modifier)
        let ch = event.charactersIgnoringModifiers.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ch.count == 1, !event.modifiers.contains(.command), !event.modifiers.contains(.control) {
            let enabled = items.filter { !$0.isDisabled }
            if let start = enabled.firstIndex(where: { $0.id == curItemID }) {
                for offset in 1...enabled.count {
                    let cand = enabled[(start + offset) % enabled.count]
                    if cand.label.lowercased().hasPrefix(ch) {
                        if activateOnFocus { selectedID = cand.id }
                        return (true, hitID(forItemID: cand.id))
                    }
                }
            }
        }
        return (false, nil)
    }
}

// MARK: - DisclosureBehavior

/// Pure-`ZeroKitCore` headless disclosure / collapsible section state machine with 120 Hz spring.
public struct DisclosureBehavior: Sendable {
    public let id: String
    public var isExpanded: Bool
    public var isDisabled: Bool
    public var spring: Spring1D

    public var progress: Float { max(0, min(1, spring.position)) }

    public init(id: String, isExpanded: Bool = false, isDisabled: Bool = false) {
        self.id = id
        self.isExpanded = isExpanded
        self.isDisabled = isDisabled
        self.spring = Spring1D.apple(response: 0.28, dampingFraction: 0.90, initial: isExpanded ? 1 : 0)
    }

    @discardableResult
    public mutating func toggle() -> Bool {
        guard !isDisabled else { return false }
        setExpanded(!isExpanded)
        return true
    }

    public mutating func setExpanded(_ expanded: Bool) {
        isExpanded = expanded
        spring.animate(to: expanded ? 1 : 0)
    }

    @discardableResult
    public mutating func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        if reduceMotion {
            spring.snap(to: isExpanded ? 1 : 0)
            return false
        }
        return spring.step(dt: dt)
    }

    @discardableResult
    public mutating func handleKeyDown(_ event: KeyEvent, isFocused: Bool) -> Bool {
        guard isFocused, !isDisabled else { return false }
        switch event.keyCode {
        case 49, 36: // Space / Return
            return toggle()
        case 124: // Right expands
            if !isExpanded { setExpanded(true) }
            return true
        case 123: // Left collapses
            if isExpanded { setExpanded(false) }
            return true
        default:
            return false
        }
    }
}

// MARK: - ComboboxBehavior (Searchable Select & Command Palette)

/// Pure-`ZeroKitCore` headless searchable list/combobox state machine backed by `TextEditorState`
/// (full IME composition, caret editing, scored fuzzy+substring search, scrollable window, and keyboard nav).
public struct ComboboxBehavior<Item: Identifiable & Sendable>: Sendable where Item.ID == String {
    public var editor: TextEditorState
    public var items: [Item]
    public var titleKey: @Sendable (Item) -> String
    public var highlightedIndex: Int = 0
    public var scrollTopIndex: Int = 0
    public var maxVisibleRows: Int {
        didSet {
            if maxVisibleRows < 1 { maxVisibleRows = 1 }
        }
    }

    public init(
        items: [Item],
        maxVisibleRows: Int = 7,
        title: @escaping @Sendable (Item) -> String
    ) {
        self.editor = TextEditorState(text: "")
        self.items = items
        self.maxVisibleRows = max(1, maxVisibleRows)
        self.titleKey = title
    }

    public var query: String { editor.text }

    /// Scored fuzzy + substring filter (prefix match > word-boundary match > substring > ordered subsequence).
    public var filteredItems: [Item] {
        let q = editor.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        var scored: [(item: Item, score: Int, order: Int)] = []
        for (idx, item) in items.enumerated() {
            let title = titleKey(item).lowercased()
            let id = item.id.lowercased()
            if let s = Self.matchScore(query: q, candidate: title) ?? Self.matchScore(query: q, candidate: id) {
                scored.append((item, s, idx))
            }
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.order < b.order
        }
        return scored.map(\.item)
    }

    private static func matchScore(query: String, candidate: String) -> Int? {
        if candidate == query { return 1000 }
        if candidate.hasPrefix(query) { return 800 - candidate.count }
        if candidate.contains(" \(query)") || candidate.contains("_\(query)") || candidate.contains("-\(query)") {
            return 600 - candidate.count
        }
        if candidate.contains(query) { return 400 - candidate.count }
        // Fuzzy subsequence match
        var qIdx = query.startIndex
        var consecutive = 0
        var bonus = 0
        for ch in candidate {
            if qIdx < query.endIndex && ch == query[qIdx] {
                consecutive += 1
                bonus += consecutive * 10
                qIdx = query.index(after: qIdx)
                if qIdx == query.endIndex {
                    return 100 + bonus - candidate.count
                }
            } else {
                consecutive = 0
            }
        }
        return nil
    }

    /// Visible slice of `filteredItems` starting at `scrollTopIndex` (so lists > `maxVisibleRows` scroll cleanly).
    public var visibleSlice: (items: [Item], startIndex: Int, totalCount: Int) {
        visibleSlice(maxRows: maxVisibleRows)
    }

    /// Visible slice bounded to at most `maxRows` (e.g. clamped to compact viewport height).
    public func visibleSlice(maxRows: Int) -> (items: [Item], startIndex: Int, totalCount: Int) {
        let all = filteredItems
        let total = all.count
        guard total > 0 else { return ([], 0, 0) }
        let safeRows = max(1, min(maxVisibleRows, maxRows))
        let clampedHighlight = max(0, min(total - 1, highlightedIndex))
        let maxTop = max(0, total - safeRows)
        var top = max(0, min(maxTop, scrollTopIndex))
        if clampedHighlight < top { top = clampedHighlight }
        if clampedHighlight >= top + safeRows { top = min(maxTop, clampedHighlight - safeRows + 1) }
        let end = min(total, top + safeRows)
        return (Array(all[top..<end]), top, total)
    }

    public mutating func reset() {
        editor.setText("", selectAll: false)
        highlightedIndex = 0
        scrollTopIndex = 0
    }

    public mutating func clampHighlightAndScroll() {
        let count = filteredItems.count
        if count == 0 {
            highlightedIndex = 0
            scrollTopIndex = 0
            return
        }
        let safeRows = max(1, maxVisibleRows)
        highlightedIndex = max(0, min(count - 1, highlightedIndex))
        let maxTop = max(0, count - safeRows)
        scrollTopIndex = max(0, min(maxTop, scrollTopIndex))
        if highlightedIndex < scrollTopIndex {
            scrollTopIndex = highlightedIndex
        } else if highlightedIndex >= scrollTopIndex + safeRows {
            scrollTopIndex = min(maxTop, highlightedIndex - safeRows + 1)
        }
    }

    public mutating func moveHighlight(by delta: Int) {
        let count = filteredItems.count
        guard count > 0 else { return }
        highlightedIndex = ((highlightedIndex + delta) % count + count) % count
        clampHighlightAndScroll()
    }

    public func highlightedItem() -> Item? {
        let list = filteredItems
        guard list.indices.contains(highlightedIndex) else { return nil }
        return list[highlightedIndex]
    }
}
