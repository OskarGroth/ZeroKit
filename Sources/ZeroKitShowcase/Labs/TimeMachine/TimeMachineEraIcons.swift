import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd
import ZeroKitCore

extension Lab12TimeMachineDesktop {

    // MARK: - Shared Museum-Grade 6-Era Real `.icns` Icon Renderer (Desktop, Finder & Dock!)

    /// Maps each of the 6 macOS eras (`0...5`) to its archival icon year prefix in `Resources/EraIcons/`.
    private static let eraIconYears: [String] = ["1984", "1997", "2001", "2007", "2014", "2026"]

    /// Draws an authentic era-matched app icon using real archival `.icns`-derived transparent PNG textures
    /// from `Resources/EraIcons/era_<year>_<appKey>.png` (including 6 era-authentic Monolith Crystal emblems
    /// for `ZeroKit.app`), with smooth continuous crossfade between adjacent eras while scrubbing and
    /// nearest-neighbor crisp pixel rendering + 1-bit inversion in 1984.
    func drawEraAppIcon(
        ctx: RenderContext,
        rect ir: CGRect,
        appKey: String,
        fallbackSymbol: String,
        fallbackTint: SIMD4<Float>,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        opacity: Float,
        clipPt: CGRect,
        layer: RenderLayer,
        isSelected: Bool = false
    ) {
        guard opacity > 0.002 else { return }

        // Smooth continuous crossfade across the active era weights (at most 2 adjacent eras are non-zero!).
        let eraPairs: [(year: String, weight: Float, isPixelArt: Bool, invert: Bool)] = [
            ("1984", sw.w84, true, isSelected),
            ("1997", sw.w97, true, false),
            ("2001", sw.w01, false, false),
            ("2007", sw.w07, false, false),
            ("2014", sw.w14, false, false),
            ("2026", sw.w26, false, false)
        ]

        if let dev = iconDevice {
            var drewAnyTexture = false
            // Constant-alpha crossfade: when transitioning between two adjacent eras, draw the outgoing era
            // at full `opacity` underneath and smoothly cross-dissolve the incoming era over it (`weight * opacity`),
            // or blend symmetrically when both are partially weighted so silhouettes never dip translucent!
            let activePairs = eraPairs.filter { $0.weight > 0.004 }
            if activePairs.count == 2 {
                // Sort so lower-weight or outgoing sits smoothly blended with zero dark mid-fade seam
                let a = activePairs[0]
                let b = activePairs[1]
                if let texA = ShowcasePhotoLibrary.shared.eraIconTexture(eraYear: a.year, appKey: appKey, device: dev),
                   let texB = ShowcasePhotoLibrary.shared.eraIconTexture(eraYear: b.year, appKey: appKey, device: dev) {
                    // Single-pass dual-texture GPU morphological icon morph (`mediaMode == 5.0`):
                    // melts silhouettes cleanly into ONE shape (zero double-sticker edges like circle poking out behind squircle!)
                    let morphT = b.weight / max(0.0001, a.weight + b.weight)
                    ctx.addMorphingIconSprite(
                        ir,
                        textureA: texA,
                        textureB: texB,
                        morphT: morphT,
                        opacity: opacity,
                        invertA: a.invert,
                        invertB: b.invert,
                        nearestA: a.isPixelArt,
                        nearestB: b.isPixelArt,
                        clipPt: clipPt,
                        layer: layer
                    )
                    drewAnyTexture = true
                }
            }
            if !drewAnyTexture {
                for p in activePairs {
                    if let tex = ShowcasePhotoLibrary.shared.eraIconTexture(eraYear: p.year, appKey: appKey, device: dev) {
                        ctx.addIconSprite(
                            ir,
                            texture: tex,
                            opacity: min(1.0, p.weight) * opacity,
                            invert1Bit: p.invert,
                            nearestSampling: p.isPixelArt,
                            clipPt: clipPt,
                            layer: layer
                        )
                        drewAnyTexture = true
                    }
                }
            }
            if drewAnyTexture {
                return
            }
        }

        // Fallback if device is nil (e.g. unit test without MTLDevice)
        drawFallbackEraIcon(ctx: ctx, rect: ir, fallbackSymbol: fallbackSymbol, fallbackTint: fallbackTint, sw: sw, opacity: opacity, clipPt: clipPt, layer: layer, isSelected: isSelected)
    }

    /// Renders a genuine vertically-flipped, distance-fading mirror reflection of the real `.icns` icon
    /// directly onto the 2007 OS X Leopard 3D perspective glass Dock shelf!
    func drawEraAppIconReflection(
        ctx: RenderContext,
        rect reflR: CGRect,
        appKey: String,
        fallbackTint: SIMD4<Float>,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        reflectionOpacity: Float,
        clipPt: CGRect,
        layer: RenderLayer
    ) {
        guard reflectionOpacity > 0.005 else { return }

        if let dev = iconDevice {
            // Prefer exact 2007 Leopard `.icns` reflection (or crossfade with adjacent 2001/2014 during scrub!)
            let candidates: [(year: String, weight: Float)] = [
                ("2001", sw.w01),
                ("2007", sw.w07),
                ("2014", sw.w14)
            ]
            var drew = false
            for c in candidates where c.weight > 0.01 {
                if let tex = ShowcasePhotoLibrary.shared.eraIconTexture(eraYear: c.year, appKey: appKey, device: dev) {
                    ctx.addIconSprite(
                        reflR,
                        texture: tex,
                        opacity: min(1.0, c.weight) * reflectionOpacity,
                        flipY: true,
                        reflectionFade: 0.62,
                        clipPt: clipPt,
                        layer: layer
                    )
                    drew = true
                }
            }
            if drew { return }
        }

        ctx.addRect(
            reflR,
            radiusPt: 3,
            fill: SIMD4(fallbackTint.x, fallbackTint.y, fallbackTint.z, 0.30 * reflectionOpacity),
            fillBottom: SIMD4(fallbackTint.x, fallbackTint.y, fallbackTint.z, 0.0),
            clipPt: clipPt,
            layer: layer,
            bypassEraMorph: true
        )
    }

    private func drawFallbackEraIcon(
        ctx: RenderContext,
        rect ir: CGRect,
        fallbackSymbol: String,
        fallbackTint: SIMD4<Float>,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        opacity: Float,
        clipPt: CGRect,
        layer: RenderLayer,
        isSelected: Bool
    ) {
        let sz = min(ir.width, ir.height)
        let cr: Float = sw.w84 > 0.5 ? 0 : (sw.w97 > 0.5 ? 2.5 : Float(sz * 0.22))
        let fill = sw.w84 > 0.5 ? (isSelected ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(1, 1, 1, 1)) : fallbackTint
        let fg = sw.w84 > 0.5 ? (isSelected ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0, 0, 0, 1)) : SIMD4<Float>(1, 1, 1, 0.98)
        ctx.addRect(ir, radiusPt: cr, fill: fill, border: sw.w84 > 0.5 ? SIMD4(0, 0, 0, 1) : SIMD4(1, 1, 1, 0.28), borderWidthPt: sw.w84 > 0.5 ? 1.5 : 0.8, opacity: opacity, clipPt: clipPt, layer: layer, bypassEraMorph: true)
        ctx.drawSymbol(fallbackSymbol, centerXPt: Float(ir.midX), centerYPt: Float(ir.midY), pointSize: sz * 0.46, role: .semibold, color: fg, opacity: opacity, clipPt: clipPt, layer: layer)
    }
}
