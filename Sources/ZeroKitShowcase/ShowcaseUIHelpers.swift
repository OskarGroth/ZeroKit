import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import simd

/// Showcase-only benchmark & historical UI helper extensions (kept out of `ZeroKitCore` and `ZeroKitUI`).
public enum ShowcaseButtonStyle: Sendable {
    case primary
    case subtle
    case glass
    case pill
    case accent
}

public extension RenderContext {
    /// Showcase-only Mode 9 ray-traced 3D crystal glass sphere (rendered by `ShowcaseShaders.swift`).
    func addCrystalSphere3D(
        _ rectPt: CGRect,
        morph3D: Float,
        orbitYaw: Float = 0,
        orbitPitch: Float = 0,
        isHovered: Bool = false,
        spinAngle: Float = 0,
        materialTag: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let rPx = toPx(rectPt)
        let radPx = min(rPx.z, rPx.w) * 0.5
        let clipPx = toClipPx(clipPt)
        if !reduceTransparency {
            guard appendClippedGlassBandPx(rPx, clipPx: clipPx) else { return }
        }
        let inst = UIInstanceGPU(
            rect: rPx,
            clipRect: clipPx,
            fillColor: .zero,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: SIMD4<Float>(1, 1, 1, 0.45),
            params0: SIMD4<Float>(radPx, 1.0 * scale, 9.0, max(0, min(1, opacity))),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, isHovered ? 1.0 : 0.0, time, scale),
            params2: SIMD4<Float>(max(0, min(1, morph3D)), orbitYaw, orbitPitch, reduceTransparency ? 1.0 : 0.0),
            params3: SIMD4<Float>(spinAngle, materialTag, 0, 0),
            params4: .zero
        )
        appendUIInstance(inst, layer: resolvedLayer(layer, defaultLayer: .glassChrome))
        if !reduceTransparency {
            requestSharpSceneTexture()
        }
    }

    /// Showcase-only Time Machine borderless top menu bar progressive blur & tonal scrim (Mode 8 variant 3 in `ShowcaseShaders.swift`).
    func addMenuBarProgressiveScrim(
        _ rectPt: CGRect,
        radiusPt: Float = 0,
        tint: SIMD4<Float> = .zero,
        continuous: Bool = false,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let rectPx = toPx(rectPt)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rectPx, clipPx: clipPx) else { return }
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: tint,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: .zero,
            params0: SIMD4<Float>(radiusPt * scale, 0, 8.0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, 1.0, time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, 3.0, 1.0, 0)
        )
        appendUIInstance(inst, layer: resolvedLayer(layer, defaultLayer: .glassChrome))
    }

    /// Renders a live frame-time sparkline bar chart directly on GPU (for Metal vs SwiftUI benchmarks).
    func sparkline(
        rect: CGRect,
        samplesMs: [Double],
        budgetMs: Double = 8.33,
        maxScaleMs: Double = 24.0,
        accent: SIMD4<Float>,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        addRect(rect, radiusPt: 8, fill: palette.surfaceSubtle, border: palette.border, borderWidthPt: 0.75, clipPt: clipPt, layer: layer)
        let pad: CGFloat = 6
        let inner = rect.insetBy(dx: pad, dy: pad)
        guard inner.width > 8, inner.height > 8 else { return }

        // 120Hz (8.33ms) reference line
        let budgetFrac = CGFloat(min(1.0, budgetMs / max(1.0, maxScaleMs)))
        let budgetY = inner.maxY - inner.height * budgetFrac
        addRect(
            CGRect(x: inner.minX, y: budgetY, width: inner.width, height: 1),
            fill: SIMD4<Float>(palette.good.x, palette.good.y, palette.good.z, 0.45),
            clipPt: clipPt,
            layer: layer
        )

        guard !samplesMs.isEmpty else { return }
        let count = samplesMs.count
        let barW = max(1.5, (inner.width - CGFloat(count - 1)) / CGFloat(count))
        for (i, ms) in samplesMs.enumerated() {
            let frac = CGFloat(min(1.0, max(0.03, ms / max(1.0, maxScaleMs))))
            let h = inner.height * frac
            let x = inner.minX + CGFloat(i) * (barW + 1.0)
            let y = inner.maxY - h
            let barCol = ms > 16.67 ? palette.danger : (ms > budgetMs ? palette.warn : accent)
            addRect(
                CGRect(x: x, y: y, width: barW, height: h),
                radiusPt: 1.0,
                fill: barCol,
                clipPt: clipPt,
                layer: layer
            )
        }
    }

    /// Era-aware showcase button preserving authentic historical styling across 1984 System 1,
    /// 1997 Mac OS 8 Platinum, 2001 Aqua, 2007 iPhone OS 1, 2009 Snow Leopard (depressed dark-slate
    /// active buttons & satin-silver `NSTexturedRoundedBezelStyle` idle buttons), 2012 iOS 6,
    /// and 2014 Yosemite — delegating directly to the pure `ZeroKitUI` modern Liquid Glass
    /// button when `lockModernChrome` is active or `eraProgress >= AppleUIEra.identityThreshold`.
    @discardableResult
    func eraButton(
        id: String,
        rect: CGRect,
        label: String,
        symbol: String? = nil,
        style: ShowcaseButtonStyle = .subtle,
        isSelected: Bool = false,
        isHovered: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        role: AXRole = .button,
        accessibilityLabel: String? = nil,
        groupID: String? = nil,
        fontSizePt: CGFloat = 12.5,
        radiusPt: Float? = nil,
        isNestedGlass: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 10
    ) -> CGRect {
        let isHistorical = !lockModernChrome && eraProgress < AppleUIEra.identityThreshold
        let radius = radiusPt ?? (style == .pill || style == .glass ? Float(rect.height * 0.5) : 8.0)
        let focusRing = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.92)
        let borderW: Float = isFocused ? 2.0 : 0.75
        let sw = isHistorical
            ? AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
            : (w84: Float(0), w97: Float(0), w01: Float(0), w07: Float(0), w12: Float(0), w14: Float(0), w26: Float(1))

        let isPressed = isEnabled && (pressedElementID == id)
        let textColor: SIMD4<Float>
        var textVibrancy: GlyphVibrancy = .none
        let textRole: FontRole = (style == .glass) ? .semibold : .medium

        switch style {
        case .primary:
            if isHistorical && sw.w07 > 0.50 && eraTimeline == .macOS {
                // Authentic Mac OS X 10.6 Snow Leopard depressed dark-slate textured toolbar button
                let cr: Float = 3.5
                addRect(rect.offsetBy(dx: 0, dy: 0.85), radiusPt: cr, fill: SIMD4<Float>(1, 1, 1, 0.44), opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                let topSlate = isPressed ? SIMD4<Float>(0.24, 0.24, 0.26, 1.0) : (isHovered ? SIMD4<Float>(0.39, 0.39, 0.41, 1.0) : SIMD4<Float>(0.353, 0.353, 0.369, 1.0))
                let botSlate = isPressed ? SIMD4<Float>(0.32, 0.32, 0.34, 1.0) : (isHovered ? SIMD4<Float>(0.46, 0.46, 0.48, 1.0) : SIMD4<Float>(0.424, 0.424, 0.447, 1.0))
                let bSlate = isFocused ? focusRing : SIMD4<Float>(0.243, 0.243, 0.259, 0.96)
                addRect(rect, radiusPt: cr, fill: topSlate, fillBottom: botSlate, border: bSlate, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                let inClip = rect.insetBy(dx: 1, dy: 1).intersection(clipPt ?? rect)
                addRect(CGRect(x: rect.minX + 1, y: rect.minY + 0.8, width: rect.width - 2, height: 2.8), radiusPt: 1.5, fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0.0), opacity: isEnabled ? 1 : 0.45, clipPt: inClip, layer: layer, bypassStyleTransform: true)
                textColor = SIMD4<Float>(1.0, 1.0, 1.0, 0.98)
            } else if isHistorical && sw.w84 > 0.45 {
                // 1984 System 1 primary button: crisp 1-bit inverted black fill with white text (flips on press!)
                let fill84 = isPressed ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : (isHovered ? SIMD4<Float>(0.14, 0.14, 0.14, 1.0) : SIMD4<Float>(0.0, 0.0, 0.0, 1.0))
                let border84 = isFocused ? focusRing : SIMD4<Float>(0.0, 0.0, 0.0, 1.0)
                addRect(rect, radiusPt: 0, fill: fill84, border: border84, borderWidthPt: isFocused ? 2.0 : 1.25, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                textColor = isPressed ? SIMD4<Float>(0.0, 0.0, 0.0, 1.0) : SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
            } else if isHistorical {
                let c84 = SIMD4<Float>(0.02, 0.02, 0.02, 1.0)
                let c97 = SIMD4<Float>(0.34, 0.34, 0.40, 1.0)
                let c01 = SIMD4<Float>(0.06, 0.45, 0.96, 1.0)
                let c07 = (eraTimeline == .macOS)
                    ? SIMD4<Float>(0.36, 0.36, 0.38, 1.0)
                    : SIMD4<Float>(0.22, 0.36, 0.56, 1.0)
                let c12 = SIMD4<Float>(0.10, 0.40, 0.84, 1.0)
                let c14 = SIMD4<Float>(0.0, 0.478, 1.0, 1.0)
                let c26 = palette.isLight ? SIMD4<Float>(0.09, 0.10, 0.12, 0.96) : SIMD4<Float>(0.96, 0.97, 0.99, 0.96)
                var base = c84 * sw.w84
                base += c97 * sw.w97
                base += c01 * sw.w01
                base += c07 * sw.w07
                base += c12 * sw.w12
                base += c14 * sw.w14
                base += c26 * sw.w26
                let deltaL: Float = isPressed ? -0.10 : (isHovered ? 0.05 : 0)
                let fill = deltaL != 0 ? OKLab.shiftLightness(base, deltaL: deltaL) : base
                let effR = AppleUIEra.morphRadius(radius, rectPt: rect, eraProgress: eraProgress, timeline: eraTimeline)
                let mat: Float = sw.w97 > 0.45 ? 6.0 : (sw.w07 > 0.45 ? 7.0 : 0.0)
                addRect(rect, radiusPt: effR, fill: fill, border: isFocused ? focusRing : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, materialTag: mat, bypassStyleTransform: sw.w01 < 0.45)
                let brightModern = !palette.isLight && sw.w26 > 0.55
                textColor = brightModern ? SIMD4<Float>(0.05, 0.06, 0.08, 1) : SIMD4<Float>(1.0, 1.0, 1.0, 0.98)
            } else {
                let effLight = palette.isLight
                let base = effLight ? SIMD4<Float>(0.09, 0.10, 0.12, 0.96) : SIMD4<Float>(0.96, 0.97, 0.99, 0.96)
                let deltaL: Float = isPressed ? (effLight ? 0.13 : -0.14) : (isHovered ? (effLight ? 0.06 : -0.06) : 0)
                let fill = deltaL != 0 ? OKLab.shiftLightness(base, deltaL: deltaL) : base
                if layer.rawValue >= RenderLayer.glassChrome.rawValue {
                    addLiquidGlass(
                        rect,
                        radiusPt: radius,
                        tint: SIMD4<Float>(fill.x, fill.y, fill.z, 0.90),
                        border: isFocused ? focusRing : .zero,
                        borderWidthPt: isFocused ? 2.0 : 0,
                        strength: 1.0,
                        opacity: isEnabled ? 1 : 0.45,
                        isNested: isNestedGlass,
                        clipPt: clipPt,
                        layer: layer
                    )
                } else {
                    addRect(rect, radiusPt: radius, fill: fill, border: isFocused ? focusRing : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
                }
                textColor = effLight ? SIMD4<Float>(0.98, 0.98, 0.99, 1) : SIMD4<Float>(0.05, 0.06, 0.08, 1)
            }

        case .accent:
            if isHistorical && sw.w07 > 0.50 && eraTimeline == .macOS {
                // Snow Leopard active toolbar toggle: depressed dark graphite/slate with crisp border + inset top shadow
                let cr: Float = 3.5
                addRect(rect.offsetBy(dx: 0, dy: 0.85), radiusPt: cr, fill: SIMD4<Float>(1, 1, 1, 0.44), opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                let topSlate = isPressed ? SIMD4<Float>(0.24, 0.24, 0.26, 1.0) : (isHovered ? SIMD4<Float>(0.39, 0.39, 0.41, 1.0) : SIMD4<Float>(0.353, 0.353, 0.369, 1.0))
                let botSlate = isPressed ? SIMD4<Float>(0.32, 0.32, 0.34, 1.0) : (isHovered ? SIMD4<Float>(0.46, 0.46, 0.48, 1.0) : SIMD4<Float>(0.424, 0.424, 0.447, 1.0))
                let bSlate = isFocused ? focusRing : SIMD4<Float>(0.243, 0.243, 0.259, 0.96)
                addRect(rect, radiusPt: cr, fill: topSlate, fillBottom: botSlate, border: bSlate, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                let inClip = rect.insetBy(dx: 1, dy: 1).intersection(clipPt ?? rect)
                addRect(CGRect(x: rect.minX + 1, y: rect.minY + 0.8, width: rect.width - 2, height: 2.8), radiusPt: 1.5, fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0.0), opacity: isEnabled ? 1 : 0.45, clipPt: inClip, layer: layer, bypassStyleTransform: true)
                textColor = SIMD4<Float>(1.0, 1.0, 1.0, 0.98)
            } else if isHistorical && sw.w84 > 0.45 {
                let fill84 = isPressed ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : (isHovered ? SIMD4<Float>(0.14, 0.14, 0.14, 1.0) : SIMD4<Float>(0.0, 0.0, 0.0, 1.0))
                let border84 = isFocused ? focusRing : SIMD4<Float>(0.0, 0.0, 0.0, 1.0)
                addRect(rect, radiusPt: 0, fill: fill84, border: border84, borderWidthPt: isFocused ? 2.0 : 1.25, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                textColor = isPressed ? SIMD4<Float>(0.0, 0.0, 0.0, 1.0) : SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
            } else {
                let deltaL: Float = isPressed ? (palette.isLight ? -0.10 : 0.10) : (isHovered ? 0.05 : 0)
                let fill = deltaL != 0 ? OKLab.shiftLightness(palette.accent, deltaL: deltaL) : palette.accent
                if !isHistorical && layer.rawValue >= RenderLayer.glassChrome.rawValue {
                    addLiquidGlass(
                        rect,
                        radiusPt: radius,
                        tint: SIMD4<Float>(fill.x, fill.y, fill.z, 0.94),
                        border: isFocused ? SIMD4<Float>(1, 1, 1, 0.9) : .zero,
                        borderWidthPt: isFocused ? 2.0 : 0,
                        strength: 1.0,
                        opacity: isEnabled ? 1 : 0.45,
                        isNested: isNestedGlass,
                        clipPt: clipPt,
                        layer: layer
                    )
                } else {
                    addRect(rect, radiusPt: radius, fill: fill, border: isFocused ? SIMD4<Float>(1, 1, 1, 0.9) : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
                }
                textColor = SIMD4<Float>(1, 1, 1, 0.98)
            }

        case .glass:
            if isHistorical && sw.w84 > 0.45 {
                let inverted84 = isSelected || isPressed
                let fill84: SIMD4<Float> = inverted84 ? SIMD4(0, 0, 0, 1) : SIMD4(1, 1, 1, 1)
                let border84 = isFocused ? focusRing : SIMD4<Float>(0, 0, 0, 1)
                addRect(rect, radiusPt: 0, fill: fill84, border: border84, borderWidthPt: isFocused ? 2.0 : 1.25, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                textColor = inverted84 ? SIMD4(1, 1, 1, 1) : SIMD4(0, 0, 0, 1)
            } else {
                let tint: SIMD4<Float>
                let glassBorder: SIMD4<Float>
                let glassBorderW: Float
                if isSelected {
                    tint = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, isPressed ? 0.42 : (palette.isLight ? 0.24 : 0.30))
                    glassBorder = isFocused ? focusRing : (increaseContrast ? SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.72) : .zero)
                    glassBorderW = isFocused ? 2.0 : (increaseContrast ? 1.0 : 0.0)
                } else if palette.isLight {
                    tint = isPressed ? SIMD4<Float>(0, 0, 0, 0.14) : (isHovered ? SIMD4<Float>(1, 1, 1, 0.20) : (isNestedGlass ? SIMD4<Float>(0, 0, 0, 0) : SIMD4<Float>(1, 1, 1, 0.08)))
                    glassBorder = isFocused ? focusRing : (increaseContrast ? palette.borderStrong : .zero)
                    glassBorderW = isFocused ? 2.0 : (increaseContrast ? 1.0 : 0.0)
                } else {
                    tint = isPressed ? SIMD4<Float>(1, 1, 1, 0.24) : (isHovered ? SIMD4<Float>(1, 1, 1, 0.14) : (isNestedGlass ? SIMD4<Float>(0, 0, 0, 0) : SIMD4<Float>(1, 1, 1, 0.06)))
                    glassBorder = isFocused ? focusRing : (increaseContrast ? palette.glassBorder : .zero)
                    glassBorderW = isFocused ? 2.0 : (increaseContrast ? 1.0 : 0.0)
                }
                if isNestedGlass && isWindowKey {
                    // Matches live macOS 27 nested 32pt `.glassEffect(.regular)` pill shadow
                    // (`inputShadowOpacity = 0.04 * 0.30 = 0.012`, `sigma = 4.0pt`, `offsetY = +8.0pt`, hollow occluder).
                    addSoftShadow(
                        rect,
                        radiusPt: radius,
                        sigmaPt: 4.0,
                        offsetYPt: 8.0,
                        color: SIMD4<Float>(0, 0, 0, 0.012),
                        occluderOpaque: true,
                        clipPt: clipPt,
                        layer: layer
                    )
                }
                addLiquidGlass(
                    rect,
                    radiusPt: radius,
                    tint: tint,
                    border: glassBorder,
                    borderWidthPt: glassBorderW,
                    strength: 1.0,
                    opacity: isEnabled ? 1 : 0.45,
                    isNested: isNestedGlass,
                    clipPt: clipPt,
                    layer: layer
                )
                if isSelected {
                    textColor = (isHistorical && (sw.w84 > 0.45 || sw.w97 > 0.45 || sw.w01 > 0.45 || sw.w07 > 0.45))
                        ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
                        : (palette.isLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.92) : SIMD4<Float>(1.0, 1.0, 1.0, 1.0))
                } else {
                    let vp = glassInk(.primary)
                    textColor = vp.color
                    textVibrancy = vp.vibrancy
                }
            }

        case .pill, .subtle:
            if isHistorical && sw.w84 > 0.45 {
                // 1984 System 1: classic Macintosh 1-bit invert on selected OR pressed highlight (black fill + crisp white text)
                let inverted84 = isSelected || isPressed
                let fill84: SIMD4<Float> = inverted84 ? SIMD4(0, 0, 0, 1) : SIMD4(1, 1, 1, 1)
                let border84 = isFocused ? focusRing : SIMD4<Float>(0, 0, 0, 1)
                addRect(rect, radiusPt: 0, fill: fill84, border: border84, borderWidthPt: isFocused ? 2.0 : 1.25, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                textColor = inverted84 ? SIMD4(1, 1, 1, 1) : SIMD4(0, 0, 0, 1)
            } else if isHistorical && sw.w97 > 0.45 {
                let depressed97 = isSelected || isPressed
                let fill97: SIMD4<Float> = depressed97 ? SIMD4(0.36, 0.36, 0.40, 1) : (isHovered ? SIMD4(0.91, 0.91, 0.93, 1) : SIMD4(0.865, 0.865, 0.875, 1))
                let border97 = isFocused ? focusRing : SIMD4<Float>(0.18, 0.18, 0.20, 0.95)
                addRect(rect, radiusPt: 2.0, fill: fill97, border: border97, borderWidthPt: isFocused ? 2.0 : 1.0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, materialTag: 6.0, bypassStyleTransform: true)
                textColor = depressed97 ? SIMD4(1, 1, 1, 1) : SIMD4(0.04, 0.04, 0.06, 0.98)
            } else if isHistorical && (sw.w01 + sw.w07) > (eraTimeline == .macOS ? 0.50 : 0.45) {
                let effHistR = AppleUIEra.morphRadius(radius, rectPt: rect, eraProgress: eraProgress, timeline: eraTimeline)
                if sw.w07 > 0.50 && eraTimeline == .macOS {
                    let cr: Float = 3.5
                    addRect(rect.offsetBy(dx: 0, dy: 0.85), radiusPt: cr, fill: SIMD4<Float>(1, 1, 1, 0.46), opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                    if isSelected || isPressed {
                        // Authentic 10.6 depressed dark-slate textured toolbar toggle / pressed button
                        let topSlate = isPressed ? SIMD4<Float>(0.26, 0.26, 0.28, 1.0) : (isHovered ? SIMD4<Float>(0.39, 0.39, 0.41, 1.0) : SIMD4<Float>(0.353, 0.353, 0.369, 1.0))
                        let botSlate = isPressed ? SIMD4<Float>(0.34, 0.34, 0.36, 1.0) : (isHovered ? SIMD4<Float>(0.46, 0.46, 0.48, 1.0) : SIMD4<Float>(0.424, 0.424, 0.447, 1.0))
                        let bSel = isFocused ? focusRing : SIMD4<Float>(0.243, 0.243, 0.259, 0.96)
                        addRect(rect, radiusPt: cr, fill: topSlate, fillBottom: botSlate, border: bSel, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                        let inClip = rect.insetBy(dx: 1, dy: 1).intersection(clipPt ?? rect)
                        addRect(CGRect(x: rect.minX + 1, y: rect.minY + 0.8, width: rect.width - 2, height: 2.8), radiusPt: 1.5, fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0.0), opacity: isEnabled ? 1 : 0.45, clipPt: inClip, layer: layer, bypassStyleTransform: true)
                        textColor = SIMD4(1, 1, 1, 0.98)
                    } else {
                        // Authentic 10.6 NSTexturedRoundedBezelStyle satin-silver toolbar button
                        let topCol = isHovered ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.980, 0.980, 0.984, 1.0)
                        let botCol = isHovered ? SIMD4<Float>(0.855, 0.855, 0.867, 1.0) : SIMD4<Float>(0.812, 0.812, 0.824, 1.0)
                        let bHist = isFocused ? focusRing : SIMD4<Float>(0.408, 0.408, 0.424, 0.94)
                        addRect(rect, radiusPt: cr, fill: topCol, fillBottom: botCol, border: bHist, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                        textColor = SIMD4(0.125, 0.125, 0.135, 0.98)
                    }
                } else {
                    let activeHist = isSelected || isPressed
                    let selFill = sw.w01 > 0.45 ? SIMD4<Float>(0.08, 0.44, 0.92, 1) : SIMD4<Float>(0.22, 0.36, 0.56, 1)
                    let unselFill = sw.w01 > 0.45 ? SIMD4<Float>(0.96, 0.975, 0.995, 0.98) : SIMD4<Float>(0.94, 0.95, 0.965, 0.98)
                    let fillHist = activeHist ? selFill : (isHovered ? SIMD4(1, 1, 1, 1) : unselFill)
                    let bHist = isFocused ? focusRing : SIMD4<Float>(0.38, 0.44, 0.54, 0.72)
                    addRect(rect, radiusPt: effHistR, fill: fillHist, border: bHist, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, materialTag: sw.w07 > 0.45 ? 7.0 : 0.0, bypassStyleTransform: sw.w07 > 0.45)
                    textColor = activeHist ? SIMD4(1, 1, 1, 0.98) : SIMD4(0.05, 0.06, 0.09, 0.98)
                }
            } else {
                let baseFill: SIMD4<Float>
                if isPressed {
                    baseFill = palette.isLight ? SIMD4<Float>(0.06, 0.07, 0.10, 0.20) : SIMD4<Float>(1, 1, 1, 0.22)
                } else if isSelected {
                    baseFill = palette.accentSoft
                } else if isHovered {
                    baseFill = palette.isLight ? SIMD4<Float>(0.06, 0.07, 0.10, 0.10) : SIMD4<Float>(1, 1, 1, 0.12)
                } else {
                    baseFill = palette.surfaceSubtle
                }
                let border = isFocused ? focusRing : (isSelected ? SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.55) : palette.border)
                addRect(rect, radiusPt: radius, fill: baseFill, border: border, borderWidthPt: borderW, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
                textColor = isSelected ? palette.accent : palette.textPrimary
            }
        }

        // Measure icon + label for crisp horizontal & optical vertical centering
        let iconW: Float = symbol.map { Float(min(fontSizePt + 4, max(8, measureSymbolSize($0, pointSize: fontSizePt, role: textRole).width))) } ?? 0
        let iconGap: Float = (symbol != nil && !label.isEmpty) ? 5.0 : 0
        let maxTextW = CGFloat(max(8, Float(rect.width) - 16 - iconW - iconGap))
        let fitted = label.isEmpty ? "" : atlas.truncateSingleLine(text: label, role: textRole, sizePt: fontSizePt, maxWidthPt: maxTextW)
        let textW = Float(atlas.measureWidth(text: fitted, role: textRole, sizePt: fontSizePt))
        let totalW = iconW + iconGap + textW
        let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
        let midY = Float(rect.midY)

        if let sym = symbol {
            drawSymbol(
                sym,
                centerXPt: startX + iconW * 0.5,
                centerYPt: midY,
                pointSize: fontSizePt,
                role: textRole,
                color: textColor,
                opacity: isEnabled ? 1 : 0.5,
                clipPt: clipPt,
                layer: layer,
                vibrancy: textVibrancy
            )
        }
        if !fitted.isEmpty {
            let textY = centeredTextOriginY(centerYPt: rect.midY, role: textRole, sizePt: fontSizePt, applyTextScale: false)
            drawText(
                fitted,
                xPt: startX + iconW + iconGap,
                yPt: textY,
                role: textRole,
                sizePt: fontSizePt,
                color: textColor,
                opacity: isEnabled ? 1 : 0.5,
                clipPt: clipPt,
                layer: layer,
                vibrancy: textVibrancy
            )
        }

        registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: role,
            label: accessibilityLabel ?? (label.isEmpty ? (symbol ?? id) : label),
            value: isSelected ? "selected" : nil,
            groupID: groupID,
            isSelected: isSelected,
            isEnabled: isEnabled
        ))
        return rect
    }
}
