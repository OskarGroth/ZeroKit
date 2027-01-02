import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Atomic foreground ink pairing RGBA color and `GlyphVibrancy` as one indivisible value,
/// making it impossible at compile time to pass a Light Mode `.plusDarker` color with `.none` vibrancy.
public struct Ink: Sendable, Equatable {
    public let color: SIMD4<Float>
    public let vibrancy: GlyphVibrancy

    @inline(__always)
    public init(color: SIMD4<Float>, vibrancy: GlyphVibrancy = .none) {
        self.color = color
        self.vibrancy = vibrancy
    }

    @inline(__always)
    public static func solid(_ color: SIMD4<Float>) -> Ink {
        Ink(color: color, vibrancy: .none)
    }

    @inline(__always)
    public static func vibrant(_ color: SIMD4<Float>, vibrancy: GlyphVibrancy) -> Ink {
        Ink(color: color, vibrancy: vibrancy)
    }

    @inline(__always)
    public static func glassPrimary(isLight: Bool) -> Ink {
        if isLight {
            return Ink(color: SIMD4<Float>(1.0, 1.0, 1.0, 1.0), vibrancy: .plusDarker)
        } else {
            return Ink(color: SIMD4<Float>(0.95, 0.95, 0.95, 1.0), vibrancy: .plusLighter)
        }
    }

    @inline(__always)
    public static func glassSecondary(isLight: Bool) -> Ink {
        if isLight {
            return Ink(color: SIMD4<Float>(0.40, 0.40, 0.40, 1.0), vibrancy: .plusDarker)
        } else {
            return Ink(color: SIMD4<Float>(0.30, 0.30, 0.30, 1.0), vibrancy: .plusLighter)
        }
    }

    /// Returns a copy with alpha scaled by `multiplier`, preserving blend/vibrancy semantics.
    @inline(__always)
    public func withOpacity(_ multiplier: Float) -> Ink {
        Ink(color: SIMD4<Float>(color.x, color.y, color.z, color.w * multiplier), vibrancy: vibrancy)
    }
}

/// Semantic foreground ink role resolved by `RenderContext.ink(_:on:)`.
public enum InkRole: Sendable, Equatable {
    case primary
    case secondary
    case muted
    case accent
    case good
    case warn
    case danger
}

/// Surface backing under a foreground label or symbol, controlling automatic vibrancy & accessibility fallback.
public enum InkSurface: Sendable, Equatable {
    /// Standard opaque or tinted surface using resolved `ctx.palette`.
    case palette
    /// Liquid Glass or Apple window material matching resolved `ctx.palette.isLight` (auto-falls back to crisp solid ink under `reduceTransparency`).
    case glass
    /// Behind-window glass resolving live `ctx.adaptiveGlassIsLight` (auto-falls back to solid ink under `reduceTransparency`).
    case adaptiveGlass
    /// Solid colored fill (e.g. accent or destructive button), automatically computing WCAG-calibrated ink via `Theme.filledForeground(on:)`.
    case filled(SIMD4<Float>)
}

/// Semantic Apple-calibrated typography preset pairing font weight, nominal size, tracking, and Dynamic Type scaling.
public struct TextStyle: Sendable, Equatable {
    public let role: FontRole
    public let sizePt: CGFloat
    public let trackingPt: Float
    public let applyTextScale: Bool

    public init(role: FontRole, sizePt: CGFloat, trackingPt: Float = 0, applyTextScale: Bool = true) {
        self.role = role
        self.sizePt = sizePt
        self.trackingPt = trackingPt
        self.applyTextScale = applyTextScale
    }

    public static let title = TextStyle(role: .bold, sizePt: 20, trackingPt: -0.2)
    public static let headline = TextStyle(role: .semibold, sizePt: 15, trackingPt: -0.1)
    public static let body = TextStyle(role: .regular, sizePt: 13)
    public static let controlLabel = TextStyle(role: .medium, sizePt: 13)
    public static let secondaryLabel = TextStyle(role: .regular, sizePt: 12)
    public static let sidebarItem = TextStyle(role: .medium, sizePt: 13)
    public static let sectionHeader = TextStyle(role: .semibold, sizePt: 11, trackingPt: 0.35)
    public static let caption = TextStyle(role: .regular, sizePt: 11)
    public static let monoCaption = TextStyle(role: .mono, sizePt: 11)
}

/// Horizontal alignment for `RenderContext.drawLabel(_:in:...)`.
public enum LabelAlignment: Sendable, Equatable {
    case leading
    case center
    case trailing
}

// MARK: - OKLab Perceptual Palette

public struct ColorPalette: Sendable, Equatable {
    public let isLight: Bool
    public let light: Float
    public let canvasBg: SIMD4<Float>
    public let surface: SIMD4<Float>
    public let surfaceElevated: SIMD4<Float>
    public let surfaceSubtle: SIMD4<Float>
    public let border: SIMD4<Float>
    public let borderStrong: SIMD4<Float>
    public let textPrimary: SIMD4<Float>
    public let textSecondary: SIMD4<Float>
    public let textMuted: SIMD4<Float>
    public var accent: SIMD4<Float>
    public var accentSoft: SIMD4<Float>
    public let good: SIMD4<Float>
    public let warn: SIMD4<Float>
    public let danger: SIMD4<Float>
    public let glassTint: SIMD4<Float>
    public let glassBorder: SIMD4<Float>

    public init(
        isLight: Bool,
        light: Float,
        canvasBg: SIMD4<Float>,
        surface: SIMD4<Float>,
        surfaceElevated: SIMD4<Float>,
        surfaceSubtle: SIMD4<Float>,
        border: SIMD4<Float>,
        borderStrong: SIMD4<Float>,
        textPrimary: SIMD4<Float>,
        textSecondary: SIMD4<Float>,
        textMuted: SIMD4<Float>,
        accent: SIMD4<Float>,
        accentSoft: SIMD4<Float>,
        good: SIMD4<Float>,
        warn: SIMD4<Float>,
        danger: SIMD4<Float>,
        glassTint: SIMD4<Float>,
        glassBorder: SIMD4<Float>
    ) {
        self.isLight = isLight
        self.light = light
        self.canvasBg = canvasBg
        self.surface = surface
        self.surfaceElevated = surfaceElevated
        self.surfaceSubtle = surfaceSubtle
        self.border = border
        self.borderStrong = borderStrong
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textMuted = textMuted
        self.accent = accent
        self.accentSoft = accentSoft
        self.good = good
        self.warn = warn
        self.danger = danger
        self.glassTint = glassTint
        self.glassBorder = glassBorder
    }

    public static func resolved(
        isLight: Bool,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) -> ColorPalette {
        let borderBoost: Float = increaseContrast ? 2.1 : 1.0
        let mutedBoost: Float = increaseContrast ? 1.15 : 1.0
        if isLight {
            return ColorPalette(
                isLight: true,
                light: 1.0,
                canvasBg: SIMD4<Float>(0.961, 0.961, 0.969, 1.0),
                surface: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
                surfaceElevated: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
                surfaceSubtle: SIMD4<Float>(0.0, 0.0, 0.0, increaseContrast ? 0.09 : 0.05),
                border: SIMD4<Float>(0.0, 0.0, 0.0, min(0.55, 0.10 * borderBoost)),
                borderStrong: SIMD4<Float>(0.0, 0.0, 0.0, min(0.75, 0.16 * borderBoost)),
                textPrimary: SIMD4<Float>(0.0, 0.0, 0.0, increaseContrast ? 1.0 : 0.88),
                textSecondary: SIMD4<Float>(0.0, 0.0, 0.0, min(1.0, 0.56 * mutedBoost)),
                textMuted: SIMD4<Float>(0.0, 0.0, 0.0, min(1.0, 0.38 * mutedBoost)),
                accent: SIMD4<Float>(0.0, 0.478, 1.0, 1.0),
                accentSoft: SIMD4<Float>(0.0, 0.478, 1.0, increaseContrast ? 0.20 : 0.12),
                good: SIMD4<Float>(0.141, 0.541, 0.239, 1.0),
                warn: SIMD4<Float>(0.788, 0.416, 0.0, 1.0),
                danger: SIMD4<Float>(0.843, 0.0, 0.082, 1.0),
                glassTint: reduceTransparency ? SIMD4<Float>(0.98, 0.98, 0.985, 0.97) : SIMD4<Float>(1.0, 1.0, 1.0, 0.06),
                glassBorder: SIMD4<Float>(increaseContrast ? 0.15 : 1.0, increaseContrast ? 0.15 : 1.0, increaseContrast ? 0.16 : 1.0, 0.50)
            )
        } else {
            return ColorPalette(
                isLight: false,
                light: 0.0,
                canvasBg: SIMD4<Float>(0.118, 0.118, 0.122, 1.0),
                surface: SIMD4<Float>(0.149, 0.149, 0.157, 1.0),
                surfaceElevated: SIMD4<Float>(0.184, 0.184, 0.192, 1.0),
                surfaceSubtle: SIMD4<Float>(1.0, 1.0, 1.0, increaseContrast ? 0.11 : 0.06),
                border: SIMD4<Float>(1.0, 1.0, 1.0, min(0.50, 0.10 * borderBoost)),
                borderStrong: SIMD4<Float>(1.0, 1.0, 1.0, min(0.70, 0.16 * borderBoost)),
                textPrimary: SIMD4<Float>(1.0, 1.0, 1.0, increaseContrast ? 1.0 : 0.90),
                textSecondary: SIMD4<Float>(1.0, 1.0, 1.0, min(1.0, 0.62 * mutedBoost)),
                textMuted: SIMD4<Float>(1.0, 1.0, 1.0, min(1.0, 0.42 * mutedBoost)),
                accent: SIMD4<Float>(0.039, 0.518, 1.0, 1.0),
                accentSoft: SIMD4<Float>(0.039, 0.518, 1.0, increaseContrast ? 0.24 : 0.15),
                good: SIMD4<Float>(0.188, 0.820, 0.345, 1.0),
                warn: SIMD4<Float>(1.0, 0.624, 0.039, 1.0),
                danger: SIMD4<Float>(1.0, 0.271, 0.227, 1.0),
                glassTint: reduceTransparency ? SIMD4<Float>(0.15, 0.15, 0.16, 0.97) : SIMD4<Float>(0.14, 0.14, 0.15, 0.10),
                glassBorder: SIMD4<Float>(1.0, 1.0, 1.0, min(0.65, 0.18 * borderBoost))
            )
        }
    }
}
