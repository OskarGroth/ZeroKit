#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Metal
import QuartzCore
import ZeroKitCore

extension ZeroKitCanvasView {
    /// Unified scene-population path shared by live `renderSingleFrame`, `captureHeadlessSnapshot`,
    /// and `captureHeadlessTexture` so live and headless frames never diverge.
    internal func populateRenderContext(
        _ ctx: RenderContext,
        controller ctrl: ZeroKitPageController?,
        viewportPt size: CGSize,
        scale: Float,
        time: Float,
        isRTL: Bool,
        useTextScaleOverride: Bool,
        markOffscreenForPublisher: Bool,
        includeEDRHeadroom: Bool
    ) {
        let topSafe = max(safeAreaInsets.top, ctrl?.minimumTopSafeAreaPt ?? 0)
        let systemTextScale = Float(max(0.85, min(1.85, NSFont.preferredFont(forTextStyle: .body).pointSize / 13.0)))
        let textScale = useTextScaleOverride
            ? (textScaleOverride.map { max(0.5, min(2.5, $0)) } ?? systemTextScale)
            : systemTextScale
        let sysAccent: SIMD4<Float>? = followSystemAccent ? readSystemAccentColor() : nil
        let lumaState = resolvedBehindWindowLumaState()
        ctx.followSystemAccent = followSystemAccent
        ctx.beginFrame(
            viewportPt: size,
            scale: scale,
            isLightMode: isLightMode,
            time: time,
            isRTL: isRTL,
            leadingSafeAreaPt: effectiveLeadingSafeAreaPt,
            trailingSafeAreaPt: effectiveTrailingSafeAreaPt,
            topSafeAreaPt: topSafe,
            isWindowKey: window?.isKeyWindow ?? true,
            textScale: textScale,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion,
            glassTintAmount: glassTintAmount,
            behindWindowLuma: lumaState.luma,
            adaptiveGlassIsLight: lumaState.isLight,
            systemAccentColor: sysAccent,
            pressedElementID: pressedElementID,
            pointerPositionPt: pointerPt,
            edrHeadroom: includeEDRHeadroom ? resolvedDisplayEDRHeadroom() : 1.0
        )
        ctx.activeModalMinZOrder = activeModalMinZOrder
        if markOffscreenForPublisher && sharedBackdropPublisher != nil {
            ctx.requiresOffscreenSceneTexture = true
        }
        if let src = sharedBackdropSource,
           src !== sharedBackdropPublisher,
           let tex = src.texture,
           src.deviceRegistryID == compositor.device.registryID,
           src.validSizePx.x > 1, src.validSizePx.y > 1 {
            ctx.externalGlassBackdropTexture = tex
            ctx.externalGlassBackdropSizePx = src.validSizePx
            ctx.externalGlassBackdropOffsetPx = src.consumerOffsetPx(consumerFrameInWindowPt: convert(bounds, to: nil))
            ctx.externalGlassBackdropScale = src.scale
        }
        ctrl?.buildScene(
            ctx: ctx,
            viewportPt: size,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hoveredElementID,
            focusedID: visibleFocusedElementID,
            pointerPt: pointerPt
        )
        if !ctx.didConfigureScrollEdgeEffect, let scrollY = ctrl?.topScrollEdgeScrollOffsetY {
            ctx.configureTopScrollEdgeEffect(
                scrollOffsetY: scrollY,
                barHeightPt: ctrl?.topScrollEdgeBarHeightPt ?? 52
            )
        }
        drawPureMetalOverlayScroller(into: ctx, isLightMode: isLightMode, isRTL: isRTL)
        if let menu = activeContextMenu {
            menu.draw(
                into: ctx,
                viewportPt: size,
                transparentOverlayBackdrop: behindWindowMode == .transparentOverlay
            )
        }
    }

    /// Headless deterministic snapshot of the current controller at the current viewport & scale.
    public func captureHeadlessSnapshot(scaleOverride: Float? = nil, timeOverride: Float? = nil) throws -> (image: CGImage, scene: RenderScene, metrics: PerfMetrics) {
        guard !isRenderingFrame, !compositor.isEncodingFrameGraph else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        isRenderingFrame = true
        defer { isRenderingFrame = false }
        let scale = scaleOverride ?? currentBackingScale()
        let size = bounds.width > 10 ? bounds.size : CGSize(width: 1280, height: 820)
        guard scale.isFinite, scale >= 0.5, scale <= 4.0,
              size.width.isFinite, size.height.isFinite,
              size.width >= 1, size.height >= 1,
              size.width <= 8192, size.height <= 8192,
              size.width * CGFloat(scale) <= 16384,
              size.height * CGFloat(scale) <= 16384 else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        let now = CACurrentMediaTime()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame(now: now)
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        populateRenderContext(
            renderContext,
            controller: controller,
            viewportPt: size,
            scale: scale,
            time: timeOverride ?? Float(now - startTime),
            isRTL: isRTL,
            useTextScaleOverride: true,
            markOffscreenForPublisher: true,
            includeEDRHeadroom: false
        )
        let scene = recordSceneSensitivity(renderContext.finishScene())
        renderContext.releaseFrameResources()
        lastScene = scene
        sceneGeneration &+= 1
        syncCaretBlinkTimer()
        let prevBackdropCopyEncoded = backdropCopyEncodedInCurrentFrame
        backdropCopyEncodedInCurrentFrame = false
        let (img, metrics): (CGImage, PerfMetrics)
        let didEncodeBackdropCopy: Bool
        do {
            (img, metrics) = try compositor.encodeOffscreen(scene: scene)
            didEncodeBackdropCopy = backdropCopyEncodedInCurrentFrame
            backdropCopyEncodedInCurrentFrame = prevBackdropCopyEncoded
        } catch {
            backdropCopyEncodedInCurrentFrame = prevBackdropCopyEncoded
            sharedBackdropPublisher?.clear()
            throw error
        }
        if didEncodeBackdropCopy, let pub = sharedBackdropPublisher {
            pub.publish(widthPx: img.width, heightPx: img.height, scale: scale, publisherFrameInWindowPt: convert(bounds, to: nil))
        }
        return (img, scene, metrics)
    }

    /// Headless full-scene GPU-only offscreen render returning an `MTLTexture` without CPU readback.
    public func captureHeadlessTexture(
        scaleOverride: Float? = nil,
        timeOverride: Float? = nil,
        pixelFormat: MTLPixelFormat? = nil,
        waitUntilCompleted: Bool = false
    ) -> MTLTexture? {
        guard let ctrl = controller, !isRenderingFrame, !compositor.isEncodingFrameGraph else { return nil }
        isRenderingFrame = true
        defer { isRenderingFrame = false }
        let rawScale = scaleOverride ?? currentBackingScale()
        guard rawScale.isFinite, rawScale > 0 else { return nil }
        let scale = max(1.0, min(8.0, rawScale))
        let size = bounds.width > 10 ? bounds.size : CGSize(width: 1280, height: 820)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let rawPxW = (Float(size.width) * scale).rounded()
        let rawPxH = (Float(size.height) * scale).rounded()
        guard rawPxW.isFinite, rawPxH.isFinite, rawPxW >= 1, rawPxH >= 1, rawPxW <= 16384, rawPxH <= 16384 else { return nil }
        let pxW = max(4, Int(rawPxW))
        let pxH = max(4, Int(rawPxH))
        let fmt = pixelFormat ?? (enableEDR ? .rgba16Float : .bgra8Unorm)
        guard fmt == .bgra8Unorm || fmt == .rgba16Float else { return nil }
        let shouldRestoreIdle = isIdleSuspended
            || window == nil
            || isHiddenOrHasHiddenAncestor
            || (window?.isMiniaturized == true)
            || (window?.occlusionState.contains(.visible) == false)
        let now = CACurrentMediaTime()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame(now: now)
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let tempCtx = RenderContext(atlas: compositor.atlas)
        tempCtx.copyExtensionStorage(from: renderContext)
        populateRenderContext(
            tempCtx,
            controller: ctrl,
            viewportPt: size,
            scale: scale,
            time: timeOverride ?? Float(now - startTime),
            isRTL: isRTL,
            useTextScaleOverride: true,
            markOffscreenForPublisher: false,
            includeEDRHeadroom: true
        )
        let scene = tempCtx.finishScene()
        tempCtx.releaseFrameResources()
        let result = compositor.encodeOffscreenTexture(
            scene: scene,
            widthPx: pxW,
            heightPx: pxH,
            pixelFormat: fmt,
            waitUntilCompleted: waitUntilCompleted,
            isolateFromLiveCanvas: true
        )?.texture
        if shouldRestoreIdle {
            compositor.enterIdleMemoryReclaim()
        }
        return result
    }

    /// Testable helper to inject a synthesized scene for Accessibility / hit-test verification.
    public func installSceneForTesting(_ scene: RenderScene) {
        lastScene = recordSceneSensitivity(scene)
        sceneGeneration &+= 1
    }

    /// Deterministically advances host springs, active context menu, and overlay scroller (for headless tests).
    public func stepAnimationsForTesting(dt: Float = 1.0 / 60.0) {
        _ = leadingSafeAreaSpring.step(dt: dt)
        _ = activeContextMenu?.step(dt: dt, reduceMotion: reduceMotion)
        if activeContextMenu?.isFinishedClosing == true {
            activeContextMenu = nil
        }
        _ = stepOverlayScroller(dt: dt)
    }
}
#endif
