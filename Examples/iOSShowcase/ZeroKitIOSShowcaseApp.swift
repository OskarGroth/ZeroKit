import CoreGraphics
import Foundation
import ImageIO
import Metal
import QuartzCore
import UIKit
import ZeroKitCore
import ZeroKitIOS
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

        var title: String {
            switch self {
            case .lists: return "Lists"
            case .grid: return "Grid"
            case .glass: return "Glass"
            case .reflow: return "Reflow"
            }
        }

        var symbol: String {
            switch self {
            case .lists: return "list.bullet.rectangle.fill"
            case .grid: return "square.grid.2x2.fill"
            case .glass: return "sparkles"
            case .reflow: return "text.justify.left"
            }
        }
    }

    enum ListsSubmode: Int {
        case stream = 0
        case swipe = 1
    }

    enum GridSubmode: Int {
        case calendar = 0
        case gallery = 1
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
        case calFilterScroll
        case calPan2D
        case orbDrag
        case frostSlider
    }

    weak var canvasView: ZeroKitIOSCanvasView?
    var activeTab: Tab = .lists
    var listsSubmode: ListsSubmode = .stream
    var gridSubmode: GridSubmode = .calendar
    private var tabIndicatorSpring = Spring1D.apple(response: 0.28, dampingFraction: 0.82, initial: 0)
    private let hapticLight = UIImpactFeedbackGenerator(style: .light)
    private let hapticMedium = UIImpactFeedbackGenerator(style: .medium)
    private let hapticSelection = UISelectionFeedbackGenerator()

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

    // Tab 1B: Tactile iOS Swipe Actions Inbox (0 UITableView / 0 UICollectionView)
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

    // Tab 3: iOS Liquid Glass + smin Metaballs
    private var glassPhotoIdx: Int = 0
    private var glassAutoOrbit: Bool = true
    private var glassOrbitTime: Float = 0
    private var glassOrbPos = SIMD2<Float>(0, -24)
    private var glassOrbVel = SIMD2<Float>(0, 0)
    private var glassFrost: Float = 1.0
    private var glassFrostRect: CGRect = .zero
    private var glassPhotoBtnRect: CGRect = .zero
    private var glassOrbitBtnRect: CGRect = .zero
    private var glassStageRect: CGRect = .zero

    // Tab 4: 120 Hz Touch Silhouette Text Reflow
    private var reflowAutoDrift: Bool = true
    private var reflowOrbCenter = SIMD2<Float>(196, 330)
    private var reflowOrbVel = SIMD2<Float>(135, 92)
    private var reflowOrbSpin: Float = 0.45
    private let reflowOrbR: Float = 48
    private var reflowStageRect: CGRect = .zero
    private var reflowDriftBtnRect: CGRect = .zero
    private var reflowWords: [(word: String, w: Float)] = []
    private var reflowSpaceW: Float = 4
    private var reflowCachedSize: CGFloat = 0

    private let reflowText = """
Typography has always lived inside rigid rectangles. From movable lead type in fifteenth-century Mainz to modern mobile layout engines, words waited inside neat boxes while images sat politely beside them.

In 1957, Josef Müller-Brockmann argued that the typographic grid was not a cage, but an optical instrument for guiding the reader's eye.

Yet printed paper had one physical constraint that digital glass never inherited: ink dries once. On a 120 Hz ProMotion display, the measure of every line can respond to touch the same way water yields to a pebble.

Drag this refractive glass sphere anywhere across the page, or flick it softly toward the screen edges. Every Retina serif line parts smoothly around your finger inside a single Metal view — zero UIKit, zero SwiftUI, zero frame drops.

Release the sphere and let momentum carry it across the spread. Once you own the entire rendering stack, you can build any interaction you imagine.
"""

    init() {
        streamLab.isCompactMobile = true
        calendarLab.configureForMobile(defaultVisibleDays: 3.0, defaultHourHeight: 66.0)
        resetSwipeRows(animated: false)
        buildGridItems()
        hapticLight.prepare()
        hapticMedium.prepare()
        hapticSelection.prepare()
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
    }

    func switchTab(_ tab: Tab) {
        guard tab != activeTab else { return }
        activeTab = tab
        tabIndicatorSpring.animate(to: Float(tab.rawValue))
        hapticSelection.selectionChanged()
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

        switch activeTab {
        case .lists:
            switch listsSubmode {
            case .stream:
                if streamLab.step(dt: dt) { active = true }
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
            }
        case .glass:
            if glassAutoOrbit {
                glassOrbitTime += dt
                glassOrbPos.x = cosf(glassOrbitTime * 1.45) * 96
                glassOrbPos.y = sinf(glassOrbitTime * 2.10) * 68 - 20
                active = true
            } else if case .orbDrag = touchAxis {
                active = true
            } else if length(glassOrbVel) > 4.0 {
                glassOrbPos += glassOrbVel * dt
                glassOrbVel *= expf(-3.0 * dt)
                let maxX = max(80, Float(glassStageRect.width) * 0.36)
                let maxY = max(80, Float(glassStageRect.height) * 0.30)
                if glassOrbPos.x < -maxX { glassOrbPos.x = -maxX; glassOrbVel.x = abs(glassOrbVel.x) * 0.78 }
                if glassOrbPos.x > maxX { glassOrbPos.x = maxX; glassOrbVel.x = -abs(glassOrbVel.x) * 0.78 }
                if glassOrbPos.y < -maxY { glassOrbPos.y = -maxY; glassOrbVel.y = abs(glassOrbVel.y) * 0.78 }
                if glassOrbPos.y > maxY { glassOrbPos.y = maxY; glassOrbVel.y = -abs(glassOrbVel.y) * 0.78 }
                active = true
            }
        case .reflow:
            if eraProgress < AppleUIEra.identityThreshold {
                reflowOrbSpin = (reflowOrbSpin + dt * 1.35).truncatingRemainder(dividingBy: Float.pi * 2.0)
                active = true
            }
            let dragging: Bool = if case .orbDrag = touchAxis { true } else { false }
            if reflowStageRect.width > 100 && !dragging && (reflowAutoDrift || length(reflowOrbVel) > 5.0) {
                reflowOrbCenter += reflowOrbVel * dt
                if !reflowAutoDrift { reflowOrbVel *= expf(-2.4 * dt) }
                let minX = Float(reflowStageRect.minX) + reflowOrbR + 8
                let maxX = max(minX + 10, Float(reflowStageRect.maxX) - reflowOrbR - 8)
                let minY = Float(reflowStageRect.minY) + reflowOrbR + 8
                let maxY = max(minY + 10, Float(reflowStageRect.maxY) - reflowOrbR - 8)
                if reflowOrbCenter.x < minX { reflowOrbCenter.x = minX; reflowOrbVel.x = abs(reflowOrbVel.x) * (reflowAutoDrift ? 1 : 0.76) }
                if reflowOrbCenter.x > maxX { reflowOrbCenter.x = maxX; reflowOrbVel.x = -abs(reflowOrbVel.x) * (reflowAutoDrift ? 1 : 0.76) }
                if reflowOrbCenter.y < minY { reflowOrbCenter.y = minY; reflowOrbVel.y = abs(reflowOrbVel.y) * (reflowAutoDrift ? 1 : 0.76) }
                if reflowOrbCenter.y > maxY { reflowOrbCenter.y = maxY; reflowOrbVel.y = -abs(reflowOrbVel.y) * (reflowAutoDrift ? 1 : 0.76) }
                active = true
            }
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
        ctx.addRect(rect.offsetBy(dx: 0, dy: 1.0), radiusPt: cr, fill: SIMD4(1, 1, 1, isIOS6 && !isLightMode ? 0.14 : 0.32), clipPt: clipPt, layer: layer, bypassEraMorph: true)
        // Lower base gradient
        ctx.addRect(rect, radiusPt: cr, fill: midBotCol, fillBottom: botCol, border: borderCol, borderWidthPt: 1.0, clipPt: clipPt, layer: layer, bypassEraMorph: true)
        // Upper glossy reflection half (hard 50% split on 2007, slightly softer on iOS 6)
        let upperH = rect.height * (isIOS6 ? 0.52 : 0.49)
        let rawUpperClip = CGRect(x: rect.minX + 0.75, y: rect.minY + 0.75, width: max(1, rect.width - 1.5), height: max(1, upperH - 0.75))
        let upperClip = clipPt.map { rawUpperClip.intersection($0) } ?? rawUpperClip
        if !upperClip.isNull && !upperClip.isEmpty {
            ctx.addRect(rect.insetBy(dx: 0.75, dy: 0.75), radiusPt: max(0, cr - 0.75), fill: topCol, fillBottom: midTopCol, clipPt: upperClip, layer: layer, bypassEraMorph: true)
        }
        // Crisp 1px top inner specular glint
        ctx.addRect(CGRect(x: rect.minX + 2, y: rect.minY + 1.0, width: max(1, rect.width - 4), height: 1.0), fill: SIMD4(1, 1, 1, 0.24), clipPt: clipPt, layer: layer, bypassEraMorph: true)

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
        modernStyle: ButtonStyle? = nil,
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
                isLightMode: ctx.isLightMode,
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
            let tintFg = ctx.isLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.24, 0.68, 1.0, 1.0)
            let activeFill = SIMD4<Float>(0.0, 0.365, 0.796, 1.0)
            let fill = isActive ? activeFill : (ctx.isLightMode ? SIMD4<Float>(1, 1, 1, 0.94) : SIMD4<Float>(0.13, 0.135, 0.155, 0.94))
            let fg = isActive ? SIMD4<Float>(1, 1, 1, 1) : tintFg
            let borderCol = isActive ? activeFill : tintFg
            let cr: Float = min(radiusPt, 6.0)
            ctx.addRect(rect, radiusPt: cr, fill: fill, border: borderCol, borderWidthPt: 1.0, clipPt: clipPt, layer: layer, bypassEraMorph: true)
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
            let st: ButtonStyle = modernStyle ?? (isActive ? .accent : .glass)
            if isActive || st == .accent || st == .primary {
                // Calibrated accessible Liquid Glass primary/accent pill (>= 6.2:1 white text contrast in both Dark & Light!)
                let topFill = isHovered ? SIMD4<Float>(0.02, 0.42, 0.88, 1.0) : SIMD4<Float>(0.0, 0.36, 0.80, 1.0)
                let botFill = isHovered ? SIMD4<Float>(0.01, 0.35, 0.78, 1.0) : SIMD4<Float>(0.0, 0.31, 0.73, 1.0)
                let cr = min(radiusPt, Float(rect.height * 0.5))
                ctx.addSoftShadow(rect, radiusPt: cr, sigmaPt: 8, offsetYPt: 3, color: SIMD4(0, 0, 0, ctx.isLightMode ? 0.14 : 0.34), clipPt: clipPt, layer: layer)
                ctx.addRect(rect, radiusPt: cr, fill: topFill, fillBottom: botFill, border: SIMD4(1, 1, 1, 0.22), borderWidthPt: 0.5, continuous: true, clipPt: clipPt, layer: layer, bypassEraMorph: true)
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
            ctx.button(id: id, rect: rect, label: label, symbol: symbol, style: st, isSelected: isActive, isHovered: isHovered, accessibilityLabel: accessibilityLabel, fontSizePt: fontSizePt, radiusPt: radiusPt, clipPt: clipPt, layer: layer, zOrder: zOrder)
            return
        }
        // 1984 System 1 & 2001 OS X Aqua: crisp high-contrast historical buttons
        if chrome == .aqua2001 && isActive {
            // Deepened sapphire Aqua pill (>= 6.2:1 white text contrast without lower cyan blowout!)
            let cr = min(radiusPt, Float(rect.height * 0.5))
            ctx.addSoftShadow(rect, radiusPt: cr, sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0.02, 0.16, 0.44, 0.28), clipPt: clipPt, layer: layer)
            ctx.addRect(rect, radiusPt: cr, fill: SIMD4(0.03, 0.26, 0.66, 1.0), fillBottom: SIMD4(0.04, 0.32, 0.74, 1.0), border: SIMD4(0.02, 0.16, 0.46, 0.95), borderWidthPt: 0.75, clipPt: clipPt, layer: layer, bypassEraMorph: true)
            let rawSheen = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: max(1, rect.width - 2), height: max(1, rect.height * 0.44))
            let sheenClip = clipPt.map { rawSheen.intersection($0) } ?? rawSheen
            if !sheenClip.isNull && !sheenClip.isEmpty {
                ctx.addRect(rect.insetBy(dx: 1, dy: 1), radiusPt: max(0, cr - 1), fill: SIMD4(1, 1, 1, 0.22), fillBottom: SIMD4(1, 1, 1, 0.03), clipPt: sheenClip, layer: layer, bypassEraMorph: true)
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
        let st: ButtonStyle = isActive ? .primary : .subtle
        ctx.button(id: id, rect: rect, label: label, symbol: symbol, style: st, isSelected: isActive, isHovered: isHovered, accessibilityLabel: accessibilityLabel, fontSizePt: fontSizePt, radiusPt: radiusPt, clipPt: clipPt, layer: layer, zOrder: zOrder)
    }

    /// Era-authentic 2-segment submode control matching all 6 Apple UI eras (1984 -> 2026) with WCAG AA contrast.
    private func drawEraSegmentedControl(
        ctx: RenderContext,
        rect: CGRect,
        segments: [(id: String, label: String)],
        selectedIndex: Int,
        pressedID: String?,
        layer: RenderLayer = .glassChrome,
        zOrder: Int = 98
    ) {
        guard segments.count == 2 else { return }
        let chrome = Self.chromeEra(for: displayEraProgress)
        let segW = rect.width * 0.5
        let r0 = CGRect(x: rect.minX, y: rect.minY, width: segW, height: rect.height)
        let r1 = CGRect(x: rect.minX + segW, y: rect.minY, width: rect.width - segW, height: rect.height)
        let rects = [r0, r1]

        if chrome == .mac1984 {
            ctx.addRect(rect, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.25, layer: layer, bypassEraMorph: true)
            for (idx, seg) in segments.enumerated() {
                let r = rects[idx]
                let isSel = (idx == selectedIndex)
                if isSel {
                    ctx.addRect(r, radiusPt: 0, fill: SIMD4(0, 0, 0, 1), layer: layer, bypassEraMorph: true)
                }
                let tw = Float(ctx.atlas.measureWidth(text: seg.label, role: isSel ? .bold : .medium, sizePt: 11.0))
                ctx.drawText(seg.label, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY - 6.8), role: isSel ? .bold : .medium, sizePt: 11.0, color: isSel ? SIMD4(1, 1, 1, 1) : SIMD4(0, 0, 0, 1), clipPt: r, layer: layer)
                ctx.registerHit(HitRegion(id: seg.id, rectPt: r, zOrder: zOrder, role: .tab, label: seg.label, isSelected: isSel))
            }
            ctx.addRect(CGRect(x: r0.maxX - 0.5, y: rect.minY, width: 1.0, height: rect.height), fill: SIMD4(0, 0, 0, 1), layer: layer, bypassEraMorph: true)
            return
        }

        if chrome == .iphoneOS1 || chrome == .ios6 {
            for (idx, seg) in segments.enumerated() {
                let r = rects[idx].insetBy(dx: 1.5, dy: 0)
                drawGlossyBarButton(ctx: ctx, id: seg.id, rect: r, label: seg.label, symbol: nil, isAccent: idx == selectedIndex, isHovered: pressedID == seg.id, isIOS6: chrome == .ios6, isLightMode: ctx.isLightMode, fontSizePt: 11.0, layer: layer, zOrder: zOrder)
            }
            return
        }

        if chrome == .ios7 {
            let tintFg = ctx.isLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.24, 0.68, 1.0, 1.0)
            let activeFill = SIMD4<Float>(0.0, 0.365, 0.796, 1.0)
            let bgFill = ctx.isLightMode ? SIMD4<Float>(1, 1, 1, 0.94) : SIMD4<Float>(0.12, 0.125, 0.145, 0.94)
            ctx.addRect(rect, radiusPt: 6.0, fill: bgFill, border: tintFg, borderWidthPt: 1.0, layer: layer, bypassEraMorph: true)
            for (idx, seg) in segments.enumerated() {
                let r = rects[idx]
                let isSel = (idx == selectedIndex)
                if isSel {
                    ctx.addRect(r.insetBy(dx: 0.5, dy: 0.5), radiusPt: 5.0, fill: activeFill, layer: layer, bypassEraMorph: true)
                }
                let tw = Float(ctx.atlas.measureWidth(text: seg.label, role: isSel ? .semibold : .medium, sizePt: 11.0))
                ctx.drawText(seg.label, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY - 6.8), role: isSel ? .semibold : .medium, sizePt: 11.0, color: isSel ? SIMD4(1, 1, 1, 1) : tintFg, clipPt: r, layer: layer)
                ctx.registerHit(HitRegion(id: seg.id, rectPt: r, zOrder: zOrder, role: .tab, label: seg.label, isSelected: isSel))
            }
            return
        }

        if chrome == .aqua2001 {
            let cr = Float(rect.height * 0.5)
            ctx.addRect(rect, radiusPt: cr, fill: SIMD4(0.95, 0.96, 0.98, 0.98), border: SIMD4(0.58, 0.66, 0.76, 0.95), borderWidthPt: 0.85, layer: layer, bypassEraMorph: true)
            for (idx, seg) in segments.enumerated() {
                let r = rects[idx].insetBy(dx: 2, dy: 2)
                let isSel = (idx == selectedIndex)
                if isSel {
                    let icr = Float(r.height * 0.5)
                    ctx.addRect(r, radiusPt: icr, fill: SIMD4(0.03, 0.26, 0.66, 1.0), fillBottom: SIMD4(0.04, 0.32, 0.74, 1.0), border: SIMD4(0.02, 0.16, 0.46, 0.95), borderWidthPt: 0.75, layer: layer, bypassEraMorph: true)
                }
                let tw = Float(ctx.atlas.measureWidth(text: seg.label, role: isSel ? .semibold : .medium, sizePt: 11.0))
                ctx.drawText(seg.label, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY - 6.8), role: isSel ? .semibold : .medium, sizePt: 11.0, color: isSel ? SIMD4(1, 1, 1, 1) : SIMD4(0.08, 0.14, 0.24, 0.98), clipPt: r, layer: layer)
                ctx.registerHit(HitRegion(id: seg.id, rectPt: rects[idx], zOrder: zOrder, role: .tab, label: seg.label, isSelected: isSel))
            }
            return
        }

        // 2026 Liquid Glass floating segmented capsule (calibrated >= 5:1 active-pill vs track contrast in BOTH Dark & Light!)
        let cr = Float(rect.height * 0.5)
        let trackFill = ctx.isLightMode ? SIMD4<Float>(0.88, 0.89, 0.92, 0.94) : SIMD4<Float>(0.11, 0.12, 0.145, 0.96)
        let trackBord = ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.14) : SIMD4<Float>(1, 1, 1, 0.18)
        ctx.addRect(rect, radiusPt: cr, fill: trackFill, border: trackBord, borderWidthPt: 0.75, continuous: true, layer: layer, bypassEraMorph: true)
        for (idx, seg) in segments.enumerated() {
            let r = rects[idx].insetBy(dx: 2, dy: 2)
            let isSel = (idx == selectedIndex)
            if isSel {
                if ctx.isLightMode {
                    // Accessible sapphire pill (~5.1:1 vs light track, ~6.4:1 white text contrast!)
                    ctx.addSoftShadow(r, radiusPt: Float(r.height * 0.5), sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.14), layer: layer)
                    ctx.addRect(r, radiusPt: Float(r.height * 0.5), fill: SIMD4(0.0, 0.36, 0.80, 1.0), fillBottom: SIMD4(0.0, 0.30, 0.72, 1.0), border: SIMD4(1, 1, 1, 0.22), borderWidthPt: 0.5, continuous: true, layer: layer, bypassEraMorph: true)
                } else {
                    // Crisp luminous alabaster pill in Dark Mode (~13.5:1 vs dark track, ~15.5:1 deep-ink text contrast!)
                    ctx.addSoftShadow(r, radiusPt: Float(r.height * 0.5), sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0, 0, 0, 0.36), layer: layer)
                    ctx.addRect(r, radiusPt: Float(r.height * 0.5), fill: SIMD4(0.94, 0.955, 0.985, 1.0), fillBottom: SIMD4(0.87, 0.895, 0.945, 1.0), border: SIMD4(1, 1, 1, 0.65), borderWidthPt: 0.5, continuous: true, layer: layer, bypassEraMorph: true)
                }
            }
            let fg: SIMD4<Float> = isSel
                ? (ctx.isLightMode ? SIMD4(1, 1, 1, 0.99) : SIMD4(0.04, 0.05, 0.08, 0.99))
                : (ctx.isLightMode ? SIMD4(0.14, 0.16, 0.21, 0.98) : SIMD4(0.84, 0.86, 0.92, 0.98))
            let tw = Float(ctx.atlas.measureWidth(text: seg.label, role: isSel ? .semibold : .medium, sizePt: 11.0))
            ctx.drawText(seg.label, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY - 6.8), role: isSel ? .semibold : .medium, sizePt: 11.0, color: fg, clipPt: r, layer: layer)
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

        ctx.backdrop.style = BackdropStyle.contours.rawValue
        ctx.backdrop.intensity = 0.48

        let chrome = Self.chromeEra(for: effEra)
        let isFloatingModern = (chrome == .liquidGlass2026)
        let isIOS1 = (chrome == .iphoneOS1)
        let isIOS6 = (chrome == .ios6)
        let isIOS7 = (chrome == .ios7)
        let isEdgeIOS = isIOS1 || isIOS6 || isIOS7
        let is1984 = (chrome == .mac1984)
        let is2001 = (chrome == .aqua2001)

        let topSafe = max(safeArea.top, 20)
        let botSafe = max(safeArea.bottom, 16)
        let headerY: CGFloat = isEdgeIOS ? topSafe : (topSafe + 6)
        let contentTop: CGFloat = isEdgeIOS ? (topSafe + 48) : (headerY + 46)
        lastContentTop = contentTop

        let tabBarH: CGFloat = isEdgeIOS ? (isIOS7 ? 50 : 52) : 58
        let tabBarRect: CGRect = isEdgeIOS
            ? CGRect(x: 0, y: viewportPt.height - botSafe - tabBarH, width: viewportPt.width, height: tabBarH + botSafe)
            : CGRect(x: 18, y: viewportPt.height - botSafe - tabBarH - 6, width: max(220, viewportPt.width - 36), height: tabBarH)
        let eraBarH: CGFloat = 44
        let eraBarRect: CGRect = isEdgeIOS
            ? CGRect(x: 0, y: tabBarRect.minY - eraBarH, width: viewportPt.width, height: eraBarH)
            : CGRect(x: 18, y: tabBarRect.minY - eraBarH - 8, width: max(220, viewportPt.width - 36), height: eraBarH)
        lastEraBarRect = eraBarRect
        lastTabBarRect = tabBarRect
        let contentBottom: CGFloat = eraBarRect.minY - (isEdgeIOS ? 4 : 8)
        let contentRect = CGRect(x: 0, y: contentTop, width: viewportPt.width, height: max(40, contentBottom - contentTop))

        switch activeTab {
        case .lists:
            switch listsSubmode {
            case .stream:
                buildStreamTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            case .swipe:
                buildSwipeTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            }
        case .grid:
            switch gridSubmode {
            case .calendar:
                buildCalendarTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
            case .gallery:
                buildGridTab(ctx: ctx, rect: contentRect, viewport: viewportPt, topSafe: topSafe, pressedID: pressedID)
            }
        case .glass:
            buildGlassTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
        case .reflow:
            buildReflowTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
        }

        let m = canvasView?.lastMetrics ?? PerfMetrics()
        let isIdle = canvasView?.isIdleSuspended ?? false
        let fps = canvasView?.currentFPS ?? 0
        let hudStr = (isIdle || fps < 5.0)
            ? "1 UIView · 0 Hz Idle"
            : String(format: "1 UIView · %.0f fps · %.1f ms", fps, m.gpuExecMs)
        let hudW = Float(ctx.atlas.measureWidth(text: hudStr, role: .monoMedium, sizePt: 10.5))

        // MARK: Top Navigation / Status Chrome
        let gp = GlyphVibrancy.glassPrimary(isLightMode: isLightMode)
        let eraInfo = AppleUIEra.nearest(to: effEra)

        if isIOS1 || isIOS6 {
            // 2007 iPhone OS 1 & 2012 iOS 6: Authentic edge-to-edge Status Bar + Glossy Blue-Slate / Smoked UINavigationBar!
            let statusRect = CGRect(x: 0, y: 0, width: viewportPt.width, height: topSafe)
            let navRect = CGRect(x: 0, y: topSafe, width: viewportPt.width, height: 44)
            let stTop: SIMD4<Float> = isIOS1
                ? SIMD4(0.115, 0.120, 0.132, 1)
                : (isLightMode ? SIMD4(0.155, 0.235, 0.345, 1) : SIMD4(0.095, 0.105, 0.125, 1))
            let stBot: SIMD4<Float> = isIOS1
                ? SIMD4(0.015, 0.015, 0.020, 1)
                : (isLightMode ? SIMD4(0.095, 0.155, 0.245, 1) : SIMD4(0.045, 0.052, 0.065, 1))
            ctx.addRect(statusRect, fill: stTop, fillBottom: stBot, layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: 0, y: topSafe - 1, width: viewportPt.width, height: 1), fill: SIMD4(0, 0, 0, 0.88), layer: .glassChrome, bypassEraMorph: true)

            // Soft drop shadow beneath UINavigationBar onto pinstripe/linen canvas
            ctx.addRect(CGRect(x: 0, y: navRect.maxY, width: viewportPt.width, height: 4), fill: SIMD4(0, 0, 0, 0.24), fillBottom: SIMD4(0, 0, 0, 0.0), layer: .glassChrome, bypassEraMorph: true)

            if isIOS1 {
                // Iconic 2007 iPhone OS 1 50/50 hard-split glossy blue-slate UINavigationBar (>= 5.2:1 white HUD & title contrast across upper gloss!)
                let halfH: CGFloat = 21.5
                ctx.addRect(CGRect(x: 0, y: navRect.minY, width: navRect.width, height: halfH), fill: SIMD4(0.325, 0.420, 0.545, 1), fillBottom: SIMD4(0.245, 0.345, 0.475, 1), layer: .glassChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: 0, y: navRect.minY + halfH, width: navRect.width, height: navRect.height - halfH), fill: SIMD4(0.185, 0.285, 0.415, 1), fillBottom: SIMD4(0.145, 0.235, 0.360, 1), layer: .glassChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: 0, y: navRect.minY, width: navRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.34), layer: .glassChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: 0, y: navRect.maxY - 1.0, width: navRect.width, height: 1.0), fill: SIMD4(0.095, 0.135, 0.195, 1.0), layer: .glassChrome, bypassEraMorph: true)
            } else if isLightMode {
                // Authentic 2012 iOS 6 Light: curved top-half glass reflection arc via ios6GlossShade on royal steel-blue (>= 5.2:1 white HUD contrast!)
                ctx.addLiquidGlass(navRect, radiusPt: 0, tint: SIMD4(0.145, 0.265, 0.435, 0.98), border: .zero, borderWidthPt: 0, layer: .glassChrome)
                ctx.addRect(CGRect(x: 0, y: navRect.minY, width: navRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.32), layer: .glassChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: 0, y: navRect.maxY - 1.0, width: navRect.width, height: 1.0), fill: SIMD4(0.105, 0.175, 0.280, 1.0), layer: .glassChrome, bypassEraMorph: true)
            } else {
                // Authentic 2012 iOS 6 Dark: curved-gloss smoked obsidian-chrome UINavigationBar
                ctx.addLiquidGlass(navRect, radiusPt: 0, tint: SIMD4(0.145, 0.165, 0.204, 0.98), border: .zero, borderWidthPt: 0, layer: .glassChrome)
                ctx.addRect(CGRect(x: 0, y: navRect.minY, width: navRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.18), layer: .glassChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: 0, y: navRect.maxY - 1.0, width: navRect.width, height: 1.0), fill: SIMD4(0.0, 0.0, 0.0, 1.0), layer: .glassChrome, bypassEraMorph: true)
            }

            let markRect = CGRect(x: 12, y: navRect.midY - 10, width: 20, height: 20)
            drawMonolithMark(ctx: ctx, rect: markRect, fallbackColor: SIMD4(1, 1, 1, 0.96), layer: .glassChrome)
            let emboss = SIMD4<Float>(0, 0, 0, 0.64)
            ctx.drawText("ZeroKit", xPt: Float(markRect.maxX + 7), yPt: Float(navRect.midY - 9.0) - 0.9, role: .bold, sizePt: 15.0, color: emboss, layer: .glassChrome)
            ctx.drawText("ZeroKit", xPt: Float(markRect.maxX + 7), yPt: Float(navRect.midY - 9.0), role: .bold, sizePt: 15.0, color: SIMD4(1, 1, 1, 1.0), layer: .glassChrome)

            let themeBtn = CGRect(x: navRect.maxX - 44, y: navRect.midY - 14, width: 32, height: 28)
            ctx.drawText(hudStr, xPt: Float(themeBtn.minX - 10) - hudW, yPt: Float(navRect.midY - 6.5) - 0.8, role: .monoMedium, sizePt: 10.5, color: SIMD4(0, 0, 0, 0.62), layer: .glassChrome)
            ctx.drawText(hudStr, xPt: Float(themeBtn.minX - 10) - hudW, yPt: Float(navRect.midY - 6.5), role: .monoMedium, sizePt: 10.5, color: SIMD4(1, 1, 1, 0.98), layer: .glassChrome)
            drawGlossyBarButton(ctx: ctx, id: "ios_toggle_theme", rect: themeBtn, label: "", symbol: isLightMode ? "moon.fill" : "sun.max.fill", isAccent: false, isHovered: pressedID == "ios_toggle_theme", isIOS6: isIOS6, isLightMode: isLightMode, fontSizePt: 12.0, layer: .glassChrome, zOrder: 120, accessibilityLabel: "Toggle Appearance")
        } else if isIOS7 {
            // 2014 iOS 7 / iOS 8: Edge-to-edge ultra-clean flat frosted translucent UINavigationBar + 0.5pt bottom hairline (ZERO 4-sided outline!)
            let fullNav = CGRect(x: 0, y: 0, width: viewportPt.width, height: topSafe + 44)
            let navTint = isLightMode ? SIMD4<Float>(0.969, 0.969, 0.973, 0.86) : SIMD4<Float>(0.110, 0.110, 0.118, 0.88)
            let hairline = isLightMode ? SIMD4<Float>(0.784, 0.780, 0.800, 1.0) : SIMD4<Float>(0.220, 0.220, 0.228, 1.0)
            ctx.addLiquidGlass(fullNav, radiusPt: 0, tint: navTint, border: .zero, borderWidthPt: 0, layer: .glassChrome)
            ctx.addRect(CGRect(x: 0, y: fullNav.maxY - 0.5, width: fullNav.width, height: 0.5), fill: hairline, layer: .glassChrome, bypassEraMorph: true)

            let navRow = CGRect(x: 0, y: topSafe, width: viewportPt.width, height: 44)
            let markRect = CGRect(x: 14, y: navRow.midY - 9.5, width: 19, height: 19)
            let blue7 = isLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.16, 0.60, 1.0, 1.0)
            let titleCol = isLightMode ? SIMD4<Float>(0.0, 0.0, 0.0, 0.96) : SIMD4<Float>(1.0, 1.0, 1.0, 0.96)
            let hudCol = isLightMode ? SIMD4<Float>(0.34, 0.34, 0.38, 0.96) : SIMD4<Float>(0.72, 0.72, 0.76, 0.96)
            drawMonolithMark(ctx: ctx, rect: markRect, fallbackColor: blue7, layer: .glassChrome)
            ctx.drawText("ZeroKit", xPt: Float(markRect.maxX + 7), yPt: Float(navRow.midY - 8.5), role: .semibold, sizePt: 15.0, color: titleCol, layer: .glassChrome)

            let themeBtn = CGRect(x: navRow.maxX - 42, y: navRow.midY - 15, width: 30, height: 30)
            ctx.drawText(hudStr, xPt: Float(themeBtn.minX - 8) - hudW, yPt: Float(navRow.midY - 6.5), role: .monoMedium, sizePt: 10.5, color: hudCol, layer: .glassChrome)
            ctx.drawSymbol(isLightMode ? "moon.fill" : "sun.max.fill", centerXPt: Float(themeBtn.midX), centerYPt: Float(themeBtn.midY), pointSize: 15.0, role: .regular, color: blue7, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: "ios_toggle_theme", rectPt: themeBtn, zOrder: 120, role: .button, label: "Toggle Appearance"))
        } else {
            // 1984 System 1, 2001 OS X Aqua, and 2026 Liquid Glass (including smooth 4.5 -> 5.0 transition!) floating status pill
            let topBarRect = CGRect(x: 16, y: headerY, width: viewportPt.width - 32, height: 38)
            ctx.addSoftShadow(topBarRect, radiusPt: 19, sigmaPt: 14, offsetYPt: 5, color: SIMD4(0, 0, 0, ctx.palette.isLight ? 0.10 : 0.34), layer: .glassChrome)
            ctx.addLiquidGlass(topBarRect, radiusPt: 19, layer: .glassChrome)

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
            let themeBtn = CGRect(x: topBarRect.maxX - 34, y: topBarRect.minY + 4, width: 30, height: 30)
            ctx.button(id: "ios_toggle_theme", rect: themeBtn, label: "", symbol: isLightMode ? "moon.fill" : "sun.max.fill", style: .subtle, isHovered: pressedID == "ios_toggle_theme", accessibilityLabel: "Toggle Appearance", fontSizePt: 12.5, radiusPt: 15, layer: .glassChrome, zOrder: 120)
        }

        // MARK: 40-Year Apple UI Era Time-Slider (FIXED horizontal coordinate system across ALL 6 eras — zero drag jump!)
        let eFrac = CGFloat(max(0, min(1, effEra / AppleUIEra.maxProgress)))
        let innerLeftX: CGFloat = 18
        let innerRightX: CGFloat = max(innerLeftX + 220, viewportPt.width - 18)
        let yrBadgeW: CGFloat = 66
        let yrX = innerRightX - yrBadgeW - 10
        let tourBtn = CGRect(x: innerLeftX + 7, y: eraBarRect.minY + 7, width: 30, height: 30)
        let tMinX = tourBtn.maxX + 16
        let tMaxX = yrX - 20
        let tW = max(84, tMaxX - tMinX)
        let trackH: CGFloat = isIOS7 ? 2.5 : 5.0
        let trackR = CGRect(x: tMinX, y: eraBarRect.minY + (isIOS7 ? 13 : 12), width: tW, height: trackH)
        eraTrackRect = trackR
        let eKnobX = trackR.minX + eFrac * tW

        // Register high-zOrder chrome blockers so taps on the floating scrubber / tab bar NEVER fall through to underlying Grid cards!
        ctx.registerHit(HitRegion(id: "ios_era_bar_bg", rectPt: eraBarRect, zOrder: 129, role: .group, label: "Era Timeline Bar"))
        ctx.registerHit(HitRegion(id: "ios_era_track", rectPt: trackR.insetBy(dx: -14, dy: -14), zOrder: 130, role: .slider, label: "Apple UI Era Scrubber"))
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
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY, width: eraBarRect.width, height: halfH), fill: barTop, fillBottom: barMidT, layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY + halfH, width: eraBarRect.width, height: eraBarRect.height - halfH), fill: barMidB, fillBottom: barBot, layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY, width: eraBarRect.width, height: 1.0), fill: SIMD4(0.08, 0.11, 0.15, 0.95), layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY + 1.0, width: eraBarRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.26), layer: .glassChrome, bypassEraMorph: true)

            drawGlossyBarButton(ctx: ctx, id: "ios_era_tour", rect: tourBtn, label: "", symbol: eraTour.isRunning ? "stop.fill" : "play.fill", isAccent: eraTour.isRunning, isHovered: pressedID == "ios_era_tour", isIOS6: isIOS6, isLightMode: isLightMode, fontSizePt: 11.0, layer: .glassChrome, zOrder: 132, accessibilityLabel: eraTour.isRunning ? "Stop Era Tour" : "Play 40-Year Era Tour")

            let emb = SIMD4<Float>(0, 0, 0, 0.60)
            ctx.drawText(eraInfo.yearLabel, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 8) - 0.8, role: .bold, sizePt: 11.5, color: emb, layer: .glassChrome)
            ctx.drawText(eraInfo.yearLabel, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 8), role: .bold, sizePt: 11.5, color: SIMD4(1, 1, 1, 0.99), layer: .glassChrome)
            ctx.drawText(eraInfo.shortName, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 23), role: .medium, sizePt: 9.5, color: SIMD4(1, 1, 1, 0.90), maxWidthPt: yrBadgeW, layer: .glassChrome)

            // Recessed UISlider track + bright sapphire fill
            ctx.addRect(trackR.offsetBy(dx: 0, dy: 0.75), radiusPt: 2.5, fill: SIMD4(1, 1, 1, 0.22), layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(trackR, radiusPt: 2.5, fill: SIMD4(0.08, 0.11, 0.15, 0.92), border: SIMD4(0, 0, 0, 0.65), borderWidthPt: 0.75, layer: .glassChrome, specialMaterial: 5.0, bypassEraMorph: true)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(5, tW * eFrac), height: trackH), radiusPt: 2.5, fill: SIMD4(0.32, 0.68, 1.0, 1), fillBottom: SIMD4(0.11, 0.42, 0.88, 1), layer: .glassChrome, bypassEraMorph: true)

            for era in AppleUIEra.allCases {
                let tx = trackR.minX + CGFloat(era.progress / AppleUIEra.maxProgress) * tW
                let isNear = (era == eraInfo)
                ctx.addRect(CGRect(x: tx - 0.75, y: trackR.midY - 3.5, width: 1.5, height: 7), radiusPt: 0.75, fill: isNear ? SIMD4(0.45, 0.78, 1.0, 1) : SIMD4(1, 1, 1, 0.50), layer: .glassChrome, bypassEraMorph: true)
                let yw = Float(ctx.atlas.measureWidth(text: era.yearLabel, role: isNear ? .semibold : .regular, sizePt: 8.5))
                ctx.drawText(era.yearLabel, xPt: Float(tx) - yw * 0.5, yPt: Float(eraBarRect.minY + 25), role: isNear ? .semibold : .regular, sizePt: 8.5, color: isNear ? SIMD4(1, 1, 1, 0.99) : SIMD4(1, 1, 1, 0.80), layer: .glassChrome)
                ctx.registerHit(HitRegion(id: "ios_era_\(era.rawValue)", rectPt: CGRect(x: tx - 18, y: eraBarRect.minY + 22, width: 36, height: 22), zOrder: 131, role: .button, label: era.fullLabel, isSelected: isNear))
            }

            // Iconic 2007 glossy white UISlider orb / 2012 iOS 6 conical brushed-steel metallic dome knob!
            let kD: CGFloat = (eraTouchID != nil) ? 19 : 16
            let eKnobR = CGRect(x: eKnobX - kD * 0.5, y: trackR.midY - kD * 0.5, width: kD, height: kD)
            ctx.addSoftShadow(eKnobR, radiusPt: Float(kD * 0.5), sigmaPt: 2.5, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.45), layer: .glassChrome)
            if isIOS6 {
                ctx.addRect(eKnobR, radiusPt: Float(kD * 0.5), fill: SIMD4(0.88, 0.90, 0.93, 1), border: SIMD4(0.18, 0.22, 0.28, 0.90), borderWidthPt: 0.85, layer: .glassChrome, specialMaterial: 3.0, bypassEraMorph: true)
            } else {
                ctx.addRect(eKnobR, radiusPt: Float(kD * 0.5), fill: SIMD4(1, 1, 1, 1), fillBottom: SIMD4(0.80, 0.83, 0.88, 1), border: SIMD4(0.16, 0.20, 0.27, 0.90), borderWidthPt: 0.85, layer: .glassChrome, bypassEraMorph: true)
            }
        } else if isIOS7 {
            // 2014 iOS 7 flat translucent era bar with 0.5pt top hairline & pure #0064DB / #2997FF flat slider (ZERO 4-sided outline!)
            let barTint = isLightMode ? SIMD4<Float>(0.972, 0.972, 0.976, 0.88) : SIMD4<Float>(0.110, 0.110, 0.118, 0.90)
            let hairline = isLightMode ? SIMD4<Float>(0.784, 0.780, 0.800, 1.0) : SIMD4<Float>(0.220, 0.220, 0.228, 1.0)
            let blue7 = isLightMode ? SIMD4<Float>(0.0, 0.392, 0.859, 1.0) : SIMD4<Float>(0.16, 0.60, 1.0, 1.0)
            let priCol = isLightMode ? SIMD4<Float>(0.0, 0.0, 0.0, 0.96) : SIMD4<Float>(1.0, 1.0, 1.0, 0.96)
            let secCol = isLightMode ? SIMD4<Float>(0.34, 0.34, 0.38, 0.96) : SIMD4<Float>(0.70, 0.70, 0.74, 0.94)

            ctx.addLiquidGlass(eraBarRect, radiusPt: 0, tint: barTint, border: .zero, borderWidthPt: 0, layer: .glassChrome)
            ctx.addRect(CGRect(x: eraBarRect.minX, y: eraBarRect.minY, width: eraBarRect.width, height: 0.5), fill: hairline, layer: .glassChrome, bypassEraMorph: true)

            ctx.drawSymbol(eraTour.isRunning ? "stop.fill" : "play.fill", centerXPt: Float(tourBtn.midX), centerYPt: Float(tourBtn.midY), pointSize: 13.0, role: .medium, color: blue7, layer: .glassChrome)
            ctx.registerHit(HitRegion(id: "ios_era_tour", rectPt: tourBtn, zOrder: 132, role: .button, label: eraTour.isRunning ? "Stop Era Tour" : "Play 40-Year Era Tour", isSelected: eraTour.isRunning))

            ctx.drawText(eraInfo.yearLabel, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 8), role: .semibold, sizePt: 11.5, color: priCol, layer: .glassChrome)
            ctx.drawText(eraInfo.shortName, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 23), role: .regular, sizePt: 9.5, color: secCol, maxWidthPt: yrBadgeW, layer: .glassChrome)

            let trackBg = isLightMode ? SIMD4<Float>(0.76, 0.76, 0.78, 1.0) : SIMD4<Float>(0.28, 0.28, 0.31, 1.0)
            ctx.addRect(trackR, radiusPt: 1.25, fill: trackBg, layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(3, tW * eFrac), height: trackH), radiusPt: 1.25, fill: blue7, layer: .glassChrome, bypassEraMorph: true)

            for era in AppleUIEra.allCases {
                let tx = trackR.minX + CGFloat(era.progress / AppleUIEra.maxProgress) * tW
                let isNear = (era == eraInfo)
                ctx.addRect(CGRect(x: tx - 0.5, y: trackR.midY - 3, width: 1.0, height: 6), fill: isNear ? blue7 : secCol, layer: .glassChrome, bypassEraMorph: true)
                let yw = Float(ctx.atlas.measureWidth(text: era.yearLabel, role: isNear ? .semibold : .regular, sizePt: 8.5))
                ctx.drawText(era.yearLabel, xPt: Float(tx) - yw * 0.5, yPt: Float(eraBarRect.minY + 25), role: isNear ? .semibold : .regular, sizePt: 8.5, color: isNear ? blue7 : secCol, layer: .glassChrome)
                ctx.registerHit(HitRegion(id: "ios_era_\(era.rawValue)", rectPt: CGRect(x: tx - 18, y: eraBarRect.minY + 22, width: 36, height: 22), zOrder: 131, role: .button, label: era.fullLabel, isSelected: isNear))
            }

            let kD: CGFloat = (eraTouchID != nil) ? 19 : 16
            let eKnobR = CGRect(x: eKnobX - kD * 0.5, y: trackR.midY - kD * 0.5, width: kD, height: kD)
            ctx.addSoftShadow(eKnobR, radiusPt: Float(kD * 0.5), sigmaPt: 3.0, offsetYPt: 1.5, color: SIMD4(0, 0, 0, isLightMode ? 0.18 : 0.42), layer: .glassChrome)
            ctx.addRect(eKnobR, radiusPt: Float(kD * 0.5), fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, isLightMode ? 0.14 : 0.35), borderWidthPt: 0.5, layer: .glassChrome, bypassEraMorph: true)
        } else {
            // 1984 System 1, 2001 OS X Aqua, and 2026 Liquid Glass Era Bar (luminance-stabilized interior in 2026 so ticks stay >= 8:1 over bright photography!)
            ctx.addSoftShadow(eraBarRect, radiusPt: 22, sigmaPt: 16, offsetYPt: 6, color: SIMD4(0, 0, 0, ctx.palette.isLight ? 0.12 : 0.36), layer: .glassChrome)
            ctx.addLiquidGlass(eraBarRect, radiusPt: 22, layer: .glassChrome)
            if isFloatingModern {
                let scrimCol = isLightMode ? SIMD4<Float>(0.96, 0.965, 0.98, 0.86) : SIMD4<Float>(0.055, 0.060, 0.080, 0.86)
                ctx.addRect(eraBarRect.insetBy(dx: 1.5, dy: 1.5), radiusPt: 20.5, fill: scrimCol, continuous: true, layer: .glassChrome, bypassEraMorph: true)
            }

            ctx.button(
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
                ctx.registerHit(HitRegion(id: "ios_era_\(era.rawValue)", rectPt: CGRect(x: tx - 18, y: eraBarRect.minY + 22, width: 36, height: 22), zOrder: 131, role: .button, label: era.fullLabel, isSelected: isNear))
            }

            let eKnobW: CGFloat = (eraTouchID != nil) ? 22 : 15
            let eKnobH: CGFloat = (eraTouchID != nil) ? 18 : 15
            let eKnobR = CGRect(x: eKnobX - eKnobW * 0.5, y: trackR.midY - eKnobH * 0.5, width: eKnobW, height: eKnobH)
            if eraTouchID != nil && effEra > 4.5 {
                ctx.addClearGlassLens(eKnobR, radiusPt: Float(eKnobH * 0.5), strength: 1.0, layer: .glassChrome)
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
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY, width: tabBarRect.width, height: glossHalfH), fill: upperTop, fillBottom: upperBot, layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY + glossHalfH, width: tabBarRect.width, height: tabBarRect.height - glossHalfH), fill: lowerTop, fillBottom: lowerBot, layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY, width: tabBarRect.width, height: 1.0), fill: SIMD4(0, 0, 0, 1), layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY + 1.0, width: tabBarRect.width, height: 1.0), fill: SIMD4(1, 1, 1, 0.22), layer: .glassChrome, bypassEraMorph: true)

            let innerPad: CGFloat = 4
            let segW = (tabBarRect.width - innerPad * 2) / tabCount
            let wellX = tabBarRect.minX + innerPad + CGFloat(tabIndicatorSpring.position) * segW + 2
            let activeWell = CGRect(x: wellX, y: tabBarRect.minY + 3.5, width: segW - 4, height: tabBarH - 7)
            ctx.addRect(activeWell, radiusPt: isIOS6 ? 5.0 : 4.0, fill: SIMD4(1, 1, 1, 0.15), fillBottom: SIMD4(1, 1, 1, 0.06), border: SIMD4(1, 1, 1, 0.12), borderWidthPt: 0.75, layer: .glassChrome, bypassEraMorph: true)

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
            ctx.addRect(CGRect(x: 0, y: tabBarRect.minY, width: tabBarRect.width, height: 0.5), fill: hairline, layer: .glassChrome, bypassEraMorph: true)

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
            let tabBarOuterR: Float = is2001 ? 11.0 : 29.0
            ctx.addSoftShadow(tabBarRect, radiusPt: tabBarOuterR, sigmaPt: 20, offsetYPt: 10, color: SIMD4(0, 0, 0, ctx.palette.isLight ? 0.14 : 0.44), layer: .glassChrome)
            ctx.addLiquidGlass(tabBarRect, radiusPt: tabBarOuterR, layer: .glassChrome)
            if isFloatingModern {
                let tabScrim = isLightMode ? SIMD4<Float>(0.96, 0.965, 0.98, 0.86) : SIMD4<Float>(0.055, 0.060, 0.080, 0.86)
                ctx.addRect(tabBarRect.insetBy(dx: 1.5, dy: 1.5), radiusPt: 27.5, fill: tabScrim, continuous: true, layer: .glassChrome, bypassEraMorph: true)
            }

            let innerPad: CGFloat = 5
            let segW = (tabBarRect.width - innerPad * 2) / tabCount
            let rawPillX = tabBarRect.minX + innerPad + CGFloat(tabIndicatorSpring.position) * segW
            let scaleCG = CGFloat(max(1.0, scale))
            let px0 = round(rawPillX * scaleCG) / scaleCG
            let px1 = round((rawPillX + segW) * scaleCG) / scaleCG
            let activePill = CGRect(x: px0, y: tabBarRect.minY + innerPad, width: max(1, px1 - px0), height: tabBarRect.height - innerPad * 2)
            let whiteGlyphClip = is2001
                ? activePill.insetBy(dx: 1.0, dy: 0)
                : activePill.insetBy(dx: 0.5 / scaleCG, dy: 0)
            if is1984 {
                // Crisp 1-bit inverted black active tab in 1984 System 1!
                ctx.addRect(activePill, radiusPt: 0, fill: SIMD4(0, 0, 0, 1), layer: .glassChrome, bypassEraMorph: true)
            } else if is2001 {
                // Controlled curved sapphire Aqua active tab rounded-rect (continuous supercircle matching outer 11pt bar minus 5pt inset = exact concentric 6pt inner!)
                let cr: Float = 6.0
                ctx.addSoftShadow(activePill, radiusPt: cr, sigmaPt: 4, offsetYPt: 1.5, color: SIMD4(0.02, 0.16, 0.44, 0.28), layer: .glassChrome)
                ctx.addRect(activePill, radiusPt: cr, fill: SIMD4(0.03, 0.25, 0.64, 1.0), fillBottom: SIMD4(0.04, 0.31, 0.72, 1.0), border: SIMD4(0.02, 0.16, 0.46, 0.95), borderWidthPt: 0.75, continuous: true, layer: .glassChrome, bypassEraMorph: true)
                let sheenClip = CGRect(x: activePill.minX + 1, y: activePill.minY + 1, width: max(1, activePill.width - 2), height: max(1, activePill.height * 0.44))
                ctx.addRect(activePill.insetBy(dx: 1, dy: 1), radiusPt: max(0, cr - 1), fill: SIMD4(1, 1, 1, 0.22), fillBottom: SIMD4(1, 1, 1, 0.03), continuous: true, clipPt: sheenClip, layer: .glassChrome, bypassEraMorph: true)
            } else {
                let pillFill = isLightMode ? SIMD4<Float>(0, 0, 0, 0.06) : SIMD4<Float>(1, 1, 1, 0.11)
                ctx.addRect(activePill, radiusPt: Float(activePill.height * 0.5), fill: pillFill, continuous: true, layer: .glassChrome, bypassEraMorph: true)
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
            } else {
                // 2026 Liquid Glass: luminance-stabilized >= 6.8:1 selected & >= 9.0:1 inactive labels in BOTH Dark & Light!
                let activeTint = isLightMode ? SIMD4<Float>(0.0, 0.298, 0.722, 1.0) : SIMD4<Float>(0.48, 0.83, 1.0, 1.0)
                let inactiveCol = isLightMode ? SIMD4<Float>(0.21, 0.22, 0.27, 0.98) : SIMD4<Float>(0.80, 0.82, 0.88, 0.98)
                for tab in Tab.allCases {
                    let r = CGRect(x: tabBarRect.minX + innerPad + CGFloat(tab.rawValue) * segW, y: tabBarRect.minY + innerPad, width: segW, height: tabBarRect.height - innerPad * 2)
                    let isSel = (tab == activeTab)
                    let tw = Float(ctx.atlas.measureWidth(text: tab.title, role: isSel ? .semibold : .medium, sizePt: 10.5))
                    let col = isSel ? activeTint : inactiveCol
                    ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 8), pointSize: 16, role: isSel ? .semibold : .medium, color: col, layer: .glassChrome)
                    ctx.drawText(tab.title, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY + 6), role: isSel ? .semibold : .medium, sizePt: 10.5, color: col, layer: .glassChrome)
                    ctx.registerHit(HitRegion(id: "ios_tab_\(tab.rawValue)", rectPt: r, zOrder: 130, role: .tab, label: tab.title, isSelected: isSel))
                }
            }
        }
    }

    // MARK: - Tab 1A: 120 Hz Streaming Agent Transcript (0.0 pt Scroll Anchor Stability)

    private func buildStreamTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padX: CGFloat = 14
        let usableW = max(240, viewport.width - padX * 2)
        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let is1984 = (chrome == .mac1984)
        let isLightCanvas = ctx.palette.isLight

        // Row 1: [ Stream | Swipe ] submode switcher + compact 0.0 pt drift status pill
        let row1Y = rect.minY + 2
        let segW: CGFloat = min(146, max(116, usableW * 0.42))
        let segR = CGRect(x: padX, y: row1Y, width: segW, height: 30)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_lists_sub_stream", "Stream"),
                ("ios_lists_sub_swipe", "Swipe")
            ],
            selectedIndex: 0,
            pressedID: pressedID
        )

        let driftOk = streamLab.maxAnchorDriftPt < 0.5
        let fullStatus = String(format: "%.1f pt drift · %d tok", streamLab.maxAnchorDriftPt, streamLab.totalStreamedTokens)
        let shortStatus = String(format: "%.1f pt drift", streamLab.maxAnchorDriftPt)
        let availStatW = max(72, viewport.width - padX - segR.maxX - 10)
        let fullW = ceil(CGFloat(ctx.atlas.measureWidth(text: fullStatus, role: .monoMedium, sizePt: 10.0))) + 24
        let statusStr = fullW <= availStatW ? fullStatus : shortStatus
        let statusW = min(availStatW, ceil(CGFloat(ctx.atlas.measureWidth(text: statusStr, role: .monoMedium, sizePt: 10.0))) + 24)
        let statR = CGRect(x: viewport.width - padX - statusW, y: row1Y + 2, width: statusW, height: 26)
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
        ctx.addRect(statR, radiusPt: is1984 ? 0 : 13, fill: statFill, border: statBord, borderWidthPt: is1984 ? 1.25 : 0.75, layer: .glassChrome, bypassEraMorph: true)
        ctx.addRect(CGRect(x: statR.minX + 8, y: statR.midY - 3, width: 6, height: 6), radiusPt: is1984 ? 0 : 3, fill: dotCol, layer: .glassChrome, bypassEraMorph: true)
        ctx.drawText(statusStr, xPt: Float(statR.minX + 18), yPt: Float(statR.midY - 5.8), role: .monoMedium, sizePt: 10.0, color: statInk, maxWidthPt: max(20, statR.width - 22), clipPt: statR, layer: .glassChrome)

        // Row 2: Compact playback + speed controls (30pt height, evenly spaced)
        let row2Y = row1Y + 36
        let gap: CGFloat = 5
        let speedW: CGFloat = usableW >= 350 ? 58 : max(46, floor((usableW - 144) / 3.0))
        let speedTotalW = speedW * 3 + gap * 2
        let leftAvail = max(96, usableW - speedTotalW - 8)
        let playW = min(74, floor((leftAvail - gap) * 0.50))
        let replayW = min(74, floor((leftAvail - gap) * 0.50))

        var bx = padX
        drawEraButton(
            ctx: ctx,
            id: "stream_toggle_play",
            rect: CGRect(x: bx, y: row2Y, width: playW, height: 30),
            label: streamLab.isPlaying ? "Pause" : "Play",
            symbol: streamLab.isPlaying ? "pause.fill" : "play.fill",
            isActive: streamLab.isPlaying,
            isHovered: pressedID == "stream_toggle_play",
            fontSizePt: 10.5,
            radiusPt: 15,
            modernStyle: streamLab.isPlaying ? .accent : .glass,
            layer: .glassChrome,
            zOrder: 95
        )
        bx += playW + gap

        drawEraButton(
            ctx: ctx,
            id: "stream_restart",
            rect: CGRect(x: bx, y: row2Y, width: replayW, height: 30),
            label: "Replay",
            symbol: "arrow.counterclockwise",
            isActive: false,
            isHovered: pressedID == "stream_restart",
            fontSizePt: 10.5,
            radiusPt: 15,
            modernStyle: .glass,
            layer: .glassChrome,
            zOrder: 95
        )

        let speeds: [(Float, String, String)] = [
            (1.0, "stream_speed_1x", "200 t/s"),
            (2.0, "stream_speed_2x", "400 t/s"),
            (4.0, "stream_speed_4x", "800 t/s")
        ]
        var sx = viewport.width - padX - speedTotalW
        for (mult, sid, lbl) in speeds {
            let isSel = abs(streamLab.speedMultiplier - mult) < 0.1
            drawEraButton(
                ctx: ctx,
                id: sid,
                rect: CGRect(x: sx, y: row2Y, width: speedW, height: 30),
                label: lbl,
                isActive: isSel,
                isHovered: pressedID == sid,
                fontSizePt: 10.0,
                radiusPt: 15,
                modernStyle: isSel ? .primary : .glass,
                layer: .glassChrome,
                zOrder: 95
            )
            sx += speedW + gap
        }

        // Scrollable 120 Hz Transcript Viewport (strictly bounded above eraBarRect in portrait & landscape!)
        let vpY = row2Y + 36
        let vp = CGRect(x: 0, y: vpY, width: viewport.width, height: max(40, rect.maxY - vpY))
        streamViewportRect = vp
        streamLab.buildCompactMobileScene(ctx: ctx, viewport: vp, eraProgress: effEra, pressedID: pressedID) { [weak self] c, bid, brect, blbl, bsym, bact, bhov, bfs, brad, bclip, blayer, bz in
            self?.drawEraButton(ctx: c, id: bid, rect: brect, label: blbl, symbol: bsym, isActive: bact, isHovered: bhov, fontSizePt: bfs, radiusPt: brad, modernStyle: bact ? .accent : .glass, clipPt: bclip, layer: blayer, zOrder: bz)
        }
    }

    // MARK: - Tab 1B: iOS Swipe Actions Inbox

    private func buildSwipeTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padX: CGFloat = 14
        let colW = viewport.width - padX * 2
        let row1Y = rect.minY + 2

        let segR = CGRect(x: padX, y: row1Y, width: 146, height: 28)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_lists_sub_stream", "Stream"),
                ("ios_lists_sub_swipe", "Swipe")
            ],
            selectedIndex: 1,
            pressedID: pressedID
        )

        let dismissedCount = swipeRows.filter(\.isDismissed).count
        let resetLabel = dismissedCount > 0 ? "Reset (\(dismissedCount))" : "Reset"
        let resetW = max(78, ceil(CGFloat(ctx.atlas.measureWidth(text: resetLabel, role: .semibold, sizePt: 11.5))) + 38)
        drawEraButton(ctx: ctx, id: "ios_swipe_reset", rect: CGRect(x: viewport.width - padX - resetW, y: row1Y, width: resetW, height: 28), label: resetLabel, symbol: "arrow.counterclockwise", isActive: dismissedCount > 0, isHovered: pressedID == "ios_swipe_reset", fontSizePt: 11.5, radiusPt: 14, modernStyle: dismissedCount > 0 ? .accent : .glass, layer: .glassChrome, zOrder: 90)
        ctx.drawText("Swipe right to Pin · left to Snooze / Delete", xPt: Float(padX + 2), yPt: Float(row1Y + 34), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: colW - 4)

        let effEra = displayEraProgress
        let chrome = Self.chromeEra(for: effEra)
        let isModernChrome = (chrome == .liquidGlass2026)
        let is1984 = (chrome == .mac1984)
        let is2001 = (chrome == .aqua2001)
        let isIOS1 = (chrome == .iphoneOS1)
        let isIOS6 = (chrome == .ios6)
        let isIOS7 = (chrome == .ios7)

        let listTop = row1Y + 54
        let listPadX: CGFloat = isIOS7 ? 0 : padX
        let listW: CGFloat = isIOS7 ? viewport.width : colW
        let listClip = CGRect(x: listPadX, y: listTop, width: listW, height: max(40, rect.maxY - listTop))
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
            cardFill = ctx.isLightMode ? SIMD4<Float>(1, 1, 1, 0.96) : SIMD4<Float>(0.155, 0.158, 0.168, 0.98)
            cardBorder = ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.08)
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
            cardFill = ctx.isLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.145, 0.160, 0.192, 1.0)
            cardBorder = ctx.isLightMode ? SIMD4(0.66, 0.70, 0.75, 1.0) : SIMD4(0.05, 0.06, 0.08, 0.95)
            cardRadius = 10
            cardBorderW = 1.0
            bypassCardEra = true
        } else if isIOS7 {
            // Authentic 2014 iOS 7 flat full-width grouped cells separated by 0.5pt hairlines!
            cardFill = ctx.isLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.110, 0.110, 0.118, 1.0)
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
                    ctx.addRect(pillRect, radiusPt: cr, fill: blueAction, opacity: alpha, continuous: isModernChrome, clipPt: rowClip, bypassEraMorph: !is1984)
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
                        ctx.addRect(snRect, radiusPt: is1984 ? 0 : Float(min(14.0, min(totalReveal, h) * 0.5)), fill: orangeAction, opacity: alpha, continuous: isModernChrome, clipPt: rowClip, bypassEraMorph: !is1984)
                    } else {
                        let snoozeShare = max(0, 1 - morph)
                        let gapB = min(6.0, totalReveal * 0.18) * snoozeShare
                        let snW = max(0, (totalReveal - gapB) * 0.48 * snoozeShare)
                        let delW = max(0, totalReveal - snW - gapB)
                        if snW > 1.0 && snoozeShare > 0.01 {
                            let snRect = CGRect(x: slotRect.maxX - totalReveal, y: slotRect.minY, width: snW, height: h)
                            let snA = alpha * Float(snoozeShare)
                            let clip = snRect.intersection(rowClip)
                            ctx.addRect(snRect, radiusPt: is1984 ? 0 : Float(min(14.0, min(snW, h) * 0.5)), fill: orangeAction, opacity: snA, continuous: isModernChrome, clipPt: rowClip, bypassEraMorph: !is1984)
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
                            ctx.addRect(delRect, radiusPt: is1984 ? 0 : Float(min(14.0, min(delW, h) * 0.5)), fill: redAction, opacity: alpha, continuous: isModernChrome, clipPt: rowClip, bypassEraMorph: !is1984)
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
                if (isIOS1 || (isIOS6 && ctx.isLightMode)) && rowAlpha > 0.1 {
                    // Authentic 1px white bottom emboss etch beneath grouped iPhone cards
                    ctx.addRect(fgRect.offsetBy(dx: 0, dy: 1.0), radiusPt: cardRadius, fill: SIMD4(1, 1, 1, 0.65), opacity: rowAlpha, clipPt: listClip, bypassEraMorph: true)
                }
                ctx.addRect(fgRect, radiusPt: cardRadius, fill: cardFill, fillBottom: (isIOS6 && !ctx.isLightMode) ? SIMD4(0.125, 0.138, 0.168, 1.0) : nil, border: cardBorder, borderWidthPt: cardBorderW, opacity: rowAlpha, continuous: isModernChrome, clipPt: listClip, bypassEraMorph: bypassCardEra)
                if isIOS6 && !ctx.isLightMode {
                    ctx.addRect(CGRect(x: fgRect.minX + 6, y: fgRect.minY + 1, width: max(1, fgRect.width - 12), height: 1.0), fill: SIMD4(1, 1, 1, 0.09), opacity: rowAlpha, clipPt: fgClip, bypassEraMorph: true)
                }
                if isIOS7 {
                    let sepCol = ctx.isLightMode ? SIMD4<Float>(0.784, 0.780, 0.800, 1.0) : SIMD4<Float>(0.220, 0.220, 0.228, 1.0)
                    if i == 0 {
                        ctx.addRect(CGRect(x: fgRect.minX, y: fgRect.minY, width: fgRect.width, height: 0.5), fill: sepCol, opacity: rowAlpha, clipPt: fgClip, bypassEraMorph: true)
                    }
                    ctx.addRect(CGRect(x: fgRect.minX + 68, y: fgRect.maxY - 0.5, width: max(1, fgRect.width - 68), height: 0.5), fill: sepCol, opacity: rowAlpha, clipPt: fgClip, bypassEraMorph: true)
                }
                if swipeRows[i].isUnread {
                    ctx.addRect(CGRect(x: fgRect.minX + 8, y: fgRect.midY - 3.5, width: 7, height: 7), radiusPt: 3.5, fill: ctx.palette.accent, opacity: rowAlpha, clipPt: fgClip, bypassEraMorph: isIOS7 || isIOS1 || isIOS6)
                }
                let avRect = CGRect(x: fgRect.minX + 20, y: fgRect.midY - 19, width: 38, height: 38)
                if is1984 {
                    ctx.addRect(avRect, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.25, opacity: rowAlpha, clipPt: fgClip, bypassEraMorph: true)
                    let iw = Float(ctx.atlas.measureWidth(text: swipeRows[i].initials, role: .bold, sizePt: 13))
                    ctx.drawText(swipeRows[i].initials, xPt: Float(avRect.midX) - iw * 0.5, yPt: Float(avRect.midY - 8), role: .bold, sizePt: 13, color: SIMD4(0, 0, 0, 1), opacity: rowAlpha, clipPt: fgClip)
                } else {
                    let av = swipeRows[i].avatarColor
                    let avBg = SIMD4<Float>(av.x, av.y, av.z, cardIsLight ? 0.15 : 0.26)
                    // Calibrated avatar initials ink (>= 6.5:1 on both light pastel badges & dark badges!)
                    let avInk = cardIsLight
                        ? SIMD4<Float>(av.x * 0.42, av.y * 0.42, av.z * 0.42, 1.0)
                        : SIMD4<Float>(av.x * 0.42 + 0.58, av.y * 0.42 + 0.58, av.z * 0.42 + 0.58, 1.0)
                    ctx.addRect(avRect, radiusPt: 19, fill: avBg, opacity: rowAlpha, clipPt: fgClip, bypassEraMorph: true)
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
                ctx.addRect(toastR, radiusPt: cr, fill: SIMD4(0.11, 0.14, 0.19, 0.96), fillBottom: SIMD4(0.05, 0.07, 0.10, 0.98), border: SIMD4(1, 1, 1, 0.24), borderWidthPt: 0.85, opacity: swipeToastAlpha, layer: .glassChrome, bypassEraMorph: true)
                ctx.addRect(toastR, radiusPt: cr, fill: SIMD4(1, 1, 1, 0.16), fillBottom: SIMD4(1, 1, 1, 0.04), opacity: swipeToastAlpha, clipPt: CGRect(x: toastR.minX, y: toastR.minY, width: toastR.width, height: halfH), layer: .glassChrome, bypassEraMorph: true)
                toastTextCol = SIMD4(1, 1, 1, 0.98)
            } else if isIOS7 {
                let bg = ctx.isLightMode ? SIMD4<Float>(0.98, 0.98, 0.99, 0.96) : SIMD4<Float>(0.14, 0.14, 0.16, 0.96)
                let bd = ctx.isLightMode ? SIMD4<Float>(0.76, 0.76, 0.79, 1.0) : SIMD4<Float>(0.26, 0.26, 0.29, 1.0)
                ctx.addRect(toastR, radiusPt: 8, fill: bg, border: bd, borderWidthPt: 0.75, opacity: swipeToastAlpha, layer: .glassChrome, bypassEraMorph: true)
                toastTextCol = ctx.palette.textPrimary
            } else if is1984 {
                ctx.addSoftShadow(toastR, radiusPt: 0, sigmaPt: 1, offsetYPt: 3, color: SIMD4(0, 0, 0, 0.88 * swipeToastAlpha), layer: .glassChrome)
                ctx.addRect(toastR, radiusPt: 0, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.5, opacity: swipeToastAlpha, layer: .glassChrome, bypassEraMorph: true)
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
        let segW: CGFloat = max(108, min(158, usableW - rightControlsW - 8))
        let segR = CGRect(x: padX, y: row1Y, width: segW, height: 30)
        drawEraSegmentedControl(
            ctx: ctx,
            rect: segR,
            segments: [
                ("ios_grid_sub_calendar", isUltraNarrow ? "Cal" : "Cal 36.5k"),
                ("ios_grid_sub_gallery", "Gallery")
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
                ctx.addRect(pr, radiusPt: 0, fill: fill, border: SIMD4(0, 0, 0, 1), borderWidthPt: 1.0, clipPt: stripR, layer: .glassChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: pr.minX + 6, y: pr.midY - 3, width: 6, height: 6), radiusPt: 0, fill: ink, clipPt: stripR, layer: .glassChrome, bypassEraMorph: true)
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
                ctx.addRect(pr, radiusPt: 12, fill: fill, border: bord, borderWidthPt: 0.75, clipPt: stripR, layer: .glassChrome, bypassEraMorph: true)
                ctx.addRect(CGRect(x: pr.minX + 7, y: pr.midY - 3.5, width: 7, height: 7), radiusPt: 3.5, fill: SIMD4(col.x, col.y, col.z, 0.30 + 0.70 * vis), clipPt: stripR, layer: .glassChrome, bypassEraMorph: true)
                ctx.drawText(cal.name, xPt: Float(pr.minX + 18), yPt: Float(pr.midY - 6.0), role: .medium, sizePt: 10.5, color: txtCol, clipPt: pr.intersection(stripR), layer: .glassChrome)
            }
            ctx.registerHit(HitRegion(id: pillID, rectPt: pr, clipRectPt: stripR, zOrder: 94, role: .toggle, label: "\(cal.name) Calendar", value: isOn ? "on" : "off", groupID: "lab13_calendars", isSelected: isOn))
        }

        // Continuous 36,500-Event Metal Calendar Card (strictly bounded above eraBarRect in portrait & landscape!)
        let cardY = stripR.maxY + 6
        let cardR = CGRect(x: padX, y: cardY, width: max(200, viewport.width - padX * 2), height: max(40, rect.maxY - cardY))
        calendarLab.buildMobileScene(ctx: ctx, gridCardRect: cardR, eraProgress: effEra, pressedID: pressedID) { [weak self] c, bid, brect, blbl, bsym, bact, bhov, bfs, brad, bclip, blayer, bz in
            self?.drawEraButton(ctx: c, id: bid, rect: brect, label: blbl, symbol: bsym, isActive: bact, isHovered: bhov, fontSizePt: bfs, radiusPt: brad, modernStyle: bact ? .accent : .glass, clipPt: bclip, layer: blayer, zOrder: bz)
        }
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
        let segW: CGFloat = viewport.width < 385 ? 148 : 158
        drawEraSegmentedControl(
            ctx: ctx,
            rect: CGRect(x: 14, y: rect.minY + 2, width: segW, height: 28),
            segments: [
                ("ios_grid_sub_calendar", "Cal 36.5k"),
                ("ios_grid_sub_gallery", "Gallery")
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
                ctx.addRect(capR, radiusPt: 0, fill: is1984 ? SIMD4(0, 0, 0, 1) : SIMD4(0, 0, 0, 0.48), clipPt: screenR.intersection(clip), layer: .cardOverlays, bypassEraMorph: true)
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
            ctx.addRect(CGRect(origin: .zero, size: viewport), fill: SIMD4(0, 0, 0, Float((is1984 ? 0.88 : 0.74) * t)), layer: .overlay, bypassEraMorph: true)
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

    // MARK: - Tab 3: iOS Liquid Glass + Metaballs

    private func buildGlassTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        guard let comp = canvasView?.compositor else { return }
        let fullStage = CGRect(x: 14, y: rect.minY + 4, width: viewport.width - 28, height: rect.height - 8)
        glassStageRect = fullStage

        let photos = ["04_botanical_macro.jpg", "02_alpine_dusk.jpg", "01_tokyo_rain.jpg", "03_ocean_aerial.jpg"]
        let file = photos[glassPhotoIdx % photos.count]
        let tex = IOSPhotoCache.shared.texture(named: file, compositor: comp)
        ctx.addCard(fullStage, radiusPt: 24, border: SIMD4(1, 1, 1, 0.16), borderWidthPt: 0.75, shadowStrength: 0.55, rgbaTexture: tex, clipPt: fullStage, layer: .cards)

        // Two Liquid Glass vessels fusing with smooth smin meniscus
        let anchorPill = CGRect(x: fullStage.midX - 126, y: fullStage.midY - 56, width: 252, height: 112)
        let orbR: CGFloat = 58
        let orbRect = CGRect(x: fullStage.midX + CGFloat(glassOrbPos.x) - orbR, y: fullStage.midY + CGFloat(glassOrbPos.y) - orbR, width: orbR * 2, height: orbR * 2)
        ctx.addSoftShadow(anchorPill, radiusPt: 56, sigmaPt: 22, offsetYPt: 10, color: SIMD4(0, 0, 0, 0.34), layer: .baseChrome)
        ctx.addSoftShadow(orbRect, radiusPt: Float(orbR), sigmaPt: 22, offsetYPt: 10, color: SIMD4(0, 0, 0, 0.34), layer: .baseChrome)
        ctx.addLiquidMetaball(
            rectA: anchorPill, radiusAPt: 56,
            rectB: orbRect, radiusBPt: Float(orbR),
            smoothKPt: 52,
            tint: ctx.isLightMode ? SIMD4(0.96, 0.97, 0.99, glassFrost) : SIMD4(0.30, 0.33, 0.38, glassFrost),
            strength: 1.0,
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
            let gp = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
            ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 6), pointSize: 16, role: .semibold, color: gp.color, layer: .glassChrome, vibrancy: gp.vibrancy)
            ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 11), role: .bold, sizePt: 10, color: gp.color, layer: .glassChrome, vibrancy: gp.vibrancy)
        } else if isBlueOrbEra {
            // Crisp white embossed cue on deep royal-blue Aqua / iPhone OS 1 / iOS 6 metaball (5.0:1+ legible!)
            ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 7), pointSize: 16, role: .semibold, color: SIMD4(0, 0, 0, 0.58), layer: .glassChrome)
            ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 6), pointSize: 16, role: .semibold, color: SIMD4(1, 1, 1, 1.0), layer: .glassChrome)
            ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 10.2), role: .bold, sizePt: 10, color: SIMD4(0, 0, 0, 0.58), layer: .glassChrome)
            ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 11), role: .bold, sizePt: 10, color: SIMD4(1, 1, 1, 1.0), layer: .glassChrome)
        } else {
            // 1984 (black on white) and 2014 iOS 7 (black on frosted white / white on frosted dark)
            let ink = (is1984 || ctx.isLightMode) ? SIMD4<Float>(0.04, 0.04, 0.06, 0.96) : SIMD4<Float>(1, 1, 1, 0.98)
            ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 6), pointSize: 16, role: .semibold, color: ink, layer: .glassChrome)
            ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 11), role: .bold, sizePt: 10, color: ink, layer: .glassChrome)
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
            ctx.addRect(sliderR, radiusPt: cr, fill: SIMD4(0.11, 0.13, 0.17, 0.94), fillBottom: SIMD4(0.06, 0.08, 0.11, 0.96), border: SIMD4(1, 1, 1, 0.22), borderWidthPt: 0.75, layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(sliderR, radiusPt: cr, fill: SIMD4(1, 1, 1, 0.16), fillBottom: SIMD4(1, 1, 1, 0.04), clipPt: CGRect(x: sliderR.minX, y: sliderR.minY, width: sliderR.width, height: halfH), layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(trackR, radiusPt: 2, fill: SIMD4(0.04, 0.06, 0.09, 0.95), border: SIMD4(1, 1, 1, 0.14), borderWidthPt: 0.5, layer: .glassChrome, specialMaterial: 5.0, bypassEraMorph: true)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 4), radiusPt: 2, fill: SIMD4(0.32, 0.68, 1.0, 1), fillBottom: SIMD4(0.11, 0.42, 0.88, 1), layer: .glassChrome, bypassEraMorph: true)
            let knobR = CGRect(x: trackR.minX + fillW - 7.5, y: sliderR.midY - 7.5, width: 15, height: 15)
            ctx.addRect(knobR, radiusPt: 7.5, fill: SIMD4(1, 1, 1, 1), fillBottom: SIMD4(0.80, 0.83, 0.88, 1), border: SIMD4(0.14, 0.18, 0.24, 0.90), borderWidthPt: 0.75, layer: .glassChrome, specialMaterial: isIOS6 ? 3.0 : 0.0, bypassEraMorph: true)
        } else if isIOS7 {
            let pillTint = ctx.isLightMode ? SIMD4<Float>(0.97, 0.97, 0.98, 0.88) : SIMD4<Float>(0.12, 0.12, 0.13, 0.90)
            let blue7 = ctx.isLightMode ? SIMD4<Float>(0.0, 0.478, 1.0, 1.0) : SIMD4<Float>(0.04, 0.52, 1.0, 1.0)
            ctx.addLiquidGlass(sliderR, radiusPt: 6, tint: pillTint, border: SIMD4(ctx.isLightMode ? 0 : 1, ctx.isLightMode ? 0 : 1, ctx.isLightMode ? 0 : 1, 0.20), borderWidthPt: 0.5, layer: .glassChrome)
            ctx.addRect(trackR, radiusPt: 1.25, fill: ctx.isLightMode ? SIMD4(0.75, 0.75, 0.78, 1) : SIMD4(0.30, 0.30, 0.33, 1), layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 2.5), radiusPt: 1.25, fill: blue7, layer: .glassChrome, bypassEraMorph: true)
            ctx.addRect(CGRect(x: trackR.minX + fillW - 7.5, y: sliderR.midY - 7.5, width: 15, height: 15), radiusPt: 7.5, fill: SIMD4(1, 1, 1, 1), border: SIMD4(0, 0, 0, 0.18), borderWidthPt: 0.5, layer: .glassChrome, bypassEraMorph: true)
        } else {
            ctx.addLiquidGlass(sliderR, radiusPt: 16, layer: .glassChrome)
            ctx.addRect(trackR, radiusPt: 2, fill: ctx.palette.borderStrong, layer: .glassChrome)
            ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 4), radiusPt: 2, fill: ctx.palette.accent, layer: .glassChrome)
            ctx.addRect(CGRect(x: trackR.minX + fillW - 7, y: sliderR.midY - 7, width: 14, height: 14), radiusPt: 7, fill: SIMD4(1, 1, 1, 0.96), border: is1984 ? SIMD4(0, 0, 0, 1) : .zero, borderWidthPt: is1984 ? 1.0 : 0, layer: .glassChrome)
        }
    }

    // MARK: - Tab 4: 120 Hz Touch Silhouette Reflow

    private func ensureReflowWords(atlas: GlyphAtlas, sizePt: CGFloat) {
        guard reflowWords.isEmpty || abs(reflowCachedSize - sizePt) > 0.1 else { return }
        reflowCachedSize = sizePt
        reflowSpaceW = Float(atlas.measureWidth(text: " ", role: .serifMedium, sizePt: sizePt))
        let toks = reflowText.replacingOccurrences(of: "\n\n", with: " ¶ ").replacingOccurrences(of: "\n", with: " ").split(separator: " ").map(String.init)
        reflowWords = toks.map { ($0, $0 == "¶" ? 0 : Float(atlas.measureWidth(text: $0, role: .serifMedium, sizePt: sizePt))) }
    }

    private func buildReflowTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let cardR = CGRect(x: 16, y: rect.minY + 4, width: viewport.width - 32, height: rect.height - 8)
        reflowStageRect = cardR
        let effEra = displayEraProgress
        let isModern2026 = (effEra >= AppleUIEra.identityThreshold)
        let sw = AppleUIEra.semanticWeights(for: effEra, timeline: .iOS)
        let chrome = Self.chromeEra(for: effEra)
        let is1984 = (chrome == .mac1984)
        let is2001 = (chrome == .aqua2001)
        let isIOS1 = (chrome == .iphoneOS1)
        let isIOS6 = (chrome == .ios6)
        let isIOS7 = (chrome == .ios7)

        // CRITICAL: Always derive paper & ink polarity from `ctx.palette.isLight` (NOT raw `ctx.isLightMode`),
        // so light historical eras (1984 / 2001 / 2007) NEVER render invisible white-on-white ink in Dark Mode!
        let isLightPaper = ctx.palette.isLight
        let paperFill: SIMD4<Float>
        let inkColor: SIMD4<Float>
        let cardBorder: SIMD4<Float>
        let cardBorderW: Float
        let cardRadius: Float

        if isModern2026 {
            paperFill = ctx.isLightMode ? SIMD4<Float>(0.99, 0.985, 0.97, 1) : SIMD4<Float>(0.11, 0.115, 0.13, 1)
            inkColor = ctx.isLightMode ? SIMD4<Float>(0.10, 0.11, 0.13, 0.95) : SIMD4<Float>(0.93, 0.94, 0.96, 0.94)
            cardBorder = ctx.palette.borderStrong
            cardBorderW = 0.75
            cardRadius = 22
            ctx.addSoftShadow(cardR, radiusPt: 22, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, ctx.isLightMode ? 0.10 : 0.34))
            ctx.addRect(cardR, radiusPt: 22, fill: paperFill, border: cardBorder, borderWidthPt: cardBorderW, continuous: true)
        } else if is1984 {
            paperFill = SIMD4(1, 1, 1, 1)
            inkColor = SIMD4(0, 0, 0, 1)
            cardBorder = SIMD4(0, 0, 0, 1)
            cardBorderW = 1.5
            cardRadius = 0
            ctx.addSoftShadow(cardR, radiusPt: 0, sigmaPt: 1, offsetYPt: 3, color: SIMD4(0, 0, 0, 0.88))
            ctx.addRect(cardR, radiusPt: 0, fill: paperFill, border: cardBorder, borderWidthPt: cardBorderW, bypassEraMorph: true)
        } else if is2001 {
            paperFill = SIMD4(1, 1, 1, 1)
            inkColor = SIMD4(0.06, 0.08, 0.12, 0.97)
            cardBorder = SIMD4(0.66, 0.73, 0.82, 0.94)
            cardBorderW = 1.0
            cardRadius = 8
            ctx.addSoftShadow(cardR, radiusPt: 8, sigmaPt: 12, offsetYPt: 5, color: SIMD4(0, 0, 0, 0.14))
            ctx.addRect(cardR, radiusPt: cardRadius, fill: paperFill, border: cardBorder, borderWidthPt: cardBorderW, bypassEraMorph: true)
        } else if isIOS1 {
            paperFill = SIMD4(1, 1, 1, 1)
            inkColor = SIMD4(0.04, 0.05, 0.08, 0.98)
            cardBorder = SIMD4(0.663, 0.686, 0.710, 1.0)
            cardBorderW = 1.0
            cardRadius = 10
            ctx.addRect(cardR.offsetBy(dx: 0, dy: 1.0), radiusPt: cardRadius, fill: SIMD4(1, 1, 1, 0.68), bypassEraMorph: true)
            ctx.addRect(cardR, radiusPt: cardRadius, fill: paperFill, border: cardBorder, borderWidthPt: cardBorderW, bypassEraMorph: true)
        } else if isIOS6 {
            paperFill = ctx.isLightMode ? SIMD4(0.996, 0.992, 0.980, 1) : SIMD4(0.135, 0.150, 0.180, 1)
            inkColor = ctx.isLightMode ? SIMD4(0.08, 0.10, 0.14, 0.98) : SIMD4(0.95, 0.96, 0.98, 0.96)
            cardBorder = ctx.isLightMode ? SIMD4(0.66, 0.70, 0.75, 1.0) : SIMD4(0.04, 0.05, 0.07, 0.95)
            cardBorderW = 1.0
            cardRadius = 10
            if ctx.isLightMode {
                ctx.addRect(cardR.offsetBy(dx: 0, dy: 1.0), radiusPt: cardRadius, fill: SIMD4(1, 1, 1, 0.68), bypassEraMorph: true)
            }
            ctx.addRect(cardR, radiusPt: cardRadius, fill: paperFill, border: cardBorder, borderWidthPt: cardBorderW, bypassEraMorph: true)
        } else if isIOS7 {
            paperFill = ctx.isLightMode ? SIMD4(1, 1, 1, 1) : SIMD4(0.110, 0.110, 0.118, 1)
            inkColor = ctx.isLightMode ? SIMD4(0.06, 0.06, 0.08, 0.96) : SIMD4(0.95, 0.95, 0.97, 0.96)
            cardBorder = ctx.isLightMode ? SIMD4(0.784, 0.780, 0.800, 1.0) : SIMD4(0.220, 0.220, 0.228, 1.0)
            cardBorderW = 0.5
            cardRadius = 10
            ctx.addRect(cardR, radiusPt: cardRadius, fill: paperFill, border: cardBorder, borderWidthPt: cardBorderW, bypassEraMorph: true)
        } else {
            paperFill = isLightPaper ? SIMD4(0.99, 0.985, 0.97, 1) : SIMD4(0.11, 0.115, 0.13, 1)
            inkColor = isLightPaper ? SIMD4(0.08, 0.09, 0.12, 0.96) : SIMD4(0.94, 0.95, 0.97, 0.95)
            cardBorder = ctx.palette.borderStrong
            cardBorderW = 0.75
            cardRadius = 16
            ctx.addSoftShadow(cardR, radiusPt: cardRadius, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, isLightPaper ? 0.10 : 0.34))
            ctx.addRect(cardR, radiusPt: cardRadius, fill: paperFill, border: cardBorder, borderWidthPt: cardBorderW, bypassEraMorph: true)
        }

        let fontSize: CGFloat = cardR.height < 520 ? 12.5 : 14.0
        let lineH: Float = Float(fontSize * 1.48)
        ensureReflowWords(atlas: ctx.atlas, sizePt: fontSize)

        let padX: Float = 20
        let leftX = Float(cardR.minX) + padX
        let rightX = Float(cardR.maxX) - padX
        let maxY = Float(cardR.maxY) - 52
        let exclR = reflowOrbR + 12

        var wordIdx = 0
        var y = Float(cardR.minY) + 22
        while y + lineH <= maxY && wordIdx < reflowWords.count {
            let lineMidY = y + lineH * 0.45
            let dy = lineMidY - reflowOrbCenter.y
            var spans: [(Float, Float)] = []
            if abs(dy) < exclR {
                let halfChord = sqrtf(max(0, exclR * exclR - dy * dy))
                let cutL = reflowOrbCenter.x - halfChord
                let cutR = reflowOrbCenter.x + halfChord
                if cutL - leftX > 36 { spans.append((leftX, min(rightX, cutL))) }
                if rightX - cutR > 36 { spans.append((max(leftX, cutR), rightX)) }
            } else {
                spans.append((leftX, rightX))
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
                    if curX + entry.w > s1 + 8 { break }
                    let drawX = curX == s0 ? s0 : curX + reflowSpaceW
                    ctx.drawText(entry.word, xPt: drawX, yPt: y, role: .serifMedium, sizePt: fontSize, color: inkColor, clipPt: cardR)
                    curX = drawX + entry.w
                    wordIdx += 1
                }
                if paraBreak { break }
            }
            y += paraBreak ? lineH * 1.45 : lineH
        }

        // 40-Year Apple Beachball / Crystal Sphere -> 2026 Refractive Liquid Glass Orb
        let orbRect = CGRect(
            x: CGFloat(reflowOrbCenter.x - reflowOrbR),
            y: CGFloat(reflowOrbCenter.y - reflowOrbR),
            width: CGFloat(reflowOrbR * 2),
            height: CGFloat(reflowOrbR * 2)
        )
        if isModern2026 {
            ctx.addSoftShadow(orbRect, radiusPt: reflowOrbR, sigmaPt: 18, offsetYPt: 10, color: SIMD4(0, 0, 0, ctx.isLightMode ? 0.18 : 0.44), layer: .baseChrome)
            ctx.addLiquidGlass(orbRect, radiusPt: reflowOrbR, layer: .glassChrome)
        } else {
            if sw.w84 < 0.35 {
                let shadAlpha = (isLightPaper ? 0.22 : 0.42) * max(0, min(1, 1.0 - sw.w84 * 2.5))
                ctx.addSoftShadow(orbRect, radiusPt: reflowOrbR, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, shadAlpha), layer: .baseChrome)
            }
            if sw.w26 > 0.01 {
                ctx.addLiquidGlass(orbRect, radiusPt: reflowOrbR, opacity: sw.w26, layer: .glassChrome)
            }
            let beachballAlpha = max(0, min(1, 1.0 - sw.w26))
            if beachballAlpha > 0.01 {
                ctx.addCrystalSphere3D(
                    orbRect,
                    morph3D: 0.0,
                    isHovered: false,
                    spinAngle: reflowOrbSpin,
                    eraBeachball: true,
                    opacity: beachballAlpha,
                    layer: .glassChrome
                )
            }
        }

        let btnW: CGFloat = 108
        let driftBtn = CGRect(x: cardR.maxX - btnW - 14, y: cardR.maxY - 40, width: btnW, height: 28)
        reflowDriftBtnRect = driftBtn
        drawEraButton(ctx: ctx, id: "ios_reflow_drift", rect: driftBtn, label: reflowAutoDrift ? "Auto-Drift" : "Free Drag", isActive: reflowAutoDrift, isHovered: pressedID == "ios_reflow_drift", fontSizePt: 11.5, radiusPt: 14, modernStyle: reflowAutoDrift ? .accent : .glass, layer: .glassChrome, zOrder: 90)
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
        if eraTouchID == nil && eraTrackRect.width > 10 && eraTrackRect.insetBy(dx: -14, dy: -14).contains(pointPt) {
            eraTour.isRunning = false
            eraTouchID = id
            dragEraTrackRect = eraTrackRect
            updateEraFromTouch(pointPt)
            return true
        }
        guard primaryTouchID == nil else { return false }
        let claimed = handleTouchBegan(pointPt: pointPt, time: time)
        if claimed { primaryTouchID = id }
        return claimed
    }

    func shouldAllowPinch(at pointPt: CGPoint) -> Bool {
        guard activeTab == .grid && gridSubmode == .calendar && eraTouchID == nil else {
            return false
        }
        if lastEraBarRect.insetBy(dx: -8, dy: -8).contains(pointPt) || lastTabBarRect.contains(pointPt) {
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
            calendarLab.handlePinch(delta: delta, pointerPt: centerPt)
        }
    }

    func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
        if id == eraTouchID {
            updateEraFromTouch(pointPt)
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
            case .swipe:
                if !swipeToastRect.isEmpty && swipeToastRect.contains(pointPt) { return false }
                if swipeListClip.contains(pointPt) {
                    // Immediately arrest any in-flight vertical fling right on touch-down!
                    swipeScroll.velocity = 0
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
            }
        case .glass:
            // Give stage buttons priority over orb dragging so tapping Photo / Orbit never snaps the orb!
            if glassPhotoBtnRect.insetBy(dx: -4, dy: -4).contains(pointPt) || glassOrbitBtnRect.insetBy(dx: -4, dy: -4).contains(pointPt) {
                return false
            }
            if glassFrostRect.contains(pointPt) {
                touchAxis = .frostSlider
                updateGlassFrost(at: pointPt)
                return true
            }
            if glassStageRect.contains(pointPt) {
                glassAutoOrbit = false
                glassOrbVel = .zero
                touchAxis = .orbDrag
                glassOrbPos = SIMD2(Float(pointPt.x - glassStageRect.midX), Float(pointPt.y - glassStageRect.midY))
                return true
            }
            return false
        case .reflow:
            // Give Auto-Drift button priority over orb dragging!
            if reflowDriftBtnRect.insetBy(dx: -4, dy: -4).contains(pointPt) {
                return false
            }
            if reflowStageRect.contains(pointPt) {
                reflowAutoDrift = false
                reflowOrbVel = .zero
                touchAxis = .orbDrag
                reflowOrbCenter = SIMD2(Float(pointPt.x), Float(pointPt.y))
                return true
            }
            return false
        }
    }

    private func updateGlassFrost(at pt: CGPoint) {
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
            }
        case .glass:
            if case .frostSlider = touchAxis {
                updateGlassFrost(at: pointPt)
            } else if case .orbDrag = touchAxis {
                glassOrbPos = SIMD2(Float(pointPt.x - glassStageRect.midX), Float(pointPt.y - glassStageRect.midY))
            }
        case .reflow:
            if case .orbDrag = touchAxis {
                reflowOrbCenter = SIMD2(Float(pointPt.x), Float(pointPt.y))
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
        case .calFilterScroll:
            calFilterScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: true)
            calFilterScroll.velocity = (!cancelled && abs(relVelX) > 60) ? -relVelX : 0
        case .calPan2D:
            calendarLab.handleTouchPan2D(deltaX: 0, deltaY: 0, began: false, ended: true, releaseVelX: cancelled ? 0 : -relVelX, releaseVelY: cancelled ? 0 : -relVelY)
        case .vertical:
            if activeTab == .lists && listsSubmode == .swipe {
                swipeScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: true)
                swipeScroll.velocity = (!cancelled && abs(relVelY) > 60) ? -relVelY : 0
            } else if activeTab == .grid && gridSubmode == .gallery {
                gridScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: true)
                gridScroll.velocity = (!cancelled && abs(relVelY) > 60) ? -relVelY : 0
            }
        case .orbDrag:
            if activeTab == .glass && !cancelled {
                glassOrbVel = SIMD2(relVelX, relVelY) * 0.65
            } else if activeTab == .reflow && !cancelled {
                reflowOrbVel = SIMD2(relVelX, relVelY) * 0.65
            }
        default: break
        }
        touchAxis = .undecided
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
            listsSubmode = .stream
            hapticSelection.selectionChanged()
            return
        }
        if id == "ios_lists_sub_swipe" {
            listsSubmode = .swipe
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
}

// MARK: - Minimal UIKit App Shell (1 UIWindow -> 1 UIViewController -> 1 ZeroKitIOSCanvasView)

final class ShowcaseViewController: UIViewController {
    let controller = IOSShowcaseController()
    private var canvasView: ZeroKitIOSCanvasView!

    override func loadView() {
        let canvas = try! ZeroKitIOSCanvasView(frame: UIScreen.main.bounds)
        canvas.controller = controller
        controller.canvasView = canvas
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--tab"), i + 1 < args.count {
            switch args[i + 1].lowercased() {
            case "stream":
                controller.setInitialTab(.lists)
                controller.listsSubmode = .stream
            case "swipe":
                controller.setInitialTab(.lists)
                controller.listsSubmode = .swipe
            case "calendar", "cal":
                controller.setInitialTab(.grid)
                controller.gridSubmode = .calendar
            case "grid", "gallery":
                controller.setInitialTab(.grid)
                controller.gridSubmode = .gallery
            case "glass":
                controller.setInitialTab(.glass)
            case "reflow":
                controller.setInitialTab(.reflow)
            default:
                controller.setInitialTab(.lists)
                controller.listsSubmode = .stream
            }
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
