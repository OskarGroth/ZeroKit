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

    func texture(named file: String, compositor: Compositor) -> MTLTexture? {
        if let existing = textures[file] { return existing }
        let tp: TexturePool
        if let existingPool = pool {
            tp = existingPool
        } else {
            tp = TexturePool(device: compositor.device, commandQueue: compositor.commandQueue)
            pool = tp
        }
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Photos"),
              let src = CGImageSourceCreateWithURL(dir.appendingPathComponent(file) as CFURL, nil),
              let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let tex = tp.uploadCGImage(cgImg, forKey: file, generateMipmaps: true) else {
            return nil
        }
        textures[file] = tex
        return tex
    }
}

// MARK: - ZeroKit iOS Showcase Controller (1 UIView · 0 UIKit Controls · 120 Hz Metal)

@MainActor
final class IOSShowcaseController: ZeroKitIOSPageController {
    enum Tab: Int, CaseIterable {
        case swipe = 0
        case grid = 1
        case glass = 2
        case reflow = 3

        var title: String {
            switch self {
            case .swipe: return "Swipe"
            case .grid: return "Grid"
            case .glass: return "Glass"
            case .reflow: return "Reflow"
            }
        }

        var symbol: String {
            switch self {
            case .swipe: return "envelope.fill"
            case .grid: return "square.grid.2x2.fill"
            case .glass: return "sparkles"
            case .reflow: return "text.justify.left"
            }
        }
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
        case orbDrag
        case frostSlider
    }

    weak var canvasView: ZeroKitIOSCanvasView?
    var activeTab: Tab = .swipe
    private var tabIndicatorSpring = Spring1D.apple(response: 0.28, dampingFraction: 0.82, initial: 0)
    private let hapticLight = UIImpactFeedbackGenerator(style: .light)
    private let hapticMedium = UIImpactFeedbackGenerator(style: .medium)
    private let hapticSelection = UISelectionFeedbackGenerator()

    // 40-Year Apple UI Era Time-Slider (simultaneous multi-touch!)
    var eraProgress: Float = AppleUIEra.maxProgress
    private var eraTour = AppleUIEraTour()
    private var eraTrackRect: CGRect = .zero
    private var eraTouchID: ObjectIdentifier? = nil
    private var primaryTouchID: ObjectIdentifier? = nil
    private var lastHapticEraIdx: Int = 4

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

    // Tab 1: Tactile iOS Swipe Actions Inbox (0 UITableView / 0 UICollectionView)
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

    // Tab 2: 2,000-Item Masonry Photo Grid + Interruptible Hero Lightbox
    private var gridItems: [MasonryItem] = []
    private var gridColumns: Int = 2
    private var gridScroll = ScrollAxisState()
    private var gridClip: CGRect = .zero
    private var gridSlotRects: [CGRect] = []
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
    private var glassStageRect: CGRect = .zero

    // Tab 4: 120 Hz Touch Silhouette Text Reflow
    private var reflowAutoDrift: Bool = true
    private var reflowOrbCenter = SIMD2<Float>(196, 330)
    private var reflowOrbVel = SIMD2<Float>(135, 92)
    private let reflowOrbR: Float = 48
    private var reflowStageRect: CGRect = .zero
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

    // MARK: - 120 Hz Physics Step

    func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool {
        _ = now
        lastViewport = viewportPt
        lastSafeArea = safeArea
        var active = false
        if eraTour.step(dt: dt, eraProgress: &eraProgress) { active = true }
        if tabIndicatorSpring.step(dt: dt) { active = true }

        switch activeTab {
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
        case .grid:
            if gridScroll.step(dt: dt) { active = true }
            if gridHeroSpring.step(dt: dt) { active = true }
            if gridHeroSpring.target < 0.01 && gridHeroSpring.position < 0.01 {
                gridHeroIndex = nil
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
        ctx.setEraProgress(eraProgress)

        ctx.backdrop.style = BackdropStyle.contours.rawValue
        ctx.backdrop.intensity = 0.48

        let topSafe = max(safeArea.top, 20)
        let botSafe = max(safeArea.bottom, 16)
        let headerY = topSafe + 6
        let contentTop = headerY + 46
        let tabBarH: CGFloat = 58
        let tabBarRect = CGRect(
            x: 18,
            y: viewportPt.height - botSafe - tabBarH - 6,
            width: max(220, viewportPt.width - 36),
            height: tabBarH
        )
        let eraBarH: CGFloat = 44
        let eraBarRect = CGRect(
            x: 18,
            y: tabBarRect.minY - eraBarH - 8,
            width: max(220, viewportPt.width - 36),
            height: eraBarH
        )
        let contentBottom = eraBarRect.minY - 8
        let contentRect = CGRect(x: 0, y: contentTop, width: viewportPt.width, height: max(180, contentBottom - contentTop))

        switch activeTab {
        case .swipe:
            buildSwipeTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
        case .grid:
            buildGridTab(ctx: ctx, rect: contentRect, viewport: viewportPt, topSafe: topSafe, pressedID: pressedID)
        case .glass:
            buildGlassTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
        case .reflow:
            buildReflowTab(ctx: ctx, rect: contentRect, viewport: viewportPt, pressedID: pressedID)
        }

        // Top Floating Liquid Glass Status Pill (1 UIView · FPS · GPU ms · Light/Dark toggle)
        let topBarRect = CGRect(x: 16, y: headerY, width: viewportPt.width - 32, height: 38)
        ctx.addSoftShadow(topBarRect, radiusPt: 19, sigmaPt: 14, offsetYPt: 5, color: SIMD4(0, 0, 0, isLightMode ? 0.10 : 0.34), layer: .glassChrome)
        ctx.addLiquidGlass(topBarRect, radiusPt: 19, layer: .glassChrome)
        let gp = GlyphVibrancy.glassPrimary(isLightMode: isLightMode)
        let gs = GlyphVibrancy.glassSecondary(isLightMode: isLightMode)
        ctx.drawSymbol("bolt.fill", centerXPt: Float(topBarRect.minX + 18), centerYPt: Float(topBarRect.midY), pointSize: 12.5, role: .semibold, color: ctx.palette.accent, layer: .glassChrome)
        ctx.drawText("ZeroKit", xPt: Float(topBarRect.minX + 30), yPt: Float(topBarRect.midY - 7.5), role: .semibold, sizePt: 13.0, color: gp.color, layer: .glassChrome, vibrancy: gp.vibrancy)

        let m = canvasView?.lastMetrics ?? PerfMetrics()
        let isIdle = canvasView?.isIdleSuspended ?? false
        let fps = canvasView?.currentFPS ?? 0
        let hudStr = (isIdle || fps < 5.0)
            ? "1 UIView · 0 Hz Idle"
            : String(format: "1 UIView · %.0f fps · %.1f ms", fps, m.gpuExecMs)
        let hudW = Float(ctx.atlas.measureWidth(text: hudStr, role: .monoMedium, sizePt: 10.5))
        ctx.drawText(hudStr, xPt: Float(topBarRect.maxX - 42) - hudW, yPt: Float(topBarRect.midY - 6.5), role: .monoMedium, sizePt: 10.5, color: gs.color, layer: .glassChrome, vibrancy: gs.vibrancy)

        let themeBtn = CGRect(x: topBarRect.maxX - 34, y: topBarRect.minY + 4, width: 30, height: 30)
        ctx.button(id: "ios_toggle_theme", rect: themeBtn, label: "", symbol: isLightMode ? "moon.fill" : "sun.max.fill", style: .subtle, isHovered: pressedID == "ios_toggle_theme", accessibilityLabel: "Toggle Appearance", fontSizePt: 12.5, radiusPt: 15, layer: .glassChrome, zOrder: 120)

        // Floating 40-Year Apple UI Era Time-Slider (simultaneous multi-touch — drag while swiping or scrolling!)
        ctx.addSoftShadow(eraBarRect, radiusPt: 22, sigmaPt: 16, offsetYPt: 6, color: SIMD4(0, 0, 0, isLightMode ? 0.12 : 0.36), layer: .glassChrome)
        ctx.addLiquidGlass(eraBarRect, radiusPt: 22, layer: .glassChrome)

        let tourBtn = CGRect(x: eraBarRect.minX + 7, y: eraBarRect.minY + 7, width: 30, height: 30)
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

        let eraInfo = AppleUIEra.nearest(to: eraProgress)
        let yrBadgeW: CGFloat = 66
        let yrX = eraBarRect.maxX - yrBadgeW - 10
        ctx.drawText(eraInfo.yearLabel, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 8), role: .bold, sizePt: 11.5, color: gp.color, layer: .glassChrome, vibrancy: gp.vibrancy)
        ctx.drawText(eraInfo.shortName, xPt: Float(yrX), yPt: Float(eraBarRect.minY + 23), role: .medium, sizePt: 9.5, color: gs.color, maxWidthPt: yrBadgeW, layer: .glassChrome, vibrancy: gs.vibrancy)

        let tMinX = tourBtn.maxX + 16
        let tMaxX = yrX - 20
        let tW = max(84, tMaxX - tMinX)
        let trackR = CGRect(x: tMinX, y: eraBarRect.minY + 12, width: tW, height: 5)
        eraTrackRect = trackR
        ctx.addRect(trackR, radiusPt: 2.5, fill: ctx.palette.borderStrong, layer: .glassChrome)
        let eFrac = CGFloat(max(0, min(1, eraProgress / AppleUIEra.maxProgress)))
        ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(5, tW * eFrac), height: 5), radiusPt: 2.5, fill: ctx.palette.accent, layer: .glassChrome)

        for era in AppleUIEra.allCases {
            let tx = trackR.minX + CGFloat(era.progress / AppleUIEra.maxProgress) * tW
            let isNear = (era == eraInfo)
            ctx.addRect(CGRect(x: tx - 0.75, y: trackR.midY - 4, width: 1.5, height: 8), radiusPt: 0.75, fill: isNear ? ctx.palette.accent : gs.color, layer: .glassChrome)
            let yw = Float(ctx.atlas.measureWidth(text: era.yearLabel, role: isNear ? .semibold : .regular, sizePt: 8.5))
            ctx.drawText(era.yearLabel, xPt: Float(tx) - yw * 0.5, yPt: Float(eraBarRect.minY + 25), role: isNear ? .semibold : .regular, sizePt: 8.5, color: isNear ? gp.color : gs.color, layer: .glassChrome, vibrancy: isNear ? gp.vibrancy : gs.vibrancy)
            ctx.registerHit(HitRegion(id: "ios_era_\(era.rawValue)", rectPt: CGRect(x: tx - 18, y: eraBarRect.minY + 22, width: 36, height: 22), zOrder: 131, role: .button, label: era.fullLabel, isSelected: isNear))
        }

        let eKnobX = trackR.minX + eFrac * tW
        let eKnobW: CGFloat = (eraTouchID != nil) ? 22 : 15
        let eKnobH: CGFloat = (eraTouchID != nil) ? 18 : 15
        let eKnobR = CGRect(x: eKnobX - eKnobW * 0.5, y: trackR.midY - eKnobH * 0.5, width: eKnobW, height: eKnobH)
        if eraTouchID != nil && eraProgress > 4.5 {
            ctx.addClearGlassLens(eKnobR, radiusPt: Float(eKnobH * 0.5), strength: 1.0, layer: .glassChrome)
        } else {
            ctx.addSoftShadow(eKnobR, radiusPt: Float(eKnobH * 0.5), sigmaPt: 3, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.28), layer: .glassChrome)
            ctx.addRect(eKnobR, radiusPt: Float(eKnobH * 0.5), fill: SIMD4(1, 1, 1, 0.98), border: ctx.palette.borderStrong, borderWidthPt: 0.75, layer: .glassChrome)
        }

        // Bottom Floating iOS 26/27 Liquid Glass Tab Bar
        ctx.addSoftShadow(tabBarRect, radiusPt: 29, sigmaPt: 20, offsetYPt: 10, color: SIMD4(0, 0, 0, isLightMode ? 0.14 : 0.44), layer: .glassChrome)
        ctx.addLiquidGlass(tabBarRect, radiusPt: 29, layer: .glassChrome)

        let tabCount = CGFloat(Tab.allCases.count)
        let innerPad: CGFloat = 5
        let segW = (tabBarRect.width - innerPad * 2) / tabCount
        let pillX = tabBarRect.minX + innerPad + CGFloat(tabIndicatorSpring.position) * segW
        let activePill = CGRect(x: pillX, y: tabBarRect.minY + innerPad, width: segW, height: tabBarRect.height - innerPad * 2)
        let pillFill = isLightMode ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.14)
        ctx.addRect(activePill, radiusPt: Float(activePill.height * 0.5), fill: pillFill, continuous: true, layer: .glassChrome)

        for tab in Tab.allCases {
            let r = CGRect(x: tabBarRect.minX + innerPad + CGFloat(tab.rawValue) * segW, y: tabBarRect.minY + innerPad, width: segW, height: tabBarRect.height - innerPad * 2)
            let isSel = (tab == activeTab)
            let symCol = isSel ? ctx.palette.accent : gs.color
            let lblCol = isSel ? ctx.palette.accent : gs.color
            let vib: GlyphVibrancy = isSel ? .none : gs.vibrancy
            ctx.drawSymbol(tab.symbol, centerXPt: Float(r.midX), centerYPt: Float(r.midY - 8), pointSize: 16, role: isSel ? .semibold : .medium, color: symCol, layer: .glassChrome, vibrancy: vib)
            let tw = Float(ctx.atlas.measureWidth(text: tab.title, role: isSel ? .semibold : .medium, sizePt: 10.5))
            ctx.drawText(tab.title, xPt: Float(r.midX) - tw * 0.5, yPt: Float(r.midY + 6), role: isSel ? .semibold : .medium, sizePt: 10.5, color: lblCol, layer: .glassChrome, vibrancy: vib)
            ctx.registerHit(HitRegion(id: "ios_tab_\(tab.rawValue)", rectPt: r, zOrder: 130, role: .tab, label: tab.title, isSelected: isSel))
        }
    }

    // MARK: - Tab 1: iOS Swipe Actions Inbox

    private func buildSwipeTab(ctx: RenderContext, rect: CGRect, viewport: CGSize, pressedID: String?) {
        let padX: CGFloat = 16
        let colW = viewport.width - padX * 2
        let subY = rect.minY + 4

        let dismissedCount = swipeRows.filter(\.isDismissed).count
        let resetLabel = dismissedCount > 0 ? "Reset (\(dismissedCount))" : "Reset"
        let resetW = max(78, ceil(CGFloat(ctx.atlas.measureWidth(text: resetLabel, role: .semibold, sizePt: 11.5))) + 38)
        ctx.drawText("Swipe right to Pin · left to Snooze / Delete", xPt: Float(padX + 2), yPt: Float(subY + 6), role: .regular, sizePt: 12, color: ctx.palette.textSecondary, maxWidthPt: colW - resetW - 10)
        ctx.button(id: "ios_swipe_reset", rect: CGRect(x: viewport.width - padX - resetW, y: subY, width: resetW, height: 28), label: resetLabel, symbol: "arrow.counterclockwise", style: dismissedCount > 0 ? .accent : .glass, isHovered: pressedID == "ios_swipe_reset", fontSizePt: 11.5, radiusPt: 14, layer: .glassChrome, zOrder: 90)

        let listTop = subY + 36
        let listClip = CGRect(x: padX, y: listTop, width: colW, height: max(120, rect.maxY - listTop))
        swipeListClip = listClip

        let baseH: CGFloat = 76
        let gap: CGFloat = 8
        var totalH: Float = 8
        for r in swipeRows {
            let hs = max(0, r.heightScale.position)
            if hs > 0.004 { totalH += Float((baseH + gap) * CGFloat(hs)) }
        }
        swipeScroll.updateExtents(content: totalH + 54, viewport: Float(listClip.height))

        let cardFill = ctx.isLightMode ? SIMD4<Float>(1, 1, 1, 0.96) : SIMD4<Float>(0.155, 0.158, 0.168, 0.98)
        let cardBorder = ctx.isLightMode ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(1, 1, 1, 0.08)
        let blueAction = SIMD4<Float>(0.05, 0.48, 0.98, 1.0)
        let orangeAction = SIMD4<Float>(0.96, 0.56, 0.10, 1.0)
        let redAction = SIMD4<Float>(0.92, 0.28, 0.25, 1.0)

        var y = listTop + 2 - CGFloat(swipeScroll.offset)
        for i in 0..<swipeRows.count {
            let hs = max(0, min(1, swipeRows[i].heightScale.position))
            guard hs > 0.005 else { swipeRows[i].lastRectPt = .zero; continue }
            let h = baseH * CGFloat(hs)
            let slotRect = CGRect(x: padX, y: y, width: colW, height: h)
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
                    let cr = Float(min(14.0, min(revealW, h) * 0.5))
                    let alpha = rowAlpha * Float(min(1.0, revealW / 12.0))
                    ctx.addRect(pillRect, radiusPt: cr, fill: blueAction, opacity: alpha, continuous: true, clipPt: rowClip)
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
                        ctx.addRect(snRect, radiusPt: Float(min(14.0, min(totalReveal, h) * 0.5)), fill: orangeAction, opacity: alpha, continuous: true, clipPt: rowClip)
                    } else {
                        let snoozeShare = max(0, 1 - morph)
                        let gapB = min(6.0, totalReveal * 0.18) * snoozeShare
                        let snW = max(0, (totalReveal - gapB) * 0.48 * snoozeShare)
                        let delW = max(0, totalReveal - snW - gapB)
                        if snW > 1.0 && snoozeShare > 0.01 {
                            let snRect = CGRect(x: slotRect.maxX - totalReveal, y: slotRect.minY, width: snW, height: h)
                            let snA = alpha * Float(snoozeShare)
                            let clip = snRect.intersection(rowClip)
                            ctx.addRect(snRect, radiusPt: Float(min(14.0, min(snW, h) * 0.5)), fill: orangeAction, opacity: snA, continuous: true, clipPt: rowClip)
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
                            ctx.addRect(delRect, radiusPt: Float(min(14.0, min(delW, h) * 0.5)), fill: redAction, opacity: alpha, continuous: true, clipPt: rowClip)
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
                ctx.addRect(fgRect, radiusPt: 14, fill: cardFill, border: cardBorder, borderWidthPt: 0.75, opacity: rowAlpha, continuous: true, clipPt: listClip)
                if swipeRows[i].isUnread {
                    ctx.addRect(CGRect(x: fgRect.minX + 8, y: fgRect.midY - 3.5, width: 7, height: 7), radiusPt: 3.5, fill: ctx.palette.accent, opacity: rowAlpha, clipPt: fgClip)
                }
                let avRect = CGRect(x: fgRect.minX + 20, y: fgRect.midY - 19, width: 38, height: 38)
                let avBg = SIMD4<Float>(swipeRows[i].avatarColor.x, swipeRows[i].avatarColor.y, swipeRows[i].avatarColor.z, ctx.isLightMode ? 0.16 : 0.24)
                ctx.addRect(avRect, radiusPt: 19, fill: avBg, opacity: rowAlpha, clipPt: fgClip)
                let iw = Float(ctx.atlas.measureWidth(text: swipeRows[i].initials, role: .semibold, sizePt: 13))
                ctx.drawText(swipeRows[i].initials, xPt: Float(avRect.midX) - iw * 0.5, yPt: Float(avRect.midY - 8), role: .semibold, sizePt: 13, color: swipeRows[i].avatarColor, opacity: rowAlpha, clipPt: fgClip)

                let textX = fgRect.minX + 68
                let textW = max(80, fgRect.maxX - textX - 14)
                let timeW = CGFloat(ctx.atlas.measureWidth(text: swipeRows[i].time, role: .regular, sizePt: 11))
                ctx.drawText(swipeRows[i].sender, xPt: Float(textX), yPt: Float(fgRect.minY + 11), role: .semibold, sizePt: 13.5, color: ctx.palette.textPrimary, opacity: rowAlpha, maxWidthPt: max(50, textW - timeW - 24), clipPt: fgClip)
                if swipeRows[i].isPinned {
                    ctx.drawSymbol("pin.fill", centerXPt: Float(fgRect.maxX - timeW - 22), centerYPt: Float(fgRect.minY + 18), pointSize: 10.5, role: .semibold, color: ctx.palette.accent, opacity: rowAlpha, clipPt: fgClip)
                }
                ctx.drawText(swipeRows[i].time, xPt: Float(fgRect.maxX - timeW - 12), yPt: Float(fgRect.minY + 12), role: .regular, sizePt: 11, color: ctx.palette.textMuted, opacity: rowAlpha, clipPt: fgClip)
                ctx.drawText(swipeRows[i].subject, xPt: Float(textX), yPt: Float(fgRect.minY + 30), role: .medium, sizePt: 12.5, color: ctx.palette.textPrimary, opacity: rowAlpha * 0.92, maxWidthPt: textW, clipPt: fgClip)
                ctx.drawText(swipeRows[i].preview, xPt: Float(textX), yPt: Float(fgRect.minY + 48), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, opacity: rowAlpha, maxWidthPt: textW, clipPt: fgClip)
                ctx.registerHit(HitRegion(id: swipeRows[i].id, rectPt: fgRect, clipRectPt: listClip, zOrder: 20, role: .row, label: "\(swipeRows[i].sender): \(swipeRows[i].subject)"))
            }
        }

        // Floating Liquid Glass Undo Toast
        if let toast = swipeToastText, swipeToastAlpha > 0.02 {
            let hasUndo = swipeToastDismissedIdx != nil
            let undoW: CGFloat = hasUndo ? 58 : 0
            let toastW = min(colW, CGFloat(ctx.atlas.measureWidth(text: toast, role: .medium, sizePt: 12)) + undoW + 34)
            let toastR = CGRect(x: viewport.width * 0.5 - toastW * 0.5, y: rect.maxY - 40, width: toastW, height: 34)
            swipeToastRect = toastR
            ctx.addSoftShadow(toastR, radiusPt: 17, sigmaPt: 14, offsetYPt: 6, color: SIMD4(0, 0, 0, (ctx.isLightMode ? 0.14 : 0.38) * swipeToastAlpha), layer: .glassChrome)
            ctx.addLiquidGlass(toastR, radiusPt: 17, opacity: swipeToastAlpha, layer: .glassChrome)
            ctx.drawText(toast, xPt: Float(toastR.minX + 14), yPt: Float(toastR.midY - 7.5), role: .medium, sizePt: 12, color: ctx.palette.textPrimary, opacity: swipeToastAlpha, maxWidthPt: toastW - undoW - 24, layer: .glassChrome)
            if hasUndo {
                ctx.button(id: "ios_swipe_undo", rect: CGRect(x: toastR.maxX - undoW - 5, y: toastR.minY + 4, width: undoW, height: 26), label: "Undo", style: .accent, isHovered: pressedID == "ios_swipe_undo", fontSizePt: 11, radiusPt: 13, layer: .glassChrome, zOrder: 110)
            }
        } else {
            swipeToastRect = .zero
        }
    }

    // MARK: - Tab 2: 2,000-Item Masonry Photo Gallery

    private func ensureGridLayout(width: CGFloat) {
        let wKey = Int(width.rounded())
        guard gridLayoutKey.cols != gridColumns || gridLayoutKey.width != wKey || gridSlotRects.count != gridItems.count else { return }
        gridLayoutKey = (gridColumns, wKey)
        let padX: CGFloat = 14
        let gap: CGFloat = 10
        let cols = max(2, gridColumns)
        let cardW = floor((width - padX * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols))
        var colY = [CGFloat](repeating: 44, count: cols)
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
        let clip = CGRect(x: 0, y: rect.minY, width: viewport.width, height: rect.height + 70)
        gridClip = clip
        gridScroll.updateExtents(content: gridTotalH, viewport: Float(rect.height))

        // Top column selector pills
        ctx.drawText("2,000 Masonry Items · 120 Hz Metal", xPt: 16, yPt: Float(rect.minY + 10), role: .semibold, sizePt: 12.5, color: ctx.palette.textPrimary, layer: .glassChrome)
        let colOptions = [2, 3, 4]
        var cx = viewport.width - 16 - CGFloat(colOptions.count * 38)
        for c in colOptions {
            let id = "ios_grid_cols_\(c)"
            ctx.button(id: id, rect: CGRect(x: cx, y: rect.minY + 4, width: 32, height: 26), label: "\(c)", style: gridColumns == c ? .primary : .glass, isSelected: gridColumns == c, isHovered: pressedID == id, fontSizePt: 11.5, radiusPt: 13, layer: .glassChrome, zOrder: 100)
            cx += 38
        }

        let scrollY = CGFloat(gridScroll.offset)
        let visMinY = -260.0 + scrollY
        let visMaxY = rect.height + 160.0 + scrollY
        for i in 0..<gridSlotRects.count {
            let slot = gridSlotRects[i]
            if slot.maxY < visMinY || slot.minY > visMaxY { continue }
            let screenR = CGRect(x: slot.minX, y: rect.minY + slot.minY - scrollY, width: slot.width, height: slot.height)
            let item = gridItems[i]
            let tex = IOSPhotoCache.shared.texture(named: item.photoFile, compositor: comp)
            ctx.addCard(screenR, radiusPt: gridColumns >= 4 ? 10 : 14, border: SIMD4(1, 1, 1, 0.14), borderWidthPt: 0.5, shadowStrength: 0.35, rgbaTexture: tex, clipPt: clip, layer: .cards)
            if gridColumns <= 2 && screenR.height >= 110 {
                let capR = CGRect(x: screenR.minX, y: screenR.maxY - 30, width: screenR.width, height: 30)
                ctx.addRect(capR, radiusPt: 0, fill: SIMD4(0, 0, 0, 0.42), clipPt: screenR.intersection(clip), layer: .cardOverlays)
                ctx.drawText(item.title, xPt: Float(screenR.minX + 10), yPt: Float(screenR.maxY - 22), role: .semibold, sizePt: 11, color: SIMD4(1, 1, 1, 0.96), maxWidthPt: screenR.width - 20, clipPt: screenR.intersection(clip), layer: .cardOverlays)
            }
            ctx.registerHit(HitRegion(id: "ios_grid_card_\(i)", rectPt: screenR, clipRectPt: clip, zOrder: 15, role: .button, label: item.title))
        }

        // Scroll-edge top blur pocket under the header pill
        ctx.setScrollEdgePocket(barHeightPt: Float(topSafe + 48), pocketExtentPt: 30, intensity: min(1.0, Float(max(0, scrollY) / 36.0)))

        // Interruptible Hero Lightbox
        if let hi = gridHeroIndex, hi < gridItems.count, gridHeroSpring.position > 0.01 {
            let t = CGFloat(max(0, min(1, gridHeroSpring.position)))
            ctx.addRect(CGRect(origin: .zero, size: viewport), fill: SIMD4(0, 0, 0, Float(0.72 * t)), layer: .overlay)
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

        let gp = GlyphVibrancy.glassPrimary(isLightMode: ctx.isLightMode)
        let gs = GlyphVibrancy.glassSecondary(isLightMode: ctx.isLightMode)
        ctx.drawSymbol("hand.draw.fill", centerXPt: Float(orbRect.midX), centerYPt: Float(orbRect.midY - 6), pointSize: 16, role: .semibold, color: gp.color, layer: .glassChrome, vibrancy: gp.vibrancy)
        let dragW = Float(ctx.atlas.measureWidth(text: "DRAG", role: .bold, sizePt: 10))
        ctx.drawText("DRAG", xPt: Float(orbRect.midX) - dragW * 0.5, yPt: Float(orbRect.midY + 11), role: .bold, sizePt: 10, color: gs.color, layer: .glassChrome, vibrancy: gs.vibrancy)

        // Bottom controls inside stage: Frost slider + Photo switch + Orbit toggle
        let ctrlY = fullStage.maxY - 46
        let photoBtn = CGRect(x: fullStage.minX + 12, y: ctrlY, width: 92, height: 32)
        let orbitBtn = CGRect(x: fullStage.maxX - 96, y: ctrlY, width: 84, height: 32)
        ctx.button(id: "ios_glass_photo", rect: photoBtn, label: "Photo", symbol: "photo.fill", style: .glass, isHovered: pressedID == "ios_glass_photo", fontSizePt: 11.5, radiusPt: 16, layer: .glassChrome, zOrder: 90)
        ctx.button(id: "ios_glass_orbit", rect: orbitBtn, label: glassAutoOrbit ? "Orbit" : "Drag", style: glassAutoOrbit ? .accent : .glass, isHovered: pressedID == "ios_glass_orbit", fontSizePt: 11.5, radiusPt: 16, layer: .glassChrome, zOrder: 90)

        let sliderR = CGRect(x: photoBtn.maxX + 8, y: ctrlY, width: max(80, orbitBtn.minX - photoBtn.maxX - 16), height: 32)
        glassFrostRect = sliderR
        ctx.addLiquidGlass(sliderR, radiusPt: 16, layer: .glassChrome)
        let trackR = CGRect(x: sliderR.minX + 14, y: sliderR.midY - 2, width: sliderR.width - 28, height: 4)
        ctx.addRect(trackR, radiusPt: 2, fill: ctx.palette.borderStrong, layer: .glassChrome)
        let fillW = trackR.width * CGFloat(glassFrost)
        ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 4), radiusPt: 2, fill: ctx.palette.accent, layer: .glassChrome)
        ctx.addRect(CGRect(x: trackR.minX + fillW - 7, y: sliderR.midY - 7, width: 14, height: 14), radiusPt: 7, fill: SIMD4(1, 1, 1, 0.96), layer: .glassChrome)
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
        let paperFill = ctx.isLightMode ? SIMD4<Float>(0.99, 0.985, 0.97, 1) : SIMD4<Float>(0.11, 0.115, 0.13, 1)
        let inkColor = ctx.isLightMode ? SIMD4<Float>(0.10, 0.11, 0.13, 0.95) : SIMD4<Float>(0.93, 0.94, 0.96, 0.94)
        ctx.addSoftShadow(cardR, radiusPt: 22, sigmaPt: 18, offsetYPt: 8, color: SIMD4(0, 0, 0, ctx.isLightMode ? 0.10 : 0.34))
        ctx.addRect(cardR, radiusPt: 22, fill: paperFill, border: ctx.palette.borderStrong, borderWidthPt: 0.75, continuous: true)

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

        // Refractive Liquid Glass Orb
        let orbRect = CGRect(
            x: CGFloat(reflowOrbCenter.x - reflowOrbR),
            y: CGFloat(reflowOrbCenter.y - reflowOrbR),
            width: CGFloat(reflowOrbR * 2),
            height: CGFloat(reflowOrbR * 2)
        )
        ctx.addSoftShadow(orbRect, radiusPt: reflowOrbR, sigmaPt: 18, offsetYPt: 10, color: SIMD4(0, 0, 0, ctx.isLightMode ? 0.18 : 0.44), layer: .baseChrome)
        ctx.addLiquidGlass(orbRect, radiusPt: reflowOrbR, layer: .glassChrome)

        let btnW: CGFloat = 108
        ctx.button(id: "ios_reflow_drift", rect: CGRect(x: cardR.maxX - btnW - 14, y: cardR.maxY - 40, width: btnW, height: 28), label: reflowAutoDrift ? "Auto-Drift" : "Free Drag", style: reflowAutoDrift ? .accent : .glass, isHovered: pressedID == "ios_reflow_drift", fontSizePt: 11.5, radiusPt: 14, layer: .glassChrome, zOrder: 90)
    }

    // MARK: - Simultaneous Multi-Touch Handling (Thumb 1: Gestures, Thumb 2: 40-Year Era Scrubber)

    private func updateEraFromTouch(_ pt: CGPoint) {
        guard eraTrackRect.width > 10 else { return }
        let frac = Float(max(0, min(1, (pt.x - eraTrackRect.minX) / eraTrackRect.width)))
        eraProgress = frac * AppleUIEra.maxProgress
        let nearest = Int(eraProgress.rounded())
        if nearest != lastHapticEraIdx {
            lastHapticEraIdx = nearest
            hapticSelection.selectionChanged()
        }
    }

    func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
        if eraTouchID == nil && eraTrackRect.width > 10 && eraTrackRect.insetBy(dx: -14, dy: -14).contains(pointPt) {
            eraTour.isRunning = false
            eraTouchID = id
            updateEraFromTouch(pointPt)
            return true
        }
        guard primaryTouchID == nil else { return false }
        let claimed = handleTouchBegan(pointPt: pointPt, time: time)
        if claimed { primaryTouchID = id }
        return claimed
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
        case .swipe:
            if !swipeToastRect.isEmpty && swipeToastRect.contains(pointPt) { return false }
            if swipeListClip.contains(pointPt) { return true }
            return false
        case .grid:
            if gridHeroIndex != nil { return false }
            if gridClip.contains(pointPt) {
                touchAxis = .vertical
                gridScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: true, isGestureEnded: false)
                return true
            }
            return false
        case .glass:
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
        case .grid:
            if case .vertical = touchAxis {
                gridScroll.applyDelta(-dy, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: false)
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
        case .vertical:
            if activeTab == .swipe {
                swipeScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: true)
                if !cancelled && abs(relVelY) > 60 { swipeScroll.velocity = -relVelY }
            } else if activeTab == .grid {
                gridScroll.applyDelta(0, isPreciseTrackpad: true, isGestureBegan: false, isGestureEnded: true)
                if !cancelled && abs(relVelY) > 60 { gridScroll.velocity = -relVelY }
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
            let slot = gridSlotRects[idx]
            let contentTop = max(lastSafeArea.top, 20) + 52
            gridHeroOrigin = CGRect(x: slot.minX, y: contentTop + slot.minY - CGFloat(gridScroll.offset), width: slot.width, height: slot.height)
            gridHeroIndex = idx
            gridHeroSpring.snap(to: 0)
            gridHeroSpring.animate(to: 1)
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
            case "grid": controller.setInitialTab(.grid)
            case "glass": controller.setInitialTab(.glass)
            case "reflow": controller.setInitialTab(.reflow)
            default: controller.setInitialTab(.swipe)
            }
        }
        if let ei = args.firstIndex(of: "--era"), ei + 1 < args.count,
           let parsedEra = AppleUIEra.parseCLI(args[ei + 1]) {
            controller.eraProgress = parsedEra
        }
        if args.contains("--light") {
            canvas.followSystemAppearance = false
            canvas.isLightMode = true
        }
        self.canvasView = canvas
        self.view = canvas
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        canvasView?.isLightMode == true ? .darkContent : .lightContent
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
