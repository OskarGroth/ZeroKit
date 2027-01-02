import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Pixel-calibrated macOS 27 (Dark & Light Mode) native control primitives rendered
/// 100% on GPU inside Metal (zero AppKit / SwiftUI imports).
/// All geometry, continuous squircle curves, tracks, thumbs, LiftLayer Liquid Glass lenses,
/// dividers, pressed highlights, inactive-window graphite, and High-Contrast borders are
/// calibrated directly against live macOS 27.2 `NSWindow` / `CALayer` captures by default,
/// and automatically inherit custom `Theme` palettes or explicit `ControlSurfaceTokens` overrides.
public struct MacOSControlMetrics: Sendable {
    public let isLight: Bool
    public let isWindowActive: Bool
    public let increaseContrast: Bool
    public let accentOverride: SIMD4<Float>?
    /// Optional resolved `ColorPalette` from a custom `Theme` (e.g. `.monochrome`, `.graphite`, `.editorial`).
    /// When `nil`, exact calibrated macOS 27 Dark/Light system surface tokens are used.
    public let palette: ColorPalette?
    /// Optional per-token explicit overrides (highest priority over both `palette` and system defaults).
    public let surfaces: ControlSurfaceTokens?

    public init(
        isLight: Bool,
        isWindowActive: Bool = true,
        increaseContrast: Bool = false,
        accentOverride: SIMD4<Float>? = nil,
        palette: ColorPalette? = nil,
        surfaces: ControlSurfaceTokens? = nil
    ) {
        self.isLight = isLight
        self.isWindowActive = isWindowActive
        self.increaseContrast = increaseContrast
        self.accentOverride = accentOverride
        self.palette = palette
        self.surfaces = surfaces
    }

    /// Resolves control metrics directly from `ctx`'s active `Theme`, appearance, window key state,
    /// and accessibility settings, with optional per-call `surfaces` overrides.
    public static func resolved(
        for ctx: RenderContext,
        isWindowActive: Bool? = nil,
        surfaces: ControlSurfaceTokens? = nil
    ) -> MacOSControlMetrics {
        let theme = ctx.theme
        let effLight = ctx.palette.isLight
        let usePalette = theme.hasCustomControlAppearance(isLight: effLight)
        let themeSurfaces = theme.controlSurfaces(isLight: effLight)
        let mergedSurfaces: ControlSurfaceTokens? = if let base = themeSurfaces {
            base.merging(surfaces)
        } else {
            surfaces
        }
        let customAccent: SIMD4<Float>? = if let explicitAccent = mergedSurfaces?.accent {
            explicitAccent
        } else if theme.accentOverride != nil || usePalette {
            ctx.palette.accent
        } else {
            nil
        }
        return MacOSControlMetrics(
            isLight: effLight,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            increaseContrast: ctx.increaseContrast,
            accentOverride: customAccent,
            palette: usePalette ? ctx.palette : nil,
            surfaces: mergedSurfaces
        )
    }

    // Exact macOS 27 accent & control colors (active key-window accent vs inactive-window graphite)
    // Note: Dark Mode brightens (mixes toward white) on mouseDown; Light Mode darkens (mixes toward black).
    public var accentBlue: SIMD4<Float> {
        if !isWindowActive {
            if let pal = palette {
                return OKLab.lerpRGBA(pal.surfaceElevated, pal.textMuted, t: isLight ? 0.28 : 0.24)
            }
            return isLight
                ? SIMD4<Float>(189.0 / 255.0, 189.0 / 255.0, 191.0 / 255.0, 1.0)
                : SIMD4<Float>(81.0 / 255.0, 81.0 / 255.0, 82.0 / 255.0, 1.0)
        }
        if let custom = surfaces?.accent ?? accentOverride {
            return custom
        }
        if increaseContrast {
            return isLight
                ? SIMD4<Float>(0.0 / 255.0, 88.0 / 255.0, 208.0 / 255.0, 1.0)
                : SIMD4<Float>(64.0 / 255.0, 156.0 / 255.0, 255.0 / 255.0, 1.0)
        }
        return isLight
            ? SIMD4<Float>(51.0 / 255.0, 117.0 / 255.0, 240.0 / 255.0, 1.0)
            : SIMD4<Float>(52.0 / 255.0, 120.0 / 255.0, 246.0 / 255.0, 1.0)
    }

    public var accentBluePressed: SIMD4<Float> {
        if let explicit = surfaces?.accentPressed { return explicit }
        if let custom = surfaces?.accent ?? accentOverride {
            let lum = Theme.relativeLuminance(custom)
            // Shift bright accents slightly darker and dark accents slightly lighter so press feedback stays crisp
            // even on white-on-obsidian or ink-on-opal monochrome themes, while never landing on the L≈0.18 WCAG saddle.
            let deltaL: Float = lum > 0.65 ? -0.09 : (isLight ? -0.06 : 0.06)
            var shifted = OKLab.shiftLightness(custom, deltaL: deltaL)
            if Theme.contrastRatio(Theme.accessibleForeground(on: shifted), shifted) < 4.5 {
                shifted = OKLab.shiftLightness(shifted, deltaL: deltaL < 0 ? -0.04 : 0.04)
            }
            return shifted
        }
        if increaseContrast {
            return isLight
                ? SIMD4<Float>(0.0 / 255.0, 68.0 / 255.0, 176.0 / 255.0, 1.0)
                : SIMD4<Float>(94.0 / 255.0, 174.0 / 255.0, 255.0 / 255.0, 1.0)
        }
        return isLight
            ? SIMD4<Float>(47.0 / 255.0, 108.0 / 255.0, 222.0 / 255.0, 1.0)
            : SIMD4<Float>(72.0 / 255.0, 133.0 / 255.0, 247.0 / 255.0, 1.0)
    }

    public var accentBlueDisabled: SIMD4<Float> {
        if let explicit = surfaces?.accentDisabled { return explicit }
        if !isWindowActive {
            if let pal = palette {
                return OKLab.lerpRGBA(pal.surfaceSubtle, pal.surfaceElevated, t: 0.45)
            }
            return isLight
                ? SIMD4<Float>(218.0 / 255.0, 218.0 / 255.0, 221.0 / 255.0, 1.0)
                : SIMD4<Float>(58.0 / 255.0, 58.0 / 255.0, 60.0 / 255.0, 1.0)
        }
        if let custom = surfaces?.accent ?? accentOverride {
            let base = palette?.canvasBg ?? (isLight ? SIMD4<Float>(0.92, 0.92, 0.94, 1.0) : SIMD4<Float>(0.18, 0.18, 0.20, 1.0))
            return OKLab.lerpRGBA(custom, base, t: 0.48)
        }
        return isLight
            ? SIMD4<Float>(108.0 / 255.0, 153.0 / 255.0, 239.0 / 255.0, 1.0)
            : SIMD4<Float>(52.0 / 255.0, 98.0 / 255.0, 182.0 / 255.0, 1.0)
    }

    /// High-contrast foreground ink for labels, checkmarks, and glyphs drawn on top of `background`.
    /// Uses `surfaces?.accentForeground` if explicitly overridden; under `increaseContrast` maximizes
    /// strict WCAG contrast; otherwise matches Apple HIG by keeping pure white on saturated native
    /// accents (System Blue/Red/Purple/Indigo, `L <= 0.28`, guaranteeing >= 3.18:1 contrast) and
    /// flipping to deep obsidian ink on brighter fills (`L > 0.28`, guaranteeing >= 6.2:1 contrast).
    public func foregroundColor(on background: SIMD4<Float>) -> SIMD4<Float> {
        if let explicit = surfaces?.accentForeground { return explicit }
        if increaseContrast {
            let fg = Theme.accessibleForeground(on: background)
            return SIMD4<Float>(fg.x, fg.y, fg.z, 0.98)
        }
        let lum = Theme.relativeLuminance(background)
        if lum > 0.28 {
            return SIMD4<Float>(0.04, 0.05, 0.07, 0.98)
        }
        return SIMD4<Float>(1.0, 1.0, 1.0, 0.98)
    }

    /// High-contrast foreground ink for labels, checkmarks, and glyphs drawn on top of `accentBlue`.
    public var accentForeground: SIMD4<Float> {
        foregroundColor(on: accentBlue)
    }

    public var checkboxOnFill: SIMD4<Float> {
        if !isWindowActive {
            if let pal = palette {
                return OKLab.lerpRGBA(pal.surfaceElevated, pal.textMuted, t: isLight ? 0.24 : 0.22)
            }
            return isLight
                ? SIMD4<Float>(211.0 / 255.0, 211.0 / 255.0, 213.0 / 255.0, 1.0)
                : SIMD4<Float>(62.0 / 255.0, 62.0 / 255.0, 63.0 / 255.0, 1.0)
        }
        if let custom = surfaces?.accent ?? accentOverride { return custom }
        if increaseContrast { return accentBlue }
        return isLight
            ? SIMD4<Float>(51.0 / 255.0, 117.0 / 255.0, 240.0 / 255.0, 1.0)
            : SIMD4<Float>(57.0 / 255.0, 123.0 / 255.0, 247.0 / 255.0, 1.0)
    }

    public var checkboxOnPressed: SIMD4<Float> {
        if surfaces?.accentPressed != nil || surfaces?.accent != nil || accentOverride != nil { return accentBluePressed }
        if increaseContrast { return accentBluePressed }
        return isLight
            ? SIMD4<Float>(46.0 / 255.0, 106.0 / 255.0, 217.0 / 255.0, 1.0)
            : SIMD4<Float>(76.0 / 255.0, 136.0 / 255.0, 248.0 / 255.0, 1.0)
    }

    public var destructiveRed: SIMD4<Float> {
        if !isWindowActive { return controlFill }
        if let explicit = surfaces?.destructive { return explicit }
        if let pal = palette, !increaseContrast { return pal.danger }
        if increaseContrast {
            return isLight
                ? SIMD4<Float>(215.0 / 255.0, 0.0 / 255.0, 21.0 / 255.0, 1.0)
                : SIMD4<Float>(255.0 / 255.0, 105.0 / 255.0, 97.0 / 255.0, 1.0)
        }
        return isLight
            ? SIMD4<Float>(235.0 / 255.0, 76.0 / 255.0, 70.0 / 255.0, 1.0)
            : SIMD4<Float>(235.0 / 255.0, 83.0 / 255.0, 78.0 / 255.0, 1.0)
    }

    public var destructiveRedPressed: SIMD4<Float> {
        if let explicit = surfaces?.destructivePressed { return explicit }
        if let pal = palette, !increaseContrast {
            return OKLab.shiftLightness(pal.danger, deltaL: isLight ? -0.06 : 0.06)
        }
        if increaseContrast {
            return isLight
                ? SIMD4<Float>(182.0 / 255.0, 0.0 / 255.0, 18.0 / 255.0, 1.0)
                : SIMD4<Float>(255.0 / 255.0, 130.0 / 255.0, 122.0 / 255.0, 1.0)
        }
        return isLight
            ? SIMD4<Float>(212.0 / 255.0, 69.0 / 255.0, 63.0 / 255.0, 1.0)
            : SIMD4<Float>(237.0 / 255.0, 100.0 / 255.0, 95.0 / 255.0, 1.0)
    }

    public var controlFill: SIMD4<Float> {
        if let explicit = surfaces?.controlFill { return explicit }
        if let pal = palette {
            return isLight
                ? OKLab.shiftLightness(pal.surfaceSubtle, deltaL: -0.03)
                : OKLab.shiftLightness(pal.surfaceElevated, deltaL: 0.025)
        }
        // Translucent semantic fills (matching macOS 27 NSColor) composite naturally over BOTH
        // window chrome (#1E1E1E / #ECECEC) AND elevated/grouped cards (`surfaceElevated` / #FFFFFF).
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.055)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.085)
    }

    public var controlFillPressed: SIMD4<Float> {
        if let explicit = surfaces?.controlFillPressed { return explicit }
        if palette != nil || surfaces?.controlFill != nil {
            return OKLab.shiftLightness(controlFill, deltaL: isLight ? -0.075 : 0.075)
        }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.110)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.168)
    }

    public var controlFillDisabled: SIMD4<Float> {
        if let explicit = surfaces?.controlFillDisabled { return explicit }
        if let pal = palette {
            return OKLab.lerpRGBA(controlFill, pal.canvasBg, t: 0.38)
        }
        if surfaces?.controlFill != nil {
            return OKLab.shiftLightness(controlFill, deltaL: isLight ? 0.03 : -0.03)
        }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.030)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.042)
    }

    public var trackOff: SIMD4<Float> {
        if let explicit = surfaces?.trackOff { return explicit }
        if let pal = palette {
            return isLight
                ? OKLab.shiftLightness(pal.surfaceSubtle, deltaL: -0.05)
                : OKLab.shiftLightness(pal.surfaceElevated, deltaL: 0.04)
        }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.075)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.105)
    }

    public var trackOffPressed: SIMD4<Float> {
        if let explicit = surfaces?.trackOffPressed { return explicit }
        if palette != nil || surfaces?.trackOff != nil {
            return OKLab.shiftLightness(trackOff, deltaL: isLight ? -0.075 : 0.075)
        }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.135)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.185)
    }

    public var switchTrackOn: SIMD4<Float> {
        if !isWindowActive {
            if let pal = palette {
                return OKLab.lerpRGBA(pal.surfaceElevated, pal.textMuted, t: isLight ? 0.30 : 0.28)
            }
            return isLight
                ? SIMD4<Float>(186.0 / 255.0, 186.0 / 255.0, 190.0 / 255.0, 1.0)
                : SIMD4<Float>(94.0 / 255.0, 94.0 / 255.0, 98.0 / 255.0, 1.0)
        }
        if let explicit = surfaces?.switchTrackOn { return explicit }
        if let custom = surfaces?.accent ?? accentOverride { return custom }
        if increaseContrast { return accentBlue }
        return isLight
            ? SIMD4<Float>(51.0 / 255.0, 116.0 / 255.0, 238.0 / 255.0, 1.0)
            : SIMD4<Float>(56.0 / 255.0, 122.0 / 255.0, 244.0 / 255.0, 1.0)
    }

    public var switchTrackOnPressed: SIMD4<Float> {
        if !isWindowActive { return switchTrackOn }
        if let explicit = surfaces?.switchTrackOnPressed { return explicit }
        if surfaces?.switchTrackOn != nil {
            let lum = Theme.relativeLuminance(switchTrackOn)
            return OKLab.shiftLightness(switchTrackOn, deltaL: lum > 0.65 ? -0.09 : (isLight ? -0.06 : 0.06))
        }
        if surfaces?.accent != nil || accentOverride != nil { return accentBluePressed }
        if increaseContrast { return accentBluePressed }
        return isLight
            ? SIMD4<Float>(46.0 / 255.0, 105.0 / 255.0, 215.0 / 255.0, 1.0)
            : SIMD4<Float>(75.0 / 255.0, 135.0 / 255.0, 246.0 / 255.0, 1.0)
    }

    public var switchTrackOff: SIMD4<Float> {
        if let explicit = surfaces?.switchTrackOff { return explicit }
        if palette != nil { return trackOff }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.095)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.135)
    }

    public var switchTrackOffPressed: SIMD4<Float> {
        if let explicit = surfaces?.switchTrackOffPressed { return explicit }
        if palette != nil || surfaces?.switchTrackOff != nil {
            return OKLab.shiftLightness(switchTrackOff, deltaL: isLight ? -0.075 : 0.075)
        }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.155)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.195)
    }

    /// Resting knob/thumb fill for switches and sliders.
    public var thumbFill: SIMD4<Float> {
        if let explicit = surfaces?.thumbFill { return explicit }
        if isLight {
            return SIMD4<Float>(1, 1, 1, 1.0)
        }
        return SIMD4<Float>(225.0 / 255.0, 225.0 / 255.0, 225.0 / 255.0, 1.0)
    }

    /// Switch thumb fill when `isOn == true` (automatically shifts to crisp dark ceramic when the ON track is bright!).
    public var thumbFillOn: SIMD4<Float> {
        if let explicit = surfaces?.thumbFillOn { return explicit }
        if Theme.relativeLuminance(switchTrackOn) > 0.72 {
            // High-luminance ON track (e.g. white-on-obsidian monochrome): use crisp dark ceramic thumb for contrast.
            return palette?.canvasBg ?? SIMD4<Float>(0.08, 0.08, 0.09, 1.0)
        }
        if isLight { return thumbFill }
        if palette != nil { return SIMD4<Float>(0.96, 0.96, 0.98, 1.0) }
        return SIMD4<Float>(228.0 / 255.0, 236.0 / 255.0, 252.0 / 255.0, 1.0)
    }

    public var popUpFill: SIMD4<Float> {
        if let explicit = surfaces?.popUpFill { return explicit }
        if palette != nil || surfaces?.controlFill != nil {
            return isLight ? controlFill : OKLab.shiftLightness(controlFill, deltaL: 0.03)
        }
        return isLight
            ? controlFill
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.115)
    }

    public var popUpFillOpen: SIMD4<Float> {
        if let explicit = surfaces?.popUpFillOpen { return explicit }
        if palette != nil || surfaces?.popUpFill != nil || surfaces?.controlFill != nil {
            return OKLab.shiftLightness(popUpFill, deltaL: isLight ? -0.075 : 0.065)
        }
        return isLight
            ? controlFillPressed
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.190)
    }

    public var popUpBorder: SIMD4<Float> {
        if increaseContrast { return highContrastBorder }
        if let explicit = surfaces?.popUpBorder { return explicit }
        if let pal = palette { return pal.border }
        return isLight ? SIMD4<Float>(0, 0, 0, 0.065) : SIMD4<Float>(1, 1, 1, 0.14)
    }

    public var inactiveSelectedFill: SIMD4<Float> {
        if let pal = palette {
            return OKLab.lerpRGBA(pal.surfaceElevated, pal.textMuted, t: isLight ? 0.22 : 0.20)
        }
        return isLight
            ? SIMD4<Float>(200.0 / 255.0, 200.0 / 255.0, 203.0 / 255.0, 1.0)
            : SIMD4<Float>(74.0 / 255.0, 74.0 / 255.0, 77.0 / 255.0, 1.0)
    }

    public var progressFill: SIMD4<Float> {
        if !isWindowActive {
            if let pal = palette { return pal.textMuted }
            return isLight
                ? SIMD4<Float>(170.0 / 255.0, 170.0 / 255.0, 170.0 / 255.0, 1.0)
                : SIMD4<Float>(168.0 / 255.0, 168.0 / 255.0, 170.0 / 255.0, 1.0)
        }
        return accentBlue
    }

    public var labelPrimary: SIMD4<Float> {
        if let explicit = surfaces?.labelPrimary { return explicit }
        if increaseContrast {
            return isLight ? SIMD4<Float>(0, 0, 0, 1.0) : SIMD4<Float>(1, 1, 1, 1.0)
        }
        if let pal = palette { return pal.textPrimary }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.85)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.88)
    }

    public var labelSecondary: SIMD4<Float> {
        if let explicit = surfaces?.labelSecondary { return explicit }
        if increaseContrast {
            return isLight ? SIMD4<Float>(0, 0, 0, 0.78) : SIMD4<Float>(1, 1, 1, 0.78)
        }
        if let pal = palette { return pal.textSecondary }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.50)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.55)
    }

    public var labelDisabled: SIMD4<Float> {
        if let explicit = surfaces?.labelDisabled { return explicit }
        if let pal = palette {
            return SIMD4<Float>(pal.textPrimary.x, pal.textPrimary.y, pal.textPrimary.z, isLight ? 0.34 : 0.36)
        }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.30)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.34)
    }

    public var fieldBg: SIMD4<Float> {
        if let explicit = surfaces?.fieldBg { return explicit }
        if let pal = palette { return pal.surfaceSubtle }
        return isLight
            ? SIMD4<Float>(254.0 / 255.0, 254.0 / 255.0, 254.0 / 255.0, 1.0)
            : SIMD4<Float>(23.0 / 255.0, 23.0 / 255.0, 24.0 / 255.0, 1.0)
    }

    public var fieldBorder: SIMD4<Float> {
        if let explicit = surfaces?.fieldBorder { return explicit }
        if increaseContrast {
            return isLight ? SIMD4<Float>(0, 0, 0, 0.58) : SIMD4<Float>(1, 1, 1, 0.58)
        }
        if let pal = palette { return pal.border }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.08)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.05)
    }

    public var selectionBg: SIMD4<Float> {
        if let explicit = surfaces?.selectionBg { return explicit }
        if !isWindowActive {
            if let pal = palette {
                return OKLab.lerpRGBA(pal.surfaceElevated, pal.textMuted, t: 0.25)
            }
            return isLight
                ? SIMD4<Float>(212.0 / 255.0, 212.0 / 255.0, 214.0 / 255.0, 1.0)
                : SIMD4<Float>(72.0 / 255.0, 72.0 / 255.0, 76.0 / 255.0, 1.0)
        }
        if let pal = palette {
            return OKLab.lerpRGBA(pal.canvasBg, pal.accent, t: isLight ? 0.22 : 0.28)
        }
        return isLight
            ? SIMD4<Float>(186.0 / 255.0, 214.0 / 255.0, 251.0 / 255.0, 1.0)
            : SIMD4<Float>(63.0 / 255.0, 99.0 / 255.0, 139.0 / 255.0, 1.0)
    }

    public var focusRing: SIMD4<Float> {
        if let explicit = surfaces?.focusRing { return explicit }
        if increaseContrast {
            return SIMD4<Float>(accentBlue.x, accentBlue.y, accentBlue.z, 0.90)
        }
        if palette != nil || surfaces?.accent != nil || accentOverride != nil {
            return SIMD4<Float>(accentBlue.x, accentBlue.y, accentBlue.z, isLight ? 0.45 : 0.52)
        }
        return isLight
            ? SIMD4<Float>(51.0 / 255.0, 117.0 / 255.0, 240.0 / 255.0, 0.52)
            : SIMD4<Float>(76.0 / 255.0, 148.0 / 255.0, 220.0 / 255.0, 0.56)
    }

    public var divider: SIMD4<Float> {
        if let explicit = surfaces?.divider { return explicit }
        if increaseContrast {
            return isLight ? SIMD4<Float>(0, 0, 0, 0.42) : SIMD4<Float>(1, 1, 1, 0.42)
        }
        if let pal = palette { return pal.border }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.14)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.16)
    }

    /// High-contrast outline drawn around every control bezel when Increase Contrast is enabled.
    public var highContrastBorder: SIMD4<Float> {
        guard increaseContrast else { return .zero }
        return isLight
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.46)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.50)
    }

    public var highContrastBorderWidth: Float {
        increaseContrast ? 1.0 : 0.0
    }
}

public enum MacPushButtonStyle: Sendable {
    case borderedProminent
    case bordered
    case destructiveProminent
}

public enum MacCheckboxState: Int, Sendable {
    case off = 0
    case on = 1
    case mixed = 2
}

public extension RenderContext {

    /// Emits a native macOS 8-spoke indeterminate `NSProgressIndicator` spinner (mode 6 GPU SDF).
    func addMacSpinner(
        _ rectPt: CGRect,
        phaseSeconds: Float,
        color: SIMD4<Float>? = nil,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        addActivitySpinner(rectPt, phaseSeconds: phaseSeconds, color: color, opacity: opacity, clipPt: clipPt, layer: layer)
    }

    /// Native macOS 27 push button (24pt height, 6pt continuous squircle, theme-aware surface fills,
    /// authentic press-only highlight—lighter in Dark Mode, darker in Light Mode—and High-Contrast border).
    @discardableResult
    func macPushButton(
        id: String,
        rect: CGRect,
        title: String,
        symbol: String? = nil,
        style: MacPushButtonStyle = .bordered,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        let r: Float = 6.0

        if isFocused && isEnabled && isWindowActive {
            addRect(rect.insetBy(dx: -3.0, dy: -3.0), radiusPt: r + 3.0, fill: .zero, border: m.focusRing, borderWidthPt: 3.0, continuous: true, clipPt: clipPt, layer: layer)
        }

        let fill: SIMD4<Float>
        let textCol: SIMD4<Float>
        let fontRole: FontRole
        let borderCol: SIMD4<Float>
        switch style {
        case .borderedProminent:
            if !isWindowActive {
                fill = m.controlFill
                textCol = isEnabled ? m.labelPrimary : m.labelDisabled
                fontRole = .regular
                borderCol = m.highContrastBorder
            } else {
                fill = !isEnabled ? m.accentBlueDisabled : (isPressed ? m.accentBluePressed : m.accentBlue)
                let fg = m.foregroundColor(on: fill)
                textCol = SIMD4<Float>(fg.x, fg.y, fg.z, isEnabled ? fg.w : 0.65)
                fontRole = .medium
                borderCol = increaseContrast ? SIMD4<Float>(m.isLight ? 0 : 1, m.isLight ? 0 : 1, m.isLight ? 0 : 1, 0.55) : .zero
            }
        case .destructiveProminent:
            if !isWindowActive {
                fill = m.controlFill
                textCol = isEnabled ? m.labelPrimary : m.labelDisabled
                fontRole = .regular
                borderCol = m.highContrastBorder
            } else {
                fill = !isEnabled ? m.controlFillDisabled : (isPressed ? m.destructiveRedPressed : m.destructiveRed)
                let fg = m.foregroundColor(on: fill)
                textCol = isEnabled ? fg : m.labelDisabled
                fontRole = .medium
                borderCol = increaseContrast ? SIMD4<Float>(m.isLight ? 0 : 1, m.isLight ? 0 : 1, m.isLight ? 0 : 1, 0.55) : .zero
            }
        case .bordered:
            // macOS 27 native NSButton does NOT change fill on passive hover — ONLY on mouseDown press!
            fill = !isEnabled ? m.controlFillDisabled : (isPressed ? m.controlFillPressed : m.controlFill)
            textCol = isEnabled ? m.labelPrimary : m.labelDisabled
            fontRole = .regular
            borderCol = m.highContrastBorder
        }

        addRect(rect, radiusPt: r, fill: fill, border: borderCol, borderWidthPt: m.highContrastBorderWidth, continuous: true, clipPt: clipPt, layer: layer)

        let fontSize: CGFloat = 13.0
        let iconW: Float = symbol.map { Float(min(18, max(8, measureSymbolSize($0, pointSize: 12, role: .medium).width))) } ?? 0.0
        let iconGap: Float = (symbol != nil && !title.isEmpty) ? 5.0 : 0.0
        let availW = max(8, rect.width - CGFloat(iconW + iconGap) - 12)
        let textW = title.isEmpty ? 0 : min(Float(availW), Float(measureWidth(title, role: fontRole, sizePt: fontSize)))
        let totalW = iconW + iconGap + textW
        let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
        let midY = Float(rect.midY)

        if let sym = symbol {
            drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY, pointSize: 12, role: .medium, color: textCol, clipPt: clipPt, layer: layer)
        }
        if !title.isEmpty {
            let textY = centeredTextOriginY(centerYPt: rect.midY, role: fontRole, sizePt: fontSize)
            drawText(title, xPt: startX + iconW + iconGap, yPt: textY, role: fontRole, sizePt: fontSize, color: textCol, maxWidthPt: availW, clipPt: clipPt, layer: layer)
        }

        registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .button,
            label: title.isEmpty ? (symbol ?? id) : title,
            isFocused: isFocused,
            isEnabled: isEnabled,
            suppressDefaultFocusRing: true
        ))
        return rect
    }

    /// Returns `true` when the resolved layer for `baseLayer` renders after Pass 0 (`sceneTex`) capture
    /// (including `withSubCanvas(remapToShell: true)` remapping `.baseChrome` -> `.shellGlassChrome`).
    /// `.promotedCard` renders in Pass 0 when `compositePromotedCardIntoBlurPyramid == true`, so it is treated as pre-sceneTex in that mode.
    fileprivate func isPostSceneControlLayer(_ baseLayer: RenderLayer) -> Bool {
        let effective = resolvedLayer(baseLayer)
        if effective == .promotedCard && compositePromotedCardIntoBlurPyramid {
            return false
        }
        return effective.rawValue >= RenderLayer.glassChrome.rawValue
    }

    /// Resolves the glass overlay layer for lifted macOS 27 `LiftLayer` glass lenses so controls
    /// inside post-sceneTex layers (`.overlay`, `.menuOverlay`, `.shellGlassChrome`, `.shellOverlay`,
    /// `.shellMenuOverlay`, `.pageTransition`) never render their lens behind their host surface.
    fileprivate func resolvedControlGlassLayer(baseLayer: RenderLayer, override: RenderLayer?) -> RenderLayer {
        if let override { return override }
        return isPostSceneControlLayer(baseLayer) ? baseLayer : .glassChrome
    }

    /// Native macOS 27 Toggle Switch (54x24pt continuous pill track, 32x20pt opaque white thumb at rest,
    /// morphing into Apple's 50x31pt cr=15.5 Liquid Glass `LiftLayer` magnifying lens while pressed/dragged!).
    @discardableResult
    func macSwitch(
        id: String,
        origin: CGPoint,
        label: String? = nil,
        progress: Float, // 0 = off .. 1 = on
        liftProgress: Float = 0, // 0 = opaque thumb .. 1 = lifted 50x31 Liquid Glass lens
        overscrollPt: CGFloat = 0,
        stretch: SIMD2<Float> = SIMD2<Float>(1, 1),
        isOn: Bool,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        differentiateWithoutColor: Bool = false,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        glassLayer: RenderLayer? = nil,
        zOrder: Int = 20,
        registerHit: Bool = true
    ) -> CGRect {
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        var x = origin.x
        let switchH = MacOSControls.switchTrackSizePt.height
        let switchW = MacOSControls.switchTrackSizePt.width

        if let lbl = label, !lbl.isEmpty {
            let lblW = measureWidth(lbl, role: .regular, sizePt: 13.0)
            let lblY = centeredTextOriginY(centerYPt: origin.y + 12.0, role: .regular, sizePt: 13.0)
            drawText(lbl, xPt: Float(x), yPt: lblY, role: .regular, sizePt: 13.0, color: isEnabled ? m.labelPrimary : m.labelDisabled, clipPt: clipPt, layer: layer)
            x += lblW + 8.0
        }

        let trackRect = CGRect(x: x, y: origin.y, width: switchW, height: switchH)
        let p = max(0, min(1, progress))
        let lift = (isEnabled && !suppressesGlassLiftLens && !reduceTransparency) ? max(0, min(1, liftProgress)) : 0

        if isFocused && isEnabled && isWindowActive {
            addRect(trackRect.insetBy(dx: -3.0, dy: -3.0), radiusPt: 15.0, fill: .zero, border: m.focusRing, borderWidthPt: 3.0, continuous: true, clipPt: clipPt, layer: layer)
        }

        let onTrackCol = isEnabled ? (isPressed ? m.switchTrackOnPressed : m.switchTrackOn) : m.accentBlueDisabled
        let offTrackCol = isEnabled ? (isPressed ? m.switchTrackOffPressed : m.switchTrackOff) : m.controlFillDisabled
        // Premultiplied-alpha crossfade so translucent offTrackCol -> opaque onTrackCol transitions cleanly without white flash.
        let premulOn = SIMD3<Float>(onTrackCol.x, onTrackCol.y, onTrackCol.z) * onTrackCol.w
        let premulOff = SIMD3<Float>(offTrackCol.x, offTrackCol.y, offTrackCol.z) * offTrackCol.w
        let outA = onTrackCol.w * p + offTrackCol.w * (1.0 - p)
        let outRGB = outA > 1e-4 ? (premulOn * p + premulOff * (1.0 - p)) / outA : SIMD3<Float>(0, 0, 0)
        let trackCol = SIMD4<Float>(outRGB.x, outRGB.y, outRGB.z, outA)
        addRect(trackRect, radiusPt: 12.0, fill: trackCol, border: m.highContrastBorder, borderWidthPt: m.highContrastBorderWidth, continuous: true, clipPt: clipPt, layer: layer)

        // Differentiate Without Color / macOS On-Off Labels (`|` inside left when ON, `○` inside right when OFF)
        if differentiateWithoutColor {
            if p > 0.35 {
                let onFg = m.foregroundColor(on: onTrackCol)
                let barCol = SIMD4<Float>(onFg.x, onFg.y, onFg.z, (isEnabled ? 0.92 : 0.45) * min(1, (p - 0.35) / 0.35))
                addRect(CGRect(x: trackRect.minX + 9.5, y: trackRect.midY - 4.5, width: 1.5, height: 9.0), radiusPt: 0.75, fill: barCol, clipPt: clipPt, layer: layer)
            }
            if p < 0.65 {
                let ringA = (isEnabled ? 0.72 : 0.35) * min(1, (0.65 - p) / 0.35)
                let ringCol = m.isLight ? SIMD4<Float>(0, 0, 0, ringA) : SIMD4<Float>(1, 1, 1, ringA)
                addRect(CGRect(x: trackRect.maxX - 15.0, y: trackRect.midY - 4.5, width: 9.0, height: 9.0), radiusPt: 4.5, fill: .zero, border: ringCol, borderWidthPt: 1.35, clipPt: clipPt, layer: layer)
            }
        }

        // Rest thumb geometry: 32x20pt (inset 2pt)
        let inset = MacOSControls.switchThumbInsetPt
        let restW = MacOSControls.switchThumbWidthPt
        let restH: CGFloat = 20.0
        let restTravel = MacOSControls.switchThumbTravelPt
        let restX = trackRect.minX + inset + restTravel * CGFloat(p)
        let restRect = CGRect(x: restX, y: trackRect.minY + inset, width: restW, height: restH)

        // Apple macOS 27 `LiftLayer` glass lens geometry: 50x31pt cr=15.5, overflowing track (-3.5pt Y, -7..+11pt X)!
        let liftW: CGFloat = 50.0
        let liftH: CGFloat = 31.0
        let liftMinX = trackRect.minX - 7.0
        let liftMaxX = trackRect.minX + 11.0
        let liftX = liftMinX + (liftMaxX - liftMinX) * CGFloat(p)
        let liftRect = CGRect(x: liftX, y: trackRect.minY - 3.5, width: liftW, height: liftH)

        // Interpolate capsule frame smoothly between rest and lifted states + rubber-band overscroll & velocity stretch
        let l = CGFloat(lift)
        var curRect = CGRect(
            x: restRect.minX + (liftRect.minX - restRect.minX) * l + overscrollPt * l,
            y: restRect.minY + (liftRect.minY - restRect.minY) * l,
            width: restRect.width + (liftRect.width - restRect.width) * l,
            height: restRect.height + (liftRect.height - restRect.height) * l
        )
        let effStretch = (lift > 0.01 && !reduceMotion) ? stretch : SIMD2<Float>(1, 1)
        if abs(effStretch.x - 1.0) > 0.001 || abs(effStretch.y - 1.0) > 0.001 {
            let nw = curRect.width * CGFloat(effStretch.x)
            let nh = curRect.height * CGFloat(effStretch.y)
            curRect = CGRect(x: curRect.midX - nw * 0.5, y: curRect.midY - nh * 0.5, width: nw, height: nh)
        }
        let curR = Float(curRect.height * 0.5)

        // 1. Opaque white thumb fades OUT cleanly on `layer` as lift rises (recording its UI index range
        //    so Pass 1.75 excludes the fading thumb when capturing the clean switch track on Layer >= 3!).
        let isPostSceneLayer = isPostSceneControlLayer(layer)
        let thumbStartIdx = currentUIIndex(for: layer)
        let opaqueAlpha = 1.0 - lift
        if opaqueAlpha > 0.01 {
            addSoftShadow(
                curRect,
                radiusPt: curR,
                sigmaPt: m.isLight ? 2.6 : 2.2,
                offsetYPt: 1.0,
                color: SIMD4<Float>(0, 0, 0, (m.isLight ? 0.16 : 0.28) * opaqueAlpha),
                clipPt: clipPt,
                layer: layer
            )
            let thumbCol: SIMD4<Float>
            if !isWindowActive {
                let base = m.thumbFill
                thumbCol = SIMD4<Float>(base.x, base.y, base.z, isEnabled ? base.w : 0.92)
            } else {
                let offThumb = m.thumbFill
                let onThumb = m.thumbFillOn
                let mixed = onThumb * p + offThumb * (1.0 - p)
                thumbCol = SIMD4<Float>(mixed.x, mixed.y, mixed.z, isEnabled ? mixed.w : (m.isLight ? 0.92 : 0.78))
            }
            let thumbBorder = increaseContrast ? SIMD4<Float>(0, 0, 0, m.isLight ? 0.32 : 0.45) : .zero
            addRect(curRect, radiusPt: curR, fill: thumbCol, border: thumbBorder, borderWidthPt: increaseContrast ? 0.75 : 0, opacity: opaqueAlpha, continuous: true, clipPt: clipPt, layer: layer)
        }
        let thumbEndIdx = currentUIIndex(for: layer)

        // 2. Lifted clear refractive Liquid Glass `LiftLayer` lens fades IN!
        //    - Layer 0..2: fast Pass 0 `sceneTex` path (0 prepass overhead).
        //    - Layer >= 3 (popovers/toolbars/sheets): Pass 1.75 ROI capture (`addLiftLens`) refracting
        //      the clean track + On/Off symbols while excluding the fading opaque thumb!
        let targetGlassLayer = resolvedControlGlassLayer(baseLayer: layer, override: glassLayer)
        if lift > 0.01 {
            if isPostSceneLayer {
                let exclude = (resolvedLayer(targetGlassLayer) == resolvedLayer(layer) && thumbEndIdx > thumbStartIdx)
                    ? Array(thumbStartIdx..<thumbEndIdx)
                    : []
                addLiftLens(
                    curRect,
                    radiusPt: curR,
                    style: .controlKnob,
                    lift: lift,
                    excludeFromSnapshotIndices: exclude,
                    clipPt: clipPt,
                    layer: targetGlassLayer
                )
            } else {
                addSoftShadow(
                    curRect,
                    radiusPt: curR,
                    sigmaPt: 5.0,
                    offsetYPt: 5.5,
                    color: SIMD4<Float>(0, 0, 0, (m.isLight ? 0.06 : 0.16) * lift),
                    clipPt: clipPt,
                    layer: targetGlassLayer
                )
                addClearGlassLens(
                    curRect,
                    radiusPt: curR,
                    strength: 1.0,
                    opacity: lift,
                    style: .controlKnob,
                    clipPt: clipPt,
                    layer: targetGlassLayer
                )
            }
        }

        let fullRect = CGRect(x: origin.x, y: origin.y, width: trackRect.maxX - origin.x, height: switchH)
        if registerHit {
            self.registerHit(HitRegion(
                id: id,
                rectPt: fullRect,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: .toggle,
                label: label ?? id,
                value: isOn ? "1" : "0",
                isSelected: isOn,
                isFocused: isFocused,
                isEnabled: isEnabled,
                suppressDefaultFocusRing: true
            ))
        }
        return fullRect
    }

    /// Native macOS 27 Checkbox (16x16pt, 5.5pt continuous squircle, on/off/mixed states, crisp checkmark/dash).
    @discardableResult
    func macCheckbox(
        id: String,
        origin: CGPoint,
        label: String,
        state: MacCheckboxState,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        let boxRect = CGRect(x: origin.x, y: origin.y + 1.0, width: 16.0, height: 16.0)

        if isFocused && isEnabled && isWindowActive {
            addRect(boxRect.insetBy(dx: -3.0, dy: -3.0), radiusPt: 8.0, fill: .zero, border: m.focusRing, borderWidthPt: 3.0, continuous: true, clipPt: clipPt, layer: layer)
        }

        let isFilled = state != .off
        let boxFill: SIMD4<Float>
        if !isEnabled {
            boxFill = m.controlFillDisabled
        } else if isFilled {
            boxFill = !isWindowActive ? m.checkboxOnFill : (isPressed ? m.checkboxOnPressed : m.checkboxOnFill)
        } else {
            boxFill = isPressed ? m.trackOffPressed : m.trackOff
        }
        let boxBorder = increaseContrast ? m.highContrastBorder : ((!isFilled && !m.isLight) ? SIMD4<Float>(1, 1, 1, 0.24) : .zero)
        let boxBorderW: Float = increaseContrast ? m.highContrastBorderWidth : ((!isFilled && !m.isLight) ? 0.75 : 0.0)
        addRect(boxRect, radiusPt: 5.5, fill: boxFill, border: boxBorder, borderWidthPt: boxBorderW, continuous: true, clipPt: clipPt, layer: layer)

        let activeSymCol: SIMD4<Float> = (!isWindowActive && m.isLight) ? m.labelPrimary : m.foregroundColor(on: boxFill)
        if state == .on {
            let symCol = isEnabled ? activeSymCol : m.labelDisabled
            drawSymbol("checkmark", centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.midY + 0.25), pointSize: 10.0, role: .bold, color: symCol, clipPt: clipPt, layer: layer)
        } else if state == .mixed {
            let symCol = isEnabled ? activeSymCol : m.labelDisabled
            drawSymbol("minus", centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.midY), pointSize: 10.0, role: .bold, color: symCol, clipPt: clipPt, layer: layer)
        }

        let lblX = boxRect.maxX + 6.0
        let lblW = measureWidth(label, role: .regular, sizePt: 13.0)
        let cbTextY = centeredTextOriginY(centerYPt: boxRect.midY, role: .regular, sizePt: 13.0)
        drawText(label, xPt: Float(lblX), yPt: cbTextY, role: .regular, sizePt: 13.0, color: isEnabled ? m.labelPrimary : m.labelDisabled, clipPt: clipPt, layer: layer)

        let fullRect = CGRect(x: origin.x, y: origin.y, width: (lblX + lblW) - origin.x, height: 18.0)
        registerHit(HitRegion(
            id: id,
            rectPt: fullRect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .toggle,
            label: label,
            value: state == .on ? "1" : (state == .mixed ? "2" : "0"),
            isSelected: state == .on,
            isFocused: isFocused,
            isEnabled: isEnabled,
            suppressDefaultFocusRing: true
        ))
        return fullRect
    }

    /// Native macOS 27 Radio Button (16x16pt circle, 5x5pt white center dot on accent fill).
    @discardableResult
    func macRadioButton(
        id: String,
        origin: CGPoint,
        label: String,
        isSelected: Bool,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        groupID: String? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        let circleRect = CGRect(x: origin.x, y: origin.y + 1.0, width: 16.0, height: 16.0)

        if isFocused && isEnabled && isWindowActive {
            addRect(circleRect.insetBy(dx: -3.0, dy: -3.0), radiusPt: 11.0, fill: .zero, border: m.focusRing, borderWidthPt: 3.0, clipPt: clipPt, layer: layer)
        }

        let fill: SIMD4<Float>
        if !isEnabled {
            fill = m.controlFillDisabled
        } else if isSelected {
            fill = !isWindowActive ? m.checkboxOnFill : (isPressed ? m.checkboxOnPressed : m.checkboxOnFill)
        } else {
            fill = isPressed ? m.trackOffPressed : m.trackOff
        }
        let radBorder = increaseContrast ? m.highContrastBorder : ((!isSelected && !m.isLight) ? SIMD4<Float>(1, 1, 1, 0.24) : .zero)
        let radBorderW: Float = increaseContrast ? m.highContrastBorderWidth : ((!isSelected && !m.isLight) ? 0.75 : 0.0)
        addRect(circleRect, radiusPt: 8.0, fill: fill, border: radBorder, borderWidthPt: radBorderW, clipPt: clipPt, layer: layer)

        if isSelected {
            let dotRect = CGRect(x: circleRect.midX - 3.0, y: circleRect.midY - 3.0, width: 6.0, height: 6.0)
            let dotCol: SIMD4<Float>
            if !isEnabled {
                dotCol = m.labelDisabled
            } else if !isWindowActive && m.isLight {
                dotCol = m.labelPrimary
            } else {
                let fg = m.foregroundColor(on: fill)
                dotCol = SIMD4<Float>(fg.x, fg.y, fg.z, 1.0)
            }
            addRect(dotRect, radiusPt: 3.0, fill: dotCol, clipPt: clipPt, layer: layer)
        }

        let lblX = circleRect.maxX + 6.0
        let lblW = measureWidth(label, role: .regular, sizePt: 13.0)
        let radTextY = centeredTextOriginY(centerYPt: circleRect.midY, role: .regular, sizePt: 13.0)
        drawText(label, xPt: Float(lblX), yPt: radTextY, role: .regular, sizePt: 13.0, color: isEnabled ? m.labelPrimary : m.labelDisabled, clipPt: clipPt, layer: layer)

        let fullRect = CGRect(x: origin.x, y: origin.y, width: (lblX + lblW) - origin.x, height: 18.0)
        registerHit(HitRegion(
            id: id,
            rectPt: fullRect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .radioButton,
            label: label,
            value: isSelected ? "selected" : nil,
            groupID: groupID,
            isSelected: isSelected,
            isFocused: isFocused,
            isEnabled: isEnabled,
            suppressDefaultFocusRing: true
        ))
        return fullRect
    }

    /// Native macOS 27 Segmented Control (24pt height, 6pt continuous squircle, proportional label widths,
    /// 1x14pt dividers hidden adjacent to selected segment, instant AppKit mouseUp commit + mouseDown press highlight).
    @discardableResult
    func macSegmentedControl(
        idPrefix: String,
        rect: CGRect,
        segments: [String],
        selectedIndex: Int,
        pressedIndex: Int? = nil,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        idSeparator: String = "_",
        focusedID: String? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20,
        registerHit: Bool = true
    ) -> CGRect {
        guard !segments.isEmpty else { return rect }
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        let n = segments.count

        // Compute proportional macOS NSSegmentedControl widths (each segment = textWidth + symmetric padding)
        let rawWidths: [CGFloat] = segments.map { title in
            measureWidth(title, role: .medium, sizePt: 13.0) + 28.0
        }
        let naturalSum = rawWidths.reduce(0, +)
        let scaleF = rect.width > 10 ? (rect.width / max(1, naturalSum)) : 1.0
        let segWidths = rawWidths.map { $0 * scaleF }
        var segOffsets: [CGFloat] = []
        var curX = rect.minX
        for w in segWidths {
            // Mirrored in RTL like `NSSegmentedControl`, so Left/Right always rove toward the segment on that side.
            segOffsets.append(isRTL ? rect.minX + rect.maxX - curX - w : curX)
            curX += w
        }

        addRect(rect, radiusPt: 6.0, fill: isEnabled ? m.controlFill : m.controlFillDisabled, border: m.highContrastBorder, borderWidthPt: m.highContrastBorderWidth, continuous: true, clipPt: clipPt, layer: layer)

        // Subtle 1x14pt vertical dividers ONLY between two unselected segments (exact NSSegmentedControl rule!)
        for i in 1..<n {
            let touchesSelected = (i == selectedIndex || i - 1 == selectedIndex)
            if !touchesSelected {
                let divX = round(segOffsets[isRTL ? i - 1 : i])
                addRect(CGRect(x: divX, y: rect.minY + 5.0, width: 1.0, height: 14.0), radiusPt: 0.5, fill: m.divider, clipPt: clipPt, layer: layer)
            }
        }

        // Pressed highlight on unselected segment during mouseDown tracking
        if isEnabled, let pIdx = pressedIndex, pIdx >= 0 && pIdx < n && pIdx != selectedIndex {
            let pRect = CGRect(x: segOffsets[pIdx], y: rect.minY, width: segWidths[pIdx], height: rect.height)
            addRect(pRect, radiusPt: 6.0, fill: m.controlFillPressed, continuous: true, clipPt: clipPt, layer: layer)
        }

        // Selected segment capsule (macOS 27 switches instantaneously on mouseUp, brightens/darkens on press)
        let clampedSel = max(0, min(n - 1, selectedIndex))
        let selRect = CGRect(x: segOffsets[clampedSel], y: rect.minY, width: segWidths[clampedSel], height: rect.height)
        let isSelPressed = isEnabled && (pressedIndex == clampedSel)
        let selFill: SIMD4<Float>
        if !isEnabled {
            selFill = m.accentBlueDisabled
        } else if isWindowActive {
            selFill = isSelPressed ? m.accentBluePressed : m.accentBlue
        } else {
            selFill = m.inactiveSelectedFill
        }
        let selBorder = increaseContrast ? SIMD4<Float>(m.isLight ? 0 : 1, m.isLight ? 0 : 1, m.isLight ? 0 : 1, 0.55) : .zero
        addRect(selRect, radiusPt: 6.0, fill: selFill, border: selBorder, borderWidthPt: m.highContrastBorderWidth, continuous: true, clipPt: clipPt, layer: layer)

        for (i, title) in segments.enumerated() {
            let segRect = CGRect(x: segOffsets[i], y: rect.minY, width: segWidths[i], height: rect.height)
            let isSel = (i == clampedSel)
            let role: FontRole = (isSel && isWindowActive && isEnabled) ? .medium : .regular
            let col: SIMD4<Float>
            let selFg = m.foregroundColor(on: selFill)
            if !isEnabled {
                col = isSel ? SIMD4<Float>(selFg.x, selFg.y, selFg.z, 0.65) : m.labelDisabled
            } else {
                col = (isSel && isWindowActive) ? selFg : m.labelPrimary
            }
            drawLabel(
                title,
                in: CGRect(x: segRect.minX, y: segRect.minY - 8, width: segRect.width, height: segRect.height + 16),
                role: role,
                sizePt: 13.0,
                ink: .solid(col),
                alignment: .center,
                horizontalInsetPt: 3,
                clipPt: clipPt,
                layer: layer
            )

            if registerHit {
                let segID = "\(idPrefix)\(idSeparator)\(i)"
                let visSeg = clipPt.map { segRect.intersection($0) } ?? segRect
                if visSeg.width >= 4 && visSeg.height >= 4 {
                    self.registerHit(HitRegion(
                        id: segID,
                        rectPt: segRect,
                        clipRectPt: clipPt,
                        zOrder: zOrder,
                        role: .tab,
                        label: title,
                        groupID: idPrefix,
                        isSelected: isSel,
                        isFocused: focusedID == segID,
                        isEnabled: isEnabled,
                        focusGroupID: idPrefix
                    ))
                }
            }
        }
        return rect
    }

    /// Native macOS 27 Slider (6pt continuous track, 20x16pt capsule thumb at rest, morphing into Apple's
    /// 26x21pt cr=10.5 Liquid Glass `LiftLayer` lens while dragging, with optional 2x2pt discrete tick dots).
    /// Returns the drawn 6pt track rect, not the larger registered hit region; pass it to `SliderBehavior`.
    @discardableResult
    func macSlider(
        id: String,
        rect: CGRect,
        value: Float, // 0..1
        knobWidthPt: CGFloat = SliderBehavior.defaultKnobWidthPt,
        label: String = "Slider",
        tickCount: Int = 0,
        isDragging: Bool = false,
        liftProgress: Float = -1, // < 0 defaults to isDragging ? 1 : 0
        overscrollPt: CGFloat = 0,
        stretch: SIMD2<Float> = SIMD2<Float>(1, 1),
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        glassLayer: RenderLayer? = nil,
        zOrder: Int = 20,
        registerHit: Bool = true
    ) -> CGRect {
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        let v = value.isFinite ? max(0, min(1, value)) : 0
        let geometry = SliderGeometry(trackRect: rect, knobWidthPt: knobWidthPt)
        let thumbW = geometry.knobWidthPt
        let thumbH: CGFloat = 16.0
        let trackH: CGFloat = 6.0
        let trackY = rect.minY + (thumbH - trackH) * 0.5
        let trackRect = CGRect(x: rect.minX, y: trackY, width: rect.width, height: trackH)

        // Full unfilled 6pt continuous track
        addRect(trackRect, radiusPt: 3.0, fill: isEnabled ? m.trackOff : m.controlFillDisabled, border: m.highContrastBorder, borderWidthPt: increaseContrast ? 0.75 : 0, continuous: true, clipPt: clipPt, layer: layer)

        // Accent filled left track up to thumb center
        let thumbX = geometry.knobMinX(normalized: v)
        let fillW = max(trackH, geometry.knobCenterX(normalized: v) - rect.minX)
        let fillCol = !isEnabled ? m.accentBlueDisabled : (isWindowActive ? (isDragging ? m.accentBluePressed : m.accentBlue) : m.accentBlue)
        addRect(CGRect(x: rect.minX, y: trackY, width: min(rect.width, fillW), height: trackH), radiusPt: 3.0, fill: fillCol, continuous: true, clipPt: clipPt, layer: layer)

        // Optional discrete macOS 27 2x2pt tick dots directly beneath the 6pt track
        if tickCount >= 2 {
            let tickA: Float = (increaseContrast ? 0.65 : (m.isLight ? 0.25 : 0.42)) * (isEnabled ? 1.0 : 0.5)
            let tickCol = m.isLight ? SIMD4<Float>(0, 0, 0, tickA) : SIMD4<Float>(1, 1, 1, tickA)
            let tickY = trackRect.maxY + 3.0
            for i in 0..<tickCount {
                let tx = geometry.knobCenterX(normalized: Float(i) / Float(tickCount - 1))
                addRect(CGRect(x: tx - 1.0, y: tickY, width: 2.0, height: 2.0), radiusPt: 1.0, fill: tickCol, clipPt: clipPt, layer: layer)
            }
        }

        // Rest 20x16pt capsule thumb vs exact live macOS 27.0.1 lifted 25x20pt cr=10.0 Liquid Glass `LiftLayer` lens!
        let restThumb = CGRect(x: thumbX, y: rect.minY, width: thumbW, height: thumbH)
        let liftThumb = restThumb.insetBy(dx: -2.5, dy: -2.0) // exact 25x20pt (f=-2.5,-2.0,25,20) probed from live AppKit NSSlider!
        let rawLift = liftProgress >= 0 ? liftProgress : (isDragging ? 1.0 : 0.0)
        let lift = (isEnabled && !suppressesGlassLiftLens && !reduceTransparency) ? max(0, min(1, rawLift)) : 0
        let l = CGFloat(lift)
        var curThumb = CGRect(
            x: restThumb.minX + (liftThumb.minX - restThumb.minX) * l + overscrollPt * l,
            y: restThumb.minY + (liftThumb.minY - restThumb.minY) * l,
            width: restThumb.width + (liftThumb.width - restThumb.width) * l,
            height: restThumb.height + (liftThumb.height - restThumb.height) * l
        )
        let effStretch = (lift > 0.01 && !reduceMotion) ? stretch : SIMD2<Float>(1, 1)
        if abs(effStretch.x - 1.0) > 0.001 || abs(effStretch.y - 1.0) > 0.001 {
            let nw = curThumb.width * CGFloat(effStretch.x)
            let nh = curThumb.height * CGFloat(effStretch.y)
            curThumb = CGRect(x: curThumb.midX - nw * 0.5, y: curThumb.midY - nh * 0.5, width: nw, height: nh)
        }
        let curR = Float(min(curThumb.width, curThumb.height) * 0.5)

        if isFocused && isEnabled && isWindowActive {
            addRect(curThumb.insetBy(dx: -3.0, dy: -3.0), radiusPt: curR + 3.0, fill: .zero, border: m.focusRing, borderWidthPt: 3.0, continuous: true, clipPt: clipPt, layer: layer)
        }

        // Opaque white thumb fades OUT cleanly on `layer` as lift rises (excluded from Pass 1.75 snapshot on Layer >= 3).
        let isPostSceneLayer = isPostSceneControlLayer(layer)
        let thumbStartIdx = currentUIIndex(for: layer)
        let opaqueAlpha = 1.0 - lift
        if opaqueAlpha > 0.01 {
            addSoftShadow(
                curThumb,
                radiusPt: curR,
                sigmaPt: m.isLight ? 3.0 : 2.6,
                offsetYPt: 1.25,
                color: SIMD4<Float>(0, 0, 0, (m.isLight ? 0.20 : 0.34) * opaqueAlpha),
                clipPt: clipPt,
                layer: layer
            )
            let baseThumb = m.thumbFill
            let thumbFill = SIMD4<Float>(baseThumb.x, baseThumb.y, baseThumb.z, isEnabled ? baseThumb.w : (m.isLight ? 0.92 : 0.72))
            let thumbBorder = increaseContrast ? SIMD4<Float>(0, 0, 0, m.isLight ? 0.36 : 0.48) : .zero
            addRect(curThumb, radiusPt: curR, fill: thumbFill, border: thumbBorder, borderWidthPt: increaseContrast ? 0.85 : 0, opacity: opaqueAlpha, continuous: true, clipPt: clipPt, layer: layer)
        }
        let thumbEndIdx = currentUIIndex(for: layer)

        // Lifted 25x20pt clear refractive Liquid Glass slider lens fades IN!
        let targetGlassLayer = resolvedControlGlassLayer(baseLayer: layer, override: glassLayer)
        if lift > 0.01 {
            if isPostSceneLayer {
                let exclude = (resolvedLayer(targetGlassLayer) == resolvedLayer(layer) && thumbEndIdx > thumbStartIdx)
                    ? Array(thumbStartIdx..<thumbEndIdx)
                    : []
                addLiftLens(
                    curThumb,
                    radiusPt: curR,
                    style: .sliderKnob,
                    lift: lift,
                    excludeFromSnapshotIndices: exclude,
                    clipPt: clipPt,
                    layer: targetGlassLayer
                )
            } else {
                addSoftShadow(
                    curThumb,
                    radiusPt: curR,
                    sigmaPt: 4.8,
                    offsetYPt: 5.5,
                    color: SIMD4<Float>(0, 0, 0, (m.isLight ? 0.06 : 0.16) * lift),
                    clipPt: clipPt,
                    layer: targetGlassLayer
                )
                addClearGlassLens(
                    curThumb,
                    radiusPt: curR,
                    strength: 1.0,
                    opacity: lift,
                    style: .sliderKnob,
                    clipPt: clipPt,
                    layer: targetGlassLayer
                )
            }
        }

        if registerHit {
            let hitRect = CGRect(x: rect.minX - 4, y: rect.minY - 4, width: rect.width + 8, height: thumbH + (tickCount >= 2 ? 12 : 8))
            self.registerHit(HitRegion(
                id: id,
                rectPt: hitRect,
                clipRectPt: clipPt,
                zOrder: zOrder,
                role: .slider,
                label: label,
                value: String(format: "%.0f%%", v * 100),
                isFocused: isFocused,
                isEnabled: isEnabled,
                suppressDefaultFocusRing: true,
                numericValue: Double(v),
                numericRange: 0.0...1.0
            ))
        }
        return trackRect
    }

    /// Native macOS 27 Pop-Up Button (24pt height, 6pt continuous squircle, left label + monochrome chevron).
    @discardableResult
    func macPopUpButton(
        id: String,
        rect: CGRect,
        selectedTitle: String,
        isOpen: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        if isFocused && isEnabled && isWindowActive {
            addRect(rect.insetBy(dx: -3.0, dy: -3.0), radiusPt: 9.0, fill: .zero, border: m.focusRing, borderWidthPt: 3.0, continuous: true, clipPt: clipPt, layer: layer)
        }
        let fill: SIMD4<Float>
        if !isEnabled {
            fill = m.controlFillDisabled
        } else {
            fill = isOpen ? m.popUpFillOpen : m.popUpFill
        }
        let rim = m.popUpBorder
        let rimW: Float = increaseContrast ? m.highContrastBorderWidth : 0.65
        let ink = isEnabled ? m.labelPrimary : m.labelDisabled
        addRect(rect, radiusPt: 6.0, fill: fill, border: rim, borderWidthPt: rimW, continuous: true, clipPt: clipPt, layer: layer)
        let popTextY = centeredTextOriginY(centerYPt: rect.midY, role: .regular, sizePt: 13.0)
        drawText(selectedTitle, xPt: Float(rect.minX + 12.0), yPt: popTextY, role: .regular, sizePt: 13.0, color: ink, maxWidthPt: max(20, rect.width - 34), clipPt: clipPt, layer: layer)
        drawSymbol("chevron.up.chevron.down", centerXPt: Float(rect.maxX - 13.5), centerYPt: Float(rect.midY), pointSize: 10.0, role: .semibold, color: ink, clipPt: clipPt, layer: layer)
        registerHit(HitRegion(
            id: id,
            rectPt: rect,
            clipRectPt: clipPt,
            zOrder: zOrder,
            role: .popUpButton,
            label: "Pop-Up \(selectedTitle)",
            value: selectedTitle,
            isFocused: isFocused,
            isEnabled: isEnabled,
            suppressDefaultFocusRing: true,
            isExpanded: isOpen
        ))
        return rect
    }

    /// Native macOS 27 Stepper (20x24pt vertical continuous pill with 14x1pt center divider & independent top/bottom halves).
    @discardableResult
    func macStepper(
        idPrefix: String,
        origin: CGPoint,
        label: String,
        pressedHalf: Int? = nil, // 1 = up, -1 = down
        isEnabled: Bool = true,
        isWindowActive: Bool = true,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        let ink = isEnabled ? m.labelPrimary : m.labelDisabled
        let lblW = measureWidth(label, role: .regular, sizePt: 13.0)
        let stepTextY = centeredTextOriginY(centerYPt: origin.y + 12.0, role: .regular, sizePt: 13.0)
        drawText(label, xPt: Float(origin.x), yPt: stepTextY, role: .regular, sizePt: 13.0, color: ink, clipPt: clipPt, layer: layer)

        let boxRect = CGRect(x: origin.x + lblW + 8.0, y: origin.y, width: 20.0, height: 24.0)
        // Exact macOS 27 vertical pill geometry (cr = 10pt continuous!)
        addRect(boxRect, radiusPt: 10.0, fill: isEnabled ? m.controlFill : m.controlFillDisabled, border: m.highContrastBorder, borderWidthPt: m.highContrastBorderWidth, continuous: true, clipPt: clipPt, layer: layer)

        let topHalf = CGRect(x: boxRect.minX, y: boxRect.minY, width: boxRect.width, height: 12.0)
        let botHalf = CGRect(x: boxRect.minX, y: boxRect.minY + 12.0, width: boxRect.width, height: 12.0)
        if isEnabled && pressedHalf == 1 {
            addRect(boxRect, radiusPt: 10.0, fill: m.controlFillPressed, border: m.highContrastBorder, borderWidthPt: m.highContrastBorderWidth, continuous: true, clipPt: topHalf.intersection(clipPt ?? topHalf), layer: layer)
        } else if isEnabled && pressedHalf == -1 {
            addRect(boxRect, radiusPt: 10.0, fill: m.controlFillPressed, border: m.highContrastBorder, borderWidthPt: m.highContrastBorderWidth, continuous: true, clipPt: botHalf.intersection(clipPt ?? botHalf), layer: layer)
        }

        // Exact 14x1pt horizontal center divider from macOS 27 NSStepper layer tree
        addRect(CGRect(x: boxRect.minX + 3.0, y: boxRect.minY + 11.5, width: 14.0, height: 1.0), radiusPt: 0.5, fill: m.divider, clipPt: clipPt, layer: layer)

        drawSymbol("chevron.up", centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.minY + 6.0), pointSize: 9.5, role: .semibold, color: ink, clipPt: clipPt, layer: layer)
        drawSymbol("chevron.down", centerXPt: Float(boxRect.midX), centerYPt: Float(boxRect.maxY - 6.0), pointSize: 9.5, role: .semibold, color: ink, clipPt: clipPt, layer: layer)

        registerHit(HitRegion(id: "\(idPrefix)_inc", rectPt: topHalf, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: "Increment \(label)", isEnabled: isEnabled))
        registerHit(HitRegion(id: "\(idPrefix)_dec", rectPt: botHalf, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: "Decrement \(label)", isEnabled: isEnabled))
        return CGRect(x: origin.x, y: origin.y, width: boxRect.maxX - origin.x, height: 24.0)
    }

    /// Native macOS 27 Linear Determinate Progress Bar (8pt height, 4pt radius, subtle 0.5pt border).
    func macProgressBar(
        rect: CGRect,
        progress: Float,
        isWindowActive: Bool = true,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        let m = MacOSControlMetrics.resolved(for: self, isWindowActive: isWindowActive, surfaces: surfaces)
        let p = max(0, min(1, progress))
        let h: CGFloat = 8.0
        let barRect = CGRect(x: rect.minX, y: rect.midY - h * 0.5, width: rect.width, height: h)
        let trackBorder = increaseContrast ? m.highContrastBorder : m.fieldBorder
        let trackFill = (!isWindowActive && m.isLight && m.palette == nil && m.surfaces?.trackOff == nil)
            ? SIMD4<Float>(230.0 / 255.0, 230.0 / 255.0, 232.0 / 255.0, 1.0)
            : m.trackOff
        addRect(barRect, radiusPt: 4.0, fill: trackFill, border: trackBorder, borderWidthPt: increaseContrast ? 1.0 : 0.5, clipPt: clipPt, layer: layer)
        if p > 0.005 {
            let fillW = max(h, barRect.width * CGFloat(p))
            addRect(CGRect(x: barRect.minX, y: barRect.minY, width: min(barRect.width, fillW), height: h), radiusPt: 4.0, fill: m.progressFill, clipPt: clipPt, layer: layer)
        }
    }
}

/// Stateless and ID-keyed immediate-mode macOS 27 native control entry points.
///
/// All methods delegate directly to the calibrated `RenderContext.mac*` primitives (single source of truth),
/// automatically picking up `ctx.isWindowKey`, `ctx.increaseContrast`, `ctx.reduceMotion`, and popover-safe
/// `LiftLayer` glass layering so immediate-mode apps never need to duplicate control chrome or `addClearGlassLens`.
public enum MacOSControls {
    /// Native macOS 27 switch track (54×24pt) with a 32pt rest thumb inset 2pt.
    public static let switchTrackSizePt = CGSize(width: 54, height: 24)
    static let switchThumbWidthPt: CGFloat = 32
    static let switchThumbInsetPt: CGFloat = 2
    /// Distance the switch thumb slides between off and on; pass to `ToggleBehavior.handlePointerDrag(to:travelPt:)`.
    public static let switchThumbTravelPt = switchTrackSizePt.width - switchThumbInsetPt * 2 - switchThumbWidthPt


    /// Stateless immediate-mode macOS 27 push button.
    @discardableResult
    public static func drawPushButton(
        into ctx: RenderContext,
        id: String,
        rectPt: CGRect,
        title: String,
        symbol: String? = nil,
        style: MacPushButtonStyle = .bordered,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        ctx.macPushButton(
            id: id,
            rect: rectPt,
            title: title,
            symbol: symbol,
            style: style,
            isPressed: isPressed,
            isFocused: isFocused,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            zOrder: zOrder
        )
    }

    /// Stateless immediate-mode macOS 27 toggle switch positioned by `origin` (optionally with leading `label`).
    /// Pass `ToggleBehavior.dragProgress` as `dragProgress` while dragging; it overrides `progress` and pins the `state` spring.
    /// Never changes the toggle's value or press state; `state` receives only thumb and lens spring targets.
    @discardableResult
    public static func drawSwitch(
        into ctx: RenderContext,
        id: String,
        origin: CGPoint,
        label: String? = nil,
        isOn: Bool,
        progress: Float? = nil,
        dragProgress: Float? = nil,
        liftProgress: Float = 0,
        overscrollPt: CGFloat = 0,
        velocityPtPerSec: Float = 0,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        differentiateWithoutColor: Bool = false,
        state: ControlStateStore? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        glassLayer: RenderLayer? = nil,
        zOrder: Int = 20,
        registerHit: Bool = true
    ) -> CGRect {
        let effectivePressed = isPressed || dragProgress != nil || (ctx.pressedElementID == id)
        let resolvedProgress: Float = if dragProgress == nil, let progress {
            progress
        } else {
            state?.resolveSwitchProgress(id: id, isOn: isOn, dragProgress: dragProgress, reduceMotion: ctx.reduceMotion)
                ?? dragProgress ?? (isOn ? 1.0 : 0.0)
        }
        let resolvedLift: Float = if let state {
            state.resolveLift(id: id, isLifted: effectivePressed && isEnabled, reduceMotion: ctx.reduceMotion)
        } else {
            max(liftProgress, (effectivePressed && isEnabled) ? 1.0 : 0.0)
        }
        let resolvedStretch: SIMD2<Float> = state?.resolveVelocityStretch(
            id: id,
            velocityPtPerSec: velocityPtPerSec,
            isActive: dragProgress != nil,
            reduceMotion: ctx.reduceMotion
        ) ?? SIMD2<Float>(1, 1)
        return ctx.macSwitch(
            id: id,
            origin: origin,
            label: label,
            progress: resolvedProgress,
            liftProgress: resolvedLift,
            overscrollPt: overscrollPt,
            stretch: resolvedStretch,
            isOn: isOn,
            isPressed: effectivePressed,
            isFocused: isFocused,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            differentiateWithoutColor: differentiateWithoutColor,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            glassLayer: glassLayer,
            zOrder: zOrder,
            registerHit: registerHit
        )
    }

    /// Stateless immediate-mode macOS 27 toggle switch centered vertically inside `rectPt` (track right-aligned if wider than 54pt).
    @discardableResult
    public static func drawSwitch(
        into ctx: RenderContext,
        id: String,
        rectPt: CGRect,
        isOn: Bool,
        progress: Float? = nil,
        dragProgress: Float? = nil,
        liftProgress: Float = 0,
        overscrollPt: CGFloat = 0,
        velocityPtPerSec: Float = 0,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        differentiateWithoutColor: Bool = false,
        state: ControlStateStore? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        glassLayer: RenderLayer? = nil,
        zOrder: Int = 20,
        registerHit: Bool = true
    ) -> CGRect {
        let effectivePressed = isPressed || dragProgress != nil || (ctx.pressedElementID == id)
        let resolvedProgress: Float = if dragProgress == nil, let progress {
            progress
        } else {
            state?.resolveSwitchProgress(id: id, isOn: isOn, dragProgress: dragProgress, reduceMotion: ctx.reduceMotion)
                ?? dragProgress ?? (isOn ? 1.0 : 0.0)
        }
        let resolvedLift: Float = if let state {
            state.resolveLift(id: id, isLifted: effectivePressed && isEnabled, reduceMotion: ctx.reduceMotion)
        } else {
            max(liftProgress, (effectivePressed && isEnabled) ? 1.0 : 0.0)
        }
        let resolvedStretch: SIMD2<Float> = state?.resolveVelocityStretch(
            id: id,
            velocityPtPerSec: velocityPtPerSec,
            isActive: dragProgress != nil,
            reduceMotion: ctx.reduceMotion
        ) ?? SIMD2<Float>(1, 1)
        let switchOrigin = CGPoint(
            x: rectPt.width > 54.0 ? (rectPt.maxX - 54.0) : rectPt.minX,
            y: round(rectPt.midY - 12.0)
        )
        return ctx.macSwitch(
            id: id,
            origin: switchOrigin,
            label: nil,
            progress: resolvedProgress,
            liftProgress: resolvedLift,
            overscrollPt: overscrollPt,
            stretch: resolvedStretch,
            isOn: isOn,
            isPressed: effectivePressed,
            isFocused: isFocused,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            differentiateWithoutColor: differentiateWithoutColor,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            glassLayer: glassLayer,
            zOrder: zOrder,
            registerHit: registerHit
        )
    }

    /// Stateless immediate-mode macOS 27 checkbox.
    @discardableResult
    public static func drawCheckbox(
        into ctx: RenderContext,
        id: String,
        origin: CGPoint,
        label: String,
        state: MacCheckboxState,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        ctx.macCheckbox(
            id: id,
            origin: origin,
            label: label,
            state: state,
            isPressed: isPressed,
            isFocused: isFocused,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            zOrder: zOrder
        )
    }

    /// Stateless immediate-mode macOS 27 radio button.
    @discardableResult
    public static func drawRadioButton(
        into ctx: RenderContext,
        id: String,
        origin: CGPoint,
        label: String,
        isSelected: Bool,
        isPressed: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        groupID: String? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        ctx.macRadioButton(
            id: id,
            origin: origin,
            label: label,
            isSelected: isSelected,
            isPressed: isPressed,
            isFocused: isFocused,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            groupID: groupID,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            zOrder: zOrder
        )
    }

    /// Stateless immediate-mode macOS 27 segmented control.
    @discardableResult
    public static func drawSegmentedControl(
        into ctx: RenderContext,
        idPrefix: String,
        rectPt: CGRect,
        segments: [String],
        selectedIndex: Int,
        pressedIndex: Int? = nil,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        idSeparator: String = "_",
        focusedID: String? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20,
        registerHit: Bool = true
    ) -> CGRect {
        ctx.macSegmentedControl(
            idPrefix: idPrefix,
            rect: rectPt,
            segments: segments,
            selectedIndex: selectedIndex,
            pressedIndex: pressedIndex,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            idSeparator: idSeparator,
            focusedID: focusedID,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            zOrder: zOrder,
            registerHit: registerHit
        )
    }

    /// Immediate-mode macOS 27 slider. Never changes the slider's value or drag state; an optional `state` store
    /// receives only the `LiftLayer` lens target (`isDragging`), which its `step(dt:)` then animates.
    ///
    /// Returns the drawn 6pt track rect: store it and pass it to `SliderBehavior.handlePointerDown/Drag(trackRect:)`.
    /// The registered hit region is larger, so hit-test with the behavior's `hitPadding*` rather than insetting this rect.
    @discardableResult
    public static func drawSlider(
        into ctx: RenderContext,
        id: String,
        rectPt: CGRect,
        value: Float,
        knobWidthPt: CGFloat = SliderBehavior.defaultKnobWidthPt,
        label: String = "Slider",
        tickCount: Int = 0,
        isDragging: Bool = false,
        liftProgress: Float = -1,
        overscrollPt: CGFloat = 0,
        velocityPtPerSec: Float = 0,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        state: ControlStateStore? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        glassLayer: RenderLayer? = nil,
        zOrder: Int = 20,
        registerHit: Bool = true
    ) -> CGRect {
        let effectiveDragging = isDragging || (ctx.pressedElementID == id)
        let resolvedLift: Float
        if liftProgress >= 0 {
            resolvedLift = liftProgress
        } else if let state {
            resolvedLift = state.resolveLift(id: id, isLifted: effectiveDragging && isEnabled, reduceMotion: ctx.reduceMotion)
        } else {
            resolvedLift = effectiveDragging ? 1.0 : 0.0
        }
        let resolvedStretch: SIMD2<Float> = state?.resolveVelocityStretch(
            id: id,
            velocityPtPerSec: velocityPtPerSec,
            isActive: effectiveDragging,
            reduceMotion: ctx.reduceMotion
        ) ?? SIMD2<Float>(1, 1)
        return ctx.macSlider(
            id: id,
            rect: rectPt,
            value: value,
            knobWidthPt: knobWidthPt,
            label: label,
            tickCount: tickCount,
            isDragging: effectiveDragging,
            liftProgress: resolvedLift,
            overscrollPt: overscrollPt,
            stretch: resolvedStretch,
            isFocused: isFocused,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            glassLayer: glassLayer,
            zOrder: zOrder,
            registerHit: registerHit
        )
    }

    /// Stateless immediate-mode macOS 27 pop-up button.
    @discardableResult
    public static func drawPopUpButton(
        into ctx: RenderContext,
        id: String,
        rectPt: CGRect,
        selectedTitle: String,
        isOpen: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        ctx.macPopUpButton(
            id: id,
            rect: rectPt,
            selectedTitle: selectedTitle,
            isOpen: isOpen,
            isFocused: isFocused,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            zOrder: zOrder
        )
    }

    /// Stateless immediate-mode macOS 27 stepper.
    @discardableResult
    public static func drawStepper(
        into ctx: RenderContext,
        idPrefix: String,
        origin: CGPoint,
        label: String,
        pressedHalf: Int? = nil,
        isEnabled: Bool = true,
        isWindowActive: Bool? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome,
        zOrder: Int = 20
    ) -> CGRect {
        ctx.macStepper(
            idPrefix: idPrefix,
            origin: origin,
            label: label,
            pressedHalf: pressedHalf,
            isEnabled: isEnabled,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer,
            zOrder: zOrder
        )
    }

    /// Stateless immediate-mode macOS 27 determinate progress bar.
    public static func drawProgressBar(
        into ctx: RenderContext,
        rectPt: CGRect,
        progress: Float,
        isWindowActive: Bool? = nil,
        surfaces: ControlSurfaceTokens? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        ctx.macProgressBar(
            rect: rectPt,
            progress: progress,
            isWindowActive: isWindowActive ?? ctx.isWindowKey,
            surfaces: surfaces,
            clipPt: clipPt,
            layer: layer
        )
    }

    /// Stateless immediate-mode macOS 27 indeterminate 8-spoke spinner.
    public static func drawSpinner(
        into ctx: RenderContext,
        rectPt: CGRect,
        phaseSeconds: Float,
        color: SIMD4<Float>? = nil,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        ctx.addMacSpinner(rectPt, phaseSeconds: phaseSeconds, color: color, opacity: opacity, clipPt: clipPt, layer: layer)
    }
}
