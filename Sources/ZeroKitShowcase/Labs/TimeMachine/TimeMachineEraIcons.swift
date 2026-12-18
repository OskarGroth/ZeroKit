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
    /// from `Resources/EraIcons/era_<year>_<appKey>.png`, with smooth continuous crossfade between adjacent
    /// eras while scrubbing, nearest-neighbor crisp pixel rendering + 1-bit inversion in 1984, and bespoke
    /// era-authentic emblems for `ZeroKit.app`.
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

        // ZeroKit.app is our own app (not a historical Apple system binary) — render a crisp era-authentic emblem!
        if appKey == "zerokit" {
            drawZeroKitEraIcon(ctx: ctx, rect: ir, sw: sw, opacity: opacity, clipPt: clipPt, layer: layer, isSelected: isSelected)
            return
        }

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

        if appKey == "zerokit" {
            let cr = Float(min(reflR.width, reflR.height) * 0.20)
            ctx.addRect(
                reflR,
                radiusPt: cr,
                fill: SIMD4(0.14, 0.50, 0.98, 0.36 * reflectionOpacity),
                fillBottom: SIMD4(0.14, 0.50, 0.98, 0.0),
                clipPt: clipPt,
                layer: layer,
                bypassEraMorph: true
            )
            return
        }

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

    // MARK: - Bespoke Era-Authentic ZeroKit.app Emblem (1984 -> 2026)

    private func drawZeroKitEraIcon(
        ctx: RenderContext,
        rect ir: CGRect,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        opacity: Float,
        clipPt: CGRect,
        layer: RenderLayer,
        isSelected: Bool
    ) {
        let sz = min(ir.width, ir.height)

        // 1984 System 1 Susan Kare 1-bit stepped application diamond (crossfades cleanly with 1997!)
        if sw.w84 > 0.01 {
            let a84 = sw.w84 * opacity
            let ink = isSelected ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0, 0, 0, 1)
            let paper = isSelected ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(1, 1, 1, 1)
            let outline = SIMD4<Float>(0, 0, 0, 1)
            let steps = 5
            for s in 0..<steps {
                let frac = CGFloat(s) / CGFloat(steps - 1)
                let insetX = (1.0 - frac) * (sz * 0.34) + 2
                let bandH = (sz * 0.5) / CGFloat(steps)
                let topBand = CGRect(x: ir.minX + insetX, y: ir.minY + CGFloat(s) * bandH, width: sz - insetX * 2, height: bandH + 1)
                let botBand = CGRect(x: ir.minX + insetX, y: ir.maxY - CGFloat(s + 1) * bandH - 1, width: sz - insetX * 2, height: bandH + 1)
                ctx.addRect(topBand.offsetBy(dx: 1.5, dy: 1.5), fill: outline, opacity: a84, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                ctx.addRect(botBand.offsetBy(dx: 1.5, dy: 1.5), fill: outline, opacity: a84, clipPt: clipPt, layer: layer, bypassEraMorph: true)
            }
            for s in 0..<steps {
                let frac = CGFloat(s) / CGFloat(steps - 1)
                let insetX = (1.0 - frac) * (sz * 0.34) + 2
                let bandH = (sz * 0.5) / CGFloat(steps)
                let topBand = CGRect(x: ir.minX + insetX, y: ir.minY + CGFloat(s) * bandH, width: sz - insetX * 2, height: bandH + 1)
                let botBand = CGRect(x: ir.minX + insetX, y: ir.maxY - CGFloat(s + 1) * bandH - 1, width: sz - insetX * 2, height: bandH + 1)
                ctx.addRect(topBand, fill: outline, opacity: a84, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                ctx.addRect(botBand, fill: outline, opacity: a84, clipPt: clipPt, layer: layer, bypassEraMorph: true)
            }
            for s in 0..<steps {
                let frac = CGFloat(s) / CGFloat(steps - 1)
                let insetX = (1.0 - frac) * (sz * 0.34) + 3.5
                let bandH = (sz * 0.5) / CGFloat(steps)
                let topY = ir.minY + CGFloat(s) * bandH + (s == 0 ? 1.5 : 0)
                let botY = ir.maxY - CGFloat(s + 1) * bandH - 1
                let topH = bandH + 1 - (s == 0 ? 1.5 : 0)
                let botH = bandH + 1 - (s == 0 ? 1.5 : 0)
                if sz - insetX * 2 > 1 {
                    ctx.addRect(CGRect(x: ir.minX + insetX, y: topY, width: sz - insetX * 2, height: topH), fill: paper, opacity: a84, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                    ctx.addRect(CGRect(x: ir.minX + insetX, y: botY, width: sz - insetX * 2, height: botH), fill: paper, opacity: a84, clipPt: clipPt, layer: layer, bypassEraMorph: true)
                }
            }
            ctx.drawSymbol("bolt.fill", centerXPt: Float(ir.midX), centerYPt: Float(ir.midY), pointSize: sz * 0.42, role: .bold, color: ink, opacity: a84, clipPt: clipPt, layer: layer)
        }

        // 1997+ Era-Morphing ZeroKit Emblem (Platinum Bevel -> 2001 Glossy Aqua Orb -> 2007 Leopard Metallic -> 2014 Flat Circle -> 2026 Liquid Glass Squircle!)
        let modernVis = 1.0 - sw.w84
        guard modernVis > 0.01 else { return }
        let aMod = modernVis * opacity
        let wNorm = max(0.001, sw.w97 + sw.w01 + sw.w07 + sw.w14 + sw.w26)
        let n97 = sw.w97 / wNorm
        let n01 = sw.w01 / wNorm
        let n07 = sw.w07 / wNorm
        let n14 = sw.w14 / wNorm
        let n26 = sw.w26 / wNorm

        let inset = CGFloat(n26 * 0.08 + n14 * 0.04 + n01 * 0.04 + n07 * 0.04 + n97 * 0.08) * sz
        let box = ir.insetBy(dx: inset, dy: inset)
        let bsz = min(box.width, box.height)
        let cr = n97 * 2.5 + n01 * Float(bsz * 0.5) + n07 * Float(bsz * 0.22) + n14 * Float(bsz * 0.5) + n26 * Float(bsz * 0.24)

        let topFill = SIMD4<Float>(0.36, 0.36, 0.78, 1) * n97
            + SIMD4<Float>(0.14, 0.62, 1.0, 1) * n01
            + SIMD4<Float>(0.18, 0.54, 0.96, 1) * n07
            + SIMD4<Float>(0.10, 0.58, 1.0, 1) * n14
            + SIMD4<Float>(0.15, 0.56, 1.0, 1) * n26
        let botFill = SIMD4<Float>(0.24, 0.24, 0.58, 1) * n97
            + SIMD4<Float>(0.04, 0.32, 0.86, 1) * n01
            + SIMD4<Float>(0.06, 0.30, 0.76, 1) * n07
            + SIMD4<Float>(0.04, 0.42, 0.94, 1) * n14
            + SIMD4<Float>(0.04, 0.32, 0.88, 1) * n26

        if n97 > 0.5 {
            ctx.addRect(box.offsetBy(dx: 1.5, dy: 1.5), radiusPt: cr, fill: SIMD4(0, 0, 0, 0.28), opacity: aMod, clipPt: clipPt, layer: layer, bypassEraMorph: true)
        } else {
            ctx.addSoftShadow(box, radiusPt: cr, sigmaPt: 6.0, offsetYPt: 3.0, color: SIMD4(0, 0, 0, 0.30), opacity: aMod, clipPt: clipPt, layer: layer)
        }

        let borderCol = SIMD4<Float>(0.14, 0.14, 0.18, 1) * n97
            + SIMD4<Float>(1, 1, 1, 0.55) * (n01 + n07)
            + SIMD4<Float>(1, 1, 1, 0.25) * n14
            + SIMD4<Float>(1, 1, 1, 0.44) * n26
        let mat: Float = n97 > 0.45 ? 6.0 : (n07 > 0.45 ? 7.0 : 0.0)
        ctx.addRect(box, radiusPt: cr, fill: topFill, fillBottom: botFill, border: borderCol, borderWidthPt: n97 > 0.45 ? 1.15 : 0.85, opacity: aMod, continuous: n26 > 0.45, clipPt: clipPt, layer: layer, specialMaterial: mat, bypassEraMorph: true)

        // Glossy Aqua / Leopard specular meniscus
        let glossW = n01 * 0.48 + n07 * 0.30
        if glossW > 0.02 {
            let glossR = CGRect(x: box.minX + bsz * 0.14, y: box.minY + bsz * 0.06, width: box.width - bsz * 0.28, height: box.height * 0.42)
            ctx.addRect(glossR, radiusPt: Float(glossR.height * 0.5), fill: SIMD4(1, 1, 1, glossW), fillBottom: SIMD4(1, 1, 1, 0.02), opacity: aMod, clipPt: clipPt, layer: layer, bypassEraMorph: true)
        }

        // 2026 Liquid Glass subtle top sheen & inner specular rim
        if n26 > 0.05 {
            let sheen = CGRect(x: box.minX + 1.5, y: box.minY + 1.2, width: box.width - 3, height: box.height * 0.28)
            ctx.addRect(sheen, radiusPt: max(2, cr * 0.72), fill: SIMD4(1, 1, 1, 0.20 * n26), fillBottom: SIMD4(1, 1, 1, 0.0), opacity: aMod, clipPt: box.intersection(clipPt), layer: layer, bypassEraMorph: true)
            ctx.addRect(box.insetBy(dx: 0.9, dy: 0.9), radiusPt: max(1, cr - 0.9), fill: .zero, border: SIMD4(1, 1, 1, 0.38 * n26), borderWidthPt: 0.85, opacity: aMod, continuous: true, clipPt: clipPt, layer: layer, bypassEraMorph: true)
        }

        ctx.drawSymbol("bolt.fill", centerXPt: Float(box.midX), centerYPt: Float(box.midY), pointSize: bsz * 0.48, role: .bold, color: SIMD4(1, 1, 1, 0.98), opacity: aMod, clipPt: clipPt, layer: layer)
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
