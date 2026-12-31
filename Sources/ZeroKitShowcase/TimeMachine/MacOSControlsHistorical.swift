import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import simd

// MARK: - Museum-Grade 1:1 Historical Apple Control Morphs (1984 -> 1997 -> 2001 -> 2007 -> 2014 -> 2026)
//
// Invoked strictly when `ctx.eraProgress < AppleUIEra.identityThreshold` so `eraProgress == 5.0` (2026 Liquid Glass)
// stays bit-for-bit identical to the calibrated macOS 27 reference path in `MacOSControls.swift`.
//
// macOS Timeline (`AppleUIEraTimeline.macOS`):
//   0.0 = 1984 System 1 (double-ring default button, square xmark checkboxes, 50% stipple sliders, hard 2px shadows)
//   1.0 = 1997 Mac OS 8 Platinum (3D chiseled bevels, lavender-indigo #6666CC progress/focus, ridged slider thumb)
//   2.0 = 2001 OS X Aqua (pulsing Cobalt Aqua gel default button, blue-capped Pop-Up, animated Barber-Pole progress bar)
//   3.0 = 2009 OS X Snow Leopard (luminous satin silver chrome, crisp white-to-silver #FFFFFF -> #E5E5E9 controls, glossy Sapphire Aqua)
//   4.0 = 2014 OS X Yosemite (flat cr=4 crisp white buttons, flat #007AFF default & pop-up cap, thin flat 2.5pt slider/progress)
//   5.0 = 2026 macOS Liquid Glass (exact 1:1 macOS 27 reference)

extension RenderContext {

    private typealias EraSW = (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float)

    @inline(__always)
    private func mix4(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
        a + (b - a) * t
    }

    @inline(__always)
    private func blendEra4(
        _ c84: SIMD4<Float>,
        _ c97: SIMD4<Float>,
        _ c01: SIMD4<Float>,
        _ c07: SIMD4<Float>,
        _ c12: SIMD4<Float>,
        _ c14: SIMD4<Float>,
        _ c26: SIMD4<Float>,
        sw: EraSW
    ) -> SIMD4<Float> {
        var out = c84 * sw.w84
        out += c97 * sw.w97
        out += c01 * sw.w01
        out += c07 * sw.w07
        out += c12 * sw.w12
        out += c14 * sw.w14
        out += c26 * sw.w26
        return out
    }

    @inline(__always)
    private func blendEraF(
        _ v84: Float,
        _ v97: Float,
        _ v01: Float,
        _ v07: Float,
        _ v12: Float,
        _ v14: Float,
        _ v26: Float,
        sw: EraSW
    ) -> Float {
        var out = v84 * sw.w84
        out += v97 * sw.w97
        out += v01 * sw.w01
        out += v07 * sw.w07
        out += v12 * sw.w12
        out += v14 * sw.w14
        out += v26 * sw.w26
        return out
    }

    /// 2001 Aqua liquid-glass capsule optics: true concentric upper specular dome & lower caustic glow
    /// computed from circular chord geometry so highlights stay 100% nested inside semicircular end-caps.
    private func drawAquaGelOptics(_ rect: CGRect, radiusPt: Float, strength: Float, pressed: Bool, clipPt: CGRect?, layer: RenderLayer) {
        guard strength > 0.02, rect.width > 10, rect.height > 8 else { return }
        let k: Float = pressed ? 0.55 : 1.0
        let rClamped = min(CGFloat(radiusPt), min(rect.width, rect.height) * 0.5)

        let domeInsetY = max(1.2, min(2.0, rect.height * 0.08))
        let domeH = rect.height * 0.38
        // Exact concentric horizontal inset so top-left/top-right corners of the dome sit cleanly inside the outer arc
        let dyTop = max(0, rClamped - (domeInsetY + domeH * 0.5))
        let arcR = max(1.0, rClamped - 1.6)
        let chordTop = sqrt(max(0, arcR * arcR - dyTop * dyTop))
        let domeInsetX = max(2.5, rClamped - chordTop * 0.86)
        let domeW = rect.width - domeInsetX * 2.0
        if domeW > 4.0 {
            let dome = CGRect(x: rect.minX + domeInsetX, y: rect.minY + domeInsetY, width: domeW, height: domeH)
            let domeR = Float(min(domeW, domeH) * 0.5)
            addRect(dome, radiusPt: domeR, fill: SIMD4<Float>(1, 1, 1, 0.78 * k), fillBottom: SIMD4<Float>(1, 1, 1, 0.08 * k), opacity: strength, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        let causInsetY = max(1.2, min(2.0, rect.height * 0.07))
        let causH = rect.height * 0.22
        let dyBot = max(0, rClamped - (causInsetY + causH * 0.5))
        let chordBot = sqrt(max(0, arcR * arcR - dyBot * dyBot))
        let causInsetX = max(3.0, rClamped - chordBot * 0.80)
        let causW = rect.width - causInsetX * 2.0
        if causW > 4.0 {
            let caustic = CGRect(x: rect.minX + causInsetX, y: rect.maxY - causH - causInsetY, width: causW, height: causH)
            addRect(caustic, radiusPt: Float(min(causW, causH) * 0.5), fill: SIMD4<Float>(0.80, 0.96, 1.0, 0.0), fillBottom: SIMD4<Float>(0.80, 0.96, 1.0, 0.36 * k), opacity: strength, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }
    }

    /// 2009 Snow Leopard smooth feathered curved Aqua water-gel dome optics (ZERO hard 50% Vista split!).
    private func drawLeopardSheen(_ rect: CGRect, radiusPt: Float, strength: Float, pressed: Bool, clipPt: CGRect?, layer: RenderLayer) {
        guard strength > 0.02, rect.width > 6, rect.height > 6 else { return }
        let k: Float = pressed ? 0.50 : 1.0
        let rClamped = min(CGFloat(radiusPt), min(rect.width, rect.height) * 0.5)
        let arcR = max(1.0, rClamped - 1.5)
        let sheenH = rect.height * 0.38
        let dyTop = max(0, rClamped - (1.2 + sheenH * 0.5))
        let chordTop = sqrt(max(0, arcR * arcR - dyTop * dyTop))
        let insetX = max(2.2, rClamped - chordTop * 0.84)
        let sheenW = rect.width - insetX * 2.0
        guard sheenW > 3.0 else { return }
        let sheen = CGRect(x: rect.minX + insetX, y: rect.minY + 1.2, width: sheenW, height: sheenH)
        addRect(sheen, radiusPt: Float(min(sheenW, sheenH) * 0.5), fill: SIMD4<Float>(1, 1, 1, 0.62 * k), fillBottom: SIMD4<Float>(1, 1, 1, 0.0), opacity: strength, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        let causH = rect.height * 0.24
        let dyBot = max(0, rClamped - (1.2 + causH * 0.5))
        let chordBot = sqrt(max(0, arcR * arcR - dyBot * dyBot))
        let causInsetX = max(2.5, rClamped - chordBot * 0.80)
        let causW = rect.width - causInsetX * 2.0
        if causW > 3.0 {
            let caus = CGRect(x: rect.minX + causInsetX, y: rect.maxY - causH - 1.2, width: causW, height: causH)
            addRect(caus, radiusPt: Float(min(causW, causH) * 0.5), fill: SIMD4<Float>(0.72, 0.92, 1.0, 0.0), fillBottom: SIMD4<Float>(0.72, 0.92, 1.0, 0.36 * k), opacity: strength, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }
    }

    /// Ink for text/glyphs sitting on historically light chrome (1984–2007 control faces are always light).
    /// When `faceLum` is provided during a light-to-dark era crossfade (e.g. Snow Leopard 3.0 -> Yosemite Dark 4.0),
    /// snaps cleanly to high-contrast dark or light ink so text never collapses to mid-gray on a mid-gray button face.
    @inline(__always)
    private func historicalChromeInk(_ sw: EraSW, _ m: MacOSControlMetrics, isWindowActive: Bool = true, faceLum: Float? = nil) -> SIMD4<Float> {
        let ink97 = isWindowActive ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(0.45, 0.45, 0.47, 1)
        let ink01 = isWindowActive ? SIMD4<Float>(0.03, 0.06, 0.12, 0.98) : SIMD4<Float>(0.06, 0.08, 0.12, 0.65)
        let ink07 = isWindowActive ? SIMD4<Float>(0.08, 0.08, 0.10, 0.98) : SIMD4<Float>(0.10, 0.10, 0.12, 0.65)
        if let lum = faceLum, eraTimeline == .macOS, !palette.isLight, (sw.w84 + sw.w97 + sw.w01 + sw.w07) > 0.05, (sw.w12 + sw.w14 + sw.w26) > 0.05 {
            return lum > 0.46 ? SIMD4<Float>(0.05, 0.05, 0.07, 0.96) : m.labelPrimary
        }
        return blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            ink97,
            ink01,
            ink07,
            m.labelPrimary,
            m.labelPrimary,
            m.labelPrimary,
            sw: sw
        )
    }

    /// Window-background label ink: strictly pure 1-bit black in light 1984 System 1; dims uniformly to #737378 in inactive 1997 Platinum.
    @inline(__always)
    private func historicalLabelInk(_ sw: EraSW, _ m: MacOSControlMetrics, isEnabled: Bool, isWindowActive: Bool = true) -> SIMD4<Float> {
        guard isEnabled else { return m.labelDisabled }
        if sw.w84 > 0.5 && palette.isLight { return SIMD4<Float>(0, 0, 0, 1) }
        if !isWindowActive && sw.w97 > 0.05 {
            return mix4(m.labelPrimary, SIMD4<Float>(0.45, 0.45, 0.47, 1), sw.w97)
        }
        return m.labelPrimary
    }

    // MARK: 1. Historical Push Button

    func drawHistoricalPushButton(
        id: String,
        rect: CGRect,
        title: String,
        symbol: String?,
        style: MacPushButtonStyle,
        isPressed: Bool,
        isFocused: Bool,
        isEnabled: Bool,
        isWindowActive: Bool,
        clipPt: CGRect?,
        layer: RenderLayer,
        zOrder: Int
    ) -> CGRect {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        let isProminent = style == .borderedProminent
        let isDestructive = style == .destructiveProminent
        let down = isPressed && isEnabled
        let black = SIMD4<Float>(0, 0, 0, 1)
        let white = SIMD4<Float>(1, 1, 1, 1)

        // Authentic per-era corner radius: 1984=7.5pt classic rounded Mac button, 1997=4pt Platinum rounded, 2001=12pt Aqua capsule, 2007=11pt Leopard Aqua capsule, 2012=7pt, 2014=4pt Yosemite, 2026=6pt
        let r = blendEraF(7.5, 4.0, 12.0, 11.0, 7.0, 4.0, 6.0, sw: sw)

        // 1984 System 1 & 1997 Mac OS 8 both retain the default Return-key ring when inactive (Mac OS 8 dims it to muted grey #A4A4AA!)
        let ringW = (isProminent && isEnabled) ? (sw.w84 + sw.w97) : 0
        if ringW > 0.02 {
            if sw.w97 > 0.05 {
                let ring97 = rect.insetBy(dx: -4.5, dy: -4.5)
                let ringFill = isWindowActive ? SIMD4<Float>(0.80, 0.80, 0.82, 1) : SIMD4<Float>(0.85, 0.85, 0.87, 1)
                let ringBord = isWindowActive ? SIMD4<Float>(0.13, 0.13, 0.15, 1) : SIMD4<Float>(0.643, 0.643, 0.667, 1) // #A4A4AA inactive
                let grooveCol = isWindowActive ? SIMD4<Float>(0.42, 0.42, 0.45, 1) : SIMD4<Float>(0.72, 0.72, 0.75, 1)
                addRect(ring97, radiusPt: r + 4.5, fill: ringFill, border: ringBord, borderWidthPt: 1.0, opacity: sw.w97, clipPt: clipPt, layer: layer, materialTag: isWindowActive ? 6.0 : 0.0, materialStrength: 1.0, bypassStyleTransform: true)
                addRect(rect.insetBy(dx: -1.0, dy: -1.0), radiusPt: r + 1.0, fill: grooveCol, opacity: sw.w97, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            }
            if sw.w84 > 0.05 {
                // System 1: authentic QuickDraw PenSize(3,3); InsetRect(-4,-4); FrameRoundRect(16,16) -> 3pt ring, 1pt white gap, 8pt radius
                let ring84 = rect.insetBy(dx: -4.0, dy: -4.0)
                addRect(ring84, radiusPt: 8.0, fill: white, border: black, borderWidthPt: 3.0, opacity: sw.w84, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            }
        }

        // Soft drop shadow for 2001 Aqua / 2009 Snow Leopard / 2012 iOS 6 / 2014 Yosemite subtle lift (flattens when depressed)
        let shadA = (sw.w01 * (isProminent ? 0.26 : 0.13) + sw.w07 * 0.11 + sw.w12 * 0.20 + sw.w14 * 0.08) * (down ? 0.55 : 1.0)
        if shadA > 0.02 && isEnabled {
            let sCol = (isProminent && sw.w01 > 0.4)
                ? SIMD4<Float>(0.05, 0.28, 0.72, shadA)
                : SIMD4<Float>(0, 0, 0, shadA)
            let sSigma: Float = sw.w07 > 0.4 ? 1.6 : 2.6
            let sOffY: Float = sw.w07 > 0.4 ? (down ? 0.4 : 0.8) : (down ? 0.6 : 1.1)
            addSoftShadow(rect, radiusPt: r, sigmaPt: sSigma, offsetYPt: sOffY, color: sCol, clipPt: clipPt, layer: layer)
        }
        // 2014 Yosemite crisp 1pt drop shadow under light-mode push buttons
        if sw.w14 > 0.05 && isEnabled && palette.isLight && eraTimeline != .iOS {
            addRect(rect.offsetBy(dx: 0, dy: down ? 0.5 : 1.0), radiusPt: r, fill: SIMD4<Float>(0, 0, 0, 0.11), opacity: sw.w14, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        // 1984 System 1: strict 1-bit — white face / black ink, hard full inversion while pressed
        let fill84: SIMD4<Float> = down ? black : white
        let text84: SIMD4<Float> = !isEnabled ? SIMD4<Float>(0, 0, 0, 0.38) : (down ? white : black)

        // 1997 Mac OS 8 Platinum: depressed charcoal #66666B with pure white ink; dims to #737378 when inactive
        let fill97 = !isEnabled ? SIMD4<Float>(0.88, 0.88, 0.88, 1) : (down ? SIMD4<Float>(0.400, 0.400, 0.420, 1) : SIMD4<Float>(0.865, 0.865, 0.870, 1))
        let text97 = (!isEnabled || !isWindowActive) ? SIMD4<Float>(0.45, 0.45, 0.47, 1) : (down ? white : SIMD4<Float>(0.0, 0.0, 0.0, 0.98))

        // 2001 OS X Aqua liquid gel body (dims to clear secondary / muted rose-silver glass when window is inactive!)
        let activeProm = isProminent && isWindowActive
        let activeDest = isDestructive && isWindowActive
        let aqua: (top: SIMD4<Float>, bot: SIMD4<Float>) = {
            if !isEnabled { return (SIMD4<Float>(0.86, 0.88, 0.92, 0.65), SIMD4<Float>(0.90, 0.92, 0.95, 0.65)) }
            if activeProm {
                return down ? (SIMD4<Float>(0.01, 0.17, 0.52, 1), SIMD4<Float>(0.08, 0.36, 0.80, 1))
                            : (SIMD4<Float>(0.06, 0.34, 0.84, 1), SIMD4<Float>(0.34, 0.68, 1.00, 1))
            }
            if activeDest {
                return down ? (SIMD4<Float>(0.44, 0.02, 0.04, 1), SIMD4<Float>(0.70, 0.12, 0.12, 1))
                            : (SIMD4<Float>(0.72, 0.08, 0.10, 1), SIMD4<Float>(1.00, 0.44, 0.42, 1))
            }
            if isDestructive {
                return (SIMD4<Float>(0.87, 0.80, 0.81, 1), SIMD4<Float>(0.96, 0.92, 0.93, 1))
            }
            return down ? (SIMD4<Float>(0.60, 0.67, 0.78, 1), SIMD4<Float>(0.80, 0.86, 0.94, 1))
                        : (SIMD4<Float>(0.85, 0.89, 0.95, 1), SIMD4<Float>(1.00, 1.00, 1.00, 1))
        }()
        let text01: SIMD4<Float> = !isEnabled ? SIMD4<Float>(0.45, 0.48, 0.54, 0.75) : ((style == .bordered || (!activeProm && !activeDest)) ? SIMD4<Float>(0.03, 0.06, 0.12, isWindowActive ? 0.98 : 0.65) : SIMD4<Float>(1, 1, 1, 0.98))

        // 2009 OS X Snow Leopard: crisp porcelain #FFFFFF -> #E5E5E9 secondary, rich wet Sapphire/Ruby Aqua water-gel via specialMaterial=7!
        let leo: (top: SIMD4<Float>, bot: SIMD4<Float>) = {
            if !isEnabled { return (SIMD4<Float>(0.96, 0.96, 0.97, 0.72), SIMD4<Float>(0.88, 0.88, 0.90, 0.72)) }
            if activeProm {
                return down ? (SIMD4<Float>(0.10, 0.36, 0.78, 1), SIMD4<Float>(0.10, 0.36, 0.78, 1))
                            : (SIMD4<Float>(0.14, 0.49, 0.94, 1), SIMD4<Float>(0.14, 0.49, 0.94, 1))
            }
            if activeDest {
                return down ? (SIMD4<Float>(0.66, 0.10, 0.10, 1), SIMD4<Float>(0.66, 0.10, 0.10, 1))
                            : (SIMD4<Float>(0.86, 0.16, 0.16, 1), SIMD4<Float>(0.86, 0.16, 0.16, 1))
            }
            return down ? (SIMD4<Float>(0.824, 0.824, 0.847, 1), SIMD4<Float>(0.902, 0.902, 0.918, 1))
                        : (SIMD4<Float>(1.000, 1.000, 1.000, 1), SIMD4<Float>(0.898, 0.898, 0.914, 1))
        }()
        // Authentic Mac OS X 10.6 Snow Leopard drew crisp BLACK ink on translucent Aqua default pills (white text arrived in 10.10 Yosemite!)
        let text07: SIMD4<Float> = !isEnabled ? SIMD4<Float>(0.46, 0.46, 0.48, 0.78) : (activeDest ? SIMD4<Float>(1, 1, 1, 0.98) : SIMD4<Float>(0.04, 0.05, 0.07, isWindowActive ? 0.98 : 0.65))

        // 2012 iOS 6
        let press12: Float = down ? 0.82 : 1.0
        let fill12Base: SIMD4<Float> = !isEnabled ? SIMD4<Float>(0.78, 0.80, 0.84, 0.7) : (isProminent ? SIMD4<Float>(0.12, 0.42, 0.86, 1) : (isDestructive ? SIMD4<Float>(0.80, 0.14, 0.17, 1) : (palette.isLight ? SIMD4<Float>(0.88, 0.90, 0.93, 1) : SIMD4<Float>(0.22, 0.24, 0.28, 1))))
        let fill12 = fill12Base * SIMD4<Float>(press12, press12, press12, 1)
        let text12: SIMD4<Float> = (style == .bordered) ? (palette.isLight ? SIMD4<Float>(0.10, 0.12, 0.16, 0.96) : SIMD4<Float>(0.96, 0.97, 0.99, 0.96)) : SIMD4<Float>(1, 1, 1, 0.98)

        // 2014 OS X Yosemite / iOS 7: crisp #FFFFFF secondary, subtle vertical gradient #3C99FC -> #0F7DF8 primary
        let yosBlueTop = down ? SIMD4<Float>(0.02, 0.42, 0.88, 1.0) : SIMD4<Float>(0.235, 0.600, 0.988, 1.0)
        let yosBlueBot = down ? SIMD4<Float>(0.0, 0.34, 0.80, 1.0) : SIMD4<Float>(0.059, 0.490, 0.973, 1.0)
        let yosRed = down ? SIMD4<Float>(0.86, 0.18, 0.15, 1.0) : SIMD4<Float>(1.0, 0.231, 0.188, 1.0)
        let yosSec = palette.isLight
            ? (down ? SIMD4<Float>(0.89, 0.89, 0.91, 1.0) : SIMD4<Float>(1.0, 1.0, 1.0, 1.0))
            : (down ? SIMD4<Float>(0.32, 0.325, 0.34, 1.0) : SIMD4<Float>(0.24, 0.245, 0.26, 1.0))
        let fill14: SIMD4<Float> = !isEnabled ? m.controlFillDisabled : (activeProm ? yosBlueTop : (activeDest ? yosRed : yosSec))
        let fill14Bot: SIMD4<Float> = !isEnabled ? m.controlFillDisabled : (activeProm ? yosBlueBot : (activeDest ? yosRed : yosSec))
        let text14: SIMD4<Float> = !isEnabled ? m.labelDisabled : ((style == .bordered || (!activeProm && !activeDest)) ? (eraTimeline == .iOS ? SIMD4<Float>(0.0, 0.478, 1.0, 1.0) : (isDestructive ? (palette.isLight ? SIMD4<Float>(0.78, 0.24, 0.22, 0.78) : SIMD4<Float>(1.0, 0.56, 0.52, 0.98)) : m.labelPrimary)) : SIMD4<Float>(1, 1, 1, 0.98))

        // 2026 Liquid Glass (prominent & destructive dim to neutral control surface when window is inactive!)
        let fill26: SIMD4<Float> = !isEnabled ? m.controlFillDisabled : (activeProm ? (isPressed ? m.accentBluePressed : m.accentBlue) : (activeDest ? (isPressed ? m.destructiveRedPressed : m.destructiveRed) : (isPressed ? m.controlFillPressed : m.controlFill)))
        let text26: SIMD4<Float> = !isEnabled ? m.labelDisabled : ((style == .bordered || (!activeProm && !activeDest)) ? (isDestructive ? SIMD4<Float>(1.0, 0.38, 0.34, 0.72) : m.labelPrimary) : SIMD4<Float>(1, 1, 1, 0.98))

        let crossMac35 = (eraTimeline == .macOS && !palette.isLight && sw.w07 > 0.05 && sw.w14 > 0.05)
        let rawFill = blendEra4(fill84, fill97, aqua.top, leo.top, fill12, fill14, fill26, sw: sw)
        let rawFillBottom = blendEra4(fill84, fill97, aqua.bot, leo.bot, fill12, fill14Bot, fill26, sw: sw)
        let finalFill: SIMD4<Float> = {
            if crossMac35 && isEnabled {
                if activeProm { return down ? SIMD4<Float>(0.02, 0.26, 0.72, 1.0) : SIMD4<Float>(0.03, 0.35, 0.82, 1.0) }
                if activeDest { return down ? SIMD4<Float>(0.56, 0.06, 0.07, 1.0) : SIMD4<Float>(0.70, 0.08, 0.09, 1.0) }
            }
            return rawFill
        }()
        let finalFillBottom: SIMD4<Float> = {
            if crossMac35 && isEnabled {
                if activeProm { return down ? SIMD4<Float>(0.01, 0.22, 0.66, 1.0) : SIMD4<Float>(0.01, 0.28, 0.74, 1.0) }
                if activeDest { return down ? SIMD4<Float>(0.50, 0.05, 0.06, 1.0) : SIMD4<Float>(0.62, 0.07, 0.08, 1.0) }
            }
            return rawFillBottom
        }()
        // Avoid mid-grey pale text at 1.5 (1997 dark ink -> 2001 white ink on colored Aqua pills)
        // and at 3.5 in Dark Mode (2009 Snow Leopard light porcelain -> 2014 Yosemite dark push buttons).
        let midFillLum = finalFill.x * 0.2126 + finalFill.y * 0.7152 + finalFill.z * 0.0722
        let finalText: SIMD4<Float> = {
            if sw.w97 > 0.1 && sw.w01 > 0.1 && (activeProm || activeDest) && isEnabled {
                return midFillLum < 0.62 ? SIMD4<Float>(1, 1, 1, 0.98) : SIMD4<Float>(0.02, 0.03, 0.05, 0.98)
            }
            if crossMac35 && isEnabled {
                if activeProm || activeDest {
                    return SIMD4<Float>(1, 1, 1, 0.98)
                }
                if isDestructive {
                    return midFillLum > 0.46 ? SIMD4<Float>(0.30, 0.01, 0.01, 0.98) : text14
                }
                return midFillLum > 0.46 ? SIMD4<Float>(0.04, 0.05, 0.07, 0.96) : text14
            }
            return blendEra4(text84, text97, text01, text07, text12, text14, text26, sw: sw)
        }()

        let b84 = SIMD4<Float>(0, 0, 0, isEnabled ? 1.0 : 0.45)
        let b97 = SIMD4<Float>(0.18, 0.18, 0.20, isEnabled ? 0.92 : 0.45)
        let b01 = (style == .bordered || (!activeProm && !activeDest)) ? SIMD4<Float>(0.42, 0.50, 0.62, isWindowActive ? 0.65 : 0.52) : (activeDest ? SIMD4<Float>(0.50, 0.04, 0.06, 0.70) : SIMD4<Float>(0.04, 0.22, 0.56, 0.65))
        let b07 = (style == .bordered || (!activeProm && !activeDest)) ? SIMD4<Float>(0.588, 0.588, 0.612, isEnabled ? (isWindowActive ? 1.0 : 0.78) : 0.6) : (activeDest ? SIMD4<Float>(0.620, 0.110, 0.110, 0.94) : SIMD4<Float>(0.114, 0.357, 0.749, 0.95))
        let b12 = SIMD4<Float>(0.18, 0.22, 0.30, 0.65)
        let b14: SIMD4<Float> = {
            if eraTimeline == .iOS && style == .bordered { return SIMD4<Float>(0.0, 0.478, 1.0, 1.0) }
            guard palette.isLight else { return SIMD4<Float>(1, 1, 1, 0.20) }
            if !isEnabled || style == .bordered || (!activeProm && !activeDest) { return SIMD4<Float>(0.776, 0.776, 0.800, isEnabled ? 1.0 : 0.6) }
            return activeDest ? SIMD4<Float>(0.86, 0.17, 0.14, 1.0) : SIMD4<Float>(0.0, 0.42, 0.92, 1.0)
        }()
        let finalBorder = blendEra4(b84, b97, b01, b07, b12, b14, m.highContrastBorder, sw: sw)
        let finalBorderW = blendEraF(1.0, 1.0, 0.85, 1.0, 0.85, 0.75, m.highContrastBorderWidth, sw: sw)

        var mat: Float = 0
        var matStr: Float = 1.0
        var bypass = false
        if sw.w97 > 0.45 {
            // Depressed Platinum flattens its raised chamfer (inverse bevel painted below)
            mat = 6.0; matStr = down ? sw.w97 * 0.3 : sw.w97; bypass = true
        } else if sw.w01 > 0.35 {
            bypass = true
            if isProminent && isEnabled && isWindowActive && !down {
                mat = 4.0; matStr = sw.w01 // pulsing Cobalt default gel
            }
        } else if sw.w07 > 0.45 {
            bypass = true
            if isEnabled && (activeProm || activeDest) && !crossMac35 {
                mat = 7.0; matStr = sw.w07
            }
        } else if sw.w84 > 0.45 || sw.w14 > 0.45 {
            bypass = true
        }

        addRect(rect, radiusPt: r, fill: finalFill, fillBottom: finalFillBottom, border: finalBorder, borderWidthPt: finalBorderW, continuous: sw.w26 > 0.5, clipPt: clipPt, layer: layer, materialTag: mat, materialStrength: matStr, bypassStyleTransform: bypass)

        // 1997 Platinum depressed inverse bevel: dark inner top/left shadow lines
        if sw.w97 > 0.05 && down {
            let shade = SIMD4<Float>(0.20, 0.20, 0.22, 0.85)
            addRect(CGRect(x: rect.minX + 2.0, y: rect.minY + 1.0, width: rect.width - 4.0, height: 1.0), fill: shade, opacity: sw.w97, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            addRect(CGRect(x: rect.minX + 1.0, y: rect.minY + 2.0, width: 1.0, height: rect.height - 4.0), fill: shade, opacity: sw.w97, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }
        // 2001 Aqua liquid-glass capsule optics (skip when mat == 4.0 because the GPU SDF shader already renders concentric Aqua optics; soften when inactive!)
        if sw.w01 > 0.05 && isEnabled && mat != 4.0 && (isWindowActive || !isDestructive) {
            drawAquaGelOptics(rect, radiusPt: r, strength: sw.w01 * (isWindowActive ? 1.0 : 0.65), pressed: down, clipPt: clipPt, layer: layer)
        }
        // 2009 Snow Leopard: glazed porcelain top highlight + subtle bottom bounce on white Secondary pills (wet Sapphire/Ruby uses GPU mat=7!)
        if sw.w07 > 0.05 && isEnabled {
            if style == .bordered || (!activeProm && !activeDest) {
                // Keep top specular strictly inside the flat inner chord of the capsule so it never cuts across the curved border!
                let topInset = max(2.0, min(rect.width * 0.42, CGFloat(r) + 0.5))
                let topW = rect.width - topInset * 2.0
                if topW > 4.0 {
                    addRect(CGRect(x: rect.minX + topInset, y: rect.minY + 1.2, width: topW, height: 1.0), radiusPt: 0.5, fill: SIMD4<Float>(1, 1, 1, down ? 0.30 : 0.78), opacity: sw.w07, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                }
                if !down {
                    let botInset = max(2.5, min(rect.width * 0.42, CGFloat(r) * 0.85))
                    let botW = rect.width - botInset * 2.0
                    if botW > 4.0 {
                        let botGlowR = CGRect(x: rect.minX + botInset, y: rect.maxY - rect.height * 0.28, width: botW, height: rect.height * 0.20)
                        addRect(botGlowR, radiusPt: Float(botGlowR.height * 0.5), fill: SIMD4<Float>(1, 1, 1, 0.0), fillBottom: SIMD4<Float>(1, 1, 1, 0.28), opacity: sw.w07, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                    }
                }
            } else if mat != 7.0 {
                drawLeopardSheen(rect, radiusPt: r, strength: sw.w07, pressed: down, clipPt: clipPt, layer: layer)
            }
        }

        let fontSize: CGFloat = sw.w84 >= 0.5 ? 12.0 : 13.0
        let fontRole: FontRole = sw.w84 >= 0.5 ? .medium : ((style != .bordered) ? .medium : (sw.w01 > 0.5 && style == .borderedProminent ? .semibold : .regular))
        let iconW: Float = symbol != nil ? 14.0 : 0.0
        let iconGap: Float = (symbol != nil && !title.isEmpty) ? 4.5 : 0.0
        let textW = title.isEmpty ? 0 : Float(atlas.measureWidth(text: title, role: fontRole, sizePt: fontSize))
        let totalW = iconW + iconGap + textW
        let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
        let midY = Float(rect.midY)

        if let sym = symbol {
            drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY, pointSize: 12, role: .medium, color: finalText, clipPt: clipPt, layer: layer)
        }
        if !title.isEmpty {
            drawText(title, xPt: startX + iconW + iconGap, yPt: midY - 8.0, role: fontRole, sizePt: fontSize, color: finalText, clipPt: clipPt, layer: layer)
        }

        registerHit(HitRegion(id: id, rectPt: rect, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: title.isEmpty ? (symbol ?? id) : title, isEnabled: isEnabled))
        return rect
    }

    // MARK: 2. Historical Switch

    private func historicalSwitchThumbSizePt(_ sw: EraSW) -> CGSize {
        CGSize(
            width: CGFloat(blendEraF(20.0, 22.0, 22.0, 22.0, 22.0, 20.0, 32.0, sw: sw)),
            height: CGFloat(blendEraF(20.0, 20.0, 20.0, 20.0, 22.0, 20.0, 20.0, sw: sw))
        )
    }

    func drawHistoricalSwitch(
        id: String,
        origin: CGPoint,
        label: String?,
        progress: Float,
        isOn: Bool,
        isEnabled: Bool,
        isWindowActive: Bool,
        clipPt: CGRect?,
        layer: RenderLayer,
        zOrder: Int
    ) -> CGRect {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        var x = origin.x
        let switchH = MacOSControls.switchTrackSizePt.height
        let switchW = MacOSControls.switchTrackSizePt.width
        if let lbl = label, !lbl.isEmpty {
            let lblW = CGFloat(atlas.measureWidth(text: lbl, role: .regular, sizePt: 13.0))
            drawText(lbl, xPt: Float(x), yPt: Float(origin.y + 4.0), role: .regular, sizePt: 13.0, color: historicalLabelInk(sw, m, isEnabled: isEnabled, isWindowActive: isWindowActive), clipPt: clipPt, layer: layer)
            x += lblW + 8.0
        }

        let trackRect = CGRect(x: x, y: origin.y, width: switchW, height: switchH)
        let p = max(0, min(1, progress))
        let trackR = blendEraF(0.0, 2.0, 12.0, 5.0, 12.0, 12.0, 12.0, sw: sw)

        let onCol = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            isWindowActive ? SIMD4<Float>(0.36, 0.36, 0.78, 1) : SIMD4<Float>(0.62, 0.62, 0.66, 1),
            isWindowActive ? SIMD4<Float>(0.08, 0.44, 0.92, 1) : SIMD4<Float>(0.68, 0.71, 0.76, 1),
            isWindowActive ? SIMD4<Float>(0.188, 0.518, 0.933, 1) : SIMD4<Float>(0.72, 0.73, 0.76, 1), // 2009 Snow Leopard luminous Sapphire / inactive silver!
            isWindowActive ? SIMD4<Float>(0.14, 0.46, 0.88, 1) : SIMD4<Float>(0.64, 0.66, 0.70, 1),
            isWindowActive ? SIMD4<Float>(0.298, 0.851, 0.392, 1) : ((eraTimeline == .macOS && !palette.isLight) ? SIMD4<Float>(0.32, 0.33, 0.36, 1) : SIMD4<Float>(0.76, 0.76, 0.79, 1)),
            m.switchTrackOn,
            sw: sw
        )
        let offCol = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.76, 0.76, 0.78, 1),
            SIMD4<Float>(0.82, 0.85, 0.90, 1),
            SIMD4<Float>(0.886, 0.886, 0.902, 1), // 2009 Snow Leopard crisp pale-silver recess!
            SIMD4<Float>(0.84, 0.86, 0.89, 1),
            palette.isLight ? SIMD4<Float>(0.96, 0.96, 0.97, 1) : SIMD4<Float>(0.20, 0.205, 0.22, 1),
            m.switchTrackOff,
            sw: sw
        )
        let trackFill = (onCol * p + offCol * (1.0 - p)) * (isEnabled ? 1.0 : 0.55)
        let trackFillBot: SIMD4<Float> = (sw.w07 > 0.45 && eraTimeline == .macOS && isWindowActive && p > 0.45)
            ? SIMD4<Float>(0.431, 0.722, 1.0, 1.0) * (isEnabled ? 1.0 : 0.55)
            : trackFill
        let trackBorder = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0.22, 0.22, 0.24, 1),
            SIMD4<Float>(0.35, 0.44, 0.58, 0.65),
            (isWindowActive && p > 0.45) ? SIMD4<Float>(0.11, 0.34, 0.72, 0.90) : SIMD4<Float>(0.38, 0.38, 0.41, 0.82),
            SIMD4<Float>(0.25, 0.30, 0.38, 0.72),
            palette.isLight ? SIMD4<Float>(0.78, 0.78, 0.82, 1.0 - p * 0.8) : SIMD4<Float>(1, 1, 1, 0.22),
            m.highContrastBorder,
            sw: sw
        )
        let trackBorderW = blendEraF(1.0, 1.0, 0.85, 0.90, 0.90, 1.25 * (1.0 - p * 0.75), m.highContrastBorderWidth, sw: sw)
        let trackMat: Float = (sw.w84 > 0.5 && p < 0.5) ? 1.0 : ((sw.w97 > 0.4 || sw.w01 > 0.4 || sw.w07 > 0.4 || sw.w12 > 0.4) ? 5.0 : 0.0)
        addRect(trackRect, radiusPt: trackR, fill: trackFill, fillBottom: trackFillBot, border: trackBorder, borderWidthPt: trackBorderW, clipPt: clipPt, layer: layer, materialTag: trackMat, bypassStyleTransform: true)
        if sw.w07 > 0.45 && eraTimeline == .macOS {
            addRect(CGRect(x: trackRect.minX + 2, y: trackRect.minY + 1.0, width: trackRect.width - 4, height: 2.2), radiusPt: 1.5, fill: SIMD4<Float>(0, 0, 0, 0.18 * sw.w07), fillBottom: SIMD4<Float>(0, 0, 0, 0), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        if sw.w12 > 0.25 || (sw.w07 > 0.25 && eraTimeline == .iOS) {
            let lblA = max(sw.w12, eraTimeline == .iOS ? sw.w07 : 0)
            if p > 0.4 {
                drawText("ON", xPt: Float(trackRect.minX + 8.5), yPt: Float(trackRect.midY - 6.0), role: .bold, sizePt: 9.5, color: SIMD4<Float>(1, 1, 1, 0.96 * lblA), clipPt: clipPt, layer: layer)
            } else {
                drawText("OFF", xPt: Float(trackRect.maxX - 24.5), yPt: Float(trackRect.midY - 6.0), role: .bold, sizePt: 9.0, color: SIMD4<Float>(0.38, 0.40, 0.44, 0.92 * lblA), clipPt: clipPt, layer: layer)
            }
        }

        let thumbSize = historicalSwitchThumbSizePt(sw)
        let thumbW = thumbSize.width
        let thumbH = thumbSize.height
        let inset = (switchH - thumbH) * 0.5
        let travel = eraMacSwitchThumbTravelPt
        let thumbRect = CGRect(x: trackRect.minX + inset + travel * CGFloat(p), y: trackRect.minY + inset, width: thumbW, height: thumbH)
        let thumbR = blendEraF(0.0, 2.0, Float(thumbH * 0.5), 4.0, Float(thumbH * 0.5), Float(thumbH * 0.5), Float(thumbH * 0.5), sw: sw)

        if sw.w84 < 0.7 {
            addSoftShadow(thumbRect, radiusPt: thumbR, sigmaPt: 2.6, offsetYPt: 1.0, color: SIMD4<Float>(0, 0, 0, 0.24 * (1.0 - sw.w84)), clipPt: clipPt, layer: layer)
        }
        let thumbMat: Float = sw.w12 > 0.4 ? 3.0 : (sw.w97 > 0.4 ? 6.0 : ((sw.w07 > 0.4 && eraTimeline == .iOS) ? 7.0 : 0.0))
        let thumbStr: Float = sw.w97 > 0.4 ? 2.5 : 1.0
        let thumbFill = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.88, 0.88, 0.89, 1),
            SIMD4<Float>(0.97, 0.985, 1, 1),
            eraTimeline == .iOS ? SIMD4<Float>(0.90, 0.90, 0.91, 1) : SIMD4<Float>(1.000, 1.000, 1.000, 1),
            SIMD4<Float>(0.92, 0.93, 0.95, 1),
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(1, 1, 1, 1),
            sw: sw
        )
        let thumbFillBottom = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.88, 0.88, 0.89, 1),
            SIMD4<Float>(0.97, 0.985, 1, 1),
            eraTimeline == .iOS ? SIMD4<Float>(0.90, 0.90, 0.91, 1) : SIMD4<Float>(0.894, 0.894, 0.910, 1),
            SIMD4<Float>(0.92, 0.93, 0.95, 1),
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(1, 1, 1, 1),
            sw: sw
        )
        let thumbBorder = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0.22, 0.22, 0.24, 1),
            SIMD4<Float>(0.45, 0.55, 0.70, 0.75),
            eraTimeline == .iOS ? SIMD4<Float>(0.36, 0.36, 0.39, 0.82) : SIMD4<Float>(0.557, 0.557, 0.580, 0.92),
            SIMD4<Float>(0.42, 0.44, 0.48, 0.85),
            SIMD4<Float>(0, 0, 0, 0.14),
            .zero,
            sw: sw
        )
        addRect(thumbRect, radiusPt: thumbR, fill: thumbFill, fillBottom: thumbFillBottom, border: thumbBorder, borderWidthPt: blendEraF(1.0, 1.0, 0.75, 0.85, 0.75, 0.5, 0.0, sw: sw), clipPt: clipPt, layer: layer, materialTag: thumbMat, materialStrength: thumbStr, bypassStyleTransform: sw.w01 < 0.4)
        if sw.w07 > 0.45 && eraTimeline == .macOS {
            // Crisp top catch-light + subtle 3-line brushed metallic grip on Snow Leopard switch thumb
            addRect(CGRect(x: thumbRect.minX + 2.5, y: thumbRect.minY + 1.0, width: thumbRect.width - 5.0, height: 1.0), fill: SIMD4<Float>(1, 1, 1, 0.92 * sw.w07), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            for gx in [-3.0, 0.0, 3.0] as [CGFloat] {
                addRect(CGRect(x: thumbRect.midX + gx - 0.4, y: thumbRect.midY - 4.0, width: 0.8, height: 8.0), fill: SIMD4<Float>(0.52, 0.52, 0.55, 0.42 * sw.w07), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            }
        }

        let fullRect = CGRect(x: origin.x, y: origin.y, width: trackRect.maxX - origin.x, height: switchH)
        registerHit(HitRegion(id: id, rectPt: fullRect, clipRectPt: clipPt, zOrder: zOrder, role: .toggle, label: label ?? id, value: isOn ? "1" : "0", isSelected: isOn, isEnabled: isEnabled))
        return fullRect
    }

    // MARK: 3. Historical Checkbox (1984 Square `×` -> 1997 Platinum -> 2001 Aqua -> 2007 Leopard -> 2014 Flat)

    func drawHistoricalCheckbox(
        id: String,
        origin: CGPoint,
        label: String,
        state: MacCheckboxState,
        isPressed: Bool,
        isEnabled: Bool,
        isWindowActive: Bool,
        clipPt: CGRect?,
        layer: RenderLayer,
        zOrder: Int
    ) -> CGRect {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        let sz = CGFloat(blendEraF(13.0, 14.0, 14.5, 14.5, 15.0, 15.0, 16.0, sw: sw))
        let boxRect = CGRect(x: origin.x, y: origin.y + (18.0 - sz) * 0.5, width: sz, height: sz)
        let r = blendEraF(0.0, 1.0, 3.5, 3.5, 4.0, 3.5, 5.5, sw: sw)
        let isFilled = state != .off

        let cbActive = isFilled && isWindowActive
        let cbInactiveGrey: SIMD4<Float> = palette.isLight ? SIMD4<Float>(0.78, 0.78, 0.81, 1.0) : SIMD4<Float>(0.34, 0.34, 0.37, 1.0)
        let yosCbInactiveGrey: SIMD4<Float> = (eraTimeline == .macOS && !palette.isLight) ? SIMD4<Float>(0.34, 0.35, 0.38, 1.0) : SIMD4<Float>(0.76, 0.76, 0.79, 1.0)
        let cb07Top: SIMD4<Float> = isFilled
            ? (isWindowActive ? SIMD4<Float>(0.369, 0.655, 0.973, 1) : SIMD4<Float>(0.910, 0.910, 0.925, 1))
            : SIMD4<Float>(1.000, 1.000, 1.000, 1)
        let cb07Bot: SIMD4<Float> = isFilled
            ? (isWindowActive ? SIMD4<Float>(0.369, 0.655, 0.973, 1) : SIMD4<Float>(0.847, 0.847, 0.863, 1))
            : SIMD4<Float>(0.902, 0.902, 0.918, 1)
        let fill = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.88, 0.88, 0.89, 1),
            isFilled ? (isWindowActive ? SIMD4<Float>(0.44, 0.74, 1.00, 1) : SIMD4<Float>(0.82, 0.84, 0.88, 1)) : SIMD4<Float>(0.96, 0.975, 1, 1),
            cb07Top,
            isFilled ? (isWindowActive ? SIMD4<Float>(0.14, 0.46, 0.88, 1) : SIMD4<Float>(0.68, 0.70, 0.74, 1)) : SIMD4<Float>(0.92, 0.93, 0.95, 1),
            isFilled ? (isWindowActive ? SIMD4<Float>(0.0, 0.478, 1.0, 1.0) : yosCbInactiveGrey) : (palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0.24, 0.25, 0.28, 1.0)),
            cbActive ? m.checkboxOnFill : (isFilled ? cbInactiveGrey : m.trackOff),
            sw: sw
        ) * (isEnabled ? 1.0 : 0.55)
        let fillBottom = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.88, 0.88, 0.89, 1),
            isFilled ? (isWindowActive ? SIMD4<Float>(0.44, 0.74, 1.00, 1) : SIMD4<Float>(0.82, 0.84, 0.88, 1)) : SIMD4<Float>(0.96, 0.975, 1, 1),
            cb07Bot,
            isFilled ? (isWindowActive ? SIMD4<Float>(0.14, 0.46, 0.88, 1) : SIMD4<Float>(0.68, 0.70, 0.74, 1)) : SIMD4<Float>(0.92, 0.93, 0.95, 1),
            isFilled ? (isWindowActive ? SIMD4<Float>(0.0, 0.478, 1.0, 1.0) : yosCbInactiveGrey) : (palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0.24, 0.25, 0.28, 1.0)),
            cbActive ? m.checkboxOnFill : (isFilled ? cbInactiveGrey : m.trackOff),
            sw: sw
        ) * (isEnabled ? 1.0 : 0.55)
        let cb07Border = cbActive ? SIMD4<Float>(0.161, 0.376, 0.678, 0.94) : SIMD4<Float>(0.580, 0.580, 0.604, isWindowActive ? 0.95 : 0.72)
        let border = blendEra4(
            SIMD4<Float>(0, 0, 0, isEnabled ? 1 : 0.45),
            SIMD4<Float>(0.18, 0.18, 0.20, isEnabled ? 0.95 : 0.45),
            SIMD4<Float>(0.26, 0.42, 0.68, isWindowActive ? 0.82 : 0.55),
            cb07Border,
            SIMD4<Float>(0.26, 0.30, 0.38, 0.75),
            cbActive ? .zero : (palette.isLight ? SIMD4<Float>(0.66, 0.66, 0.70, 1.0) : SIMD4<Float>(1, 1, 1, 0.30)),
            m.highContrastBorder,
            sw: sw
        )
        let mat: Float = sw.w97 > 0.45 ? 6.0 : ((sw.w07 > 0.45 && (cbActive || eraTimeline == .iOS)) ? 7.0 : 0.0)
        addRect(boxRect, radiusPt: r, fill: fill, fillBottom: fillBottom, border: border, borderWidthPt: blendEraF(1.0, 1.0, 0.85, 0.90, 0.85, 0.90, m.highContrastBorderWidth, sw: sw), clipPt: clipPt, layer: layer, materialTag: mat, bypassStyleTransform: sw.w01 < 0.45)

        // Authentic OS X 10.0-10.6 Aqua & Leopard drew crisp BLACK checkmarks on translucent sky-blue gel (white marks arrived in Yosemite 2014!)
        let darkMark = (sw.w84 + sw.w97 + sw.w01 + sw.w07) + ((!isWindowActive && (palette.isLight || eraTimeline != .macOS)) ? sw.w14 : 0)
        let darkMarkInk: SIMD4<Float> = {
            if sw.w84 > 0.5 { return SIMD4<Float>(0, 0, 0, isEnabled ? 1.0 : 0.45) }
            if sw.w97 > 0.5 && !isWindowActive { return SIMD4<Float>(0.45, 0.45, 0.47, 1.0) }
            return SIMD4<Float>(0.04, 0.05, 0.08, isEnabled ? (isWindowActive ? 0.96 : 0.62) : 0.45)
        }()
        let boxLum = fill.x * 0.2126 + fill.y * 0.7152 + fill.z * 0.0722
        let markCol: SIMD4<Float> = (eraTimeline == .macOS && !palette.isLight && sw.w07 > 0.05 && sw.w14 > 0.05)
            ? (boxLum > 0.46 ? SIMD4<Float>(0.04, 0.05, 0.08, isEnabled ? 0.96 : 0.45) : SIMD4<Float>(1, 1, 1, isEnabled ? 0.98 : 0.55))
            : mix4(SIMD4<Float>(1, 1, 1, isEnabled ? 0.98 : 0.55), darkMarkInk, min(1.0, darkMark))
        if state == .on {
            let sym = sw.w84 > 0.5 ? "xmark" : "checkmark"
            drawSymbol(sym, centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.midY + 0.2), pointSize: sw.w84 > 0.5 ? 9.0 : 10.0, role: .bold, color: markCol, clipPt: clipPt, layer: layer)
        } else if state == .mixed {
            drawSymbol("minus", centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.midY), pointSize: 10.0, role: .bold, color: markCol, clipPt: clipPt, layer: layer)
        }

        let lblX = boxRect.maxX + 6.0
        let lblW = CGFloat(atlas.measureWidth(text: label, role: .regular, sizePt: 13.0))
        drawText(label, xPt: Float(lblX), yPt: Float(origin.y + 1.0), role: .regular, sizePt: 13.0, color: historicalLabelInk(sw, m, isEnabled: isEnabled, isWindowActive: isWindowActive), clipPt: clipPt, layer: layer)

        let fullRect = CGRect(x: origin.x, y: origin.y, width: (lblX + lblW) - origin.x, height: 18.0)
        registerHit(HitRegion(id: id, rectPt: fullRect, clipRectPt: clipPt, zOrder: zOrder, role: .toggle, label: label, value: state == .on ? "1" : (state == .mixed ? "2" : "0"), isSelected: state == .on, isEnabled: isEnabled))
        return fullRect
    }

    // MARK: 4. Historical Radio Button

    func drawHistoricalRadioButton(
        id: String,
        origin: CGPoint,
        label: String,
        isSelected: Bool,
        isEnabled: Bool,
        isWindowActive: Bool,
        groupID: String?,
        clipPt: CGRect?,
        layer: RenderLayer,
        zOrder: Int
    ) -> CGRect {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        let sz = CGFloat(blendEraF(13.0, 14.0, 15.0, 15.0, 15.5, 15.5, 16.0, sw: sw))
        let circleRect = CGRect(x: origin.x, y: origin.y + (18.0 - sz) * 0.5, width: sz, height: sz)

        let radActive = isSelected && isWindowActive
        let radInactiveGrey: SIMD4<Float> = palette.isLight ? SIMD4<Float>(0.78, 0.78, 0.81, 1.0) : SIMD4<Float>(0.34, 0.34, 0.37, 1.0)
        let yosRadInactiveGrey: SIMD4<Float> = (eraTimeline == .macOS && !palette.isLight) ? SIMD4<Float>(0.34, 0.35, 0.38, 1.0) : SIMD4<Float>(0.76, 0.76, 0.79, 1.0)
        let rad07Top: SIMD4<Float> = isSelected
            ? (isWindowActive ? SIMD4<Float>(0.369, 0.655, 0.973, 1) : SIMD4<Float>(0.910, 0.910, 0.925, 1))
            : SIMD4<Float>(1.000, 1.000, 1.000, 1)
        let rad07Bot: SIMD4<Float> = isSelected
            ? (isWindowActive ? SIMD4<Float>(0.369, 0.655, 0.973, 1) : SIMD4<Float>(0.847, 0.847, 0.863, 1))
            : SIMD4<Float>(0.902, 0.902, 0.918, 1)
        let fill = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.88, 0.88, 0.89, 1),
            isSelected ? (isWindowActive ? SIMD4<Float>(0.44, 0.74, 1.00, 1) : SIMD4<Float>(0.82, 0.84, 0.88, 1)) : SIMD4<Float>(0.96, 0.975, 1, 1),
            rad07Top,
            isSelected ? (isWindowActive ? SIMD4<Float>(0.14, 0.46, 0.88, 1) : SIMD4<Float>(0.68, 0.70, 0.74, 1)) : SIMD4<Float>(0.92, 0.93, 0.95, 1),
            isSelected ? (isWindowActive ? SIMD4<Float>(0.0, 0.478, 1.0, 1.0) : yosRadInactiveGrey) : (palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0.24, 0.25, 0.28, 1.0)),
            radActive ? m.checkboxOnFill : (isSelected ? radInactiveGrey : m.trackOff),
            sw: sw
        )
        let fillBottom = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.88, 0.88, 0.89, 1),
            isSelected ? (isWindowActive ? SIMD4<Float>(0.44, 0.74, 1.00, 1) : SIMD4<Float>(0.82, 0.84, 0.88, 1)) : SIMD4<Float>(0.96, 0.975, 1, 1),
            rad07Bot,
            isSelected ? (isWindowActive ? SIMD4<Float>(0.14, 0.46, 0.88, 1) : SIMD4<Float>(0.68, 0.70, 0.74, 1)) : SIMD4<Float>(0.92, 0.93, 0.95, 1),
            isSelected ? (isWindowActive ? SIMD4<Float>(0.0, 0.478, 1.0, 1.0) : yosRadInactiveGrey) : (palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0.24, 0.25, 0.28, 1.0)),
            radActive ? m.checkboxOnFill : (isSelected ? radInactiveGrey : m.trackOff),
            sw: sw
        )
        let rad07Border = radActive ? SIMD4<Float>(0.161, 0.376, 0.678, 0.94) : SIMD4<Float>(0.580, 0.580, 0.604, isWindowActive ? 0.95 : 0.72)
        let border = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0.18, 0.18, 0.20, 0.95),
            SIMD4<Float>(0.26, 0.42, 0.68, isWindowActive ? 0.82 : 0.55),
            rad07Border,
            SIMD4<Float>(0.26, 0.30, 0.38, 0.75),
            radActive ? .zero : (palette.isLight ? SIMD4<Float>(0.66, 0.66, 0.70, 1.0) : SIMD4<Float>(1, 1, 1, 0.30)),
            m.highContrastBorder,
            sw: sw
        )
        let mat: Float = (sw.w07 > 0.45 && (radActive || eraTimeline == .iOS)) ? 7.0 : 0.0
        addRect(circleRect, radiusPt: Float(sz * 0.5), fill: fill, fillBottom: fillBottom, border: border, borderWidthPt: blendEraF(1.0, 1.0, 0.85, 0.90, 0.85, 0.90, m.highContrastBorderWidth, sw: sw), clipPt: clipPt, layer: layer, materialTag: mat, bypassStyleTransform: sw.w01 < 0.45)

        if isSelected {
            let dotSz = CGFloat(blendEraF(6.0, 6.0, 5.5, 5.5, 5.5, 5.5, 5.0, sw: sw))
            let dotRect = CGRect(x: circleRect.midX - dotSz * 0.5, y: circleRect.midY - dotSz * 0.5, width: dotSz, height: dotSz)
            // Authentic OS X 10.0-10.6 Aqua & Leopard drew crisp BLACK radio dots on glowing sky-blue gel!
            let darkDot = min(1.0, sw.w84 + sw.w97 + sw.w01 + sw.w07 + ((!isWindowActive && (palette.isLight || eraTimeline != .macOS)) ? sw.w14 : 0))
            let darkDotInk: SIMD4<Float> = {
                if sw.w84 > 0.5 { return SIMD4<Float>(0, 0, 0, 1) }
                if sw.w97 > 0.5 && !isWindowActive { return SIMD4<Float>(0.45, 0.45, 0.47, 1) }
                return SIMD4<Float>(0.04, 0.05, 0.08, isWindowActive ? 0.96 : 0.62)
            }()
            let radLum = fill.x * 0.2126 + fill.y * 0.7152 + fill.z * 0.0722
            let dotCol: SIMD4<Float> = (eraTimeline == .macOS && !palette.isLight && sw.w07 > 0.05 && sw.w14 > 0.05)
                ? (radLum > 0.46 ? SIMD4<Float>(0.04, 0.05, 0.08, 0.96) : SIMD4<Float>(1, 1, 1, 1))
                : mix4(SIMD4<Float>(1, 1, 1, 1), darkDotInk, darkDot)
            addRect(dotRect, radiusPt: Float(dotSz * 0.5), fill: dotCol, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        let lblX = circleRect.maxX + 6.0
        let lblW = CGFloat(atlas.measureWidth(text: label, role: .regular, sizePt: 13.0))
        drawText(label, xPt: Float(lblX), yPt: Float(origin.y + 1.0), role: .regular, sizePt: 13.0, color: historicalLabelInk(sw, m, isEnabled: isEnabled, isWindowActive: isWindowActive), clipPt: clipPt, layer: layer)

        let fullRect = CGRect(x: origin.x, y: origin.y, width: (lblX + lblW) - origin.x, height: 18.0)
        registerHit(HitRegion(id: id, rectPt: fullRect, clipRectPt: clipPt, zOrder: zOrder, role: .toggle, label: label, value: isSelected ? "selected" : nil, groupID: groupID, isSelected: isSelected, isEnabled: isEnabled))
        return fullRect
    }

    // MARK: 5. Historical Segmented Control

    func drawHistoricalSegmentedControl(
        idPrefix: String,
        rect: CGRect,
        segments: [String],
        selectedIndex: Int,
        pressedIndex: Int?,
        isWindowActive: Bool,
        clipPt: CGRect?,
        layer: RenderLayer,
        zOrder: Int
    ) -> CGRect {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        let n = segments.count
        let rawWidths: [CGFloat] = segments.map { CGFloat(atlas.measureWidth(text: $0, role: .medium, sizePt: 13.0)) + 28.0 }
        let scaleF = rect.width > 10 ? (rect.width / max(1, rawWidths.reduce(0, +))) : 1.0
        let segWidths = rawWidths.map { $0 * scaleF }
        var segOffsets: [CGFloat] = []
        var curX = rect.minX
        for w in segWidths { segOffsets.append(curX); curX += w }

        let r = blendEraF(0.0, 2.5, 12.0, 4.5, 7.0, 4.0, 6.0, sw: sw)
        let yosBlue = SIMD4<Float>(0.0, 0.478, 1.0, 1.0)
        let bg12 = palette.isLight ? SIMD4<Float>(0.86, 0.88, 0.92, 1) : SIMD4<Float>(0.20, 0.22, 0.26, 1)
        let bg14 = palette.isLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.20, 0.205, 0.22, 1.0)
        if sw.w07 > 0.05 && eraTimeline == .macOS {
            addRect(rect.offsetBy(dx: 0, dy: 1.0), radiusPt: r, fill: SIMD4<Float>(0, 0, 0, 0.09), opacity: sw.w07, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }
        let bgFill = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.865, 0.865, 0.87, 1),
            SIMD4<Float>(0.94, 0.96, 0.99, 1),
            SIMD4<Float>(1.000, 1.000, 1.000, 1), // 2009 Snow Leopard crisp white #FFFFFF ->
            bg12,
            bg14,
            m.controlFill,
            sw: sw
        )
        let bgFillBottom = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.865, 0.865, 0.87, 1),
            SIMD4<Float>(0.94, 0.96, 0.99, 1),
            SIMD4<Float>(0.898, 0.898, 0.914, 1), // -> #E5E5E9
            bg12,
            bg14,
            m.controlFill,
            sw: sw
        )
        let outerBorder = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0.18, 0.18, 0.20, 0.95),
            SIMD4<Float>(0.38, 0.48, 0.62, 0.72),
            SIMD4<Float>(0.588, 0.588, 0.612, 1.0), // crisp Snow Leopard #96969C rim
            SIMD4<Float>(0.24, 0.28, 0.36, 0.75),
            (eraTimeline == .iOS) ? yosBlue : (palette.isLight ? SIMD4<Float>(0.776, 0.776, 0.800, 1.0) : SIMD4<Float>(1, 1, 1, 0.20)),
            m.highContrastBorder,
            sw: sw
        )
        let matBg: Float = sw.w97 > 0.45 ? 6.0 : 0.0
        addRect(rect, radiusPt: r, fill: bgFill, fillBottom: bgFillBottom, border: outerBorder, borderWidthPt: blendEraF(1.0, 1.0, 0.85, 0.90, 0.85, 1.0, m.highContrastBorderWidth, sw: sw), clipPt: clipPt, layer: layer, materialTag: matBg, bypassStyleTransform: sw.w84 > 0.45 || sw.w97 > 0.45 || sw.w07 > 0.45 || sw.w14 > 0.45)

        for i in 1..<n {
            let divX = round(segOffsets[i])
            addRect(CGRect(x: divX, y: rect.minY + 1, width: 1.0, height: rect.height - 2), fill: outerBorder, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        let clampedSel = max(0, min(n - 1, selectedIndex))
        let selRect = CGRect(x: segOffsets[clampedSel], y: rect.minY, width: segWidths[clampedSel], height: rect.height)
        let selActive = isWindowActive
        let selInactiveDark = SIMD4<Float>(0.275, 0.275, 0.275, 1) // #464646 live macOS unemphasizedSelectedContentBackgroundColor
        let selFill = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            selActive ? SIMD4<Float>(0.42, 0.42, 0.45, 1) : SIMD4<Float>(0.70, 0.70, 0.72, 1),
            selActive ? SIMD4<Float>(0.08, 0.44, 0.92, 1) : SIMD4<Float>(0.80, 0.81, 0.84, 1),
            selActive ? SIMD4<Float>(0.431, 0.690, 0.980, 1) : SIMD4<Float>(0.847, 0.847, 0.863, 1), // 2009 Snow Leopard glossy Sapphire / inactive silver
            selActive ? SIMD4<Float>(0.12, 0.40, 0.82, 1) : SIMD4<Float>(0.76, 0.77, 0.80, 1),
            selActive ? yosBlue : ((eraTimeline == .macOS && !palette.isLight) ? selInactiveDark : SIMD4<Float>(0.84, 0.84, 0.86, 1)),
            selActive ? m.accentBlue : (palette.isLight ? SIMD4<Float>(0.84, 0.84, 0.86, 1) : selInactiveDark),
            sw: sw
        )
        let selFillBottom = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            selActive ? SIMD4<Float>(0.42, 0.42, 0.45, 1) : SIMD4<Float>(0.70, 0.70, 0.72, 1),
            selActive ? SIMD4<Float>(0.30, 0.64, 1.00, 1) : SIMD4<Float>(0.80, 0.81, 0.84, 1),
            selActive ? SIMD4<Float>(0.14, 0.49, 0.94, 1) : SIMD4<Float>(0.769, 0.769, 0.784, 1),
            selActive ? SIMD4<Float>(0.12, 0.40, 0.82, 1) : SIMD4<Float>(0.76, 0.77, 0.80, 1),
            selActive ? yosBlue : ((eraTimeline == .macOS && !palette.isLight) ? selInactiveDark : SIMD4<Float>(0.84, 0.84, 0.86, 1)),
            selActive ? m.accentBlue : (palette.isLight ? SIMD4<Float>(0.84, 0.84, 0.86, 1) : selInactiveDark),
            sw: sw
        )
        // Extend the rounded shape past inner divider(s) and clip to `selRect` so ONLY outer end corners are rounded
        // and inner edges meet the vertical divider 100% flush with zero white corner wedges (1:1 Aqua/Leopard/Yosemite!).
        let isFirst = (clampedSel == 0)
        let isLast = (clampedSel == n - 1)
        let extL: CGFloat = isFirst ? 0 : CGFloat(r) * 2.0
        let extR: CGFloat = isLast ? 0 : CGFloat(r) * 2.0
        let selShape = CGRect(x: selRect.minX - extL, y: selRect.minY, width: selRect.width + extL + extR, height: selRect.height)
        let selClip = selRect.intersection(clipPt ?? selRect)
        let crossSeg35 = (eraTimeline == .macOS && !palette.isLight && sw.w07 > 0.05 && sw.w14 > 0.05)
        let selMat: Float = (sw.w07 > 0.45 && selActive && !crossSeg35) ? 7.0 : 0.0
        let selFillFinal: SIMD4<Float> = (crossSeg35 && selActive)
            ? SIMD4<Float>(0.03, 0.34, 0.80, 1.0)
            : ((sw.w07 > 0.45 && selActive) ? SIMD4<Float>(0.14, 0.49, 0.94, 1) : selFill)
        let selFillFinalBot: SIMD4<Float> = (crossSeg35 && selActive)
            ? SIMD4<Float>(0.01, 0.27, 0.72, 1.0)
            : selFillBottom
        addRect(selShape, radiusPt: r, fill: selFillFinal, fillBottom: selFillFinalBot, clipPt: selClip, layer: layer, materialTag: selMat, materialStrength: sw.w07, bypassStyleTransform: true)
        if sw.w01 > 0.05 && selActive {
            drawAquaGelOptics(selShape, radiusPt: r, strength: sw.w01, pressed: pressedIndex == clampedSel, clipPt: selClip, layer: layer)
        }
        if sw.w07 > 0.05 && selActive && selMat == 0 && !crossSeg35 {
            drawLeopardSheen(selShape, radiusPt: r, strength: sw.w07, pressed: pressedIndex == clampedSel, clipPt: selClip, layer: layer)
        }
        // Subtle porcelain lower bounce on unselected Snow Leopard segments
        if sw.w07 > 0.45 {
            let botGloss = CGRect(x: rect.minX + 2, y: rect.maxY - rect.height * 0.28, width: rect.width - 4, height: rect.height * 0.20)
            addRect(botGloss, radiusPt: 2.0, fill: SIMD4<Float>(1, 1, 1, 0), fillBottom: SIMD4<Float>(1, 1, 1, 0.26 * sw.w07), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        // Pressed (unselected) segment visibly depresses — skipped in strict 1-bit 1984 (no translucent greys)
        if let pi = pressedIndex, pi >= 0, pi < n, pi != clampedSel, sw.w84 < 0.5 {
            let pRect = CGRect(x: segOffsets[pi], y: rect.minY, width: segWidths[pi], height: rect.height)
            let pExtL: CGFloat = (pi == 0) ? 0 : CGFloat(r) * 2.0
            let pExtR: CGFloat = (pi == n - 1) ? 0 : CGFloat(r) * 2.0
            let pShape = CGRect(x: pRect.minX - pExtL, y: pRect.minY, width: pRect.width + pExtL + pExtR, height: pRect.height)
            let pClip = pRect.intersection(clipPt ?? pRect)
            let pCol = blendEra4(.zero, SIMD4<Float>(0.20, 0.20, 0.22, 0.35), SIMD4<Float>(0.10, 0.24, 0.50, 0.22), SIMD4<Float>(0, 0, 0, 0.16), SIMD4<Float>(0, 0, 0, 0.14), palette.isLight ? SIMD4<Float>(0, 0, 0, 0.10) : SIMD4<Float>(1, 1, 1, 0.10), SIMD4<Float>(0, 0, 0, 0.10), sw: sw)
            addRect(pShape, radiusPt: r, fill: pCol, clipPt: pClip, layer: layer, bypassStyleTransform: true)
        }

        // Crisp outer border & inner vertical dividers layered cleanly over segment fills
        for i in 1..<n {
            let divX = round(segOffsets[i])
            let touchesActiveSnowBlue = sw.w07 > 0.45 && selActive && (i == clampedSel || i == clampedSel + 1)
            let divCol = touchesActiveSnowBlue ? SIMD4<Float>(0.125, 0.345, 0.675, 0.96) : outerBorder
            addRect(CGRect(x: divX, y: rect.minY + 1, width: 1.0, height: rect.height - 2), fill: divCol, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }
        addRect(rect, radiusPt: r, fill: .zero, border: outerBorder, borderWidthPt: blendEraF(1.0, 1.0, 0.85, 0.90, 0.85, 1.0, m.highContrastBorderWidth, sw: sw), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        // Sapphire border strictly over the active Snow Leopard blue segment so grey outer frame never dulls its edges!
        if sw.w07 > 0.45 && selActive {
            addRect(selShape, radiusPt: r, fill: .zero, border: SIMD4<Float>(0.125, 0.345, 0.675, 0.96), borderWidthPt: 0.90, clipPt: selClip, layer: layer, bypassStyleTransform: true)
        }
        let segBgLum = bgFill.x * 0.2126 + bgFill.y * 0.7152 + bgFill.z * 0.0722
        let unselInk = historicalChromeInk(sw, m, isWindowActive: isWindowActive, faceLum: segBgLum)

        for (i, title) in segments.enumerated() {
            let segRect = CGRect(x: segOffsets[i], y: rect.minY, width: segWidths[i], height: rect.height)
            let isSel = (i == clampedSel)
            let role: FontRole = (isSel && sw.w01 < 0.5) ? .medium : .regular
            let textW = Float(atlas.measureWidth(text: title, role: role, sizePt: 13.0))
            let unselCol = (eraTimeline == .iOS && sw.w14 > 0.45) ? yosBlue : unselInk
            // Active selected segment uses authentic 10.6 BLACK ink on translucent Snow Leopard Aqua blue gel (white in 1984/1997/2001/2014/2026!)
            let selInactive97Ink = SIMD4<Float>(0.45, 0.45, 0.47, 1.0)
            let selInactiveLightInk = SIMD4<Float>(0.10, 0.10, 0.12, 0.82)
            let selInactiveDarkInk = SIMD4<Float>(1, 1, 1, 0.85)
            let sel07ActiveInk: SIMD4<Float> = (eraTimeline == .macOS) ? SIMD4<Float>(0.04, 0.05, 0.07, 0.98) : SIMD4<Float>(1, 1, 1, 0.98)
            let selFillLum = selFillFinal.x * 0.2126 + selFillFinal.y * 0.7152 + selFillFinal.z * 0.0722
            let selInk: SIMD4<Float> = {
                if selActive {
                    if eraTimeline == .macOS && sw.w07 > 0.05 && sw.w14 > 0.05 {
                        return sw.w07 > 0.55 ? sel07ActiveInk : SIMD4<Float>(1, 1, 1, 0.98)
                    }
                    return mix4(SIMD4<Float>(1, 1, 1, 0.98), sel07ActiveInk, sw.w07)
                }
                if eraTimeline == .macOS && !palette.isLight && sw.w07 > 0.05 && sw.w14 > 0.05 {
                    return selFillLum > 0.46 ? SIMD4<Float>(0.05, 0.05, 0.07, 0.96) : selInactiveDarkInk
                }
                return blendEra4(
                    SIMD4<Float>(1, 1, 1, 1),
                    selInactive97Ink,
                    selInactiveLightInk,
                    selInactiveLightInk,
                    selInactiveLightInk,
                    (eraTimeline == .macOS && !palette.isLight) ? selInactiveDarkInk : selInactiveLightInk,
                    palette.isLight ? selInactiveLightInk : selInactiveDarkInk,
                    sw: sw
                )
            }()
            let col = isSel ? selInk : unselCol
            drawText(title, xPt: Float(segRect.midX) - textW * 0.5, yPt: Float(segRect.midY) - 8.0, role: role, sizePt: 13.0, color: col, clipPt: clipPt, layer: layer)
            registerHit(HitRegion(id: "\(idPrefix)_\(i)", rectPt: segRect, clipRectPt: clipPt, zOrder: zOrder, role: .tab, label: title, groupID: idPrefix, isSelected: isSel))
        }
        return rect
    }

    // MARK: 6. Historical Slider

    func drawHistoricalSlider(
        id: String,
        rect: CGRect,
        value: Float,
        label: String = "Slider",
        tickCount: Int,
        isDragging: Bool,
        isWindowActive: Bool,
        clipPt: CGRect?,
        layer: RenderLayer,
        zOrder: Int
    ) -> CGRect {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        let v = max(0, min(1, value))

        let trackH = CGFloat(blendEraF(10.0, 5.5, 4.5, 4.5, 7.0, 2.5, 6.0, sw: sw))
        let geometry = SliderGeometry(trackRect: rect, knobWidthPt: eraMacSliderKnobWidthPt(hasTicks: tickCount >= 2))
        let thumbW = geometry.knobWidthPt
        let thumbH = CGFloat(blendEraF(16.0, 17.0, 16.0, 16.0, 20.0, 18.0, 16.0, sw: sw))
        let trackY = rect.minY + (16.0 - trackH) * 0.5
        let trackRect = CGRect(x: rect.minX, y: trackY, width: rect.width, height: trackH)
        let trackR = blendEraF(0.0, 1.5, Float(trackH * 0.5), Float(trackH * 0.5), Float(trackH * 0.5), Float(trackH * 0.5), 3.0, sw: sw)

        let trackFill = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.68, 0.68, 0.70, 1),
            SIMD4<Float>(0.76, 0.78, 0.82, 1),
            SIMD4<Float>(0.831, 0.831, 0.855, 1), // 2009 Snow Leopard #D4D4DA track
            SIMD4<Float>(0.78, 0.80, 0.84, 1),
            (eraTimeline == .macOS)
                ? (palette.isLight ? SIMD4<Float>(0.68, 0.69, 0.72, 1) : SIMD4<Float>(0.48, 0.50, 0.55, 1))
                : (palette.isLight ? SIMD4<Float>(0.78, 0.78, 0.80, 1) : SIMD4<Float>(0.34, 0.35, 0.38, 1)),
            m.trackOff,
            sw: sw
        )
        let trackBorder = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0.25, 0.25, 0.27, 0.9),
            SIMD4<Float>(0.42, 0.45, 0.50, 0.65),
            SIMD4<Float>(0.588, 0.588, 0.612, 0.80),
            SIMD4<Float>(0.36, 0.40, 0.46, 0.7),
            .zero,
            .zero,
            sw: sw
        )
        let trackMat: Float = sw.w84 > 0.45 ? 1.0 : ((sw.w97 > 0.4 || sw.w01 > 0.4 || sw.w07 > 0.4 || sw.w12 > 0.4) ? 5.0 : 0.0)
        addRect(trackRect, radiusPt: trackR, fill: trackFill, border: trackBorder, borderWidthPt: blendEraF(1.0, 0.85, 0.6, 0.6, 0.6, 0.0, 0.0, sw: sw), clipPt: clipPt, layer: layer, materialTag: trackMat, bypassStyleTransform: true)

        let thumbX = geometry.knobMinX(normalized: v)
        // 2014 macOS Yosemite NSSlider had a uniform grey track (no blue fill on macOS; blue fill on iOS 7!)
        let leftFillOpacity = sw.w12 + (eraTimeline == .iOS ? sw.w14 : 0) + sw.w26
        if leftFillOpacity > 0.02 {
            let fillW = max(trackH, geometry.knobCenterX(normalized: v) - rect.minX)
            let fillCol = blendEra4(.zero, .zero, .zero, .zero, SIMD4<Float>(0.14, 0.46, 0.88, 1), SIMD4<Float>(0.0, 0.478, 1.0, 1.0), m.accentBlue, sw: sw)
            addRect(CGRect(x: rect.minX, y: trackY, width: min(rect.width, fillW), height: trackH), radiusPt: trackR, fill: fillCol, opacity: leftFillOpacity, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        if tickCount >= 2 {
            let isSnowTicks = sw.w07 > 0.45 && eraTimeline == .macOS
            let tickCol = sw.w84 > 0.5 ? SIMD4<Float>(0, 0, 0, 1) : (isSnowTicks ? SIMD4<Float>(0.369, 0.369, 0.384, 1) : ((sw.w97 + sw.w07) > 0.4 ? SIMD4<Float>(0, 0, 0, 0.72) : m.labelSecondary))
            let tickY = trackRect.maxY + (isSnowTicks ? 3.5 : 3.5)
            let tickH: CGFloat = isSnowTicks ? 5.0 : 3.5
            let tickW: CGFloat = isSnowTicks ? 1.0 : 1.5
            for i in 0..<tickCount {
                let tx = geometry.knobCenterX(normalized: Float(i) / Float(tickCount - 1))
                if isSnowTicks {
                    addRect(CGRect(x: tx + 0.5, y: tickY, width: 1.0, height: tickH), fill: SIMD4<Float>(1, 1, 1, 0.55), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                }
                addRect(CGRect(x: tx - tickW * 0.5, y: tickY, width: tickW, height: tickH), radiusPt: isSnowTicks ? 0 : 0.5, fill: tickCol, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            }
        }

        let thumbRect = CGRect(x: thumbX, y: rect.minY + (16.0 - thumbH) * 0.5, width: thumbW, height: thumbH)
        let thumbR = blendEraF(0.0, 2.0, Float(thumbH * 0.5), Float(thumbH * 0.5), Float(thumbH * 0.5), Float(thumbH * 0.5), 8.0, sw: sw)
        if tickCount >= 2 && usesSnowLeopardTickThumb(w07: sw.w07) {
            drawSnowLeopardTickThumb(centerX: thumbRect.midX, trackMidY: trackRect.midY, isDragging: isDragging, clipPt: clipPt, layer: layer)
        } else {
            if sw.w84 < 0.7 {
                addSoftShadow(thumbRect, radiusPt: thumbR, sigmaPt: 2.5, offsetYPt: 1.2, color: SIMD4<Float>(0, 0, 0, 0.25 * (1.0 - sw.w84)), clipPt: clipPt, layer: layer)
            }
            let thumbMat: Float = sw.w12 > 0.4 ? 3.0 : (sw.w97 > 0.4 ? 6.0 : ((sw.w07 > 0.4 && (isDragging || eraTimeline == .iOS)) ? 7.0 : 0.0))
            let thumbStr: Float = sw.w97 > 0.4 ? 2.5 : 1.0
            let thumbFill = blendEra4(
                SIMD4<Float>(1, 1, 1, 1),
                SIMD4<Float>(0.87, 0.87, 0.88, 1),
                isDragging ? SIMD4<Float>(0.10, 0.48, 0.95, 1) : (isWindowActive ? SIMD4<Float>(0.90, 0.94, 0.99, 1) : SIMD4<Float>(0.949, 0.953, 0.961, 1)),
                isDragging ? SIMD4<Float>(0.14, 0.49, 0.94, 1) : (eraTimeline == .iOS ? SIMD4<Float>(0.92, 0.92, 0.94, 1) : SIMD4<Float>(1.000, 1.000, 1.000, 1)),
                SIMD4<Float>(0.90, 0.92, 0.94, 1),
                SIMD4<Float>(1, 1, 1, 1),
                SIMD4<Float>(1, 1, 1, 1),
                sw: sw
            )
            let thumbFillBottom = blendEra4(
                SIMD4<Float>(1, 1, 1, 1),
                SIMD4<Float>(0.87, 0.87, 0.88, 1),
                isDragging ? SIMD4<Float>(0.10, 0.48, 0.95, 1) : (isWindowActive ? SIMD4<Float>(0.90, 0.94, 0.99, 1) : SIMD4<Float>(0.949, 0.953, 0.961, 1)),
                isDragging ? SIMD4<Float>(0.14, 0.49, 0.94, 1) : (eraTimeline == .iOS ? SIMD4<Float>(0.92, 0.92, 0.94, 1) : SIMD4<Float>(0.824, 0.824, 0.843, 1)),
                SIMD4<Float>(0.90, 0.92, 0.94, 1),
                SIMD4<Float>(1, 1, 1, 1),
                SIMD4<Float>(1, 1, 1, 1),
                sw: sw
            )
            let thumbBorder = blendEra4(
                SIMD4<Float>(0, 0, 0, 1),
                SIMD4<Float>(0.18, 0.18, 0.20, 1),
                isWindowActive ? SIMD4<Float>(0.36, 0.48, 0.66, 0.85) : SIMD4<Float>(0.541, 0.557, 0.596, 0.85),
                SIMD4<Float>(0.392, 0.392, 0.416, 0.95),
                SIMD4<Float>(0.42, 0.44, 0.48, 0.88),
                SIMD4<Float>(0, 0, 0, 0.22),
                .zero,
                sw: sw
            )
            addRect(thumbRect, radiusPt: thumbR, fill: thumbFill, fillBottom: thumbFillBottom, border: thumbBorder, borderWidthPt: blendEraF(1.0, 1.0, 0.85, 0.85, 0.8, 0.65, 0.0, sw: sw), clipPt: clipPt, layer: layer, materialTag: thumbMat, materialStrength: thumbStr, bypassStyleTransform: sw.w01 < 0.4)
            if sw.w07 > 0.45 && eraTimeline == .macOS && !isDragging {
                let glint = CGRect(x: thumbRect.midX - 3.2, y: thumbRect.minY + 1.5, width: 6.4, height: 3.4)
                addRect(glint, radiusPt: 1.7, fill: SIMD4<Float>(1, 1, 1, 0.88 * sw.w07), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            }
        }

        let hitRect = CGRect(x: rect.minX - 4, y: rect.minY - 4, width: rect.width + 8, height: 16 + (tickCount >= 2 ? 12 : 8))
        registerHit(HitRegion(id: id, rectPt: hitRect, clipRectPt: clipPt, zOrder: zOrder, role: .slider, label: label, value: String(format: "%.0f%%", v * 100)))
        return trackRect
    }

    // MARK: 7. Historical Pop-Up Button

    func drawHistoricalPopUpButton(
        id: String,
        rect: CGRect,
        selectedTitle: String,
        isOpen: Bool,
        isWindowActive: Bool,
        clipPt: CGRect?,
        layer: RenderLayer,
        zOrder: Int
    ) -> CGRect {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        let r = blendEraF(0.0, 2.5, 6.5, 4.5, 6.0, 4.0, 6.0, sw: sw)

        if sw.w84 > 0.05 {
            addRect(rect.offsetBy(dx: 1.0, dy: 1.0), radiusPt: 0, fill: SIMD4<Float>(0, 0, 0, sw.w84), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        } else if sw.w97 > 0.05 {
            addRect(rect.offsetBy(dx: 1.5, dy: 1.5), radiusPt: 2.0, fill: SIMD4<Float>(0.25, 0.25, 0.27, 0.65 * sw.w97), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        if sw.w07 > 0.05 && eraTimeline == .macOS {
            addRect(rect.offsetBy(dx: 0, dy: 1.0), radiusPt: r, fill: SIMD4<Float>(0, 0, 0, 0.09), opacity: sw.w07, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }
        let fill = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.865, 0.865, 0.87, 1),
            SIMD4<Float>(0.96, 0.975, 0.995, 1),
            SIMD4<Float>(1.000, 1.000, 1.000, 1), // 2009 Snow Leopard crisp white #FFFFFF ->
            palette.isLight ? SIMD4<Float>(0.88, 0.90, 0.93, 1) : SIMD4<Float>(0.22, 0.24, 0.28, 1),
            palette.isLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.22, 0.225, 0.24, 1.0),
            m.controlFill,
            sw: sw
        )
        let fillBottom = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.865, 0.865, 0.87, 1),
            SIMD4<Float>(0.96, 0.975, 0.995, 1),
            SIMD4<Float>(0.898, 0.898, 0.914, 1), // -> #E5E5E9
            palette.isLight ? SIMD4<Float>(0.88, 0.90, 0.93, 1) : SIMD4<Float>(0.22, 0.24, 0.28, 1),
            palette.isLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.22, 0.225, 0.24, 1.0),
            m.controlFill,
            sw: sw
        )
        let border = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0.18, 0.18, 0.20, 0.95),
            SIMD4<Float>(0.42, 0.50, 0.62, 0.70),
            SIMD4<Float>(0.588, 0.588, 0.612, 1.0),
            SIMD4<Float>(0.24, 0.28, 0.36, 0.72),
            palette.isLight ? SIMD4<Float>(0.776, 0.776, 0.800, 1.0) : SIMD4<Float>(1, 1, 1, 0.20),
            m.highContrastBorder,
            sw: sw
        )
        let mat: Float = sw.w97 > 0.45 ? 6.0 : 0.0
        addRect(rect, radiusPt: r, fill: fill, fillBottom: fillBottom, border: border, borderWidthPt: blendEraF(1.0, 1.0, 0.85, 0.90, 0.85, 1.0, m.highContrastBorderWidth, sw: sw), clipPt: clipPt, layer: layer, materialTag: mat, bypassStyleTransform: sw.w84 > 0.45 || sw.w97 > 0.45 || sw.w07 > 0.45 || sw.w14 > 0.45)

        // Iconic blue right-end chevron cap in active 2001 Aqua, 2009 Snow Leopard, and 2014 Yosemite (dims to neutral silver/grey when inactive!)
        let crossPop35 = (eraTimeline == .macOS && !palette.isLight && sw.w07 > 0.05 && sw.w14 > 0.05)
        let blueCapOpacity = sw.w01 + (eraTimeline == .macOS ? (sw.w07 + sw.w14) : 0)
        var popCapLum: Float? = nil
        if blueCapOpacity > 0.05 {
            let capW: CGFloat = 22.0
            let capR = CGRect(x: rect.maxX - capW, y: rect.minY, width: capW, height: rect.height)
            let capColActive = crossPop35
                ? SIMD4<Float>(0.02, 0.32, 0.78, 1.0)
                : (SIMD4<Float>(0.08, 0.42, 0.90, 1.0) * sw.w01 + SIMD4<Float>(0.14, 0.49, 0.94, 1.0) * sw.w07 + SIMD4<Float>(0.0, 0.478, 1.0, 1.0) * sw.w14) / max(0.001, sw.w01 + sw.w07 + sw.w14)
            let capColInactive = (eraTimeline == .macOS && sw.w14 > 0.45 && !palette.isLight) ? SIMD4<Float>(0.32, 0.33, 0.36, 1.0) : SIMD4<Float>(0.84, 0.85, 0.88, 1.0)
            let capCol = isWindowActive ? capColActive : capColInactive
            popCapLum = capCol.x * 0.2126 + capCol.y * 0.7152 + capCol.z * 0.0722
            let capMat: Float = (sw.w07 > 0.45 && isWindowActive && !crossPop35) ? 7.0 : 0.0
            let capShape = CGRect(x: capR.minX - CGFloat(r) * 2.0, y: capR.minY, width: capR.width + CGFloat(r) * 2.0, height: capR.height)
            let capClip = capR.intersection(clipPt ?? capR)
            addRect(capShape, radiusPt: r, fill: capCol, opacity: blueCapOpacity, clipPt: capClip, layer: layer, materialTag: capMat, bypassStyleTransform: !isWindowActive || sw.w01 < 0.35)
            if sw.w07 > 0.45 && isWindowActive {
                // Crisp sapphire outer border strictly around the right Aqua cap + left divider (never greyed out!)
                addRect(capShape, radiusPt: r, fill: .zero, border: SIMD4<Float>(0.125, 0.345, 0.675, 0.96), borderWidthPt: 0.90, opacity: sw.w07, clipPt: capClip, layer: layer, bypassStyleTransform: true)
                addRect(CGRect(x: round(capR.minX), y: rect.minY + 1.0, width: 1.0, height: rect.height - 2.0), fill: SIMD4<Float>(0.125, 0.345, 0.675, 0.96), opacity: sw.w07, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            }
            if sw.w01 > 0.05 && isWindowActive {
                drawAquaGelOptics(capShape, radiusPt: r, strength: sw.w01, pressed: isOpen, clipPt: capClip, layer: layer)
            }
        } else if sw.w97 > 0.45 {
            addRect(CGRect(x: rect.maxX - 22, y: rect.minY + 3, width: 1.0, height: rect.height - 6), fill: SIMD4<Float>(0.55, 0.55, 0.57, 1), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }

        // Authentic Mac OS 8 & System 1 pop-ups used a single downward triangle ▼; OS X 10.0-10.6 Aqua & Snow Leopard drew CRISP BLACK double chevrons ⌃⌄ on the blue cap (white chevrons arrived in Yosemite 2014!)
        let popFillLum = fill.x * 0.2126 + fill.y * 0.7152 + fill.z * 0.0722
        let popInk = historicalChromeInk(sw, m, isWindowActive: isWindowActive, faceLum: popFillLum)
        let chevronCol: SIMD4<Float> = {
            if sw.w14 > 0.45 && eraTimeline == .macOS && isWindowActive {
                return SIMD4<Float>(1, 1, 1, 0.98)
            }
            if let cLum = popCapLum, eraTimeline == .macOS && !palette.isLight && sw.w07 > 0.05 && sw.w14 > 0.05 {
                return cLum < 0.46 ? SIMD4<Float>(1, 1, 1, 0.96) : SIMD4<Float>(0.05, 0.05, 0.07, 0.96)
            }
            return popInk
        }()
        drawText(selectedTitle, xPt: Float(rect.minX + 10.0), yPt: Float(rect.midY) - 8.0, role: .regular, sizePt: 13.0, color: popInk, maxWidthPt: max(20, rect.width - 34), clipPt: clipPt, layer: layer)
        let classicPop = (sw.w84 + sw.w97) > 0.5
        let sym = classicPop ? "arrowtriangle.down.fill" : "chevron.up.chevron.down"
        drawSymbol(sym, centerXPt: Float(rect.maxX - 11.5), centerYPt: Float(rect.midY), pointSize: classicPop ? 7.5 : 9.5, role: .semibold, color: chevronCol, clipPt: clipPt, layer: layer)

        registerHit(HitRegion(id: id, rectPt: rect, clipRectPt: clipPt, zOrder: zOrder, role: .popUpButton, label: "Pop-Up \(selectedTitle)", value: selectedTitle))
        return rect
    }

    // MARK: 8. Historical Progress Bar

    func drawHistoricalProgressBar(
        rect: CGRect,
        progress: Float,
        isWindowActive: Bool,
        clipPt: CGRect?,
        layer: RenderLayer
    ) {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        let p = max(0, min(1, progress))

        let h = CGFloat(blendEraF(10.0, 11.0, 11.0, 10.0, 9.0, 3.0, 8.0, sw: sw))
        let barRect = CGRect(x: rect.minX, y: rect.midY - h * 0.5, width: rect.width, height: h)
        let r = blendEraF(0.0, 1.5, Float(h * 0.5), Float(h * 0.5), Float(h * 0.5), Float(h * 0.5), 4.0, sw: sw)

        let trackFill = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.76, 0.76, 0.78, 1),
            SIMD4<Float>(0.88, 0.90, 0.94, 1),
            SIMD4<Float>(0.902, 0.902, 0.918, 1), // 2009 Snow Leopard crisp #E6E6EA track
            SIMD4<Float>(0.82, 0.84, 0.88, 1),
            palette.isLight ? SIMD4<Float>(0.82, 0.82, 0.85, 1) : (eraTimeline == .macOS ? SIMD4<Float>(0.26, 0.27, 0.30, 1) : SIMD4<Float>(0.30, 0.31, 0.34, 1)),
            m.trackOff,
            sw: sw
        )
        let trackBorder = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0.25, 0.25, 0.27, 0.95),
            SIMD4<Float>(0.45, 0.50, 0.58, 0.72),
            SIMD4<Float>(0.604, 0.604, 0.627, 0.85),
            SIMD4<Float>(0.36, 0.40, 0.46, 0.72),
            .zero,
            SIMD4<Float>(0, 0, 0, 0.06),
            sw: sw
        )
        let troughMat: Float = (sw.w97 > 0.4 || sw.w01 > 0.4 || sw.w07 > 0.4 || sw.w12 > 0.4) ? 5.0 : 0.0
        addRect(barRect, radiusPt: r, fill: trackFill, border: trackBorder, borderWidthPt: blendEraF(1.0, 1.0, 0.75, 0.75, 0.75, 0.0, 0.5, sw: sw), clipPt: clipPt, layer: layer, materialTag: troughMat, bypassStyleTransform: true)

        if p > 0.005 {
            let fillW = max(h, barRect.width * CGFloat(p))
            let fillR = CGRect(x: barRect.minX, y: barRect.minY, width: min(barRect.width, fillW), height: h)
            let fillCol = blendEra4(
                SIMD4<Float>(0, 0, 0, 1),
                SIMD4<Float>(0.298, 0.298, 0.722, 1), // Mac OS 8 lavender-blue #4C4CB8
                SIMD4<Float>(0.10, 0.48, 0.95, 1),
                SIMD4<Float>(0.188, 0.518, 0.941, 1), // 2009 Snow Leopard luminous glossy Sapphire gel tube (no barber-pole!)
                SIMD4<Float>(0.14, 0.46, 0.88, 1),
                SIMD4<Float>(0.0, 0.478, 1.0, 1.0),
                m.progressFill,
                sw: sw
            )
            // 2001 Aqua pulsing water-wave barber-pole; 2007 Leopard smooth glossy Sapphire gel tube (no barber-pole on determinate bars!)
            let crossProg35 = (eraTimeline == .macOS && !palette.isLight && sw.w07 > 0.05 && sw.w14 > 0.05)
            let fillMat: Float = sw.w01 > 0.35 ? 2.0 : ((sw.w07 > 0.35 && !crossProg35) ? 7.0 : 0.0)
            let fillStr: Float = sw.w01 > 0.35 ? sw.w01 : (sw.w07 > 0.35 ? sw.w07 : 1.0)
            let troughLum = trackFill.x * 0.2126 + trackFill.y * 0.7152 + trackFill.z * 0.0722
            let inactiveProgressCol: SIMD4<Float> = {
                if crossProg35 {
                    return troughLum > 0.44 ? SIMD4<Float>(0.20, 0.22, 0.26, 1.0) : SIMD4<Float>(0.76, 0.78, 0.84, 1.0)
                }
                return (eraTimeline == .macOS && sw.w14 > 0.45 && !palette.isLight) ? SIMD4<Float>(0.58, 0.60, 0.66, 1.0) : SIMD4<Float>(0.64, 0.65, 0.68, 1.0)
            }()
            let activeProgressCol: SIMD4<Float> = crossProg35
                ? (troughLum > 0.44 ? SIMD4<Float>(0.01, 0.18, 0.56, 1.0) : fillCol)
                : fillCol
            let finalFillCol = isWindowActive ? activeProgressCol : mix4(fillCol, inactiveProgressCol, 1.0 - sw.w84)
            addRect(fillR, radiusPt: r, fill: finalFillCol, clipPt: clipPt, layer: layer, materialTag: isWindowActive ? fillMat : 0.0, materialStrength: fillStr, bypassStyleTransform: sw.w84 > 0.45 || sw.w97 > 0.45 || sw.w01 > 0.35 || sw.w07 > 0.45 || sw.w14 > 0.45)

            // 1997 Mac OS 8 'About This Computer' glossy lavender-blue metallic tube (dims to neutral silver-grey when inactive):
            // dark indigo top/bottom edges + bright lavender-white horizontal highlight band
            if sw.w97 > 0.05 && isWindowActive {
                let fClip = fillR.intersection(clipPt ?? fillR)
                let fh = fillR.height
                let indigo = SIMD4<Float>(0.12, 0.12, 0.40, 1)
                let lav = SIMD4<Float>(0.62, 0.62, 0.96, 1)
                let hi = SIMD4<Float>(0.93, 0.93, 1.0, 1)
                func band(_ y0: CGFloat, _ y1: CGFloat, _ top: SIMD4<Float>, _ bot: SIMD4<Float>) {
                    addRect(CGRect(x: fillR.minX, y: fillR.minY + fh * y0, width: fillR.width, height: fh * (y1 - y0)), fill: top, fillBottom: bot, opacity: sw.w97, clipPt: fClip, layer: layer, bypassStyleTransform: true)
                }
                band(0.00, 0.20, SIMD4<Float>(indigo.x, indigo.y, indigo.z, 0.55), SIMD4<Float>(indigo.x, indigo.y, indigo.z, 0.0))
                band(0.16, 0.40, SIMD4<Float>(lav.x, lav.y, lav.z, 0.0), SIMD4<Float>(hi.x, hi.y, hi.z, 0.92))
                band(0.40, 0.66, SIMD4<Float>(hi.x, hi.y, hi.z, 0.92), SIMD4<Float>(lav.x, lav.y, lav.z, 0.0))
                band(0.62, 1.00, SIMD4<Float>(indigo.x, indigo.y, indigo.z, 0.0), SIMD4<Float>(indigo.x, indigo.y, indigo.z, 0.60))
            }
        }
    }

    // MARK: 9. Historical Stepper

    func drawHistoricalStepper(
        idPrefix: String,
        origin: CGPoint,
        label: String,
        pressedHalf: Int?,
        isWindowActive: Bool,
        clipPt: CGRect?,
        layer: RenderLayer,
        zOrder: Int
    ) -> CGRect {
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let m = MacOSControlMetrics(isLight: palette.isLight, isWindowActive: isWindowActive, increaseContrast: increaseContrast)
        let lblW = CGFloat(atlas.measureWidth(text: label, role: .regular, sizePt: 13.0))
        drawText(label, xPt: Float(origin.x), yPt: Float(origin.y + 4.0), role: .regular, sizePt: 13.0, color: historicalLabelInk(sw, m, isEnabled: true, isWindowActive: isWindowActive), clipPt: clipPt, layer: layer)

        let boxRect = CGRect(x: origin.x + lblW + 8.0, y: origin.y, width: 20.0, height: 24.0)
        let r = blendEraF(0.0, 2.0, 8.0, 4.5, 5.0, 4.0, 10.0, sw: sw)
        let fill = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.865, 0.865, 0.87, 1),
            SIMD4<Float>(0.95, 0.97, 0.995, 1),
            eraTimeline == .iOS ? SIMD4<Float>(0.90, 0.90, 0.91, 1) : SIMD4<Float>(1.000, 1.000, 1.000, 1),
            palette.isLight ? SIMD4<Float>(0.88, 0.90, 0.93, 1) : SIMD4<Float>(0.22, 0.24, 0.28, 1),
            palette.isLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.22, 0.225, 0.24, 1.0),
            m.controlFill,
            sw: sw
        )
        let fillBottom = blendEra4(
            SIMD4<Float>(1, 1, 1, 1),
            SIMD4<Float>(0.865, 0.865, 0.87, 1),
            SIMD4<Float>(0.95, 0.97, 0.995, 1),
            eraTimeline == .iOS ? SIMD4<Float>(0.90, 0.90, 0.91, 1) : SIMD4<Float>(0.898, 0.898, 0.914, 1),
            palette.isLight ? SIMD4<Float>(0.88, 0.90, 0.93, 1) : SIMD4<Float>(0.22, 0.24, 0.28, 1),
            palette.isLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.22, 0.225, 0.24, 1.0),
            m.controlFill,
            sw: sw
        )
        let border = blendEra4(
            SIMD4<Float>(0, 0, 0, 1),
            SIMD4<Float>(0.18, 0.18, 0.20, 0.95),
            SIMD4<Float>(0.42, 0.50, 0.62, 0.72),
            SIMD4<Float>(0.580, 0.580, 0.604, 1.0),
            SIMD4<Float>(0.24, 0.28, 0.36, 0.72),
            palette.isLight ? SIMD4<Float>(0.776, 0.776, 0.800, 1.0) : SIMD4<Float>(1, 1, 1, 0.20),
            m.highContrastBorder,
            sw: sw
        )
        let mat: Float = sw.w97 > 0.45 ? 6.0 : ((sw.w07 > 0.45 && eraTimeline == .iOS) ? 7.0 : 0.0)
        addRect(boxRect, radiusPt: r, fill: fill, fillBottom: fillBottom, border: border, borderWidthPt: blendEraF(1.0, 1.0, 0.85, 0.90, 0.85, 0.85, m.highContrastBorderWidth, sw: sw), clipPt: clipPt, layer: layer, materialTag: mat, bypassStyleTransform: sw.w84 > 0.45 || sw.w97 > 0.45 || sw.w07 > 0.45 || sw.w14 > 0.45)

        let topHalf = CGRect(x: boxRect.minX, y: boxRect.minY, width: boxRect.width, height: 12.0)
        let botHalf = CGRect(x: boxRect.minX, y: boxRect.minY + 12.0, width: boxRect.width, height: 12.0)
        if pressedHalf == 1 || pressedHalf == -1 {
            let halfClip = (pressedHalf == 1 ? topHalf : botHalf).intersection(clipPt ?? boxRect)
            let pCol = blendEra4(SIMD4<Float>(0, 0, 0, 1), SIMD4<Float>(0.400, 0.400, 0.420, 1), SIMD4<Float>(0.04, 0.30, 0.80, 1), SIMD4<Float>(0.10, 0.38, 0.86, 1), SIMD4<Float>(0.12, 0.42, 0.86, 1), SIMD4<Float>(0.0, 0.478, 1.0, 0.85), SIMD4<Float>(0.0, 0.478, 1.0, 0.85), sw: sw)
            addRect(boxRect, radiusPt: r, fill: pCol, clipPt: halfClip, layer: layer, bypassStyleTransform: true)
        }

        addRect(CGRect(x: boxRect.minX + 1.0, y: boxRect.minY + 11.5, width: boxRect.width - 2.0, height: 1.0), fill: border, clipPt: clipPt, layer: layer, bypassStyleTransform: true)

        let stepInk = historicalChromeInk(sw, m, isWindowActive: isWindowActive)
        let upCol = (pressedHalf == 1) ? SIMD4<Float>(1, 1, 1, 1) : stepInk
        let dnCol = (pressedHalf == -1) ? SIMD4<Float>(1, 1, 1, 1) : stepInk
        let upSym = sw.w84 > 0.5 ? "arrowtriangle.up.fill" : "chevron.up"
        let dnSym = sw.w84 > 0.5 ? "arrowtriangle.down.fill" : "chevron.down"
        let ptSz: CGFloat = sw.w84 > 0.5 ? 6.5 : 9.0
        drawSymbol(upSym, centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.minY + 6.0), pointSize: ptSz, role: .semibold, color: upCol, clipPt: clipPt, layer: layer)
        drawSymbol(dnSym, centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.maxY - 6.0), pointSize: ptSz, role: .semibold, color: dnCol, clipPt: clipPt, layer: layer)

        registerHit(HitRegion(id: "\(idPrefix)_inc", rectPt: topHalf, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: "Increment \(label)"))
        registerHit(HitRegion(id: "\(idPrefix)_dec", rectPt: botHalf, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: "Decrement \(label)"))
        return CGRect(x: origin.x, y: origin.y, width: boxRect.maxX - origin.x, height: 24.0)
    }

    private static let snowLeopardTickThumbWidthPt: CGFloat = 14

    private func usesSnowLeopardTickThumb(w07: Float) -> Bool {
        w07 > 0.45 && eraTimeline == .macOS
    }

    /// Authentic Mac OS X 10.6 Snow Leopard downward-pointing pentagonal/teardrop thumb for ticked `NSSlider`s!
    public func drawSnowLeopardTickThumb(
        centerX: CGFloat,
        trackMidY: CGFloat,
        isDragging: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        let topW = Self.snowLeopardTickThumbWidthPt
        let topH: CGFloat = 8.8
        let y0 = trackMidY - 7.0
        let topR = CGRect(x: centerX - topW * 0.5, y: y0, width: topW, height: topH)
        let tipSize: CGFloat = 9.8
        let tipCenterY = y0 + topH - 1.3
        let tipR = CGRect(x: centerX - tipSize * 0.5, y: tipCenterY - tipSize * 0.5, width: tipSize, height: tipSize)

        let borderCol = isDragging ? SIMD4<Float>(0.11, 0.34, 0.72, 0.96) : SIMD4<Float>(0.392, 0.392, 0.416, 0.96)
        let fillTop = isDragging ? SIMD4<Float>(0.36, 0.66, 0.99, 1) : SIMD4<Float>(1.0, 1.0, 1.0, 1)
        let fillBot = isDragging ? SIMD4<Float>(0.14, 0.46, 0.92, 1) : SIMD4<Float>(0.816, 0.816, 0.835, 1)

        // Subtle contact drop shadow
        addSoftShadow(topR.insetBy(dx: 0.5, dy: 0), radiusPt: 3.5, sigmaPt: 2.0, offsetYPt: 1.4, color: SIMD4<Float>(0, 0, 0, 0.28), clipPt: clipPt, layer: layer)

        // Outer border silhouette (seamless fused shield + downward pointer!)
        withRigidBody(offsetPt: .zero, pivotPt: CGPoint(x: centerX, y: tipCenterY), angleRad: .pi * 0.25) {
            addRect(tipR, radiusPt: 1.4, fill: borderCol, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }
        addRect(topR, radiusPt: 3.2, fill: borderCol, clipPt: clipPt, layer: layer, bypassStyleTransform: true)

        // Inner glossy metallic dome fill (1px inset from border silhouette — zero seam lines!)
        let inTipSize = tipSize - 1.8
        let inTipR = CGRect(x: centerX - inTipSize * 0.5, y: tipCenterY - inTipSize * 0.5, width: inTipSize, height: inTipSize)
        let inTopR = CGRect(x: topR.minX + 0.9, y: topR.minY + 0.9, width: topR.width - 1.8, height: topR.height - 1.1)
        withRigidBody(offsetPt: .zero, pivotPt: CGPoint(x: centerX, y: tipCenterY), angleRad: .pi * 0.25) {
            addRect(inTipR, radiusPt: 1.0, fill: fillBot, fillBottom: fillBot, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        }
        addRect(inTopR, radiusPt: 2.4, fill: fillTop, fillBottom: fillBot, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        // Crisp upper specular glint
        addRect(CGRect(x: centerX - 4.2, y: inTopR.minY + 0.8, width: 8.4, height: 2.2), radiusPt: 1.1, fill: SIMD4<Float>(1, 1, 1, isDragging ? 0.65 : 0.92), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
    }

    // MARK: - Showcase Era-Aware Dispatchers (Modern ZeroKitUI at 2026, Historical below 4.999)

    @discardableResult
    public func eraMacPushButton(
        id: String,
        rect: CGRect,
        title: String,
        symbol: String? = nil,
        style: MacPushButtonStyle = .bordered,
        isHovered: Bool = false,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            return drawHistoricalPushButton(id: id, rect: rect, title: title, symbol: symbol, style: style, isPressed: isPressed, isFocused: isFocused, isEnabled: isEnabled, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
        }
        return macPushButton(id: id, rect: rect, title: title, symbol: symbol, style: style, isPressed: isPressed, isFocused: isFocused, isEnabled: isEnabled, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    @discardableResult
    public func eraMacSwitch(
        id: String,
        origin: CGPoint,
        label: String? = nil,
        progress: Float,
        liftProgress: Float = 0,
        isOn: Bool,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        differentiateWithoutColor: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            return drawHistoricalSwitch(id: id, origin: origin, label: label, progress: progress, isOn: isOn, isEnabled: isEnabled, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
        }
        return macSwitch(id: id, origin: origin, label: label, progress: progress, liftProgress: liftProgress, isOn: isOn, isPressed: isPressed, isFocused: isFocused, isEnabled: isEnabled, isWindowActive: isWindowActive, differentiateWithoutColor: differentiateWithoutColor, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    @discardableResult
    public func eraMacCheckbox(
        id: String,
        origin: CGPoint,
        label: String,
        state: MacCheckboxState,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            return drawHistoricalCheckbox(id: id, origin: origin, label: label, state: state, isPressed: isPressed, isEnabled: isEnabled, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
        }
        return macCheckbox(id: id, origin: origin, label: label, state: state, isPressed: isPressed, isFocused: isFocused, isEnabled: isEnabled, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    @discardableResult
    public func eraMacRadioButton(
        id: String,
        origin: CGPoint,
        label: String,
        isSelected: Bool,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        groupID: String? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            return drawHistoricalRadioButton(id: id, origin: origin, label: label, isSelected: isSelected, isEnabled: isEnabled, isWindowActive: isWindowActive, groupID: groupID, clipPt: clipPt, layer: layer, zOrder: zOrder)
        }
        return macRadioButton(id: id, origin: origin, label: label, isSelected: isSelected, isPressed: isPressed, isFocused: isFocused, isEnabled: isEnabled, isWindowActive: isWindowActive, groupID: groupID, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    @discardableResult
    public func eraMacSegmentedControl(
        idPrefix: String,
        rect: CGRect,
        segments: [String],
        selectedIndex: Int,
        animatedIndex: Float = -1,
        hoveredIndex: Int? = nil,
        pressedIndex: Int? = nil,
        isWindowActive: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            return drawHistoricalSegmentedControl(idPrefix: idPrefix, rect: rect, segments: segments, selectedIndex: selectedIndex, pressedIndex: pressedIndex, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
        }
        return macSegmentedControl(idPrefix: idPrefix, rect: rect, segments: segments, selectedIndex: selectedIndex, pressedIndex: pressedIndex, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    /// Distance the `eraMacSwitch` thumb slides at the current era; pass to `ToggleBehavior.handlePointerDrag(to:travelPt:)`.
    public var eraMacSwitchThumbTravelPt: CGFloat {
        guard !lockModernChrome && eraProgress < AppleUIEra.identityThreshold else { return MacOSControls.switchThumbTravelPt }
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let track = MacOSControls.switchTrackSizePt
        let thumb = historicalSwitchThumbSizePt(sw)
        return track.width - (track.height - thumb.height) - thumb.width
    }

    /// Thumb width `eraMacSlider` draws at the current era; build pointer mapping from it with `SliderGeometry`.
    /// Pass `hasTicks` for sliders drawn with `tickCount >= 2`, which use a narrower thumb in the Snow Leopard era.
    public func eraMacSliderKnobWidthPt(hasTicks: Bool = false) -> CGFloat {
        guard !lockModernChrome && eraProgress < AppleUIEra.identityThreshold else { return SliderBehavior.defaultKnobWidthPt }
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        if hasTicks && usesSnowLeopardTickThumb(w07: sw.w07) { return Self.snowLeopardTickThumbWidthPt }
        return CGFloat(blendEraF(14.0, 14.0, 16.0, 16.0, 20.0, 18.0, 20.0, sw: sw))
    }

    /// Returns the drawn track rect at the current era; pass it to `SliderBehavior` with `eraMacSliderKnobWidthPt`.
    @discardableResult
    public func eraMacSlider(
        id: String,
        rect: CGRect,
        value: Float,
        label: String = "Slider",
        tickCount: Int = 0,
        isDragging: Bool = false,
        liftProgress: Float = -1,
        isFocused: Bool = false,
        isWindowActive: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            return drawHistoricalSlider(id: id, rect: rect, value: value, label: label, tickCount: tickCount, isDragging: isDragging, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
        }
        return macSlider(id: id, rect: rect, value: value, label: label, tickCount: tickCount, isDragging: isDragging, liftProgress: liftProgress, isFocused: isFocused, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    @discardableResult
    public func eraMacPopUpButton(
        id: String,
        rect: CGRect,
        selectedTitle: String,
        isHovered: Bool = false,
        isOpen: Bool = false,
        isWindowActive: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            return drawHistoricalPopUpButton(id: id, rect: rect, selectedTitle: selectedTitle, isOpen: isOpen, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
        }
        return macPopUpButton(id: id, rect: rect, selectedTitle: selectedTitle, isOpen: isOpen, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    @discardableResult
    public func eraMacStepper(
        idPrefix: String,
        origin: CGPoint,
        label: String,
        pressedHalf: Int? = nil,
        isWindowActive: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            return drawHistoricalStepper(idPrefix: idPrefix, origin: origin, label: label, pressedHalf: pressedHalf, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
        }
        return macStepper(idPrefix: idPrefix, origin: origin, label: label, pressedHalf: pressedHalf, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    public func eraMacProgressBar(
        rect: CGRect,
        progress: Float,
        isWindowActive: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
            drawHistoricalProgressBar(rect: rect, progress: progress, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer)
            return
        }
        macProgressBar(rect: rect, progress: progress, isWindowActive: isWindowActive, clipPt: clipPt, layer: layer)
    }
}
