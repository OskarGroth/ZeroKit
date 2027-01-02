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

/// 80-byte GPU uniform block for dual-tone stretched C2-quintic GPU Aurora backgrounds.
@_spi(ZeroKitGPU) public struct AuroraUniformsGPU {
    public var resolution: SIMD2<Float>
    public var baseColor: SIMD4<Float>
    public var tintColor: SIMD4<Float>
    public var secondaryTintColor: SIMD4<Float>
    public var leadingInsetPx: Float
    public var backingScale: Float
    public var isLightMode: Float
    public var intensity: Float

    public init(
        resolution: SIMD2<Float>,
        baseColor: SIMD4<Float>,
        tintColor: SIMD4<Float>,
        secondaryTintColor: SIMD4<Float>,
        leadingInsetPx: Float,
        backingScale: Float,
        isLightMode: Float,
        intensity: Float
    ) {
        self.resolution = resolution
        self.baseColor = baseColor
        self.tintColor = tintColor
        self.secondaryTintColor = secondaryTintColor
        self.leadingInsetPx = leadingInsetPx
        self.backingScale = backingScale
        self.isLightMode = isLightMode
        self.intensity = intensity
    }
}

public struct AuroraBackgroundState: Sendable {
    public var enabled: Bool
    public var leadingInsetPt: CGFloat
    public var tintColor: SIMD4<Float>
    public var secondaryTintColor: SIMD4<Float>
    public var baseColorOverride: SIMD4<Float>?
    public var intensity: Float

    public init(
        enabled: Bool = false,
        leadingInsetPt: CGFloat = 0,
        tintColor: SIMD4<Float> = SIMD4<Float>(0.22, 0.38, 0.72, 0.28),
        secondaryTintColor: SIMD4<Float> = SIMD4<Float>(0.36, 0.28, 0.66, 0.16),
        baseColorOverride: SIMD4<Float>? = nil,
        intensity: Float = 1.0
    ) {
        self.enabled = enabled
        self.leadingInsetPt = leadingInsetPt
        self.tintColor = tintColor
        self.secondaryTintColor = secondaryTintColor
        self.baseColorOverride = baseColorOverride
        self.intensity = intensity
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
    public var aux: SIMD4<Float> = .zero
    public var stage3D0: SIMD4<Float> = .zero // (centerPx.x, centerPx.y, perspDistPx, scaleFactor)
    public var stage3D1: SIMD4<Float> = .zero // (pitchRad, yawRad, foldRad, amount)
    public var stage3D2: SIMD4<Float> = .zero // (extrudeLiftPx, sliceMode, auxX, auxY)
    public var targetRectPx: SIMD4<Float> = .zero        // ROI prepass target (originX, originY, width, height); z <= 0 = full viewport
    public var lensBackdropRectPx: SIMD4<Float> = .zero  // Pass 2 ROI texture (originX, originY, texW, texH)
    public var lensBackdropValidPx: SIMD4<Float> = .zero // Pass 2 ROI valid span (validW, validH, 0, 0)

    public init(
        resolution: SIMD2<Float>,
        uvScale: SIMD2<Float>,
        aux: SIMD4<Float> = .zero,
        stage3D0: SIMD4<Float> = .zero,
        stage3D1: SIMD4<Float> = .zero,
        stage3D2: SIMD4<Float> = .zero,
        targetRectPx: SIMD4<Float> = .zero,
        lensBackdropRectPx: SIMD4<Float> = .zero,
        lensBackdropValidPx: SIMD4<Float> = .zero
    ) {
        self.resolution = resolution
        self.uvScale = uvScale
        self.aux = aux
        self.stage3D0 = stage3D0
        self.stage3D1 = stage3D1
        self.stage3D2 = stage3D2
        self.targetRectPx = targetRectPx
        self.lensBackdropRectPx = lensBackdropRectPx
        self.lensBackdropValidPx = lensBackdropValidPx
    }
}

/// N-Body Liquid-Crystal SDF field uniforms (up to 10 capsules/orbs + 3 capillary ripple impulses, 400 bytes).
@_spi(ZeroKitGPU) public struct LiquidFieldUniformsGPU: Sendable {
    public var meta: SIMD4<Float>      // x: count (0..10), y: smoothKPt, z: frost (0..1), w: rippleCount (0..3)
    public var shapes0: SIMD4<Float>   // cx, cy, halfW, halfH (in pt)
    public var shapes1: SIMD4<Float>
    public var shapes2: SIMD4<Float>
    public var shapes3: SIMD4<Float>
    public var shapes4: SIMD4<Float>
    public var shapes5: SIMD4<Float>
    public var shapes6: SIMD4<Float>
    public var shapes7: SIMD4<Float>
    public var shapes8: SIMD4<Float>
    public var shapes9: SIMD4<Float>
    public var radii0: SIMD4<Float>    // x: radiusPt, y: sinA, z: cosA, w: jiggleScale
    public var radii1: SIMD4<Float>
    public var radii2: SIMD4<Float>
    public var radii3: SIMD4<Float>
    public var radii4: SIMD4<Float>
    public var radii5: SIMD4<Float>
    public var radii6: SIMD4<Float>
    public var radii7: SIMD4<Float>
    public var radii8: SIMD4<Float>
    public var radii9: SIMD4<Float>
    public var ripple0: SIMD4<Float>   // xy: centerPt, z: ageSeconds, w: amplitude
    public var ripple1: SIMD4<Float>
    public var ripple2: SIMD4<Float>
    public var style: SIMD4<Float>     // x: lightMode, y: time, z: chromaStrength, w: shadowStrength

    public static let empty = LiquidFieldUniformsGPU(
        meta: .zero,
        shapes0: .zero, shapes1: .zero, shapes2: .zero, shapes3: .zero, shapes4: .zero,
        shapes5: .zero, shapes6: .zero, shapes7: .zero, shapes8: .zero, shapes9: .zero,
        radii0: .zero, radii1: .zero, radii2: .zero, radii3: .zero, radii4: .zero,
        radii5: .zero, radii6: .zero, radii7: .zero, radii8: .zero, radii9: .zero,
        ripple0: .zero, ripple1: .zero, ripple2: .zero,
        style: .zero
    )
}

/// Optional homogeneous `1/w` 3D perspective & open-book V-fold camera transform applied on the GPU
/// to selected render layers (e.g. `.baseChrome`), paired with exact closed-form CPU ray–plane
/// `project` / `unproject` so live text editing, selection, and orb dragging remain 1:1 in 3D.
@_spi(ZeroKitGPU) public struct StagePerspective3D: Equatable, Sendable {
    public var amount: Float          // 0 = flat 2D, 1 = full 3D
    public var centerPt: SIMD2<Float> // Spread center in pt (spine lies at x = centerPt.x)
    public var pitchRad: Float        // X tilt (+ tilts top away from viewer, bottom toward viewer)
    public var yawRad: Float          // Y orbit/parallax rotation
    public var foldRad: Float         // Open-book V-fold angle per side around spine x = centerPt.x
    public var scaleFactor: Float     // Gentle camera pull-back (e.g. 0.90 at full 3D)
    public var perspDistPt: Float     // Focal distance in pt (e.g. 1350.0)
    public var glyphExtrudeDepthPt: Float // 3D extruded glyph thickness along page normal (0 = flat 2D ink)
    public var effectStrength: Float      // Optional generic 0..1 custom 3D effect strength (consumed by host render hooks / shaders)
    public var reflectionPlaneYPt: Float  // Optional generic Y plane (pt) for host-driven planar reflections (> 0 enables)
    public var suppressDefaultGlyphPass: Bool // When true, host renderHooks own glyph rendering for layers in layerMask
    public var layerMask: UInt16          // Bitmask of affected RenderLayers (up to 16 layers)

    public static let flat = StagePerspective3D(
        amount: 0,
        centerPt: .zero,
        pitchRad: 0,
        yawRad: 0,
        foldRad: 0,
        scaleFactor: 1.0,
        perspDistPt: 1350.0,
        glyphExtrudeDepthPt: 0.0,
        effectStrength: 0.0,
        reflectionPlaneYPt: 0.0,
        suppressDefaultGlyphPass: false,
        layerMask: 0
    )

    public init(
        amount: Float,
        centerPt: SIMD2<Float>,
        pitchRad: Float,
        yawRad: Float,
        foldRad: Float,
        scaleFactor: Float = 1.0,
        perspDistPt: Float = 1350.0,
        glyphExtrudeDepthPt: Float = 0.0,
        effectStrength: Float = 0.0,
        reflectionPlaneYPt: Float = 0.0,
        suppressDefaultGlyphPass: Bool = false,
        layerMask: UInt16 = 1 << UInt16(RenderLayer.baseChrome.rawValue)
    ) {
        self.amount = amount
        self.centerPt = centerPt
        self.pitchRad = pitchRad
        self.yawRad = yawRad
        self.foldRad = foldRad
        self.scaleFactor = scaleFactor
        self.perspDistPt = max(200.0, perspDistPt)
        self.glyphExtrudeDepthPt = max(0.0, glyphExtrudeDepthPt)
        self.effectStrength = max(0.0, min(1.0, effectStrength))
        self.reflectionPlaneYPt = max(0.0, reflectionPlaneYPt)
        self.suppressDefaultGlyphPass = suppressDefaultGlyphPass
        self.layerMask = layerMask
    }

    public func isActive(forLayer layerIndex: Int) -> Bool {
        layerIndex >= 0 && layerIndex < 16 && amount > 0.0001 && ((layerMask & (1 << UInt16(layerIndex))) != 0)
    }

    /// Exact CPU mirror of the GPU vertex shader's 3D open-book projection with page-normal Z-lift.
    /// Returns projected screen point in pt AND homogeneous `w` (for perspective radius scaling).
    public func project(pagePt: CGPoint, liftZPt: Float = 0) -> (screenPt: CGPoint, w: Float) {
        guard amount > 0.0001 else { return (pagePt, 1.0) }
        let dx = Float(pagePt.x) - centerPt.x
        let dy = Float(pagePt.y) - centerPt.y

        let cf = cosf(foldRad), sf = sinf(foldRad)
        let side: Float = dx >= 0 ? 1.0 : -1.0
        let bx = dx * cf - side * sf * liftZPt
        let by = dy
        let bz = -abs(dx) * sf - cf * liftZPt

        let cp = cosf(pitchRad), sp = sinf(pitchRad)
        let y1 = by * cp + bz * sp
        let z1 = -by * sp + bz * cp

        let cy = cosf(yawRad), sy = sinf(yawRad)
        let x2 = bx * cy + z1 * sy
        let y2 = y1
        let z2 = -bx * sy + z1 * cy

        let w = max(0.28, 1.0 + z2 / perspDistPt)
        let screenX = centerPt.x + (x2 * scaleFactor) / w
        let screenY = centerPt.y + (y2 * scaleFactor) / w
        return (CGPoint(x: CGFloat(screenX), y: CGFloat(screenY)), w)
    }

    /// Exact closed-form ray–plane inverse of `project(pagePt:liftZPt:)` across both hinged book pages.
    public func unproject(screenPt: CGPoint, liftZPt: Float = 0) -> CGPoint {
        guard amount > 0.0001 else { return screenPt }
        let sfInv = 1.0 / max(0.05, scaleFactor)
        let u = (Float(screenPt.x) - centerPt.x) * sfInv
        let v = (Float(screenPt.y) - centerPt.y) * sfInv

        let cp = cosf(pitchRad), sp = sinf(pitchRad)
        let cy = cosf(yawRad), sy = sinf(yawRad)

        func inverseRotate(_ p: SIMD3<Float>) -> SIMD3<Float> {
            // Undo yaw (-yaw), then undo pitch (-pitch)
            let rx = p.x * cy - p.z * sy
            let ry = p.y
            let rz = p.x * sy + p.z * cy
            return SIMD3<Float>(rx, ry * cp - rz * sp, ry * sp + rz * cp)
        }

        let ob = inverseRotate(SIMD3<Float>(0, 0, -perspDistPt))
        let db = inverseRotate(SIMD3<Float>(u, v, perspDistPt))

        let cf = max(0.1, cosf(foldRad)), sf = sinf(foldRad)

        // Right page plane (dx >= 0): bx*sin(fold) + bz*cos(fold) = -liftZ
        let numR = -liftZPt - (ob.x * sf + ob.z * cf)
        let denR = db.x * sf + db.z * cf
        if abs(denR) > 1e-5 {
            let wR = numR / denR
            let bxR = ob.x + wR * db.x
            let dxR = (bxR + sf * liftZPt) / cf
            if dxR >= -0.01 {
                let dyR = ob.y + wR * db.y
                return CGPoint(x: CGFloat(centerPt.x + dxR), y: CGFloat(centerPt.y + dyR))
            }
        }

        // Left page plane (dx <= 0): -bx*sin(fold) + bz*cos(fold) = -liftZ
        let numL = -liftZPt - (-ob.x * sf + ob.z * cf)
        let denL = -db.x * sf + db.z * cf
        if abs(denL) > 1e-5 {
            let wL = numL / denL
            let bxL = ob.x + wL * db.x
            let dxL = (bxL - sf * liftZPt) / cf
            let dyL = ob.y + wL * db.y
            return CGPoint(x: CGFloat(centerPt.x + dxL), y: CGFloat(centerPt.y + dyL))
        }
        return screenPt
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

public enum BackdropStyle: Float, CaseIterable, Sendable {
    case solid = 0
    case contours = 1
    case aurora = 2
    case vividPrism = 3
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
        style: BackdropStyle = .contours,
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
    public var style: Float = 1
    public var intensity: Float = 1.0
    public var pad0: Float = 0.0
    public var pad1: Float = 0.0
    public var baseColor: SIMD4<Float> = SIMD4<Float>(0.045, 0.048, 0.058, 1.0)
    public var accentA: SIMD4<Float> = SIMD4<Float>(0.16, 0.34, 0.62, 1.0)
    public var accentB: SIMD4<Float> = SIMD4<Float>(0.42, 0.22, 0.58, 1.0)

    public init() {}
}

@_spi(ZeroKitGPU) public struct CardInstanceGPU {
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

/// Atomic foreground ink pairing RGBA color and `GlyphVibrancy` as one indivisible value,
/// making it impossible at compile time to pass a Light Mode `.plusDarker` color with `.none` vibrancy.
public struct Ink: Sendable, Equatable {
    public let color: SIMD4<Float>
    public let vibrancy: GlyphVibrancy

    @inline(__always)
    public init(color: SIMD4<Float>, vibrancy: GlyphVibrancy = .none) {
        self.color = color
        self.vibrancy = vibrancy
    }

    @inline(__always)
    public static func solid(_ color: SIMD4<Float>) -> Ink {
        Ink(color: color, vibrancy: .none)
    }

    @inline(__always)
    public static func vibrant(_ color: SIMD4<Float>, vibrancy: GlyphVibrancy) -> Ink {
        Ink(color: color, vibrancy: vibrancy)
    }

    @inline(__always)
    public static func glassPrimary(isLight: Bool) -> Ink {
        if isLight {
            return Ink(color: SIMD4<Float>(1.0, 1.0, 1.0, 1.0), vibrancy: .plusDarker)
        } else {
            return Ink(color: SIMD4<Float>(0.95, 0.95, 0.95, 1.0), vibrancy: .plusLighter)
        }
    }

    @inline(__always)
    public static func glassSecondary(isLight: Bool) -> Ink {
        if isLight {
            return Ink(color: SIMD4<Float>(0.40, 0.40, 0.40, 1.0), vibrancy: .plusDarker)
        } else {
            return Ink(color: SIMD4<Float>(0.30, 0.30, 0.30, 1.0), vibrancy: .plusLighter)
        }
    }

    /// Returns a copy with alpha scaled by `multiplier`, preserving blend/vibrancy semantics.
    @inline(__always)
    public func withOpacity(_ multiplier: Float) -> Ink {
        Ink(color: SIMD4<Float>(color.x, color.y, color.z, color.w * multiplier), vibrancy: vibrancy)
    }
}

/// Semantic foreground ink role resolved by `RenderContext.ink(_:on:)`.
public enum InkRole: Sendable, Equatable {
    case primary
    case secondary
    case muted
    case accent
    case good
    case warn
    case danger
}

/// Surface backing under a foreground label or symbol, controlling automatic vibrancy & accessibility fallback.
public enum InkSurface: Sendable, Equatable {
    /// Standard opaque or tinted surface using resolved `ctx.palette`.
    case palette
    /// Liquid Glass or Apple window material matching resolved `ctx.palette.isLight` (auto-falls back to crisp solid ink under `reduceTransparency`).
    case glass
    /// Behind-window glass resolving live `ctx.adaptiveGlassIsLight` (auto-falls back to solid ink under `reduceTransparency`).
    case adaptiveGlass
    /// Solid colored fill (e.g. accent or destructive button), automatically computing WCAG-calibrated ink via `Theme.filledForeground(on:)`.
    case filled(SIMD4<Float>)
}

/// Semantic Apple-calibrated typography preset pairing font weight, nominal size, tracking, and Dynamic Type scaling.
public struct TextStyle: Sendable, Equatable {
    public let role: FontRole
    public let sizePt: CGFloat
    public let trackingPt: Float
    public let applyTextScale: Bool

    public init(role: FontRole, sizePt: CGFloat, trackingPt: Float = 0, applyTextScale: Bool = true) {
        self.role = role
        self.sizePt = sizePt
        self.trackingPt = trackingPt
        self.applyTextScale = applyTextScale
    }

    public static let title = TextStyle(role: .bold, sizePt: 20, trackingPt: -0.2)
    public static let headline = TextStyle(role: .semibold, sizePt: 15, trackingPt: -0.1)
    public static let body = TextStyle(role: .regular, sizePt: 13)
    public static let controlLabel = TextStyle(role: .medium, sizePt: 13)
    public static let secondaryLabel = TextStyle(role: .regular, sizePt: 12)
    public static let sidebarItem = TextStyle(role: .medium, sizePt: 13)
    public static let sectionHeader = TextStyle(role: .semibold, sizePt: 11, trackingPt: 0.35)
    public static let caption = TextStyle(role: .regular, sizePt: 11)
    public static let monoCaption = TextStyle(role: .mono, sizePt: 11)
}

/// Horizontal alignment for `RenderContext.drawLabel(_:in:...)`.
public enum LabelAlignment: Sendable, Equatable {
    case leading
    case center
    case trailing
}

@_spi(ZeroKitGPU) public struct GlyphInstanceGPU {
    public var rect: SIMD4<Float>       // x, y, w, h in px
    public var uvRect: SIMD4<Float>     // u0, v0, u1, v1
    public var color: SIMD4<Float>      // straight RGBA
    public var clipRect: SIMD4<Float>   // x, y, w, h in px
    public var flags: SIMD4<Float>      // x: isColorGlyph, y: isR8Mono, z: vibrancyMode
    public var xform: SIMD4<Float>      // pivotPx.xy, sinA, cosA (default 0,0,0,1)
    public var cardTransform0: SIMD4<Float> // cardCenterPx.xy, tiltXRad, tiltYRad
    public var cardTransform1: SIMD4<Float> // hoverScale, focalPx, 0, 0

    public init(
        rect: SIMD4<Float>,
        uvRect: SIMD4<Float>,
        color: SIMD4<Float>,
        clipRect: SIMD4<Float>,
        isColorGlyph: Float,
        isR8Mono: Float,
        vibrancyMode: Float = 0,
        glyphHint: Float = 0,
        xform: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1),
        cardTransform0: SIMD4<Float> = .zero,
        cardTransform1: SIMD4<Float> = .zero
    ) {
        self.rect = rect
        self.uvRect = uvRect
        self.color = color
        self.clipRect = clipRect
        self.flags = SIMD4<Float>(isColorGlyph, isR8Mono, vibrancyMode, glyphHint)
        self.xform = xform
        self.cardTransform0 = cardTransform0
        self.cardTransform1 = cardTransform1
    }
}

// MARK: - OKLab Perceptual Palette

public struct ColorPalette: Sendable, Equatable {
    public let isLight: Bool
    public let light: Float
    public let canvasBg: SIMD4<Float>
    public let surface: SIMD4<Float>
    public let surfaceElevated: SIMD4<Float>
    public let surfaceSubtle: SIMD4<Float>
    public let border: SIMD4<Float>
    public let borderStrong: SIMD4<Float>
    public let textPrimary: SIMD4<Float>
    public let textSecondary: SIMD4<Float>
    public let textMuted: SIMD4<Float>
    public var accent: SIMD4<Float>
    public var accentSoft: SIMD4<Float>
    public let good: SIMD4<Float>
    public let warn: SIMD4<Float>
    public let danger: SIMD4<Float>
    public let glassTint: SIMD4<Float>
    public let glassBorder: SIMD4<Float>

    public init(
        isLight: Bool,
        light: Float,
        canvasBg: SIMD4<Float>,
        surface: SIMD4<Float>,
        surfaceElevated: SIMD4<Float>,
        surfaceSubtle: SIMD4<Float>,
        border: SIMD4<Float>,
        borderStrong: SIMD4<Float>,
        textPrimary: SIMD4<Float>,
        textSecondary: SIMD4<Float>,
        textMuted: SIMD4<Float>,
        accent: SIMD4<Float>,
        accentSoft: SIMD4<Float>,
        good: SIMD4<Float>,
        warn: SIMD4<Float>,
        danger: SIMD4<Float>,
        glassTint: SIMD4<Float>,
        glassBorder: SIMD4<Float>
    ) {
        self.isLight = isLight
        self.light = light
        self.canvasBg = canvasBg
        self.surface = surface
        self.surfaceElevated = surfaceElevated
        self.surfaceSubtle = surfaceSubtle
        self.border = border
        self.borderStrong = borderStrong
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.textMuted = textMuted
        self.accent = accent
        self.accentSoft = accentSoft
        self.good = good
        self.warn = warn
        self.danger = danger
        self.glassTint = glassTint
        self.glassBorder = glassBorder
    }

    public static func resolved(
        isLight: Bool,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) -> ColorPalette {
        let borderBoost: Float = increaseContrast ? 2.1 : 1.0
        let mutedBoost: Float = increaseContrast ? 1.15 : 1.0
        if isLight {
            return ColorPalette(
                isLight: true,
                light: 1.0,
                canvasBg: SIMD4<Float>(0.961, 0.961, 0.969, 1.0),
                surface: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
                surfaceElevated: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
                surfaceSubtle: SIMD4<Float>(0.0, 0.0, 0.0, increaseContrast ? 0.09 : 0.05),
                border: SIMD4<Float>(0.0, 0.0, 0.0, min(0.55, 0.10 * borderBoost)),
                borderStrong: SIMD4<Float>(0.0, 0.0, 0.0, min(0.75, 0.16 * borderBoost)),
                textPrimary: SIMD4<Float>(0.0, 0.0, 0.0, increaseContrast ? 1.0 : 0.88),
                textSecondary: SIMD4<Float>(0.0, 0.0, 0.0, min(1.0, 0.56 * mutedBoost)),
                textMuted: SIMD4<Float>(0.0, 0.0, 0.0, min(1.0, 0.38 * mutedBoost)),
                accent: SIMD4<Float>(0.0, 0.478, 1.0, 1.0),
                accentSoft: SIMD4<Float>(0.0, 0.478, 1.0, increaseContrast ? 0.20 : 0.12),
                good: SIMD4<Float>(0.141, 0.541, 0.239, 1.0),
                warn: SIMD4<Float>(0.788, 0.416, 0.0, 1.0),
                danger: SIMD4<Float>(0.843, 0.0, 0.082, 1.0),
                glassTint: reduceTransparency ? SIMD4<Float>(0.98, 0.98, 0.985, 0.97) : SIMD4<Float>(1.0, 1.0, 1.0, 0.06),
                glassBorder: SIMD4<Float>(increaseContrast ? 0.15 : 1.0, increaseContrast ? 0.15 : 1.0, increaseContrast ? 0.16 : 1.0, 0.50)
            )
        } else {
            return ColorPalette(
                isLight: false,
                light: 0.0,
                canvasBg: SIMD4<Float>(0.118, 0.118, 0.122, 1.0),
                surface: SIMD4<Float>(0.149, 0.149, 0.157, 1.0),
                surfaceElevated: SIMD4<Float>(0.184, 0.184, 0.192, 1.0),
                surfaceSubtle: SIMD4<Float>(1.0, 1.0, 1.0, increaseContrast ? 0.11 : 0.06),
                border: SIMD4<Float>(1.0, 1.0, 1.0, min(0.50, 0.10 * borderBoost)),
                borderStrong: SIMD4<Float>(1.0, 1.0, 1.0, min(0.70, 0.16 * borderBoost)),
                textPrimary: SIMD4<Float>(1.0, 1.0, 1.0, increaseContrast ? 1.0 : 0.90),
                textSecondary: SIMD4<Float>(1.0, 1.0, 1.0, min(1.0, 0.62 * mutedBoost)),
                textMuted: SIMD4<Float>(1.0, 1.0, 1.0, min(1.0, 0.42 * mutedBoost)),
                accent: SIMD4<Float>(0.039, 0.518, 1.0, 1.0),
                accentSoft: SIMD4<Float>(0.039, 0.518, 1.0, increaseContrast ? 0.24 : 0.15),
                good: SIMD4<Float>(0.188, 0.820, 0.345, 1.0),
                warn: SIMD4<Float>(1.0, 0.624, 0.039, 1.0),
                danger: SIMD4<Float>(1.0, 0.271, 0.227, 1.0),
                glassTint: reduceTransparency ? SIMD4<Float>(0.15, 0.15, 0.16, 0.97) : SIMD4<Float>(0.14, 0.14, 0.15, 0.10),
                glassBorder: SIMD4<Float>(1.0, 1.0, 1.0, min(0.65, 0.18 * borderBoost))
            )
        }
    }

    /// Perceptual OKLab lightness shift (Björn Ottosson OKLab) for crisp hover/pressed states.
    public static func shiftOKLabLightness(_ rgba: SIMD4<Float>, deltaL: Float) -> SIMD4<Float> {
        func toLinear(_ c: Float) -> Float {
            c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
        }
        func toSRGB(_ c: Float) -> Float {
            let cl = max(0, min(1, c))
            return cl <= 0.0031308 ? cl * 12.92 : 1.055 * powf(cl, 1.0 / 2.4) - 0.055
        }
        let r = toLinear(rgba.x), g = toLinear(rgba.y), b = toLinear(rgba.z)
        let l = cbrtf(max(0, 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b))
        let m = cbrtf(max(0, 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b))
        let s = cbrtf(max(0, 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b))

        var L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bk = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        L = max(0.0, min(1.0, L + deltaL))

        let l2 = L + 0.3963377774 * a + 0.2158037573 * bk
        let m2 = L - 0.1055613458 * a - 0.0638541728 * bk
        let s2 = L - 0.0894841775 * a - 1.2914855480 * bk
        let l3 = l2 * l2 * l2, m3 = m2 * m2 * m2, s3 = s2 * s2 * s2
        let outR = toSRGB(+4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3)
        let outG = toSRGB(-1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3)
        let outB = toSRGB(-0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3)
        return SIMD4<Float>(outR, outG, outB, rgba.w)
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
    public let cardRange: Range<Int>
    public let glyphRanges: [Range<Int>]
    public let vibrantLighterRanges: [Range<Int>]
    public let vibrantDarkerRanges: [Range<Int>]

    public init(
        uiRange: Range<Int>,
        cardRange: Range<Int>,
        glyphRanges: [Range<Int>],
        vibrantLighterRanges: [Range<Int>],
        vibrantDarkerRanges: [Range<Int>]
    ) {
        self.uiRange = uiRange
        self.cardRange = cardRange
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

    /// Canonical exported macOS/VoiceOver accessibility role name (`NSAccessibility.Role.rawValue`).
    /// Single source of truth shared by `ZeroKitAccessibilityBridge` and `InspectorOverlay`.
    public var axRoleName: String {
        switch self {
        case .button: return "AXButton"
        case .toggle, .toggleChip: return "AXCheckBox"
        case .tab, .radioButton, .pageDot: return "AXRadioButton"
        case .disclosure: return "AXDisclosureTriangle"
        case .carousel: return "AXIncrementor"
        case .slider: return "AXSlider"
        case .popUpButton: return "AXPopUpButton"
        case .menu: return "AXMenu"
        case .menuItem: return "AXMenuItem"
        case .progressIndicator: return "AXProgressIndicator"
        case .link: return "AXLink"
        case .image: return "AXImage"
        case .table: return "AXTable"
        case .cell: return "AXCell"
        case .textField, .searchField: return "AXTextField"
        case .textArea: return "AXTextArea"
        case .card, .group: return "AXGroup"
        case .scrollArea: return "AXScrollArea"
        case .list: return "AXList"
        case .row: return "AXRow"
        case .heading: return "AXHeading"
        case .staticText: return "AXStaticText"
        }
    }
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
    public let carouselSectionID: String?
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
        carouselSectionID: String? = nil,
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
        self.carouselSectionID = carouselSectionID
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

@_spi(ZeroKitGPU) public struct CardDrawCommand {
    public let instance: CardInstanceGPU
    public let rgbaTexture: MTLTexture?
    public let videoYTexture: MTLTexture?
    public let videoCbCrTexture: MTLTexture?
    public let retainedRefs: [AnyObject]

    public init(
        instance: CardInstanceGPU,
        rgbaTexture: MTLTexture? = nil,
        videoYTexture: MTLTexture? = nil,
        videoCbCrTexture: MTLTexture? = nil,
        retainedRefs: [AnyObject] = []
    ) {
        self.instance = instance
        self.rgbaTexture = rgbaTexture
        self.videoYTexture = videoYTexture
        self.videoCbCrTexture = videoCbCrTexture
        self.retainedRefs = retainedRefs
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

// MARK: - Optional Host Style Transform Protocol

/// Optional host-provided style transform hook for custom theming, visual filters,
/// or app-specific shader uniforms. Defaults to `nil` (zero overhead, pure modern Liquid Glass).
@_spi(ZeroKitGPU) public protocol RenderStyleTransform: Sendable {
    /// Two custom floats forwarded into GPU frame uniforms (`UIFrameUniformsGPU.aux.x` / `.w`
    /// and `BackdropUniformsGPU.pad0` / `.pad1`). Defaults to `.zero`.
    var shaderAuxParams: SIMD2<Float> { get }

    /// When `true`, suppresses macOS 26/27 Liquid Glass `LiftLayer` press-inflation bubbles on controls
    /// (e.g. historical UI eras prior to macOS 26). Defaults to `false`.
    var disablesGlassLiftLens: Bool { get }

    func resolvePalette(
        isLight: Bool,
        reduceTransparency: Bool,
        increaseContrast: Bool
    ) -> ColorPalette

    func transformRadius(_ radiusPt: Float, rectPt: CGRect) -> Float

    func transformFill(_ color: SIMD4<Float>, isLightMode: Bool, rectPt: CGRect?) -> SIMD4<Float>

    func transformRectBorder(
        _ border: SIMD4<Float>,
        borderWidthPt: Float,
        fill: SIMD4<Float>,
        rectPt: CGRect
    ) -> (border: SIMD4<Float>, borderWidthPt: Float)

    func transformCardBorder(
        _ border: SIMD4<Float>,
        borderWidthPt: Float
    ) -> (border: SIMD4<Float>, borderWidthPt: Float)

    func transformShadow(
        radiusPt: Float,
        sigmaPt: Float,
        offsetYPt: Float,
        color: SIMD4<Float>,
        opacity: Float,
        rectPt: CGRect
    ) -> (radiusPt: Float, sigmaPt: Float, offsetXPt: Float, offsetYPt: Float, color: SIMD4<Float>, opacity: Float)

    func transformGlyph(
        color: SIMD4<Float>,
        vibrancy: GlyphVibrancy,
        isLightMode: Bool,
        sizePt: CGFloat
    ) -> (color: SIMD4<Float>, vibrancy: GlyphVibrancy, glyphHint: Float)

    func textSelectionStyle(
        palette: ColorPalette,
        isLightMode: Bool,
        isOverlay: Bool
    ) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool)
}

public extension RenderStyleTransform {
    var shaderAuxParams: SIMD2<Float> { .zero }
    var disablesGlassLiftLens: Bool { false }

    func resolvePalette(
        isLight: Bool,
        reduceTransparency: Bool,
        increaseContrast: Bool
    ) -> ColorPalette {
        ColorPalette.resolved(
            isLight: isLight,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
    }

    func transformRadius(_ radiusPt: Float, rectPt: CGRect) -> Float { radiusPt }

    func transformFill(_ color: SIMD4<Float>, isLightMode: Bool, rectPt: CGRect?) -> SIMD4<Float> { color }

    func transformRectBorder(
        _ border: SIMD4<Float>,
        borderWidthPt: Float,
        fill: SIMD4<Float>,
        rectPt: CGRect
    ) -> (border: SIMD4<Float>, borderWidthPt: Float) {
        (border, borderWidthPt)
    }

    func transformCardBorder(
        _ border: SIMD4<Float>,
        borderWidthPt: Float
    ) -> (border: SIMD4<Float>, borderWidthPt: Float) {
        (border, borderWidthPt)
    }

    func transformShadow(
        radiusPt: Float,
        sigmaPt: Float,
        offsetYPt: Float,
        color: SIMD4<Float>,
        opacity: Float,
        rectPt: CGRect
    ) -> (radiusPt: Float, sigmaPt: Float, offsetXPt: Float, offsetYPt: Float, color: SIMD4<Float>, opacity: Float) {
        (radiusPt, sigmaPt, 0, offsetYPt, color, opacity)
    }

    func transformGlyph(
        color: SIMD4<Float>,
        vibrancy: GlyphVibrancy,
        isLightMode: Bool,
        sizePt: CGFloat
    ) -> (color: SIMD4<Float>, vibrancy: GlyphVibrancy, glyphHint: Float) {
        (color, vibrancy, -Float(sizePt))
    }

    func textSelectionStyle(
        palette: ColorPalette,
        isLightMode: Bool,
        isOverlay: Bool
    ) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool) {
        (SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, isLightMode ? 0.24 : 0.34), 3.0, false)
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
    /// `true` when an active `RenderStyleTransform` (e.g. historical era morph) was active during scene construction.
    public let hasStyleTransform: Bool
    public let styleAuxParams: SIMD2<Float>
    public var allowFastSolidUIPath: Bool
    public let backdropConfig: BackdropConfig
    @_spi(ZeroKitGPU) public let backdrop: BackdropUniformsGPU
    public let aurora: AuroraBackgroundState
    public let clearColor: SIMD4<Float>
    @_spi(ZeroKitGPU) public private(set) var layerUI: [[UIInstanceGPU]]
    @_spi(ZeroKitGPU) public private(set) var layerUIVibrancy: [[GlyphVibrancy]]
    @_spi(ZeroKitGPU) public private(set) var layerCards: [[CardDrawCommand]]
    @_spi(ZeroKitGPU) public private(set) var layerGlyphs: [[[GlyphInstanceGPU]]]
    @_spi(ZeroKitGPU) public private(set) var layerVibrantLighterGlyphs: [[[GlyphInstanceGPU]]]
    @_spi(ZeroKitGPU) public private(set) var layerVibrantDarkerGlyphs: [[[GlyphInstanceGPU]]]
    @_spi(ZeroKitGPU) public private(set) var layerOrderedGroups: [[OrderedDrawGroupSlice]]
    public let cachedTotalUIInstances: Int
    public let cachedTotalCards: Int
    public let cachedTotalGlyphQuads: Int
    public let glassBandsPx: [SIMD4<Float>]
    public let cutouts: [BehindWindowCutout]
    public let scrollEdgePocket: ScrollEdgePocketConfig?
    public let scrollEdgePockets: [ScrollEdgePocketConfig]
    @_spi(ZeroKitGPU) public let liftLenses: [LiftLensRecord]
    @_spi(ZeroKitGPU) public let stage3D: StagePerspective3D
    @_spi(ZeroKitGPU) public let liquidField: LiquidFieldUniformsGPU
    @_spi(ZeroKitGPU) public let liquidFields: [LiquidFieldUniformsGPU]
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
    public var needsOffscreenSceneTexture: Bool { needsBlurPyramid || requiresOffscreenSceneTexture || hasSelfRefractingLiftLens }
    /// `true` while per-layer GPU geometry arrays are intact (becomes `false` after `releaseGeometryStorage()`).
    public var hasRetainedGeometry: Bool {
        let n = RenderLayer.allCases.count
        return layerUI.count == n &&
            layerUIVibrancy.count == n &&
            layerCards.count == n &&
            layerGlyphs.count == n &&
            layerVibrantLighterGlyphs.count == n &&
            layerVibrantDarkerGlyphs.count == n &&
            layerOrderedGroups.count == n
    }

    public var totalUIInstances: Int { cachedTotalUIInstances }
    public var totalCards: Int { cachedTotalCards }
    public var totalGlyphQuads: Int { cachedTotalGlyphQuads }

    /// Releases transient GPU instance arrays once `Compositor.encode` has copied them to Metal ring
    /// buffers, keeping `RenderContext`'s backing arrays uniquely referenced (refcount == 1) so the
    /// next frame's `beginFrame()` avoids 120 Hz Swift copy-on-write reallocations (~1.3 MB/frame).
    public mutating func releaseGeometryStorage() {
        layerUI = []
        layerUIVibrancy = []
        layerCards = []
        layerGlyphs = []
        layerVibrantLighterGlyphs = []
        layerVibrantDarkerGlyphs = []
        layerOrderedGroups = []
        externalGlassBackdropTexture = nil
        userPayload = nil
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

    /// Typed machine-readable refusal codes for automated inspection and testing.
    public enum AgentRefusalCode: String, Codable, Equatable, Hashable, Sendable {
        case elementNotFound
        case ambiguousElement
        case targetCovered
        case elementNotHittable
        case targetDisabled
        case invalidArguments
        case noActiveTextEditor
        case keyNotHandled
        case unsupportedOp
    }

    /// Result of resolving a semantic target identifier (`id` or `actionID`) within a set of hit regions.
    public enum TargetResolution: Sendable {
        case resolved(HitRegion, index: Int)
        case notFound
        case ambiguous(matchCount: Int, matchedIDs: [String])
    }

    /// Resolves `targetID` deterministically: prefers exact `id` match; falls back to `actionID` only
    /// when no `id` matches. Refuses ambiguous duplicates instead of silently picking `.first` or `.last`.
    public static func resolveTarget(in regions: [HitRegion], id targetID: String) -> TargetResolution {
        var exactIndices: [Int] = []
        for (i, r) in regions.enumerated() where r.id == targetID {
            exactIndices.append(i)
        }
        if exactIndices.count == 1 {
            let idx = exactIndices[0]
            return .resolved(regions[idx], index: idx)
        }
        if exactIndices.count > 1 {
            return .ambiguous(matchCount: exactIndices.count, matchedIDs: exactIndices.map { regions[$0].id })
        }
        var actionIndices: [Int] = []
        for (i, r) in regions.enumerated() where r.actionID == targetID {
            actionIndices.append(i)
        }
        if actionIndices.count == 1 {
            let idx = actionIndices[0]
            return .resolved(regions[idx], index: idx)
        }
        if actionIndices.count > 1 {
            return .ambiguous(matchCount: actionIndices.count, matchedIDs: actionIndices.map { regions[$0].id })
        }
        return .notFound
    }

    /// Structured Agent Ghost-Click diagnostic explaining why a click at `pointPt` succeeded or
    /// was intercepted by another region (higher z-order, disabled, or clipped).
    public struct GhostClickDiagnostic: Codable, Sendable {
        public let target: String
        public let pointPt: [Double]
        public let visible: Bool
        public let enabled: Bool
        public let reachable: Bool
        public let actualWinner: String?
        public let interceptedBy: String?
        public let reason: String
        public let candidateCount: Int

        /// Stable machine-readable refusal code (`nil` when `reachable == true`).
        public var refusalCode: AgentRefusalCode? {
            guard !reachable else { return nil }
            switch reason {
            case "targetNotInScene":
                return .elementNotFound
            case "ambiguousElement":
                return .ambiguousElement
            case "targetDisabled":
                return .targetDisabled
            case "higherZOrder":
                return .targetCovered
            case "targetNotInteractive", "pointOutsideTargetBounds", "clippedByAncestor", "clippedOutOfViewport":
                return .elementNotHittable
            default:
                return .elementNotHittable
            }
        }

        public init(
            target: String,
            pointPt: [Double],
            visible: Bool,
            enabled: Bool,
            reachable: Bool,
            actualWinner: String?,
            interceptedBy: String?,
            reason: String,
            candidateCount: Int
        ) {
            self.target = target
            self.pointPt = pointPt
            self.visible = visible
            self.enabled = enabled
            self.reachable = reachable
            self.actualWinner = actualWinner
            self.interceptedBy = interceptedBy
            self.reason = reason
            self.candidateCount = candidateCount
        }
    }

    /// Computes a clickable point in canvas points inside the exact convex polygon intersection of
    /// `region` (including `localClipRectPt`, `bodyScale`, and `bodyAngleRad`) with `viewportPt` and
    /// `region.clipRectPt`. Returns `nil` when the visible clipped intersection has negligible area.
    public static func visibleClickPoint(for region: HitRegion, in viewportPt: CGSize) -> CGPoint? {
        guard region.bodyScale > 0.001 else { return nil }
        let effectiveLocalRect: CGRect
        if let lc = region.localClipRectPt {
            let inter = region.rectPt.intersection(lc)
            if inter.isNull || inter.width <= 1e-4 || inter.height <= 1e-4 { return nil }
            effectiveLocalRect = inter
        } else {
            guard region.rectPt.width > 1e-4, region.rectPt.height > 1e-4 else { return nil }
            effectiveLocalRect = region.rectPt
        }

        var clipBounds = CGRect(origin: .zero, size: viewportPt)
        if let clip = region.clipRectPt {
            clipBounds = clipBounds.intersection(clip)
        }
        guard !clipBounds.isNull, clipBounds.width > 0.5, clipBounds.height > 0.5 else { return nil }

        let mSin = sinf(region.bodyAngleRad) * region.bodyScale
        let mCos = cosf(region.bodyAngleRad) * region.bodyScale
        if abs(mSin) <= 1e-5 && abs(mCos - 1.0) <= 1e-5 {
            let visible = effectiveLocalRect.intersection(clipBounds)
            guard !visible.isNull, visible.width > 0.5, visible.height > 0.5 else { return nil }
            return CGPoint(x: visible.midX, y: visible.midY)
        }

        // Transform the 4 local corners into screen space and clip against `clipBounds` via Sutherland-Hodgman.
        let c = CGFloat(mCos)
        let s = CGFloat(mSin)
        let pivot = region.bodyPivotPt
        @inline(__always)
        func toScreen(_ p: CGPoint) -> CGPoint {
            let dx = p.x - pivot.x
            let dy = p.y - pivot.y
            return CGPoint(x: pivot.x + dx * c - dy * s, y: pivot.y + dx * s + dy * c)
        }
        var poly: [CGPoint] = [
            toScreen(CGPoint(x: effectiveLocalRect.minX, y: effectiveLocalRect.minY)),
            toScreen(CGPoint(x: effectiveLocalRect.maxX, y: effectiveLocalRect.minY)),
            toScreen(CGPoint(x: effectiveLocalRect.maxX, y: effectiveLocalRect.maxY)),
            toScreen(CGPoint(x: effectiveLocalRect.minX, y: effectiveLocalRect.maxY))
        ]

        func clipAgainstEdge(
            _ input: [CGPoint],
            inside: (CGPoint) -> Bool,
            intersect: (CGPoint, CGPoint) -> CGPoint
        ) -> [CGPoint] {
            guard !input.isEmpty else { return [] }
            var output: [CGPoint] = []
            output.reserveCapacity(input.count + 2)
            var prev = input[input.count - 1]
            var prevIn = inside(prev)
            for curr in input {
                let currIn = inside(curr)
                if currIn {
                    if !prevIn { output.append(intersect(prev, curr)) }
                    output.append(curr)
                } else if prevIn {
                    output.append(intersect(prev, curr))
                }
                prev = curr
                prevIn = currIn
            }
            return output
        }

        let minX = clipBounds.minX, maxX = clipBounds.maxX
        let minY = clipBounds.minY, maxY = clipBounds.maxY
        poly = clipAgainstEdge(poly, inside: { $0.x >= minX }) { a, b in
            let t = (minX - a.x) / (b.x - a.x)
            return CGPoint(x: minX, y: a.y + (b.y - a.y) * t)
        }
        poly = clipAgainstEdge(poly, inside: { $0.x <= maxX }) { a, b in
            let t = (maxX - a.x) / (b.x - a.x)
            return CGPoint(x: maxX, y: a.y + (b.y - a.y) * t)
        }
        poly = clipAgainstEdge(poly, inside: { $0.y >= minY }) { a, b in
            let t = (minY - a.y) / (b.y - a.y)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: minY)
        }
        poly = clipAgainstEdge(poly, inside: { $0.y <= maxY }) { a, b in
            let t = (maxY - a.y) / (b.y - a.y)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: maxY)
        }

        guard poly.count >= 3 else { return nil }
        var twiceArea: CGFloat = 0
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for i in 0..<poly.count {
            let p0 = poly[i]
            let p1 = poly[(i + 1) % poly.count]
            twiceArea += (p0.x * p1.y - p1.x * p0.y)
            sumX += p0.x
            sumY += p0.y
        }
        guard abs(twiceArea) * 0.5 > 0.25 else { return nil }

        let center = region.screenCenterPt
        if clipBounds.contains(center) && region.containsScreenPoint(center) {
            return center
        }
        let interior = CGPoint(x: sumX / CGFloat(poly.count), y: sumY / CGFloat(poly.count))
        return (clipBounds.contains(interior) && region.containsScreenPoint(interior)) ? interior : nil
    }

    public static func diagnoseClick(in regions: [HitRegion], at pointPt: CGPoint, intendedTargetID: String) -> GhostClickDiagnostic {
        switch resolveTarget(in: regions, id: intendedTargetID) {
        case .resolved(let r, let idx):
            return diagnoseClick(in: regions, at: pointPt, intendedTargetIndex: idx, intendedTargetLabel: r.id)
        case .ambiguous(let count, _):
            return GhostClickDiagnostic(
                target: intendedTargetID,
                pointPt: [(Double(pointPt.x) * 10).rounded() / 10, (Double(pointPt.y) * 10).rounded() / 10],
                visible: true,
                enabled: true,
                reachable: false,
                actualWinner: nil,
                interceptedBy: nil,
                reason: "ambiguousElement",
                candidateCount: count
            )
        case .notFound:
            return diagnoseClick(in: regions, at: pointPt, intendedTargetIndex: nil, intendedTargetLabel: intendedTargetID)
        }
    }

    /// Diagnoses a click against a specific resolved region index in `regions`, preserving exact identity
    /// even when multiple regions share fields.
    public static func diagnoseClick(
        in regions: [HitRegion],
        at pointPt: CGPoint,
        intendedTargetIndex: Int
    ) -> GhostClickDiagnostic {
        guard regions.indices.contains(intendedTargetIndex) else {
            return diagnoseClick(in: regions, at: pointPt, intendedTargetIndex: nil, intendedTargetLabel: "outOfBounds")
        }
        return diagnoseClick(
            in: regions,
            at: pointPt,
            intendedTargetIndex: intendedTargetIndex,
            intendedTargetLabel: regions[intendedTargetIndex].id
        )
    }

    private static func diagnoseClick(
        in regions: [HitRegion],
        at pointPt: CGPoint,
        intendedTargetIndex: Int?,
        intendedTargetLabel: String
    ) -> GhostClickDiagnostic {
        let targetRegion = intendedTargetIndex.map { regions[$0] }
        let visible = targetRegion != nil
        let enabled = targetRegion?.isEnabled ?? false

        var candidates: [HitRegion] = []
        var winnerIndex: Int?
        for (idx, r) in regions.enumerated() {
            if let clip = r.clipRectPt, !clip.contains(pointPt) { continue }
            if r.containsScreenPoint(pointPt) {
                candidates.append(r)
                if r.isEnabled && r.isInteractive && (winnerIndex == nil || r.zOrder >= regions[winnerIndex!].zOrder) {
                    winnerIndex = idx
                }
            }
        }
        let winner = winnerIndex.map { regions[$0] }

        let reachable: Bool
        let interceptedBy: String?
        let reason: String
        if !visible {
            reachable = false
            interceptedBy = winner?.id
            reason = "targetNotInScene"
        } else if !enabled {
            reachable = false
            interceptedBy = winner?.id
            reason = "targetDisabled"
        } else if let tr = targetRegion, !tr.isInteractive {
            reachable = false
            interceptedBy = winner?.id
            reason = "targetNotInteractive"
        } else if let tr = targetRegion, !tr.containsScreenPoint(pointPt) {
            reachable = false
            interceptedBy = winner?.id
            reason = "pointOutsideTargetBounds"
        } else if let tr = targetRegion, let clip = tr.clipRectPt, !clip.contains(pointPt) {
            reachable = false
            interceptedBy = winner?.id
            reason = "clippedByAncestor"
        } else if winnerIndex == intendedTargetIndex {
            reachable = true
            interceptedBy = nil
            reason = "ok"
        } else {
            reachable = false
            interceptedBy = winner?.id
            reason = "higherZOrder"
        }

        return GhostClickDiagnostic(
            target: intendedTargetLabel,
            pointPt: [(Double(pointPt.x) * 10).rounded() / 10, (Double(pointPt.y) * 10).rounded() / 10],
            visible: visible,
            enabled: enabled,
            reachable: reachable,
            actualWinner: winner?.id,
            interceptedBy: interceptedBy,
            reason: reason,
            candidateCount: candidates.count
        )
    }

    public func diagnoseClick(at pointPt: CGPoint, intendedTargetID: String) -> GhostClickDiagnostic {
        Self.diagnoseClick(in: hitRegions, at: pointPt, intendedTargetID: intendedTargetID)
    }

    /// Deterministic JSON snapshot of the entire rendered scene for headless coding-agent verification.
    public func dumpSceneJSON(sensitivityRegistry: ZeroKitSensitivityRegistry? = nil) -> String {
        struct RectDTO: Encodable {
            let x: Double, y: Double, w: Double, h: Double
            init(_ r: CGRect) {
                x = (Double(r.origin.x) * 10).rounded() / 10
                y = (Double(r.origin.y) * 10).rounded() / 10
                w = (Double(r.size.width) * 10).rounded() / 10
                h = (Double(r.size.height) * 10).rounded() / 10
            }
        }
        struct HitDTO: Encodable {
            let id: String
            let role: String
            let label: String
            let value: String?
            let groupID: String?
            let selected: Bool
            let enabled: Bool
            let zOrder: Int
            let rect: RectDTO
        }
        struct SceneDTO: Encodable {
            let viewportPt: [Double]
            let scale: Float
            let isLightMode: Bool
            let needsBlurPyramid: Bool
            let glassBandCount: Int
            let totalUIInstances: Int
            let totalCards: Int
            let totalGlyphQuads: Int
            let hitRegionCount: Int
            let namedRects: [String: RectDTO]
            let accessibilityNodes: [HitDTO]
        }

        var registry = sensitivityRegistry ?? ZeroKitSensitivityRegistry()
        registry.record(scene: self)
        let named = Dictionary(uniqueKeysWithValues: namedRectsPt.map { ($0.key, RectDTO($0.value)) })
        let axNodes = hitRegions.map { region -> HitDTO in
            let isSens = registry.isRecordedRegionSensitive(region)
            let safeLabel = isSens ? "[REDACTED]" : region.label
            let safeValue: String? = if isSens {
                region.value.map { $0.isEmpty ? "" : String(repeating: "•", count: $0.count) }
            } else {
                region.value
            }
            return HitDTO(
                id: region.id,
                role: region.role.rawValue,
                label: safeLabel,
                value: safeValue,
                groupID: region.groupID,
                selected: region.isSelected,
                enabled: region.isEnabled,
                zOrder: region.zOrder,
                rect: RectDTO(region.rectPt)
            )
        }
        let dto = SceneDTO(
            viewportPt: [Double(viewportPt.width), Double(viewportPt.height)],
            scale: scale,
            isLightMode: isLightMode,
            needsBlurPyramid: needsBlurPyramid,
            glassBandCount: glassBandsPx.count,
            totalUIInstances: totalUIInstances,
            totalCards: totalCards,
            totalGlyphQuads: totalGlyphQuads,
            hitRegionCount: hitRegions.count,
            namedRects: named,
            accessibilityNodes: axNodes
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(dto), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

