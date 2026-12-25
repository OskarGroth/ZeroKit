import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Blueprint 15: Native Form Controls & Spring Disclosure Kit.
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI) — copy into your app via:
///   `swift run zerokit add form-controls ./Sources/MyApp/Blueprints`
///
/// Designed for macOS/iOS settings panels, inspectors, and Menu Bar popovers (`ZeroKitPopoverViewController`):
/// - Grouped `FormCard` with concentric inner radii (`ZeroKitTheme.concentricRadius`) & adaptive backdrop tint
/// - Spring-animated `DisclosureCard` (120 Hz `Spring1D` height reveal + `clipPt` + body fade + `0 Hz` idle settle)
/// - `Spring1D` + `ZeroKitOKLab` Toggle Switch rows (click + keyboard `Space`/`Return`, `AXRole.toggle`)
/// - Continuous / stepped Slider row (drag, click-to-jump, keyboard `←`/`→`/`Home`/`End`, VoiceOver `handleSliderStep`, `AXRole.slider`)
/// - Spring-gliding Segmented Picker (concentric inner pill, keyboard `←`/`→`, `AXRole.radioButton`)
/// - PopUp Menu Trigger row exposing `lastPopUpAnchorRectPt` for `canvasView.openAnchoredGlassMenu(...)`
/// - Primary, Secondary, and Destructive Push Buttons with `ZeroKitTheme.accessibleForeground`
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
    public private(set) var blurIntensity: Float = 0.65
    public var blurStep: Float = 0.0 // > 0 snaps slider values (e.g. 0.05)

    /// Segmented control (0 = Auto, 1 = Dark, 2 = Light)
    public var appearanceIndex: Int = 0
    public let appearanceOptions: [String] = ["Auto", "Dark", "Light"]

    /// PopUp menu selection
    public var profileOptions: [String] = ["Studio Display (120 Hz)", "Built-in Liquid Retina XDR", "All Displays"]
    public var selectedProfileIndex: Int = 0

    /// Spring-animated Disclosure Card ("Advanced Metal Pipeline")
    public var isDisclosureExpanded: Bool = false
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

    private var launchToggleSpring = Spring1D(value: 1, target: 1, stiffness: 520, damping: 36)
    private var vibrancyToggleSpring = Spring1D(value: 1, target: 1, stiffness: 520, damping: 36)
    private var statsToggleSpring = Spring1D(value: 0, target: 0, stiffness: 520, damping: 36)
    private var segmentThumbSpring = Spring1D(value: 0, target: 0, stiffness: 460, damping: 34)
    private var disclosureSpring = Spring1D(value: 0, target: 0, stiffness: 360, damping: 32)

    private var lastBoundsPt: CGRect = .zero
    private var sliderTrackRectPt: CGRect = .zero
    private var isDraggingSlider: Bool = false
    private var isTouchScrolling: Bool = false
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
        if !reduceMotion {
            if launchToggleSpring.step(dt: safeDt) { active = true }
            if vibrancyToggleSpring.step(dt: safeDt) { active = true }
            if statsToggleSpring.step(dt: safeDt) { active = true }
            if segmentThumbSpring.step(dt: safeDt) { active = true }
            if disclosureSpring.step(dt: safeDt) { active = true }
        }
        if scrollY.step(dt: safeDt) { active = true }
        return active
    }

    private func syncSpringTargets(snap: Bool) {
        let tLaunch: Float = launchAtLogin ? 1 : 0
        let tVib: Float = adaptiveVibrancy ? 1 : 0
        let tStats: Float = showFrameStats ? 1 : 0
        let tSeg = Float(normalizedAppearanceIndex)
        let tDisc: Float = isDisclosureExpanded ? 1 : 0

        if snap {
            launchToggleSpring.snap(to: tLaunch)
            vibrancyToggleSpring.snap(to: tVib)
            statsToggleSpring.snap(to: tStats)
            segmentThumbSpring.snap(to: tSeg)
            disclosureSpring.snap(to: tDisc)
        } else {
            launchToggleSpring.target = tLaunch
            vibrancyToggleSpring.target = tVib
            statsToggleSpring.target = tStats
            segmentThumbSpring.target = tSeg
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
        let primaryText = transparentBackdrop ? ctx.adaptiveGlassVibrancy(primary: true).color : pal.textPrimary
        let primaryVib: GlyphVibrancy = transparentBackdrop ? ctx.adaptiveGlassVibrancy(primary: true).vibrancy : .none
        let secondaryText = transparentBackdrop ? ctx.adaptiveGlassVibrancy(primary: false).color : pal.textSecondary
        let secondaryVib: GlyphVibrancy = transparentBackdrop ? ctx.adaptiveGlassVibrancy(primary: false).vibrancy : .none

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
        Self.drawToggleRow(
            ctx: ctx,
            id: "form.toggle.launch",
            title: "Launch at Login",
            isOn: launchAtLogin,
            springProgress: launchToggleSpring.value,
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
        Self.drawToggleRow(
            ctx: ctx,
            id: "form.toggle.vibrancy",
            title: "Adaptive Luma Vibrancy",
            isOn: adaptiveVibrancy,
            springProgress: vibrancyToggleSpring.value,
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
        let safeBlur = blurIntensity.isFinite ? max(0, min(1, blurIntensity)) : 0
        sliderTrackRectPt = Self.drawSliderRow(
            ctx: ctx,
            id: "form.slider.blur",
            title: "Glass Frost",
            value: safeBlur,
            valueLabel: "\(Int((safeBlur * 100).rounded()))%",
            rectPt: row3,
            isDragging: isDraggingSlider,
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
            thumbPosition: segmentThumbSpring.value,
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
            ctx.addRect(discHeaderRect.insetBy(dx: 3, dy: 3), radiusPt: ZeroKitTheme.concentricRadius(outerPt: outerR, insetPt: 3), fill: pal.surfaceSubtle, clipPt: discClip, layer: layer)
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
                let statsSwRect = CGRect(x: statsRow.maxX - 38, y: statsRow.midY - 11, width: 38, height: 22)
                // Only expose the toggle as interactive/focusable when expanded AND its switch is fully visible!
                let statsHitEligible = isDisclosureExpanded && tDisc >= 0.85 && bodyClip.contains(statsSwRect)
                Self.drawToggleRow(
                    ctx: ctx,
                    id: "form.toggle.stats",
                    title: "Show HUD Frame Counters",
                    isOn: showFrameStats,
                    springProgress: statsToggleSpring.value,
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
        case "form.toggle.launch":
            launchAtLogin.toggle()
            statusMessage = launchAtLogin ? "Launch at Login enabled" : "Launch at Login disabled"
            return true
        case "form.toggle.vibrancy":
            adaptiveVibrancy.toggle()
            statusMessage = adaptiveVibrancy ? "Adaptive Luma Vibrancy on" : "Static vibrancy"
            return true
        case "form.toggle.stats":
            showFrameStats.toggle()
            statusMessage = showFrameStats ? "HUD frame stats visible" : "HUD frame stats hidden"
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

    /// VoiceOver / accessibility slider adjustment hook (`delta` > 0 increments, `delta` < 0 decrements).
    @discardableResult
    public func handleSliderStep(id: String, delta: Int) -> Bool {
        guard id == "form.slider.blur" else { return false }
        let step = (blurStep.isFinite && blurStep > 0) ? blurStep : 0.05
        setBlurIntensity(blurIntensity + Float(delta) * step)
        return true
    }

    public func selectProfile(index: Int) {
        guard profileOptions.indices.contains(index) else { return }
        selectedProfileIndex = index
        statusMessage = "Target: \(profileOptions[index])"
    }

    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        let hitSlop = sliderTrackRectPt.insetBy(dx: -8, dy: -8)
        let clippedSlop = lastBoundsPt.isEmpty ? hitSlop : hitSlop.intersection(lastBoundsPt)
        if !sliderTrackRectPt.isEmpty && !clippedSlop.isEmpty && clippedSlop.contains(pointPt) {
            isDraggingSlider = true
            updateSliderFromPointer(pointPt)
            return true
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        if isDraggingSlider {
            updateSliderFromPointer(pointPt)
        }
    }

    public func handlePointerUp() {
        isDraggingSlider = false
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
        if isDraggingSlider {
            updateSliderFromPointer(pointPt)
            return
        }
        if isTouchScrolling {
            let dy = Float(lastTouchY - pointPt.y)
            lastTouchY = pointPt.y
            scrollY.offset = max(0, min(scrollY.maxOffset, scrollY.offset + dy))
        }
    }

    public func handleTouchEnded() {
        handlePointerUp()
    }

    /// Keyboard arrow/Home/End support for focused sliders and segmented controls.
    /// Space/Return activation is intentionally delegated to `ZeroKitCanvasView`'s live-validated focus dispatcher
    /// so collapsed or off-screen controls can never be invoked via stale focus IDs.
    public func handleKeyDown(_ event: KeyEvent, focusedID: String?) -> Bool {
        guard let fid = focusedID else { return false }
        if fid == "form.slider.blur" {
            let delta: Float = (blurStep.isFinite && blurStep > 0) ? blurStep : (event.modifiers.contains(.shift) ? 0.10 : 0.05)
            switch event.keyCode {
            case 123: // Left
                setBlurIntensity(blurIntensity - delta)
                return true
            case 124: // Right
                setBlurIntensity(blurIntensity + delta)
                return true
            case 115: // Home
                setBlurIntensity(0)
                return true
            case 119: // End
                setBlurIntensity(1)
                return true
            default:
                return false
            }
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

    private func updateSliderFromPointer(_ pointPt: CGPoint) {
        guard sliderTrackRectPt.width > 1 else { return }
        let raw = Float((pointPt.x - sliderTrackRectPt.minX) / sliderTrackRectPt.width)
        setBlurIntensity(raw)
    }

    public func setBlurIntensity(_ rawValue: Float) {
        let clamped = rawValue.isFinite ? max(0, min(1, rawValue)) : 0
        if blurStep > 0 && blurStep.isFinite {
            blurIntensity = max(0, min(1, (clamped / blurStep).rounded() * blurStep))
        } else {
            blurIntensity = clamped
        }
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

    public static func drawToggleRow(
        ctx: RenderContext,
        id: String,
        title: String,
        isOn: Bool,
        springProgress: Float,
        rectPt: CGRect,
        hoveredID: String?,
        focusedID: String?,
        textColor: SIMD4<Float>,
        vibrancy: GlyphVibrancy = .none,
        clipPt: CGRect? = nil,
        registerHit: Bool = true,
        layer: RenderLayer = .baseChrome
    ) {
        let pal = ctx.palette
        let t = springProgress.isFinite ? max(0, min(1, springProgress)) : 0
        // Calibrated macOS 27 switch geometry: 54x24pt continuous squircle track + 32x20pt oblong capsule thumb
        let swW: CGFloat = 54
        let swH: CGFloat = 24
        let swR = CGRect(x: rectPt.maxX - swW, y: rectPt.midY - swH * 0.5, width: swW, height: swH)

        ctx.drawText(title, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY - 7.5), role: .medium, sizePt: 13, color: textColor, maxWidthPt: max(40, rectPt.width - swW - 12), clipPt: clipPt, layer: layer, vibrancy: vibrancy)

        let offTrack = pal.isLight
            ? SIMD4<Float>(220.0 / 255.0, 220.0 / 255.0, 222.0 / 255.0, 1.0)
            : SIMD4<Float>(54.0 / 255.0, 54.0 / 255.0, 56.0 / 255.0, 1.0)
        let trackFill = ZeroKitOKLab.lerpRGBA(offTrack, pal.accent, t: t)
        let borderCol = ctx.increaseContrast ? pal.borderStrong : (hoveredID == id ? pal.borderStrong : .zero)
        let borderW: Float = ctx.increaseContrast ? 1.0 : (hoveredID == id ? 0.5 : 0.0)
        ctx.addRect(swR, radiusPt: Float(swH * 0.5), fill: trackFill, border: borderCol, borderWidthPt: borderW, continuous: true, clipPt: clipPt, layer: layer)

        // Authentic macOS 27 oblong 32x20pt capsule thumb (2pt inset) with calibrated drop shadow
        let inset: CGFloat = 2
        let knobW: CGFloat = 32
        let knobH: CGFloat = 20
        let knobTravel = swW - inset * 2 - knobW
        let knobX = swR.minX + inset + knobTravel * CGFloat(t)
        let knobR = CGRect(x: knobX, y: swR.minY + inset, width: knobW, height: knobH)
        let knobRadius = Float(knobH * 0.5)
        ctx.addSoftShadow(
            knobR,
            radiusPt: knobRadius,
            sigmaPt: pal.isLight ? 2.6 : 2.2,
            offsetYPt: 1.0,
            color: SIMD4<Float>(0, 0, 0, pal.isLight ? 0.16 : 0.28),
            clipPt: clipPt,
            layer: layer
        )
        let thumbFill: SIMD4<Float> = pal.isLight
            ? SIMD4<Float>(1, 1, 1, 1)
            : ZeroKitOKLab.lerpRGBA(SIMD4<Float>(0.882, 0.882, 0.882, 1), SIMD4<Float>(0.915, 0.935, 0.985, 1), t: t)
        ctx.addRect(knobR, radiusPt: knobRadius, fill: thumbFill, continuous: true, clipPt: clipPt, layer: layer)

        if registerHit {
            registerVisibleHit(
                ctx: ctx,
                region: HitRegion(
                    id: id,
                    rectPt: swR,
                    clipRectPt: clipPt,
                    zOrder: 60,
                    role: .toggle,
                    label: title,
                    value: isOn ? "On" : "Off",
                    isSelected: isOn,
                    isFocused: focusedID == id,
                    cursor: .pointingHand
                ),
                clipPt: clipPt
            )
        }
    }

    @discardableResult
    public static func drawSliderRow(
        ctx: RenderContext,
        id: String,
        title: String,
        value: Float,
        valueLabel: String,
        rectPt: CGRect,
        isDragging: Bool,
        hoveredID: String?,
        focusedID: String?,
        textColor: SIMD4<Float>,
        secondaryColor: SIMD4<Float>,
        vibrancy: GlyphVibrancy = .none,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) -> CGRect {
        let pal = ctx.palette
        let t = value.isFinite ? max(0, min(1, value)) : 0
        let valW = ctx.measureWidth(valueLabel, role: .medium, sizePt: 11.5)
        let titleW = min(max(68, rectPt.width * 0.34), 120)

        ctx.drawText(title, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY - 7.5), role: .medium, sizePt: 13, color: textColor, maxWidthPt: titleW, clipPt: clipPt, layer: layer, vibrancy: vibrancy)
        ctx.drawText(valueLabel, xPt: Float(rectPt.maxX - valW), yPt: Float(rectPt.midY - 7), role: .medium, sizePt: 11.5, color: secondaryColor, clipPt: clipPt, layer: layer, vibrancy: vibrancy)

        let trackLeft = rectPt.minX + titleW + 8
        let trackRight = rectPt.maxX - max(36, valW + 10)
        let trackW = max(56, trackRight - trackLeft)
        // Calibrated macOS 27 slider geometry: 6pt continuous track + 20x16pt oblong capsule thumb
        // morphing into a 26x21pt clear refractive Liquid Glass LiftLayer lens while dragging!
        let trackH: CGFloat = 6.0
        let thumbW: CGFloat = 20.0
        let thumbH: CGFloat = 16.0
        let trackRect = CGRect(x: trackLeft, y: rectPt.midY - trackH * 0.5, width: trackW, height: trackH)

        let inactiveTrack = pal.isLight
            ? SIMD4<Float>(222.0 / 255.0, 222.0 / 255.0, 224.0 / 255.0, 1.0)
            : SIMD4<Float>(52.0 / 255.0, 52.0 / 255.0, 53.0 / 255.0, 1.0)
        ctx.addRect(trackRect, radiusPt: 3.0, fill: inactiveTrack, continuous: true, clipPt: clipPt, layer: layer)

        let travel = max(1.0, trackW - thumbW)
        let thumbX = trackRect.minX + travel * CGFloat(t)
        let activeW = max(trackH, (thumbX + thumbW * 0.5) - trackRect.minX)
        ctx.addRect(CGRect(x: trackRect.minX, y: trackRect.minY, width: min(trackW, activeW), height: trackH), radiusPt: 3.0, fill: pal.accent, continuous: true, clipPt: clipPt, layer: layer)

        let restThumb = CGRect(x: thumbX, y: rectPt.midY - thumbH * 0.5, width: thumbW, height: thumbH)
        if isDragging && !ctx.reduceTransparency && layer.rawValue < RenderLayer.glassChrome.rawValue {
            let liftThumb = restThumb.insetBy(dx: -3.0, dy: -2.5)
            let liftR = Float(liftThumb.height * 0.5)
            ctx.addSoftShadow(liftThumb, radiusPt: liftR, sigmaPt: pal.isLight ? 4.5 : 4.2, offsetYPt: 1.8, color: SIMD4(0, 0, 0, pal.isLight ? 0.16 : 0.42), clipPt: clipPt, layer: .glassChrome)
            ctx.addClearGlassLens(liftThumb, radiusPt: liftR, strength: 1.0, opacity: 1.0, clipPt: clipPt, layer: .glassChrome)
        } else {
            let thumbR = Float(thumbH * 0.5)
            ctx.addSoftShadow(restThumb, radiusPt: thumbR, sigmaPt: pal.isLight ? 3.0 : 2.6, offsetYPt: 1.25, color: SIMD4(0, 0, 0, pal.isLight ? 0.20 : 0.34), clipPt: clipPt, layer: layer)
            let thumbFill = pal.isLight ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(225.0 / 255.0, 225.0 / 255.0, 225.0 / 255.0, 1.0)
            ctx.addRect(restThumb, radiusPt: thumbR, fill: thumbFill, border: (isDragging || hoveredID == id) ? pal.accent : .zero, borderWidthPt: isDragging ? 1.0 : 0.5, continuous: true, clipPt: clipPt, layer: layer)
        }

        let hitRect = CGRect(x: trackRect.minX - 6, y: rectPt.midY - 12, width: trackRect.width + 12, height: 24)
        registerVisibleHit(
            ctx: ctx,
            region: HitRegion(
                id: id,
                rectPt: hitRect,
                clipRectPt: clipPt,
                zOrder: 60,
                role: .slider,
                label: title,
                value: valueLabel,
                isFocused: focusedID == id,
                cursor: .pointingHand
            ),
            clipPt: clipPt
        )
        return trackRect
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
        guard !options.isEmpty else { return }
        let pal = ctx.palette
        let segW = min(192, max(126, rectPt.width * 0.54))
        let segH: CGFloat = 28
        let segR = CGRect(x: rectPt.maxX - segW, y: rectPt.midY - segH * 0.5, width: segW, height: segH)
        let segRadius = ctx.themeRadius(8)
        let segClip = clipPt.map { segR.intersection($0) } ?? segR

        ctx.drawText(title, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY - 7.5), role: .medium, sizePt: 13, color: textColor, maxWidthPt: max(40, rectPt.width - segW - 10), clipPt: clipPt, layer: layer, vibrancy: vibrancy)

        ctx.addRect(segR, radiusPt: segRadius, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clipPt, layer: layer)

        let count = options.count
        let inset: CGFloat = 2
        let cellW = (segW - inset * 2) / CGFloat(count)
        let clampedThumb = thumbPosition.isFinite ? max(0, min(Float(count - 1), thumbPosition)) : 0
        let thumbRect = CGRect(x: segR.minX + inset + CGFloat(clampedThumb) * cellW, y: segR.minY + inset, width: cellW, height: segH - inset * 2)
        let innerR = ZeroKitTheme.concentricRadius(outerPt: segRadius, insetPt: Float(inset))
        ctx.addRect(thumbRect, radiusPt: innerR, fill: pal.surface, border: pal.border, borderWidthPt: 0.5, clipPt: clipPt, layer: layer)

        // Opaque `pal.surface` pill uses guaranteed accessible ink (never white vibrancy ink on white Light surface!)
        let activeCellInk = ZeroKitTheme.accessibleForeground(on: pal.surface)
        let inactiveCellInk = pal.textSecondary

        for (idx, opt) in options.enumerated() {
            let cellR = CGRect(x: segR.minX + inset + CGFloat(idx) * cellW, y: segR.minY + inset, width: cellW, height: segH - inset * 2)
            let cellClip = clipPt.map { cellR.intersection($0) } ?? cellR
            let hitID = "\(idPrefix).\(idx)"
            let isSel = (idx == selectedIndex)
            let tw = ctx.measureWidth(opt, role: isSel ? .semibold : .medium, sizePt: 11.5)
            ctx.drawText(opt, xPt: Float(cellR.midX - tw * 0.5), yPt: Float(cellR.midY - 6.5), role: isSel ? .semibold : .medium, sizePt: 11.5, color: isSel ? activeCellInk : inactiveCellInk, clipPt: cellClip, layer: layer)
            registerVisibleHit(
                ctx: ctx,
                region: HitRegion(
                    id: hitID,
                    rectPt: cellR,
                    clipRectPt: segClip,
                    zOrder: 60,
                    role: .radioButton,
                    label: "\(title): \(opt)",
                    isSelected: isSel,
                    isFocused: focusedID == hitID,
                    cursor: .pointingHand
                ),
                clipPt: segClip
            )
        }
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
        let pal = ctx.palette
        let btnW = min(200, max(124, rectPt.width * 0.56))
        let btnH: CGFloat = 28
        let btnR = CGRect(x: rectPt.maxX - btnW, y: rectPt.midY - btnH * 0.5, width: btnW, height: btnH)
        let btnClip = clipPt.map { btnR.intersection($0) } ?? btnR

        ctx.drawText(title, xPt: Float(rectPt.minX), yPt: Float(rectPt.midY - 7.5), role: .medium, sizePt: 13, color: textColor, maxWidthPt: max(40, rectPt.width - btnW - 10), clipPt: clipPt, layer: layer, vibrancy: vibrancy)

        let baseFill = isPressed ? pal.surfaceSubtle : (isHovered ? ZeroKitOKLab.shiftLightness(pal.surface, deltaL: pal.isLight ? -0.03 : 0.04) : pal.surface)
        let surfaceInk = ZeroKitTheme.accessibleForeground(on: baseFill)
        ctx.addRect(btnR, radiusPt: ctx.themeRadius(8), fill: baseFill, border: isHovered ? pal.borderStrong : pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: layer)
        ctx.drawText(selectedLabel, xPt: Float(btnR.minX + 10), yPt: Float(btnR.midY - 6.5), role: .medium, sizePt: 12, color: surfaceInk, maxWidthPt: btnR.width - 30, clipPt: btnClip, layer: layer)

        // macOS PopUp double chevron pill
        let chevBg = CGRect(x: btnR.maxX - 21, y: btnR.minY + 4, width: 17, height: btnH - 8)
        ctx.addRect(chevBg, radiusPt: 5, fill: SIMD4(pal.accent.x, pal.accent.y, pal.accent.z, 0.16), clipPt: btnClip, layer: layer)
        ctx.drawSymbol("chevron.up.chevron.down", centerXPt: Float(chevBg.midX), centerYPt: Float(chevBg.midY), pointSize: 9.5, role: .semibold, color: pal.accent, clipPt: btnClip, layer: layer)

        registerVisibleHit(
            ctx: ctx,
            region: HitRegion(
                id: id,
                rectPt: btnR,
                clipRectPt: btnClip,
                zOrder: 60,
                role: .button,
                label: "\(title): \(selectedLabel)",
                value: selectedLabel,
                isFocused: isFocused,
                cursor: .pointingHand
            ),
            clipPt: btnClip
        )
        return btnR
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
        let pal = ctx.palette
        let r = ctx.themeRadius(9)
        let fill: SIMD4<Float>
        let ink: SIMD4<Float>
        let border: SIMD4<Float>

        switch variant {
        case .primary:
            let base = pal.accent
            fill = isPressed ? ZeroKitOKLab.shiftLightness(base, deltaL: -0.06) : (isHovered ? ZeroKitOKLab.shiftLightness(base, deltaL: 0.04) : base)
            ink = ZeroKitTheme.accessibleForeground(on: fill)
            border = .zero
        case .secondary:
            let base = pal.surfaceElevated
            fill = isPressed ? pal.surfaceSubtle : (isHovered ? ZeroKitOKLab.shiftLightness(base, deltaL: pal.isLight ? -0.03 : 0.05) : base)
            ink = pal.textPrimary
            border = isHovered ? pal.borderStrong : pal.border
        case .destructive:
            let base = SIMD4<Float>(pal.danger.x, pal.danger.y, pal.danger.z, isHovered ? 0.24 : 0.15)
            fill = isPressed ? SIMD4<Float>(pal.danger.x, pal.danger.y, pal.danger.z, 0.30) : base
            ink = pal.danger
            border = SIMD4<Float>(pal.danger.x, pal.danger.y, pal.danger.z, 0.35)
        }

        let btnClip = clipPt.map { rectPt.intersection($0) } ?? rectPt
        ctx.addRect(rectPt, radiusPt: r, fill: fill, border: border, borderWidthPt: border.w > 0 ? 0.75 : 0, clipPt: clipPt, layer: layer)

        let textW = ctx.measureWidth(title, role: .semibold, sizePt: 12.5)
        let symW: CGFloat = symbol == nil ? 0 : 16
        let totalW = symW + textW
        let startX = rectPt.midX - totalW * 0.5
        if let sym = symbol {
            ctx.drawSymbol(sym, centerXPt: Float(startX + 6), centerYPt: Float(rectPt.midY), pointSize: 11.5, role: .semibold, color: ink, clipPt: btnClip, layer: layer)
        }
        ctx.drawText(title, xPt: Float(startX + symW), yPt: Float(rectPt.midY - 7), role: .semibold, sizePt: 12.5, color: ink, maxWidthPt: max(20, rectPt.width - 12), clipPt: btnClip, layer: layer)

        registerVisibleHit(
            ctx: ctx,
            region: HitRegion(
                id: id,
                rectPt: rectPt,
                clipRectPt: btnClip,
                zOrder: 60,
                role: .button,
                label: title,
                isFocused: isFocused,
                cursor: .pointingHand
            ),
            clipPt: btnClip
        )
    }
}
