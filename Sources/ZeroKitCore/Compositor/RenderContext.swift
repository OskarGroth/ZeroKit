import CoreGraphics
import Foundation
import Metal
import simd

// MARK: - GPU Structs (16-byte aligned, matched 1:1 with ZeroKitShaders.swift)

public struct BlurUniformsGPU {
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
public struct AuroraUniformsGPU {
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

public struct BlitUniformsGPU {
    public var uvScale: SIMD2<Float>
    public var pad: SIMD2<Float> = .zero

    public init(uvScale: SIMD2<Float>) {
        self.uvScale = uvScale
    }
}

public struct UIFrameUniformsGPU {
    public var resolution: SIMD2<Float>
    public var uvScale: SIMD2<Float>
    public var aux: SIMD4<Float> = .zero
    public var stage3D0: SIMD4<Float> = .zero // (centerPx.x, centerPx.y, perspDistPx, scaleFactor)
    public var stage3D1: SIMD4<Float> = .zero // (pitchRad, yawRad, foldRad, amount)
    public var stage3D2: SIMD4<Float> = .zero // (extrudeLiftPx, sliceMode, auxX, auxY)

    public init(
        resolution: SIMD2<Float>,
        uvScale: SIMD2<Float>,
        aux: SIMD4<Float> = .zero,
        stage3D0: SIMD4<Float> = .zero,
        stage3D1: SIMD4<Float> = .zero,
        stage3D2: SIMD4<Float> = .zero
    ) {
        self.resolution = resolution
        self.uvScale = uvScale
        self.aux = aux
        self.stage3D0 = stage3D0
        self.stage3D1 = stage3D1
        self.stage3D2 = stage3D2
    }
}

/// N-Body Liquid-Crystal SDF field uniforms (up to 10 capsules/orbs + 3 capillary ripple impulses, 400 bytes).
public struct LiquidFieldUniformsGPU: Sendable {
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
public struct StagePerspective3D: Equatable, Sendable {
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

public struct CutoutUniformsGPU {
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

public struct ScrollEdgePocketUniformsGPU {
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
        tintColor: SIMD4<Float>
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
    }
}

/// Configuration for macOS 26/27 `NSScrollPocket`-style soft top scroll-edge blur rendered in Metal.
public struct ScrollEdgePocketConfig: Sendable {
    public let barHeightPt: Float
    public let pocketExtentPt: Float
    public let leadingInsetPt: Float
    public let trailingInsetPt: Float
    public let intensity: Float
    public let maskSigmaPt: Float
    public let horizontalFeatherPt: Float
    public let tintColor: SIMD4<Float>
    public let isLightModeOverride: Bool?

    public init(
        barHeightPt: Float = 62,
        pocketExtentPt: Float = 116,
        leadingInsetPt: Float = 0,
        trailingInsetPt: Float = 0,
        intensity: Float = 1.0,
        maskSigmaPt: Float = 20.0,
        horizontalFeatherPt: Float = 16.0,
        tintColor: SIMD4<Float>,
        isLightModeOverride: Bool? = nil
    ) {
        self.barHeightPt = barHeightPt
        self.pocketExtentPt = pocketExtentPt
        self.leadingInsetPt = leadingInsetPt
        self.trailingInsetPt = trailingInsetPt
        self.intensity = max(0, min(1, intensity))
        self.maskSigmaPt = maskSigmaPt
        self.horizontalFeatherPt = max(0, horizontalFeatherPt)
        self.tintColor = tintColor
        self.isLightModeOverride = isLightModeOverride
    }
}

public enum BackdropStyle: Float, CaseIterable, Sendable {
    case solid = 0
    case contours = 1
    case aurora = 2
    case vividPrism = 3
}

public struct BackdropUniformsGPU {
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

public struct CardInstanceGPU {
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
        xform: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 1)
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
    }
}

public struct UIInstanceGPU {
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
/// - `.plusLighter`: Dark Aqua Liquid Glass vibrancy (`clamp(dst + rgb * cov, 0, 1)`).
///   Apple's live runtime uses `rgb = +0.95` for primary labels/symbols and `+0.30` for `.secondary` labels.
/// - `.plusDarker`: Light Aqua Liquid Glass vibrancy (`clamp(dst - rgb * cov, 0, 1)`).
///   Apple's live runtime uses `rgb = 1.00` (`-1.00`) for primary labels/symbols and `0.40` (`-0.40`) for `.secondary` labels.
public enum GlyphVibrancy: UInt8, Sendable {
    case none = 0
    case plusLighter = 1
    case plusDarker = 2

    public static func glassPrimary(isLightMode: Bool) -> (color: SIMD4<Float>, vibrancy: GlyphVibrancy) {
        if isLightMode {
            return (SIMD4<Float>(1.0, 1.0, 1.0, 1.0), .plusDarker)
        } else {
            return (SIMD4<Float>(0.95, 0.95, 0.95, 1.0), .plusLighter)
        }
    }

    public static func glassSecondary(isLightMode: Bool) -> (color: SIMD4<Float>, vibrancy: GlyphVibrancy) {
        if isLightMode {
            return (SIMD4<Float>(0.40, 0.40, 0.40, 1.0), .plusDarker)
        } else {
            return (SIMD4<Float>(0.30, 0.30, 0.30, 1.0), .plusLighter)
        }
    }
}

public struct GlyphInstanceGPU {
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

public struct ZeroKitPalette: Sendable, Equatable {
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
    ) -> ZeroKitPalette {
        let borderBoost: Float = increaseContrast ? 2.1 : 1.0
        let mutedBoost: Float = increaseContrast ? 1.15 : 1.0
        if isLight {
            return ZeroKitPalette(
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
            return ZeroKitPalette(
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
/// layers 3..10 render after Pass 1 blur so Liquid Glass refracts everything beneath it.
public enum RenderLayer: Int, CaseIterable, Sendable {
    case baseChrome = 0
    case cards = 1
    case cardOverlays = 2
    case glassChrome = 3
    case promotedCard = 4
    case overlay = 5
    case pageTransition = 6
    case menuOverlay = 7
    case shellGlassChrome = 8
    case shellOverlay = 9
    case shellMenuOverlay = 10
}

/// Atomic draw slice within a single `RenderLayer`, emitted by `RenderContext.withOrderedGroup`.
/// Within each slice, `Compositor` draws `UI → Cards → Glyphs` strictly in order before advancing
/// to the next slice, preventing overlapping transitioning cards from bleeding glyphs across surfaces.
public struct OrderedDrawGroupSlice: Sendable {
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

public enum AXRole: String, Codable, Sendable {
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
    public let carouselSectionID: String?
    public let roleDescription: String?
    public let bodyPivotPt: CGPoint
    public let bodyAngleRad: Float
    public let bodyScale: Float
    /// Optional local-space (pre-rigid-body-transform) clip rect preserved through rotation.
    public let localClipRectPt: CGRect?
    /// Optional corner radius override for `RenderContext.drawsDefaultFocusRing` (`nil` = auto).
    public let focusRingCornerRadiusPt: Float?
    /// When `true`, skips `RenderContext.drawsDefaultFocusRing` even if `isFocused == true` (for controls drawing a custom ring).
    public let suppressDefaultFocusRing: Bool
    /// Optional explicit layer for `RenderContext.drawsDefaultFocusRing` (automatically captured for sub-canvases at registration).
    public let focusRingLayer: RenderLayer?

    public var clipPt: CGRect? { clipRectPt }
    public var parentGroupID: String? { groupID }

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
        focusRingLayer: RenderLayer? = nil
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
        self.bodyScale = bodyScale.isFinite ? max(0, bodyScale) : 1.0
        self.localClipRectPt = localClipRectPt
        self.focusRingCornerRadiusPt = focusRingCornerRadiusPt
        self.suppressDefaultFocusRing = suppressDefaultFocusRing
        self.focusRingLayer = focusRingLayer
    }

    /// Exact point hit-test accounting for optional 2D rigid-body rotation + uniform scale (`bodyAngleRad`, `bodyScale` around `bodyPivotPt`) and local rotated clipping.
    public func containsScreenPoint(_ pointPt: CGPoint) -> Bool {
        guard bodyScale > 0.001 else { return false }
        let hasAngle = abs(bodyAngleRad) > 1e-5
        let hasScale = abs(bodyScale - 1.0) > 1e-4
        if !hasAngle && !hasScale {
            if let lc = localClipRectPt, !lc.contains(pointPt) { return false }
            return rectPt.contains(pointPt)
        }
        let invScale: Float = 1.0 / bodyScale
        let dx = Float(pointPt.x - bodyPivotPt.x) * invScale
        let dy = Float(pointPt.y - bodyPivotPt.y) * invScale
        let c = hasAngle ? cosf(-bodyAngleRad) : 1.0
        let s = hasAngle ? sinf(-bodyAngleRad) : 0.0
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
        let hasAngle = abs(bodyAngleRad) > 1e-5
        let hasScale = abs(bodyScale - 1.0) > 1e-4
        if !hasAngle && !hasScale { return mid }
        let dx = Float(mid.x - bodyPivotPt.x) * bodyScale
        let dy = Float(mid.y - bodyPivotPt.y) * bodyScale
        let c = hasAngle ? cosf(bodyAngleRad) : 1.0
        let s = hasAngle ? sinf(bodyAngleRad) : 0.0
        return CGPoint(
            x: bodyPivotPt.x + CGFloat(dx * c - dy * s),
            y: bodyPivotPt.y + CGFloat(dx * s + dy * c)
        )
    }

    /// Screen-space axis-aligned bounding box of this hit region after any 2D rigid-body rotation & uniform scale (used by VoiceOver/AX frames).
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
        let hasAngle = abs(bodyAngleRad) > 1e-5
        let hasScale = abs(bodyScale - 1.0) > 1e-4
        if !hasAngle && !hasScale { return effectiveLocalRect }
        let sc = CGFloat(bodyScale)
        let c = (hasAngle ? CGFloat(cosf(bodyAngleRad)) : 1.0) * sc
        let s = (hasAngle ? CGFloat(sinf(bodyAngleRad)) : 0.0) * sc
        let corners = [
            CGPoint(x: effectiveLocalRect.minX, y: effectiveLocalRect.minY),
            CGPoint(x: effectiveLocalRect.maxX, y: effectiveLocalRect.minY),
            CGPoint(x: effectiveLocalRect.maxX, y: effectiveLocalRect.maxY),
            CGPoint(x: effectiveLocalRect.minX, y: effectiveLocalRect.maxY)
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
}

public struct ScrollZone: Sendable {
    public let id: String
    public let rectPt: CGRect
    public let isHorizontal: Bool
    public let isHeroCarousel: Bool

    public init(id: String, rectPt: CGRect, isHorizontal: Bool, isHeroCarousel: Bool = false) {
        self.id = id
        self.rectPt = rectPt
        self.isHorizontal = isHorizontal
        self.isHeroCarousel = isHeroCarousel
    }
}

public struct CardDrawCommand {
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
public protocol RenderStyleTransform: Sendable {
    /// Two custom floats forwarded into GPU frame uniforms (`UIFrameUniformsGPU.aux.x` / `.w`
    /// and `BackdropUniformsGPU.pad0` / `.pad1`). Defaults to `.zero`.
    var shaderAuxParams: SIMD2<Float> { get }

    func resolvePalette(
        isLight: Bool,
        reduceTransparency: Bool,
        increaseContrast: Bool
    ) -> ZeroKitPalette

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
        palette: ZeroKitPalette,
        isLightMode: Bool,
        isOverlay: Bool
    ) -> (fill: SIMD4<Float>, radiusPt: Float, invertSelectedText: Bool)
}

public extension RenderStyleTransform {
    var shaderAuxParams: SIMD2<Float> { .zero }

    func resolvePalette(
        isLight: Bool,
        reduceTransparency: Bool,
        increaseContrast: Bool
    ) -> ZeroKitPalette {
        ZeroKitPalette.resolved(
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
        palette: ZeroKitPalette,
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
    public let isLightMode: Bool
    public let styleAuxParams: SIMD2<Float>
    public let backdrop: BackdropUniformsGPU
    public let aurora: AuroraBackgroundState
    public let clearColor: SIMD4<Float>
    public private(set) var layerUI: [[UIInstanceGPU]]
    public private(set) var layerUIVibrancy: [[GlyphVibrancy]]
    public private(set) var layerCards: [[CardDrawCommand]]
    public private(set) var layerGlyphs: [[[GlyphInstanceGPU]]]
    public private(set) var layerVibrantLighterGlyphs: [[[GlyphInstanceGPU]]]
    public private(set) var layerVibrantDarkerGlyphs: [[[GlyphInstanceGPU]]]
    public private(set) var layerOrderedGroups: [[OrderedDrawGroupSlice]]
    public let cachedTotalUIInstances: Int
    public let cachedTotalCards: Int
    public let cachedTotalGlyphQuads: Int
    public let glassBandsPx: [SIMD4<Float>]
    public let cutouts: [BehindWindowCutout]
    public let scrollEdgePocket: ScrollEdgePocketConfig?
    public let stage3D: StagePerspective3D
    public let liquidField: LiquidFieldUniformsGPU
    public let liquidFields: [LiquidFieldUniformsGPU]
    public let hitRegions: [HitRegion]
    public let axContainers: [AXContainer]
    public let scrollZones: [ScrollZone]
    public let scrollbars: [String: ScrollbarGeometry]
    public let namedRectsPt: [String: CGRect]
    public let isAnimating: Bool
    public let compositePromotedCardIntoBlurPyramid: Bool
    public let hasInFlightTextureLoads: Bool
    public let skipDefaultBackdrop: Bool
    public let externalGlassBackdropTexture: MTLTexture?
    public let externalGlassBackdropSizePx: SIMD2<Float>
    public let externalGlassBackdropOffsetPx: SIMD2<Float>
    public let externalGlassBackdropOpaqueFallbackRGB: SIMD4<Float>
    public let requiresOffscreenSceneTexture: Bool
    public let atlasGeneration: UInt64
    public let userPayload: AnyObject?
    public let retainedFrameRefs: [AnyObject]

    public var needsBlurPyramid: Bool { !glassBandsPx.isEmpty }
    public var needsOffscreenSceneTexture: Bool { needsBlurPyramid || requiresOffscreenSceneTexture }
    public var hasActiveAnimations: Bool { isAnimating }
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

    public static func diagnoseClick(in regions: [HitRegion], at pointPt: CGPoint, intendedTargetID: String) -> GhostClickDiagnostic {
        let targetRegion = regions.first { $0.id == intendedTargetID }
        let visible = targetRegion != nil
        let enabled = targetRegion?.isEnabled ?? false

        var candidates: [HitRegion] = []
        var winner: HitRegion?
        for r in regions {
            if let clip = r.clipRectPt, !clip.contains(pointPt) { continue }
            if r.containsScreenPoint(pointPt) {
                candidates.append(r)
                if r.isEnabled && (winner == nil || r.zOrder >= winner!.zOrder) {
                    winner = r
                }
            }
        }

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
        } else if let tr = targetRegion, !tr.containsScreenPoint(pointPt) {
            reachable = false
            interceptedBy = winner?.id
            reason = "pointOutsideTargetBounds"
        } else if let tr = targetRegion, let clip = tr.clipRectPt, !clip.contains(pointPt) {
            reachable = false
            interceptedBy = winner?.id
            reason = "clippedByAncestor"
        } else if winner?.id == intendedTargetID {
            reachable = true
            interceptedBy = nil
            reason = "ok"
        } else {
            reachable = false
            interceptedBy = winner?.id
            reason = "higherZOrder"
        }

        return GhostClickDiagnostic(
            target: intendedTargetID,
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
    public func dumpSceneJSON() -> String {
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

        let named = Dictionary(uniqueKeysWithValues: namedRectsPt.map { ($0.key, RectDTO($0.value)) })
        let axNodes = hitRegions.map {
            HitDTO(
                id: $0.id,
                role: $0.role.rawValue,
                label: $0.label,
                value: $0.value,
                groupID: $0.groupID,
                selected: $0.isSelected,
                enabled: $0.isEnabled,
                zOrder: $0.zOrder,
                rect: RectDTO($0.rectPt)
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

// MARK: - Immediate-Mode Per-Frame RenderContext

public final class RenderContext {
    public let atlas: GlyphAtlas
    public private(set) var viewportPt: CGSize = .zero
    public private(set) var scale: Float = 2.0
    public private(set) var isLightMode: Bool = false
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
    /// falling back to `isLightMode` when opaque or unavailable.
    public private(set) var adaptiveGlassIsLight: Bool = false
    /// Optional active modal minimum Z-order (set by host canvas or controller) used to gate automatic focus rings.
    public var activeModalMinZOrder: Int? = nil
    /// Global macOS Liquid Glass opacity / tint amount (`NSGlassTintAmount`, `0.0` = Clear, `0.5` = Default, `1.0` = Max Tinted).
    public var glassTintAmount: Float = 0.5
    public private(set) var styleTransform: (any RenderStyleTransform)? = nil
    public private(set) var styleTransformSuspended: Bool = false
    /// Semantic ID of the control currently pressed with the pointer inside its bounds (set by host view).
    public var pressedElementID: String? = nil
    /// When `true`, `finishScene()` automatically renders a macOS/iOS-calibrated keyboard focus ring on
    /// `defaultFocusRingLayer` around every focused, enabled, interactive `HitRegion` (unless `suppressDefaultFocusRing == true`).
    /// Reset to `false` at the start of every frame so controllers opt in explicitly without boilerplate.
    public var drawsDefaultFocusRing: Bool = false
    /// Optional color override for `drawsDefaultFocusRing` and `drawFocusRing(...)` (`nil` = live system accent).
    public var focusRingColor: SIMD4<Float>? = nil
    /// Render layer used by the automatic focus-ring pass (defaults to `.overlay`).
    public var defaultFocusRingLayer: RenderLayer = .overlay
    public private(set) var palette: ZeroKitPalette = .resolved(isLight: false)

    /// Live semantic system accent color (respects macOS/iOS System Accent, Key Window state, and active `ZeroKitTheme`).
    @inline(__always)
    public var accentColor: SIMD4<Float> { palette.accent }

    /// Live semantic primary text color (respects Dark/Light mode, Increase Contrast, and active `ZeroKitTheme`).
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
        focusRingColor ?? SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, isLightMode ? 0.85 : 0.92)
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

    /// Resolves foreground label/symbol vibrancy across the WindowServer composition gap using live
    /// `behindWindowLuma` (`.plusLighter` over dark backdrops, `.plusDarker` over bright backdrops),
    /// falling back cleanly to `isLightMode` when opaque.
    @inline(__always)
    public func adaptiveGlassVibrancy(primary: Bool = true) -> (color: SIMD4<Float>, vibrancy: GlyphVibrancy) {
        if primary {
            return GlyphVibrancy.glassPrimary(isLightMode: adaptiveGlassIsLight)
        } else {
            return GlyphVibrancy.glassSecondary(isLightMode: adaptiveGlassIsLight)
        }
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
        var out = ZeroKitOKLab.lerpRGBA(darkTint, lightTint, t: t)
        let boost = (midtoneAlphaBoost.isFinite ? max(0, min(0.5, midtoneAlphaBoost)) : 0) * adaptiveMidtoneContrastBoost
        out.w = min(0.95, out.w + boost)
        return out
    }
    /// Active composable design token theme (defaults to `.apple` — macOS 26 / iOS 26 calibrated Liquid Glass).
    /// Setting `ctx.theme` inside `buildScene(...)` refreshes `palette`, `backdrop.baseColor`, and `clearColor`
    /// immediately for the active frame.
    public var theme: ZeroKitTheme = .apple {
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
    /// without permanently altering the frame's `theme`, `palette`, `backdrop.baseColor`, or `clearColor`.
    public func withTheme(_ temporaryTheme: ZeroKitTheme, _ body: () -> Void) {
        let prevTheme = self.theme
        let prevPalette = self.palette
        let prevBackdropBase = self.backdrop.baseColor
        let prevClear = self.clearColor
        self.theme = temporaryTheme
        self.backdrop.baseColor = prevBackdropBase
        self.clearColor = prevClear
        defer {
            self.theme = prevTheme
            self.palette = prevPalette
            self.backdrop.baseColor = prevBackdropBase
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

    public var time: Float { backdrop.time }
    public var contentOriginXPt: CGFloat { isRTL ? trailingSafeAreaPt : leadingSafeAreaPt }
    public var contentWidthPt: CGFloat { max(0, viewportPt.width - leadingSafeAreaPt - trailingSafeAreaPt) }
    public var contentBoundsPt: CGRect {
        CGRect(x: contentOriginXPt, y: 0, width: contentWidthPt, height: viewportPt.height)
    }

    private var activeStyleTransform: (any RenderStyleTransform)? {
        styleTransformSuspended ? nil : styleTransform
    }

    public var backdrop = BackdropUniformsGPU()
    public var aurora = AuroraBackgroundState()
    public var clearColor = SIMD4<Float>(0.048, 0.052, 0.064, 1.0)
    public var stage3D: StagePerspective3D = .flat
    public var liquidField: LiquidFieldUniformsGPU = .empty
    public var liquidFields: [LiquidFieldUniformsGPU] = []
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
    public private(set) var hitRegions: [HitRegion] = []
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
        case .overlay, .pageTransition:
            return .shellOverlay
        case .menuOverlay:
            return .shellMenuOverlay
        case .shellGlassChrome, .shellOverlay, .shellMenuOverlay:
            return base
        }
    }

    @inline(__always)
    /// Active scoped clip rectangle set by `withClip(_:_:)` (automatically intersected with explicit `clipPt:` and `HitRegion.clipRectPt`).
    public private(set) var activeClipPt: CGRect? = nil
    /// Active scoped opacity multiplier set by `withOpacity(_:_:)` (multiplied into every emitted UI, card, text, and symbol draw call).
    public private(set) var activeOpacity: Float = 1.0

    private func appendUI(_ inst: UIInstanceGPU, vibrancy: GlyphVibrancy = .none, layer: RenderLayer) {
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
    public func registerGlassBandPx(_ rectPx: SIMD4<Float>) {
        rawGlassRectsPx.append(rectPx)
    }

    /// Intersects `rectPx` with `clipPx` before appending to `rawGlassRectsPx`; returns `false` if completely clipped out.
    @inline(__always)
    private func appendClippedGlassBandPx(_ rectPx: SIMD4<Float>, clipPx: SIMD4<Float>) -> Bool {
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
        barHeightPt: Float = 62,
        pocketExtentPt: Float = 116,
        leadingInsetPt: Float = 0,
        trailingInsetPt: Float = 0,
        intensity: Float,
        maskSigmaPt: Float = 20.0,
        horizontalFeatherPt: Float = 16.0,
        tintColor: SIMD4<Float>? = nil,
        isLightModeOverride: Bool? = nil
    ) {
        didConfigureScrollEdgeEffect = true
        let clamped = max(0, min(1, intensity))
        guard clamped > 0.002 else { return }
        let effectiveLight = isLightModeOverride ?? isLightMode
        let defaultTint = effectiveLight
            ? SIMD4<Float>(0.955, 0.960, 0.972, 0.44)
            : SIMD4<Float>(0.048, 0.052, 0.064, 0.50)
        if reduceTransparency {
            // Respect Reduce Transparency with a crisp opaque gradient-free header scrim
            let bandW = max(1, Float(viewportPt.width) - leadingInsetPt - trailingInsetPt)
            let solidBg = effectiveLight ? SIMD3<Float>(0.96, 0.96, 0.97) : SIMD3<Float>(0.07, 0.07, 0.085)
            addRect(
                CGRect(x: CGFloat(leadingInsetPt), y: 0, width: CGFloat(bandW), height: CGFloat(barHeightPt)),
                fill: SIMD4<Float>(solidBg.x, solidBg.y, solidBg.z, 0.96 * clamped),
                layer: .glassChrome
            )
            return
        }
        scrollEdgePocket = ScrollEdgePocketConfig(
            barHeightPt: barHeightPt,
            pocketExtentPt: pocketExtentPt,
            leadingInsetPt: leadingInsetPt,
            trailingInsetPt: trailingInsetPt,
            intensity: clamped,
            maskSigmaPt: maskSigmaPt,
            horizontalFeatherPt: horizontalFeatherPt,
            tintColor: tintColor ?? defaultTint,
            isLightModeOverride: isLightModeOverride
        )
        // Ensure the 6-mip variable-blur pyramid covers the top scroll pocket band
        let minXPx = leadingInsetPt * scale
        let maxXPx = max(minXPx + 2, (Float(viewportPt.width) - trailingInsetPt) * scale)
        rawGlassRectsPx.append(SIMD4<Float>(minXPx, 0, maxXPx - minXPx, pocketExtentPt * scale))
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
        styleTransform: (any RenderStyleTransform)? = nil
    ) {
        self.viewportPt = viewportPt
        self.scale = max(1.0, scale)
        self.isLightMode = isLightMode
        self.isRTL = isRTL
        self.leadingSafeAreaPt = max(0, leadingSafeAreaPt)
        self.trailingSafeAreaPt = max(0, trailingSafeAreaPt)
        self.topSafeAreaPt = max(0, topSafeAreaPt)
        self.isWindowKey = isWindowKey
        self.textScale = max(0.75, textScale)
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.reduceMotion = reduceMotion
        let clampedLuma: Float? = behindWindowLuma.flatMap { $0.isFinite ? max(0, min(1, $0)) : nil }
        self.behindWindowLuma = clampedLuma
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
        self.styleTransform = styleTransform
        self.styleTransformSuspended = false
        self.pressedElementID = pressedElementID
        self.activeLayer = .baseChrome
        self.subCanvasOffsetPt = .zero
        self.subCanvasZOrderOffset = 0
        self.subCanvasRemapToShell = false
        self.subCanvasActionPrefix = nil
        self.activeCardTransform = nil
        self.aurora = AuroraBackgroundState()
        self.compositePromotedCardIntoBlurPyramid = false
        self.hasInFlightTextureLoads = false
        self.skipDefaultBackdrop = false
        self.externalGlassBackdropTexture = nil
        self.externalGlassBackdropSizePx = .zero
        self.externalGlassBackdropOffsetPx = .zero
        self.externalGlassBackdropOpaqueFallbackRGB = .zero
        self.requiresOffscreenSceneTexture = false
        self.userPayload = nil
        self.retainedFrameRefs.removeAll(keepingCapacity: true)
        let resolvedPalette = styleTransform?.resolvePalette(
            isLight: isLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        ) ?? theme.resolvePalette(
            isLight: isLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        let shouldApplySysAccent = (styleTransform == nil && theme.accentOverride == nil)
        self.palette = shouldApplySysAccent ? applySystemAccentIfNeeded(to: resolvedPalette) : resolvedPalette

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
        didConfigureScrollEdgeEffect = false
        stage3D = .flat
        liquidField = .empty
        hitRegions.removeAll(keepingCapacity: true)
        axContainers.removeAll(keepingCapacity: true)
        scrollZones.removeAll(keepingCapacity: true)
        scrollbars.removeAll(keepingCapacity: true)
        namedRectsPt.removeAll(keepingCapacity: true)

        let auxParams = styleTransform?.shaderAuxParams ?? .zero
        backdrop = BackdropUniformsGPU()
        backdrop.resolution = SIMD2<Float>(Float(viewportPt.width) * self.scale, Float(viewportPt.height) * self.scale)
        backdrop.time = time
        backdrop.lightMode = isLightMode ? 1.0 : 0.0
        backdrop.pad0 = auxParams.x
        backdrop.pad1 = auxParams.y
        backdrop.baseColor = palette.canvasBg
        backdrop.accentA = isLightMode
            ? SIMD4<Float>(0.84, 0.89, 0.96, 1.0)
            : SIMD4<Float>(0.10, 0.22, 0.38, 1.0)
        backdrop.accentB = isLightMode
            ? SIMD4<Float>(0.90, 0.90, 0.92, 1.0)
            : SIMD4<Float>(0.16, 0.17, 0.20, 1.0)
        clearColor = palette.canvasBg
        liquidField = .empty
        liquidFields.removeAll(keepingCapacity: true)
        drawsDefaultFocusRing = false
        focusRingColor = nil
        defaultFocusRingLayer = .overlay
        activeClipPt = nil
        activeOpacity = 1.0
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
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 0.0, backdrop.time, scale),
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
        isLightModeOverride: Bool? = nil
    ) {
        didConfigureScrollEdgeEffect = true
        let clampedRamp = max(1, rampDistancePt)
        let raw = Float(max(0, min(1, scrollOffsetY / clampedRamp)))
        let intensity = raw * raw * (3 - 2 * raw)
        guard intensity > 0.001, barHeightPt > 1 else {
            scrollEdgePocket = nil
            return
        }
        let resolvedLeading = leadingInsetPt ?? (floatingSidebar ? 0 : leadingSafeAreaPt)
        setScrollEdgePocket(
            barHeightPt: Float(barHeightPt),
            pocketExtentPt: Float(barHeightPt) + 54,
            leadingInsetPt: Float(resolvedLeading),
            trailingInsetPt: Float(trailingInsetPt ?? trailingSafeAreaPt),
            intensity: intensity,
            horizontalFeatherPt: horizontalFeatherPt,
            tintColor: tintColor,
            isLightModeOverride: isLightModeOverride
        )
    }

    private func applySystemAccentIfNeeded(to base: ZeroKitPalette) -> ZeroKitPalette {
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
            isLight: isLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        ) ?? theme.resolvePalette(
            isLight: isLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        let shouldApplySysAccent = (activeStyleTransform == nil && theme.accentOverride == nil)
        self.palette = shouldApplySysAccent ? applySystemAccentIfNeeded(to: base) : base
        if updateBackdropAndClear {
            backdrop.baseColor = palette.canvasBg
            if activeStyleTransform == nil, theme.accentOverride != nil {
                let acc = palette.accent
                let bg = palette.canvasBg
                if isLightMode {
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
    public func setStyleTransform(_ transform: (any RenderStyleTransform)?) {
        self.styleTransform = transform
        refreshResolvedPalette(updateBackdropAndClear: true)
        let auxParams = transform?.shaderAuxParams ?? .zero
        backdrop.pad0 = auxParams.x
        backdrop.pad1 = auxParams.y
    }

    /// Temporarily suspends any active `RenderStyleTransform` for enclosed UI draw calls,
    /// restoring the active `theme` palette inside `body`.
    public func withoutStyleTransform(_ body: () -> Void) {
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
            return st.textSelectionStyle(palette: palette, isLightMode: isLightMode, isOverlay: isOverlay)
        }
        return (SIMD4<Float>(palette.accent.x, palette.accent.y, palette.accent.z, isLightMode ? 0.24 : 0.34), 3.0, false)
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
        return RenderScene(
            viewportPt: viewportPt,
            scale: scale,
            isLightMode: isLightMode,
            styleAuxParams: styleTransform?.shaderAuxParams ?? .zero,
            backdrop: backdrop,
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
            externalGlassBackdropOpaqueFallbackRGB: externalGlassBackdropOpaqueFallbackRGB,
            requiresOffscreenSceneTexture: requiresOffscreenSceneTexture,
            atlasGeneration: atlas.generation,
            userPayload: userPayload,
            retainedFrameRefs: retainedFrameRefs
        )
    }

    // MARK: - Registration Helpers

    public func recordNamedRect(_ name: String, rectPt: CGRect) {
        namedRectsPt[name] = rectPt
    }

    public var currentHitRegions: [HitRegion] { hitRegions }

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
        if subCanvasOffsetPt == .zero && subCanvasZOrderOffset == 0 && subCanvasActionPrefix == nil && capturedFocusLayer == region.focusRingLayer && effectiveClip == region.clipRectPt && suppressRing == region.suppressDefaultFocusRing {
            hitRegions.append(region)
            return
        }
        let dx = subCanvasOffsetPt.x
        let dy = subCanvasOffsetPt.y
        let translatedRect = region.rectPt.offsetBy(dx: dx, dy: dy)
        let translatedClip = effectiveClip.map { $0.isNull || $0.isEmpty ? $0 : $0.offsetBy(dx: dx, dy: dy) }
        let translatedLocalClip = region.localClipRectPt.map { $0.isNull || $0.isEmpty ? $0 : $0.offsetBy(dx: dx, dy: dy) }
        let p = subCanvasActionPrefix ?? ""
        hitRegions.append(HitRegion(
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
            focusRingLayer: capturedFocusLayer
        ))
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

    public func registerScrollZone(id: String, rectPt: CGRect, isHorizontal: Bool = false, isHeroCarousel: Bool = false) {
        let p = subCanvasActionPrefix ?? ""
        let shifted = (subCanvasOffsetPt == .zero) ? rectPt : rectPt.offsetBy(dx: subCanvasOffsetPt.x, dy: subCanvasOffsetPt.y)
        scrollZones.append(ScrollZone(
            id: p.isEmpty ? id : (p + id),
            rectPt: shifted,
            isHorizontal: isHorizontal,
            isHeroCarousel: isHeroCarousel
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

    // MARK: - Primitives: Solid, Gradient, Liquid Glass, Sky Smoke, Analytical Shadow

    /// Temporarily overrides `increaseContrast` & `reduceTransparency` (and resolved `palette`) for a scoped sub-pass.
    public func withAccessibilityOverrides(increaseContrast: Bool, reduceTransparency: Bool, _ body: () -> Void) {
        let prevC = self.increaseContrast
        let prevT = self.reduceTransparency
        let prevP = self.palette
        self.increaseContrast = increaseContrast
        self.reduceTransparency = reduceTransparency
        self.palette = activeStyleTransform?.resolvePalette(
            isLight: isLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        ) ?? ZeroKitPalette.resolved(
            isLight: isLightMode,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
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
        let cutoutStart = cutouts.count
        let hitStart = hitRegions.count

        // Preserve any outer scoped clip in screen space so `withClip { withRigidBody(...) { ... } }`
        // clips the transformed result accurately without rotating/scaling the outer clip box.
        let outerClipPt = activeClipPt
        let outerClipPx: SIMD4<Float> = (outerClipPt != nil) ? toClipPx(nil) : .zero
        let outerClipScreenPt: CGRect? = outerClipPt.map { c in
            if c.isNull || c.isEmpty || c.width <= 0 || c.height <= 0 { return .null }
            return (subCanvasOffsetPt == .zero) ? c : c.offsetBy(dx: subCanvasOffsetPt.x, dy: subCanvasOffsetPt.y)
        }
        activeClipPt = nil
        do {
            defer { activeClipPt = outerClipPt }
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
        let sinA = hasAngle ? sinf(angleRad) : 0
        let cosA = hasAngle ? cosf(angleRad) : 1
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
                    if modeVal > 10.5 {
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

        if hitStart < hitRegions.count {
            let scaleCG = CGFloat(safeScale)
            for i in hitStart..<hitRegions.count {
                let h = hitRegions[i]
                let innerHasLinear = abs(h.bodyAngleRad) > 1e-5 || abs(h.bodyScale - 1.0) > 1e-4
                let shiftedRectPt: CGRect
                let finalPivotPt: CGPoint
                let finalAngleRad: Float
                let finalScale: Float
                if !innerHasLinear {
                    shiftedRectPt = h.rectPt.offsetBy(dx: offsetPt.x, dy: offsetPt.y)
                    finalPivotPt = hasLinearTransform ? newPivotScreenPt : h.bodyPivotPt
                    finalAngleRad = hasAngle ? angleRad : 0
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
                    finalAngleRad = h.bodyAngleRad + angleRad
                    finalScale = h.bodyScale * safeScale
                }

                let rectShiftX = shiftedRectPt.origin.x - h.rectPt.origin.x
                let rectShiftY = shiftedRectPt.origin.y - h.rectPt.origin.y
                let collapsedScale: Float = (finalScale <= 0.001) ? 0.0 : finalScale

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

                hitRegions[i] = HitRegion(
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
                    bodyScale: collapsedScale,
                    localClipRectPt: finalLocalClipPt,
                    focusRingCornerRadiusPt: h.focusRingCornerRadiusPt,
                    suppressDefaultFocusRing: h.suppressDefaultFocusRing,
                    focusRingLayer: h.focusRingLayer
                )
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
        vibrancy: GlyphVibrancy = .none,
        materialTag: Float = 0,
        materialStrength: Float = 1.0,
        bypassStyleTransform: Bool = false
    ) {
        guard rectPt.width > 0.1, rectPt.height > 0.1, opacity > 0.002 else { return }
        let skipTransform = bypassStyleTransform || styleTransformSuspended
        let st = skipTransform ? nil : styleTransform
        let effRadius = st?.transformRadius(radiusPt, rectPt: rectPt) ?? radiusPt
        let effFill = st?.transformFill(fill, isLightMode: isLightMode, rectPt: rectPt) ?? fill
        let effFillBottom = fillBottom.map { st?.transformFill($0, isLightMode: isLightMode, rectPt: rectPt) ?? $0 }
        let borderAdj = st?.transformRectBorder(border, borderWidthPt: borderWidthPt, fill: fill, rectPt: rectPt)
            ?? (border: border, borderWidthPt: borderWidthPt)
        let inst = UIInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            fillColor: effFill,
            fillColorBottom: effFillBottom ?? SIMD4<Float>(0, 0, 0, -1),
            borderColor: borderAdj.border,
            params0: SIMD4<Float>(effRadius * scale, borderAdj.borderWidthPt * scale, 0.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, gradientAxis, backdrop.time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, materialTag, skipTransform ? 1.0 : 0.0, materialStrength),
            params3: SIMD4<Float>(0, 0, 0, Float(vibrancy.rawValue))
        )
        appendUI(inst, vibrancy: vibrancy, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    /// Emits a clear refractive Liquid Glass control lens (macOS 27 `LiftLayer` for pressed Switches & Sliders).
    /// Respects `reduceTransparency` by falling back cleanly to a crisp opaque elevated capsule.
    public func addClearGlassLens(
        _ rectPt: CGRect,
        radiusPt: Float,
        tint: SIMD4<Float> = .zero,
        strength: Float = 1.0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let targetLayer = resolvedLayer(layer, defaultLayer: .glassChrome)
        if reduceTransparency {
            let opaqueFill = isLightMode
                ? SIMD4<Float>(1.0, 1.0, 1.0, 0.96)
                : SIMD4<Float>(0.22, 0.22, 0.24, 0.96)
            let borderCol = isLightMode
                ? SIMD4<Float>(0.0, 0.0, 0.0, 0.35)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.45)
            addRect(rectPt, radiusPt: radiusPt, fill: opaqueFill, border: borderCol, borderWidthPt: 1.0, opacity: opacity, continuous: true, clipPt: clipPt, layer: targetLayer)
            return
        }
        let rectPx = toPx(rectPt)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rectPx, clipPx: clipPx) else { return }
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: tint,
            borderColor: .zero,
            params0: SIMD4<Float>(radiusPt * scale, 0, 7.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, strength, backdrop.time, scale),
            params2: SIMD4<Float>(increaseContrast ? 1.0 : 0.0, 0, 0, 0)
        )
        appendUI(inst, layer: targetLayer)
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
        edrSpecularBoost: Float = 0.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let targetLayer = resolvedLayer(layer, defaultLayer: .glassChrome)
        let effectiveLight = (lightModeOverride ?? (isLightMode ? 1.0 : 0.0)) > 0.5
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
                resolvedFill = palette.surfaceElevated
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
        let rectPx = toPx(rectPt)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rectPx, clipPx: clipPx) else { return }
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: tint ?? SIMD4<Float>(0, 0, 0, 0),
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: border ?? palette.glassBorder,
            params0: SIMD4<Float>(effRadius * scale, borderWidthPt * scale, 1.0, opacity),
            params1: SIMD4<Float>(lightModeOverride ?? (isLightMode ? 1.0 : 0.0), frostedOnly ? -1.0 : strength, backdrop.time, scale),
            params2: SIMD4<Float>(isNested ? 1.0 : 0.0, isFloatingSidebar ? 1.0 : 0.0, styleTransformSuspended ? 1.0 : 0.0, increaseContrast ? 1.0 : 0.0),
            params3: SIMD4<Float>(glassTintAmount, 1.0, max(0, edrSpecularBoost), 0.0)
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
        /// Authentic macOS 26/27 borderless top menu bar progressive blur & tonal scrim fading seamlessly into the wallpaper (zero bottom edge!).
        case menuBarProgressiveScrim = 3.0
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
        let rectPx = toPx(rectPt)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rectPx, clipPx: clipPx) else { return }
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: tint ?? .zero,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: border ?? .zero,
            params0: SIMD4<Float>(radiusPt * scale, borderWidthPt * scale, 8.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 1.0, backdrop.time, scale),
            params2: SIMD4<Float>(continuous ? 1.0 : 0.0, variant.rawValue, 1.0, 0)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .glassChrome))
    }

    /// Analytical ray-traced 3D crystal glass sphere (`mode == 9.0`) that seamlessly morphs from a 2D Liquid Glass orb
    /// (`morph3D = 0`) into a true solid refractive glass sphere (`morph3D = 1`) with Snell double refraction, RGB chromatic
    /// dispersion sampling the live Metal scene behind it, Schlick Fresnel mirror rim, and dynamic studio softbox skylight!
    public func addCrystalSphere3D(
        _ rectPt: CGRect,
        morph3D: Float,
        orbitYaw: Float = 0,
        orbitPitch: Float = 0,
        isHovered: Bool = false,
        spinAngle: Float = 0,
        materialTag: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let rPx = toPx(rectPt)
        let radPx = min(rPx.z, rPx.w) * 0.5
        let clipPx = toClipPx(clipPt)
        if !reduceTransparency {
            guard appendClippedGlassBandPx(rPx, clipPx: clipPx) else { return }
        }
        let inst = UIInstanceGPU(
            rect: rPx,
            clipRect: clipPx,
            fillColor: .zero,
            fillColorBottom: SIMD4<Float>(0, 0, 0, -1),
            borderColor: SIMD4<Float>(1, 1, 1, 0.45),
            params0: SIMD4<Float>(radPx, 1.0 * scale, 9.0, max(0, min(1, opacity))),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, isHovered ? 1.0 : 0.0, backdrop.time, scale),
            params2: SIMD4<Float>(max(0, min(1, morph3D)), orbitYaw, orbitPitch, reduceTransparency ? 1.0 : 0.0),
            params3: SIMD4<Float>(spinAngle, materialTag, 0, 0),
            params4: .zero
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .glassChrome))
    }

    public func addSkySmoke(
        _ rectPt: CGRect,
        radiusPt: Float,
        tint: SIMD4<Float>,
        featherPt: Float = 28,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard rectPt.width > 0.5, rectPt.height > 0.5, (opacity * activeOpacity) > 0.002 else { return }
        let expanded = rectPt.insetBy(dx: CGFloat(-featherPt), dy: CGFloat(-featherPt))
        let rectPx = toPx(expanded)
        let clipPx = toClipPx(clipPt)
        guard appendClippedGlassBandPx(rectPx, clipPx: clipPx) else { return }
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: clipPx,
            fillColor: tint,
            params0: SIMD4<Float>(radiusPt * scale, 0, 2.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 1.0, backdrop.time, scale),
            params2: SIMD4<Float>(featherPt * scale, 0, 0, 0)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .glassChrome))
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
        guard appendClippedGlassBandPx(bboxPx, clipPx: clipPx) else { return }

        var lf = LiquidFieldUniformsGPU.empty
        let n = min(10, shapes.count)
        let rN = min(3, ripples.count)
        lf.meta = SIMD4<Float>(Float(n), max(2.0, smoothKPt), max(0.0, min(1.0, frost)), Float(rN))
        lf.style = SIMD4<Float>(isLightMode ? 1.0 : 0.0, backdrop.time, 1.0, 1.0)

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
            borderColor: palette.glassBorder,
            params0: SIMD4<Float>(0, 0, 10.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 1.0, backdrop.time, scale),
            params2: SIMD4<Float>(reduceTransparency ? 1.0 : 0.0, Float(fieldIndex), max(0, edrSpecularBoost), 0),
            params3: .zero,
            params4: .zero
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .glassChrome))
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
        let inst = UIInstanceGPU(
            rect: bboxPx,
            clipRect: clipPx,
            fillColor: tint ?? palette.glassTint,
            borderColor: palette.glassBorder,
            params0: SIMD4<Float>(0, 0, 4.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, strength, backdrop.time, scale),
            params2: pA,
            params3: pB,
            params4: p4
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .glassChrome))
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
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 0, backdrop.time, scale),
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
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, sh.sigmaPt * scale, 0, scale),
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
            params2: SIMD4<Float>(mediaMode, resolvedMediaFade, proceduralSeed ?? 0, backdrop.time),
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

    /// Draws a transparent RGBA icon sprite with crisp alpha, optional vertical flip,
    /// and optional nearest-neighbor sampling.
    public func addIconSprite(
        _ rectPt: CGRect,
        texture: MTLTexture,
        opacity: Float = 1.0,
        flipY: Bool = false,
        nearestSampling: Bool = false,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let effOpacity = opacity * activeOpacity
        guard rectPt.width > 1, rectPt.height > 1, effOpacity > 0.002 else { return }
        let uvRect = flipY ? SIMD4<Float>(0, 1, 1, 0) : SIMD4<Float>(0, 0, 1, 1)
        let inst = CardInstanceGPU(
            rect: toPx(rectPt),
            clipRect: toClipPx(clipPt),
            uvRect: uvRect,
            borderColor: .zero,
            tintColor: .zero,
            params0: SIMD4<Float>(0, 0, 0, effOpacity),
            params1: SIMD4<Float>(0, 0, 1.0, 0),
            params2: SIMD4<Float>(4.0, 1.0, 0, backdrop.time),
            params3: SIMD4<Float>(0, 0, nearestSampling ? 1.0 : 0.0, scale),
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
    public func appendCardCommand(_ cmd: CardDrawCommand, layer: RenderLayer? = nil) {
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
    public func cards(in layer: RenderLayer) -> [CardDrawCommand] {
        layerCards[layer.rawValue]
    }

    /// Appends a custom pre-built `UIInstanceGPU` directly into a render layer (used by extended control primitives).
    public func appendUIInstance(_ inst: UIInstanceGPU, vibrancy: GlyphVibrancy = .none, layer: RenderLayer? = nil) {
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
        applyTextScale: Bool = false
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
        let styled = activeStyleTransform?.transformGlyph(color: color, vibrancy: vibrancy, isLightMode: isLightMode, sizePt: effSizePt)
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
        applyTextScale: Bool = false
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
        vibrancy: GlyphVibrancy = .none
    ) -> Bool {
        let effOpacity = opacity * activeOpacity
        guard effOpacity > 0.002,
              let e = atlas.symbolEntry(name: name, pointSize: pointSize, role: role, scale: scale) else {
            return false
        }
        let clipPx = toClipPx(clipPt)
        let styled = activeStyleTransform?.transformGlyph(color: color, vibrancy: vibrancy, isLightMode: isLightMode, sizePt: pointSize)
            ?? (color: color, vibrancy: vibrancy, glyphHint: 0)
        let finalColor = SIMD4<Float>(styled.color.x, styled.color.y, styled.color.z, styled.color.w * effOpacity)
        let effVib = styled.vibrancy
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
            isColorGlyph: 0,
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

    // MARK: - Math Helpers (Aspect-Fill, 3D Card Projection, Glass Band Merging)

    public static func aspectFillUV(mediaW: Float, mediaH: Float, targetW: Float, targetH: Float) -> SIMD4<Float> {
        guard mediaW > 0, mediaH > 0, targetW > 0, targetH > 0 else {
            return SIMD4<Float>(0, 0, 1, 1)
        }
        let mediaAspect = mediaW / mediaH
        let targetAspect = targetW / targetH
        if mediaAspect > targetAspect {
            let frac = targetAspect / mediaAspect
            let pad = (1.0 - frac) * 0.5
            return SIMD4<Float>(pad, 0, 1.0 - pad, 1)
        } else {
            let frac = mediaAspect / targetAspect
            let pad = (1.0 - frac) * 0.5
            return SIMD4<Float>(0, pad, 1, 1.0 - pad)
        }
    }

    /// CPU mirror of `cardSurfaceVertex` projection so badges/labels ride in lockstep on 3D-tilted cards.
    public static func projectCardLocalPoint(
        localNorm: SIMD2<Float>,
        cardRectPt: CGRect,
        liftScale: Float,
        hoverAmount: Float,
        tiltNorm: SIMD2<Float>,
        maxTiltRad: Float
    ) -> CGPoint {
        let halfW = Float(cardRectPt.width) * 0.5 * liftScale
        let halfH = Float(cardRectPt.height) * 0.5 * liftScale
        let localX = (localNorm.x * 2.0 - 1.0) * halfW
        let localY = (localNorm.y * 2.0 - 1.0) * halfH

        let tiltX = -tiltNorm.y * maxTiltRad * hoverAmount
        let tiltY =  tiltNorm.x * maxTiltRad * hoverAmount

        let cy = cosf(tiltY), sy = sinf(tiltY)
        var p3 = SIMD3<Float>(localX * cy, localY, -localX * sy)
        let cx = cosf(tiltX), sx = sinf(tiltX)
        p3 = SIMD3<Float>(p3.x, p3.y * cx - p3.z * sx, p3.y * sx + p3.z * cx)

        let focal = max(max(halfW, halfH) * 5.2, 900.0)
        let clipW = max(focal - p3.z, 200.0) / focal
        let cxPt = Float(cardRectPt.midX) + p3.x / clipW
        let cyPt = Float(cardRectPt.midY) + p3.y / clipW
        return CGPoint(x: CGFloat(cxPt), y: CGFloat(cyPt))
    }

    // MARK: - Analytical GPU Vector Paths, Polylines, Beziers, Arcs & Sparklines (Mode 11)

    public enum VectorCapStyle: Sendable {
        case round
        case butt
    }

    /// Emits a single GPU-antialiased SDF vector line segment (Mode 11) with optional gradient, dash pattern, and HDR/EDR glow.
    public func addLine(
        from startPt: CGPoint,
        to endPt: CGPoint,
        widthPt: Float = 1.5,
        color: SIMD4<Float>,
        endColor: SIMD4<Float>? = nil,
        cap: VectorCapStyle = .round,
        dashPt: (length: Float, gap: Float, phase: Float)? = nil,
        glowRadiusPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard widthPt > 0.05, opacity > 0.002 else { return }
        let ox = subCanvasOffsetPt.x
        let oy = subCanvasOffsetPt.y
        let p0 = CGPoint(x: startPt.x + ox, y: startPt.y + oy)
        let p1 = CGPoint(x: endPt.x + ox, y: endPt.y + oy)
        let pad = CGFloat(widthPt * 0.5 + max(2.0, glowRadiusPt * 2.0))
        let minX = min(p0.x, p1.x) - pad
        let minY = min(p0.y, p1.y) - pad
        let maxX = max(p0.x, p1.x) + pad
        let maxY = max(p0.y, p1.y) + pad
        let bboxPt = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        let rectPx = SIMD4<Float>(
            Float(bboxPt.origin.x) * scale,
            Float(bboxPt.origin.y) * scale,
            Float(bboxPt.width) * scale,
            Float(bboxPt.height) * scale
        )
        let halfWPx = widthPt * 0.5 * scale
        let dashLenPx = (dashPt?.length ?? 0) * scale
        let dashGapPx = (dashPt?.gap ?? 0) * scale
        let dashPhasePx = (dashPt?.phase ?? 0) * scale
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: toClipPx(clipPt),
            fillColor: color,
            fillColorBottom: endColor ?? SIMD4<Float>(0, 0, 0, -1),
            borderColor: .zero,
            params0: SIMD4<Float>(0, 0, 11.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 0, backdrop.time, scale),
            params2: SIMD4<Float>(Float(p0.x) * scale, Float(p0.y) * scale, Float(p1.x) * scale, Float(p1.y) * scale),
            params3: SIMD4<Float>(halfWPx, dashLenPx, dashGapPx, dashPhasePx),
            params4: SIMD4<Float>(0.0, cap == .butt ? 1.0 : 0.0, glowRadiusPt * scale, 0.0)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    /// Emits a connected sequence of GPU-antialiased SDF vector segments with optional closed loop & gradient along path.
    public func addPolyline(
        _ pointsPt: [CGPoint],
        widthPt: Float = 1.75,
        color: SIMD4<Float>,
        endColor: SIMD4<Float>? = nil,
        closed: Bool = false,
        cap: VectorCapStyle = .round,
        dashPt: (length: Float, gap: Float)? = nil,
        glowRadiusPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard pointsPt.count >= 2 else { return }
        let segCount = closed ? pointsPt.count : (pointsPt.count - 1)
        var accumLen: Float = 0
        for i in 0..<segCount {
            let a = pointsPt[i]
            let b = pointsPt[(i + 1) % pointsPt.count]
            let t0 = Float(i) / Float(max(1, segCount))
            let t1 = Float(i + 1) / Float(max(1, segCount))
            let c0: SIMD4<Float>
            let c1: SIMD4<Float>?
            if let ec = endColor {
                c0 = color + (ec - color) * t0
                c1 = color + (ec - color) * t1
            } else {
                c0 = color
                c1 = nil
            }
            let dSpec: (length: Float, gap: Float, phase: Float)? = dashPt.map { ($0.length, $0.gap, accumLen) }
            addLine(
                from: a,
                to: b,
                widthPt: widthPt,
                color: c0,
                endColor: c1,
                cap: cap,
                dashPt: dSpec,
                glowRadiusPt: glowRadiusPt,
                opacity: opacity,
                clipPt: clipPt,
                layer: layer
            )
            let dx = Float(b.x - a.x)
            let dy = Float(b.y - a.y)
            accumLen += sqrtf(dx * dx + dy * dy)
        }
    }

    /// Emits a true single-quad analytical GPU Cubic Bezier SDF stroke (Mode 11 SubMode 4):
    /// zero segment overlap beads, silky continuous glow falloff, smooth start-to-end gradient, and zero faceting at any zoom.
    /// (`segments` is retained for API compatibility; GPU evaluation is exact per-pixel.)
    public func addCubicBezier(
        from p0: CGPoint,
        control1 p1: CGPoint,
        control2 p2: CGPoint,
        to p3: CGPoint,
        segments: Int = 20,
        widthPt: Float = 1.75,
        color: SIMD4<Float>,
        endColor: SIMD4<Float>? = nil,
        glowRadiusPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        _ = segments
        guard widthPt.isFinite, widthPt > 0.05, opacity.isFinite, (opacity * activeOpacity) > 0.002 else { return }
        guard p0.x.isFinite, p0.y.isFinite, p1.x.isFinite, p1.y.isFinite,
              p2.x.isFinite, p2.y.isFinite, p3.x.isFinite, p3.y.isFinite else { return }
        let safeGlowPt: Float = glowRadiusPt.isFinite ? max(0, glowRadiusPt) : 0
        let sx0 = Float(p0.x + subCanvasOffsetPt.x) * scale
        let sy0 = Float(p0.y + subCanvasOffsetPt.y) * scale
        let sx1 = Float(p1.x + subCanvasOffsetPt.x) * scale
        let sy1 = Float(p1.y + subCanvasOffsetPt.y) * scale
        let sx2 = Float(p2.x + subCanvasOffsetPt.x) * scale
        let sy2 = Float(p2.y + subCanvasOffsetPt.y) * scale
        let sx3 = Float(p3.x + subCanvasOffsetPt.x) * scale
        let sy3 = Float(p3.y + subCanvasOffsetPt.y) * scale

        let halfWPx = max(0.35, widthPt * 0.5 * scale)
        let glowPx = safeGlowPt * scale
        let padPx = halfWPx + glowPx * 2.6 + 4.0 * scale
        let minXPx = min(min(sx0, sx1), min(sx2, sx3)) - padPx
        let maxXPx = max(max(sx0, sx1), max(sx2, sx3)) + padPx
        let minYPx = min(min(sy0, sy1), min(sy2, sy3)) - padPx
        let maxYPx = max(max(sy0, sy1), max(sy2, sy3)) + padPx
        let rectPx = SIMD4<Float>(minXPx, minYPx, max(1, maxXPx - minXPx), max(1, maxYPx - minYPx))

        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: toClipPx(clipPt),
            fillColor: color,
            fillColorBottom: endColor ?? SIMD4<Float>(0, 0, 0, -1),
            borderColor: .zero,
            params0: SIMD4<Float>(halfWPx, 0, 11.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 0, backdrop.time, scale),
            params2: SIMD4<Float>(sx0, sy0, sx1, sy1),
            params3: SIMD4<Float>(sx2, sy2, sx3, sy3),
            params4: SIMD4<Float>(4.0, 0.0, glowPx, 0.0)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    /// Emits an exact analytical GPU circular arc / ring / progress gauge (zero polygon faceting at any zoom!).
    /// Angles are in radians (`0` = 3 o'clock, `-.pi/2` = 12 o'clock; positive sweep runs clockwise in screen space).
    public func addArc(
        centerPt: CGPoint,
        radiusPt: Float,
        startAngleRad: Float,
        sweepAngleRad: Float,
        widthPt: Float = 3.0,
        color: SIMD4<Float>,
        endColor: SIMD4<Float>? = nil,
        cap: VectorCapStyle = .round,
        dashPt: (length: Float, gap: Float, phase: Float)? = nil,
        glowRadiusPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard radiusPt > 0.5, widthPt > 0.1, abs(sweepAngleRad) > 1e-4, opacity > 0.002 else { return }
        let cx = centerPt.x + subCanvasOffsetPt.x
        let cy = centerPt.y + subCanvasOffsetPt.y
        let extent = CGFloat(radiusPt + widthPt * 0.5 + max(2.0, glowRadiusPt * 2.0))
        let bboxPt = CGRect(x: cx - extent, y: cy - extent, width: extent * 2, height: extent * 2)
        let rectPx = SIMD4<Float>(
            Float(bboxPt.origin.x) * scale,
            Float(bboxPt.origin.y) * scale,
            Float(bboxPt.width) * scale,
            Float(bboxPt.height) * scale
        )
        let dashLenPx = (dashPt?.length ?? 0) * scale
        let dashGapPx = (dashPt?.gap ?? 0) * scale
        let dashPhasePx = (dashPt?.phase ?? 0) * scale
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: toClipPx(clipPt),
            fillColor: color,
            fillColorBottom: endColor ?? SIMD4<Float>(0, 0, 0, -1),
            borderColor: .zero,
            params0: SIMD4<Float>(0, 0, 11.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 0, backdrop.time, scale),
            params2: SIMD4<Float>(Float(cx) * scale, Float(cy) * scale, radiusPt * scale, widthPt * 0.5 * scale),
            params3: SIMD4<Float>(startAngleRad, sweepAngleRad, dashLenPx, dashGapPx),
            params4: SIMD4<Float>(1.0, cap == .butt ? 1.0 : 0.0, glowRadiusPt * scale, dashPhasePx)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    /// Emits a subpixel-antialiased analytical GPU circular progress ring (determinate sweep from 12 o'clock
    /// or smooth indeterminate spinning arc when `progress == nil` or `<= indeterminateThreshold`), with optional
    /// track, luminous glow, and centered stop square.
    /// When `spinPhaseRad` is `nil` in indeterminate mode, automatically animates from frame time and marks
    /// `ctx.isAnimating = true` (respecting `reduceMotion`).
    public func addProgressRing(
        centerPt: CGPoint,
        radiusPt: Float = 7.2,
        strokeWidthPt: Float = 2.0,
        progress: Double? = nil,
        spinPhaseRad: Float? = nil,
        showsStopSquare: Bool = false,
        color: SIMD4<Float>? = nil,
        trackColor: SIMD4<Float>? = nil,
        glowRadiusPt: Float = 1.6,
        indeterminateThreshold: Double = 0.005,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard centerPt.x.isFinite, centerPt.y.isFinite,
              opacity.isFinite, (opacity * activeOpacity) > 0.005,
              radiusPt.isFinite, radiusPt > 0.5,
              strokeWidthPt.isFinite, strokeWidthPt > 0.1,
              glowRadiusPt.isFinite else { return }
        let cxPx = Float(centerPt.x + subCanvasOffsetPt.x) * scale
        let cyPx = Float(centerPt.y + subCanvasOffsetPt.y) * scale
        let extPx = (radiusPt + strokeWidthPt * 0.5 + max(2.0, glowRadiusPt * 2.0)) * scale
        guard cxPx.isFinite, cyPx.isFinite, extPx.isFinite,
              (cxPx - extPx).isFinite, (cxPx + extPx).isFinite,
              (cyPx - extPx).isFinite, (cyPx + extPx).isFinite else { return }
        let resolvedColor = color ?? palette.accent
        let resolvedTrack = trackColor ?? SIMD4<Float>(
            palette.textPrimary.x,
            palette.textPrimary.y,
            palette.textPrimary.z,
            isLightMode ? 0.14 : 0.22
        )
        if resolvedTrack.w > 0.002 {
            addArc(
                centerPt: centerPt,
                radiusPt: radiusPt,
                startAngleRad: 0,
                sweepAngleRad: Float.pi * 2.0 - 0.001,
                widthPt: strokeWidthPt,
                color: resolvedTrack,
                cap: .butt,
                opacity: opacity,
                clipPt: clipPt,
                layer: layer
            )
        }
        let rawProg = (progress?.isFinite == true) ? (progress ?? 0.0) : 0.0
        let clampedProg = max(0.0, min(1.0, rawProg))
        let safeThreshold = indeterminateThreshold.isFinite ? max(0.0, min(0.5, indeterminateThreshold)) : 0.005
        if progress != nil && clampedProg > safeThreshold {
            let sweep = max(0.08, Float(clampedProg) * (Float.pi * 2.0 - 0.002))
            addArc(
                centerPt: centerPt,
                radiusPt: radiusPt,
                startAngleRad: -Float.pi * 0.5,
                sweepAngleRad: sweep,
                widthPt: strokeWidthPt,
                color: resolvedColor,
                cap: .round,
                glowRadiusPt: glowRadiusPt,
                opacity: opacity,
                clipPt: clipPt,
                layer: layer
            )
        } else {
            let phase: Float
            if let explicit = spinPhaseRad {
                phase = explicit.isFinite ? explicit : 0
            } else if reduceMotion {
                phase = 0
            } else {
                let t = backdrop.time.isFinite ? backdrop.time : 0
                phase = fmodf(t * 5.2, Float.pi * 2.0)
                isAnimating = true
            }
            addArc(
                centerPt: centerPt,
                radiusPt: radiusPt,
                startAngleRad: phase - Float.pi * 0.5,
                sweepAngleRad: Float.pi * 1.15,
                widthPt: strokeWidthPt,
                color: SIMD4<Float>(resolvedColor.x, resolvedColor.y, resolvedColor.z, resolvedColor.w * 0.35),
                endColor: resolvedColor,
                cap: .round,
                glowRadiusPt: glowRadiusPt,
                opacity: opacity,
                clipPt: clipPt,
                layer: layer
            )
        }
        if showsStopSquare {
            let sq = CGFloat(max(4.4, radiusPt * 0.72))
            addRect(
                CGRect(x: centerPt.x - sq * 0.5, y: centerPt.y - sq * 0.5, width: sq, height: sq),
                radiusPt: 1.2,
                fill: resolvedColor,
                opacity: opacity,
                clipPt: clipPt,
                layer: layer
            )
        }
    }

    private func emitTriangleInternal(
        _ p0: CGPoint,
        _ p1: CGPoint,
        _ p2: CGPoint,
        fill: SIMD4<Float>,
        fillBottom: SIMD4<Float>? = nil,
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        internalEdgeMask: UInt8 = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard opacity.isFinite, opacity > 0.002,
              borderWidthPt.isFinite,
              p0.x.isFinite, p0.y.isFinite,
              p1.x.isFinite, p1.y.isFinite,
              p2.x.isFinite, p2.y.isFinite else { return }
        let ox = subCanvasOffsetPt.x
        let oy = subCanvasOffsetPt.y
        let x0 = Float(p0.x + ox) * scale
        let y0 = Float(p0.y + oy) * scale
        let x1 = Float(p1.x + ox) * scale
        let y1 = Float(p1.y + oy) * scale
        let x2 = Float(p2.x + ox) * scale
        let y2 = Float(p2.y + oy) * scale
        guard x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite, x2.isFinite, y2.isFinite else { return }
        let area2 = (x1 - x0) * (y0 - y2) - (y1 - y0) * (x0 - x2)
        guard area2.isFinite, abs(area2) > 1e-2 else { return }
        let padPx = max(2.0, scale)
        let minX = min(x0, min(x1, x2)) - padPx
        let maxX = max(x0, max(x1, x2)) + padPx
        let minY = min(y0, min(y1, y2)) - padPx
        let maxY = max(y0, max(y1, y2)) + padPx
        let widthPx = max(1.0, maxX - minX)
        let heightPx = max(1.0, maxY - minY)
        guard minX.isFinite, minY.isFinite, widthPx.isFinite, heightPx.isFinite else { return }
        let rectPx = SIMD4<Float>(minX, minY, widthPx, heightPx)
        let inst = UIInstanceGPU(
            rect: rectPx,
            clipRect: toClipPx(clipPt),
            fillColor: fill,
            fillColorBottom: fillBottom ?? SIMD4<Float>(0, 0, 0, -1),
            borderColor: border,
            params0: SIMD4<Float>(0, 0, 11.0, opacity),
            params1: SIMD4<Float>(isLightMode ? 1.0 : 0.0, 0, backdrop.time, scale),
            params2: SIMD4<Float>(x0, y0, x1, y1),
            params3: SIMD4<Float>(x2, y2, max(0, borderWidthPt) * scale, Float(internalEdgeMask)),
            params4: SIMD4<Float>(3.0, 0, 0, 0)
        )
        appendUI(inst, layer: resolvedLayer(layer, defaultLayer: .baseChrome))
    }

    /// Emits an exact analytical GPU antialiased filled triangle (Mode 11 SubMode 3) with optional vertical
    /// gradient fill and optional inner stroke border — ideal for carets, notched dividers, arrows, and callout beaks.
    public func addTriangle(
        _ p0: CGPoint,
        _ p1: CGPoint,
        _ p2: CGPoint,
        fill: SIMD4<Float>,
        fillBottom: SIMD4<Float>? = nil,
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        emitTriangleInternal(
            p0, p1, p2,
            fill: fill,
            fillBottom: fillBottom,
            border: border,
            borderWidthPt: borderWidthPt,
            internalEdgeMask: 0,
            opacity: opacity,
            clipPt: clipPt,
            layer: layer
        )
    }

    /// Emits a zero-seam filled convex polygon (`points.count >= 3`) as analytical GPU triangles with exact
    /// canonical half-open ownership along shared internal diagonals (zero coverage dip or translucent seam!).
    /// Rejects the entire polygon cleanly if any vertex is non-finite.
    public func addConvexPolygon(
        _ points: [CGPoint],
        fill: SIMD4<Float>,
        border: SIMD4<Float> = .zero,
        borderWidthPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard points.count >= 3, opacity.isFinite, opacity > 0.002, borderWidthPt.isFinite else { return }
        let ox = subCanvasOffsetPt.x
        let oy = subCanvasOffsetPt.y
        for p in points {
            guard p.x.isFinite, p.y.isFinite,
                  (Float(p.x + ox) * scale).isFinite,
                  (Float(p.y + oy) * scale).isFinite else {
                return
            }
        }
        let anchor = points[0]
        let lastIdx = points.count - 2
        for i in 1...lastIdx {
            var internalMask: UInt8 = 0
            if i > 1 { internalMask |= 1 }       // edge p0 -> p[i] is shared with previous fan triangle
            if i < lastIdx { internalMask |= 4 } // edge p[i+1] -> p0 is shared with next fan triangle
            emitTriangleInternal(
                anchor, points[i], points[i + 1],
                fill: fill,
                internalEdgeMask: internalMask,
                opacity: opacity,
                clipPt: clipPt,
                layer: layer
            )
        }
        if borderWidthPt > 0.1 && border.w > 0.002 {
            var closed = points
            closed.append(points[0])
            addPolyline(closed, widthPt: borderWidthPt, color: border, opacity: opacity, clipPt: clipPt, layer: layer)
        }
    }

    /// Emits a GPU-antialiased vertical-gradient area fill between a monotonic-X polyline/sparkline and `baselineYPt`
    /// (supporting both above- and below-baseline lobes) using Mode 11 SubMode 2 analytical trapezoids.
    public func addAreaFill(
        _ pointsPt: [CGPoint],
        baselineYPt: CGFloat,
        topColor: SIMD4<Float>,
        bottomColor: SIMD4<Float>,
        gradientTopYPt: CGFloat? = nil,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard pointsPt.count >= 2, opacity > 0.002 else { return }
        let ox = subCanvasOffsetPt.x
        let oy = subCanvasOffsetPt.y
        let minDataY = pointsPt.map(\.y).min() ?? baselineYPt
        let gradTopPx = Float((gradientTopYPt ?? min(minDataY, baselineYPt)) + oy) * scale
        let basePx = Float(baselineYPt + oy) * scale
        let targetLayer = resolvedLayer(layer, defaultLayer: .baseChrome)
        let clipPx = toClipPx(clipPt)
        let lightF: Float = isLightMode ? 1.0 : 0.0
        for i in 0..<(pointsPt.count - 1) {
            let a = pointsPt[i]
            let b = pointsPt[i + 1]
            let x0 = Float(a.x + ox) * scale
            let y0 = Float(a.y + oy) * scale
            let x1 = Float(b.x + ox) * scale
            let y1 = Float(b.y + oy) * scale
            let xLo = min(x0, x1)
            let xHi = max(x0, x1)
            guard xHi - xLo > 0.05 else { continue }
            let padPx = max(2.0, scale)
            let yTop = min(min(y0, y1), basePx) - padPx
            let yBot = max(max(y0, y1), basePx) + padPx
            let rectPx = SIMD4<Float>(xLo, yTop, xHi - xLo, max(1.0, yBot - yTop))
            let inst = UIInstanceGPU(
                rect: rectPx,
                clipRect: clipPx,
                fillColor: topColor,
                fillColorBottom: bottomColor,
                borderColor: .zero,
                params0: SIMD4<Float>(0, 0, 11.0, opacity),
                params1: SIMD4<Float>(lightF, 0, backdrop.time, scale),
                params2: SIMD4<Float>(x0, y0, x1, y1),
                params3: SIMD4<Float>(basePx, gradTopPx, basePx, 0),
                params4: SIMD4<Float>(2.0, 0, 0, 0)
            )
            appendUI(inst, layer: targetLayer)
        }
    }

    /// Emits a normalized data sparkline inside `rectPt` using Mode 11 analytical GPU vector strokes
    /// with an optional soft vertical gradient area fill underneath.
    public func addSparkline(
        values: [Float],
        in rectPt: CGRect,
        minValue: Float? = nil,
        maxValue: Float? = nil,
        widthPt: Float = 1.75,
        color: SIMD4<Float>,
        endColor: SIMD4<Float>? = nil,
        fillTopColor: SIMD4<Float>? = nil,
        fillBottomColor: SIMD4<Float>? = nil,
        glowRadiusPt: Float = 0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard values.count >= 2, rectPt.width > 2, rectPt.height > 2 else { return }
        let lo = minValue ?? (values.min() ?? 0)
        let hi = maxValue ?? (values.max() ?? 1)
        let span = max(1e-5, hi - lo)
        var pts: [CGPoint] = []
        pts.reserveCapacity(values.count)
        let stepX = rectPt.width / CGFloat(values.count - 1)
        for (i, v) in values.enumerated() {
            let norm = max(0, min(1, (v - lo) / span))
            let x = rectPt.minX + CGFloat(i) * stepX
            let y = rectPt.maxY - CGFloat(norm) * rectPt.height
            pts.append(CGPoint(x: x, y: y))
        }
        if let fTop = fillTopColor {
            let fBot = fillBottomColor ?? SIMD4<Float>(fTop.x, fTop.y, fTop.z, 0.0)
            addAreaFill(
                pts,
                baselineYPt: rectPt.maxY,
                topColor: fTop,
                bottomColor: fBot,
                gradientTopYPt: rectPt.minY,
                opacity: opacity,
                clipPt: clipPt,
                layer: layer
            )
        }
        addPolyline(pts, widthPt: widthPt, color: color, endColor: endColor, glowRadiusPt: glowRadiusPt, opacity: opacity, clipPt: clipPt, layer: layer)
    }

    /// Merges overlapping or nearby Liquid Glass rects into at most `maxBands` scissor bands
    /// for bounds tracking and coarse viewport coverage.
    public static func mergedGlassBands(
        _ rects: [SIMD4<Float>],
        viewportPx: SIMD2<Float>,
        maxBands: Int = 24
    ) -> [SIMD4<Float>] {
        guard !rects.isEmpty else { return [] }
        let inflatePx: Float = 48.0
        let mergePad: Float = 44.0
        var bands: [SIMD4<Float>] = []

        for r in rects {
            let minX = max(0, r.x - inflatePx)
            let minY = max(0, r.y - inflatePx)
            let maxX = min(viewportPx.x, r.x + r.z + inflatePx)
            let maxY = min(viewportPx.y, r.y + r.w + inflatePx)
            guard maxX > minX + 1, maxY > minY + 1 else { continue }
            var cand = SIMD4<Float>(minX, minY, maxX - minX, maxY - minY)

            var mergedIdx: Int?
            for i in 0..<bands.count {
                let b = bands[i]
                let overlapX = cand.x <= (b.x + b.z + mergePad) && (cand.x + cand.z + mergePad) >= b.x
                let overlapY = cand.y <= (b.y + b.w + mergePad) && (cand.y + cand.w + mergePad) >= b.y
                if overlapX && overlapY {
                    mergedIdx = i
                    break
                }
            }
            if let idx = mergedIdx {
                let b = bands[idx]
                let nx0 = min(b.x, cand.x)
                let ny0 = min(b.y, cand.y)
                let nx1 = max(b.x + b.z, cand.x + cand.z)
                let ny1 = max(b.y + b.w, cand.y + cand.w)
                cand = SIMD4<Float>(nx0, ny0, nx1 - nx0, ny1 - ny0)
                bands[idx] = cand
            } else {
                bands.append(cand)
            }
        }

        while bands.count > maxBands {
            var bestI = 0, bestJ = 1
            var bestArea = Float.greatestFiniteMagnitude
            for i in 0..<bands.count {
                for j in (i + 1)..<bands.count {
                    let a = bands[i], b = bands[j]
                    let nx0 = min(a.x, b.x), ny0 = min(a.y, b.y)
                    let nx1 = max(a.x + a.z, b.x + b.z), ny1 = max(a.y + a.w, b.y + b.w)
                    let area = (nx1 - nx0) * (ny1 - ny0)
                    if area < bestArea {
                        bestArea = area
                        bestI = i
                        bestJ = j
                    }
                }
            }
            let a = bands[bestI], b = bands[bestJ]
            let nx0 = min(a.x, b.x), ny0 = min(a.y, b.y)
            let nx1 = max(a.x + a.z, b.x + b.z), ny1 = max(a.y + a.w, b.y + b.w)
            bands[bestI] = SIMD4<Float>(nx0, ny0, nx1 - nx0, ny1 - ny0)
            bands.remove(at: bestJ)
        }
        return bands
    }
}
