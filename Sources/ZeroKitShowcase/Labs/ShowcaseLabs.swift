import AppKit
import AVFoundation
import CoreVideo
import Foundation
import Metal
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitAutomation
import ZeroKitUI
import ZeroKitBlocks
import ZeroKitMac
import simd

public enum ShowcaseTab: Int, CaseIterable, Sendable {
    case resizeDuel = 0
    case liquidGlassMedia = 1
    case virtualFeedPinch = 2
    case textImeAccessibility = 3
    case idleAndAgent = 4
    case collectionGrid = 5
    case beyondCoreAnimation = 6
    case millionCellSheet = 7
    case zipperDiff = 8
    case livingTextXRay = 9
    case macOSControls = 10
    case timeMachine = 11
    case infiniteCanvas = 12
    case blueprints = 13

    public static let primaryTabs: [ShowcaseTab] = [
        .collectionGrid,
        .virtualFeedPinch,
        .liquidGlassMedia,
        .beyondCoreAnimation,
        .infiniteCanvas,
        .blueprints,
        .textImeAccessibility,
        .timeMachine,
        .idleAndAgent
    ]

    public var title: String {
        switch self {
        case .resizeDuel: return "Resize"
        case .virtualFeedPinch: return "Lists"
        case .collectionGrid: return "Grid"
        case .liquidGlassMedia: return "Glass"
        case .beyondCoreAnimation: return "Motion"
        case .macOSControls: return "Controls"
        case .textImeAccessibility: return "Text"
        case .idleAndAgent: return "Agent"
        case .millionCellSheet: return "Cells"
        case .zipperDiff: return "Zipper"
        case .livingTextXRay: return "X-Ray"
        case .timeMachine: return "Time Machine"
        case .infiniteCanvas: return "Canvas"
        case .blueprints: return "UI Kit"
        }
    }

    public var shortID: String {
        switch self {
        case .resizeDuel: return "tab_resize"
        case .liquidGlassMedia: return "tab_glass"
        case .virtualFeedPinch: return "tab_feed"
        case .textImeAccessibility: return "tab_text"
        case .idleAndAgent: return "tab_agent"
        case .collectionGrid: return "tab_grid"
        case .beyondCoreAnimation: return "tab_motion"
        case .millionCellSheet: return "tab_sheet"
        case .zipperDiff: return "tab_zipper"
        case .livingTextXRay: return "tab_living"
        case .macOSControls: return "tab_controls"
        case .timeMachine: return "tab_timemachine"
        case .infiniteCanvas: return "tab_canvas"
        case .blueprints: return "tab_blueprints"
        }
    }

    public var symbol: String {
        switch self {
        case .resizeDuel: return "arrow.up.left.and.arrow.down.right"
        case .liquidGlassMedia: return "sparkles"
        case .virtualFeedPinch: return "list.bullet.rectangle"
        case .textImeAccessibility: return "character.cursor.ibeam"
        case .idleAndAgent: return "bolt.batteryblock"
        case .collectionGrid: return "square.grid.3x2"
        case .beyondCoreAnimation: return "drop.fill"
        case .millionCellSheet: return "tablecells"
        case .zipperDiff: return "rectangle.compress.vertical"
        case .livingTextXRay: return "square.3.layers.3d"
        case .macOSControls: return "switch.2"
        case .timeMachine: return "clock.arrow.circlepath"
        case .infiniteCanvas: return "scribble.variable"
        case .blueprints: return "square.stack.3d.up"
        }
    }
}

/// Shared data model for Lab 3's 10,000-row virtualized feed.
public struct FeedItem: Sendable {
    public let index: Int
    public let title: String
    public let tag: String
    public let body: String
    public let codeSnippet: String?
    public let timestamp: String
    public let isHighlighted: Bool
}

/// Generates 10,000 deterministic mixed-height items in < 4ms for Lab 3.
public enum ShowcaseFixtures {
    public static func make10kFeed() -> [FeedItem] {
        let tags = ["metal.encode", "kawase.blur", "flex.solve", "coretext.atlas", "spring.120hz", "ax.lazy"]
        let snippets = [
            "out.position = float4(ndc * clipW, 0.0, clipW);",
            "let range = virtualList.visibleRange(scrollOffsetY: y, viewportHeight: h)",
            "metalLayer.presentsWithTransaction = true; cmdBuf.waitUntilScheduled()",
            "if !needsFrame && idle >= 1.2 { displayLink.isPaused = true }"
        ]
        var items: [FeedItem] = []
        items.reserveCapacity(10_000)
        for i in 0..<10_000 {
            let hasCode = (i % 4 == 0)
            let tag = tags[i % tags.count]
            let body = hasCode
                ? "Row #\(i + 1): Zero-diffing O(log N) prefix-sum virtualization renders only visible rows at 120Hz with 0 AppKit views and 0 glyph atlas resets."
                : "Row #\(i + 1): Pure-Metal unidirectional scene graph — sub-millisecond GPU encode, Display P3 output, and deterministic headless verification."
            items.append(FeedItem(
                index: i,
                title: "Frame Graph Telemetry Event #\(i + 1)",
                tag: tag,
                body: body,
                codeSnippet: hasCode ? snippets[(i / 4) % snippets.count] : nil,
                timestamp: String(format: "%02d:%02d.%03d", (i / 60) % 24, i % 60, (i * 37) % 1000),
                isHighlighted: (i % 11 == 0)
            ))
        }
        return items
    }

    public static let multilingualSampleText: String = """
ZeroKit — One Metal canvas. Zero NSTextViews.

• Swedish & dead keys: Ångström, Örebro, Älvsjö (try Option+A / Option+U!)
• Japanese IME: 日本語のテキスト入力とリアルタイム変換をMetalだけで描画します。
• Chinese IME: 直接使用 Metal 渲染，零 AppKit 控件，流畅实时排版。
• Korean Hangul: 애플 실리콘에서 네이티브 메탈로 렌더링되는 한글 텍스트 엔진.
• Arabic RTL: واجهة مستخدم سريعة بالـ Metal بدون NSTextView
• Greek & Math: α + β → ∑ ∫ ≠ ∞ — crisp 2x Retina CoreText shaping.
• Color Emoji: 🚀 ✨ 🎨 ⚡️ 🇸🇪 — native Apple Color Emoji & SF Symbols.
"""
}

/// Complete 10-lab renderer + interaction state for `ZeroKitShowcase`.
@MainActor
public final class ShowcaseController: ZeroKitPageController {
    public weak var canvasView: ZeroKitCanvasView? {
        didSet {
            var hooks = ShowcaseRenderHooks.makeARExtrusionHooks()
            let arPreGlass = hooks.preGlass
            hooks.preGlass = { [weak self] pass in
                var draws = arPreGlass?(pass) ?? 0
                if let self, self.activeTab == .blueprints, self.lab15Blueprints.active == .stamps {
                    let stamps = self.lab15Blueprints.stamps
                    if stamps.paperStock == .photoMemory && stamps.photoTexture == nil {
                        stamps.photoTexture = ShowcasePhotoLibrary.shared.texture(named: "01_tokyo_rain.jpg", device: pass.commandBuffer.device)
                    }
                    draws += stamps.encode(into: pass)
                }
                return draws
            }
            hooks.background = { [weak self] pass in
                guard let self, self.activeTab == .infiniteCanvas,
                      self.lab14Canvas.gpuBackdropEnabled,
                      self.canvasGPUWave.isReady(for: pass.commandBuffer.device) else { return 0 }
                return self.canvasGPUWave.encode(
                    into: pass,
                    isLightMode: self.canvasView?.isLightMode ?? false,
                    cameraOrigin: self.lab14Canvas.camera.originWorldPt,
                    cameraZoom: self.lab14Canvas.camera.zoom
                )
            }
            canvasView?.renderHooks = hooks
            canvasView?.onBehindWindowLumaChanged = { [weak self] luma, isLight in
                guard let self else { return }
                self.handleLiveBehindWindowLumaUpdate(luma: luma, isLight: isLight)
            }
            canvasView?.onBeforeFrameRender = { [weak self] now in
                self?.prepareVBlankWindowFrame(now: now) ?? false
            }
            canvasView?.onDidCommitFrame = { [weak self] totalAppWorkMs, m in
                self?.didCommitFrame(totalAppWorkMs: totalAppWorkMs, cpuEncodeMs: m.cpuEncodeMs, gpuExecMs: m.gpuTimingValid ? m.gpuExecMs : nil)
            }
            canvasView?.compositor.onFrameCompleted = { [weak self] _, gpuMs in
                guard let gpuMs else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.isCalendarActive, self.lab13Calendar.isStressTestRunning else { return }
                    self.lab13Calendar.recordStressGPUFrame(gpuMs: gpuMs)
                }
            }
            if let dev = canvasView?.compositor.device, lab14Canvas.gpuBackdropEnabled {
                _ = canvasGPUWave.warmUp(device: dev)
            }
        }
    }
    public weak var hostWindow: NSWindow? {
        didSet {
            syncStampLidSensor()
        }
    }
    public let swiftUIModel: SwiftUIComparisonModel
    public var onSwiftUIModeChanged: ((SwiftUIComparisonModel.Mode) -> Void)?
    public var onWindowShatterChanged: ((Bool) -> Void)?
    public let windowShatter = WindowShatterEngine()
    private var lastTopBarBodyRects: [String: CGRect] = [:]
    private var lastFooterBodyRects: [String: CGRect] = [:]
    private var pendingShatterClickHitID: String?
    private var pendingShatterClickModifiers: KeyModifiers = []
    private var pendingShatterClickCount: Int = 1
    private var pendingTabAfterReform: ShowcaseTab?
    private var pendingMotionModeAfterReform: BeyondCoreAnimationLab.Mode?
    private var pendingWindowActionAfterReform: String?

    public var activeTab: ShowcaseTab = .collectionGrid {
        didSet {
            if activeTab != oldValue {
                // However the switch happened, returning later must not find a stranded drag.
                cancelActiveGestures()
                syncStampLidSensor()
            }
        }
    }
    public var activeTheme: Theme = .apple {
        didSet {
            lab15Blueprints.settings.prefs.selectedTheme = activeTheme
        }
    }
    public let lab15Blueprints = BlueprintsGalleryLab()
    private let stampThudSound = StampThudSound()
    private let lidAngleSensor = MacBookLidAngleSensor()
    private var lidTiltEnabled: Bool = false
    public let inspectorOverlay = InspectorOverlay(isEnabled: false)
    public var showTelemetryHUD: Bool = true
    public var showHeadlessWindowChrome: Bool = false
    public var showTelemetryPopover: Bool = false
    private var lastTelemetryPopoverRect: CGRect? = nil
    private var cachedMemUsage: (rssMB: Double, footprintMB: Double) = (0, 0)
    private var lastMemSampleTime: CFTimeInterval = 0
    public var showCommandPalette: Bool = false
    private var commandPaletteSelectedIndex: Int = 0
    private var activeScrollbarDrag: (id: String, grabOffset: CGFloat, geom: ScrollbarGeometry)?

    // 40-Year Apple UI Era Time-Slider (0.0=1984 System 1 ... 5.0=2026 Liquid Glass)
    public var eraProgress: Float = AppleUIEra.maxProgress
    public var showEraScrubber: Bool = false
    private var eraTour = AppleUIEraTour()
    private var isDraggingEraScrubber: Bool = false
    private var eraTrackRect: CGRect = .zero
    private var eraBarRect: CGRect = .zero
    public let lab12TimeMachine = Lab12TimeMachineDesktop()
    private var lastPointerPt: CGPoint? = nil

    // Lab 1: Resize Duel (defaults to live side-by-side SwiftUI comparison when hostWindow != nil)
    public var duelScroll = ScrollAxisState()
    public var duelHover = HoverAnimator()
    private var duelCardRects: [String: CGRect] = [:]
    public var showSwiftUIDuel: Bool = true
    public var isResizeTortureRunning: Bool = false
    private var resizeTortureStart: CFTimeInterval = 0
    private var resizeTortureStartFrames: Int = 0
    private var resizeTortureGpuSumMs: Double = 0
    private var resizeTortureGpuSamples: Int = 0
    private let resizeTortureDuration: CFTimeInterval = 5.0
    public private(set) var lastResizeAvgFPS: Double?
    public private(set) var lastResizeAvgGpuMs: Double?
    public private(set) var lastResizeDurationSec: Double?
    public private(set) var lastResizeTestSummary: String?
    public private(set) var lastResizeTab: ShowcaseTab?

    // Timed 5.0s Benchmarks for Lists & Grid (tick Scroll + Resize simultaneously!)
    public var listsTestScrollEnabled: Bool = true
    public var listsTestResizeEnabled: Bool = false
    public var gridTestScrollEnabled: Bool = true
    public var gridTestResizeEnabled: Bool = false
    public var isListsScrollTestRunning: Bool = false
    private var listsScrollTestStart: CFTimeInterval = 0
    private var listsScrollTestStartFrames: Int = 0
    private var listsScrollTestGpuSumMs: Double = 0
    private var listsScrollTestGpuSamples: Int = 0
    public private(set) var lastListsAvgFPS: Double?
    public private(set) var lastListsAvgGpuMs: Double?

    public var showSwiftUIGridTwin: Bool = true
    public var isGridScrollTestRunning: Bool = false
    public var isSwiftUIGridScrollTestRunning: Bool = false
    private var isResizeTortureSwiftUIOnly: Bool = false
    private var swiftUIGridTestStart: CFTimeInterval = 0
    private var swiftUIGridTestTicks: Int = 0
    private var gridScrollTestStart: CFTimeInterval = 0
    private var gridScrollTestStartFrames: Int = 0
    private var gridScrollTestGpuSumMs: Double = 0
    private var gridScrollTestGpuSamples: Int = 0
    public private(set) var lastGridAvgFPS: Double?
    public private(set) var lastGridAvgGpuMs: Double?
    private let scrollTestDuration: CFTimeInterval = 5.0
    private var resizeOriginFrame: NSRect = .zero
    private var resizeScreenVisible: NSRect = .zero
    private var resizeTortureHadShadow: Bool = true

    // Lab 2: Liquid Glass (full-bleed real photography + default side-by-side macOS Glass A/B + randomized Blind Test)
    public var glassBackdropStyle: BackdropStyle = .vividPrism
    public var glassSceneIndex: Int = 0 // 0: Reinefjord Twilight, 1: Optical Caustics, 2: Greenhouse Dew, 3: Yanaka Rain, 4: Live Motion, 5: Parity Twin
    public var glassBlindTest: Bool = false
    public var glassBlindSwapped: Bool = false
    public var glassBlindRevealed: Bool = false
    public var glassBlindOutcomeText: String?
    public var glassCardOffset = CGPoint.zero
    private var isDraggingGlassCard: Bool = false
    private var glassCardDragStartPt: CGPoint = .zero
    private var glassCardDragStartOffset: CGPoint = .zero
    private var lastGlassCardRect: CGRect = .zero
    private var lastGlassStageRect: CGRect = .zero
    private var lastGlassBaseCardRect: CGRect = .zero
    private var lastGlassCardIsLiveAB: Bool = false
    public var glassHover = HoverAnimator()
    private var glassCardRects: [String: CGRect] = [:]
    public var showNativeGlassAB: Bool = true
    public var videoProvider: VideoTextureProvider?
    private var cachedVideoFrame: VideoTextureProvider.VideoFrameTextures?
    private var videoPhase: Float = 0
    private var lastVideoUpdate: CFTimeInterval = 0
    private var videoFrameCounter: Int = 0
    public var glassStrength: Float = 1.0
    /// Optional live override from Settings → Appearance → Liquid Glass Tint (`nil` follows macOS System Settings).
    public var glassTintOverride: Float? = nil
    public var isVideoPlaying: Bool = true
    public enum GlassLabMode: String, CaseIterable, Sendable {
        case photo = "Photo Glass"
        case desktop = "Desktop Glass"
        case lumaVibrancy = "Luma Vibrancy"
    }
    public var glassLabMode: GlassLabMode = .photo
    public var desktopBackdropPreset: Int = 0 // 0 = Opaque/Photo, 1 = Public NSGlassEffectView, 2 = Private CABackdropLayer, 3 = Luma-Driven SurfaceMaterial
    public var desktopGlassUsesCABackdrop: Bool = true
    public var tracksBehindWindowLumaEnabled: Bool = true
    public var lumaDemoExaggerated: Bool = true
    public var lumaDemoAutoSweep: Bool = false
    public var lumaSweepPhase: Float = 0.0
    public var lumaFeedScroll = ScrollAxisState()
    public var lumaFeedManualScroll: Bool = false
    public var lumaHeroPillClicks: Int = 0
    private var lumaAnimCurrent: Float = 0.15
    private var lumaAnimTarget: Float = 0.15
    private var polarityAnimCurrent: Float = 0.0
    private var polarityAnimTarget: Float = 0.0
    private var lumaAnimInitialized: Bool = false
    private var lastAppliedLumaMaterialPolarity: Bool? = nil
    private var lastAppliedLumaMaterialBucket: Int? = nil
    private var lastAppliedLumaMaterialExaggerated: Bool? = nil
    public var caBackdropBlurRadius: CGFloat = 26.0
    public var caBackdropSaturation: CGFloat = 1.75

    // Lab 3: Lists — defaults to lean 100k Variable-Height Activity Feed + 10 MB / 100 MB Rich Markdown
    public let lab3Markdown = Markdown100MBLab(initialPreset: .mb10, startInFeed: true)
    public var showSwiftUIFeedTwin: Bool = false

    // Lab 4: Native Text, IME, RTL & Live Accessibility
    public var mainEditor = TextEditorState(text: ShowcaseFixtures.multilingualSampleText)
    public var searchEditor = TextEditorState(text: "")
    public var commandEditor = TextEditorState(text: "")
    public var focusedEditorID: String? = "lab4_main_editor"
    private var savedEditorIDBeforePalette: String?
    private var editorContexts: [String: ActiveTextInputContext] = [:]
    private var draggingEditorID: String?
    public var selectableProse = NativeTextSelection()

    // Lab 5: Unified Agent Verification Tab (Click X-Ray + Headless & 0 Hz)
    public enum AgentSubMode: String, CaseIterable, Sendable {
        case clickXRay = "Click X-Ray"
        case headless = "Headless & 0 Hz"
    }
    public var agentSubMode: AgentSubMode = .clickXRay
    public var lastAgentSnapshotJSON: String = ""
    public var lastAgentSnapshotMs: Double = 0
    public var lastAgentSnapshotGpuMs: Double = 0
    public var lastAgentSnapshotSize: String = ""
    public var agentSnapshotCount: Int = 0
    public var agentJsonScroll = ScrollAxisState()

    // Labs 6–11: Council Viral Winners + 1:1 macOS 27 Controls Showcase
    public let lab6Grid = CollectionGridLab()
    public let lab7Motion = BeyondCoreAnimationLab()
    public let lab8Sheet = MillionCellSheetLab()
    public let lab9Zipper = ZipperDiffLab()
    public let lab10Living = LivingTextAndXRayLab()
    public let lab11Controls = MacOSControlsLab()
    public let lab14Canvas = InfiniteCanvasWhiteboardBlueprint()
    public let canvasGPUWave = CanvasGPUWaveBackdrop()
    public let lab13Calendar = Calendar36kLab()

    // Smooth 120Hz Liquid Glass top tab bar selection pill & LiftLayer scrub springs (snaps on first layout / resize)
    private var tabPillX = Spring1D.apple(response: 0.24, dampingFraction: 0.86, initial: 0)
    private var tabPillW = Spring1D.apple(response: 0.24, dampingFraction: 0.86, initial: 0)
    private var tabPillLift = Spring1D.apple(response: 0.18, dampingFraction: 0.84, initial: 0, epsilon: 0.003)
    private var tabPillStretch = Spring1D.apple(response: 0.24, dampingFraction: 0.68, initial: 0, epsilon: 0.002)
    private var tabPillInitialized: Bool = false
    private var lastTabBarLayoutWidth: CGFloat = 0
    private var lastTopNavRect: CGRect = .zero
    private var lastTopTabRects: [CGRect] = []
    private var lastTopNavTabs: [ShowcaseTab] = []
    private var isScrubbingTopTabs: Bool = false
    private var isDraggingTopTabScrub: Bool = false
    private var topTabScrubStartPt: CGPoint = .zero
    private var topTabScrubCenterX: CGFloat? = nil
    private var topTabScrubOverscrollPt: CGFloat = 0
    private var topTabScrubLastX: CGFloat = 0
    private var topTabScrubLastTime: Double = 0
    private var topTabScrubVelocity: Float = 0
    private var topTabScrubPressedTab: ShowcaseTab? = nil
    private var topTabBeforeScrub: ShowcaseTab? = nil

    public init(swiftUIModel: SwiftUIComparisonModel) {
        ShowcaseShaderSource.register()
        self.swiftUIModel = swiftUIModel
        lab7Motion.windowShatter = windowShatter
        lab7Motion.onEDRChanged = { [weak self] enabled in
            self?.canvasView?.enableEDR = enabled
        }
        swiftUIModel.markdownLab = lab3Markdown
        lab3Markdown.onRequestRender = { [weak self] in
            self?.canvasView?.requestRender()
        }
        lab11Controls.onSyncToSwiftUI = { [weak self] in
            guard let self else { return }
            self.lab11Controls.pushToSwiftUI(model: self.swiftUIModel)
        }
        swiftUIModel.onControlsChangedFromSwiftUI = { [weak self] in
            guard let self else { return }
            self.lab11Controls.syncFromSwiftUI(model: self.swiftUIModel)
            self.canvasView?.requestRender()
        }
        swiftUIModel.onToggleSwiftUIGridTest = { [weak self] in
            self?.toggleSwiftUIGridTest()
        }
        lab15Blueprints.controlsLab = lab11Controls
        lab15Blueprints.onActiveChanged = { [weak self] in
            guard let self else { return }
            self.syncStampLidSensor()
            if self.lab15Blueprints.active == .stamps, let dev = self.canvasView?.compositor.device {
                _ = self.lab15Blueprints.stamps.warmUp(device: dev)
            }
            self.syncSwiftUITwin()
            self.canvasView?.requestRender()
        }
        lidAngleSensor.onAngleChanged = { [weak self] angleDeg, tx, ty in
            guard let self, self.lidTiltEnabled else { return }
            self.lab15Blueprints.stamps.externalTiltLabel = String(format: "Lid %.0f°", angleDeg)
            self.lab15Blueprints.stamps.setExternalTilt(x: tx, y: ty)
            self.canvasView?.requestRender()
        }
        lab15Blueprints.stamps.onToggleTiltMode = { [weak self] in
            guard let self else { return }
            self.lidTiltEnabled = false
            self.lidAngleSensor.stop()
            self.lab15Blueprints.stamps.isExternalGyroActive = false
            self.lab15Blueprints.stamps.externalTiltLabel = nil
            self.lab15Blueprints.stamps.autoShimmer.toggle()
            self.canvasView?.requestRender()
        }
        lab15Blueprints.stamps.onStampPressed = { [weak self] finish in
            guard let self, self.hostWindow != nil else { return }
            self.stampThudSound.play(isFoil: finish.isFoil)
        }
        lab15Blueprints.settings.onThemeChanged = { [weak self] nextTheme in
            guard let self else { return }
            self.activeTheme = nextTheme
            self.canvasView?.requestRender()
        }
        lab15Blueprints.settings.onGlassTintChanged = { [weak self] nextTint in
            guard let self else { return }
            self.glassTintOverride = nextTint
            self.canvasView?.requestRender()
        }
        lab15Blueprints.onToggleInspector = { [weak self] in
            guard let self else { return }
            self.inspectorOverlay.isEnabled.toggle()
            self.lab15Blueprints.isInspectorEnabled = self.inspectorOverlay.isEnabled
            self.canvasView?.requestRender()
        }
        lab15Blueprints.behaviorsProof.onMoveFocus = { [weak self] id in
            self?.canvasView?.setKeyboardFocus(to: id)
        }
        lab15Blueprints.onOpenAnchoredMenu = { [weak self] menu, anchorRect in
            guard let self else { return }
            _ = self.canvasView?.openAnchoredGlassMenu(menu, anchorRectPt: anchorRect)
        }
        inspectorOverlay.onThemeCycle = { [weak self] nextTheme in
            guard let self else { return }
            self.activeTheme = nextTheme
            self.canvasView?.requestRender()
        }
    }

    private func syncStampLidSensor() {
        let shouldMonitor = (lidTiltEnabled && activeTab == .blueprints && lab15Blueprints.active == .stamps && hostWindow != nil)
        if shouldMonitor {
            if lidAngleSensor.start() {
                lab15Blueprints.stamps.autoShimmer = false
                lab15Blueprints.stamps.isExternalGyroActive = true
                if let deg = lidAngleSensor.currentAngleDeg {
                    lab15Blueprints.stamps.externalTiltLabel = String(format: "Lid %.0f°", deg)
                }
            }
        } else {
            lidAngleSensor.stop()
            if lab15Blueprints.stamps.externalTiltLabel != nil {
                lab15Blueprints.stamps.externalTiltLabel = nil
                lab15Blueprints.stamps.isExternalGyroActive = false
            }
        }
    }

    private var isMillionCellsActive: Bool {
        activeTab == .millionCellSheet || (activeTab == .collectionGrid && lab6Grid.viewMode == .millionCells)
    }

    private var isCalendarActive: Bool {
        activeTab == .collectionGrid && lab6Grid.viewMode == .calendar
    }

    private var isEmbeddedReflowActive: Bool {
        activeTab == .beyondCoreAnimation && lab7Motion.mode == .reflow
    }

    public var hasActiveVideo: Bool {
        switch activeTab {
        case .liquidGlassMedia: return isVideoPlaying && glassSceneIndex == 4
        case .collectionGrid: return lab6Grid.viewMode == .gallery && lab6Grid.hasActiveVideo
        case .beyondCoreAnimation: return lab7Motion.mode == .reflow && lab10Living.hasActiveVideo
        case .livingTextXRay: return lab10Living.hasActiveVideo
        default: return false
        }
    }

    public func beginWindowShatter(windowOriginPt: CGPoint, windowSizePt: CGSize, canvasSizePt: CGSize, trafficLightCentersPt: [CGPoint]? = nil) {
        pendingTabAfterReform = nil
        pendingMotionModeAfterReform = nil
        pendingWindowActionAfterReform = nil
        activeTab = .beyondCoreAnimation
        lab7Motion.mode = .shardDissolve
        var initialRects: [String: CGRect] = [:]
        for (k, r) in lastTopBarBodyRects {
            initialRects[k] = r.offsetBy(dx: windowOriginPt.x, dy: windowOriginPt.y)
        }
        for (k, r) in lastFooterBodyRects {
            initialRects[k] = r.offsetBy(dx: windowOriginPt.x, dy: windowOriginPt.y)
        }
        for (k, r) in lab7Motion.lastModePillRectsPt {
            initialRects[k] = r.offsetBy(dx: windowOriginPt.x, dy: windowOriginPt.y)
        }
        if !lab7Motion.lastPhotoBtnRectPt.isEmpty {
            initialRects["btn_shatter_photo"] = lab7Motion.lastPhotoBtnRectPt.offsetBy(dx: windowOriginPt.x, dy: windowOriginPt.y)
        }
        if !lab7Motion.lastWindowShatterBtnRectPt.isEmpty {
            initialRects["btn_shatter_window"] = lab7Motion.lastWindowShatterBtnRectPt.offsetBy(dx: windowOriginPt.x, dy: windowOriginPt.y)
        }
        windowShatter.triggerShatter(
            windowOriginPt: windowOriginPt,
            windowSizePt: windowSizePt,
            canvasSizePt: canvasSizePt,
            initialBodyRects: initialRects,
            trafficLightCentersPt: trafficLightCentersPt
        )
        lab7Motion.syncShardsToWindowShatter(active: true, originDelta: windowOriginPt)
        canvasView?.requestRender(immediateWake: true)
    }

    public func triggerWindowReform() {
        guard windowShatter.phase == .shattered else { return }
        windowShatter.triggerReform()
        lab7Motion.syncShardsToWindowShatter(active: false)
        canvasView?.requestRender(immediateWake: true)
    }

    // MARK: - 120Hz Physics & Torture Test Step

    public func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        var active = false
        if eraTour.step(dt: dt, eraProgress: &eraProgress) { active = true }
        if tabPillInitialized {
            if tabPillX.step(dt: dt) { active = true }
            if tabPillW.step(dt: dt) { active = true }
        }
        let reduceMotionStep = (canvasView?.reduceMotion == true) || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotionStep {
            tabPillLift.snap(to: tabPillLift.target)
            tabPillStretch.snap(to: 0)
            topTabScrubVelocity = 0
        } else {
            let safeDt = max(0, min(0.05, dt.isFinite ? dt : 0))
            if isDraggingTopTabScrub && abs(topTabScrubVelocity) > 0.5 {
                let elapsed = ProcessInfo.processInfo.systemUptime - topTabScrubLastTime
                if elapsed > 0.032 {
                    topTabScrubVelocity *= exp(-safeDt * 18.0)
                    if abs(topTabScrubVelocity) < 0.5 { topTabScrubVelocity = 0 }
                    tabPillStretch.animate(to: min(1.0, abs(topTabScrubVelocity) / 900.0) * 0.14)
                }
            }
            if tabPillLift.step(dt: dt) { active = true }
            if tabPillStretch.step(dt: dt) { active = true }
        }

        switch activeTab {
        case .resizeDuel:
            if duelScroll.step(dt: dt) { active = true }
            if duelHover.step(dt: dt) { active = true }
        case .liquidGlassMedia:
            if glassHover.step(dt: dt) { active = true }
            if glassLabMode == .photo && isVideoPlaying && glassSceneIndex == 4 && (now - lastVideoUpdate) >= (1.0 / 32.0) {
                lastVideoUpdate = now
                videoPhase += 0.055
                updateProceduralVideoFrame()
            }
            if glassLabMode == .lumaVibrancy {
                if lumaDemoAutoSweep {
                    if lumaFeedManualScroll {
                        if lumaFeedScroll.step(dt: dt) { active = true }
                    } else {
                        lumaSweepPhase += dt * 0.62
                        if lumaSweepPhase > Float.pi * 2.0 {
                            lumaSweepPhase -= Float.pi * 2.0
                        }
                        let maxOff = max(1.0, lumaFeedScroll.maxOffset)
                        let targetOff = maxOff * (0.5 - 0.5 * cos(lumaSweepPhase))
                        lumaFeedScroll.snapTo(targetOff)
                        active = true
                    }
                    let sweepLuma = lumaFeedLumaAtScroll(scrollY: lumaFeedScroll.offset)
                    if tracksBehindWindowLumaEnabled {
                        canvasView?.setExternalBehindWindowLuma(sweepLuma)
                        lumaAnimTarget = sweepLuma
                        let curIsLight = polarityAnimTarget >= 0.5
                        let nextIsLight = curIsLight ? (sweepLuma > 0.46) : (sweepLuma >= 0.58)
                        polarityAnimTarget = nextIsLight ? 1.0 : 0.0
                    }
                }
                if lumaAnimInitialized {
                    let k = 1.0 - exp(-min(0.05, max(0.001, dt)) * 13.5)
                    let dLuma = lumaAnimTarget - lumaAnimCurrent
                    if abs(dLuma) > 0.0015 {
                        lumaAnimCurrent += dLuma * k
                        active = true
                    } else {
                        lumaAnimCurrent = lumaAnimTarget
                    }
                    let dPol = polarityAnimTarget - polarityAnimCurrent
                    if abs(dPol) > 0.0015 {
                        polarityAnimCurrent += dPol * k
                        active = true
                    } else {
                        polarityAnimCurrent = polarityAnimTarget
                    }
                }
            }
        case .virtualFeedPinch:
            if isListsScrollTestRunning {
                let elapsed = now - listsScrollTestStart
                if elapsed >= scrollTestDuration {
                    stopListsScrollTest()
                } else {
                    let frac = Float(0.5 - 0.5 * cos(elapsed * 2.1))
                    lab3Markdown.scroll.snapTo(lab3Markdown.scroll.maxOffset * frac)
                    if showSwiftUIFeedTwin {
                        let maxTarget = (lab3Markdown.listMode == .feed100k)
                            ? 2400
                            : min(max(0, lab3Markdown.blocks.count - 1), 2400)
                        swiftUIModel.listsScrollTargetRow = Int(frac * Float(maxTarget))
                    }
                    active = true
                }
            }
            if lab3Markdown.step(dt: dt) { active = true }
        case .textImeAccessibility:
            break
        case .idleAndAgent:
            if agentSubMode == .clickXRay {
                lab10Living.subMode = .ghostClickXRay
                if lab10Living.step(dt: dt, now: now, device: canvasView?.compositor.device) { active = true }
            } else {
                if agentJsonScroll.step(dt: dt) { active = true }
            }
        case .collectionGrid:
            if lab6Grid.viewMode == .millionCells {
                if lab8Sheet.step(dt: dt) { active = true }
            } else if lab6Grid.viewMode == .calendar {
                if lab13Calendar.step(dt: dt, now: now) { active = true }
            } else {
                if isGridScrollTestRunning {
                    let elapsed = now - gridScrollTestStart
                    if elapsed >= scrollTestDuration {
                        stopGridScrollTest()
                    } else {
                        let frac = Float(0.5 - 0.5 * cos(elapsed * 2.2))
                        // Isolated ZeroKit test: never drive SwiftUI on the shared main thread!
                        lab6Grid.scroll.snapTo(lab6Grid.scroll.maxOffset * frac)
                        active = true
                    }
                }
                if isSwiftUIGridScrollTestRunning {
                    let elapsed = now - swiftUIGridTestStart
                    if elapsed >= scrollTestDuration {
                        stopSwiftUIGridTest()
                    } else {
                        swiftUIGridTestTicks += 1
                        let frac = Float(0.5 - 0.5 * cos(elapsed * 2.2))
                        if gridTestScrollEnabled || !gridTestResizeEnabled {
                            swiftUIModel.gridScrollTargetItem = Int(frac * 1999.0)
                        }
                        active = true
                    }
                }
                if lab6Grid.step(dt: dt, now: now, device: canvasView?.compositor.device) { active = true }
            }
        case .beyondCoreAnimation:
            if lab7Motion.mode == .reflow {
                lab10Living.subMode = .livingText
                if lab10Living.step(dt: dt, now: now, device: canvasView?.compositor.device) { active = true }
            } else {
                let physicsViewport = windowShatter.isActive ? windowShatter.canvasSizePt : viewportPt
            if lab7Motion.step(dt: dt, viewportPt: physicsViewport, now: now) { active = true }
            }
        case .millionCellSheet:
            if lab8Sheet.step(dt: dt) { active = true }
        case .zipperDiff:
            if lab9Zipper.step(dt: dt) { active = true }
        case .livingTextXRay:
            if lab10Living.step(dt: dt, now: now, device: canvasView?.compositor.device) { active = true }
        case .macOSControls:
            if lab11Controls.step(dt: dt) { active = true }
            // Animate 2001 OS X Aqua pulsing blue default button & Barber-Pole progress bar smoothly (unless Reduce Motion)
            if AppleUIEra.semanticWeights(for: eraProgress, timeline: .macOS).w01 > 0.25 && !lab11Controls.effectiveReduceMotion {
                active = true
            }
        case .timeMachine:
            if lab12TimeMachine.step(dt: dt, pointerPt: lastPointerPt, device: canvasView?.compositor.device) { active = true }
            if lab12TimeMachine.temporalVortexEnabled || showEraScrubber {
                eraProgress = lab12TimeMachine.eraProgress
            }
        case .infiniteCanvas:
            let rm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if lab14Canvas.step(dt: dt, reduceMotion: rm) { active = true }
            if lab14Canvas.gpuBackdropEnabled, let dev = canvasView?.compositor.device, canvasGPUWave.isReady(for: dev), !rm {
                canvasGPUWave.time += dt
                active = true
            }
        case .blueprints:
            let rm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if lab15Blueprints.step(dt: dt, reduceMotion: rm) { active = true }
            if lab15Blueprints.active == .controls && AppleUIEra.semanticWeights(for: eraProgress, timeline: .macOS).w01 > 0.25 && !lab11Controls.effectiveReduceMotion {
                active = true
            }
        }

        if windowShatter.isActive {
            let wsRes = windowShatter.step(dt: dt, pointerPt: lastPointerPt)
            if wsRes.active { active = true }
            if wsRes.justFinishedReforming {
                let nextTab = pendingTabAfterReform
                let nextMotionMode = pendingMotionModeAfterReform
                let nextWinAction = pendingWindowActionAfterReform
                pendingTabAfterReform = nil
                pendingMotionModeAfterReform = nil
                pendingWindowActionAfterReform = nil
                onWindowShatterChanged?(false)
                if let nextWinAction {
                    handleAction(id: nextWinAction, pointPt: .zero, modifiers: [], clickCount: 1)
                } else if let nextTab {
                    switchTab(nextTab)
                } else if let nextMotionMode {
                    lab7Motion.mode = nextMotionMode
                    canvasView?.requestRender(immediateWake: true)
                }
            }
        }
        return active
    }

    private func updateProceduralVideoFrame() {
        guard let dev = canvasView?.compositor.device else { return }
        if videoProvider == nil {
            videoProvider = VideoTextureProvider(device: dev)
        }
        videoFrameCounter += 1
        if videoFrameCounter % 60 == 0 {
            videoProvider?.flushCache()
        }
        if let pb = ShowcaseVideoFixture.makeProcedural420vBuffer(width: 320, height: 180, phase: videoPhase),
           let frame = videoProvider?.textures(from: pb) {
            cachedVideoFrame = frame
        }
    }

    // MARK: - Pure Frame Scene Construction

    public func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        editorContexts.removeAll(keepingCapacity: true)
        selectableProse.beginFrame()
        lastPointerPt = pointerPt
        ctx.ensureShowcasePreFinishRegistered()
        let activeEra = (activeTab == .timeMachine) ? lab12TimeMachine.eraProgress : eraProgress
        ctx.theme = activeTheme
        if let tintOverride = glassTintOverride {
            ctx.glassTintAmount = max(0, min(1, tintOverride))
        }
        ctx.setEraProgress(activeEra)
        // On Time Machine tab, keep outer ZeroKit window backdrop pure 2026 Dark/Light unless Temporal Vortex
        // is leaking into the app window (or the user explicitly scrubbed global ⌘E!).
        let lockOuterTimeMachineChrome = (activeTab == .timeMachine && !lab12TimeMachine.temporalVortexEnabled && !showEraScrubber && eraProgress >= AppleUIEra.identityThreshold)
        if lockOuterTimeMachineChrome {
            let modernBg = activeTheme.resolvePalette(isLight: isLightMode, reduceTransparency: ctx.reduceTransparency, increaseContrast: ctx.increaseContrast).canvasBg
            ctx.lockModernOuterBackdrop = true
            ctx.backdropAuxParams.x = 0.0
            ctx.backdrop.baseColor = modernBg
            ctx.clearColor = modernBg
        }

        // Adapt real outer macOS NSWindow corner radius & native traffic lights to the active synced era!
        if !windowShatter.isActive, let zkWin = hostWindow as? ZeroKitWindow {
            let effectiveOuterEra = lockOuterTimeMachineChrome ? AppleUIEra.maxProgress : activeEra
            zkWin.applyEraChrome(eraProgress: effectiveOuterEra, timeline: .macOS)
        }

        // Configure calm, restrained macOS backdrop per lab (zero purple aurora behind reading/list views!)
        switch activeTab {
        case .virtualFeedPinch, .macOSControls, .timeMachine, .infiniteCanvas, .blueprints:
            ctx.backdrop.style = .solid
            ctx.backdrop.intensity = 0.0
        case .collectionGrid:
            ctx.backdrop.style = .contours
            ctx.backdrop.intensity = 0.22
        case .resizeDuel, .textImeAccessibility, .idleAndAgent, .millionCellSheet, .zipperDiff, .livingTextXRay, .beyondCoreAnimation, .liquidGlassMedia:
            ctx.backdrop.style = .contours
            ctx.backdrop.intensity = 0.35
        }

        let winBounds: CGRect
        if windowShatter.isActive {
            ctx.setBackdropAlpha(0.0)
            windowShatter.drawBackingSquares(ctx: ctx, isLightMode: isLightMode)
            winBounds = CGRect(origin: windowShatter.windowOriginInCanvasPt, size: windowShatter.windowSizePt)
        } else {
            winBounds = CGRect(origin: .zero, size: viewportPt)
        }
        let topBarH: Float = 54
        let footerBarH: CGFloat = 40
        let contentTop = winBounds.minY + CGFloat(topBarH + 8)
        let contentRect = CGRect(x: winBounds.minX, y: contentTop, width: winBounds.width, height: max(100, winBounds.height - CGFloat(topBarH + 8) - footerBarH))
        ctx.recordNamedRect("content", rectPt: contentRect)

        // Render active lab content (layers 0..2 so top Liquid Glass bar refracts live scrolled content!)
        switch activeTab {
        case .resizeDuel:
            buildResizeDuelLab(ctx: ctx, rect: contentRect, hoveredID: hoveredID, focusedID: focusedID, pointerPt: pointerPt)
        case .liquidGlassMedia:
            buildLiquidGlassLab(ctx: ctx, rect: contentRect, hoveredID: hoveredID, focusedID: focusedID, pointerPt: pointerPt)
        case .virtualFeedPinch:
            lab3Markdown.hostWindow = hostWindow
            lab3Markdown.buildScene(
                ctx: ctx,
                rect: contentRect,
                hoveredID: hoveredID,
                showSwiftUITwin: showSwiftUIFeedTwin && hostWindow != nil && lab3Markdown.listMode != .benchmark && lab3Markdown.listMode != .stream,
                isIdleSuspended: canvasView?.isIdleSuspended ?? false,
                showCaret: canvasView?.isCaretBlinkVisible ?? true,
                isScrollTestRunning: isListsScrollTestRunning,
                isResizeTestRunning: isResizeTortureRunning,
                testScrollEnabled: listsTestScrollEnabled,
                testResizeEnabled: listsTestResizeEnabled,
                device: canvasView?.compositor.device
            )
        case .textImeAccessibility:
            buildTextAndAXLab(ctx: ctx, rect: contentRect, hoveredID: hoveredID, focusedID: focusedID)
        case .idleAndAgent:
            buildAgentTab(ctx: ctx, rect: contentRect, hoveredID: hoveredID, focusedID: focusedID)
        case .collectionGrid:
            let gridSplit = showSwiftUIGridTwin && hostWindow != nil && lab6Grid.viewMode == .gallery
            lab6Grid.buildScene(
                ctx: ctx,
                rect: contentRect,
                hoveredID: hoveredID,
                focusedID: focusedID,
                pointerPt: pointerPt,
                showSwiftUITwin: gridSplit,
                isScrollTestRunning: isGridScrollTestRunning,
                isResizeTestRunning: isResizeTortureRunning && !isResizeTortureSwiftUIOnly,
                testScrollEnabled: gridTestScrollEnabled,
                testResizeEnabled: gridTestResizeEnabled,
                device: canvasView?.compositor.device
            )
            if gridSplit {
                let splitX = floor(contentRect.width * 0.5) - 1
                ctx.addRect(CGRect(x: splitX, y: contentRect.minY, width: 1, height: contentRect.height), fill: ctx.palette.borderStrong, layer: .overlay)
            }
            if lab6Grid.viewMode == .millionCells {
                let sheetRect = CGRect(x: contentRect.minX, y: contentRect.minY + 46, width: contentRect.width, height: max(180, contentRect.height - 46))
                lab8Sheet.buildScene(ctx: ctx, rect: sheetRect, hoveredID: hoveredID, pointerPt: pointerPt, showCaret: canvasView?.isCaretBlinkVisible ?? true, device: canvasView?.compositor.device)
            } else if lab6Grid.viewMode == .calendar {
                let calBodyRect = CGRect(x: contentRect.minX, y: contentRect.minY + 46, width: contentRect.width, height: max(180, contentRect.height - 46))
                lab13Calendar.buildScene(
                    ctx: ctx,
                    toolbarRightMinX: lab6Grid.lastModePillsMaxXPt,
                    toolbarRect: lab6Grid.lastToolbarRectPt,
                    bodyRect: calBodyRect,
                    hoveredID: hoveredID,
                    pointerPt: pointerPt
                )
            }
        case .beyondCoreAnimation:
            lab7Motion.buildScene(ctx: ctx, rect: contentRect, hoveredID: hoveredID, pointerPt: pointerPt, device: canvasView?.compositor.device)
            if lab7Motion.mode == .reflow {
                lab10Living.subMode = .livingText
                lab10Living.buildEmbeddedLivingText(ctx: ctx, bar: lab7Motion.lastBarRectPt, stage: lab7Motion.stageRectPt, hoveredID: hoveredID, pointerPt: pointerPt, isResizeTestRunning: isResizeTortureRunning, showCaret: canvasView?.isCaretBlinkVisible ?? true, device: canvasView?.compositor.device)
            }
        case .millionCellSheet:
            lab8Sheet.buildScene(ctx: ctx, rect: contentRect, hoveredID: hoveredID, pointerPt: pointerPt, showCaret: canvasView?.isCaretBlinkVisible ?? true, device: canvasView?.compositor.device)
        case .zipperDiff:
            lab9Zipper.buildScene(ctx: ctx, rect: contentRect, hoveredID: hoveredID)
        case .livingTextXRay:
            lab10Living.buildScene(ctx: ctx, rect: contentRect, hoveredID: hoveredID, pointerPt: pointerPt, showCaret: canvasView?.isCaretBlinkVisible ?? true)
        case .macOSControls:
            let isKey = hostWindow?.isKeyWindow ?? true
            lab11Controls.buildScene(ctx: ctx, rect: contentRect, hoveredID: hoveredID, focusedID: focusedID, showCaret: canvasView?.isCaretBlinkVisible ?? true, isWindowActive: isKey, isSplitWithSwiftUI: hostWindow != nil)
        case .timeMachine:
            lab12TimeMachine.buildScene(ctx: ctx, rect: contentRect, hoveredID: hoveredID, pointerPt: pointerPt, device: canvasView?.compositor.device)
        case .infiniteCanvas:
            let waveReady = lab14Canvas.gpuBackdropEnabled && canvasGPUWave.isReady(for: canvasView?.compositor.device)
            lab14Canvas.gpuBackdropReady = waveReady
            if waveReady {
                ctx.skipDefaultBackdrop = true
            }
            lab14Canvas.draw(into: ctx, boundsPt: contentRect, hoveredID: hoveredID, focusedID: focusedID)
        case .blueprints:
            let isKey = hostWindow?.isKeyWindow ?? true
            let controlsSplit = isControlsSplitActive(forViewportWidth: viewportPt.width)
            if lab15Blueprints.active == .controls && hostWindow != nil && !showCommandPalette {
                let expectedMode: SwiftUIComparisonModel.Mode = controlsSplit ? .controlsShowcase : .hidden
                if swiftUIModel.mode != expectedMode {
                    DispatchQueue.main.async { [weak self] in
                        self?.syncSwiftUITwin()
                    }
                }
            }
            lab15Blueprints.isInspectorEnabled = inspectorOverlay.isEnabled
            lab15Blueprints.draw(
                into: ctx,
                rect: contentRect,
                hoveredID: hoveredID,
                focusedID: focusedID,
                pointerPt: pointerPt,
                showCaret: canvasView?.isCaretBlinkVisible ?? true,
                isWindowActive: isKey,
                isSplitWithSwiftUI: controlsSplit
            )
        }

        // Top Floating Apple Liquid Glass Navigation Bar + Footer + Overlays
        // On Time Machine tab, keep outer ZeroKit chrome pure 2026 Liquid Glass unless Temporal Vortex / top-right 🕒 is ON
        // (or user also scrubbed global ⌘E!).
        let drawChrome = {
            self.buildTopGlassBar(ctx: ctx, winBounds: winBounds, hoveredID: hoveredID, focusedID: focusedID)
            if self.showTelemetryHUD {
                self.buildTelemetryPill(ctx: ctx, winBounds: winBounds)
            }
            if self.showEraScrubber && self.activeTab != .timeMachine {
                self.buildEraScrubberBar(ctx: ctx, viewportPt: viewportPt, hoveredID: hoveredID)
            } else {
                self.eraTrackRect = .zero
                self.eraBarRect = .zero
            }
            if self.showCommandPalette {
                self.buildCommandPalette(ctx: ctx, viewportPt: viewportPt, hoveredID: hoveredID)
            }
        }
        if lockOuterTimeMachineChrome {
            ctx.withLockedModernChrome(drawChrome)
        } else if activeTab == .timeMachine && !lab12TimeMachine.temporalVortexEnabled {
            let savedEra = ctx.eraProgress
            ctx.setEraProgress(eraProgress)
            drawChrome()
            ctx.setEraProgress(savedEra)
        } else {
            drawChrome()
        }
        // Always keep backdrop alpha strictly 0 while shattered (even if user switches tabs or scrubs eras live!)
        if windowShatter.isActive {
            ctx.setBackdropAlpha(0.0)
        }
        // Global Metal DevTools Inspector Overlay (⌥⌘I) — suppressed while modal Command Palette is open,
        // anchored inside the Metal left half whenever a right-half SwiftUI comparison twin is mounted,
        // and automatically offset away from Performance & Power when both HUDs are open.
        if inspectorOverlay.isEnabled && !showCommandPalette {
            let inspVP: CGSize = (hostWindow != nil && swiftUIModel.mode != .hidden)
                ? CGSize(width: max(260, viewportPt.width * 0.5), height: viewportPt.height)
                : viewportPt
            inspectorOverlay.draw(
                into: ctx,
                viewportPt: inspVP,
                hoveredID: hoveredID,
                pointerPt: pointerPt,
                avoidBottomRightRectPt: showTelemetryPopover ? lastTelemetryPopoverRect : nil
            )
        }
    }

    // MARK: - macOS 26/27 Grouped Floating Liquid Glass Toolbar (0 NSToolbar!)

    private func buildTopGlassBar(ctx: RenderContext, winBounds: CGRect, hoveredID: String?, focusedID: String?) {
        let barY: CGFloat = winBounds.minY + 10
        let barH: CGFloat = 36
        let gap: CGFloat = 10
        let isHistoricalTop = !ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold
        let topSW = isHistoricalTop ? AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: .macOS) : (w84: Float(0), w97: Float(0), w01: Float(0), w07: Float(0), w12: Float(0), w14: Float(0), w26: Float(1))
        let snowW: Float = topSW.w07
        let yosW: Float = topSW.w14

        // Authentic Mac OS X 10.6 Snow Leopard edge-to-edge unified metallic anodized-silver Titlebar + Toolbar (#E2E2E2 -> #CECECE -> #B2B2B2 + #515151 bottom hairline!)
        if !windowShatter.isActive && snowW > 0.01 {
            let unifiedH: CGFloat = 54
            let uBar = CGRect(x: winBounds.minX, y: winBounds.minY, width: winBounds.width, height: unifiedH)
            let midH: CGFloat = 24
            ctx.addRect(CGRect(x: uBar.minX, y: uBar.minY, width: uBar.width, height: midH), fill: SIMD4<Float>(0.886, 0.886, 0.890, 1), fillBottom: SIMD4<Float>(0.808, 0.808, 0.814, 1), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: uBar.minX, y: uBar.minY + midH, width: uBar.width, height: unifiedH - midH), fill: SIMD4<Float>(0.808, 0.808, 0.814, 1), fillBottom: SIMD4<Float>(0.698, 0.698, 0.706, 1), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: uBar.minX, y: uBar.minY + 0.5, width: uBar.width, height: 1.0), fill: SIMD4<Float>(1, 1, 1, 0.72), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: uBar.minX, y: uBar.maxY - 1.0, width: uBar.width, height: 1.0), fill: SIMD4<Float>(0.318, 0.318, 0.325, 1.0), opacity: snowW, layer: .glassChrome, bypassStyleTransform: true)
        }
        // Authentic OS X 10.10 Yosemite edge-to-edge unified Titlebar + Toolbar (Light #ECECEE -> #D5D5DA / VibrantDark #36373C -> #292A2F!)
        if !windowShatter.isActive && yosW > 0.01 {
            let unifiedH: CGFloat = 54
            let uBar = CGRect(x: winBounds.minX, y: winBounds.minY, width: winBounds.width, height: unifiedH)
            let midH: CGFloat = 24
            let yosBarOpacity: Float = yosW
            let yosTop = ctx.palette.isLight ? SIMD4<Float>(0.925, 0.925, 0.933, 1) : SIMD4<Float>(0.212, 0.216, 0.235, 1)
            let yosMid = ctx.palette.isLight ? SIMD4<Float>(0.894, 0.894, 0.910, 1) : SIMD4<Float>(0.188, 0.192, 0.212, 1)
            let yosBot = ctx.palette.isLight ? SIMD4<Float>(0.835, 0.835, 0.855, 1) : SIMD4<Float>(0.161, 0.165, 0.184, 1)
            let yosTopHi = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 0.80) : SIMD4<Float>(1, 1, 1, 0.14)
            let yosBotRule = ctx.palette.isLight ? SIMD4<Float>(0.706, 0.706, 0.729, 1.0) : SIMD4<Float>(0.078, 0.082, 0.094, 1.0)
            ctx.addRect(CGRect(x: uBar.minX, y: uBar.minY, width: uBar.width, height: midH), fill: yosTop, fillBottom: yosMid, opacity: yosBarOpacity, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: uBar.minX, y: uBar.minY + midH, width: uBar.width, height: unifiedH - midH), fill: yosMid, fillBottom: yosBot, opacity: yosBarOpacity, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: uBar.minX, y: uBar.minY + 0.5, width: uBar.width, height: 1.0), fill: yosTopHi, opacity: yosBarOpacity, layer: .glassChrome, bypassStyleTransform: true)
            ctx.addRect(CGRect(x: uBar.minX, y: uBar.maxY - 1.0, width: uBar.width, height: 1.0), fill: yosBotRule, opacity: yosBarOpacity, layer: .glassChrome, bypassStyleTransform: true)
        }

        // Seamless continuously-morphing clickable outer window stoplights when Sync Style / ⌘E is active!
        // Reads exact live native button frames from ZeroKitWindow so there is 0.0 px jump or double-vision!
        if !windowShatter.isActive && (isHistoricalTop || (hostWindow == nil && showHeadlessWindowChrome)) {
            let sw = topSW
            let nativeFrames: [CGRect]
            if let zkWin = hostWindow as? ZeroKitWindow, let cv = canvasView {
                let f = zkWin.nativeStoplightFrames(in: cv)
                nativeFrames = (f.count == 3) ? f : [
                    CGRect(x: winBounds.minX + 14, y: winBounds.minY + 21, width: 12, height: 12),
                    CGRect(x: winBounds.minX + 34, y: winBounds.minY + 21, width: 12, height: 12),
                    CGRect(x: winBounds.minX + 54, y: winBounds.minY + 21, width: 12, height: 12)
                ]
            } else {
                let d: CGFloat = sw.w07 > 0.45 ? 12.5 : 12.0
                nativeFrames = [
                    CGRect(x: winBounds.minX + 14, y: winBounds.minY + 21, width: d, height: d),
                    CGRect(x: winBounds.minX + 34, y: winBounds.minY + 21, width: d, height: d),
                    CGRect(x: winBounds.minX + 54, y: winBounds.minY + 21, width: d, height: d)
                ]
            }
            let classicW = max(0, min(1, sw.w84 + sw.w97))
            let glossW = max(0, min(1, sw.w01 + sw.w07))
            let modernW = max(0, min(1, sw.w14 + sw.w26))
            // Exact 1:1 Snow Leopard jewel-marble stops matching Finder's traffic lights!
            let specs: [(id: String, label: String, flat: SIMD4<Float>, topMarble: SIMD4<Float>, botMarble: SIMD4<Float>, rimMarble: SIMD4<Float>)] = [
                ("outer_win_close", "Close Window",    SIMD4(1.0, 0.373, 0.337, 1.0), SIMD4(0.816, 0.110, 0.078, 1.0), SIMD4(1.0, 0.463, 0.416, 1.0), SIMD4(0.557, 0.075, 0.055, 0.90)),
                ("outer_win_mini",  "Minimize Window", SIMD4(0.996, 0.737, 0.180, 1.0), SIMD4(0.863, 0.549, 0.031, 1.0), SIMD4(1.0, 0.878, 0.408, 1.0), SIMD4(0.608, 0.376, 0.024, 0.90)),
                ("outer_win_zoom",  "Zoom Window",     SIMD4(0.157, 0.784, 0.251, 1.0), SIMD4(0.149, 0.604, 0.149, 1.0), SIMD4(0.549, 0.910, 0.478, 1.0), SIMD4(0.094, 0.408, 0.094, 0.90))
            ]
            let stoplightsHovered = (hoveredID == "outer_win_close" || hoveredID == "outer_win_mini" || hoveredID == "outer_win_zoom")
            let glyphColors: [SIMD4<Float>] = [
                SIMD4(0.30, 0.03, 0.02, 0.78),
                SIMD4(0.36, 0.21, 0.01, 0.78),
                SIMD4(0.03, 0.24, 0.03, 0.78)
            ]
            let glyphSyms = ["xmark", "minus", "plus"]
            for i in 0..<3 {
                let baseR = nativeFrames[i]
                let cx = baseR.midX
                let cy = baseR.midY
                let baseD = min(baseR.width, baseR.height)
                let halfR = Float(baseD * 0.5)

                if i == 0 {
                    if sw.w07 > 0.01 {
                        ctx.addRect(baseR.insetBy(dx: -0.75, dy: -0.75), radiusPt: halfR + 0.75, fill: SIMD4(0, 0, 0, 0.26), fillBottom: SIMD4(1, 1, 1, 0.52), opacity: sw.w07, layer: .glassChrome, bypassStyleTransform: true)
                    }
                    let targetFill84 = (hoveredID == specs[0].id) ? SIMD4<Float>(0.0, 0.0, 0.0, 1.0) : SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
                    let targetFill97 = (hoveredID == specs[0].id) ? SIMD4<Float>(0.68, 0.68, 0.72, 1.0) : SIMD4<Float>(0.86, 0.86, 0.89, 1.0)
                    let classicFill = targetFill84 * (sw.w84 / max(0.001, classicW)) + targetFill97 * (sw.w97 / max(0.001, classicW))
                    let orbTop = specs[0].flat * (1.0 - glossW) + specs[0].topMarble * glossW
                    let orbBot = specs[0].flat * (1.0 - glossW) + specs[0].botMarble * glossW
                    let fillTop = orbTop * (1.0 - classicW) + classicFill * classicW
                    let fillBot = orbBot * (1.0 - classicW) + classicFill * classicW
                    let classicBord = SIMD4<Float>(0, 0, 0, 1.0) * (sw.w84 / max(0.001, classicW)) + SIMD4<Float>(0.22, 0.22, 0.25, 1.0) * (sw.w97 / max(0.001, classicW))
                    let orbBord = specs[0].rimMarble * glossW + SIMD4<Float>(0, 0, 0, 0.14) * modernW
                    let border = orbBord * (1.0 - classicW) + classicBord * classicW
                    let radius = halfR * (1.0 - classicW) + (1.0 * sw.w97)
                    let borderW: Float = (0.75 * glossW + 0.55 * modernW) * (1.0 - classicW) + 1.0 * classicW
                    let specMat: Float = sw.w97 > 0.35 ? 6.0 : 0.0
                    ctx.addRect(baseR, radiusPt: radius, fill: fillTop, fillBottom: fillBot, border: border, borderWidthPt: borderW, layer: .glassChrome, materialTag: specMat, materialStrength: sw.w97, bypassStyleTransform: true)
                    if glossW > 0.02 {
                        let causticR = CGRect(x: cx - baseD * 0.30, y: baseR.minY + baseD * 0.54, width: baseD * 0.60, height: baseD * 0.36)
                        ctx.addRect(causticR, radiusPt: Float(causticR.height * 0.5), fill: SIMD4(1, 1, 0.92, 0.0), fillBottom: SIMD4(1, 1, 0.92, 0.42 * glossW), layer: .glassChrome, bypassStyleTransform: true)
                        let sheenR = CGRect(x: cx - baseD * 0.28, y: baseR.minY + baseD * 0.08, width: baseD * 0.56, height: baseD * 0.35)
                        ctx.addRect(sheenR, radiusPt: Float(sheenR.height * 0.5), fill: SIMD4<Float>(1, 1, 1, 0.90 * glossW), fillBottom: SIMD4<Float>(1, 1, 1, 0.10 * glossW), layer: .glassChrome, bypassStyleTransform: true)
                    }
                    if stoplightsHovered && classicW < 0.5 {
                        ctx.drawSymbol(glyphSyms[0], centerXPt: Float(cx), centerYPt: Float(cy), pointSize: 7.5, role: .bold, color: glyphColors[0], opacity: 1.0 - classicW, layer: .glassChrome)
                    }
                    ctx.registerHit(HitRegion(id: specs[0].id, rectPt: baseR.insetBy(dx: -3, dy: -3), zOrder: 120, role: .button, label: specs[0].label))
                } else {
                    let vis = max(0, min(1, 1.0 - classicW))
                    if vis > 0.02 {
                        let scale = CGFloat(0.45 + 0.55 * vis)
                        let d = baseD * scale
                        let dr = CGRect(x: cx - d * 0.5, y: cy - d * 0.5, width: d, height: d)
                        if sw.w07 > 0.01 {
                            ctx.addRect(dr.insetBy(dx: -0.75, dy: -0.75), radiusPt: Float(d * 0.5) + 0.75, fill: SIMD4(0, 0, 0, 0.26), fillBottom: SIMD4(1, 1, 1, 0.52), opacity: sw.w07 * vis, layer: .glassChrome, bypassStyleTransform: true)
                        }
                        let orbTop = specs[i].flat * (1.0 - glossW) + specs[i].topMarble * glossW
                        let orbBot = specs[i].flat * (1.0 - glossW) + specs[i].botMarble * glossW
                        let orbBord = (specs[i].rimMarble * glossW + SIMD4<Float>(0, 0, 0, 0.14) * modernW)
                        let borderW: Float = 0.75 * glossW + 0.55 * modernW
                        ctx.addRect(dr, radiusPt: Float(d * 0.5), fill: orbTop, fillBottom: orbBot, border: orbBord, borderWidthPt: borderW, opacity: vis, layer: .glassChrome, bypassStyleTransform: true)
                        if glossW > 0.02 {
                            let causticR = CGRect(x: cx - d * 0.30, y: dr.minY + d * 0.54, width: d * 0.60, height: d * 0.36)
                            ctx.addRect(causticR, radiusPt: Float(causticR.height * 0.5), fill: SIMD4(1, 1, 0.92, 0.0), fillBottom: SIMD4(1, 1, 0.92, 0.42 * glossW * vis), layer: .glassChrome, bypassStyleTransform: true)
                            let sheenR = CGRect(x: cx - d * 0.28, y: dr.minY + d * 0.08, width: d * 0.56, height: d * 0.35)
                            ctx.addRect(sheenR, radiusPt: Float(sheenR.height * 0.5), fill: SIMD4<Float>(1, 1, 1, 0.90 * glossW * vis), fillBottom: SIMD4<Float>(1, 1, 1, 0.10 * glossW * vis), layer: .glassChrome, bypassStyleTransform: true)
                        }
                        if stoplightsHovered {
                            ctx.drawSymbol(glyphSyms[i], centerXPt: Float(cx), centerYPt: Float(cy), pointSize: 7.5, role: .bold, color: glyphColors[i], opacity: vis, layer: .glassChrome)
                        }
                        ctx.registerHit(HitRegion(id: specs[i].id, rectPt: dr.insetBy(dx: -3, dy: -3), zOrder: 120, role: .button, label: specs[i].label))
                    }
                }
            }
        }

        // Continuous 10.6 Snow Leopard <-> 10.10 Yosemite <-> 2026 Liquid Glass top toolbar morph
        // (zero hard `> 0.45` boolean pops when scrubbing the Time Machine with Sync Style active!).
        let unifiedF: Float = windowShatter.isActive ? 0.0 : min(1.0, snowW + yosW)
        let glassF: Float = max(0.0, 1.0 - unifiedF)
        let unifiedT = CGFloat(unifiedF)
        let glassT = CGFloat(glassF)
        let snowFrac: Float = unifiedF > 0.001 ? (snowW / max(0.001, snowW + yosW)) : 0.0
        let yosFrac: Float = 1.0 - snowFrac
        let snowBarY = winBounds.minY + 15.0
        let snowBarH: CGFloat = 24.0
        let effBarY = barY * glassT + snowBarY * unifiedT
        let effBarH = barH * glassT + snowBarH * unifiedT
        let effCornerR: Float = 18.0 * glassF + (4.0 * yosFrac + 3.5 * snowFrac) * unifiedF

        // 1. Left Brand Capsule (smoothly dissolves from 2026 Liquid Glass capsule into borderless unified titlebar title)
        let compactTop = winBounds.width < 680
        let brandW: CGFloat = compactTop ? 38 : 92
        let brandRect = CGRect(x: winBounds.minX + 84, y: effBarY, width: brandW, height: effBarH)
        ctx.recordNamedRect("toolbar_brand_capsule", rectPt: brandRect)
        let brandEra = ctx.lockModernChrome ? AppleUIEra.maxProgress : ctx.eraProgress
        let brandEraYear: String = {
            if brandEra < 0.5 { return "1984" }
            if brandEra < 1.5 { return "1997" }
            if brandEra < 2.5 { return "2001" }
            if brandEra < 3.5 { return "2007" }
            if brandEra < 4.5 { return "2014" }
            return "2026"
        }()
        let brandIconIsPixel = brandEra < 1.5
        let brandIconTex = ShowcasePhotoLibrary.shared.eraIconTexture(eraYear: brandEraYear, appKey: "zerokit", device: canvasView?.compositor.device)

        let glassIsLight = ctx.palette.isLight
        let classicTopW = max(0, min(1, topSW.w84 + topSW.w97 + topSW.w01))
        let classicBarW = max(0, min(1, topSW.w84 + topSW.w97))
        let modernGlassW = max(0, glassF - classicTopW)
        let modernInactiveW: Float = ctx.isWindowKey ? 0.0 : modernGlassW
        let modernFlatW: Float = (!ctx.isWindowKey || ctx.reduceTransparency) ? modernGlassW : 0.0
        let isModernInactive = !ctx.isWindowKey && !isHistoricalTop
        let isModernFlatChrome = (!ctx.isWindowKey || ctx.reduceTransparency) && !isHistoricalTop

        func drawModernTopCapsule(_ rect: CGRect, radiusPt: Float, opacity: Float) {
            let activeGlassOp = max(0, opacity - modernFlatW)
            if activeGlassOp > 0.01 {
                // Calibrated 1:1 macOS 27.2 downward hollow shadow on .glassChrome (zero smudging behind glass)
                // and borderWidthPt: 0 so Mode 1's calibrated HDR specular rim + 0.5pt outer bevel render cleanly.
                ctx.addSoftShadow(
                    rect,
                    radiusPt: radiusPt,
                    sigmaPt: 4.5,
                    offsetYPt: 6.5,
                    color: SIMD4<Float>(0, 0, 0, (glassIsLight ? 0.016 : 0.080) * activeGlassOp),
                    occluderOpaque: true,
                    layer: .glassChrome
                )
                ctx.addLiquidGlass(
                    rect,
                    radiusPt: radiusPt,
                    border: ctx.increaseContrast ? ctx.palette.borderStrong : .zero,
                    borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0,
                    opacity: activeGlassOp,
                    layer: .glassChrome
                )
            }
            if modernFlatW > 0.01 {
                let flatFill = glassIsLight
                    ? SIMD4<Float>(0.941, 0.941, 0.941, 1.0)
                    : SIMD4<Float>(0.196, 0.196, 0.196, 1.0)
                let flatBorder = ctx.increaseContrast
                    ? ctx.palette.borderStrong
                    : (glassIsLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24))
                ctx.addRect(rect, radiusPt: radiusPt, fill: flatFill, border: flatBorder, borderWidthPt: ctx.increaseContrast ? 1.0 : 0.5, opacity: modernFlatW, layer: .glassChrome)
            }
        }

        windowShatter.wrap(ctx: ctx, id: "brand_capsule", homeRectPt: brandRect) {
            if glassF > 0.01 {
                drawModernTopCapsule(brandRect, radiusPt: effCornerR, opacity: glassF)
            }
            ctx.registerHit(HitRegion(id: "top_glass_bar_bg", rectPt: brandRect, zOrder: 90, role: .group, label: "ZeroKit Toolbar Brand"))
            let iconInsetX: CGFloat = 9.0 * glassT + 5.0 * unifiedT
            let brandInactiveAlpha: Float = 1.0 - 0.55 * modernInactiveW
            if let iconTex = brandIconTex {
                let isz: CGFloat = 20.0 * glassT + 17.0 * unifiedT
                ctx.addIconSprite(CGRect(x: brandRect.minX + iconInsetX, y: brandRect.midY - isz * 0.5, width: isz, height: isz), texture: iconTex, opacity: brandInactiveAlpha, nearestSampling: brandIconIsPixel, layer: .glassChrome)
            } else {
                let symX = Float(brandRect.minX + 19.0 * glassT + 14.0 * unifiedT)
                if snowW > 0.02 {
                    ctx.drawSymbol("bolt.fill", centerXPt: symX, centerYPt: Float(brandRect.midY) + 1.0, pointSize: 12.0, role: .bold, color: SIMD4(1, 1, 1, 0.65 * snowW), layer: .glassChrome)
                }
                let yosSymCol = ctx.palette.isLight ? SIMD4<Float>(0.0, 0.478, 1.0, 1.0) : SIMD4<Float>(0.16, 0.58, 1.0, 1.0)
                let snowSymCol = SIMD4<Float>(0.18, 0.19, 0.22, 0.96)
                let activeSymCol = isModernInactive
                    ? (glassIsLight ? SIMD4<Float>(0, 0, 0, 0.36) : SIMD4<Float>(1, 1, 1, 0.38))
                    : ctx.palette.accent
                let symCol = activeSymCol * glassF + yosSymCol * yosW + snowSymCol * snowW
                ctx.drawSymbol("bolt.fill", centerXPt: symX, centerYPt: Float(brandRect.midY), pointSize: 12.5 * glassT + 12.0 * unifiedT, role: .bold, color: symCol, layer: .glassChrome)
            }
            if !compactTop {
                let txtX = Float(brandRect.minX + 32.0 * glassT + 26.0 * unifiedT)
                let txtY = ctx.centeredTextOriginY(centerYPt: brandRect.midY, role: .bold, sizePt: 13, applyTextScale: false)
                if snowW > 0.02 {
                    ctx.drawText("ZeroKit", xPt: txtX, yPt: txtY + 1.0, role: .bold, sizePt: 13, color: SIMD4(1, 1, 1, 0.68 * snowW), layer: .glassChrome)
                }
                let yosBrandCol = ctx.palette.isLight ? SIMD4<Float>(0.11, 0.11, 0.12, 0.94) : SIMD4<Float>(0.95, 0.96, 0.98, 0.95)
                let snowBrandCol = SIMD4<Float>(0.14, 0.14, 0.16, 0.98)
                let modernBrandCol = isModernInactive
                    ? (glassIsLight ? SIMD4<Float>(0, 0, 0, 0.36) : SIMD4<Float>(1, 1, 1, 0.38))
                    : (glassIsLight ? SIMD4<Float>(0, 0, 0, 0.90) : SIMD4<Float>(1, 1, 1, 0.94))
                let brandCol = modernBrandCol * glassF + yosBrandCol * yosW + snowBrandCol * snowW
                ctx.drawText("ZeroKit", xPt: txtX, yPt: txtY, role: .bold, sizePt: 13, color: brandCol, layer: .glassChrome)
            }
        }

        // 2. Right Utility Cluster Capsule (continuous morph: 2026 Liquid Glass capsule <-> joined 4-icon Snow Leopard / Yosemite strip)
        let utilW: CGFloat = 139.0 * glassT + 128.0 * unifiedT
        let utilRightPad: CGFloat = 18.0 * glassT + 14.0 * unifiedT
        let utilRect = CGRect(x: winBounds.maxX - utilW - utilRightPad, y: effBarY, width: utilW, height: effBarH)
        ctx.recordNamedRect("toolbar_utility_capsule", rectPt: utilRect)
        windowShatter.wrap(ctx: ctx, id: "util_capsule", homeRectPt: utilRect) {
            let eraSyncActive = self.showEraScrubber || self.lab12TimeMachine.temporalVortexEnabled || self.eraProgress < AppleUIEra.identityThreshold
            let utilItems: [(id: String, sym: String, sel: Bool, label: String)] = [
                ("btn_cmd_palette", "command", self.showCommandPalette, "Command Palette"),
                ("btn_toggle_era", "clock.arrow.circlepath", eraSyncActive, "40-Year Apple UI Era Time-Slider"),
                ("btn_toggle_theme", ctx.palette.isLight ? "moon.fill" : "sun.max.fill", false, "Toggle Light or Dark Mode"),
                ("btn_toggle_hud", "gauge.with.dots.needle.67percent", self.showTelemetryPopover, "Performance Telemetry")
            ]

            // Glass backdrop (fades continuously with glassF)
            if glassF > 0.01 {
                drawModernTopCapsule(utilRect, radiusPt: effCornerR, opacity: glassF)
            }

            // Unified Snow Leopard / Yosemite joined 4-segment backdrop (fades continuously with unifiedF)
            let segW = utilRect.width / 4.0
            if unifiedF > 0.01 {
                let underCol = SIMD4<Float>(1, 1, 1, 0.48) * snowFrac + SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.06 : 0.32) * yosFrac
                ctx.addRect(utilRect.offsetBy(dx: 0, dy: 0.85), radiusPt: effCornerR, fill: underCol, opacity: unifiedF, layer: .glassChrome, bypassStyleTransform: true)
                for (i, item) in utilItems.enumerated() {
                    let sr = CGRect(x: utilRect.minX + CGFloat(i) * segW, y: utilRect.minY, width: segW, height: utilRect.height)
                    let isHov = (hoveredID == item.id)
                    let extL: CGFloat = (i == 0) ? 0 : 8
                    let extR: CGFloat = (i == utilItems.count - 1) ? 0 : 8
                    let shapeR = CGRect(x: sr.minX - extL, y: sr.minY, width: sr.width + extL + extR, height: sr.height)
                    if item.sel {
                        let ySelTop = ctx.palette.isLight ? SIMD4<Float>(0.424, 0.424, 0.447, 1) : SIMD4<Float>(0.365, 0.373, 0.412, 1)
                        let ySelBot = ctx.palette.isLight ? SIMD4<Float>(0.392, 0.392, 0.416, 1) : SIMD4<Float>(0.322, 0.329, 0.369, 1)
                        let sSelTop = SIMD4<Float>(0.353, 0.353, 0.369, 1)
                        let sSelBot = SIMD4<Float>(0.424, 0.424, 0.447, 1)
                        ctx.addRect(shapeR, radiusPt: effCornerR, fill: ySelTop * yosFrac + sSelTop * snowFrac, fillBottom: ySelBot * yosFrac + sSelBot * snowFrac, opacity: unifiedF, clipPt: sr, layer: .glassChrome, bypassStyleTransform: true)
                        if snowW > 0.02 {
                            ctx.addRect(CGRect(x: sr.minX, y: sr.minY + 0.8, width: sr.width, height: 2.8), fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0), opacity: snowW, clipPt: sr, layer: .glassChrome, bypassStyleTransform: true)
                        }
                    } else {
                        let yTop = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : (isHov ? SIMD4<Float>(0.29, 0.295, 0.325, 1) : SIMD4<Float>(0.245, 0.250, 0.275, 1))
                        let yBot = ctx.palette.isLight ? (isHov ? SIMD4<Float>(0.94, 0.94, 0.96, 1) : SIMD4<Float>(0.965, 0.965, 0.973, 1)) : (isHov ? SIMD4<Float>(0.26, 0.265, 0.295, 1) : SIMD4<Float>(0.212, 0.216, 0.239, 1))
                        let sTop = isHov ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0.980, 0.980, 0.984, 1)
                        let sBot = isHov ? SIMD4<Float>(0.855, 0.855, 0.867, 1) : SIMD4<Float>(0.812, 0.812, 0.824, 1)
                        ctx.addRect(shapeR, radiusPt: effCornerR, fill: yTop * yosFrac + sTop * snowFrac, fillBottom: yBot * yosFrac + sBot * snowFrac, opacity: unifiedF, clipPt: sr, layer: .glassChrome, bypassStyleTransform: true)
                    }
                }
                let yDiv = ctx.palette.isLight ? SIMD4<Float>(0.784, 0.784, 0.804, 0.95) : SIMD4<Float>(1, 1, 1, 0.12)
                let sDiv = SIMD4<Float>(0.478, 0.478, 0.494, 0.95)
                let yBord = ctx.palette.isLight ? SIMD4<Float>(0.722, 0.722, 0.745, 0.96) : SIMD4<Float>(1, 1, 1, 0.16)
                let sBord = SIMD4<Float>(0.408, 0.408, 0.424, 0.96)
                for i in 1..<utilItems.count {
                    let dx = round(utilRect.minX + CGFloat(i) * segW)
                    ctx.addRect(CGRect(x: dx, y: utilRect.minY + 1, width: 0.75, height: utilRect.height - 2), fill: yDiv * yosFrac + sDiv * snowFrac, opacity: unifiedF, layer: .glassChrome, bypassStyleTransform: true)
                }
                ctx.addRect(utilRect, radiusPt: effCornerR, fill: .zero, border: yBord * yosFrac + sBord * snowFrac, borderWidthPt: 0.75 * yosFrac + 0.85 * snowFrac, opacity: unifiedF, layer: .glassChrome, bypassStyleTransform: true)
            }
            ctx.registerHit(HitRegion(id: "top_glass_util_bg", rectPt: utilRect, zOrder: 90, role: .group, label: "Toolbar Utilities"))

            // Utility icons & hover/selected glass circles (single hit registration pass!)
            let utilPadX = 5.0 * glassT
            let utilItemW = (utilRect.width - utilPadX * 2) / 4.0
            let utilItemH = utilRect.height - 8.0 * glassT
            let utilItemY = utilRect.minY + 4.0 * glassT
            for (i, item) in utilItems.enumerated() {
                let ir = CGRect(x: utilRect.minX + utilPadX + CGFloat(i) * utilItemW, y: utilItemY, width: utilItemW, height: utilItemH)
                let isHov = hoveredID == item.id
                let isFoc = focusedID == item.id
                let isPrs = ctx.pressedElementID == item.id
                if glassF > 0.01 && (item.sel || isHov || isPrs) {
                    if classicTopW > 0.01 && item.sel {
                        // Period-authentic selected state for 1984 System 1 (solid black), 1997 Platinum (sunken slate), 2001 Aqua (glossy blue gel)
                        let c84Top = isPrs ? SIMD4<Float>(0.18, 0.18, 0.18, 1) : SIMD4<Float>(0, 0, 0, 1)
                        let c84Bot = c84Top
                        let c97Top = SIMD4<Float>(0.35, 0.35, 0.39, 1)
                        let c97Bot = SIMD4<Float>(0.47, 0.47, 0.51, 1)
                        let c01Top = SIMD4<Float>(0.06, 0.42, 0.93, 1)
                        let c01Bot = SIMD4<Float>(0.24, 0.68, 1.0, 1)
                        let normC = max(0.001, classicTopW)
                        let f84 = topSW.w84 / normC
                        let f97 = topSW.w97 / normC
                        let f01 = topSW.w01 / normC
                        let eraTop = c84Top * f84 + c97Top * f97 + c01Top * f01
                        let eraBot = c84Bot * f84 + c97Bot * f97 + c01Bot * f01
                        let eraRim = SIMD4<Float>(0, 0, 0, 1) * f84 + SIMD4<Float>(0.22, 0.22, 0.26, 1) * f97 + SIMD4<Float>(0.05, 0.28, 0.66, 0.95) * f01
                        let eraRad = Float(ir.height * 0.5) * f01 + 2.0 * f97
                        let effIR = classicBarW > 0.01 ? ir.insetBy(dx: -1.0 * CGFloat(classicBarW), dy: -1.0 * CGFloat(classicBarW)) : ir
                        ctx.addRect(effIR, radiusPt: eraRad, fill: eraTop, fillBottom: eraBot, border: isFoc ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.92) : eraRim, borderWidthPt: isFoc ? 2.0 : 0.85, opacity: classicTopW * glassF, layer: .glassChrome, bypassStyleTransform: true)
                        if topSW.w01 > 0.02 {
                            let glossR = CGRect(x: effIR.minX + 2, y: effIR.minY + 1.5, width: max(4, effIR.width - 4), height: effIR.height * 0.45)
                            ctx.addRect(glossR, radiusPt: Float(glossR.height * 0.5), fill: SIMD4<Float>(1, 1, 1, 0.65), fillBottom: SIMD4<Float>(1, 1, 1, 0.08), opacity: topSW.w01 * glassF, layer: .glassChrome, bypassStyleTransform: true)
                        }
                    }
                    if modernGlassW > 0.01 || !item.sel {
                        let fillCol: SIMD4<Float>
                        if isModernFlatChrome && item.sel {
                            if ctx.isWindowKey && isPrs {
                                fillCol = glassIsLight
                                    ? SIMD4<Float>(0.81, 0.81, 0.81, 1.0)
                                    : SIMD4<Float>(0.33, 0.33, 0.33, 1.0)
                            } else {
                                fillCol = glassIsLight
                                    ? SIMD4<Float>(0.863, 0.863, 0.863, 1.0)
                                    : SIMD4<Float>(0.275, 0.275, 0.275, 1.0)
                            }
                        } else if item.sel {
                            fillCol = glassIsLight
                                ? SIMD4<Float>(0, 0, 0, isPrs ? 0.125 : 0.082)
                                : SIMD4<Float>(1, 1, 1, isPrs ? 0.155 : 0.105)
                        } else if !isModernInactive {
                            fillCol = (glassIsLight || classicTopW > 0.35)
                                ? SIMD4<Float>(0, 0, 0, isPrs ? 0.085 : 0.042)
                                : SIMD4<Float>(1, 1, 1, isPrs ? 0.105 : 0.055)
                        } else {
                            fillCol = .zero
                        }
                        let pillOp = item.sel ? modernGlassW : glassF
                        let hovRad = Float(ir.height * 0.5) * (1.0 - classicBarW) + 2.0 * topSW.w97
                        if pillOp > 0.01 && fillCol.w > 0.001 {
                            ctx.addRect(ir, radiusPt: hovRad, fill: fillCol, opacity: pillOp, layer: .glassChrome, bypassStyleTransform: classicTopW > 0.05)
                        }
                        if isFoc && !isModernInactive {
                            let a = ctx.palette.accent
                            ctx.addRect(ir.insetBy(dx: -1.5, dy: -1.5), radiusPt: hovRad + 1.5, fill: .zero, border: SIMD4<Float>(a.x, a.y, a.z, glassIsLight ? 0.50 : 0.46), borderWidthPt: 3.0, layer: .glassChrome)
                        }
                    }
                } else if isFoc && !isModernInactive {
                    let a = ctx.palette.accent
                    let fRad = Float(ir.height * 0.5)
                    ctx.addRect(ir.insetBy(dx: -1.5, dy: -1.5), radiusPt: fRad + 1.5, fill: .zero, border: SIMD4<Float>(a.x, a.y, a.z, glassIsLight ? 0.50 : 0.46), borderWidthPt: 3.0, layer: .glassChrome)
                }
                if snowW > 0.02 {
                    let shadowCol = item.sel ? SIMD4<Float>(0, 0, 0, 0.46 * snowW) : SIMD4<Float>(1, 1, 1, 0.65 * snowW)
                    let shadowDY: Float = item.sel ? -0.8 : 0.9
                    ctx.drawSymbol(item.sym, centerXPt: Float(ir.midX), centerYPt: Float(ir.midY) + shadowDY, pointSize: 11.5, role: .medium, color: shadowCol, layer: .glassChrome)
                }
                let modernIconCol: SIMD4<Float>
                if isModernInactive {
                    modernIconCol = glassIsLight ? SIMD4<Float>(0, 0, 0, 0.36) : SIMD4<Float>(1, 1, 1, 0.38)
                } else if item.sel {
                    modernIconCol = glassIsLight ? SIMD4<Float>(0, 0, 0, 0.90) : SIMD4<Float>(1, 1, 1, 0.94)
                } else {
                    modernIconCol = glassIsLight
                        ? SIMD4<Float>(0, 0, 0, isHov ? 0.90 : 0.84)
                        : SIMD4<Float>(1, 1, 1, isHov ? 0.92 : 0.84)
                }
                let classicIconCol: SIMD4<Float> = item.sel
                    ? SIMD4<Float>(1, 1, 1, 0.99)
                    : SIMD4<Float>(0.06, 0.06, 0.08, isHov ? 0.98 : 0.88)
                let yosIconCol: SIMD4<Float> = item.sel
                    ? SIMD4<Float>(1, 1, 1, 0.98)
                    : (ctx.palette.isLight ? SIMD4<Float>(0.24, 0.24, 0.26, 0.95) : SIMD4<Float>(0.92, 0.94, 0.97, 0.92))
                let snowIconCol: SIMD4<Float> = item.sel ? SIMD4<Float>(1, 1, 1, 0.98) : SIMD4<Float>(0.14, 0.14, 0.16, 0.96)
                let iconCol = modernIconCol * modernGlassW + classicIconCol * classicTopW + yosIconCol * yosW + snowIconCol * snowW
                ctx.drawSymbol(item.sym, centerXPt: Float(ir.midX), centerYPt: Float(ir.midY), pointSize: 12.0 * glassT + 11.5 * unifiedT, role: item.sel ? .semibold : .medium, color: iconCol, layer: .glassChrome)
                ctx.registerHit(HitRegion(id: item.id, rectPt: ir, zOrder: 100, role: .button, label: item.label, isSelected: item.sel))
            }
        }

        // 3. Center Navigation Tabs Capsule — continuous morph between 2026 Liquid Glass capsule & 2009/2014 joined segmented bar!
        let tabs = ShowcaseTab.primaryTabs
        let maxCenterW = max(120, utilRect.minX - brandRect.maxX - gap * 2)
            let tabGap: CGFloat = 2.0 * glassT * (1.0 - CGFloat(classicBarW))
            let innerPad: CGFloat = 4.0 * glassT * (1.0 - CGFloat(classicBarW)) + 1.5 * CGFloat(classicBarW)
        let minTabW: CGFloat = 62.0 * glassT + 58.0 * unifiedT
        let tabPadW: CGFloat = 26.0 * glassT + 22.0 * unifiedT
        let tabFontSize: CGFloat = 13.0 * glassT + 11.5 * unifiedT
        let measureRole: FontRole = isHistoricalTop ? .medium : .regular
        let naturalWidths: [CGFloat] = tabs.map { max(minTabW, ceil(CGFloat(ctx.atlas.measureWidth(text: $0.title, role: measureRole, sizePt: tabFontSize))) + tabPadW) }
        let rawSum = naturalWidths.reduce(0, +) + CGFloat(tabs.count - 1) * tabGap + innerPad * 2
        let scaleDown = rawSum > maxCenterW ? max(0.35, (maxCenterW - innerPad * 2 - CGFloat(tabs.count - 1) * tabGap) / max(1, naturalWidths.reduce(0, +))) : 1.0
        let tabWidths = naturalWidths.map { floor($0 * scaleDown) }
        let navW = innerPad * 2 + tabWidths.reduce(0, +) + CGFloat(tabs.count - 1) * tabGap
        let navX = brandRect.maxX + gap + max(0, (maxCenterW - navW) * 0.5)
        let navRect = CGRect(x: navX, y: effBarY, width: navW, height: effBarH)
        ctx.recordNamedRect("top_glass_bar", rectPt: navRect)

        if !windowShatter.isActive {
            lastTopBarBodyRects = [
                "brand_capsule": brandRect,
                "util_capsule": utilRect,
                "nav_capsule": navRect
            ]
        }

        windowShatter.wrap(ctx: ctx, id: "nav_capsule", homeRectPt: navRect) {
            let displayTab = self.pendingTabAfterReform ?? self.activeTab
            var tabRects: [CGRect] = []
            tabRects.reserveCapacity(tabs.count)
            var selectedIdx = 0
            let padY: CGFloat = 4.0 * glassT * (1.0 - CGFloat(classicBarW)) + 1.5 * CGFloat(classicBarW)
            let innerTabY = navRect.minY + padY
            let innerTabH = navRect.height - padY * 2.0
            var curTabX = navRect.minX + innerPad
            for (i, tab) in tabs.enumerated() {
                let tw = tabWidths[i]
                let r = CGRect(x: curTabX, y: innerTabY, width: tw, height: innerTabH)
                tabRects.append(r)
                curTabX += tw + tabGap
                if (displayTab == tab) || (tab == .collectionGrid && displayTab == .millionCellSheet) || (tab == .blueprints && displayTab == .macOSControls) {
                    selectedIdx = i
                }
            }
            self.lastTopNavRect = navRect
            self.lastTopTabRects = tabRects
            self.lastTopNavTabs = tabs

            let reduceMotionActive = ctx.reduceMotion || (canvasView?.reduceMotion == true) || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let anyTopTabPressed = !isModernInactive && !isModernFlatChrome && modernGlassW > 0.5 && !ctx.suppressesGlassLiftLens && (
                isScrubbingTopTabs || tabs.contains(where: { $0.shortID == ctx.pressedElementID })
            )
            let liftTarget: Float = anyTopTabPressed ? 1.0 : 0.0
            if reduceMotionActive {
                tabPillLift.snap(to: liftTarget)
                tabPillStretch.snap(to: 0)
            } else {
                tabPillLift.animate(to: liftTarget)
                let speed = isDraggingTopTabScrub ? min(1.0, abs(topTabScrubVelocity) / 900.0) : 0.0
                tabPillStretch.animate(to: speed * 0.14)
            }
            let topLift = (modernGlassW > 0.5 && !isModernFlatChrome && !ctx.suppressesGlassLiftLens)
                ? max(0, min(1, tabPillLift.position))
                : 0
            let topStretchMag = (!reduceMotionActive && topLift > 0.01) ? max(-0.08, min(0.18, tabPillStretch.position)) : 0
            let topStretch = SIMD2<Float>(1.0 + topStretchMag, max(0.86, 1.0 - topStretchMag * 0.42))

            // A) Modern 2026 Liquid Glass outer capsule + sliding borderless macOS 27 selection pill (fades smoothly with glassF)
            var resolvedModernPillRect: CGRect? = nil
            if glassF > 0.01 {
                drawModernTopCapsule(navRect, radiusPt: effCornerR, opacity: glassF)

                // On press-and-hold of an unselected tab, immediately glide the lifted lens under the cursor (1:1 macOS 27.0.1).
                let visualIdx: Int
                if isScrubbingTopTabs && !isDraggingTopTabScrub,
                   let pressedTab = topTabScrubPressedTab,
                   let pi = tabs.firstIndex(of: pressedTab) {
                    visualIdx = pi
                } else {
                    visualIdx = selectedIdx
                }
                let selTarget = tabRects[visualIdx]
                let relX = Float(selTarget.minX - navRect.minX)
                let relW = Float(selTarget.width)
                let resized = abs(navRect.width - lastTabBarLayoutWidth) > 0.5
                lastTabBarLayoutWidth = navRect.width
                if !tabPillInitialized || resized || reduceMotionActive || unifiedF > 0.01 {
                    tabPillX.snap(to: relX)
                    tabPillW.snap(to: relW)
                    tabPillInitialized = true
                } else {
                    tabPillX.animate(to: relX)
                    tabPillW.animate(to: relW)
                }

                if !isModernInactive && !isDraggingTopTabScrub {
                    for (i, tab) in tabs.enumerated() where i != selectedIdx {
                        if hoveredID == tab.shortID || ctx.pressedElementID == tab.shortID {
                            let isPrs = ctx.pressedElementID == tab.shortID
                            let hovFill: SIMD4<Float> = (glassIsLight || classicTopW > 0.35)
                                ? SIMD4<Float>(0, 0, 0, isPrs ? 0.085 : 0.042)
                                : SIMD4<Float>(1, 1, 1, isPrs ? 0.105 : 0.055)
                            let hovRad = Float(innerTabH * 0.5) * (1.0 - classicBarW) + 2.0 * topSW.w97
                            ctx.addRect(tabRects[i], radiusPt: hovRad, fill: hovFill, opacity: glassF, layer: .glassChrome, bypassStyleTransform: classicTopW > 0.05)
                        }
                    }
                }

                // Classic 1984 / 1997 subtle vertical tab dividers between unselected segments
                if classicBarW > 0.05 {
                    let divCol = SIMD4<Float>(0, 0, 0, 0.85) * (topSW.w84 / max(0.001, classicBarW))
                        + SIMD4<Float>(0.52, 0.52, 0.56, 0.85) * (topSW.w97 / max(0.001, classicBarW))
                    for i in 1..<tabRects.count {
                        let dx = round(tabRects[i].minX)
                        ctx.addRect(CGRect(x: dx, y: innerTabY, width: 1.0, height: innerTabH), fill: divCol, opacity: classicBarW * glassF, layer: .glassChrome, bypassStyleTransform: true)
                    }
                }

                var pillRect = CGRect(
                    x: navRect.minX + CGFloat(tabPillX.position),
                    y: innerTabY,
                    width: max(28, CGFloat(tabPillW.position)),
                    height: innerTabH
                )
                if let cx = topTabScrubCenterX, isDraggingTopTabScrub {
                    pillRect.origin.x = cx - pillRect.width * 0.5
                }
                resolvedModernPillRect = pillRect
                let selPressed = (isScrubbingTopTabs || ctx.pressedElementID == tabs[selectedIdx].shortID) && !isModernInactive
                if modernGlassW > 0.01 {
                    let restAlphaScale: Float = isModernFlatChrome
                        ? 1.0
                        : (glassIsLight ? (1.0 - topLift) : (1.0 - topLift * (isDraggingTopTabScrub ? 0.91 : 0.78)))
                    if restAlphaScale > 0.01 {
                        // Exact calibrated macOS 27 borderless selected pill (0pt stroke, Light L=230 / Dark L=80 active; Light L=220 / Dark L=70 inactive).
                        let pillFill: SIMD4<Float>
                        if isModernFlatChrome {
                            if ctx.isWindowKey && selPressed {
                                pillFill = glassIsLight
                                    ? SIMD4<Float>(0.81, 0.81, 0.81, 1.0)
                                    : SIMD4<Float>(0.33, 0.33, 0.33, 1.0)
                            } else {
                                pillFill = glassIsLight
                                    ? SIMD4<Float>(0.863, 0.863, 0.863, 1.0)
                                    : SIMD4<Float>(0.275, 0.275, 0.275, 1.0)
                            }
                        } else if glassIsLight {
                            pillFill = SIMD4<Float>(0, 0, 0, (selPressed ? 0.125 : 0.082) * restAlphaScale)
                        } else {
                            pillFill = SIMD4<Float>(1, 1, 1, (selPressed ? 0.155 : 0.105) * restAlphaScale)
                        }
                        ctx.addRect(
                            pillRect,
                            radiusPt: Float(innerTabH * 0.5),
                            fill: pillFill,
                            opacity: modernGlassW,
                            layer: .glassChrome
                        )
                    }
                }
                if classicTopW > 0.01 {
                    // Authentic era selection pill: 1984 1-bit inverted black, 1997 sunken Platinum slate bevel, 2001 glossy Aqua blue gel
                    let normC = max(0.001, classicTopW)
                    let f84 = topSW.w84 / normC
                    let f97 = topSW.w97 / normC
                    let f01 = topSW.w01 / normC
                    let c84Top = selPressed ? SIMD4<Float>(0.16, 0.16, 0.16, 1) : SIMD4<Float>(0.0, 0.0, 0.0, 1.0)
                    let c84Bot = c84Top
                    let c97Top = selPressed ? SIMD4<Float>(0.28, 0.28, 0.32, 1) : SIMD4<Float>(0.355, 0.355, 0.395, 1.0)
                    let c97Bot = selPressed ? SIMD4<Float>(0.38, 0.38, 0.42, 1) : SIMD4<Float>(0.475, 0.475, 0.515, 1.0)
                    let c01Top = selPressed ? SIMD4<Float>(0.04, 0.34, 0.82, 1) : SIMD4<Float>(0.06, 0.43, 0.95, 1.0)
                    let c01Bot = selPressed ? SIMD4<Float>(0.18, 0.58, 0.94, 1) : SIMD4<Float>(0.25, 0.69, 1.0, 1.0)
                    let eraTop = c84Top * f84 + c97Top * f97 + c01Top * f01
                    let eraBot = c84Bot * f84 + c97Bot * f97 + c01Bot * f01
                    let eraRim = SIMD4<Float>(0, 0, 0, 1) * f84 + SIMD4<Float>(0.22, 0.22, 0.26, 1.0) * f97 + SIMD4<Float>(0.05, 0.28, 0.66, 0.95) * f01
                    let eraRad = Float(innerTabH * 0.5) * f01 + 2.0 * f97
                    ctx.addRect(
                        pillRect,
                        radiusPt: eraRad,
                        fill: eraTop,
                        fillBottom: eraBot,
                        border: eraRim,
                        borderWidthPt: 0.85 * (f97 + f01),
                        opacity: classicTopW * glassF,
                        layer: .glassChrome,
                        bypassStyleTransform: true
                    )
                    if topSW.w97 > 0.02 {
                        // Sunken top inner bevel shadow on 1997 Platinum selected tab
                        ctx.addRect(CGRect(x: pillRect.minX + 1, y: pillRect.minY + 1, width: max(4, pillRect.width - 2), height: 2.5), fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0), opacity: topSW.w97 * glassF, clipPt: pillRect, layer: .glassChrome, bypassStyleTransform: true)
                    }
                    if topSW.w01 > 0.02 {
                        // Iconic 2001 OS X Aqua upper glass highlight reflection
                        let glossR = CGRect(x: pillRect.minX + 4, y: pillRect.minY + 1.5, width: max(8, pillRect.width - 8), height: pillRect.height * 0.46)
                        ctx.addRect(glossR, radiusPt: Float(glossR.height * 0.5), fill: SIMD4<Float>(1, 1, 1, 0.68), fillBottom: SIMD4<Float>(1, 1, 1, 0.08), opacity: topSW.w01 * glassF, clipPt: pillRect, layer: .glassChrome, bypassStyleTransform: true)
                    }
                }
            }

            // B) Unified Snow Leopard / Yosemite joined segmented bar (fades smoothly with unifiedF)
            if unifiedF > 0.01 {
                let underCol = SIMD4<Float>(1, 1, 1, 0.48) * snowFrac + SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.06 : 0.32) * yosFrac
                ctx.addRect(navRect.offsetBy(dx: 0, dy: 0.85), radiusPt: effCornerR, fill: underCol, opacity: unifiedF, layer: .glassChrome, bypassStyleTransform: true)
                var divXs: [CGFloat] = []
                for (i, tab) in tabs.enumerated() {
                    let sr = CGRect(x: tabRects[i].minX, y: navRect.minY, width: tabRects[i].width + (i < tabs.count - 1 ? tabGap : 0), height: navRect.height)
                    if i > 0 { divXs.append(sr.minX) }
                    let isSelected = (i == selectedIdx)
                    let isHov = (hoveredID == tab.shortID)
                    let extL: CGFloat = (i == 0) ? 0 : 8
                    let extR: CGFloat = (i == tabs.count - 1) ? 0 : 8
                    let shapeR = CGRect(x: sr.minX - extL, y: sr.minY, width: sr.width + extL + extR, height: sr.height)
                    if isSelected {
                        let ySelTop = ctx.palette.isLight ? SIMD4<Float>(0.424, 0.424, 0.447, 1) : SIMD4<Float>(0.365, 0.373, 0.412, 1)
                        let ySelBot = ctx.palette.isLight ? SIMD4<Float>(0.392, 0.392, 0.416, 1) : SIMD4<Float>(0.322, 0.329, 0.369, 1)
                        let sSelTop = SIMD4<Float>(0.353, 0.353, 0.369, 1)
                        let sSelBot = SIMD4<Float>(0.424, 0.424, 0.447, 1)
                        ctx.addRect(shapeR, radiusPt: effCornerR, fill: ySelTop * yosFrac + sSelTop * snowFrac, fillBottom: ySelBot * yosFrac + sSelBot * snowFrac, opacity: unifiedF, clipPt: sr, layer: .glassChrome, bypassStyleTransform: true)
                        if snowW > 0.02 {
                            ctx.addRect(CGRect(x: sr.minX, y: sr.minY + 0.8, width: sr.width, height: 2.8), fill: SIMD4<Float>(0, 0, 0, 0.34), fillBottom: SIMD4<Float>(0, 0, 0, 0), opacity: snowW, clipPt: sr, layer: .glassChrome, bypassStyleTransform: true)
                        }
                    } else {
                        let yTop = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 1) : (isHov ? SIMD4<Float>(0.29, 0.295, 0.325, 1) : SIMD4<Float>(0.245, 0.250, 0.275, 1))
                        let yBot = ctx.palette.isLight ? (isHov ? SIMD4<Float>(0.94, 0.94, 0.96, 1) : SIMD4<Float>(0.965, 0.965, 0.973, 1)) : (isHov ? SIMD4<Float>(0.26, 0.265, 0.295, 1) : SIMD4<Float>(0.212, 0.216, 0.239, 1))
                        let sTop = isHov ? SIMD4<Float>(1, 1, 1, 1) : SIMD4<Float>(0.980, 0.980, 0.984, 1)
                        let sBot = isHov ? SIMD4<Float>(0.855, 0.855, 0.867, 1) : SIMD4<Float>(0.812, 0.812, 0.824, 1)
                        ctx.addRect(shapeR, radiusPt: effCornerR, fill: yTop * yosFrac + sTop * snowFrac, fillBottom: yBot * yosFrac + sBot * snowFrac, opacity: unifiedF, clipPt: sr, layer: .glassChrome, bypassStyleTransform: true)
                    }
                }
                let yDiv = ctx.palette.isLight ? SIMD4<Float>(0.784, 0.784, 0.804, 0.95) : SIMD4<Float>(1, 1, 1, 0.12)
                let sDiv = SIMD4<Float>(0.478, 0.478, 0.494, 0.95)
                let yBord = ctx.palette.isLight ? SIMD4<Float>(0.722, 0.722, 0.745, 0.96) : SIMD4<Float>(1, 1, 1, 0.16)
                let sBord = SIMD4<Float>(0.408, 0.408, 0.424, 0.96)
                for dx in divXs {
                    ctx.addRect(CGRect(x: round(dx), y: navRect.minY + 1, width: 0.75, height: navRect.height - 2), fill: yDiv * yosFrac + sDiv * snowFrac, opacity: unifiedF, layer: .glassChrome, bypassStyleTransform: true)
                }
                ctx.addRect(navRect, radiusPt: effCornerR, fill: .zero, border: yBord * yosFrac + sBord * snowFrac, borderWidthPt: 0.75 * yosFrac + 0.85 * snowFrac, opacity: unifiedF, layer: .glassChrome, bypassStyleTransform: true)
            }
            ctx.registerHit(HitRegion(id: "top_glass_nav_bg", rectPt: navRect, zOrder: 90, role: .group, label: "Navigation Tabs Bar"))

            // C) Single unified text + focus ring + hit region pass (zero duplicate labels or hit targets!)
            for (i, tab) in tabs.enumerated() {
                let r = tabRects[i]
                let isSelected = (i == selectedIdx)
                let isHov = hoveredID == tab.shortID
                let isFoc = focusedID == tab.shortID && !isModernInactive
                if isFoc {
                    let a = ctx.palette.accent
                    let fRad = Float(r.height * 0.5)
                    ctx.addRect(r.insetBy(dx: -1.5, dy: -1.5), radiusPt: fRad + 1.5, fill: .zero, border: SIMD4<Float>(a.x, a.y, a.z, glassIsLight ? 0.50 : 0.46), borderWidthPt: 3.0, layer: .glassChrome)
                }
                let role: FontRole = !isHistoricalTop ? .regular : (isSelected ? .semibold : .medium)
                let textW = Float(ctx.atlas.measureWidth(text: tab.title, role: role, sizePt: tabFontSize))
                let tx = Float(r.midX) - textW * 0.5
                let ty = ctx.centeredTextOriginY(centerYPt: r.midY, role: role, sizePt: tabFontSize, applyTextScale: false)
                if snowW > 0.02 {
                    let sShad = isSelected ? SIMD4<Float>(0, 0, 0, 0.48 * snowW) : SIMD4<Float>(1, 1, 1, 0.68 * snowW)
                    let sDY: Float = isSelected ? -0.9 : 0.9
                    ctx.drawText(tab.title, xPt: tx, yPt: ty + sDY, role: role, sizePt: tabFontSize, color: sShad, clipPt: r, layer: .glassChrome)
                }
                if (topSW.w97 + topSW.w01) > 0.02 && isSelected {
                    let cShad = SIMD4<Float>(0, 0, 0, 0.42 * min(1.0, topSW.w97 + topSW.w01))
                    ctx.drawText(tab.title, xPt: tx, yPt: ty - 0.8, role: role, sizePt: tabFontSize, color: cShad, clipPt: r, layer: .glassChrome)
                }
                let modernTxt: SIMD4<Float>
                if isModernInactive {
                    modernTxt = glassIsLight ? SIMD4<Float>(0, 0, 0, 0.36) : SIMD4<Float>(1, 1, 1, 0.38)
                } else if isSelected {
                    modernTxt = glassIsLight ? SIMD4<Float>(0, 0, 0, 0.90) : SIMD4<Float>(1, 1, 1, 0.94)
                } else {
                    modernTxt = glassIsLight
                        ? SIMD4<Float>(0, 0, 0, isHov ? 0.90 : 0.86)
                        : SIMD4<Float>(1, 1, 1, isHov ? 0.92 : 0.86)
                }
                let classicTxt: SIMD4<Float> = isSelected
                    ? SIMD4<Float>(1, 1, 1, 1.0)
                    : SIMD4<Float>(0.05, 0.05, 0.07, isHov ? 0.98 : 0.92)
                let yosTxt: SIMD4<Float> = isSelected
                    ? SIMD4<Float>(1, 1, 1, 0.98)
                    : (ctx.palette.isLight ? SIMD4<Float>(0.18, 0.18, 0.20, 0.96) : SIMD4<Float>(0.92, 0.94, 0.97, 0.92))
                let snowTxt: SIMD4<Float> = isSelected ? SIMD4<Float>(1, 1, 1, 0.98) : SIMD4<Float>(0.125, 0.125, 0.135, 0.98)
                let textCol = modernTxt * modernGlassW + classicTxt * classicTopW + yosTxt * yosW + snowTxt * snowW
                if modernGlassW > 0.98 && !isModernInactive && !isModernFlatChrome {
                    let gPrim = ctx.glassInk(.primary)
                    let gInk = (isSelected || isHov) ? gPrim : gPrim.withOpacity(0.84)
                    ctx.drawText(tab.title, xPt: tx, yPt: ty, role: role, sizePt: tabFontSize, ink: gInk, clipPt: r, layer: .glassChrome)
                } else {
                    ctx.drawText(tab.title, xPt: tx, yPt: ty, role: role, sizePt: tabFontSize, color: textCol, clipPt: r, layer: .glassChrome)
                }
                ctx.registerHit(HitRegion(
                    id: tab.shortID,
                    rectPt: r,
                    zOrder: 100,
                    role: .tab,
                    label: tab.title,
                    groupID: "nav_tabs",
                    isSelected: isSelected
                ))
            }

            // D) Authentic macOS 27.0.1 lifted refractive `LiftLayer` droplet on press & drag-scrub
            if topLift > 0.004, let basePill = resolvedModernPillRect {
                let expandX: CGFloat = (3.5 + 3.84) * CGFloat(topLift)
                let expandY: CGFloat = (3.5 + 2.30) * CGFloat(topLift)
                var lensRect = basePill.insetBy(dx: -expandX, dy: -expandY)
                if abs(topStretch.x - 1.0) > 0.001 || abs(topStretch.y - 1.0) > 0.001 {
                    let nw = lensRect.width * CGFloat(topStretch.x)
                    let nh = lensRect.height * CGFloat(topStretch.y)
                    lensRect = CGRect(x: lensRect.midX - nw * 0.5, y: lensRect.midY - nh * 0.5, width: nw, height: nh)
                }
                ctx.addLiftLens(
                    lensRect,
                    radiusPt: Float(lensRect.height * 0.5),
                    style: .selectionPill,
                    lift: topLift,
                    layer: .glassChrome
                )
            }
        }
    }

    // MARK: - Tab 1: Resize & Throughput (ZeroKit vs. SwiftUI)

    private static let duelTitles = [
        "Alpine Twilight", "Bauhaus Study", "Corona Eclipse", "Glass Facade",
        "Kyoto Contours", "Emerald Bokeh", "Nordic Fjord", "Sandstone Arch",
        "Stockholm Dusk", "Swiss Poster", "Solar Halo", "Sunset Louvers",
        "Hakone Ridges", "Forest Light", "Boreal Ribbon", "Travertine Wall"
    ]
    private static let duelStudios = [
        "Oslo Studio", "Atelier 04", "Nordic Archive", "Studio Koto", "Lofoten Press", "Vespera"
    ]

    private func buildResizeDuelLab(ctx: RenderContext, rect: CGRect, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        // Split cleanly when live hostWindow mounts SwiftUI; full-bleed in headless offscreen capture (zero empty half!)
        let isSplit = showSwiftUIDuel && hostWindow != nil
        let metalHalfW = isSplit ? floor(rect.width * 0.5) - 1 : rect.width
        let panelRect = CGRect(x: rect.minX, y: rect.minY, width: metalHalfW, height: rect.height)
        ctx.recordNamedRect("lab1_metal_panel", rectPt: panelRect)

        // Matched macOS 27 calibrated glass header strip
        let stripRect = CGRect(x: panelRect.minX + 16, y: panelRect.minY + 6, width: panelRect.width - 32, height: 36)
        if !ctx.isWindowKey || ctx.reduceTransparency {
            let flatFill = ctx.palette.isLight ? SIMD4<Float>(0.941, 0.941, 0.941, 1.0) : SIMD4<Float>(0.196, 0.196, 0.196, 1.0)
            let flatBord = ctx.increaseContrast ? ctx.palette.borderStrong : (ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.08) : SIMD4<Float>(0, 0, 0, 0.24))
            ctx.addRect(stripRect, radiusPt: 18, fill: flatFill, border: flatBord, borderWidthPt: ctx.increaseContrast ? 1.0 : 0.5, layer: .glassChrome)
        } else {
            ctx.addSoftShadow(stripRect, radiusPt: 18, sigmaPt: 4.5, offsetYPt: 6.5, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.036 : 0.14), occluderOpaque: true, layer: .glassChrome)
            ctx.addLiquidGlass(stripRect, radiusPt: 18, border: ctx.increaseContrast ? ctx.palette.borderStrong : .zero, borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0, layer: .glassChrome)
        }

        let gridClip = CGRect(x: panelRect.minX + 12, y: 0, width: panelRect.width - 24, height: max(120, panelRect.maxY - 6))
        let cols = max(2, Int((gridClip.width) / 168))

        let isCompact = stripRect.width < 560
        let tortureW: CGFloat = isCompact ? 114 : 138
        let duelBtnW: CGFloat = isCompact ? 82 : (isSplit ? 114 : 134)
        let duelToggleRect = CGRect(x: stripRect.maxX - duelBtnW - 4, y: stripRect.minY + 4, width: duelBtnW, height: 28)
        let tortureRect = CGRect(x: duelToggleRect.minX - tortureW - 6, y: stripRect.minY + 4, width: tortureW, height: 28)

        let titleMaxW = max(72, tortureRect.minX - stripRect.minX - 18)
        ctx.drawSymbol("bolt.fill", centerXPt: Float(stripRect.minX + 16), centerYPt: Float(stripRect.midY), pointSize: 11.5, role: .semibold, color: ctx.palette.accent, layer: .glassChrome)
        ctx.drawText("ZeroKit", xPt: Float(stripRect.minX + 26), yPt: Float(stripRect.minY + 10), role: .semibold, sizePt: 13.5, color: ctx.palette.textPrimary, layer: .glassChrome)
        let zkW = Float(ctx.atlas.measureWidth(text: "ZeroKit", role: .semibold, sizePt: 13.5))
        let metaText = lastResizeTestSummary ?? "120 cards  ·  \(cols) cols"
        if titleMaxW > CGFloat(zkW + 80) {
            ctx.drawText("·  \(metaText)", xPt: Float(stripRect.minX + 26) + zkW + 7, yPt: Float(stripRect.minY + 11.5), role: .regular, sizePt: 11.5, color: lastResizeTestSummary != nil ? ctx.palette.good : ctx.palette.textSecondary, maxWidthPt: titleMaxW - CGFloat(zkW + 18), layer: .glassChrome)
        }

        ctx.eraButton(
            id: "btn_resize_torture",
            rect: tortureRect,
            label: isResizeTortureRunning ? "Resizing…" : (isCompact ? "Resize Test" : "Run Resize Test"),
            symbol: "arrow.up.left.and.arrow.down.right",
            style: isResizeTortureRunning ? .accent : .primary,
            isHovered: hoveredID == "btn_resize_torture",
            fontSizePt: isCompact ? 10.5 : 11.5,
            radiusPt: 14,
            layer: .glassChrome,
            zOrder: 60
        )
        ctx.eraButton(
            id: "btn_toggle_swiftui_duel",
            rect: duelToggleRect,
            label: isSplit ? (isCompact ? "Single" : "Single View") : (isCompact ? "SwiftUI" : "Compare SwiftUI"),
            symbol: isCompact ? nil : (isSplit ? "rectangle" : "rectangle.split.2x1"),
            style: isSplit ? .subtle : .glass,
            isSelected: isSplit,
            isHovered: hoveredID == "btn_toggle_swiftui_duel",
            role: .toggle,
            fontSizePt: isCompact ? 10.5 : 11.5,
            radiusPt: 14,
            layer: .glassChrome,
            zOrder: 60
        )

        // Full-bleed 120-card Metal media grid using the EXACT SAME `ShowcasePhotoLibrary` photographs as SwiftUI!
        let topInset = Float(stripRect.maxY + 10)
        let itemH: Float = 136
        let gap: Float = 10
        let rows = (120 + cols - 1) / cols
        let contentH = topInset + Float(rows) * (itemH + gap) + 48
        duelScroll.updateExtents(content: contentH, viewport: Float(gridClip.height))

        let pocketIntensity = min(1.0, max(0.0, duelScroll.offset / 28.0))
        if pocketIntensity > 0.002 {
            ctx.setScrollEdgePocket(
                barHeightPt: topInset - 4,
                pocketExtentPt: topInset + 16,
                trailingInsetPt: isSplit ? Float(rect.width - metalHalfW) : 0,
                intensity: pocketIntensity
            )
        }

        let allRects = FlexLayout.computeGrid(
            itemCount: 120,
            columns: cols,
            gapX: gap,
            gapY: gap,
            itemHeight: itemH,
            in: CGRect(x: gridClip.minX + 2, y: CGFloat(topInset - duelScroll.offset), width: gridClip.width - 4, height: CGFloat(contentH))
        )

        let dev = canvasView?.compositor.device
        ctx.compositePromotedCardIntoBlurPyramid = true
        let duelHitClip = CGRect(x: gridClip.minX, y: stripRect.maxY, width: gridClip.width, height: max(0, gridClip.maxY - stripRect.maxY))
        duelCardRects.removeAll(keepingCapacity: true)
        for (i, cardRect) in allRects.enumerated() {
            if cardRect.maxY < gridClip.minY - 40 || cardRect.minY > gridClip.maxY + 40 { continue }
            let cid = "duel_card_\(i)"
            duelCardRects[cid] = cardRect
            let hoverAmt = duelHover.hoverAmount(for: cid)
            let tilt = duelHover.tiltNorm(for: cid)
            let isPromoted = hoverAmt > 0.05
            let layer: RenderLayer = isPromoted ? .promotedCard : .cards

            let cardBg = ctx.palette.isLight ? SIMD4<Float>(1, 1, 1, 0.88) : SIMD4<Float>(1, 1, 1, 0.065)
            ctx.addSoftShadow(cardRect, radiusPt: 13, sigmaPt: 6 + hoverAmt * 8, offsetYPt: 3 + hoverAmt * 5, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.08 : 0.26), clipPt: gridClip, layer: layer)
            ctx.addRect(cardRect, radiusPt: 13, fill: cardBg, border: ctx.palette.border, borderWidthPt: 0.75, clipPt: gridClip, layer: layer)

            let asset = ShowcasePhotoLibrary.shared.asset(at: i)
            let photoTex = asset.flatMap { ShowcasePhotoLibrary.shared.texture(for: $0, device: dev) }
            let styleTarget = Float(i % 8)
            let seed = (styleTarget + 0.35 + Float((i / 8) % 6) * 0.06) / 13.7 + Float(i / 8) * (8.0 / 13.7)
            let artRect = CGRect(x: cardRect.minX + 8, y: cardRect.minY + 8, width: cardRect.width - 16, height: 74)
            ctx.addCard(
                artRect,
                radiusPt: 9,
                border: SIMD4<Float>(1, 1, 1, 0.14),
                borderWidthPt: 0.5,
                hoverAmount: hoverAmt,
                tiltNorm: tilt,
                maxTiltRad: 0.11,
                liftScale: 1.0 + hoverAmt * 0.03,
                shadowStrength: 0.0,
                rgbaTexture: photoTex,
                proceduralSeed: photoTex == nil ? seed : nil,
                captionBlurHeightPt: 0,
                clipPt: gridClip,
                layer: layer
            )

            // Crisp translucent dark circle behind top-right photo badge (matches SwiftUIDuelCard & stays legible on light photos!)
            let iconCircle = CGRect(x: artRect.maxX - 24, y: artRect.minY + 5, width: 19, height: 19)
            ctx.addRect(iconCircle, radiusPt: 9.5, fill: SIMD4<Float>(0, 0, 0, 0.42), clipPt: gridClip, layer: isPromoted ? .promotedCard : .cardOverlays)
            ctx.drawSymbol(
                i % 3 == 0 ? "camera.aperture" : "photo",
                centerXPt: Float(iconCircle.midX),
                centerYPt: Float(iconCircle.midY),
                pointSize: 9.5,
                role: .semibold,
                color: SIMD4<Float>(1, 1, 1, 0.94),
                clipPt: gridClip,
                layer: isPromoted ? .promotedCard : .cardOverlays
            )

            let title = asset?.title ?? Self.duelTitles[i % Self.duelTitles.count]
            let subtitle = asset.map { "\($0.photographer) · \($0.location)" } ?? Self.duelStudios[i % Self.duelStudios.count]
            ctx.drawText(title, xPt: Float(cardRect.minX + 10), yPt: Float(artRect.maxY + 8), role: .semibold, sizePt: 12, color: ctx.palette.textPrimary, maxWidthPt: cardRect.width - 20, clipPt: gridClip, layer: layer)
            ctx.drawText(subtitle, xPt: Float(cardRect.minX + 10), yPt: Float(artRect.maxY + 26), role: .regular, sizePt: 10.5, color: ctx.palette.textSecondary, maxWidthPt: cardRect.width - 20, clipPt: gridClip, layer: layer)

            if cardRect.maxY > duelHitClip.minY {
                ctx.registerHit(HitRegion(id: cid, rectPt: cardRect, clipRectPt: duelHitClip, zOrder: isPromoted ? 25 : 5, role: .card, label: title, groupID: "duel_grid"))
            }
        }

        ctx.scrollbar(
            id: "sb_lab1_duel",
            trackRect: CGRect(x: gridClip.maxX - 9, y: stripRect.maxY + 6, width: 7, height: max(24, panelRect.maxY - stripRect.maxY - 56)),
            contentExtent: contentH,
            viewportExtent: Float(gridClip.height),
            scrollOffset: duelScroll.offset,
            isHovered: hoveredID == "sb_lab1_duel",
            isDragging: activeScrollbarDrag?.id == "sb_lab1_duel",
            layer: .overlay
        )

        if isSplit {
            ctx.addRect(CGRect(x: metalHalfW, y: rect.minY, width: 1, height: rect.height), fill: ctx.palette.borderStrong, layer: .overlay)
        }
    }

    // MARK: - Tab 4: Liquid Glass — Photo Glass, Desktop Glass & Live Luma Vibrancy Showcase

    private func buildLiquidGlassLab(ctx: RenderContext, rect: CGRect, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        if glassLabMode == .photo && glassSceneIndex == 4 && cachedVideoFrame == nil {
            updateProceduralVideoFrame()
        }

        let pad: CGFloat = 18
        let topControls = CGRect(x: rect.minX + pad, y: rect.minY + 4, width: rect.width - pad * 2, height: 34)

        // Left: Clean 3-mode segmented switcher (zero mystery cycling!)
        let modeSpecs: [(mode: GlassLabMode, id: String, label: String, symbol: String, width: CGFloat)] = [
            (.photo, "btn_glass_mode_photo", "Photo Glass", "photo.on.rectangle.angled", 116),
            (.desktop, "btn_glass_mode_desktop", "Desktop Glass", "macwindow.on.rectangle", 128),
            (.lumaVibrancy, "btn_glass_mode_luma", "Luma Vibrancy", "sun.max.fill", 128)
        ]
        let segGap: CGFloat = 4
        let segPad: CGFloat = 3
        let segTotalW = modeSpecs.reduce(CGFloat(0)) { $0 + $1.width } + segGap * CGFloat(modeSpecs.count - 1) + segPad * 2
        let segContainer = CGRect(x: topControls.minX, y: topControls.minY + 1, width: segTotalW, height: 32)
        ctx.addRect(
            segContainer,
            radiusPt: 16,
            fill: ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.06) : SIMD4<Float>(1, 1, 1, 0.07),
            border: ctx.palette.border,
            borderWidthPt: 0.75,
            layer: .glassChrome
        )
        var sx = segContainer.minX + segPad
        for spec in modeSpecs {
            let isSel = (glassLabMode == spec.mode)
            let btnRect = CGRect(x: sx, y: segContainer.minY + 2, width: spec.width, height: 28)
            ctx.eraButton(
                id: spec.id,
                rect: btnRect,
                label: spec.label,
                symbol: spec.symbol,
                style: isSel ? .accent : .subtle,
                isSelected: isSel,
                isHovered: hoveredID == spec.id,
                role: .tab,
                groupID: "glass_mode_tabs",
                fontSizePt: 11.5,
                radiusPt: 14,
                layer: .glassChrome,
                zOrder: 62
            )
            sx += spec.width + segGap
        }

        // Right: Mode-specific controls ONLY (no dead buttons from other modes!)
        let sceneSpec: [(title: String, file: String?)] = [
            ("Reinefjord Twilight", "02_alpine_dusk.jpg"),
            ("Optical Caustics", "07_color_prism.jpg"),
            ("Greenhouse Dew", "04_botanical_macro.jpg"),
            ("Yanaka Rain", "01_tokyo_rain.jpg"),
            ("Live Motion", nil),
            ("Parity Twin", nil)
        ]
        let curScene = sceneSpec[glassSceneIndex % sceneSpec.count]
        let hasNativeLiquidGlass: Bool = {
            if #available(macOS 26.0, *) { return true }
            return false
        }()

        var rightX = topControls.maxX
        switch glassLabMode {
        case .photo:
            if hasNativeLiquidGlass {
                let blindW: CGFloat = 122
                let blindRect = CGRect(x: rightX - blindW, y: topControls.minY + 2, width: blindW, height: 30)
                ctx.eraButton(
                    id: "btn_toggle_glass_blind",
                    rect: blindRect,
                    label: glassBlindTest ? (glassBlindRevealed ? "New Blind Test" : "Reveal Labels") : "Blind Test",
                    symbol: glassBlindTest ? "eye" : "eye.slash",
                    style: glassBlindTest ? .accent : .glass,
                    isSelected: glassBlindTest,
                    isHovered: hoveredID == "btn_toggle_glass_blind",
                    role: .toggle,
                    fontSizePt: 11.5,
                    radiusPt: 15,
                    layer: .glassChrome,
                    zOrder: 60
                )
                rightX = blindRect.minX - 8
            }
            if glassSceneIndex == 4 {
                let playW: CGFloat = 84
                let playRect = CGRect(x: rightX - playW, y: topControls.minY + 2, width: playW, height: 30)
                ctx.eraButton(
                    id: "btn_toggle_video",
                    rect: playRect,
                    label: isVideoPlaying ? "Pause" : "Play",
                    symbol: isVideoPlaying ? "pause.fill" : "play.fill",
                    style: .glass,
                    isSelected: isVideoPlaying,
                    isHovered: hoveredID == "btn_toggle_video",
                    fontSizePt: 11.5,
                    radiusPt: 15,
                    layer: .glassChrome,
                    zOrder: 60
                )
                rightX = playRect.minX - 8
            }
            let sceneBtnW: CGFloat = 152
            let sceneRect = CGRect(x: rightX - sceneBtnW, y: topControls.minY + 2, width: sceneBtnW, height: 30)
            ctx.eraButton(
                id: "glass_cycle_scene",
                rect: sceneRect,
                label: curScene.title,
                symbol: "photo",
                style: .glass,
                isHovered: hoveredID == "glass_cycle_scene",
                fontSizePt: 11.5,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 60
            )
            rightX = sceneRect.minX - 10

        case .desktop:
            let backendW: CGFloat = 148
            let backendRect = CGRect(x: rightX - backendW, y: topControls.minY + 2, width: backendW, height: 30)
            ctx.eraButton(
                id: "btn_toggle_desktop_backend",
                rect: backendRect,
                label: desktopGlassUsesCABackdrop ? "Engine: CABackdrop" : "Engine: Public API",
                symbol: "macwindow",
                style: .glass,
                isHovered: hoveredID == "btn_toggle_desktop_backend",
                fontSizePt: 11,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 60
            )
            rightX = backendRect.minX - 8
            if desktopGlassUsesCABackdrop {
                let blurW: CGFloat = 88
                let blurRect = CGRect(x: rightX - blurW, y: topControls.minY + 2, width: blurW, height: 30)
                ctx.eraButton(
                    id: "btn_cycle_ca_blur",
                    rect: blurRect,
                    label: "Blur \(Int(caBackdropBlurRadius))pt",
                    style: .glass,
                    isHovered: hoveredID == "btn_cycle_ca_blur",
                    fontSizePt: 11,
                    radiusPt: 15,
                    layer: .glassChrome,
                    zOrder: 60
                )
                rightX = blurRect.minX - 8
            }

        case .lumaVibrancy:
            let lumaW: CGFloat = 104
            let lumaRect = CGRect(x: rightX - lumaW, y: topControls.minY + 2, width: lumaW, height: 30)
            ctx.eraButton(
                id: "btn_toggle_tracks_luma",
                rect: lumaRect,
                label: tracksBehindWindowLumaEnabled ? "Luma: On" : "Luma: Off",
                symbol: tracksBehindWindowLumaEnabled ? "sun.max.fill" : "sun.min",
                style: tracksBehindWindowLumaEnabled ? .accent : .glass,
                isSelected: tracksBehindWindowLumaEnabled,
                isHovered: hoveredID == "btn_toggle_tracks_luma",
                role: .toggle,
                fontSizePt: 11,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 60
            )
            rightX = lumaRect.minX - 8

            let intW: CGFloat = 122
            let intRect = CGRect(x: rightX - intW, y: topControls.minY + 2, width: intW, height: 30)
            ctx.eraButton(
                id: "btn_luma_demo_intensity",
                rect: intRect,
                label: lumaDemoExaggerated ? "Exaggerated" : "Subtle",
                symbol: lumaDemoExaggerated ? "dial.high.fill" : "dial.low",
                style: lumaDemoExaggerated ? .accent : .glass,
                isSelected: lumaDemoExaggerated,
                isHovered: hoveredID == "btn_luma_demo_intensity",
                role: .toggle,
                fontSizePt: 11,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 60
            )
            rightX = intRect.minX - 8

            let srcW: CGFloat = 124
            let srcRect = CGRect(x: rightX - srcW, y: topControls.minY + 2, width: srcW, height: 30)
            ctx.eraButton(
                id: "btn_luma_demo_source",
                rect: srcRect,
                label: lumaDemoAutoSweep ? "Photo Feed" : "Live Desktop",
                symbol: lumaDemoAutoSweep ? "rectangle.stack" : "macwindow.on.rectangle",
                style: lumaDemoAutoSweep ? .accent : .glass,
                isSelected: lumaDemoAutoSweep,
                isHovered: hoveredID == "btn_luma_demo_source",
                role: .toggle,
                fontSizePt: 11,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 60
            )
            rightX = srcRect.minX - 10
        }

        // Concise 1-line instruction in the toolbar if room permits
        let instAvail = rightX - segContainer.maxX - 14
        if instAvail > 170 {
            let inst: String
            switch glassLabMode {
            case .photo:
                inst = glassBlindTest
                    ? (glassBlindOutcomeText ?? "Which card is Apple's native Liquid Glass? Pick Surface A or B.")
                    : "Drag the ZeroKit glass card across the photograph."
            case .desktop:
                inst = "Drag the card to punch a live window straight through to macOS desktop glass."
            case .lumaVibrancy:
                inst = lumaDemoAutoSweep
                    ? "Sweeping backdrop luma 0.00 → 1.00 to showcase live vibrancy polarity."
                    : "Move this window over bright vs. dark apps to watch the pill adapt live."
            }
            let instCol = (glassLabMode == .photo && glassBlindTest && glassBlindRevealed) ? ctx.palette.good : ctx.palette.textSecondary
            ctx.drawText(inst, xPt: Float(segContainer.maxX + 12), yPt: Float(topControls.minY + 11), role: (glassLabMode == .photo && glassBlindTest && glassBlindRevealed) ? .semibold : .regular, sizePt: 11.5, color: instCol, maxWidthPt: instAvail, layer: .glassChrome)
        }

        // Full-bleed stage
        let stage = CGRect(x: rect.minX + pad, y: topControls.maxY + 10, width: rect.width - pad * 2, height: max(260, rect.maxY - topControls.maxY - 12))
        lastGlassStageRect = stage
        ctx.recordNamedRect("lab2_glass_stage", rectPt: stage)

        if glassLabMode == .lumaVibrancy {
            buildLumaVibrancyStage(ctx: ctx, stage: stage, hoveredID: hoveredID)
            return
        }

        let dev = canvasView?.compositor.device
        if glassLabMode == .photo {
            if glassSceneIndex % sceneSpec.count == 5 {
                // Identical twin static calibration backdrop: both Left (ZeroKit) and Right (Apple SwiftUI)
                // halves render the exact same high-contrast neutral/color/edge geometry at identical offsets
                // relative to each card so pixel-by-pixel 16-bit HDR diffs have zero backdrop mismatch.
                let baseTone = ctx.palette.isLight
                    ? SIMD4<Float>(0.18, 0.20, 0.24, 1.0)
                    : SIMD4<Float>(0.08, 0.09, 0.11, 1.0)
                ctx.addRect(stage, radiusPt: 22, fill: baseTone, border: ctx.palette.borderStrong, borderWidthPt: 0.75, clipPt: stage, layer: .cards)
                let twinCardW = min(440, (stage.width - 56) * 0.48)
                let twinCardH: CGFloat = 196
                let twinBaseY = stage.midY - twinCardH * 0.5
                let centersX: [CGFloat] = [stage.midX - 14 - twinCardW * 0.5, stage.midX + 14 + twinCardW * 0.5]
                let halfClips: [CGRect] = [
                    CGRect(x: stage.minX, y: stage.minY, width: stage.width * 0.5, height: stage.height),
                    CGRect(x: stage.midX, y: stage.minY, width: stage.width * 0.5, height: stage.height)
                ]
                for idx in 0..<2 {
                    let cx = centersX[idx]
                    let hClip = halfClips[idx].intersection(stage)
                    // 1. Top bright daylight band (0.90 neutral) crossing the card's upper rim (tests HDR > 1.0 rim!)
                    ctx.addRect(CGRect(x: cx - twinCardW * 0.5 - 32, y: twinBaseY - 40, width: twinCardW + 64, height: 112), radiusPt: 0, fill: SIMD4<Float>(0.90, 0.90, 0.90, 1.0), clipPt: hClip, layer: .cards)
                    // 2. Warm amber lamp orb crossing top-left edge (tests inner/outer refraction + edge bleed)
                    ctx.addRect(CGRect(x: cx - twinCardW * 0.5 - 24, y: twinBaseY + 18, width: 118, height: 118), radiusPt: 59, fill: SIMD4<Float>(0.98, 0.76, 0.34, 1.0), fillBottom: SIMD4<Float>(0.88, 0.44, 0.14, 1.0), clipPt: hClip, layer: .cards)
                    // 3. Mid-dark slate band (0.30 neutral) across center right
                    ctx.addRect(CGRect(x: cx + 20, y: twinBaseY + 60, width: twinCardW * 0.5 + 32, height: 84), radiusPt: 0, fill: SIMD4<Float>(0.30, 0.30, 0.30, 1.0), clipPt: hClip, layer: .cards)
                    // 4. Lower-left bright 0.65 neutral band behind nested pill #1 (tests nested pill HDR rim)
                    ctx.addRect(CGRect(x: cx - twinCardW * 0.5 - 20, y: twinBaseY + 124, width: twinCardW * 0.5 + 20, height: 96), radiusPt: 0, fill: SIMD4<Float>(0.65, 0.65, 0.65, 1.0), clipPt: hClip, layer: .cards)
                    // 5. Lower-right rich emerald/cyan band behind nested pill #2 (tests chroma preservation)
                    ctx.addRect(CGRect(x: cx, y: twinBaseY + 124, width: twinCardW * 0.5 + 20, height: 96), radiusPt: 0, fill: SIMD4<Float>(0.18, 0.68, 0.46, 1.0), fillBottom: SIMD4<Float>(0.14, 0.42, 0.78, 1.0), clipPt: hClip, layer: .cards)
                }
            } else {
                let photoTex = curScene.file.flatMap { ShowcasePhotoLibrary.shared.texture(named: $0, device: dev) }
                ctx.addCard(
                    stage,
                    radiusPt: 22,
                    border: ctx.palette.borderStrong,
                    borderWidthPt: 0.75,
                    shadowStrength: 0.45,
                    rgbaTexture: photoTex,
                    videoFrame: curScene.file == nil ? cachedVideoFrame : nil,
                    proceduralSeed: (photoTex == nil && curScene.file != nil) ? (0.35 / 13.7) : nil,
                    clipPt: stage,
                    layer: .cards
                )
            }
        } else {
            // Desktop Glass mode: clean solid Metal canvas with subtle architectural dot grid so the
            // punched SDF cutout card starkly reveals live macOS behind-window desktop glass.
            let stageFill = ctx.palette.isLight
                ? SIMD4<Float>(0.915, 0.922, 0.940, 1.0)
                : SIMD4<Float>(0.082, 0.088, 0.102, 1.0)
            ctx.addRect(stage, radiusPt: 22, fill: stageFill, border: ctx.palette.borderStrong, borderWidthPt: 0.9, clipPt: stage, layer: .baseChrome)
            let dotCol = ctx.palette.isLight
                ? SIMD4<Float>(0.0, 0.0, 0.0, 0.10)
                : SIMD4<Float>(1.0, 1.0, 1.0, 0.085)
            let stepPt: CGFloat = 28
            var gy = stage.minY + 24
            while gy < stage.maxY - 16 {
                var gx = stage.minX + 24
                while gx < stage.maxX - 16 {
                    ctx.addRect(CGRect(x: gx, y: gy, width: 2, height: 2), radiusPt: 1, fill: dotCol, clipPt: stage, layer: .baseChrome)
                    gx += stepPt
                }
                gy += stepPt
            }
            let hint = desktopGlassUsesCABackdrop
                ? "Opaque Metal canvas · drag the card below to punch a 1-NSView CABackdropLayer window to your desktop"
                : "Opaque Metal canvas · drag the card below to punch through to Apple's public NSGlassEffectView"
            let hw = Float(ctx.atlas.measureWidth(text: hint, role: .medium, sizePt: 12))
            ctx.drawText(hint, xPt: Float(stage.midX) - hw * 0.5, yPt: Float(stage.minY + 22), role: .medium, sizePt: 12, color: ctx.palette.textSecondary, maxWidthPt: max(200, stage.width - 36), layer: .baseChrome)
        }

        // Side-by-side Liquid Glass comparison floating cleanly over the photograph!
        // Exact unrounded formula matches SwiftUI Auto Layout (0.48*W - 44.16 capped at 440, centerY + 34).
        let isLiveAB = showNativeGlassAB && hostWindow != nil && glassLabMode == .photo
        lastGlassCardIsLiveAB = isLiveAB
        let isBlindActive = glassBlindTest && !glassBlindRevealed && glassLabMode == .photo && hasNativeLiquidGlass
        let cardW = min(440, (stage.width - 56) * 0.48)
        let cardH: CGFloat = 196
        let baseY = stage.midY - cardH * 0.5

        // When Command Palette is open during an unrevealed Blind Test, SwiftUI hides Apple's substrate;
        // suppress ZeroKit's Metal glass substrate symmetrically so ⌘K NEVER leaks which side is which!
        if showCommandPalette && isBlindActive {
            lastGlassCardRect = .zero
            return
        }

        let baseLeftX: CGFloat
        if isLiveAB {
            baseLeftX = (glassBlindTest && glassBlindSwapped) ? (stage.midX + 14) : (stage.midX - cardW - 14)
        } else if hostWindow == nil && glassLabMode == .photo {
            baseLeftX = stage.midX - cardW - 14
        } else {
            baseLeftX = stage.midX - cardW * 0.5
        }
        let baseCardRect = CGRect(x: baseLeftX, y: baseY, width: cardW, height: cardH)
        lastGlassBaseCardRect = baseCardRect

        // Clamp drag strictly inside the card's valid bounds
        let dragAllowed = !isBlindActive
        let effectiveOff: CGPoint
        if dragAllowed {
            let minXBound: CGFloat = (isLiveAB && glassBlindTest && glassBlindSwapped) ? (stage.midX + 10) : (stage.minX + 14)
            let maxXBound: CGFloat = (isLiveAB && !(glassBlindTest && glassBlindSwapped)) ? (stage.midX - cardW - 10) : (stage.maxX - cardW - 14)
            let minYBound = stage.minY + 14
            let maxYBound = stage.maxY - cardH - 14
            let clampedX = min(maxXBound, max(minXBound, baseCardRect.minX + glassCardOffset.x))
            let clampedY = min(maxYBound, max(minYBound, baseCardRect.minY + glassCardOffset.y))
            effectiveOff = CGPoint(x: clampedX - baseCardRect.minX, y: clampedY - baseCardRect.minY)
            glassCardOffset = effectiveOff
        } else {
            effectiveOff = .zero
            glassCardOffset = .zero
        }

        let deckRect = baseCardRect.offsetBy(dx: effectiveOff.x, dy: effectiveOff.y)
        lastGlassCardRect = deckRect
        ctx.recordNamedRect("lab2_liquid_glass_deck", rectPt: deckRect)

        if ctx.isWindowKey || glassLabMode == .desktop {
            ctx.addSoftShadow(deckRect, radiusPt: 24, sigmaPt: 24, offsetYPt: 8, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.12 : 0.18), layer: glassLabMode == .desktop ? .cardOverlays : .glassChrome)
        }
        if glassLabMode == .desktop {
            ctx.addAlphaCutout(deckRect, radiusPt: 24, opacity: 1.0)
            let cutoutIsLight = ctx.palette.isLight
            ctx.addRect(
                deckRect.insetBy(dx: -0.5, dy: -0.5),
                radiusPt: 24.5,
                fill: .zero,
                border: SIMD4<Float>(0, 0, 0, cutoutIsLight ? 0.16 : 0.42),
                borderWidthPt: 1.0,
                layer: .glassChrome
            )
            ctx.addRect(
                deckRect,
                radiusPt: 24,
                fill: .zero,
                border: cutoutIsLight ? SIMD4<Float>(1, 1, 1, 0.78) : SIMD4<Float>(1, 1, 1, 0.34),
                borderWidthPt: 1.0,
                layer: .glassChrome
            )
        } else {
            ctx.addLiquidGlass(deckRect, radiusPt: 24, border: .zero, borderWidthPt: 0, strength: glassStrength, layer: .glassChrome)
        }

        let surfaceLetter = (glassBlindTest && glassBlindSwapped) ? "B" : "A"
        let deckTitle: String
        if glassLabMode == .desktop {
            deckTitle = desktopGlassUsesCABackdrop
                ? "Desktop CABackdrop (\(Int(caBackdropBlurRadius))pt)"
                : "Desktop Glass (Public API)"
        } else if isBlindActive {
            deckTitle = "Surface \(surfaceLetter)"
        } else {
            deckTitle = "ZeroKit Liquid Glass"
        }

        let badgeTxt: String
        if glassLabMode == .desktop {
            badgeTxt = desktopGlassUsesCABackdrop ? "1 NSVIEW · CA" : "PUBLIC API"
        } else if isBlindActive {
            badgeTxt = "BLIND TEST"
        } else {
            badgeTxt = "ZEROKIT · METAL"
        }
        let badgeCol = isBlindActive ? ctx.palette.textSecondary : ctx.palette.good
        let deckDesc: String
        if isBlindActive {
            deckDesc = "Compare refraction, edge catchlights, and blur clarity over the photograph beneath. Pick which card you think is Apple's native system glass."
        } else if glassLabMode == .desktop {
            deckDesc = desktopGlassUsesCABackdrop
                ? "GPU SDF cutout punches through to a private QuartzCore CABackdropLayer — live behind-window blur while keeping strictly 1 NSView."
                : "GPU SDF cutout punches a transparent hole through this opaque Metal canvas directly to Apple's behind-window NSGlassEffectView."
        } else {
            deckDesc = "Custom Metal Liquid Glass shader — zero AppKit or SwiftUI views. Drag this card across the photograph to inspect lens refraction."
        }

        if !(isBlindActive && isLiveAB) {
            let isCutout = (glassLabMode == .desktop)
            let glassPrimary = ctx.glassInk(.primary)
            let glassSecondary = ctx.glassInk(.secondary)
            let primaryCol = isCutout ? ctx.palette.textPrimary : glassPrimary.color
            let primaryVib: GlyphVibrancy = isCutout ? .none : glassPrimary.vibrancy
            let secondaryCol = isCutout ? ctx.palette.textSecondary : glassSecondary.color
            let secondaryVib: GlyphVibrancy = isCutout ? .none : glassSecondary.vibrancy

            ctx.drawSymbol("sparkles", centerXPt: Float(deckRect.minX + 26), centerYPt: Float(deckRect.minY + 29), pointSize: 15, role: .semibold, color: primaryCol, layer: .glassChrome, vibrancy: primaryVib)
            ctx.drawText(deckTitle, xPt: Float(deckRect.minX + 42), yPt: Float(deckRect.minY + 20), role: .semibold, sizePt: 15, color: primaryCol, maxWidthPt: deckRect.width - 175, layer: .glassChrome, vibrancy: primaryVib)
            let badgeW = Float(ctx.atlas.measureWidth(text: badgeTxt, role: .semibold, sizePt: 10)) + 18
            let badgeRect = CGRect(x: deckRect.maxX - CGFloat(badgeW) - 18, y: deckRect.minY + 18, width: CGFloat(badgeW), height: 20)
            ctx.addRect(
                badgeRect,
                radiusPt: 10,
                fill: SIMD4<Float>(badgeCol.x, badgeCol.y, badgeCol.z, 0.15),
                border: SIMD4<Float>(badgeCol.x, badgeCol.y, badgeCol.z, 0.22),
                borderWidthPt: 0.5,
                layer: .glassChrome
            )
            ctx.drawText(badgeTxt, xPt: Float(badgeRect.minX + 9), yPt: Float(badgeRect.minY + 4), role: .semibold, sizePt: 10, color: badgeCol, layer: .glassChrome)

            let descLines = ctx.atlas.wrapLines(text: deckDesc, role: .regular, sizePt: 12, maxWidthPt: deckRect.width - 40, maxLines: 3)
            for (li, wline) in descLines.enumerated() {
                ctx.drawText(wline.text, xPt: Float(deckRect.minX + 20), yPt: Float(deckRect.minY + 52) + Float(li) * 18.0, role: .regular, sizePt: 12, color: secondaryCol, layer: .glassChrome, vibrancy: secondaryVib)
            }

            let pY = round(deckRect.maxY - 54)
            let pX1 = round(deckRect.minX + 20)
            let pX2 = round(deckRect.minX + 162)
            if isBlindActive {
                ctx.eraButton(id: "glass_blind_pick_zerokit", rect: CGRect(x: pX1, y: pY, width: 146, height: 34), label: "Pick Surface \(surfaceLetter)", symbol: "checkmark.circle", style: .glass, isHovered: hoveredID == "glass_blind_pick_zerokit", fontSizePt: 12, radiusPt: 17, isNestedGlass: true, layer: .glassChrome, zOrder: 65)
            } else if isCutout {
                ctx.eraButton(id: "btn_glass_mode_luma", rect: CGRect(x: pX1, y: pY, width: 158, height: 34), label: "Try Luma Vibrancy", symbol: "sun.max.fill", style: .accent, isHovered: hoveredID == "btn_glass_mode_luma", fontSizePt: 11.5, radiusPt: 17, layer: .glassChrome, zOrder: 65)
                ctx.eraButton(id: "glass_pill_reset", rect: CGRect(x: pX1 + 168, y: pY, width: 118, height: 34), label: "Center Card", symbol: "cube.transparent", style: .subtle, isHovered: hoveredID == "glass_pill_reset", fontSizePt: 11.5, radiusPt: 17, layer: .glassChrome, zOrder: 65)
            } else {
                ctx.eraButton(id: "glass_pill_strength", rect: CGRect(x: pX1, y: pY, width: 132, height: 34), label: glassStrength > 0.5 ? "Lens: Full" : "Lens: Subtle", symbol: "sparkles", style: .glass, isHovered: hoveredID == "glass_pill_strength", fontSizePt: 12, radiusPt: 17, isNestedGlass: true, layer: .glassChrome, zOrder: 65)
                ctx.eraButton(id: "glass_pill_reset", rect: CGRect(x: pX2, y: pY, width: 118, height: 34), label: "Center Card", symbol: "cube.transparent", style: .glass, isHovered: hoveredID == "glass_pill_reset", fontSizePt: 11.5, radiusPt: 17, isNestedGlass: true, layer: .glassChrome, zOrder: 65)
            }
        }

        // In headless capture (where NSHostingView isn't composited), show a Frosted Sheet card on the right
        if hostWindow == nil && glassLabMode == .photo {
            let pY = deckRect.maxY - 54
            let rightRect = CGRect(x: stage.midX + 14, y: baseY, width: cardW, height: cardH)
            let frostTint = ctx.palette.isLight
                ? SIMD4<Float>(0.97, 0.98, 0.995, 0.72)
                : SIMD4<Float>(0.08, 0.09, 0.12, 0.74)
            ctx.addSoftShadow(rightRect, radiusPt: 24, sigmaPt: 26, offsetYPt: 14, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.16 : 0.36), layer: .glassChrome)
            ctx.addLiquidGlass(rightRect, radiusPt: 24, tint: frostTint, border: ctx.palette.glassBorder, borderWidthPt: 0.9, strength: 1.0, layer: .glassChrome)
            ctx.drawSymbol("square.stack.3d.up.fill", centerXPt: Float(rightRect.minX + 26), centerYPt: Float(rightRect.minY + 29), pointSize: 14, role: .semibold, color: ctx.palette.textPrimary, layer: .glassChrome)
            ctx.drawText("Frosted Sheet", xPt: Float(rightRect.minX + 42), yPt: Float(rightRect.minY + 20), role: .semibold, sizePt: 15, color: ctx.palette.textPrimary, maxWidthPt: rightRect.width - 170, layer: .glassChrome)
            let rb = "FROSTED GLASS"
            let rbw = Float(ctx.atlas.measureWidth(text: rb, role: .semibold, sizePt: 10)) + 16
            let yosDarkGlassBadge = !ctx.palette.isLight && ctx.eraProgress < AppleUIEra.identityThreshold && ctx.eraTimeline == .macOS
            let frostedBadgeCol = yosDarkGlassBadge ? SIMD4<Float>(0.36, 0.72, 1.0, 1.0) : ctx.palette.accent
            ctx.badge(text: rb, xPt: Float(rightRect.maxX) - rbw - 18, yPt: Float(rightRect.minY + 18), color: frostedBadgeCol, fontSizePt: 10, layer: .glassChrome)
            let rDesc = "Same Metal surface with an elevated legibility veil for readable modals, popovers, and Spotlight-style palettes in Dark and Light mode."
            let rLines = ctx.atlas.wrapLines(text: rDesc, role: .regular, sizePt: 12, maxWidthPt: rightRect.width - 40, maxLines: 3)
            for (li, wline) in rLines.enumerated() {
                ctx.drawText(wline.text, xPt: Float(rightRect.minX + 20), yPt: Float(rightRect.minY + 52) + Float(li) * 18.0, role: .regular, sizePt: 12, color: ctx.palette.textSecondary, layer: .glassChrome)
            }
            ctx.eraButton(id: "glass_pill_badge", rect: CGRect(x: rightRect.minX + 20, y: pY, width: 132, height: 34), label: "Next Photo", symbol: "photo.on.rectangle.angled", style: ctx.palette.isLight ? .subtle : .glass, isHovered: hoveredID == "glass_pill_badge", fontSizePt: 11.5, radiusPt: 17, layer: .glassChrome, zOrder: 65)
        }
    }

    /// Dedicated full-bleed Luma Vibrancy stage: showcases an oversized interactive Glass Pill Button
    /// whose surface material, behind-window `plusL` / `plusD` vibrancy, rim glow, mid-tone shield,
    /// and ink contrast morph dramatically from live WindowServer `CABackdropLayer.tracksLuma` (or Auto Sweep).
    private func buildLumaVibrancyStage(ctx: RenderContext, stage: CGRect, hoveredID: String?) {
        lastGlassCardIsLiveAB = false
        lastGlassCardRect = .zero

        let lumaActive = tracksBehindWindowLumaEnabled
        let rawLuma = lumaActive ? ctx.behindWindowLuma : nil
        let isLightAdaptive = lumaActive ? ctx.adaptiveGlassIsLight : ctx.palette.isLight
        let targetLuma: Float = rawLuma ?? (isLightAdaptive ? 0.85 : 0.15)
        let targetPolarity: Float = isLightAdaptive ? 1.0 : 0.0
        lumaAnimTarget = targetLuma
        polarityAnimTarget = targetPolarity
        if !lumaAnimInitialized || (hostWindow == nil && !lumaDemoAutoSweep) {
            lumaAnimCurrent = targetLuma
            polarityAnimCurrent = targetPolarity
            lumaAnimInitialized = true
        }
        let smoothLuma = lumaAnimCurrent
        let polT = max(0, min(1, polarityAnimCurrent)) // 0 = dark backdrop, 1 = light backdrop
        let midBoost: Float = {
            guard lumaActive, rawLuma != nil else { return 0 }
            let d = (smoothLuma - 0.5) * 2.0
            return max(0, 1.0 - d * d)
        }()
        let exag = lumaDemoExaggerated

        @inline(__always)
        func mix4(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
            a + (b - a) * t
        }
        @inline(__always)
        func mixF(_ a: Float, _ b: Float, _ t: Float) -> Float {
            a + (b - a) * t
        }

        if lumaDemoAutoSweep {
            // Vertical scrollable feed of large high-contrast photos & bright white gallery cards!
            // Instantly intuitive: just like Safari, Photos, or Apple Music floating a Liquid Glass bar over scrolling content.
            let cardGap: CGFloat = 18
            let cardPad: CGFloat = 20
            let cardH: CGFloat = max(420, stage.height * 0.78)
            let items = Self.lumaFeedItems
            let totalContentH = cardPad * 2 + CGFloat(items.count) * cardH + CGFloat(max(0, items.count - 1)) * cardGap
            lumaFeedScroll.contentExtent = Float(totalContentH)
            lumaFeedScroll.viewportExtent = Float(stage.height)
            let scrollY = CGFloat(lumaFeedScroll.offset)
            let dev = canvasView?.compositor.device

            ctx.addRect(stage, radiusPt: 22, fill: SIMD4<Float>(0.06, 0.07, 0.09, 1.0), clipPt: stage, layer: .cards)

            let cardX = stage.minX + cardPad
            let cardW = stage.width - cardPad * 2
            for (idx, item) in items.enumerated() {
                let cy = stage.minY + cardPad + CGFloat(idx) * (cardH + cardGap) - scrollY
                let cardRect = CGRect(x: cardX, y: cy, width: cardW, height: cardH)
                guard cardRect.maxY > stage.minY - 20 && cardRect.minY < stage.maxY + 20 else { continue }
                let visClip = cardRect.intersection(stage)
                guard !visClip.isNull else { continue }

                if let file = item.photoFile {
                    let tex = ShowcasePhotoLibrary.shared.texture(named: file, device: dev)
                    ctx.addCard(
                        cardRect,
                        radiusPt: 18,
                        border: SIMD4<Float>(1, 1, 1, 0.12),
                        borderWidthPt: 0.75,
                        rgbaTexture: tex,
                        proceduralSeed: tex == nil ? Float(0.2 + Double(idx) * 0.17) : nil,
                        clipPt: stage,
                        layer: .cards
                    )
                    // Subtle bottom-left editorial photo label
                    ctx.drawText(item.kicker, xPt: Float(cardRect.minX + 24), yPt: Float(cardRect.minY + 22), role: .semibold, sizePt: 11, color: SIMD4<Float>(1, 1, 1, 0.74), clipPt: visClip, layer: .cardOverlays)
                    ctx.drawText(item.title, xPt: Float(cardRect.minX + 24), yPt: Float(cardRect.minY + 40), role: .bold, sizePt: 22, color: SIMD4<Float>(1, 1, 1, 0.94), clipPt: visClip, layer: .cardOverlays)
                } else {
                    // Pure-White Minimal Editorial Card (brightest real-world backdrop!)
                    ctx.addRect(cardRect, radiusPt: 18, fill: SIMD4<Float>(0.992, 0.994, 0.998, 1.0), border: SIMD4<Float>(0, 0, 0, 0.08), borderWidthPt: 0.75, clipPt: stage, layer: .cards)
                    ctx.drawText(item.kicker, xPt: Float(cardRect.minX + 36), yPt: Float(cardRect.minY + 30), role: .semibold, sizePt: 11, color: SIMD4<Float>(0.16, 0.44, 0.96, 0.92), clipPt: visClip, layer: .cardOverlays)
                    ctx.drawText(item.title, xPt: Float(cardRect.minX + 36), yPt: Float(cardRect.minY + 50), role: .bold, sizePt: 26, color: SIMD4<Float>(0.08, 0.09, 0.12, 0.95), clipPt: visClip, layer: .cardOverlays)
                    let lines = [
                        "Scroll large dark photographs and bright white editorial pages directly behind",
                        "the floating Liquid Glass bar. ZeroKit measures live backdrop luminance and",
                        "transitions between plusLighter and plusDarker vibrancy smoothly at 120 Hz.",
                        "",
                        "Compare the Static Glass bar underneath: locked to System Dark Mode, its white",
                        "typography washes out over bright cards while the Adaptive bar stays crisp."
                    ]
                    for (li, line) in lines.enumerated() where !line.isEmpty {
                        ctx.drawText(line, xPt: Float(cardRect.minX + 36), yPt: Float(cardRect.minY + 96 + CGFloat(li) * 26), role: .regular, sizePt: 14.5, color: SIMD4<Float>(0.24, 0.27, 0.34, 0.86), clipPt: visClip, layer: .cardOverlays)
                    }
                    let stripY = cardRect.maxY - 78
                    if stripY > cardRect.minY + 260 {
                        ctx.addRect(CGRect(x: cardRect.minX + 36, y: stripY, width: cardRect.width - 72, height: 50), radiusPt: 12, fill: SIMD4<Float>(0.945, 0.962, 0.992, 1.0), border: SIMD4<Float>(0.16, 0.44, 0.96, 0.14), borderWidthPt: 0.75, clipPt: visClip, layer: .cards)
                        ctx.drawText("CABackdropLayer.tracksLuma · Pill-Locked lumaSubrect · 0 TCC · 1 NSView", xPt: Float(cardRect.minX + 54), yPt: Float(stripY + 17), role: .monoMedium, sizePt: 11.5, color: SIMD4<Float>(0.14, 0.32, 0.68, 0.90), clipPt: visClip, layer: .cardOverlays)
                    }
                }
            }

            // Subtle macOS vertical scrollbar on the right edge of the feed
            if lumaFeedScroll.maxOffset > 1 {
                let sbTrack = CGRect(x: stage.maxX - 10, y: stage.minY + 18, width: 5, height: stage.height - 36)
                let thumbFrac = max(0.12, min(1.0, Float(stage.height / totalContentH)))
                let thumbH = max(32, sbTrack.height * CGFloat(thumbFrac))
                let scrollFrac = CGFloat(max(0, min(1, lumaFeedScroll.offset / max(1, lumaFeedScroll.maxOffset))))
                let thumbY = sbTrack.minY + (sbTrack.height - thumbH) * scrollFrac
                ctx.addRect(CGRect(x: sbTrack.minX, y: thumbY, width: sbTrack.width, height: thumbH), radiusPt: 2.5, fill: mix4(SIMD4<Float>(1, 1, 1, 0.36), SIMD4<Float>(0, 0, 0, 0.28), polT), clipPt: stage, layer: .glassChrome)
            }

            ctx.addRect(stage, radiusPt: 22, fill: .zero, border: ctx.palette.borderStrong, borderWidthPt: 0.75, layer: .glassChrome)
        } else {
            ctx.addAlphaCutout(stage, radiusPt: 22, opacity: 1.0)
            ctx.addRect(
                stage,
                radiusPt: 22,
                fill: .zero,
                border: mix4(SIMD4<Float>(1, 1, 1, 0.20), SIMD4<Float>(0, 0, 0, 0.16), polT),
                borderWidthPt: 0.75,
                layer: .glassChrome
            )
        }

        // Subtle quiet top caption pill (only in Live Desktop mode; in Photo Feed the scrolling cards speak for themselves!)
        if !lumaDemoAutoSweep {
            let captionText = lumaActive
                ? "LIVE WINDOWSERVER tracksLuma (PILL-LOCKED) · DRAG OVER BRIGHT & DARK APPS"
                : "tracksLuma PAUSED · PILL FROZEN TO SYSTEM APPEARANCE"
            let capW = min(stage.width - 36, CGFloat(ctx.atlas.measureWidth(text: captionText, role: .semibold, sizePt: 10.5)) + 26)
            let capRect = CGRect(x: round(stage.midX - capW * 0.5), y: round(stage.minY + 18), width: round(capW), height: 24)
            let capFill = mix4(SIMD4<Float>(0.04, 0.05, 0.08, 0.38), SIMD4<Float>(1.0, 1.0, 1.0, 0.56), polT)
            let capTextCol = mix4(SIMD4<Float>(0.96, 0.97, 1.0, 0.90), SIMD4<Float>(0.08, 0.10, 0.14, 0.86), polT)
            ctx.addRect(capRect, radiusPt: 12, fill: capFill, border: mix4(SIMD4<Float>(1, 1, 1, 0.14), SIMD4<Float>(0, 0, 0, 0.10), polT), borderWidthPt: 0.5, clipPt: stage, layer: .glassChrome)
            let capMeasuredW = Float(ctx.atlas.measureWidth(text: captionText, role: .semibold, sizePt: 10.5))
            ctx.drawText(captionText, xPt: Float(capRect.midX) - capMeasuredW * 0.5, yPt: Float(capRect.midY - 6.5), role: .semibold, sizePt: 10.5, color: capTextCol, clipPt: capRect, layer: .glassChrome)
        }

        // CENTERPIECE: Genuine Apple-Calibrated Liquid Glass HUD Pill (zero tacky thick borders or solid stickers!)
        let pillW = min(508, max(340, stage.width - 72))
        let heroH: CGFloat = 78
        let staticH: CGFloat = 50
        let gapH: CGFloat = 16
        let totalStackH = heroH + gapH + staticH
        let stackTopY = round(stage.minY + max(56, (stage.height - 62 - totalStackH) * 0.5))

        let heroHovered = (hoveredID == "luma_hero_pill")
        let heroPressed = (ctx.pressedElementID == "luma_hero_pill")
        let heroLiftY: CGFloat = heroPressed ? 1.5 : (heroHovered ? -1.5 : 0.0)
        let heroRect = CGRect(x: round(stage.midX - pillW * 0.5), y: stackTopY + heroLiftY, width: round(pillW), height: heroH)
        ctx.recordNamedRect("lab2_luma_hero_pill", rectPt: heroRect)

        // Lock CABackdropLayer's lumaSubrect right onto the Hero Pill in Live Desktop mode
        if !lumaDemoAutoSweep && lumaActive {
            canvasView?.behindWindowLumaSubrectPt = CGRect(x: heroRect.minX, y: stackTopY, width: heroRect.width, height: heroH)
        } else {
            canvasView?.behindWindowLumaSubrectPt = nil
        }

        // Gentle natural grounding shadow (no neon glow!)
        let heroShadowCol = mix4(
            SIMD4<Float>(0.0, 0.0, 0.0, 0.34),
            SIMD4<Float>(0.0, 0.0, 0.0, 0.14),
            polT
        )
        ctx.addSoftShadow(heroRect, radiusPt: Float(heroH * 0.5), sigmaPt: 26, offsetYPt: heroPressed ? 4 : 10, color: heroShadowCol, layer: .glassChrome)

        let midAlphaLift: Float = (exag ? 0.08 : 0.03) * midBoost
        let darkGlassTint = SIMD4<Float>(0.05, 0.06, 0.09, (exag ? 0.24 : 0.14) + midAlphaLift)
        let lightGlassTint = SIMD4<Float>(0.99, 0.995, 1.00, (exag ? 0.44 : 0.28) + midAlphaLift)
        let adaptedPillTint: SIMD4<Float> = lumaActive
            ? mix4(darkGlassTint, lightGlassTint, polT)
            : (ctx.palette.isLight ? lightGlassTint : darkGlassTint)

        if lumaDemoAutoSweep {
            // Genuine ZeroKit Liquid Glass optical lens shader (directional anisotropic specular catchlights + G2 refraction, NO uniform white border!)
            ctx.addLiquidGlass(
                heroRect,
                radiusPt: Float(heroH * 0.5),
                tint: adaptedPillTint,
                border: mix4(SIMD4<Float>(1, 1, 1, 0.18), SIMD4<Float>(0, 0, 0, 0.09), polT),
                borderWidthPt: 0.5,
                strength: 1.0,
                lightModeOverride: polT,
                layer: .glassChrome
            )
        } else {
            // Live Desktop cutout: whisper-thin 0.5pt hairline edge (no thick white border, no fake top oval!)
            ctx.addRect(heroRect, radiusPt: Float(heroH * 0.5), fill: adaptedPillTint, layer: .glassChrome)
            ctx.addRect(
                heroRect,
                radiusPt: Float(heroH * 0.5),
                fill: .zero,
                border: mix4(SIMD4<Float>(1, 1, 1, 0.24), SIMD4<Float>(0, 0, 0, 0.12), polT),
                borderWidthPt: 0.65,
                layer: .glassChrome
            )
        }

        // Delicate translucent glass icon well (NOT a chunky solid white/black circle!)
        let iconOrbSize: CGFloat = 46
        let iconOrb = CGRect(x: heroRect.minX + 16, y: heroRect.midY - iconOrbSize * 0.5, width: iconOrbSize, height: iconOrbSize)
        let iconOrbFill = mix4(
            SIMD4<Float>(1.0, 1.0, 1.0, exag ? 0.14 : 0.10),
            SIMD4<Float>(0.05, 0.06, 0.10, exag ? 0.09 : 0.06),
            polT
        )
        let iconGlyphCol = mix4(
            SIMD4<Float>(0.97, 0.98, 1.0, 0.96),
            SIMD4<Float>(0.08, 0.10, 0.14, 0.92),
            polT
        )
        if lumaDemoAutoSweep {
            ctx.addLiquidGlass(
                iconOrb,
                radiusPt: Float(iconOrbSize * 0.5),
                tint: iconOrbFill,
                border: mix4(SIMD4<Float>(1, 1, 1, 0.16), SIMD4<Float>(0, 0, 0, 0.08), polT),
                borderWidthPt: 0.5,
                strength: 0.75,
                lightModeOverride: polT,
                isNested: true,
                layer: .glassChrome
            )
        } else {
            ctx.addRect(iconOrb, radiusPt: Float(iconOrbSize * 0.5), fill: iconOrbFill, border: mix4(SIMD4<Float>(1, 1, 1, 0.16), SIMD4<Float>(0, 0, 0, 0.08), polT), borderWidthPt: 0.5, layer: .glassChrome)
        }
        let heroSymbol = isLightAdaptive ? "sun.max.fill" : "moon.stars.fill"
        ctx.drawSymbol(heroSymbol, centerXPt: Float(iconOrb.midX), centerYPt: Float(iconOrb.midY), pointSize: 18, role: .semibold, color: iconGlyphCol, layer: .glassChrome)

        // Sleek nested Liquid Glass trailing controls (no opaque stickers!)
        let tapBadgeText = lumaHeroPillClicks == 0 ? "Action" : "Tapped \(lumaHeroPillClicks)×"
        let tapBadgeW = CGFloat(ctx.atlas.measureWidth(text: tapBadgeText, role: .semibold, sizePt: 12)) + 26
        let tapBadgeRect = CGRect(x: heroRect.maxX - tapBadgeW - 16, y: heroRect.midY - 17, width: tapBadgeW, height: 34)
        let auxBtnSize: CGFloat = 34
        let auxBtnRect = CGRect(x: tapBadgeRect.minX - auxBtnSize - 8, y: heroRect.midY - auxBtnSize * 0.5, width: auxBtnSize, height: auxBtnSize)

        let nestedFill = mix4(SIMD4<Float>(1, 1, 1, 0.12), SIMD4<Float>(0.05, 0.06, 0.10, 0.07), polT)
        let nestedBorder = mix4(SIMD4<Float>(1, 1, 1, 0.18), SIMD4<Float>(0, 0, 0, 0.09), polT)
        let nestedInk = mix4(SIMD4<Float>(0.97, 0.98, 1.0, 0.95), SIMD4<Float>(0.08, 0.10, 0.14, 0.92), polT)

        if lumaDemoAutoSweep {
            ctx.addLiquidGlass(auxBtnRect, radiusPt: Float(auxBtnSize * 0.5), tint: nestedFill, border: nestedBorder, borderWidthPt: 0.5, strength: 0.7, lightModeOverride: polT, isNested: true, layer: .glassChrome)
            ctx.addLiquidGlass(tapBadgeRect, radiusPt: 17, tint: mix4(SIMD4<Float>(1, 1, 1, 0.16), SIMD4<Float>(0.05, 0.06, 0.10, 0.10), polT), border: nestedBorder, borderWidthPt: 0.5, strength: 0.75, lightModeOverride: polT, isNested: true, layer: .glassChrome)
        } else {
            ctx.addRect(auxBtnRect, radiusPt: Float(auxBtnSize * 0.5), fill: nestedFill, border: nestedBorder, borderWidthPt: 0.5, layer: .glassChrome)
            ctx.addRect(tapBadgeRect, radiusPt: 17, fill: mix4(SIMD4<Float>(1, 1, 1, 0.16), SIMD4<Float>(0.05, 0.06, 0.10, 0.10), polT), border: nestedBorder, borderWidthPt: 0.5, layer: .glassChrome)
        }
        ctx.drawSymbol("waveform", centerXPt: Float(auxBtnRect.midX), centerYPt: Float(auxBtnRect.midY), pointSize: 13, role: .semibold, color: nestedInk, layer: .glassChrome)
        let tapTextW = Float(ctx.atlas.measureWidth(text: tapBadgeText, role: .semibold, sizePt: 12))
        ctx.drawText(tapBadgeText, xPt: Float(tapBadgeRect.midX) - tapTextW * 0.5, yPt: Float(tapBadgeRect.midY - 7), role: .semibold, sizePt: 12, color: nestedInk, layer: .glassChrome)

        // Hero Pill Title & Quiet Telemetry Subtitle (clean SF Pro + adaptive vibrancy)
        let useMetalGlyphVibrancy = lumaDemoAutoSweep && !exag
        let adaptiveVib = ctx.adaptiveGlassInk(.primary)
        let adaptiveSubVib = ctx.adaptiveGlassInk(.secondary)
        let heroTitleCol: SIMD4<Float> = useMetalGlyphVibrancy
            ? adaptiveVib.color
            : mix4(SIMD4<Float>(0.98, 0.99, 1.0, 0.97), SIMD4<Float>(0.06, 0.07, 0.10, 0.94), polT)
        let heroTitleVib: GlyphVibrancy = useMetalGlyphVibrancy ? adaptiveVib.vibrancy : .none
        let heroSubCol: SIMD4<Float> = useMetalGlyphVibrancy
            ? adaptiveSubVib.color
            : mix4(SIMD4<Float>(0.84, 0.90, 0.96, 0.80), SIMD4<Float>(0.22, 0.25, 0.32, 0.78), polT)
        let heroSubVib: GlyphVibrancy = useMetalGlyphVibrancy ? adaptiveSubVib.vibrancy : .none

        let textX = Float(iconOrb.maxX + 14)
        let labelMaxW = max(140, auxBtnRect.minX - CGFloat(textX) - 10)
        ctx.drawText("Adaptive Glass HUD", xPt: textX, yPt: Float(heroRect.minY + 18), role: .semibold, sizePt: 16.5, color: heroTitleCol, maxWidthPt: labelMaxW, layer: .glassChrome, vibrancy: heroTitleVib)
        let modeDesc: String = {
            if !lumaActive { return "Luma Off · System \(ctx.palette.isLight ? "Light" : "Dark")" }
            let vibTag = isLightAdaptive ? "plusDarker" : "plusLighter"
            return String(format: "%@ · %@ · %.2f", isLightAdaptive ? "LIGHT" : "DARK", vibTag, smoothLuma)
        }()
        ctx.drawText(modeDesc, xPt: textX, yPt: Float(heroRect.minY + 42), role: .mono, sizePt: 11.5, color: heroSubCol, maxWidthPt: labelMaxW, layer: .glassChrome, vibrancy: heroSubVib)

        ctx.registerHit(HitRegion(
            id: "luma_hero_pill",
            rectPt: heroRect,
            zOrder: 68,
            role: .button,
            label: "Adaptive Glass HUD",
            value: modeDesc,
            groupID: "glass_luma_pills"
        ))

        // REFERENCE CONTROL: Static Liquid Glass HUD (No Luma) directly below — identical native Liquid Glass, frozen to system appearance
        let staticRect = CGRect(x: heroRect.minX, y: heroRect.maxY + gapH, width: heroRect.width, height: staticH)
        ctx.recordNamedRect("lab2_luma_static_pill", rectPt: staticRect)
        let staticFill = ctx.palette.isLight
            ? SIMD4<Float>(0.98, 0.99, 1.0, 0.24)
            : SIMD4<Float>(0.05, 0.06, 0.09, 0.16)
        let staticInk = ctx.palette.isLight
            ? SIMD4<Float>(0.08, 0.09, 0.12, 0.86)
            : SIMD4<Float>(0.97, 0.98, 1.00, 0.88)
        let staticSub = ctx.palette.isLight
            ? SIMD4<Float>(0.24, 0.26, 0.30, 0.70)
            : SIMD4<Float>(0.82, 0.86, 0.92, 0.72)
        if lumaDemoAutoSweep {
            ctx.addLiquidGlass(
                staticRect,
                radiusPt: Float(staticH * 0.5),
                tint: staticFill,
                border: ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.09) : SIMD4<Float>(1, 1, 1, 0.16),
                borderWidthPt: 0.5,
                strength: 0.9,
                lightModeOverride: ctx.palette.isLight ? 1.0 : 0.0,
                layer: .glassChrome
            )
        } else {
            ctx.addRect(
                staticRect,
                radiusPt: Float(staticH * 0.5),
                fill: staticFill,
                border: ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.10) : SIMD4<Float>(1, 1, 1, 0.18),
                borderWidthPt: 0.5,
                layer: .glassChrome
            )
        }
        ctx.drawSymbol("lock.fill", centerXPt: Float(staticRect.minX + 30), centerYPt: Float(staticRect.midY), pointSize: 13, role: .medium, color: staticSub, layer: .glassChrome)
        ctx.drawText("Static Glass HUD (No Luma Tracking)", xPt: Float(staticRect.minX + 48), yPt: Float(staticRect.minY + 9), role: .semibold, sizePt: 13, color: staticInk, maxWidthPt: staticRect.width - 66, layer: .glassChrome)
        ctx.drawText("Frozen to System \(ctx.palette.isLight ? "Light" : "Dark") Mode — washes out over opposite backdrops", xPt: Float(staticRect.minX + 48), yPt: Float(staticRect.minY + 27), role: .regular, sizePt: 11, color: staticSub, maxWidthPt: staticRect.width - 66, layer: .glassChrome)

        // Bottom Live WindowServer `tracksLuma` Telemetry Bar
        let hudW = min(690, max(300, stage.width - 36))
        let hudH: CGFloat = 40
        let hudRect = CGRect(x: round(stage.midX - hudW * 0.5), y: round(stage.maxY - hudH - 14), width: hudW, height: hudH)
        ctx.recordNamedRect("lab2_tracks_luma_hud", rectPt: hudRect)
        let hudFill = mix4(
            SIMD4<Float>(0.07, 0.08, 0.11, lumaDemoAutoSweep ? 0.54 : 0.72),
            SIMD4<Float>(0.97, 0.98, 0.995, lumaDemoAutoSweep ? 0.68 : 0.78),
            polT
        )
        let hudPrimary = mix4(SIMD4<Float>(0.96, 0.97, 1.0, 0.95), SIMD4<Float>(0.05, 0.06, 0.09, 0.95), polT)
        let hudSecondary = mix4(SIMD4<Float>(0.76, 0.80, 0.86, 0.88), SIMD4<Float>(0.22, 0.24, 0.30, 0.86), polT)
        if lumaDemoAutoSweep {
            ctx.addSoftShadow(hudRect, radiusPt: 20, sigmaPt: 18, offsetYPt: 6, color: SIMD4<Float>(0, 0, 0, mixF(0.32, 0.12, polT)), layer: .glassChrome)
            ctx.addLiquidGlass(hudRect, radiusPt: 20, tint: hudFill, border: mix4(SIMD4<Float>(1, 1, 1, 0.18), SIMD4<Float>(0, 0, 0, 0.09), polT), borderWidthPt: 0.5, strength: 0.85, lightModeOverride: polT, clipPt: stage, layer: .glassChrome)
        } else {
            ctx.addRect(hudRect, radiusPt: 20, fill: hudFill, border: mix4(SIMD4<Float>(1, 1, 1, 0.18), SIMD4<Float>(0, 0, 0, 0.10), polT), borderWidthPt: 0.5, clipPt: stage, layer: .glassChrome)
        }

        let lumaDotCol: SIMD4<Float> = !lumaActive
            ? ctx.palette.textMuted
            : (rawLuma != nil ? ctx.palette.good : ctx.palette.accent)
        ctx.addRect(CGRect(x: hudRect.minX + 12, y: hudRect.midY - 4, width: 8, height: 8), radiusPt: 4, fill: lumaDotCol, clipPt: hudRect, layer: .glassChrome)

        let lumaValStr = rawLuma != nil ? String(format: "Luma %.2f", smoothLuma) : (lumaActive ? "Luma --" : "Luma Off")
        ctx.drawText(lumaValStr, xPt: Float(hudRect.minX + 26), yPt: Float(hudRect.midY - 7), role: .monoMedium, sizePt: 11.5, color: hudPrimary, clipPt: hudRect, layer: .glassChrome)

        // Visual 0.0 -> 1.0 luminance ramp with 0.46 / 0.58 hysteresis thresholds + smoothly animated 120 Hz needle
        let meterX = hudRect.minX + 106
        let meterW = max(72, min(190, hudRect.width - 430))
        if hudRect.width >= 480 {
            let meterRect = CGRect(x: meterX, y: hudRect.midY - 4, width: meterW, height: 8)
            ctx.addRect(meterRect, radiusPt: 4, fill: SIMD4<Float>(0.10, 0.11, 0.14, 1.0), border: ctx.palette.border, borderWidthPt: 0.5, clipPt: hudRect, layer: .glassChrome)
            let segs = 12
            let segW = meterRect.width / CGFloat(segs)
            for s in 0..<segs {
                let t = Float(s) / Float(segs - 1)
                let g = 0.08 + t * 0.86
                let sr = CGRect(x: meterRect.minX + CGFloat(s) * segW, y: meterRect.minY, width: segW + 0.5, height: meterRect.height)
                ctx.addRect(sr, radiusPt: (s == 0 || s == segs - 1) ? 4 : 0, fill: SIMD4<Float>(g, g, g + 0.02 * (1 - t), 0.95), clipPt: meterRect, layer: .glassChrome)
            }
            let tick46X = meterRect.minX + meterRect.width * 0.46
            let tick58X = meterRect.minX + meterRect.width * 0.58
            ctx.addRect(CGRect(x: tick46X, y: meterRect.minY - 2, width: 1.5, height: 12), radiusPt: 0.75, fill: SIMD4<Float>(1, 1, 1, 0.72), clipPt: hudRect, layer: .glassChrome)
            ctx.addRect(CGRect(x: tick58X, y: meterRect.minY - 2, width: 1.5, height: 12), radiusPt: 0.75, fill: SIMD4<Float>(0, 0, 0, 0.72), clipPt: hudRect, layer: .glassChrome)
            if rawLuma != nil {
                let kx = meterRect.minX + meterRect.width * CGFloat(max(0, min(1, smoothLuma)))
                let knobR = CGRect(x: kx - 5, y: meterRect.midY - 5, width: 10, height: 10)
                ctx.addRect(knobR, radiusPt: 5, fill: ctx.palette.accent, border: SIMD4<Float>(1, 1, 1, 0.95), borderWidthPt: 1.5, clipPt: hudRect, layer: .glassChrome)
            }
        }

        let polLabel = isLightAdaptive ? "Light Backdrop" : "Dark Backdrop"
        let vibLabel = isLightAdaptive ? "plusDarker" : "plusLighter"
        let boostPct = Int((midBoost * 100.0).rounded())
        let summary = "\(polLabel) · \(vibLabel) · Boost +\(boostPct)%"
        let sumW = Float(ctx.atlas.measureWidth(text: summary, role: .mono, sizePt: 10.5))
        let sumX = max(Float(meterX + meterW + 12), Float(hudRect.maxX) - sumW - 14)
        ctx.drawText(summary, xPt: sumX, yPt: Float(hudRect.midY - 6.5), role: .mono, sizePt: 10.5, color: hudSecondary, maxWidthPt: max(80, hudRect.maxX - CGFloat(sumX) - 10), clipPt: hudRect, layer: .glassChrome)
    }

    // MARK: - Tab 6: Native Text Engine (Multilingual IME, RTL, Right-Click Menus & VoiceOver)

    private func buildTextAndAXLab(ctx: RenderContext, rect: CGRect, hoveredID: String?, focusedID: String?) {
        let rootBox = LayoutBox(
            id: "lab4_root",
            axis: .horizontal,
            gap: 16,
            padding: LayoutInsets(top: 10, right: 20, bottom: 52, left: 20),
            children: [
                LayoutBox(id: "lab4_editor_col", axis: .vertical, gap: 10, flexGrow: 2.3),
                LayoutBox(id: "lab4_ax_col", axis: .vertical, gap: 10, width: 320, minWidth: 270, flexGrow: 0.7)
            ]
        )
        let resolved = FlexLayout.compute(rootBox, in: rect)
        let leftCol = resolved.rect("lab4_editor_col") ?? rect
        let rightCol = resolved.rect("lab4_ax_col") ?? rect
        ctx.recordNamedRect("lab4_editor_col", rectPt: leftCol)
        ctx.recordNamedRect("lab4_ax_col", rectPt: rightCol)

        // Left: Clean plain-English header + quick multilingual insert toolbar + Search + Editor
        let is1984Text = ctx.eraProgress < 0.5 && !ctx.lockModernChrome
        if is1984Text {
            let hdrPlate = CGRect(x: leftCol.minX, y: leftCol.minY - 2, width: leftCol.width, height: 40)
            ctx.addRect(hdrPlate, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.25, bypassStyleTransform: true)
            ctx.drawText("Native Text Engine", xPt: Float(leftCol.minX + 8), yPt: Float(leftCol.minY + 1), role: .semibold, sizePt: 14.5, color: SIMD4<Float>(0, 0, 0, 1))
            ctx.drawText("Full macOS IME, dead keys, Arabic RTL, Color Emoji, undo/redo, and right-click menus — zero NSTextView.", xPt: Float(leftCol.minX + 8), yPt: Float(leftCol.minY + 20), role: .regular, sizePt: 11.0, color: SIMD4<Float>(0, 0, 0, 1), maxWidthPt: leftCol.width - 16)
        } else {
            ctx.drawText("Native Text Engine", xPt: Float(leftCol.minX), yPt: Float(leftCol.minY), role: .semibold, sizePt: 15, color: ctx.palette.textPrimary)
            ctx.drawText("Full macOS IME, dead keys, Arabic RTL, Color Emoji, undo/redo, and right-click menus — zero NSTextView.", xPt: Float(leftCol.minX), yPt: Float(leftCol.minY + 21), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: leftCol.width)
        }

        let toolY = leftCol.minY + 44
        let tools: [(String, String)] = [
            ("btn_insert_cjk", "+ 日本語"),
            ("btn_insert_arabic", "+ العربية"),
            ("btn_insert_emoji", "+ 🚀✨"),
            ("btn_editor_undo", "Undo"),
            ("btn_editor_redo", "Redo")
        ]
        var tx = leftCol.minX
        for (id, lbl) in tools {
            let w: CGFloat = 78
            ctx.eraButton(id: id, rect: CGRect(x: tx, y: toolY, width: w, height: 28), label: lbl, style: .subtle, isHovered: hoveredID == id, groupID: "editor_tools", fontSizePt: 11.5, radiusPt: 14, zOrder: 25)
            tx += w + 8
        }

        // Pure-Metal Search Input (live-highlights matches inside lab4_main_editor!)
        let caretVisible = canvasView?.isCaretBlinkVisible ?? true
        let searchQuery = searchEditor.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchCount: Int = {
            guard !searchQuery.isEmpty else { return 0 }
            let ns = mainEditor.text as NSString
            var count = 0
            var loc = 0
            while loc < ns.length {
                let r = ns.range(of: searchQuery, options: [.caseInsensitive], range: NSRange(location: loc, length: ns.length - loc))
                if r.location == NSNotFound || r.length == 0 { break }
                count += 1
                loc = r.location + r.length
            }
            return count
        }()

        let searchRect = CGRect(x: leftCol.minX, y: toolY + 38, width: leftCol.width, height: 36)
        let badgeText = searchQuery.isEmpty ? "" : (matchCount == 1 ? "1 match" : "\(matchCount) matches")
        let badgeW: CGFloat = searchQuery.isEmpty ? 0 : CGFloat(Float(ctx.atlas.measureWidth(text: badgeText, role: .semibold, sizePt: 10.5)) + 16)
        let trailingReserve: CGFloat = searchQuery.isEmpty ? 0 : (badgeW + 12)
        let searchLayout = ctx.textEditor(
            id: "lab4_search_field",
            rect: searchRect,
            state: searchEditor,
            placeholder: "⌘F Highlight matches in editor…",
            role: .regular,
            fontSizePt: 12.5,
            multiline: false,
            isFocused: focusedEditorID == "lab4_search_field",
            useGlass: false,
            axRole: .searchField,
            groupID: "lab4_inputs",
            showSolidCaret: caretVisible,
            trailingInsetPt: trailingReserve,
            zOrder: 25
        )
        editorContexts["lab4_search_field"] = ActiveTextInputContext(id: "lab4_search_field", rectPt: searchRect, layout: searchLayout, multiline: false, trailingInsetPt: trailingReserve)
        if !searchQuery.isEmpty {
            let mCol = matchCount > 0 ? ctx.palette.good : ctx.palette.danger
            ctx.badge(text: badgeText, xPt: Float(searchRect.maxX - badgeW) - 8, yPt: Float(searchRect.minY + 8), color: mCol, fontSizePt: 10.5, layer: .cardOverlays)
        }

        // Main Multiline Pure-Metal Editor
        let editorRect = CGRect(x: leftCol.minX, y: searchRect.maxY + 12, width: leftCol.width, height: max(180, leftCol.maxY - searchRect.maxY - 12))
        let mainLayout = ctx.textEditor(
            id: "lab4_main_editor",
            rect: editorRect,
            state: mainEditor,
            placeholder: "Type anything — English, Svenska, 日本語, العربية, Emoji…",
            role: .regular,
            fontSizePt: 14.0,
            multiline: true,
            isFocused: focusedEditorID == "lab4_main_editor",
            useGlass: false,
            axRole: .textArea,
            groupID: "lab4_inputs",
            searchHighlightQuery: searchQuery.isEmpty ? nil : searchQuery,
            showSolidCaret: caretVisible,
            zOrder: 25
        )
        editorContexts["lab4_main_editor"] = ActiveTextInputContext(id: "lab4_main_editor", rectPt: editorRect, layout: mainLayout, multiline: true)

        // Right: Live VoiceOver & IME Input Status Card (fills space cleanly with genuinely helpful live state!)
        ctx.addSoftShadow(rightCol, radiusPt: 16, sigmaPt: 14, offsetYPt: 6, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.08 : 0.25))
        ctx.addRect(rightCol, radiusPt: 16, fill: ctx.palette.surface, border: ctx.palette.borderStrong, borderWidthPt: 0.75)

        ctx.drawSymbol("accessibility", centerXPt: Float(rightCol.minX + 22), centerYPt: Float(rightCol.minY + 24), pointSize: 15, role: .semibold, color: ctx.palette.accent)
        ctx.drawText("VoiceOver & IME", xPt: Float(rightCol.minX + 38), yPt: Float(rightCol.minY + 15), role: .semibold, sizePt: 13.5, color: ctx.palette.textPrimary)

        let nsViewCount = ProcessTelemetry.totalWindowNSViewCount(for: canvasView?.window)
        let axBuilds = canvasView?.axBridge.axBuildCount ?? 0
        let voStatus = axBuilds > 0 ? "AX Tree Synced (\(axBuilds))" : "AX Tree: On-Demand"
        ctx.badge(text: voStatus, xPt: Float(rightCol.minX + 14), yPt: Float(rightCol.minY + 42), color: ctx.palette.good, fontSizePt: 10.5)

        // Live IME / Selection readout tiles (consistent Swift character units!)
        let activeEd = (focusedEditorID == "lab4_search_field") ? searchEditor : mainEditor
        let focusedName = (focusedEditorID == "lab4_search_field") ? "AXSearchField" : "AXTextArea"
        let selRange = activeEd.selectionUTF16
        let caretCharIdx: Int = {
            let utf16 = activeEd.text.utf16
            let clamped = min(utf16.count, max(0, activeEd.caretUTF16))
            let idx = utf16.index(utf16.startIndex, offsetBy: clamped)
            return activeEd.text.distance(from: activeEd.text.startIndex, to: idx)
        }()
        let selStr = selRange.isEmpty ? "Caret \(caretCharIdx) / \(activeEd.text.count)" : "UTF-16 \(selRange.lowerBound)..\(selRange.upperBound)"
        let markedStr = activeEd.markedRangeUTF16.map { "\($0.count) composing" } ?? "None"
        let lineCount = max(1, mainEditor.text.split(separator: "\n", omittingEmptySubsequences: false).count)

        let kvRows: [(String, String)] = [
            ("Focused Role", focusedName),
            ("Selection", selStr),
            ("Document", "\(mainEditor.text.count) chars · \(lineCount) lines"),
            ("IME Marked Text", markedStr),
            ("Window NSViews", "\(nsViewCount) (0 NSTextView)")
        ]
        var ky = Float(rightCol.minY + 76)
        for (k, v) in kvRows {
            let r = CGRect(x: rightCol.minX + 14, y: CGFloat(ky), width: rightCol.width - 28, height: 26)
            if is1984Text {
                ctx.addRect(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1.0), radiusPt: 0, fill: SIMD4<Float>(0, 0, 0, 1), bypassStyleTransform: true)
            } else {
                ctx.addRect(r, radiusPt: 7, fill: ctx.palette.surfaceSubtle)
            }
            ctx.drawText(k, xPt: Float(r.minX + 10), yPt: ky + 5.5, role: .medium, sizePt: 11, color: is1984Text ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.textSecondary)
            let vw = Float(ctx.atlas.measureWidth(text: v, role: .monoMedium, sizePt: 10.5))
            ctx.drawText(v, xPt: Float(r.maxX) - min(vw, Float(r.width * 0.56)) - 10, yPt: ky + 5.5, role: .monoMedium, sizePt: 10.5, color: is1984Text ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.textPrimary, maxWidthPt: r.width * 0.56)
            ky += 31
        }

        // Exposed Accessibility Elements section
        let sepY = CGFloat(ky + 6)
        ctx.addRect(CGRect(x: rightCol.minX + 14, y: sepY, width: rightCol.width - 28, height: is1984Text ? 1.25 : 0.75), fill: is1984Text ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.border, bypassStyleTransform: is1984Text)
        ctx.drawText("Projected AX Elements", xPt: Float(rightCol.minX + 14), yPt: Float(sepY + 10), role: .semibold, sizePt: 11.5, color: is1984Text ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.textSecondary)

        let rowsClip = CGRect(x: rightCol.minX + 14, y: sepY + 30, width: rightCol.width - 28, height: max(40, rightCol.maxY - sepY - 40))
        let liveRegions = ctx.currentHitRegions
        var ry = Float(rowsClip.minY)
        for region in liveRegions.prefix(16) {
            if ry + 24 > Float(rowsClip.maxY) { break }
            let rowR = CGRect(x: rowsClip.minX, y: CGFloat(ry), width: rowsClip.width, height: 22)
            if is1984Text {
                ctx.addRect(CGRect(x: rowR.minX, y: rowR.maxY - 1, width: rowR.width, height: 0.9), radiusPt: 0, fill: SIMD4<Float>(0, 0, 0, 1), clipPt: rowsClip, bypassStyleTransform: true)
            } else {
                ctx.addRect(rowR, radiusPt: 5, fill: ctx.palette.surfaceSubtle, clipPt: rowsClip)
            }
            let exportedRole = ZeroKitAXElement.exportedRoleName(for: region.role)
            let yosDarkAxRole = !ctx.palette.isLight && ctx.eraProgress < AppleUIEra.identityThreshold && ctx.eraTimeline == .macOS
            let roleCol = is1984Text ? SIMD4<Float>(0, 0, 0, 1) : (yosDarkAxRole ? SIMD4<Float>(0.36, 0.72, 1.0, 1.0) : ctx.palette.accent)
            ctx.drawText(exportedRole, xPt: Float(rowR.minX + 8), yPt: ry + 4, role: .monoMedium, sizePt: 9.5, color: roleCol, maxWidthPt: 96, clipPt: rowsClip)
            ctx.drawText(region.label, xPt: Float(rowR.minX + 108), yPt: ry + 4, role: .regular, sizePt: 10.5, color: is1984Text ? SIMD4<Float>(0, 0, 0, 1) : ctx.palette.textPrimary, maxWidthPt: rowR.width - 114, clipPt: rowsClip)
            ry += 25
        }
    }

    // MARK: - Unified Agent Verification Tab (Click X-Ray | Headless & 0 Hz)

    private func buildAgentTab(ctx: RenderContext, rect: CGRect, hoveredID: String?, focusedID: String?) {
        let pad: CGFloat = 18
        let bar = CGRect(x: rect.minX + pad, y: rect.minY + 4, width: rect.width - pad * 2, height: 38)
        let stage = CGRect(x: rect.minX + pad, y: bar.maxY + 10, width: rect.width - pad * 2, height: max(200, rect.maxY - bar.maxY - 18))

        let pills: [(id: String, mode: AgentSubMode, width: CGFloat)] = [
            ("agent_sub_xray", .clickXRay, 106),
            ("agent_sub_headless", .headless, 128)
        ]
        var cx = bar.minX
        for p in pills {
            let isSel = (agentSubMode == p.mode)
            ctx.eraButton(
                id: p.id,
                rect: CGRect(x: cx, y: bar.minY + 4, width: p.width, height: 30),
                label: p.mode.rawValue,
                style: isSel ? .primary : .glass,
                isSelected: isSel,
                isHovered: hoveredID == p.id,
                role: .tab,
                fontSizePt: 11.5,
                radiusPt: 15,
                layer: .glassChrome,
                zOrder: 60
            )
            cx += p.width + 6
        }

        switch agentSubMode {
        case .clickXRay:
            lab10Living.buildEmbeddedXRay(ctx: ctx, bar: bar, stage: stage, hoveredID: hoveredID)
        case .headless:
            let subRect = CGRect(x: rect.minX, y: bar.maxY + 2, width: rect.width, height: max(200, rect.maxY - bar.maxY - 2))
            buildIdleAndAgentLab(ctx: ctx, rect: subRect, hoveredID: hoveredID, focusedID: focusedID)
        }
    }

    // MARK: - Lab 5: 0 Hz Idle Energy & Agent Headless Verification Loop

    private func buildIdleAndAgentLab(ctx: RenderContext, rect: CGRect, hoveredID: String?, focusedID: String?) {
        let root = LayoutBox(
            id: "lab5_root",
            axis: .horizontal,
            gap: 18,
            padding: LayoutInsets(top: 12, right: 20, bottom: 56, left: 20),
            children: [
                LayoutBox(id: "lab5_power_col", axis: .vertical, gap: 12, width: 380, minWidth: 300, flexGrow: 0.7),
                LayoutBox(id: "lab5_agent_col", axis: .vertical, gap: 12, flexGrow: 1.3)
            ]
        )
        let resolved = FlexLayout.compute(root, in: rect)
        let left = resolved.rect("lab5_power_col") ?? rect
        let right = resolved.rect("lab5_agent_col") ?? rect
        ctx.recordNamedRect("lab5_power_col", rectPt: left)
        ctx.recordNamedRect("lab5_agent_col", rectPt: right)

        // Left: 0 Hz Idle Energy Card + Live Frame-Interval Sparkline
        ctx.addSoftShadow(left, radiusPt: 18, sigmaPt: 16, offsetYPt: 8, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.08 : 0.28))
        ctx.addRect(left, radiusPt: 18, fill: ctx.palette.surface, border: ctx.palette.borderStrong, borderWidthPt: 0.75)

        let fps = canvasView?.liveFPS ?? 0
        let hasLiveWindow = hostWindow != nil
        let paused = hasLiveWindow ? (canvasView?.isDisplayLinkPaused ?? true) : true
        let suspCount = canvasView?.idleSuspensionCount ?? 0
        let mem = ProcessTelemetry.memoryUsageMB()
        let m = canvasView?.compositor.lastMetrics ?? PerfMetrics()

        ctx.drawSymbol("bolt.batteryblock.fill", centerXPt: Float(left.minX + 24), centerYPt: Float(left.minY + 26), pointSize: 16, role: .semibold, color: ctx.palette.good)
        ctx.drawText("0 Hz DisplayLink Suspension", xPt: Float(left.minX + 42), yPt: Float(left.minY + 17), role: .semibold, sizePt: 15, color: ctx.palette.textPrimary)
        ctx.drawText("Stop moving the mouse for 1.2s. CADisplayLink pauses completely -> 0 ZeroKit draws/sec until the next input event.", xPt: Float(left.minX + 18), yPt: Float(left.minY + 42), role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary, maxWidthPt: left.width - 36)

        // Big live Hz readout (honest in both live window & headless mode!)
        let hzText = !hasLiveWindow ? "Headless Offscreen" : (paused ? "0 Hz (Idle)" : String(format: "%.0f Hz (Active)", fps))
        let hzCol = paused ? ctx.palette.good : ctx.palette.accent
        ctx.drawText(hzText, xPt: Float(left.minX + 18), yPt: Float(left.minY + 80), role: .bold, sizePt: 24, color: hzCol)

        // Metric tiles
        let suspLabel = !hasLiveWindow ? "Ready (auto-pauses at 1.2s)" : "\(suspCount) verified 0 Hz rests"
        let stats: [(String, String)] = [
            ("GPU Exec Time", m.gpuTimingValid ? String(format: "%.2f ms  (budget 8.33 ms)", m.gpuExecMs) : "pending GPU sample"),
            ("CPU Submit Time", String(format: "%.2f ms", m.cpuEncodeMs)),
            ("Idle Suspensions", suspLabel),
            ("Process RSS / Footprint", String(format: "%.1f MB / %.1f MB", mem.rssMB, mem.footprintMB)),
            ("Atlas Glyphs / Resets", "\(m.cachedGlyphs) glyphs · \(m.atlasResets) resets"),
            ("Blur Bucket Rebuilds", "\(m.offscreenTargetAllocations) (256px buckets)"),
            ("Synchronous Live Resizes", "\(canvasView?.synchronousResizeFrames ?? 0) atomic presents")
        ]
        var sy = Float(left.minY + 128)
        for (k, v) in stats {
            let rowR = CGRect(x: left.minX + 16, y: CGFloat(sy), width: left.width - 32, height: 28)
            ctx.addRect(rowR, radiusPt: 7, fill: ctx.palette.surfaceSubtle)
            ctx.drawText(k, xPt: Float(rowR.minX + 10), yPt: sy + 6, role: .medium, sizePt: 11.5, color: ctx.palette.textSecondary)
            ctx.drawText(v, xPt: Float(rowR.minX + 165), yPt: sy + 6, role: .monoMedium, sizePt: 11.5, color: ctx.palette.textPrimary, maxWidthPt: rowR.width - 175)
            sy += 34
        }

        // Frame interval sparkline
        let sparkRect = CGRect(x: left.minX + 16, y: CGFloat(sy + 8), width: left.width - 32, height: max(60, left.maxY - CGFloat(sy + 24)))
        ctx.sparkline(rect: sparkRect, samplesMs: canvasView?.frameIntervalHistoryMs ?? [], budgetMs: 8.33, maxScaleMs: 24.0, accent: ctx.palette.accent)
        ctx.drawText("Frame Interval History (green line = 8.33ms / 120Hz)", xPt: Float(sparkRect.minX + 10), yPt: Float(sparkRect.minY + 6), role: .medium, sizePt: 10.5, color: ctx.palette.textMuted)

        // Right: Agent Headless Introspection Card
        ctx.addSoftShadow(right, radiusPt: 18, sigmaPt: 16, offsetYPt: 8, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.08 : 0.28))
        ctx.addRect(right, radiusPt: 18, fill: ctx.palette.surface, border: ctx.palette.borderStrong, borderWidthPt: 0.75)

        ctx.drawSymbol("cpu", centerXPt: Float(right.minX + 24), centerYPt: Float(right.minY + 26), pointSize: 16, role: .semibold, color: ctx.palette.accent)
        ctx.drawText("Agent-Native Headless Verification Loop", xPt: Float(right.minX + 42), yPt: Float(right.minY + 17), role: .semibold, sizePt: 15, color: ctx.palette.textPrimary, maxWidthPt: right.width - 235)
        let descLines = ctx.atlas.wrapLines(
            text: "Coding agents verify UI in ~10ms without WindowServer: encodeOffscreen() emits a 2x Retina PNG + deterministic hit-region & AX JSON tree.",
            role: .regular,
            sizePt: 11.5,
            maxWidthPt: max(120, right.width - 216),
            maxLines: 2
        )
        for (di, dline) in descLines.enumerated() {
            ctx.drawText(dline.text, xPt: Float(right.minX + 18), yPt: Float(right.minY + 42) + Float(di) * 16.0, role: .regular, sizePt: 11.5, color: ctx.palette.textSecondary)
        }

        let snapBtn = CGRect(x: right.maxX - 186, y: right.minY + 18, width: 170, height: 34)
        ctx.eraButton(id: "btn_agent_snapshot", rect: snapBtn, label: "Run Agent Snapshot", symbol: "camera.metering.matrix", style: .accent, isHovered: hoveredID == "btn_agent_snapshot", fontSizePt: 12, radiusPt: 17, zOrder: 30)

        if agentSnapshotCount > 0 {
            ctx.badge(text: "Snapshot #\(agentSnapshotCount)", xPt: Float(right.minX + 18), yPt: Float(right.minY + 80), color: ctx.palette.good, fontSizePt: 11)
            ctx.badge(text: String(format: "Total %.1f ms · GPU %.2f ms", lastAgentSnapshotMs, lastAgentSnapshotGpuMs), xPt: Float(right.minX + 124), yPt: Float(right.minY + 80), color: ctx.palette.accent, fontSizePt: 11)
            ctx.badge(text: lastAgentSnapshotSize, xPt: Float(right.minX + 332), yPt: Float(right.minY + 80), color: ctx.palette.textSecondary, fontSizePt: 11)
        }

        let jsonBox = CGRect(x: right.minX + 16, y: right.minY + 110, width: right.width - 32, height: max(80, right.maxY - right.minY - 126))
        ctx.addRect(jsonBox, radiusPt: 12, fill: SIMD4<Float>(0.02, 0.025, 0.036, ctx.palette.isLight ? 0.06 : 0.70), border: ctx.palette.border, borderWidthPt: 0.75)

        let jsonClip = jsonBox.insetBy(dx: 12, dy: 10)
        let jsonLines: [String]
        if lastAgentSnapshotJSON.isEmpty {
            let intro = ctx.atlas.wrapLines(
                text: "Click \"Run Agent Snapshot\" above (or run ZeroKitShowcase --agent-inspect / Scripts/zerokit-mcp.py) to execute a headless 2x Retina Metal pass and dump the deterministic layout, HitRegion, and NSAccessibility JSON emitted by RenderScene.dumpSceneJSON().",
                role: .mono,
                sizePt: 11.0,
                maxWidthPt: max(120, jsonClip.width - 14),
                maxLines: 6
            ).map(\.text)
            jsonLines = intro
        } else {
            jsonLines = lastAgentSnapshotJSON.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        }
        let lh: Float = 16.5
        agentJsonScroll.updateExtents(content: Float(jsonLines.count) * lh + 24, viewport: Float(jsonBox.height - 16))
        for (i, line) in jsonLines.enumerated() {
            let y = Float(jsonClip.minY) + Float(i) * lh - agentJsonScroll.offset
            if y + lh < Float(jsonClip.minY) || y > Float(jsonClip.maxY) { continue }
            ctx.drawText(line, xPt: Float(jsonClip.minX), yPt: y, role: .mono, sizePt: 11, color: ctx.palette.textPrimary, maxWidthPt: jsonClip.width - 10, clipPt: jsonClip)
        }
        ctx.scrollbar(
            id: "sb_lab5_json",
            trackRect: CGRect(x: jsonBox.maxX - 11, y: jsonBox.minY + 6, width: 7, height: max(24, jsonBox.height - 12)),
            contentExtent: Float(jsonLines.count) * lh + 24,
            viewportExtent: Float(jsonBox.height - 16),
            scrollOffset: agentJsonScroll.offset,
            isHovered: hoveredID == "sb_lab5_json",
            isDragging: activeScrollbarDrag?.id == "sb_lab5_json",
            layer: .overlay
        )
    }

    // MARK: - Sleek Compact 28pt Bottom-Right Telemetry Pill + Clickable Performance Popover (100% Truthful!)

    private func buildTelemetryPill(ctx: RenderContext, winBounds: CGRect) {
        let m = canvasView?.compositor.lastMetrics ?? PerfMetrics()
        let isHeadless = (hostWindow == nil)
        let paused = !isHeadless && (canvasView?.isDisplayLinkPaused ?? false)
        let fps: Double = isHeadless ? 0.0 : (canvasView?.liveFPS ?? 0)

        if m.gpuTimingValid && m.gpuExecMs > 0 {
            if isResizeTortureRunning && !isResizeTortureSwiftUIOnly {
                resizeTortureGpuSumMs += m.gpuExecMs
                resizeTortureGpuSamples += 1
            }
            if isListsScrollTestRunning {
                listsScrollTestGpuSumMs += m.gpuExecMs
                listsScrollTestGpuSamples += 1
            }
            if isGridScrollTestRunning {
                gridScrollTestGpuSumMs += m.gpuExecMs
                gridScrollTestGpuSamples += 1
            }
        }

        let nowWall = CACurrentMediaTime()
        if (nowWall - lastMemSampleTime) >= 0.5 || cachedMemUsage.rssMB <= 0 {
            cachedMemUsage = ProcessTelemetry.memoryUsageMB()
            lastMemSampleTime = nowWall
        }
        let mem = cachedMemUsage
        let totalNSViews = ProcessTelemetry.totalWindowNSViewCount(for: canvasView?.window)
        let swiftUINSViews = max(0, totalNSViews - 1)

        let barH: CGFloat = 40
        let barRect = CGRect(x: winBounds.minX, y: winBounds.maxY - barH, width: winBounds.width, height: barH)
        let footSW = (!ctx.lockModernChrome && ctx.eraProgress < AppleUIEra.identityThreshold)
            ? AppleUIEra.semanticWeights(for: ctx.eraProgress, timeline: .macOS)
            : (w84: Float(0), w97: Float(0), w01: Float(0), w07: Float(0), w12: Float(0), w14: Float(0), w26: Float(1))
        let isSnowFooter = footSW.w07 > 0.45 && footSW.w07 > footSW.w14
        let isYosFooter = footSW.w14 > 0.45 && footSW.w14 >= footSW.w07
        let barFill = ctx.palette.isLight
            ? SIMD4<Float>(0.953, 0.953, 0.961, 0.98)
            : SIMD4<Float>(0.137, 0.137, 0.145, 0.98)
        if !windowShatter.isActive {
            if isSnowFooter {
                // Authentic Mac OS X 10.6 Snow Leopard satin-silver bottom window bar (#DCDCDC -> #B8B8B8, #66666A top rule + 1px white catch-light!)
                ctx.addRect(barRect, radiusPt: 0, fill: SIMD4<Float>(0.863, 0.863, 0.868, 1), fillBottom: SIMD4<Float>(0.722, 0.722, 0.729, 1), layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: barRect.minX, y: barRect.minY, width: barRect.width, height: 1.0), fill: SIMD4<Float>(0.400, 0.400, 0.416, 1), layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: barRect.minX, y: barRect.minY + 1.0, width: barRect.width, height: 1.0), fill: SIMD4<Float>(1, 1, 1, 0.62), layer: .glassChrome, bypassStyleTransform: true)
            } else if isYosFooter {
                // Authentic OS X 10.10 Yosemite bottom window bar (Light #ECECEE -> #E2E2E6 / VibrantDark #2B2C31 -> #24252A!)
                let yFootTop = ctx.palette.isLight ? SIMD4<Float>(0.925, 0.925, 0.933, 1) : SIMD4<Float>(0.173, 0.176, 0.196, 1)
                let yFootBot = ctx.palette.isLight ? SIMD4<Float>(0.886, 0.886, 0.902, 1) : SIMD4<Float>(0.145, 0.149, 0.169, 1)
                let yFootRule = ctx.palette.isLight ? SIMD4<Float>(0.769, 0.769, 0.784, 1) : SIMD4<Float>(1, 1, 1, 0.12)
                ctx.addRect(barRect, radiusPt: 0, fill: yFootTop, fillBottom: yFootBot, layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: barRect.minX, y: barRect.minY, width: barRect.width, height: 1.0), fill: yFootRule, layer: .glassChrome, bypassStyleTransform: true)
            } else {
                ctx.addRect(barRect, radiusPt: 0, fill: barFill, layer: .glassChrome)
                ctx.addRect(CGRect(x: barRect.minX, y: barRect.minY, width: barRect.width, height: 0.5), fill: ctx.palette.border, layer: .glassChrome)
            }
        }

        let fontSize: CGFloat = 13.0
        let badgeFont: CGFloat = 12.0
        let textY = Float(barRect.midY) - Float(fontSize * 0.60)
        let isSplitSideBySide = (hostWindow != nil) && (
            (activeTab == .resizeDuel && showSwiftUIDuel)
            || (activeTab == .virtualFeedPinch && showSwiftUIFeedTwin)
            || (activeTab == .collectionGrid && lab6Grid.viewMode == .gallery && showSwiftUIGridTwin)
            || isControlsActive
        )

        let isZeroKitResizeRunning = isResizeTortureRunning && !isResizeTortureSwiftUIOnly
        let stateLabel: String
        let stateCol: SIMD4<Float>
        if isZeroKitResizeRunning && (isListsScrollTestRunning || isGridScrollTestRunning) {
            let elapsed = min(resizeTortureDuration, max(0, nowWall - resizeTortureStart))
            stateLabel = String(format: "Resize + Scroll %.1f/%.1fs · %.0f FPS", elapsed, resizeTortureDuration, fps)
            stateCol = ctx.palette.accent
        } else if isZeroKitResizeRunning {
            let elapsed = min(resizeTortureDuration, max(0, nowWall - resizeTortureStart))
            stateLabel = String(format: "Resizing %.1f/%.1fs · %.0f FPS", elapsed, resizeTortureDuration, fps)
            stateCol = ctx.palette.accent
        } else if isListsScrollTestRunning {
            let elapsed = min(scrollTestDuration, max(0, nowWall - listsScrollTestStart))
            stateLabel = String(format: "Scrolling %.1f/%.1fs · %.0f FPS", elapsed, scrollTestDuration, fps)
            stateCol = ctx.palette.accent
        } else if isGridScrollTestRunning {
            let elapsed = min(scrollTestDuration, max(0, nowWall - gridScrollTestStart))
            stateLabel = String(format: "Scrolling %.1f/%.1fs · %.0f FPS", elapsed, scrollTestDuration, fps)
            stateCol = ctx.palette.accent
        } else if isHeadless {
            stateLabel = showHeadlessWindowChrome ? "Direct Metal" : "Offscreen"
            stateCol = showHeadlessWindowChrome ? ctx.palette.good : ctx.palette.textSecondary
        } else if paused {
            stateLabel = "Idle · 0 Hz"
            stateCol = ctx.palette.good
        } else if fps < 5.0 {
            stateLabel = "On-Demand"
            stateCol = ctx.palette.good
        } else {
            stateLabel = String(format: "%.0f FPS", fps)
            stateCol = ctx.palette.accent
        }

        let timingLabel: String
        if m.gpuTimingValid && m.gpuExecMs > 0 {
            timingLabel = String(format: "GPU %.1f ms", m.gpuExecMs)
        } else if m.cpuEncodeMs > 0 {
            timingLabel = String(format: "CPU %.1f ms", m.cpuEncodeMs)
        } else {
            timingLabel = "GPU —"
        }

        // Compute post-test average result badge for the active benchmark lab!
        let avgBadgeText: String? = {
            if !isZeroKitResizeRunning, lastResizeTab == activeTab, let avgFPS = lastResizeAvgFPS, let dur = lastResizeDurationSec {
                if let g = lastResizeAvgGpuMs { return String(format: "Resize Avg %.0f FPS · %.1f ms GPU (%.1fs)", avgFPS, g, dur) }
                return String(format: "Resize Avg %.0f FPS (%.1fs)", avgFPS, dur)
            }
            if activeTab == .virtualFeedPinch, !isListsScrollTestRunning, let avgFPS = lastListsAvgFPS {
                let blanks = lab3Markdown.blankFrameCount
                if let g = lastListsAvgGpuMs { return String(format: "Scroll Avg %.0f FPS · %.1f ms GPU · %d blanks", avgFPS, g, blanks) }
                return String(format: "Scroll Avg %.0f FPS · %d blanks", avgFPS, blanks)
            }
            if activeTab == .collectionGrid, lab6Grid.viewMode == .gallery, !isGridScrollTestRunning, let avgFPS = lastGridAvgFPS {
                if let g = lastGridAvgGpuMs { return String(format: "Scroll Avg %.0f FPS · %.1f ms GPU", avgFPS, g) }
                return String(format: "Scroll Avg %.0f FPS", avgFPS)
            }
            return nil
        }()

        let dotCol = isSnowFooter ? SIMD4<Float>(0.173, 0.620, 0.227, 1) : (isHeadless ? ctx.palette.accent : ((paused || fps < 5.0) ? ctx.palette.good : ctx.palette.accent))
        let is1984Footer = ctx.eraProgress < 0.5 && !ctx.lockModernChrome

        func drawStatChip(_ text: String, xPt: Float, color: SIMD4<Float>, clip: CGRect) -> Float {
            let tw = Float(ctx.atlas.measureWidth(text: text, role: .monoMedium, sizePt: badgeFont))
            let cw = tw + 22
            let ch: CGFloat = 22
            let r = CGRect(x: CGFloat(xPt), y: barRect.midY - ch * 0.5, width: CGFloat(cw), height: ch)
            if is1984Footer {
                ctx.addRect(r, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.0, clipPt: clip, layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: r.minX + 7, y: r.midY - 3, width: 6, height: 6), radiusPt: 0, fill: SIMD4<Float>(0, 0, 0, 1), clipPt: clip, layer: .glassChrome, bypassStyleTransform: true)
                ctx.drawText(text, xPt: xPt + 17, yPt: Float(r.midY) - Float(badgeFont * 0.60), role: .monoMedium, sizePt: badgeFont, color: SIMD4<Float>(0, 0, 0, 1), clipPt: clip, layer: .glassChrome)
            } else if isSnowFooter {
                // Authentic recessed 10.6 brushed-footer status badge with subtle top inner shadow + bottom white catch-light
                ctx.addRect(r.offsetBy(dx: 0, dy: 0.8), radiusPt: 3.5, fill: SIMD4<Float>(1, 1, 1, 0.45), clipPt: clip, layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(r, radiusPt: 3.5, fill: SIMD4<Float>(0.73, 0.73, 0.745, 0.62), fillBottom: SIMD4<Float>(0.80, 0.80, 0.815, 0.62), border: SIMD4<Float>(0.45, 0.45, 0.47, 0.78), borderWidthPt: 0.75, clipPt: clip, layer: .glassChrome, bypassStyleTransform: true)
                ctx.addRect(CGRect(x: r.minX + 7, y: r.midY - 3, width: 6, height: 6), radiusPt: 3, fill: SIMD4<Float>(0.173, 0.620, 0.227, 1), border: SIMD4<Float>(0.08, 0.36, 0.12, 0.7), borderWidthPt: 0.6, clipPt: clip, layer: .glassChrome, bypassStyleTransform: true)
                let ty = Float(r.midY) - Float(badgeFont * 0.60)
                ctx.drawText(text, xPt: xPt + 17, yPt: ty + 0.9, role: .monoMedium, sizePt: badgeFont, color: SIMD4<Float>(1, 1, 1, 0.65), clipPt: clip, layer: .glassChrome)
                ctx.drawText(text, xPt: xPt + 17, yPt: ty, role: .monoMedium, sizePt: badgeFont, color: SIMD4<Float>(0.133, 0.133, 0.141, 0.96), clipPt: clip, layer: .glassChrome)
            } else {
                ctx.addRect(
                    r,
                    radiusPt: 6,
                    fill: ctx.palette.surfaceSubtle,
                    border: ctx.palette.border,
                    borderWidthPt: 0.5,
                    clipPt: clip,
                    layer: .glassChrome
                )
                ctx.addRect(CGRect(x: r.minX + 7, y: r.midY - 3, width: 6, height: 6), radiusPt: 3, fill: color, clipPt: clip, layer: .glassChrome)
                ctx.drawText(text, xPt: xPt + 17, yPt: Float(r.midY) - Float(badgeFont * 0.60), role: .monoMedium, sizePt: badgeFont, color: ctx.palette.textSecondary, clipPt: clip, layer: .glassChrome)
            }
            return cw
        }

        let detailsW: CGFloat = 84
        let inspectorW: CGFloat = 94
        let detailsH: CGFloat = isSnowFooter ? 22 : 24
        let detailsRect = CGRect(x: barRect.maxX - detailsW - 14, y: barRect.midY - detailsH * 0.5, width: detailsW, height: detailsH)
        let inspectorBtnRect = CGRect(x: detailsRect.minX - inspectorW - 8, y: barRect.midY - detailsH * 0.5, width: inspectorW, height: detailsH)
        let zkText = totalNSViews == 1 ? "ZeroKit: 1 NSView" : "Window: \(totalNSViews) NSViews"
        let metricsStr = "·   \(timingLabel)   ·   \(m.drawCalls) Draws   ·   \(String(format: "%.0f MB RSS", mem.rssMB))"
        let pillMinX = barRect.minX + 6
        let measuredTelemetryW: CGFloat = {
            var w: CGFloat = 10 // left inset from pillMinX (barRect.minX + 6 -> barRect.minX + 16)
            if !is1984Footer { w += 14 }
            w += ctx.atlas.measureWidth(text: zkText, role: .monoMedium, sizePt: badgeFont) + 22 + 14
            w += ctx.atlas.measureWidth(text: stateLabel, role: .monoMedium, sizePt: fontSize) + 14
            w += ctx.atlas.measureWidth(text: metricsStr, role: .monoMedium, sizePt: fontSize)
            if let avg = avgBadgeText {
                w += 14 + ctx.atlas.measureWidth(text: avg, role: .monoMedium, sizePt: badgeFont) + 22
            }
            return ceil(w + 14) // symmetric right padding inside floating pill
        }()
        let maxPillW = max(220, inspectorBtnRect.minX - pillMinX - 14)
        let telemetryPillRect = CGRect(x: pillMinX, y: barRect.minY + 4, width: min(maxPillW, max(220, measuredTelemetryW)), height: 32)
        if !windowShatter.isActive {
            lastFooterBodyRects = [
                "telemetry_pill": telemetryPillRect,
                "inspector_pill": inspectorBtnRect,
                "details_pill": detailsRect
            ]
        }
        windowShatter.wrap(ctx: ctx, id: "inspector_pill", homeRectPt: inspectorBtnRect) {
            ctx.eraButton(
                id: "btn_inspector_pill",
                rect: inspectorBtnRect,
                label: "Inspector",
                symbol: "viewfinder",
                style: self.inspectorOverlay.isEnabled ? .accent : .subtle,
                isSelected: self.inspectorOverlay.isEnabled,
                fontSizePt: 11.5,
                radiusPt: 6,
                layer: .glassChrome,
                zOrder: 110
            )
        }
        windowShatter.wrap(ctx: ctx, id: "details_pill", homeRectPt: detailsRect) {
            ctx.eraButton(
                id: "btn_telemetry_pill",
                rect: detailsRect,
                label: "Details",
                symbol: "gauge.with.dots.needle.67percent",
                style: self.showTelemetryPopover ? .accent : .subtle,
                isSelected: self.showTelemetryPopover,
                fontSizePt: 11.5,
                radiusPt: 6,
                layer: .glassChrome,
                zOrder: 110
            )
        }

        if isSplitSideBySide {
            let splitOffset: CGFloat = (activeTab == .blueprints && lab15Blueprints.active == .controls)
                ? BlueprintsGalleryLab.controlsSwiftUISplitCenterOffsetPt
                : 0
            let splitX = floor(winBounds.minX + winBounds.width * 0.5 + splitOffset)
            let leftClip = CGRect(x: winBounds.minX, y: barRect.minY, width: splitX - winBounds.minX - 8, height: barH)
            let rightClip = CGRect(x: splitX + 1, y: barRect.minY, width: max(60, inspectorBtnRect.minX - splitX - 10), height: barH)

            ctx.addRect(CGRect(x: splitX, y: barRect.minY + 6, width: 1.0, height: barH - 12), fill: ctx.palette.borderStrong, layer: .glassChrome)

            // LEFT HALF: ZeroKit Metal live stats + post-test average results
            var lx = Float(winBounds.minX + 16)
            if !is1984Footer {
                ctx.addRect(CGRect(x: CGFloat(lx), y: barRect.midY - 4, width: 8, height: 8), radiusPt: 4, fill: dotCol, clipPt: leftClip, layer: .glassChrome)
                lx += 14
            }

            let zkBadgeW = drawStatChip("ZeroKit: 1 NSView", xPt: lx, color: ctx.palette.good, clip: leftClip)
            lx += zkBadgeW + 10

            ctx.drawText(stateLabel, xPt: lx, yPt: textY, role: .monoMedium, sizePt: fontSize, color: stateCol, clipPt: leftClip, layer: .glassChrome)
            lx += Float(ctx.atlas.measureWidth(text: stateLabel, role: .monoMedium, sizePt: fontSize)) + 10

            if let avg = avgBadgeText {
                _ = drawStatChip(avg, xPt: lx, color: ctx.palette.accent, clip: leftClip)
            } else {
                ctx.drawText("·  \(timingLabel)", xPt: lx, yPt: textY, role: .monoMedium, sizePt: fontSize, color: ctx.palette.textPrimary, clipPt: leftClip, layer: .glassChrome)
            }

            // RIGHT HALF: SwiftUI AppKit NSView count + twin status
            var rx = Float(splitX + 14)
            let swLabel = swiftUINSViews > 0 ? "SwiftUI: \(swiftUINSViews) NSViews" : "SwiftUI Host"
            let swBadgeW = drawStatChip(swLabel, xPt: rx, color: swiftUINSViews > 10 ? ctx.palette.warn : ctx.palette.textSecondary, clip: rightClip)
            rx += swBadgeW + 12

            let rightNote: String
            switch activeTab {
            case .resizeDuel:
                rightNote = isResizeTortureRunning ? "Resizing SwiftUI LazyVGrid…" : "SwiftUI ScrollView + LazyVGrid"
            case .virtualFeedPinch:
                rightNote = isListsScrollTestRunning ? "Scrolling SwiftUI LazyVStack…" : "SwiftUI LazyVStack"
            case .collectionGrid:
                if swiftUIModel.swiftUIGridPausedForZeroKitTest {
                    rightNote = "Paused during ZeroKit test"
                } else if isSwiftUIGridScrollTestRunning {
                    let elapsed = min(scrollTestDuration, max(0, nowWall - swiftUIGridTestStart))
                    let modeLabel = (gridTestResizeEnabled && gridTestScrollEnabled)
                        ? "Resize + Scroll"
                        : (gridTestResizeEnabled ? "Resizing" : "Scrolling")
                    rightNote = String(format: "%@ SwiftUI %.1f/%.1fs…", modeLabel, elapsed, scrollTestDuration)
                } else if let swFPS = swiftUIModel.lastSwiftUIGridAvgFPS {
                    rightNote = String(format: "SwiftUI Avg %.0f FPS · ScrollView + LazyVStack", swFPS)
                } else {
                    rightNote = "SwiftUI ScrollView + LazyVStack"
                }
            case .macOSControls:
                rightNote = "Native SwiftUI + AppKit Controls"
            case .blueprints where lab15Blueprints.active == .controls:
                rightNote = "Native SwiftUI + AppKit Controls"
            default:
                rightNote = "NSHostingView (AppKit)"
            }
            ctx.drawText(rightNote, xPt: rx, yPt: textY, role: .regular, sizePt: 12.5, color: ctx.palette.textSecondary, maxWidthPt: max(40, rightClip.maxX - CGFloat(rx)), clipPt: rightClip, layer: .glassChrome)
        } else {
            let fullClip: CGRect? = windowShatter.isActive ? nil : CGRect(x: barRect.minX, y: barRect.minY, width: max(80, inspectorBtnRect.minX - barRect.minX - 10), height: barH)
            windowShatter.wrap(ctx: ctx, id: "telemetry_pill", homeRectPt: telemetryPillRect) {
                if self.windowShatter.isActive {
                    ctx.addSoftShadow(telemetryPillRect, radiusPt: 16, sigmaPt: 12, offsetYPt: 5, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.14 : 0.38), layer: .glassChrome)
                    ctx.addLiquidGlass(telemetryPillRect, radiusPt: 16, layer: .glassChrome)
                }
                var x = Float(barRect.minX + 16)
                if !is1984Footer && !isSnowFooter {
                    ctx.addRect(CGRect(x: CGFloat(x), y: barRect.midY - 4, width: 8, height: 8), radiusPt: 4, fill: dotCol, clipPt: fullClip, layer: .glassChrome)
                    x += 14
                }

                let zkW = drawStatChip(zkText, xPt: x, color: totalNSViews == 1 ? ctx.palette.good : ctx.palette.warn, clip: fullClip ?? telemetryPillRect)
                x += zkW + 14

                if isSnowFooter {
                    let snowInk = SIMD4<Float>(0.133, 0.133, 0.141, 0.96)
                    let snowEmboss = SIMD4<Float>(1, 1, 1, 0.65)
                    ctx.drawText(stateLabel, xPt: x, yPt: textY + 0.9, role: .monoMedium, sizePt: fontSize, color: snowEmboss, clipPt: fullClip, layer: .glassChrome)
                    ctx.drawText(stateLabel, xPt: x, yPt: textY, role: .monoMedium, sizePt: fontSize, color: snowInk, clipPt: fullClip, layer: .glassChrome)
                    x += Float(ctx.atlas.measureWidth(text: stateLabel, role: .monoMedium, sizePt: fontSize)) + 14

                    ctx.drawText(metricsStr, xPt: x, yPt: textY + 0.9, role: .monoMedium, sizePt: fontSize, color: snowEmboss, clipPt: fullClip, layer: .glassChrome)
                    ctx.drawText(metricsStr, xPt: x, yPt: textY, role: .monoMedium, sizePt: fontSize, color: snowInk, clipPt: fullClip, layer: .glassChrome)
                    x += Float(ctx.atlas.measureWidth(text: metricsStr, role: .monoMedium, sizePt: fontSize)) + 14
                } else {
                    ctx.drawText(stateLabel, xPt: x, yPt: textY, role: .monoMedium, sizePt: fontSize, color: stateCol, clipPt: fullClip, layer: .glassChrome)
                    x += Float(ctx.atlas.measureWidth(text: stateLabel, role: .monoMedium, sizePt: fontSize)) + 14

                    ctx.drawText(metricsStr, xPt: x, yPt: textY, role: .monoMedium, sizePt: fontSize, color: ctx.palette.textPrimary, clipPt: fullClip, layer: .glassChrome)
                    x += Float(ctx.atlas.measureWidth(text: metricsStr, role: .monoMedium, sizePt: fontSize)) + 14
                }

                if let avg = avgBadgeText {
                    _ = drawStatChip(avg, xPt: x, color: ctx.palette.accent, clip: fullClip ?? telemetryPillRect)
                }
            }
        }

        if showTelemetryPopover {
            let popW: CGFloat = 316
            let popH: CGFloat = 216
            let popX = max(14, min(winBounds.maxX - popW - 16, detailsRect.maxX - popW))
            let popR = CGRect(x: popX, y: barRect.minY - popH - 10, width: popW, height: popH)
            lastTelemetryPopoverRect = popR
            let popTint = ctx.palette.isLight
                ? SIMD4<Float>(0.98, 0.98, 0.985, 0.88)
                : SIMD4<Float>(0.145, 0.145, 0.153, 0.88)
            ctx.addSoftShadow(popR, radiusPt: 16, sigmaPt: 22, offsetYPt: 10, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.18 : 0.48), layer: .overlay)
            ctx.addLiquidGlass(popR, radiusPt: 16, tint: popTint, layer: .overlay)

            ctx.drawText("Performance & Power", xPt: Float(popR.minX + 14), yPt: Float(popR.minY + 12), role: .semibold, sizePt: 12.5, color: ctx.palette.textPrimary, layer: .overlay)
            let stateBadge = isHeadless ? "OFFSCREEN" : (paused ? "0 Hz IDLE" : (fps < 5.0 ? "ON-DEMAND" : String(format: "%.0f FPS", fps)))
            let sbW = Float(ctx.atlas.measureWidth(text: stateBadge, role: .semibold, sizePt: 9.5)) + 12
            ctx.badge(text: stateBadge, xPt: Float(popR.maxX) - sbW - 12, yPt: Float(popR.minY + 10), color: dotCol, fontSizePt: 9.5, layer: .overlay)

            let gpuStr = m.gpuTimingValid ? String(format: "%.2f ms", m.gpuExecMs) : "—"
            let rows: [(String, String)] = [
                ("GPU / CPU", "\(gpuStr)  /  \(String(format: "%.2f ms", m.cpuEncodeMs))"),
                ("Draw Calls", "\(m.drawCalls) passes"),
                ("Memory (RSS)", String(format: "%.0f MB", mem.rssMB)),
                ("Glyph Atlas", "\(m.cachedGlyphs) glyphs · \(m.atlasResets) resets")
            ]
            var py = Float(popR.minY + 38)
            for (k, v) in rows {
                ctx.drawText(k, xPt: Float(popR.minX + 14), yPt: py, role: .regular, sizePt: 11, color: ctx.palette.textSecondary, layer: .overlay)
                let vw = Float(ctx.atlas.measureWidth(text: v, role: .monoMedium, sizePt: 11))
                ctx.drawText(v, xPt: Float(popR.maxX) - vw - 14, yPt: py, role: .monoMedium, sizePt: 11, color: ctx.palette.textPrimary, layer: .overlay)
                py += 20
            }

            let sparkR = CGRect(x: popR.minX + 14, y: popR.maxY - 82, width: popR.width - 28, height: 68)
            ctx.sparkline(rect: sparkR, samplesMs: canvasView?.frameIntervalHistoryMs ?? [], budgetMs: 8.33, maxScaleMs: 24.0, accent: ctx.palette.accent, layer: .overlay)
            ctx.drawText("Frame Interval (8.33 ms = 120 Hz)", xPt: Float(sparkR.minX + 8), yPt: Float(sparkR.minY + 5), role: .medium, sizePt: 9.5, color: ctx.palette.textMuted, layer: .overlay)
        } else {
            lastTelemetryPopoverRect = nil
        }
    }

    // MARK: - Pure-Metal ⌘K Command Palette

    private struct PaletteCommand {
        let id: String
        let title: String
        let symbol: String
        let shortcut: String
    }

    private func filteredPaletteCommands() -> [PaletteCommand] {
        let items: [PaletteCommand] = [
            PaletteCommand(id: "cmd_tab_5", title: "Grid — Masonry Gallery, Resize Duel & 1M Sheet", symbol: "square.grid.3x2", shortcut: "⌘1"),
            PaletteCommand(id: "cmd_tab_2", title: "Lists — 100k Feed, 100 MB Markdown & Resize Test", symbol: "list.bullet.rectangle", shortcut: "⌘2"),
            PaletteCommand(id: "cmd_tab_1", title: "Glass — Liquid Glass & Blind Test", symbol: "sparkles", shortcut: "⌘3"),
            PaletteCommand(id: "cmd_tab_6", title: "Motion — Liquid, Reflow, Swipe & Shatter", symbol: "drop.fill", shortcut: "⌘4"),
            PaletteCommand(id: "cmd_tab_12", title: "Canvas — Infinite Whiteboard & GPU Wave Backdrop", symbol: "scribble.variable", shortcut: "⌘5"),
            PaletteCommand(id: "cmd_tab_13", title: "UI Kit — Native Controls, Atoms & Blueprints Gallery", symbol: "square.stack.3d.up", shortcut: "⌘6"),
            PaletteCommand(id: "cmd_tab_3", title: "Text — Multilingual IME, RTL & VoiceOver", symbol: "character.cursor.ibeam", shortcut: "⌘7"),
            PaletteCommand(id: "cmd_tab_11", title: "Time Machine — Interactive 40-Year macOS Desktop", symbol: "clock.arrow.circlepath", shortcut: "⌘8"),
            PaletteCommand(id: "cmd_tab_4", title: "Agent — 0 Hz Idle, Click X-Ray & Headless Snapshot JSON", symbol: "bolt.batteryblock", shortcut: "⌘9"),
            PaletteCommand(id: "cmd_tab_10", title: "UI Kit · Native Controls — 1:1 macOS 27 Metal vs. SwiftUI", symbol: "switch.2", shortcut: ""),
            PaletteCommand(id: "cmd_inspector", title: "Toggle Metal DevTools Inspector (Hit Boxes & Ghost-Click Alerts)", symbol: "viewfinder", shortcut: "⌥⌘I"),
            PaletteCommand(id: "cmd_tab_9", title: "Agent — 3D Click X-Ray & Headless Verification", symbol: "square.3.layers.3d", shortcut: ""),
            PaletteCommand(id: "cmd_tab_8", title: "Interactive Code Diff", symbol: "rectangle.compress.vertical", shortcut: ""),
            PaletteCommand(id: "cmd_resize_test", title: "Run Live Window Resize Test", symbol: "arrow.up.left.and.arrow.down.right", shortcut: ""),
            PaletteCommand(id: "cmd_era", title: "40-Year Apple UI Era Time-Slider (1984 → 2026)", symbol: "clock.arrow.circlepath", shortcut: "⌘E"),
            PaletteCommand(id: "cmd_theme", title: "Toggle Appearance (Dark / Light)", symbol: "sun.max.fill", shortcut: "⌘L"),
            PaletteCommand(id: "cmd_hud", title: "Performance Details", symbol: "gauge.with.dots.needle.67percent", shortcut: "⌘I")
        ] + Theme.allPresets.map { preset in
            PaletteCommand(
                id: "cmd_zk_theme_\(preset.id)",
                title: "Theme: \(preset.displayName)",
                symbol: "paintbrush.fill",
                shortcut: activeTheme.id == preset.id ? "Active" : ""
            )
        }
        let q = commandEditor.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        let tokens = q.split(separator: " ").map(String.init)
        return items.filter { item in
            let hay = (item.title + " " + item.shortcut).lowercased()
            return tokens.allSatisfy { hay.contains($0) }
        }
    }

    private func buildCommandPalette(ctx: RenderContext, viewportPt: CGSize, hoveredID: String?) {
        let palLayer: RenderLayer = .shellOverlay
        // Soft backdrop scrim (dismisses palette on outside click)
        let fullRect = CGRect(origin: .zero, size: viewportPt)
        ctx.addRect(fullRect, fill: SIMD4<Float>(0.015, 0.018, 0.024, ctx.palette.isLight ? 0.20 : 0.48), layer: palLayer)
        ctx.registerHit(HitRegion(id: "cmd_palette_scrim", rectPt: fullRect, zOrder: 190, role: .button, label: "Dismiss Command Palette"))

        let shown = filteredPaletteCommands()
        if shown.isEmpty {
            commandPaletteSelectedIndex = 0
        } else {
            commandPaletteSelectedIndex = max(0, min(shown.count - 1, commandPaletteSelectedIndex))
        }

        let palW = min(560, max(340, viewportPt.width - 64))
        let searchBarH: CGFloat = 50
        let rowH: CGFloat = 34
        let footerH: CGFloat = 30
        let maxVisibleRows = max(3, min(shown.count, Int((viewportPt.height - 200) / rowH)))
        let listH: CGFloat = shown.isEmpty ? 52 : CGFloat(maxVisibleRows) * rowH + 12
        let palH = searchBarH + listH + footerH
        let palRect = CGRect(x: (viewportPt.width - palW) * 0.5, y: max(68, min(110, viewportPt.height * 0.12)), width: palW, height: palH)

        // Deep Gaussian drop shadow + frosted Liquid Glass (automatic largeCardFrost + darkMaxLum clamp)
        ctx.addSoftShadow(palRect, radiusPt: 20, sigmaPt: 34, offsetYPt: 18, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.20 : 0.52), occluderOpaque: true, layer: palLayer)
        let frostedTint = ctx.palette.isLight
            ? SIMD4<Float>(0.98, 0.98, 0.985, 0.84)
            : SIMD4<Float>(0.145, 0.145, 0.153, 0.86)
        ctx.addLiquidGlass(palRect, radiusPt: 20, tint: frostedTint, strength: 1.0, layer: palLayer)
        ctx.registerHit(HitRegion(id: "cmd_palette_card", rectPt: palRect, zOrder: 195, role: .group, label: "Command Palette"))

        // Borderless Spotlight-style search bar with leading magnifying glass
        ctx.drawSymbol("magnifyingglass", centerXPt: Float(palRect.minX + 24), centerYPt: Float(palRect.minY + searchBarH * 0.5), pointSize: 14, role: .medium, color: ctx.palette.textMuted, clipPt: palRect, layer: palLayer)
        let inputR = CGRect(x: palRect.minX + 36, y: palRect.minY + 8, width: palRect.width - 50, height: searchBarH - 16)
        let innerInput = inputR.insetBy(dx: 8, dy: 6)
        let lh = ctx.atlas.lineHeight(role: .regular, sizePt: 14.5, multiplier: 1.35)
        let cmdLayout = TextEditorLayout.compute(
            text: commandEditor.text,
            atlas: ctx.atlas,
            role: .regular,
            fontSizePt: 14.5,
            lineHeightPt: lh,
            maxWidthPt: Float(innerInput.width),
            multiline: false
        )
        commandEditor.ensureCaretVisible(
            viewportWidth: Float(innerInput.width),
            viewportHeight: Float(innerInput.height),
            layout: cmdLayout,
            atlas: ctx.atlas,
            multiline: false
        )
        if commandEditor.text.isEmpty {
            ctx.drawText("Jump to any lab or run command…", xPt: Float(innerInput.minX), yPt: Float(innerInput.minY), role: .regular, sizePt: 14.5, color: ctx.palette.textMuted, maxWidthPt: innerInput.width, clipPt: innerInput, layer: palLayer)
        } else {
            if !commandEditor.selectionUTF16.isEmpty, let line = cmdLayout.lines.first {
                let lo = max(line.utf16Range.lowerBound, commandEditor.selectionUTF16.lowerBound)
                let hi = min(line.utf16Range.upperBound, commandEditor.selectionUTF16.upperBound)
                if hi > lo {
                    let x0 = Float(ctx.atlas.xOffset(in: line.text, utf16Index: lo, role: .regular, sizePt: 14.5))
                    let x1 = Float(ctx.atlas.xOffset(in: line.text, utf16Index: hi, role: .regular, sizePt: 14.5))
                    ctx.addRect(CGRect(x: innerInput.minX + CGFloat(min(x0, x1) - commandEditor.scrollX), y: innerInput.minY, width: CGFloat(max(4, abs(x1 - x0))), height: CGFloat(lh)), radiusPt: 3, fill: SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.30), clipPt: innerInput, layer: palLayer)
                }
            }
            if let line = cmdLayout.lines.first {
                ctx.drawText(line.text, xPt: Float(innerInput.minX) - commandEditor.scrollX, yPt: Float(innerInput.minY), role: .regular, sizePt: 14.5, color: ctx.palette.textPrimary, clipPt: innerInput, layer: palLayer)
            }
        }
        if canvasView?.isCaretBlinkVisible ?? true {
            let c = cmdLayout.caretPoint(forUTF16: commandEditor.caretUTF16, atlas: ctx.atlas)
            ctx.addRect(CGRect(x: innerInput.minX + CGFloat(c.xPt - commandEditor.scrollX), y: innerInput.minY + 1, width: 1.75, height: CGFloat(max(14, lh - 3))), radiusPt: 0.8, fill: ctx.palette.accent, clipPt: innerInput, layer: palLayer)
        }
        ctx.registerHit(HitRegion(id: "cmd_palette_input", rectPt: inputR, clipRectPt: palRect, zOrder: 200, role: .searchField, label: "Command Palette Search", value: commandEditor.text, isSelected: true))
        editorContexts["cmd_palette_input"] = ActiveTextInputContext(id: "cmd_palette_input", rectPt: inputR, layout: cmdLayout, multiline: false)

        // Crisp 0.5pt hairline divider under search bar
        let sepY = palRect.minY + searchBarH
        ctx.addRect(CGRect(x: palRect.minX + 14, y: sepY, width: palRect.width - 28, height: 0.75), fill: ctx.palette.border, clipPt: palRect, layer: palLayer)

        // Left-aligned command list (single source of truth: commandPaletteSelectedIndex drives BOTH visual highlight & Return!)
        if shown.isEmpty {
            commandPaletteSelectedIndex = 0
            ctx.drawText("No matching labs or commands", xPt: Float(palRect.minX + 20), yPt: Float(sepY + 16), role: .regular, sizePt: 13, color: ctx.palette.textMuted, clipPt: palRect, layer: palLayer)
        } else {
            commandPaletteSelectedIndex = max(0, min(shown.count - 1, commandPaletteSelectedIndex))
            let startIdx = max(0, min(shown.count - maxVisibleRows, commandPaletteSelectedIndex - maxVisibleRows + 1))
            let endIdx = min(shown.count, startIdx + maxVisibleRows)
            var y = sepY + 6
            for idx in startIdx..<endIdx {
                let item = shown[idx]
                let rowR = CGRect(x: palRect.minX + 8, y: y, width: palRect.width - 16, height: rowH - 2)
                let isActive = (idx == commandPaletteSelectedIndex)
                if isActive {
                    let hiFill = ctx.palette.isLight
                        ? SIMD4<Float>(ctx.palette.accent.x, ctx.palette.accent.y, ctx.palette.accent.z, 0.14)
                        : SIMD4<Float>(1, 1, 1, 0.10)
                    ctx.addRect(rowR, radiusPt: 9, fill: hiFill, clipPt: palRect, layer: palLayer)
                    ctx.addRect(CGRect(x: rowR.minX + 3, y: rowR.minY + 7, width: 2.5, height: rowR.height - 14), radiusPt: 1.25, fill: ctx.palette.accent, clipPt: palRect, layer: palLayer)
                }
                let iconCol = isActive ? ctx.palette.accent : ctx.palette.textSecondary
                let textCol = isActive ? ctx.palette.textPrimary : ctx.palette.textSecondary
                ctx.drawSymbol(item.symbol, centerXPt: Float(rowR.minX + 22), centerYPt: Float(rowR.midY), pointSize: 13, role: .medium, color: iconCol, clipPt: palRect, layer: palLayer)
                let rowTitleY = ctx.centeredTextOriginY(text: item.title, centerYPt: rowR.midY, role: isActive ? .medium : .regular, sizePt: 13, applyTextScale: false)
                ctx.drawText(item.title, xPt: Float(rowR.minX + 38), yPt: rowTitleY, role: isActive ? .medium : .regular, sizePt: 13, color: textCol, maxWidthPt: rowR.width - 96, clipPt: palRect, layer: palLayer)

                // Right-aligned keycap shortcut badge
                if !item.shortcut.isEmpty {
                    let scW = Float(ctx.atlas.measureWidth(text: item.shortcut, role: .monoMedium, sizePt: 10.5)) + 12
                    let scR = CGRect(x: rowR.maxX - CGFloat(scW) - 10, y: rowR.midY - 9.5, width: CGFloat(scW), height: 19)
                    ctx.addRect(scR, radiusPt: 5, fill: ctx.palette.isLight ? SIMD4<Float>(0, 0, 0, 0.05) : SIMD4<Float>(1, 1, 1, 0.07), border: ctx.palette.border, borderWidthPt: 0.5, clipPt: palRect, layer: palLayer)
                    let scY = ctx.centeredTextOriginY(text: item.shortcut, centerYPt: scR.midY, role: .monoMedium, sizePt: 10.5, applyTextScale: false)
                    ctx.drawText(item.shortcut, xPt: Float(scR.minX + 6), yPt: scY, role: .monoMedium, sizePt: 10.5, color: ctx.palette.textMuted, clipPt: palRect, layer: palLayer)
                }

                ctx.registerHit(HitRegion(id: item.id, rectPt: rowR, clipRectPt: palRect, zOrder: 200, role: .button, label: item.title, isSelected: isActive))
                y += rowH
            }
        }

        // Subtle footer hints
        let footY = palRect.maxY - footerH
        ctx.addRect(CGRect(x: palRect.minX + 14, y: footY, width: palRect.width - 28, height: 0.75), fill: ctx.palette.border, clipPt: palRect, layer: palLayer)
        ctx.drawText("↑↓ Navigate   ·   ↵ Jump   ·   Esc Close", xPt: Float(palRect.minX + 18), yPt: Float(footY + 8), role: .regular, sizePt: 10.5, color: ctx.palette.textMuted, clipPt: palRect, layer: palLayer)
        ctx.drawText("\(shown.count) commands", xPt: Float(palRect.maxX - 88), yPt: Float(footY + 8), role: .mono, sizePt: 10.5, color: ctx.palette.textMuted, clipPt: palRect, layer: palLayer)
    }

    // MARK: - Floating 40-Year Apple UI Era Time-Slider (1984 -> 2001 -> 2012 -> 2014 -> 2026)

    private func buildEraScrubberBar(ctx: RenderContext, viewportPt: CGSize, hoveredID: String?) {
        // When a right-half SwiftUI split twin is mounted, keep the Era Scrubber strictly inside the left Metal half
        // so Apple's opaque NSHostingView never clips it!
        let hasRightSplitTwin: Bool
        if hostWindow != nil {
            switch swiftUIModel.mode {
            case .resizeDuelGrid, .feed10k, .collectionGrid, .controlsShowcase: hasRightSplitTwin = true
            default: hasRightSplitTwin = false
            }
        } else {
            hasRightSplitTwin = false
        }
        let barRegionMinX: CGFloat = (activeTab == .blueprints) ? (BlueprintsGalleryLab.sidebarWidthPt + 24) : 0
        let barRegionMaxX: CGFloat
        if hasRightSplitTwin {
            if swiftUIModel.mode == .controlsShowcase && activeTab == .blueprints {
                barRegionMaxX = floor(viewportPt.width * 0.5) + BlueprintsGalleryLab.controlsSwiftUISplitCenterOffsetPt - 2
            } else {
                barRegionMaxX = floor(viewportPt.width * 0.5) - 2
            }
        } else {
            barRegionMaxX = viewportPt.width
        }
        let availW = max(320, barRegionMaxX - barRegionMinX)
        let canvasAvoidsMinimap = (activeTab == .infiniteCanvas && !hasRightSplitTwin && viewportPt.width >= 860)
        let maxBarW: CGFloat = canvasAvoidsMinimap ? min(716, max(320, viewportPt.width - 384)) : 716
        let barW = min(maxBarW, max(320, availW - 24))
        let compact = barW < 560
        let barH: CGFloat = 54
        // On Canvas, sit cleanly above the bottom tool dock (y = H - 102) so Era Scrubber never overlaps the tool dock or minimap!
        let bottomOffset: CGFloat = (activeTab == .infiniteCanvas) ? 114 : 52
        let barR = CGRect(
            x: max(barRegionMinX + 8, barRegionMinX + (availW - barW) * 0.5),
            y: viewportPt.height - barH - bottomOffset,
            width: barW,
            height: barH
        )
        eraBarRect = barR
        let barRadius = Float(barH * 0.5)
        let ksw = AppleUIEra.semanticWeights(for: eraProgress, timeline: .macOS)
        let isModernScrub = ctx.lockModernChrome || eraProgress > 4.5
        let isSnowScrub = !ctx.lockModernChrome && ksw.w07 > 0.45 && ksw.w07 > ksw.w14
        let isYosScrub = !ctx.lockModernChrome && ksw.w14 > 0.45 && ksw.w14 >= ksw.w07
        // Render on `.shellOverlay` inside an ordered group so tab-local `.overlay` HUDs (e.g. Canvas dock,
        // Kanban floating cards, Trading Chart tooltips) can NEVER draw icons/text over the Era Scrubber pill!
        let scrubLayer: RenderLayer = .shellOverlay
        ctx.withOrderedGroup(layer: scrubLayer) {
            ctx.addSoftShadow(barR, radiusPt: barRadius, sigmaPt: 14, offsetYPt: 8, color: SIMD4<Float>(0, 0, 0, ctx.palette.isLight ? 0.14 : 0.38), occluderOpaque: isModernScrub, layer: scrubLayer)
            ctx.addLiquidGlass(
                barR,
                radiusPt: barRadius,
                border: ctx.increaseContrast ? ctx.palette.borderStrong : .zero,
                borderWidthPt: ctx.increaseContrast ? 1.0 : 0.0,
                layer: scrubLayer
            )
            ctx.registerHit(HitRegion(id: "era_bar_bg", rectPt: barR, zOrder: 150, role: .group, label: "40-Year Apple UI Era Time-Slider"))

            // Left: Auto-Tour play/stop button
            let tourW: CGFloat = compact ? 34 : 78
            let tourH: CGFloat = (isSnowScrub || isYosScrub) ? 24 : 30
            let tourBtnR = CGRect(x: barR.minX + 10, y: barR.midY - tourH * 0.5, width: tourW, height: tourH)
            ctx.eraButton(
                id: "btn_era_tour",
                rect: tourBtnR,
                label: compact ? "" : (eraTour.isRunning ? "Stop" : "Tour"),
                symbol: eraTour.isRunning ? "stop.fill" : "play.fill",
                style: eraTour.isRunning ? .accent : (isModernScrub ? .glass : ((isSnowScrub || isYosScrub) ? .subtle : .primary)),
                isSelected: eraTour.isRunning,
                isHovered: hoveredID == "btn_era_tour",
                accessibilityLabel: eraTour.isRunning ? "Stop Era Tour" : "Play 40-Year Era Tour",
                fontSizePt: 11.5,
                radiusPt: isSnowScrub ? Float(3.5) : (isYosScrub ? Float(4.0) : Float(15.0)),
                isNestedGlass: isModernScrub && !eraTour.isRunning,
                layer: scrubLayer,
                zOrder: 165
            )

            // Right: Close button + current era name badge
            let closeBtnR = CGRect(x: barR.maxX - 36, y: barR.minY + 13, width: 28, height: 28)
            ctx.eraButton(
                id: "btn_era_close",
                rect: closeBtnR,
                label: "",
                symbol: "xmark",
                style: isModernScrub ? .glass : .subtle,
                isHovered: hoveredID == "btn_era_close",
                accessibilityLabel: "Close Era Time-Slider",
                fontSizePt: 11,
                radiusPt: isSnowScrub ? Float(3.5) : Float(14.0),
                isNestedGlass: isModernScrub,
                layer: scrubLayer,
                zOrder: 165
            )

            let eraInfo = AppleUIEra.nearest(to: eraProgress)
            let labelW: CGFloat = compact ? 90 : 118
            let labelX = closeBtnR.minX - labelW - 6
            let sepX = labelX - 12
            let primInk = isModernScrub ? ctx.glassInk(.primary) : ctx.ink(.primary, on: .palette)
            let secInk = isModernScrub ? ctx.glassInk(.secondary) : ctx.ink(.secondary, on: .palette)
            ctx.addRect(CGRect(x: sepX, y: barR.minY + 11, width: 1.0, height: barH - 22), fill: ctx.palette.borderStrong, layer: scrubLayer)
            ctx.drawText(eraInfo.yearLabel, xPt: Float(labelX), yPt: Float(barR.minY + 10), role: .bold, sizePt: compact ? 12.5 : 13.5, ink: primInk, layer: scrubLayer)
            ctx.drawText(eraInfo.shortName, xPt: Float(labelX), yPt: Float(barR.minY + 28), role: .medium, sizePt: compact ? 10 : 11, ink: secInk, maxWidthPt: labelW, layer: scrubLayer)

            // Center: Continuous scrubber track + clickable 6-era tick labels
            let trackPadL: CGFloat = tourBtnR.maxX + 20
            let trackPadR: CGFloat = sepX - 24
            let trackW = max(120, trackPadR - trackPadL)
            let trackY = barR.minY + 18
            let trackH: CGFloat = isSnowScrub ? 4.5 : (isYosScrub ? 3.0 : 6.0)
            let trackR = CGRect(x: trackPadL, y: trackY - trackH * 0.5, width: trackW, height: trackH)
            eraTrackRect = trackR
            let displayEra: Float = eraProgress >= AppleUIEra.identityThreshold ? AppleUIEra.maxProgress : eraProgress
            let frac = CGFloat(max(0, min(1, displayEra / AppleUIEra.maxProgress)))

            if isSnowScrub {
                // Authentic 10.6 recessed metallic groove NSSlider (ZERO blue track fill, etched ticks below!)
                ctx.addRect(trackR.offsetBy(dx: 0, dy: 0.9), radiusPt: 2.25, fill: SIMD4<Float>(1, 1, 1, 0.55), layer: scrubLayer, bypassStyleTransform: true)
                ctx.addRect(trackR, radiusPt: 2.25, fill: SIMD4<Float>(0.557, 0.557, 0.573, 1), fillBottom: SIMD4<Float>(0.784, 0.784, 0.800, 1), border: SIMD4<Float>(0.478, 0.478, 0.494, 1), borderWidthPt: 0.75, layer: scrubLayer, bypassStyleTransform: true)
            } else if isYosScrub {
                // Authentic 2014 OS X Yosemite thin uniform grey NSSlider track (no blue fill on macOS 10.10!)
                let yosTrack = ctx.palette.isLight ? SIMD4<Float>(0.68, 0.69, 0.72, 1) : SIMD4<Float>(0.48, 0.50, 0.55, 1)
                ctx.addRect(trackR, radiusPt: 1.5, fill: yosTrack, layer: scrubLayer, bypassStyleTransform: true)
            } else if !ctx.lockModernChrome && ksw.w84 > 0.45 {
                // Authentic 1984 System 1 1-bit stippled slider track with crisp 1px black frame
                ctx.addRect(trackR, radiusPt: 0, fill: SIMD4<Float>(1, 1, 1, 1), border: SIMD4<Float>(0, 0, 0, 1), borderWidthPt: 1.0, layer: scrubLayer, materialTag: 1.0, bypassStyleTransform: true)
                if frac > 0.005 {
                    ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: max(4, trackW * frac), height: trackR.height), radiusPt: 0, fill: SIMD4<Float>(0, 0, 0, 1), layer: scrubLayer, bypassStyleTransform: true)
                }
            } else {
                ctx.addRect(trackR, radiusPt: 3, fill: ctx.palette.borderStrong, layer: scrubLayer)
                let fillW = max(6, trackW * frac)
                ctx.addRect(CGRect(x: trackR.minX, y: trackR.minY, width: fillW, height: 6), radiusPt: 3, fill: ctx.palette.accent, layer: scrubLayer)
            }

            // 6 Era Tick Marks & Clickable Year Labels
            for era in AppleUIEra.allCases {
                let t = CGFloat(era.progress / AppleUIEra.maxProgress)
                let tx = trackR.minX + t * trackW
                let isNear = (era == eraInfo)
                if isSnowScrub {
                    ctx.addRect(CGRect(x: tx + 0.5, y: trackR.maxY + 3.0, width: 1.0, height: 5.0), fill: SIMD4<Float>(1, 1, 1, 0.55), layer: scrubLayer, bypassStyleTransform: true)
                    ctx.addRect(CGRect(x: tx - 0.5, y: trackR.maxY + 3.0, width: 1.0, height: 5.0), fill: SIMD4<Float>(0.369, 0.369, 0.384, 1), layer: scrubLayer, bypassStyleTransform: true)
                } else if isYosScrub {
                    let yosTick = ctx.palette.isLight ? SIMD4<Float>(0.62, 0.62, 0.65, 1) : SIMD4<Float>(0.50, 0.52, 0.56, 1)
                    ctx.addRect(CGRect(x: tx - 0.5, y: trackR.maxY + 3.0, width: 1.0, height: 4.0), fill: yosTick, layer: scrubLayer, bypassStyleTransform: true)
                } else {
                    ctx.addRect(CGRect(x: tx - 1, y: trackR.midY - 5, width: 2, height: 10), radiusPt: 1, fill: isNear ? ctx.palette.accent : ctx.palette.textMuted, layer: scrubLayer)
                }
                let yr = era.yearLabel
                let yw = Float(ctx.atlas.measureWidth(text: yr, role: isNear ? .semibold : .regular, sizePt: 10.5))
                let yrInk = isNear ? primInk : secInk
                ctx.drawText(yr, xPt: Float(tx) - yw * 0.5, yPt: Float(barR.minY + 31), role: isNear ? .semibold : .regular, sizePt: 10.5, color: yrInk.color, layer: scrubLayer, vibrancy: yrInk.vibrancy)
                ctx.registerHit(HitRegion(id: "btn_era_\(era.rawValue)", rectPt: CGRect(x: tx - 22, y: barR.minY + 26, width: 44, height: 24), zOrder: 162, role: .button, label: era.fullLabel, isSelected: isNear))
            }

            // Draggable Knob (authentic macOS slider knob: square 0pt in 1984, 2pt bevel in 1997, downward tick thumb in 2009 Snow Leopard, circular h/2 elsewhere!)
            let knobX = trackR.minX + frac * trackW
            let knobW: CGFloat = isSnowScrub ? 15 : (isDraggingEraScrubber ? 25 : 18)
            let knobH: CGFloat = isSnowScrub ? 15 : (isDraggingEraScrubber ? 20 : 18)
            let knobR = CGRect(x: knobX - knobW * 0.5, y: trackR.midY - knobH * 0.5, width: knobW, height: knobH)
            let knobCornerR = ksw.w84 * 0.0 + ksw.w97 * 2.0 + (ksw.w01 + ksw.w07 + ksw.w12 + ksw.w14 + ksw.w26) * Float(knobH * 0.5)
            let effKnobEra = ctx.lockModernChrome ? AppleUIEra.maxProgress : eraProgress
            if isDraggingEraScrubber && effKnobEra > 4.5 && !ctx.suppressesGlassLiftLens && !ctx.reduceTransparency {
                // Authentic Pass 1.75 ROI lifted clear glass slider lens over the `.shellOverlay` Era Scrubber track!
                ctx.addLiftLens(
                    knobR,
                    radiusPt: Float(knobH * 0.5),
                    style: .sliderKnob,
                    lift: 1.0,
                    layer: scrubLayer
                )
            } else if isSnowScrub {
                ctx.drawSnowLeopardTickThumb(centerX: knobX, trackMidY: trackR.midY, isDragging: isDraggingEraScrubber, layer: scrubLayer)
            } else {
                let knobMat: Float = ksw.w97 > 0.45 ? 6.0 : 0.0
                ctx.addSoftShadow(knobR, radiusPt: knobCornerR, sigmaPt: 4, offsetYPt: 1.5, color: SIMD4<Float>(0, 0, 0, 0.30 * (1.0 - ksw.w84)), layer: scrubLayer)
                ctx.addRect(knobR, radiusPt: knobCornerR, fill: SIMD4<Float>(1, 1, 1, 0.98), border: ksw.w84 > 0.5 ? SIMD4(0, 0, 0, 1) : ctx.palette.borderStrong, borderWidthPt: ksw.w84 > 0.5 ? 1.25 : 0.75, layer: scrubLayer, materialTag: knobMat, bypassStyleTransform: ksw.w01 < 0.45)
            }
            ctx.registerHit(HitRegion(id: "era_scrubber_track", rectPt: trackR.insetBy(dx: -12, dy: -11), zOrder: 164, role: .slider, label: "Apple UI Era Scrubber", value: eraInfo.fullLabel, numericValue: Double(eraProgress), numericRange: 0...Double(AppleUIEra.maxProgress)))
        }
    }

    private func startResizeTorture(allowSimultaneousScroll: Bool = false, swiftUIOnly: Bool = false) {
        guard let win = hostWindow else { return }
        if !allowSimultaneousScroll {
            if isListsScrollTestRunning { stopListsScrollTest() }
            if isGridScrollTestRunning { stopGridScrollTest() }
            if isSwiftUIGridScrollTestRunning { stopSwiftUIGridTest() }
        }
        resizeOriginFrame = win.frame
        resizeScreenVisible = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        resizeTortureStart = CACurrentMediaTime()
        resizeTortureStartFrames = canvasView?.renderedFrameCount ?? 0
        resizeTortureGpuSumMs = 0
        resizeTortureGpuSamples = 0
        isResizeTortureSwiftUIOnly = swiftUIOnly
        if !swiftUIOnly {
            lastResizeAvgFPS = nil
            lastResizeAvgGpuMs = nil
            lastResizeDurationSec = nil
            lastResizeTestSummary = nil
            lastResizeTab = activeTab
        }
        resizeTortureHadShadow = win.hasShadow
        isResizeTortureRunning = true
        win.hasShadow = false
        canvasView?.isProgrammaticLiveResize = true
        canvasView?.requestRender()
    }

    private func stopResizeTorture(restoreFrame: Bool) {
        let wasRunning = isResizeTortureRunning
        let wasSwiftUIOnly = isResizeTortureSwiftUIOnly
        isResizeTortureRunning = false
        isResizeTortureSwiftUIOnly = false
        if swiftUIModel.swiftUIGridPausedForZeroKitTest {
            swiftUIModel.swiftUIGridPausedForZeroKitTest = false
        }
        if wasSwiftUIOnly && isSwiftUIGridScrollTestRunning {
            stopSwiftUIGridTest()
        }
        if wasRunning && !wasSwiftUIOnly {
            let elapsed = max(0.1, CACurrentMediaTime() - resizeTortureStart)
            let frames = max(0, (canvasView?.renderedFrameCount ?? 0) - resizeTortureStartFrames)
            let avgFps = Double(frames) / elapsed
            let avgGpu: Double? = resizeTortureGpuSamples > 0
                ? (resizeTortureGpuSumMs / Double(resizeTortureGpuSamples))
                : ((canvasView?.compositor.lastMetrics.gpuTimingValid == true) ? canvasView?.compositor.lastMetrics.gpuExecMs : nil)
            if frames > 5 {
                lastResizeAvgFPS = avgFps
                lastResizeAvgGpuMs = avgGpu
                lastResizeDurationSec = elapsed
                let gpuPart = avgGpu.map { String(format: "avg GPU %.1f ms", $0) } ?? "GPU n/a"
                lastResizeTestSummary = String(format: "ZeroKit %.1fs · %d submits (avg %.0f FPS · %@)", elapsed, frames, avgFps, gpuPart)
            }
        }
        if let win = hostWindow {
            if restoreFrame && wasRunning && resizeOriginFrame.width > 100 {
                win.setFrame(resizeOriginFrame, display: false)
            }
            if wasRunning {
                win.hasShadow = resizeTortureHadShadow
                win.invalidateShadow()
            }
        }
        canvasView?.isProgrammaticLiveResize = false
        canvasView?.requestRender()
    }

    private func startListsScrollTest(allowSimultaneousResize: Bool = false) {
        if !allowSimultaneousResize && isResizeTortureRunning { stopResizeTorture(restoreFrame: true) }
        if !allowSimultaneousResize && lastResizeTab == .virtualFeedPinch { lastResizeTab = nil }
        lab3Markdown.isAutoScrubbing = false
        lab3Markdown.blankFrameCount = 0
        listsScrollTestStart = CACurrentMediaTime()
        listsScrollTestStartFrames = canvasView?.renderedFrameCount ?? 0
        listsScrollTestGpuSumMs = 0
        listsScrollTestGpuSamples = 0
        lastListsAvgFPS = nil
        lastListsAvgGpuMs = nil
        isListsScrollTestRunning = true
        canvasView?.requestRender()
    }

    private func stopListsScrollTest() {
        guard isListsScrollTestRunning else { return }
        isListsScrollTestRunning = false
        let elapsed = max(0.1, CACurrentMediaTime() - listsScrollTestStart)
        let frames = max(0, (canvasView?.renderedFrameCount ?? 0) - listsScrollTestStartFrames)
        if frames > 3 {
            lastListsAvgFPS = Double(frames) / elapsed
            lastListsAvgGpuMs = listsScrollTestGpuSamples > 0 ? (listsScrollTestGpuSumMs / Double(listsScrollTestGpuSamples)) : nil
        }
        swiftUIModel.listsScrollTargetRow = nil
        canvasView?.requestRender()
    }

    private func startGridScrollTest(allowSimultaneousResize: Bool = false) {
        if isSwiftUIGridScrollTestRunning { stopSwiftUIGridTest() }
        if !allowSimultaneousResize && isResizeTortureRunning { stopResizeTorture(restoreFrame: true) }
        if lastResizeTab == .collectionGrid { lastResizeTab = nil }
        gridScrollTestStart = CACurrentMediaTime()
        gridScrollTestStartFrames = canvasView?.renderedFrameCount ?? 0
        gridScrollTestGpuSumMs = 0
        gridScrollTestGpuSamples = 0
        lastGridAvgFPS = nil
        lastGridAvgGpuMs = nil
        isGridScrollTestRunning = true
        canvasView?.requestRender()
    }

    private func stopGridScrollTest() {
        guard isGridScrollTestRunning else { return }
        isGridScrollTestRunning = false
        let elapsed = max(0.1, CACurrentMediaTime() - gridScrollTestStart)
        let frames = max(0, (canvasView?.renderedFrameCount ?? 0) - gridScrollTestStartFrames)
        if frames > 3 {
            lastGridAvgFPS = Double(frames) / elapsed
            lastGridAvgGpuMs = gridScrollTestGpuSamples > 0 ? (gridScrollTestGpuSumMs / Double(gridScrollTestGpuSamples)) : nil
        }
        if !isResizeTortureRunning {
            swiftUIModel.swiftUIGridPausedForZeroKitTest = false
        }
        canvasView?.requestRender()
    }

    private func toggleSwiftUIGridTest() {
        if isSwiftUIGridScrollTestRunning || (isResizeTortureRunning && isResizeTortureSwiftUIOnly) {
            stopSwiftUIGridTest()
            if isResizeTortureRunning && isResizeTortureSwiftUIOnly {
                stopResizeTorture(restoreFrame: true)
            }
            return
        }
        guard activeTab == .collectionGrid, lab6Grid.viewMode == .gallery, showSwiftUIGridTwin else {
            return
        }
        // Stop any ZeroKit-side test first so SwiftUI runs isolated
        if isGridScrollTestRunning { stopGridScrollTest() }
        if isResizeTortureRunning { stopResizeTorture(restoreFrame: true) }
        swiftUIModel.swiftUIGridPausedForZeroKitTest = false
        swiftUIModel.lastSwiftUIGridAvgFPS = nil
        swiftUIModel.isSwiftUIGridTestRunning = true
        swiftUIGridTestStart = CACurrentMediaTime()
        swiftUIGridTestTicks = 0
        isSwiftUIGridScrollTestRunning = true
        if gridTestResizeEnabled {
            startResizeTorture(allowSimultaneousScroll: true, swiftUIOnly: true)
        }
        canvasView?.requestRender()
    }

    private func stopSwiftUIGridTest() {
        let wasRunning = isSwiftUIGridScrollTestRunning
        isSwiftUIGridScrollTestRunning = false
        swiftUIModel.isSwiftUIGridTestRunning = false
        swiftUIModel.gridScrollTargetItem = nil
        if wasRunning {
            let elapsed = max(0.1, CACurrentMediaTime() - swiftUIGridTestStart)
            if swiftUIGridTestTicks > 2 {
                swiftUIModel.lastSwiftUIGridAvgFPS = Double(swiftUIGridTestTicks) / elapsed
            }
        }
        if isResizeTortureRunning && isResizeTortureSwiftUIOnly {
            stopResizeTorture(restoreFrame: true)
        } else {
            isResizeTortureSwiftUIOnly = false
        }
        if wasRunning {
            canvasView?.requestRender()
        }
    }

    public func prepareVBlankWindowFrame(now: CFTimeInterval) -> Bool {
        guard isResizeTortureRunning, let win = hostWindow else { return false }
        let elapsed = now - resizeTortureStart
        if elapsed >= resizeTortureDuration {
            stopResizeTorture(restoreFrame: true)
            return true
        }
        let env = min(1.0, min(elapsed / 0.30, (resizeTortureDuration - elapsed) / 0.30))
        let smoothEnv = env * env * (3.0 - 2.0 * env)
        let isSplitActive = (activeTab == .virtualFeedPinch && showSwiftUIFeedTwin)
            || (activeTab == .collectionGrid && lab6Grid.viewMode == .gallery && showSwiftUIGridTwin)
            || isControlsActive
        let minSweepW: CGFloat = isSplitActive ? 680 : 600
        let maxW = max(920, resizeScreenVisible.width - 40)
        let maxH = max(560, resizeScreenVisible.height - 40)
        let maxSweepW = min(maxW, max(resizeOriginFrame.width + 120, minSweepW + 520))
        // Dive cleanly down to minSweepW (compressing the 920pt Markdown reading column down to ~540pt
        // so every paragraph & code block re-wraps live!) and sweep smoothly back to maxSweepW.
        let midW = (minSweepW + maxSweepW) * 0.5
        let ampW = (maxSweepW - minSweepW) * 0.5
        let sweepW = midW - CGFloat(cos(elapsed * 2.6)) * ampW
        let blendedW = resizeOriginFrame.width + (sweepW - resizeOriginFrame.width) * CGFloat(smoothEnv)
        let targetW = min(maxW, max(minSweepW, blendedW.rounded()))
        let wave2 = sin(elapsed * 2.1) * smoothEnv
        let targetH = min(maxH, max(520, (resizeOriginFrame.height + CGFloat(wave2 * 65)).rounded()))
        let topY = resizeOriginFrame.maxY
        let clampedX = min(resizeScreenVisible.maxX - targetW, max(resizeScreenVisible.minX, resizeOriginFrame.origin.x))
        let pinnedY = max(resizeScreenVisible.minY, topY - targetH)
        let f = NSRect(x: clampedX.rounded(), y: pinnedY.rounded(), width: targetW, height: targetH)
        if f != win.frame {
            let beforeCount = canvasView?.synchronousResizeFrames ?? 0
            win.setFrame(f, display: true)
            return (canvasView?.synchronousResizeFrames ?? 0) != beforeCount
        }
        return false
    }

    // MARK: - Interactions

    private struct LumaFeedItem: Sendable {
        let kicker: String
        let title: String
        let photoFile: String?
        let luma: Float
    }

    private static let lumaFeedItems: [LumaFeedItem] = [
        LumaFeedItem(kicker: "DARK BOTANICAL · LUMA 0.22", title: "Greenhouse Dew", photoFile: "04_botanical_macro.jpg", luma: 0.22),
        LumaFeedItem(kicker: "OPTICAL DESIGN JOURNAL · MACOS 27", title: "Legible Liquid Glass Over Any Backdrop", photoFile: nil, luma: 0.95),
        LumaFeedItem(kicker: "ARCTIC NIGHT · LUMA 0.14", title: "Northern Lights", photoFile: "06_northern_lights.jpg", luma: 0.14),
        LumaFeedItem(kicker: "EDITORIAL WHITE · LUMA 0.95", title: "Adaptive Vibrancy Without AppKit", photoFile: nil, luma: 0.95),
        LumaFeedItem(kicker: "NIGHT STREET · LUMA 0.16", title: "Yanaka Rain", photoFile: "01_tokyo_rain.jpg", luma: 0.16)
    ]

    /// Computes the exact vertical area-weighted luminance directly behind the floating Hero Pill
    /// for the current vertical scroll offset of `lumaFeedItems`.
    public func lumaFeedLumaAtScroll(scrollY: Float) -> Float {
        let stageH = max(Float(lastGlassStageRect.height), 540.0)
        let cardGap: Float = 18.0
        let cardPad: Float = 20.0
        let cardH = max(420.0, stageH * 0.78)
        let pillTopInStage = max(56.0, (stageH - 62.0 - 144.0) * 0.5)
        let lo = pillTopInStage
        let hi = pillTopInStage + 78.0
        let span = max(1.0, hi - lo)
        var sumLuma: Float = 0
        var sumWeight: Float = 0
        for (idx, item) in Self.lumaFeedItems.enumerated() {
            let cy = cardPad + Float(idx) * (cardH + cardGap) - scrollY
            let ov = max(0, min(hi, cy + cardH) - max(lo, cy))
            if ov > 0 {
                sumLuma += ov * item.luma
                sumWeight += ov
            }
        }
        // Gaps between cards are dark canvas (0.07)
        let gapW = max(0, span - sumWeight)
        return (sumLuma + gapW * 0.07) / span
    }

    public func cinemaSweepLuma(forPhase phase: Float) -> Float {
        let maxOff = max(1.0, lumaFeedScroll.maxOffset)
        return lumaFeedLumaAtScroll(scrollY: maxOff * (0.5 - 0.5 * cos(phase)))
    }

    private func lumaDrivenBehindWindowMaterial(luma: Float?, isLight: Bool, exaggerated: Bool) -> SurfaceMaterial {
        let t = luma ?? (isLight ? 0.85 : 0.15)
        if isLight {
            let lumAlpha: Float = exaggerated ? (0.18 + 0.10 * max(0, t - 0.5)) : 0.10
            let tintAlpha: Float = exaggerated ? 0.14 : 0.08
            return SurfaceMaterial(
                blurRadiusPt: Float(caBackdropBlurRadius),
                saturation: exaggerated ? 2.10 : 1.55,
                brightness: exaggerated ? 0.04 : 0.01,
                refraction: 0.9,
                noiseGrain: 0.012,
                luminosityFill: SIMD4<Float>(0.90, 0.92, 0.96, lumAlpha),
                luminosityBlend: .plusDarker,
                tintFill: SIMD4<Float>(0.98, 0.99, 1.00, tintAlpha),
                tintBlend: .normal,
                innerRim: SIMD4<Float>(1, 1, 1, 0.90),
                innerRimWidthPt: 1.0,
                outerRim: SIMD4<Float>(0, 0, 0, 0.28),
                outerRimWidthPt: 0.75,
                inactiveFill: SIMD4<Float>(0.92, 0.93, 0.95, 0.96),
                reduceTransparencyFill: SIMD4<Float>(0.94, 0.945, 0.96, 1.0)
            )
        } else {
            let lumAlpha: Float = exaggerated ? (0.20 + 0.10 * max(0, 0.5 - t)) : 0.10
            let tintAlpha: Float = exaggerated ? 0.18 : 0.10
            return SurfaceMaterial(
                blurRadiusPt: Float(caBackdropBlurRadius),
                saturation: exaggerated ? 2.25 : 1.70,
                brightness: exaggerated ? -0.04 : 0.0,
                refraction: 0.9,
                noiseGrain: 0.012,
                luminosityFill: SIMD4<Float>(0.44, 0.58, 0.80, lumAlpha),
                luminosityBlend: .plusLighter,
                tintFill: SIMD4<Float>(0.04, 0.05, 0.10, tintAlpha),
                tintBlend: .normal,
                innerRim: SIMD4<Float>(1, 1, 1, 0.45),
                innerRimWidthPt: 1.0,
                outerRim: SIMD4<Float>(0, 0, 0, 0.50),
                outerRimWidthPt: 0.75,
                inactiveFill: SIMD4<Float>(0.12, 0.13, 0.16, 0.96),
                reduceTransparencyFill: SIMD4<Float>(0.10, 0.11, 0.13, 1.0)
            )
        }
    }

    private func handleLiveBehindWindowLumaUpdate(luma: Float, isLight: Bool) {
        guard !windowShatter.isActive,
              activeTab == .liquidGlassMedia,
              glassLabMode == .lumaVibrancy,
              !lumaDemoAutoSweep,
              tracksBehindWindowLumaEnabled else { return }
        lumaAnimTarget = luma
        polarityAnimTarget = isLight ? 1.0 : 0.0
        canvasView?.requestRender(immediateWake: true)
        if lastAppliedLumaMaterialPolarity == isLight &&
            lastAppliedLumaMaterialExaggerated == lumaDemoExaggerated {
            return
        }
        lastAppliedLumaMaterialPolarity = isLight
        lastAppliedLumaMaterialBucket = Int((luma * 10.0).rounded())
        lastAppliedLumaMaterialExaggerated = lumaDemoExaggerated
        canvasView?.behindWindowMode = .material(
            lumaDrivenBehindWindowMaterial(luma: luma, isLight: isLight, exaggerated: lumaDemoExaggerated)
        )
    }

    private func applyDesktopBackdropPreset() {
        // Preserve transparent full-screen desktop overlay while Window Shatter is active!
        guard !windowShatter.isActive else { return }
        guard activeTab == .liquidGlassMedia else {
            canvasView?.behindWindowMode = .opaque
            canvasView?.tracksBehindWindowLuma = false
            canvasView?.behindWindowLumaSubrectPt = nil
            canvasView?.setExternalBehindWindowLuma(nil)
            return
        }
        switch glassLabMode {
        case .photo:
            desktopBackdropPreset = 0
            canvasView?.behindWindowMode = .opaque
            canvasView?.tracksBehindWindowLuma = false
            canvasView?.behindWindowLumaSubrectPt = nil
            canvasView?.setExternalBehindWindowLuma(nil)
        case .desktop:
            desktopBackdropPreset = desktopGlassUsesCABackdrop ? 2 : 1
            if desktopGlassUsesCABackdrop {
                canvasView?.behindWindowMode = .caBackdropLayer(blurRadius: caBackdropBlurRadius, saturation: caBackdropSaturation)
            } else {
                canvasView?.behindWindowMode = .systemDesktopGlass
            }
            canvasView?.tracksBehindWindowLuma = false
            canvasView?.behindWindowLumaSubrectPt = nil
            canvasView?.setExternalBehindWindowLuma(nil)
        case .lumaVibrancy:
            desktopBackdropPreset = 3
            if lumaDemoAutoSweep {
                canvasView?.behindWindowMode = .opaque
                canvasView?.tracksBehindWindowLuma = false
                canvasView?.behindWindowLumaSubrectPt = nil
                if tracksBehindWindowLumaEnabled {
                    let sweepLuma = cinemaSweepLuma(forPhase: lumaSweepPhase)
                    canvasView?.setExternalBehindWindowLuma(sweepLuma)
                } else {
                    canvasView?.setExternalBehindWindowLuma(nil)
                }
            } else {
                canvasView?.setExternalBehindWindowLuma(nil)
                let curLuma = tracksBehindWindowLumaEnabled ? canvasView?.liveBehindWindowLuma : nil
                let curLight = tracksBehindWindowLumaEnabled
                    ? (canvasView?.liveAdaptiveGlassIsLight ?? (canvasView?.isLightMode ?? false))
                    : (canvasView?.isLightMode ?? false)
                lastAppliedLumaMaterialPolarity = curLight
                lastAppliedLumaMaterialBucket = curLuma.map { Int(($0 * 10.0).rounded()) }
                lastAppliedLumaMaterialExaggerated = lumaDemoExaggerated
                canvasView?.behindWindowMode = .material(
                    lumaDrivenBehindWindowMaterial(luma: curLuma, isLight: curLight, exaggerated: lumaDemoExaggerated)
                )
                canvasView?.tracksBehindWindowLuma = tracksBehindWindowLumaEnabled
            }
        }
    }

    public var isControlsActive: Bool {
        activeTab == .macOSControls || (activeTab == .blueprints && lab15Blueprints.active == .controls)
    }

    private func isControlsSplitActive(forViewportWidth widthPt: CGFloat) -> Bool {
        guard hostWindow != nil else { return false }
        if activeTab == .blueprints && lab15Blueprints.active == .controls {
            // Collapse SwiftUI comparison twin below 920pt so Metal Native Controls + 208pt sidebar
            // never clip buttons or steppers on narrow windows.
            return widthPt >= 920
        }
        return activeTab == .macOSControls
    }

    public func syncSwiftUITwin() {
        guard hostWindow != nil else { return }
        let mode: SwiftUIComparisonModel.Mode
        let viewportW = canvasView?.bounds.width ?? hostWindow?.contentView?.bounds.width ?? 1280
        if showCommandPalette {
            // Ensure NSHostingView never covers the centered Metal Command Palette!
            // Telemetry Popover anchors inside the Metal left half, so keep SwiftUI live while inspecting performance!
            mode = .hidden
        } else if activeTab == .resizeDuel && showSwiftUIDuel {
            mode = .resizeDuelGrid
        } else if activeTab == .liquidGlassMedia && showNativeGlassAB && desktopBackdropPreset == 0 {
            mode = .nativeGlassAB
        } else if activeTab == .virtualFeedPinch && showSwiftUIFeedTwin && lab3Markdown.listMode != .benchmark && lab3Markdown.listMode != .stream {
            mode = .feed10k
        } else if activeTab == .collectionGrid && lab6Grid.viewMode == .gallery && showSwiftUIGridTwin {
            mode = .collectionGrid
        } else if isControlsActive && isControlsSplitActive(forViewportWidth: viewportW) {
            mode = .controlsShowcase
        } else {
            mode = .hidden
        }
        if mode != .collectionGrid {
            if isSwiftUIGridScrollTestRunning {
                stopSwiftUIGridTest()
            }
            if isResizeTortureRunning && isResizeTortureSwiftUIOnly {
                stopResizeTorture(restoreFrame: true)
            }
            isResizeTortureSwiftUIOnly = false
            if swiftUIModel.swiftUIGridPausedForZeroKitTest {
                swiftUIModel.swiftUIGridPausedForZeroKitTest = false
            }
        } else {
            let shouldPauseSwiftUI = isResizeTortureRunning && !isResizeTortureSwiftUIOnly
            if swiftUIModel.swiftUIGridPausedForZeroKitTest != shouldPauseSwiftUI {
                swiftUIModel.swiftUIGridPausedForZeroKitTest = shouldPauseSwiftUI
            }
        }
        swiftUIModel.mode = mode
        let light = canvasView?.isLightMode ?? false
        swiftUIModel.isLightMode = light
        hostWindow?.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        swiftUIModel.listMode = lab3Markdown.listMode
        swiftUIModel.gridCategory = lab6Grid.selectedCategory
        swiftUIModel.gridThumbnailSizeNorm = lab6Grid.thumbnailSizeNorm
        swiftUIModel.blindTest = glassBlindTest
        swiftUIModel.blindSwapped = glassBlindSwapped
        swiftUIModel.blindRevealed = glassBlindRevealed
        onSwiftUIModeChanged?(mode)
    }

    public func handleBlindTestPick(pickedApple: Bool) {
        guard glassBlindTest && !glassBlindRevealed else { return }
        glassBlindRevealed = true
        let appleLetter = glassBlindSwapped ? "A" : "B"
        if pickedApple {
            glassBlindOutcomeText = "Correct — Surface \(appleLetter) is Apple's native macOS Liquid Glass!"
        } else {
            let zkLetter = glassBlindSwapped ? "B" : "A"
            glassBlindOutcomeText = "Plot twist — Surface \(zkLetter) was ZeroKit Metal (Apple was Surface \(appleLetter))!"
        }
        syncSwiftUITwin()
        canvasView?.requestRender()
    }

    public func switchTab(_ tab: ShowcaseTab) {
        if windowShatter.isActive {
            if tab != activeTab {
                pendingTabAfterReform = tab
                pendingMotionModeAfterReform = nil
                if windowShatter.phase == .shattered {
                    triggerWindowReform()
                }
                canvasView?.requestRender(immediateWake: true)
            }
            return
        }
        if isResizeTortureRunning {
            stopResizeTorture(restoreFrame: true)
        }
        if activeTab != tab {
            if isGridScrollTestRunning { stopGridScrollTest() }
            if isSwiftUIGridScrollTestRunning { stopSwiftUIGridTest() }
            if isListsScrollTestRunning { stopListsScrollTest() }
            isResizeTortureSwiftUIOnly = false
            swiftUIModel.swiftUIGridPausedForZeroKitTest = false
        }
        lab7Motion.cancelActiveSwipeGesture()
        lab6Grid.magnification.reset()
        if activeTab != tab {
            unmarkOutgoingTextEditors()
        }
        if activeTab == .virtualFeedPinch && tab != .virtualFeedPinch {
            lab3Markdown.releaseHeavyBufferIfNeeded()
        }
        if tab == .macOSControls {
            activeTab = .blueprints
            lab15Blueprints.active = .controls
        } else {
            activeTab = tab
        }
        if tab == .textImeAccessibility {
            focusedEditorID = "lab4_main_editor"
        } else if tab == .livingTextXRay || (tab == .idleAndAgent && agentSubMode == .clickXRay) {
            lab10Living.subMode = .ghostClickXRay
        }
        applyDesktopBackdropPreset()
        syncSwiftUITwin()
        canvasView?.requestRender()
    }

    private func toggleAppearance() {
        guard let cv = canvasView else { return }
        cv.followSystemAppearance = false
        cv.isLightMode.toggle()
        swiftUIModel.isLightMode = cv.isLightMode
        hostWindow?.appearance = NSAppearance(named: cv.isLightMode ? .aqua : .darkAqua)
        // Pair Dark Mode with glowing Tokyo Rain & Light Mode with airy Optical Caustics when on Glass!
        if activeTab == .liquidGlassMedia && glassSceneIndex <= 1 {
            glassSceneIndex = cv.isLightMode ? 1 : 0
        }
        syncSwiftUITwin()
    }

    private func toggleEraScrubber(forceOpen: Bool = false) {
        if activeTab == .timeMachine {
            let enableSync = forceOpen ? true : !(lab12TimeMachine.temporalVortexEnabled || showEraScrubber)
            lab12TimeMachine.temporalVortexEnabled = enableSync
            showEraScrubber = enableSync
            if enableSync {
                eraProgress = lab12TimeMachine.eraProgress
            } else {
                eraTour.isRunning = false
                eraProgress = AppleUIEra.maxProgress
            }
        } else {
            showEraScrubber = forceOpen ? true : !showEraScrubber
            lab12TimeMachine.temporalVortexEnabled = showEraScrubber
            if showEraScrubber {
                lab12TimeMachine.eraProgress = eraProgress
            } else {
                eraTour.isRunning = false
                eraProgress = AppleUIEra.maxProgress
            }
        }
    }

    private func closeEraScrubber() {
        eraTour.isRunning = false
        showEraScrubber = false
        lab12TimeMachine.temporalVortexEnabled = false
        eraProgress = AppleUIEra.maxProgress
    }

    public func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if inspectorOverlay.isEnabled && !showCommandPalette && inspectorOverlay.handleAction(id: id, currentTheme: activeTheme) {
            lab15Blueprints.isInspectorEnabled = inspectorOverlay.isEnabled
            return
        }
        switch id {
        case "tab_resize": switchTab(.resizeDuel)
        case "tab_glass": switchTab(.liquidGlassMedia)
        case "tab_feed": switchTab(.virtualFeedPinch)
        case "tab_text": switchTab(.textImeAccessibility)
        case "tab_agent": switchTab(.idleAndAgent)
        case "agent_sub_xray":
            agentSubMode = .clickXRay
            lab10Living.subMode = .ghostClickXRay
        case "agent_sub_headless":
            agentSubMode = .headless
        case "tab_grid": switchTab(.collectionGrid)
        case "tab_motion": switchTab(.beyondCoreAnimation)
        case "tab_sheet": switchTab(.millionCellSheet)
        case "tab_zipper": switchTab(.zipperDiff)
        case "tab_living": switchTab(.livingTextXRay)
        case "tab_controls": switchTab(.macOSControls)
        case "tab_timemachine": switchTab(.timeMachine)
        case "tab_canvas": switchTab(.infiniteCanvas)
        case "tab_blueprints": switchTab(.blueprints)
        case "btn_cmd_palette":
            if showCommandPalette {
                dismissCommandPalette()
            } else {
                openCommandPalette()
            }
        case "btn_toggle_era":
            toggleEraScrubber()
        case "btn_era_tour":
            eraTour.toggle(currentEra: eraProgress)
        case "btn_era_close":
            closeEraScrubber()
        case "btn_era_0": eraTour.isRunning = false; eraProgress = 0.0; lab12TimeMachine.eraProgress = 0.0
        case "btn_era_1": eraTour.isRunning = false; eraProgress = 1.0; lab12TimeMachine.eraProgress = 1.0
        case "btn_era_2": eraTour.isRunning = false; eraProgress = 2.0; lab12TimeMachine.eraProgress = 2.0
        case "btn_era_3": eraTour.isRunning = false; eraProgress = 3.0; lab12TimeMachine.eraProgress = 3.0
        case "btn_era_4": eraTour.isRunning = false; eraProgress = 4.0; lab12TimeMachine.eraProgress = 4.0
        case "btn_era_5": eraTour.isRunning = false; eraProgress = 5.0; lab12TimeMachine.eraProgress = 5.0
        case "btn_toggle_theme":
            toggleAppearance()
        case "btn_toggle_hud", "btn_telemetry_pill":
            showTelemetryPopover.toggle()
            syncSwiftUITwin()
        case "btn_inspector_pill":
            inspectorOverlay.isEnabled.toggle()
            lab15Blueprints.isInspectorEnabled = inspectorOverlay.isEnabled
        case "btn_resize_torture":
            if !isResizeTortureRunning {
                startResizeTorture()
            } else {
                stopResizeTorture(restoreFrame: true)
            }
        case "btn_toggle_swiftui_duel":
            showSwiftUIDuel.toggle()
            syncSwiftUITwin()
        case "btn_toggle_grid_twin":
            if isSwiftUIGridScrollTestRunning { stopSwiftUIGridTest() }
            if isResizeTortureRunning && isResizeTortureSwiftUIOnly {
                stopResizeTorture(restoreFrame: true)
            }
            isResizeTortureSwiftUIOnly = false
            showSwiftUIGridTwin.toggle()
            swiftUIModel.swiftUIGridPausedForZeroKitTest = showSwiftUIGridTwin && isResizeTortureRunning && !isResizeTortureSwiftUIOnly
            syncSwiftUITwin()
        case "btn_grid_opt_scroll":
            gridTestScrollEnabled.toggle()
            if !gridTestScrollEnabled && !gridTestResizeEnabled {
                gridTestResizeEnabled = true
            }
        case "btn_grid_opt_resize":
            gridTestResizeEnabled.toggle()
            if !gridTestScrollEnabled && !gridTestResizeEnabled {
                gridTestScrollEnabled = true
            }
        case "btn_grid_start_test":
            let isZeroKitGridTestActive = isGridScrollTestRunning || (isResizeTortureRunning && !isResizeTortureSwiftUIOnly)
            if isZeroKitGridTestActive {
                stopGridScrollTest()
                stopResizeTorture(restoreFrame: true)
            } else {
                if isSwiftUIGridScrollTestRunning { stopSwiftUIGridTest() }
                if isResizeTortureRunning { stopResizeTorture(restoreFrame: true) }
                let runScroll = gridTestScrollEnabled || !gridTestResizeEnabled
                let runResize = gridTestResizeEnabled
                if runScroll { startGridScrollTest(allowSimultaneousResize: runResize) }
                if runResize && hostWindow != nil {
                    if showSwiftUIGridTwin {
                        // Pause SwiftUI's LazyVStack during ZeroKit live-resize so shared main-thread layout doesn't cap ZeroKit FPS
                        swiftUIModel.swiftUIGridPausedForZeroKitTest = true
                    }
                    startResizeTorture(allowSimultaneousScroll: runScroll, swiftUIOnly: false)
                }
            }
        case "btn_grid_scroll_test":
            if isGridScrollTestRunning {
                stopGridScrollTest()
            } else {
                if isSwiftUIGridScrollTestRunning { stopSwiftUIGridTest() }
                startGridScrollTest()
            }
        case "btn_lists_opt_scroll":
            listsTestScrollEnabled.toggle()
            if !listsTestScrollEnabled && !listsTestResizeEnabled {
                listsTestResizeEnabled = true
            }
        case "btn_lists_opt_resize":
            listsTestResizeEnabled.toggle()
            if !listsTestScrollEnabled && !listsTestResizeEnabled {
                listsTestScrollEnabled = true
            }
        case "lab3_auto_scrub":
            if isListsScrollTestRunning || isResizeTortureRunning {
                stopListsScrollTest()
                stopResizeTorture(restoreFrame: true)
            } else {
                let runScroll = listsTestScrollEnabled || !listsTestResizeEnabled
                let runResize = listsTestResizeEnabled
                if runScroll {
                    startListsScrollTest(allowSimultaneousResize: runResize)
                }
                if runResize {
                    startResizeTorture(allowSimultaneousScroll: runScroll)
                }
            }
        case "glass_cycle_scene", "glass_pill_badge":
            glassLabMode = .photo
            applyDesktopBackdropPreset()
            glassSceneIndex = (glassSceneIndex + 1) % 6
            syncSwiftUITwin()
        case "btn_glass_mode_photo":
            glassLabMode = .photo
            applyDesktopBackdropPreset()
            syncSwiftUITwin()
        case "btn_glass_mode_desktop":
            glassLabMode = .desktop
            glassBlindTest = false
            glassBlindRevealed = false
            glassBlindOutcomeText = nil
            applyDesktopBackdropPreset()
            syncSwiftUITwin()
        case "btn_glass_mode_luma":
            glassLabMode = .lumaVibrancy
            glassBlindTest = false
            glassBlindRevealed = false
            glassBlindOutcomeText = nil
            applyDesktopBackdropPreset()
            syncSwiftUITwin()
        case "btn_toggle_desktop_backend":
            desktopGlassUsesCABackdrop.toggle()
            applyDesktopBackdropPreset()
        case "btn_luma_demo_source":
            lumaDemoAutoSweep.toggle()
            lumaFeedManualScroll = false
            lumaSweepPhase = 0
            lumaFeedScroll.snapTo(0)
            applyDesktopBackdropPreset()
        case "btn_luma_demo_intensity":
            lumaDemoExaggerated.toggle()
            applyDesktopBackdropPreset()
        case "luma_hero_pill":
            lumaHeroPillClicks += 1
        case "btn_toggle_glass_blind":
            guard #available(macOS 26.0, *) else { break }
            if !glassBlindTest || glassBlindRevealed {
                glassBlindTest = true
                glassBlindRevealed = false
                glassBlindSwapped = Bool.random()
                glassBlindOutcomeText = nil
                glassCardOffset = .zero
            } else {
                glassBlindRevealed = true
                let appleLetter = glassBlindSwapped ? "A" : "B"
                glassBlindOutcomeText = "Revealed — Surface \(appleLetter) is Apple macOS Liquid Glass."
            }
            syncSwiftUITwin()
        case "glass_blind_pick_zerokit":
            handleBlindTestPick(pickedApple: false)
        case "glass_pill_reset":
            glassCardOffset = .zero
        case "btn_cycle_desktop_glass":
            switch glassLabMode {
            case .photo:
                glassLabMode = .desktop
                desktopGlassUsesCABackdrop = false
            case .desktop:
                glassLabMode = .lumaVibrancy
            case .lumaVibrancy:
                glassLabMode = .photo
            }
            if glassLabMode != .photo {
                glassBlindTest = false
                glassBlindRevealed = false
                glassBlindOutcomeText = nil
            }
            applyDesktopBackdropPreset()
            syncSwiftUITwin()
        case "btn_cycle_ca_blur":
            caBackdropBlurRadius = caBackdropBlurRadius >= 40 ? 12 : (caBackdropBlurRadius >= 24 ? 42 : 26)
            applyDesktopBackdropPreset()
        case "btn_toggle_tracks_luma":
            tracksBehindWindowLumaEnabled.toggle()
            applyDesktopBackdropPreset()
        case "btn_toggle_video", "glass_pill_play":
            isVideoPlaying.toggle()
        case "btn_toggle_glass_ab":
            showNativeGlassAB.toggle()
            syncSwiftUITwin()
        case "glass_pill_strength":
            glassStrength = glassStrength > 0.5 ? 0.35 : 1.0
        case "btn_toggle_feed_twin":
            showSwiftUIFeedTwin.toggle()
            syncSwiftUITwin()
        case "lab4_main_editor", "lab4_search_field", "cmd_palette_input":
            if focusedEditorID != id {
                unmarkOutgoingTextEditors()
            }
            focusedEditorID = id
            if let ctx = editorContexts[id], let atlas = canvasView?.compositor.atlas {
                let padY: CGFloat = ctx.multiline ? 10 : max(6, (ctx.rectPt.height - ctx.layout.fontSizePt * 1.35) * 0.5)
                let curScroll = readActiveTextEditor()
                let localPt = CGPoint(
                    x: pointPt.x - ctx.rectPt.minX - 12 + CGFloat(curScroll?.scrollX ?? 0),
                    y: pointPt.y - ctx.rectPt.minY - padY + CGFloat(curScroll?.scrollY ?? 0)
                )
                let off = ctx.layout.utf16Offset(atLocalPoint: localPt, atlas: atlas)
                mutateActiveTextEditor { ed in
                    if clickCount >= 3 {
                        ed.selectLine(atUTF16: off, layout: ctx.layout)
                    } else if clickCount == 2 {
                        ed.selectWord(atUTF16: off)
                    } else if modifiers.contains(.shift) {
                        let anchor = ed.selectionAnchorUTF16
                        ed.setSelection(utf16Range: min(anchor, off)..<max(anchor, off), anchor: anchor)
                    } else {
                        ed.setSelection(utf16Range: off..<off, anchor: off)
                    }
                }
            }
        case "btn_insert_cjk":
            focusedEditorID = "lab4_main_editor"
            mainEditor.insertText("\n• ライブ追加: ゼロキット 120Hz Metal UI ✨")
        case "btn_insert_arabic":
            focusedEditorID = "lab4_main_editor"
            mainEditor.insertText("\n• نص عربي مباشر: أداء فائق على معالج أبل")
        case "btn_insert_emoji":
            focusedEditorID = "lab4_main_editor"
            mainEditor.insertText(" 🚀✨⚡️🎨")
        case "btn_editor_undo": _ = mainEditor.undo()
        case "btn_editor_redo": _ = mainEditor.redo()
        case "btn_agent_snapshot":
            runAgentHeadlessSnapshot()
        case "cmd_palette_scrim":
            dismissCommandPalette()
        case "cmd_palette_card", "top_glass_bar_bg", "top_glass_nav_bg", "top_glass_util_bg":
            break
        case "cmd_tab_0": dismissCommandPalette(); switchTab(.resizeDuel)
        case "cmd_tab_1": dismissCommandPalette(); switchTab(.liquidGlassMedia)
        case "cmd_tab_2": dismissCommandPalette(); switchTab(.virtualFeedPinch)
        case "cmd_tab_3": dismissCommandPalette(); switchTab(.textImeAccessibility)
        case "cmd_tab_4": dismissCommandPalette(); agentSubMode = .headless; switchTab(.idleAndAgent)
        case "cmd_tab_5": dismissCommandPalette(); switchTab(.collectionGrid)
        case "cmd_tab_6": dismissCommandPalette(); switchTab(.beyondCoreAnimation)
        case "cmd_tab_7": dismissCommandPalette(); switchTab(.millionCellSheet)
        case "cmd_tab_8": dismissCommandPalette(); switchTab(.zipperDiff)
        case "cmd_tab_9": dismissCommandPalette(); agentSubMode = .clickXRay; switchTab(.idleAndAgent)
        case "cmd_tab_10": dismissCommandPalette(); switchTab(.macOSControls)
        case "cmd_tab_11": dismissCommandPalette(); switchTab(.timeMachine)
        case "cmd_tab_12": dismissCommandPalette(); switchTab(.infiniteCanvas)
        case "cmd_tab_13": dismissCommandPalette(); switchTab(.blueprints)
        case "cmd_inspector":
            dismissCommandPalette()
            inspectorOverlay.isEnabled.toggle()
            lab15Blueprints.isInspectorEnabled = inspectorOverlay.isEnabled
        case let cmdID where cmdID.hasPrefix("cmd_zk_theme_"):
            let tid = String(cmdID.dropFirst("cmd_zk_theme_".count))
            dismissCommandPalette()
            if let preset = Theme.allPresets.first(where: { $0.id == tid }) {
                activeTheme = preset
            }
        case "cmd_resize_test":
            dismissCommandPalette()
            if !isResizeTortureRunning { startResizeTorture() } else { stopResizeTorture(restoreFrame: true) }
        case "cmd_era":
            dismissCommandPalette()
            toggleEraScrubber(forceOpen: true)
        case "cmd_theme":
            dismissCommandPalette()
            toggleAppearance()
        case "cmd_hud":
            dismissCommandPalette()
            showTelemetryPopover.toggle()
            syncSwiftUITwin()
        case "outer_win_close", "outer_win_mini", "outer_win_zoom":
            if windowShatter.phase == .shattered {
                pendingWindowActionAfterReform = id
                triggerWindowReform()
                return
            }
            if id == "outer_win_close" {
                // `performClose(nil)` silently no-ops on macOS when `standardWindowButton(.closeButton)` is hidden;
                // invoke the delegate check and `close()` directly so custom Metal stoplights always close cleanly!
                if let win = hostWindow, win.delegate?.windowShouldClose?(win) ?? true {
                    win.close()
                }
            } else if id == "outer_win_mini" {
                hostWindow?.miniaturize(nil)
            } else {
                hostWindow?.zoom(nil)
            }
            return
        case "lab7_toggle_shatter_window":
            if windowShatter.phase == .shattered {
                triggerWindowReform()
            } else if windowShatter.phase == .intact {
                if let cb = onWindowShatterChanged {
                    cb(true)
                } else {
                    let vp = canvasView?.bounds.size ?? CGSize(width: 1280, height: 820)
                    beginWindowShatter(windowOriginPt: .zero, windowSizePt: vp, canvasSizePt: vp)
                }
            }
            return
        default:
            if lab3Markdown.handleAction(id: id) {
                syncSwiftUITwin()
                return
            }
            if lab6Grid.handleAction(id: id) {
                if lab6Grid.viewMode != .gallery {
                    lab6Grid.magnification.reset()
                    if isGridScrollTestRunning { stopGridScrollTest() }
                    if isSwiftUIGridScrollTestRunning { stopSwiftUIGridTest() }
                    if isResizeTortureRunning { stopResizeTorture(restoreFrame: true) }
                    isResizeTortureSwiftUIOnly = false
                    swiftUIModel.swiftUIGridPausedForZeroKitTest = false
                }
                syncSwiftUITwin()
                return
            }
            if windowShatter.isActive, id.hasPrefix("lab7_mode_") {
                let raw = String(id.dropFirst("lab7_mode_".count))
                if let m = BeyondCoreAnimationLab.Mode(rawValue: raw), m != .shardDissolve {
                    pendingMotionModeAfterReform = m
                    pendingTabAfterReform = nil
                    if windowShatter.phase == .shattered {
                        triggerWindowReform()
                    }
                    return
                }
            }
            if lab7Motion.handleAction(id: id) { return }
            if lab8Sheet.handleAction(id: id) { return }
            if isCalendarActive && lab13Calendar.handleAction(id: id) { return }
            if lab9Zipper.handleAction(id: id) { return }
            if lab10Living.handleAction(id: id) { return }
            if activeTab == .infiniteCanvas && lab14Canvas.handleAction(id: id) {
                if id == "wb_toggle_gpu", lab14Canvas.gpuBackdropEnabled, let dev = canvasView?.compositor.device {
                    _ = canvasGPUWave.warmUp(device: dev)
                }
                return
            }
            if activeTab == .blueprints && lab15Blueprints.handleAction(id: id, modifiers: modifiers) {
                return
            }
            if activeTab == .macOSControls && lab11Controls.handleAction(id: id) {
                return
            }
            if activeTab == .timeMachine, lab12TimeMachine.handleAction(id: id, clickCount: clickCount) {
                if id == "tm_toggle_vortex" || id == "tm_dd_sync_style" {
                    showEraScrubber = lab12TimeMachine.temporalVortexEnabled
                    if lab12TimeMachine.temporalVortexEnabled {
                        if lab12TimeMachine.eraProgress >= AppleUIEra.identityThreshold && !lab12TimeMachine.eraTour.isRunning {
                            lab12TimeMachine.eraTour.toggle(currentEra: lab12TimeMachine.eraProgress)
                        }
                        eraProgress = lab12TimeMachine.eraProgress
                    } else {
                        eraProgress = AppleUIEra.maxProgress
                    }
                } else if lab12TimeMachine.temporalVortexEnabled || showEraScrubber {
                    eraProgress = lab12TimeMachine.eraProgress
                }
                return
            }
        }
    }

    private func applyScrollbarOffset(id: String, offset: Float) {
        let clamped = max(0, offset)
        switch id {
        case "sb_lab1_duel": duelScroll.snapTo(clamped)
        case "sb_lab4_main_editor":
            if let ctx = editorContexts["lab4_main_editor"] {
                let maxY = max(0, ctx.layout.totalHeightPt - max(20, Float(ctx.rectPt.height) - 20))
                mainEditor.scrollY = max(0, min(maxY, clamped))
            }
        case "sb_lab5_json": agentJsonScroll.snapTo(clamped)
        case "sb_lab6_grid": lab6Grid.scroll.snapTo(clamped)
        case "sb_lab8_y": lab8Sheet.scrollY.snapTo(clamped)
        case "sb_lab8_x": lab8Sheet.scrollX.snapTo(clamped)
        case "sb_lab13_y": lab13Calendar.scrollY.snapTo(clamped)
        case "sb_lab13_x": lab13Calendar.scrollX.snapTo(clamped)
        case "sb_lab9_zipper": lab9Zipper.scroll.snapTo(clamped)
        case "sb_lab11_controls": lab11Controls.scroll.snapTo(clamped)
        default: break
        }
    }

    public func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        if inspectorOverlay.isEnabled && !showCommandPalette,
           let hit = canvasView?.lastScene?.hitTest(pointPt: pointPt),
           hit.id.hasPrefix("zk_insp_") {
            // Let ZeroKitCanvasView route clicks on the Inspector HUD straight to handleAction without mutating underlying labs
            return false
        }
        if windowShatter.phase == .shattered {
            // Unify drag capture & short-click target via scene hitTest: if a non-body UI overlay (e.g. Command Palette / popover)
            // won hitTest, do NOT fall through to grab a fallen pill behind it!
            if let hit = canvasView?.lastScene?.hitTest(pointPt: pointPt) {
                guard let mappedBody = windowShatter.bodyID(forHitID: hit.id) else {
                    pendingShatterClickHitID = nil
                    return false
                }
                if windowShatter.handlePointerDown(pointPt: pointPt, preferredBodyID: mappedBody) {
                    pendingShatterClickHitID = hit.id
                    pendingShatterClickModifiers = modifiers
                    pendingShatterClickCount = clickCount
                    return true
                }
                pendingShatterClickHitID = nil
                return false
            }
            if windowShatter.handlePointerDown(pointPt: pointPt, preferredBodyID: nil) {
                pendingShatterClickHitID = nil
                pendingShatterClickModifiers = modifiers
                pendingShatterClickCount = clickCount
                return true
            }
            pendingShatterClickHitID = nil
            return false
        }
        if showEraScrubber && eraTrackRect.width > 10 && eraTrackRect.insetBy(dx: -12, dy: -11).contains(pointPt) {
            eraTour.isRunning = false
            isDraggingEraScrubber = true
            let frac = max(0, min(1, Float((pointPt.x - eraTrackRect.minX) / eraTrackRect.width)))
            eraProgress = AppleUIEra.snappedProgress(frac * AppleUIEra.maxProgress)
            return true
        }
        if showEraScrubber && eraBarRect.contains(pointPt) {
            return false // Let Tour, Close, and Year tick HitRegions above the active lab win cleanly!
        }
        if showCommandPalette {
            if let ctx = editorContexts["cmd_palette_input"], ctx.rectPt.contains(pointPt), let atlas = canvasView?.compositor.atlas {
                draggingEditorID = "cmd_palette_input"
                let localPt = CGPoint(x: pointPt.x - ctx.rectPt.minX - 8 + CGFloat(commandEditor.scrollX), y: 4)
                let off = ctx.layout.utf16Offset(atLocalPoint: localPt, atlas: atlas)
                if clickCount >= 2 {
                    commandEditor.selectWord(atUTF16: off)
                } else {
                    commandEditor.setSelection(utf16Range: off..<off, anchor: off)
                }
                return true
            }
            return false
        }
        // Top Liquid Glass tab bar press + drag-to-scrub (macOS 27 LiftLayer gliding droplet)
        if !showTelemetryPopover,
           !windowShatter.isActive,
           eraProgress >= 4.5,
           !lastTopNavRect.isEmpty,
           lastTopTabRects.count == lastTopNavTabs.count,
           lastTopNavRect.contains(pointPt) {
            var hitIdx: Int? = nil
            for (i, r) in lastTopTabRects.enumerated() where r.contains(pointPt) {
                hitIdx = i
                break
            }
            if let idx = hitIdx {
                isScrubbingTopTabs = true
                isDraggingTopTabScrub = false
                topTabBeforeScrub = activeTab
                topTabScrubPressedTab = lastTopNavTabs[idx]
                topTabScrubStartPt = pointPt
                topTabScrubCenterX = nil
                topTabScrubOverscrollPt = 0
                topTabScrubLastX = pointPt.x
                topTabScrubLastTime = ProcessInfo.processInfo.systemUptime
                topTabScrubVelocity = 0
                return true
            }
        }
        // Universal 120Hz draggable scrollbar knob hit-testing (checked BEFORE cards/cells/text!)
        if let sbs = canvasView?.lastScene?.scrollbars {
            for (id, geom) in sbs {
                if geom.hitRectPt.contains(pointPt) {
                    if geom.isHorizontal {
                        let grab: CGFloat
                        if geom.thumbRectPt.insetBy(dx: -4, dy: -6).contains(pointPt) {
                            grab = pointPt.x - geom.thumbRectPt.minX
                        } else {
                            grab = geom.thumbRectPt.width * 0.5
                            let travel = max(1, geom.trackRectPt.width - geom.thumbRectPt.width)
                            let frac = max(0, min(1, Float((pointPt.x - grab - geom.trackRectPt.minX) / travel)))
                            applyScrollbarOffset(id: id, offset: frac * geom.maxOffset)
                        }
                        activeScrollbarDrag = (id: id, grabOffset: grab, geom: geom)
                    } else {
                        let grab: CGFloat
                        if geom.thumbRectPt.insetBy(dx: -6, dy: -4).contains(pointPt) {
                            grab = pointPt.y - geom.thumbRectPt.minY
                        } else {
                            grab = geom.thumbRectPt.height * 0.5
                            let travel = max(1, geom.trackRectPt.height - geom.thumbRectPt.height)
                            let frac = max(0, min(1, Float((pointPt.y - grab - geom.trackRectPt.minY) / travel)))
                            applyScrollbarOffset(id: id, offset: frac * geom.maxOffset)
                        }
                        activeScrollbarDrag = (id: id, grabOffset: grab, geom: geom)
                    }
                    return true
                }
            }
        }
        // Support click-drag text selection inside Lab 4 pure-Metal editors
        if activeTab == .textImeAccessibility, let atlas = canvasView?.compositor.atlas {
            for id in ["lab4_main_editor", "lab4_search_field"] {
                if let ctx = editorContexts[id], ctx.rectPt.contains(pointPt) {
                    if focusedEditorID != id {
                        unmarkOutgoingTextEditors()
                    }
                    focusedEditorID = id
                    draggingEditorID = id
                    let padY: CGFloat = ctx.multiline ? 10 : max(6, (ctx.rectPt.height - ctx.layout.fontSizePt * 1.35) * 0.5)
                    let curScroll = readActiveTextEditor()
                    let localPt = CGPoint(
                        x: pointPt.x - ctx.rectPt.minX - 12 + CGFloat(curScroll?.scrollX ?? 0),
                        y: pointPt.y - ctx.rectPt.minY - padY + CGFloat(curScroll?.scrollY ?? 0)
                    )
                    let off = ctx.layout.utf16Offset(atLocalPoint: localPt, atlas: atlas)
                    mutateActiveTextEditor { ed in
                        if clickCount >= 3 {
                            ed.selectLine(atUTF16: off, layout: ctx.layout)
                        } else if clickCount == 2 {
                            ed.selectWord(atUTF16: off)
                        } else if modifiers.contains(.shift) {
                            let anchor = ed.selectionAnchorUTF16
                            ed.setSelection(utf16Range: min(anchor, off)..<max(anchor, off), anchor: anchor)
                        } else {
                            ed.setSelection(utf16Range: off..<off, anchor: off)
                        }
                    }
                    return true
                }
            }
        }
        switch activeTab {
        case .liquidGlassMedia:
            // Give embedded glass buttons priority over card dragging!
            if let hit = canvasView?.lastScene?.hitTest(pointPt: pointPt),
               (hit.role == .button || hit.role == .toggle || hit.role == .tab) {
                return false
            }
            if !(glassBlindTest && !glassBlindRevealed) && lastGlassCardRect.contains(pointPt) {
                isDraggingGlassCard = true
                glassCardDragStartPt = pointPt
                glassCardDragStartOffset = glassCardOffset
                return true
            }
            return false
        case .virtualFeedPinch:
            return lab3Markdown.handlePointerDown(pointPt: pointPt, clickCount: clickCount)
        case .collectionGrid:
            if lab6Grid.viewMode == .millionCells {
                return lab8Sheet.handlePointerDown(pointPt: pointPt, clickCount: clickCount)
            }
            if lab6Grid.viewMode == .calendar {
                return lab13Calendar.handlePointerDown(pointPt: pointPt)
            }
            let handled = lab6Grid.handlePointerDown(pointPt: pointPt)
            if handled { syncSwiftUITwin() }
            return handled
        case .beyondCoreAnimation:
            if lab7Motion.mode == .reflow {
                return lab10Living.handlePointerDown(pointPt: pointPt, clickCount: clickCount, atlas: canvasView?.compositor.atlas)
            }
            return lab7Motion.handlePointerDown(pointPt: pointPt)
        case .millionCellSheet:
            return lab8Sheet.handlePointerDown(pointPt: pointPt, clickCount: clickCount)
        case .zipperDiff:
            return lab9Zipper.handlePointerDown(pointPt: pointPt)
        case .livingTextXRay:
            return lab10Living.handlePointerDown(pointPt: pointPt, clickCount: clickCount, atlas: canvasView?.compositor.atlas)
        case .macOSControls:
            return lab11Controls.handlePointerDown(
                pointPt: pointPt,
                scene: canvasView?.lastScene,
                clickCount: clickCount,
                modifiers: modifiers,
                atlas: canvasView?.compositor.atlas
            )
        case .timeMachine:
            let hit = canvasView?.lastScene?.hitTest(pointPt: pointPt)?.id
            let handled = lab12TimeMachine.handlePointerDown(at: pointPt, hitID: hit, clickCount: clickCount)
            if handled && (lab12TimeMachine.temporalVortexEnabled || showEraScrubber) {
                eraProgress = lab12TimeMachine.eraProgress
            }
            return handled
        case .infiniteCanvas:
            return lab14Canvas.handlePointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers)
        case .blueprints:
            if lab15Blueprints.active == .controls {
                return lab11Controls.handlePointerDown(
                    pointPt: pointPt,
                    scene: canvasView?.lastScene,
                    clickCount: clickCount,
                    modifiers: modifiers,
                    atlas: canvasView?.compositor.atlas
                )
            }
            return lab15Blueprints.handlePointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers)
        default:
            return false
        }
    }

    public func handlePointerDrag(pointPt: CGPoint) {
        if windowShatter.phase == .shattered {
            if windowShatter.handlePointerDrag(pointPt: pointPt) { return }
        }
        if isDraggingEraScrubber && eraTrackRect.width > 10 {
            let frac = max(0, min(1, Float((pointPt.x - eraTrackRect.minX) / eraTrackRect.width)))
            eraProgress = AppleUIEra.snappedProgress(frac * AppleUIEra.maxProgress)
            if lab12TimeMachine.temporalVortexEnabled {
                lab12TimeMachine.eraProgress = eraProgress
            }
            return
        }
        if isScrubbingTopTabs && pointPt.x.isFinite && lastTopTabRects.count == lastTopNavTabs.count && !lastTopTabRects.isEmpty {
            if !isDraggingTopTabScrub && abs(pointPt.x - topTabScrubStartPt.x) >= 3.0 {
                isDraggingTopTabScrub = true
            }
            let now = ProcessInfo.processInfo.systemUptime
            let dt = max(0.004, now - topTabScrubLastTime)
            let instVel = Float((pointPt.x - topTabScrubLastX) / CGFloat(dt))
            let clampedVel = max(-2400, min(2400, instVel.isFinite ? instVel : 0))
            topTabScrubVelocity = topTabScrubVelocity * 0.45 + clampedVel * 0.55
            topTabScrubLastX = pointPt.x
            topTabScrubLastTime = now
            if isDraggingTopTabScrub {
                let minCenter = lastTopTabRects.map(\.midX).min() ?? lastTopNavRect.minX
                let maxCenter = lastTopTabRects.map(\.midX).max() ?? lastTopNavRect.maxX
                let clampedCenter: CGFloat
                if pointPt.x < minCenter {
                    topTabScrubOverscrollPt = -10.0 * (1.0 - exp(-(minCenter - pointPt.x) / 28.0))
                    clampedCenter = minCenter
                } else if pointPt.x > maxCenter {
                    topTabScrubOverscrollPt = 10.0 * (1.0 - exp(-(pointPt.x - maxCenter) / 28.0))
                    clampedCenter = maxCenter
                } else {
                    topTabScrubOverscrollPt = 0
                    clampedCenter = pointPt.x
                }
                topTabScrubCenterX = clampedCenter + topTabScrubOverscrollPt
                var bestIdx = 0
                var bestDist = CGFloat.greatestFiniteMagnitude
                for (i, r) in lastTopTabRects.enumerated() {
                    let d = abs(pointPt.x - r.midX)
                    if d < bestDist { bestDist = d; bestIdx = i }
                }
                let targetTab = lastTopNavTabs[bestIdx]
                if activeTab != targetTab {
                    let savedScrub = isScrubbingTopTabs
                    let savedDrag = isDraggingTopTabScrub
                    let savedCenter = topTabScrubCenterX
                    let savedBefore = topTabBeforeScrub
                    let savedPressed = topTabScrubPressedTab
                    let savedStart = topTabScrubStartPt
                    let savedLastX = topTabScrubLastX
                    let savedLastT = topTabScrubLastTime
                    let savedVel = topTabScrubVelocity
                    let savedOver = topTabScrubOverscrollPt
                    switchTab(targetTab)
                    isScrubbingTopTabs = savedScrub
                    isDraggingTopTabScrub = savedDrag
                    topTabScrubCenterX = savedCenter
                    topTabBeforeScrub = savedBefore
                    topTabScrubPressedTab = savedPressed
                    topTabScrubStartPt = savedStart
                    topTabScrubLastX = savedLastX
                    topTabScrubLastTime = savedLastT
                    topTabScrubVelocity = savedVel
                    topTabScrubOverscrollPt = savedOver
                }
            }
            return
        }
        if isDraggingGlassCard {
            glassCardOffset = CGPoint(
                x: glassCardDragStartOffset.x + (pointPt.x - glassCardDragStartPt.x),
                y: glassCardDragStartOffset.y + (pointPt.y - glassCardDragStartPt.y)
            )
            return
        }
        if let sb = activeScrollbarDrag {
            if sb.geom.isHorizontal {
                let travel = max(1, sb.geom.trackRectPt.width - sb.geom.thumbRectPt.width)
                let frac = max(0, min(1, Float((pointPt.x - sb.grabOffset - sb.geom.trackRectPt.minX) / travel)))
                applyScrollbarOffset(id: sb.id, offset: frac * sb.geom.maxOffset)
            } else {
                let travel = max(1, sb.geom.trackRectPt.height - sb.geom.thumbRectPt.height)
                let frac = max(0, min(1, Float((pointPt.y - sb.grabOffset - sb.geom.trackRectPt.minY) / travel)))
                applyScrollbarOffset(id: sb.id, offset: frac * sb.geom.maxOffset)
            }
            return
        }
        if let dragID = draggingEditorID, let ctx = editorContexts[dragID], let atlas = canvasView?.compositor.atlas {
            let padY: CGFloat = ctx.multiline ? 10 : max(6, (ctx.rectPt.height - ctx.layout.fontSizePt * 1.35) * 0.5)
            let curScroll = readActiveTextEditor()
            let localPt = CGPoint(
                x: pointPt.x - ctx.rectPt.minX - 12 + CGFloat(curScroll?.scrollX ?? 0),
                y: pointPt.y - ctx.rectPt.minY - padY + CGFloat(curScroll?.scrollY ?? 0)
            )
            let off = ctx.layout.utf16Offset(atLocalPoint: localPt, atlas: atlas)
            mutateActiveTextEditor { ed in
                let anchor = ed.selectionAnchorUTF16
                ed.setSelection(utf16Range: min(anchor, off)..<max(anchor, off), anchor: anchor)
            }
            return
        }
        switch activeTab {
        case .virtualFeedPinch: lab3Markdown.handlePointerDrag(pointPt: pointPt)
        case .collectionGrid:
            if lab6Grid.viewMode == .gallery {
                lab6Grid.handlePointerDrag(pointPt: pointPt)
                if swiftUIModel.gridThumbnailSizeNorm != lab6Grid.thumbnailSizeNorm {
                    swiftUIModel.gridThumbnailSizeNorm = lab6Grid.thumbnailSizeNorm
                }
            } else if lab6Grid.viewMode == .calendar {
                lab13Calendar.handlePointerDrag(pointPt: pointPt)
            }
        case .beyondCoreAnimation:
            if lab7Motion.mode == .reflow { lab10Living.handlePointerDrag(pointPt: pointPt, atlas: canvasView?.compositor.atlas) }
            else { lab7Motion.handlePointerDrag(pointPt: pointPt) }
        case .zipperDiff: lab9Zipper.handlePointerDrag(pointPt: pointPt)
        case .livingTextXRay: lab10Living.handlePointerDrag(pointPt: pointPt, atlas: canvasView?.compositor.atlas)
        case .macOSControls: lab11Controls.handlePointerDrag(pointPt: pointPt, scene: canvasView?.lastScene, atlas: canvasView?.compositor.atlas)
        case .timeMachine:
            _ = lab12TimeMachine.handlePointerDragged(to: pointPt, scene: canvasView?.lastScene)
            if lab12TimeMachine.temporalVortexEnabled || showEraScrubber {
                eraProgress = lab12TimeMachine.eraProgress
            }
        case .infiniteCanvas:
            lab14Canvas.handlePointerDrag(to: pointPt)
        case .blueprints:
            if lab15Blueprints.active == .controls {
                lab11Controls.handlePointerDrag(pointPt: pointPt, scene: canvasView?.lastScene, atlas: canvasView?.compositor.atlas)
            } else {
                lab15Blueprints.handlePointerDrag(to: pointPt)
            }
        default: break
        }
    }

    public func handlePointerUp(pointPt: CGPoint) {
        if windowShatter.phase == .shattered {
            let wasDrag = windowShatter.handlePointerUp()
            let origHitID = pendingShatterClickHitID
            pendingShatterClickHitID = nil
            if !wasDrag {
                let targetID = origHitID ?? canvasView?.lastScene?.hitTest(pointPt: pointPt)?.id
                if let tid = targetID {
                    handleAction(id: tid, pointPt: pointPt, modifiers: pendingShatterClickModifiers, clickCount: pendingShatterClickCount)
                }
            }
            return
        }
        if isScrubbingTopTabs {
            let wasDragging = isDraggingTopTabScrub
            let tapTab = topTabScrubPressedTab
            let releasedCenterX = topTabScrubCenterX
            isScrubbingTopTabs = false
            isDraggingTopTabScrub = false
            topTabScrubCenterX = nil
            topTabScrubOverscrollPt = 0
            topTabScrubVelocity = 0
            topTabScrubPressedTab = nil
            topTabBeforeScrub = nil
            if wasDragging, let cx = releasedCenterX, !lastTopNavRect.isEmpty {
                let relX = Float(cx - CGFloat(tabPillW.position) * 0.5 - lastTopNavRect.minX)
                if relX.isFinite {
                    tabPillX.snap(to: relX)
                }
            }
            if !wasDragging, let tapTab,
               let idx = lastTopNavTabs.firstIndex(of: tapTab),
               lastTopTabRects.indices.contains(idx),
               lastTopTabRects[idx].insetBy(dx: -6, dy: -8).contains(pointPt) {
                if activeTab != tapTab {
                    switchTab(tapTab)
                }
            }
            return
        }
        isDraggingEraScrubber = false
        isDraggingGlassCard = false
        activeScrollbarDrag = nil
        draggingEditorID = nil
        switch activeTab {
        case .virtualFeedPinch: lab3Markdown.handlePointerUp()
        case .collectionGrid:
            if lab6Grid.viewMode == .gallery { lab6Grid.handlePointerUp() }
            else if lab6Grid.viewMode == .calendar { lab13Calendar.handlePointerUp() }
        case .beyondCoreAnimation:
            if lab7Motion.mode == .reflow { lab10Living.handlePointerUp() }
            else { lab7Motion.handlePointerUp() }
        case .zipperDiff: lab9Zipper.handlePointerUp()
        case .livingTextXRay: lab10Living.handlePointerUp()
        case .macOSControls: lab11Controls.handlePointerUp(pointPt: pointPt, scene: canvasView?.lastScene)
        case .timeMachine: _ = lab12TimeMachine.handlePointerUp(pointPt: pointPt, scene: canvasView?.lastScene)
        case .infiniteCanvas: lab14Canvas.handlePointerUp()
        case .blueprints:
            if lab15Blueprints.active == .controls {
                lab11Controls.handlePointerUp(pointPt: pointPt, scene: canvasView?.lastScene)
            } else {
                lab15Blueprints.handlePointerUp()
            }
        default: break
        }
    }

    public func handleSliderStep(actionID: String, delta: Int) {
        if activeTab == .blueprints && !showCommandPalette {
            _ = lab15Blueprints.handleSliderStep(actionID: actionID, delta: delta)
        } else if activeTab == .macOSControls && !showCommandPalette {
            _ = lab11Controls.handleSliderStep(actionID: actionID, delta: delta)
        }
    }

    public func runAgentHeadlessSnapshot() {
        guard let cv = canvasView else { return }
        let t0 = CACurrentMediaTime()
        if let snap = try? cv.captureHeadlessSnapshot() {
            lastAgentSnapshotMs = (CACurrentMediaTime() - t0) * 1000.0
            lastAgentSnapshotGpuMs = snap.metrics.gpuExecMs
            lastAgentSnapshotSize = "\(snap.image.width)×\(snap.image.height)px Display P3"
            lastAgentSnapshotJSON = snap.scene.dumpSceneJSON()
            agentSnapshotCount += 1
        }
    }

    public func didCommitFrame(totalAppWorkMs: Double, cpuEncodeMs: Double, gpuExecMs: Double?) {
        if isCalendarActive && lab13Calendar.isStressTestRunning {
            lab13Calendar.recordStressFrame(cpuMs: totalAppWorkMs, gpuMs: gpuExecMs)
        }
    }

    public func handleHover(id: String?, pointerPt: CGPoint?) {
        if showCommandPalette, let hid = id {
            let shown = filteredPaletteCommands()
            if let matchIdx = shown.firstIndex(where: { $0.id == hid }) {
                commandPaletteSelectedIndex = matchIdx
            }
            return
        }
        switch activeTab {
        case .resizeDuel:
            duelHover.update(hoveredID: id, pointerPt: pointerPt, cardRects: duelCardRects)
        case .liquidGlassMedia:
            glassHover.update(hoveredID: id, pointerPt: pointerPt, cardRects: glassCardRects)
        case .collectionGrid:
            lab6Grid.handleHover(id: id, pointerPt: pointerPt)
        case .beyondCoreAnimation:
            lab7Motion.handleHover(pointerPt: pointerPt)
        case .infiniteCanvas:
            lab14Canvas.handleHover(at: pointerPt)
        case .blueprints:
            if lab15Blueprints.active == .stamps {
                lab15Blueprints.stamps.updatePointer(pointerPt)
                canvasView?.requestRender()
            }
        default:
            break
        }
    }

    public func cancelActiveGestures() {
        windowShatter.cancelGrab()
        pendingShatterClickHitID = nil
        isDraggingGlassCard = false
        activeScrollbarDrag = nil
        draggingEditorID = nil
        isDraggingEraScrubber = false
        let topTabRollback = isScrubbingTopTabs ? topTabBeforeScrub : nil
        let releasedTopCenterX = isDraggingTopTabScrub ? topTabScrubCenterX : nil
        isScrubbingTopTabs = false
        isDraggingTopTabScrub = false
        topTabScrubCenterX = nil
        topTabScrubOverscrollPt = 0
        topTabScrubVelocity = 0
        topTabScrubPressedTab = nil
        topTabBeforeScrub = nil
        if let cx = releasedTopCenterX, !lastTopNavRect.isEmpty {
            let relX = Float(cx - CGFloat(tabPillW.position) * 0.5 - lastTopNavRect.minX)
            if relX.isFinite {
                tabPillX.snap(to: relX)
            }
        }
        if let rollback = topTabRollback, activeTab != rollback {
            switchTab(rollback)
        }
        lab3Markdown.handlePointerUp()
        lab6Grid.handlePointerUp()
        lab7Motion.cancelLiveDrag()
        lab9Zipper.handlePointerUp()
        lab10Living.handlePointerUp()
        lab12TimeMachine.cancelLiveDrag()
        _ = lab12TimeMachine.handlePointerUp() // Ends window and era-scrubber drags, which have nothing to roll back
        lab13Calendar.handlePointerUp()
        lab14Canvas.cancelPointerGesture()
        lab15Blueprints.cancelActiveGestures()
    }

    public func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
        guard !showCommandPalette else { return }
        let effPhase: NSEvent.Phase = isPrecise ? phase : []
        let effMom: NSEvent.Phase = isPrecise ? momentumPhase : []
        let ts = ScrollAxisState.activeEventTimestamp ?? ProcessInfo.processInfo.systemUptime
        let isTouchMayBegin = effPhase == .mayBegin
        let isTouchActive = effPhase == .began || effPhase == .changed
        let isTouchEnded = effPhase == .ended || effPhase == .cancelled
        let isMomentum = effMom == .began || effMom == .changed
        let isMomentumEnded = effMom == .ended || effMom == .cancelled
        let isDiscrete = (effPhase == [] && effMom == [])
        switch activeTab {
        case .resizeDuel:
            duelScroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .liquidGlassMedia:
            if glassLabMode == .lumaVibrancy && lumaDemoAutoSweep {
                lumaFeedManualScroll = true
                lumaFeedScroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
            }
        case .virtualFeedPinch:
            if lab3Markdown.listMode == .stream {
                lab3Markdown.streamingTranscript.handleVerticalScrollInput(
                    deltaY: deltaY,
                    isTouchMayBegin: isTouchMayBegin,
                    isTouchActive: isTouchActive,
                    isTouchEnded: isTouchEnded,
                    isMomentum: isMomentum,
                    isMomentumEnded: isMomentumEnded,
                    isDiscrete: isDiscrete,
                    now: ts
                )
            } else {
                lab3Markdown.isAutoScrubbing = false
                lab3Markdown.scroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
            }
        case .textImeAccessibility:
            if let ctx = editorContexts["lab4_main_editor"] {
                let innerH = max(20, Float(ctx.rectPt.height) - 20)
                let maxY = max(0, ctx.layout.totalHeightPt - innerH)
                mainEditor.scrollY = max(0, min(maxY, mainEditor.scrollY + deltaY))
            }
        case .idleAndAgent:
            agentJsonScroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .collectionGrid:
            if lab6Grid.viewMode == .millionCells {
                lab8Sheet.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
            } else if lab6Grid.viewMode == .calendar {
                lab13Calendar.handleScrollYInput(
                    deltaY: deltaY,
                    isTouchMayBegin: isTouchMayBegin,
                    isTouchActive: isTouchActive,
                    isTouchEnded: isTouchEnded,
                    isMomentum: isMomentum,
                    isMomentumEnded: isMomentumEnded,
                    isDiscrete: isDiscrete,
                    now: ts
                )
            } else {
                lab6Grid.scroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
            }
        case .millionCellSheet:
            lab8Sheet.scrollY.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .zipperDiff:
            lab9Zipper.scroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .macOSControls:
            lab11Controls.scroll.applyScrollInput(delta: deltaY, phase: effPhase, momentumPhase: effMom)
        case .beyondCoreAnimation:
            if lab7Motion.mode == .springChoreography {
                lab7Motion.handleSwipeVerticalScroll(deltaY: deltaY, phase: effPhase, momentumPhase: effMom, isPrecise: isPrecise)
            }
        case .infiniteCanvas:
            lab14Canvas.handleScroll(deltaX: 0, deltaY: -deltaY, pointerPt: canvasView?.pointerPt, isCommandHeld: NSEvent.modifierFlags.contains(.command))
        case .blueprints:
            lab15Blueprints.handleVerticalScroll(deltaY: deltaY, phase: effPhase, momentumPhase: effMom, isPrecise: isPrecise, pointerPt: canvasView?.pointerPt)
        default:
            break
        }
    }

    public func handleHorizontalScroll(zoneID: String, deltaX: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
        guard !showCommandPalette else { return }
        let effPhase: NSEvent.Phase = isPrecise ? phase : []
        let effMom: NSEvent.Phase = isPrecise ? momentumPhase : []
        let ts = ScrollAxisState.activeEventTimestamp ?? ProcessInfo.processInfo.systemUptime
        let isTouchMayBegin = effPhase == .mayBegin
        let isTouchActive = effPhase == .began || effPhase == .changed
        let isTouchEnded = effPhase == .ended || effPhase == .cancelled
        let isMomentum = effMom == .began || effMom == .changed
        let isMomentumEnded = effMom == .ended || effMom == .cancelled
        let isDiscrete = (effPhase == [] && effMom == [])
        if zoneID == "lab8_hscroll" && isMillionCellsActive {
            lab8Sheet.scrollX.applyScrollInput(delta: deltaX, phase: effPhase, momentumPhase: effMom)
        } else if zoneID == "lab13_cal_hscroll" && isCalendarActive {
            lab13Calendar.handleScrollXInput(
                deltaX: deltaX,
                isTouchMayBegin: isTouchMayBegin,
                isTouchActive: isTouchActive,
                isTouchEnded: isTouchEnded,
                isMomentum: isMomentum,
                isMomentumEnded: isMomentumEnded,
                isDiscrete: isDiscrete,
                now: ts
            )
        } else if zoneID == "lab7_swipe_hscroll" && activeTab == .beyondCoreAnimation && lab7Motion.mode == .springChoreography {
            let began = (effPhase == .began) && !isMomentum
            let cancelled = (effPhase == .cancelled || effMom == .cancelled)
            let ended = (effPhase == .ended || effPhase == .cancelled || effMom == .ended || effMom == .cancelled)
            _ = lab7Motion.handleSwipeHorizontalScroll(deltaX: deltaX, began: began, ended: ended, isMomentum: isMomentum, cancelled: cancelled, pointerPt: canvasView?.pointerPt)
        } else if zoneID == lab14Canvas.horizontalScrollZoneID && activeTab == .infiniteCanvas {
            lab14Canvas.handleScroll(deltaX: -deltaX, deltaY: 0, pointerPt: canvasView?.pointerPt, isCommandHeld: NSEvent.modifierFlags.contains(.command))
        } else if activeTab == .blueprints {
            lab15Blueprints.handleHorizontalScroll(zoneID: zoneID, deltaX: deltaX, phase: effPhase, momentumPhase: effMom, isPrecise: isPrecise, pointerPt: canvasView?.pointerPt)
        }
    }

    public func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
        guard !showCommandPalette else { return }
        switch activeTab {
        case .resizeDuel:
            duelScroll.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
        case .virtualFeedPinch:
            if lab3Markdown.listMode == .stream {
                lab3Markdown.streamingTranscript.handleVerticalScroll(deltaY: deltaY, isPrecise: isPrecise, began: began, ended: ended)
            } else {
                lab3Markdown.isAutoScrubbing = false
                lab3Markdown.scroll.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
            }
        case .textImeAccessibility:
            if let ctx = editorContexts["lab4_main_editor"] {
                let innerH = max(20, Float(ctx.rectPt.height) - 20)
                let maxY = max(0, ctx.layout.totalHeightPt - innerH)
                mainEditor.scrollY = max(0, min(maxY, mainEditor.scrollY + deltaY))
            }
        case .idleAndAgent:
            agentJsonScroll.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
        case .collectionGrid:
            if lab6Grid.viewMode == .millionCells {
                lab8Sheet.scrollY.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
            } else if lab6Grid.viewMode == .calendar {
                lab13Calendar.handleScrollY(deltaY: deltaY, isPrecise: isPrecise, began: began, ended: ended)
            } else {
                lab6Grid.scroll.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
            }
        case .millionCellSheet:
            lab8Sheet.scrollY.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
        case .zipperDiff:
            lab9Zipper.scroll.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
        case .macOSControls:
            lab11Controls.scroll.applyDelta(deltaY, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended)
        case .beyondCoreAnimation:
            if lab7Motion.mode == .springChoreography {
                lab7Motion.handleSwipeVerticalScroll(deltaY: deltaY, isPrecise: isPrecise, began: began, ended: ended)
            }
        case .infiniteCanvas:
            lab14Canvas.handleScroll(deltaX: 0, deltaY: -deltaY, pointerPt: canvasView?.pointerPt, isCommandHeld: NSEvent.modifierFlags.contains(.command))
        case .blueprints:
            lab15Blueprints.handleVerticalScroll(deltaY: deltaY, phase: began ? .began : (ended ? .ended : .changed), momentumPhase: [], isPrecise: isPrecise, pointerPt: canvasView?.pointerPt)
        default:
            break
        }
    }

    public func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool, cancelled: Bool, viewportPt: CGSize) {
        guard !showCommandPalette else { return }
        if zoneID == "lab8_hscroll" && isMillionCellsActive {
            lab8Sheet.scrollX.applyDelta(deltaX, isPreciseTrackpad: isPrecise, isGestureBegan: began, isGestureEnded: ended || cancelled)
        } else if zoneID == "lab13_cal_hscroll" && isCalendarActive {
            lab13Calendar.handleScrollX(deltaX: deltaX, isPrecise: isPrecise, began: began, ended: ended || cancelled)
        } else if zoneID == "lab7_swipe_hscroll" && activeTab == .beyondCoreAnimation && lab7Motion.mode == .springChoreography {
            _ = lab7Motion.handleSwipeHorizontalScroll(deltaX: deltaX, began: began, ended: ended, isMomentum: isMomentum, cancelled: cancelled, pointerPt: canvasView?.pointerPt)
        } else if zoneID == lab14Canvas.horizontalScrollZoneID && activeTab == .infiniteCanvas {
            lab14Canvas.handleScroll(deltaX: -deltaX, deltaY: 0, pointerPt: canvasView?.pointerPt, isCommandHeld: NSEvent.modifierFlags.contains(.command))
        } else if activeTab == .blueprints {
            lab15Blueprints.handleHorizontalScroll(zoneID: zoneID, deltaX: deltaX, phase: began ? .began : (ended ? .ended : .changed), momentumPhase: [], isPrecise: isPrecise, pointerPt: canvasView?.pointerPt)
        }
    }

    public func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {
        guard !showCommandPalette else { return }
        if activeTab == .infiniteCanvas {
            lab14Canvas.handlePinch(magnificationDelta: magnificationDelta, pointerPt: canvasView?.pointerPt)
            return
        }
        if activeTab == .blueprints {
            lab15Blueprints.handlePinch(magnificationDelta: magnificationDelta, pointerPt: canvasView?.pointerPt)
            return
        }
        if isMillionCellsActive {
            lab8Sheet.handlePinch(delta: magnificationDelta, phase: phase, timestamp: timestamp)
            return
        }
        if isCalendarActive {
            lab13Calendar.handlePinch(delta: magnificationDelta, pointerPt: canvasView?.pointerPt)
            return
        }
        if activeTab == .collectionGrid && lab6Grid.viewMode == .gallery {
            lab6Grid.handlePinch(magnificationDelta: magnificationDelta, phase: phase, pointerPt: canvasView?.pointerPt)
            if swiftUIModel.gridThumbnailSizeNorm != lab6Grid.thumbnailSizeNorm {
                swiftUIModel.gridThumbnailSizeNorm = lab6Grid.thumbnailSizeNorm
            }
            return
        }
        guard activeTab == .virtualFeedPinch else { return }
        lab3Markdown.handlePinch(delta: magnificationDelta, phase: phase, timestamp: timestamp)
    }

    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        // A live control drag owns Escape before any overlay, popover, or menu.
        if event.keyCode == 53 {
            if isScrubbingTopTabs {
                let rollback = topTabBeforeScrub
                let releasedTopCenterX = isDraggingTopTabScrub ? topTabScrubCenterX : nil
                isScrubbingTopTabs = false
                isDraggingTopTabScrub = false
                topTabScrubCenterX = nil
                topTabScrubOverscrollPt = 0
                topTabScrubVelocity = 0
                topTabScrubPressedTab = nil
                topTabBeforeScrub = nil
                if let cx = releasedTopCenterX, !lastTopNavRect.isEmpty {
                    let relX = Float(cx - CGFloat(tabPillW.position) * 0.5 - lastTopNavRect.minX)
                    if relX.isFinite {
                        tabPillX.snap(to: relX)
                    }
                }
                if let rollback, activeTab != rollback {
                    switchTab(rollback)
                }
                return true
            }
            switch activeTab {
            case .macOSControls: if lab11Controls.cancelLiveDrag() { return true }
            case .timeMachine: if lab12TimeMachine.cancelLiveDrag() { return true }
            case .infiniteCanvas: if lab14Canvas.isPanningOrDragging, lab14Canvas.handleKeyDown(event) { return true }
            case .blueprints: if lab15Blueprints.cancelLiveDrag() { return true }
            default: break
            }
        }
        if showCommandPalette {
            let shown = filteredPaletteCommands()
            if event.keyCode == 125 { // Down Arrow
                if !shown.isEmpty {
                    commandPaletteSelectedIndex = (commandPaletteSelectedIndex + 1) % shown.count
                }
                return true
            }
            if event.keyCode == 126 { // Up Arrow
                if !shown.isEmpty {
                    commandPaletteSelectedIndex = (commandPaletteSelectedIndex - 1 + shown.count) % shown.count
                }
                return true
            }
        }
        if event.keyCode == 53 { // Escape
            if windowShatter.phase == .shattered {
                triggerWindowReform()
                return true
            }
            if showCommandPalette {
                dismissCommandPalette()
                return true
            }
            if showTelemetryPopover {
                showTelemetryPopover = false
                syncSwiftUITwin()
                return true
            }
            if activeTab == .collectionGrid && lab6Grid.handleEscape() {
                return true
            }
            if isControlsActive && lab11Controls.handleKeyDown(event) {
                return true
            }
            if activeTab == .virtualFeedPinch {
                if lab3Markdown.isAutoScrubbing || lab3Markdown.isSearchFocused {
                    lab3Markdown.isAutoScrubbing = false
                    lab3Markdown.isSearchFocused = false
                    return true
                }
            }
            if activeTab == .textImeAccessibility && focusedEditorID == "lab4_search_field" {
                searchEditor.unmarkText()
                focusedEditorID = "lab4_main_editor"
                return true
            }
        }
        if event.keyCode == 49 && windowShatter.phase == .shattered && !showCommandPalette {
            triggerWindowReform()
            return true
        }
        if event.keyCode == 49 && activeTab == .zipperDiff && !showCommandPalette {
            lab9Zipper.zipSpring.animate(to: lab9Zipper.zipSpring.target > 0.5 ? 0.0 : 1.0)
            return true
        }
        // Arrow-key navigation inside Million-Cell Spreadsheet when not actively typing in formula bar
        if isMillionCellsActive && !showCommandPalette && !lab8Sheet.isEditingCell {
            if lab8Sheet.handleArrowKey(keyCode: event.keyCode) {
                return true
            }
        }
        // Undo/Redo for draggable Cubic Bezier handles in Motion -> Vector & EDR lab
        if activeTab == .beyondCoreAnimation && !showCommandPalette {
            if lab7Motion.handleVectorKeyDown(event) {
                return true
            }
        }
        // Global Metal DevTools Inspector Overlay toggle (⌥⌘I) — suppressed while Command Palette is open
        if !showCommandPalette && inspectorOverlay.handleKeyDown(event) {
            lab15Blueprints.isInspectorEnabled = inspectorOverlay.isEnabled
            return true
        }
        // Infinite Canvas Whiteboard tools & editing shortcuts (V H R O N A P, Cmd+Z/D/A/0, Delete, Escape)
        if activeTab == .infiniteCanvas && !showCommandPalette {
            if lab14Canvas.handleKeyDown(event) {
                return true
            }
        }
        if activeTab == .blueprints && !showCommandPalette {
            if lab15Blueprints.handleKeyDown(event, focusedID: canvasView?.focusedElementID) {
                return true
            }
        }
        if event.modifiers == .command {
            switch event.charactersIgnoringModifiers.lowercased() {
            case "k":
                if showCommandPalette {
                    dismissCommandPalette()
                } else {
                    openCommandPalette()
                }
                return true
            case "l":
                toggleAppearance()
                return true
            case "i":
                showTelemetryPopover.toggle()
                syncSwiftUITwin()
                return true
            case "e":
                toggleEraScrubber()
                return true
            case "1": switchTab(.collectionGrid); return true
            case "2": switchTab(.virtualFeedPinch); return true
            case "3": switchTab(.liquidGlassMedia); return true
            case "4": switchTab(.beyondCoreAnimation); return true
            case "5": switchTab(.infiniteCanvas); return true
            case "6": switchTab(.blueprints); return true
            case "7": switchTab(.textImeAccessibility); return true
            case "8": switchTab(.timeMachine); return true
            case "9": switchTab(.idleAndAgent); return true
            case "f":
                if showCommandPalette { return true }
                if activeTab == .virtualFeedPinch {
                    lab3Markdown.isSearchFocused = true
                    let n = lab3Markdown.searchEditor.utf16Length
                    lab3Markdown.searchEditor.setSelection(utf16Range: 0..<n, anchor: 0)
                    return true
                }
                if activeTab == .textImeAccessibility {
                    mainEditor.unmarkText()
                    focusedEditorID = "lab4_search_field"
                    let n = searchEditor.utf16Length
                    searchEditor.setSelection(utf16Range: 0..<n, anchor: 0)
                    return true
                }
            case "o":
                if showCommandPalette { return true }
                if activeTab == .virtualFeedPinch {
                    lab3Markdown.openMarkdownFilePanel()
                    return true
                }
            case "c":
                if showCommandPalette { return false }
                if activeTab == .virtualFeedPinch && !lab3Markdown.isSearchFocused {
                    if lab3Markdown.copySelectedDocumentText() { return true }
                }
            default: break
            }
        }
        return false
    }

    public func preferredCursor(for hoveredID: String?, pointPt: CGPoint) -> NSCursor? {
        if activeTab == .liquidGlassMedia && lastGlassCardRect.contains(pointPt) {
            // Never leak identity via cursor in Blind Test, and never show grab hand over buttons inside the card!
            if glassBlindTest && !glassBlindRevealed && desktopBackdropPreset == 0 {
                return nil
            }
            if hoveredID != nil {
                return nil
            }
            return isDraggingGlassCard ? .closedHand : .openHand
        }
        if activeTab == .beyondCoreAnimation {
            if lab7Motion.mode == .reflow && lab10Living.isNearOrb(pointPt: pointPt) {
                return .openHand
            }
            if lab7Motion.isNearOrb(pointPt: pointPt) {
                return .openHand
            }
        }
        if activeTab == .zipperDiff && lab9Zipper.isNearZipper(pointPt: pointPt) {
            return .resizeLeftRight
        }
        if activeTab == .livingTextXRay && lab10Living.isNearOrb(pointPt: pointPt) {
            return .openHand
        }
        if activeTab == .virtualFeedPinch && hoveredID == nil && lab3Markdown.isPointOverSelectableText(pointPt) {
            return .iBeam
        }
        if activeTab == .timeMachine, let target = lab12TimeMachine.resizeTarget(at: pointPt) {
            let e = target.edges
            let hasH = e.contains(.left) || e.contains(.right)
            let hasV = e.contains(.top) || e.contains(.bottom)
            if hasH && hasV {
                if #available(macOS 15.0, *) {
                    if e.contains(.top) && e.contains(.left) { return NSCursor.frameResize(position: .topLeft, directions: .all) }
                    if e.contains(.top) && e.contains(.right) { return NSCursor.frameResize(position: .topRight, directions: .all) }
                    if e.contains(.bottom) && e.contains(.left) { return NSCursor.frameResize(position: .bottomLeft, directions: .all) }
                    return NSCursor.frameResize(position: .bottomRight, directions: .all)
                }
                return .resizeLeftRight
            }
            return hasH ? .resizeLeftRight : .resizeUpDown
        }
        if activeTab == .infiniteCanvas {
            if hoveredID?.hasPrefix("wb_") == true { return .pointingHand }
            if let handle = lab14Canvas.activeHoverHandle {
                switch handle {
                case .e, .w: return .resizeLeftRight
                case .n, .s: return .resizeUpDown
                default:
                    if #available(macOS 15.0, *) {
                        switch handle {
                        case .nw: return NSCursor.frameResize(position: .topLeft, directions: .all)
                        case .ne: return NSCursor.frameResize(position: .topRight, directions: .all)
                        case .sw: return NSCursor.frameResize(position: .bottomLeft, directions: .all)
                        case .se: return NSCursor.frameResize(position: .bottomRight, directions: .all)
                        default: break
                        }
                    }
                    return .resizeLeftRight
                }
            }
            switch lab14Canvas.activeTool {
            case .hand: return lab14Canvas.isPanningOrDragging ? .closedHand : .openHand
            case .rectangle, .ellipse, .stickyNote, .arrow, .draw: return .crosshair
            case .select: return nil
            }
        }
        return nil
    }

    /// Showcase renders its own full-bleed Metal top toolbar inside the unified toolbar safe-area band,
    /// so pointer hover must remain active across `y < safeAreaInsets.top`.
    public var ignoresSafeAreaHoverExclusion: Bool { true }

    public func isWindowDragRegion(pointPt: CGPoint) -> Bool {
        // Drag window smoothly from empty titlebar area (full 62pt top toolbar band) when no button is hit
        pointPt.y <= 62
    }

    public func textEditorContext(forRegionID id: String) -> (state: TextEditorState, ctx: ActiveTextInputContext)? {
        if id == "lab4_main_editor", let ctx = editorContexts[id] {
            return (mainEditor, ctx)
        }
        if id == "lab4_search_field", let ctx = editorContexts[id] {
            return (searchEditor, ctx)
        }
        if id == "cmd_palette_input", let ctx = editorContexts[id] {
            return (commandEditor, ctx)
        }
        if id == "lab3_md_search", let ctx = lab3Markdown.activeSearchContext {
            return (lab3Markdown.searchEditor, ctx)
        }
        if id == "lab8_formula_bar", let ctx = lab8Sheet.activeFormulaContext {
            return (lab8Sheet.formulaEditor, ctx)
        }
        return nil
    }

    public func handleSystemPreferencesChanged(reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool) {
        if reduceMotion {
            lab7Motion.autoOrbit = false
            lab10Living.autoBounce = false
        }
        lab6Grid.reduceMotion = reduceMotion
        lab7Motion.reduceMotion = reduceMotion
        lab11Controls.pushToSwiftUI(model: swiftUIModel)
    }

    // MARK: - NSTextInputClient Hooks

    public var activeTextInputContext: ActiveTextInputContext? {
        if showCommandPalette { return editorContexts["cmd_palette_input"] }
        if activeTab == .virtualFeedPinch, let sctx = lab3Markdown.activeSearchContext { return sctx }
        if isMillionCellsActive, let fctx = lab8Sheet.activeFormulaContext { return fctx }
        if isControlsActive, let cctx = lab11Controls.activeTextInputContext() { return cctx }
        if ((activeTab == .beyondCoreAnimation && lab7Motion.mode == .reflow) || (activeTab == .livingTextXRay && lab10Living.subMode == .livingText)),
           let rctx = lab10Living.activeTextInputContext(atlas: canvasView?.compositor.atlas) { return rctx }
        if activeTab == .infiniteCanvas, let eid = lab14Canvas.editingShapeID, let rect = lab14Canvas.editingTextRectPt, let atlas = canvasView?.compositor.atlas {
            let fSize = max(8.5, 13.0 * CGFloat(lab14Canvas.camera.zoom))
            let layout = TextEditorLayout.compute(
                text: lab14Canvas.textEditor.text,
                atlas: atlas,
                role: .regular,
                fontSizePt: fSize,
                lineHeightPt: max(Float(12), Float(17.5) * lab14Canvas.camera.zoom),
                maxWidthPt: max(40, Float(rect.width)),
                multiline: true
            )
            return ActiveTextInputContext(id: eid, rectPt: rect, layout: layout, multiline: true)
        }
        if activeTab == .blueprints && lab15Blueprints.active == .components && lab15Blueprints.components.isSpecimenFocused,
           let layout = lab15Blueprints.components.lastTextFieldLayout {
            return ActiveTextInputContext(id: "zk_cg_textfield_specimen", rectPt: lab15Blueprints.components.lastTextFieldRectPt, layout: layout, multiline: false)
        }
        guard activeTab == .textImeAccessibility, let fid = focusedEditorID else { return nil }
        return editorContexts[fid]
    }

    public func readActiveTextEditor() -> TextEditorState? {
        if showCommandPalette { return commandEditor }
        if activeTab == .virtualFeedPinch && lab3Markdown.isSearchFocused { return lab3Markdown.searchEditor }
        if isMillionCellsActive && lab8Sheet.isEditingCell { return lab8Sheet.formulaEditor }
        if isControlsActive, let ed = lab11Controls.activeEditor { return ed }
        if ((activeTab == .beyondCoreAnimation && lab7Motion.mode == .reflow) || (activeTab == .livingTextXRay && lab10Living.subMode == .livingText)) && lab10Living.isTextFocused {
            return lab10Living.textEditor
        }
        if activeTab == .infiniteCanvas && lab14Canvas.editingShapeID != nil {
            return lab14Canvas.textEditor
        }
        if activeTab == .blueprints && lab15Blueprints.active == .components && lab15Blueprints.components.isSpecimenFocused {
            return lab15Blueprints.components.specimenEditor
        }
        guard activeTab == .textImeAccessibility else { return nil }
        return focusedEditorID == "lab4_search_field" ? searchEditor : mainEditor
    }

    public func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) {
        if showCommandPalette {
            let prevText = commandEditor.text
            mutate(&commandEditor)
            if commandEditor.text != prevText {
                commandPaletteSelectedIndex = 0
            }
            return
        }
        if activeTab == .virtualFeedPinch && lab3Markdown.isSearchFocused {
            mutate(&lab3Markdown.searchEditor)
            return
        }
        if isMillionCellsActive && lab8Sheet.isEditingCell {
            mutate(&lab8Sheet.formulaEditor)
            return
        }
        if isControlsActive, let fid = lab11Controls.focusedFieldID {
            if fid == "ctrl_field_primary" {
                mutate(&lab11Controls.primaryField)
            } else {
                mutate(&lab11Controls.searchField)
            }
            lab11Controls.onSyncToSwiftUI?()
            return
        }
        if ((activeTab == .beyondCoreAnimation && lab7Motion.mode == .reflow) || (activeTab == .livingTextXRay && lab10Living.subMode == .livingText)) && lab10Living.isTextFocused {
            mutate(&lab10Living.textEditor)
            return
        }
        if activeTab == .infiniteCanvas && lab14Canvas.editingShapeID != nil {
            mutate(&lab14Canvas.textEditor)
            lab14Canvas.syncInlineEditFromEditor()
            return
        }
        if activeTab == .blueprints && lab15Blueprints.active == .components && lab15Blueprints.components.isSpecimenFocused {
            mutate(&lab15Blueprints.components.specimenEditor)
            return
        }
        guard activeTab == .textImeAccessibility else { return }
        if focusedEditorID == "lab4_search_field" {
            mutate(&searchEditor)
        } else {
            mutate(&mainEditor)
        }
    }

    public func handleAccessibilityFocusChanged(to elementID: String?) {
        if activeTab == .blueprints && lab15Blueprints.active == .components {
            let shouldFocusSpecimen = (elementID == "zk_cg_textfield_specimen")
            if lab15Blueprints.components.isSpecimenFocused && !shouldFocusSpecimen {
                lab15Blueprints.components.specimenEditor.unmarkText()
            }
            lab15Blueprints.components.isSpecimenFocused = shouldFocusSpecimen
        } else if lab15Blueprints.components.isSpecimenFocused {
            lab15Blueprints.components.specimenEditor.unmarkText()
            lab15Blueprints.components.isSpecimenFocused = false
        }
        if isControlsActive {
            let ctrlField = (elementID == "ctrl_field_primary" || elementID == "ctrl_field_search") ? elementID : nil
            if lab11Controls.focusedFieldID != ctrlField {
                lab11Controls.primaryField.unmarkText()
                lab11Controls.searchField.unmarkText()
                lab11Controls.focusedFieldID = ctrlField
            }
        } else if lab11Controls.focusedFieldID != nil {
            lab11Controls.primaryField.unmarkText()
            lab11Controls.searchField.unmarkText()
            lab11Controls.focusedFieldID = nil
        }
    }

    private func unmarkOutgoingTextEditors() {
        mainEditor.unmarkText()
        searchEditor.unmarkText()
        commandEditor.unmarkText()
        lab15Blueprints.editor.unmarkText()
        lab15Blueprints.components.specimenEditor.unmarkText()
        lab15Blueprints.components.isSpecimenFocused = false
    }

    public var textInputDelegate: ZeroKitTextInputDelegate? {
        if !showCommandPalette && activeTab == .blueprints && lab15Blueprints.active == .editor {
            return lab15Blueprints.editorTextInputBridge
        }
        return nil
    }

    public func openCommandPalette() {
        guard !showCommandPalette else { return }
        lab7Motion.cancelActiveSwipeGesture()
        lab6Grid.magnification.reset()
        let now = CACurrentMediaTime()
        if lab3Markdown.fontScaleSpring.isGestureDriven {
            lab3Markdown.handlePinch(delta: 0, phase: .cancelled, timestamp: now)
        }
        if lab8Sheet.zoomSpring.isGestureDriven {
            lab8Sheet.handlePinch(delta: 0, phase: .cancelled, timestamp: now)
        }
        unmarkOutgoingTextEditors()
        if focusedEditorID != "cmd_palette_input" {
            savedEditorIDBeforePalette = focusedEditorID
        }
        showCommandPalette = true
        commandEditor.setText("")
        commandPaletteSelectedIndex = 0
        focusedEditorID = "cmd_palette_input"
        syncSwiftUITwin()
    }

    public func dismissCommandPalette() {
        guard showCommandPalette else { return }
        showCommandPalette = false
        if focusedEditorID == "cmd_palette_input" {
            focusedEditorID = savedEditorIDBeforePalette
        }
        savedEditorIDBeforePalette = nil
        syncSwiftUITwin()
    }

    public func handleTextInputSubmit() {
        // Modal Command Palette ALWAYS has top priority over underlying search/formula editors,
        // and ALWAYS calls dismissCommandPalette() -> syncSwiftUITwin() even when 0 results match!
        if showCommandPalette {
            let shown = filteredPaletteCommands()
            let idx = max(0, min(max(0, shown.count - 1), commandPaletteSelectedIndex))
            dismissCommandPalette()
            if idx < shown.count {
                handleAction(id: shown[idx].id, pointPt: .zero, modifiers: [], clickCount: 1)
            }
            return
        }
        if activeTab == .virtualFeedPinch && lab3Markdown.isSearchFocused {
            lab3Markdown.jumpToMatch(delta: 1)
            return
        }
        if isMillionCellsActive && lab8Sheet.isEditingCell {
            lab8Sheet.commitFormulaEdit()
            return
        }
        if activeTab == .infiniteCanvas && lab14Canvas.editingShapeID != nil {
            lab14Canvas.commitInlineEditIfNeeded()
            return
        }
        if activeTab == .textImeAccessibility && focusedEditorID == "lab4_search_field" {
            let query = searchEditor.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                let ns = mainEditor.text as NSString
                let startLoc = min(ns.length, mainEditor.selectionUTF16.upperBound)
                var found = ns.range(of: query, options: [.caseInsensitive], range: NSRange(location: startLoc, length: max(0, ns.length - startLoc)))
                if found.location == NSNotFound && startLoc > 0 {
                    found = ns.range(of: query, options: [.caseInsensitive], range: NSRange(location: 0, length: startLoc))
                }
                if found.location != NSNotFound && found.length > 0 {
                    mainEditor.setSelection(utf16Range: found.location..<(found.location + found.length), anchor: found.location)
                    if let ctx = editorContexts["lab4_main_editor"], let atlas = canvasView?.compositor.atlas {
                        mainEditor.ensureCaretVisible(
                            viewportWidth: max(24, Float(ctx.rectPt.width) - 24),
                            viewportHeight: max(20, Float(ctx.rectPt.height) - 20),
                            layout: ctx.layout,
                            atlas: atlas,
                            multiline: true
                        )
                    }
                }
            } else {
                focusedEditorID = "lab4_main_editor"
            }
            return
        }
    }

    public var isModalOverlayOpen: Bool { showCommandPalette }

    public func canCopyReadOnlySelection() -> Bool {
        activeTab == .virtualFeedPinch && (lab3Markdown.textSelection.hasSelection || (lab3Markdown.listMode == .stream && lab3Markdown.streamingTranscript.textSelection.hasSelection))
    }

    public func copyReadOnlySelection() -> Bool {
        guard activeTab == .virtualFeedPinch else { return false }
        return lab3Markdown.copySelectedDocumentText()
    }

    public func scrollRegionToVisible(regionID: String, viewportPt: CGSize) -> Bool {
        guard activeTab == .virtualFeedPinch else { return false }
        return lab3Markdown.scrollRegionToVisible(regionID: regionID)
    }

    private var contextMenuTextTarget: String = ""
    private var contextMenuLookupPointPt: CGPoint = .zero
    private var activeSharePicker: NSSharingServicePicker?
    private let speechSynthesizer = AVSpeechSynthesizer()

    private func truncatedMenuLabel(_ text: String, maxChars: Int = 26) -> String {
        let singleLine = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        if singleLine.count <= maxChars { return singleLine }
        return String(singleLine.prefix(maxChars - 1)) + "…"
    }

    public func handleQuickLook(at pointPt: CGPoint) -> Bool {
        guard let view = canvasView else { return false }
        if activeTab == .blueprints && lab15Blueprints.active == .editor {
            let target: String
            let anchorRect: CGRect
            let curSel = lab15Blueprints.editor.selectedText().trimmingCharacters(in: .whitespacesAndNewlines)
            if !curSel.isEmpty {
                target = curSel
                anchorRect = lab15Blueprints.editor.firstRectPt(forUTF16Range: lab15Blueprints.editor.selectionUTF16)
            } else if let found = lab15Blueprints.editor.selectWord(atScreenPt: pointPt) {
                target = found.word
                anchorRect = found.rectPt
            } else {
                return false
            }
            let attr = NSAttributedString(string: target, attributes: [.font: NSFont.systemFont(ofSize: 13.5)])
            view.showDefinition(for: attr, at: CGPoint(x: anchorRect.minX, y: anchorRect.maxY - 2))
            return true
        }
        if (activeTab == .beyondCoreAnimation && lab7Motion.mode == .reflow) || (activeTab == .livingTextXRay && lab10Living.subMode == .livingText) {
            let target: String
            let anchorRect: CGRect
            let curSel = lab10Living.selectedText().trimmingCharacters(in: .whitespacesAndNewlines)
            if !curSel.isEmpty, let r = lab10Living.selectionAnchorRect(atlas: view.compositor.atlas) {
                target = curSel
                anchorRect = r
            } else if let found = lab10Living.selectWordAt(pointPt, atlas: view.compositor.atlas) {
                target = found.word
                anchorRect = found.rectPt
            } else {
                return false
            }
            let attr = NSAttributedString(string: target, attributes: [.font: NSFont.systemFont(ofSize: 13.5)])
            view.showDefinition(for: attr, at: CGPoint(x: anchorRect.minX, y: anchorRect.maxY - 2))
            return true
        }
        guard activeTab == .virtualFeedPinch else { return false }
        let target: String
        let anchorRect: CGRect
        if lab3Markdown.textSelection.hasSelection,
           let r = lab3Markdown.selectionAnchorRect(),
           r.insetBy(dx: -8, dy: -6).contains(pointPt) {
            target = lab3Markdown.selectedDocumentText().trimmingCharacters(in: .whitespacesAndNewlines)
            anchorRect = r
        } else if let found = lab3Markdown.selectWordAt(pointPt) {
            target = found.word
            anchorRect = found.rectPt
        } else {
            return false
        }
        guard !target.isEmpty else { return false }
        let attr = NSAttributedString(
            string: target,
            attributes: [.font: NSFont.systemFont(ofSize: 13.5)]
        )
        view.showDefinition(for: attr, at: CGPoint(x: anchorRect.minX, y: anchorRect.maxY - 2))
        return true
    }

    public func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? {
        // Native macOS text actions (Look Up / Search / Cut / Copy / Paste / Select All / Undo / Redo / Share / Speech) in 100k Editor!
        if activeTab == .blueprints && lab15Blueprints.active == .editor && lab15Blueprints.editor.bodyRectPt.contains(pointPt) {
            let ed = lab15Blueprints.editor
            var targetText = ed.selectedText().trimmingCharacters(in: .whitespacesAndNewlines)
            var lookupPt = pointPt
            if !targetText.isEmpty {
                let r = ed.firstRectPt(forUTF16Range: ed.selectionUTF16)
                lookupPt = CGPoint(x: r.minX, y: r.maxY - 2)
            } else if let found = ed.selectWord(atScreenPt: pointPt) {
                targetText = found.word
                lookupPt = CGPoint(x: found.rectPt.minX, y: found.rectPt.maxY - 2)
            }
            contextMenuTextTarget = targetText
            contextMenuLookupPointPt = lookupPt

            let menu = NSMenu(title: "100k Code Editor")
            if !targetText.isEmpty {
                let short = truncatedMenuLabel(targetText)
                let lookupItem = NSMenuItem(title: "Look Up “\(short)”", action: #selector(contextMenuLookUp(_:)), keyEquivalent: "")
                lookupItem.target = self
                menu.addItem(lookupItem)

                let webItem = NSMenuItem(title: "Search with Google", action: #selector(contextMenuSearchWeb(_:)), keyEquivalent: "")
                webItem.target = self
                menu.addItem(webItem)
                menu.addItem(.separator())
            }
            let cutItem = NSMenuItem(title: "Cut", action: #selector(ZeroKitCanvasView.cut(_:)), keyEquivalent: "")
            cutItem.target = canvasView
            cutItem.isEnabled = !ed.selectionUTF16.isEmpty
            menu.addItem(cutItem)

            let copyItem = NSMenuItem(title: "Copy", action: #selector(ZeroKitCanvasView.copy(_:)), keyEquivalent: "")
            copyItem.target = canvasView
            copyItem.isEnabled = !ed.selectionUTF16.isEmpty
            menu.addItem(copyItem)

            let pasteItem = NSMenuItem(title: "Paste", action: #selector(ZeroKitCanvasView.paste(_:)), keyEquivalent: "")
            pasteItem.target = canvasView
            pasteItem.isEnabled = NSPasteboard.general.string(forType: .string)?.isEmpty == false
            menu.addItem(pasteItem)

            let selAllItem = NSMenuItem(title: "Select All", action: #selector(ZeroKitCanvasView.selectAll(_:)), keyEquivalent: "")
            selAllItem.target = canvasView
            menu.addItem(selAllItem)

            menu.addItem(.separator())
            let undoItem = NSMenuItem(title: "Undo", action: #selector(ZeroKitCanvasView.undo(_:)), keyEquivalent: "")
            undoItem.target = canvasView
            undoItem.isEnabled = ed.buffer.canUndo
            menu.addItem(undoItem)

            let redoItem = NSMenuItem(title: "Redo", action: #selector(ZeroKitCanvasView.redo(_:)), keyEquivalent: "")
            redoItem.target = canvasView
            redoItem.isEnabled = ed.buffer.canRedo
            menu.addItem(redoItem)

            if !targetText.isEmpty {
                menu.addItem(.separator())
                let picker = NSSharingServicePicker(items: [targetText])
                activeSharePicker = picker
                menu.addItem(picker.standardShareMenuItem)

                let speechSub = NSMenu(title: "Speech")
                let speakItem = NSMenuItem(title: "Start Speaking", action: #selector(contextMenuStartSpeaking(_:)), keyEquivalent: "")
                speakItem.target = self
                speechSub.addItem(speakItem)
                let stopSpeakItem = NSMenuItem(title: "Stop Speaking", action: #selector(contextMenuStopSpeaking(_:)), keyEquivalent: "")
                stopSpeakItem.target = self
                stopSpeakItem.isEnabled = speechSynthesizer.isSpeaking
                speechSub.addItem(stopSpeakItem)
                let speechItem = NSMenuItem(title: "Speech", action: nil, keyEquivalent: "")
                speechItem.submenu = speechSub
                menu.addItem(speechItem)
            }
            return menu
        }
        // Native macOS text actions (Look Up / Search / Cut / Copy / Paste / Share / Speech) in live Reflow editor!
        if (activeTab == .beyondCoreAnimation && lab7Motion.mode == .reflow) || (activeTab == .livingTextXRay && lab10Living.subMode == .livingText) {
            var targetText = lab10Living.selectedText().trimmingCharacters(in: .whitespacesAndNewlines)
            var lookupPt = pointPt
            if !targetText.isEmpty {
                if let r = lab10Living.selectionAnchorRect(atlas: canvasView?.compositor.atlas) {
                    lookupPt = CGPoint(x: r.minX, y: r.maxY - 2)
                }
            } else if let found = lab10Living.selectWordAt(pointPt, atlas: canvasView?.compositor.atlas) {
                targetText = found.word
                lookupPt = CGPoint(x: found.rectPt.minX, y: found.rectPt.maxY - 2)
            }
            lab10Living.isTextFocused = true
            contextMenuTextTarget = targetText
            contextMenuLookupPointPt = lookupPt

            let menu = NSMenu(title: "Editorial Reflow")
            if !targetText.isEmpty {
                let short = truncatedMenuLabel(targetText)
                let lookupItem = NSMenuItem(title: "Look Up “\(short)”", action: #selector(contextMenuLookUp(_:)), keyEquivalent: "")
                lookupItem.target = self
                menu.addItem(lookupItem)

                let webItem = NSMenuItem(title: "Search with Google", action: #selector(contextMenuSearchWeb(_:)), keyEquivalent: "")
                webItem.target = self
                menu.addItem(webItem)
                menu.addItem(.separator())
            }
            let cutItem = NSMenuItem(title: "Cut", action: #selector(ZeroKitCanvasView.cut(_:)), keyEquivalent: "")
            cutItem.target = canvasView
            cutItem.isEnabled = !targetText.isEmpty
            menu.addItem(cutItem)

            let copyItem = NSMenuItem(title: "Copy", action: #selector(ZeroKitCanvasView.copy(_:)), keyEquivalent: "")
            copyItem.target = canvasView
            copyItem.isEnabled = !targetText.isEmpty
            menu.addItem(copyItem)

            let pasteItem = NSMenuItem(title: "Paste", action: #selector(ZeroKitCanvasView.paste(_:)), keyEquivalent: "")
            pasteItem.target = canvasView
            menu.addItem(pasteItem)

            let selAllItem = NSMenuItem(title: "Select All", action: #selector(ZeroKitCanvasView.selectAll(_:)), keyEquivalent: "")
            selAllItem.target = canvasView
            menu.addItem(selAllItem)

            if !targetText.isEmpty {
                menu.addItem(.separator())
                let picker = NSSharingServicePicker(items: [targetText])
                activeSharePicker = picker
                menu.addItem(picker.standardShareMenuItem)

                let speechSub = NSMenu(title: "Speech")
                let speakItem = NSMenuItem(title: "Start Speaking", action: #selector(contextMenuStartSpeaking(_:)), keyEquivalent: "")
                speakItem.target = self
                speechSub.addItem(speakItem)
                let stopSpeakItem = NSMenuItem(title: "Stop Speaking", action: #selector(contextMenuStopSpeaking(_:)), keyEquivalent: "")
                stopSpeakItem.target = self
                stopSpeakItem.isEnabled = speechSynthesizer.isSpeaking
                speechSub.addItem(stopSpeakItem)
                let speechItem = NSMenuItem(title: "Speech", action: nil, keyEquivalent: "")
                speechItem.submenu = speechSub
                menu.addItem(speechItem)
            }
            return menu
        }
        // Keep standard Edit menu when right-clicking directly inside editable text fields/search bars
        if let h = hit, (h.role == .textField || h.role == .textArea || h.role == .searchField), let menu = defaultMenu {
            return menu
        }
        guard activeTab == .virtualFeedPinch else { return defaultMenu }

        // Resolve selected text OR auto-select the word directly under the right-click cursor (native Safari/Notes behavior!)
        var targetText = lab3Markdown.selectedDocumentText().trimmingCharacters(in: .whitespacesAndNewlines)
        var lookupPt = pointPt
        if !targetText.isEmpty {
            if let r = lab3Markdown.selectionAnchorRect() {
                lookupPt = CGPoint(x: r.minX, y: r.maxY - 2)
            }
        } else if let found = lab3Markdown.selectWordAt(pointPt) {
            targetText = found.word
            lookupPt = CGPoint(x: found.rectPt.minX, y: found.rectPt.maxY - 2)
        }
        contextMenuTextTarget = targetText
        contextMenuLookupPointPt = lookupPt

        let menu = NSMenu(title: "Markdown")
        if !targetText.isEmpty {
            let short = truncatedMenuLabel(targetText)

            let lookupItem = NSMenuItem(title: "Look Up “\(short)”", action: #selector(contextMenuLookUp(_:)), keyEquivalent: "")
            lookupItem.target = self
            menu.addItem(lookupItem)

            let webItem = NSMenuItem(title: "Search with Google", action: #selector(contextMenuSearchWeb(_:)), keyEquivalent: "")
            webItem.target = self
            menu.addItem(webItem)

            menu.addItem(.separator())

            let copyItem = NSMenuItem(title: "Copy", action: #selector(ZeroKitCanvasView.copy(_:)), keyEquivalent: "")
            copyItem.target = canvasView
            menu.addItem(copyItem)

            let findItem = NSMenuItem(title: "Find “\(short)” in Document", action: #selector(contextMenuFindInDocument(_:)), keyEquivalent: "")
            findItem.target = self
            menu.addItem(findItem)

            menu.addItem(.separator())

            // Real native macOS Share menu item (AirDrop, Mail, Messages, Notes, Share Extensions)
            let picker = NSSharingServicePicker(items: [targetText])
            activeSharePicker = picker
            menu.addItem(picker.standardShareMenuItem)

            // Real native macOS Speech submenu
            let speechSub = NSMenu(title: "Speech")
            let speakItem = NSMenuItem(title: "Start Speaking", action: #selector(contextMenuStartSpeaking(_:)), keyEquivalent: "")
            speakItem.target = self
            speechSub.addItem(speakItem)
            let stopSpeakItem = NSMenuItem(title: "Stop Speaking", action: #selector(contextMenuStopSpeaking(_:)), keyEquivalent: "")
            stopSpeakItem.target = self
            stopSpeakItem.isEnabled = speechSynthesizer.isSpeaking
            speechSub.addItem(stopSpeakItem)
            let speechItem = NSMenuItem(title: "Speech", action: nil, keyEquivalent: "")
            speechItem.submenu = speechSub
            menu.addItem(speechItem)

            menu.addItem(.separator())
        }

        let openItem = NSMenuItem(title: "Open Local .md File…", action: #selector(contextMenuOpenMarkdownFile(_:)), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        let testActive = isListsScrollTestRunning || lab3Markdown.isAutoScrubbing
        let testTitle: String = testActive
            ? "Stop Scroll Test"
            : (lab3Markdown.listMode == .feed100k ? "Run 100k Feed Scroll Test" : "Run \(lab3Markdown.formattedDocumentSize) Scroll Test")
        let scrubItem = NSMenuItem(title: testTitle, action: #selector(contextMenuToggleScrub(_:)), keyEquivalent: "")
        scrubItem.target = self
        menu.addItem(scrubItem)
        let resizeItem = NSMenuItem(title: isResizeTortureRunning ? "Stop Resize Test" : "Run Resize Test", action: #selector(contextMenuToggleResize(_:)), keyEquivalent: "")
        resizeItem.target = self
        menu.addItem(resizeItem)
        return menu
    }

    @objc private func contextMenuToggleResize(_ sender: Any?) {
        if isResizeTortureRunning {
            stopResizeTorture(restoreFrame: true)
        } else {
            startResizeTorture()
        }
    }

    @objc private func contextMenuLookUp(_ sender: Any?) {
        guard !contextMenuTextTarget.isEmpty, let view = canvasView else { return }
        let attr = NSAttributedString(
            string: contextMenuTextTarget,
            attributes: [.font: NSFont.systemFont(ofSize: 13.5)]
        )
        view.showDefinition(for: attr, at: contextMenuLookupPointPt)
    }

    @objc private func contextMenuSearchWeb(_ sender: Any?) {
        guard !contextMenuTextTarget.isEmpty else { return }
        var comps = URLComponents(string: "https://www.google.com/search")
        comps?.queryItems = [URLQueryItem(name: "q", value: contextMenuTextTarget)]
        if let url = comps?.url {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func contextMenuFindInDocument(_ sender: Any?) {
        let query = contextMenuTextTarget.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !query.isEmpty else { return }
        lab3Markdown.searchEditor.setText(query)
        lab3Markdown.isSearchFocused = true
        canvasView?.requestRender()
    }

    @objc private func contextMenuStartSpeaking(_ sender: Any?) {
        guard !contextMenuTextTarget.isEmpty else { return }
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: contextMenuTextTarget)
        speechSynthesizer.speak(utterance)
    }

    @objc private func contextMenuStopSpeaking(_ sender: Any?) {
        speechSynthesizer.stopSpeaking(at: .immediate)
    }

    @objc private func contextMenuOpenMarkdownFile(_ sender: Any?) {
        lab3Markdown.openMarkdownFilePanel()
    }

    @objc private func contextMenuToggleScrub(_ sender: Any?) {
        if isListsScrollTestRunning {
            stopListsScrollTest()
        } else if lab3Markdown.isAutoScrubbing {
            lab3Markdown.isAutoScrubbing = false
        } else {
            startListsScrollTest()
        }
        canvasView?.requestRender()
    }
}
