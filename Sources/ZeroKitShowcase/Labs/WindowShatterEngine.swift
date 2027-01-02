import CoreGraphics
import Foundation
import QuartzCore
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import simd

/// Live-Component Full-Screen Desktop Shatter Physics Engine.
///
/// Unlike a static screenshot split into tiles, every real ZeroKit UI component (Brand pill,
/// 7-tab Navigation Bar, Utility Cluster, Motion sub-tabs, Shatter buttons, live FPS Telemetry
/// footer, Details pill, macOS traffic lights) detaches as an independent 2D rigid body while
/// remaining **100% live, clickable, and draggable** via `RenderContext.withTransform(...)`!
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
        public var restFloorLiftY: Float = 0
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

    public static let backingAndPhotoDelaySec: Float = 1.5

    public private(set) var phase: Phase = .intact
    public var windowOriginInCanvasPt: CGPoint = .zero
    public var windowSizePt: CGSize = CGSize(width: 1320, height: 840)
    public private(set) var canvasSizePt: CGSize = CGSize(width: 1320, height: 840)
    public var elapsedSec: Float = 0
    public private(set) var reformElapsedSec: Float = 0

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
    private var lastSwirlPointerPt: CGPoint?
    private var lastSwirlMoveElapsed: Float = -10.0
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
        initialBodyRects: [String: CGRect],
        trafficLightCentersPt: [CGPoint]? = nil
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

        // 1. Live UI Component Rigid Bodies (gentle Shatter Photo-style float & settle, zero jitter!)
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
            // Calm, graceful drift matching Shatter Photo feel (no violent slamming!)
            let blast: Float = (id == "btn_shatter_window") ? 65.0 : (55.0 + abs(randA) * 55.0)
            let vx = nx * blast + randA * 48.0
            let vy = ny * blast * 0.42 - 38.0 - abs(randB) * 48.0
            let omega = (randA >= 0 ? 1 : -1) * (0.14 + abs(randB) * 0.34)
            // Gentle top-to-bottom crack wave (0..0.18s) so you feel the window gracefully unlatch
            let normY = max(0, min(1, Float(r.midY - windowOriginPt.y) / max(1, Float(windowSizePt.height))))
            let delay = (1.0 - normY) * 0.16
            // Deterministic staggered resting floor height (eliminates pairwise gravity-fighting jitter!)
            let liftY: Float = Self.restingFloorLift(for: id, index: idx)
            bodies[id] = LiveBody(
                id: id,
                homeRectPt: r,
                offset: .zero,
                vel: SIMD2<Float>(vx, vy),
                angle: 0,
                omega: omega,
                delay: delay,
                restFloorLiftY: liftY
            )
        }

        // 2. Window Backing Shattering Squares (12 x 8 = 96 gently drifting beveled glass tiles!)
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
                let radial = 42.0 + abs(r1) * 72.0
                let vx = (dx / dist) * radial + r2 * 45.0
                let vy = (dy / dist) * radial * 0.40 - 26.0 - abs(r3) * 52.0
                let omega = r1 * 0.85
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
                    delay: Self.backingAndPhotoDelaySec + normDist * 0.24,
                    row: row,
                    col: col
                ))
            }
        }

        // 3. The 3 macOS Traffic Light Marbles drifting loose from their exact live window positions!
        let defaultTLCenters: [CGPoint] = [
            CGPoint(x: windowOriginPt.x + 20, y: windowOriginPt.y + 20),
            CGPoint(x: windowOriginPt.x + 40, y: windowOriginPt.y + 20),
            CGPoint(x: windowOriginPt.x + 60, y: windowOriginPt.y + 20)
        ]
        let tlCenters = (trafficLightCentersPt?.count == 3) ? trafficLightCentersPt! : defaultTLCenters
        let tlSpecs: [(String, CGPoint, SIMD4<Float>)] = [
            ("tl_close", tlCenters[0], SIMD4<Float>(1.0, 0.373, 0.337, 1)),
            ("tl_mini",  tlCenters[1], SIMD4<Float>(0.996, 0.737, 0.180, 1)),
            ("tl_zoom",  tlCenters[2], SIMD4<Float>(0.157, 0.784, 0.251, 1))
        ]
        trafficMarbles = tlSpecs.enumerated().map { (i, spec) in
            let s = UInt32(i * 401 + 77)
            let r1 = Self.hashFloat(s) * 2.0 - 1.0
            return TrafficMarble(
                id: spec.0,
                color: spec.2,
                homeX: Float(spec.1.x),
                homeY: Float(spec.1.y),
                x: Float(spec.1.x),
                y: Float(spec.1.y),
                vx: -48.0 + Float(i) * 36.0 + r1 * 24.0,
                vy: -88.0 - Float(i) * 18.0,
                delay: Float(i) * 0.05
            )
        }
        lastSwirlPointerPt = nil
        lastSwirlMoveElapsed = -10.0
    }

    private static func restingFloorLift(for id: String, index: Int) -> Float {
        switch id {
        case "telemetry_pill", "details_pill": return 0.0
        case "nav_capsule": return 38.0
        case "btn_shatter_window": return 26.0
        case "btn_shatter_photo": return 14.0
        case "brand_capsule": return 24.0
        case "util_capsule": return 18.0
        default:
            return Float((index % 3) * 10) + 6.0
        }
    }

    public func triggerReform() {
        guard phase == .shattered else { return }
        phase = .reforming
        // Reverse choreography: window backing + photo reform first, live UI controls + marbles follow 1.5s later!
        // (If backing never started moving yet, reform controls immediately without an empty wait.)
        let backingStillIntact = backingSquares.allSatisfy { hypot($0.x - $0.homeX, $0.y - $0.homeY) < 1.0 && abs($0.angle) < 0.01 }
        reformElapsedSec = backingStillIntact ? Self.backingAndPhotoDelaySec : 0
        grabbedBodyID = nil
        grabTravelPt = 0
    }

    public func resetImmediate() {
        phase = .intact
        reformElapsedSec = 0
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
        ctx.withTransform(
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

    /// Draws the intact rounded window surface (during the 1.5s pre-shatter beat) or the 96 tumbling
    /// window backing squares + 3 traffic-light marbles on `.baseChrome`.
    public func drawBackingSquares(ctx: RenderContext, isLightMode: Bool) {
        guard phase != .intact else { return }
        let bg = ctx.palette.canvasBg
        let baseFill = SIMD4<Float>(bg.x, bg.y, bg.z, 0.96)
        let intactFill = SIMD4<Float>(bg.x, bg.y, bg.z, 1.0)
        let borderCol = isLightMode
            ? SIMD4<Float>(0.0, 0.0, 0.0, 0.14)
            : SIMD4<Float>(1.0, 1.0, 1.0, 0.16)
        let shadowCol = SIMD4<Float>(0, 0, 0, isLightMode ? 0.12 : 0.34)

        let anySquareMoved = backingSquares.contains {
            hypot($0.x - $0.homeX, $0.y - $0.homeY) > 1.0 || abs($0.angle) > 0.005
        }
        if !anySquareMoved {
            // Pixel-identical rounded macOS window backing while controls detach (t < 1.5s) & right before reform completes!
            let winRect = CGRect(origin: windowOriginInCanvasPt, size: windowSizePt)
            ctx.addSoftShadow(winRect, radiusPt: 16, sigmaPt: 22, offsetYPt: 10, color: SIMD4<Float>(0, 0, 0, isLightMode ? 0.18 : 0.44), layer: .baseChrome)
            ctx.addRect(
                winRect,
                radiusPt: 16,
                fill: intactFill,
                border: borderCol,
                borderWidthPt: 0.75,
                layer: .baseChrome,
                bypassStyleTransform: true
            )
        } else {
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
                ctx.withTransform(offsetPt: .zero, pivotPt: piv, angleRad: sq.angle) {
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
                        bypassStyleTransform: true
                    )
                }
            }
        }

        // Bouncing, clickable & draggable macOS traffic light marbles!
        for m in trafficMarbles {
            let mr = CGRect(x: CGFloat(m.x - 6), y: CGFloat(m.y - 6), width: 12, height: 12)
            ctx.addSoftShadow(mr, radiusPt: 6, sigmaPt: 6, offsetYPt: 3, color: SIMD4<Float>(0, 0, 0, 0.32), layer: .overlay)
            ctx.addRect(mr, radiusPt: 6, fill: m.color, border: SIMD4<Float>(0, 0, 0, 0.18), borderWidthPt: 0.6, layer: .overlay, bypassStyleTransform: true)
            if phase == .shattered {
                let actionID: String
                let label: String
                switch m.id {
                case "tl_close":
                    actionID = "outer_win_close"
                    label = "Close Window"
                case "tl_mini":
                    actionID = "outer_win_mini"
                    label = "Minimize Window"
                default:
                    actionID = "outer_win_zoom"
                    label = "Zoom Window"
                }
                ctx.registerHit(HitRegion(
                    id: actionID,
                    rectPt: mr.insetBy(dx: -5, dy: -5),
                    zOrder: 120,
                    role: .button,
                    label: label
                ))
                hitToBodyID[actionID] = m.id
            }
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
            // Calm, graceful Shatter Photo-style low-G drift with silky air drag and zero floor jitter!
            let gravity: Float = 360.0
            let airDrag: Float = expf(-1.25 * dt)
            let angDrag: Float = expf(-2.0 * dt)
            var anyMoving = false

            // Only apply gentle cursor swirl to backing squares when pointer actually moved recently (0 Hz at rest!)
            let pointerMovedRecently: Bool
            if let ptr = pointerPt {
                if let prev = lastSwirlPointerPt {
                    if hypot(ptr.x - prev.x, ptr.y - prev.y) > 2.0 {
                        lastSwirlPointerPt = ptr
                        lastSwirlMoveElapsed = elapsedSec
                    }
                } else {
                    lastSwirlPointerPt = ptr
                    lastSwirlMoveElapsed = elapsedSec
                }
                pointerMovedRecently = (elapsedSec - lastSwirlMoveElapsed) < 0.45
            } else {
                lastSwirlPointerPt = nil
                pointerMovedRecently = false
            }

            // 1. Live UI Components (fixed resting shelf height -> zero vertical fighting or jitter!)
            for id in bodyOrder {
                guard var b = bodies[id] else { continue }
                if id == grabbedBodyID {
                    b.settledOnFloor = false
                    anyMoving = true
                    bodies[id] = b
                    continue
                }
                if elapsedSec < b.delay {
                    anyMoving = true
                    continue
                }
                let bodyFloorY = floorY - b.restFloorLiftY
                let halfW = Float(b.homeRectPt.width) * 0.5
                let halfH = Float(b.homeRectPt.height) * 0.5
                let maxRestAngle: Float = (halfW > halfH * 1.5) ? 0.16 : 0.28

                if b.settledOnFloor {
                    // Support-aware sleep: verify floor hasn't moved before skipping integration!
                    let halfExtentY = abs(halfW * sinf(b.angle)) + abs(halfH * cosf(b.angle))
                    let currentBottom = Float(b.homeRectPt.midY) + b.offset.y + halfExtentY
                    if abs(currentBottom - bodyFloorY) <= 0.5 {
                        continue
                    }
                    b.settledOnFloor = false
                }

                b.vel.y += gravity * dt
                b.vel.x *= airDrag
                b.vel.y *= airDrag
                b.omega *= angDrag
                b.offset += b.vel * dt
                b.angle += b.omega * dt

                let cx = Float(b.homeRectPt.midX) + b.offset.x
                var cy = Float(b.homeRectPt.midY) + b.offset.y
                var effHalfH = abs(halfW * sinf(b.angle)) + abs(halfH * cosf(b.angle))
                let effHalfW = abs(halfW * cosf(b.angle)) + abs(halfH * sinf(b.angle))

                // Soft cushioned floor landing + smooth monotone leveling (no bounce jitter!)
                let bottom = cy + effHalfH
                if bottom >= bodyFloorY {
                    b.offset.y -= (bottom - bodyFloorY)
                    if b.vel.y > 55.0 {
                        b.vel.y = -b.vel.y * 0.24
                        b.vel.x *= 0.80
                        b.omega *= 0.55
                    } else {
                        b.vel.y = 0
                        b.vel.x *= expf(-6.5 * dt)
                        b.omega *= expf(-7.5 * dt)
                        if abs(b.angle) > maxRestAngle {
                            let targetRest = b.angle >= 0 ? maxRestAngle : -maxRestAngle
                            b.angle = targetRest + (b.angle - targetRest) * expf(-5.5 * dt)
                            // Re-seat immediately after angle change so bottom stays glued to bodyFloorY with zero bounce!
                            effHalfH = abs(halfW * sinf(b.angle)) + abs(halfH * cosf(b.angle))
                            cy = Float(b.homeRectPt.midY) + b.offset.y
                            b.offset.y = bodyFloorY - effHalfH - Float(b.homeRectPt.midY)
                        }
                        if abs(b.vel.x) < 2.0 && abs(b.omega) < 0.015 && abs(b.angle) <= maxRestAngle + 0.008 {
                            b.vel = .zero
                            b.omega = 0
                            b.settledOnFloor = true
                        }
                    }
                }

                // Soft left / right screen edge walls
                if cx - effHalfW < minX {
                    b.offset.x += (minX - (cx - effHalfW))
                    b.vel.x = abs(b.vel.x) * 0.38
                    b.omega *= -0.5
                } else if cx + effHalfW > maxX {
                    b.offset.x -= ((cx + effHalfW) - maxX)
                    b.vel.x = -abs(b.vel.x) * 0.38
                    b.omega *= -0.5
                }

                b.omega = max(-2.5, min(2.5, b.omega))
                if !b.settledOnFloor {
                    anyMoving = true
                }
                bodies[id] = b
            }

            // 2. Window Backing Squares (calm Shatter Photo-style float, gentle moving-cursor swirl & clean sleep!)
            let sqAirDrag = expf(-1.35 * dt)
            for i in 0..<backingSquares.count {
                if elapsedSec < backingSquares[i].delay {
                    anyMoving = true
                    continue
                }
                var sq = backingSquares[i]
                var pushedByCursor = false
                if pointerMovedRecently, let ptr = pointerPt {
                    let cx = sq.x + sq.w * 0.5
                    let cy = sq.y + sq.h * 0.5
                    let dx = cx - Float(ptr.x)
                    let dy = cy - Float(ptr.y)
                    let d = hypot(dx, dy)
                    if d < 105 && d > 1 {
                        let f = (1.0 - d / 105.0) * 420.0 * dt
                        sq.vx += (dx / d) * f
                        sq.vy += (dy / d) * f
                        sq.omega += (dx >= 0 ? 1 : -1) * f * 0.004
                        pushedByCursor = true
                    }
                }
                let onFloor = (sq.y + sq.h) >= floorY - 0.5
                let speed = hypot(sq.vx, sq.vy)
                if onFloor && !pushedByCursor && speed < 4.0 && abs(sq.omega) < 0.02 {
                    sq.y = floorY - sq.h
                    sq.vx = 0
                    sq.vy = 0
                    sq.omega = 0
                } else {
                    sq.vy += gravity * 0.92 * dt
                    sq.vx *= sqAirDrag
                    sq.vy *= sqAirDrag
                    sq.omega *= angDrag
                    sq.x += sq.vx * dt
                    sq.y += sq.vy * dt
                    sq.angle += sq.omega * dt

                    let sqBottom = sq.y + sq.h
                    if sqBottom >= floorY {
                        sq.y = floorY - sq.h
                        if sq.vy > 48 {
                            sq.vy = -sq.vy * 0.22
                            sq.vx *= 0.80
                            sq.omega *= 0.60
                        } else {
                            sq.vy = 0
                            sq.vx *= expf(-6.0 * dt)
                            sq.omega *= expf(-6.5 * dt)
                        }
                    }
                    if sq.x < minX { sq.x = minX; sq.vx = abs(sq.vx) * 0.35 }
                    if sq.x + sq.w > maxX { sq.x = maxX - sq.w; sq.vx = -abs(sq.vx) * 0.35 }
                    anyMoving = true
                }
                backingSquares[i] = sq
            }

            // 3. Softly drifting, clickable & draggable Traffic Light Marbles
            for i in 0..<trafficMarbles.count {
                if trafficMarbles[i].id == grabbedBodyID { anyMoving = true; continue }
                if elapsedSec < trafficMarbles[i].delay { anyMoving = true; continue }
                var m = trafficMarbles[i]
                let onFloor = (m.y + 6) >= floorY - 0.5
                if onFloor && hypot(m.vx, m.vy) < 4.0 {
                    m.y = floorY - 6
                    m.vx = 0
                    m.vy = 0
                } else {
                    m.vy += gravity * dt
                    m.vx *= airDrag
                    m.vy *= airDrag
                    m.x += m.vx * dt
                    m.y += m.vy * dt
                    if m.y + 6 >= floorY {
                        m.y = floorY - 6
                        if m.vy > 42 {
                            m.vy = -m.vy * 0.34
                            m.vx *= 0.85
                        } else {
                            m.vy = 0
                            m.vx *= expf(-5.0 * dt)
                        }
                    }
                    if m.x - 6 < minX { m.x = minX + 6; m.vx = abs(m.vx) * 0.45 }
                    if m.x + 6 > maxX { m.x = maxX - 6; m.vx = -abs(m.vx) * 0.45 }
                    anyMoving = true
                }
                trafficMarbles[i] = m
            }

            return (anyMoving, false)
        } else {
            // Reverse choreography: window backing + photo glide back together first, live UI controls + marbles follow 1.5s later!
            reformElapsedSec += dt
            let k: Float = 28.0
            let damp: Float = 10.6
            var maxErr: Float = 0
            let controlsReady = (reformElapsedSec >= Self.backingAndPhotoDelaySec)

            if controlsReady {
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
            } else {
                maxErr = max(maxErr, 100.0)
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

            if controlsReady {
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
            }

            if controlsReady && maxErr < 0.75 {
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
        if let pref = preferredBodyID {
            if bodies[pref] != nil {
                grabbedBodyID = pref
                grabStartScreenPt = pointPt
                grabLastScreenPt = pointPt
                grabLastTime = CACurrentMediaTime()
                bodies[pref]?.vel = .zero
                bodies[pref]?.omega = 0
                bodies[pref]?.settledOnFloor = false
                return true
            }
            if let mIdx = trafficMarbles.firstIndex(where: { $0.id == pref }) {
                grabbedBodyID = pref
                grabStartScreenPt = pointPt
                grabLastScreenPt = pointPt
                grabLastTime = CACurrentMediaTime()
                trafficMarbles[mIdx].vx = 0
                trafficMarbles[mIdx].vy = 0
                return true
            }
        }
        // Check traffic light marbles (overlay layer) before pills
        for i in trafficMarbles.indices {
            let m = trafficMarbles[i]
            if hypot(Float(pointPt.x) - m.x, Float(pointPt.y) - m.y) <= 13.0 {
                grabbedBodyID = m.id
                grabStartScreenPt = pointPt
                grabLastScreenPt = pointPt
                grabLastTime = CACurrentMediaTime()
                trafficMarbles[i].vx = 0
                trafficMarbles[i].vy = 0
                return true
            }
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
                bodies[id]?.settledOnFloor = false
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
        guard phase == .shattered, let id = grabbedBodyID else { return false }
        let now = CACurrentMediaTime()
        let dt = Float(max(0.004, now - grabLastTime))
        let dx = Float(pointPt.x - grabLastScreenPt.x)
        let dy = Float(pointPt.y - grabLastScreenPt.y)
        grabTravelPt += hypot(dx, dy)
        if var b = bodies[id] {
            if grabTravelPt > 6.0 {
                b.offset.x += dx
                b.offset.y += dy
                b.vel = b.vel * 0.4 + SIMD2<Float>(dx / dt, dy / dt) * 0.6
                b.omega = max(-4.0, min(4.0, dx * 0.015))
                bodies[id] = b
            }
        } else if let mIdx = trafficMarbles.firstIndex(where: { $0.id == id }) {
            if grabTravelPt > 6.0 {
                trafficMarbles[mIdx].x += dx
                trafficMarbles[mIdx].y += dy
                trafficMarbles[mIdx].vx = trafficMarbles[mIdx].vx * 0.4 + (dx / dt) * 0.6
                trafficMarbles[mIdx].vy = trafficMarbles[mIdx].vy * 0.4 + (dy / dt) * 0.6
            }
        } else {
            return false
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
