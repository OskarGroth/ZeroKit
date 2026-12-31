import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

/// Copy-and-own Blueprint 18: one set of headless behaviors drawn by three unrelated skins.
///
/// Pure `ZeroKitCore` + `ZeroKitUI` (zero AppKit/UIKit/SwiftUI) — copy into your app via:
///   `swift run zerokit add behaviors-proof ./Sources/MyApp/Blocks`
///
/// A small reverb unit whose state lives in exactly one place. Input in any column goes to the same behaviors, so all
/// three columns move together, and Escape rolls all of them back:
/// - `ToggleBehavior`: tap, drag over each skin's own thumb travel, Space
/// - `SliderBehavior`: drag with each skin's own thumb width, arrows, Shift+arrows, VoiceOver
/// - `ChoiceGroupBehavior`: roving arrows, Home/End, typeahead, mirrored in RTL
/// - `SelectionModel` + `CollectionNavigation` + `TypeaheadState`: ⌘/⇧-click, ⇧-arrows, type-to-select
///
/// A skin contributes only what it draws plus two numbers, `Skin.knobWidthPt` and `Skin.toggleTravelPt`.
public final class BehaviorsSkinProofBlueprint {
    public enum Skin: String, CaseIterable, Sendable {
        case glass, editorial, studio

        /// Slider thumb width, shared by drawing and hit-testing through `SliderGeometry`.
        public var knobWidthPt: CGFloat {
            switch self {
            case .glass: SliderBehavior.defaultKnobWidthPt
            case .editorial: 12
            case .studio: 28
            }
        }

        /// Distance the toggle thumb slides between off and on.
        public var toggleTravelPt: CGFloat {
            switch self {
            case .glass: MacOSControls.switchThumbTravelPt
            case .editorial: 16
            case .studio: 32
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

        fileprivate func visible(in clip: CGRect) -> Tracks {
            Tracks(
                toggle: toggle.intersection(clip).isEmpty ? .zero : toggle,
                level: level.intersection(clip).isEmpty ? .zero : level
            )
        }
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

    public var scrollY = ScrollAxisState()
    public let controlState = ControlStateStore()
    public private(set) var tracks: [Skin: Tracks] = [:]
    private var visibleHitIDs: Set<String> = []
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

    // MARK: - Hit IDs

    /// `bsp_<skin>_<control>`, plus `_<index>` for one item of `width` or `space`.
    public static func hitID(_ skin: Skin, _ control: Control, _ index: Int? = nil) -> String {
        let group = "bsp_\(skin.rawValue)_\(control.rawValue)"
        return index.map { "\(group)_\($0)" } ?? group
    }

    private static func parse(_ id: String) -> (skin: Skin, control: Control, index: Int?)? {
        let parts = id.split(separator: "_")
        guard (3...4).contains(parts.count), parts[0] == "bsp",
              let skin = Skin(rawValue: String(parts[1])), let control = Control(rawValue: String(parts[2])) else { return nil }
        return (skin, control, parts.count == 4 ? Int(parts[3]) : nil)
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
        guard let part = Self.parse(id) else { return false }
        switch (part.control, part.index) {
        case (.reverb, _):
            reverb.toggle()
        case (.width, let index?):
            width.select(index: index)
        case (.space, let index?):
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
            if reverb.handlePointerDown(at: pointPt, hitRect: track.toggle, clipRect: lastBoundsPt) {
                activeSkin = skin
                return true
            }
            var slider = level
            slider.knobWidthPt = skin.knobWidthPt
            if slider.handlePointerDown(at: pointPt, trackRect: track.level, viewportClip: lastBoundsPt) {
                level = slider
                activeSkin = skin
                return true
            }
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        guard let skin = activeSkin, let track = tracks[skin] else { return }
        reverb.handlePointerDrag(to: pointPt, travelPt: skin.toggleTravelPt)
        level.handlePointerDrag(to: pointPt, trackRect: track.level)
    }

    public func handlePointerUp(cancelled: Bool = false) {
        activeSkin = nil
        reverb.handlePointerUp(cancelled: cancelled)
        level.handlePointerUp(cancelled: cancelled)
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
        guard let id = focusedID, visibleHitIDs.contains(id), let focused = Self.parse(id), event.modifiers.isDisjoint(with: [.command, .control]) else { return false }
        switch focused.control {
        case .reverb:
            return reverb.handleKeyDown(event, isFocused: true)
        case .level:
            return level.handleKeyDown(event, isFocused: true)
        case .width:
            let current = width.hitID(forItemID: width.selectedID)
            let result = width.handleKeyDown(event, focusedHitID: current, isRTL: isRTL, now: now)
            if result.handled { onMoveFocus?(Self.hitID(focused.skin, .width, width.selectedIndex)) }
            return result.handled || Self.isTyping(event)
        case .space:
            guard handleSpaceKey(event, now: now) else { return Self.isTyping(event) }
            if let index = selection.focusID.flatMap(Self.spaces.firstIndex) {
                onMoveFocus?(Self.hitID(focused.skin, .space, index))
            }
            return true
        }
    }

    private func handleSpaceKey(_ event: KeyEvent, now: Double) -> Bool {
        let spaces = Self.spaces
        if let direction = CollectionNavigation.direction(forKeyCode: event.keyCode) {
            typeahead.reset()
            guard direction != .left, direction != .right else { return true }
            selection.moveFocus(
                direction, count: spaces.count, extendSelection: event.modifiers.contains(.shift),
                idAt: { spaces[$0] }, indexOf: spaces.firstIndex
            )
            return true
        }
        let focus = selection.focusID.flatMap(spaces.firstIndex)
        if let match = typeahead.handleKey(event, now: now, count: spaces.count, currentIndex: focus, labelAt: { spaces[$0] }) {
            selection.select(spaces[match])
            return true
        }
        guard event.keyCode == 49 || event.keyCode == 36 else { return false }
        selection.select(spaces[focus ?? 0])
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

        static func heightPt(scale s: CGFloat, rowPt: CGFloat) -> CGFloat { 150 + (44 + 68 + 32) * s + rowPt * CGFloat(spaces.count) }

        init(origin: CGPoint, width: CGFloat, scale s: CGFloat, rowPt: CGFloat) {
            column = CGRect(x: origin.x, y: origin.y, width: width, height: Self.heightPt(scale: s, rowPt: rowPt))
            let x = column.minX + 16, w = column.width - 32
            hero = CGRect(x: x, y: column.minY + 16, width: w, height: 72)
            toggle = CGRect(x: x, y: hero.maxY + 14, width: w, height: 44 * s)
            level = CGRect(x: x, y: toggle.maxY, width: w, height: 68 * s)
            choice = CGRect(x: x, y: level.maxY + 16, width: w, height: 32 * s)
            list = CGRect(x: x, y: choice.maxY + 16, width: w, height: rowPt * CGFloat(spaces.count))
        }

        func row(_ index: Int) -> CGRect {
            let h = list.height / CGFloat(spaces.count)
            return CGRect(x: list.minX, y: list.minY + h * CGFloat(index), width: list.width, height: h)
        }

        func segment(_ position: CGFloat, gapPt: CGFloat, in ctx: RenderContext) -> CGRect {
            let w = (choice.width - gapPt * CGFloat(widths.count - 1)) / CGFloat(widths.count)
            return ctx.rtlRect(CGRect(x: choice.minX + (w + gapPt) * position, y: choice.minY, width: w, height: choice.height), in: choice)
        }

        /// `size` centered vertically at the trailing edge of the toggle row.
        func toggleTrack(_ size: CGSize, insetPt: CGFloat = 0, in ctx: RenderContext) -> CGRect {
            ctx.rtlRect(CGRect(
                x: toggle.maxX - insetPt - size.width, y: (toggle.midY - size.height * 0.5).rounded(), width: size.width, height: size.height
            ), in: toggle)
        }
    }

    // MARK: - Behaviors → Skins

    /// Read-only values every skin draws from. Skins never see the behaviors' mutating API.
    private struct Frame {
        let slots: Slots
        /// Animated `0...1` toggle thumb position.
        let toggle: Float
        /// Animated index of the selected width.
        let widthPosition: CGFloat
        let hoveredID: String?
        let focused: (skin: Skin, control: Control, index: Int?)?

        func isFocused(_ skin: Skin, _ control: Control) -> Bool { focused?.skin == skin && focused?.control == control }
    }

    public func draw(into ctx: RenderContext, boundsPt: CGRect, hoveredID: String? = nil, focusedID: String? = nil) {
        lastBoundsPt = boundsPt
        isRTL = ctx.isRTL
        let textScale = CGFloat(max(1, min(1.6, ctx.textScale)))
        let gap: CGFloat = 16
        let headerH = 56 * textScale
        // Larger text needs wider columns, so it stacks sooner
        let isStacked = boundsPt.width < 640 * textScale
        let columnW = isStacked ? boundsPt.width : (boundsPt.width - gap * 2) / 3
        // Rows take up spare height, up to a comfortable size
        let spare = isStacked ? 0 : (boundsPt.height - headerH - Slots.heightPt(scale: textScale, rowPt: 0)) / CGFloat(Self.spaces.count)
        let rowPt = max(28 * textScale, min(36 * textScale, spare.rounded(.down)))
        let columnH = Slots.heightPt(scale: textScale, rowPt: rowPt)
        let contentH = headerH + (isStacked ? columnH * 3 + gap * 2 : columnH)
        scrollY.updateExtents(content: Float(contentH), viewport: Float(boundsPt.height))
        let top = boundsPt.minY - CGFloat(scrollY.offset)

        let frame = { [self] (slots: Slots) in
            Frame(
                slots: slots,
                toggle: controlState.resolveSwitchProgress(
                    id: reverb.id, isOn: reverb.isOn, dragProgress: reverb.dragProgress, reduceMotion: ctx.reduceMotion
                ),
                widthPosition: CGFloat(controlState.spring(
                    id: width.groupID, target: Float(width.selectedIndex), response: 0.26, dampingFraction: 0.88, reduceMotion: ctx.reduceMotion
                )),
                hoveredID: hoveredID,
                focused: focusedID.flatMap(Self.parse)
            )
        }
        visibleHitIDs.removeAll(keepingCapacity: true)
        ctx.withClip(boundsPt) {
            let visibleClip = ctx.activeClipPt ?? boundsPt
            lastBoundsPt = visibleClip
            drawHeader(into: ctx, rect: CGRect(x: boundsPt.minX, y: top, width: boundsPt.width, height: headerH))
            for (index, skin) in Skin.allCases.enumerated() {
                let offset = CGFloat(index)
                let origin = isStacked
                    ? CGPoint(x: boundsPt.minX, y: top + headerH + (columnH + gap) * offset)
                    : CGPoint(x: boundsPt.minX + (columnW + gap) * offset, y: top + headerH)
                let frame = frame(Slots(origin: origin, width: columnW, scale: textScale, rowPt: rowPt))
                switch skin {
                case .glass: tracks[skin] = drawGlass(into: ctx, frame, visibleClip: visibleClip).visible(in: visibleClip)
                case .editorial: tracks[skin] = drawEditorial(into: ctx, frame).visible(in: visibleClip)
                case .studio: tracks[skin] = drawStudio(into: ctx, frame).visible(in: visibleClip)
                }
                registerHits(skin, frame, visibleClip: visibleClip, in: ctx)
            }
        }

        // Cancel a drag whose control is no longer drawn as interactive, so a later redraw cannot revive and commit it.
        if let track = activeSkin.flatMap({ tracks[$0] }), (reverb.isPressed ? track.toggle : track.level).isEmpty {
            cancelLiveDrag()
        }
    }

    private func drawHeader(into ctx: RenderContext, rect: CGRect) {
        let half = rect.height * 0.42
        let title = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: half)
        let detail = CGRect(x: rect.minX, y: title.maxY, width: rect.width, height: half)
        ctx.drawLabel("One Behavior, Three Skins", in: title, role: .semibold, sizePt: 17, ink: ctx.ink(.primary))
        ctx.drawLabel("Use any column. Escape cancels a drag.", in: detail, sizePt: 12.5, ink: ctx.ink(.secondary))
    }

    /// The same accessibility contract for every skin, whatever it drew.
    private func registerHits(_ skin: Skin, _ frame: Frame, visibleClip: CGRect, in ctx: RenderContext) {
        guard let track = tracks[skin] else { return }
        func register(
            _ control: Control, _ index: Int? = nil, rect: CGRect, role: AXRole, label: String, value: String? = nil,
            isSelected: Bool = false, isFocused: Bool, numericValue: Double? = nil, numericRange: ClosedRange<Double>? = nil
        ) {
            guard !rect.intersection(visibleClip).isEmpty else { return }
            let id = Self.hitID(skin, control, index)
            visibleHitIDs.insert(id)
            ctx.registerHit(HitRegion(
                id: id, rectPt: rect, zOrder: 30, role: role, label: label, value: value,
                groupID: index == nil ? nil : Self.hitID(skin, control), isSelected: isSelected, isFocused: isFocused,
                suppressDefaultFocusRing: true, focusGroupID: index == nil ? nil : Self.hitID(skin, control),
                numericValue: numericValue, numericRange: numericRange
            ))
        }
        if !track.toggle.isEmpty {
            register(
                .reverb, rect: track.toggle, role: .toggle, label: "Reverb", value: reverb.state.axValueString,
                isSelected: reverb.isOn, isFocused: frame.isFocused(skin, .reverb)
            )
        }
        if !track.level.isEmpty {
            register(
                .level, rect: track.level.insetBy(dx: -4, dy: -(24 - track.level.height) * 0.5), role: .slider, label: "Level", value: levelText,
                isFocused: frame.isFocused(skin, .level), numericValue: Double(level.value), numericRange: level.numericRange
            )
        }
        if skin != .glass { // `drawGlass` passes `visibleClip` to `drawSegmentedControl` and records its registered segment IDs directly
            for (index, item) in width.items.enumerated() {
                let isSelected = item.id == width.selectedID
                register(
                    .width, index, rect: frame.slots.segment(CGFloat(index), gapPt: 0, in: ctx), role: .tab, label: item.label,
                    isSelected: isSelected, isFocused: isSelected && frame.isFocused(skin, .width)
                )
            }
        }
        for (index, space) in Self.spaces.enumerated() {
            let isSelected = selection.isSelected(space)
            register(
                .space, index, rect: frame.slots.row(index), role: .toggleChip, label: space, value: isSelected ? "1" : "0",
                isSelected: isSelected, isFocused: space == selection.focusID && frame.isFocused(skin, .space)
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

    // MARK: - Skin 1: Native macOS Liquid Glass

    private func drawGlass(into ctx: RenderContext, _ frame: Frame, visibleClip: CGRect) -> Tracks {
        let s = frame.slots, pal = ctx.palette
        ctx.addRect(s.column, radiusPt: ctx.themeRadius(18), fill: pal.surface, border: pal.border, borderWidthPt: 0.75, continuous: true)

        // Wallpaper for the capsule to refract
        let top: SIMD4<Float> = pal.isLight ? SIMD4(0.55, 0.78, 0.98, 1) : SIMD4(0.10, 0.22, 0.50, 1)
        let bottom: SIMD4<Float> = pal.isLight ? SIMD4(0.93, 0.78, 0.94, 1) : SIMD4(0.42, 0.16, 0.44, 1)
        ctx.addRect(s.hero, radiusPt: ctx.themeRadius(12), fill: top, fillBottom: bottom, continuous: true)
        let orb = s.hero.height * 0.7
        ctx.addRect(CGRect(x: s.hero.midX - orb * 1.35, y: s.hero.midY - orb * 0.6, width: orb, height: orb), radiusPt: Float(orb) * 0.5, fill: SIMD4(1.0, 0.62, 0.36, pal.isLight ? 0.75 : 0.65))
        ctx.addRect(CGRect(x: s.hero.midX + orb * 0.35, y: s.hero.midY - orb * 0.4, width: orb, height: orb), radiusPt: Float(orb) * 0.5, fill: SIMD4(0.20, 0.78, 0.74, pal.isLight ? 0.70 : 0.60))
        let capsule = CGRect(x: s.hero.midX - min(76, s.hero.width * 0.44), y: s.hero.midY - 18, width: min(152, s.hero.width * 0.88), height: 36)
        ctx.addLiquidGlass(capsule, radiusPt: 18, layer: .glassChrome)
        ctx.drawLabel("Liquid Glass", in: capsule, role: .semibold, sizePt: 13.5, ink: ctx.glassInk(.primary), alignment: .center, horizontalInsetPt: 10, layer: .glassChrome)

        let form = s.toggle.union(s.level)
        ctx.addRect(form, radiusPt: ctx.themeRadius(10), fill: pal.surfaceElevated, border: pal.border, borderWidthPt: 0.5, continuous: true)
        ctx.addRect(CGRect(x: form.minX + 12, y: s.toggle.maxY, width: form.width - 24, height: 0.5), fill: pal.border)
        ctx.drawLabel("Reverb", in: s.toggle, ink: ctx.ink(.primary), horizontalInsetPt: 12)
        let toggle = MacOSControls.drawSwitch(
            into: ctx, id: reverb.id, rectPt: s.toggleTrack(MacOSControls.switchTrackSizePt, insetPt: 12, in: ctx), isOn: reverb.isOn,
            progress: frame.toggle, dragProgress: reverb.dragProgress, isPressed: reverb.isPressed,
            isFocused: frame.isFocused(.glass, .reverb), state: controlState, registerHit: false
        )
        let caption = CGRect(x: s.level.minX, y: s.level.minY + 6, width: s.level.width, height: s.level.height * 0.42)
        let captionRest = drawLevelText(into: ctx, rect: caption.insetBy(dx: 12, dy: 0), ink: ctx.ink(.secondary))
        ctx.drawLabel("Level", in: captionRest, ink: ctx.ink(.primary))
        let levelTrack = MacOSControls.drawSlider(
            into: ctx, id: level.id, rectPt: CGRect(x: s.level.minX + 12, y: s.level.maxY - 28, width: s.level.width - 24, height: 16),
            value: level.normalized, knobWidthPt: Skin.glass.knobWidthPt, isDragging: level.isDragging,
            isFocused: frame.isFocused(.glass, .level), state: controlState, registerHit: false
        )

        let segments = CGRect(x: s.choice.minX, y: s.choice.midY - 12, width: s.choice.width, height: 24)
        let segHitsBefore = ctx.hitRegions.count
        MacOSControls.drawSegmentedControl(
            into: ctx, idPrefix: Self.hitID(.glass, .width), rectPt: segments, segments: Self.widths, selectedIndex: width.selectedIndex,
            focusedID: frame.isFocused(.glass, .width) ? Self.hitID(.glass, .width, width.selectedIndex) : nil,
            clipPt: visibleClip, zOrder: 30
        )
        for region in ctx.hitRegions[segHitsBefore...] {
            visibleHitIDs.insert(region.id)
        }
        if frame.isFocused(.glass, .width) {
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

    // MARK: - Skin 2: Swiss Editorial

    private func drawEditorial(into ctx: RenderContext, _ frame: Frame) -> Tracks {
        let s = frame.slots, isLight = ctx.palette.isLight
        let paper = Self.gray(isLight ? 1 : 0.035)
        let ink = Self.gray(isLight ? 0.05 : 0.97)
        let quiet = Self.gray(isLight ? 0.38 : 0.66)
        let hairline = Self.gray(isLight ? 0 : 1, 0.20)
        let red: SIMD4<Float> = isLight ? SIMD4(0.86, 0.08, 0.06, 1) : SIMD4(1.0, 0.30, 0.24, 1)
        func ring(_ rect: CGRect) { ctx.addRect(rect.insetBy(dx: -4, dy: -4), fill: .zero, border: red, borderWidthPt: 1.5) }
        func rule(_ y: CGFloat, _ height: CGFloat, _ color: SIMD4<Float>) {
            ctx.addRect(CGRect(x: s.hero.minX, y: y, width: s.hero.width, height: height), fill: color)
        }

        ctx.addRect(s.column, fill: paper, border: hairline, borderWidthPt: 0.75)
        rule(s.hero.minY, 4, ink)
        ctx.drawLabel("Editorial", in: CGRect(x: s.hero.minX, y: s.hero.minY + 18, width: s.hero.width, height: 48), role: .bold, sizePt: 34, trackingPt: -1.1, ink: .solid(ink), applyTextScale: false)

        rule(s.toggle.minY, 1, ink)
        ctx.drawLabel("Reverb", in: s.toggle, role: .medium, sizePt: 14, ink: .solid(ink))
        let toggle = s.toggleTrack(CGSize(width: 18 + Skin.editorial.toggleTravelPt + 6, height: 24), in: ctx)
        ctx.addRect(toggle, fill: .zero, border: ink, borderWidthPt: 1)
        ctx.addRect(CGRect(x: toggle.minX, y: toggle.minY, width: toggle.width * CGFloat(frame.toggle), height: toggle.height), fill: ink)
        let thumb = CGRect(x: toggle.minX + 3 + Skin.editorial.toggleTravelPt * CGFloat(frame.toggle), y: toggle.minY + 3, width: 18, height: 18)
        ctx.addRect(thumb, fill: paper, border: ink, borderWidthPt: 1.5)
        if frame.isFocused(.editorial, .reverb) { ring(toggle) }

        rule(s.level.minY, 0.5, hairline)
        let caption = CGRect(x: s.level.minX, y: s.level.minY + 6, width: s.level.width, height: s.level.height * 0.5)
        let captionRest = drawLevelText(into: ctx, rect: caption, role: .bold, sizePt: 22, trackingPt: -0.5, ink: .solid(ink))
        ctx.drawLabel("Level", in: captionRest, role: .medium, sizePt: 14, ink: .solid(ink))
        let track = CGRect(x: s.level.minX, y: s.level.maxY - 17, width: s.level.width, height: 2)
        let geometry = SliderGeometry(trackRect: track, knobWidthPt: Skin.editorial.knobWidthPt)
        let center = geometry.knobCenterX(normalized: level.normalized)
        ctx.addRect(track, fill: hairline)
        ctx.addRect(CGRect(x: track.minX, y: track.minY, width: center - track.minX, height: track.height), fill: ink)
        let dot = CGRect(x: geometry.knobMinX(normalized: level.normalized), y: track.midY - 6, width: geometry.knobWidthPt, height: 12)
        ctx.addRect(dot, radiusPt: 6, fill: level.isDragging ? red : ink)
        if frame.isFocused(.editorial, .level) {
            ctx.addRect(dot.insetBy(dx: -4, dy: -4), radiusPt: 10, fill: .zero, border: red, borderWidthPt: 1.5)
        }

        rule(s.choice.maxY - 0.5, 0.5, hairline)
        for (index, item) in width.items.enumerated() {
            let isSelected = item.id == width.selectedID
            let isHovered = frame.hoveredID == Self.hitID(.editorial, .width, index)
            ctx.drawLabel(
                item.label, in: s.segment(CGFloat(index), gapPt: 16, in: ctx), role: isSelected ? .bold : .regular, sizePt: 14,
                ink: .solid(isSelected || isHovered ? ink : quiet)
            )
        }
        let tab = s.segment(frame.widthPosition, gapPt: 16, in: ctx)
        ctx.addRect(CGRect(x: tab.minX, y: tab.maxY - 2, width: tab.width, height: 2), fill: red)
        if frame.isFocused(.editorial, .width) { ring(tab.insetBy(dx: 0, dy: 3)) }

        for (index, space) in Self.spaces.enumerated() {
            let row = s.row(index)
            let isSelected = selection.isSelected(space)
            if isSelected {
                ctx.addRect(ctx.rtlRect(CGRect(x: row.minX, y: row.midY - 9, width: 3, height: 18), in: row), fill: red)
            }
            if space == selection.focusID, frame.isFocused(.editorial, .space) { ring(row.insetBy(dx: 0, dy: 5)) }
            let isHovered = frame.hoveredID == Self.hitID(.editorial, .space, index)
            ctx.drawLabel(space, in: row, role: isSelected ? .bold : .regular, sizePt: 15, trackingPt: -0.2, ink: .solid(isSelected || isHovered ? ink : quiet), horizontalInsetPt: 14)
        }
        return Tracks(toggle: toggle, level: track)
    }

    // MARK: - Skin 3: Studio Hardware

    /// Painted metal keeps its own colors in Light and Dark, like the hardware it depicts.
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

        // Chassis with four slotted screws
        ctx.addRect(s.column, radiusPt: 8, fill: Self.gray(0.235), fillBottom: Self.gray(0.125), border: Self.gray(0.40), borderWidthPt: 0.75)
        for (index, x) in [s.column.minX + 9, s.column.maxX - 9].enumerated() {
            for (row, y) in [s.column.minY + 9, s.column.maxY - 9].enumerated() {
                ctx.addRect(CGRect(x: x - 4, y: y - 4, width: 8, height: 8), radiusPt: 4, fill: Self.gray(0.62), fillBottom: Self.gray(0.34), border: Self.gray(0.05), borderWidthPt: 0.5)
                let slope: CGFloat = (index + row) % 2 == 0 ? 2.2 : -2.2
                ctx.addLine(from: CGPoint(x: x - 2.2, y: y - slope), to: CGPoint(x: x + 2.2, y: y + slope), widthPt: 1, color: Self.gray(0.12))
            }
        }

        // Display: current space over a level meter
        recess(s.hero, 5)
        let screen = s.hero.insetBy(dx: 12, dy: 8)
        ctx.drawLabel(currentSpace, in: CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: 30), role: .monoMedium, sizePt: 15, ink: .solid(reverb.isOn ? amber : unlit * 2), applyTextScale: false)
        let bars = 24
        let pitch = screen.width / CGFloat(bars)
        for bar in 0..<bars {
            let threshold = Float(bar) / Float(bars)
            let isLit = reverb.isOn && level.normalized > threshold
            let color: SIMD4<Float> = threshold >= 0.9 ? SIMD4(1.0, 0.30, 0.22, 1) : (threshold >= 0.7 ? amber : SIMD4(0.36, 0.86, 0.44, 1))
            ctx.addRect(
                CGRect(x: screen.minX + pitch * CGFloat(bar), y: screen.maxY - 16, width: pitch - 2, height: 14), radiusPt: 1,
                fill: isLit ? color : SIMD4(color.x * 0.18, color.y * 0.18, color.z * 0.18, 1)
            )
        }

        // Rocker and LED
        ctx.drawLabel("REVERB", in: s.toggle, role: .semibold, sizePt: 11, trackingPt: 0.8, ink: .solid(engraved))
        let toggle = s.toggleTrack(CGSize(width: 24 + Skin.studio.toggleTravelPt + 4, height: 28), in: ctx)
        let led = ctx.rtlRect(CGRect(x: s.toggle.maxX - toggle.width - 20, y: s.toggle.midY - 4, width: 8, height: 8), in: s.toggle)
        if frame.toggle > 0.01 {
            ctx.addSoftShadow(led, radiusPt: 4, sigmaPt: 4, offsetYPt: 0, color: amber, opacity: frame.toggle * 0.8)
        }
        ctx.addRect(led, radiusPt: 4, fill: simd_mix(unlit, amber, SIMD4(repeating: frame.toggle)), border: Self.gray(0), borderWidthPt: 0.75)
        recess(toggle, 5)
        // Glyphs draw above every shape in their layer, so the legend under the rocker has to fade out.
        for (label, side, opacity) in [("I", toggle.minX, frame.toggle), ("O", toggle.maxX - 28, 1 - frame.toggle)] {
            ctx.drawLabel(label, in: CGRect(x: side, y: toggle.minY, width: 28, height: toggle.height), role: .semibold, sizePt: 11, ink: .solid(label == "I" ? amber : Self.gray(0.55)), alignment: .center, opacity: opacity, applyTextScale: false)
        }
        let rocker = CGRect(x: toggle.minX + 2 + Skin.studio.toggleTravelPt * CGFloat(frame.toggle), y: toggle.minY + 2, width: 24, height: 24)
        ctx.addRect(rocker, radiusPt: 3.5, fill: Self.gray(0.52), fillBottom: Self.gray(0.26), border: Self.gray(0.68), borderWidthPt: 0.75)
        for groove in -1...1 {
            ctx.addRect(CGRect(x: rocker.midX + CGFloat(groove) * 4 - 0.5, y: rocker.minY + 6, width: 1, height: 12), fill: Self.gray(0.10))
        }
        if frame.isFocused(.studio, .reverb) { ring(toggle, 5) }

        // Fader
        let caption = CGRect(x: s.level.minX, y: s.level.minY + 3, width: s.level.width, height: s.level.height * 0.4)
        let captionRest = drawLevelText(into: ctx, rect: caption, role: .monoMedium, sizePt: 12, ink: .solid(amber))
        ctx.drawLabel("LEVEL", in: captionRest, role: .semibold, sizePt: 11, trackingPt: 0.8, ink: .solid(engraved))
        let groove = CGRect(x: s.level.minX, y: s.level.maxY - 21, width: s.level.width, height: 6)
        let geometry = SliderGeometry(trackRect: groove, knobWidthPt: Skin.studio.knobWidthPt)
        for tick in 0...6 {
            let x = geometry.knobCenterX(normalized: Float(tick) / 6)
            ctx.addRect(CGRect(x: x - 0.5, y: groove.midY - 13, width: 1, height: 26), fill: Self.gray(1, 0.22))
        }
        recess(groove, 3)
        let cap = CGRect(x: geometry.knobMinX(normalized: level.normalized), y: groove.midY - 12, width: geometry.knobWidthPt, height: 24)
        ctx.addSoftShadow(cap, radiusPt: 3, sigmaPt: 4, offsetYPt: 3, color: Self.gray(0, 0.55))
        ctx.addRect(cap, radiusPt: 3, fill: Self.gray(0.92), fillBottom: Self.gray(0.58), border: Self.gray(0.16), borderWidthPt: 0.75)
        for notch in [-8, -5, 5, 8] as [CGFloat] {
            ctx.addRect(CGRect(x: cap.midX + notch - 0.5, y: cap.minY + 4, width: 1, height: 16), fill: Self.gray(0.30, 0.8))
        }
        ctx.addRect(CGRect(x: cap.midX - 1, y: cap.minY + 1, width: 2, height: 22), fill: level.isDragging ? SIMD4(0.90, 0.32, 0.05, 1) : Self.gray(0.08))
        if frame.isFocused(.studio, .level) { ring(cap, 3) }

        // Backlit selector
        for (index, item) in width.items.enumerated() {
            let key = s.segment(CGFloat(index), gapPt: 6, in: ctx)
            let isSelected = item.id == width.selectedID
            let isHovered = frame.hoveredID == Self.hitID(.studio, .width, index)
            if isSelected { ctx.addSoftShadow(key, radiusPt: 5, sigmaPt: 6, offsetYPt: 0, color: amber, opacity: 0.45) }
            ctx.addRect(
                key, radiusPt: 5, fill: isSelected ? SIMD4(1.0, 0.80, 0.42, 1) : Self.gray(isHovered ? 0.36 : 0.30),
                fillBottom: isSelected ? SIMD4(0.96, 0.60, 0.14, 1) : Self.gray(isHovered ? 0.25 : 0.19), border: Self.gray(0.04), borderWidthPt: 1
            )
            ctx.drawLabel(item.label, in: key, role: .semibold, sizePt: 12, ink: isSelected ? onAmber : .solid(engraved), alignment: .center, horizontalInsetPt: 4)
            if isSelected, frame.isFocused(.studio, .width) { ring(key, 5) }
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
            if space == selection.focusID, frame.isFocused(.studio, .space) {
                ctx.addRect(row, radiusPt: 3, fill: .zero, border: Self.gray(1), borderWidthPt: 1.5)
            }
            let ink = isSelected ? onAmber : .solid(amber)
            ctx.drawLabel("P\(index + 1)", in: row, role: .monoMedium, sizePt: 12, ink: ink, horizontalInsetPt: 9)
            ctx.drawLabel(space, in: row, role: .monoMedium, sizePt: 12, ink: ink, horizontalInsetPt: 9 + CGFloat(ctx.scaledPt(27)))
        }
        return Tracks(toggle: toggle, level: groove)
    }
}
