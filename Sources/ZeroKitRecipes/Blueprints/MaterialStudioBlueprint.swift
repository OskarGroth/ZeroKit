import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Pure-`ZeroKitCore` Blueprint: Programmable Optical Material Studio (`zerokit add material-studio`).
///
/// Zero AppKit / UIKit / SwiftUI. Demonstrates:
/// - `SurfaceMaterial` (blur radius, saturation, brightness, optional Liquid Glass edge refraction,
///   two-stage CoreUI `luminosityFill` + `tintFill` with `MaterialBlendMode`, frosted micro-grain,
///   and dual inner/outer Control Center `RimLayer` separation).
/// - 120 Hz spring morphing between any two presets via `SurfaceMaterial.lerp(_:_:t:)`.
/// - Nested Control Center modules sitting inside an outer Control Center shell with concentric radii.
public final class MaterialStudioBlueprint {
    public enum Preset: Int, CaseIterable, Sendable {
        case controlCenter = 0
        case liquidGlass
        case ultraThin
        case regular
        case thick
        case hudWindow

        public var title: String {
            switch self {
            case .controlCenter: return "Control Center"
            case .liquidGlass: return "Liquid Glass"
            case .ultraThin: return "Ultra Thin"
            case .regular: return "Regular"
            case .thick: return "Thick"
            case .hudWindow: return "HUD"
            }
        }

        public func resolve(isLight: Bool) -> SurfaceMaterial {
            switch self {
            case .controlCenter: return .controlCenter(isLight: isLight)
            case .liquidGlass: return .liquidGlass(isLight: isLight)
            case .ultraThin: return .ultraThin(isLight: isLight)
            case .regular: return .regular(isLight: isLight)
            case .thick: return .thick(isLight: isLight)
            case .hudWindow: return .hudWindow(isLight: isLight)
            }
        }
    }

    public var selectedPreset: Preset = .controlCenter
    public var blurSlider = SliderBehavior(id: "mat_blur", value: 36, range: 0...60, step: 2, largeStep: 8)
    public var satSlider = SliderBehavior(id: "mat_sat", value: 1.95, range: 0.2...2.8, step: 0.05, largeStep: 0.25)
    public var refractionSlider = SliderBehavior(id: "mat_refr", value: 0.16, range: 0...1.0, step: 0.04, largeStep: 0.15)
    public var grainSlider = SliderBehavior(id: "mat_grain", value: 0.015, range: 0...0.06, step: 0.003, largeStep: 0.01)

    public var blendModeIndex: Int = 1 // .plusLighter
    public var wifiOn: Bool = true
    public var bluetoothOn: Bool = true
    public var airdropOn: Bool = false
    public var focusOn: Bool = true

    private var morphSpring = Spring1D(value: 1, target: 1, stiffness: 360, damping: 32)
    private var previousPreset: Preset = .controlCenter
    private var lastIsLight: Bool = false
    private var sliderTracks: [String: CGRect] = [:]

    public init() {}

    public func selectPreset(_ preset: Preset, isLight: Bool? = nil) {
        let light = isLight ?? lastIsLight
        previousPreset = selectedPreset
        selectedPreset = preset
        let resolved = preset.resolve(isLight: light)
        blurSlider.value = SliderBehavior.clamp(resolved.blurRadiusPt, to: blurSlider.range)
        satSlider.value = SliderBehavior.clamp(resolved.saturation, to: satSlider.range)
        refractionSlider.value = SliderBehavior.clamp(resolved.refraction, to: refractionSlider.range)
        grainSlider.value = SliderBehavior.clamp(resolved.noiseGrain, to: grainSlider.range)
        if let idx = MaterialBlendMode.allCases.firstIndex(of: resolved.luminosityBlend) {
            blendModeIndex = idx
        }
        morphSpring = Spring1D(value: 0, target: 1, stiffness: 360, damping: 32)
    }

    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        if reduceMotion {
            morphSpring.snap(to: 1)
            return false
        }
        return morphSpring.step(dt: dt)
    }

    public func activeMaterial(isLight: Bool) -> SurfaceMaterial {
        let from = previousPreset.resolve(isLight: isLight)
        let to = selectedPreset.resolve(isLight: isLight)
        var mat = SurfaceMaterial.lerp(from, to, t: morphSpring.value)
        if morphSpring.value > 0.98 {
            mat.blurRadiusPt = blurSlider.value
            mat.saturation = satSlider.value
            mat.refraction = refractionSlider.value
            mat.noiseGrain = grainSlider.value
            let modes = MaterialBlendMode.allCases
            mat.luminosityBlend = modes[max(0, min(modes.count - 1, blendModeIndex))]
        }
        return mat
    }

    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect,
        hoveredID: String? = nil,
        focusedID: String? = nil
    ) {
        lastIsLight = ctx.isLightMode
        sliderTracks.removeAll(keepingCapacity: true)
        let pal = ctx.palette
        let isCompact = boundsPt.width < 600
        let stageRect: CGRect
        let inspectorRect: CGRect
        if isCompact {
            let gapY: CGFloat = 10
            let stageH = max(175, min(260, (boundsPt.height - gapY) * 0.44))
            stageRect = CGRect(x: boundsPt.minX, y: boundsPt.minY, width: max(220, boundsPt.width), height: stageH)
            inspectorRect = CGRect(x: boundsPt.minX, y: stageRect.maxY + gapY, width: max(220, boundsPt.width), height: max(180, boundsPt.maxY - stageRect.maxY - gapY))
        } else {
            let splitX = boundsPt.minX + max(280, min(boundsPt.width * 0.58, boundsPt.width - 280))
            stageRect = CGRect(x: boundsPt.minX, y: boundsPt.minY, width: max(220, splitX - boundsPt.minX - 12), height: max(240, boundsPt.height))
            inspectorRect = CGRect(x: stageRect.maxX + 12, y: boundsPt.minY, width: max(220, boundsPt.maxX - stageRect.maxX - 12), height: max(240, boundsPt.height))
        }

        // 1. Vibrant multi-hue optical test stage behind the material shell (Pass 0/Layer .cards so blur pyramid captures it!)
        drawOpticalTestBackdrop(into: ctx, rectPt: stageRect)

        // 2. Outer Control Center / Programmable SurfaceMaterial shell + Nested Dual-Rim Modules
        let mat = activeMaterial(isLight: ctx.isLightMode)
        let shellW = min(380, max(220, stageRect.width - (isCompact ? 24 : 48)))
        let shellH = min(isCompact ? 220 : 304, max(154, stageRect.height - (isCompact ? 20 : 48)))
        let shellRect = CGRect(
            x: round(stageRect.midX - shellW * 0.5),
            y: round(stageRect.midY - shellH * 0.5),
            width: shellW,
            height: shellH
        )
        let outerR = ctx.themeRadius(isCompact ? 20 : 24)
        ctx.addSoftShadow(shellRect, radiusPt: outerR, sigmaPt: 24, offsetYPt: 12, color: SIMD4(0, 0, 0, ctx.isLightMode ? 0.16 : 0.42), clipPt: stageRect, layer: .glassChrome)
        ctx.addMaterial(shellRect, radiusPt: outerR, material: mat, clipPt: stageRect, layer: .glassChrome)

        let inset: CGFloat = isCompact ? 9 : 12
        let gap: CGFloat = isCompact ? 8 : 10
        let nestedR = Theme.concentricRadius(outerPt: outerR, insetPt: Float(inset))
        let nestedMat = SurfaceMaterial.controlCenterNested(isLight: ctx.isLightMode)
        let colW = (shellRect.width - inset * 2 - gap) * 0.5
        let showWideBar = !isCompact || shellRect.height >= 198
        let topH: CGFloat = showWideBar ? min(136, shellRect.height - inset * 2 - gap - 48) : (shellRect.height - inset * 2)
        let rightTileH = max(44, (topH - gap) * 0.5)
        let leftStackRect = CGRect(x: shellRect.minX + inset, y: shellRect.minY + inset, width: colW, height: topH)
        let rightTopRect = CGRect(x: leftStackRect.maxX + gap, y: shellRect.minY + inset, width: colW, height: rightTileH)
        let rightBotRect = CGRect(x: leftStackRect.maxX + gap, y: rightTopRect.maxY + gap, width: colW, height: rightTileH)
        let wideRect = CGRect(x: shellRect.minX + inset, y: leftStackRect.maxY + gap, width: shellRect.width - inset * 2, height: max(42, shellRect.maxY - leftStackRect.maxY - gap - inset))

        // Nested Module A: Connectivity stack (3 toggles inside one nested Control Center tile)
        ctx.addMaterial(leftStackRect, radiusPt: nestedR, material: nestedMat, clipPt: shellRect, layer: .overlay)
        let rows: [(id: String, sym: String, title: String, sub: String, on: Bool)] = [
            ("mat_mod_wifi", "wifi", "Wi-Fi", wifiOn ? "Studio 6E" : "Off", wifiOn),
            ("mat_mod_bt", "antenna.radiowaves.left.and.right", "Bluetooth", bluetoothOn ? "On" : "Off", bluetoothOn),
            ("mat_mod_airdrop", "airplayaudio", "AirDrop", airdropOn ? "Everyone" : "Contacts", airdropOn)
        ]
        let rowH = (leftStackRect.height - 16) / 3
        for (i, row) in rows.enumerated() {
            let rr = CGRect(x: leftStackRect.minX + 8, y: leftStackRect.minY + 8 + CGFloat(i) * rowH, width: leftStackRect.width - 16, height: rowH - 2)
            let isHov = hoveredID == row.id
            if isHov {
                ctx.addRect(rr, radiusPt: 9, fill: SIMD4(1, 1, 1, ctx.isLightMode ? 0.35 : 0.10), clipPt: leftStackRect, layer: .overlay)
            }
            let badgeR = CGRect(x: rr.minX + 4, y: rr.midY - 12, width: 24, height: 24)
            let badgeCol = row.on ? pal.accent : (ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.10) : SIMD4<Float>(1, 1, 1, 0.14))
            ctx.addRect(badgeR, radiusPt: 12, fill: badgeCol, clipPt: leftStackRect, layer: .overlay)
            ctx.drawSymbol(row.sym, centerXPt: Float(badgeR.midX), centerYPt: Float(badgeR.midY), pointSize: 11, role: .semibold, color: row.on ? Self.accentInk(for: pal.accent) : pal.textPrimary, clipPt: leftStackRect, layer: .overlay)
            ctx.drawText(row.title, xPt: Float(badgeR.maxX + 8), yPt: Float(rr.midY - 11), role: .semibold, sizePt: 11.5, color: pal.textPrimary, maxWidthPt: max(20, rr.maxX - badgeR.maxX - 10), clipPt: leftStackRect, layer: .overlay, applyTextScale: true)
            ctx.drawText(row.sub, xPt: Float(badgeR.maxX + 8), yPt: Float(rr.midY + 2), role: .regular, sizePt: 10, color: pal.textSecondary, maxWidthPt: max(20, rr.maxX - badgeR.maxX - 10), clipPt: leftStackRect, layer: .overlay, applyTextScale: true)
            ctx.registerHit(HitRegion(id: row.id, rectPt: rr, clipRectPt: leftStackRect, zOrder: 50, role: .toggle, label: row.title, value: row.on ? "1" : "0", isSelected: row.on, isFocused: focusedID == row.id, cursor: .pointingHand))
        }

        // Nested Module B: Focus tile
        drawNestedTile(into: ctx, id: "mat_mod_focus", rectPt: rightTopRect, radiusPt: nestedR, material: nestedMat, symbol: "moon.fill", title: "Focus", subtitle: focusOn ? "Deep Work" : "Off", active: focusOn, hovered: hoveredID == "mat_mod_focus", focused: focusedID == "mat_mod_focus", clipPt: shellRect)

        // Nested Module C: Live Optical Telemetry tile
        let modeName = MaterialBlendMode.allCases[max(0, min(MaterialBlendMode.allCases.count - 1, blendModeIndex))]
        drawNestedTile(into: ctx, id: "mat_mod_blend", rectPt: rightBotRect, radiusPt: nestedR, material: nestedMat, symbol: "sparkles", title: "Blend Pass", subtitle: "\(modeName)", active: true, hovered: hoveredID == "mat_mod_blend", focused: focusedID == "mat_mod_blend", clipPt: shellRect)

        // Nested Module D: Live Optical Parameter Summary bar
        if showWideBar {
            ctx.addMaterial(wideRect, radiusPt: nestedR, material: nestedMat, clipPt: shellRect, layer: .overlay)
            ctx.drawText("SurfaceMaterial · Mode 12 Metal Optics", xPt: Float(wideRect.minX + 12), yPt: Float(wideRect.minY + (isCompact ? 8 : 12)), role: .semibold, sizePt: isCompact ? 10.5 : 11.5, color: pal.textPrimary, maxWidthPt: wideRect.width - 24, clipPt: wideRect, layer: .overlay, applyTextScale: true)
            let metrics = String(format: "blur %.0fpt · sat %.2fx · refr %.2f · grain %.3f", mat.blurRadiusPt, mat.saturation, mat.refraction, mat.noiseGrain)
            ctx.drawText(metrics, xPt: Float(wideRect.minX + 12), yPt: Float(wideRect.minY + (isCompact ? 24 : 32)), role: .mono, sizePt: isCompact ? 9.5 : 10.5, color: pal.textSecondary, maxWidthPt: wideRect.width - 24, clipPt: wideRect, layer: .overlay, applyTextScale: true)
            if !isCompact {
                ctx.drawText("Dual RimLayer (inner + outer) separates nested tiles cleanly", xPt: Float(wideRect.minX + 12), yPt: Float(wideRect.maxY - 22), role: .regular, sizePt: 10.5, color: pal.textMuted, maxWidthPt: wideRect.width - 24, clipPt: wideRect, layer: .overlay, applyTextScale: true)
            }
        }

        // 3. Inspector Panel: Presets + Sliders + Blend Mode Selector
        let cardR = ctx.themeRadius(16)
        ctx.addRect(inspectorRect, radiusPt: cardR, fill: pal.surface, border: pal.border, borderWidthPt: 0.75, layer: .cards)
        var cy = inspectorRect.minY + (isCompact ? 10 : 14)
        let ix = inspectorRect.minX + (isCompact ? 12 : 14)
        let iw = max(120, inspectorRect.width - (isCompact ? 24 : 28))

        if !isCompact {
            ctx.drawText("Programmable Optical Material", xPt: Float(ix), yPt: Float(cy), role: .semibold, sizePt: 14, color: pal.textPrimary, maxWidthPt: iw, clipPt: inspectorRect, layer: .cards, applyTextScale: true)
            cy += 22
            ctx.drawText("120 Hz spring morph · Mode 12 Metal", xPt: Float(ix), yPt: Float(cy), role: .regular, sizePt: 11, color: pal.textSecondary, maxWidthPt: iw, clipPt: inspectorRect, layer: .cards, applyTextScale: true)
            cy += 24
        }

        // Preset pills (3x2 on compact mobile, 2x3 on desktop)
        let cols = isCompact ? 3 : 2
        let pGap: CGFloat = 6
        let pW = (iw - pGap * CGFloat(cols - 1)) / CGFloat(cols)
        let pH: CGFloat = isCompact ? 26 : 28
        for (idx, preset) in Preset.allCases.enumerated() {
            let col = idx % cols
            let row = idx / cols
            let pr = CGRect(x: ix + CGFloat(col) * (pW + pGap), y: cy + CGFloat(row) * (pH + pGap), width: pW, height: pH)
            let pid = "mat_preset_\(preset.rawValue)"
            let isSel = (selectedPreset == preset)
            let isHov = (hoveredID == pid)
            let fill = isSel ? pal.accent : (isHov ? pal.surfaceElevated : pal.surfaceSubtle)
            let ink = isSel ? Self.accentInk(for: pal.accent) : pal.textPrimary
            ctx.addRect(pr, radiusPt: ctx.themeRadius(8), fill: fill, border: isSel ? .zero : pal.border, borderWidthPt: 0.6, clipPt: inspectorRect, layer: .cards)
            let tw = min(pr.width - 10, ctx.measureWidth(preset.title, role: isSel ? .semibold : .medium, sizePt: isCompact ? 10.5 : 11.5))
            ctx.drawText(preset.title, xPt: Float(max(pr.minX + 5, pr.midX - tw * 0.5)), yPt: Float(pr.minY + (isCompact ? 6 : 7)), role: isSel ? .semibold : .medium, sizePt: isCompact ? 10.5 : 11.5, color: ink, maxWidthPt: pr.width - 10, clipPt: pr, layer: .cards, applyTextScale: true)
            ctx.registerHit(HitRegion(id: pid, rectPt: pr, clipRectPt: inspectorRect, zOrder: 40, role: .radioButton, label: preset.title, groupID: "mat_presets", isSelected: isSel, isFocused: focusedID == pid, cursor: .pointingHand, focusGroupID: "mat_presets"))
        }
        cy += CGFloat((Preset.allCases.count + cols - 1) / cols) * (pH + pGap) + (isCompact ? 8 : 12)

        // Live optical sliders
        let sliderSpecs: [(behavior: SliderBehavior, label: String, fmt: String)] = [
            (blurSlider, "Blur Radius", String(format: "%.0f pt", blurSlider.value)),
            (satSlider, "Saturation", String(format: "%.2fx", satSlider.value)),
            (refractionSlider, "Edge Refraction", String(format: "%.2f", refractionSlider.value)),
            (grainSlider, "Frosted Grain", String(format: "%.3f", grainSlider.value))
        ]
        let sliderStep: CGFloat = isCompact ? max(34, min(42, (inspectorRect.maxY - cy - 10) / CGFloat(sliderSpecs.count))) : 48
        for spec in sliderSpecs {
            guard cy + 30 <= inspectorRect.maxY - 4 else { break }
            let sr = CGRect(x: ix, y: cy, width: iw, height: min(42, sliderStep - 2))
            let trackR = drawSlider(into: ctx, behavior: spec.behavior, label: spec.label, valueText: spec.fmt, rectPt: sr, hovered: hoveredID == spec.behavior.id, focused: focusedID == spec.behavior.id, clipPt: inspectorRect)
            sliderTracks[spec.behavior.id] = trackR
            cy += sliderStep
        }

        // Cycle luminosity blend mode button
        if cy + 34 <= inspectorRect.maxY - 10 {
            let btnR = CGRect(x: ix, y: cy + 4, width: iw, height: 32)
            let isHov = hoveredID == "mat_cycle_blend"
            ctx.addRect(btnR, radiusPt: ctx.themeRadius(9), fill: isHov ? pal.surfaceElevated : pal.surfaceSubtle, border: pal.border, borderWidthPt: 0.75, clipPt: inspectorRect, layer: .cards)
            let blendTitle = "Luminosity Blend: \(modeName)  ↻"
            ctx.drawText(blendTitle, xPt: Float(btnR.minX + 12), yPt: Float(btnR.minY + 9), role: .medium, sizePt: 11.5, color: pal.textPrimary, maxWidthPt: btnR.width - 24, clipPt: btnR, layer: .cards, applyTextScale: true)
            ctx.registerHit(HitRegion(id: "mat_cycle_blend", rectPt: btnR, clipRectPt: inspectorRect, zOrder: 40, role: .button, label: "Cycle Luminosity Blend Mode", isFocused: focusedID == "mat_cycle_blend", cursor: .pointingHand))
        }
    }

    private func drawOpticalTestBackdrop(into ctx: RenderContext, rectPt: CGRect) {
        let r = ctx.themeRadius(16)
        let bgTop = ctx.isLightMode ? SIMD4<Float>(0.90, 0.93, 0.98, 1) : SIMD4<Float>(0.08, 0.09, 0.14, 1)
        let bgBot = ctx.isLightMode ? SIMD4<Float>(0.84, 0.87, 0.95, 1) : SIMD4<Float>(0.05, 0.06, 0.10, 1)
        ctx.addRect(rectPt, radiusPt: r, fill: bgTop, fillBottom: bgBot, border: ctx.palette.border, borderWidthPt: 0.75, layer: .cards)

        // Rich geometric chromatic ribbons + crisp typography behind the material so blur, saturation,
        // blend modes, and Liquid Glass edge refraction are immediately unmistakable.
        ctx.withClip(rectPt) {
            let stripes: [(xFrac: CGFloat, yFrac: CGFloat, w: CGFloat, h: CGFloat, col: SIMD4<Float>)] = [
                (0.08, 0.10, 190, 190, SIMD4(0.98, 0.34, 0.52, 0.88)),
                (0.42, 0.06, 220, 180, SIMD4(0.24, 0.56, 1.00, 0.88)),
                (0.64, 0.44, 210, 210, SIMD4(0.18, 0.84, 0.62, 0.84)),
                (0.16, 0.54, 210, 180, SIMD4(0.99, 0.68, 0.18, 0.86)),
                (0.46, 0.32, 160, 160, SIMD4(0.68, 0.38, 1.00, 0.82))
            ]
            for s in stripes {
                let orb = CGRect(
                    x: rectPt.minX + rectPt.width * s.xFrac,
                    y: rectPt.minY + rectPt.height * s.yFrac,
                    width: s.w,
                    height: s.h
                )
                ctx.addRect(orb, radiusPt: Float(min(s.w, s.h) * 0.48), fill: s.col, layer: .cards)
            }
            // High-frequency grid lines & big typography behind the lens to showcase refraction & blur falloff
            let ink = ctx.isLightMode ? SIMD4<Float>(0.08, 0.10, 0.16, 0.28) : SIMD4<Float>(1, 1, 1, 0.22)
            var gx = rectPt.minX + 24
            while gx < rectPt.maxX {
                ctx.addRect(CGRect(x: gx, y: rectPt.minY, width: 1, height: rectPt.height), fill: ink, layer: .cards)
                gx += 32
            }
            ctx.drawText("OPTICAL", xPt: Float(rectPt.minX + 26), yPt: Float(rectPt.minY + 24), role: .bold, sizePt: 46, color: ctx.isLightMode ? SIMD4(0.1, 0.12, 0.2, 0.28) : SIMD4(1, 1, 1, 0.24), layer: .cards)
            ctx.drawText("MATERIAL", xPt: Float(rectPt.minX + 26), yPt: Float(rectPt.maxY - 76), role: .bold, sizePt: 46, color: ctx.isLightMode ? SIMD4(0.1, 0.12, 0.2, 0.28) : SIMD4(1, 1, 1, 0.24), layer: .cards)
        }
    }

    private func drawNestedTile(
        into ctx: RenderContext,
        id: String,
        rectPt: CGRect,
        radiusPt: Float,
        material: SurfaceMaterial,
        symbol: String,
        title: String,
        subtitle: String,
        active: Bool,
        hovered: Bool,
        focused: Bool,
        clipPt: CGRect
    ) {
        let pal = ctx.palette
        var tileMat = material
        if hovered {
            tileMat = tileMat.withBrightness(tileMat.brightness + (ctx.isLightMode ? -0.02 : 0.04))
        }
        ctx.addMaterial(rectPt, radiusPt: radiusPt, material: tileMat, clipPt: clipPt, layer: .overlay)
        let badgeR = CGRect(x: rectPt.minX + 10, y: rectPt.midY - 13, width: 26, height: 26)
        let badgeCol = active ? pal.accent : (ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.10) : SIMD4<Float>(1, 1, 1, 0.14))
        ctx.addRect(badgeR, radiusPt: 13, fill: badgeCol, clipPt: rectPt, layer: .overlay)
        ctx.drawSymbol(symbol, centerXPt: Float(badgeR.midX), centerYPt: Float(badgeR.midY), pointSize: 12, role: .semibold, color: active ? Self.accentInk(for: pal.accent) : pal.textPrimary, clipPt: rectPt, layer: .overlay)
        ctx.drawText(title, xPt: Float(badgeR.maxX + 8), yPt: Float(rectPt.midY - 12), role: .semibold, sizePt: 11.5, color: pal.textPrimary, maxWidthPt: max(20, rectPt.maxX - badgeR.maxX - 14), clipPt: rectPt, layer: .overlay, applyTextScale: true)
        ctx.drawText(subtitle, xPt: Float(badgeR.maxX + 8), yPt: Float(rectPt.midY + 2), role: .regular, sizePt: 10, color: pal.textSecondary, maxWidthPt: max(20, rectPt.maxX - badgeR.maxX - 14), clipPt: rectPt, layer: .overlay, applyTextScale: true)
        ctx.registerHit(HitRegion(id: id, rectPt: rectPt, clipRectPt: clipPt, zOrder: 50, role: .toggle, label: title, value: active ? "1" : "0", isSelected: active, isFocused: focused, cursor: .pointingHand))
    }

    private func drawSlider(
        into ctx: RenderContext,
        behavior: SliderBehavior,
        label: String,
        valueText: String,
        rectPt: CGRect,
        hovered: Bool,
        focused: Bool,
        clipPt: CGRect
    ) -> CGRect {
        let pal = ctx.palette
        let valW = ctx.measureWidth(valueText, role: .mono, sizePt: 11)
        ctx.drawText(label, xPt: Float(rectPt.minX), yPt: Float(rectPt.minY + 2), role: .medium, sizePt: 12, color: pal.textPrimary, maxWidthPt: max(20, rectPt.width - valW - 8), clipPt: clipPt, layer: .cards, applyTextScale: true)
        ctx.drawText(valueText, xPt: Float(rectPt.maxX - valW), yPt: Float(rectPt.minY + 2), role: .mono, sizePt: 11, color: pal.textSecondary, clipPt: clipPt, layer: .cards, applyTextScale: true)

        let trackRect = CGRect(x: rectPt.minX, y: rectPt.maxY - 14, width: rectPt.width, height: 6)
        ctx.addRect(trackRect, radiusPt: 3, fill: pal.isLight ? SIMD4(0, 0, 0, 0.12) : SIMD4(1, 1, 1, 0.14), clipPt: clipPt, layer: .cards)
        let knobRect = behavior.knobRect(in: trackRect, knobHeightPt: 16)
        let fillRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: min(trackRect.width, max(6, knobRect.midX - trackRect.minX)), height: 6)
        ctx.addRect(fillRect, radiusPt: 3, fill: pal.accent, clipPt: clipPt, layer: .cards)
        ctx.addSoftShadow(knobRect, radiusPt: 8, sigmaPt: behavior.isDragging ? 6 : 3.5, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.24), clipPt: clipPt, layer: .cards)
        ctx.addRect(knobRect, radiusPt: 8, fill: SIMD4(1, 1, 1, 0.98), border: hovered || behavior.isDragging ? pal.accent : pal.border, borderWidthPt: 0.75, clipPt: clipPt, layer: .cards)
        ctx.registerHit(HitRegion(
            id: behavior.id,
            rectPt: CGRect(x: trackRect.minX, y: knobRect.minY - 4, width: trackRect.width, height: knobRect.height + 8),
            clipRectPt: clipPt,
            zOrder: 40,
            role: .slider,
            label: label,
            value: valueText,
            isFocused: focused,
            cursor: .pointingHand,
            numericValue: Double(behavior.value),
            numericRange: behavior.numericRange
        ))
        return trackRect
    }

    // MARK: - Interaction

    @discardableResult
    public func handleAction(id: String) -> Bool {
        if id.hasPrefix("mat_preset_"), let raw = Int(id.dropFirst("mat_preset_".count)), let p = Preset(rawValue: raw) {
            selectPreset(p)
            return true
        }
        switch id {
        case "mat_mod_wifi": wifiOn.toggle(); return true
        case "mat_mod_bt": bluetoothOn.toggle(); return true
        case "mat_mod_airdrop": airdropOn.toggle(); return true
        case "mat_mod_focus": focusOn.toggle(); return true
        case "mat_mod_blend", "mat_cycle_blend":
            blendModeIndex = (blendModeIndex + 1) % MaterialBlendMode.allCases.count
            return true
        default:
            return false
        }
    }

    @discardableResult
    public func handlePointerDown(at pt: CGPoint) -> Bool {
        if let r = sliderTracks[blurSlider.id], blurSlider.handlePointerDown(at: pt, trackRect: r) { return true }
        if let r = sliderTracks[satSlider.id], satSlider.handlePointerDown(at: pt, trackRect: r) { return true }
        if let r = sliderTracks[refractionSlider.id], refractionSlider.handlePointerDown(at: pt, trackRect: r) { return true }
        if let r = sliderTracks[grainSlider.id], grainSlider.handlePointerDown(at: pt, trackRect: r) { return true }
        return false
    }

    @discardableResult
    public func handlePointerDragged(to pt: CGPoint) -> Bool {
        if blurSlider.isDragging, let r = sliderTracks[blurSlider.id] { return blurSlider.handlePointerDrag(to: pt, trackRect: r) }
        if satSlider.isDragging, let r = sliderTracks[satSlider.id] { return satSlider.handlePointerDrag(to: pt, trackRect: r) }
        if refractionSlider.isDragging, let r = sliderTracks[refractionSlider.id] { return refractionSlider.handlePointerDrag(to: pt, trackRect: r) }
        if grainSlider.isDragging, let r = sliderTracks[grainSlider.id] { return grainSlider.handlePointerDrag(to: pt, trackRect: r) }
        return false
    }

    public func handlePointerUp() {
        blurSlider.handlePointerUp()
        satSlider.handlePointerUp()
        refractionSlider.handlePointerUp()
        grainSlider.handlePointerUp()
    }

    private static func accentInk(for bg: SIMD4<Float>) -> SIMD4<Float> {
        let luma = 0.2126 * bg.x + 0.7152 * bg.y + 0.0722 * bg.z
        return luma > 0.56 ? SIMD4<Float>(0.06, 0.07, 0.10, 0.96) : SIMD4<Float>(1, 1, 1, 0.98)
    }

    @discardableResult
    public func handleKeyDown(_ event: KeyEvent, focusedID: String?) -> Bool {
        guard let fid = focusedID else { return false }
        switch fid {
        case blurSlider.id: return blurSlider.handleKeyDown(event, isFocused: true)
        case satSlider.id: return satSlider.handleKeyDown(event, isFocused: true)
        case refractionSlider.id: return refractionSlider.handleKeyDown(event, isFocused: true)
        case grainSlider.id: return grainSlider.handleKeyDown(event, isFocused: true)
        default: return false
        }
    }

    @discardableResult
    public func handleSliderStep(actionID: String, delta: Int) -> Bool {
        let stepDelta = max(-10, min(10, delta))
        switch actionID {
        case blurSlider.id: return blurSlider.stepBy(stepDelta)
        case satSlider.id: return satSlider.stepBy(stepDelta)
        case refractionSlider.id: return refractionSlider.stepBy(stepDelta)
        case grainSlider.id: return grainSlider.stepBy(stepDelta)
        default: return false
        }
    }
}
