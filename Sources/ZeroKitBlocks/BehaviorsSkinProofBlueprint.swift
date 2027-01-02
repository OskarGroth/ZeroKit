import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

/// Copy-and-own Blueprint 18: one set of headless behaviors drawn by four radically different Metal skins.
///
/// Pure `ZeroKitCore` + `ZeroKitUI` (zero AppKit/UIKit/SwiftUI) — copy into your app via:
///   `swift run zerokit add behaviors-proof ./Sources/MyApp/Blocks`
///
/// A reverb instrument whose interaction state lives in exactly one place. Input in any column goes to the same
/// behaviors, so all four skins (Liquid Glass · Editorial · Studio Rack · Phosphor CRT) move in 120 Hz lockstep,
/// and Escape rolls every one of them back:
/// - `ToggleBehavior`: tap, drag over each skin's own thumb travel, Space
/// - `SliderBehavior`: drag with each skin's own thumb width (`20 / 12 / 28 / 16 pt`), arrows, Shift+arrows, VoiceOver
/// - `ChoiceGroupBehavior`: roving arrows, Home/End, typeahead, mirrored in RTL
/// - `SelectionModel` + `CollectionNavigation` + `TypeaheadState`: ⌘/⇧-click, ⇧-arrows, 500 ms buffered typeahead
///
/// Every skin's live GPU visualizer (refractive Liquid Glass sound-wave halo, Swiss impulse-response decay curve,
/// dual-channel amber VU bargraph, and P31 phosphor Lissajous vectorscope) reacts to the exact same state and
/// settles cleanly to `0 Hz` idle once springs rest.
public final class BehaviorsSkinProofBlueprint {
    public enum Skin: String, CaseIterable, Sendable {
        case glass, editorial, studio, crt

        /// Slider thumb width, shared by drawing and hit-testing through `SliderGeometry`.
        public var knobWidthPt: CGFloat {
            switch self {
            case .glass: SliderBehavior.defaultKnobWidthPt
            case .editorial: 12
            case .studio: 28
            case .crt: 16
            }
        }

        /// Drawn slider thumb height, used so interactive visibility matches the exact rendered thumb+track envelope.
        fileprivate var thumbHeightPt: CGFloat {
            switch self {
            case .glass: 16
            case .editorial: 12
            case .studio: 24
            case .crt: 20
            }
        }

        /// Distance the toggle thumb slides between off and on.
        public var toggleTravelPt: CGFloat {
            switch self {
            case .glass: MacOSControls.switchThumbTravelPt
            case .editorial: 16
            case .studio: 32
            case .crt: 22
            }
        }

        /// Inter-item spacing used for this skin's width tabs (shared by drawing and hit-testing).
        fileprivate var choiceGapPt: CGFloat {
            switch self {
            case .glass: 0
            case .editorial: 8
            case .studio: 5
            case .crt: 5
            }
        }
    }

    public enum Control: String, CaseIterable, Sendable {
        case reverb, level, width, space
    }

    /// Rects a skin actually drew, handed back to the behaviors for hit-testing. `.zero` while scrolled out of view.
    public struct Tracks: Equatable, Sendable {
        public var toggle: CGRect
        public var level: CGRect

        fileprivate func visible(for skin: Skin, normalizedLevel: Float, glassLift: Float, in clip: CGRect) -> Tracks {
            Tracks(
                toggle: toggle.intersection(clip).isEmpty ? .zero : toggle,
                level: BehaviorsSkinProofBlueprint.isSliderVisible(
                    for: skin, track: level, normalized: normalizedLevel, glassLift: glassLift, in: clip
                ) ? level : .zero
            )
        }
    }

    /// Exact drawn thumb size for a skin, matching `MacOSControls.macSlider`'s interpolated `LiftLayer` dimensions.
    private static func thumbSize(for skin: Skin, glassLift: Float) -> CGSize {
        if skin == .glass {
            let l = CGFloat(max(0, min(1, glassLift)))
            return CGSize(width: skin.knobWidthPt + 5.0 * l, height: skin.thumbHeightPt + 4.0 * l)
        }
        return CGSize(width: skin.knobWidthPt, height: skin.thumbHeightPt)
    }

    /// Exact visibility test for a slider: visible iff either the drawn track OR the exact current thumb rect intersects `clip`.
    private static func isSliderVisible(for skin: Skin, track: CGRect, normalized: Float, glassLift: Float, in clip: CGRect) -> Bool {
        guard !track.isEmpty, !clip.isNull, !clip.isEmpty else { return false }
        if !track.intersection(clip).isEmpty { return true }
        let geom = SliderGeometry(trackRect: track, knobWidthPt: skin.knobWidthPt)
        let sz = thumbSize(for: skin, glassLift: glassLift)
        let thumb = CGRect(x: geom.knobCenterX(normalized: normalized) - sz.width * 0.5, y: track.midY - sz.height * 0.5, width: sz.width, height: sz.height)
        return !thumb.intersection(clip).isEmpty
    }

    /// Interactive hit box around a drawn slider track, shared by hit registration and pointer routing.
    private static func levelHitRect(for skin: Skin, track: CGRect, glassLift: Float) -> CGRect {
        guard !track.isEmpty else { return .zero }
        let h = max(track.height, thumbSize(for: skin, glassLift: glassLift).height)
        return CGRect(x: track.minX - 4, y: track.midY - h * 0.5, width: track.width + 8, height: h)
    }

    public static let widths = ["Mono", "Stereo", "Wide"]
    public static let spaces = ["Cathedral", "Chamber", "Church", "Concert Hall", "Plate", "Spring"]

    // MARK: - The Only State

    public var reverb = ToggleBehavior(id: "reverb", isOn: true)
    /// Send level in decibels.
    public var level = SliderBehavior(id: "level", value: -12, range: -60...0, step: 1, largeStep: 6)
    public var width = ChoiceGroupBehavior(
        groupID: "width",
        items: widths.enumerated().map { .init(id: String($0.offset), label: $0.element) },
        selectedID: "1"
    )
    public var selection = SelectionModel<String>()
    private var typeahead = TypeaheadState()

    /// The host should move keyboard focus to this hit region, e.g. `canvasView.setKeyboardFocus(to:)`.
    public var onMoveFocus: ((String) -> Void)?

    /// Optional host wrapper invoked around each skin column during `draw(...)` (e.g. Showcase uses this
    /// to keep custom non-macOS skins isolated from global era styling while letting `.glass` morph).
    public var wrapSkinDraw: ((Skin, () -> Void) -> Void)?

    public var scrollY = ScrollAxisState()
    public let controlState = ControlStateStore()
    public private(set) var tracks: [Skin: Tracks] = [:]
    private var lastRawTracks: [Skin: Tracks] = [:]
    private var lastContentRows: [Skin: [CGRect]] = [:]
    private var lastHitRects: [String: CGRect] = [:]
    private var lastDrawScrollOffset: Float = 0
    private var lastLayoutMinY: CGFloat = 0
    private var lastGlassLift: Float = 0
    private var lastHandledFocusID: String?
    private var lastWidthFocusItemID: String?
    private var lastRenderedWidthItemIDs: [String] = ["0", "1", "2"]
    private var visibleHitIDs: Set<String> = []
    private var focusableWidthHitIDs: Set<String> = []
    private var activeSkin: Skin?
    private var lastBoundsPt: CGRect = .zero
    private var isRTL = false

    public init() {
        selection.select("Concert Hall")
    }

    public var levelText: String {
        String(format: "%.1f dB", level.value).replacingOccurrences(of: "-", with: "\u{2212}")
    }

    /// Space shown by single-value readouts: the focused one when several are selected.
    public var currentSpace: String {
        guard !selection.isEmpty else { return "No space" }
        if let focus = selection.focusID, selection.isSelected(focus) { return focus }
        return Self.spaces.first(where: selection.isSelected) ?? "No space"
    }

    private var currentSpaceIndex: Int? {
        guard !selection.isEmpty else { return nil }
        return Self.spaces.firstIndex(of: currentSpace)
    }

    // MARK: - Hit IDs

    /// `bsp_<skin>_<control>`, plus `_<index>` for one item of `width` or `space`.
    public static func hitID(_ skin: Skin, _ control: Control, _ index: Int? = nil) -> String {
        let group = "bsp_\(skin.rawValue)_\(control.rawValue)"
        return index.map { "\(group)_\($0)" } ?? group
    }

    /// Stable item-identity hit ID for a width choice (`bsp_<skin>_width_<item.id>` — identical to `hitID(..., index)` for the default `"0"..."2"` items).
    private static func widthHitID(_ skin: Skin, itemID: String) -> String {
        "bsp_\(skin.rawValue)_width_\(itemID)"
    }

    private static func parse(_ id: String) -> (skin: Skin, control: Control, index: Int?, itemID: String?)? {
        let parts = id.split(separator: "_", maxSplits: 3, omittingEmptySubsequences: false)
        guard (3...4).contains(parts.count), parts[0] == "bsp",
              let skin = Skin(rawValue: String(parts[1])), let control = Control(rawValue: String(parts[2])) else { return nil }
        if parts.count == 3 {
            return (skin, control, nil, nil)
        }
        let suffix = String(parts[3])
        switch control {
        case .width:
            return (skin, control, Int(suffix), suffix)
        case .space:
            guard let idx = Int(suffix) else { return nil }
            return (skin, control, idx, nil)
        case .reverb, .level:
            return nil
        }
    }

    // MARK: - Input → Behaviors (Skin-Agnostic)

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        let scrolling = scrollY.step(dt: dt)
        return controlState.step(dt: dt, reduceMotion: reduceMotion) || scrolling
    }

    /// Clicks on tabs and rows, plus keyboard and VoiceOver activation of the toggle.
    @discardableResult
    public func handleAction(id: String, modifiers: KeyModifiers = []) -> Bool {
        guard visibleHitIDs.contains(id), let part = Self.parse(id) else { return false }
        switch (part.control, part.index) {
        case (.reverb, _):
            reverb.toggle()
        case (.width, _):
            lastHandledFocusID = nil
            lastWidthFocusItemID = nil
            if let itemID = part.itemID,
               let liveIdx = width.items.firstIndex(where: { $0.id == itemID && !$0.isDisabled }) {
                width.select(index: liveIdx)
            } else {
                return false
            }
        case (.space, let index?):
            lastHandledFocusID = nil
            selection.handleClick(
                index: index, count: Self.spaces.count, modifiers: modifiers,
                idAt: { Self.spaces[$0] }, indexOf: Self.spaces.firstIndex
            )
        default:
            return part.control == .level
        }
        return true
    }

    @discardableResult
    public func handleSliderStep(id: String, delta: Int) -> Bool {
        guard visibleHitIDs.contains(id), Self.parse(id)?.control == .level else { return false }
        level.stepBy(delta)
        return true
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        cancelLiveDrag()
        for skin in Skin.allCases {
            guard let track = tracks[skin] else { continue }
            if reverb.handlePointerDown(at: pointPt, hitRect: track.toggle, clipRect: lastBoundsPt, hitPaddingPt: 0) {
                activeSkin = skin
                return true
            }
            var slider = level
            slider.knobWidthPt = skin.knobWidthPt
            if slider.handlePointerDown(
                at: pointPt, trackRect: track.level, viewportClip: lastBoundsPt,
                hitPaddingX: 4, hitPaddingY: max(0, (Self.thumbSize(for: skin, glassLift: lastGlassLift).height - track.level.height) * 0.5)
            ) {
                level = slider
                activeSkin = skin
                return true
            }
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        if (reverb.isPressed && reverb.isDisabled) || (level.isDragging && level.isDisabled) {
            cancelLiveDrag()
            return
        }
        guard let skin = activeSkin, let track = tracks[skin] else { return }
        reverb.handlePointerDrag(to: pointPt, travelPt: skin.toggleTravelPt)
        level.handlePointerDrag(to: pointPt, trackRect: track.level)
    }

    public func handlePointerUp(cancelled: Bool = false) {
        activeSkin = nil
        reverb.handlePointerUp(cancelled: cancelled || reverb.isDisabled)
        level.handlePointerUp(cancelled: cancelled || level.isDisabled)
    }

    /// Rolls back the live toggle or slider drag, if any; the eventual pointer-up then commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        guard reverb.isPressed || level.isDragging else { return false }
        handlePointerUp(cancelled: true)
        return true
    }

    /// Routes a key to the behavior behind `focusedID`; Escape cancels a live drag whatever has focus.
    @discardableResult
    public func handleKeyDown(
        _ event: KeyEvent,
        focusedID: String?,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        if event.keyCode == 53 { return cancelLiveDrag() }
        guard event.modifiers.isDisjoint(with: [.command, .control]) else { return false }
        if let id = focusedID, id != lastHandledFocusID {
            lastHandledFocusID = nil
            lastWidthFocusItemID = nil
        }
        reconcileWidthSelection()
        let effectiveID = resolvedFocusedID(focusedID)
        let parsed = effectiveID.flatMap(Self.parse)
        let useHostIndex = (onMoveFocus != nil) || (focusedID != lastHandledFocusID)
        // Allow PageUp/PageDown to scroll stacked layouts whenever the blueprint is visible and
        // the key is not owned by an on-screen slider or mid-list row (including short viewports where no control is visible yet).
        if (event.keyCode == 116 || event.keyCode == 121),
           !lastBoundsPt.isEmpty, scrollY.maxOffset > 0 {
            let ownedByOnScreenControl: Bool
            if let eff = effectiveID, let f = parsed, visibleHitIDs.contains(eff) {
                ownedByOnScreenControl = (f.control == .level && !level.isDisabled) || f.control == .space
            } else {
                ownedByOnScreenControl = false
            }
            if !ownedByOnScreenControl && (focusedID == nil || parsed != nil) {
                let step = Float(max(1, lastBoundsPt.height * 0.8))
                scrollY.snapToTarget(scrollY.offset + (event.keyCode == 121 ? step : -step))
                reconcileVisibleHitsAfterScroll()
                return true
            }
        }
        guard let id = focusedID, let focused = parsed, let eff = effectiveID, visibleHitIDs.contains(eff) else { return false }
        switch focused.control {
        case .reverb:
            return reverb.handleKeyDown(event, isFocused: true)
        case .level:
            return level.handleKeyDown(event, isFocused: true)
        case .width:
            guard !width.items.isEmpty else { return false }
            let currentIdx = focused.itemID.flatMap { itemID in width.items.firstIndex(where: { $0.id == itemID }) } ?? width.selectedIndex
            let current = width.hitID(forItemID: width.items[currentIdx].id)
            // Temporarily mask horizontally clipped segments (< 6x6 pt visible) in-place when cached layout
            // matches the current items so ChoiceGroupBehavior skips them while preserving typeahead.
            let savedDisabled = width.items.map(\.isDisabled)
            let layoutMatchesItems = (width.items.map(\.id) == lastRenderedWidthItemIDs)
            if layoutMatchesItems {
                for i in width.items.indices where !focusableWidthHitIDs.contains(Self.widthHitID(focused.skin, itemID: width.items[i].id)) {
                    width.items[i].isDisabled = true
                }
            }
            let result = width.handleKeyDown(event, focusedHitID: current, isRTL: isRTL, now: now)
            for i in savedDisabled.indices where width.items.indices.contains(i) {
                width.items[i].isDisabled = savedDisabled[i]
            }
            let nextFocusIdx = result.newFocusedHitID.flatMap { nextHit in
                width.items.firstIndex(where: { width.hitID(forItemID: $0.id) == nextHit })
            }
            if result.handled {
                lastHandledFocusID = id
                lastWidthFocusItemID = nextFocusIdx.map { width.items[$0].id } ?? width.selectedID
            }
            if let nextIdx = nextFocusIdx {
                onMoveFocus?(Self.widthHitID(focused.skin, itemID: width.items[nextIdx].id))
            } else if result.handled {
                onMoveFocus?(Self.widthHitID(focused.skin, itemID: width.items[width.selectedIndex].id))
            }
            return result.handled || Self.isTyping(event)
        case .space:
            if let dir = CollectionNavigation.direction(forKeyCode: event.keyCode), dir == .left || dir == .right {
                typeahead.reset()
                return true
            }
            // Allow PageUp at row 0 and PageDown at the last row to scroll the outer blueprint in stacked layouts;
            // at the terminal scroll boundary, consume without re-revealing the unchanged row.
            if event.keyCode == 116 || event.keyCode == 121 {
                let activeSpaceIdx = (useHostIndex ? focused.index : nil) ?? selection.focusID.flatMap(Self.spaces.firstIndex)
                let atTopRow = event.keyCode == 116 && activeSpaceIdx == 0
                let atBottomRow = event.keyCode == 121 && activeSpaceIdx == Self.spaces.count - 1
                if atTopRow || atBottomRow {
                    typeahead.reset()
                    if scrollY.maxOffset > 0 {
                        let step = Float(max(1, lastBoundsPt.height * 0.8))
                        scrollY.snapToTarget(scrollY.offset + (event.keyCode == 121 ? step : -step))
                        reconcileVisibleHitsAfterScroll()
                    }
                    return true
                }
            }
            let savedSelection = selection
            guard handleSpaceKey(event, skin: focused.skin, focusedIndex: useHostIndex ? focused.index : nil, now: now) else { return Self.isTyping(event) }
            if let index = selection.focusID.flatMap(Self.spaces.firstIndex) {
                let targetID = Self.hitID(focused.skin, .space, index)
                if revealRow(skin: focused.skin, index: index) {
                    lastHandledFocusID = id
                    visibleHitIDs.insert(targetID)
                    onMoveFocus?(targetID)
                } else {
                    // Target row cannot be scrolled into the effective parent clip; roll back selection so selection and focus stay in sync.
                    selection = savedSelection
                }
            } else {
                lastHandledFocusID = id
            }
            return true
        }
    }

    private func handleSpaceKey(_ event: KeyEvent, skin: Skin, focusedIndex: Int?, now: Double) -> Bool {
        let spaces = Self.spaces
        let currentIndex = focusedIndex.flatMap { spaces.indices.contains($0) ? $0 : nil }
            ?? selection.focusID.flatMap(spaces.firstIndex)
        if let direction = CollectionNavigation.direction(forKeyCode: event.keyCode) {
            typeahead.reset()
            guard direction != .left, direction != .right else { return true }
            if let idx = currentIndex, spaces[idx] != selection.focusID {
                // Reconcile Tab-entered host focus (e.g. first visible row when selection was clipped) before moving.
                if let next = CollectionNavigation.listIndex(from: idx, moving: direction, count: spaces.count) {
                    if event.modifiers.contains(.shift) {
                        selection.select(spaces[idx])
                        selection.handleClick(index: next, count: spaces.count, modifiers: [.shift], idAt: { spaces[$0] }, indexOf: spaces.firstIndex)
                    } else {
                        selection.select(spaces[next])
                    }
                }
            } else {
                selection.moveFocus(
                    direction, count: spaces.count, extendSelection: event.modifiers.contains(.shift),
                    idAt: { spaces[$0] }, indexOf: spaces.firstIndex
                )
            }
            return true
        }
        if let match = typeahead.handleKey(
            event, now: now, count: spaces.count, currentIndex: currentIndex,
            labelAt: { spaces[$0] },
            isDisabled: { self.revealOffset(skin: skin, index: $0) == nil }
        ) {
            selection.select(spaces[match])
            return true
        }
        guard event.keyCode == 49 || event.keyCode == 36 else { return false }
        selection.select(spaces[currentIndex ?? 0])
        return true
    }

    /// Updates `tracks`, `visibleHitIDs`, and `focusableWidthHitIDs` immediately after any keyboard scroll
    /// using cached layout geometry from the last draw, keeping still-visible pointer & keyboard targets accurate,
    /// using exact track+thumb visibility for sliders, and cancelling any live drag that scrolled out of view.
    private func reconcileVisibleHitsAfterScroll() {
        let deltaY = CGFloat(lastDrawScrollOffset - scrollY.offset)
        visibleHitIDs.removeAll(keepingCapacity: true)
        focusableWidthHitIDs.removeAll(keepingCapacity: true)
        // Recompute shifted pointer tracks with exact slider track+thumb visibility
        for skin in Skin.allCases {
            guard let raw = lastRawTracks[skin] else { continue }
            let shifted = Tracks(
                toggle: raw.toggle.isEmpty ? .zero : raw.toggle.offsetBy(dx: 0, dy: deltaY),
                level: raw.level.isEmpty ? .zero : raw.level.offsetBy(dx: 0, dy: deltaY)
            )
            let vis = shifted.visible(for: skin, normalizedLevel: level.normalized, glassLift: lastGlassLift, in: lastBoundsPt)
            tracks[skin] = vis
            if !vis.toggle.isEmpty { visibleHitIDs.insert(Self.hitID(skin, .reverb)) }
            if !vis.level.isEmpty { visibleHitIDs.insert(Self.hitID(skin, .level)) }
        }
        if !lastBoundsPt.isEmpty {
            for (id, rect) in lastHitRects {
                guard let part = Self.parse(id), part.control == .width || part.control == .space else { continue }
                let shifted = rect.offsetBy(dx: 0, dy: deltaY)
                let vis = shifted.intersection(lastBoundsPt)
                guard !vis.isNull && !vis.isEmpty else { continue }
                visibleHitIDs.insert(id)
                if part.control == .width,
                   let itemID = part.itemID,
                   let item = width.items.first(where: { $0.id == itemID }), !item.isDisabled,
                   vis.width >= 6 && vis.height >= 6 {
                    focusableWidthHitIDs.insert(id)
                }
            }
        }
        if let active = activeSkin {
            let activeID = Self.hitID(active, reverb.isPressed ? .reverb : .level)
            if !visibleHitIDs.contains(activeID) {
                cancelLiveDrag()
            }
        }
    }

    /// Reconciles `width.selectedID` if the previously selected choice item was removed from `width.items`.
    /// Preserves the existing selection when items are merely disabled so re-enabling restores it intact.
    private func reconcileWidthSelection() {
        guard !width.items.isEmpty else { return }
        if !width.items.contains(where: { $0.id == width.selectedID }) {
            width.selectedID = (width.items.first(where: { !$0.isDisabled }) ?? width.items[0]).id
        }
        if let tracked = lastWidthFocusItemID, !width.items.contains(where: { $0.id == tracked }) {
            lastWidthFocusItemID = nil
        }
    }

    /// Resolves the effective focus ID shared by `draw` and `handleKeyDown`, preserving keyboard navigation when
    /// `onMoveFocus` is not wired.
    private func resolvedFocusedID(_ focusedID: String?) -> String? {
        guard let id = focusedID, let focused = Self.parse(id) else { return focusedID }
        let useHostIndex = (onMoveFocus != nil) || (id != lastHandledFocusID)
        if !useHostIndex, focused.control == .space, let idx = selection.focusID.flatMap(Self.spaces.firstIndex) {
            return Self.hitID(focused.skin, .space, idx)
        }
        if !useHostIndex, focused.control == .width {
            let itemID = lastWidthFocusItemID ?? width.selectedID
            if width.items.contains(where: { $0.id == itemID }) {
                return Self.widthHitID(focused.skin, itemID: itemID)
            }
        }
        return id
    }

    /// Computes the exact Float-representable scroll offset that brings `index` into `lastBoundsPt`
    /// with at least `6×6 pt` visible (matching `FocusCoordinator`), or `nil` if unreachable under parent clipping.
    private func revealOffset(skin: Skin, index: Int) -> Float? {
        guard let rows = lastContentRows[skin], rows.indices.contains(index), !lastBoundsPt.isEmpty else { return nil }
        let contentRow = rows[index]
        let spareH = max(0, lastBoundsPt.height - contentRow.height)
        let pad: CGFloat = min(8, spareH * 0.5)
        var offset = CGFloat(scrollY.offset)
        let screenMinY = lastLayoutMinY + contentRow.minY - offset
        let screenMaxY = lastLayoutMinY + contentRow.maxY - offset
        if contentRow.height >= lastBoundsPt.height {
            // Row is taller than the effective clip: align its leading edge deterministically without oscillating.
            offset = max(0, lastLayoutMinY + contentRow.minY - lastBoundsPt.minY)
        } else if screenMinY < lastBoundsPt.minY + pad {
            offset = max(0, lastLayoutMinY + contentRow.minY - (lastBoundsPt.minY + pad))
        } else if screenMaxY > lastBoundsPt.maxY - pad {
            offset = min(CGFloat(scrollY.maxOffset), lastLayoutMinY + contentRow.maxY - (lastBoundsPt.maxY - pad))
        }
        let clampedOffsetF = Float(min(CGFloat(scrollY.maxOffset), max(0, offset)))
        let candidateOffset = CGFloat(clampedOffsetF)
        let finalRect = CGRect(x: contentRow.minX, y: lastLayoutMinY + contentRow.minY - candidateOffset, width: contentRow.width, height: contentRow.height)
        let visible = finalRect.intersection(lastBoundsPt)
        guard !visible.isNull && visible.width >= 6 && visible.height >= 6 else { return nil }
        return clampedOffsetF
    }

    /// Keeps keyboard-focused list rows scrolled inside the visible clip rect in stacked layouts.
    /// Uses `snapToTarget` so trailing trackpad momentum cannot undo the reveal.
    @discardableResult
    private func revealRow(skin: Skin, index: Int) -> Bool {
        guard let clampedOffsetF = revealOffset(skin: skin, index: index) else { return false }
        scrollY.snapToTarget(clampedOffsetF)
        reconcileVisibleHitsAfterScroll()
        return true
    }

    /// Letters that match nothing are still consumed: the host would otherwise start a second typeahead query with them.
    private static func isTyping(_ event: KeyEvent) -> Bool {
        var probe = TypeaheadState()
        return probe.append(event, now: 0)
    }

    // MARK: - Layout

    /// Every skin fills the same slots, so the columns compare line by line.
    private struct Slots {
        let column, hero, toggle, level, choice, list: CGRect

        static func heightPt(scale s: CGFloat, rowPt: CGFloat) -> CGFloat { 140 + (44 + 68 + 32) * s + rowPt * CGFloat(spaces.count) }

        init(origin: CGPoint, width: CGFloat, scale s: CGFloat, rowPt: CGFloat) {
            column = CGRect(x: origin.x, y: origin.y, width: width, height: Self.heightPt(scale: s, rowPt: rowPt))
            let pad: CGFloat = width < 245 ? 12 : 16
            let x = column.minX + pad, w = column.width - pad * 2
            hero = CGRect(x: x, y: column.minY + 10, width: w, height: 72)
            toggle = CGRect(x: x, y: hero.maxY + 10, width: w, height: 44 * s)
            level = CGRect(x: x, y: toggle.maxY, width: w, height: 68 * s)
            choice = CGRect(x: x, y: level.maxY + 16, width: w, height: 32 * s)
            list = CGRect(x: x, y: choice.maxY + 16, width: w, height: rowPt * CGFloat(spaces.count))
        }

        func row(_ index: Int) -> CGRect {
            let h = list.height / CGFloat(spaces.count)
            return CGRect(x: list.minX, y: list.minY + h * CGFloat(index), width: list.width, height: h)
        }

        func segment(_ position: CGFloat, count: Int, gapPt: CGFloat, in ctx: RenderContext) -> CGRect {
            let n = max(1, count)
            let w = (choice.width - gapPt * CGFloat(n - 1)) / CGFloat(n)
            return ctx.rtlRect(CGRect(x: choice.minX + (w + gapPt) * position, y: choice.minY, width: w, height: choice.height), in: choice)
        }

        /// `size` centered vertically at the trailing edge of the toggle row.
        func toggleTrack(_ size: CGSize, insetPt: CGFloat = 0, in ctx: RenderContext) -> CGRect {
            ctx.rtlRect(CGRect(
                x: toggle.maxX - insetPt - size.width, y: (toggle.midY - size.height * 0.5).rounded(), width: size.width, height: size.height
            ), in: toggle)
        }

        /// Exact drawn toggle track rect for each skin, shared between pre-draw cancellation checks and rendering.
        func toggleRect(for skin: Skin, in ctx: RenderContext) -> CGRect {
            switch skin {
            case .glass: toggleTrack(MacOSControls.switchTrackSizePt, insetPt: 12, in: ctx)
            case .editorial: toggleTrack(CGSize(width: 24 + Skin.editorial.toggleTravelPt, height: 24), in: ctx)
            case .studio: toggleTrack(CGSize(width: 24 + Skin.studio.toggleTravelPt + 4, height: 28), in: ctx)
            case .crt: toggleTrack(CGSize(width: 26 + Skin.crt.toggleTravelPt + 6, height: 24), in: ctx)
            }
        }

        /// Non-overlapping caption rect for the toggle label, reserving the switch track (and Studio LED) in LTR & RTL.
        func toggleLabelRect(for skin: Skin, in ctx: RenderContext) -> CGRect {
            let leadInset: CGFloat = skin == .glass ? 12 : 0
            let reservedTrailing: CGFloat
            switch skin {
            case .glass: reservedTrailing = MacOSControls.switchTrackSizePt.width + 20
            case .editorial: reservedTrailing = 24 + Skin.editorial.toggleTravelPt + 8
            case .studio: reservedTrailing = 24 + Skin.studio.toggleTravelPt + 4 + 26
            case .crt: reservedTrailing = 26 + Skin.crt.toggleTravelPt + 6 + 8
            }
            let w = max(0, toggle.width - leadInset - reservedTrailing)
            return ctx.rtlRect(CGRect(x: toggle.minX + leadInset, y: toggle.minY, width: w, height: toggle.height), in: toggle)
        }

        /// Exact drawn slider track rect for each skin, shared between pre-draw cancellation checks and rendering.
        func levelTrackRect(for skin: Skin) -> CGRect {
            switch skin {
            case .glass: CGRect(x: level.minX + 12, y: level.maxY - 28 + 5, width: level.width - 24, height: 6)
            case .editorial: CGRect(x: level.minX, y: level.maxY - 17, width: level.width, height: 2)
            case .studio: CGRect(x: level.minX, y: level.maxY - 21, width: level.width, height: 6)
            case .crt: CGRect(x: level.minX, y: level.maxY - 20, width: level.width, height: 8)
            }
        }
    }

    // MARK: - Behaviors → Skins

    /// Read-only values every skin draws from. Skins never see the behaviors' mutating API.
    private struct Frame {
        let slots: Slots
        /// Animated `0...1` toggle thumb position.
        let toggle: Float
        /// Animated `0...1` normalized send level for live meters/curves.
        let levelVis: Float
        /// Animated `0...1` active acoustic energy (`levelVis * toggle`, or `0` when no space is selected).
        var energy: Float { spaceIndex == nil ? 0 : levelVis * toggle }
        /// Resolved `0...1` Liquid Glass slider `LiftLayer` inflation matching `MacOSControls.macSlider`.
        let glassLift: Float
        /// Animated tab indicator position (`0 ..< width.items.count`).
        let widthTabPosition: CGFloat
        /// Animated acoustic stereo spread (`0 = Mono`, `1 = Stereo`, `2 = Wide`), keyed by semantic choice ID.
        let widthAcoustic: CGFloat
        let spaceIndex: Int?
        let hoveredID: String?
        let focused: (skin: Skin, control: Control, index: Int?, itemID: String?)?

        func isFocused(_ skin: Skin, _ control: Control) -> Bool { focused?.skin == skin && focused?.control == control }
        func isFocusedWidth(_ skin: Skin, itemID: String, selectedID: String) -> Bool {
            guard isFocused(skin, .width) else { return false }
            if let focusedItemID = focused?.itemID { return focusedItemID == itemID }
            return itemID == selectedID
        }
        func isFocusedSpace(_ skin: Skin, index: Int, space: String, selectionFocusID: String?) -> Bool {
            guard isFocused(skin, .space) else { return false }
            if let focusedIdx = focused?.index { return focusedIdx == index }
            return space == selectionFocusID
        }
    }

    public func draw(into ctx: RenderContext, boundsPt: CGRect, hoveredID: String? = nil, focusedID: String? = nil) {
        if let id = focusedID, id != lastHandledFocusID {
            lastHandledFocusID = nil
            lastWidthFocusItemID = nil
        }
        reconcileWidthSelection()
        lastBoundsPt = boundsPt
        isRTL = ctx.isRTL
        let textScale = CGFloat(max(1, min(1.6, ctx.textScale)))
        let gap: CGFloat = boundsPt.width >= 960 * textScale ? 12 : 16
        let headerH = 54 * textScale
        // 4-up side-by-side at wide desktop width, 2x2 at medium width, 1-up stacked at narrow / large Dynamic Type
        let columns: Int
        if boundsPt.width >= 940 * textScale {
            columns = 4
        } else if boundsPt.width >= 640 * textScale {
            columns = 2
        } else {
            columns = 1
        }
        let rows = (Skin.allCases.count + columns - 1) / columns
        let columnW = (boundsPt.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        // Rows take up spare height in single-row desktop layout
        let spare = rows == 1 ? (boundsPt.height - headerH - Slots.heightPt(scale: textScale, rowPt: 0)) / CGFloat(Self.spaces.count) : 0
        let rowPt = max(28 * textScale, min(36 * textScale, spare.rounded(.down)))
        let columnH = Slots.heightPt(scale: textScale, rowPt: rowPt)
        let contentH = headerH + columnH * CGFloat(rows) + gap * CGFloat(max(0, rows - 1))
        let rawClip = ctx.activeClipPt?.intersection(boundsPt) ?? boundsPt
        let visibleClip = (rawClip.isNull || rawClip.isEmpty) ? CGRect.zero : rawClip
        if !visibleClip.isEmpty {
            let effectiveViewportH = max(0, visibleClip.maxY - boundsPt.minY)
            scrollY.updateExtents(content: Float(contentH), viewport: Float(effectiveViewportH))
        }
        let scrollOffsetPt = CGFloat(scrollY.offset)
        lastDrawScrollOffset = scrollY.offset
        lastLayoutMinY = boundsPt.minY
        let top = boundsPt.minY - scrollOffsetPt
        lastBoundsPt = visibleClip

        // Precompute skin slots so a drag whose control scrolled/resized out of view cancels BEFORE any skin renders.
        var skinSlots: [(skin: Skin, slots: Slots)] = []
        skinSlots.reserveCapacity(Skin.allCases.count)
        lastContentRows.removeAll(keepingCapacity: true)
        var slotsBySkin: [Skin: Slots] = [:]
        for (index, skin) in Skin.allCases.enumerated() {
            let col = index % columns
            let row = index / columns
            let origin = CGPoint(
                x: boundsPt.minX + (columnW + gap) * CGFloat(col),
                y: top + headerH + (columnH + gap) * CGFloat(row)
            )
            let slots = Slots(origin: origin, width: columnW, scale: textScale, rowPt: rowPt)
            skinSlots.append((skin, slots))
            slotsBySkin[skin] = slots
            // Store scroll-invariant content-space row rects for exact multi-key navigation before redraw.
            lastContentRows[skin] = Self.spaces.indices.map { i in
                let r = slots.row(i)
                return CGRect(x: r.minX, y: r.minY + scrollOffsetPt - boundsPt.minY, width: r.width, height: r.height)
            }
        }
        if let active = activeSkin, let activeSlots = slotsBySkin[active] {
            let isDisabledDrag = (reverb.isPressed && reverb.isDisabled) || (level.isDragging && level.isDisabled)
            let precheckLift: Float = (!level.isDisabled && !ctx.suppressesGlassLiftLens)
                ? controlState.resolveLift(id: level.id, isLifted: level.isDragging, reduceMotion: ctx.reduceMotion)
                : 0
            let isVisible: Bool
            if isDisabledDrag {
                isVisible = false
            } else if reverb.isPressed {
                isVisible = !activeSlots.toggleRect(for: active, in: ctx).intersection(visibleClip).isEmpty
            } else {
                isVisible = Self.isSliderVisible(
                    for: active, track: activeSlots.levelTrackRect(for: active),
                    normalized: level.normalized, glassLift: precheckLift, in: visibleClip
                )
            }
            if !isVisible {
                cancelLiveDrag()
            }
        }

        // Always update the lift spring target even when disabled so re-enabling never resurrects a stale lifted thumb.
        let resolvedLift = controlState.resolveLift(id: level.id, isLifted: level.isDragging && !level.isDisabled, reduceMotion: ctx.reduceMotion)
        let glassLift: Float = (!level.isDisabled && !ctx.suppressesGlassLiftLens) ? resolvedLift : 0
        lastGlassLift = glassLift

        let toggleVal = controlState.resolveSwitchProgress(
            id: reverb.id, isOn: reverb.isOn, dragProgress: reverb.dragProgress, reduceMotion: ctx.reduceMotion
        )
        let levelVisVal = controlState.spring(
            id: "bsp_level_vis", target: level.normalized, response: 0.16, dampingFraction: 0.90,
            reduceMotion: ctx.reduceMotion || level.isDragging
        )
        let maxWidthIdx = max(0, width.items.count - 1)
        let rawWidthTabPos = CGFloat(controlState.spring(
            id: width.groupID, target: Float(min(width.selectedIndex, maxWidthIdx)), response: 0.26, dampingFraction: 0.88, reduceMotion: ctx.reduceMotion
        ))
        let widthTabPos = max(0, min(CGFloat(maxWidthIdx), rawWidthTabPos))
        let acousticTarget: Float
        switch width.selectedID {
        case "0": acousticTarget = 0
        case "1": acousticTarget = 1
        case "2": acousticTarget = 2
        default: acousticTarget = maxWidthIdx > 0 ? Float(min(width.selectedIndex, maxWidthIdx)) / Float(maxWidthIdx) * 2.0 : 1.0
        }
        let widthAcoustic = max(0, min(2, CGFloat(controlState.spring(
            id: "bsp_width_acoustic", target: acousticTarget, response: 0.26, dampingFraction: 0.88, reduceMotion: ctx.reduceMotion
        ))))
        let spIdx = currentSpaceIndex
        let parsedFocus = resolvedFocusedID(focusedID).flatMap(Self.parse)

        visibleHitIDs.removeAll(keepingCapacity: true)
        focusableWidthHitIDs.removeAll(keepingCapacity: true)
        lastHitRects.removeAll(keepingCapacity: true)
        ctx.withClip(boundsPt) {
            let rawDrawClip = ctx.activeClipPt ?? boundsPt
            let drawClip = (rawDrawClip.isNull || rawDrawClip.isEmpty) ? CGRect.zero : rawDrawClip
            lastBoundsPt = drawClip
            drawHeader(into: ctx, rect: CGRect(x: boundsPt.minX, y: top, width: boundsPt.width, height: headerH))
            for (skin, slots) in skinSlots {
                let f = Frame(
                    slots: slots,
                    toggle: toggleVal,
                    levelVis: max(0, min(1, levelVisVal)),
                    glassLift: glassLift,
                    widthTabPosition: widthTabPos,
                    widthAcoustic: widthAcoustic,
                    spaceIndex: spIdx,
                    hoveredID: hoveredID,
                    focused: parsedFocus
                )
                let drawOne: () -> Tracks = { [self] in
                    switch skin {
                    case .glass: return drawGlass(into: ctx, f, visibleClip: drawClip)
                    case .editorial: return drawEditorial(into: ctx, f)
                    case .studio: return drawStudio(into: ctx, f)
                    case .crt: return drawCRT(into: ctx, f)
                    }
                }
                let rawTracks: Tracks
                if let wrap = wrapSkinDraw {
                    var captured: Tracks?
                    wrap(skin) { captured = drawOne() }
                    rawTracks = captured ?? drawOne()
                } else {
                    rawTracks = drawOne()
                }
                lastRawTracks[skin] = rawTracks
                tracks[skin] = rawTracks.visible(for: skin, normalizedLevel: level.normalized, glassLift: glassLift, in: drawClip)
                registerHits(skin, f, visibleClip: drawClip, in: ctx)
            }
        }
        lastRenderedWidthItemIDs = width.items.map(\.id)

        // Belt-and-suspenders guard in case a skin returns an empty drawn track.
        if let track = activeSkin.flatMap({ tracks[$0] }), (reverb.isPressed ? track.toggle : track.level).isEmpty {
            cancelLiveDrag()
        }
    }

    private func drawHeader(into ctx: RenderContext, rect: CGRect) {
        let half = rect.height * 0.44
        let title = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: half)
        let detail = CGRect(x: rect.minX, y: title.maxY, width: rect.width, height: half)
        ctx.drawLabel("One Behavior Engine. Four Metal Skins.", in: title, role: .semibold, sizePt: 16.5, ink: ctx.ink(.primary))
        let subtitle = rect.width < 520
            ? "Drag any control — all four skins share one state at 120 Hz."
            : "Drag any control, press Escape to roll back, rove with arrows, or type to jump — all four skins share one state."
        ctx.drawLabel(subtitle, in: detail, role: .regular, sizePt: 12.0, ink: ctx.ink(.secondary))
    }

    /// Registers one interactive hit region if it intersects `visibleClip`, tracking it in `visibleHitIDs`.
    /// Always caches `rect` in `lastHitRects` so keyboard scrolling before the next draw sees every control accurately.
    private func registerControlHit(
        _ skin: Skin, _ control: Control, _ index: Int? = nil, customID: String? = nil, rect: CGRect, role: AXRole, label: String, value: String? = nil,
        isSelected: Bool = false, isFocused: Bool, isEnabled: Bool = true, numericValue: Double? = nil, numericRange: ClosedRange<Double>? = nil,
        visibleClip: CGRect, in ctx: RenderContext
    ) {
        let id = customID ?? Self.hitID(skin, control, index)
        let isGrouped = (index != nil) || (customID != nil)
        lastHitRects[id] = rect
        let vis = rect.intersection(visibleClip)
        guard !vis.isNull && !vis.isEmpty else { return }
        visibleHitIDs.insert(id)
        if control == .width && isEnabled && vis.width >= 6 && vis.height >= 6 {
            focusableWidthHitIDs.insert(id)
        }
        ctx.registerHit(HitRegion(
            id: id, rectPt: rect, clipRectPt: visibleClip, zOrder: 30, role: role, label: label, value: value,
            groupID: isGrouped ? Self.hitID(skin, control) : nil, isSelected: isSelected, isFocused: isFocused,
            isEnabled: isEnabled, suppressDefaultFocusRing: true, focusGroupID: isGrouped ? Self.hitID(skin, control) : nil,
            numericValue: numericValue, numericRange: numericRange
        ))
    }

    /// Computes exact proportional segment rects matching `MacOSControls.macSegmentedControl` (text width + 28 pt padding, RTL-mirrored).
    private static func glassSegmentRects(in segments: CGRect, labels: [String], ctx: RenderContext) -> [CGRect] {
        guard !labels.isEmpty else { return [] }
        let rawWidths = labels.map { ctx.measureWidth($0, role: .medium, sizePt: 13.0) + 28.0 }
        let naturalSum = max(1, rawWidths.reduce(0, +))
        let scaleF = segments.width > 10 ? (segments.width / naturalSum) : 1.0
        var curX = segments.minX
        return rawWidths.map { rawW in
            let w = rawW * scaleF
            let x = ctx.isRTL ? segments.minX + segments.maxX - curX - w : curX
            curX += w
            return CGRect(x: x, y: segments.minY, width: w, height: segments.height)
        }
    }

    /// The exact same accessibility & hit-test contract for every skin, whatever pixels it drew.
    private func registerHits(_ skin: Skin, _ frame: Frame, visibleClip: CGRect, in ctx: RenderContext) {
        guard let track = tracks[skin] else { return }
        // Cache layout rects for toggle & slider even when currently clipped so keyboard scroll reconciliation stays complete.
        lastHitRects[Self.hitID(skin, .reverb)] = frame.slots.toggleRect(for: skin, in: ctx)
        lastHitRects[Self.hitID(skin, .level)] = Self.levelHitRect(for: skin, track: frame.slots.levelTrackRect(for: skin), glassLift: frame.glassLift)
        if !track.toggle.isEmpty {
            registerControlHit(
                skin, .reverb, rect: track.toggle, role: .toggle, label: "Reverb", value: reverb.state.axValueString,
                isSelected: reverb.isOn, isFocused: frame.isFocused(skin, .reverb), isEnabled: !reverb.isDisabled, visibleClip: visibleClip, in: ctx
            )
        }
        if !track.level.isEmpty {
            registerControlHit(
                skin, .level, rect: Self.levelHitRect(for: skin, track: track.level, glassLift: frame.glassLift), role: .slider, label: "Level", value: levelText,
                isFocused: frame.isFocused(skin, .level), isEnabled: !level.isDisabled, numericValue: Double(level.value), numericRange: level.numericRange,
                visibleClip: visibleClip, in: ctx
            )
        }
        if skin == .glass {
            let segBar = CGRect(x: frame.slots.choice.minX, y: frame.slots.choice.midY - 12, width: frame.slots.choice.width, height: 24)
            let rects = Self.glassSegmentRects(in: segBar, labels: width.items.map(\.label), ctx: ctx)
            for (index, item) in width.items.enumerated() where rects.indices.contains(index) {
                let isSelected = item.id == width.selectedID
                registerControlHit(
                    .glass, .width, customID: Self.widthHitID(.glass, itemID: item.id), rect: rects[index], role: .tab, label: item.label,
                    isSelected: isSelected, isFocused: frame.isFocusedWidth(.glass, itemID: item.id, selectedID: width.selectedID),
                    isEnabled: !item.isDisabled, visibleClip: visibleClip, in: ctx
                )
            }
        } else {
            for (index, item) in width.items.enumerated() {
                let isSelected = item.id == width.selectedID
                registerControlHit(
                    skin, .width, customID: Self.widthHitID(skin, itemID: item.id), rect: frame.slots.segment(CGFloat(index), count: width.items.count, gapPt: skin.choiceGapPt, in: ctx),
                    role: .tab, label: item.label, isSelected: isSelected, isFocused: frame.isFocusedWidth(skin, itemID: item.id, selectedID: width.selectedID),
                    isEnabled: !item.isDisabled, visibleClip: visibleClip, in: ctx
                )
            }
        }
        for (index, space) in Self.spaces.enumerated() {
            let isSelected = selection.isSelected(space)
            registerControlHit(
                skin, .space, index, rect: frame.slots.row(index), role: .toggleChip, label: space, value: isSelected ? "1" : "0",
                isSelected: isSelected, isFocused: frame.isFocusedSpace(skin, index: index, space: space, selectionFocusID: selection.focusID),
                visibleClip: visibleClip, in: ctx
            )
        }
    }

    /// Trailing-aligned, but always laid out left to right so RTL never reorders the sign and unit.
    /// Returns the rest of `rect`, where a caption can never run into the readout.
    private func drawLevelText(
        into ctx: RenderContext, rect: CGRect, role: FontRole = .regular, sizePt: CGFloat = 13, trackingPt: Float = 0, ink: Ink
    ) -> CGRect {
        ctx.drawLabel(levelText, in: rect, role: role, sizePt: sizePt, trackingPt: trackingPt, ink: ink, alignment: ctx.isRTL ? .leading : .trailing, isRTL: false)
        let usedPt = ctx.measureWidth(levelText, role: role, sizePt: sizePt, trackingPt: trackingPt) + 8
        return ctx.rtlRect(CGRect(x: rect.minX, y: rect.minY, width: max(0, rect.width - usedPt), height: rect.height), in: rect)
    }

    private static func gray(_ white: Float, _ alpha: Float = 1) -> SIMD4<Float> { SIMD4(white, white, white, alpha) }

    /// Generates an acoustic impulse-response envelope unique to each reverb space (`Cathedral`..`Spring`),
    /// or a flat silence baseline when bypassed (`energy <= 0.002`) or when `spaceIndex == nil`.
    private static func impulseCurve(spaceIndex: Int?, energy: Float, widthNorm: Float) -> [Float] {
        let samples = 28
        guard let spaceIndex, energy > 0.002 else {
            return Array(repeating: 0.02, count: samples)
        }
        var out: [Float] = []
        out.reserveCapacity(samples)
        let decay: Float
        let ripple: Float
        let freq: Float
        switch spaceIndex {
        case 0: decay = 1.6; ripple = 0.08; freq = 0.55 // Cathedral: long lush tail
        case 1: decay = 4.2; ripple = 0.06; freq = 0.90 // Chamber: tight warm room
        case 2: decay = 2.1; ripple = 0.14; freq = 0.72 // Church: resonant reflections
        case 3: decay = 2.6; ripple = 0.10; freq = 0.65 // Concert Hall: balanced bloom
        case 4: decay = 3.4; ripple = 0.22; freq = 1.45 // Plate: crisp metallic shimmer
        default: decay = 2.8; ripple = 0.42; freq = 2.15 // Spring: lively coiled bounce
        }
        let amp = max(0.04, energy)
        for i in 0..<samples {
            let t = Float(i) / Float(samples - 1)
            let attack = min(1.0, t * 9.0)
            let env = attack * expf(-t * decay)
            let mod = 1.0 + ripple * (0.6 + 0.4 * widthNorm) * sinf(t * Float.pi * 2.0 * freq * 3.0)
            out.append(max(0.02, min(1.0, env * mod * amp)))
        }
        return out
    }

    // MARK: - Skin 1: Native macOS Liquid Glass

    private func drawGlass(into ctx: RenderContext, _ frame: Frame, visibleClip: CGRect) -> Tracks {
        let s = frame.slots, pal = ctx.palette
        ctx.addRect(s.column, radiusPt: ctx.themeRadius(18), fill: pal.surface, border: pal.border, borderWidthPt: 0.75, continuous: true)

        // Live optical aurora wallpaper modulated by Stereo Width, Send Level & Reverb toggle
        let energy = frame.energy
        let spread = CGFloat(frame.widthAcoustic) * 0.5 // 0.0 .. 1.0
        let top: SIMD4<Float> = pal.isLight
            ? simd_mix(SIMD4(0.72, 0.78, 0.86, 1), SIMD4(0.42, 0.74, 0.98, 1), SIMD4(repeating: max(0.25, energy)))
            : simd_mix(SIMD4(0.08, 0.10, 0.15, 1), SIMD4(0.10, 0.24, 0.58, 1), SIMD4(repeating: max(0.25, energy)))
        let bottom: SIMD4<Float> = pal.isLight
            ? simd_mix(SIMD4(0.84, 0.82, 0.88, 1), SIMD4(0.95, 0.72, 0.94, 1), SIMD4(repeating: max(0.25, energy)))
            : simd_mix(SIMD4(0.12, 0.09, 0.16, 1), SIMD4(0.48, 0.16, 0.50, 1), SIMD4(repeating: max(0.25, energy)))
        ctx.addRect(s.hero, radiusPt: ctx.themeRadius(12), fill: top, fillBottom: bottom, continuous: true)

        ctx.withClip(s.hero) {
            let orb = s.hero.height * (0.58 + CGFloat(energy) * 0.26)
            let dx = s.hero.width * (0.14 + spread * 0.22)
            ctx.addRect(
                CGRect(x: s.hero.midX - dx - orb * 0.5, y: s.hero.midY - orb * 0.54, width: orb, height: orb),
                radiusPt: Float(orb) * 0.5,
                fill: SIMD4(1.0, 0.58, 0.30, (pal.isLight ? 0.80 : 0.72) * max(0.2, energy))
            )
            ctx.addRect(
                CGRect(x: s.hero.midX + dx - orb * 0.5, y: s.hero.midY - orb * 0.44, width: orb, height: orb),
                radiusPt: Float(orb) * 0.5,
                fill: SIMD4(0.16, 0.82, 0.76, (pal.isLight ? 0.78 : 0.68) * max(0.2, energy))
            )
            // Analytical GPU stereo-wave arcs refracted through the Liquid Glass capsule
            let ringCenter = CGPoint(x: s.hero.midX, y: s.hero.midY)
            for ring in 0..<3 {
                let rad = Float(22 + ring * 13) + Float(spread) * Float(ring + 1) * 5.0
                let alpha = (0.36 - Float(ring) * 0.09) * max(0.15, energy)
                ctx.addArc(
                    centerPt: ringCenter, radiusPt: rad, startAngleRad: 0, sweepAngleRad: Float.pi * 2,
                    widthPt: 1.5, color: SIMD4(1, 1, 1, alpha), glowRadiusPt: 2.5
                )
            }
        }
        let capsuleW = min(144, s.hero.width * 0.84)
        let capsule = CGRect(x: s.hero.midX - capsuleW * 0.5, y: s.hero.midY - 17, width: capsuleW, height: 34)
        ctx.addSoftShadow(capsule, radiusPt: 17, sigmaPt: 8, offsetYPt: 3, color: SIMD4(0, 0, 0, pal.isLight ? 0.10 : 0.30), occluderOpaque: true, layer: .glassChrome)
        ctx.addLiquidGlass(capsule, radiusPt: 17, layer: .glassChrome)
        ctx.drawLabel("Liquid Glass", in: capsule, role: .semibold, sizePt: 13, ink: ctx.glassInk(.primary), alignment: .center, horizontalInsetPt: 8, layer: .glassChrome)

        let form = s.toggle.union(s.level)
        ctx.addRect(form, radiusPt: ctx.themeRadius(10), fill: pal.surfaceElevated, border: pal.border, borderWidthPt: 0.5, continuous: true)
        ctx.addRect(CGRect(x: form.minX + 12, y: s.toggle.maxY, width: form.width - 24, height: 0.5), fill: pal.border)
        ctx.drawLabel("Reverb", in: s.toggleLabelRect(for: .glass, in: ctx), ink: ctx.ink(.primary))
        let toggle = MacOSControls.drawSwitch(
            into: ctx, id: reverb.id, rectPt: s.toggleRect(for: .glass, in: ctx), isOn: reverb.isOn,
            progress: frame.toggle, dragProgress: reverb.dragProgress, isPressed: reverb.isPressed,
            isFocused: frame.isFocused(.glass, .reverb), isEnabled: !reverb.isDisabled, state: controlState, registerHit: false
        )
        let caption = CGRect(x: s.level.minX, y: s.level.minY + 6, width: s.level.width, height: s.level.height * 0.42)
        let captionRest = drawLevelText(into: ctx, rect: caption.insetBy(dx: 12, dy: 0), ink: ctx.ink(.secondary))
        ctx.drawLabel("Level", in: captionRest, ink: ctx.ink(.primary))
        let levelTrack = MacOSControls.drawSlider(
            into: ctx, id: level.id, rectPt: CGRect(x: s.level.minX + 12, y: s.level.maxY - 28, width: s.level.width - 24, height: 16),
            value: level.normalized, knobWidthPt: Skin.glass.knobWidthPt, isDragging: level.isDragging, liftProgress: frame.glassLift,
            isFocused: frame.isFocused(.glass, .level), isEnabled: !level.isDisabled, state: controlState, registerHit: false
        )

        let segments = CGRect(x: s.choice.minX, y: s.choice.midY - 12, width: s.choice.width, height: 24)
        let focusedGlassWidthIdx: Int? = frame.isFocused(.glass, .width)
            ? frame.focused?.itemID.flatMap { id in width.items.firstIndex(where: { $0.id == id }) }
            : nil
        MacOSControls.drawSegmentedControl(
            into: ctx, idPrefix: Self.hitID(.glass, .width), rectPt: segments, segments: width.items.map(\.label), selectedIndex: width.selectedIndex,
            isEnabled: !width.items.allSatisfy(\.isDisabled),
            focusedID: focusedGlassWidthIdx.map { Self.hitID(.glass, .width, $0) },
            clipPt: visibleClip, zOrder: 30, registerHit: false
        )
        // Visually dim individually disabled segments (above baseChrome glyphs) without altering MacOSControls.drawSegmentedControl's signature.
        if width.items.contains(where: \.isDisabled), !width.items.allSatisfy(\.isDisabled) {
            let segRects = Self.glassSegmentRects(in: segments, labels: width.items.map(\.label), ctx: ctx)
            for (index, item) in width.items.enumerated() where item.isDisabled && segRects.indices.contains(index) {
                ctx.addRect(segRects[index], radiusPt: 6, fill: pal.surface, opacity: 0.58, continuous: true, layer: .glassChrome)
            }
        }
        if focusedGlassWidthIdx != nil {
            ctx.drawFocusRing(around: segments, cornerRadiusPt: 6, layer: .baseChrome)
        }

        ctx.addRect(s.list, radiusPt: ctx.themeRadius(10), fill: pal.surfaceElevated, border: pal.border, borderWidthPt: 0.5, continuous: true)
        if frame.isFocused(.glass, .space) { // Around the list, as in AppKit: on a row it would vanish into the accent fill
            ctx.drawFocusRing(around: s.list, cornerRadiusPt: ctx.themeRadius(10), layer: .baseChrome)
        }
        for (index, space) in Self.spaces.enumerated() {
            let row = s.row(index).insetBy(dx: 4, dy: 2)
            let isSelected = selection.isSelected(space)
            if isSelected {
                ctx.addRect(row, radiusPt: ctx.themeRadius(7), fill: pal.accent, continuous: true)
            } else if frame.hoveredID == Self.hitID(.glass, .space, index) {
                ctx.addRect(row, radiusPt: ctx.themeRadius(7), fill: pal.surfaceSubtle, continuous: true)
            }
            let ink = isSelected ? Ink.solid(Theme.filledForeground(on: pal.accent, increaseContrast: ctx.increaseContrast)) : ctx.ink(.primary)
            ctx.drawLabel(space, in: row, ink: ink, horizontalInsetPt: 10)
        }
        return Tracks(toggle: toggle, level: levelTrack)
    }

    // MARK: - Skin 2: Dieter Rams / Swiss Editorial Industrial

    private func drawEditorial(into ctx: RenderContext, _ frame: Frame) -> Tracks {
        let s = frame.slots, isLight = ctx.palette.isLight
        let paper = isLight ? SIMD4<Float>(0.985, 0.982, 0.972, 1) : Self.gray(0.045)
        let ink = Self.gray(isLight ? 0.06 : 0.96)
        let quiet = Self.gray(isLight ? 0.40 : 0.64)
        let hairline = Self.gray(isLight ? 0 : 1, 0.18)
        let orange: SIMD4<Float> = isLight ? SIMD4(0.92, 0.22, 0.08, 1) : SIMD4(1.0, 0.34, 0.18, 1)
        func ring(_ rect: CGRect) { ctx.addRect(rect.insetBy(dx: -4, dy: -4), fill: .zero, border: orange, borderWidthPt: 1.5) }
        func rule(_ y: CGFloat, _ height: CGFloat, _ color: SIMD4<Float>) {
            ctx.addRect(CGRect(x: s.hero.minX, y: y, width: s.hero.width, height: height), fill: color)
        }

        ctx.addRect(s.column, fill: paper, border: hairline, borderWidthPt: 0.75)
        rule(s.hero.minY, 3.5, ink)
        ctx.drawLabel("EDITORIAL", in: CGRect(x: s.hero.minX, y: s.hero.minY + 7, width: s.hero.width, height: 18), role: .bold, sizePt: 11.5, trackingPt: 1.4, ink: .solid(ink), applyTextScale: false)
        // Live analytical GPU impulse-response decay curve unique to each reverb space
        let plot = CGRect(x: s.hero.minX, y: s.hero.minY + 28, width: s.hero.width, height: s.hero.height - 30)
        ctx.addRect(plot, fill: Self.gray(isLight ? 0 : 1, 0.03), border: hairline, borderWidthPt: 0.5)
        for gridRow in 1...2 {
            let gy = plot.minY + plot.height * CGFloat(gridRow) / 3.0
            ctx.addRect(CGRect(x: plot.minX, y: gy, width: plot.width, height: 0.5), fill: hairline)
        }
        let curve = Self.impulseCurve(spaceIndex: frame.spaceIndex, energy: frame.energy, widthNorm: Float(frame.widthAcoustic) * 0.5)
        ctx.addSparkline(
            values: curve,
            in: plot.insetBy(dx: 4, dy: 4),
            minValue: 0,
            maxValue: 1,
            widthPt: 2.0,
            color: orange,
            fillTopColor: SIMD4(orange.x, orange.y, orange.z, 0.24),
            fillBottomColor: SIMD4(orange.x, orange.y, orange.z, 0.02),
            clipPt: plot
        )

        rule(s.toggle.minY, 1, ink)
        let toggleAlpha: Float = reverb.isDisabled ? 0.40 : 1.0
        ctx.drawLabel("Reverb", in: s.toggleLabelRect(for: .editorial, in: ctx), role: .medium, sizePt: 13.5, ink: .solid(ink), opacity: toggleAlpha)
        let toggle = s.toggleRect(for: .editorial, in: ctx)
        ctx.addRect(toggle, fill: .zero, border: ink, borderWidthPt: 1, opacity: toggleAlpha)
        ctx.addRect(CGRect(x: toggle.minX, y: toggle.minY, width: toggle.width * CGFloat(frame.toggle), height: toggle.height), fill: ink, opacity: toggleAlpha)
        let thumb = CGRect(x: toggle.minX + 3 + Skin.editorial.toggleTravelPt * CGFloat(frame.toggle), y: toggle.minY + 3, width: 18, height: 18)
        ctx.addRect(thumb, fill: frame.toggle > 0.5 ? orange : paper, border: ink, borderWidthPt: 1.5, opacity: toggleAlpha)
        if !reverb.isDisabled, frame.isFocused(.editorial, .reverb) { ring(toggle) }

        rule(s.level.minY, 0.5, hairline)
        let levelAlpha: Float = level.isDisabled ? 0.40 : 1.0
        let caption = CGRect(x: s.level.minX, y: s.level.minY + 6, width: s.level.width, height: s.level.height * 0.48)
        let captionRest = drawLevelText(into: ctx, rect: caption, role: .bold, sizePt: 19, trackingPt: -0.4, ink: .solid(ink))
        ctx.drawLabel("Level", in: captionRest, role: .medium, sizePt: 13.5, ink: .solid(ink), opacity: levelAlpha)
        let track = s.levelTrackRect(for: .editorial)
        let geometry = SliderGeometry(trackRect: track, knobWidthPt: Skin.editorial.knobWidthPt)
        let center = geometry.knobCenterX(normalized: level.normalized)
        for tick in 0...4 {
            let tx = geometry.knobCenterX(normalized: Float(tick) / 4.0)
            ctx.addRect(CGRect(x: tx - 0.5, y: track.midY + 6, width: 1, height: 4), fill: hairline)
        }
        ctx.addRect(track, fill: hairline)
        ctx.addRect(CGRect(x: track.minX, y: track.minY, width: center - track.minX, height: track.height), fill: ink, opacity: levelAlpha)
        let dot = CGRect(x: geometry.knobMinX(normalized: level.normalized), y: track.midY - 6, width: geometry.knobWidthPt, height: 12)
        ctx.addRect(dot, radiusPt: 6, fill: level.isDragging ? orange : ink, opacity: levelAlpha)
        if !level.isDisabled, frame.isFocused(.editorial, .level) {
            ctx.addRect(dot.insetBy(dx: -4, dy: -4), radiusPt: 10, fill: .zero, border: orange, borderWidthPt: 1.5)
        }

        rule(s.choice.maxY - 0.5, 0.5, hairline)
        for (index, item) in width.items.enumerated() {
            let isSelected = item.id == width.selectedID
            let isHovered = !item.isDisabled && frame.hoveredID == Self.widthHitID(.editorial, itemID: item.id)
            ctx.drawLabel(
                item.label, in: s.segment(CGFloat(index), count: width.items.count, gapPt: Skin.editorial.choiceGapPt, in: ctx), role: isSelected ? .bold : .regular, sizePt: 13,
                ink: .solid(isSelected || isHovered ? ink : quiet), alignment: .center, opacity: item.isDisabled ? 0.35 : 1.0
            )
        }
        if !width.items.isEmpty {
            let tab = s.segment(frame.widthTabPosition, count: width.items.count, gapPt: Skin.editorial.choiceGapPt, in: ctx)
            ctx.addRect(CGRect(x: tab.minX, y: tab.maxY - 2, width: tab.width, height: 2), fill: orange)
            if let focusedIdx = frame.isFocused(.editorial, .width) ? frame.focused?.itemID.flatMap({ id in width.items.firstIndex(where: { $0.id == id }) }) : nil {
                ring(s.segment(CGFloat(focusedIdx), count: width.items.count, gapPt: Skin.editorial.choiceGapPt, in: ctx).insetBy(dx: 0, dy: 3))
            }
        }

        for (index, space) in Self.spaces.enumerated() {
            let row = s.row(index)
            let isSelected = selection.isSelected(space)
            if isSelected {
                ctx.addRect(ctx.rtlRect(CGRect(x: row.minX, y: row.midY - 8, width: 3, height: 16), in: row), fill: orange)
            }
            if frame.isFocusedSpace(.editorial, index: index, space: space, selectionFocusID: selection.focusID) { ring(row.insetBy(dx: 0, dy: 4)) }
            let isHovered = frame.hoveredID == Self.hitID(.editorial, .space, index)
            ctx.drawLabel(space, in: row, role: isSelected ? .bold : .regular, sizePt: 14, trackingPt: -0.2, ink: .solid(isSelected || isHovered ? ink : quiet), horizontalInsetPt: 12)
        }
        return Tracks(toggle: toggle, level: track)
    }

    // MARK: - Skin 3: Analog Studio Rack Hardware

    /// Brushed anodized metal keeps its own hardware palette in Light and Dark.
    private func drawStudio(into ctx: RenderContext, _ frame: Frame) -> Tracks {
        let s = frame.slots
        let engraved = Self.gray(0.80), well = Self.gray(0.035)
        let amber = SIMD4<Float>(1.0, 0.70, 0.24, 1), unlit = SIMD4<Float>(0.24, 0.18, 0.11, 1)
        let onAmber = Ink.solid(Self.gray(0.06))
        func recess(_ rect: CGRect, _ radius: Float) {
            ctx.addRect(rect.offsetBy(dx: 0, dy: 1), radiusPt: radius, fill: Self.gray(1, 0.14))
            ctx.addRect(rect, radiusPt: radius, fill: well, border: Self.gray(0, 0.9), borderWidthPt: 0.75)
        }
        func ring(_ rect: CGRect, _ radius: Float) {
            ctx.addRect(rect.insetBy(dx: -3, dy: -3), radiusPt: radius + 3, fill: .zero, border: Self.gray(1), borderWidthPt: 1.5)
        }

        // Chassis with four slotted machine screws
        ctx.addRect(s.column, radiusPt: 8, fill: Self.gray(0.235), fillBottom: Self.gray(0.125), border: Self.gray(0.40), borderWidthPt: 0.75)
        for (index, x) in [s.column.minX + 9, s.column.maxX - 9].enumerated() {
            for (row, y) in [s.column.minY + 9, s.column.maxY - 9].enumerated() {
                ctx.addRect(CGRect(x: x - 4, y: y - 4, width: 8, height: 8), radiusPt: 4, fill: Self.gray(0.62), fillBottom: Self.gray(0.34), border: Self.gray(0.05), borderWidthPt: 0.5)
                let slope: CGFloat = (index + row) % 2 == 0 ? 2.2 : -2.2
                ctx.addLine(from: CGPoint(x: x - 2.2, y: y - slope), to: CGPoint(x: x + 2.2, y: y + slope), widthPt: 1, color: Self.gray(0.12))
            }
        }

        // Recessed OLED display: patch name + stereo dual-channel L/R peak VU bargraph
        recess(s.hero, 5)
        let screen = s.hero.insetBy(dx: 10, dy: 7)
        let widthTag = (width.items.indices.contains(width.selectedIndex) ? width.items[width.selectedIndex].label : (width.items.first?.label ?? "")).uppercased()
        let dimAmber = SIMD4<Float>(unlit.x * 2, unlit.y * 2, unlit.z * 2, 1.0)
        ctx.drawLabel("\(currentSpace.uppercased()) · \(widthTag)", in: CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: 22), role: .monoMedium, sizePt: 11.5, ink: .solid(reverb.isOn ? amber : dimAmber), applyTextScale: false)
        let bars = 20
        let pitch = screen.width / CGFloat(bars)
        let stereoOffset = Float(frame.widthAcoustic) * 0.08 * frame.energy
        for ch in 0..<2 {
            let chLevel = frame.energy > 0.002 ? max(0, min(1, frame.energy + (ch == 0 ? stereoOffset : -stereoOffset * 0.6))) : 0
            let barY = screen.maxY - (ch == 0 ? 24 : 11)
            for bar in 0..<bars {
                let threshold = Float(bar) / Float(bars)
                let isLit = chLevel > threshold + 0.004
                let color: SIMD4<Float> = threshold >= 0.85 ? SIMD4(1.0, 0.30, 0.22, 1) : (threshold >= 0.65 ? amber : SIMD4(0.36, 0.86, 0.44, 1))
                ctx.addRect(
                    CGRect(x: screen.minX + pitch * CGFloat(bar), y: barY, width: max(2, pitch - 2), height: 9), radiusPt: 1,
                    fill: isLit ? color : SIMD4(color.x * 0.16, color.y * 0.16, color.z * 0.16, 1)
                )
            }
        }

        // Rocker switch and LED bloom
        let toggleAlpha: Float = reverb.isDisabled ? 0.45 : 1.0
        ctx.drawLabel("REVERB", in: s.toggleLabelRect(for: .studio, in: ctx), role: .semibold, sizePt: 11, trackingPt: 0.8, ink: .solid(engraved), opacity: toggleAlpha)
        let toggle = s.toggleRect(for: .studio, in: ctx)
        let led = ctx.rtlRect(CGRect(x: s.toggle.maxX - toggle.width - 18, y: s.toggle.midY - 4, width: 8, height: 8), in: s.toggle)
        if frame.toggle > 0.01 && !reverb.isDisabled {
            ctx.addSoftShadow(led, radiusPt: 4, sigmaPt: 4, offsetYPt: 0, color: amber, opacity: frame.toggle * 0.85)
        }
        ctx.addRect(led, radiusPt: 4, fill: simd_mix(unlit, amber, SIMD4(repeating: frame.toggle)), border: Self.gray(0), borderWidthPt: 0.75, opacity: toggleAlpha)
        recess(toggle, 5)
        for (label, side, opacity) in [("I", toggle.minX, frame.toggle), ("O", toggle.maxX - 28, 1 - frame.toggle)] {
            ctx.drawLabel(label, in: CGRect(x: side, y: toggle.minY, width: 28, height: toggle.height), role: .semibold, sizePt: 11, ink: .solid(label == "I" ? amber : Self.gray(0.55)), alignment: .center, opacity: opacity * toggleAlpha, applyTextScale: false)
        }
        let rocker = CGRect(x: toggle.minX + 2 + Skin.studio.toggleTravelPt * CGFloat(frame.toggle), y: toggle.minY + 2, width: 24, height: 24)
        ctx.addRect(rocker, radiusPt: 3.5, fill: Self.gray(0.52), fillBottom: Self.gray(0.26), border: Self.gray(0.68), borderWidthPt: 0.75, opacity: toggleAlpha)
        for groove in -1...1 {
            ctx.addRect(CGRect(x: rocker.midX + CGFloat(groove) * 4 - 0.5, y: rocker.minY + 6, width: 1, height: 12), fill: Self.gray(0.10), opacity: toggleAlpha)
        }
        if !reverb.isDisabled, frame.isFocused(.studio, .reverb) { ring(toggle, 5) }

        // Machined 28 pt aluminum fader
        let levelAlpha: Float = level.isDisabled ? 0.45 : 1.0
        let caption = CGRect(x: s.level.minX, y: s.level.minY + 3, width: s.level.width, height: s.level.height * 0.4)
        let captionRest = drawLevelText(into: ctx, rect: caption, role: .monoMedium, sizePt: 12, ink: .solid(amber))
        ctx.drawLabel("LEVEL", in: captionRest, role: .semibold, sizePt: 11, trackingPt: 0.8, ink: .solid(engraved), opacity: levelAlpha)
        let groove = s.levelTrackRect(for: .studio)
        let geometry = SliderGeometry(trackRect: groove, knobWidthPt: Skin.studio.knobWidthPt)
        for tick in 0...6 {
            let x = geometry.knobCenterX(normalized: Float(tick) / 6)
            ctx.addRect(CGRect(x: x - 0.5, y: groove.midY - 13, width: 1, height: 26), fill: Self.gray(1, 0.22))
        }
        recess(groove, 3)
        let cap = CGRect(x: geometry.knobMinX(normalized: level.normalized), y: groove.midY - 12, width: geometry.knobWidthPt, height: 24)
        ctx.addSoftShadow(cap, radiusPt: 3, sigmaPt: 4, offsetYPt: 3, color: Self.gray(0, 0.55), opacity: levelAlpha)
        ctx.addRect(cap, radiusPt: 3, fill: Self.gray(0.92), fillBottom: Self.gray(0.58), border: Self.gray(0.16), borderWidthPt: 0.75, opacity: levelAlpha)
        for notch in [-8, -5, 5, 8] as [CGFloat] {
            ctx.addRect(CGRect(x: cap.midX + notch - 0.5, y: cap.minY + 4, width: 1, height: 16), fill: Self.gray(0.30, 0.8), opacity: levelAlpha)
        }
        ctx.addRect(CGRect(x: cap.midX - 1, y: cap.minY + 1, width: 2, height: 22), fill: level.isDragging ? SIMD4(0.90, 0.32, 0.05, 1) : Self.gray(0.08), opacity: levelAlpha)
        if !level.isDisabled, frame.isFocused(.studio, .level) { ring(cap, 3) }

        // Backlit selector keys
        for (index, item) in width.items.enumerated() {
            let key = s.segment(CGFloat(index), count: width.items.count, gapPt: Skin.studio.choiceGapPt, in: ctx)
            let isSelected = item.id == width.selectedID
            let isHovered = !item.isDisabled && frame.hoveredID == Self.widthHitID(.studio, itemID: item.id)
            if isSelected { ctx.addSoftShadow(key, radiusPt: 5, sigmaPt: 6, offsetYPt: 0, color: amber, opacity: 0.45) }
            ctx.addRect(
                key, radiusPt: 5, fill: isSelected ? SIMD4(1.0, 0.80, 0.42, 1) : Self.gray(isHovered ? 0.36 : 0.30),
                fillBottom: isSelected ? SIMD4(0.96, 0.60, 0.14, 1) : Self.gray(isHovered ? 0.25 : 0.19), border: Self.gray(0.04), borderWidthPt: 1,
                opacity: item.isDisabled ? 0.45 : 1.0
            )
            ctx.drawLabel(item.label, in: key, role: .semibold, sizePt: 11.5, ink: isSelected ? onAmber : .solid(engraved), alignment: .center, horizontalInsetPt: 3, opacity: item.isDisabled ? 0.45 : 1.0)
            if frame.isFocusedWidth(.studio, itemID: item.id, selectedID: width.selectedID) { ring(key, 5) }
        }

        // Patch list
        recess(s.list, 5)
        for (index, space) in Self.spaces.enumerated() {
            let row = s.row(index).insetBy(dx: 3, dy: 2)
            let isSelected = selection.isSelected(space)
            if isSelected {
                ctx.addRect(row, radiusPt: 3, fill: amber)
            } else if frame.hoveredID == Self.hitID(.studio, .space, index) {
                ctx.addRect(row, radiusPt: 3, fill: unlit)
            }
            if frame.isFocusedSpace(.studio, index: index, space: space, selectionFocusID: selection.focusID) {
                ctx.addRect(row, radiusPt: 3, fill: .zero, border: Self.gray(1), borderWidthPt: 1.5)
            }
            let ink = isSelected ? onAmber : .solid(amber)
            ctx.drawLabel("P\(index + 1)", in: row, role: .monoMedium, sizePt: 11.5, ink: ink, horizontalInsetPt: 8)
            ctx.drawLabel(space, in: row, role: .monoMedium, sizePt: 11.5, ink: ink, horizontalInsetPt: 8 + CGFloat(ctx.scaledPt(24)))
        }
        return Tracks(toggle: toggle, level: groove)
    }

    // MARK: - Skin 4: Tektronix P31 Phosphor Vector CRT

    /// Glowing green phosphor instrument screen: stays deep CRT emerald-black in both Light and Dark mode.
    private func drawCRT(into ctx: RenderContext, _ frame: Frame) -> Tracks {
        let s = frame.slots
        let bezel = SIMD4<Float>(0.024, 0.055, 0.036, 1)
        let screenBg = SIMD4<Float>(0.010, 0.032, 0.018, 1)
        let phos = SIMD4<Float>(0.22, 1.0, 0.54, 1)
        let phosBright = SIMD4<Float>(0.72, 1.0, 0.84, 1)
        let phosDim = SIMD4<Float>(0.12, 0.46, 0.26, 1)
        let grid = SIMD4<Float>(0.16, 0.72, 0.38, 0.16)
        let darkInk = Ink.solid(SIMD4<Float>(0.01, 0.04, 0.02, 1))
        func ring(_ rect: CGRect) { ctx.addRect(rect.insetBy(dx: -3, dy: -3), radiusPt: 3, fill: .zero, border: phosBright, borderWidthPt: 1.5) }

        ctx.addRect(s.column, radiusPt: 12, fill: bezel, border: SIMD4(0.18, 0.62, 0.36, 0.45), borderWidthPt: 1.0, continuous: true)

        // Recessed phosphor CRT screen with graticule & live stereo Lissajous vectorscope
        ctx.addRect(s.hero, radiusPt: 8, fill: screenBg, border: SIMD4(0.22, 0.88, 0.48, 0.42), borderWidthPt: 0.75, continuous: true)
        ctx.withClip(s.hero) {
            // Subtle CRT scanlines
            var sy = s.hero.minY + 3
            while sy < s.hero.maxY {
                ctx.addRect(CGRect(x: s.hero.minX, y: sy, width: s.hero.width, height: 1), fill: SIMD4(0, 0, 0, 0.22))
                sy += 4
            }
            // Dedicated plotting viewport below the CRT header labels so the vector beam never intersects status text
            let plot = CGRect(x: s.hero.minX + 6, y: s.hero.minY + 19, width: s.hero.width - 12, height: s.hero.height - 23)
            ctx.addRect(CGRect(x: plot.minX, y: plot.midY, width: plot.width, height: 0.5), fill: grid)
            ctx.addRect(CGRect(x: plot.midX, y: plot.minY, width: 0.5, height: plot.height), fill: grid)

            // Live analytical GPU stereo vectorscope: closed integer-harmonic Lissajous
            // Mono = vertical beam (1:1 narrow) -> Stereo = figure-8 (1:2) -> Wide = harmonograph (2:3)
            let cx = plot.midX, cy = plot.midY
            let energy = frame.energy
            if energy <= 0.002 {
                // Dormant center phosphor spot when bypassed or no space selected
                ctx.addRect(CGRect(x: cx - 2, y: cy - 2, width: 4, height: 4), radiusPt: 2, fill: phosDim)
            } else {
                let wPos = max(0, min(2, Float(frame.widthAcoustic)))
                let tStereo = min(1, wPos)
                let tWide = max(0, wPos - 1)
                let ampY = Float(plot.height * 0.43) * energy
                let ampX = Float(plot.width * 0.42) * energy
                let steps = 48
                let phaseShift: Float = 0.45 + Float(frame.spaceIndex ?? 0) * 0.22
                var prev: CGPoint?
                for i in 0...steps {
                    let t = Float(i) / Float(steps) * Float.pi * 2.0
                    let monoX = 0.05 * sinf(t)
                    let monoY = sinf(t)
                    let stereoX = 0.68 * sinf(t + phaseShift)
                    let stereoY = sinf(t * 2.0)
                    let wideX = sinf(t * 2.0 + phaseShift)
                    let wideY = sinf(t * 3.0)
                    let bx = monoX + (stereoX - monoX) * tStereo
                    let by = monoY + (stereoY - monoY) * tStereo
                    let nx = bx + (wideX - bx) * tWide
                    let ny = by + (wideY - by) * tWide
                    let pt = CGPoint(x: cx + CGFloat(nx * ampX), y: cy + CGFloat(ny * ampY))
                    if let p0 = prev {
                        ctx.addLine(
                            from: p0, to: pt, widthPt: 1.75,
                            color: energy > 0.05 ? phos : phosDim,
                            glowRadiusPt: energy > 0.05 ? 3.5 : 0.8
                        )
                    }
                    prev = pt
                }
            }
            let liveOn = frame.toggle >= 0.5
            let statusText = !liveOn ? "BYPASS" : (frame.spaceIndex == nil ? "NO SPACE" : "ACTIVE")
            let statusActive = liveOn && frame.spaceIndex != nil
            let statusW = min(s.hero.width - 14, ctx.measureWidth(statusText, role: .monoMedium, sizePt: 9.5, applyTextScale: false) + 4)
            let statusBox = ctx.rtlRect(CGRect(x: s.hero.maxX - 7 - statusW, y: s.hero.minY + 4, width: statusW, height: 13), in: s.hero)
            let titleW = max(0, s.hero.width - 14 - statusW - 6)
            let titleBox = ctx.rtlRect(CGRect(x: s.hero.minX + 7, y: s.hero.minY + 4, width: titleW, height: 13), in: s.hero)
            if titleW >= 24 {
                ctx.drawLabel("CRT·P31", in: titleBox, role: .monoMedium, sizePt: 9.5, ink: .solid(phosDim), applyTextScale: false)
            }
            ctx.drawLabel(statusText, in: statusBox, role: .monoMedium, sizePt: 9.5, ink: .solid(statusActive ? phos : phosDim), alignment: ctx.isRTL ? .leading : .trailing, applyTextScale: false)
        }

        // Phosphor bracket toggle [■──]
        let toggleAlpha: Float = reverb.isDisabled ? 0.40 : 1.0
        ctx.drawLabel("REVERB", in: s.toggleLabelRect(for: .crt, in: ctx), role: .monoMedium, sizePt: 12, ink: .solid(phos), opacity: toggleAlpha)
        let toggle = s.toggleRect(for: .crt, in: ctx)
        ctx.addRect(toggle, radiusPt: 3, fill: screenBg, border: frame.toggle > 0.5 ? phos : phosDim, borderWidthPt: 1, opacity: toggleAlpha)
        let block = CGRect(x: toggle.minX + 3 + Skin.crt.toggleTravelPt * CGFloat(frame.toggle), y: toggle.minY + 3, width: 26, height: 18)
        if frame.toggle > 0.05 && !reverb.isDisabled {
            ctx.addSoftShadow(block, radiusPt: 2, sigmaPt: 4, offsetYPt: 0, color: phos, opacity: frame.toggle * 0.55)
        }
        ctx.addRect(block, radiusPt: 2, fill: simd_mix(phosDim, phos, SIMD4(repeating: frame.toggle)), opacity: toggleAlpha)
        ctx.drawLabel(frame.toggle >= 0.5 ? "ON" : "OFF", in: block, role: .monoMedium, sizePt: 9.0, ink: darkInk, alignment: .center, opacity: toggleAlpha, applyTextScale: false)
        if !reverb.isDisabled, frame.isFocused(.crt, .reverb) { ring(toggle) }

        // Phosphor 16x20 pt block fader
        let levelAlpha: Float = level.isDisabled ? 0.40 : 1.0
        let caption = CGRect(x: s.level.minX, y: s.level.minY + 4, width: s.level.width, height: s.level.height * 0.44)
        let captionRest = drawLevelText(into: ctx, rect: caption, role: .monoMedium, sizePt: 12.5, ink: .solid(phosBright))
        ctx.drawLabel("LEVEL", in: captionRest, role: .monoMedium, sizePt: 12, ink: .solid(phos), opacity: levelAlpha)
        let track = s.levelTrackRect(for: .crt)
        let geometry = SliderGeometry(trackRect: track, knobWidthPt: Skin.crt.knobWidthPt)
        ctx.addRect(track, radiusPt: 2, fill: screenBg, border: phosDim, borderWidthPt: 0.75, opacity: levelAlpha)
        let centerX = geometry.knobCenterX(normalized: level.normalized)
        ctx.addRect(CGRect(x: track.minX + 1, y: track.minY + 1, width: max(0, centerX - track.minX - 1), height: track.height - 2), radiusPt: 1, fill: SIMD4(phos.x, phos.y, phos.z, 0.35), opacity: levelAlpha)
        let cap = CGRect(x: geometry.knobMinX(normalized: level.normalized), y: track.midY - 10, width: geometry.knobWidthPt, height: 20)
        if level.isDragging && !level.isDisabled {
            ctx.addSoftShadow(cap, radiusPt: 2, sigmaPt: 5, offsetYPt: 0, color: phosBright, opacity: 0.7)
        }
        ctx.addRect(cap, radiusPt: 2, fill: level.isDragging ? phosBright : phos, border: SIMD4(0.02, 0.08, 0.04, 1), borderWidthPt: 1, opacity: levelAlpha)
        ctx.addRect(CGRect(x: cap.midX - 0.75, y: cap.minY + 4, width: 1.5, height: 12), fill: screenBg, opacity: levelAlpha)
        if !level.isDisabled, frame.isFocused(.crt, .level) { ring(cap) }

        // Inverse-video phosphor tabs
        for (index, item) in width.items.enumerated() {
            let key = s.segment(CGFloat(index), count: width.items.count, gapPt: Skin.crt.choiceGapPt, in: ctx)
            let isSelected = item.id == width.selectedID
            let isHovered = !item.isDisabled && frame.hoveredID == Self.widthHitID(.crt, itemID: item.id)
            if isSelected { ctx.addSoftShadow(key, radiusPt: 3, sigmaPt: 4, offsetYPt: 0, color: phos, opacity: 0.35) }
            ctx.addRect(
                key, radiusPt: 3,
                fill: isSelected ? phos : (isHovered ? SIMD4(phos.x, phos.y, phos.z, 0.14) : screenBg),
                border: isSelected ? phosBright : phosDim, borderWidthPt: 0.75,
                opacity: item.isDisabled ? 0.40 : 1.0
            )
            ctx.drawLabel(item.label.uppercased(), in: key, role: .monoMedium, sizePt: 10.5, ink: isSelected ? darkInk : .solid(phos), alignment: .center, horizontalInsetPt: 2, opacity: item.isDisabled ? 0.40 : 1.0)
            if frame.isFocusedWidth(.crt, itemID: item.id, selectedID: width.selectedID) { ring(key) }
        }

        // Terminal cursor patch list
        ctx.addRect(s.list, radiusPt: 5, fill: screenBg, border: phosDim, borderWidthPt: 0.75)
        for (index, space) in Self.spaces.enumerated() {
            let row = s.row(index).insetBy(dx: 3, dy: 2)
            let isSelected = selection.isSelected(space)
            if isSelected {
                ctx.addRect(row, radiusPt: 2, fill: phos)
            } else if frame.hoveredID == Self.hitID(.crt, .space, index) {
                ctx.addRect(row, radiusPt: 2, fill: SIMD4(phos.x, phos.y, phos.z, 0.12))
            }
            if frame.isFocusedSpace(.crt, index: index, space: space, selectionFocusID: selection.focusID) { ring(row) }
            let ink = isSelected ? darkInk : .solid(phos)
            ctx.drawLabel(isSelected ? ">" : "·", in: row, role: .monoMedium, sizePt: 11.5, ink: ink, horizontalInsetPt: 7)
            ctx.drawLabel(space.uppercased(), in: row, role: .monoMedium, sizePt: 11.0, ink: ink, horizontalInsetPt: 19)
        }
        return Tracks(toggle: toggle, level: track)
    }
}
