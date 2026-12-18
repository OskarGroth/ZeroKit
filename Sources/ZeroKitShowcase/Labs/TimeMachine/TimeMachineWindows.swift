import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd
import ZeroKitCore

extension Lab12TimeMachineDesktop {

    // MARK: - Shared Era Resolution Helpers

    /// Discrete era identity used only for non-interpolable strings/labels (e.g. "Control Panel" vs "System Settings").
    /// All visual chrome, geometry, colors, scrollbars, footers, and sidebars interpolate continuously on `sw`.
    struct TMEraFlags {
        let is84: Bool
        let is97: Bool
        let is01: Bool
        let is07: Bool
        let yos: Bool
        let is26: Bool

        init(_ sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float)) {
            let weights: [Float] = [sw.w84, sw.w97, sw.w01, sw.w07 + sw.w12, sw.w14, sw.w26]
            var dom = 0
            for i in 1..<weights.count where weights[i] >= weights[dom] { dom = i }
            is84 = dom == 0
            is97 = dom == 1
            is01 = dom == 2
            is07 = dom == 3
            yos = dom == 4
            is26 = dom == 5
        }

        var isClassic: Bool { is84 || is97 }
        var isAquaFamily: Bool { is01 || is07 }
    }

    /// Yosemite light-mode ink (#1E1E22)
    static let tmYosInk = SIMD4<Float>(0.118, 0.118, 0.133, 1)
    /// Yosemite system blue (#007AFF)
    static let tmYosBlue = SIMD4<Float>(0.0, 0.478, 1.0, 1)
    /// Mac OS 8 Platinum lavender-indigo highlight (#6666CC)
    static let tmPlatinumIndigo = SIMD4<Float>(0.40, 0.40, 0.80, 1)

    @inline(__always)
    private func tmLerp4(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
        a + (b - a) * max(0, min(1, t))
    }

    // MARK: - Interactive Desktop Icons (Era-Authentic Scaled Icon Sizes & Title Padding!)

    func buildDesktopIcons(
        ctx: RenderContext,
        deskR: CGRect,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        hoveredID: String?
    ) {
        let w84 = sw.w84
        let w97 = sw.w97
        let w01 = sw.w01
        let w07 = sw.w07 + sw.w12
        let w14 = sw.w14
        let w26 = sw.w26
        let wClassic = w84 + w97
        let wModern = w01 + w07 + w14 + w26

        let uiScale = CGFloat(min(1.0, max(0.72, min(deskR.width / 1000.0, deskR.height / 560.0))))

        // Authentic per-era macOS Desktop icon dimensions (32px classic -> 48pt Aqua -> 58–60pt Leopard/Yosemite/macOS 27),
        // tightly matched label gap (1.5pt 1984 -> 2pt 1997 -> 3pt 2001 -> 3.5-4pt modern), and vertical grid pitch.
        let iconSz: CGFloat = (32.0 * CGFloat(w84) + 32.0 * CGFloat(w97) + 48.0 * CGFloat(w01) + 58.0 * CGFloat(w07) + 58.0 * CGFloat(w14) + 60.0 * CGFloat(w26)) * uiScale
        let labelGap: CGFloat = 1.5 * CGFloat(w84) + 2.0 * CGFloat(w97) + 3.0 * CGFloat(w01) + 3.5 * CGFloat(w07) + 4.0 * CGFloat(w14) + 4.0 * CGFloat(w26)
        let pitch: CGFloat = (68.0 * CGFloat(w84) + 72.0 * CGFloat(w97) + 86.0 * CGFloat(w01) + 96.0 * CGFloat(w07) + 98.0 * CGFloat(w14) + 100.0 * CGFloat(w26)) * uiScale
        let lblSz: CGFloat = CGFloat(10.0 * w84 + 10.0 * w97 + 11.0 * w01 + 11.5 * w07 + 11.5 * w14 + 11.5 * w26)
        let lblRole: FontRole = w84 >= 0.5 ? .semibold : (w97 >= 0.5 || w14 >= 0.5 ? .medium : .semibold)

        for (idx, icon) in desktopIcons.enumerated() {
            let cx = deskR.maxX - icon.relPos.x
            let y = deskR.minY + (icon.userMoved ? icon.relPos.y : (40.0 + CGFloat(idx) * pitch))
            let iconBox = CGRect(x: (cx - iconSz * 0.5).rounded(), y: y.rounded(), width: iconSz.rounded(), height: iconSz.rounded())
            let isSel = (selectedDesktopIconID == icon.id)
            let isHov = (hoveredID == icon.id)

            // 1984 & 1997: selection lives INSIDE the icon (1-bit inversion / Platinum darkening) — ZERO boxes!
            if (isSel || isHov) && wModern > 0.01 {
                let invM = 1.0 / wModern
                let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
                let selFill = SIMD4<Float>(0, 0, 0, 0.30) * (m01 + m07) + SIMD4<Float>(0, 0, 0, 0.26) * m14 + SIMD4<Float>(0.10, 0.48, 0.98, 0.35) * m26
                let hovFill = SIMD4<Float>(1, 1, 1, 0.12) * (m01 + m07 + m14) + SIMD4<Float>(1, 1, 1, 0.14) * m26
                let selBord = SIMD4<Float>(1, 1, 1, 0.30) * (m01 + m07) + SIMD4<Float>(1, 1, 1, 0.22) * m14 + SIMD4<Float>(0.24, 0.62, 1.0, 0.85) * m26
                let cr: Float = 6.0 * (m01 + m07) + 5.0 * m14 + 12.0 * m26
                ctx.addRect(iconBox.insetBy(dx: -4, dy: -4), radiusPt: cr, fill: isSel ? selFill : hovFill, border: isSel ? selBord : .zero, borderWidthPt: 1.0, opacity: wModern, clipPt: deskR, layer: .cardOverlays, bypassEraMorph: true)
            }

            let appKey: String
            if icon.id == "tm_desk_hd" { appKey = "hd" }
            else if icon.id == "tm_desk_app" { appKey = "zerokit" }
            else { appKey = "readme" }
            drawEraAppIcon(ctx: ctx, rect: iconBox, appKey: appKey, fallbackSymbol: icon.symbol, fallbackTint: icon.tint, sw: sw, opacity: 1.0, clipPt: deskR, layer: .cardOverlays, isSelected: isSel)

            let padH: CGFloat = CGFloat(4.0 * wClassic + 6.0 * wModern)
            let tw = CGFloat(ctx.atlas.measureWidth(text: icon.title, role: lblRole, sizePt: lblSz))
            let lw = (tw + padH * 2).rounded()
            let lh: CGFloat = CGFloat(14.0 * wClassic + 17.0 * wModern).rounded()
            let lblR = CGRect(x: (iconBox.midX - lw * 0.5).rounded(), y: (iconBox.maxY + labelGap).rounded(), width: lw, height: lh)

            // Classic white strip (or black/indigo inverted selection strip) smoothly fades out into OS X transparent drop-shadow label!
            if wClassic > 0.01 {
                let invC = 1.0 / wClassic
                let classicFill: SIMD4<Float> = isSel
                    ? (SIMD4<Float>(0, 0, 0, 1) * (w84 * invC) + Self.tmPlatinumIndigo * (w97 * invC))
                    : SIMD4<Float>(1, 1, 1, 1)
                ctx.addRect(lblR, radiusPt: 0, fill: classicFill, opacity: wClassic, clipPt: deskR, layer: .cardOverlays, bypassEraMorph: true)
            }
            if wModern > 0.01 {
                let invM = 1.0 / wModern
                let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
                if isSel {
                    let pill = SIMD4<Float>(0.10, 0.36, 0.84, 0.95) * (m01 + m07)
                        + SIMD4<Float>(0.0, 0.478, 1.0, 0.92) * m14
                        + SIMD4<Float>(0.08, 0.46, 0.96, 0.95) * m26
                    let pillR: Float = 8.5 * (m01 + m07 + m26) + 4.0 * m14
                    ctx.addRect(lblR, radiusPt: pillR, fill: pill, opacity: wModern, clipPt: deskR, layer: .cardOverlays, bypassEraMorph: true)
                } else {
                    ctx.drawText(icon.title, xPt: Float(lblR.minX + padH), yPt: Float(lblR.midY - lblSz * 0.55) + 1.0, role: lblRole, sizePt: lblSz, color: SIMD4(0, 0, 0, 0.62 * wModern), clipPt: deskR, layer: .cardOverlays)
                }
            }

            let textCol: SIMD4<Float> = isSel
                ? SIMD4<Float>(1, 1, 1, 0.98)
                : (SIMD4<Float>(0, 0, 0, 1) * wClassic + SIMD4<Float>(1, 1, 1, 0.98) * wModern)
            ctx.drawText(icon.title, xPt: Float(lblR.minX + padH), yPt: Float(lblR.midY - lblSz * 0.55), role: lblRole, sizePt: lblSz, color: textCol, clipPt: deskR, layer: .cardOverlays)
            registerDesktopIconHit(ctx: ctx, icon: icon, iconBox: iconBox, lblR: lblR, deskR: deskR, isSel: isSel)
        }

        // Classic 1984 / 1997 Bottom-Right Desktop Trash Icon (authentic 32px classic size, migrates into Dock in 2001+!)
        if wClassic > 0.01 {
            let trSz: CGFloat = (32.0 * uiScale).rounded()
            let trBox = CGRect(x: (deskR.maxX - 56 - trSz * 0.5).rounded(), y: (deskR.maxY - 68).rounded(), width: trSz, height: trSz)
            drawEraAppIcon(ctx: ctx, rect: trBox, appKey: "trash", fallbackSymbol: "trash", fallbackTint: SIMD4(0.7, 0.7, 0.75, 1), sw: sw, opacity: wClassic, clipPt: deskR, layer: .cardOverlays)
            let role: FontRole = w84 >= w97 ? .semibold : .medium
            let sz: CGFloat = 10.0
            let lw = (CGFloat(ctx.atlas.measureWidth(text: "Trash", role: role, sizePt: sz)) + 8).rounded()
            let lblR = CGRect(x: (trBox.midX - lw * 0.5).rounded(), y: (trBox.maxY + 2).rounded(), width: lw, height: 14)
            ctx.addRect(lblR, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), opacity: wClassic, clipPt: deskR, layer: .cardOverlays, bypassEraMorph: true)
            ctx.drawText("Trash", xPt: Float(lblR.minX + 4), yPt: Float(lblR.minY + 1), role: role, sizePt: sz, color: SIMD4(0, 0, 0, 1), opacity: wClassic, clipPt: deskR, layer: .cardOverlays)
            ctx.registerHit(HitRegion(id: "tm_desk_trash", rectPt: trBox.union(lblR), clipRectPt: deskR, zOrder: 12, role: .button, label: "Trash"))
        }
    }

    private func registerDesktopIconHit(ctx: RenderContext, icon: DesktopIcon, iconBox: CGRect, lblR: CGRect, deskR: CGRect, isSel: Bool) {
        let hitR = CGRect(
            x: min(iconBox.minX, lblR.minX) - 4,
            y: iconBox.minY - 4,
            width: max(iconBox.maxX, lblR.maxX) - min(iconBox.minX, lblR.minX) + 8,
            height: lblR.maxY - iconBox.minY + 6
        )
        ctx.registerHit(HitRegion(id: icon.id, rectPt: hitR, clipRectPt: deskR, zOrder: 10, role: .button, label: icon.title, isSelected: isSel))
    }

    // MARK: - Continuous Era Scrollbar Painters (All Accept Smooth Opacity)

    /// 1984 System 1: 1-bit stipple track, hollow arrow boxes, white square thumb.
    private func drawSystem1ScrollBar(ctx: RenderContext, rect r: CGRect, vertical: Bool, opacity: Float, clip: CGRect, layer: RenderLayer) {
        guard opacity > 0.01 else { return }
        let ink = SIMD4<Float>(0, 0, 0, 1)
        let paper = SIMD4<Float>(1, 1, 1, 1)
        let a: CGFloat = 15.0
        ctx.addRect(r, fill: paper, border: ink, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, specialMaterial: 1.0, bypassEraMorph: true)
        let startBox = vertical ? CGRect(x: r.minX, y: r.minY, width: r.width, height: a) : CGRect(x: r.minX, y: r.minY, width: a, height: r.height)
        let endBox = vertical ? CGRect(x: r.minX, y: r.maxY - a, width: r.width, height: a) : CGRect(x: r.maxX - a, y: r.minY, width: a, height: r.height)
        ctx.addRect(startBox, fill: paper, border: ink, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
        ctx.addRect(endBox, fill: paper, border: ink, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
        ctx.drawSymbol(vertical ? "arrowtriangle.up" : "arrowtriangle.left", centerXPt: Float(startBox.midX), centerYPt: Float(startBox.midY), pointSize: 8.0, role: .bold, color: SIMD4(0, 0, 0, opacity), clipPt: clip, layer: layer)
        ctx.drawSymbol(vertical ? "arrowtriangle.down" : "arrowtriangle.right", centerXPt: Float(endBox.midX), centerYPt: Float(endBox.midY), pointSize: 8.0, role: .bold, color: SIMD4(0, 0, 0, opacity), clipPt: clip, layer: layer)
        let thumb = vertical
            ? CGRect(x: r.minX, y: startBox.maxY - 1, width: r.width, height: a)
            : CGRect(x: startBox.maxX - 1, y: r.minY, width: a, height: r.height)
        ctx.addRect(thumb, fill: paper, border: ink, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
    }

    /// 1997 Mac OS 8 Platinum: recessed track, beveled arrow boxes, lavender thumb with 3 grip ridges.
    private func drawPlatinumScrollBar(ctx: RenderContext, rect r: CGRect, vertical: Bool, opacity: Float, clip: CGRect, layer: RenderLayer) {
        guard opacity > 0.01 else { return }
        let frameCol = SIMD4<Float>(0.20, 0.20, 0.22, 1)
        let a: CGFloat = 15.0
        ctx.addRect(r, fill: SIMD4(0.74, 0.74, 0.77, 1), border: frameCol, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
        if vertical {
            ctx.addRect(CGRect(x: r.minX + 1, y: r.minY + 1, width: 1, height: r.height - 2), fill: SIMD4(0.55, 0.55, 0.58, 1), opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
        } else {
            ctx.addRect(CGRect(x: r.minX + 1, y: r.minY + 1, width: r.width - 2, height: 1), fill: SIMD4(0.55, 0.55, 0.58, 1), opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
        }
        let startBox = vertical ? CGRect(x: r.minX, y: r.minY, width: r.width, height: a) : CGRect(x: r.minX, y: r.minY, width: a, height: r.height)
        let endBox = vertical ? CGRect(x: r.minX, y: r.maxY - a, width: r.width, height: a) : CGRect(x: r.maxX - a, y: r.minY, width: a, height: r.height)
        for (box, sym) in [(startBox, vertical ? "arrowtriangle.up.fill" : "arrowtriangle.left.fill"), (endBox, vertical ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")] {
            ctx.addRect(box, fill: SIMD4(0.87, 0.87, 0.89, 1), border: frameCol, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, specialMaterial: 6.0, bypassEraMorph: true)
            ctx.drawSymbol(sym, centerXPt: Float(box.midX), centerYPt: Float(box.midY), pointSize: 6.0, role: .bold, color: SIMD4(0.10, 0.10, 0.12, opacity), clipPt: clip, layer: layer)
        }
        let len: CGFloat = 44.0
        let thumb = vertical
            ? CGRect(x: r.minX, y: startBox.maxY - 1, width: r.width, height: min(len, max(16, r.height - a * 2)))
            : CGRect(x: startBox.maxX - 1, y: r.minY, width: min(len, max(16, r.width - a * 2)), height: r.height)
        ctx.addRect(thumb, fill: SIMD4(0.70, 0.70, 0.90, 1), border: frameCol, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, specialMaterial: 6.0, bypassEraMorph: true)
        for g in -1...1 {
            if vertical {
                let gy = thumb.midY + CGFloat(g) * 3.0 - 1.0
                ctx.addRect(CGRect(x: thumb.minX + 4, y: gy, width: thumb.width - 8, height: 1), fill: SIMD4(0.30, 0.30, 0.52, 1), opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
                ctx.addRect(CGRect(x: thumb.minX + 4, y: gy + 1, width: thumb.width - 8, height: 1), fill: SIMD4(0.92, 0.92, 1.0, 1), opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
            } else {
                let gx = thumb.midX + CGFloat(g) * 3.0 - 1.0
                ctx.addRect(CGRect(x: gx, y: thumb.minY + 4, width: 1, height: thumb.height - 8), fill: SIMD4(0.30, 0.30, 0.52, 1), opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
                ctx.addRect(CGRect(x: gx + 1, y: thumb.minY + 4, width: 1, height: thumb.height - 8), fill: SIMD4(0.92, 0.92, 1.0, 1), opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
            }
        }
    }

    /// 1997 Platinum bottom-right grow box with 3 diagonal ridges.
    private func drawPlatinumGrowBox(ctx: RenderContext, rect g: CGRect, opacity: Float, clip: CGRect, layer: RenderLayer) {
        guard opacity > 0.01 else { return }
        ctx.addRect(g, fill: SIMD4(0.87, 0.87, 0.89, 1), border: SIMD4(0.20, 0.20, 0.22, 1), borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, specialMaterial: 6.0, bypassEraMorph: true)
        for d in 0..<3 {
            let span = 3 + d * 3
            for k in 0...span {
                let px = g.maxX - 3 - CGFloat(span - k) - 1
                let py = g.maxY - 3 - CGFloat(k) - 1
                ctx.addRect(CGRect(x: px, y: py, width: 1, height: 1), fill: SIMD4(0.34, 0.34, 0.38, 1), opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
                ctx.addRect(CGRect(x: px + 1, y: py, width: 1, height: 1), fill: SIMD4(1, 1, 1, 0.95), opacity: opacity, clipPt: clip, layer: layer, bypassEraMorph: true)
            }
        }
    }

    // MARK: - Interactive Finder Window (100% Continuous Sidebar, Footer, Header & Scrollbar Morphing!)

    func buildFinderWindow(
        ctx: RenderContext,
        rect: CGRect,
        deskClip: CGRect,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        isActive: Bool,
        hoveredID: String?,
        layer: RenderLayer,
        zBase: Int
    ) {
        let era = TMEraFlags(sw)
        let w84 = sw.w84
        let w97 = sw.w97
        let w01 = sw.w01
        let w07 = sw.w07 + sw.w12
        let w14 = sw.w14
        let w26 = sw.w26
        let wClassic = w84 + w97
        let wModern = w01 + w07 + w14 + w26
        let wAqua = w01 + w07

        // Continuous sidebar width: smoothly slides open 0 -> 128pt (1997 -> 2001) and gently expands 128 -> 136pt (2014 -> 2026)!
        let sbW: CGFloat = 128.0 * CGFloat(w01 + w07 + w14) + 136.0 * CGFloat(w26)
        let winTitle = era.is84 ? "Macintosh HD" : selectedFolder.title

        let bodyR = drawEraWindowFrame(
            ctx: ctx, rect: rect, deskClip: deskClip, title: winTitle,
            titlebarHitID: "tm_finder_titlebar", closeID: "tm_finder_close", minID: "tm_finder_min", zoomID: "tm_finder_zoom",
            sw: sw, isActive: isActive, sidebarWidth: sbW, layer: layer, zBase: zBase
        )
        let bodyClip = bodyR.intersection(deskClip)

        // Continuous ink palette across all 6 eras
        let ink = SIMD4<Float>(0, 0, 0, 1)
        let paper = SIMD4<Float>(1, 1, 1, 1)
        let p26 = ctx.isLightMode ? Self.tmYosInk : SIMD4<Float>(0.96, 0.97, 0.99, 0.96)
        let s26 = ctx.isLightMode ? SIMD4<Float>(0.36, 0.36, 0.40, 1) : SIMD4<Float>(0.72, 0.74, 0.78, 0.88)
        let h26 = ctx.isLightMode ? SIMD4<Float>(0.784, 0.784, 0.808, 1) : ctx.palette.border

        let lightP = (ink * w84 + SIMD4<Float>(0, 0, 0, 0.94) * w97 + SIMD4<Float>(0.07, 0.07, 0.09, 1) * wAqua + Self.tmYosInk * w14) / max(0.001, 1.0 - w26)
        let lightS = (ink * w84 + SIMD4<Float>(0.10, 0.10, 0.12, 0.92) * w97 + SIMD4<Float>(0.30, 0.32, 0.36, 1) * wAqua + SIMD4<Float>(0.36, 0.36, 0.40, 1) * w14) / max(0.001, 1.0 - w26)
        let darkCross = max(0, min(1, (w26 - 0.44) / 0.18))
        let txtPrimary = tmLerp4(lightP, p26, darkCross)
        let txtSecondary = tmLerp4(lightS, s26, darkCross)
        let hairline = ink * w84 + SIMD4<Float>(0.40, 0.40, 0.44, 1) * w97 + SIMD4<Float>(0.66, 0.69, 0.75, 1) * wAqua + SIMD4<Float>(0.784, 0.784, 0.808, 1) * w14 + h26 * w26
        let activeFill = ink * w84 + Self.tmPlatinumIndigo * w97 + SIMD4<Float>(0.10, 0.46, 0.94, 1) * wAqua + Self.tmYosBlue * w14 + ctx.palette.accent * w26
        let bodyLightFrac: Float = 1.0 - darkCross * (ctx.isLightMode ? 0.0 : 1.0)

        // 2014 Yosemite pure-white Finder canvas smoothly fades in/out on w14 (with authentic 5.5pt scaled bottom radius!)
        if w14 > 0.01 {
            let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
            let yosBotR: Float = (5.5 * w14 + 16.0 * w26) * uiScale
            ctx.addRect(
                CGRect(x: bodyR.minX + 0.75, y: bodyR.minY - 16, width: bodyR.width - 1.5, height: bodyR.height + 16 - 0.75),
                radiusPt: yosBotR,
                fill: paper,
                opacity: w14,
                clipPt: bodyClip,
                layer: layer,
                bypassEraMorph: true
            )
        }

        // MARK: Continuous Finder Sidebar (slides open smoothly on wModern, morphs Aqua -> Leopard #D5DDE8 -> Yosemite #EAECEF -> 2026 Glass!)
        let contentX = bodyR.minX + sbW
        if sbW > 1.0 && wModern > 0.01 {
            let sbR = CGRect(x: bodyR.minX, y: bodyR.minY, width: sbW, height: bodyR.height)
            let sbClip = sbR.intersection(bodyClip)

            // Opaque sidebar surface for 2001/2007/2014 (fades smoothly to 0 as 2026 full-height NSGlassEffectView takes over!)
            let wSbOpaque = w01 + w07 + w14
            if wSbOpaque > 0.01 {
                let invSO = 1.0 / wSbOpaque
                let sbFill = SIMD4<Float>(0.92, 0.94, 0.97, 1.0) * (w01 * invSO)
                    + SIMD4<Float>(0.835, 0.867, 0.910, 1.0) * (w07 * invSO) // Iconic 2007 Leopard Cool Blue-Slate!
                    + SIMD4<Float>(0.918, 0.925, 0.937, 0.98) * (w14 * invSO)
                let sbDiv = SIMD4<Float>(0.70, 0.74, 0.80, 1.0) * (w01 * invSO)
                    + SIMD4<Float>(0.58, 0.62, 0.68, 1.0) * (w07 * invSO)
                    + SIMD4<Float>(0.784, 0.784, 0.808, 1.0) * (w14 * invSO)
                let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
                let sbBotR: Float = (5.5 * w14 + 16.0 * w26) * uiScale
                ctx.addRect(
                    CGRect(x: sbR.minX + 0.75, y: sbR.minY - 16, width: max(0, sbR.width - 0.75), height: sbR.height + 16 - 0.75),
                    radiusPt: sbBotR,
                    fill: sbFill,
                    opacity: wSbOpaque,
                    clipPt: sbClip,
                    layer: layer,
                    bypassEraMorph: true
                )
                ctx.addRect(CGRect(x: sbR.maxX - 1, y: sbR.minY, width: 1, height: sbR.height), fill: sbDiv, opacity: wSbOpaque, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            }

            let invM = 1.0 / wModern
            let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
            let sbHeaderTitle = w07 >= 0.5 ? "PLACES" : ((w14 + w26) >= 0.5 ? "Favorites" : "FAVORITES")
            let headerCol = SIMD4<Float>(0.38, 0.44, 0.53, 1) * (m01 + m07)
                + SIMD4<Float>(0.36, 0.36, 0.40, 1) * m14
                + (ctx.isLightMode ? SIMD4<Float>(0.36, 0.36, 0.40, 1) : SIMD4<Float>(0.68, 0.70, 0.76, 0.86)) * m26
            let headerSz: CGFloat = CGFloat(9.5 * (m01 + m07) + 10.5 * (m14 + m26))
            ctx.drawText(sbHeaderTitle, xPt: Float(sbR.minX + 10), yPt: Float(sbR.minY + 9), role: .bold, sizePt: headerSz, color: headerCol, opacity: wModern, clipPt: sbClip, layer: layer)

            let rowStep: CGFloat = CGFloat(28.0 * m01 + 24.0 * (m07 + m14) + 28.0 * m26)
            let rowInsetX: CGFloat = CGFloat(6.0 * (m01 + m26))
            let rowH: CGFloat = CGFloat(24.0 * (m01 + m26) + 22.0 * (m07 + m14))
            let rowRad: Float = 4.0 * m01 + 0.0 * (m07 + m14) + 7.0 * m26

            for (i, folder) in SidebarFolder.allCases.enumerated() {
                let rowY = sbR.minY + 26 + CGFloat(i) * rowStep
                let rowR = CGRect(x: sbR.minX + rowInsetX, y: rowY, width: max(10, sbR.width - rowInsetX * 2 - (rowInsetX < 1 ? 1 : 0)), height: rowH)
                let isSel = (selectedFolder == folder)
                let isHov = (hoveredID == "tm_sb_\(folder.rawValue)")

                if isSel {
                    let topFill = SIMD4<Float>(0.24, 0.54, 0.96, 1) * m01
                        + SIMD4<Float>(0.435, 0.647, 0.902, 1) * m07
                        + SIMD4<Float>(0.827, 0.835, 0.851, 1) * m14
                        + ctx.palette.accent * m26
                    let botFill = SIMD4<Float>(0.08, 0.40, 0.88, 1) * m01
                        + SIMD4<Float>(0.165, 0.424, 0.831, 1) * m07
                        + SIMD4<Float>(0.827, 0.835, 0.851, 1) * m14
                        + ctx.palette.accent * m26
                    ctx.addRect(rowR, radiusPt: rowRad, fill: topFill, fillBottom: botFill, opacity: wModern, clipPt: sbClip, layer: layer, bypassEraMorph: true)
                    if w07 > 0.01 {
                        ctx.addRect(CGRect(x: rowR.minX, y: rowR.minY, width: rowR.width, height: 1), fill: SIMD4(0.306, 0.533, 0.855, 1), opacity: w07, clipPt: sbClip, layer: layer, bypassEraMorph: true)
                    }
                } else if isHov {
                    let hovFill = tmLerp4(SIMD4<Float>(1, 1, 1, 0.08), SIMD4<Float>(0, 0, 0, 0.06), bodyLightFrac)
                    ctx.addRect(rowR, radiusPt: rowRad, fill: hovFill, opacity: wModern, clipPt: sbClip, layer: layer, bypassEraMorph: true)
                }

                let unselTc = tmLerp4(SIMD4<Float>(0.95, 0.96, 0.99, 0.96), Self.tmYosInk, bodyLightFrac)
                let yosSelCross = max(0, min(1, (m14 - 0.42) / 0.16))
                let selTc = tmLerp4(SIMD4<Float>(1, 1, 1, 0.98), Self.tmYosInk, yosSelCross)
                let tc = isSel ? selTc : unselTc

                let unselIc = SIMD4<Float>(0.18, 0.40, 0.78, 1) * m01
                    + SIMD4<Float>(0.32, 0.40, 0.52, 1) * m07
                    + SIMD4<Float>(0.46, 0.46, 0.49, 1) * m14
                    + ctx.palette.accent * m26
                let ic = isSel ? tmLerp4(SIMD4<Float>(1, 1, 1, 0.98), SIMD4<Float>(0.46, 0.46, 0.49, 1), yosSelCross) : unselIc

                let iconOffX: CGFloat = CGFloat(13.0 * (m01 + m26) + 18.0 * (m07 + m14))
                let iconX = rowR.minX + iconOffX
                ctx.drawSymbol(folder.symbol, centerXPt: Float(iconX), centerYPt: Float(rowR.midY), pointSize: 11.5, role: .medium, color: SIMD4(ic.x, ic.y, ic.z, ic.w * wModern), clipPt: sbClip, layer: layer)
                let txtRole: FontRole = (isSel && (w07 + w01) >= 0.5) ? .bold : (isSel && w14 < 0.5 ? .semibold : .regular)
                let rowFontSz: CGFloat = CGFloat(11.5 * m07 + 12.0 * (1.0 - m07))
                ctx.drawText(folder.title, xPt: Float(iconX + 13), yPt: Float(rowR.midY - 7.0), role: txtRole, sizePt: rowFontSz, color: tc, opacity: wModern, maxWidthPt: max(0, rowR.maxX - iconX - 16), clipPt: sbClip, layer: layer)
                if wModern >= wClassic {
                    ctx.registerHit(HitRegion(id: "tm_sb_\(folder.rawValue)", rectPt: rowR, clipRectPt: sbClip, zOrder: zBase + 6, role: .button, label: folder.title, isSelected: isSel))
                }
            }
        }

        let currentFiles = files(for: selectedFolder)

        // Working Icon / List View Switcher (continuously morphing across 2001 -> 2007 -> 2014 -> 2026)
        func drawViewToggles(in strip: CGRect, btnW: CGFloat, btnH: CGFloat, opacity: Float) {
            guard opacity > 0.01 else { return }
            let viewListR = CGRect(x: strip.maxX - btnW - 6, y: strip.midY - btnH * 0.5, width: btnW, height: btnH)
            let viewIconsR = CGRect(x: viewListR.minX - btnW - 2, y: viewListR.minY, width: btnW, height: btnH)
            let invM = 1.0 / max(0.001, wModern)
            let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
            let btnR: Float = 4.0 * (m01 + m07 + m14) + 6.0 * m26
            let offFill = SIMD4<Float>(0.96, 0.97, 0.98, 1) * (m01 + m07)
                + SIMD4<Float>(0.98, 0.98, 0.98, 1) * m14
                + ctx.palette.surfaceSubtle * m26
            let btnBorder = hairline * (m01 + m07 + m14) + ctx.palette.border * m26
            for (r, sym, sel, hid, lbl) in [(viewIconsR, "square.grid.2x2", !isListView, "tm_finder_view_icons", "Icon View"), (viewListR, "list.bullet", isListView, "tm_finder_view_list", "List View")] {
                ctx.addRect(r, radiusPt: btnR, fill: sel ? activeFill : offFill, border: btnBorder, borderWidthPt: 0.6, opacity: opacity, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
                let symCol = sel ? SIMD4<Float>(1, 1, 1, opacity) : SIMD4<Float>(txtPrimary.x, txtPrimary.y, txtPrimary.z, txtPrimary.w * opacity)
                ctx.drawSymbol(sym, centerXPt: Float(r.midX), centerYPt: Float(r.midY), pointSize: 10.5, role: .medium, color: symCol, clipPt: bodyClip, layer: layer)
                if wModern >= wClassic {
                    ctx.registerHit(HitRegion(id: hid, rectPt: r, clipRectPt: bodyClip, zOrder: zBase + 8, role: .button, label: lbl, isSelected: sel))
                }
            }
        }

        // MARK: Continuous Top Info / Subheader Strip + 2007 Leopard Sliding Bottom Status Bar (Footer)!
        let topBarH: CGFloat = CGFloat(22.5 * w84 + 27.0 * w97 + 30.0 * w01 + 28.0 * w07 + 30.0 * (w14 + w26))
        let gutter97: CGFloat = CGFloat(4.0 * w97)
        // 2007 Leopard 21pt brushed-aluminum bottom status bar physically slides up from the bottom edge!
        let statusH: CGFloat = CGFloat(21.0 * w07)

        // 1984 System 1 3-column info bar + crisp double 1pt black rule (fades smoothly on w84)
        if w84 > 0.01 {
            let infoR = CGRect(x: bodyR.minX, y: bodyR.minY, width: bodyR.width, height: 19)
            ctx.addRect(infoR, fill: paper, opacity: w84, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            let leftS = "\(currentFiles.count) items"
            let midS = "312K in disk"
            let rightS = "88K available"
            let midW = Float(ctx.atlas.measureWidth(text: midS, role: .semibold, sizePt: 10.5))
            let rightW = Float(ctx.atlas.measureWidth(text: rightS, role: .semibold, sizePt: 10.5))
            ctx.drawText(leftS, xPt: Float(infoR.minX + 10), yPt: Float(infoR.minY + 3), role: .semibold, sizePt: 10.5, color: ink, opacity: w84, clipPt: bodyClip, layer: layer)
            ctx.drawText(midS, xPt: Float(infoR.midX) - midW * 0.5, yPt: Float(infoR.minY + 3), role: .semibold, sizePt: 10.5, color: ink, opacity: w84, clipPt: bodyClip, layer: layer)
            ctx.drawText(rightS, xPt: Float(infoR.maxX - 10) - rightW, yPt: Float(infoR.minY + 3), role: .semibold, sizePt: 10.5, color: ink, opacity: w84, clipPt: bodyClip, layer: layer)
            ctx.addRect(CGRect(x: bodyR.minX, y: infoR.maxY, width: bodyR.width, height: 1.0), fill: ink, opacity: w84, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            ctx.addRect(CGRect(x: bodyR.minX, y: infoR.maxY + 1.0, width: bodyR.width, height: 1.5), fill: paper, opacity: w84, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            ctx.addRect(CGRect(x: bodyR.minX, y: infoR.maxY + 2.5, width: bodyR.width, height: 1.0), fill: ink, opacity: w84, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
        }

        // 1997 Platinum centered status strip + recessed white content frame (fades & scales smoothly on w97)
        if w97 > 0.01 {
            let headR = CGRect(x: bodyR.minX + gutter97, y: bodyR.minY + 1, width: bodyR.width - gutter97 * 2, height: 21)
            let infoStr = "\(currentFiles.count) items, 1.2 GB available"
            let iw = CGFloat(ctx.atlas.measureWidth(text: infoStr, role: .medium, sizePt: 10.5))
            ctx.drawText(infoStr, xPt: Float(headR.midX - iw * 0.5), yPt: Float(headR.midY - 6.5), role: .medium, sizePt: 10.5, color: ink, opacity: w97, maxWidthPt: headR.width - 12, clipPt: bodyClip, layer: layer)
            ctx.addRect(CGRect(x: headR.minX, y: headR.maxY, width: headR.width, height: 1), fill: SIMD4(0.53, 0.53, 0.56, 1), opacity: w97, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            ctx.addRect(CGRect(x: headR.minX, y: headR.maxY + 1, width: headR.width, height: 1), fill: paper, opacity: w97, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
        }

        // 2001+ Modern subheader strip (with 2007 Leopard metallic aluminum gradient fading cleanly on w07!)
        if wModern > 0.01 {
            let subR = CGRect(x: contentX, y: bodyR.minY, width: max(40, bodyR.maxX - contentX), height: topBarH)
            if w07 > 0.01 {
                ctx.addRect(subR, fill: SIMD4(0.84, 0.84, 0.86, 1), fillBottom: SIMD4(0.73, 0.73, 0.76, 1), opacity: w07, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            }
            let subLabel = (w07 >= 0.5) ? selectedFolder.title : "\(currentFiles.count) items · \(selectedFolder.title)"
            let subCol = tmLerp4(txtSecondary, SIMD4<Float>(0.18, 0.18, 0.20, 1), w07)
            ctx.drawText(subLabel, xPt: Float(subR.minX + 12), yPt: Float(subR.midY - 6.5), role: w07 >= 0.5 ? .medium : .regular, sizePt: 11.0, color: subCol, opacity: wModern, maxWidthPt: max(20, subR.width - 94), clipPt: bodyClip, layer: layer)
            drawViewToggles(in: subR, btnW: 28, btnH: CGFloat(20.0 * w07 + 22.0 * (1.0 - w07)), opacity: wModern)
            let subDivCol = tmLerp4(hairline, SIMD4<Float>(0.52, 0.52, 0.55, 1), w07)
            ctx.addRect(CGRect(x: subR.minX, y: subR.maxY - 1, width: subR.width, height: 1), fill: subDivCol, opacity: wModern, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
        }

        // Content frame continuously tracks sidebar, header, Platinum gutter, and sliding Leopard footer!
        let contentFrame = CGRect(
            x: contentX + gutter97,
            y: bodyR.minY + topBarH,
            width: max(40, bodyR.maxX - contentX - gutter97 * 2),
            height: max(40, bodyR.height - topBarH - gutter97 - statusH)
        )

        // 1997 Platinum inset white folder well + recessed 1px bevel (fades smoothly on w97)
        if w97 > 0.01 {
            ctx.addRect(contentFrame.insetBy(dx: -1, dy: -1), fill: SIMD4(0.53, 0.53, 0.56, 1), opacity: w97, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            ctx.addRect(CGRect(x: contentFrame.minX, y: contentFrame.maxY, width: contentFrame.width + 1, height: 1), fill: paper, opacity: w97, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            ctx.addRect(CGRect(x: contentFrame.maxX, y: contentFrame.minY, width: 1, height: contentFrame.height + 1), fill: paper, opacity: w97, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            ctx.addRect(contentFrame, fill: paper, border: SIMD4(0.20, 0.20, 0.22, 1), borderWidthPt: 1.0, opacity: w97, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
        }

        // 2007 OS X Leopard 21pt metallic aluminum bottom status bar (smoothly slides up/down on w07!)
        if w07 > 0.01 {
            let statusR = CGRect(x: bodyR.minX, y: bodyR.maxY - statusH, width: bodyR.width, height: 21.0)
            ctx.addRect(statusR, fill: SIMD4(0.86, 0.86, 0.88, 1), fillBottom: SIMD4(0.76, 0.76, 0.79, 1), opacity: w07, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            ctx.addRect(CGRect(x: statusR.minX, y: statusR.minY, width: statusR.width, height: 1), fill: SIMD4(0.54, 0.54, 0.58, 1), opacity: w07, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            let statusTxt = "\(currentFiles.count) items, 212 GB available"
            let stW = Float(ctx.atlas.measureWidth(text: statusTxt, role: .regular, sizePt: 10.5))
            ctx.drawText(statusTxt, xPt: Float(statusR.midX) - stW * 0.5, yPt: Float(statusR.midY - 6.0), role: .regular, sizePt: 10.5, color: SIMD4(0.18, 0.18, 0.20, 1), opacity: w07, clipPt: bodyClip, layer: layer)
        }

        // MARK: Continuous Scrollbars, Glossy Blue Gel Scroll Knobs & Grow Box (ZERO mid-era pops!)
        let a: CGFloat = 15.0
        let vBarFrac = w84 + w97 + w01 + w07
        let hBarFrac = w84 + w97
        let vBarW: CGFloat = a * CGFloat(vBarFrac)
        let hBarH: CGFloat = a * CGFloat(hBarFrac)
        let sbAreaClip = contentFrame.intersection(bodyClip)

        if vBarFrac > 0.01 {
            // Slide smoothly off the right / bottom edge as vBarW / hBarH shrinks to 0!
            let slideX = a - vBarW
            let slideY = a - hBarH
            let vBar = CGRect(x: contentFrame.maxX - a + slideX, y: contentFrame.minY, width: a, height: max(a * 3, contentFrame.height - a + 1))
            let hBar = CGRect(x: contentFrame.minX, y: contentFrame.maxY - a + slideY, width: max(a * 3, contentFrame.width - a + 1), height: a)
            let growClassic = CGRect(x: contentFrame.maxX - a + slideX, y: contentFrame.maxY - a + slideY, width: a, height: a)

            // 1984 System 1 stipple scrollbars + nested-square grow box
            if w84 > 0.01 {
                drawSystem1ScrollBar(ctx: ctx, rect: vBar, vertical: true, opacity: w84, clip: sbAreaClip, layer: layer)
                drawSystem1ScrollBar(ctx: ctx, rect: hBar, vertical: false, opacity: w84, clip: sbAreaClip, layer: layer)
                ctx.addRect(growClassic, fill: paper, border: ink, borderWidthPt: 1.0, opacity: w84, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)
                ctx.addRect(CGRect(x: growClassic.minX + 5, y: growClassic.minY + 5, width: 7, height: 7), fill: paper, border: ink, borderWidthPt: 1.0, opacity: w84, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)
                ctx.addRect(CGRect(x: growClassic.minX + 3, y: growClassic.minY + 3, width: 6, height: 6), fill: .zero, border: ink, borderWidthPt: 1.0, opacity: w84, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)
            }

            // 1997 Platinum lavender-thumb scrollbars + 3-ridge grow box
            if w97 > 0.01 {
                drawPlatinumScrollBar(ctx: ctx, rect: vBar, vertical: true, opacity: w97, clip: sbAreaClip, layer: layer)
                drawPlatinumScrollBar(ctx: ctx, rect: hBar, vertical: false, opacity: w97, clip: sbAreaClip, layer: layer)
                drawPlatinumGrowBox(ctx: ctx, rect: growClassic, opacity: w97, clip: sbAreaClip, layer: layer)
            }

            // 2001 Aqua & 2007 Leopard vertical scrollbar + glossy blue gel scroll knob + paired bottom arrows + corner resize-dot grip!
            if wAqua > 0.01 {
                let sbTrackR = CGRect(x: contentFrame.maxX - a + slideX, y: contentFrame.minY, width: a, height: contentFrame.height)
                let arrowsH: CGFloat = 26.0
                let trackOnly = CGRect(x: sbTrackR.minX, y: sbTrackR.minY, width: a, height: max(40, sbTrackR.height - a))
                ctx.addRect(trackOnly, fill: SIMD4(0.90, 0.91, 0.93, 1), fillBottom: SIMD4(0.96, 0.96, 0.97, 1), gradientAxis: 1, border: SIMD4(0.70, 0.72, 0.77, 0.9), borderWidthPt: 0.6, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)

                let thumbR = CGRect(x: trackOnly.minX + 1.5, y: trackOnly.minY + 5, width: a - 3, height: min(68, max(24, trackOnly.height - arrowsH - 12)))
                let leoFrac = w07 / max(0.001, wAqua)
                let gelTop = tmLerp4(SIMD4<Float>(0.40, 0.68, 1.0, 1), SIMD4<Float>(0.48, 0.68, 0.96, 1), leoFrac)
                let gelBot = tmLerp4(SIMD4<Float>(0.10, 0.40, 0.90, 1), SIMD4<Float>(0.16, 0.42, 0.82, 1), leoFrac)
                ctx.addRect(thumbR, radiusPt: Float((a - 3) * 0.5), fill: gelTop, fillBottom: gelBot, gradientAxis: 1, border: SIMD4(0.10, 0.30, 0.66, 0.85), borderWidthPt: 0.65, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)
                ctx.addRect(CGRect(x: thumbR.minX + 2, y: thumbR.minY + 3, width: 3.5, height: thumbR.height - 6), radiusPt: 1.75, fill: SIMD4(1, 1, 1, 0.50), opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)

                let upA = CGRect(x: trackOnly.minX, y: trackOnly.maxY - arrowsH, width: a, height: 13)
                let dnA = CGRect(x: trackOnly.minX, y: trackOnly.maxY - 13, width: a, height: 13)
                for (box, sym) in [(upA, "arrowtriangle.up.fill"), (dnA, "arrowtriangle.down.fill")] {
                    ctx.addRect(box, fill: SIMD4(0.97, 0.97, 0.98, 1), fillBottom: SIMD4(0.84, 0.86, 0.90, 1), border: SIMD4(0.66, 0.69, 0.75, 0.9), borderWidthPt: 0.6, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)
                    ctx.drawSymbol(sym, centerXPt: Float(box.midX), centerYPt: Float(box.midY), pointSize: 5.5, role: .bold, color: SIMD4(0.22, 0.24, 0.30, 0.95 * wAqua), clipPt: sbAreaClip, layer: layer)
                }

                // Bottom-right resize grip box (on Leopard, sits inside the right edge of the status bar / content corner!)
                let growR = CGRect(x: sbTrackR.minX, y: sbTrackR.maxY - a, width: a, height: a)
                ctx.addRect(growR, fill: SIMD4(0.93, 0.93, 0.95, 1), border: SIMD4(0.72, 0.74, 0.78, 0.7), borderWidthPt: 0.5, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)
                for row in 0..<3 {
                    for col in 0...row {
                        let dx = growR.maxX - 4 - CGFloat(col) * 3.2
                        let dy = growR.maxY - 4 - CGFloat(2 - row) * 3.2
                        ctx.addRect(CGRect(x: dx - 0.75, y: dy - 0.75, width: 1.5, height: 1.5), radiusPt: 0.75, fill: SIMD4(0.42, 0.44, 0.50, 0.95), opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassEraMorph: true)
                    }
                }
            }
        }

        // Smoothly breathing file content area as scrollbars glide in & out!
        let padL: CGFloat = CGFloat(8.0 * wClassic + 10.0 * wModern)
        let padR: CGFloat = vBarW + CGFloat(6.0 * vBarFrac + 10.0 * (1.0 - vBarFrac))
        let padB: CGFloat = hBarH + CGFloat(10.0 * hBarFrac + 8.0 * (1.0 - hBarFrac))
        let filesArea = CGRect(
            x: contentFrame.minX + padL,
            y: contentFrame.minY + padL,
            width: max(80, contentFrame.width - padL - padR),
            height: max(40, contentFrame.height - padL - padB)
        )
        let filesClip = filesArea.intersection(bodyClip)

        if isListView {
            let rowH: CGFloat = CGFloat(20.0 * wClassic + 26.0 * wModern)
            let rowRad: Float = 0.0 * (wClassic + w07) + 4.0 * w01 + 3.0 * w14 + 5.0 * w26
            for (i, f) in currentFiles.enumerated() {
                let rowR = CGRect(x: filesArea.minX, y: filesArea.minY + CGFloat(i) * (rowH + 2), width: filesArea.width, height: rowH)
                if rowR.minY > filesClip.maxY { break }
                let isSel = (selectedFileID == f.id)
                let stripeA: Float = (i % 2 == 1 && !isSel) ? wModern : 0.0
                if isSel {
                    ctx.addRect(rowR, radiusPt: rowRad, fill: activeFill, clipPt: filesClip, layer: layer, bypassEraMorph: true)
                } else if stripeA > 0.01 {
                    let rf = tmLerp4(SIMD4<Float>(1, 1, 1, 0.04), SIMD4<Float>(0, 0, 0, 0.04), bodyLightFrac)
                    ctx.addRect(rowR, radiusPt: rowRad, fill: rf, opacity: stripeA, clipPt: filesClip, layer: layer, bypassEraMorph: true)
                }
                let tc: SIMD4<Float> = isSel ? SIMD4(1, 1, 1, 0.98) : txtPrimary
                let sc: SIMD4<Float> = isSel ? SIMD4(1, 1, 1, 0.85) : txtSecondary
                let symCol: SIMD4<Float> = isSel ? SIMD4(1, 1, 1, 1) : tmLerp4(f.tint, ink, w84)
                let symSz: CGFloat = CGFloat(11.0 * wClassic + 12.5 * wModern)
                let txtSz: CGFloat = CGFloat(11.0 * wClassic + 12.0 * wModern)
                ctx.drawSymbol(f.symbol, centerXPt: Float(rowR.minX + 14), centerYPt: Float(rowR.midY), pointSize: symSz, role: .medium, color: symCol, clipPt: filesClip, layer: layer)
                ctx.drawText(f.name, xPt: Float(rowR.minX + 30), yPt: Float(rowR.midY - 7.0), role: isSel ? .semibold : .regular, sizePt: txtSz, color: tc, maxWidthPt: rowR.width - 140, clipPt: filesClip, layer: layer)
                ctx.drawText(f.kind, xPt: Float(rowR.maxX - 118), yPt: Float(rowR.midY - 6.5), role: .regular, sizePt: 11.0, color: sc, maxWidthPt: 64, clipPt: filesClip, layer: layer)
                ctx.drawText(f.size, xPt: Float(rowR.maxX - 50), yPt: Float(rowR.midY - 6.5), role: .mono, sizePt: 10.5, color: sc, maxWidthPt: 48, clipPt: filesClip, layer: layer)
                ctx.registerHit(HitRegion(id: "tm_file_\(f.id)", rectPt: rowR, clipRectPt: filesClip, zOrder: zBase + 6, role: .row, label: f.name, isSelected: isSel))
            }
        } else {
            let cellWTarget: CGFloat = CGFloat(92.0 * wClassic + 104.0 * wModern)
            let cols = max(2, Int(floor(filesArea.width / cellWTarget)))
            let cellW = filesArea.width / CGFloat(cols)
            let cellH: CGFloat = CGFloat(78.0 * wClassic + 86.0 * wModern)
            let iconSz: CGFloat = CGFloat(36.0 * wClassic + 44.0 * wModern)
            for (i, f) in currentFiles.enumerated() {
                let col = i % cols
                let row = i / cols
                let cellR = CGRect(x: filesArea.minX + CGFloat(col) * cellW, y: filesArea.minY + CGFloat(row) * cellH, width: cellW, height: cellH)
                if cellR.minY > filesClip.maxY { break }
                let isSel = (selectedFileID == f.id)
                let iconR = CGRect(x: (cellR.midX - iconSz * 0.5).rounded(), y: cellR.minY + 4, width: iconSz, height: iconSz)
                if isSel && wModern > 0.01 {
                    let invM = 1.0 / wModern
                    let boxFill = SIMD4<Float>(0, 0, 0, 0.14) * ((w01 + w07) * invM)
                        + SIMD4<Float>(0.863, 0.863, 0.886, 1) * (w14 * invM)
                        + SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.22) * (w26 * invM)
                    let boxR: Float = 6.0 * ((w01 + w07) * invM) + 5.0 * (w14 * invM) + 12.0 * (w26 * invM)
                    ctx.addRect(iconR.insetBy(dx: -5, dy: -5), radiusPt: boxR, fill: boxFill, opacity: wModern, clipPt: filesClip, layer: layer, bypassEraMorph: true)
                }
                let finderAppKey: String
                switch f.id {
                case "f_zerokit": finderAppKey = "zerokit"
                case "f_settings": finderAppKey = "settings"
                case "f_safari": finderAppKey = "safari"
                case "f_notes": finderAppKey = "notes"
                case "f_terminal": finderAppKey = "terminal"
                case "f_preview": finderAppKey = "preview"
                case "f_hd": finderAppKey = "hd"
                case "f_readme": finderAppKey = "readme"
                default: finderAppKey = f.id
                }
                drawEraAppIcon(ctx: ctx, rect: iconR, appKey: finderAppKey, fallbackSymbol: f.symbol, fallbackTint: f.tint, sw: sw, opacity: 1.0, clipPt: filesClip, layer: layer, isSelected: isSel)

                let displayName: String
                switch f.id {
                case "f_settings":
                    displayName = era.isClassic ? "Control Panel" : (era.is26 ? "System Settings" : "System Prefs")
                case "f_safari":
                    displayName = era.is84 ? "MacDraw" : (era.is97 ? "Internet" : "Safari")
                case "f_notes":
                    displayName = era.is84 ? "MacWrite" : (era.is97 ? "Stickies" : (era.is01 ? "TextEdit" : "Notes"))
                case "f_terminal":
                    displayName = era.is84 ? "MacTerminal" : (era.is97 ? "SimpleText" : "Terminal")
                case "f_preview":
                    displayName = era.is84 ? "MacPaint" : (era.is97 ? "Monitors" : "Preview")
                default:
                    displayName = f.name
                }
                let lblRole: FontRole = era.isClassic ? .medium : (isSel ? .semibold : .regular)
                let lblSz: CGFloat = CGFloat(10.5 * wClassic + 11.0 * wModern)
                let padL: CGFloat = CGFloat(3.0 * wClassic + 5.0 * wModern)
                let lw = min(cellW - 4, CGFloat(ctx.atlas.measureWidth(text: displayName, role: lblRole, sizePt: lblSz)) + padL * 2)
                let lblGap: CGFloat = CGFloat(2.5 * wClassic + 5.5 * wModern)
                let lblH: CGFloat = CGFloat(15.0 * wClassic + 17.0 * wModern)
                let lblR = CGRect(x: (cellR.midX - lw * 0.5).rounded(), y: iconR.maxY + lblGap, width: lw.rounded(), height: lblH)
                if isSel {
                    let selFill = tmLerp4(activeFill, ink, w97)
                    ctx.addRect(lblR, radiusPt: 4.0 * wModern, fill: selFill, clipPt: filesClip, layer: layer, bypassEraMorph: true)
                }
                let tc: SIMD4<Float> = isSel ? SIMD4(1, 1, 1, 1) : txtPrimary
                ctx.drawText(displayName, xPt: Float(lblR.minX + padL), yPt: Float(lblR.minY + CGFloat(1.0 * wClassic + 2.0 * wModern)), role: lblRole, sizePt: lblSz, color: tc, maxWidthPt: lw - 4, clipPt: filesClip, layer: layer)
                ctx.registerHit(HitRegion(id: "tm_file_\(f.id)", rectPt: cellR.insetBy(dx: 4, dy: 2), clipRectPt: filesClip, zOrder: zBase + 6, role: .button, label: displayName, isSelected: isSel))
            }
        }
    }

    // MARK: - Interactive System Settings / Controls Window (All Controls & Chrome Morph 1:1!)

    func buildSettingsWindow(
        ctx: RenderContext,
        rect: CGRect,
        deskClip: CGRect,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        isActive: Bool,
        hoveredID: String?,
        layer: RenderLayer,
        zBase: Int
    ) {
        let era = TMEraFlags(sw)
        let w84 = sw.w84, w97 = sw.w97, w01 = sw.w01, w07 = sw.w07 + sw.w12, w14 = sw.w14, w26 = sw.w26
        let winTitle = era.isClassic ? "Control Panel" : (era.is26 ? "System Settings" : "System Preferences")
        let bodyR = drawEraWindowFrame(
            ctx: ctx, rect: rect, deskClip: deskClip, title: winTitle,
            titlebarHitID: "tm_settings_titlebar", closeID: "tm_settings_close", minID: "tm_settings_min", zoomID: "tm_settings_min",
            sw: sw, isActive: isActive, layer: layer, zBase: zBase
        )
        let bodyClip = bodyR.intersection(deskClip)

        // 2014 Yosemite System Preferences light #ECECEE canvas smoothly fades on w14!
        if w14 > 0.01 {
            let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
            let botR: Float = (5.5 * w14 + 16.0 * w26) * uiScale
            ctx.addRect(CGRect(x: bodyR.minX + 0.75, y: bodyR.minY - 16, width: bodyR.width - 1.5, height: bodyR.height + 16 - 0.75), radiusPt: botR, fill: SIMD4(0.925, 0.925, 0.933, 1), opacity: w14, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
        }

        // Subtle Aqua horizontal pinstripes inside Preferences window smoothly fade across full w01 [0, 1]!
        if w01 > 0.01 {
            var py = bodyR.minY + 2
            while py < bodyR.maxY - 2 {
                ctx.addRect(CGRect(x: bodyR.minX + 1, y: py, width: bodyR.width - 2, height: 1.0), fill: SIMD4(0.84, 0.87, 0.92, 0.55 * w01), clipPt: bodyClip, layer: layer, bypassEraMorph: true)
                py += 3.0
            }
        }

        // Continuous ink palette across all 6 eras!
        let h26 = ctx.isLightMode ? Self.tmYosInk : SIMD4<Float>(0.74, 0.76, 0.80, 0.90)
        let v26 = ctx.isLightMode ? Self.tmYosInk : SIMD4<Float>(0.84, 0.86, 0.90, 0.92)
        let headerCol = SIMD4<Float>(0, 0, 0, 1) * w84 + SIMD4<Float>(0.10, 0.10, 0.12, 1) * w97 + SIMD4<Float>(0.20, 0.22, 0.26, 1) * (w01 + w07) + Self.tmYosInk * w14 + h26 * w26
        let valueCol = SIMD4<Float>(0, 0, 0, 1) * w84 + SIMD4<Float>(0.08, 0.08, 0.10, 1) * w97 + SIMD4<Float>(0.16, 0.18, 0.22, 1) * (w01 + w07) + Self.tmYosInk * w14 + v26 * w26
        let ownLabels = (w14 >= 0.45) && !ctx.palette.isLight

        let x = bodyR.minX + 18.0
        let w = bodyR.width - 36.0
        let topPad: CGFloat = CGFloat(12.0 * (1.0 - w26) + 14.0 * w26)
        let bottomClearance: CGFloat = CGFloat(14.0 * (1.0 - w26) + 26.0 * w26)
        let flexTotal: CGFloat = 15.5 * 5 + 34 + 33 + 22 + 27 + 34 + 26 + 24
        let k = max(0.74, min(1.0, (bodyR.height - topPad - 24 - bottomClearance) / flexTotal))
        var y = bodyR.minY + topPad

        func section(_ title: String) {
            ctx.drawText(title, xPt: Float(x), yPt: Float(y), role: era.yos ? .medium : .semibold, sizePt: 10.0, color: headerCol, clipPt: bodyClip, layer: layer)
            y += 15.5 * k
        }

        // 1. Buttons (Primary + Secondary + Delete + Click Counter)
        section("BUTTONS")
        _ = ctx.macPushButton(id: "tm_set_btn_primary", rect: CGRect(x: x, y: y, width: 78, height: 24), title: "Primary", style: .borderedProminent, isHovered: hoveredID == "tm_set_btn_primary", isPressed: pressedControlID == "tm_set_btn_primary", isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        _ = ctx.macPushButton(id: "tm_set_btn_secondary", rect: CGRect(x: x + 88, y: y, width: 88, height: 24), title: "Secondary", style: .bordered, isHovered: hoveredID == "tm_set_btn_secondary", isPressed: pressedControlID == "tm_set_btn_secondary", isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        _ = ctx.macPushButton(id: "tm_set_btn_delete", rect: CGRect(x: x + 186, y: y, width: 70, height: 24), title: "Delete", style: .destructiveProminent, isHovered: hoveredID == "tm_set_btn_delete", isPressed: pressedControlID == "tm_set_btn_delete", isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        let clickStr: String
        if let note = settingsActionNote {
            clickStr = "Clicks: \(settingsPrimaryClicks) · \(note)"
        } else {
            clickStr = "Clicks: \(settingsPrimaryClicks)"
        }
        let clickX = x + 264
        let clickMaxW = max(24, bodyR.maxX - clickX - 8)
        if settingsActionNote != nil {
            let cw = min(clickMaxW, CGFloat(ctx.atlas.measureWidth(text: clickStr, role: .mono, sizePt: 11.0)) + 10)
            let pillR = CGRect(x: clickX, y: y + 3, width: cw, height: 18)
            let pillFill = SIMD4<Float>(0, 0, 0, 1) * w84 + Self.tmPlatinumIndigo * w97 + SIMD4<Float>(0.10, 0.46, 0.94, 1) * (w01 + w07) + Self.tmYosBlue * w14 + ctx.palette.accent * w26
            let pillRad: Float = 0.0 * (w84 + w97) + 9.0 * (w01 + w07 + w26) + 4.0 * w14
            ctx.addRect(pillR, radiusPt: pillRad, fill: pillFill, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
            ctx.drawText(clickStr, xPt: Float(clickX + 5), yPt: Float(y + 5), role: .mono, sizePt: 11.0, color: SIMD4(1, 1, 1, 1), maxWidthPt: cw - 8, clipPt: bodyClip, layer: layer)
        } else {
            ctx.drawText(clickStr, xPt: Float(clickX + 5), yPt: Float(y + 5), role: .mono, sizePt: 11.0, color: valueCol, maxWidthPt: clickMaxW - 5, clipPt: bodyClip, layer: layer)
        }
        y += 34.0 * k

        // 2. Switches
        section("SWITCHES")
        if ownLabels {
            let l1W = CGFloat(ctx.atlas.measureWidth(text: "Enabled", role: .regular, sizePt: 13.0))
            ctx.drawText("Enabled", xPt: Float(x), yPt: Float(y + 4), role: .regular, sizePt: 13.0, color: Self.tmYosInk, clipPt: bodyClip, layer: layer)
            let s1 = ctx.macSwitch(id: "tm_set_sw_on", origin: CGPoint(x: x + l1W + 8, y: y), label: nil, progress: switchOnSpring.position, isOn: settingsSwitchOn, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            let l2X = s1.maxX + 18
            let l2W = CGFloat(ctx.atlas.measureWidth(text: "Off", role: .regular, sizePt: 13.0))
            ctx.drawText("Off", xPt: Float(l2X), yPt: Float(y + 4), role: .regular, sizePt: 13.0, color: Self.tmYosInk, clipPt: bodyClip, layer: layer)
            _ = ctx.macSwitch(id: "tm_set_sw_off", origin: CGPoint(x: l2X + l2W + 8, y: y), label: nil, progress: switchOffSpring.position, isOn: settingsSwitchOff, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        } else {
            let s1 = ctx.macSwitch(id: "tm_set_sw_on", origin: CGPoint(x: x, y: y), label: "Enabled", progress: switchOnSpring.position, isOn: settingsSwitchOn, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            _ = ctx.macSwitch(id: "tm_set_sw_off", origin: CGPoint(x: s1.maxX + 18, y: y), label: "Off", progress: switchOffSpring.position, isOn: settingsSwitchOff, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        }
        y += 33.0 * k

        // 3. Checkboxes & Radio Group
        section("CHECKBOXES & RADIO")
        func ownLabel(_ text: String, after r: CGRect) -> CGFloat {
            let lw = CGFloat(ctx.atlas.measureWidth(text: text, role: .regular, sizePt: 13.0))
            ctx.drawText(text, xPt: Float(r.maxX), yPt: Float(r.minY + 1), role: .regular, sizePt: 13.0, color: Self.tmYosInk, clipPt: bodyClip, layer: layer)
            return r.maxX + lw
        }
        if ownLabels {
            let c1 = ctx.macCheckbox(id: "tm_set_cb_on", origin: CGPoint(x: x, y: y), label: "", state: settingsChecked ? .on : .off, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            let c1End = ownLabel("Checked", after: c1)
            let c2 = ctx.macCheckbox(id: "tm_set_cb_off", origin: CGPoint(x: c1End + 18, y: y), label: "", state: settingsUnchecked ? .on : .off, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            _ = ownLabel("Unchecked", after: c2)
        } else {
            let c1 = ctx.macCheckbox(id: "tm_set_cb_on", origin: CGPoint(x: x, y: y), label: "Checked", state: settingsChecked ? .on : .off, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            _ = ctx.macCheckbox(id: "tm_set_cb_off", origin: CGPoint(x: c1.maxX + 18, y: y), label: "Unchecked", state: settingsUnchecked ? .on : .off, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        }
        y += 22.0 * k
        if ownLabels {
            let r0 = ctx.macRadioButton(id: "tm_set_rad_0", origin: CGPoint(x: x, y: y), label: "", isSelected: settingsRadio == 0, isWindowActive: true, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            let r0End = ownLabel("Option A", after: r0)
            let r1 = ctx.macRadioButton(id: "tm_set_rad_1", origin: CGPoint(x: r0End + 14, y: y), label: "", isSelected: settingsRadio == 1, isWindowActive: true, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            let r1End = ownLabel("Option B", after: r1)
            let r2 = ctx.macRadioButton(id: "tm_set_rad_2", origin: CGPoint(x: r1End + 14, y: y), label: "", isSelected: settingsRadio == 2, isWindowActive: true, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            _ = ownLabel("Option C", after: r2)
        } else {
            let r0 = ctx.macRadioButton(id: "tm_set_rad_0", origin: CGPoint(x: x, y: y), label: "Option A", isSelected: settingsRadio == 0, isWindowActive: true, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            let r1 = ctx.macRadioButton(id: "tm_set_rad_1", origin: CGPoint(x: r0.maxX + 14, y: y), label: "Option B", isSelected: settingsRadio == 1, isWindowActive: true, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
            _ = ctx.macRadioButton(id: "tm_set_rad_2", origin: CGPoint(x: r1.maxX + 14, y: y), label: "Option C", isSelected: settingsRadio == 2, isWindowActive: true, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        }
        y += 27.0 * k

        // 4. Segmented Control
        section("SEGMENTED CONTROL")
        _ = ctx.macSegmentedControl(idPrefix: "tm_set_seg", rect: CGRect(x: x, y: y, width: min(w, 300), height: 24), segments: ["General", "Display", "Sound"], selectedIndex: settingsSegment, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        y += 34.0 * k

        // 5. Slider & Progress Bar
        section("SLIDER & PROGRESS")
        let slW = min(w - 52, 260)
        settingsSliderRect = CGRect(x: x, y: y, width: slW, height: 18)
        _ = ctx.macSlider(id: "tm_set_slider", rect: settingsSliderRect, value: settingsSlider, tickCount: 5, isDragging: false, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        ctx.drawText("\(Int((settingsSlider * 100).rounded()))%", xPt: Float(settingsSliderRect.maxX + 12), yPt: Float(y + 1), role: .mono, sizePt: 11.0, color: valueCol, clipPt: bodyClip, layer: layer)
        y += 26.0 * k
        ctx.macProgressBar(rect: CGRect(x: x, y: y, width: slW, height: 14), progress: settingsSlider, isWindowActive: true, clipPt: bodyClip, layer: layer)
        y += 24.0 * k

        // 6. Pop-Up Menu
        let popR = CGRect(x: x, y: min(y, bodyR.maxY - bottomClearance - 24), width: 144, height: 24)
        _ = ctx.macPopUpButton(id: "tm_set_popup", rect: popR, selectedTitle: popUpOptions[settingsPopUpIdx], isHovered: hoveredID == "tm_set_popup", isOpen: settingsPopUpOpen, isWindowActive: true, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        if settingsPopUpOpen {
            buildSettingsPopUpMenu(ctx: ctx, era: era, popR: popR, deskClip: deskClip, hoveredID: hoveredID, zBase: zBase)
        }
    }

    /// Era-authentic open pop-up menu (1984 sharp B/W, 1997 Platinum bevel, 2001/2007/2014 light frosted, 2026 Liquid Glass).
    private func buildSettingsPopUpMenu(ctx: RenderContext, era: TMEraFlags, popR: CGRect, deskClip: CGRect, hoveredID: String?, zBase: Int) {
        let itemH: CGFloat = era.isClassic ? 18.0 : 22.0
        let pad: CGFloat = era.isClassic ? 2.0 : 4.0
        let mH = CGFloat(popUpOptions.count) * itemH + pad * 2
        let mW: CGFloat = 144.0
        let mR = CGRect(x: popR.minX, y: popR.minY - mH - (era.isClassic ? 1 : 4), width: mW, height: mH)
        let ink = SIMD4<Float>(0, 0, 0, 1)

        let textCol: SIMD4<Float>
        let hiFill: SIMD4<Float>
        let hiRadius: Float
        if era.is84 {
            ctx.addRect(mR.offsetBy(dx: 2, dy: 2), fill: ink, clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
            ctx.addRect(mR, fill: SIMD4(1, 1, 1, 1), border: ink, borderWidthPt: 1.0, clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
            textCol = ink; hiFill = ink; hiRadius = 0
        } else if era.is97 {
            ctx.addRect(mR.offsetBy(dx: 2, dy: 2), fill: SIMD4(0, 0, 0, 0.35), clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
            ctx.addRect(mR, fill: SIMD4(0.867, 0.867, 0.875, 1), border: SIMD4(0.10, 0.10, 0.12, 1), borderWidthPt: 1.0, clipPt: deskClip, layer: .overlay, specialMaterial: 6.0, bypassEraMorph: true)
            ctx.addRect(CGRect(x: mR.minX + 1, y: mR.minY + 1, width: mR.width - 2, height: 1), fill: SIMD4(1, 1, 1, 0.95), clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
            ctx.addRect(CGRect(x: mR.minX + 1, y: mR.minY + 1, width: 1, height: mR.height - 2), fill: SIMD4(1, 1, 1, 0.95), clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
            textCol = ink; hiFill = Self.tmPlatinumIndigo; hiRadius = 0
        } else if era.is01 || era.is07 {
            ctx.addSoftShadow(mR, radiusPt: 4, sigmaPt: 10, offsetYPt: 5, color: SIMD4(0, 0, 0, 0.34), clipPt: deskClip, layer: .overlay)
            ctx.addRect(mR, radiusPt: era.is01 ? 4 : 5, fill: SIMD4(0.98, 0.98, 0.99, 0.95), border: SIMD4(0, 0, 0, 0.22), borderWidthPt: 0.6, clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
            textCol = SIMD4(0.06, 0.06, 0.08, 1)
            hiFill = SIMD4(0.24, 0.52, 0.94, 1)
            hiRadius = 0
        } else if era.yos {
            ctx.addSoftShadow(mR, radiusPt: 5, sigmaPt: 12, offsetYPt: 5, color: SIMD4(0, 0, 0, 0.26), clipPt: deskClip, layer: .overlay)
            ctx.addRect(mR, radiusPt: 5, fill: SIMD4(0.965, 0.965, 0.970, 0.96), border: SIMD4(0, 0, 0, 0.16), borderWidthPt: 0.5, clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
            textCol = Self.tmYosInk; hiFill = Self.tmYosBlue; hiRadius = 0
        } else {
            ctx.addSoftShadow(mR, radiusPt: 10, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, 0.32), clipPt: deskClip, layer: .overlay)
            ctx.addLiquidGlass(mR, radiusPt: 10, clipPt: deskClip, layer: .overlay)
            textCol = ctx.palette.textPrimary; hiFill = ctx.palette.accent; hiRadius = 5
        }

        for (i, opt) in popUpOptions.enumerated() {
            let inset: CGFloat = era.is26 ? 4 : (era.isClassic ? 1 : 0)
            let rr = CGRect(x: mR.minX + inset, y: mR.minY + pad + CGFloat(i) * itemH, width: mR.width - inset * 2, height: itemH)
            let hov = (hoveredID == "tm_set_popup_item_\(i)")
            if hov {
                if era.is01 || era.is07 {
                    ctx.addRect(rr, radiusPt: hiRadius, fill: SIMD4(0.36, 0.62, 0.98, 1), fillBottom: SIMD4(0.12, 0.40, 0.88, 1), clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
                } else {
                    ctx.addRect(rr, radiusPt: hiRadius, fill: hiFill, clipPt: deskClip, layer: .overlay, bypassEraMorph: true)
                }
            }
            let tc: SIMD4<Float> = hov ? SIMD4(1, 1, 1, 1) : textCol
            if i == settingsPopUpIdx {
                ctx.drawSymbol("checkmark", centerXPt: Float(rr.minX + 11), centerYPt: Float(rr.midY), pointSize: era.isClassic ? 9 : 10, role: .bold, color: tc, clipPt: deskClip, layer: .overlay)
            }
            ctx.drawText(opt, xPt: Float(rr.minX + 22), yPt: Float(rr.midY - 7), role: era.isClassic ? .medium : .regular, sizePt: era.isClassic ? 11.5 : 12.0, color: tc, clipPt: deskClip, layer: .overlay)
            ctx.registerHit(HitRegion(id: "tm_set_popup_item_\(i)", rectPt: rr, clipRectPt: deskClip, zOrder: zBase + 60, role: .button, label: opt))
        }
    }

    // MARK: - Classic Era-Authentic "About ZeroKit" Dialog

    func buildAboutZeroKitDialog(
        ctx: RenderContext,
        rect: CGRect,
        deskClip: CGRect,
        sw: (w84: Float, w97: Float, w01: Float, w07: Float, w12: Float, w14: Float, w26: Float),
        isActive: Bool,
        hoveredID: String?,
        layer: RenderLayer,
        zBase: Int
    ) {
        let era = TMEraFlags(sw)
        let w84 = sw.w84, w97 = sw.w97, w01 = sw.w01, w07 = sw.w07 + sw.w12, w14 = sw.w14, w26 = sw.w26
        let eraInfo = AppleUIEra.nearest(to: eraProgress)
        let winTitle = era.is84 ? "About the Finder…" : "About ZeroKit"
        let bodyR = drawEraWindowFrame(
            ctx: ctx, rect: rect, deskClip: deskClip, title: winTitle,
            titlebarHitID: "tm_about_titlebar", closeID: "tm_about_close", minID: "tm_about_close", zoomID: "tm_about_close",
            sw: sw, isActive: isActive, isUtilityDialog: true, layer: layer, zBase: zBase
        )
        let bodyClip = bodyR.intersection(deskClip)

        if w14 > 0.01 {
            let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
            let botR: Float = (5.5 * w14 + 16.0 * w26) * uiScale
            ctx.addRect(CGRect(x: bodyR.minX + 0.75, y: bodyR.minY - 16, width: bodyR.width - 1.5, height: bodyR.height + 16 - 0.75), radiusPt: botR, fill: SIMD4(0.925, 0.925, 0.933, 1), opacity: w14, clipPt: bodyClip, layer: layer, bypassEraMorph: true)
        }

        if w01 > 0.01 {
            var py = bodyR.minY + 2
            while py < bodyR.maxY - 2 {
                ctx.addRect(CGRect(x: bodyR.minX + 1, y: py, width: bodyR.width - 2, height: 1.0), fill: SIMD4(0.84, 0.87, 0.92, 0.55 * w01), clipPt: bodyClip, layer: layer, bypassEraMorph: true)
                py += 3.0
            }
        }

        let titleCol = SIMD4<Float>(0, 0, 0, 1) * w84 + SIMD4<Float>(0, 0, 0, 0.96) * w97 + SIMD4<Float>(0.06, 0.06, 0.08, 1) * (w01 + w07) + Self.tmYosInk * w14 + ctx.palette.textPrimary * w26
        let subCol = SIMD4<Float>(0, 0, 0, 1) * w84 + SIMD4<Float>(0.12, 0.12, 0.14, 1) * w97 + SIMD4<Float>(0.26, 0.28, 0.32, 1) * (w01 + w07) + SIMD4<Float>(0.30, 0.30, 0.33, 1) * w14 + ctx.palette.textSecondary * w26
        let mutedCol = SIMD4<Float>(0, 0, 0, 1) * w84 + SIMD4<Float>(0.22, 0.22, 0.26, 1) * w97 + SIMD4<Float>(0.40, 0.42, 0.46, 1) * (w01 + w07) + SIMD4<Float>(0.44, 0.44, 0.47, 1) * w14 + ctx.palette.textMuted * w26

        let iconSz: CGFloat = 54.0
        let iconR = CGRect(x: (bodyR.midX - iconSz * 0.5).rounded(), y: bodyR.minY + 18, width: iconSz, height: iconSz)
        drawEraAppIcon(ctx: ctx, rect: iconR, appKey: "zerokit", fallbackSymbol: "bolt.fill", fallbackTint: SIMD4(0.12, 0.48, 0.98, 1), sw: sw, opacity: 1.0, clipPt: bodyClip, layer: layer)

        let titleStr = "ZeroKit Metal UI"
        let tw = Float(ctx.atlas.measureWidth(text: titleStr, role: .bold, sizePt: 15.0))
        ctx.drawText(titleStr, xPt: Float(bodyR.midX) - tw * 0.5, yPt: Float(iconR.maxY + 12), role: .bold, sizePt: 15.0, color: titleCol, clipPt: bodyClip, layer: layer)

        let eraStr = "\(eraInfo.yearLabel) · \(eraInfo.shortName) · 1 NSView"
        let ew = Float(ctx.atlas.measureWidth(text: eraStr, role: .medium, sizePt: 11.5))
        ctx.drawText(eraStr, xPt: Float(bodyR.midX) - ew * 0.5, yPt: Float(iconR.maxY + 34), role: .medium, sizePt: 11.5, color: subCol, clipPt: bodyClip, layer: layer)

        let subStr = "40 years of Apple UI in a single Metal shader."
        let subW = Float(ctx.atlas.measureWidth(text: subStr, role: .regular, sizePt: 11.0))
        ctx.drawText(subStr, xPt: Float(bodyR.midX) - subW * 0.5, yPt: Float(iconR.maxY + 54), role: .regular, sizePt: 11.0, color: mutedCol, clipPt: bodyClip, layer: layer)

        let btnW: CGFloat = 192.0
        let btnR = CGRect(x: bodyR.midX - btnW * 0.5, y: bodyR.maxY - 40, width: btnW, height: 26)
        _ = ctx.macPushButton(
            id: "tm_toggle_vortex",
            rect: btnR,
            title: temporalVortexEnabled ? "Sync Style: On" : "Sync Window Style",
            style: .borderedProminent,
            isHovered: hoveredID == "tm_toggle_vortex",
            isPressed: pressedControlID == "tm_toggle_vortex",
            isWindowActive: true,
            clipPt: bodyClip,
            layer: layer,
            zOrder: zBase + 10
        )
    }
}
