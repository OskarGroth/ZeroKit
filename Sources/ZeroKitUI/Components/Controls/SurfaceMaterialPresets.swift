import Foundation
import ZeroKitCore
import simd

public extension SurfaceMaterial {
    // MARK: - Calibrated Optical Presets (CoreUI / Control Center / Liquid Glass)

    /// Airy minimal backdrop frost (`blur 14pt`, subtle specular hairline).
    public static func ultraThin(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 14, saturation: 1.55, brightness: 0.04, refraction: 0, noiseGrain: 0.008,
                luminosityFill: SIMD4(1, 1, 1, 0.18), luminosityBlend: .plusLighter,
                tintFill: SIMD4(0.97, 0.975, 0.985, 0.28), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.65), innerRimWidthPt: 0.75,
                outerRim: SIMD4(0, 0, 0, 0.12), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.94, 0.945, 0.955, 0.94),
                reduceTransparencyFill: SIMD4(0.95, 0.955, 0.965, 0.98)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 14, saturation: 1.50, brightness: 0.0, refraction: 0, noiseGrain: 0.010,
            luminosityFill: SIMD4(0.28, 0.30, 0.34, 0.12), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.11, 0.12, 0.145, 0.34), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.16), innerRimWidthPt: 0.75,
            outerRim: SIMD4(0, 0, 0, 0.32), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.15, 0.155, 0.175, 0.94),
            reduceTransparencyFill: SIMD4(0.13, 0.135, 0.155, 0.98)
        )
    }

    /// Lightweight translucent chrome (`blur 22pt`, clean vibrancy).
    public static func thin(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 22, saturation: 1.70, brightness: 0.05, refraction: 0, noiseGrain: 0.009,
                luminosityFill: SIMD4(1, 1, 1, 0.24), luminosityBlend: .softLight,
                tintFill: SIMD4(0.96, 0.965, 0.975, 0.44), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.72), innerRimWidthPt: 0.75,
                outerRim: SIMD4(0, 0, 0, 0.13), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.935, 0.94, 0.95, 0.95),
                reduceTransparencyFill: SIMD4(0.945, 0.95, 0.96, 0.98)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 22, saturation: 1.70, brightness: -0.02, refraction: 0, noiseGrain: 0.011,
            luminosityFill: SIMD4(0.32, 0.34, 0.38, 0.14), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.13, 0.14, 0.165, 0.48), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.18), innerRimWidthPt: 0.75,
            outerRim: SIMD4(0, 0, 0, 0.36), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.16, 0.165, 0.185, 0.95),
            reduceTransparencyFill: SIMD4(0.14, 0.145, 0.165, 0.98)
        )
    }

    /// Balanced macOS panel / inspector acrylic (`blur 30pt`, CoreUI two-stage luminosity + tint).
    public static func regular(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 30, saturation: 1.85, brightness: 0.06, refraction: 0, noiseGrain: 0.010,
                luminosityFill: SIMD4(0.98, 0.985, 0.995, 0.28), luminosityBlend: .colorDodge,
                tintFill: SIMD4(0.955, 0.96, 0.972, 0.58), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.78), innerRimWidthPt: 0.75,
                outerRim: SIMD4(0, 0, 0, 0.14), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.93, 0.935, 0.945, 0.96),
                reduceTransparencyFill: SIMD4(0.94, 0.945, 0.955, 0.99)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 30, saturation: 1.85, brightness: -0.03, refraction: 0, noiseGrain: 0.012,
            luminosityFill: SIMD4(0.34, 0.36, 0.40, 0.16), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.145, 0.152, 0.175, 0.62), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.19), innerRimWidthPt: 0.75,
            outerRim: SIMD4(0, 0, 0, 0.40), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.165, 0.17, 0.19, 0.96),
            reduceTransparencyFill: SIMD4(0.145, 0.15, 0.17, 0.99)
        )
    }

    /// High-legibility dense acrylic (`blur 40pt`, ideal for dense text or data sheets).
    public static func thick(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 40, saturation: 2.0, brightness: 0.07, refraction: 0, noiseGrain: 0.010,
                luminosityFill: SIMD4(1, 1, 1, 0.30), luminosityBlend: .softLight,
                tintFill: SIMD4(0.95, 0.955, 0.968, 0.74), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.82), innerRimWidthPt: 0.75,
                outerRim: SIMD4(0, 0, 0, 0.16), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.925, 0.93, 0.94, 0.97),
                reduceTransparencyFill: SIMD4(0.935, 0.94, 0.95, 1.0)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 40, saturation: 2.0, brightness: -0.04, refraction: 0, noiseGrain: 0.012,
            luminosityFill: SIMD4(0.30, 0.32, 0.36, 0.15), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.135, 0.142, 0.162, 0.76), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.17), innerRimWidthPt: 0.75,
            outerRim: SIMD4(0, 0, 0, 0.44), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.16, 0.165, 0.182, 0.97),
            reduceTransparencyFill: SIMD4(0.135, 0.14, 0.158, 1.0)
        )
    }

    /// Floating macOS sidebar surface (`blur 28pt`, `sat 1.9`, calibrated desktop vibrancy).
    public static func sidebar(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 28, saturation: 1.90, brightness: 0.05, refraction: 0, noiseGrain: 0.009,
                luminosityFill: SIMD4(0.98, 0.985, 0.995, 0.26), luminosityBlend: .plusLighter,
                tintFill: SIMD4(0.945, 0.95, 0.962, 0.56), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.76), innerRimWidthPt: 0.75,
                outerRim: SIMD4(0, 0, 0, 0.13), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.935, 0.94, 0.95, 0.96),
                reduceTransparencyFill: SIMD4(0.94, 0.945, 0.955, 0.99)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 28, saturation: 1.95, brightness: -0.02, refraction: 0, noiseGrain: 0.011,
            luminosityFill: SIMD4(0.32, 0.34, 0.38, 0.15), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.135, 0.142, 0.165, 0.64), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.17), innerRimWidthPt: 0.75,
            outerRim: SIMD4(0, 0, 0, 0.38), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.16, 0.165, 0.185, 0.96),
            reduceTransparencyFill: SIMD4(0.14, 0.145, 0.165, 0.99)
        )
    }

    /// Floating popover / tooltip container (`blur 32pt`, crisp edge rim separation).
    public static func popover(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 32, saturation: 1.85, brightness: 0.05, refraction: 0.12, noiseGrain: 0.010,
                luminosityFill: SIMD4(1, 1, 1, 0.28), luminosityBlend: .softLight,
                tintFill: SIMD4(0.965, 0.97, 0.98, 0.64), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.85), innerRimWidthPt: 0.85,
                outerRim: SIMD4(0, 0, 0, 0.16), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.94, 0.945, 0.955, 0.96),
                reduceTransparencyFill: SIMD4(0.95, 0.955, 0.965, 0.99)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 32, saturation: 1.85, brightness: -0.02, refraction: 0.12, noiseGrain: 0.012,
            luminosityFill: SIMD4(0.38, 0.40, 0.44, 0.17), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.145, 0.152, 0.178, 0.66), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.22), innerRimWidthPt: 0.85,
            outerRim: SIMD4(0, 0, 0, 0.46), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.165, 0.17, 0.19, 0.96),
            reduceTransparencyFill: SIMD4(0.145, 0.15, 0.17, 0.99)
        )
    }

    /// Context / pull-down menu surface (`blur 26pt`, high contrast & fast legibility).
    public static func menu(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 26, saturation: 1.90, brightness: 0.06, refraction: 0.08, noiseGrain: 0.009,
                luminosityFill: SIMD4(1, 1, 1, 0.26), luminosityBlend: .plusLighter,
                tintFill: SIMD4(0.96, 0.965, 0.975, 0.68), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.82), innerRimWidthPt: 0.75,
                outerRim: SIMD4(0, 0, 0, 0.17), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.94, 0.945, 0.955, 0.97),
                reduceTransparencyFill: SIMD4(0.95, 0.955, 0.965, 0.99)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 26, saturation: 1.90, brightness: -0.03, refraction: 0.08, noiseGrain: 0.011,
            luminosityFill: SIMD4(0.34, 0.36, 0.40, 0.15), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.135, 0.142, 0.165, 0.70), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.20), innerRimWidthPt: 0.75,
            outerRim: SIMD4(0, 0, 0, 0.48), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.16, 0.165, 0.185, 0.97),
            reduceTransparencyFill: SIMD4(0.14, 0.145, 0.165, 0.99)
        )
    }

    /// Deep smoky Spotlight / HUD panel (`blur 34pt`, crisp specular inner rim).
    public static func hudWindow(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 34, saturation: 1.80, brightness: 0.04, refraction: 0.10, noiseGrain: 0.012,
                luminosityFill: SIMD4(1, 1, 1, 0.24), luminosityBlend: .softLight,
                tintFill: SIMD4(0.94, 0.945, 0.96, 0.62), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.85), innerRimWidthPt: 0.85,
                outerRim: SIMD4(0, 0, 0, 0.18), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.92, 0.925, 0.94, 0.96),
                reduceTransparencyFill: SIMD4(0.935, 0.94, 0.955, 0.99)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 34, saturation: 1.80, brightness: -0.05, refraction: 0.10, noiseGrain: 0.014,
            luminosityFill: SIMD4(0.30, 0.32, 0.38, 0.14), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.095, 0.102, 0.125, 0.68), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.22), innerRimWidthPt: 0.85,
            outerRim: SIMD4(0, 0, 0, 0.52), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.13, 0.135, 0.155, 0.96),
            reduceTransparencyFill: SIMD4(0.11, 0.115, 0.135, 0.99)
        )
    }

    /// macOS Control Center outer shell (`blur 36pt`, `sat 1.95`, two-stage luminosity lift, dual `RimLayer`).
    public static func controlCenter(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 36, saturation: 1.95, brightness: 0.06, refraction: 0.16, noiseGrain: 0.013,
                luminosityFill: SIMD4(1, 1, 1, 0.30), luminosityBlend: .plusLighter,
                tintFill: SIMD4(0.95, 0.958, 0.972, 0.46), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.88), innerRimWidthPt: 1.0,
                outerRim: SIMD4(0, 0, 0, 0.16), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.93, 0.935, 0.948, 0.95),
                reduceTransparencyFill: SIMD4(0.94, 0.945, 0.958, 0.99)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 36, saturation: 1.95, brightness: -0.02, refraction: 0.16, noiseGrain: 0.015,
            luminosityFill: SIMD4(0.42, 0.44, 0.48, 0.18), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.13, 0.14, 0.168, 0.52), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.24), innerRimWidthPt: 1.0,
            outerRim: SIMD4(0, 0, 0, 0.46), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.155, 0.16, 0.182, 0.95),
            reduceTransparencyFill: SIMD4(0.135, 0.14, 0.16, 0.99)
        )
    }

    /// Nested Control Center module tile designed to sit *inside* `.controlCenter(isLight:)` with crisp dual-rim separation.
    public static func controlCenterNested(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 18, saturation: 1.60, brightness: 0.08, refraction: 0.08, noiseGrain: 0.008,
                luminosityFill: SIMD4(1, 1, 1, 0.36), luminosityBlend: .plusLighter,
                tintFill: SIMD4(1, 1, 1, 0.44), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.92), innerRimWidthPt: 0.85,
                outerRim: SIMD4(0, 0, 0, 0.14), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.96, 0.965, 0.975, 0.96),
                reduceTransparencyFill: SIMD4(0.97, 0.975, 0.985, 0.99)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 18, saturation: 1.65, brightness: 0.04, refraction: 0.08, noiseGrain: 0.010,
            luminosityFill: SIMD4(0.55, 0.58, 0.64, 0.20), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.24, 0.255, 0.295, 0.38), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.28), innerRimWidthPt: 0.85,
            outerRim: SIMD4(0, 0, 0, 0.38), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.21, 0.22, 0.245, 0.96),
            reduceTransparencyFill: SIMD4(0.19, 0.20, 0.225, 0.99)
        )
    }

    /// Hybrid Liquid Glass lens (`blur 16pt`, active edge refraction `0.72`, high specular inner rim).
    public static func liquidGlass(isLight: Bool = false) -> SurfaceMaterial {
        if isLight {
            return SurfaceMaterial(
                blurRadiusPt: 16, saturation: 1.55, brightness: 0.06, refraction: 0.72, noiseGrain: 0.006,
                luminosityFill: SIMD4(1, 1, 1, 0.24), luminosityBlend: .plusLighter,
                tintFill: SIMD4(0.97, 0.98, 1.0, 0.26), tintBlend: .normal,
                innerRim: SIMD4(1, 1, 1, 0.92), innerRimWidthPt: 1.0,
                outerRim: SIMD4(0, 0, 0, 0.16), outerRimWidthPt: 0.5,
                inactiveFill: SIMD4(0.935, 0.94, 0.952, 0.95),
                reduceTransparencyFill: SIMD4(0.945, 0.95, 0.962, 0.99)
            )
        }
        return SurfaceMaterial(
            blurRadiusPt: 16, saturation: 1.60, brightness: 0.02, refraction: 0.72, noiseGrain: 0.008,
            luminosityFill: SIMD4(0.45, 0.48, 0.54, 0.16), luminosityBlend: .plusLighter,
            tintFill: SIMD4(0.14, 0.155, 0.19, 0.32), tintBlend: .normal,
            innerRim: SIMD4(1, 1, 1, 0.34), innerRimWidthPt: 1.0,
            outerRim: SIMD4(0, 0, 0, 0.44), outerRimWidthPt: 0.5,
            inactiveFill: SIMD4(0.16, 0.165, 0.185, 0.95),
            reduceTransparencyFill: SIMD4(0.14, 0.145, 0.165, 0.99)
        )
    }

    // Convenience dark-default static properties for dot-syntax ergonomics (`.controlCenter`, `.liquidGlass`, etc.)
    public static let ultraThin = SurfaceMaterial.ultraThin(isLight: false)
    public static let thin = SurfaceMaterial.thin(isLight: false)
    public static let regular = SurfaceMaterial.regular(isLight: false)
    public static let thick = SurfaceMaterial.thick(isLight: false)
    public static let sidebar = SurfaceMaterial.sidebar(isLight: false)
    public static let popover = SurfaceMaterial.popover(isLight: false)
    public static let menu = SurfaceMaterial.menu(isLight: false)
    public static let hudWindow = SurfaceMaterial.hudWindow(isLight: false)
    public static let controlCenter = SurfaceMaterial.controlCenter(isLight: false)
    public static let controlCenterNested = SurfaceMaterial.controlCenterNested(isLight: false)
    public static let liquidGlass = SurfaceMaterial.liquidGlass(isLight: false)
}
