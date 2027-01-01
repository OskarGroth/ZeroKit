#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ZeroKitCore

extension ZeroKitCanvasView {
    internal func stepOverlayScroller(dt: Float) -> Bool {
        let style = NSScroller.preferredScrollerStyle
        let hasScrollableContent: Bool = {
            guard let state = controller?.verticalScrollIndicatorState,
                  state.contentExtent > state.viewportExtent + 1.0,
                  bounds.height > 40 else { return false }
            return true
        }()
        let alwaysShow = (style == .legacy) && hasScrollableContent
        let targetAlpha: Float = hasScrollableContent && (alwaysShow || isScrollerVisible || isScrollerHovered || isDraggingScroller) ? 1.0 : 0.0
        let targetHover: Float = (isScrollerHovered || isDraggingScroller || alwaysShow) ? 1.0 : 0.0
        var animating = false

        if reduceMotion {
            if scrollerAlpha != targetAlpha { scrollerAlpha = targetAlpha; animating = true }
            if scrollerHoverProgress != targetHover { scrollerHoverProgress = targetHover; animating = true }
        } else {
            let alphaDur: Float = (targetAlpha > scrollerAlpha) ? 0.12 : 0.25
            let alphaStep = max(0.001, dt / alphaDur)
            if abs(scrollerAlpha - targetAlpha) > 0.002 {
                scrollerAlpha = max(0, min(1, scrollerAlpha + (targetAlpha > scrollerAlpha ? alphaStep : -alphaStep)))
                if abs(scrollerAlpha - targetAlpha) <= 0.002 { scrollerAlpha = targetAlpha }
                else { animating = true }
            } else {
                scrollerAlpha = targetAlpha
            }
            let hoverStep = max(0.001, dt / 0.14)
            if abs(scrollerHoverProgress - targetHover) > 0.002 {
                scrollerHoverProgress = max(0, min(1, scrollerHoverProgress + (targetHover > scrollerHoverProgress ? hoverStep : -hoverStep)))
                if abs(scrollerHoverProgress - targetHover) <= 0.002 { scrollerHoverProgress = targetHover }
                else { animating = true }
            } else {
                scrollerHoverProgress = targetHover
            }
        }
        return animating
    }

    internal func computeOverlayScrollerGeometry(isRTL: Bool) -> (track: CGRect, bgTrack: CGRect, knob: CGRect, hit: CGRect, maxOff: Float)? {
        guard let state = controller?.verticalScrollIndicatorState,
              state.contentExtent > state.viewportExtent + 1.0,
              bounds.height > 40 else {
            lastScrollerTrackRectPt = .zero
            lastScrollerKnobRectPt = .zero
            lastScrollerHitRectPt = .zero
            return nil
        }
        let topInset = max(safeAreaInsets.top, max(state.topInsetPt, controller?.minimumTopSafeAreaPt ?? 0))
        let bottomInset = max(0, state.bottomInsetPt)
        let trackH = max(24, bounds.height - topInset - bottomInset - 8)
        let trackY = topInset + 4
        let edgeMargin: CGFloat = 3.0
        let hoverT = CGFloat(scrollerHoverProgress)
        let knobW: CGFloat = 6.0 + 2.5 * hoverT
        let trackW: CGFloat = 14.0
        let hitW: CGFloat = 17.0

        let systemTrailing = isRTL ? safeAreaInsets.left : safeAreaInsets.right
        let safeTrailing = systemTrailing.isFinite ? max(0, systemTrailing) : 0
        let stateTrailing = state.trailingInsetPt.isFinite ? max(0, state.trailingInsetPt) : 0
        let trailingInset = min(max(0, bounds.width - hitW), max(safeTrailing, stateTrailing))

        let knobX: CGFloat = isRTL
            ? min(max(0, bounds.width - knobW), trailingInset + edgeMargin)
            : max(0, bounds.width - trailingInset - edgeMargin - knobW)
        let bgTrackX: CGFloat = isRTL
            ? min(max(0, bounds.width - trackW), trailingInset + 1.0)
            : max(0, bounds.width - trailingInset - trackW - 1.0)
        let hitX: CGFloat = isRTL
            ? min(max(0, bounds.width - hitW), trailingInset)
            : max(0, bounds.width - trailingInset - hitW)

        let trackRect = CGRect(x: knobX, y: trackY, width: knobW, height: trackH)
        let bgTrackRect = CGRect(x: bgTrackX, y: trackY - 2, width: trackW, height: trackH + 4)

        let maxOff = max(1.0, state.contentExtent - state.viewportExtent)
        let proportion = CGFloat(max(0.05, min(1.0, state.viewportExtent / state.contentExtent)))
        let fraction = CGFloat(max(0, min(1, state.offset / maxOff)))
        let knobH = max(32, min(trackH, trackH * proportion))
        let travel = max(0, trackH - knobH)
        let knobRect = CGRect(x: knobX, y: trackY + travel * fraction, width: knobW, height: knobH)

        let hitRect = CGRect(x: hitX, y: trackY - 2, width: hitW, height: trackH + 4)

        lastScrollerTrackRectPt = trackRect
        lastScrollerKnobRectPt = knobRect
        lastScrollerHitRectPt = hitRect
        return (trackRect, bgTrackRect, knobRect, hitRect, maxOff)
    }

    internal func drawPureMetalOverlayScroller(into ctx: RenderContext, isLightMode: Bool, isRTL: Bool) {
        guard let geom = computeOverlayScrollerGeometry(isRTL: isRTL) else { return }
        let style = NSScroller.preferredScrollerStyle
        let effectiveAlpha = (style == .legacy) ? 1.0 : scrollerAlpha
        guard effectiveAlpha > 0.005 else { return }

        let hoverT = scrollerHoverProgress
        ctx.withLayer(.overlay) {
            if hoverT > 0.01 || style == .legacy {
                let trackStrength = (style == .legacy) ? Float(1.0) : hoverT
                let trackFill = isLightMode
                    ? SIMD4<Float>(0.0, 0.0, 0.0, 0.055 * trackStrength * effectiveAlpha)
                    : SIMD4<Float>(1.0, 1.0, 1.0, 0.065 * trackStrength * effectiveAlpha)
                let trackBorder = isLightMode
                    ? SIMD4<Float>(0.0, 0.0, 0.0, 0.06 * trackStrength * effectiveAlpha)
                    : SIMD4<Float>(1.0, 1.0, 1.0, 0.07 * trackStrength * effectiveAlpha)
                ctx.addRect(geom.bgTrack, radiusPt: Float(geom.bgTrack.width * 0.5), fill: trackFill, border: trackBorder, borderWidthPt: 0.5, layer: .overlay)
            }
            let knobFillA: Float = isDraggingScroller ? 0.62 : (0.34 + 0.14 * hoverT)
            let knobFill = isLightMode
                ? SIMD4<Float>(0.0, 0.0, 0.0, (knobFillA + 0.02) * effectiveAlpha)
                : SIMD4<Float>(1.0, 1.0, 1.0, knobFillA * effectiveAlpha)
            let knobBorder = isLightMode
                ? SIMD4<Float>(1.0, 1.0, 1.0, 0.36 * effectiveAlpha)
                : SIMD4<Float>(0.0, 0.0, 0.0, 0.34 * effectiveAlpha)
            ctx.addRect(geom.knob, radiusPt: Float(geom.knob.width * 0.5), fill: knobFill, border: knobBorder, borderWidthPt: 0.5, layer: .overlay)
        }
    }

    internal func updateOverlayScrollerHover(at pt: CGPoint) -> Bool {
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        guard computeOverlayScrollerGeometry(isRTL: isRTL) != nil else {
            isScrollerHovered = false
            return false
        }
        let style = NSScroller.preferredScrollerStyle
        let canHit = (style == .legacy) || scrollerAlpha > 0.05 || isScrollerVisible || isDraggingScroller
        let over = canHit && lastScrollerHitRectPt.contains(pt)
        if over != isScrollerHovered {
            isScrollerHovered = over
            if over {
                scrollerFadeWorkItem?.cancel()
                isScrollerVisible = true
            } else {
                scheduleOverlayScrollerFadeIfNeeded()
            }
            requestRender()
        }
        return over
    }

    internal func scheduleOverlayScrollerFadeIfNeeded() {
        let style = NSScroller.preferredScrollerStyle
        guard style != .legacy, !isDraggingScroller, !isScrollerHovered else { return }
        scrollerFadeWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isDraggingScroller, !self.isScrollerHovered else { return }
            self.isScrollerVisible = false
            self.requestRender()
        }
        scrollerFadeWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    internal func syncOverlayScroller(flash: Bool) {
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        guard computeOverlayScrollerGeometry(isRTL: isRTL) != nil else {
            if isScrollerVisible || scrollerAlpha > 0.005 {
                isScrollerVisible = false
                scrollerAlpha = 0
                isScrollerHovered = false
                isDraggingScroller = false
            }
            return
        }
        let style = NSScroller.preferredScrollerStyle
        let alwaysShow = (style == .legacy)
        if alwaysShow || flash || isDraggingScroller || isScrollerHovered {
            let wasHidden = !isScrollerVisible
            isScrollerVisible = true
            if wasHidden || scrollerAlpha < 0.99 {
                requestRender()
            }
            if !alwaysShow {
                scrollerFadeWorkItem?.cancel()
                if !isDraggingScroller && !isScrollerHovered {
                    scheduleOverlayScrollerFadeIfNeeded()
                }
            }
        }
    }

    internal func handleOverlayScrollerMouseDown(at pt: CGPoint) -> Bool {
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        guard let geom = computeOverlayScrollerGeometry(isRTL: isRTL) else { return false }
        let style = NSScroller.preferredScrollerStyle
        let visible = (style == .legacy) || scrollerAlpha > 0.05 || isScrollerVisible
        guard visible && geom.hit.contains(pt) else { return false }

        isDraggingScroller = true
        isScrollerHovered = true
        isScrollerVisible = true
        scrollerFadeWorkItem?.cancel()
        if pt.y >= geom.knob.minY - 2 && pt.y <= geom.knob.maxY + 2 {
            scrollerDragGrabOffsetY = pt.y - geom.knob.minY
        } else {
            scrollerDragGrabOffsetY = geom.knob.height * 0.5
            scrubOverlayScroller(toPointY: pt.y, isRTL: isRTL)
        }
        requestRender(immediateWake: true)
        return true
    }

    internal func scrubOverlayScroller(toPointY pointY: CGFloat, isRTL: Bool) {
        guard let controller, let geom = computeOverlayScrollerGeometry(isRTL: isRTL) else { return }
        let travel = max(1.0, geom.track.height - geom.knob.height)
        let frac = Float(max(0.0, min(1.0, (pointY - geom.track.minY - scrollerDragGrabOffsetY) / travel)))
        controller.handleVerticalScrollIndicatorDrag(toOffset: frac * geom.maxOff, viewportPt: bounds.size)
        syncOverlayScroller(flash: true)
        requestRender(immediateWake: true)
    }
}
#endif
