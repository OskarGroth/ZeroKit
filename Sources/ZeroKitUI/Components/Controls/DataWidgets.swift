import CoreGraphics
import Foundation
import ZeroKitCore
import simd

/// Higher-level UI indicator, telemetry, and scrollbar widgets built purely atop `ZeroKitCore` primitives.
public extension RenderContext {
    /// Emits a native macOS 8-spoke indeterminate activity spinner composed from 8 analytical GPU vector capsules.
    func addActivitySpinner(
        _ rectPt: CGRect,
        phaseSeconds: Float,
        color: SIMD4<Float>? = nil,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer? = nil
    ) {
        let effOpacity = opacity * activeOpacity
        guard rectPt.width > 2, rectPt.height > 2, effOpacity > 0.002 else { return }
        let baseCol = color ?? (palette.isLight
            ? SIMD4<Float>(0.15, 0.15, 0.16, increaseContrast ? 0.80 : 0.48)
            : SIMD4<Float>(0.85, 0.85, 0.88, increaseContrast ? 0.90 : 0.62))
        let rOuter = max(4.0, Float(min(rectPt.width, rectPt.height)) * 0.5)
        let rInner = rOuter * 0.44
        let spokeHalfW = max(0.75, rOuter * 0.13)
        let spokeWidth = spokeHalfW * 2.0
        let cx = rectPt.midX
        let cy = rectPt.midY
        let stepHead = floorf((phaseSeconds.isFinite ? phaseSeconds : 0) * 8.0)
        let targetLayer = resolvedLayer(layer, defaultLayer: .baseChrome)

        for i in 0..<8 {
            let ang = Float(i) * (Float.pi * 0.25)
            let dx = CGFloat(cosf(ang))
            let dy = CGFloat(sinf(ang))
            let a = CGPoint(x: cx + dx * CGFloat(rInner + spokeHalfW), y: cy + dy * CGFloat(rInner + spokeHalfW))
            let b = CGPoint(x: cx + dx * CGFloat(rOuter - spokeHalfW), y: cy + dy * CGFloat(rOuter - spokeHalfW))
            let age = fmodf(stepHead - Float(i) + 8000.0, 8.0)
            let spokeFade = 1.0 + (0.16 - 1.0) * (age / 7.0)
            let col = SIMD4<Float>(baseCol.x, baseCol.y, baseCol.z, baseCol.w * spokeFade)
            addLine(from: a, to: b, widthPt: spokeWidth, color: col, cap: .round, opacity: opacity, clipPt: clipPt, layer: targetLayer)
        }
    }

    /// Emits a subpixel-antialiased analytical GPU circular progress ring (determinate sweep from 12 o'clock
    /// or smooth indeterminate spinning arc when `progress == nil` or `<= indeterminateThreshold`), with optional
    /// track, luminous glow, and centered stop square.
    func addProgressRing(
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
        let extPx = (radiusPt + strokeWidthPt * 0.5 + max(2.0, glowRadiusPt * 2.0)) * scale
        guard extPx.isFinite else { return }
        let resolvedColor = color ?? palette.accent
        let resolvedTrack = trackColor ?? SIMD4<Float>(
            palette.textPrimary.x,
            palette.textPrimary.y,
            palette.textPrimary.z,
            palette.isLight ? 0.14 : 0.22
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
                let t = time.isFinite ? time : 0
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

    /// Emits a normalized data sparkline inside `rectPt` using analytical GPU vector strokes
    /// with an optional soft vertical gradient area fill underneath.
    func addSparkline(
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

    /// Draggable macOS-style overlay scrollbar knob handle rendered directly on GPU.
    /// When `id` is supplied, registers `ScrollbarGeometry` on `RenderScene.scrollbars` for 1:1 drag scrubbing.
    func scrollbar(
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
}
