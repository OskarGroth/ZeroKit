import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd
import ZeroKitCore

extension Lab12TimeMachineDesktop {

    // MARK: - 100% Seamless Continuous 6-Era Magnifying Dock
    // Zero hard pops across:
    //   1984 System 1 (Desktop Trash only)
    //   -> 1997 Mac OS 8 Platinum (Bottom-Left Control Strip sliding up smoothly)
    //   -> 2001 OS X Aqua (Flush translucent white horizontal pinstripe Dock + black triangle indicator)
    //   -> 2007 OS X Leopard (Flush 3D perspective mirror glass shelf + real flipped `.icns` reflections + angled crosswalk dashes + glowing cyan LED orbs)
    //   -> 2014 OS X Yosemite (Flush 2D frosted light translucent glass slab + crisp dark dot indicator)
    //   -> 2026 Liquid Glass (Floating continuous-corner calibrated Liquid Glass capsule)

    func buildDock(
        ctx: RenderContext,
        deskR: CGRect,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        hoveredID: String?
    ) {
        let uiScale = min(1.0, max(0.72, min(deskR.width / 1000.0, deskR.height / 560.0)))

        // 1. 1997 Mac OS 8 Platinum Bottom-Left Control Strip — slides horizontally out of left edge like real Mac OS 8!
        if sw.w97 > 0.02 {
            let csW: CGFloat = 296.0 * uiScale
            let csH: CGFloat = 28.0 * uiScale
            let slideX = -CGFloat(1.0 - sw.w97) * (csW + 12.0)
            let csR = CGRect(x: deskR.minX + slideX, y: deskR.maxY - csH, width: csW, height: csH)
            if sw.w97 > 0.5 {
                dockBarRect = csR
                dockIconCentersX = []
            }
            ctx.addRect(csR, radiusPt: 0, fill: SIMD4(0.865, 0.865, 0.875, 1), border: SIMD4(0.14, 0.14, 0.16, 1), borderWidthPt: 1.0, opacity: sw.w97, clipPt: deskR, layer: .overlay, specialMaterial: 6.0, bypassEraMorph: true)
            // Classic Platinum rounded pull-tab on right end of Control Strip
            let tabR = CGRect(x: csR.maxX - 11 * uiScale, y: csR.minY + 2, width: 10 * uiScale, height: csH - 4)
            ctx.addRect(tabR, radiusPt: Float(4.5 * uiScale), fill: SIMD4(0.80, 0.80, 0.84, 1), border: SIMD4(0.24, 0.24, 0.28, 0.92), borderWidthPt: 0.85, opacity: sw.w97, clipPt: deskR, layer: .overlay, specialMaterial: 6.0, bypassEraMorph: true)

            let stripItems: [(String, String, String)] = [
                ("tm_cs_finder", "face.smiling", "Finder"),
                ("tm_cs_zerokit", "bolt.fill", "ZeroKit.app"),
                ("tm_cs_prefs", "gearshape.fill", "Control Panel"),
                ("tm_cs_sound", "speaker.wave.2.fill", "Sound"),
                ("tm_cs_monitors", "display", "Monitors"),
                ("tm_cs_power", "battery.100", "Power")
            ]
            let cellStep = (csW - 18 * uiScale) / CGFloat(stripItems.count)
            for (i, item) in stripItems.enumerated() {
                let sr = CGRect(x: csR.minX + 5 + CGFloat(i) * cellStep, y: csR.minY + 3, width: cellStep - 3, height: csH - 6)
                ctx.addRect(sr, radiusPt: 1, fill: SIMD4(0.84, 0.84, 0.86, 1), border: SIMD4(0.45, 0.45, 0.48, 0.7), borderWidthPt: 0.75, opacity: sw.w97, clipPt: deskR, layer: .overlay, specialMaterial: 6.0, bypassEraMorph: true)
                ctx.drawSymbol(item.1, centerXPt: Float(sr.midX), centerYPt: Float(sr.midY), pointSize: 12.0 * uiScale, role: .semibold, color: item.0 == "tm_cs_zerokit" ? SIMD4(0.14, 0.42, 0.90, 0.98) : SIMD4(0.08, 0.08, 0.12, 0.96), opacity: sw.w97, clipPt: deskR, layer: .overlay)
                if sw.w97 > 0.45 {
                    ctx.registerHit(HitRegion(id: item.0, rectPt: sr, clipRectPt: deskR, zOrder: 150, role: .button, label: item.2))
                }
            }
        }

        // 2. 2001+ Interactive Magnifying Dock — smoothly rises from bottom edge as `dockVis` climbs from 0 -> 1!
        let dockVis = max(0.0, min(1.0, sw.w01 + sw.w07 + sw.w14 + sw.w26))
        guard dockVis > 0.01 else {
            if sw.w97 <= 0.5 {
                dockBarRect = .zero
                dockIconCentersX = []
            }
            return
        }

        // Normalize weights across the 4 Dock eras so shelf materials & indicators crossfade with ZERO pops!
        let dNorm = max(0.001, dockVis)
        let d01 = sw.w01 / dNorm
        let d07 = sw.w07 / dNorm
        let d14 = sw.w14 / dNorm
        let d26 = sw.w26 / dNorm

        let apps: [(id: String, key: String, name: String, sym: String, col: SIMD4<Float>, running: Bool)] = [
            ("tm_dock_0", "finder", "Finder", "face.smiling.inverse", SIMD4(0.14, 0.56, 0.98, 1), finderVisible),
            ("tm_dock_zerokit", "zerokit", "ZeroKit", "bolt.fill", SIMD4(0.12, 0.48, 0.98, 1), aboutVisible),
            ("tm_dock_1", "settings", "Settings", "gearshape.fill", SIMD4(0.54, 0.56, 0.60, 1), settingsVisible),
            ("tm_dock_2", "safari", "Safari", "safari.fill", SIMD4(0.12, 0.62, 0.96, 1), false),
            ("tm_dock_3", "notes", "Notes", "note.text", SIMD4(0.96, 0.72, 0.14, 1), false),
            ("tm_dock_4", "terminal", "Terminal", "terminal.fill", SIMD4(0.16, 0.18, 0.22, 1), false),
            ("tm_dock_5", "trash", "Trash", "trash.fill", SIMD4(0.72, 0.75, 0.80, 1), false)
        ]

        let baseIcon: CGFloat = 42.0 * uiScale
        let iconGap: CGFloat = 9.0 * uiScale
        let dividerPad: CGFloat = 14.0 * uiScale
        let sidePad: CGFloat = 14.0 * uiScale

        var iconSizes: [CGFloat] = []
        iconSizes.reserveCapacity(apps.count)
        var sumIconWidths: CGFloat = 0
        for i in 0..<apps.count {
            let sc = CGFloat(dockIconScales[min(i, dockIconScales.count - 1)])
            let sz = baseIcon * sc
            iconSizes.append(sz)
            sumIconWidths += sz
        }

        let dockW = min(deskR.width - 28, sumIconWidths + CGFloat(apps.count - 1) * iconGap + dividerPad + sidePad * 2)
        let dockH: CGFloat = 58.0 * uiScale

        // Smooth continuous elevation & slide-in:
        // - 2001 Aqua, 2007 Leopard, 2014 Yosemite: FLUSH to bottom edge (0pt gap, matching all 3 real references!)
        // - 2026 Liquid Glass: smoothly floats 10pt above the bottom edge!
        let floatGap = CGFloat(d26) * 10.0 * uiScale
        let slideInY = CGFloat(1.0 - dockVis) * 52.0 * uiScale
        let dockY = deskR.maxY - dockH - floatGap + slideInY
        let dockR = CGRect(x: deskR.midX - dockW * 0.5, y: dockY, width: dockW, height: dockH)
        if dockVis >= 0.45 {
            dockBarRect = dockR
        }

        // --- CONTINUOUSLY BLENDED DOCK SHELF LAYERS (ZERO HARD CUTS!) ---

        // Layer A: 2001 OS X Aqua Flush Translucent White Horizontal Pinstripe Shelf (match ref_2001_puma.png!)
        if d01 > 0.005 {
            let a01 = d01 * dockVis
            let aquaDockR = CGRect(x: dockR.minX - 6, y: dockR.minY + 4 * uiScale, width: dockR.width + 12, height: dockH - 4 * uiScale)
            ctx.addRect(aquaDockR, radiusPt: 0, fill: SIMD4(0.95, 0.97, 1.0, 0.56 * a01), fillBottom: SIMD4(0.86, 0.90, 0.96, 0.68 * a01), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
            // Subtle authentic horizontal Aqua pinstripes across Dock strip
            var py = aquaDockR.minY + 2
            while py < aquaDockR.maxY - 1 {
                ctx.addRect(CGRect(x: aquaDockR.minX + 1, y: py, width: aquaDockR.width - 2, height: 1.0), fill: SIMD4(1, 1, 1, 0.24 * a01), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                py += 3.0
            }
            // Crisp 1px bright white rim on Top, Left, and Right edges ONLY (flush bottom!)
            ctx.addRect(CGRect(x: aquaDockR.minX, y: aquaDockR.minY, width: aquaDockR.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.82 * a01), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
            ctx.addRect(CGRect(x: aquaDockR.minX, y: aquaDockR.minY, width: 1.0, height: aquaDockR.height), fill: SIMD4(1, 1, 1, 0.72 * a01), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
            ctx.addRect(CGRect(x: aquaDockR.maxX - 1, y: aquaDockR.minY, width: 1.0, height: aquaDockR.height), fill: SIMD4(1, 1, 1, 0.72 * a01), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
        }

        // Layer B: 2007 OS X Leopard 3D Perspective Mirror Glass Table + Realistic Smoked Front Glass Bezel (match ref_2007_leopard.png!)
        if d07 > 0.005 {
            let a07 = d07 * dockVis
            // Blend width smoothly by d07^2 so zero stepped double outline during 2.5 / 3.5 scrub!
            let shelfExpand = 26.0 * uiScale * CGFloat(d07 * d07)
            let shelfR = CGRect(x: dockR.minX - shelfExpand, y: dockR.minY + 20 * uiScale, width: dockR.width + shelfExpand * 2, height: dockH - 20 * uiScale)
            ctx.addRect(shelfR, radiusPt: 1, fill: SIMD4(0.76, 0.78, 0.82, 1), opacity: a07, clipPt: deskR, layer: .overlay, specialMaterial: 9.0, specialStrength: d07, bypassEraMorph: true)
        }

        // Layer C+D: Single unified morphing glass silhouette across 2014 Yosemite flush slab -> 2026 Floating Liquid Glass capsule (ZERO double shelf edge at 4.5!)
        let modernW = (d14 + d26) * dockVis
        if modernW > 0.005 {
            let t26 = d26 / max(0.001, d14 + d26)
            let flushExt = CGFloat(1.0 - t26) * 8.0 * uiScale
            let topInset = CGFloat(1.0 - t26) * 3.0 * uiScale
            let sideExt = CGFloat(1.0 - t26) * 2.0
            let morphR = CGRect(x: dockR.minX - sideExt, y: dockR.minY + topInset, width: dockR.width + sideExt * 2, height: dockR.height - topInset + flushExt)
            let morphRad = Float((5.0 * (1.0 - t26) + 18.0 * t26)) * Float(uiScale)
            if t26 > 0.02 {
                ctx.addSoftShadow(morphR, radiusPt: morphRad, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.34), opacity: t26 * modernW, clipPt: deskR, layer: .overlay)
            }
            if t26 >= 0.995 {
                ctx.addLiquidGlass(morphR, radiusPt: morphRad, opacity: modernW, clipPt: deskR, layer: .overlay)
            } else {
                // Smoothly blend Yosemite light frosted tint -> 2026 Liquid Glass tint on ONE unified rect!
                let tint = SIMD4<Float>(0.92, 0.93, 0.96, 0.56 * (1.0 - t26))
                let bord = SIMD4<Float>(1, 1, 1, 0.65 * (1.0 - t26) + 0.16 * t26)
                ctx.addLiquidGlass(morphR, radiusPt: morphRad, tint: tint, border: bord, borderWidthPt: 0.75, opacity: modernW, clipPt: deskR, layer: .overlay)
            }
        }

        // --- DOCK ICONS, REAL `.icns` LEOPARD MIRROR REFLECTIONS, SEAMLESS DIVIDER & RUNNING INDICATORS ---

        let totalInnerW = sumIconWidths + CGFloat(apps.count - 1) * iconGap + dividerPad
        var curX = dockR.midX - totalInnerW * 0.5
        var centersX: [Float] = []
        centersX.reserveCapacity(apps.count)

        for (i, app) in apps.enumerated() {
            // Divider before Trash: seamlessly crossfade straight vertical hairline & 2007 Leopard angled crosswalk dashes!
            if i == apps.count - 1 {
                let divX = curX + dividerPad * 0.35
                let straightW = (1.0 - d07) * dockVis
                if straightW > 0.01 {
                    let divCol: SIMD4<Float> = (d01 > 0.5 || d14 > 0.5)
                        ? SIMD4<Float>(0.24, 0.26, 0.30, 0.48 * straightW)
                        : SIMD4<Float>(1, 1, 1, 0.38 * straightW)
                    ctx.addRect(CGRect(x: divX, y: dockR.minY + 11 * uiScale, width: 1.0, height: dockH - 22 * uiScale), fill: divCol, clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                }
                let crossW = d07 * dockVis
                if crossW > 0.01 {
                    // Authentic 2007 Leopard 6-dash perspective crosswalk widening toward viewer!
                    let shelfTopY = dockR.minY + 21.5 * uiScale
                    let shelfBotY = dockR.maxY - 6.5 * uiScale
                    for d in 0..<6 {
                        let t = CGFloat(d) / 5.0
                        let dy = shelfTopY + t * (shelfBotY - shelfTopY - 2.6 * uiScale)
                        let dx = divX + (t - 0.32) * 5.2 * uiScale
                        let dw = (2.2 + t * 2.4) * uiScale
                        let dh = (1.6 + t * 1.4) * uiScale
                        ctx.addRect(CGRect(x: dx, y: dy, width: dw, height: dh), radiusPt: 0.4, fill: SIMD4(0.96, 0.98, 1.0, (0.38 + Float(t) * 0.52) * crossW), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                    }
                }
                curX += dividerPad
            }

            let sc = CGFloat(dockIconScales[min(i, dockIconScales.count - 1)])
            let sz = iconSizes[i]
            let cx = curX + sz * 0.5
            centersX.append(Float(cx))

            // Smooth icon baseline: slightly higher in Leopard so full mirrored reflection shines beneath on the glass table!
            let baseOffset = CGFloat(9.5 * (1.0 - d07) + 12.5 * d07) * uiScale
            let baseBottomY = dockR.maxY - baseOffset
            let lift = (sc - 1.0) * 14.0 * uiScale
            let ir = CGRect(x: curX, y: baseBottomY - sz - lift, width: sz, height: sz)

            // 2007 Leopard REAL vertically flipped `.icns` mirror reflection on the 3D glass table!
            if d07 > 0.01 {
                let reflH = min(19.0 * uiScale, sz * 0.44)
                let reflR = CGRect(x: ir.minX, y: baseBottomY + 0.5 + lift * 0.25, width: sz, height: reflH)
                let reflClip = CGRect(x: dockR.minX - 24 * uiScale, y: baseBottomY, width: dockR.width + 48 * uiScale, height: max(2, dockR.maxY - baseBottomY - 4.8 * uiScale)).intersection(deskR)
                drawEraAppIconReflection(
                    ctx: ctx,
                    rect: reflR,
                    appKey: app.key,
                    fallbackTint: app.col,
                    sw: sw,
                    reflectionOpacity: min(1.0, d07 * dockVis * 1.55),
                    clipPt: reflClip,
                    layer: .overlay
                )
            }

            drawEraAppIcon(
                ctx: ctx,
                rect: ir,
                appKey: app.key,
                fallbackSymbol: app.sym,
                fallbackTint: app.col,
                sw: sw,
                opacity: dockVis,
                clipPt: deskR,
                layer: .overlay
            )

            // Smoothly Crossfading Active App Running Indicators (ZERO snap or muddy overlap at 2.5!)
            if app.running {
                if d01 > 0.01 {
                    ctx.drawSymbol("arrowtriangle.up.fill", centerXPt: Float(cx), centerYPt: Float(dockR.maxY - 4.0 * uiScale), pointSize: 6.5 * uiScale, role: .bold, color: SIMD4(0.03, 0.04, 0.06, 0.94), opacity: d01 * d01 * dockVis, clipPt: deskR, layer: .overlay)
                }
                if d07 > 0.01 {
                    let aLed = d07 * d07 * dockVis
                    let ledY = dockR.maxY - 3.6 * uiScale
                    ctx.addRect(CGRect(x: cx - 9.0 * uiScale, y: ledY - 3.2 * uiScale, width: 18 * uiScale, height: 6.4 * uiScale), radiusPt: Float(3.2 * uiScale), fill: SIMD4(0.18, 0.78, 1.0, 0.56 * aLed), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                    ctx.addRect(CGRect(x: cx - 5.0 * uiScale, y: ledY - 2.2 * uiScale, width: 10 * uiScale, height: 4.4 * uiScale), radiusPt: Float(2.2 * uiScale), fill: SIMD4(0.48, 0.90, 1.0, 0.88 * aLed), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                    ctx.addRect(CGRect(x: cx - 2.6 * uiScale, y: ledY - 1.4 * uiScale, width: 5.2 * uiScale, height: 2.8 * uiScale), radiusPt: Float(1.4 * uiScale), fill: SIMD4(0.96, 1.0, 1.0, 1.0 * aLed), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                }
                if d14 > 0.01 {
                    // Authentic 2014 Yosemite crisp small dark dot right beneath running app!
                    ctx.addRect(CGRect(x: cx - 2.0 * uiScale, y: dockR.maxY - 5.2 * uiScale, width: 4.0 * uiScale, height: 4.0 * uiScale), radiusPt: Float(2.0 * uiScale), fill: SIMD4(0.10, 0.11, 0.14, 0.88 * d14 * dockVis), clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                }
                if d26 > 0.01 {
                    ctx.addRect(CGRect(x: cx - 2.2 * uiScale, y: dockR.maxY - 6.2 * uiScale, width: 4.4 * uiScale, height: 4.4 * uiScale), radiusPt: Float(2.2 * uiScale), fill: ctx.palette.textPrimary, opacity: d26 * dockVis * 0.88, clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                }
            }

            // Hover Tooltip Pill
            if hoveredID == app.id && dockVis > 0.45 {
                let tw = CGFloat(ctx.atlas.measureWidth(text: app.name, role: .semibold, sizePt: 11)) + 16
                let tipR = CGRect(x: cx - tw * 0.5, y: ir.minY - 26, width: tw, height: 20)
                ctx.addRect(tipR, radiusPt: 6, fill: SIMD4(0.12, 0.13, 0.16, 0.88), border: SIMD4(1, 1, 1, 0.18), borderWidthPt: 0.6, clipPt: deskR, layer: .overlay, bypassEraMorph: true)
                ctx.drawText(app.name, xPt: Float(tipR.minX + 8), yPt: Float(tipR.minY + 3), role: .semibold, sizePt: 11, color: SIMD4(1, 1, 1, 0.98), clipPt: deskR, layer: .overlay)
            }

            if dockVis > 0.45 {
                ctx.registerHit(HitRegion(id: app.id, rectPt: CGRect(x: ir.minX - iconGap * 0.5, y: ir.minY - 6, width: sz + iconGap, height: dockR.maxY - ir.minY + 8), clipRectPt: deskR, zOrder: 160, role: .button, label: app.name))
            }
            curX += sz + iconGap
        }
        dockIconCentersX = centersX
    }
}
