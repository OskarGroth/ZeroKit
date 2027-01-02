import AppKit
import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import ZeroKitMac
import simd

/// Lab 11: 1:1 macOS 27 Native Controls Showcase (Pure Metal vs. Live Native SwiftUI side-by-side).
/// Pixel-calibrated against live macOS 27.2 `CALayer` & active/pressed/inactive captures:
/// - Continuous squircle (`curve = continuous`) bezels on every control
/// - Authentic Dark Aqua (lighten) / Light Aqua (darken) mouseDown highlights, zero fake hover
/// - Real `LiftLayer` clear Liquid Glass magnifying lenses on pressed Switches (`50×31`) & dragged Sliders (`25×20`)
/// - Proportional non-sliding macOS Segmented Control with mouseDown tracking & AppKit divider-hiding
/// - Full TextField caret hit-testing, drag selection, double-click word select, triple-click select-all, and IME
/// - Live Accessibility test toggles (`Increase Contrast`, `Reduce Motion`, `Reduce Transparency`, `On/Off Labels`, `Inactive`)
/// - Defaults to `0 Hz` idle at rest (spinner starts paused; click `Spin` to test).
@MainActor
public final class MacOSControlsLab {
    public static let segmentTitles = ["General", "Display", "Graphics", "Audio"]
    public static let popUpOptions = ["Metal 3", "Core Animation", "SwiftUI", "AppKit"]

    // Shared / independent state
    public var syncWithSwiftUI: Bool = true
    public var buttonClicks: Int = 0
    public var switchOn: Bool = true
    public var switchOff: Bool = false
    public var checkboxA: MacCheckboxState = .on
    public var checkboxB: MacCheckboxState = .off
    public var checkboxMixed: MacCheckboxState = .mixed
    public var radioSelected: Int = 1
    public var segmentedSelected: Int = 1
    public var sliderContinuous: Float = 0.62
    public var sliderDiscreteStep: Int = 3 // 0...5
    public var popUpSelectedIndex: Int = 0
    public var isPopUpMenuOpen: Bool = false
    public var stepperValue: Int = 42
    public var isSpinnerAnimating: Bool = false // Defaults to paused so Controls hits true 0 Hz Idle at rest!
    public var spinnerPhase: Float = 0

    // Live 1:1 macOS 27 WindowToolbar component dogfooded directly inside the Controls tab
    public let windowToolbar: WindowToolbar = {
        let tb = WindowToolbar(
            leadingGroups: [
                .single(.init(id: "ctrl_tb_sidebar", symbol: "sidebar.left", label: "Toggle Sidebar", isToggle: true))
            ],
            center: .tabs([
                .init(id: "displays", title: "Displays"),
                .init(id: "playback", title: "Playback"),
                .init(id: "sound", title: "Sound"),
                .init(id: "content", title: "Content")
            ]),
            trailingGroups: [
                .init(id: "ctrl_tb_actions", items: [
                    .init(id: "ctrl_tb_share", symbol: "square.and.arrow.up", label: "Share"),
                    .init(id: "ctrl_tb_search", symbol: "magnifyingglass", label: "Search")
                ])
            ],
            selectedTabID: "displays"
        )
        tb.trafficLightClearancePt = 10
        tb.trailingMarginPt = 10
        tb.enablesScrollEdgePocket = false
        return tb
    }()

    // Interactive Accessibility & Window-State simulation toggles (OR'd with live macOS NSWorkspace AX settings!)
    public var simIncreaseContrast: Bool = false
    public var simReduceMotion: Bool = false
    public var simReduceTransparency: Bool = false
    public var simDifferentiateWithoutColor: Bool = false
    public var simInactiveWindow: Bool = false

    // Real TextEditorState backing the two macOS .roundedBorder TextFields
    public var primaryField = TextEditorState(text: "ZeroKit Metal")
    public var searchField = TextEditorState(text: "")
    public var focusedFieldID: String? = nil

    // 120Hz critically-damped springs for Switch thumb travel & Liquid Glass `LiftLayer` lens morphs
    private var switchOnSpring = Spring1D(position: 1, target: 1, stiffness: 460, damping: 34)
    private var switchOffSpring = Spring1D(position: 0, target: 0, stiffness: 460, damping: 34)
    private var switchOnLiftSpring = Spring1D(position: 0, target: 0, stiffness: 520, damping: 32)
    private var switchOffLiftSpring = Spring1D(position: 0, target: 0, stiffness: 520, damping: 32)
    private var contSliderLiftSpring = Spring1D(position: 0, target: 0, stiffness: 520, damping: 32)
    private var discSliderLiftSpring = Spring1D(position: 0, target: 0, stiffness: 520, damping: 32)

    // Scroll + live pointer tracking (press-state, drag-cancel, switch drag, slider scrub, text drag-selection)
    public var scroll = ScrollAxisState()
    private var trackingControlID: String? = nil
    private var isTrackingPointerInside: Bool = false
    /// Non-nil only while a control is pressed AND the pointer remains inside its hit bounds (authentic `NSButtonCell` tracking).
    public var pressedControlID: String? { isTrackingPointerInside ? trackingControlID : nil }
    /// Live behaviors exist only while pressed; `slider*`/`switch*` above stay the single owners of committed values.
    private var activeSlider: SliderBehavior? = nil
    private var activeSwitch: ToggleBehavior? = nil
    private var draggingFieldID: String? = nil

    // Cached hit rects for smooth drag, text selection & menu geometry
    private var continuousSliderRect: CGRect = .zero
    private var discreteSliderRect: CGRect = .zero
    private var sliderKnobWidthPt = SliderBehavior.defaultKnobWidthPt
    private var tickSliderKnobWidthPt = SliderBehavior.defaultKnobWidthPt
    private var switchThumbTravelPt = MacOSControls.switchThumbTravelPt
    private var switchOnRect: CGRect = .zero
    private var switchOffRect: CGRect = .zero
    private var popUpButtonRect: CGRect = .zero
    private var popUpMenuRect: CGRect = .zero
    private var primaryFieldRect: CGRect = .zero
    private var searchFieldRect: CGRect = .zero
    private var lastPrimaryLayout: TextEditorLayout? = nil
    private var lastSearchLayout: TextEditorLayout? = nil
    private var lastListClip: CGRect = .zero

    public var onSyncToSwiftUI: (() -> Void)?

    public init() {}

    public var effectiveIncreaseContrast: Bool {
        simIncreaseContrast || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    public var effectiveReduceMotion: Bool {
        simReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    public var effectiveReduceTransparency: Bool {
        simReduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
    public var effectiveDifferentiateWithoutColor: Bool {
        simDifferentiateWithoutColor || NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor
    }

    public func syncFromSwiftUI(model: SwiftUIComparisonModel) {
        guard syncWithSwiftUI else { return }
        let rm = effectiveReduceMotion
        switchOn = model.ctrlSwitchOn
        if rm { switchOnSpring.snap(to: switchOn ? 1 : 0) } else { switchOnSpring.animate(to: switchOn ? 1 : 0) }
        switchOff = model.ctrlSwitchOff
        if rm { switchOffSpring.snap(to: switchOff ? 1 : 0) } else { switchOffSpring.animate(to: switchOff ? 1 : 0) }
        checkboxA = model.ctrlCheckA ? .on : .off
        checkboxB = model.ctrlCheckB ? .on : .off
        radioSelected = model.ctrlRadio
        segmentedSelected = model.ctrlSegmented
        sliderContinuous = Float(model.ctrlSliderContinuous)
        sliderDiscreteStep = Int(round(model.ctrlSliderDiscrete))
        if let idx = Self.popUpOptions.firstIndex(of: model.ctrlPopUp) {
            popUpSelectedIndex = idx
        }
        stepperValue = model.ctrlStepper
        buttonClicks = model.ctrlButtonClicks
        if primaryField.text != model.ctrlTextPrimary {
            primaryField.setText(model.ctrlTextPrimary)
        }
        if searchField.text != model.ctrlTextSearch {
            searchField.setText(model.ctrlTextSearch)
        }
        isSpinnerAnimating = model.ctrlSpinnerAnimating
    }

    public func pushToSwiftUI(model: SwiftUIComparisonModel) {
        model.ctrlSimContrast = effectiveIncreaseContrast
        model.ctrlSimReduceMotion = effectiveReduceMotion
        model.ctrlSimReduceTransparency = effectiveReduceTransparency
        model.ctrlSimDifferentiate = effectiveDifferentiateWithoutColor
        model.ctrlSimInactive = simInactiveWindow
        guard syncWithSwiftUI else { return }
        model.ctrlSwitchOn = switchOn
        model.ctrlSwitchOff = switchOff
        model.ctrlCheckA = (checkboxA == .on)
        model.ctrlCheckB = (checkboxB == .on)
        model.ctrlRadio = radioSelected
        model.ctrlSegmented = segmentedSelected
        model.ctrlSliderContinuous = Double(sliderContinuous)
        model.ctrlSliderDiscrete = Double(sliderDiscreteStep)
        model.ctrlPopUp = Self.popUpOptions[max(0, min(Self.popUpOptions.count - 1, popUpSelectedIndex))]
        model.ctrlStepper = stepperValue
        model.ctrlButtonClicks = buttonClicks
        model.ctrlTextPrimary = primaryField.text
        model.ctrlTextSearch = searchField.text
        model.ctrlSpinnerAnimating = isSpinnerAnimating
    }

    public var activeEditor: TextEditorState? {
        switch focusedFieldID {
        case "ctrl_field_primary": return primaryField
        case "ctrl_field_search": return searchField
        default: return nil
        }
    }

    public func activeTextInputContext() -> ActiveTextInputContext? {
        guard let fid = focusedFieldID else { return nil }
        switch fid {
        case "ctrl_field_primary":
            guard let lay = lastPrimaryLayout else { return nil }
            return ActiveTextInputContext(id: fid, rectPt: primaryFieldRect, layout: lay, multiline: false)
        case "ctrl_field_search":
            guard let lay = lastSearchLayout else { return nil }
            return ActiveTextInputContext(id: fid, rectPt: searchFieldRect, layout: lay, multiline: false)
        default:
            return nil
        }
    }

    public func step(dt: Float) -> Bool {
        var active = false
        let rm = effectiveReduceMotion
        if rm {
            switchOnSpring.snap(to: switchOnSpring.target)
            switchOffSpring.snap(to: switchOffSpring.target)
            switchOnLiftSpring.snap(to: switchOnLiftSpring.target)
            switchOffLiftSpring.snap(to: switchOffLiftSpring.target)
            contSliderLiftSpring.snap(to: contSliderLiftSpring.target)
            discSliderLiftSpring.snap(to: discSliderLiftSpring.target)
        } else {
            if switchOnSpring.step(dt: dt) { active = true }
            if switchOffSpring.step(dt: dt) { active = true }
            if switchOnLiftSpring.step(dt: dt) { active = true }
            if switchOffLiftSpring.step(dt: dt) { active = true }
            if contSliderLiftSpring.step(dt: dt) { active = true }
            if discSliderLiftSpring.step(dt: dt) { active = true }
        }
        if scroll.step(dt: dt) { active = true }
        if windowToolbar.step(dt: dt, reduceMotion: rm) { active = true }
        if isSpinnerAnimating && !rm {
            spinnerPhase += dt
            active = true
        }
        return active
    }

    public func buildScene(
        ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        focusedID: String?,
        showCaret: Bool,
        isWindowActive: Bool = true,
        isSplitWithSwiftUI: Bool = true
    ) {
        let effContrast = effectiveIncreaseContrast
        let effReduceMotion = effectiveReduceMotion
        let effReduceTransp = effectiveReduceTransparency
        let effDiffColor = effectiveDifferentiateWithoutColor
        let effWindowActive = isWindowActive && !simInactiveWindow
        let prevPressed = ctx.pressedElementID
        if let pid = pressedControlID {
            ctx.pressedElementID = pid
        }
        defer { ctx.pressedElementID = prevPressed }

        ctx.withAccessibilityOverrides(increaseContrast: effContrast, reduceTransparency: effReduceTransp) {
            buildControlsContent(
                ctx: ctx,
                rect: rect,
                hoveredID: hoveredID,
                focusedID: focusedID,
                showCaret: showCaret,
                effContrast: effContrast,
                effReduceMotion: effReduceMotion,
                effReduceTransp: effReduceTransp,
                effDiffColor: effDiffColor,
                effWindowActive: effWindowActive,
                isSplitWithSwiftUI: isSplitWithSwiftUI
            )
        }
    }

    private func buildControlsContent(
        ctx: RenderContext,
        rect: CGRect,
        hoveredID: String?,
        focusedID: String?,
        showCaret: Bool,
        effContrast: Bool,
        effReduceMotion: Bool,
        effReduceTransp: Bool,
        effDiffColor: Bool,
        effWindowActive: Bool,
        isSplitWithSwiftUI: Bool
    ) {

        let m = MacOSControlMetrics(isLight: ctx.palette.isLight, isWindowActive: effWindowActive, increaseContrast: effContrast)
        let pad: CGFloat = 14.0
        let leftW = isSplitWithSwiftUI ? floor(rect.width * 0.5) : rect.width
        let leftArea = CGRect(x: rect.minX, y: rect.minY, width: leftW, height: rect.height)

        // Exact macOS System Settings neutral surface matching SwiftUI twin at 2026 Liquid Glass;
        // when scrubbing historical eras (< 3.99), let the livingBackdropFragment's 1984 stipple / 1997 Platinum / 2001 Aqua pinstripes shine through!
        if ctx.eraProgress >= 3.99 {
            ctx.addRect(leftArea, fill: ctx.palette.canvasBg, layer: .baseChrome)
        }
        if isSplitWithSwiftUI {
            ctx.addRect(CGRect(x: leftArea.maxX, y: rect.minY, width: 1, height: rect.height), fill: ctx.palette.borderStrong, layer: .overlay)
        }

        // Top comparison header strip: flush edge-to-edge Scope Bar in Snow Leopard & Yosemite, floating Liquid Glass pill in 2026!
        let ctrlSW = (!ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold)
            ? AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: .macOS)
            : (w84: Float(0), w97: Float(0), w01: Float(0), w07: Float(0), w12: Float(0), w14: Float(0), w26: Float(1))
        let isSnowHeader = ctrlSW.w07 > 0.45 && ctrlSW.w07 > ctrlSW.w14
        let isYosHeader = ctrlSW.w14 > 0.45 && ctrlSW.w14 >= ctrlSW.w07
        let isFlushHeader = isSnowHeader || isYosHeader
        let headerRect: CGRect = isFlushHeader
            ? CGRect(x: leftArea.minX, y: leftArea.minY - 8, width: max(180, leftArea.width), height: 38)
            : CGRect(x: leftArea.minX + 16, y: leftArea.minY + 6, width: max(180, leftArea.width - 32), height: 36)
        if isSnowHeader {
            ctx.addRect(headerRect, radiusPt: 0, fill: SIMD4<Float>(0.894, 0.894, 0.900, 1), fillBottom: SIMD4<Float>(0.812, 0.812, 0.820, 1), layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: headerRect.minX, y: headerRect.minY, width: headerRect.width, height: 1.0), fill: SIMD4<Float>(1, 1, 1, 0.75), layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: headerRect.minX, y: headerRect.maxY - 1.0, width: headerRect.width, height: 1.0), fill: SIMD4<Float>(0.494, 0.494, 0.510, 1), layer: .glassChrome, bypassStyleTransform: true)
        } else if isYosHeader {
            let yHdrTop = ctx.palette.isLight ? SIMD4<Float>(0.957, 0.957, 0.965, 1) : SIMD4<Float>(0.173, 0.176, 0.196, 1)
            let yHdrBot = ctx.palette.isLight ? SIMD4<Float>(0.914, 0.914, 0.925, 1) : SIMD4<Float>(0.145, 0.149, 0.169, 1)
            let yHdrRule = ctx.palette.isLight ? SIMD4<Float>(0.769, 0.769, 0.784, 1) : SIMD4<Float>(1, 1, 1, 0.11)
            ctx.addRect(headerRect, radiusPt: 0, fill: yHdrTop, fillBottom: yHdrBot, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: headerRect.minX, y: headerRect.maxY - 1.0, width: headerRect.width, height: 1.0), fill: yHdrRule, layer: .glassChrome, bypassStyleTransform: true)
        } else {
            if !effWindowActive || effReduceTransp {
                let flatFill = ctx.palette.isLight ? SIMD4<Float>(0.941, 0.941, 0.941, 1.0) : SIMD4<Float>(0.196, 0.196, 0.196, 1.0)
                let flatBord = effContrast ? ctx.palette.borderStrong : (ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24))
                ctx.addRect(headerRect, radiusPt: 18, fill: flatFill, border: flatBord, borderWidthPt: effContrast ? 1.0 : 0.5, layer: .glassChrome)
            } else {
                ctx.addSoftShadow(headerRect, radiusPt: 18, sigmaPt: 8, offsetYPt: 3, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.032 : 0.08), occluderOpaque: true, layer: .glassChrome)
                ctx.addLiquidGlass(headerRect, radiusPt: 18, border: effContrast ? ctx.palette.borderStrong : .zero, borderWidthPt: effContrast ? 1.0 : 0.0, layer: .glassChrome)
            }
        }
        ctx.drawSymbol("bolt.fill", centerXPt: Float(headerRect.minX + 20), centerYPt: Float(headerRect.midY), pointSize: 12.5, role: .semibold, color: isSnowHeader ? SIMD4(0.14, 0.14, 0.16, 0.92) : ctx.palette.accent, layer: .glassChrome)
        let headerTitleY = ctx.centeredTextOriginY(centerYPt: headerRect.midY, role: .semibold, sizePt: 13.5, applyTextScale: false)
        if isSnowHeader {
            ctx.drawText("ZeroKit Metal", xPt: Float(headerRect.minX + 32), yPt: headerTitleY + 0.9, role: .semibold, sizePt: 13.5, color: SIMD4(1, 1, 1, 0.68), layer: .glassChrome)
        }
        ctx.drawText("ZeroKit Metal", xPt: Float(headerRect.minX + 32), yPt: headerTitleY, role: .semibold, sizePt: 13.5, color: isSnowHeader ? SIMD4(0.125, 0.125, 0.135, 0.98) : ctx.palette.textPrimary, layer: .glassChrome)
        let subX = headerRect.minX + 128
        let syncBtnW: CGFloat = 102
        let eraBtnW: CGFloat = 68
        let hBtnInset: CGFloat = isFlushHeader ? 12 : 6
        let hBtnY: CGFloat = headerRect.midY - 12
        let syncRect = CGRect(x: headerRect.maxX - syncBtnW - hBtnInset, y: hBtnY, width: syncBtnW, height: 24)
        let eraBtnRect = CGRect(x: syncRect.minX - eraBtnW - 6, y: hBtnY, width: eraBtnW, height: 24)
        if eraBtnRect.minX - 10 - subX > 60 {
            let subTxt = isYosHeader
                ? "·  OS X 10.10 Yosemite  ·  1 NSView"
                : (isSnowHeader ? "·  OS X 10.6 Snow Leopard  ·  1 NSView" : "·  1:1 macOS 27  ·  1 NSView")
            let subY = ctx.centeredTextOriginY(centerYPt: headerRect.midY, role: .regular, sizePt: 11.5, applyTextScale: false)
            ctx.drawText(subTxt, xPt: Float(subX), yPt: subY, role: .regular, sizePt: 11.5, color: isSnowHeader ? SIMD4(0.28, 0.28, 0.30, 0.92) : ctx.palette.textSecondary, maxWidthPt: eraBtnRect.minX - 14 - subX, layer: .glassChrome)
        }
        let eraActive = ctx.eraProgress < AppleUIEra.identityThreshold
        ctx.eraButton(
            id: "btn_toggle_era",
            rect: eraBtnRect,
            label: "Eras",
            symbol: "clock.arrow.circlepath",
            style: eraActive ? .accent : .subtle,
            isSelected: eraActive,
            isHovered: hoveredID == "btn_toggle_era",
            accessibilityLabel: "Toggle 40-Year Apple UI Era Time-Slider",
            fontSizePt: 11,
            radiusPt: 12,
            layer: .glassChrome,
            zOrder: 65
        )
        ctx.eraButton(
            id: "ctrl_toggle_sync",
            rect: syncRect,
            label: "Link SwiftUI",
            symbol: "link",
            style: syncWithSwiftUI ? .accent : .subtle,
            isSelected: syncWithSwiftUI,
            isHovered: hoveredID == "ctrl_toggle_sync",
            accessibilityLabel: "Link Control State With Native SwiftUI Panel",
            fontSizePt: 11,
            radiusPt: 12,
            layer: .glassChrome,
            zOrder: 65
        )

        // Compact Accessibility & State Verification Strip (live 1-click toggles for all macOS AX modes!)
        let axBarY = headerRect.maxY + 6
        let axBarH: CGFloat = 24
        var axX = leftArea.minX + 16
        let axMaxX = leftArea.maxX - 14
        let axPills: [(id: String, title: String, active: Bool, w: CGFloat)] = [
            ("ctrl_ax_contrast", "Contrast", effContrast, 72),
            ("ctrl_ax_motion", "Reduce Motion", effReduceMotion, 102),
            ("ctrl_ax_transp", "Reduce Transp.", effReduceTransp, 106),
            ("ctrl_ax_labels", "On/Off", effDiffColor, 62),
            ("ctrl_ax_inactive", "Inactive", simInactiveWindow, 68)
        ]
        for pill in axPills {
            if axX + pill.w <= axMaxX {
                ctx.eraButton(
                    id: pill.id,
                    rect: CGRect(x: axX, y: axBarY, width: pill.w, height: axBarH),
                    label: pill.title,
                    style: pill.active ? .accent : .subtle,
                    isSelected: pill.active,
                    isHovered: hoveredID == pill.id,
                    role: .toggle,
                    fontSizePt: 10.5,
                    radiusPt: 12,
                    layer: .glassChrome,
                    zOrder: 65
                )
                axX += pill.w + 6
            }
        }

        let listClip = CGRect(x: leftArea.minX, y: axBarY + axBarH + 6, width: leftArea.width, height: max(120, leftArea.maxY - (axBarY + axBarH + 6)))
        lastListClip = listClip
        ctx.registerScrollZone(id: "ctrl_scroll", rectPt: listClip, isHorizontal: false)

        let contentW = min(520.0, max(260.0, listClip.width - pad * 2 - 12))
        let contentX = leftArea.minX + pad + 4
        let startY = listClip.minY + 8.0 - CGFloat(scroll.offset)
        var y = startY

        func sectionLabel(_ title: String) {
            ctx.drawText(title, xPt: Float(contentX), yPt: Float(y), role: .semibold, sizePt: 11.0, color: m.labelSecondary, clipPt: listClip, layer: .baseChrome)
            y += 18.0
        }

        // 1. BUTTONS
        sectionLabel("BUTTONS")
        var bx = contentX
        let b1 = ctx.eraMacPushButton(id: "ctrl_btn_primary", rect: CGRect(x: bx, y: y, width: 71, height: 24), title: "Primary", style: .borderedProminent, isHovered: hoveredID == "ctrl_btn_primary", isPressed: pressedControlID == "ctrl_btn_primary", isFocused: focusedID == "ctrl_btn_primary", isWindowActive: effWindowActive, clipPt: listClip)
        bx = b1.maxX + 10
        let b2 = ctx.eraMacPushButton(id: "ctrl_btn_secondary", rect: CGRect(x: bx, y: y, width: 89, height: 24), title: "Secondary", style: .bordered, isHovered: hoveredID == "ctrl_btn_secondary", isPressed: pressedControlID == "ctrl_btn_secondary", isFocused: focusedID == "ctrl_btn_secondary", isWindowActive: effWindowActive, clipPt: listClip)
        bx = b2.maxX + 10
        let b3 = ctx.eraMacPushButton(id: "ctrl_btn_delete", rect: CGRect(x: bx, y: y, width: 64, height: 24), title: "Delete", style: .destructiveProminent, isHovered: hoveredID == "ctrl_btn_delete", isPressed: pressedControlID == "ctrl_btn_delete", isFocused: focusedID == "ctrl_btn_delete", isWindowActive: effWindowActive, clipPt: listClip)
        bx = b3.maxX + 10
        let b4 = ctx.eraMacPushButton(id: "ctrl_btn_disabled", rect: CGRect(x: bx, y: y, width: 77, height: 24), title: "Disabled", style: .bordered, isEnabled: false, isWindowActive: effWindowActive, clipPt: listClip)
        if contentX + contentW - b4.maxX > 52 {
            ctx.drawText("Clicks: \(buttonClicks)", xPt: Float(b4.maxX + 12), yPt: Float(y + 5), role: .mono, sizePt: 11, color: m.labelSecondary, clipPt: listClip, layer: .baseChrome)
        }
        y += 42.0

        // 2. SWITCHES (macOS 27 54x24pt continuous pill track + 32x20pt thumb -> 50x31pt Liquid Glass LiftLayer lens!)
        sectionLabel("SWITCHES")
        var sx = contentX
        let sw1Pressed = (pressedControlID == "ctrl_sw_on" || activeSwitch?.id == "ctrl_sw_on")
        switchThumbTravelPt = ctx.eraMacSwitchThumbTravelPt
        let sw2Pressed = (pressedControlID == "ctrl_sw_off" || activeSwitch?.id == "ctrl_sw_off")
        switchOnRect = ctx.eraMacSwitch(
            id: "ctrl_sw_on",
            origin: CGPoint(x: sx, y: y),
            label: "Enabled",
            progress: switchOnSpring.position,
            liftProgress: effReduceMotion ? (sw1Pressed ? 1.0 : 0.0) : switchOnLiftSpring.position,
            isOn: switchOn,
            isPressed: sw1Pressed,
            isFocused: focusedID == "ctrl_sw_on",
            isWindowActive: effWindowActive,
            differentiateWithoutColor: effDiffColor,
            clipPt: listClip
        )
        sx = switchOnRect.maxX + 20
        switchOffRect = ctx.eraMacSwitch(
            id: "ctrl_sw_off",
            origin: CGPoint(x: sx, y: y),
            label: "Off",
            progress: switchOffSpring.position,
            liftProgress: effReduceMotion ? (sw2Pressed ? 1.0 : 0.0) : switchOffLiftSpring.position,
            isOn: switchOff,
            isPressed: sw2Pressed,
            isFocused: focusedID == "ctrl_sw_off",
            isWindowActive: effWindowActive,
            differentiateWithoutColor: effDiffColor,
            clipPt: listClip
        )
        sx = switchOffRect.maxX + 20
        if sx + 115 <= leftArea.maxX - 10 {
            _ = ctx.eraMacSwitch(
                id: "ctrl_sw_disabled",
                origin: CGPoint(x: sx, y: y),
                label: "Disabled",
                progress: 1.0,
                liftProgress: 0,
                isOn: true,
                isEnabled: false,
                isWindowActive: effWindowActive,
                differentiateWithoutColor: effDiffColor,
                clipPt: listClip
            )
        }
        y += 42.0

        // 3. CHECKBOXES & RADIOS
        sectionLabel("CHECKBOXES & RADIO GROUP")
        var cx = contentX
        let cb1 = ctx.eraMacCheckbox(id: "ctrl_cb_a", origin: CGPoint(x: cx, y: y), label: "Checked", state: checkboxA, isPressed: pressedControlID == "ctrl_cb_a", isFocused: focusedID == "ctrl_cb_a", isWindowActive: effWindowActive, clipPt: listClip)
        cx = cb1.maxX + 16
        let cb2 = ctx.eraMacCheckbox(id: "ctrl_cb_b", origin: CGPoint(x: cx, y: y), label: "Unchecked", state: checkboxB, isPressed: pressedControlID == "ctrl_cb_b", isFocused: focusedID == "ctrl_cb_b", isWindowActive: effWindowActive, clipPt: listClip)
        cx = cb2.maxX + 16
        let cb3 = ctx.eraMacCheckbox(id: "ctrl_cb_mixed", origin: CGPoint(x: cx, y: y), label: "Mixed", state: checkboxMixed, isPressed: pressedControlID == "ctrl_cb_mixed", isFocused: focusedID == "ctrl_cb_mixed", isWindowActive: effWindowActive, clipPt: listClip)
        cx = cb3.maxX + 16
        if cx + 75 <= leftArea.maxX - 10 {
            _ = ctx.eraMacCheckbox(id: "ctrl_cb_dis", origin: CGPoint(x: cx, y: y), label: "Disabled", state: .on, isEnabled: false, isWindowActive: effWindowActive, clipPt: listClip)
        }
        y += 28.0

        var rx = contentX
        let r1 = ctx.eraMacRadioButton(id: "ctrl_radio_0", origin: CGPoint(x: rx, y: y), label: "Option A", isSelected: radioSelected == 0, isPressed: pressedControlID == "ctrl_radio_0", isFocused: focusedID == "ctrl_radio_0", isWindowActive: effWindowActive, groupID: "ctrl_radio", clipPt: listClip)
        rx = r1.maxX + 18
        let r2 = ctx.eraMacRadioButton(id: "ctrl_radio_1", origin: CGPoint(x: rx, y: y), label: "Option B", isSelected: radioSelected == 1, isPressed: pressedControlID == "ctrl_radio_1", isFocused: focusedID == "ctrl_radio_1", isWindowActive: effWindowActive, groupID: "ctrl_radio", clipPt: listClip)
        rx = r2.maxX + 18
        _ = ctx.eraMacRadioButton(id: "ctrl_radio_2", origin: CGPoint(x: rx, y: y), label: "Option C", isSelected: radioSelected == 2, isPressed: pressedControlID == "ctrl_radio_2", isFocused: focusedID == "ctrl_radio_2", isWindowActive: effWindowActive, groupID: "ctrl_radio", clipPt: listClip)
        y += 36.0

        // 4. SEGMENTED CONTROL (Proportional macOS NSSegmentedControl — instant mouseUp commit + mouseDown press highlight!)
        sectionLabel("SEGMENTED CONTROL")
        let pressedSeg: Int? = {
            guard let p = pressedControlID, p.hasPrefix("ctrl_seg_"), let idx = Int(p.dropFirst("ctrl_seg_".count)) else { return nil }
            return idx
        }()
        let segW = min(296.0, contentW)
        _ = ctx.eraMacSegmentedControl(
            idPrefix: "ctrl_seg",
            rect: CGRect(x: contentX, y: y, width: segW, height: 24),
            segments: Self.segmentTitles,
            selectedIndex: segmentedSelected,
            pressedIndex: pressedSeg,
            isWindowActive: effWindowActive,
            clipPt: listClip
        )
        y += 42.0

        // 5. SLIDERS (6pt continuous track + 25x20pt Liquid Glass LiftLayer lens while dragging!)
        sectionLabel("SLIDERS")
        let sliderW = min(320.0, contentW - 58)
        let contDrag = (activeSlider?.id == "ctrl_slider_cont")
        let discDrag = (activeSlider?.id == "ctrl_slider_tick")
        sliderKnobWidthPt = ctx.eraMacSliderKnobWidthPt()
        tickSliderKnobWidthPt = ctx.eraMacSliderKnobWidthPt(hasTicks: true)
        continuousSliderRect = ctx.eraMacSlider(
            id: "ctrl_slider_cont",
            rect: CGRect(x: contentX, y: y, width: sliderW, height: 16),
            value: sliderContinuous,
            tickCount: 0,
            isDragging: contDrag,
            liftProgress: effReduceMotion ? (contDrag ? 1.0 : 0.0) : contSliderLiftSpring.position,
            isFocused: focusedID == "ctrl_slider_cont",
            isWindowActive: effWindowActive,
            clipPt: listClip
        )
        ctx.drawText(String(format: "%.0f%%", sliderContinuous * 100), xPt: Float(continuousSliderRect.maxX + 12), yPt: Float(y + 1), role: .mono, sizePt: 11.5, color: m.labelSecondary, clipPt: listClip, layer: .baseChrome)
        y += 28.0

        discreteSliderRect = ctx.eraMacSlider(
            id: "ctrl_slider_tick",
            rect: CGRect(x: contentX, y: y, width: sliderW, height: 16),
            value: Float(sliderDiscreteStep) / 5.0,
            tickCount: 6,
            isDragging: discDrag,
            liftProgress: effReduceMotion ? (discDrag ? 1.0 : 0.0) : discSliderLiftSpring.position,
            isFocused: focusedID == "ctrl_slider_tick",
            isWindowActive: effWindowActive,
            clipPt: listClip
        )
        ctx.drawText("Step \(sliderDiscreteStep)", xPt: Float(discreteSliderRect.maxX + 12), yPt: Float(y + 1), role: .mono, sizePt: 11.5, color: m.labelSecondary, clipPt: listClip, layer: .baseChrome)
        y += 38.0

        // 6. POP-UP BUTTON & STEPPER
        sectionLabel("POP-UP MENU & STEPPER")
        popUpButtonRect = CGRect(x: contentX, y: y, width: 156, height: 24)
        let selTitle = Self.popUpOptions[max(0, min(Self.popUpOptions.count - 1, popUpSelectedIndex))]
        _ = ctx.eraMacPopUpButton(
            id: "ctrl_popup",
            rect: popUpButtonRect,
            selectedTitle: selTitle,
            isHovered: hoveredID == "ctrl_popup",
            isOpen: isPopUpMenuOpen || pressedControlID == "ctrl_popup",
            isWindowActive: effWindowActive,
            clipPt: listClip
        )
        let stepperHalf: Int? = (pressedControlID == "ctrl_stepper_inc") ? 1 : ((pressedControlID == "ctrl_stepper_dec") ? -1 : nil)
        _ = ctx.eraMacStepper(
            idPrefix: "ctrl_stepper",
            origin: CGPoint(x: popUpButtonRect.maxX + 24, y: y),
            label: "Value: \(stepperValue)",
            pressedHalf: stepperHalf,
            isWindowActive: effWindowActive,
            clipPt: listClip
        )
        y += 42.0

        // 7. TEXT FIELDS (.roundedBorder with full caret hit-testing, drag/double/triple-click selection & crisp 3pt focus ring)
        sectionLabel("TEXT FIELDS")
        let fieldW = min(190.0, floor((contentW - 12) * 0.5))
        primaryFieldRect = CGRect(x: contentX, y: y, width: fieldW, height: 24)
        lastPrimaryLayout = drawMacTextField(ctx: ctx, id: "ctrl_field_primary", rect: primaryFieldRect, editor: &primaryField, placeholder: "Placeholder...", isFocused: focusedFieldID == "ctrl_field_primary", showCaret: showCaret, isWindowActive: effWindowActive, metrics: m, clipPt: listClip)

        searchFieldRect = CGRect(x: primaryFieldRect.maxX + 12, y: y, width: fieldW, height: 24)
        lastSearchLayout = drawMacTextField(ctx: ctx, id: "ctrl_field_search", rect: searchFieldRect, editor: &searchField, placeholder: "Search controls...", isFocused: focusedFieldID == "ctrl_field_search", showCaret: showCaret, isWindowActive: effWindowActive, metrics: m, clipPt: listClip)
        y += 42.0

        // 8. PROGRESS INDICATORS (8pt Determinate Bar + 8-Spoke SDF Spinner — paused by default for 0 Hz idle!)
        sectionLabel("PROGRESS INDICATORS")
        let progW = min(240.0, contentW - 130)
        ctx.eraMacProgressBar(rect: CGRect(x: contentX, y: y + 4, width: progW, height: 16), progress: sliderContinuous, isWindowActive: effWindowActive, clipPt: listClip)
        if isSpinnerAnimating && !effReduceMotion {
            ctx.addMacSpinner(CGRect(x: contentX + progW + 18, y: y + 4, width: 16, height: 16), phaseSeconds: spinnerPhase, clipPt: listClip)
        } else {
            ctx.drawSymbol("pause.circle", centerXPt: Float(contentX + progW + 26), centerYPt: Float(y + 12), pointSize: 13.5, role: .regular, color: m.labelSecondary, clipPt: listClip, layer: .baseChrome)
        }
        _ = ctx.eraMacPushButton(
            id: "ctrl_toggle_spin",
            rect: CGRect(x: contentX + progW + 46, y: y, width: 64, height: 24),
            title: isSpinnerAnimating ? "Pause" : "Spin",
            style: .bordered,
            isHovered: hoveredID == "ctrl_toggle_spin",
            isPressed: pressedControlID == "ctrl_toggle_spin",
            isWindowActive: effWindowActive,
            clipPt: listClip
        )
        y += 44.0

        // 9. WINDOW TOOLBAR (1:1 macOS 27 Liquid Glass Component — responds live to Inactive / RT / Contrast / Motion!)
        sectionLabel("WINDOW TOOLBAR (1:1 MACOS 27 GLASS)")
        let tbStageRect = CGRect(x: contentX, y: y, width: contentW, height: 56)
        let tbStageBg = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(30.0 / 255.0, 30.0 / 255.0, 30.0 / 255.0, 1)
        let tbStageBord = ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.09)
        ctx.addRect(tbStageRect, radiusPt: 14, fill: tbStageBg, border: tbStageBord, borderWidthPt: 0.75, clipPt: listClip, layer: .baseChrome)
        let prevWinKey = ctx.isWindowKey
        ctx.isWindowKey = effWindowActive
        _ = windowToolbar.draw(
            into: ctx,
            viewportPt: CGSize(width: tbStageRect.width, height: 52),
            originPt: CGPoint(x: tbStageRect.minX, y: tbStageRect.minY + 2),
            hoveredID: hoveredID,
            focusedID: focusedID,
            pressedID: pressedControlID,
            reduceMotion: effReduceMotion,
            clipPt: listClip.intersection(tbStageRect),
            zOrderBase: 20
        )
        ctx.isWindowKey = prevWinKey
        y += 68.0

        // Update scroll extents + native overlay scrollbar if window is short
        let totalH = Float(y - startY) + 18.0
        scroll.updateExtents(content: totalH, viewport: Float(listClip.height))
        if scroll.maxOffset > 2 {
            ctx.scrollbar(
                id: "sb_lab11_controls",
                trackRect: CGRect(x: leftArea.maxX - 10, y: listClip.minY + 6, width: 6, height: max(40, listClip.height - 12)),
                contentExtent: totalH,
                viewportExtent: Float(listClip.height),
                scrollOffset: scroll.offset,
                layer: .overlay
            )
        }

        // Real floating macOS 27 Liquid Glass Pop-Up Menu (aligns selected item directly over button, pure Apple Regular Glass!)
        if isPopUpMenuOpen {
            let itemH: CGFloat = 22.0
            let menuPad: CGFloat = 5.0
            let maxOptW = Self.popUpOptions.map { CGFloat(ctx.atlas.measureWidth(text: $0, role: .regular, sizePt: 13.0)) }.max() ?? 90.0
            let menuW = max(136.0, ceil(maxOptW) + 46.0)
            let menuH = CGFloat(Self.popUpOptions.count) * itemH + menuPad * 2
            // Authentic macOS NSPopUpButton pulls OVER the button so the selected item sits on the exact same baseline!
            let idealY = popUpButtonRect.minY + (popUpButtonRect.height - itemH) * 0.5 - menuPad - CGFloat(popUpSelectedIndex) * itemH
            let menuY = max(rect.minY + 8.0, min(rect.maxY - menuH - 8.0, idealY))
            let idealX = popUpButtonRect.minX - 10.0
            let menuX = max(leftArea.minX + 6.0, min(leftArea.maxX - menuW - 6.0, idealX))
            popUpMenuRect = CGRect(x: menuX, y: menuY, width: menuW, height: menuH)

            let isHistMenu = !ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold
            let menuSW = AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: ctx.eraTimeline)
            let useSnowMenu = isHistMenu && menuSW.w07 > 0.35 && menuSW.w07 > menuSW.w14 && ctx.eraTimeline == .macOS
            let useYosMenu = isHistMenu && menuSW.w14 > 0.45 && menuSW.w14 >= menuSW.w07 && ctx.eraTimeline == .macOS
            if useSnowMenu {
                ctx.addSoftShadow(popUpMenuRect, radiusPt: 5, sigmaPt: 14, offsetYPt: 6, color: SIMD4<Float>(0, 0, 0, 0.28), layer: .overlay)
                ctx.addRect(
                    popUpMenuRect,
                    radiusPt: 5,
                    fill: SIMD4<Float>(1.0, 1.0, 1.0, 0.96),
                    fillBottom: SIMD4<Float>(0.965, 0.969, 0.980, 0.96),
                    border: SIMD4<Float>(0, 0, 0, 0.24),
                    borderWidthPt: 0.65,
                    layer: .overlay,
                    bypassStyleTransform: true
                )
            } else if useYosMenu {
                ctx.addSoftShadow(popUpMenuRect, radiusPt: 5, sigmaPt: 14, offsetYPt: 6, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.26 : 0.48), occluderOpaque: true, layer: .overlay)
                ctx.addLiquidGlass(
                    popUpMenuRect,
                    radiusPt: 5,
                    tint: ctx.palette.isLight ? SIMD4<Float>(0.97, 0.97, 0.98, 0.86) : SIMD4<Float>(0.115, 0.122, 0.142, 0.54),
                    border: ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.16) : SIMD4<Float>(1, 1, 1, 0.18),
                    borderWidthPt: 0.6,
                    layer: .overlay
                )
            } else {
                ctx.addSoftShadow(popUpMenuRect, radiusPt: 14, sigmaPt: 20, offsetYPt: 10, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.16 : 0.44), occluderOpaque: true, layer: .overlay)
                // Pure Apple Regular Liquid Glass (`tint: nil`, `border: nil` unless High Contrast) — 1:1 with macOS 27 NSMenu!
                ctx.addLiquidGlass(
                    popUpMenuRect,
                    radiusPt: 14,
                    tint: nil,
                    border: effContrast ? m.highContrastBorder : nil,
                    borderWidthPt: effContrast ? 1.0 : 0.0,
                    layer: .overlay
                )
            }
            let flatHistMenu = useSnowMenu || useYosMenu
            let glassLabel = ctx.glassInk(.primary)
            for (i, option) in Self.popUpOptions.enumerated() {
                let itemID = "ctrl_popup_item_\(i)"
                let rowR = CGRect(x: popUpMenuRect.minX + (flatHistMenu ? 0 : menuPad), y: popUpMenuRect.minY + menuPad + CGFloat(i) * itemH, width: menuW - (flatHistMenu ? 0 : menuPad * 2), height: itemH)
                let isHov = (hoveredID == itemID)
                let isSel = (i == popUpSelectedIndex)
                if isHov {
                    if useSnowMenu {
                        ctx.addRect(rowR, radiusPt: 0, fill: SIMD4<Float>(0.361, 0.639, 0.976, 1.0), fillBottom: SIMD4<Float>(0.114, 0.424, 0.902, 1.0), layer: .overlay, bypassStyleTransform: true)
                    } else if useYosMenu {
                        ctx.addRect(rowR, radiusPt: 0, fill: SIMD4<Float>(0.0, 0.478, 1.0, 1.0), layer: .overlay, bypassStyleTransform: true)
                    } else {
                        ctx.addRect(rowR, radiusPt: 9.0, fill: m.accentBlue, continuous: true, layer: .overlay)
                    }
                }
                let yosTxt = ctx.palette.isLight ? SIMD4<Float>(0.08, 0.08, 0.10, 0.96) : SIMD4<Float>(1, 1, 1, 0.95)
                let txtCol = isHov ? SIMD4<Float>(1, 1, 1, 0.98) : (useSnowMenu ? SIMD4<Float>(0.08, 0.08, 0.10, 0.96) : (useYosMenu ? yosTxt : glassLabel.color))
                let vib: GlyphVibrancy = (isHov || flatHistMenu) ? .none : glassLabel.vibrancy
                let xPad: CGFloat = flatHistMenu ? menuPad : 0
                if isSel {
                    ctx.drawSymbol("checkmark", centerXPt: Float(rowR.minX + xPad + 11), centerYPt: Float(rowR.midY), pointSize: 10.5, role: .semibold, color: txtCol, layer: .overlay, vibrancy: vib)
                }
                let rowTextY = ctx.centeredTextOriginY(centerYPt: rowR.midY, role: .regular, sizePt: 13.0, applyTextScale: false)
                ctx.drawText(option, xPt: Float(rowR.minX + xPad + 22), yPt: rowTextY, role: .regular, sizePt: 13.0, color: txtCol, layer: .overlay, vibrancy: vib)
                ctx.registerHit(HitRegion(id: itemID, rectPt: rowR, zOrder: 320, role: .button, label: option, isSelected: isSel))
            }
        } else {
            popUpMenuRect = .zero
        }
    }

    private func drawMacTextField(
        ctx: RenderContext,
        id: String,
        rect: CGRect,
        editor: inout TextEditorState,
        placeholder: String,
        isFocused: Bool,
        showCaret: Bool,
        isWindowActive: Bool,
        metrics m: MacOSControlMetrics,
        clipPt: CGRect
    ) -> TextEditorLayout {
        let layout = TextEditorLayout.compute(
            text: editor.text,
            atlas: ctx.atlas,
            role: .regular,
            fontSizePt: 13.0,
            lineHeightPt: 17.0,
            maxWidthPt: max(40, Float(rect.width - 16)),
            multiline: false
        )
        // Exact macOS 27 .roundedBorder TextField (or authentic 1984/1997/2001/2009/2014 field when scrubbing eras!)
        let isHistorical = !ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold
        let sw = AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: ctx.eraTimeline)
        let isSnowSearch = isHistorical && sw.w07 > 0.45 && ctx.eraTimeline == .macOS && id == "ctrl_field_search"
        // Standard NSTextField had sharp 0pt corners from 1984 through Yosemite 2014; 10.6 NSSearchField is a full capsule pill!
        let fieldR: Float = isSnowSearch ? Float(rect.height * 0.5) : (!isHistorical ? 6.0 : (6.0 * sw.w26))
        let fieldMat: Float = (isHistorical && (sw.w01 + sw.w97) > 0.4) ? 5.0 : 0.0
        if isFocused && isWindowActive {
            let focusCol = isHistorical ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.55) : m.focusRing
            ctx.addRect(rect.insetBy(dx: -3.5, dy: -3.5), radiusPt: fieldR + 3.5, fill: .zero, border: focusCol, borderWidthPt: 3.5, continuous: !isHistorical, clipPt: clipPt, layer: .baseChrome, bypassStyleTransform: isHistorical)
        } else {
            let bCol: SIMD4<Float>
            if isHistorical {
                bCol = sw.w84 > 0.45 ? SIMD4<Float>(0, 0, 0, 1) : (sw.w97 > 0.45 ? SIMD4<Float>(0.22, 0.22, 0.24, 0.95) : (sw.w07 > 0.45 ? SIMD4<Float>(0.557, 0.557, 0.580, 0.96) : ctx.palette.borderStrong))
            } else {
                bCol = m.fieldBorder
            }
            ctx.addRect(
                rect.insetBy(dx: -1.0, dy: -1.0),
                radiusPt: fieldR + 1.0,
                fill: .zero,
                border: bCol,
                borderWidthPt: sw.w84 > 0.45 ? 1.25 : 1.0,
                continuous: !isHistorical,
                clipPt: clipPt,
                layer: .baseChrome,
                bypassStyleTransform: isHistorical
            )
        }
        let fieldFill = isHistorical ? (ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : m.fieldBg) : m.fieldBg
        ctx.addRect(
            rect,
            radiusPt: fieldR,
            fill: fieldFill,
            continuous: !isHistorical,
            clipPt: clipPt,
            layer: .baseChrome,
            materialTag: fieldMat,
            bypassStyleTransform: isHistorical
        )
        if isHistorical && sw.w07 > 0.05 && ctx.eraTimeline == .macOS {
            // Crisp 10.6 recessed inner top shadow + darker top border edge so NSTextField & NSSearchField look carved into the canvas!
            let innerInset: CGFloat = isSnowSearch ? 5.0 : 0.0
            ctx.addRect(
                CGRect(x: rect.minX + innerInset, y: rect.minY, width: rect.width - innerInset * 2, height: 2.2),
                radiusPt: isSnowSearch ? 1.2 : 0,
                fill: SIMD4<Float>(0, 0, 0, 0.18 * sw.w07),
                fillBottom: SIMD4<Float>(0, 0, 0, 0.0),
                clipPt: clipPt,
                layer: .baseChrome,
                bypassStyleTransform: true
            )
            if !isSnowSearch {
                ctx.addRect(CGRect(x: rect.minX - 1, y: rect.minY - 1, width: rect.width + 2, height: 1.0), fill: SIMD4<Float>(0.471, 0.471, 0.494, 0.95 * sw.w07), clipPt: clipPt, layer: .baseChrome, bypassStyleTransform: true)
            } else {
                ctx.drawSymbol("magnifyingglass", centerXPt: Float(rect.minX + 13.0), centerYPt: Float(rect.midY), pointSize: 10.5, role: .semibold, color: SIMD4<Float>(0.42, 0.42, 0.46, 0.90 * sw.w07), clipPt: clipPt, layer: .baseChrome)
            }
        }

        let leftTextPad: CGFloat = isSnowSearch ? 24.0 : 7.0
        let innerClip = CGRect(x: rect.minX + leftTextPad, y: rect.minY + 2, width: max(10, rect.width - leftTextPad - 7), height: rect.height - 4).intersection(clipPt)
        let innerW = max(20, Float(rect.width - leftTextPad - 9))
        let caretPrefix = String(editor.text.utf16.prefix(editor.caretUTF16)) ?? ""
        let caretW = Float(ctx.atlas.measureWidth(text: caretPrefix, role: .regular, sizePt: 13.0))
        if isFocused {
            if caretW - editor.scrollX > innerW - 4 {
                editor.scrollX = caretW - innerW + 4
            } else if caretW - editor.scrollX < 0 {
                editor.scrollX = max(0, caretW - 4)
            }
        } else if editor.scrollX != 0 {
            editor.scrollX = 0
        }
        let scrollX = editor.scrollX
        let textX = Float(rect.minX + leftTextPad + 1) - scrollX
        let textY = ctx.centeredTextOriginY(centerYPt: rect.midY, role: .regular, sizePt: 13.0, applyTextScale: false)
        if editor.text.isEmpty {
            ctx.drawText(placeholder, xPt: Float(rect.minX + leftTextPad + 1), yPt: textY, role: .regular, sizePt: 13.0, color: m.labelSecondary, maxWidthPt: max(20, rect.width - leftTextPad - 10), clipPt: innerClip, layer: .baseChrome)
        } else {
            // Exact macOS selection highlight (#3F638B dark / #BAD6FB light; graphite when inactive!)
            if isFocused && !editor.selectionUTF16.isEmpty {
                let s0 = String(editor.text.utf16.prefix(editor.selectionUTF16.lowerBound)) ?? ""
                let s1 = String(editor.text.utf16.prefix(editor.selectionUTF16.upperBound)) ?? ""
                let x0 = Float(ctx.atlas.measureWidth(text: s0, role: .regular, sizePt: 13.0))
                let x1 = Float(ctx.atlas.measureWidth(text: s1, role: .regular, sizePt: 13.0))
                let selR = CGRect(x: CGFloat(textX + x0), y: rect.minY + 3.5, width: max(2, CGFloat(x1 - x0)), height: rect.height - 7.0)
                ctx.addRect(selR, radiusPt: 1.5, fill: m.selectionBg, clipPt: innerClip, layer: .baseChrome)
            }
            ctx.drawText(editor.text, xPt: textX, yPt: textY, role: .regular, sizePt: 13.0, color: m.labelPrimary, clipPt: innerClip, layer: .baseChrome)
        }

        if isFocused && isWindowActive && showCaret && editor.selectionUTF16.isEmpty {
            let cx = textX + caretW
            ctx.addRect(CGRect(x: CGFloat(cx), y: rect.minY + 4, width: 1.5, height: rect.height - 8), radiusPt: 0.75, fill: m.accentBlue, clipPt: innerClip, layer: .baseChrome)
        }

        ctx.registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: 25,
            role: .textField,
            label: placeholder,
            value: editor.text
        ))
        return layout
    }

    // MARK: - Pointer & Action Handling (Authentic AppKit Press-Tracking, LiftLayer Glass & Full Text Selection)

    public func handlePointerDown(
        pointPt: CGPoint,
        scene: RenderScene?,
        clickCount: Int = 1,
        modifiers: KeyModifiers = [],
        atlas: GlyphAtlas? = nil
    ) -> Bool {
        // 1. Floating Pop-Up Menu takes top priority
        if isPopUpMenuOpen {
            if let hit = scene?.hitTest(pointPt: pointPt), hit.id.hasPrefix("ctrl_popup_item_"),
               let idx = Int(hit.id.dropFirst("ctrl_popup_item_".count)) {
                popUpSelectedIndex = max(0, min(Self.popUpOptions.count - 1, idx))
                isPopUpMenuOpen = false
                onSyncToSwiftUI?()
                return true
            }
            isPopUpMenuOpen = false
            return true
        }

        // Direct scrolled-body controls (sliders, switches, text fields) must only respond inside `lastListClip`
        // so scrolled-off widgets behind the header or AX toggle strip can never steal clicks.
        if lastListClip.contains(pointPt) {
            // 2. Sliders: immediate jump + Liquid Glass LiftLayer + continuous drag scrub
            if beginSlider(SliderBehavior(id: "ctrl_slider_cont", value: sliderContinuous, knobWidthPt: sliderKnobWidthPt), at: pointPt)
                || beginSlider(SliderBehavior(id: "ctrl_slider_tick", value: Float(sliderDiscreteStep), range: 0...5, step: 1, knobWidthPt: tickSliderKnobWidthPt), at: pointPt) {
                return true
            }

            // 3. Switches: Liquid Glass LiftLayer lens + horizontal drag-to-toggle just like NSSwitch
            if beginSwitch(ToggleBehavior(id: "ctrl_sw_on", isOn: switchOn), at: pointPt)
                || beginSwitch(ToggleBehavior(id: "ctrl_sw_off", isOn: switchOff), at: pointPt) {
                return true
            }

            cancelLiveDrag()

            // 4. TextFields: exact character hit-testing, click-drag selection, double-click word select, triple-click select-all!
            if primaryFieldRect.contains(pointPt) {
                beginFieldSelection(fieldID: "ctrl_field_primary", rect: primaryFieldRect, layout: lastPrimaryLayout, editor: &primaryField, pointPt: pointPt, clickCount: clickCount, modifiers: modifiers, atlas: atlas)
                return true
            }
            if searchFieldRect.contains(pointPt) {
                beginFieldSelection(fieldID: "ctrl_field_search", rect: searchFieldRect, layout: lastSearchLayout, editor: &searchField, pointPt: pointPt, clickCount: clickCount, modifiers: modifiers, atlas: atlas)
                return true
            }
        }
        cancelLiveDrag()
        focusedFieldID = nil
        draggingFieldID = nil

        // 5. Pop-Up Button (opens on mouseDown like NSPopUpButton) & press-tracked controls (fire on mouseUp inside bounds)
        if let hit = scene?.hitTest(pointPt: pointPt), (hit.id.hasPrefix("ctrl_") || hit.id.hasPrefix("toolbar.tab.")) {
            if hit.id == "ctrl_popup" {
                isPopUpMenuOpen = true
                return true
            }
            if hit.isEnabled {
                trackingControlID = hit.id
                isTrackingPointerInside = true
                return true
            }
        }
        return false
    }

    private func beginFieldSelection(
        fieldID: String,
        rect: CGRect,
        layout: TextEditorLayout?,
        editor: inout TextEditorState,
        pointPt: CGPoint,
        clickCount: Int,
        modifiers: KeyModifiers,
        atlas: GlyphAtlas?
    ) {
        let wasFocused = (focusedFieldID == fieldID)
        focusedFieldID = fieldID
        draggingFieldID = fieldID
        let off: Int
        if let layout, let atlas {
            let localPt = CGPoint(x: pointPt.x - rect.minX - 8.0 + CGFloat(editor.scrollX), y: max(0, pointPt.y - rect.minY - 3.5))
            off = layout.utf16Offset(atLocalPoint: localPt, atlas: atlas)
        } else {
            off = editor.text.utf16.count
        }
        if clickCount >= 3 {
            editor.setSelection(utf16Range: 0..<editor.text.utf16.count, anchor: 0)
            draggingFieldID = nil
        } else if clickCount == 2 {
            editor.selectWord(atUTF16: off)
            draggingFieldID = nil
        } else if modifiers.contains(.shift) && wasFocused {
            let anchor = editor.selectionAnchorUTF16
            editor.setSelection(utf16Range: min(anchor, off)..<max(anchor, off), anchor: anchor)
        } else {
            editor.setSelection(utf16Range: off..<off, anchor: off)
        }
    }

    public func handlePointerDrag(pointPt: CGPoint, scene: RenderScene? = nil, atlas: GlyphAtlas? = nil) {
        if let fid = draggingFieldID, let atlas {
            if fid == "ctrl_field_primary", let lay = lastPrimaryLayout {
                let localPt = CGPoint(x: pointPt.x - primaryFieldRect.minX - 8.0 + CGFloat(primaryField.scrollX), y: 8.0)
                let off = lay.utf16Offset(atLocalPoint: localPt, atlas: atlas)
                let anchor = primaryField.selectionAnchorUTF16
                primaryField.setSelection(utf16Range: min(anchor, off)..<max(anchor, off), anchor: anchor)
                return
            }
            if fid == "ctrl_field_search", let lay = lastSearchLayout {
                let localPt = CGPoint(x: pointPt.x - searchFieldRect.minX - 8.0 + CGFloat(searchField.scrollX), y: 8.0)
                let off = lay.utf16Offset(atLocalPoint: localPt, atlas: atlas)
                let anchor = searchField.selectionAnchorUTF16
                searchField.setSelection(utf16Range: min(anchor, off)..<max(anchor, off), anchor: anchor)
                return
            }
        }
        if let slider = activeSlider {
            if activeSlider?.handlePointerDrag(to: pointPt, trackRect: sliderRect(slider.id), snapToStep: slider.id == "ctrl_slider_tick") == true {
                publishActiveSlider()
            }
            return
        }
        if let id = activeSwitch?.id {
            activeSwitch?.handlePointerDrag(to: pointPt, travelPt: switchThumbTravelPt)
            if let progress = activeSwitch?.dragProgress {
                isTrackingPointerInside = true
                if id == "ctrl_sw_on" { switchOnSpring.snap(to: progress) } else { switchOffSpring.snap(to: progress) }
            } else {
                isTrackingPointerInside = switchRect(id).contains(pointPt)
            }
            return
        }
        if let tid = trackingControlID, let scene {
            // Authentic AppKit NSButtonCell tracking: unhighlight immediately when pointer leaves control,
            // and re-highlight if pointer re-enters while mouse remains held!
            isTrackingPointerInside = (scene.hitTest(pointPt: pointPt)?.id == tid)
        }
    }

    /// Rolls back the slider or switch being dragged, or releases a pressed button; the eventual pointer-up then
    /// commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        guard activeSlider != nil || activeSwitch != nil || trackingControlID != nil || draggingFieldID != nil else { return false }
        cancelTracking()
        return true
    }

    /// Escape cancels a live drag first, then closes an open pop-up menu.
    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        guard event.keyCode == 53 else { return false }
        if cancelLiveDrag() { return true }
        guard isPopUpMenuOpen else { return false }
        isPopUpMenuOpen = false
        return true
    }

    public func cancelTracking() {
        trackingControlID = nil
        isTrackingPointerInside = false
        draggingFieldID = nil
        endSlider(cancelled: true)
        activeSwitch = nil
        contSliderLiftSpring.snap(to: 0.0)
        discSliderLiftSpring.snap(to: 0.0)
        switchOnLiftSpring.snap(to: 0.0)
        switchOffLiftSpring.snap(to: 0.0)
        switchOnSpring.snap(to: switchOn ? 1.0 : 0.0)
        switchOffSpring.snap(to: switchOff ? 1.0 : 0.0)
    }

    public func handlePointerUp(pointPt: CGPoint, scene: RenderScene?) {
        if draggingFieldID != nil {
            draggingFieldID = nil
            return
        }
        if activeSlider != nil {
            endSlider(cancelled: false)
            return
        }
        if var toggle = activeSwitch {
            activeSwitch = nil
            trackingControlID = nil
            isTrackingPointerInside = false
            let releasedInside = switchRect(toggle.id).contains(pointPt) || scene?.hitTest(pointPt: pointPt)?.id == toggle.id
            // Like NSSwitch, a press that never became a drag only toggles when released over the control.
            toggle.handlePointerUp(cancelled: !toggle.isDragging && !releasedInside)
            if toggle.id == "ctrl_sw_on" {
                switchOn = toggle.isOn
                settle(&switchOnSpring, to: switchOn ? 1 : 0)
                settle(&switchOnLiftSpring, to: 0)
            } else {
                switchOff = toggle.isOn
                settle(&switchOffSpring, to: switchOff ? 1 : 0)
                settle(&switchOffLiftSpring, to: 0)
            }
            onSyncToSwiftUI?()
            return
        }
        if let pid = trackingControlID {
            trackingControlID = nil
            isTrackingPointerInside = false
            // Authentic AppKit tracking: trigger action ONLY if pointer released inside the control!
            if let hit = scene?.hitTest(pointPt: pointPt), hit.id == pid {
                fireControlAction(id: pid)
            }
        }
    }

    private func sliderRect(_ id: String) -> CGRect { id == "ctrl_slider_cont" ? continuousSliderRect : discreteSliderRect }
    private func switchRect(_ id: String) -> CGRect { id == "ctrl_sw_on" ? switchOnRect : switchOffRect }

    private func settle(_ spring: inout Spring1D, to target: Float) {
        if effectiveReduceMotion { spring.snap(to: target) } else { spring.animate(to: target) }
    }

    private func beginSlider(_ candidate: SliderBehavior, at pointPt: CGPoint) -> Bool {
        // A repeated pointer-down continues the live drag, keeping its original rollback value.
        var slider = if let live = activeSlider, live.id == candidate.id { live } else { candidate }
        let isTick = slider.id == "ctrl_slider_tick"
        guard slider.handlePointerDown(at: pointPt, trackRect: sliderRect(slider.id), viewportClip: lastListClip, hitPaddingX: 6, hitPaddingY: isTick ? 13 : 11, snapToStep: isTick) else { return false }
        if activeSlider?.id != slider.id { cancelLiveDrag() } // Another control's preview must not outlive its drag
        activeSlider = slider
        if isTick { settle(&discSliderLiftSpring, to: 1) } else { settle(&contSliderLiftSpring, to: 1) }
        publishActiveSlider()
        return true
    }

    private func publishActiveSlider() {
        guard let slider = activeSlider else { return }
        if slider.id == "ctrl_slider_cont" {
            sliderContinuous = slider.value
        } else {
            sliderDiscreteStep = Int(slider.value.rounded())
        }
        onSyncToSwiftUI?()
    }

    private func endSlider(cancelled: Bool) {
        guard let id = activeSlider?.id else { return }
        if activeSlider?.handlePointerUp(cancelled: cancelled) == .cancelled(valueChanged: true) {
            publishActiveSlider()
        }
        activeSlider = nil
        if id == "ctrl_slider_cont" { settle(&contSliderLiftSpring, to: 0) } else { settle(&discSliderLiftSpring, to: 0) }
    }

    private func beginSwitch(_ candidate: ToggleBehavior, at pointPt: CGPoint) -> Bool {
        var toggle = candidate
        guard toggle.handlePointerDown(at: pointPt, hitRect: switchRect(toggle.id), clipRect: lastListClip, hitPaddingPt: 0) else { return false }
        if activeSwitch?.id != toggle.id { cancelLiveDrag() }
        activeSwitch = toggle
        trackingControlID = toggle.id
        isTrackingPointerInside = true
        if toggle.id == "ctrl_sw_on" { settle(&switchOnLiftSpring, to: 1) } else { settle(&switchOffLiftSpring, to: 1) }
        return true
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        if id == "ctrl_sw_on" {
            switchOn.toggle()
            if effectiveReduceMotion { switchOnSpring.snap(to: switchOn ? 1.0 : 0.0) } else { switchOnSpring.animate(to: switchOn ? 1.0 : 0.0) }
            onSyncToSwiftUI?()
            return true
        }
        if id == "ctrl_sw_off" {
            switchOff.toggle()
            if effectiveReduceMotion { switchOffSpring.snap(to: switchOff ? 1.0 : 0.0) } else { switchOffSpring.animate(to: switchOff ? 1.0 : 0.0) }
            onSyncToSwiftUI?()
            return true
        }
        if id == "ctrl_popup" {
            isPopUpMenuOpen.toggle()
            return true
        }
        if id.hasPrefix("ctrl_popup_item_"), let idx = Int(id.dropFirst("ctrl_popup_item_".count)) {
            popUpSelectedIndex = max(0, min(Self.popUpOptions.count - 1, idx))
            isPopUpMenuOpen = false
            onSyncToSwiftUI?()
            return true
        }
        if id == "ctrl_field_primary" || id == "ctrl_field_search" {
            focusedFieldID = id
            return true
        }
        return fireControlAction(id: id)
    }

    @discardableResult
    public func handleSliderStep(actionID: String, delta: Int) -> Bool {
        if actionID == "ctrl_slider_cont" {
            sliderContinuous = max(0, min(1, sliderContinuous + Float(delta) * 0.05))
            onSyncToSwiftUI?()
            return true
        }
        if actionID == "ctrl_slider_disc" {
            sliderDiscreteStep = max(0, min(5, sliderDiscreteStep + delta))
            onSyncToSwiftUI?()
            return true
        }
        return false
    }

    @discardableResult
    private func fireControlAction(id: String) -> Bool {
        if windowToolbar.handleAction(id: id) {
            return true
        }
        if id == "ctrl_tb_sidebar", !windowToolbar.leadingGroups.isEmpty, !windowToolbar.leadingGroups[0].items.isEmpty {
            windowToolbar.leadingGroups[0].items[0].isSelected.toggle()
            return true
        }
        if id.hasPrefix("ctrl_seg_"), let idx = Int(id.dropFirst("ctrl_seg_".count)) {
            segmentedSelected = max(0, min(Self.segmentTitles.count - 1, idx))
            onSyncToSwiftUI?()
            return true
        }
        switch id {
        case "ctrl_toggle_sync":
            syncWithSwiftUI.toggle()
            if !syncWithSwiftUI { return true }
        case "ctrl_ax_contrast":
            simIncreaseContrast.toggle()
        case "ctrl_ax_motion":
            simReduceMotion.toggle()
        case "ctrl_ax_transp":
            simReduceTransparency.toggle()
        case "ctrl_ax_labels":
            simDifferentiateWithoutColor.toggle()
        case "ctrl_ax_inactive":
            simInactiveWindow.toggle()
        case "ctrl_btn_primary", "ctrl_btn_secondary", "ctrl_btn_delete":
            buttonClicks += 1
        case "ctrl_cb_a":
            checkboxA = (checkboxA == .on) ? .off : .on
        case "ctrl_cb_b":
            checkboxB = (checkboxB == .on) ? .off : .on
        case "ctrl_cb_mixed":
            checkboxMixed = MacCheckboxState(rawValue: (checkboxMixed.rawValue + 1) % 3) ?? .off
        case "ctrl_radio_0": radioSelected = 0
        case "ctrl_radio_1": radioSelected = 1
        case "ctrl_radio_2": radioSelected = 2
        case "ctrl_stepper_inc":
            stepperValue = min(100, stepperValue + 1)
        case "ctrl_stepper_dec":
            stepperValue = max(0, stepperValue - 1)
        case "ctrl_toggle_spin":
            isSpinnerAnimating.toggle()
        default:
            return false
        }
        onSyncToSwiftUI?()
        return true
    }
}
