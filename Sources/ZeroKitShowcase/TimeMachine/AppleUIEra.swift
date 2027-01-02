import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
#if os(macOS)
import AppKit
import ZeroKitMac
#endif
import simd

/// Selects the platform-authentic 40-year Apple UI timeline:
/// - `.macOS`: **1984 System 1 → 1997 Mac OS 8 → 2001 OS X Aqua → 2009 OS X Snow Leopard → 2014 OS X Yosemite → 2026 Liquid Glass**
/// - `.iOS`:   **1984 System 1 → 2001 OS X Aqua → 2007 iPhone OS 1 → 2012 iOS 6 → 2014 iOS 7 → 2026 Liquid Glass**
public enum AppleUIEraTimeline: Float, Sendable {
    case iOS = 0.0
    case macOS = 1.0

    public static var platformDefault: AppleUIEraTimeline {
        #if os(macOS)
        return .macOS
        #else
        return .iOS
        #endif
    }
}

/// 40 Years of Apple UI Design — continuous GPU-interpolable 6-era model (`0.0 ... 5.0`).
/// Exact bit-for-bit identity with calibrated 2026 Liquid Glass at `eraProgress == 5.0`.
public enum AppleUIEra: Int, CaseIterable, Sendable {
    case era0 = 0 // 1984 System 1 (both)
    case era1 = 1 // 1997 Mac OS 8 Platinum (macOS) / 2001 OS X Aqua (iOS)
    case era2 = 2 // 2001 OS X Aqua (macOS) / 2007 iPhone OS 1 (iOS)
    case era3 = 3 // 2009 OS X Snow Leopard (macOS) / 2012 iOS 6 (iOS)
    case era4 = 4 // 2014 OS X Yosemite (macOS) / 2014 iOS 7 (iOS)
    case era5 = 5 // 2026 Liquid Glass (both)

    public static let maxProgress: Float = 5.0
    public static let identityThreshold: Float = 4.999

    public var progress: Float { Float(rawValue) }

    public func yearLabel(for timeline: AppleUIEraTimeline = .platformDefault) -> String {
        switch (timeline, self) {
        case (_, .era0): return "1984"
        case (.macOS, .era1): return "1997"
        case (.iOS, .era1): return "2001"
        case (.macOS, .era2): return "2001"
        case (.iOS, .era2): return "2007"
        case (.macOS, .era3): return "2009"
        case (.iOS, .era3): return "2012"
        case (_, .era4): return "2014"
        case (_, .era5): return "2026"
        }
    }

    public func shortName(for timeline: AppleUIEraTimeline = .platformDefault) -> String {
        switch (timeline, self) {
        case (_, .era0): return "System 1"
        case (.macOS, .era1): return "Mac OS 8"
        case (.iOS, .era1): return "OS X Aqua"
        case (.macOS, .era2): return "OS X Aqua"
        case (.iOS, .era2): return "iPhone OS 1"
        case (.macOS, .era3): return "Snow Leopard"
        case (.iOS, .era3): return "iOS 6"
        case (.macOS, .era4): return "Yosemite"
        case (.iOS, .era4): return "iOS 7"
        case (_, .era5): return "Liquid Glass"
        }
    }

    public func fullLabel(for timeline: AppleUIEraTimeline = .platformDefault) -> String {
        "\(yearLabel(for: timeline)) · \(shortName(for: timeline))"
    }

    public var yearLabel: String { yearLabel(for: .platformDefault) }
    public var shortName: String { shortName(for: .platformDefault) }
    public var fullLabel: String { fullLabel(for: .platformDefault) }

    public static func nearest(to progress: Float) -> AppleUIEra {
        guard progress.isFinite else { return .era5 }
        let clamped = max(0.0, min(maxProgress, progress))
        let idx = max(0, min(5, Int(clamped.rounded())))
        return AppleUIEra(rawValue: idx) ?? .era5
    }

    /// Magnetic detent snap for interactive era scrubbers: locks cleanly onto the closest era stop
    /// when within `snapThreshold` (default 10% of an era interval) while keeping the transition
    /// out of the detent 100% continuous with zero discontinuity.
    @inline(__always)
    public static func snappedProgress(_ raw: Float, snapThreshold: Float = 0.10) -> Float {
        let clamped = max(0.0, min(maxProgress, raw))
        if clamped >= maxProgress { return maxProgress }
        let base = floorf(clamped)
        let f = clamped - base
        let t = max(0.0, min(0.45, snapThreshold))
        if f <= t { return base }
        if f >= 1.0 - t { return min(maxProgress, base + 1.0) }
        return base + (f - t) / (1.0 - 2.0 * t)
    }

    public static func parseCLI(_ raw: String, timeline: AppleUIEraTimeline = .platformDefault) -> Float? {
        switch raw.lowercased() {
        case "1984", "system1", "classic", "mac128": return 0.0
        case "1997", "os8", "macos8", "platinum": return 1.0
        case "2001", "aqua", "osx", "cheetah": return timeline == .macOS ? 2.0 : 1.0
        case "2009", "snowleopard", "snow-leopard", "snow_leopard", "10.6", "2007", "leopard", "iphoneos", "iphoneos1", "mavericks": return timeline == .macOS ? 3.0 : 2.0
        case "2012", "ios6", "skeuo", "skeuomorphic": return 3.0
        case "2014", "yosemite", "ios7", "flat": return 4.0
        case "2026", "2027", "glass", "liquid", "liquidglass": return 5.0
        default:
            if let v = Float(raw) { return max(0, min(maxProgress, v)) }
            return nil
        }
    }

    /// Smooth piecewise weights `(w0, w1, w2, w3, w4, w5)` summing to `1.0`.
    @inline(__always)
    public static func weights(for progress: Float) -> (w0: Float, w1: Float, w2: Float, w3: Float, w4: Float, w5: Float) {
        let p = max(0.0, min(5.0, progress))
        if p >= identityThreshold { return (0, 0, 0, 0, 0, 1) }
        @inline(__always)
        func smooth(_ x: Float) -> Float {
            let t = max(0, min(1, x))
            return t * t * (3.0 - 2.0 * t)
        }
        if p <= 1.0 {
            let t = smooth(p)
            return (1.0 - t, t, 0, 0, 0, 0)
        } else if p <= 2.0 {
            let t = smooth(p - 1.0)
            return (0, 1.0 - t, t, 0, 0, 0)
        } else if p <= 3.0 {
            let t = smooth(p - 2.0)
            return (0, 0, 1.0 - t, t, 0, 0)
        } else if p <= 4.0 {
            let t = smooth(p - 3.0)
            return (0, 0, 0, 1.0 - t, t, 0)
        } else {
            let t = smooth(p - 4.0)
            return (0, 0, 0, 0, 1.0 - t, t)
        }
    }

    /// Convenience named weights mapped by timeline (`w84, w97, w01, w07, w12, w14, w26`).
    @inline(__always)
    public static func semanticWeights(
        for progress: Float,
        timeline: AppleUIEraTimeline = .platformDefault
    ) -> (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float) {
        let w = weights(for: progress)
        if timeline == .macOS {
            return (w84: w.w0, w97: w.w1, w01: w.w2, w07: w.w3, w12: 0, w14: w.w4, w26: w.w5)
        } else {
            return (w84: w.w0, w97: 0, w01: w.w1, w07: w.w2, w12: w.w3, w14: w.w4, w26: w.w5)
        }
    }

    @inline(__always)
    private static func mix4(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
        a + (b - a) * t
    }

    @inline(__always)
    private static func blend6(
        _ c0: SIMD4<Float>,
        _ c1: SIMD4<Float>,
        _ c2: SIMD4<Float>,
        _ c3: SIMD4<Float>,
        _ c4: SIMD4<Float>,
        _ c5: SIMD4<Float>,
        w: (w0: Float, w1: Float, w2: Float, w3: Float, w4: Float, w5: Float)
    ) -> SIMD4<Float> {
        c0 * w.w0 + c1 * w.w1 + c2 * w.w2 + c3 * w.w3 + c4 * w.w4 + c5 * w.w5
    }

    /// Smoothly morphs corner radii across 40 years of Apple design language.
    /// Exact identity when `eraProgress >= identityThreshold`.
    public static func morphRadius(
        _ radiusPt: Float,
        rectPt: CGRect,
        eraProgress: Float,
        timeline: AppleUIEraTimeline = .platformDefault
    ) -> Float {
        guard eraProgress < identityThreshold, radiusPt > 0.25 else { return radiusPt }
        let sw = semanticWeights(for: eraProgress, timeline: timeline)
        let minSide = Float(min(rectPt.width, rectPt.height))
        let maxSide = Float(max(rectPt.width, rectPt.height))
        let isTinyDot = maxSide <= 12 && abs(maxSide - minSide) <= 2
        // Any square-ish element with full radius (slider knobs, utility circles, traffic lights, badges)
        // stays truly circular in 2001/2007/2012/2014/2026 and becomes authentic square (0pt/2pt) in 1984/1997!
        let isCircle = abs(maxSide - minSide) <= 2.5 && radiusPt >= minSide * 0.46
        let isPill = radiusPt >= minSide * 0.40

        let r84: Float = isTinyDot ? min(radiusPt, 2.0) : 0.0
        let r97: Float = isTinyDot ? min(radiusPt, 3.0) : min(radiusPt, 2.0)
        let r01: Float = isCircle ? (minSide * 0.5) : (isPill ? (minSide * 0.5) : min(radiusPt, timeline == .macOS ? 5.5 : 11.0))
        let r07: Float = isCircle ? (minSide * 0.5) : (timeline == .macOS ? min(radiusPt, 4.0) : (isTinyDot ? radiusPt : min(radiusPt, 8.0)))
        let r12: Float = isCircle ? (minSide * 0.5) : (isTinyDot ? radiusPt : (isPill ? min(radiusPt, 9.0) : min(radiusPt, 10.0)))
        let r14: Float = isCircle ? (minSide * 0.5) : (timeline == .macOS ? min(radiusPt, 5.0) : (isPill ? radiusPt : min(radiusPt, max(9.0, radiusPt * 0.82))))
        let r26: Float = radiusPt
        return r84 * sw.w84 + r97 * sw.w97 + r01 * sw.w01 + r07 * sw.w07 + r12 * sw.w12 + r14 * sw.w14 + r26 * sw.w26
    }

    /// Morphs arbitrary fill colors cleanly across eras (exact identity at `eraProgress >= identityThreshold`).
    public static func morphFill(
        _ color: SIMD4<Float>,
        eraProgress: Float,
        isLightMode: Bool,
        timeline: AppleUIEraTimeline = .platformDefault,
        rectPt: CGRect? = nil
    ) -> SIMD4<Float> {
        guard eraProgress < identityThreshold else { return color }
        let sw = semanticWeights(for: eraProgress, timeline: timeline)
        var out = color
        let chroma = max(color.x, max(color.y, color.z)) - min(color.x, min(color.y, color.z))
        let lum = color.x * 0.2126 + color.y * 0.7152 + color.z * 0.0722

        // Primary-pill detector: only genuine dark-ink primary buttons/controls (`width <= 280, height <= 68`
        // and `lum < 0.105` from `UIPrimitives.button(.primary)` or Light Mode dark buttons) should invert to
        // black/charcoal/Aqua-blue/Leopard-sapphire/Yosemite-blue. Large panels, book pages, and cards must NEVER
        // be misclassified as primary buttons even when directional shading nudges luminance below 0.105!
        let isSmallControl = rectPt.map { $0.width <= 280 && $0.height <= 68 } ?? true
        let isThinBar = rectPt.map { min($0.width, $0.height) <= 10 } ?? false
        let isDarkThinBar = isThinBar && chroma < 0.12 && lum < 0.25 && color.w > 0.45
        let isInvertedPrimaryPill = isSmallControl && (chroma < 0.12 && color.w > 0.88 && lum < 0.22)

        // 1997 Mac OS 8 Platinum: Always crisp Platinum cool gray + depressed charcoal active pills + lavender-indigo accents!
        if sw.w97 > 0.001 {
            let target97: SIMD4<Float>
            if chroma > 0.22 && color.w > 0.55 && lum < 0.72 {
                target97 = SIMD4<Float>(0.36, 0.36, 0.76, color.w)
            } else if isInvertedPrimaryPill {
                target97 = SIMD4<Float>(0.36, 0.36, 0.40, color.w)
            } else if color.w >= 0.25 && color.w <= 0.68 && lum < 0.15 {
                target97 = color
            } else if color.w > 0.72 {
                target97 = SIMD4<Float>(0.915, 0.915, 0.922, max(color.w, 0.98))
            } else {
                target97 = SIMD4<Float>(0.80, 0.80, 0.82, color.w)
            }
            out = mix4(out, target97, sw.w97)
        }

        // 2001 OS X Aqua: Always authentic classic bright Aqua pinstripes + Cobalt Blue primary pills!
        if sw.w01 > 0.001 {
            if isInvertedPrimaryPill {
                out = mix4(out, SIMD4<Float>(0.08, 0.44, 0.92, color.w), sw.w01)
            } else if chroma < 0.12 && color.w > 0.72 {
                let aquaNeutral = SIMD4<Float>(0.975, 0.980, 0.992, max(color.w, 0.95))
                out = mix4(out, aquaNeutral, sw.w01 * 0.88)
            }
        }

        // 2009 OS X Snow Leopard (Brighter Unified Satin Silver + Luminous Sapphire Aqua) / 2007 iPhone OS 1 (Steel Blue)
        if sw.w07 > 0.001 {
            if isInvertedPrimaryPill {
                let target07 = (timeline == .macOS)
                    ? SIMD4<Float>(0.141, 0.471, 0.910, color.w) // Snow Leopard luminous Sapphire Aqua active pill!
                    : SIMD4<Float>(0.22, 0.36, 0.56, color.w) // iPhone OS 1 glossy steel-blue active button!
                out = mix4(out, target07, sw.w07)
            } else if chroma < 0.12 && color.w > 0.72 {
                let neutral07 = (timeline == .macOS)
                    ? SIMD4<Float>(0.985, 0.988, 0.992, max(color.w, 0.98))
                    : SIMD4<Float>(0.97, 0.975, 0.985, max(color.w, 0.96))
                out = mix4(out, neutral07, sw.w07 * 0.88)
            }
        }

        // 2012 iOS 6: Glossy sapphire primary pills + warm linen cards
        if sw.w12 > 0.001 {
            if isLightMode && chroma < 0.10 && lum < 0.22 && color.w > 0.82 {
                out = mix4(out, SIMD4<Float>(0.14, 0.44, 0.86, color.w), sw.w12)
            } else if chroma < 0.12 && color.w > 0.72 {
                let ios6Card = isLightMode
                    ? SIMD4<Float>(0.985, 0.985, 0.98, max(color.w, 0.96))
                    : SIMD4<Float>(0.16, 0.175, 0.205, max(color.w, 0.96))
                out = mix4(out, ios6Card, sw.w12 * 0.72)
            }
        }

        // 2014 OS X Yosemite: crisp Light Mode chrome & cards OR authentic NSAppearanceNameVibrantDark surfaces!
        if sw.w14 > 0.001 && timeline == .macOS {
            if isInvertedPrimaryPill {
                out = mix4(out, SIMD4<Float>(0.0, 0.478, 1.0, color.w), sw.w14)
            } else if isLightMode {
                if chroma < 0.12 && color.w > 0.72 {
                    let yosCard = SIMD4<Float>(0.975, 0.975, 0.980, max(color.w, 0.96))
                    out = mix4(out, yosCard, sw.w14 * 0.90)
                } else if chroma < 0.12 && color.w > 0.18 && lum < 0.25 {
                    out = mix4(out, SIMD4<Float>(0.92, 0.925, 0.94, max(color.w, 0.82)), sw.w14 * 0.85)
                }
            } else {
                // Dark Mode Yosemite (NSAppearanceNameVibrantDark): unify neutral dark panels without darkening bright thumbs/icons!
                if chroma < 0.12 && color.w > 0.72 && lum < 0.35 {
                    let yosDarkCard = SIMD4<Float>(0.188, 0.192, 0.204, max(color.w, 0.96))
                    out = mix4(out, yosDarkCard, sw.w14 * 0.65)
                }
            }
        }

        // 1984 System 1: Stark 1-bit paper & ink!
        // Only invert genuinely saturated medium/dark accent fills (`lum < 0.72`, which carry white ink);
        // light pastel cards & sticky notes (`lum >= 0.72`, which carry black ink) stay crisp white paper!
        if sw.w84 > 0.001 {
            let target84: SIMD4<Float>
            if chroma > 0.22 && color.w > 0.55 && lum < 0.72 {
                target84 = SIMD4<Float>(0.0, 0.0, 0.0, color.w)
            } else if color.w >= 0.25 && color.w <= 0.68 && lum < 0.15 {
                target84 = SIMD4<Float>(0.0, 0.0, 0.0, 0.86)
            } else if color.w < 0.20 {
                target84 = SIMD4<Float>(0.0, 0.0, 0.0, color.w * 0.85)
            } else if isInvertedPrimaryPill || isDarkThinBar {
                target84 = SIMD4<Float>(0.0, 0.0, 0.0, color.w)
            } else {
                target84 = SIMD4<Float>(1.0, 1.0, 1.0, max(color.w, 0.98))
            }
            out = mix4(out, target84, sw.w84)
        }
        return out
    }

    /// Ensures text & SF symbols remain razor-sharp across all 6 eras.
    public static func morphGlyph(
        color: SIMD4<Float>,
        vibrancy: GlyphVibrancy,
        eraProgress: Float,
        isLightMode: Bool,
        timeline: AppleUIEraTimeline = .platformDefault
    ) -> (color: SIMD4<Float>, vibrancy: GlyphVibrancy) {
        guard eraProgress < identityThreshold else { return (color, vibrancy) }
        let sw = semanticWeights(for: eraProgress, timeline: timeline)

        var outColor = color
        var outVib = vibrancy
        let forceLightChrome = max(sw.w84, max(sw.w97, max(sw.w01, sw.w07)))
        if vibrancy != .none && eraProgress < 4.55 {
            outVib = .none
            let isSecondary = (color.x < 0.65)
            let darkInk = isSecondary ? SIMD4<Float>(0.24, 0.26, 0.30, 0.92) : SIMD4<Float>(0.06, 0.07, 0.09, 0.96)
            let lightInk = isSecondary ? SIMD4<Float>(0.80, 0.83, 0.88, 0.90) : SIMD4<Float>(0.97, 0.98, 1.0, 0.98)
            let eraInk = isLightMode ? darkInk : lightInk
            outColor = mix4(eraInk, SIMD4<Float>(0, 0, 0, isSecondary ? 0.82 : 1.0), forceLightChrome)
        }

        if sw.w84 > 0.001 {
            let chroma = max(outColor.x, max(outColor.y, outColor.z)) - min(outColor.x, min(outColor.y, outColor.z))
            let lum = outColor.x * 0.2126 + outColor.y * 0.7152 + outColor.z * 0.0722
            let target84: SIMD4<Float>
            if lum > 0.88 && chroma < 0.10 {
                target84 = SIMD4<Float>(1.0, 1.0, 1.0, outColor.w)
            } else if chroma > 0.22 {
                target84 = SIMD4<Float>(0.0, 0.0, 0.0, outColor.w)
            } else {
                target84 = SIMD4<Float>(0.0, 0.0, 0.0, max(0.65, outColor.w))
            }
            outColor = mix4(outColor, target84, sw.w84)
        }
        return (outColor, outVib)
    }

    /// Resolves a smoothly blended `ColorPalette` for `eraProgress` and `timeline`.
    /// Exact identity with `ColorPalette.resolved(...)` when `eraProgress >= identityThreshold`.
    public static func palette(
        isLight: Bool,
        eraProgress: Float,
        timeline: AppleUIEraTimeline = .platformDefault,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) -> ColorPalette {
        let p26 = ColorPalette.resolved(
            isLight: isLight,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        guard eraProgress < identityThreshold else { return p26 }
        let w = weights(for: eraProgress)

        // 1984 System 1 (Always crisp Macintosh 128K paper + pure black ink)
        let p84 = ColorPalette(
            isLight: true,
            light: 1.0,
            canvasBg: SIMD4<Float>(0.90, 0.90, 0.89, 1.0),
            surface: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
            surfaceElevated: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
            surfaceSubtle: SIMD4<Float>(0.0, 0.0, 0.0, 0.08),
            border: SIMD4<Float>(0.0, 0.0, 0.0, 0.92),
            borderStrong: SIMD4<Float>(0.0, 0.0, 0.0, 1.0),
            textPrimary: SIMD4<Float>(0.0, 0.0, 0.0, 1.0),
            textSecondary: SIMD4<Float>(0.0, 0.0, 0.0, 0.78),
            textMuted: SIMD4<Float>(0.0, 0.0, 0.0, 0.56),
            accent: SIMD4<Float>(0.0, 0.0, 0.0, 1.0),
            accentSoft: SIMD4<Float>(0.0, 0.0, 0.0, 0.14),
            good: SIMD4<Float>(0.0, 0.0, 0.0, 1.0),
            warn: SIMD4<Float>(0.0, 0.0, 0.0, 1.0),
            danger: SIMD4<Float>(0.0, 0.0, 0.0, 1.0),
            glassTint: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
            glassBorder: SIMD4<Float>(0.0, 0.0, 0.0, 1.0)
        )

        // 1997 Mac OS 8 Platinum (Iconic #DDDDDD chiseled gray + #6666CC Lavender-Indigo highlight)
        let p97 = ColorPalette(
            isLight: true,
            light: 1.0,
            canvasBg: SIMD4<Float>(0.867, 0.867, 0.867, 1.0),
            surface: SIMD4<Float>(0.867, 0.867, 0.867, 1.0),
            surfaceElevated: SIMD4<Float>(0.910, 0.910, 0.910, 1.0),
            surfaceSubtle: SIMD4<Float>(0.0, 0.0, 0.0, 0.08),
            border: SIMD4<Float>(0.45, 0.45, 0.45, 0.85),
            borderStrong: SIMD4<Float>(0.15, 0.15, 0.15, 1.0),
            textPrimary: SIMD4<Float>(0.0, 0.0, 0.0, 0.98),
            textSecondary: SIMD4<Float>(0.18, 0.18, 0.20, 0.88),
            textMuted: SIMD4<Float>(0.34, 0.34, 0.36, 0.72),
            accent: SIMD4<Float>(0.36, 0.36, 0.78, 1.0),
            accentSoft: SIMD4<Float>(0.40, 0.40, 0.82, 0.22),
            good: SIMD4<Float>(0.12, 0.52, 0.18, 1.0),
            warn: SIMD4<Float>(0.80, 0.46, 0.05, 1.0),
            danger: SIMD4<Float>(0.76, 0.12, 0.12, 1.0),
            glassTint: SIMD4<Float>(0.867, 0.867, 0.867, 1.0),
            glassBorder: SIMD4<Float>(0.20, 0.20, 0.20, 1.0)
        )

        // 2001 Mac OS X Aqua (Always authentic bright Cheetah white pinstripes + lickable Cobalt Aqua blue!)
        let p01 = ColorPalette(
            isLight: true,
            light: 1.0,
            canvasBg: SIMD4<Float>(0.935, 0.945, 0.962, 1.0),
            surface: SIMD4<Float>(0.985, 0.990, 1.0, 1.0),
            surfaceElevated: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
            surfaceSubtle: SIMD4<Float>(0.10, 0.30, 0.65, 0.08),
            border: SIMD4<Float>(0.42, 0.48, 0.56, 0.42),
            borderStrong: SIMD4<Float>(0.30, 0.38, 0.50, 0.65),
            textPrimary: SIMD4<Float>(0.05, 0.07, 0.11, 0.96),
            textSecondary: timeline == .macOS ? SIMD4<Float>(0.20, 0.25, 0.33, 0.82) : SIMD4<Float>(0.18, 0.22, 0.30, 0.96),
            textMuted: timeline == .macOS ? SIMD4<Float>(0.35, 0.40, 0.48, 0.62) : SIMD4<Float>(0.24, 0.29, 0.37, 0.96),
            accent: SIMD4<Float>(0.08, 0.47, 0.96, 1.0),
            accentSoft: SIMD4<Float>(0.08, 0.47, 0.96, 0.18),
            good: SIMD4<Float>(0.12, 0.68, 0.24, 1.0),
            warn: SIMD4<Float>(0.95, 0.58, 0.05, 1.0),
            danger: SIMD4<Float>(0.90, 0.16, 0.16, 1.0),
            glassTint: SIMD4<Float>(0.88, 0.92, 0.98, 0.82),
            glassBorder: SIMD4<Float>(0.48, 0.56, 0.68, 0.75)
        )

        // 2012 iOS 6 (Woven slate linen, rich steel-blue chrome, classic sapphire & glossy highlights)
        let p12 = ColorPalette(
            isLight: isLight,
            light: isLight ? 1.0 : 0.0,
            canvasBg: isLight ? SIMD4<Float>(0.795, 0.825, 0.865, 1.0) : SIMD4<Float>(0.135, 0.148, 0.175, 1.0),
            surface: isLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.155, 0.170, 0.200, 1.0),
            surfaceElevated: isLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : SIMD4<Float>(0.195, 0.215, 0.252, 1.0),
            surfaceSubtle: isLight ? SIMD4<Float>(0.15, 0.24, 0.38, 0.09) : SIMD4<Float>(1.0, 1.0, 1.0, 0.10),
            border: isLight ? SIMD4<Float>(0.64, 0.68, 0.73, 0.88) : SIMD4<Float>(0.05, 0.06, 0.08, 0.82),
            borderStrong: isLight ? SIMD4<Float>(0.34, 0.40, 0.49, 0.82) : SIMD4<Float>(0.80, 0.86, 0.96, 0.28),
            textPrimary: isLight ? SIMD4<Float>(0.07, 0.09, 0.13, 0.98) : SIMD4<Float>(0.96, 0.97, 0.99, 0.97),
            textSecondary: isLight ? SIMD4<Float>(0.22, 0.27, 0.35, 0.96) : SIMD4<Float>(0.76, 0.80, 0.88, 0.95),
            textMuted: isLight ? SIMD4<Float>(0.25, 0.29, 0.37, 0.96) : SIMD4<Float>(0.68, 0.72, 0.80, 0.94),
            accent: isLight ? SIMD4<Float>(0.14, 0.44, 0.88, 1.0) : SIMD4<Float>(0.24, 0.62, 1.0, 1.0),
            accentSoft: SIMD4<Float>(0.16, 0.48, 0.92, 0.20),
            good: SIMD4<Float>(0.24, 0.72, 0.26, 1.0),
            warn: SIMD4<Float>(0.92, 0.54, 0.06, 1.0),
            danger: SIMD4<Float>(0.84, 0.18, 0.20, 1.0),
            glassTint: isLight ? SIMD4<Float>(0.76, 0.81, 0.87, 0.92) : SIMD4<Float>(0.16, 0.18, 0.22, 0.94),
            glassBorder: isLight ? SIMD4<Float>(0.34, 0.40, 0.50, 0.80) : SIMD4<Float>(0.75, 0.82, 0.92, 0.32)
        )

        // 2014 OS X Yosemite / iOS 7 (Ultra-clean flat hairline frosted surfaces, vivid #007AFF blue)
        // Supports BOTH authentic Yosemite Light Mode AND Yosemite Dark Mode / NSAppearanceNameVibrantDark!
        let yosLight = isLight
        let isMac = (timeline == .macOS)
        let p14 = ColorPalette(
            isLight: yosLight,
            light: yosLight ? 1.0 : 0.0,
            canvasBg: isMac
                ? (yosLight ? SIMD4<Float>(0.925, 0.925, 0.925, 1.0) : SIMD4<Float>(0.145, 0.148, 0.156, 1.0))
                : (yosLight ? SIMD4<Float>(0.937, 0.937, 0.957, 1.0) : SIMD4<Float>(0.055, 0.055, 0.067, 1.0)),
            surface: yosLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : (isMac ? SIMD4<Float>(0.192, 0.196, 0.208, 1.0) : SIMD4<Float>(0.110, 0.110, 0.118, 1.0)),
            surfaceElevated: yosLight ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0) : (isMac ? SIMD4<Float>(0.235, 0.238, 0.252, 1.0) : SIMD4<Float>(0.155, 0.155, 0.165, 1.0)),
            surfaceSubtle: yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.045) : SIMD4<Float>(1.0, 1.0, 1.0, isMac ? 0.075 : 0.07),
            border: isMac
                ? (yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.14) : SIMD4<Float>(1.0, 1.0, 1.0, 0.14))
                : (yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.18) : SIMD4<Float>(1.0, 1.0, 1.0, 0.16)),
            borderStrong: isMac
                ? (yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.22) : SIMD4<Float>(1.0, 1.0, 1.0, 0.22))
                : (yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.24) : SIMD4<Float>(1.0, 1.0, 1.0, 0.24)),
            textPrimary: isMac
                ? (yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.92) : SIMD4<Float>(0.97, 0.97, 0.99, 0.95))
                : (yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.96) : SIMD4<Float>(0.97, 0.97, 0.99, 0.96)),
            textSecondary: yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.64) : SIMD4<Float>(0.92, 0.93, 0.98, isMac ? 0.76 : 0.74),
            textMuted: yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, isMac ? 0.52 : 0.68) : SIMD4<Float>(0.92, 0.93, 0.98, isMac ? 0.62 : 0.74),
            accent: isMac
                ? (!yosLight ? SIMD4<Float>(0.24, 0.64, 1.0, 1.0) : SIMD4<Float>(0.0, 0.478, 1.0, 1.0))
                : (!yosLight ? SIMD4<Float>(0.16, 0.60, 1.0, 1.0) : SIMD4<Float>(0.0, 0.412, 0.886, 1.0)),
            accentSoft: isMac
                ? SIMD4<Float>(0.0, 0.478, 1.0, !yosLight ? 0.22 : 0.14)
                : SIMD4<Float>(0.0, 0.478, 1.0, !yosLight ? 0.22 : 0.14),
            good: SIMD4<Float>(0.298, 0.851, 0.392, 1.0),
            warn: SIMD4<Float>(1.0, 0.584, 0.0, 1.0),
            danger: SIMD4<Float>(1.0, 0.231, 0.188, 1.0),
            glassTint: isMac
                ? (yosLight ? SIMD4<Float>(0.96, 0.96, 0.97, 0.74) : SIMD4<Float>(0.130, 0.136, 0.152, 0.68))
                : (yosLight ? SIMD4<Float>(0.969, 0.969, 0.969, 0.82) : SIMD4<Float>(0.11, 0.11, 0.12, 0.84)),
            glassBorder: isMac
                ? (yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.16) : SIMD4<Float>(1.0, 1.0, 1.0, 0.18))
                : (yosLight ? SIMD4<Float>(0.0, 0.0, 0.0, 0.18) : SIMD4<Float>(1.0, 1.0, 1.0, 0.18))
        )

        // 2009 OS X Snow Leopard (Clean bright #EDEDED canvas, crisp #FFFFFF surfaces, luminous Sapphire Aqua #2478E8)
        // / 2007 iPhone OS 1 (Classic steel-blue glossy chrome + pinstripe slate #C5CCD4 + crisp white grouped cards)
        let p07 = ColorPalette(
            isLight: true,
            light: 1.0,
            canvasBg: timeline == .macOS ? SIMD4<Float>(0.929, 0.929, 0.929, 1.0) : SIMD4<Float>(0.773, 0.800, 0.831, 1.0),
            surface: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
            surfaceElevated: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
            surfaceSubtle: timeline == .macOS ? SIMD4<Float>(0.0, 0.0, 0.0, 0.045) : SIMD4<Float>(0.0, 0.0, 0.0, 0.065),
            border: timeline == .macOS ? SIMD4<Float>(0.573, 0.580, 0.604, 0.68) : SIMD4<Float>(0.663, 0.686, 0.710, 0.92),
            borderStrong: timeline == .macOS ? SIMD4<Float>(0.447, 0.455, 0.482, 0.85) : SIMD4<Float>(0.44, 0.48, 0.54, 0.85),
            textPrimary: timeline == .macOS ? SIMD4<Float>(0.06, 0.06, 0.08, 0.96) : SIMD4<Float>(0.0, 0.0, 0.0, 0.98),
            textSecondary: timeline == .macOS ? SIMD4<Float>(0.24, 0.24, 0.27, 0.85) : SIMD4<Float>(0.22, 0.26, 0.34, 0.96),
            textMuted: timeline == .macOS ? SIMD4<Float>(0.42, 0.42, 0.45, 0.66) : SIMD4<Float>(0.25, 0.29, 0.37, 0.96),
            accent: timeline == .macOS ? SIMD4<Float>(0.141, 0.471, 0.910, 1.0) : SIMD4<Float>(0.15, 0.46, 0.88, 1.0),
            accentSoft: timeline == .macOS ? SIMD4<Float>(0.141, 0.471, 0.910, 0.16) : SIMD4<Float>(0.15, 0.46, 0.88, 0.18),
            good: SIMD4<Float>(0.16, 0.65, 0.24, 1.0),
            warn: SIMD4<Float>(0.92, 0.56, 0.05, 1.0),
            danger: SIMD4<Float>(0.84, 0.15, 0.15, 1.0),
            glassTint: timeline == .macOS ? SIMD4<Float>(0.839, 0.843, 0.855, 0.96) : SIMD4<Float>(0.46, 0.55, 0.67, 0.98),
            glassBorder: timeline == .macOS ? SIMD4<Float>(0.455, 0.463, 0.494, 0.82) : SIMD4<Float>(0.24, 0.29, 0.36, 0.90)
        )

        let p1 = (timeline == .macOS) ? p97 : p01
        let p2 = (timeline == .macOS) ? p01 : p07
        let p3 = (timeline == .macOS) ? p07 : p12

        let lightVal = p84.light * w.w0 + p1.light * w.w1 + p2.light * w.w2 + p3.light * w.w3 + p14.light * w.w4 + p26.light * w.w5
        let isLightNow = lightVal > 0.5
        // When scrubbing across a light-to-dark era boundary on macOS (Snow Leopard 3.0 -> Yosemite Dark 4.0 at 3.5),
        // linear RGB blending of dark and light ink collapses to low-contrast mid-gray. Preserve crisp text
        // polarity by normalizing ink weights across the eras matching the winning polarity!
        let inkW: (w0: Float, w1: Float, w2: Float, w3: Float, w4: Float, w5: Float) = {
            guard lightVal > 0.02 && lightVal < 0.98 else { return w }
            let m0: Float = (p84.isLight == isLightNow) ? w.w0 : 0
            let m1: Float = (p1.isLight == isLightNow) ? w.w1 : 0
            let m2: Float = (p2.isLight == isLightNow) ? w.w2 : 0
            let m3: Float = (p3.isLight == isLightNow) ? w.w3 : 0
            let m4: Float = (p14.isLight == isLightNow) ? w.w4 : 0
            let m5: Float = (p26.isLight == isLightNow) ? w.w5 : 0
            let sum = m0 + m1 + m2 + m3 + m4 + m5
            guard sum > 0.001 else { return w }
            return (m0 / sum, m1 / sum, m2 / sum, m3 / sum, m4 / sum, m5 / sum)
        }()
        return ColorPalette(
            isLight: isLightNow,
            light: lightVal,
            canvasBg: blend6(p84.canvasBg, p1.canvasBg, p2.canvasBg, p3.canvasBg, p14.canvasBg, p26.canvasBg, w: w),
            surface: blend6(p84.surface, p1.surface, p2.surface, p3.surface, p14.surface, p26.surface, w: w),
            surfaceElevated: blend6(p84.surfaceElevated, p1.surfaceElevated, p2.surfaceElevated, p3.surfaceElevated, p14.surfaceElevated, p26.surfaceElevated, w: w),
            surfaceSubtle: blend6(p84.surfaceSubtle, p1.surfaceSubtle, p2.surfaceSubtle, p3.surfaceSubtle, p14.surfaceSubtle, p26.surfaceSubtle, w: w),
            border: blend6(p84.border, p1.border, p2.border, p3.border, p14.border, p26.border, w: w),
            borderStrong: blend6(p84.borderStrong, p1.borderStrong, p2.borderStrong, p3.borderStrong, p14.borderStrong, p26.borderStrong, w: w),
            textPrimary: blend6(p84.textPrimary, p1.textPrimary, p2.textPrimary, p3.textPrimary, p14.textPrimary, p26.textPrimary, w: inkW),
            textSecondary: blend6(p84.textSecondary, p1.textSecondary, p2.textSecondary, p3.textSecondary, p14.textSecondary, p26.textSecondary, w: inkW),
            textMuted: blend6(p84.textMuted, p1.textMuted, p2.textMuted, p3.textMuted, p14.textMuted, p26.textMuted, w: inkW),
            accent: blend6(p84.accent, p1.accent, p2.accent, p3.accent, p14.accent, p26.accent, w: w),
            accentSoft: blend6(p84.accentSoft, p1.accentSoft, p2.accentSoft, p3.accentSoft, p14.accentSoft, p26.accentSoft, w: w),
            good: blend6(p84.good, p1.good, p2.good, p3.good, p14.good, p26.good, w: w),
            warn: blend6(p84.warn, p1.warn, p2.warn, p3.warn, p14.warn, p26.warn, w: w),
            danger: blend6(p84.danger, p1.danger, p2.danger, p3.danger, p14.danger, p26.danger, w: w),
            glassTint: blend6(p84.glassTint, p1.glassTint, p2.glassTint, p3.glassTint, p14.glassTint, p26.glassTint, w: w),
            glassBorder: blend6(p84.glassBorder, p1.glassBorder, p2.glassBorder, p3.glassBorder, p14.glassBorder, p26.glassBorder, w: w)
        )
    }
}

/// Smooth cinematic 120 Hz auto-sweep controller across 40 years of Apple UI history (`2026 -> 1984 -> 2026`).
public struct AppleUIEraTour: Sendable {
    public var isRunning: Bool = false
    public var phase: Float = 0

    private static let stops: [(dwell: Float, travel: Float, era: Float)] = [
        (0.45, 0.75, 4.0),
        (0.60, 0.75, 3.0),
        (0.60, 0.75, 2.0),
        (0.60, 0.75, 1.0),
        (0.65, 0.80, 0.0),
        (0.85, 1.50, 5.0)
    ]

    public init() {}

    public mutating func toggle(currentEra: Float) {
        if isRunning {
            isRunning = false
        } else {
            isRunning = true
            phase = (currentEra < 0.5) ? 6.7 : 0
        }
    }

    public mutating func step(dt: Float, eraProgress: inout Float) -> Bool {
        guard isRunning else { return false }
        let total = Self.stops.reduce(Float(0)) { $0 + $1.dwell + $1.travel }
        phase = (phase + dt).truncatingRemainder(dividingBy: total)
        var t = phase
        var prevEra: Float = AppleUIEra.maxProgress
        for s in Self.stops {
            if t < s.dwell {
                eraProgress = prevEra
                return true
            }
            t -= s.dwell
            if t < s.travel {
                let u = max(0, min(1, t / s.travel))
                let smooth = u * u * (3 - 2 * u)
                eraProgress = prevEra + (s.era - prevEra) * smooth
                return true
            }
            t -= s.travel
            prevEra = s.era
        }
        eraProgress = AppleUIEra.maxProgress
        return true
    }
}

// MARK: - Purist Post-Emit Time Machine (Zero Hooks in ZeroKitCore!)

private enum AppleEraStateStorageKey {}
private enum ShowcasePreFinishRegisteredGenKey {}

private struct EraExcludedSpans {
    var uiRanges: [[Range<Int>]] = Array(repeating: [], count: RenderLayer.allCases.count)
    var quadRanges: [[Range<Int>]] = Array(repeating: [], count: RenderLayer.allCases.count)
    var glyphRanges: [[[Range<Int>]]] = Array(repeating: [], count: RenderLayer.allCases.count)
    var vlRanges: [[[Range<Int>]]] = Array(repeating: [], count: RenderLayer.allCases.count)
    var vdRanges: [[[Range<Int>]]] = Array(repeating: [], count: RenderLayer.allCases.count)

    mutating func recordExclusion(
        start: (ui: [Int], quads: [Int], glyphs: [[Int]], vl: [[Int]], vd: [[Int]]),
        end: (ui: [Int], quads: [Int], glyphs: [[Int]], vl: [[Int]], vd: [[Int]])
    ) {
        let layerCount = min(uiRanges.count, min(start.ui.count, end.ui.count))
        for l in 0..<layerCount {
            if end.ui[l] > start.ui[l] {
                uiRanges[l].append(start.ui[l]..<end.ui[l])
            }
            if end.quads[l] > start.quads[l] {
                quadRanges[l].append(start.quads[l]..<end.quads[l])
            }
            let gPages = end.glyphs[l].count
            while glyphRanges[l].count < gPages { glyphRanges[l].append([]) }
            for p in 0..<gPages {
                let s = p < start.glyphs[l].count ? start.glyphs[l][p] : 0
                if end.glyphs[l][p] > s { glyphRanges[l][p].append(s..<end.glyphs[l][p]) }
            }
            let vlPages = end.vl[l].count
            while vlRanges[l].count < vlPages { vlRanges[l].append([]) }
            for p in 0..<vlPages {
                let s = p < start.vl[l].count ? start.vl[l][p] : 0
                if end.vl[l][p] > s { vlRanges[l][p].append(s..<end.vl[l][p]) }
            }
            let vdPages = end.vd[l].count
            while vdRanges[l].count < vdPages { vdRanges[l].append([]) }
            for p in 0..<vdPages {
                let s = p < start.vd[l].count ? start.vd[l][p] : 0
                if end.vd[l][p] > s { vdRanges[l][p].append(s..<end.vd[l][p]) }
            }
        }
    }

    static func contains(_ index: Int, in ranges: [Range<Int>]) -> Bool {
        for r in ranges where r.contains(index) { return true }
        return false
    }
}

private final class AppleEraFrameState {
    var frameGeneration: UInt64
    var eraProgress: Float
    var timeline: AppleUIEraTimeline
    var suspendDepth: Int = 0
    var excluded = EraExcludedSpans()
    var postEmitApplied: Bool = false
    var lockModernOuterBackdrop: Bool = false

    init(frameGeneration: UInt64, eraProgress: Float, timeline: AppleUIEraTimeline) {
        self.frameGeneration = frameGeneration
        self.eraProgress = eraProgress
        self.timeline = timeline
    }

    var isHistorical: Bool {
        eraProgress < AppleUIEra.identityThreshold
    }
}

internal extension RenderContext {
    private var currentEraState: AppleEraFrameState? {
        frameStorage[ObjectIdentifier(AppleEraStateStorageKey.self)] as? AppleEraFrameState
    }

    private func getOrCreateEraState(eraProgress: Float, timeline: AppleUIEraTimeline) -> AppleEraFrameState {
        if let existing = currentEraState {
            existing.eraProgress = eraProgress
            existing.timeline = timeline
            return existing
        }
        let fresh = AppleEraFrameState(frameGeneration: frameGeneration, eraProgress: eraProgress, timeline: timeline)
        frameStorage[ObjectIdentifier(AppleEraStateStorageKey.self)] = fresh
        return fresh
    }

    func ensureShowcasePreFinishRegistered() {
        if frameStorage[ObjectIdentifier(ShowcasePreFinishRegisteredGenKey.self)] != nil {
            return
        }
        frameStorage[ObjectIdentifier(ShowcasePreFinishRegisteredGenKey.self)] = true
        registerPostEmitHook { ctx in
            ctx.applyShowcasePostEmitPass()
        }
    }

    private func applyShowcasePostEmitPass() {
        let state = currentEraState
        let eraProg = state?.eraProgress ?? AppleUIEra.maxProgress
        let timeline = state?.timeline ?? .platformDefault
        let isHistorical = eraProg < AppleUIEra.identityThreshold
        let retro: Float = isHistorical ? (AppleUIEra.maxProgress - eraProg) : 0.0
        let eraAux = SIMD4<Float>(retro, timeline.rawValue, eraProg, 0.0)
        let s3d = self.stage3D
        let hasStage3D = s3d.amount > 0.0001
        var eraCardParam = SIMD4<Float>(eraProg, timeline.rawValue, 0, 0)
        let eraCardParamBytes = withUnsafeBytes(of: &eraCardParam) { Array($0) }

        // 1. Purist post-emit Time Machine geometry morph (zero hooks in ZeroKitCore!)
        if isHistorical, let state, !state.postEmitApplied {
            state.postEmitApplied = true
            let scale = max(1.0, self.scale)
            let invScale = 1.0 / scale
            let isLight = self.hostIsLightMode
            let w84 = AppleUIEra.weights(for: eraProg).w0
            let sw = AppleUIEra.semanticWeights(for: eraProg, timeline: timeline)
            let excluded = state.excluded

            mutatePendingGeometry { layerUI, layerQuads, layerGlyphs, layerVL, layerVD, layerHasOrderedGroups, layerOrderedGroups, orderedGroupGlyphCursors in
                for l in 0..<layerUI.count {
                    let uiExcl = l < excluded.uiRanges.count ? excluded.uiRanges[l] : []
                    for i in 0..<layerUI[l].count {
                        var inst = layerUI[l][i]
                        let isExcl = EraExcludedSpans.contains(i, in: uiExcl)
                        let mode = Int(inst.params0.z.rounded())
                        if isExcl {
                            if mode == 0 || mode == 1 {
                                inst.params2.z = 1.0
                                layerUI[l][i] = inst
                            }
                            continue
                        }
                        let rectPt = CGRect(
                            x: CGFloat(inst.rect.x * invScale),
                            y: CGFloat(inst.rect.y * invScale),
                            width: CGFloat(inst.rect.z * invScale),
                            height: CGFloat(inst.rect.w * invScale)
                        )
                        switch mode {
                        case 0:
                            let origRadiusPt = inst.params0.x * invScale
                            let effRadius = AppleUIEra.morphRadius(origRadiusPt, rectPt: rectPt, eraProgress: eraProg, timeline: timeline)
                            let origFill = inst.fillColor
                            inst.fillColor = AppleUIEra.morphFill(origFill, eraProgress: eraProg, isLightMode: isLight, timeline: timeline, rectPt: rectPt)
                            if inst.fillColorBottom.w >= 0 {
                                inst.fillColorBottom = AppleUIEra.morphFill(inst.fillColorBottom, eraProgress: eraProg, isLightMode: isLight, timeline: timeline, rectPt: rectPt)
                            }
                            var effBorder = inst.borderColor
                            var effBorderWPt = inst.params0.y * invScale
                            if eraProg < 1.0, rectPt.width >= 16, rectPt.height >= 16, origFill.w >= 0.45 {
                                effBorder = effBorder + (SIMD4<Float>(0, 0, 0, 1) - effBorder) * w84
                                effBorderWPt = max(effBorderWPt, 1.25 * w84)
                            }
                            inst.borderColor = effBorder
                            inst.params0.x = effRadius * scale
                            inst.params0.y = effBorderWPt * scale
                            layerUI[l][i] = inst
                        case 1, 8, 12:
                            let origRadiusPt = inst.params0.x * invScale
                            let effRadius = AppleUIEra.morphRadius(origRadiusPt, rectPt: rectPt, eraProgress: eraProg, timeline: timeline)
                            inst.params0.x = effRadius * scale
                            layerUI[l][i] = inst
                        case 3:
                            // Analytical Soft Shadow: recover original rectPt, offsetYPt, radiusPt, sigmaPt and transform identically.
                            let padPx = inst.params2.x
                            let occOffYPx = inst.params2.z
                            let origRectPt = CGRect(
                                x: CGFloat((inst.rect.x + padPx) * invScale),
                                y: CGFloat((inst.rect.y + padPx - occOffYPx) * invScale),
                                width: CGFloat(max(0.5, (inst.rect.z - padPx * 2.0) * invScale)),
                                height: CGFloat(max(0.5, (inst.rect.w - padPx * 2.0) * invScale))
                            )
                            let origRadiusPt = inst.params0.x * invScale
                            let origSigmaPt = inst.params1.y * invScale
                            let origOffsetYPt = occOffYPx * invScale
                            var effRadius = AppleUIEra.morphRadius(origRadiusPt, rectPt: origRectPt, eraProgress: eraProg, timeline: timeline)
                            let effSigma = max(0.6, 0.65 * sw.w84 + 1.5 * sw.w97 + origSigmaPt * 1.15 * sw.w01 + origSigmaPt * 0.90 * sw.w07 + origSigmaPt * 0.72 * sw.w12 + origSigmaPt * 0.6 * sw.w14 + origSigmaPt * sw.w26)
                            let effOffX = 3.0 * sw.w84 + 1.0 * sw.w97
                            let effOffY = 3.0 * sw.w84 + 1.5 * sw.w97 + origOffsetYPt * (1.0 - sw.w84 - sw.w97)
                            let effOp = inst.params0.w * (1.0 * sw.w84 + 0.55 * sw.w97 + 1.05 * sw.w01 + 0.90 * sw.w07 + 0.95 * sw.w12 + 0.16 * sw.w14 + 1.0 * sw.w26)
                            let hardBlack = SIMD4<Float>(0, 0, 0, 0.88)
                            let effColor = inst.fillColor + (hardBlack - inst.fillColor) * sw.w84
                            if sw.w84 > 0.5 { effRadius = min(effRadius, 0.5) }
                            let newPadPt = max(effSigma * 2.6, 8.0)
                            inst.rect = SIMD4<Float>(
                                (Float(origRectPt.origin.x) + effOffX - newPadPt) * scale,
                                (Float(origRectPt.origin.y) + effOffY - newPadPt) * scale,
                                (Float(origRectPt.width) + newPadPt * 2.0) * scale,
                                (Float(origRectPt.height) + newPadPt * 2.0) * scale
                            )
                            inst.fillColor = effColor
                            inst.params0.x = effRadius * scale
                            inst.params0.w = effOp
                            inst.params1.y = effSigma * scale
                            inst.params2.x = newPadPt * scale
                            inst.params2.z = effOffY * scale
                            layerUI[l][i] = inst
                        default:
                            break
                        }
                    }

                    // Textured quads & MediaCards
                    let qExcl = l < excluded.quadRanges.count ? excluded.quadRanges[l] : []
                    for i in 0..<layerQuads[l].count {
                        if EraExcludedSpans.contains(i, in: qExcl) { continue }
                        var cmd = layerQuads[l][i]
                        let rectPt = CGRect(
                            x: CGFloat(cmd.instance.rect.x * invScale),
                            y: CGFloat(cmd.instance.rect.y * invScale),
                            width: CGFloat(cmd.instance.rect.z * invScale),
                            height: CGFloat(cmd.instance.rect.w * invScale)
                        )
                        let origRadiusPt = cmd.instance.params0.x * invScale
                        let effRadius = AppleUIEra.morphRadius(origRadiusPt, rectPt: rectPt, eraProgress: eraProg, timeline: timeline)
                        cmd.instance.params0.x = effRadius * scale
                        if eraProg < 1.0 {
                            let b = cmd.instance.borderColor
                            cmd.instance.borderColor = b + (SIMD4<Float>(0, 0, 0, 1) - b) * w84
                            cmd.instance.params0.y = max(cmd.instance.params0.y * invScale, 1.5 * w84) * scale
                        }
                        if cmd.customPipeline === ZeroKitUIPipelines.mediaCard {
                            cmd.customPipeline = ShowcasePipelines.eraMediaCard
                            cmd.fragmentUniforms = eraCardParamBytes
                        } else if cmd.customPipeline === ZeroKitUIPipelines.liquidField {
                            cmd.customPipeline = ShowcasePipelines.eraLiquidField
                        }
                        layerQuads[l][i] = cmd
                    }

                    // Glyphs: normal, vibrant lighter, vibrant darker
                    let gExclPages = l < excluded.glyphRanges.count ? excluded.glyphRanges[l] : []
                    for p in 0..<layerGlyphs[l].count {
                        let pExcl = p < gExclPages.count ? gExclPages[p] : []
                        for i in 0..<layerGlyphs[l][p].count {
                            if EraExcludedSpans.contains(i, in: pExcl) { continue }
                            var g = layerGlyphs[l][p][i]
                            if g.flags.x > 0.5 { continue } // color emoji/symbol
                            let morphed = AppleUIEra.morphGlyph(color: g.color, vibrancy: .none, eraProgress: eraProg, isLightMode: isLight, timeline: timeline)
                            g.color = morphed.color
                            if eraProg < 1.0 { g.flags.w = w84 }
                            layerGlyphs[l][p][i] = g
                        }
                    }

                    // Helper: splices a demoted vibrant glyph into `layerGlyphs[l][p]` while preserving
                    // exact `withOrderedGroup` painter order when ordered groups are active on layer `l`.
                    let hasOrdered = l < layerHasOrderedGroups.count && layerHasOrderedGroups[l]
                    func spliceDemotedGlyph(_ demoted: GlyphInstanceGPU, page p: Int, owningSliceIndex: Int?) {
                        while layerGlyphs[l].count <= p { layerGlyphs[l].append([]) }
                        guard hasOrdered, let sIdx = owningSliceIndex, sIdx < layerOrderedGroups[l].count else {
                            layerGlyphs[l][p].append(demoted)
                            return
                        }
                        // Ensure every ordered slice covers page `p`. Because `layerGlyphs[l]` page counts
                        // only grow during a frame, any slice with `glyphRanges.count <= p` closed before
                        // page `p` existed, so its pre-splice range on every missing page is always `0..<0`.
                        for k in 0..<layerOrderedGroups[l].count {
                            while layerOrderedGroups[l][k].glyphRanges.count <= p {
                                layerOrderedGroups[l][k].glyphRanges.append(0..<0)
                            }
                        }
                        let insertPos = min(layerOrderedGroups[l][sIdx].glyphRanges[p].upperBound, layerGlyphs[l][p].count)
                        layerGlyphs[l][p].insert(demoted, at: insertPos)
                        let curRange = layerOrderedGroups[l][sIdx].glyphRanges[p]
                        layerOrderedGroups[l][sIdx].glyphRanges[p] = curRange.lowerBound..<(curRange.upperBound + 1)
                        if sIdx + 1 < layerOrderedGroups[l].count {
                            for k in (sIdx + 1)..<layerOrderedGroups[l].count {
                                let r = layerOrderedGroups[l][k].glyphRanges[p]
                                layerOrderedGroups[l][k].glyphRanges[p] = (r.lowerBound + 1)..<(r.upperBound + 1)
                            }
                        }
                        while orderedGroupGlyphCursors[l].count <= p { orderedGroupGlyphCursors[l].append(0) }
                        if orderedGroupGlyphCursors[l][p] >= insertPos {
                            orderedGroupGlyphCursors[l][p] += 1
                        }
                    }

                    // Vibrant lighter -> may demote to standard `.none` alpha in historical eras
                    let vlExclPages = l < excluded.vlRanges.count ? excluded.vlRanges[l] : []
                    for p in 0..<layerVL[l].count {
                        let pExcl = p < vlExclPages.count ? vlExclPages[p] : []
                        if hasOrdered {
                            for i in 0..<layerVL[l][p].count {
                                var g = layerVL[l][p][i]
                                if EraExcludedSpans.contains(i, in: pExcl) || g.flags.x > 0.5 { continue }
                                let morphed = AppleUIEra.morphGlyph(color: g.color, vibrancy: .plusLighter, eraProgress: eraProg, isLightMode: isLight, timeline: timeline)
                                g.color = morphed.color
                                if eraProg < 1.0 { g.flags.w = w84 }
                                if morphed.vibrancy == .plusLighter {
                                    layerVL[l][p][i] = g
                                } else {
                                    var suppressed = g
                                    suppressed.color.w = 0
                                    layerVL[l][p][i] = suppressed
                                    g.flags.z = Float(morphed.vibrancy.rawValue)
                                    let owner = layerOrderedGroups[l].firstIndex { p < $0.vibrantLighterRanges.count && $0.vibrantLighterRanges[p].contains(i) }
                                    spliceDemotedGlyph(g, page: p, owningSliceIndex: owner)
                                }
                            }
                        } else {
                            var kept: [GlyphInstanceGPU] = []
                            kept.reserveCapacity(layerVL[l][p].count)
                            for i in 0..<layerVL[l][p].count {
                                var g = layerVL[l][p][i]
                                if EraExcludedSpans.contains(i, in: pExcl) || g.flags.x > 0.5 {
                                    kept.append(g)
                                    continue
                                }
                                let morphed = AppleUIEra.morphGlyph(color: g.color, vibrancy: .plusLighter, eraProgress: eraProg, isLightMode: isLight, timeline: timeline)
                                g.color = morphed.color
                                if eraProg < 1.0 { g.flags.w = w84 }
                                if morphed.vibrancy == .plusLighter {
                                    kept.append(g)
                                } else {
                                    g.flags.z = Float(morphed.vibrancy.rawValue)
                                    while layerGlyphs[l].count <= p { layerGlyphs[l].append([]) }
                                    layerGlyphs[l][p].append(g)
                                }
                            }
                            layerVL[l][p] = kept
                        }
                    }

                    // Vibrant darker -> may demote to standard `.none` alpha in historical eras
                    let vdExclPages = l < excluded.vdRanges.count ? excluded.vdRanges[l] : []
                    for p in 0..<layerVD[l].count {
                        let pExcl = p < vdExclPages.count ? vdExclPages[p] : []
                        if hasOrdered {
                            for i in 0..<layerVD[l][p].count {
                                var g = layerVD[l][p][i]
                                if EraExcludedSpans.contains(i, in: pExcl) || g.flags.x > 0.5 { continue }
                                let morphed = AppleUIEra.morphGlyph(color: g.color, vibrancy: .plusDarker, eraProgress: eraProg, isLightMode: isLight, timeline: timeline)
                                g.color = morphed.color
                                if eraProg < 1.0 { g.flags.w = w84 }
                                if morphed.vibrancy == .plusDarker {
                                    layerVD[l][p][i] = g
                                } else {
                                    var suppressed = g
                                    suppressed.color.w = 0
                                    layerVD[l][p][i] = suppressed
                                    g.flags.z = Float(morphed.vibrancy.rawValue)
                                    let owner = layerOrderedGroups[l].firstIndex { p < $0.vibrantDarkerRanges.count && $0.vibrantDarkerRanges[p].contains(i) }
                                    spliceDemotedGlyph(g, page: p, owningSliceIndex: owner)
                                }
                            }
                        } else {
                            var kept: [GlyphInstanceGPU] = []
                            kept.reserveCapacity(layerVD[l][p].count)
                            for i in 0..<layerVD[l][p].count {
                                var g = layerVD[l][p][i]
                                if EraExcludedSpans.contains(i, in: pExcl) || g.flags.x > 0.5 {
                                    kept.append(g)
                                    continue
                                }
                                let morphed = AppleUIEra.morphGlyph(color: g.color, vibrancy: .plusDarker, eraProgress: eraProg, isLightMode: isLight, timeline: timeline)
                                g.color = morphed.color
                                if eraProg < 1.0 { g.flags.w = w84 }
                                if morphed.vibrancy == .plusDarker {
                                    kept.append(g)
                                } else {
                                    g.flags.z = Float(morphed.vibrancy.rawValue)
                                    while layerGlyphs[l].count <= p { layerGlyphs[l].append([]) }
                                    layerGlyphs[l][p].append(g)
                                }
                            }
                            layerVD[l][p] = kept
                        }
                    }
                }
            }

            disableFastUIPaths = true
            auditSkipContrastCheck = true
            backdropAuxParams = SIMD2<Float>(state.lockModernOuterBackdrop ? 0.0 : retro, timeline.rawValue)
        } else {
            // Even in modern 2026 mode, route Showcase procedural-art cards (mediaMode > 2.5) through ShowcasePipelines.eraMediaCard
            // so all 8 Showcase procedural art archetypes render identically without popping at eraProgress = 4.99.
            mutatePendingGeometry { _, layerQuads, _, _, _, _, _, _ in
                for l in 0..<layerQuads.count {
                    for i in 0..<layerQuads[l].count {
                        if layerQuads[l][i].customPipeline === ZeroKitUIPipelines.mediaCard && layerQuads[l][i].instance.params2.x > 2.5 {
                            layerQuads[l][i].customPipeline = ShowcasePipelines.eraMediaCard
                            layerQuads[l][i].fragmentUniforms = eraCardParamBytes
                        }
                    }
                }
            }
        }

        // 2. Pack ShowcaseFrameUniformsGPU into buffer(3) (base + per-layer Stage3D overrides)
        let baseExt = ShowcaseFrameUniformsGPU(eraAux: eraAux)
        setShaderExtensionUniforms(baseExt)
        if hasStage3D {
            disableFastUIPaths = true
            forcesScrollPocketBlurRefresh = true
            if s3d.suppressDefaultGlyphPass {
                suppressedGlyphLayerMask = s3d.layerMask
            }
            for layer in RenderLayer.allCases where s3d.isActive(forLayer: layer.rawValue) {
                let layerExt = ShowcaseFrameUniformsGPU(
                    eraAux: eraAux,
                    stage3D0: SIMD4<Float>(s3d.centerPt.x * scale, s3d.centerPt.y * scale, s3d.perspDistPt * scale, s3d.scaleFactor),
                    stage3D1: SIMD4<Float>(s3d.pitchRad, s3d.yawRad, s3d.foldRad, s3d.amount),
                    stage3D2: .zero
                )
                setShaderExtensionUniforms(layerExt, forLayer: layer)
            }
            sceneAttachments[ObjectIdentifier(ShowcaseScenePayload.self)] = ShowcaseScenePayload(stage3D: s3d, eraAux: eraAux)
        }
    }
}

public extension RenderContext {
    var eraProgress: Float {
        (frameStorage[ObjectIdentifier(AppleEraStateStorageKey.self)] as? AppleEraFrameState)?.eraProgress ?? AppleUIEra.maxProgress
    }

    var eraTimeline: AppleUIEraTimeline {
        (frameStorage[ObjectIdentifier(AppleEraStateStorageKey.self)] as? AppleEraFrameState)?.timeline ?? .platformDefault
    }

    var lockModernChrome: Bool {
        ((frameStorage[ObjectIdentifier(AppleEraStateStorageKey.self)] as? AppleEraFrameState)?.suspendDepth ?? 0) > 0
    }

    func beginFrame(
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        time: Float = 0,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        eraProgress: Float,
        eraTimeline: AppleUIEraTimeline = .platformDefault
    ) {
        beginFrame(
            viewportPt: viewportPt,
            scale: scale,
            isLightMode: isLightMode,
            time: time,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        setEraProgress(eraProgress, timeline: eraTimeline)
    }

    func setEraProgress(_ progress: Float, timeline: AppleUIEraTimeline = .platformDefault) {
        let clamped = max(0, min(AppleUIEra.maxProgress, progress))
        let state = getOrCreateEraState(eraProgress: clamped, timeline: timeline)
        let isHistorical = state.isHistorical
        suppressesGlassLiftLens = isHistorical
        if isHistorical {
            let eraPal = AppleUIEra.palette(
                isLight: hostIsLightMode,
                eraProgress: clamped,
                timeline: timeline,
                reduceTransparency: reduceTransparency,
                increaseContrast: increaseContrast
            )
            paletteOverride = eraPal
            backdrop.baseColor = eraPal.canvasBg
            clearColor = eraPal.canvasBg
            backdropAuxParams = SIMD2<Float>(AppleUIEra.maxProgress - clamped, timeline.rawValue)
            textSelectionStyleOverride = { pal, isLight, isOverlay in
                let modernFill = SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, isLight ? 0.24 : 0.34)
                let sw = AppleUIEra.semanticWeights(for: clamped, timeline: timeline)
                let c84 = isOverlay ? SIMD4<Float>(0.0, 0.0, 0.0, 0.22) : SIMD4<Float>(0.0, 0.0, 0.0, 1.0)
                let c97 = SIMD4<Float>(0.702, 0.702, 0.855, isOverlay ? 0.48 : 0.88)
                let c01 = SIMD4<Float>(0.55, 0.78, 1.0, isOverlay ? 0.42 : 0.65)
                let cSL = SIMD4<Float>(0.45, 0.72, 1.0, isOverlay ? 0.36 : 0.56)
                let c14 = (pal.isLight || timeline != .macOS)
                    ? cSL
                    : SIMD4<Float>(0.16, 0.40, 0.72, isOverlay ? 0.42 : 0.58)
                var fill = c84 * sw.w84
                fill += c97 * sw.w97
                fill += c01 * sw.w01
                fill += cSL * (sw.w07 + sw.w12)
                fill += c14 * sw.w14
                fill += modernFill * sw.w26
                let radius = 0.0 * (sw.w84 + sw.w97) + 1.0 * sw.w01 + 1.5 * (sw.w07 + sw.w12 + sw.w14) + 3.0 * sw.w26
                return (fill, radius, !isOverlay && sw.w84 > 0.5)
            }
            ensureShowcasePreFinishRegistered()
        } else {
            paletteOverride = nil
            textSelectionStyleOverride = nil
            backdrop.baseColor = palette.canvasBg
            clearColor = palette.canvasBg
            backdropAuxParams = .zero
            ensureShowcasePreFinishRegistered()
        }
    }

    /// Locks the outer window backdrop to modern 2026 styling even while an embedded historical era is active.
    var lockModernOuterBackdrop: Bool {
        get { currentEraState?.lockModernOuterBackdrop ?? false }
        set {
            let state = getOrCreateEraState(eraProgress: eraProgress, timeline: eraTimeline)
            state.lockModernOuterBackdrop = newValue
        }
    }

    func withoutStyleTransform(_ body: () -> Void) {
        guard let state = frameStorage[ObjectIdentifier(AppleEraStateStorageKey.self)] as? AppleEraFrameState,
              state.isHistorical else {
            body()
            return
        }
        let prevOverride = paletteOverride
        let prevSel = textSelectionStyleOverride
        let prevLift = suppressesGlassLiftLens
        let startCounts = pendingGeometryCounts()
        state.suspendDepth += 1
        paletteOverride = nil
        textSelectionStyleOverride = nil
        suppressesGlassLiftLens = false
        defer {
            let endCounts = pendingGeometryCounts()
            state.excluded.recordExclusion(start: startCounts, end: endCounts)
            state.suspendDepth = max(0, state.suspendDepth - 1)
            paletteOverride = prevOverride
            textSelectionStyleOverride = prevSel
            suppressesGlassLiftLens = prevLift
        }
        body()
    }

    func withLockedModernChrome(_ body: () -> Void) {
        withoutStyleTransform(body)
    }

    /// Showcase-only convenience overload supporting `bypassStyleTransform` without leaking any
    /// Time Machine flags into `ZeroKitCore.RenderContext.addRect`.
    func addRect(
        _ rectPt: CGRect,
        radiusPt: Float = 0,
        fill: SIMD4<Float>,
        fillBottom: SIMD4<Float>? = nil,
        gradientAxis: Float = 0,
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        continuous: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        vibrancy: GlyphVibrancy = .none,
        materialTag: Float = 0,
        materialStrength: Float = 1.0,
        bypassStyleTransform: Bool
    ) {
        let emit = {
            if materialTag != 0 || materialStrength != 1.0 {
                self.addRect(
                    rectPt,
                    radiusPt: radiusPt,
                    fill: fill,
                    fillBottom: fillBottom,
                    gradientAxis: gradientAxis,
                    border: border,
                    borderWidthPt: borderWidthPt,
                    opacity: opacity,
                    continuous: continuous,
                    clipPt: clipPt,
                    layer: layer,
                    vibrancy: vibrancy,
                    materialTag: materialTag,
                    materialStrength: materialStrength
                )
            } else {
                self.addRect(
                    rectPt,
                    radiusPt: radiusPt,
                    fill: fill,
                    fillBottom: fillBottom,
                    gradientAxis: gradientAxis,
                    border: border,
                    borderWidthPt: borderWidthPt,
                    opacity: opacity,
                    continuous: continuous,
                    clipPt: clipPt,
                    layer: layer,
                    vibrancy: vibrancy
                )
            }
        }
        if bypassStyleTransform {
            withoutStyleTransform(emit)
        } else {
            emit()
        }
    }
}

#if os(macOS)
private final class EraChromeWindowState {
    var lastAppliedCornerRadius: Float = -1
    var originalFrameLayerCornerState: (radius: CGFloat, curve: CALayerCornerCurve, masksToBounds: Bool)?
    var hasModifiedEraChrome: Bool = false
}

@MainActor
private let eraChromeStateByWindow = NSMapTable<ZeroKitWindow, EraChromeWindowState>.weakToStrongObjects()

public extension ZeroKitWindow {
    /// Adapts the outer macOS `NSWindow` corner radius and native traffic-light visibility
    /// continuously across all 6 Apple UI eras (1984 0pt -> 1997 0pt -> 2001/2007 5.5pt -> 2014 6pt -> 2026 native).
    /// Leaves macOS 26/27's native `NSThemeFrame` corner mask completely untouched in modern mode.
    func applyEraChrome(eraProgress: Float, timeline: AppleUIEraTimeline = .macOS) {
        let w = AppleUIEra.semanticWeights(for: eraProgress, timeline: timeline)
        let targetRadius = w.w84 * 0.0 + w.w97 * 0.0 + w.w01 * 5.5 + w.w07 * 5.5 + w.w12 * 6.0 + w.w14 * 6.0 + w.w26 * 16.0
        let isModern = eraProgress >= AppleUIEra.identityThreshold
        let cornerRadius: Float = isModern ? -2.0 : targetRadius
        let isContinuous = isModern || w.w26 > 0.5
        nativeWindowButtonsVisible = isModern

        let state: EraChromeWindowState
        if let existing = eraChromeStateByWindow.object(forKey: self) {
            state = existing
        } else {
            let created = EraChromeWindowState()
            eraChromeStateByWindow.setObject(created, forKey: self)
            state = created
        }
        if abs(cornerRadius - state.lastAppliedCornerRadius) > 0.15 {
            state.lastAppliedCornerRadius = cornerRadius
            if isModern {
                if state.hasModifiedEraChrome {
                    state.hasModifiedEraChrome = false
                    self.isOpaque = true
                    self.backgroundColor = .windowBackgroundColor
                    if let layer = contentView?.layer {
                        layer.cornerRadius = 0
                        layer.masksToBounds = false
                    }
                    if let saved = state.originalFrameLayerCornerState,
                       let frameLayer = contentView?.superview?.layer {
                        state.originalFrameLayerCornerState = nil
                        frameLayer.cornerRadius = saved.radius
                        frameLayer.cornerCurve = saved.curve
                        frameLayer.masksToBounds = saved.masksToBounds
                    }
                    self.invalidateShadow()
                }
            } else {
                state.hasModifiedEraChrome = true
                if state.originalFrameLayerCornerState == nil,
                   let frameLayer = contentView?.superview?.layer {
                    state.originalFrameLayerCornerState = (
                        radius: frameLayer.cornerRadius,
                        curve: frameLayer.cornerCurve,
                        masksToBounds: frameLayer.masksToBounds
                    )
                }
                self.isOpaque = false
                self.backgroundColor = .clear
                if let layer = contentView?.layer {
                    layer.cornerRadius = CGFloat(cornerRadius)
                    layer.cornerCurve = isContinuous ? .continuous : .circular
                    layer.masksToBounds = true
                }
                if let frameLayer = contentView?.superview?.layer {
                    frameLayer.cornerRadius = CGFloat(cornerRadius)
                    frameLayer.cornerCurve = isContinuous ? .continuous : .circular
                    frameLayer.masksToBounds = true
                }
                self.invalidateShadow()
            }
        }
    }
}
#endif
