import CoreGraphics
import Foundation
import simd

/// Agent-native unified 1-call semantic UI primitives.
///
/// Every primitive emits **GPU geometry + hit region + focus ring + Accessibility node** in one call,
/// guaranteeing visuals, clicks, keyboard focus, and VoiceOver can never drift out of sync.
public enum ButtonStyle: Sendable {
    case primary
    case subtle
    case glass
    case pill
    case accent
}

public extension RenderContext {
    /// Unified 1-call button: draws fill/Liquid Glass + optional SF Symbol + label + focus ring + registers HitRegion & AX node.
    @discardableResult
    func button(
        id: String,
        rect: CGRect,
        label: String,
        symbol: String? = nil,
        style: ButtonStyle = .subtle,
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
        let radius = radiusPt ?? (style == .pill || style == .glass ? Float(rect.height * 0.5) : 8.0)
        let focusRing = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.92)
        let borderW: Float = isFocused ? 2.0 : 0.75

        let textColor: SIMD4<Float>
        var textVibrancy: GlyphVibrancy = .none
        let textRole: FontRole = (style == .glass) ? .semibold : .medium
        switch style {
        case .primary:
            if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
                // Authentic historical active/selected button fills with guaranteed crisp contrast (never white-on-light-gray!)
                let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
                if sw.w07 > 0.50 && eraTimeline == .macOS {
                    // Authentic Mac OS X 10.6 Snow Leopard depressed dark-slate textured toolbar button (#5C5C60 -> #6C6C72 + inset top shadow!)
                    let cr: Float = 3.5
                    addRect(rect.offsetBy(dx: 0, dy: 0.85), radiusPt: cr, fill: SIMD4<Float>(1, 1, 1, 0.44), opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                    let topSlate = isHovered ? SIMD4<Float>(0.39, 0.39, 0.41, 1.0) : SIMD4<Float>(0.353, 0.353, 0.369, 1.0)
                    let botSlate = isHovered ? SIMD4<Float>(0.46, 0.46, 0.48, 1.0) : SIMD4<Float>(0.424, 0.424, 0.447, 1.0)
                    let bSlate = isFocused ? focusRing : SIMD4<Float>(0.243, 0.243, 0.259, 0.96)
                    addRect(rect, radiusPt: cr, fill: topSlate, fillBottom: botSlate, border: bSlate, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                    let inClip = rect.insetBy(dx: 1, dy: 1).intersection(clipPt ?? rect)
                    addRect(CGRect(x: rect.minX + 1, y: rect.minY + 0.8, width: rect.width - 2, height: 2.8), radiusPt: 1.5, fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0.0), opacity: isEnabled ? 1 : 0.45, clipPt: inClip, layer: layer, bypassEraMorph: true)
                    textColor = SIMD4<Float>(1.0, 1.0, 1.0, 0.98)
                } else {
                    let c84 = SIMD4<Float>(0.02, 0.02, 0.02, 1.0)
                    let c97 = SIMD4<Float>(0.34, 0.34, 0.40, 1.0)
                    let c01 = SIMD4<Float>(0.06, 0.45, 0.96, 1.0)
                    let c07 = (eraTimeline == .macOS)
                        ? SIMD4<Float>(0.36, 0.36, 0.38, 1.0)
                        : SIMD4<Float>(0.22, 0.36, 0.56, 1.0)    // 2007 iPhone OS 1 steel-blue
                    let c12 = SIMD4<Float>(0.10, 0.40, 0.84, 1.0)
                    let c14 = SIMD4<Float>(0.0, 0.478, 1.0, 1.0)
                    let c26 = palette.isLight ? SIMD4<Float>(0.09, 0.10, 0.12, 0.96) : SIMD4<Float>(0.96, 0.97, 0.99, 0.96)
                    let base = c84 * sw.w84 + c97 * sw.w97 + c01 * sw.w01 + c07 * sw.w07 + c12 * sw.w12 + c14 * sw.w14 + c26 * sw.w26
                    let fill = isHovered ? ZeroKitPalette.shiftOKLabLightness(base, deltaL: 0.05) : base
                    let effR = AppleUIEra.morphRadius(radius, rectPt: rect, eraProgress: eraProgress, timeline: eraTimeline)
                    let mat: Float = sw.w97 > 0.45 ? 6.0 : (sw.w07 > 0.45 ? 7.0 : 0.0)
                    addRect(rect, radiusPt: effR, fill: fill, border: isFocused ? focusRing : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, specialMaterial: mat, bypassEraMorph: sw.w01 < 0.45)
                    let brightModern = !palette.isLight && sw.w26 > 0.55
                    textColor = brightModern ? SIMD4<Float>(0.05, 0.06, 0.08, 1) : SIMD4<Float>(1.0, 1.0, 1.0, 0.98)
                }
            } else {
                let effLight = palette.isLight
                let base = effLight ? SIMD4<Float>(0.09, 0.10, 0.12, 0.96) : SIMD4<Float>(0.96, 0.97, 0.99, 0.96)
                let fill = isHovered ? ZeroKitPalette.shiftOKLabLightness(base, deltaL: effLight ? 0.06 : -0.06) : base
                addRect(rect, radiusPt: radius, fill: fill, border: isFocused ? focusRing : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
                textColor = effLight ? SIMD4<Float>(0.98, 0.98, 0.99, 1) : SIMD4<Float>(0.05, 0.06, 0.08, 1)
            }

        case .accent:
            if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold && eraTimeline == .macOS {
                let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
                if sw.w07 > 0.50 {
                    // Snow Leopard active toolbar toggle: depressed dark graphite/slate with crisp border + inset top shadow (ZERO borderless Vista cyan!)
                    let cr: Float = 3.5
                    addRect(rect.offsetBy(dx: 0, dy: 0.85), radiusPt: cr, fill: SIMD4<Float>(1, 1, 1, 0.44), opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                    let topSlate = isHovered ? SIMD4<Float>(0.39, 0.39, 0.41, 1.0) : SIMD4<Float>(0.353, 0.353, 0.369, 1.0)
                    let botSlate = isHovered ? SIMD4<Float>(0.46, 0.46, 0.48, 1.0) : SIMD4<Float>(0.424, 0.424, 0.447, 1.0)
                    let bSlate = isFocused ? focusRing : SIMD4<Float>(0.243, 0.243, 0.259, 0.96)
                    addRect(rect, radiusPt: cr, fill: topSlate, fillBottom: botSlate, border: bSlate, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                    let inClip = rect.insetBy(dx: 1, dy: 1).intersection(clipPt ?? rect)
                    addRect(CGRect(x: rect.minX + 1, y: rect.minY + 0.8, width: rect.width - 2, height: 2.8), radiusPt: 1.5, fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0.0), opacity: isEnabled ? 1 : 0.45, clipPt: inClip, layer: layer, bypassEraMorph: true)
                    textColor = SIMD4<Float>(1, 1, 1, 0.98)
                } else {
                    let fill = isHovered ? ZeroKitPalette.shiftOKLabLightness(palette.accent, deltaL: 0.05) : palette.accent
                    addRect(rect, radiusPt: radius, fill: fill, border: isFocused ? SIMD4<Float>(1, 1, 1, 0.9) : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
                    textColor = SIMD4<Float>(1, 1, 1, 0.98)
                }
            } else {
                let fill = isHovered ? ZeroKitPalette.shiftOKLabLightness(palette.accent, deltaL: 0.05) : palette.accent
                addRect(rect, radiusPt: radius, fill: fill, border: isFocused ? SIMD4<Float>(1, 1, 1, 0.9) : .zero, borderWidthPt: isFocused ? 2.0 : 0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
                textColor = SIMD4<Float>(1, 1, 1, 0.98)
            }

        case .glass:
            let tint: SIMD4<Float>
            let glassBorder: SIMD4<Float>
            if isSelected {
                tint = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, isLightMode ? 0.24 : 0.30)
                glassBorder = isFocused ? focusRing : SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.55)
            } else if isLightMode {
                tint = isHovered ? SIMD4<Float>(1, 1, 1, 0.20) : (isNestedGlass ? SIMD4<Float>(0, 0, 0, 0) : SIMD4<Float>(1, 1, 1, 0.08))
                glassBorder = isFocused ? focusRing : SIMD4<Float>(0.08, 0.10, 0.14, 0.22)
            } else {
                tint = isHovered ? SIMD4<Float>(1, 1, 1, 0.14) : (isNestedGlass ? SIMD4<Float>(0, 0, 0, 0) : SIMD4<Float>(1, 1, 1, 0.06))
                glassBorder = isFocused ? focusRing : palette.glassBorder
            }
            if isNestedGlass {
                // Apple's nested .glassEffect(.regular, in: Capsule()) carries a whisper-subtle elevation shadow (~3/255)
                addSoftShadow(
                    rect,
                    radiusPt: radius,
                    sigmaPt: 4.0,
                    offsetYPt: 3.0,
                    color: SIMD4<Float>(0, 0, 0, isLightMode ? 0.02 : 0.03),
                    clipPt: clipPt,
                    layer: layer
                )
            }
            addLiquidGlass(
                rect,
                radiusPt: radius,
                tint: tint,
                border: glassBorder,
                borderWidthPt: isFocused ? 2.0 : 0.75,
                strength: 1.0,
                opacity: isEnabled ? 1 : 0.45,
                isNested: isNestedGlass,
                clipPt: clipPt,
                layer: layer
            )
            if isSelected {
                textColor = isLightMode ? SIMD4<Float>(0.0, 0.0, 0.0, 0.92) : SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
            } else {
                let vp = GlyphVibrancy.glassPrimary(isLightMode: isLightMode)
                textColor = vp.color
                textVibrancy = vp.vibrancy
            }

        case .pill, .subtle:
            if !lockModernChrome && eraProgress < AppleUIEra.identityThreshold {
                let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
                if sw.w84 > 0.45 {
                    let fill84: SIMD4<Float> = isSelected ? SIMD4(0, 0, 0, 1) : SIMD4(1, 1, 1, 1)
                    let border84 = isFocused ? focusRing : SIMD4<Float>(0, 0, 0, 1)
                    addRect(rect, radiusPt: 0, fill: fill84, border: border84, borderWidthPt: isFocused ? 2.0 : 1.25, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                    textColor = isSelected ? SIMD4(1, 1, 1, 1) : SIMD4(0, 0, 0, 1)
                } else if sw.w97 > 0.45 {
                    let fill97: SIMD4<Float> = isSelected ? SIMD4(0.36, 0.36, 0.40, 1) : (isHovered ? SIMD4(0.91, 0.91, 0.93, 1) : SIMD4(0.865, 0.865, 0.875, 1))
                    let border97 = isFocused ? focusRing : SIMD4<Float>(0.18, 0.18, 0.20, 0.95)
                    addRect(rect, radiusPt: 2.0, fill: fill97, border: border97, borderWidthPt: isFocused ? 2.0 : 1.0, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, specialMaterial: 6.0, bypassEraMorph: true)
                    textColor = isSelected ? SIMD4(1, 1, 1, 1) : SIMD4(0.04, 0.04, 0.06, 0.98)
                } else if (sw.w01 + sw.w07) > (eraTimeline == .macOS ? 0.50 : 0.45) {
                    let effHistR = AppleUIEra.morphRadius(radius, rectPt: rect, eraProgress: eraProgress, timeline: eraTimeline)
                    if sw.w07 > 0.50 && eraTimeline == .macOS {
                        let cr: Float = 3.5
                        addRect(rect.offsetBy(dx: 0, dy: 0.85), radiusPt: cr, fill: SIMD4<Float>(1, 1, 1, 0.46), opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                        if isSelected {
                            // Authentic 10.6 depressed dark-slate textured toolbar toggle
                            let topSlate = isHovered ? SIMD4<Float>(0.39, 0.39, 0.41, 1.0) : SIMD4<Float>(0.353, 0.353, 0.369, 1.0)
                            let botSlate = isHovered ? SIMD4<Float>(0.46, 0.46, 0.48, 1.0) : SIMD4<Float>(0.424, 0.424, 0.447, 1.0)
                            let bSel = isFocused ? focusRing : SIMD4<Float>(0.243, 0.243, 0.259, 0.96)
                            addRect(rect, radiusPt: cr, fill: topSlate, fillBottom: botSlate, border: bSel, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                            let inClip = rect.insetBy(dx: 1, dy: 1).intersection(clipPt ?? rect)
                            addRect(CGRect(x: rect.minX + 1, y: rect.minY + 0.8, width: rect.width - 2, height: 2.8), radiusPt: 1.5, fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0.0), opacity: isEnabled ? 1 : 0.45, clipPt: inClip, layer: layer, bypassEraMorph: true)
                            textColor = SIMD4(1, 1, 1, 0.98)
                        } else {
                            // Authentic 10.6 NSTexturedRoundedBezelStyle satin-silver toolbar button (#FAFAFA -> #CFCFCF, #68686C border, 1px white bottom catch-light)
                            let topCol = isHovered ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.980, 0.980, 0.984, 1.0)
                            let botCol = isHovered ? SIMD4<Float>(0.855, 0.855, 0.867, 1.0) : SIMD4<Float>(0.812, 0.812, 0.824, 1.0)
                            let bHist = isFocused ? focusRing : SIMD4<Float>(0.408, 0.408, 0.424, 0.94)
                            addRect(rect, radiusPt: cr, fill: topCol, fillBottom: botCol, border: bHist, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                            textColor = SIMD4(0.125, 0.125, 0.135, 0.98)
                        }
                    } else {
                        let selFill = sw.w01 > 0.45 ? SIMD4<Float>(0.08, 0.44, 0.92, 1) : SIMD4<Float>(0.22, 0.36, 0.56, 1)
                        let unselFill = sw.w01 > 0.45 ? SIMD4<Float>(0.96, 0.975, 0.995, 0.98) : SIMD4<Float>(0.94, 0.95, 0.965, 0.98)
                        let fillHist = isSelected ? selFill : (isHovered ? SIMD4(1, 1, 1, 1) : unselFill)
                        let bHist = isFocused ? focusRing : SIMD4<Float>(0.38, 0.44, 0.54, 0.72)
                        addRect(rect, radiusPt: effHistR, fill: fillHist, border: bHist, borderWidthPt: isFocused ? 2.0 : 0.85, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer, specialMaterial: sw.w07 > 0.45 ? 7.0 : 0.0, bypassEraMorph: sw.w07 > 0.45)
                        textColor = isSelected ? SIMD4(1, 1, 1, 0.98) : SIMD4(0.05, 0.06, 0.09, 0.98)
                    }
                } else {
                    let baseFill: SIMD4<Float>
                    if isSelected {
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
            } else {
                let baseFill: SIMD4<Float>
                if isSelected {
                    baseFill = palette.accentSoft
                } else if isHovered {
                    baseFill = isLightMode ? SIMD4<Float>(0.06, 0.07, 0.10, 0.10) : SIMD4<Float>(1, 1, 1, 0.12)
                } else {
                    baseFill = palette.surfaceSubtle
                }
                let border = isFocused ? focusRing : (isSelected ? SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.55) : palette.border)
                addRect(rect, radiusPt: radius, fill: baseFill, border: border, borderWidthPt: borderW, opacity: isEnabled ? 1 : 0.45, clipPt: clipPt, layer: layer)
                textColor = isSelected ? palette.accent : palette.textPrimary
            }
        }

        // Measure icon + label for crisp horizontal centering
        let iconW: Float = symbol != nil ? Float(fontSizePt + 3) : 0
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
            let textY = midY - Float(fontSizePt * 0.62)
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

    /// Historically authentic text selection highlight across 40 years of Apple UI:
    /// - 1984 System 1: pure 1-bit `InvertRect` (solid `#000000` bar + inverted `#FFFFFF` selected text)
    /// - 1997 Mac OS 8 Platinum: classic Platinum Lavender / Periwinkle `#B3B3DA` (`rgb(179,179,218)`)
    /// - 2001 OS X Aqua: sky-aqua `#B5D5FF`
    /// - 2009 Snow Leopard / 2014 Yosemite: Apple selection blue `#B4D5FE`
    /// - 2026 Liquid Glass: modern translucent system accent
    func textSelectionStyle(isOverlay: Bool = false) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool) {
        let modernFill = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, isLightMode ? 0.24 : 0.34)
        if lockModernChrome || eraProgress >= AppleUIEra.identityThreshold {
            return (modernFill, 3.0, false)
        }
        let sw = AppleUIEra.semanticWeights(for: eraProgress, timeline: eraTimeline)
        let c84 = isOverlay ? SIMD4<Float>(0.0, 0.0, 0.0, 0.22) : SIMD4<Float>(0.0, 0.0, 0.0, 1.0)
        let c97 = SIMD4<Float>(0.702, 0.702, 0.855, isOverlay ? 0.48 : 0.88) // Mac OS 8 Platinum #B3B3DA
        let c01 = SIMD4<Float>(0.55, 0.78, 1.0, isOverlay ? 0.42 : 0.65)     // OS X Aqua #B5D5FF
        let cSL = SIMD4<Float>(0.45, 0.72, 1.0, isOverlay ? 0.36 : 0.56)     // Snow Leopard #B4D5FE
        let c14 = (palette.isLight || eraTimeline != .macOS)
            ? cSL
            : SIMD4<Float>(0.16, 0.40, 0.72, isOverlay ? 0.42 : 0.58)        // Yosemite Dark Mode crisp blue selection
        let fill = c84 * sw.w84
            + c97 * sw.w97
            + c01 * sw.w01
            + cSL * (sw.w07 + sw.w12)
            + c14 * sw.w14
            + modernFill * sw.w26
        let radius = 0.0 * (sw.w84 + sw.w97) + 1.0 * sw.w01 + 1.5 * (sw.w07 + sw.w12 + sw.w14) + 3.0 * sw.w26
        return (fill, radius, !isOverlay && sw.w84 > 0.5)
    }

    /// Unified 1-call pure-Metal TextField / TextArea: renders background, selection highlights,
    /// CJK IME marked-text clauses, wrapped or single-line Retina text, blinking caret, and AX node.
    @discardableResult
    func textEditor(
        id: String,
        rect: CGRect,
        state: TextEditorState,
        placeholder: String,
        role: FontRole = .regular,
        fontSizePt: CGFloat = 13.5,
        multiline: Bool = true,
        isFocused: Bool = false,
        useGlass: Bool = false,
        axRole: AXRole = .textArea,
        groupID: String? = nil,
        searchHighlightQuery: String? = nil,
        showSolidCaret: Bool = false,
        trailingInsetPt: CGFloat = 0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 12,
        nowWallTime: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) -> TextEditorLayout {
        let padX: Float = 12
        let padY: Float = multiline ? 10 : max(6, (Float(rect.height) - Float(fontSizePt * 1.35)) * 0.5)
        let innerRect = CGRect(
            x: rect.minX + CGFloat(padX),
            y: rect.minY + CGFloat(padY),
            width: max(24, rect.width - CGFloat(padX * 2) - trailingInsetPt),
            height: max(18, rect.height - CGFloat(padY * 2))
        )
        let effectiveClip = clipPt.map { $0.intersection(innerRect) } ?? innerRect
        let focusBorder = SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, 0.90)

        if useGlass {
            addLiquidGlass(
                rect,
                radiusPt: multiline ? 14 : Float(rect.height * 0.5),
                border: isFocused ? focusBorder : palette.glassBorder,
                borderWidthPt: isFocused ? 1.8 : 0.75,
                clipPt: clipPt,
                layer: layer
            )
        } else {
            addRect(
                rect,
                radiusPt: multiline ? 12 : 8,
                fill: palette.surface,
                border: isFocused ? focusBorder : palette.borderStrong,
                borderWidthPt: isFocused ? 1.75 : 0.75,
                clipPt: clipPt,
                layer: layer
            )
        }

        let lh = atlas.lineHeight(role: role, sizePt: fontSizePt, multiplier: 1.42)
        let layout = TextEditorLayout.compute(
            text: state.text,
            atlas: atlas,
            role: role,
            fontSizePt: fontSizePt,
            lineHeightPt: lh,
            maxWidthPt: Float(innerRect.width),
            multiline: multiline
        )

        if state.text.isEmpty {
            drawText(
                placeholder,
                xPt: Float(innerRect.minX),
                yPt: Float(innerRect.minY),
                role: role,
                sizePt: fontSizePt,
                color: palette.textMuted,
                maxWidthPt: innerRect.width,
                clipPt: effectiveClip,
                layer: layer
            )
        } else {
            // 1a. Live Search Match Highlights (when searchHighlightQuery is non-empty)
            if let q = searchHighlightQuery, !q.isEmpty {
                let ns = state.text as NSString
                let matchFill = SIMD4<Float>(palette.warn.x, palette.warn.y, palette.warn.z, isLightMode ? 0.34 : 0.36)
                var searchLoc = 0
                while searchLoc < ns.length {
                    let found = ns.range(of: q, options: [.caseInsensitive], range: NSRange(location: searchLoc, length: ns.length - searchLoc))
                    if found.location == NSNotFound || found.length == 0 { break }
                    let mLo = found.location
                    let mHi = found.location + found.length
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, mLo)
                        let hi = min(line.utf16Range.upperBound, mHi)
                        guard hi > lo else { continue }
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let y = Float(innerRect.minY) + line.yPt - state.scrollY
                        let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt))
                        addRect(r, radiusPt: 3, fill: matchFill, clipPt: effectiveClip, layer: layer)
                    }
                    searchLoc = mHi
                }
            }

            // 1b. Selection highlight rects (historically accurate 1984 InvertRect, 1997 #B3B3DA Lavender, 2001-2014 Blue, 2026 Accent)
            let selStyle = textSelectionStyle(isOverlay: false)
            if !state.selectionUTF16.isEmpty {
                for line in layout.lines {
                    let lo = max(line.utf16Range.lowerBound, state.selectionUTF16.lowerBound)
                    let hi = min(line.utf16Range.upperBound, state.selectionUTF16.upperBound)
                    guard hi > lo else { continue }
                    let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                    let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                    let y = Float(innerRect.minY) + line.yPt - state.scrollY
                    let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt))
                    addRect(r, radiusPt: selStyle.radiusPt, fill: selStyle.fill, clipPt: effectiveClip, layer: layer, bypassEraMorph: true)
                }
            }

            // 2. CJK IME Marked-Text Underlines (active clause thick 2.5pt, inactive clauses thin 1.25pt)
            if let mr = state.markedRangeUTF16 {
                let clauses: [(range: Range<Int>, active: Bool)] = state.markedClauses.isEmpty
                    ? [(mr, true)]
                    : state.markedClauses.map { ((mr.lowerBound + $0.relativeUTF16Range.lowerBound)..<(mr.lowerBound + $0.relativeUTF16Range.upperBound), $0.isActive) }
                for clause in clauses {
                    let cColor = clause.active
                        ? palette.accent
                        : SIMD4<Float>(palette.textSecondary.x, palette.textSecondary.y, palette.textSecondary.z, 0.65)
                    let thick: CGFloat = clause.active ? 2.5 : 1.25
                    for line in layout.lines {
                        let lo = max(line.utf16Range.lowerBound, clause.range.lowerBound)
                        let hi = min(line.utf16Range.upperBound, clause.range.upperBound)
                        guard hi > lo else { continue }
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let y = Float(innerRect.minY) + line.yPt - state.scrollY + line.heightPt - Float(thick)
                        let r = CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: thick)
                        addRect(r, radiusPt: 1, fill: cColor, clipPt: effectiveClip, layer: layer)
                    }
                }
            }

            // 3. Draw visible lines (with authentic 1984 1-bit inverted white glyphs inside selected spans!)
            for line in layout.lines {
                let y = Float(innerRect.minY) + line.yPt - state.scrollY
                if y + line.heightPt < Float(innerRect.minY) - 8 || y > Float(innerRect.maxY) + 8 { continue }
                drawText(
                    line.text,
                    xPt: Float(innerRect.minX) - state.scrollX,
                    yPt: y,
                    role: role,
                    sizePt: fontSizePt,
                    color: palette.textPrimary,
                    clipPt: effectiveClip,
                    layer: layer
                )
                if selStyle.invertSelectedText && !state.selectionUTF16.isEmpty {
                    let lo = max(line.utf16Range.lowerBound, state.selectionUTF16.lowerBound)
                    let hi = min(line.utf16Range.upperBound, state.selectionUTF16.upperBound)
                    if hi > lo {
                        let x0 = Float(atlas.xOffset(in: line.text, utf16Index: lo - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let x1 = Float(atlas.xOffset(in: line.text, utf16Index: hi - line.utf16Range.lowerBound, role: role, sizePt: fontSizePt))
                        let selClip = effectiveClip.intersection(CGRect(x: CGFloat(Float(innerRect.minX) + min(x0, x1) - state.scrollX), y: CGFloat(y), width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(line.heightPt)))
                        if !selClip.isNull && !selClip.isEmpty {
                            drawText(
                                line.text,
                                xPt: Float(innerRect.minX) - state.scrollX,
                                yPt: y,
                                role: role,
                                sizePt: fontSizePt,
                                color: SIMD4<Float>(1, 1, 1, 1),
                                clipPt: selClip,
                                layer: layer
                            )
                        }
                    }
                }
            }
        }

        // 4. Blinking Retina Caret when focused (driven by ZeroKitCanvasView's 0.56s caretBlinkTimer; solid while typing)
        if isFocused && showSolidCaret {
            let caret = layout.caretPoint(forUTF16: state.caretUTF16, atlas: atlas)
            let cx = Float(innerRect.minX) + caret.xPt - state.scrollX
            let cy = Float(innerRect.minY) + caret.yPt - state.scrollY
            let caretRect = CGRect(x: CGFloat(cx), y: CGFloat(cy + 1), width: 1.75, height: CGFloat(max(12, lh - 3)))
            addRect(caretRect, radiusPt: 0.8, fill: palette.accent, clipPt: effectiveClip, layer: layer)
        }

        // 5. Draggable macOS-style overlay scrollbar knob when multiline content overflows
        if multiline && layout.totalHeightPt > Float(innerRect.height) + 4 {
            let track = CGRect(x: rect.maxX - 11, y: rect.minY + 6, width: 7, height: max(20, rect.height - 12))
            scrollbar(
                id: "sb_\(id)",
                trackRect: track,
                contentExtent: layout.totalHeightPt,
                viewportExtent: Float(innerRect.height),
                scrollOffset: state.scrollY,
                isHorizontal: false,
                clipPt: clipPt,
                layer: layer
            )
        }

        registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: axRole,
            label: placeholder,
            value: state.text,
            groupID: groupID,
            isSelected: isFocused,
            isEnabled: true
        ))
        return layout
    }

    /// Compact pill badge (for status indicators, 0Hz idle, GPU ms, etc.)
    @discardableResult
    func badge(
        text: String,
        xPt: Float,
        yPt: Float,
        color: SIMD4<Float>,
        bgAlpha: Float = 0.16,
        fontSizePt: CGFloat = 11,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) -> Float {
        let tw = Float(atlas.measureWidth(text: text, role: .semibold, sizePt: fontSizePt))
        let w = tw + 14
        let h: Float = Float(fontSizePt) + 9
        let rect = CGRect(x: CGFloat(xPt), y: CGFloat(yPt), width: CGFloat(w), height: CGFloat(h))
        if !lockModernChrome && eraProgress < 0.5 {
            addRect(rect, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.0, clipPt: clipPt, layer: layer, bypassEraMorph: true)
            drawText(text, xPt: xPt + 7, yPt: yPt + 3.5, role: .semibold, sizePt: fontSizePt, color: SIMD4<Float>(0, 0, 0, 1), clipPt: clipPt, layer: layer)
            return w
        }
        addRect(
            rect,
            radiusPt: h * 0.5,
            fill: SIMD4<Float>(color.x, color.y, color.z, bgAlpha),
            border: SIMD4<Float>(color.x, color.y, color.z, 0.35),
            borderWidthPt: 0.6,
            clipPt: clipPt,
            layer: layer
        )
        drawText(text, xPt: xPt + 7, yPt: yPt + 3.5, role: .semibold, sizePt: fontSizePt, color: color, clipPt: clipPt, layer: layer)
        return w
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

    /// Draggable macOS-style overlay scrollbar knob handle rendered directly on GPU.
    /// When `id` is supplied, registers `ScrollbarGeometry` on `RenderScene.scrollbars` for 1:1 drag scrubbing.
    func scrollbar(
        id: String? = nil,
        trackRect: CGRect,
        contentExtent: Float,
        viewportExtent: Float,
        scrollOffset: Float,
        isHorizontal: Bool = false,
        isHovered: Bool = false,
        isDragging: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .overlay
    ) {
        let maxOff = contentExtent - viewportExtent
        guard maxOff > 1, contentExtent > 1 else { return }
        let ratio = max(0.05, min(1.0, viewportExtent / contentExtent))
        let frac = max(0, min(1, scrollOffset / maxOff))
        let active = isHovered || isDragging
        let trackFill = isLightMode
            ? SIMD4<Float>(0.08, 0.10, 0.14, active ? 0.10 : 0.04)
            : SIMD4<Float>(1.0, 1.0, 1.0, active ? 0.10 : 0.04)
        let thumbColor: SIMD4<Float>
        if isDragging {
            thumbColor = isLightMode
                ? SIMD4<Float>(0.10, 0.12, 0.18, 0.72)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.72)
        } else if isHovered {
            thumbColor = isLightMode
                ? SIMD4<Float>(0.10, 0.12, 0.18, 0.54)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.52)
        } else {
            let isYosDark = !lockModernChrome && eraProgress < AppleUIEra.identityThreshold && eraTimeline == .macOS && !isLightMode && AppleUIEra.semanticWeights(for: eraProgress, timeline: .macOS).w14 > 0.45
            thumbColor = isLightMode
                ? SIMD4<Float>(0.10, 0.12, 0.16, 0.36)
                : SIMD4<Float>(1.0, 1.0, 1.0, isYosDark ? 0.46 : 0.34)
        }

        let thick: CGFloat = active ? 9.0 : 7.0
        let thumbRect: CGRect
        let visualTrack: CGRect
        let hitRect: CGRect
        if isHorizontal {
            visualTrack = CGRect(x: trackRect.minX, y: trackRect.maxY - thick, width: trackRect.width, height: thick)
            let thumbW = max(34, Float(visualTrack.width) * ratio)
            let travel = max(0, Float(visualTrack.width) - thumbW)
            thumbRect = CGRect(x: visualTrack.minX + CGFloat(travel * frac), y: visualTrack.minY, width: CGFloat(thumbW), height: thick)
            hitRect = CGRect(x: visualTrack.minX - 2, y: visualTrack.maxY - 16, width: visualTrack.width + 4, height: 18)
        } else {
            visualTrack = CGRect(x: trackRect.maxX - thick, y: trackRect.minY, width: thick, height: trackRect.height)
            let thumbH = max(34, Float(visualTrack.height) * ratio)
            let travel = max(0, Float(visualTrack.height) - thumbH)
            thumbRect = CGRect(x: visualTrack.minX, y: visualTrack.minY + CGFloat(travel * frac), width: thick, height: CGFloat(thumbH))
            hitRect = CGRect(x: visualTrack.maxX - 16, y: visualTrack.minY - 2, width: 18, height: visualTrack.height + 4)
        }

        addRect(visualTrack, radiusPt: Float(thick * 0.5), fill: trackFill, clipPt: clipPt, layer: layer)
        addRect(thumbRect, radiusPt: Float(thick * 0.5), fill: thumbColor, border: SIMD4<Float>(1, 1, 1, active ? 0.25 : 0.10), borderWidthPt: 0.5, clipPt: clipPt, layer: layer)

        if let id {
            registerScrollbar(ScrollbarGeometry(
                id: id,
                trackRectPt: visualTrack,
                thumbRectPt: thumbRect,
                hitRectPt: hitRect,
                maxOffset: maxOff,
                isHorizontal: isHorizontal
            ))
            registerHit(HitRegion(id: id, rectPt: hitRect, clipRectPt: clipPt, zOrder: 160, role: .button, label: isHorizontal ? "Horizontal Scrollbar" : "Vertical Scrollbar"))
        }
    }
}
