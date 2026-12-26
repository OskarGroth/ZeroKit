import CoreGraphics
import Foundation
import simd

/// Platform-pure 2D infinite-canvas camera (world↔screen projection, cursor-anchored zoom,
/// inertia panning, 120 Hz spring fit-to-rect transitions, viewport culling & adaptive LOD grid spacing).
///
/// Coordinate convention (top-left origin):
/// `screenPt = (worldPt - originWorldPt) * zoom`
/// `worldPt  = originWorldPt + screenPt / zoom`
/// Compatibility alias for `CanvasCamera`.
public typealias ZeroKitCanvasCamera = CanvasCamera

public struct CanvasCamera: Sendable {
    public var originWorldPt: CGPoint
    public var zoom: Float
    public var minZoom: Float
    public var maxZoom: Float

    /// Inertial pan velocity in screen points per second.
    public private(set) var panVelocityScreenPt: SIMD2<Float> = .zero

    // Smooth critically-damped 120 Hz camera animation target (for fitToWorldRect / animated zoom)
    private var animActive: Bool = false
    private var springX: Spring1D
    private var springY: Spring1D
    private var springLogZoom: Spring1D

    public init(
        originWorldPt: CGPoint = .zero,
        zoom: Float = 1.0,
        minZoom: Float = 0.1,
        maxZoom: Float = 8.0
    ) {
        let safeMin = minZoom.isFinite ? max(0.01, minZoom) : 0.1
        let safeMax = maxZoom.isFinite ? max(safeMin, maxZoom) : max(safeMin, 8.0)
        let safeZoom = zoom.isFinite ? max(safeMin, min(safeMax, zoom)) : max(safeMin, min(safeMax, 1.0))
        let safeOrigin = (originWorldPt.x.isFinite && originWorldPt.y.isFinite) ? originWorldPt : .zero
        self.minZoom = safeMin
        self.maxZoom = safeMax
        self.originWorldPt = safeOrigin
        self.zoom = safeZoom
        self.springX = Spring1D.apple(response: 0.28, dampingFraction: 0.92, initial: 0, epsilon: 0.1)
        self.springY = Spring1D.apple(response: 0.28, dampingFraction: 0.92, initial: 0, epsilon: 0.1)
        self.springLogZoom = Spring1D.apple(response: 0.28, dampingFraction: 0.92, initial: 0, epsilon: 0.001)
        self.springX.positionD = Double(safeOrigin.x)
        self.springX.targetD = Double(safeOrigin.x)
        self.springY.positionD = Double(safeOrigin.y)
        self.springY.targetD = Double(safeOrigin.y)
        let lz = log2(Double(safeZoom))
        self.springLogZoom.positionD = lz
        self.springLogZoom.targetD = lz
    }

    public var isAnimating: Bool {
        animActive || length(panVelocityScreenPt) > 4.0
    }

    @inline(__always)
    private var safeZoomD: Double {
        let lo = minZoom.isFinite ? max(0.01, Double(minZoom)) : 0.01
        let hi = maxZoom.isFinite ? max(lo, Double(maxZoom)) : max(lo, 8.0)
        let z = zoom.isFinite ? Double(zoom) : 1.0
        return max(lo, min(hi, z))
    }

    // MARK: - World <-> Screen Projection

    @inline(__always)
    public func worldToScreen(_ worldPt: CGPoint) -> CGPoint {
        let z = CGFloat(safeZoomD)
        return CGPoint(
            x: (worldPt.x - originWorldPt.x) * z,
            y: (worldPt.y - originWorldPt.y) * z
        )
    }

    @inline(__always)
    public func screenToWorld(_ screenPt: CGPoint) -> CGPoint {
        let invZ = 1.0 / CGFloat(safeZoomD)
        return CGPoint(
            x: originWorldPt.x + screenPt.x * invZ,
            y: originWorldPt.y + screenPt.y * invZ
        )
    }

    @inline(__always)
    public func worldToScreen(_ worldRect: CGRect) -> CGRect {
        let o = worldToScreen(worldRect.origin)
        let z = CGFloat(safeZoomD)
        return CGRect(x: o.x, y: o.y, width: worldRect.width * z, height: worldRect.height * z)
    }

    @inline(__always)
    public func screenToWorld(_ screenRect: CGRect) -> CGRect {
        let o = screenToWorld(screenRect.origin)
        let invZ = 1.0 / CGFloat(safeZoomD)
        return CGRect(x: o.x, y: o.y, width: screenRect.width * invZ, height: screenRect.height * invZ)
    }

    /// Visible rectangle in world coordinates (with optional screen-space `overscanPt`), for O(1) viewport culling.
    public func visibleWorldRect(viewportPt: CGSize, overscanPt: CGFloat = 0) -> CGRect {
        let pad = overscanPt.isFinite ? max(0, overscanPt) : 0
        let vw = viewportPt.width.isFinite ? max(0, viewportPt.width) : 0
        let vh = viewportPt.height.isFinite ? max(0, viewportPt.height) : 0
        let screenR = CGRect(
            x: -pad,
            y: -pad,
            width: vw + pad * 2,
            height: vh + pad * 2
        )
        return screenToWorld(screenR)
    }

    // MARK: - Pan & Focal-Point Anchored Zoom

    /// Pans the camera by a screen-point delta (dragging right moves the world right, decreasing `originWorldPt.x`).
    public mutating func pan(byScreenDelta delta: CGPoint) {
        guard delta.x.isFinite && delta.y.isFinite else { return }
        let invZ = 1.0 / CGFloat(safeZoomD)
        let nextX = originWorldPt.x - delta.x * invZ
        let nextY = originWorldPt.y - delta.y * invZ
        guard nextX.isFinite && nextY.isFinite else { return }
        animActive = false
        panVelocityScreenPt = .zero
        originWorldPt = CGPoint(x: nextX, y: nextY)
    }

    /// Hands off drag release velocity (in screen pt/s) for smooth inertial coasting.
    public mutating func endPan(velocityScreenPtPerSec vel: SIMD2<Float>) {
        animActive = false
        guard vel.x.isFinite && vel.y.isFinite else {
            panVelocityScreenPt = .zero
            return
        }
        let spd = length(vel)
        if !spd.isFinite || spd < 25 {
            panVelocityScreenPt = .zero
        } else {
            let cap: Float = 6000
            panVelocityScreenPt = spd > cap ? (vel / spd) * cap : vel
        }
    }

    public mutating func stopMotion() {
        animActive = false
        panVelocityScreenPt = .zero
    }

    /// Multiplies zoom by `factor` while keeping the exact world point beneath `pivotScreenPt` stationary (zero drift).
    public mutating func zoom(by factor: Float, aroundScreenPt pivotScreenPt: CGPoint) {
        guard factor.isFinite && factor > 0 else { return }
        let nextZ = Float(safeZoomD * Double(factor))
        guard nextZ.isFinite && nextZ > 0 else { return }
        setZoom(nextZ, aroundScreenPt: pivotScreenPt, animated: false)
    }

    /// Sets zoom to `targetZoom` anchored around `pivotScreenPt`.
    public mutating func setZoom(
        _ targetZoom: Float,
        aroundScreenPt pivotScreenPt: CGPoint,
        animated: Bool = false
    ) {
        guard targetZoom.isFinite && targetZoom > 0,
              pivotScreenPt.x.isFinite && pivotScreenPt.y.isFinite else { return }
        let lo = minZoom.isFinite ? max(0.01, minZoom) : 0.01
        let hi = maxZoom.isFinite ? max(lo, maxZoom) : max(lo, 8.0)
        let clamped = max(lo, min(hi, targetZoom))
        let anchorWorld = screenToWorld(pivotScreenPt)
        let newOrigin = CGPoint(
            x: anchorWorld.x - pivotScreenPt.x / CGFloat(clamped),
            y: anchorWorld.y - pivotScreenPt.y / CGFloat(clamped)
        )
        guard newOrigin.x.isFinite && newOrigin.y.isFinite else { return }
        if animated {
            animateTo(originWorldPt: newOrigin, zoom: clamped)
        } else {
            animActive = false
            panVelocityScreenPt = .zero
            zoom = clamped
            originWorldPt = newOrigin
        }
    }

    /// Fits `worldRect` cleanly inside `viewportPt` with `paddingPt` screen-space margin.
    public mutating func fitToWorldRect(
        _ worldRect: CGRect,
        viewportPt: CGSize,
        paddingPt: CGFloat = 48,
        animated: Bool = true
    ) {
        guard !worldRect.isNull, !worldRect.isEmpty,
              worldRect.origin.x.isFinite, worldRect.origin.y.isFinite,
              worldRect.size.width.isFinite, worldRect.size.height.isFinite,
              viewportPt.width.isFinite, viewportPt.height.isFinite,
              viewportPt.width > 1, viewportPt.height > 1 else { return }
        let pad = paddingPt.isFinite ? max(0, paddingPt) : 0
        let availW = max(16, viewportPt.width - pad * 2)
        let availH = max(16, viewportPt.height - pad * 2)
        let fitZD = min(Double(availW) / max(1.0, Double(worldRect.width)), Double(availH) / max(1.0, Double(worldRect.height)))
        guard fitZD.isFinite && fitZD > 0 else { return }
        let lo = minZoom.isFinite ? max(0.01, minZoom) : 0.01
        let hi = maxZoom.isFinite ? max(lo, maxZoom) : max(lo, 8.0)
        let clampedZ = max(lo, min(hi, Float(fitZD)))
        let targetOrigin = CGPoint(
            x: worldRect.midX - (viewportPt.width * 0.5) / CGFloat(clampedZ),
            y: worldRect.midY - (viewportPt.height * 0.5) / CGFloat(clampedZ)
        )
        guard targetOrigin.x.isFinite && targetOrigin.y.isFinite else { return }
        if animated {
            animateTo(originWorldPt: targetOrigin, zoom: clampedZ)
        } else {
            animActive = false
            panVelocityScreenPt = .zero
            zoom = clampedZ
            originWorldPt = targetOrigin
        }
    }

    public mutating func animateTo(originWorldPt targetOrigin: CGPoint, zoom targetZoom: Float) {
        guard targetOrigin.x.isFinite && targetOrigin.y.isFinite,
              originWorldPt.x.isFinite && originWorldPt.y.isFinite,
              targetZoom.isFinite && targetZoom > 0 else { return }
        let lo = minZoom.isFinite ? max(0.01, minZoom) : 0.01
        let hi = maxZoom.isFinite ? max(lo, maxZoom) : max(lo, 8.0)
        let clampedZ = max(lo, min(hi, targetZoom))
        let startLogZ = log2(safeZoomD)
        let targetLogZ = log2(Double(clampedZ))
        guard startLogZ.isFinite && targetLogZ.isFinite else { return }

        panVelocityScreenPt = .zero
        springX.positionD = Double(originWorldPt.x)
        springX.velocityD = 0
        springX.targetD = Double(targetOrigin.x)

        springY.positionD = Double(originWorldPt.y)
        springY.velocityD = 0
        springY.targetD = Double(targetOrigin.y)

        springLogZoom.positionD = startLogZ
        springLogZoom.velocityD = 0
        springLogZoom.targetD = targetLogZ

        animActive = true
    }

    /// Computes a power-of-2 world grid spacing whose on-screen pitch stays `>= minScreenStepPt`
    /// so dot/line grids remain crisp across extreme zoom ranges (`0.1×` to `8×`).
    public func adaptiveGridStep(baseWorldStep: CGFloat = 32, minScreenStepPt: CGFloat = 18) -> CGFloat {
        var step = baseWorldStep.isFinite ? max(1, baseWorldStep) : 32
        let minStep = minScreenStepPt.isFinite ? max(2, minScreenStepPt) : 18
        let z = CGFloat(safeZoomD)
        var guardIter = 0
        while step * z < minStep && guardIter < 16 {
            step *= 2
            guardIter += 1
        }
        while step * z > minStep * 4 && step > 4 && guardIter < 32 {
            step *= 0.5
            guardIter += 1
        }
        return step
    }

    /// Steps inertia pan and camera spring transitions at 120 Hz. Returns `true` if another frame is needed.
    @discardableResult
    public mutating func step(dt rawDT: Float, reduceMotion: Bool = false) -> Bool {
        let dt = rawDT.isFinite ? max(1.0 / 240.0, min(1.0 / 20.0, rawDT)) : (1.0 / 120.0)
        let lo = minZoom.isFinite ? max(0.01, minZoom) : 0.01
        let hi = maxZoom.isFinite ? max(lo, maxZoom) : max(lo, 8.0)

        if animActive {
            guard springX.positionD.isFinite, springX.targetD.isFinite,
                  springY.positionD.isFinite, springY.targetD.isFinite,
                  springLogZoom.positionD.isFinite, springLogZoom.targetD.isFinite else {
                stopMotion()
                return false
            }
            if reduceMotion {
                springX.positionD = springX.targetD
                springX.velocityD = 0
                springY.positionD = springY.targetD
                springY.velocityD = 0
                springLogZoom.positionD = springLogZoom.targetD
                springLogZoom.velocityD = 0
                originWorldPt = CGPoint(x: springX.positionD, y: springY.positionD)
                zoom = max(lo, min(hi, Float(pow(2.0, springLogZoom.positionD))))
                animActive = false
                return false
            }
            let a = springX.step(dt: dt)
            let b = springY.step(dt: dt)
            let c = springLogZoom.step(dt: dt)
            guard springX.positionD.isFinite, springY.positionD.isFinite, springLogZoom.positionD.isFinite else {
                stopMotion()
                return false
            }
            originWorldPt = CGPoint(x: springX.positionD, y: springY.positionD)
            zoom = max(lo, min(hi, Float(pow(2.0, springLogZoom.positionD))))
            if !a && !b && !c {
                originWorldPt = CGPoint(x: springX.targetD, y: springY.targetD)
                zoom = max(lo, min(hi, Float(pow(2.0, springLogZoom.targetD))))
                animActive = false
                return false
            }
            return true
        }

        let spd = length(panVelocityScreenPt)
        if spd.isFinite && spd > 4.0 {
            if reduceMotion {
                panVelocityScreenPt = .zero
                return false
            }
            let invZ = 1.0 / safeZoomD
            let nextX = originWorldPt.x - CGFloat(Double(panVelocityScreenPt.x) * Double(dt) * invZ)
            let nextY = originWorldPt.y - CGFloat(Double(panVelocityScreenPt.y) * Double(dt) * invZ)
            if nextX.isFinite && nextY.isFinite {
                originWorldPt = CGPoint(x: nextX, y: nextY)
            } else {
                panVelocityScreenPt = .zero
                return false
            }
            panVelocityScreenPt *= expf(-6.8 * dt)
            if !length(panVelocityScreenPt).isFinite || length(panVelocityScreenPt) <= 4.0 {
                panVelocityScreenPt = .zero
                return false
            }
            return true
        }

        panVelocityScreenPt = .zero
        return false
    }
}
