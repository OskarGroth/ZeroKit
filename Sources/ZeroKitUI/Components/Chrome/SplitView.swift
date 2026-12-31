import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Chrome Component: Split-Pane View with Shortcut Router & Coalesced Undo/Redo.
///
/// Combines three headless `ZeroKitCore` primitives into a clean native macOS split workspace (`zerokit add split-view`):
/// - `SplitLayout`: draggable, double-click-to-reset, 120 Hz collapsible divider
/// - `UndoStack<InspectorState>`: bounded undo/redo history; each slider drag commits as one step
/// - `ShortcutRouter`: declarative `⌘Z`, `⇧⌘Z`, `⌥⌘S` (collapse sidebar), `⌘0` (reset) with auto-generated badges
public final class SplitView {
    public struct InspectorState: Equatable, Sendable {
        public var exposure: Float
        public var contrast: Float
        public var glassFrost: Float
        public var sidebarCollapsed: Bool

        public init(exposure: Float = 0.5, contrast: Float = 0.5, glassFrost: Float = 1.0, sidebarCollapsed: Bool = false) {
            self.exposure = exposure
            self.contrast = contrast
            self.glassFrost = glassFrost
            self.sidebarCollapsed = sidebarCollapsed
        }
    }

    /// Hit region of the divider: a focusable slider for Tab, the arrow keys, and VoiceOver.
    public static let dividerID = "inspector_split_divider"

    public static func sliderID(for key: String) -> String { "inspector_slider_\(key)" }

    private static func sliderKey(for id: String) -> String? {
        let prefix = "inspector_slider_"
        guard id.hasPrefix(prefix) else { return nil }
        let key = String(id.dropFirst(prefix.count))
        return (key == "exposure" || key == "contrast" || key == "frost") ? key : nil
    }

    public var split = SplitLayout(axis: .horizontal, initialLeadingPt: 260, minLeadingPt: 180, maxLeadingPt: 420, minTrailingPt: 260)
    public var history = UndoStack(initial: InspectorState())
    public let shortcuts = ShortcutRouter()
    public let controlState = ControlStateStore()

    private var sliderRects: [String: CGRect] = [:]
    private var lastLeadClipPt: CGRect = .zero
    /// Live slider drag. `history` stays untouched until the drag commits, so a cancel leaves no undo or redo trace.
    private var activeSlider: SliderBehavior?
    private var sliderTimestamp: Double?

    /// Committed `history.current`, overlaid with the slider being dragged.
    public var state: InspectorState {
        guard let slider = activeSlider else { return history.current }
        return Self.applying(slider, to: history.current)
    }

    public init() {
        registerDefaultShortcuts()
    }

    private func registerDefaultShortcuts() {
        shortcuts.register(id: "inspector.undo", title: "Undo", category: "Edit", chord: .cmd("z")) { [weak self] in
            self?.undo()
        }
        shortcuts.register(id: "inspector.redo", title: "Redo", category: "Edit", chord: .cmdShift("z")) { [weak self] in
            self?.redo()
        }
        shortcuts.register(id: "inspector.toggleSidebar", title: "Toggle Inspector", category: "View", chord: .cmdOpt("s")) { [weak self] in
            self?.toggleSidebar()
        }
        shortcuts.register(id: "inspector.reset", title: "Reset Adjustments", category: "Edit", chord: .cmd("0")) { [weak self] in
            self?.resetAdjustments()
        }
    }

    public func toggleSidebar() {
        cancelLiveDrag()
        var next = history.current
        next.sidebarCollapsed.toggle()
        split.setCollapsed(next.sidebarCollapsed)
        history.record(next, label: next.sidebarCollapsed ? "Collapse Sidebar" : "Expand Sidebar")
    }

    public func resetAdjustments() {
        cancelLiveDrag()
        let next = InspectorState(exposure: 0.5, contrast: 0.5, glassFrost: 1.0, sidebarCollapsed: history.current.sidebarCollapsed)
        history.record(next, label: "Reset Adjustments")
    }

    @discardableResult
    public func undo() -> Bool {
        cancelLiveDrag()
        guard let restored = history.undo() else { return false }
        split.setCollapsed(restored.sidebarCollapsed)
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        cancelLiveDrag()
        guard let restored = history.redo() else { return false }
        split.setCollapsed(restored.sidebarCollapsed)
        return true
    }

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        let splitActive = split.step(dt: dt, reduceMotion: reduceMotion)
        let ctrlActive = controlState.step(dt: dt, reduceMotion: reduceMotion)
        return splitActive || ctrlActive
    }

    /// Pass the host's `focusedID` so the arrow keys move a focused divider or inspector slider; Escape cancels a live drag either way.
    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String? = nil, isEditingText: Bool = false) -> Bool {
        if split.handleKeyDown(event, isFocused: focusedID == Self.dividerID).handled { return true }
        if event.keyCode == 53, cancelLiveDrag() { return true }
        if !split.isCollapsed,
           activeSlider == nil,
           !split.isDraggingDivider,
           event.modifiers.isDisjoint(with: [.command, .control]),
           let key = focusedID.flatMap(Self.sliderKey(for:)),
           sliderRects[key] != nil {
            let before = Self.value(of: key, in: history.current)
            var slider = SliderBehavior(id: key, value: before)
            if slider.handleKeyDown(event, isFocused: true) {
                if slider.value != before {
                    history.record(Self.applying(slider, to: history.current), label: Self.undoLabel(for: key))
                    history.sealCoalescingBoundary()
                }
                return true
            }
        }
        return shortcuts.dispatch(event, activeScopes: ["global"], isEditingText: isEditingText) != nil
    }

    /// VoiceOver increment and decrement on the divider and inspector sliders.
    @discardableResult
    public func handleSliderStep(id: String, delta: Int) -> Bool {
        if id == Self.dividerID {
            split.stepBy(delta)
            return true
        }
        guard !split.isCollapsed,
              activeSlider == nil,
              !split.isDraggingDivider,
              let key = Self.sliderKey(for: id),
              sliderRects[key] != nil else {
            return false
        }
        let before = Self.value(of: key, in: history.current)
        var slider = SliderBehavior(id: key, value: before)
        if slider.stepBy(delta), slider.value != before {
            history.record(Self.applying(slider, to: history.current), label: Self.undoLabel(for: key))
            history.sealCoalescingBoundary()
        }
        return true
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint, clickCount: Int = 1, timestamp: Double? = nil) -> Bool {
        if split.handlePointerDown(at: pointPt, clickCount: clickCount) {
            return true
        }
        guard !split.isCollapsed else { return false }
        for (key, rect) in sliderRects {
            var slider = SliderBehavior(id: key, value: Self.value(of: key, in: history.current))
            if slider.handlePointerDown(at: pointPt, trackRect: rect, viewportClip: lastLeadClipPt.isEmpty ? nil : lastLeadClipPt, hitPaddingX: 4) {
                activeSlider = slider
                sliderTimestamp = timestamp
                return true
            }
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint, timestamp: Double? = nil) {
        if split.isDraggingDivider {
            split.handlePointerDrag(to: pointPt)
            return
        }
        guard !split.isCollapsed else { return }
        if let key = activeSlider?.id, let rect = sliderRects[key] {
            activeSlider?.handlePointerDrag(to: pointPt, trackRect: rect)
            sliderTimestamp = timestamp
        }
    }

    /// Release records exactly one sealed undo step; `cancelled` (or collapsing mid-drag) restores the pre-drag value and records nothing.
    public func handlePointerUp(cancelled: Bool = false) {
        split.handlePointerUp(cancelled: cancelled)
        guard var slider = activeSlider else { return }
        activeSlider = nil
        let result = slider.handlePointerUp(cancelled: cancelled || split.isCollapsed)
        guard result.isCommitted else { return }
        if result.valueChanged {
            history.record(Self.applying(slider, to: history.current), label: Self.undoLabel(for: slider.id), timestamp: sliderTimestamp)
        }
        history.sealCoalescingBoundary()
    }

    /// Rolls back the live slider or divider drag, if any; the eventual pointer-up then commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        let wasResizing = split.handlePointerUp(cancelled: true).handled
        guard activeSlider != nil else { return wasResizing }
        activeSlider = nil
        return true
    }

    private static func value(of key: String, in state: InspectorState) -> Float {
        switch key {
        case "exposure": return state.exposure
        case "contrast": return state.contrast
        default: return state.glassFrost
        }
    }

    private static func applying(_ slider: SliderBehavior, to state: InspectorState) -> InspectorState {
        var next = state
        switch slider.id {
        case "exposure": next.exposure = slider.value
        case "contrast": next.contrast = slider.value
        default: next.glassFrost = slider.value
        }
        return next
    }

    private static func undoLabel(for key: String) -> String {
        switch key {
        case "exposure": return "Adjust Exposure"
        case "contrast": return "Adjust Contrast"
        default: return "Adjust Frost"
        }
    }

    public func draw(into ctx: RenderContext, boundsPt: CGRect, hoveredID: String?, focusedID: String? = nil) {
        let frames = split.resolve(in: boundsPt)
        sliderRects.removeAll(keepingCapacity: true)
        lastLeadClipPt = .zero

        // Leading Inspector Pane
        if frames.leadingRect.width > 12 {
            let lead = frames.leadingRect.insetBy(dx: 6, dy: 6)
            ctx.addRect(lead, radiusPt: 14, fill: ctx.palette.surface, border: ctx.palette.border, borderWidthPt: 0.75, clipPt: lead, layer: .baseChrome)
            ctx.drawText("Inspector", xPt: Float(lead.minX + 14), yPt: Float(lead.minY + 14), role: .semibold, sizePt: 13.5, color: ctx.palette.textPrimary, clipPt: lead, layer: .baseChrome)

            let sliders: [(key: String, title: String, value: Float)] = [
                ("exposure", "Exposure", state.exposure),
                ("contrast", "Contrast", state.contrast),
                ("frost", "Glass Frost", state.glassFrost)
            ]
            var y = lead.minY + 48
            let leadClip = ctx.activeClipPt.map { $0.isNull ? .null : $0.intersection(lead) } ?? lead
            lastLeadClipPt = leadClip.isNull ? .zero : leadClip
            for item in sliders {
                ctx.drawText(item.title, xPt: Float(lead.minX + 14), yPt: Float(y), role: .medium, sizePt: 11.5, color: ctx.palette.textSecondary, clipPt: lead, layer: .baseChrome)
                let valStr = String(format: "%.0f%%", item.value * 100)
                let vw = ctx.atlas.measureWidth(text: valStr, role: .monoMedium, sizePt: 11)
                ctx.drawText(valStr, xPt: Float(lead.maxX - 14 - vw), yPt: Float(y), role: .monoMedium, sizePt: 11, color: ctx.palette.textMuted, clipPt: lead, layer: .baseChrome)

                let sliderRect = CGRect(x: lead.minX + 14, y: y + 14, width: max(20, lead.width - 28), height: 18)
                let isVisible = !sliderRect.intersection(leadClip).isEmpty
                let trackRect = MacOSControls.drawSlider(
                    into: ctx,
                    id: Self.sliderID(for: item.key),
                    rectPt: sliderRect,
                    value: item.value,
                    label: item.title,
                    isDragging: activeSlider?.id == item.key,
                    isFocused: focusedID == Self.sliderID(for: item.key),
                    state: controlState,
                    clipPt: lead,
                    layer: .baseChrome,
                    zOrder: 30,
                    registerHit: isVisible
                )
                if isVisible {
                    sliderRects[item.key] = trackRect
                }
                y += 46
            }

            // Shortcut badge legend auto-generated from ShortcutRouter
            var sy = max(y + 8, lead.maxY - 122)
            for desc in shortcuts.descriptors(activeScopes: ["global"]).prefix(4) {
                guard sy + 20 < lead.maxY - 8 else { break }
                ctx.drawText(desc.title, xPt: Float(lead.minX + 14), yPt: Float(sy), role: .regular, sizePt: 11, color: ctx.palette.textSecondary, clipPt: lead, layer: .baseChrome)
                let badge = desc.chord.displayBadge
                let bw = ctx.atlas.measureWidth(text: badge, role: .monoMedium, sizePt: 10.5)
                let br = CGRect(x: lead.maxX - 14 - bw - 10, y: sy - 2, width: bw + 10, height: 18)
                ctx.addRect(br, radiusPt: 5, fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: lead, layer: .baseChrome)
                let badgeY = ctx.centeredTextOriginY(text: badge, centerYPt: br.midY, role: .monoMedium, sizePt: 10.5, applyTextScale: false)
                ctx.drawText(badge, xPt: Float(br.minX + 5), yPt: badgeY, role: .monoMedium, sizePt: 10.5, color: ctx.palette.textMuted, clipPt: lead, layer: .baseChrome)
                sy += 24
            }
        }

        if let active = activeSlider, sliderRects[active.id] == nil {
            activeSlider = nil
        }

        // Divider (hidden cleanly when collapsed)
        if frames.dividerLineRect.width > 0.1 {
            let isFocused = focusedID == Self.dividerID
            let divCol = (split.isDraggingDivider || isFocused || hoveredID == Self.dividerID) ? ctx.palette.accent : ctx.palette.borderStrong
            let line = CGRect(x: frames.dividerLineRect.midX - 0.75, y: boundsPt.minY + 18, width: 1.5, height: max(20, boundsPt.height - 36))
            ctx.addRect(line, radiusPt: 0.75, fill: divCol, layer: .baseChrome)
            if isFocused { ctx.drawFocusRing(around: line, cornerRadiusPt: 1, layer: .baseChrome) }
            if !split.isCollapsed, !frames.dividerHitRect.isEmpty {
                ctx.registerHit(HitRegion(
                    id: Self.dividerID, rectPt: frames.dividerHitRect, zOrder: 40, role: .slider, label: "Resize Inspector",
                    value: "\(Int(frames.effectiveLeadingExtentPt.rounded())) pt", isFocused: isFocused, cursor: .resizeLeftRight,
                    suppressDefaultFocusRing: true, numericValue: Double(frames.effectiveLeadingExtentPt), numericRange: split.numericRange
                ))
            }
        }

        // Trailing Preview Canvas (rich optical backdrop modulated by Exposure/Contrast so Liquid Glass lensing shines!)
        let trail = frames.trailingRect.insetBy(dx: 6, dy: 6)
        let exp = 0.45 + state.exposure * 0.75
        let con = 0.45 + state.contrast * 0.75
        ctx.addRect(
            trail,
            radiusPt: 14,
            fill: SIMD4(min(1, 0.12 * exp), min(1, 0.24 * exp), min(1, 0.56 * con), 1.0),
            fillBottom: SIMD4(min(1, 0.56 * con), min(1, 0.18 * exp), min(1, 0.46 * exp), 1.0),
            border: ctx.palette.border,
            borderWidthPt: 0.75,
            clipPt: trail,
            layer: .baseChrome
        )
        let orb1 = CGRect(x: trail.midX - 165, y: trail.midY - 90, width: 156, height: 156)
        let orb2 = CGRect(x: trail.midX + 18, y: trail.midY - 46, width: 164, height: 164)
        let orb3 = CGRect(x: trail.midX - 42, y: trail.midY + 6, width: 112, height: 112)
        ctx.addRect(orb1, radiusPt: 78, fill: SIMD4(min(1, 0.16 * exp), min(1, 0.84 * con), min(1, 0.78 * exp), 0.74), clipPt: trail, layer: .baseChrome)
        ctx.addRect(orb2, radiusPt: 82, fill: SIMD4(min(1, 0.98 * exp), min(1, 0.64 * con), min(1, 0.22 * exp), 0.78), clipPt: trail, layer: .baseChrome)
        ctx.addRect(orb3, radiusPt: 56, fill: SIMD4(min(1, 0.56 * con), min(1, 0.40 * exp), min(1, 0.98 * con), 0.72), clipPt: trail, layer: .baseChrome)

        let pill = CGRect(x: trail.midX - 110, y: trail.midY - 26, width: 220, height: 52)
        ctx.addSoftShadow(pill, radiusPt: 26, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, ctx.palette.isLight ? 0.10 : 0.30), occluderOpaque: true, clipPt: trail, layer: .glassChrome)
        ctx.addLiquidGlass(pill, radiusPt: 26, strength: max(0.2, state.glassFrost), clipPt: trail, layer: .glassChrome)
        let status = history.canUndo ? "Undo: \(history.undoLabel ?? "")" : "Drag sliders · ⌘Z to undo"
        let sw = ctx.atlas.measureWidth(text: status, role: .medium, sizePt: 12)
        let lbl = ctx.glassInk(.primary)
        let statusY = ctx.centeredTextOriginY(centerYPt: pill.midY, role: .medium, sizePt: 12, applyTextScale: false)
        ctx.drawText(status, xPt: Float(pill.midX - sw * 0.5), yPt: statusY, role: .medium, sizePt: 12, ink: lbl, clipPt: pill, layer: .glassChrome)
    }
}
