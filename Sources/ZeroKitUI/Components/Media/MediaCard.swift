import CoreGraphics
import Foundation
import Metal
@_spi(ZeroKitGPU) import ZeroKitCore
import simd

/// 3D Perspective Media Card recipe (`ZeroKitUI`), powered by Core's 8-slot instanced `CustomQuadPipeline`
/// and precompiled `ZeroKitUICompiledShaders` (zero extra render passes, 120 Hz batched).
public extension RenderContext {
    /// Resolves a smooth `[0, 1]` media fade-in progress from `loadedAt` while guarding against
    /// mixed clock epochs (`CACurrentMediaTime()` uptime vs `CFAbsoluteTimeGetCurrent()` since 2001).
    static func resolveMediaFade(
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

    /// Exact CPU mirror of `mediaCardVertex`'s 3D perspective tilt projection for overlaying badges/labels on tilted cards.
    static func projectCardLocalPoint(
        localNorm: SIMD2<Float>,
        cardRectPt: CGRect,
        liftScale: Float = 1.0,
        hoverAmount: Float = 0,
        tiltNorm: SIMD2<Float> = .zero,
        maxTiltRad: Float = 0.085
    ) -> CGPoint {
        let halfW = Float(cardRectPt.width * 0.5) * liftScale
        let halfH = Float(cardRectPt.height * 0.5) * liftScale
        let localX = (localNorm.x * 2.0 - 1.0) * halfW
        let localY = (localNorm.y * 2.0 - 1.0) * halfH

        let tiltX = -tiltNorm.y * maxTiltRad * hoverAmount
        let tiltY = tiltNorm.x * maxTiltRad * hoverAmount

        let cy = cosf(tiltY), sy = sinf(tiltY)
        let x1 = localX * cy
        let y1 = localY
        let z1 = -localX * sy

        let cx = cosf(tiltX), sx = sinf(tiltX)
        let x2 = x1
        let y2 = y1 * cx - z1 * sx
        let z2 = y1 * sx + z1 * cx

        let focal = max(max(halfW, halfH) * 5.2, 900.0)
        let clipW = max(focal - z2, 200.0) / focal
        return CGPoint(
            x: cardRectPt.midX + CGFloat(x2 / clipW),
            y: cardRectPt.midY + CGFloat(y2 / clipW)
        )
    }

    /// Emits a 3D perspective media card (Apple TV hover tilt, dual Gaussian shadow, RGBA or biplanar YCbCr 420v
    /// video, smooth `mediaFade`, optional shimmer, 9-tap Vogel-disk caption blur, reading scrim, specular gleam,
    /// and crisp hairline/selection ring) using `ZeroKitUI`'s precompiled 8-slot instanced `CustomQuadPipeline`.
    func addCard(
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

        let effRadius = styleTransform?.transformRadius(radiusPt, rectPt: rectPt) ?? radiusPt
        let cardBorder = styleTransform?.transformCardBorder(border, borderWidthPt: borderWidthPt)
            ?? (border: border, borderWidthPt: borderWidthPt)
        addCustomQuad(
            pipeline: ZeroKitUIPipelines.mediaCard,
            rectPt: rectPt,
            uvRect: uvRect,
            border: cardBorder.border,
            tint: tint,
            params0: SIMD4<Float>(effRadius * scale, cardBorder.borderWidthPt * scale, hoverAmount, opacity),
            params1: SIMD4<Float>(tiltNorm.x, tiltNorm.y, liftScale, shadowStrength),
            params2: SIMD4<Float>(mediaMode, resolvedMediaFade, proceduralSeed ?? 0, time),
            params3: SIMD4<Float>(captionBlurHeightPt * scale, scrimStrength, 0.0, scale),
            params4: SIMD4<Float>(videoFrame != nil ? 1.0 : 0.0, selectionRingWidthPt * scale, 0.0, maxTiltRad),
            rgbaTexture: rgbaTexture,
            videoYTexture: videoFrame?.yTexture,
            videoCbCrTexture: videoFrame?.cbCrTexture,
            retainedRefs: videoFrame?.retainedRefs ?? [],
            clipPt: clipPt,
            layer: resolvedLayer(layer, defaultLayer: .cards)
        )
    }
}
