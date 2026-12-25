import Foundation
import simd

/// Björn Ottosson's OKLab perceptual color space conversion & interpolation (pure `ZeroKitCore`).
/// Eliminates muddy sRGB midpoints in ambient crossfades, aurora gradients, and interactive hover shifts.
public enum ZeroKitOKLab {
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

/// Composable, pure-`ZeroKitCore` design token theme (`shadcn/ui` CSS-variables equivalent for Native Metal).
///
/// Set `ctx.theme = .graphite` (or `.editorial`, `.midnightOLED`, `.highContrast`, or your own custom
/// `ZeroKitTheme`) to restyle every copied blueprint and primitive consistently across Dark & Light Mode,
/// live macOS/iOS System Accent, Increase Contrast, and Reduce Transparency — without modifying shader code.
public struct ZeroKitTheme: Sendable, Equatable {
    public let id: String
    public let displayName: String
    /// Multiplier applied to nominal corner radii (`1.0` = Apple standard, `0.65` = crisp pro, `0.0` = sharp).
    public let radiusScale: Float
    /// Nominal Liquid Glass optical strength (`1.0` = standard Apple Liquid Glass, `0.5` = subtle frosted).
    public let glassStrength: Float
    /// Optional fixed brand accent color (`nil` = inherit live macOS/iOS System Accent automatically).
    public let accentOverride: SIMD4<Float>?
    /// Optional custom dark/light base palettes (`nil` = use calibrated `ZeroKitPalette.resolved(...)`).
    public let darkPalette: ZeroKitPalette?
    public let lightPalette: ZeroKitPalette?

    public init(
        id: String,
        displayName: String,
        radiusScale: Float = 1.0,
        glassStrength: Float = 1.0,
        accentOverride: SIMD4<Float>? = nil,
        darkPalette: ZeroKitPalette? = nil,
        lightPalette: ZeroKitPalette? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.radiusScale = radiusScale.isFinite ? max(0, min(2.5, radiusScale)) : 1.0
        self.glassStrength = glassStrength.isFinite ? max(0, min(2.0, glassStrength)) : 1.0
        self.accentOverride = accentOverride
        self.darkPalette = darkPalette
        self.lightPalette = lightPalette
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

    /// Selects pure white or deep ink foreground text to maximize WCAG contrast on `background`.
    public static func accessibleForeground(on background: SIMD4<Float>) -> SIMD4<Float> {
        let white = SIMD4<Float>(1, 1, 1, 1)
        let ink = SIMD4<Float>(0.04, 0.05, 0.07, 1)
        return contrastRatio(white, background) >= contrastRatio(ink, background) ? white : ink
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

    /// Resolves the concrete `ZeroKitPalette` for the current appearance & accessibility flags.
    public func resolvePalette(
        isLight: Bool,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) -> ZeroKitPalette {
        var pal: ZeroKitPalette
        if isLight, let customLight = lightPalette {
            pal = customLight
        } else if !isLight, let customDark = darkPalette {
            pal = customDark
        } else {
            pal = ZeroKitPalette.resolved(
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
            // Preserve crisp WCAG contrast guarantees even on custom themes when OS accessibility flags are on.
            let fallback = ZeroKitPalette.resolved(
                isLight: isLight,
                reduceTransparency: reduceTransparency,
                increaseContrast: increaseContrast
            )
            let hcPrimary: SIMD4<Float> = isLight ? SIMD4(0.0, 0.0, 0.0, 1.0) : SIMD4(1.0, 1.0, 1.0, 1.0)
            let hcSecondary: SIMD4<Float> = isLight ? SIMD4(0.10, 0.11, 0.14, 1.0) : SIMD4(0.92, 0.94, 0.98, 1.0)
            let hcMuted: SIMD4<Float> = isLight ? SIMD4(0.22, 0.24, 0.29, 1.0) : SIMD4(0.76, 0.79, 0.85, 1.0)
            return ZeroKitPalette(
                isLight: pal.isLight,
                light: pal.light,
                canvasBg: pal.canvasBg,
                surface: reduceTransparency ? SIMD4(pal.surface.x, pal.surface.y, pal.surface.z, 1.0) : pal.surface,
                surfaceElevated: reduceTransparency ? SIMD4(pal.surfaceElevated.x, pal.surfaceElevated.y, pal.surfaceElevated.z, 1.0) : pal.surfaceElevated,
                surfaceSubtle: pal.surfaceSubtle,
                border: increaseContrast ? fallback.border : pal.border,
                borderStrong: increaseContrast ? fallback.borderStrong : pal.borderStrong,
                textPrimary: increaseContrast ? (ZeroKitTheme.contrastRatio(pal.textPrimary, pal.canvasBg) >= 7.0 ? pal.textPrimary : hcPrimary) : pal.textPrimary,
                textSecondary: increaseContrast ? (ZeroKitTheme.contrastRatio(pal.textSecondary, pal.canvasBg) >= 7.0 ? pal.textSecondary : hcSecondary) : pal.textSecondary,
                textMuted: increaseContrast ? (ZeroKitTheme.contrastRatio(pal.textMuted, pal.canvasBg) >= 7.0 ? pal.textMuted : hcMuted) : pal.textMuted,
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
    public static let allPresets: [ZeroKitTheme] = [
        .apple,
        .graphite,
        .editorial,
        .midnightOLED,
        .highContrast
    ]

    /// Default macOS 26 / iOS 26 calibrated Apple Liquid Glass theme.
    public static let apple = ZeroKitTheme(
        id: "apple",
        displayName: "Apple Glass",
        radiusScale: 1.0,
        glassStrength: 1.0
    )

    /// Crisp neutral slate pro-tool theme (Linear / Raycast / Xcode feel).
    public static let graphite = ZeroKitTheme(
        id: "graphite",
        displayName: "Graphite Pro",
        radiusScale: 0.72,
        glassStrength: 0.82,
        accentOverride: SIMD4(0.38, 0.56, 1.00, 1.0),
        darkPalette: ZeroKitPalette(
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
        lightPalette: ZeroKitPalette(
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
    public static let editorial = ZeroKitTheme(
        id: "editorial",
        displayName: "Warm Paper",
        radiusScale: 0.90,
        glassStrength: 0.72,
        accentOverride: SIMD4(0.84, 0.42, 0.22, 1.0),
        darkPalette: ZeroKitPalette(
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
        lightPalette: ZeroKitPalette(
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
    public static let midnightOLED = ZeroKitTheme(
        id: "midnight_oled",
        displayName: "Midnight OLED",
        radiusScale: 1.05,
        glassStrength: 1.15,
        accentOverride: SIMD4(0.26, 0.64, 1.00, 1.0),
        darkPalette: ZeroKitPalette(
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
    public static let highContrast = ZeroKitTheme(
        id: "high_contrast",
        displayName: "High Contrast",
        radiusScale: 0.85,
        glassStrength: 0.40,
        darkPalette: ZeroKitPalette(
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
        lightPalette: ZeroKitPalette(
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
}
