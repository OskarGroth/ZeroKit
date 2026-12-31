import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

/// Copy-and-own Blueprint 15: Native Form Controls & Spring Disclosure Kit.
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy into your app via:
///   `swift run zerokit add form-controls ./Sources/MyApp/Blueprints`
///
/// Designed for macOS/iOS settings panels, inspectors, and Menu Bar popovers (`ZeroKitPopoverViewController`):
/// - Grouped `FormCard` with concentric inner radii (`Theme.concentricRadius`) & adaptive backdrop tint
/// - Spring-animated `DisclosureCard` (120 Hz `Spring1D` height reveal + `clipPt` + body fade + `0 Hz` idle settle)
/// - `Spring1D` + `OKLab` Toggle Switch rows (click + keyboard `Space`/`Return`, `AXRole.toggle`)
/// - Continuous / stepped Slider row (drag, click-to-jump, keyboard `←`/`→`/`Home`/`End`, VoiceOver `handleSliderStep`, `AXRole.slider`)
/// - Spring-gliding Segmented Picker (concentric inner pill, keyboard `←`/`→`, `AXRole.radioButton`)
/// - PopUp Menu Trigger row exposing `lastPopUpAnchorRectPt` for `canvasView.openAnchoredGlassMenu(...)`
/// - Primary, Secondary, and Destructive Push Buttons with `Theme.accessibleForeground`
/// - Bounded vertical `ScrollAxisState` + auto-scroll focused control into view on short viewports
/// - Opt-in automatic keyboard focus rings (`ctx.drawsDefaultFocusRing = true`) & dynamic `preferredHeightPt()`
public final class FormControlsBlueprint {
    public enum ButtonVariant: Sendable {
        case primary
        case secondary
        case destructive
    }

    public struct FormMetrics: Sendable {
        public var cardCornerRadiusPt: Float = 14
        public var cardPaddingPt: CGFloat = 12
        public var rowHeightPt: CGFloat = 34
        public var sectionGapPt: CGFloat = 10
        public init() {}
    }

    // MARK: - Live State (Copy & Reshape Freely)

    public var metrics = FormMetrics()

    /// Vertical scroll axis automatically activated when viewport height is shorter than `preferredHeightPt()`.
    public var scrollY = ScrollAxisState()

    /// When `true` (e.g. hosted inside `ZeroKitPopoverViewController` over `ZeroKitBackdropBlurView`),
    /// omits the opaque canvas background fill and adapts surface contrast via `ctx.behindWindowLuma`.
    public var transparentBackdrop: Bool = false

    /// Toggles
    public var launchAtLogin: Bool = true
    public var adaptiveVibrancy: Bool = true

    /// Continuous slider in `[0.0 ... 1.0]`; mutate via `setBlurIntensity(_:)` so NaN/Inf values are sanitized.
    public var blurIntensity: Float { blurSlider.value }
    public var blurStep: Float = 0.0 { // > 0 snaps slider values (e.g. 0.05)
        didSet {
            blurSlider.step = blurStep.isFinite ? max(0, blurStep) : 0
            blurSlider.largeStep = max(Self.blurLargeStep, blurSlider.step)
        }
    }
    private static let blurLargeStep: Float = 0.1
    private var blurSlider = SliderBehavior(id: "form.slider.blur", value: 0.65, step: 0, largeStep: blurLargeStep)

    /// Segmented control (0 = Auto, 1 = Dark, 2 = Light)
    public var appearanceIndex: Int = 0
    public let appearanceOptions: [String] = ["Auto", "Dark", "Light"]

    /// PopUp menu selection
    public var profileOptions: [String] = ["Studio Display (120 Hz)", "Built-in Liquid Retina XDR", "All Displays"]
    public var selectedProfileIndex: Int = 0

    /// Spring-animated Disclosure Card ("Advanced Metal Pipeline")
    public var isDisclosureExpanded: Bool = false {
        didSet {
            // Collapsing hides the stats switch, so a press on it is abandoned rather than committed.
            if !isDisclosureExpanded, activeToggle?.id == "form.toggle.stats" { activeToggle = nil }
        }
    }
    public var showFrameStats: Bool = false
    public var statusMessage: String = "Ready · 0 Hz idle"
    public var actionCount: Int = 0

    /// Optional host hook for macOS `canvasView.openAnchoredGlassMenu(_:anchorRectPt:)`.
    /// When `nil`, clicking the PopUp trigger cycles `selectedProfileIndex` cleanly in pure `ZeroKitCore`.
    public var onOpenPopUpMenu: ((_ anchorRectPt: CGRect, _ options: [String], _ selectedIndex: Int) -> Void)? = nil

    /// Optional host hook invoked when user clicks the primary "Apply" or destructive "Reset" buttons.
    public var onPrimaryAction: (() -> Void)? = nil
    public var onResetAction: (() -> Void)? = nil

    /// Last measured total content height (points) — pass to `ZeroKitPopoverViewController.updatePreferredHeight(...)`.
    public private(set) var lastContentHeightPt: CGFloat = 384

    /// Last drawn anchor rect for the PopUp menu button (window/canvas points).
    public private(set) var lastPopUpAnchorRectPt: CGRect = .zero

    // MARK: - Springs & Drag State

    public let controlState = ControlStateStore()
    private var disclosureSpring = Spring1D(value: 0, target: 0, stiffness: 360, damping: 32)

    private var lastBoundsPt: CGRect = .zero
    private var sliderTrackRectPt: CGRect = .zero
    private var switchRects: [String: CGRect] = [:]
    private var activeToggle: ToggleBehavior?
    /// `true` while a touch claimed by `handleTouchBegan(at:)` is only scrolling. iOS hosts return this from
    /// `claimedTouchAllowsTap(id:pointPt:)` so a stationary touch still activates the control underneath.
    public private(set) var isTouchScrolling: Bool = false
    private var lastTouchY: CGFloat = 0
    private var pressedID: String? = nil

    public init(transparentBackdrop: Bool = false) {
        self.transparentBackdrop = transparentBackdrop
        syncSpringTargets(snap: true)
    }

    // MARK: - Index Normalization Helpers

    private var normalizedAppearanceIndex: Int {
        guard !appearanceOptions.isEmpty else { return 0 }
        return max(0, min(appearanceOptions.count - 1, appearanceIndex))
    }

    private var normalizedProfileIndex: Int {
        guard !profileOptions.isEmpty else { return 0 }
        return max(0, min(profileOptions.count - 1, selectedProfileIndex))
    }

    // MARK: - Spring & Scroll Step (0 Hz Idle When Settled)

    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        syncSpringTargets(snap: reduceMotion)
        let safeDt = max(0, min(0.05, dt.isFinite ? dt : 0))
        var active = false
        if controlState.step(dt: safeDt, reduceMotion: reduceMotion) { active = true }
        if !reduceMotion {
            if disclosureSpring.step(dt: safeDt) { active = true }
        }
        if scrollY.step(dt: safeDt) { active = true }
        return active
    }

    private func syncSpringTargets(snap: Bool) {
        for id in Self.toggleIDs {
            let toggle = toggleBehavior(id: id)
            _ = controlState.resolveSwitchProgress(id: id, isOn: toggle.isOn, dragProgress: toggle.dragProgress, reduceMotion: snap)
        }
        let tDisc: Float = isDisclosureExpanded ? 1 : 0
        if snap {
            disclosureSpring.snap(to: tDisc)
        } else {
            disclosureSpring.target = tDisc
        }
    }

    /// Computes exact dynamic height for the current state (including live spring-interpolated DisclosureCard height).
    public func preferredHeightPt() -> CGFloat {
        let pad: CGFloat = 14
        let gap = metrics.sectionGapPt
        let headerH: CGFloat = 34
        let card1H: CGFloat = 122   // 2 toggles + slider
        let card2H: CGFloat = 86    // segmented + popup
        let discCollapsedH: CGFloat = 40
        let discExpandedExtraH: CGFloat = 82
        let tDisc = CGFloat(max(0, min(1, disclosureSpring.value)))
        let discH = discCollapsedH + discExpandedExtraH * tDisc
        let footerH: CGFloat = 34
        return ceil(pad * 2 + headerH + gap + card1H + gap + card2H + gap + discH + gap + footerH)
    }

    // MARK: - Scene Drawing

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String? = nil,
        focusedID: String? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        // Opt-in automatic keyboard-only focus rings for every HitRegion registered below!
        ctx.drawsDefaultFocusRing = true
        lastBoundsPt = boundsPt
        switchRects.removeAll(keepingCapacity: true)

        let contentH = preferredHeightPt()
        lastContentHeightPt = contentH
        scrollY.contentExtent = Float(contentH)
        scrollY.viewportExtent = Float(max(1, boundsPt.height))
        let maxScroll = scrollY.maxOffset
        if !scrollY.isGestureActive && !scrollY.isAnimating {
            if scrollY.offset < 0 { scrollY.offset = 0 }
            else if scrollY.offset > maxScroll { scrollY.offset = maxScroll }
        }

        // Auto-scroll keyboard-focused control into view on short viewports
        if let fid = focusedID, maxScroll > 0.5 {
            autoScrollFocusedControlIntoView(focusedID: fid, boundsPt: boundsPt, maxScroll: maxScroll)
        }

        let pal = ctx.palette
        if !transparentBackdrop {
            ctx.addRect(boundsPt, radiusPt: 0, fill: pal.canvasBg, clipPt: boundsPt, layer: layer)
        }

        if contentH > boundsPt.height + 0.5 {
            ctx.registerScrollZone(id: "form_controls_v", rectPt: boundsPt)
        }

        let outerPad: CGFloat = 14
        let contentX = boundsPt.minX + outerPad
        let contentW = max(220, boundsPt.width - outerPad * 2)
        var y = boundsPt.minY + outerPad - CGFloat(scrollY.offset)
        let gap = metrics.sectionGapPt
        let outerR = ctx.themeRadius(metrics.cardCornerRadiusPt)

        // Adaptive card fill & ink when floating over behind-window WindowServer blur
        let primaryInk = transparentBackdrop ? ctx.adaptiveGlassInk(.primary) : ctx.ink(.primary, on: .palette)
        let secondaryInk = transparentBackdrop ? ctx.adaptiveGlassInk(.secondary) : ctx.ink(.secondary, on: .palette)
        let primaryText = primaryInk.color
        let primaryVib = primaryInk.vibrancy
        let secondaryText = secondaryInk.color
        let secondaryVib = secondaryInk.vibrancy

        let cardFill: SIMD4<Float> = {
            if transparentBackdrop {
                let darkTint = SIMD4<Float>(0.12, 0.13, 0.16, 0.42)
                let lightTint = SIMD4<Float>(0.97, 0.98, 1.0, 0.56)
                return ctx.adaptiveGlassTint(darkTint: darkTint, lightTint: lightTint, midtoneAlphaBoost: 0.22)
            }
            return pal.surfaceElevated
        }()

        // 0. Header Bar
        let headerH: CGFloat = 34
        let headerRect = CGRect(x: contentX, y: y, width: contentW, height: headerH)
        let badgeRect = CGRect(x: headerRect.minX, y: headerRect.minY + 3, width: 28, height: 28)
        let badgeFill = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.18)
        ctx.addRect(badgeRect, radiusPt: ctx.themeRadius(8), fill: badgeFill, clipPt: boundsPt, layer: layer)
        ctx.drawSymbol("slider.horizontal.3", centerXPt: Float(badgeRect.midX), centerYPt: Float(badgeRect.midY), pointSize: 13, role: .semibold, color: pal.accent, clipPt: boundsPt, layer: layer)

        ctx.drawText("Display & Motion", xPt: Float(badgeRect.maxX + 10), yPt: Float(headerRect.minY + 1), role: .semibold, sizePt: 14, color: primaryText, maxWidthPt: contentW - 110, clipPt: boundsPt, layer: layer, vibrancy: primaryVib)
        ctx.drawText(statusMessage, xPt: Float(badgeRect.maxX + 10), yPt: Float(headerRect.minY + 18), role: .regular, sizePt: 11, color: secondaryText, maxWidthPt: contentW - 110, clipPt: boundsPt, layer: layer, vibrancy: secondaryVib)

        // Live Luma readout pill when behindWindowLuma is active
        if let luma = ctx.behindWindowLuma {
            let lumaLabel = String(format: "Luma %.2f", luma)
            let lw = ctx.measureWidth(lumaLabel, role: .medium, sizePt: 10.5) + 14
            let lr = CGRect(x: headerRect.maxX - lw, y: headerRect.minY + 7, width: lw, height: 20)
            ctx.addRect(lr, radiusPt: 10, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: boundsPt, layer: layer)
            ctx.drawText(lumaLabel, xPt: Float(lr.minX + 7), yPt: Float(lr.minY + 4), role: .medium, sizePt: 10.5, color: pal.textSecondary, clipPt: boundsPt, layer: layer)
        }
        y += headerH + gap

        // 1. Card 1: Toggles & Slider
        let card1H: CGFloat = 122
        let card1 = CGRect(x: contentX, y: y, width: contentW, height: card1H)
        Self.drawFormCard(ctx: ctx, rectPt: card1, radiusPt: outerR, fill: cardFill, border: pal.border, clipPt: boundsPt, layer: layer)

        let pad = metrics.cardPaddingPt
        let innerX = card1.minX + pad
        let innerW = max(120, card1.width - pad * 2)

        // Row 1: Launch at Login toggle
        let row1 = CGRect(x: innerX, y: card1.minY + 6, width: innerW, height: 34)
        switchRects["form.toggle.launch"] = Self.drawToggleRow(
            ctx: ctx,
            behavior: toggleBehavior(id: "form.toggle.launch"),
            title: "Launch at Login",
            state: controlState,
            rectPt: row1,
            hoveredID: hoveredID,
            focusedID: focusedID,
            textColor: primaryText,
            vibrancy: primaryVib,
            clipPt: boundsPt,
            layer: layer
        )
        Self.drawDivider(ctx: ctx, x: innerX, y: row1.maxY + 2, width: innerW, color: pal.border, clipPt: boundsPt, layer: layer)

        // Row 2: Adaptive Vibrancy toggle
        let row2 = CGRect(x: innerX, y: row1.maxY + 4, width: innerW, height: 34)
        switchRects["form.toggle.vibrancy"] = Self.drawToggleRow(
            ctx: ctx,
            behavior: toggleBehavior(id: "form.toggle.vibrancy"),
            title: "Adaptive Luma Vibrancy",
            state: controlState,
            rectPt: row2,
            hoveredID: hoveredID,
            focusedID: focusedID,
            textColor: primaryText,
            vibrancy: primaryVib,
            clipPt: boundsPt,
            layer: layer
        )
        Self.drawDivider(ctx: ctx, x: innerX, y: row2.maxY + 2, width: innerW, color: pal.border, clipPt: boundsPt, layer: layer)

        // Row 3: Glass Frost Slider
        let row3 = CGRect(x: innerX, y: row2.maxY + 4, width: innerW, height: 36)
        sliderTrackRectPt = Self.drawSliderRow(
            ctx: ctx,
            behavior: blurSlider,
            title: "Glass Frost",
            valueLabel: "\(Int((blurIntensity * 100).rounded()))%",
            rectPt: row3,
            state: controlState,
            hoveredID: hoveredID,
            focusedID: focusedID,
            textColor: primaryText,
            secondaryColor: secondaryText,
            vibrancy: primaryVib,
            clipPt: boundsPt,
            layer: layer
        )
        y += card1H + gap

        // 2. Card 2: Segmented Picker + PopUp Menu Trigger
        let card2H: CGFloat = 86
        let card2 = CGRect(x: contentX, y: y, width: contentW, height: card2H)
        Self.drawFormCard(ctx: ctx, rectPt: card2, radiusPt: outerR, fill: cardFill, border: pal.border, clipPt: boundsPt, layer: layer)

        let segRow = CGRect(x: innerX, y: card2.minY + 7, width: innerW, height: 34)
        Self.drawSegmentedRow(
            ctx: ctx,
            idPrefix: "form.seg.appearance",
            title: "Appearance",
            options: appearanceOptions,
            selectedIndex: normalizedAppearanceIndex,
            thumbPosition: Float(normalizedAppearanceIndex),
            rectPt: segRow,
            hoveredID: hoveredID,
            focusedID: focusedID,
            textColor: primaryText,
            vibrancy: primaryVib,
            clipPt: boundsPt,
            layer: layer
        )
        Self.drawDivider(ctx: ctx, x: innerX, y: segRow.maxY + 3, width: innerW, color: pal.border, clipPt: boundsPt, layer: layer)

        let popupRow = CGRect(x: innerX, y: segRow.maxY + 6, width: innerW, height: 34)
        let profIdx = normalizedProfileIndex
        let currentProfile = profileOptions.indices.contains(profIdx) ? profileOptions[profIdx] : "Default"
        lastPopUpAnchorRectPt = Self.drawPopUpRow(
            ctx: ctx,
            id: "form.popup.profile",
            title: "Display Target",
            selectedLabel: currentProfile,
            rectPt: popupRow,
            isHovered: hoveredID == "form.popup.profile",
            isPressed: pressedID == "form.popup.profile",
            isFocused: focusedID == "form.popup.profile",
            textColor: primaryText,
            vibrancy: primaryVib,
            clipPt: boundsPt,
            layer: layer
        )
        y += card2H + gap

        // 3. Card 3: Spring-Animated DisclosureCard (Smooth Height + Clipped Body Reveal!)
        let discCollapsedH: CGFloat = 40
        let discExpandedExtraH: CGFloat = 82
        let tDisc = max(0, min(1, disclosureSpring.value))
        let discH = discCollapsedH + discExpandedExtraH * CGFloat(tDisc)
        let discRect = CGRect(x: contentX, y: y, width: contentW, height: discH)
        let discClip = discRect.intersection(boundsPt)
        Self.drawFormCard(ctx: ctx, rectPt: discRect, radiusPt: outerR, fill: cardFill, border: pal.border, clipPt: boundsPt, layer: layer)

        let discHeaderRect = CGRect(x: discRect.minX, y: discRect.minY, width: discRect.width, height: discCollapsedH)
        let discID = "form.disclosure.advanced"
        let discHovered = (hoveredID == discID)
        if discHovered && !discClip.isEmpty {
            ctx.addRect(discHeaderRect.insetBy(dx: 3, dy: 3), radiusPt: Theme.concentricRadius(outerPt: outerR, insetPt: 3), fill: pal.surfaceSubtle, clipPt: discClip, layer: layer)
        }
        if !discClip.isEmpty {
            let discIconR = CGRect(x: discHeaderRect.minX + pad, y: discHeaderRect.midY - 11, width: 22, height: 22)
            ctx.addRect(discIconR, radiusPt: 6, fill: SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.16), clipPt: discClip, layer: layer)
            ctx.drawSymbol("sparkles", centerXPt: Float(discIconR.midX), centerYPt: Float(discIconR.midY), pointSize: 11, role: .semibold, color: pal.accent, clipPt: discClip, layer: layer)
            ctx.drawText("Advanced Metal Pipeline", xPt: Float(discIconR.maxX + 9), yPt: Float(discHeaderRect.midY - 7.5), role: .semibold, sizePt: 12.5, color: primaryText, maxWidthPt: discHeaderRect.width - 78, clipPt: discClip, layer: layer, vibrancy: primaryVib)

            let chevronSym = tDisc > 0.5 ? "chevron.up" : "chevron.down"
            ctx.drawSymbol(chevronSym, centerXPt: Float(discHeaderRect.maxX - pad - 8), centerYPt: Float(discHeaderRect.midY), pointSize: 10.5, role: .semibold, color: discHovered ? primaryText : secondaryText, clipPt: discClip, layer: layer)
            Self.registerVisibleHit(
                ctx: ctx,
                region: HitRegion(
                    id: discID,
                    rectPt: discHeaderRect,
                    clipRectPt: discClip,
                    zOrder: 60,
                    role: .button,
                    label: "Advanced Metal Pipeline",
                    value: isDisclosureExpanded ? "Expanded" : "Collapsed",
                    isSelected: isDisclosureExpanded,
                    isFocused: focusedID == discID,
                    cursor: .pointingHand
                ),
                clipPt: discClip
            )
        }

        if tDisc > 0.02 {
            let bodyAlpha = max(0, min(1, (tDisc - 0.12) / 0.88))
            let rawBodyClip = CGRect(x: discRect.minX + 1, y: discHeaderRect.maxY, width: max(0, discRect.width - 2), height: max(0, discRect.maxY - discHeaderRect.maxY - 2))
            let bodyClip = rawBodyClip.intersection(boundsPt)
            if !bodyClip.isEmpty && bodyClip.height > 2 && bodyAlpha > 0.01 {
                Self.drawDivider(ctx: ctx, x: innerX, y: discHeaderRect.maxY, width: innerW, color: SIMD4(pal.border.x, pal.border.y, pal.border.z, pal.border.w * bodyAlpha), clipPt: bodyClip, layer: layer)
                let noteY = discHeaderRect.maxY + 8
                let noteColor = SIMD4(secondaryText.x, secondaryText.y, secondaryText.z, secondaryText.w * bodyAlpha)
                let wrapped = ctx.wrapLines("120 Hz Metal compositor pauses CADisplayLink at 0 Hz automatically once springs settle.", role: .regular, sizePt: 11.5, maxWidthPt: innerW, maxLines: 2)
                let lh = CGFloat(ctx.lineHeightPt(role: .regular, sizePt: 11.5, multiplier: 1.28))
                for (idx, line) in wrapped.enumerated() {
                    ctx.drawText(line.text, xPt: Float(innerX), yPt: Float(noteY + CGFloat(idx) * lh), role: .regular, sizePt: 11.5, color: noteColor, clipPt: bodyClip, layer: layer)
                }

                let statsRow = CGRect(x: innerX, y: discHeaderRect.maxY + 44, width: innerW, height: 32)
                let statsSwRect = CGRect(x: statsRow.maxX - 54, y: statsRow.midY - 12, width: 54, height: 24)
                // Only expose the toggle as interactive/focusable when expanded AND its switch is fully visible!
                let statsHitEligible = isDisclosureExpanded && tDisc >= 0.85 && bodyClip.contains(statsSwRect)
                switchRects["form.toggle.stats"] = Self.drawToggleRow(
                    ctx: ctx,
                    behavior: toggleBehavior(id: "form.toggle.stats"),
                    title: "Show HUD Frame Counters",
                    state: statsHitEligible ? controlState : nil,
                    rectPt: statsRow,
                    hoveredID: hoveredID,
                    focusedID: focusedID,
                    textColor: SIMD4(primaryText.x, primaryText.y, primaryText.z, primaryText.w * bodyAlpha),
                    vibrancy: primaryVib,
                    clipPt: bodyClip,
                    registerHit: statsHitEligible,
                    layer: layer
                )
            }
        }
        y += discH + gap

        // 4. Footer Action Bar (Destructive Reset + Secondary Toggle Disclosure + Primary Apply)
        let footerH: CGFloat = 34
        let resetW: CGFloat = 78
        let applyW: CGFloat = 104
        let resetRect = CGRect(x: contentX, y: y, width: resetW, height: footerH)
        let applyRect = CGRect(x: contentX + contentW - applyW, y: y, width: applyW, height: footerH)
        let toggleAllW = min(132, max(80, contentW - resetW - applyW - 16))
        let toggleAllRect = CGRect(x: applyRect.minX - toggleAllW - 8, y: y, width: toggleAllW, height: footerH)

        Self.drawPushButton(
            ctx: ctx,
            id: "form.btn.reset",
            title: "Reset",
            symbol: "arrow.counterclockwise",
            variant: .destructive,
            rectPt: resetRect,
            isHovered: hoveredID == "form.btn.reset",
            isPressed: pressedID == "form.btn.reset",
            isFocused: focusedID == "form.btn.reset",
            clipPt: boundsPt,
            layer: layer
        )
        if contentW >= resetW + applyW + 96 {
            Self.drawPushButton(
                ctx: ctx,
                id: "form.btn.details",
                title: isDisclosureExpanded ? "Hide Details" : "Details",
                symbol: nil,
                variant: .secondary,
                rectPt: toggleAllRect,
                isHovered: hoveredID == "form.btn.details",
                isPressed: pressedID == "form.btn.details",
                isFocused: focusedID == "form.btn.details",
                clipPt: boundsPt,
                layer: layer
            )
        }
        Self.drawPushButton(
            ctx: ctx,
            id: "form.btn.apply",
            title: "Apply",
            symbol: "checkmark",
            variant: .primary,
            rectPt: applyRect,
            isHovered: hoveredID == "form.btn.apply",
            isPressed: pressedID == "form.btn.apply",
            isFocused: focusedID == "form.btn.apply",
            clipPt: boundsPt,
            layer: layer
        )

        // If an active switch stopped being drawn as interactive (e.g. scrolled offscreen or collapsed),
        // cancel it immediately so a later redraw cannot revive and commit the press.
        if let active = activeToggle, switchRects[active.id] == nil {
            activeToggle = nil
        }
    }

    private func autoScrollFocusedControlIntoView(focusedID: String, boundsPt: CGRect, maxScroll: Float) {
        let outerPad: CGFloat = 14
        let gap = metrics.sectionGapPt
        let headerH: CGFloat = 34
        let card1Y = outerPad + headerH + gap
        let card2Y = card1Y + 122 + gap
        let discY = card2Y + 86 + gap
        let tDisc = CGFloat(max(0, min(1, disclosureSpring.value)))
        let discH = 40 + 82 * tDisc
        let footerY = discY + discH + gap

        let targetBand: (minY: CGFloat, maxY: CGFloat)? = {
            switch focusedID {
            case "form.toggle.launch": return (card1Y + 6, card1Y + 40)
            case "form.toggle.vibrancy": return (card1Y + 44, card1Y + 78)
            case "form.slider.blur": return (card1Y + 82, card1Y + 118)
            case "form.popup.profile": return (card2Y + 47, card2Y + 81)
            case "form.disclosure.advanced": return (discY, discY + 40)
            case "form.toggle.stats": return (discY + 84, discY + 116)
            case "form.btn.reset", "form.btn.details", "form.btn.apply": return (footerY, footerY + 34)
            default:
                if focusedID.hasPrefix("form.seg.appearance.") { return (card2Y + 7, card2Y + 41) }
                return nil
            }
        }()
        guard let band = targetBand else { return }
        let viewTop = CGFloat(scrollY.offset)
        let viewBottom = viewTop + boundsPt.height
        let margin: CGFloat = 12
        if band.minY - margin < viewTop {
            scrollY.offset = max(0, min(maxScroll, Float(band.minY - margin)))
        } else if band.maxY + margin > viewBottom {
            scrollY.offset = max(0, min(maxScroll, Float(band.maxY + margin - boundsPt.height)))
        }
    }

    // MARK: - Input Handling

    @discardableResult
    public func handleAction(id: String) -> Bool {
        switch id {
        case "form.toggle.launch", "form.toggle.vibrancy", "form.toggle.stats":
            setToggle(id: id, isOn: !toggleBehavior(id: id).isOn)
            return true
        case "form.disclosure.advanced", "form.btn.details":
            isDisclosureExpanded.toggle()
            statusMessage = isDisclosureExpanded ? "Advanced section expanded" : "Advanced section collapsed"
            return true
        case "form.popup.profile":
            guard !profileOptions.isEmpty else { return true }
            let idx = normalizedProfileIndex
            selectedProfileIndex = idx
            if let hook = onOpenPopUpMenu {
                hook(lastPopUpAnchorRectPt, profileOptions, idx)
            } else {
                selectedProfileIndex = (idx + 1 < profileOptions.count) ? (idx + 1) : 0
                statusMessage = "Target: \(profileOptions[selectedProfileIndex])"
            }
            return true
        case "form.btn.apply":
            actionCount += 1
            statusMessage = "Applied (#\(actionCount))"
            onPrimaryAction?()
            return true
        case "form.btn.reset":
            launchAtLogin = true
            adaptiveVibrancy = true
            setBlurIntensity(0.65)
            appearanceIndex = 0
            selectedProfileIndex = 0
            isDisclosureExpanded = false
            showFrameStats = false
            statusMessage = "Defaults restored"
            onResetAction?()
            return true
        default:
            if id.hasPrefix("form.seg.appearance."), let idx = Int(id.dropFirst("form.seg.appearance.".count)),
               appearanceOptions.indices.contains(idx) {
                appearanceIndex = idx
                statusMessage = "Appearance: \(appearanceOptions[idx])"
                return true
            }
            return false
        }
    }

    private static let toggleIDs = ["form.toggle.launch", "form.toggle.vibrancy", "form.toggle.stats"]

    /// The switch being pressed, or a resting one built from the public toggle properties.
    private func toggleBehavior(id: String) -> ToggleBehavior {
        if let active = activeToggle, active.id == id { return active }
        let isOn = switch id {
        case "form.toggle.launch": launchAtLogin
        case "form.toggle.vibrancy": adaptiveVibrancy
        default: showFrameStats
        }
        return ToggleBehavior(id: id, isOn: isOn)
    }

    /// Single write path shared by click, drag, keyboard, and VoiceOver.
    private func setToggle(id: String, isOn: Bool) {
        switch id {
        case "form.toggle.launch":
            launchAtLogin = isOn
            statusMessage = isOn ? "Launch at Login enabled" : "Launch at Login disabled"
        case "form.toggle.vibrancy":
            adaptiveVibrancy = isOn
            statusMessage = isOn ? "Adaptive Luma Vibrancy on" : "Static vibrancy"
        default:
            showFrameStats = isOn
            statusMessage = isOn ? "HUD frame stats visible" : "HUD frame stats hidden"
        }
    }

    /// VoiceOver / accessibility slider adjustment hook (`delta` > 0 increments, `delta` < 0 decrements).
    @discardableResult
    public func handleSliderStep(id: String, delta: Int) -> Bool {
        guard id == blurSlider.id else { return false }
        blurSlider.stepBy(delta)
        setBlurIntensity(blurSlider.value)
        return true
    }

    public func selectProfile(index: Int) {
        guard profileOptions.indices.contains(index) else { return }
        selectedProfileIndex = index
        statusMessage = "Target: \(profileOptions[index])"
    }

    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        let clip = lastBoundsPt.isEmpty ? nil : lastBoundsPt
        for (id, rect) in switchRects {
            var toggle = toggleBehavior(id: id)
            if toggle.handlePointerDown(at: pointPt, hitRect: rect, clipRect: clip) {
                activeToggle = toggle
                return true
            }
        }
        if blurSlider.handlePointerDown(at: pointPt, trackRect: sliderTrackRectPt, viewportClip: clip, hitPaddingY: 8, snapToStep: true) {
            return true
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        activeToggle?.handlePointerDrag(to: pointPt, travelPt: MacOSControls.switchThumbTravelPt)
        blurSlider.handlePointerDrag(to: pointPt, trackRect: sliderTrackRectPt, snapToStep: true)
    }

    public func handlePointerUp(cancelled: Bool = false) {
        if var toggle = activeToggle {
            activeToggle = nil
            // `switchRects` holds only switches the last frame drew as interactive; a hidden one must not commit.
            if toggle.handlePointerUp(cancelled: cancelled || switchRects[toggle.id] == nil).isCommitted {
                setToggle(id: toggle.id, isOn: toggle.isOn)
            }
        }
        // The row's own readout is live; the status line only reports where the drag ended.
        if blurSlider.handlePointerUp(cancelled: cancelled).valueChanged {
            updateBlurStatus()
        }
        isTouchScrolling = false
        pressedID = nil
    }

    /// iOS touch drag scrolling helper when viewport height is shorter than `preferredHeightPt()`.
    public func handleTouchBegan(at pointPt: CGPoint) -> Bool {
        if handlePointerDown(at: pointPt) { return true }
        if scrollY.maxOffset > 0.5 && lastBoundsPt.contains(pointPt) {
            isTouchScrolling = true
            lastTouchY = pointPt.y
            return true
        }
        return false
    }

    public func handleTouchMoved(to pointPt: CGPoint) {
        handlePointerDrag(to: pointPt)
        if isTouchScrolling {
            let dy = Float(lastTouchY - pointPt.y)
            lastTouchY = pointPt.y
            scrollY.offset = max(0, min(scrollY.maxOffset, scrollY.offset + dy))
        }
    }

    public func handleTouchEnded(cancelled: Bool = false) {
        handlePointerUp(cancelled: cancelled)
    }

    /// Rolls back the live switch or slider drag, if any; the eventual pointer-up then commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        guard activeToggle != nil || blurSlider.isDragging else { return false }
        handlePointerUp(cancelled: true)
        return true
    }

    /// Keyboard arrow/Home/End support for focused sliders and segmented controls.
    /// Space/Return activation is intentionally delegated to `ZeroKitCanvasView`'s live-validated focus dispatcher
    /// so collapsed or off-screen controls can never be invoked via stale focus IDs.
    public func handleKeyDown(_ event: KeyEvent, focusedID: String?) -> Bool {
        if event.keyCode == 53, cancelLiveDrag() { return true }
        guard let fid = focusedID else { return false }
        if fid == blurSlider.id {
            guard blurSlider.handleKeyDown(event, isFocused: true) else { return false }
            setBlurIntensity(blurSlider.value)
            return true
        }
        if fid.hasPrefix("form.seg.appearance.") {
            guard !appearanceOptions.isEmpty else { return false }
            let cur = normalizedAppearanceIndex
            switch event.keyCode {
            case 123:
                appearanceIndex = max(0, cur - 1)
                statusMessage = "Appearance: \(appearanceOptions[appearanceIndex])"
                return true
            case 124:
                appearanceIndex = min(appearanceOptions.count - 1, cur + 1)
                statusMessage = "Appearance: \(appearanceOptions[appearanceIndex])"
                return true
            default:
                return false
            }
        }
        return false
    }

    public func setBlurIntensity(_ rawValue: Float) {
        blurSlider.setNormalized(rawValue, snapToStep: true)
        updateBlurStatus()
    }

    private func updateBlurStatus() {
        statusMessage = "Glass Frost: \(Int((blurIntensity * 100).rounded()))%"
    }

    // MARK: - Visibility-Gated Hit Registration

    private static func registerVisibleHit(ctx: RenderContext, region: HitRegion, clipPt: CGRect?) {
        guard let clip = clipPt else {
            ctx.registerHit(region)
            return
        }
        let visible = region.rectPt.intersection(clip)
        guard !visible.isEmpty, visible.width >= 4, visible.height >= 4 else { return }
        ctx.registerHit(region)
    }

    // MARK: - Reusable Copy-and-Own Pure-Metal Form Primitives

    public static func drawFormCard(
        ctx: RenderContext,
        rectPt: CGRect,
        radiusPt: Float,
        fill: SIMD4<Float>,
        border: SIMD4<Float>,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        ctx.addRect(rectPt, radiusPt: radiusPt, fill: fill, border: border, borderWidthPt: 0.75, clipPt: clipPt, layer: layer)
    }

    public static func drawDivider(
        ctx: RenderContext,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        color: SIMD4<Float>,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        ctx.addRect(CGRect(x: x, y: y, width: max(0, width), height: 0.5), radiusPt: 0, fill: color, clipPt: clipPt, layer: layer)
    }

    /// Returns the switch track rect to hit-test with `ToggleBehavior`, or `nil` when it isn't interactive.
    @discardableResult
    public static func drawToggleRow(
        ctx: RenderContext,
        behavior: ToggleBehavior,
        title: String,
        state: ControlStateStore? = nil,
        rectPt: CGRect,
        hoveredID: String?,
        focusedID: String?,
        textColor: SIMD4<Float>,
        vibrancy: GlyphVibrancy = .none,
        clipPt: CGRect? = nil,
        registerHit: Bool = true,
        layer: RenderLayer = .baseChrome
    ) -> CGRect? {
        _ = hoveredID
        let swW = MacOSControls.switchTrackSizePt.width
        let swY = ctx.centeredTextOriginY(centerYPt: rectPt.midY, role: .medium, sizePt: 13, applyTextScale: false)
        ctx.drawText(title, xPt: Float(rectPt.minX), yPt: swY, role: .medium, sizePt: 13, color: textColor, maxWidthPt: max(40, rectPt.width - swW - 12), clipPt: clipPt, layer: layer, vibrancy: vibrancy)

        let swRect = CGRect(x: rectPt.maxX - swW, y: rectPt.midY - 12, width: swW, height: 24)
        let visibleEnough = clipPt.map {
            let v = swRect.intersection($0)
            return !v.isEmpty && v.width >= 4 && v.height >= 4
        } ?? true
        let isInteractive = registerHit && visibleEnough
        let trackRect = MacOSControls.drawSwitch(
            into: ctx,
            id: behavior.id,
            rectPt: swRect,
            isOn: behavior.isOn,
            dragProgress: behavior.dragProgress,
            isPressed: behavior.isPressed,
            isFocused: focusedID == behavior.id,
            isEnabled: !behavior.isDisabled,
            state: isInteractive ? state : nil,
            clipPt: clipPt,
            layer: layer,
            zOrder: 60,
            registerHit: isInteractive
        )
        return isInteractive ? trackRect : nil
    }

    /// Returns the slider track rect to hit-test with `SliderBehavior`.
    @discardableResult
    public static func drawSliderRow(
        ctx: RenderContext,
        behavior: SliderBehavior,
        title: String,
        valueLabel: String,
        rectPt: CGRect,
        state: ControlStateStore? = nil,
        hoveredID: String?,
        focusedID: String?,
        textColor: SIMD4<Float>,
        secondaryColor: SIMD4<Float>,
        vibrancy: GlyphVibrancy = .none,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) -> CGRect {
        _ = hoveredID
        let valW = ctx.measureWidth(valueLabel, role: .medium, sizePt: 11.5)
        let titleW = min(max(68, rectPt.width * 0.34), 120)

        let slTitleY = ctx.centeredTextOriginY(centerYPt: rectPt.midY, role: .medium, sizePt: 13, applyTextScale: false)
        let slValY = ctx.centeredTextOriginY(centerYPt: rectPt.midY, role: .medium, sizePt: 11.5, applyTextScale: false)
        ctx.drawText(title, xPt: Float(rectPt.minX), yPt: slTitleY, role: .medium, sizePt: 13, color: textColor, maxWidthPt: titleW, clipPt: clipPt, layer: layer, vibrancy: vibrancy)
        ctx.drawText(valueLabel, xPt: Float(rectPt.maxX - valW), yPt: slValY, role: .medium, sizePt: 11.5, color: secondaryColor, clipPt: clipPt, layer: layer, vibrancy: vibrancy)

        let trackLeft = rectPt.minX + titleW + 8
        let trackRight = rectPt.maxX - max(36, valW + 10)
        let trackW = max(56, trackRight - trackLeft)
        let sliderRect = CGRect(x: trackLeft, y: rectPt.midY - 8, width: trackW, height: 16)
        return MacOSControls.drawSlider(
            into: ctx,
            id: behavior.id,
            rectPt: sliderRect,
            value: behavior.normalized,
            knobWidthPt: behavior.knobWidthPt,
            label: title,
            isDragging: behavior.isDragging,
            isFocused: focusedID == behavior.id,
            isEnabled: !behavior.isDisabled,
            state: state,
            clipPt: clipPt,
            layer: layer,
            zOrder: 60
        )
    }

    public static func drawSegmentedRow(
        ctx: RenderContext,
        idPrefix: String,
        title: String,
        options: [String],
        selectedIndex: Int,
        thumbPosition: Float,
        rectPt: CGRect,
        hoveredID: String?,
        focusedID: String?,
        textColor: SIMD4<Float>,
        vibrancy: GlyphVibrancy = .none,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        _ = thumbPosition
        _ = hoveredID
        guard !options.isEmpty else { return }
        let segW = min(192, max(126, rectPt.width * 0.54))
        let segH: CGFloat = 24
        let segR = CGRect(x: rectPt.maxX - segW, y: rectPt.midY - segH * 0.5, width: segW, height: segH)

        let segTitleY = ctx.centeredTextOriginY(centerYPt: rectPt.midY, role: .medium, sizePt: 13, applyTextScale: false)
        ctx.drawText(title, xPt: Float(rectPt.minX), yPt: segTitleY, role: .medium, sizePt: 13, color: textColor, maxWidthPt: max(40, rectPt.width - segW - 10), clipPt: clipPt, layer: layer, vibrancy: vibrancy)

        _ = MacOSControls.drawSegmentedControl(
            into: ctx,
            idPrefix: idPrefix,
            rectPt: segR,
            segments: options,
            selectedIndex: selectedIndex,
            idSeparator: ".",
            focusedID: focusedID,
            clipPt: clipPt,
            layer: layer,
            zOrder: 60
        )
    }

    @discardableResult
    public static func drawPopUpRow(
        ctx: RenderContext,
        id: String,
        title: String,
        selectedLabel: String,
        rectPt: CGRect,
        isHovered: Bool,
        isPressed: Bool,
        isFocused: Bool,
        textColor: SIMD4<Float>,
        vibrancy: GlyphVibrancy = .none,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) -> CGRect {
        let btnW = min(200, max(124, rectPt.width * 0.56))
        let btnH: CGFloat = 24
        let btnR = CGRect(x: rectPt.maxX - btnW, y: rectPt.midY - btnH * 0.5, width: btnW, height: btnH)

        let popTitleY = ctx.centeredTextOriginY(centerYPt: rectPt.midY, role: .medium, sizePt: 13, applyTextScale: false)
        ctx.drawText(title, xPt: Float(rectPt.minX), yPt: popTitleY, role: .medium, sizePt: 13, color: textColor, maxWidthPt: max(40, rectPt.width - btnW - 10), clipPt: clipPt, layer: layer, vibrancy: vibrancy)

        return MacOSControls.drawPopUpButton(
            into: ctx,
            id: id,
            rectPt: btnR,
            selectedTitle: selectedLabel,
            isOpen: isPressed,
            isFocused: isFocused,
            clipPt: clipPt,
            layer: layer,
            zOrder: 60
        )
    }

    public static func drawPushButton(
        ctx: RenderContext,
        id: String,
        title: String,
        symbol: String? = nil,
        variant: ButtonVariant,
        rectPt: CGRect,
        isHovered: Bool,
        isPressed: Bool,
        isFocused: Bool,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        let macStyle: MacPushButtonStyle = switch variant {
        case .primary: .borderedProminent
        case .secondary: .bordered
        case .destructive: .destructiveProminent
        }
        let btnH: CGFloat = min(rectPt.height, 28)
        let btnR = CGRect(x: rectPt.minX, y: round(rectPt.midY - btnH * 0.5), width: rectPt.width, height: btnH)
        _ = MacOSControls.drawPushButton(
            into: ctx,
            id: id,
            rectPt: btnR,
            title: title,
            symbol: symbol,
            style: macStyle,
            isPressed: isPressed || ctx.pressedElementID == id,
            isFocused: isFocused,
            clipPt: clipPt,
            layer: layer,
            zOrder: 60
        )
    }
}
