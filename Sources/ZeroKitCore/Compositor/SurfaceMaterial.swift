import Foundation
import simd

/// Programmable two-stage compositing blend mode for `SurfaceMaterial`, matching both Metal
/// (`uiSurfaceFragment` Mode 12) and macOS QuartzCore `CALayer.compositingFilter` names.
public enum MaterialBlendMode: UInt8, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case normal = 0
    case plusLighter = 1
    case plusDarker = 2
    case colorDodge = 3
    case colorBurn = 4
    case softLight = 5
    case overlay = 6
    case multiply = 7
    case screen = 8

    /// Shader numeric code packed into `UIInstanceGPU.params2.zw`.
    @inline(__always)
    public var shaderValue: Float { Float(rawValue) }
}

/// Transparent, 120 Hz-interpolatable optical material recipe ("`NSVisualEffectView` + Control Center + Liquid Glass",
/// unboxed as a pure Swift value type).
///
/// The same `SurfaceMaterial` value drives:
/// - **In-window Metal (`ctx.addMaterial(_:radiusPt:material:...)`)** via `uiSurfaceFragment` Mode 12 on the shared
///   6-mip Gaussian blur pyramid (works identically on macOS 14+ and iOS 17+, zero extra render passes).
/// - **Behind-window Desktop / Video (`ZeroKitBackdropBlurView.apply(_:)` & `ZeroKitBehindWindowMode.material(_:)`)**
///   via QuartzCore `CABackdropLayer` + `CAFilter` + two-stage `compositingFilter` + dual `RimLayer` strokes on macOS.
///
/// Every optical knob — blur radius, saturation, brightness, optional Liquid Glass edge refraction, frosted grain,
/// two-stage CoreUI luminosity & tint compositing, dual inner/outer rims for nested surfaces, and automatic
/// inactive-window / Reduce Transparency / Increase Contrast fallbacks — is inspectable, composable, and smoothly
/// animatable with `SurfaceMaterial.lerp(_:_:t:)`.
public struct SurfaceMaterial: Equatable, Hashable, Sendable {
    // MARK: - Backdrop Optics
    /// Gaussian blur radius in logical points (`0` = crisp unblurred backdrop, `30` = standard macOS material).
    public var blurRadiusPt: Float
    /// Backdrop color saturation multiplier (`1.0` = neutral, `1.8` = vibrant macOS acrylic).
    public var saturation: Float
    /// Additive backdrop brightness shift in `[-1, 1]` (`0` = neutral; maps to `CAFilter` `colorBrightness`).
    public var brightness: Float
    /// Optional Liquid Glass edge lens refraction strength (`0` = flat `NSVisualEffectView` / Control Center acrylic;
    /// `0.4...1.0` = refractive Liquid Glass lens edge).
    public var refraction: Float
    /// Subtle frosted micro-grain amplitude (`0...0.08`, eliminates banding and adds tactile acrylic depth).
    public var noiseGrain: Float

    // MARK: - Two-Stage CoreUI Compositing (Luminosity + Tint)
    /// First compositing pass RGBA (e.g. CoreUI luminosity / saturation lift layer).
    public var luminosityFill: SIMD4<Float>
    /// Blend mode for `luminosityFill` over the blurred backdrop.
    public var luminosityBlend: MaterialBlendMode
    /// Second compositing pass RGBA (primary translucent surface tint).
    public var tintFill: SIMD4<Float>
    /// Blend mode for `tintFill` over the luminosity-composited backdrop.
    public var tintBlend: MaterialBlendMode

    // MARK: - Dual Rim Layers (Control Center Nested Separation)
    /// Crisp inner bright specular rim stroke (drawn inside the surface edge).
    public var innerRim: SIMD4<Float>
    /// Inner rim stroke width in logical points (`0` disables inner rim).
    public var innerRimWidthPt: Float
    /// Subtle outer hairline rim stroke (drawn along the outer edge so nested materials separate cleanly).
    public var outerRim: SIMD4<Float>
    /// Outer rim stroke width in logical points (`0` disables outer rim).
    public var outerRimWidthPt: Float

    // MARK: - OS Accessibility & Window State Fallbacks
    /// Opaque or semi-opaque fill used automatically when the host window becomes inactive (`!isWindowKey`)
    /// and `respectsInactiveWindow == true`.
    public var inactiveFill: SIMD4<Float>
    /// Opaque fallback color used automatically when macOS/iOS Reduce Transparency is enabled.
    public var reduceTransparencyFill: SIMD4<Float>
    /// Whether to use Apple G2 continuous supercircle corners (`true`) or circular arcs (`false`).
    public var continuousCorners: Bool

    public init(
        blurRadiusPt: Float = 28,
        saturation: Float = 1.8,
        brightness: Float = 0,
        refraction: Float = 0,
        noiseGrain: Float = 0.012,
        luminosityFill: SIMD4<Float> = SIMD4<Float>(0.5, 0.5, 0.5, 0.0),
        luminosityBlend: MaterialBlendMode = .normal,
        tintFill: SIMD4<Float> = SIMD4<Float>(0.16, 0.17, 0.20, 0.55),
        tintBlend: MaterialBlendMode = .normal,
        innerRim: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0.16),
        innerRimWidthPt: Float = 0.75,
        outerRim: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 0.28),
        outerRimWidthPt: Float = 0.5,
        inactiveFill: SIMD4<Float> = SIMD4<Float>(0.16, 0.165, 0.185, 0.96),
        reduceTransparencyFill: SIMD4<Float> = SIMD4<Float>(0.14, 0.145, 0.165, 1.0),
        continuousCorners: Bool = true
    ) {
        self.blurRadiusPt = Self.clampFinite(blurRadiusPt, min: 0, max: 120, fallback: 28)
        self.saturation = Self.clampFinite(saturation, min: 0, max: 4.0, fallback: 1.8)
        self.brightness = Self.clampFinite(brightness, min: -1.0, max: 1.0, fallback: 0)
        self.refraction = Self.clampFinite(refraction, min: 0, max: 2.0, fallback: 0)
        self.noiseGrain = Self.clampFinite(noiseGrain, min: 0, max: 0.15, fallback: 0.012)
        self.luminosityFill = Self.sanitizeRGBA(luminosityFill)
        self.luminosityBlend = luminosityBlend
        self.tintFill = Self.sanitizeRGBA(tintFill)
        self.tintBlend = tintBlend
        self.innerRim = Self.sanitizeRGBA(innerRim)
        self.innerRimWidthPt = Self.clampFinite(innerRimWidthPt, min: 0, max: 6.0, fallback: 0.75)
        self.outerRim = Self.sanitizeRGBA(outerRim)
        self.outerRimWidthPt = Self.clampFinite(outerRimWidthPt, min: 0, max: 6.0, fallback: 0.5)
        self.inactiveFill = Self.sanitizeRGBA(inactiveFill)
        let rtSanitized = Self.sanitizeRGBA(reduceTransparencyFill)
        self.reduceTransparencyFill = SIMD4<Float>(rtSanitized.x, rtSanitized.y, rtSanitized.z, 1.0)
        self.continuousCorners = continuousCorners
    }

    @inline(__always)
    private static func clampFinite(_ v: Float, min lo: Float, max hi: Float, fallback: Float) -> Float {
        guard v.isFinite else { return fallback }
        return max(lo, min(hi, v))
    }

    @inline(__always)
    private static func sanitizeRGBA(_ c: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4<Float>(
            clampFinite(c.x, min: 0, max: 1, fallback: 0),
            clampFinite(c.y, min: 0, max: 1, fallback: 0),
            clampFinite(c.z, min: 0, max: 1, fallback: 0),
            clampFinite(c.w, min: 0, max: 1, fallback: 0)
        )
    }

    // MARK: - 120 Hz Interpolation

    /// Smoothly interpolates between any two `SurfaceMaterial` values at 120 Hz (using perceptual OKLab color
    /// interpolation for fills and rims, and linear interpolation for optical scalars).
    public static func lerp(_ a: SurfaceMaterial, _ b: SurfaceMaterial, t rawT: Float) -> SurfaceMaterial {
        let t = rawT.isFinite ? max(0, min(1, rawT)) : 0
        if t <= 0 { return a }
        if t >= 1 { return b }
        @inline(__always)
        func mixF(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
        return SurfaceMaterial(
            blurRadiusPt: mixF(a.blurRadiusPt, b.blurRadiusPt),
            saturation: mixF(a.saturation, b.saturation),
            brightness: mixF(a.brightness, b.brightness),
            refraction: mixF(a.refraction, b.refraction),
            noiseGrain: mixF(a.noiseGrain, b.noiseGrain),
            luminosityFill: OKLab.lerpRGBA(a.luminosityFill, b.luminosityFill, t: t),
            luminosityBlend: t < 0.5 ? a.luminosityBlend : b.luminosityBlend,
            tintFill: OKLab.lerpRGBA(a.tintFill, b.tintFill, t: t),
            tintBlend: t < 0.5 ? a.tintBlend : b.tintBlend,
            innerRim: OKLab.lerpRGBA(a.innerRim, b.innerRim, t: t),
            innerRimWidthPt: mixF(a.innerRimWidthPt, b.innerRimWidthPt),
            outerRim: OKLab.lerpRGBA(a.outerRim, b.outerRim, t: t),
            outerRimWidthPt: mixF(a.outerRimWidthPt, b.outerRimWidthPt),
            inactiveFill: OKLab.lerpRGBA(a.inactiveFill, b.inactiveFill, t: t),
            reduceTransparencyFill: OKLab.lerpRGBA(a.reduceTransparencyFill, b.reduceTransparencyFill, t: t),
            continuousCorners: t < 0.5 ? a.continuousCorners : b.continuousCorners
        )
    }

    // MARK: - Fluent Modifiers

    public func withBlur(_ radiusPt: Float) -> SurfaceMaterial {
        var copy = self
        copy.blurRadiusPt = Self.clampFinite(radiusPt, min: 0, max: 120, fallback: blurRadiusPt)
        return copy
    }

    public func withSaturation(_ amount: Float) -> SurfaceMaterial {
        var copy = self
        copy.saturation = Self.clampFinite(amount, min: 0, max: 4.0, fallback: saturation)
        return copy
    }

    public func withBrightness(_ delta: Float) -> SurfaceMaterial {
        var copy = self
        copy.brightness = Self.clampFinite(delta, min: -1.0, max: 1.0, fallback: brightness)
        return copy
    }

    public func withRefraction(_ strength: Float) -> SurfaceMaterial {
        var copy = self
        copy.refraction = Self.clampFinite(strength, min: 0, max: 2.0, fallback: refraction)
        return copy
    }

    public func withNoiseGrain(_ amplitude: Float) -> SurfaceMaterial {
        var copy = self
        copy.noiseGrain = Self.clampFinite(amplitude, min: 0, max: 0.15, fallback: noiseGrain)
        return copy
    }

    public func withLuminosity(_ fill: SIMD4<Float>, blend: MaterialBlendMode? = nil) -> SurfaceMaterial {
        var copy = self
        copy.luminosityFill = Self.sanitizeRGBA(fill)
        if let blend { copy.luminosityBlend = blend }
        return copy
    }

    public func withTint(_ fill: SIMD4<Float>, blend: MaterialBlendMode? = nil) -> SurfaceMaterial {
        var copy = self
        copy.tintFill = Self.sanitizeRGBA(fill)
        if let blend { copy.tintBlend = blend }
        return copy
    }

    public func withRims(
        inner: SIMD4<Float>? = nil,
        innerWidthPt: Float? = nil,
        outer: SIMD4<Float>? = nil,
        outerWidthPt: Float? = nil
    ) -> SurfaceMaterial {
        var copy = self
        if let inner { copy.innerRim = Self.sanitizeRGBA(inner) }
        if let innerWidthPt { copy.innerRimWidthPt = Self.clampFinite(innerWidthPt, min: 0, max: 6.0, fallback: copy.innerRimWidthPt) }
        if let outer { copy.outerRim = Self.sanitizeRGBA(outer) }
        if let outerWidthPt { copy.outerRimWidthPt = Self.clampFinite(outerWidthPt, min: 0, max: 6.0, fallback: copy.outerRimWidthPt) }
        return copy
    }
}
