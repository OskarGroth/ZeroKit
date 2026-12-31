import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI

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

    private func finderDisplayName(for f: FinderFile, era: TMEraFlags) -> String {
        switch f.id {
        case "f_settings":
            return era.isClassic ? "Control Panel" : (era.is26 ? "System Settings" : "System Prefs")
        case "f_safari":
            return era.is84 ? "MacDraw" : (era.is97 ? "Internet" : "Safari")
        case "f_notes":
            return era.is84 ? "MacWrite" : (era.is97 ? "Stickies" : (era.is01 ? "TextEdit" : "Notes"))
        case "f_terminal":
            return era.is84 ? "MacTerminal" : (era.is97 ? "SimpleText" : "Terminal")
        case "f_preview":
            return era.is84 ? "MacPaint" : (era.is97 ? "Monitors" : "Preview")
        default:
            return f.name
        }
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

        // Authentic per-era macOS Desktop icon dimensions (32px classic -> 48pt Aqua -> 58pt Leopard/Yosemite -> cleanly scaled 48pt macOS 27),
        // tightly matched label gap and vertical grid pitch.
        let iconSz: CGFloat = (32.0 * CGFloat(w84) + 32.0 * CGFloat(w97) + 48.0 * CGFloat(w01) + 58.0 * CGFloat(w07) + 58.0 * CGFloat(w14) + 48.0 * CGFloat(w26)) * uiScale
        let labelGap: CGFloat = 1.5 * CGFloat(w84) + 2.0 * CGFloat(w97) + 3.0 * CGFloat(w01) + 3.5 * CGFloat(w07) + 4.0 * CGFloat(w14) + 3.5 * CGFloat(w26)
        let pitch: CGFloat = (68.0 * CGFloat(w84) + 72.0 * CGFloat(w97) + 86.0 * CGFloat(w01) + 96.0 * CGFloat(w07) + 98.0 * CGFloat(w14) + 84.0 * CGFloat(w26)) * uiScale
        let lblSz: CGFloat = CGFloat(10.0 * w84 + 10.0 * w97 + 12.0 * w01 + 12.0 * w07 + 12.0 * w14 + 11.0 * w26)
        let lblRole: FontRole = w84 >= 0.5 ? .regular : ((w97 >= 0.5 || w26 >= 0.5) ? .medium : .regular)

        for (idx, icon) in desktopIcons.enumerated() {
            let cx = deskR.maxX - icon.relPos.x
            let y = deskR.minY + (icon.userMoved ? icon.relPos.y : (42.0 + CGFloat(idx) * pitch))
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
                ctx.addRect(iconBox.insetBy(dx: -4, dy: -4), radiusPt: cr, fill: isSel ? selFill : hovFill, border: isSel ? selBord : .zero, borderWidthPt: 1.0, opacity: wModern, clipPt: deskR, layer: .cardOverlays, bypassStyleTransform: true)
            }

            let appKey: String
            if icon.id == "tm_desk_hd" { appKey = "hd" }
            else if icon.id == "tm_desk_app" { appKey = "zerokit" }
            else { appKey = "readme" }
            drawEraAppIcon(ctx: ctx, rect: iconBox, appKey: appKey, fallbackSymbol: icon.symbol, fallbackTint: icon.tint, sw: sw, opacity: 1.0, clipPt: deskR, layer: .cardOverlays, isSelected: isSel)

            let titleText = (icon.id == "tm_desk_hd" && w84 >= 0.5) ? "System Disk" : icon.title
            let padH: CGFloat = CGFloat(4.0 * wClassic + 6.0 * wModern)
            let tw = CGFloat(ctx.atlas.measureWidth(text: titleText, role: lblRole, sizePt: lblSz))
            let lw = (tw + padH * 2).rounded()
            let lh: CGFloat = CGFloat(14.0 * wClassic + 17.0 * wModern).rounded()
            let lblR = CGRect(x: (iconBox.midX - lw * 0.5).rounded(), y: (iconBox.maxY + labelGap).rounded(), width: lw, height: lh)

            // Classic white strip (or black/indigo inverted selection strip) smoothly fades out into OS X transparent drop-shadow label!
            if wClassic > 0.01 {
                let invC = 1.0 / wClassic
                let classicFill: SIMD4<Float> = isSel
                    ? (SIMD4<Float>(0, 0, 0, 1) * (w84 * invC) + Self.tmPlatinumIndigo * (w97 * invC))
                    : SIMD4<Float>(1, 1, 1, 1)
                ctx.addRect(lblR, radiusPt: 0, fill: classicFill, opacity: wClassic, clipPt: deskR, layer: .cardOverlays, bypassStyleTransform: true)
            }
            if wModern > 0.01 {
                let invM = 1.0 / wModern
                let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
                if isSel {
                    let pillTop = SIMD4<Float>(0.10, 0.36, 0.84, 0.95) * m01
                        + SIMD4<Float>(0.306, 0.573, 0.925, 0.96) * m07
                        + SIMD4<Float>(0.0, 0.478, 1.0, 0.92) * m14
                        + SIMD4<Float>(0.0, 0.349, 0.820, 0.96) * m26 // #0059D1 live macOS selectedContentBackgroundColor
                    let pillBot = SIMD4<Float>(0.10, 0.36, 0.84, 0.95) * m01
                        + SIMD4<Float>(0.118, 0.392, 0.847, 0.96) * m07
                        + SIMD4<Float>(0.0, 0.478, 1.0, 0.92) * m14
                        + SIMD4<Float>(0.0, 0.349, 0.820, 0.96) * m26
                    let pillR: Float = 8.5 * (m01 + m07 + m26) + 4.0 * m14
                    ctx.addRect(lblR, radiusPt: pillR, fill: pillTop, fillBottom: pillBot, opacity: wModern, clipPt: deskR, layer: .cardOverlays, bypassStyleTransform: true)
                } else {
                    ctx.drawText(titleText, xPt: Float(lblR.minX + padH), yPt: Float(lblR.midY - lblSz * 0.55) + 1.6, role: lblRole, sizePt: lblSz, color: SIMD4(0, 0, 0, 0.28 * wModern), clipPt: deskR, layer: .cardOverlays)
                    ctx.drawText(titleText, xPt: Float(lblR.minX + padH), yPt: Float(lblR.midY - lblSz * 0.55) + 0.8, role: lblRole, sizePt: lblSz, color: SIMD4(0, 0, 0, 0.60 * wModern), clipPt: deskR, layer: .cardOverlays)
                }
            }

            let textCol: SIMD4<Float> = isSel
                ? SIMD4<Float>(1, 1, 1, 0.98)
                : (SIMD4<Float>(0, 0, 0, 1) * wClassic + SIMD4<Float>(1, 1, 1, 0.98) * wModern)
            ctx.drawText(titleText, xPt: Float(lblR.minX + padH), yPt: Float(lblR.midY - lblSz * 0.55), role: lblRole, sizePt: lblSz, color: textCol, clipPt: deskR, layer: .cardOverlays)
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
            ctx.addRect(lblR, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), opacity: wClassic, clipPt: deskR, layer: .cardOverlays, bypassStyleTransform: true)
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
        ctx.addRect(r, fill: paper, border: ink, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, materialTag: 1.0, bypassStyleTransform: true)
        let startBox = vertical ? CGRect(x: r.minX, y: r.minY, width: r.width, height: a) : CGRect(x: r.minX, y: r.minY, width: a, height: r.height)
        let endBox = vertical ? CGRect(x: r.minX, y: r.maxY - a, width: r.width, height: a) : CGRect(x: r.maxX - a, y: r.minY, width: a, height: r.height)
        ctx.addRect(startBox, fill: paper, border: ink, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
        ctx.addRect(endBox, fill: paper, border: ink, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
        ctx.drawSymbol(vertical ? "arrowtriangle.up" : "arrowtriangle.left", centerXPt: Float(startBox.midX), centerYPt: Float(startBox.midY), pointSize: 8.0, role: .bold, color: SIMD4(0, 0, 0, opacity), clipPt: clip, layer: layer)
        ctx.drawSymbol(vertical ? "arrowtriangle.down" : "arrowtriangle.right", centerXPt: Float(endBox.midX), centerYPt: Float(endBox.midY), pointSize: 8.0, role: .bold, color: SIMD4(0, 0, 0, opacity), clipPt: clip, layer: layer)
        let thumb = vertical
            ? CGRect(x: r.minX, y: startBox.maxY - 1, width: r.width, height: a)
            : CGRect(x: startBox.maxX - 1, y: r.minY, width: a, height: r.height)
        ctx.addRect(thumb, fill: paper, border: ink, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
    }

    /// 1997 Mac OS 8 Platinum: recessed track, beveled arrow boxes, lavender thumb with 3 grip ridges.
    private func drawPlatinumScrollBar(ctx: RenderContext, rect r: CGRect, vertical: Bool, opacity: Float, clip: CGRect, layer: RenderLayer) {
        guard opacity > 0.01 else { return }
        let frameCol = SIMD4<Float>(0.20, 0.20, 0.22, 1)
        let a: CGFloat = 16.0
        ctx.addRect(r, fill: SIMD4(0.74, 0.74, 0.77, 1), border: frameCol, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
        if vertical {
            ctx.addRect(CGRect(x: r.minX + 1, y: r.minY + 1, width: 1, height: r.height - 2), fill: SIMD4(0.55, 0.55, 0.58, 1), opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
        } else {
            ctx.addRect(CGRect(x: r.minX + 1, y: r.minY + 1, width: r.width - 2, height: 1), fill: SIMD4(0.55, 0.55, 0.58, 1), opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
        }
        let startBox = vertical ? CGRect(x: r.minX, y: r.minY, width: r.width, height: a) : CGRect(x: r.minX, y: r.minY, width: a, height: r.height)
        let endBox = vertical ? CGRect(x: r.minX, y: r.maxY - a, width: r.width, height: a) : CGRect(x: r.maxX - a, y: r.minY, width: a, height: r.height)
        for (box, sym) in [(startBox, vertical ? "arrowtriangle.up.fill" : "arrowtriangle.left.fill"), (endBox, vertical ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")] {
            ctx.addRect(box, fill: SIMD4(0.87, 0.87, 0.89, 1), border: frameCol, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, materialTag: 6.0, bypassStyleTransform: true)
            ctx.drawSymbol(sym, centerXPt: Float(box.midX), centerYPt: Float(box.midY), pointSize: 6.0, role: .bold, color: SIMD4(0.10, 0.10, 0.12, opacity), clipPt: clip, layer: layer)
        }
        // Authentic Mac OS 8.0 fixed 16x16 square lavender thumb (proportional Smart Scrolling arrived in Mac OS 8.5 in 1998!)
        let len: CGFloat = 16.0
        let thumb = vertical
            ? CGRect(x: r.minX, y: startBox.maxY - 1, width: r.width, height: len)
            : CGRect(x: startBox.maxX - 1, y: r.minY, width: len, height: r.height)
        ctx.addRect(thumb, fill: SIMD4(0.70, 0.70, 0.90, 1), border: frameCol, borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, materialTag: 6.0, bypassStyleTransform: true)
        for g in -1...1 {
            if vertical {
                let gy = thumb.midY + CGFloat(g) * 3.0 - 1.0
                ctx.addRect(CGRect(x: thumb.minX + 4, y: gy, width: thumb.width - 8, height: 1), fill: SIMD4(0.30, 0.30, 0.52, 1), opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: thumb.minX + 4, y: gy + 1, width: thumb.width - 8, height: 1), fill: SIMD4(0.92, 0.92, 1.0, 1), opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
            } else {
                let gx = thumb.midX + CGFloat(g) * 3.0 - 1.0
                ctx.addRect(CGRect(x: gx, y: thumb.minY + 4, width: 1, height: thumb.height - 8), fill: SIMD4(0.30, 0.30, 0.52, 1), opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: gx + 1, y: thumb.minY + 4, width: 1, height: thumb.height - 8), fill: SIMD4(0.92, 0.92, 1.0, 1), opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
            }
        }
    }

    /// 1997 Platinum bottom-right grow box with 3 diagonal ridges.
    private func drawPlatinumGrowBox(ctx: RenderContext, rect g: CGRect, opacity: Float, clip: CGRect, layer: RenderLayer) {
        guard opacity > 0.01 else { return }
        ctx.addRect(g, fill: SIMD4(0.87, 0.87, 0.89, 1), border: SIMD4(0.20, 0.20, 0.22, 1), borderWidthPt: 1.0, opacity: opacity, clipPt: clip, layer: layer, materialTag: 6.0, bypassStyleTransform: true)
        for d in 0..<3 {
            let span = 3 + d * 3
            for k in 0...span {
                let px = g.maxX - 3 - CGFloat(span - k) - 1
                let py = g.maxY - 3 - CGFloat(k) - 1
                ctx.addRect(CGRect(x: px, y: py, width: 1, height: 1), fill: SIMD4(0.34, 0.34, 0.38, 1), opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: px + 1, y: py, width: 1, height: 1), fill: SIMD4(1, 1, 1, 0.95), opacity: opacity, clipPt: clip, layer: layer, bypassStyleTransform: true)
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
        let winTitle = era.is84 ? "System Disk" : selectedFolder.title

        let bodyR = drawEraWindowFrame(
            ctx: ctx, rect: rect, deskClip: deskClip, title: winTitle,
            titlebarHitID: "tm_finder_titlebar", closeID: "tm_finder_close", minID: "tm_finder_min", zoomID: "tm_finder_zoom",
            sw: sw, isActive: isActive, hasUnifiedToolbar: true, sidebarWidth: sbW, layer: layer, zBase: zBase
        )
        let bodyClip = bodyR.intersection(deskClip)

        // Continuous ink palette calibrated to live macOS 27.2 DarkAqua & Yosemite NSAppearanceNameVibrantDark!
        let ink = SIMD4<Float>(0, 0, 0, 1)
        let paper = SIMD4<Float>(1, 1, 1, 1)
        let yosIsDark = !ctx.hostIsLightMode
        let p26 = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.847) : SIMD4<Float>(1, 1, 1, 0.847)
        let s26 = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.498) : SIMD4<Float>(1, 1, 1, 0.549)
        let h26 = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.098) : SIMD4<Float>(1, 1, 1, 0.098)
        let p14 = yosIsDark ? SIMD4<Float>(0.95, 0.96, 0.98, 0.94) : Self.tmYosInk
        let s14 = yosIsDark ? SIMD4<Float>(0.88, 0.90, 0.95, 0.62) : SIMD4<Float>(0.36, 0.36, 0.40, 1)
        let h14 = yosIsDark ? SIMD4<Float>(1, 1, 1, 0.11) : SIMD4<Float>(0.784, 0.784, 0.808, 1)
        let sel26Active = ctx.hostIsLightMode ? SIMD4<Float>(0.0, 0.392, 0.882, 1) : SIMD4<Float>(0.0, 0.349, 0.820, 1) // #0064E1 / #0059D1
        let sel26Inactive = ctx.hostIsLightMode ? SIMD4<Float>(0.863, 0.863, 0.863, 1) : SIMD4<Float>(0.275, 0.275, 0.275, 1) // #DCDCDC / #464646
        let sel26 = isActive ? sel26Active : sel26Inactive

        let wHistInk = w84 + w97 + wAqua
        let wAdaptInk = w14 + w26
        let lightP = (ink * w84 + SIMD4<Float>(0, 0, 0, 0.94) * w97 + SIMD4<Float>(0.07, 0.07, 0.09, 1) * wAqua) / max(0.001, wHistInk)
        let lightS = (ink * w84 + SIMD4<Float>(0.10, 0.10, 0.12, 0.92) * w97 + SIMD4<Float>(0.30, 0.32, 0.36, 1) * wAqua) / max(0.001, wHistInk)
        let adaptP = (p14 * w14 + p26 * w26) / max(0.001, wAdaptInk)
        let adaptS = (s14 * w14 + s26 * w26) / max(0.001, wAdaptInk)
        // Switch polarity cleanly at 0.62 (sRGB 0.46 WCAG luminance midpoint where blended Snow Leopard -> Yosemite Dark flips dark!)
        let crossDark35 = yosIsDark && w07 > 0.05 && w14 > 0.05
        let useAdaptInk = (wAdaptInk > 0.62)
        let txtPrimary = useAdaptInk ? adaptP : lightP
        let txtSecondary = useAdaptInk ? adaptS : (crossDark35 ? SIMD4<Float>(0.08, 0.09, 0.11, 0.96) : lightS)
        var hairline: SIMD4<Float> = ink * w84
        hairline += SIMD4<Float>(0.40, 0.40, 0.44, 1) * w97
        hairline += SIMD4<Float>(0.66, 0.69, 0.75, 1) * wAqua
        hairline += h14 * w14
        hairline += h26 * w26
        let yosInactiveSel = yosIsDark ? SIMD4<Float>(0.29, 0.295, 0.32, 1) : SIMD4<Float>(0.78, 0.78, 0.81, 1)
        let activeFill: SIMD4<Float>
        if crossDark35 {
            activeFill = isActive ? SIMD4<Float>(0.0, 0.36, 0.84, 1.0) : SIMD4<Float>(0.20, 0.21, 0.24, 1.0)
        } else {
            let aquaSel = isActive ? SIMD4<Float>(0.10, 0.46, 0.94, 1) : SIMD4<Float>(0.70, 0.72, 0.76, 1)
            let yosSel = isActive ? Self.tmYosBlue : yosInactiveSel
            var sum: SIMD4<Float> = ink * w84
            sum += Self.tmPlatinumIndigo * w97
            sum += aquaSel * wAqua
            sum += yosSel * w14
            sum += sel26 * w26
            activeFill = sum
        }
        let bodyLightFrac: Float = (useAdaptInk && !ctx.hostIsLightMode) ? 0.0 : 1.0

        let contentX = bodyR.minX + sbW
        // Top strip height: 2026 unifies title + view-mode pill directly into the 34pt titlebar (0pt extra second row!)
        let topBarH: CGFloat = CGFloat(21.0 * w84 + 24.0 * w97 + 28.0 * w01 + 28.0 * w07 + 28.0 * w14 + 0.0 * w26)
        let unifiedToolFrac: CGFloat = CGFloat(w07 + w14)
        let sbTopY: CGFloat = bodyR.minY + topBarH * unifiedToolFrac
        let statusH: CGFloat = CGFloat(21.0 * w07 + 20.0 * w26)
        let sbH: CGFloat = max(40, bodyR.maxY - sbTopY - CGFloat(21.0 * w07))

        // Finder DETAIL canvas for 2001 Aqua, 2009 Snow Leopard (pure white), and 2014 Yosemite (white Light / #232429 Dark)!
        let detailWhiteA = (w01 + w07 + w14) * (1.0 - w26)
        if detailWhiteA > 0.01 {
            let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
            let botDetailR: Float = (5.5 * w14) * uiScale
            let detailClip = CGRect(x: contentX, y: sbTopY, width: max(0, bodyR.maxX - contentX), height: sbH).intersection(bodyClip)
            let yosDetailBg = yosIsDark ? SIMD4<Float>(0.145, 0.149, 0.165, 1.0) : paper
            let detailBg = (paper * (w01 + w07) + yosDetailBg * w14) / max(0.001, w01 + w07 + w14)
            ctx.addRect(
                CGRect(x: bodyR.minX + 0.75, y: bodyR.minY - 16, width: bodyR.width - 1.5, height: bodyR.height + 16 - 0.75),
                radiusPt: botDetailR,
                fill: detailBg,
                opacity: detailWhiteA,
                clipPt: detailClip,
                layer: layer,
                bypassStyleTransform: true
            )
        }

        // MARK: Continuous Finder Sidebar (Aqua -> Snow Leopard -> Yosemite Vibrancy -> 2026 Attached Full-Height Sidebar!)
        if sbW > 1.0 && wModern > 0.01 {
            let sbR = CGRect(x: bodyR.minX, y: sbTopY, width: max(20, sbW), height: max(40, sbH))
            let sbClip = sbR.intersection(bodyClip)

            // 2001 Aqua & 2009 Snow Leopard opaque sidebar fills (#EBF0F7 -> Snow Leopard icy blue-slate #DCE2EB -> #D1D7E2 active / #E8E8E8 inactive)
            let wSbAquaLeo = w01 + w07
            if wSbAquaLeo > 0.01 {
                let invAL = 1.0 / wSbAquaLeo
                let sbTop07 = isActive ? SIMD4<Float>(0.863, 0.886, 0.922, 1.0) : SIMD4<Float>(0.910, 0.910, 0.910, 1.0)
                let sbBot07 = isActive ? SIMD4<Float>(0.820, 0.843, 0.886, 1.0) : SIMD4<Float>(0.910, 0.910, 0.910, 1.0)
                let sbFillTop = SIMD4<Float>(0.92, 0.94, 0.97, 1.0) * (w01 * invAL) + sbTop07 * (w07 * invAL)
                let sbFillBot = SIMD4<Float>(0.92, 0.94, 0.97, 1.0) * (w01 * invAL) + sbBot07 * (w07 * invAL)
                let sbDiv = SIMD4<Float>(0.70, 0.74, 0.80, 1.0) * (w01 * invAL)
                    + SIMD4<Float>(0.651, 0.682, 0.722, 1.0) * (w07 * invAL)
                ctx.addRect(sbR, fill: sbFillTop, fillBottom: sbFillBot, opacity: wSbAquaLeo, clipPt: sbClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: sbR.maxX - 1, y: sbR.minY, width: 1, height: sbR.height), fill: sbDiv, opacity: wSbAquaLeo, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            }
            // 2014 OS X Yosemite REAL behind-window NSVisualEffectView vibrancy (genuine Yosemite col14 flat vibrancy shader!)
            let yosSbVibA = w14 * (1.0 - w26)
            if yosSbVibA > 0.01 {
                let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
                let sbBotR: Float = 5.5 * uiScale
                let sbGlassR = CGRect(x: sbR.minX, y: sbR.minY - 16, width: sbR.width + 16, height: sbR.height + 16)
                let yosSbTint = yosIsDark ? SIMD4<Float>(0.115, 0.122, 0.142, 0.30) : SIMD4<Float>(0.93, 0.94, 0.96, 0.55)
                ctx.addLiquidGlass(sbGlassR, radiusPt: sbBotR, tint: yosSbTint, border: .zero, borderWidthPt: 0, opacity: yosSbVibA, clipPt: sbClip, layer: layer)
                let yosRim = yosIsDark ? SIMD4<Float>(1, 1, 1, isActive ? 0.16 : 0.11) : SIMD4<Float>(0, 0, 0, isActive ? 0.24 : 0.16)
                let yosSbDiv = yosIsDark ? SIMD4<Float>(1, 1, 1, 0.11) : SIMD4<Float>(0.784, 0.784, 0.808, 1)
                ctx.addRect(CGRect(x: sbR.minX, y: sbR.minY, width: 0.65, height: max(0, sbR.height - CGFloat(sbBotR))), fill: yosRim, opacity: yosSbVibA, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: sbR.maxX - 1, y: sbR.minY, width: 1, height: sbR.height), fill: yosSbDiv, opacity: yosSbVibA, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            }

            let invM = 1.0 / wModern
            let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
            let sbHeaderTitle = w07 >= 0.5 ? "PLACES" : ((w14 + w26) >= 0.5 ? "Favorites" : "FAVORITES")
            let headerCol: SIMD4<Float>
            if useAdaptInk {
                let h14Col = yosIsDark ? SIMD4<Float>(0.92, 0.94, 0.98, 0.74) : SIMD4<Float>(0.36, 0.36, 0.40, 1)
                headerCol = (h14Col * w14 + s26 * w26) / max(0.001, w14 + w26)
            } else if crossDark35 {
                headerCol = SIMD4<Float>(0.08, 0.09, 0.12, 0.98)
            } else {
                headerCol = (SIMD4<Float>(0.38, 0.44, 0.53, 1) * w01 + SIMD4<Float>(0.369, 0.420, 0.482, 1) * w07) / max(0.001, w01 + w07)
            }
            let headerSz: CGFloat = CGFloat(9.5 * (m01 + m07) + 11.0 * m14 + 10.5 * m26)
            let headerX = Float(sbR.minX + 10.0 + 3.0 * CGFloat(m26))
            if w07 > 0.05 && !crossDark35 {
                ctx.drawText(sbHeaderTitle, xPt: headerX, yPt: Float(sbR.minY + 10), role: .bold, sizePt: headerSz, color: SIMD4(1, 1, 1, 0.82 * w07), clipPt: sbClip, layer: layer)
            }
            ctx.drawText(sbHeaderTitle, xPt: headerX, yPt: Float(sbR.minY + 9), role: .bold, sizePt: headerSz, color: headerCol, opacity: wModern, clipPt: sbClip, layer: layer)

            let rowStep: CGFloat = CGFloat(28.0 * m01 + 24.0 * (m07 + m14) + 26.0 * m26)
            let rowInsetX: CGFloat = CGFloat(6.0 * m01 + 8.0 * m26)
            let rowH: CGFloat = CGFloat(24.0 * m01 + 22.0 * (m07 + m14) + 23.0 * m26)
            let rowRad: Float = 4.0 * m01 + 0.0 * (m07 + m14) + 7.0 * m26

            for (i, folder) in SidebarFolder.allCases.enumerated() {
                let rowY = sbR.minY + 26 + CGFloat(i) * rowStep
                let rowR = CGRect(x: sbR.minX + rowInsetX, y: rowY, width: max(10, sbR.width - rowInsetX * 2 - (rowInsetX < 1 ? 1 : 0)), height: rowH)
                let isSel = (selectedFolder == folder)
                let isHov = (hoveredID == "tm_sb_\(folder.rawValue)")

                if isSel {
                    let top01 = isActive ? SIMD4<Float>(0.24, 0.54, 0.96, 1) : SIMD4<Float>(0.72, 0.75, 0.80, 1)
                    let bot01 = isActive ? SIMD4<Float>(0.08, 0.40, 0.88, 1) : SIMD4<Float>(0.64, 0.67, 0.72, 1)
                    let top07 = isActive ? SIMD4<Float>(0.416, 0.631, 0.894, 1) : SIMD4<Float>(0.74, 0.76, 0.80, 1)
                    let bot07 = isActive ? SIMD4<Float>(0.180, 0.431, 0.808, 1) : SIMD4<Float>(0.65, 0.67, 0.71, 1)
                    let yosSel = yosIsDark
                        ? SIMD4<Float>(1.0, 1.0, 1.0, isActive ? 0.16 : 0.09)
                        : SIMD4<Float>(0.0, 0.0, 0.0, isActive ? 0.12 : 0.07) // Yosemite vibrant translucent row selection!
                    let topFill = top01 * m01 + top07 * m07 + yosSel * m14 + sel26 * m26
                    let botFill = bot01 * m01 + bot07 * m07 + yosSel * m14 + sel26 * m26
                    ctx.addRect(rowR, radiusPt: rowRad, fill: topFill, fillBottom: botFill, opacity: wModern, clipPt: sbClip, layer: layer, bypassStyleTransform: true)
                    if w07 > 0.01 && isActive {
                        ctx.addRect(CGRect(x: rowR.minX, y: rowR.minY, width: rowR.width, height: 1), fill: SIMD4(0.306, 0.522, 0.804, 1), opacity: w07, clipPt: sbClip, layer: layer, bypassStyleTransform: true)
                        ctx.addRect(CGRect(x: rowR.minX, y: rowR.maxY - 1, width: rowR.width, height: 1), fill: SIMD4(0.145, 0.361, 0.714, 1), opacity: w07, clipPt: sbClip, layer: layer, bypassStyleTransform: true)
                    }
                } else if isHov {
                    let hovFill = tmLerp4(SIMD4<Float>(1, 1, 1, 0.08), SIMD4<Float>(0, 0, 0, 0.06), bodyLightFrac)
                    ctx.addRect(rowR, radiusPt: rowRad, fill: hovFill, opacity: wModern, clipPt: sbClip, layer: layer, bypassStyleTransform: true)
                }

                let unselTc = tmLerp4(p26, Self.tmYosInk, bodyLightFrac)
                let yosSelCross = max(0, min(1, (m14 - 0.58) / 0.16))
                let yosSelTextCol = yosIsDark ? SIMD4<Float>(1, 1, 1, isActive ? 0.96 : 0.82) : Self.tmYosInk
                let crossSelLight = yosIsDark && m07 > 0.15 && m14 > 0.15 && m14 <= 0.62
                let selTc = crossSelLight ? Self.tmYosInk : tmLerp4(SIMD4<Float>(1, 1, 1, isActive ? 0.96 : 0.84), yosSelTextCol, yosSelCross)
                let tc = isSel ? selTc : unselTc

                let unselIc = SIMD4<Float>(0.18, 0.40, 0.78, 1) * m01
                    + SIMD4<Float>(0.220, 0.471, 0.847, 1) * m07
                    + (yosIsDark ? SIMD4<Float>(0.82, 0.84, 0.90, 0.86) : SIMD4<Float>(0.42, 0.42, 0.46, 1)) * m14
                    + (isActive ? ctx.palette.accent : s26) * m26
                let yosSelIconCol = yosIsDark ? SIMD4<Float>(1, 1, 1, isActive ? 0.96 : 0.82) : SIMD4<Float>(0.38, 0.38, 0.42, 1)
                let ic = isSel ? (crossSelLight ? SIMD4<Float>(0.14, 0.16, 0.22, 0.96) : tmLerp4(SIMD4<Float>(1, 1, 1, isActive ? 0.96 : 0.84), yosSelIconCol, yosSelCross)) : unselIc

                let iconOffX: CGFloat = CGFloat(13.0 * (m01 + m26) + 18.0 * (m07 + m14))
                let iconX = rowR.minX + iconOffX
                ctx.drawSymbol(folder.symbol, centerXPt: Float(iconX), centerYPt: Float(rowR.midY), pointSize: 11.5, role: .medium, color: SIMD4(ic.x, ic.y, ic.z, ic.w * wModern), clipPt: sbClip, layer: layer)
                let txtRole: FontRole = (isSel && w07 >= 0.5) ? .bold : (isSel && (w01 >= 0.5 || w26 >= 0.5) ? .semibold : .regular)
                let rowFontSz: CGFloat = CGFloat(11.5 * m07 + 12.0 * (1.0 - m07))
                if isSel && w07 > 0.05 && isActive {
                    ctx.drawText(folder.title, xPt: Float(iconX + 13), yPt: Float(rowR.midY - 6.0), role: txtRole, sizePt: rowFontSz, color: SIMD4(0, 0, 0, 0.32 * w07), maxWidthPt: max(0, rowR.maxX - iconX - 16), clipPt: sbClip, layer: layer)
                }
                ctx.drawText(folder.title, xPt: Float(iconX + 13), yPt: Float(rowR.midY - 7.0), role: txtRole, sizePt: rowFontSz, color: tc, opacity: wModern, maxWidthPt: max(0, rowR.maxX - iconX - 16), clipPt: sbClip, layer: layer)
                if wModern >= wClassic {
                    ctx.registerHit(HitRegion(id: "tm_sb_\(folder.rawValue)", rectPt: rowR, clipRectPt: sbClip, zOrder: zBase + 6, role: .button, label: folder.title, isSelected: isSel))
                }
            }
        }

        let currentFiles = files(for: selectedFolder)

        // Working Icon / List View Switcher (glides cleanly from right -> Snow Leopard left-toolbar -> right Yosemite / 2026 Unified Titlebar Capsule!)
        func drawViewToggles(in strip: CGRect, btnW: CGFloat, btnH: CGFloat, opacity: Float, clip: CGRect) {
            guard opacity > 0.01 else { return }
            let invM = 1.0 / max(0.001, wModern)
            let m01 = w01 * invM, m07 = w07 * invM, m14 = w14 * invM, m26 = w26 * invM
            let mHist = m01 + m07 + m14
            let gapX: CGFloat = CGFloat(2.0 * (1.0 - m07))
            let rightIconsX = strip.maxX - btnW * 2 - gapX - CGFloat(8.0 * (1.0 - m26) + 10.0 * m26)
            let snowIconsX = bodyR.minX + 74
            let iconsX = rightIconsX + (snowIconsX - rightIconsX) * CGFloat(m07)
            let viewIconsR = CGRect(x: iconsX.rounded(), y: (strip.midY - btnH * 0.5).rounded(), width: btnW, height: btnH)
            let viewListR = CGRect(x: viewIconsR.maxX + gapX, y: viewIconsR.minY, width: btnW, height: btnH)

            // 2026 Liquid Glass toolbar segmented capsule vs historical Yosemite/Snow Leopard segmented buttons:
            // Crossfade cleanly across 4.5 (mutually exclusive opacities around 0.50 -> zero stacked double buttons!)
            let cap26Alpha = max(0, min(1, (m26 - 0.50) / 0.32)) * opacity
            let histBtnAlpha = max(0, min(1, (mHist - 0.50) / 0.32)) * opacity
            if cap26Alpha > 0.01 {
                let capH: CGFloat = 20.0
                let capR = CGRect(x: viewIconsR.minX - 2, y: round(strip.midY - capH * 0.5), width: (viewListR.maxX - viewIconsR.minX) + 4, height: capH)
                let capFill = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.055) : SIMD4<Float>(1, 1, 1, 0.085)
                let capBord = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.11) : SIMD4<Float>(1, 1, 1, 0.16)
                ctx.addRect(capR, radiusPt: Float(capH * 0.5), fill: capFill, border: capBord, borderWidthPt: 0.65, opacity: cap26Alpha, clipPt: clip, layer: layer, bypassStyleTransform: true)
                let selBase = isListView ? viewListR : viewIconsR
                let selR = CGRect(x: selBase.minX, y: capR.minY + 2, width: selBase.width, height: capR.height - 4)
                let selPillCol = ctx.hostIsLightMode ? SIMD4<Float>(1, 1, 1, 0.88) : SIMD4<Float>(1, 1, 1, 0.16)
                let selPillBord = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.14)
                ctx.addRect(selR, radiusPt: Float(selR.height * 0.5), fill: selPillCol, border: selPillBord, borderWidthPt: 0.5, opacity: cap26Alpha, clipPt: clip, layer: layer, bypassStyleTransform: true)
            }
            if histBtnAlpha > 0.01 {
                let invH = 1.0 / max(0.001, mHist)
                let h01 = m01 * invH, h07 = m07 * invH, h14 = m14 * invH
                let offTop = SIMD4<Float>(0.96, 0.97, 0.98, 1) * h01
                    + SIMD4<Float>(0.980, 0.980, 0.984, 1) * h07
                    + (yosIsDark ? SIMD4<Float>(0.235, 0.240, 0.262, 1) : SIMD4<Float>(0.97, 0.97, 0.98, 1)) * h14
                let offBot = SIMD4<Float>(0.90, 0.92, 0.95, 1) * h01
                    + SIMD4<Float>(0.839, 0.839, 0.855, 1) * h07
                    + (yosIsDark ? SIMD4<Float>(0.205, 0.210, 0.232, 1) : SIMD4<Float>(0.94, 0.94, 0.96, 1)) * h14
                let selTop = activeFill * h01
                    + SIMD4<Float>(0.424, 0.424, 0.447, 1) * h07 // Authentic Snow Leopard depressed textured segment (#6C6C72 -> #525257)!
                    + (yosIsDark ? SIMD4<Float>(0.35, 0.36, 0.40, 1) : SIMD4<Float>(0.79, 0.79, 0.81, 1)) * h14 // Authentic Yosemite selected toolbar segment!
                let selBot = SIMD4<Float>(0.34, 0.68, 1.0, 1) * h01
                    + SIMD4<Float>(0.322, 0.322, 0.341, 1) * h07
                    + (yosIsDark ? SIMD4<Float>(0.31, 0.32, 0.36, 1) : SIMD4<Float>(0.79, 0.79, 0.81, 1)) * h14
                let segBord = hairline * h01 + (yosIsDark ? SIMD4<Float>(1, 1, 1, 0.16) : hairline) * h14 + SIMD4<Float>(0.471, 0.471, 0.494, 1) * h07
                if h07 > 0.01 {
                    let joinedR = viewIconsR.union(viewListR)
                    ctx.addRect(joinedR.offsetBy(dx: 0, dy: 0.75), radiusPt: 3.5, fill: SIMD4(1, 1, 1, 0.42), opacity: h07 * histBtnAlpha, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                }
                for (idx, item) in [(viewIconsR, !isListView), (viewListR, isListView)].enumerated() {
                    let (r, sel) = item
                    if h07 > 0.5 {
                        // Joined outer-only rounded pill for Snow Leopard textured segmented toggle
                        let extL: CGFloat = idx == 0 ? 0 : 7
                        let extR: CGFloat = idx == 1 ? 0 : 7
                        let shapeR = CGRect(x: r.minX - extL, y: r.minY, width: r.width + extL + extR, height: r.height)
                        let rClip = r.intersection(bodyClip)
                        ctx.addRect(shapeR, radiusPt: 3.5, fill: sel ? selTop : offTop, fillBottom: sel ? selBot : offBot, opacity: histBtnAlpha, clipPt: rClip, layer: layer, bypassStyleTransform: true)
                        if sel {
                            ctx.addRect(CGRect(x: r.minX, y: r.minY + 0.8, width: r.width, height: 2.5), fill: SIMD4(0, 0, 0, 0.32), fillBottom: SIMD4(0, 0, 0, 0), opacity: histBtnAlpha, clipPt: rClip, layer: layer, bypassStyleTransform: true)
                        }
                    } else {
                        ctx.addRect(r, radiusPt: 4.0, fill: sel ? selTop : offTop, fillBottom: sel ? selBot : offBot, border: segBord, borderWidthPt: 0.6, opacity: histBtnAlpha, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                    }
                }
                if h07 > 0.5 {
                    let joinedR = viewIconsR.union(viewListR)
                    ctx.addRect(CGRect(x: round(viewIconsR.maxX), y: joinedR.minY + 1, width: 0.75, height: joinedR.height - 2), fill: segBord, opacity: histBtnAlpha, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                    ctx.addRect(joinedR, radiusPt: 3.5, fill: .zero, border: segBord, borderWidthPt: 0.75, opacity: histBtnAlpha, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                }
            }
            let yosGlyphCross = max(0, min(1, (m14 - 0.38) / 0.24))
            for (r, sym, sel, hid, lbl) in [(viewIconsR, "square.grid.2x2", !isListView, "tm_finder_view_icons", "Icon View"), (viewListR, "list.bullet", isListView, "tm_finder_view_list", "List View")] {
                let yosSelGlyph = yosIsDark ? SIMD4<Float>(1, 1, 1, 0.96) : SIMD4<Float>(0.18, 0.18, 0.20, 1)
                let histSelGlyph = tmLerp4(SIMD4<Float>(1, 1, 1, 1), yosSelGlyph, yosGlyphCross)
                let selGlyph = tmLerp4(histSelGlyph, p26, m26)
                let unselGlyph = tmLerp4(txtPrimary, s26, m26)
                let gc = sel ? selGlyph : unselGlyph
                let symCol = SIMD4<Float>(gc.x, gc.y, gc.z, gc.w * opacity)
                let symSz = CGFloat(10.5 * (1.0 - m26) + 9.5 * m26)
                ctx.drawSymbol(sym, centerXPt: Float(r.midX), centerYPt: Float(r.midY), pointSize: symSz, role: .medium, color: symCol, clipPt: clip, layer: layer)
                if wModern >= wClassic {
                    ctx.registerHit(HitRegion(id: hid, rectPt: r, clipRectPt: clip, zOrder: zBase + 16, role: .button, label: lbl, isSelected: sel))
                }
            }
        }

        // MARK: Continuous Top Info / Subheader Strip + 2009 Snow Leopard & 2014 Yosemite Unified Full-Width Toolbar + Sliding Bottom Status Bar!
        let gutter97: CGFloat = 0.0

        // 1984 System 1 3-column info bar (Geneva 9 regular) + crisp 1px/1px/1px double rule (inset 1pt so outer 1px black frame stays unbroken!)
        if w84 > 0.01 {
            let infoR = CGRect(x: bodyR.minX + 1, y: bodyR.minY, width: max(0, bodyR.width - 2), height: 18)
            ctx.addRect(infoR, fill: paper, opacity: w84, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            let leftS = "\(currentFiles.count) items"
            let midS = "312K in disk"
            let rightS = "88K available"
            let midW = Float(ctx.atlas.measureWidth(text: midS, role: .regular, sizePt: 9.5))
            let rightW = Float(ctx.atlas.measureWidth(text: rightS, role: .regular, sizePt: 9.5))
            ctx.drawText(leftS, xPt: Float(infoR.minX + 9), yPt: Float(infoR.minY + 3.5), role: .regular, sizePt: 9.5, color: ink, opacity: w84, clipPt: bodyClip, layer: layer)
            ctx.drawText(midS, xPt: Float(infoR.midX) - midW * 0.5, yPt: Float(infoR.minY + 3.5), role: .regular, sizePt: 9.5, color: ink, opacity: w84, clipPt: bodyClip, layer: layer)
            ctx.drawText(rightS, xPt: Float(infoR.maxX - 9) - rightW, yPt: Float(infoR.minY + 3.5), role: .regular, sizePt: 9.5, color: ink, opacity: w84, clipPt: bodyClip, layer: layer)
            ctx.addRect(CGRect(x: infoR.minX, y: infoR.maxY, width: infoR.width, height: 1.0), fill: ink, opacity: w84, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: infoR.minX, y: infoR.maxY + 1.0, width: infoR.width, height: 1.0), fill: paper, opacity: w84, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: infoR.minX, y: infoR.maxY + 2.0, width: infoR.width, height: 1.0), fill: ink, opacity: w84, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
        }

        // 1997 Platinum centered status strip (Geneva 10 regular) + crisp 1px beveled divider
        if w97 > 0.01 {
            let headR = CGRect(x: bodyR.minX, y: bodyR.minY + 1, width: bodyR.width, height: 21)
            let infoStr = "\(currentFiles.count) items, 1.2 GB available"
            let iw = CGFloat(ctx.atlas.measureWidth(text: infoStr, role: .regular, sizePt: 10.0))
            ctx.drawText(infoStr, xPt: Float(headR.midX - iw * 0.5), yPt: Float(headR.midY - 6.0), role: .regular, sizePt: 10.0, color: ink, opacity: w97, maxWidthPt: headR.width - 12, clipPt: bodyClip, layer: layer)
            ctx.addRect(CGRect(x: headR.minX, y: headR.maxY, width: headR.width, height: 1), fill: SIMD4(0.53, 0.53, 0.56, 1), opacity: w97, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: headR.minX, y: headR.maxY + 1, width: headR.width, height: 1), fill: paper, opacity: w97, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
        }

        // 2001+ Modern subheader / 2007 Leopard & 2014 Yosemite seamless unified full-width toolbars!
        if wModern > 0.01 {
            if w07 > 0.01 {
                // Full-width unified Snow Leopard satin-silver toolbar seamlessly continuing titlebar bottom (#D0D0D0 -> #AEAEAE active)!
                let leoToolR = CGRect(x: bodyR.minX + 0.75, y: bodyR.minY, width: bodyR.width - 1.5, height: topBarH)
                let topT = isActive ? SIMD4<Float>(0.816, 0.816, 0.816, 1) : SIMD4<Float>(0.902, 0.902, 0.902, 1)
                let botT = isActive ? SIMD4<Float>(0.682, 0.682, 0.682, 1) : SIMD4<Float>(0.839, 0.839, 0.839, 1)
                ctx.addRect(leoToolR, fill: topT, fillBottom: botT, opacity: w07, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: leoToolR.minX, y: leoToolR.maxY - 1, width: leoToolR.width, height: 1), fill: isActive ? SIMD4(0.318, 0.318, 0.325, 1) : SIMD4(0.651, 0.651, 0.667, 1), opacity: w07, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)

                // Snow Leopard Back/Forward (< | >) textured segmented pill at x = 10..64 (exact #68686C border & crisp #202022 active chevron!)
                let navR = CGRect(x: leoToolR.minX + 10, y: (leoToolR.midY - 10).rounded(), width: 54, height: 20)
                ctx.addRect(navR.offsetBy(dx: 0, dy: 0.75), radiusPt: 3.5, fill: SIMD4(1, 1, 1, 0.44), opacity: w07, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(navR, radiusPt: 3.5, fill: SIMD4(0.980, 0.980, 0.984, 1), fillBottom: SIMD4(0.839, 0.839, 0.855, 1), border: SIMD4(0.408, 0.408, 0.424, 1), borderWidthPt: 0.80, opacity: w07, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: round(navR.midX), y: navR.minY + 1, width: 0.75, height: navR.height - 2), fill: SIMD4(0.48, 0.48, 0.50, 1), opacity: w07, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                let navGlyph = SIMD4<Float>(0.125, 0.125, 0.133, (isActive ? 0.96 : 0.48) * w07)
                ctx.drawSymbol("chevron.left", centerXPt: Float(navR.minX + 13.5), centerYPt: Float(navR.midY), pointSize: 9.0, role: .semibold, color: navGlyph, clipPt: bodyClip, layer: layer)
                ctx.drawSymbol("chevron.right", centerXPt: Float(navR.maxX - 13.5), centerYPt: Float(navR.midY), pointSize: 9.0, role: .semibold, color: SIMD4(navGlyph.x, navGlyph.y, navGlyph.z, navGlyph.w * 0.38), clipPt: bodyClip, layer: layer)

                // Snow Leopard right-aligned recessed white capsule Search field (fades out cleanly before 3.5 so placeholder never washes out on Yosemite dark toolbar!)
                let searchAlpha = max(0, min(1, (w07 - 0.52) / 0.35))
                let searchW = min(120.0, max(76.0, leoToolR.width - 156.0))
                if searchW >= 76.0 && searchAlpha > 0.01 {
                    let searchR = CGRect(x: leoToolR.maxX - searchW - 10, y: (leoToolR.midY - 9.5).rounded(), width: searchW, height: 19)
                    ctx.addRect(searchR.offsetBy(dx: 0, dy: 0.75), radiusPt: 9.5, fill: SIMD4(1, 1, 1, 0.48), opacity: searchAlpha, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                    ctx.addRect(searchR, radiusPt: 9.5, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0.463, 0.463, 0.486, 1), borderWidthPt: 0.75, opacity: searchAlpha, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                    let sClip = searchR.insetBy(dx: 2, dy: 1).intersection(bodyClip)
                    ctx.addRect(CGRect(x: searchR.minX + 3, y: searchR.minY + 0.75, width: searchR.width - 6, height: 1.8), radiusPt: 1.0, fill: SIMD4(0, 0, 0, 0.14 * searchAlpha), fillBottom: SIMD4(0, 0, 0, 0), clipPt: sClip, layer: layer, bypassStyleTransform: true)
                    ctx.drawSymbol("magnifyingglass", centerXPt: Float(searchR.minX + 12), centerYPt: Float(searchR.midY), pointSize: 9.5, role: .semibold, color: SIMD4(0.42, 0.42, 0.45, 0.90 * searchAlpha), clipPt: sClip, layer: layer)
                    ctx.drawText("Search", xPt: Float(searchR.minX + 22), yPt: Float(searchR.midY - 6.0), role: .regular, sizePt: 10.5, color: SIMD4(0.38, 0.38, 0.42, 0.95 * searchAlpha), maxWidthPt: max(20, searchR.width - 28), clipPt: sClip, layer: layer)
                }
            }
            if w14 > 0.01 {
                // Full-width unified Yosemite toolbar seamlessly continuing titlebar bottom (Light & NSAppearanceNameVibrantDark!)
                let yosToolR = CGRect(x: bodyR.minX, y: bodyR.minY, width: bodyR.width, height: topBarH)
                let topY = yosIsDark
                    ? (isActive ? SIMD4<Float>(0.196, 0.200, 0.220, 1) : SIMD4<Float>(0.176, 0.180, 0.200, 1))
                    : (isActive ? SIMD4<Float>(0.894, 0.894, 0.910, 1) : SIMD4<Float>(0.961, 0.961, 0.969, 1))
                let botY = yosIsDark
                    ? (isActive ? SIMD4<Float>(0.165, 0.169, 0.188, 1) : SIMD4<Float>(0.176, 0.180, 0.200, 1))
                    : (isActive ? SIMD4<Float>(0.835, 0.835, 0.855, 1) : SIMD4<Float>(0.961, 0.961, 0.969, 1))
                let yosToolA = w14 * (1.0 - w26 * 0.5)
                let yosRim = yosIsDark ? SIMD4<Float>(1, 1, 1, isActive ? 0.16 : 0.11) : SIMD4<Float>(0, 0, 0, isActive ? 0.24 : 0.16)
                let yosToolSep = yosIsDark ? SIMD4<Float>(0.08, 0.085, 0.095, 1) : SIMD4<Float>(0.74, 0.74, 0.77, 1)
                ctx.addRect(yosToolR, fill: topY, fillBottom: botY, opacity: yosToolA, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: yosToolR.minX, y: yosToolR.minY, width: 0.65, height: yosToolR.height), fill: yosRim, opacity: yosToolA, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: yosToolR.maxX - 0.65, y: yosToolR.minY, width: 0.65, height: yosToolR.height), fill: yosRim, opacity: yosToolA, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: yosToolR.minX, y: yosToolR.maxY - 1, width: yosToolR.width, height: 1), fill: yosToolSep, opacity: yosToolA, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            }
            let subR = CGRect(x: contentX, y: bodyR.minY, width: max(40, bodyR.maxX - contentX), height: topBarH)
            let subLabelW = wModern * (1.0 - w07 - w14 - w26)
            if subLabelW > 0.01 {
                let subLabel = "\(currentFiles.count) items · \(selectedFolder.title)"
                ctx.drawText(subLabel, xPt: Float(subR.minX + 12), yPt: Float(subR.midY - 6.5), role: .regular, sizePt: 11.0, color: txtSecondary, opacity: subLabelW, maxWidthPt: max(20, subR.width - 94), clipPt: bodyClip, layer: layer)
                ctx.addRect(CGRect(x: subR.minX, y: subR.maxY - 1, width: subR.width, height: 1), fill: hairline, opacity: subLabelW, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            }
            // In 2026 Tahoe, view-mode capsule glides up into the unified 34pt titlebar opposite "Applications"!
            let titleStripR = CGRect(x: contentX, y: rect.minY, width: max(40, rect.maxX - contentX), height: max(28, bodyR.minY - rect.minY))
            let toggleY = subR.minY + (titleStripR.minY - subR.minY) * CGFloat(w26)
            let toggleH = max(24, subR.height + (titleStripR.height - subR.height) * CGFloat(w26))
            let toggleStrip = CGRect(x: contentX, y: toggleY, width: max(40, bodyR.maxX - contentX), height: toggleH)
            let toggleClip = (w26 > 0.05) ? rect.intersection(deskClip) : bodyClip
            drawViewToggles(in: toggleStrip, btnW: CGFloat(29.0 * w07 + 28.0 * (w01 + w14) + 24.0 * w26), btnH: CGFloat(20.0 * (w07 + w14) + 22.0 * w01 + 16.0 * w26), opacity: wModern, clip: toggleClip)

            // Subtle 2026 Finder bottom status caption (fades in cleanly past 4.55 so 4.5 has no faint ghost text, 5.0 matches exact 0.80!)
            let foot26A = max(0, min(1, (w26 - 0.58) / 0.30))
            if foot26A > 0.01 {
                let footTxt = "\(currentFiles.count) items, 412 GB available"
                let fw = Float(ctx.atlas.measureWidth(text: footTxt, role: .regular, sizePt: 10.0))
                let footMidX = Float(contentX + max(40, bodyR.maxX - contentX) * 0.5)
                ctx.drawText(footTxt, xPt: footMidX - fw * 0.5, yPt: Float(bodyR.maxY - 17.0), role: .regular, sizePt: 10.0, color: txtSecondary, opacity: foot26A * 0.80, clipPt: bodyClip, layer: layer)
            }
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
            ctx.addRect(contentFrame.insetBy(dx: -1, dy: -1), fill: SIMD4(0.53, 0.53, 0.56, 1), opacity: w97, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: contentFrame.minX, y: contentFrame.maxY, width: contentFrame.width + 1, height: 1), fill: paper, opacity: w97, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: contentFrame.maxX, y: contentFrame.minY, width: 1, height: contentFrame.height + 1), fill: paper, opacity: w97, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(contentFrame, fill: paper, border: SIMD4(0.20, 0.20, 0.22, 1), borderWidthPt: 1.0, opacity: w97, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
        }

        // 2009 OS X Snow Leopard 21pt luminous satin-silver bottom status bar (#DCDCDC -> #C1C1C1 active, #ECECEC -> #DFDFDF inactive)!
        if w07 > 0.01 {
            let statusR = CGRect(x: bodyR.minX, y: bodyR.maxY - statusH, width: bodyR.width, height: statusH)
            let statusClip = statusR.intersection(bodyClip)
            let stTop = isActive ? SIMD4<Float>(0.863, 0.863, 0.863, 1) : SIMD4<Float>(0.925, 0.925, 0.925, 1)
            let stBot = isActive ? SIMD4<Float>(0.757, 0.757, 0.757, 1) : SIMD4<Float>(0.875, 0.875, 0.875, 1)
            let stRule = isActive ? SIMD4<Float>(0.545, 0.545, 0.565, 1) : SIMD4<Float>(0.710, 0.710, 0.725, 1)
            ctx.addRect(statusR, fill: stTop, fillBottom: stBot, opacity: w07, clipPt: statusClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: statusR.minX, y: statusR.minY, width: statusR.width, height: 1), fill: stRule, opacity: w07, clipPt: statusClip, layer: layer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: statusR.minX, y: statusR.minY + 1, width: statusR.width, height: 1), fill: SIMD4(1, 1, 1, 0.55), opacity: w07, clipPt: statusClip, layer: layer, bypassStyleTransform: true)
            let statusTxtA = max(0, min(1, (w07 - 0.56) / 0.34))
            if statusTxtA > 0.01 {
                let statusTxt = "\(currentFiles.count) items, 212 GB available"
                let stW = Float(ctx.atlas.measureWidth(text: statusTxt, role: .regular, sizePt: 10.5))
                let tx = Float(statusR.midX) - stW * 0.5
                let ty = Float(statusR.midY - 6.0)
                ctx.drawText(statusTxt, xPt: tx, yPt: ty + 1.0, role: .regular, sizePt: 10.5, color: SIMD4(1, 1, 1, 0.65 * statusTxtA), clipPt: statusClip, layer: layer)
                ctx.drawText(statusTxt, xPt: tx, yPt: ty, role: .regular, sizePt: 10.5, color: isActive ? SIMD4(0.14, 0.14, 0.16, 1) : SIMD4(0.38, 0.38, 0.40, 1), opacity: statusTxtA, clipPt: statusClip, layer: layer)
            }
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
                ctx.addRect(growClassic, fill: paper, border: ink, borderWidthPt: 1.0, opacity: w84, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: growClassic.minX + 5, y: growClassic.minY + 5, width: 7, height: 7), fill: paper, border: ink, borderWidthPt: 1.0, opacity: w84, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: growClassic.minX + 3, y: growClassic.minY + 3, width: 6, height: 6), fill: .zero, border: ink, borderWidthPt: 1.0, opacity: w84, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)
            }

            // 1997 Platinum lavender-thumb scrollbars + 3-ridge grow box
            if w97 > 0.01 {
                drawPlatinumScrollBar(ctx: ctx, rect: vBar, vertical: true, opacity: w97, clip: sbAreaClip, layer: layer)
                drawPlatinumScrollBar(ctx: ctx, rect: hBar, vertical: false, opacity: w97, clip: sbAreaClip, layer: layer)
                drawPlatinumGrowBox(ctx: ctx, rect: growClassic, opacity: w97, clip: sbAreaClip, layer: layer)
            }

            // 2001 Aqua & 2009 Snow Leopard vertical scrollbar + glossy blue gel scroll knob + paired bottom arrows + corner resize-dot grip!
            if wAqua > 0.01 {
                let leoFrac = w07 / max(0.001, wAqua)
                let sbTrackR = CGRect(x: contentFrame.maxX - a + slideX, y: contentFrame.minY, width: a, height: contentFrame.height)
                let arrowsH: CGFloat = 26.0
                // On Aqua the grow box occupies the bottom 15pt of the scrollbar column; on Snow Leopard it moves cleanly into the status bar!
                let trackOnly = CGRect(x: sbTrackR.minX, y: sbTrackR.minY, width: a, height: max(40, sbTrackR.height - a * CGFloat(1.0 - leoFrac)))
                // 3-stop horizontal concave vertical scrollbar trough (#DCDCE0 left -> #F4F4F6 center -> #E6E6EA right)
                let halfTrackW = trackOnly.width * 0.5
                ctx.addRect(CGRect(x: trackOnly.minX, y: trackOnly.minY, width: halfTrackW, height: trackOnly.height), fill: SIMD4(0.863, 0.863, 0.878, 1), fillBottom: SIMD4(0.957, 0.957, 0.965, 1), gradientAxis: 1, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: trackOnly.minX + halfTrackW, y: trackOnly.minY, width: trackOnly.width - halfTrackW, height: trackOnly.height), fill: SIMD4(0.957, 0.957, 0.965, 1), fillBottom: SIMD4(0.902, 0.902, 0.918, 1), gradientAxis: 1, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(trackOnly, fill: .zero, border: SIMD4(0.68, 0.70, 0.75, 0.9), borderWidthPt: 0.6, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)

                let thumbR = CGRect(x: trackOnly.minX + 1.5, y: trackOnly.minY + 5, width: a - 3, height: min(68, max(24, trackOnly.height - arrowsH - 12)))
                let gelTop = tmLerp4(SIMD4<Float>(0.40, 0.68, 1.0, 1), SIMD4<Float>(0.404, 0.682, 0.980, 1), leoFrac)
                let gelBot = tmLerp4(SIMD4<Float>(0.10, 0.40, 0.90, 1), SIMD4<Float>(0.141, 0.471, 0.910, 1), leoFrac)
                ctx.addRect(thumbR, radiusPt: Float((a - 3) * 0.5), fill: gelTop, fillBottom: gelBot, gradientAxis: 1, border: SIMD4(0.114, 0.357, 0.749, 0.88), borderWidthPt: 0.65, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: thumbR.minX + 2, y: thumbR.minY + 3, width: 3.5, height: thumbR.height - 6), radiusPt: 1.75, fill: SIMD4(1, 1, 1, 0.55), opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)

                let upA = CGRect(x: trackOnly.minX, y: trackOnly.maxY - arrowsH, width: a, height: 13)
                let dnA = CGRect(x: trackOnly.minX, y: trackOnly.maxY - 13, width: a, height: 13)
                for (box, sym) in [(upA, "arrowtriangle.up.fill"), (dnA, "arrowtriangle.down.fill")] {
                    ctx.addRect(box, fill: SIMD4(0.97, 0.97, 0.98, 1), fillBottom: SIMD4(0.84, 0.86, 0.90, 1), border: SIMD4(0.66, 0.69, 0.75, 0.9), borderWidthPt: 0.6, opacity: wAqua, clipPt: sbAreaClip, layer: layer, bypassStyleTransform: true)
                    ctx.drawSymbol(sym, centerXPt: Float(box.midX), centerYPt: Float(box.midY), pointSize: 5.5, role: .bold, color: SIMD4(0.22, 0.24, 0.30, 0.95 * wAqua), clipPt: sbAreaClip, layer: layer)
                }

                // Bottom-right resize grip: sits cleanly inside the right edge of the Snow Leopard status bar (matching its hit box!)
                let growY = sbTrackR.maxY - a + statusH
                let growR = CGRect(x: sbTrackR.minX, y: growY, width: a, height: a)
                if w01 > 0.01 {
                    ctx.addRect(growR, fill: SIMD4(0.93, 0.93, 0.95, 1), border: SIMD4(0.72, 0.74, 0.78, 0.7), borderWidthPt: 0.5, opacity: w01, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                }
                for row in 0..<3 {
                    for col in 0...row {
                        let dx = growR.maxX - 4 - CGFloat(col) * 3.2
                        let dy = growR.maxY - 4 - CGFloat(2 - row) * 3.2
                        if w07 > 0.01 {
                            ctx.addRect(CGRect(x: dx - 0.75 + 0.6, y: dy - 0.75 + 0.8, width: 1.5, height: 1.5), radiusPt: 0.75, fill: SIMD4(1, 1, 1, 0.65), opacity: w07, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                        }
                        ctx.addRect(CGRect(x: dx - 0.75, y: dy - 0.75, width: 1.5, height: 1.5), radiusPt: 0.75, fill: SIMD4(0.42, 0.44, 0.50, 0.95), opacity: wAqua, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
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
                    ctx.addRect(rowR, radiusPt: rowRad, fill: activeFill, clipPt: filesClip, layer: layer, bypassStyleTransform: true)
                } else if stripeA > 0.01 {
                    let neutralStripe = tmLerp4(SIMD4<Float>(1, 1, 1, 0.04), SIMD4<Float>(0, 0, 0, 0.04), bodyLightFrac)
                    let iceStripe = SIMD4<Float>(0.945, 0.961, 0.980, 1.0) // Authentic Snow Leopard / Aqua #F1F5FA ice-blue alternating row!
                    let aquaFrac = wAqua / max(0.001, wModern)
                    let rf = tmLerp4(neutralStripe, iceStripe, aquaFrac)
                    ctx.addRect(rowR, radiusPt: rowRad, fill: rf, opacity: stripeA, clipPt: filesClip, layer: layer, bypassStyleTransform: true)
                }
                // Use dark ink on light-grey inactive selection in Yosemite Light Mode (scoped to w14 so 2026 stays 100% baseline-identical!)
                let selLightBg = isSel && !isActive && bodyLightFrac > 0.5 && w14 > 0.25 && !crossDark35
                let tc: SIMD4<Float> = isSel ? (selLightBg ? Self.tmYosInk : SIMD4(1, 1, 1, crossDark35 ? 1.0 : 0.98)) : txtPrimary
                let sc: SIMD4<Float> = isSel ? (selLightBg ? SIMD4(0.24, 0.24, 0.28, 0.90) : SIMD4(1, 1, 1, crossDark35 ? 0.96 : 0.85)) : txtSecondary
                let tintLum = f.tint.x * 0.2126 + f.tint.y * 0.7152 + f.tint.z * 0.0722
                let darkSafeTint = (w14 > 0.25 && bodyLightFrac < 0.5 && tintLum < 0.30) ? SIMD4<Float>(0.78, 0.82, 0.88, 1.0) : f.tint
                let symCol: SIMD4<Float> = isSel ? (selLightBg ? Self.tmYosInk : SIMD4(1, 1, 1, 1)) : tmLerp4(darkSafeTint, ink, w84)
                let symSz: CGFloat = CGFloat(11.0 * wClassic + 12.5 * wModern)
                let txtSz: CGFloat = CGFloat(11.0 * wClassic + 12.0 * wModern)
                let displayName = finderDisplayName(for: f, era: era)
                ctx.drawSymbol(f.symbol, centerXPt: Float(rowR.minX + 14), centerYPt: Float(rowR.midY), pointSize: symSz, role: .medium, color: symCol, clipPt: filesClip, layer: layer)
                ctx.drawText(displayName, xPt: Float(rowR.minX + 30), yPt: Float(rowR.midY - 7.0), role: isSel ? .semibold : .regular, sizePt: txtSz, color: tc, maxWidthPt: max(48, rowR.width - 140), clipPt: filesClip, layer: layer)
                ctx.drawText(f.kind, xPt: Float(rowR.maxX - 118), yPt: Float(rowR.midY - 6.5), role: .regular, sizePt: 11.0, color: sc, maxWidthPt: 64, clipPt: filesClip, layer: layer)
                ctx.drawText(f.size, xPt: Float(rowR.maxX - 50), yPt: Float(rowR.midY - 6.5), role: .mono, sizePt: 10.5, color: sc, maxWidthPt: 48, clipPt: filesClip, layer: layer)
                ctx.registerHit(HitRegion(id: "tm_file_\(f.id)", rectPt: rowR, clipRectPt: filesClip, zOrder: zBase + 6, role: .row, label: displayName, isSelected: isSel))
            }
        } else {
            let cellWTarget: CGFloat = CGFloat(92.0 * wClassic + 104.0 * (w01 + w07 + w14) + 102.0 * w26)
            let cols = max(2, Int(floor(filesArea.width / cellWTarget)))
            let cellW = filesArea.width / CGFloat(cols)
            let cellH: CGFloat = CGFloat(78.0 * wClassic + 86.0 * (w01 + w07 + w14) + 88.0 * w26)
            let iconSz: CGFloat = CGFloat(36.0 * wClassic + 44.0 * (w01 + w07 + w14) + 42.0 * w26)
            for (i, f) in currentFiles.enumerated() {
                let col = i % cols
                let row = i / cols
                let cellR = CGRect(x: filesArea.minX + CGFloat(col) * cellW, y: filesArea.minY + CGFloat(row) * cellH, width: cellW, height: cellH)
                if cellR.minY > filesClip.maxY { break }
                let isSel = (selectedFileID == f.id)
                let iconR = CGRect(x: (cellR.midX - iconSz * 0.5).rounded(), y: cellR.minY + CGFloat(4.0 * (1.0 - w26) + 8.0 * w26), width: iconSz, height: iconSz)
                if isSel && wModern > 0.01 {
                    let invM = 1.0 / wModern
                    let selBox26 = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.11)
                    let boxFill = SIMD4<Float>(0, 0, 0, 0.14) * ((w01 + w07) * invM)
                        + (yosIsDark ? SIMD4<Float>(1, 1, 1, 0.14) : SIMD4<Float>(0.863, 0.863, 0.886, 1)) * (w14 * invM)
                        + selBox26 * (w26 * invM)
                    let boxR: Float = 6.0 * ((w01 + w07) * invM) + 5.0 * (w14 * invM) + 10.0 * (w26 * invM)
                    let padSel: CGFloat = CGFloat(5.0 * (1.0 - w26) + 4.0 * w26)
                    ctx.addRect(iconR.insetBy(dx: -padSel, dy: -padSel), radiusPt: boxR, fill: boxFill, opacity: wModern, clipPt: filesClip, layer: layer, bypassStyleTransform: true)
                }
                if ctx.hostIsLightMode && w26 > 0.5 {
                    // Match the actual ~80% opaque macOS squircle inside the `.icns` canvas (~10% transparent margin per side)
                    // so the Light Mode contact elevation hugs the icon instead of bleeding a muddy box halo past its edges.
                    let shadowR = iconR.insetBy(dx: iconSz * 0.102, dy: iconSz * 0.102)
                    ctx.withLockedModernChrome {
                        ctx.addSoftShadow(shadowR, radiusPt: Float(shadowR.width * 0.225), sigmaPt: 2.2, offsetYPt: 1.2, color: SIMD4(0, 0, 0, 0.09 * w26), clipPt: filesClip, layer: layer)
                    }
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

                let displayName = finderDisplayName(for: f, era: era)
                let lblRole: FontRole = era.isClassic ? .medium : (isSel ? .semibold : .regular)
                let lblSz: CGFloat = CGFloat(10.5 * wClassic + 11.0 * wModern)
                let padL: CGFloat = CGFloat(3.0 * wClassic + 5.0 * wModern)
                let lw = min(cellW - 4, CGFloat(ctx.atlas.measureWidth(text: displayName, role: lblRole, sizePt: lblSz)) + padL * 2)
                let lblGap: CGFloat = CGFloat(2.5 * wClassic + 5.5 * (w01 + w07 + w14) + 8.0 * w26)
                let lblH: CGFloat = CGFloat(15.0 * wClassic + 17.0 * wModern)
                let lblR = CGRect(x: (cellR.midX - lw * 0.5).rounded(), y: iconR.maxY + lblGap, width: lw.rounded(), height: lblH)
                if isSel {
                    let selFill = tmLerp4(activeFill, ink, w97)
                    ctx.addRect(lblR, radiusPt: 4.0 * wModern, fill: selFill, clipPt: filesClip, layer: layer, bypassStyleTransform: true)
                }
                let selLightBg = isSel && !isActive && bodyLightFrac > 0.5 && w14 > 0.25 && !crossDark35
                let tc: SIMD4<Float> = isSel ? (selLightBg ? Self.tmYosInk : SIMD4(1, 1, 1, 1)) : txtPrimary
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

        // 2014 Yosemite System Preferences canvas (#ECECEE Light / #242529 Dark, scaled by w14*(1-w26) to avoid double-stacking with Mode 8 at 4.5!)
        let yosIsDark = !ctx.hostIsLightMode
        let setYosA = w14 * (1.0 - w26)
        if setYosA > 0.01 {
            let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
            let botR: Float = 5.5 * uiScale
            let yosSetBg = yosIsDark ? SIMD4<Float>(0.142, 0.145, 0.160, 1) : SIMD4<Float>(0.925, 0.925, 0.933, 1)
            ctx.addRect(CGRect(x: bodyR.minX + 0.75, y: bodyR.minY - 16, width: bodyR.width - 1.5, height: bodyR.height + 16 - 0.75), radiusPt: botR, fill: yosSetBg, opacity: setYosA, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
        }

        // Authentic neutral-grey 4px Aqua horizontal pinstripes inside Preferences window in 2001!
        if w01 > 0.01 {
            var py = bodyR.minY + 2
            while py < bodyR.maxY - 2 {
                ctx.addRect(CGRect(x: bodyR.minX + 1, y: py, width: bodyR.width - 2, height: 2.0), fill: SIMD4(0.915, 0.920, 0.928, 0.65 * w01), clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                py += 4.0
            }
        }

        // Continuous ink palette calibrated to live macOS 27.2 DarkAqua & Yosemite NSAppearanceNameVibrantDark; 1997 dims uniformly to #737378 when inactive!
        let h26 = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.498) : SIMD4<Float>(1, 1, 1, 0.549)
        let v26 = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.847) : SIMD4<Float>(1, 1, 1, 0.847)
        let h14 = yosIsDark ? SIMD4<Float>(0.92, 0.94, 0.98, 0.72) : Self.tmYosInk
        let v14 = yosIsDark ? SIMD4<Float>(0.96, 0.97, 0.99, 0.94) : Self.tmYosInk
        let ink97H = isActive ? SIMD4<Float>(0.10, 0.10, 0.12, 1) : SIMD4<Float>(0.45, 0.45, 0.47, 1)
        let ink97V = isActive ? SIMD4<Float>(0.08, 0.08, 0.10, 1) : SIMD4<Float>(0.45, 0.45, 0.47, 1)
        let wHistSet = w84 + w97 + w01 + w07
        let wAdaptSet = w14 + w26
        let lightH = (SIMD4<Float>(0, 0, 0, 1) * w84 + ink97H * w97 + SIMD4<Float>(0.20, 0.22, 0.26, 1) * (w01 + w07)) / max(0.001, wHistSet)
        let lightV = (SIMD4<Float>(0, 0, 0, 1) * w84 + ink97V * w97 + SIMD4<Float>(0.16, 0.18, 0.22, 1) * (w01 + w07)) / max(0.001, wHistSet)
        let adaptH = (h14 * w14 + h26 * w26) / max(0.001, wAdaptSet)
        let adaptV = (v14 * w14 + v26 * w26) / max(0.001, wAdaptSet)
        let headerCol: SIMD4<Float> = (wAdaptSet >= 0.50) ? adaptH : lightH
        let valueCol: SIMD4<Float> = (wAdaptSet >= 0.50) ? adaptV : lightV

        let x = bodyR.minX + 18.0
        let w = bodyR.width - 36.0
        let topPad: CGFloat = CGFloat(12.0 * (1.0 - w26) + 14.0 * w26)
        let bottomClearance: CGFloat = CGFloat(14.0 * (1.0 - w26) + 18.0 * w26)
        let flexTotal: CGFloat = 15.5 * 5 + 34 + 33 + 22 + 27 + 34 + 30 + 24
        let k = max(0.74, min(1.0, (bodyR.height - topPad - 24 - bottomClearance) / flexTotal))
        var y = bodyR.minY + topPad

        func section(_ title: String) {
            ctx.drawText(title, xPt: Float(x), yPt: Float(y), role: era.yos ? .medium : .semibold, sizePt: 10.0, color: headerCol, clipPt: bodyClip, layer: layer)
            y += 15.5 * k
        }

        // 1. Buttons (Primary + Secondary + Delete + Click Counter — honors real window isActive!)
        section("BUTTONS")
        _ = ctx.eraMacPushButton(id: "tm_set_btn_primary", rect: CGRect(x: x, y: y, width: 78, height: 24), title: "Primary", style: .borderedProminent, isHovered: hoveredID == "tm_set_btn_primary", isPressed: pressedControlID == "tm_set_btn_primary", isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        _ = ctx.eraMacPushButton(id: "tm_set_btn_secondary", rect: CGRect(x: x + 88, y: y, width: 88, height: 24), title: "Secondary", style: .bordered, isHovered: hoveredID == "tm_set_btn_secondary", isPressed: pressedControlID == "tm_set_btn_secondary", isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        _ = ctx.eraMacPushButton(id: "tm_set_btn_delete", rect: CGRect(x: x + 186, y: y, width: 70, height: 24), title: "Delete", style: .destructiveProminent, isHovered: hoveredID == "tm_set_btn_delete", isPressed: pressedControlID == "tm_set_btn_delete", isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        let clickStr: String
        if let note = settingsActionNote {
            clickStr = "Clicks: \(settingsPrimaryClicks) · \(note)"
        } else {
            clickStr = "Clicks: \(settingsPrimaryClicks)"
        }
        let clickX = x + 266
        let clickMaxW = max(24, bodyR.maxX - clickX - 8)
        let readoutRole: FontRole = .regular
        let readoutSz: CGFloat = (w14 >= 0.5) ? 12.0 : 11.0
        if settingsActionNote != nil {
            let cw = min(clickMaxW, CGFloat(ctx.atlas.measureWidth(text: clickStr, role: readoutRole, sizePt: readoutSz)) + 10)
            let pillR = CGRect(x: clickX, y: y + 3, width: cw, height: 18)
            var pillFill: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1) * w84
            pillFill += Self.tmPlatinumIndigo * w97
            pillFill += SIMD4<Float>(0.10, 0.46, 0.94, 1) * (w01 + w07)
            pillFill += Self.tmYosBlue * w14
            pillFill += ctx.palette.accent * w26
            let pillRad: Float = 0.0 * (w84 + w97) + 9.0 * (w01 + w07 + w26) + 4.0 * w14
            ctx.addRect(pillR, radiusPt: pillRad, fill: pillFill, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
            ctx.drawText(clickStr, xPt: Float(clickX + 5), yPt: Float(y + 5), role: readoutRole, sizePt: readoutSz, color: SIMD4(1, 1, 1, 1), maxWidthPt: cw - 8, clipPt: bodyClip, layer: layer)
        } else {
            ctx.drawText(clickStr, xPt: Float(clickX + 5), yPt: Float(y + 5), role: readoutRole, sizePt: readoutSz, color: valueCol, maxWidthPt: clickMaxW - 5, clipPt: bodyClip, layer: layer)
        }
        y += 34.0 * k

        // 2. Switches
        section("SWITCHES")
        let s1 = ctx.eraMacSwitch(id: "tm_set_sw_on", origin: CGPoint(x: x, y: y), label: "Enabled", progress: switchOnSpring.position, isOn: settingsSwitchOn, isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        _ = ctx.eraMacSwitch(id: "tm_set_sw_off", origin: CGPoint(x: s1.maxX + 18, y: y), label: "Off", progress: switchOffSpring.position, isOn: settingsSwitchOff, isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        y += 33.0 * k

        // 3. Checkboxes & Radio Group
        section("CHECKBOXES & RADIO")
        let c1 = ctx.eraMacCheckbox(id: "tm_set_cb_on", origin: CGPoint(x: x, y: y), label: "Checked", state: settingsChecked ? .on : .off, isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        _ = ctx.eraMacCheckbox(id: "tm_set_cb_off", origin: CGPoint(x: c1.maxX + 18, y: y), label: "Unchecked", state: settingsUnchecked ? .on : .off, isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        y += 22.0 * k
        let r0 = ctx.eraMacRadioButton(id: "tm_set_rad_0", origin: CGPoint(x: x, y: y), label: "Option A", isSelected: settingsRadio == 0, isWindowActive: isActive, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        let r1 = ctx.eraMacRadioButton(id: "tm_set_rad_1", origin: CGPoint(x: r0.maxX + 14, y: y), label: "Option B", isSelected: settingsRadio == 1, isWindowActive: isActive, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        _ = ctx.eraMacRadioButton(id: "tm_set_rad_2", origin: CGPoint(x: r1.maxX + 14, y: y), label: "Option C", isSelected: settingsRadio == 2, isWindowActive: isActive, groupID: "tm_rad", clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        y += 27.0 * k

        // 4. Segmented Control
        section("SEGMENTED CONTROL")
        _ = ctx.eraMacSegmentedControl(idPrefix: "tm_set_seg", rect: CGRect(x: x, y: y, width: min(w, 344), height: 24), segments: ["General", "Display", "Sound"], selectedIndex: settingsSegment, isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        y += 34.0 * k

        // 5. Slider & Progress Bar
        section("SLIDER & PROGRESS")
        let slW = min(w - 46, 308)
        settingsSliderKnobWidthPt = ctx.eraMacSliderKnobWidthPt(hasTicks: true)
        settingsSliderRect = ctx.eraMacSlider(id: settingsSliderBehavior.id, rect: CGRect(x: x, y: y, width: slW, height: 18), value: settingsSlider, tickCount: 5, isDragging: false, isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
        ctx.drawText("\(Int((settingsSlider * 100).rounded()))%", xPt: Float(settingsSliderRect.maxX + 12), yPt: Float(y + 1), role: readoutRole, sizePt: readoutSz, color: valueCol, clipPt: bodyClip, layer: layer)
        y += 30.0 * k
        ctx.eraMacProgressBar(rect: CGRect(x: x, y: y, width: slW, height: 14), progress: settingsSlider, isWindowActive: isActive, clipPt: bodyClip, layer: layer)
        y += 24.0 * k

        // 6. Pop-Up Menu
        let popR = CGRect(x: x, y: min(y, bodyR.maxY - bottomClearance - 24), width: 144, height: 24)
        _ = ctx.eraMacPopUpButton(id: "tm_set_popup", rect: popR, selectedTitle: popUpOptions[settingsPopUpIdx], isHovered: hoveredID == "tm_set_popup", isOpen: settingsPopUpOpen, isWindowActive: isActive, clipPt: bodyClip, layer: layer, zOrder: zBase + 6)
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
            ctx.addRect(mR.offsetBy(dx: 2, dy: 2), fill: ink, clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
            ctx.addRect(mR, fill: SIMD4(1, 1, 1, 1), border: ink, borderWidthPt: 1.0, clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
            textCol = ink; hiFill = ink; hiRadius = 0
        } else if era.is97 {
            ctx.addRect(mR.offsetBy(dx: 2, dy: 2), fill: SIMD4(0, 0, 0, 0.35), clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
            ctx.addRect(mR, fill: SIMD4(0.867, 0.867, 0.875, 1), border: SIMD4(0.10, 0.10, 0.12, 1), borderWidthPt: 1.0, clipPt: deskClip, layer: .overlay, materialTag: 6.0, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: mR.minX + 1, y: mR.minY + 1, width: mR.width - 2, height: 1), fill: SIMD4(1, 1, 1, 0.95), clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: mR.minX + 1, y: mR.minY + 1, width: 1, height: mR.height - 2), fill: SIMD4(1, 1, 1, 0.95), clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
            textCol = ink; hiFill = Self.tmPlatinumIndigo; hiRadius = 0
        } else if era.is01 || era.is07 {
            ctx.addSoftShadow(mR, radiusPt: 4, sigmaPt: 10, offsetYPt: 5, color: SIMD4(0, 0, 0, 0.34), clipPt: deskClip, layer: .overlay)
            ctx.addRect(mR, radiusPt: era.is01 ? 4 : 5, fill: SIMD4(0.98, 0.98, 0.99, 0.95), border: SIMD4(0, 0, 0, 0.22), borderWidthPt: 0.6, clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
            textCol = SIMD4(0.06, 0.06, 0.08, 1)
            hiFill = SIMD4(0.24, 0.52, 0.94, 1)
            hiRadius = 0
        } else if era.yos {
            if ctx.hostIsLightMode {
                ctx.addSoftShadow(mR, radiusPt: 5, sigmaPt: 12, offsetYPt: 5, color: SIMD4(0, 0, 0, 0.26), clipPt: deskClip, layer: .overlay)
                ctx.addRect(mR, radiusPt: 5, fill: SIMD4(0.965, 0.965, 0.970, 0.96), border: SIMD4(0, 0, 0, 0.16), borderWidthPt: 0.5, clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
                textCol = Self.tmYosInk; hiFill = Self.tmYosBlue; hiRadius = 0
            } else {
                ctx.addSoftShadow(mR, radiusPt: 5, sigmaPt: 14, offsetYPt: 5, color: SIMD4(0, 0, 0, 0.48), clipPt: deskClip, layer: .overlay)
                ctx.addLiquidGlass(mR, radiusPt: 5, tint: SIMD4(0.115, 0.122, 0.142, 0.54), border: SIMD4(1, 1, 1, 0.18), borderWidthPt: 0.6, clipPt: deskClip, layer: .overlay)
                textCol = SIMD4(1, 1, 1, 0.94); hiFill = Self.tmYosBlue; hiRadius = 0
            }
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
                    ctx.addRect(rr, radiusPt: hiRadius, fill: SIMD4(0.36, 0.62, 0.98, 1), fillBottom: SIMD4(0.12, 0.40, 0.88, 1), clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
                } else {
                    ctx.addRect(rr, radiusPt: hiRadius, fill: hiFill, clipPt: deskClip, layer: .overlay, bypassStyleTransform: true)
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

        let yosIsDark = !ctx.hostIsLightMode
        let aboutYosA = w14 * (1.0 - w26)
        if aboutYosA > 0.01 {
            let uiScale = Float(min(1.0, max(0.72, min(deskClip.width / 1000.0, deskClip.height / 560.0))))
            let botR: Float = (5.5 * w14 + 15.0 * w26) * uiScale
            let yosAboutBg = yosIsDark ? SIMD4<Float>(0.142, 0.145, 0.160, 1) : SIMD4<Float>(0.925, 0.925, 0.933, 1)
            ctx.addRect(CGRect(x: bodyR.minX + 0.75, y: bodyR.minY - 16, width: bodyR.width - 1.5, height: bodyR.height + 16 - 0.75), radiusPt: botR, fill: yosAboutBg, opacity: aboutYosA, clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
        }

        if w01 > 0.01 {
            var py = bodyR.minY + 2
            while py < bodyR.maxY - 2 {
                ctx.addRect(CGRect(x: bodyR.minX + 1, y: py, width: bodyR.width - 2, height: 1.0), fill: SIMD4(0.84, 0.87, 0.92, 0.55 * w01), clipPt: bodyClip, layer: layer, bypassStyleTransform: true)
                py += 3.0
            }
        }

        let yosTitleC = yosIsDark ? SIMD4<Float>(0.96, 0.97, 0.99, 0.96) : Self.tmYosInk
        let yosSubC = yosIsDark ? SIMD4<Float>(0.90, 0.92, 0.96, 0.80) : SIMD4<Float>(0.30, 0.30, 0.33, 1)
        let yosMutedC = yosIsDark ? SIMD4<Float>(0.88, 0.90, 0.95, 0.72) : SIMD4<Float>(0.44, 0.44, 0.47, 1)
        var titleCol: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1) * w84
        titleCol += SIMD4<Float>(0, 0, 0, 0.96) * w97
        titleCol += SIMD4<Float>(0.06, 0.06, 0.08, 1) * (w01 + w07)
        titleCol += yosTitleC * w14
        titleCol += ctx.palette.textPrimary * w26
        var subCol: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1) * w84
        subCol += SIMD4<Float>(0.12, 0.12, 0.14, 1) * w97
        subCol += SIMD4<Float>(0.26, 0.28, 0.32, 1) * (w01 + w07)
        subCol += yosSubC * w14
        subCol += ctx.palette.textSecondary * w26
        var mutedCol: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1) * w84
        mutedCol += SIMD4<Float>(0.22, 0.22, 0.26, 1) * w97
        mutedCol += SIMD4<Float>(0.40, 0.42, 0.46, 1) * (w01 + w07)
        mutedCol += yosMutedC * w14
        mutedCol += ctx.palette.textMuted * w26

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
        _ = ctx.eraMacPushButton(
            id: "tm_toggle_vortex",
            rect: btnR,
            title: temporalVortexEnabled ? "Sync Style: On" : "Sync Window Style",
            style: .borderedProminent,
            isHovered: hoveredID == "tm_toggle_vortex",
            isPressed: pressedControlID == "tm_toggle_vortex",
            isWindowActive: isActive,
            clipPt: bodyClip,
            layer: layer,
            zOrder: zBase + 10
        )
    }
}
