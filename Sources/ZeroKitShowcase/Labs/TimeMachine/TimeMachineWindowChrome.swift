import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI

extension Lab12TimeMachineDesktop {
    // MARK: - Shared Era-Authentic Window Frame & Titlebar (100% Continuous Weight-Driven Morphing)

    @inline(__always)
    private func tmHex(_ hex: UInt32, _ a: Float = 1) -> SIMD4<Float> {
        SIMD4<Float>(
            Float((hex >> 16) & 0xFF) / 255.0,
            Float((hex >> 8) & 0xFF) / 255.0,
            Float(hex & 0xFF) / 255.0,
            a
        )
    }

    @inline(__always)
    private func tmWithAlpha(_ c: SIMD4<Float>, _ mul: Float) -> SIMD4<Float> {
        SIMD4<Float>(c.x, c.y, c.z, c.w * max(0, min(1, mul)))
    }

    func drawEraWindowFrame(
        ctx: RenderContext,
        rect: CGRect,
        deskClip: CGRect,
        title: String,
        titlebarHitID: String,
        closeID: String,
        minID: String,
        zoomID: String,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        isActive: Bool,
        isUtilityDialog: Bool = false,
        hasUnifiedToolbar: Bool = false,
        sidebarWidth: CGFloat = 0,
        layer: RenderLayer,
        zBase: Int
    ) -> CGRect {
        let w84 = sw.w84
        let w97 = sw.w97
        let w01 = sw.w01
        let w07 = sw.w07 + sw.w12
        let w14 = sw.w14
        let w26 = sw.w26
        let wClassic = w84 + w97
        let wModern = w01 + w07 + w14 + w26
        let wOpaque = w84 + w97 + w01 + w07 + w14

        // Authentic per-era window corner radii & macOS 27 proportions:
        // Finder: 18pt corner radius + 36pt unified titlebar + full-height attached sidebar flush to left/top/bottom
        // with a crisp 0.5pt vertical divider, 10pt traffic lights at startX=13, 20pt toolbar controls!
        // Settings/Utility: 15pt corner radius + 30pt titlebar + 10pt traffic lights at startX=10 -> center (15, 15)!
        let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
        let rad26: Float = (hasUnifiedToolbar ? 18.0 : 15.0) * uiScale
        let topR: Float = (5.0 * w01 + 5.0 * w07 + 5.5 * w14) * uiScale + rad26 * w26
        let botR: Float = (5.5 * w14) * uiScale + rad26 * w26
        let titleH26: Float = hasUnifiedToolbar ? 36.0 : 30.0
        let titleH: CGFloat = CGFloat(20.0 * w84 + 22.0 * w97 + 22.0 * w01 + 22.0 * w07 + 22.0 * w14 + titleH26 * w26)

        let black = SIMD4<Float>(0, 0, 0, 1)
        let white = SIMD4<Float>(1, 1, 1, 1)
        let platinum = isActive ? tmHex(0xCCCCCC) : tmHex(0xDDDDDD)
        let shade97 = isActive ? tmHex(0x88888E) : tmHex(0xA4A4AA)

        // MARK: 1. Continuous Drop Shadow (locked modern chrome prevents double-morphing shadows!)
        let hardShadowA = 1.0 * w84 + 0.55 * w97
        if hardShadowA > 0.005 {
            let hsCol = SIMD4<Float>(0, 0, 0, hardShadowA)
            let shW: CGFloat = CGFloat(1.0 * (w84 / max(0.001, wClassic)) + 1.0 * (w97 / max(0.001, wClassic)))
            ctx.addRect(CGRect(x: rect.maxX, y: rect.minY + shW, width: shW, height: rect.height), fill: hsCol, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: rect.minX + shW, y: rect.maxY, width: rect.width, height: shW), fill: hsCol, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
        }
        if wModern > 0.005 {
            let invM = 1.0 / wModern
            let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
            let s1: Float = isActive
                ? (22.0 * m01 + 26.0 * m07 + 24.0 * m14 + 26.0 * m26)
                : (12.0 * m01 + 13.0 * m07 + 14.0 * m14 + 14.0 * m26)
            let oy1: Float = isActive
                ? (10.0 * m01 + 14.0 * m07 + 12.0 * m14 + 12.0 * m26)
                : (5.0 * m01 + 6.0 * m07 + 6.0 * m14 + 6.0 * m26)
            let a26Primary: Float = isActive ? (ctx.hostIsLightMode ? 0.26 : 0.48) : (ctx.hostIsLightMode ? 0.14 : 0.30)
            let a1: Float = (isActive
                ? (0.56 * m01 + 0.56 * m07 + 0.45 * m14 + a26Primary * m26)
                : (0.28 * m01 + 0.30 * m07 + 0.20 * m14 + a26Primary * m26)) * wModern
            ctx.withLockedModernChrome {
                ctx.addSoftShadow(rect, radiusPt: topR, sigmaPt: s1, offsetYPt: oy1, color: SIMD4(0, 0, 0, a1), clipPt: deskClip, layer: layer)
                // Crisp tight contact shadow on ALL modern eras (2001..2026)
                let s2: Float = (isActive ? 5.0 : 2.5) * m01 + 3.0 * m07 + 1.5 * m14 + 1.5 * m26
                let oy2: Float = (isActive ? 2.5 : 1.0) * m01 + 1.5 * m07 + 0.5 * m14 + 0.5 * m26
                let a2: Float = ((isActive ? 0.28 : 0.14) * m01 + (isActive ? 0.30 : 0.16) * m07 + 0.18 * m14 + (isActive ? 0.22 : 0.16) * m26) * wModern
                ctx.addSoftShadow(rect, radiusPt: topR, sigmaPt: s2, offsetYPt: oy2, color: SIMD4(0, 0, 0, a2), clipPt: deskClip, layer: layer)
            }
        }

        let tbR = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: titleH)
        let tbClip = tbR.intersection(deskClip)
        let insetW: CGFloat = CGFloat(4.0 * w97).rounded()
        let contentR = CGRect(
            x: rect.minX + insetW,
            y: tbR.maxY,
            width: max(40, rect.width - insetW * 2),
            height: max(40, rect.maxY - insetW - tbR.maxY)
        )

        // MARK: 2. Continuous Window Body + Titlebar Backgrounds
        let yosIsDark = !ctx.hostIsLightMode
        let bodyIsDark26 = !ctx.hostIsLightMode

        if w26 > 0.005 {
            // 2014 -> 2026 continuous morph: topR == botR across [4.0, 5.0], so Mode 8 smoothly blends
            // Yosemite (#F6F6F6 Light / #242529 Dark) into live-reversed macOS 27.2 CUIWindowFrameLayer!
            let blend14: Float = w14 / max(0.001, w14 + w26)
            let blendTint: SIMD4<Float>? = blend14 > 0.005 ? (yosIsDark ? tmHex(0x242529, blend14) : tmHex(0xF6F6F6, blend14)) : nil
            let rim14 = yosIsDark
                ? SIMD4<Float>(1, 1, 1, isActive ? 0.16 : 0.11)
                : SIMD4<Float>(0, 0, 0, isActive ? 0.24 : 0.16)
            let rim26 = bodyIsDark26 ? SIMD4<Float>(1, 1, 1, 0.14) : SIMD4<Float>(0, 0, 0, 0.09)
            let outerRim = lerpColor(rim26, rim14, blend14)
            ctx.addAppleWindowMaterial(
                rect,
                radiusPt: topR,
                variant: .windowBackground,
                tint: blendTint,
                border: outerRim,
                borderWidthPt: 0.75,
                continuous: false,
                clipPt: deskClip,
                layer: layer
            )
        } else if wOpaque > 0.005 {
            // 1984 -> 2014 continuous opaque window body with smoothly morphing topR / botR!
            // Note: for 2014 Finder (`sidebarWidth > 10`), clip the opaque lower body to `x >= rect.minX + sidebarWidth`
            // so the Yosemite sidebar shows REAL behind-window NSVisualEffectView wallpaper vibrancy!
            let invO = 1.0 / wOpaque
            let o84 = w84 * invO, o97 = w97 * invO, o01 = w01 * invO, o07 = w07 * invO, o14 = w14 * invO

            let bodyBg = white * o84
                + platinum * o97
                + tmHex(0xF6F6F8) * o01
                + tmHex(0xEDEDED) * o07
                + (yosIsDark ? tmHex(0x242529) : tmHex(0xF6F6F6)) * o14
            let rimCol = black * o84
                + black * o97
                + SIMD4<Float>(0.36, 0.38, 0.42, 0.55) * o01
                + SIMD4<Float>(0, 0, 0, isActive ? 0.42 : 0.26) * o07
                + (yosIsDark ? SIMD4<Float>(1, 1, 1, isActive ? 0.16 : 0.11) : SIMD4<Float>(0, 0, 0, isActive ? 0.24 : 0.16)) * o14
            let rimW: Float = 1.0 * o84 + 1.0 * o97 + 0.75 * o01 + 0.75 * o07 + 0.65 * o14

            let yosVibrancySb = (w14 > 0.01 && sidebarWidth > 10)
            let bodyStartX = yosVibrancySb ? (rect.minX + sidebarWidth) : rect.minX
            let lowerClip = CGRect(x: bodyStartX, y: tbR.maxY - 1, width: max(0, rect.maxX - bodyStartX), height: max(0, rect.maxY - tbR.maxY + 1)).intersection(deskClip)
            if !lowerClip.isNull && lowerClip.height > 0 {
                let lowerShape = CGRect(
                    x: rect.minX,
                    y: tbR.maxY - CGFloat(botR) * 2 - 4,
                    width: rect.width,
                    height: max(10, rect.maxY - tbR.maxY + CGFloat(botR) * 2 + 4)
                )
                ctx.addRect(lowerShape, radiusPt: botR, fill: bodyBg, border: rimCol, borderWidthPt: rimW, clipPt: lowerClip, layer: layer, bypassStyleTransform: true)
            }
            if yosVibrancySb && w14 < 0.99 {
                // Uniformly fade the full-width sidebar backing across 3.0 -> 4.0 so ZERO vertical mid-sidebar seam appears at 3.5!
                let sbBodyClip = CGRect(x: rect.minX, y: tbR.maxY - 1, width: sidebarWidth, height: max(0, rect.maxY - tbR.maxY + 1)).intersection(deskClip)
                let lowerShape = CGRect(x: rect.minX, y: tbR.maxY - CGFloat(botR) * 2 - 4, width: rect.width, height: max(10, rect.maxY - tbR.maxY + CGFloat(botR) * 2 + 4))
                ctx.addRect(lowerShape, radiusPt: botR, fill: bodyBg, border: rimCol, borderWidthPt: rimW, opacity: 1.0 - w14, clipPt: sbBodyClip, layer: layer, bypassStyleTransform: true)
            }

            // Note: 1997 Mac OS 8 Platinum 3D outer frame bevels & recessed content well are drawn AFTER the titlebar fill
            // in Section 3 so the titlebar never overwrites the continuous 1px white top/left bevel or the top recessed well border!
        }

        // MARK: 3. Continuous Titlebar Material (1984 -> 1997 -> 2001 -> 2007 Leopard Aluminum -> 2014 Yosemite -> fades into 2026)
        if wOpaque > 0.005 {
            let invO = 1.0 / wOpaque
            let o84 = w84 * invO, o97 = w97 * invO, o01 = w01 * invO, o07 = w07 * invO, o14 = w14 * invO

            // Authentic OS X 10.6 Snow Leopard luminous satin silver (#E3E3E3 -> #D0D0D0 unified / #E5E5E5 -> #C6C6C6 standard) vs bright inactive (#F3F3F3 -> #E6E6E6)
            let top07 = isActive ? (hasUnifiedToolbar ? tmHex(0xE3E3E3) : tmHex(0xE5E5E5)) : tmHex(0xF3F3F3)
            let bot07 = isActive ? (hasUnifiedToolbar ? tmHex(0xD0D0D0) : tmHex(0xC6C6C6)) : tmHex(0xE6E6E6)
            let top14 = yosIsDark
                ? (isActive ? tmHex(0x36373C) : tmHex(0x2D2E33))
                : (isActive ? tmHex(0xECECEE) : tmHex(0xF5F5F7))
            let bot14 = yosIsDark
                ? (isActive ? (hasUnifiedToolbar ? tmHex(0x323338) : tmHex(0x2B2C31)) : tmHex(0x2D2E33))
                : (isActive ? (hasUnifiedToolbar ? tmHex(0xE4E4E8) : tmHex(0xDCDCE0)) : tmHex(0xF5F5F7))

            var tbTop: SIMD4<Float> = white * o84
            tbTop += platinum * o97
            tbTop += tmHex(0xFAFAFB) * o01
            tbTop += top07 * o07
            tbTop += top14 * o14
            var tbBot: SIMD4<Float> = white * o84
            tbBot += platinum * o97
            tbBot += tmHex(0xFAFAFB) * o01
            tbBot += bot07 * o07
            tbBot += bot14 * o14
            let rim07 = SIMD4<Float>(0, 0, 0, isActive ? 0.42 : 0.26)
            let rim14 = yosIsDark ? SIMD4<Float>(1, 1, 1, isActive ? 0.16 : 0.11) : SIMD4<Float>(0, 0, 0, isActive ? 0.24 : 0.16)
            var tbRim: SIMD4<Float> = black * o84
            tbRim += black * o97
            tbRim += SIMD4<Float>(0.36, 0.38, 0.42, 0.55) * o01
            tbRim += rim07 * o07
            tbRim += rim14 * o14
            let tbRimW: Float = 1.0 * o84 + 1.0 * o97 + 0.75 * o01 + 0.75 * o07 + 0.60 * o14

            let tbShape = CGRect(x: tbR.minX, y: tbR.minY, width: tbR.width, height: tbR.height + CGFloat(topR) * 2 + 2)
            // When Mode 8 already blends Yosemite tint at 4.5, attenuate the extra opaque titlebar layer so Yosemite never overweights!
            let tbLayerAlpha = wOpaque * (1.0 - w26 * 0.5)
            // Top rounded cap (clipped to tbClip) + exact full-titleH gradient interior so Leopard & Yosemite gradients never clip early
            ctx.addRect(tbShape, radiusPt: topR, fill: tbTop, fillBottom: tbBot, border: tbRim, borderWidthPt: tbRimW, opacity: tbLayerAlpha, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
            if (w07 + w14) > 0.01 {
                let inset: CGFloat = CGFloat(tbRimW)
                let gradStartY = tbR.minY + CGFloat(topR)
                if tbR.maxY > gradStartY {
                    let frac = Float(CGFloat(topR) / max(1, titleH))
                    ctx.addRect(
                        CGRect(x: tbR.minX + inset, y: gradStartY, width: max(0, tbR.width - inset * 2), height: tbR.maxY - gradStartY),
                        fill: lerpColor(tbTop, tbBot, frac),
                        fillBottom: tbBot,
                        opacity: tbLayerAlpha,
                        clipPt: tbClip,
                        layer: layer,
                        bypassStyleTransform: true
                    )
                }
            }

            // 1984 System 1 horizontal black titlebar stripes (exact centered vertical alignment matching close box & title!)
            if w84 > 0.01 && isActive {
                let stripeBlock: CGFloat = 11.0
                let sy0 = (tbR.minY + 1.0 + (titleH - 2.0 - stripeBlock) * 0.5).rounded(.down)
                let sCol = SIMD4<Float>(0, 0, 0, w84)
                for s in 0..<6 {
                    ctx.addRect(CGRect(x: tbR.minX + 2.0, y: sy0 + CGFloat(s) * 2.0, width: tbR.width - 4.0, height: 1.0), fill: sCol, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                }
            }

            // 1997 Mac OS 8 Platinum continuous 3D outer frame bevels & recessed content well (drawn AFTER tbShape so top/left bevel & well top are never overwritten!)
            if w97 > 0.01 {
                let inner = rect.insetBy(dx: 1, dy: 1)
                let hi97 = tmWithAlpha(white, w97)
                let sh97 = tmWithAlpha(shade97, w97)
                ctx.addRect(CGRect(x: inner.minX, y: inner.minY, width: inner.width - 1, height: 1), fill: hi97, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: inner.minX, y: inner.minY, width: 1, height: inner.height - 1), fill: hi97, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: inner.minX + 1, y: inner.maxY - 1, width: inner.width - 1, height: 1), fill: sh97, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: inner.maxX - 1, y: inner.minY + 1, width: 1, height: inner.height - 1), fill: sh97, clipPt: deskClip, layer: layer, bypassStyleTransform: true)

                ctx.addRect(contentR, fill: tmHex(0xDDDDDD, w97), clipPt: deskClip, layer: layer, bypassStyleTransform: true)
                let wellDark = tmWithAlpha(isActive ? tmHex(0x555559) : shade97, w97)
                ctx.addRect(CGRect(x: contentR.minX - 1, y: contentR.minY - 1, width: contentR.width + 1, height: 1), fill: wellDark, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: contentR.minX - 1, y: contentR.minY - 1, width: 1, height: contentR.height + 1), fill: wellDark, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: contentR.minX - 1, y: contentR.maxY, width: contentR.width + 2, height: 1), fill: hi97, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: contentR.maxX, y: contentR.minY - 1, width: 1, height: contentR.height + 2), fill: hi97, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
            }

            // 1997 Platinum alternating 6 grooves (cleanly span between close box and zoom/collapse boxes — zero stub lines to the left of close box!)
            if w97 > 0.01 && isActive {
                let grooveBlock: CGFloat = 12.0
                let gy0 = (tbR.minY + 1 + (titleH - 2 - grooveBlock) * 0.5).rounded()
                let gDark = tmHex(0x8A8A8F, w97)
                let gLight = SIMD4<Float>(1, 1, 1, w97)
                let gxStart = tbR.minX + 20.0
                let gxEnd = isUtilityDialog ? (tbR.maxX - 6.0) : (tbR.maxX - 36.0)
                let gW = max(0, gxEnd - gxStart)
                for s in 0..<6 {
                    let gy = gy0 + CGFloat(s) * 2.0
                    ctx.addRect(CGRect(x: gxStart, y: gy, width: gW, height: 1.0), fill: gDark, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                    ctx.addRect(CGRect(x: gxStart, y: gy + 1.0, width: gW, height: 1.0), fill: gLight, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                }
            }

            // 2001 Aqua titlebar pinstripes: authentic neutral light-grey 4px period (2px white / 2px #ECEEEF)
            if w01 > 0.01 {
                let stripeClip = tbR.insetBy(dx: 0.75, dy: 0).intersection(deskClip)
                let pCol = tmWithAlpha(isActive ? tmHex(0xEAECEF) : tmHex(0xF1F2F4), w01)
                var py = tbR.minY + 2.0
                while py < tbR.maxY - 1.0 {
                    ctx.addRect(CGRect(x: tbR.minX + 0.75, y: py, width: tbR.width - 1.5, height: 2.0), fill: pCol, clipPt: stripeClip, layer: layer, bypassStyleTransform: true)
                    py += 4.0
                }
            }

            // Soft white top specular catch-light (2001 Aqua + 2009 Snow Leopard + 2014 Yosemite)
            let topGlossA = 0.90 * w01 + 0.85 * w07 + (yosIsDark ? 0.14 : 0.75) * w14
            if topGlossA > 0.01 {
                ctx.addRect(CGRect(x: tbR.minX + 3, y: tbR.minY + 0.75, width: tbR.width - 6, height: 1.0), fill: SIMD4(1, 1, 1, topGlossA), clipPt: tbClip, layer: layer, bypassStyleTransform: true)
            }

            // Titlebar bottom separator line (omitted in 2009 Snow Leopard & 2014 Yosemite unified-toolbar Finder!)
            let sep07Col = isActive ? tmHex(0x8B8B90) : tmHex(0xB6B6BA)
            let sep14Col = yosIsDark ? tmHex(0x141518) : tmHex(0xB8B8BE)
            var sepColor: SIMD4<Float> = black * o84
            sepColor += tmHex(0x88888E) * o97
            sepColor += tmHex(0x7A808A) * o01
            sepColor += sep07Col * o07
            sepColor += sep14Col * o14
            let sep07H: Float = hasUnifiedToolbar ? 0.0 : 1.0
            let sep14H: Float = hasUnifiedToolbar ? 0.0 : 0.75
            let sepH = CGFloat(1.0 * o84 + 0.0 * o97 + 0.75 * o01 + sep07H * o07 + sep14H * o14)
            if sepH > 0.05 {
                ctx.addRect(CGRect(x: tbR.minX, y: tbR.maxY - sepH, width: tbR.width, height: sepH), fill: tmWithAlpha(sepColor, wOpaque), clipPt: tbClip, layer: layer, bypassStyleTransform: true)
            }

            // Right-side Toolbar Collapse Lozenge Pill (2001 Aqua glossy white pill <-> 2007 Leopard bright clear-silver pill)
            if !isUtilityDialog {
                if w01 > 0.01 {
                    let pillR = CGRect(x: tbR.maxX - 32, y: (tbR.midY - 5).rounded(), width: 22, height: 10)
                    ctx.addRect(pillR, radiusPt: 5, fill: tmHex(0xFFFFFF), fillBottom: tmHex(0xC8CCD4), border: tmHex(0x72767E, 0.9), borderWidthPt: 0.75, opacity: w01, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                    ctx.addRect(CGRect(x: pillR.minX + 3, y: pillR.minY + 1.0, width: pillR.width - 6, height: 3.6), radiusPt: 1.8, fill: SIMD4(1, 1, 1, 0.95), fillBottom: SIMD4(1, 1, 1, 0.25), opacity: w01, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                    ctx.addRect(CGRect(x: pillR.minX + 4, y: pillR.maxY - 2.6, width: pillR.width - 8, height: 1.4), radiusPt: 0.7, fill: SIMD4(1, 1, 1, 0.55), opacity: w01, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                }
                if sw.w07 > 0.01 {
                    let pillR = CGRect(x: tbR.maxX - 31, y: (tbR.midY - 4.5).rounded(), width: 20, height: 9)
                    ctx.addRect(pillR.offsetBy(dx: 0, dy: 0.75), radiusPt: 4.5, fill: SIMD4(1, 1, 1, 0.65), opacity: sw.w07, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                    ctx.addRect(pillR, radiusPt: 4.5, fill: isActive ? tmHex(0xF0F0F2) : tmHex(0xF5F5F7), fillBottom: isActive ? tmHex(0xCFD0D4) : tmHex(0xE2E2E6), border: isActive ? tmHex(0x8E8E94, 0.88) : tmHex(0xAEAEB4, 0.72), borderWidthPt: 0.75, opacity: sw.w07, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                }
            }
        }

        // MARK: 4. 2026 macOS Full-Height Attached Sidebar (flush to left/top/bottom window edges with crisp vertical hairline)
        if w26 > 0.005 {
            if sidebarWidth > 10 {
                // Full-height attached sidebar: smoothly extends from below Yosemite titlebar up to full window height
                // while staying flush to the outer left/top/bottom window frame (zero floating inset or drop shadow!).
                let sbTopY = rect.minY + (tbR.maxY - rect.minY) * CGFloat(1.0 - w26)
                let sbAttachRect = CGRect(
                    x: rect.minX,
                    y: sbTopY,
                    width: sidebarWidth,
                    height: max(40, rect.maxY - sbTopY)
                )
                let sbAttachClip = sbAttachRect.intersection(deskClip)
                // Extend shape right past the clip edge by 2*topR so left top/bottom corners match the window's `topR`
                // seamlessly while the inner right edge stays straight and flush against the detail pane.
                let sbShape = CGRect(
                    x: rect.minX,
                    y: sbTopY,
                    width: sidebarWidth + CGFloat(topR) * 2.0,
                    height: max(40, rect.maxY - sbTopY)
                )
                let blend14: Float = w14 / max(0.001, w14 + w26)
                let sbTint: SIMD4<Float>? = blend14 > 0.005
                    ? (yosIsDark ? SIMD4<Float>(0.135, 0.142, 0.162, blend14 * 0.84) : SIMD4<Float>(0.918, 0.925, 0.937, blend14 * 0.92))
                    : nil
                let rim14 = yosIsDark
                    ? SIMD4<Float>(1, 1, 1, isActive ? 0.16 : 0.11)
                    : SIMD4<Float>(0, 0, 0, isActive ? 0.24 : 0.16)
                let rim26 = bodyIsDark26 ? SIMD4<Float>(1, 1, 1, 0.14) : SIMD4<Float>(0, 0, 0, 0.09)
                let outerRim = lerpColor(rim26, rim14, blend14)
                ctx.addAppleWindowMaterial(
                    sbShape,
                    radiusPt: topR,
                    variant: .sidebarGlass,
                    tint: sbTint,
                    border: outerRim,
                    borderWidthPt: 0.75,
                    continuous: false,
                    opacity: w26,
                    clipPt: sbAttachClip,
                    layer: layer
                )
                // Crisp full-height vertical sidebar separator flush between attached sidebar and detail pane
                let sepCol = bodyIsDark26 ? SIMD4<Float>(1, 1, 1, 0.10 * w26) : SIMD4<Float>(0, 0, 0, 0.10 * w26)
                ctx.addRect(
                    CGRect(x: rect.minX + sidebarWidth - 0.5, y: sbTopY, width: 0.5, height: max(0, rect.maxY - sbTopY)),
                    fill: sepCol,
                    clipPt: deskClip,
                    layer: layer,
                    bypassStyleTransform: true
                )

                // Circular frosted sidebar-toggle button: fades in cleanly past 4.55 so no ghost icon sits over Yosemite chrome!
                let togA = max(0, min(1, (w26 - 0.58) / 0.32))
                if togA > 0.01 {
                    let togSz: CGFloat = 20.0
                    let togR = CGRect(x: sbAttachRect.maxX - togSz - 8.0, y: round(tbR.midY - togSz * 0.5), width: togSz, height: togSz)
                    let togFill = bodyIsDark26 ? SIMD4<Float>(1, 1, 1, 0.085 * togA) : SIMD4<Float>(0, 0, 0, 0.055 * togA)
                    let togBord = bodyIsDark26 ? SIMD4<Float>(1, 1, 1, 0.16 * togA) : SIMD4<Float>(0, 0, 0, 0.11 * togA)
                    ctx.addRect(togR, radiusPt: Float(togSz * 0.5), fill: togFill, border: togBord, borderWidthPt: 0.65, clipPt: deskClip, layer: layer, bypassStyleTransform: true)
                    ctx.drawSymbol("sidebar.leading", centerXPt: Float(togR.midX), centerYPt: Float(togR.midY), pointSize: 9.5, role: .medium, color: bodyIsDark26 ? SIMD4(1, 1, 1, 0.82 * togA) : SIMD4(0, 0, 0, 0.72 * togA), clipPt: deskClip, layer: layer)
                }
            }
            // Note: 2026 Liquid Glass removes hard horizontal titlebar hairlines in favor of clean borderless scroll-edge surfaces!
        }

        // MARK: 5. Continuous Window Controls (1984 Box <-> 1997 Platinum Boxes <-> 2001/2007 Glossy Marbles <-> 2014/2026 Flat Dots)
        if w84 > 0.01 && isActive {
            let closeBox = CGRect(x: tbR.minX + 8, y: (tbR.midY - 0.6 - 5.5).rounded(), width: 11, height: 11)
            ctx.addRect(closeBox.insetBy(dx: -2.0, dy: -2.0), fill: white, opacity: w84, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(closeBox, fill: white, border: black, borderWidthPt: 1.0, opacity: w84, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
            if wClassic >= wModern {
                ctx.registerHit(HitRegion(id: closeID, rectPt: closeBox.insetBy(dx: -4, dy: -4), clipRectPt: deskClip, zOrder: zBase + 15, role: .button, label: "Close"))
            }
        }

        if w97 > 0.01 && isActive {
            let boxY = (tbR.midY - 5.5).rounded()
            let drawBevelBox: (CGRect) -> Void = { b in
                ctx.addRect(b.insetBy(dx: -2, dy: -2), fill: self.tmHex(0xCCCCCC), opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: b.minX, y: b.minY, width: b.width, height: 1), fill: self.tmHex(0x88888E), opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: b.minX, y: b.minY, width: 1, height: b.height), fill: self.tmHex(0x88888E), opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: b.minX, y: b.maxY - 1, width: b.width, height: 1), fill: white, opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: b.maxX - 1, y: b.minY, width: 1, height: b.height), fill: white, opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                let face = b.insetBy(dx: 1, dy: 1)
                ctx.addRect(face, fill: self.tmHex(0xE4E4E6), fillBottom: self.tmHex(0xAEAEB3), border: black, borderWidthPt: 1.0, opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: face.minX + 1, y: face.minY + 1, width: face.width - 3, height: 1), fill: white, opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: face.minX + 1, y: face.minY + 1, width: 1, height: face.height - 3), fill: white, opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
            }
            let closeBox = CGRect(x: tbR.minX + 6, y: boxY, width: 11, height: 11)
            drawBevelBox(closeBox)
            if wClassic >= wModern {
                ctx.registerHit(HitRegion(id: closeID, rectPt: closeBox.insetBy(dx: -4, dy: -4), clipRectPt: deskClip, zOrder: zBase + 15, role: .button, label: "Close"))
            }
            if !isUtilityDialog {
                let shadeBox = CGRect(x: tbR.maxX - 17, y: boxY, width: 11, height: 11)
                drawBevelBox(shadeBox)
                ctx.addRect(CGRect(x: shadeBox.minX + 2, y: shadeBox.midY - 1, width: shadeBox.width - 4, height: 1), fill: black, opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: shadeBox.minX + 2, y: shadeBox.midY + 1, width: shadeBox.width - 4, height: 1), fill: black, opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)

                let zoomBox = CGRect(x: tbR.maxX - 32, y: boxY, width: 11, height: 11)
                drawBevelBox(zoomBox)
                ctx.addRect(CGRect(x: zoomBox.minX + 1, y: zoomBox.minY + 1, width: 6, height: 6), fill: .zero, border: black, borderWidthPt: 1.0, opacity: w97, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                if wClassic >= wModern {
                    ctx.registerHit(HitRegion(id: zoomID, rectPt: zoomBox.insetBy(dx: -4, dy: -4), clipRectPt: deskClip, zOrder: zBase + 15, role: .button, label: "Zoom"))
                }
            }
        }

        if wModern > 0.01 {
            let invM = 1.0 / wModern
            let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
            let glossW = m01 + m07
            let flatW = m14 + m26
            let dotSz: CGFloat = CGFloat(13.0 * m01 + 12.5 * m07 + 12.0 * m14 + 10.0 * m26)
            let spacing: CGFloat = CGFloat(21.0 * m01 + 20.0 * (m07 + m14) + 17.0 * m26)
            let startX26: Float = hasUnifiedToolbar ? 13.0 : 10.0
            let startX: CGFloat = CGFloat(9.0 * (m01 + m07 + m14) + startX26 * m26)
            let canMinZoom = isActive && !isUtilityDialog

            struct Dot { let id: String; let enabled: Bool; let label: String; let top: SIMD4<Float>; let bot: SIMD4<Float>; let rim: SIMD4<Float>; let flat: SIMD4<Float>; let flatRim: SIMD4<Float> }
            let dots: [Dot] = [
                Dot(id: closeID, enabled: isActive, label: "Close",
                    top: tmHex(0xFF7266), bot: tmHex(0xCA1812), rim: tmHex(0x88120C, 0.84),
                    flat: tmHex(0xFF5F57), flatRim: tmHex(0xE0443E)),
                Dot(id: minID, enabled: canMinZoom, label: "Minimize",
                    top: tmHex(0xFFDC68), bot: tmHex(0xD88806), rim: tmHex(0x965E06, 0.84),
                    flat: tmHex(0xFEBC2E), flatRim: tmHex(0xDEA123)),
                Dot(id: zoomID, enabled: canMinZoom, label: "Zoom",
                    top: tmHex(0x8AE67A), bot: tmHex(0x269A26), rim: tmHex(0x166418, 0.84),
                    flat: tmHex(0x28C840), flatRim: tmHex(0x1AAB29))
            ]

            let offLight = tmHex(0xD8D8DA), offLightRim = tmHex(0xC4C4C8)
            let offDark = tmHex(0x4A4A50), offDarkRim = tmHex(0x3A3A3F)
            let darkFracFlat: Float = ctx.hostIsLightMode ? 0.0 : (m14 + m26)
            let flatOff = lerpColor(offLight, offDark, darkFracFlat)
            let flatOffRim = lerpColor(offLightRim, offDarkRim, darkFracFlat)

            for (i, d) in dots.enumerated() {
                let dr = CGRect(x: tbR.minX + startX + CGFloat(i) * spacing, y: tbR.midY - dotSz * 0.5, width: dotSz, height: dotSz)
                let rad = Float(dotSz * 0.5)

                // Subtle Leopard recessed socket rim fades in/out smoothly on w07!
                if w07 > 0.01 {
                    let sTop = d.enabled ? SIMD4<Float>(0, 0, 0, 0.22) : SIMD4<Float>(0, 0, 0, 0.12)
                    let sBot = d.enabled ? SIMD4<Float>(1, 1, 1, 0.45) : SIMD4<Float>(1, 1, 1, 0.35)
                    ctx.addRect(dr.insetBy(dx: -0.75, dy: -0.75), radiusPt: rad + 0.75, fill: sTop, fillBottom: sBot, opacity: w07, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                }

                if d.enabled {
                    let fTop = lerpColor(d.flat, d.bot, glossW)
                    let fBot = lerpColor(d.flat, d.top, glossW)
                    let fRim = lerpColor(d.flatRim, d.rim, glossW)
                    let fRimW: Float = 0.50 * flatW + 0.75 * glossW
                    ctx.addRect(dr, radiusPt: rad, fill: fTop, fillBottom: fBot, border: fRim, borderWidthPt: fRimW, opacity: wModern, clipPt: tbClip, layer: layer, bypassStyleTransform: true)

                    let causticA = 0.55 * w01 + 0.38 * w07
                    if causticA > 0.01 {
                        let caustic = CGRect(x: dr.minX + dotSz * 0.18, y: dr.minY + dotSz * 0.52, width: dotSz * 0.64, height: dotSz * 0.40)
                        ctx.addRect(caustic, radiusPt: Float(caustic.height * 0.5), fill: SIMD4(d.top.x, d.top.y, d.top.z, 0.0), fillBottom: SIMD4(1, 1, 0.92, causticA), clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                    }
                    let glintA = 0.92 * (w01 + w07)
                    if glintA > 0.01 {
                        let glint = CGRect(x: dr.minX + dotSz * 0.22, y: dr.minY + dotSz * 0.08, width: dotSz * 0.56, height: dotSz * 0.38)
                        ctx.addRect(glint, radiusPt: Float(glint.height * 0.5), fill: SIMD4(1, 1, 1, glintA), fillBottom: SIMD4(1, 1, 1, 0.12 * (w01 + w07)), clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                    }
                } else {
                    let gTop = SIMD4<Float>(0.62, 0.64, 0.68, 0.55)
                    let gBot = SIMD4<Float>(0.90, 0.91, 0.94, 0.75)
                    let gRim = SIMD4<Float>(0.42, 0.44, 0.48, 0.55)
                    let fTop = lerpColor(flatOff, gTop, glossW)
                    let fBot = lerpColor(flatOff, gBot, glossW)
                    let fRim = lerpColor(flatOffRim, gRim, glossW)
                    let fRimW: Float = 0.50 * flatW + 0.75 * glossW
                    ctx.addRect(dr, radiusPt: rad, fill: fTop, fillBottom: fBot, border: fRim, borderWidthPt: fRimW, opacity: wModern, clipPt: tbClip, layer: layer, bypassStyleTransform: true)

                    let glintA = 0.80 * (w01 + w07)
                    if glintA > 0.01 {
                        let glint = CGRect(x: dr.minX + dotSz * 0.22, y: dr.minY + dotSz * 0.08, width: dotSz * 0.56, height: dotSz * 0.36)
                        ctx.addRect(glint, radiusPt: Float(glint.height * 0.5), fill: SIMD4(1, 1, 1, glintA), fillBottom: SIMD4(1, 1, 1, 0.08 * (w01 + w07)), clipPt: tbClip, layer: layer, bypassStyleTransform: true)
                    }
                }

                if wModern > wClassic && (i == 0 || !isUtilityDialog) {
                    ctx.registerHit(HitRegion(id: d.id, rectPt: dr.insetBy(dx: -3, dy: -3), clipRectPt: deskClip, zOrder: zBase + 15, role: .button, label: d.label))
                }
            }
        }

        // MARK: 6. Continuous Window Title (Centered -> smoothly glides right of floating 2026 sidebar!)
        let titleRole: FontRole = (w84 >= 0.5) ? .bold : ((w97 >= 0.5 || w26 >= 0.5) ? .semibold : .regular)
        let titleSz: CGFloat = CGFloat(12.0 * wClassic + 13.0 * (w01 + w07 + w14) + 12.0 * w26)
        let tw = Float(ctx.atlas.measureWidth(text: title, role: titleRole, sizePt: titleSz))
        if wClassic > 0.01 && isActive {
            // Crisp title plate interrupting the 1984 stripes / 1997 Platinum 6 grooves (16pt aligns evenly with Platinum grooves!)
            let invC = 1.0 / wClassic
            let plateH: CGFloat = CGFloat(13.0 * (w84 * invC) + 16.0 * (w97 * invC))
            let plateCol = white * (w84 * invC) + tmHex(0xCCCCCC) * (w97 * invC)
            let plate = CGRect(
                x: (tbR.midX - CGFloat(tw) * 0.5 - 7).rounded(),
                y: (tbR.midY - CGFloat(0.6 * w84) - plateH * 0.5).rounded(),
                width: (CGFloat(tw) + 14).rounded(),
                height: plateH
            )
            ctx.addRect(plate, fill: plateCol, opacity: wClassic, clipPt: tbClip, layer: layer, bypassStyleTransform: true)
        }

        // Live-measured macOS 27.2 DarkAqua labelColor=#FFFFFF@0.847 (active), dimmed 0.35 (inactive);
        // Yosemite Dark Mode (NSAppearanceNameVibrantDark) uses crisp light title ink — switch polarity cleanly at 0.50 (never mid-gray at 3.5!).
        let col26 = ctx.hostIsLightMode
            ? (isActive ? SIMD4<Float>(0, 0, 0, 0.847) : SIMD4<Float>(0, 0, 0, 0.35))
            : (isActive ? SIMD4<Float>(1, 1, 1, 0.847) : SIMD4<Float>(1, 1, 1, 0.35))
        let col14 = ctx.hostIsLightMode
            ? (isActive ? tmHex(0x222226) : tmHex(0x76767C))
            : (isActive ? SIMD4<Float>(0.94, 0.95, 0.97, 0.94) : SIMD4<Float>(0.92, 0.93, 0.96, 0.56))
        let wHistTitle = w84 + w97 + w01 + w07
        let wAdaptTitle = w14 + w26
        let crossDark35 = !ctx.hostIsLightMode && w07 > 0.1 && w14 > 0.1
        let t97Col = isActive ? black : tmHex(0x6E6E74)
        let t01Col = isActive ? tmHex(0x101218) : tmHex(0x8A8E98)
        let t07Col = isActive ? tmHex(0x141416) : (crossDark35 ? tmHex(0x18181C) : tmHex(0x6E6E74))
        var histTitleSum: SIMD4<Float> = black * w84
        histTitleSum += t97Col * w97
        histTitleSum += t01Col * w01
        histTitleSum += t07Col * w07
        let histTitle = histTitleSum / max(0.001, wHistTitle)
        let adaptTitle = (col14 * w14 + col26 * w26) / max(0.001, wAdaptTitle)
        // Keep dark ink while Snow Leopard satin-silver still holds titlebar luminance above 0.46 sRGB (crosses at ~0.62)
        let titleCol: SIMD4<Float> = (wAdaptTitle > 0.62) ? adaptTitle : histTitle
        let titleMid = tbR.midY - CGFloat(0.6 * w84)
        let centeredX = Float(tbR.midX) - tw * 0.5
        let detailX = Float(tbR.minX + sidebarWidth + 14.0)
        let titleX: Float = (sidebarWidth > 10)
            ? (centeredX + (detailX - centeredX) * w26)
            : centeredX
        let titleY = Float(titleMid - titleSz * 0.6)
        // Iconic 2007 OS X Leopard 1px embossed white text shadow beneath brushed-aluminum window title!
        if w07 > 0.05 && isActive {
            ctx.drawText(title, xPt: titleX, yPt: titleY + 1.0, role: titleRole, sizePt: titleSz, color: SIMD4(1, 1, 1, 0.55 * w07), clipPt: tbClip, layer: layer)
        }
        ctx.drawText(title, xPt: titleX, yPt: titleY, role: titleRole, sizePt: titleSz, color: titleCol, clipPt: tbClip, layer: layer)

        // Full-width titlebar drag region (zBase + 10); close/min/zoom buttons sit above at zBase + 15!
        ctx.registerHit(HitRegion(id: titlebarHitID, rectPt: tbR, clipRectPt: deskClip, zOrder: zBase + 10, role: .group, label: "\(title) Titlebar"))
        ctx.registerHit(HitRegion(id: "\(titlebarHitID)_body", rectPt: rect, clipRectPt: deskClip, zOrder: zBase, role: .group, label: title))

        return contentR
    }

    @inline(__always)
    private func lerpColor(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
        a + (b - a) * max(0, min(1, t))
    }
}
