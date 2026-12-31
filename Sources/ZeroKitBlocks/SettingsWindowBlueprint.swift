import CoreGraphics
import Foundation
import ZeroKitCore
#if canImport(ZeroKitUI)
import ZeroKitUI
#endif
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #13: Native macOS Settings / Preferences Window
/// with Live `Theme` Preset Swatch Gallery.
///
/// Built purely from `ZeroKitCore` (zero AppKit/UIKit/SwiftUI):
/// - Translucent Liquid Glass category sidebar (`General`, `Appearance`, `Performance`, `Accessibility`)
/// - Live `Theme` preset gallery rendered with `ctx.withTheme(preset)` so clicking any swatch
///   immediately restyles the entire window's palette, corner radii, and glass strength
/// - Grouped card sections with native switches, segmented controls, and draggable sliders
/// - Responsive compact-viewport layout (auto-collapses sidebar into top pill bar on narrow screens)
public final class SettingsWindowBlueprint {
    public enum Category: String, CaseIterable, Sendable {
        case general = "General"
        case appearance = "Appearance"
        case performance = "Performance"
        case accessibility = "Accessibility"

        public var symbol: String {
            switch self {
            case .general: return "gearshape.fill"
            case .appearance: return "paintbrush.fill"
            case .performance: return "gauge.with.dots.needle.67percent"
            case .accessibility: return "accessibility"
            }
        }
    }

    public struct Preferences: Equatable, Sendable {
        public var selectedCategory: Category = .appearance
        public var selectedTheme: Theme = .apple
        public var launchAtLogin: Bool = false
        public var enableTelemetryHUD: Bool = true
        public var enableProMotion120Hz: Bool = true
        public var enableEDRSpecular: Bool = true
        public var glassOpacity: Float = 0.5
        public var densityIndex: Int = 1 // 0 Compact, 1 Standard, 2 Comfortable
        public var reduceMotionOverride: Bool = false
        public var showFocusRingsOnClick: Bool = false

        public init() {}
    }

    public var prefs = Preferences()
    /// When `nil`, follows macOS/iOS System Settings' live `ctx.glassTintAmount` (`0.0` Clear … `1.0` Tinted).
    /// Dragging the Liquid Glass Tint slider sets an explicit override; clicking "System" resets back to `nil`.
    public var glassTintOverride: Float? = nil
    public var onThemeChanged: ((Theme) -> Void)? = nil
    public var onGlassTintChanged: ((Float?) -> Void)? = nil
    public var scrollY = ScrollAxisState()
    public let controlState = ControlStateStore()

    // Rects recorded while drawing; `prefs` / `glassTintOverride` stay the only stored values.
    private var switchRects: [String: CGRect] = [:]
    private var sliderRects: [String: CGRect] = [:]
    private var contentClipPt: CGRect = .zero
    private var activeToggle: ToggleBehavior?
    private var activeSlider: SliderBehavior?
    /// Value a cancelled tint drag restores; `nil` means "follow System", not zero.
    private var tintOverrideBeforeDrag: Float?

    public init(initialTheme: Theme = .apple) {
        self.prefs.selectedTheme = initialTheme
    }

    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        let s = scrollY.step(dt: dt)
        let c = controlState.step(dt: dt, reduceMotion: reduceMotion)
        return s || c
    }

    @discardableResult
    public func handleAction(id: String) -> Bool {
        if id.hasPrefix("settings_cat_") {
            let raw = String(id.dropFirst("settings_cat_".count))
            if let cat = Category.allCases.first(where: { $0.rawValue == raw }) {
                prefs.selectedCategory = cat
                scrollY.snapToTarget(0)
                return true
            }
        }
        if id.hasPrefix("settings_theme_") {
            let tid = String(id.dropFirst("settings_theme_".count))
            if let theme = Theme.allPresets.first(where: { $0.id == tid }) {
                prefs.selectedTheme = theme
                onThemeChanged?(theme)
                return true
            }
        }
        if let toggle = Self.togglePreference(id: id) {
            prefs[keyPath: toggle].toggle()
            return true
        }
        switch id {
        case "settings_density_0":
            prefs.densityIndex = 0; return true
        case "settings_density_1":
            prefs.densityIndex = 1; return true
        case "settings_density_2":
            prefs.densityIndex = 2; return true
        case "settings_btn_glass_system":
            glassTintOverride = nil
            onGlassTintChanged?(nil)
            return true
        default:
            return false
        }
    }

    private static func togglePreference(id: String) -> WritableKeyPath<Preferences, Bool>? {
        switch id {
        case "settings_toggle_login": return \.launchAtLogin
        case "settings_toggle_hud": return \.enableTelemetryHUD
        case "settings_toggle_120hz": return \.enableProMotion120Hz
        case "settings_toggle_edr": return \.enableEDRSpecular
        case "settings_toggle_reduce_motion": return \.reduceMotionOverride
        case "settings_toggle_focus_click": return \.showFocusRingsOnClick
        default: return nil
        }
    }

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        for (id, rect) in switchRects {
            guard let preference = Self.togglePreference(id: id) else { continue }
            var toggle = ToggleBehavior(id: id, isOn: prefs[keyPath: preference])
            if toggle.handlePointerDown(at: pointPt, hitRect: rect, clipRect: contentClipPt) {
                activeToggle = toggle
                return true
            }
        }
        for (id, rect) in sliderRects {
            // A repeated pointer-down continues the live drag, keeping its original rollback state.
            var slider = if let live = activeSlider, live.id == id { live } else { SliderBehavior(id: id, value: prefs.glassOpacity) }
            let continuesDrag = slider.isDragging
            if slider.handlePointerDown(at: pointPt, trackRect: rect, viewportClip: contentClipPt, hitPaddingX: 4, hitPaddingY: 8) {
                if !continuesDrag { tintOverrideBeforeDrag = glassTintOverride }
                activeSlider = slider
                applyTintDrag(slider)
                return true
            }
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        activeToggle?.handlePointerDrag(to: pointPt, travelPt: MacOSControls.switchThumbTravelPt)
        guard var slider = activeSlider, let rect = sliderRects[slider.id] else { return }
        slider.handlePointerDrag(to: pointPt, trackRect: rect)
        activeSlider = slider
        applyTintDrag(slider)
    }

    public func handlePointerUp(cancelled: Bool = false) {
        if var toggle = activeToggle {
            activeToggle = nil
            if toggle.handlePointerUp(cancelled: cancelled || switchRects[toggle.id] == nil).isCommitted, let preference = Self.togglePreference(id: toggle.id) {
                prefs[keyPath: preference] = toggle.isOn
            }
        }
        if var slider = activeSlider {
            activeSlider = nil
            let result = slider.handlePointerUp(cancelled: cancelled)
            if result.isCancelled, glassTintOverride != tintOverrideBeforeDrag {
                glassTintOverride = tintOverrideBeforeDrag
                prefs.glassOpacity = slider.value
                onGlassTintChanged?(tintOverrideBeforeDrag)
            }
        }
    }

    /// Rolls back the live switch or slider drag, if any; the eventual pointer-up then commits nothing.
    @discardableResult
    public func cancelLiveDrag() -> Bool {
        guard activeToggle != nil || activeSlider != nil else { return false }
        handlePointerUp(cancelled: true)
        return true
    }

    /// Escape rolls back the live switch or slider drag.
    @discardableResult
    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        event.keyCode == 53 && cancelLiveDrag()
    }

    /// Previews a live tint drag. Pressing the thumb without moving it keeps following System Settings.
    private func applyTintDrag(_ slider: SliderBehavior) {
        guard abs(slider.value - prefs.glassOpacity) > 1e-6 else { return }
        glassTintOverride = slider.value
        prefs.glassOpacity = slider.value
        onGlassTintChanged?(slider.value)
    }

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        applySelectedThemeToContext: Bool = true,
        hoveredID: String? = nil,
        focusedID: String? = nil
    ) {
        if applySelectedThemeToContext {
            ctx.theme = prefs.selectedTheme
        }
        if let ov = glassTintOverride {
            let clamped = max(0, min(1, ov))
            ctx.glassTintAmount = clamped
            prefs.glassOpacity = clamped
        } else {
            prefs.glassOpacity = ctx.glassTintAmount
        }
        let pal = ctx.palette
        let isCompact = boundsPt.width < 600
        let outerR = ctx.themeRadius(16)
        ctx.addRect(boundsPt, radiusPt: outerR, fill: pal.canvasBg, border: pal.border, borderWidthPt: 0.75, layer: .baseChrome)

        sliderRects.removeAll(keepingCapacity: true)
        switchRects.removeAll(keepingCapacity: true)

        let detailRect: CGRect
        if isCompact {
            // Compact top bar for narrow viewports
            let barRect = CGRect(x: boundsPt.minX + 12, y: boundsPt.minY + 12, width: max(40, boundsPt.width - 24), height: 40)
            let barR = ctx.themeRadius(12)
            ctx.addSoftShadow(barRect, radiusPt: barR, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, pal.isLight ? 0.10 : 0.28), occluderOpaque: true, layer: .glassChrome)
            ctx.addLiquidGlass(barRect, radiusPt: barR, strength: ctx.themeGlassStrength(1.0), layer: .glassChrome)
            let gSec = ctx.glassInk(.secondary)
            let count = Category.allCases.count
            let segW = max(44, (barRect.width - 12) / CGFloat(count))
            for (idx, cat) in Category.allCases.enumerated() {
                let r = CGRect(x: barRect.minX + 6 + CGFloat(idx) * segW, y: barRect.minY + 5, width: max(32, segW - 4), height: 30)
                let cid = "settings_cat_\(cat.rawValue)"
                let active = (prefs.selectedCategory == cat)
                if active {
                    ctx.addRect(r, radiusPt: ctx.themeRadius(8), fill: pal.accent, layer: .glassChrome)
                }
                let tabInk = active ? ctx.ink(.primary, on: .filled(pal.accent)) : gSec
                let availW = max(20, r.width - 12)
                let tw = min(availW, ctx.measureWidth(cat.rawValue, role: .medium, sizePt: 11.5, applyTextScale: false))
                let tabY = ctx.centeredTextOriginY(text: cat.rawValue, centerYPt: r.midY, role: .medium, sizePt: 11.5, applyTextScale: false)
                ctx.drawText(cat.rawValue, xPt: Float(r.midX - tw * 0.5), yPt: tabY, role: .medium, sizePt: 11.5, ink: tabInk, maxWidthPt: availW, clipPt: r, layer: .glassChrome)
                ctx.registerHit(HitRegion(id: cid, rectPt: r, clipRectPt: barRect, zOrder: 50, role: .tab, label: cat.rawValue, isSelected: active, isFocused: focusedID == cid, cursor: .pointingHand))
            }
            detailRect = CGRect(x: boundsPt.minX + 12, y: barRect.maxY + 10, width: max(40, boundsPt.width - 24), height: max(40, boundsPt.maxY - barRect.maxY - 22))
        } else {
            // Classic macOS floating Liquid Glass Sidebar (shared ZeroKitUI FloatingSidebar primitive)
            let sideW: CGFloat = 204
            let sideRect = CGRect(x: boundsPt.minX + 12, y: boundsPt.minY + 12, width: sideW, height: max(60, boundsPt.height - 24))
            FloatingSidebar.drawPanel(into: ctx, rect: sideRect, surface: .sidebarGlass, radiusPt: 14, layer: .glassChrome)

            ctx.drawText("Settings", xPt: Float(sideRect.minX + 16), yPt: Float(sideRect.minY + 16), role: .semibold, sizePt: 15, color: pal.textPrimary, clipPt: sideRect, layer: .glassChrome)

            var cy = sideRect.minY + 50
            for cat in Category.allCases {
                let rowR = CGRect(x: sideRect.minX + 10, y: cy, width: sideRect.width - 20, height: 34)
                let cid = "settings_cat_\(cat.rawValue)"
                FloatingSidebar.drawRow(
                    into: ctx,
                    id: cid,
                    title: cat.rawValue,
                    symbol: cat.symbol,
                    rect: rowR,
                    clipPt: sideRect,
                    isSelected: prefs.selectedCategory == cat,
                    isHovered: hoveredID == cid,
                    isFocused: focusedID == cid,
                    selectionStyle: .accent,
                    accentUnselectedSymbol: true,
                    fontSizePt: 13,
                    symbolSizePt: 13,
                    radiusPt: 9,
                    layer: .glassChrome,
                    zOrder: 50
                )
                cy += 38
            }

            // Active theme pill footer inside sidebar
            let badgeR = CGRect(x: sideRect.minX + 12, y: sideRect.maxY - 46, width: sideRect.width - 24, height: 34)
            if badgeR.minY > cy + 8 {
                ctx.addRect(badgeR, radiusPt: ctx.themeRadius(9), fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: sideRect, layer: .glassChrome)
                let themeLabel = "Theme: \(prefs.selectedTheme.displayName)"
                let badgeY = ctx.centeredTextOriginY(text: themeLabel, centerYPt: badgeR.midY, role: .medium, sizePt: 11.5, applyTextScale: false)
                ctx.drawText(themeLabel, xPt: Float(badgeR.minX + 10), yPt: badgeY, role: .medium, sizePt: 11.5, color: pal.textSecondary, maxWidthPt: badgeR.width - 20, clipPt: badgeR, layer: .glassChrome)
            }

            detailRect = CGRect(x: sideRect.maxX + 16, y: boundsPt.minY + 12, width: max(80, boundsPt.maxX - sideRect.maxX - 28), height: max(60, boundsPt.height - 24))
        }

        // Detail Pane Header & Content
        ctx.drawText(prefs.selectedCategory.rawValue, xPt: Float(detailRect.minX + 4), yPt: Float(detailRect.minY + 6), role: .semibold, sizePt: 20, color: pal.textPrimary, clipPt: detailRect, layer: .baseChrome)
        let contentClip = CGRect(x: detailRect.minX, y: detailRect.minY + 40, width: detailRect.width, height: max(1, detailRect.height - 40))
        contentClipPt = contentClip
        scrollY.viewportExtent = Float(contentClip.height)

        var y = contentClip.minY - CGFloat(scrollY.offset)
        let startY = y

        switch prefs.selectedCategory {
        case .appearance:
            // Live Theme Swatch Gallery
            y = drawSectionHeader("Design Token Theme (Theme)", at: y, in: contentClip, ctx: ctx)
            let presets = Theme.allPresets
            let gap: CGFloat = 10
            let cols = (contentClip.width >= 600 && presets.count > 12) ? 5 : (contentClip.width >= 520 ? 4 : (contentClip.width >= 320 ? 3 : 2))
            let swatchW = max(72, (contentClip.width - CGFloat(cols - 1) * gap) / CGFloat(cols))
            let swatchH: CGFloat = 76
            for (idx, preset) in presets.enumerated() {
                let col = idx % cols
                let row = idx / cols
                let sr = CGRect(x: contentClip.minX + CGFloat(col) * (swatchW + gap), y: y + CGFloat(row) * (swatchH + gap), width: swatchW, height: swatchH)
                let sid = "settings_theme_\(preset.id)"
                let selected = (prefs.selectedTheme.id == preset.id)
                ctx.withTheme(preset) {
                    let tp = ctx.palette
                    let r = ctx.themeRadius(12)
                    ctx.addRect(sr, radiusPt: r, fill: tp.canvasBg, border: selected ? tp.accent : tp.borderStrong, borderWidthPt: selected ? 2.0 : 0.75, clipPt: contentClip, layer: .baseChrome)
                    let miniCard = CGRect(x: sr.minX + 8, y: sr.minY + 8, width: max(16, sr.width - 16), height: 28)
                    ctx.addRect(miniCard, radiusPt: ctx.themeRadius(7), fill: tp.surfaceElevated, border: tp.border, borderWidthPt: 0.5, clipPt: sr.intersection(contentClip), layer: .baseChrome)
                    let dot = CGRect(x: miniCard.minX + 7, y: miniCard.midY - 5, width: 10, height: 10)
                    ctx.addRect(dot, radiusPt: 5, fill: tp.accent, clipPt: sr.intersection(contentClip), layer: .baseChrome)
                    ctx.drawText(preset.displayName, xPt: Float(sr.minX + 8), yPt: Float(sr.maxY - 24), role: .semibold, sizePt: 11, color: tp.textPrimary, maxWidthPt: max(16, sr.width - 14), clipPt: sr.intersection(contentClip), layer: .baseChrome)
                }
                let visHit = sr.intersection(contentClip)
                if visHit.height >= 12 {
                    ctx.registerHit(HitRegion(id: sid, rectPt: visHit, clipRectPt: contentClip, zOrder: 35, role: .button, label: "Theme \(preset.displayName)", isSelected: selected, isFocused: focusedID == sid, cursor: .pointingHand))
                }
            }
            let totalRows = (presets.count + cols - 1) / cols
            y += CGFloat(totalRows) * (swatchH + gap) + 8

            // Density segmented control + Liquid Glass Tint slider card (synced with macOS System Settings by default)
            y = drawSectionHeader("Chrome & Material", at: y, in: contentClip, ctx: ctx)
            y = drawSegmentedRow(title: "Interface Density", options: ["Compact", "Standard", "Comfortable"], selectedIndex: prefs.densityIndex, idPrefix: "settings_density_", at: y, in: contentClip, ctx: ctx, focusedID: focusedID)
            let tintModeLabel: String = {
                let v = prefs.glassOpacity
                let name = v < 0.25 ? "Clear" : (v > 0.75 ? "Tinted" : "Balanced")
                let pct = Int((v * 100).rounded())
                return glassTintOverride == nil ? "\(name) · \(pct)% (System)" : "\(name) · \(pct)%"
            }()
            y = drawSliderRow(
                title: "Liquid Glass Tint",
                id: "settings_slider_glass",
                value: prefs.glassOpacity,
                readout: tintModeLabel,
                resetActionID: glassTintOverride != nil ? "settings_btn_glass_system" : nil,
                resetTitle: "System",
                at: y,
                in: contentClip,
                ctx: ctx,
                focusedID: focusedID
            )

        case .general:
            y = drawSectionHeader("Startup & Diagnostics", at: y, in: contentClip, ctx: ctx)
            y = drawToggleRow(title: "Launch at Login", subtitle: "Open automatically when signing in to macOS", id: "settings_toggle_login", isOn: prefs.launchAtLogin, at: y, in: contentClip, ctx: ctx, hoveredID: hoveredID, focusedID: focusedID)
            y = drawToggleRow(title: "Live GPU Telemetry HUD", subtitle: "Display 120 Hz CPU encode & Metal GPU execution timing", id: "settings_toggle_hud", isOn: prefs.enableTelemetryHUD, at: y, in: contentClip, ctx: ctx, hoveredID: hoveredID, focusedID: focusedID)

        case .performance:
            y = drawSectionHeader("Metal Compositor", at: y, in: contentClip, ctx: ctx)
            y = drawToggleRow(title: "120 Hz ProMotion Pacing", subtitle: "Event-driven display link that drops to 0 Hz when idle", id: "settings_toggle_120hz", isOn: prefs.enableProMotion120Hz, at: y, in: contentClip, ctx: ctx, hoveredID: hoveredID, focusedID: focusedID)
            y = drawToggleRow(title: "EDR Specular Headroom (.rgba16Float)", subtitle: "Render specular Liquid Glass highlights above 1.0 SDR white", id: "settings_toggle_edr", isOn: prefs.enableEDRSpecular, at: y, in: contentClip, ctx: ctx, hoveredID: hoveredID, focusedID: focusedID)

        case .accessibility:
            y = drawSectionHeader("Motion & Keyboard Focus", at: y, in: contentClip, ctx: ctx)
            y = drawToggleRow(title: "Reduce Spring Motion", subtitle: "Replace elastic springs with crisp instant transitions", id: "settings_toggle_reduce_motion", isOn: prefs.reduceMotionOverride, at: y, in: contentClip, ctx: ctx, hoveredID: hoveredID, focusedID: focusedID)
            y = drawToggleRow(title: "Show Focus Rings on Pointer Click", subtitle: "By default focus rings appear only on keyboard Tab navigation", id: "settings_toggle_focus_click", isOn: prefs.showFocusRingsOnClick, at: y, in: contentClip, ctx: ctx, hoveredID: hoveredID, focusedID: focusedID)
        }

        scrollY.updateExtents(content: Float(max(0, y - startY + 16)), viewport: Float(contentClip.height))

        // Cancel any active switch press that is no longer drawn as interactive (e.g. category changed or scrolled offscreen).
        if let active = activeToggle, switchRects[active.id] == nil {
            activeToggle = nil
        }
    }

    private func drawSectionHeader(_ title: String, at y: CGFloat, in clip: CGRect, ctx: RenderContext) -> CGFloat {
        ctx.drawText(title, xPt: Float(clip.minX + 4), yPt: Float(y + 4), role: .semibold, sizePt: 12, color: ctx.palette.textSecondary, clipPt: clip, layer: .baseChrome)
        return y + 26
    }

    private func drawToggleRow(
        title: String,
        subtitle: String,
        id: String,
        isOn: Bool,
        at y: CGFloat,
        in clip: CGRect,
        ctx: RenderContext,
        hoveredID: String?,
        focusedID: String?
    ) -> CGFloat {
        let pal = ctx.palette
        let rowR = CGRect(x: clip.minX, y: y, width: clip.width, height: 58)
        let r = ctx.themeRadius(12)
        ctx.addRect(rowR, radiusPt: r, fill: hoveredID == id ? pal.surfaceElevated : pal.surface, border: pal.border, borderWidthPt: 0.75, clipPt: clip, layer: .baseChrome)
        ctx.drawText(title, xPt: Float(rowR.minX + 14), yPt: Float(rowR.minY + 12), role: .semibold, sizePt: 13, color: pal.textPrimary, maxWidthPt: max(40, rowR.width - 90), clipPt: clip, layer: .baseChrome)
        ctx.drawText(subtitle, xPt: Float(rowR.minX + 14), yPt: Float(rowR.minY + 32), role: .regular, sizePt: 11.5, color: pal.textSecondary, maxWidthPt: max(40, rowR.width - 90), clipPt: clip, layer: .baseChrome)

        let swRect = CGRect(x: rowR.maxX - 54 - 14, y: rowR.midY - 12, width: 54, height: 24)
        let visHit = rowR.intersection(clip)
        let visible = visHit.height >= 12
        let pressed = activeToggle.flatMap { $0.id == id ? $0 : nil }
        let trackRect = MacOSControls.drawSwitch(
            into: ctx,
            id: id,
            rectPt: swRect,
            isOn: isOn,
            dragProgress: pressed?.dragProgress,
            isPressed: pressed != nil,
            isFocused: focusedID == id,
            state: visible ? controlState : nil,
            clipPt: clip,
            layer: .baseChrome,
            zOrder: 35,
            registerHit: false
        )
        if visible {
            switchRects[id] = trackRect
            ctx.registerHit(HitRegion(id: id, rectPt: visHit, clipRectPt: clip, zOrder: 35, role: .toggle, label: title, value: isOn ? "1" : "0", isSelected: isOn, isFocused: focusedID == id, cursor: .pointingHand))
        }
        return y + 66
    }

    private func drawSegmentedRow(
        title: String,
        options: [String],
        selectedIndex: Int,
        idPrefix: String,
        at y: CGFloat,
        in clip: CGRect,
        ctx: RenderContext,
        focusedID: String?
    ) -> CGFloat {
        let pal = ctx.palette
        let rowR = CGRect(x: clip.minX, y: y, width: clip.width, height: 54)
        ctx.addRect(rowR, radiusPt: ctx.themeRadius(12), fill: pal.surface, border: pal.border, borderWidthPt: 0.75, clipPt: clip, layer: .baseChrome)
        ctx.drawText(title, xPt: Float(rowR.minX + 14), yPt: Float(rowR.midY - 7), role: .semibold, sizePt: 13, color: pal.textPrimary, maxWidthPt: max(60, rowR.width * 0.45), clipPt: clip, layer: .baseChrome)

        let segTotalW = min(240, max(120, rowR.width * 0.50))
        let segTrack = CGRect(x: rowR.maxX - segTotalW - 12, y: rowR.midY - 12, width: segTotalW, height: 24)
        let cleanPrefix = idPrefix.hasSuffix("_") ? String(idPrefix.dropLast()) : idPrefix
        _ = MacOSControls.drawSegmentedControl(
            into: ctx,
            idPrefix: cleanPrefix,
            rectPt: segTrack,
            segments: options,
            selectedIndex: selectedIndex,
            idSeparator: "_",
            focusedID: focusedID,
            clipPt: clip,
            layer: .baseChrome,
            zOrder: 35
        )
        return y + 62
    }

    private func drawSliderRow(
        title: String,
        id: String,
        value: Float,
        readout: String? = nil,
        resetActionID: String? = nil,
        resetTitle: String = "Reset",
        at y: CGFloat,
        in clip: CGRect,
        ctx: RenderContext,
        focusedID: String?
    ) -> CGFloat {
        let pal = ctx.palette
        let rowR = CGRect(x: clip.minX, y: y, width: clip.width, height: 58)
        ctx.addRect(rowR, radiusPt: ctx.themeRadius(12), fill: pal.surface, border: pal.border, borderWidthPt: 0.75, clipPt: clip, layer: .baseChrome)
        let pct = Int((value * 100).rounded())
        let displayReadout = readout ?? "\(pct)%"
        ctx.drawText(title, xPt: Float(rowR.minX + 14), yPt: Float(rowR.minY + 11), role: .semibold, sizePt: 13, color: pal.textPrimary, clipPt: clip, layer: .baseChrome)

        var rightEdge = rowR.maxX - 14
        if let resetID = resetActionID {
            let rw = max(52, ctx.measureWidth(resetTitle, role: .medium, sizePt: 11) + 16)
            let rr = CGRect(x: rightEdge - rw, y: rowR.minY + 7, width: rw, height: 22)
            _ = MacOSControls.drawPushButton(
                into: ctx,
                id: resetID,
                rectPt: rr,
                title: resetTitle,
                style: .bordered,
                isPressed: ctx.pressedElementID == resetID,
                isFocused: focusedID == resetID,
                clipPt: clip,
                layer: .baseChrome,
                zOrder: 40
            )
            rightEdge = rr.minX - 8
        }
        let readW = ctx.measureWidth(displayReadout, role: .mono, sizePt: 11.5)
        ctx.drawText(displayReadout, xPt: Float(max(rowR.minX + 140, rightEdge - readW)), yPt: Float(rowR.minY + 11), role: .mono, sizePt: 11.5, color: pal.textSecondary, clipPt: clip, layer: .baseChrome)

        let sliderRect = CGRect(x: rowR.minX + 14, y: rowR.minY + 32, width: max(40, rowR.width - 28), height: 16)
        let track = MacOSControls.drawSlider(
            into: ctx,
            id: id,
            rectPt: sliderRect,
            value: max(0, min(1, value)),
            label: title,
            isDragging: activeSlider?.id == id,
            isFocused: focusedID == id,
            state: controlState,
            clipPt: clip,
            layer: .baseChrome,
            zOrder: 35
        )
        let hitSlider = track.insetBy(dx: 0, dy: -8).intersection(clip)
        if hitSlider.height >= 8 {
            sliderRects[id] = track
        }
        return y + 66
    }
}
