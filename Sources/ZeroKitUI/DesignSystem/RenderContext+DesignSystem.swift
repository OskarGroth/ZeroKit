import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitCore
import simd

// MARK: - Design System Extension Storage (Zero Coupling in ZeroKitCore)

private enum DesignThemeStorageKey {}
private enum DesignBeginHookInstalledKey {}
private enum DesignFrameStateStorageKey {}

private final class DesignFrameState {
    var frameGeneration: UInt64
    var paletteOverride: ColorPalette? = nil
    var textSelectionStyleOverride: ((ColorPalette, Bool, Bool) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool))? = nil
    var drawsDefaultFocusRing: Bool = false
    var focusRingColor: SIMD4<Float>? = nil
    var defaultFocusRingLayer: RenderLayer = .overlay
    var focusHookRegistered: Bool = false
    var focusRingsEmitted: Bool = false

    init(frameGeneration: UInt64) {
        self.frameGeneration = frameGeneration
    }
}

public extension RenderContext {
    private var designFrameState: DesignFrameState {
        if let existing = extensionStorage[ObjectIdentifier(DesignFrameStateStorageKey.self)] as? DesignFrameState,
           existing.frameGeneration == frameGeneration {
            return existing
        }
        let fresh = DesignFrameState(frameGeneration: frameGeneration)
        extensionStorage[ObjectIdentifier(DesignFrameStateStorageKey.self)] = fresh
        return fresh
    }

    private func applySystemAccentIfNeeded(to base: ColorPalette) -> ColorPalette {
        guard followSystemAccent, let sysAcc = systemAccentColor else { return base }
        var out = base
        let finalAccent: SIMD4<Float>
        if isWindowKey {
            finalAccent = sysAcc
        } else {
            let luma = 0.2126 * sysAcc.x + 0.7152 * sysAcc.y + 0.0722 * sysAcc.z
            let g = max(0.32, min(0.62, luma))
            finalAccent = SIMD4<Float>(g, g, g + 0.02, sysAcc.w)
        }
        out.accent = finalAccent
        out.accentSoft = SIMD4<Float>(finalAccent.x, finalAccent.y, finalAccent.z, base.accentSoft.w)
        return out
    }

    private func syncBackdropForResolvedPalette(_ pal: ColorPalette, updateBackdropAndClear: Bool) {
        syncResolvedSurfacePolarity(pal.isLight)
        if updateBackdropAndClear {
            backdrop.baseColor = pal.canvasBg
            if designFrameState.paletteOverride == nil, theme.accentOverride != nil {
                let acc = pal.accent
                let bg = pal.canvasBg
                if pal.isLight {
                    backdrop.accentA = SIMD4<Float>(
                        bg.x * 0.74 + acc.x * 0.26,
                        bg.y * 0.74 + acc.y * 0.26,
                        bg.z * 0.74 + acc.z * 0.26,
                        1.0
                    )
                    backdrop.accentB = SIMD4<Float>(
                        bg.x * 0.86 + acc.x * 0.14,
                        bg.y * 0.86 + acc.y * 0.14,
                        bg.z * 0.86 + acc.z * 0.14,
                        1.0
                    )
                } else {
                    backdrop.accentA = SIMD4<Float>(
                        bg.x * 0.62 + acc.x * 0.38,
                        bg.y * 0.62 + acc.y * 0.38,
                        bg.z * 0.62 + acc.z * 0.38,
                        1.0
                    )
                    backdrop.accentB = SIMD4<Float>(
                        bg.x * 0.80 + acc.x * 0.20,
                        bg.y * 0.80 + acc.y * 0.20,
                        bg.z * 0.80 + acc.z * 0.20,
                        1.0
                    )
                }
            }
            clearColor = pal.canvasBg
        }
    }

    /// Active composable design token theme (defaults to `.apple` — macOS 26 / iOS 26 calibrated Liquid Glass).
    /// Setting `ctx.theme` inside `buildScene(...)` refreshes `isLightMode`, `backdrop.baseColor`, and `clearColor`
    /// immediately for the active frame.
    var theme: Theme {
        get { (extensionStorage[ObjectIdentifier(DesignThemeStorageKey.self)] as? Theme) ?? .apple }
        set {
            let prev = self.theme
            extensionStorage[ObjectIdentifier(DesignThemeStorageKey.self)] = newValue
            if extensionStorage[ObjectIdentifier(DesignBeginHookInstalledKey.self)] == nil {
                extensionStorage[ObjectIdentifier(DesignBeginHookInstalledKey.self)] = true
                registerBeginFrameHook { ctx in
                    ctx.syncBackdropForResolvedPalette(ctx.palette, updateBackdropAndClear: true)
                }
            }
            if newValue != prev {
                syncBackdropForResolvedPalette(self.palette, updateBackdropAndClear: true)
            }
        }
    }

    /// Optional per-frame palette override (cleared automatically on `beginFrame`).
    var paletteOverride: ColorPalette? {
        get { designFrameState.paletteOverride }
        set {
            designFrameState.paletteOverride = newValue
            syncResolvedSurfacePolarity(self.palette.isLight)
        }
    }

    /// Optional per-frame text selection style resolver (cleared automatically on `beginFrame`).
    var textSelectionStyleOverride: ((ColorPalette, Bool, Bool) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool))? {
        get { designFrameState.textSelectionStyleOverride }
        set { designFrameState.textSelectionStyleOverride = newValue }
    }

    /// Resolved semantic color palette honoring active `theme`, `paletteOverride`, `hostIsLightMode`,
    /// `reduceTransparency`, `increaseContrast`, `followSystemAccent`, and `isWindowKey`.
    var palette: ColorPalette {
        if let override = designFrameState.paletteOverride {
            return override
        }
        let t = self.theme
        let base = t.resolvePalette(
            isLight: hostIsLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        return t.respectsSystemAccent ? applySystemAccentIfNeeded(to: base) : base
    }

    /// Live semantic system accent color (respects macOS/iOS System Accent, Key Window state, and active `Theme`).
    @inline(__always)
    var accentColor: SIMD4<Float> { palette.accent }

    /// Live semantic primary text color (respects Dark/Light mode, Increase Contrast, and active `Theme`).
    @inline(__always)
    var primaryTextColor: SIMD4<Float> { palette.textPrimary }

    /// Live semantic secondary text color.
    @inline(__always)
    var secondaryTextColor: SIMD4<Float> { palette.textSecondary }

    /// Live semantic muted/tertiary text color.
    @inline(__always)
    var mutedTextColor: SIMD4<Float> { palette.textMuted }

    /// Scales `basePt` corner radius by `theme.radiusScale` (for consistent shadcn-style radius theming).
    @inline(__always)
    func themeRadius(_ basePt: Float) -> Float {
        theme.radius(basePt)
    }

    /// Scales a nominal Liquid Glass strength by `theme.glassStrength`, clamped to `[0, 2]`.
    @inline(__always)
    func themeGlassStrength(_ base: Float = 1.0) -> Float {
        guard base.isFinite, base > 0 else { return 0 }
        return max(0, min(2.0, base * theme.glassStrength))
    }

    /// Temporarily applies `temporaryTheme` for enclosed draw calls (e.g., live theme swatch previews)
    /// without permanently altering the frame's `theme`, `backdrop`, or `clearColor`.
    func withTheme(_ temporaryTheme: Theme, _ body: () -> Void) {
        let prevTheme = self.theme
        let prevLight = self.isLightMode
        let prevBackdrop = self.backdrop
        let prevClear = self.clearColor
        self.theme = temporaryTheme
        self.backdrop = prevBackdrop
        self.clearColor = prevClear
        defer {
            extensionStorage[ObjectIdentifier(DesignThemeStorageKey.self)] = prevTheme
            syncResolvedSurfacePolarity(prevLight)
            self.backdrop = prevBackdrop
            self.clearColor = prevClear
        }
        body()
    }

    /// Resolves an atomic foreground `Ink` (color + vibrancy paired inseparably) for `role` over `surface`.
    /// Automatically honors `palette.isLight`, `adaptiveGlassIsLight`, `reduceTransparency`, and `increaseContrast`.
    @inline(__always)
    func ink(_ role: InkRole = .primary, on surface: InkSurface = .palette) -> Ink {
        let pal = self.palette
        switch surface {
        case .palette:
            switch role {
            case .primary: return .solid(pal.textPrimary)
            case .secondary: return .solid(pal.textSecondary)
            case .muted: return .solid(pal.textMuted)
            case .accent: return .solid(pal.accent)
            case .good: return .solid(pal.good)
            case .warn: return .solid(pal.warn)
            case .danger: return .solid(pal.danger)
            }
        case .glass:
            if reduceTransparency {
                return ink(role, on: .palette)
            }
            switch role {
            case .primary: return .glassPrimary(isLight: pal.isLight)
            case .secondary, .muted: return .glassSecondary(isLight: pal.isLight)
            case .accent: return .solid(pal.accent)
            case .good: return .solid(pal.good)
            case .warn: return .solid(pal.warn)
            case .danger: return .solid(pal.danger)
            }
        case .adaptiveGlass:
            if reduceTransparency {
                return ink(role, on: .palette)
            }
            switch role {
            case .primary: return .glassPrimary(isLight: adaptiveGlassIsLight)
            case .secondary, .muted: return .glassSecondary(isLight: adaptiveGlassIsLight)
            case .accent: return .solid(pal.accent)
            case .good: return .solid(pal.good)
            case .warn: return .solid(pal.warn)
            case .danger: return .solid(pal.danger)
            }
        case .filled(let bg):
            return .solid(Theme.filledForeground(on: bg, increaseContrast: increaseContrast))
        }
    }

    /// Convenience shorthand for `ctx.ink(role, on: .glass)`.
    @inline(__always)
    func glassInk(_ role: InkRole = .primary) -> Ink {
        ink(role, on: .glass)
    }

    /// Convenience shorthand for `ctx.ink(role, on: .adaptiveGlass)`.
    @inline(__always)
    func adaptiveGlassInk(_ role: InkRole = .primary) -> Ink {
        ink(role, on: .adaptiveGlass)
    }

    /// Resolves text selection highlight styling.
    func textSelectionStyle(isOverlay: Bool = false) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool) {
        let pal = self.palette
        if let provider = designFrameState.textSelectionStyleOverride {
            return provider(pal, hostIsLightMode, isOverlay)
        }
        return (SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, pal.isLight ? 0.24 : 0.34), 3.0, false)
    }

    // MARK: - Keyboard Focus Rings

    /// When `true`, `finishScene()` automatically renders a macOS/iOS-calibrated keyboard focus ring on
    /// `defaultFocusRingLayer` around every focused, enabled, interactive `HitRegion` (unless `suppressDefaultFocusRing == true`).
    /// Reset automatically to `false` on every `beginFrame(...)`.
    var drawsDefaultFocusRing: Bool {
        get { designFrameState.drawsDefaultFocusRing }
        set {
            let st = designFrameState
            st.drawsDefaultFocusRing = newValue
            if newValue && !st.focusHookRegistered {
                st.focusHookRegistered = true
                registerPreFinishHook { ctx in
                    ctx.emitDefaultFocusRingsIfEnabled()
                }
            }
        }
    }

    /// Optional color override for `drawsDefaultFocusRing` and `drawFocusRing(...)` (`nil` = live system accent).
    var focusRingColor: SIMD4<Float>? {
        get { designFrameState.focusRingColor }
        set { designFrameState.focusRingColor = newValue }
    }

    /// Render layer used by the automatic focus-ring pass (defaults to `.overlay`).
    var defaultFocusRingLayer: RenderLayer {
        get { designFrameState.defaultFocusRingLayer }
        set { designFrameState.defaultFocusRingLayer = newValue }
    }

    /// Resolved keyboard focus ring color (`focusRingColor` override or live system accent).
    @inline(__always)
    var defaultFocusRingColor: SIMD4<Float> {
        let pal = self.palette
        return focusRingColor ?? SIMD4<Float>(pal.accent.x, pal.accent.y, pal.accent.z, pal.isLight ? 0.85 : 0.92)
    }

    /// Emits a calibrated continuous-corner keyboard focus ring outside `rectPt`.
    func drawFocusRing(
        around rectPt: CGRect,
        cornerRadiusPt: Float? = nil,
        color: SIMD4<Float>? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width.isFinite, rectPt.height.isFinite, rectPt.width > 1, rectPt.height > 1 else { return }
        let maxR = Float(min(rectPt.width, rectPt.height)) * 0.5
        let rawBase = cornerRadiusPt ?? min(maxR, themeRadius(8))
        let baseR = min(maxR, max(0, rawBase.isFinite ? rawBase : 0))
        let ringColor = color ?? defaultFocusRingColor
        let expanded = rectPt.insetBy(dx: -2.5, dy: -2.5)
        addRect(
            expanded,
            radiusPt: baseR + 2.5,
            fill: .zero,
            border: ringColor,
            borderWidthPt: 2.5,
            opacity: 1.0,
            continuous: true,
            clipPt: clipPt,
            layer: layer ?? defaultFocusRingLayer
        )
    }

    private func emitDefaultFocusRingsIfEnabled() {
        let st = designFrameState
        guard st.drawsDefaultFocusRing, !st.focusRingsEmitted else { return }
        st.focusRingsEmitted = true
        let minModalZ = activeModalMinZOrder
        for r in hitRegions where r.isFocused && r.isEnabled && r.isInteractive && !r.suppressDefaultFocusRing && r.bodyScale > 0.001 {
            if let minModalZ, r.zOrder < minModalZ { continue }
            let targetRect = (abs(r.bodyAngleRad) > 1e-5 || abs(r.bodyScale - 1.0) > 1e-4 || r.localClipRectPt != nil) ? r.screenBoundingRectPt : r.rectPt
            guard targetRect.width > 1 && targetRect.height > 1 else { continue }
            if let clip = r.clipRectPt {
                let visible = targetRect.intersection(clip)
                if visible.isNull || visible.width <= 1 || visible.height <= 1 { continue }
            }
            let maxR = Float(min(targetRect.width, targetRect.height)) * 0.5
            let rawBase = r.focusRingCornerRadiusPt ?? min(maxR, themeRadius(8))
            let baseR = min(maxR, max(0, rawBase.isFinite ? rawBase : 0))
            let ringColor = st.focusRingColor ?? defaultFocusRingColor
            let expanded = targetRect.insetBy(dx: -2.5, dy: -2.5)
            // `HitRegion.rectPt` and `clipRectPt` are already in root canvas coordinates (with subCanvasOffsetPt applied)
            let targetLayer = r.focusRingLayer ?? st.defaultFocusRingLayer
            addRect(
                expanded,
                radiusPt: baseR + 2.5,
                fill: .zero,
                border: ringColor,
                borderWidthPt: 2.5,
                opacity: 1.0,
                continuous: true,
                clipPt: r.clipRectPt,
                layer: targetLayer
            )
        }
    }
}
