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

// MARK: - SliderGeometry

/// Single source of truth for horizontal slider thumb geometry.
///
/// Drawing maps value → thumb X and input maps pointer X → value through the same `travelPt`,
/// so pressing the center of a rendered thumb never moves it, at any value and any thumb width.
public struct SliderGeometry: Equatable, Sendable {
    public let trackMinX: CGFloat
    public let trackWidth: CGFloat
    public let knobWidthPt: CGFloat

    public init(trackRect: CGRect, knobWidthPt: CGFloat = SliderBehavior.defaultKnobWidthPt) {
        self.trackMinX = trackRect.minX
        self.trackWidth = trackRect.width
        self.knobWidthPt = max(0, knobWidthPt)
    }

    /// Distance the thumb travels between 0% and 100%.
    public var travelPt: CGFloat { max(1, trackWidth - knobWidthPt) }

    /// Leading edge of the thumb at `normalized` (`0...1`).
    public func knobMinX(normalized: Float) -> CGFloat {
        let n = normalized.isFinite ? max(0, min(1, normalized)) : 0
        return trackMinX + travelPt * CGFloat(n)
    }

    /// Center of the thumb at `normalized` (`0...1`).
    public func knobCenterX(normalized: Float) -> CGFloat {
        knobMinX(normalized: normalized) + knobWidthPt * 0.5
    }

    /// Inverse of `knobCenterX(normalized:)`, clamped to `0...1`.
    public func normalized(forPointerX xPt: CGFloat) -> Float {
        let raw = (xPt - trackMinX - knobWidthPt * 0.5) / travelPt
        return raw.isFinite ? Float(max(0, min(1, raw))) : 0
    }
}

// MARK: - SliderBehavior

/// Pure-`ZeroKitCore` headless slider state machine ("Base UI for Metal").
///
/// Owns clamping, snapping, single shared forward/inverse knob geometry (preventing endpoint click jumps),
/// drag tracking, Escape-to-cancel rollback, keyboard stepping (`←/→/↑/↓`, `Shift`, `Home`/`End`, `PageUp`/`PageDown`),
/// and VoiceOver increment/decrement — leaving 100% of Metal rendering to any app or copy-and-own skin.
public struct SliderBehavior: Equatable, Sendable {
    /// Rest thumb width of the native macOS 27 slider, shared by the built-in skins.
    public static let defaultKnobWidthPt: CGFloat = 20

    public let id: String
    public var value: Float
    public var range: ClosedRange<Float>
    public var step: Float
    /// `Shift` / `PageUp` / `PageDown` increment. Whenever it is smaller than `step`, `step` is used instead,
    /// so a large step always reaches the next snapped value.
    public var largeStep: Float
    public var knobWidthPt: CGFloat
    public var isDisabled: Bool
    /// Enables rubber-band visual overscroll past 0/1 endpoints (defaults to `false` on macOS matching
    /// live `NSSlider` strict track clamping, and `true` on iOS matching iOS 26 `UISlider`).
    public var allowsOverscroll: Bool
    public private(set) var isDragging: Bool = false
    /// Soft rubber-band horizontal visual overscroll (pt) while dragging past the 0/1 track endpoints.
    /// `value` remains strictly clamped to `range`; skins may offset the lifted glass lens visually by this amount.
    public private(set) var overscrollPt: CGFloat = 0
    /// Smoothed horizontal drag velocity (pt/s) for Liquid Glass velocity-stretch deformation; resets to 0 on release.
    public private(set) var dragVelocityPtPerSec: Float = 0
    private var valueBeforeDrag: Float?
    private var lastDragX: CGFloat = 0
    private var lastDragTime: Double = 0

    public init(
        id: String,
        value: Float,
        range: ClosedRange<Float> = 0...1,
        step: Float = 0.05,
        largeStep: Float? = nil,
        knobWidthPt: CGFloat = SliderBehavior.defaultKnobWidthPt,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.range = range
        self.step = max(0, step)
        let span = max(1e-6, range.upperBound - range.lowerBound)
        self.largeStep = max(self.step, largeStep ?? (span * 0.1))
        self.knobWidthPt = max(4, knobWidthPt)
        self.isDisabled = isDisabled
        #if os(macOS)
        self.allowsOverscroll = false
        #else
        self.allowsOverscroll = true
        #endif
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

    /// Shared forward/inverse thumb geometry for `trackRect`; skins with a custom thumb should draw from this.
    public func geometry(in trackRect: CGRect) -> SliderGeometry {
        SliderGeometry(trackRect: trackRect, knobWidthPt: knobWidthPt)
    }

    /// Forward geometry: computes the knob rect inside `trackRect` using `knobWidthPt`.
    public func knobRect(in trackRect: CGRect, knobHeightPt: CGFloat = 16) -> CGRect {
        let x = geometry(in: trackRect).knobMinX(normalized: normalized)
        return CGRect(x: x, y: trackRect.midY - knobHeightPt * 0.5, width: knobWidthPt, height: knobHeightPt)
    }

    /// Inverse geometry: maps a pointer X coordinate to normalized `[0, 1]` matching `knobRect(in:)`.
    /// Clicking the center of the knob at any position produces zero jump.
    public func normalizedValue(forPointerX xPt: CGFloat, in trackRect: CGRect) -> Float {
        geometry(in: trackRect).normalized(forPointerX: xPt)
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
        // A repeated pointer-down mid-drag must not replace the value a cancel rolls back to.
        if !isDragging { valueBeforeDrag = value }
        isDragging = true
        overscrollPt = 0
        dragVelocityPtPerSec = 0
        lastDragX = pointPt.x
        lastDragTime = ProcessInfo.processInfo.systemUptime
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
        let now = ProcessInfo.processInfo.systemUptime
        let dt = max(0.004, now - lastDragTime)
        let instVel = Float((pointPt.x - lastDragX) / CGFloat(dt))
        let clampedVel = max(-2400, min(2400, instVel.isFinite ? instVel : 0))
        dragVelocityPtPerSec = dragVelocityPtPerSec * 0.45 + clampedVel * 0.55
        lastDragX = pointPt.x
        lastDragTime = now
        let geom = geometry(in: trackRect)
        let minCenter = geom.knobCenterX(normalized: 0)
        let maxCenter = geom.knobCenterX(normalized: 1)
        if allowsOverscroll && pointPt.x < minCenter {
            let d = minCenter - pointPt.x
            overscrollPt = -6.0 * (1.0 - exp(-d / 24.0))
        } else if allowsOverscroll && pointPt.x > maxCenter {
            let d = pointPt.x - maxCenter
            overscrollPt = 6.0 * (1.0 - exp(-d / 24.0))
        } else {
            overscrollPt = 0
        }
        let n = geom.normalized(forPointerX: pointPt.x)
        return setNormalized(n, snapToStep: snapToStep)
    }

    /// Ends the active drag.
    ///
    /// - Release: `.committed`, with `valueChanged` measured against the pre-drag value.
    /// - `cancelled: true`: restores the pre-drag value and reports `.cancelled`.
    /// - No active drag: `.ignored`.
    @discardableResult
    public mutating func handlePointerUp(cancelled: Bool = false) -> InteractionResult {
        guard isDragging else { return .ignored }
        isDragging = false
        overscrollPt = 0
        dragVelocityPtPerSec = 0
        lastDragX = 0
        lastDragTime = 0
        let start = valueBeforeDrag ?? value
        valueBeforeDrag = nil
        let changed = abs(value - start) > 1e-6
        guard cancelled else { return .committed(valueChanged: changed) }
        value = start
        return .cancelled(valueChanged: changed)
    }

    /// Steps the slider by `delta` steps (positive = increment, negative = decrement; used by keyboard & VoiceOver).
    @discardableResult
    public mutating func stepBy(_ delta: Int, large: Bool = false) -> Bool {
        guard !isDisabled, delta != 0 else { return false }
        let unit = large ? max(step, largeStep) : (step > 0 ? step : (range.upperBound - range.lowerBound) * 0.05)
        let next = Self.clamp(value + Float(delta) * unit, to: range)
        let changed = abs(next - value) > 1e-6
        value = next
        return changed
    }

    /// Handles canonical slider keys (`←/→/↑/↓`, `Shift` large step, `Home`/`End`, `PageUp`/`PageDown`, `Escape` cancel drag).
    @discardableResult
    public mutating func handleKeyDown(_ event: KeyEvent, isFocused: Bool) -> Bool {
        if event.keyCode == 53 && isDragging { // Escape cancels an active drag, which may never have taken key focus
            handlePointerUp(cancelled: true)
            return true
        }
        guard isFocused, !isDisabled else { return false }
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
///
/// Owns the press → drag → commit lifecycle of a sliding switch. `state` changes only on commit;
/// skins display `dragProgress` while the thumb is being dragged and never mutate the behavior.
public struct ToggleBehavior: Equatable, Sendable {
    public let id: String
    public var state: CheckState
    public var isDisabled: Bool
    /// Enables rubber-band visual overscroll past off/on track ends (defaults to `false` on macOS
    /// matching live `NSSwitch` strict clamping, and `true` on iOS matching iOS 26 `UISwitch`).
    public var allowsOverscroll: Bool
    /// `true` from pointer-down until release or cancel.
    public private(set) var isPressed: Bool = false
    /// Live `0...1` thumb position while dragging; `nil` when the thumb should rest at `state`.
    public private(set) var dragProgress: Float?
    /// Soft rubber-band horizontal visual overscroll (pt) while dragging past off/on ends.
    public private(set) var overscrollPt: CGFloat = 0
    /// Smoothed horizontal drag velocity (pt/s) for Liquid Glass velocity-stretch deformation.
    public private(set) var dragVelocityPtPerSec: Float = 0
    private var drag = DragSession(thresholdPt: 3, axis: .horizontal)
    private var startOn = false
    private var lastDragX: CGFloat = 0
    private var lastDragTime: Double = 0

    /// `true` once a press has moved far enough horizontally to drag the thumb.
    public var isDragging: Bool { dragProgress != nil }

    public var isOn: Bool {
        get { state == .on }
        set { state = newValue ? .on : .off }
    }

    public init(
        id: String,
        state: CheckState = .off,
        isDisabled: Bool = false
    ) {
        self.id = id
        self.state = state
        self.isDisabled = isDisabled
        #if os(macOS)
        self.allowsOverscroll = false
        #else
        self.allowsOverscroll = true
        #endif
    }

    public init(
        id: String,
        isOn: Bool,
        isDisabled: Bool = false
    ) {
        self.init(id: id, state: isOn ? .on : .off, isDisabled: isDisabled)
    }

    @discardableResult
    public mutating func toggle() -> Bool {
        guard !isDisabled else { return false }
        state = (state == .on) ? .off : .on
        return true
    }

    /// Begins a press when `pointPt` hits `hitRect` (expanded by `hitPaddingPt`, clipped to `clipRect`).
    @discardableResult
    public mutating func handlePointerDown(
        at pointPt: CGPoint,
        hitRect: CGRect,
        clipRect: CGRect? = nil,
        hitPaddingPt: CGFloat = 4
    ) -> Bool {
        guard !isDisabled, !hitRect.isEmpty else { return false }
        var hit = hitRect.insetBy(dx: -hitPaddingPt, dy: -hitPaddingPt)
        if let clipRect { hit = hit.intersection(clipRect) }
        guard !hit.isNull, !hit.isEmpty, hit.contains(pointPt) else { return false }
        drag.begin(at: pointPt)
        startOn = isOn
        dragProgress = nil
        overscrollPt = 0
        dragVelocityPtPerSec = 0
        lastDragX = pointPt.x
        lastDragTime = ProcessInfo.processInfo.systemUptime
        isPressed = true
        return true
    }

    /// Moves the thumb, where `travelPt` is the distance it slides between off and on.
    /// Returns `true` when `dragProgress` changed.
    @discardableResult
    public mutating func handlePointerDrag(to pointPt: CGPoint, travelPt: CGFloat) -> Bool {
        guard isPressed, !isDisabled, drag.update(to: pointPt) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = max(0.004, now - lastDragTime)
        let instVel = Float((pointPt.x - lastDragX) / CGFloat(dt))
        let clampedVel = max(-2400, min(2400, instVel.isFinite ? instVel : 0))
        dragVelocityPtPerSec = dragVelocityPtPerSec * 0.45 + clampedVel * 0.55
        lastDragX = pointPt.x
        lastDragTime = now
        let effTravel = max(1, travelPt)
        let raw = (startOn ? 1 : 0) + drag.translation.width / effTravel
        if allowsOverscroll && raw < 0 {
            overscrollPt = -4.5 * (1.0 - exp(-(-raw * effTravel) / 18.0))
        } else if allowsOverscroll && raw > 1 {
            overscrollPt = 4.5 * (1.0 - exp(-((raw - 1) * effTravel) / 18.0))
        } else {
            overscrollPt = 0
        }
        let next = raw.isFinite ? Float(max(0, min(1, raw))) : (startOn ? 1 : 0)
        let changed = dragProgress != next
        dragProgress = next
        return changed
    }

    /// Ends the press: a tap flips the value it started from, a drag commits `dragProgress >= 0.5`,
    /// and a cancel (or a control disabled mid-press) leaves `state` untouched.
    @discardableResult
    public mutating func handlePointerUp(cancelled: Bool = false) -> InteractionResult {
        guard isPressed else { return .ignored }
        let next = dragProgress.map { $0 >= 0.5 } ?? !startOn
        isPressed = false
        dragProgress = nil
        overscrollPt = 0
        dragVelocityPtPerSec = 0
        lastDragX = 0
        lastDragTime = 0
        drag.end()
        guard !cancelled, !isDisabled else { return .cancelled(valueChanged: false) }
        let nextState: CheckState = next ? .on : .off
        let changed = nextState != state
        state = nextState
        return .committed(valueChanged: changed)
    }

    @discardableResult
    public mutating func handleKeyDown(_ event: KeyEvent, isFocused: Bool) -> Bool {
        if event.keyCode == 53 && isPressed { // Escape cancels an active press, focused or not
            handlePointerUp(cancelled: true)
            return true
        }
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
    /// `true` while a pointer/touch press or scrub gesture is active on the choice group.
    public private(set) var isPressed: Bool = false
    /// `true` once a press has crossed the horizontal drag threshold to scrub across segments.
    public private(set) var isDragging: Bool = false
    /// Live horizontal center (pt) of the lifted glass selection lens during drag-scrub; `nil` at rest.
    public private(set) var scrubCenterXPt: CGFloat? = nil
    /// Soft rubber-band horizontal visual overscroll (pt) when dragging past the leading/trailing segment.
    public private(set) var overscrollPt: CGFloat = 0
    /// Smoothed horizontal drag velocity (pt/s) for Liquid Glass droplet stretch; resets to 0 on release.
    public private(set) var dragVelocityPtPerSec: Float = 0
    /// Item ID currently pressed during an active pointer press/scrub; `nil` at rest.
    public private(set) var pressedItemID: String? = nil
    /// Index of the visually targeted segment: tracks `pressedItemID` immediately on press-and-hold
    /// (matching macOS 27.0.1 `NSSegmentedControl`), falling back to `selectedIndex` at rest.
    public var visualSelectedIndex: Int {
        if isPressed && !isDragging, let pid = pressedItemID,
           let idx = items.firstIndex(where: { $0.id == pid && !$0.isDisabled }) {
            return idx
        }
        return selectedIndex
    }
    private var selectedIDBeforeDrag: String? = nil
    private var dragStartPt: CGPoint = .zero
    private var lastDragX: CGFloat = 0
    private var lastDragTime: Double = 0
    private var typeahead = TypeaheadState()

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
        let currentID = itemID(forHitID: currentHitID) ?? selectedID
        guard items.lazy.filter({ !$0.isDisabled }).prefix(2).count == 2,
              var index = items.firstIndex(where: { $0.id == currentID }) else { return nil }
        let direction: CollectionMoveDirection = delta < 0 ? .left : .right
        for _ in 0..<abs(delta) {
            index = listIndex(from: index, moving: direction, orientation: nil) ?? index
        }
        return focus(index)
    }

    private func listIndex(from index: Int, moving direction: CollectionMoveDirection, orientation: ControlOrientation?) -> Int? {
        let items = items
        return CollectionNavigation.listIndex(
            from: index, moving: direction, count: items.count, orientation: orientation, loop: loop,
            isDisabled: { items[$0].isDisabled }
        )
    }

    private mutating func focus(_ index: Int) -> String {
        if activateOnFocus { select(index: index) }
        return hitID(forItemID: items[index].id)
    }

    /// Begins a press / drag-scrub session on a horizontal tab bar or segmented control.
    /// `segmentRects` must match `items` 1:1 in rendered screen coordinates (naturally RTL-safe).
    @discardableResult
    public mutating func handlePointerDown(
        at pointPt: CGPoint,
        segmentRects: [CGRect],
        trackRect: CGRect,
        clipRect: CGRect? = nil,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard segmentRects.count == items.count, !trackRect.isEmpty else { return false }
        var hitTrack = trackRect
        if let clipRect { hitTrack = hitTrack.intersection(clipRect) }
        guard !hitTrack.isNull, !hitTrack.isEmpty, hitTrack.contains(pointPt) else { return false }

        var hitIdx: Int? = nil
        for (i, r) in segmentRects.enumerated() where r.contains(pointPt) {
            hitIdx = i
            break
        }
        if hitIdx == nil {
            var bestDist = CGFloat.greatestFiniteMagnitude
            for (i, r) in segmentRects.enumerated() where !items[i].isDisabled {
                let d = abs(pointPt.x - r.midX)
                if d < bestDist { bestDist = d; hitIdx = i }
            }
        }
        guard let idx = hitIdx, !items[idx].isDisabled else { return false }
        if !isPressed {
            selectedIDBeforeDrag = selectedID
        }
        isPressed = true
        isDragging = false
        pressedItemID = items[idx].id
        scrubCenterXPt = nil
        overscrollPt = 0
        dragVelocityPtPerSec = 0
        dragStartPt = pointPt
        lastDragX = pointPt.x
        lastDragTime = now
        return true
    }

    /// Updates a live drag-scrub across segments, computing smooth `scrubCenterXPt`, velocity,
    /// rubber-band overscroll, and live `selectedID` handoff across enabled segments.
    @discardableResult
    public mutating func handlePointerDrag(
        to pointPt: CGPoint,
        segmentRects: [CGRect],
        trackRect: CGRect,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard isPressed, pointPt.x.isFinite, segmentRects.count == items.count, !segmentRects.isEmpty else { return false }
        if !isDragging && abs(pointPt.x - dragStartPt.x) >= 3.0 {
            isDragging = true
        }
        let dt = max(0.004, now - lastDragTime)
        let instVel = Float((pointPt.x - lastDragX) / CGFloat(dt))
        let clampedVel = max(-2400, min(2400, instVel.isFinite ? instVel : 0))
        dragVelocityPtPerSec = dragVelocityPtPerSec * 0.45 + clampedVel * 0.55
        lastDragX = pointPt.x
        lastDragTime = now

        guard isDragging else { return false }
        let minCenter = segmentRects.map(\.midX).min() ?? trackRect.minX
        let maxCenter = segmentRects.map(\.midX).max() ?? trackRect.maxX
        let clampedCenter: CGFloat
        if pointPt.x < minCenter {
            let d = minCenter - pointPt.x
            overscrollPt = -10.0 * (1.0 - exp(-d / 28.0))
            clampedCenter = minCenter
        } else if pointPt.x > maxCenter {
            let d = pointPt.x - maxCenter
            overscrollPt = 10.0 * (1.0 - exp(-d / 28.0))
            clampedCenter = maxCenter
        } else {
            overscrollPt = 0
            clampedCenter = pointPt.x
        }
        scrubCenterXPt = clampedCenter + overscrollPt

        var bestIdx: Int? = nil
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (i, r) in segmentRects.enumerated() where !items[i].isDisabled {
            let d = abs(pointPt.x - r.midX)
            if d < bestDist { bestDist = d; bestIdx = i }
        }
        if let idx = bestIdx {
            return select(index: idx)
        }
        return false
    }

    /// Commits or cancels an active press/drag-scrub gesture.
    @discardableResult
    public mutating func handlePointerUp(
        at pointPt: CGPoint? = nil,
        segmentRects: [CGRect] = [],
        cancelled: Bool = false
    ) -> InteractionResult {
        guard isPressed else { return .ignored }
        let wasDragging = isDragging
        let startID = selectedIDBeforeDrag ?? selectedID
        let tapTargetID = pressedItemID
        isPressed = false
        isDragging = false
        scrubCenterXPt = nil
        overscrollPt = 0
        dragVelocityPtPerSec = 0
        pressedItemID = nil
        selectedIDBeforeDrag = nil
        dragStartPt = .zero
        lastDragX = 0
        lastDragTime = 0
        if cancelled {
            let changed = (selectedID != startID)
            selectedID = startID
            return .cancelled(valueChanged: changed)
        }
        if !wasDragging, let tapID = tapTargetID {
            var releasedInside = true
            if let pt = pointPt, segmentRects.count == items.count,
               let idx = items.firstIndex(where: { $0.id == tapID }) {
                releasedInside = segmentRects[idx].insetBy(dx: -6, dy: -8).contains(pt)
            }
            if releasedInside {
                _ = select(id: tapID)
            }
        }
        return .committed(valueChanged: selectedID != startID)
    }

    /// Handles roving arrow keys (`←/→` or `↑/↓`), `Home`/`End`, `Space`/`Return`, `Escape` drag cancel,
    /// and buffered prefix typeahead timed by `now`. Returns the new focused hit ID if handled.
    public mutating func handleKeyDown(
        _ event: KeyEvent,
        focusedHitID: String?,
        isRTL: Bool = false,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) -> (handled: Bool, newFocusedHitID: String?) {
        if event.keyCode == 53 && isPressed {
            _ = handlePointerUp(cancelled: true)
            return (true, focusedHitID)
        }
        guard let focusedItemID = focusedHitID.flatMap({ itemID(forHitID: $0) }),
              let current = items.firstIndex(where: { $0.id == focusedItemID }) else {
            return (false, nil)
        }
        if let direction = CollectionNavigation.direction(forKeyCode: event.keyCode, isRTL: isRTL) {
            guard !direction.isPage, let target = listIndex(from: current, moving: direction, orientation: orientation) else {
                return (false, nil)
            }
            typeahead.reset()
            return (true, focus(target))
        }
        let items = items
        if let target = typeahead.handleKey(
            event, now: now, count: items.count, currentIndex: current,
            labelAt: { items[$0].label }, isDisabled: { items[$0].isDisabled }
        ) {
            return (true, focus(target))
        }
        if event.keyCode == 49 || event.keyCode == 36 { // Space / Return
            select(index: current)
            return (true, focusedHitID)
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

/// What `ComboboxBehavior.handleKeyDown` did with a key.
public enum ComboboxKeyResult: Equatable, Sendable {
    case ignored
    case handled
    /// Return was pressed on `items[itemIndex]`.
    case submit(itemIndex: Int)
}

/// Pure-`ZeroKitCore` headless searchable list/combobox state machine backed by `TextEditorState`
/// (full IME composition, caret editing, scored fuzzy+substring search, scrollable window, and keyboard nav).
///
/// Matches are scored once per change to the query, `items` or `titleKey`; drawing reads the cached `matchedIndices`.
public struct ComboboxBehavior<Item: Identifiable & Sendable>: Sendable where Item.ID == String {
    /// Editing the text re-filters and moves the highlight back to the best match.
    public var editor: TextEditorState {
        didSet {
            guard editor.text != matchedText else { return }
            rebuildMatches()
            highlightedIndex = 0
            scrollTopIndex = 0
        }
    }
    public var items: [Item] {
        didSet { rebuildMatches() }
    }
    public var titleKey: @Sendable (Item) -> String {
        didSet { rebuildMatches() }
    }
    /// Indices into `items` matching the query, best first (every item, in order, for an empty query).
    public private(set) var matchedIndices: [Int] = []
    private var matchedText = ""
    /// Position within `matchedIndices`.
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
        rebuildMatches()
    }

    public var query: String { editor.text }

    /// Items matching the query, best first. Builds an array; draw from `visibleRange(maxRows:)` and `match(at:)`.
    public var filteredItems: [Item] { matchedIndices.map { items[$0] } }

    /// The item at `position` within `matchedIndices`.
    public func match(at position: Int) -> Item { items[matchedIndices[position]] }

    /// Scored fuzzy + substring filter (prefix match > word-boundary match > substring > ordered subsequence).
    /// Clamps the highlight, so fewer results never leave it past the last match.
    private mutating func rebuildMatches() {
        defer { clampHighlightAndScroll() }
        matchedText = editor.text
        let q = matchedText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else {
            matchedIndices = Array(items.indices)
            return
        }
        var scored: [(index: Int, score: Int)] = []
        for (index, item) in items.enumerated() {
            if let score = Self.matchScore(query: q, candidate: titleKey(item).lowercased())
                ?? Self.matchScore(query: q, candidate: item.id.lowercased()) {
                scored.append((index, score))
            }
        }
        scored.sort { a, b in
            a.score != b.score ? a.score > b.score : a.index < b.index
        }
        matchedIndices = scored.map(\.index)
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

    /// Positions within `matchedIndices` to draw: at most `maxRows` (and `maxVisibleRows`), always including the highlight.
    public func visibleRange(maxRows: Int) -> Range<Int> {
        let total = matchedIndices.count
        guard total > 0 else { return 0..<0 }
        let rows = min(total, max(1, min(maxVisibleRows, maxRows)))
        let highlight = max(0, min(total - 1, highlightedIndex))
        var top = max(0, min(total - rows, scrollTopIndex))
        if highlight < top { top = highlight }
        if highlight >= top + rows { top = highlight - rows + 1 }
        return top..<(top + rows)
    }

    /// Visible slice of `filteredItems` starting at `scrollTopIndex` (so lists > `maxVisibleRows` scroll cleanly).
    public var visibleSlice: (items: [Item], startIndex: Int, totalCount: Int) {
        visibleSlice(maxRows: maxVisibleRows)
    }

    /// Visible slice bounded to at most `maxRows` (e.g. clamped to compact viewport height).
    public func visibleSlice(maxRows: Int) -> (items: [Item], startIndex: Int, totalCount: Int) {
        let range = visibleRange(maxRows: maxRows)
        return (range.map(match(at:)), range.lowerBound, matchedIndices.count)
    }

    public mutating func reset() {
        editor.setText("", selectAll: false)
        highlightedIndex = 0
        scrollTopIndex = 0
    }

    public mutating func clampHighlightAndScroll() {
        highlightedIndex = max(0, min(matchedIndices.count - 1, highlightedIndex))
        scrollTopIndex = visibleRange(maxRows: maxVisibleRows).lowerBound
    }

    public mutating func moveHighlight(by delta: Int) {
        let count = matchedIndices.count
        guard count > 0 else { return }
        highlightedIndex = ((highlightedIndex + delta) % count + count) % count
        clampHighlightAndScroll()
    }

    public func highlightedItem() -> Item? {
        matchedIndices.indices.contains(highlightedIndex) ? match(at: highlightedIndex) : nil
    }

    /// Handles list keys: Up/Down loop, Home/End and PageUp/PageDown clamp, and Return submits the highlighted item.
    ///
    /// Return first commits an active IME composition without submitting. Escape, Left/Right and typing are
    /// `.ignored`, since dismissal and text editing belong to the caller.
    public mutating func handleKeyDown(_ event: KeyEvent) -> ComboboxKeyResult {
        if event.keyCode == 36 {
            if editor.hasMarkedText {
                editor.unmarkText()
                return .handled
            }
            guard matchedIndices.indices.contains(highlightedIndex) else { return .ignored }
            return .submit(itemIndex: matchedIndices[highlightedIndex])
        }
        guard let direction = CollectionNavigation.direction(forKeyCode: event.keyCode),
              direction != .left, direction != .right else { return .ignored }
        if let target = CollectionNavigation.listIndex(
            from: highlightedIndex, moving: direction, count: matchedIndices.count, loop: true, pageRows: maxVisibleRows
        ) {
            highlightedIndex = target
            clampHighlightAndScroll()
        }
        return .handled
    }
}
