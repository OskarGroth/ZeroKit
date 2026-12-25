import CoreGraphics
import Foundation
import simd

/// Live 120 Hz morphed geometry snapshot produced by `ZeroKitMorphGroup`.
public struct ZeroKitMorphedFrame: Equatable, Sendable {
    public let rect: CGRect
    public let radiusPt: Float
    public let opacity: Float

    public init(rect: CGRect, radiusPt: Float, opacity: Float) {
        self.rect = rect
        self.radiusPt = radiusPt
        self.opacity = opacity
    }
}

/// First-class 120 Hz shared-element morphing controller.
///
/// Tracks named visual identities (`id: String`) across layout/route transitions with independent
/// critically-damped `Spring1D` channels for `(x, y, width, height, radius, opacity)` — delivering
/// silky 120 Hz card-to-lightbox, tab-pill, and inspector-drawer morphs with zero view-tree identity bugs.
public final class ZeroKitMorphGroup {
    private struct Track {
        var x: Spring1D
        var y: Spring1D
        var w: Spring1D
        var h: Spring1D
        var r: Spring1D
        var a: Spring1D
        var lastTouchedFrame: UInt64
    }

    public var response: Float
    public var dampingFraction: Float
    private var tracks: [String: Track] = [:]
    private var frameCounter: UInt64 = 0

    public init(response: Float = 0.28, dampingFraction: Float = 0.88) {
        self.response = max(0.05, response)
        self.dampingFraction = max(0.2, dampingFraction)
    }

    /// Marks the beginning of a frame so stale unused IDs can be pruned cleanly.
    public func beginFrame() {
        frameCounter &+= 1
    }

    /// Resolves the live morphed geometry for `id`, smoothly springing toward `(targetRect, targetRadiusPt, targetOpacity)`.
    /// On the first frame `id` is seen, it snaps immediately (or seeds from `fromID` for cross-element handoff!).
    public func resolve(
        id: String,
        targetRect: CGRect,
        targetRadiusPt: Float = 12,
        targetOpacity: Float = 1.0,
        seedFrom fromID: String? = nil,
        reduceMotion: Bool = false
    ) -> ZeroKitMorphedFrame {
        let tx = Float(targetRect.origin.x)
        let ty = Float(targetRect.origin.y)
        let tw = Float(max(0, targetRect.width))
        let th = Float(max(0, targetRect.height))

        if var t = tracks[id] {
            t.x.target = tx
            t.y.target = ty
            t.w.target = tw
            t.h.target = th
            t.r.target = targetRadiusPt
            t.a.target = targetOpacity
            if reduceMotion {
                t.x.snap(to: tx)
                t.y.snap(to: ty)
                t.w.snap(to: tw)
                t.h.snap(to: th)
                t.r.snap(to: targetRadiusPt)
                t.a.snap(to: targetOpacity)
            }
            t.lastTouchedFrame = frameCounter
            tracks[id] = t
            return ZeroKitMorphedFrame(
                rect: CGRect(x: CGFloat(t.x.value), y: CGFloat(t.y.value), width: CGFloat(max(0, t.w.value)), height: CGFloat(max(0, t.h.value))),
                radiusPt: max(0, t.r.value),
                opacity: max(0, min(1, t.a.value))
            )
        }

        let seed = fromID.flatMap { tracks[$0] }
        let ix = seed?.x.value ?? tx
        let iy = seed?.y.value ?? ty
        let iw = seed?.w.value ?? tw
        let ih = seed?.h.value ?? th
        let ir = seed?.r.value ?? targetRadiusPt
        let ia = seed?.a.value ?? targetOpacity

        var t = Track(
            x: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: ix, epsilon: 0.08),
            y: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: iy, epsilon: 0.08),
            w: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: iw, epsilon: 0.08),
            h: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: ih, epsilon: 0.08),
            r: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: ir, epsilon: 0.05),
            a: Spring1D.apple(response: response, dampingFraction: dampingFraction, initial: ia, epsilon: 0.004),
            lastTouchedFrame: frameCounter
        )
        t.x.target = tx
        t.y.target = ty
        t.w.target = tw
        t.h.target = th
        t.r.target = targetRadiusPt
        t.a.target = targetOpacity
        if reduceMotion {
            t.x.snap(to: tx)
            t.y.snap(to: ty)
            t.w.snap(to: tw)
            t.h.snap(to: th)
            t.r.snap(to: targetRadiusPt)
            t.a.snap(to: targetOpacity)
        }
        tracks[id] = t
        return ZeroKitMorphedFrame(
            rect: CGRect(x: CGFloat(t.x.value), y: CGFloat(t.y.value), width: CGFloat(max(0, t.w.value)), height: CGFloat(max(0, t.h.value))),
            radiusPt: max(0, t.r.value),
            opacity: max(0, min(1, t.a.value))
        )
    }

    /// Snaps `id` directly to `rect` without springing (e.g. during window resize or initial mount).
    public func snap(id: String, to rect: CGRect, radiusPt: Float = 12, opacity: Float = 1.0) {
        _ = resolve(id: id, targetRect: rect, targetRadiusPt: radiusPt, targetOpacity: opacity, reduceMotion: true)
    }

    /// Advances all tracked morph springs by `dt`. Returns `true` if any track is still animating.
    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        var anyMoving = false
        for key in Array(tracks.keys) {
            guard var t = tracks[key] else { continue }
            if reduceMotion {
                t.x.snap(to: t.x.target)
                t.y.snap(to: t.y.target)
                t.w.snap(to: t.w.target)
                t.h.snap(to: t.h.target)
                t.r.snap(to: t.r.target)
                t.a.snap(to: t.a.target)
            } else {
                let m0 = t.x.step(dt: dt)
                let m1 = t.y.step(dt: dt)
                let m2 = t.w.step(dt: dt)
                let m3 = t.h.step(dt: dt)
                let m4 = t.r.step(dt: dt)
                let m5 = t.a.step(dt: dt)
                if m0 || m1 || m2 || m3 || m4 || m5 { anyMoving = true }
            }
            tracks[key] = t
        }
        return anyMoving
    }

    /// Removes tracks that haven't been resolved within `staleFrameBudget` frames.
    public func pruneUnused(staleFrameBudget: UInt64 = 120) {
        guard frameCounter > staleFrameBudget else { return }
        let cutoff = frameCounter - staleFrameBudget
        tracks = tracks.filter { $0.value.lastTouchedFrame >= cutoff }
    }

    /// Removes a single tracked identity so the next `resolve(id:seedFrom:)` cleanly re-seeds from its new origin.
    public func remove(id: String) {
        tracks.removeValue(forKey: id)
    }

    public func reset() {
        tracks.removeAll(keepingCapacity: true)
    }
}

/// High-level ergonomic API for ZeroKit's GPU N-Body Liquid Glass SDF Fusion Field (Mode 10).
///
/// Lets any app fuse up to 10 live capsules/pills/orbs into a single continuous optical Liquid Glass
/// surface with smooth polynomial `smin` meniscus refraction and interactive traveling capillary ripples —
/// an optical capability impossible in Core Animation / AppKit / SwiftUI.
public final class LiquidGlassMorphField {
    private struct Ripple {
        var centerPt: SIMD2<Float>
        var age: Float
        var amplitude: Float
    }

    public var smoothKPt: Float
    public var frost: Float
    private var shapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)] = []
    private var unionBounds: CGRect = .null
    private var ripples: [Ripple] = []

    public var isAnimating: Bool { !ripples.isEmpty }
    public var shapeCount: Int { shapes.count }

    public init(smoothKPt: Float = 26.0, frost: Float = 0.72) {
        self.smoothKPt = smoothKPt
        self.frost = frost
    }

    /// Clears shapes for the current frame while preserving active traveling capillary ripples.
    public func beginFrame(smoothKPt: Float? = nil, frost: Float? = nil) {
        if let k = smoothKPt { self.smoothKPt = k }
        if let f = frost { self.frost = f }
        shapes.removeAll(keepingCapacity: true)
        unionBounds = .null
    }

    /// Adds a rounded capsule or pill (up to 10 per field) that smoothly melts into nearby capsules.
    public func addCapsule(_ rect: CGRect, radiusPt: Float? = nil, angleRad: Float = 0) {
        guard shapes.count < 10, rect.width > 1, rect.height > 1 else { return }
        let r = radiusPt ?? Float(min(rect.width, rect.height) * 0.5)
        let center = SIMD2<Float>(Float(rect.midX), Float(rect.midY))
        let half = SIMD2<Float>(Float(rect.width * 0.5), Float(rect.height * 0.5))
        shapes.append((centerPt: center, halfSizePt: half, radiusPt: r, angleRad: angleRad))
        let boundsRect: CGRect
        if abs(angleRad) > 1e-4 {
            let ca = CGFloat(abs(cosf(angleRad)))
            let sa = CGFloat(abs(sinf(angleRad)))
            let extW = rect.width * 0.5 * ca + rect.height * 0.5 * sa
            let extH = rect.width * 0.5 * sa + rect.height * 0.5 * ca
            boundsRect = CGRect(x: rect.midX - extW, y: rect.midY - extH, width: extW * 2, height: extH * 2)
        } else {
            boundsRect = rect
        }
        unionBounds = unionBounds.isNull ? boundsRect : unionBounds.union(boundsRect)
    }

    /// Triggers a traveling capillary refraction ripple across the fused Liquid Glass surface.
    public func triggerRipple(at pointPt: CGPoint, amplitude: Float = 1.0) {
        let r = Ripple(
            centerPt: SIMD2<Float>(Float(pointPt.x), Float(pointPt.y)),
            age: 0,
            amplitude: max(0.05, min(2.0, amplitude))
        )
        if ripples.count >= 3 {
            ripples.removeFirst()
        }
        ripples.append(r)
    }

    /// Advances active capillary ripples by `dt`. Returns `true` while ripples are propagating.
    @discardableResult
    public func step(dt: Float, reduceMotion: Bool = false) -> Bool {
        if reduceMotion {
            ripples.removeAll(keepingCapacity: true)
            return false
        }
        guard !ripples.isEmpty else { return false }
        let stepDt = max(0, min(0.05, dt))
        for i in ripples.indices {
            ripples[i].age += stepDt
        }
        ripples.removeAll { $0.age >= 1.75 }
        return !ripples.isEmpty
    }

    /// Emits the fused N-body Liquid Glass SDF field into `ctx` in a single Metal quad draw.
    public func draw(
        into ctx: RenderContext,
        boundsPt: CGRect? = nil,
        edrSpecularBoost: Float = 0.0,
        opacity: Float = 1.0,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome
    ) {
        guard !shapes.isEmpty else { return }
        // Mode 10 renders a downward-offset (+9pt) soft SDF drop shadow fading out to +22pt (31pt below shapes),
        // plus meniscus bulge from smoothKPt; use asymmetric padding so bottom drop shadows never clip.
        let padX = CGFloat(max(30.0, smoothKPt * 1.25))
        let padTop = CGFloat(max(26.0, smoothKPt * 1.15))
        let padBottom = CGFloat(max(40.0, smoothKPt * 1.25 + 16.0))
        let autoBounds = CGRect(
            x: unionBounds.minX - padX,
            y: unionBounds.minY - padTop,
            width: unionBounds.width + padX * 2,
            height: unionBounds.height + padTop + padBottom
        )
        let targetBounds = boundsPt ?? autoBounds
        guard !targetBounds.isNull, targetBounds.width > 2, targetBounds.height > 2 else { return }
        let packedRipples = ripples.map { (centerPt: $0.centerPt, age: $0.age, amplitude: $0.amplitude) }
        ctx.addLiquidField(
            boundsPt: targetBounds,
            shapes: shapes,
            smoothKPt: smoothKPt,
            frost: frost,
            ripples: packedRipples,
            edrSpecularBoost: edrSpecularBoost,
            opacity: opacity,
            clipPt: clipPt,
            layer: layer
        )
    }
}
