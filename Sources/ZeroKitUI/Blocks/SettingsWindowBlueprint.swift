import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own pure-`ZeroKitCore` Blueprint #13: Native macOS Settings / Preferences Window
/// with Live `ZeroKitTheme` Preset Swatch Gallery.
///
/// Built purely from `ZeroKitCore` (zero AppKit/UIKit/SwiftUI):
/// - Translucent Liquid Glass category sidebar (`General`, `Appearance`, `Performance`, `Accessibility`)
/// - Live `ZeroKitTheme` preset gallery rendered with `ctx.withTheme(preset)` so clicking any swatch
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
        public var selectedTheme: ZeroKitTheme = .apple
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
    public var onThemeChanged: ((ZeroKitTheme) -> Void)? = nil
    public var onGlassTintChanged: ((Float?) -> Void)? = nil
    public var scrollY = ScrollAxisState()

    private var sliderRects: [String: CGRect] = [:]
    private var draggingSliderID: String? = nil

    public init(initialTheme: ZeroKitTheme = .apple) {
        self.prefs.selectedTheme = initialTheme
    }

    @discardableResult
    public func step(dt: Float) -> Bool {
        scrollY.step(dt: dt)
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
            if let theme = ZeroKitTheme.allPresets.first(where: { $0.id == tid }) {
                prefs.selectedTheme = theme
                onThemeChanged?(theme)
                return true
            }
        }
        switch id {
        case "settings_toggle_login":
            prefs.launchAtLogin.toggle(); return true
        case "settings_toggle_hud":
            prefs.enableTelemetryHUD.toggle(); return true
        case "settings_toggle_120hz":
            prefs.enableProMotion120Hz.toggle(); return true
        case "settings_toggle_edr":
            prefs.enableEDRSpecular.toggle(); return true
        case "settings_toggle_reduce_motion":
            prefs.reduceMotionOverride.toggle(); return true
        case "settings_toggle_focus_click":
            prefs.showFocusRingsOnClick.toggle(); return true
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

    @discardableResult
    public func handlePointerDown(at pointPt: CGPoint) -> Bool {
        for (sid, rect) in sliderRects where rect.insetBy(dx: -4, dy: -8).contains(pointPt) {
            draggingSliderID = sid
            applySlider(sid, at: pointPt, rect: rect)
            return true
        }
        return false
    }

    public func handlePointerDrag(to pointPt: CGPoint) {
        guard let sid = draggingSliderID, let rect = sliderRects[sid] else { return }
        applySlider(sid, at: pointPt, rect: rect)
    }

    public func handlePointerUp() {
        draggingSliderID = nil
    }

    private func applySlider(_ sid: String, at pointPt: CGPoint, rect: CGRect) {
        let frac = Float(max(0, min(1, (pointPt.x - rect.minX) / max(1, rect.width))))
        if sid == "settings_slider_glass" {
            glassTintOverride = frac
            prefs.glassOpacity = frac
            onGlassTintChanged?(frac)
        }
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

        let detailRect: CGRect
        if isCompact {
            // Compact top bar for narrow viewports
            let barRect = CGRect(x: boundsPt.minX + 12, y: boundsPt.minY + 12, width: max(40, boundsPt.width - 24), height: 40)
            ctx.addLiquidGlass(barRect, radiusPt: ctx.themeRadius(12), border: pal.glassBorder, borderWidthPt: 0.75, strength: ctx.themeGlassStrength(0.9), layer: .glassChrome)
            let count = Category.allCases.count
            let segW = max(44, (barRect.width - 12) / CGFloat(count))
            for (idx, cat) in Category.allCases.enumerated() {
                let r = CGRect(x: barRect.minX + 6 + CGFloat(idx) * segW, y: barRect.minY + 5, width: max(32, segW - 4), height: 30)
                let cid = "settings_cat_\(cat.rawValue)"
                let active = (prefs.selectedCategory == cat)
                if active {
                    ctx.addRect(r, radiusPt: ctx.themeRadius(8), fill: pal.accent, layer: .glassChrome)
                }
                let ink = active ? ZeroKitTheme.accessibleForeground(on: pal.accent) : pal.textSecondary
                ctx.drawText(cat.rawValue, xPt: Float(r.minX + 8), yPt: Float(r.minY + 8), role: .medium, sizePt: 11.5, color: ink, maxWidthPt: max(20, r.width - 12), clipPt: r, layer: .glassChrome)
                ctx.registerHit(HitRegion(id: cid, rectPt: r, clipRectPt: barRect, zOrder: 50, role: .tab, label: cat.rawValue, isSelected: active, isFocused: focusedID == cid, cursor: .pointingHand))
            }
            detailRect = CGRect(x: boundsPt.minX + 12, y: barRect.maxY + 10, width: max(40, boundsPt.width - 24), height: max(40, boundsPt.maxY - barRect.maxY - 22))
        } else {
            // Classic macOS floating Liquid Glass Sidebar
            let sideW: CGFloat = 204
            let sideRect = CGRect(x: boundsPt.minX + 12, y: boundsPt.minY + 12, width: sideW, height: max(60, boundsPt.height - 24))
            ctx.addSoftShadow(sideRect, radiusPt: ctx.themeRadius(14), sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, pal.isLight ? 0.12 : 0.30), layer: .glassChrome)
            ctx.addLiquidGlass(sideRect, radiusPt: ctx.themeRadius(14), border: pal.glassBorder, borderWidthPt: 0.75, strength: ctx.themeGlassStrength(1.0), layer: .glassChrome)

            ctx.drawText("Settings", xPt: Float(sideRect.minX + 16), yPt: Float(sideRect.minY + 16), role: .semibold, sizePt: 15, color: pal.textPrimary, clipPt: sideRect, layer: .glassChrome)

            var cy = sideRect.minY + 50
            for cat in Category.allCases {
                let rowR = CGRect(x: sideRect.minX + 10, y: cy, width: sideRect.width - 20, height: 34)
                let cid = "settings_cat_\(cat.rawValue)"
                let active = (prefs.selectedCategory == cat)
                let hovered = (hoveredID == cid)
                if active {
                    ctx.addRect(rowR, radiusPt: ctx.themeRadius(9), fill: pal.accent, layer: .glassChrome)
                } else if hovered {
                    ctx.addRect(rowR, radiusPt: ctx.themeRadius(9), fill: pal.surfaceElevated, layer: .glassChrome)
                }
                let ink = active ? ZeroKitTheme.accessibleForeground(on: pal.accent) : pal.textPrimary
                ctx.drawSymbol(cat.symbol, centerXPt: Float(rowR.minX + 16), centerYPt: Float(rowR.midY), pointSize: 13, role: .medium, color: active ? ink : pal.accent, layer: .glassChrome)
                ctx.drawText(cat.rawValue, xPt: Float(rowR.minX + 32), yPt: Float(rowR.minY + 9), role: active ? .semibold : .medium, sizePt: 13, color: ink, clipPt: rowR, layer: .glassChrome)
                ctx.registerHit(HitRegion(id: cid, rectPt: rowR, clipRectPt: sideRect, zOrder: 50, role: .tab, label: cat.rawValue, isSelected: active, isFocused: focusedID == cid, cursor: .pointingHand))
                cy += 38
            }

            // Active theme pill footer inside sidebar
            let badgeR = CGRect(x: sideRect.minX + 12, y: sideRect.maxY - 46, width: sideRect.width - 24, height: 34)
            if badgeR.minY > cy + 8 {
                ctx.addRect(badgeR, radiusPt: ctx.themeRadius(9), fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: sideRect, layer: .glassChrome)
                ctx.drawText("Theme: \(prefs.selectedTheme.displayName)", xPt: Float(badgeR.minX + 10), yPt: Float(badgeR.minY + 10), role: .medium, sizePt: 11.5, color: pal.textSecondary, maxWidthPt: badgeR.width - 20, clipPt: badgeR, layer: .glassChrome)
            }

            detailRect = CGRect(x: sideRect.maxX + 16, y: boundsPt.minY + 12, width: max(80, boundsPt.maxX - sideRect.maxX - 28), height: max(60, boundsPt.height - 24))
        }

        // Detail Pane Header & Content
        ctx.drawText(prefs.selectedCategory.rawValue, xPt: Float(detailRect.minX + 4), yPt: Float(detailRect.minY + 6), role: .semibold, sizePt: 20, color: pal.textPrimary, clipPt: detailRect, layer: .baseChrome)
        let contentClip = CGRect(x: detailRect.minX, y: detailRect.minY + 40, width: detailRect.width, height: max(1, detailRect.height - 40))
        scrollY.viewportExtent = Float(contentClip.height)

        var y = contentClip.minY - CGFloat(scrollY.offset)
        let startY = y

        switch prefs.selectedCategory {
        case .appearance:
            // Live ZeroKitTheme Swatch Gallery
            y = drawSectionHeader("Design Token Theme (ZeroKitTheme)", at: y, in: contentClip, ctx: ctx)
            let presets = ZeroKitTheme.allPresets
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
        ctx.drawText(title, xPt: Float(rowR.minX + 14), yPt: Float(rowR.minY + 12), role: .semibold, sizePt: 13, color: pal.textPrimary, maxWidthPt: max(40, rowR.width - 86), clipPt: clip, layer: .baseChrome)
        ctx.drawText(subtitle, xPt: Float(rowR.minX + 14), yPt: Float(rowR.minY + 32), role: .regular, sizePt: 11.5, color: pal.textSecondary, maxWidthPt: max(40, rowR.width - 86), clipPt: clip, layer: .baseChrome)

        // Authentic macOS 27 oblong capsule switch (50x24pt track + 30x20pt capsule thumb)
        let swW: CGFloat = 50
        let swH: CGFloat = 24
        let swRect = CGRect(x: rowR.maxX - swW - 14, y: rowR.midY - swH * 0.5, width: swW, height: swH)
        let offTrack = pal.isLight ? SIMD4<Float>(220.0 / 255.0, 220.0 / 255.0, 222.0 / 255.0, 1.0) : SIMD4<Float>(54.0 / 255.0, 54.0 / 255.0, 56.0 / 255.0, 1.0)
        let trackFill = isOn ? pal.accent : offTrack
        ctx.addRect(swRect, radiusPt: Float(swH * 0.5), fill: trackFill, border: isOn ? .zero : pal.border, borderWidthPt: 0.5, continuous: true, clipPt: clip, layer: .baseChrome)
        let knobW: CGFloat = 30
        let knobH: CGFloat = 20
        let knobX = isOn ? (swRect.maxX - knobW - 2) : (swRect.minX + 2)
        let knobR = CGRect(x: knobX, y: swRect.minY + 2, width: knobW, height: knobH)
        ctx.addSoftShadow(knobR, radiusPt: 10, sigmaPt: pal.isLight ? 2.6 : 2.2, offsetYPt: 1.0, color: SIMD4(0, 0, 0, pal.isLight ? 0.16 : 0.28), clipPt: clip, layer: .baseChrome)
        let thumbFill = pal.isLight ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0.90, 0.91, 0.94, 1)
        ctx.addRect(knobR, radiusPt: 10, fill: thumbFill, continuous: true, clipPt: clip, layer: .baseChrome)

        let visHit = rowR.intersection(clip)
        if visHit.height >= 12 {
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
        let segTrack = CGRect(x: rowR.maxX - segTotalW - 12, y: rowR.midY - 14, width: segTotalW, height: 28)
        ctx.addRect(segTrack, radiusPt: ctx.themeRadius(8), fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clip, layer: .baseChrome)
        let eachW = segTrack.width / CGFloat(max(1, options.count))
        for (i, label) in options.enumerated() {
            let sr = CGRect(x: segTrack.minX + CGFloat(i) * eachW + 2, y: segTrack.minY + 2, width: max(16, eachW - 4), height: segTrack.height - 4)
            let active = (i == selectedIndex)
            let sid = "\(idPrefix)\(i)"
            if active {
                ctx.addRect(sr, radiusPt: ctx.themeRadius(6), fill: pal.accent, clipPt: clip, layer: .baseChrome)
            }
            let ink = active ? ZeroKitTheme.accessibleForeground(on: pal.accent) : pal.textSecondary
            ctx.drawText(label, xPt: Float(sr.minX + 6), yPt: Float(sr.minY + 5), role: .medium, sizePt: 11, color: ink, maxWidthPt: max(12, sr.width - 8), clipPt: sr.intersection(clip), layer: .baseChrome)
            let vis = sr.intersection(clip)
            if vis.height >= 10 {
                ctx.registerHit(HitRegion(id: sid, rectPt: vis, clipRectPt: clip, zOrder: 35, role: .button, label: "\(title): \(label)", isSelected: active, isFocused: focusedID == sid, cursor: .pointingHand))
            }
        }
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
            let rr = CGRect(x: rightEdge - rw, y: rowR.minY + 8, width: rw, height: 21)
            ctx.addRect(rr, radiusPt: ctx.themeRadius(6), fill: pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.5, clipPt: clip, layer: .baseChrome)
            let tw = ctx.measureWidth(resetTitle, role: .medium, sizePt: 11)
            ctx.drawText(resetTitle, xPt: Float(rr.midX - tw * 0.5), yPt: Float(rr.minY + 4), role: .medium, sizePt: 11, color: pal.accent, clipPt: rr.intersection(clip), layer: .baseChrome)
            let visReset = rr.intersection(clip)
            if visReset.height >= 10 {
                ctx.registerHit(HitRegion(id: resetID, rectPt: visReset, clipRectPt: clip, zOrder: 40, role: .button, label: "Reset \(title) to System", isFocused: focusedID == resetID, cursor: .pointingHand))
            }
            rightEdge = rr.minX - 8
        }
        let readW = ctx.measureWidth(displayReadout, role: .mono, sizePt: 11.5)
        ctx.drawText(displayReadout, xPt: Float(max(rowR.minX + 140, rightEdge - readW)), yPt: Float(rowR.minY + 11), role: .mono, sizePt: 11.5, color: pal.textSecondary, clipPt: clip, layer: .baseChrome)

        // Authentic macOS 27 slider (6pt continuous track + 20x16pt oblong capsule thumb + lifted glass lens while dragging)
        let thumbW: CGFloat = 20
        let thumbH: CGFloat = 16
        let track = CGRect(x: rowR.minX + 14, y: rowR.minY + 37, width: max(40, rowR.width - 28), height: 6)
        let offTrack = pal.isLight ? SIMD4<Float>(222.0 / 255.0, 222.0 / 255.0, 224.0 / 255.0, 1.0) : SIMD4<Float>(52.0 / 255.0, 52.0 / 255.0, 53.0 / 255.0, 1.0)
        ctx.addRect(track, radiusPt: 3, fill: offTrack, border: pal.border, borderWidthPt: 0.5, continuous: true, clipPt: clip, layer: .baseChrome)
        let travel = max(1, track.width - thumbW)
        let thumbX = track.minX + travel * CGFloat(max(0, min(1, value)))
        let fillW = max(6, (thumbX + thumbW * 0.5) - track.minX)
        ctx.addRect(CGRect(x: track.minX, y: track.minY, width: min(track.width, fillW), height: track.height), radiusPt: 3, fill: pal.accent, continuous: true, clipPt: clip, layer: .baseChrome)
        let knob = CGRect(x: thumbX, y: track.midY - thumbH * 0.5, width: thumbW, height: thumbH)
        if draggingSliderID == id && !ctx.reduceTransparency {
            let liftKnob = knob.insetBy(dx: -3.0, dy: -2.5)
            let liftR = Float(liftKnob.height * 0.5)
            ctx.addSoftShadow(liftKnob, radiusPt: liftR, sigmaPt: pal.isLight ? 4.5 : 4.2, offsetYPt: 1.8, color: SIMD4(0, 0, 0, pal.isLight ? 0.16 : 0.42), clipPt: clip, layer: .glassChrome)
            ctx.addClearGlassLens(liftKnob, radiusPt: liftR, strength: 1.0, opacity: 1.0, clipPt: clip, layer: .glassChrome)
        } else {
            ctx.addSoftShadow(knob, radiusPt: 8, sigmaPt: pal.isLight ? 3.0 : 2.6, offsetYPt: 1.25, color: SIMD4(0, 0, 0, pal.isLight ? 0.20 : 0.34), clipPt: clip, layer: .baseChrome)
            let thumbFill = pal.isLight ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0.89, 0.90, 0.92, 1)
            ctx.addRect(knob, radiusPt: 8, fill: thumbFill, border: pal.border, borderWidthPt: 0.5, continuous: true, clipPt: clip, layer: .baseChrome)
        }

        let hitSlider = track.insetBy(dx: 0, dy: -8).intersection(clip)
        if hitSlider.height >= 8 {
            sliderRects[id] = track
            ctx.registerHit(HitRegion(id: id, rectPt: hitSlider, clipRectPt: clip, zOrder: 35, role: .slider, label: title, value: "\(pct)%", isFocused: focusedID == id, cursor: .pointingHand))
        }
        return y + 66
    }
}
