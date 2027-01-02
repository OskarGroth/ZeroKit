import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Copy-and-own Chrome Component: `GlassEffectContainer` (Apple macOS 26/27 Liquid Glass Morph Container).
///
/// Pure `ZeroKitCore` (zero AppKit/UIKit/SwiftUI). Unifies neighboring Liquid Glass capsules or morphs
/// a glass trigger button smoothly into an expanded search field, toolbar group, or anchored popover
/// using GPU smooth-minimum SDF blending (`addLiquidField`).
///
/// Automatically falls back to crisp flat shapes under `ctx.reduceTransparency` or `!ctx.isWindowKey`,
/// and uses standard single-shape `addLiquidGlass` at rest (`progress <= 0.002 || progress >= 0.998`)
/// for zero extra shader cost at `0 Hz` idle.
public enum GlassEffectContainer {
    public struct Capsule: Equatable, Sendable {
        public let rectPt: CGRect
        public let radiusPt: Float

        public init(rectPt: CGRect, radiusPt: Float? = nil) {
            self.rectPt = rectPt
            self.radiusPt = radiusPt ?? Float(min(rectPt.width, rectPt.height) * 0.5)
        }
    }

    /// Draws a smooth Liquid Glass morph between `from` (e.g., a circular glass button) and `to`
    /// (e.g., an expanded search pill or anchored popover) driven by `progress` in `[0, 1]`.
    public static func drawMorph(
        into ctx: RenderContext,
        from: Capsule,
        to: Capsule,
        progress: Float,
        smoothKPt: Float = 26.0,
        tint: SIMD4<Float>? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        let p = max(0, min(1, progress.isFinite ? progress : 0))
        let isFlat = !ctx.isWindowKey || ctx.reduceTransparency

        if p <= 0.002 {
            drawSingle(into: ctx, capsule: from, tint: tint, isFlat: isFlat, clipPt: clipPt, layer: layer)
            return
        }
        if p >= 0.998 {
            drawSingle(into: ctx, capsule: to, tint: tint, isFlat: isFlat, clipPt: clipPt, layer: layer)
            return
        }

        if isFlat || ctx.reduceMotion {
            let t = CGFloat(p)
            let interpRect = CGRect(
                x: from.rectPt.minX + (to.rectPt.minX - from.rectPt.minX) * t,
                y: from.rectPt.minY + (to.rectPt.minY - from.rectPt.minY) * t,
                width: from.rectPt.width + (to.rectPt.width - from.rectPt.width) * t,
                height: from.rectPt.height + (to.rectPt.height - from.rectPt.height) * t
            )
            let interpR = from.radiusPt + (to.radiusPt - from.radiusPt) * p
            drawSingle(into: ctx, capsule: Capsule(rectPt: interpRect, radiusPt: interpR), tint: tint, isFlat: isFlat, clipPt: clipPt, layer: layer)
            return
        }

        // Smooth organic liquid merge: shrink outgoing & grow incoming while smooth-min metaball bridges them.
        let scaleA = CGFloat(max(0.25, 1.0 - p * 0.72))
        let scaleB = CGFloat(max(0.25, 0.28 + p * 0.72))
        let rectA = CGRect(
            x: from.rectPt.midX - from.rectPt.width * scaleA * 0.5,
            y: from.rectPt.midY - from.rectPt.height * scaleA * 0.5,
            width: from.rectPt.width * scaleA,
            height: from.rectPt.height * scaleA
        )
        let rectB = CGRect(
            x: to.rectPt.midX - to.rectPt.width * scaleB * 0.5,
            y: to.rectPt.midY - to.rectPt.height * scaleB * 0.5,
            width: to.rectPt.width * scaleB,
            height: to.rectPt.height * scaleB
        )
        let radA = min(from.radiusPt * Float(scaleA), Float(min(rectA.width, rectA.height) * 0.5))
        let radB = min(to.radiusPt * Float(scaleB), Float(min(rectB.width, rectB.height) * 0.5))
        let bridgeK = max(8.0, smoothKPt * sinf(p * Float.pi))
        let pad = CGFloat(max(12.0, bridgeK * 0.8))
        let bounds = rectA.union(rectB).insetBy(dx: -pad, dy: -pad)
        let shapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)] = [
            (
                centerPt: SIMD2<Float>(Float(rectA.midX), Float(rectA.midY)),
                halfSizePt: SIMD2<Float>(Float(rectA.width * 0.5), Float(rectA.height * 0.5)),
                radiusPt: radA,
                angleRad: 0
            ),
            (
                centerPt: SIMD2<Float>(Float(rectB.midX), Float(rectB.midY)),
                halfSizePt: SIMD2<Float>(Float(rectB.width * 0.5), Float(rectB.height * 0.5)),
                radiusPt: radB,
                angleRad: 0
            )
        ]

        let resolvedFrost: Float = tint.map { max(0.0, min(1.0, $0.w)) } ?? (ctx.reduceTransparency ? 1.0 : 0.10)
        ctx.addLiquidField(
            boundsPt: bounds,
            shapes: shapes,
            smoothKPt: bridgeK,
            frost: resolvedFrost,
            tint: tint,
            strength: ctx.themeGlassStrength(1.0),
            clipPt: clipPt,
            layer: layer
        )
    }

    /// Draws up to 10 neighboring glass capsules inside a single unified Liquid Glass smooth-min SDF field,
    /// seamlessly merging capsules that approach within `smoothKPt`.
    public static func drawCluster(
        into ctx: RenderContext,
        capsules: [Capsule],
        smoothKPt: Float = 22.0,
        frost: Float = 0.20,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        guard !capsules.isEmpty else { return }
        let isFlat = !ctx.isWindowKey || ctx.reduceTransparency
        if capsules.count == 1 || isFlat {
            for cap in capsules {
                drawSingle(into: ctx, capsule: cap, tint: nil, isFlat: isFlat, clipPt: clipPt, layer: layer)
            }
            return
        }
        let capped = Array(capsules.prefix(10))
        var unionRect = capped[0].rectPt
        for cap in capped.dropFirst() {
            unionRect = unionRect.union(cap.rectPt)
        }
        let pad = CGFloat(max(12.0, smoothKPt * 0.8))
        let bounds = unionRect.insetBy(dx: -pad, dy: -pad)
        let shapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)] = capped.map { cap in
            (
                centerPt: SIMD2<Float>(Float(cap.rectPt.midX), Float(cap.rectPt.midY)),
                halfSizePt: SIMD2<Float>(Float(cap.rectPt.width * 0.5), Float(cap.rectPt.height * 0.5)),
                radiusPt: cap.radiusPt,
                angleRad: 0
            )
        }
        ctx.addLiquidField(
            boundsPt: bounds,
            shapes: shapes,
            smoothKPt: smoothKPt,
            frost: frost,
            strength: ctx.themeGlassStrength(1.0),
            clipPt: clipPt,
            layer: layer
        )
    }

    private static func drawSingle(
        into ctx: RenderContext,
        capsule: Capsule,
        tint: SIMD4<Float>?,
        isFlat: Bool,
        clipPt: CGRect?,
        layer: RenderLayer
    ) {
        let pal = ctx.palette
        if isFlat {
            let flatFill = pal.isLight
                ? SIMD4<Float>(0.941, 0.941, 0.941, 1.0)
                : SIMD4<Float>(0.196, 0.196, 0.196, 1.0)
            let flatBorder = ctx.increaseContrast
                ? pal.borderStrong
                : (pal.isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24))
            ctx.addRect(
                capsule.rectPt,
                radiusPt: capsule.radiusPt,
                fill: flatFill,
                border: flatBorder,
                borderWidthPt: ctx.increaseContrast ? 1.0 : 0.5,
                clipPt: clipPt,
                layer: layer
            )
            return
        }
        ctx.addSoftShadow(
            capsule.rectPt,
            radiusPt: capsule.radiusPt,
            sigmaPt: 4.5,
            offsetYPt: 6.5,
            color: SIMD4<Float>(0, 0, 0, pal.isLight ? 0.022 : 0.060),
            occluderOpaque: true,
            clipPt: clipPt,
            layer: layer
        )
        ctx.addLiquidGlass(
            capsule.rectPt,
            radiusPt: capsule.radiusPt,
            tint: tint,
            border: ctx.increaseContrast ? pal.borderStrong : .zero,
            borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0,
            strength: ctx.themeGlassStrength(1.0),
            clipPt: clipPt,
            layer: layer
        )
    }
}
