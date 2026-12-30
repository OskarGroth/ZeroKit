import Foundation
import simd

/// Björn Ottosson's OKLab perceptual color space conversion & interpolation (pure `ZeroKitCore`).
/// Eliminates muddy sRGB midpoints in ambient crossfades, aurora gradients, and interactive hover shifts.
public enum OKLab {
    @inline(__always)
    private static func sRGBToLinear(_ c: Float) -> Float {
        let clamped = c.isFinite ? max(0, min(1, c)) : 0
        return clamped <= 0.04045 ? (clamped / 12.92) : powf((clamped + 0.055) / 1.055, 2.4)
    }

    @inline(__always)
    private static func linearToSRGB(_ c: Float) -> Float {
        let clamped = c.isFinite ? max(0, min(1, c)) : 0
        return clamped <= 0.0031308 ? (12.92 * clamped) : (1.055 * powf(clamped, 1.0 / 2.4) - 0.055)
    }

    public static func sRGBToOKLab(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        let r = sRGBToLinear(rgb.x)
        let g = sRGBToLinear(rgb.y)
        let b = sRGBToLinear(rgb.z)

        let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b

        let l_ = cbrtf(max(0, l))
        let m_ = cbrtf(max(0, m))
        let s_ = cbrtf(max(0, s))

        return SIMD3<Float>(
            0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
            1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
            0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
        )
    }

    public static func okLabToSRGB(_ lab: SIMD3<Float>) -> SIMD3<Float> {
        let L = lab.x.isFinite ? lab.x : 0
        let a = lab.y.isFinite ? lab.y : 0
        let bk = lab.z.isFinite ? lab.z : 0
        let l_ = L + 0.3963377774 * a + 0.2158037573 * bk
        let m_ = L - 0.1055613458 * a - 0.0638541728 * bk
        let s_ = L - 0.0894841775 * a - 1.2914855480 * bk

        let l = l_ * l_ * l_
        let m = m_ * m_ * m_
        let s = s_ * s_ * s_

        let r = +4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s

        return SIMD3<Float>(linearToSRGB(r), linearToSRGB(g), linearToSRGB(b))
    }

    /// Perceptually uniform interpolation between two sRGB colors in OKLab space.
    public static func lerpRGB(_ a: SIMD3<Float>, _ b: SIMD3<Float>, t rawT: Float) -> SIMD3<Float> {
        let t = rawT.isFinite ? max(0, min(1, rawT)) : 0
        if t <= 0 { return SIMD3<Float>(a.x.isFinite ? max(0, min(1, a.x)) : 0, a.y.isFinite ? max(0, min(1, a.y)) : 0, a.z.isFinite ? max(0, min(1, a.z)) : 0) }
        if t >= 1 { return SIMD3<Float>(b.x.isFinite ? max(0, min(1, b.x)) : 0, b.y.isFinite ? max(0, min(1, b.y)) : 0, b.z.isFinite ? max(0, min(1, b.z)) : 0) }
        let la = sRGBToOKLab(a)
        let lb = sRGBToOKLab(b)
        return okLabToSRGB(la + (lb - la) * t)
    }

    /// Perceptually uniform RGBA interpolation (RGB in OKLab space, alpha linearly interpolated).
    public static func lerpRGBA(_ a: SIMD4<Float>, _ b: SIMD4<Float>, t rawT: Float) -> SIMD4<Float> {
        let t = rawT.isFinite ? max(0, min(1, rawT)) : 0
        let rgb = lerpRGB(SIMD3(a.x, a.y, a.z), SIMD3(b.x, b.y, b.z), t: t)
        let aw = a.w.isFinite ? max(0, min(1, a.w)) : 0
        let bw = b.w.isFinite ? max(0, min(1, b.w)) : 0
        return SIMD4<Float>(rgb.x, rgb.y, rgb.z, aw + (bw - aw) * t)
    }

    /// Shifts perceptual OKLab lightness `L` by `deltaL` while preserving hue, chroma, and alpha.
    public static func shiftLightness(_ rgba: SIMD4<Float>, deltaL: Float) -> SIMD4<Float> {
        var lab = sRGBToOKLab(SIMD3(rgba.x, rgba.y, rgba.z))
        let dL = deltaL.isFinite ? deltaL : 0
        lab.x = max(0, min(1, lab.x + dL))
        let rgb = okLabToSRGB(lab)
        let aw = rgba.w.isFinite ? max(0, min(1, rgba.w)) : 0
        return SIMD4<Float>(rgb.x, rgb.y, rgb.z, aw)
    }
}

/// Compatibility alias for `OKLab`.
/// Compatibility alias for `Theme`.

/// Optional fine-grained surface, track, border, and foreground overrides for native control
/// primitives. Leave any field `nil` to inherit from the active `Theme`'s resolved `ColorPalette`
/// (or calibrated macOS 27 defaults under `Theme.apple`).
public struct ControlSurfaceTokens: Sendable, Equatable {
    public var controlFill: SIMD4<Float>?
    public var controlFillPressed: SIMD4<Float>?
    public var controlFillDisabled: SIMD4<Float>?
    public var trackOff: SIMD4<Float>?
    public var trackOffPressed: SIMD4<Float>?
    public var switchTrackOn: SIMD4<Float>?
    public var switchTrackOnPressed: SIMD4<Float>?
    public var switchTrackOff: SIMD4<Float>?
    public var switchTrackOffPressed: SIMD4<Float>?
    public var thumbFill: SIMD4<Float>?
    public var thumbFillOn: SIMD4<Float>?
    public var fieldBg: SIMD4<Float>?
    public var fieldBorder: SIMD4<Float>?
    public var popUpFill: SIMD4<Float>?
    public var popUpFillOpen: SIMD4<Float>?
    public var popUpBorder: SIMD4<Float>?
    public var labelPrimary: SIMD4<Float>?
    public var labelSecondary: SIMD4<Float>?
    public var labelDisabled: SIMD4<Float>?
    public var accent: SIMD4<Float>?
    public var accentPressed: SIMD4<Float>?
    public var accentDisabled: SIMD4<Float>?
    public var accentForeground: SIMD4<Float>?
    public var destructive: SIMD4<Float>?
    public var destructivePressed: SIMD4<Float>?
    public var selectionBg: SIMD4<Float>?
    public var focusRing: SIMD4<Float>?
    public var divider: SIMD4<Float>?

    public init(
        controlFill: SIMD4<Float>? = nil,
        controlFillPressed: SIMD4<Float>? = nil,
        controlFillDisabled: SIMD4<Float>? = nil,
        trackOff: SIMD4<Float>? = nil,
        trackOffPressed: SIMD4<Float>? = nil,
        switchTrackOn: SIMD4<Float>? = nil,
        switchTrackOnPressed: SIMD4<Float>? = nil,
        switchTrackOff: SIMD4<Float>? = nil,
        switchTrackOffPressed: SIMD4<Float>? = nil,
        thumbFill: SIMD4<Float>? = nil,
        thumbFillOn: SIMD4<Float>? = nil,
        fieldBg: SIMD4<Float>? = nil,
        fieldBorder: SIMD4<Float>? = nil,
        popUpFill: SIMD4<Float>? = nil,
        popUpFillOpen: SIMD4<Float>? = nil,
        popUpBorder: SIMD4<Float>? = nil,
        labelPrimary: SIMD4<Float>? = nil,
        labelSecondary: SIMD4<Float>? = nil,
        labelDisabled: SIMD4<Float>? = nil,
        accent: SIMD4<Float>? = nil,
        accentPressed: SIMD4<Float>? = nil,
        accentDisabled: SIMD4<Float>? = nil,
        accentForeground: SIMD4<Float>? = nil,
        destructive: SIMD4<Float>? = nil,
        destructivePressed: SIMD4<Float>? = nil,
        selectionBg: SIMD4<Float>? = nil,
        focusRing: SIMD4<Float>? = nil,
        divider: SIMD4<Float>? = nil
    ) {
        self.controlFill = controlFill
        self.controlFillPressed = controlFillPressed
        self.controlFillDisabled = controlFillDisabled
        self.trackOff = trackOff
        self.trackOffPressed = trackOffPressed
        self.switchTrackOn = switchTrackOn
        self.switchTrackOnPressed = switchTrackOnPressed
        self.switchTrackOff = switchTrackOff
        self.switchTrackOffPressed = switchTrackOffPressed
        self.thumbFill = thumbFill
        self.thumbFillOn = thumbFillOn
        self.fieldBg = fieldBg
        self.fieldBorder = fieldBorder
        self.popUpFill = popUpFill
        self.popUpFillOpen = popUpFillOpen
        self.popUpBorder = popUpBorder
        self.labelPrimary = labelPrimary
        self.labelSecondary = labelSecondary
        self.labelDisabled = labelDisabled
        self.accent = accent
        self.accentPressed = accentPressed
        self.accentDisabled = accentDisabled
        self.accentForeground = accentForeground
        self.destructive = destructive
        self.destructivePressed = destructivePressed
        self.selectionBg = selectionBg
        self.focusRing = focusRing
        self.divider = divider
    }

    /// Merges field-level overrides on top of `self` without discarding unrelated tokens.
    public func merging(_ overrides: ControlSurfaceTokens?) -> ControlSurfaceTokens {
        guard let o = overrides else { return self }
        return ControlSurfaceTokens(
            controlFill: o.controlFill ?? controlFill,
            controlFillPressed: o.controlFillPressed ?? controlFillPressed,
            controlFillDisabled: o.controlFillDisabled ?? controlFillDisabled,
            trackOff: o.trackOff ?? trackOff,
            trackOffPressed: o.trackOffPressed ?? trackOffPressed,
            switchTrackOn: o.switchTrackOn ?? switchTrackOn,
            switchTrackOnPressed: o.switchTrackOnPressed ?? switchTrackOnPressed,
            switchTrackOff: o.switchTrackOff ?? switchTrackOff,
            switchTrackOffPressed: o.switchTrackOffPressed ?? switchTrackOffPressed,
            thumbFill: o.thumbFill ?? thumbFill,
            thumbFillOn: o.thumbFillOn ?? thumbFillOn,
            fieldBg: o.fieldBg ?? fieldBg,
            fieldBorder: o.fieldBorder ?? fieldBorder,
            popUpFill: o.popUpFill ?? popUpFill,
            popUpFillOpen: o.popUpFillOpen ?? popUpFillOpen,
            popUpBorder: o.popUpBorder ?? popUpBorder,
            labelPrimary: o.labelPrimary ?? labelPrimary,
            labelSecondary: o.labelSecondary ?? labelSecondary,
            labelDisabled: o.labelDisabled ?? labelDisabled,
            accent: o.accent ?? accent,
            accentPressed: o.accentPressed ?? accentPressed,
            accentDisabled: o.accentDisabled ?? accentDisabled,
            accentForeground: o.accentForeground ?? accentForeground,
            destructive: o.destructive ?? destructive,
            destructivePressed: o.destructivePressed ?? destructivePressed,
            selectionBg: o.selectionBg ?? selectionBg,
            focusRing: o.focusRing ?? focusRing,
            divider: o.divider ?? divider
        )
    }
}

/// Composable, pure-`ZeroKitCore` design token theme (`shadcn/ui` CSS-variables equivalent for Native Metal).
///
/// Set `ctx.theme = .graphite` (or `.monochrome`, `.editorial`, `.midnightOLED`, `.highContrast`, or your own custom
/// `Theme`) to restyle every component, block, and primitive consistently across Dark & Light Mode,
/// live macOS/iOS System Accent, Increase Contrast, and Reduce Transparency — without modifying shader code.
public struct Theme: Sendable, Equatable {
    public let id: String
    public let displayName: String
    /// Multiplier applied to nominal corner radii (`1.0` = Apple standard, `0.65` = crisp pro, `0.0` = sharp).
    public let radiusScale: Float
    /// Nominal Liquid Glass optical strength (`1.0` = standard Apple Liquid Glass, `0.5` = subtle frosted).
    public let glassStrength: Float
    /// Optional fixed brand accent color (`nil` = inherit live macOS/iOS System Accent automatically).
    public let accentOverride: SIMD4<Float>?
    /// Optional custom dark/light base palettes (`nil` = use calibrated `ColorPalette.resolved(...)`).
    public let darkPalette: ColorPalette?
    public let lightPalette: ColorPalette?
    /// Optional explicit control surface token overrides for dark and light modes.
    public let darkControlSurfaces: ControlSurfaceTokens?
    public let lightControlSurfaces: ControlSurfaceTokens?
    /// Whether live macOS/iOS System Accent (`NSColor.controlAccentColor`) should override `palette.accent`.
    /// Defaults to `true` when `accentOverride == nil && darkPalette == nil && lightPalette == nil`
    /// (e.g. `.apple`), and `false` for custom-palette themes like `.monochrome` that define per-appearance accents.
    public let respectsSystemAccent: Bool

    public init(
        id: String,
        displayName: String,
        radiusScale: Float = 1.0,
        glassStrength: Float = 1.0,
        accentOverride: SIMD4<Float>? = nil,
        darkPalette: ColorPalette? = nil,
        lightPalette: ColorPalette? = nil,
        darkControlSurfaces: ControlSurfaceTokens? = nil,
        lightControlSurfaces: ControlSurfaceTokens? = nil,
        respectsSystemAccent: Bool? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.radiusScale = radiusScale.isFinite ? max(0, min(2.5, radiusScale)) : 1.0
        self.glassStrength = glassStrength.isFinite ? max(0, min(2.0, glassStrength)) : 1.0
        self.accentOverride = accentOverride
        self.darkPalette = darkPalette
        self.lightPalette = lightPalette
        self.darkControlSurfaces = darkControlSurfaces
        self.lightControlSurfaces = lightControlSurfaces
        self.respectsSystemAccent = respectsSystemAccent ?? (accentOverride == nil && darkPalette == nil && lightPalette == nil)
    }

    /// Returns the explicit `ControlSurfaceTokens` configured for the active appearance, if any.
    public func controlSurfaces(isLight: Bool) -> ControlSurfaceTokens? {
        isLight ? lightControlSurfaces : darkControlSurfaces
    }

    /// `true` when this theme defines custom palettes or control surfaces for the active appearance
    /// rather than stock default macOS system appearance.
    public func hasCustomControlAppearance(isLight: Bool) -> Bool {
        if isLight {
            return lightPalette != nil || lightControlSurfaces != nil
        } else {
            return darkPalette != nil || darkControlSurfaces != nil
        }
    }

    /// `true` when this theme defines custom palettes or control surfaces in either appearance.
    public var hasCustomControlAppearance: Bool {
        darkPalette != nil || lightPalette != nil || darkControlSurfaces != nil || lightControlSurfaces != nil
    }

    /// WCAG 2.1 relative luminance for an sRGB color in `[0, 1]`.
    public static func relativeLuminance(_ c: SIMD4<Float>) -> Float {
        func linearize(_ v: Float) -> Float {
            let clamped = v.isFinite ? max(0, min(1, v)) : 0
            return clamped <= 0.04045 ? (clamped / 12.92) : powf((clamped + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(c.x) + 0.7152 * linearize(c.y) + 0.0722 * linearize(c.z)
    }

    /// WCAG 2.1 contrast ratio in `[1, 21]` between two opaque sRGB colors.
    public static func contrastRatio(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> Float {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Selects pure white or deep ink foreground text to maximize WCAG contrast on `background`
    /// (falling back to pure black when deep ink is marginally below 4.5:1 on mid-luminance greys).
    public static func accessibleForeground(on background: SIMD4<Float>) -> SIMD4<Float> {
        let white = SIMD4<Float>(1, 1, 1, 1)
        let ink = SIMD4<Float>(0.04, 0.05, 0.07, 1)
        let wRatio = contrastRatio(white, background)
        let iRatio = contrastRatio(ink, background)
        if wRatio >= iRatio {
            return white
        }
        if iRatio < 4.5 {
            let pureBlack = SIMD4<Float>(0, 0, 0, 1)
            if contrastRatio(pureBlack, background) > iRatio {
                return pureBlack
            }
        }
        return ink
    }

    /// Selects Apple HIG foreground ink for filled accent controls and buttons (`lum > 0.28` -> deep ink,
    /// `lum <= 0.28` -> pure white, preserving Apple macOS System Blue white labels while flipping to dark ink
    /// on light ceramic/monochrome/amber fills). Under `increaseContrast == true`, delegates to strict WCAG
    /// `accessibleForeground(on:)`.
    public static func filledForeground(on background: SIMD4<Float>, increaseContrast: Bool = false) -> SIMD4<Float> {
        if increaseContrast {
            return accessibleForeground(on: background)
        }
        return relativeLuminance(background) > 0.28
            ? SIMD4<Float>(0.04, 0.05, 0.07, 0.98)
            : SIMD4<Float>(1, 1, 1, 0.98)
    }

    /// Scales a nominal corner radius by `radiusScale` (never negative or non-finite).
    @inline(__always)
    public func radius(_ basePt: Float) -> Float {
        guard basePt.isFinite, basePt > 0 else { return 0 }
        return max(0, basePt * radiusScale)
    }

    /// Computes a strict optical concentric inner corner radius (`outerPt - insetPt`), clamped to `minPt`.
    @inline(__always)
    public static func concentricRadius(outerPt: Float, insetPt: Float, minPt: Float = 4) -> Float {
        let safeMin = minPt.isFinite ? max(0, minPt) : 0
        guard outerPt.isFinite else { return safeMin }
        let safeInset = insetPt.isFinite ? max(0, insetPt) : 0
        return max(safeMin, outerPt - safeInset)
    }

    /// Resolves the concrete `ColorPalette` for the current appearance & accessibility flags.
    public func resolvePalette(
        isLight: Bool,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) -> ColorPalette {
        var pal: ColorPalette
        if isLight, let customLight = lightPalette {
            pal = customLight
        } else if !isLight, let customDark = darkPalette {
            pal = customDark
        } else {
            pal = ColorPalette.resolved(
                isLight: isLight,
                reduceTransparency: reduceTransparency,
                increaseContrast: increaseContrast
            )
        }

        if let accent = accentOverride {
            pal.accent = accent
            pal.accentSoft = SIMD4(accent.x, accent.y, accent.z, isLight ? 0.16 : 0.22)
        }

        if increaseContrast || reduceTransparency {
            // Preserve crisp WCAG contrast guarantees even on custom themes when OS accessibility flags are on,
            // resolving fallback ink polarity from the resolved palette's own `pal.isLight` (not host `isLight`).
            let fallback = ColorPalette.resolved(
                isLight: pal.isLight,
                reduceTransparency: reduceTransparency,
                increaseContrast: increaseContrast
            )
            let hcPrimary: SIMD4<Float> = pal.isLight ? SIMD4(0.0, 0.0, 0.0, 1.0) : SIMD4(1.0, 1.0, 1.0, 1.0)
            let hcSecondary: SIMD4<Float> = pal.isLight ? SIMD4(0.10, 0.11, 0.14, 1.0) : SIMD4(0.92, 0.94, 0.98, 1.0)
            let hcMuted: SIMD4<Float> = pal.isLight ? SIMD4(0.22, 0.24, 0.29, 1.0) : SIMD4(0.76, 0.79, 0.85, 1.0)
            return ColorPalette(
                isLight: pal.isLight,
                light: pal.light,
                canvasBg: pal.canvasBg,
                surface: reduceTransparency ? SIMD4(pal.surface.x, pal.surface.y, pal.surface.z, 1.0) : pal.surface,
                surfaceElevated: reduceTransparency ? SIMD4(pal.surfaceElevated.x, pal.surfaceElevated.y, pal.surfaceElevated.z, 1.0) : pal.surfaceElevated,
                surfaceSubtle: pal.surfaceSubtle,
                border: increaseContrast ? fallback.border : pal.border,
                borderStrong: increaseContrast ? fallback.borderStrong : pal.borderStrong,
                textPrimary: increaseContrast ? (Theme.contrastRatio(pal.textPrimary, pal.canvasBg) >= 7.0 ? pal.textPrimary : hcPrimary) : pal.textPrimary,
                textSecondary: increaseContrast ? (Theme.contrastRatio(pal.textSecondary, pal.canvasBg) >= 7.0 ? pal.textSecondary : hcSecondary) : pal.textSecondary,
                textMuted: increaseContrast ? (Theme.contrastRatio(pal.textMuted, pal.canvasBg) >= 7.0 ? pal.textMuted : hcMuted) : pal.textMuted,
                accent: pal.accent,
                accentSoft: pal.accentSoft,
                good: pal.good,
                warn: pal.warn,
                danger: pal.danger,
                glassTint: reduceTransparency ? SIMD4(pal.surface.x, pal.surface.y, pal.surface.z, 0.96) : pal.glassTint,
                glassBorder: increaseContrast ? fallback.borderStrong : pal.glassBorder
            )
        }

        return pal
    }

    // MARK: - Curated Built-In Presets

    /// All curated built-in theme presets in display order.
    public static let allPresets: [Theme] = [
        .apple,
        .graphite,
        .editorial,
        .midnightOLED,
        .highContrast,
        .irisPurple,
        .sakuraPink,
        .crimsonRed,
        .amberOrange,
        .solarGold,
        .emeraldGreen,
        .pacificTeal,
        .monochrome
    ]

    /// Default macOS 26 / iOS 26 calibrated Apple Liquid Glass theme.
    public static let apple = Theme(
        id: "apple",
        displayName: "Apple Glass",
        radiusScale: 1.0,
        glassStrength: 1.0
    )

    /// Ceramic monochrome Obsidian Dark / Opal Light theme (zero chromatic noise; crisp neutral accents).
    public static let monochrome = Theme(
        id: "monochrome",
        displayName: "Monochrome Ceramic",
        radiusScale: 0.85,
        glassStrength: 0.90,
        accentOverride: nil,
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.055, 0.056, 0.060, 1.0),
            surface:         SIMD4(0.102, 0.104, 0.110, 1.0),
            surfaceElevated: SIMD4(0.155, 0.157, 0.165, 1.0),
            surfaceSubtle:   SIMD4(0.080, 0.082, 0.088, 1.0),
            border:          SIMD4(1.0, 1.0, 1.0, 0.11),
            borderStrong:    SIMD4(1.0, 1.0, 1.0, 0.24),
            textPrimary:     SIMD4(0.955, 0.956, 0.962, 1.0),
            textSecondary:   SIMD4(0.680, 0.684, 0.700, 1.0),
            textMuted:       SIMD4(0.460, 0.465, 0.482, 1.0),
            accent:          SIMD4(0.935, 0.938, 0.948, 1.0),
            accentSoft:      SIMD4(0.935, 0.938, 0.948, 0.16),
            good:            SIMD4(0.24, 0.82, 0.54, 1.0),
            warn:            SIMD4(0.96, 0.72, 0.24, 1.0),
            danger:          SIMD4(0.95, 0.36, 0.40, 1.0),
            glassTint:       SIMD4(0.11, 0.112, 0.118, 0.56),
            glassBorder:     SIMD4(1.0, 1.0, 1.0, 0.15)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.958, 0.958, 0.962, 1.0),
            surface:         SIMD4(0.996, 0.996, 0.998, 1.0),
            surfaceElevated: SIMD4(1.000, 1.000, 1.000, 1.0),
            surfaceSubtle:   SIMD4(0.922, 0.923, 0.929, 1.0),
            border:          SIMD4(0.06, 0.06, 0.08, 0.11),
            borderStrong:    SIMD4(0.06, 0.06, 0.08, 0.24),
            textPrimary:     SIMD4(0.075, 0.076, 0.082, 1.0),
            textSecondary:   SIMD4(0.340, 0.343, 0.356, 1.0),
            textMuted:       SIMD4(0.515, 0.518, 0.532, 1.0),
            accent:          SIMD4(0.115, 0.117, 0.126, 1.0),
            accentSoft:      SIMD4(0.115, 0.117, 0.126, 0.12),
            good:            SIMD4(0.10, 0.62, 0.38, 1.0),
            warn:            SIMD4(0.82, 0.52, 0.08, 1.0),
            danger:          SIMD4(0.84, 0.22, 0.26, 1.0),
            glassTint:       SIMD4(0.975, 0.976, 0.980, 0.72),
            glassBorder:     SIMD4(0.06, 0.06, 0.08, 0.14)
        )
    )

    /// Crisp neutral slate pro-tool theme (Linear / Raycast / Xcode feel).
    public static let graphite = Theme(
        id: "graphite",
        displayName: "Graphite Pro",
        radiusScale: 0.72,
        glassStrength: 0.82,
        accentOverride: SIMD4(0.38, 0.56, 1.00, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.068, 0.072, 0.082, 1.0),
            surface:         SIMD4(0.105, 0.110, 0.124, 1.0),
            surfaceElevated: SIMD4(0.145, 0.152, 0.170, 1.0),
            surfaceSubtle:   SIMD4(0.088, 0.092, 0.104, 1.0),
            border:          SIMD4(1.0, 1.0, 1.0, 0.10),
            borderStrong:    SIMD4(1.0, 1.0, 1.0, 0.22),
            textPrimary:     SIMD4(0.955, 0.962, 0.980, 1.0),
            textSecondary:   SIMD4(0.680, 0.705, 0.755, 1.0),
            textMuted:       SIMD4(0.470, 0.495, 0.545, 1.0),
            accent:          SIMD4(0.38, 0.56, 1.00, 1.0),
            accentSoft:      SIMD4(0.38, 0.56, 1.00, 0.20),
            good:            SIMD4(0.22, 0.84, 0.55, 1.0),
            warn:            SIMD4(1.00, 0.73, 0.22, 1.0),
            danger:          SIMD4(0.98, 0.36, 0.42, 1.0),
            glassTint:       SIMD4(0.14, 0.15, 0.17, 0.52),
            glassBorder:     SIMD4(1.0, 1.0, 1.0, 0.16)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.965, 0.968, 0.975, 1.0),
            surface:         SIMD4(1.000, 1.000, 1.000, 1.0),
            surfaceElevated: SIMD4(0.988, 0.990, 0.994, 1.0),
            surfaceSubtle:   SIMD4(0.942, 0.946, 0.956, 1.0),
            border:          SIMD4(0.08, 0.10, 0.14, 0.10),
            borderStrong:    SIMD4(0.08, 0.10, 0.14, 0.22),
            textPrimary:     SIMD4(0.085, 0.095, 0.118, 1.0),
            textSecondary:   SIMD4(0.335, 0.360, 0.415, 1.0),
            textMuted:       SIMD4(0.500, 0.525, 0.575, 1.0),
            accent:          SIMD4(0.20, 0.44, 0.96, 1.0),
            accentSoft:      SIMD4(0.20, 0.44, 0.96, 0.14),
            good:            SIMD4(0.10, 0.64, 0.39, 1.0),
            warn:            SIMD4(0.84, 0.54, 0.06, 1.0),
            danger:          SIMD4(0.86, 0.22, 0.28, 1.0),
            glassTint:       SIMD4(0.97, 0.98, 0.99, 0.68),
            glassBorder:     SIMD4(0.08, 0.10, 0.14, 0.14)
        )
    )

    /// Warm paper & espresso editorial theme (Craft / iA Writer / reading apps).
    public static let editorial = Theme(
        id: "editorial",
        displayName: "Warm Paper",
        radiusScale: 0.90,
        glassStrength: 0.72,
        accentOverride: SIMD4(0.84, 0.42, 0.22, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.092, 0.085, 0.078, 1.0),
            surface:         SIMD4(0.132, 0.122, 0.112, 1.0),
            surfaceElevated: SIMD4(0.172, 0.160, 0.148, 1.0),
            surfaceSubtle:   SIMD4(0.112, 0.104, 0.096, 1.0),
            border:          SIMD4(0.96, 0.90, 0.82, 0.11),
            borderStrong:    SIMD4(0.96, 0.90, 0.82, 0.24),
            textPrimary:     SIMD4(0.960, 0.942, 0.915, 1.0),
            textSecondary:   SIMD4(0.745, 0.708, 0.662, 1.0),
            textMuted:       SIMD4(0.550, 0.515, 0.475, 1.0),
            accent:          SIMD4(0.92, 0.50, 0.28, 1.0),
            accentSoft:      SIMD4(0.92, 0.50, 0.28, 0.22),
            good:            SIMD4(0.32, 0.78, 0.52, 1.0),
            warn:            SIMD4(0.96, 0.72, 0.26, 1.0),
            danger:          SIMD4(0.92, 0.36, 0.34, 1.0),
            glassTint:       SIMD4(0.18, 0.16, 0.14, 0.56),
            glassBorder:     SIMD4(0.96, 0.90, 0.82, 0.16)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.976, 0.964, 0.942, 1.0),
            surface:         SIMD4(0.996, 0.990, 0.978, 1.0),
            surfaceElevated: SIMD4(1.000, 0.997, 0.990, 1.0),
            surfaceSubtle:   SIMD4(0.952, 0.936, 0.910, 1.0),
            border:          SIMD4(0.24, 0.19, 0.14, 0.11),
            borderStrong:    SIMD4(0.24, 0.19, 0.14, 0.24),
            textPrimary:     SIMD4(0.145, 0.122, 0.102, 1.0),
            textSecondary:   SIMD4(0.390, 0.345, 0.302, 1.0),
            textMuted:       SIMD4(0.555, 0.508, 0.460, 1.0),
            accent:          SIMD4(0.80, 0.38, 0.18, 1.0),
            accentSoft:      SIMD4(0.80, 0.38, 0.18, 0.15),
            good:            SIMD4(0.16, 0.58, 0.36, 1.0),
            warn:            SIMD4(0.82, 0.52, 0.08, 1.0),
            danger:          SIMD4(0.82, 0.24, 0.22, 1.0),
            glassTint:       SIMD4(0.99, 0.97, 0.94, 0.72),
            glassBorder:     SIMD4(0.24, 0.19, 0.14, 0.14)
        )
    )

    /// True `#000000` pure-black OLED canvas with electric sapphire accents (XDR / ProMotion showcase).
    public static let midnightOLED = Theme(
        id: "midnight_oled",
        displayName: "Midnight OLED",
        radiusScale: 1.05,
        glassStrength: 1.15,
        accentOverride: SIMD4(0.26, 0.64, 1.00, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.000, 0.000, 0.000, 1.0),
            surface:         SIMD4(0.055, 0.058, 0.070, 1.0),
            surfaceElevated: SIMD4(0.095, 0.102, 0.122, 1.0),
            surfaceSubtle:   SIMD4(0.032, 0.035, 0.044, 1.0),
            border:          SIMD4(0.82, 0.88, 1.0, 0.12),
            borderStrong:    SIMD4(0.82, 0.88, 1.0, 0.26),
            textPrimary:     SIMD4(0.980, 0.985, 1.000, 1.0),
            textSecondary:   SIMD4(0.680, 0.725, 0.810, 1.0),
            textMuted:       SIMD4(0.455, 0.495, 0.575, 1.0),
            accent:          SIMD4(0.26, 0.64, 1.00, 1.0),
            accentSoft:      SIMD4(0.26, 0.64, 1.00, 0.24),
            good:            SIMD4(0.18, 0.90, 0.60, 1.0),
            warn:            SIMD4(1.00, 0.76, 0.20, 1.0),
            danger:          SIMD4(1.00, 0.34, 0.44, 1.0),
            glassTint:       SIMD4(0.08, 0.09, 0.12, 0.48),
            glassBorder:     SIMD4(0.82, 0.88, 1.0, 0.18)
        )
    )

    /// Crisp WCAG AAA High-Contrast theme (>= 7:1 text contrast across primary, secondary & muted tokens).
    public static let highContrast = Theme(
        id: "high_contrast",
        displayName: "High Contrast",
        radiusScale: 0.85,
        glassStrength: 0.40,
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.000, 0.000, 0.000, 1.0),
            surface:         SIMD4(0.070, 0.074, 0.086, 1.0),
            surfaceElevated: SIMD4(0.115, 0.122, 0.140, 1.0),
            surfaceSubtle:   SIMD4(0.045, 0.048, 0.056, 1.0),
            border:          SIMD4(1.0, 1.0, 1.0, 0.42),
            borderStrong:    SIMD4(1.0, 1.0, 1.0, 0.78),
            textPrimary:     SIMD4(1.000, 1.000, 1.000, 1.0),
            textSecondary:   SIMD4(0.910, 0.925, 0.955, 1.0),
            textMuted:       SIMD4(0.780, 0.805, 0.850, 1.0),
            accent:          SIMD4(0.32, 0.68, 1.00, 1.0),
            accentSoft:      SIMD4(0.32, 0.68, 1.00, 0.28),
            good:            SIMD4(0.28, 0.92, 0.58, 1.0),
            warn:            SIMD4(1.00, 0.82, 0.24, 1.0),
            danger:          SIMD4(1.00, 0.44, 0.48, 1.0),
            glassTint:       SIMD4(0.08, 0.09, 0.10, 0.96),
            glassBorder:     SIMD4(1.0, 1.0, 1.0, 0.72)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(1.000, 1.000, 1.000, 1.0),
            surface:         SIMD4(0.975, 0.978, 0.985, 1.0),
            surfaceElevated: SIMD4(1.000, 1.000, 1.000, 1.0),
            surfaceSubtle:   SIMD4(0.945, 0.950, 0.962, 1.0),
            border:          SIMD4(0.0, 0.0, 0.0, 0.42),
            borderStrong:    SIMD4(0.0, 0.0, 0.0, 0.78),
            textPrimary:     SIMD4(0.000, 0.000, 0.000, 1.0),
            textSecondary:   SIMD4(0.110, 0.120, 0.145, 1.0),
            textMuted:       SIMD4(0.220, 0.238, 0.275, 1.0),
            accent:          SIMD4(0.00, 0.34, 0.82, 1.0),
            accentSoft:      SIMD4(0.00, 0.34, 0.82, 0.18),
            good:            SIMD4(0.00, 0.46, 0.24, 1.0),
            warn:            SIMD4(0.62, 0.36, 0.00, 1.0),
            danger:          SIMD4(0.72, 0.06, 0.12, 1.0),
            glassTint:       SIMD4(0.97, 0.98, 0.99, 0.96),
            glassBorder:     SIMD4(0.0, 0.0, 0.0, 0.72)
        )
    )

    // MARK: - macOS System Accent Inspired Themes

    /// macOS Purple accent theme — deep indigo-plum obsidian surfaces & airy lavender-mist light canvas.
    public static let irisPurple = Theme(
        id: "iris_purple",
        displayName: "Iris Purple",
        radiusScale: 1.0,
        glassStrength: 1.04,
        accentOverride: SIMD4(0.58, 0.26, 0.88, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.064, 0.056, 0.088, 1.0),
            surface:         SIMD4(0.104, 0.092, 0.140, 1.0),
            surfaceElevated: SIMD4(0.148, 0.130, 0.198, 1.0),
            surfaceSubtle:   SIMD4(0.084, 0.074, 0.114, 1.0),
            border:          SIMD4(0.86, 0.78, 1.0, 0.12),
            borderStrong:    SIMD4(0.86, 0.78, 1.0, 0.26),
            textPrimary:     SIMD4(0.968, 0.955, 0.992, 1.0),
            textSecondary:   SIMD4(0.735, 0.695, 0.815, 1.0),
            textMuted:       SIMD4(0.530, 0.490, 0.610, 1.0),
            accent:          SIMD4(0.58, 0.26, 0.88, 1.0),
            accentSoft:      SIMD4(0.58, 0.26, 0.88, 0.24),
            good:            SIMD4(0.24, 0.84, 0.58, 1.0),
            warn:            SIMD4(1.00, 0.75, 0.24, 1.0),
            danger:          SIMD4(0.98, 0.36, 0.46, 1.0),
            glassTint:       SIMD4(0.15, 0.12, 0.22, 0.54),
            glassBorder:     SIMD4(0.86, 0.78, 1.0, 0.18)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.966, 0.958, 0.988, 1.0),
            surface:         SIMD4(0.996, 0.992, 1.000, 1.0),
            surfaceElevated: SIMD4(1.000, 0.998, 1.000, 1.0),
            surfaceSubtle:   SIMD4(0.938, 0.924, 0.972, 1.0),
            border:          SIMD4(0.24, 0.14, 0.38, 0.11),
            borderStrong:    SIMD4(0.24, 0.14, 0.38, 0.24),
            textPrimary:     SIMD4(0.125, 0.095, 0.175, 1.0),
            textSecondary:   SIMD4(0.365, 0.320, 0.445, 1.0),
            textMuted:       SIMD4(0.530, 0.485, 0.605, 1.0),
            accent:          SIMD4(0.54, 0.22, 0.76, 1.0),
            accentSoft:      SIMD4(0.54, 0.22, 0.76, 0.15),
            good:            SIMD4(0.12, 0.62, 0.38, 1.0),
            warn:            SIMD4(0.82, 0.52, 0.06, 1.0),
            danger:          SIMD4(0.84, 0.20, 0.30, 1.0),
            glassTint:       SIMD4(0.98, 0.96, 1.00, 0.72),
            glassBorder:     SIMD4(0.24, 0.14, 0.38, 0.15)
        )
    )

    /// macOS Pink accent theme — velvety rose-obsidian dark canvas & blush-porcelain light canvas.
    public static let sakuraPink = Theme(
        id: "sakura_pink",
        displayName: "Sakura Pink",
        radiusScale: 1.04,
        glassStrength: 1.04,
        accentOverride: SIMD4(0.84, 0.16, 0.42, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.082, 0.056, 0.072, 1.0),
            surface:         SIMD4(0.128, 0.092, 0.114, 1.0),
            surfaceElevated: SIMD4(0.176, 0.128, 0.156, 1.0),
            surfaceSubtle:   SIMD4(0.104, 0.074, 0.092, 1.0),
            border:          SIMD4(1.0, 0.80, 0.88, 0.12),
            borderStrong:    SIMD4(1.0, 0.80, 0.88, 0.26),
            textPrimary:     SIMD4(0.990, 0.956, 0.972, 1.0),
            textSecondary:   SIMD4(0.800, 0.700, 0.745, 1.0),
            textMuted:       SIMD4(0.595, 0.495, 0.540, 1.0),
            accent:          SIMD4(0.84, 0.16, 0.42, 1.0),
            accentSoft:      SIMD4(0.84, 0.16, 0.42, 0.24),
            good:            SIMD4(0.24, 0.84, 0.58, 1.0),
            warn:            SIMD4(1.00, 0.74, 0.24, 1.0),
            danger:          SIMD4(0.98, 0.32, 0.38, 1.0),
            glassTint:       SIMD4(0.20, 0.12, 0.16, 0.54),
            glassBorder:     SIMD4(1.0, 0.80, 0.88, 0.18)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.988, 0.958, 0.970, 1.0),
            surface:         SIMD4(1.000, 0.992, 0.996, 1.0),
            surfaceElevated: SIMD4(1.000, 0.998, 1.000, 1.0),
            surfaceSubtle:   SIMD4(0.966, 0.928, 0.944, 1.0),
            border:          SIMD4(0.38, 0.12, 0.22, 0.11),
            borderStrong:    SIMD4(0.38, 0.12, 0.22, 0.24),
            textPrimary:     SIMD4(0.165, 0.090, 0.120, 1.0),
            textSecondary:   SIMD4(0.435, 0.315, 0.365, 1.0),
            textMuted:       SIMD4(0.595, 0.480, 0.525, 1.0),
            accent:          SIMD4(0.80, 0.14, 0.38, 1.0),
            accentSoft:      SIMD4(0.80, 0.14, 0.38, 0.15),
            good:            SIMD4(0.12, 0.62, 0.38, 1.0),
            warn:            SIMD4(0.82, 0.52, 0.06, 1.0),
            danger:          SIMD4(0.82, 0.16, 0.22, 1.0),
            glassTint:       SIMD4(1.00, 0.96, 0.98, 0.72),
            glassBorder:     SIMD4(0.38, 0.12, 0.22, 0.15)
        )
    )

    /// macOS Red accent theme — warm ruby-charcoal dark canvas & alabaster-rose light canvas.
    public static let crimsonRed = Theme(
        id: "crimson_red",
        displayName: "Crimson Red",
        radiusScale: 0.92,
        glassStrength: 0.96,
        accentOverride: SIMD4(0.85, 0.18, 0.18, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.082, 0.058, 0.060, 1.0),
            surface:         SIMD4(0.126, 0.094, 0.096, 1.0),
            surfaceElevated: SIMD4(0.172, 0.130, 0.132, 1.0),
            surfaceSubtle:   SIMD4(0.102, 0.075, 0.077, 1.0),
            border:          SIMD4(1.0, 0.84, 0.82, 0.12),
            borderStrong:    SIMD4(1.0, 0.84, 0.82, 0.25),
            textPrimary:     SIMD4(0.988, 0.958, 0.955, 1.0),
            textSecondary:   SIMD4(0.790, 0.705, 0.700, 1.0),
            textMuted:       SIMD4(0.580, 0.500, 0.495, 1.0),
            accent:          SIMD4(0.85, 0.18, 0.18, 1.0),
            accentSoft:      SIMD4(0.85, 0.18, 0.18, 0.24),
            good:            SIMD4(0.24, 0.84, 0.55, 1.0),
            warn:            SIMD4(1.00, 0.74, 0.24, 1.0),
            danger:          SIMD4(1.00, 0.34, 0.34, 1.0),
            glassTint:       SIMD4(0.19, 0.12, 0.12, 0.54),
            glassBorder:     SIMD4(1.0, 0.84, 0.82, 0.18)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.986, 0.960, 0.958, 1.0),
            surface:         SIMD4(1.000, 0.993, 0.992, 1.0),
            surfaceElevated: SIMD4(1.000, 0.998, 0.998, 1.0),
            surfaceSubtle:   SIMD4(0.964, 0.930, 0.928, 1.0),
            border:          SIMD4(0.36, 0.12, 0.12, 0.11),
            borderStrong:    SIMD4(0.36, 0.12, 0.12, 0.24),
            textPrimary:     SIMD4(0.165, 0.092, 0.092, 1.0),
            textSecondary:   SIMD4(0.430, 0.320, 0.318, 1.0),
            textMuted:       SIMD4(0.590, 0.485, 0.480, 1.0),
            accent:          SIMD4(0.78, 0.12, 0.14, 1.0),
            accentSoft:      SIMD4(0.78, 0.12, 0.14, 0.15),
            good:            SIMD4(0.12, 0.60, 0.36, 1.0),
            warn:            SIMD4(0.82, 0.52, 0.06, 1.0),
            danger:          SIMD4(0.78, 0.12, 0.14, 1.0),
            glassTint:       SIMD4(1.00, 0.96, 0.96, 0.72),
            glassBorder:     SIMD4(0.36, 0.12, 0.12, 0.15)
        )
    )

    /// macOS Orange accent theme — smoked bronze-espresso dark canvas & sunlit ivory-apricot light canvas.
    public static let amberOrange = Theme(
        id: "amber_orange",
        displayName: "Amber Orange",
        radiusScale: 0.96,
        glassStrength: 0.96,
        accentOverride: SIMD4(0.98, 0.58, 0.12, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.082, 0.066, 0.052, 1.0),
            surface:         SIMD4(0.126, 0.104, 0.084, 1.0),
            surfaceElevated: SIMD4(0.172, 0.142, 0.114, 1.0),
            surfaceSubtle:   SIMD4(0.102, 0.084, 0.068, 1.0),
            border:          SIMD4(1.0, 0.88, 0.74, 0.12),
            borderStrong:    SIMD4(1.0, 0.88, 0.74, 0.25),
            textPrimary:     SIMD4(0.988, 0.962, 0.930, 1.0),
            textSecondary:   SIMD4(0.790, 0.730, 0.660, 1.0),
            textMuted:       SIMD4(0.585, 0.525, 0.460, 1.0),
            accent:          SIMD4(0.98, 0.58, 0.12, 1.0),
            accentSoft:      SIMD4(0.98, 0.58, 0.12, 0.24),
            good:            SIMD4(0.28, 0.84, 0.54, 1.0),
            warn:            SIMD4(1.00, 0.76, 0.22, 1.0),
            danger:          SIMD4(0.96, 0.36, 0.34, 1.0),
            glassTint:       SIMD4(0.19, 0.15, 0.11, 0.54),
            glassBorder:     SIMD4(1.0, 0.88, 0.74, 0.18)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.988, 0.968, 0.942, 1.0),
            surface:         SIMD4(1.000, 0.994, 0.986, 1.0),
            surfaceElevated: SIMD4(1.000, 0.998, 0.994, 1.0),
            surfaceSubtle:   SIMD4(0.964, 0.936, 0.902, 1.0),
            border:          SIMD4(0.36, 0.20, 0.06, 0.11),
            borderStrong:    SIMD4(0.36, 0.20, 0.06, 0.24),
            textPrimary:     SIMD4(0.165, 0.112, 0.070, 1.0),
            textSecondary:   SIMD4(0.430, 0.345, 0.275, 1.0),
            textMuted:       SIMD4(0.590, 0.510, 0.440, 1.0),
            accent:          SIMD4(0.76, 0.30, 0.02, 1.0),
            accentSoft:      SIMD4(0.76, 0.30, 0.02, 0.15),
            good:            SIMD4(0.12, 0.60, 0.36, 1.0),
            warn:            SIMD4(0.78, 0.48, 0.02, 1.0),
            danger:          SIMD4(0.82, 0.20, 0.18, 1.0),
            glassTint:       SIMD4(1.00, 0.97, 0.94, 0.72),
            glassBorder:     SIMD4(0.36, 0.20, 0.06, 0.15)
        )
    )

    /// macOS Yellow accent theme — deep obsidian-ochre dark canvas & warm champagne-cream light canvas.
    public static let solarGold = Theme(
        id: "solar_gold",
        displayName: "Solar Gold",
        radiusScale: 0.98,
        glassStrength: 0.94,
        accentOverride: SIMD4(0.98, 0.82, 0.14, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.076, 0.070, 0.050, 1.0),
            surface:         SIMD4(0.118, 0.110, 0.082, 1.0),
            surfaceElevated: SIMD4(0.162, 0.150, 0.112, 1.0),
            surfaceSubtle:   SIMD4(0.096, 0.088, 0.064, 1.0),
            border:          SIMD4(1.0, 0.94, 0.70, 0.12),
            borderStrong:    SIMD4(1.0, 0.94, 0.70, 0.26),
            textPrimary:     SIMD4(0.988, 0.978, 0.930, 1.0),
            textSecondary:   SIMD4(0.785, 0.755, 0.655, 1.0),
            textMuted:       SIMD4(0.580, 0.550, 0.455, 1.0),
            accent:          SIMD4(0.98, 0.82, 0.14, 1.0),
            accentSoft:      SIMD4(0.98, 0.82, 0.14, 0.24),
            good:            SIMD4(0.28, 0.84, 0.54, 1.0),
            warn:            SIMD4(1.00, 0.82, 0.18, 1.0),
            danger:          SIMD4(0.96, 0.38, 0.36, 1.0),
            glassTint:       SIMD4(0.17, 0.15, 0.10, 0.54),
            glassBorder:     SIMD4(1.0, 0.94, 0.70, 0.18)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.988, 0.978, 0.938, 1.0),
            surface:         SIMD4(1.000, 0.996, 0.984, 1.0),
            surfaceElevated: SIMD4(1.000, 0.999, 0.992, 1.0),
            surfaceSubtle:   SIMD4(0.962, 0.946, 0.896, 1.0),
            border:          SIMD4(0.32, 0.26, 0.04, 0.12),
            borderStrong:    SIMD4(0.32, 0.26, 0.04, 0.26),
            textPrimary:     SIMD4(0.150, 0.128, 0.062, 1.0),
            textSecondary:   SIMD4(0.410, 0.365, 0.250, 1.0),
            textMuted:       SIMD4(0.575, 0.525, 0.415, 1.0),
            accent:          SIMD4(0.92, 0.72, 0.08, 1.0),
            accentSoft:      SIMD4(0.92, 0.72, 0.08, 0.18),
            good:            SIMD4(0.12, 0.60, 0.36, 1.0),
            warn:            SIMD4(0.76, 0.52, 0.02, 1.0),
            danger:          SIMD4(0.82, 0.20, 0.18, 1.0),
            glassTint:       SIMD4(1.00, 0.98, 0.92, 0.72),
            glassBorder:     SIMD4(0.32, 0.26, 0.04, 0.15)
        )
    )

    /// macOS Green accent theme — deep pine-slate dark canvas & crisp sage-alabaster light canvas.
    public static let emeraldGreen = Theme(
        id: "emerald_green",
        displayName: "Emerald Green",
        radiusScale: 0.96,
        glassStrength: 1.0,
        accentOverride: SIMD4(0.22, 0.84, 0.44, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.052, 0.078, 0.066, 1.0),
            surface:         SIMD4(0.086, 0.124, 0.106, 1.0),
            surfaceElevated: SIMD4(0.120, 0.170, 0.146, 1.0),
            surfaceSubtle:   SIMD4(0.068, 0.100, 0.085, 1.0),
            border:          SIMD4(0.76, 1.0, 0.86, 0.12),
            borderStrong:    SIMD4(0.76, 1.0, 0.86, 0.25),
            textPrimary:     SIMD4(0.945, 0.990, 0.965, 1.0),
            textSecondary:   SIMD4(0.680, 0.785, 0.730, 1.0),
            textMuted:       SIMD4(0.475, 0.580, 0.525, 1.0),
            accent:          SIMD4(0.22, 0.84, 0.44, 1.0),
            accentSoft:      SIMD4(0.22, 0.84, 0.44, 0.22),
            good:            SIMD4(0.22, 0.86, 0.48, 1.0),
            warn:            SIMD4(1.00, 0.76, 0.22, 1.0),
            danger:          SIMD4(0.98, 0.36, 0.40, 1.0),
            glassTint:       SIMD4(0.10, 0.18, 0.14, 0.54),
            glassBorder:     SIMD4(0.76, 1.0, 0.86, 0.18)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.946, 0.980, 0.960, 1.0),
            surface:         SIMD4(0.990, 1.000, 0.994, 1.0),
            surfaceElevated: SIMD4(0.996, 1.000, 0.998, 1.0),
            surfaceSubtle:   SIMD4(0.914, 0.958, 0.932, 1.0),
            border:          SIMD4(0.08, 0.28, 0.16, 0.11),
            borderStrong:    SIMD4(0.08, 0.28, 0.16, 0.24),
            textPrimary:     SIMD4(0.082, 0.155, 0.112, 1.0),
            textSecondary:   SIMD4(0.290, 0.415, 0.345, 1.0),
            textMuted:       SIMD4(0.455, 0.575, 0.505, 1.0),
            accent:          SIMD4(0.09, 0.49, 0.22, 1.0),
            accentSoft:      SIMD4(0.09, 0.49, 0.22, 0.15),
            good:            SIMD4(0.09, 0.52, 0.24, 1.0),
            warn:            SIMD4(0.82, 0.52, 0.06, 1.0),
            danger:          SIMD4(0.82, 0.20, 0.24, 1.0),
            glassTint:       SIMD4(0.94, 0.99, 0.96, 0.72),
            glassBorder:     SIMD4(0.08, 0.28, 0.16, 0.15)
        )
    )

    /// macOS Teal accent theme — abyssal ocean-slate dark canvas & cool glacier-mist light canvas.
    public static let pacificTeal = Theme(
        id: "pacific_teal",
        displayName: "Pacific Teal",
        radiusScale: 1.0,
        glassStrength: 1.08,
        accentOverride: SIMD4(0.22, 0.80, 0.88, 1.0),
        darkPalette: ColorPalette(
            isLight: false, light: 0,
            canvasBg:        SIMD4(0.048, 0.072, 0.084, 1.0),
            surface:         SIMD4(0.082, 0.116, 0.136, 1.0),
            surfaceElevated: SIMD4(0.116, 0.162, 0.188, 1.0),
            surfaceSubtle:   SIMD4(0.064, 0.094, 0.110, 1.0),
            border:          SIMD4(0.74, 0.96, 1.0, 0.12),
            borderStrong:    SIMD4(0.74, 0.96, 1.0, 0.26),
            textPrimary:     SIMD4(0.945, 0.988, 0.995, 1.0),
            textSecondary:   SIMD4(0.675, 0.780, 0.820, 1.0),
            textMuted:       SIMD4(0.470, 0.575, 0.615, 1.0),
            accent:          SIMD4(0.22, 0.80, 0.88, 1.0),
            accentSoft:      SIMD4(0.22, 0.80, 0.88, 0.24),
            good:            SIMD4(0.22, 0.86, 0.58, 1.0),
            warn:            SIMD4(1.00, 0.76, 0.22, 1.0),
            danger:          SIMD4(0.98, 0.36, 0.42, 1.0),
            glassTint:       SIMD4(0.10, 0.17, 0.20, 0.54),
            glassBorder:     SIMD4(0.74, 0.96, 1.0, 0.18)
        ),
        lightPalette: ColorPalette(
            isLight: true, light: 1,
            canvasBg:        SIMD4(0.944, 0.978, 0.986, 1.0),
            surface:         SIMD4(0.990, 0.998, 1.000, 1.0),
            surfaceElevated: SIMD4(0.996, 1.000, 1.000, 1.0),
            surfaceSubtle:   SIMD4(0.910, 0.954, 0.968, 1.0),
            border:          SIMD4(0.06, 0.24, 0.32, 0.11),
            borderStrong:    SIMD4(0.06, 0.24, 0.32, 0.24),
            textPrimary:     SIMD4(0.075, 0.145, 0.178, 1.0),
            textSecondary:   SIMD4(0.280, 0.400, 0.455, 1.0),
            textMuted:       SIMD4(0.445, 0.560, 0.615, 1.0),
            accent:          SIMD4(0.02, 0.46, 0.58, 1.0),
            accentSoft:      SIMD4(0.02, 0.46, 0.58, 0.15),
            good:            SIMD4(0.10, 0.60, 0.38, 1.0),
            warn:            SIMD4(0.82, 0.52, 0.06, 1.0),
            danger:          SIMD4(0.84, 0.20, 0.26, 1.0),
            glassTint:       SIMD4(0.94, 0.99, 1.00, 0.72),
            glassBorder:     SIMD4(0.06, 0.24, 0.32, 0.15)
        )
    )
}
