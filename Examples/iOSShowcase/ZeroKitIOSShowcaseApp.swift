import CoreGraphics
import CoreMotion
import Foundation
import ImageIO
import Metal
import QuartzCore
import UIKit
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitIOS
import ZeroKitUI
import simd

// MARK: - Bundled Editorial Display P3 Photo Cache (Zero UIKit ImageViews)

@MainActor
final class IOSPhotoCache {
    static let shared = IOSPhotoCache()

    static let catalog: [(file: String, title: String, location: String, aspect: Float)] = [
        ("04_botanical_macro.jpg", "Greenhouse Dew", "Gothenburg", 1.33),
        ("02_alpine_dusk.jpg", "Reinefjord Twilight", "Lofoten", 1.50),
        ("01_tokyo_rain.jpg", "Yanaka Rain", "Tokyo", 1.55),
        ("03_ocean_aerial.jpg", "Black Sand Surf", "Vík", 1.38),
        ("08_glass_tower.jpg", "Nordic Atrium", "Oslo", 0.78),
        ("06_northern_lights.jpg", "Abisko Aurora", "Lapland", 1.48),
        ("10_travertine_arch.jpg", "Travertine Light", "Rome", 0.80),
        ("11_copenhagen_harbor.jpg", "Christianshavn", "Copenhagen", 1.44),
        ("05_desert_dunes.jpg", "Sossusvlei Ridge", "Namib", 1.52),
        ("12_vinyl_turntable.jpg", "Analog Warmth", "Stockholm", 1.35),
        ("07_color_prism.jpg", "Optical Caustics", "Studio", 1.40)
    ]

    private var pool: TexturePool?
    private var textures: [String: MTLTexture] = [:]

    private func ensurePool(compositor: Compositor) -> TexturePool {
        if let existingPool = pool { return existingPool }
        let tp = TexturePool(device: compositor.device, commandQueue: compositor.commandQueue)
        pool = tp
        return tp
    }

    func texture(named file: String, compositor: Compositor) -> MTLTexture? {
        if let existing = textures[file] { return existing }
        let tp = ensurePool(compositor: compositor)
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Photos"),
              let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(file) as CFURL, nil),
              let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let tex = tp.uploadCGImage(cgImg, forKey: file, generateMipmaps: true) else {
            return nil
        }
        textures[file] = tex
        return tex
    }

    func eraIconTexture(eraYear: String, compositor: Compositor) -> MTLTexture? {
        let key = "era_\(eraYear)_zerokit.png"
        if let existing = textures[key] { return existing }
        let tp = ensurePool(compositor: compositor)
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("EraIcons"),
              let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(key) as CFURL, nil),
              let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let tex = tp.uploadCGImage(cgImg, forKey: key, generateMipmaps: eraYear != "1984") else {
            return nil
        }
        textures[key] = tex
        return tex
    }
}

// MARK: - ZeroKit iOS Showcase Controller (1 UIView · 0 UIKit Controls · 120 Hz Metal)

@MainActor
final class IOSShowcaseController: ZeroKitIOSPageController {
    enum Tab: Int, CaseIterable {
        case lists = 0
        case grid = 1
        case glass = 2
        case reflow = 3
        case skins = 4

        var title: String {
            switch self {
            case .lists: return "Lists"
            case .grid: return "Grid"
            case .glass: return "Glass"
            case .reflow: return "Reflow"
            case .skins: return "Skins"
            }
        }

        var symbol: String {
            switch self {
            case .lists: return "list.bullet.rectangle.fill"
            case .grid: return "square.grid.2x2.fill"
            case .glass: return "sparkles"
            case .reflow: return "text.justify.left"
            case .skins: return "slider.horizontal.3"
            }
        }
    }

    enum ListsSubmode: Int {
        case stream = 0
        case markdown100MB = 1
        case swipe = 2
        case kanban = 3
    }

    enum GridSubmode: Int {
        case calendar = 0
        case gallery = 1
        case charts = 2
    }

    enum GlassSubmode: Int {
        case liquid = 0
        case materials = 1
        case shatter = 2
        case vector = 3
        case canvas = 4
        case stamps = 5
    }

    enum ReflowMode: Int {
        case flat2D = 0
        case book3D = 1
        case ar3D = 2
    }

    enum ShatterState: Equatable {
        case intact
        case exploded
        case reforming
    }

    struct Shard144 {
        let row: Int
        let col: Int
        var x: Float
        var y: Float
        var vx: Float
        var vy: Float
        var angle: Float
        var angularVel: Float
        let seed: Float
        var sleepTimer: Float = 0
        var isSleeping: Bool = false
    }

    struct SwipeRow {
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
        var fullMorph: Spring1D
        var lastRectPt: CGRect = .zero
    }

    struct MasonryItem {
        let index: Int
        let title: String
        let location: String
        let photoFile: String
        let aspect: Float
    }

    enum TouchAxis {
        case undecided
        case vertical
        case horizontalRow(Int)
        case streamScroll
        case mdScroll
        case mdScrubber
        case calFilterScroll
        case calPan2D
        case orbDrag
        case reflowOrbit
        case shatterSwirl
        case frostSlider
        case vectorBezier(Int)
        case canvasInteract
        case chartPan
        case materialSlider
        case stampStage
        case kanbanCard
        case kanbanBoardScroll
        case behaviorsControl
        case behaviorsScroll
    }

    weak var canvasView: ZeroKitIOSCanvasView?
    var activeTab: Tab = .lists
    var listsSubmode: ListsSubmode = .stream
    var gridSubmode: GridSubmode = .calendar
    var glassSubmode: GlassSubmode = .liquid
    let iosCanvas = InfiniteCanvasWhiteboardBlueprint()
    let iosMaterials = MaterialStudioBlueprint()
    let iosStamps = StampStudioBlueprint()
    private let iosStampSound = StampThudSound()
    let iosKanban = KanbanBoardBlueprint()
    private var iosKanbanStageRect: CGRect = .zero
    let iosBehaviors = BehaviorsSkinProofBlueprint()
    private var iosBehaviorsStageRect: CGRect = .zero
    var reflowMode: ReflowMode = .flat2D
    private var tabIndicatorSpring = Spring1D.apple(response: 0.28, dampingFraction: 0.82, initial: 0)
    private let hapticLight = UIImpactFeedbackGenerator(style: .light)
    private let hapticMedium = UIImpactFeedbackGenerator(style: .medium)
    private let hapticHeavy = UIImpactFeedbackGenerator(style: .heavy)
    private let hapticSelection = UISelectionFeedbackGenerator()

    // CoreMotion Gyroscope (Reflow 3D/AR) + Accelerometer Gravity (Glass Shatter) — strictly stopped at idle/other tabs!
    private let motionManager = CMMotionManager()
    private var isMotionRunning: Bool = false
    private var isMotionLowPower: Bool = false
    private var lastMotionChangeTime: CFTimeInterval = 0
    private var isViewVisible: Bool = false
    private var isAppActive: Bool = true
    private var lastMotionOrientation: UIInterfaceOrientation = .unknown
    private var gyroRefPitch: Double? = nil
    private var gyroRefRoll: Double? = nil
    private var gyroYawOffset: Float = 0
    private var gyroPitchOffset: Float = 0
    private var tiltGravity = SIMD2<Float>(0, 320)
    private var lastAppliedTiltGravity = SIMD2<Float>(0, 320)
    private var lastShatterStepGravity = SIMD2<Float>(0, 320)

    enum ActiveChromeEra: Equatable {
        case mac1984
        case aqua2001
        case iphoneOS1
        case ios6
        case ios7
        case liquidGlass2026
    }

    var displayEraProgress: Float {
        eraProgress >= AppleUIEra.identityThreshold ? AppleUIEra.maxProgress : eraProgress
    }

    static func chromeEra(for progress: Float) -> ActiveChromeEra {
        let p = progress >= AppleUIEra.identityThreshold ? AppleUIEra.maxProgress : progress
        if p < 0.5 { return .mac1984 }
        if p < 1.5 { return .aqua2001 }
        if p < 2.5 { return .iphoneOS1 }
        if p < 3.5 { return .ios6 }
        if p < 4.5 { return .ios7 }
        return .liquidGlass2026
    }

    // 40-Year Apple UI Era Time-Slider (simultaneous multi-touch!)
    var eraProgress: Float = AppleUIEra.maxProgress {
        didSet { notifyStatusBarStyleIfNeeded() }
    }
    var onStatusBarStyleNeedsUpdate: (() -> Void)?
    private var lastReportedStatusBarStyle: UIStatusBarStyle?
    private var eraTour = AppleUIEraTour()
    private var eraTrackRect: CGRect = .zero
    private var dragEraTrackRect: CGRect = .zero
    private var eraTouchID: ObjectIdentifier? = nil
    private var tabTouchID: ObjectIdentifier? = nil
    private var tabScrubStartPt: CGPoint = .zero
    private var isDraggingTabScrub: Bool = false
    private var tabScrubCenterX: CGFloat? = nil
    private var tabScrubOverscrollPt: CGFloat = 0
    private var tabScrubLastX: CGFloat = 0
    private var tabScrubLastTime: Double = 0
    private var tabScrubVelocity: Float = 0
    private var tabScrubPressedTab: Tab? = nil
    private var tabScrubBeforeTab: Tab? = nil
    private var tabScrubCancelled: Bool = false
    private var tabLiftSpring = Spring1D.apple(response: 0.18, dampingFraction: 0.84, initial: 0, epsilon: 0.003)
    private var tabStretchSpring = Spring1D.apple(response: 0.24, dampingFraction: 0.68, initial: 0, epsilon: 0.002)
    private var lastTabSegRects: [CGRect] = []
    private var primaryTouchID: ObjectIdentifier? = nil
    private var lastHapticEraIdx: Int = 5
    private var lastContentTop: CGFloat = 68

    // Shared touch gesture state
    private var touchAxis: TouchAxis = .undecided
    private var touchStartPt: CGPoint = .zero
    private var touchLastPt: CGPoint = .zero
    private var touchLastTime: CFTimeInterval = 0
    private var touchVelX: Float = 0
    private var touchVelY: Float = 0
    private var touchMoveCount: Int = 0
    private var lastViewport: CGSize = .zero
    private var lastSafeArea: UIEdgeInsets = .zero
    private var lastEraBarRect: CGRect = .zero
    private var lastTabBarRect: CGRect = .zero

    // Tab 1A: 120 Hz Streaming Agent Transcript (0.0 pt anchor stability)
    let streamLab = StreamingTranscriptLab()
    private var streamViewportRect: CGRect = .zero

    // Tab 1B: 100 MB Zero-Copy mmap Markdown (~500k blocks · 0 blanks)
    let markdownLab = MobileMarkdown100MBLab()
    private var markdownViewportRect: CGRect = .zero

    // Tab 1C: Tactile iOS Swipe Actions Inbox (0 UITableView / 0 UICollectionView)
    private var swipeRows: [SwipeRow] = []
    private var swipeScroll = ScrollAxisState()
    private var swipeListClip: CGRect = .zero
    private var swipeStartOffset: Float = 0
    private var swipeRestoreTarget: Float = 0
    private var swipeRawOffset: Float = 0
    private var swipeCrossedFull: Bool = false
    private var swipeToastText: String? = nil
    private var swipeToastDismissedIdx: Int? = nil
    private var swipeToastAlpha: Float = 0
    private var swipeToastRect: CGRect = .zero
    private let detentRight: Float = 84
    private let fullRight: Float = 148
    private let detentLeft: Float = -152
    private let fullLeft: Float = -216

    // Tab 2A: 36,500-Event / 12-Calendar / 365-Day Continuous Metal Calendar
    let calendarLab = Calendar36kLab()
    private var calFilterScroll = ScrollAxisState()
    private var calFilterStripRect: CGRect = .zero
    private var isCalendarPinching: Bool = false

    // Tab 2C: 100k-Candle Real-Time Trading Chart (Exact Min/Max Mip Decimation + Liquid Glass OHLCV)
    let iosTradingChart = TradingChartBlueprint(symbol: "NVDA · 1m", candleCount: 100_000)
    private var iosChartPointerPt: CGPoint? = nil

    // Tab 2B: 2,000-Item Masonry Photo Grid + Interruptible Hero Lightbox
    private var gridItems: [MasonryItem] = []
    private var gridColumns: Int = 2
    private var gridScroll = ScrollAxisState()
    private var gridClip: CGRect = .zero
    private var gridSlotRects: [CGRect] = []
    private var gridVisibleRects: [Int: CGRect] = [:]
    private var pendingDemoGridScroll: Float? = nil
    private var gridLayoutKey: (cols: Int, width: Int) = (0, 0)
    private var gridTotalH: Float = 0
    private var gridHeroIndex: Int? = nil
    private var gridHeroOrigin: CGRect = .zero
    private var gridHeroSpring = Spring1D.apple(response: 0.34, dampingFraction: 0.86, initial: 0)

    // Tab 3: iOS Liquid Glass + smin Metaballs + 144-Shard Rigid-Body Shatter
    private var glassPhotoIdx: Int = 0
    private var glassAutoOrbit: Bool = true
    private var glassOrbitTime: Float = 0
    private var glassOrbPos = SIMD2<Float>(0, -24)
    private var glassOrbVel = SIMD2<Float>(0, 0)
    private var glassFrost: Float = 1.0
    /// Rollback value while the Frost slider is being dragged; `nil` once the drag ends or is cancelled.
    private var glassFrostBeforeDrag: Float? = nil
    private var glassFrostRect: CGRect = .zero
    private var glassPhotoBtnRect: CGRect = .zero
    private var glassOrbitBtnRect: CGRect = .zero
    private var glassStageRect: CGRect = .zero

    private var shatterState: ShatterState = .intact
    private var shatterNeedsFinalSettleFrame: Bool = false
    private var shatterElapsedSinceWake: Float = 0
    private var shatterShards: [Shard144] = []

    // Tab 3C: Analytical Mode 11 GPU Vectors, Dashed Arcs, Area Sparkline & Dual LiquidGlassMorphField on iOS
    private var iosVectorTime: Float = 0
    private var iosVectorBezierP1 = SIMD2<Float>(0.32, 0.24)
    private var iosVectorBezierP2 = SIMD2<Float>(0.68, 0.78)
    private var iosVectorBezierRect: CGRect = .zero
    private let iosMorphFieldA = LiquidGlassMorphField(smoothKPt: 22.0, frost: 0.56)
    private let iosMorphFieldB = LiquidGlassMorphField(smoothKPt: 24.0, frost: 0.42)
    private let iosVectorCardMorph = MorphGroup(response: 0.28, dampingFraction: 0.86)
    private var iosVectorMorphExpanded: Bool = false
    private var iosMorphClusterBRect: CGRect = .zero
    private let shatterCols: Int = 12
    private let shatterRows: Int = 12
    private var shatterCardRect: CGRect = .zero
    private var shatterStageRect: CGRect = .zero
    private var shatterSwirlPt: CGPoint? = nil
    private var shatterLastSwirlTime: CFTimeInterval = -10
    private var pendingDemoShatter: Bool = false

    // Tab 4: 120 Hz Touch Silhouette Text Reflow (2D / 3D Open Book / 3D AR Crystal)
    private var reflowAutoDrift: Bool = true
    private var reflowOrbCenter = SIMD2<Float>(196, 330)
    private var reflowOrbVel = SIMD2<Float>(120, 82)
    private var reflowOrbGrabOffset = SIMD2<Float>(0, 0)
    private var reflowPageVel = SIMD2<Float>(0, 0)
    private var reflowOrbSpin: Float = 0.45
    private var reflowActiveOrbRadius: Float = 40
    private var reflowBodyRect: CGRect = .zero
    private var reflowPageIndex: Int = 0
    private var reflowPageCount: Int = 1
    private var reflowPagerRect: CGRect = .zero
    private var reflowStageRect: CGRect = .zero
    private var reflowActiveStage3D: StagePerspective3D = .flat
    private var reflowProjectedOrbCenter: CGPoint = .zero
    private var reflowProjectedOrbRadius: Float = 44
    private var reflow3DSpring = Spring1D.apple(response: 0.42, dampingFraction: 0.86, initial: 0)
    private var reflowARSpring = Spring1D.apple(response: 0.46, dampingFraction: 0.86, initial: 0)
    private var reflowOrbitYawSpring = Spring1D.apple(response: 0.34, dampingFraction: 0.84, initial: 0)
    private var reflowOrbitPitchSpring = Spring1D.apple(response: 0.34, dampingFraction: 0.84, initial: 0)
    private var reflowOrbitAutoTime: Float = 0
    private var reflowWords: [(word: String, w: Float)] = []
    private var reflowSpaceW: Float = 4
    private var reflowCachedSize: CGFloat = 0
    private var reflowCachedIsAR: Bool = false

    private let reflowText = """
Typography has always lived inside rigid rectangles. From movable lead type in fifteenth-century Mainz to modern mobile layout engines, words waited inside neat boxes while images sat politely beside them.

In 1957, Josef Müller-Brockmann argued that the typographic grid was not a cage, but an optical instrument for guiding the reader's eye across space and rhythm.

Yet printed paper had one physical constraint that digital glass never inherited: ink dries once. On a 120 Hz ProMotion display, every line can respond to touch the way water yields to a pebble.

Drag this refractive glass sphere anywhere across the spread, or flick it softly toward the edges. Every Retina serif line parts around your finger inside a single Metal view — zero UIKit, zero SwiftUI, zero frame drops.

In 3D Book mode, both pages fold around a true perspective spine with feathered ambient occlusion, hardcover cloth boards, and ray-plane touch unprojection locked 1:1 under your fingertip.
"""

    private let reflowARText = """
Typography has always lived inside rigid rectangles, waiting politely inside flat panes of glass.

On a 120 Hz Metal canvas, these Retina serif glyphs lift off the page into hardware Z-buffered extruded crystal hovering above walnut grain — complete with live mirrored reflections, optical caustics, and touch-responsive silhouette reflow.
"""

    init() {
        streamLab.isCompactMobile = true
        swipeScroll.profile = .iOSTouch
        calFilterScroll.profile = .iOSTouch
        gridScroll.profile = .iOSTouch
        calendarLab.configureForMobile(defaultVisibleDays: 3.0, defaultHourHeight: 66.0)
        resetSwipeRows(animated: false)
        buildGridItems()
        rebuildShatterGrid(cardRect: .zero)
        hapticLight.prepare()
        hapticMedium.prepare()
        hapticHeavy.prepare()
        hapticSelection.prepare()
        iosStamps.onStampPressed = { [weak self] finish in
            guard let self else { return }
            self.iosStampSound.play(isFoil: finish.isFoil)
            if finish.isFoil {
                self.hapticMedium.impactOccurred()
            } else {
                self.hapticHeavy.impactOccurred()
            }
        }
        iosStamps.onStampSaturated = { [weak self] in
            self?.hapticLight.impactOccurred()
        }
        iosStamps.onStampReleased = { [weak self] _ in
            self?.hapticSelection.selectionChanged()
        }
    }

    deinit {
        motionManager.stopDeviceMotionUpdates()
    }

    func setViewVisible(_ visible: Bool) {
        guard isViewVisible != visible else { return }
        isViewVisible = visible
        syncMotionManager()
    }

    func setAppActive(_ active: Bool) {
        guard isAppActive != active else { return }
        isAppActive = active
        syncMotionManager()
    }

    func setReflowMode(_ mode: ReflowMode, snap: Bool = false) {
        reflowMode = mode
        let target3D: Float = (mode == .book3D) ? 1.0 : 0.0
        let targetAR: Float = (mode == .ar3D) ? 1.0 : 0.0
        if snap {
            reflow3DSpring.snap(to: target3D)
            reflowARSpring.snap(to: targetAR)
        } else {
            reflow3DSpring.animate(to: target3D)
            reflowARSpring.animate(to: targetAR)
        }
        gyroRefPitch = nil
        gyroRefRoll = nil
        if mode == .flat2D {
            gyroYawOffset = 0
            gyroPitchOffset = 0
            if snap {
                reflowOrbitYawSpring.snap(to: 0)
                reflowOrbitPitchSpring.snap(to: 0)
            } else {
                reflowOrbitYawSpring.animate(to: 0)
                reflowOrbitPitchSpring.animate(to: 0)
            }
        }
        syncMotionManager()
        canvasView?.requestRender(immediateWake: true)
    }

    func setGlassSubmode(_ mode: GlassSubmode) {
        guard glassSubmode != mode else { return }
        glassSubmode = mode
        if mode == .stamps, let dev = canvasView?.compositor.device {
            _ = iosStamps.warmUp(device: dev)
        }
        syncMotionManager()
        canvasView?.requestRender(immediateWake: true)
    }

    func setListsSubmode(_ mode: ListsSubmode) {
        guard listsSubmode != mode else { return }
        listsSubmode = mode
        if mode == .markdown100MB {
            markdownLab.ensureLoadedAsync { [weak self] in
                self?.canvasView?.requestRender(immediateWake: true)
            }
        } else {
            markdownLab.isAutoScrubbing = false
        }
        canvasView?.requestRender(immediateWake: true)
    }

    // MARK: - CoreMotion Gyroscope Parallax (Reflow 3D/AR) & Tilt Gravity (Glass Shatter)

    /// Exact Apple `UIInterfaceOrientation` screen-space gravity transform (`+X` right, `+Y` down on screen).
    static func screenSpaceGravity(gx: Double, gy: Double, orientation: UIInterfaceOrientation) -> SIMD2<Float> {
        let rawGX: Float
        let rawGY: Float
        switch orientation {
        case .landscapeLeft:
            rawGX = Float(gy) * 520.0
            rawGY = Float(gx) * 520.0
        case .landscapeRight:
            rawGX = Float(-gy) * 520.0
            rawGY = Float(-gx) * 520.0
        case .portraitUpsideDown:
            rawGX = Float(-gx) * 520.0
            rawGY = Float(gy) * 520.0
        default:
            rawGX = Float(gx) * 520.0
            rawGY = Float(-gy) * 520.0
        }
        return SIMD2<Float>(max(-560, min(560, rawGX)), max(-560, min(560, rawGY)))
    }

    @inline(__always)
    static func wrappedAngleDelta(_ angle: Double, reference: Double) -> Float {
        let d = angle - reference
        return Float(atan2(sin(d), cos(d)))
    }

    func syncMotionManager() {
        let isEligible = isViewVisible && isAppActive
        let wantReflowGyro = isEligible && activeTab == .reflow && reflowMode != .flat2D
        let wantShatterGravity = isEligible && activeTab == .glass && glassSubmode == .shatter && shatterState == .exploded
        let wantStampGyro = isEligible && activeTab == .glass && glassSubmode == .stamps
        let wantMotion = (wantReflowGyro || wantShatterGravity || wantStampGyro) && motionManager.isDeviceMotionAvailable

        if !wantMotion {
            iosStamps.isExternalGyroActive = false
            if isMotionRunning {
                motionManager.stopDeviceMotionUpdates()
                isMotionRunning = false
                isMotionLowPower = false
            }
            gyroRefPitch = nil
            gyroRefRoll = nil
            lastMotionOrientation = .unknown
            if !wantShatterGravity {
                tiltGravity = SIMD2<Float>(0, 320)
                lastAppliedTiltGravity = tiltGravity
                lastShatterStepGravity = tiltGravity
            }
            return
        }

        if !isMotionRunning {
            motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
            isMotionLowPower = false
            lastMotionChangeTime = CACurrentMediaTime()
            motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                MainActor.assumeIsolated {
                    self?.handleDeviceMotion(motion)
                }
            }
            isMotionRunning = true
        }
    }

    private func handleDeviceMotion(_ motion: CMDeviceMotion?) {
        guard isViewVisible, isAppActive, let motion else {
            syncMotionManager()
            return
        }
        let now = CACurrentMediaTime()
        let orientation = canvasView?.window?.windowScene?.interfaceOrientation ?? .portrait
        if orientation != lastMotionOrientation {
            lastMotionOrientation = orientation
            gyroRefRoll = nil
            gyroRefPitch = nil
        }

        if activeTab == .reflow && reflowMode != .flat2D {
            let roll = motion.attitude.roll
            let pitch = motion.attitude.pitch
            if gyroRefRoll == nil || gyroRefPitch == nil {
                gyroRefRoll = roll
                gyroRefPitch = pitch
                lastMotionChangeTime = now
                return
            }
            let rawDRoll = Self.wrappedAngleDelta(roll, reference: gyroRefRoll ?? roll)
            let rawDPitch = Self.wrappedAngleDelta(pitch, reference: gyroRefPitch ?? pitch)
            let screenDRoll: Float
            let screenDPitch: Float
            switch orientation {
            case .landscapeLeft:
                screenDRoll = rawDPitch
                screenDPitch = -rawDRoll
            case .landscapeRight:
                screenDRoll = -rawDPitch
                screenDPitch = rawDRoll
            case .portraitUpsideDown:
                screenDRoll = -rawDRoll
                screenDPitch = -rawDPitch
            default:
                screenDRoll = rawDRoll
                screenDPitch = rawDPitch
            }
            let targetYaw = max(-0.22, min(0.22, screenDRoll * 0.38))
            let targetPitch = max(-0.14, min(0.14, screenDPitch * 0.28))
            let nextYaw = gyroYawOffset + (targetYaw - gyroYawOffset) * 0.14
            let nextPitch = gyroPitchOffset + (targetPitch - gyroPitchOffset) * 0.14
            if abs(nextYaw - gyroYawOffset) > 0.0025 || abs(nextPitch - gyroPitchOffset) > 0.0025 {
                gyroYawOffset = nextYaw
                gyroPitchOffset = nextPitch
                lastMotionChangeTime = now
                if isMotionLowPower {
                    motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
                    isMotionLowPower = false
                }
                canvasView?.requestRender()
            } else if !isMotionLowPower && (now - lastMotionChangeTime) > 1.2 {
                // Drop to ultra-low-power 8 Hz stationary wake check when phone rests still!
                motionManager.deviceMotionUpdateInterval = 1.0 / 8.0
                isMotionLowPower = true
            }
            return
        }

        if activeTab == .glass && glassSubmode == .shatter && shatterState == .exploded {
            let g = motion.gravity
            let clamped = Self.screenSpaceGravity(gx: g.x, gy: g.y, orientation: orientation)
            let nextG = tiltGravity + (clamped - tiltGravity) * 0.18
            if length(nextG - lastAppliedTiltGravity) > 12.0 {
                tiltGravity = nextG
                lastAppliedTiltGravity = nextG
                lastMotionChangeTime = now
                wakeShatterShards()
                if isMotionLowPower {
                    motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
                    isMotionLowPower = false
                }
                canvasView?.requestRender()
            } else {
                tiltGravity = nextG
                if !isMotionLowPower && (now - lastMotionChangeTime) > 1.2 {
                    motionManager.deviceMotionUpdateInterval = 1.0 / 8.0
                    isMotionLowPower = true
                }
            }
            return
        }

        if activeTab == .glass && glassSubmode == .stamps {
            let roll = motion.attitude.roll
            let pitch = motion.attitude.pitch
            if gyroRefRoll == nil || gyroRefPitch == nil {
                gyroRefRoll = roll
                gyroRefPitch = pitch
                lastMotionChangeTime = now
                return
            }
            let rawDRoll = Self.wrappedAngleDelta(roll, reference: gyroRefRoll ?? roll)
            let rawDPitch = Self.wrappedAngleDelta(pitch, reference: gyroRefPitch ?? pitch)
            let screenDRoll: Float
            let screenDPitch: Float
            switch orientation {
            case .landscapeLeft:
                screenDRoll = rawDPitch
                screenDPitch = -rawDRoll
            case .landscapeRight:
                screenDRoll = -rawDPitch
                screenDPitch = rawDRoll
            case .portraitUpsideDown:
                screenDRoll = -rawDRoll
                screenDPitch = -rawDPitch
            default:
                screenDRoll = rawDRoll
                screenDPitch = rawDPitch
            }
            let tx = max(-1.0, min(1.0, screenDRoll * 1.45))
            let ty = max(-1.0, min(1.0, screenDPitch * 1.45))
            let delta = hypotf(tx - iosStamps.currentTilt.x, ty - iosStamps.currentTilt.y)
            iosStamps.setExternalTilt(x: tx, y: ty)
            if delta > 0.012 {
                lastMotionChangeTime = now
                if isMotionLowPower {
                    motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
                    isMotionLowPower = false
                }
                canvasView?.requestRender()
            } else if !isMotionLowPower && (now - lastMotionChangeTime) > 1.2 {
                motionManager.deviceMotionUpdateInterval = 1.0 / 8.0
                isMotionLowPower = true
            }
            return
        }

        // Defensive shutdown if state changed out from under a queued CoreMotion sample
        syncMotionManager()
    }

    // MARK: - 144-Shard Rigid-Body Shatter Helpers (12x12 Orientation-Preserving Grid + Non-Collapsing Pile!)

    private func wakeShatterShards() {
        shatterElapsedSinceWake = 0
        for i in 0..<shatterShards.count {
            shatterShards[i].isSleeping = false
            shatterShards[i].sleepTimer = 0
        }
    }

    private func rebuildShatterGrid(cardRect: CGRect) {
        let cw = cardRect.width > 10 ? Float(cardRect.width) / Float(shatterCols) : 0
        let ch = cardRect.height > 10 ? Float(cardRect.height) / Float(shatterRows) : 0
        shatterShards.removeAll(keepingCapacity: true)
        shatterShards.reserveCapacity(shatterCols * shatterRows)
        for r in 0..<shatterRows {
            for c in 0..<shatterCols {
                let x = Float(cardRect.minX) + Float(c) * cw
                let y = Float(cardRect.minY) + Float(r) * ch
                shatterShards.append(Shard144(row: r, col: c, x: x, y: y, vx: 0, vy: 0, angle: 0, angularVel: 0, seed: Float(r * shatterCols + c) * 0.21))
            }
        }
    }

    func triggerShatterExplosion(originPt: CGPoint? = nil) {
        guard shatterCardRect.width > 20, shatterCardRect.height > 20 else {
            pendingDemoShatter = true
            return
        }
        shatterState = .exploded
        shatterNeedsFinalSettleFrame = false
        shatterElapsedSinceWake = 0
        lastShatterStepGravity = tiltGravity
        let cw = Float(shatterCardRect.width) / Float(shatterCols)
        let ch = Float(shatterCardRect.height) / Float(shatterRows)
        let epicX = Float(originPt?.x ?? shatterCardRect.midX)
        let epicY = Float(originPt?.y ?? shatterCardRect.midY)

        for i in 0..<shatterShards.count {
            let hx = Float(shatterCardRect.minX) + Float(shatterShards[i].col) * cw
            let hy = Float(shatterCardRect.minY) + Float(shatterShards[i].row) * ch
            if abs(shatterShards[i].x) < 0.01 && abs(shatterShards[i].y) < 0.01 {
                shatterShards[i].x = hx
                shatterShards[i].y = hy
            }
            let cx = shatterShards[i].x + cw * 0.5
            let cy = shatterShards[i].y + ch * 0.5
            let dx = cx - epicX
            let dy = cy - epicY
            let dist = max(12.0, hypotf(dx, dy))
            let ang = atan2f(dy, dx) + sinf(shatterShards[i].seed * 3.1) * 0.42
            let impulse = 190.0 + max(0, 220.0 - dist * 0.65) + Float((i * 37) % 90)
            shatterShards[i].vx = cosf(ang) * impulse
            shatterShards[i].vy = sinf(ang) * impulse - 95.0
            let spinSign: Float = ((i & 1) == 0) ? 1.0 : -1.0
            shatterShards[i].angularVel = spinSign * (1.8 + Float((i * 29) % 40) * 0.09)
            shatterShards[i].sleepTimer = 0
            shatterShards[i].isSleeping = false
        }
        hapticMedium.impactOccurred()
        syncMotionManager()
        canvasView?.requestRender(immediateWake: true)
    }

    func triggerShatterReform() {
        shatterState = .reforming
        shatterNeedsFinalSettleFrame = true
        shatterSwirlPt = nil
        wakeShatterShards()
        hapticLight.impactOccurred()
        syncMotionManager()
        canvasView?.requestRender(immediateWake: true)
    }

    private func stepShatterPhysics(dt rawDt: Float, now: CFTimeInterval) -> Bool {
        guard shatterState != .intact, shatterCardRect.width > 20, shatterStageRect.width > 20, !shatterShards.isEmpty else {
            return false
        }
        let cw = Float(shatterCardRect.width) / Float(shatterCols)
        let ch = Float(shatterCardRect.height) / Float(shatterRows)
        let halfDiag = hypotf(cw * 0.5, ch * 0.5)
        let capReserve: Float = shatterStageRect.height < 180 ? 28.0 : 42.0
        let minXBound = Float(shatterStageRect.minX) + (halfDiag - cw * 0.5) + 4.0
        let maxXBound = max(minXBound + 4, Float(shatterStageRect.maxX) - cw - (halfDiag - cw * 0.5) - 4.0)
        let minYBound = Float(shatterStageRect.minY) + (halfDiag - ch * 0.5) + 4.0
        let maxYBound = max(minYBound + 4, Float(shatterStageRect.maxY) - capReserve - ch - (halfDiag - ch * 0.5))

        let clampedDt = min(rawDt, 1.0 / 20.0)
        let substeps = clampedDt > (1.0 / 55.0) ? 2 : 1
        let dt = clampedDt / Float(substeps)

        if shatterState == .reforming {
            var active = false
            for _ in 0..<substeps {
                active = false
                for i in 0..<shatterShards.count {
                    let hx = Float(shatterCardRect.minX) + Float(shatterShards[i].col) * cw
                    let hy = Float(shatterCardRect.minY) + Float(shatterShards[i].row) * ch
                    let dx = hx - shatterShards[i].x
                    let dy = hy - shatterShards[i].y
                    var da = -shatterShards[i].angle.truncatingRemainder(dividingBy: Float.pi * 2.0)
                    if da > Float.pi { da -= Float.pi * 2.0 }
                    if da < -Float.pi { da += Float.pi * 2.0 }

                    shatterShards[i].vx += (dx * 86.0 - shatterShards[i].vx * 13.5) * dt
                    shatterShards[i].vy += (dy * 86.0 - shatterShards[i].vy * 13.5) * dt
                    shatterShards[i].angularVel += (da * 78.0 - shatterShards[i].angularVel * 12.0) * dt
                    shatterShards[i].x += shatterShards[i].vx * dt
                    shatterShards[i].y += shatterShards[i].vy * dt
                    shatterShards[i].angle += shatterShards[i].angularVel * dt

                    if abs(dx) > 0.35 || abs(dy) > 0.35 || abs(shatterShards[i].vx) > 2.0 || abs(shatterShards[i].vy) > 2.0 || abs(da) > 0.015 || abs(shatterShards[i].angularVel) > 0.05 {
                        active = true
                    } else {
                        shatterShards[i].x = hx
                        shatterShards[i].y = hy
                        shatterShards[i].vx = 0
                        shatterShards[i].vy = 0
                        shatterShards[i].angle = 0
                        shatterShards[i].angularVel = 0
                    }
                }
            }
            if !active {
                shatterState = .intact
                syncMotionManager()
                if shatterNeedsFinalSettleFrame {
                    shatterNeedsFinalSettleFrame = false
                    return true
                }
            }
            return active
        }

        // Exploded state: pairwise shard collisions (non-collapsing realistic pile!) + timestep-independent friction + bounded < 4.5s settle!
        let swirlActive = (shatterSwirlPt != nil) && ((now - shatterLastSwirlTime) < 0.25)
        let gx = tiltGravity.x
        let gy = tiltGravity.y
        if swirlActive || length(tiltGravity - lastShatterStepGravity) > 18.0 {
            wakeShatterShards()
            lastShatterStepGravity = tiltGravity
        }
        shatterElapsedSinceWake += clampedDt

        let gLen = max(1.0, hypotf(gx, gy))
        let gDirX = gx / gLen
        let gDirY = gy / gLen
        let minSep = max(10.0, min(cw, ch) * 0.78)
        let minSep2 = minSep * minSep
        let count = shatterShards.count
        var grounded = [Bool](repeating: false, count: count)
        var contactPairs: [(Int, Int, Float)] = []
        contactPairs.reserveCapacity(count * 3)
        var anyAwake = false

        for _ in 0..<substeps {
            let airDrag = expf(-0.95 * dt)
            let angDrag = expf(-2.2 * dt)
            let wallFriction = expf(-9.5 * dt)
            let tangFriction = 1.0 - expf(-16.0 * dt)
            let lateDamp: Float = (!swirlActive && shatterElapsedSinceWake > 2.6) ? expf(-3.8 * dt) : 1.0
            contactPairs.removeAll(keepingCapacity: true)

            // 1. Integrate awake shards + wall boundaries (seed grounded ONLY from true boundary support!)
            for i in 0..<count {
                let onLeft = shatterShards[i].x <= minXBound + 0.8
                let onRight = shatterShards[i].x >= maxXBound - 0.8
                let onTop = shatterShards[i].y <= minYBound + 0.8
                let onBot = shatterShards[i].y >= maxYBound - 0.8
                grounded[i] = (gLen <= 40.0)
                    || (gDirX < -0.15 && onLeft) || (gDirX > 0.15 && onRight)
                    || (gDirY < -0.15 && onTop) || (gDirY > 0.15 && onBot)
                if shatterShards[i].isSleeping && !swirlActive { continue }
                if swirlActive, let pt = shatterSwirlPt {
                    let dx = (shatterShards[i].x + cw * 0.5) - Float(pt.x)
                    let dy = (shatterShards[i].y + ch * 0.5) - Float(pt.y)
                    let dist2 = dx * dx + dy * dy + 220.0
                    if dist2 < 24000 {
                        let invD = 1.0 / sqrtf(dist2)
                        let radial = 175000.0 / dist2
                        let rx = dx * invD
                        let ry = dy * invD
                        let tx = -ry
                        let ty = rx
                        shatterShards[i].vx += (rx * radial + tx * radial * 0.65) * dt
                        shatterShards[i].vy += (ry * radial + ty * radial * 0.65) * dt
                        shatterShards[i].angularVel += ((rx * ty - ry * tx) * 4.5) * dt
                        shatterShards[i].sleepTimer = 0
                        shatterShards[i].isSleeping = false
                    }
                }
                if shatterShards[i].isSleeping { continue }

                shatterShards[i].vx = (shatterShards[i].vx + gx * dt) * airDrag * (grounded[i] ? lateDamp : 1.0)
                shatterShards[i].vy = (shatterShards[i].vy + gy * dt) * airDrag * (grounded[i] ? lateDamp : 1.0)
                shatterShards[i].angularVel = shatterShards[i].angularVel * angDrag * (grounded[i] ? lateDamp : 1.0)
                shatterShards[i].x += shatterShards[i].vx * dt
                shatterShards[i].y += shatterShards[i].vy * dt
                shatterShards[i].angle += shatterShards[i].angularVel * dt

                if shatterShards[i].x <= minXBound {
                    shatterShards[i].x = minXBound
                    shatterShards[i].vx = abs(shatterShards[i].vx) < 22 ? 0 : abs(shatterShards[i].vx) * 0.36
                    shatterShards[i].vy *= wallFriction
                    shatterShards[i].angularVel *= wallFriction
                    if gDirX < -0.15 { grounded[i] = true }
                } else if shatterShards[i].x >= maxXBound {
                    shatterShards[i].x = maxXBound
                    shatterShards[i].vx = abs(shatterShards[i].vx) < 22 ? 0 : -abs(shatterShards[i].vx) * 0.36
                    shatterShards[i].vy *= wallFriction
                    shatterShards[i].angularVel *= wallFriction
                    if gDirX > 0.15 { grounded[i] = true }
                }
                if shatterShards[i].y <= minYBound {
                    shatterShards[i].y = minYBound
                    shatterShards[i].vy = abs(shatterShards[i].vy) < 22 ? 0 : abs(shatterShards[i].vy) * 0.36
                    shatterShards[i].vx *= wallFriction
                    shatterShards[i].angularVel *= wallFriction
                    if gDirY < -0.15 { grounded[i] = true }
                } else if shatterShards[i].y >= maxYBound {
                    shatterShards[i].y = maxYBound
                    shatterShards[i].vy = abs(shatterShards[i].vy) < 24 ? 0 : -abs(shatterShards[i].vy) * 0.34
                    shatterShards[i].vx *= wallFriction
                    shatterShards[i].angularVel *= wallFriction
                    if gDirY > 0.15 { grounded[i] = true }
                }
            }

            // 2. Pairwise shard-to-shard separation & timestep-independent contact impulse (prevents bottom-row collapse!)
            for pass in 0..<2 {
                for i in 0..<count {
                    let xi = shatterShards[i].x
                    let yi = shatterShards[i].y
                    for j in (i + 1)..<count {
                        let dx = shatterShards[j].x - xi
                        if abs(dx) >= minSep * 1.15 { continue }
                        let dy = shatterShards[j].y - yi
                        if abs(dy) >= minSep * 1.15 { continue }
                        let d2 = dx * dx + dy * dy
                        if pass == 1 && d2 < (minSep * 1.14) * (minSep * 1.14) {
                            let d = sqrtf(max(0.0001, d2))
                            let nx = d2 > 0.0001 ? (dx / d) : cosf(Float(i + j))
                            let ny = d2 > 0.0001 ? (dy / d) : sinf(Float(i + j))
                            contactPairs.append((i, j, nx * gDirX + ny * gDirY))
                        }
                        if shatterShards[i].isSleeping && shatterShards[j].isSleeping { continue }
                        if d2 >= minSep2 { continue }
                        let dist = sqrtf(max(0.0001, d2))
                        let nx: Float = d2 > 0.0001 ? (dx / dist) : cosf(Float(i + j))
                        let ny: Float = d2 > 0.0001 ? (dy / dist) : sinf(Float(i + j))
                        let overlap = (minSep - dist) * 0.52
                        let wI: Float = shatterShards[i].isSleeping ? 0.0 : (shatterShards[j].isSleeping ? 1.0 : 0.5)
                        let wJ: Float = 1.0 - wI
                        shatterShards[i].x = max(minXBound, min(maxXBound, shatterShards[i].x - nx * overlap * wI * 2.0))
                        shatterShards[i].y = max(minYBound, min(maxYBound, shatterShards[i].y - ny * overlap * wI * 2.0))
                        shatterShards[j].x = max(minXBound, min(maxXBound, shatterShards[j].x + nx * overlap * wJ * 2.0))
                        shatterShards[j].y = max(minYBound, min(maxYBound, shatterShards[j].y + ny * overlap * wJ * 2.0))

                        let rvx = shatterShards[j].vx - shatterShards[i].vx
                        let rvy = shatterShards[j].vy - shatterShards[i].vy
                        let vn = rvx * nx + rvy * ny
                        if vn < 0 {
                            let imp = -(1.18) * vn
                            shatterShards[i].vx -= nx * imp * wI
                            shatterShards[i].vy -= ny * imp * wI
                            shatterShards[j].vx += nx * imp * wJ
                            shatterShards[j].vy += ny * imp * wJ
                            // Timestep-independent tangential contact friction
                            let tx = -ny
                            let ty = nx
                            let vt = (rvx * tx + rvy * ty) * tangFriction
                            shatterShards[i].vx += tx * vt * wI
                            shatterShards[i].vy += ty * vt * wI
                            shatterShards[j].vx -= tx * vt * wJ
                            shatterShards[j].vy -= ty * vt * wJ
                        }
                    }
                }
            }

            // 2b. Full-convergence grounded support flood-fill from floor/walls upward through the pile (ZERO midair sleeping!)
            for _ in 0..<count {
                var changed = false
                for (i, j, align) in contactPairs {
                    if align > 0.18 && grounded[j] && !grounded[i] {
                        grounded[i] = true
                        changed = true
                    } else if align < -0.18 && grounded[i] && !grounded[j] {
                        grounded[j] = true
                        changed = true
                    }
                }
                if !changed { break }
            }

            // 3. Strictly grounded sleeping only! Unsupported shards ALWAYS keep falling until they join the pile!
            anyAwake = false
            for i in 0..<count {
                if shatterShards[i].isSleeping {
                    if !grounded[i] && gLen > 40.0 {
                        // Wake immediately if support disappeared underneath!
                        shatterShards[i].isSleeping = false
                        shatterShards[i].sleepTimer = 0
                        anyAwake = true
                    }
                    continue
                }
                let spd = hypotf(shatterShards[i].vx, shatterShards[i].vy)
                let nearRest = grounded[i] && (
                    (spd < 24.0 && abs(shatterShards[i].angularVel) < 0.50)
                    || (!swirlActive && shatterElapsedSinceWake > 3.2 && spd < 42.0)
                )
                if nearRest {
                    shatterShards[i].sleepTimer += dt
                    if shatterShards[i].sleepTimer >= 0.20 || (!swirlActive && shatterElapsedSinceWake > 4.0) {
                        shatterShards[i].vx = 0
                        shatterShards[i].vy = 0
                        shatterShards[i].angularVel = 0
                        shatterShards[i].isSleeping = true
                    } else {
                        anyAwake = true
                    }
                } else {
                    shatterShards[i].sleepTimer = 0
                    anyAwake = true
                }
            }
        }
        return anyAwake
    }

    private func buildGridItems() {
        let base = IOSPhotoCache.catalog
        let aspects: [Float] = [1.33, 0.78, 1.48, 0.85, 1.15, 0.72, 1.42, 0.92, 1.25, 0.80, 1.38]
        gridItems = (0..<2000).map { i in
            let b = base[i % base.count]
            let a = aspects[(i * 7 + i / 11) % aspects.count]
            return MasonryItem(index: i, title: "\(b.title) #\(i + 1)", location: b.location, photoFile: b.file, aspect: a)
        }
    }

    func resetSwipeRows(animated: Bool = true) {
        let seeds: [(String, String, SIMD4<Float>, String, String, String, Bool, Bool)] = [
            ("Nils Lindholm", "NL", SIMD4(0.20, 0.48, 0.96, 1), "Swipe actions without UICollectionView?", "Swipe right to Pin or left to Snooze / Delete — 1 UIView, 120 Hz Metal, real Taptic haptics.", "Now", true, true),
            ("Maja Lindqvist", "ML", SIMD4(0.18, 0.72, 0.62, 1), "Reinefjord Twilight Selects", "Display P3 plates look sharp behind Liquid Glass on ProMotion.", "6m", true, false),
            ("Erik Solberg", "ES", SIMD4(0.95, 0.52, 0.20, 1), "Same ZeroKitCore on iOS + macOS", "Zero UIKit or SwiftUI imports inside the Metal core.", "18m", true, false),
            ("Sora Takahashi", "ST", SIMD4(0.88, 0.32, 0.56, 1), "Liquid Glass Optical Calibration", "Shared 6-mip 13-tap blur pyramid + hardware vibrant glass text.", "1h", false, false),
            ("Jonas Berg", "JB", SIMD4(0.58, 0.38, 0.95, 1), "2,000-Item Masonry Grid", "Try the Grid tab — 2/3/4 column zoom & interruptible hero lightbox.", "2h", false, false),
            ("Klara Holm", "KH", SIMD4(0.22, 0.74, 0.38, 1), "Gothenburg Greenhouse Dew", "Macro droplets refract cleanly through the Liquid Glass metaball.", "3h", false, false),
            ("Amara Osei", "AO", SIMD4(0.94, 0.66, 0.14, 1), "Zero-Hz Idle Power Audit", "CADisplayLink pauses completely at rest and marks targets volatile.", "5h", false, false),
            ("Theo Martin", "TM", SIMD4(0.26, 0.66, 0.94, 1), "Native VoiceOver Projection", "Every row and button projects UIAccessibilityElements off 1 UIView.", "Yesterday", false, false),
            ("Astrid Nyman", "AN", SIMD4(0.82, 0.38, 0.88, 1), "120 Hz Silhouette Reflow", "Drag the glass orb through serif prose in the Reflow tab.", "Yesterday", false, false),
            ("Henrik Ek", "HE", SIMD4(0.24, 0.76, 0.74, 1), "Backporting OS Aesthetics", "Ship Liquid Glass to older iOS & macOS versions without waiting.", "2d", false, false)
        ]
        swipeScroll.snapTo(0)
        swipeToastText = nil
        swipeToastDismissedIdx = nil
        swipeToastAlpha = 0
        swipeToastRect = .zero
        if animated && swipeRows.count == seeds.count {
            for i in 0..<swipeRows.count {
                let wasDismissed = swipeRows[i].isDismissed
                swipeRows[i].isDismissed = false
                swipeRows[i].dismissKind = ""
                swipeRows[i].isPinned = seeds[i].7
                swipeRows[i].isUnread = seeds[i].6
                if wasDismissed {
                    swipeRows[i].offsetX.snap(to: 0)
                    swipeRows[i].fullMorph.snap(to: 0)
                } else {
                    swipeRows[i].offsetX.animate(to: 0)
                    swipeRows[i].fullMorph.animate(to: 0)
                }
                swipeRows[i].heightScale.animate(to: 1)
            }
            return
        }
        swipeRows = seeds.enumerated().map { idx, s in
            SwipeRow(
                id: "ios_swipe_row_\(idx)",
                sender: s.0, initials: s.1, avatarColor: s.2,
                subject: s.3, preview: s.4, time: s.5,
                isUnread: s.6, isPinned: s.7,
                offsetX: Spring1D.apple(response: 0.32, dampingFraction: 0.82, initial: 0),
                heightScale: Spring1D.apple(response: 0.34, dampingFraction: 0.86, initial: 1),
                fullMorph: Spring1D.apple(response: 0.19, dampingFraction: 0.85, initial: 0)
            )
        }
    }

    func setInitialTab(_ tab: Tab) {
        activeTab = tab
        tabIndicatorSpring.snap(to: Float(tab.rawValue))
        syncMotionManager()
    }

    func switchTab(_ tab: Tab) {
        guard tab != activeTab else { return }
        if activeTab == .lists && listsSubmode == .markdown100MB {
            markdownLab.isAutoScrubbing = false
        }
        if activeTab == .skins {
            iosBehaviors.cancelLiveDrag()
        }
        activeTab = tab
        tabIndicatorSpring.animate(to: Float(tab.rawValue))
        hapticSelection.selectionChanged()
        syncMotionManager()
        canvasView?.requestRender(immediateWake: true)
    }

    private func rubberBand(_ raw: Float, limit: Float) -> Float {
        if abs(raw) <= limit { return raw }
        let s: Float = raw >= 0 ? 1 : -1
        return s * (limit + (abs(raw) - limit) * 0.34)
    }

    private func closeOtherRows(except keep: Int?) {
        for i in 0..<swipeRows.count where i != keep && !swipeRows[i].isDismissed {
            if abs(swipeRows[i].offsetX.target) > 1 || abs(swipeRows[i].offsetX.position) > 1 {
                swipeRows[i].offsetX.animate(to: 0)
                swipeRows[i].fullMorph.animate(to: 0)
            }
        }
    }

    private func dismissRow(_ idx: Int, kind: String) {
        guard idx >= 0 && idx < swipeRows.count, !swipeRows[idx].isDismissed else { return }
        swipeRows[idx].isDismissed = true
        swipeRows[idx].dismissKind = kind
        swipeToastDismissedIdx = idx
        swipeToastText = "\(kind) “\(swipeRows[idx].subject)”"
        swipeToastAlpha = 0.05
        swipeRows[idx].offsetX.animate(to: -520)
        swipeRows[idx].heightScale.animate(to: 0)
        swipeRows[idx].fullMorph.snap(to: kind == "Deleted" ? 1.0 : 0.0)
        hapticMedium.impactOccurred()
    }

    private func togglePinRow(_ idx: Int) {
        guard idx >= 0 && idx < swipeRows.count, !swipeRows[idx].isDismissed else { return }
        swipeRows[idx].isPinned.toggle()
        swipeRows[idx].isUnread = false
        swipeToastDismissedIdx = nil
        swipeToastText = swipeRows[idx].isPinned ? "Pinned “\(swipeRows[idx].subject)”" : "Unpinned “\(swipeRows[idx].subject)”"
        swipeToastAlpha = 0.05
        swipeRows[idx].offsetX.animate(to: 0)
        swipeRows[idx].fullMorph.animate(to: 0)
        hapticMedium.impactOccurred()
    }

    func effectiveStatusBarStyle(isLightMode: Bool) -> UIStatusBarStyle {
        if activeTab == .grid && gridSubmode == .gallery && gridHeroIndex != nil && gridHeroSpring.position > 0.15 {
            return .lightContent
        }
        switch Self.chromeEra(for: displayEraProgress) {
        case .mac1984, .aqua2001:
            return .darkContent
        case .iphoneOS1, .ios6:
            return .lightContent
        case .ios7, .liquidGlass2026:
            return isLightMode ? .darkContent : .lightContent
        }
    }

    func applyDemoMode(swipe: Bool, toast: Bool, hero: Bool, scrollGrid: Float?, tabPos: Float? = nil) {
        if swipe && swipeRows.count >= 2 {
            swipeRows[0].offsetX.snap(to: detentRight)
            swipeRows[1].offsetX.snap(to: detentLeft)
        }
        if toast && swipeRows.count >= 1 {
            swipeRows[0].isDismissed = true
            swipeRows[0].dismissKind = "Deleted"
            swipeRows[0].heightScale.snap(to: 0)
            swipeToastDismissedIdx = 0
            swipeToastText = "Deleted “\(swipeRows[0].subject)”"
            swipeToastAlpha = 1.0
        }
        if let sg = scrollGrid {
            pendingDemoGridScroll = sg
        }
        if hero && !gridItems.isEmpty {
            gridHeroIndex = 0
            gridHeroOrigin = CGRect(x: 14, y: 150, width: 180, height: 140)
            gridHeroSpring.snap(to: 1.0)
            notifyStatusBarStyleIfNeeded()
        }
        if let tp = tabPos {
            tabIndicatorSpring.snap(to: tp)
        }
    }

    func notifyStatusBarStyleIfNeeded() {
        let light = canvasView?.isLightMode ?? false
        let style = effectiveStatusBarStyle(isLightMode: light)
        if style != lastReportedStatusBarStyle {
            lastReportedStatusBarStyle = style
            onStatusBarStyleNeedsUpdate?()
        }
    }

    // MARK: - 120 Hz Physics Step

    func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
        _ = now
        lastViewport = viewportPt
        lastSafeArea = safeArea
        var active = false
        if eraTour.step(dt: dt, eraProgress: &eraProgress) { active = true }
        if tabIndicatorSpring.step(dt: dt) { active = true }
        if canvasView?.reduceMotion == true {
            tabLiftSpring.snap(to: tabLiftSpring.target)
            tabStretchSpring.snap(to: 0)
            tabScrubVelocity = 0
        } else {
            let safeDt = max(0, min(0.05, dt.isFinite ? dt : 0))
            if isDraggingTabScrub && abs(tabScrubVelocity) > 0.5 {
                let elapsed = CACurrentMediaTime() - tabScrubLastTime
                if elapsed > 0.032 {
                    tabScrubVelocity *= exp(-safeDt * 18.0)
                    if abs(tabScrubVelocity) < 0.5 { tabScrubVelocity = 0 }
                    tabStretchSpring.animate(to: min(1.0, abs(tabScrubVelocity) / 900.0) * 0.14)
                }
            }
            if tabLiftSpring.step(dt: dt) { active = true }
            if tabStretchSpring.step(dt: dt) { active = true }
        }

        switch activeTab {
        case .lists:
            switch listsSubmode {
            case .stream:
                if streamLab.step(dt: dt) { active = true }
            case .markdown100MB:
                if markdownLab.step(dt: dt) { active = true }
            case .swipe:
                if swipeScroll.step(dt: dt) { active = true }
                let lockedRow: Int? = if case .horizontalRow(let idx) = touchAxis { idx } else { nil }
                for i in 0..<swipeRows.count {
                    if lockedRow != i && swipeRows[i].offsetX.step(dt: dt) { active = true }
                    if swipeRows[i].heightScale.step(dt: dt) { active = true }
                    if swipeRows[i].fullMorph.step(dt: dt) { active = true }
                }
                if swipeToastText != nil && swipeToastAlpha < 0.99 {
                    swipeToastAlpha = min(1.0, swipeToastAlpha + dt * 6.0)
                    active = true
                }
            case .kanban:
                if iosKanban.step(dt: dt, reduceMotion: UIAccessibility.isReduceMotionEnabled) { active = true }
            }
        case .grid:
            switch gridSubmode {
            case .calendar:
                if calFilterScroll.step(dt: dt) { active = true }
                if calendarLab.step(dt: dt, now: now) { active = true }
            case .gallery:
                if gridScroll.step(dt: dt) { active = true }
                if gridHeroSpring.step(dt: dt) { active = true }
                if gridHeroSpring.target < 0.01 && gridHeroSpring.position < 0.01 {
                    if gridHeroIndex != nil {
                        gridHeroIndex = nil
                        notifyStatusBarStyleIfNeeded()
                    }
                }
            case .charts:
                if iosTradingChart.step(dt: dt, reduceMotion: UIAccessibility.isReduceMotionEnabled) { active = true }
            }
        case .glass:
            switch glassSubmode {
            case .liquid:
                let gm = liquidGlassMetrics(for: glassStageRect)
                if glassAutoOrbit {
                    glassOrbitTime += dt
                    glassOrbPos.x = cosf(glassOrbitTime * 1.45) * min(96.0, gm.maxOffX)
                    glassOrbPos.y = sinf(glassOrbitTime * 2.10) * min(68.0, gm.maxOffY)
                    active = true
                } else if case .orbDrag = touchAxis {
                    active = true
                } else if length(glassOrbVel) > 4.0 {
                    glassOrbPos += glassOrbVel * dt
                    glassOrbVel *= expf(-3.0 * dt)
                    let maxX = max(8.0, gm.maxOffX)
                    let maxY = max(8.0, gm.maxOffY)
                    if glassOrbPos.x < -maxX { glassOrbPos.x = -maxX; glassOrbVel.x = abs(glassOrbVel.x) * 0.78 }
                    if glassOrbPos.x > maxX { glassOrbPos.x = maxX; glassOrbVel.x = -abs(glassOrbVel.x) * 0.78 }
                    if glassOrbPos.y < -maxY { glassOrbPos.y = -maxY; glassOrbVel.y = abs(glassOrbVel.y) * 0.78 }
                    if glassOrbPos.y > maxY { glassOrbPos.y = maxY; glassOrbVel.y = -abs(glassOrbVel.y) * 0.78 }
                    active = true
                }
            case .shatter:
                if stepShatterPhysics(dt: dt, now: now) { active = true }
            case .vector:
                let rm = canvasView?.reduceMotion ?? false
                if !rm {
                    iosVectorTime += dt
                    active = true
                }
                if iosMorphFieldA.step(dt: dt, reduceMotion: rm) { active = true }
                if iosMorphFieldB.step(dt: dt, reduceMotion: rm) { active = true }
                if iosVectorCardMorph.step(dt: dt, reduceMotion: rm) { active = true }
            case .canvas:
                if iosCanvas.step(dt: dt, reduceMotion: canvasView?.reduceMotion ?? false) { active = true }
            case .materials:
                if iosMaterials.step(dt: dt, reduceMotion: canvasView?.reduceMotion ?? false) { active = true }
            case .stamps:
                if iosStamps.step(dt: dt, reduceMotion: canvasView?.reduceMotion ?? false) { active = true }
            }
        case .reflow:
            if reflow3DSpring.step(dt: dt) { active = true }
            if reflowARSpring.step(dt: dt) { active = true }
            if reflowOrbitYawSpring.step(dt: dt) { active = true }
            if reflowOrbitPitchSpring.step(dt: dt) { active = true }
            let eff3D = max(reflow3DSpring.position, reflowARSpring.position)
            if eff3D > 0.02 && reflowAutoDrift && !isMotionRunning {
                let orbiting: Bool = if case .reflowOrbit = touchAxis { true } else { false }
                if !orbiting {
                    reflowOrbitAutoTime += dt
                    reflowOrbitYawSpring.animate(to: sinf(reflowOrbitAutoTime * 0.55) * 0.14)
                    reflowOrbitPitchSpring.animate(to: cosf(reflowOrbitAutoTime * 0.42) * 0.05)
                    active = true
                }
            }
            let dragging: Bool = if case .orbDrag = touchAxis { true } else { false }
            let orbInMotion = reflowAutoDrift || length(reflowOrbVel) > 5.0 || dragging
            if eraProgress < AppleUIEra.identityThreshold && (orbInMotion || eraTour.isRunning || eraTouchID != nil) {
                // Spin historical beachball ONLY while moving/drifting/scrubbing so resting Free Drag hits strict 0 Hz Idle!
                reflowOrbSpin = (reflowOrbSpin + dt * 1.35).truncatingRemainder(dividingBy: Float.pi * 2.0)
                active = true
            }
            if reflowStageRect.width > 60 && !dragging && (reflowAutoDrift || length(reflowOrbVel) > 5.0) {
                reflowOrbCenter += reflowOrbVel * dt
                if !reflowAutoDrift { reflowOrbVel *= expf(-2.4 * dt) }
                let bounds = reflowOrbClampBounds()
                if reflowOrbCenter.x < bounds.minX { reflowOrbCenter.x = bounds.minX; reflowOrbVel.x = abs(reflowOrbVel.x) * (reflowAutoDrift ? 1 : 0.76) }
                if reflowOrbCenter.x > bounds.maxX { reflowOrbCenter.x = bounds.maxX; reflowOrbVel.x = -abs(reflowOrbVel.x) * (reflowAutoDrift ? 1 : 0.76) }
                if reflowOrbCenter.y < bounds.minY { reflowOrbCenter.y = bounds.minY; reflowOrbVel.y = abs(reflowOrbVel.y) * (reflowAutoDrift ? 1 : 0.76) }
                if reflowOrbCenter.y > bounds.maxY { reflowOrbCenter.y = bounds.maxY; reflowOrbVel.y = -abs(reflowOrbVel.y) * (reflowAutoDrift ? 1 : 0.76) }
                active = true
            } else if !reflowAutoDrift && !dragging && length(reflowOrbVel) <= 5.0 {
                reflowOrbVel = .zero
            }
        case .skins:
            if iosBehaviors.step(dt: dt, reduceMotion: canvasView?.reduceMotion ?? false) { active = true }
        }
        return active
    }

    // MARK: - Authentic Era Chrome Helpers (2007 iPhone OS 1, 2012 iOS 6, 2014 iOS 7, 1984/2001, 2026 Liquid Glass)

    private func drawGlossyBarButton(
        ctx: RenderContext,
        id: String,
        rect: CGRect,
        label: String,
        symbol: String?,
        isAccent: Bool,
        isHovered: Bool,
        isIOS6: Bool,
        isLightMode: Bool,
        fontSizePt: CGFloat,
        clipPt: CGRect? = nil,
        layer: RenderLayer,
        zOrder: Int,
        accessibilityLabel: String? = nil
    ) {
        let cr: Float = isIOS6 ? 6.0 : 5.0
        let topCol: SIMD4<Float>
        let midTopCol: SIMD4<Float>
        let midBotCol: SIMD4<Float>
        let botCol: SIMD4<Float>
        let borderCol: SIMD4<Float>
        if isAccent {
            // Calibrated glossy sapphire blue (>= 5.5:1 white text contrast even across upper gloss half!)
            topCol = isHovered ? SIMD4(0.18, 0.44, 0.84, 1) : SIMD4(0.12, 0.36, 0.74, 1)
            midTopCol = isHovered ? SIMD4(0.10, 0.34, 0.74, 1) : SIMD4(0.07, 0.28, 0.64, 1)
            midBotCol = isHovered ? SIMD4(0.06, 0.26, 0.64, 1) : SIMD4(0.04, 0.22, 0.56, 1)
            botCol = isHovered ? SIMD4(0.04, 0.22, 0.56, 1) : SIMD4(0.03, 0.18, 0.48, 1)
            borderCol = SIMD4(0.02, 0.12, 0.34, 0.96)
        } else if isIOS6 && !isLightMode {
            topCol = isHovered ? SIMD4(0.32, 0.35, 0.41, 1) : SIMD4(0.25, 0.28, 0.34, 1)
            midTopCol = isHovered ? SIMD4(0.22, 0.25, 0.30, 1) : SIMD4(0.17, 0.20, 0.25, 1)
            midBotCol = isHovered ? SIMD4(0.15, 0.18, 0.22, 1) : SIMD4(0.12, 0.14, 0.19, 1)
            botCol = isHovered ? SIMD4(0.12, 0.15, 0.19, 1) : SIMD4(0.09, 0.11, 0.15, 1)
            borderCol = SIMD4(0.04, 0.05, 0.07, 0.96)
        } else {
            topCol = isHovered ? SIMD4(0.42, 0.52, 0.66, 1) : SIMD4(0.35, 0.45, 0.58, 1)
            midTopCol = isHovered ? SIMD4(0.31, 0.42, 0.56, 1) : SIMD4(0.26, 0.36, 0.50, 1)
            midBotCol = isHovered ? SIMD4(0.24, 0.35, 0.49, 1) : SIMD4(0.20, 0.30, 0.44, 1)
            botCol = isHovered ? SIMD4(0.20, 0.30, 0.44, 1) : SIMD4(0.16, 0.26, 0.39, 1)
            borderCol = SIMD4(0.11, 0.17, 0.26, 0.96)
        }
        // Classic 1px bottom outer light catch below beveled button
        ctx.addRect(rect.offsetBy(dx: 0, dy: 1.0), radiusPt: cr, fill: SIMD4(1, 1, 1, isIOS6 && !isLightMode ? 0.14 : 0.32), clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        // Lower base gradient
        ctx.addRect(rect, radiusPt: cr, fill: midBotCol, fillBottom: botCol, border: borderCol, borderWidthPt: 1.0, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
        // Upper glossy reflection half (hard 50% split on 2007, slightly softer on iOS 6)
        let upperH = rect.height * (isIOS6 ? 0.52 : 0.49)
        let rawUpperClip = CGRect(x: rect.minX + 0.75, y: rect.minY + 0.75, width: max(1, rect.width - 1.5), height: max(1, upperH - 0.75))
        let upperClip = clipPt.map { rawUpperClip.intersection($0) } ?? rawUpperClip
        if !upperClip.isNull && !upperClip.isEmpty {
            ctx.addRect(rect.insetBy(dx: 0.75, dy: 0.75), radiusPt: max(0, cr - 0.75), fill: topCol, fillBottom: midTopCol, clipPt: upperClip, layer: layer, bypassStyleTransform: true)
        }
        // Crisp 1px top inner specular glint
        ctx.addRect(CGRect(x: rect.minX + 2, y: rect.minY + 1.0, width: max(1, rect.width - 4), height: 1.0), fill: SIMD4(1, 1, 1, 0.24), clipPt: clipPt, layer: layer, bypassStyleTransform: true)

        let iconW: Float = symbol != nil ? Float(fontSizePt + 3) : 0
        let iconGap: Float = (symbol != nil && !label.isEmpty) ? 4.5 : 0
        let maxTextW = CGFloat(max(8, Float(rect.width) - 10 - iconW - iconGap))
        let fitted = label.isEmpty ? "" : ctx.atlas.truncateSingleLine(text: label, role: .semibold, sizePt: fontSizePt, maxWidthPt: maxTextW)
        let textW = Float(ctx.atlas.measureWidth(text: fitted, role: .semibold, sizePt: fontSizePt))
        let totalW = iconW + iconGap + textW
        let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
        let midY = Float(rect.midY)
        let emboss = SIMD4<Float>(0, 0, 0, 0.55)
        let fg = SIMD4<Float>(1, 1, 1, 0.98)

        if let sym = symbol {
            ctx.drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY - 0.9, pointSize: fontSizePt, role: .semibold, color: emboss, clipPt: clipPt, layer: layer)
            ctx.drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY, pointSize: fontSizePt, role: .semibold, color: fg, clipPt: clipPt, layer: layer)
        }
        if !fitted.isEmpty {
            let textY = midY - Float(fontSizePt * 0.62)
            ctx.drawText(fitted, xPt: startX + iconW + iconGap, yPt: textY - 0.9, role: .semibold, sizePt: fontSizePt, color: emboss, clipPt: clipPt, layer: layer)
            ctx.drawText(fitted, xPt: startX + iconW + iconGap, yPt: textY, role: .semibold, sizePt: fontSizePt, color: fg, clipPt: clipPt, layer: layer)
        }
        ctx.registerHit(HitRegion(id: id, rectPt: rect, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: accessibilityLabel ?? (label.isEmpty ? (symbol ?? id) : label), isSelected: isAccent))
    }

    private func drawEraButton(
        ctx: RenderContext,
        id: String,
        rect: CGRect,
        label: String,
        symbol: String? = nil,
        isActive: Bool = false,
        isHovered: Bool = false,
        fontSizePt: CGFloat = 11.5,
        radiusPt: Float = 14,
        modernStyle: ShowcaseButtonStyle? = nil,
        accessibilityLabel: String? = nil,
        clipPt: CGRect? = nil,
        layer: RenderLayer = .glassChrome,
        zOrder: Int = 95
    ) {
        let p = displayEraProgress
        let chrome = Self.chromeEra(for: p)
        if chrome == .iphoneOS1 || chrome == .ios6 {
            drawGlossyBarButton(
                ctx: ctx,
                id: id,
                rect: rect,
                label: label,
                symbol: symbol,
                isAccent: isActive,
                isHovered: isHovered,
                isIOS6: chrome == .ios6,
                isLightMode: ctx.hostIsLightMode,
                fontSizePt: fontSizePt,
                clipPt: clipPt,
                layer: layer,
                zOrder: zOrder,
                accessibilityLabel: accessibilityLabel
            )
            return
        }
        if chrome == .ios7 {
            // Authentic 2014 iOS 7 flat button: separate foreground accent tint from >= 5.8:1 active white-text button fill!
            let tintFg = ctx.hostIsLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.24, 0.68, 1.0, 1.0)
            let activeFill = SIMD4<Float>(0.0, 0.365, 0.796, 1.0)
            let fill = isActive ? activeFill : (ctx.hostIsLightMode ? SIMD4<Float>(1, 1, 1, 0.94) : SIMD4<Float>(0.13, 0.135, 0.155, 0.94))
            let fg = isActive ? SIMD4<Float>(1, 1, 1, 1) : tintFg
            let borderCol = isActive ? activeFill : tintFg
            let cr: Float = min(radiusPt, 6.0)
            ctx.addRect(rect, radiusPt: cr, fill: fill, border: borderCol, borderWidthPt: 1.0, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            let iconW: Float = symbol != nil ? Float(fontSizePt + 3) : 0
            let iconGap: Float = (symbol != nil && !label.isEmpty) ? 4.5 : 0
            let maxTextW = CGFloat(max(8, Float(rect.width) - 10 - iconW - iconGap))
            let fitted = label.isEmpty ? "" : ctx.atlas.truncateSingleLine(text: label, role: .medium, sizePt: fontSizePt, maxWidthPt: maxTextW)
            let textW = Float(ctx.atlas.measureWidth(text: fitted, role: .medium, sizePt: fontSizePt))
            let totalW = iconW + iconGap + textW
            let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
            let midY = Float(rect.midY)
            if let sym = symbol {
                ctx.drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY, pointSize: fontSizePt, role: .medium, color: fg, clipPt: clipPt, layer: layer)
            }
            if !fitted.isEmpty {
                ctx.drawText(fitted, xPt: startX + iconW + iconGap, yPt: midY - Float(fontSizePt * 0.62), role: .medium, sizePt: fontSizePt, color: fg, clipPt: clipPt, layer: layer)
            }
            ctx.registerHit(HitRegion(id: id, rectPt: rect, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: accessibilityLabel ?? (label.isEmpty ? (symbol ?? id) : label), isSelected: isActive))
            return
        }
        if chrome == .liquidGlass2026 {
            let st: ShowcaseButtonStyle = modernStyle ?? (isActive ? .accent : .glass)
            if isActive || st == .accent || st == .primary {
                // Calibrated accessible Liquid Glass primary/accent pill (>= 6.2:1 white text contrast in both Dark & Light!)
                let topFill = isHovered ? SIMD4<Float>(0.02, 0.42, 0.88, 1.0) : SIMD4<Float>(0.0, 0.36, 0.80, 1.0)
                let botFill = isHovered ? SIMD4<Float>(0.01, 0.35, 0.78, 1.0) : SIMD4<Float>(0.0, 0.31, 0.73, 1.0)
                let cr = min(radiusPt, Float(rect.height * 0.5))
                ctx.addSoftShadow(rect, radiusPt: cr, sigmaPt: 8, offsetYPt: 3, color: SIMD4(0, 0, 0, ctx.hostIsLightMode ? 0.14 : 0.34), clipPt: clipPt, layer: layer)
                ctx.addRect(rect, radiusPt: cr, fill: topFill, fillBottom: botFill, border: SIMD4(1, 1, 1, 0.22), borderWidthPt: 0.5, continuous: true, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
                let iconW: Float = symbol != nil ? Float(fontSizePt + 3) : 0
                let iconGap: Float = (symbol != nil && !label.isEmpty) ? 4.5 : 0
                let maxTextW = CGFloat(max(8, Float(rect.width) - 10 - iconW - iconGap))
                let fitted = label.isEmpty ? "" : ctx.atlas.truncateSingleLine(text: label, role: .semibold, sizePt: fontSizePt, maxWidthPt: maxTextW)
                let textW = Float(ctx.atlas.measureWidth(text: fitted, role: .semibold, sizePt: fontSizePt))
                let totalW = iconW + iconGap + textW
                let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
                let midY = Float(rect.midY)
                let fg = SIMD4<Float>(1, 1, 1, 0.99)
                if let sym = symbol {
                    ctx.drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY, pointSize: fontSizePt, role: .semibold, color: fg, clipPt: clipPt, layer: layer)
                }
                if !fitted.isEmpty {
                    ctx.drawText(fitted, xPt: startX + iconW + iconGap, yPt: midY - Float(fontSizePt * 0.62), role: .semibold, sizePt: fontSizePt, color: fg, clipPt: clipPt, layer: layer)
                }
                ctx.registerHit(HitRegion(id: id, rectPt: rect, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: accessibilityLabel ?? (label.isEmpty ? (symbol ?? id) : label), isSelected: isActive))
                return
            }
            ctx.eraButton(id: id, rect: rect, label: label, symbol: symbol, style: st, isSelected: isActive, isHovered: isHovered, accessibilityLabel: accessibilityLabel, fontSizePt: fontSizePt, radiusPt: radiusPt, clipPt: clipPt, layer: layer, zOrder: zOrder)
            return
        }
        // 1984 System 1 & 2001 OS X Aqua: crisp high-contrast historical buttons
        if chrome == .aqua2001 && isActive {
            // Deepened sapphire Aqua pill (>= 6.2:1 white text contrast without lower cyan blowout!)
            let cr = min(radiusPt, Float(rect.height * 0.5))
            ctx.addSoftShadow(rect, radiusPt: cr, sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0.02, 0.16, 0.44, 0.28), clipPt: clipPt, layer: layer)
            ctx.addRect(rect, radiusPt: cr, fill: SIMD4(0.03, 0.26, 0.66, 1.0), fillBottom: SIMD4(0.04, 0.32, 0.74, 1.0), border: SIMD4(0.02, 0.16, 0.46, 0.95), borderWidthPt: 0.75, clipPt: clipPt, layer: layer, bypassStyleTransform: true)
            let rawSheen = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: max(1, rect.width - 2), height: max(1, rect.height * 0.44))
            let sheenClip = clipPt.map { rawSheen.intersection($0) } ?? rawSheen
            if !sheenClip.isNull && !sheenClip.isEmpty {
                ctx.addRect(rect.insetBy(dx: 1, dy: 1), radiusPt: max(0, cr - 1), fill: SIMD4(1, 1, 1, 0.22), fillBottom: SIMD4(1, 1, 1, 0.03), clipPt: sheenClip, layer: layer, bypassStyleTransform: true)
            }
            let iconW: Float = symbol != nil ? Float(fontSizePt + 3) : 0
            let iconGap: Float = (symbol != nil && !label.isEmpty) ? 4.5 : 0
            let maxTextW = CGFloat(max(8, Float(rect.width) - 10 - iconW - iconGap))
            let fitted = label.isEmpty ? "" : ctx.atlas.truncateSingleLine(text: label, role: .semibold, sizePt: fontSizePt, maxWidthPt: maxTextW)
            let textW = Float(ctx.atlas.measureWidth(text: fitted, role: .semibold, sizePt: fontSizePt))
            let totalW = iconW + iconGap + textW
            let startX = Float(rect.minX) + (Float(rect.width) - totalW) * 0.5
            let midY = Float(rect.midY)
            if let sym = symbol {
                ctx.drawSymbol(sym, centerXPt: startX + iconW * 0.5, centerYPt: midY, pointSize: fontSizePt, role: .semibold, color: SIMD4(1, 1, 1, 1), clipPt: clipPt, layer: layer)
            }
            if !fitted.isEmpty {
                ctx.drawText(fitted, xPt: startX + iconW + iconGap, yPt: midY - Float(fontSizePt * 0.62), role: .semibold, sizePt: fontSizePt, color: SIMD4(1, 1, 1, 1), clipPt: clipPt, layer: layer)
            }
            ctx.registerHit(HitRegion(id: id, rectPt: rect, clipRectPt: clipPt, zOrder: zOrder, role: .button, label: accessibilityLabel ?? (label.isEmpty ? (symbol ?? id) : label), isSelected: true))
            return
        }
        let st: ShowcaseButtonStyle = isActive ? .primary : .subtle
        ctx.eraButton(id: id, rect: rect, label: label, symbol: symbol, style: st, isSelected: isActive, isHovered: isHovered, accessibilityLabel: accessibilityLabel, fontSizePt: fontSizePt, radiusPt: radiusPt, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    /// Era-authentic N-segment (2-way or 3-way) submode control matching all 6 Apple UI eras (1984 -> 2026) with WCAG AA contrast.
    private func drawEraSegmentedControl(
        ctx: RenderContext,
        rect: CGRect,
        segments: [(id: String, label: String)],
        selectedIndex: Int,
        pressedID: String?,
        layer: RenderLayer = .glassChrome,
        zOrder: Int = 98
    ) {
        let count = segments.count
        guard count >= 2 else { return }
        let chrome = Self.chromeEra(for: displayEraProgress)
        let fontPt: CGFloat = count >= 3 ? 10.5 : 11.0
        let textOffY: CGFloat = count >= 3 ? 6.4 : 6.8
        let segW = rect.width / CGFloat(count)
        let rects: [CGRect] = (0..<count).map { idx in
            let x0 = rect.minX + CGFloat(idx) * segW
            let x1 = (idx == count - 1) ? rect.maxX : (rect.minX + CGFloat(idx + 1) * segW)
            return CGRect(x: x0, y: rect.minY, width: max(1, x1 - x0), height: rect.height)
        }

        if chrome == .mac1984 {
            ctx.addRect(rect, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.25, layer: layer, bypassStyleTransform: true)
            for (idx, seg) in segments.enumerated() {
                let r = rects[idx]
                let isSel = (idx == selectedIndex)
                if isSel {
                    ctx.addRect(r, radiusPt: 0, fill: SIMD4(0, 0, 0, 1), layer: layer, bypassStyleTransform: true)
                }
                let role: FontRole = isSel ? .bold : .medium
                let fitted = ctx.atlas.truncateSingleLine(text: seg.label, role: role, sizePt: fontPt, maxWidthPt: max(8, r.width - 4))
                let tw = Float(ctx.atlas.measureWidth(text: fitted, role: role, sizePt: fontPt))
                ctx.drawText(fitted, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY - textOffY), role: role, sizePt: fontPt, color: isSel ? SIMD4(1, 1, 1, 1) : SIMD4(0, 0, 0, 1), clipPt: r, layer: layer)
                ctx.registerHit(HitRegion(id: seg.id, rectPt: r, zOrder: zOrder, role: .tab, label: seg.label, isSelected: isSel))
                if idx > 0 {
                    ctx.addRect(CGRect(x: r.minX - 0.5, y: rect.minY, width: 1.0, height: rect.height), fill: SIMD4(0, 0, 0, 1), layer: layer, bypassStyleTransform: true)
                }
            }
            return
        }

        if chrome == .iphoneOS1 || chrome == .ios6 {
            for (idx, seg) in segments.enumerated() {
                let r = rects[idx].insetBy(dx: 1.25, dy: 0)
                drawGlossyBarButton(ctx: ctx, id: seg.id, rect: r, label: seg.label, symbol: nil, isAccent: idx == selectedIndex, isHovered: pressedID == seg.id, isIOS6: chrome == .ios6, isLightMode: ctx.hostIsLightMode, fontSizePt: fontPt, layer: layer, zOrder: zOrder)
            }
            return
        }

        if chrome == .ios7 {
            let tintFg = ctx.hostIsLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.24, 0.68, 1.0, 1.0)
            let activeFill = SIMD4<Float>(0.0, 0.365, 0.796, 1.0)
            let bgFill = ctx.hostIsLightMode ? SIMD4<Float>(1, 1, 1, 0.94) : SIMD4<Float>(0.12, 0.125, 0.145, 0.94)
            ctx.addRect(rect, radiusPt: 6.0, fill: bgFill, border: tintFg, borderWidthPt: 1.0, layer: layer, bypassStyleTransform: true)
            for (idx, seg) in segments.enumerated() {
                let r = rects[idx]
                let isSel = (idx == selectedIndex)
                if isSel {
                    ctx.addRect(r.insetBy(dx: 0.5, dy: 0.5), radiusPt: 5.0, fill: activeFill, layer: layer, bypassStyleTransform: true)
                }
                if idx > 0 && !isSel && (idx - 1 != selectedIndex) {
                    ctx.addRect(CGRect(x: r.minX - 0.5, y: rect.minY + 1, width: 1.0, height: rect.height - 2), fill: tintFg, layer: layer, bypassStyleTransform: true)
                }
                let role: FontRole = isSel ? .semibold : .medium
                let fitted = ctx.atlas.truncateSingleLine(text: seg.label, role: role, sizePt: fontPt, maxWidthPt: max(8, r.width - 4))
                let tw = Float(ctx.atlas.measureWidth(text: fitted, role: role, sizePt: fontPt))
                ctx.drawText(fitted, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY - textOffY), role: role, sizePt: fontPt, color: isSel ? SIMD4(1, 1, 1, 1) : tintFg, clipPt: r, layer: layer)
                ctx.registerHit(HitRegion(id: seg.id, rectPt: r, zOrder: zOrder, role: .tab, label: seg.label, isSelected: isSel))
            }
            return
        }

        if chrome == .aqua2001 {
            let cr = Float(rect.height * 0.5)
            ctx.addRect(rect, radiusPt: cr, fill: SIMD4(0.95, 0.96, 0.98, 0.98), border: SIMD4(0.58, 0.66, 0.76, 0.95), borderWidthPt: 0.85, layer: layer, bypassStyleTransform: true)
            for (idx, seg) in segments.enumerated() {
                let r = rects[idx].insetBy(dx: 2, dy: 2)
                let isSel = (idx == selectedIndex)
                if isSel {
                    let icr = Float(r.height * 0.5)
                    ctx.addRect(r, radiusPt: icr, fill: SIMD4(0.03, 0.26, 0.66, 1.0), fillBottom: SIMD4(0.04, 0.32, 0.74, 1.0), border: SIMD4(0.02, 0.16, 0.46, 0.95), borderWidthPt: 0.75, layer: layer, bypassStyleTransform: true)
                }
                let role: FontRole = isSel ? .semibold : .medium
                let fitted = ctx.atlas.truncateSingleLine(text: seg.label, role: role, sizePt: fontPt, maxWidthPt: max(8, r.width - 4))
                let tw = Float(ctx.atlas.measureWidth(text: fitted, role: role, sizePt: fontPt))
                ctx.drawText(fitted, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY - textOffY), role: role, sizePt: fontPt, color: isSel ? SIMD4(1, 1, 1, 1) : SIMD4(0.08, 0.14, 0.24, 0.98), clipPt: r, layer: layer)
                ctx.registerHit(HitRegion(id: seg.id, rectPt: rects[idx], zOrder: zOrder, role: .tab, label: seg.label, isSelected: isSel))
            }
            return
        }

        // 2026 Liquid Glass floating segmented capsule (calibrated >= 5:1 active-pill vs track contrast in BOTH Dark & Light!)
        let cr = Float(rect.height * 0.5)
        let trackFill = ctx.hostIsLightMode ? SIMD4<Float>(0.88, 0.89, 0.92, 0.94) : SIMD4<Float>(0.11, 0.12, 0.145, 0.96)
        let trackBord = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.14) : SIMD4<Float>(1, 1, 1, 0.18)
        ctx.addRect(rect, radiusPt: cr, fill: trackFill, border: trackBord, borderWidthPt: 0.75, continuous: true, layer: layer, bypassStyleTransform: true)
        for (idx, seg) in segments.enumerated() {
            let r = rects[idx].insetBy(dx: 2, dy: 2)
            let isSel = (idx == selectedIndex)
            if isSel {
                if ctx.hostIsLightMode {
                    // Accessible sapphire pill (~5.1:1 vs light track, ~6.4:1 white text contrast!)
                    ctx.addSoftShadow(r, radiusPt: Float(r.height * 0.5), sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.14), layer: layer)
                    ctx.addRect(r, radiusPt: Float(r.height * 0.5), fill: SIMD4(0.0, 0.36, 0.80, 1.0), fillBottom: SIMD4(0.0, 0.30, 0.72, 1.0), border: SIMD4(1, 1, 1, 0.22), borderWidthPt: 0.5, continuous: true, layer: layer, bypassStyleTransform: true)
                } else {
                    // Crisp luminous alabaster pill in Dark Mode (~13.5:1 vs dark track, ~15.5:1 deep-ink text contrast!)
                    ctx.addSoftShadow(r, radiusPt: Float(r.height * 0.5), sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.36), layer: layer)
                    ctx.addRect(r, radiusPt: Float(r.height * 0.5), fill: SIMD4(0.94, 0.955, 0.985, 1.0), fillBottom: SIMD4(0.87, 0.895, 0.945, 1.0), border: SIMD4(1, 1, 1, 0.65), borderWidthPt: 0.5, continuous: true, layer: layer, bypassStyleTransform: true)
                }
            }
            let fg: SIMD4<Float> = isSel
                ? (ctx.hostIsLightMode ? SIMD4(1, 1, 1, 0.99) : SIMD4(0.04, 0.05, 0.08, 0.99))
                : (ctx.hostIsLightMode ? SIMD4(0.14, 0.16, 0.21, 0.98) : SIMD4(0.84, 0.86, 0.92, 0.98))
            let role: FontRole = isSel ? .semibold : .medium
            let fitted = ctx.atlas.truncateSingleLine(text: seg.label, role: role, sizePt: fontPt, maxWidthPt: max(8, r.width - 4))
            let tw = Float(ctx.atlas.measureWidth(text: fitted, role: role, sizePt: fontPt))
            ctx.drawText(fitted, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY - textOffY), role: role, sizePt: fontPt, color: fg, clipPt: r, layer: layer)
            ctx.registerHit(HitRegion(id: seg.id, rectPt: rects[idx], zOrder: zOrder, role: .tab, label: seg.label, isSelected: isSel))
        }
    }

    private func drawMonolithMark(ctx: RenderContext, rect: CGRect, fallbackColor: SIMD4<Float>, layer: RenderLayer = .glassChrome) {
        let brandYear: String = {
            switch Self.chromeEra(for: displayEraProgress) {
            case .mac1984: return "1984"
            case .aqua2001: return "2001"
            case .iphoneOS1, .ios6: return "2007"
            case .ios7: return "2014"
            case .liquidGlass2026: return "2026"
            }
        }()
        if let comp = canvasView?.compositor,
           let iconTex = IOSPhotoCache.shared.eraIconTexture(eraYear: brandYear, compositor: comp) {
            ctx.addIconSprite(rect, texture: iconTex, opacity: 1.0, nearestSampling: brandYear == "1984", layer: layer)
        } else {
            ctx.drawSymbol("diamond.fill", centerXPt: Float(rect.midX), centerYPt: Float(rect.midY), pointSize: rect.height * 0.72, role: .semibold, color: fallbackColor, layer: layer)
        }
    }

    // MARK: - Pure-Function Scene Graph (1 UIView Metal)

    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        safeArea: UIEdgeInsets,
        scale: Float,
        isLightMode: Bool,
        activeTouchPt: CGPoint?,
        pressedID: String?
    ) {
        _ = activeTouchPt
        lastViewport = viewportPt
        lastSafeArea = safeArea
        let effEra = displayEraProgress
        ctx.setEraProgress(effEra)
        notifyStatusBarStyleIfNeeded()

        ctx.backdrop.style = .contours
        ctx.backdrop.intensity = 0.48

        let chrome = Self.chromeEra(for: effEra)
        let isFloatingModern = (chrome == .liquidGlass2026)
        let isIOS1 = (chrome == .iphoneOS1)
        let isIOS6 = (chrome == .ios6)
        let isIOS7 = (chrome == .ios7)
        let isEdgeIOS = isIOS1 || isIOS6 || isIOS7
        let is1984 = (chrome == .mac1984)
        let is2001 = (chrome == .aqua2001)

        let isCompactH = viewportPt.height < 460
        let topSafe = max(safeArea.top, isCompactH ? 6 : 20)
        let botSafe = max(safeArea.bottom, isCompactH ? 6 : 16)
        let floatLeft = max(18, safeArea.left + 8)
        let floatRight = max(18, safeArea.right + 8)
        let floatW = max(200, viewportPt.width - floatLeft - floatRight)

        let topBarH: CGFloat = isCompactH ? 32 : 38
        let navBarH: CGFloat = isCompactH ? 34 : 44
        let headerY: CGFloat = isEdgeIOS ? topSafe : (topSafe + (isCompactH ? 2 : 6))
        let contentTop: CGFloat = isEdgeIOS ? (topSafe + navBarH + 3) : (headerY + topBarH + (isCompactH ? 4 : 8))
        lastContentTop = contentTop

        let tabBarH: CGFloat = isCompactH ? 42 : (isEdgeIOS ? (isIOS7 ? 50 : 52) : 58)
        let tabBarRect: CGRect = isEdgeIOS
            ? CGRect(x: 0, y: viewportPt.height - botSafe - tabBarH, width: viewportPt.width, height: tabBarH + botSafe)
            : CGRect(x: floatLeft, y: viewportPt.height - botSafe - tabBarH - (isCompactH ? 3 : 6), width: floatW, height: tabBarH)
        let eraBarH: CGFloat = isCompactH ? 36 : 44
        let eraBarRect: CGRect = isEdgeIOS
            ? CGRect(x: 0, y: tabBarRect.minY - eraBarH, width: viewportPt.width, height: eraBarH)
            : CGRect(x: floatLeft, y: tabBarRect.minY - eraBarH - (isCompactH ? 4 : 8), width: floatW, height: eraBarH)
        lastEraBarRect = eraBarRect
        lastTabBarRect = tabBarRect
        let contentBottom: CGFloat = eraBarRect.minY - (isEdgeIOS ? 3 : (isCompactH ? 4 : 8))
        let contentRect = CGRect(x: 0, y: contentTop, width: viewportPt.width, height: max(20, contentBottom - contentTop))

        // iOS 26/27 bottom scroll-edge soft blur veil behind the floating Liquid Glass tab + era bars
        if isFloatingModern && !ctx.reduceTransparency {
            let bottomBarSpan = max(48, viewportPt.height - eraBarRect.minY)
            ctx.configureBottomScrollEdgeEffect(
                remainingScrollPt: 28,
                barHeightPt: bottomBarSpan
            )
        }

        switch activeTab {
        case .lists:
            switch listsSubmode {
            case .stream:
                buildStreamTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            case .markdown100MB:
                buildMarkdown100MBTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            case .swipe:
                buildSwipeTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            case .kanban:
                buildKanbanTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            }
        case .grid:
            switch gridSubmode {
            case .calendar:
                buildCalendarTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            case .gallery:
                buildGridTab(ctx: ctx, rect: contentRect, viewport: viewportPt, topSafe: topSafe, pressedID: pressedID)
            case .charts:
                buildChartsTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            }
        case .glass:
            buildGlassTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
        case .reflow:
            buildReflowTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
        case .skins:
            buildSkinsTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
        }

        let m = canvasView?.compositor.lastMetrics ?? PerfMetrics()
        let isIdle = canvasView?.isIdleSuspended ?? false
        let fps = canvasView?.currentFPS ?? 0
        let displayGpuMs = m.gpuTimingValid ? m.gpuExecMs : m.lastCompletedGpuMs
        let hudStr = (isIdle || fps < 5.0)
            ? "1 UIView · 0 Hz Idle"
            : String(format: "1 UIView · %.0f fps · %.1f ms", fps, displayGpuMs)
        let hudW = Float(ctx.atlas.measureWidth(text: hudStr, role: .monoMedium, sizePt: 10.5))

        // MARK: Top Navigation / Status Chrome
        let gp = ctx.glassInk(.primary)
        let eraInfo = AppleUIEra.nearest(to: effEra)

        if isIOS1 || isIOS6 {
            let statusRect = CGRect(x: 0, y: 0, width: viewportPt.width, height: topSafe)
            let navRect = CGRect(x: 0, y: topSafe, width: viewportPt.width, height: navBarH)
            let stTop: SIMD4<Float> = isIOS1
                ? SIMD4(0.115, 0.120, 0.132, 1)
                : (isLightMode ? SIMD4(0.155, 0.235, 0.345, 1) : SIMD4(0.095, 0.105, 0.125, 1))
            let stBot: SIMD4<Float> = isIOS1
                ? SIMD4(0.015, 0.015, 0.020, 1)
                : (isLightMode ? SIMD4(0.095, 0.155, 0.245, 1) : SIMD4(0.045, 0.052, 0.065, 1))
            ctx.addRect(statusRect, fill: stTop, fillBottom: stBot, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: 0, y: topSafe - 1, width: viewportPt.width, height: 1), fill: SIMD4(0, 0, 0, 0.88), layer: .glassChrome, bypassStyleTransform: true)

            ctx.addRect(CGRect(x: 0, y: navRect.maxY, width: viewportPt.width, height: 4), fill: SIMD4(0, 0, 0, 0.24), fillBottom: SIMD4(0, 0, 0, 0.0), layer: .glassChrome, bypassStyleTransform: true)

            if isIOS1 {
                let halfH: CGFloat = navBarH * 0.49
                ctx.addRect(CGRect(x: 0, y: navRect.minY, width: navRect.width, height: halfH), fill: SIMD4(0.325, 0.420, 0.545, 1), fillBottom: SIMD4(0.245, 0.345, 0.475, 1), layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: 0, y: navRect.minY + halfH, width: navRect.width, height: navRect.height - halfH), fill: SIMD4(0.185, 0.285, 0.415, 1), fillBottom: SIMD4(0.145, 0.235, 0.360, 1), layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: 0, y: navRect.minY, width: navRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.34), layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: 0, y: navRect.maxY - 1.0, width: navRect.width, height: 1.0), fill: SIMD4(0.095, 0.135, 0.195, 1.0), layer: .glassChrome, bypassStyleTransform: true)
            } else if isLightMode {
                ctx.addLiquidGlass(navRect, radiusPt: 0, tint: SIMD4(0.145, 0.265, 0.435, 0.98), border: .zero, borderWidthPt: 0, layer: .glassChrome)
                ctx.addRect(CGRect(x: 0, y: navRect.minY, width: navRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.32), layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: 0, y: navRect.maxY - 1.0, width: navRect.width, height: 1.0), fill: SIMD4(0.105, 0.175, 0.280, 1.0), layer: .glassChrome, bypassStyleTransform: true)
            } else {
                ctx.addLiquidGlass(navRect, radiusPt: 0, tint: SIMD4(0.145, 0.165, 0.204, 0.98), border: .zero, borderWidthPt: 0, layer: .glassChrome)
                ctx.addRect(CGRect(x: 0, y: navRect.minY, width: navRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.18), layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: 0, y: navRect.maxY - 1.0, width: navRect.width, height: 1.0), fill: SIMD4(0.0, 0.0, 0.0, 1.0), layer: .glassChrome, bypassStyleTransform: true)
            }

            let markRect = CGRect(x: max(12, safeArea.left + 8), y: navRect.midY - 10, width: 20, height: 20)
            drawMonolithMark(ctx: ctx, rect: markRect, fallbackColor: SIMD4(1, 1, 1, 0.96), layer: .glassChrome)
            let emboss = SIMD4<Float>(0, 0, 0, 0.64)
            ctx.drawText("ZeroKit", xPt: Float(markRect.maxX + 7), yPt: Float(navRect.midY - 9.0) - 0.9, role: .bold, sizePt: 15.0, color: emboss, layer: .glassChrome)
            ctx.drawText("ZeroKit", xPt: Float(markRect.maxX + 7), yPt: Float(navRect.midY - 9.0), role: .bold, sizePt: 15.0, color: SIMD4(1, 1, 1, 1.0), layer: .glassChrome)

            let themeBtn = CGRect(x: navRect.maxX - max(44, safeArea.right + 40), y: navRect.midY - 13, width: 32, height: 26)
            ctx.drawText(hudStr, xPt: Float(themeBtn.minX - 10) - hudW, yPt: Float(navRect.midY - 6.5) - 0.8, role: .monoMedium, sizePt: 10.5, color: SIMD4(0, 0, 0, 0.62), layer: .glassChrome)
            ctx.drawText(hudStr, xPt: Float(themeBtn.minX - 10) - hudW, yPt: Float(navRect.midY - 6.5), role: .monoMedium, sizePt: 10.5, color: SIMD4(1, 1, 1, 0.98), layer: .glassChrome)
            drawGlossyBarButton(ctx: ctx, id: "ios_toggle_theme", rect: themeBtn, label: "", symbol: isLightMode ? "moon.fill" : "sun.max.fill", isAccent: false, isHovered: pressedID == "ios_toggle_theme", isIOS6: isIOS6, isLightMode: isLightMode, fontSizePt: 12.0, layer: .glassChrome, zOrder: 120, accessibilityLabel: "Toggle Appearance")
        } else if isIOS7 {
            let fullNav = CGRect(x: 0, y: 0, width: viewportPt.width, height: topSafe + navBarH)
            let navTint = isLightMode ? SIMD4<Float>(0.969, 0.969, 0.973, 0.86) : SIMD4<Float>(0.110, 0.110, 0.118, 0.88)
            let hairline = isLightMode ? SIMD4<Float>(0.784, 0.780, 0.800, 1.0) : SIMD4<Float>(0.220, 0.220, 0.228, 1.0)
            ctx.addLiquidGlass(fullNav, radiusPt: 0, tint: navTint, border: .zero, borderWidthPt: 0, layer: .glassChrome)
            ctx.addRect(CGRect(x: 0, y: fullNav.maxY - 0.5, width: fullNav.width, height: 0.5), fill: hairline, layer: .glassChrome, bypassStyleTransform: true)

            let navRow = CGRect(x: 0, y: topSafe, width: viewportPt.width, height: navBarH)
            let markRect = CGRect(x: max(14, safeArea.left + 8), y: navRow.midY - 9.5, width: 19, height: 19)
            let blue7 = isLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.16, 0.60, 1.0, 1.0)
            let titleCol = isLightMode ? SIMD4<Float>(0.0, 0.0, 0.0, 0.96) : SIMD4<Float>(1.0, 1.0, 1.0, 0.96)
            let hudCol = isLightMode ? SIMD4<Float>(0.34, 0.34, 0.38, 0.96) : SIMD4<Float>(0.72, 0.72, 0.76, 0.96)
            drawMonolithMark(ctx: ctx, rect: markRect, fallbackColor: blue7, layer: .glassChrome)
            ctx.drawText("ZeroKit", xPt: Float(markRect.maxX + 7), yPt: Float(navRow.midY - 8.5), role: .semibold, sizePt: 15.0, color: titleCol, layer: .glassChrome)

            let themeBtn = CGRect(x: navRow.maxX - max(42, safeArea.right + 38), y: navRow.midY - 14, width: 30, height: 28)
            ctx.drawText(hudStr, xPt: Float(themeBtn.minX - 8) - hudW, yPt: Float(navRow.midY - 6.5), role: .monoMedium, sizePt: 10.5, color: hudCol, layer: .glassChrome)
            ctx.drawSymbol(isLightMode ? "moon.fill" : "sun.max.fill", centerXPt: Float(themeBtn.midX), centerYPt: Float(themeBtn.midY), pointSize: 15.0, role: .regular, color: blue7, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: "ios_toggle_theme", rectPt: themeBtn, zOrder: 120, role: .button, label: "Toggle Appearance"))
        } else {
            let topBarRect = CGRect(x: floatLeft, y: headerY, width: floatW, height: topBarH)
            let barRad = Float(topBarH * 0.5)
            ctx.addSoftShadow(topBarRect, radiusPt: barRad, sigmaPt: 14, offsetYPt: 5, color: SIMD4(0, 0, 0, ctx.palette.isLight ? 0.10 : 0.34), occluderOpaque: true, layer: .glassChrome)
            ctx.addLiquidGlass(topBarRect, radiusPt: barRad, layer: .glassChrome)

            let markRect = CGRect(x: topBarRect.minX + 9, y: topBarRect.midY - 9.5, width: 19, height: 19)
            drawMonolithMark(ctx: ctx, rect: markRect, fallbackColor: ctx.palette.accent, layer: .glassChrome)
            if isFloatingModern {
                ctx.drawText("ZeroKit", xPt: Float(markRect.maxX + 6), yPt: Float(topBarRect.midY - 7.5), role: .semibold, sizePt: 13.0, color: gp.color, layer: .glassChrome, vibrancy: gp.vibrancy)
                let hudModernCol = isLightMode ? SIMD4<Float>(0.24, 0.25, 0.29, 0.94) : SIMD4<Float>(0.82, 0.84, 0.88, 0.94)
                ctx.drawText(hudStr, xPt: Float(topBarRect.maxX - 42) - hudW, yPt: Float(topBarRect.midY - 6.5), role: .monoMedium, sizePt: 10.5, color: hudModernCol, layer: .glassChrome)
            } else {
                let inkP = is1984 ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(0.04, 0.06, 0.12, 0.98)
                let inkS = is1984 ? SIMD4<Float>(0, 0, 0, 0.88) : SIMD4<Float>(0.16, 0.22, 0.32, 0.94)
                ctx.drawText("ZeroKit", xPt: Float(markRect.maxX + 6), yPt: Float(topBarRect.midY - 7.5), role: .semibold, sizePt: 13.0, color: inkP, layer: .glassChrome)
                ctx.drawText(hudStr, xPt: Float(topBarRect.maxX - 42) - hudW, yPt: Float(topBarRect.midY - 6.5), role: .monoMedium, sizePt: 10.5, color: inkS, layer: .glassChrome)
            }
            let btnD = min(30.0, topBarH - 6)
            let themeBtn = CGRect(x: topBarRect.maxX - btnD - 4, y: topBarRect.midY - btnD * 0.5, width: btnD, height: btnD)
            ctx.eraButton(id: "ios_toggle_theme", rect: themeBtn, label: "", symbol: isLightMode ? "moon.fill" : "sun.max.fill", style: .subtle, isHovered: pressedID == "ios_toggle_theme", accessibilityLabel: "Toggle Appearance", fontSizePt: 12.5, radiusPt: Float(btnD * 0.5), layer: .glassChrome, zOrder: 120)
        }

        // MARK: 40-Year Apple UI Era Time-Slider (safe-area aware horizontal coordinate system!)
        let eFrac = CGFloat(max(0, min(1, effEra / AppleUIEra.maxProgress)))
        let innerLeftX: CGFloat = floatLeft
        let innerRightX: CGFloat = max(innerLeftX + 200, viewportPt.width - floatRight)
        let yrBadgeW: CGFloat = 66
        let yrX = innerRightX - yrBadgeW - 10
        let tourD: CGFloat = isCompactH ? 26 : 30
        let tourBtn = CGRect(x: innerLeftX + 7, y: eraBarRect.midY - tourD * 0.5, width: tourD, height: tourD)
        let tMinX = tourBtn.maxX + 16
        let tMaxX = yrX - 20
        let tW = max(84, tMaxX - tMinX)
        let trackH: CGFloat = isIOS7 ? 2.5 : 5.0
        let trackR = CGRect(x: tMinX, y: eraBarRect.minY + (isCompactH ? 10 : (isIOS7 ? 13 : 12)), width: tW, height: trackH)
        eraTrackRect = trackR
        let eKnobX = trackR.minX + eFrac * tW

        // Register high-zOrder chrome blockers strictly intersected with eraBarRect (ZERO bleed above or below compact timeline!)
        let eraTrackHitR = trackR.insetBy(dx: -14, dy: -14).intersection(eraBarRect)
        ctx.registerHit(HitRegion(id: "ios_era_bar_bg", rectPt: eraBarRect, zOrder: 129, role: .group, label: "Era Timeline Bar"))
        ctx.registerHit(HitRegion(id: "ios_era_track", rectPt: eraTrackHitR, clipRectPt: eraBarRect, zOrder: 130, role: .slider, label: "Apple UI Era Scrubber", value: "\(eraInfo.yearLabel) \(eraInfo.shortName)"))
        ctx.registerHit(HitRegion(id: "ios_tab_bar_bg", rectPt: tabBarRect, zOrder: 129, role: .group, label: "Tab Bar"))

        if isIOS1 || isIOS6 {
            // Edge-to-edge glossy 2007/2012 iOS toolbar housing the Era Scrubber
            let halfH = eraBarRect.height * 0.5
            let barTop: SIMD4<Float> = isIOS1
                ? SIMD4(0.285, 0.335, 0.405, 1)
                : (isLightMode ? SIMD4(0.320, 0.420, 0.560, 1) : SIMD4(0.205, 0.228, 0.270, 1))
            let barMidT: SIMD4<Float> = isIOS1
                ? SIMD4(0.205, 0.250, 0.315, 1)
                : (isLightMode ? SIMD4(0.245, 0.340, 0.475, 1) : SIMD4(0.145, 0.165, 0.200, 1))
            let barMidB: SIMD4<Float> = isIOS1
                ? SIMD4(0.145, 0.180, 0.232, 1)
                : (isLightMode ? SIMD4(0.205, 0.295, 0.425, 1) : SIMD4(0.115, 0.130, 0.162, 1))
            let barBot: SIMD4<Float> = isIOS1
                ? SIMD4(0.105, 0.132, 0.175, 1)
                : (isLightMode ? SIMD4(0.160, 0.240, 0.360, 1) : SIMD4(0.085, 0.098, 0.122, 1))
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY, width: eraBarRect.width, height: halfH), fill: barTop, fillBottom: barMidT, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY + halfH, width: eraBarRect.width, height: eraBarRect.height - halfH), fill: barMidB, fillBottom: barBot, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY, width: eraBarRect.width, height: 1.0), fill: SIMD4(0.08, 0.11, 0.15, 0.95), layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY + 1.0, width: eraBarRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.26), layer: .glassChrome, bypassStyleTransform: true)

            drawGlossyBarButton(ctx: ctx, id: "ios_era_tour", rect: tourBtn, label: "", symbol: eraTour.isRunning ? "stop.fill" : "play.fill", isAccent: eraTour.isRunning, isHovered: pressedID == "ios_era_tour", isIOS6: isIOS6, isLightMode: isLightMode, fontSizePt: 11.0, layer: .glassChrome, zOrder: 132, accessibilityLabel: eraTour.isRunning ? "Stop Era Tour" : "Play 40-Year Era Tour")

            let emb = SIMD4<Float>(0, 0, 0, 0.60)
            ctx.drawText(eraInfo.yearLabel, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 8) - 0.8, role: .bold, sizePt: 11.5, color: emb, layer: .glassChrome)
            ctx.drawText(eraInfo.yearLabel, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 8), role: .bold, sizePt: 11.5, color: SIMD4(1, 1, 1, 0.99), layer: .glassChrome)
            ctx.drawText(eraInfo.shortName, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 23), role: .medium, sizePt: 9.5, color: SIMD4(1, 1, 1, 0.90), maxWidthPt: yrBadgeW, layer: .glassChrome)

            // Recessed UISlider track + bright sapphire fill
            ctx.addRect(trackR.offsetBy(dx: 0, dy: 0.75), radiusPt: 2.5, fill: SIMD4(1, 1, 1, 0.22), layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(trackR, radiusPt: 2.5, fill: SIMD4(0.08, 0.11, 0.15, 0.92), border: SIMD4(0, 0, 0, 0.65), borderWidthPt: 0.75, layer: .glassChrome, materialTag: 5.0, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(5, tW * eFrac), height: trackH), radiusPt: 2.5, fill: SIMD4(0.32, 0.68, 1.0, 1), fillBottom: SIMD4(0.11, 0.42, 0.88, 1), layer: .glassChrome, bypassStyleTransform: true)

            for era in AppleUIEra.allCases {
                let tx = trackR.minX + CGFloat(era.progress / AppleUIEra.maxProgress) * tW
                let isNear = (era == eraInfo)
                ctx.addRect(CGRect(x: tx - 0.75, y: trackR.midY - 3.5, width: 1.5, height: 7), radiusPt: 0.75, fill: isNear ? SIMD4(0.45, 0.78, 1.0, 1) : SIMD4(1, 1, 1, 0.50), layer: .glassChrome, bypassStyleTransform: true)
                let yw = Float(ctx.atlas.measureWidth(text: era.yearLabel, role: isNear ? .semibold : .regular, sizePt: 8.5))
                ctx.drawText(era.yearLabel, xPt: Float(tx) - yw * 0.5, yPt: Float(eraBarRect.minY + 25), role: isNear ? .semibold : .regular, sizePt: 8.5, color: isNear ? SIMD4(1, 1, 1, 0.99) : SIMD4(1, 1, 1, 0.80), layer: .glassChrome)
                let hitY = eraBarRect.minY + min(22, eraBarRect.height * 0.5)
                let hitH = max(14, eraBarRect.maxY - hitY)
                ctx.registerHit(HitRegion(id: "ios_era_\(era.rawValue)", rectPt: CGRect(x: tx - 18, y: hitY, width: 36, height: hitH), clipRectPt: eraBarRect, zOrder: 131, role: .button, label: era.fullLabel, isSelected: isNear))
            }

            // Iconic 2007 glossy white UISlider orb / 2012 iOS 6 conical brushed-steel metallic dome knob!
            let kD: CGFloat = (eraTouchID != nil) ? 19 : 16
            let eKnobR = CGRect(x: eKnobX - kD * 0.5, y: trackR.midY - kD * 0.5, width: kD, height: kD)
            ctx.addSoftShadow(eKnobR, radiusPt: Float(kD * 0.5), sigmaPt: 2.5, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.45), layer: .glassChrome)
            if isIOS6 {
                ctx.addRect(eKnobR, radiusPt: Float(kD * 0.5), fill: SIMD4(0.88, 0.90, 0.93, 1), border: SIMD4(0.18, 0.22, 0.28, 0.90), borderWidthPt: 0.85, layer: .glassChrome, materialTag: 3.0, bypassStyleTransform: true)
            } else {
                ctx.addRect(eKnobR, radiusPt: Float(kD * 0.5), fill: SIMD4(1, 1, 1, 1), fillBottom: SIMD4(0.80, 0.83, 0.88, 1), border: SIMD4(0.16, 0.20, 0.27, 0.90), borderWidthPt: 0.85, layer: .glassChrome, bypassStyleTransform: true)
            }
        } else if isIOS7 {
            // 2014 iOS 7 flat translucent era bar with 0.5pt top hairline & pure #0064DB / #2997FF flat slider (ZERO 4-sided outline!)
            let barTint = isLightMode ? SIMD4<Float>(0.972, 0.972, 0.976, 0.88) : SIMD4<Float>(0.110, 0.110, 0.118, 0.90)
            let hairline = isLightMode ? SIMD4<Float>(0.784, 0.780, 0.800, 1.0) : SIMD4<Float>(0.220, 0.220, 0.228, 1.0)
            let blue7 = isLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.16, 0.60, 1.0, 1.0)
            let priCol = isLightMode ? SIMD4<Float>(0.0, 0.0, 0.0, 0.96) : SIMD4<Float>(1.0, 1.0, 1.0, 0.96)
            let secCol = isLightMode ? SIMD4<Float>(0.34, 0.34, 0.38, 0.96) : SIMD4<Float>(0.70, 0.70, 0.74, 0.94)

            ctx.addLiquidGlass(eraBarRect, radiusPt: 0, tint: barTint, border: .zero, borderWidthPt: 0, layer: .glassChrome)
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY, width: eraBarRect.width, height: 0.5), fill: hairline, layer: .glassChrome, bypassStyleTransform: true)

            ctx.drawSymbol(eraTour.isRunning ? "stop.fill" : "play.fill", centerXPt: Float(tourBtn.midX), centerYPt: Float(tourBtn.midY), pointSize: 13.0, role: .medium, color: blue7, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: "ios_era_tour", rectPt: tourBtn, zOrder: 132, role: .button, label: eraTour.isRunning ? "Stop Era Tour" : "Play 40-Year Era Tour", isSelected: eraTour.isRunning))

            ctx.drawText(eraInfo.yearLabel, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 8), role: .semibold, sizePt: 11.5, color: priCol, layer: .glassChrome)
            ctx.drawText(eraInfo.shortName, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 23), role: .regular, sizePt: 9.5, color: secCol, maxWidthPt: yrBadgeW, layer: .glassChrome)

            let trackBg = isLightMode ? SIMD4<Float>(0.76, 0.76, 0.78, 1.0) : SIMD4<Float>(0.28, 0.28, 0.31, 1.0)
            ctx.addRect(trackR, radiusPt: 1.25, fill: trackBg, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(3, tW * eFrac), height: trackH), radiusPt: 1.25, fill: blue7, layer: .glassChrome, bypassStyleTransform: true)

            for era in AppleUIEra.allCases {
                let tx = trackR.minX + CGFloat(era.progress / AppleUIEra.maxProgress) * tW
                let isNear = (era == eraInfo)
                ctx.addRect(CGRect(x: tx - 0.5, y: trackR.midY - 3, width: 1.0, height: 6), fill: isNear ? blue7 : secCol, layer: .glassChrome, bypassStyleTransform: true)
                let yw = Float(ctx.atlas.measureWidth(text: era.yearLabel, role: isNear ? .semibold : .regular, sizePt: 8.5))
                ctx.drawText(era.yearLabel, xPt: Float(tx) - yw * 0.5, yPt: Float(eraBarRect.minY + 25), role: isNear ? .semibold : .regular, sizePt: 8.5, color: isNear ? blue7 : secCol, layer: .glassChrome)
                let hitY = eraBarRect.minY + min(22, eraBarRect.height * 0.5)
                let hitH = max(14, eraBarRect.maxY - hitY)
                ctx.registerHit(HitRegion(id: "ios_era_\(era.rawValue)", rectPt: CGRect(x: tx - 18, y: hitY, width: 36, height: hitH), clipRectPt: eraBarRect, zOrder: 131, role: .button, label: era.fullLabel, isSelected: isNear))
            }

            let kD: CGFloat = (eraTouchID != nil) ? 19 : 16
            let eKnobR = CGRect(x: eKnobX - kD * 0.5, y: trackR.midY - kD * 0.5, width: kD, height: kD)
            ctx.addSoftShadow(eKnobR, radiusPt: Float(kD * 0.5), sigmaPt: 3.0, offsetYPt: 1.5, color: SIMD4(0, 0, 0, isLightMode ? 0.18 : 0.42), layer: .glassChrome)
            ctx.addRect(eKnobR, radiusPt: Float(kD * 0.5), fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, isLightMode ? 0.14 : 0.35), borderWidthPt: 0.5, layer: .glassChrome, bypassStyleTransform: true)
        } else {
            // 1984 System 1, 2001 OS X Aqua, and 2026 Liquid Glass Era Bar
            ctx.addSoftShadow(eraBarRect, radiusPt: 22, sigmaPt: 16, offsetYPt: 6, color: SIMD4(0, 0, 0, ctx.palette.isLight ? 0.10 : 0.32), occluderOpaque: true, layer: .glassChrome)
            ctx.addLiquidGlass(eraBarRect, radiusPt: 22, layer: .glassChrome)
            if isFloatingModern && ctx.reduceTransparency {
                let scrimCol = isLightMode ? SIMD4<Float>(0.96, 0.965, 0.98, 0.94) : SIMD4<Float>(0.08, 0.085, 0.10, 0.94)
                ctx.addRect(eraBarRect.insetBy(dx: 1.0, dy: 1.0), radiusPt: 21.0, fill: scrimCol, continuous: true, layer: .glassChrome, bypassStyleTransform: true)
            }

            ctx.eraButton(
                id: "ios_era_tour",
                rect: tourBtn,
                label: "",
                symbol: eraTour.isRunning ? "stop.fill" : "play.fill",
                style: eraTour.isRunning ? .accent : .subtle,
                isHovered: pressedID == "ios_era_tour",
                accessibilityLabel: eraTour.isRunning ? "Stop Era Tour" : "Play 40-Year Era Tour",
                fontSizePt: 11.5,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 132
            )

            let yrPri: SIMD4<Float>
            let yrSec: SIMD4<Float>
            if isFloatingModern {
                yrPri = isLightMode ? SIMD4(0.05, 0.06, 0.09, 0.98) : SIMD4(1.0, 1.0, 1.0, 0.99)
                yrSec = isLightMode ? SIMD4(0.18, 0.20, 0.25, 0.96) : SIMD4(0.86, 0.88, 0.94, 0.96)
            } else {
                yrPri = is1984 ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(0.04, 0.06, 0.12, 0.98)
                yrSec = is1984 ? SIMD4<Float>(0, 0, 0, 0.88) : SIMD4<Float>(0.14, 0.20, 0.30, 0.96)
            }
            ctx.drawText(eraInfo.yearLabel, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 8), role: .bold, sizePt: 11.5, color: yrPri, layer: .glassChrome)
            ctx.drawText(eraInfo.shortName, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 23), role: .medium, sizePt: 9.5, color: yrSec, maxWidthPt: yrBadgeW, layer: .glassChrome)

            ctx.addRect(trackR, radiusPt: 2.5, fill: ctx.palette.borderStrong, layer: .glassChrome)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(5, tW * eFrac), height: 5), radiusPt: 2.5, fill: ctx.palette.accent, layer: .glassChrome)

            for era in AppleUIEra.allCases {
                let tx = trackR.minX + CGFloat(era.progress / AppleUIEra.maxProgress) * tW
                let isNear = (era == eraInfo)
                ctx.addRect(CGRect(x: tx - 0.75, y: trackR.midY - 4, width: 1.5, height: 8), radiusPt: 0.75, fill: isNear ? ctx.palette.accent : yrSec, layer: .glassChrome)
                let yw = Float(ctx.atlas.measureWidth(text: era.yearLabel, role: isNear ? .semibold : .regular, sizePt: 8.5))
                ctx.drawText(era.yearLabel, xPt: Float(tx) - yw * 0.5, yPt: Float(eraBarRect.minY + 25), role: isNear ? .semibold : .regular, sizePt: 8.5, color: isNear ? yrPri : yrSec, layer: .glassChrome)
                let hitY = eraBarRect.minY + min(22, eraBarRect.height * 0.5)
                let hitH = max(14, eraBarRect.maxY - hitY)
                ctx.registerHit(HitRegion(id: "ios_era_\(era.rawValue)", rectPt: CGRect(x: tx - 18, y: hitY, width: 36, height: hitH), clipRectPt: eraBarRect, zOrder: 131, role: .button, label: era.fullLabel, isSelected: isNear))
            }

            let eKnobW: CGFloat = (eraTouchID != nil) ? 26 : 15
            let eKnobH: CGFloat = (eraTouchID != nil) ? 21 : 15
            let eKnobR = CGRect(x: eKnobX - eKnobW * 0.5, y: trackR.midY - eKnobH * 0.5, width: eKnobW, height: eKnobH)
            if eraTouchID != nil && effEra > 4.5 && !ctx.suppressesGlassLiftLens && !ctx.reduceTransparency {
                ctx.addLiftLens(eKnobR, radiusPt: Float(eKnobH * 0.5), style: .controlKnob, lift: 1.0, layer: .glassChrome)
            } else {
                ctx.addSoftShadow(eKnobR, radiusPt: Float(eKnobH * 0.5), sigmaPt: 3, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.28), layer: .glassChrome)
                ctx.addRect(eKnobR, radiusPt: Float(eKnobH * 0.5), fill: SIMD4(1, 1, 1, 0.98), border: ctx.palette.borderStrong, borderWidthPt: 0.75, layer: .glassChrome)
            }
        }

        // MARK: Bottom Tab Bar (1:1 per-era authentic UITabBar!)
        let tabCount = CGFloat(Tab.allCases.count)
        if isIOS1 || isIOS6 {
            // Iconic 2007 iPhone OS 1 & 2012 iOS 6 glossy black-glass edge-to-edge UITabBar!
            let glossHalfH: CGFloat = 25.0
            let upperTop: SIMD4<Float> = isIOS1 ? SIMD4(0.184, 0.184, 0.196, 1) : SIMD4(0.220, 0.231, 0.258, 1)
            let upperBot: SIMD4<Float> = isIOS1 ? SIMD4(0.086, 0.086, 0.094, 1) : SIMD4(0.106, 0.114, 0.133, 1)
            let lowerTop: SIMD4<Float> = isIOS1 ? SIMD4(0.032, 0.032, 0.038, 1) : SIMD4(0.047, 0.052, 0.062, 1)
            let lowerBot: SIMD4<Float> = SIMD4(0.0, 0.0, 0.0, 1)
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY, width: tabBarRect.width, height: glossHalfH), fill: upperTop, fillBottom: upperBot, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY + glossHalfH, width: tabBarRect.width, height: tabBarRect.height - glossHalfH), fill: lowerTop, fillBottom: lowerBot, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY, width: tabBarRect.width, height: 1.0), fill: SIMD4(0, 0, 0, 1), layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY + 1.0, width: tabBarRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.22), layer: .glassChrome, bypassStyleTransform: true)

            let innerPad: CGFloat = 4
            let segW = (tabBarRect.width - innerPad * 2) / tabCount
            let wellX = tabBarRect.minX + innerPad + CGFloat(tabIndicatorSpring.position) * segW + 2
            let activeWell = CGRect(x: wellX, y: tabBarRect.minY + 3.5, width: segW - 4, height: tabBarH - 7)
            ctx.addRect(activeWell, radiusPt: isIOS6 ? 5.0 : 4.0, fill: SIMD4(1, 1, 1, 0.15), fillBottom: SIMD4(1, 1, 1, 0.06), border: SIMD4(1, 1, 1, 0.12), borderWidthPt: 0.75, layer: .glassChrome, bypassStyleTransform: true)

            let selCyan = isIOS6 ? SIMD4<Float>(0.28, 0.68, 1.0, 1.0) : SIMD4<Float>(0.25, 0.67, 1.0, 1.0)
            let unselSilver = SIMD4<Float>(0.68, 0.69, 0.73, 0.98)
            for tab in Tab.allCases {
                let r = CGRect(x: tabBarRect.minX + innerPad + CGFloat(tab.rawValue) * segW, y: tabBarRect.minY + 2, width: segW, height: tabBarH - 4)
                let isSel = (tab == activeTab)
                if isSel {
                    ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 8.5), pointSize: 17.5, role: .bold, color: SIMD4(0.28, 0.72, 1.0, 0.30), layer: .glassChrome)
                }
                ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 8), pointSize: 16.5, role: isSel ? .semibold : .medium, color: isSel ? selCyan : unselSilver, layer: .glassChrome)
                let tw = Float(ctx.atlas.measureWidth(text: tab.title, role: isSel ? .bold : .medium, sizePt: 10.5))
                ctx.drawText(tab.title, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY + 6.5), role: isSel ? .bold : .medium, sizePt: 10.5, color: isSel ? SIMD4(1, 1, 1, 0.99) : unselSilver, layer: .glassChrome)
                ctx.registerHit(HitRegion(id: "ios_tab_\(tab.rawValue)", rectPt: r, zOrder: 130, role: .tab, label: tab.title, isSelected: isSel))
            }
        } else if isIOS7 {
            // Authentic 2014 iOS 7 flat frosted translucent UITabBar (0.5pt top hairline, ZERO active pill — crisp accessible #0064DB / #2997FF tint!)
            let barTint = isLightMode ? SIMD4<Float>(0.976, 0.976, 0.980, 0.92) : SIMD4<Float>(0.110, 0.110, 0.118, 0.92)
            let hairline = isLightMode ? SIMD4<Float>(0.700, 0.700, 0.715, 1.0) : SIMD4<Float>(0.220, 0.220, 0.228, 1.0)
            ctx.addLiquidGlass(tabBarRect, radiusPt: 0, tint: barTint, border: .zero, borderWidthPt: 0, layer: .glassChrome)
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY, width: tabBarRect.width, height: 0.5), fill: hairline, layer: .glassChrome, bypassStyleTransform: true)

            let blue7 = isLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.16, 0.60, 1.0, 1.0)
            let gray7 = isLightMode ? SIMD4<Float>(0.36, 0.36, 0.40, 0.98) : SIMD4<Float>(0.64, 0.64, 0.68, 0.96)
            let segW = tabBarRect.width / tabCount
            for tab in Tab.allCases {
                let r = CGRect(x: CGFloat(tab.rawValue) * segW, y: tabBarRect.minY + 2, width: segW, height: tabBarH - 4)
                let isSel = (tab == activeTab)
                let col = isSel ? blue7 : gray7
                ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 7.5), pointSize: 16.5, role: isSel ? .semibold : .regular, color: col, layer: .glassChrome)
                let tw = Float(ctx.atlas.measureWidth(text: tab.title, role: isSel ? .medium : .regular, sizePt: 10.5))
                ctx.drawText(tab.title, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY + 6.5), role: isSel ? .medium : .regular, sizePt: 10.5, color: col, layer: .glassChrome)
                ctx.registerHit(HitRegion(id: "ios_tab_\(tab.rawValue)", rectPt: r, zOrder: 130, role: .tab, label: tab.title, isSelected: isSel))
            }
        } else {
            // 1984 System 1, 2001 OS X Aqua (concentric 11pt outer / 6pt inner rounded-rect), and 2026 Liquid Glass floating capsule Tab Bar!
            let tabLiftTarget: Float = (isFloatingModern && !ctx.reduceTransparency && !ctx.suppressesGlassLiftLens && !tabScrubCancelled && (
                tabTouchID != nil || (pressedID?.hasPrefix("ios_tab_") == true)
            )) ? 1.0 : 0.0
            if ctx.reduceMotion {
                tabLiftSpring.snap(to: tabLiftTarget)
                tabStretchSpring.snap(to: 0)
            } else {
                tabLiftSpring.animate(to: tabLiftTarget)
                let speed = isDraggingTabScrub ? min(1.0, abs(tabScrubVelocity) / 900.0) : 0.0
                tabStretchSpring.animate(to: speed * 0.14)
            }
            let tabLift = (isFloatingModern && !ctx.reduceTransparency && !ctx.suppressesGlassLiftLens)
                ? max(0, min(1, tabLiftSpring.position))
                : 0
            let tabStretchMag = (!ctx.reduceMotion && tabLift > 0.01) ? max(-0.08, min(0.18, tabStretchSpring.position)) : 0
            let tabStretch = SIMD2<Float>(1.0 + tabStretchMag, max(0.86, 1.0 - tabStretchMag * 0.42))

            let tabBarOuterR: Float = is2001 ? 11.0 : Float(tabBarRect.height * 0.5)
            ctx.addSoftShadow(tabBarRect, radiusPt: tabBarOuterR, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, ctx.palette.isLight ? 0.10 : 0.36), occluderOpaque: true, layer: .glassChrome)
            ctx.addLiquidGlass(tabBarRect, radiusPt: tabBarOuterR, layer: .glassChrome)
            if isFloatingModern && ctx.reduceTransparency {
                let tabScrim = isLightMode ? SIMD4<Float>(0.96, 0.965, 0.98, 0.94) : SIMD4<Float>(0.08, 0.085, 0.10, 0.94)
                ctx.addRect(tabBarRect.insetBy(dx: 1.0, dy: 1.0), radiusPt: max(4, tabBarOuterR - 1), fill: tabScrim, continuous: true, layer: .glassChrome, bypassStyleTransform: true)
            }

            let innerPad: CGFloat = 5
            let segW = (tabBarRect.width - innerPad * 2) / tabCount
            if isFloatingModern && tabTouchID != nil && !isDraggingTabScrub,
               let pressedTab = tabScrubPressedTab {
                tabIndicatorSpring.animate(to: Float(pressedTab.rawValue))
            }
            let rawPillX: CGFloat
            if isFloatingModern, let cx = tabScrubCenterX, isDraggingTabScrub {
                rawPillX = cx - segW * 0.5
            } else {
                rawPillX = tabBarRect.minX + innerPad + CGFloat(tabIndicatorSpring.position) * segW
            }
            let scaleCG = CGFloat(max(1.0, scale))
            let px0 = round(rawPillX * scaleCG) / scaleCG
            let px1 = round((rawPillX + segW) * scaleCG) / scaleCG
            let activePill = CGRect(x: px0, y: tabBarRect.minY + innerPad, width: max(1, px1 - px0), height: tabBarRect.height - innerPad * 2)
            let whiteGlyphClip = is2001
                ? activePill.insetBy(dx: 1.0, dy: 0)
                : activePill.insetBy(dx: 0.5 / scaleCG, dy: 0)
            if is1984 {
                // Crisp 1-bit inverted black active tab in 1984 System 1!
                ctx.addRect(activePill, radiusPt: 0, fill: SIMD4(0, 0, 0, 1), layer: .glassChrome, bypassStyleTransform: true)
            } else if is2001 {
                // Controlled curved sapphire Aqua active tab rounded-rect (continuous supercircle matching outer 11pt bar minus 5pt inset = exact concentric 6pt inner!)
                let cr: Float = 6.0
                ctx.addSoftShadow(activePill, radiusPt: cr, sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0.02, 0.16, 0.44, 0.28), layer: .glassChrome)
                ctx.addRect(activePill, radiusPt: cr, fill: SIMD4(0.03, 0.25, 0.64, 1.0), fillBottom: SIMD4(0.04, 0.31, 0.72, 1.0), border: SIMD4(0.02, 0.16, 0.46, 0.95), borderWidthPt: 0.75, continuous: true, layer: .glassChrome, bypassStyleTransform: true)
                let sheenClip = CGRect(x: activePill.minX + 1, y: activePill.minY + 1, width: max(1, activePill.width - 2), height: max(1, activePill.height * 0.44))
                ctx.addRect(activePill.insetBy(dx: 1, dy: 1), radiusPt: max(0, cr - 1), fill: SIMD4(1, 1, 1, 0.22), fillBottom: SIMD4(1, 1, 1, 0.03), continuous: true, clipPt: sheenClip, layer: .glassChrome, bypassStyleTransform: true)
            } else {
                let restPillScale: Float = ctx.reduceTransparency
                    ? 1.0
                    : (isLightMode ? (1.0 - tabLift) : (1.0 - tabLift * (isDraggingTabScrub ? 0.91 : 0.78)))
                if restPillScale > 0.01 {
                    let pillFill = isLightMode ? SIMD4<Float>(0, 0, 0, 0.08 * restPillScale) : SIMD4<Float>(1, 1, 1, 0.12 * restPillScale)
                    ctx.addRect(activePill, radiusPt: Float(activePill.height * 0.5), fill: pillFill, continuous: true, layer: .glassChrome, bypassStyleTransform: true)
                }
            }

            if is1984 || is2001 {
                // Geometrically exact dual-pass InvertRect polarity (zero disappearing or leaking glyphs at any fractional spring position!)
                let baseCol = is1984 ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(0.08, 0.14, 0.24, 0.98)
                let labelDY: CGFloat = is2001 ? 4.5 : 6.0
                for tab in Tab.allCases {
                    let r = CGRect(x: tabBarRect.minX + innerPad + CGFloat(tab.rawValue) * segW, y: tabBarRect.minY + innerPad, width: segW, height: tabBarRect.height - innerPad * 2)
                    let isSel = (tab == activeTab)
                    let tw = Float(ctx.atlas.measureWidth(text: tab.title, role: isSel ? .semibold : .medium, sizePt: 10.5))
                    // Pass 1: unclipped dark ink across full bar
                    ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 8), pointSize: 16, role: isSel ? .semibold : .medium, color: baseCol, layer: .glassChrome)
                    ctx.drawText(tab.title, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY + labelDY), role: isSel ? .semibold : .medium, sizePt: 10.5, color: baseCol, layer: .glassChrome)
                    // Pass 2: pure white ink clipped strictly inside the pixel-aligned activePill interior!
                    if r.intersects(whiteGlyphClip) {
                        if is2001 {
                            ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 8.9), pointSize: 16, role: isSel ? .semibold : .medium, color: SIMD4(0, 0, 0, 0.50), clipPt: whiteGlyphClip, layer: .glassChrome)
                            ctx.drawText(tab.title, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY + labelDY - 0.9), role: isSel ? .semibold : .medium, sizePt: 10.5, color: SIMD4(0, 0, 0, 0.50), clipPt: whiteGlyphClip, layer: .glassChrome)
                        }
                        ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 8), pointSize: 16, role: isSel ? .semibold : .medium, color: SIMD4(1, 1, 1, 1), clipPt: whiteGlyphClip, layer: .glassChrome)
                        ctx.drawText(tab.title, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY + labelDY), role: isSel ? .semibold : .medium, sizePt: 10.5, color: SIMD4(1, 1, 1, 1), clipPt: whiteGlyphClip, layer: .glassChrome)
                    }
                    ctx.registerHit(HitRegion(id: "ios_tab_\(tab.rawValue)", rectPt: r, zOrder: 130, role: .tab, label: tab.title, isSelected: isSel))
                }
                lastTabSegRects = []
            } else {
                // 2026 Liquid Glass: genuine translucent glass with vibrant inactive ink + crisp accent active tint + lifted `_UILiquidLensView`!
                let activeTint = isLightMode ? SIMD4<Float>(0.0, 0.35, 0.88, 1.0) : SIMD4<Float>(0.36, 0.78, 1.0, 1.0)
                let inactiveInk = ctx.glassInk(.primary).withOpacity(0.80)
                var segRects: [CGRect] = []
                segRects.reserveCapacity(Tab.allCases.count)
                for tab in Tab.allCases {
                    let r = CGRect(x: tabBarRect.minX + innerPad + CGFloat(tab.rawValue) * segW, y: tabBarRect.minY + innerPad, width: segW, height: tabBarRect.height - innerPad * 2)
                    segRects.append(r)
                    let isSel = (tab == activeTab)
                    let tw = Float(ctx.atlas.measureWidth(text: tab.title, role: isSel ? .semibold : .medium, sizePt: 10.5))
                    let tabInk: Ink = isSel ? .solid(activeTint) : inactiveInk
                    ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 8), pointSize: 16, role: isSel ? .semibold : .medium, ink: tabInk, layer: .glassChrome)
                    ctx.drawText(tab.title, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY + 6), role: isSel ? .semibold : .medium, sizePt: 10.5, ink: tabInk, layer: .glassChrome)
                    ctx.registerHit(HitRegion(id: "ios_tab_\(tab.rawValue)", rectPt: r, zOrder: 130, role: .tab, label: tab.title, isSelected: isSel))
                }
                lastTabSegRects = segRects

                if tabLift > 0.004 {
                    let expandX: CGFloat = (innerPad + 3.84) * CGFloat(tabLift)
                    let expandY: CGFloat = (innerPad + 2.30) * CGFloat(tabLift)
                    var lensRect = activePill.insetBy(dx: -expandX, dy: -expandY)
                    if abs(tabStretch.x - 1.0) > 0.001 || abs(tabStretch.y - 1.0) > 0.001 {
                        let nw = lensRect.width * CGFloat(tabStretch.x)
                        let nh = lensRect.height * CGFloat(tabStretch.y)
                        lensRect = CGRect(x: lensRect.midX - nw * 0.5, y: lensRect.midY - nh * 0.5, width: nw, height: nh)
                    }
                    ctx.addLiftLens(
                        lensRect,
                        radiusPt: Float(lensRect.height * 0.5),
                        style: .selectionPill,
                        lift: tabLift,
                        layer: .glassChrome
                    )
                }
            }
        }
    }

    // MARK: - Tab 1A: 120 Hz Streaming Agent Transcript (0.0 pt Scroll Anchor Stability)

    private func buildStreamTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padL: CGFloat = max(14, lastSafeArea.left + 8)
        let padR: CGFloat = max(14, lastSafeArea.right + 8)
        let usableW = max(220, viewport.width - padL - padR)
        let isCompactH = rect.height < 230
        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let is1984 = (chrome == .mac1984)
        let isLightCanvas = ctx.palette.isLight

        // Row 1: [ Stream | 100 MB | Swipe ] 3-way submode switcher + compact 0.0 pt drift status pill
        let row1Y = rect.minY + 2
        let row1H: CGFloat = isCompactH ? 26 : 30
        let segW: CGFloat = min(232, max(196, usableW * 0.64))
        let segR = CGRect(x: padL, y: row1Y, width: segW, height: row1H)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_lists_sub_stream", "Stream"),
                ("ios_lists_sub_md", "100 MB"),
                ("ios_lists_sub_swipe", "Swipe"),
                ("ios_lists_sub_kanban", "Kanban")
            ],
            selectedIndex: 0,
            pressedID: pressedID
        )

        let driftOk = streamLab.maxAnchorDriftPt < 0.5
        let fullStatus = String(format: "%.1f pt drift · %d tok", streamLab.maxAnchorDriftPt, streamLab.totalStreamedTokens)
        let shortStatus = String(format: "%.1f pt drift", streamLab.maxAnchorDriftPt)
        let availStatW = max(72, viewport.width - padR - segR.maxX - 10)
        let fullW = ceil(CGFloat(ctx.atlas.measureWidth(text: fullStatus, role: .monoMedium, sizePt: 10.0))) + 24
        let statusStr = fullW <= availStatW ? fullStatus : shortStatus
        let statusW = min(availStatW, ceil(CGFloat(ctx.atlas.measureWidth(text: statusStr, role: .monoMedium, sizePt: 10.0))) + 24)
        let statR = CGRect(x: viewport.width - padR - statusW, y: row1Y + (row1H - 24) * 0.5, width: statusW, height: 24)
        let statFill: SIMD4<Float>
        let statBord: SIMD4<Float>
        let statInk: SIMD4<Float>
        let dotCol: SIMD4<Float>
        if is1984 {
            statFill = SIMD4(1, 1, 1, 1)
            statBord = SIMD4(0, 0, 0, 1)
            statInk = SIMD4(0, 0, 0, 1)
            dotCol = SIMD4(0, 0, 0, 1)
        } else if isLightCanvas {
            statFill = SIMD4(1, 1, 1, 0.92)
            statBord = SIMD4(0, 0, 0, 0.14)
            statInk = driftOk ? SIMD4(0.04, 0.42, 0.18, 1.0) : SIMD4(0.64, 0.34, 0.0, 1.0)
            dotCol = statInk
        } else {
            statFill = SIMD4(0.11, 0.12, 0.145, 0.92)
            statBord = SIMD4(1, 1, 1, 0.14)
            statInk = driftOk ? SIMD4(0.36, 0.92, 0.56, 1.0) : SIMD4(1.0, 0.76, 0.26, 1.0)
            dotCol = statInk
        }
        ctx.addRect(statR, radiusPt: is1984 ? 0 : 12, fill: statFill, border: statBord, borderWidthPt: is1984 ? 1.25 : 0.75, layer: .glassChrome, bypassStyleTransform: true)
        ctx.addRect(CGRect(x: statR.minX + 8, y: statR.midY - 3, width: 6, height: 6), radiusPt: is1984 ? 0 : 3, fill: dotCol, layer: .glassChrome, bypassStyleTransform: true)
        ctx.drawText(statusStr, xPt: Float(statR.minX + 18), yPt: Float(statR.midY - 5.8), role: .monoMedium, sizePt: 10.0, color: statInk, maxWidthPt: max(20, statR.width - 22), clipPt: statR, layer: .glassChrome)

        // Row 2: Compact playback + speed controls
        let row2H: CGFloat = isCompactH ? 24 : 30
        let row2Y = row1Y + row1H + (isCompactH ? 4 : 6)
        let gap: CGFloat = 5
        let speedW: CGFloat = usableW >= 350 ? 58 : max(46, floor((usableW - 144) / 3.0))
        let speedTotalW = speedW * 3 + gap * 2
        let leftAvail = max(96, usableW - speedTotalW - 8)
        let playW = min(74, floor((leftAvail - gap) * 0.50))
        let replayW = min(74, floor((leftAvail - gap) * 0.50))

        var bx = padL
        drawEraButton(
            ctx: ctx,
            id: "stream_toggle_play",
            rect: CGRect(x: bx, y: row2Y, width: playW, height: row2H),
            label: streamLab.isPlaying ? "Pause" : "Play",
            symbol: streamLab.isPlaying ? "pause.fill" : "play.fill",
            isActive: streamLab.isPlaying,
            isHovered: pressedID == "stream_toggle_play",
            fontSizePt: 10.5,
            radiusPt: Float(row2H * 0.5),
            modernStyle: streamLab.isPlaying ? .accent : .glass,
            layer: .glassChrome,
            zOrder: 95
        )
        bx += playW + gap

        drawEraButton(
            ctx: ctx,
            id: "stream_restart",
            rect: CGRect(x: bx, y: row2Y, width: replayW, height: row2H),
            label: "Replay",
            symbol: "arrow.counterclockwise",
            isActive: false,
            isHovered: pressedID == "stream_restart",
            fontSizePt: 10.5,
            radiusPt: Float(row2H * 0.5),
            modernStyle: .glass,
            layer: .glassChrome,
            zOrder: 95
        )

        let speeds: [(Float, String, String)] = [
            (1.0, "stream_speed_1x", "200 t/s"),
            (2.0, "stream_speed_2x", "400 t/s"),
            (4.0, "stream_speed_4x", "800 t/s")
        ]
        var sx = viewport.width - padR - speedTotalW
        for (mult, sid, lbl) in speeds {
            let isSel = abs(streamLab.speedMultiplier - mult) < 0.1
            drawEraButton(
                ctx: ctx,
                id: sid,
                rect: CGRect(x: sx, y: row2Y, width: speedW, height: row2H),
                label: lbl,
                isActive: isSel,
                isHovered: pressedID == sid,
                fontSizePt: 10.0,
                radiusPt: Float(row2H * 0.5),
                modernStyle: isSel ? .primary : .glass,
                layer: .glassChrome,
                zOrder: 95
            )
            sx += speedW + gap
        }

        // Scrollable 120 Hz Transcript Viewport (strictly bounded above eraBarRect in portrait & landscape!)
        let vpY = row2Y + row2H + (isCompactH ? 4 : 6)
        let vp = CGRect(x: lastSafeArea.left, y: vpY, width: max(200, viewport.width - lastSafeArea.left - lastSafeArea.right), height: max(0, rect.maxY - vpY))
        streamViewportRect = vp
        streamLab.buildCompactMobileScene(ctx: ctx, viewport: vp, theme: Self.streamMobileTheme(eraProgress: effEra, isLightMode: ctx.hostIsLightMode), pressedID: pressedID) { [weak self] c, bid, brect, blbl, bsym, bact, bhov, bfs, brad, bclip, blayer, bz in
            self?.drawEraButton(ctx: c, id: bid, rect: brect, label: blbl, symbol: bsym, isActive: bact, isHovered: bhov, fontSizePt: bfs, radiusPt: brad, modernStyle: bact ? .accent : .glass, clipPt: bclip, layer: blayer, zOrder: bz)
        }
    }

    // MARK: - Tab 1B: 100 MB Zero-Copy mmap Markdown (~500k Blocks · 0 Blanks · 6 Eras)

    private func buildMarkdown100MBTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let is1984 = (chrome == .mac1984)
        let isLightCanvas = ctx.palette.isLight

        if case .idle = markdownLab.loadState {
            markdownLab.ensureLoadedAsync { [weak self] in
                self?.canvasView?.requestRender(immediateWake: true)
            }
        }

        // Row 1: [ Stream | 100 MB | Swipe ] 3-way switcher + live 100 MB telemetry pill (horizontal safe-area aware!)
        let padL: CGFloat = max(14, lastSafeArea.left + 8)
        let padR: CGFloat = max(14, lastSafeArea.right + 8)
        let mdUsableW = max(220, viewport.width - padL - padR)
        let isCompactH = rect.height < 230
        let row1Y = rect.minY + 2
        let row1H: CGFloat = isCompactH ? 26 : 30
        let segW: CGFloat = min(232, max(196, mdUsableW * 0.64))
        let segR = CGRect(x: padL, y: row1Y, width: segW, height: row1H)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_lists_sub_stream", "Stream"),
                ("ios_lists_sub_md", "100 MB"),
                ("ios_lists_sub_swipe", "Swipe"),
                ("ios_lists_sub_kanban", "Kanban")
            ],
            selectedIndex: 1,
            pressedID: pressedID
        )

        let availStatW = max(68, viewport.width - padR - segR.maxX - 8)
        let candidates: [String] = markdownLab.isLoaded ? [
            "\(markdownLab.formattedSizeMB) · \(markdownLab.formattedBlockCount) blk · \(markdownLab.blankFrameCount) blanks",
            "\(markdownLab.formattedSizeMB) · \(markdownLab.formattedBlockCount) blk",
            "\(markdownLab.formattedSizeMB) · \(markdownLab.formattedBlockCount)",
            "\(markdownLab.formattedBlockCount) blk"
        ] : ["Indexing 100 MB...", "Loading..."]
        var statusStr = candidates.last!
        for cand in candidates {
            let cw = ceil(CGFloat(ctx.atlas.measureWidth(text: cand, role: .monoMedium, sizePt: 9.5))) + 22
            if cw <= availStatW {
                statusStr = cand
                break
            }
        }
        let statusW = min(availStatW, ceil(CGFloat(ctx.atlas.measureWidth(text: statusStr, role: .monoMedium, sizePt: 9.5))) + 22)
        let statR = CGRect(x: viewport.width - padR - statusW, y: row1Y + (row1H - 24) * 0.5, width: statusW, height: 24)
        let statFill: SIMD4<Float>
        let statBord: SIMD4<Float>
        let statInk: SIMD4<Float>
        let dotCol: SIMD4<Float>
        if is1984 {
            statFill = SIMD4(1, 1, 1, 1)
            statBord = SIMD4(0, 0, 0, 1)
            statInk = SIMD4(0, 0, 0, 1)
            dotCol = SIMD4(0, 0, 0, 1)
        } else if isLightCanvas {
            statFill = SIMD4(1, 1, 1, 0.92)
            statBord = SIMD4(0, 0, 0, 0.14)
            statInk = markdownLab.blankFrameCount == 0 ? SIMD4(0.04, 0.42, 0.18, 1.0) : SIMD4(0.64, 0.34, 0.0, 1.0)
            dotCol = statInk
        } else {
            statFill = SIMD4(0.11, 0.12, 0.145, 0.92)
            statBord = SIMD4(1, 1, 1, 0.14)
            statInk = markdownLab.blankFrameCount == 0 ? SIMD4(0.36, 0.92, 0.56, 1.0) : SIMD4(1.0, 0.76, 0.26, 1.0)
            dotCol = statInk
        }
        ctx.addRect(statR, radiusPt: is1984 ? 0 : 12, fill: statFill, border: statBord, borderWidthPt: is1984 ? 1.25 : 0.75, layer: .glassChrome, bypassStyleTransform: true)
        ctx.addRect(CGRect(x: statR.minX + 7, y: statR.midY - 3, width: 6, height: 6), radiusPt: is1984 ? 0 : 3, fill: dotCol, layer: .glassChrome, bypassStyleTransform: true)
        ctx.drawText(statusStr, xPt: Float(statR.minX + 16), yPt: Float(statR.midY - 5.5), role: .monoMedium, sizePt: 9.5, color: statInk, maxWidthPt: max(20, statR.width - 20), clipPt: statR, layer: .glassChrome)

        // Row 2: Quick Jump [ Top | Mid | End ] + [ Auto-Scrub ] + live position % readout
        let row2H: CGFloat = isCompactH ? 24 : 28
        let row2Y = row1Y + row1H + (isCompactH ? 4 : 6)
        let gap: CGFloat = 5
        let scrubW: CGFloat = mdUsableW >= 350 ? 104 : 92
        let jumpW: CGFloat = mdUsableW >= 350 ? 52 : 44
        var bx = padL
        let jumps: [(String, String, Double)] = [
            ("ios_md_top", "Top", 0.0),
            ("ios_md_mid", "Mid", 0.5),
            ("ios_md_end", "End", 1.0)
        ]
        for (jid, jlbl, frac) in jumps {
            let isNear = markdownLab.isLoaded && abs(markdownLab.scrollFraction - frac) < 0.06 && !markdownLab.isAutoScrubbing
            drawEraButton(ctx: ctx, id: jid, rect: CGRect(x: bx, y: row2Y, width: jumpW, height: row2H), label: jlbl, isActive: isNear, isHovered: pressedID == jid, fontSizePt: 10.5, radiusPt: Float(row2H * 0.5), modernStyle: isNear ? .primary : .glass, layer: .glassChrome, zOrder: 95)
            bx += jumpW + gap
        }

        let scrubBtnR = CGRect(x: viewport.width - padR - scrubW, y: row2Y, width: scrubW, height: row2H)
        drawEraButton(
            ctx: ctx,
            id: "ios_md_scrub",
            rect: scrubBtnR,
            label: markdownLab.isAutoScrubbing ? "Stop" : "Auto-Scrub",
            symbol: markdownLab.isAutoScrubbing ? "stop.fill" : "arrow.up.arrow.down",
            isActive: markdownLab.isAutoScrubbing,
            isHovered: pressedID == "ios_md_scrub",
            fontSizePt: 10.5,
            radiusPt: Float(row2H * 0.5),
            modernStyle: markdownLab.isAutoScrubbing ? .accent : .glass,
            layer: .glassChrome,
            zOrder: 95
        )

        let midAvail = scrubBtnR.minX - bx - 4
        if midAvail >= 48 && markdownLab.isLoaded {
            let pct = Int((markdownLab.scrollFraction * 100.0).rounded())
            let readStr = "\(markdownLab.blankFrameCount) blanks · \(pct)%"
            let shortRead = "\(pct)%"
            let rw = CGFloat(ctx.atlas.measureWidth(text: readStr, role: .monoMedium, sizePt: 10.0))
            let txt = rw <= midAvail ? readStr : shortRead
            let tw = Float(ctx.atlas.measureWidth(text: txt, role: .monoMedium, sizePt: 10.0))
            let cx = Float(bx + midAvail * 0.5) - tw * 0.5
            ctx.drawText(txt, xPt: cx, yPt: Float(row2Y + (row2H - 12) * 0.5), role: .monoMedium, sizePt: 10.0, color: ctx.palette.textSecondary, layer: .glassChrome)
        }

        let vpY = row2Y + row2H + (isCompactH ? 4 : 6)
        let vp = CGRect(x: 0, y: vpY, width: viewport.width, height: max(0, rect.maxY - vpY))
        markdownViewportRect = vp
        markdownLab.buildCompactMobileScene(
            ctx: ctx,
            viewport: vp,
            isLightMode: ctx.hostIsLightMode,
            theme: Self.markdownMobileTheme(eraProgress: effEra, isLightMode: ctx.hostIsLightMode),
            horizontalSafeInsetLeft: lastSafeArea.left,
            horizontalSafeInsetRight: lastSafeArea.right
        )
    }

    // MARK: - Tab 1C: iOS Swipe Actions Inbox

    private func buildSwipeTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padL: CGFloat = max(14, lastSafeArea.left + 8)
        let padR: CGFloat = max(14, lastSafeArea.right + 8)
        let colW = max(220, viewport.width - padL - padR)
        let isCompactH = rect.height < 230
        let row1Y = rect.minY + 2
        let row1H: CGFloat = isCompactH ? 26 : 28

        let segW: CGFloat = min(232, max(196, colW * 0.64))
        let segR = CGRect(x: padL, y: row1Y, width: segW, height: row1H)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_lists_sub_stream", "Stream"),
                ("ios_lists_sub_md", "100 MB"),
                ("ios_lists_sub_swipe", "Swipe"),
                ("ios_lists_sub_kanban", "Kanban")
            ],
            selectedIndex: 2,
            pressedID: pressedID
        )

        let dismissedCount = swipeRows.filter(\.isDismissed).count
        let resetLabel = dismissedCount > 0 ? "Reset (\(dismissedCount))" : "Reset"
        let resetW = max(78, ceil(CGFloat(ctx.atlas.measureWidth(text: resetLabel, role: .semibold, sizePt: 11.5))) + 38)
        drawEraButton(ctx: ctx, id: "ios_swipe_reset", rect: CGRect(x: viewport.width - padR - resetW, y: row1Y, width: resetW, height: row1H), label: resetLabel, symbol: "arrow.counterclockwise", isActive: dismissedCount > 0, isHovered: pressedID == "ios_swipe_reset", fontSizePt: 11.5, radiusPt: Float(row1H * 0.5), modernStyle: dismissedCount > 0 ? .accent : .glass, layer: .glassChrome, zOrder: 90)
        if !isCompactH {
            ctx.drawText("Swipe right to Pin · left to Snooze / Delete", xPt: Float(padL + 2), yPt: Float(row1Y + 34), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: colW - 4)
        }

        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let isModernChrome = (chrome == .liquidGlass2026)
        let is1984 = (chrome == .mac1984)
        let is2001 = (chrome == .aqua2001)
        let isIOS1 = (chrome == .iphoneOS1)
        let isIOS6 = (chrome == .ios6)
        let isIOS7 = (chrome == .ios7)

        let listTop = isCompactH ? (row1Y + row1H + 4) : (row1Y + 54)
        let listPadX: CGFloat = isIOS7 ? lastSafeArea.left : padL
        let listW: CGFloat = isIOS7 ? max(220, viewport.width - lastSafeArea.left - lastSafeArea.right) : colW
        let listClip = CGRect(x: listPadX, y: listTop, width: listW, height: max(0, rect.maxY - listTop))
        swipeListClip = listClip

        let baseH: CGFloat = 76
        let gap: CGFloat = isIOS7 ? 0 : 8
        var totalH: Float = 8
        for r in swipeRows {
            let hs = max(0, r.heightScale.position)
            if hs > 0.004 { totalH += Float((baseH + gap) * CGFloat(hs)) }
        }
        swipeScroll.updateExtents(content: totalH + 54, viewport: Float(listClip.height))

        let cardFill: SIMD4<Float>
        let cardBorder: SIMD4<Float>
        let cardRadius: Float
        let cardBorderW: Float
        let bypassCardEra: Bool
        if isModernChrome {
            cardFill = ctx.hostIsLightMode ? SIMD4<Float>(1, 1, 1, 0.96) : SIMD4<Float>(0.155, 0.158, 0.168, 0.98)
            cardBorder = ctx.hostIsLightMode ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.08)
            cardRadius = 14
            cardBorderW = 0.75
            bypassCardEra = false
        } else if is1984 {
            cardFill = SIMD4(1, 1, 1, 1)
            cardBorder = SIMD4(0, 0, 0, 1)
            cardRadius = 0
            cardBorderW = 1.25
            bypassCardEra = true
        } else if is2001 {
            cardFill = SIMD4(1, 1, 1, 0.98)
            cardBorder = SIMD4(0.68, 0.74, 0.82, 0.92)
            cardRadius = 8
            cardBorderW = 1.0
            bypassCardEra = true
        } else if isIOS1 {
            // Iconic 2007 iPhone OS 1 UITableViewStyleGrouped crisp white card (#FFFFFF, 10pt radius, #A9AFB5 1px border!)
            cardFill = SIMD4(1, 1, 1, 1)
            cardBorder = SIMD4(0.663, 0.686, 0.710, 1.0)
            cardRadius = 10
            cardBorderW = 1.0
            bypassCardEra = true
        } else if isIOS6 {
            cardFill = ctx.hostIsLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.145, 0.160, 0.192, 1.0)
            cardBorder = ctx.hostIsLightMode ? SIMD4(0.66, 0.70, 0.75, 1.0) : SIMD4(0.05, 0.06, 0.08, 0.95)
            cardRadius = 10
            cardBorderW = 1.0
            bypassCardEra = true
        } else if isIOS7 {
            // Authentic 2014 iOS 7 flat full-width grouped cells separated by 0.5pt hairlines!
            cardFill = ctx.hostIsLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.110, 0.110, 0.118, 1.0)
            cardBorder = .zero
            cardRadius = 0
            cardBorderW = 0
            bypassCardEra = true
        } else {
            cardFill = ctx.palette.surface
            cardBorder = ctx.palette.border
            cardRadius = 12
            cardBorderW = 0.75
            bypassCardEra = false
        }
        let cardIsLight = (cardFill.x * 0.2126 + cardFill.y * 0.7152 + cardFill.z * 0.0722) > 0.45
        let cardPrimaryInk: SIMD4<Float> = (cardIsLight == ctx.palette.isLight)
            ? ctx.palette.textPrimary
            : (cardIsLight ? SIMD4(0.06, 0.07, 0.10, 0.98) : SIMD4(0.96, 0.97, 0.99, 0.98))
        let cardSecondaryInk: SIMD4<Float> = (cardIsLight == ctx.palette.isLight)
            ? ctx.palette.textSecondary
            : (cardIsLight ? SIMD4(0.24, 0.27, 0.34, 0.96) : SIMD4(0.76, 0.79, 0.86, 0.95))
        let cardMutedInk: SIMD4<Float> = (cardIsLight == ctx.palette.isLight)
            ? (isModernChrome ? ctx.palette.textSecondary : ctx.palette.textMuted)
            : (cardIsLight ? SIMD4(0.28, 0.31, 0.38, 0.96) : SIMD4(0.70, 0.74, 0.82, 0.94))
        // Calibrated WCAG AA (>= 5.8:1 white icon/label contrast) swipe action tray fills!
        let blueAction = SIMD4<Float>(0.02, 0.34, 0.78, 1.0)
        let orangeAction = SIMD4<Float>(0.64, 0.30, 0.00, 1.0)
        let redAction = SIMD4<Float>(0.75, 0.11, 0.13, 1.0)

        var y = listTop + 2 - CGFloat(swipeScroll.offset)
        for i in 0..<swipeRows.count {
            let hs = max(0, min(1, swipeRows[i].heightScale.position))
            guard hs > 0.005 else { swipeRows[i].lastRectPt = .zero; continue }
            let h = baseH * CGFloat(hs)
            let slotRect = CGRect(x: listPadX, y: y, width: listW, height: h)
            swipeRows[i].lastRectPt = slotRect
            y += h + gap * CGFloat(hs)

            if slotRect.maxY < listClip.minY - 12 || slotRect.minY > listClip.maxY + 12 { continue }
            let rowClip = slotRect.intersection(listClip)
            guard !rowClip.isEmpty else { continue }

            let dx = CGFloat(swipeRows[i].offsetX.position)
            let morph = CGFloat(max(0, min(1, swipeRows[i].fullMorph.position)))
            let rowAlpha = Float(min(1.0, hs * 1.35))
            let isDismissed = swipeRows[i].isDismissed

            // Underlying trays (continuous morph + GPU-only drawScale)
            if dx > 0.5 {
                let dynGap = min(6.0, dx * 0.35)
                let revealW = max(0, min(colW, dx - dynGap))
                if revealW > 1.0 {
                    let pillRect = CGRect(x: slotRect.minX, y: slotRect.minY, width: revealW, height: h)
                    let cr = is1984 ? Float(0) : Float(min(14.0, min(revealW, h) * 0.5))
                    let alpha = rowAlpha * Float(min(1.0, revealW / 12.0))
                    ctx.addRect(pillRect, radiusPt: cr, fill: blueAction, opacity: alpha, continuous: isModernChrome, clipPt: rowClip, bypassStyleTransform: !is1984)
                    let sym = swipeRows[i].isPinned ? "pin.slash.fill" : "pin.fill"
                    let lbl = swipeRows[i].isPinned ? "Unpin" : "Pin"
                    let restX = pillRect.midX
                    let fullX = max(pillRect.midX, pillRect.maxX - 38)
                    let centerX = restX + (fullX - restX) * morph
                    let lblVis = Float(max(0, min(1, (revealW - 42) / 22)))
                    let symScale = Float(min(1, max(0.55, revealW / 40))) * Float(1 + morph * 0.16)
                    let clip = pillRect.intersection(rowClip)
                    ctx.drawSymbol(sym, centerXPt: Float(centerX), centerYPt: Float(pillRect.midY - CGFloat(lblVis) * 8), pointSize: 15, drawScale: symScale, role: .semibold, color: SIMD4(1, 1, 1, 0.98 * alpha), clipPt: clip)
                    if lblVis > 0.01 {
                        let tw = Float(ctx.atlas.measureWidth(text: lbl, role: .semibold, sizePt: 11))
                        ctx.drawText(lbl, xPt: Float(centerX) - tw * 0.5, yPt: Float(pillRect.midY + 6), role: .semibold, sizePt: 11, color: SIMD4(1, 1, 1, 0.96 * alpha * lblVis), clipPt: clip)
                    }
                    if !isDismissed {
                        ctx.registerHit(HitRegion(id: "ios_pin_\(i)", rectPt: pillRect, clipRectPt: rowClip, zOrder: 30, role: .button, label: lbl))
                    }
                }
            } else if dx < -0.5 {
                let dynGap = min(6.0, (-dx) * 0.35)
                let totalReveal = max(0, min(colW, -dx - dynGap))
                if totalReveal > 1.0 {
                    let alpha = rowAlpha * Float(min(1.0, totalReveal / 12.0))
                    if isDismissed && swipeRows[i].dismissKind == "Snoozed" {
                        let snRect = CGRect(x: slotRect.maxX - totalReveal, y: slotRect.minY, width: totalReveal, height: h)
                        ctx.addRect(snRect, radiusPt: is1984 ? 0 : Float(min(14.0, min(totalReveal, h) * 0.5)), fill: orangeAction, opacity: alpha, continuous: isModernChrome, clipPt: rowClip, bypassStyleTransform: !is1984)
                    } else {
                        let snoozeShare = max(0, 1 - morph)
                        let gapB = min(6.0, totalReveal * 0.18) * snoozeShare
                        let snW = max(0, (totalReveal - gapB) * 0.48 * snoozeShare)
                        let delW = max(0, totalReveal - snW - gapB)
                        if snW > 1.0 && snoozeShare > 0.01 {
                            let snRect = CGRect(x: slotRect.maxX - totalReveal, y: slotRect.minY, width: snW, height: h)
                            let snA = alpha * Float(snoozeShare)
                            let clip = snRect.intersection(rowClip)
                            ctx.addRect(snRect, radiusPt: is1984 ? 0 : Float(min(14.0, min(snW, h) * 0.5)), fill: orangeAction, opacity: snA, continuous: isModernChrome, clipPt: rowClip, bypassStyleTransform: !is1984)
                            let lblVis = Float(max(0, min(1, (snW - 42) / 22)))
                            ctx.drawSymbol("clock.fill", centerXPt: Float(snRect.midX), centerYPt: Float(snRect.midY - CGFloat(lblVis) * 8), pointSize: 15, drawScale: Float(min(1, max(0.55, snW / 40))), role: .semibold, color: SIMD4(1, 1, 1, 0.98 * snA), clipPt: clip)
                            if lblVis > 0.01 {
                                let tw = Float(ctx.atlas.measureWidth(text: "Snooze", role: .semibold, sizePt: 11))
                                ctx.drawText("Snooze", xPt: Float(snRect.midX) - tw * 0.5, yPt: Float(snRect.midY + 6), role: .semibold, sizePt: 11, color: SIMD4(1, 1, 1, 0.96 * snA * lblVis), clipPt: clip)
                            }
                            if !isDismissed {
                                ctx.registerHit(HitRegion(id: "ios_snooze_\(i)", rectPt: snRect, clipRectPt: rowClip, zOrder: 30, role: .button, label: "Snooze"))
                            }
                        }
                        if delW > 1.0 {
                            let delRect = CGRect(x: slotRect.maxX - delW, y: slotRect.minY, width: delW, height: h)
                            let clip = delRect.intersection(rowClip)
                            ctx.addRect(delRect, radiusPt: is1984 ? 0 : Float(min(14.0, min(delW, h) * 0.5)), fill: redAction, opacity: alpha, continuous: isModernChrome, clipPt: rowClip, bypassStyleTransform: !is1984)
                            let restX = delRect.midX
                            let fullX = min(delRect.midX, delRect.minX + 38)
                            let centerX = restX + (fullX - restX) * morph
                            let lblVis = Float(max(0, min(1, (delW - 42) / 22)))
                            let symScale = Float(min(1, max(0.55, delW / 40))) * Float(1 + morph * 0.16)
                            ctx.drawSymbol("trash.fill", centerXPt: Float(centerX), centerYPt: Float(delRect.midY - CGFloat(lblVis) * 8), pointSize: 15, drawScale: symScale, role: .semibold, color: SIMD4(1, 1, 1, 0.98 * alpha), clipPt: clip)
                            if lblVis > 0.01 {
                                let tw = Float(ctx.atlas.measureWidth(text: "Delete", role: .semibold, sizePt: 11))
                                ctx.drawText("Delete", xPt: Float(centerX) - tw * 0.5, yPt: Float(delRect.midY + 6), role: .semibold, sizePt: 11, color: SIMD4(1, 1, 1, 0.96 * alpha * lblVis), clipPt: clip)
                            }
                            if !isDismissed {
                                ctx.registerHit(HitRegion(id: "ios_delete_\(i)", rectPt: delRect, clipRectPt: rowClip, zOrder: 30, role: .button, label: "Delete"))
                            }
                        }
                    }
                }
            }

            // Sliding foreground card
            let fgRect = slotRect.offsetBy(dx: dx, dy: 0)
            let fgClip = fgRect.intersection(listClip)
            if !fgClip.isEmpty {
                if (isIOS1 || (isIOS6 && ctx.hostIsLightMode)) && rowAlpha > 0.1 {
                    // Authentic 1px white bottom emboss etch beneath grouped iPhone cards
                    ctx.addRect(fgRect.offsetBy(dx: 0, dy: 1.0), radiusPt: cardRadius, fill: SIMD4(1, 1, 1, 0.65), opacity: rowAlpha, clipPt: listClip, bypassStyleTransform: true)
                }
                ctx.addRect(fgRect, radiusPt: cardRadius, fill: cardFill, fillBottom: (isIOS6 && !ctx.hostIsLightMode) ? SIMD4(0.125, 0.138, 0.168, 1.0) : nil, border: cardBorder, borderWidthPt: cardBorderW, opacity: rowAlpha, continuous: isModernChrome, clipPt: listClip, bypassStyleTransform: bypassCardEra)
                if isIOS6 && !ctx.hostIsLightMode {
                    ctx.addRect(CGRect(x: fgRect.minX + 6, y: fgRect.minY + 1, width: max(1, fgRect.width - 12), height: 1.0), fill: SIMD4(1, 1, 1, 0.09), opacity: rowAlpha, clipPt: fgClip, bypassStyleTransform: true)
                }
                if isIOS7 {
                    let sepCol = ctx.hostIsLightMode ? SIMD4<Float>(0.784, 0.780, 0.800, 1.0) : SIMD4<Float>(0.220, 0.220, 0.228, 1.0)
                    if i == 0 {
                        ctx.addRect(CGRect(x: fgRect.minX, y: fgRect.minY, width: fgRect.width, height: 0.5), fill: sepCol, opacity: rowAlpha, clipPt: fgClip, bypassStyleTransform: true)
                    }
                    ctx.addRect(CGRect(x: fgRect.minX + 68, y: fgRect.maxY - 0.5, width: max(1, fgRect.width - 68), height: 0.5), fill: sepCol, opacity: rowAlpha, clipPt: fgClip, bypassStyleTransform: true)
                }
                if swipeRows[i].isUnread {
                    ctx.addRect(CGRect(x: fgRect.minX + 8, y: fgRect.midY - 3.5, width: 7, height: 7), radiusPt: 3.5, fill: ctx.palette.accent, opacity: rowAlpha, clipPt: fgClip, bypassStyleTransform: isIOS7 || isIOS1 || isIOS6)
                }
                let avRect = CGRect(x: fgRect.minX + 20, y: fgRect.midY - 19, width: 38, height: 38)
                if is1984 {
                    ctx.addRect(avRect, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.25, opacity: rowAlpha, clipPt: fgClip, bypassStyleTransform: true)
                    let iw = Float(ctx.atlas.measureWidth(text: swipeRows[i].initials, role: .bold, sizePt: 13))
                    ctx.drawText(swipeRows[i].initials, xPt: Float(avRect.midX) - iw * 0.5, yPt: Float(avRect.midY - 8), role: .bold, sizePt: 13, color: SIMD4(0, 0, 0, 1), opacity: rowAlpha, clipPt: fgClip)
                } else {
                    let av = swipeRows[i].avatarColor
                    let avBg = SIMD4<Float>(av.x, av.y, av.z, cardIsLight ? 0.15 : 0.26)
                    // Calibrated avatar initials ink (>= 6.5:1 on both light pastel badges & dark badges!)
                    let avInk = cardIsLight
                        ? SIMD4<Float>(av.x * 0.42, av.y * 0.42, av.z * 0.42, 1.0)
                        : SIMD4<Float>(av.x * 0.42 + 0.58, av.y * 0.42 + 0.58, av.z * 0.42 + 0.58, 1.0)
                    ctx.addRect(avRect, radiusPt: 19, fill: avBg, opacity: rowAlpha, clipPt: fgClip, bypassStyleTransform: true)
                    let iw = Float(ctx.atlas.measureWidth(text: swipeRows[i].initials, role: .semibold, sizePt: 13))
                    ctx.drawText(swipeRows[i].initials, xPt: Float(avRect.midX) - iw * 0.5, yPt: Float(avRect.midY - 8), role: .semibold, sizePt: 13, color: avInk, opacity: rowAlpha, clipPt: fgClip)
                }

                let textX = fgRect.minX + 68
                let textW = max(80, fgRect.maxX - textX - 14)
                let timeW = CGFloat(ctx.atlas.measureWidth(text: swipeRows[i].time, role: .regular, sizePt: 11))
                ctx.drawText(swipeRows[i].sender, xPt: Float(textX), yPt: Float(fgRect.minY + 11), role: .semibold, sizePt: 13.5, color: cardPrimaryInk, opacity: rowAlpha, maxWidthPt: max(50, textW - timeW - 24), clipPt: fgClip)
                if swipeRows[i].isPinned {
                    ctx.drawSymbol("pin.fill", centerXPt: Float(fgRect.maxX - timeW - 22), centerYPt: Float(fgRect.minY + 18), pointSize: 10.5, role: .semibold, color: ctx.palette.accent, opacity: rowAlpha, clipPt: fgClip)
                }
                ctx.drawText(swipeRows[i].time, xPt: Float(fgRect.maxX - timeW - 12), yPt: Float(fgRect.minY + 12), role: .regular, sizePt: 11, color: cardMutedInk, opacity: rowAlpha, clipPt: fgClip)
                ctx.drawText(swipeRows[i].subject, xPt: Float(textX), yPt: Float(fgRect.minY + 30), role: .medium, sizePt: 12.5, color: cardPrimaryInk, opacity: rowAlpha * 0.92, maxWidthPt: textW, clipPt: fgClip)
                ctx.drawText(swipeRows[i].preview, xPt: Float(textX), yPt: Float(fgRect.minY + 48), role: .regular, sizePt: 11.5, color: cardSecondaryInk, opacity: rowAlpha, maxWidthPt: textW, clipPt: fgClip)
                ctx.registerHit(HitRegion(id: swipeRows[i].id, rectPt: fgRect, clipRectPt: listClip, zOrder: 20, role: .row, label: "\(swipeRows[i].sender): \(swipeRows[i].subject)"))
            }
        }

        // Era-Authentic Floating Undo Toast
        if let toast = swipeToastText, swipeToastAlpha > 0.02 {
            let hasUndo = swipeToastDismissedIdx != nil
            let undoW: CGFloat = hasUndo ? 58 : 0
            let toastW = min(colW, CGFloat(ctx.atlas.measureWidth(text: toast, role: .medium, sizePt: 12)) + undoW + 34)
            let toastR = CGRect(x: viewport.width * 0.5 - toastW * 0.5, y: rect.maxY - 40, width: toastW, height: 34)
            swipeToastRect = toastR
            let toastTextCol: SIMD4<Float>
            if isIOS1 || isIOS6 {
                let cr: Float = isIOS6 ? 7 : 6
                let halfH = toastR.height * 0.5
                ctx.addSoftShadow(toastR, radiusPt: cr, sigmaPt: 10, offsetYPt: 4, color: SIMD4(0, 0, 0, 0.42 * swipeToastAlpha), layer: .glassChrome)
                ctx.addRect(toastR, radiusPt: cr, fill: SIMD4(0.11, 0.14, 0.19, 0.96), fillBottom: SIMD4(0.05, 0.07, 0.10, 0.98), border: SIMD4(1, 1, 1, 0.24), borderWidthPt: 0.85, opacity: swipeToastAlpha, layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(toastR, radiusPt: cr, fill: SIMD4(1, 1, 1, 0.16), fillBottom: SIMD4(1, 1, 1, 0.04), opacity: swipeToastAlpha, clipPt: CGRect(x: toastR.minX, y: toastR.minY, width: toastR.width, height: halfH), layer: .glassChrome, bypassStyleTransform: true)
                toastTextCol = SIMD4(1, 1, 1, 0.98)
            } else if isIOS7 {
                let bg = ctx.hostIsLightMode ? SIMD4<Float>(0.98, 0.98, 0.99, 0.96) : SIMD4<Float>(0.14, 0.14, 0.16, 0.96)
                let bd = ctx.hostIsLightMode ? SIMD4<Float>(0.76, 0.76, 0.79, 1.0) : SIMD4<Float>(0.26, 0.26, 0.29, 1.0)
                ctx.addRect(toastR, radiusPt: 8, fill: bg, border: bd, borderWidthPt: 0.75, opacity: swipeToastAlpha, layer: .glassChrome, bypassStyleTransform: true)
                toastTextCol = ctx.palette.textPrimary
            } else if is1984 {
                ctx.addSoftShadow(toastR, radiusPt: 0, sigmaPt: 1, offsetYPt: 3, color: SIMD4(0, 0, 0, 0.88 * swipeToastAlpha), layer: .glassChrome)
                ctx.addRect(toastR, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.5, opacity: swipeToastAlpha, layer: .glassChrome, bypassStyleTransform: true)
                toastTextCol = SIMD4(0, 0, 0, 1)
            } else {
                ctx.addSoftShadow(toastR, radiusPt: 17, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, (ctx.palette.isLight ? 0.14 : 0.38) * swipeToastAlpha), layer: .glassChrome)
                ctx.addLiquidGlass(toastR, radiusPt: 17, opacity: swipeToastAlpha, layer: .glassChrome)
                toastTextCol = ctx.palette.textPrimary
            }
            ctx.drawText(toast, xPt: Float(toastR.minX + 14), yPt: Float(toastR.midY - 7.5), role: .medium, sizePt: 12, color: toastTextCol, opacity: swipeToastAlpha, maxWidthPt: toastW - undoW - 24, layer: .glassChrome)
            if hasUndo {
                drawEraButton(ctx: ctx, id: "ios_swipe_undo", rect: CGRect(x: toastR.maxX - undoW - 5, y: toastR.minY + 4, width: undoW, height: 26), label: "Undo", isActive: true, isHovered: pressedID == "ios_swipe_undo", fontSizePt: 11, radiusPt: 13, modernStyle: .accent, layer: .glassChrome, zOrder: 110)
            }
        } else {
            swipeToastRect = .zero
        }
    }

    // MARK: - Tab 2A: 36,500-Event Continuous Metal Calendar (2D Pan + Pinch Zoom 1D <-> 7D)

    private func buildCalendarTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padX: CGFloat = 14
        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let is1984 = (chrome == .mac1984)
        let pillIsLight = ctx.palette.isLight

        // Row 1: [ Cal 36.5k | Gallery ] submode switcher + Today + 1D / 3D / 7D presets (narrow-width safe down to 320pt!)
        let row1Y = rect.minY + 2
        let usableW = max(240, viewport.width - padX * 2)
        let isUltraNarrow = viewport.width < 360
        let presetW: CGFloat = isUltraNarrow ? 30 : 36
        let presetGap: CGFloat = 4
        let presetsTotalW = presetW * 3 + presetGap * 2
        let todayW: CGFloat = isUltraNarrow ? 44 : 52
        let rightControlsW = presetsTotalW + 6 + todayW
        let segW: CGFloat = max(138, min(194, usableW - rightControlsW - 6))
        let segR = CGRect(x: padX, y: row1Y, width: segW, height: 30)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_grid_sub_calendar", "Cal"),
                ("ios_grid_sub_gallery", "Grid"),
                ("ios_grid_sub_charts", "Charts")
            ],
            selectedIndex: 0,
            pressedID: pressedID
        )

        var rx = viewport.width - padX
        let presets: [(String, String, Float)] = [
            ("lab13_preset_7d", "7D", 7.0),
            ("lab13_preset_3d", "3D", 3.0),
            ("lab13_preset_1d", "1D", 1.0)
        ]
        for (pid, lbl, daysVal) in presets {
            let pr = CGRect(x: rx - presetW, y: row1Y, width: presetW, height: 30)
            let isSel = abs(calendarLab.targetVisibleDays - daysVal) < 0.45
            drawEraButton(ctx: ctx, id: pid, rect: pr, label: lbl, isActive: isSel, isHovered: pressedID == pid, fontSizePt: 10.5, radiusPt: 15, modernStyle: isSel ? .primary : .glass, layer: .glassChrome, zOrder: 95)
            rx = pr.minX - presetGap
        }
        let todayX = max(segR.maxX + 6, rx - todayW - 2)
        let finalTodayW = max(0, rx - 2 - todayX)
        if finalTodayW >= 38 {
            let todayR = CGRect(x: todayX, y: row1Y, width: finalTodayW, height: 30)
            drawEraButton(ctx: ctx, id: "lab13_today", rect: todayR, label: "Today", isActive: false, isHovered: pressedID == "lab13_today", fontSizePt: 10.5, radiusPt: 15, modernStyle: .glass, layer: .glassChrome, zOrder: 95)
        }

        // Row 2: Horizontally scrollable 12-Calendar filter strip (smooth animated reflow on tap!)
        let stripR = CGRect(x: padX, y: row1Y + 36, width: max(120, viewport.width - padX * 2), height: 28)
        calFilterStripRect = stripR
        let enabledCount = calendarLab.enabledCalendarsMask.nonzeroBitCount
        let allLbl = enabledCount == 12 ? "12 Cal" : "\(enabledCount)/12"
        let allW = ceil(CGFloat(ctx.atlas.measureWidth(text: allLbl, role: .semibold, sizePt: 10.5))) + 18

        // Measure total scrollable width first so ScrollAxisState extents stay exact
        var totalStripW: CGFloat = allW + 6
        var pillWidths: [CGFloat] = []
        pillWidths.reserveCapacity(Calendar36kLab.calendars.count)
        for cal in Calendar36kLab.calendars {
            let tw = ceil(CGFloat(ctx.atlas.measureWidth(text: cal.name, role: .medium, sizePt: 10.5)))
            let pw = tw + 24
            pillWidths.append(pw)
            totalStripW += pw + 5
        }
        calFilterScroll.updateExtents(content: Float(totalStripW + 4), viewport: Float(stripR.width))

        var fx = stripR.minX - CGFloat(calFilterScroll.offset)
        let allR = CGRect(x: fx, y: stripR.minY + 1, width: allW, height: 26)
        if allR.maxX >= stripR.minX && allR.minX <= stripR.maxX {
            drawEraButton(ctx: ctx, id: "lab13_cal_all", rect: allR, label: allLbl, isActive: enabledCount < 12, isHovered: pressedID == "lab13_cal_all", fontSizePt: 10.0, radiusPt: 13, modernStyle: enabledCount < 12 ? .accent : .glass, clipPt: stripR, layer: .glassChrome, zOrder: 94)
        }
        fx = allR.maxX + 6

        for (idx, cal) in Calendar36kLab.calendars.enumerated() {
            let pw = pillWidths[idx]
            let pr = CGRect(x: fx, y: stripR.minY + 1, width: pw, height: 26)
            fx = pr.maxX + 5
            if pr.maxX < stripR.minX || pr.minX > stripR.maxX { continue }

            let isOn = ((calendarLab.enabledCalendarsMask >> UInt16(cal.index)) & 1) != 0
            let vis = calendarLab.calendarAlpha(at: cal.index)
            let pillID = "lab13_cal_\(cal.index)"

            if is1984 {
                let fill = isOn ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(1, 1, 1, 1)
                let ink = isOn ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0, 0, 0, 1)
                ctx.addRect(pr, radiusPt: 0, fill: fill, border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.0, clipPt: stripR, layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: pr.minX + 6, y: pr.midY - 3, width: 6, height: 6), radiusPt: 0, fill: ink, clipPt: stripR, layer: .glassChrome, bypassStyleTransform: true)
                ctx.drawText(cal.name, xPt: Float(pr.minX + 16), yPt: Float(pr.midY - 6.0), role: isOn ? .bold : .regular, sizePt: 10.5, color: ink, clipPt: pr.intersection(stripR), layer: .glassChrome)
            } else {
                let col = pillIsLight ? cal.colorLight : cal.colorDark
                let onFill = pillIsLight
                    ? SIMD4<Float>(col.x * 0.18 + 0.82, col.y * 0.18 + 0.82, col.z * 0.18 + 0.82, 0.96)
                    : SIMD4<Float>(col.x * 0.24 + 0.08, col.y * 0.24 + 0.08, col.z * 0.24 + 0.10, 0.94)
                let offFill = pillIsLight ? SIMD4<Float>(0.96, 0.965, 0.975, 0.88) : SIMD4<Float>(0.13, 0.135, 0.155, 0.88)
                let fill = offFill + (onFill - offFill) * vis
                let onBord = SIMD4<Float>(col.x, col.y, col.z, 0.55)
                let offBord = pillIsLight ? SIMD4<Float>(0, 0, 0, 0.14) : SIMD4<Float>(1, 1, 1, 0.14)
                let bord = offBord + (onBord - offBord) * vis
                let txtCol: SIMD4<Float> = isOn
                    ? (pillIsLight ? SIMD4(0.06, 0.07, 0.10, 0.98) : SIMD4(0.96, 0.97, 0.99, 0.98))
                    : (pillIsLight ? SIMD4(0.32, 0.35, 0.42, 0.92) : SIMD4(0.64, 0.68, 0.76, 0.92))
                ctx.addRect(pr, radiusPt: 12, fill: fill, border: bord, borderWidthPt: 0.75, clipPt: stripR, layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: pr.minX + 7, y: pr.midY - 3.5, width: 7, height: 7), radiusPt: 3.5, fill: SIMD4(col.x, col.y, col.z, 0.30 + 0.70 * vis), clipPt: stripR, layer: .glassChrome, bypassStyleTransform: true)
                ctx.drawText(cal.name, xPt: Float(pr.minX + 18), yPt: Float(pr.midY - 6.0), role: .medium, sizePt: 10.5, color: txtCol, clipPt: pr.intersection(stripR), layer: .glassChrome)
            }
            ctx.registerHit(HitRegion(id: pillID, rectPt: pr, clipRectPt: stripR, zOrder: 94, role: .toggle, label: "\(cal.name) Calendar", value: isOn ? "on" : "off", groupID: "lab13_calendars", isSelected: isOn))
        }

        // Continuous 36,500-Event Metal Calendar Card (strictly bounded above eraBarRect in portrait & landscape!)
        let cardY = stripR.maxY + 6
        let cardR = CGRect(x: padX, y: cardY, width: max(200, viewport.width - padX * 2), height: max(40, rect.maxY - cardY))
        calendarLab.buildMobileScene(ctx: ctx, gridCardRect: cardR, theme: Self.calendarMobileTheme(eraProgress: effEra, isLightMode: ctx.hostIsLightMode), pressedID: pressedID) { [weak self] c, bid, brect, blbl, bsym, bact, bhov, bfs, brad, bclip, blayer, bz in
            self?.drawEraButton(ctx: c, id: bid, rect: brect, label: blbl, symbol: bsym, isActive: bact, isHovered: bhov, fontSizePt: bfs, radiusPt: brad, modernStyle: bact ? .accent : .glass, clipPt: bclip, layer: blayer, zOrder: bz)
        }
    }

    // MARK: - Showcase Era Mobile Themes (Maps 6 iOS Eras onto Pure Generic Recipe Themes)

    private static func streamMobileTheme(eraProgress: Float, isLightMode: Bool) -> StreamingTranscriptLab.MobileTheme {
        let p = eraProgress >= 4.999 ? 5.0 : eraProgress
        if p < 0.5 {
            return .init(cardIsLight: true, isMonochrome: true, useContinuousCorners: false, hardShadow: true, cardFill: SIMD4(1, 1, 1, 1), cardBorder: SIMD4(0, 0, 0, 1), cardRadius: 0, cardBorderW: 1.25)
        } else if p < 1.5 {
            return .init(cardIsLight: true, useContinuousCorners: false, cardFill: SIMD4(1, 1, 1, 0.98), cardBorder: SIMD4(0.66, 0.73, 0.82, 0.94), cardRadius: 8, cardBorderW: 1.0)
        } else if p < 2.5 {
            return .init(cardIsLight: true, useContinuousCorners: false, whiteBevelShadow: true, cardFill: SIMD4(1, 1, 1, 1), cardBorder: SIMD4(0.663, 0.686, 0.710, 1.0), cardRadius: 10, cardBorderW: 1.0)
        } else if p < 3.5 {
            return .init(cardIsLight: isLightMode, useContinuousCorners: false, whiteBevelShadow: isLightMode, cardFill: isLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.145, 0.160, 0.192, 1.0), cardBorder: isLightMode ? SIMD4(0.66, 0.70, 0.75, 1.0) : SIMD4(0.05, 0.06, 0.08, 0.96), cardRadius: 10, cardBorderW: 1.0)
        } else if p < 4.5 {
            return .init(cardIsLight: isLightMode, useContinuousCorners: false, cardFill: isLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.110, 0.110, 0.118, 1.0), cardBorder: isLightMode ? SIMD4(0.784, 0.780, 0.800, 1.0) : SIMD4(0.220, 0.220, 0.228, 1.0), cardRadius: 9, cardBorderW: 0.5)
        }
        return .modern(isLightMode: isLightMode)
    }

    private static func markdownMobileTheme(eraProgress: Float, isLightMode: Bool) -> MobileMarkdown100MBLab.MobileTheme {
        if eraProgress < 0.5 {
            return .init(cardIsLight: true, isMonochrome: true, useContinuousCorners: false, softShadow: false, paperFill: SIMD4(1, 1, 1, 1), paperBorder: SIMD4(0, 0, 0, 1), paperRadius: 0, paperBorderW: 1.25)
        } else if eraProgress < 1.5 {
            return .init(cardIsLight: true, useContinuousCorners: false, softShadow: false, paperFill: SIMD4(1, 1, 1, 1), paperBorder: SIMD4(0.66, 0.73, 0.82, 0.95), paperRadius: 8, paperBorderW: 1.0)
        } else if eraProgress < 2.5 {
            return .init(cardIsLight: true, useContinuousCorners: false, softShadow: false, paperFill: SIMD4(1, 1, 1, 1), paperBorder: SIMD4(0.663, 0.686, 0.710, 1.0), paperRadius: 10, paperBorderW: 1.0)
        } else if eraProgress < 3.5 {
            return .init(cardIsLight: isLightMode, useContinuousCorners: false, softShadow: false, paperFill: isLightMode ? SIMD4(0.996, 0.992, 0.980, 1) : SIMD4(0.13, 0.145, 0.175, 1), paperBorder: isLightMode ? SIMD4(0.66, 0.70, 0.75, 1) : SIMD4(0.04, 0.05, 0.07, 0.95), paperRadius: 10, paperBorderW: 1.0)
        } else if eraProgress < 4.5 {
            return .init(cardIsLight: isLightMode, useContinuousCorners: false, softShadow: false, edgeToEdge: true, paperFill: isLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.105, 0.105, 0.114, 1), paperBorder: isLightMode ? SIMD4(0.784, 0.780, 0.800, 1) : SIMD4(0.220, 0.220, 0.228, 1), paperRadius: 0, paperBorderW: 0.5)
        }
        return .modern(isLightMode: isLightMode)
    }

    private static func calendarMobileTheme(eraProgress: Float, isLightMode: Bool) -> Calendar36kLab.MobileTheme {
        let p = eraProgress >= 4.999 ? 5.0 : eraProgress
        if p < 0.5 {
            return .init(cardIsLight: true, isMonochrome: true, useContinuousCorners: false, useGlassInspector: false, hardShadow: true, softShadow: false, cardBg: SIMD4(1, 1, 1, 1), headerBg: SIMD4(1, 1, 1, 1), headerBotBg: nil, cardBorder: SIMD4(0, 0, 0, 1), cardRadius: 0, cardBorderW: 1.5)
        } else if p < 1.5 {
            return .init(cardIsLight: true, useContinuousCorners: false, useGlassInspector: false, softShadow: true, cardBg: SIMD4(0.992, 0.994, 0.998, 1), headerBg: SIMD4(0.945, 0.958, 0.980, 1), headerBotBg: SIMD4(0.885, 0.905, 0.940, 1), cardBorder: SIMD4(0.64, 0.71, 0.80, 0.96), cardRadius: 8, cardBorderW: 1.0)
        } else if p < 2.5 {
            return .init(cardIsLight: true, useContinuousCorners: false, useGlassInspector: false, whiteBevelShadow: true, softShadow: false, cardBg: SIMD4(1, 1, 1, 1), headerBg: SIMD4(0.940, 0.952, 0.970, 1), headerBotBg: SIMD4(0.870, 0.888, 0.916, 1), cardBorder: SIMD4(0.663, 0.686, 0.710, 1.0), cardRadius: 10, cardBorderW: 1.0)
        } else if p < 3.5 {
            return .init(cardIsLight: isLightMode, useContinuousCorners: false, useGlassInspector: false, whiteBevelShadow: isLightMode, softShadow: false, cardBg: isLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.118, 0.130, 0.158, 1.0), headerBg: isLightMode ? SIMD4(0.945, 0.955, 0.972, 1) : SIMD4(0.165, 0.180, 0.214, 1.0), headerBotBg: isLightMode ? SIMD4(0.880, 0.896, 0.922, 1) : SIMD4(0.125, 0.138, 0.168, 1.0), cardBorder: isLightMode ? SIMD4(0.66, 0.70, 0.75, 1.0) : SIMD4(0.04, 0.05, 0.07, 0.96), cardRadius: 10, cardBorderW: 1.0)
        } else if p < 4.5 {
            return .init(cardIsLight: isLightMode, useContinuousCorners: false, useGlassInspector: false, softShadow: false, cardBg: isLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.105, 0.105, 0.114, 1.0), headerBg: isLightMode ? SIMD4(0.972, 0.972, 0.978, 1) : SIMD4(0.135, 0.135, 0.146, 1.0), headerBotBg: nil, cardBorder: isLightMode ? SIMD4(0.784, 0.780, 0.800, 1.0) : SIMD4(0.220, 0.220, 0.228, 1.0), cardRadius: 9, cardBorderW: 0.5)
        }
        return .modern(isLightMode: isLightMode)
    }

    // MARK: - Tab 2B: 2,000-Item Masonry Photo Gallery

    private func ensureGridLayout(width: CGFloat) {
        let wKey = Int(width.rounded())
        guard gridLayoutKey.cols != gridColumns || gridLayoutKey.width != wKey || gridSlotRects.count != gridItems.count else { return }
        gridLayoutKey = (gridColumns, wKey)
        let padX: CGFloat = 14
        let gap: CGFloat = 10
        let cols = max(2, gridColumns)
        let cardW = floor((width - padX * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols))
        var colY = [CGFloat](repeating: 8, count: cols)
        var rects: [CGRect] = []
        rects.reserveCapacity(gridItems.count)
        for item in gridItems {
            var bestCol = 0
            for c in 1..<cols where colY[c] < colY[bestCol] { bestCol = c }
            let h = max(72, min(280, round(cardW / CGFloat(item.aspect))))
            let x = padX + CGFloat(bestCol) * (cardW + gap)
            let y = colY[bestCol]
            rects.append(CGRect(x: x, y: y, width: cardW, height: h))
            colY[bestCol] = y + h + gap
        }
        gridSlotRects = rects
        gridTotalH = Float((colY.max() ?? 400) + 60)
    }

    private func buildGridTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, topSafe: CGFloat, pressedID: String?) {
        guard let comp = canvasView?.compositor else { return }
        ensureGridLayout(width: viewport.width)
        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let isEdgeIOS = (chrome == .iphoneOS1 || chrome == .ios6 || chrome == .ios7)
        let is1984 = (chrome == .mac1984)
        let headerH: CGFloat = 36
        let gridOriginY = rect.minY + headerH
        let clip = CGRect(x: 0, y: gridOriginY, width: viewport.width, height: max(120, rect.height - headerH + (isEdgeIOS ? 4 : 70)))
        gridClip = clip
        gridScroll.updateExtents(content: gridTotalH, viewport: Float(max(120, rect.height - headerH)))
        if let pending = pendingDemoGridScroll {
            pendingDemoGridScroll = nil
            gridScroll.snapTo(pending)
        }

        // Top submode switcher + column selector pills (strictly above gridClip so scrolled cards NEVER overlap!)
        let segW: CGFloat = viewport.width < 385 ? 184 : 196
        drawEraSegmentedControl(
            ctx: ctx,
            rect: CGRect(x: 14, y: rect.minY + 2, width: segW, height: 28),
            segments: [
                ("ios_grid_sub_calendar", "Cal"),
                ("ios_grid_sub_gallery", "Grid"),
                ("ios_grid_sub_charts", "Charts")
            ],
            selectedIndex: 1,
            pressedID: pressedID
        )
        let colOptions = [2, 3, 4]
        var cx = viewport.width - 14 - CGFloat(colOptions.count * 36 - 4)
        for c in colOptions {
            let id = "ios_grid_cols_\(c)"
            drawEraButton(ctx: ctx, id: id, rect: CGRect(x: cx, y: rect.minY + 2, width: 32, height: 28), label: "\(c)", isActive: gridColumns == c, isHovered: pressedID == id, fontSizePt: 11.5, radiusPt: 14, modernStyle: gridColumns == c ? .primary : .glass, layer: .glassChrome, zOrder: 100)
            cx += 36
        }

        let scrollY = CGFloat(gridScroll.offset)
        let visMinY = -260.0 + scrollY
        let visMaxY = clip.height + 160.0 + scrollY
        gridVisibleRects.removeAll(keepingCapacity: true)
        for i in 0..<gridSlotRects.count {
            let slot = gridSlotRects[i]
            if slot.maxY < visMinY || slot.minY > visMaxY { continue }
            let screenR = CGRect(x: slot.minX, y: gridOriginY + slot.minY - scrollY, width: slot.width, height: slot.height)
            gridVisibleRects[i] = screenR
            let item = gridItems[i]
            let tex = IOSPhotoCache.shared.texture(named: item.photoFile, compositor: comp)
            ctx.addCard(screenR, radiusPt: gridColumns >= 4 ? 10 : 14, border: SIMD4(1, 1, 1, 0.14), borderWidthPt: 0.5, shadowStrength: 0.35, rgbaTexture: tex, clipPt: clip, layer: .cards)
            if gridColumns <= 2 && screenR.height >= 110 {
                let capR = CGRect(x: screenR.minX, y: screenR.maxY - 30, width: screenR.width, height: 30)
                ctx.addRect(capR, radiusPt: 0, fill: is1984 ? SIMD4(0, 0, 0, 1) : SIMD4(0, 0, 0, 0.48), clipPt: screenR.intersection(clip), layer: .cardOverlays, bypassStyleTransform: true)
                ctx.drawText(item.title, xPt: Float(screenR.minX + 10), yPt: Float(screenR.maxY - 22), role: .semibold, sizePt: 11, color: SIMD4(1, 1, 1, 0.98), maxWidthPt: screenR.width - 20, clipPt: screenR.intersection(clip), layer: .cardOverlays)
            }
            ctx.registerHit(HitRegion(id: "ios_grid_card_\(i)", rectPt: screenR, clipRectPt: clip, zOrder: 15, role: .button, label: item.title))
        }

        // Scroll-edge top blur pocket under the floating 2026 header pill only
        if effEra >= 4.5 {
            ctx.setScrollEdgePocket(barHeightPt: Float(topSafe + 48), pocketExtentPt: 30, intensity: min(1.0, Float(max(0, scrollY) / 36.0)))
        }

        // Interruptible Hero Lightbox (bypassEraMorph on dark scrim so 1984 NEVER renders white-on-white caption!)
        if let hi = gridHeroIndex, hi < gridItems.count, gridHeroSpring.position > 0.01 {
            let t = CGFloat(max(0, min(1, gridHeroSpring.position)))
            ctx.addRect(CGRect(origin: .zero, size: viewport), fill: SIMD4(0, 0, 0, Float((is1984 ? 0.88 : 0.74) * t)), layer: .overlay, bypassStyleTransform: true)
            let targetW = viewport.width - 32
            let targetH = min(viewport.height * 0.55, targetW / CGFloat(gridItems[hi].aspect))
            let targetR = CGRect(x: 16, y: viewport.height * 0.5 - targetH * 0.5 - 12, width: targetW, height: targetH)
            let curR = CGRect(
                x: gridHeroOrigin.minX + (targetR.minX - gridHeroOrigin.minX) * t,
                y: gridHeroOrigin.minY + (targetR.minY - gridHeroOrigin.minY) * t,
                width: gridHeroOrigin.width + (targetR.width - gridHeroOrigin.width) * t,
                height: gridHeroOrigin.height + (targetR.height - gridHeroOrigin.height) * t
            )
            let tex = IOSPhotoCache.shared.texture(named: gridItems[hi].photoFile, compositor: comp)
            ctx.addCard(curR, radiusPt: 20, border: SIMD4(1, 1, 1, 0.24), borderWidthPt: 0.75, shadowStrength: 0.85, rgbaTexture: tex, layer: .overlay)
            if t > 0.5 {
                let lbl = "\(gridItems[hi].title) · \(gridItems[hi].location) (tap to dismiss)"
                let tw = Float(ctx.atlas.measureWidth(text: lbl, role: .medium, sizePt: 12.5))
                ctx.drawText(lbl, xPt: Float(viewport.width * 0.5) - tw * 0.5, yPt: Float(targetR.maxY + 16), role: .medium, sizePt: 12.5, color: SIMD4(1, 1, 1, Float((t - 0.5) * 2.0)), layer: .overlay)
            }
            ctx.registerHit(HitRegion(id: "ios_hero_dismiss", rectPt: CGRect(origin: .zero, size: viewport), zOrder: 200, role: .button, label: "Close Photo"))
        }
    }

    private func buildChartsTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padL: CGFloat = max(12, lastSafeArea.left + 8)
        let padR: CGFloat = max(12, lastSafeArea.right + 8)
        let row1Y = rect.minY + 2
        let row1H: CGFloat = 28
        let segW: CGFloat = min(210, max(168, viewport.width - padL - padR))
        drawEraSegmentedControl(
            ctx: ctx,
            rect: CGRect(x: padL, y: row1Y, width: segW, height: row1H),
            segments: [
                ("ios_grid_sub_calendar", "Cal"),
                ("ios_grid_sub_gallery", "Grid"),
                ("ios_grid_sub_charts", "Charts")
            ],
            selectedIndex: 2,
            pressedID: pressedID
        )
        let stageTop = row1Y + row1H + 6
        let stageR = CGRect(x: padL, y: stageTop, width: max(120, viewport.width - padL - padR), height: max(120, rect.maxY - stageTop - 2))
        iosTradingChart.draw(into: ctx, boundsPt: stageR, hoveredID: pressedID, pointerPt: iosChartPointerPt)
    }

    // MARK: - Tab 3: iOS Liquid Glass + 144-Shard Rigid-Body Shatter

    private func buildGlassTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padL: CGFloat = max(14, lastSafeArea.left + 8)
        let padR: CGFloat = max(14, lastSafeArea.right + 8)
        let isCompactH = rect.height < 230
        let row1Y = rect.minY + 2
        let row1H: CGFloat = isCompactH ? 26 : 28
        let segW: CGFloat = min(312, max(246, viewport.width - padL - padR))
        let segR = CGRect(x: padL, y: row1Y, width: segW, height: row1H)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_glass_sub_liquid", "Liquid"),
                ("ios_glass_sub_materials", "Mat"),
                ("ios_glass_sub_shatter", "Shatter"),
                ("ios_glass_sub_vector", "Vec"),
                ("ios_glass_sub_canvas", "Draw"),
                ("ios_glass_sub_stamps", "Stamp")
            ],
            selectedIndex: glassSubmode.rawValue,
            pressedID: pressedID
        )

        let stageTop = row1Y + row1H + (isCompactH ? 4 : 6)
        let stageH = max(0, rect.maxY - stageTop - 2)
        let stageR = CGRect(x: padL, y: stageTop, width: max(80, viewport.width - padL - padR), height: stageH)
        guard stageH >= 32 else { return }

        switch glassSubmode {
        case .liquid:
            let effEra = displayEraProgress
            let is1984 = Self.chromeEra(for: effEra) == .mac1984
            let badge = "smin SDF · 120 Hz"
            let bw = ceil(CGFloat(ctx.atlas.measureWidth(text: badge, role: .monoMedium, sizePt: 10.0))) + 18
            let availW = viewport.width - padR - segR.maxX - 8
            if bw <= availW {
                let br = CGRect(x: viewport.width - padR - bw, y: row1Y + (row1H - 24) * 0.5, width: bw, height: 24)
                let bFill = is1984 ? SIMD4<Float>(1, 1, 1, 1) : (ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 0.90) : SIMD4<Float>(0.11, 0.12, 0.15, 0.90))
                let bBord = is1984 ? SIMD4<Float>(0, 0, 0, 1) : (ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.12) : SIMD4<Float>(1, 1, 1, 0.14))
                let bInk = is1984 ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.textSecondary
                ctx.addRect(br, radiusPt: is1984 ? 0 : 12, fill: bFill, border: bBord, borderWidthPt: is1984 ? 1.25 : 0.75, layer: .glassChrome, bypassStyleTransform: true)
                ctx.drawText(badge, xPt: Float(br.minX + 9), yPt: Float(br.midY - 5.5), role: .monoMedium, sizePt: 10.0, color: bInk, layer: .glassChrome)
            }
            buildLiquidGlassSubmode(ctx: ctx, fullStage: stageR, pressedID: pressedID)

        case .shatter:
            let actW: CGFloat = 92
            let photoW: CGFloat = 76
            let actR = CGRect(x: viewport.width - padR - actW, y: row1Y, width: actW, height: row1H)
            let photoR = CGRect(x: actR.minX - photoW - 6, y: row1Y, width: photoW, height: row1H)
            if photoR.minX >= segR.maxX + 6 {
                drawEraButton(ctx: ctx, id: "ios_glass_photo", rect: photoR, label: "Photo", symbol: "photo.fill", isActive: false, isHovered: pressedID == "ios_glass_photo", fontSizePt: 10.5, radiusPt: Float(row1H * 0.5), modernStyle: .glass, layer: .glassChrome, zOrder: 95)
            }
            drawEraButton(
                ctx: ctx,
                id: "ios_shatter_toggle",
                rect: actR,
                label: shatterState == .exploded ? "Reform" : "Shatter",
                symbol: shatterState == .exploded ? "arrow.triangle.merge" : "sparkles",
                isActive: true,
                isHovered: pressedID == "ios_shatter_toggle",
                fontSizePt: 10.5,
                radiusPt: Float(row1H * 0.5),
                modernStyle: .accent,
                layer: .glassChrome,
                zOrder: 95
            )
            buildShatterSubmode(ctx: ctx, stage: stageR)

        case .vector:
            let morphW: CGFloat = 86
            let morphR = CGRect(x: viewport.width - padR - morphW, y: row1Y, width: morphW, height: row1H)
            if morphR.minX >= segR.maxX + 6 {
                drawEraButton(
                    ctx: ctx,
                    id: "ios_vector_morph_toggle",
                    rect: morphR,
                    label: iosVectorMorphExpanded ? "Compact" : "Morph",
                    symbol: "rectangle.expand.vertical",
                    isActive: iosVectorMorphExpanded,
                    isHovered: pressedID == "ios_vector_morph_toggle",
                    fontSizePt: 10.5,
                    radiusPt: Float(row1H * 0.5),
                    modernStyle: iosVectorMorphExpanded ? .accent : .glass,
                    layer: .glassChrome,
                    zOrder: 95
                )
            }
            buildVectorMorphSubmode(ctx: ctx, stage: stageR)
        case .canvas:
            iosCanvas.showMinimap = viewport.width >= 760
            iosCanvas.draw(into: ctx, boundsPt: stageR, hoveredID: pressedID)
        case .materials:
            iosMaterials.draw(into: ctx, boundsPt: stageR, hoveredID: pressedID, focusedID: canvasView?.focusedElementID)
        case .stamps:
            iosStamps.draw(into: ctx, boundsPt: stageR, hoveredID: pressedID, focusedID: canvasView?.focusedElementID)
        }
    }

    private func buildKanbanTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padL: CGFloat = max(12, lastSafeArea.left + 8)
        let padR: CGFloat = max(12, lastSafeArea.right + 8)
        let row1Y = rect.minY + 2
        let row1H: CGFloat = 28
        let usableW = max(180, viewport.width - padL - padR)
        let segW: CGFloat = min(232, max(196, usableW * 0.64))
        let segR = CGRect(x: padL, y: row1Y, width: segW, height: row1H)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_lists_sub_stream", "Stream"),
                ("ios_lists_sub_md", "100 MB"),
                ("ios_lists_sub_swipe", "Swipe"),
                ("ios_lists_sub_kanban", "Kanban")
            ],
            selectedIndex: 3,
            pressedID: pressedID
        )
        let undoW: CGFloat = 62
        let undoR = CGRect(x: viewport.width - padR - undoW, y: row1Y, width: undoW, height: row1H)
        if undoR.minX >= segR.maxX + 6 {
            drawEraButton(ctx: ctx, id: "ios_kanban_undo", rect: undoR, label: "Undo", symbol: "arrow.uturn.backward", isActive: iosKanban.history.canUndo, isHovered: pressedID == "ios_kanban_undo", fontSizePt: 10.5, radiusPt: 14, modernStyle: iosKanban.history.canUndo ? .accent : .glass, layer: .glassChrome, zOrder: 95)
        }
        let stageTop = row1Y + row1H + 6
        let stageR = CGRect(x: padL, y: stageTop, width: usableW, height: max(120, rect.maxY - stageTop - 2))
        iosKanbanStageRect = stageR
        iosKanban.draw(into: ctx, boundsPt: stageR, hoveredID: pressedID)
    }

    private func buildSkinsTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padL: CGFloat = max(14, lastSafeArea.left + 8)
        let padR: CGFloat = max(14, lastSafeArea.right + 8)
        let stageR = CGRect(
            x: padL,
            y: rect.minY + 2,
            width: max(80, viewport.width - padL - padR),
            height: max(80, rect.height - 4)
        )
        iosBehaviorsStageRect = stageR
        iosBehaviors.draw(into: ctx, boundsPt: stageR, hoveredID: pressedID, focusedID: canvasView?.focusedElementID)
    }

    private func buildVectorMorphSubmode(ctx: RenderContext, stage: CGRect) {
        guard let comp = canvasView?.compositor else { return }
        let isWide = stage.width >= 560
        let gap: CGFloat = 10
        let vecRect: CGRect
        let glassRect: CGRect
        if isWide {
            let halfW = (stage.width - gap) * 0.5
            vecRect = CGRect(x: stage.minX, y: stage.minY, width: halfW, height: stage.height)
            glassRect = CGRect(x: vecRect.maxX + gap, y: stage.minY, width: halfW, height: stage.height)
        } else {
            let availH = max(20, stage.height - gap)
            let topH = max(availH * 0.48, min(availH * 0.56, stage.height * 0.54))
            vecRect = CGRect(x: stage.minX, y: stage.minY, width: stage.width, height: topH)
            glassRect = CGRect(x: stage.minX, y: vecRect.maxY + gap, width: stage.width, height: max(20, availH - topH))
        }

        // Top / Left: Mode 11 Analytical Rings (solid + dashed), Area Sparkline & Touch-Draggable Cubic Bezier
        ctx.addRect(vecRect, radiusPt: 20, fill: ctx.palette.surface, border: ctx.palette.border, borderWidthPt: 0.75, clipPt: vecRect, layer: .baseChrome)
        let ringR: Float = Float(min(40.0, max(24.0, vecRect.height * 0.14)))
        let ringC = CGPoint(x: vecRect.minX + CGFloat(ringR) + 22, y: vecRect.minY + CGFloat(ringR) + 22)
        let sweep1: Float = (.pi * 1.42) + sinf(iosVectorTime * 1.4) * 0.42
        ctx.addArc(centerPt: ringC, radiusPt: ringR + 7, startAngleRad: 0, sweepAngleRad: .pi * 2, widthPt: 1.5, color: ctx.palette.borderStrong, cap: .butt, dashPt: (4, 5, iosVectorTime * 14), clipPt: vecRect, layer: .baseChrome)
        ctx.addArc(centerPt: ringC, radiusPt: ringR, startAngleRad: -.pi * 0.5, sweepAngleRad: sweep1, widthPt: 6, color: SIMD4(0.14, 0.64, 1.0, 1.0), endColor: SIMD4(0.28, 0.94, 0.70, 1.0), cap: .round, glowRadiusPt: 3.0, clipPt: vecRect, layer: .baseChrome)
        ctx.addArc(centerPt: ringC, radiusPt: ringR - 11, startAngleRad: iosVectorTime * 0.8, sweepAngleRad: .pi * 1.25, widthPt: 4, color: SIMD4(0.95, 0.40, 0.68, 1.0), cap: .butt, dashPt: (8, 5, -iosVectorTime * 18), clipPt: vecRect, layer: .baseChrome)

        let sparkX = ringC.x + CGFloat(ringR) + 20
        let sparkR = CGRect(x: sparkX, y: vecRect.minY + 14, width: max(60, vecRect.maxX - sparkX - 14), height: max(54, CGFloat(ringR) * 2 + 14))
        ctx.addRect(sparkR, radiusPt: 12, fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: vecRect, layer: .baseChrome)
        var samples: [Float] = []
        samples.reserveCapacity(28)
        for i in 0..<28 {
            let fi = Float(i)
            samples.append(0.52 + 0.24 * sinf(fi * 0.42 + iosVectorTime * 3.0) + 0.14 * cosf(fi * 0.9 - iosVectorTime * 1.7))
        }
        ctx.addSparkline(
            values: samples,
            in: sparkR.insetBy(dx: 10, dy: 12),
            minValue: 0,
            maxValue: 1,
            widthPt: 2.0,
            color: SIMD4(0.18, 0.72, 1.0, 1.0),
            endColor: SIMD4(0.26, 0.94, 0.62, 1.0),
            fillTopColor: SIMD4(0.18, 0.78, 0.95, 0.26),
            fillBottomColor: SIMD4(0.18, 0.78, 0.95, 0.0),
            glowRadiusPt: 2.5,
            clipPt: sparkR,
            layer: .baseChrome
        )

        let bezY = sparkR.maxY + 10
        let bezBox = CGRect(x: vecRect.minX + 12, y: bezY, width: max(60, vecRect.width - 24), height: max(60, vecRect.maxY - bezY - 12))
        iosVectorBezierRect = bezBox
        ctx.addRect(bezBox, radiusPt: 14, fill: ctx.palette.surfaceElevated, border: ctx.palette.border, borderWidthPt: 0.5, clipPt: vecRect, layer: .baseChrome)
        let p0 = CGPoint(x: bezBox.minX + 20, y: bezBox.maxY - 18)
        let p3 = CGPoint(x: bezBox.maxX - 20, y: bezBox.minY + 20)
        let p1 = CGPoint(x: bezBox.minX + CGFloat(iosVectorBezierP1.x) * bezBox.width, y: bezBox.minY + CGFloat(iosVectorBezierP1.y) * bezBox.height)
        let p2 = CGPoint(x: bezBox.minX + CGFloat(iosVectorBezierP2.x) * bezBox.width, y: bezBox.minY + CGFloat(iosVectorBezierP2.y) * bezBox.height)
        ctx.addLine(from: p0, to: p1, widthPt: 1.25, color: ctx.palette.textMuted, dashPt: (5, 4, iosVectorTime * 16), clipPt: bezBox, layer: .baseChrome)
        ctx.addLine(from: p3, to: p2, widthPt: 1.25, color: ctx.palette.textMuted, dashPt: (5, 4, -iosVectorTime * 16), clipPt: bezBox, layer: .baseChrome)
        ctx.addCubicBezier(from: p0, control1: p1, control2: p2, to: p3, widthPt: 3.0, color: SIMD4(0.98, 0.36, 0.72, 1.0), endColor: SIMD4(0.20, 0.80, 1.0, 1.0), glowRadiusPt: 3.5, clipPt: bezBox, layer: .baseChrome)
        for pt in [p1, p2] {
            ctx.addRect(CGRect(x: pt.x - 9, y: pt.y - 9, width: 18, height: 18), radiusPt: 9, fill: ctx.palette.surface, border: ctx.palette.accent, borderWidthPt: 2.0, clipPt: bezBox, layer: .baseChrome)
        }

        // Bottom / Right: Dual Independent LiquidGlassMorphField Clusters + MorphGroup Card
        let tex = IOSPhotoCache.shared.texture(named: "07_color_prism.jpg", compositor: comp)
        ctx.addCard(glassRect, radiusPt: 20, border: SIMD4(1, 1, 1, 0.16), borderWidthPt: 0.75, shadowStrength: 0.45, rgbaTexture: tex, clipPt: glassRect, layer: .cards)
        let wobA = CGFloat(sinf(iosVectorTime * 1.8) * 18.0)
        let yA = glassRect.minY + max(12, glassRect.height * 0.08)
        iosMorphFieldA.beginFrame(smoothKPt: 20, frost: 0.56)
        iosMorphFieldA.addCapsule(CGRect(x: glassRect.midX - 88 + wobA * 0.4, y: yA, width: 88, height: 32))
        iosMorphFieldA.addCapsule(CGRect(x: glassRect.midX - 2 - wobA * 0.4, y: yA, width: 88, height: 32))
        iosMorphFieldA.draw(into: ctx, clipPt: glassRect, layer: .glassChrome)

        let wobB = CGFloat(cosf(iosVectorTime * 2.1) * 16.0)
        let yB = yA + 42
        let b1 = CGRect(x: glassRect.midX - 86 - wobB * 0.4, y: yB, width: 86, height: 34)
        let b2 = CGRect(x: glassRect.midX + wobB * 0.4, y: yB, width: 86, height: 34)
        iosMorphClusterBRect = b1.union(b2).insetBy(dx: -12, dy: -12)
        iosMorphFieldB.beginFrame(smoothKPt: 22, frost: 0.42)
        iosMorphFieldB.addCapsule(b1)
        iosMorphFieldB.addCapsule(b2)
        iosMorphFieldB.draw(into: ctx, clipPt: glassRect, layer: .glassChrome)
        ctx.registerHit(HitRegion(id: "ios_vector_ripple", rectPt: iosMorphClusterBRect, clipRectPt: glassRect, zOrder: 50, role: .button, label: "Liquid Glass Ripple"))

        iosVectorCardMorph.beginFrame()
        let minCardTop = min(glassRect.maxY - 46, yB + 42)
        let compactR = CGRect(x: glassRect.minX + 14, y: max(minCardTop, glassRect.maxY - 52), width: min(210, glassRect.width - 28), height: 38)
        let expTop = max(minCardTop, glassRect.maxY - 104)
        let expandedR = CGRect(x: glassRect.minX + 14, y: expTop, width: max(100, glassRect.width - 28), height: max(38, glassRect.maxY - expTop - 12))
        let morphed = iosVectorCardMorph.resolve(id: "ios_morph_card", targetRect: iosVectorMorphExpanded ? expandedR : compactR, targetRadiusPt: iosVectorMorphExpanded ? 18 : 13, reduceMotion: canvasView?.reduceMotion ?? false)
        ctx.addLiquidGlass(morphed.rect, radiusPt: morphed.radiusPt, clipPt: glassRect, layer: .glassChrome)
        let gPrim = ctx.glassInk(.primary)
        ctx.drawText("MorphGroup · 120 Hz", xPt: Float(morphed.rect.minX + 12), yPt: Float(morphed.rect.minY + 12), role: .semibold, sizePt: 12, ink: gPrim, clipPt: morphed.rect, layer: .glassChrome)
        ctx.registerHit(HitRegion(id: "ios_vector_morph_card", actionID: "ios_vector_morph_toggle", rectPt: morphed.rect, clipRectPt: glassRect, zOrder: 52, role: .button, label: "Toggle Shared Morph"))
    }

    private func liquidGlassMetrics(for fullStage: CGRect) -> (orbR: CGFloat, pillW: CGFloat, pillH: CGFloat, centerY: CGFloat, maxOffX: Float, maxOffY: Float) {
        guard fullStage.width > 40, fullStage.height > 40 else {
            return (48, 200, 90, fullStage.midY, 40, 24)
        }
        let ctrlReserve: CGFloat = min(50, fullStage.height * 0.34)
        let usableH = max(56, fullStage.height - ctrlReserve)
        let centerY = fullStage.minY + usableH * 0.5
        let orbR = min(58, max(22, min(fullStage.width, usableH) * 0.28))
        let pillH = min(112, max(44, usableH * 0.54))
        let pillW = min(252, max(116, fullStage.width * 0.62))
        let maxOffX = max(8.0, Float(fullStage.width * 0.5 - orbR - 10.0))
        let maxOffY = max(6.0, Float(usableH * 0.5 - orbR - 8.0))
        return (orbR, pillW, pillH, centerY, maxOffX, maxOffY)
    }

    private func buildLiquidGlassSubmode(ctx: RenderContext, fullStage: CGRect, pressedID: String?) {
        guard let comp = canvasView?.compositor else { return }
        glassStageRect = fullStage

        let photos = ["04_botanical_macro.jpg", "02_alpine_dusk.jpg", "01_tokyo_rain.jpg", "03_ocean_aerial.jpg"]
        let file = photos[glassPhotoIdx % photos.count]
        let tex = IOSPhotoCache.shared.texture(named: file, compositor: comp)
        ctx.addCard(fullStage, radiusPt: 24, border: SIMD4(1, 1, 1, 0.16), borderWidthPt: 0.75, shadowStrength: 0.55, rgbaTexture: tex, clipPt: fullStage, layer: .cards)

        // Two Liquid Glass vessels strictly bounded & clipped inside usable stage area above controls!
        let gm = liquidGlassMetrics(for: fullStage)
        glassOrbPos.x = max(-gm.maxOffX, min(gm.maxOffX, glassOrbPos.x))
        glassOrbPos.y = max(-gm.maxOffY, min(gm.maxOffY, glassOrbPos.y))
        let anchorPill = CGRect(x: fullStage.midX - gm.pillW * 0.5, y: gm.centerY - gm.pillH * 0.5, width: gm.pillW, height: gm.pillH)
        let orbR = gm.orbR
        let orbRect = CGRect(x: fullStage.midX + CGFloat(glassOrbPos.x) - orbR, y: gm.centerY + CGFloat(glassOrbPos.y) - orbR, width: orbR * 2, height: orbR * 2)
        let pillR = Float(gm.pillH * 0.5)
        ctx.addSoftShadow(anchorPill, radiusPt: pillR, sigmaPt: 22, offsetYPt: 10, color: SIMD4(0, 0, 0, 0.34), clipPt: fullStage, layer: .baseChrome)
        ctx.addSoftShadow(orbRect, radiusPt: Float(orbR), sigmaPt: 22, offsetYPt: 10, color: SIMD4(0, 0, 0, 0.34), clipPt: fullStage, layer: .baseChrome)
        let smoothK = min(52, Float(orbR * 0.90))
        let pad = CGFloat(max(40.0, smoothK * 1.25 + 16.0))
        let metaballBounds = anchorPill.union(orbRect).insetBy(dx: -pad, dy: -pad)
        ctx.addLiquidField(
            boundsPt: metaballBounds,
            shapes: [
                (centerPt: SIMD2<Float>(Float(anchorPill.midX), Float(anchorPill.midY)), halfSizePt: SIMD2<Float>(Float(anchorPill.width * 0.5), Float(anchorPill.height * 0.5)), radiusPt: pillR, angleRad: 0),
                (centerPt: SIMD2<Float>(Float(orbRect.midX), Float(orbRect.midY)), halfSizePt: SIMD2<Float>(Float(orbRect.width * 0.5), Float(orbRect.height * 0.5)), radiusPt: Float(orbR), angleRad: 0)
            ],
            smoothKPt: smoothK,
            frost: glassFrost,
            clipPt: fullStage,
            layer: .glassChrome
        )

        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let is1984 = (chrome == .mac1984)
        let isIOS1 = (chrome == .iphoneOS1)
        let isIOS6 = (chrome == .ios6)
        let isIOS7 = (chrome == .ios7)
        let isBlueOrbEra = (chrome == .aqua2001 || chrome == .iphoneOS1 || chrome == .ios6)
        let isFloatingModern = (chrome == .liquidGlass2026)

        let dragW = Float(ctx.atlas.measureWidth(text: "DRAG", role: .bold, sizePt: 10))
        if isFloatingModern {
            // High-contrast crisp glass cue on 2026 Liquid Glass metaball (4.5:1+ in BOTH Light & Dark!)
            let gp = ctx.glassInk(.primary)
            ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 6), pointSize: 16, role: .semibold, ink: gp, clipPt: fullStage, layer: .glassChrome)
            ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 11), role: .bold, sizePt: 10, ink: gp, clipPt: fullStage, layer: .glassChrome)
        } else if isBlueOrbEra {
            // Crisp white embossed cue on deep royal-blue Aqua / iPhone OS 1 / iOS 6 metaball (5.0:1+ legible!)
            ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 7), pointSize: 16, role: .semibold, color: SIMD4(0, 0, 0, 0.58), clipPt: fullStage, layer: .glassChrome)
            ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 6), pointSize: 16, role: .semibold, color: SIMD4(1, 1, 1, 1.0), clipPt: fullStage, layer: .glassChrome)
            ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 10.2), role: .bold, sizePt: 10, color: SIMD4(0, 0, 0, 0.58), clipPt: fullStage, layer: .glassChrome)
            ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 11), role: .bold, sizePt: 10, color: SIMD4(1, 1, 1, 1.0), clipPt: fullStage, layer: .glassChrome)
        } else {
            // 1984 (black on white) and 2014 iOS 7 (black on frosted white / white on frosted dark)
            let ink = (is1984 || ctx.hostIsLightMode) ? SIMD4<Float>(0.04, 0.04, 0.06, 0.96) : SIMD4<Float>(1, 1, 1, 0.98)
            ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 6), pointSize: 16, role: .semibold, color: ink, clipPt: fullStage, layer: .glassChrome)
            ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 11), role: .bold, sizePt: 10, color: ink, clipPt: fullStage, layer: .glassChrome)
        }

        // Bottom controls inside stage: Frost slider + Photo switch + Orbit toggle
        let ctrlY = fullStage.maxY - 46
        let photoBtn = CGRect(x: fullStage.minX + 12, y: ctrlY, width: 92, height: 32)
        let orbitBtn = CGRect(x: fullStage.maxX - 96, y: ctrlY, width: 84, height: 32)
        glassPhotoBtnRect = photoBtn
        glassOrbitBtnRect = orbitBtn
        drawEraButton(ctx: ctx, id: "ios_glass_photo", rect: photoBtn, label: "Photo", symbol: "photo.fill", isActive: false, isHovered: pressedID == "ios_glass_photo", fontSizePt: 11.5, radiusPt: 16, modernStyle: .glass, layer: .glassChrome, zOrder: 90)
        drawEraButton(ctx: ctx, id: "ios_glass_orbit", rect: orbitBtn, label: glassAutoOrbit ? "Orbit" : "Drag", isActive: glassAutoOrbit, isHovered: pressedID == "ios_glass_orbit", fontSizePt: 11.5, radiusPt: 16, modernStyle: glassAutoOrbit ? .accent : .glass, layer: .glassChrome, zOrder: 90)

        let sliderR = CGRect(x: photoBtn.maxX + 8, y: ctrlY, width: max(80, orbitBtn.minX - photoBtn.maxX - 16), height: 32)
        glassFrostRect = sliderR
        let trackR = CGRect(x: sliderR.minX + 14, y: sliderR.midY - (isIOS7 ? 1.25 : 2), width: sliderR.width - 28, height: isIOS7 ? 2.5 : 4)
        let fillW = trackR.width * CGFloat(glassFrost)
        if isIOS1 || isIOS6 {
            let cr: Float = isIOS6 ? 7 : 6
            let halfH = sliderR.height * 0.5
            ctx.addRect(sliderR, radiusPt: cr, fill: SIMD4(0.11, 0.13, 0.17, 0.94), fillBottom: SIMD4(0.06, 0.08, 0.11, 0.96), border: SIMD4(1, 1, 1, 0.22), borderWidthPt: 0.75, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(sliderR, radiusPt: cr, fill: SIMD4(1, 1, 1, 0.16), fillBottom: SIMD4(1, 1, 1, 0.04), clipPt: CGRect(x: sliderR.minX, y: sliderR.minY, width: sliderR.width, height: halfH), layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(trackR, radiusPt: 2, fill: SIMD4(0.04, 0.06, 0.09, 0.95), border: SIMD4(1, 1, 1, 0.14), borderWidthPt: 0.5, layer: .glassChrome, materialTag: 5.0, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 4), radiusPt: 2, fill: SIMD4(0.32, 0.68, 1.0, 1), fillBottom: SIMD4(0.11, 0.42, 0.88, 1), layer: .glassChrome, bypassStyleTransform: true)
            let knobR = CGRect(x: trackR.minX + fillW - 7.5, y: sliderR.midY - 7.5, width: 15, height: 15)
            ctx.addRect(knobR, radiusPt: 7.5, fill: SIMD4(1, 1, 1, 1), fillBottom: SIMD4(0.80, 0.83, 0.88, 1), border: SIMD4(0.14, 0.18, 0.24, 0.90), borderWidthPt: 0.75, layer: .glassChrome, materialTag: isIOS6 ? 3.0 : 0.0, bypassStyleTransform: true)
        } else if isIOS7 {
            let pillTint = ctx.hostIsLightMode ? SIMD4<Float>(0.97, 0.97, 0.98, 0.88) : SIMD4<Float>(0.12, 0.12, 0.13, 0.90)
            let blue7 = ctx.hostIsLightMode ? SIMD4<Float>(0.0, 0.478, 1.0, 1.0) : SIMD4<Float>(0.04, 0.52, 1.0, 1.0)
            ctx.addLiquidGlass(sliderR, radiusPt: 6, tint: pillTint, border: SIMD4(ctx.hostIsLightMode ? 0 : 1, ctx.hostIsLightMode ? 0 : 1, ctx.hostIsLightMode ? 0 : 1, 0.20), borderWidthPt: 0.5, layer: .glassChrome)
            ctx.addRect(trackR, radiusPt: 1.25, fill: ctx.hostIsLightMode ? SIMD4(0.75, 0.75, 0.78, 1) : SIMD4(0.30, 0.30, 0.33, 1), layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 2.5), radiusPt: 1.25, fill: blue7, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: trackR.minX + fillW - 7.5, y: sliderR.midY - 7.5, width: 15, height: 15), radiusPt: 7.5, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 0.18), borderWidthPt: 0.5, layer: .glassChrome, bypassStyleTransform: true)
        } else {
            ctx.addLiquidGlass(sliderR, radiusPt: 16, layer: .glassChrome)
            ctx.addRect(trackR, radiusPt: 2, fill: ctx.palette.borderStrong, layer: .glassChrome)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 4), radiusPt: 2, fill: ctx.palette.accent, layer: .glassChrome)
            ctx.addRect(CGRect(x: trackR.minX + fillW - 7, y: sliderR.midY - 7, width: 14, height: 14), radiusPt: 7, fill: SIMD4(1, 1, 1, 0.96), border: is1984 ? SIMD4(0, 0, 0, 1) : .zero, borderWidthPt: is1984 ? 1.0 : 0, layer: .glassChrome)
        }
    }

    private func buildShatterSubmode(ctx: RenderContext, stage: CGRect) {
        guard let comp = canvasView?.compositor else { return }
        shatterStageRect = stage

        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let is1984 = (chrome == .mac1984)
        let isLightStage = ctx.palette.isLight

        // Stage arena backdrop well so flying shards have crisp depth framing
        let arenaFill: SIMD4<Float> = is1984
            ? SIMD4(1, 1, 1, 1)
            : (isLightStage ? SIMD4(0.92, 0.935, 0.96, 0.92) : SIMD4(0.065, 0.072, 0.095, 0.92))
        let arenaBord: SIMD4<Float> = is1984
            ? SIMD4(0, 0, 0, 1)
            : (isLightStage ? SIMD4(0, 0, 0, 0.12) : SIMD4(1, 1, 1, 0.12))
        let arenaR: Float = is1984 ? 0 : (chrome == .liquidGlass2026 ? 20 : 10)
        ctx.addRect(stage, radiusPt: arenaR, fill: arenaFill, border: arenaBord, borderWidthPt: is1984 ? 1.25 : 0.75, continuous: chrome == .liquidGlass2026, layer: .baseChrome, bypassStyleTransform: true)

        // Orientation-preserving fixed 12x12 = 144 shard grid! Rotating portrait <-> landscape NEVER destroys active simulation!
        let isCompactStage = stage.height < 180
        let cardInsetX: CGFloat = isCompactStage ? 10 : 14
        let cardInsetTop: CGFloat = isCompactStage ? 6 : 14
        let cardInsetBot: CGFloat = isCompactStage ? 30 : 48
        let newCardRect = CGRect(
            x: stage.minX + cardInsetX,
            y: stage.minY + cardInsetTop,
            width: max(40, stage.width - cardInsetX * 2),
            height: max(24, stage.height - cardInsetTop - cardInsetBot)
        )

        if shatterShards.count != shatterCols * shatterRows {
            shatterCardRect = newCardRect
            rebuildShatterGrid(cardRect: newCardRect)
        } else if shatterCardRect != newCardRect {
            let prev = shatterCardRect
            shatterCardRect = newCardRect
            let cw = Float(newCardRect.width) / Float(shatterCols)
            let ch = Float(newCardRect.height) / Float(shatterRows)
            if shatterState == .intact || prev.width < 10 {
                for i in 0..<shatterShards.count {
                    shatterShards[i].x = Float(newCardRect.minX) + Float(shatterShards[i].col) * cw
                    shatterShards[i].y = Float(newCardRect.minY) + Float(shatterShards[i].row) * ch
                    shatterShards[i].vx = 0
                    shatterShards[i].vy = 0
                    shatterShards[i].angle = 0
                    shatterShards[i].angularVel = 0
                }
            } else {
                // Proportionally map BOTH exploded AND in-flight reforming shards into rotated bounds without interrupting Reform!
                let halfDiag = hypotf(cw * 0.5, ch * 0.5)
                let minX = Float(stage.minX) + (halfDiag - cw * 0.5) + 4.0
                let maxX = max(minX + 4, Float(stage.maxX) - cw - (halfDiag - cw * 0.5) - 4.0)
                let minY = Float(stage.minY) + (halfDiag - ch * 0.5) + 4.0
                let capReserve: Float = isCompactStage ? 28.0 : 42.0
                let maxY = max(minY + 4, Float(stage.maxY) - capReserve - ch - (halfDiag - ch * 0.5))
                let sx = Float(newCardRect.width / max(1, prev.width))
                let sy = Float(newCardRect.height / max(1, prev.height))
                for i in 0..<shatterShards.count {
                    let nx = Float(newCardRect.minX) + (shatterShards[i].x - Float(prev.minX)) * sx
                    let ny = Float(newCardRect.minY) + (shatterShards[i].y - Float(prev.minY)) * sy
                    shatterShards[i].x = max(minX, min(maxX, nx))
                    shatterShards[i].y = max(minY, min(maxY, ny))
                    shatterShards[i].isSleeping = false
                    shatterShards[i].sleepTimer = 0
                }
            }
        }

        // Deterministic CLI demo shatter activation once valid geometry is established!
        if pendingDemoShatter && shatterCardRect.width > 40 {
            pendingDemoShatter = false
            triggerShatterExplosion(originPt: CGPoint(x: shatterCardRect.midX, y: shatterCardRect.midY - 24))
            // Advance physics deterministically ~0.34s so mid-air tumbling shards fill the stage cleanly!
            let now = CACurrentMediaTime()
            for _ in 0..<40 {
                _ = stepShatterPhysics(dt: 1.0 / 120.0, now: now)
            }
        }

        let photos = ["02_alpine_dusk.jpg", "04_botanical_macro.jpg", "01_tokyo_rain.jpg", "06_northern_lights.jpg"]
        let file = photos[glassPhotoIdx % photos.count]
        let photoTex = IOSPhotoCache.shared.texture(named: file, compositor: comp)
        let fullUV: SIMD4<Float> = if let tex = photoTex {
            RenderContext.aspectFillUV(mediaW: Float(tex.width), mediaH: Float(tex.height), targetW: Float(shatterCardRect.width), targetH: Float(shatterCardRect.height))
        } else {
            SIMD4<Float>(0, 0, 1, 1)
        }

        let cw = Float(shatterCardRect.width) / Float(shatterCols)
        let ch = Float(shatterCardRect.height) / Float(shatterRows)
        let du = (fullUV.z - fullUV.x) / Float(shatterCols)
        let dv = (fullUV.w - fullUV.y) / Float(shatterRows)

        let isSettledIntact = (shatterState == .intact)

        if isSettledIntact, let tex = photoTex {
            let cardR = is1984 ? Float(0) : (chrome == .liquidGlass2026 ? Float(16) : Float(10))
            ctx.addCard(
                shatterCardRect,
                radiusPt: cardR,
                border: is1984 ? SIMD4(0, 0, 0, 1) : SIMD4(1, 1, 1, 0.20),
                borderWidthPt: is1984 ? 1.25 : 0.75,
                shadowStrength: is1984 ? 0.0 : 0.55,
                rgbaTexture: tex,
                uvRectOverride: fullUV,
                clipPt: stage,
                layer: .cards
            )
            ctx.registerHit(HitRegion(id: "ios_shatter_photo_tap", rectPt: shatterCardRect, clipRectPt: stage, zOrder: 25, role: .button, label: "Tap Photo to Shatter into 144 Shards"))
        } else {
            let isExplodedVisual = (shatterState == .exploded)
            let inset: Float = isExplodedVisual ? 1.8 : 0.0
            let shardW = CGFloat(max(4, cw - inset))
            let shardH = CGFloat(max(4, ch - inset))
            let shardR: Float = is1984 ? 0 : (isExplodedVisual ? 4.0 : 0.0)
            let shardBord: SIMD4<Float> = is1984
                ? SIMD4(0, 0, 0, 1.0)
                : SIMD4(1, 1, 1, isExplodedVisual ? 0.28 : 0.0)
            let shardBordW: Float = is1984 ? 1.0 : (isExplodedVisual ? 0.6 : 0.0)
            let shardShadow: Float = is1984 ? 0.0 : (isExplodedVisual ? 0.36 : 0.0)

            for s in shatterShards {
                let r = CGRect(x: CGFloat(s.x), y: CGFloat(s.y), width: shardW, height: shardH)
                let pivot = CGPoint(x: r.midX, y: r.midY)
                let u0 = fullUV.x + Float(s.col) * du
                let v0 = fullUV.y + Float(s.row) * dv
                ctx.withTransform(offsetPt: .zero, pivotPt: pivot, angleRad: s.angle) {
                    if let tex = photoTex {
                        ctx.addCard(
                            r,
                            radiusPt: shardR,
                            border: shardBord,
                            borderWidthPt: shardBordW,
                            shadowStrength: shardShadow,
                            rgbaTexture: tex,
                            uvRectOverride: SIMD4<Float>(u0, v0, u0 + du, v0 + dv),
                            clipPt: abs(s.angle) < 0.001 ? stage : nil,
                            layer: .cards
                        )
                    } else {
                        let col = SIMD4<Float>(0.25 + 0.6 * Float(s.col) / Float(shatterCols), 0.35, 0.78, 0.95)
                        ctx.addRect(r, radiusPt: shardR, fill: col, border: shardBord, borderWidthPt: shardBordW, layer: .cards)
                    }
                }
            }
        }

        // Bottom caption pill with WCAG AA contrast across all 6 eras (strictly inside stage even in compact landscape!)
        let capText = (shatterState == .exploded)
            ? (motionManager.isDeviceMotionAvailable ? "Drag to swirl · Tilt phone for gravity · 144 shards" : "Drag finger to swirl 144 shards · Tap Reform")
            : (shatterState == .reforming ? "Reforming 144 shards magnetically..." : "Tap photo to shatter · 144 rigid-body GPU shards")
        let capSize: CGFloat = isCompactStage ? 10.0 : 11.0
        let capH: CGFloat = isCompactStage ? 20 : 24
        let capW = min(stage.width - 20, ceil(CGFloat(ctx.atlas.measureWidth(text: capText, role: .medium, sizePt: capSize))) + 20)
        let capR = CGRect(x: stage.midX - capW * 0.5, y: stage.maxY - capH - (isCompactStage ? 4 : 10), width: capW, height: capH)
        let capFill: SIMD4<Float> = is1984
            ? SIMD4(1, 1, 1, 1)
            : (isLightStage ? SIMD4(1, 1, 1, 0.92) : SIMD4(0.11, 0.12, 0.16, 0.92))
        let capBord: SIMD4<Float> = is1984
            ? SIMD4(0, 0, 0, 1)
            : (isLightStage ? SIMD4(0, 0, 0, 0.14) : SIMD4(1, 1, 1, 0.16))
        let capInk: SIMD4<Float> = is1984
            ? SIMD4(0, 0, 0, 1)
            : (isLightStage ? SIMD4(0.10, 0.12, 0.18, 0.98) : SIMD4(0.92, 0.94, 0.98, 0.98))
        ctx.addRect(capR, radiusPt: is1984 ? 0 : 12, fill: capFill, border: capBord, borderWidthPt: is1984 ? 1.25 : 0.75, layer: .cardOverlays, bypassStyleTransform: true)
        let fittedCap = ctx.atlas.truncateSingleLine(text: capText, role: .medium, sizePt: capSize, maxWidthPt: capR.width - 16)
        let fcW = Float(ctx.atlas.measureWidth(text: fittedCap, role: .medium, sizePt: capSize))
        ctx.drawText(fittedCap, xPt: Float(capR.midX) - fcW * 0.5, yPt: Float(capR.midY - 6.4), role: .medium, sizePt: capSize, color: capInk, clipPt: capR, layer: .cardOverlays)
    }

    // MARK: - Tab 4: 120 Hz Touch Silhouette Reflow (2D / 3D Open Book / 3D AR Crystal + Gyro)

    private func ensureReflowWords(atlas: GlyphAtlas, sizePt: CGFloat, isAR: Bool) {
        guard reflowWords.isEmpty || abs(reflowCachedSize - sizePt) > 0.05 || reflowCachedIsAR != isAR else { return }
        reflowCachedSize = sizePt
        reflowCachedIsAR = isAR
        reflowSpaceW = Float(atlas.measureWidth(text: " ", role: .serifMedium, sizePt: sizePt))
        let src = isAR ? reflowARText : reflowText
        let toks = src.replacingOccurrences(of: "\n\n", with: " ¶ ").replacingOccurrences(of: "\n", with: " ").split(separator: " ").map(String.init)
        reflowWords = toks.map { ($0, $0 == "¶" ? 0 : Float(atlas.measureWidth(text: $0, role: .serifMedium, sizePt: sizePt))) }
    }

    /// Unified fixed-hinge 3D fitter for Book, AR, AND Book ↔ AR crossfade transitions!
    /// Always synchronizes `layerMask` with `textLayer` and fits the UNION of ALL visible vertices
    /// (6 outer book corners whenever paper is visible + 8 extruded AR typography corners whenever AR is active)
    /// strictly inside `targetBounds` across every static pose AND every intermediate transition frame!
    static func fittedReflowStage3D(
        bookRect: CGRect,
        boardPad: CGFloat,
        slabH: CGFloat,
        includeBook: Bool,
        arContentBox: CGRect,
        includeAR: Bool,
        targetBounds: CGRect,
        amount: Float,
        pitchRad: Float,
        yawRad: Float,
        foldRad: Float,
        baseScale: Float,
        perspDist: Float,
        extrudeDepthPt: Float,
        arCrystalStrength: Float,
        deskHorizonYPt: Float,
        layerMask: UInt16
    ) -> StagePerspective3D {
        let hingeCenter = SIMD2<Float>(Float(bookRect.midX), Float(bookRect.midY))
        var probePoints: [(CGPoint, Float)] = []
        probePoints.reserveCapacity(14)

        if includeBook {
            let xL = bookRect.minX - boardPad
            let xM = bookRect.midX
            let xR = bookRect.maxX + boardPad
            let yT = bookRect.minY - boardPad * 0.55
            let yB = max(bookRect.maxY + boardPad * 1.35, bookRect.maxY + slabH)
            for pt in [
                CGPoint(x: xL, y: yT), CGPoint(x: xM, y: yT), CGPoint(x: xR, y: yT),
                CGPoint(x: xL, y: yB), CGPoint(x: xM, y: yB), CGPoint(x: xR, y: yB)
            ] {
                probePoints.append((pt, 0.0))
            }
        }
        if includeAR {
            for liftZ in [Float(0.0), extrudeDepthPt] {
                for pt in [
                    CGPoint(x: arContentBox.minX, y: arContentBox.minY),
                    CGPoint(x: arContentBox.maxX, y: arContentBox.minY),
                    CGPoint(x: arContentBox.minX, y: arContentBox.maxY),
                    CGPoint(x: arContentBox.maxX, y: arContentBox.maxY)
                ] {
                    probePoints.append((pt, liftZ))
                }
            }
        }

        let availL = max(8.0, CGFloat(hingeCenter.x) - targetBounds.minX)
        let availR = max(8.0, targetBounds.maxX - CGFloat(hingeCenter.x))
        let availT = max(8.0, CGFloat(hingeCenter.y) - targetBounds.minY)
        let availB = max(8.0, targetBounds.maxY - CGFloat(hingeCenter.y))

        var scale = baseScale
        for _ in 0..<3 {
            let cand = StagePerspective3D(
                amount: amount,
                centerPt: hingeCenter,
                pitchRad: pitchRad,
                yawRad: yawRad,
                foldRad: foldRad,
                scaleFactor: scale,
                perspDistPt: perspDist,
                glyphExtrudeDepthPt: extrudeDepthPt,
                effectStrength: arCrystalStrength,
                reflectionPlaneYPt: deskHorizonYPt,
                suppressDefaultGlyphPass: arCrystalStrength > 0.01,
                layerMask: layerMask
            )
            var ratio: CGFloat = 1.0
            for (pt, liftZ) in probePoints {
                let p = cand.project(pagePt: pt, liftZPt: liftZ).screenPt
                let dx = p.x - CGFloat(hingeCenter.x)
                let dy = p.y - CGFloat(hingeCenter.y)
                if dx < -0.5 { ratio = min(ratio, availL / (-dx)) }
                if dx > 0.5 { ratio = min(ratio, availR / dx) }
                if dy < -0.5 { ratio = min(ratio, availT / (-dy)) }
                if dy > 0.5 { ratio = min(ratio, availB / dy) }
            }
            if ratio >= 0.999 { break }
            scale = max(0.32, scale * Float(ratio * 0.992))
        }
        return StagePerspective3D(
            amount: amount,
            centerPt: hingeCenter,
            pitchRad: pitchRad,
            yawRad: yawRad,
            foldRad: foldRad,
            scaleFactor: scale,
            perspDistPt: perspDist,
            glyphExtrudeDepthPt: extrudeDepthPt,
            effectStrength: arCrystalStrength,
            reflectionPlaneYPt: deskHorizonYPt,
            suppressDefaultGlyphPass: arCrystalStrength > 0.01,
            layerMask: layerMask
        )
    }

    private func reflowOrbClampBounds() -> (minX: Float, maxX: Float, minY: Float, maxY: Float) {
        let box = reflowBodyRect.width > 30 ? reflowBodyRect : reflowStageRect
        let r = reflowActiveOrbRadius + 4.0
        let halfW = Float(box.width) * 0.5
        let halfH = Float(box.height) * 0.5
        let padX = min(r, max(4.0, halfW - 2.0))
        let padY = min(r, max(4.0, halfH - 2.0))
        let minX = Float(box.minX) + padX
        let maxX = max(minX, Float(box.maxX) - padX)
        let minY = Float(box.minY) + padY
        let maxY = max(minY, Float(box.maxY) - padY)
        return (minX, maxX, minY, maxY)
    }

    private func buildReflowTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padL: CGFloat = max(14, lastSafeArea.left + 8)
        let padR: CGFloat = max(14, lastSafeArea.right + 8)
        let isCompactH = rect.height < 230
        let row1Y = rect.minY + 2
        let row1H: CGFloat = isCompactH ? 26 : 28
        let usableW = max(220, viewport.width - padL - padR)
        let driftW: CGFloat = 94
        let segW: CGFloat = min(176, max(136, usableW - driftW - 10))
        let segR = CGRect(x: padL, y: row1Y, width: segW, height: row1H)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_reflow_mode_2d", "2D"),
                ("ios_reflow_mode_3d", "3D"),
                ("ios_reflow_mode_ar", "3D AR")
            ],
            selectedIndex: reflowMode.rawValue,
            pressedID: pressedID
        )
        let driftBtn = CGRect(x: viewport.width - padR - driftW, y: row1Y, width: driftW, height: row1H)
        drawEraButton(ctx: ctx, id: "ios_reflow_drift", rect: driftBtn, label: reflowAutoDrift ? "Auto-Drift" : "Free Drag", isActive: reflowAutoDrift, isHovered: pressedID == "ios_reflow_drift", fontSizePt: 10.5, radiusPt: Float(row1H * 0.5), modernStyle: reflowAutoDrift ? .accent : .glass, layer: .glassChrome, zOrder: 95)

        let stageTop = row1Y + row1H + (isCompactH ? 4 : 6)
        let stageH = max(0, rect.maxY - stageTop - 2)
        let stage = CGRect(x: padL, y: stageTop, width: max(80, viewport.width - padL - padR), height: stageH)
        reflowStageRect = stage
        guard stageH >= 48 else {
            ctx.stage3D = .flat
            reflowActiveStage3D = .flat
            return
        }

        let effEra = displayEraProgress
        let isModern2026 = (effEra >= AppleUIEra.identityThreshold)
        let sw = AppleUIEra.semanticWeights(for: effEra, timeline: .iOS)
        let chrome = Self.chromeEra(for: effEra)
        let is1984 = (chrome == .mac1984)
        let is2001 = (chrome == .aqua2001)
        let isIOS1 = (chrome == .iphoneOS1)
        let isIOS6 = (chrome == .ios6)
        let isIOS7 = (chrome == .ios7)
        let isLightPaper = ctx.palette.isLight

        let t3D = max(0, min(1, reflow3DSpring.position))
        let tAR = max(0, min(1, reflowARSpring.position))
        let tAREase = tAR * tAR * (3.0 - 2.0 * tAR)
        let effective3D = max(t3D, tAR)
        let textLayer: RenderLayer = (tAR > 0.001) ? .cardOverlays : .baseChrome
        let isPortrait = stage.height >= stage.width
        let isARMode = (tAR > 0.35)

        // Desk horizon tuned cleanly for both portrait (78%) and compact landscape (82%)
        let deskHorizonY = stage.minY + stage.height * (isPortrait ? 0.78 : (stage.height < 220 ? 0.83 : 0.77))
        let bookRect = stage.insetBy(dx: CGFloat(4.0 * t3D), dy: CGFloat(4.0 * t3D))
        let boardPad = CGFloat(5.0 * t3D)
        let slabH = CGFloat(6.0 * t3D)

        if effective3D > 0.0005 {
            let basePitch: Float = (isPortrait ? 0.34 : 0.36) * t3D + 0.03 * tAREase
            let baseYaw: Float = (isPortrait ? -0.22 : -0.30) * tAREase
            let pitchRad = basePitch + (reflowOrbitPitchSpring.position + gyroPitchOffset) * effective3D
            let yawRad = baseYaw + (reflowOrbitYawSpring.position + gyroYawOffset) * effective3D
            let foldRad: Float = (isPortrait ? 0.13 : 0.15) * t3D
            let perspDist: Float = max(620.0, Float(stage.width) * (isPortrait ? 1.72 : 1.24))

            let arCompact = stage.height < 240
            let arMarginX: CGFloat = 22.0
            let arColW = min(stage.width - arMarginX * 2, isPortrait ? 316.0 : 480.0)
            let arTopY = stage.minY + (arCompact ? 10.0 : (isPortrait ? 30.0 : 18.0))
            let arContentBox = CGRect(
                x: stage.midX - arColW * 0.5,
                y: arTopY,
                width: arColW,
                height: max(40, deskHorizonY - arTopY - 8.0)
            )
            let paperVisible = max(0.0, 1.0 - tAR) > 0.005
            let includeBook = (t3D > 0.001) && paperVisible
            let includeAR = (tAR > 0.001)
            let extrudeDepth = includeAR ? (isPortrait ? 9.5 : 10.5) * tAREase : 0.0
            let baseScale: Float = (t3D >= tAR)
                ? (isPortrait ? 0.90 : 0.88)
                : (1.0 + (isPortrait ? 0.03 : 0.04) * tAREase)

            // Synchronized layerMask + unified Book/AR/Crossfade containment fit!
            reflowActiveStage3D = Self.fittedReflowStage3D(
                bookRect: bookRect,
                boardPad: boardPad,
                slabH: slabH,
                includeBook: includeBook,
                arContentBox: arContentBox,
                includeAR: includeAR,
                targetBounds: stage.insetBy(dx: 5, dy: 5),
                amount: effective3D,
                pitchRad: pitchRad,
                yawRad: yawRad,
                foldRad: foldRad,
                baseScale: baseScale,
                perspDist: perspDist,
                extrudeDepthPt: extrudeDepth,
                arCrystalStrength: includeAR ? tAREase : 0.0,
                deskHorizonYPt: tAR > 0.01 ? Float(deskHorizonY) : 0.0,
                layerMask: 1 << textLayer.rawValue
            )
            ctx.stage3D = reflowActiveStage3D
        } else {
            reflowActiveStage3D = .flat
            ctx.stage3D = .flat
        }

        // Spatial 3D AR Twilight Study Room Backdrop (flat on .baseChrome / .cards while 3D extruded crystal text floats on .cardOverlays!)
        if tAR > 0.001 {
            let roomTex = canvasView.flatMap { IOSPhotoCache.shared.texture(named: "ar_twilight_study.jpg", compositor: $0.compositor) }
            let arRadius: Float = is1984 ? 0 : (isModern2026 ? 20 : 10)
            if !is1984 {
                ctx.addSoftShadow(stage, radiusPt: arRadius, sigmaPt: 16, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.34 * tAR), layer: .baseChrome)
            }
            if let tex = roomTex {
                let imgAspect = Float(tex.width) / max(1.0, Float(tex.height))
                let viewAspect = Float(stage.width) / max(1.0, Float(stage.height))
                var uvRect = SIMD4<Float>(0, 0, 1, 1)
                if viewAspect > imgAspect {
                    let hFrac = imgAspect / viewAspect
                    let y0 = (1.0 - hFrac) * 0.56
                    uvRect = SIMD4<Float>(0, y0, 1, y0 + hFrac)
                } else {
                    let wFrac = viewAspect / imgAspect
                    let x0 = (1.0 - wFrac) * 0.5
                    uvRect = SIMD4<Float>(x0, 0, x0 + wFrac, 1)
                }
                ctx.addCard(
                    stage,
                    radiusPt: arRadius,
                    border: is1984 ? SIMD4(0, 0, 0, tAR) : SIMD4(1, 1, 1, 0.16 * tAR),
                    borderWidthPt: is1984 ? 1.25 : 0.75,
                    shadowStrength: is1984 ? 0.0 : 0.30 * tAR,
                    rgbaTexture: tex,
                    uvRectOverride: uvRect,
                    opacity: tAR,
                    clipPt: stage,
                    layer: .baseChrome
                )
            } else {
                ctx.addRect(stage, radiusPt: arRadius, fill: SIMD4(0.08, 0.09, 0.13, tAR), fillBottom: SIMD4(0.16, 0.10, 0.07, tAR), layer: .baseChrome, bypassStyleTransform: true)
            }

            let vigTop = SIMD4<Float>(0.02, 0.03, 0.06, is1984 ? 0.42 : 0.28)
            let vigBot = SIMD4<Float>(0.02, 0.02, 0.03, is1984 ? 0.28 : 0.10)
            let frameBorder = is1984 ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(1, 1, 1, 0.16)
            ctx.addRect(stage, radiusPt: arRadius, fill: vigTop * SIMD4(1, 1, 1, tAR), fillBottom: vigBot * SIMD4(1, 1, 1, tAR), border: frameBorder * SIMD4(1, 1, 1, tAR), borderWidthPt: is1984 ? 1.25 : 0.75, layer: .cards, bypassStyleTransform: true)

            let causticVis = tAR * (1.0 - sw.w84)
            if causticVis > 0.01 {
                let deskClip = CGRect(x: stage.minX + 1, y: deskHorizonY, width: stage.width - 2, height: max(12, stage.maxY - deskHorizonY - 1))
                let orbDeskX = reflowActiveStage3D.project(pagePt: CGPoint(x: CGFloat(reflowOrbCenter.x), y: CGFloat(reflowOrbCenter.y))).screenPt.x
                ctx.withLockedModernChrome {
                    let coolR = CGRect(x: stage.midX - stage.width * 0.34, y: deskHorizonY + 6, width: stage.width * 0.34, height: max(20, (stage.maxY - deskHorizonY) * 0.56))
                    ctx.addSoftShadow(coolR, radiusPt: 16, sigmaPt: 24, offsetYPt: 0, color: SIMD4(0.50, 0.74, 1.0, 0.22 * causticVis), clipPt: deskClip, layer: .cards)
                    let warmR = CGRect(x: stage.midX - stage.width * 0.04, y: deskHorizonY + 5, width: stage.width * 0.36, height: max(20, (stage.maxY - deskHorizonY) * 0.58))
                    ctx.addSoftShadow(warmR, radiusPt: 16, sigmaPt: 24, offsetYPt: 0, color: SIMD4(1.0, 0.78, 0.50, 0.24 * causticVis), clipPt: deskClip, layer: .cards)
                    let orbCausticR = CGRect(x: orbDeskX - 42, y: deskHorizonY + 4, width: 84, height: 20)
                    ctx.addSoftShadow(orbCausticR, radiusPt: 10, sigmaPt: 16, offsetYPt: 0, color: SIMD4(0.74, 0.88, 1.0, 0.30 * causticVis), clipPt: deskClip, layer: .cards)
                }
            }
        }

        // Paper & ink palette derived cleanly from era polarity (never white-on-white!)
        let paperFill: SIMD4<Float>
        let inkColor: SIMD4<Float>
        let cardBorder: SIMD4<Float>
        let cardBorderW: Float
        let cardRadius: Float

        if isModern2026 {
            paperFill = ctx.hostIsLightMode ? SIMD4(0.99, 0.985, 0.97, 1) : SIMD4(0.11, 0.115, 0.13, 1)
            inkColor = ctx.hostIsLightMode ? SIMD4(0.10, 0.11, 0.13, 0.95) : SIMD4(0.93, 0.94, 0.96, 0.94)
            cardBorder = ctx.palette.borderStrong
            cardBorderW = 0.75
            cardRadius = 20
        } else if is1984 {
            paperFill = SIMD4(1, 1, 1, 1)
            inkColor = SIMD4(0, 0, 0, 1)
            cardBorder = SIMD4(0, 0, 0, 1)
            cardBorderW = 1.5
            cardRadius = 0
        } else if is2001 {
            paperFill = SIMD4(1, 1, 1, 1)
            inkColor = SIMD4(0.06, 0.08, 0.12, 0.97)
            cardBorder = SIMD4(0.66, 0.73, 0.82, 0.94)
            cardBorderW = 1.0
            cardRadius = 8
        } else if isIOS1 {
            paperFill = SIMD4(1, 1, 1, 1)
            inkColor = SIMD4(0.04, 0.05, 0.08, 0.98)
            cardBorder = SIMD4(0.663, 0.686, 0.710, 1.0)
            cardBorderW = 1.0
            cardRadius = 10
        } else if isIOS6 {
            paperFill = ctx.hostIsLightMode ? SIMD4(0.996, 0.992, 0.980, 1) : SIMD4(0.135, 0.150, 0.180, 1)
            inkColor = ctx.hostIsLightMode ? SIMD4(0.08, 0.10, 0.14, 0.98) : SIMD4(0.95, 0.96, 0.98, 0.96)
            cardBorder = ctx.hostIsLightMode ? SIMD4(0.66, 0.70, 0.75, 1.0) : SIMD4(0.04, 0.05, 0.07, 0.95)
            cardBorderW = 1.0
            cardRadius = 10
        } else if isIOS7 {
            paperFill = ctx.hostIsLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.110, 0.110, 0.118, 1)
            inkColor = ctx.hostIsLightMode ? SIMD4(0.06, 0.06, 0.08, 0.96) : SIMD4(0.95, 0.95, 0.97, 0.96)
            cardBorder = ctx.hostIsLightMode ? SIMD4(0.784, 0.780, 0.800, 1.0) : SIMD4(0.220, 0.220, 0.228, 1.0)
            cardBorderW = 0.5
            cardRadius = 10
        } else {
            paperFill = isLightPaper ? SIMD4(0.99, 0.985, 0.97, 1) : SIMD4(0.11, 0.115, 0.13, 1)
            inkColor = isLightPaper ? SIMD4(0.08, 0.09, 0.12, 0.96) : SIMD4(0.94, 0.95, 0.97, 0.95)
            cardBorder = ctx.palette.borderStrong
            cardBorderW = 0.75
            cardRadius = 16
        }

        // Calibrated WCAG AA (>= 7.5:1) heading kicker & folio ink against the actual paper surface!
        let paperIsActuallyLight = (paperFill.x * 0.2126 + paperFill.y * 0.7152 + paperFill.z * 0.0722) > 0.45
        let kickerInk: SIMD4<Float> = is1984
            ? SIMD4(0, 0, 0, 1)
            : (paperIsActuallyLight ? SIMD4(0.0, 0.31, 0.66, 1.0) : SIMD4(0.38, 0.78, 1.0, 1.0))
        let folioInk: SIMD4<Float> = is1984
            ? SIMD4(0, 0, 0, 1)
            : (paperIsActuallyLight ? SIMD4(0.24, 0.27, 0.34, 1.0) : SIMD4(0.76, 0.80, 0.88, 1.0))

        let paperVis = max(0.0, 1.0 - tAR)
        if t3D > 0.001 && paperVis > 0.005 {
            let halfW = bookRect.width * 0.5
            let leftPage = CGRect(x: bookRect.minX, y: bookRect.minY, width: halfW, height: bookRect.height)
            let rightPage = CGRect(x: bookRect.midX, y: bookRect.minY, width: halfW, height: bookRect.height)

            if !is1984 {
                let floorOff = CGFloat(6.0 + 12.0 * t3D)
                let shA = (paperIsActuallyLight ? 0.15 : 0.44) * paperVis * (0.6 + 0.4 * t3D)
                ctx.addSoftShadow(leftPage.offsetBy(dx: 0, dy: floorOff), radiusPt: 10, sigmaPt: 18 + 8 * t3D, offsetYPt: 6, color: SIMD4(0, 0, 0, shA), layer: textLayer)
                ctx.addSoftShadow(rightPage.offsetBy(dx: 0, dy: floorOff), radiusPt: 10, sigmaPt: 18 + 8 * t3D, offsetYPt: 6, color: SIMD4(0, 0, 0, shA), layer: textLayer)
            }

            let boardCol: SIMD4<Float> = is1984
                ? SIMD4(0, 0, 0, t3D * paperVis)
                : (paperIsActuallyLight ? SIMD4(0.20, 0.23, 0.30, 0.96 * t3D * paperVis) : SIMD4(0.035, 0.042, 0.060, 0.98 * t3D * paperVis))
            let boardBord: SIMD4<Float> = is1984
                ? SIMD4(0, 0, 0, t3D * paperVis)
                : (paperIsActuallyLight ? SIMD4(0.10, 0.12, 0.18, 0.65 * t3D * paperVis) : SIMD4(0.28, 0.34, 0.46, 0.45 * t3D * paperVis))
            let boardR: Float = is1984 ? 0 : 10
            ctx.addRect(CGRect(x: leftPage.minX - boardPad, y: leftPage.minY - boardPad * 0.55, width: leftPage.width + boardPad, height: leftPage.height + boardPad * 1.9), radiusPt: boardR, fill: boardCol, border: boardBord, borderWidthPt: 0.85, layer: textLayer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: rightPage.minX, y: rightPage.minY - boardPad * 0.55, width: rightPage.width + boardPad, height: rightPage.height + boardPad * 1.9), radiusPt: boardR, fill: boardCol, border: boardBord, borderWidthPt: 0.85, layer: textLayer, bypassStyleTransform: true)

            if slabH > 0.4 {
                let slabCol: SIMD4<Float> = is1984
                    ? SIMD4(1, 1, 1, t3D * paperVis)
                    : (paperIsActuallyLight ? SIMD4(0.84, 0.825, 0.79, 0.98 * t3D * paperVis) : SIMD4(0.17, 0.185, 0.23, 0.98 * t3D * paperVis))
                ctx.addRect(CGRect(x: leftPage.minX + 3, y: leftPage.maxY - 1.5, width: leftPage.width - 3, height: slabH + 1.5), radiusPt: is1984 ? 0 : 3, fill: slabCol, border: is1984 ? SIMD4(0, 0, 0, 1) : .zero, borderWidthPt: is1984 ? 1.0 : 0, layer: textLayer, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: rightPage.minX, y: rightPage.maxY - 1.5, width: rightPage.width - 3, height: slabH + 1.5), radiusPt: is1984 ? 0 : 3, fill: is1984 ? slabCol : slabCol * SIMD4(0.92, 0.92, 0.94, 1.0), border: is1984 ? SIMD4(0, 0, 0, 1) : .zero, borderWidthPt: is1984 ? 1.0 : 0, layer: textLayer, bypassStyleTransform: true)
            }

            let yawShade = (reflowOrbitYawSpring.position + gyroYawOffset) * t3D * 0.08
            let leftTint = is1984 ? Float(0) : (paperIsActuallyLight ? (0.010 * t3D + yawShade) : (0.014 * t3D + yawShade))
            let rightTint = is1984 ? Float(0) : (paperIsActuallyLight ? (-0.016 * t3D - yawShade) : (-0.008 * t3D - yawShade))
            let leftFill = SIMD4<Float>(max(0, min(1, paperFill.x + leftTint)), max(0, min(1, paperFill.y + leftTint)), max(0, min(1, paperFill.z + leftTint)), paperFill.w * paperVis)
            let rightFill = SIMD4<Float>(max(0, min(1, paperFill.x + rightTint)), max(0, min(1, paperFill.y + rightTint)), max(0, min(1, paperFill.z + rightTint)), paperFill.w * paperVis)
            let pageR: Float = is1984 ? 0 : 8
            ctx.addRect(leftPage, radiusPt: pageR, fill: leftFill, border: cardBorder * SIMD4(1, 1, 1, paperVis), borderWidthPt: cardBorderW, layer: textLayer, bypassStyleTransform: true)
            ctx.addRect(rightPage, radiusPt: pageR, fill: rightFill, border: cardBorder * SIMD4(1, 1, 1, paperVis), borderWidthPt: cardBorderW, layer: textLayer, bypassStyleTransform: true)

            if is1984 {
                ctx.addRect(CGRect(x: bookRect.midX - 1.0, y: bookRect.minY, width: 2.0, height: bookRect.height), fill: SIMD4(0, 0, 0, t3D * paperVis), layer: textLayer, bypassStyleTransform: true)
            } else {
                let spineBase = (paperIsActuallyLight ? 0.14 : 0.36) * t3D * paperVis
                let feathers: [(CGFloat, Float)] = [(24, 0.08), (16, 0.13), (10, 0.20), (5, 0.30), (2, 0.45)]
                for (fw, weight) in feathers {
                    let col = SIMD4<Float>(0, 0, 0, spineBase * weight)
                    ctx.addRect(CGRect(x: leftPage.maxX - fw, y: leftPage.minY + 2, width: fw, height: leftPage.height - 4), fill: col, layer: textLayer, bypassStyleTransform: true)
                    ctx.addRect(CGRect(x: rightPage.minX, y: rightPage.minY + 2, width: fw, height: rightPage.height - 4), fill: col, layer: textLayer, bypassStyleTransform: true)
                }
            }
        } else if paperVis > 0.005 {
            if isModern2026 {
                ctx.addSoftShadow(stage, radiusPt: cardRadius, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, (ctx.hostIsLightMode ? 0.10 : 0.34) * paperVis), layer: textLayer)
                ctx.addRect(stage, radiusPt: cardRadius, fill: paperFill * SIMD4(1, 1, 1, paperVis), border: cardBorder * SIMD4(1, 1, 1, paperVis), borderWidthPt: cardBorderW, continuous: true, layer: textLayer)
            } else {
                if is1984 {
                    ctx.addSoftShadow(stage, radiusPt: 0, sigmaPt: 1, offsetYPt: 3, color: SIMD4(0, 0, 0, 0.88 * paperVis), layer: textLayer)
                } else if is2001 {
                    ctx.addSoftShadow(stage, radiusPt: cardRadius, sigmaPt: 12, offsetYPt: 5, color: SIMD4(0, 0, 0, 0.14 * paperVis), layer: textLayer)
                } else if isIOS1 || (isIOS6 && ctx.hostIsLightMode) {
                    ctx.addRect(stage.offsetBy(dx: 0, dy: 1.0), radiusPt: cardRadius, fill: SIMD4(1, 1, 1, 0.68 * paperVis), layer: textLayer, bypassStyleTransform: true)
                }
                ctx.addRect(stage, radiusPt: cardRadius, fill: paperFill * SIMD4(1, 1, 1, paperVis), border: cardBorder * SIMD4(1, 1, 1, paperVis), borderWidthPt: cardBorderW, layer: textLayer, bypassStyleTransform: true)
            }
        }

        let useTwoCols = (t3D > 0.35) || (!isPortrait && !isARMode)
        let compactLandscape = stage.height < 240
        let activeOrbR: Float = compactLandscape ? 24.0 : ((t3D > 0.35 && isPortrait) ? 31.0 : ((isARMode && isPortrait) ? 34.0 : 40.0))
        reflowActiveOrbRadius = activeOrbR

        let pearlInk = SIMD4<Float>(0.97, 0.985, 1.0, 0.99)
        let activeInk = inkColor * (1.0 - tAREase) + pearlInk * tAREase
        let textClip: CGRect? = (tAR > 0.05 && t3D < 0.05) ? stage : ((effective3D > 0.001) ? nil : stage)

        let marginX: Float = useTwoCols ? (isPortrait ? 10.0 : 16.0) : (isARMode ? 22.0 : 18.0)
        let colGap: Float = useTwoCols ? (isPortrait ? 14.0 : 24.0) : 0.0
        let headerH: Float
        if isARMode {
            let headPt: CGFloat = compactLandscape ? 17.0 : (isPortrait ? 23.0 : 26.0)
            let titleY = Float(stage.minY) + (compactLandscape ? 10.0 : (isPortrait ? 30.0 : 18.0))
            let arColW = min(Float(stage.width) - marginX * 2, isPortrait ? 316.0 : 480.0)
            let arX = Float(stage.midX) - arColW * 0.5
            ctx.drawText("Living Typography", xPt: arX, yPt: titleY, role: .serifMedium, sizePt: headPt, color: pearlInk, clipPt: textClip, layer: textLayer)
            if !compactLandscape {
                let folio = "27"
                let fw = Float(ctx.atlas.measureWidth(text: folio, role: .serifMedium, sizePt: 13.0))
                ctx.drawText(folio, xPt: Float(stage.midX) - fw * 0.5, yPt: Float(deskHorizonY) - 22.0, role: .serifMedium, sizePt: 13.0, color: pearlInk, opacity: tAREase, clipPt: textClip, layer: textLayer)
            }
            headerH = compactLandscape ? 34.0 : (isPortrait ? 68.0 : 52.0)
        } else if useTwoCols {
            let kY = Float(bookRect.minY) + (compactLandscape ? 8.0 : 12.0)
            let tY = Float(bookRect.minY) + (compactLandscape ? 19.0 : 25.0)
            let colW = (Float(bookRect.width) - marginX * 2 - colGap) * 0.5
            ctx.drawText("EDITORIAL REFLOW", xPt: Float(bookRect.minX) + marginX, yPt: kY, role: .semibold, sizePt: 8.5, color: kickerInk, layer: textLayer)
            ctx.drawText("Living Typography", xPt: Float(bookRect.minX) + marginX, yPt: tY, role: .serifMedium, sizePt: compactLandscape ? 13.0 : (isPortrait ? 15.0 : 18.0), color: activeInk, maxWidthPt: CGFloat(colW), layer: textLayer)
            let rFolio = (t3D > 0.35) ? "3D BOOK · 120 HZ" : "2D REFLOW · 120 HZ"
            let rfW = Float(ctx.atlas.measureWidth(text: rFolio, role: .semibold, sizePt: 8.5))
            ctx.drawText(rFolio, xPt: Float(bookRect.maxX) - marginX - rfW, yPt: kY, role: .semibold, sizePt: 8.5, color: folioInk, layer: textLayer)
            let ruleY = bookRect.minY + (compactLandscape ? 36 : (isPortrait ? 45 : 50))
            let ruleCol = is1984 ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.border
            ctx.addRect(CGRect(x: bookRect.minX + CGFloat(marginX), y: ruleY, width: CGFloat(colW), height: 0.75), fill: ruleCol, layer: textLayer, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: bookRect.midX + CGFloat(colGap * 0.5), y: ruleY, width: CGFloat(colW), height: 0.75), fill: ruleCol, layer: textLayer, bypassStyleTransform: true)
            headerH = compactLandscape ? 41.0 : (isPortrait ? 52.0 : 58.0)
        } else {
            let kY = Float(stage.minY) + 12.0
            let tY = Float(stage.minY) + 25.0
            ctx.drawText("EDITORIAL REFLOW · DRAG OR FLICK ORB", xPt: Float(stage.minX) + marginX, yPt: kY, role: .semibold, sizePt: 9.0, color: kickerInk, layer: textLayer)
            ctx.drawText("Living Typography", xPt: Float(stage.minX) + marginX, yPt: tY, role: .serifMedium, sizePt: 19.0, color: activeInk, layer: textLayer)
            let ruleCol = is1984 ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.border
            ctx.addRect(CGRect(x: stage.minX + CGFloat(marginX), y: stage.minY + 51, width: stage.width - CGFloat(marginX * 2), height: 0.75), fill: ruleCol, layer: textLayer, bypassStyleTransform: true)
            headerH = 58.0
        }

        let exclR = activeOrbR + (useTwoCols ? 8.0 : 11.0)
        let textTop = Float(bookRect.minY) + headerH
        let textBot: Float = isARMode
            ? Float(deskHorizonY) - (compactLandscape ? 6.0 : 28.0)
            : Float(bookRect.maxY) - 10.0

        // Derive orb clamping strictly from activeOrbR + actual body-text region AND projected screen-space stage bounds!
        reflowBodyRect = CGRect(
            x: bookRect.minX,
            y: CGFloat(textTop),
            width: bookRect.width,
            height: max(24, CGFloat(textBot - textTop))
        )
        let orbBounds = reflowOrbClampBounds()
        reflowOrbCenter.x = max(orbBounds.minX, min(orbBounds.maxX, reflowOrbCenter.x))
        reflowOrbCenter.y = max(orbBounds.minY, min(orbBounds.maxY, reflowOrbCenter.y))
        let orbLiftZ: Float = 2.0 * t3D + 10.0 * tAR
        if reflowActiveStage3D.amount > 0.05 {
            let preProj = reflowActiveStage3D.project(pagePt: CGPoint(x: CGFloat(reflowOrbCenter.x), y: CGFloat(reflowOrbCenter.y)), liftZPt: orbLiftZ)
            let preR = activeOrbR * reflowActiveStage3D.scaleFactor / preProj.w
            let pagerReserve: CGFloat = reflowPageCount > 1 ? 26.0 : 0.0
            let safeMinX = stage.minX + CGFloat(preR) + 4.0
            let safeMaxX = max(safeMinX, stage.maxX - CGFloat(preR) - 4.0)
            let safeMinY = stage.minY + CGFloat(preR) + 4.0
            let safeMaxY = max(safeMinY, stage.maxY - pagerReserve - CGFloat(preR) - 4.0)
            let clampedPt = CGPoint(
                x: max(safeMinX, min(safeMaxX, preProj.screenPt.x)),
                y: max(safeMinY, min(safeMaxY, preProj.screenPt.y))
            )
            if abs(clampedPt.x - preProj.screenPt.x) > 0.25 || abs(clampedPt.y - preProj.screenPt.y) > 0.25 {
                let unproj = reflowActiveStage3D.unproject(screenPt: clampedPt, liftZPt: orbLiftZ)
                reflowOrbCenter = SIMD2<Float>(Float(unproj.x), Float(unproj.y))
            }
        }

        let colCount = useTwoCols ? 2 : 1
        let arColW = min(Float(stage.width) - marginX * 2, isPortrait ? 316.0 : 480.0)
        let colW: Float = useTwoCols
            ? (Float(bookRect.width) - marginX * 2 - colGap) * 0.5
            : (isARMode ? arColW : (Float(stage.width) - marginX * 2))

        func measureAndDrawColumns(fontSize: CGFloat, startWord: Int, col0LimitY: Float, maxYLimit: Float, draw: Bool) -> (endY0: Float, endY1: Float, nextWord: Int) {
            ensureReflowWords(atlas: ctx.atlas, sizePt: fontSize, isAR: isARMode)
            let lineH = Float(fontSize * 1.44)
            var wordIdx = max(0, min(reflowWords.count, startWord))
            if wordIdx < reflowWords.count && reflowWords[wordIdx].word == "¶" { wordIdx += 1 }
            var endY0 = textTop
            var endY1 = textTop
            for col in 0..<colCount {
                let colX0: Float = useTwoCols
                    ? Float(bookRect.minX) + marginX + Float(col) * (colW + colGap)
                    : (isARMode ? Float(stage.midX) - colW * 0.5 : Float(stage.minX) + marginX)
                let colX1 = colX0 + colW
                let colMaxY = (col == 0) ? min(maxYLimit, col0LimitY) : maxYLimit
                var y = textTop
                if col == 1 && wordIdx < reflowWords.count && reflowWords[wordIdx].word == "¶" {
                    wordIdx += 1
                }
                while y + lineH <= colMaxY && wordIdx < reflowWords.count {
                    let lineMidY = y + lineH * 0.45
                    let dy = lineMidY - reflowOrbCenter.y
                    var spans: [(Float, Float)] = []
                    if abs(dy) < exclR {
                        let halfChord = sqrtf(max(0, exclR * exclR - dy * dy))
                        let cutL = reflowOrbCenter.x - halfChord
                        let cutR = reflowOrbCenter.x + halfChord
                        if cutL - colX0 > 24 { spans.append((colX0, min(colX1, cutL))) }
                        if colX1 - cutR > 24 { spans.append((max(colX0, cutR), colX1)) }
                    } else {
                        spans.append((colX0, colX1))
                    }

                    var paraBreak = false
                    for (s0, s1) in spans {
                        var curX = s0
                        while wordIdx < reflowWords.count {
                            let entry = reflowWords[wordIdx]
                            if entry.word == "¶" {
                                wordIdx += 1
                                paraBreak = true
                                break
                            }
                            let needed = (curX == s0 ? 0 : reflowSpaceW) + entry.w
                            if curX + needed > s1 && curX > s0 { break }
                            if curX + entry.w > s1 + 6 { break }
                            let drawX = curX == s0 ? s0 : curX + reflowSpaceW
                            if draw {
                                ctx.drawText(entry.word, xPt: drawX, yPt: y, role: .serifMedium, sizePt: fontSize, color: activeInk, clipPt: textClip, layer: textLayer)
                            }
                            curX = drawX + entry.w
                            wordIdx += 1
                        }
                        if paraBreak { break }
                    }
                    y += paraBreak ? lineH * 1.38 : lineH
                }
                if col == 0 { endY0 = y } else { endY1 = y }
            }
            return (endY0, endY1, wordIdx)
        }

        // Choose largest crisp font preset where 100% of prose fits on one screen; on ultra-compact viewports paginate cleanly so ZERO words are ever lost!
        let fontPresets: [CGFloat] = isARMode
            ? (compactLandscape ? [12.5, 11.5, 10.5, 9.5, 8.8] : [14.5, 13.8, 13.0, 12.2, 11.4, 10.5, 9.5])
            : (t3D > 0.35
                ? (isPortrait ? [12.2, 11.5, 11.0, 10.5, 9.8, 9.0] : [12.5, 11.5, 10.5, 9.5, 8.8, 8.0])
                : (compactLandscape ? [11.5, 10.5, 9.6, 8.8, 8.0] : [13.5, 12.8, 12.2, 11.6, 11.0, 10.2, 9.2]))
        var chosenFont = fontPresets.last!
        var fullPass = measureAndDrawColumns(fontSize: chosenFont, startWord: 0, col0LimitY: textBot, maxYLimit: textBot, draw: false)
        for cand in fontPresets {
            let m = measureAndDrawColumns(fontSize: cand, startWord: 0, col0LimitY: textBot, maxYLimit: textBot, draw: false)
            if m.nextWord >= reflowWords.count {
                chosenFont = cand
                fullPass = m
                break
            }
        }
        let needsPagination = fullPass.nextWord < reflowWords.count
        var pageStarts: [Int] = [0]
        let effectiveTextBot = needsPagination ? max(textTop + 28, textBot - 24) : textBot
        if needsPagination {
            var cursor = 0
            var guardIters = 0
            while cursor < reflowWords.count && guardIters < 12 {
                let pass = measureAndDrawColumns(fontSize: chosenFont, startWord: cursor, col0LimitY: effectiveTextBot, maxYLimit: effectiveTextBot, draw: false)
                let advanced = max(cursor + 1, pass.nextWord)
                if advanced >= reflowWords.count { break }
                pageStarts.append(advanced)
                cursor = advanced
                guardIters += 1
            }
        }
        reflowPageCount = max(1, pageStarts.count)
        reflowPageIndex = max(0, min(reflowPageCount - 1, reflowPageIndex))
        let pageStartWord = pageStarts[reflowPageIndex]

        let chosenLineH = Float(chosenFont * 1.44)
        var balancedCol0Y = effectiveTextBot
        if !needsPagination && useTwoCols && fullPass.nextWord >= reflowWords.count && fullPass.endY0 > fullPass.endY1 + chosenLineH * 1.8 {
            var lo = textTop + chosenLineH * 3
            var hi = effectiveTextBot
            for _ in 0..<8 {
                let mid = (lo + hi) * 0.5
                let res = measureAndDrawColumns(fontSize: chosenFont, startWord: 0, col0LimitY: mid, maxYLimit: effectiveTextBot, draw: false)
                if res.nextWord < reflowWords.count || res.endY1 > res.endY0 + chosenLineH * 0.5 {
                    lo = mid
                } else {
                    hi = mid
                }
            }
            balancedCol0Y = hi
        }
        _ = measureAndDrawColumns(fontSize: chosenFont, startWord: pageStartWord, col0LimitY: balancedCol0Y, maxYLimit: effectiveTextBot, draw: true)

        if reflowPageCount > 1 {
            let pagerY = stage.maxY - 24
            let btnW: CGFloat = 24
            let lbl = "\(reflowPageIndex + 1)/\(reflowPageCount)"
            let lblW = CGFloat(ctx.atlas.measureWidth(text: lbl, role: .monoMedium, sizePt: 9.5)) + 12
            let totalW = btnW * 2 + lblW + 8
            let px = stage.midX - totalW * 0.5
            reflowPagerRect = CGRect(x: px, y: pagerY, width: totalW, height: 22)
            drawEraButton(ctx: ctx, id: "ios_reflow_page_prev", rect: CGRect(x: px, y: pagerY, width: btnW, height: 20), label: "‹", isActive: reflowPageIndex > 0, isHovered: pressedID == "ios_reflow_page_prev", fontSizePt: 11.0, radiusPt: 10, modernStyle: .glass, layer: .glassChrome, zOrder: 96)
            let tw = Float(ctx.atlas.measureWidth(text: lbl, role: .monoMedium, sizePt: 9.5))
            ctx.drawText(lbl, xPt: Float(px + btnW + 4 + lblW * 0.5) - tw * 0.5, yPt: Float(pagerY + 4.5), role: .monoMedium, sizePt: 9.5, color: isARMode ? pearlInk : folioInk, layer: .glassChrome)
            drawEraButton(ctx: ctx, id: "ios_reflow_page_next", rect: CGRect(x: px + btnW + 4 + lblW + 4, y: pagerY, width: btnW, height: 20), label: "›", isActive: reflowPageIndex + 1 < reflowPageCount, isHovered: pressedID == "ios_reflow_page_next", fontSizePt: 11.0, radiusPt: 10, modernStyle: .glass, layer: .glassChrome, zOrder: 96)
        } else {
            reflowPagerRect = .zero
        }

        // Analytical Ray-Traced 3D Crystal Sphere / 40-Year Apple Beachball -> 2026 Refractive Liquid Glass Orb
        var orbProj = reflowActiveStage3D.project(pagePt: CGPoint(x: CGFloat(reflowOrbCenter.x), y: CGFloat(reflowOrbCenter.y)), liftZPt: orbLiftZ)
        var projOrbR = activeOrbR * reflowActiveStage3D.scaleFactor / orbProj.w
        if reflowActiveStage3D.amount > 0.05 {
            let pagerReserve: CGFloat = reflowPageCount > 1 ? 26.0 : 0.0
            let safeMinX = stage.minX + CGFloat(projOrbR) + 4.0
            let safeMaxX = max(safeMinX, stage.maxX - CGFloat(projOrbR) - 4.0)
            let safeMinY = stage.minY + CGFloat(projOrbR) + 4.0
            let safeMaxY = max(safeMinY, stage.maxY - pagerReserve - CGFloat(projOrbR) - 4.0)
            let clampedPt = CGPoint(
                x: max(safeMinX, min(safeMaxX, orbProj.screenPt.x)),
                y: max(safeMinY, min(safeMaxY, orbProj.screenPt.y))
            )
            if abs(clampedPt.x - orbProj.screenPt.x) > 0.25 || abs(clampedPt.y - orbProj.screenPt.y) > 0.25 {
                let unproj = reflowActiveStage3D.unproject(screenPt: clampedPt, liftZPt: orbLiftZ)
                reflowOrbCenter = SIMD2<Float>(Float(unproj.x), Float(unproj.y))
                orbProj = reflowActiveStage3D.project(pagePt: unproj, liftZPt: orbLiftZ)
                projOrbR = activeOrbR * reflowActiveStage3D.scaleFactor / orbProj.w
            }
        }
        reflowProjectedOrbCenter = orbProj.screenPt
        reflowProjectedOrbRadius = projOrbR

        let orbRect = CGRect(
            x: orbProj.screenPt.x - CGFloat(projOrbR),
            y: orbProj.screenPt.y - CGFloat(projOrbR),
            width: CGFloat(projOrbR * 2),
            height: CGFloat(projOrbR * 2)
        )
        let orbClip: CGRect? = (tAR > 0.001) ? stage : ((effective3D > 0.001) ? nil : stage)
        let flatOrbVis = max(0.0, 1.0 - effective3D)

        // Contact AO + cast shadow + caustic on 3D Open-Book paper (faded cleanly in 1984 1-bit!)
        if t3D > 0.01 && paperVis > 0.05 && (1.0 - sw.w84) > 0.01 {
            let sVis = t3D * paperVis * (1.0 - sw.w84)
            ctx.withLockedModernChrome {
                let aoR = CGRect(x: CGFloat(reflowOrbCenter.x - activeOrbR * 0.92 + 2 * t3D), y: CGFloat(reflowOrbCenter.y - activeOrbR * 0.92 + 3.5 * t3D), width: CGFloat(activeOrbR * 1.84), height: CGFloat(activeOrbR * 1.84))
                ctx.addSoftShadow(aoR, radiusPt: activeOrbR * 0.92, sigmaPt: 9, offsetYPt: 2, color: SIMD4(0, 0, 0, (isLightPaper ? 0.26 : 0.64) * sVis), layer: textLayer)
                let castR = activeOrbR * (1.0 + 0.08 * t3D)
                let castRect = CGRect(x: CGFloat(reflowOrbCenter.x - castR + 10 * t3D), y: CGFloat(reflowOrbCenter.y - castR + 14 * t3D), width: CGFloat(castR * 2), height: CGFloat(castR * 2))
                ctx.addSoftShadow(castRect, radiusPt: castR, sigmaPt: 14 + 6 * t3D, offsetYPt: 2, color: SIMD4(0, 0, 0, (isLightPaper ? 0.22 : 0.50) * sVis), layer: textLayer)
                let caustR = activeOrbR * 0.42
                let caustRect = CGRect(x: CGFloat(reflowOrbCenter.x - caustR + 7 * t3D), y: CGFloat(reflowOrbCenter.y - caustR + 11 * t3D), width: CGFloat(caustR * 2), height: CGFloat(caustR * 2))
                let caustCol = isLightPaper ? SIMD4<Float>(1.0, 0.96, 0.84, 0.48 * sVis) : SIMD4<Float>(0.55, 0.82, 1.0, 0.34 * sVis)
                ctx.addSoftShadow(caustRect, radiusPt: caustR, sigmaPt: 10, offsetYPt: 0, color: caustCol, layer: textLayer)
            }
        } else if flatOrbVis > 0.01 && sw.w84 < 0.35 {
            ctx.addSoftShadow(orbRect, radiusPt: projOrbR, sigmaPt: 18, offsetYPt: 10, color: SIMD4(0, 0, 0, (isLightPaper ? 0.18 : 0.44) * flatOrbVis), layer: .baseChrome)
        }
        if sw.w84 > 0.01 {
            ctx.withLockedModernChrome {
                ctx.addRect(orbRect.offsetBy(dx: 3, dy: 3), radiusPt: projOrbR, fill: SIMD4(0, 0, 0, 1), opacity: sw.w84, clipPt: orbClip, layer: .glassChrome, bypassStyleTransform: true)
            }
        }

        let modern2DVis = flatOrbVis * (isModern2026 ? 1.0 : sw.w26)
        if modern2DVis > 0.01 {
            ctx.addLiquidGlass(orbRect, radiusPt: projOrbR, opacity: modern2DVis, clipPt: orbClip, layer: .glassChrome)
        }
        let beachballWeight = max(0.0, min(1.0, 1.0 - (isModern2026 ? 1.0 : sw.w26)))
        let sphereAlpha = max(effective3D, flatOrbVis * beachballWeight)
        if sphereAlpha > 0.01 {
            ctx.addCrystalSphere3D(
                orbRect,
                morph3D: effective3D,
                orbitYaw: reflowActiveStage3D.yawRad,
                orbitPitch: reflowActiveStage3D.pitchRad,
                isHovered: false,
                spinAngle: reflowOrbSpin,
                materialTag: !isModern2026 ? 1.0 : 0.0,
                opacity: sphereAlpha,
                clipPt: orbClip,
                layer: .glassChrome
            )
        }
    }

    // MARK: - Simultaneous Multi-Touch Handling (Thumb 1: Gestures, Thumb 2: 40-Year Era Scrubber)

    private func updateEraFromTouch(_ pt: CGPoint) {
        let activeTrack = dragEraTrackRect.width > 10 ? dragEraTrackRect : eraTrackRect
        guard activeTrack.width > 10 else { return }
        let frac = Float(max(0, min(1, (pt.x - activeTrack.minX) / activeTrack.width)))
        eraProgress = frac * AppleUIEra.maxProgress
        let nearest = Int(eraProgress.rounded())
        if nearest != lastHapticEraIdx {
            lastHapticEraIdx = nearest
            hapticSelection.selectionChanged()
        }
    }

    func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
        // Modal Hero Lightbox takes absolute precedence over the Era Scrubber and underlying Grid!
        if activeTab == .grid && gridSubmode == .gallery && gridHeroIndex != nil {
            return false
        }
        let eraTrackHitBounds = eraTrackRect.insetBy(dx: -14, dy: -14).intersection(lastEraBarRect)
        if eraTouchID == nil && eraTrackRect.width > 10 && !eraTrackHitBounds.isEmpty && eraTrackHitBounds.contains(pointPt) {
            eraTour.isRunning = false
            eraTouchID = id
            dragEraTrackRect = eraTrackRect
            updateEraFromTouch(pointPt)
            return true
        }
        // Floating iOS 26/27 Liquid Glass bottom tab bar drag-to-scrub (claimed upfront so >8pt drag glides the droplet instead of scrolling!)
        if tabTouchID == nil,
           Self.chromeEra(for: displayEraProgress) == .liquidGlass2026,
           !lastTabBarRect.isEmpty,
           lastTabSegRects.count == Tab.allCases.count,
           lastTabBarRect.contains(pointPt) {
            var hitTab: Tab? = nil
            for (i, r) in lastTabSegRects.enumerated() where r.contains(pointPt) {
                hitTab = Tab.allCases[i]
                break
            }
            if let hitTab {
                tabTouchID = id
                tabScrubStartPt = pointPt
                isDraggingTabScrub = false
                tabScrubCenterX = nil
                tabScrubOverscrollPt = 0
                tabScrubLastX = pointPt.x
                tabScrubLastTime = time
                tabScrubVelocity = 0
                tabScrubPressedTab = hitTab
                tabScrubBeforeTab = activeTab
                tabScrubCancelled = false
                return true
            }
        }
        guard primaryTouchID == nil else { return false }
        let claimed = handleTouchBegan(pointPt: pointPt, time: time)
        if claimed { primaryTouchID = id }
        return claimed
    }

    /// Scroll, pan, and orb claims only track the finger, so a stationary touch still taps what it landed on.
    /// Direct-manipulation claims already acted on touch-down or act on release, and must not fire twice.
    func claimedTouchAllowsTap(id: ObjectIdentifier, pointPt: CGPoint) -> Bool {
        if id == eraTouchID { return true } // Tapping an era tick snaps exactly onto that era
        if id == tabTouchID { return false } // Floating tab bar commits tap/scrub cleanly on touch end
        switch touchAxis {
        case .mdScrubber, .frostSlider, .vectorBezier, .canvasInteract, .chartPan, .materialSlider, .stampStage, .kanbanCard, .behaviorsControl:
            return false
        case .undecided, .vertical, .horizontalRow, .streamScroll, .mdScroll, .calFilterScroll, .calPan2D,
             .orbDrag, .reflowOrbit, .shatterSwirl, .kanbanBoardScroll, .behaviorsScroll:
            return true
        }
    }

    /// Hardware keys go to the visible blueprint, so Escape rolls back the drag under the finger.
    /// The claimed touch stays claimed: lifting it afterwards neither commits nor taps.
    func handleKeyDown(_ event: KeyEvent) -> Bool {
        if event.keyCode == 53, tabTouchID != nil, !tabScrubCancelled {
            let beforeTab = tabScrubBeforeTab
            let releasedCenterX = isDraggingTabScrub ? tabScrubCenterX : nil
            // Keep `tabTouchID` claimed until `handleTouchEnded` so lifting the finger never triggers `handleTap`.
            tabScrubCancelled = true
            isDraggingTabScrub = false
            tabScrubCenterX = nil
            tabScrubOverscrollPt = 0
            tabScrubVelocity = 0
            tabScrubPressedTab = nil
            tabScrubBeforeTab = nil
            if let cx = releasedCenterX, !lastTabBarRect.isEmpty {
                let innerPad: CGFloat = 5
                let segW = max(1, (lastTabBarRect.width - innerPad * 2) / CGFloat(Tab.allCases.count))
                let continuousIdx = Float((cx - segW * 0.5 - (lastTabBarRect.minX + innerPad)) / segW)
                if continuousIdx.isFinite {
                    tabIndicatorSpring.snap(to: max(0, min(Float(Tab.allCases.count - 1), continuousIdx)))
                }
            }
            if let beforeTab, activeTab != beforeTab {
                switchTab(beforeTab)
            } else {
                tabIndicatorSpring.animate(to: Float(activeTab.rawValue))
                canvasView?.requestRender(immediateWake: true)
            }
            return true
        }
        let focusedID = canvasView?.focusedElementID
        switch activeTab {
        case .glass:
            switch glassSubmode {
            case .materials: return iosMaterials.handleKeyDown(event, focusedID: focusedID)
            case .stamps: return iosStamps.handleKeyDown(event, focusedID: focusedID)
            case .canvas: return iosCanvas.handleKeyDown(event)
            case .liquid: return event.keyCode == 53 && cancelGlassFrostDrag()
            case .shatter, .vector: return false
            }
        case .lists where listsSubmode == .kanban:
            return iosKanban.handleKeyDown(event)
        case .skins:
            return iosBehaviors.handleKeyDown(event, focusedID: focusedID)
        case .lists, .grid, .reflow:
            return false
        }
    }

    func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
        _ = deltaX
        _ = viewportPt
        guard activeTab == .skins else { return }
        iosBehaviors.scrollY.applyScrollInput(
            delta: deltaY,
            isTouchActive: isGestureActive,
            isTouchEnded: isGestureEnded,
            isMomentum: isMomentum,
            isMomentumEnded: false,
            isDiscrete: isDiscrete,
            allowBounce: iosBehaviors.scrollY.maxOffset > 0,
            now: CACurrentMediaTime()
        )
    }

    func handleAccessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard activeTab == .skins, iosBehaviors.scrollY.maxOffset > 0 else { return false }
        let page = Float(max(120, iosBehaviorsStageRect.height * 0.8))
        switch direction {
        case .down:
            return iosBehaviors.scrollY.applyAccessibilityPageScroll(deltaPt: page)
        case .up:
            return iosBehaviors.scrollY.applyAccessibilityPageScroll(deltaPt: -page)
        default:
            return false
        }
    }

    func shouldAllowPinch(at pointPt: CGPoint) -> Bool {
        guard eraTouchID == nil else { return false }
        if lastEraBarRect.insetBy(dx: -8, dy: -8).contains(pointPt) || lastTabBarRect.contains(pointPt) {
            return false
        }
        if activeTab == .glass && glassSubmode == .canvas {
            return !iosCanvas.isPointInHUD(pointPt)
        }
        if activeTab == .grid && gridSubmode == .charts {
            return true
        }
        guard activeTab == .grid && gridSubmode == .calendar else {
            return false
        }
        guard calendarLab.gridViewportRect.contains(pointPt) else {
            return false
        }
        if !calendarLab.inspectorRect.isEmpty && calendarLab.inspectorRect.contains(pointPt) {
            return false
        }
        return true
    }

    func handlePinch(delta: Float, centerPt: CGPoint, began: Bool, ended: Bool) {
        if activeTab == .glass && glassSubmode == .canvas && eraTouchID == nil {
            if began {
                if case .canvasInteract = touchAxis {
                    iosCanvas.cancelPointerGesture()
                    touchAxis = .undecided
                }
                return
            }
            if !ended && delta.isFinite {
                // ZeroKitIOSCanvasView sends clean log2(scaleRatio) pinch deltas; convert to linear magnificationDelta
                let magDelta = exp2f(delta) - 1.0
                iosCanvas.handlePinch(magnificationDelta: magDelta, pointerPt: centerPt)
            }
            return
        }
        if activeTab == .grid && gridSubmode == .charts && eraTouchID == nil {
            if began {
                if case .chartPan = touchAxis {
                    iosTradingChart.handlePointerUp()
                    touchAxis = .undecided
                }
                return
            }
            if !ended && delta.isFinite {
                let magDelta = exp2f(delta) - 1.0
                iosTradingChart.handlePinch(magnificationDelta: magDelta, pointerPt: centerPt)
            }
            return
        }
        guard activeTab == .grid && gridSubmode == .calendar && eraTouchID == nil else {
            isCalendarPinching = false
            return
        }
        if began {
            isCalendarPinching = true
            if case .calPan2D = touchAxis {
                touchAxis = .undecided
                calendarLab.scrollX.endGesture()
                calendarLab.scrollY.endGesture()
            }
            return
        }
        if ended {
            isCalendarPinching = false
            return
        }
        if isCalendarPinching && abs(delta) > 0.0001 {
            calendarLab.handlePinch(delta: max(-0.45, min(0.45, delta / 1.55)), pointerPt: centerPt)
        }
    }

    func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
        if id == eraTouchID {
            updateEraFromTouch(pointPt)
            return
        }
        if id == tabTouchID {
            guard !tabScrubCancelled, pointPt.x.isFinite, lastTabSegRects.count == Tab.allCases.count, !lastTabSegRects.isEmpty else { return }
            if !isDraggingTabScrub && abs(pointPt.x - tabScrubStartPt.x) >= 3.0 {
                isDraggingTabScrub = true
            }
            let dt = max(0.004, time - tabScrubLastTime)
            let instVel = Float((pointPt.x - tabScrubLastX) / CGFloat(dt))
            let clampedVel = max(-2400, min(2400, instVel.isFinite ? instVel : 0))
            tabScrubVelocity = tabScrubVelocity * 0.45 + clampedVel * 0.55
            tabScrubLastX = pointPt.x
            tabScrubLastTime = time
            if isDraggingTabScrub {
                let minCenter = lastTabSegRects.map(\.midX).min() ?? lastTabBarRect.minX
                let maxCenter = lastTabSegRects.map(\.midX).max() ?? lastTabBarRect.maxX
                let clampedCenter: CGFloat
                if pointPt.x < minCenter {
                    tabScrubOverscrollPt = -10.0 * (1.0 - exp(-(minCenter - pointPt.x) / 28.0))
                    clampedCenter = minCenter
                } else if pointPt.x > maxCenter {
                    tabScrubOverscrollPt = 10.0 * (1.0 - exp(-(pointPt.x - maxCenter) / 28.0))
                    clampedCenter = maxCenter
                } else {
                    tabScrubOverscrollPt = 0
                    clampedCenter = pointPt.x
                }
                tabScrubCenterX = clampedCenter + tabScrubOverscrollPt
                var bestIdx = 0
                var bestDist = CGFloat.greatestFiniteMagnitude
                for (i, r) in lastTabSegRects.enumerated() {
                    let d = abs(pointPt.x - r.midX)
                    if d < bestDist { bestDist = d; bestIdx = i }
                }
                let nextTab = Tab.allCases[bestIdx]
                if activeTab != nextTab {
                    switchTab(nextTab)
                }
            }
            return
        }
        if id == primaryTouchID {
            handleTouchMoved(pointPt: pointPt, time: time)
        }
    }

    func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
        if id == eraTouchID {
            eraTouchID = nil
            dragEraTrackRect = .zero
            return
        }
        if id == tabTouchID {
            let wasCancelled = cancelled || tabScrubCancelled
            let wasDragging = isDraggingTabScrub
            let tapTab = tabScrubPressedTab
            let beforeTab = tabScrubBeforeTab
            let releasedCenterX = tabScrubCenterX
            tabTouchID = nil
            tabScrubCancelled = false
            isDraggingTabScrub = false
            tabScrubCenterX = nil
            tabScrubOverscrollPt = 0
            tabScrubVelocity = 0
            tabScrubPressedTab = nil
            tabScrubBeforeTab = nil
            // Seed indicator spring from the exact scrubbed pill center so releasing never jumps or gets stuck.
            if wasDragging, let cx = releasedCenterX, !lastTabBarRect.isEmpty {
                let innerPad: CGFloat = 5
                let segW = max(1, (lastTabBarRect.width - innerPad * 2) / CGFloat(Tab.allCases.count))
                let continuousIdx = Float((cx - segW * 0.5 - (lastTabBarRect.minX + innerPad)) / segW)
                if continuousIdx.isFinite {
                    tabIndicatorSpring.snap(to: max(0, min(Float(Tab.allCases.count - 1), continuousIdx)))
                }
            }
            if wasCancelled {
                if let beforeTab, activeTab != beforeTab {
                    switchTab(beforeTab)
                } else {
                    tabIndicatorSpring.animate(to: Float(activeTab.rawValue))
                }
            } else if !wasDragging, let tapTab,
                      lastTabSegRects.indices.contains(tapTab.rawValue),
                      lastTabSegRects[tapTab.rawValue].insetBy(dx: -8, dy: -10).contains(pointPt) {
                if activeTab != tapTab {
                    switchTab(tapTab)
                } else {
                    tabIndicatorSpring.animate(to: Float(activeTab.rawValue))
                }
            } else {
                tabIndicatorSpring.animate(to: Float(activeTab.rawValue))
            }
            canvasView?.requestRender(immediateWake: true)
            return
        }
        if id == primaryTouchID {
            primaryTouchID = nil
            handleTouchEnded(pointPt: pointPt, time: time, cancelled: cancelled)
        }
    }

    func handleTouchBegan(pointPt: CGPoint, time: CFTimeInterval) -> Bool {
        touchAxis = .undecided
        touchStartPt = pointPt
        touchLastPt = pointPt
        touchLastTime = time
        touchVelX = 0
        touchVelY = 0
        touchMoveCount = 0

        switch activeTab {
        case .lists:
            switch listsSubmode {
            case .stream:
                if streamViewportRect.contains(pointPt) {
                    touchAxis = .streamScroll
                    streamLab.handleTouchScroll(deltaY: 0, began: true, ended: false)
                    return true
                }
                return false
            case .markdown100MB:
                if !markdownLab.scrubHitRect.isEmpty && markdownLab.scrubHitRect.contains(pointPt) {
                    touchAxis = .mdScrubber
                    markdownLab.beginThumbScrub(at: pointPt)
                    hapticLight.impactOccurred()
                    return true
                }
                if markdownViewportRect.contains(pointPt) {
                    touchAxis = .mdScroll
                    markdownLab.handleTouchScroll(deltaY: 0, began: true, ended: false)
                    return true
                }
                return false
            case .swipe:
                if !swipeToastRect.isEmpty && swipeToastRect.contains(pointPt) { return false }
                if swipeListClip.contains(pointPt) {
                    // Immediately arrest any in-flight vertical fling right on touch-down!
                    swipeScroll.velocity = 0
                    return true
                }
                return false
            case .kanban:
                if iosKanban.handlePointerDown(at: pointPt) {
                    touchAxis = .kanbanCard
                    hapticLight.impactOccurred()
                    return true
                }
                if iosKanbanStageRect.contains(pointPt) {
                    touchAxis = .kanbanBoardScroll
                    iosKanban.scrollX.velocity = 0
                    iosKanban.scrollX.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: true, isGestureEnded: false)
                    return true
                }
                return false
            }
        case .grid:
            switch gridSubmode {
            case .calendar:
                if calFilterStripRect.contains(pointPt) {
                    touchAxis = .calFilterScroll
                    calFilterScroll.velocity = 0
                    calFilterScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: true, isGestureEnded: false)
                    return true
                }
                if !calendarLab.inspectorRect.isEmpty && calendarLab.inspectorRect.contains(pointPt) {
                    return false
                }
                if calendarLab.gridViewportRect.contains(pointPt) {
                    touchAxis = .calPan2D
                    calendarLab.handleTouchPan2D(deltaX: 0, deltaY: 0, began: true, ended: false)
                    return true
                }
                return false
            case .gallery:
                if gridHeroIndex != nil { return false }
                if gridClip.contains(pointPt) {
                    touchAxis = .vertical
                    gridScroll.velocity = 0
                    gridScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: true, isGestureEnded: false)
                    return true
                }
                return false
            case .charts:
                if iosTradingChart.handlePointerDown(at: pointPt) {
                    touchAxis = .chartPan
                    iosChartPointerPt = pointPt
                    return true
                }
                return false
            }
        case .glass:
            switch glassSubmode {
            case .liquid:
                // Give stage buttons priority over orb dragging so tapping Photo / Orbit never snaps the orb!
                if glassPhotoBtnRect.insetBy(dx: -4, dy: -4).contains(pointPt) || glassOrbitBtnRect.insetBy(dx: -4, dy: -4).contains(pointPt) {
                    return false
                }
                if glassFrostRect.contains(pointPt) {
                    touchAxis = .frostSlider
                    glassFrostBeforeDrag = glassFrost
                    updateGlassFrost(at: pointPt)
                    return true
                }
                if glassStageRect.contains(pointPt) {
                    glassAutoOrbit = false
                    glassOrbVel = .zero
                    touchAxis = .orbDrag
                    let gm = liquidGlassMetrics(for: glassStageRect)
                    let gx = max(-gm.maxOffX, min(gm.maxOffX, Float(pointPt.x - glassStageRect.midX)))
                    let gy = max(-gm.maxOffY, min(gm.maxOffY, Float(pointPt.y - gm.centerY)))
                    glassOrbPos = SIMD2(gx, gy)
                    return true
                }
                return false
            case .shatter:
                if shatterState == .exploded && shatterStageRect.contains(pointPt) {
                    touchAxis = .shatterSwirl
                    shatterSwirlPt = pointPt
                    shatterLastSwirlTime = time
                    wakeShatterShards()
                    return true
                }
                return false
            case .vector:
                if !iosVectorBezierRect.isEmpty && iosVectorBezierRect.contains(pointPt) {
                    let p1 = CGPoint(x: iosVectorBezierRect.minX + CGFloat(iosVectorBezierP1.x) * iosVectorBezierRect.width, y: iosVectorBezierRect.minY + CGFloat(iosVectorBezierP1.y) * iosVectorBezierRect.height)
                    let p2 = CGPoint(x: iosVectorBezierRect.minX + CGFloat(iosVectorBezierP2.x) * iosVectorBezierRect.width, y: iosVectorBezierRect.minY + CGFloat(iosVectorBezierP2.y) * iosVectorBezierRect.height)
                    if hypot(pointPt.x - p1.x, pointPt.y - p1.y) <= 28 {
                        touchAxis = .vectorBezier(1)
                        return true
                    }
                    if hypot(pointPt.x - p2.x, pointPt.y - p2.y) <= 28 {
                        touchAxis = .vectorBezier(2)
                        return true
                    }
                }
                return false
            case .canvas:
                if iosCanvas.handlePointerDown(at: pointPt, clickCount: 1, modifiers: [], timestamp: time) {
                    touchAxis = .canvasInteract
                    return true
                }
                return false
            case .materials:
                if iosMaterials.handlePointerDown(at: pointPt) {
                    touchAxis = .materialSlider
                    return true
                }
                return false
            case .stamps:
                if iosStamps.handlePointerDown(at: pointPt) {
                    touchAxis = .stampStage
                    return true
                }
                return false
            }
        case .reflow:
            if !reflowPagerRect.isEmpty && reflowPagerRect.insetBy(dx: -6, dy: -6).contains(pointPt) {
                return false
            }
            if reflowStageRect.contains(pointPt) {
                if reflowActiveStage3D.amount > 0.1 {
                    let distToOrb = hypot(pointPt.x - reflowProjectedOrbCenter.x, pointPt.y - reflowProjectedOrbCenter.y)
                    if distToOrb <= CGFloat(reflowProjectedOrbRadius + 30) {
                        reflowAutoDrift = false
                        reflowOrbVel = .zero
                        reflowPageVel = .zero
                        touchAxis = .orbDrag
                        let unproj = reflowActiveStage3D.unproject(screenPt: pointPt, liftZPt: 2.0 * reflow3DSpring.position + 10.0 * reflowARSpring.position)
                        reflowOrbGrabOffset = reflowOrbCenter - SIMD2(Float(unproj.x), Float(unproj.y))
                        return true
                    } else {
                        touchAxis = .reflowOrbit
                        return true
                    }
                }
                reflowAutoDrift = false
                reflowOrbVel = .zero
                reflowPageVel = .zero
                touchAxis = .orbDrag
                let dist2D = hypot(pointPt.x - CGFloat(reflowOrbCenter.x), pointPt.y - CGFloat(reflowOrbCenter.y))
                reflowOrbGrabOffset = dist2D <= CGFloat(reflowActiveOrbRadius + 24)
                    ? (reflowOrbCenter - SIMD2(Float(pointPt.x), Float(pointPt.y)))
                    : .zero
                if reflowOrbGrabOffset == .zero {
                    let bounds = reflowOrbClampBounds()
                    reflowOrbCenter = SIMD2(
                        max(bounds.minX, min(bounds.maxX, Float(pointPt.x))),
                        max(bounds.minY, min(bounds.maxY, Float(pointPt.y)))
                    )
                }
                return true
            }
            return false
        case .skins:
            guard iosBehaviorsStageRect.contains(pointPt) else { return false }
            iosBehaviors.scrollY.velocity = 0
            if iosBehaviors.handlePointerDown(at: pointPt) {
                touchAxis = .behaviorsControl
                hapticLight.impactOccurred()
                return true
            }
            touchAxis = .behaviorsScroll
            iosBehaviors.scrollY.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: true, isGestureEnded: false)
            return true
        }
    }

    private func cancelGlassFrostDrag() -> Bool {
        guard let before = glassFrostBeforeDrag else { return false }
        glassFrost = before
        glassFrostBeforeDrag = nil
        return true
    }

    private func updateGlassFrost(at pt: CGPoint) {
        guard glassFrostBeforeDrag != nil else { return }
        let trackMinX = glassFrostRect.minX + 14
        let trackW = max(1, glassFrostRect.width - 28)
        glassFrost = Float(max(0, min(1, (pt.x - trackMinX) / trackW)))
    }

    func handleTouchMoved(pointPt: CGPoint, time: CFTimeInterval) {
        let dt = Float(max(0.004, min(0.05, time - touchLastTime)))
        let dx = Float(pointPt.x - touchLastPt.x)
        let dy = Float(pointPt.y - touchLastPt.y)
        if abs(dx) > 0.1 || abs(dy) > 0.1 {
            touchVelX = touchMoveCount == 0 ? (dx / dt) : (touchVelX * 0.55 + (dx / dt) * 0.45)
            touchVelY = touchMoveCount == 0 ? (dy / dt) : (touchVelY * 0.55 + (dy / dt) * 0.45)
            touchMoveCount += 1
            touchLastTime = time
        }
        touchLastPt = pointPt

        switch activeTab {
        case .lists:
            switch listsSubmode {
            case .stream:
                if case .streamScroll = touchAxis {
                    streamLab.handleTouchScroll(deltaY: -dy, began: false, ended: false)
                }
            case .markdown100MB:
                if case .mdScrubber = touchAxis {
                    markdownLab.updateThumbScrub(at: pointPt)
                } else if case .mdScroll = touchAxis {
                    markdownLab.handleTouchScroll(deltaY: -dy, began: false, ended: false)
                }
            case .swipe:
                if case .undecided = touchAxis {
                    let totalDX = abs(pointPt.x - touchStartPt.x)
                    let totalDY = abs(pointPt.y - touchStartPt.y)
                    if totalDX + totalDY >= 6 {
                        if totalDX > totalDY * 1.15,
                           let idx = swipeRows.firstIndex(where: { !$0.isDismissed && $0.lastRectPt.contains(touchStartPt) }) {
                            touchAxis = .horizontalRow(idx)
                            swipeStartOffset = swipeRows[idx].offsetX.position
                            swipeRestoreTarget = swipeRows[idx].offsetX.target
                            swipeRawOffset = swipeStartOffset
                            swipeCrossedFull = (swipeStartOffset >= fullRight) || (swipeStartOffset <= fullLeft)
                            closeOtherRows(except: idx)
                        } else {
                            touchAxis = .vertical
                            closeOtherRows(except: nil)
                            swipeScroll.velocity = 0
                            swipeScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: true, isGestureEnded: false)
                        }
                    } else {
                        return
                    }
                }
                switch touchAxis {
                case .horizontalRow(let idx):
                    swipeRawOffset = swipeStartOffset + Float(pointPt.x - touchStartPt.x)
                    let clamped = max(-360, min(260, rubberBand(swipeRawOffset, limit: 240)))
                    swipeRows[idx].offsetX.snap(to: clamped)
                    let isFull = (clamped >= fullRight) || (clamped <= fullLeft)
                    if isFull != swipeCrossedFull {
                        swipeCrossedFull = isFull
                        hapticLight.impactOccurred()
                    }
                    swipeRows[idx].fullMorph.animate(to: isFull ? 1.0 : 0.0)
                case .vertical:
                    swipeScroll.applyDelta(-dy, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: false)
                default: break
                }
            case .kanban:
                if case .kanbanCard = touchAxis {
                    iosKanban.handlePointerDrag(to: pointPt)
                } else if case .kanbanBoardScroll = touchAxis {
                    iosKanban.scrollX.applyDelta(-dx, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: false)
                }
            }
        case .grid:
            switch gridSubmode {
            case .calendar:
                if isCalendarPinching { break }
                if case .calFilterScroll = touchAxis {
                    calFilterScroll.applyDelta(-dx, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: false)
                } else if case .calPan2D = touchAxis {
                    calendarLab.handleTouchPan2D(deltaX: -dx, deltaY: -dy, began: false, ended: false)
                }
            case .gallery:
                if case .vertical = touchAxis {
                    gridScroll.applyDelta(-dy, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: false)
                }
            case .charts:
                if case .chartPan = touchAxis {
                    iosChartPointerPt = pointPt
                    iosTradingChart.handlePointerDrag(to: pointPt)
                }
            }
        case .glass:
            if case .frostSlider = touchAxis {
                updateGlassFrost(at: pointPt)
            } else if case .orbDrag = touchAxis {
                let gm = liquidGlassMetrics(for: glassStageRect)
                let gx = max(-gm.maxOffX, min(gm.maxOffX, Float(pointPt.x - glassStageRect.midX)))
                let gy = max(-gm.maxOffY, min(gm.maxOffY, Float(pointPt.y - gm.centerY)))
                glassOrbPos = SIMD2(gx, gy)
            } else if case .shatterSwirl = touchAxis {
                shatterSwirlPt = pointPt
                shatterLastSwirlTime = time
                wakeShatterShards()
            } else if case .vectorBezier(let handle) = touchAxis, iosVectorBezierRect.width > 20, iosVectorBezierRect.height > 20 {
                let nx = Float(max(0.06, min(0.94, (pointPt.x - iosVectorBezierRect.minX) / iosVectorBezierRect.width)))
                let ny = Float(max(0.10, min(0.90, (pointPt.y - iosVectorBezierRect.minY) / iosVectorBezierRect.height)))
                if handle == 1 { iosVectorBezierP1 = SIMD2(nx, ny) } else { iosVectorBezierP2 = SIMD2(nx, ny) }
            } else if case .canvasInteract = touchAxis {
                iosCanvas.handlePointerDrag(to: pointPt, timestamp: time)
            } else if case .materialSlider = touchAxis {
                _ = iosMaterials.handlePointerDragged(to: pointPt)
            } else if case .stampStage = touchAxis {
                _ = iosStamps.handlePointerDragged(to: pointPt)
            }
        case .reflow:
            if case .orbDrag = touchAxis {
                let prevOrb = reflowOrbCenter
                let targetOrb: SIMD2<Float>
                if reflowActiveStage3D.amount > 0.1 {
                    let unproj = reflowActiveStage3D.unproject(screenPt: pointPt, liftZPt: 2.0 * reflow3DSpring.position + 10.0 * reflowARSpring.position)
                    targetOrb = SIMD2(Float(unproj.x), Float(unproj.y)) + reflowOrbGrabOffset
                } else {
                    targetOrb = SIMD2(Float(pointPt.x), Float(pointPt.y)) + reflowOrbGrabOffset
                }
                let bounds = reflowOrbClampBounds()
                reflowOrbCenter = SIMD2(max(bounds.minX, min(bounds.maxX, targetOrb.x)), max(bounds.minY, min(bounds.maxY, targetOrb.y)))
                let instVel = (reflowOrbCenter - prevOrb) / dt
                reflowPageVel = touchMoveCount <= 1 ? instVel : (reflowPageVel * 0.55 + instVel * 0.45)
            } else if case .reflowOrbit = touchAxis {
                let maxPitch: Float = (reflowMode == .ar3D) ? 0.14 : 0.20
                let targetYaw = max(-0.34, min(0.34, reflowOrbitYawSpring.target + dx * 0.0045))
                let targetPitch = max(-maxPitch, min(maxPitch, reflowOrbitPitchSpring.target - dy * 0.0035))
                reflowOrbitYawSpring.animate(to: targetYaw)
                reflowOrbitPitchSpring.animate(to: targetPitch)
            }
        case .skins:
            if case .behaviorsControl = touchAxis {
                iosBehaviors.handlePointerDrag(to: pointPt)
            } else if case .behaviorsScroll = touchAxis {
                iosBehaviors.scrollY.applyDelta(-dy, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: false)
            }
        }
    }

    func handleTouchEnded(pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
        let idleDt = time - touchLastTime
        let relVelX = (idleDt > 0.08 || touchMoveCount < 2) ? 0 : touchVelX
        let relVelY = (idleDt > 0.08 || touchMoveCount < 2) ? 0 : touchVelY

        switch touchAxis {
        case .horizontalRow(let idx):
            guard idx < swipeRows.count, !swipeRows[idx].isDismissed else { break }
            if cancelled {
                let settled: Float = swipeRestoreTarget <= -56 ? detentLeft : (swipeRestoreTarget >= 42 ? detentRight : 0)
                swipeRows[idx].offsetX.animate(to: settled)
                swipeRows[idx].fullMorph.animate(to: 0)
            } else {
                let x = swipeRows[idx].offsetX.position
                let travel = Float(pointPt.x - touchStartPt.x)
                let fastDel = (swipeStartOffset <= 10) && (travel <= -48) && (x <= -108 && relVelX <= -620)
                let fastPin = (swipeStartOffset >= -10) && (travel >= 48) && (x >= 84 && relVelX >= 580)
                if x <= fullLeft || fastDel {
                    dismissRow(idx, kind: "Deleted")
                } else if x >= fullRight || fastPin {
                    togglePinRow(idx)
                } else if x <= -52 {
                    swipeRows[idx].offsetX.animate(to: detentLeft)
                    swipeRows[idx].fullMorph.animate(to: 0)
                } else if x >= 40 {
                    swipeRows[idx].offsetX.animate(to: detentRight)
                    swipeRows[idx].fullMorph.animate(to: 0)
                } else {
                    swipeRows[idx].offsetX.animate(to: 0)
                    swipeRows[idx].fullMorph.animate(to: 0)
                }
            }
        case .streamScroll:
            streamLab.handleTouchScroll(deltaY: 0, began: false, ended: true, releaseVelocityY: cancelled ? 0 : -relVelY)
        case .mdScrubber:
            markdownLab.endThumbScrub()
        case .mdScroll:
            markdownLab.handleTouchScroll(deltaY: 0, began: false, ended: true, releaseVelocityY: cancelled ? 0 : -relVelY)
        case .shatterSwirl:
            shatterSwirlPt = nil
        case .frostSlider:
            if cancelled { _ = cancelGlassFrostDrag() }
            glassFrostBeforeDrag = nil
        case .vectorBezier:
            break
        case .canvasInteract:
            if cancelled {
                iosCanvas.cancelPointerGesture()
            } else {
                iosCanvas.handlePointerUp()
            }
        case .chartPan:
            iosTradingChart.handlePointerUp()
            iosChartPointerPt = nil
        case .materialSlider:
            iosMaterials.handlePointerUp(cancelled: cancelled)
        case .stampStage:
            iosStamps.handlePointerUp(cancelled: cancelled)
        case .kanbanCard:
            if cancelled {
                iosKanban.cancelDrag()
            } else if iosKanban.draggingCardID != nil { // Escape may already have cancelled the drag
                iosKanban.handlePointerUp()
                hapticLight.impactOccurred()
            }
        case .kanbanBoardScroll:
            let allowBounce = iosKanban.scrollX.maxOffset > 0
            iosKanban.scrollX.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, allowBounce: allowBounce, now: time)
            if !allowBounce { iosKanban.scrollX.velocity = 0 }
            else if !cancelled && abs(relVelX) > 60 { iosKanban.scrollX.velocity = max(-12_000, min(12_000, -relVelX)) }
        case .behaviorsControl:
            let wasOn = iosBehaviors.reverb.isOn
            iosBehaviors.handlePointerUp(cancelled: cancelled)
            if !cancelled && iosBehaviors.reverb.isOn != wasOn {
                hapticSelection.selectionChanged()
            }
        case .behaviorsScroll:
            let allowBounce = iosBehaviors.scrollY.maxOffset > 0
            iosBehaviors.scrollY.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, allowBounce: allowBounce, now: time)
            if !allowBounce { iosBehaviors.scrollY.velocity = 0 }
            else if !cancelled && abs(relVelY) > 60 { iosBehaviors.scrollY.velocity = max(-12_000, min(12_000, -relVelY)) }
        case .reflowOrbit:
            break
        case .calFilterScroll:
            let allowBounce = calFilterScroll.maxOffset > 0
            calFilterScroll.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, allowBounce: allowBounce, now: time)
            if !allowBounce { calFilterScroll.velocity = 0 }
            else if !cancelled && abs(relVelX) > 60 { calFilterScroll.velocity = max(-12_000, min(12_000, -relVelX)) }
        case .calPan2D:
            calendarLab.handleTouchPan2D(deltaX: 0, deltaY: 0, began: false, ended: true, releaseVelX: cancelled ? 0 : -relVelX, releaseVelY: cancelled ? 0 : -relVelY)
        case .vertical:
            if activeTab == .lists && listsSubmode == .swipe {
                let allowBounce = swipeScroll.maxOffset > 0
                swipeScroll.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, allowBounce: allowBounce, now: time)
                if !allowBounce { swipeScroll.velocity = 0 }
                else if !cancelled && abs(relVelY) > 60 { swipeScroll.velocity = max(-12_000, min(12_000, -relVelY)) }
            } else if activeTab == .grid && gridSubmode == .gallery {
                let allowBounce = gridScroll.maxOffset > 0
                gridScroll.applyScrollInput(delta: 0, isTouchActive: false, isTouchEnded: true, isMomentum: false, isMomentumEnded: false, isDiscrete: false, allowBounce: allowBounce, now: time)
                if !allowBounce { gridScroll.velocity = 0 }
                else if !cancelled && abs(relVelY) > 60 { gridScroll.velocity = max(-12_000, min(12_000, -relVelY)) }
            }
        case .orbDrag:
            if activeTab == .glass && !cancelled {
                glassOrbVel = SIMD2(relVelX, relVelY) * 0.65
            } else if activeTab == .reflow && !cancelled {
                let usePageVel = (idleDt <= 0.08 && touchMoveCount >= 2)
                reflowOrbVel = usePageVel ? (reflowPageVel * 0.65) : .zero
            }
        default: break
        }
        touchAxis = .undecided
    }

    func handleAccessibilityIncrement(id: String) {
        if id == "ios_era_track" {
            eraTour.isRunning = false
            let nextIdx = min(AppleUIEra.allCases.count - 1, Int(eraProgress.rounded()) + 1)
            eraProgress = AppleUIEra.allCases[nextIdx].progress
            return
        }
        if activeTab == .skins && iosBehaviors.handleSliderStep(id: id, delta: 1) {
            hapticSelection.selectionChanged()
        }
    }

    func handleAccessibilityDecrement(id: String) {
        if id == "ios_era_track" {
            eraTour.isRunning = false
            let prevIdx = max(0, Int(eraProgress.rounded()) - 1)
            eraProgress = AppleUIEra.allCases[prevIdx].progress
            return
        }
        if activeTab == .skins && iosBehaviors.handleSliderStep(id: id, delta: -1) {
            hapticSelection.selectionChanged()
        }
    }

    func handleTap(id: String, pointPt: CGPoint) {
        _ = pointPt
        if id == "ios_era_tour" {
            eraTour.toggle(currentEra: eraProgress)
            hapticLight.impactOccurred()
            return
        }
        if id.hasPrefix("ios_era_"), let raw = Int(id.dropFirst("ios_era_".count)), let era = AppleUIEra(rawValue: raw) {
            eraTour.isRunning = false
            eraProgress = era.progress
            lastHapticEraIdx = raw
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_toggle_theme" {
            canvasView?.followSystemAppearance = false
            canvasView?.isLightMode.toggle()
            hapticLight.impactOccurred()
            return
        }
        if id.hasPrefix("ios_tab_"), let raw = Int(id.dropFirst("ios_tab_".count)), let tab = Tab(rawValue: raw) {
            switchTab(tab)
            return
        }
        if id == "ios_lists_sub_stream" {
            setListsSubmode(.stream)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_lists_sub_md" {
            setListsSubmode(.markdown100MB)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_lists_sub_swipe" {
            setListsSubmode(.swipe)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_lists_sub_kanban" {
            setListsSubmode(.kanban)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_kanban_undo" {
            if iosKanban.undo() { hapticLight.impactOccurred() }
            return
        }
        if activeTab == .lists && listsSubmode == .kanban && iosKanban.handleAction(id: id) {
            hapticLight.impactOccurred()
            return
        }
        if id.hasPrefix("ios_md_") {
            if markdownLab.handleAction(id: id) {
                hapticLight.impactOccurred()
                canvasView?.requestRender(immediateWake: true)
                return
            }
        }
        if id == "ios_glass_sub_liquid" {
            setGlassSubmode(.liquid)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_glass_sub_materials" {
            setGlassSubmode(.materials)
            hapticSelection.selectionChanged()
            return
        }
        if activeTab == .glass && glassSubmode == .materials && iosMaterials.handleAction(id: id) {
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_glass_sub_shatter" {
            setGlassSubmode(.shatter)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_glass_sub_vector" {
            setGlassSubmode(.vector)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_glass_sub_canvas" {
            setGlassSubmode(.canvas)
            hapticSelection.selectionChanged()
            return
        }
        if activeTab == .glass && glassSubmode == .canvas && iosCanvas.handleAction(id: id) {
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_glass_sub_stamps" {
            setGlassSubmode(.stamps)
            hapticSelection.selectionChanged()
            return
        }
        if activeTab == .glass && glassSubmode == .stamps && iosStamps.handleAction(id: id) {
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_vector_morph_toggle" {
            iosVectorMorphExpanded.toggle()
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_vector_ripple" {
            iosMorphFieldB.triggerRipple(at: pointPt, amplitude: 1.15)
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_shatter_toggle" {
            if shatterState == .exploded {
                triggerShatterReform()
            } else {
                triggerShatterExplosion(originPt: nil)
            }
            return
        }
        if id == "ios_shatter_photo_tap" {
            triggerShatterExplosion(originPt: pointPt)
            return
        }
        if id == "ios_reflow_mode_2d" {
            reflowPageIndex = 0
            setReflowMode(.flat2D)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_reflow_mode_3d" {
            reflowPageIndex = 0
            setReflowMode(.book3D)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_reflow_mode_ar" {
            reflowPageIndex = 0
            setReflowMode(.ar3D)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_reflow_page_prev" {
            reflowPageIndex = max(0, reflowPageIndex - 1)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_reflow_page_next" {
            reflowPageIndex = min(max(0, reflowPageCount - 1), reflowPageIndex + 1)
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_grid_sub_calendar" {
            gridSubmode = .calendar
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_grid_sub_gallery" {
            gridSubmode = .gallery
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_grid_sub_charts" {
            gridSubmode = .charts
            hapticSelection.selectionChanged()
            return
        }
        if activeTab == .grid && gridSubmode == .charts && iosTradingChart.handleAction(id: id) {
            hapticLight.impactOccurred()
            return
        }
        if activeTab == .skins && iosBehaviors.handleAction(id: id) {
            hapticSelection.selectionChanged()
            return
        }
        if id.hasPrefix("stream_") {
            if streamLab.handleAction(id: id) {
                hapticLight.impactOccurred()
                return
            }
        }
        if id.hasPrefix("lab13_") {
            if calendarLab.handleAction(id: id) {
                hapticLight.impactOccurred()
                return
            }
        }
        if id == "ios_swipe_reset" {
            resetSwipeRows(animated: true)
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_swipe_undo", let idx = swipeToastDismissedIdx, idx < swipeRows.count {
            swipeRows[idx].isDismissed = false
            swipeRows[idx].dismissKind = ""
            swipeRows[idx].offsetX.snap(to: 0)
            swipeRows[idx].fullMorph.snap(to: 0)
            swipeRows[idx].heightScale.animate(to: 1)
            swipeToastDismissedIdx = nil
            swipeToastText = nil
            swipeToastAlpha = 0
            swipeToastRect = .zero
            hapticLight.impactOccurred()
            return
        }
        if id.hasPrefix("ios_pin_"), let idx = Int(id.dropFirst("ios_pin_".count)) {
            togglePinRow(idx); return
        }
        if id.hasPrefix("ios_snooze_"), let idx = Int(id.dropFirst("ios_snooze_".count)) {
            dismissRow(idx, kind: "Snoozed"); return
        }
        if id.hasPrefix("ios_delete_"), let idx = Int(id.dropFirst("ios_delete_".count)) {
            dismissRow(idx, kind: "Deleted"); return
        }
        if id.hasPrefix("ios_swipe_row_"), let idx = Int(id.dropFirst("ios_swipe_row_".count)), idx < swipeRows.count {
            if abs(swipeRows[idx].offsetX.position) > 8 {
                swipeRows[idx].offsetX.animate(to: 0)
                swipeRows[idx].fullMorph.animate(to: 0)
            }
            return
        }
        if id.hasPrefix("ios_grid_cols_"), let c = Int(id.dropFirst("ios_grid_cols_".count)) {
            gridColumns = c
            hapticSelection.selectionChanged()
            return
        }
        if id.hasPrefix("ios_grid_card_"), let idx = Int(id.dropFirst("ios_grid_card_".count)), idx < gridSlotRects.count {
            // Belt-and-suspenders guard: tapping inside the floating scrubber or tab bar NEVER opens a photo behind it!
            guard !lastEraBarRect.insetBy(dx: -8, dy: -8).contains(pointPt), !lastTabBarRect.contains(pointPt) else { return }
            if let liveRect = gridVisibleRects[idx] {
                gridHeroOrigin = liveRect
            } else {
                let slot = gridSlotRects[idx]
                gridHeroOrigin = CGRect(x: slot.minX, y: lastContentTop + 36 + slot.minY - CGFloat(gridScroll.offset), width: slot.width, height: slot.height)
            }
            gridHeroIndex = idx
            gridHeroSpring.snap(to: 0)
            gridHeroSpring.animate(to: 1)
            notifyStatusBarStyleIfNeeded()
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_hero_dismiss" {
            gridHeroSpring.animate(to: 0)
            return
        }
        if id == "ios_glass_photo" {
            glassPhotoIdx += 1
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_glass_orbit" {
            glassAutoOrbit.toggle()
            hapticLight.impactOccurred()
            return
        }
        if id == "ios_reflow_drift" {
            reflowAutoDrift.toggle()
            if reflowAutoDrift && length(reflowOrbVel) < 30.0 {
                // Restore deterministic nonzero drift velocity when restarting Auto-Drift from rest!
                reflowOrbVel = SIMD2(92, 68)
            }
            hapticLight.impactOccurred()
            return
        }
    }

    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)] {
        guard actionID.hasPrefix("ios_swipe_row_"),
              let idx = Int(actionID.dropFirst("ios_swipe_row_".count)),
              idx >= 0, idx < swipeRows.count,
              !swipeRows[idx].isDismissed else {
            return []
        }
        let row = swipeRows[idx]
        return [
            (row.isPinned ? "Unpin" : "Pin", { [weak self] in
                guard let self, idx < self.swipeRows.count else { return false }
                self.togglePinRow(idx)
                return true
            }),
            (row.isUnread ? "Mark as Read" : "Mark as Unread", { [weak self] in
                guard let self, idx < self.swipeRows.count else { return false }
                self.swipeRows[idx].isUnread.toggle()
                self.hapticSelection.selectionChanged()
                return true
            }),
            ("Snooze", { [weak self] in
                guard let self, idx < self.swipeRows.count else { return false }
                self.dismissRow(idx, kind: "Snoozed")
                return true
            }),
            ("Delete", { [weak self] in
                guard let self, idx < self.swipeRows.count else { return false }
                self.dismissRow(idx, kind: "Deleted")
                return true
            })
        ]
    }

    func enableDemoShatterActive() {
        pendingDemoShatter = true
    }
}

// MARK: - Minimal UIKit App Shell (1 UIWindow -> 1 UIViewController -> 1 ZeroKitIOSCanvasView)

final class ShowcaseViewController: UIViewController {
    let controller = IOSShowcaseController()
    private var canvasView: ZeroKitIOSCanvasView!
    private var lifecycleObservers: [NSObjectProtocol] = []

    deinit {
        for obs in lifecycleObservers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    override func loadView() {
        ShowcaseShaderSource.register()
        let canvas = try! ZeroKitIOSCanvasView(frame: UIScreen.main.bounds)
        var hooks = ShowcaseRenderHooks.makeARExtrusionHooks()
        let arPreGlass = hooks.preGlass
        hooks.preGlass = { [weak controller] pass in
            var draws = arPreGlass?(pass) ?? 0
            if let ctrl = controller, ctrl.activeTab == .glass, ctrl.glassSubmode == .stamps {
                if ctrl.iosStamps.paperStock == .photoMemory && ctrl.iosStamps.photoTexture == nil,
                   let comp = ctrl.canvasView?.compositor {
                    ctrl.iosStamps.photoTexture = IOSPhotoCache.shared.texture(named: "01_tokyo_rain.jpg", compositor: comp)
                }
                draws += ctrl.iosStamps.encode(into: pass)
            }
            return draws
        }
        canvas.renderHooks = hooks
        canvas.controller = controller
        controller.canvasView = canvas
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--tab"), i + 1 < args.count {
            switch args[i + 1].lowercased() {
            case "stream":
                controller.setInitialTab(.lists)
                controller.listsSubmode = .stream
            case "markdown", "100mb", "markdown100mb":
                controller.setInitialTab(.lists)
                controller.listsSubmode = .markdown100MB
                controller.markdownLab.ensureLoadedAsync { [weak canvas] in
                    canvas?.requestRender(immediateWake: true)
                }
            case "swipe":
                controller.setInitialTab(.lists)
                controller.listsSubmode = .swipe
            case "calendar", "cal":
                controller.setInitialTab(.grid)
                controller.gridSubmode = .calendar
            case "grid", "gallery":
                controller.setInitialTab(.grid)
                controller.gridSubmode = .gallery
            case "glass", "liquid":
                controller.setInitialTab(.glass)
                controller.glassSubmode = .liquid
            case "shatter":
                controller.setInitialTab(.glass)
                controller.glassSubmode = .shatter
            case "vector":
                controller.setInitialTab(.glass)
                controller.glassSubmode = .vector
            case "canvas", "whiteboard":
                controller.setInitialTab(.glass)
                controller.glassSubmode = .canvas
            case "stamps", "stamp":
                controller.setInitialTab(.glass)
                controller.glassSubmode = .stamps
            case "reflow", "reflow-2d":
                controller.setInitialTab(.reflow)
                controller.setReflowMode(.flat2D, snap: true)
            case "reflow-3d":
                controller.setInitialTab(.reflow)
                controller.setReflowMode(.book3D, snap: true)
            case "reflow-ar":
                controller.setInitialTab(.reflow)
                controller.setReflowMode(.ar3D, snap: true)
            case "skins", "behaviors", "behaviors-proof":
                controller.setInitialTab(.skins)
            default:
                controller.setInitialTab(.lists)
                controller.listsSubmode = .stream
            }
        }
        if let rm = args.firstIndex(of: "--reflow-mode"), rm + 1 < args.count {
            switch args[rm + 1].lowercased() {
            case "2d": controller.setReflowMode(.flat2D, snap: true)
            case "3d": controller.setReflowMode(.book3D, snap: true)
            case "ar", "3dar", "3d-ar": controller.setReflowMode(.ar3D, snap: true)
            default: break
            }
        }
        if let ms = args.firstIndex(of: "--md-scroll"), ms + 1 < args.count, let frac = Double(args[ms + 1]) {
            controller.markdownLab.jumpToFraction(frac)
            if case .idle = controller.markdownLab.loadState {
                controller.markdownLab.ensureLoadedAsync { [weak canvas] in
                    canvas?.requestRender(immediateWake: true)
                }
            }
        }
        if args.contains("--shatter-active") {
            controller.enableDemoShatterActive()
        }
        if let sa = args.firstIndex(of: "--stream-advance"), sa + 1 < args.count, let secs = Double(args[sa + 1]) {
            controller.streamLab.advanceForDemo(seconds: secs)
        }
        if args.contains("--stream-pause") {
            controller.streamLab.isPlaying = false
        }
        if let cd = args.firstIndex(of: "--cal-days"), cd + 1 < args.count, let days = Float(args[cd + 1]) {
            controller.calendarLab.configureForMobile(defaultVisibleDays: days, defaultHourHeight: 66.0)
        }
        if args.contains("--cal-select-event") {
            controller.calendarLab.selectDemoMiddayEvent()
        }
        if let ei = args.firstIndex(of: "--era"), ei + 1 < args.count,
           let parsedEra = AppleUIEra.parseCLI(args[ei + 1]) {
            controller.eraProgress = parsedEra
        }
        if args.contains("--light") {
            canvas.followSystemAppearance = false
            canvas.isLightMode = true
        } else if args.contains("--dark") {
            canvas.followSystemAppearance = false
            canvas.isLightMode = false
        }
        var scrollGridVal: Float? = nil
        if let si = args.firstIndex(of: "--scroll-grid"), si + 1 < args.count {
            scrollGridVal = Float(args[si + 1])
        }
        var tabPosVal: Float? = nil
        if let ti = args.firstIndex(of: "--tab-pos"), ti + 1 < args.count {
            tabPosVal = Float(args[ti + 1])
        }
        controller.applyDemoMode(
            swipe: args.contains("--demo-swipe"),
            toast: args.contains("--demo-toast"),
            hero: args.contains("--demo-hero"),
            scrollGrid: scrollGridVal,
            tabPos: tabPosVal
        )
        canvas.onAppearanceDidChange = { [weak self] _ in
            self?.controller.notifyStatusBarStyleIfNeeded()
            self?.setNeedsStatusBarAppearanceUpdate()
        }
        controller.onStatusBarStyleNeedsUpdate = { [weak self] in
            self?.setNeedsStatusBarAppearanceUpdate()
        }
        self.canvasView = canvas
        self.view = canvas
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsStatusBarAppearanceUpdate()
        controller.setViewVisible(true)
        if lifecycleObservers.isEmpty {
            let resign = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.setAppActive(false) }
            }
            let active = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.setAppActive(true) }
            }
            lifecycleObservers = [resign, active]
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        controller.setViewVisible(false)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        controller.effectiveStatusBarStyle(isLightMode: canvasView?.isLightMode ?? false)
    }
}

final class ZeroKitIOSSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let win = UIWindow(windowScene: windowScene)
        win.rootViewController = ShowcaseViewController()
        win.makeKeyAndVisible()
        self.window = win
    }
}

@main
final class ZeroKitIOSAppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let cfg = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        cfg.delegateClass = ZeroKitIOSSceneDelegate.self
        return cfg
    }
}
