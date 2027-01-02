import CoreGraphics
import Foundation
import Metal
@_spi(ZeroKitGPU) import ZeroKitCore
import simd

/// N-Body Liquid-Crystal SDF field uniforms (up to 10 capsules/orbs + 3 capillary ripple impulses, 400 bytes),
/// stored in rect-local points so `ctx.withTransform` automatically translates, scales, and rotates the field.
public struct LiquidFieldUniformsGPU: Sendable {
    public var meta: SIMD4<Float>
    public var shapes0: SIMD4<Float>
    public var shapes1: SIMD4<Float>
    public var shapes2: SIMD4<Float>
    public var shapes3: SIMD4<Float>
    public var shapes4: SIMD4<Float>
    public var shapes5: SIMD4<Float>
    public var shapes6: SIMD4<Float>
    public var shapes7: SIMD4<Float>
    public var shapes8: SIMD4<Float>
    public var shapes9: SIMD4<Float>
    public var radii0: SIMD4<Float>
    public var radii1: SIMD4<Float>
    public var radii2: SIMD4<Float>
    public var radii3: SIMD4<Float>
    public var radii4: SIMD4<Float>
    public var radii5: SIMD4<Float>
    public var radii6: SIMD4<Float>
    public var radii7: SIMD4<Float>
    public var radii8: SIMD4<Float>
    public var radii9: SIMD4<Float>
    public var ripple0: SIMD4<Float>
    public var ripple1: SIMD4<Float>
    public var ripple2: SIMD4<Float>
    public var style: SIMD4<Float>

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

/// Dual-tone stretched C2-quintic GPU Aurora backdrop configuration (`ZeroKitUI`).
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

private struct ZKUIAuroraUniformsGPU {
    var resolution: SIMD2<Float>
    var pad: SIMD2<Float> = .zero
    var baseColor: SIMD4<Float>
    var tintColor: SIMD4<Float>
    var secondaryTintColor: SIMD4<Float>
    var leadingInsetPx: Float
    var backingScale: Float
    var isLightMode: Float
    var intensity: Float
}

public extension RenderContext {
    /// Emits a dual-tone C2-quintic stretched radial GPU Aurora backdrop quad using `ZeroKitUI`'s precompiled shader.
    func addAuroraBackdrop(
        _ state: AuroraBackgroundState,
        in rectPt: CGRect? = nil,
        layer: RenderLayer = .baseChrome
    ) {
        guard state.enabled, state.intensity > 0.001 else { return }
        let bounds = rectPt ?? CGRect(origin: .zero, size: viewportPt)
        guard bounds.width > 1, bounds.height > 1 else { return }
        var u = ZKUIAuroraUniformsGPU(
            resolution: SIMD2<Float>(Float(bounds.width) * scale, Float(bounds.height) * scale),
            baseColor: state.baseColorOverride ?? palette.canvasBg,
            tintColor: state.tintColor,
            secondaryTintColor: state.secondaryTintColor,
            leadingInsetPx: Float(state.leadingInsetPt) * scale,
            backingScale: scale,
            isLightMode: palette.isLight ? 1.0 : 0.0,
            intensity: state.intensity
        )
        let bytes = withUnsafeBytes(of: &u) { Array($0) }
        // Commit Aurora in its own ordered slice so subsequent foreground UI (`addRect`, controls, text)
        // on the same layer always composites strictly above the Aurora backdrop instead of behind `layerQuads`.
        withOrderedGroup(layer: layer) {
            addCustomQuad(
                pipeline: ZeroKitUIPipelines.auroraBackdrop,
                rectPt: bounds,
                params0: SIMD4<Float>(0, 0, 0, 1.0),
                params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, 1.0, time, scale),
                fragmentUniforms: bytes,
                layer: layer
            )
        }
    }

    /// Analytical GPU Cubic Bezier Ribbon connecting `(leftY0..leftY1)` to `(rightY0..rightY1)`
    /// inside `boundsPt` with zero CPU triangle tessellation (`ZeroKitUI` precompiled custom quad).
    func addBezierRibbon(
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
        addCustomQuad(
            pipeline: ZeroKitUIPipelines.bezierRibbon,
            rectPt: boundsPt,
            border: rim,
            tint: fill,
            params0: SIMD4<Float>(0, 0, 0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, 0, time, scale),
            params2: SIMD4<Float>(nL0, nL1, nR0, nR1),
            clipPt: clipPt,
            layer: resolvedLayer(layer, defaultLayer: .baseChrome)
        )
    }

    /// N-Body 3D Liquid-Crystal SDF Field (up to 10 capsules/orbs with smooth polynomial fusion,
    /// calibrated Apple Liquid Glass optics, grounded SDF shadow, and traveling capillary ripples).
    /// Shapes are stored in rect-local points so `withTransform` transforms the entire field automatically.
    func addLiquidField(
        boundsPt: CGRect,
        shapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)],
        smoothKPt: Float = 44.0,
        frost: Float = 0.18,
        tint: SIMD4<Float>? = nil,
        strength: Float = 1.0,
        ripples: [(centerPt: SIMD2<Float>, age: Float, amplitude: Float)] = [],
        edrSpecularBoost: Float = 0.0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        guard !shapes.isEmpty, boundsPt.width > 2, boundsPt.height > 2, (opacity * activeOpacity) > 0.002 else { return }
        let originPt = SIMD2<Float>(Float(boundsPt.minX), Float(boundsPt.minY))
        var lf = LiquidFieldUniformsGPU.empty
        let n = min(10, shapes.count)
        let rN = min(3, ripples.count)
        let clampedFrost = max(0.0, min(1.0, frost))
        lf.meta = SIMD4<Float>(Float(n), max(2.0, smoothKPt), clampedFrost, Float(rN))
        lf.style = SIMD4<Float>(palette.isLight ? 1.0 : 0.0, time, 1.0, 1.0)

        func packShape(_ idx: Int) -> (SIMD4<Float>, SIMD4<Float>) {
            guard idx < n else { return (.zero, .zero) }
            let s = shapes[idx]
            return (
                SIMD4<Float>(s.centerPt.x - originPt.x, s.centerPt.y - originPt.y, max(2.0, s.halfSizePt.x), max(2.0, s.halfSizePt.y)),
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
        if rN > 0 { lf.ripple0 = SIMD4<Float>(ripples[0].centerPt.x - originPt.x, ripples[0].centerPt.y - originPt.y, ripples[0].age, ripples[0].amplitude) }
        if rN > 1 { lf.ripple1 = SIMD4<Float>(ripples[1].centerPt.x - originPt.x, ripples[1].centerPt.y - originPt.y, ripples[1].age, ripples[1].amplitude) }
        if rN > 2 { lf.ripple2 = SIMD4<Float>(ripples[2].centerPt.x - originPt.x, ripples[2].centerPt.y - originPt.y, ripples[2].age, ripples[2].amplitude) }

        let bytes = withUnsafeBytes(of: &lf) { Array($0) }
        let clampedStrength = strength.isFinite ? max(0.0, min(2.0, strength)) : 1.0
        addCustomQuad(
            pipeline: ZeroKitUIPipelines.liquidField,
            rectPt: boundsPt,
            tint: tint ?? .zero,
            params0: SIMD4<Float>(0, 0, 0, opacity),
            params1: SIMD4<Float>(palette.isLight ? 1.0 : 0.0, clampedStrength, time, scale),
            params2: SIMD4<Float>(reduceTransparency ? 1.0 : 0.0, 0, min(16.0, max(0, edrSpecularBoost)), 0),
            fragmentUniforms: bytes,
            requestsGlassBackdrop: !reduceTransparency,
            requestsSharpSceneTexture: !reduceTransparency && clampedFrost < 0.125,
            clipPt: clipPt,
            layer: resolvedPostBlurLayer(layer)
        )
    }
}
