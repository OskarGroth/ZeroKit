import CoreGraphics
import Foundation
import Metal
import simd

// MARK: - Immediate-Mode Per-Frame RenderContext

public final class RenderContext {
    public let atlas: GlyphAtlas
    public private(set) var viewportPt: CGSize = .zero
    private var rootViewportPt: CGSize = .zero
    public private(set) var scale: Float = 2.0
    /// Host OS window appearance polarity (macOS NSAppearance / iOS UIUserInterfaceStyle).
    /// UI components & blocks should use `ctx.palette.isLight` or `ctx.ink(_:on:)` instead so custom themes and eras stay legible.
    public private(set) var hostIsLightMode: Bool = false
    private var hasExplicitAdaptiveGlassPolarity: Bool = false
    public var isRTL: Bool = false
    public var isWindowKey: Bool = true
    public var leadingSafeAreaPt: CGFloat = 0
    public var trailingSafeAreaPt: CGFloat = 0
    public var topSafeAreaPt: CGFloat = 0
    public var textScale: Float = 1.0
    public private(set) var reduceTransparency: Bool = false
    public private(set) var increaseContrast: Bool = false
    public private(set) var reduceMotion: Bool = false
    /// Live behind-window / cross-composition luminance `[0.0...1.0]` supplied by WindowServer `CABackdropLayer.tracksLuma`
    /// (zero Screen Recording permissions) or host backdrop sampling, `nil` when opaque or unavailable.
    public private(set) var behindWindowLuma: Float? = nil
    /// Effective glass polarity resolving live `behindWindowLuma` (with host hysteresis) over the composition gap,
    /// falling back to `palette.isLight` when opaque or unavailable.
    public private(set) var adaptiveGlassIsLight: Bool = false
    /// Optional active modal minimum Z-order (set by host canvas or controller) used to gate automatic focus rings.
    public var activeModalMinZOrder: Int? = nil
    /// Global macOS Liquid Glass opacity / tint amount (`NSGlassTintAmount`, `0.0` = Clear, `0.5` = Default, `1.0` = Max Tinted).
    public var glassTintAmount: Float = 0.5
    @_spi(ZeroKitGPU) public private(set) var styleTransform: (any RenderStyleTransform)? = nil
    @_spi(ZeroKitGPU) public private(set) var styleTransformSuspended: Bool = false
    /// Semantic ID of the control currently pressed with the pointer inside its bounds (set by host view).
    public var pressedElementID: String? = nil
    /// Current pointer / touch position in logical viewport points (used for interactive Liquid Glass specular bloom).
    public var pointerPositionPt: CGPoint? = nil
    /// When `true`, `finishScene()` automatically renders a macOS/iOS-calibrated keyboard focus ring on
    /// `defaultFocusRingLayer` around every focused, enabled, interactive `HitRegion` (unless `suppressDefaultFocusRing == true`).
    /// Reset to `false` at the start of every frame so controllers opt in explicitly without boilerplate.
    public var drawsDefaultFocusRing: Bool = false
    /// Optional color override for `drawsDefaultFocusRing` and `drawFocusRing(...)` (`nil` = live system accent).
    public var focusRingColor: SIMD4<Float>? = nil
    /// Render layer used by the automatic focus-ring pass (defaults to `.overlay`).
    public var defaultFocusRingLayer: RenderLayer = .overlay
    public private(set) var palette: ColorPalette = .resolved(isLight: false)

    /// Live semantic system accent color (respects macOS/iOS System Accent, Key Window state, and active `Theme`).
    @inline(__always)
    public var accentColor: SIMD4<Float> { palette.accent }

    /// Live semantic primary text color (respects Dark/Light mode, Increase Contrast, and active `Theme`).
    @inline(__always)
    public var primaryTextColor: SIMD4<Float> { palette.textPrimary }

    /// Live semantic secondary text color.
    @inline(__always)
    public var secondaryTextColor: SIMD4<Float> { palette.textSecondary }

    /// Live semantic muted/tertiary text color.
    @inline(__always)
    public var mutedTextColor: SIMD4<Float> { palette.textMuted }

    /// Resolved keyboard focus ring color (`focusRingColor` override or live system accent).
    @inline(__always)
    public var defaultFocusRingColor: SIMD4<Float> {
        focusRingColor ?? SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, palette.isLight ? 0.85 : 0.92)
    }

    /// Resolves an atomic foreground `Ink` (color + vibrancy paired inseparably) for `role` over `surface`.
    /// Automatically honors `palette.isLight`, `adaptiveGlassIsLight`, `reduceTransparency`, and `increaseContrast`.
    @inline(__always)
    public func ink(_ role: InkRole = .primary, on surface: InkSurface = .palette) -> Ink {
        switch surface {
        case .palette:
            switch role {
            case .primary: return .solid(palette.textPrimary)
            case .secondary: return .solid(palette.textSecondary)
            case .muted: return .solid(palette.textMuted)
            case .accent: return .solid(palette.accent)
            case .good: return .solid(palette.good)
            case .warn: return .solid(palette.warn)
            case .danger: return .solid(palette.danger)
            }
        case .glass:
            if reduceTransparency {
                return ink(role, on: .palette)
            }
            switch role {
            case .primary: return .glassPrimary(isLight: palette.isLight)
            case .secondary, .muted: return .glassSecondary(isLight: palette.isLight)
            case .accent: return .solid(palette.accent)
            case .good: return .solid(palette.good)
            case .warn: return .solid(palette.warn)
            case .danger: return .solid(palette.danger)
            }
        case .adaptiveGlass:
            if reduceTransparency {
                return ink(role, on: .palette)
            }
            switch role {
            case .primary: return .glassPrimary(isLight: adaptiveGlassIsLight)
            case .secondary, .muted: return .glassSecondary(isLight: adaptiveGlassIsLight)
            case .accent: return .solid(palette.accent)
            case .good: return .solid(palette.good)
            case .warn: return .solid(palette.warn)
            case .danger: return .solid(palette.danger)
            }
        case .filled(let bg):
            return .solid(Theme.filledForeground(on: bg, increaseContrast: increaseContrast))
        }
    }

    /// Convenience shorthand for `ctx.ink(role, on: .glass)`.
    @inline(__always)
    public func glassInk(_ role: InkRole = .primary) -> Ink {
        ink(role, on: .glass)
    }

    /// Convenience shorthand for `ctx.ink(role, on: .adaptiveGlass)`.
    @inline(__always)
    public func adaptiveGlassInk(_ role: InkRole = .primary) -> Ink {
        ink(role, on: .adaptiveGlass)
    }

    /// Smooth `[0...1]` mid-tone danger-zone boost derived from `behindWindowLuma` (`0` near pure black/white,
    /// peaking at `1.0` near `luma = 0.50`) so translucent Metal chrome & text can tighten contrast/scrim
    /// right where behind-window wallpapers are hardest to read.
    @inline(__always)
    public var adaptiveMidtoneContrastBoost: Float {
        guard let luma = behindWindowLuma else { return 0 }
        let d = (luma - 0.5) * 2.0
        return max(0, 1.0 - d * d)
    }

    /// Computes a perceptually interpolated OKLab glass surface tint driven by live `behindWindowLuma`
    /// (with subtle mid-tone contrast reinforcement around `luma ≈ 0.50`), keeping translucent Metal chrome
    /// legible over both dark and bright behind-window desktop content.
    public func adaptiveGlassTint(
        darkTint: SIMD4<Float> = SIMD4<Float>(0.08, 0.09, 0.12, 0.24),
        lightTint: SIMD4<Float> = SIMD4<Float>(0.96, 0.97, 0.99, 0.28),
        midtoneAlphaBoost: Float = 0.12
    ) -> SIMD4<Float> {
        let t = behindWindowLuma ?? (palette.isLight ? 0.85 : 0.15)
        var out = OKLab.lerpRGBA(darkTint, lightTint, t: t)
        let boost = (midtoneAlphaBoost.isFinite ? max(0, min(0.5, midtoneAlphaBoost)) : 0) * adaptiveMidtoneContrastBoost
        out.w = min(0.95, out.w + boost)
        return out
    }
    /// Active composable design token theme (defaults to `.apple` — macOS 26 / iOS 26 calibrated Liquid Glass).
    /// Setting `ctx.theme` inside `buildScene(...)` refreshes `palette`, `backdrop.baseColor`, and `clearColor`
    /// immediately for the active frame.
    public var theme: Theme = .apple {
        didSet {
            if theme != oldValue {
                refreshResolvedPalette(updateBackdropAndClear: true)
            }
        }
    }

    /// Scales `basePt` corner radius by `theme.radiusScale` (for consistent shadcn-style radius theming).
    @inline(__always)
    public func themeRadius(_ basePt: Float) -> Float {
        theme.radius(basePt)
    }

    /// Scales a nominal Liquid Glass strength by `theme.glassStrength`, clamped to `[0, 2]`.
    @inline(__always)
    public func themeGlassStrength(_ base: Float = 1.0) -> Float {
        guard base.isFinite, base > 0 else { return 0 }
        return max(0, min(2.0, base * theme.glassStrength))
    }

    /// Temporarily applies `temporaryTheme` for enclosed draw calls (e.g., live theme swatch previews)
    /// without permanently altering the frame's `theme`, `palette`, `backdrop`, or `clearColor`.
    public func withTheme(_ temporaryTheme: Theme, _ body: () -> Void) {
        let prevTheme = self.theme
        let prevPalette = self.palette
        let prevBackdrop = self.backdrop
        let prevClear = self.clearColor
        self.theme = temporaryTheme
        self.backdrop = prevBackdrop
        self.clearColor = prevClear
        defer {
            self.theme = prevTheme
            self.palette = prevPalette
            self.backdrop = prevBackdrop
            self.clearColor = prevClear
        }
        body()
    }

    /// Current active layer for calls that omit an explicit `layer:` override.
    public var activeLayer: RenderLayer = .baseChrome
    /// Sub-canvas translation offset in points (used by `withSubCanvas` for unified shell composition).
    public private(set) var subCanvasOffsetPt: CGPoint = .zero
    public private(set) var subCanvasZOrderOffset: Int = 0
    public private(set) var subCanvasRemapToShell: Bool = false
    public private(set) var subCanvasActionPrefix: String? = nil

    public struct Card3DTransform: Sendable {
        public let centerPx: SIMD2<Float>
        public let tiltX: Float
        public let tiltY: Float
        public let scale: Float
        public let focalPx: Float
    }
    public private(set) var activeCardTransform: Card3DTransform? = nil
    private var activeRigidBodyTransformDepth: Int = 0
    private var attributedLinkCounter: Int = 0

    public private(set) var time: Float = 0
    public var contentOriginXPt: CGFloat { isRTL ? trailingSafeAreaPt : leadingSafeAreaPt }
    public var contentWidthPt: CGFloat { max(0, viewportPt.width - leadingSafeAreaPt - trailingSafeAreaPt) }
    public var contentBoundsPt: CGRect {
        CGRect(x: contentOriginXPt, y: 0, width: contentWidthPt, height: viewportPt.height)
    }

    internal var activeStyleTransform: (any RenderStyleTransform)? {
        styleTransformSuspended ? nil : styleTransform
    }

    /// `true` when an active `RenderStyleTransform` disables macOS 26/27 Liquid Glass control lift lenses.
    public var suppressesGlassLiftLens: Bool {
        activeStyleTransform?.disablesGlassLiftLens == true
    }

    public var backdrop = BackdropConfig()
    @_spi(ZeroKitGPU) public var backdropAuxParams: SIMD2<Float> = .zero
    public var aurora = AuroraBackgroundState()
    public var clearColor = SIMD4<Float>(0.048, 0.052, 0.064, 1.0)
    @_spi(ZeroKitGPU) public var stage3D: StagePerspective3D = .flat
    @_spi(ZeroKitGPU) public var liquidField: LiquidFieldUniformsGPU = .empty
    @_spi(ZeroKitGPU) public var liquidFields: [LiquidFieldUniformsGPU] = []
    public var isAnimating: Bool = false
    /// When `true`, `.promotedCard` renders into `sceneTex` before Pass 1 blur so floating shell glass refracts hovered cards in a single blur pyramid.
    public var compositePromotedCardIntoBlurPyramid: Bool = false
    /// Host flag indicating pending async texture loads (e.g. for shimmer gating).
    public var hasInFlightTextureLoads: Bool = false
    /// When `true`, `Compositor` skips the default `backdropFragment` pass (for custom host backdrops or pure transparent canvases).
    public var skipDefaultBackdrop: Bool = false
    /// Optional external GPU backdrop texture (e.g. from another window/canvas) sampled by Pass 1's variable-blur pyramid.
    public var externalGlassBackdropTexture: MTLTexture? = nil
    public var externalGlassBackdropSizePx: SIMD2<Float> = .zero
    public var externalGlassBackdropOffsetPx: SIMD2<Float> = .zero
    /// Backing scale factor of `externalGlassBackdropTexture` (`0` = same scale as this canvas).
    public var externalGlassBackdropScale: Float = 0.0
    public var externalGlassBackdropOpaqueFallbackRGB: SIMD4<Float> = .zero
    /// When `true`, forces Pass 0 to render into an offscreen `sceneTex` even without Liquid Glass
    /// so post-render hooks (e.g. strip capture) can blit from `sceneTex` without ever reading a `framebufferOnly` drawable.
    public var requiresOffscreenSceneTexture: Bool = false
    /// Optional immutable host-owned frame payload captured onto `RenderScene` by `finishScene()`.
    public var userPayload: AnyObject? = nil
    /// Additional objects (e.g. live CVMetalTexture / IOSurface refs) kept alive until GPU command buffer completion.
    public var retainedFrameRefs: [AnyObject] = []
    /// Active sub-canvas action/ID prefix inside `withSubCanvas(...)`.
    public var currentSubCanvasActionPrefix: String { subCanvasActionPrefix ?? "" }

    private var layerUI: [[UIInstanceGPU]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerUIVibrancy: [[GlyphVibrancy]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerCards: [[CardDrawCommand]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerGlyphs: [[[GlyphInstanceGPU]]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerVibrantLighterGlyphs: [[[GlyphInstanceGPU]]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerVibrantDarkerGlyphs: [[[GlyphInstanceGPU]]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private struct OrderedGroupMark {
        let ui: Int
        let cards: Int
        let glyphs: [Int]
        let vl: [Int]
        let vd: [Int]
    }

    private var layerOrderedGroups: [[OrderedDrawGroupSlice]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerHasOrderedGroups: [Bool] = Array(repeating: false, count: RenderLayer.allCases.count)
    private var orderedGroupUICursors: [Int] = Array(repeating: 0, count: RenderLayer.allCases.count)
    private var orderedGroupCardCursors: [Int] = Array(repeating: 0, count: RenderLayer.allCases.count)
    private var orderedGroupGlyphCursors: [[Int]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var orderedGroupVLCursors: [[Int]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var orderedGroupVDCursors: [[Int]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var orderedGroupBoundaryStacks: [[OrderedGroupMark]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var rawGlassRectsPx: [SIMD4<Float>] = []
    private var cutouts: [BehindWindowCutout] = []
    private var scrollEdgePocket: ScrollEdgePocketConfig?
    private var scrollEdgePockets: [ScrollEdgePocketConfig] = []
    private var liftLenses: [LiftLensRecord] = []
    public private(set) var hitRegions: [HitRegion] = []
    private var inspectorRedactedRegions: [HitRegion] = []
    private var suppressedHitRegions: [HitRegion] = []
    private var sensitiveRegionIDs: Set<String> = []
    public private(set) var axContainers: [AXContainer] = []
    private var scrollZones: [ScrollZone] = []
    private var scrollbars: [String: ScrollbarGeometry] = [:]
    private var namedRectsPt: [String: CGRect] = [:]

    @inline(__always)
    public func resolvedLayer(_ explicit: RenderLayer? = nil, defaultLayer: RenderLayer = .baseChrome) -> RenderLayer {
        let base: RenderLayer
        if let explicit {
            base = explicit
        } else if activeLayer != .baseChrome {
            base = activeLayer
        } else {
            base = defaultLayer
        }
        guard subCanvasRemapToShell else { return base }
        switch base {
        case .baseChrome, .cards, .cardOverlays, .glassChrome, .promotedCard:
            return .shellGlassChrome
        case .overlay:
            return .shellOverlay
        case .menuOverlay:
            return .shellMenuOverlay
        case .shellGlassChrome, .shellOverlay, .shellMenuOverlay:
            return base
        }
    }

    /// Resolves a layer for post-blur glass/material primitives: never allows emission onto pre-blur
    /// Pass 0 layers (`.baseChrome`, `.cards`, `.cardOverlays`) where `glassMipTex` is still unbound.
    @inline(__always)
    public func resolvedPostBlurLayer(_ explicit: RenderLayer? = nil) -> RenderLayer {
        let base = resolvedLayer(explicit, defaultLayer: .glassChrome)
        return base.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : base
    }

    @inline(__always)
    /// Active scoped clip rectangle set by `withClip(_:_:)` (automatically intersected with explicit `clipPt:` and `HitRegion.clipRectPt`).
    public private(set) var activeClipPt: CGRect? = nil
    /// Active scoped opacity multiplier set by `withOpacity(_:_:)` (multiplied into every emitted UI, card, text, and symbol draw call).
    public private(set) var activeOpacity: Float = 1.0

    internal func appendUI(_ inst: UIInstanceGPU, vibrancy: GlyphVibrancy = .none, layer: RenderLayer) {
        var finalInst = inst
        if activeOpacity < 0.9999 {
            finalInst.params0.w *= activeOpacity
            if finalInst.params0.w <= 0.002 { return }
        }
        let idx = layer.rawValue
        layerUI[idx].append(finalInst)
        layerUIVibrancy[idx].append(vibrancy)
    }

    /// Registers a screen-space pixel rect that requires Pass 1's variable-blur pyramid (for host shader extensions).
    @_spi(ZeroKitGPU) public func registerGlassBandPx(_ rectPx: SIMD4<Float>) {
        rawGlassRectsPx.append(rectPx)
    }

    /// Intersects `rectPx` with `clipPx` before appending to `rawGlassRectsPx`; returns `false` if completely clipped out.
    @inline(__always)
    @_spi(ZeroKitGPU) public func appendClippedGlassBandPx(_ rectPx: SIMD4<Float>, clipPx: SIMD4<Float>) -> Bool {
        if clipPx.z > 0 {
            if clipPx.x < -500_000 { return false }
            let clipH = abs(clipPx.w)
            guard clipH > 0 else { return false }
            let x0 = max(rectPx.x, clipPx.x)
            let y0 = max(rectPx.y, clipPx.y)
            let x1 = min(rectPx.x + rectPx.z, clipPx.x + clipPx.z)
            let y1 = min(rectPx.y + rectPx.w, clipPx.y + clipH)
            if x1 <= x0 || y1 <= y0 { return false }
            rawGlassRectsPx.append(SIMD4<Float>(x0, y0, x1 - x0, y1 - y0))
            return true
        }
        rawGlassRectsPx.append(rectPx)
        return true
    }

    /// Sets the premultiplied opacity of the living backdrop (`0.0` = fully transparent for behind-window desktop glass).
    public func setBackdropAlpha(_ alpha: Float) {
        let a = max(0, min(1, alpha))
        backdrop.baseColor.w = a
        clearColor = SIMD4<Float>(clearColor.x * a, clearColor.y * a, clearColor.z * a, a)
    }

    /// Configures a macOS 26/27 `NSScrollPocket`-style soft top scroll-edge blur veil that dissolves
    /// scrolled content cleanly behind floating Liquid Glass toolbar pills (0 `NSScrollView` / 0 `NSToolbar`).
    public private(set) var didConfigureScrollEdgeEffect: Bool = false

    public func setScrollEdgePocket(
        barHeightPt: Float = 52,
        pocketExtentPt: Float = 68,
        leadingInsetPt: Float = 0,
        trailingInsetPt: Float = 0,
        intensity: Float,
        maskSigmaPt: Float = 8.5,
        horizontalFeatherPt: Float = 16.0,
        tintColor: SIMD4<Float>? = nil,
        isLightModeOverride: Bool? = nil,
        placement: ScrollEdgePocketPlacement = .beforeGlassChrome
    ) {
        setScrollEdgePocket(
            edge: .top,
            barHeightPt: barHeightPt,
            pocketExtentPt: pocketExtentPt,
            leadingInsetPt: leadingInsetPt,
            trailingInsetPt: trailingInsetPt,
            intensity: intensity,
            maskSigmaPt: maskSigmaPt,
            horizontalFeatherPt: horizontalFeatherPt,
            tintColor: tintColor,
            isLightModeOverride: isLightModeOverride,
            placement: placement
        )
    }

    public func setScrollEdgePocket(
        edge: ScrollEdgePocketEdge,
        barHeightPt: Float = 52,
        pocketExtentPt: Float = 68,
        leadingInsetPt: Float = 0,
        trailingInsetPt: Float = 0,
        intensity: Float,
        maskSigmaPt: Float = 8.5,
        horizontalFeatherPt: Float = 16.0,
        tintColor: SIMD4<Float>? = nil,
        isLightModeOverride: Bool? = nil,
        placement: ScrollEdgePocketPlacement = .beforeGlassChrome
    ) {
        if edge == .top {
            didConfigureScrollEdgeEffect = true
        }
        guard intensity.isFinite else { return }
        let clamped = max(0, min(1, intensity))
        guard clamped > 0.002 else { return }
        let maxDimPt = max(1.0, Float(max(viewportPt.width, viewportPt.height)) * 2.0)
        @inline(__always)
        func sanitizeDim(_ v: Float, fallback: Float) -> Float {
            guard v.isFinite else { return fallback }
            return max(0, min(maxDimPt, v))
        }
        let safeBarH = sanitizeDim(barHeightPt, fallback: 52)
        let safeExtent = sanitizeDim(pocketExtentPt, fallback: 0)
        let safeLead = sanitizeDim(leadingInsetPt, fallback: 0)
        let safeTrail = sanitizeDim(trailingInsetPt, fallback: 0)
        let safeSigma = maskSigmaPt.isFinite ? max(0.5, min(64.0, maskSigmaPt)) : 8.5
        let safeFeather = horizontalFeatherPt.isFinite ? max(0, min(maxDimPt, horizontalFeatherPt)) : 16.0
        // Resolve semantic `.leading` / `.trailing` to physical screen edge under RTL.
        let physicalEdge: ScrollEdgePocketEdge
        if isRTL && edge == .leading {
            physicalEdge = .trailing
        } else if isRTL && edge == .trailing {
            physicalEdge = .leading
        } else {
            physicalEdge = edge
        }
        let effectiveLight = isLightModeOverride ?? palette.isLight
        // Calibrated to live macOS 27.2 `NSScrollPocket` (`66pt` total height on a `52pt` unified toolbar,
        // `ThinFilmBackgroundReplay` opacity `0.50`, crisp ~14-16pt fade below the toolbar).
        let defaultTint = effectiveLight
            ? SIMD4<Float>(0.965, 0.968, 0.976, 0.46)
            : SIMD4<Float>(0.048, 0.052, 0.064, 0.44)
        if reduceTransparency {
            // Respect Reduce Transparency with a crisp opaque gradient-free header/footer scrim
            let solidBg = effectiveLight ? SIMD3<Float>(0.96, 0.96, 0.97) : SIMD3<Float>(0.07, 0.07, 0.085)
            let rtRect: CGRect
            switch physicalEdge {
            case .top:
                let bandW = max(1, Float(viewportPt.width) - safeLead - safeTrail)
                rtRect = CGRect(x: CGFloat(safeLead), y: 0, width: CGFloat(bandW), height: CGFloat(safeBarH))
            case .bottom:
                let bandW = max(1, Float(viewportPt.width) - safeLead - safeTrail)
                rtRect = CGRect(x: CGFloat(safeLead), y: max(0, viewportPt.height - CGFloat(safeBarH)), width: CGFloat(bandW), height: CGFloat(safeBarH))
            case .leading:
                let bandH = max(1, Float(viewportPt.height) - safeLead - safeTrail)
                rtRect = CGRect(x: 0, y: CGFloat(safeLead), width: CGFloat(safeBarH), height: CGFloat(bandH))
            case .trailing:
                let bandH = max(1, Float(viewportPt.height) - safeLead - safeTrail)
                rtRect = CGRect(x: max(0, viewportPt.width - CGFloat(safeBarH)), y: CGFloat(safeLead), width: CGFloat(safeBarH), height: CGFloat(bandH))
            }
            addRect(
                rtRect,
                fill: SIMD4<Float>(solidBg.x, solidBg.y, solidBg.z, 0.96 * clamped),
                layer: placement == .afterGlassChrome ? .shellGlassChrome : .glassChrome
            )
            return
        }
        let cfg = ScrollEdgePocketConfig(
            edge: physicalEdge,
            barHeightPt: safeBarH,
            pocketExtentPt: safeExtent,
            leadingInsetPt: safeLead,
            trailingInsetPt: safeTrail,
            intensity: clamped,
            maskSigmaPt: safeSigma,
            horizontalFeatherPt: safeFeather,
            tintColor: tintColor ?? defaultTint,
            isLightModeOverride: isLightModeOverride,
            placement: placement
        )
        if physicalEdge == .top {
            scrollEdgePocket = cfg
        }
        if let existingIdx = scrollEdgePockets.firstIndex(where: { $0.edge == physicalEdge && $0.placement == placement }) {
            scrollEdgePockets[existingIdx] = cfg
        } else {
            scrollEdgePockets.append(cfg)
        }
    }

    /// Convenience helper to add a bottom scroll-edge pocket (for floating iOS/macOS bottom tab bars & docks)
    /// without overwriting an existing top toolbar pocket.
    public func configureBottomScrollEdgeEffect(
        remainingScrollPt: CGFloat,
        barHeightPt: CGFloat = 64,
        rampDistancePt: CGFloat = 28,
        leadingInsetPt: CGFloat = 0,
        trailingInsetPt: CGFloat = 0,
        horizontalFeatherPt: Float = 16.0,
        tintColor: SIMD4<Float>? = nil,
        isLightModeOverride: Bool? = nil,
        placement: ScrollEdgePocketPlacement = .beforeGlassChrome
    ) {
        let clampedRamp = max(1, rampDistancePt)
        let raw = Float(max(0, min(1, remainingScrollPt / clampedRamp)))
        let intensity = raw * raw * (3 - 2 * raw)
        guard intensity > 0.001, barHeightPt > 1 else { return }
        setScrollEdgePocket(
            edge: .bottom,
            barHeightPt: Float(barHeightPt),
            pocketExtentPt: Float(barHeightPt) + 18,
            leadingInsetPt: Float(leadingInsetPt),
            trailingInsetPt: Float(trailingInsetPt),
            intensity: intensity,
            maskSigmaPt: 9.5,
            horizontalFeatherPt: horizontalFeatherPt,
            tintColor: tintColor,
            isLightModeOverride: isLightModeOverride,
            placement: placement
        )
    }
    /// Punches an anti-aliased rounded-rect alpha cutout through layers `0..2` so a behind-window
    /// desktop vibrancy/glass layer (or live host layer) shines through while upper layers render borders, rims, and text on top.
    public func addBehindWindowCutout(
        _ rectPt: CGRect,
        radiusPt: Float,
        opacity: Float = 1.0,
        bottomFadePt: Float = 0,
        bottomCutoffPt: Float = 0
    ) {
        let effOpacity = opacity * activeOpacity
        guard rectPt.width > 1, rectPt.height > 1, effOpacity > 0.002 else { return }
        var effectiveRectPt = rectPt
        if let clip = activeClipPt {
            if clip.isNull || clip.isEmpty || clip.width <= 0 || clip.height <= 0 { return }
            let inter = rectPt.intersection(clip)
            if inter.isNull || inter.width <= 1 || inter.height <= 1 { return }
            effectiveRectPt = inter
        }
        cutouts.append(BehindWindowCutout(
            rectPx: toPx(effectiveRectPt),
            radiusPx: radiusPt * scale,
            opacity: max(0, min(1, effOpacity)),
            bottomFadePx: max(0, bottomFadePt) * scale,
            bottomCutoffPx: max(0, bottomCutoffPt) * scale
        ))
    }

    public init(atlas: GlyphAtlas) {
        self.atlas = atlas
    }

    /// Live macOS/iOS system accent color (e.g. `NSColor.controlAccentColor`), optionally applied to `palette.accent`
    /// and gently desaturated when `!isWindowKey` to match native inactive window appearance.
    public private(set) var systemAccentColor: SIMD4<Float>? = nil
    public var followSystemAccent: Bool = true

    /// Live display linear EDR headroom (`1.0` on SDR/headless, `> 1.0` on XDR MacBook Pro / Pro Display XDR / ProMotion iPhones).
    /// Matches macOS 27.2 QuartzCore `glassBackground.inputMaxHeadroom = 1.2` and `vibrantColorMatrix.inputClamp = 1.2`.
    public var edrHeadroom: Float = 1.0

    /// Normalized `[0, 1]` macOS 27.2 XDR glass ramp derived from `edrHeadroom` (`0.0` on SDR / headless,
    /// smoothly ramping to `1.0` at Apple's `inputMaxHeadroom = 1.2`).
    public var appleGlassXDRFactor: Float {
        guard edrHeadroom.isFinite, edrHeadroom > 1.001 else { return 0.0 }
        return min(1.0, max(0.0, (edrHeadroom - 1.0) / 0.2))
    }

    public func beginFrame(
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        time: Float = 0,
        isRTL: Bool = false,
        leadingSafeAreaPt: CGFloat = 0,
        trailingSafeAreaPt: CGFloat = 0,
        topSafeAreaPt: CGFloat = 0,
        isWindowKey: Bool = true,
        textScale: Float = 1.0,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        reduceMotion: Bool = false,
        glassTintAmount: Float = 0.5,
        behindWindowLuma: Float? = nil,
        adaptiveGlassIsLight: Bool? = nil,
        systemAccentColor: SIMD4<Float>? = nil,
        pressedElementID: String? = nil,
        edrHeadroom: Float = 1.0
    ) {
        beginFrame(
            viewportPt: viewportPt,
            scale: scale,
            isLightMode: isLightMode,
            time: time,
            isRTL: isRTL,
            leadingSafeAreaPt: leadingSafeAreaPt,
            trailingSafeAreaPt: trailingSafeAreaPt,
            topSafeAreaPt: topSafeAreaPt,
            isWindowKey: isWindowKey,
            textScale: textScale,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion,
            glassTintAmount: glassTintAmount,
            behindWindowLuma: behindWindowLuma,
            adaptiveGlassIsLight: adaptiveGlassIsLight,
            systemAccentColor: systemAccentColor,
            pressedElementID: pressedElementID,
            pointerPositionPt: nil,
            edrHeadroom: edrHeadroom
        )
    }

    public func beginFrame(
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        time: Float = 0,
        isRTL: Bool = false,
        leadingSafeAreaPt: CGFloat = 0,
        trailingSafeAreaPt: CGFloat = 0,
        topSafeAreaPt: CGFloat = 0,
        isWindowKey: Bool = true,
        textScale: Float = 1.0,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        reduceMotion: Bool = false,
        glassTintAmount: Float = 0.5,
        behindWindowLuma: Float? = nil,
        adaptiveGlassIsLight: Bool? = nil,
        systemAccentColor: SIMD4<Float>? = nil,
        pressedElementID: String? = nil,
        pointerPositionPt: CGPoint?,
        edrHeadroom: Float = 1.0
    ) {
        self.viewportPt = viewportPt
        self.rootViewportPt = viewportPt
        self.scale = max(1.0, scale)
        self.hostIsLightMode = isLightMode
        self.isRTL = isRTL
        self.leadingSafeAreaPt = max(0, leadingSafeAreaPt)
        self.trailingSafeAreaPt = max(0, trailingSafeAreaPt)
        self.topSafeAreaPt = max(0, topSafeAreaPt)
        self.isWindowKey = isWindowKey
        self.textScale = max(0.75, textScale)
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.reduceMotion = reduceMotion
        self.edrHeadroom = edrHeadroom.isFinite ? max(1.0, edrHeadroom) : 1.0
        let clampedLuma: Float? = behindWindowLuma.flatMap { $0.isFinite ? max(0, min(1, $0)) : nil }
        self.behindWindowLuma = clampedLuma
        self.hasExplicitAdaptiveGlassPolarity = (adaptiveGlassIsLight != nil)
        if let explicitPolarity = adaptiveGlassIsLight {
            self.adaptiveGlassIsLight = explicitPolarity
        } else if let luma = clampedLuma {
            self.adaptiveGlassIsLight = (luma >= 0.55)
        } else {
            self.adaptiveGlassIsLight = isLightMode
        }
        self.activeModalMinZOrder = nil
        self.glassTintAmount = max(0.0, min(1.0, glassTintAmount))
        self.systemAccentColor = systemAccentColor
        self.styleTransform = nil
        self.styleTransformSuspended = false
        self.pressedElementID = pressedElementID
        self.pointerPositionPt = pointerPositionPt
        self.activeLayer = .baseChrome
        self.subCanvasOffsetPt = .zero
        self.subCanvasZOrderOffset = 0
        self.subCanvasRemapToShell = false
        self.subCanvasActionPrefix = nil
        self.activeCardTransform = nil
        self.activeRigidBodyTransformDepth = 0
        self.aurora = AuroraBackgroundState()
        self.compositePromotedCardIntoBlurPyramid = false
        self.hasInFlightTextureLoads = false
        self.skipDefaultBackdrop = false
        self.externalGlassBackdropTexture = nil
        self.externalGlassBackdropSizePx = .zero
        self.externalGlassBackdropOffsetPx = .zero
        self.externalGlassBackdropScale = 0.0
        self.externalGlassBackdropOpaqueFallbackRGB = .zero
        self.requiresOffscreenSceneTexture = false
        self.userPayload = nil
        self.retainedFrameRefs.removeAll(keepingCapacity: true)
        let resolvedPalette = theme.resolvePalette(
            isLight: hostIsLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        let shouldApplySysAccent = theme.respectsSystemAccent
        self.palette = shouldApplySysAccent ? applySystemAccentIfNeeded(to: resolvedPalette) : resolvedPalette
        if clampedLuma == nil && !hasExplicitAdaptiveGlassPolarity {
            self.adaptiveGlassIsLight = self.palette.isLight
        }

        for i in 0..<layerUI.count {
            layerUI[i].removeAll(keepingCapacity: true)
            layerUIVibrancy[i].removeAll(keepingCapacity: true)
            layerCards[i].removeAll(keepingCapacity: true)
            for p in 0..<layerGlyphs[i].count {
                layerGlyphs[i][p].removeAll(keepingCapacity: true)
            }
            for p in 0..<layerVibrantLighterGlyphs[i].count {
                layerVibrantLighterGlyphs[i][p].removeAll(keepingCapacity: true)
            }
            for p in 0..<layerVibrantDarkerGlyphs[i].count {
                layerVibrantDarkerGlyphs[i][p].removeAll(keepingCapacity: true)
            }
            layerOrderedGroups[i].removeAll(keepingCapacity: true)
            layerHasOrderedGroups[i] = false
            orderedGroupUICursors[i] = 0
            orderedGroupCardCursors[i] = 0
            orderedGroupGlyphCursors[i].removeAll(keepingCapacity: true)
            orderedGroupVLCursors[i].removeAll(keepingCapacity: true)
            orderedGroupVDCursors[i].removeAll(keepingCapacity: true)
            orderedGroupBoundaryStacks[i].removeAll(keepingCapacity: true)
        }
        rawGlassRectsPx.removeAll(keepingCapacity: true)
        cutouts.removeAll(keepingCapacity: true)
        scrollEdgePocket = nil
        scrollEdgePockets.removeAll(keepingCapacity: true)
        liftLenses.removeAll(keepingCapacity: true)
        didConfigureScrollEdgeEffect = false
        stage3D = .flat
        liquidField = .empty
        hitRegions.removeAll(keepingCapacity: true)
        inspectorRedactedRegions.removeAll(keepingCapacity: true)
        suppressedHitRegions.removeAll(keepingCapacity: true)
        sensitiveRegionIDs.removeAll(keepingCapacity: true)
        axContainers.removeAll(keepingCapacity: true)
        scrollZones.removeAll(keepingCapacity: true)
        scrollbars.removeAll(keepingCapacity: true)
        namedRectsPt.removeAll(keepingCapacity: true)

        let auxParams = styleTransform?.shaderAuxParams ?? .zero
        self.time = time
        backdropAuxParams = auxParams
        backdrop = BackdropConfig(
            style: .contours,
            intensity: 1.0,
            baseColor: palette.canvasBg,
            accentA: palette.isLight
                ? SIMD4<Float>(0.84, 0.89, 0.96, 1.0)
                : SIMD4<Float>(0.10, 0.22, 0.38, 1.0),
            accentB: palette.isLight
                ? SIMD4<Float>(0.90, 0.90, 0.92, 1.0)
                : SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        )
        clearColor = palette.canvasBg
        liquidField = .empty
        liquidFields.removeAll(keepingCapacity: true)
        drawsDefaultFocusRing = false
        focusRingColor = nil
        defaultFocusRingLayer = .overlay
        activeClipPt = nil
        activeOpacity = 1.0
        attributedLinkCounter = 0
        isAnimating = false
    }

    /// Temporarily switches `activeLayer` for enclosed draw calls that do not specify an explicit `layer:`.
    @inline(__always)
    public func withLayer(_ layer: RenderLayer, _ body: () -> Void) {
        let prev = activeLayer
        activeLayer = layer
        defer { activeLayer = prev }
        body()
    }

    private func makeOrderedSlice(
        layerIdx: Int,
        uiStart: Int, uiEnd: Int,
        cardStart: Int, cardEnd: Int,
        glyphStarts: [Int], glyphEnds: [Int],
        vlStarts: [Int], vlEnds: [Int],
        vdStarts: [Int], vdEnds: [Int]
    ) -> OrderedDrawGroupSlice? {
        let uiRange = uiStart..<max(uiStart, uiEnd)
        let cardRange = cardStart..<max(cardStart, cardEnd)
        var anyNonEmpty = !uiRange.isEmpty || !cardRange.isEmpty

        func buildPageRanges(starts: [Int], ends: [Int]) -> [Range<Int>] {
            guard !ends.isEmpty else { return [] }
            var out: [Range<Int>] = []
            out.reserveCapacity(ends.count)
            for p in 0..<ends.count {
                let s = p < starts.count ? starts[p] : 0
                let e = max(s, ends[p])
                let r = s..<e
                if !r.isEmpty { anyNonEmpty = true }
                out.append(r)
            }
            return out
        }

        let gRanges = buildPageRanges(starts: glyphStarts, ends: glyphEnds)
        let vlRanges = buildPageRanges(starts: vlStarts, ends: vlEnds)
        let vdRanges = buildPageRanges(starts: vdStarts, ends: vdEnds)
        guard anyNonEmpty else { return nil }
        return OrderedDrawGroupSlice(
            uiRange: uiRange,
            cardRange: cardRange,
            glyphRanges: gRanges,
            vibrantLighterRanges: vlRanges,
            vibrantDarkerRanges: vdRanges
        )
    }

    private func snapshotOrderedMark(forLayer l: Int) -> OrderedGroupMark {
        OrderedGroupMark(
            ui: layerUI[l].count,
            cards: layerCards[l].count,
            glyphs: layerGlyphs[l].map(\.count),
            vl: layerVibrantLighterGlyphs[l].map(\.count),
            vd: layerVibrantDarkerGlyphs[l].map(\.count)
        )
    }

    private func hasEmittedSince(_ mark: OrderedGroupMark, forLayer l: Int) -> Bool {
        if layerUI[l].count > mark.ui || layerCards[l].count > mark.cards { return true }
        for p in 0..<layerGlyphs[l].count where layerGlyphs[l][p].count > (p < mark.glyphs.count ? mark.glyphs[p] : 0) { return true }
        for p in 0..<layerVibrantLighterGlyphs[l].count where layerVibrantLighterGlyphs[l][p].count > (p < mark.vl.count ? mark.vl[p] : 0) { return true }
        for p in 0..<layerVibrantDarkerGlyphs[l].count where layerVibrantDarkerGlyphs[l][p].count > (p < mark.vd.count ? mark.vd[p] : 0) { return true }
        return false
    }

    private func flushOrderedGroupSlice(forLayer l: Int, upTo mark: OrderedGroupMark) {
        if let slice = makeOrderedSlice(
            layerIdx: l,
            uiStart: orderedGroupUICursors[l], uiEnd: mark.ui,
            cardStart: orderedGroupCardCursors[l], cardEnd: mark.cards,
            glyphStarts: orderedGroupGlyphCursors[l], glyphEnds: mark.glyphs,
            vlStarts: orderedGroupVLCursors[l], vlEnds: mark.vl,
            vdStarts: orderedGroupVDCursors[l], vdEnds: mark.vd
        ) {
            layerOrderedGroups[l].append(slice)
        }
        orderedGroupUICursors[l] = max(orderedGroupUICursors[l], mark.ui)
        orderedGroupCardCursors[l] = max(orderedGroupCardCursors[l], mark.cards)
        func advancePages(_ cursors: inout [Int], to ends: [Int]) {
            if cursors.count < ends.count {
                cursors.append(contentsOf: repeatElement(0, count: ends.count - cursors.count))
            }
            for p in 0..<ends.count {
                cursors[p] = max(cursors[p], ends[p])
            }
        }
        advancePages(&orderedGroupGlyphCursors[l], to: mark.glyphs)
        advancePages(&orderedGroupVLCursors[l], to: mark.vl)
        advancePages(&orderedGroupVDCursors[l], to: mark.vd)
    }

    /// Groups enclosed draw calls into an atomic painter-order unit (`UI → Cards → Glyphs`) within each
    /// touched `RenderLayer`. Ideal for multi-card interruptible hero transitions on `.pageTransition`
    /// where Card B's opaque surface must composite strictly above Card A's glyphs. Layers that never
    /// emit inside `withOrderedGroup` remain on the zero-overhead batched fast path; nested and
    /// cross-layer groups preserve strict outer/inner boundaries without splitting unrelated layers.
    public func withOrderedGroup(layer: RenderLayer? = nil, _ body: () -> Void) {
        let prevLayer = activeLayer
        if let layer { activeLayer = layer }

        let layerCount = layerUI.count
        for l in 0..<layerCount {
            orderedGroupBoundaryStacks[l].append(snapshotOrderedMark(forLayer: l))
        }

        defer {
            activeLayer = prevLayer
            for l in 0..<layerCount {
                guard let entryMark = orderedGroupBoundaryStacks[l].popLast() else { continue }
                guard hasEmittedSince(entryMark, forLayer: l) else { continue }
                // Materialize any pending ancestor boundaries in chronological order before this slice
                // so ungrouped prefixes & outer groups never merge across an inner group boundary.
                for ancestorMark in orderedGroupBoundaryStacks[l] {
                    flushOrderedGroupSlice(forLayer: l, upTo: ancestorMark)
                }
                flushOrderedGroupSlice(forLayer: l, upTo: entryMark)
                layerHasOrderedGroups[l] = true
                flushOrderedGroupSlice(forLayer: l, upTo: snapshotOrderedMark(forLayer: l))
            }
        }

        body()
    }

    /// Temporarily intersects `clipPt` with any active clip for ALL enclosed primitives, text, symbols, cards, and `HitRegion`s.
    @inline(__always)
    public func withClip(_ clipPt: CGRect?, _ body: () -> Void) {
        let prev = activeClipPt
        if let c = clipPt {
            if let existing = prev {
                activeClipPt = (existing.isNull || c.isNull) ? .null : existing.intersection(c)
            } else {
                activeClipPt = c
            }
        }
        defer { activeClipPt = prev }
        body()
    }

    /// Temporarily multiplies `opacity` into ALL enclosed UI rects, Liquid Glass, shadows, cards, Retina text, and SF Symbols.
    @inline(__always)
    public func withOpacity(_ alpha: Float, _ body: () -> Void) {
        let clamped = alpha.isFinite ? max(0, min(1, alpha)) : 0
        let prev = activeOpacity
        activeOpacity = prev * clamped
        defer { activeOpacity = prev }
        body()
    }

    /// Executes a sub-controller inside a single unified canvas: translates emitted geometry/glyphs/hit-regions,
    /// boosts hit-region `zOrder`, optionally remaps layers to `.shell*`, and scopes `viewportPt`.
    public func withSubCanvas(
        offsetPt: CGPoint = .zero,
        zOrderOffset: Int = 0,
        viewportOverridePt: CGSize? = nil,
        remapToShell: Bool = false,
        actionPrefix: String? = nil,
        _ body: () -> Void
    ) {
        let prevOffset = subCanvasOffsetPt
        let prevZOrder = subCanvasZOrderOffset
        let prevRemap = subCanvasRemapToShell
        let prevPrefix = subCanvasActionPrefix
        let prevViewport = viewportPt
        let prevLayer = activeLayer
        let prevClip = activeClipPt
        let prevLead = leadingSafeAreaPt
        let prevTrail = trailingSafeAreaPt
        let prevTop = topSafeAreaPt

        subCanvasOffsetPt = CGPoint(x: prevOffset.x + offsetPt.x, y: prevOffset.y + offsetPt.y)
        subCanvasZOrderOffset = prevZOrder + zOrderOffset
        subCanvasRemapToShell = prevRemap || remapToShell
        if let c = prevClip, !c.isNull, !c.isEmpty, offsetPt != .zero {
            activeClipPt = c.offsetBy(dx: -offsetPt.x, dy: -offsetPt.y)
        }
        if let actionPrefix {
            subCanvasActionPrefix = (prevPrefix ?? "") + actionPrefix
        }
        if let viewportOverridePt {
            viewportPt = viewportOverridePt
            leadingSafeAreaPt = 0
            trailingSafeAreaPt = 0
            topSafeAreaPt = 0
        }
        defer {
            subCanvasOffsetPt = prevOffset
            subCanvasZOrderOffset = prevZOrder
            subCanvasRemapToShell = prevRemap
            subCanvasActionPrefix = prevPrefix
            viewportPt = prevViewport
            activeLayer = prevLayer
            activeClipPt = prevClip
            leadingSafeAreaPt = prevLead
            trailingSafeAreaPt = prevTrail
            topSafeAreaPt = prevTop
        }
        body()
    }

    /// Executes `body` with all emitted glyphs/symbols projected in exact 3D perspective card space,
    /// matching `cardSurfaceVertex`'s exact focal length (`max(5.2 * max(halfW, halfH), 900 * scale)`)
    /// and default `maxTiltRad` (`0.085`).
    public func withCardTransform(
        inCardRect cardRectPt: CGRect,
        hoverAmount: Float,
        tiltNorm: SIMD2<Float>,
        liftScale: Float = 1.0,
        maxTiltRad: Float = 0.085,
        _ body: () -> Void
    ) {
        guard hoverAmount > 0.001 || abs(liftScale - 1.0) > 0.0005 else {
            body()
            return
        }
        let s = max(1.0, scale)
        let centerPx = SIMD2<Float>(
            Float(cardRectPt.midX + subCanvasOffsetPt.x) * s,
            Float(cardRectPt.midY + subCanvasOffsetPt.y) * s
        )
        let halfW = Float(cardRectPt.width) * 0.5 * s * liftScale
        let halfH = Float(cardRectPt.height) * 0.5 * s * liftScale
        let focalPx = max(5.2 * max(halfW, halfH), 900.0 * s)
        let tiltX = -tiltNorm.y * maxTiltRad * hoverAmount
        let tiltY =  tiltNorm.x * maxTiltRad * hoverAmount
        let prev = activeCardTransform
        activeCardTransform = Card3DTransform(
            centerPx: centerPx,
            tiltX: tiltX,
            tiltY: tiltY,
            scale: liftScale,
            focalPx: focalPx
        )
        defer { activeCardTransform = prev }
        body()
    }

    /// Scales all GPU primitives and `HitRegion`s emitted inside `body` using an `ElasticMagnification`
    /// state pivoted around `pivotPt` (defaulting to the center of `boundsPt`). Zero-cost fast path
    /// when settled at `1.0`, with zero `GlyphAtlas` churn or CoreText hinting jitter.
    public func withElasticMagnification(
        _ magnification: ElasticMagnification,
        in boundsPt: CGRect,
        pivotPt: CGPoint? = nil,
        _ body: () -> Void
    ) {
        guard magnification.isVisualTransformActive else {
            body()
            return
        }
        let pivot = pivotPt ?? CGPoint(x: boundsPt.midX, y: boundsPt.midY)
        withRigidBody(pivotPt: pivot, scale: magnification.scale, body)
    }

    /// Mirrors `rect` horizontally inside `container` (defaulting to `contentBoundsPt`) when `isRTL == true`.
    @inline(__always)
    public func rtlRect(_ rect: CGRect, in container: CGRect? = nil) -> CGRect {
        guard isRTL else { return rect }
        let bounds = container ?? contentBoundsPt
        return CGRect(
            x: bounds.maxX - (rect.maxX - bounds.minX),
            y: rect.minY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Scales a point size by the host's accessibility text scale (`1.0` at default system size).
    @inline(__always)
    public func scaledPt(_ basePt: Float) -> Float {
        basePt * textScale
    }

    /// Resolves a nominal font point size using `textScale` when `applyTextScale` is `true`
    /// (keep `atlas.systemTextScale == 1.0` when `RenderContext` owns Dynamic Type scaling).
    @inline(__always)
    private func effectiveFontSizePt(_ sizePt: CGFloat, applyTextScale: Bool) -> CGFloat {
        let safe = sizePt.isFinite ? max(1.0, sizePt) : 13.0
        return applyTextScale ? CGFloat(scaledPt(Float(safe))) : safe
    }

    /// Measures single-line text width in points, automatically applying `ctx.textScale` (matching `drawText(..., applyTextScale: true)` and `scaledPt(_:)`).
    public func measureWidth(
        _ text: String,
        role: FontRole = .regular,
        sizePt: CGFloat,
        trackingPt: Float = 0,
        applyTextScale: Bool = true
    ) -> CGFloat {
        atlas.measureWidth(text: text, role: role, sizePt: effectiveFontSizePt(sizePt, applyTextScale: applyTextScale), trackingPt: trackingPt)
    }

    /// Wraps text to `maxWidthPt`, automatically applying `ctx.textScale` (matching `drawWrappedText(..., applyTextScale: true)`).
    public func wrapLines(
        _ text: String,
        role: FontRole = .regular,
        sizePt: CGFloat,
        maxWidthPt: CGFloat,
        maxLines: Int = 0,
        trackingPt: Float = 0,
        applyTextScale: Bool = true
    ) -> [WrappedLine] {
        atlas.wrapLines(
            text: text,
            role: role,
            sizePt: effectiveFontSizePt(sizePt, applyTextScale: applyTextScale),
            maxWidthPt: maxWidthPt,
            maxLines: maxLines,
            trackingPt: trackingPt
        )
    }

    /// Computes typographic line height in points, automatically applying `ctx.textScale`.
    public func lineHeightPt(
        role: FontRole = .regular,
        sizePt: CGFloat,
        multiplier: CGFloat = 1.32,
        applyTextScale: Bool = true
    ) -> Float {
        atlas.lineHeight(role: role, sizePt: effectiveFontSizePt(sizePt, applyTextScale: applyTextScale), multiplier: multiplier)
    }

    /// Returns the exact `yPt` argument for `drawText` so the text's cap-height optical center aligns
    /// squarely with `centerYPt` across all font weights, sizes, and Dynamic Type `textScale` settings.
    public func centeredTextOriginY(
        centerYPt: CGFloat,
        role: FontRole = .regular,
        sizePt: CGFloat,
        applyTextScale: Bool = true
    ) -> Float {
        let eff = effectiveFontSizePt(sizePt, applyTextScale: applyTextScale)
        return Float(centerYPt) - atlas.centeredOriginYOffset(role: role, sizePt: eff)
    }

    /// Text-aware optical centering overload that accounts for CoreText fallback-font ascent expansion
    /// (e.g., CJK or Emoji mixed with Latin) so mixed-script buttons stay dead-center vertically.
    public func centeredTextOriginY(
        text: String,
        centerYPt: CGFloat,
        role: FontRole = .regular,
        sizePt: CGFloat,
        applyTextScale: Bool = true
    ) -> Float {
        let eff = effectiveFontSizePt(sizePt, applyTextScale: applyTextScale)
        return Float(centerYPt) - atlas.centeredOriginYOffset(text: text, role: role, sizePt: eff, scale: scale)
    }

    /// Descriptor overload of `centeredTextOriginY` for custom `FontDescriptor` typography.
    public func centeredTextOriginY(
        centerYPt: CGFloat,
        font descriptor: FontDescriptor,
        sizePt: CGFloat,
        applyTextScale: Bool = true
    ) -> Float {
        let eff = effectiveFontSizePt(sizePt, applyTextScale: applyTextScale)
        return Float(centerYPt) - atlas.centeredOriginYOffset(descriptor: descriptor, sizePt: eff)
    }

    /// Text-aware descriptor overload of `centeredTextOriginY` for mixed-script/emoji runs.
    public func centeredTextOriginY(
        text: String,
        centerYPt: CGFloat,
        font descriptor: FontDescriptor,
        sizePt: CGFloat,
        applyTextScale: Bool = true
    ) -> Float {
        let eff = effectiveFontSizePt(sizePt, applyTextScale: applyTextScale)
        return Float(centerYPt) - atlas.centeredOriginYOffset(text: text, descriptor: descriptor, sizePt: eff, scale: scale)
    }

    /// Measures the exact rasterized point size of an SF Symbol (for pixel-accurate icon + label centering).
    public func measureSymbolSize(
        _ name: String,
        pointSize: CGFloat = 14,
        role: FontRole = .medium,
        renderingMode: CanvasSymbolRenderingMode = .monochrome
    ) -> CGSize {
        if let e = atlas.symbolEntry(name: name, pointSize: pointSize, role: role, scale: scale, renderingMode: renderingMode) {
            return CGSize(width: CGFloat(e.widthPt), height: CGFloat(e.heightPt))
        }
        return .zero
    }

    /// Solves a `FlexLayout` tree with automatic `GlyphAtlas` + `textScale` intrinsic text measurement
    /// matching `drawWrappedText` height & line-fitting metrics exactly, plus optional RTL mirroring.
    public func computeLayout(
        _ root: LayoutBox,
        in bounds: CGRect,
        isRTL: Bool = false
    ) -> ResolvedRect {
        FlexLayout.compute(root, in: bounds, isRTL: isRTL) { spec, maxWidthPt in
            let rawSize = spec.sizePt.isFinite ? max(6.0, min(512.0, spec.sizePt)) : 13.0
            let size = CGFloat(rawSize)
            let effSizePt = self.effectiveFontSizePt(size, applyTextScale: spec.applyTextScale)
            let mult = CGFloat(spec.lineHeightMultiplier.isFinite ? max(0.8, min(3.0, spec.lineHeightMultiplier)) : 1.24)
            let safeTrack: Float = spec.trackingPt.isFinite ? max(-100, min(100, spec.trackingPt)) : 0
            let defaultSpacing: Float = (spec.maxLines == 1) ? 0 : 3
            let spacing: Float = {
                guard let explicit = spec.lineSpacingPt, explicit.isFinite else { return defaultSpacing }
                return max(0, explicit)
            }()
            let baseLineH: Float = spec.applyTextScale
                ? self.atlas.lineHeight(role: spec.role, sizePt: effSizePt, multiplier: mult)
                : Float(effSizePt * mult)

            // Empty text reserves zero height and zero lines (matching drawWrappedText)
            guard !spec.text.isEmpty else {
                return LayoutTextMeasurement(sizePt: .zero, lines: [], lineHeightPt: baseLineH)
            }

            let clampedMaxW = CGFloat(max(1.0, min(1_000_000.0, maxWidthPt.isFinite ? maxWidthPt : 1_000_000.0)))
            let lines = self.atlas.wrapLines(
                text: spec.text,
                role: spec.role,
                sizePt: effSizePt,
                maxWidthPt: clampedMaxW,
                maxLines: max(0, spec.maxLines),
                trackingPt: safeTrack
            )
            var maxLineW: CGFloat = 0
            for line in lines {
                let lw = self.atlas.measureWidth(text: line.text, role: spec.role, sizePt: effSizePt, trackingPt: safeTrack)
                if lw > maxLineW { maxLineW = lw }
            }
            let n = lines.count
            let totalH = n > 0
                ? (CGFloat(n) * CGFloat(baseLineH) + CGFloat(max(0, n - 1)) * CGFloat(spacing))
                : 0
            return LayoutTextMeasurement(
                sizePt: CGSize(width: min(clampedMaxW, maxLineW), height: totalH),
                lines: lines,
                lineHeightPt: baseLineH
            )
        }
    }

    /// Builds a focus-ring `UIInstanceGPU` for `rectPt` without mutating `RenderContext` (used by both `drawFocusRing` and idempotent `finishScene()`).
    private func makeFocusRingInstance(
        around rectPt: CGRect,
        cornerRadiusPt: Float?,
        color: SIMD4<Float>?,
        clipPt: CGRect?,
        applySubCanvasOffset: Bool
    ) -> UIInstanceGPU? {
        guard rectPt.width.isFinite, rectPt.height.isFinite, rectPt.width > 1, rectPt.height > 1 else { return nil }
        let maxR = Float(min(rectPt.width, rectPt.height)) * 0.5
        let rawBase = cornerRadiusPt ?? min(maxR, themeRadius(8))
        let baseR = min(maxR, max(0, rawBase.isFinite ? rawBase : 0))
        let ringColor = color ?? defaultFocusRingColor
        let expanded = rectPt.insetBy(dx: -2.5, dy: -2.5)
        let effRect = applySubCanvasOffset ? expanded : expanded.offsetBy(dx: -subCanvasOffsetPt.x, dy: -subCanvasOffsetPt.y)
        let effClip = applySubCanvasOffset ? clipPt : clipPt.map { $0.isNull || $0.isEmpty ? $0 : $0.offsetBy(dx: -subCanvasOffsetPt.x, dy: -subCanvasOffsetPt.y) }
        return UIInstanceGPU(
            rect: toPx(effRect),
            clipRect: toClipPx(effClip),
            fillColor: .zero,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: ringColor,
            params0: SIMD4<Float>((baseR + 2.5) * scale, 2.5 * scale, 0.0, 1.0),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, 0.0, time, scale),
            params2: SIMD4<Float>(1.0, 0.0, 0.0, 1.0)
        )
    }

    /// Emits a calibrated continuous-corner keyboard focus ring outside `rectPt`.
    public func drawFocusRing(
        around rectPt: CGRect,
        cornerRadiusPt: Float? = nil,
        color: SIMD4<Float>? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard let inst = makeFocusRingInstance(
            around: rectPt,
            cornerRadiusPt: cornerRadiusPt,
            color: color,
            clipPt: clipPt,
            applySubCanvasOffset: true
        ) else { return }
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: defaultFocusRingLayer))
    }

    /// Convenience wrapper over `setScrollEdgePocket` with Apple's smoothstep engagement ramp over `rampDistancePt`.
    /// Set `floatingSidebar: true` on macOS 26 Tahoe floating-sidebar windows so the pocket spans edge-to-edge
    /// cleanly behind the inset floating sidebar without a vertical seam unless `leadingInsetPt` is passed explicitly.
    public func configureTopScrollEdgeEffect(
        scrollOffsetY: CGFloat,
        barHeightPt: CGFloat = 52,
        rampDistancePt: CGFloat = 28,
        leadingInsetPt: CGFloat? = nil,
        trailingInsetPt: CGFloat? = nil,
        horizontalFeatherPt: Float = 16.0,
        floatingSidebar: Bool = false,
        tintColor: SIMD4<Float>? = nil,
        isLightModeOverride: Bool? = nil,
        placement: ScrollEdgePocketPlacement = .beforeGlassChrome
    ) {
        didConfigureScrollEdgeEffect = true
        let clampedRamp = max(1, rampDistancePt)
        let raw = Float(max(0, min(1, scrollOffsetY / clampedRamp)))
        let intensity = raw * raw * (3 - 2 * raw)
        guard intensity > 0.001, barHeightPt > 1 else {
            scrollEdgePocket = nil
            scrollEdgePockets.removeAll { $0.edge == .top && $0.placement == placement }
            return
        }
        let resolvedLeading = leadingInsetPt ?? (floatingSidebar ? 0 : leadingSafeAreaPt)
        setScrollEdgePocket(
            barHeightPt: Float(barHeightPt),
            pocketExtentPt: Float(barHeightPt) + 16,
            leadingInsetPt: Float(resolvedLeading),
            trailingInsetPt: Float(trailingInsetPt ?? trailingSafeAreaPt),
            intensity: intensity,
            horizontalFeatherPt: horizontalFeatherPt,
            tintColor: tintColor,
            isLightModeOverride: isLightModeOverride,
            placement: placement
        )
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

    private func refreshResolvedPalette(updateBackdropAndClear: Bool) {
        let base = activeStyleTransform?.resolvePalette(
            isLight: hostIsLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        ) ?? theme.resolvePalette(
            isLight: hostIsLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        let shouldApplySysAccent = (activeStyleTransform == nil && theme.respectsSystemAccent)
        self.palette = shouldApplySysAccent ? applySystemAccentIfNeeded(to: base) : base
        if behindWindowLuma == nil && !hasExplicitAdaptiveGlassPolarity {
            self.adaptiveGlassIsLight = self.palette.isLight
        }
        if updateBackdropAndClear {
            backdrop.baseColor = palette.canvasBg
            if activeStyleTransform == nil, theme.accentOverride != nil {
                let acc = palette.accent
                let bg = palette.canvasBg
                if palette.isLight {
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
            clearColor = palette.canvasBg
        }
    }

    /// Dynamically updates the optional `RenderStyleTransform` inside a frame before emitting UI geometry,
    /// refreshing the resolved palette and backdrop custom uniforms.
    @_spi(ZeroKitGPU) public func setStyleTransform(_ transform: (any RenderStyleTransform)?) {
        self.styleTransform = transform
        refreshResolvedPalette(updateBackdropAndClear: true)
        let auxParams = transform?.shaderAuxParams ?? .zero
        backdropAuxParams = auxParams
    }

    /// Temporarily suspends any active `RenderStyleTransform` for enclosed UI draw calls,
    /// restoring the active `theme` palette inside `body`.
    @_spi(ZeroKitGPU) public func withoutStyleTransform(_ body: () -> Void) {
        let prevSuspended = self.styleTransformSuspended
        let prevPalette = self.palette
        self.styleTransformSuspended = true
        refreshResolvedPalette(updateBackdropAndClear: false)
        defer {
            self.styleTransformSuspended = prevSuspended
            self.palette = prevPalette
        }
        body()
    }

    /// Resolves text selection highlight styling, delegating to `styleTransform` if active.
    public func textSelectionStyle(isOverlay: Bool = false) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool) {
        if let st = activeStyleTransform {
            return st.textSelectionStyle(palette: palette, isLightMode: hostIsLightMode, isOverlay: isOverlay)
        }
        return (SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, palette.isLight ? 0.24 : 0.34), 3.0, false)
    }

    /// Optional host callback invoked immediately before `finishScene()` finalizes the immutable `RenderScene`.
    public var onBeforeFinishScene: ((RenderContext) -> Void)?

    public func finishScene() -> RenderScene {
        onBeforeFinishScene?(self)
        var outLayerUI = layerUI
        var outLayerUIVibrancy = layerUIVibrancy
        if drawsDefaultFocusRing {
            let minModalZ = activeModalMinZOrder
            for r in hitRegions where r.isFocused && r.isEnabled && r.isInteractive && !r.suppressDefaultFocusRing && r.bodyScale > 0.001 {
                if let minModalZ, r.zOrder < minModalZ { continue }
                let targetRect = (abs(r.bodyAngleRad) > 1e-5 || abs(r.bodyScale - 1.0) > 1e-4 || r.localClipRectPt != nil) ? r.screenBoundingRectPt : r.rectPt
                guard targetRect.width > 1 && targetRect.height > 1 else { continue }
                if let clip = r.clipRectPt {
                    let visible = targetRect.intersection(clip)
                    if visible.isNull || visible.width <= 1 || visible.height <= 1 { continue }
                }
                if let inst = makeFocusRingInstance(
                    around: targetRect,
                    cornerRadiusPt: r.focusRingCornerRadiusPt,
                    color: focusRingColor,
                    clipPt: r.clipRectPt,
                    applySubCanvasOffset: false
                ) {
                    let layerIdx = (r.focusRingLayer ?? defaultFocusRingLayer).rawValue
                    outLayerUI[layerIdx].append(inst)
                    outLayerUIVibrancy[layerIdx].append(.none)
                }
            }
        }
        var outLayerOrderedGroups = layerOrderedGroups
        for l in 0..<outLayerUI.count where layerHasOrderedGroups[l] {
            if let trailing = makeOrderedSlice(
                layerIdx: l,
                uiStart: orderedGroupUICursors[l], uiEnd: outLayerUI[l].count,
                cardStart: orderedGroupCardCursors[l], cardEnd: layerCards[l].count,
                glyphStarts: orderedGroupGlyphCursors[l], glyphEnds: layerGlyphs[l].map(\.count),
                vlStarts: orderedGroupVLCursors[l], vlEnds: layerVibrantLighterGlyphs[l].map(\.count),
                vdStarts: orderedGroupVDCursors[l], vdEnds: layerVibrantDarkerGlyphs[l].map(\.count)
            ) {
                outLayerOrderedGroups[l].append(trailing)
            }
        }
        let pxW = max(1.0, Float(viewportPt.width) * scale)
        let pxH = max(1.0, Float(viewportPt.height) * scale)
        let bands = Self.mergedGlassBands(rawGlassRectsPx, viewportPx: SIMD2<Float>(pxW, pxH), maxBands: 24)
        let sumPages: ([[[GlyphInstanceGPU]]]) -> Int = { layers in
            layers.reduce(0) { acc, pages in acc + pages.reduce(0) { $0 + $1.count } }
        }
        let totalUI = outLayerUI.reduce(0) { $0 + $1.count }
        let totalCardCount = layerCards.reduce(0) { $0 + $1.count }
        let totalGlyphs = sumPages(layerGlyphs) + sumPages(layerVibrantLighterGlyphs) + sumPages(layerVibrantDarkerGlyphs)
        // Derive sharp `sceneTex` demand strictly from surviving post-blur instances using each mode's
        // exact shader sampling threshold (Modes 4 & 10 only sample `sceneTex` when `effBlurR < 0.25`,
        // i.e. `userFrost < 0.125`, avoiding 33–67 MiB allocations for default frosted `0.18` fields/metaballs).
        var resolvedNeedsSharpSceneTex = false
        if externalGlassBackdropTexture != nil {
            outerSharpCheck: for l in RenderLayer.glassChrome.rawValue..<outLayerUI.count {
                for inst in outLayerUI[l] {
                    let mode = inst.params0.z
                    if (mode > 6.5 && mode < 7.5)
                        || (mode > 8.5 && mode < 9.5)
                        || (mode > 11.5 && inst.params1.x < 2.0)
                        || (((mode > 3.5 && mode < 4.5) || (mode > 9.5 && mode < 10.5)) && inst.fillColor.w < 0.125) {
                        resolvedNeedsSharpSceneTex = true
                        break outerSharpCheck
                    }
                }
            }
        }
        // Finalize degenerate rigid-body scales ONLY after all nested `withRigidBody` blocks complete
        // so intermediate scales (e.g. 0.02 * 0.02 * 2500 == 1.0) compose identically to GPU transforms,
        // while truly collapsed final scales (<= 0.001) normalize cleanly to 0.0.
        for i in hitRegions.indices where hitRegions[i].bodyScale <= 0.001 {
            hitRegions[i].bodyScale = 0.0
        }
        for i in suppressedHitRegions.indices where suppressedHitRegions[i].bodyScale <= 0.001 {
            suppressedHitRegions[i].bodyScale = 0.0
        }
        for i in inspectorRedactedRegions.indices where inspectorRedactedRegions[i].bodyScale <= 0.001 {
            inspectorRedactedRegions[i].bodyScale = 0.0
        }
        let redactedRects: [CGRect] = inspectorRedactedRegions.compactMap { r in
            let target = r.conservativeRedactionRectPt
            guard !target.isNull, !target.isEmpty,
                  target.minX.isFinite, target.minY.isFinite, target.width.isFinite, target.height.isFinite,
                  target.width > 0, target.height > 0 else { return nil }
            return target
        }
        var backdropGPU = BackdropUniformsGPU()
        backdropGPU.resolution = SIMD2<Float>(Float(viewportPt.width) * scale, Float(viewportPt.height) * scale)
        backdropGPU.time = time
        backdropGPU.lightMode = palette.isLight ? 1.0 : 0.0
        backdropGPU.style = backdrop.style.rawValue
        backdropGPU.intensity = backdrop.intensity
        backdropGPU.pad0 = backdropAuxParams.x
        backdropGPU.pad1 = backdropAuxParams.y
        backdropGPU.baseColor = backdrop.baseColor
        backdropGPU.accentA = backdrop.accentA
        backdropGPU.accentB = backdrop.accentB
        return RenderScene(
            viewportPt: viewportPt,
            scale: scale,
            isLightMode: palette.isLight,
            hostIsLightMode: hostIsLightMode,
            hasStyleTransform: activeStyleTransform != nil,
            styleAuxParams: styleTransform?.shaderAuxParams ?? .zero,
            allowFastSolidUIPath: (activeStyleTransform == nil),
            backdropConfig: backdrop,
            backdrop: backdropGPU,
            aurora: aurora,
            clearColor: clearColor,
            layerUI: outLayerUI,
            layerUIVibrancy: outLayerUIVibrancy,
            layerCards: layerCards,
            layerGlyphs: layerGlyphs,
            layerVibrantLighterGlyphs: layerVibrantLighterGlyphs,
            layerVibrantDarkerGlyphs: layerVibrantDarkerGlyphs,
            layerOrderedGroups: outLayerOrderedGroups,
            cachedTotalUIInstances: totalUI,
            cachedTotalCards: totalCardCount,
            cachedTotalGlyphQuads: totalGlyphs,
            glassBandsPx: bands,
            cutouts: cutouts,
            scrollEdgePocket: scrollEdgePocket,
            scrollEdgePockets: scrollEdgePockets,
            liftLenses: liftLenses,
            stage3D: stage3D,
            liquidField: liquidField,
            liquidFields: liquidFields,
            hitRegions: hitRegions,
            axContainers: axContainers,
            scrollZones: scrollZones,
            scrollbars: scrollbars,
            namedRectsPt: namedRectsPt,
            isAnimating: isAnimating,
            compositePromotedCardIntoBlurPyramid: compositePromotedCardIntoBlurPyramid,
            hasInFlightTextureLoads: hasInFlightTextureLoads,
            skipDefaultBackdrop: skipDefaultBackdrop,
            externalGlassBackdropTexture: externalGlassBackdropTexture,
            externalGlassBackdropSizePx: externalGlassBackdropSizePx,
            externalGlassBackdropOffsetPx: externalGlassBackdropOffsetPx,
            externalGlassBackdropScale: externalGlassBackdropScale,
            externalGlassBackdropOpaqueFallbackRGB: externalGlassBackdropOpaqueFallbackRGB,
            requiresOffscreenSceneTexture: requiresOffscreenSceneTexture,
            needsSharpSceneTexture: resolvedNeedsSharpSceneTex,
            atlasGeneration: atlas.generation,
            userPayload: userPayload,
            retainedFrameRefs: retainedFrameRefs,
            inspectorRedactedRectsPt: redactedRects,
            inspectorRedactedRegionIDs: sensitiveRegionIDs,
            suppressedHitRegions: suppressedHitRegions
        )
    }

    /// Releases strong references to per-frame card textures, `retainedFrameRefs`, `userPayload`,
    /// and external backdrop textures after `finishScene()` so aborted or idle frames never pin
    /// `IOSurface` / `CVMetalTexture` backing objects on `RenderContext`.
    public func releaseFrameResources() {
        for i in 0..<layerCards.count {
            layerCards[i].removeAll(keepingCapacity: true)
        }
        retainedFrameRefs.removeAll(keepingCapacity: true)
        userPayload = nil
        externalGlassBackdropTexture = nil
    }

    // MARK: - Registration Helpers

    public func recordNamedRect(_ name: String, rectPt: CGRect) {
        namedRectsPt[name] = rectPt
    }

    public var currentHitRegions: [HitRegion] { hitRegions }

    private var suppressHitsDepth: Int = 0

    internal var isHitsSuppressed: Bool { suppressHitsDepth > 0 }

    /// Executes `body` while suppressing all `registerHit` emissions (e.g. during modal/popover exit fades
    /// so dismissing overlays can animate visually at 120 Hz without intercepting pointer clicks or focus).
    public func withHitsDisabled(_ body: () -> Void) {
        suppressHitsDepth += 1
        defer { suppressHitsDepth = max(0, suppressHitsDepth - 1) }
        body()
    }

    public func registerHit(_ region: HitRegion) {
        let effectiveClip: CGRect?
        if let activeClip = activeClipPt {
            if let regClip = region.clipRectPt {
                effectiveClip = (activeClip.isNull || regClip.isNull) ? .null : activeClip.intersection(regClip)
            } else {
                effectiveClip = activeClip
            }
        } else {
            effectiveClip = region.clipRectPt
        }
        let capturedFocusLayer: RenderLayer? = region.focusRingLayer.map { resolvedLayer($0, defaultLayer: defaultFocusRingLayer) }
            ?? (subCanvasRemapToShell ? resolvedLayer(defaultFocusRingLayer, defaultLayer: defaultFocusRingLayer) : nil)
        let suppressRing = region.suppressDefaultFocusRing || activeOpacity <= 0.002
        let resolvedRegion: HitRegion
        if subCanvasOffsetPt == .zero && subCanvasZOrderOffset == 0 && subCanvasActionPrefix == nil && capturedFocusLayer == region.focusRingLayer && effectiveClip == region.clipRectPt && suppressRing == region.suppressDefaultFocusRing {
            resolvedRegion = region
        } else {
            let dx = subCanvasOffsetPt.x
            let dy = subCanvasOffsetPt.y
            let translatedRect = region.rectPt.offsetBy(dx: dx, dy: dy)
            let translatedClip = effectiveClip.map { $0.isNull || $0.isEmpty ? $0 : $0.offsetBy(dx: dx, dy: dy) }
            let translatedLocalClip = region.localClipRectPt.map { $0.isNull || $0.isEmpty ? $0 : $0.offsetBy(dx: dx, dy: dy) }
            let p = subCanvasActionPrefix ?? ""
            resolvedRegion = HitRegion(
                id: p.isEmpty ? region.id : (p + region.id),
                actionID: p.isEmpty ? region.actionID : (p + region.actionID),
                rectPt: translatedRect,
                clipRectPt: translatedClip,
                zOrder: region.zOrder + subCanvasZOrderOffset,
                role: region.role,
                label: region.label,
                value: region.value,
                help: region.help,
                groupID: region.groupID.map { p.isEmpty ? $0 : (p + $0) },
                isSelected: region.isSelected,
                isFocused: region.isFocused,
                isEnabled: region.isEnabled,
                isInteractive: region.isInteractive,
                supportsContextMenu: region.supportsContextMenu,
                supportsHoverPromotion: region.supportsHoverPromotion,
                cursor: region.cursor,
                carouselSectionID: region.carouselSectionID,
                roleDescription: region.roleDescription,
                bodyPivotPt: CGPoint(x: region.bodyPivotPt.x + dx, y: region.bodyPivotPt.y + dy),
                bodyAngleRad: region.bodyAngleRad,
                bodyScale: region.bodyScale,
                localClipRectPt: translatedLocalClip,
                focusRingCornerRadiusPt: region.focusRingCornerRadiusPt,
                suppressDefaultFocusRing: suppressRing,
                focusRingLayer: capturedFocusLayer,
                focusGroupID: region.focusGroupID.map { p.isEmpty ? $0 : (p + $0) },
                numericValue: region.numericValue,
                numericRange: region.numericRange,
                isExpanded: region.isExpanded,
                isInvalid: region.isInvalid,
                isSecure: region.isSecure,
                redactInInspector: region.redactInInspector
            )
        }
        // Track sensitive region IDs & `redactInInspector` geometry even during `withHitsDisabled`
        // dismissal animations so visual inspector captures and click refusal guards stay fail-closed.
        if resolvedRegion.isSecure || resolvedRegion.redactInInspector {
            sensitiveRegionIDs.insert(resolvedRegion.id)
            sensitiveRegionIDs.insert(resolvedRegion.actionID)
        }
        if (resolvedRegion.isSecure || resolvedRegion.redactInInspector) && activeOpacity > 0.002 {
            inspectorRedactedRegions.append(resolvedRegion)
        }
        guard suppressHitsDepth == 0 else {
            if activeOpacity > 0.002 {
                suppressedHitRegions.append(resolvedRegion)
            }
            return
        }
        hitRegions.append(resolvedRegion)
    }

    public func registerAXContainer(_ container: AXContainer) {
        if subCanvasOffsetPt == .zero && subCanvasActionPrefix == nil {
            axContainers.append(container)
            return
        }
        let dx = subCanvasOffsetPt.x
        let dy = subCanvasOffsetPt.y
        let p = subCanvasActionPrefix ?? ""
        axContainers.append(AXContainer(
            id: p.isEmpty ? container.id : (p + container.id),
            rectPt: container.rectPt.offsetBy(dx: dx, dy: dy),
            clipRectPt: container.clipRectPt.map { $0.isNull || $0.isEmpty ? $0 : $0.offsetBy(dx: dx, dy: dy) },
            role: container.role,
            label: container.label
        ))
    }

    public func registerScrollbar(_ geom: ScrollbarGeometry) {
        scrollbars[geom.id] = geom
    }

    public func registerScrollZone(id: String, rectPt: CGRect, isHorizontal: Bool = false) {
        let p = subCanvasActionPrefix ?? ""
        let shifted = (subCanvasOffsetPt == .zero) ? rectPt : rectPt.offsetBy(dx: subCanvasOffsetPt.x, dy: subCanvasOffsetPt.y)
        scrollZones.append(ScrollZone(
            id: p.isEmpty ? id : (p + id),
            rectPt: shifted,
            isHorizontal: isHorizontal
        ))
    }

    /// Draggable macOS-style overlay scrollbar knob handle rendered directly on GPU.
    /// When `id` is supplied, registers `ScrollbarGeometry` on `RenderScene.scrollbars` for 1:1 drag scrubbing.
    public func scrollbar(
        id: String? = nil,
        trackRect: CGRect,
        contentExtent: Float,
        viewportExtent: Float,
        scrollOffset: Float,
        isHorizontal: Bool = false,
        isHovered: Bool = false,
        isDragging: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .overlay
    ) {
        let maxOff = contentExtent - viewportExtent
        guard maxOff > 1, contentExtent > 1 else { return }
        let ratio = max(0.05, min(1.0, viewportExtent / contentExtent))
        let frac = max(0, min(1, scrollOffset / maxOff))
        let active = isHovered || isDragging
        let trackFill = palette.isLight
            ? SIMD4<Float>(0.08, 0.10, 0.14, active ? 0.10 : 0.04)
            : SIMD4<Float>(1.0, 1.0, 1.0, active ? 0.10 : 0.04)
        let thumbColor: SIMD4<Float>
        if isDragging {
            thumbColor = palette.isLight
                ? SIMD4<Float>(0.10, 0.12, 0.18, 0.72)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.72)
        } else if isHovered {
            thumbColor = palette.isLight
                ? SIMD4<Float>(0.10, 0.12, 0.18, 0.54)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.52)
        } else {
            thumbColor = palette.isLight
                ? SIMD4<Float>(0.10, 0.12, 0.16, 0.36)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.34)
        }

        let thick: CGFloat = active ? 9.0 : 7.0
        let thumbRect: CGRect
        let visualTrack: CGRect
        let hitRect: CGRect
        if isHorizontal {
            visualTrack = CGRect(x: trackRect.minX, y: trackRect.maxY - thick, width: trackRect.width, height: thick)
            let thumbW = max(34, Float(visualTrack.width) * ratio)
            let travel = max(0, Float(visualTrack.width) - thumbW)
            thumbRect = CGRect(x: visualTrack.minX + CGFloat(travel * frac), y: visualTrack.minY, width: CGFloat(thumbW), height: thick)
            hitRect = CGRect(x: visualTrack.minX - 2, y: visualTrack.maxY - 16, width: visualTrack.width + 4, height: 18)
        } else {
            visualTrack = CGRect(x: trackRect.maxX - thick, y: trackRect.minY, width: thick, height: trackRect.height)
            let thumbH = max(34, Float(visualTrack.height) * ratio)
            let travel = max(0, Float(visualTrack.height) - thumbH)
            thumbRect = CGRect(x: visualTrack.minX, y: visualTrack.minY + CGFloat(travel * frac), width: thick, height: CGFloat(thumbH))
            hitRect = CGRect(x: visualTrack.maxX - 16, y: visualTrack.minY - 2, width: 18, height: visualTrack.height + 4)
        }

        addRect(visualTrack, radiusPt: Float(thick * 0.5), fill: trackFill, clipPt: clipPt, layer: layer)
        addRect(thumbRect, radiusPt: Float(thick * 0.5), fill: thumbColor, border: SIMD4<Float>(1, 1, 1, active ? 0.25 : 0.10), borderWidthPt: 0.5, clipPt: clipPt, layer: layer)

        if let id {
            registerScrollbar(ScrollbarGeometry(
                id: id,
                trackRectPt: visualTrack,
                thumbRectPt: thumbRect,
                hitRectPt: hitRect,
                maxOffset: maxOff,
                isHorizontal: isHorizontal
            ))
            registerHit(HitRegion(id: id, rectPt: hitRect, clipRectPt: clipPt, zOrder: 160, role: .button, label: isHorizontal ? "Horizontal Scrollbar" : "Vertical Scrollbar"))
        }
    }

    @inline(__always)
    public func toPx(_ r: CGRect) -> SIMD4<Float> {
        SIMD4<Float>(
            Float(r.origin.x + subCanvasOffsetPt.x) * scale,
            Float(r.origin.y + subCanvasOffsetPt.y) * scale,
            Float(r.size.width) * scale,
            Float(r.size.height) * scale
        )
    }

    @inline(__always)
    public func localToPx(_ r: CGRect) -> SIMD4<Float> {
        SIMD4<Float>(
            Float(r.origin.x) * scale,
            Float(r.origin.y) * scale,
            Float(r.size.width) * scale,
            Float(r.size.height) * scale
        )
    }

    @inline(__always)
    private func effectiveClipPt(_ clipPt: CGRect?) -> CGRect? {
        switch (activeClipPt, clipPt) {
        case (nil, nil): return nil
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (let a?, let b?):
            if a.isNull || b.isNull { return .null }
            return a.intersection(b)
        }
    }

    @inline(__always)
    public func toClipPx(_ clipPt: CGRect?) -> SIMD4<Float> {
        guard let c = effectiveClipPt(clipPt) else { return .zero }
        // CRITICAL: A non-nil empty/null clip rect (e.g. from `cardRect.intersection(viewport)` when scrolled offscreen)
        // MUST reject all fragments rather than collapsing to `.zero` (which the shader treats as unclipped!).
        if c.isNull || c.isEmpty || c.width <= 0 || c.height <= 0 {
            return SIMD4<Float>(-1_000_000, -1_000_000, 1, 1)
        }
        return toPx(c)
    }

    // MARK: - Primitives: Solid, Gradient, Liquid Glass, Sky Smoke, Analytical Shadow

    /// Temporarily overrides `increaseContrast` & `reduceTransparency` (and resolved `palette`) for a scoped sub-pass.
    public func withAccessibilityOverrides(increaseContrast: Bool, reduceTransparency: Bool, _ body: () -> Void) {
        let prevC = self.increaseContrast
        let prevT = self.reduceTransparency
        let prevP = self.palette
        self.increaseContrast = increaseContrast
        self.reduceTransparency = reduceTransparency
        let basePalette = activeStyleTransform?.resolvePalette(
            isLight: hostIsLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        ) ?? theme.resolvePalette(
            isLight: hostIsLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        let shouldApplySysAccent = (activeStyleTransform == nil && theme.respectsSystemAccent)
        self.palette = shouldApplySysAccent ? applySystemAccentIfNeeded(to: basePalette) : basePalette
        defer {
            self.increaseContrast = prevC
            self.reduceTransparency = prevT
            self.palette = prevP
        }
        body()
    }

    /// Applies a 2D similarity transform (translation + rotation + uniform GPU scale around `pivotPt`)
    /// to ALL GPU primitives (UI rects, Liquid Glass, shadows, cards, Retina glyphs) AND clickable
    /// `HitRegion`s emitted inside `body`, keeping live UI components 100% interactive with zero
    /// `GlyphAtlas` size-churn or CoreText hinting jitter.
    public func withRigidBody(
        offsetPt: CGPoint = .zero,
        pivotPt: CGPoint,
        angleRad: Float = 0,
        scale rigidScale: Float = 1.0,
        _ body: () -> Void
    ) {
        let safeScale: Float = rigidScale.isFinite ? max(0, rigidScale) : 1.0
        let hasOffset = abs(offsetPt.x) > 0.001 || abs(offsetPt.y) > 0.001
        let hasAngle = abs(angleRad) > 1e-4
        let hasScale = abs(safeScale - 1.0) > 1e-4
        guard hasOffset || hasAngle || hasScale else {
            body()
            return
        }
        let uiStarts = layerUI.map(\.count)
        let cardStarts = layerCards.map(\.count)
        let glyphStarts = layerGlyphs.map { $0.map(\.count) }
        let vlStarts = layerVibrantLighterGlyphs.map { $0.map(\.count) }
        let vdStarts = layerVibrantDarkerGlyphs.map { $0.map(\.count) }
        let savedOrderedGroupCounts = layerOrderedGroups.map(\.count)
        let savedHasOrderedGroups = layerHasOrderedGroups
        let savedOrderedUICursors = orderedGroupUICursors
        let savedOrderedCardCursors = orderedGroupCardCursors
        let savedOrderedGlyphCursors = orderedGroupGlyphCursors
        let savedOrderedVLCursors = orderedGroupVLCursors
        let savedOrderedVDCursors = orderedGroupVDCursors
        let savedBoundaryStacks = orderedGroupBoundaryStacks
        let glassStart = rawGlassRectsPx.count
        let liftLensStart = liftLenses.count
        let cutoutStart = cutouts.count
        let hitStart = hitRegions.count
        let redactedStart = inspectorRedactedRegions.count
        let suppressedStart = suppressedHitRegions.count

        // Preserve any outer scoped clip in screen space so `withClip { withRigidBody(...) { ... } }`
        // clips the transformed result accurately without rotating/scaling the outer clip box.
        let outerClipPt = activeClipPt
        let outerClipPx: SIMD4<Float> = (outerClipPt != nil) ? toClipPx(nil) : .zero
        let outerClipScreenPt: CGRect? = outerClipPt.map { c in
            if c.isNull || c.isEmpty || c.width <= 0 || c.height <= 0 { return .null }
            return (subCanvasOffsetPt == .zero) ? c : c.offsetBy(dx: subCanvasOffsetPt.x, dy: subCanvasOffsetPt.y)
        }
        activeClipPt = nil
        activeRigidBodyTransformDepth += 1
        do {
            defer {
                activeRigidBodyTransformDepth -= 1
                activeClipPt = outerClipPt
            }
            body()
        }

        // Scale <= 0.001 collapses geometry to invisible: prune emitted primitives & hits cleanly.
        if safeScale <= 0.001 {
            for l in 0..<layerUI.count {
                if layerUI[l].count > uiStarts[l] {
                    layerUI[l].removeLast(layerUI[l].count - uiStarts[l])
                    layerUIVibrancy[l].removeLast(layerUIVibrancy[l].count - uiStarts[l])
                }
                if layerCards[l].count > cardStarts[l] {
                    layerCards[l].removeLast(layerCards[l].count - cardStarts[l])
                }
                func pruneGlyphPages(_ pages: inout [[GlyphInstanceGPU]], starts: [Int]) {
                    for p in 0..<pages.count {
                        let s = p < starts.count ? starts[p] : 0
                        if pages[p].count > s {
                            pages[p].removeLast(pages[p].count - s)
                        }
                    }
                }
                pruneGlyphPages(&layerGlyphs[l], starts: glyphStarts[l])
                pruneGlyphPages(&layerVibrantLighterGlyphs[l], starts: vlStarts[l])
                pruneGlyphPages(&layerVibrantDarkerGlyphs[l], starts: vdStarts[l])
                if layerOrderedGroups[l].count > savedOrderedGroupCounts[l] {
                    layerOrderedGroups[l].removeLast(layerOrderedGroups[l].count - savedOrderedGroupCounts[l])
                }
            }
            layerHasOrderedGroups = savedHasOrderedGroups
            orderedGroupUICursors = savedOrderedUICursors
            orderedGroupCardCursors = savedOrderedCardCursors
            orderedGroupGlyphCursors = savedOrderedGlyphCursors
            orderedGroupVLCursors = savedOrderedVLCursors
            orderedGroupVDCursors = savedOrderedVDCursors
            orderedGroupBoundaryStacks = savedBoundaryStacks
            if rawGlassRectsPx.count > glassStart {
                rawGlassRectsPx.removeLast(rawGlassRectsPx.count - glassStart)
            }
            if liftLenses.count > liftLensStart {
                liftLenses.removeLast(liftLenses.count - liftLensStart)
            }
            if cutouts.count > cutoutStart {
                cutouts.removeLast(cutouts.count - cutoutStart)
            }
            if hitRegions.count > hitStart {
                hitRegions.removeLast(hitRegions.count - hitStart)
            }
            return
        }

        let dxPx = Float(offsetPt.x) * scale
        let dyPx = Float(offsetPt.y) * scale
        let newPivotScreenPt = CGPoint(
            x: pivotPt.x + offsetPt.x + subCanvasOffsetPt.x,
            y: pivotPt.y + offsetPt.y + subCanvasOffsetPt.y
        )
        let pivPx = SIMD2<Float>(Float(newPivotScreenPt.x) * scale, Float(newPivotScreenPt.y) * scale)
        let effectiveAngleRad: Float = hasAngle ? angleRad : 0
        let sinA = hasAngle ? sinf(effectiveAngleRad) : 0
        let cosA = hasAngle ? cosf(effectiveAngleRad) : 1
        let mSin = sinA * safeScale
        let mCos = cosA * safeScale
        let xf = SIMD4<Float>(pivPx.x, pivPx.y, mSin, mCos)
        let hasLinearTransform = hasAngle || hasScale

        @inline(__always)
        func composeTransform(existingXform: SIMD4<Float>) -> (dx: Float, dy: Float, xform: SIMD4<Float>) {
            let innerHasLinear = abs(existingXform.z) > 1e-5 || abs(existingXform.w - 1.0) > 1e-5
            if !innerHasLinear {
                return (dxPx, dyPx, hasLinearTransform ? xf : existingXform)
            }
            if !hasLinearTransform {
                return (dxPx, dyPx, SIMD4<Float>(existingXform.x + dxPx, existingXform.y + dyPx, existingXform.z, existingXform.w))
            }
            // Exact closed-form composition of 2D similarity transforms:
            // P_new = P2 + M2 * (P1 + d - P2), M_new = M2 * M1, rectShift = P_new - P1.
            let rx = (existingXform.x + dxPx) - pivPx.x
            let ry = (existingXform.y + dyPx) - pivPx.y
            let pNewX = pivPx.x + rx * mCos - ry * mSin
            let pNewY = pivPx.y + rx * mSin + ry * mCos
            let cNew = mCos * existingXform.w - mSin * existingXform.z
            let sNew = mSin * existingXform.w + mCos * existingXform.z
            return (pNewX - existingXform.x, pNewY - existingXform.y, SIMD4<Float>(pNewX, pNewY, sNew, cNew))
        }

        @inline(__always)
        func transformAndIntersectClipPx(_ innerClipPx: SIMD4<Float>, composedDx: Float, composedDy: Float) -> SIMD4<Float> {
            if innerClipPx.z > 0 && innerClipPx.x < -500_000 {
                return innerClipPx
            }
            if outerClipPx.z > 0 && outerClipPx.x < -500_000 {
                return outerClipPx
            }
            if innerClipPx.z > 0 && innerClipPx.w < 0 {
                // Already encoded as a local-space (pre-xform) clip from a nested rotated rigid body:
                // translate with rect.xy so it remains glued through arbitrary outer transforms.
                return SIMD4<Float>(innerClipPx.x + composedDx, innerClipPx.y + composedDy, innerClipPx.z, innerClipPx.w)
            }
            if innerClipPx.z > 0 && hasAngle {
                // Encode rotated inner clip in local (pre-xform) pixel coordinates using negative height sentinel.
                return SIMD4<Float>(innerClipPx.x + composedDx, innerClipPx.y + composedDy, innerClipPx.z, -innerClipPx.w)
            }
            var transformed: SIMD4<Float> = .zero
            if innerClipPx.z > 0 {
                let tx = innerClipPx.x + dxPx
                let ty = innerClipPx.y + dyPx
                if hasScale {
                    transformed = SIMD4<Float>(
                        pivPx.x + (tx - pivPx.x) * safeScale,
                        pivPx.y + (ty - pivPx.y) * safeScale,
                        innerClipPx.z * safeScale,
                        innerClipPx.w * safeScale
                    )
                } else {
                    transformed = SIMD4<Float>(tx, ty, innerClipPx.z, innerClipPx.w)
                }
            }
            if outerClipPx.z <= 0 {
                return transformed
            }
            if transformed.z <= 0 {
                return outerClipPx
            }
            let x0 = max(transformed.x, outerClipPx.x)
            let y0 = max(transformed.y, outerClipPx.y)
            let x1 = min(transformed.x + transformed.z, outerClipPx.x + outerClipPx.z)
            let y1 = min(transformed.y + transformed.w, outerClipPx.y + outerClipPx.w)
            if x1 <= x0 || y1 <= y0 {
                return SIMD4<Float>(-1_000_000, -1_000_000, 1, 1)
            }
            return SIMD4<Float>(x0, y0, x1 - x0, y1 - y0)
        }

        var shiftedLiquidFieldIndices = Set<Int>()
        for l in 0..<layerUI.count {
            if uiStarts[l] < layerUI[l].count {
                for i in uiStarts[l]..<layerUI[l].count {
                    let composed = composeTransform(existingXform: layerUI[l][i].xform)
                    layerUI[l][i].rect.x += composed.dx
                    layerUI[l][i].rect.y += composed.dy
                    let modeVal = layerUI[l][i].params0.z
                    if modeVal > 10.5 && modeVal < 11.5 {
                        let subMode = layerUI[l][i].params4.x
                        layerUI[l][i].params2.x += composed.dx
                        layerUI[l][i].params2.y += composed.dy
                        if subMode < 0.5 {
                            layerUI[l][i].params2.z += composed.dx
                            layerUI[l][i].params2.w += composed.dy
                        } else if subMode > 3.5 {
                            layerUI[l][i].params2.z += composed.dx
                            layerUI[l][i].params2.w += composed.dy
                            layerUI[l][i].params3.x += composed.dx
                            layerUI[l][i].params3.y += composed.dy
                            layerUI[l][i].params3.z += composed.dx
                            layerUI[l][i].params3.w += composed.dy
                        } else if subMode > 2.5 {
                            layerUI[l][i].params2.z += composed.dx
                            layerUI[l][i].params2.w += composed.dy
                            layerUI[l][i].params3.x += composed.dx
                            layerUI[l][i].params3.y += composed.dy
                        } else if subMode > 1.5 {
                            layerUI[l][i].params2.z += composed.dx
                            layerUI[l][i].params2.w += composed.dy
                            layerUI[l][i].params3.x += composed.dy
                            layerUI[l][i].params3.y += composed.dy
                            layerUI[l][i].params3.z += composed.dy
                        }
                    } else if modeVal > 3.5 && modeVal < 4.5 {
                        // Mode 4 metaball evaluates SDF in local pixel space (rect.xy + localTopLeft)
                        layerUI[l][i].params2.x += composed.dx
                        layerUI[l][i].params2.y += composed.dy
                        layerUI[l][i].params3.x += composed.dx
                        layerUI[l][i].params3.y += composed.dy
                    } else if modeVal > 9.5 && modeVal < 10.5 {
                        // Mode 10 liquid field evaluates SDF in local point space ((rect.xy + localTopLeft) / backing)
                        let fieldIdx = Int(layerUI[l][i].params2.y.rounded())
                        if fieldIdx >= 0 && fieldIdx < liquidFields.count && shiftedLiquidFieldIndices.insert(fieldIdx).inserted {
                            let shiftPtX = composed.dx / scale
                            let shiftPtY = composed.dy / scale
                            var lf = liquidFields[fieldIdx]
                            let n = Int(lf.meta.x.rounded())
                            if n > 0 { lf.shapes0.x += shiftPtX; lf.shapes0.y += shiftPtY }
                            if n > 1 { lf.shapes1.x += shiftPtX; lf.shapes1.y += shiftPtY }
                            if n > 2 { lf.shapes2.x += shiftPtX; lf.shapes2.y += shiftPtY }
                            if n > 3 { lf.shapes3.x += shiftPtX; lf.shapes3.y += shiftPtY }
                            if n > 4 { lf.shapes4.x += shiftPtX; lf.shapes4.y += shiftPtY }
                            if n > 5 { lf.shapes5.x += shiftPtX; lf.shapes5.y += shiftPtY }
                            if n > 6 { lf.shapes6.x += shiftPtX; lf.shapes6.y += shiftPtY }
                            if n > 7 { lf.shapes7.x += shiftPtX; lf.shapes7.y += shiftPtY }
                            if n > 8 { lf.shapes8.x += shiftPtX; lf.shapes8.y += shiftPtY }
                            if n > 9 { lf.shapes9.x += shiftPtX; lf.shapes9.y += shiftPtY }
                            let rN = Int(lf.meta.w.rounded())
                            if rN > 0 { lf.ripple0.x += shiftPtX; lf.ripple0.y += shiftPtY }
                            if rN > 1 { lf.ripple1.x += shiftPtX; lf.ripple1.y += shiftPtY }
                            if rN > 2 { lf.ripple2.x += shiftPtX; lf.ripple2.y += shiftPtY }
                            liquidFields[fieldIdx] = lf
                            if fieldIdx == 0 { self.liquidField = lf }
                        }
                    }
                    layerUI[l][i].xform = composed.xform
                    layerUI[l][i].clipRect = transformAndIntersectClipPx(layerUI[l][i].clipRect, composedDx: composed.dx, composedDy: composed.dy)
                }
            }
            if cardStarts[l] < layerCards[l].count {
                for i in cardStarts[l]..<layerCards[l].count {
                    var inst = layerCards[l][i].instance
                    let composed = composeTransform(existingXform: inst.xform)
                    inst.rect.x += composed.dx
                    inst.rect.y += composed.dy
                    inst.xform = composed.xform
                    inst.clipRect = transformAndIntersectClipPx(inst.clipRect, composedDx: composed.dx, composedDy: composed.dy)
                    let cmd = layerCards[l][i]
                    layerCards[l][i] = CardDrawCommand(
                        instance: inst,
                        rgbaTexture: cmd.rgbaTexture,
                        videoYTexture: cmd.videoYTexture,
                        videoCbCrTexture: cmd.videoCbCrTexture,
                        retainedRefs: cmd.retainedRefs
                    )
                }
            }
            func transformGlyphPages(_ pages: inout [[GlyphInstanceGPU]], starts: [Int]) {
                for p in 0..<pages.count {
                    let s = p < starts.count ? starts[p] : 0
                    if s < pages[p].count {
                        for i in s..<pages[p].count {
                            let composed = composeTransform(existingXform: pages[p][i].xform)
                            pages[p][i].rect.x += composed.dx
                            pages[p][i].rect.y += composed.dy
                            pages[p][i].xform = composed.xform
                            pages[p][i].clipRect = transformAndIntersectClipPx(pages[p][i].clipRect, composedDx: composed.dx, composedDy: composed.dy)
                        }
                    }
                }
            }
            transformGlyphPages(&layerGlyphs[l], starts: glyphStarts[l])
            transformGlyphPages(&layerVibrantLighterGlyphs[l], starts: vlStarts[l])
            transformGlyphPages(&layerVibrantDarkerGlyphs[l], starts: vdStarts[l])
        }

        if glassStart < rawGlassRectsPx.count {
            for i in glassStart..<rawGlassRectsPx.count {
                var r = rawGlassRectsPx[i]
                r.x += dxPx
                r.y += dyPx
                if hasLinearTransform {
                    // Expand/scale AABB so blur pyramid covers exact scaled/rotated glass bounds
                    let cx = r.x + r.z * 0.5
                    let cy = r.y + r.w * 0.5
                    let rdx = cx - pivPx.x
                    let rdy = cy - pivPx.y
                    let ncx = pivPx.x + rdx * mCos - rdy * mSin
                    let ncy = pivPx.y + rdx * mSin + rdy * mCos
                    let bw = abs(r.z * mCos) + abs(r.w * mSin)
                    let bh = abs(r.z * mSin) + abs(r.w * mCos)
                    r = SIMD4<Float>(ncx - bw * 0.5, ncy - bh * 0.5, bw, bh)
                }
                rawGlassRectsPx[i] = r
            }
        }

        if liftLensStart < liftLenses.count {
            for i in liftLensStart..<liftLenses.count {
                let rec = liftLenses[i]
                var r = rec.roiRectPx
                r.x += dxPx
                r.y += dyPx
                if hasLinearTransform {
                    let cx = r.x + r.z * 0.5
                    let cy = r.y + r.w * 0.5
                    let rdx = cx - pivPx.x
                    let rdy = cy - pivPx.y
                    let ncx = pivPx.x + rdx * mCos - rdy * mSin
                    let ncy = pivPx.y + rdx * mSin + rdy * mCos
                    let bw = abs(r.z * mCos) + abs(r.w * mSin)
                    let bh = abs(r.z * mSin) + abs(r.w * mCos)
                    r = SIMD4<Float>(ncx - bw * 0.5, ncy - bh * 0.5, bw, bh)
                }
                liftLenses[i] = LiftLensRecord(
                    hostLayer: rec.hostLayer,
                    lensUIIndices: rec.lensUIIndices,
                    excludeFromSnapshotUIIndices: rec.excludeFromSnapshotUIIndices,
                    roiRectPx: r
                )
            }
        }

        if cutoutStart < cutouts.count {
            for i in cutoutStart..<cutouts.count {
                let c = cutouts[i]
                var r = c.rectPx
                r.x += dxPx
                r.y += dyPx
                if hasLinearTransform {
                    let cx = r.x + r.z * 0.5
                    let cy = r.y + r.w * 0.5
                    let rdx = cx - pivPx.x
                    let rdy = cy - pivPx.y
                    let ncx = pivPx.x + rdx * mCos - rdy * mSin
                    let ncy = pivPx.y + rdx * mSin + rdy * mCos
                    let bw = abs(r.z * mCos) + abs(r.w * mSin)
                    let bh = abs(r.z * mSin) + abs(r.w * mCos)
                    r = SIMD4<Float>(ncx - bw * 0.5, ncy - bh * 0.5, bw, bh)
                }
                cutouts[i] = BehindWindowCutout(
                    rectPx: r,
                    radiusPx: c.radiusPx * safeScale,
                    opacity: c.opacity,
                    bottomFadePx: c.bottomFadePx * safeScale,
                    bottomCutoffPx: c.bottomCutoffPx * safeScale
                )
            }
        }

        if hitStart < hitRegions.count || redactedStart < inspectorRedactedRegions.count || suppressedStart < suppressedHitRegions.count {
            let scaleCG = CGFloat(safeScale)
            func transformRegion(_ h: HitRegion) -> HitRegion {
                let innerMSin = sinf(h.bodyAngleRad) * h.bodyScale
                let innerMCos = cosf(h.bodyAngleRad) * h.bodyScale
                let innerHasLinear = abs(innerMSin) > 1e-5 || abs(innerMCos - 1.0) > 1e-5
                let shiftedRectPt: CGRect
                let finalPivotPt: CGPoint
                let finalAngleRad: Float
                let finalScale: Float
                if !innerHasLinear {
                    shiftedRectPt = h.rectPt.offsetBy(dx: offsetPt.x, dy: offsetPt.y)
                    finalPivotPt = hasLinearTransform ? newPivotScreenPt : h.bodyPivotPt
                    finalAngleRad = effectiveAngleRad
                    finalScale = safeScale
                } else if !hasLinearTransform {
                    shiftedRectPt = h.rectPt.offsetBy(dx: offsetPt.x, dy: offsetPt.y)
                    finalPivotPt = CGPoint(x: h.bodyPivotPt.x + offsetPt.x, y: h.bodyPivotPt.y + offsetPt.y)
                    finalAngleRad = h.bodyAngleRad
                    finalScale = h.bodyScale
                } else {
                    let rx = Float(h.bodyPivotPt.x + offsetPt.x - newPivotScreenPt.x)
                    let ry = Float(h.bodyPivotPt.y + offsetPt.y - newPivotScreenPt.y)
                    let pNew = CGPoint(
                        x: newPivotScreenPt.x + CGFloat(rx * mCos - ry * mSin),
                        y: newPivotScreenPt.y + CGFloat(rx * mSin + ry * mCos)
                    )
                    shiftedRectPt = h.rectPt.offsetBy(dx: pNew.x - h.bodyPivotPt.x, dy: pNew.y - h.bodyPivotPt.y)
                    finalPivotPt = pNew
                    finalAngleRad = h.bodyAngleRad + effectiveAngleRad
                    finalScale = h.bodyScale * safeScale
                }

                let rectShiftX = shiftedRectPt.origin.x - h.rectPt.origin.x
                let rectShiftY = shiftedRectPt.origin.y - h.rectPt.origin.y
                // Preserve non-zero intermediate scales (e.g. 0.02 * 0.02 * 2500 == 1.0) so nested rigid bodies
                // match GPU matrix composition; degenerate <= 0.001 scales are filtered at final bounds/hit resolution.
                let preservedScale: Float = (finalScale.isFinite && finalScale > 0) ? finalScale : 0.0

                var finalLocalClipPt: CGRect? = h.localClipRectPt.map { lc in
                    (lc.isNull || lc.isEmpty) ? .null : lc.offsetBy(dx: rectShiftX, dy: rectShiftY)
                }
                var transformedClipPt: CGRect? = nil
                if let c = h.clipRectPt {
                    if c.isNull || c.isEmpty || c.width <= 0 || c.height <= 0 {
                        transformedClipPt = .null
                    } else if hasAngle {
                        // Preserve rotated inner clip in local space so HitRegion.containsScreenPoint tests it exactly!
                        let movedLocal = c.offsetBy(dx: rectShiftX, dy: rectShiftY)
                        if let existingLocal = finalLocalClipPt {
                            if existingLocal.isNull || existingLocal.isEmpty {
                                finalLocalClipPt = .null
                            } else {
                                let inter = existingLocal.intersection(movedLocal)
                                finalLocalClipPt = (inter.isNull || inter.isEmpty) ? .null : inter
                            }
                        } else {
                            finalLocalClipPt = movedLocal
                        }
                    } else {
                        let moved = c.offsetBy(dx: offsetPt.x, dy: offsetPt.y)
                        if hasScale {
                            transformedClipPt = CGRect(
                                x: newPivotScreenPt.x + (moved.origin.x - newPivotScreenPt.x) * scaleCG,
                                y: newPivotScreenPt.y + (moved.origin.y - newPivotScreenPt.y) * scaleCG,
                                width: moved.width * scaleCG,
                                height: moved.height * scaleCG
                            )
                        } else {
                            transformedClipPt = moved
                        }
                    }
                }
                let finalClipPt: CGRect?
                if let outer = outerClipScreenPt {
                    if outer.isNull || outer.isEmpty {
                        finalClipPt = .null
                    } else if let inner = transformedClipPt {
                        if inner.isNull || inner.isEmpty {
                            finalClipPt = .null
                        } else {
                            let inter = inner.intersection(outer)
                            finalClipPt = (inter.isNull || inter.isEmpty) ? .null : inter
                        }
                    } else {
                        finalClipPt = outer
                    }
                } else {
                    finalClipPt = transformedClipPt
                }

                return HitRegion(
                    id: h.id,
                    actionID: h.actionID,
                    rectPt: shiftedRectPt,
                    clipRectPt: finalClipPt,
                    zOrder: h.zOrder,
                    role: h.role,
                    label: h.label,
                    value: h.value,
                    help: h.help,
                    groupID: h.groupID,
                    isSelected: h.isSelected,
                    isFocused: h.isFocused,
                    isEnabled: h.isEnabled,
                    isInteractive: h.isInteractive,
                    supportsContextMenu: h.supportsContextMenu,
                    supportsHoverPromotion: h.supportsHoverPromotion,
                    cursor: h.cursor,
                    carouselSectionID: h.carouselSectionID,
                    roleDescription: h.roleDescription,
                    bodyPivotPt: finalPivotPt,
                    bodyAngleRad: finalAngleRad,
                    bodyScale: preservedScale,
                    localClipRectPt: finalLocalClipPt,
                    focusRingCornerRadiusPt: h.focusRingCornerRadiusPt,
                    suppressDefaultFocusRing: h.suppressDefaultFocusRing,
                    focusRingLayer: h.focusRingLayer,
                    focusGroupID: h.focusGroupID,
                    numericValue: h.numericValue,
                    numericRange: h.numericRange,
                    isExpanded: h.isExpanded,
                    isInvalid: h.isInvalid,
                    isSecure: h.isSecure,
                    redactInInspector: h.redactInInspector
                )
            }
            for i in hitStart..<hitRegions.count {
                hitRegions[i] = transformRegion(hitRegions[i])
            }
            for i in redactedStart..<inspectorRedactedRegions.count {
                inspectorRedactedRegions[i] = transformRegion(inspectorRedactedRegions[i])
            }
            for i in suppressedStart..<suppressedHitRegions.count {
                suppressedHitRegions[i] = transformRegion(suppressedHitRegions[i])
            }
        }
    }

    public func addRect(
        _ rectPt: CGRect,
        radiusPt: Float = 0,
        fill: SIMD4<Float>,
        fillBottom: SIMD4<Float>? = nil,
        gradientAxis: Float = 0,
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        continuous: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        vibrancy: GlyphVibrancy = .none
    ) {
        addRectInternal(
            rectPt,
            radiusPt: radiusPt,
            fill: fill,
            fillBottom: fillBottom,
            gradientAxis: gradientAxis,
            border: border,
            borderWidthPt: borderWidthPt,
            opacity: opacity,
            continuous: continuous,
            clipPt: clipPt,
            layer: layer,
            vibrancy: vibrancy,
            materialTag: 0,
            materialStrength: 1.0,
            bypassStyleTransform: false
        )
    }

    @_spi(ZeroKitGPU)
    public func addRect(
        _ rectPt: CGRect,
        radiusPt: Float = 0,
        fill: SIMD4<Float>,
        fillBottom: SIMD4<Float>? = nil,
        gradientAxis: Float = 0,
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        continuous: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        vibrancy: GlyphVibrancy = .none,
        materialTag: Float,
        materialStrength: Float = 1.0,
        bypassStyleTransform: Bool = false
    ) {
        addRectInternal(
            rectPt,
            radiusPt: radiusPt,
            fill: fill,
            fillBottom: fillBottom,
            gradientAxis: gradientAxis,
            border: border,
            borderWidthPt: borderWidthPt,
            opacity: opacity,
            continuous: continuous,
            clipPt: clipPt,
            layer: layer,
            vibrancy: vibrancy,
            materialTag: materialTag,
            materialStrength: materialStrength,
            bypassStyleTransform: bypassStyleTransform
        )
    }

    @_spi(ZeroKitGPU)
    public func addRect(
        _ rectPt: CGRect,
        radiusPt: Float = 0,
        fill: SIMD4<Float>,
        fillBottom: SIMD4<Float>? = nil,
        gradientAxis: Float = 0,
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        continuous: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        vibrancy: GlyphVibrancy = .none,
        bypassStyleTransform: Bool
    ) {
        addRectInternal(
            rectPt,
            radiusPt: radiusPt,
            fill: fill,
            fillBottom: fillBottom,
            gradientAxis: gradientAxis,
            border: border,
            borderWidthPt: borderWidthPt,
            opacity: opacity,
            continuous: continuous,
            clipPt: clipPt,
            layer: layer,
            vibrancy: vibrancy,
            materialTag: 0,
            materialStrength: 1.0,
            bypassStyleTransform: bypassStyleTransform
        )
    }

    private func addRectInternal(
        _ rectPt: CGRect,
        radiusPt: Float,
        fill: SIMD4<Float>,
        fillBottom: SIMD4<Float>?,
        gradientAxis: Float,
        border: SIMD4<Float>,
        borderWidthPt: Float,
        opacity: Float,
        continuous: Bool,
        clipPt: CGRect?,
        layer: RenderLayer?,
        vibrancy: GlyphVibrancy,
        materialTag: Float,
        materialStrength: Float,
        bypassStyleTransform: Bool
    ) {
        guard rectPt.width > 0.1, rectPt.height > 0.1, opacity > 0.002 else { return }
        let skipTransform = bypassStyleTransform || styleTransformSuspended
        let st = skipTransform ? nil : styleTransform
        let effRadius = st?.transformRadius(radiusPt, rectPt: rectPt) ?? radiusPt
        let effFill = st?.transformFill(fill, isLightMode: hostIsLightMode, rectPt: rectPt) ?? fill
        let effFillBottom = fillBottom.map { st?.transformFill($0, isLightMode: hostIsLightMode, rectPt: rectPt) ?? $0 }
        let borderAdj = st?.transformRectBorder(border, borderWidthPt: borderWidthPt, fill: fill, rectPt: rectPt)
            ?? (border: border, borderWidthPt: borderWidthPt)
        let inst = UIInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            fillColor: effFill,
            fillColorBottom: effFillBottom ?? SIMD4<Float>(0, 0, 0, -1),
            borderColor: borderAdj.border,
            params0: SIMD4<Float>(effRadius * scale, borderAdj.borderWidthPt * scale, 0.0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, gradientAxis, time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, materialTag, skipTransform ? 1.0 : 0.0, materialStrength),
            params3: SIMD4<Float>(0, 0, 0, Float(vibrancy.rawValue))
        )
        appendUI(inst, vibrancy: vibrancy, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    /// Returns the next UI instance index that will be appended to `resolvedLayer(layer)`.
    /// Used by Layer >= 3 controls (switches/sliders) so Pass 1.75 ROI snapshots skip the fading opaque thumb.
    @inline(__always)
    public func currentUIIndex(for layer: RenderLayer? = nil) -> Int {
        let targetLayer = resolvedLayer(layer, defaultLayer: .baseChrome)
        return layerUI[targetLayer.rawValue].count
    }

    /// Emits a clear refractive Liquid Glass control lens (macOS 27 `LiftLayer` for pressed Switches, Sliders,
    /// Tab Bars, and Glass Segmented Controls).
    ///
    /// - When `selfRefractingBackdrop == true` (for controls sitting on `.glassChrome` / `.overlay` / `.shell*`),
    ///   records a `LiftLensRecord` so `Compositor` runs a tiny Pass 1.75 ROI prepass (zero cost when idle) and
    ///   draws the lens AFTER the host layer's glyphs, genuinely refracting the parent glass bar, track, and text!
    /// - Under `reduceTransparency`: `.controlKnob` emits a crisp opaque capsule fallback, while `.selectionPill`
    ///   returns immediately so it never hides tab bar labels underneath.
    public func addClearGlassLens(
        _ rectPt: CGRect,
        radiusPt: Float,
        tint: SIMD4<Float> = .zero,
        strength: Float = 1.0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        addClearGlassLens(
            rectPt,
            radiusPt: radiusPt,
            tint: tint,
            strength: strength,
            opacity: opacity,
            style: .controlKnob,
            clipPt: clipPt,
            layer: layer
        )
    }

    public func addClearGlassLens(
        _ rectPt: CGRect,
        radiusPt: Float,
        tint: SIMD4<Float> = .zero,
        strength: Float = 1.0,
        opacity: Float = 1.0,
        style: LiftLensStyle,
        selfRefractingBackdrop: Bool = false,
        dispersion: Float = 0.0,
        magnification: Float = 0.0,
        stretch: SIMD2<Float> = .zero,
        shadowSigmaPt: Float? = nil,
        shadowOffsetYPt: Float? = nil,
        shadowAlpha: Float? = nil,
        excludeFromSnapshotIndices: [Int] = [],
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.origin.x.isFinite, rectPt.origin.y.isFinite,
              rectPt.width.isFinite, rectPt.height.isFinite,
              radiusPt.isFinite, strength.isFinite, opacity.isFinite else { return }
        let effOpacity = opacity * activeOpacity
        guard rectPt.width > 0.5, rectPt.height > 0.5, effOpacity > 0.002 else { return }
        if style == .selectionPill && (!isWindowKey || suppressesGlassLiftLens || reduceTransparency) {
            return
        }
        let targetLayer = resolvedPostBlurLayer(layer)
        let isLight = palette.isLight
        if reduceTransparency {
            let opaqueFill = isLight
                ? SIMD4<Float>(1.0, 1.0, 1.0, 0.96)
                : SIMD4<Float>(0.22, 0.22, 0.24, 0.96)
            let borderCol = isLight
                ? SIMD4<Float>(0.0, 0.0, 0.0, 0.35)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.45)
            addRect(rectPt, radiusPt: radiusPt, fill: opaqueFill, border: borderCol, borderWidthPt: 1.0, opacity: opacity, continuous: true, clipPt: clipPt, layer: targetLayer)
            return
        }
        let sx = stretch.x.isFinite ? max(-0.22, min(0.28, stretch.x)) : 0
        let sy = stretch.y.isFinite ? max(-0.22, min(0.28, stretch.y)) : 0
        let finalRectPt: CGRect
        if abs(sx) > 1e-4 || abs(sy) > 1e-4 {
            let nw = max(4, rectPt.width * CGFloat(1.0 + sx))
            let nh = max(4, rectPt.height * CGFloat(1.0 + sy))
            finalRectPt = CGRect(x: rectPt.midX - nw * 0.5, y: rectPt.midY - nh * 0.5, width: nw, height: nh)
        } else {
            finalRectPt = rectPt
        }
        let finalRadiusPt = min(radiusPt * (1.0 + sy * 0.5), Float(min(finalRectPt.width, finalRectPt.height) * 0.5))
        let rawRectPx = toPx(finalRectPt)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rawRectPx, clipPx: clipPx) else { return }

        var deferredIndices: [Int] = []
        if selfRefractingBackdrop, let sig = shadowSigmaPt, let sa = shadowAlpha, sig > 0.1, sa > 0.001 {
            let shIdx = layerUI[targetLayer.rawValue].count
            addSoftShadow(
                finalRectPt,
                radiusPt: finalRadiusPt,
                sigmaPt: sig,
                offsetYPt: shadowOffsetYPt ?? 2.5,
                color: SIMD4<Float>(0, 0, 0, sa),
                opacity: opacity,
                occluderOpaque: false,
                clipPt: clipPt,
                layer: targetLayer
            )
            if layerUI[targetLayer.rawValue].count > shIdx {
                deferredIndices.append(shIdx)
            }
        }

        let lensIdx = layerUI[targetLayer.rawValue].count
        let inst = UIInstanceGPU(
            rect: rawRectPx,
            clipRect: clipPx,
            fillColor: tint,
            borderColor: .zero,
            params0: SIMD4<Float>(finalRadiusPt * scale, 0, 7.0, opacity),
            params1: SIMD4<Float>(isLight ? 1.0 : 0.0, strength, time, scale),
            params2: SIMD4<Float>(
                increaseContrast ? 1.0 : 0.0,
                selfRefractingBackdrop ? 1.0 : 0.0,
                style.rawValue,
                dispersion.isFinite ? max(0, min(0.35, dispersion)) : 0
            ),
            params3: SIMD4<Float>(
                magnification.isFinite ? max(0, min(0.25, magnification)) : 0,
                glassTintAmount,
                appleGlassXDRFactor,
                sx
            ),
            params4: .zero
        )
        appendUI(inst, layer: targetLayer)

        if selfRefractingBackdrop {
            deferredIndices.append(lensIdx)
            let padPx = ceilf(18.0 * scale)
            // Always clamp global `rawRectPx` against the root viewport (never `withSubCanvas`'s `viewportOverridePt`).
            let vpW = Float(rootViewportPt.width) * scale
            let vpH = Float(rootViewportPt.height) * scale
            let roiX0 = rawRectPx.x - padPx
            let roiY0 = rawRectPx.y - padPx
            let roiX1 = rawRectPx.x + rawRectPx.z + padPx
            let roiY1 = rawRectPx.y + rawRectPx.w + padPx
            if roiX0.isFinite && roiY0.isFinite && roiX1.isFinite && roiY1.isFinite && vpW.isFinite && vpH.isFinite {
                let cX0 = max(0, min(vpW, roiX0))
                let cY0 = max(0, min(vpH, roiY0))
                let cX1 = max(cX0, min(vpW, roiX1))
                let cY1 = max(cY0, min(vpH, roiY1))
                if (cX1 - cX0) >= 2.0 && (cY1 - cY0) >= 2.0 {
                    let roi = SIMD4<Float>(cX0, cY0, cX1 - cX0, cY1 - cY0)
                    liftLenses.append(LiftLensRecord(
                        hostLayer: targetLayer.rawValue,
                        lensUIIndices: deferredIndices,
                        excludeFromSnapshotUIIndices: excludeFromSnapshotIndices,
                        roiRectPx: roi
                    ))
                }
            }
        }
    }

    /// High-level macOS 26/27 / iOS 26/27 `LiftLayer` glass lens helper for tab bars, segmented controls,
    /// and post-Pass-0 switches/sliders. Automatically enables ROI self-refraction (`Pass 1.75`) so the
    /// lifted lens refracts its parent glass capsule, track bezel, and labels without reading `dstTex`.
    public func addLiftLens(
        _ rectPt: CGRect,
        radiusPt: Float,
        style: LiftLensStyle = .selectionPill,
        lift: Float = 1.0,
        stretch: SIMD2<Float> = .zero,
        dispersion: Float = 0.0,
        magnification: Float = 0.0,
        tint: SIMD4<Float> = .zero,
        strength: Float = 1.0,
        shadowSigmaPt: Float? = nil,
        shadowOffsetYPt: Float? = nil,
        shadowAlpha: Float? = nil,
        excludeFromSnapshotIndices: [Int] = [],
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let clampedLift = lift.isFinite ? max(0, min(1, lift)) : 0
        guard clampedLift > 0.004 else { return }
        let isLight = palette.isLight
        // Exact live macOS 27.0.1 `LiftLayer` drop shadow (`inputShadowOffset = (0, 8pt)`, `inputShadowRadius = 4pt`).
        let defaultSig: Float = (style == .selectionPill) ? 5.5 : 5.0
        let defaultOffY: Float = (style == .selectionPill) ? 6.0 : 5.5
        let defaultAlpha: Float = (style == .selectionPill)
            ? ((isLight ? 0.06 : 0.16) * clampedLift)
            : ((isLight ? 0.06 : 0.16) * clampedLift)
        addClearGlassLens(
            rectPt,
            radiusPt: radiusPt,
            tint: tint,
            strength: strength,
            opacity: clampedLift,
            style: style,
            selfRefractingBackdrop: true,
            dispersion: dispersion,
            magnification: magnification,
            stretch: stretch,
            shadowSigmaPt: shadowSigmaPt ?? defaultSig,
            shadowOffsetYPt: shadowOffsetYPt ?? defaultOffY,
            shadowAlpha: shadowAlpha ?? defaultAlpha,
            excludeFromSnapshotIndices: excludeFromSnapshotIndices,
            clipPt: clipPt,
            layer: layer
        )
    }

    public func addLiquidGlass(
        _ rectPt: CGRect,
        radiusPt: Float,
        tint: SIMD4<Float>? = nil,
        border: SIMD4<Float>? = nil,
        borderWidthPt: Float = 0.5,
        strength: Float = 1.0,
        opacity: Float = 1.0,
        lightModeOverride: Float? = nil,
        isNested: Bool = false,
        frostedOnly: Bool = false,
        isFloatingSidebar: Bool = false,
        drawsOuterBevel: Bool = true,
        edrSpecularBoost: Float? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        addLiquidGlass(
            rectPt,
            radiusPt: radiusPt,
            tint: tint,
            border: border,
            borderWidthPt: borderWidthPt,
            strength: strength,
            opacity: opacity,
            lightModeOverride: lightModeOverride,
            isNested: isNested,
            frostedOnly: frostedOnly,
            isFloatingSidebar: isFloatingSidebar,
            drawsOuterBevel: drawsOuterBevel,
            edrSpecularBoost: edrSpecularBoost,
            interactiveBloom: 0.0,
            interactivePointerPt: nil,
            interactiveRipple: 0.0,
            clipPt: clipPt,
            layer: layer
        )
    }

    public func addLiquidGlass(
        _ rectPt: CGRect,
        radiusPt: Float,
        tint: SIMD4<Float>? = nil,
        border: SIMD4<Float>? = nil,
        borderWidthPt: Float = 0.5,
        strength: Float = 1.0,
        opacity: Float = 1.0,
        lightModeOverride: Float? = nil,
        isNested: Bool = false,
        frostedOnly: Bool = false,
        isFloatingSidebar: Bool = false,
        drawsOuterBevel: Bool = true,
        edrSpecularBoost: Float? = nil,
        interactiveBloom: Float,
        interactivePointerPt: CGPoint? = nil,
        interactiveRipple: Float = 0.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let targetLayer = resolvedPostBlurLayer(layer)
        let defaultLight = palette.isLight
        let effectiveLight = (lightModeOverride ?? (defaultLight ? 1.0 : 0.0)) > 0.5
        if reduceTransparency {
            // System Reduce Transparency accessibility preference: crisp opaque surface + clear border
            let baseFill: SIMD4<Float> = effectiveLight
                ? SIMD4<Float>(0.93, 0.935, 0.945, 0.96)
                : SIMD4<Float>(0.15, 0.155, 0.175, 0.95)
            let resolvedFill: SIMD4<Float>
            if let t = tint, t.w > 0.001 {
                let a = max(0, min(1, t.w))
                resolvedFill = SIMD4<Float>(
                    baseFill.x * (1 - a) + t.x * a,
                    baseFill.y * (1 - a) + t.y * a,
                    baseFill.z * (1 - a) + t.z * a,
                    max(baseFill.w, a)
                )
            } else {
                resolvedFill = (effectiveLight == defaultLight) ? palette.surfaceElevated : baseFill
            }
            addRect(
                rectPt,
                radiusPt: radiusPt,
                fill: resolvedFill,
                border: border ?? palette.borderStrong,
                borderWidthPt: max(1.0, borderWidthPt),
                opacity: opacity,
                clipPt: clipPt,
                layer: targetLayer
            )
            return
        }
        let effRadius = activeStyleTransform?.transformRadius(radiusPt, rectPt: rectPt) ?? radiusPt
        let rawRectPx = toPx(rectPt)
        // Snap glass rects to physical display pixels (matching CoreAnimation CALayer) so the 1.0pt
        // top/bottom specular rim (`negD = 0.25pt`) never loses its peak pixel to sub-pixel edge bleed.
        let snapX0 = rawRectPx.x.rounded()
        let snapY0 = rawRectPx.y.rounded()
        let snapX1 = (rawRectPx.x + rawRectPx.z).rounded()
        let snapY1 = (rawRectPx.y + rawRectPx.w).rounded()
        let rectPx = SIMD4<Float>(snapX0, snapY0, max(1, snapX1 - snapX0), max(1, snapY1 - snapY0))
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rectPx, clipPx: clipPx) else { return }
        let safeEDRBoost: Float
        let xdrFactor: Float
        if let explicitBoost = edrSpecularBoost {
            let clamped = explicitBoost.isFinite ? min(16.0, max(0.0, explicitBoost)) : 0.0
            safeEDRBoost = clamped
            // Explicit `edrSpecularBoost: 0.0` opts strictly into SDR clamping (`<= 1.0`) even on XDR displays;
            // explicit `> 0` adds artistic rim glint while keeping `params3.w` strictly driven by `edrHeadroom`.
            xdrFactor = clamped > 0.0 ? appleGlassXDRFactor : 0.0
        } else {
            safeEDRBoost = 0.0
            xdrFactor = appleGlassXDRFactor
        }
        let resolvedBorderColor: SIMD4<Float>
        let resolvedBorderWidthPt: Float
        if let explicitBorder = border {
            resolvedBorderColor = explicitBorder
            resolvedBorderWidthPt = borderWidthPt
        } else if increaseContrast {
            resolvedBorderColor = palette.borderStrong
            resolvedBorderWidthPt = max(1.0, borderWidthPt)
        } else {
            // Pure macOS 27 Liquid Glass uses the analytical directional specular + outer dark bevel
            // with zero artificial uniform border stroke unless explicitly requested or Increase Contrast is enabled.
            resolvedBorderColor = .zero
            resolvedBorderWidthPt = 0.0
        }
        // `interactiveBloom` encoding (live macOS 27.0.1 `.glassEffect(.regular.interactive())` & `.buttonStyle(.glass)`):
        // - `0.0`: rest (bit-identical 0.31/255 MAE rest glass)
        // - `(0, 1]`: `.regular.interactive()` press (Sat 1.20 + `+0.016/0.008` shimmer + `R = 0.75*H` pointer glow)
        // - `(1, 2]`: `.buttonStyle(.glass)` / toolbar press (`p = bloom - 1`, adding exact `±0.080` vibrant press wash)
        // - `< 0`: pure post-release `1x -> 4x` expanding glow ripple (`interactiveRipple` in `(0, 1)`).
        let clampedRipple = (isWindowKey && interactiveRipple.isFinite) ? max(0, min(1, interactiveRipple)) : 0.0
        var safeBloom = (isWindowKey && interactiveBloom.isFinite) ? max(0, min(2, interactiveBloom)) : 0.0
        if safeBloom <= 0.001 && clampedRipple > 0.001 && clampedRipple < 0.999 {
            let fade = (1.0 - clampedRipple) * (1.0 - clampedRipple)
            safeBloom = -fade
        }
        let packedPtrUV: Float
        if abs(safeBloom) > 0.001 {
            let u: Float
            let v: Float
            if let ptr = interactivePointerPt, ptr.x.isFinite, ptr.y.isFinite {
                let globalMinX = rectPt.minX + subCanvasOffsetPt.x
                let globalMinY = rectPt.minY + subCanvasOffsetPt.y
                u = max(0, min(1, Float((ptr.x - globalMinX) / max(1, rectPt.width))))
                v = max(0, min(1, Float((ptr.y - globalMinY) / max(1, rectPt.height))))
            } else {
                u = 0.5
                v = 0.5
            }
            let u8 = floorf(u * 255.0 + 0.5)
            let v8 = floorf(v * 255.0 + 0.5)
            let r6 = floorf(clampedRipple * 63.0 + 0.5)
            packedPtrUV = 1.0 + u8 + v8 * 256.0 + r6 * 65536.0
        } else {
            packedPtrUV = 0.0
        }
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: tint ?? SIMD4<Float>(0, 0, 0, 0),
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: resolvedBorderColor,
            params0: SIMD4<Float>(effRadius * scale, resolvedBorderWidthPt * scale, 1.0, opacity),
            params1: SIMD4<Float>(lightModeOverride ?? (defaultLight ? 1.0 : 0.0), frostedOnly ? -1.0 : strength, time, scale),
            params2: SIMD4<Float>(isNested ? 1.0 : 0.0, isFloatingSidebar ? 1.0 : 0.0, styleTransformSuspended ? 1.0 : 0.0, increaseContrast ? 1.0 : 0.0),
            params3: SIMD4<Float>(glassTintAmount, 1.0, safeEDRBoost, xdrFactor),
            params4: SIMD4<Float>(isWindowKey ? 0.0 : 1.0, drawsOuterBevel ? 0.0 : 1.0, safeBloom, packedPtrUV)
        )
        appendUI(inst, layer: targetLayer)
    }

    /// Live-reversed macOS 27.2 WindowServer window & sidebar material variants (mode 8).
    public enum AppleWindowMaterialVariant: Float, Sendable {
        /// Exact macOS 27.2 `NSGlassEffectView` Sidebar (`blur=10`, `White=0.50`, `Black=0.10`, `Sat=0.60`, `OuterRefr=0`, `Bleed=0`, `Chameleon=0.10` dark / `White=1.03`, `Black=0.40`, `Sat=1.20`, `Fill=(1,1,1,0.20)`, `MaxLuma=0.85` light).
        case sidebarGlass = 0.0
        /// Exact macOS 27.2 `CUIWindowFrameLayer` + `CAChameleonLayer` (`#1E1E1E` + 10% desktop wallpaper tint dark / `#FFFFFF` light).
        case windowBackground = 1.0
        /// Exact macOS 27.2 `NSVisualEffectView.Material.underWindowBackground` / `.sidebar` (`blur=30`, `sat=2.4`, `#282828@0.80`, `lightenBlend 0.140`, `Chameleon=0.05`).
        case underWindowBackground = 2.0
    }

    /// Mode 12: Programmable Optical `SurfaceMaterial` (continuous blur, saturation, brightness, optional
    /// Liquid Glass edge refraction, two-stage CoreUI luminosity & tint blend modes, frosted micro-grain,
    /// and dual inner/outer Control Center rims for crisp nested separation).
    ///
    /// Automatically honors `reduceTransparency`, `!isWindowKey` inactive window dimming (when
    /// `respectsInactiveWindow == true`), and `increaseContrast` border boosts. Runs identically on
    /// macOS 14+ and iOS 17+ using the shared 6-mip Gaussian blur pyramid with zero extra render passes.
    public func addMaterial(
        _ rectPt: CGRect,
        radiusPt: Float = 14,
        material: SurfaceMaterial,
        opacity: Float = 1.0,
        respectsInactiveWindow: Bool = true,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let targetLayer = resolvedPostBlurLayer(layer)
        let effRadius = activeStyleTransform?.transformRadius(radiusPt, rectPt: rectPt) ?? radiusPt

        if reduceTransparency {
            let borderCol = increaseContrast ? palette.borderStrong : (material.innerRim.w > 0.01 ? material.innerRim : palette.border)
            let rt = material.reduceTransparencyFill
            let opaqueRT = SIMD4<Float>(rt.x, rt.y, rt.z, 1.0)
            addRect(
                rectPt,
                radiusPt: effRadius,
                fill: opaqueRT,
                border: borderCol,
                borderWidthPt: max(increaseContrast ? 1.25 : 0.75, material.innerRimWidthPt),
                opacity: opacity,
                continuous: material.continuousCorners,
                clipPt: clipPt,
                layer: targetLayer
            )
            return
        }

        if respectsInactiveWindow && !isWindowKey {
            let borderCol = increaseContrast ? palette.borderStrong : (material.outerRim.w > 0.01 ? material.outerRim : palette.border)
            addRect(
                rectPt,
                radiusPt: effRadius,
                fill: material.inactiveFill,
                border: borderCol,
                borderWidthPt: max(0.75, material.outerRimWidthPt),
                opacity: opacity,
                continuous: material.continuousCorners,
                clipPt: clipPt,
                layer: targetLayer
            )
            return
        }

        let rectPx = toPx(rectPt)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rectPx, clipPx: clipPx) else { return }

        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: material.tintFill,
            fillColorBottom: material.luminosityFill,
            borderColor: material.innerRim,
            params0: SIMD4<Float>(effRadius * scale, material.innerRimWidthPt * scale, 12.0, opacity),
            params1: SIMD4<Float>(material.blurRadiusPt, material.saturation, material.brightness, scale),
            params2: SIMD4<Float>(material.refraction, material.noiseGrain, material.luminosityBlend.shaderValue, material.tintBlend.shaderValue),
            params3: material.outerRim,
            params4: SIMD4<Float>(material.outerRimWidthPt, material.continuousCorners ? 1.0 : 0.0, increaseContrast ? 1.0 : 0.0, palette.isLight ? 1.0 : 0.0)
        )
        appendUI(inst, layer: targetLayer)
    }

    /// Mode 8: Live-reversed macOS 27.2 window/sidebar material sampling the shared blur pyramid.
    public func addAppleWindowMaterial(
        _ rectPt: CGRect,
        radiusPt: Float = 0,
        variant: AppleWindowMaterialVariant,
        tint: SIMD4<Float>? = nil,
        border: SIMD4<Float>? = nil,
        borderWidthPt: Float = 0,
        continuous: Bool = true,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let targetLayer = resolvedPostBlurLayer(layer)
        let effRadius = activeStyleTransform?.transformRadius(radiusPt, rectPt: rectPt) ?? radiusPt
        if reduceTransparency || !isWindowKey {
            let baseFill: SIMD4<Float>
            switch variant {
            case .sidebarGlass:
                baseFill = palette.isLight
                    ? SIMD4<Float>(0.945, 0.948, 0.955, 0.98)
                    : SIMD4<Float>(0.155, 0.158, 0.170, 0.98)
            case .windowBackground, .underWindowBackground:
                baseFill = palette.surface
            }
            let resolvedBorder = increaseContrast ? palette.borderStrong : (border ?? palette.border)
            let resolvedBorderW = increaseContrast ? max(1.0, borderWidthPt) : max(0.5, borderWidthPt)
            addRect(
                rectPt,
                radiusPt: radiusPt,
                fill: baseFill,
                border: resolvedBorder,
                borderWidthPt: resolvedBorderW,
                opacity: opacity,
                continuous: continuous,
                clipPt: clipPt,
                layer: targetLayer
            )
            return
        }
        let rectPx = toPx(rectPt)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rectPx, clipPx: clipPx) else { return }
        let resolvedBorder = border ?? (increaseContrast ? palette.borderStrong : .zero)
        let resolvedBorderW = increaseContrast ? max(1.0, borderWidthPt) : borderWidthPt
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: tint ?? .zero,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: resolvedBorder,
            params0: SIMD4<Float>(effRadius * scale, resolvedBorderW * scale, 8.0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, 1.0, time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, variant.rawValue, 1.0, 0)
        )
        appendUI(inst, layer: targetLayer)
    }

    /// Mode 10: N-Body 3D Liquid-Crystal SDF Field (up to 10 capsules/orbs with velocity elongation,
    /// 3-tap RGB chromatic dispersion, fused SDF drop shadow + projected caustics, and traveling capillary ripples).
    public func addLiquidField(
        boundsPt: CGRect,
        shapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)],
        smoothKPt: Float = 44.0,
        frost: Float = 0.18,
        ripples: [(centerPt: SIMD2<Float>, age: Float, amplitude: Float)] = [],
        edrSpecularBoost: Float = 0.0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard !shapes.isEmpty, boundsPt.width > 2, boundsPt.height > 2, (opacity * activeOpacity) > 0.002 else { return }
        let bboxPx = toPx(boundsPt)
        let clipPx = toClipPx(clipPt)
        if !reduceTransparency {
            guard appendClippedGlassBandPx(bboxPx, clipPx: clipPx) else { return }
        }

        var lf = LiquidFieldUniformsGPU.empty
        let n = min(10, shapes.count)
        let rN = min(3, ripples.count)
        lf.meta = SIMD4<Float>(Float(n), max(2.0, smoothKPt), max(0.0, min(1.0, frost)), Float(rN))
        lf.style = SIMD4<Float>(palette.isLight ? 1.0 : 0.0, time, 1.0, 1.0)

        let subOff = SIMD2<Float>(Float(subCanvasOffsetPt.x), Float(subCanvasOffsetPt.y))
        func packShape(_ idx: Int) -> (SIMD4<Float>, SIMD4<Float>) {
            guard idx < n else { return (.zero, .zero) }
            let s = shapes[idx]
            return (
                SIMD4<Float>(s.centerPt.x + subOff.x, s.centerPt.y + subOff.y, max(2.0, s.halfSizePt.x), max(2.0, s.halfSizePt.y)),
                SIMD4<Float>(s.radiusPt, sinf(s.angleRad), cosf(s.angleRad), 1.0)
            )
        }
        (lf.shapes0, lf.radii0) = packShape(0)
        (lf.shapes1, lf.radii1) = packShape(1)
        (lf.shapes2, lf.radii2) = packShape(2)
        (lf.shapes3, lf.radii3) = packShape(3)
        (lf.shapes4, lf.radii4) = packShape(4)
        (lf.shapes5, lf.radii5) = packShape(5)
        (lf.shapes6, lf.radii6) = packShape(6)
        (lf.shapes7, lf.radii7) = packShape(7)
        (lf.shapes8, lf.radii8) = packShape(8)
        (lf.shapes9, lf.radii9) = packShape(9)
        if rN > 0 { lf.ripple0 = SIMD4<Float>(ripples[0].centerPt.x + subOff.x, ripples[0].centerPt.y + subOff.y, ripples[0].age, ripples[0].amplitude) }
        if rN > 1 { lf.ripple1 = SIMD4<Float>(ripples[1].centerPt.x + subOff.x, ripples[1].centerPt.y + subOff.y, ripples[1].age, ripples[1].amplitude) }
        if rN > 2 { lf.ripple2 = SIMD4<Float>(ripples[2].centerPt.x + subOff.x, ripples[2].centerPt.y + subOff.y, ripples[2].age, ripples[2].amplitude) }
        let fieldIndex = liquidFields.count
        liquidFields.append(lf)
        if fieldIndex == 0 {
            self.liquidField = lf
        }

        let inst = UIInstanceGPU(
            rect: bboxPx,
            clipRect: toClipPx(clipPt),
            fillColor: SIMD4<Float>(1, 1, 1, max(0, min(1, frost))),
            borderColor: .zero,
            params0: SIMD4<Float>(0, 0, 10.0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, 1.0, time, scale),
            params2: SIMD4<Float>(reduceTransparency ? 1.0 : 0.0, Float(fieldIndex), min(16.0, max(0, edrSpecularBoost)), 0),
            params3: .zero,
            params4: .zero
        )
        appendUI(inst, layer: resolvedPostBlurLayer(layer))
    }

    /// Mode 4: Real-time SDF Liquid Glass Metaball Fusion (Core Animation cannot do this!).
    /// Smoothly melts two rounded-rect/pill shapes together with optical meniscus refraction.
    public func addLiquidMetaball(
        rectA: CGRect,
        radiusAPt: Float,
        rectB: CGRect,
        radiusBPt: Float,
        smoothKPt: Float = 38.0,
        tint: SIMD4<Float>? = nil,
        strength: Float = 1.0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard (opacity * activeOpacity) > 0.002 else { return }
        let targetLayer = resolvedPostBlurLayer(layer)
        if reduceTransparency {
            let fill = palette.surfaceElevated
            let border = increaseContrast ? palette.borderStrong : palette.border
            let bw: Float = increaseContrast ? 1.25 : 0.75
            addRect(rectA, radiusPt: radiusAPt, fill: fill, border: border, borderWidthPt: bw, opacity: opacity, continuous: true, clipPt: clipPt, layer: targetLayer)
            addRect(rectB, radiusPt: radiusBPt, fill: fill, border: border, borderWidthPt: bw, opacity: opacity, continuous: true, clipPt: clipPt, layer: targetLayer)
            return
        }
        let unionRect = rectA.union(rectB).insetBy(dx: CGFloat(-smoothKPt * 0.85), dy: CGFloat(-smoothKPt * 0.85))
        let bboxPx = toPx(unionRect)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(bboxPx, clipPx: clipPx) else { return }

        let pA = SIMD4<Float>(
            Float(rectA.midX + subCanvasOffsetPt.x) * scale,
            Float(rectA.midY + subCanvasOffsetPt.y) * scale,
            Float(rectA.width * 0.5) * scale,
            Float(rectA.height * 0.5) * scale
        )
        let pB = SIMD4<Float>(
            Float(rectB.midX + subCanvasOffsetPt.x) * scale,
            Float(rectB.midY + subCanvasOffsetPt.y) * scale,
            Float(rectB.width * 0.5) * scale,
            Float(rectB.height * 0.5) * scale
        )
        let p4 = SIMD4<Float>(radiusAPt * scale, radiusBPt * scale, smoothKPt * scale, 0)
        // Mode 4 uses `fillColor.a` as optical frost amount (`0` = crystal lens, `1` = frosted regular glass);
        // default to a theme-independent `0.18` crystal frost instead of `palette.glassTint.a`.
        let metaballFrostFill = tint ?? SIMD4<Float>(0, 0, 0, 0.18)
        let inst = UIInstanceGPU(
            rect: bboxPx,
            clipRect: clipPx,
            fillColor: metaballFrostFill,
            borderColor: .zero,
            params0: SIMD4<Float>(0, 0, 4.0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, strength, time, scale),
            params2: pA,
            params3: pB,
            params4: p4
        )
        appendUI(inst, layer: targetLayer)
    }

    /// Mode 5: Analytical GPU Cubic Bezier Ribbon connecting `(leftY0..leftY1)` to `(rightY0..rightY1)`
    /// inside `boundsPt` with zero CPU triangle tessellation.
    public func addBezierRibbon(
        in boundsPt: CGRect,
        leftY0Pt: Float,
        leftY1Pt: Float,
        rightY0Pt: Float,
        rightY1Pt: Float,
        fill: SIMD4<Float>,
        rim: SIMD4<Float>,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard boundsPt.width > 1, boundsPt.height > 1, (opacity * activeOpacity) > 0.002 else { return }
        let h = max(1.0, Float(boundsPt.height))
        let top = Float(boundsPt.minY)
        let nL0 = (leftY0Pt - top) / h
        let nL1 = (leftY1Pt - top) / h
        let nR0 = (rightY0Pt - top) / h
        let nR1 = (rightY1Pt - top) / h
        let inst = UIInstanceGPU(
            rect: toPx(boundsPt),
            clipRect: toClipPx(clipPt),
            fillColor: fill,
            borderColor: rim,
            params0: SIMD4<Float>(0, 0, 5.0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, 0, time, scale),
            params2: SIMD4<Float>(nL0, nL1, nR0, nR1)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    public func addSoftShadow(
        _ rectPt: CGRect,
        radiusPt: Float,
        sigmaPt: Float,
        offsetYPt: Float = 6,
        color: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 0.28),
        opacity: Float = 1.0,
        occluderOpaque: Bool = false,
        occluderOffsetYPt: Float? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let sh = activeStyleTransform?.transformShadow(
            radiusPt: radiusPt,
            sigmaPt: sigmaPt,
            offsetYPt: offsetYPt,
            color: color,
            opacity: opacity,
            rectPt: rectPt
        ) ?? (radiusPt: radiusPt, sigmaPt: sigmaPt, offsetXPt: 0, offsetYPt: offsetYPt, color: color, opacity: opacity)
        let padPt = max(sh.sigmaPt * 2.6, 8.0)
        let expanded = CGRect(
            x: rectPt.origin.x + CGFloat(sh.offsetXPt) - CGFloat(padPt),
            y: rectPt.origin.y + CGFloat(sh.offsetYPt) - CGFloat(padPt),
            width: rectPt.width + CGFloat(padPt * 2),
            height: rectPt.height + CGFloat(padPt * 2)
        )
        let effectiveOccOffsetY = occluderOffsetYPt ?? sh.offsetYPt
        let inst = UIInstanceGPU(
            rect: toPx(expanded),
            clipRect: toClipPx(clipPt),
            fillColor: sh.color,
            params0: SIMD4<Float>(sh.radiusPt * scale, 0, 3.0, sh.opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, sh.sigmaPt * scale, 0, scale),
            params2: SIMD4<Float>(padPt * scale, occluderOpaque ? 1.0 : 0.0, effectiveOccOffsetY * scale, 0)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    // MARK: - 3D Perspective Media Card

    /// Resolves a smooth `[0, 1]` media fade-in progress from `loadedAt` while guarding against
    /// mixed clock epochs (`CACurrentMediaTime()` uptime vs `CFAbsoluteTimeGetCurrent()` since 2001).
    public static func resolveMediaFade(
        loadedAt: CFTimeInterval?,
        now: CFTimeInterval? = nil,
        duration: CFTimeInterval = 0.22,
        skipMediaFade: Bool = false,
        reduceMotion: Bool = false
    ) -> (fade: Float, isAnimating: Bool) {
        if skipMediaFade || reduceMotion { return (1.0, false) }
        guard let loadedAt, loadedAt.isFinite, loadedAt > 0 else { return (1.0, false) }
        let dur = (duration.isFinite && duration > 0.001) ? duration : 0.001
        let loadedIsAbsoluteEpoch = loadedAt > 100_000_000.0
        let refNow: CFTimeInterval
        if let explicitNow = now, explicitNow.isFinite {
            let nowIsAbsoluteEpoch = explicitNow > 100_000_000.0
            if loadedIsAbsoluteEpoch == nowIsAbsoluteEpoch {
                refNow = explicitNow
            } else {
                // Mixed clock epochs (e.g. `TexturePool.Entry.loadedAt` in CFAbsoluteTime vs
                // `step(now:)` in CACurrentMediaTime): compare in `loadedAt`'s actual epoch!
                refNow = loadedIsAbsoluteEpoch ? CFAbsoluteTimeGetCurrent() : ProcessInfo.processInfo.systemUptime
            }
        } else {
            refNow = loadedIsAbsoluteEpoch ? CFAbsoluteTimeGetCurrent() : ProcessInfo.processInfo.systemUptime
        }
        let elapsed = refNow - loadedAt
        if elapsed <= 0 { return (0.0, true) }
        if elapsed >= dur { return (1.0, false) }
        let t = Float(elapsed / dur)
        let eased = 1.0 - (1.0 - t) * (1.0 - t) * (1.0 - t)
        return (max(0, min(1, eased)), true)
    }

    public func addCard(
        _ rectPt: CGRect,
        radiusPt: Float = 14,
        border: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0.14),
        borderWidthPt: Float = 0.75,
        tint: SIMD4<Float> = SIMD4<Float>(0.12, 0.13, 0.17, 1.0),
        hoverAmount: Float = 0,
        tiltNorm: SIMD2<Float> = .zero,
        maxTiltRad: Float = 0.085,
        liftScale: Float = 1.0,
        shadowStrength: Float = 1.0,
        rgbaTexture: MTLTexture? = nil,
        uvRectOverride: SIMD4<Float>? = nil,
        videoFrame: VideoTextureProvider.VideoFrameTextures? = nil,
        proceduralSeed: Float? = nil,
        mediaFade: Float? = nil,
        mediaLoadedAt: CFTimeInterval? = nil,
        mediaFadeNow: CFTimeInterval? = nil,
        mediaFadeDuration: CFTimeInterval = 0.22,
        skipMediaFade: Bool = false,
        captionBlurHeightPt: Float = 0,
        scrimStrength: Float = 0,
        selectionRingWidthPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let effOpacity = opacity * activeOpacity
        guard rectPt.width > 1, rectPt.height > 1, effOpacity > 0.002 else { return }
        let mediaMode: Float
        let uvRect: SIMD4<Float>
        if let vf = videoFrame {
            mediaMode = 2.0
            uvRect = uvRectOverride ?? Self.aspectFillUV(
                mediaW: Float(vf.width),
                mediaH: Float(vf.height),
                targetW: Float(rectPt.width),
                targetH: Float(rectPt.height)
            )
        } else if let tex = rgbaTexture {
            mediaMode = 1.0
            uvRect = uvRectOverride ?? Self.aspectFillUV(
                mediaW: Float(tex.width),
                mediaH: Float(tex.height),
                targetW: Float(rectPt.width),
                targetH: Float(rectPt.height)
            )
        } else if proceduralSeed != nil {
            mediaMode = 3.0
            uvRect = SIMD4<Float>(0, 0, 1, 1)
        } else {
            mediaMode = 0.0
            uvRect = SIMD4<Float>(0, 0, 1, 1)
        }

        let resolvedMediaFade: Float
        if skipMediaFade {
            resolvedMediaFade = 1.0
        } else if let explicitFade = mediaFade {
            resolvedMediaFade = explicitFade.isFinite ? max(0, min(1, explicitFade)) : 1.0
        } else if let loadedAt = mediaLoadedAt {
            let res = Self.resolveMediaFade(
                loadedAt: loadedAt,
                now: mediaFadeNow,
                duration: mediaFadeDuration,
                skipMediaFade: false,
                reduceMotion: reduceMotion
            )
            resolvedMediaFade = res.fade
            if res.isAnimating { self.isAnimating = true }
        } else {
            resolvedMediaFade = 1.0
        }

        let effRadius = activeStyleTransform?.transformRadius(radiusPt, rectPt: rectPt) ?? radiusPt
        let cardBorder = activeStyleTransform?.transformCardBorder(border, borderWidthPt: borderWidthPt)
            ?? (border: border, borderWidthPt: borderWidthPt)
        let inst = CardInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            uvRect: uvRect,
            borderColor: cardBorder.border,
            tintColor: tint,
            params0: SIMD4<Float>(effRadius * scale, cardBorder.borderWidthPt * scale, hoverAmount, effOpacity),
            params1: SIMD4<Float>(tiltNorm.x, tiltNorm.y, liftScale, shadowStrength),
            params2: SIMD4<Float>(mediaMode, resolvedMediaFade, proceduralSeed ?? 0, time),
            params3: SIMD4<Float>(captionBlurHeightPt * scale, scrimStrength, 0.0, scale),
            params4: SIMD4<Float>(videoFrame != nil ? 1.0 : 0.0, selectionRingWidthPt * scale, 0.0, maxTiltRad)
        )
        let cmd = CardDrawCommand(
            instance: inst,
            rgbaTexture: rgbaTexture,
            videoYTexture: videoFrame?.yTexture,
            videoCbCrTexture: videoFrame?.cbCrTexture,
            retainedRefs: videoFrame?.retainedRefs ?? []
        )
        layerCards[resolvedLayer(layer, defaultLayer: .cards).rawValue].append(cmd)
    }

    /// Draws a first-class textured rounded-rect quad directly inside the UI scene graph,
    /// participating in `RenderLayer`, `withOrderedGroup`, `withClip`, `withOpacity`, continuous
    /// Apple G2 squircle `radiusPt`, optional hairline `border`, and Liquid Glass refraction above it.
    ///
    /// Pass `retainedRefs` (e.g. `IOSurface` or `CVMetalTexture` backing objects) to hold them alive
    /// inside Metal's `cmdBuf.addCompletedHandler` until GPU execution finishes (automatically released
    /// immediately if a frame aborts before commit).
    public func addTexture(
        _ texture: MTLTexture,
        in rectPt: CGRect,
        radiusPt: Float = 0,
        contentMode: TextureContentMode = .fill,
        alphaMode: TextureAlphaMode = .premultiplied,
        uvRect: SIMD4<Float>? = nil,
        flipY: Bool = false,
        nearestSampling: Bool = false,
        tint: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1),
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        retainedRefs: [AnyObject] = [],
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let effOpacity = opacity * activeOpacity
        guard rectPt.width > 0.5, rectPt.height > 0.5, effOpacity > 0.002 else { return }
        guard texture.width > 0, texture.height > 0 else { return }

        var drawRect = rectPt
        var resolvedUV: SIMD4<Float>
        switch contentMode {
        case .stretch:
            resolvedUV = uvRect ?? SIMD4<Float>(0, 0, 1, 1)
        case .fill:
            let baseUV = uvRect ?? SIMD4<Float>(0, 0, 1, 1)
            let uvSpanW = max(1e-4, abs(baseUV.z - baseUV.x))
            let uvSpanH = max(1e-4, abs(baseUV.w - baseUV.y))
            let subFill = Self.aspectFillUV(
                mediaW: Float(texture.width) * uvSpanW,
                mediaH: Float(texture.height) * uvSpanH,
                targetW: Float(rectPt.width),
                targetH: Float(rectPt.height)
            )
            resolvedUV = SIMD4<Float>(
                baseUV.x + (baseUV.z - baseUV.x) * subFill.x,
                baseUV.y + (baseUV.w - baseUV.y) * subFill.y,
                baseUV.x + (baseUV.z - baseUV.x) * subFill.z,
                baseUV.y + (baseUV.w - baseUV.y) * subFill.w
            )
        case .fit:
            let baseUV = uvRect ?? SIMD4<Float>(0, 0, 1, 1)
            resolvedUV = baseUV
            let uvSpanW = max(1e-4, abs(baseUV.z - baseUV.x))
            let uvSpanH = max(1e-4, abs(baseUV.w - baseUV.y))
            let srcW = CGFloat(Float(texture.width) * uvSpanW)
            let srcH = CGFloat(Float(texture.height) * uvSpanH)
            if srcW > 0.5 && srcH > 0.5 {
                let s = min(rectPt.width / srcW, rectPt.height / srcH)
                let fitW = srcW * s
                let fitH = srcH * s
                drawRect = CGRect(
                    x: rectPt.midX - fitW * 0.5,
                    y: rectPt.midY - fitH * 0.5,
                    width: fitW,
                    height: fitH
                )
            }
        }
        if flipY {
            resolvedUV = SIMD4<Float>(resolvedUV.x, resolvedUV.w, resolvedUV.z, resolvedUV.y)
        }

        let alphaModeCode: Float
        switch alphaMode {
        case .straight: alphaModeCode = 0.0
        case .premultiplied: alphaModeCode = 1.0
        case .opaque: alphaModeCode = 2.0
        }

        let safeRadius = radiusPt.isFinite ? max(0, radiusPt) : 0
        let effRadius = activeStyleTransform?.transformRadius(safeRadius, rectPt: drawRect) ?? safeRadius
        let safeBorderW = borderWidthPt.isFinite ? max(0, borderWidthPt) : 0
        let cardBorder = activeStyleTransform?.transformCardBorder(border, borderWidthPt: safeBorderW)
            ?? (border: border, borderWidthPt: safeBorderW)

        let inst = CardInstanceGPU(
            rect: toPx(drawRect),
            clipRect: toClipPx(clipPt),
            uvRect: resolvedUV,
            borderColor: cardBorder.border,
            tintColor: tint,
            params0: SIMD4<Float>(effRadius * scale, cardBorder.borderWidthPt * scale, 0, effOpacity),
            params1: SIMD4<Float>(0, 0, 1.0, 0),
            params2: SIMD4<Float>(6.0, 1.0, alphaModeCode, time),
            params3: SIMD4<Float>(0, 0, nearestSampling ? 1.0 : 0.0, scale),
            params4: .zero
        )
        let cmd = CardDrawCommand(
            instance: inst,
            rgbaTexture: texture,
            videoYTexture: nil,
            videoCbCrTexture: nil,
            retainedRefs: retainedRefs
        )
        layerCards[resolvedLayer(layer, defaultLayer: .cards).rawValue].append(cmd)
    }

    /// Draws a transparent RGBA icon sprite with crisp alpha, optional vertical flip,
    /// and optional nearest-neighbor sampling.
    /// Outside 3D card/rigid-body transforms, when the destination backing-pixel size matches
    /// `texture` 1:1 (within 0.75 px per axis), automatically center-snaps to whole backing pixels
    /// at exact native dimensions and samples via nearest-neighbor for lossless Retina stroke crispness.
    public func addIconSprite(
        _ rectPt: CGRect,
        texture: MTLTexture,
        opacity: Float = 1.0,
        flipY: Bool = false,
        nearestSampling: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        addIconSprite(
            rectPt,
            texture: texture,
            opacity: opacity,
            flipY: flipY,
            nearestSampling: nearestSampling,
            snapToPixels: true,
            clipPt: clipPt,
            layer: layer
        )
    }

    /// Draws a transparent RGBA icon sprite with explicit control over automatic 1:1 backing-pixel
    /// snapping (`snapToPixels: false` opts out for subpixel-animated translation outside `withRigidBody`).
    public func addIconSprite(
        _ rectPt: CGRect,
        texture: MTLTexture,
        opacity: Float = 1.0,
        flipY: Bool = false,
        nearestSampling: Bool = false,
        snapToPixels: Bool,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let effOpacity = opacity * activeOpacity
        guard rectPt.width > 1, rectPt.height > 1, effOpacity > 0.002 else { return }
        var pxRect = toPx(rectPt)
        let texW = Float(texture.width)
        let texH = Float(texture.height)
        let isNative1To1 = snapToPixels
            && activeCardTransform == nil
            && activeRigidBodyTransformDepth == 0
            && texture.width > 0
            && texture.height > 0
            && abs(pxRect.z - texW) < 0.75
            && abs(pxRect.w - texH) < 0.75
        if isNative1To1 {
            pxRect.x = floorf(pxRect.x + (pxRect.z - texW) * 0.5 + 0.5)
            pxRect.y = floorf(pxRect.y + (pxRect.w - texH) * 0.5 + 0.5)
            pxRect.z = texW
            pxRect.w = texH
        }
        let useNearest = nearestSampling || isNative1To1
        let uvRect = flipY ? SIMD4<Float>(0, 1, 1, 0) : SIMD4<Float>(0, 0, 1, 1)
        let inst = CardInstanceGPU(
            rect: pxRect,
            clipRect: toClipPx(clipPt),
            uvRect: uvRect,
            borderColor: .zero,
            tintColor: .zero,
            params0: SIMD4<Float>(0, 0, 0, effOpacity),
            params1: SIMD4<Float>(0, 0, 1.0, 0),
            params2: SIMD4<Float>(4.0, 1.0, 0, time),
            params3: SIMD4<Float>(0, 0, useNearest ? 1.0 : 0.0, scale),
            params4: .zero
        )
        let cmd = CardDrawCommand(
            instance: inst,
            rgbaTexture: texture,
            videoYTexture: nil,
            videoCbCrTexture: nil,
            retainedRefs: []
        )
        layerCards[resolvedLayer(layer, defaultLayer: .overlay).rawValue].append(cmd)
    }

    /// Intersects a pre-built GPU `clipRect` (in pixels) with `activeClipPt` when scoped clipping is active.
    @inline(__always)
    private func intersectExistingClipPx(_ existingClipPx: SIMD4<Float>) -> SIMD4<Float> {
        guard activeClipPt != nil else { return existingClipPx }
        let activePx = toClipPx(nil)
        if activePx.z <= 0 { return existingClipPx }
        if activePx.x < -500_000 { return activePx }
        if existingClipPx.z <= 0 { return activePx }
        if existingClipPx.x < -500_000 { return existingClipPx }
        if existingClipPx.w < 0 { return existingClipPx }
        let x0 = max(existingClipPx.x, activePx.x)
        let y0 = max(existingClipPx.y, activePx.y)
        let x1 = min(existingClipPx.x + existingClipPx.z, activePx.x + activePx.z)
        let y1 = min(existingClipPx.y + existingClipPx.w, activePx.y + activePx.w)
        if x1 <= x0 || y1 <= y0 { return SIMD4<Float>(-1_000_000, -1_000_000, 1, 1) }
        return SIMD4<Float>(x0, y0, x1 - x0, y1 - y0)
    }

    /// Appends a custom pre-built `CardDrawCommand` directly into a render layer (used by custom shader extensions).
    @_spi(ZeroKitGPU) public func appendCardCommand(_ cmd: CardDrawCommand, layer: RenderLayer? = nil) {
        var inst = cmd.instance
        if activeOpacity < 0.9999 {
            inst.params0.w *= activeOpacity
            if inst.params0.w <= 0.002 { return }
        }
        if activeClipPt != nil {
            inst.clipRect = intersectExistingClipPx(inst.clipRect)
        }
        let outCmd = CardDrawCommand(
            instance: inst,
            rgbaTexture: cmd.rgbaTexture,
            videoYTexture: cmd.videoYTexture,
            videoCbCrTexture: cmd.videoCbCrTexture,
            retainedRefs: cmd.retainedRefs
        )
        layerCards[resolvedLayer(layer, defaultLayer: .cards).rawValue].append(outCmd)
    }

    /// Read-only view of cards emitted into `layer` during the current frame.
    @_spi(ZeroKitGPU) public func cards(in layer: RenderLayer) -> [CardDrawCommand] {
        layerCards[layer.rawValue]
    }

    /// Emits a native macOS 8-spoke indeterminate activity spinner (mode 6 GPU SDF).
    public func addActivitySpinner(
        _ rectPt: CGRect,
        phaseSeconds: Float,
        color: SIMD4<Float>? = nil,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let col = color ?? (palette.isLight
            ? SIMD4<Float>(0.15, 0.15, 0.16, increaseContrast ? 0.80 : 0.48)
            : SIMD4<Float>(0.85, 0.85, 0.88, increaseContrast ? 0.90 : 0.62))
        let inst = UIInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            fillColor: col,
            params0: SIMD4<Float>(0, 0, 6.0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, 0, phaseSeconds, scale)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    /// Appends a custom pre-built `UIInstanceGPU` directly into a render layer (used by extended control primitives).
    @_spi(ZeroKitGPU) public func appendUIInstance(_ inst: UIInstanceGPU, vibrancy: GlyphVibrancy = .none, layer: RenderLayer? = nil) {
        var finalInst = inst
        if activeClipPt != nil {
            finalInst.clipRect = intersectExistingClipPx(finalInst.clipRect)
        }
        appendUI(finalInst, vibrancy: vibrancy, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    // MARK: - Retina Text & SF Symbols

    private static func containsRTLScalar(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v >= 0x0590 && v <= 0x08FF) || (v >= 0xFB1D && v <= 0xFDFF) || (v >= 0xFE70 && v <= 0xFEFF) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public func drawText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        role: FontRole = .regular,
        sizePt: CGFloat = 13,
        trackingPt: Float = 0,
        color: SIMD4<Float>,
        opacity: Float = 1.0,
        maxWidthPt: CGFloat? = nil,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        vibrancy: GlyphVibrancy = .none,
        applyTextScale: Bool = true
    ) -> Float {
        let effOpacity = opacity * activeOpacity
        guard !text.isEmpty, effOpacity > 0.002 else { return 0 }
        let effSizePt = effectiveFontSizePt(sizePt, applyTextScale: applyTextScale)
        let effectiveRTL = isRTL ?? self.isRTL
        let useDirectTruncate = !effectiveRTL && maxWidthPt != nil && !Self.containsRTLScalar(text)
        let shaped: ShapedLine
        var directMaxW: Float? = nil
        if useDirectTruncate, let mw = maxWidthPt {
            guard mw > 4 else { return 0 }
            shaped = atlas.shapeLine(text: text, role: role, sizePt: effSizePt, scale: scale, isRTL: false, trackingPt: trackingPt)
            if shaped.widthPt > Float(mw) {
                directMaxW = Float(mw)
            }
        } else {
            let fitted = maxWidthPt.map { atlas.truncateSingleLine(text: text, role: role, sizePt: effSizePt, maxWidthPt: $0, trackingPt: trackingPt) } ?? text
            guard !fitted.isEmpty else { return 0 }
            shaped = atlas.shapeLine(text: fitted, role: role, sizePt: effSizePt, scale: scale, isRTL: effectiveRTL, trackingPt: trackingPt)
        }
        let clipPx = toClipPx(clipPt)
        let styled = activeStyleTransform?.transformGlyph(color: color, vibrancy: vibrancy, isLightMode: hostIsLightMode, sizePt: effSizePt)
            ?? (color: color, vibrancy: vibrancy, glyphHint: -Float(effSizePt))
        let finalColor = SIMD4<Float>(styled.color.x, styled.color.y, styled.color.z, styled.color.w * effOpacity)
        let glyphHint = styled.glyphHint
        let oxPt = Float(subCanvasOffsetPt.x)
        let oyPt = Float(subCanvasOffsetPt.y)
        let snapPixels = (activeCardTransform == nil)
        let baselineYPx = snapPixels ? floorf((yPt + oyPt + shaped.ascentPt) * scale + 0.502) : ((yPt + oyPt + shaped.ascentPt) * scale)
        let originXPx = snapPixels ? floorf((xPt + oxPt) * scale + 0.502) : ((xPt + oxPt) * scale)
        let effVib = styled.vibrancy
        let vMode = Float(effVib.rawValue)
        let ct0: SIMD4<Float>
        let ct1: SIMD4<Float>
        if let t = activeCardTransform {
            ct0 = SIMD4<Float>(t.centerPx.x, t.centerPx.y, t.tiltX, t.tiltY)
            ct1 = SIMD4<Float>(t.scale, t.focalPx, 0, 0)
        } else {
            ct0 = .zero
            ct1 = .zero
        }

        let layerIdx = resolvedLayer(layer, defaultLayer: .baseChrome).rawValue
        @inline(__always)
        func emitGlyph(_ g: PositionedGlyph, xOffsetPt: Float) {
            let e = g.entry
            let gx: Float
            let gy: Float
            let gw: Float
            let gh: Float
            if snapPixels {
                gx = originXPx + floorf((g.xPt + xOffsetPt) * scale + 0.502) + floorf(e.bearingXPt * scale + 0.502)
                gy = baselineYPx - floorf(g.yPt * scale + 0.502) - floorf(e.bearingYPt * scale + 0.502) - floorf(e.heightPt * scale + 0.502)
                gw = (e.widthPt * scale).rounded()
                gh = (e.heightPt * scale).rounded()
            } else {
                gx = originXPx + (g.xPt + xOffsetPt + e.bearingXPt) * scale
                gy = baselineYPx - (g.yPt + e.bearingYPt + e.heightPt) * scale
                gw = e.widthPt * scale
                gh = e.heightPt * scale
            }
            let pageIdx = e.pageIndex
            let inst = GlyphInstanceGPU(
                rect: SIMD4<Float>(gx, gy, gw, gh),
                uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
                color: finalColor,
                clipRect: clipPx,
                isColorGlyph: e.isColor ? 1.0 : 0.0,
                isR8Mono: e.isR8 ? 1.0 : 0.0,
                vibrancyMode: e.isColor ? 0.0 : vMode,
                glyphHint: e.isColor ? 0.0 : glyphHint,
                cardTransform0: ct0,
                cardTransform1: ct1
            )
            let effectiveVibrancy: GlyphVibrancy = e.isColor ? .none : effVib
            switch effectiveVibrancy {
            case .none:
                while layerGlyphs[layerIdx].count <= pageIdx { layerGlyphs[layerIdx].append([]) }
                layerGlyphs[layerIdx][pageIdx].append(inst)
            case .plusLighter:
                while layerVibrantLighterGlyphs[layerIdx].count <= pageIdx { layerVibrantLighterGlyphs[layerIdx].append([]) }
                layerVibrantLighterGlyphs[layerIdx][pageIdx].append(inst)
            case .plusDarker:
                while layerVibrantDarkerGlyphs[layerIdx].count <= pageIdx { layerVibrantDarkerGlyphs[layerIdx].append([]) }
                layerVibrantDarkerGlyphs[layerIdx][pageIdx].append(inst)
            }
        }

        if let maxW = directMaxW {
            let ell = atlas.shapeLine(text: "…", role: role, sizePt: effSizePt, scale: scale, isRTL: false, trackingPt: trackingPt)
            let availW = max(0, maxW - ell.widthPt)
            var lastRightPt: Float = 0
            for g in shaped.glyphs {
                let gRight = g.xPt + max(0, g.entry.bearingXPt) + g.entry.widthPt
                if gRight > availW { break }
                emitGlyph(g, xOffsetPt: 0)
                lastRightPt = max(lastRightPt, gRight)
            }
            let ellOrigin = lastRightPt > 0 ? (lastRightPt + 0.5) : 0
            for eg in ell.glyphs {
                emitGlyph(eg, xOffsetPt: ellOrigin)
            }
            return min(maxW, ellOrigin + ell.widthPt)
        } else {
            for g in shaped.glyphs {
                emitGlyph(g, xOffsetPt: 0)
            }
            return shaped.widthPt
        }
    }

    /// Draws a single line with a soft multi-tap blurred drop shadow.
    @discardableResult
    public func drawShadowedText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        role: FontRole = .regular,
        sizePt: CGFloat = 14,
        trackingPt: Float = 0,
        color: SIMD4<Float>,
        shadowAlpha: Float = 0.45,
        shadowOffsetYPt: Float = 1.0,
        opacity: Float = 1.0,
        maxWidthPt: CGFloat? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) -> Float {
        if shadowAlpha > 0.01 {
            let spread: Float = 1.15
            let haloColor = SIMD4<Float>(0, 0, 0, shadowAlpha * 0.22)
            let coreColor = SIMD4<Float>(0, 0, 0, shadowAlpha * 0.34)
            let sy = yPt + shadowOffsetYPt
            _ = drawText(text, xPt: xPt - spread, yPt: sy - spread * 0.5, role: role, sizePt: sizePt, trackingPt: trackingPt, color: haloColor, opacity: opacity, maxWidthPt: maxWidthPt, clipPt: clipPt, layer: layer)
            _ = drawText(text, xPt: xPt + spread, yPt: sy - spread * 0.5, role: role, sizePt: sizePt, trackingPt: trackingPt, color: haloColor, opacity: opacity, maxWidthPt: maxWidthPt, clipPt: clipPt, layer: layer)
            _ = drawText(text, xPt: xPt - spread, yPt: sy + spread, role: role, sizePt: sizePt, trackingPt: trackingPt, color: haloColor, opacity: opacity, maxWidthPt: maxWidthPt, clipPt: clipPt, layer: layer)
            _ = drawText(text, xPt: xPt + spread, yPt: sy + spread, role: role, sizePt: sizePt, trackingPt: trackingPt, color: haloColor, opacity: opacity, maxWidthPt: maxWidthPt, clipPt: clipPt, layer: layer)
            _ = drawText(text, xPt: xPt, yPt: sy, role: role, sizePt: sizePt, trackingPt: trackingPt, color: coreColor, opacity: opacity, maxWidthPt: maxWidthPt, clipPt: clipPt, layer: layer)
        }
        return drawText(text, xPt: xPt, yPt: yPt, role: role, sizePt: sizePt, trackingPt: trackingPt, color: color, opacity: opacity, maxWidthPt: maxWidthPt, clipPt: clipPt, layer: layer)
    }

    /// Draws multi-line wrapped text and returns the total rendered height in points.
    @discardableResult
    public func drawWrappedText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        maxWidthPt: Float,
        role: FontRole = .regular,
        sizePt: CGFloat = 14,
        lineSpacingPt: Float = 3,
        maxLines: Int = 2,
        trackingPt: Float = 0,
        color: SIMD4<Float>,
        opacity: Float = 1.0,
        alignRight: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        vibrancy: GlyphVibrancy = .none,
        applyTextScale: Bool = true
    ) -> Float {
        guard !text.isEmpty, maxWidthPt > 8, opacity > 0.005 else { return 0 }
        let effSizePt = effectiveFontSizePt(sizePt, applyTextScale: applyTextScale)
        let lines = atlas.wrapLines(
            text: text,
            role: role,
            sizePt: effSizePt,
            maxWidthPt: CGFloat(maxWidthPt),
            maxLines: maxLines,
            trackingPt: trackingPt
        )
        var cursorY = yPt
        let sizeF = Float(effSizePt)
        let baseLineH = applyTextScale ? atlas.lineHeight(role: role, sizePt: effSizePt, multiplier: 1.24) : (sizeF * 1.24)
        let lineHeight = baseLineH + lineSpacingPt
        let useRightAlign = alignRight || isRTL
        for (idx, line) in lines.enumerated() {
            let drawX: Float
            if useRightAlign {
                let w = Float(atlas.measureWidth(text: line.text, role: role, sizePt: effSizePt, trackingPt: trackingPt))
                drawX = xPt + maxWidthPt - w
            } else {
                drawX = xPt
            }
            _ = drawText(
                line.text,
                xPt: drawX,
                yPt: cursorY,
                role: role,
                sizePt: effSizePt,
                trackingPt: trackingPt,
                color: color,
                opacity: opacity,
                clipPt: clipPt,
                layer: layer,
                vibrancy: vibrancy,
                applyTextScale: false
            )
            cursorY += (idx < lines.count - 1) ? lineHeight : baseLineH
        }
        return cursorY - yPt
    }

    /// Draws a single line using an arbitrary `FontDescriptor` (custom `.ttf`/`.otf` family,
    /// real SF Mono / New York / SF Pro Rounded, tabular numerals, or variable-font axes).
    /// Draws text using a `FontDescriptor` and an atomic `Ink` value.
    @discardableResult
    public func drawText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        font descriptor: FontDescriptor,
        sizePt: CGFloat = 13,
        trackingPt: Float = 0,
        ink: Ink,
        opacity: Float = 1.0,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        applyTextScale: Bool = true
    ) -> Float {
        drawText(
            text,
            xPt: xPt,
            yPt: yPt,
            font: descriptor,
            sizePt: sizePt,
            trackingPt: trackingPt,
            color: ink.color,
            opacity: opacity,
            isRTL: isRTL,
            clipPt: clipPt,
            layer: layer,
            vibrancy: ink.vibrancy,
            applyTextScale: applyTextScale
        )
    }

    @discardableResult
    public func drawText(
        _ text: String,
        xPt: Float,
        yPt: Float,
        font descriptor: FontDescriptor,
        sizePt: CGFloat = 13,
        trackingPt: Float = 0,
        color: SIMD4<Float>,
        opacity: Float = 1.0,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        vibrancy: GlyphVibrancy = .none,
        applyTextScale: Bool = true
    ) -> Float {
        let effOpacity = opacity * activeOpacity
        guard !text.isEmpty, effOpacity > 0.002 else { return 0 }
        let effSizePt = effectiveFontSizePt(sizePt, applyTextScale: applyTextScale)
        let effectiveRTL = isRTL ?? self.isRTL
        let shaped = atlas.shapeLine(
            text: text,
            descriptor: descriptor,
            sizePt: effSizePt,
            scale: scale,
            isRTL: effectiveRTL,
            trackingPt: trackingPt
        )
        let clipPx = toClipPx(clipPt)
        let styled = activeStyleTransform?.transformGlyph(color: color, vibrancy: vibrancy, isLightMode: hostIsLightMode, sizePt: effSizePt)
            ?? (color: color, vibrancy: vibrancy, glyphHint: -Float(effSizePt))
        let finalColor = SIMD4<Float>(styled.color.x, styled.color.y, styled.color.z, styled.color.w * effOpacity)
        let oxPt = Float(subCanvasOffsetPt.x)
        let oyPt = Float(subCanvasOffsetPt.y)
        let snapPixels = (activeCardTransform == nil)
        let baselineYPx = snapPixels ? floorf((yPt + oyPt + shaped.ascentPt) * scale + 0.502) : ((yPt + oyPt + shaped.ascentPt) * scale)
        let originXPx = snapPixels ? floorf((xPt + oxPt) * scale + 0.502) : ((xPt + oxPt) * scale)
        let effVib = styled.vibrancy
        let vMode = Float(effVib.rawValue)
        let ct0 = activeCardTransform.map { SIMD4<Float>($0.centerPx.x, $0.centerPx.y, $0.tiltX, $0.tiltY) } ?? .zero
        let ct1 = activeCardTransform.map { SIMD4<Float>($0.scale, $0.focalPx, 0, 0) } ?? .zero
        let layerIdx = resolvedLayer(layer, defaultLayer: .baseChrome).rawValue

        for g in shaped.glyphs {
            let e = g.entry
            let gx = snapPixels
                ? originXPx + floorf(g.xPt * scale + 0.502) + floorf(e.bearingXPt * scale + 0.502)
                : originXPx + (g.xPt + e.bearingXPt) * scale
            let gy = snapPixels
                ? baselineYPx - floorf(g.yPt * scale + 0.502) - floorf(e.bearingYPt * scale + 0.502) - floorf(e.heightPt * scale + 0.502)
                : baselineYPx - (g.yPt + e.bearingYPt + e.heightPt) * scale
            let gw = snapPixels ? (e.widthPt * scale).rounded() : (e.widthPt * scale)
            let gh = snapPixels ? (e.heightPt * scale).rounded() : (e.heightPt * scale)
            let pageIdx = e.pageIndex
            let inst = GlyphInstanceGPU(
                rect: SIMD4<Float>(gx, gy, gw, gh),
                uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
                color: finalColor,
                clipRect: clipPx,
                isColorGlyph: e.isColor ? 1.0 : 0.0,
                isR8Mono: e.isR8 ? 1.0 : 0.0,
                vibrancyMode: e.isColor ? 0.0 : vMode,
                glyphHint: e.isColor ? 0.0 : styled.glyphHint,
                cardTransform0: ct0,
                cardTransform1: ct1
            )
            let effectiveVibrancy: GlyphVibrancy = e.isColor ? .none : effVib
            switch effectiveVibrancy {
            case .none:
                while layerGlyphs[layerIdx].count <= pageIdx { layerGlyphs[layerIdx].append([]) }
                layerGlyphs[layerIdx][pageIdx].append(inst)
            case .plusLighter:
                while layerVibrantLighterGlyphs[layerIdx].count <= pageIdx { layerVibrantLighterGlyphs[layerIdx].append([]) }
                layerVibrantLighterGlyphs[layerIdx][pageIdx].append(inst)
            case .plusDarker:
                while layerVibrantDarkerGlyphs[layerIdx].count <= pageIdx { layerVibrantDarkerGlyphs[layerIdx].append([]) }
                layerVibrantDarkerGlyphs[layerIdx][pageIdx].append(inst)
            }
        }
        return shaped.widthPt
    }

    private func projectCardTransformRectPt(_ rectPt: CGRect) -> CGRect {
        guard let ct = activeCardTransform else { return rectPt }
        let ox = Float(subCanvasOffsetPt.x)
        let oy = Float(subCanvasOffsetPt.y)
        let cy = cosf(ct.tiltY), sy = sinf(ct.tiltY)
        let cx = cosf(ct.tiltX), sx = sinf(ct.tiltX)
        let focal = max(ct.focalPx, 320.0)
        func projectPt(_ xPt: CGFloat, _ yPt: CGFloat) -> CGPoint {
            let px = (Float(xPt) + ox) * scale
            let py = (Float(yPt) + oy) * scale
            let lx = (px - ct.centerPx.x) * ct.scale
            let ly = (py - ct.centerPx.y) * ct.scale
            let p1x = lx * cy
            let p1z = -lx * sy
            let p2y = ly * cx - p1z * sx
            let p2z = ly * sx + p1z * cx
            let clipW = max(focal - p2z, 200.0) / focal
            let projPxX = ct.centerPx.x + p1x / clipW
            let projPxY = ct.centerPx.y + p2y / clipW
            return CGPoint(x: CGFloat(projPxX / scale - ox), y: CGFloat(projPxY / scale - oy))
        }
        let c0 = projectPt(rectPt.minX, rectPt.minY)
        let c1 = projectPt(rectPt.maxX, rectPt.minY)
        let c2 = projectPt(rectPt.minX, rectPt.maxY)
        let c3 = projectPt(rectPt.maxX, rectPt.maxY)
        let minX = min(min(c0.x, c1.x), min(c2.x, c3.x))
        let maxX = max(max(c0.x, c1.x), max(c2.x, c3.x))
        let minY = min(min(c0.y, c1.y), min(c2.y, c3.y))
        let maxY = max(max(c0.y, c1.y), max(c2.y, c3.y))
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    /// Lays out and draws a multi-style `AttributedText` paragraph (mixed fonts, colors,
    /// inline background pills, underlines, strikethroughs, and links). Returns the layout with
    /// exact hit-testable link rects relative to `(xPt, yPt)`.
    @discardableResult
    public func drawAttributedText(
        _ attributed: AttributedText,
        xPt: Float,
        yPt: Float,
        maxWidthPt: CGFloat,
        lineSpacingPt: Float = 3.0,
        opacity: Float = 1.0,
        vibrancy: GlyphVibrancy = .none,
        isRTL: Bool? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        registerLinkHitRegions: Bool = false,
        linkZOrder: Int = 30
    ) -> AttributedLayout {
        let effOpacity = opacity * activeOpacity
        let effectiveRTL = isRTL ?? self.isRTL
        let layout = atlas.layoutAttributedText(
            attributed,
            maxWidthPt: maxWidthPt,
            scale: scale,
            lineSpacingPt: lineSpacingPt,
            isRTL: effectiveRTL
        )
        guard effOpacity > 0.002 else { return layout }
        let targetLayer = resolvedLayer(layer, defaultLayer: .baseChrome)
        let layerIdx = targetLayer.rawValue
        let clipPx = toClipPx(clipPt)
        let oxPt = Float(subCanvasOffsetPt.x)
        let oyPt = Float(subCanvasOffsetPt.y)
        let snapPixels = (activeCardTransform == nil)
        let originXPx = snapPixels ? floorf((xPt + oxPt) * scale + 0.502) : ((xPt + oxPt) * scale)
        let ct0 = activeCardTransform.map { SIMD4<Float>($0.centerPx.x, $0.centerPx.y, $0.tiltX, $0.tiltY) } ?? .zero
        let ct1 = activeCardTransform.map { SIMD4<Float>($0.scale, $0.focalPx, 0, 0) } ?? .zero

        for line in layout.lines {
            let baselineYPx = snapPixels ? floorf((yPt + oyPt + line.baselineYPt) * scale + 0.502) : ((yPt + oyPt + line.baselineYPt) * scale)
            for run in line.runs {
                let runWorldRect = run.rectPt.offsetBy(dx: CGFloat(xPt), dy: CGFloat(yPt))
                let styled = activeStyleTransform?.transformGlyph(color: run.color, vibrancy: vibrancy, isLightMode: hostIsLightMode, sizePt: run.sizePt)
                    ?? (color: run.color, vibrancy: vibrancy, glyphHint: -Float(run.sizePt))
                // Pass local `opacity` (NOT `effOpacity`) to `addRect` because `appendUI` applies `activeOpacity` once!
                if let bg = run.backgroundColor, bg.w > 0.002 {
                    let pill = projectCardTransformRectPt(runWorldRect.insetBy(dx: -3, dy: -1))
                    addRect(
                        pill,
                        radiusPt: run.backgroundCornerRadiusPt,
                        fill: SIMD4(bg.x, bg.y, bg.z, bg.w),
                        opacity: opacity,
                        clipPt: clipPt,
                        layer: targetLayer
                    )
                }
                let finalGlyphColor = SIMD4<Float>(styled.color.x, styled.color.y, styled.color.z, styled.color.w * effOpacity)
                let effVib = styled.vibrancy
                let vMode = Float(effVib.rawValue)
                for g in run.glyphs {
                    let e = g.entry
                    let gx = snapPixels
                        ? originXPx + floorf(g.xPt * scale + 0.502) + floorf(e.bearingXPt * scale + 0.502)
                        : originXPx + (g.xPt + e.bearingXPt) * scale
                    let gy = snapPixels
                        ? baselineYPx - floorf(g.yPt * scale + 0.502) - floorf(e.bearingYPt * scale + 0.502) - floorf(e.heightPt * scale + 0.502)
                        : baselineYPx - (g.yPt + e.bearingYPt + e.heightPt) * scale
                    let gw = snapPixels ? (e.widthPt * scale).rounded() : (e.widthPt * scale)
                    let gh = snapPixels ? (e.heightPt * scale).rounded() : (e.heightPt * scale)
                    let pageIdx = e.pageIndex
                    let inst = GlyphInstanceGPU(
                        rect: SIMD4<Float>(gx, gy, gw, gh),
                        uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
                        color: finalGlyphColor,
                        clipRect: clipPx,
                        isColorGlyph: e.isColor ? 1.0 : 0.0,
                        isR8Mono: e.isR8 ? 1.0 : 0.0,
                        vibrancyMode: e.isColor ? 0.0 : vMode,
                        glyphHint: e.isColor ? 0.0 : styled.glyphHint,
                        cardTransform0: ct0,
                        cardTransform1: ct1
                    )
                    let effectiveVibrancy: GlyphVibrancy = e.isColor ? .none : effVib
                    switch effectiveVibrancy {
                    case .none:
                        while layerGlyphs[layerIdx].count <= pageIdx { layerGlyphs[layerIdx].append([]) }
                        layerGlyphs[layerIdx][pageIdx].append(inst)
                    case .plusLighter:
                        while layerVibrantLighterGlyphs[layerIdx].count <= pageIdx { layerVibrantLighterGlyphs[layerIdx].append([]) }
                        layerVibrantLighterGlyphs[layerIdx][pageIdx].append(inst)
                    case .plusDarker:
                        while layerVibrantDarkerGlyphs[layerIdx].count <= pageIdx { layerVibrantDarkerGlyphs[layerIdx].append([]) }
                        layerVibrantDarkerGlyphs[layerIdx][pageIdx].append(inst)
                    }
                }
                if run.underline {
                    let ulRect = projectCardTransformRectPt(CGRect(x: runWorldRect.minX, y: CGFloat(yPt + run.baselineYPt) + 1.5, width: runWorldRect.width, height: 1.0))
                    addRect(ulRect, radiusPt: 0.5, fill: styled.color, opacity: opacity, clipPt: clipPt, layer: targetLayer)
                }
                if run.strikethrough {
                    let stRect = projectCardTransformRectPt(CGRect(x: runWorldRect.minX, y: runWorldRect.midY, width: runWorldRect.width, height: 1.0))
                    addRect(stRect, radiusPt: 0.5, fill: styled.color, opacity: opacity, clipPt: clipPt, layer: targetLayer)
                }
            }
        }
        if registerLinkHitRegions {
            for link in layout.links {
                let seq = attributedLinkCounter
                attributedLinkCounter += 1
                let r = projectCardTransformRectPt(link.rectPt.offsetBy(dx: CGFloat(xPt), dy: CGFloat(yPt)))
                let trimmed = link.text.trimmingCharacters(in: .whitespacesAndNewlines)
                registerHit(HitRegion(
                    id: "\(link.linkID)_\(seq)",
                    actionID: link.linkID,
                    rectPt: r,
                    clipRectPt: clipPt,
                    zOrder: linkZOrder,
                    role: .link,
                    label: trimmed.isEmpty ? link.linkID : trimmed,
                    cursor: .pointingHand
                ))
            }
        }
        return layout
    }

    @discardableResult
    public func drawSymbol(
        _ name: String,
        centerXPt: Float,
        centerYPt: Float,
        pointSize: CGFloat = 14,
        drawScale: Float = 1.0,
        role: FontRole = .medium,
        color: SIMD4<Float>,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil,
        vibrancy: GlyphVibrancy = .none,
        renderingMode: CanvasSymbolRenderingMode = .monochrome
    ) -> Bool {
        let effOpacity = opacity * activeOpacity
        guard effOpacity > 0.002,
              let e = atlas.symbolEntry(name: name, pointSize: pointSize, role: role, scale: scale, renderingMode: renderingMode) else {
            return false
        }
        let isColorSymbol = !e.isR8
        let clipPx = toClipPx(clipPt)
        let styled = isColorSymbol
            ? (color: SIMD4<Float>(1, 1, 1, effOpacity), vibrancy: GlyphVibrancy.none, glyphHint: Float(0))
            : (activeStyleTransform?.transformGlyph(color: color, vibrancy: vibrancy, isLightMode: hostIsLightMode, sizePt: pointSize)
                ?? (color: color, vibrancy: vibrancy, glyphHint: 0))
        let finalColor = isColorSymbol
            ? SIMD4<Float>(1, 1, 1, effOpacity)
            : SIMD4<Float>(styled.color.x, styled.color.y, styled.color.z, styled.color.w * effOpacity)
        let effVib: GlyphVibrancy = isColorSymbol ? .none : styled.vibrancy
        let effScale = scale * max(0.05, drawScale)
        let cxPt = centerXPt + Float(subCanvasOffsetPt.x)
        let cyPt = centerYPt + Float(subCanvasOffsetPt.y)
        let snapPixels = (activeCardTransform == nil) && abs(drawScale - 1.0) <= 0.001
        let gw: Float
        let gh: Float
        let gx: Float
        let gy: Float
        if !snapPixels {
            // Preserve exact subpixel center during continuous GPU scale or 3D card tilt animations
            gw = e.widthPt * effScale
            gh = e.heightPt * effScale
            gx = cxPt * scale - gw * 0.5
            gy = cyPt * scale - gh * 0.5
        } else {
            gw = (e.widthPt * scale).rounded()
            gh = (e.heightPt * scale).rounded()
            gx = (cxPt * scale - gw * 0.5).rounded()
            gy = (cyPt * scale - gh * 0.5).rounded()
        }

        let ct0: SIMD4<Float>
        let ct1: SIMD4<Float>
        if let t = activeCardTransform {
            ct0 = SIMD4<Float>(t.centerPx.x, t.centerPx.y, t.tiltX, t.tiltY)
            ct1 = SIMD4<Float>(t.scale, t.focalPx, 0, 0)
        } else {
            ct0 = .zero
            ct1 = .zero
        }

        let layerIdx = resolvedLayer(layer, defaultLayer: .baseChrome).rawValue
        let pageIdx = e.pageIndex
        let inst = GlyphInstanceGPU(
            rect: SIMD4<Float>(gx, gy, gw, gh),
            uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
            color: finalColor,
            clipRect: clipPx,
            isColorGlyph: isColorSymbol ? 1 : 0,
            isR8Mono: e.isR8 ? 1 : 0,
            vibrancyMode: Float(effVib.rawValue),
            cardTransform0: ct0,
            cardTransform1: ct1
        )
        switch effVib {
        case .none:
            while layerGlyphs[layerIdx].count <= pageIdx { layerGlyphs[layerIdx].append([]) }
            layerGlyphs[layerIdx][pageIdx].append(inst)
        case .plusLighter:
            while layerVibrantLighterGlyphs[layerIdx].count <= pageIdx { layerVibrantLighterGlyphs[layerIdx].append([]) }
            layerVibrantLighterGlyphs[layerIdx][pageIdx].append(inst)
        case .plusDarker:
            while layerVibrantDarkerGlyphs[layerIdx].count <= pageIdx { layerVibrantDarkerGlyphs[layerIdx].append([]) }
            layerVibrantDarkerGlyphs[layerIdx][pageIdx].append(inst)
        }
        return true
    }

}
