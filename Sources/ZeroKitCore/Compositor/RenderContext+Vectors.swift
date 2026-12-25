import CoreGraphics
import Foundation
import Metal
import simd

extension RenderContext {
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
