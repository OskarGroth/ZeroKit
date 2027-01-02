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
    /// When `true`, suppresses macOS 26/27 Liquid Glass control lift lenses (reset to `false` on `beginFrame`).
    public var suppressesGlassLiftLens: Bool = false
    /// Resolved scene surface polarity (`true` = Light Mode, `false` = Dark Mode).
    /// Initialized from `beginFrame(isLightMode:)` and updated automatically by `ZeroKitUI`'s `Theme` / `paletteOverride`.
    public var isLightMode: Bool = false
    /// Updates both `isLightMode` and (when behind-window luminance is absent) `adaptiveGlassIsLight`.
    public func syncResolvedSurfacePolarity(_ isLight: Bool) {
        self.isLightMode = isLight
        if behindWindowLuma == nil && !hasExplicitAdaptiveGlassPolarity {
            self.adaptiveGlassIsLight = isLight
        }
    }
    /// Semantic ID of the control currently pressed with the pointer inside its bounds (set by host view).
    public var pressedElementID: String? = nil
    /// Current pointer / touch position in logical viewport points (used for interactive Liquid Glass specular bloom).
    public var pointerPositionPt: CGPoint? = nil
    /// Type-safe persistent per-context extension storage allowing higher-level modules (`ZeroKitUI`, Showcase, apps)
    /// to attach persistent context config (e.g. `Theme`) without bloating `ZeroKitCore`.
    /// Copied across contexts by `copyExtensionStorage(from:)`.
    public var extensionStorage: [ObjectIdentifier: Any] = [:]
    /// Type-safe per-frame extension storage cleared automatically on every `beginFrame(...)`
    /// and never shared across contexts by `copyExtensionStorage(from:)`.
    public var frameStorage: [ObjectIdentifier: Any] = [:]
    /// Type-safe per-frame attachments forwarded immutably onto `RenderScene.sceneAttachments` (cleared on `beginFrame`).
    public var sceneAttachments: [ObjectIdentifier: Any] = [:]
    /// Copies persistent `extensionStorage` entries and `beginFrameHooks` from `other` into this context
    /// without aliasing per-frame `frameStorage` state.
    public func copyExtensionStorage(from other: RenderContext) {
        self.extensionStorage = other.extensionStorage
        self.beginFrameHooks = other.beginFrameHooks
    }
    private var beginFrameHooks: [(RenderContext) -> Void] = []
    /// Registers a persistent per-context callback invoked at the end of every `beginFrame(...)`.
    public func registerBeginFrameHook(_ hook: @escaping (RenderContext) -> Void) {
        beginFrameHooks.append(hook)
    }
    private var preFinishHooks: [(RenderContext) -> Void] = []
    /// Registers a per-frame callback invoked at the start of `finishScene()` (cleared automatically on `beginFrame`).
    /// Use for emitting late frame geometry (e.g. automatic focus rings) before post-emit transforms run.
    public func registerPreFinishHook(_ hook: @escaping (RenderContext) -> Void) {
        preFinishHooks.append(hook)
    }
    private var postEmitHooks: [(RenderContext) -> Void] = []
    private var finalizedHooksGeneration: UInt64 = UInt64.max
    /// Registers a per-frame callback invoked in `finishScene()` AFTER `preFinishHooks` and `onBeforeFinishScene`
    /// (ideal for post-emit geometry transforms such as Showcase Time Machine or Stage3D uniform packing).
    public func registerPostEmitHook(_ hook: @escaping (RenderContext) -> Void) {
        postEmitHooks.append(hook)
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
        let t = behindWindowLuma ?? (isLightMode ? 0.85 : 0.15)
        var out = OKLab.lerpRGBA(darkTint, lightTint, t: t)
        let boost = (midtoneAlphaBoost.isFinite ? max(0, min(0.5, midtoneAlphaBoost)) : 0) * adaptiveMidtoneContrastBoost
        out.w = min(0.95, out.w + boost)
        return out
    }

    /// Current active layer for calls that omit an explicit `layer:` override.
    public var activeLayer: RenderLayer = .baseChrome
    /// Sub-canvas translation offset in points (used by `withSubCanvas` for unified shell composition).
    public private(set) var subCanvasOffsetPt: CGPoint = .zero
    public private(set) var subCanvasZOrderOffset: Int = 0
    public private(set) var subCanvasRemapToShell: Bool = false
    public private(set) var subCanvasActionPrefix: String? = nil

    private var activeRigidBodyTransformDepth: Int = 0
    private var attributedLinkCounter: Int = 0

    public private(set) var time: Float = 0
    /// Monotonic counter incremented on every `beginFrame(...)`, allowing external modules storing
    /// per-frame state in `extensionStorage` to detect fresh frames with zero core coupling.
    public private(set) var frameGeneration: UInt64 = 0
    public var contentOriginXPt: CGFloat { isRTL ? trailingSafeAreaPt : leadingSafeAreaPt }
    public var contentWidthPt: CGFloat { max(0, viewportPt.width - leadingSafeAreaPt - trailingSafeAreaPt) }
    public var contentBoundsPt: CGRect {
        CGRect(x: contentOriginXPt, y: 0, width: contentWidthPt, height: viewportPt.height)
    }

    public var backdrop = BackdropConfig()
    @_spi(ZeroKitGPU) public var backdropAuxParams: SIMD2<Float> = .zero
    public var clearColor = SIMD4<Float>(0.048, 0.052, 0.064, 1.0)
    /// Raw uniform bytes bound at `buffer(3)` for custom `ShaderLibraryOverride` extensions.
    @_spi(ZeroKitGPU) public var shaderExtensionUniforms: [UInt8] = []
    /// Optional per-`RenderLayer.rawValue` override bytes bound at `buffer(3)` for custom shader extensions.
    @_spi(ZeroKitGPU) public var layerShaderExtensionUniforms: [Int: [UInt8]] = [:]
    /// Packs `value` as raw bytes into `shaderExtensionUniforms` (or `layerShaderExtensionUniforms[layer.rawValue]`).
    @_spi(ZeroKitGPU) public func setShaderExtensionUniforms<T>(_ value: T, forLayer layer: RenderLayer? = nil) {
        var copy = value
        let bytes = withUnsafeBytes(of: &copy) { Array($0) }
        if let layer {
            layerShaderExtensionUniforms[layer.rawValue] = bytes
        } else {
            shaderExtensionUniforms = bytes
        }
    }
    /// When `true`, routes all UI modes through the general `uiSurfaceFragment` instead of specialized fast-path PSOs.
    @_spi(ZeroKitGPU) public var disableFastUIPaths: Bool = false
    /// When `true`, forces `ScrollEdgePocket` to refresh the blur pyramid for transformed upper layers.
    @_spi(ZeroKitGPU) public var forcesScrollPocketBlurRefresh: Bool = false
    /// Bitmask of `RenderLayer.rawValue` layers whose default glyph pass is owned by custom `CompositorRenderHooks`.
    @_spi(ZeroKitGPU) public var suppressedGlyphLayerMask: UInt16 = 0
    /// When `true`, automated contrast audits skip this frame.
    public var auditSkipContrastCheck: Bool = false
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
    private var explicitSharpSceneTextureRequested: Bool = false
    /// Optional immutable host-owned frame payload captured onto `RenderScene` by `finishScene()`.
    public var userPayload: AnyObject? = nil
    /// Additional objects (e.g. live CVMetalTexture / IOSurface refs) kept alive until GPU command buffer completion.
    public var retainedFrameRefs: [AnyObject] = []
    /// Active sub-canvas action/ID prefix inside `withSubCanvas(...)`.
    public var currentSubCanvasActionPrefix: String { subCanvasActionPrefix ?? "" }

    private var layerUI: [[UIInstanceGPU]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerUIVibrancy: [[GlyphVibrancy]] = Array(repeating: [], count: RenderLayer.allCases.count)
    private var layerQuads: [[TexturedQuadDrawCommand]] = Array(repeating: [], count: RenderLayer.allCases.count)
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
        let effectiveLight = isLightModeOverride ?? isLightMode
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
    public func addAlphaCutout(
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
        self.suppressesGlassLiftLens = false
        self.systemAccentColor = systemAccentColor
        self.isLightMode = isLightMode
        self.frameStorage.removeAll(keepingCapacity: true)
        self.sceneAttachments.removeAll(keepingCapacity: true)
        self.preFinishHooks.removeAll(keepingCapacity: true)
        self.postEmitHooks.removeAll(keepingCapacity: true)
        self.shaderExtensionUniforms.removeAll(keepingCapacity: true)
        self.layerShaderExtensionUniforms.removeAll(keepingCapacity: true)
        self.disableFastUIPaths = false
        self.forcesScrollPocketBlurRefresh = false
        self.suppressedGlyphLayerMask = 0
        self.auditSkipContrastCheck = false
        self.pressedElementID = pressedElementID
        self.pointerPositionPt = pointerPositionPt
        self.activeLayer = .baseChrome
        self.subCanvasOffsetPt = .zero
        self.subCanvasZOrderOffset = 0
        self.subCanvasRemapToShell = false
        self.subCanvasActionPrefix = nil
        self.activeRigidBodyTransformDepth = 0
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
        if clampedLuma == nil && !hasExplicitAdaptiveGlassPolarity {
            self.adaptiveGlassIsLight = isLightMode
        }

        for i in 0..<layerUI.count {
            layerUI[i].removeAll(keepingCapacity: true)
            layerUIVibrancy[i].removeAll(keepingCapacity: true)
            layerQuads[i].removeAll(keepingCapacity: true)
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
        explicitSharpSceneTextureRequested = false
        cutouts.removeAll(keepingCapacity: true)
        scrollEdgePocket = nil
        scrollEdgePockets.removeAll(keepingCapacity: true)
        liftLenses.removeAll(keepingCapacity: true)
        didConfigureScrollEdgeEffect = false
        hitRegions.removeAll(keepingCapacity: true)
        inspectorRedactedRegions.removeAll(keepingCapacity: true)
        suppressedHitRegions.removeAll(keepingCapacity: true)
        sensitiveRegionIDs.removeAll(keepingCapacity: true)
        axContainers.removeAll(keepingCapacity: true)
        scrollZones.removeAll(keepingCapacity: true)
        scrollbars.removeAll(keepingCapacity: true)
        namedRectsPt.removeAll(keepingCapacity: true)

        self.time = time
        self.frameGeneration &+= 1
        backdropAuxParams = .zero
        let defaultCanvasBg = isLightMode
            ? SIMD4<Float>(0.961, 0.961, 0.969, 1.0)
            : SIMD4<Float>(0.118, 0.118, 0.122, 1.0)
        backdrop = BackdropConfig(
            style: .solid,
            intensity: 1.0,
            baseColor: defaultCanvasBg,
            accentA: isLightMode
                ? SIMD4<Float>(0.84, 0.89, 0.96, 1.0)
                : SIMD4<Float>(0.10, 0.22, 0.38, 1.0),
            accentB: isLightMode
                ? SIMD4<Float>(0.90, 0.90, 0.92, 1.0)
                : SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        )
        clearColor = defaultCanvasBg
        activeClipPt = nil
        activeOpacity = 1.0
        attributedLinkCounter = 0
        isAnimating = false
        for hook in beginFrameHooks {
            hook(self)
        }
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
            quadRange: cardRange,
            glyphRanges: gRanges,
            vibrantLighterRanges: vlRanges,
            vibrantDarkerRanges: vdRanges
        )
    }

    private func snapshotOrderedMark(forLayer l: Int) -> OrderedGroupMark {
        OrderedGroupMark(
            ui: layerUI[l].count,
            cards: layerQuads[l].count,
            glyphs: layerGlyphs[l].map(\.count),
            vl: layerVibrantLighterGlyphs[l].map(\.count),
            vd: layerVibrantDarkerGlyphs[l].map(\.count)
        )
    }

    private func hasEmittedSince(_ mark: OrderedGroupMark, forLayer l: Int) -> Bool {
        if layerUI[l].count > mark.ui || layerQuads[l].count > mark.cards { return true }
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

    /// Snapshots current emitted instance counts across all layers (useful for post-emit custom passes).
    @_spi(ZeroKitGPU) public func pendingGeometryCounts() -> (ui: [Int], quads: [Int], glyphs: [[Int]], vl: [[Int]], vd: [[Int]]) {
        (
            layerUI.map(\.count),
            layerQuads.map(\.count),
            layerGlyphs.map { $0.map(\.count) },
            layerVibrantLighterGlyphs.map { $0.map(\.count) },
            layerVibrantDarkerGlyphs.map { $0.map(\.count) }
        )
    }

    /// Provides mutable in-place access to pending per-layer GPU geometry and ordered-group metadata
    /// immediately before `finishScene()` packages `RenderScene`.
    @_spi(ZeroKitGPU) public func mutatePendingGeometry(
        _ body: (
            _ layerUI: inout [[UIInstanceGPU]],
            _ layerQuads: inout [[TexturedQuadDrawCommand]],
            _ layerGlyphs: inout [[[GlyphInstanceGPU]]],
            _ layerVibrantLighterGlyphs: inout [[[GlyphInstanceGPU]]],
            _ layerVibrantDarkerGlyphs: inout [[[GlyphInstanceGPU]]],
            _ layerHasOrderedGroups: [Bool],
            _ layerOrderedGroups: inout [[OrderedDrawGroupSlice]],
            _ orderedGroupGlyphCursors: inout [[Int]]
        ) -> Void
    ) {
        body(
            &layerUI,
            &layerQuads,
            &layerGlyphs,
            &layerVibrantLighterGlyphs,
            &layerVibrantDarkerGlyphs,
            layerHasOrderedGroups,
            &layerOrderedGroups,
            &orderedGroupGlyphCursors
        )
    }

    /// Optional host callback invoked immediately before `finishScene()` finalizes the immutable `RenderScene`.
    public var onBeforeFinishScene: ((RenderContext) -> Void)?

    /// Marks the current frame as requiring a sharp (unblurred) `sceneTex` copy when an external glass backdrop is active
    /// (used by custom shader extensions that sample `sceneTex` directly).
    @_spi(ZeroKitGPU) public func requestSharpSceneTexture() {
        explicitSharpSceneTextureRequested = true
    }

    public func finishScene() -> RenderScene {
        // Execute per-frame finalization hooks strictly once per `frameGeneration` so repeated or
        // reentrant `finishScene()` calls within the same frame remain idempotent.
        if finalizedHooksGeneration != frameGeneration {
            finalizedHooksGeneration = frameGeneration
            var preIdx = 0
            while preIdx < preFinishHooks.count {
                let hook = preFinishHooks[preIdx]
                preIdx += 1
                hook(self)
            }
            preFinishHooks.removeAll(keepingCapacity: true)
            onBeforeFinishScene?(self)
            var postIdx = 0
            while postIdx < postEmitHooks.count {
                let hook = postEmitHooks[postIdx]
                postIdx += 1
                hook(self)
            }
            postEmitHooks.removeAll(keepingCapacity: true)
        }
        let outLayerUI = layerUI
        let outLayerUIVibrancy = layerUIVibrancy
        var outLayerOrderedGroups = layerOrderedGroups
        for l in 0..<outLayerUI.count where layerHasOrderedGroups[l] {
            if let trailing = makeOrderedSlice(
                layerIdx: l,
                uiStart: orderedGroupUICursors[l], uiEnd: outLayerUI[l].count,
                cardStart: orderedGroupCardCursors[l], cardEnd: layerQuads[l].count,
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
        let totalCardCount = layerQuads.reduce(0) { $0 + $1.count }
        let totalGlyphs = sumPages(layerGlyphs) + sumPages(layerVibrantLighterGlyphs) + sumPages(layerVibrantDarkerGlyphs)
        // Derive sharp `sceneTex` demand strictly from surviving post-blur instances so collapsed
        // `withTransform` blocks roll back sharp-texture demand automatically, while sharp-only custom
        // quads always trigger the offscreen `sTex` (and external sharp copy when an external backdrop is set).
        var resolvedNeedsSharpSceneTex = explicitSharpSceneTextureRequested
        if !resolvedNeedsSharpSceneTex {
            outerQuadSharpCheck: for l in RenderLayer.glassChrome.rawValue..<layerQuads.count {
                for cmd in layerQuads[l] where cmd.requestsSharpSceneTexture {
                    resolvedNeedsSharpSceneTex = true
                    break outerQuadSharpCheck
                }
            }
        }
        if !resolvedNeedsSharpSceneTex && externalGlassBackdropTexture != nil {
            outerSharpCheck: for l in RenderLayer.glassChrome.rawValue..<outLayerUI.count {
                for inst in outLayerUI[l] {
                    let mode = inst.params0.z
                    if (mode > 6.5 && mode < 7.5)
                        || (mode > 11.5 && inst.params1.x < 2.0) {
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
        backdropGPU.lightMode = isLightMode ? 1.0 : 0.0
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
            isLightMode: isLightMode,
            hostIsLightMode: hostIsLightMode,
            shaderExtensionUniforms: shaderExtensionUniforms,
            layerShaderExtensionUniforms: layerShaderExtensionUniforms,
            disableFastUIPaths: disableFastUIPaths,
            forcesScrollPocketBlurRefresh: forcesScrollPocketBlurRefresh,
            suppressedGlyphLayerMask: suppressedGlyphLayerMask,
            auditSkipContrastCheck: auditSkipContrastCheck,
            backdropConfig: backdrop,
            backdrop: backdropGPU,
            clearColor: clearColor,
            layerUI: outLayerUI,
            layerUIVibrancy: outLayerUIVibrancy,
            layerQuads: layerQuads,
            layerGlyphs: layerGlyphs,
            layerVibrantLighterGlyphs: layerVibrantLighterGlyphs,
            layerVibrantDarkerGlyphs: layerVibrantDarkerGlyphs,
            layerOrderedGroups: outLayerOrderedGroups,
            cachedTotalUIInstances: totalUI,
            cachedTotalQuads: totalCardCount,
            cachedTotalGlyphQuads: totalGlyphs,
            glassBandsPx: bands,
            cutouts: cutouts,
            scrollEdgePocket: scrollEdgePocket,
            scrollEdgePockets: scrollEdgePockets,
            liftLenses: liftLenses,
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
            sceneAttachments: sceneAttachments,
            retainedFrameRefs: retainedFrameRefs,
            inspectorRedactedRectsPt: redactedRects,
            inspectorRedactedRegionIDs: sensitiveRegionIDs,
            suppressedHitRegions: suppressedHitRegions
        )
    }

    /// Releases strong references to per-frame quad textures, `retainedFrameRefs`, `userPayload`,
    /// `frameStorage`, `sceneAttachments`, per-frame finalization hooks, shader extension uniform payloads,
    /// and external backdrop textures after `finishScene()` so aborted or idle frames never pin
    /// `IOSurface` / `CVMetalTexture` / closure-captured objects on `RenderContext`.
    /// Persistent `extensionStorage` (e.g. `Theme`) and `beginFrameHooks` are intentionally preserved.
    public func releaseFrameResources() {
        for i in 0..<layerQuads.count {
            layerQuads[i].removeAll(keepingCapacity: true)
        }
        retainedFrameRefs.removeAll(keepingCapacity: true)
        userPayload = nil
        externalGlassBackdropTexture = nil
        frameStorage.removeAll(keepingCapacity: true)
        sceneAttachments.removeAll(keepingCapacity: true)
        preFinishHooks.removeAll(keepingCapacity: true)
        postEmitHooks.removeAll(keepingCapacity: true)
        shaderExtensionUniforms.removeAll(keepingCapacity: true)
        layerShaderExtensionUniforms.removeAll(keepingCapacity: true)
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
        let capturedFocusLayer: RenderLayer? = region.focusRingLayer.map { resolvedLayer($0, defaultLayer: .overlay) }
            ?? (subCanvasRemapToShell ? resolvedLayer(.overlay, defaultLayer: .overlay) : nil)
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
                adjustableGroupID: region.adjustableGroupID,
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

    // MARK: - Primitives: Solid, Gradient, Liquid Glass, Analytical Shadow

    /// Temporarily overrides `increaseContrast` & `reduceTransparency` for a scoped sub-pass.
    public func withAccessibilityOverrides(increaseContrast: Bool, reduceTransparency: Bool, _ body: () -> Void) {
        let prevC = self.increaseContrast
        let prevT = self.reduceTransparency
        self.increaseContrast = increaseContrast
        self.reduceTransparency = reduceTransparency
        defer {
            self.increaseContrast = prevC
            self.reduceTransparency = prevT
        }
        body()
    }

    /// Applies a 2D similarity transform (translation + rotation + uniform GPU scale around `pivotPt`)
    /// to ALL GPU primitives (UI rects, Liquid Glass, shadows, cards, Retina glyphs) AND clickable
    /// `HitRegion`s emitted inside `body`, keeping live UI components 100% interactive with zero
    /// `GlyphAtlas` size-churn or CoreText hinting jitter.
    public func withTransform(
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
        let cardStarts = layerQuads.map(\.count)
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

        // Preserve any outer scoped clip in screen space so `withClip { withTransform(...) { ... } }`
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
                if layerQuads[l].count > cardStarts[l] {
                    layerQuads[l].removeLast(layerQuads[l].count - cardStarts[l])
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
            if inspectorRedactedRegions.count > redactedStart {
                inspectorRedactedRegions.removeLast(inspectorRedactedRegions.count - redactedStart)
            }
            if suppressedHitRegions.count > suppressedStart {
                suppressedHitRegions.removeLast(suppressedHitRegions.count - suppressedStart)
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
                    }
                    layerUI[l][i].xform = composed.xform
                    layerUI[l][i].clipRect = transformAndIntersectClipPx(layerUI[l][i].clipRect, composedDx: composed.dx, composedDy: composed.dy)
                }
            }
            if cardStarts[l] < layerQuads[l].count {
                for i in cardStarts[l]..<layerQuads[l].count {
                    var inst = layerQuads[l][i].instance
                    let composed = composeTransform(existingXform: inst.xform)
                    inst.rect.x += composed.dx
                    inst.rect.y += composed.dy
                    inst.xform = composed.xform
                    inst.clipRect = transformAndIntersectClipPx(inst.clipRect, composedDx: composed.dx, composedDy: composed.dy)
                    var cmd = layerQuads[l][i]
                    cmd.instance = inst
                    layerQuads[l][i] = cmd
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
                    adjustableGroupID: h.adjustableGroupID,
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
            materialStrength: 1.0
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
        materialStrength: Float = 1.0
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
            materialStrength: materialStrength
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
        materialStrength: Float
    ) {
        guard rectPt.width > 0.1, rectPt.height > 0.1, opacity > 0.002 else { return }
        let inst = UIInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            fillColor: fill,
            fillColorBottom: fillBottom ?? SIMD4<Float>(0, 0, 0, -1),
            borderColor: border,
            params0: SIMD4<Float>(radiusPt * scale, borderWidthPt * scale, 0.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, gradientAxis, time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, materialTag, 0.0, materialStrength),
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
        let isLight = isLightMode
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
        let isLight = isLightMode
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
        let defaultLight = isLightMode
        let effectiveLight = (lightModeOverride ?? (defaultLight ? 1.0 : 0.0)) > 0.5
        let neutralBorderStrong = effectiveLight
            ? SIMD4<Float>(0, 0, 0, increaseContrast ? 0.34 : 0.16)
            : SIMD4<Float>(1, 1, 1, increaseContrast ? 0.34 : 0.16)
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
                resolvedFill = effectiveLight
                    ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
                    : SIMD4<Float>(0.184, 0.184, 0.192, 1.0)
            }
            addRect(
                rectPt,
                radiusPt: radiusPt,
                fill: resolvedFill,
                border: border ?? neutralBorderStrong,
                borderWidthPt: max(1.0, borderWidthPt),
                opacity: opacity,
                clipPt: clipPt,
                layer: targetLayer
            )
            return
        }
        let effRadius = radiusPt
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
            resolvedBorderColor = neutralBorderStrong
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
            params2: SIMD4<Float>(isNested ? 1.0 : 0.0, isFloatingSidebar ? 1.0 : 0.0, 0.0, increaseContrast ? 1.0 : 0.0),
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
        let effRadius = radiusPt

        let neutralBorder = isLightMode
            ? SIMD4<Float>(0, 0, 0, increaseContrast ? 0.21 : 0.10)
            : SIMD4<Float>(1, 1, 1, increaseContrast ? 0.21 : 0.10)
        let neutralBorderStrong = isLightMode
            ? SIMD4<Float>(0, 0, 0, increaseContrast ? 0.34 : 0.16)
            : SIMD4<Float>(1, 1, 1, increaseContrast ? 0.34 : 0.16)

        if reduceTransparency {
            let borderCol = increaseContrast ? neutralBorderStrong : (material.innerRim.w > 0.01 ? material.innerRim : neutralBorder)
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
            let borderCol = increaseContrast ? neutralBorderStrong : (material.outerRim.w > 0.01 ? material.outerRim : neutralBorder)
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
            params4: SIMD4<Float>(material.outerRimWidthPt, material.continuousCorners ? 1.0 : 0.0, increaseContrast ? 1.0 : 0.0, isLightMode ? 1.0 : 0.0)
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
        let effRadius = radiusPt
        let neutralBorder = isLightMode
            ? SIMD4<Float>(0, 0, 0, increaseContrast ? 0.21 : 0.10)
            : SIMD4<Float>(1, 1, 1, increaseContrast ? 0.21 : 0.10)
        let neutralBorderStrong = isLightMode
            ? SIMD4<Float>(0, 0, 0, increaseContrast ? 0.34 : 0.16)
            : SIMD4<Float>(1, 1, 1, increaseContrast ? 0.34 : 0.16)
        if reduceTransparency || !isWindowKey {
            let baseFill: SIMD4<Float>
            switch variant {
            case .sidebarGlass:
                baseFill = isLightMode
                    ? SIMD4<Float>(0.945, 0.948, 0.955, 0.98)
                    : SIMD4<Float>(0.155, 0.158, 0.170, 0.98)
            case .windowBackground, .underWindowBackground:
                baseFill = isLightMode
                    ? SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
                    : SIMD4<Float>(0.149, 0.149, 0.157, 1.0)
            }
            let resolvedBorder = increaseContrast ? neutralBorderStrong : (border ?? neutralBorder)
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
        let resolvedBorder = border ?? (increaseContrast ? neutralBorderStrong : .zero)
        let resolvedBorderW = increaseContrast ? max(1.0, borderWidthPt) : borderWidthPt
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: tint ?? .zero,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: resolvedBorder,
            params0: SIMD4<Float>(effRadius * scale, resolvedBorderW * scale, 8.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 1.0, time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, variant.rawValue, 1.0, 0)
        )
        appendUI(inst, layer: targetLayer)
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
        let padPt = max(sigmaPt * 2.6, 8.0)
        let expanded = CGRect(
            x: rectPt.origin.x - CGFloat(padPt),
            y: rectPt.origin.y + CGFloat(offsetYPt) - CGFloat(padPt),
            width: rectPt.width + CGFloat(padPt * 2),
            height: rectPt.height + CGFloat(padPt * 2)
        )
        let effectiveOccOffsetY = occluderOffsetYPt ?? offsetYPt
        let inst = UIInstanceGPU(
            rect: toPx(expanded),
            clipRect: toClipPx(clipPt),
            fillColor: color,
            params0: SIMD4<Float>(radiusPt * scale, 0, 3.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, sigmaPt * scale, 0, scale),
            params2: SIMD4<Float>(padPt * scale, occluderOpaque ? 1.0 : 0.0, effectiveOccOffsetY * scale, 0)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    // MARK: - Extensible Instanced Custom Quads & Textured Quads

    /// Emits an instanced custom quad rendered by `pipeline` inside `Compositor`'s active render pass
    /// (8-slot multi-texture batched, honoring `RenderLayer`, `withOrderedGroup`, `withClip`, `withOpacity`,
    /// and `withTransform`). Set `requestsGlassBackdrop: true` when the shader samples `glassMipTex` at `texture(10)`.
    public func addCustomQuad(
        pipeline: CustomQuadPipeline,
        rectPt: CGRect,
        uvRect: SIMD4<Float> = SIMD4<Float>(0, 0, 1, 1),
        border: SIMD4<Float> = .zero,
        tint: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1),
        params0: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1),
        params1: SIMD4<Float> = .zero,
        params2: SIMD4<Float> = .zero,
        params3: SIMD4<Float> = .zero,
        params4: SIMD4<Float> = .zero,
        rgbaTexture: MTLTexture? = nil,
        videoYTexture: MTLTexture? = nil,
        videoCbCrTexture: MTLTexture? = nil,
        fragmentUniforms: [UInt8]? = nil,
        retainedRefs: [AnyObject] = [],
        requestsGlassBackdrop: Bool = false,
        requestsSharpSceneTexture: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let effOpacity = params0.w * activeOpacity
        guard rectPt.width > 0.5, rectPt.height > 0.5, effOpacity > 0.002 else { return }
        let pxRect = toPx(rectPt)
        let clipPx = toClipPx(clipPt)
        if requestsGlassBackdrop {
            guard appendClippedGlassBandPx(pxRect, clipPx: clipPx) else { return }
        }
        var p0 = params0
        p0.w = effOpacity
        let inst = TexturedQuadInstanceGPU(
            rect: pxRect,
            clipRect: clipPx,
            uvRect: uvRect,
            borderColor: border,
            tintColor: tint,
            params0: p0,
            params1: params1,
            params2: params2,
            params3: params3,
            params4: params4
        )
        let cmd = TexturedQuadDrawCommand(
            instance: inst,
            rgbaTexture: rgbaTexture,
            videoYTexture: videoYTexture,
            videoCbCrTexture: videoCbCrTexture,
            retainedRefs: retainedRefs,
            customPipeline: pipeline,
            fragmentUniforms: fragmentUniforms,
            requestsGlassBackdrop: requestsGlassBackdrop,
            requestsSharpSceneTexture: requestsSharpSceneTexture
        )
        let targetLayer = (requestsGlassBackdrop || requestsSharpSceneTexture)
            ? resolvedPostBlurLayer(layer)
            : resolvedLayer(layer, defaultLayer: .cards)
        layerQuads[targetLayer.rawValue].append(cmd)
    }

    /// Draws a zero-copy biplanar Display P3 YCbCr (`420v`) video quad directly inside the UI scene graph.
    public func addVideoTexture(
        _ videoFrame: VideoTextureProvider.VideoFrameTextures,
        in rectPt: CGRect,
        radiusPt: Float = 0,
        contentMode: TextureContentMode = .fill,
        uvRect: SIMD4<Float>? = nil,
        tint: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1),
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let effOpacity = opacity * activeOpacity
        guard rectPt.width > 0.5, rectPt.height > 0.5, effOpacity > 0.002 else { return }
        var drawRect = rectPt
        let resolvedUV: SIMD4<Float>
        switch contentMode {
        case .stretch:
            resolvedUV = uvRect ?? SIMD4<Float>(0, 0, 1, 1)
        case .fit:
            resolvedUV = uvRect ?? SIMD4<Float>(0, 0, 1, 1)
            let mediaAspect = Float(max(1, videoFrame.width)) / Float(max(1, videoFrame.height))
            let targetAspect = Float(rectPt.width / max(1, rectPt.height))
            if mediaAspect > targetAspect {
                let fitH = rectPt.width / CGFloat(mediaAspect)
                drawRect = CGRect(x: rectPt.minX, y: rectPt.midY - fitH * 0.5, width: rectPt.width, height: fitH)
            } else {
                let fitW = rectPt.height * CGFloat(mediaAspect)
                drawRect = CGRect(x: rectPt.midX - fitW * 0.5, y: rectPt.minY, width: fitW, height: rectPt.height)
            }
        case .fill:
            resolvedUV = uvRect ?? Self.aspectFillUV(
                mediaW: Float(videoFrame.width),
                mediaH: Float(videoFrame.height),
                targetW: Float(rectPt.width),
                targetH: Float(rectPt.height)
            )
        }
        let safeRadius = radiusPt.isFinite ? max(0, radiusPt) : 0
        let safeBorderW = borderWidthPt.isFinite ? max(0, borderWidthPt) : 0
        let inst = TexturedQuadInstanceGPU(
            rect: toPx(drawRect),
            clipRect: toClipPx(clipPt),
            uvRect: resolvedUV,
            borderColor: border,
            tintColor: tint,
            params0: SIMD4<Float>(safeRadius * scale, safeBorderW * scale, 0, effOpacity),
            params1: SIMD4<Float>(0, 0, 1.0, 0),
            params2: SIMD4<Float>(6.0, 1.0, 2.0, time),
            params3: SIMD4<Float>(0, 0, 0, scale),
            params4: SIMD4<Float>(1.0, 0, 0, 0)
        )
        let cmd = TexturedQuadDrawCommand(
            instance: inst,
            rgbaTexture: nil,
            videoYTexture: videoFrame.yTexture,
            videoCbCrTexture: videoFrame.cbCrTexture,
            retainedRefs: videoFrame.retainedRefs
        )
        layerQuads[resolvedLayer(layer, defaultLayer: .cards).rawValue].append(cmd)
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
        let safeBorderW = borderWidthPt.isFinite ? max(0, borderWidthPt) : 0

        let inst = TexturedQuadInstanceGPU(
            rect: toPx(drawRect),
            clipRect: toClipPx(clipPt),
            uvRect: resolvedUV,
            borderColor: border,
            tintColor: tint,
            params0: SIMD4<Float>(safeRadius * scale, safeBorderW * scale, 0, effOpacity),
            params1: SIMD4<Float>(0, 0, 1.0, 0),
            params2: SIMD4<Float>(6.0, 1.0, alphaModeCode, time),
            params3: SIMD4<Float>(0, 0, nearestSampling ? 1.0 : 0.0, scale),
            params4: .zero
        )
        let cmd = TexturedQuadDrawCommand(
            instance: inst,
            rgbaTexture: texture,
            videoYTexture: nil,
            videoCbCrTexture: nil,
            retainedRefs: retainedRefs
        )
        layerQuads[resolvedLayer(layer, defaultLayer: .cards).rawValue].append(cmd)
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
        let inst = TexturedQuadInstanceGPU(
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
        let cmd = TexturedQuadDrawCommand(
            instance: inst,
            rgbaTexture: texture,
            videoYTexture: nil,
            videoCbCrTexture: nil,
            retainedRefs: []
        )
        layerQuads[resolvedLayer(layer, defaultLayer: .overlay).rawValue].append(cmd)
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

    /// Appends a custom pre-built `TexturedQuadDrawCommand` directly into a render layer (used by custom shader extensions).
    @_spi(ZeroKitGPU) public func appendQuadCommand(_ cmd: TexturedQuadDrawCommand, layer: RenderLayer? = nil) {
        var inst = cmd.instance
        if activeOpacity < 0.9999 {
            inst.params0.w *= activeOpacity
            if inst.params0.w <= 0.002 { return }
        }
        if activeClipPt != nil {
            inst.clipRect = intersectExistingClipPx(inst.clipRect)
        }
        if cmd.requestsGlassBackdrop {
            guard appendClippedGlassBandPx(inst.rect, clipPx: inst.clipRect) else { return }
        }
        var outCmd = cmd
        outCmd.instance = inst
        let targetLayer = (cmd.requestsGlassBackdrop || cmd.requestsSharpSceneTexture)
            ? resolvedPostBlurLayer(layer)
            : resolvedLayer(layer, defaultLayer: .cards)
        layerQuads[targetLayer.rawValue].append(outCmd)
    }

    /// Read-only view of cards emitted into `layer` during the current frame.
    @_spi(ZeroKitGPU) public func quads(in layer: RenderLayer) -> [TexturedQuadDrawCommand] {
        layerQuads[layer.rawValue]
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
        let finalColor = SIMD4<Float>(color.x, color.y, color.z, color.w * effOpacity)
        let glyphAux = -Float(effSizePt)
        let oxPt = Float(subCanvasOffsetPt.x)
        let oyPt = Float(subCanvasOffsetPt.y)
        let baselineYPx = floorf((yPt + oyPt + shaped.ascentPt) * scale + 0.502)
        let originXPx = floorf((xPt + oxPt) * scale + 0.502)
        let effVib = vibrancy
        let vMode = Float(effVib.rawValue)

        let layerIdx = resolvedLayer(layer, defaultLayer: .baseChrome).rawValue
        @inline(__always)
        func emitGlyph(_ g: PositionedGlyph, xOffsetPt: Float) {
            let e = g.entry
            let gx = originXPx + floorf((g.xPt + xOffsetPt) * scale + 0.502) + floorf(e.bearingXPt * scale + 0.502)
            let gy = baselineYPx - floorf(g.yPt * scale + 0.502) - floorf(e.bearingYPt * scale + 0.502) - floorf(e.heightPt * scale + 0.502)
            let gw = (e.widthPt * scale).rounded()
            let gh = (e.heightPt * scale).rounded()
            let pageIdx = e.pageIndex
            let inst = GlyphInstanceGPU(
                rect: SIMD4<Float>(gx, gy, gw, gh),
                uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
                color: finalColor,
                clipRect: clipPx,
                isColorGlyph: e.isColor ? 1.0 : 0.0,
                isR8Mono: e.isR8 ? 1.0 : 0.0,
                vibrancyMode: e.isColor ? 0.0 : vMode,
                aux: e.isColor ? 0.0 : glyphAux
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
        let finalColor = SIMD4<Float>(color.x, color.y, color.z, color.w * effOpacity)
        let glyphAux = -Float(effSizePt)
        let oxPt = Float(subCanvasOffsetPt.x)
        let oyPt = Float(subCanvasOffsetPt.y)
        let baselineYPx = floorf((yPt + oyPt + shaped.ascentPt) * scale + 0.502)
        let originXPx = floorf((xPt + oxPt) * scale + 0.502)
        let effVib = vibrancy
        let vMode = Float(effVib.rawValue)
        let layerIdx = resolvedLayer(layer, defaultLayer: .baseChrome).rawValue

        for g in shaped.glyphs {
            let e = g.entry
            let gx = originXPx + floorf(g.xPt * scale + 0.502) + floorf(e.bearingXPt * scale + 0.502)
            let gy = baselineYPx - floorf(g.yPt * scale + 0.502) - floorf(e.bearingYPt * scale + 0.502) - floorf(e.heightPt * scale + 0.502)
            let gw = (e.widthPt * scale).rounded()
            let gh = (e.heightPt * scale).rounded()
            let pageIdx = e.pageIndex
            let inst = GlyphInstanceGPU(
                rect: SIMD4<Float>(gx, gy, gw, gh),
                uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
                color: finalColor,
                clipRect: clipPx,
                isColorGlyph: e.isColor ? 1.0 : 0.0,
                isR8Mono: e.isR8 ? 1.0 : 0.0,
                vibrancyMode: e.isColor ? 0.0 : vMode,
                aux: e.isColor ? 0.0 : glyphAux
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
        let originXPx = floorf((xPt + oxPt) * scale + 0.502)

        for line in layout.lines {
            let baselineYPx = floorf((yPt + oyPt + line.baselineYPt) * scale + 0.502)
            for run in line.runs {
                let runWorldRect = run.rectPt.offsetBy(dx: CGFloat(xPt), dy: CGFloat(yPt))
                let glyphAux = -Float(run.sizePt)
                // Pass local `opacity` (NOT `effOpacity`) to `addRect` because `appendUI` applies `activeOpacity` once!
                if let bg = run.backgroundColor, bg.w > 0.002 {
                    let pill = runWorldRect.insetBy(dx: -3, dy: -1)
                    addRect(
                        pill,
                        radiusPt: run.backgroundCornerRadiusPt,
                        fill: SIMD4(bg.x, bg.y, bg.z, bg.w),
                        opacity: opacity,
                        clipPt: clipPt,
                        layer: targetLayer
                    )
                }
                let finalGlyphColor = SIMD4<Float>(run.color.x, run.color.y, run.color.z, run.color.w * effOpacity)
                let effVib = vibrancy
                let vMode = Float(effVib.rawValue)
                for g in run.glyphs {
                    let e = g.entry
                    let gx = originXPx + floorf(g.xPt * scale + 0.502) + floorf(e.bearingXPt * scale + 0.502)
                    let gy = baselineYPx - floorf(g.yPt * scale + 0.502) - floorf(e.bearingYPt * scale + 0.502) - floorf(e.heightPt * scale + 0.502)
                    let gw = (e.widthPt * scale).rounded()
                    let gh = (e.heightPt * scale).rounded()
                    let pageIdx = e.pageIndex
                    let inst = GlyphInstanceGPU(
                        rect: SIMD4<Float>(gx, gy, gw, gh),
                        uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
                        color: finalGlyphColor,
                        clipRect: clipPx,
                        isColorGlyph: e.isColor ? 1.0 : 0.0,
                        isR8Mono: e.isR8 ? 1.0 : 0.0,
                        vibrancyMode: e.isColor ? 0.0 : vMode,
                        aux: e.isColor ? 0.0 : glyphAux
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
                    let ulRect = (CGRect(x: runWorldRect.minX, y: CGFloat(yPt + run.baselineYPt) + 1.5, width: runWorldRect.width, height: 1.0))
                    addRect(ulRect, radiusPt: 0.5, fill: run.color, opacity: opacity, clipPt: clipPt, layer: targetLayer)
                }
                if run.strikethrough {
                    let stRect = (CGRect(x: runWorldRect.minX, y: runWorldRect.midY, width: runWorldRect.width, height: 1.0))
                    addRect(stRect, radiusPt: 0.5, fill: run.color, opacity: opacity, clipPt: clipPt, layer: targetLayer)
                }
            }
        }
        if registerLinkHitRegions {
            for link in layout.links {
                let seq = attributedLinkCounter
                attributedLinkCounter += 1
                let r = (link.rectPt.offsetBy(dx: CGFloat(xPt), dy: CGFloat(yPt)))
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
        let finalColor = isColorSymbol
            ? SIMD4<Float>(1, 1, 1, effOpacity)
            : SIMD4<Float>(color.x, color.y, color.z, color.w * effOpacity)
        let effVib: GlyphVibrancy = isColorSymbol ? .none : vibrancy
        let effScale = scale * max(0.05, drawScale)
        let cxPt = centerXPt + Float(subCanvasOffsetPt.x)
        let cyPt = centerYPt + Float(subCanvasOffsetPt.y)
        let snapPixels = abs(drawScale - 1.0) <= 0.001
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


        let layerIdx = resolvedLayer(layer, defaultLayer: .baseChrome).rawValue
        let pageIdx = e.pageIndex
        let inst = GlyphInstanceGPU(
            rect: SIMD4<Float>(gx, gy, gw, gh),
            uvRect: SIMD4<Float>(e.u0, e.v0, e.u1, e.v1),
            color: finalColor,
            clipRect: clipPx,
            isColorGlyph: isColorSymbol ? 1 : 0,
            isR8Mono: e.isR8 ? 1 : 0,
            vibrancyMode: Float(effVib.rawValue)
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
