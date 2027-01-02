import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Atom: `MaterialAtom` (`zerokit add material`).
///
/// Pure `ZeroKitCore` programmable optical surface recipes (zero AppKit / UIKit / SwiftUI).
/// Unboxes `NSVisualEffectView`, macOS Control Center dual-rim nested panels, and Liquid Glass
/// into editable `SurfaceMaterial` values rendered at 120 Hz via `ctx.addMaterial(...)` (Mode 12)
/// and mirrored 1:1 on behind-window `CABackdropLayer`s via `ZeroKitBackdropBlurView.apply(_:)`.
public enum MaterialAtom {
    public enum Preset: String, CaseIterable, Sendable {
        case ultraThin = "Ultra Thin"
        case thin = "Thin"
        case regular = "Regular"
        case thick = "Thick"
        case sidebar = "Sidebar"
        case popover = "Popover"
        case menu = "Menu"
        case hudWindow = "HUD Window"
        case controlCenter = "Control Center"
        case controlCenterNested = "Nested Module"
        case liquidGlass = "Liquid Glass"
    }

    /// Resolves a calibrated Light/Dark `SurfaceMaterial` recipe — edit any parameter here to
    /// customize blur, saturation, brightness, blend modes, frosted grain, or dual rims directly.
    public static func resolve(_ preset: Preset, isLight: Bool) -> SurfaceMaterial {
        switch preset {
        case .ultraThin: return .ultraThin(isLight: isLight)
        case .thin: return .thin(isLight: isLight)
        case .regular: return .regular(isLight: isLight)
        case .thick: return .thick(isLight: isLight)
        case .sidebar: return .sidebar(isLight: isLight)
        case .popover: return .popover(isLight: isLight)
        case .menu: return .menu(isLight: isLight)
        case .hudWindow: return .hudWindow(isLight: isLight)
        case .controlCenter: return .controlCenter(isLight: isLight)
        case .controlCenterNested: return .controlCenterNested(isLight: isLight)
        case .liquidGlass: return .liquidGlass(isLight: isLight)
        }
    }

    /// Draws an elevated `SurfaceMaterial` panel with grounded soft shadow and automatic
    /// Reduce Transparency / inactive-window fallbacks.
    @discardableResult
    public static func drawPanel(
        into ctx: RenderContext,
        rectPt: CGRect,
        radiusPt: Float = 16,
        material: SurfaceMaterial,
        shadowSigmaPt: Float = 18,
        shadowOffsetYPt: Float = 8,
        opacity: Float = 1.0,
        respectsInactiveWindow: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) -> CGRect {
        let targetLayer = layer ?? (ctx.activeLayer.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : ctx.activeLayer)
        let r = ctx.themeRadius(radiusPt)
        let suppressShadow = ctx.reduceTransparency || (respectsInactiveWindow && !ctx.isWindowKey)
        if shadowSigmaPt > 0.1 && !suppressShadow {
            ctx.addSoftShadow(
                rectPt,
                radiusPt: r,
                sigmaPt: shadowSigmaPt,
                offsetYPt: shadowOffsetYPt,
                color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.14 : 0.34),
                opacity: opacity,
                occluderOpaque: true,
                clipPt: clipPt,
                layer: targetLayer
            )
        }
        ctx.addMaterial(
            rectPt,
            radiusPt: r,
            material: material,
            opacity: opacity,
            respectsInactiveWindow: respectsInactiveWindow,
            clipPt: clipPt,
            layer: targetLayer
        )
        return rectPt
    }

    /// Draws a nested macOS Control Center module tile inside a parent material container using
    /// concentric corner geometry (`Theme.concentricRadius`) and dual inner/outer rim separation.
    @discardableResult
    public static func drawNestedModule(
        into ctx: RenderContext,
        id: String? = nil,
        rectPt: CGRect,
        outerRadiusPt: Float,
        insetPt: Float,
        title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        isActive: Bool = false,
        isHovered: Bool = false,
        isFocused: Bool = false,
        material: SurfaceMaterial? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        zOrder: Int = 35
    ) -> CGRect {
        let targetLayer = layer ?? (ctx.activeLayer.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : ctx.activeLayer)
        let pal = ctx.palette
        let innerR = Theme.concentricRadius(outerPt: ctx.themeRadius(outerRadiusPt), insetPt: insetPt)
        var resolved = material ?? SurfaceMaterial.controlCenterNested(isLight: ctx.palette.isLight)
        if isHovered {
            resolved = resolved.withBrightness(resolved.brightness + (ctx.palette.isLight ? -0.02 : 0.04))
        }
        ctx.addMaterial(
            rectPt,
            radiusPt: innerR,
            material: resolved,
            clipPt: clipPt,
            layer: targetLayer
        )

        let pad: CGFloat = 10
        let contentClip = clipPt.map { $0.intersection(rectPt) } ?? rectPt
        var textX = rectPt.minX + pad
        if let sym = symbol {
            let badgeSize: CGFloat = 28
            let badgeRect = CGRect(x: rectPt.minX + pad, y: rectPt.midY - badgeSize * 0.5, width: badgeSize, height: badgeSize)
            let badgeFill = isActive ? pal.accent : (ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.14))
            let accentInk = Theme.filledForeground(on: pal.accent, increaseContrast: ctx.increaseContrast)
            let symCol = isActive ? accentInk : pal.textPrimary
            ctx.addRect(badgeRect, radiusPt: Float(badgeSize * 0.5), fill: badgeFill, clipPt: contentClip, layer: targetLayer)
            ctx.drawSymbol(sym, centerXPt: Float(badgeRect.midX), centerYPt: Float(badgeRect.midY), pointSize: 13, role: .semibold, color: symCol, clipPt: contentClip, layer: targetLayer)
            textX = badgeRect.maxX + 9
        }

        let primInk = ctx.glassInk(.primary)
        let secInk = ctx.glassInk(.secondary)
        let maxW = max(20, rectPt.maxX - textX - pad)
        if let sub = subtitle, !sub.isEmpty {
            let lineOffset = 7.5 * CGFloat(ctx.textScale)
            let titleY = ctx.centeredTextOriginY(centerYPt: rectPt.midY - lineOffset, role: .semibold, sizePt: 12.5, applyTextScale: true)
            let subY = ctx.centeredTextOriginY(centerYPt: rectPt.midY + lineOffset, role: .regular, sizePt: 11, applyTextScale: true)
            ctx.drawText(title, xPt: Float(textX), yPt: titleY, role: .semibold, sizePt: 12.5, ink: primInk, maxWidthPt: maxW, clipPt: contentClip, layer: targetLayer, applyTextScale: true)
            ctx.drawText(sub, xPt: Float(textX), yPt: subY, role: .regular, sizePt: 11, ink: secInk, maxWidthPt: maxW, clipPt: contentClip, layer: targetLayer, applyTextScale: true)
        } else {
            let titleY = ctx.centeredTextOriginY(centerYPt: rectPt.midY, role: .semibold, sizePt: 12.5, applyTextScale: true)
            ctx.drawText(title, xPt: Float(textX), yPt: titleY, role: .semibold, sizePt: 12.5, ink: primInk, maxWidthPt: maxW, clipPt: contentClip, layer: targetLayer, applyTextScale: true)
        }

        if let id {
            ctx.registerHit(HitRegion(
                id: id,
                rectPt: rectPt,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: .toggle,
                label: title,
                value: isActive ? "1" : "0",
                isSelected: isActive,
                isFocused: isFocused,
                cursor: .pointingHand
            ))
        }
        return rectPt
    }
}
