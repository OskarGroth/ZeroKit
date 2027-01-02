import AppKit
import Foundation
import Metal
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import ZeroKitMac
import simd

/// Lab 7 — Beyond Core Animation: Living SDF Liquid Glass Metaballs, 64-Card 3D Spring Ribbon & Shard Dissolve
///
/// Showcases 3 GPU-native animation regimes Core Animation structurally cannot do:
/// 1. Real-time `smin` SDF Liquid Glass Metaball fusion & meniscus refraction at 120Hz (drag the orb!).
/// 2. 64-card velocity-preserving 3D spring formation morph (Grid ↔ 3D Fan ↔ DNA Helix ↔ Stacked Deck)
///    that reverses cleanly mid-flight with zero momentum loss.
/// 3. Interactive 144-shard physics disintegration & cursor-repulsion swirl that snaps cleanly back into a card.
@MainActor
public final class BeyondCoreAnimationLab {
    public enum Mode: String, CaseIterable, Sendable {
        case metaballs = "Liquid"
        case reflow = "Reflow"
        case springChoreography = "Swipe"
        case shardDissolve = "Shatter"
        case vectorEDR = "Vector & EDR"
    }

    public enum Formation: Int, CaseIterable, Sendable {
        case fan = 0
        case helix = 1
        case grid = 2
        case deck = 3

        public var title: String {
            switch self {
            case .fan: return "3D Fan"
            case .helix: return "Helix"
            case .grid: return "8×8 Grid"
            case .deck: return "Wallet Deck"
            }
        }
    }

    private struct CardNode {
        var x: Spring1D
        var y: Spring1D
        var w: Spring1D
        var h: Spring1D
        var tiltX: Spring1D
        var tiltY: Spring1D
    }

    private struct Shard {
        let row: Int
        let col: Int
        var x: Float
        var y: Float
        var vx: Float
        var vy: Float
        let seed: Float
    }

    public var mode: Mode = .metaballs {
        didSet {
            if mode != oldValue { cancelLiveDrag() }
        }
    }
    public var reduceMotion: Bool = false

    public enum LiquidBackdrop: Int, CaseIterable, Sendable {
        case botanical = 0
        case prism = 1
        case reinefjord = 2

        public var label: String {
            switch self {
            case .botanical: return "Botanical"
            case .prism: return "Prism"
            case .reinefjord: return "Reinefjord"
            }
        }

        public var textureName: String {
            switch self {
            case .botanical: return "04_botanical_macro.jpg"
            case .prism: return "07_color_prism.jpg"
            case .reinefjord: return "02_alpine_dusk.jpg"
            }
        }
    }

    private struct LiquidToolOrb {
        let id: String
        let symbol: String
        let label: String
        let dockSlotX: Float
        let isPermanent: Bool
        var isDocked: Bool
        var pos: SIMD2<Float>        // offset from stage center (pt)
        var vel: SIMD2<Float>
        var radiusPt: Float
        var jiggleAmp: Float = 0
        var jigglePhase: Float = 0
    }

    private struct LiquidRipple {
        var centerPt: SIMD2<Float>
        var age: Float
        var amplitude: Float
    }

    // Sub-mode 1: N-Body Liquid-Crystal Toolbar & Mitosis Controls (Mode 10 SDF Field)
    public var autoOrbit: Bool = true
    public var orbPos = SIMD2<Float>(154, -46) // primary satellite offset (kept for public compatibility)
    public var orbVel = SIMD2<Float>(0, 0)
    public var smoothK: Float = 44.0
    public var liquidFrost: Float = 0.52 // 0 = Apple Clear Glass .. 1 = calibrated Apple Regular Glass
    public var liquidBackdrop: LiquidBackdrop = .botanical
    private var liquidOrbs: [LiquidToolOrb] = []
    private var liquidRipples: [LiquidRipple] = []
    private var dockOffset = SIMD2<Float>(0, 0)
    private var dockVel = SIMD2<Float>(0, 0)
    private var dockJiggleAmp: Float = 0
    private var dockJigglePhase: Float = 0
    private var draggingLiquidOrbIndex: Int? = nil
    private var liquidDragStartPt: CGPoint = .zero
    private var liquidDragMoved: Bool = false
    private var liquidBudCounter: Int = 0
    private var frostSliderRect: CGRect = .zero
    private var isDraggingFrostSlider: Bool = false
    private var isDraggingOrb: Bool = false
    private var lastDragPt: CGPoint = .zero
    private var lastDragTime: CFTimeInterval = 0
    public private(set) var lastBarRectPt: CGRect = .zero
    public private(set) var stageRectPt: CGRect = .zero
    private var orbitTime: Float = 0

    private struct SwipeRowItem {
        let id: String
        let sender: String
        let initials: String
        let avatarColor: SIMD4<Float>
        let subject: String
        let preview: String
        let time: String
        var isUnread: Bool
        var isPinned: Bool
        var isDismissed: Bool = false
        var dismissKind: String = ""
        var offsetX: Spring1D
        var heightScale: Spring1D
        var fullSwipeMorph: Spring1D
        var lastRectPt: CGRect = .zero
    }

    // Sub-mode 2: Tactile iOS/macOS Swipe Actions & Force Touch Haptics (100% off-kit Metal!)
    public var formation: Formation = .fan
    private var swipeRows: [SwipeRowItem] = []
    private var draggingSwipeRowIndex: Int? = nil
    private var swipeDragStartX: CGFloat = 0
    private var swipeDragStartOffset: Float = 0
    private var swipeDragRestoreTarget: Float = 0
    private var swipeDragDidMove: Bool = false
    private var swipeCrossedFullThreshold: Bool = false
    private var swipeTrackpadRowIndex: Int? = nil
    private var swipeTrackpadStartOffset: Float = 0
    private var swipeTrackpadRestoreTarget: Float = 0
    private var swipeTrackpadRawOffset: Float = 0
    private var swipeGestureTravelX: Float = 0
    private var swipeMoveSampleCount: Int = 0
    private var swipeVelocityX: Float = 0
    private var swipeLastMoveTime: CFTimeInterval = 0
    private var swipeLastActionToast: String? = nil
    private var swipeLastDismissedIndex: Int? = nil
    private var swipeToastAlpha: Float = 0.0
    private var swipeToastRectPt: CGRect = .zero
    private var swipeScroll = ScrollAxisState()
    private var swipeListClip: CGRect = .zero
    private let swipeDetentRight: Float = 86.0
    private let swipeFullThresholdRight: Float = 156.0
    private let swipeDetentLeft: Float = -156.0
    private let swipeFullThresholdLeft: Float = -228.0

    public var swipeRowCount: Int { swipeRows.count }
    public var isSwipeTrackpadGestureActive: Bool { swipeTrackpadRowIndex != nil }
    public func swipeRowSnapshot(at index: Int) -> (offsetX: Float, targetX: Float, heightScale: Float, morph: Float, isPinned: Bool, isDismissed: Bool, rectPt: CGRect)? {
        guard index >= 0 && index < swipeRows.count else { return nil }
        let r = swipeRows[index]
        return (r.offsetX.position, r.offsetX.target, r.heightScale.position, r.fullSwipeMorph.position, r.isPinned, r.isDismissed, r.lastRectPt)
    }

    // Sub-mode 3: 144-Shard Physics Dissolve & Cursor Repulsion
    public var isDisintegrated: Bool = false
    private var shards: [Shard] = []
    private var shardCardRect = CGRect.zero
    private var latestPointerPt: CGPoint?
    private var lastRepulsionPointerPt: CGPoint?
    private var lastPointerMoveTime: CFTimeInterval = -10.0

    // Sub-mode 4: Analytical Mode 11 GPU Vector Paths/Arcs, Dual-Field Liquid Glass SDF Morph & XDR/EDR Headroom
    public var edrEnabled: Bool = false {
        didSet {
            if edrEnabled != oldValue {
                onEDRChanged?(edrEnabled)
            }
        }
    }
    public var onEDRChanged: ((Bool) -> Void)?
    public var vectorAnimate: Bool = true
    public var vectorMorphExpanded: Bool = false
    private var vectorTime: Float = 0
    private var vectorSplit = SplitLayout(axis: .horizontal, initialLeadingPt: 560, minLeadingPt: 340, maxLeadingPt: 860, minTrailingPt: 280)
    private var bezierP1Norm = SIMD2<Float>(0.34, 0.22)
    private var bezierP2Norm = SIMD2<Float>(0.68, 0.78)
    private struct BezierPair: Equatable, Sendable { var p1: SIMD2<Float>; var p2: SIMD2<Float> }
    private var bezierHistory = UndoStack(initial: BezierPair(p1: SIMD2<Float>(0.34, 0.22), p2: SIMD2<Float>(0.68, 0.78)))
    private var draggingBezierHandle: Int? = nil // 1 or 2
    private var lastBezierRectPt: CGRect = .zero
    private let morphClusterA = LiquidGlassMorphField(smoothKPt: 22.0, frost: 0.24)
    private let morphClusterB = LiquidGlassMorphField(smoothKPt: 26.0, frost: 0.16)
    private let vectorCardMorph = MorphGroup(response: 0.28, dampingFraction: 0.86)
    private var lastMorphClusterARect: CGRect = .zero
    private var lastMorphClusterBRect: CGRect = .zero
    private struct VectorRippleRing { var centerPt: CGPoint; var age: Float }
    private var vectorRippleRings: [VectorRippleRing] = []

    public init() {
        resetLiquidToolbar(emitRipple: false)
        resetSwipeInbox(animated: false)
        for r in 0..<9 {
            for c in 0..<16 {
                shards.append(Shard(row: r, col: c, x: 0, y: 0, vx: 0, vy: 0, seed: Float(r * 16 + c) * 0.21))
            }
        }
    }

    private func resetLiquidToolbar(emitRipple: Bool) {
        liquidOrbs = [
            LiquidToolOrb(id: "auto",     symbol: "sparkles",                           label: "Auto",  dockSlotX: -93, isPermanent: true, isDocked: true,  pos: SIMD2<Float>(-93, 0),    vel: .zero, radiusPt: 30),
            LiquidToolOrb(id: "backdrop", symbol: "photo.on.rectangle.angled",          label: "Scene", dockSlotX: -31, isPermanent: true, isDocked: true,  pos: SIMD2<Float>(-31, 0),    vel: .zero, radiusPt: 30),
            LiquidToolOrb(id: "mitosis",  symbol: "plus",                               label: "Bud",   dockSlotX:  31, isPermanent: true, isDocked: true,  pos: SIMD2<Float>( 31, 0),    vel: .zero, radiusPt: 30),
            LiquidToolOrb(id: "fuse",     symbol: "arrow.down.right.and.arrow.up.left", label: "Fuse",  dockSlotX:  93, isPermanent: true, isDocked: true,  pos: SIMD2<Float>( 93, 0),    vel: .zero, radiusPt: 30),
            // Two live crystal satellite orbs positioned at iconic stretched meniscus bridge distance on Frame 0!
            LiquidToolOrb(id: "sat_lens", symbol: "wand.and.stars",                     label: "Lens",  dockSlotX: 158, isPermanent: true, isDocked: false, pos: SIMD2<Float>(154, -46),  vel: .zero, radiusPt: 44),
            LiquidToolOrb(id: "sat_drop", symbol: "drop.fill",                          label: "Drop",  dockSlotX: -162, isPermanent: true, isDocked: false, pos: SIMD2<Float>(-160, 52), vel: .zero, radiusPt: 40)
        ]
        orbPos = SIMD2<Float>(154, -46)
        dockOffset = .zero
        dockVel = .zero
        if emitRipple && stageRectPt.width > 20 {
            emitLiquidRipple(at: SIMD2<Float>(Float(stageRectPt.midX), Float(stageRectPt.midY)), amplitude: 1.0)
            dockJiggleAmp = 0.14
            dockJigglePhase = 0
        }
    }

    private func emitLiquidRipple(at centerPt: SIMD2<Float>, amplitude: Float = 0.85) {
        if liquidRipples.count >= 3 { liquidRipples.removeFirst() }
        liquidRipples.append(LiquidRipple(centerPt: centerPt, age: 0.0, amplitude: amplitude))
    }

    private func spawnMitosisOrb() {
        let maxTotal = 9 // + 1 central dock = 10 SDF shapes max
        if liquidOrbs.count >= maxTotal {
            fuseAllLiquidOrbs()
            return
        }
        let symbols = ["circle.hexagongrid.fill", "sun.max.fill", "waveform", "camera.aperture", "flame.fill"]
        let idx = liquidBudCounter
        liquidBudCounter += 1
        let angle = Float(idx) * 2.09439 + 0.55
        let launchSpeed: Float = 290.0
        let startPos = SIMD2<Float>(cosf(angle) * 58.0, sinf(angle) * 34.0)
        let vel = SIMD2<Float>(cosf(angle) * launchSpeed, sinf(angle) * launchSpeed * 0.72)
        liquidOrbs.append(LiquidToolOrb(
            id: "bud_\(idx)",
            symbol: symbols[idx % symbols.count],
            label: "Orb",
            dockSlotX: 0,
            isPermanent: false,
            isDocked: false,
            pos: startPos,
            vel: vel,
            radiusPt: 34.0,
            jiggleAmp: 0.24,
            jigglePhase: 0
        ))
        dockJiggleAmp = 0.14
        dockJigglePhase = 0
        if stageRectPt.width > 20 {
            emitLiquidRipple(at: SIMD2<Float>(Float(stageRectPt.midX) + startPos.x, Float(stageRectPt.midY) + startPos.y), amplitude: 1.0)
        }
        fireSwipeHaptic()
    }

    private func fuseAllLiquidOrbs() {
        autoOrbit = false
        liquidOrbs.removeAll { !$0.isPermanent }
        for i in 0..<liquidOrbs.count {
            if i < 4 {
                liquidOrbs[i].isDocked = true
                let target = SIMD2<Float>(liquidOrbs[i].dockSlotX, 0)
                liquidOrbs[i].vel = (target - liquidOrbs[i].pos) * 5.0
                liquidOrbs[i].jiggleAmp = 0.18
            } else {
                let target = (i == 4) ? SIMD2<Float>(148, -42) : SIMD2<Float>(-152, 48)
                liquidOrbs[i].vel = (target - liquidOrbs[i].pos) * 4.5
                liquidOrbs[i].jiggleAmp = 0.18
            }
        }
        dockJiggleAmp = 0.16
        dockJigglePhase = 0
        if stageRectPt.width > 20 {
            emitLiquidRipple(at: SIMD2<Float>(Float(stageRectPt.midX), Float(stageRectPt.midY)), amplitude: 1.1)
        }
        fireSwipeHaptic()
    }

    public func resetSwipeInbox(animated: Bool = true) {
        cancelActiveSwipeGesture()
        swipeScroll.snapTo(0)
        let seeds: [(String, String, SIMD4<Float>, String, String, String, Bool, Bool)] = [
            ("Nils Lindholm", "NL", SIMD4<Float>(0.20, 0.48, 0.96, 1), "Swipe actions without UICollectionView?", "Try dragging or two-finger swiping any row left or right — full Force Touch haptics + spring collapse.", "Just now", true, true),
            ("Maja Lindqvist", "ML", SIMD4<Float>(0.18, 0.72, 0.62, 1), "Lofoten Twilight Selects", "Uploaded the 16-bit Display P3 plates from Reinefjord — shadow rolloff holds cleanly on retina.", "8m ago", true, false),
            ("Erik Solberg", "ES", SIMD4<Float>(0.95, 0.52, 0.20, 1), "120 Hz Metal Reflow Benchmarks", "Chunked O(N/256) reflow hit 0.40 ms across 543k blocks during simultaneous resize + scrub.", "24m ago", true, false),
            ("Sora Takahashi", "ST", SIMD4<Float>(0.88, 0.32, 0.56, 1), "Liquid Glass Meniscus Calibration", "Measured 0.31/255 avg MAE across 6 scenes using 8 O(1) passes (~10x fewer passes at 10 cards).", "1h ago", false, false),
            ("Jonas Berg", "JB", SIMD4<Float>(0.58, 0.38, 0.95, 1), "Copenhagen Print Proof", "Uncoated paper proofs arrive Thursday morning; swipe left to snooze or pull past threshold to delete.", "2h ago", false, false),
            ("Klara Holm", "KH", SIMD4<Float>(0.22, 0.74, 0.38, 1), "Gothenburg Greenhouse Shoot", "Micro-droplet macro shots look crisp behind dark and light frosted glass cards.", "4h ago", false, false),
            ("Amara Osei", "AO", SIMD4<Float>(0.94, 0.66, 0.14, 1), "Zero-Hz Idle Power Audit", "Verified CADisplayLink pauses completely at rest and volatile surfaces reclaim GPU memory.", "Yesterday", false, false),
            ("Theo Martin", "TM", SIMD4<Float>(0.26, 0.66, 0.94, 1), "VoiceOver & IME Verification", "Every row exposes native NSAccessibility labels and actions straight off the single host NSView.", "Yesterday", false, false)
        ]
        if animated && swipeRows.count == seeds.count {
            for i in 0..<swipeRows.count {
                let wasDismissed = swipeRows[i].isDismissed
                swipeRows[i].isDismissed = false
                swipeRows[i].dismissKind = ""
                swipeRows[i].isPinned = seeds[i].7
                swipeRows[i].isUnread = seeds[i].6
                if reduceMotion {
                    swipeRows[i].offsetX.snap(to: 0)
                    swipeRows[i].heightScale.snap(to: 1)
                    swipeRows[i].fullSwipeMorph.snap(to: 0)
                } else {
                    // Snap dismissed rows' horizontal offset to 0 so restoring them smoothly grows height without flashing action trays
                    if wasDismissed {
                        swipeRows[i].offsetX.snap(to: 0)
                        swipeRows[i].fullSwipeMorph.snap(to: 0)
                    } else {
                        swipeRows[i].offsetX.animate(to: 0)
                        swipeRows[i].fullSwipeMorph.animate(to: 0)
                    }
                    swipeRows[i].heightScale.animate(to: 1)
                }
            }
            swipeLastActionToast = nil
            swipeLastDismissedIndex = nil
            swipeToastAlpha = 0
            swipeToastRectPt = .zero
            return
        }
        swipeRows = seeds.enumerated().map { idx, s in
            SwipeRowItem(
                id: "lab7_swipe_row_\(idx)",
                sender: s.0,
                initials: s.1,
                avatarColor: s.2,
                subject: s.3,
                preview: s.4,
                time: s.5,
                isUnread: s.6,
                isPinned: s.7,
                offsetX: Spring1D.apple(response: 0.32, dampingFraction: 0.82, initial: 0),
                heightScale: Spring1D.apple(response: 0.34, dampingFraction: 0.86, initial: 1),
                fullSwipeMorph: Spring1D.apple(response: 0.19, dampingFraction: 0.85, initial: 0)
            )
        }
        swipeLastActionToast = nil
        swipeLastDismissedIndex = nil
        swipeToastAlpha = 0
    }

    public var windowShatter: WindowShatterEngine?
    public var lastPhotoBtnRectPt: CGRect = .zero
    public var lastWindowShatterBtnRectPt: CGRect = .zero
    public var lastModePillRectsPt: [String: CGRect] = [:]
    private var pendingPhotoWindowShatter: Bool = false

    public func syncShardsToWindowShatter(active: Bool, originDelta: CGPoint = .zero) {
        if active {
            if abs(originDelta.x) > 0.5 || abs(originDelta.y) > 0.5 {
                shardCardRect = shardCardRect.offsetBy(dx: originDelta.x, dy: originDelta.y)
                for i in 0..<shards.count {
                    shards[i].x += Float(originDelta.x)
                    shards[i].y += Float(originDelta.y)
                }
            }
            if !isDisintegrated {
                // Delay photo shatter by 1.5s in lockstep with the window backing so live UI controls detach first!
                pendingPhotoWindowShatter = true
            }
        } else {
            pendingPhotoWindowShatter = false
            isDisintegrated = false
        }
    }

    public func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        var active = false
        switch mode {
        case .metaballs:
            // Advance traveling capillary ripple waves
            for ri in (0..<liquidRipples.count).reversed() {
                liquidRipples[ri].age += dt
                if liquidRipples[ri].age > 1.75 {
                    liquidRipples.remove(at: ri)
                } else {
                    active = true
                }
            }
            // Damped elastic parent dock recoil spring
            let dockF = -dockOffset * 220.0 - dockVel * 17.5
            dockVel += dockF * dt
            dockOffset += dockVel * dt
            if length(dockOffset) > 0.15 || length(dockVel) > 0.5 { active = true } else { dockOffset = .zero; dockVel = .zero }
            if dockJiggleAmp > 0.002 {
                dockJigglePhase += dt * 24.0
                dockJiggleAmp *= expf(-6.2 * dt)
                active = true
            } else {
                dockJiggleAmp = 0
            }

            let maxX = max(140.0, Float(stageRectPt.width) * 0.43)
            let maxY = max(90.0, Float(stageRectPt.height) * 0.39)

            if autoOrbit && draggingLiquidOrbIndex == nil {
                orbitTime += dt
                active = true
            }

            for i in 0..<liquidOrbs.count {
                if liquidOrbs[i].jiggleAmp > 0.002 {
                    liquidOrbs[i].jigglePhase += dt * 26.0
                    liquidOrbs[i].jiggleAmp *= expf(-5.8 * dt)
                    active = true
                } else {
                    liquidOrbs[i].jiggleAmp = 0
                }
                if draggingLiquidOrbIndex == i {
                    active = true
                    continue
                }
                if liquidOrbs[i].isDocked {
                    let target = SIMD2<Float>(liquidOrbs[i].dockSlotX, 0) + dockOffset
                    let delta = target - liquidOrbs[i].pos
                    liquidOrbs[i].vel += (delta * 260.0 - liquidOrbs[i].vel * 20.0) * dt
                    liquidOrbs[i].pos += liquidOrbs[i].vel * dt
                    if length(delta) > 0.25 || length(liquidOrbs[i].vel) > 0.8 { active = true }
                } else if autoOrbit && (liquidOrbs[i].id == "sat_lens" || liquidOrbs[i].id == "sat_drop") {
                    let t = orbitTime
                    let target: SIMD2<Float>
                    if liquidOrbs[i].id == "sat_lens" {
                        target = SIMD2<Float>(154.0 + cosf(t * 1.15) * 48.0 - 24.0, -46.0 + sinf(t * 1.55) * 58.0)
                    } else {
                        target = SIMD2<Float>(-160.0 + sinf(t * 0.95) * 44.0 + 18.0, 52.0 + cosf(t * 1.35) * 54.0)
                    }
                    let prev = liquidOrbs[i].pos
                    liquidOrbs[i].pos += (target - liquidOrbs[i].pos) * min(1.0, dt * 6.5)
                    liquidOrbs[i].vel = (liquidOrbs[i].pos - prev) / max(0.004, dt)
                    active = true
                } else {
                    for j in 0..<liquidOrbs.count where j != i && !liquidOrbs[j].isDocked {
                        let dVec = liquidOrbs[j].pos - liquidOrbs[i].pos
                        let dist = length(dVec)
                        let minSep = liquidOrbs[i].radiusPt + liquidOrbs[j].radiusPt + 12.0
                        if dist > 4.0 && dist < minSep {
                            let push = (minSep - dist) / minSep
                            liquidOrbs[i].vel -= (dVec / dist) * push * 320.0 * dt
                        } else if dist >= minSep && dist < minSep + 64.0 {
                            liquidOrbs[i].vel += (dVec / dist) * 28.0 * dt
                        }
                    }
                    liquidOrbs[i].pos += liquidOrbs[i].vel * dt
                    liquidOrbs[i].vel *= expf(-2.6 * dt)
                    let rLimX = maxX - liquidOrbs[i].radiusPt
                    let rLimY = maxY - liquidOrbs[i].radiusPt
                    var bounced = false
                    if liquidOrbs[i].pos.x < -rLimX { liquidOrbs[i].pos.x = -rLimX; liquidOrbs[i].vel.x = abs(liquidOrbs[i].vel.x) * 0.78; bounced = true }
                    if liquidOrbs[i].pos.x >  rLimX { liquidOrbs[i].pos.x =  rLimX; liquidOrbs[i].vel.x = -abs(liquidOrbs[i].vel.x) * 0.78; bounced = true }
                    if liquidOrbs[i].pos.y < -rLimY { liquidOrbs[i].pos.y = -rLimY; liquidOrbs[i].vel.y = abs(liquidOrbs[i].vel.y) * 0.78; bounced = true }
                    if liquidOrbs[i].pos.y >  rLimY { liquidOrbs[i].pos.y =  rLimY; liquidOrbs[i].vel.y = -abs(liquidOrbs[i].vel.y) * 0.78; bounced = true }
                    if bounced {
                        liquidOrbs[i].jiggleAmp = min(0.24, liquidOrbs[i].jiggleAmp + 0.14)
                        if stageRectPt.width > 20 {
                            emitLiquidRipple(at: SIMD2<Float>(Float(stageRectPt.midX) + liquidOrbs[i].pos.x, Float(stageRectPt.midY) + liquidOrbs[i].pos.y), amplitude: 0.65)
                        }
                    }
                    if length(liquidOrbs[i].vel) > 3.5 { active = true }
                }
            }
            if liquidOrbs.count > 4 {
                orbPos = liquidOrbs[4].pos
                orbVel = liquidOrbs[4].vel
            }
        case .reflow:
            break
        case .springChoreography:
            if swipeScroll.step(dt: dt) { active = true }
            for i in 0..<swipeRows.count {
                if draggingSwipeRowIndex != i && swipeTrackpadRowIndex != i {
                    if swipeRows[i].offsetX.step(dt: dt) { active = true }
                }
                if swipeRows[i].heightScale.step(dt: dt) { active = true }
                if swipeRows[i].fullSwipeMorph.step(dt: dt) { active = true }
            }
            if swipeLastActionToast != nil && swipeToastAlpha < 0.99 {
                swipeToastAlpha = min(1.0, swipeToastAlpha + dt * 6.0)
                active = true
            }
        case .shardDissolve:
            guard shardCardRect.width > 10 else { break }
            let cardW = Float(max(240, shardCardRect.width))
            let cardH = Float(max(140, shardCardRect.height))
            let cellW = cardW / 16.0
            let cellH = cardH / 9.0
            let originX = Float(shardCardRect.minX)
            let originY = Float(shardCardRect.minY)
            let pointerMovedRecently: Bool
            if let pt = latestPointerPt {
                if let prev = lastRepulsionPointerPt {
                    if hypot(pt.x - prev.x, pt.y - prev.y) > 1.5 {
                        lastRepulsionPointerPt = pt
                        lastPointerMoveTime = now
                    }
                } else {
                    lastRepulsionPointerPt = pt
                    lastPointerMoveTime = now
                }
                pointerMovedRecently = (now - lastPointerMoveTime) < 0.65
            } else {
                lastRepulsionPointerPt = nil
                pointerMovedRecently = false
            }
            let fullWinShatter = (windowShatter?.phase == .shattered)
            let fullWinReforming = (windowShatter?.phase == .reforming)
            if fullWinShatter && pendingPhotoWindowShatter {
                if (windowShatter?.elapsedSec ?? 0) >= WindowShatterEngine.backingAndPhotoDelaySec {
                    pendingPhotoWindowShatter = false
                    isDisintegrated = true
                    for i in 0..<shards.count {
                        let ang = Float(i) * 1.618034 * 6.283
                        let spd = 55.0 + Float((i * 37) % 100) * 1.05
                        shards[i].vx = cosf(ang) * spd
                        shards[i].vy = sinf(ang) * spd * 0.65 - 52.0
                    }
                }
                active = true
            }
            let floorY = fullWinShatter ? (Float(viewportPt.height) - cellH - 22.0) : (Float(stageRectPt.maxY) - cellH - 12.0)
            let minXBound: Float = fullWinShatter ? 14.0 : (Float(stageRectPt.minX) + 8.0)
            let maxXBound: Float = fullWinShatter ? (Float(viewportPt.width) - cellW - 14.0) : (Float(stageRectPt.maxX) - cellW - 8.0)
            let minYBound: Float = fullWinShatter ? 8.0 : (Float(stageRectPt.minY) + 8.0)
            let grav: Float = fullWinShatter ? 350.0 : 90.0
            for i in 0..<shards.count {
                let homeX = originX + Float(shards[i].col) * cellW
                let homeY = originY + Float(shards[i].row) * cellH
                if isDisintegrated {
                    // Swirling cursor repulsion while pointer is moving (stationary pointer lets floor-settled shards sleep to 0 Hz!)
                    var pushedByCursor = false
                    if pointerMovedRecently, let pt = latestPointerPt {
                        let dx = (shards[i].x + cellW * 0.5) - Float(pt.x)
                        let dy = (shards[i].y + cellH * 0.5) - Float(pt.y)
                        let dist2 = dx * dx + dy * dy + 260.0
                        if dist2 < 22000 {
                            let force: Float = fullWinShatter ? (85000.0 / dist2) : (160000.0 / dist2)
                            shards[i].vx += (dx / sqrtf(dist2)) * force * dt
                            shards[i].vy += (dy / sqrtf(dist2)) * force * dt
                            pushedByCursor = true
                        }
                    }
                    let onFloor = shards[i].y >= floorY - 0.5
                    let speed = hypotf(shards[i].vx, shards[i].vy)
                    if onFloor && !pushedByCursor && speed < 5.0 {
                        // Cleanly settle on floor so display link can drop to 0 Hz at rest!
                        shards[i].y = floorY
                        shards[i].vx = 0
                        shards[i].vy = 0
                    } else {
                        // Calm Shatter Photo-style low-G drift & soft floor settle
                        shards[i].vy += grav * dt
                        shards[i].vx *= expf(-1.25 * dt)
                        shards[i].vy *= expf(-1.25 * dt)
                        shards[i].x += shards[i].vx * dt
                        shards[i].y += shards[i].vy * dt
                        if shards[i].y < minYBound {
                            shards[i].y = minYBound
                            shards[i].vy = abs(shards[i].vy) * 0.35
                        } else if shards[i].y > floorY {
                            shards[i].y = floorY
                            shards[i].vy = abs(shards[i].vy) < (fullWinShatter ? 42.0 : 12.0) ? 0 : -abs(shards[i].vy) * (fullWinShatter ? 0.24 : 0.58)
                            shards[i].vx *= 0.82
                        }
                        if shards[i].x < minXBound {
                            shards[i].x = minXBound
                            shards[i].vx = abs(shards[i].vx) * 0.45
                        } else if shards[i].x > maxXBound {
                            shards[i].x = maxXBound
                            shards[i].vx = -abs(shards[i].vx) * 0.45
                        }
                        active = true
                    }
                } else {
                    // Silky magnetic spring back into the solid card (matches calm ~1.3s Window Shatter reform!)
                    let dx = homeX - shards[i].x
                    let dy = homeY - shards[i].y
                    let springK: Float = fullWinReforming ? 28.0 : 75.0
                    let springDamp: Float = fullWinReforming ? 10.6 : 12.0
                    shards[i].vx += (dx * springK - shards[i].vx * springDamp) * dt
                    shards[i].vy += (dy * springK - shards[i].vy * springDamp) * dt
                    shards[i].x += shards[i].vx * dt
                    shards[i].y += shards[i].vy * dt
                    if abs(dx) > 0.35 || abs(dy) > 0.35 || abs(shards[i].vx) > 2 || abs(shards[i].vy) > 2 {
                        active = true
                    } else {
                        shards[i].x = homeX
                        shards[i].y = homeY
                        shards[i].vx = 0
                        shards[i].vy = 0
                    }
                }
            }
        case .vectorEDR:
            if vectorAnimate && !reduceMotion {
                vectorTime += dt
                active = true
            }
            if vectorSplit.step(dt: dt, reduceMotion: reduceMotion) { active = true }
            if morphClusterA.step(dt: dt, reduceMotion: reduceMotion) { active = true }
            if morphClusterB.step(dt: dt, reduceMotion: reduceMotion) { active = true }
            if !vectorRippleRings.isEmpty {
                if reduceMotion {
                    vectorRippleRings.removeAll()
                } else {
                    for i in vectorRippleRings.indices { vectorRippleRings[i].age += dt }
                    vectorRippleRings.removeAll { $0.age >= 0.72 }
                    if !vectorRippleRings.isEmpty { active = true }
                }
            }
            if vectorCardMorph.step(dt: dt, reduceMotion: reduceMotion) { active = true }
        }
        return active
    }

    public func buildScene(ctx: RenderContext, rect: CGRect, hoveredID: String?, pointerPt: CGPoint?, device: MTLDevice? = nil) {
        latestPointerPt = pointerPt
        // Calm obsidian/studio backdrop (zero graph-paper grid distracting from motion physics!)
        ctx.backdrop.style = .contours
        ctx.backdrop.intensity = 0.55

        let pad: CGFloat = 18
        let bar = CGRect(x: rect.minX + pad, y: rect.minY + 4, width: rect.width - pad * 2, height: 38)
        lastBarRectPt = bar
        stageRectPt = CGRect(x: rect.minX + pad, y: bar.maxY + 10, width: rect.width - pad * 2, height: max(200, rect.maxY - bar.maxY - 18))
        ctx.recordNamedRect("lab7_stage", rectPt: stageRectPt)

        // Sub-mode switcher pills: each pill detaches as its own live clickable rigid body during Window Shatter!
        let modeGap: CGFloat = bar.width < 940 ? 4.0 : 6.0
        let modePillW: CGFloat = bar.width < 940 ? 74.0 : min(98.0, max(78.0, (bar.width - 420.0) / CGFloat(Mode.allCases.count)))
        var cx = bar.minX
        lastModePillRectsPt.removeAll(keepingCapacity: true)
        for m in Mode.allCases {
            let id = "lab7_mode_\(m.rawValue)"
            let pillR = CGRect(x: cx, y: bar.minY + 4, width: modePillW, height: 30)
            lastModePillRectsPt["shatter_mode_\(m.rawValue)"] = pillR
            let emitPill: () -> Void = {
                _ = ctx.eraButton(id: id, rect: pillR, label: m.rawValue, style: self.mode == m ? .primary : .glass, isSelected: self.mode == m, isHovered: hoveredID == id, role: .tab, fontSizePt: bar.width < 880 ? 11.0 : 11.5, radiusPt: 15, layer: .glassChrome, zOrder: 60)
            }
            if let ws = windowShatter, ws.isActive {
                ws.wrap(ctx: ctx, id: "shatter_mode_\(m.rawValue)", homeRectPt: pillR, emitPill)
            } else {
                emitPill()
            }
            cx += modePillW + modeGap
        }
        let rightControlsMinX = cx + 10.0

        switch mode {
        case .metaballs:
            buildMetaballs(ctx: ctx, bar: bar, stage: stageRectPt, rightControlsMinX: rightControlsMinX, hoveredID: hoveredID, device: device)
        case .reflow:
            break // Rendered cleanly via LivingTextAndXRayLab.buildEmbeddedLivingText inside Motion!
        case .springChoreography:
            buildSpringChoreography(ctx: ctx, bar: bar, stage: stageRectPt, rightControlsMinX: rightControlsMinX, hoveredID: hoveredID, device: device)
        case .shardDissolve:
            buildShardDissolve(ctx: ctx, bar: bar, stage: stageRectPt, hoveredID: hoveredID, device: device)
        case .vectorEDR:
            buildVectorEDRLab(ctx: ctx, bar: bar, stage: stageRectPt, rightControlsMinX: rightControlsMinX, hoveredID: hoveredID, device: device)
        }
    }

    private func buildVectorEDRLab(ctx: RenderContext, bar: CGRect, stage: CGRect, rightControlsMinX: CGFloat, hoveredID: String?, device: MTLDevice?) {
        let edrW: CGFloat = 116
        let morphW: CGFloat = 104
        let animW: CGFloat = 86
        let edrBtn = CGRect(x: bar.maxX - edrW, y: bar.minY + 4, width: edrW, height: 30)
        let morphBtn = CGRect(x: edrBtn.minX - morphW - 6, y: bar.minY + 4, width: morphW, height: 30)
        let animBtn = CGRect(x: morphBtn.minX - animW - 6, y: bar.minY + 4, width: animW, height: 30)

        ctx.eraButton(id: "lab7_vector_edr_toggle", rect: edrBtn, label: edrEnabled ? "EDR: ON" : "EDR: OFF", symbol: "sun.max.fill", style: edrEnabled ? .primary : .glass, isSelected: edrEnabled, isHovered: hoveredID == "lab7_vector_edr_toggle", fontSizePt: 11.5, radiusPt: 15, layer: .glassChrome, zOrder: 62)
        if morphBtn.minX >= rightControlsMinX {
            ctx.eraButton(id: "lab7_vector_morph_toggle", rect: morphBtn, label: vectorMorphExpanded ? "Compact" : "Morph", symbol: "rectangle.expand.vertical", style: vectorMorphExpanded ? .primary : .glass, isSelected: vectorMorphExpanded, isHovered: hoveredID == "lab7_vector_morph_toggle", fontSizePt: 11.5, radiusPt: 15, layer: .glassChrome, zOrder: 62)
        }
        if animBtn.minX >= rightControlsMinX {
            ctx.eraButton(id: "lab7_vector_anim_toggle", rect: animBtn, label: vectorAnimate ? "120 Hz" : "Paused", symbol: vectorAnimate ? "pause.fill" : "play.fill", style: .glass, isHovered: hoveredID == "lab7_vector_anim_toggle", fontSizePt: 11.5, radiusPt: 15, layer: .glassChrome, zOrder: 62)
        }

        let split = vectorSplit.resolve(in: stage)
        let leftPane = split.leadingRect.insetBy(dx: 4, dy: 4)
        let rightPane = split.trailingRect.insetBy(dx: 4, dy: 4)

        let divColor = (vectorSplit.isDraggingDivider || hoveredID == "lab7_vector_split")
            ? ctx.palette.accent
            : ctx.palette.borderStrong
        ctx.addRect(CGRect(x: split.dividerLineRect.midX - 1, y: stage.minY + 24, width: 2, height: max(20, stage.height - 48)), radiusPt: 1, fill: divColor, layer: .baseChrome)
        ctx.registerHit(HitRegion(id: "lab7_vector_split", rectPt: split.dividerHitRect, zOrder: 55, role: .group, label: "Split Pane Divider", cursor: .resizeLeftRight))

        let hdrBoost: Float = edrEnabled ? 1.85 : 1.0
        let glowR: Float = edrEnabled ? 8.0 : 3.5

        // Left Pane: Analytical Mode 11 GPU Vector Graphics (Rings, Draggable Cubic Bezier, Sparkline)
        ctx.addRect(leftPane, radiusPt: 18, fill: ctx.palette.surface, border: ctx.palette.border, borderWidthPt: 0.75, layer: .baseChrome)
        ctx.drawText("GPU Analytical Vector Primitives (Mode 11)", xPt: Float(leftPane.minX + 18), yPt: Float(leftPane.minY + 14), role: .semibold, sizePt: 13.5, color: ctx.palette.textPrimary, layer: .baseChrome)
        ctx.drawText(edrEnabled ? "Extended Dynamic Range active (rgba16Float · RGB > 1.0)" : "Zero polygon faceting · Drag Bezier handles P1 / P2 live", xPt: Float(leftPane.minX + 18), yPt: Float(leftPane.minY + 34), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, layer: .baseChrome)

        let topSectionH = min(176.0, max(124.0, leftPane.height * 0.34))
        let ringCenter = CGPoint(x: leftPane.minX + 94, y: leftPane.minY + 56 + topSectionH * 0.48)
        let rOuter: Float = Float(min(62.0, topSectionH * 0.38))
        let sweep1: Float = (.pi * 1.45) + sinf(vectorTime * 1.4) * 0.45
        let sweep2: Float = (.pi * 1.15) + cosf(vectorTime * 1.9) * 0.55
        let start3: Float = vectorTime * 1.1

        ctx.addArc(centerPt: ringCenter, radiusPt: rOuter, startAngleRad: 0, sweepAngleRad: .pi * 2, widthPt: 7, color: ctx.palette.surfaceSubtle, layer: .baseChrome)
        ctx.addArc(centerPt: ringCenter, radiusPt: rOuter + 10, startAngleRad: 0, sweepAngleRad: .pi * 2, widthPt: 1.5, color: ctx.palette.borderStrong, cap: .butt, dashPt: (4, 5, vectorTime * 14), layer: .baseChrome)
        ctx.addArc(centerPt: ringCenter, radiusPt: rOuter, startAngleRad: -.pi * 0.5, sweepAngleRad: sweep1, widthPt: 7, color: SIMD4(0.12 * hdrBoost, 0.62 * hdrBoost, 1.0 * hdrBoost, 1.0), endColor: SIMD4(0.32 * hdrBoost, 0.96 * hdrBoost, 0.72 * hdrBoost, 1.0), cap: .round, glowRadiusPt: glowR, layer: .baseChrome)
        ctx.addArc(centerPt: ringCenter, radiusPt: rOuter - 14, startAngleRad: -.pi * 0.5 + vectorTime * 0.45, sweepAngleRad: sweep2, widthPt: 5.5, color: SIMD4(0.95 * hdrBoost, 0.38 * hdrBoost, 0.68 * hdrBoost, 1.0), endColor: SIMD4(1.0 * hdrBoost, 0.76 * hdrBoost, 0.24 * hdrBoost, 1.0), cap: .butt, glowRadiusPt: glowR * 0.8, layer: .baseChrome)
        ctx.addArc(centerPt: ringCenter, radiusPt: rOuter - 26, startAngleRad: start3, sweepAngleRad: .pi * 1.25, widthPt: 4.0, color: SIMD4(0.58 * hdrBoost, 0.46 * hdrBoost, 1.0 * hdrBoost, 1.0), cap: .round, dashPt: (10, 6, -vectorTime * 22), glowRadiusPt: glowR * 0.6, layer: .baseChrome)

        let pctLbl = "\(Int((min(1.0, sweep1 / (.pi * 2)) * 100).rounded()))%"
        let pctW = ctx.atlas.measureWidth(text: pctLbl, role: .bold, sizePt: 15)
        ctx.drawText(pctLbl, xPt: Float(ringCenter.x - pctW * 0.5), yPt: Float(ringCenter.y - 8), role: .bold, sizePt: 15, color: ctx.palette.textPrimary, layer: .baseChrome)

        let sparkBox = CGRect(x: ringCenter.x + CGFloat(rOuter) + 28, y: leftPane.minY + 62, width: max(80, leftPane.maxX - (ringCenter.x + CGFloat(rOuter) + 46)), height: topSectionH - 16)
        ctx.addRect(sparkBox, radiusPt: 12, fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.5, layer: .baseChrome)
        ctx.drawText("Live 120 Hz Sparkline", xPt: Float(sparkBox.minX + 12), yPt: Float(sparkBox.minY + 10), role: .semibold, sizePt: 11.5, color: ctx.palette.textSecondary, layer: .baseChrome)
        var samples: [Float] = []
        samples.reserveCapacity(36)
        for i in 0..<36 {
            let fi = Float(i)
            let v = 0.52 + 0.24 * sinf(fi * 0.38 + vectorTime * 3.2) + 0.14 * cosf(fi * 0.85 - vectorTime * 1.8)
            samples.append(v)
        }
        let sparkInner = CGRect(x: sparkBox.minX + 12, y: sparkBox.minY + 34, width: max(20, sparkBox.width - 24), height: max(20, sparkBox.height - 46))
        ctx.addSparkline(
            values: samples,
            in: sparkInner,
            minValue: 0.0,
            maxValue: 1.0,
            widthPt: 2.25,
            color: SIMD4(0.18 * hdrBoost, 0.72 * hdrBoost, 1.0 * hdrBoost, 1.0),
            endColor: SIMD4(0.26 * hdrBoost, 0.94 * hdrBoost, 0.62 * hdrBoost, 1.0),
            fillTopColor: SIMD4(0.18 * hdrBoost, 0.78 * hdrBoost, 0.95 * hdrBoost, ctx.palette.isLight ? 0.22 : 0.28),
            fillBottomColor: SIMD4(0.18, 0.78, 0.95, 0.0),
            glowRadiusPt: glowR * 0.8,
            clipPt: sparkBox,
            layer: .baseChrome
        )

        let bezierBox = CGRect(x: leftPane.minX + 16, y: sparkBox.maxY + 14, width: max(80, leftPane.width - 32), height: max(90, leftPane.maxY - sparkBox.maxY - 30))
        lastBezierRectPt = bezierBox
        ctx.addRect(bezierBox, radiusPt: 14, fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.5, layer: .baseChrome)
        ctx.drawText("Draggable Cubic Bezier (dashed tangents + HDR glow)", xPt: Float(bezierBox.minX + 12), yPt: Float(bezierBox.minY + 10), role: .semibold, sizePt: 11.5, color: ctx.palette.textSecondary, layer: .baseChrome)

        let p0 = CGPoint(x: bezierBox.minX + 26, y: bezierBox.maxY - 28)
        let p3 = CGPoint(x: bezierBox.maxX - 26, y: bezierBox.minY + 46)
        let p1 = CGPoint(x: bezierBox.minX + CGFloat(bezierP1Norm.x) * bezierBox.width, y: bezierBox.minY + CGFloat(bezierP1Norm.y) * bezierBox.height)
        let p2 = CGPoint(x: bezierBox.minX + CGFloat(bezierP2Norm.x) * bezierBox.width, y: bezierBox.minY + CGFloat(bezierP2Norm.y) * bezierBox.height)

        let dashCol = ctx.palette.textMuted
        ctx.addLine(from: p0, to: p1, widthPt: 1.25, color: dashCol, dashPt: (5, 4, vectorTime * 18), clipPt: bezierBox, layer: .baseChrome)
        ctx.addLine(from: p3, to: p2, widthPt: 1.25, color: dashCol, dashPt: (5, 4, -vectorTime * 18), clipPt: bezierBox, layer: .baseChrome)
        ctx.addCubicBezier(
            from: p0,
            control1: p1,
            control2: p2,
            to: p3,
            widthPt: 3.25,
            color: SIMD4(0.98 * hdrBoost, 0.34 * hdrBoost, 0.72 * hdrBoost, 1.0),
            endColor: SIMD4(0.18 * hdrBoost, 0.80 * hdrBoost, 1.0 * hdrBoost, 1.0),
            glowRadiusPt: glowR,
            clipPt: bezierBox,
            layer: .baseChrome
        )

        for (handleIdx, pt, label) in [(1, p1, "P1"), (2, p2, "P2")] {
            let hr = CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)
            let active = (draggingBezierHandle == handleIdx) || (hoveredID == "lab7_bezier_\(label)")
            ctx.addRect(hr, radiusPt: 10, fill: active ? ctx.palette.accent : ctx.palette.surface, border: ctx.palette.accent, borderWidthPt: 2.0, clipPt: bezierBox, layer: .baseChrome)
            ctx.drawText(label, xPt: Float(pt.x + 13), yPt: Float(pt.y - 6), role: .monoMedium, sizePt: 10.5, color: ctx.palette.textPrimary, clipPt: bezierBox, layer: .baseChrome)
            ctx.registerHit(HitRegion(id: "lab7_bezier_\(label)", rectPt: hr.insetBy(dx: -6, dy: -6), clipRectPt: bezierBox, zOrder: 52, role: .slider, label: "Bezier Handle \(label)", cursor: .openHand))
        }

        // Right Pane: Dual Independent LiquidGlassMorphField Clusters + 120 Hz MorphGroup
        let photoTex = ShowcasePhotoLibrary.shared.texture(named: "07_color_prism.jpg", device: device)
        ctx.addCard(rightPane, radiusPt: 18, border: ctx.palette.borderStrong, borderWidthPt: 0.75, shadowStrength: 0.45, rgbaTexture: photoTex, proceduralSeed: photoTex == nil ? 0.42 : nil, clipPt: rightPane, layer: .cards)

        let wobbleA = CGFloat(sinf(vectorTime * 1.7) * 26.0)
        let clusterAY = rightPane.minY + 66
        let pillA1 = CGRect(x: rightPane.midX - 118 + wobbleA * 0.4, y: clusterAY, width: 92, height: 38)
        let pillA2 = CGRect(x: rightPane.midX - 44, y: clusterAY, width: 88, height: 38)
        let pillA3 = CGRect(x: rightPane.midX + 26 - wobbleA * 0.4, y: clusterAY, width: 92, height: 38)
        lastMorphClusterARect = pillA1.union(pillA2).union(pillA3).insetBy(dx: -12, dy: -12)
        let edrGlassBoost: Float = edrEnabled ? 0.55 : 0.0
        morphClusterA.beginFrame(smoothKPt: 22.0, frost: 0.24)
        morphClusterA.addCapsule(pillA1)
        morphClusterA.addCapsule(pillA2)
        morphClusterA.addCapsule(pillA3)
        morphClusterA.draw(into: ctx, edrSpecularBoost: edrGlassBoost, clipPt: rightPane, layer: .glassChrome)

        let gPrim = ctx.glassInk(.primary)
        ctx.drawText("Multi-Field SDF #1 · Click", xPt: Float(rightPane.midX - 74), yPt: Float(clusterAY + 11), role: .semibold, sizePt: 12.5, color: gPrim.color, clipPt: rightPane, layer: .glassChrome, vibrancy: gPrim.vibrancy)
        ctx.registerHit(HitRegion(id: "lab7_vector_ripple_a", rectPt: lastMorphClusterARect, clipRectPt: rightPane, zOrder: 52, role: .button, label: "Trigger Liquid Ripple on Field 1", cursor: .pointingHand))

        let wobbleB = CGFloat(cosf(vectorTime * 2.1) * 20.0)
        let clusterBY = rightPane.minY + 162
        let pillB1 = CGRect(x: rightPane.midX - 88 - wobbleB * 0.5, y: clusterBY, width: 98, height: 42)
        let pillB2 = CGRect(x: rightPane.midX - 10 + wobbleB * 0.5, y: clusterBY, width: 98, height: 42)
        lastMorphClusterBRect = pillB1.union(pillB2).insetBy(dx: -16, dy: -16)
        morphClusterB.beginFrame(smoothKPt: 26.0, frost: 0.16)
        morphClusterB.addCapsule(pillB1)
        morphClusterB.addCapsule(pillB2)
        morphClusterB.draw(into: ctx, edrSpecularBoost: edrGlassBoost, clipPt: rightPane, layer: .glassChrome)
        ctx.drawText("Field #2 · Click for Ripple", xPt: Float(rightPane.midX - 74), yPt: Float(clusterBY + 13), role: .semibold, sizePt: 12, color: gPrim.color, clipPt: rightPane, layer: .glassChrome, vibrancy: gPrim.vibrancy)
        ctx.registerHit(HitRegion(id: "lab7_vector_ripple", rectPt: lastMorphClusterBRect, clipRectPt: rightPane, zOrder: 52, role: .button, label: "Trigger Liquid Ripple", cursor: .pointingHand))

        // Crisp expanding optical caustic ring feedback synced to capillary refraction ripples
        for ring in vectorRippleRings {
            let t = max(0, min(1, ring.age / 0.72))
            let eased = 1.0 - powf(1.0 - t, 3.0)
            let radius = 10.0 + eased * 82.0
            let alpha = (1.0 - t) * (1.0 - t) * 0.75
            let ringCol = SIMD4<Float>(1.0, 1.0, 1.0, alpha)
            ctx.addArc(
                centerPt: ring.centerPt,
                radiusPt: radius,
                startAngleRad: 0,
                sweepAngleRad: Float.pi * 2.0 - 0.001,
                widthPt: max(1.0, 2.6 * (1.0 - t)),
                color: ringCol,
                glowRadiusPt: 4.0 * (1.0 - t),
                clipPt: rightPane,
                layer: .glassChrome
            )
        }

        vectorCardMorph.beginFrame()
        let compactR = CGRect(x: rightPane.minX + 20, y: rightPane.maxY - 82, width: min(252, rightPane.width - 40), height: 60)
        let expandedR = CGRect(x: rightPane.minX + 18, y: rightPane.maxY - 196, width: max(120, rightPane.width - 36), height: 174)
        let morphed = vectorCardMorph.resolve(
            id: "vector_morph_card",
            targetRect: vectorMorphExpanded ? expandedR : compactR,
            targetRadiusPt: vectorMorphExpanded ? 20 : 14,
            reduceMotion: reduceMotion
        )
        ctx.addSoftShadow(morphed.rect, radiusPt: morphed.radiusPt, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.34), clipPt: rightPane, layer: .glassChrome)
        ctx.addLiquidGlass(morphed.rect, radiusPt: morphed.radiusPt, strength: 1.0, edrSpecularBoost: edrGlassBoost, clipPt: rightPane, layer: .glassChrome)
        ctx.drawText("MorphGroup · 120 Hz", xPt: Float(morphed.rect.minX + 16), yPt: Float(morphed.rect.minY + 14), role: .semibold, sizePt: 13, color: gPrim.color, clipPt: morphed.rect, layer: .glassChrome, vibrancy: gPrim.vibrancy)
        let subDesc = vectorMorphExpanded
            ? "Continuous critically-damped Spring1D morph across position, size, and corner radius — click card or Morph button to toggle."
            : "Click to expand shared-element morph"
        ctx.drawText(subDesc, xPt: Float(morphed.rect.minX + 16), yPt: Float(morphed.rect.minY + 36), role: .regular, sizePt: 11.5, color: gPrim.color, maxWidthPt: max(40, morphed.rect.width - 32), clipPt: morphed.rect, layer: .glassChrome, vibrancy: gPrim.vibrancy)
        ctx.registerHit(HitRegion(id: "lab7_vector_morph_card", rectPt: morphed.rect, clipRectPt: rightPane, zOrder: 54, role: .button, label: "Morph Card", cursor: .pointingHand))
    }

    private func buildMetaballs(ctx: RenderContext, bar: CGRect, stage: CGRect, rightControlsMinX: CGFloat, hoveredID: String?, device: MTLDevice?) {
        if liquidOrbs.isEmpty { resetLiquidToolbar(emitRipple: false) }
        let compact = (bar.maxX - rightControlsMinX) < 520

        // Keep top-right bar ultra-minimal so the Liquid Dock itself is unmistakably the single living toolbar!
        let sceneW: CGFloat = compact ? 92 : 108
        let sceneBtn = CGRect(x: bar.maxX - sceneW, y: bar.minY + 4, width: sceneW, height: 30)
        ctx.eraButton(id: "lab7_liquid_backdrop", rect: sceneBtn, label: liquidBackdrop.label, symbol: "photo.on.rectangle.angled", style: .glass, isHovered: hoveredID == "lab7_liquid_backdrop", fontSizePt: 11.5, radiusPt: 15, layer: .glassChrome, zOrder: 60)

        // Interactive Crystal <-> Frost Optics slider
        let sliderW = min(168.0, max(0.0, sceneBtn.minX - rightControlsMinX - 8.0))
        if sliderW >= 112 {
            let sliderBox = CGRect(x: sceneBtn.minX - sliderW - 6, y: bar.minY + 4, width: sliderW, height: 30)
            ctx.addLiquidGlass(sliderBox, radiusPt: 15, layer: .glassChrome)
            let frostLbl = ctx.glassInk(.secondary)
            ctx.drawText("Frost", xPt: Float(sliderBox.minX + 11), yPt: Float(sliderBox.minY + 8), role: .semibold, sizePt: 10.5, color: frostLbl.color, layer: .glassChrome, vibrancy: frostLbl.vibrancy)
            let trackR = CGRect(x: sliderBox.minX + 46, y: sliderBox.midY - 2, width: sliderBox.width - 58, height: 4)
            frostSliderRect = CGRect(x: trackR.minX - 8, y: sliderBox.minY, width: trackR.width + 16, height: sliderBox.height)
            ctx.addRect(trackR, radiusPt: 2, fill: ctx.palette.borderStrong, layer: .glassChrome)
            let fillW = trackR.width * CGFloat(max(0, min(1, liquidFrost)))
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 4), radiusPt: 2, fill: ctx.palette.accent, layer: .glassChrome)
            let knobX = trackR.minX + fillW
            ctx.addRect(CGRect(x: knobX - 6.5, y: sliderBox.midY - 6.5, width: 13, height: 13), radiusPt: 6.5, fill: SIMD4<Float>(1, 1, 1, 0.96), border: ctx.palette.borderStrong, borderWidthPt: 0.75, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: "lab7_frost_slider", rectPt: frostSliderRect, zOrder: 62, role: .slider, label: "Glass Frost Opacity", numericValue: Double(liquidFrost), numericRange: 0...1))
        } else {
            frostSliderRect = .zero
        }

        // MARK: Full-Bleed Photography Backdrop (Botanical Dew / Color Prism / Reinefjord Twilight)
        let photoTex = ShowcasePhotoLibrary.shared.texture(named: liquidBackdrop.textureName, device: device)
        ctx.addCard(
            stage,
            radiusPt: 22,
            border: ctx.palette.borderStrong,
            borderWidthPt: 0.75,
            shadowStrength: 0.55,
            rgbaTexture: photoTex,
            proceduralSeed: photoTex == nil ? (0.35 / 13.7) : nil,
            opacity: 1.0,
            clipPt: stage,
            layer: .cards
        )

        // MARK: Build N-Body SDF Shape Array (Index 0 = Elastic Central Liquid Toolbar + 1..9 Live Tool/Mitosis Orbs!)
        let cx = Float(stage.midX)
        let cy = Float(stage.midY)
        let dockWobble = 1.0 + sinf(dockJigglePhase) * dockJiggleAmp
        let dockHalfW: Float = 132.0 * dockWobble
        let dockHalfH: Float = 38.0 / max(0.85, dockWobble)
        let dockCenter = SIMD2<Float>(cx + dockOffset.x, cy + dockOffset.y)

        var sdfShapes: [(centerPt: SIMD2<Float>, halfSizePt: SIMD2<Float>, radiusPt: Float, angleRad: Float)] = [
            (centerPt: dockCenter, halfSizePt: SIMD2<Float>(dockHalfW, dockHalfH), radiusPt: dockHalfH, angleRad: 0.0)
        ]

        for (idx, orb) in liquidOrbs.enumerated() {
            let absCenter = SIMD2<Float>(cx + orb.pos.x, cy + orb.pos.y)
            let speed = length(orb.vel)
            let stretch = orb.isDocked ? 0.0 : min(0.26, speed / 1250.0)
            let jig = 1.0 + sinf(orb.jigglePhase) * orb.jiggleAmp
            let rx = orb.radiusPt * (1.0 + stretch) * jig
            let ry = orb.radiusPt / max(0.75, (1.0 + stretch) * jig)
            let ang = (speed > 25.0 && !orb.isDocked) ? atan2f(orb.vel.y, orb.vel.x) : 0.0
            sdfShapes.append((centerPt: absCenter, halfSizePt: SIMD2<Float>(rx, ry), radiusPt: min(rx, ry), angleRad: ang))
            if idx == 4 {
                ctx.recordNamedRect("lab7_metaball_orb", rectPt: CGRect(x: CGFloat(absCenter.x - orb.radiusPt), y: CGFloat(absCenter.y - orb.radiusPt), width: CGFloat(orb.radiusPt * 2), height: CGFloat(orb.radiusPt * 2)))
            }
        }

        let rippleTuples = liquidRipples.map { (centerPt: $0.centerPt, age: $0.age, amplitude: $0.amplitude) }
        ctx.withOrderedGroup(layer: .glassChrome) {
            ctx.addLiquidField(
                boundsPt: stage,
                shapes: sdfShapes,
                smoothKPt: 46.0,
                frost: liquidFrost,
                ripples: rippleTuples,
                opacity: 1.0,
                clipPt: stage,
                layer: .glassChrome
            )
        }

        // MARK: Live Interactive Control Glyphs & Hit Regions Inside Every Docked & Floating Liquid Vessel!
        // 2014 Yosemite & 2026 Liquid Glass both use live translucent vibrancy materials (dark frosted glass in Dark Mode
        // -> .plusLighter vibrant light glyphs; light frosted glass in Light Mode -> .plusDarker vibrant dark glyphs).
        let useVibrantGlassLabels = (ctx.eraProgress >= 3.5)
        let isGelEra = (ctx.eraProgress >= 1.5 && ctx.eraProgress < 3.5)
        let isLightGlass = ctx.palette.isLight
        let vibIcon = Ink.glassPrimary(isLight: isLightGlass)
        let vibLabelColor: SIMD4<Float> = isLightGlass
            ? SIMD4<Float>(0.70, 0.70, 0.70, 1.0)
            : SIMD4<Float>(0.76, 0.76, 0.76, 1.0)
        let vibLabelMode: GlyphVibrancy = isLightGlass ? .plusDarker : .plusLighter
        let activeAccentCol: SIMD4<Float> = (useVibrantGlassLabels && !isLightGlass)
            ? SIMD4<Float>(0.34, 0.72, 1.0, 1.0)
            : (isGelEra ? SIMD4<Float>(1.0, 0.98, 0.86, 0.98) : ctx.palette.accent)

        ctx.withOrderedGroup(layer: .glassChrome) {
        for orb in liquidOrbs {
            let absX = cx + orb.pos.x
            let absY = cy + orb.pos.y
            let hitR = CGRect(x: CGFloat(absX - orb.radiusPt), y: CGFloat(absY - orb.radiusPt), width: CGFloat(orb.radiusPt * 2), height: CGFloat(orb.radiusPt * 2))
            let isHov = (hoveredID == "lab7_orb_\(orb.id)")
            let isActiveOrb = (orb.id == "auto" && autoOrbit)
            if isHov || isActiveOrb {
                let pillFill: SIMD4<Float>
                if isActiveOrb {
                    pillFill = SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, (useVibrantGlassLabels && !isLightGlass) ? 0.28 : (isGelEra ? 0.34 : 0.16))
                } else {
                    pillFill = (useVibrantGlassLabels ? !isLightGlass : isGelEra)
                        ? SIMD4<Float>(1, 1, 1, 0.14)
                        : SIMD4<Float>(0, 0, 0, 0.08)
                }
                ctx.addRect(hitR.insetBy(dx: 4, dy: 4), radiusPt: max(4, orb.radiusPt - 4), fill: pillFill, clipPt: stage, layer: .glassChrome, bypassStyleTransform: true)
            }
            let symSz: CGFloat = orb.isDocked ? 15.5 : 17.0
            let symY = absY - 6.5
            let lw = Float(ctx.atlas.measureWidth(text: orb.label, role: .semibold, sizePt: 10.5))

            if useVibrantGlassLabels {
                ctx.withLockedModernChrome {
                    if isActiveOrb {
                        ctx.drawSymbol(orb.symbol, centerXPt: absX, centerYPt: symY, pointSize: symSz, role: .semibold, color: activeAccentCol, clipPt: stage, layer: .glassChrome)
                        ctx.drawText(orb.label, xPt: absX - lw * 0.5, yPt: absY + 8.5, role: .semibold, sizePt: 10.5, color: activeAccentCol, clipPt: stage, layer: .glassChrome)
                    } else {
                        ctx.drawSymbol(orb.symbol, centerXPt: absX, centerYPt: symY, pointSize: symSz, role: .semibold, color: vibIcon.color, clipPt: stage, layer: .glassChrome, vibrancy: vibIcon.vibrancy)
                        ctx.drawText(orb.label, xPt: absX - lw * 0.5, yPt: absY + 8.5, role: .semibold, sizePt: 10.5, color: vibLabelColor, clipPt: stage, layer: .glassChrome, vibrancy: vibLabelMode)
                    }
                }
            } else if isGelEra {
                let gelInk = isActiveOrb ? activeAccentCol : SIMD4<Float>(0.98, 0.99, 1.0, 0.96)
                ctx.withLockedModernChrome {
                    ctx.drawSymbol(orb.symbol, centerXPt: absX, centerYPt: symY + 0.8, pointSize: symSz, role: .semibold, color: SIMD4<Float>(0, 0, 0, 0.40), clipPt: stage, layer: .glassChrome)
                    ctx.drawSymbol(orb.symbol, centerXPt: absX, centerYPt: symY, pointSize: symSz, role: .semibold, color: gelInk, clipPt: stage, layer: .glassChrome)
                    ctx.drawText(orb.label, xPt: absX - lw * 0.5, yPt: absY + 9.2, role: .semibold, sizePt: 10.5, color: SIMD4<Float>(0, 0, 0, 0.42), clipPt: stage, layer: .glassChrome)
                    ctx.drawText(orb.label, xPt: absX - lw * 0.5, yPt: absY + 8.5, role: .semibold, sizePt: 10.5, color: gelInk, clipPt: stage, layer: .glassChrome)
                }
            } else {
                let retroInk = isActiveOrb ? ctx.palette.accent : SIMD4<Float>(0.04, 0.04, 0.06, 0.98)
                ctx.drawSymbol(orb.symbol, centerXPt: absX, centerYPt: symY, pointSize: symSz, role: .semibold, color: retroInk, clipPt: stage, layer: .glassChrome)
                ctx.drawText(orb.label, xPt: absX - lw * 0.5, yPt: absY + 8.5, role: .semibold, sizePt: 10.5, color: retroInk, clipPt: stage, layer: .glassChrome)
            }
            ctx.registerHit(HitRegion(id: "lab7_orb_\(orb.id)", rectPt: hitR, clipRectPt: stage, zOrder: 45, role: .button, label: orb.label))
        }
        }
    }

    private func fireSwipeHaptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func rubberBandSwipe(_ raw: Float, limit: Float) -> Float {
        if abs(raw) <= limit { return raw }
        let sign: Float = raw >= 0 ? 1 : -1
        let over = abs(raw) - limit
        return sign * (limit + over * 0.36)
    }

    private func triggerSwipeDismiss(index: Int, kind: String, direction: Float) {
        guard index >= 0 && index < swipeRows.count, !swipeRows[index].isDismissed else { return }
        swipeRows[index].isDismissed = true
        swipeRows[index].dismissKind = kind
        swipeLastDismissedIndex = index
        swipeLastActionToast = "\(kind) “\(swipeRows[index].subject)”"
        swipeToastAlpha = 0.05
        let collapseMorph: Float = (kind == "Deleted") ? 1.0 : 0.0
        if reduceMotion {
            swipeRows[index].offsetX.snap(to: direction * 680)
            swipeRows[index].heightScale.snap(to: 0)
            swipeRows[index].fullSwipeMorph.snap(to: collapseMorph)
        } else {
            swipeRows[index].offsetX.animate(to: direction * 680)
            swipeRows[index].heightScale.animate(to: 0)
            // Keep Deleted solid-red during collapse (never resurrects orange Snooze mid-collapse!)
            swipeRows[index].fullSwipeMorph.snap(to: collapseMorph)
        }
    }

    private func triggerSwipePinToggle(index: Int) {
        guard index >= 0 && index < swipeRows.count, !swipeRows[index].isDismissed else { return }
        swipeRows[index].isPinned.toggle()
        swipeRows[index].isUnread = false
        swipeLastDismissedIndex = nil
        swipeLastActionToast = swipeRows[index].isPinned ? "Pinned “\(swipeRows[index].subject)”" : "Unpinned “\(swipeRows[index].subject)”"
        swipeToastAlpha = 0.05
        if reduceMotion {
            swipeRows[index].offsetX.snap(to: 0)
            swipeRows[index].fullSwipeMorph.snap(to: 0)
        } else {
            swipeRows[index].offsetX.animate(to: 0)
            swipeRows[index].fullSwipeMorph.animate(to: 0)
        }
    }

    private func restoreSwipeRow(_ idx: Int, to targetOffset: Float) {
        guard idx >= 0 && idx < swipeRows.count, !swipeRows[idx].isDismissed else { return }
        let settled: Float
        if targetOffset <= -56 { settled = swipeDetentLeft }
        else if targetOffset >= 42 { settled = swipeDetentRight }
        else { settled = 0 }
        if reduceMotion {
            swipeRows[idx].offsetX.snap(to: settled)
            swipeRows[idx].fullSwipeMorph.snap(to: 0)
        } else {
            swipeRows[idx].offsetX.animate(to: settled)
            swipeRows[idx].fullSwipeMorph.animate(to: 0)
        }
    }

    /// Cleanly cancels any in-flight trackpad or pointer swipe without committing destructive actions.
    public func cancelActiveSwipeGesture() {
        if let idx = swipeTrackpadRowIndex {
            restoreSwipeRow(idx, to: swipeTrackpadRestoreTarget)
            swipeTrackpadRowIndex = nil
        }
        if let idx = draggingSwipeRowIndex {
            restoreSwipeRow(idx, to: swipeDragRestoreTarget)
            draggingSwipeRowIndex = nil
        }
        swipeVelocityX = 0
        swipeGestureTravelX = 0
        swipeMoveSampleCount = 0
        swipeCrossedFullThreshold = false
    }

    private func closeOtherSwipeRows(except keepIndex: Int?) {
        for i in 0..<swipeRows.count where i != keepIndex && !swipeRows[i].isDismissed {
            if abs(swipeRows[i].offsetX.target) > 1 || abs(swipeRows[i].offsetX.position) > 1 {
                if reduceMotion {
                    swipeRows[i].offsetX.snap(to: 0)
                    swipeRows[i].fullSwipeMorph.snap(to: 0)
                } else {
                    swipeRows[i].offsetX.animate(to: 0)
                    swipeRows[i].fullSwipeMorph.animate(to: 0)
                }
            }
        }
    }

    public func handleSwipeVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool) {
        guard mode == .springChoreography else { return }
        if abs(deltaY) > 0.5 {
            closeOtherSwipeRows(except: nil)
        }
        swipeScroll.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
    }

    public func handleSwipeVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool) {
        guard mode == .springChoreography else { return }
        if abs(deltaY) > 0.5 {
            closeOtherSwipeRows(except: nil)
        }
        if isPrecise {
            swipeScroll.applyScrollInput(delta: deltaY, phase: phase, momentumPhase: momentumPhase)
        } else {
            swipeScroll.applyScrollInput(delta: deltaY, phase: [], momentumPhase: [])
        }
    }

    public func handleSwipeHorizontalScroll(deltaX: Float, began: Bool, ended: Bool, isMomentum: Bool = false, cancelled: Bool = false, pointerPt: CGPoint?) -> Bool {
        guard mode == .springChoreography else { return false }
        // CRITICAL: Never let macOS post-flick trackpad momentum re-acquire or continue swiping rows
        // after the user lifts their fingers — one swipe gesture affects strictly one row!
        if isMomentum {
            return true
        }
        let now = CACurrentMediaTime()
        if began {
            // Cancel any in-flight pointer drag cleanly before acquiring trackpad ownership
            if let dragIdx = draggingSwipeRowIndex {
                restoreSwipeRow(dragIdx, to: swipeDragRestoreTarget)
                draggingSwipeRowIndex = nil
            }
            swipeTrackpadRowIndex = nil
            swipeVelocityX = 0
            swipeGestureTravelX = 0
            swipeMoveSampleCount = 0
            swipeLastMoveTime = now
            if let pt = pointerPt,
               !swipeToastRectPt.contains(pt),
               let idx = swipeRows.firstIndex(where: { !$0.isDismissed && $0.lastRectPt.contains(pt) }) {
                swipeTrackpadRowIndex = idx
                swipeTrackpadStartOffset = swipeRows[idx].offsetX.position
                swipeTrackpadRestoreTarget = swipeRows[idx].offsetX.target
                swipeTrackpadRawOffset = swipeTrackpadStartOffset
                closeOtherSwipeRows(except: idx)
                swipeCrossedFullThreshold = (swipeTrackpadStartOffset >= swipeFullThresholdRight) || (swipeTrackpadStartOffset <= swipeFullThresholdLeft)
            }
        }
        guard let idx = swipeTrackpadRowIndex, idx < swipeRows.count, !swipeRows[idx].isDismissed else {
            if ended || cancelled {
                swipeTrackpadRowIndex = nil
                swipeVelocityX = 0
                swipeGestureTravelX = 0
                swipeMoveSampleCount = 0
            }
            return false
        }
        if cancelled {
            restoreSwipeRow(idx, to: swipeTrackpadRestoreTarget)
            swipeTrackpadRowIndex = nil
            swipeVelocityX = 0
            swipeGestureTravelX = 0
            swipeMoveSampleCount = 0
            swipeCrossedFullThreshold = false
            return true
        }
        if !ended {
            // ZeroKitCanvasView passes deltaX in scroll-offset space (-scrollingDeltaX); negating restores
            // AppKit's content-translation direction (matching NSScrollView / NSTableView row swipe behavior).
            let contentDeltaX = -deltaX
            if abs(contentDeltaX) > 0.1 {
                if swipeMoveSampleCount > 0 {
                    let dt = Float(max(0.004, min(0.05, now - swipeLastMoveTime)))
                    let instVel = contentDeltaX / dt
                    swipeVelocityX = (swipeMoveSampleCount == 1) ? instVel : (swipeVelocityX * 0.55 + instVel * 0.45)
                }
                swipeMoveSampleCount += 1
                swipeLastMoveTime = now
                swipeGestureTravelX += contentDeltaX
            }

            swipeTrackpadRawOffset += contentDeltaX
            let clamped = max(-380, min(290, rubberBandSwipe(swipeTrackpadRawOffset, limit: 260)))
            swipeRows[idx].offsetX.snap(to: clamped)
            let isFull = (clamped >= swipeFullThresholdRight) || (clamped <= swipeFullThresholdLeft)
            if isFull != swipeCrossedFullThreshold {
                swipeCrossedFullThreshold = isFull
                fireSwipeHaptic()
            }
            swipeRows[idx].fullSwipeMorph.animate(to: isFull ? 1.0 : 0.0)
            return true
        } else {
            // If fingers paused briefly before lifting, decay stale velocity so a gentle pause doesn't false-trigger a flick
            let idleDt = now - swipeLastMoveTime
            let releaseVel = (idleDt > 0.08 || swipeMoveSampleCount < 2) ? 0.0 : swipeVelocityX
            finishSwipeGesture(
                for: idx,
                startOffset: swipeTrackpadStartOffset,
                gestureTravelX: swipeGestureTravelX,
                velocityX: releaseVel,
                wasTap: false
            )
            swipeTrackpadRowIndex = nil
            swipeVelocityX = 0
            swipeGestureTravelX = 0
            swipeMoveSampleCount = 0
            return true
        }
    }

    private func finishSwipeGesture(for idx: Int, startOffset: Float, gestureTravelX: Float, velocityX: Float, wasTap: Bool) {
        guard idx >= 0 && idx < swipeRows.count, !swipeRows[idx].isDismissed else { return }
        if wasTap && abs(startOffset) > 8 {
            if reduceMotion { swipeRows[idx].offsetX.snap(to: 0) } else { swipeRows[idx].offsetX.animate(to: 0) }
            swipeRows[idx].fullSwipeMorph.animate(to: 0)
            swipeCrossedFullThreshold = false
            return
        }
        let x = swipeRows[idx].offsetX.position
        // Require meaningful displacement in THIS gesture (>= 48pt) so nudging an open detent 10pt never triggers Delete/Pin!
        let fastLeftDismiss = (startOffset <= 10) && (gestureTravelX <= -48) && (x <= -112 && velocityX <= -650)
        let fastRightPin = (startOffset >= -10) && (gestureTravelX >= 48) && (x >= 88 && velocityX >= 600)

        if x <= swipeFullThresholdLeft || fastLeftDismiss {
            if !swipeCrossedFullThreshold { fireSwipeHaptic() }
            triggerSwipeDismiss(index: idx, kind: "Deleted", direction: -1)
        } else if x >= swipeFullThresholdRight || fastRightPin {
            if !swipeCrossedFullThreshold { fireSwipeHaptic() }
            triggerSwipePinToggle(index: idx)
        } else if startOffset > 20 && (x < startOffset - 22 || velocityX < -220) && x > -56 {
            // Clean close from open Pin tray (unless user intentionally dragged past the left detent threshold!)
            if reduceMotion { swipeRows[idx].offsetX.snap(to: 0) } else { swipeRows[idx].offsetX.animate(to: 0) }
            swipeRows[idx].fullSwipeMorph.animate(to: 0)
        } else if startOffset < -20 && (x > startOffset + 22 || velocityX > 220) && x < 42 {
            // Clean close from open Snooze/Delete tray (unless user intentionally dragged past the right detent threshold!)
            if reduceMotion { swipeRows[idx].offsetX.snap(to: 0) } else { swipeRows[idx].offsetX.animate(to: 0) }
            swipeRows[idx].fullSwipeMorph.animate(to: 0)
        } else if x <= -56 || (startOffset <= 10 && x <= -24 && velocityX <= -280) {
            if reduceMotion { swipeRows[idx].offsetX.snap(to: swipeDetentLeft) } else { swipeRows[idx].offsetX.animate(to: swipeDetentLeft) }
            swipeRows[idx].fullSwipeMorph.animate(to: 0)
        } else if x >= 42 || (startOffset >= -10 && x >= 18 && velocityX >= 260) {
            if reduceMotion { swipeRows[idx].offsetX.snap(to: swipeDetentRight) } else { swipeRows[idx].offsetX.animate(to: swipeDetentRight) }
            swipeRows[idx].fullSwipeMorph.animate(to: 0)
        } else {
            if reduceMotion { swipeRows[idx].offsetX.snap(to: 0) } else { swipeRows[idx].offsetX.animate(to: 0) }
            swipeRows[idx].fullSwipeMorph.animate(to: 0)
        }
        swipeCrossedFullThreshold = false
    }

    private func buildSpringChoreography(ctx: RenderContext, bar: CGRect, stage: CGRect, rightControlsMinX: CGFloat, hoveredID: String?, device: MTLDevice?) {
        _ = device
        // Right toolbar: Reset Inbox button (zero overlap at 820pt!)
        let dismissedCount = swipeRows.filter(\.isDismissed).count
        let resetLabel = dismissedCount > 0 ? "Reset Inbox (\(dismissedCount))" : "Reset Inbox"
        let resetW = min(max(118, ceil(CGFloat(ctx.atlas.measureWidth(text: resetLabel, role: .semibold, sizePt: 11.5))) + 46), max(118, bar.maxX - rightControlsMinX))
        let resetBtn = CGRect(x: bar.maxX - resetW, y: bar.minY + 4, width: resetW, height: 30)
        ctx.eraButton(
            id: "lab7_swipe_reset",
            rect: resetBtn,
            label: resetLabel,
            symbol: "arrow.counterclockwise",
            style: dismissedCount > 0 ? .accent : .glass,
            isHovered: hoveredID == "lab7_swipe_reset",
            fontSizePt: 11.5,
            radiusPt: 15,
            layer: .glassChrome,
            zOrder: 60
        )

        // Centered tactile Inbox container matching macOS / iOS grouped inset list craft
        let colW = min(680.0, max(320.0, stage.width - 36))
        let colX = floor(stage.midX - colW * 0.5)
        let headerY = stage.minY + 6
        ctx.drawText("Swipe or drag any row left (Snooze / Delete) or right (Pin) — pull past threshold for haptic full-swipe.", xPt: Float(colX + 4), yPt: Float(headerY), role: .regular, sizePt: 12.0, color: ctx.palette.textSecondary, maxWidthPt: colW - 8, clipPt: stage)

        let listTop = headerY + 26
        let listClip = CGRect(x: colX, y: listTop, width: colW, height: max(160, stage.maxY - listTop - 10))
        swipeListClip = listClip
        ctx.registerScrollZone(id: "lab7_swipe_scroll", rectPt: listClip, isHorizontal: false)
        ctx.registerScrollZone(id: "lab7_swipe_hscroll", rectPt: listClip, isHorizontal: true)

        let baseRowH: CGFloat = 74.0
        let rowGap: CGFloat = 8.0
        var totalH: Float = 8
        for r in swipeRows {
            let hs = max(0, r.heightScale.position)
            if hs > 0.004 {
                totalH += Float((baseRowH + rowGap) * CGFloat(hs))
            }
        }
        swipeScroll.updateExtents(content: totalH + 40, viewport: Float(listClip.height))

        let rowCardFill = ctx.palette.isLight
            ? SIMD4<Float>(1.0, 1.0, 1.0, 0.96)
            : SIMD4<Float>(0.155, 0.158, 0.168, 0.98)
        let rowCardBorder = ctx.palette.isLight
            ? SIMD4<Float>(0, 0, 0, 0.08)
            : SIMD4<Float>(1, 1, 1, 0.08)
        let blueAction = SIMD4<Float>(0.05, 0.48, 0.98, 1.0)
        let orangeAction = SIMD4<Float>(0.96, 0.56, 0.10, 1.0)
        let redAction = SIMD4<Float>(0.92, 0.28, 0.25, 1.0)

        var y = listTop + 4 - CGFloat(swipeScroll.offset)
        for i in 0..<swipeRows.count {
            let hs = max(0, min(1, swipeRows[i].heightScale.position))
            guard hs > 0.005 else {
                swipeRows[i].lastRectPt = .zero
                continue
            }
            let h = baseRowH * CGFloat(hs)
            let slotRect = CGRect(x: colX, y: y, width: colW, height: h)
            swipeRows[i].lastRectPt = slotRect
            y += h + rowGap * CGFloat(hs)

            if slotRect.maxY < listClip.minY - 20 || slotRect.minY > listClip.maxY + 20 { continue }

            let rowClip = slotRect.intersection(listClip)
            guard !rowClip.isEmpty else { continue }

            let dx = CGFloat(swipeRows[i].offsetX.position)
            let morph = CGFloat(max(0, min(1, swipeRows[i].fullSwipeMorph.position)))
            let rowAlpha = Float(min(1.0, hs * 1.35))

            // 1. Underlying action trays (zero dead-zone, continuous morph interpolation, GPU-only symbol scale!)
            let isRowDismissed = swipeRows[i].isDismissed
            if dx > 0.5 {
                let dynGap = min(6.0, dx * 0.35)
                let revealW = max(0, min(colW, dx - dynGap))
                if revealW > 1.0 {
                    let pillRect = CGRect(x: slotRect.minX, y: slotRect.minY, width: revealW, height: h)
                    let cornerR = Float(min(13.0, min(revealW, h) * 0.5))
                    let trayAlpha = rowAlpha * Float(min(1.0, revealW / 12.0))
                    ctx.addRect(pillRect, radiusPt: cornerR, fill: blueAction, opacity: trayAlpha, continuous: true, clipPt: rowClip, layer: .baseChrome)
                    let sym = swipeRows[i].isPinned ? "pin.slash.fill" : "pin.fill"
                    let lbl = swipeRows[i].isPinned ? "Unpin" : "Pin"
                    // Continuous 120Hz spring lerp clamped strictly inside pillRect (zero clipping on rapid reversal!)
                    let restX = pillRect.midX
                    let fullX = max(pillRect.midX, pillRect.maxX - 38)
                    let centerX = restX + (fullX - restX) * morph
                    let labelVis = Float(max(0, min(1, (revealW - 42.0) / 22.0)))
                    let iconY = pillRect.midY - CGFloat(labelVis) * 8.0
                    let symScale = Float(min(1.0, max(0.55, revealW / 40.0))) * Float(1.0 + morph * 0.16)
                    let pillClip = pillRect.intersection(rowClip)
                    ctx.drawSymbol(sym, centerXPt: Float(centerX), centerYPt: Float(iconY), pointSize: 15.0, drawScale: symScale, role: .semibold, color: SIMD4<Float>(1, 1, 1, 0.98 * trayAlpha), clipPt: pillClip, layer: .baseChrome)
                    if labelVis > 0.01 {
                        let tw = Float(ctx.atlas.measureWidth(text: lbl, role: .semibold, sizePt: 11))
                        ctx.drawText(lbl, xPt: Float(centerX) - tw * 0.5, yPt: Float(pillRect.midY + 6), role: .semibold, sizePt: 11, color: SIMD4<Float>(1, 1, 1, 0.96 * trayAlpha * labelVis), clipPt: pillClip, layer: .baseChrome)
                    }
                    if !isRowDismissed {
                        ctx.registerHit(HitRegion(id: "lab7_swipe_pin_\(i)", rectPt: pillRect, clipRectPt: rowClip, zOrder: 30, role: .button, label: "\(lbl) \(swipeRows[i].subject)"))
                    }
                }
            } else if dx < -0.5 {
                let dynGap = min(6.0, (-dx) * 0.35)
                let totalReveal = max(0, min(colW, -dx - dynGap))
                if totalReveal > 1.0 {
                    let trayAlpha = rowAlpha * Float(min(1.0, totalReveal / 12.0))
                    if isRowDismissed && swipeRows[i].dismissKind == "Snoozed" {
                        // Clean single orange Snooze tray while collapsing (no red Delete flash!)
                        let snRect = CGRect(x: slotRect.maxX - totalReveal, y: slotRect.minY, width: totalReveal, height: h)
                        let snCornerR = Float(min(13.0, min(totalReveal, h) * 0.5))
                        let snClip = snRect.intersection(rowClip)
                        ctx.addRect(snRect, radiusPt: snCornerR, fill: orangeAction, opacity: trayAlpha, continuous: true, clipPt: rowClip, layer: .baseChrome)
                        let centerX = min(snRect.midX, snRect.minX + 38)
                        let labelVis = Float(max(0, min(1, (totalReveal - 42.0) / 22.0)))
                        ctx.drawSymbol("clock.fill", centerXPt: Float(centerX), centerYPt: Float(snRect.midY - CGFloat(labelVis) * 8.0), pointSize: 15.0, drawScale: 1.0, role: .semibold, color: SIMD4<Float>(1, 1, 1, 0.98 * trayAlpha), clipPt: snClip, layer: .baseChrome)
                    } else {
                        let snoozeShare = max(0.0, 1.0 - morph)
                        // Continuous gap ramp from 0pt (zero geometric discontinuity at 8pt!)
                        let gapBetween: CGFloat = min(6.0, totalReveal * 0.18) * snoozeShare
                        let snoozeW = max(0, (totalReveal - gapBetween) * 0.48 * snoozeShare)
                        let deleteW = max(0, totalReveal - snoozeW - gapBetween)

                        if snoozeW > 1.0 && snoozeShare > 0.01 {
                            let snRect = CGRect(x: slotRect.maxX - totalReveal, y: slotRect.minY, width: snoozeW, height: h)
                            let snCornerR = Float(min(13.0, min(snoozeW, h) * 0.5))
                            let snAlpha = trayAlpha * Float(snoozeShare)
                            let snClip = snRect.intersection(rowClip)
                            ctx.addRect(snRect, radiusPt: snCornerR, fill: orangeAction, opacity: snAlpha, continuous: true, clipPt: rowClip, layer: .baseChrome)
                            let labelVis = Float(max(0, min(1, (snoozeW - 42.0) / 22.0)))
                            let iconY = snRect.midY - CGFloat(labelVis) * 8.0
                            let symScale = Float(min(1.0, max(0.55, snoozeW / 40.0)))
                            ctx.drawSymbol("clock.fill", centerXPt: Float(snRect.midX), centerYPt: Float(iconY), pointSize: 15.0, drawScale: symScale, role: .semibold, color: SIMD4<Float>(1, 1, 1, 0.98 * snAlpha), clipPt: snClip, layer: .baseChrome)
                            if labelVis > 0.01 {
                                let tw = Float(ctx.atlas.measureWidth(text: "Snooze", role: .semibold, sizePt: 11))
                                ctx.drawText("Snooze", xPt: Float(snRect.midX) - tw * 0.5, yPt: Float(snRect.midY + 6), role: .semibold, sizePt: 11, color: SIMD4<Float>(1, 1, 1, 0.96 * snAlpha * labelVis), clipPt: snClip, layer: .baseChrome)
                            }
                            if !isRowDismissed {
                                ctx.registerHit(HitRegion(id: "lab7_swipe_snooze_\(i)", rectPt: snRect, clipRectPt: rowClip, zOrder: 30, role: .button, label: "Snooze \(swipeRows[i].subject)"))
                            }
                        }

                        if deleteW > 1.0 {
                            let delRect = CGRect(x: slotRect.maxX - deleteW, y: slotRect.minY, width: deleteW, height: h)
                            let delCornerR = Float(min(13.0, min(deleteW, h) * 0.5))
                            let delClip = delRect.intersection(rowClip)
                            ctx.addRect(delRect, radiusPt: delCornerR, fill: redAction, opacity: trayAlpha, continuous: true, clipPt: rowClip, layer: .baseChrome)
                            let restX = delRect.midX
                            let fullX = min(delRect.midX, delRect.minX + 38)
                            let centerX = restX + (fullX - restX) * morph
                            let labelVis = Float(max(0, min(1, (deleteW - 42.0) / 22.0)))
                            let iconY = delRect.midY - CGFloat(labelVis) * 8.0
                            let symScale = Float(min(1.0, max(0.55, deleteW / 40.0))) * Float(1.0 + morph * 0.16)
                            ctx.drawSymbol("trash.fill", centerXPt: Float(centerX), centerYPt: Float(iconY), pointSize: 15.0, drawScale: symScale, role: .semibold, color: SIMD4<Float>(1, 1, 1, 0.98 * trayAlpha), clipPt: delClip, layer: .baseChrome)
                            if labelVis > 0.01 {
                                let tw = Float(ctx.atlas.measureWidth(text: "Delete", role: .semibold, sizePt: 11))
                                ctx.drawText("Delete", xPt: Float(centerX) - tw * 0.5, yPt: Float(delRect.midY + 6), role: .semibold, sizePt: 11, color: SIMD4<Float>(1, 1, 1, 0.96 * trayAlpha * labelVis), clipPt: delClip, layer: .baseChrome)
                            }
                            if !isRowDismissed {
                                ctx.registerHit(HitRegion(id: "lab7_swipe_delete_\(i)", rectPt: delRect, clipRectPt: rowClip, zOrder: 30, role: .button, label: "Delete \(swipeRows[i].subject)"))
                            }
                        }
                    }
                }
            }

            // 2. Sliding foreground message card (crisp 13pt continuous squircle)
            let fgRect = slotRect.offsetBy(dx: dx, dy: 0)
            let fgClip = fgRect.intersection(listClip)
            if !fgClip.isEmpty {
                if abs(dx) > 1 {
                    ctx.addSoftShadow(fgRect, radiusPt: 13, sigmaPt: 8, offsetYPt: 2, color: SIMD4<Float>(0, 0, 0, (ctx.palette.isLight ? 0.10 : 0.30) * rowAlpha), clipPt: listClip, layer: .baseChrome)
                }
                ctx.addRect(fgRect, radiusPt: 13, fill: rowCardFill, border: rowCardBorder, borderWidthPt: 0.75, opacity: rowAlpha, continuous: true, clipPt: listClip, layer: .baseChrome)

                // Unread dot + Avatar
                if swipeRows[i].isUnread {
                    ctx.addRect(CGRect(x: fgRect.minX + 9, y: fgRect.midY - 3.5, width: 7, height: 7), radiusPt: 3.5, fill: ctx.palette.accent, opacity: rowAlpha, clipPt: fgClip, layer: .baseChrome)
                }
                let avRect = CGRect(x: fgRect.minX + 22, y: fgRect.midY - 18, width: 36, height: 36)
                let avBg = SIMD4<Float>(swipeRows[i].avatarColor.x, swipeRows[i].avatarColor.y, swipeRows[i].avatarColor.z, ctx.palette.isLight ? 0.16 : 0.24)
                ctx.addRect(avRect, radiusPt: 18, fill: avBg, opacity: rowAlpha, clipPt: fgClip, layer: .baseChrome)
                let iw = Float(ctx.atlas.measureWidth(text: swipeRows[i].initials, role: .semibold, sizePt: 12.5))
                ctx.drawText(swipeRows[i].initials, xPt: Float(avRect.midX) - iw * 0.5, yPt: Float(avRect.midY - 7.5), role: .semibold, sizePt: 12.5, color: swipeRows[i].avatarColor, opacity: rowAlpha, clipPt: fgClip, layer: .baseChrome)

                // Sender, Time, Pin badge, Subject, Preview
                let textX = fgRect.minX + 68
                let textW = max(80, fgRect.maxX - textX - 16)
                let timeW = CGFloat(ctx.atlas.measureWidth(text: swipeRows[i].time, role: .regular, sizePt: 11))
                ctx.drawText(swipeRows[i].sender, xPt: Float(textX), yPt: Float(fgRect.minY + 11), role: .semibold, sizePt: 13, color: ctx.palette.textPrimary, opacity: rowAlpha, maxWidthPt: max(60, textW - timeW - 26), clipPt: fgClip, layer: .baseChrome)
                if swipeRows[i].isPinned {
                    ctx.drawSymbol("pin.fill", centerXPt: Float(fgRect.maxX - timeW - 24), centerYPt: Float(fgRect.minY + 18), pointSize: 10.5, role: .semibold, color: ctx.palette.accent, opacity: rowAlpha, clipPt: fgClip, layer: .baseChrome)
                }
                ctx.drawText(swipeRows[i].time, xPt: Float(fgRect.maxX - timeW - 14), yPt: Float(fgRect.minY + 12), role: .regular, sizePt: 11, color: ctx.palette.textMuted, opacity: rowAlpha, clipPt: fgClip, layer: .baseChrome)
                ctx.drawText(swipeRows[i].subject, xPt: Float(textX), yPt: Float(fgRect.minY + 29), role: .medium, sizePt: 12.5, color: ctx.palette.textPrimary, opacity: rowAlpha * 0.92, maxWidthPt: textW, clipPt: fgClip, layer: .baseChrome)
                ctx.drawText(swipeRows[i].preview, xPt: Float(textX), yPt: Float(fgRect.minY + 47), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, opacity: rowAlpha, maxWidthPt: textW, clipPt: fgClip, layer: .baseChrome)

                ctx.registerHit(HitRegion(
                    id: swipeRows[i].id,
                    rectPt: fgRect,
                    clipRectPt: listClip,
                    zOrder: 20,
                    role: .row,
                    label: "\(swipeRows[i].sender): \(swipeRows[i].subject)",
                    value: swipeRows[i].isPinned ? "Pinned" : (swipeRows[i].isUnread ? "Unread" : "Read")
                ))
            }
        }

        // Empty-inbox celebration state if user dismissed every single row!
        if swipeRows.allSatisfy(\.isDismissed) {
            let emptyY = listTop + listClip.height * 0.36
            ctx.drawSymbol("checkmark.circle.fill", centerXPt: Float(stage.midX), centerYPt: Float(emptyY), pointSize: 28, role: .medium, color: ctx.palette.good)
            let title = "Inbox Zero"
            let tw = Float(ctx.atlas.measureWidth(text: title, role: .semibold, sizePt: 16))
            ctx.drawText(title, xPt: Float(stage.midX) - tw * 0.5, yPt: Float(emptyY + 22), role: .semibold, sizePt: 16, color: ctx.palette.textPrimary)
            let sub = "Click Reset Inbox above to spring all 8 rows back in."
            let sw = Float(ctx.atlas.measureWidth(text: sub, role: .regular, sizePt: 12.5))
            ctx.drawText(sub, xPt: Float(stage.midX) - sw * 0.5, yPt: Float(emptyY + 46), role: .regular, sizePt: 12.5, color: ctx.palette.textSecondary)
        }

        // Floating Liquid Glass Undo Toast at bottom of stage (recorded for pointer priority above underlying rows!)
        if let toast = swipeLastActionToast, swipeToastAlpha > 0.02 {
            let hasUndo = swipeLastDismissedIndex != nil
            let tw = CGFloat(ctx.atlas.measureWidth(text: toast, role: .medium, sizePt: 12))
            let undoW: CGFloat = hasUndo ? 58 : 0
            let toastW = min(colW, tw + undoW + 34)
            let toastR = CGRect(x: stage.midX - toastW * 0.5, y: stage.maxY - 46, width: toastW, height: 34)
            swipeToastRectPt = toastR
            ctx.addSoftShadow(toastR, radiusPt: 17, sigmaPt: 14, offsetYPt: 6, color: SIMD4<Float>(0, 0, 0, (ctx.palette.isLight ? 0.14 : 0.38) * swipeToastAlpha), layer: .glassChrome)
            ctx.addLiquidGlass(toastR, radiusPt: 17, opacity: swipeToastAlpha, layer: .glassChrome)
            ctx.drawText(toast, xPt: Float(toastR.minX + 16), yPt: Float(toastR.midY - 7.5), role: .medium, sizePt: 12, color: ctx.palette.textPrimary, opacity: swipeToastAlpha, maxWidthPt: toastW - undoW - 28, layer: .glassChrome)
            if hasUndo {
                let uRect = CGRect(x: toastR.maxX - undoW - 5, y: toastR.minY + 4, width: undoW, height: 26)
                ctx.eraButton(id: "lab7_swipe_undo", rect: uRect, label: "Undo", style: .accent, isHovered: hoveredID == "lab7_swipe_undo", fontSizePt: 11, radiusPt: 13, layer: .glassChrome, zOrder: 80)
            }
        } else {
            swipeToastRectPt = .zero
        }
    }

    private func buildShardDissolve(ctx: RenderContext, bar: CGRect, stage: CGRect, hoveredID: String?, device: MTLDevice?) {
        let isWinShattered = (windowShatter?.phase == .shattered)
        let compactBtns = bar.width < 760
        let winBtnW: CGFloat = compactBtns ? 132 : 156
        let photoBtnW: CGFloat = compactBtns ? 124 : 148
        let winBtn = CGRect(x: bar.maxX - winBtnW, y: bar.minY + 4, width: winBtnW, height: 30)
        let actBtn = CGRect(x: winBtn.minX - photoBtnW - 6, y: bar.minY + 4, width: photoBtnW, height: 30)
        lastPhotoBtnRectPt = actBtn
        lastWindowShatterBtnRectPt = winBtn

        let emitPhotoBtn: () -> Void = {
            _ = ctx.eraButton(
                id: "lab7_toggle_shatter",
                rect: actBtn,
                label: self.isDisintegrated ? "Reform Photo" : "Shatter Photo",
                symbol: self.isDisintegrated ? "arrow.triangle.merge" : "sparkles.rectangle.stack",
                style: self.isDisintegrated && !isWinShattered ? .accent : .glass,
                isHovered: hoveredID == "lab7_toggle_shatter",
                fontSizePt: 11.5,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 60
            )
        }
        let emitWinBtn: () -> Void = {
            _ = ctx.eraButton(
                id: "lab7_toggle_shatter_window",
                rect: winBtn,
                label: isWinShattered ? "Reform Window" : "Shatter Window",
                symbol: isWinShattered ? "macwindow.badge.plus" : "macwindow.on.rectangle",
                style: .accent,
                isSelected: isWinShattered,
                isHovered: hoveredID == "lab7_toggle_shatter_window",
                fontSizePt: 11.5,
                radiusPt: 15,
                layer: isWinShattered ? .overlay : .glassChrome,
                zOrder: isWinShattered ? 125 : 68
            )
        }
        if let ws = windowShatter, ws.isActive {
            ws.wrap(ctx: ctx, id: "btn_shatter_photo", homeRectPt: actBtn, emitPhotoBtn)
            ws.wrap(ctx: ctx, id: "btn_shatter_window", homeRectPt: winBtn, emitWinBtn)
        } else {
            emitPhotoBtn()
            emitWinBtn()
        }

        let cardW = min(640, stage.width - 72)
        let cardH = min(384, cardW * 0.62)
        let newRect = CGRect(x: stage.midX - cardW * 0.5, y: stage.midY - cardH * 0.5 - 12, width: cardW, height: cardH)
        let prevRect = shardCardRect
        if shardCardRect.width < 10 {
            shardCardRect = newRect
            let cw = Float(newRect.width) / 16.0
            let ch = Float(newRect.height) / 9.0
            for i in 0..<shards.count {
                shards[i].x = Float(newRect.minX) + Float(shards[i].col) * cw
                shards[i].y = Float(newRect.minY) + Float(shards[i].row) * ch
                shards[i].vx = 0
                shards[i].vy = 0
            }
        } else {
            shardCardRect = newRect
            if !isDisintegrated && prevRect != newRect {
                let cw = Float(newRect.width) / 16.0
                let ch = Float(newRect.height) / 9.0
                for i in 0..<shards.count {
                    shards[i].x = Float(newRect.minX) + Float(shards[i].col) * cw
                    shards[i].y = Float(newRect.minY) + Float(shards[i].row) * ch
                    shards[i].vx = 0
                    shards[i].vy = 0
                }
            }
        }

        let photoTex = ShowcasePhotoLibrary.shared.texture(named: "02_alpine_dusk.jpg", device: device)
        let fullUV: SIMD4<Float> = if let tex = photoTex {
            RenderContext.aspectFillUV(mediaW: Float(tex.width), mediaH: Float(tex.height), targetW: Float(shardCardRect.width), targetH: Float(shardCardRect.height))
        } else {
            SIMD4<Float>(0, 0, 1, 1)
        }

        let cellW = Float(shardCardRect.width) / 16.0
        let cellH = Float(shardCardRect.height) / 9.0
        let du = (fullUV.z - fullUV.x) / 16.0
        let dv = (fullUV.w - fullUV.y) / 9.0

        // When settled & intact, render ONE continuous card with zero internal shard seams (pixel-identical to a single photo!).
        // The instant Shatter is triggered (or while shards are mid-flight reforming), render all 144 exact UV-mapped shards.
        let shardsSettled: Bool = {
            guard !isDisintegrated else { return false }
            for s in shards {
                let hx = Float(shardCardRect.minX) + Float(s.col) * cellW
                let hy = Float(shardCardRect.minY) + Float(s.row) * cellH
                if abs(s.x - hx) > 0.5 || abs(s.y - hy) > 0.5 || abs(s.vx) > 1.0 || abs(s.vy) > 1.0 {
                    return false
                }
            }
            return true
        }()

        let shardClip: CGRect? = (windowShatter?.isActive == true) ? nil : stage
        if shardsSettled, let tex = photoTex {
            ctx.addCard(
                shardCardRect,
                radiusPt: 14,
                border: SIMD4<Float>(1, 1, 1, 0.16),
                borderWidthPt: 0.75,
                shadowStrength: 0.65,
                rgbaTexture: tex,
                uvRectOverride: fullUV,
                clipPt: shardClip,
                layer: .cards
            )
        } else {
            for s in shards {
                let inset: Float = isDisintegrated ? 2.0 : 0.0
                let r = CGRect(x: CGFloat(s.x), y: CGFloat(s.y), width: CGFloat(max(4, cellW - inset)), height: CGFloat(max(4, cellH - inset)))
                if let tex = photoTex {
                    let u0 = fullUV.x + Float(s.col) * du
                    let v0 = fullUV.y + Float(s.row) * dv
                    ctx.addCard(
                        r,
                        radiusPt: isDisintegrated ? 5 : 0,
                        border: SIMD4<Float>(1, 1, 1, isDisintegrated ? 0.28 : 0.0),
                        borderWidthPt: isDisintegrated ? 0.65 : 0.0,
                        shadowStrength: isDisintegrated ? 0.45 : 0.0,
                        rgbaTexture: tex,
                        uvRectOverride: SIMD4<Float>(u0, v0, u0 + du, v0 + dv),
                        clipPt: shardClip,
                        layer: .cards
                    )
                } else {
                    let hueT = Float(s.col) / 16.0
                    let rowT = Float(s.row) / 9.0
                    let col = SIMD4<Float>(0.28 + 0.58 * hueT, 0.24 + 0.56 * (1.0 - rowT), 0.76 - 0.38 * hueT + 0.2 * rowT, 0.94)
                    ctx.addRect(r, radiusPt: isDisintegrated ? 5 : 2, fill: col, border: SIMD4<Float>(1, 1, 1, isDisintegrated ? 0.35 : 0.08), borderWidthPt: 0.6, clipPt: shardClip, layer: .cards)
                }
            }
        }

        if windowShatter?.isActive != true {
            let caption = isDisintegrated
                ? "Sweep your cursor across the 144 shattered shards to swirl them in real time — or click Shatter Window."
                : "Shatter the photo into 144 shards, or click Shatter Window to drop every live UI component onto your desktop."
            let capW = Float(ctx.atlas.measureWidth(text: caption, role: .medium, sizePt: 12))
            ctx.drawText(caption, xPt: Float(stage.midX) - capW * 0.5, yPt: Float(stage.maxY - 26), role: .medium, sizePt: 12, color: ctx.palette.textSecondary, layer: .cardOverlays)
        }
    }

    public func handleAction(id: String) -> Bool {
        if id.hasPrefix("lab7_mode_") {
            let raw = String(id.dropFirst("lab7_mode_".count))
            if let m = Mode(rawValue: raw) {
                mode = m
                return true
            }
        }
        if id == "lab7_swipe_reset" {
            resetSwipeInbox(animated: true)
            return true
        }
        if id == "lab7_swipe_undo", let idx = swipeLastDismissedIndex, idx < swipeRows.count {
            cancelActiveSwipeGesture()
            swipeRows[idx].isDismissed = false
            swipeRows[idx].dismissKind = ""
            swipeRows[idx].offsetX.snap(to: 0)
            swipeRows[idx].fullSwipeMorph.snap(to: 0)
            if reduceMotion {
                swipeRows[idx].heightScale.snap(to: 1)
            } else {
                swipeRows[idx].heightScale.animate(to: 1)
            }
            swipeLastDismissedIndex = nil
            swipeLastActionToast = nil
            swipeToastAlpha = 0
            swipeToastRectPt = .zero
            return true
        }
        if id.hasPrefix("lab7_swipe_pin_"), let idx = Int(id.dropFirst("lab7_swipe_pin_".count)) {
            fireSwipeHaptic()
            triggerSwipePinToggle(index: idx)
            return true
        }
        if id.hasPrefix("lab7_swipe_snooze_"), let idx = Int(id.dropFirst("lab7_swipe_snooze_".count)) {
            fireSwipeHaptic()
            triggerSwipeDismiss(index: idx, kind: "Snoozed", direction: -1)
            return true
        }
        if id.hasPrefix("lab7_swipe_delete_"), let idx = Int(id.dropFirst("lab7_swipe_delete_".count)) {
            fireSwipeHaptic()
            triggerSwipeDismiss(index: idx, kind: "Deleted", direction: -1)
            return true
        }
        switch id {
        case "lab7_toggle_orbit":
            autoOrbit.toggle()
            return true
        case "lab7_liquid_backdrop":
            let all = LiquidBackdrop.allCases
            liquidBackdrop = all[(liquidBackdrop.rawValue + 1) % all.count]
            if stageRectPt.width > 20 {
                emitLiquidRipple(at: SIMD2<Float>(Float(stageRectPt.midX), Float(stageRectPt.midY)), amplitude: 0.9)
            }
            return true
        case "lab7_liquid_mitosis":
            spawnMitosisOrb()
            return true
        case "lab7_liquid_fuse":
            fuseAllLiquidOrbs()
            return true
        case "lab7_orb_auto":
            autoOrbit.toggle()
            return true
        case "lab7_orb_backdrop":
            let all = LiquidBackdrop.allCases
            liquidBackdrop = all[(liquidBackdrop.rawValue + 1) % all.count]
            return true
        case "lab7_orb_mitosis":
            spawnMitosisOrb()
            return true
        case "lab7_orb_fuse":
            fuseAllLiquidOrbs()
            return true
        case "lab7_cycle_k":
            smoothK = smoothK >= 70 ? 22 : smoothK + 16
            return true
        case "lab7_toggle_shatter":
            isDisintegrated.toggle()
            if isDisintegrated {
                for i in 0..<shards.count {
                    let angle = Float(i) * 2.39996
                    let spd: Float = 160 + Float(i % 7) * 42
                    shards[i].vx = cosf(angle) * spd
                    shards[i].vy = sinf(angle) * spd - 140
                }
            }
            return true
        case "lab7_vector_edr_toggle":
            edrEnabled.toggle()
            return true
        case "lab7_vector_morph_toggle", "lab7_vector_morph_card":
            vectorMorphExpanded.toggle()
            return true
        case "lab7_vector_anim_toggle":
            vectorAnimate.toggle()
            return true
        case "lab7_vector_ripple_a":
            if !lastMorphClusterARect.isEmpty {
                let c = CGPoint(x: lastMorphClusterARect.midX, y: lastMorphClusterARect.midY)
                morphClusterA.triggerRipple(at: c, amplitude: 1.5)
                vectorRippleRings.append(VectorRippleRing(centerPt: c, age: 0))
            }
            return true
        case "lab7_vector_ripple":
            if !lastMorphClusterBRect.isEmpty {
                let c = CGPoint(x: lastMorphClusterBRect.midX, y: lastMorphClusterBRect.midY)
                morphClusterB.triggerRipple(at: c, amplitude: 1.5)
                vectorRippleRings.append(VectorRippleRing(centerPt: c, age: 0))
            }
            return true
        default:
            return false
        }
    }

    public func handleHover(pointerPt: CGPoint?) {
        latestPointerPt = pointerPt
    }

    public func isNearOrb(pointPt: CGPoint) -> Bool {
        guard mode == .metaballs, stageRectPt.contains(pointPt) else { return false }
        let rel = SIMD2<Float>(Float(pointPt.x - stageRectPt.midX), Float(pointPt.y - stageRectPt.midY))
        return liquidOrbs.contains { length(rel - $0.pos) <= $0.radiusPt + 12.0 }
    }

    public func handlePointerDown(pointPt: CGPoint) -> Bool {
        if mode == .vectorEDR {
            if vectorSplit.handlePointerDown(at: pointPt, clickCount: 1) {
                return true
            }
            if !lastBezierRectPt.isEmpty && lastBezierRectPt.contains(pointPt) {
                let p1 = CGPoint(x: lastBezierRectPt.minX + CGFloat(bezierP1Norm.x) * lastBezierRectPt.width, y: lastBezierRectPt.minY + CGFloat(bezierP1Norm.y) * lastBezierRectPt.height)
                let p2 = CGPoint(x: lastBezierRectPt.minX + CGFloat(bezierP2Norm.x) * lastBezierRectPt.width, y: lastBezierRectPt.minY + CGFloat(bezierP2Norm.y) * lastBezierRectPt.height)
                if hypot(pointPt.x - p1.x, pointPt.y - p1.y) <= 22 {
                    draggingBezierHandle = 1
                    return true
                }
                if hypot(pointPt.x - p2.x, pointPt.y - p2.y) <= 22 {
                    draggingBezierHandle = 2
                    return true
                }
            }
            if !lastMorphClusterARect.isEmpty && lastMorphClusterARect.contains(pointPt) {
                morphClusterA.triggerRipple(at: pointPt, amplitude: 1.55)
                vectorRippleRings.append(VectorRippleRing(centerPt: pointPt, age: 0))
                return true
            }
            if !lastMorphClusterBRect.isEmpty && lastMorphClusterBRect.contains(pointPt) {
                morphClusterB.triggerRipple(at: pointPt, amplitude: 1.55)
                vectorRippleRings.append(VectorRippleRing(centerPt: pointPt, age: 0))
                return true
            }
            return false
        }
        if mode == .metaballs && frostSliderRect.width > 10 && frostSliderRect.contains(pointPt) {
            isDraggingFrostSlider = true
            let frac = Float(max(0, min(1, (pointPt.x - frostSliderRect.minX - 8) / max(1, frostSliderRect.width - 16))))
            liquidFrost = frac
            return true
        }
        if mode == .metaballs && stageRectPt.contains(pointPt) {
            let rel = SIMD2<Float>(Float(pointPt.x - stageRectPt.midX), Float(pointPt.y - stageRectPt.midY))
            var bestIdx: Int? = nil
            var bestDist: Float = Float.greatestFiniteMagnitude
            for (i, orb) in liquidOrbs.enumerated() {
                let d = length(rel - orb.pos)
                if d <= orb.radiusPt + 14.0 && (d < bestDist || (!orb.isDocked && (bestIdx.map { liquidOrbs[$0].isDocked } ?? false))) {
                    bestDist = d
                    bestIdx = i
                }
            }
            if let idx = bestIdx {
                draggingLiquidOrbIndex = idx
                isDraggingOrb = true
                liquidDragStartPt = pointPt
                liquidDragMoved = false
                liquidOrbs[idx].vel = .zero
                liquidOrbs[idx].jiggleAmp = 0.14
                lastDragPt = pointPt
                lastDragTime = CACurrentMediaTime()
                emitLiquidRipple(at: SIMD2<Float>(Float(pointPt.x), Float(pointPt.y)), amplitude: 0.72)
                return true
            } else {
                emitLiquidRipple(at: SIMD2<Float>(Float(pointPt.x), Float(pointPt.y)), amplitude: 0.95)
                if let satIdx = liquidOrbs.enumerated().filter({ !$0.element.isDocked }).min(by: { length(rel - $0.element.pos) < length(rel - $1.element.pos) })?.offset {
                    autoOrbit = false
                    let pull = rel - liquidOrbs[satIdx].pos
                    liquidOrbs[satIdx].vel = pull * 3.8
                    liquidOrbs[satIdx].jiggleAmp = 0.18
                }
                return true
            }
        }
        if mode == .springChoreography && swipeListClip.contains(pointPt) {
            // Leave the floating Liquid Glass Undo toast (zOrder 80) clickable above underlying rows!
            if !swipeToastRectPt.isEmpty && swipeToastRectPt.contains(pointPt) {
                return false
            }
            if let idx = swipeRows.firstIndex(where: { !$0.isDismissed && $0.lastRectPt.contains(pointPt) }) {
                let fgRect = swipeRows[idx].lastRectPt.offsetBy(dx: CGFloat(swipeRows[idx].offsetX.position), dy: 0)
                // Only grab the row if click landed on the sliding foreground card (leave revealed action buttons clickable!)
                if fgRect.contains(pointPt) {
                    if let tpIdx = swipeTrackpadRowIndex {
                        restoreSwipeRow(tpIdx, to: swipeTrackpadRestoreTarget)
                        swipeTrackpadRowIndex = nil
                    }
                    closeOtherSwipeRows(except: idx)
                    draggingSwipeRowIndex = idx
                    swipeDragStartX = pointPt.x
                    swipeDragStartOffset = swipeRows[idx].offsetX.position
                    swipeDragRestoreTarget = swipeRows[idx].offsetX.target
                    swipeDragDidMove = false
                    swipeGestureTravelX = 0
                    swipeMoveSampleCount = 0
                    swipeVelocityX = 0
                    lastDragPt = pointPt
                    swipeLastMoveTime = CACurrentMediaTime()
                    swipeCrossedFullThreshold = (swipeDragStartOffset >= swipeFullThresholdRight) || (swipeDragStartOffset <= swipeFullThresholdLeft)
                    return true
                }
            }
        }
        if mode == .shardDissolve && stageRectPt.contains(pointPt) {
            // Clicking directly on the photograph shatters it radially from the exact click point (or reforms it)!
            isDisintegrated.toggle()
            if isDisintegrated {
                for i in 0..<shards.count {
                    let dx = shards[i].x - Float(pointPt.x)
                    let dy = shards[i].y - Float(pointPt.y)
                    let len = max(12.0, hypotf(dx, dy))
                    let spd: Float = 220 + Float(i % 7) * 44
                    shards[i].vx = (dx / len) * spd
                    shards[i].vy = (dy / len) * spd - 120
                }
            }
            return true
        }
        return false
    }

    public func handlePointerDrag(pointPt: CGPoint) {
        latestPointerPt = pointPt
        if mode == .vectorEDR {
            if vectorSplit.isDraggingDivider {
                vectorSplit.handlePointerDrag(to: pointPt)
                return
            }
            if let handle = draggingBezierHandle, lastBezierRectPt.width > 20, lastBezierRectPt.height > 20 {
                let nx = Float(max(0.06, min(0.94, (pointPt.x - lastBezierRectPt.minX) / lastBezierRectPt.width)))
                let ny = Float(max(0.16, min(0.92, (pointPt.y - lastBezierRectPt.minY) / lastBezierRectPt.height)))
                if handle == 1 { bezierP1Norm = SIMD2<Float>(nx, ny) }
                else if handle == 2 { bezierP2Norm = SIMD2<Float>(nx, ny) }
                bezierHistory.record(
                    BezierPair(p1: bezierP1Norm, p2: bezierP2Norm),
                    label: "Move Bezier P\(handle)",
                    coalesceKey: "bezier_p\(handle)",
                    timestamp: CACurrentMediaTime()
                )
                return
            }
        }
        if isDraggingFrostSlider && frostSliderRect.width > 10 {
            liquidFrost = Float(max(0, min(1, (pointPt.x - frostSliderRect.minX - 8) / max(1, frostSliderRect.width - 16))))
            return
        }
        if let idx = draggingSwipeRowIndex, idx < swipeRows.count {
            let now = CACurrentMediaTime()
            let stepDx = Float(pointPt.x - lastDragPt.x)
            if abs(stepDx) > 0.1 {
                if swipeMoveSampleCount > 0 {
                    let dt = Float(max(0.004, min(0.05, now - swipeLastMoveTime)))
                    let instVel = stepDx / dt
                    swipeVelocityX = (swipeMoveSampleCount == 1) ? instVel : (swipeVelocityX * 0.55 + instVel * 0.45)
                }
                swipeMoveSampleCount += 1
                swipeLastMoveTime = now
            }
            lastDragPt = pointPt

            let delta = Float(pointPt.x - swipeDragStartX)
            swipeGestureTravelX = delta
            if abs(delta) > 3.5 { swipeDragDidMove = true }
            let raw = swipeDragStartOffset + delta
            let clamped = max(-380, min(290, rubberBandSwipe(raw, limit: 260)))
            swipeRows[idx].offsetX.snap(to: clamped)
            let isFull = (clamped >= swipeFullThresholdRight) || (clamped <= swipeFullThresholdLeft)
            if isFull != swipeCrossedFullThreshold {
                swipeCrossedFullThreshold = isFull
                fireSwipeHaptic()
            }
            swipeRows[idx].fullSwipeMorph.animate(to: isFull ? 1.0 : 0.0)
            return
        }
        guard isDraggingOrb, let idx = draggingLiquidOrbIndex, idx < liquidOrbs.count else { return }
        let now = CACurrentMediaTime()
        let dt = Float(max(0.004, now - lastDragTime))
        let dx = Float(pointPt.x - lastDragPt.x)
        let dy = Float(pointPt.y - lastDragPt.y)
        if hypot(pointPt.x - liquidDragStartPt.x, pointPt.y - liquidDragStartPt.y) > 6.0 {
            liquidDragMoved = true
            if liquidOrbs[idx].id == "sat_lens" || liquidOrbs[idx].id == "sat_drop" {
                autoOrbit = false
            }
        }
        liquidOrbs[idx].pos.x += dx
        liquidOrbs[idx].pos.y += dy
        liquidOrbs[idx].vel = liquidOrbs[idx].vel * 0.4 + SIMD2<Float>(dx / dt, dy / dt) * 0.6

        if liquidOrbs[idx].isDocked {
            let slotHome = SIMD2<Float>(liquidOrbs[idx].dockSlotX, 0)
            let pullVec = liquidOrbs[idx].pos - slotHome
            let pullDist = length(pullVec)
            dockOffset = pullVec * 0.18
            if pullDist > 92.0 {
                liquidOrbs[idx].isDocked = false
                liquidOrbs[idx].jiggleAmp = 0.24
                dockJiggleAmp = 0.16
                dockVel = -pullVec * 2.2
                let midPt = SIMD2<Float>(Float(stageRectPt.midX) + (slotHome.x + liquidOrbs[idx].pos.x) * 0.5, Float(stageRectPt.midY) + liquidOrbs[idx].pos.y * 0.5)
                emitLiquidRipple(at: midPt, amplitude: 1.0)
                fireSwipeHaptic()
            }
        }
        if idx == 4 { orbPos = liquidOrbs[idx].pos; orbVel = liquidOrbs[idx].vel }
        lastDragPt = pointPt
        lastDragTime = now
    }

    public func handleVectorKeyDown(_ event: KeyEvent) -> Bool {
        guard mode == .vectorEDR else { return false }
        if KeyChord.cmd("z").matches(event), let prev = bezierHistory.undo() {
            bezierP1Norm = prev.p1
            bezierP2Norm = prev.p2
            return true
        }
        if KeyChord.cmdShift("z").matches(event), let next = bezierHistory.redo() {
            bezierP1Norm = next.p1
            bezierP2Norm = next.p2
            return true
        }
        return false
    }

    /// Ends any live drag without the tap, dock, or swipe that a release would trigger.
    public func cancelLiveDrag() {
        if draggingBezierHandle != nil {
            draggingBezierHandle = nil
            bezierHistory.sealCoalescingBoundary()
        }
        vectorSplit.handlePointerUp(cancelled: true)
        draggingLiquidOrbIndex = nil
        isDraggingOrb = false
        isDraggingFrostSlider = false
        cancelActiveSwipeGesture()
    }

    public func handlePointerUp() {
        if draggingBezierHandle != nil {
            draggingBezierHandle = nil
            bezierHistory.sealCoalescingBoundary()
        }
        vectorSplit.handlePointerUp()
        if let idx = draggingLiquidOrbIndex, idx < liquidOrbs.count {
            let orb = liquidOrbs[idx]
            if !liquidDragMoved {
                let absPt = SIMD2<Float>(Float(stageRectPt.midX) + orb.pos.x, Float(stageRectPt.midY) + orb.pos.y)
                emitLiquidRipple(at: absPt, amplitude: 0.95)
                liquidOrbs[idx].jiggleAmp = 0.22
                switch orb.id {
                case "auto": autoOrbit.toggle()
                case "backdrop":
                    let all = LiquidBackdrop.allCases
                    liquidBackdrop = all[(liquidBackdrop.rawValue + 1) % all.count]
                case "mitosis": spawnMitosisOrb()
                case "fuse": fuseAllLiquidOrbs()
                default:
                    fireSwipeHaptic()
                }
            } else if idx < 4 && !orb.isDocked {
                let distToDock = hypotf(orb.pos.x * 0.62, orb.pos.y)
                if distToDock < 62.0 {
                    liquidOrbs[idx].isDocked = true
                    liquidOrbs[idx].jiggleAmp = 0.20
                    dockJiggleAmp = 0.14
                    emitLiquidRipple(at: SIMD2<Float>(Float(stageRectPt.midX) + orb.pos.x, Float(stageRectPt.midY) + orb.pos.y), amplitude: 0.9)
                    fireSwipeHaptic()
                }
            }
        }
        draggingLiquidOrbIndex = nil
        isDraggingOrb = false
        isDraggingFrostSlider = false
        if let idx = draggingSwipeRowIndex {
            draggingSwipeRowIndex = nil
            let idleDt = CACurrentMediaTime() - swipeLastMoveTime
            let releaseVel = (idleDt > 0.08 || swipeMoveSampleCount < 2) ? 0.0 : swipeVelocityX
            finishSwipeGesture(
                for: idx,
                startOffset: swipeDragStartOffset,
                gestureTravelX: swipeGestureTravelX,
                velocityX: releaseVel,
                wasTap: !swipeDragDidMove
            )
            swipeVelocityX = 0
            swipeGestureTravelX = 0
            swipeMoveSampleCount = 0
        }
    }
}
