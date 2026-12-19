import CoreGraphics
import Foundation
import QuartzCore
import ZeroKitCore
import simd

/// Live-Component Full-Screen Desktop Shatter Physics Engine.
///
/// Unlike a static screenshot split into tiles, every real ZeroKit UI component (Brand pill,
/// 7-tab Navigation Bar, Utility Cluster, Motion sub-tabs, Shatter buttons, live FPS Telemetry
/// footer, Details pill, macOS traffic lights) detaches as an independent 2D rigid body while
/// remaining **100% live, clickable, and draggable** via `RenderContext.withRigidBody(...)`!
/// Meanwhile, the window's own backing surface shatters into beveled squares that cascade down
/// across the transparent full-screen macOS desktop overlay and bounce along the bottom floor.
@MainActor
public final class WindowShatterEngine {
    public enum Phase: Equatable, Sendable {
        case intact
        case shattered
        case reforming
    }

    public struct LiveBody: Sendable {
        public let id: String
        public var homeRectPt: CGRect
        public var offset: SIMD2<Float> = .zero
        public var vel: SIMD2<Float> = .zero
        public var angle: Float = 0
        public var omega: Float = 0
        public var delay: Float = 0
        public var settledOnFloor: Bool = false
    }

    public struct BackingSquare: Sendable {
        public var homeX: Float
        public var homeY: Float
        public var w: Float
        public var h: Float
        public var x: Float
        public var y: Float
        public var vx: Float = 0
        public var vy: Float = 0
        public var angle: Float = 0
        public var omega: Float = 0
        public var delay: Float = 0
        public var row: Int
        public var col: Int
    }

    public struct TrafficMarble: Sendable {
        public let id: String
        public let color: SIMD4<Float>
        public var homeX: Float
        public var homeY: Float
        public var x: Float
        public var y: Float
        public var vx: Float = 0
        public var vy: Float = 0
        public var delay: Float = 0
    }

    public private(set) var phase: Phase = .intact
    public var windowOriginInCanvasPt: CGPoint = .zero
    public var windowSizePt: CGSize = CGSize(width: 1320, height: 840)
    public var canvasSizePt: CGSize = CGSize(width: 1320, height: 840)
    public var elapsedSec: Float = 0

    public private(set) var bodies: [String: LiveBody] = [:]
    public private(set) var bodyOrder: [String] = []
    public private(set) var backingSquares: [BackingSquare] = []
    public private(set) var trafficMarbles: [TrafficMarble] = []

    // Interactive grab-and-fling of ANY fallen live UI component!
    private var grabbedBodyID: String?
    private var grabStartScreenPt: CGPoint = .zero
    private var grabLastScreenPt: CGPoint = .zero
    private var grabLastTime: CFTimeInterval = 0
    private var grabTravelPt: Float = 0
    private var hitToBodyID: [String: String] = [:]
    public var didDragBody: Bool { grabTravelPt > 6.0 }
    public var isDraggingBody: Bool { grabbedBodyID != nil }

    public func bodyID(forHitID hitID: String) -> String? {
        hitToBodyID[hitID]
    }

    public var isActive: Bool { phase != .intact }

    public init() {}

    /// Deterministic PRNG so headless tests and live launches produce crisp, repeatable cascades.
    private static func hashFloat(_ seed: UInt32) -> Float {
        var x = seed &* 747796405 &+ 2891336453
        x = ((x >> ((x >> 28) &+ 4)) ^ x) &* 277803737
        x = (x >> 22) ^ x
        return Float(x & 0xFFFF) / 65535.0
    }

    public func triggerShatter(
        windowOriginPt: CGPoint,
        windowSizePt: CGSize,
        canvasSizePt: CGSize,
        initialBodyRects: [String: CGRect]
    ) {
        self.windowOriginInCanvasPt = windowOriginPt
        self.windowSizePt = windowSizePt
        self.canvasSizePt = canvasSizePt
        self.phase = .shattered
        self.elapsedSec = 0
        self.grabbedBodyID = nil
        self.grabTravelPt = 0

        let winCX = Float(windowOriginPt.x + windowSizePt.width * 0.5)
        let winCY = Float(windowOriginPt.y + windowSizePt.height * 0.5)

        // 1. Live UI Component Rigid Bodies (every real floating pill, nav bar, button & footer!)
        bodies.removeAll(keepingCapacity: true)
        bodyOrder = initialBodyRects.keys.sorted()
        for (idx, id) in bodyOrder.enumerated() {
            guard let r = initialBodyRects[id] else { continue }
            let seed = UInt32(idx &* 997 &+ 137)
            let rx = Float(r.midX) - winCX
            let ry = Float(r.midY) - winCY
            let dist = max(60.0, hypot(rx, ry))
            let nx = rx / dist
            let ny = ry / dist
            let randA = Self.hashFloat(seed) * 2.0 - 1.0
            let randB = Self.hashFloat(seed &+ 31) * 2.0 - 1.0
            // Keep the Reform Window button extra dramatic yet guaranteed centered & easy to spot!
            let blast: Float = (id == "btn_shatter_window") ? 210.0 : (240.0 + abs(randA) * 190.0)
            let vx = nx * blast + randA * 140.0
            let vy = ny * blast * 0.55 - 160.0 - abs(randB) * 140.0
            let omega = (randA >= 0 ? 1 : -1) * (0.45 + abs(randB) * 1.65)
            // Brief top-to-bottom crack wave (0..0.11s) so you visually feel the window snap apart!
            let normY = max(0, min(1, Float(r.midY - windowOriginPt.y) / max(1, Float(windowSizePt.height))))
            let delay = (1.0 - normY) * 0.09
            bodies[id] = LiveBody(
                id: id,
                homeRectPt: r,
                offset: .zero,
                vel: SIMD2<Float>(vx, vy),
                angle: 0,
                omega: omega,
                delay: delay
            )
        }

        // 2. Window Backing Shattering Squares (12 x 8 = 96 beveled window-surface tiles!)
        backingSquares.removeAll(keepingCapacity: true)
        let cols = 12
        let rows = 8
        let cw = Float(windowSizePt.width) / Float(cols)
        let ch = Float(windowSizePt.height) / Float(rows)
        for row in 0..<rows {
            for col in 0..<cols {
                let hx = Float(windowOriginPt.x) + Float(col) * cw
                let hy = Float(windowOriginPt.y) + Float(row) * ch
                let cx = hx + cw * 0.5
                let cy = hy + ch * 0.5
                let dx = cx - winCX
                let dy = cy - winCY
                let dist = max(40.0, hypot(dx, dy))
                let seed = UInt32((row * cols + col) * 733 + 19)
                let r1 = Self.hashFloat(seed) * 2.0 - 1.0
                let r2 = Self.hashFloat(seed &+ 59) * 2.0 - 1.0
                let r3 = Self.hashFloat(seed &+ 113) * 2.0 - 1.0
                let radial = 160.0 + abs(r1) * 260.0
                let vx = (dx / dist) * radial + r2 * 160.0
                let vy = (dy / dist) * radial * 0.6 - 110.0 - abs(r3) * 190.0
                let omega = r1 * 4.4
                let normDist = min(1.0, dist / max(1.0, hypot(Float(windowSizePt.width) * 0.5, Float(windowSizePt.height) * 0.5)))
                backingSquares.append(BackingSquare(
                    homeX: hx,
                    homeY: hy,
                    w: cw,
                    h: ch,
                    x: hx,
                    y: hy,
                    vx: vx,
                    vy: vy,
                    angle: 0,
                    omega: omega,
                    delay: normDist * 0.14,
                    row: row,
                    col: col
                ))
            }
        }

        // 3. The 3 macOS Traffic Light Marbles popping loose from top-left!
        let tlY = Float(windowOriginPt.y + 20)
        let tlSpecs: [(String, Float, SIMD4<Float>)] = [
            ("tl_close", Float(windowOriginPt.x + 20), SIMD4<Float>(1.0, 0.373, 0.337, 1)),
            ("tl_mini",  Float(windowOriginPt.x + 40), SIMD4<Float>(0.996, 0.737, 0.180, 1)),
            ("tl_zoom",  Float(windowOriginPt.x + 60), SIMD4<Float>(0.157, 0.784, 0.251, 1))
        ]
        trafficMarbles = tlSpecs.enumerated().map { (i, spec) in
            let s = UInt32(i * 401 + 77)
            let r1 = Self.hashFloat(s) * 2.0 - 1.0
            return TrafficMarble(
                id: spec.0,
                color: spec.2,
                homeX: spec.1,
                homeY: tlY,
                x: spec.1,
                y: tlY,
                vx: -140.0 + Float(i) * 95.0 + r1 * 80.0,
                vy: -240.0 - Float(i) * 45.0,
                delay: Float(i) * 0.025
            )
        }
    }

    public func triggerReform() {
        guard phase == .shattered else { return }
        phase = .reforming
        grabbedBodyID = nil
        grabTravelPt = 0
    }

    public func resetImmediate() {
        phase = .intact
        bodies.removeAll()
        bodyOrder.removeAll()
        backingSquares.removeAll()
        trafficMarbles.removeAll()
        hitToBodyID.removeAll()
        grabbedBodyID = nil
        grabTravelPt = 0
    }

    /// Registers a live component rect lazily if a new body appears mid-shatter (e.g. switching submodes on the floor).
    public func ensureBody(id: String, homeRectPt: CGRect) {
        guard phase != .intact else { return }
        if bodies[id] == nil {
            let winCX = Float(windowOriginInCanvasPt.x + windowSizePt.width * 0.5)
            let dx = Float(homeRectPt.midX) - winCX
            bodies[id] = LiveBody(
                id: id,
                homeRectPt: homeRectPt,
                offset: .zero,
                vel: SIMD2<Float>(dx * 0.4, -180),
                angle: 0,
                omega: dx >= 0 ? 1.1 : -1.1,
                delay: 0
            )
            bodyOrder.append(id)
        } else {
            bodies[id]?.homeRectPt = homeRectPt
        }
    }

    /// Wraps any real ZeroKit UI component so it tumbles with live rigid-body physics while staying 100% clickable!
    public func wrap(ctx: RenderContext, id: String, homeRectPt: CGRect, _ draw: () -> Void) {
        guard phase != .intact else {
            draw()
            return
        }
        ensureBody(id: id, homeRectPt: homeRectPt)
        guard let b = bodies[id] else {
            draw()
            return
        }
        let pivot = CGPoint(x: homeRectPt.midX, y: homeRectPt.midY)
        let hitStart = ctx.hitRegions.count
        ctx.withRigidBody(
            offsetPt: CGPoint(x: CGFloat(b.offset.x), y: CGFloat(b.offset.y)),
            pivotPt: pivot,
            angleRad: b.angle,
            draw
        )
        if hitStart < ctx.hitRegions.count {
            for i in hitStart..<ctx.hitRegions.count {
                hitToBodyID[ctx.hitRegions[i].id] = id
            }
        }
    }

    /// Draws the 96 tumbling window backing squares + 3 bouncing traffic-light marbles on `.baseChrome`.
    public func drawBackingSquares(ctx: RenderContext, isLightMode: Bool) {
        guard phase != .intact else { return }
        let baseFill = isLightMode
            ? SIMD4<Float>(0.955, 0.957, 0.968, 0.92)
            : SIMD4<Float>(0.118, 0.122, 0.134, 0.92)
        let borderCol = isLightMode
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.14)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.16)
        let shadowCol = SIMD4<Float>(0, 0, 0, isLightMode ? 0.12 : 0.34)

        for sq in backingSquares {
            let moved = hypot(sq.x - sq.homeX, sq.y - sq.homeY) > 1.0 || abs(sq.angle) > 0.005
            let inset: Float = moved ? 1.5 : 0.0
            let r = CGRect(
                x: CGFloat(sq.x + inset),
                y: CGFloat(sq.y + inset),
                width: CGFloat(max(8, sq.w - inset * 2)),
                height: CGFloat(max(8, sq.h - inset * 2))
            )
            let cornerR: Float = moved ? 8.0 : 0.0
            let piv = CGPoint(x: r.midX, y: r.midY)
            ctx.withRigidBody(offsetPt: .zero, pivotPt: piv, angleRad: sq.angle) {
                if moved {
                    ctx.addSoftShadow(r, radiusPt: cornerR, sigmaPt: 10, offsetYPt: 4, color: shadowCol, layer: .baseChrome)
                }
                ctx.addRect(
                    r,
                    radiusPt: cornerR,
                    fill: baseFill,
                    border: moved ? borderCol : .zero,
                    borderWidthPt: moved ? 0.75 : 0.0,
                    layer: .baseChrome,
                    bypassEraMorph: true
                )
            }
        }

        // Bouncing macOS traffic light marbles!
        for m in trafficMarbles {
            let mr = CGRect(x: CGFloat(m.x - 6), y: CGFloat(m.y - 6), width: 12, height: 12)
            ctx.addSoftShadow(mr, radiusPt: 6, sigmaPt: 6, offsetYPt: 3, color: SIMD4<Float>(0, 0, 0, 0.32), layer: .glassChrome)
            ctx.addRect(mr, radiusPt: 6, fill: m.color, border: SIMD4<Float>(0, 0, 0, 0.18), borderWidthPt: 0.6, layer: .glassChrome, bypassEraMorph: true)
        }
    }

    // MARK: - 120 Hz Rigid-Body Physics Step (Gravity, Spin, Floor Pileup, Cursor Swirl & Spring Reform)

    public func step(dt rawDt: Float, pointerPt: CGPoint?) -> (active: Bool, justFinishedReforming: Bool) {
        guard phase != .intact else { return (false, false) }
        let dt = min(0.025, max(0.001, rawDt))
        elapsedSec += dt

        let floorY = Float(canvasSizePt.height) - 22.0
        let minX: Float = 14.0
        let maxX = max(minX + 100, Float(canvasSizePt.width) - 14.0)

        if phase == .shattered {
            let gravity: Float = 2150.0
            var anyMoving = false

            // 1. Live UI Components
            for id in bodyOrder {
                guard var b = bodies[id] else { continue }
                if id == grabbedBodyID {
                    anyMoving = true
                    continue
                }
                if elapsedSec < b.delay {
                    anyMoving = true
                    continue
                }
                b.vel.y += gravity * dt
                b.offset += b.vel * dt
                b.angle += b.omega * dt

                let halfW = Float(b.homeRectPt.width) * 0.5
                let halfH = Float(b.homeRectPt.height) * 0.5
                let cx = Float(b.homeRectPt.midX) + b.offset.x
                let cy = Float(b.homeRectPt.midY) + b.offset.y
                let effHalfH = abs(halfW * sinf(b.angle)) + abs(halfH * cosf(b.angle))
                let effHalfW = abs(halfW * cosf(b.angle)) + abs(halfH * sinf(b.angle))

                // Floor bounce + friction + realistic gravity tipping (wide bars fall flat & readable instead of balancing on a corner!)
                let bottom = cy + effHalfH
                let maxRestAngle: Float = (halfW > halfH * 1.5) ? 0.22 : 0.38
                if bottom > floorY {
                    b.offset.y -= (bottom - floorY)
                    if abs(b.vel.y) > 95 {
                        b.vel.y = -b.vel.y * 0.36
                        b.vel.x *= 0.78
                        b.omega += b.vel.x * 0.0014
                        if halfW > halfH * 1.5 {
                            // Gravity torque tips wide pills toward horizontal on impact
                            b.omega -= sinf(2.0 * b.angle) * 1.6
                        }
                        b.omega *= 0.58
                    } else {
                        b.vel.y = 0
                        b.vel.x *= expf(-7.5 * dt)
                        b.omega *= expf(-8.5 * dt)
                        // Realistic floor-tipping torque: elongated pills settle flat within ±maxRestAngle so labels stay legible & clickable!
                        if abs(b.angle) > maxRestAngle {
                            let targetRest = b.angle >= 0 ? maxRestAngle : -maxRestAngle
                            b.angle = targetRest + (b.angle - targetRest) * expf(-7.5 * dt)
                            if abs(b.angle - targetRest) > 0.008 {
                                anyMoving = true
                            }
                        }
                    }
                    b.settledOnFloor = true
                } else {
                    b.settledOnFloor = false
                }

                // Left / right screen edge walls
                if cx - effHalfW < minX {
                    b.offset.x += (minX - (cx - effHalfW))
                    b.vel.x = abs(b.vel.x) * 0.48
                    b.omega *= -0.7
                } else if cx + effHalfW > maxX {
                    b.offset.x -= ((cx + effHalfW) - maxX)
                    b.vel.x = -abs(b.vel.x) * 0.48
                    b.omega *= -0.7
                }

                // Clamp angular speed
                b.omega = max(-6.0, min(6.0, b.omega))
                if length(b.vel) > 3.0 || abs(b.omega) > 0.02 || !b.settledOnFloor {
                    anyMoving = true
                }
                bodies[id] = b
            }

            // Soft horizontal & vertical separation between live UI pills on the floor so every button stays clickable!
            for i in 0..<bodyOrder.count {
                for j in (i + 1)..<bodyOrder.count {
                    let idA = bodyOrder[i], idB = bodyOrder[j]
                    guard var a = bodies[idA], var b = bodies[idB] else { continue }
                    if idA == grabbedBodyID || idB == grabbedBodyID { continue }
                    let ax = Float(a.homeRectPt.midX) + a.offset.x
                    let ay = Float(a.homeRectPt.midY) + a.offset.y
                    let bx = Float(b.homeRectPt.midX) + b.offset.x
                    let by = Float(b.homeRectPt.midY) + b.offset.y
                    let minSepX = Float(a.homeRectPt.width + b.homeRectPt.width) * 0.42
                    let minSepY = Float(a.homeRectPt.height + b.homeRectPt.height) * 0.46
                    let dx = bx - ax
                    let dy = by - ay
                    let ox = minSepX - abs(dx)
                    let oy = minSepY - abs(dy)
                    if ox > 0 && oy > 0 {
                        if oy < ox * 1.4 {
                            // Stack one slightly above the other on the floor pile!
                            let push = min(oy * 0.5, 10.0)
                            if ay <= by {
                                a.offset.y -= push
                                a.vel.y = min(a.vel.y, 0)
                            } else {
                                b.offset.y -= push
                                b.vel.y = min(b.vel.y, 0)
                            }
                        } else {
                            let dir: Float = dx >= 0 ? 1 : -1
                            let push = min(ox * 0.22, 6.0)
                            a.offset.x -= dir * push
                            b.offset.x += dir * push
                        }
                        bodies[idA] = a
                        bodies[idB] = b
                    }
                }
            }

            // 2. Window Backing Squares (gravity + floor bounce + cursor kick!)
            for i in 0..<backingSquares.count {
                if elapsedSec < backingSquares[i].delay {
                    anyMoving = true
                    continue
                }
                var sq = backingSquares[i]
                sq.vy += gravity * dt
                if let ptr = pointerPt {
                    let cx = sq.x + sq.w * 0.5
                    let cy = sq.y + sq.h * 0.5
                    let dx = cx - Float(ptr.x)
                    let dy = cy - Float(ptr.y)
                    let d = hypot(dx, dy)
                    if d < 110 && d > 1 {
                        let f = (1.0 - d / 110.0) * 1450.0 * dt
                        sq.vx += (dx / d) * f
                        sq.vy += (dy / d) * f - 420.0 * dt
                        sq.omega += (dx >= 0 ? 1 : -1) * f * 0.014
                    }
                }
                sq.x += sq.vx * dt
                sq.y += sq.vy * dt
                sq.angle += sq.omega * dt

                let sqBottom = sq.y + sq.h
                if sqBottom > floorY {
                    sq.y = floorY - sq.h
                    if abs(sq.vy) > 80 {
                        sq.vy = -sq.vy * 0.40
                        sq.vx *= 0.80
                        sq.omega *= 0.72
                    } else {
                        sq.vy = 0
                        sq.vx *= expf(-6.5 * dt)
                        sq.omega *= expf(-7.0 * dt)
                    }
                }
                if sq.x < minX { sq.x = minX; sq.vx = abs(sq.vx) * 0.5 }
                if sq.x + sq.w > maxX { sq.x = maxX - sq.w; sq.vx = -abs(sq.vx) * 0.5 }
                if hypot(sq.vx, sq.vy) > 4.0 || abs(sq.omega) > 0.02 || sqBottom < floorY - 2 {
                    anyMoving = true
                }
                backingSquares[i] = sq
            }

            // 3. Bouncing Traffic Light Marbles
            for i in 0..<trafficMarbles.count {
                if elapsedSec < trafficMarbles[i].delay { anyMoving = true; continue }
                var m = trafficMarbles[i]
                m.vy += gravity * dt
                m.x += m.vx * dt
                m.y += m.vy * dt
                if m.y + 6 > floorY {
                    m.y = floorY - 6
                    if abs(m.vy) > 70 {
                        m.vy = -m.vy * 0.58
                        m.vx *= 0.86
                    } else {
                        m.vy = 0
                        m.vx *= expf(-4.0 * dt)
                    }
                }
                if m.x - 6 < minX { m.x = minX + 6; m.vx = abs(m.vx) * 0.65 }
                if m.x + 6 > maxX { m.x = maxX - 6; m.vx = -abs(m.vx) * 0.65 }
                if hypot(m.vx, m.vy) > 3.0 || m.y + 6 < floorY - 1 { anyMoving = true }
                trafficMarbles[i] = m
            }

            return (anyMoving, false)
        } else {
            // Reforming phase: snappy, critically-damped spring back to exact original window pixels!
            let k: Float = 240.0
            let damp: Float = 26.0
            var maxErr: Float = 0

            for id in bodyOrder {
                guard var b = bodies[id] else { continue }
                let ax = -b.offset.x * k - b.vel.x * damp
                let ay = -b.offset.y * k - b.vel.y * damp
                b.vel.x += ax * dt
                b.vel.y += ay * dt
                b.offset += b.vel * dt
                let aAng = -b.angle * k - b.omega * damp
                b.omega += aAng * dt
                b.angle += b.omega * dt
                maxErr = max(maxErr, hypot(b.offset.x, b.offset.y) + abs(b.angle) * 40.0)
                bodies[id] = b
            }

            for i in 0..<backingSquares.count {
                var sq = backingSquares[i]
                let ex = sq.homeX - sq.x
                let ey = sq.homeY - sq.y
                sq.vx += (ex * k - sq.vx * damp) * dt
                sq.vy += (ey * k - sq.vy * damp) * dt
                sq.x += sq.vx * dt
                sq.y += sq.vy * dt
                sq.omega += (-sq.angle * k - sq.omega * damp) * dt
                sq.angle += sq.omega * dt
                maxErr = max(maxErr, hypot(ex, ey) + abs(sq.angle) * 40.0)
                backingSquares[i] = sq
            }

            for i in 0..<trafficMarbles.count {
                var m = trafficMarbles[i]
                let ex = m.homeX - m.x
                let ey = m.homeY - m.y
                m.vx += (ex * k - m.vx * damp) * dt
                m.vy += (ey * k - m.vy * damp) * dt
                m.x += m.vx * dt
                m.y += m.vy * dt
                maxErr = max(maxErr, hypot(ex, ey))
                trafficMarbles[i] = m
            }

            if maxErr < 0.75 {
                resetImmediate()
                return (false, true)
            }
            return (true, false)
        }
    }

    // MARK: - Interactive Grab & Fling of Any Fallen Live Component

    public func handlePointerDown(pointPt: CGPoint, preferredBodyID: String? = nil) -> Bool {
        guard phase == .shattered else { return false }
        grabTravelPt = 0
        if let pref = preferredBodyID, bodies[pref] != nil {
            grabbedBodyID = pref
            grabStartScreenPt = pointPt
            grabLastScreenPt = pointPt
            grabLastTime = CACurrentMediaTime()
            bodies[pref]?.vel = .zero
            bodies[pref]?.omega = 0
            return true
        }
        // Prioritize Reform Window (overlay layer) first, then reverse draw order so topmost visually drawn pill wins grab
        var searchOrder: [String] = []
        if bodies["btn_shatter_window"] != nil { searchOrder.append("btn_shatter_window") }
        for id in bodyOrder.reversed() where id != "btn_shatter_window" {
            searchOrder.append(id)
        }
        for id in searchOrder {
            guard let b = bodies[id] else { continue }
            let translated = b.homeRectPt.offsetBy(dx: CGFloat(b.offset.x), dy: CGFloat(b.offset.y))
            let piv = CGPoint(x: translated.midX, y: translated.midY)
            let dx = Float(pointPt.x - piv.x)
            let dy = Float(pointPt.y - piv.y)
            let c = cosf(-b.angle), s = sinf(-b.angle)
            let local = CGPoint(x: piv.x + CGFloat(dx * c - dy * s), y: piv.y + CGFloat(dx * s + dy * c))
            if translated.insetBy(dx: -4, dy: -4).contains(local) {
                grabbedBodyID = id
                grabStartScreenPt = pointPt
                grabLastScreenPt = pointPt
                grabLastTime = CACurrentMediaTime()
                bodies[id]?.vel = .zero
                bodies[id]?.omega = 0
                return true
            }
        }
        return false
    }

    public func cancelGrab() {
        grabbedBodyID = nil
        grabTravelPt = 0
    }

    public func handlePointerDrag(pointPt: CGPoint) -> Bool {
        guard phase == .shattered, let id = grabbedBodyID, var b = bodies[id] else { return false }
        let now = CACurrentMediaTime()
        let dt = Float(max(0.004, now - grabLastTime))
        let dx = Float(pointPt.x - grabLastScreenPt.x)
        let dy = Float(pointPt.y - grabLastScreenPt.y)
        grabTravelPt += hypot(dx, dy)
        if grabTravelPt > 6.0 {
            b.offset.x += dx
            b.offset.y += dy
            b.vel = b.vel * 0.4 + SIMD2<Float>(dx / dt, dy / dt) * 0.6
            b.omega = max(-4.0, min(4.0, dx * 0.015))
            bodies[id] = b
        }
        grabLastScreenPt = pointPt
        grabLastTime = now
        return grabTravelPt > 6.0
    }

    public func handlePointerUp() -> Bool {
        let wasDrag = (grabbedBodyID != nil && grabTravelPt > 6.0)
        grabbedBodyID = nil
        grabTravelPt = 0
        return wasDrag
    }
}
