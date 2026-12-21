import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd
import ZeroKitCore
import ZeroKitRecipes

extension Lab12TimeMachineDesktop {
    // MARK: - Top macOS Menu Bar + Clickable Era-Styled Dropdowns

    /// Dropdown row model (`id == "-"` renders a separator).
    private struct TMMenuRow {
        let id: String
        let title: String
        var shortcut: String = ""
        var checked: Bool = false
    }

    func buildMenuBar(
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

        // Dominant era bucket used ONLY for discrete menu item text / dropdown row content.
        let weights: [Float] = [w84, w97, w01, w07, w14, w26]
        var era = 0
        for i in 1..<weights.count where weights[i] >= weights[era] { era = i }
        let isLight = ctx.isLightMode

        let menuH: CGFloat = CGFloat(20.0 * w84 + 20.0 * w97 + 22.0 * w01 + 22.0 * w07 + 22.0 * w14 + 22.0 * w26)
        let menuR = CGRect(x: deskR.minX, y: deskR.minY, width: deskR.width, height: menuH)
        let overlay: RenderLayer = .overlay

        // MARK: 100% Continuous Bar Background (smoothly crossfades all 6 era materials!)
        // Soft drop shadow (2001 Aqua + 2007 Leopard, locked modern chrome so never double-morphed!)
        let shadW = w01 + w07
        if shadW > 0.01 {
            let sig: Float = (3.5 * w01 + 3.0 * w07) / shadW
            let offY: Float = (2.5 * w01 + 2.0 * w07) / shadW
            let a: Float = 0.38 * w01 + 0.34 * w07
            ctx.withLockedModernChrome {
                ctx.addSoftShadow(menuR, radiusPt: 0, sigmaPt: sig, offsetYPt: offY, color: SIMD4(0, 0, 0, a), clipPt: deskR, layer: overlay)
            }
        }
        // 1984 System 1: pure white 20px bar + 6pt black CRT spandrels + crisp 1px black rule
        if w84 > 0.01 {
            ctx.addRect(menuR, fill: SIMD4(0, 0, 0, 1), opacity: w84, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(menuR, radiusPt: 6.0, fill: SIMD4(1, 1, 1, 1), opacity: w84, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: menuR.minX, y: menuR.midY, width: menuR.width, height: menuH * 0.5), fill: SIMD4(1, 1, 1, 1), opacity: w84, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: menuR.minX, y: menuR.maxY - 1.0, width: menuR.width, height: 1.0), fill: SIMD4(0, 0, 0, 1), opacity: w84, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
        }
        // 1997 Mac OS 8 Platinum: 5pt black top corners + #DDDDDF bar + 1px white top highlight + 1px black rule
        if w97 > 0.01 {
            let plat = SIMD4<Float>(0.867, 0.867, 0.875, 1)
            ctx.addRect(menuR, fill: SIMD4(0, 0, 0, 1), opacity: w97, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(menuR, radiusPt: 5.0, fill: plat, opacity: w97, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: menuR.minX, y: menuR.midY, width: menuR.width, height: menuH * 0.5), fill: plat, opacity: w97, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: menuR.minX + 5, y: menuR.minY, width: menuR.width - 10, height: 1), fill: SIMD4(1, 1, 1, 1), opacity: w97, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: menuR.minX, y: menuR.maxY - 1, width: menuR.width, height: 1), fill: SIMD4(0, 0, 0, 1), opacity: w97, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
        }
        // 2001 OS X Aqua: neutral light-grey 4px pinstripes (2px #FFFFFF / 2px #ECEEEF)
        if w01 > 0.01 {
            ctx.addRect(menuR, fill: SIMD4(1, 1, 1, 0.98), opacity: w01, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            var sy = menuR.minY + 2
            while sy < menuR.maxY - 1 {
                ctx.addRect(CGRect(x: menuR.minX, y: sy, width: menuR.width, height: 2), fill: SIMD4(0.925, 0.933, 0.941, 1), opacity: w01, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
                sy += 4
            }
            ctx.addRect(CGRect(x: menuR.minX, y: menuR.maxY - 0.75, width: menuR.width, height: 0.75), fill: SIMD4(0.52, 0.54, 0.58, 0.70), opacity: w01, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
        }
        // 2009 Snow Leopard: bright translucent frosted white menu bar letting Aurora nebula softly tint through!
        if w07 > 0.01 {
            ctx.withLockedModernChrome {
                ctx.addLiquidGlass(menuR, radiusPt: 0, tint: SIMD4(1.0, 1.0, 1.0, 0.46), border: .zero, borderWidthPt: 0, opacity: w07, clipPt: deskR, layer: overlay)
            }
            ctx.addRect(menuR, fill: SIMD4(1.0, 1.0, 1.0, 0.68), fillBottom: SIMD4(0.925, 0.933, 0.950, 0.60), opacity: w07, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: menuR.minX, y: menuR.minY, width: menuR.width, height: 1), fill: SIMD4(1, 1, 1, 0.85), opacity: w07, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: menuR.minX, y: menuR.maxY - 0.75, width: menuR.width, height: 0.75), fill: SIMD4(0, 0, 0, 0.34), opacity: w07, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
        }
        // 2014 Yosemite: frosted vibrancy (Light Mode translucent white <-> Dark Mode NSVisualEffectMaterial.dark!)
        if w14 > 0.01 {
            if isLight {
                ctx.addLiquidGlass(menuR, radiusPt: 0, tint: SIMD4(0.96, 0.96, 0.98, 0.54), border: .zero, borderWidthPt: 0, opacity: w14, clipPt: deskR, layer: overlay)
                ctx.addRect(menuR, fill: SIMD4(0.97, 0.97, 0.98, 0.42), opacity: w14, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: menuR.minX, y: menuR.maxY - 0.5, width: menuR.width, height: 0.5), fill: SIMD4(0, 0, 0, 0.16), opacity: w14, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            } else {
                // Single genuine dark frosted vibrancy pass so the Yosemite sky & granite subtly glow through!
                ctx.addLiquidGlass(menuR, radiusPt: 0, tint: SIMD4(0.105, 0.112, 0.132, 0.38), border: .zero, borderWidthPt: 0, opacity: w14, clipPt: deskR, layer: overlay)
                ctx.addRect(CGRect(x: menuR.minX, y: menuR.maxY - 0.5, width: menuR.width, height: 0.5), fill: SIMD4(1, 1, 1, 0.14), opacity: w14, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            }
        }
        // 2026 Liquid Glass: Authentic macOS 26/27 borderless top progressive blur scrim fading seamlessly into wallpaper!
        if w26 > 0.01 {
            let desktopCornerR: Float = (w84 > 0.5) ? 6.0 : 14.0
            let scrimH: CGFloat = 38.0
            let scrimR = CGRect(x: deskR.minX, y: deskR.minY, width: deskR.width, height: scrimH + CGFloat(desktopCornerR))
            let scrimClip = CGRect(x: deskR.minX, y: deskR.minY, width: deskR.width, height: scrimH).intersection(deskR)
            let scrimTint: SIMD4<Float> = (wallpaperGlass2026 != nil || !isLight)
                ? SIMD4<Float>(0.02, 0.03, 0.05, 0.34)
                : SIMD4<Float>(0.96, 0.97, 0.99, 0.30)
            ctx.withLockedModernChrome {
                ctx.addAppleWindowMaterial(
                    scrimR,
                    radiusPt: desktopCornerR,
                    variant: .menuBarProgressiveScrim,
                    tint: scrimTint,
                    border: .zero,
                    borderWidthPt: 0,
                    continuous: false,
                    opacity: w26,
                    clipPt: scrimClip,
                    layer: overlay
                )
            }
        }

        // MARK: Continuous Typography & Highlight Palette (never interpolates black -> white through low-contrast middle gray!)
        let whiteMenu26 = (!isLight || wallpaperGlass2026 != nil)
        let textCol26: SIMD4<Float> = whiteMenu26 ? SIMD4(1, 1, 1, 0.96) : SIMD4(0, 0, 0, 0.88)
        let textCol14: SIMD4<Float> = isLight ? SIMD4(0, 0, 0, 1) : SIMD4(1, 1, 1, 0.96)
        let wHistLight = w84 + w97 + w01 + w07
        let wAdaptive = w14 + w26
        let histText = (SIMD4<Float>(0, 0, 0, 1) * (w84 + w97) + SIMD4<Float>(0.02, 0.02, 0.03, 1) * (w01 + w07)) / max(0.001, wHistLight)
        // Avoid black+white 50/50 gray collapse at 4.5 in Light Mode (black Yosemite text -> white wallpaper-glass 2026 text)
        // AND keep dark ink at 3.5 in Dark Mode while the Snow Leopard frosted white bar still dominates surface luminance (>0.46 sRGB)!
        let adaptiveText: SIMD4<Float> = (isLight && whiteMenu26)
            ? (w26 > 0.62 ? textCol26 : textCol14)
            : (textCol14 * w14 + textCol26 * w26) / max(0.001, wAdaptive)
        let textCol: SIMD4<Float> = (wAdaptive > 0.62) ? adaptiveText : histText
        let itemRole: FontRole
        switch era {
        case 0: itemRole = .bold
        case 1: itemRole = .semibold
        case 5: itemRole = .medium
        default: itemRole = .regular
        }
        let fontSize: CGFloat = CGFloat(12.0 * w84 + 12.0 * w97 + 13.5 * w01 + 13.5 * w07 + 13.5 * w14 + 11.5 * w26)
        let textY = Float(menuR.midY) - Float(fontSize) * 0.62

        func drawBarHighlight(_ r: CGRect, open: Bool, hovered: Bool) {
            if open {
                let hiR = r.insetBy(dx: 0, dy: CGFloat(2.0 * w26))
                let hiTop = SIMD4<Float>(0, 0, 0, 1) * w84
                    + SIMD4<Float>(0.24, 0.24, 0.62, 1) * w97
                    + SIMD4<Float>(0.42, 0.66, 0.99, 1) * w01
                    + SIMD4<Float>(0.361, 0.639, 0.976, 1) * w07
                    + SIMD4<Float>(0.18, 0.47, 0.98, 1) * w14
                    + (isLight ? SIMD4<Float>(0, 0, 0, 0.12) : SIMD4<Float>(1, 1, 1, 0.20)) * w26
                let hiBot = SIMD4<Float>(0, 0, 0, 1) * w84
                    + SIMD4<Float>(0.24, 0.24, 0.62, 1) * w97
                    + SIMD4<Float>(0.10, 0.40, 0.88, 1) * w01
                    + SIMD4<Float>(0.114, 0.424, 0.902, 1) * w07
                    + SIMD4<Float>(0.18, 0.47, 0.98, 1) * w14
                    + (isLight ? SIMD4<Float>(0, 0, 0, 0.12) : SIMD4<Float>(1, 1, 1, 0.20)) * w26
                ctx.addRect(hiR, radiusPt: 6.0 * w26, fill: hiTop, fillBottom: hiBot, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            } else if hovered {
                let hr = r.insetBy(dx: 0, dy: CGFloat(2.0 * w26))
                let hc = SIMD4<Float>(0, 0, 0, 0.08) * wHistLight
                    + (isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.14)) * w14
                    + (isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.12)) * w26
                ctx.addRect(hr, radiusPt: 6.0 * w26, fill: hc, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            }
        }
        func openTextColor() -> SIMD4<Float> {
            SIMD4<Float>(1, 1, 1, 1) * (1.0 - w26) + textCol * w26
        }

        // Exact x-extent of each menu button so the dropdown opens directly beneath it.
        var buttonRects: [String: CGRect] = [:]
        let btnY = menuR.minY
        let btnH = menuH - CGFloat(1.25 * wClassic + 0.75 * wModern)

        // MARK: Continuous Apple Menu Logo (1984 black <-> 1997 Rainbow <-> 2001 Glossy Aqua <-> 2007 Glossy Graphite <-> 2014/2026 Flat)
        var mx = menuR.minX + CGFloat(10.0 * wClassic + 12.0 * (w01 + w07 + w14) + 10.0 * w26)
        let appleW: CGFloat = CGFloat(32.0 * (1.0 - w26) + 26.0 * w26)
        let appleR = CGRect(x: mx - CGFloat(8.0 * (1.0 - w26) + 6.0 * w26), y: btnY, width: appleW, height: btnH)
        let appleOpen = (openMenuID == "apple")
        drawBarHighlight(appleR, open: appleOpen, hovered: hoveredID == "tm_menu_apple")
        let appleCX = Float(appleR.midX)
        let appleCY = Float(menuR.midY - 0.5)
        let appleSize: CGFloat = CGFloat(13.0 * wClassic + 13.5 * (w01 + w07 + w14) + 12.0 * w26)
        if w26 > 0.05 && !appleOpen && whiteMenu26 {
            ctx.drawSymbol("apple.logo", centerXPt: appleCX, centerYPt: appleCY + 1.0, pointSize: appleSize, role: .semibold, color: SIMD4(0, 0, 0, 0.42 * w26), clipPt: deskR, layer: overlay)
        }
        if appleOpen && w26 < 0.5 {
            ctx.drawSymbol("apple.logo", centerXPt: appleCX, centerYPt: appleCY, pointSize: appleSize, role: .semibold, color: SIMD4(1, 1, 1, 1), clipPt: deskR, layer: overlay)
        } else {
            // Flat / glossy base Apple logo (all eras except pure 1997 Rainbow)
            let wNonRainbow = w84 + w01 + w07 + w14 + w26
            if wNonRainbow > 0.01 {
                let baseCol: SIMD4<Float>
                if wAdaptive > 0.62 {
                    baseCol = adaptiveText
                } else {
                    let invH = 1.0 / max(0.001, w84 + w01 + w07)
                    baseCol = SIMD4<Float>(0, 0, 0, 1) * (w84 * invH)
                        + SIMD4<Float>(0.06, 0.36, 0.88, 1) * (w01 * invH)
                        + SIMD4<Float>(0.10, 0.10, 0.12, 1) * (w07 * invH)
                }
                ctx.drawSymbol("apple.logo", centerXPt: appleCX, centerYPt: appleCY, pointSize: appleSize, role: .semibold, color: SIMD4(baseCol.x, baseCol.y, baseCol.z, baseCol.w * wNonRainbow), clipPt: deskR, layer: overlay)

                // Top-half glossy highlight for 2001 Aqua & 2007 Leopard
                let wGloss = w01 + w07
                if wGloss > 0.01 {
                    let gCol = (SIMD4<Float>(0.52, 0.76, 1.0, 1) * w01 + SIMD4<Float>(0.40, 0.42, 0.46, 1) * w07) / wGloss
                    let glossClip = CGRect(x: appleR.minX, y: menuR.minY, width: appleR.width, height: CGFloat(appleCY) - menuR.minY + 0.5).intersection(deskR)
                    if !glossClip.isNull, glossClip.height > 0 {
                        ctx.drawSymbol("apple.logo", centerXPt: appleCX, centerYPt: appleCY, pointSize: appleSize, role: .semibold, color: SIMD4(gCol.x, gCol.y, gCol.z, wGloss), clipPt: glossClip, layer: overlay)
                    }
                }
            }
            // Iconic 1997 6-color striped Rainbow Apple fades in/out smoothly on w97!
            if w97 > 0.01 {
                let rainbow: [SIMD4<Float>] = [
                    SIMD4(0.38, 0.73, 0.27, w97), // Green
                    SIMD4(0.99, 0.72, 0.15, w97), // Yellow
                    SIMD4(0.96, 0.51, 0.12, w97), // Orange
                    SIMD4(0.88, 0.23, 0.24, w97), // Red
                    SIMD4(0.59, 0.24, 0.59, w97), // Purple
                    SIMD4(0.00, 0.62, 0.86, w97)  // Blue
                ]
                let symTop = CGFloat(appleCY) - appleSize * 0.58
                let bandH = appleSize * 1.16 / CGFloat(rainbow.count)
                for (bi, bcol) in rainbow.enumerated() {
                    let yTop = bi == 0 ? symTop - 4 : symTop + CGFloat(bi) * bandH
                    let yBot = bi == rainbow.count - 1 ? symTop + CGFloat(bi + 1) * bandH + 4 : symTop + CGFloat(bi + 1) * bandH + 0.3
                    let bClip = CGRect(x: appleR.minX, y: yTop, width: appleR.width, height: yBot - yTop).intersection(deskR)
                    guard !bClip.isNull, bClip.height > 0 else { continue }
                    ctx.drawSymbol("apple.logo", centerXPt: appleCX, centerYPt: appleCY, pointSize: appleSize, role: .semibold, color: bcol, clipPt: bClip, layer: overlay)
                }
            }
        }
        ctx.registerHit(HitRegion(id: "tm_menu_apple", rectPt: appleR, clipRectPt: deskR, zOrder: 200, role: .button, label: "Apple Menu"))
        buttonRects["apple"] = appleR
        mx = appleR.maxX + CGFloat(6.0 * wClassic + 8.0 * (w01 + w07 + w14) + 2.0 * w26)

        // MARK: App Name + Menu Titles
        let appTitle: String
        if frontWindow == "about" {
            appTitle = "ZeroKit"
        } else if frontWindow == "settings" {
            appTitle = era == 5 ? "System Settings" : "System Preferences"
        } else {
            appTitle = "Finder"
        }
        var menuItems: [(key: String, title: String, bold: Bool)] = []
        switch era {
        case 0:
            menuItems = [("file", "File", false), ("edit", "Edit", false), ("view", "View", false), ("go", "Special", false)]
        case 1:
            menuItems = [("file", "File", false), ("edit", "Edit", false), ("view", "View", false), ("go", "Special", false), ("help", "Help", false)]
        default:
            menuItems = [("finder", appTitle, true), ("file", "File", false), ("edit", "Edit", false), ("view", "View", false), ("go", "Go", false), ("window", "Window", false), ("help", "Help", false)]
        }
        let padX: CGFloat = CGFloat(7.0 * wClassic + 9.0 * (w01 + w07 + w14) + 7.0 * w26)
        for item in menuItems {
            let role: FontRole = item.bold ? .bold : itemRole
            let tw = CGFloat(ctx.atlas.measureWidth(text: item.title, role: role, sizePt: fontSize))
            let ir = CGRect(x: mx, y: btnY, width: tw + padX * 2, height: btnH)
            let hitID = "tm_menu_\(item.key)"
            let isOpen = (openMenuID == item.key)
            drawBarHighlight(ir, open: isOpen, hovered: hoveredID == hitID)
            if w07 > 0.05 && !isOpen {
                ctx.drawText(item.title, xPt: Float(ir.minX + padX), yPt: textY + 0.9, role: role, sizePt: fontSize, color: SIMD4(1, 1, 1, 0.55 * w07), clipPt: deskR, layer: overlay)
            }
            if w26 > 0.05 && !isOpen && whiteMenu26 {
                ctx.drawText(item.title, xPt: Float(ir.minX + padX), yPt: textY + 1.0, role: role, sizePt: fontSize, color: SIMD4(0, 0, 0, 0.42 * w26), clipPt: deskR, layer: overlay)
            }
            ctx.drawText(item.title, xPt: Float(ir.minX + padX), yPt: textY, role: role, sizePt: fontSize, color: isOpen ? openTextColor() : textCol, clipPt: deskR, layer: overlay)
            ctx.registerHit(HitRegion(id: hitID, rectPt: ir, clipRectPt: deskR, zOrder: 200, role: .button, label: item.title, isSelected: isOpen))
            buttonRects[item.key] = ir
            mx = ir.maxX
        }

        // MARK: Continuous Right Status Cluster (items smoothly fade in/out by era weight!)
        var rx = menuR.maxX - CGFloat(6.0 * wClassic + 10.0 * wModern)
        let symSize: CGFloat = CGFloat(12.0 * (1.0 - w26) + 11.0 * w26)
        func statusSymbol(_ name: String, width: CGFloat, slotWeight: Float, drawAlpha: Float? = nil) {
            guard slotWeight > 0.01 else { return }
            // Fade outgoing symbols completely out before 0.50 and fade incoming symbols in after 0.56 so 4.5 never collides!
            let alpha = drawAlpha ?? max(0, min(1, (slotWeight - 0.56) / 0.34))
            if alpha > 0.01 {
                if w26 > 0.05 && whiteMenu26 {
                    ctx.drawSymbol(name, centerXPt: Float(rx - width * 0.5), centerYPt: Float(menuR.midY - 0.5) + 1.0, pointSize: symSize, role: .medium, color: SIMD4(0, 0, 0, 0.42 * w26 * alpha), clipPt: deskR, layer: overlay)
                }
                let col = SIMD4<Float>(textCol.x, textCol.y, textCol.z, textCol.w * alpha)
                ctx.drawSymbol(name, centerXPt: Float(rx - width * 0.5), centerYPt: Float(menuR.midY - 0.5), pointSize: symSize, role: .medium, color: col, clipPt: deskR, layer: overlay)
            }
            rx -= (width + CGFloat(8.0 * (1.0 - w26) + 6.0 * w26)) * CGFloat(slotWeight)
        }
        func statusText(_ s: String, role: FontRole, alpha: Float) {
            guard alpha > 0.01 else { return }
            let w = CGFloat(ctx.atlas.measureWidth(text: s, role: role, sizePt: fontSize))
            if w26 > 0.05 && whiteMenu26 {
                ctx.drawText(s, xPt: Float(rx - w), yPt: textY + 1.0, role: role, sizePt: fontSize, color: SIMD4(0, 0, 0, 0.42 * w26 * alpha), clipPt: deskR, layer: overlay)
            }
            ctx.drawText(s, xPt: Float(rx - w), yPt: textY, role: role, sizePt: fontSize, color: textCol, opacity: alpha, clipPt: deskR, layer: overlay)
            rx -= (w + CGFloat(12.0 * (1.0 - w26) + 9.0 * w26)) * CGFloat(alpha)
        }

        // 1997 Application Switcher (far right) + beveled divider
        if w97 > 0.01 {
            let swR = CGRect(x: rx - 28, y: btnY, width: 28, height: btnH)
            let swOpen = (openMenuID == "finder")
            if w97 >= 0.5 {
                drawBarHighlight(swR, open: swOpen, hovered: hoveredID == "tm_menu_finder")
                ctx.registerHit(HitRegion(id: "tm_menu_finder", rectPt: swR, clipRectPt: deskR, zOrder: 200, role: .button, label: "Application Menu: \(appTitle)", isSelected: swOpen))
                buttonRects["finder"] = swR
            }
            let iconR = CGRect(x: (swR.midX - 8).rounded(), y: (menuR.midY - 8).rounded(), width: 16, height: 16)
            drawEraAppIcon(ctx: ctx, rect: iconR, appKey: "finder", fallbackSymbol: "face.smiling", fallbackTint: SIMD4(0.38, 0.44, 0.88, 1), sw: (0, 1, 0, 0, 0, 0, 0), opacity: w97, clipPt: deskR, layer: overlay)
            let divX = swR.minX - 6
            ctx.addRect(CGRect(x: divX - 1, y: menuR.minY + 3, width: 1, height: menuH - 7), fill: SIMD4(0.45, 0.45, 0.47, w97), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: divX, y: menuR.minY + 3, width: 1, height: menuH - 7), fill: SIMD4(1, 1, 1, w97), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            rx -= (28 + 16) * CGFloat(w97)
        }

        // Far-right Spotlight magnifying glass (2007 Leopard & 2014 Yosemite; slides smoothly open BEFORE glyph appears so clock never collides at 2.5 or 4.5!)
        let spotRightW = w07 + w14
        if spotRightW > 0.01 {
            statusSymbol("magnifyingglass", width: 14, slotWeight: spotRightW)
            rx -= 2 * CGFloat(spotRightW)
        }

        // Clock (1997 & 2001 "9:41 AM", 2007+ "Fri 9:41 AM"; absent in 1984!)
        let clockAlpha = w97 + wModern
        if clockAlpha > 0.01 {
            let clockStr = (w97 + w01) >= 0.5 ? "9:41 AM" : "Fri 9:41 AM"
            let clockRole: FontRole = w97 >= 0.5 ? .semibold : (w26 >= 0.5 ? .medium : .regular)
            statusText(clockStr, role: clockRole, alpha: clockAlpha)
        }

        // Control Center & Spotlight left of clock in 2026 (authentic macOS Big Sur -> macOS 27!)
        if w26 > 0.01 {
            statusSymbol("switch.2", width: 15, slotWeight: w26)
            statusSymbol("magnifyingglass", width: 13, slotWeight: w26)
        }
        // Volume speaker (2001 Aqua + 2007 Leopard)
        if (w01 + w07) > 0.01 {
            statusSymbol("speaker.wave.2.fill", width: 16, slotWeight: w01 + w07)
        }
        // Wi-Fi (2007 Leopard + 2014 Yosemite + 2026 Liquid Glass) + Battery (2026 macOS laptop cluster)
        if (w07 + w14 + w26) > 0.01 {
            statusSymbol("wifi", width: 14, slotWeight: w07 + w14 + w26)
        }
        if w26 > 0.01 {
            statusSymbol("battery.100percent", width: 18, slotWeight: w26)
        }

        // MARK: Active Dropdown
        guard let open = openMenuID, let anchor = buttonRects[open] else { return }
        let rows = menuRows(for: open, era: era, appTitle: appTitle)
        guard !rows.isEmpty else { return }
        buildMenuDropdown(ctx: ctx, deskR: deskR, menuR: menuR, anchor: anchor, rows: rows, era: era, hoveredID: hoveredID, textCol: textCol)
    }

    // MARK: - Dropdown Content

    private func menuRows(for key: String, era: Int, appTitle: String) -> [TMMenuRow] {
        let sep = TMMenuRow(id: "-", title: "")
        let nearest = AppleUIEra.nearest(to: eraProgress)
        let aboutTitle = era == 0 ? "About the Finder…" : (era == 1 ? "About This Computer" : "About This Mac")
        let settingsTitle: String
        switch era {
        case 0: settingsTitle = "Control Panel"
        case 1: settingsTitle = "Control Panels"
        case 5: settingsTitle = "System Settings…"
        default: settingsTitle = "System Preferences…"
        }
        let tourTitle = eraTour.isRunning ? "Stop 40-Year Tour" : "Play 40-Year Tour"
        switch key {
        case "apple":
            return [
                TMMenuRow(id: "tm_dd_about", title: aboutTitle),
                sep,
                TMMenuRow(id: "tm_dd_settings", title: settingsTitle),
                TMMenuRow(id: "tm_dd_tour", title: tourTitle),
                sep,
                TMMenuRow(id: "tm_dd_reset", title: "Reset Desktop Windows")
            ]
        case "finder":
            return [
                TMMenuRow(id: "tm_dd_about", title: "About ZeroKit"),
                sep,
                TMMenuRow(id: "tm_dd_settings", title: era <= 1 ? "Preferences…" : (era == 5 ? "Settings…" : "Preferences…"), shortcut: "⌘,"),
                TMMenuRow(id: "tm_dd_sync_style", title: temporalVortexEnabled ? "Unsync App Style" : "Sync App Style", checked: temporalVortexEnabled),
                sep,
                TMMenuRow(id: "tm_dd_new_finder", title: era <= 1 ? "Show Finder" : "Show \(appTitle == "Finder" ? "Finder" : "All")")
            ]
        case "file":
            return [
                TMMenuRow(id: "tm_dd_new_finder", title: era <= 1 ? "Open" : "New Finder Window", shortcut: era <= 1 ? "⌘O" : "⌘N"),
                TMMenuRow(id: "tm_dd_close_front", title: "Close Window", shortcut: "⌘W")
            ]
        case "edit":
            return [
                TMMenuRow(id: "tm_dd_reset", title: "Undo Window Moves", shortcut: "⌘Z"),
                sep,
                TMMenuRow(id: "tm_dd_sync_style", title: "Sync App Style", checked: temporalVortexEnabled)
            ]
        case "view":
            var rows: [TMMenuRow] = [
                TMMenuRow(id: "tm_dd_view_icons", title: era <= 1 ? "by Icon" : "as Icons", shortcut: era <= 1 ? "" : "⌘1", checked: !isListView),
                TMMenuRow(id: "tm_dd_view_list", title: era <= 1 ? "by Name" : "as List", shortcut: era <= 1 ? "" : "⌘2", checked: isListView),
                sep
            ]
            for e in AppleUIEra.allCases {
                rows.append(TMMenuRow(id: "tm_dd_era_\(e.rawValue)", title: e.fullLabel, checked: e == nearest))
            }
            return rows
        case "go":
            if era <= 1 {
                return [
                    TMMenuRow(id: "tm_dd_reset", title: "Clean Up Window"),
                    sep,
                    TMMenuRow(id: "tm_dd_go_apps", title: "Open Applications", checked: selectedFolder == .applications),
                    TMMenuRow(id: "tm_dd_go_desktop", title: "Open Desktop", checked: selectedFolder == .desktop),
                    TMMenuRow(id: "tm_dd_go_docs", title: "Open Documents", checked: selectedFolder == .documents),
                    TMMenuRow(id: "tm_dd_go_downloads", title: "Open Downloads", checked: selectedFolder == .downloads),
                    sep,
                    TMMenuRow(id: "tm_dd_tour", title: tourTitle)
                ]
            }
            return [
                TMMenuRow(id: "tm_dd_go_apps", title: "Applications", shortcut: "⇧⌘A", checked: selectedFolder == .applications),
                TMMenuRow(id: "tm_dd_go_desktop", title: "Desktop", shortcut: "⇧⌘D", checked: selectedFolder == .desktop),
                TMMenuRow(id: "tm_dd_go_docs", title: "Documents", shortcut: "⇧⌘O", checked: selectedFolder == .documents),
                TMMenuRow(id: "tm_dd_go_downloads", title: "Downloads", shortcut: "⌥⌘L", checked: selectedFolder == .downloads)
            ]
        case "window":
            return [
                TMMenuRow(id: "tm_dd_zoom_finder", title: "Zoom", checked: finderZoomed),
                sep,
                TMMenuRow(id: "tm_dd_new_finder", title: "Finder", checked: frontWindow == "finder"),
                TMMenuRow(id: "tm_dd_settings", title: era == 5 ? "System Settings" : "System Preferences", checked: frontWindow == "settings")
            ]
        case "help":
            return [
                TMMenuRow(id: "tm_dd_tour", title: era <= 1 ? "Show Balloons Tour" : tourTitle),
                TMMenuRow(id: "tm_dd_about", title: "About ZeroKit")
            ]
        default:
            return []
        }
    }

    // MARK: - Era-Styled Dropdown Rendering

    private func buildMenuDropdown(
        ctx: RenderContext,
        deskR: CGRect,
        menuR: CGRect,
        anchor: CGRect,
        rows: [TMMenuRow],
        era: Int,
        hoveredID: String?,
        textCol barTextCol: SIMD4<Float>
    ) {
        let overlay: RenderLayer = .overlay
        let isLight = ctx.isLightMode
        let fontSize: CGFloat = 12.5
        let rowRole: FontRole = era == 0 ? .bold : (era == 1 ? .semibold : .regular)
        let rowH: CGFloat = era <= 1 ? 18.0 : (era == 5 ? 23.0 : 20.0)
        let sepH: CGFloat = era <= 1 ? 7.0 : 9.0
        let gutterL: CGFloat = era <= 1 ? 18.0 : 22.0
        let vPad: CGFloat = era <= 1 ? 2.0 : (era == 5 ? 6.0 : 4.0)

        var maxTitle: CGFloat = 0
        var maxShort: CGFloat = 0
        for r in rows where r.id != "-" {
            maxTitle = max(maxTitle, CGFloat(ctx.atlas.measureWidth(text: r.title, role: rowRole, sizePt: fontSize)))
            if !r.shortcut.isEmpty {
                maxShort = max(maxShort, CGFloat(ctx.atlas.measureWidth(text: r.shortcut, role: .regular, sizePt: fontSize)))
            }
        }
        let ddW = max(era <= 1 ? 140.0 : 180.0, gutterL + maxTitle + (maxShort > 0 ? maxShort + 28 : 0) + 18)
        var ddH = vPad * 2
        for r in rows { ddH += (r.id == "-") ? sepH : rowH }

        // Anchor directly under the active button (right-aligned for the 1997 App Switcher), clamped in desktop.
        var ddX = (era == 1 && anchor.midX > menuR.midX) ? anchor.maxX - ddW : anchor.minX
        ddX = max(deskR.minX + 2, min(deskR.maxX - ddW - 2, ddX))
        let ddY: CGFloat
        switch era {
        case 0: ddY = menuR.maxY - 1.25
        case 1: ddY = menuR.maxY - 1
        case 5: ddY = menuR.maxY + 4
        default: ddY = menuR.maxY
        }
        let ddR = CGRect(x: ddX, y: ddY, width: ddW, height: ddH)

        // Container chrome
        let rowRadius: Float
        let hiFill: SIMD4<Float>
        var hiFillBottom: SIMD4<Float>? = nil
        let rowText: SIMD4<Float>
        let shortText: SIMD4<Float>
        let sepCol: SIMD4<Float>
        switch era {
        case 0:
            // Sharp black-bordered white with 1.5px solid black offset shadow.
            ctx.addRect(ddR.offsetBy(dx: 1.5, dy: 1.5), fill: SIMD4(0, 0, 0, 1), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(ddR, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.0, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            rowRadius = 0; hiFill = SIMD4(0, 0, 0, 1)
            rowText = SIMD4(0, 0, 0, 1); shortText = SIMD4(0, 0, 0, 1); sepCol = SIMD4(0.5, 0.5, 0.5, 1)
        case 1:
            // Platinum bevel with soft offset shadow.
            ctx.addRect(ddR.offsetBy(dx: 2, dy: 2), fill: SIMD4(0, 0, 0, 0.42), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(ddR, fill: SIMD4(0.867, 0.867, 0.875, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.0, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: ddR.minX + 1, y: ddR.minY + 1, width: ddR.width - 2, height: 1), fill: SIMD4(1, 1, 1, 1), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: ddR.minX + 1, y: ddR.minY + 1, width: 1, height: ddR.height - 2), fill: SIMD4(1, 1, 1, 1), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: ddR.minX + 1, y: ddR.maxY - 2, width: ddR.width - 2, height: 1), fill: SIMD4(0.60, 0.60, 0.62, 1), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: ddR.maxX - 2, y: ddR.minY + 1, width: 1, height: ddR.height - 2), fill: SIMD4(0.60, 0.60, 0.62, 1), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            rowRadius = 0; hiFill = SIMD4(0.24, 0.24, 0.62, 1)
            rowText = SIMD4(0, 0, 0, 1); shortText = SIMD4(0, 0, 0, 1); sepCol = SIMD4(0.55, 0.55, 0.57, 1)
        case 2:
            // Aqua translucent pinstripe dropdown, glossy blue highlight.
            ctx.addSoftShadow(ddR, radiusPt: 4, sigmaPt: 9, offsetYPt: 5, color: SIMD4(0, 0, 0, 0.42), clipPt: deskR, layer: overlay)
            ctx.addRect(ddR, radiusPt: 4, fill: SIMD4(1, 1, 1, 0.94), border: SIMD4(0.55, 0.58, 0.64, 0.55), borderWidthPt: 0.75, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            var sy = ddR.minY + 2
            while sy < ddR.maxY - 2 {
                ctx.addRect(CGRect(x: ddR.minX + 1, y: sy, width: ddR.width - 2, height: 1), fill: SIMD4(0.929, 0.945, 0.973, 0.85), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
                sy += 3
            }
            rowRadius = 0; hiFill = SIMD4(0.42, 0.66, 0.99, 1); hiFillBottom = SIMD4(0.10, 0.40, 0.88, 1)
            rowText = SIMD4(0.02, 0.02, 0.03, 1); shortText = SIMD4(0.02, 0.02, 0.03, 0.85); sepCol = SIMD4(0.72, 0.75, 0.80, 1)
        case 3:
            // Snow Leopard crisp translucent white dropdown with glossy Sapphire highlight.
            ctx.addSoftShadow(ddR, radiusPt: 5, sigmaPt: 12, offsetYPt: 6, color: SIMD4(0, 0, 0, 0.32), clipPt: deskR, layer: overlay)
            ctx.addRect(ddR, radiusPt: 5, fill: SIMD4(1.0, 1.0, 1.0, 0.96), fillBottom: SIMD4(0.965, 0.969, 0.980, 0.96), border: SIMD4(0, 0, 0, 0.24), borderWidthPt: 0.65, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            rowRadius = 0; hiFill = SIMD4(0.361, 0.639, 0.976, 1); hiFillBottom = SIMD4(0.114, 0.424, 0.902, 1)
            rowText = SIMD4(0.05, 0.05, 0.07, 1); shortText = SIMD4(0.05, 0.05, 0.07, 0.72); sepCol = SIMD4(0.84, 0.85, 0.88, 1)
        case 4:
            if isLight {
                // Yosemite Light Mode frosted translucent rounded dropdown.
                ctx.addSoftShadow(ddR, radiusPt: 5, sigmaPt: 12, offsetYPt: 6, color: SIMD4(0, 0, 0, 0.28), clipPt: deskR, layer: overlay)
                ctx.addLiquidGlass(ddR, radiusPt: 5, tint: SIMD4(0.97, 0.97, 0.98, 0.86), border: SIMD4(0, 0, 0, 0.14), borderWidthPt: 0.5, clipPt: deskR, layer: overlay)
                ctx.addRect(ddR, radiusPt: 5, fill: SIMD4(0.97, 0.97, 0.98, 0.62), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
                rowRadius = 0; hiFill = SIMD4(0.18, 0.47, 0.98, 1)
                rowText = SIMD4(0, 0, 0, 0.92); shortText = SIMD4(0, 0, 0, 0.55); sepCol = SIMD4(0, 0, 0, 0.12)
            } else {
                // Yosemite Dark Mode frosted dark vibrancy dropdown (NSVisualEffectMaterial.dark — single translucent pass!).
                ctx.addSoftShadow(ddR, radiusPt: 5, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, 0.48), clipPt: deskR, layer: overlay)
                ctx.addLiquidGlass(ddR, radiusPt: 5, tint: SIMD4(0.110, 0.118, 0.138, 0.52), border: SIMD4(1, 1, 1, 0.18), borderWidthPt: 0.6, clipPt: deskR, layer: overlay)
                rowRadius = 0; hiFill = SIMD4(0.0, 0.478, 1.0, 1)
                rowText = SIMD4(1, 1, 1, 0.94); shortText = SIMD4(1, 1, 1, 0.58); sepCol = SIMD4(1, 1, 1, 0.15)
            }
        default:
            // 2026 Liquid Glass dropdown.
            ctx.addSoftShadow(ddR, radiusPt: 12, sigmaPt: 16, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.30), clipPt: deskR, layer: overlay)
            ctx.addLiquidGlass(ddR, radiusPt: 12, clipPt: deskR, layer: overlay)
            rowRadius = 7; hiFill = ctx.palette.accent
            rowText = ctx.palette.textPrimary; shortText = ctx.palette.textSecondary
            sepCol = isLight ? SIMD4(0, 0, 0, 0.10) : SIMD4(1, 1, 1, 0.12)
        }
        _ = barTextCol

        // Rows
        var ry = ddR.minY + vPad
        let rowInset: CGFloat = era == 5 ? 5 : (era <= 1 ? 1 : 0)
        for row in rows {
            if row.id == "-" {
                let lineY = ry + sepH * 0.5 - 0.5
                if era == 0 {
                    // 1984 dotted separator
                    var dx = ddR.minX + 1
                    while dx < ddR.maxX - 1 {
                        ctx.addRect(CGRect(x: dx, y: lineY, width: 1, height: 1), fill: sepCol, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
                        dx += 2
                    }
                } else {
                    let inset: CGFloat = era == 5 ? 12 : 1
                    ctx.addRect(CGRect(x: ddR.minX + inset, y: lineY, width: ddR.width - inset * 2, height: 1), fill: sepCol, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
                    if era == 1 {
                        ctx.addRect(CGRect(x: ddR.minX + 2, y: lineY + 1, width: ddR.width - 4, height: 1), fill: SIMD4(1, 1, 1, 1), clipPt: deskR, layer: overlay, bypassStyleTransform: true)
                    }
                }
                ry += sepH
                continue
            }
            let rR = CGRect(x: ddR.minX + rowInset, y: ry, width: ddR.width - rowInset * 2, height: rowH)
            let isHov = (hoveredID == row.id)
            if isHov {
                ctx.addRect(rR, radiusPt: rowRadius, fill: hiFill, fillBottom: hiFillBottom, clipPt: deskR, layer: overlay, bypassStyleTransform: true)
            }
            let tc: SIMD4<Float> = isHov ? SIMD4(1, 1, 1, 1) : rowText
            let sc: SIMD4<Float> = isHov ? SIMD4(1, 1, 1, 0.92) : shortText
            if row.checked {
                ctx.drawSymbol("checkmark", centerXPt: Float(ddR.minX + gutterL * 0.5 + 1), centerYPt: Float(rR.midY), pointSize: 10.5, role: era == 0 ? .bold : .semibold, color: tc, clipPt: deskR, layer: overlay)
            }
            ctx.drawText(row.title, xPt: Float(ddR.minX + gutterL), yPt: Float(rR.midY) - Float(fontSize) * 0.62, role: rowRole, sizePt: fontSize, color: tc, clipPt: deskR, layer: overlay)
            if !row.shortcut.isEmpty {
                let w = CGFloat(ctx.atlas.measureWidth(text: row.shortcut, role: .regular, sizePt: fontSize))
                ctx.drawText(row.shortcut, xPt: Float(ddR.maxX - 12 - w), yPt: Float(rR.midY) - Float(fontSize) * 0.62, role: .regular, sizePt: fontSize, color: sc, clipPt: deskR, layer: overlay)
            }
            ctx.registerHit(HitRegion(id: row.id, rectPt: rR, clipRectPt: deskR, zOrder: 260, role: .button, label: row.title, isSelected: row.checked))
            ry += rowH
        }
    }
}
