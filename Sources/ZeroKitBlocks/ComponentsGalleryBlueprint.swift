import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

/// Blueprint #16: Interactive `Components` (`shadcn/ui` for Metal) & `ZeroKitTypography` Gallery.
///
/// Pure `ZeroKitCore` (zero AppKit / UIKit / SwiftUI):
/// - Exercises all 8 composable controls (`ZKCard`, `ZKButton` across all 5 variants including `.glass`,
///   `ZKSwitch`, `ZKSlider`, `ZKSegmented`, `ZKPopUp`, `ZKTextField`, `ZKDisclosure`) backed by
///   `ControlStateStore` (120 Hz critically-damped springs with guaranteed `0 Hz` idle settle).
/// - Showcases `ZeroKitTypography` live: Apple system designs (SF Pro, SF Mono, New York, SF Pro Rounded),
///   OpenType tabular numerals (`tnum`) vs proportional figures, rich `AttributedText` with mixed
///   spans & clickable links, and multi-tone RGBA SF Symbols (Monochrome, Hierarchical, Palette, Multicolor).
public final class ComponentsGalleryBlueprint {
    public static let densityOptions = ["Compact", "Standard", "Relaxed"]
    public static let backendOptions = [
        "Metal 3 · 120 Hz",
        "EDR · rgba16Float",
        "Strict Binary Archive",
        "Shader Probe · f32"
    ]

    public let controlState = ControlStateStore()
    public var scrollY = ScrollAxisState()

    // Interactive control state (all default to 0 Hz idle at rest!)
    public var liveTabularCounter: Bool = false
    public var disableDemoControls: Bool = false {
        didSet { radiusSlider.isDisabled = disableDemoControls }
    }
    public var radiusSlider = SliderBehavior(
        id: "zk_cg_slider_radius",
        value: 1.0,
        range: 0.25...1.75,
        step: 0.1,
        largeStep: 0.25
    )
    public var disclosureBehavior = DisclosureBehavior(id: "zk_cg_disclosure", isExpanded: true)
    public var isDisclosureExpanded: Bool {
        get { disclosureBehavior.isExpanded }
        set { disclosureBehavior.setExpanded(newValue) }
    }
    public var radiusScalePreview: Float {
        get { radiusSlider.value }
        set { radiusSlider.value = SliderBehavior.clamp(newValue, to: radiusSlider.range) }
    }
    public var densityIndex: Int = 1           // 0 = Compact, 1 = Standard, 2 = Relaxed
    public var selectedBackendIndex: Int = 0
    public var specimenEditor = TextEditorState(text: "ZeroKit Metal · 0123456789")
    public var isSpecimenFocused: Bool = false
    public var buttonClickCount: Int = 0
    public var statusMessage: String = "Ready · Try any control or link"

    private var elapsedTickerSec: Double = 42.189
    private var activeToggle: ToggleBehavior?
    private var switchRects: [String: CGRect] = [:]
    private var lastSliderTrackRect: CGRect = .zero
    private var lastViewportRect: CGRect = .zero

    /// Anchor rect (in canvas points) of the `ZKPopUp` button for native/pure-Metal anchored menus.
    public private(set) var lastPopUpAnchorRectPt: CGRect = .zero
    /// Text-field geometry & layout cached on draw for `NSTextInputClient` / `UITextInput` bridges.
    public private(set) var lastTextFieldRectPt: CGRect = .zero
    public private(set) var lastTextFieldLayout: TextEditorLayout? = nil
    /// Optional host callback invoked when the `ZKPopUp` button is clicked (e.g. `canvasView.openAnchoredGlassMenu`).
    public var onOpenPopUpMenu: ((_ anchorRectPt: CGRect) -> Void)? = nil

    public init() {}

    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var active = false
        if scrollY.step(dt: dt) { active = true }
        if controlState.step(dt: dt, reduceMotion: reduceMotion) { active = true }
        if disclosureBehavior.step(dt: dt, reduceMotion: reduceMotion) { active = true }
        if liveTabularCounter && !reduceMotion {
            let safeDt = max(0, min(0.05, Double(dt.isFinite ? dt : 0)))
            elapsedTickerSec += safeDt
            active = true
        }
        return active
    }

    private func drawSurfaceCard(into ctx: RenderContext, rectPt: CGRect, cornerRadiusPt: Float = 14, clipPt: CGRect) {
        ctx.addRect(
            rectPt,
            radiusPt: ctx.themeRadius(cornerRadiusPt),
            fill: ctx.palette.surfaceElevated,
            border: ctx.palette.border,
            borderWidthPt: 0.75,
            clipPt: clipPt,
            layer: .baseChrome
        )
    }

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String? = nil,
        focusedID: String? = nil
    ) {
        switchRects.removeAll(keepingCapacity: true)
        guard boundsPt.width > 40, boundsPt.height > 40 else {
            lastViewportRect = .zero
            return
        }
        lastViewportRect = boundsPt
        let pal = ctx.palette
        ctx.drawsDefaultFocusRing = true

        // Outer glass-tinted surface container
        let outerR = ctx.themeRadius(16)
        ctx.addRect(
            boundsPt,
            radiusPt: outerR,
            fill: SIMD4<Float>(pal.surface.x, pal.surface.y, pal.surface.z, pal.isLight ? 0.88 : 0.78),
            border: pal.border,
            borderWidthPt: 0.75,
            layer: .baseChrome
        )

        let clipRect = boundsPt.insetBy(dx: 1, dy: 1)
        let pad: CGFloat = densityIndex == 0 ? 12 : (densityIndex == 2 ? 18 : 14)
        let gap: CGFloat = densityIndex == 0 ? 8 : (densityIndex == 2 ? 14 : 10)
        let scrollOffset = CGFloat(scrollY.offset)
        let contentX = boundsPt.minX + pad
        let contentW = max(180, boundsPt.width - pad * 2)
        let startY = boundsPt.minY + pad - scrollOffset

        // --- Header Banner ---
        let headerH: CGFloat = 50
        let headerRect = CGRect(x: contentX, y: startY, width: contentW, height: headerH)
        drawSurfaceCard(into: ctx, rectPt: headerRect, cornerRadiusPt: 13, clipPt: clipRect)

        let titleFont = FontDescriptor.system(weight: 0.35, design: .rounded)
        ctx.drawText(
            "Components & Typography",
            xPt: Float(headerRect.minX + 14),
            yPt: Float(headerRect.minY + 7),
            font: titleFont,
            sizePt: 15,
            color: pal.textPrimary,
            clipPt: headerRect.intersection(clipRect),
            layer: .baseChrome
        )
        ctx.drawText(
            "Composable shadcn/ui controls + Apple system font designs, rich text & multi-tone SF Symbols",
            xPt: Float(headerRect.minX + 14),
            yPt: Float(headerRect.minY + 28),
            role: .regular,
            sizePt: 11,
            color: pal.textSecondary,
            maxWidthPt: max(80, headerRect.width - 260),
            clipPt: headerRect.intersection(clipRect),
            layer: .baseChrome
        )

        // Status feedback pill on right side of header (when wide enough)
        if headerRect.width >= 620 {
            let pillMaxW = min(300, headerRect.width * 0.38)
            let pillTextW = min(pillMaxW - 22, ctx.measureWidth(statusMessage, role: .medium, sizePt: 11, applyTextScale: false))
            let pillW = max(110, pillTextW + 22)
            let pillRect = CGRect(x: headerRect.maxX - pillW - 12, y: headerRect.midY - 13, width: pillW, height: 26)
            ctx.addRect(
                pillRect,
                radiusPt: 13,
                fill: SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, pal.isLight ? 0.13 : 0.20),
                border: SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, 0.35),
                borderWidthPt: 0.75,
                clipPt: clipRect,
                layer: .baseChrome
            )
            let pillTextY = ctx.centeredTextOriginY(text: statusMessage, centerYPt: pillRect.midY, role: .medium, sizePt: 11, applyTextScale: false)
            ctx.drawText(
                statusMessage,
                xPt: Float(pillRect.minX + 11),
                yPt: pillTextY,
                role: .medium,
                sizePt: 11,
                color: pal.textPrimary,
                maxWidthPt: pillRect.width - 22,
                clipPt: pillRect.intersection(clipRect),
                layer: .baseChrome
            )
        }

        // Responsive 2-column or stacked layout
        let twoCol = contentW >= 780
        let colGap: CGFloat = 14
        let leftW = twoCol ? floor((contentW - colGap) * 0.49) : contentW
        let rightW = twoCol ? (contentW - colGap - leftW) : contentW
        let leftX = contentX
        let rightX = twoCol ? (contentX + leftW + colGap) : contentX

        let bodyTopY = headerRect.maxY + gap

        // Apply live preview radiusScale only to the component demo cards so slider feedback is instant!
        let baseTheme = ctx.theme
        let previewTheme = Theme(
            id: baseTheme.id,
            displayName: baseTheme.displayName,
            radiusScale: max(0.25, min(1.75, radiusScalePreview)),
            glassStrength: baseTheme.glassStrength,
            accentOverride: baseTheme.accentOverride,
            darkPalette: baseTheme.darkPalette,
            lightPalette: baseTheme.lightPalette,
            darkControlSurfaces: baseTheme.darkControlSurfaces,
            lightControlSurfaces: baseTheme.lightControlSurfaces,
            respectsSystemAccent: baseTheme.respectsSystemAccent
        )

        var leftY = bodyTopY
        ctx.withTheme(previewTheme) {
            leftY = drawLeftColumn(
                into: ctx,
                x: leftX,
                startY: bodyTopY,
                width: leftW,
                gap: gap,
                clipRect: clipRect,
                hoveredID: hoveredID,
                focusedID: focusedID
            )
        }

        let rightStartY = twoCol ? bodyTopY : (leftY + gap)
        let rightY = drawRightColumn(
            into: ctx,
            x: rightX,
            startY: rightStartY,
            width: rightW,
            gap: gap,
            clipRect: clipRect,
            hoveredID: hoveredID,
            focusedID: focusedID
        )

        let totalContentH = max(leftY, rightY) - startY + pad * 2
        scrollY.viewportExtent = Float(boundsPt.height)
        scrollY.contentExtent = Float(max(boundsPt.height, totalContentH))

        // Subtle vertical scroll indicator when content overflows
        if scrollY.maxOffset > 4 {
            let trackH = max(40, boundsPt.height - 24)
            let ratio = CGFloat(scrollY.viewportExtent / max(1, scrollY.contentExtent))
            let thumbH = max(28, trackH * ratio)
            let progress = CGFloat(scrollY.offset / max(1, scrollY.maxOffset))
            let thumbY = boundsPt.minY + 12 + (trackH - thumbH) * progress
            let thumbRect = CGRect(x: boundsPt.maxX - 7, y: thumbY, width: 3.5, height: thumbH)
            ctx.addRect(
                thumbRect,
                radiusPt: 1.75,
                fill: SIMD4<Float>(pal.textSecondary.x, pal.textSecondary.y, pal.textSecondary.z, 0.35),
                clipPt: clipRect,
                layer: .overlay
            )
        }
    }

    // MARK: - Left Column: Composable Components

    private func drawLeftColumn(
        into ctx: RenderContext,
        x: CGFloat,
        startY: CGFloat,
        width: CGFloat,
        gap: CGFloat,
        clipRect: CGRect,
        hoveredID: String?,
        focusedID: String?
    ) -> CGFloat {
        let pal = ctx.palette
        var y = startY
        let disabled = disableDemoControls

        // Card 1: All 5 ButtonAtom Variants (Primary, Secondary, Destructive, Ghost, + Refractive Liquid Glass)
        let btnCardH: CGFloat = 178
        let btnCard = CGRect(x: x, y: y, width: width, height: btnCardH)
        drawSurfaceCard(into: ctx, rectPt: btnCard, cornerRadiusPt: 14, clipPt: clipRect)
        let cardTextMaxW = max(60, btnCard.width - 28)
        ctx.drawText("ButtonAtom · 5 Variants", xPt: Float(btnCard.minX + 14), yPt: Float(btnCard.minY + 12), role: .semibold, sizePt: 12.5, color: pal.textPrimary, maxWidthPt: cardTextMaxW, clipPt: clipRect, layer: .baseChrome)
        ctx.drawText("Theme-tokenized bezels + post-blur .glass", xPt: Float(btnCard.minX + 14), yPt: Float(btnCard.minY + 30), role: .regular, sizePt: 11, color: pal.textSecondary, maxWidthPt: cardTextMaxW, clipPt: clipRect, layer: .baseChrome)

        let rowLayout = LayoutBox(
            id: "btn_row",
            axis: .horizontal,
            gap: 8,
            padding: .zero,
            align: .stretch,
            children: [
                LayoutBox(id: "b_pri", height: 34, flexGrow: 1),
                LayoutBox(id: "b_sec", height: 34, flexGrow: 1),
                LayoutBox(id: "b_des", height: 34, flexGrow: 1),
                LayoutBox(id: "b_gho", height: 34, flexGrow: 0.9)
            ]
        )
        let btnRowBounds = CGRect(x: btnCard.minX + 14, y: btnCard.minY + 52, width: max(120, btnCard.width - 28), height: 34)
        let scope = LayoutScope(ctx: ctx, root: rowLayout, in: btnRowBounds)

        ButtonAtom.draw(into: ctx, id: "zk_cg_btn_primary", title: "Deploy", symbol: "bolt.fill", variant: .primary, rectPt: scope.rect("b_pri"), isHovered: hoveredID == "zk_cg_btn_primary", isFocused: focusedID == "zk_cg_btn_primary", isDisabled: disabled, clipPt: clipRect, layer: .baseChrome)
        ButtonAtom.draw(into: ctx, id: "zk_cg_btn_secondary", title: "Copy", symbol: "doc.on.doc", variant: .secondary, rectPt: scope.rect("b_sec"), isHovered: hoveredID == "zk_cg_btn_secondary", isFocused: focusedID == "zk_cg_btn_secondary", isDisabled: disabled, clipPt: clipRect, layer: .baseChrome)
        ButtonAtom.draw(into: ctx, id: "zk_cg_btn_destructive", title: "Reset", symbol: "trash", variant: .destructive, rectPt: scope.rect("b_des"), isHovered: hoveredID == "zk_cg_btn_destructive", isFocused: focusedID == "zk_cg_btn_destructive", isDisabled: disabled, clipPt: clipRect, layer: .baseChrome)
        ButtonAtom.draw(into: ctx, id: "zk_cg_btn_ghost", title: "Ghost", symbol: "sparkles", variant: .ghost, rectPt: scope.rect("b_gho"), isHovered: hoveredID == "zk_cg_btn_ghost", isFocused: focusedID == "zk_cg_btn_ghost", isDisabled: disabled, clipPt: clipRect, layer: .baseChrome)

        // Vivid optical backdrop strip on `.baseChrome` so `.glass` ZKButton visibly refracts real color behind it!
        let swatchRect = CGRect(x: btnCard.minX + 14, y: btnCard.minY + 98, width: max(120, btnCard.width - 28), height: 64)
        let swatchR = ctx.themeRadius(11)
        let swatchClip = clipRect.intersection(swatchRect)
        ctx.addRect(
            swatchRect,
            radiusPt: swatchR,
            fill: SIMD4<Float>(0.10, 0.22, 0.56, 1.0),
            fillBottom: SIMD4<Float>(0.76, 0.24, 0.52, 1.0),
            gradientAxis: 1.0,
            clipPt: clipRect,
            layer: .baseChrome
        )
        // Bright colored circles inside swatch so Liquid Glass rim lensing is unmistakable
        ctx.addRect(
            CGRect(x: swatchRect.minX + 18, y: swatchRect.minY - 12, width: 64, height: 64),
            radiusPt: 32,
            fill: SIMD4<Float>(0.18, 0.85, 0.78, 0.72),
            clipPt: swatchClip,
            layer: .baseChrome
        )
        ctx.addRect(
            CGRect(x: swatchRect.midX + 26, y: swatchRect.minY + 10, width: 78, height: 78),
            radiusPt: 39,
            fill: SIMD4<Float>(0.98, 0.68, 0.22, 0.74),
            clipPt: swatchClip,
            layer: .baseChrome
        )
        ctx.addRect(
            CGRect(x: swatchRect.maxX - 96, y: swatchRect.minY - 8, width: 54, height: 54),
            radiusPt: 27,
            fill: SIMD4<Float>(0.55, 0.42, 0.98, 0.78),
            clipPt: swatchClip,
            layer: .baseChrome
        )

        let glassBtnW = min(240, max(140, swatchRect.width - 36))
        let glassBtnRect = CGRect(x: swatchRect.midX - glassBtnW * 0.5, y: swatchRect.midY - 18, width: glassBtnW, height: 36)
        let glassBtnPressed = !disabled && ctx.pressedElementID == "zk_cg_btn_glass"
        let glassBtnMotion = controlState.resolveGlassPress(
            id: "zk_cg_btn_glass",
            isPressed: glassBtnPressed,
            pointerPt: ctx.pointerPositionPt,
            reduceMotion: ctx.reduceMotion
        )
        ButtonAtom.draw(
            into: ctx,
            id: "zk_cg_btn_glass",
            title: "Liquid Glass · \(buttonClickCount)",
            symbol: "drop.fill",
            variant: .glass,
            cornerRadiusPt: 18,
            rectPt: glassBtnRect,
            isHovered: hoveredID == "zk_cg_btn_glass",
            isPressed: glassBtnPressed,
            isFocused: focusedID == "zk_cg_btn_glass",
            isDisabled: disabled,
            pressProgress: glassBtnMotion.pressProgress,
            rippleProgress: glassBtnMotion.rippleProgress,
            pointerPt: glassBtnMotion.pointerPt,
            clipPt: clipRect,
            layer: .glassChrome
        )
        y = btnCard.maxY + gap

        // Card 2: ToggleAtom, SliderAtom, ChoiceGroupAtom
        let ctrlCardH: CGFloat = 232
        let ctrlCard = CGRect(x: x, y: y, width: width, height: ctrlCardH)
        drawSurfaceCard(into: ctx, rectPt: ctrlCard, cornerRadiusPt: 14, clipPt: clipRect)
        ctx.drawText("ToggleAtom · SliderAtom · ChoiceGroupAtom", xPt: Float(ctrlCard.minX + 14), yPt: Float(ctrlCard.minY + 12), role: .semibold, sizePt: 12.5, color: pal.textPrimary, maxWidthPt: max(60, ctrlCard.width - 28), clipPt: clipRect, layer: .baseChrome)

        let innerX = ctrlCard.minX + 14
        let innerW = max(120, ctrlCard.width - 28)

        switchRects["zk_cg_sw_ticker"] = ToggleAtom.drawSwitch(
            into: ctx,
            behavior: toggleBehavior(id: "zk_cg_sw_ticker"),
            label: "Live Tabular Counter",
            subtitle: liveTabularCounter ? "Running at 120 Hz · compare tnum vs proportional" : "Paused · true 0 Hz idle at rest",
            rectPt: CGRect(x: innerX, y: ctrlCard.minY + 38, width: innerW, height: 38),
            state: controlState,
            isFocused: focusedID == "zk_cg_sw_ticker",
            clipPt: clipRect,
            layer: .baseChrome
        )
        switchRects["zk_cg_sw_disabled"] = ToggleAtom.drawSwitch(
            into: ctx,
            behavior: toggleBehavior(id: "zk_cg_sw_disabled"),
            label: "Disable Demo Controls",
            subtitle: "Verify accessible disabled alpha & hit gating",
            rectPt: CGRect(x: innerX, y: ctrlCard.minY + 82, width: innerW, height: 38),
            state: controlState,
            isFocused: focusedID == "zk_cg_sw_disabled",
            clipPt: clipRect,
            layer: .baseChrome
        )

        radiusSlider.isDisabled = disabled
        lastSliderTrackRect = SliderAtom.draw(
            into: ctx,
            behavior: radiusSlider,
            label: "Live Corner Radius Scale",
            rectPt: CGRect(x: innerX, y: ctrlCard.minY + 130, width: innerW, height: 42),
            valueText: String(format: "%.2fx", radiusScalePreview),
            state: controlState,
            isFocused: focusedID == "zk_cg_slider_radius",
            clipPt: clipRect,
            layer: .baseChrome
        )

        _ = MacOSControls.drawSegmentedControl(
            into: ctx,
            idPrefix: "zk_cg_seg_density",
            rectPt: CGRect(x: innerX, y: ctrlCard.minY + 188, width: innerW, height: 24),
            segments: Self.densityOptions,
            selectedIndex: densityIndex,
            isEnabled: !disabled,
            focusedID: focusedID,
            clipPt: clipRect,
            layer: .baseChrome,
            zOrder: 25
        )
        y = ctrlCard.maxY + gap

        // Card 3: MacOSControls PopUp & TextInputAtom
        let inputCardH: CGFloat = 148
        let inputCard = CGRect(x: x, y: y, width: width, height: inputCardH)
        drawSurfaceCard(into: ctx, rectPt: inputCard, cornerRadiusPt: 14, clipPt: clipRect)
        ctx.drawText("PopUp & TextInputAtom", xPt: Float(inputCard.minX + 14), yPt: Float(inputCard.minY + 12), role: .semibold, sizePt: 12.5, color: pal.textPrimary, maxWidthPt: max(60, inputCard.width - 28), clipPt: clipRect, layer: .baseChrome)

        let popLabelW: CGFloat = 110
        let popRect = CGRect(x: innerX + popLabelW, y: inputCard.minY + 38, width: max(120, innerW - popLabelW), height: 32)
        let popLblY = ctx.centeredTextOriginY(centerYPt: popRect.midY, role: .medium, sizePt: 12.5, applyTextScale: false)
        ctx.drawText("Pipeline Mode", xPt: Float(innerX), yPt: popLblY, role: .medium, sizePt: 12.5, color: pal.textSecondary, maxWidthPt: popLabelW - 8, clipPt: clipRect, layer: .baseChrome)
        lastPopUpAnchorRectPt = MacOSControls.drawPopUpButton(
            into: ctx,
            id: "zk_cg_popup_backend",
            rectPt: popRect,
            selectedTitle: Self.backendOptions[max(0, min(Self.backendOptions.count - 1, selectedBackendIndex))],
            isFocused: focusedID == "zk_cg_popup_backend",
            isEnabled: !disabled,
            clipPt: clipRect,
            layer: .baseChrome
        )

        ctx.drawText("Live Specimen Text (updates all 4 system font designs →)", xPt: Float(innerX), yPt: Float(inputCard.minY + 82), role: .regular, sizePt: 11, color: pal.textSecondary, maxWidthPt: innerW, clipPt: clipRect, layer: .baseChrome)
        let tfRect = CGRect(x: innerX, y: inputCard.minY + 100, width: innerW, height: 34)
        lastTextFieldRectPt = tfRect
        lastTextFieldLayout = TextInputAtom.draw(
            into: ctx,
            id: "zk_cg_textfield_specimen",
            editor: specimenEditor,
            placeholder: "Type anything to test live Metal font shaping...",
            label: "Specimen Text",
            rectPt: tfRect,
            isFocused: isSpecimenFocused || focusedID == "zk_cg_textfield_specimen",
            isHovered: hoveredID == "zk_cg_textfield_specimen",
            isDisabled: disabled,
            caretVisible: !disabled,
            clipPt: clipRect,
            layer: .baseChrome
        )
        y = inputCard.maxY + gap

        // Card 4: DisclosureAtom (120 Hz spring clip + opacity reveal)
        let discH = DisclosureAtom.draw(
            into: ctx,
            behavior: disclosureBehavior,
            title: "DisclosureAtom · Copy-and-Own Component",
            subtitle: "120 Hz spring clip + opacity reveal · 0 Hz idle settle",
            originPt: CGPoint(x: x, y: y),
            widthPt: width,
            headerHeightPt: 46,
            expandedBodyHeightPt: 82,
            isHovered: hoveredID == "zk_cg_disclosure",
            isFocused: focusedID == "zk_cg_disclosure",
            clipPt: clipRect,
            layer: .baseChrome
        ) { bodyRect in
            let codeBox = CGRect(x: bodyRect.minX, y: bodyRect.minY + 2, width: bodyRect.width, height: max(48, bodyRect.height - 4))
            ctx.addRect(codeBox, radiusPt: 8, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, layer: .baseChrome)
            let mono = FontDescriptor.system(weight: 0.0, design: .monospaced)
            let codeClip = codeBox.insetBy(dx: 8, dy: 0).intersection(clipRect)
            ctx.drawText("ButtonAtom.draw(into: ctx, variant: .glass, ...)", xPt: Float(codeBox.minX + 10), yPt: Float(codeBox.minY + 10), font: mono, sizePt: 11, color: pal.accent, clipPt: codeClip, layer: .baseChrome)
            ctx.drawText("ToggleAtom.drawSwitch(into: ctx, behavior: toggle, ...)", xPt: Float(codeBox.minX + 10), yPt: Float(codeBox.minY + 28), font: mono, sizePt: 11, color: pal.textPrimary, clipPt: codeClip, layer: .baseChrome)
            ctx.drawText("swift run zerokit add button ./Sources/MyApp/Components", xPt: Float(codeBox.minX + 10), yPt: Float(codeBox.minY + 46), font: mono, sizePt: 10.5, color: pal.textSecondary, clipPt: codeClip, layer: .baseChrome)
        }
        y += discH
        return y
    }

    // MARK: - Right Column: ZeroKitTypography & Multi-Tone SF Symbols

    private func drawRightColumn(
        into ctx: RenderContext,
        x: CGFloat,
        startY: CGFloat,
        width: CGFloat,
        gap: CGFloat,
        clipRect: CGRect,
        hoveredID: String?,
        focusedID: String?
    ) -> CGFloat {
        let pal = ctx.palette
        var y = startY
        let innerX = x + 14
        let innerW = max(120, width - 28)
        let sampleSize: CGFloat = densityIndex == 0 ? 14 : (densityIndex == 2 ? 17.5 : 15.5)
        let liveSample = specimenEditor.text.isEmpty ? "ZeroKit Metal · 0123456789" : specimenEditor.text

        // Card 5: Real Apple System Font Designs + OpenType Tabular Figures (tnum)
        let fontCardH: CGFloat = 264
        let fontCard = CGRect(x: x, y: y, width: width, height: fontCardH)
        drawSurfaceCard(into: ctx, rectPt: fontCard, cornerRadiusPt: 14, clipPt: clipRect)
        ctx.drawText("ZeroKitTypography · System Designs & Tabular Numerals", xPt: Float(innerX), yPt: Float(fontCard.minY + 10), role: .semibold, sizePt: 12.5, color: pal.textPrimary, maxWidthPt: innerW, clipPt: clipRect, layer: .baseChrome)
        ctx.drawText("Resolved via CoreText + platform NSFontDescriptor / UIFontDescriptor.withDesign", xPt: Float(innerX), yPt: Float(fontCard.minY + 27), role: .regular, sizePt: 10.5, color: pal.textSecondary, maxWidthPt: innerW, clipPt: clipRect, layer: .baseChrome)

        let specimens: [(badge: String, desc: FontDescriptor)] = [
            ("SF Pro", .system(weight: 0.0, design: .default)),
            ("SF Mono", .system(weight: 0.0, design: .monospaced)),
            ("New York", .system(weight: 0.0, design: .serif)),
            ("SF Rounded", .system(weight: 0.23, design: .rounded))
        ]
        var sy = fontCard.minY + 46
        for spec in specimens {
            let rowRect = CGRect(x: innerX, y: sy, width: innerW, height: 34)
            ctx.addRect(rowRect, radiusPt: 8, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clipRect, layer: .baseChrome)
            let badgeW: CGFloat = 84
            let badgeRect = CGRect(x: rowRect.minX + 6, y: rowRect.midY - 10, width: badgeW, height: 20)
            ctx.addRect(badgeRect, radiusPt: 6, fill: SIMD4(pal.accent.x, pal.accent.y, pal.accent.z, pal.isLight ? 0.12 : 0.18), clipPt: clipRect, layer: .baseChrome)
            let badgeTextY = ctx.centeredTextOriginY(centerYPt: badgeRect.midY, role: .semibold, sizePt: 10, applyTextScale: false)
            ctx.drawText(spec.badge, xPt: Float(badgeRect.minX + 8), yPt: badgeTextY, role: .semibold, sizePt: 10, color: pal.accent, maxWidthPt: badgeW - 12, clipPt: clipRect, layer: .baseChrome)

            let textClip = clipRect.intersection(CGRect(x: badgeRect.maxX + 8, y: rowRect.minY, width: max(20, rowRect.maxX - badgeRect.maxX - 16), height: rowRect.height))
            ctx.drawText(
                liveSample,
                xPt: Float(badgeRect.maxX + 10),
                yPt: Float(rowRect.midY - sampleSize * 0.62),
                font: spec.desc,
                sizePt: sampleSize,
                color: pal.textPrimary,
                clipPt: textClip,
                layer: .baseChrome
            )
            sy += 39
        }

        // OpenType tnum (tabular) vs proportional figures comparison box
        let mins = Int(elapsedTickerSec) / 60
        let secs = elapsedTickerSec - Double(mins * 60)
        let price = 1284.10 + (elapsedTickerSec.truncatingRemainder(dividingBy: 9.0)) * 11.11
        let numSample = String(format: "%02d:%06.3f  ·  $%07.2f", mins, secs, price)

        let numBox = CGRect(x: innerX, y: sy + 2, width: innerW, height: 48)
        ctx.addRect(numBox, radiusPt: 9, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clipRect, layer: .baseChrome)
        let halfW = floor((numBox.width - 24) * 0.5)
        let tabDesc = FontDescriptor.system(weight: 0.23, design: .default, tabularDigits: true)
        let propDesc = FontDescriptor.system(weight: 0.23, design: .default, tabularDigits: false)

        ctx.drawText("OPENTYPE TABULAR (tnum · 0 jitter)", xPt: Float(numBox.minX + 10), yPt: Float(numBox.minY + 6), role: .semibold, sizePt: 9.5, color: pal.good, maxWidthPt: halfW, clipPt: clipRect, layer: .baseChrome)
        ctx.drawText(numSample, xPt: Float(numBox.minX + 10), yPt: Float(numBox.minY + 22), font: tabDesc, sizePt: 13.5, color: pal.textPrimary, clipPt: clipRect.intersection(CGRect(x: numBox.minX, y: numBox.minY, width: halfW + 10, height: numBox.height)), layer: .baseChrome)

        let rightHalfX = numBox.minX + halfW + 16
        ctx.drawText("PROPORTIONAL FIGURES", xPt: Float(rightHalfX), yPt: Float(numBox.minY + 6), role: .semibold, sizePt: 9.5, color: pal.textSecondary, maxWidthPt: halfW, clipPt: clipRect, layer: .baseChrome)
        ctx.drawText(numSample, xPt: Float(rightHalfX), yPt: Float(numBox.minY + 22), font: propDesc, sizePt: 13.5, color: pal.textSecondary, clipPt: clipRect.intersection(CGRect(x: rightHalfX, y: numBox.minY, width: halfW, height: numBox.height)), layer: .baseChrome)

        y = fontCard.maxY + gap

        // Card 6: Rich AttributedText (Mixed Spans, Inline Code Pills, Decorations, & Clickable Links)
        let richCardH: CGFloat = 114
        let richCard = CGRect(x: x, y: y, width: width, height: richCardH)
        drawSurfaceCard(into: ctx, rectPt: richCard, cornerRadiusPt: 14, clipPt: clipRect)
        ctx.drawText("AttributedText · Mixed Spans & Clickable Links", xPt: Float(innerX), yPt: Float(richCard.minY + 10), role: .semibold, sizePt: 12.5, color: pal.textPrimary, maxWidthPt: innerW, clipPt: clipRect, layer: .baseChrome)

        let codePillBg = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, pal.isLight ? 0.12 : 0.22)
        let linkCoreColor = (hoveredID?.hasPrefix("zk_cg_link_core") == true) ? pal.good : pal.accent
        let linkCLIColor = (hoveredID?.hasPrefix("zk_cg_link_cli") == true) ? pal.good : pal.accent

        let rich = AttributedText([
            TextSpan("Own every pixel with ", font: .system(weight: 0.0, design: .default), sizePt: 13, color: pal.textPrimary),
            TextSpan("ZeroKitCore", font: .system(weight: 0.30, design: .monospaced), sizePt: 12, color: linkCoreColor, backgroundColor: codePillBg, backgroundCornerRadiusPt: 5, underline: true, linkID: "zk_cg_link_core"),
            TextSpan(" — mixing ", font: .system(weight: 0.0, design: .default), sizePt: 13, color: pal.textPrimary),
            TextSpan("New York italic", font: .system(weight: 0.0, design: .serif, italic: true), sizePt: 14, color: pal.textPrimary),
            TextSpan(", ", font: .system(weight: 0.0, design: .default), sizePt: 13, color: pal.textPrimary),
            TextSpan("SF Rounded bold", font: .system(weight: 0.35, design: .rounded), sizePt: 13, color: pal.good),
            TextSpan(", ", font: .system(weight: 0.0, design: .default), sizePt: 13, color: pal.textPrimary),
            TextSpan("retained views", font: .system(weight: 0.0, design: .default), sizePt: 12.5, color: pal.textMuted, strikethrough: true),
            TextSpan(" → 120 Hz Metal via ", font: .system(weight: 0.0, design: .default), sizePt: 13, color: pal.textPrimary),
            TextSpan("zerokit add components", font: .system(weight: 0.23, design: .monospaced), sizePt: 12, color: linkCLIColor, backgroundColor: codePillBg, backgroundCornerRadiusPt: 5, underline: true, linkID: "zk_cg_link_cli"),
            TextSpan(".", font: .system(weight: 0.0, design: .default), sizePt: 13, color: pal.textPrimary)
        ])

        let richBox = CGRect(x: innerX, y: richCard.minY + 34, width: innerW, height: richCardH - 44)
        ctx.addRect(richBox, radiusPt: 9, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clipRect, layer: .baseChrome)
        _ = ctx.drawAttributedText(
            rich,
            xPt: Float(richBox.minX + 12),
            yPt: Float(richBox.minY + 10),
            maxWidthPt: max(80, richBox.width - 24),
            lineSpacingPt: 4.5,
            clipPt: clipRect.intersection(richBox),
            layer: .baseChrome,
            registerLinkHitRegions: true,
            linkZOrder: 30
        )
        y = richCard.maxY + gap

        // Card 7: Multi-Tone RGBA SF Symbols (Monochrome, Hierarchical, Palette, Multicolor)
        let symCardH: CGFloat = 166
        let symCard = CGRect(x: x, y: y, width: width, height: symCardH)
        drawSurfaceCard(into: ctx, rectPt: symCard, cornerRadiusPt: 14, clipPt: clipRect)
        ctx.drawText("Multi-Tone RGBA SF Symbols", xPt: Float(innerX), yPt: Float(symCard.minY + 10), role: .semibold, sizePt: 12.5, color: pal.textPrimary, clipPt: clipRect, layer: .baseChrome)
        ctx.drawText("CanvasSymbolRenderingMode on .rgba8Unorm atlas pages", xPt: Float(innerX), yPt: Float(symCard.minY + 27), role: .regular, sizePt: 10.5, color: pal.textSecondary, maxWidthPt: innerW, clipPt: clipRect, layer: .baseChrome)

        let symModes: [(title: String, mode: CanvasSymbolRenderingMode, symbols: [String], monoColor: SIMD4<Float>)] = [
            ("Monochrome", .monochrome, ["sparkles", "cpu.fill", "slider.horizontal.3"], pal.textPrimary),
            ("Hierarchical", .hierarchical(pal.accent), ["cloud.sun.fill", "bell.badge.fill", "square.stack.3d.up.fill"], pal.accent),
            ("Palette", .palette([pal.accent, pal.good, pal.warn]), ["paintbrush.pointed.fill", "bolt.heart.fill", "externaldrive.badge.checkmark"], pal.accent),
            ("Multicolor", .multicolor, ["cloud.sun.rain.fill", "folder.badge.plus", "checkmark.seal.fill"], SIMD4(1, 1, 1, 1))
        ]

        let tileGap: CGFloat = 8
        let tileW = floor((innerW - tileGap) * 0.5)
        let tileH: CGFloat = 50
        for (i, item) in symModes.enumerated() {
            let col = i % 2
            let row = i / 2
            let tile = CGRect(
                x: innerX + CGFloat(col) * (tileW + tileGap),
                y: symCard.minY + 46 + CGFloat(row) * (tileH + tileGap),
                width: tileW,
                height: tileH
            )
            ctx.addRect(tile, radiusPt: 9, fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clipRect, layer: .baseChrome)
            ctx.drawText(item.title, xPt: Float(tile.minX + 10), yPt: Float(tile.minY + 6), role: .semibold, sizePt: 10, color: pal.textSecondary, maxWidthPt: tile.width - 16, clipPt: clipRect, layer: .baseChrome)

            let spacing = min(38, max(24, (tile.width - 20) / CGFloat(item.symbols.count)))
            for (j, sName) in item.symbols.enumerated() {
                ctx.drawSymbol(
                    sName,
                    centerXPt: Float(tile.minX + 20 + CGFloat(j) * spacing),
                    centerYPt: Float(tile.minY + 33),
                    pointSize: 17,
                    role: .medium,
                    color: item.monoColor,
                    clipPt: clipRect.intersection(tile),
                    layer: .baseChrome,
                    renderingMode: item.mode
                )
            }
        }
        y = symCard.maxY
        return y
    }

    // MARK: - Actions, Pointer Drag, Keyboard & Accessibility

    @discardableResult
    public func handleAction(id: String) -> Bool {
        switch id {
        case "zk_cg_btn_primary":
            guard !disableDemoControls else { return true }
            buttonClickCount += 1
            statusMessage = "Primary clicked (\(buttonClickCount))"
            return true
        case "zk_cg_btn_secondary":
            guard !disableDemoControls else { return true }
            buttonClickCount += 1
            statusMessage = "Secondary clicked (\(buttonClickCount))"
            return true
        case "zk_cg_btn_destructive":
            guard !disableDemoControls else { return true }
            buttonClickCount = 0
            radiusScalePreview = 1.0
            densityIndex = 1
            liveTabularCounter = false
            specimenEditor.setText("ZeroKit Metal · 0123456789")
            statusMessage = "Reset controls to defaults"
            return true
        case "zk_cg_btn_ghost":
            guard !disableDemoControls else { return true }
            buttonClickCount += 1
            statusMessage = "Ghost clicked (\(buttonClickCount))"
            return true
        case "zk_cg_btn_glass":
            guard !disableDemoControls else { return true }
            buttonClickCount += 1
            statusMessage = "Liquid Glass clicked (\(buttonClickCount))"
            return true
        case "zk_cg_sw_ticker", "zk_cg_sw_disabled":
            setToggle(id: id, isOn: !toggleBehavior(id: id).isOn)
            return true
        case "zk_cg_popup_backend":
            if let cb = onOpenPopUpMenu, !lastPopUpAnchorRectPt.isEmpty {
                cb(lastPopUpAnchorRectPt)
            } else {
                selectedBackendIndex = (selectedBackendIndex + 1) % Self.backendOptions.count
                statusMessage = "Backend: \(Self.backendOptions[selectedBackendIndex])"
            }
            return true
        case "zk_cg_textfield_specimen":
            isSpecimenFocused = true
            statusMessage = "Editing live typography specimen"
            return true
        case "zk_cg_disclosure":
            disclosureBehavior.toggle()
            statusMessage = isDisclosureExpanded ? "Disclosure expanded" : "Disclosure collapsed"
            return true
        case "zk_cg_link_core":
            statusMessage = "Link clicked: ZeroKitCore"
            return true
        case "zk_cg_link_cli":
            statusMessage = "Link clicked: zerokit add components"
            return true
        default:
            if (id.hasPrefix("zk_cg_seg_density.") || id.hasPrefix("zk_cg_seg_density_")),
               let idx = Int(id.dropFirst("zk_cg_seg_density_".count)),
               idx >= 0 && idx < Self.densityOptions.count {
                densityIndex = idx
                statusMessage = "Density: \(Self.densityOptions[idx])"
                return true
            }
            return false
        }
    }

    /// The switch being pressed, or a resting one built from app state (`liveTabularCounter`, `disableDemoControls`).
    private func toggleBehavior(id: String) -> ToggleBehavior {
        if let active = activeToggle, active.id == id { return active }
        return ToggleBehavior(id: id, isOn: id == "zk_cg_sw_ticker" ? liveTabularCounter : disableDemoControls)
    }

    /// Single write path shared by click, drag, keyboard, and VoiceOver.
    private func setToggle(id: String, isOn: Bool) {
        if id == "zk_cg_sw_ticker" {
            liveTabularCounter = isOn
            statusMessage = isOn ? "Tabular ticker ON (120 Hz)" : "Tabular ticker OFF (0 Hz idle)"
        } else {
            disableDemoControls = isOn
            statusMessage = isOn ? "Demo controls disabled" : "Demo controls enabled"
        }
    }

    public func selectBackend(index: Int) {
        guard index >= 0 && index < Self.backendOptions.count else { return }
        selectedBackendIndex = index
        statusMessage = "Backend: \(Self.backendOptions[index])"
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        // Gate all pointer checks against the visible scroll viewport so scrolled-off controls
        // can never intercept clicks over the blueprint switcher bar or outer chrome.
        guard !lastViewportRect.isEmpty, lastViewportRect.contains(pointPt) else {
            if isSpecimenFocused {
                specimenEditor.unmarkText()
                isSpecimenFocused = false
            }
            return false
        }
        let visibleTextRect = lastTextFieldRectPt.intersection(lastViewportRect)
        if !visibleTextRect.isNull && !visibleTextRect.isEmpty && visibleTextRect.contains(pointPt) {
            isSpecimenFocused = true
            return false
        } else if isSpecimenFocused {
            specimenEditor.unmarkText()
            isSpecimenFocused = false
        }
        for (id, rect) in switchRects {
            var toggle = toggleBehavior(id: id)
            if toggle.handlePointerDown(at: pointPt, hitRect: rect, clipRect: lastViewportRect) {
                activeToggle = toggle
                return true
            }
        }
        radiusSlider.isDisabled = disableDemoControls
        if radiusSlider.handlePointerDown(at: pointPt, trackRect: lastSliderTrackRect, viewportClip: lastViewportRect) {
            return true
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        activeToggle?.handlePointerDrag(to: pointPt, travelPt: MacOSControls.switchThumbTravelPt)
        radiusSlider.handlePointerDrag(to: pointPt, trackRect: lastSliderTrackRect)
    }

    public func handlePointerUp(cancelled: Bool = false) {
        if var toggle = activeToggle {
            activeToggle = nil
            if toggle.handlePointerUp(cancelled: cancelled).isCommitted {
                setToggle(id: toggle.id, isOn: toggle.isOn)
            }
        }
        // The slider's own readout is live; the status line only reports where the drag ended.
        if radiusSlider.handlePointerUp(cancelled: cancelled).valueChanged {
            statusMessage = String(format: "Radius scale: %.2fx", radiusScalePreview)
        }
    }

    @discardableResult
    public func handleSliderStep(id: String, delta: Int) -> Bool {
        guard id == radiusSlider.id else { return false }
        radiusSlider.isDisabled = disableDemoControls
        guard !radiusSlider.isDisabled else { return false }
        _ = radiusSlider.stepBy(delta)
        statusMessage = String(format: "Radius scale: %.2fx", radiusScalePreview)
        return true
    }

    /// Rolls back the live switch or slider drag, if any; the eventual pointer-up then commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        guard activeToggle != nil || radiusSlider.isDragging else { return false }
        handlePointerUp(cancelled: true)
        return true
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String?) -> Bool {
        if event.keyCode == 53, cancelLiveDrag() { return true }
        if event.keyCode == 53 && isSpecimenFocused {
            specimenEditor.unmarkText()
            isSpecimenFocused = false
            return true
        }
        radiusSlider.isDisabled = disableDemoControls
        if radiusSlider.handleKeyDown(event, isFocused: focusedID == radiusSlider.id) {
            statusMessage = String(format: "Radius scale: %.2fx", radiusScalePreview)
            return true
        }
        return false
    }
}
