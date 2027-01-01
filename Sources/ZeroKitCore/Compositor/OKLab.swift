import Foundation
import simd

/// Björn Ottosson's OKLab perceptual color space conversion & interpolation (pure `ZeroKitCore`).
/// Eliminates muddy sRGB midpoints in ambient crossfades, gradients, and interactive hover shifts.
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
