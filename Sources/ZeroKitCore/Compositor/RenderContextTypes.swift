import CoreGraphics
import Foundation
import Metal
import simd

// MARK: - GPU Structs (16-byte aligned, matched 1:1 with ZeroKitShaders.swift)

@_spi(ZeroKitGPU) public struct BlurUniformsGPU {
    public var texelSize: SIMD2<Float>
    public var maxUV: SIMD2<Float>
    public var offset: Float
    public var pad0: Float = 0
    public var pad1: Float = 0
    public var pad2: Float = 0
    public var uvOrigin: SIMD2<Float> = .zero
    public var uvScale: SIMD2<Float> = SIMD2<Float>(1, 1)
    public var opaqueBgRGB: SIMD4<Float> = .zero

    public init(
        texelSize: SIMD2<Float>,
        maxUV: SIMD2<Float>,
        offset: Float,
        uvOrigin: SIMD2<Float> = .zero,
        uvScale: SIMD2<Float> = SIMD2<Float>(1, 1),
        opaqueBgRGB: SIMD4<Float> = .zero
    ) {
        self.texelSize = texelSize
        self.maxUV = maxUV
        self.offset = offset
        self.uvOrigin = uvOrigin
        self.uvScale = uvScale
        self.opaqueBgRGB = opaqueBgRGB
    }
}


@_spi(ZeroKitGPU) public struct BlitUniformsGPU {
    public var uvScale: SIMD2<Float>
    public var uvOrigin: SIMD2<Float> = .zero

    public init(uvScale: SIMD2<Float>, uvOrigin: SIMD2<Float> = .zero) {
        self.uvScale = uvScale
        self.uvOrigin = uvOrigin
    }
}

@_spi(ZeroKitGPU) public struct UIFrameUniformsGPU {
    public var resolution: SIMD2<Float>
    public var uvScale: SIMD2<Float>
    public var flags: SIMD4<Float> = .zero               // x: isLightMode (0/1), y: backingScale, z: time, w: reserved
    public var targetRectPx: SIMD4<Float> = .zero        // ROI prepass target (originX, originY, width, height); z <= 0 = full viewport
    public var lensBackdropRectPx: SIMD4<Float> = .zero  // Pass 2 ROI texture (originX, originY, texW, texH)
    public var lensBackdropValidPx: SIMD4<Float> = .zero // Pass 2 ROI valid span (validW, validH, 0, 0)

    public init(
        resolution: SIMD2<Float>,
        uvScale: SIMD2<Float>,
        flags: SIMD4<Float> = .zero,
        targetRectPx: SIMD4<Float> = .zero,
        lensBackdropRectPx: SIMD4<Float> = .zero,
        lensBackdropValidPx: SIMD4<Float> = .zero
    ) {
        self.resolution = resolution
        self.uvScale = uvScale
        self.flags = flags
        self.targetRectPx = targetRectPx
        self.lensBackdropRectPx = lensBackdropRectPx
        self.lensBackdropValidPx = lensBackdropValidPx
    }
}

@_spi(ZeroKitGPU) public struct CutoutUniformsGPU {
    public var rect: SIMD4<Float>
    public var resolution: SIMD2<Float>
    public var radiusPx: Float
    public var opacity: Float
    public var bottomFadePx: Float = 0
    public var bottomCutoffPx: Float = 0
    public var pad0: Float = 0
    public var pad1: Float = 0

    public init(
        rect: SIMD4<Float>,
        resolution: SIMD2<Float>,
        radiusPx: Float,
        opacity: Float,
        bottomFadePx: Float = 0,
        bottomCutoffPx: Float = 0
    ) {
        self.rect = rect
        self.resolution = resolution
        self.radiusPx = radiusPx
        self.opacity = opacity
        self.bottomFadePx = bottomFadePx
        self.bottomCutoffPx = bottomCutoffPx
    }
}

/// Viewport edge along which a `ScrollEdgePocketConfig` soft blur veil is anchored.
public enum ScrollEdgePocketEdge: UInt8, Sendable, Equatable, Hashable {
    case top = 0
    case bottom = 1
    case leading = 2
    case trailing = 3
}

/// Visual calibration profile for Mode 7 lifted clear refractive Liquid Glass lenses (`LiftLayer`).
public enum LiftLensStyle: Float, Sendable, Equatable, Hashable {
    /// Compact interactive switch knob (`NSSwitch` 50×31pt: crystal-clear `Black=0`, `H/19` `-15°` prism, `ringOp=0.10`).
    case controlKnob = 0.0
    /// Overflowing tab bar / segmented selection lens (macOS 27 `LiftLayer` / iOS 26 `_UILiquidLensView`: `1.078×` magnification + `H/19` `-15°` prism).
    case selectionPill = 1.0
    /// Compact interactive slider knob (`NSSlider` 25×20pt: `-0.30H` refraction, `Black=0.10`, zero chromatic aberration, `ringOp=0.40 Dark / 0.15 Light`).
    case sliderKnob = 2.0
}

/// Records an active post-Pass-0 lifted refractive glass lens that requires a fresh ROI backdrop capture
/// (Pass 1.75) so it genuinely refracts its parent glass capsule, track, and labels without reading `dstTex`.
@_spi(ZeroKitGPU) public struct LiftLensRecord: Sendable, Equatable {
    public let hostLayer: Int
    public let lensUIIndices: [Int]
    public let excludeFromSnapshotUIIndices: [Int]
    public let roiRectPx: SIMD4<Float> // (originX, originY, width, height) in physical pixels

    public init(
        hostLayer: Int,
        lensUIIndices: [Int],
        excludeFromSnapshotUIIndices: [Int] = [],
        roiRectPx: SIMD4<Float>
    ) {
        self.hostLayer = hostLayer
        self.lensUIIndices = lensUIIndices
        self.excludeFromSnapshotUIIndices = excludeFromSnapshotUIIndices
        self.roiRectPx = roiRectPx
    }
}

@_spi(ZeroKitGPU) public struct ScrollEdgePocketUniformsGPU {
    public var resolution: SIMD2<Float>
    public var uvScale: SIMD2<Float>
    public var boundsX: SIMD2<Float>
    public var cutoffPt: Float
    public var maskSigmaPt: Float
    public var backingScale: Float
    public var intensity: Float
    public var isLightMode: Float
    public var edgeFeatherPx: Float = 0
    public var tintColor: SIMD4<Float>
    public var edgeParams: SIMD4<Float> = .zero // x: edgeMode (0=top,1=bottom,2=leading,3=trailing), y: boundsY.min, z: boundsY.max, w: unused

    public init(
        resolution: SIMD2<Float>,
        uvScale: SIMD2<Float>,
        boundsX: SIMD2<Float>,
        cutoffPt: Float,
        maskSigmaPt: Float,
        backingScale: Float,
        intensity: Float,
        isLightMode: Float,
        edgeFeatherPx: Float = 0,
        tintColor: SIMD4<Float>,
        edgeMode: Float = 0,
        boundsY: SIMD2<Float> = .zero
    ) {
        self.resolution = resolution
        self.uvScale = uvScale
        self.boundsX = boundsX
        self.cutoffPt = cutoffPt
        self.maskSigmaPt = maskSigmaPt
        self.backingScale = backingScale
        self.intensity = intensity
        self.isLightMode = isLightMode
        self.edgeFeatherPx = edgeFeatherPx
        self.tintColor = tintColor
        self.edgeParams = SIMD4<Float>(edgeMode, boundsY.x, boundsY.y, 0)
    }
}

/// Controls where `ScrollEdgePocketConfig` composites in the compositor pass stack.
public enum ScrollEdgePocketPlacement: Sendable, Equatable {
    /// Default: composites between Layer 2 (`.cardOverlays`) and Layer 3 (`.glassChrome`).
    /// Ideal when the top toolbar itself renders on `.glassChrome` (e.g. `WindowToolbar`).
    case beforeGlassChrome
    /// Composites immediately after Layer 3 (`.glassChrome`) and before Layer 4+ (`.promotedCard`,
    /// `.overlay`, `.shellGlassChrome`). Ideal for shell-hosted apps where scrolled page content
    /// uses `.glassChrome` pills/badges while window chrome sits on `.shellGlassChrome`.
    case afterGlassChrome
}

/// Configuration for macOS 26/27 `NSScrollPocket`-style soft scroll-edge blur rendered in Metal
/// along any viewport edge (`.top`, `.bottom`, `.leading`, `.trailing`).
public struct ScrollEdgePocketConfig: Sendable {
    public let edge: ScrollEdgePocketEdge
    public let barHeightPt: Float
    public let pocketExtentPt: Float
    public let leadingInsetPt: Float
    public let trailingInsetPt: Float
    public let intensity: Float
    public let maskSigmaPt: Float
    public let horizontalFeatherPt: Float
    public let tintColor: SIMD4<Float>
    public let isLightModeOverride: Bool?
    public let placement: ScrollEdgePocketPlacement

    public init(
        edge: ScrollEdgePocketEdge = .top,
        barHeightPt: Float = 62,
        pocketExtentPt: Float = 116,
        leadingInsetPt: Float = 0,
        trailingInsetPt: Float = 0,
        intensity: Float = 1.0,
        maskSigmaPt: Float = 20.0,
        horizontalFeatherPt: Float = 16.0,
        tintColor: SIMD4<Float>,
        isLightModeOverride: Bool? = nil,
        placement: ScrollEdgePocketPlacement = .beforeGlassChrome
    ) {
        self.edge = edge
        self.barHeightPt = barHeightPt
        self.pocketExtentPt = pocketExtentPt
        self.leadingInsetPt = leadingInsetPt
        self.trailingInsetPt = trailingInsetPt
        self.intensity = max(0, min(1, intensity))
        self.maskSigmaPt = maskSigmaPt
        self.horizontalFeatherPt = max(0, horizontalFeatherPt)
        self.tintColor = tintColor
        self.isLightModeOverride = isLightModeOverride
        self.placement = placement
    }
}

/// Extensible backdrop style identifier packed into `BackdropUniformsGPU.style`.
///
/// `ZeroKitCore`'s default `livingBackdropFragment` renders `.solid` (flat `baseColor` with TPDF dither).
/// Custom `ShaderLibraryOverride` extensions (such as `ZeroKitShowcase`) can define additional named
/// styles via `extension BackdropStyle`.
public struct BackdropStyle: RawRepresentable, Hashable, Sendable {
    public let rawValue: Float

    public init(rawValue: Float) {
        self.rawValue = rawValue
    }

    public static let solid = BackdropStyle(rawValue: 0)
}

/// High-level semantic backdrop configuration for `RenderContext.backdrop`.
///
/// Replaces raw GPU uniform structs in public API; `RenderContext.finishScene()` packs this
/// into `@_spi(ZeroKitGPU) BackdropUniformsGPU` with viewport resolution, time, and light mode.
public struct BackdropConfig: Equatable, Sendable {
    public var style: BackdropStyle
    public var intensity: Float
    public var baseColor: SIMD4<Float>
    public var accentA: SIMD4<Float>
    public var accentB: SIMD4<Float>

    public init(
        style: BackdropStyle = .solid,
        intensity: Float = 1.0,
        baseColor: SIMD4<Float> = SIMD4<Float>(0.045, 0.048, 0.058, 1.0),
        accentA: SIMD4<Float> = SIMD4<Float>(0.16, 0.34, 0.62, 1.0),
        accentB: SIMD4<Float> = SIMD4<Float>(0.42, 0.22, 0.58, 1.0)
    ) {
        self.style = style
        self.intensity = intensity
        self.baseColor = baseColor
        self.accentA = accentA
        self.accentB = accentB
    }
}

@_spi(ZeroKitGPU) public struct BackdropUniformsGPU {
    public var resolution: SIMD2<Float> = .zero
    public var time: Float = 0
    public var lightMode: Float = 0
    public var style: Float = 0
    public var intensity: Float = 1.0
    public var pad0: Float = 0.0
    public var pad1: Float = 0.0
    public var baseColor: SIMD4<Float> = SIMD4<Float>(0.045, 0.048, 0.058, 1.0)
    public var accentA: SIMD4<Float> = SIMD4<Float>(0.16, 0.34, 0.62, 1.0)
    public var accentB: SIMD4<Float> = SIMD4<Float>(0.42, 0.22, 0.58, 1.0)

    public init() {}
}

@_spi(ZeroKitGPU) public struct TexturedQuadInstanceGPU {
    public var rect: SIMD4<Float>
    public var clipRect: SIMD4<Float>
    public var uvRect: SIMD4<Float>
    public var borderColor: SIMD4<Float>
    public var tintColor: SIMD4<Float>
    public var params0: SIMD4<Float>
    public var params1: SIMD4<Float>
    public var params2: SIMD4<Float>
    public var params3: SIMD4<Float>
    public var params4: SIMD4<Float>
    public var xform: SIMD4<Float>      // pivotPx.xy, sinA, cosA (default 0,0,0,1)
    public var texMeta: SIMD4<UInt32>   // x: rgbaTextureSlot (0..7) for multi-texture card batching

    public init(
        rect: SIMD4<Float>,
        clipRect: SIMD4<Float>,
        uvRect: SIMD4<Float>,
        borderColor: SIMD4<Float>,
        tintColor: SIMD4<Float>,
        params0: SIMD4<Float>,
        params1: SIMD4<Float>,
        params2: SIMD4<Float>,
        params3: SIMD4<Float>,
        params4: SIMD4<Float>,
        xform: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1),
        texMeta: SIMD4<UInt32> = .zero
    ) {
        self.rect = rect
        self.clipRect = clipRect
        self.uvRect = uvRect
        self.borderColor = borderColor
        self.tintColor = tintColor
        self.params0 = params0
        self.params1 = params1
        self.params2 = params2
        self.params3 = params3
        self.params4 = params4
        self.xform = xform
        self.texMeta = texMeta
    }
}

@_spi(ZeroKitGPU) public struct UIInstanceGPU {
    public var rect: SIMD4<Float>
    public var clipRect: SIMD4<Float>
    public var fillColor: SIMD4<Float>
    public var fillColorBottom: SIMD4<Float>
    public var borderColor: SIMD4<Float>
    public var params0: SIMD4<Float>
    public var params1: SIMD4<Float>
    public var params2: SIMD4<Float>
    public var params3: SIMD4<Float>
    public var params4: SIMD4<Float>
    public var xform: SIMD4<Float>      // pivotPx.xy, sinA, cosA (default 0,0,0,1)

    public init(
        rect: SIMD4<Float>,
        clipRect: SIMD4<Float>,
        fillColor: SIMD4<Float>,
        fillColorBottom: SIMD4<Float> = SIMD4<Float>(0, 0, 0, -1),
        borderColor: SIMD4<Float> = .zero,
        params0: SIMD4<Float>,
        params1: SIMD4<Float>,
        params2: SIMD4<Float> = .zero,
        params3: SIMD4<Float> = .zero,
        params4: SIMD4<Float> = .zero,
        xform: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1)
    ) {
        self.rect = rect
        self.clipRect = clipRect
        self.fillColor = fillColor
        self.fillColorBottom = fillColorBottom
        self.borderColor = borderColor
        self.params0 = params0
        self.params1 = params1
        self.params2 = params2
        self.params3 = params3
        self.params4 = params4
        self.xform = xform
    }
}

/// Apple Liquid Glass foreground vibrancy (`CAFilter(type: "vibrantColorMatrix", inputBackdropAware: 1, inputClamp: 1)`):
/// - `.none`: standard `sourceOver` alpha compositing.
/// - `.plusLighter`: Dark Mode Liquid Glass vibrancy (`clamp(dst + rgb * cov, 0, 1)`).
///   Apple's live runtime uses `rgb = +0.95` for primary labels/symbols and `+0.30` for `.secondary` labels.
/// - `.plusDarker`: Light Mode Liquid Glass vibrancy (`clamp(dst - rgb * cov, 0, 1)`).
///   Apple's live runtime uses `rgb = 1.00` (`-1.00`) for primary labels/symbols and `0.40` (`-0.40`) for `.secondary` labels.
public enum GlyphVibrancy: UInt8, Sendable {
    case none = 0
    case plusLighter = 1
    case plusDarker = 2
}

@_spi(ZeroKitGPU) public struct GlyphInstanceGPU {
    public var rect: SIMD4<Float>       // x, y, w, h in px
    public var uvRect: SIMD4<Float>     // u0, v0, u1, v1
    public var color: SIMD4<Float>      // straight RGBA
    public var clipRect: SIMD4<Float>   // x, y, w, h in px
    public var flags: SIMD4<Float>      // x: isColorGlyph, y: isR8Mono, z: vibrancyMode
    public var xform: SIMD4<Float>      // pivotPx.xy, sinA, cosA (default 0,0,0,1)

    public init(
        rect: SIMD4<Float>,
        uvRect: SIMD4<Float>,
        color: SIMD4<Float>,
        clipRect: SIMD4<Float>,
        isColorGlyph: Float,
        isR8Mono: Float,
        vibrancyMode: Float = 0,
        aux: Float = 0,
        xform: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1)
    ) {
        self.rect = rect
        self.uvRect = uvRect
        self.color = color
        self.clipRect = clipRect
        self.flags = SIMD4<Float>(isColorGlyph, isR8Mono, vibrancyMode, aux)
        self.xform = xform
    }
}

// MARK: - Render Layers, Hit Regions, Scroll Zones & Semantic AX

/// Strict painter-order Z-layers. Layers 0..2 render into `sceneTex` before Pass 1 blur;
/// layers 3..9 render after Pass 1 blur so Liquid Glass refracts everything beneath it.
public enum RenderLayer: Int, CaseIterable, Sendable {
    case baseChrome = 0
    case cards = 1
    case cardOverlays = 2
    case glassChrome = 3
    case promotedCard = 4
    case overlay = 5
    case menuOverlay = 6
    case shellGlassChrome = 7
    case shellOverlay = 8
    case shellMenuOverlay = 9
}

/// Atomic draw slice within a single `RenderLayer`, emitted by `RenderContext.withOrderedGroup`.
/// Within each slice, `Compositor` draws `UI → Cards → Glyphs` strictly in order before advancing
/// to the next slice, preventing overlapping transitioning cards from bleeding glyphs across surfaces.
@_spi(ZeroKitGPU) public struct OrderedDrawGroupSlice: Sendable {
    public let uiRange: Range<Int>
    public let quadRange: Range<Int>
    public var glyphRanges: [Range<Int>]
    public let vibrantLighterRanges: [Range<Int>]
    public let vibrantDarkerRanges: [Range<Int>]

    public init(
        uiRange: Range<Int>,
        quadRange: Range<Int>,
        glyphRanges: [Range<Int>],
        vibrantLighterRanges: [Range<Int>],
        vibrantDarkerRanges: [Range<Int>]
    ) {
        self.uiRange = uiRange
        self.quadRange = quadRange
        self.glyphRanges = glyphRanges
        self.vibrantLighterRanges = vibrantLighterRanges
        self.vibrantDarkerRanges = vibrantDarkerRanges
    }
}

public enum AXContainerRole: String, Codable, Sendable {
    case group
    case list
    case scrollArea
    case toolbar
    case menu
}

public struct AXContainer: Sendable {
    public let id: String
    public let rectPt: CGRect
    public let clipRectPt: CGRect?
    public let role: AXContainerRole
    public let label: String

    public init(id: String, rectPt: CGRect, clipRectPt: CGRect? = nil, role: AXContainerRole = .group, label: String = "") {
        self.id = id
        self.rectPt = rectPt
        self.clipRectPt = clipRectPt
        self.role = role
        self.label = label
    }
}

public enum CursorStyle: Int, Codable, Sendable {
    case arrow = 0
    case pointingHand = 1
    case iBeam = 2
    case openHand = 3
    case closedHand = 4
    case resizeLeftRight = 5
    case resizeUpDown = 6
}

public enum AXRole: String, CaseIterable, Codable, Sendable {
    case button
    case toggle
    case toggleChip
    case tab
    case radioButton
    case pageDot
    case disclosure
    case carousel
    case slider
    case popUpButton
    case menu
    case menuItem
    case progressIndicator
    case link
    case image
    case table
    case cell
    case textField
    case textArea
    case searchField
    case card
    case scrollArea
    case list
    case row
    case group
    case heading
    case staticText
}

public struct HitRegion: Sendable {
    public let id: String
    public let actionID: String
    public let rectPt: CGRect
    public let clipRectPt: CGRect?
    public let zOrder: Int
    public let role: AXRole
    public let label: String
    public let value: String?
    public let help: String?
    public let groupID: String?
    public let isSelected: Bool
    public let isFocused: Bool
    public let isEnabled: Bool
    public let isInteractive: Bool
    public let supportsContextMenu: Bool
    public let supportsHoverPromotion: Bool
    public let cursor: CursorStyle
    public let adjustableGroupID: String?
    public let roleDescription: String?
    public let bodyPivotPt: CGPoint
    public let bodyAngleRad: Float
    public internal(set) var bodyScale: Float
    /// Un-collapsed composed rigid-body scale preserved for fail-closed redaction bounds even when
    /// `bodyScale` collapses to `0.0` at `finishScene()` for hit-testing (`<= 0.001`).
    public let rawBodyScale: Float
    /// Optional local-space (pre-rigid-body-transform) clip rect preserved through rotation.
    public let localClipRectPt: CGRect?
    /// Optional corner radius override for `RenderContext.drawsDefaultFocusRing` (`nil` = auto).
    public let focusRingCornerRadiusPt: Float?
    /// When `true`, skips `RenderContext.drawsDefaultFocusRing` even if `isFocused == true` (for controls drawing a custom ring).
    public let suppressDefaultFocusRing: Bool
    /// Optional explicit layer for `RenderContext.drawsDefaultFocusRing` (automatically captured for sub-canvases at registration).
    public let focusRingLayer: RenderLayer?
    /// Logical roving keyboard focus group ID (distinct from AX container `groupID`).
    /// Regions sharing a non-nil `focusGroupID` collapse to a single Tab stop and support arrow-key roving focus.
    public let focusGroupID: String?
    /// Optional numeric value for range controls (sliders, progress bars, steppers).
    public let numericValue: Double?
    /// Optional numeric bounds for range controls.
    public let numericRange: ClosedRange<Double>?
    /// Optional expanded/collapsed state for disclosures, popovers, comboboxes, and tree items.
    public let isExpanded: Bool?
    /// Marks a form control as currently invalid for accessibility and automated contract checks.
    public let isInvalid: Bool
    /// Marks a text input as secure (password/PIN/token) so UI masking, Copy/Cut blocking,
    /// accessibility projections, and inspector dumps never expose plaintext.
    public let isSecure: Bool
    /// When `true`, redacts `value` and typing traces in `--agent-inspect` / `dumpSceneJSON()`
    /// while keeping the field visible and readable in the live app UI (ideal for pairing URLs or API tokens).
    public let redactInInspector: Bool

    public init(
        id: String,
        actionID: String? = nil,
        rectPt: CGRect,
        clipRectPt: CGRect? = nil,
        zOrder: Int = 0,
        role: AXRole = .button,
        label: String = "",
        value: String? = nil,
        help: String? = nil,
        groupID: String? = nil,
        isSelected: Bool = false,
        isFocused: Bool = false,
        isEnabled: Bool = true,
        isInteractive: Bool = true,
        supportsContextMenu: Bool = false,
        supportsHoverPromotion: Bool = false,
        cursor: CursorStyle = .arrow,
        adjustableGroupID: String? = nil,
        roleDescription: String? = nil,
        bodyPivotPt: CGPoint = .zero,
        bodyAngleRad: Float = 0,
        bodyScale: Float = 1.0,
        localClipRectPt: CGRect? = nil,
        focusRingCornerRadiusPt: Float? = nil,
        suppressDefaultFocusRing: Bool = false,
        focusRingLayer: RenderLayer? = nil,
        focusGroupID: String? = nil,
        numericValue: Double? = nil,
        numericRange: ClosedRange<Double>? = nil,
        isExpanded: Bool? = nil,
        isInvalid: Bool = false,
        isSecure: Bool = false,
        redactInInspector: Bool = false
    ) {
        self.id = id
        self.actionID = actionID ?? id
        self.rectPt = rectPt
        self.clipRectPt = clipRectPt
        self.zOrder = zOrder
        self.role = role
        self.label = label
        self.value = value
        self.help = help
        self.groupID = groupID
        self.isSelected = isSelected
        self.isFocused = isFocused
        self.isEnabled = isEnabled
        self.isInteractive = isInteractive
        self.supportsContextMenu = supportsContextMenu
        self.supportsHoverPromotion = supportsHoverPromotion
        self.cursor = cursor
        self.adjustableGroupID = adjustableGroupID
        self.roleDescription = roleDescription
        self.bodyPivotPt = bodyPivotPt
        self.bodyAngleRad = bodyAngleRad
        let safeScale = bodyScale.isFinite ? max(0, bodyScale) : 1.0
        self.bodyScale = safeScale
        self.rawBodyScale = safeScale
        self.localClipRectPt = localClipRectPt
        self.focusRingCornerRadiusPt = focusRingCornerRadiusPt
        self.suppressDefaultFocusRing = suppressDefaultFocusRing
        self.focusRingLayer = focusRingLayer
        self.focusGroupID = focusGroupID
        self.numericValue = numericValue
        self.numericRange = numericRange
        self.isExpanded = isExpanded
        self.isInvalid = isInvalid
        self.isSecure = isSecure
        self.redactInInspector = redactInInspector
    }

    /// Exact point hit-test accounting for optional 2D rigid-body rotation + uniform scale (`bodyAngleRad`, `bodyScale` around `bodyPivotPt`) and local rotated clipping.
    /// Uses Metal's exact `1e-5` similarity threshold (`abs(mSin) > 1e-5 || abs(mCos - 1.0) > 1e-5`).
    public func containsScreenPoint(_ pointPt: CGPoint) -> Bool {
        guard bodyScale > 0.001 else { return false }
        let mSin = sinf(bodyAngleRad) * bodyScale
        let mCos = cosf(bodyAngleRad) * bodyScale
        if abs(mSin) <= 1e-5 && abs(mCos - 1.0) <= 1e-5 {
            if let lc = localClipRectPt, !lc.contains(pointPt) { return false }
            return rectPt.contains(pointPt)
        }
        let invScale: Float = 1.0 / bodyScale
        let dx = Float(pointPt.x - bodyPivotPt.x) * invScale
        let dy = Float(pointPt.y - bodyPivotPt.y) * invScale
        let c = cosf(-bodyAngleRad)
        let s = sinf(-bodyAngleRad)
        let localPt = CGPoint(
            x: bodyPivotPt.x + CGFloat(dx * c - dy * s),
            y: bodyPivotPt.y + CGFloat(dx * s + dy * c)
        )
        if let lc = localClipRectPt, !lc.contains(localPt) { return false }
        return rectPt.contains(localPt)
    }

    /// Screen-space center of this hit region after any 2D rigid-body rotation and uniform scale.
    public var screenCenterPt: CGPoint {
        let mid = CGPoint(x: rectPt.midX, y: rectPt.midY)
        let mSin = sinf(bodyAngleRad) * bodyScale
        let mCos = cosf(bodyAngleRad) * bodyScale
        if abs(mSin) <= 1e-5 && abs(mCos - 1.0) <= 1e-5 { return mid }
        let dx = mid.x - bodyPivotPt.x
        let dy = mid.y - bodyPivotPt.y
        let c = CGFloat(mCos)
        let s = CGFloat(mSin)
        return CGPoint(
            x: bodyPivotPt.x + dx * c - dy * s,
            y: bodyPivotPt.y + dx * s + dy * c
        )
    }

    /// Screen-space axis-aligned bounding box of this hit region after any 2D rigid-body rotation & uniform scale (used by VoiceOver/AX frames).
    /// Transforms an arbitrary local-space rect into a screen-space axis-aligned bounding box
    /// (accounting for `withRigidBody` rotation and scale, without clipping).
    /// Matches `ZeroKitShaders.swift` (`abs(xform.z) > 1e-5 || abs(xform.w - 1.0) > 1e-5`) bit-for-bit.
    private func transformLocalRectToScreenBounds(_ localRect: CGRect, effectiveScale: Float? = nil, forceTransform: Bool = false) -> CGRect {
        let sVal = effectiveScale ?? bodyScale
        let minScale: Float = (effectiveScale != nil) ? 0.0 : 0.001
        guard sVal > minScale, !localRect.isNull, !localRect.isEmpty else { return .zero }
        let mSin = sinf(bodyAngleRad) * sVal
        let mCos = cosf(bodyAngleRad) * sVal
        if !forceTransform && abs(mSin) <= 1e-5 && abs(mCos - 1.0) <= 1e-5 { return localRect }
        let c = CGFloat(mCos)
        let s = CGFloat(mSin)
        let corners = [
            CGPoint(x: localRect.minX, y: localRect.minY),
            CGPoint(x: localRect.maxX, y: localRect.minY),
            CGPoint(x: localRect.maxX, y: localRect.maxY),
            CGPoint(x: localRect.minX, y: localRect.maxY)
        ]
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for pt in corners {
            let dx = pt.x - bodyPivotPt.x
            let dy = pt.y - bodyPivotPt.y
            let rx = bodyPivotPt.x + dx * c - dy * s
            let ry = bodyPivotPt.y + dx * s + dy * c
            minX = min(minX, rx)
            minY = min(minY, ry)
            maxX = max(maxX, rx)
            maxY = max(maxY, ry)
        }
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    public var screenBoundingRectPt: CGRect {
        guard bodyScale > 0.001 else { return .zero }
        let effectiveLocalRect: CGRect
        if let lc = localClipRectPt {
            let inter = rectPt.intersection(lc)
            if inter.isNull || inter.isEmpty { return .zero }
            effectiveLocalRect = inter
        } else {
            effectiveLocalRect = rectPt
        }
        return transformLocalRectToScreenBounds(effectiveLocalRect)
    }

    /// Conservative screen-space bounding rectangle for fail-closed screenshot/movie redaction.
    /// Uses the un-collapsed `rawBodyScale` (so tiny composed scales like `0.03 * 0.03 = 0.0009` on large
    /// GPU primitives are still redacted) and unclipped `rectPt` whenever rotation, local clipping, or
    /// sub-threshold scaling is active. Near Metal's `1e-5` linear threshold boundary, unions both
    /// untransformed and transformed bounds to remain fail-closed against 1-ULP float drift.
    public var conservativeRedactionRectPt: CGRect {
        let sVal = rawBodyScale > 0 ? rawBodyScale : bodyScale
        guard sVal > 0 else { return .zero }
        let mSin = sinf(bodyAngleRad) * sVal
        let mCos = cosf(bodyAngleRad) * sVal
        var bounds = transformLocalRectToScreenBounds(rectPt, effectiveScale: sVal)
        let nearThreshold = (abs(mSin) > 1e-6 || abs(mCos - 1.0) > 1e-6)
            && abs(mSin) <= 2e-5 && abs(mCos - 1.0) <= 2e-5
        if nearThreshold {
            bounds = bounds.union(rectPt).union(transformLocalRectToScreenBounds(rectPt, effectiveScale: sVal, forceTransform: true))
        }
        if abs(bodyAngleRad) > 1e-5 || localClipRectPt != nil || sVal <= 0.001 || nearThreshold {
            return bounds
        }
        return clipRectPt.map { bounds.intersection($0) } ?? bounds
    }
}

public struct ScrollZone: Sendable {
    public let id: String
    public let rectPt: CGRect
    public let isHorizontal: Bool

    public init(id: String, rectPt: CGRect, isHorizontal: Bool) {
        self.id = id
        self.rectPt = rectPt
        self.isHorizontal = isHorizontal
    }
}

/// Content scaling mode for `RenderContext.addTexture(...)`.
public enum TextureContentMode: Sendable, Equatable {
    /// Scale uniformly to fill `rectPt`, cropping excess edges (aspect-fill).
    case fill
    /// Scale uniformly to fit entirely inside `rectPt` centered without distortion or edge smear (aspect-fit).
    case fit
    /// Stretch texture UVs directly across `rectPt` (1:1 for exact-sized live surfaces like IOSurface / `#Preview`).
    case stretch
}

/// Source alpha convention for `RenderContext.addTexture(...)`.
public enum TextureAlphaMode: Sendable, Equatable {
    /// Texture stores straight (non-premultiplied) alpha.
    case straight
    /// Texture stores premultiplied alpha (e.g. CoreGraphics, `TexturePool`, `IOSurface`, SwiftUI `#Preview`, Chromium OSR).
    /// Un-premultiplied in-shader before straight-alpha blending so edges never fringe dark while preserving HDR/EDR RGB `> 1.0`.
    case premultiplied
    /// Treat texture as fully opaque (`alpha = 1.0`), ignoring `tex.a` (safe for BGRX `IOSurface`s with zero/undefined alpha).
    case opaque
}

@_spi(ZeroKitGPU) public struct TexturedQuadDrawCommand {
    public var instance: TexturedQuadInstanceGPU
    public let rgbaTexture: MTLTexture?
    public let videoYTexture: MTLTexture?
    public let videoCbCrTexture: MTLTexture?
    public let retainedRefs: [AnyObject]
    public var customPipeline: CustomQuadPipeline?
    public var fragmentUniforms: [UInt8]?
    public var requestsGlassBackdrop: Bool
    public var requestsSharpSceneTexture: Bool

    public init(
        instance: TexturedQuadInstanceGPU,
        rgbaTexture: MTLTexture? = nil,
        videoYTexture: MTLTexture? = nil,
        videoCbCrTexture: MTLTexture? = nil,
        retainedRefs: [AnyObject] = [],
        customPipeline: CustomQuadPipeline? = nil,
        fragmentUniforms: [UInt8]? = nil,
        requestsGlassBackdrop: Bool = false,
        requestsSharpSceneTexture: Bool = false
    ) {
        self.instance = instance
        self.rgbaTexture = rgbaTexture
        self.videoYTexture = videoYTexture
        self.videoCbCrTexture = videoCbCrTexture
        self.retainedRefs = retainedRefs
        self.customPipeline = customPipeline
        self.fragmentUniforms = fragmentUniforms
        self.requestsGlassBackdrop = requestsGlassBackdrop
        self.requestsSharpSceneTexture = requestsSharpSceneTexture
    }
}

public struct ScrollbarGeometry: Sendable {
    public let id: String
    public let trackRectPt: CGRect
    public let thumbRectPt: CGRect
    public let hitRectPt: CGRect
    public let maxOffset: Float
    public let isHorizontal: Bool

    public init(id: String, trackRectPt: CGRect, thumbRectPt: CGRect, hitRectPt: CGRect, maxOffset: Float, isHorizontal: Bool) {
        self.id = id
        self.trackRectPt = trackRectPt
        self.thumbRectPt = thumbRectPt
        self.hitRectPt = hitRectPt
        self.maxOffset = maxOffset
        self.isHorizontal = isHorizontal
    }
}

public struct BehindWindowCutout: Sendable {
    public let rectPx: SIMD4<Float>
    public let radiusPx: Float
    public let opacity: Float
    public let bottomFadePx: Float
    public let bottomCutoffPx: Float

    public init(
        rectPx: SIMD4<Float>,
        radiusPx: Float,
        opacity: Float = 1.0,
        bottomFadePx: Float = 0,
        bottomCutoffPx: Float = 0
    ) {
        self.rectPx = rectPx
        self.radiusPx = radiusPx
        self.opacity = opacity
        self.bottomFadePx = bottomFadePx
        self.bottomCutoffPx = bottomCutoffPx
    }
}

// MARK: - Immutable RenderScene + Agent JSON Introspection

public struct RenderScene {
    public let viewportPt: CGSize
    public let scale: Float
    /// Resolved scene surface polarity (`ctx.palette.isLight`).
    public let isLightMode: Bool
    /// Host OS window appearance polarity (`ctx.hostIsLightMode`).
    public let hostIsLightMode: Bool
    /// Optional raw bytes bound at `buffer(3)` for custom `ShaderLibraryOverride` extensions.
    @_spi(ZeroKitGPU) public let shaderExtensionUniforms: [UInt8]
    /// Optional per-`RenderLayer.rawValue` override bytes bound at `buffer(3)` for custom shader extensions.
    @_spi(ZeroKitGPU) public let layerShaderExtensionUniforms: [Int: [UInt8]]
    /// When `true`, routes all UI modes through the general `uiSurfaceFragment` instead of specialized fast-path PSOs.
    @_spi(ZeroKitGPU) public var disableFastUIPaths: Bool
    /// When `true`, forces `ScrollEdgePocket` to refresh the blur pyramid for transformed upper layers.
    @_spi(ZeroKitGPU) public let forcesScrollPocketBlurRefresh: Bool
    /// Bitmask of `RenderLayer.rawValue` layers whose default glyph pass is owned by custom `CompositorRenderHooks`.
    @_spi(ZeroKitGPU) public let suppressedGlyphLayerMask: UInt16
    /// When `true`, automated contrast audits skip this frame (e.g. stylized non-standard shader overlays).
    public let auditSkipContrastCheck: Bool
    public let backdropConfig: BackdropConfig
    @_spi(ZeroKitGPU) public let backdrop: BackdropUniformsGPU
    public let clearColor: SIMD4<Float>
    @_spi(ZeroKitGPU) public private(set) var layerUI: [[UIInstanceGPU]]
    @_spi(ZeroKitGPU) public private(set) var layerUIVibrancy: [[GlyphVibrancy]]
    @_spi(ZeroKitGPU) public private(set) var layerQuads: [[TexturedQuadDrawCommand]]
    @_spi(ZeroKitGPU) public private(set) var layerGlyphs: [[[GlyphInstanceGPU]]]
    @_spi(ZeroKitGPU) public private(set) var layerVibrantLighterGlyphs: [[[GlyphInstanceGPU]]]
    @_spi(ZeroKitGPU) public private(set) var layerVibrantDarkerGlyphs: [[[GlyphInstanceGPU]]]
    @_spi(ZeroKitGPU) public private(set) var layerOrderedGroups: [[OrderedDrawGroupSlice]]
    public let cachedTotalUIInstances: Int
    public let cachedTotalQuads: Int
    public let cachedTotalGlyphQuads: Int
    public let glassBandsPx: [SIMD4<Float>]
    public let cutouts: [BehindWindowCutout]
    public let scrollEdgePocket: ScrollEdgePocketConfig?
    public let scrollEdgePockets: [ScrollEdgePocketConfig]
    @_spi(ZeroKitGPU) public let liftLenses: [LiftLensRecord]
    public let hitRegions: [HitRegion]
    public let axContainers: [AXContainer]
    public let scrollZones: [ScrollZone]
    public let scrollbars: [String: ScrollbarGeometry]
    public let namedRectsPt: [String: CGRect]
    public let isAnimating: Bool
    public let compositePromotedCardIntoBlurPyramid: Bool
    public let hasInFlightTextureLoads: Bool
    public let skipDefaultBackdrop: Bool
    public private(set) var externalGlassBackdropTexture: MTLTexture?
    public let externalGlassBackdropSizePx: SIMD2<Float>
    public let externalGlassBackdropOffsetPx: SIMD2<Float>
    public let externalGlassBackdropScale: Float
    public let externalGlassBackdropOpaqueFallbackRGB: SIMD4<Float>
    public let requiresOffscreenSceneTexture: Bool
    public let needsSharpSceneTexture: Bool
    public let atlasGeneration: UInt64
    public private(set) var userPayload: AnyObject?
    public var sceneAttachments: [ObjectIdentifier: Any] = [:]
    public private(set) var retainedFrameRefs: [AnyObject]
    /// Screen-space bounding rects of any rendered `redactInInspector` fields (tracked even during
    /// `withHitsDisabled` dismissal animations and `withRigidBody` transforms so inspector PNGs never leak them).
    public var inspectorRedactedRectsPt: [CGRect] = []
    /// IDs & actionIDs of any sensitive (`isSecure` / `redactInInspector`) regions encountered during the frame,
    /// including under `withHitsDisabled`, so inspector click refusal guards never miss hidden/dismissing fields.
    public var inspectorRedactedRegionIDs: Set<String> = []
    /// Non-interactive regions recorded under `withHitsDisabled` (e.g. during reveal/dismissal transitions)
    /// so historical sensitivity registries can still redact their screen bounds even if `isSecure` was toggled off.
    public var suppressedHitRegions: [HitRegion] = []
    /// Set to `true` when an active sensitive editor or delegate had no resolvable geometry at capture time,
    /// ensuring standalone `ZeroKitAgentInspect.redactScreenshotIfNeeded` fails closed instead of exporting unredacted pixels.
    public var hasUnresolvedSensitiveGeometry: Bool = false

    /// Pure-Core non-blank framebuffer check (zero AppKit/UIKit dependency) verifying that `image`
    /// has positive dimensions and non-zero, non-uniform pixel content.
    public static func verifyNonBlankCGImage(_ image: CGImage) -> Bool {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return false }
        let sampleW = min(w, 64)
        let sampleH = min(h, 64)
        var rgba = [UInt8](repeating: 0, count: sampleW * sampleH * 4)
        let ok = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: sampleW,
                    height: sampleH,
                    bitsPerComponent: 8,
                    bytesPerRow: sampleW * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))
            return true
        }
        guard ok else { return false }
        var nonBlack = 0
        var minLuma = 255
        var maxLuma = 0
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            let l = (r * 77 + g * 150 + b * 29) >> 8
            if l > 2 { nonBlack += 1 }
            if l < minLuma { minLuma = l }
            if l > maxLuma { maxLuma = l }
        }
        return nonBlack > 0 && (maxLuma - minLuma) > 1
    }

    /// Resolves overflow-safe, pixel-clamped scroll-edge pocket bounds for this scene (or an explicit
    /// offscreen target pixel size). Shared by `hasActiveScrollEdgePocket` and `Compositor` so neither
    /// can ever trap on non-finite or extreme floating-point pocket extents.
    public func resolvedScrollEdgePocketBoundsPx(
        targetWidthPx: Int? = nil,
        targetHeightPx: Int? = nil
    ) -> (minX: Int, maxX: Int, bandH: Int)? {
        guard let pocket = scrollEdgePocket, pocket.intensity.isFinite, pocket.intensity > 0.002 else { return nil }
        let s = scale.isFinite ? max(1.0, scale) : 1.0
        let pxW: Int
        let pxH: Int
        if let tw = targetWidthPx, let th = targetHeightPx {
            guard tw > 0, th > 0, tw <= 16384, th <= 16384 else { return nil }
            pxW = tw
            pxH = th
        } else {
            let rawW = Double(viewportPt.width) * Double(s)
            let rawH = Double(viewportPt.height) * Double(s)
            guard rawW.isFinite, rawH.isFinite, rawW > 0, rawH > 0, rawW <= 16384, rawH <= 16384 else { return nil }
            pxW = max(1, min(16384, Int(rawW.rounded())))
            pxH = max(1, min(16384, Int(rawH.rounded())))
        }
        guard viewportPt.width.isFinite,
              pocket.leadingInsetPt.isFinite,
              pocket.trailingInsetPt.isFinite,
              pocket.pocketExtentPt.isFinite else { return nil }
        let rawMinX = floor(Double(pocket.leadingInsetPt) * Double(s))
        let rawMaxX = ceil((Double(viewportPt.width) - Double(pocket.trailingInsetPt)) * Double(s))
        let rawBandH = ceil(Double(pocket.pocketExtentPt) * Double(s))
        guard rawMinX.isFinite, rawMaxX.isFinite, rawBandH.isFinite else { return nil }
        let minXPx = max(0, min(pxW, Int(max(-1e9, min(1e9, rawMinX)))))
        let maxXPx = max(minXPx, min(pxW, Int(max(-1e9, min(1e9, rawMaxX)))))
        let bandHPx = max(0, min(pxH, Int(max(-1e9, min(1e9, rawBandH)))))
        guard maxXPx > minXPx && bandHPx > 0 else { return nil }
        return (minXPx, maxXPx, bandHPx)
    }

    public var effectiveScrollEdgePockets: [ScrollEdgePocketConfig] {
        if !scrollEdgePockets.isEmpty { return scrollEdgePockets }
        if let p = scrollEdgePocket { return [p] }
        return []
    }

    public var hasActiveScrollEdgePocket: Bool {
        let s = scale.isFinite ? max(1.0, scale) : 1.0
        let rawW = Float(viewportPt.width) * s
        let rawH = Float(viewportPt.height) * s
        guard rawW.isFinite, rawH.isFinite, rawW > 0, rawH > 0 else { return false }
        let pxW = max(1, Int(min(Float(Int.max / 2), rawW.rounded())))
        let pxH = max(1, Int(min(Float(Int.max / 2), rawH.rounded())))
        @inline(__always)
        func clampPx(_ v: Float, lo: Int, hi: Int, useCeil: Bool) -> Int {
            guard v.isFinite else { return lo }
            let r = useCeil ? ceilf(v) : floorf(v)
            return Int(max(Float(lo), min(Float(hi), r)))
        }
        for pocket in effectiveScrollEdgePockets where pocket.intensity.isFinite && pocket.intensity > 0.002 {
            switch pocket.edge {
            case .top, .bottom:
                let minXPx = clampPx(pocket.leadingInsetPt * s, lo: 0, hi: pxW, useCeil: false)
                let maxXPx = clampPx((Float(viewportPt.width) - pocket.trailingInsetPt) * s, lo: minXPx, hi: pxW, useCeil: true)
                let bandHPx = clampPx(pocket.pocketExtentPt * s, lo: 0, hi: pxH, useCeil: true)
                if maxXPx > minXPx && bandHPx > 0 { return true }
            case .leading, .trailing:
                let minYPx = clampPx(pocket.leadingInsetPt * s, lo: 0, hi: pxH, useCeil: false)
                let maxYPx = clampPx((Float(viewportPt.height) - pocket.trailingInsetPt) * s, lo: minYPx, hi: pxH, useCeil: true)
                let bandWPx = clampPx(pocket.pocketExtentPt * s, lo: 0, hi: pxW, useCeil: true)
                if maxYPx > minYPx && bandWPx > 0 { return true }
            }
        }
        return false
    }
    public var hasSelfRefractingLiftLens: Bool { !liftLenses.isEmpty }
    public var needsBlurPyramid: Bool { !glassBandsPx.isEmpty || hasActiveScrollEdgePocket }
    public var needsOffscreenSceneTexture: Bool { needsBlurPyramid || requiresOffscreenSceneTexture || needsSharpSceneTexture || hasSelfRefractingLiftLens }
    /// `true` while per-layer GPU geometry arrays are intact (becomes `false` after `releaseGeometryStorage()`).
    public var hasRetainedGeometry: Bool {
        let n = RenderLayer.allCases.count
        return layerUI.count == n &&
            layerUIVibrancy.count == n &&
            layerQuads.count == n &&
            layerGlyphs.count == n &&
            layerVibrantLighterGlyphs.count == n &&
            layerVibrantDarkerGlyphs.count == n &&
            layerOrderedGroups.count == n
    }

    public var totalUIInstances: Int { cachedTotalUIInstances }
    public var totalQuads: Int { cachedTotalQuads }
    public var totalGlyphQuads: Int { cachedTotalGlyphQuads }

    /// Releases transient GPU instance arrays and per-frame object references (`userPayload`,
    /// `sceneAttachments`, `retainedFrameRefs`, `externalGlassBackdropTexture`) once `Compositor.encode`
    /// has copied them to Metal ring buffers, keeping `RenderContext`'s backing arrays uniquely referenced
    /// (refcount == 1) so the next frame's `beginFrame()` avoids 120 Hz Swift copy-on-write reallocations.
    public mutating func releaseGeometryStorage() {
        layerUI = []
        layerUIVibrancy = []
        layerQuads = []
        layerGlyphs = []
        layerVibrantLighterGlyphs = []
        layerVibrantDarkerGlyphs = []
        layerOrderedGroups = []
        externalGlassBackdropTexture = nil
        userPayload = nil
        sceneAttachments.removeAll(keepingCapacity: false)
        retainedFrameRefs = []
    }

    public func hitTest(pointPt: CGPoint, includeNonInteractive: Bool = false, minZOrder: Int? = nil) -> HitRegion? {
        var best: HitRegion?
        for region in hitRegions {
            guard region.isEnabled else { continue }
            if !includeNonInteractive && !region.isInteractive { continue }
            if let minZ = minZOrder, region.zOrder < minZ { continue }
            if let clip = region.clipRectPt, !clip.contains(pointPt) { continue }
            guard region.containsScreenPoint(pointPt) else { continue }
            if best == nil || region.zOrder >= best!.zOrder {
                best = region
            }
        }
        return best
    }

    public func horizontalScrollZone(at pointPt: CGPoint) -> ScrollZone? {
        scrollZones.last { $0.isHorizontal && $0.rectPt.contains(pointPt) }
    }
}

