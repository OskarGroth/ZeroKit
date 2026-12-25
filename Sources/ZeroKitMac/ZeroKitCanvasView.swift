#if os(macOS)
import AppKit
import Foundation
import Metal
import QuartzCore
import ZeroKitCore

/// Weak proxy preventing `CADisplayLink` <-> `NSView` retain cycles.
private final class WeakDisplayLinkProxy: NSObject {
    weak var target: ZeroKitCanvasView?
    init(_ target: ZeroKitCanvasView) { self.target = target }
    @MainActor @objc func tick(_ link: CADisplayLink) { target?.handleDisplayLinkTick(link) }
}

/// Thin macOS `CAMetalLayer`-backed host `NSView` powering ZeroKit surfaces with:
/// - **Zero AppKit UI controls** (single host view; 0 `NSTextView`, 0 `NSScrollView`, 0 `NSButton`)
/// - **Zero-lag synchronous live resize** (parent-driven `updateLayer()` + `presentsWithTransaction` + 8ms dedup)
/// - **120Hz ProMotion `CADisplayLink`** with **true 0 Hz idle suspension** and **30 Hz native video pacing**
/// - **Native `NSTextInputClient`** (full macOS CJK IME, dead keys, dictation, emoji picker, Edit menu)
/// - **Strictly lazy `NSAccessibility`** projection (zero allocations when VoiceOver is off)
/// - **Unified H/V trackpad scroll axis disambiguation** + **trackpad pinch gestures**
@MainActor
public final class ZeroKitCanvasView: NSView, @preconcurrency NSTextInputClient, NSMenuItemValidation {
    public let compositor: Compositor
    public let renderContext: RenderContext
    public let metalLayer: CAMetalLayer

    /// Optional custom Metal render-pass hooks (`preGlass`, `postGlass`, `overlay`), forwarded to `compositor.renderHooks`.
    public var renderHooks: CompositorRenderHooks {
        get { compositor.renderHooks }
        set { compositor.renderHooks = newValue }
    }
    private let rootLayer: CALayer
    private var caBackdropLayer: CALayer?
    private var lumaProbeLayer: CALayer?
    private lazy var behindWindowLumaObserver = ZeroKitBackdropLumaObserver(initialIsLight: isLightMode) { [weak self] luma, isLight in
        guard let self else { return }
        self.liveBehindWindowLuma = luma
        self.liveAdaptiveGlassIsLight = isLight
        self.onBehindWindowLumaChanged?(luma, isLight)
        self.requestRender()
    }
    private lazy var externalLumaObserver = ZeroKitBackdropLumaObserver(initialIsLight: isLightMode)
    private var systemBackdropView: PassThroughDesktopGlassView?
    private var behindWindowBackdropView: NSVisualEffectView?
    private var lastBehindWindowRectPt: CGRect = .zero
    private var lastBehindWindowRadiusPt: CGFloat = 0

    /// Transparent passthrough host mounted lazily behind `metalLayer` (`zPosition = 0/1`)
    /// ONLY when a controller reports `hasLiveOverlayHosts == true` (keeps `subviews.count == 0` otherwise!).
    private final class PassthroughHostView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    private var liveMirrorContainer: PassthroughHostView?
    private var liveSceneContainer: PassthroughHostView?
    private var lastLiveSceneHasBg: Bool = false
    private var overlayHideGen: UInt64 = 0

    public private(set) lazy var axBridge = ZeroKitAccessibilityBridge(hostView: self)

    /// Controls live behind-window desktop blending (`opaque`, public `NSGlassEffectView`/`NSVisualEffectView`,
    /// or private QuartzCore `CABackdropLayer` + `CAFilter` keeping strictly `1 NSView`).
    public var behindWindowMode: ZeroKitBehindWindowMode = .opaque {
        didSet {
            if behindWindowMode != oldValue {
                applyBehindWindowMode()
                requestRender()
            }
        }
    }

    /// True if private `CABackdropLayer` is currently active as the behind-window backdrop.
    public var isUsingPrivateCABackdropLayer: Bool { caBackdropLayer != nil }

    /// When `true` and `behindWindowMode.isTranslucent`, enables QuartzCore `CABackdropLayer.tracksLuma`
    /// to stream live WindowServer behind-window luminance `[0.0...1.0]` directly into `RenderContext.behindWindowLuma`
    /// and `RenderContext.adaptiveGlassIsLight` across the composition gap (0 TCC permissions, 0 Hz idle).
    public var tracksBehindWindowLuma: Bool = false {
        didSet {
            if tracksBehindWindowLuma != oldValue {
                syncBehindWindowLumaTracking()
                requestRender()
            }
        }
    }

    /// Optional externally supplied behind-window luminance `[0.0...1.0]` (e.g. forwarded from a sibling
    /// `ZeroKitBackdropBlurView.onLumaChanged`) overriding `liveBehindWindowLuma`. Non-finite values are ignored.
    public var externalBehindWindowLuma: Float? = nil {
        didSet {
            if let v = externalBehindWindowLuma, v.isFinite {
                externalLumaObserver.ingestLuma(CGFloat(v))
            } else if externalBehindWindowLuma == nil {
                externalLumaObserver.reset(isLight: isLightMode)
            }
            if externalBehindWindowLuma != oldValue {
                requestRender()
            }
        }
    }

    /// Optional explicit stabilized polarity accompanying `externalBehindWindowLuma` (e.g. `blurView.isLightBackdrop`).
    /// When `nil`, `externalBehindWindowLuma` is automatically hysteresis-stabilized via `externalLumaObserver`.
    public var externalAdaptiveGlassIsLight: Bool? = nil {
        didSet {
            if externalAdaptiveGlassIsLight != oldValue {
                requestRender()
            }
        }
    }

    /// Convenience setter for forwarding `(luma, isLightBackdrop)` directly from `ZeroKitBackdropBlurView.onLumaChanged`.
    public func setExternalBehindWindowLuma(_ luma: Float?, isLightBackdrop: Bool? = nil) {
        self.externalAdaptiveGlassIsLight = isLightBackdrop
        self.externalBehindWindowLuma = luma
    }

    private func resolvedBehindWindowLumaState() -> (luma: Float?, isLight: Bool?) {
        if let ext = externalBehindWindowLuma, ext.isFinite {
            let clamped = max(0, min(1, ext))
            let polarity = externalAdaptiveGlassIsLight ?? externalLumaObserver.isLightBackdrop
            return (clamped, polarity)
        }
        return (liveBehindWindowLuma, liveAdaptiveGlassIsLight)
    }

    /// Latest live luminance `[0.0...1.0]` received from WindowServer `CABackdropLayer.tracksLuma`.
    public private(set) var liveBehindWindowLuma: Float? = nil

    /// Latest hysteresis-stabilized glass polarity from `tracksBehindWindowLuma`.
    public private(set) var liveAdaptiveGlassIsLight: Bool? = nil

    /// Optional callback fired whenever `tracksBehindWindowLuma` updates luminance or polarity.
    public var onBehindWindowLumaChanged: ((_ luma: Float, _ isLightBackdrop: Bool) -> Void)?

    public weak var controller: ZeroKitPageController? {
        didSet {
            if controller !== oldValue {
                if let oldCtrl = oldValue, oldCtrl.hasLiveOverlayHosts {
                    oldCtrl.teardownLiveOverlayHosts(mirrorContainer: liveMirrorContainer, sceneContainer: liveSceneContainer)
                }
                dismissContextMenu(animated: false)
                cancelActivePointerAndScrollTracking(for: oldValue)
                discardIMEIfNeeded(for: oldValue)
                hoveredElementID = nil
                focusedElementID = nil
                focusIsKeyboardDriven = false
                lastScene = nil
                sceneGeneration &+= 1
                axBridge.invalidateAll()
                refreshDraggedTypes()
                requestRender()
            }
        }
    }

    /// Optional shared GPU backdrop hub this canvas publishes its rendered scene texture into
    /// (zero CPU readback — pure GPU blit) so floating sibling canvases can refract it through Liquid Glass.
    public var sharedBackdropPublisher: ZeroKitBackdropShare? {
        didSet {
            if sharedBackdropPublisher !== oldValue {
                oldValue?.clear()
                configureBackdropSharePublisherHook()
                reconcileSharedBackdropSubscription()
                requestRender()
            }
        }
    }

    /// Optional shared GPU backdrop hub this canvas refracts through its Liquid Glass surfaces
    /// (e.g. a floating sidebar or HUD bar sitting above a primary scrollable stage).
    public var sharedBackdropSource: ZeroKitBackdropShare? {
        didSet {
            if sharedBackdropSource !== oldValue {
                reconcileSharedBackdropSubscription()
                requestRender()
            }
        }
    }
    private weak var observedBackdropSource: ZeroKitBackdropShare?
    private var sharedBackdropObserverToken: UUID?

    private func reconcileSharedBackdropSubscription() {
        if let tok = sharedBackdropObserverToken {
            observedBackdropSource?.removeObserver(tok)
            sharedBackdropObserverToken = nil
            observedBackdropSource = nil
        }
        if let src = sharedBackdropSource, src !== sharedBackdropPublisher {
            observedBackdropSource = src
            sharedBackdropObserverToken = src.addObserver { [weak self] in
                guard let self, self.window != nil, !self.isHiddenOrHasHiddenAncestor else { return }
                self.requestRender()
            }
        }
    }

    public var followSystemAppearance: Bool = true
    /// When `true` (default), `ctx.palette.accent` tracks macOS's live System Accent Color
    /// (`NSColor.controlAccentColor`) and automatically desaturates to graphite when unfocused.
    public var followSystemAccent: Bool = true {
        didSet {
            if followSystemAccent != oldValue { requestRender() }
        }
    }
    /// Enables 16-bit half-float Extended Dynamic Range (EDR / HDR) rendering on XDR MacBook Pro
    /// and Pro Display XDR panels (`pixelFormat = .rgba16Float`, `wantsExtendedDynamicRangeContent = true`).
    /// SDR colors remain 100% identical while HDR values (`RGB > 1.0`) glow above SDR white.
    public var enableEDR: Bool = false {
        didSet {
            guard enableEDR != oldValue else { return }
            compositor.enableEDR = enableEDR
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.pixelFormat = enableEDR ? .rgba16Float : .bgra8Unorm
            metalLayer.wantsExtendedDynamicRangeContent = enableEDR
            metalLayer.colorspace = CGColorSpace(name: enableEDR ? CGColorSpace.extendedDisplayP3 : CGColorSpace.displayP3)
            CATransaction.commit()
            requestRender(immediateWake: true)
        }
    }
    public var isLightMode: Bool = false {
        didSet {
            if isLightMode != oldValue { requestRender() }
        }
    }

    /// Optional passive hardware telemetry hooks (zero extra CADisplayLink or CAMetalLayer).
    public var onFramePresented: (@Sendable (_ presentedTime: CFTimeInterval, _ targetTimestamp: CFTimeInterval) -> Void)?
    public var onFrameCommitted: ((_ canvas: ZeroKitCanvasView, _ targetTimestamp: CFTimeInterval, _ willEnterIdle: Bool) -> Void)?
    public var onIdleStateChanged: ((_ isIdle: Bool) -> Void)?

    public private(set) var reduceMotion: Bool = false
    public private(set) var reduceTransparency: Bool = false
    public private(set) var increaseContrast: Bool = false
    /// Live macOS global Liquid Glass opacity/tint setting (`NSGlobalDomain.NSGlassTintAmount`: `0.0` = Clear, `0.5` = Default, `1.0` = Max Tinted).
    public private(set) var glassTintAmount: Float = 0.5

    /// Reads macOS 26/27's global Liquid Glass opacity/tint preference (`NSGlassTintAmount`), honoring per-process
    /// launch arguments (`-NSGlassTintAmount <0..1>`) first and synchronizing live `NSGlobalDomain` changes cleanly.
    public static func readSystemGlassTintAmount() -> Float {
        if let argVal = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["NSGlassTintAmount"] {
            if let num = argVal as? NSNumber {
                return max(0.0, min(1.0, num.floatValue))
            }
            if let str = argVal as? String, let f = Float(str) {
                return max(0.0, min(1.0, f))
            }
        }
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        if let raw = CFPreferencesCopyAppValue("NSGlassTintAmount" as CFString, kCFPreferencesAnyApplication) {
            if let num = raw as? NSNumber {
                return max(0.0, min(1.0, num.floatValue))
            }
            if let str = raw as? String, let f = Float(str) {
                return max(0.0, min(1.0, f))
            }
        }
        if let num = UserDefaults.standard.object(forKey: "NSGlassTintAmount") as? NSNumber {
            return max(0.0, min(1.0, num.floatValue))
        }
        return 0.5
    }

    public private(set) var lastScene: RenderScene?
    public private(set) var sceneGeneration: UInt64 = 0
    public private(set) var hoveredElementID: String?
    private var trackingHitID: String?
    private var trackingHitActionID: String?
    private var trackingHitRole: AXRole?
    private var trackingMouseDownPt: CGPoint = .zero
    private var trackingHitModifiers: KeyModifiers = []
    private var trackingHitClickCount: Int = 1
    private var isTrackingHitInside: Bool = false
    /// Semantic ID of the button/control currently pressed while the pointer remains inside its bounds.
    public var pressedElementID: String? { isTrackingHitInside ? trackingHitID : nil }
    /// True while a mouseDown-to-mouseUp button press tracking session is active.
    public var isTrackingButton: Bool { trackingHitID != nil }
    /// True ONLY when focus came from keyboard/VoiceOver navigation (prevents sticky focus rings on mouse click).
    public private(set) var focusIsKeyboardDriven: Bool = false
    /// Visual focus ring ID passed to `buildScene`: matches macOS HIG where mouse clicks on
    /// buttons/tabs/controls never leave sticky blue focus rings — focus rings appear ONLY on
    /// keyboard/VoiceOver navigation (`focusIsKeyboardDriven`) or inside an active text input field.
    public var visibleFocusedElementID: String? {
        if focusIsKeyboardDriven { return focusedElementID }
        if let activeTextID = controller?.activeTextInputContext?.id, activeTextID == focusedElementID {
            return activeTextID
        }
        return nil
    }
    public var focusedElementID: String? {
        didSet {
            if focusedElementID != oldValue {
                controller?.handleAccessibilityFocusChanged(to: focusedElementID)
                axBridge.notifyFocusChanged()
            }
        }
    }
    /// Minimum zOrder of any open modal overlay (pure-Metal context menu or controller modal popover).
    public var activeModalMinZOrder: Int? {
        if activeContextMenu != nil { return 9100 }
        if let z = controller?.modalMinZOrder { return z }
        if controller?.isModalOverlayOpen == true { return 190 }
        return nil
    }
    /// When `true` (e.g. floating HUD bar), clicking controls never steals first responder from the active page.
    public var refusesFirstResponderOnMouseDown: Bool = false
    /// Explicit minimum leading safe area in points (e.g. floating sidebar clearance), sprung at 120Hz.
    public private(set) var minimumLeadingSafeAreaPt: CGFloat = 0
    private var leadingSafeAreaSpring = Spring1D.apple(response: 0.28, dampingFraction: 0.90, initial: 0, epsilon: 0.05)
    private var hasInitializedLeadingSafeArea: Bool = false

    public func setMinimumLeadingSafeAreaPt(_ value: CGFloat, animated: Bool = true) {
        let clamped = max(0, value)
        guard abs(clamped - minimumLeadingSafeAreaPt) > 0.05 || !hasInitializedLeadingSafeArea else { return }
        minimumLeadingSafeAreaPt = clamped
        if !hasInitializedLeadingSafeArea || !animated || reduceMotion {
            hasInitializedLeadingSafeArea = true
            leadingSafeAreaSpring.snap(to: Float(clamped))
        } else {
            leadingSafeAreaSpring.target = Float(clamped)
        }
        requestRender(immediateWake: true)
    }

    public var effectiveLeadingSafeAreaPt: CGFloat {
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let systemLeading = isRTL ? safeAreaInsets.right : safeAreaInsets.left
        return max(systemLeading, CGFloat(max(0, leadingSafeAreaSpring.value)))
    }

    public var effectiveTrailingSafeAreaPt: CGFloat {
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        return isRTL ? safeAreaInsets.left : safeAreaInsets.right
    }

    public private(set) var lastScrollEventInvertedFromDevice: Bool = false
    public var isContextMenuOpen: Bool { activeContextMenu != nil }
    private var activeContextMenu: ZeroKitContextMenuOverlay?
    private var contextMenuOriginModalZOrder: Int = 0
    private var lastReportedVisible: Bool?

    // Tooltips & Pure-Metal 120Hz macOS overlay scrollbar state
    private var lastToolTipSignature: Int = 0
    private var toolTipStringsByTag: [NSView.ToolTipTag: String] = [:]
    private var scrollerFadeWorkItem: DispatchWorkItem?
    private var isScrollerVisible: Bool = false
    private var scrollerAlpha: Float = 0
    private var scrollerHoverProgress: Float = 0
    private var isScrollerHovered: Bool = false
    private var isDraggingScroller: Bool = false
    private var scrollerDragGrabOffsetY: CGFloat = 0
    private var lastScrollerTrackRectPt: CGRect = .zero
    private var lastScrollerKnobRectPt: CGRect = .zero
    private var lastScrollerHitRectPt: CGRect = .zero
    private var scrollHoverRecheckWorkItem: DispatchWorkItem?
    private var hoverExitGraceWorkItem: DispatchWorkItem?
    private var pendingHoverGraceRegion: HitRegion?
    public private(set) var pointerPt: CGPoint?
    /// Posts a live VoiceOver announcement on macOS (e.g. "Saved", "3 items selected", "Zoom 150%").
    public func announceForAccessibility(_ message: String, priority: NSAccessibilityPriorityLevel = .medium) {
        axBridge.announce(message, priority: priority)
    }

    public func setSyntheticPointer(_ pt: CGPoint?, hoveredID: String? = nil) {
        self.pointerPt = pt
        self.hoveredElementID = hoveredID
    }
    public private(set) var renderedFrameCount: Int = 0
    /// Per-view slow-motion / time-scale debugging multiplier (`1.0` = real-time, `1.0 / 3.0` = 3× slow-mo).
    /// Multiplies with process-wide `ZeroKitDebug.animationTimeScale` inside the display-link step loop.
    public var debugTimeScale: Float = 1.0
    /// Combined clamped time-scale (`debugTimeScale * ZeroKitDebug.animationTimeScale`) applied at each display-link tick.
    public var effectiveAnimationTimeScale: Float {
        let clampedView: Float = debugTimeScale.isFinite ? max(0.01, min(10.0, debugTimeScale)) : 1.0
        return max(0.005, min(10.0, clampedView * ZeroKitDebug.animationTimeScale))
    }
    public private(set) var lastStepMs: Double = 0
    public private(set) var lastSceneBuildMs: Double = 0
    /// Total main-thread app work for the most recent frame (`step + layout + buildScene + finishScene + Metal encode`).
    public var lastTotalAppWorkMs: Double { lastStepMs + lastSceneBuildMs + compositor.lastMetrics.cpuEncodeMs }
    public private(set) var synchronousResizeFrames: Int = 0
    public private(set) var idleSuspensionCount: Int = 0
    public private(set) var isIdleSuspended: Bool = false
    public private(set) var liveFPS: Double = 0
    public private(set) var frameIntervalHistoryMs: [Double] = []
    public var isDisplayLinkPaused: Bool { isIdleSuspended || (displayLink?.isPaused ?? true) }

    public static let disabledLayerActions: [String: CAAction] = [
        "bounds": NSNull(),
        "position": NSNull(),
        "frame": NSNull(),
        "contents": NSNull(),
        "contentsScale": NSNull(),
        "contentsGravity": NSNull(),
        "drawableSize": NSNull(),
        "isOpaque": NSNull(),
        "opacity": NSNull(),
        "hidden": NSNull(),
        "cornerRadius": NSNull(),
        "backgroundColor": NSNull()
    ]

    /// Set `true` during a programmatic window-resize sweep so `CAMetalLayer.presentsWithTransaction`
    /// stays latched continuously (matching manual `inLiveResize`) instead of toggling per frame.
    public var isProgrammaticLiveResize: Bool = false {
        didSet {
            guard isProgrammaticLiveResize != oldValue else { return }
            if isProgrammaticLiveResize {
                syncPresentRestoreGen &+= 1
                metalLayer.maximumDrawableCount = 3
                metalLayer.presentsWithTransaction = true
                requestRender()
            } else {
                if !inLiveResize {
                    metalLayer.presentsWithTransaction = false
                    metalLayer.maximumDrawableCount = 2
                    let scale = currentBackingScale()
                    let pxW = max(4, Int((bounds.width * CGFloat(scale)).rounded()))
                    let pxH = max(4, Int((bounds.height * CGFloat(scale)).rounded()))
                    compositor.trimOversizedTargets(currentPxW: pxW, currentPxH: pxH)
                }
                requestRender()
            }
        }
    }

    private var effectiveLiveResize: Bool { inLiveResize || isProgrammaticLiveResize }

    private var displayLink: CADisplayLink?
    private var displayLinkProxy: WeakDisplayLinkProxy?
    private var caretBlinkTimer: Timer?
    private var caretBlinkStartTime: CFTimeInterval = CACurrentMediaTime()
    /// After 10.6s (~10 full blink cycles) with no editing, settle the caret solid-visible so
    /// Metal sees 0 render passes/s and Apple's GPU driver releases its ~193 MB idle driver heap.
    public var caretBlinkSettleSeconds: CFTimeInterval = 10.6
    private var idleReclaimWorkItem: DispatchWorkItem?
    /// Skip one display-link tick when `nextDrawable()` blocks > 0.5*vsync while CPU/GPU work was fast,
    /// draining a full 2-drawable queue immediately instead of riding a 1-frame latency penalty.
    private var pendingDrawableDrainSkip: Bool = false
    private var appNapActivityToken: NSObjectProtocol?
    public private(set) var isCaretBlinkVisible: Bool = true
    private var isDirty: Bool = true
    private var isRenderingFrame: Bool = false
    private var syncPresentRestoreGen: UInt64 = 0
    private var lastTickTime: CFTimeInterval = 0
    private var lastPhysicsStepTime: CFTimeInterval = 0
    private var lastActivityTime: CFTimeInterval = CACurrentMediaTime()
    private var lastSyncResizeSizePx: (Int, Int) = (0, 0)
    private var lastSyncResizeTime: CFTimeInterval = 0
    private var lastVideoDrawTime: CFTimeInterval = 0
    private var recentFrameTimestamps: [CFTimeInterval] = []
    private var isPointerDragging: Bool = false
    private var lastScrollTime: CFTimeInterval = 0
    private var scrollAxisLock: ScrollAxisLock = .undecided
    private var scrollAccumDX: Float = 0
    private var scrollAccumDY: Float = 0
    private var scrollSignedDX: Float = 0
    private var scrollSignedDY: Float = 0
    private var scrollGestureDispatchedBegan: Bool = false
    private var isStatelessScrollActive: Bool = false
    private var isMomentumScrollActive: Bool = false
    private var scrollStatelessEndWorkItem: DispatchWorkItem?
    private var trackingAreaRef: NSTrackingArea?
    private var startTime: CFTimeInterval = CACurrentMediaTime()

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        behindWindowMode == .transparentOverlay ? true : super.acceptsFirstMouse(for: event)
    }

    /// Shared GPU pool (`GlyphAtlas`, `MTLCommandQueue`, compiled PSOs, and shared `TexturePool`) backing this canvas.
    public var sharedPool: ZeroKitSharedPool { compositor.resources }

    /// Convenience accessor for the cross-window shared `TexturePool` attached to `sharedPool`.
    public var sharedTexturePool: TexturePool { compositor.resources.sharedTexturePool() }

    /// Captures a one-shot Pass 0 GPU snapshot texture (backdrop + layers `0...2` without shell chrome)
    /// for navigation transitions (e.g. freezing/dimming/scaling down an outgoing page behind an expanding detail morph).
    /// Uses a fast GPU blit from `sceneTex` when available; if the last frame took the single-pass path,
    /// released transient geometry storage, or reset `GlyphAtlas` during idle reclaim, cleanly rebuilds
    /// a temporary Pass 0 scene without mutating `lastScene`, `hitRegions`, or controller state.
    public func snapshotSceneTexture() -> MTLTexture? {
        if let fastBlit = compositor.snapshotSceneTexture() {
            return fastBlit
        }
        if let scene = lastScene,
           scene.hasRetainedGeometry,
           scene.atlasGeneration == compositor.atlas.generation,
           let snap = compositor.snapshotSceneTexture(from: scene) {
            return snap
        }
        guard let ctrl = controller, bounds.width > 1, bounds.height > 1 else {
            return nil
        }
        let now = CACurrentMediaTime()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame(now: now)
        let scale = lastScene?.scale ?? Float(window?.backingScaleFactor ?? (metalLayer.contentsScale > 0 ? metalLayer.contentsScale : (NSScreen.main?.backingScaleFactor ?? 2.0)))
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let topSafe = max(safeAreaInsets.top, ctrl.minimumTopSafeAreaPt)
        let textScale = Float(max(0.85, min(1.85, NSFont.preferredFont(forTextStyle: .body).pointSize / 13.0)))
        let sysAccent: SIMD4<Float>? = followSystemAccent ? readSystemAccentColor() : nil
        let tempCtx = RenderContext(atlas: compositor.atlas)
        tempCtx.followSystemAccent = followSystemAccent
        tempCtx.beginFrame(
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLightMode,
            time: Float(now - startTime),
            isRTL: isRTL,
            leadingSafeAreaPt: effectiveLeadingSafeAreaPt,
            trailingSafeAreaPt: effectiveTrailingSafeAreaPt,
            topSafeAreaPt: topSafe,
            isWindowKey: window?.isKeyWindow ?? true,
            textScale: textScale,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion,
            glassTintAmount: glassTintAmount,
            behindWindowLuma: resolvedBehindWindowLumaState().luma,
            adaptiveGlassIsLight: resolvedBehindWindowLumaState().isLight,
            systemAccentColor: sysAccent,
            pressedElementID: pressedElementID
        )
        tempCtx.activeModalMinZOrder = activeModalMinZOrder
        ctrl.buildScene(
            ctx: tempCtx,
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hoveredElementID,
            focusedID: visibleFocusedElementID,
            pointerPt: pointerPt
        )
        let freshScene = tempCtx.finishScene()
        return compositor.snapshotSceneTexture(from: freshScene)
    }

    internal func releaseLastSceneGeometryForTesting() {
        lastScene?.releaseGeometryStorage()
    }

    public init(
        frame: NSRect = .zero,
        device: MTLDevice? = nil,
        shaderOverride: ShaderLibraryOverride? = nil,
        sharedPool: ZeroKitSharedPool? = nil
    ) throws {
        let comp: Compositor
        let dev: MTLDevice
        if let pool = sharedPool {
            comp = Compositor(resources: pool, symbolRasterizer: MacSymbolRasterizer.rasterizer)
            dev = pool.device
        } else {
            guard let resolvedDev = device ?? MTLCreateSystemDefaultDevice() else {
                throw CompositorError.failedToCreateCommandQueue
            }
            comp = try Compositor(device: resolvedDev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: shaderOverride)
            dev = resolvedDev
        }
        self.compositor = comp
        self.renderContext = RenderContext(atlas: comp.atlas)

        let root = CALayer()
        root.actions = Self.disabledLayerActions
        root.backgroundColor = nil
        self.rootLayer = root

        let layer = CAMetalLayer()
        layer.device = dev
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        layer.framebufferOnly = true
        // Double-buffered (2 drawables) at rest/normal scrolling saves 15–45 MB of Retina IOSurface memory;
        // dynamically bumped to 3 drawables during live resize so `presentsWithTransaction = true` never starves `nextDrawable()`!
        layer.maximumDrawableCount = 2
        layer.isOpaque = true
        layer.isGeometryFlipped = true
        layer.contentsGravity = .bottomLeft
        layer.zPosition = 10
        layer.actions = Self.disabledLayerActions
        self.metalLayer = layer
        root.addSublayer(layer)

        super.init(frame: frame)

        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        layerContentsPlacement = .topLeft
        rootLayer.needsDisplayOnBoundsChange = true
        metalLayer.needsDisplayOnBoundsChange = true

        let pinch = NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnification(_:)))
        addGestureRecognizer(pinch)

        refreshSystemAccessibilityPreferences(notifyController: false)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        displayLink?.invalidate()
        caretBlinkTimer?.invalidate()
        idleReclaimWorkItem?.cancel()
        scrollerFadeWorkItem?.cancel()
        scrollHoverRecheckWorkItem?.cancel()
        hoverExitGraceWorkItem?.cancel()
        if let tok = sharedBackdropObserverToken, let src = observedBackdropSource {
            Task { @MainActor in src.removeObserver(tok) }
        }
        if let token = appNapActivityToken {
            ProcessInfo.processInfo.endActivity(token)
        }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    private func configureBackdropSharePublisherHook() {
        guard sharedBackdropPublisher != nil else {
            compositor.onSceneTextureReady = nil
            return
        }
        compositor.onSceneTextureReady = { [weak self] cmdBuf, sTex, viewportPx in
            MainActor.assumeIsolated {
                guard let self, let pub = self.sharedBackdropPublisher else { return }
                let copyW = min(viewportPx.x, sTex.width)
                let copyH = min(viewportPx.y, sTex.height)
                guard copyW > 1, copyH > 1,
                      let dst = pub.ensureTexture(device: self.compositor.device, widthPx: copyW, heightPx: copyH, pixelFormat: sTex.pixelFormat),
                      let blit = cmdBuf.makeBlitCommandEncoder() else { return }
                blit.copy(
                    from: sTex,
                    sourceSlice: 0,
                    sourceLevel: 0,
                    sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                    sourceSize: MTLSize(width: copyW, height: copyH, depth: 1),
                    to: dst,
                    destinationSlice: 0,
                    destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
                blit.endEncoding()
            }
        }
    }

    private func readSystemAccentColor() -> SIMD4<Float> {
        var resolved: NSColor?
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = NSColor.controlAccentColor.usingColorSpace(.displayP3)
                ?? NSColor.controlAccentColor.usingColorSpace(.sRGB)
        }
        guard let rgbColor = resolved else {
            return SIMD4<Float>(0.0, 0.478, 1.0, 1.0)
        }
        var r: CGFloat = 0, g: CGFloat = 0.478, b: CGFloat = 1.0, a: CGFloat = 1.0
        rgbColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD4<Float>(Float(r), Float(g), Float(b), 1.0)
    }

    /// Re-registers accepted drag-and-drop pasteboard types from `controller.acceptedDragTypes`.
    public func refreshDraggedTypes() {
        unregisterDraggedTypes()
        if let types = controller?.acceptedDragTypes, !types.isEmpty {
            registerForDraggedTypes(types)
        }
    }

    public func cancelActiveInteractionsForModal() {
        dismissContextMenu(animated: false)
        cancelActivePointerAndScrollTracking()
        if hasMarkedText() {
            inputContext?.discardMarkedText()
        }
    }

    @discardableResult
    private func dismissStaleContextMenuIfBlockedByModal() -> Bool {
        guard activeContextMenu != nil else { return false }
        let currentModalZ = controller?.modalMinZOrder ?? (controller?.isModalOverlayOpen == true ? 190 : 0)
        if currentModalZ > contextMenuOriginModalZOrder {
            dismissContextMenu(animated: false)
            return true
        }
        return false
    }

    private func isActionAllowedByActiveModal(actionID: String) -> Bool {
        guard let minZ = activeModalMinZOrder else { return true }
        guard let region = lastScene?.hitRegions.first(where: { $0.actionID == actionID || $0.id == actionID }) else { return false }
        return region.zOrder >= minZ
    }

    private func cancelActivePointerAndScrollTracking(for targetController: ZeroKitPageController? = nil) {
        let ctrl = targetController ?? controller
        let hadPress = (trackingHitID != nil)
        let wasDragging = isPointerDragging
        let hadActiveScroll = scrollGestureDispatchedBegan || isStatelessScrollActive
        let hadMomentumScroll = isMomentumScrollActive
        let prevScrollLock = scrollAxisLock
        isPointerDragging = false
        isDraggingScroller = false
        trackingHitID = nil
        trackingHitActionID = nil
        trackingHitRole = nil
        isTrackingHitInside = false
        scrollStatelessEndWorkItem?.cancel()
        scrollStatelessEndWorkItem = nil
        isStatelessScrollActive = false
        isMomentumScrollActive = false
        scrollAxisLock = .undecided
        scrollAccumDX = 0
        scrollAccumDY = 0
        scrollSignedDX = 0
        scrollSignedDY = 0
        scrollGestureDispatchedBegan = false
        if hadActiveScroll {
            switch prevScrollLock {
            case .horizontal(let zoneID):
                ctrl?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: .cancelled, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
            case .vertical, .undecided:
                ctrl?.handleVerticalScroll(deltaY: 0, phase: .cancelled, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
            }
        } else if hadMomentumScroll {
            switch prevScrollLock {
            case .horizontal(let zoneID):
                ctrl?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: [], momentumPhase: .cancelled, isPrecise: true, viewportPt: bounds.size)
            case .vertical, .undecided:
                ctrl?.handleVerticalScroll(deltaY: 0, phase: [], momentumPhase: .cancelled, isPrecise: true, viewportPt: bounds.size)
            }
        }
        if wasDragging {
            ctrl?.cancelActiveGestures()
        }
        if hadPress || hadActiveScroll || hadMomentumScroll {
            requestRender()
        }
    }

    public func discardIMEIfNeeded() {
        discardIMEIfNeeded(for: controller)
    }

    private func discardIMEIfNeeded(for targetController: ZeroKitPageController?) {
        if let textInput = targetController?.textInputDelegate, textInput.hasMarkedText() {
            textInput.discardMarkedText()
            inputContext?.discardMarkedText()
        } else if targetController?.readActiveTextEditor()?.hasMarkedText == true {
            targetController?.mutateActiveTextEditor { $0.unmarkText() }
            inputContext?.discardMarkedText()
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if let controller, !controller.hitTestContains(pointPt: local) {
            return nil
        }
        let leadingSafe = effectiveLeadingSafeAreaPt
        if userInterfaceLayoutDirection == .rightToLeft {
            if leadingSafe > 0.5 && local.x > bounds.width - leadingSafe { return nil }
        } else {
            if leadingSafe > 0.5 && local.x < leadingSafe { return nil }
        }
        return super.hitTest(point)
    }

    /// Recursively counts all live `NSView` instances hosted inside this view's `window.contentView`.
    public func totalWindowNSViewCount() -> Int {
        guard let root = window?.contentView else { return 1 }
        func countViews(_ v: NSView) -> Int {
            1 + v.subviews.reduce(0) { $0 + countViews($1) }
        }
        return countViews(root)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        handleSystemGlassPreferenceChanged()
        guard followSystemAppearance else { return }
        let match = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        let light = (match == .aqua)
        if isLightMode != light {
            isLightMode = light
        }
    }

    @objc private func handleWorkspaceAccessibilityChange() {
        refreshSystemAccessibilityPreferences(notifyController: true)
        applyBehindWindowMode()
        requestRender()
    }

    private func refreshSystemAccessibilityPreferences(notifyController: Bool) {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        glassTintAmount = Self.readSystemGlassTintAmount()
        if notifyController {
            controller?.handleSystemPreferencesChanged(
                reduceMotion: reduceMotion,
                reduceTransparency: reduceTransparency,
                increaseContrast: increaseContrast
            )
        }
    }

    @objc private func handleSystemGlassPreferenceChanged() {
        let updated = Self.readSystemGlassTintAmount()
        if abs(updated - glassTintAmount) > 0.0005 {
            glassTintAmount = updated
            requestRender(immediateWake: true)
        } else {
            // Guard against tiny cfprefsd flush lag when SkyLight/AppKit fires the glass
            // preference notification immediately before NSGlobalDomain finishes committing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                guard let self else { return }
                let deferred = Self.readSystemGlassTintAmount()
                if abs(deferred - self.glassTintAmount) > 0.0005 {
                    self.glassTintAmount = deferred
                    self.requestRender(immediateWake: true)
                }
            }
        }
    }

    public override func makeBackingLayer() -> CALayer {
        rootLayer
    }

    private func applyBehindWindowMode() {
        let effectiveMode: ZeroKitBehindWindowMode = (behindWindowMode == .transparentOverlay)
            ? .transparentOverlay
            : (reduceTransparency ? .opaque : behindWindowMode)
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch effectiveMode {
        case .opaque:
            if let bd = caBackdropLayer {
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: bd, enabled: false, delegate: nil)
                bd.removeFromSuperlayer()
                caBackdropLayer = nil
            }
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            metalLayer.isOpaque = true
            window?.isOpaque = true
            window?.backgroundColor = NSColor(red: 0.048, green: 0.052, blue: 0.064, alpha: 1.0)

        case .transparentOverlay:
            if let bd = caBackdropLayer {
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: bd, enabled: false, delegate: nil)
                bd.removeFromSuperlayer()
                caBackdropLayer = nil
            }
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            metalLayer.isOpaque = false
            window?.isOpaque = false
            window?.backgroundColor = .clear

        case .systemDesktopGlass:
            if let bd = caBackdropLayer {
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: bd, enabled: false, delegate: nil)
                bd.removeFromSuperlayer()
                caBackdropLayer = nil
            }
            mountSystemDesktopGlassIfNeeded()
            metalLayer.isOpaque = false
            window?.isOpaque = false
            window?.backgroundColor = .clear

        case .caBackdropLayer(let blurRadius, let saturation):
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            if let existing = caBackdropLayer {
                ZeroKitCABackdropFactory.updateFilters(on: existing, blurRadius: blurRadius, saturation: saturation)
                existing.frame = bounds
            } else if let created = ZeroKitCABackdropFactory.makeBackdropLayer(blurRadius: blurRadius, saturation: saturation) {
                created.frame = bounds
                created.zPosition = 0
                rootLayer.insertSublayer(created, below: metalLayer)
                caBackdropLayer = created
            } else {
                // Graceful fallback to public macOS Desktop Glass if private SPI is unavailable
                mountSystemDesktopGlassIfNeeded()
            }
            metalLayer.isOpaque = false
            window?.isOpaque = false
            window?.backgroundColor = .clear
        }

        CATransaction.commit()
        syncBehindWindowLumaTracking()
        window?.invalidateShadow()
    }

    private func syncBehindWindowLumaTracking() {
        let effectiveMode: ZeroKitBehindWindowMode = (behindWindowMode == .transparentOverlay)
            ? .transparentOverlay
            : (reduceTransparency ? .opaque : behindWindowMode)
        let shouldTrack = tracksBehindWindowLuma && effectiveMode.isTranslucent

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if !shouldTrack {
            behindWindowLumaObserver.activeLayer = nil
            if let bd = caBackdropLayer {
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: bd, enabled: false, delegate: nil)
            }
            if let probe = lumaProbeLayer {
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: probe, enabled: false, delegate: nil)
                probe.removeFromSuperlayer()
                lumaProbeLayer = nil
            }
            behindWindowLumaObserver.reset(isLight: isLightMode)
            liveBehindWindowLuma = nil
            liveAdaptiveGlassIsLight = nil
        } else if let bd = caBackdropLayer {
            // Piggyback directly on the active CABackdropLayer with zero extra layer cost
            if let probe = lumaProbeLayer {
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: probe, enabled: false, delegate: nil)
                probe.removeFromSuperlayer()
                lumaProbeLayer = nil
            }
            behindWindowLumaObserver.activeLayer = bd
            _ = ZeroKitCABackdropFactory.configureLumaTracking(on: bd, enabled: true, delegate: behindWindowLumaObserver)
        } else {
            // Lightweight invisible `captureOnly` probe for `.transparentOverlay` / `.systemDesktopGlass`
            if lumaProbeLayer == nil, let created = ZeroKitCABackdropFactory.makeLumaProbeLayer(windowServerAware: true) {
                created.frame = bounds
                created.zPosition = -1
                rootLayer.insertSublayer(created, below: metalLayer)
                lumaProbeLayer = created
            }
            if let probe = lumaProbeLayer {
                probe.frame = bounds
                behindWindowLumaObserver.activeLayer = probe
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: probe, enabled: true, delegate: behindWindowLumaObserver)
            }
        }

        CATransaction.commit()
    }

    private func mountSystemDesktopGlassIfNeeded() {
        if systemBackdropView == nil {
            let v = PassThroughDesktopGlassView(frame: bounds)
            v.autoresizingMask = [.width, .height]
            v.layer?.zPosition = -10
            addSubview(v, positioned: .below, relativeTo: nil)
            systemBackdropView = v
        } else {
            systemBackdropView?.frame = bounds
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        clearInteractiveControlClick()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        guard let win = window else {
            dismissContextMenu(animated: false)
            cancelActivePointerAndScrollTracking()
            stopDisplayLink()
            endAppNapOptOut()
            compositor.enterIdleMemoryReclaim()
            sharedBackdropPublisher?.clear()
            reportVisibility(false)
            return
        }
        NotificationCenter.default.addObserver(self, selector: #selector(handleBackingChange), name: NSWindow.didChangeBackingPropertiesNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleScreenChange), name: NSWindow.didChangeScreenNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleWindowMove), name: NSWindow.didMoveNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleKeyWindowChange), name: NSWindow.didBecomeKeyNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleKeyWindowChange), name: NSWindow.didResignKeyNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleOcclusionChange), name: NSWindow.didChangeOcclusionStateNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleWillMiniaturize), name: NSWindow.willMiniaturizeNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleWillMiniaturize), name: NSWindow.didMiniaturizeNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleDidDeminiaturize), name: NSWindow.didDeminiaturizeNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSystemColorsChanged), name: NSColor.systemColorsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSystemGlassPreferenceChanged), name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSystemGlassPreferenceChanged), name: Notification.Name("NSGlassEffectDiffusionDidChangeNotification"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleSystemGlassPreferenceChanged), name: Notification.Name("kSLSCoordinatedGlassAppearanceSettingsChangeNotificationName"), object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleSystemGlassPreferenceChanged), name: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleSystemGlassPreferenceChanged), name: Notification.Name("AppleColorPreferencesChangedNotification"), object: nil, suspensionBehavior: .deliverImmediately)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(handleSystemGlassPreferenceChanged), name: Notification.Name("AppleNoRedisplayAppearancePreferenceChanged"), object: nil, suspensionBehavior: .deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemGlassPreferenceChanged),
            name: Notification.Name("NSGlassEffectDiffusionDidChangeNotification"),
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWorkspaceAccessibilityChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleScreenChange),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleScreenChange),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
        if followSystemAppearance {
            let match = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            isLightMode = (match == .aqua)
        }
        refreshSystemAccessibilityPreferences(notifyController: true)
        applyBehindWindowMode()
        beginAppNapOptOutIfNeeded()
        setupDisplayLinkIfNeeded()
        reportVisibility(!isHiddenOrHasHiddenAncestor && win.isVisible && !win.isMiniaturized && win.occlusionState.contains(.visible))
        presentAtomically(reason: .windowAttach)
    }

    private func reportVisibility(_ visible: Bool) {
        guard lastReportedVisible != visible else { return }
        lastReportedVisible = visible
        if !visible {
            cancelActivePointerAndScrollTracking()
        }
        controller?.handleVisibilityChanged(isVisible: visible)
    }

    private func beginAppNapOptOutIfNeeded() {
        guard appNapActivityToken == nil else { return }
        // Opt out of macOS App Nap timer throttling (eliminates cold-wake scroll stutter after idle)
        // while still allowing normal idle system sleep.
        appNapActivityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "ZeroKit 120Hz interactive Metal UI"
        )
    }

    private func endAppNapOptOut() {
        if let token = appNapActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            appNapActivityToken = nil
        }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        stopDisplayLink()
        endAppNapOptOut()
        compositor.enterIdleMemoryReclaim()
        reportVisibility(false)
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        beginAppNapOptOutIfNeeded()
        setupDisplayLinkIfNeeded()
        reportVisibility(window?.isVisible == true && window?.isMiniaturized == false && window?.occlusionState.contains(.visible) == true)
        requestRender()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    // MARK: - Synchronous Live Resize & Mixed-DPI Lock

    public override func setFrameSize(_ newSize: NSSize) {
        let changed = (newSize != frame.size)
        super.setFrameSize(newSize)
        if changed && window != nil {
            presentAtomically(reason: .liveResize)
        }
    }

    public override func updateLayer() {
        if window != nil {
            presentAtomically(reason: .liveResize)
        }
    }

    public override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        metalLayer.maximumDrawableCount = 3
        metalLayer.presentsWithTransaction = true
    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        metalLayer.presentsWithTransaction = false
        metalLayer.maximumDrawableCount = 2
        let scale = currentBackingScale()
        let pxW = max(4, Int((bounds.width * CGFloat(scale)).rounded()))
        let pxH = max(4, Int((bounds.height * CGFloat(scale)).rounded()))
        compositor.trimOversizedTargets(currentPxW: pxW, currentPxH: pxH)
        inputContext?.invalidateCharacterCoordinates()
        requestRender(immediateWake: true)
    }

    @objc private func handleBackingChange() {
        presentAtomically(reason: .backingChange)
        inputContext?.invalidateCharacterCoordinates()
    }

    @objc private func handleScreenChange() {
        // Rebind CADisplayLink to the new display's refresh rate (e.g. 60Hz <-> 120Hz ProMotion)
        let wasPaused = displayLink?.isPaused ?? true
        stopDisplayLink()
        setupDisplayLinkIfNeeded()
        displayLink?.isPaused = wasPaused
        presentAtomically(reason: .backingChange)
        inputContext?.invalidateCharacterCoordinates()
    }

    @objc private func handleWindowMove() {
        inputContext?.invalidateCharacterCoordinates()
    }

    @objc private func handleKeyWindowChange() {
        if window?.isKeyWindow == false {
            dismissContextMenu(animated: false)
            cancelActivePointerAndScrollTracking()
        } else {
            glassTintAmount = Self.readSystemGlassTintAmount()
        }
        isCaretBlinkVisible = true
        caretBlinkStartTime = CACurrentMediaTime()
        syncCaretBlinkTimer()
        requestRender()
    }

    @objc private func handleSystemColorsChanged() {
        glassTintAmount = Self.readSystemGlassTintAmount()
        requestRender()
    }

    @objc private func handleOcclusionChange() {
        guard let win = window else { return }
        if !win.occlusionState.contains(.visible) {
            pauseDisplayLinkForIdle(renderFinalIdleFrame: false, countAsIdleRest: false)
            endAppNapOptOut()
            compositor.enterIdleMemoryReclaim()
            reportVisibility(false)
        } else {
            beginAppNapOptOutIfNeeded()
            reportVisibility(!isHiddenOrHasHiddenAncestor && win.isVisible && !win.isMiniaturized)
            requestRender()
        }
    }

    @objc private func handleWillMiniaturize() {
        pauseDisplayLinkForIdle(renderFinalIdleFrame: false, countAsIdleRest: false)
        endAppNapOptOut()
        compositor.enterIdleMemoryReclaim()
        reportVisibility(false)
    }

    @objc private func handleDidDeminiaturize() {
        beginAppNapOptOutIfNeeded()
        reportVisibility(window?.isVisible == true && window?.occlusionState.contains(.visible) == true)
        requestRender()
    }

    private func currentBackingScale() -> Float {
        Float(max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0))
    }

    private func syncLayerGeometry() -> (pxW: Int, pxH: Int, scale: Float) {
        let scale = currentBackingScale()
        let w = max(1.0, bounds.width)
        let h = max(1.0, bounds.height)
        let pxW = max(4, Int((w * CGFloat(scale)).rounded()))
        let pxH = max(4, Int((h * CGFloat(scale)).rounded()))
        let targetBounds = CGRect(origin: .zero, size: CGSize(width: w, height: h))
        if metalLayer.frame != targetBounds {
            metalLayer.frame = targetBounds
        }
        if let bd = caBackdropLayer, bd.frame != targetBounds {
            bd.frame = targetBounds
        }
        if let probe = lumaProbeLayer, probe.frame != targetBounds {
            probe.frame = targetBounds
        }
        if abs(metalLayer.contentsScale - CGFloat(scale)) > 0.001 {
            metalLayer.contentsScale = CGFloat(scale)
        }
        let target = CGSize(width: pxW, height: pxH)
        if metalLayer.drawableSize != target {
            metalLayer.drawableSize = target
        }
        return (pxW, pxH, scale)
    }

    /// Synchronously presents one Metal frame with `presentsWithTransaction` so window swaps (e.g. Shatter overlay) have zero flash.
    @discardableResult
    public func presentSynchronously(force: Bool = true) -> Bool {
        presentAtomically(reason: force ? .forcedSync : .windowAttach)
    }

    private enum AtomicReason {
        case windowAttach, liveResize, backingChange, forcedSync
    }

    @discardableResult
    private func presentAtomically(reason: AtomicReason) -> Bool {
        guard bounds.width > 1, bounds.height > 1, !isRenderingFrame else { return false }
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        let geom = syncLayerGeometry()
        let now = CACurrentMediaTime()
        // Deduplicate back-to-back windowAttach / setFrameSize / updateLayer synchronous presents for the exact same size
        if (reason == .liveResize || reason == .windowAttach) && lastSyncResizeSizePx == (geom.pxW, geom.pxH) && (now - lastSyncResizeTime) < 0.032 {
            return false
        }
        // Keep 120 Hz animations (e.g. Reflow Auto-Drift, Orbit, Springs) running smoothly during live window resize!
        let stepDt: Float
        if reason == .liveResize {
            let rawDt = Float(max(1.0 / 240.0, min(1.0 / 20.0, lastPhysicsStepTime > 0 ? (now - lastPhysicsStepTime) : (1.0 / 120.0))))
            stepDt = ZeroKitDebug.scaledPhysicsDelta(rawDt, viewScale: debugTimeScale)
            lastPhysicsStepTime = now
            _ = controller?.step(dt: stepDt, viewportPt: bounds.size, now: now)
        } else {
            stepDt = ZeroKitDebug.scaledPhysicsDelta(1.0 / 120.0, viewScale: debugTimeScale)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if reason == .liveResize && metalLayer.maximumDrawableCount < 3 {
            metalLayer.maximumDrawableCount = 3
        }
        metalLayer.presentsWithTransaction = true
        let submitted = renderSingleFrame(dt: stepDt, scale: geom.scale, presentsWithTransaction: true)
        if submitted {
            lastSyncResizeSizePx = (geom.pxW, geom.pxH)
            lastSyncResizeTime = now
            if reason == .liveResize {
                synchronousResizeFrames += 1
                inputContext?.invalidateCharacterCoordinates()
            }
        }
        CATransaction.commit()
        // Keep presentsWithTransaction continuously latched during manual OR programmatic live resize
        // so CAMetalLayer never stalls toggling transaction mode every frame!
        if !effectiveLiveResize {
            syncPresentRestoreGen &+= 1
            let gen = syncPresentRestoreGen
            DispatchQueue.main.async { [weak self] in
                guard let self, self.syncPresentRestoreGen == gen, !self.effectiveLiveResize else { return }
                self.metalLayer.presentsWithTransaction = false
                self.metalLayer.maximumDrawableCount = 2
            }
        }
        return submitted
    }

    // MARK: - 120Hz ProMotion CADisplayLink & True 0 Hz Idle Suspension

    public func requestRender(immediateWake: Bool = false) {
        let wasIdle = isIdleSuspended
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        isDirty = true
        isIdleSuspended = false
        lastActivityTime = CACurrentMediaTime()
        if wasIdle {
            _ = compositor.wakeFromIdleMemoryReclaim()
            onIdleStateChanged?(false)
        }
        beginAppNapOptOutIfNeeded()
        setupDisplayLinkIfNeeded()
        if let dl = displayLink, dl.isPaused {
            let wakeNow = CACurrentMediaTime()
            lastTickTime = wakeNow
            lastPhysicsStepTime = wakeNow
            compositor.timingRing.resetPresentedBaseline()
            dl.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            dl.isPaused = false
        }
        // Immediate wake from 0 Hz idle on user input: submit immediately instead of waiting up to 1 full vsync!
        if immediateWake && wasIdle && window != nil && !isRenderingFrame && !effectiveLiveResize {
            let geom = syncLayerGeometry()
            isDirty = false
            if !renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false) {
                isDirty = true
            }
        }
    }

    private func setupDisplayLinkIfNeeded() {
        guard displayLink == nil, window != nil else { return }
        let proxy = WeakDisplayLinkProxy(self)
        let dl = self.displayLink(target: proxy, selector: #selector(WeakDisplayLinkProxy.tick(_:)))
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        dl.add(to: .main, forMode: .common)
        self.displayLinkProxy = proxy
        self.displayLink = dl
        self.lastTickTime = CACurrentMediaTime()
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        caretBlinkTimer?.invalidate()
        caretBlinkTimer = nil
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
    }

    /// Lightweight 0.56s (~1.8Hz) caret blink timer matching macOS NSTextView cadence.
    /// Automatically pauses whenever no text field is focused, text is selected, window resigns key,
    /// OR after `caretBlinkSettleSeconds` (10.6s) of editing inactivity so the caret settles solid-visible
    /// and Metal sees 0 passes/s — allowing Apple's GPU driver to release its ~193 MB idle driver heap!
    private func syncCaretBlinkTimer() {
        let shouldBlink: Bool = {
            guard window?.isKeyWindow == true,
                  window?.occlusionState.contains(.visible) == true else { return false }
            let sinceFocus = CACurrentMediaTime() - caretBlinkStartTime
            if controller?.activeTextInputContext != nil,
               let ed = controller?.readActiveTextEditor() {
                guard ed.selectionUTF16.isEmpty, !ed.hasMarkedText else { return false }
                let sinceEdit = Date().timeIntervalSinceReferenceDate - ed.lastEditWallTime
                return min(sinceEdit, sinceFocus) < caretBlinkSettleSeconds
            }
            if let ti = controller?.textInputDelegate, ti.activeTextRegionID != nil {
                guard ti.selectedRange().length == 0, !ti.hasMarkedText() else { return false }
                return sinceFocus < caretBlinkSettleSeconds
            }
            return false
        }()
        if !shouldBlink {
            if caretBlinkTimer != nil {
                caretBlinkTimer?.invalidate()
                caretBlinkTimer = nil
            }
            if !isCaretBlinkVisible {
                isCaretBlinkVisible = true
            }
            return
        }
        guard caretBlinkTimer == nil else { return }
        let timer = Timer(timeInterval: 0.56, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.window?.isKeyWindow == true else {
                    self.syncCaretBlinkTimer()
                    return
                }
                let sinceFocus = CACurrentMediaTime() - self.caretBlinkStartTime
                if let ed = self.controller?.readActiveTextEditor(), self.controller?.activeTextInputContext != nil {
                    guard ed.selectionUTF16.isEmpty, !ed.hasMarkedText else {
                        self.syncCaretBlinkTimer()
                        return
                    }
                    let elapsed = Date().timeIntervalSinceReferenceDate - ed.lastEditWallTime
                    if min(elapsed, sinceFocus) >= self.caretBlinkSettleSeconds {
                        self.caretBlinkTimer?.invalidate()
                        self.caretBlinkTimer = nil
                        if !self.isCaretBlinkVisible {
                            self.isCaretBlinkVisible = true
                            self.requestRender()
                        }
                        return
                    }
                    if elapsed < 0.50 {
                        if !self.isCaretBlinkVisible {
                            self.isCaretBlinkVisible = true
                            self.requestRender()
                        }
                        return
                    }
                } else if let ti = self.controller?.textInputDelegate, ti.activeTextRegionID != nil {
                    guard ti.selectedRange().length == 0, !ti.hasMarkedText() else {
                        self.syncCaretBlinkTimer()
                        return
                    }
                    if sinceFocus >= self.caretBlinkSettleSeconds {
                        self.caretBlinkTimer?.invalidate()
                        self.caretBlinkTimer = nil
                        if !self.isCaretBlinkVisible {
                            self.isCaretBlinkVisible = true
                            self.requestRender()
                        }
                        return
                    }
                } else {
                    self.syncCaretBlinkTimer()
                    return
                }
                self.isCaretBlinkVisible.toggle()
                self.requestRender()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        caretBlinkTimer = timer
    }

    /// Unconditionally encodes and presents one live frame right now (respecting `metalLayer.presentsWithTransaction`
    /// without blocking the main thread on `waitUntilScheduled` during normal non-resize presentation).
    @discardableResult
    public func renderNowSynchronously(settleIdle: Bool = false) -> Bool {
        guard window != nil, !isRenderingFrame else { return false }
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        isDirty = false
        lastActivityTime = CACurrentMediaTime()
        let geom = syncLayerGeometry()
        let useSync = metalLayer.presentsWithTransaction
        if useSync {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        let ok = renderSingleFrame(
            dt: 1.0 / 120.0,
            scale: geom.scale,
            presentsWithTransaction: useSync,
            isFinalIdleFrame: settleIdle
        )
        if !ok {
            isDirty = true
        }
        if useSync {
            CATransaction.commit()
        }
        if settleIdle {
            if let dl = displayLink, !dl.isPaused {
                dl.isPaused = true
            }
            if !isIdleSuspended {
                isIdleSuspended = true
                idleSuspensionCount += 1
                onIdleStateChanged?(true)
            }
            liveFPS = 0
            recentFrameTimestamps.removeAll(keepingCapacity: true)
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.isIdleSuspended else { return }
                self.endAppNapOptOut()
                self.compositor.enterIdleMemoryReclaim()
            }
            idleReclaimWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
        }
        return ok
    }

    public func settleIdleIfInactive(renderFinalIdleFrame: Bool = true) {
        if let dl = displayLink, !dl.isPaused {
            pauseDisplayLinkForIdle(renderFinalIdleFrame: renderFinalIdleFrame)
        } else if !isIdleSuspended {
            isIdleSuspended = true
            idleSuspensionCount += 1
            onIdleStateChanged?(true)
            liveFPS = 0
            recentFrameTimestamps.removeAll(keepingCapacity: true)
            if renderFinalIdleFrame, window != nil {
                let geom = syncLayerGeometry()
                renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false, isFinalIdleFrame: true)
            }
        }
    }

    private func pauseDisplayLinkForIdle(renderFinalIdleFrame: Bool = true, countAsIdleRest: Bool = true) {
        guard let dl = displayLink, !dl.isPaused else { return }
        dl.isPaused = true
        isIdleSuspended = true
        onIdleStateChanged?(true)
        if countAsIdleRest {
            idleSuspensionCount += 1
        }
        liveFPS = 0
        recentFrameTimestamps.removeAll(keepingCapacity: true)
        // Encode one final quiescent frame so on-screen telemetry visibly reflects "Idle · 0 Hz"
        // before the display link stays completely asleep.
        if renderFinalIdleFrame, window != nil {
            let geom = syncLayerGeometry()
            renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false, isFinalIdleFrame: true)
        }
        // Schedule GPU/atlas idle memory reclamation & release App Nap exemption 1.5s after pausing (after in-flight GPU work drains)
        idleReclaimWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isIdleSuspended else { return }
            self.endAppNapOptOut()
            self.compositor.enterIdleMemoryReclaim()
        }
        idleReclaimWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    @objc fileprivate func handleDisplayLinkTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = lastTickTime > 0 ? Float(max(1.0 / 240.0, min(1.0 / 20.0, now - lastTickTime))) : (1.0 / 120.0)
        lastTickTime = now

        if pendingDrawableDrainSkip {
            pendingDrawableDrainSkip = false
            return
        }

        // Allow vblank-synced programmatic window resize sweeps to present cleanly once per vblank
        // (zero unaligned Timer drift, zero re-entrancy, zero double-render).
        if controller?.prepareVBlankWindowFrame(now: now) == true {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            isDirty = false
            return
        }

        let geom = syncLayerGeometry()

        // Deduplication guard against live-resize & programmatic synchronous presents
        if lastSyncResizeSizePx == (geom.pxW, geom.pxH) && (now - lastSyncResizeTime) < 0.016 {
            return
        }

        let rawPhysDt = lastPhysicsStepTime > 0 ? Float(max(1.0 / 240.0, min(1.0 / 20.0, now - lastPhysicsStepTime))) : dt
        lastPhysicsStepTime = now
        let physDt = ZeroKitDebug.scaledPhysicsDelta(rawPhysDt, viewScale: debugTimeScale)
        let safeAreaAnimating: Bool
        if reduceMotion {
            if abs(leadingSafeAreaSpring.value - leadingSafeAreaSpring.target) > 0.05 {
                leadingSafeAreaSpring.snap(to: leadingSafeAreaSpring.target)
            }
            safeAreaAnimating = false
        } else {
            safeAreaAnimating = leadingSafeAreaSpring.step(dt: physDt)
        }
        let tStep0 = CACurrentMediaTime()
        let ctrlAnimating = controller?.step(dt: physDt, viewportPt: bounds.size, now: now) ?? false
        lastStepMs = (CACurrentMediaTime() - tStep0) * 1000.0
        _ = dismissStaleContextMenuIfBlockedByModal()
        let menuAnimating = activeContextMenu?.step(dt: physDt, reduceMotion: reduceMotion) ?? false
        if activeContextMenu?.isFinishedClosing == true {
            activeContextMenu = nil
        }
        let scrollerAnimating = stepOverlayScroller(dt: physDt)
        let hasVideo = controller?.hasActiveVideo ?? false
        let needsFrame = isDirty || safeAreaAnimating || ctrlAnimating || menuAnimating || scrollerAnimating || (lastScene?.isAnimating ?? false)

        if !needsFrame {
            if hasVideo {
                // Native 30 Hz video idle cadence
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
                if (now - lastVideoDrawTime) < (1.0 / 32.0) { return }
                if controller?.hasNewVideoFrame(at: now) == false { return }
                lastVideoDrawTime = now
                renderSingleFrame(dt: dt, scale: geom.scale, presentsWithTransaction: false)
                return
            }
            if (now - lastActivityTime) >= 1.2 {
                pauseDisplayLinkForIdle()
            }
            return
        }

        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        isDirty = false
        if !renderSingleFrame(dt: physDt, scale: geom.scale, presentsWithTransaction: false) {
            isDirty = true
        }
    }

    @discardableResult
    private func renderSingleFrame(dt: Float, scale: Float, presentsWithTransaction: Bool, isFinalIdleFrame: Bool = false) -> Bool {
        guard !isRenderingFrame, let ctrl = controller, bounds.width > 1, bounds.height > 1 else { return false }
        isRenderingFrame = true
        defer { isRenderingFrame = false }
        let effectiveSyncPresent = presentsWithTransaction || metalLayer.presentsWithTransaction
        let now = CACurrentMediaTime()
        let tBuild0 = CACurrentMediaTime()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame(now: now)

        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let topSafe = max(safeAreaInsets.top, ctrl.minimumTopSafeAreaPt)
        let textScale = Float(max(0.85, min(1.85, NSFont.preferredFont(forTextStyle: .body).pointSize / 13.0)))
        let sysAccent: SIMD4<Float>? = followSystemAccent ? readSystemAccentColor() : nil
        renderContext.followSystemAccent = followSystemAccent
        renderContext.beginFrame(
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLightMode,
            time: Float(now - startTime),
            isRTL: isRTL,
            leadingSafeAreaPt: effectiveLeadingSafeAreaPt,
            trailingSafeAreaPt: effectiveTrailingSafeAreaPt,
            topSafeAreaPt: topSafe,
            isWindowKey: window?.isKeyWindow ?? true,
            textScale: textScale,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion,
            glassTintAmount: glassTintAmount,
            behindWindowLuma: resolvedBehindWindowLumaState().luma,
            adaptiveGlassIsLight: resolvedBehindWindowLumaState().isLight,
            systemAccentColor: sysAccent,
            pressedElementID: pressedElementID
        )
        renderContext.activeModalMinZOrder = activeModalMinZOrder
        if sharedBackdropPublisher != nil {
            renderContext.requiresOffscreenSceneTexture = true
        }
        if let src = sharedBackdropSource,
           src !== sharedBackdropPublisher,
           let tex = src.texture,
           src.deviceRegistryID == compositor.device.registryID,
           src.validSizePx.x > 1, src.validSizePx.y > 1 {
            renderContext.externalGlassBackdropTexture = tex
            renderContext.externalGlassBackdropSizePx = src.validSizePx
            renderContext.externalGlassBackdropOffsetPx = src.consumerOffsetPx(consumerFrameInWindowPt: convert(bounds, to: nil))
        }
        ctrl.buildScene(
            ctx: renderContext,
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hoveredElementID,
            focusedID: visibleFocusedElementID,
            pointerPt: pointerPt
        )
        if !renderContext.didConfigureScrollEdgeEffect, let scrollY = ctrl.topScrollEdgeScrollOffsetY {
            renderContext.configureTopScrollEdgeEffect(
                scrollOffsetY: scrollY,
                barHeightPt: ctrl.topScrollEdgeBarHeightPt
            )
        }
        drawPureMetalOverlayScroller(into: renderContext, isLightMode: isLightMode, isRTL: isRTL)
        if let menu = activeContextMenu {
            menu.draw(into: renderContext, viewportPt: bounds.size)
        }
        var scene = renderContext.finishScene()
        lastSceneBuildMs = (CACurrentMediaTime() - tBuild0) * 1000.0
        syncBehindWindowBackdropCard(for: ctrl)
        let deferHide = syncLiveOverlayHostsIfNeeded(for: ctrl, scene: scene, synchronousTransaction: effectiveSyncPresent)

        overlayHideGen &+= 1
        let hideGen = overlayHideGen
        let tDrawable0 = CACurrentMediaTime()
        guard let drawable = metalLayer.nextDrawable() else {
            scene.releaseGeometryStorage()
            isDirty = true
            return false
        }
        let drawableWaitMs = (CACurrentMediaTime() - tDrawable0) * 1000.0
        if deferHide.hideScene || deferHide.hideMirror {
            drawable.addPresentedHandler { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.overlayHideGen == hideGen else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    if deferHide.hideScene { self.liveSceneContainer?.isHidden = true }
                    if deferHide.hideMirror { self.liveMirrorContainer?.isHidden = true }
                    CATransaction.commit()
                }
            }
        }
        if let onPresented = onFramePresented {
            let targetTs = displayLink?.targetTimestamp ?? (CACurrentMediaTime() + (1.0 / 120.0))
            drawable.addPresentedHandler { presentedDrawable in
                let pt = presentedDrawable.presentedTime
                if pt > 0 {
                    onPresented(pt, targetTs)
                }
            }
        }
        let vsyncMs: Double = {
            if let screen = window?.screen ?? NSScreen.main, screen.maximumFramesPerSecond > 0 {
                return 1000.0 / Double(screen.maximumFramesPerSecond)
            }
            return 8.333
        }()
        let m = compositor.encode(
            scene: scene,
            drawable: drawable,
            presentsWithTransaction: effectiveSyncPresent,
            drawableWaitMs: drawableWaitMs,
            expectedVsyncMs: vsyncMs
        )
        // Release transient GPU arrays on `scene` immediately after encode copies them to Metal ring
        // buffers so `renderContext`'s backing arrays remain uniquely referenced (zero 120 Hz COW churn!).
        scene.releaseGeometryStorage()
        guard m.wasSubmitted else {
            isDirty = true
            return false
        }
        // Only publish `lastScene` and advance hit-testing / Accessibility AFTER GPU submission succeeds,
        // preventing ghost-click desync between what is rendered on screen and what handles pointer/AX events.
        lastScene = scene
        sceneGeneration &+= 1
        syncCaretBlinkTimer()
        if let pub = sharedBackdropPublisher, window != nil {
            let pxW = drawable.texture.width
            let pxH = drawable.texture.height
            pub.publish(widthPx: pxW, heightPx: pxH, scale: scale, publisherFrameInWindowPt: convert(bounds, to: nil))
        }
        syncToolTipsIfNeeded(for: scene)
        syncOverlayScroller(flash: false)
        axBridge.syncNotifications(for: scene)
        if hasMarkedText() {
            inputContext?.invalidateCharacterCoordinates()
        }
        let totalAppWorkMs = lastStepMs + lastSceneBuildMs + m.cpuEncodeMs
        ctrl.didCommitFrame(totalAppWorkMs: totalAppWorkMs, cpuEncodeMs: m.cpuEncodeMs, gpuExecMs: m.gpuTimingValid ? m.gpuExecMs : nil)
        let targetTs = displayLink?.targetTimestamp ?? (CACurrentMediaTime() + (vsyncMs / 1000.0))
        onFrameCommitted?(self, targetTs, isFinalIdleFrame)
        // Drawable-queue drain recovery: if nextDrawable() stalled > 0.5*vsync while frame work
        // was fast (< 0.7*vsync), skip 1 display-link tick to drain the 2-drawable queue immediately.
        let frameWorkMs = m.cpuEncodeMs + (m.gpuTimingValid ? m.gpuExecMs : 0.0)
        if !presentsWithTransaction && !isFinalIdleFrame && drawableWaitMs > (0.5 * vsyncMs) && frameWorkMs < (0.7 * vsyncMs) {
            pendingDrawableDrainSkip = true
        }
        renderedFrameCount += 1

        if isFinalIdleFrame {
            liveFPS = 0
            return true
        }

        // Record live FPS & frame-interval history
        if let prev = recentFrameTimestamps.last {
            let intervalMs = (now - prev) * 1000.0
            if intervalMs > 0.5 && intervalMs < 250 {
                frameIntervalHistoryMs.append(intervalMs)
                if frameIntervalHistoryMs.count > 90 { frameIntervalHistoryMs.removeFirst() }
            }
        }
        recentFrameTimestamps.append(now)
        while let first = recentFrameTimestamps.first, (now - first) > 1.0 {
            recentFrameTimestamps.removeFirst()
        }
        liveFPS = Double(recentFrameTimestamps.count)
        return true
    }

    /// Headless deterministic snapshot of the current controller at the current viewport & scale.
    public func captureHeadlessSnapshot(scaleOverride: Float? = nil, timeOverride: Float? = nil) throws -> (image: CGImage, scene: RenderScene, metrics: PerfMetrics) {
        let scale = scaleOverride ?? currentBackingScale()
        let size = bounds.width > 10 ? bounds.size : CGSize(width: 1280, height: 820)
        let now = CACurrentMediaTime()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame(now: now)
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let topSafe = max(safeAreaInsets.top, controller?.minimumTopSafeAreaPt ?? 0)
        let textScale = Float(max(0.85, min(1.85, NSFont.preferredFont(forTextStyle: .body).pointSize / 13.0)))
        let sysAccent: SIMD4<Float>? = followSystemAccent ? readSystemAccentColor() : nil
        renderContext.followSystemAccent = followSystemAccent
        renderContext.beginFrame(
            viewportPt: size,
            scale: scale,
            isLightMode: isLightMode,
            time: timeOverride ?? Float(now - startTime),
            isRTL: isRTL,
            leadingSafeAreaPt: effectiveLeadingSafeAreaPt,
            trailingSafeAreaPt: effectiveTrailingSafeAreaPt,
            topSafeAreaPt: topSafe,
            isWindowKey: window?.isKeyWindow ?? true,
            textScale: textScale,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion,
            glassTintAmount: glassTintAmount,
            behindWindowLuma: resolvedBehindWindowLumaState().luma,
            adaptiveGlassIsLight: resolvedBehindWindowLumaState().isLight,
            systemAccentColor: sysAccent,
            pressedElementID: pressedElementID
        )
        renderContext.activeModalMinZOrder = activeModalMinZOrder
        if sharedBackdropPublisher != nil {
            renderContext.requiresOffscreenSceneTexture = true
        }
        if let src = sharedBackdropSource,
           src !== sharedBackdropPublisher,
           let tex = src.texture,
           src.deviceRegistryID == compositor.device.registryID,
           src.validSizePx.x > 1, src.validSizePx.y > 1 {
            renderContext.externalGlassBackdropTexture = tex
            renderContext.externalGlassBackdropSizePx = src.validSizePx
            renderContext.externalGlassBackdropOffsetPx = src.consumerOffsetPx(consumerFrameInWindowPt: convert(bounds, to: nil))
        }
        controller?.buildScene(
            ctx: renderContext,
            viewportPt: size,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hoveredElementID,
            focusedID: visibleFocusedElementID,
            pointerPt: pointerPt
        )
        if !renderContext.didConfigureScrollEdgeEffect, let scrollY = controller?.topScrollEdgeScrollOffsetY {
            renderContext.configureTopScrollEdgeEffect(
                scrollOffsetY: scrollY,
                barHeightPt: controller?.topScrollEdgeBarHeightPt ?? 52
            )
        }
        drawPureMetalOverlayScroller(into: renderContext, isLightMode: isLightMode, isRTL: isRTL)
        if let menu = activeContextMenu {
            menu.draw(into: renderContext, viewportPt: size)
        }
        let scene = renderContext.finishScene()
        lastScene = scene
        sceneGeneration &+= 1
        syncCaretBlinkTimer()
        let (img, metrics) = try compositor.encodeOffscreen(scene: scene)
        if let pub = sharedBackdropPublisher {
            pub.publish(widthPx: img.width, heightPx: img.height, scale: scale, publisherFrameInWindowPt: convert(bounds, to: nil))
        }
        return (img, scene, metrics)
    }

    /// Testable helper to inject a synthesized scene for Accessibility / hit-test verification.
    public func installSceneForTesting(_ scene: RenderScene) {
        lastScene = scene
        sceneGeneration &+= 1
    }

    /// Deterministically advances host springs, active context menu, and overlay scroller (for headless tests).
    public func stepAnimationsForTesting(dt: Float = 1.0 / 60.0) {
        _ = leadingSafeAreaSpring.step(dt: dt)
        _ = activeContextMenu?.step(dt: dt, reduceMotion: reduceMotion)
        if activeContextMenu?.isFinishedClosing == true {
            activeContextMenu = nil
        }
        _ = stepOverlayScroller(dt: dt)
    }

    private func syncBehindWindowBackdropCard(for ctrl: ZeroKitPageController) {
        let bwSpec = ctrl.behindWindowBackdropSpec
        if let bwSpec, bwSpec.rectPt.width > 4, bwSpec.rectPt.height > 4 {
            let vev: NSVisualEffectView
            if let existing = behindWindowBackdropView {
                vev = existing
            } else {
                let v = NSVisualEffectView(frame: bwSpec.rectPt)
                v.material = .sidebar
                v.blendingMode = .behindWindow
                v.state = .active
                v.wantsLayer = true
                v.layer?.cornerCurve = .continuous
                v.layer?.masksToBounds = true
                v.layer?.zPosition = -2
                v.layer?.actions = Self.disabledLayerActions
                addSubview(v, positioned: .below, relativeTo: liveMirrorContainer)
                behindWindowBackdropView = v
                vev = v
            }
            if vev.isHidden || lastBehindWindowRectPt != bwSpec.rectPt || abs(lastBehindWindowRadiusPt - bwSpec.cornerRadiusPt) > 0.25 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                vev.frame = bwSpec.rectPt
                vev.layer?.cornerRadius = bwSpec.cornerRadiusPt
                vev.isHidden = false
                CATransaction.commit()
                lastBehindWindowRectPt = bwSpec.rectPt
                lastBehindWindowRadiusPt = bwSpec.cornerRadiusPt
            }
        } else if let vev = behindWindowBackdropView {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            vev.removeFromSuperview()
            CATransaction.commit()
            behindWindowBackdropView = nil
            lastBehindWindowRectPt = .zero
            lastBehindWindowRadiusPt = 0
        }
    }

    private func syncLiveOverlayHostsIfNeeded(
        for ctrl: ZeroKitPageController,
        scene: RenderScene,
        synchronousTransaction: Bool
    ) -> (hideScene: Bool, hideMirror: Bool) {
        let hasCutout = !scene.cutouts.isEmpty
        let needsOverlaySync = ctrl.hasLiveOverlayHosts
            || lastLiveSceneHasBg
            || (liveMirrorContainer?.isHidden == false)
            || (liveSceneContainer?.isHidden == false)
        var deferHideScene = false
        var deferHideMirror = false
        if needsOverlaySync {
            if liveMirrorContainer == nil {
                let m = PassthroughHostView(frame: bounds)
                m.wantsLayer = true
                m.layer?.masksToBounds = true
                m.layer?.zPosition = 0
                m.layer?.actions = Self.disabledLayerActions
                m.autoresizingMask = [.width, .height]
                m.isHidden = true
                addSubview(m)
                liveMirrorContainer = m
            }
            if liveSceneContainer == nil {
                let s = PassthroughHostView(frame: bounds)
                s.wantsLayer = true
                s.layer?.masksToBounds = true
                s.layer?.zPosition = 1
                s.layer?.actions = Self.disabledLayerActions
                s.isHidden = true
                addSubview(s)
                liveSceneContainer = s
            }
            if let mirror = liveMirrorContainer, let sceneHost = liveSceneContainer {
                let wasSceneVisible = !sceneHost.isHidden
                let wasMirrorVisible = !mirror.isHidden
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if mirror.frame != bounds { mirror.frame = bounds }
                if hasCutout != lastLiveSceneHasBg {
                    sceneHost.layer?.backgroundColor = hasCutout
                        ? NSColor(srgbRed: 0.035, green: 0.035, blue: 0.045, alpha: 1).cgColor
                        : nil
                    lastLiveSceneHasBg = hasCutout
                }
                ctrl.syncLiveOverlayHosts(mirrorContainer: mirror, sceneContainer: sceneHost, scene: scene)
                if !synchronousTransaction {
                    if wasSceneVisible && sceneHost.isHidden {
                        sceneHost.isHidden = false
                        deferHideScene = true
                    }
                    if wasMirrorVisible && mirror.isHidden {
                        mirror.isHidden = false
                        deferHideMirror = true
                    }
                }
                CATransaction.commit()
            }
        } else if !ctrl.hasLiveOverlayHosts && !hasCutout && (liveMirrorContainer != nil || liveSceneContainer != nil) {
            liveMirrorContainer?.removeFromSuperview()
            liveMirrorContainer = nil
            liveSceneContainer?.removeFromSuperview()
            liveSceneContainer = nil
            lastLiveSceneHasBg = false
        }
        // Dynamic layer opacity: let WindowServer detach onto a hardware flip plane whenever opaque.
        let effectiveMode: ZeroKitBehindWindowMode = (behindWindowMode == .transparentOverlay)
            ? .transparentOverlay
            : (reduceTransparency ? .opaque : behindWindowMode)
        if effectiveMode == .opaque {
            let mirrorVis = (liveMirrorContainer?.isHidden == false) && !deferHideMirror
            let sceneVis = (liveSceneContainer?.isHidden == false) && !deferHideScene
            let wantOpaque = !hasCutout && !mirrorVis && !sceneVis && scene.clearColor.w >= 0.999 && ctrl.behindWindowBackdropSpec == nil
            if metalLayer.isOpaque != wantOpaque {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                metalLayer.isOpaque = wantOpaque
                CATransaction.commit()
            }
        }
        return (deferHideScene, deferHideMirror)
    }

    // MARK: - Tooltips & Pure-Metal 120Hz Overlay Scrollbar

    private func syncToolTipsIfNeeded(for scene: RenderScene) {
        let minZ = activeModalMinZOrder
        var hasher = Hasher()
        hasher.combine(minZ ?? Int.min)
        var helpRegions: [HitRegion] = []
        for r in scene.hitRegions where r.help != nil && !(r.help?.isEmpty ?? true) {
            if let minZ, r.zOrder < minZ { continue }
            let boundsPt = r.screenBoundingRectPt
            guard boundsPt.width >= 4, boundsPt.height >= 4 else { continue }
            helpRegions.append(r)
            hasher.combine(r.id)
            hasher.combine(r.help)
            hasher.combine(Int(boundsPt.minX.rounded()))
            hasher.combine(Int(boundsPt.minY.rounded()))
            hasher.combine(Int(boundsPt.width.rounded()))
            hasher.combine(Int(boundsPt.height.rounded()))
        }
        let sig = hasher.finalize()
        guard sig != lastToolTipSignature else { return }
        lastToolTipSignature = sig
        removeAllToolTips()
        toolTipStringsByTag.removeAll(keepingCapacity: true)
        for r in helpRegions {
            guard let help = r.help, !help.isEmpty else { continue }
            let boundsPt = r.screenBoundingRectPt
            let visible = r.clipRectPt.map { boundsPt.intersection($0) } ?? boundsPt
            guard !visible.isNull, visible.width >= 4, visible.height >= 4 else { continue }
            let tag = addToolTip(visible, owner: self, userData: nil)
            toolTipStringsByTag[tag] = help
        }
    }

    @objc public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        toolTipStringsByTag[tag] ?? ""
    }

    private func stepOverlayScroller(dt: Float) -> Bool {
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

    private func computeOverlayScrollerGeometry(isRTL: Bool) -> (track: CGRect, knob: CGRect, hit: CGRect, maxOff: Float)? {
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
        let knobX: CGFloat = isRTL ? edgeMargin : max(0, bounds.width - edgeMargin - knobW)
        let trackRect = CGRect(x: knobX, y: trackY, width: knobW, height: trackH)

        let maxOff = max(1.0, state.contentExtent - state.viewportExtent)
        let proportion = CGFloat(max(0.05, min(1.0, state.viewportExtent / state.contentExtent)))
        let fraction = CGFloat(max(0, min(1, state.offset / maxOff)))
        let knobH = max(32, min(trackH, trackH * proportion))
        let travel = max(0, trackH - knobH)
        let knobRect = CGRect(x: knobX, y: trackY + travel * fraction, width: knobW, height: knobH)

        let hitW: CGFloat = 17.0
        let hitX: CGFloat = isRTL ? 0 : max(0, bounds.width - hitW)
        let hitRect = CGRect(x: hitX, y: trackY - 2, width: hitW, height: trackH + 4)

        lastScrollerTrackRectPt = trackRect
        lastScrollerKnobRectPt = knobRect
        lastScrollerHitRectPt = hitRect
        return (trackRect, knobRect, hitRect, maxOff)
    }

    private func drawPureMetalOverlayScroller(into ctx: RenderContext, isLightMode: Bool, isRTL: Bool) {
        guard let geom = computeOverlayScrollerGeometry(isRTL: isRTL) else { return }
        let style = NSScroller.preferredScrollerStyle
        let effectiveAlpha = (style == .legacy) ? 1.0 : scrollerAlpha
        guard effectiveAlpha > 0.005 else { return }

        let hoverT = scrollerHoverProgress
        ctx.withLayer(.overlay) {
            if hoverT > 0.01 || style == .legacy {
                let trackW: CGFloat = 14.0
                let trackX: CGFloat = isRTL ? 1.0 : max(0, bounds.width - trackW - 1.0)
                let bgTrack = CGRect(x: trackX, y: geom.track.minY - 2, width: trackW, height: geom.track.height + 4)
                let trackStrength = (style == .legacy) ? Float(1.0) : hoverT
                let trackFill = isLightMode
                    ? SIMD4<Float>(0.0, 0.0, 0.0, 0.055 * trackStrength * effectiveAlpha)
                    : SIMD4<Float>(1.0, 1.0, 1.0, 0.065 * trackStrength * effectiveAlpha)
                let trackBorder = isLightMode
                    ? SIMD4<Float>(0.0, 0.0, 0.0, 0.06 * trackStrength * effectiveAlpha)
                    : SIMD4<Float>(1.0, 1.0, 1.0, 0.07 * trackStrength * effectiveAlpha)
                ctx.addRect(bgTrack, radiusPt: Float(trackW * 0.5), fill: trackFill, border: trackBorder, borderWidthPt: 0.5, layer: .overlay)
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

    private func updateOverlayScrollerHover(at pt: CGPoint) -> Bool {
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

    private func scheduleOverlayScrollerFadeIfNeeded() {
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

    private func syncOverlayScroller(flash: Bool) {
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

    private func handleOverlayScrollerMouseDown(at pt: CGPoint) -> Bool {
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

    private func scrubOverlayScroller(toPointY pointY: CGFloat, isRTL: Bool) {
        guard let controller, let geom = computeOverlayScrollerGeometry(isRTL: isRTL) else { return }
        let travel = max(1.0, geom.track.height - geom.knob.height)
        let frac = Float(max(0.0, min(1.0, (pointY - geom.track.minY - scrollerDragGrabOffsetY) / travel)))
        controller.handleVerticalScrollIndicatorDrag(toOffset: frac * geom.maxOff, viewportPt: bounds.size)
        syncOverlayScroller(flash: true)
        requestRender(immediateWake: true)
    }

    // MARK: - Pure-Metal Context Menu Helpers

    public func dismissContextMenu(animated: Bool = true) {
        guard let menu = activeContextMenu else { return }
        if animated && !reduceMotion {
            menu.beginDismiss()
            requestRender()
        } else {
            activeContextMenu = nil
            requestRender()
        }
    }

    @discardableResult
    public func openPureMetalContextMenu(menu nsMenu: NSMenu, at pt: CGPoint, openedViaControlClick: Bool = false) -> Bool {
        guard let overlay = ZeroKitContextMenuOverlay(menu: nsMenu, anchorPt: pt, openedViaControlClick: openedViaControlClick) else {
            return false
        }
        if !refusesFirstResponderOnMouseDown {
            window?.makeFirstResponder(self)
        }
        if hoveredElementID != nil {
            hoveredElementID = nil
            controller?.handleHover(id: nil, pointerPt: nil)
        }
        cancelActivePointerAndScrollTracking()
        NSCursor.arrow.set()
        contextMenuOriginModalZOrder = controller?.modalMinZOrder ?? (controller?.isModalOverlayOpen == true ? 190 : 0)
        activeContextMenu = overlay
        requestRender(immediateWake: true)
        return true
    }

    /// Computes nested submenu depth for `menu` (capped to prevent pathological cycles).
    private static func menuDepth(_ menu: NSMenu, visited: inout Set<ObjectIdentifier>, limit: Int = 8) -> Int {
        guard limit > 0 else { return 1 }
        let id = ObjectIdentifier(menu)
        guard visited.insert(id).inserted else { return 1 }
        defer { visited.remove(id) }
        var maxSub = 0
        for item in menu.items where !item.isHidden {
            if let sub = item.submenu, !sub.items.isEmpty {
                maxSub = max(maxSub, menuDepth(sub, visited: &visited, limit: limit - 1))
            }
        }
        return 1 + maxSub
    }

    /// Opens an RTL-aware, upward-or-downward anchored pure-Metal Liquid Glass menu anchored to `anchorRectPt`.
    /// Automatically falls back to native AppKit `NSMenu.popUp` when submenu nesting exceeds 2 levels OR when
    /// the root menu or any submenu would overflow the viewport height, ensuring commands never become unreachable.
    @discardableResult
    public func openAnchoredGlassMenu(
        _ menu: NSMenu,
        anchorRectPt: CGRect,
        openAbove: Bool = false
    ) -> Bool {
        let fit = ZeroKitContextMenuOverlay.measureMenuFit(menu: menu, viewportPt: bounds.size)
        guard fit.hasRows else { return false }
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let x = isRTL ? anchorRectPt.maxX : anchorRectPt.minX
        let y: CGFloat = openAbove
            ? max(12, anchorRectPt.minY - fit.rootHeightPt - 6)
            : (anchorRectPt.maxY + 4)

        var visited = Set<ObjectIdentifier>()
        let tooDeep = Self.menuDepth(menu, visited: &visited) > 2
        if tooDeep || !fit.fitsAllCommands {
            return menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: self)
        }
        return openPureMetalContextMenu(menu: menu, at: CGPoint(x: x, y: y))
    }

    private func applyContextMenuResult(_ result: ZeroKitContextMenuOverlay.EventResult) {
        if dismissStaleContextMenuIfBlockedByModal() { return }
        switch result {
        case .consumed:
            requestRender(immediateWake: true)
        case .dismiss:
            dismissContextMenu(animated: true)
        case .activate(let item):
            dismissContextMenu(animated: true)
            ZeroKitContextMenuOverlay.invoke(item)
            requestRender(immediateWake: true)
        }
    }

    private var lastInteractiveControlClickTime: TimeInterval? = nil
    private var lastInteractiveControlClickPt: CGPoint = .zero
    private weak var lastInteractiveControlClickWindow: NSWindow? = nil

    internal func clearInteractiveControlClick() {
        lastInteractiveControlClickTime = nil
        lastInteractiveControlClickPt = .zero
        lastInteractiveControlClickWindow = nil
    }

    internal func recordInteractiveControlClick(at pointPt: CGPoint, timestamp: TimeInterval, window: NSWindow? = nil) {
        lastInteractiveControlClickTime = timestamp
        lastInteractiveControlClickPt = pointPt
        lastInteractiveControlClickWindow = window ?? self.window
    }

    internal func shouldSuppressWindowDragDoubleClick(at pointPt: CGPoint, timestamp: TimeInterval, clickCount: Int, window: NSWindow? = nil) -> Bool {
        guard clickCount >= 2, let lastTime = lastInteractiveControlClickTime else { return false }
        let effectiveWin = window ?? self.window
        if lastInteractiveControlClickWindow !== effectiveWin { return false }
        let dt = timestamp - lastTime
        guard dt >= 0 && dt <= NSEvent.doubleClickInterval else { return false }
        let dist = hypot(pointPt.x - lastInteractiveControlClickPt.x, pointPt.y - lastInteractiveControlClickPt.y)
        return dist <= 28.0
    }

    private func handleWindowDragClick(with event: NSEvent, pointPt: CGPoint) {
        guard let window else { return }
        if event.clickCount == 2 {
            if shouldSuppressWindowDragDoubleClick(at: pointPt, timestamp: event.timestamp, clickCount: event.clickCount, window: window) {
                return
            }
            let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
            switch action {
            case "Minimize":
                window.miniaturize(nil)
            case "None":
                break
            default:
                window.performZoom(nil)
            }
        } else if event.clickCount == 1 {
            // A fresh single-click on empty titlebar space starts a brand new gesture sequence.
            clearInteractiveControlClick()
            window.performDrag(with: event)
        } else {
            if shouldSuppressWindowDragDoubleClick(at: pointPt, timestamp: event.timestamp, clickCount: event.clickCount, window: window) {
                return
            }
            window.performDrag(with: event)
        }
    }

    private func isObscuredByFrontView(atWindowPoint windowPoint: CGPoint) -> Bool {
        guard let cv = window?.contentView else { return false }
        let ptInCV = cv.convert(windowPoint, from: nil)
        guard let hit = cv.hitTest(ptInCV) else { return false }
        return hit !== self && !hit.isDescendant(of: self)
    }

    private func clearHoverWithoutTouchingCursor() {
        hoverExitGraceWorkItem?.cancel()
        hoverExitGraceWorkItem = nil
        pendingHoverGraceRegion = nil
        pointerPt = nil
        if isScrollerHovered {
            isScrollerHovered = false
            scheduleOverlayScrollerFadeIfNeeded()
            requestRender()
        }
        if hoveredElementID != nil {
            hoveredElementID = nil
            controller?.handleHover(id: nil, pointerPt: nil)
            requestRender()
        }
    }

    // MARK: - Pointer, Scroll, Pinch & Keyboard Events

    private func mapModifiers(_ flags: NSEvent.ModifierFlags) -> KeyModifiers {
        var m: KeyModifiers = []
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.command) { m.insert(.command) }
        return m
    }

    private func updateCursor(for hit: HitRegion?, pointPt: CGPoint) {
        if let custom = controller?.preferredCursor(for: hit?.id, pointPt: pointPt) {
            custom.set()
            return
        }
        guard let hit else {
            NSCursor.arrow.set()
            return
        }
        switch hit.cursor {
        case .pointingHand:
            NSCursor.pointingHand.set()
            return
        case .iBeam:
            NSCursor.iBeam.set()
            return
        case .openHand:
            NSCursor.openHand.set()
            return
        case .closedHand:
            NSCursor.closedHand.set()
            return
        case .resizeLeftRight:
            NSCursor.resizeLeftRight.set()
            return
        case .resizeUpDown:
            NSCursor.resizeUpDown.set()
            return
        case .arrow:
            break
        }
        switch hit.role {
        case .textField, .textArea, .searchField:
            NSCursor.iBeam.set()
        default:
            NSCursor.arrow.set()
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        if activeContextMenu == nil && isObscuredByFrontView(atWindowPoint: event.locationInWindow) {
            clearHoverWithoutTouchingCursor()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        if let menu = activeContextMenu {
            NSCursor.arrow.set()
            if menu.handlePointerMoved(to: pt) {
                requestRender()
            }
            return
        }
        if updateOverlayScrollerHover(at: pt) {
            NSCursor.arrow.set()
            if hoveredElementID != nil {
                hoveredElementID = nil
                controller?.handleHover(id: nil, pointerPt: nil)
            }
            requestRender()
            return
        }
        if (CACurrentMediaTime() - lastScrollTime) < 0.14 { return }
        if !(controller?.ignoresSafeAreaHoverExclusion ?? false) {
            let topSafe = max(safeAreaInsets.top, controller?.minimumTopSafeAreaPt ?? 0)
            let isRTL = userInterfaceLayoutDirection == .rightToLeft
            let leadingSafe = effectiveLeadingSafeAreaPt
            let inSidebarStrip = isRTL
                ? (leadingSafe > 0.5 && pt.x > bounds.width - leadingSafe)
                : (leadingSafe > 0.5 && pt.x < leadingSafe)
            if (topSafe > 0.5 && pt.y < topSafe) || inSidebarStrip {
                clearHoverWithoutTouchingCursor()
                return
            }
        }
        let hit = lastScene?.hitTest(pointPt: pt, minZOrder: activeModalMinZOrder)
        if hit == nil, let curID = hoveredElementID,
           let curRegion = lastScene?.hitRegions.first(where: { ($0.actionID == curID || $0.id == curID) && $0.supportsHoverPromotion }) {
            if curRegion.screenBoundingRectPt.insetBy(dx: -2, dy: -2).contains(pt) {
                return
            }
            if pendingHoverGraceRegion?.id != curRegion.id {
                pendingHoverGraceRegion = curRegion
                hoverExitGraceWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingHoverGraceRegion = nil
                    self.hoverExitGraceWorkItem = nil
                    if self.hoveredElementID == curID {
                        self.hoveredElementID = nil
                        self.controller?.handleHover(id: nil, pointerPt: nil)
                        NSCursor.arrow.set()
                        self.requestRender()
                    }
                }
                hoverExitGraceWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
            }
            return
        }
        hoverExitGraceWorkItem?.cancel()
        hoverExitGraceWorkItem = nil
        pendingHoverGraceRegion = nil
        hoveredElementID = hit?.actionID
        updateCursor(for: hit, pointPt: pt)
        controller?.handleHover(id: hit?.actionID, pointerPt: pt)
        requestRender()
    }

    public override func mouseExited(with event: NSEvent) {
        pointerPt = nil
        if isScrollerHovered {
            isScrollerHovered = false
            scheduleOverlayScrollerFadeIfNeeded()
            requestRender()
        }
        if let menu = activeContextMenu {
            if menu.handlePointerMoved(to: CGPoint(x: -10_000, y: -10_000)) {
                requestRender()
            }
            return
        }
        hoveredElementID = nil
        NSCursor.arrow.set()
        controller?.handleHover(id: nil, pointerPt: nil)
        requestRender()
    }

    private static func tracksMouseUpAction(_ role: AXRole) -> Bool {
        switch role {
        case .button, .toggle, .toggleChip, .tab, .radioButton, .link, .pageDot, .disclosure, .card:
            return true
        default:
            return false
        }
    }

    public override func mouseDown(with event: NSEvent) {
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        isCaretBlinkVisible = true
        caretBlinkStartTime = CACurrentMediaTime()
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu, !menu.isDismissing {
            recordInteractiveControlClick(at: pt, timestamp: event.timestamp, window: window)
            applyContextMenuResult(menu.handleLeftMouseDown(at: pt))
            return
        }
        if handleOverlayScrollerMouseDown(at: pt) {
            recordInteractiveControlClick(at: pt, timestamp: event.timestamp, window: window)
            return
        }
        if event.modifierFlags.contains(.control),
           let hit = lastScene?.hitTest(pointPt: pt, minZOrder: activeModalMinZOrder),
           hit.supportsContextMenu,
           let menu = controller?.contextMenu(at: pt, hit: hit, defaultMenu: nil),
           !menu.items.isEmpty {
            if controller?.prefersPureMetalContextMenu != false {
                if openPureMetalContextMenu(menu: menu, at: pt, openedViaControlClick: true) { return }
            } else {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                requestRender()
                return
            }
        }
        if !refusesFirstResponderOnMouseDown {
            window?.makeFirstResponder(self)
        }
        focusIsKeyboardDriven = false
        let mods = mapModifiers(event.modifierFlags)
        if hasMarkedText() {
            let insideField: Bool = {
                if let curCtx = controller?.activeTextInputContext { return curCtx.rectPt.contains(pt) }
                if let ti = controller?.textInputDelegate { return ti.textFieldRectPt?.contains(pt) ?? false }
                return false
            }()
            if !insideField {
                controller?.textInputDelegate?.unmarkText()
                inputContext?.discardMarkedText()
                controller?.mutateActiveTextEditor { $0.unmarkText() }
            }
        }
        if controller?.handlePointerDown(pointPt: pt, clickCount: event.clickCount, modifiers: mods) == true {
            isPointerDragging = true
            let hit = lastScene?.hitTest(pointPt: pt, minZOrder: activeModalMinZOrder)
            recordInteractiveControlClick(at: pt, timestamp: event.timestamp, window: window)
            if let activeID = controller?.activeTextInputContext?.id {
                focusedElementID = activeID
            } else if let hit {
                focusedElementID = hit.id
            }
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return
        }
        if let hit = lastScene?.hitTest(pointPt: pt, minZOrder: activeModalMinZOrder) {
            if hit.role == .group && controller?.isWindowDragRegion(pointPt: pt) == true {
                handleWindowDragClick(with: event, pointPt: pt)
                return
            }
            if hit.role != .group {
                recordInteractiveControlClick(at: pt, timestamp: event.timestamp, window: window)
            } else if event.clickCount == 1 {
                clearInteractiveControlClick()
            }
            if focusedElementID != hit.id && hasMarkedText() {
                controller?.textInputDelegate?.unmarkText()
                inputContext?.discardMarkedText()
                controller?.mutateActiveTextEditor { $0.unmarkText() }
            }
            focusedElementID = hit.id
            if Self.tracksMouseUpAction(hit.role) && hit.isEnabled {
                // Authentic macOS NSButton tracking: highlight on mouseDown, unhighlight if pointer
                // leaves bounds during drag, and fire action on mouseUp ONLY if released inside.
                trackingHitID = hit.id
                trackingHitActionID = hit.actionID
                trackingHitRole = hit.role
                trackingMouseDownPt = pt
                trackingHitModifiers = mods
                trackingHitClickCount = event.clickCount
                isTrackingHitInside = true
                hoveredElementID = hit.actionID
                requestRender(immediateWake: true)
                return
            }
            controller?.handleAction(id: hit.actionID, pointPt: pt, modifiers: mods, clickCount: event.clickCount)
            requestRender(immediateWake: true)
            return
        }
        // Drag window smoothly from empty titlebar/chrome areas (with double-click maximize/minimize!)
        if controller?.isWindowDragRegion(pointPt: pt) == true {
            handleWindowDragClick(with: event, pointPt: pt)
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        if !refusesFirstResponderOnMouseDown {
            window?.makeFirstResponder(self)
        }
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        let hit = lastScene?.hitTest(pointPt: pt, minZOrder: activeModalMinZOrder)

        // If right-clicking directly inside an editable text field/area, focus it first
        if let h = hit, (h.role == .textField || h.role == .textArea || h.role == .searchField) {
            if controller?.activeTextInputContext?.id != h.id && controller?.textInputDelegate == nil {
                if hasMarkedText() {
                    inputContext?.discardMarkedText()
                    controller?.mutateActiveTextEditor { $0.unmarkText() }
                }
                focusedElementID = h.id
                controller?.handleAction(id: h.actionID, pointPt: pt, modifiers: [], clickCount: 1)
                requestRender()
            }
        }

        let defaultMenu: NSMenu?
        if let h = hit, (h.role == .textField || h.role == .textArea || h.role == .searchField),
           (controller?.activeTextInputContext != nil || controller?.textInputDelegate != nil) {
            let menu = NSMenu(title: "Edit")
            func addEdit(_ title: String, _ sel: Selector, _ sym: String) {
                let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
                item.target = self
                item.zeroKitSymbolName = sym
                item.isEnabled = validateMenuItem(item)
                menu.addItem(item)
            }
            addEdit("Cut", #selector(cut(_:)), "scissors")
            addEdit("Copy", #selector(copy(_:)), "doc.on.doc")
            addEdit("Paste", #selector(paste(_:)), "doc.on.clipboard")
            menu.addItem(.separator())
            addEdit("Select All", #selector(selectAll(_:)), "selection.pin.in.out")
            menu.addItem(.separator())
            addEdit("Undo", #selector(undo(_:)), "arrow.uturn.backward")
            addEdit("Redo", #selector(redo(_:)), "arrow.uturn.forward")
            defaultMenu = menu
        } else if controller?.canCopyReadOnlySelection() == true {
            let menu = NSMenu(title: "Selection")
            let copyItem = NSMenuItem(title: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
            copyItem.target = self
            copyItem.zeroKitSymbolName = "doc.on.doc"
            menu.addItem(copyItem)
            defaultMenu = menu
        } else {
            defaultMenu = nil
        }

        if let finalMenu = controller?.contextMenu(at: pt, hit: hit, defaultMenu: defaultMenu), !finalMenu.items.isEmpty {
            if controller?.prefersPureMetalContextMenu != false {
                if openPureMetalContextMenu(menu: finalMenu, at: pt) { return }
            }
            updateLayer()
            NSMenu.popUpContextMenu(finalMenu, with: event, for: self)
            requestRender()
        } else if activeContextMenu != nil {
            dismissContextMenu()
        } else {
            super.rightMouseDown(with: event)
        }
    }

    public override func rightMouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu, !menu.isDismissing {
            if menu.handleRightMouseDragged(to: pt) {
                requestRender()
            }
            return
        }
        super.rightMouseDragged(with: event)
    }

    public override func rightMouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu, !menu.isDismissing {
            applyContextMenuResult(menu.handleRightMouseUp(at: pt))
            return
        }
        super.rightMouseUp(with: event)
    }

    public override func quickLook(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if controller?.handleQuickLook(at: pt) == true {
            requestRender()
            return
        }
        super.quickLook(with: event)
    }

    public override func mouseDragged(with event: NSEvent) {
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu, !menu.isDismissing {
            if menu.handleLeftMouseDragged(to: pt) {
                requestRender()
            }
            return
        }
        if isDraggingScroller {
            scrubOverlayScroller(toPointY: pt.y, isRTL: userInterfaceLayoutDirection == .rightToLeft)
            return
        }
        if let tid = trackingHitID {
            let tAction = trackingHitActionID ?? tid
            let inside: Bool
            if trackingHitRole == .card && hypot(pt.x - trackingMouseDownPt.x, pt.y - trackingMouseDownPt.y) > 5.0 {
                inside = false
            } else {
                inside = (lastScene?.hitTest(pointPt: pt, minZOrder: activeModalMinZOrder)?.id == tid)
            }
            if inside != isTrackingHitInside || hoveredElementID != (inside ? tAction : nil) {
                isTrackingHitInside = inside
                hoveredElementID = inside ? tAction : nil
                requestRender(immediateWake: true)
            }
            return
        }
        if isPointerDragging {
            controller?.handlePointerDrag(pointPt: pt)
            requestRender()
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu, !menu.isDismissing {
            applyContextMenuResult(menu.handleLeftMouseUp(at: pt))
            return
        }
        if isDraggingScroller {
            isDraggingScroller = false
            _ = updateOverlayScrollerHover(at: pt)
            scheduleOverlayScrollerFadeIfNeeded()
            requestRender()
            return
        }
        if let tid = trackingHitID {
            let actionID = trackingHitActionID ?? tid
            let mods = trackingHitModifiers
            let clicks = trackingHitClickCount
            let role = trackingHitRole
            let downPt = trackingMouseDownPt
            trackingHitID = nil
            trackingHitActionID = nil
            trackingHitRole = nil
            isTrackingHitInside = false
            let hitNow = lastScene?.hitTest(pointPt: pt, minZOrder: activeModalMinZOrder)
            hoveredElementID = hitNow?.actionID
            let withinCardDragLimit = (role != .card) || (hypot(pt.x - downPt.x, pt.y - downPt.y) <= 5.0)
            if hitNow?.id == tid && withinCardDragLimit {
                controller?.handleAction(id: actionID, pointPt: pt, modifiers: mods, clickCount: clicks)
            }
            requestRender(immediateWake: true)
            return
        }
        if isPointerDragging {
            isPointerDragging = false
            controller?.handlePointerUp(pointPt: pt)
            requestRender()
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        if let menu = activeContextMenu, !menu.isDismissing {
            if abs(event.scrollingDeltaY) > 1.0 || abs(event.scrollingDeltaX) > 1.0 {
                dismissContextMenu()
            }
            return
        }
        lastScrollEventInvertedFromDevice = event.isDirectionInvertedFromDevice
        ScrollAxisState.activeEventTimestamp = event.timestamp
        defer { ScrollAxisState.activeEventTimestamp = nil }
        let pt = convert(event.locationInWindow, from: nil)
        let isPrecise = event.hasPreciseScrollingDeltas
        let dx = Float(-event.scrollingDeltaX) * (isPrecise ? 1.0 : 12.0)
        let dy = Float(-event.scrollingDeltaY) * (isPrecise ? 1.0 : 12.0)
        processScrollEvent(
            deltaX: dx,
            deltaY: dy,
            locationPt: pt,
            isPrecise: isPrecise,
            phase: event.phase,
            momentumPhase: event.momentumPhase
        )
        syncOverlayScroller(flash: true)
    }

    /// Unified precise/discrete scroll dispatcher (public for deterministic XCTest verification).
    public func processScrollEvent(
        deltaX dx: Float,
        deltaY dy: Float,
        locationPt pt: CGPoint,
        isPrecise: Bool,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase
    ) {
        lastScrollTime = CACurrentMediaTime()
        pointerPt = pt
        let mayBegin = phase == .mayBegin
        let began = phase == .began
        let cancelled = phase == .cancelled || momentumPhase == .cancelled
        let gestureEnded = phase == .ended || phase == .cancelled
        let isMomentum = momentumPhase != []
        let momentumEnded = momentumPhase == .ended || momentumPhase == .cancelled
        let statelessPrecise = isPrecise && phase == [] && !isMomentum

        if mayBegin || began {
            terminateActiveScrollGesture(cancelled: true)
            scrollAccumDX = 0
            scrollAccumDY = 0
            scrollSignedDX = 0
            scrollSignedDY = 0
            if mayBegin {
                if let hZone = lastScene?.horizontalScrollZone(at: pt) {
                    controller?.handleHorizontalScroll(zoneID: hZone.id, deltaX: 0, phase: .mayBegin, momentumPhase: [], isPrecise: isPrecise, viewportPt: bounds.size)
                }
                controller?.handleVerticalScroll(deltaY: 0, phase: .mayBegin, momentumPhase: [], isPrecise: isPrecise, viewportPt: bounds.size)
                return
            }
        }

        if isPrecise {
            if statelessPrecise {
                if !isStatelessScrollActive {
                    terminateActiveScrollGesture(cancelled: true)
                    scrollAccumDX = 0
                    scrollAccumDY = 0
                    scrollSignedDX = 0
                    scrollSignedDY = 0
                    isStatelessScrollActive = true
                }
                scheduleStatelessScrollEnd()
            } else if isStatelessScrollActive {
                terminateActiveScrollGesture(cancelled: true)
            }

            var justLocked = false
            if scrollAxisLock == .undecided {
                scrollAccumDX += abs(dx)
                scrollAccumDY += abs(dy)
                scrollSignedDX += dx
                scrollSignedDY += dy
                let hZoneAtPt = lastScene?.horizontalScrollZone(at: pt)
                if hZoneAtPt == nil {
                    // No horizontal scroll zone under the pointer: lock vertically immediately
                    // with zero 4pt deadzone so gentle trackpad pulls & rubber-banding start on pixel 1.
                    scrollAxisLock = .vertical
                    justLocked = true
                } else if scrollAccumDX + scrollAccumDY >= 4.0 {
                    if let hZone = hZoneAtPt,
                       scrollAccumDX > scrollAccumDY * 1.15 {
                        scrollAxisLock = .horizontal(zoneID: hZone.id)
                    } else {
                        scrollAxisLock = .vertical
                    }
                    justLocked = true
                } else if !gestureEnded && !momentumEnded {
                    return
                }
            } else if case .horizontal(let zoneID) = scrollAxisLock, !isMomentum {
                scrollAccumDX += abs(dx)
                scrollAccumDY += abs(dy)
                scrollSignedDY += dy
                // 3x vertical hand-back during a diagonal swipe
                if scrollAccumDY >= 18.0 && scrollAccumDY > scrollAccumDX * 3.0 {
                    if scrollGestureDispatchedBegan {
                        controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: .cancelled, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
                        scrollGestureDispatchedBegan = false
                    }
                    scrollAxisLock = .vertical
                    justLocked = true
                }
            }

            let effDX = justLocked ? scrollSignedDX : dx
            let effDY = justLocked ? scrollSignedDY : dy
            let basePhase: NSEvent.Phase = (phase == [] && !isMomentum) ? .changed : phase
            let effPhase: NSEvent.Phase = (justLocked && !isMomentum && !gestureEnded) ? .began : basePhase

            switch scrollAxisLock {
            case .horizontal(let zoneID):
                if !isMomentum {
                    isMomentumScrollActive = false
                    if cancelled {
                        if scrollGestureDispatchedBegan {
                            controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: .cancelled, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
                            scrollGestureDispatchedBegan = false
                        }
                        scrollAxisLock = .undecided
                    } else {
                        if abs(effDX) > 0.05 {
                            let sendPhase: NSEvent.Phase = !scrollGestureDispatchedBegan ? .began : effPhase
                            scrollGestureDispatchedBegan = true
                            controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: effDX, phase: sendPhase, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
                        }
                        if gestureEnded && scrollGestureDispatchedBegan {
                            controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: .ended, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
                            scrollGestureDispatchedBegan = false
                        }
                    }
                } else {
                    isMomentumScrollActive = !(momentumEnded || cancelled)
                    if abs(effDX) > 0.05 && !cancelled {
                        controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: effDX, phase: [], momentumPhase: momentumPhase, isPrecise: true, viewportPt: bounds.size)
                    }
                    if momentumEnded || abs(effDX) < 0.05 {
                        controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: [], momentumPhase: cancelled ? .cancelled : .ended, isPrecise: true, viewportPt: bounds.size)
                        isMomentumScrollActive = false
                    }
                    if momentumEnded {
                        scrollAxisLock = .undecided
                        scrollGestureDispatchedBegan = false
                    }
                }
            case .vertical, .undecided:
                if !isMomentum {
                    isMomentumScrollActive = false
                    if cancelled {
                        controller?.handleVerticalScroll(deltaY: 0, phase: .cancelled, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
                        scrollAxisLock = .undecided
                        scrollGestureDispatchedBegan = false
                    } else {
                        if abs(effDY) > 0.001 || effPhase == .began {
                            let sendPhase: NSEvent.Phase = !scrollGestureDispatchedBegan ? .began : effPhase
                            scrollGestureDispatchedBegan = true
                            controller?.handleVerticalScroll(deltaY: effDY, phase: sendPhase, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
                        }
                        if gestureEnded {
                            controller?.handleVerticalScroll(deltaY: 0, phase: .ended, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
                            scrollGestureDispatchedBegan = false
                        }
                    }
                } else {
                    isMomentumScrollActive = !(momentumEnded || cancelled)
                    if abs(effDY) > 0.001 && !cancelled {
                        controller?.handleVerticalScroll(deltaY: effDY, phase: [], momentumPhase: momentumPhase, isPrecise: true, viewportPt: bounds.size)
                    }
                    if momentumEnded || cancelled {
                        controller?.handleVerticalScroll(deltaY: 0, phase: [], momentumPhase: cancelled ? .cancelled : .ended, isPrecise: true, viewportPt: bounds.size)
                        isMomentumScrollActive = false
                        scrollAxisLock = .undecided
                        scrollGestureDispatchedBegan = false
                    }
                }
            }
        } else {
            controller?.handleVerticalScroll(deltaY: dy, phase: [], momentumPhase: [], isPrecise: false, viewportPt: bounds.size)
        }
        inputContext?.invalidateCharacterCoordinates()
        requestRender(immediateWake: true)
    }

    private func scheduleStatelessScrollEnd() {
        scrollStatelessEndWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isStatelessScrollActive else { return }
            self.finishStatelessScrollGesture()
        }
        scrollStatelessEndWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    /// Cleanly terminates any in-flight touch, phase-less, or momentum scroll gesture before starting a new one.
    private func terminateActiveScrollGesture(cancelled: Bool) {
        let hadActive = scrollGestureDispatchedBegan || isStatelessScrollActive
        let hadMomentum = isMomentumScrollActive
        let prevLock = scrollAxisLock
        scrollStatelessEndWorkItem?.cancel()
        scrollStatelessEndWorkItem = nil
        isStatelessScrollActive = false
        isMomentumScrollActive = false
        scrollAxisLock = .undecided
        scrollAccumDX = 0
        scrollAccumDY = 0
        scrollSignedDX = 0
        scrollSignedDY = 0
        scrollGestureDispatchedBegan = false
        let endPhase: NSEvent.Phase = cancelled ? .cancelled : .ended
        if hadActive {
            switch prevLock {
            case .horizontal(let zoneID):
                controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: endPhase, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
            case .vertical, .undecided:
                controller?.handleVerticalScroll(deltaY: 0, phase: endPhase, momentumPhase: [], isPrecise: true, viewportPt: bounds.size)
            }
        } else if hadMomentum {
            switch prevLock {
            case .horizontal(let zoneID):
                controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, phase: [], momentumPhase: endPhase, isPrecise: true, viewportPt: bounds.size)
            case .vertical, .undecided:
                controller?.handleVerticalScroll(deltaY: 0, phase: [], momentumPhase: endPhase, isPrecise: true, viewportPt: bounds.size)
            }
        }
    }

    /// Terminates an active phase-less precise scroll gesture (invoked on inactivity timeout or tests).
    public func finishStatelessScrollGesture() {
        scrollStatelessEndWorkItem?.cancel()
        scrollStatelessEndWorkItem = nil
        guard isStatelessScrollActive else { return }
        terminateActiveScrollGesture(cancelled: false)
        requestRender()
    }

    @objc private func handleMagnification(_ recognizer: NSMagnificationGestureRecognizer) {
        let phase: NSEvent.Phase
        switch recognizer.state {
        case .began: phase = .began
        case .changed: phase = .changed
        case .ended, .cancelled: phase = .ended
        default: return
        }
        let delta = Float(recognizer.magnification)
        recognizer.magnification = 0
        controller?.handlePinch(magnificationDelta: delta, phase: phase, timestamp: CACurrentMediaTime())
        requestRender()
    }

    private func cycleKeyboardFocus(backward: Bool) -> Bool {
        guard let scene = lastScene else { return false }
        let minZ = activeModalMinZOrder
        let focusable = scene.hitRegions.filter { r in
            guard r.isEnabled else { return false }
            if let minZ, r.zOrder < minZ { return false }
            switch r.role {
            case .button, .toggle, .toggleChip, .tab, .radioButton, .pageDot, .disclosure, .slider, .popUpButton, .textField, .textArea, .searchField, .menuItem:
                let b = r.screenBoundingRectPt
                return b.width >= 6 && b.height >= 6
            default:
                return false
            }
        }
        guard !focusable.isEmpty else { return false }
        let nextID: String
        if let cur = focusedElementID, let idx = focusable.firstIndex(where: { $0.id == cur }) {
            let nextIdx = backward
                ? (idx - 1 + focusable.count) % focusable.count
                : (idx + 1) % focusable.count
            nextID = focusable[nextIdx].id
        } else {
            nextID = (backward ? focusable.last : focusable.first)!.id
        }
        setKeyboardFocus(to: nextID)
        _ = scrollElementToVisible(id: nextID)
        return true
    }

    public override func resignFirstResponder() -> Bool {
        dismissContextMenu(animated: false)
        cancelActivePointerAndScrollTracking()
        focusIsKeyboardDriven = false
        discardIMEIfNeeded()
        controller?.handleResignFirstResponder()
        requestRender()
        return super.resignFirstResponder()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        // Do not steal Command shortcuts while an embedded SwiftUI subview/responder owns focus
        if let fr = window?.firstResponder, fr !== self, fr !== window {
            if let v = fr as? NSView, v.isDescendant(of: self) {
                return super.performKeyEquivalent(with: event)
            }
            if fr is NSTextView {
                return super.performKeyEquivalent(with: event)
            }
        }
        let keyEv = KeyEvent(
            keyCode: event.keyCode,
            characters: event.characters ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            modifiers: mapModifiers(event.modifierFlags),
            isRepeat: event.isARepeat
        )
        let prevEditorID = controller?.activeTextInputContext?.id
        let hadMarked = hasMarkedText()
        if controller?.handleKeyDown(keyEv) == true {
            let nextEditorID = controller?.activeTextInputContext?.id
            if hadMarked && prevEditorID != nextEditorID {
                inputContext?.discardMarkedText()
            }
            window?.makeFirstResponder(self)
            isCaretBlinkVisible = true
            caretBlinkStartTime = CACurrentMediaTime()
            if let activeID = nextEditorID {
                focusedElementID = activeID
            } else if prevEditorID != nil {
                focusedElementID = nil
            }
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu {
            if !menu.isDismissing {
                applyContextMenuResult(menu.handleKeyDown(event))
            }
            return
        }
        isCaretBlinkVisible = true
        caretBlinkStartTime = CACurrentMediaTime()
        let activeTextBefore = controller?.activeTextInputContext
        let hasTextDelegate = (controller?.textInputDelegate != nil)
        // Escape during active IME composition cancels marked text FIRST before switching logical focus!
        if event.keyCode == 53 && (activeTextBefore != nil || hasTextDelegate) && hasMarkedText() {
            interpretKeyEvents([event])
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        let keyEv = KeyEvent(
            keyCode: event.keyCode,
            characters: event.characters ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            modifiers: mapModifiers(event.modifierFlags),
            isRepeat: event.isARepeat
        )
        if controller?.handleKeyDown(keyEv) == true {
            if let activeID = controller?.activeTextInputContext?.id {
                focusedElementID = activeID
            } else if activeTextBefore != nil {
                focusedElementID = nil
            }
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return
        }
        if hasTextDelegate {
            interpretKeyEvents([event])
            requestRender(immediateWake: true)
            return
        }
        var nextFocus = focusedElementID
        if controller?.handleNativeKeyDown(event, focusedElementID: &nextFocus) == true {
            if nextFocus != nil { focusIsKeyboardDriven = true }
            focusedElementID = nextFocus
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return
        }
        let activeText = controller?.activeTextInputContext
        // Keyboard Tab / Shift+Tab focus loop across interactive controls (except multiline Tab indent)
        if event.keyCode == 48 {
            let backward = keyEv.modifiers.contains(.shift)
            if activeText == nil || activeText?.multiline == false || backward {
                if cycleKeyboardFocus(backward: backward) {
                    if let fid = focusedElementID,
                       let region = lastScene?.hitRegions.first(where: { $0.id == fid }),
                       (region.role == .textField || region.role == .textArea || region.role == .searchField) {
                        if controller?.activeTextInputContext?.id != region.id && hasMarkedText() {
                            inputContext?.discardMarkedText()
                            controller?.mutateActiveTextEditor { $0.unmarkText() }
                        }
                        controller?.handleAction(id: region.actionID, pointPt: region.screenCenterPt, modifiers: [], clickCount: 1)
                    }
                    syncCaretBlinkTimer()
                    requestRender()
                    return
                }
            }
        }
        // Space or Return activates the keyboard-focused button/tab/toggle when not editing text
        if activeText == nil, focusIsKeyboardDriven, (event.keyCode == 36 || event.keyCode == 49),
           let fid = focusedElementID,
           let region = lastScene?.hitRegions.first(where: { r in
               guard r.id == fid && r.isEnabled else { return false }
               if let minZ = activeModalMinZOrder, r.zOrder < minZ { return false }
               return true
           }) {
            performAccessibilityPress(regionID: region.id, actionID: region.actionID, centerPt: region.screenCenterPt)
            return
        }
        if activeText != nil {
            interpretKeyEvents([event])
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        super.keyDown(with: event)
    }

    private func ensureActiveEditorCaretVisible() {
        guard let ctx = controller?.activeTextInputContext else { return }
        let padX: Float = 24
        let padY: Float = ctx.multiline ? 20 : 12
        let vpW = max(24, Float(ctx.rectPt.width - ctx.trailingInsetPt) - padX)
        let vpH = max(18, Float(ctx.rectPt.height) - padY)
        controller?.mutateActiveTextEditor { editor in
            let updatedLayout = TextEditorLayout.compute(
                text: editor.text,
                atlas: compositor.atlas,
                role: ctx.layout.role,
                fontSizePt: ctx.layout.fontSizePt,
                lineHeightPt: ctx.layout.lineHeightPt,
                maxWidthPt: vpW,
                multiline: ctx.multiline
            )
            editor.ensureCaretVisible(
                viewportWidth: vpW,
                viewportHeight: vpH,
                layout: updatedLayout,
                atlas: compositor.atlas,
                multiline: ctx.multiline
            )
        }
        axBridge.notifyValueChanged(regionID: ctx.id)
        axBridge.notifySelectedTextChanged(regionID: ctx.id)
    }

    // MARK: - Pure-Metal NSTextInputClient (CJK IME, Dead Keys, Dictation, Emoji)

    public func insertText(_ string: Any, replacementRange: NSRange) {
        let str: String
        if let attr = string as? NSAttributedString { str = attr.string }
        else if let s = string as? String { str = s }
        else { return }

        if let textInput = controller?.textInputDelegate, controller?.activeTextInputContext == nil {
            textInput.insertText(str, replacementRange: replacementRange)
            requestRender()
            return
        }
        let rep: Range<Int>? = (replacementRange.location != NSNotFound)
            ? replacementRange.location..<(replacementRange.location + replacementRange.length)
            : nil
        controller?.mutateActiveTextEditor { editor in
            editor.insertText(str, replacementRangeUTF16: rep)
        }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let str: String
        var clauses: [MarkedClauseSpan] = []
        if let attr = string as? NSAttributedString {
            str = attr.string
            attr.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: attr.length), options: []) { val, range, _ in
                let style = (val as? Int) ?? 0
                let isActive = (style & NSUnderlineStyle.thick.rawValue) != 0
                clauses.append(MarkedClauseSpan(relativeUTF16Range: range.location..<(range.location + range.length), isActive: isActive))
            }
        } else if let s = string as? String {
            str = s
        } else {
            return
        }

        if let textInput = controller?.textInputDelegate, controller?.activeTextInputContext == nil {
            textInput.setMarkedText(str, selectedRange: selectedRange, replacementRange: replacementRange, clauses: clauses)
            requestRender()
            return
        }
        let selRel = selectedRange.location..<(selectedRange.location + selectedRange.length)
        let rep: Range<Int>? = (replacementRange.location != NSNotFound)
            ? replacementRange.location..<(replacementRange.location + replacementRange.length)
            : nil
        controller?.mutateActiveTextEditor { editor in
            editor.setMarkedText(str, selectedRangeRelative: selRel, replacementRangeUTF16: rep, clauses: clauses)
        }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    public func unmarkText() {
        if let textInput = controller?.textInputDelegate, controller?.activeTextInputContext == nil {
            textInput.unmarkText()
            requestRender()
            return
        }
        controller?.mutateActiveTextEditor { $0.unmarkText() }
        requestRender()
    }

    public func selectedRange() -> NSRange {
        // Never return NSNotFound when a text client is queried — third-party CJK IMEs
        // (Sogou, WeType, Rime, Apple Pinyin) can abort candidate placement on NSNotFound.
        if let ed = controller?.readActiveTextEditor() {
            return NSRange(location: ed.selectionUTF16.lowerBound, length: ed.selectionUTF16.count)
        }
        return controller?.textInputDelegate?.selectedRange() ?? NSRange(location: 0, length: 0)
    }

    public func markedRange() -> NSRange {
        if let mr = controller?.readActiveTextEditor()?.markedRangeUTF16 {
            return NSRange(location: mr.lowerBound, length: mr.count)
        }
        return controller?.textInputDelegate?.markedRange() ?? NSRange(location: NSNotFound, length: 0)
    }

    public func hasMarkedText() -> Bool {
        if let ed = controller?.readActiveTextEditor() {
            return ed.hasMarkedText
        }
        return controller?.textInputDelegate?.hasMarkedText() ?? false
    }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        if let ed = controller?.readActiveTextEditor() {
            guard range.location != NSNotFound else { return nil }
            let len = ed.utf16Length
            let lo = max(0, min(len, range.location))
            let hi = max(lo, min(len, range.location + range.length))
            actualRange?.pointee = NSRange(location: lo, length: hi - lo)
            return NSAttributedString(string: ed.substring(inUTF16Range: lo..<hi))
        }
        return controller?.textInputDelegate?.attributedSubstring(forProposedRange: range, actualRange: actualRange)
    }

    public func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        [.underlineStyle, .markedClauseSegment]
    }

    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let win = window else { return .zero }
        if let ctx = controller?.activeTextInputContext, let ed = controller?.readActiveTextEditor() {
            let pos = max(0, min(ed.utf16Length, range.location == NSNotFound ? ed.caretUTF16 : range.location))
            let endPos = max(pos, min(ed.utf16Length, pos + max(0, range.length)))
            let p0 = ctx.layout.caretPoint(forUTF16: pos, atlas: compositor.atlas)
            let p1 = ctx.layout.caretPoint(forUTF16: endPos, atlas: compositor.atlas)
            let sameLine = (p0.lineIndex == p1.lineIndex)
            let padY: CGFloat = ctx.multiline ? 10 : max(4, (ctx.rectPt.height - CGFloat(ctx.layout.lineHeightPt)) * 0.5)
            // Use min(p0.xPt, p1.xPt) + abs(p1.xPt - p0.xPt) so RTL text runs (Arabic, Hebrew)
            // produce accurate candidate-window rects instead of collapsing to 2pt width.
            let minXPt = sameLine ? min(p0.xPt, p1.xPt) : p0.xPt
            let maxXPt = sameLine ? max(p0.xPt, p1.xPt) : p0.xPt
            let rawX = ctx.rectPt.minX + 12 + CGFloat(minXPt - ed.scrollX)
            let rawY = ctx.rectPt.minY + padY + CGFloat(p0.yPt - ed.scrollY)
            let clampedX = max(ctx.rectPt.minX + 4, min(ctx.rectPt.maxX - 4, rawX))
            let clampedY = max(ctx.rectPt.minY + 2, min(ctx.rectPt.maxY - CGFloat(ctx.layout.lineHeightPt), rawY))
            let width = sameLine ? max(2, CGFloat(maxXPt - minXPt)) : max(2, ctx.rectPt.maxX - clampedX - 8)
            actualRange?.pointee = NSRange(location: pos, length: sameLine ? (endPos - pos) : 0)
            let localRect = NSRect(x: clampedX, y: clampedY, width: width, height: CGFloat(ctx.layout.lineHeightPt))
            let inWin = convert(localRect, to: nil)
            return win.convertToScreen(inWin)
        }
        if let textInput = controller?.textInputDelegate {
            let viewRect = textInput.firstRectInViewPt(forCharacterRange: range, actualRange: actualRange)
            return win.convertToScreen(convert(viewRect, to: nil))
        }
        return .zero
    }

    public func characterIndex(for point: NSPoint) -> Int {
        guard let win = window else { return NSNotFound }
        let winPt = win.convertPoint(fromScreen: point)
        let viewPt = convert(winPt, from: nil)
        if let ctx = controller?.activeTextInputContext, let ed = controller?.readActiveTextEditor() {
            let localPt = CGPoint(x: viewPt.x - ctx.rectPt.minX - 12 + CGFloat(ed.scrollX), y: viewPt.y - ctx.rectPt.minY - 10 + CGFloat(ed.scrollY))
            return ctx.layout.utf16Offset(atLocalPoint: localPt, atlas: compositor.atlas)
        }
        return controller?.textInputDelegate?.characterIndexInViewPt(for: viewPt) ?? NSNotFound
    }

    public override func doCommand(by selector: Selector) {
        if controller?.activeTextInputContext == nil {
            if let textInput = controller?.textInputDelegate, textInput.handleEditorCommand(selector) {
                requestRender()
                return
            }
            var nextFocus = focusedElementID
            if controller?.handleCommandSelector(selector, focusedElementID: &nextFocus) == true {
                focusedElementID = nextFocus
                requestRender()
                return
            }
            return
        }
        guard let ctx = controller?.activeTextInputContext else { return }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if ctx.multiline {
                controller?.mutateActiveTextEditor { $0.perform(.insertNewline, layout: ctx.layout, atlas: compositor.atlas) }
            } else {
                controller?.handleTextInputSubmit()
            }
            requestRender()
            return
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            if hasMarkedText() {
                inputContext?.discardMarkedText()
                controller?.mutateActiveTextEditor { $0.setMarkedText("", selectedRangeRelative: 0..<0) }
                requestRender()
            }
            return
        }
        if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            if ctx.multiline {
                controller?.mutateActiveTextEditor { $0.perform(.insertNewline, layout: ctx.layout, atlas: compositor.atlas) }
                requestRender()
            }
            return
        }
        let cmd: TextEditorCommand? = switch selector {
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)): .moveLeft
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)): .moveRight
        case #selector(NSResponder.moveUp(_:)): .moveUp
        case #selector(NSResponder.moveDown(_:)): .moveDown
        case #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveBackwardAndModifySelection(_:)): .moveLeftAndModifySelection
        case #selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveForwardAndModifySelection(_:)): .moveRightAndModifySelection
        case #selector(NSResponder.moveUpAndModifySelection(_:)): .moveUpAndModifySelection
        case #selector(NSResponder.moveDownAndModifySelection(_:)): .moveDownAndModifySelection
        case #selector(NSResponder.moveWordLeft(_:)), #selector(NSResponder.moveWordBackward(_:)): .moveWordLeft
        case #selector(NSResponder.moveWordRight(_:)), #selector(NSResponder.moveWordForward(_:)): .moveWordRight
        case #selector(NSResponder.moveWordLeftAndModifySelection(_:)), #selector(NSResponder.moveWordBackwardAndModifySelection(_:)): .moveWordLeftAndModifySelection
        case #selector(NSResponder.moveWordRightAndModifySelection(_:)), #selector(NSResponder.moveWordForwardAndModifySelection(_:)): .moveWordRightAndModifySelection
        case #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)), #selector(NSResponder.moveToBeginningOfParagraph(_:)): .moveToBeginningOfLine
        case #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)), #selector(NSResponder.moveToEndOfParagraph(_:)): .moveToEndOfLine
        case #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)): .moveToBeginningOfLineAndModifySelection
        case #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)): .moveToEndOfLineAndModifySelection
        case #selector(NSResponder.moveToBeginningOfDocument(_:)): .moveToBeginningOfDocument
        case #selector(NSResponder.moveToEndOfDocument(_:)): .moveToEndOfDocument
        case #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)): .moveToBeginningOfDocumentAndModifySelection
        case #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)): .moveToEndOfDocumentAndModifySelection
        case #selector(NSResponder.insertTab(_:)): ctx.multiline ? .insertTab : nil
        case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): .pageUp
        case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): .pageDown
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteBackwardByDecomposingPreviousCharacter(_:)): .deleteBackward
        case #selector(NSResponder.deleteForward(_:)): .deleteForward
        case #selector(NSResponder.deleteWordBackward(_:)): .deleteWordBackward
        case #selector(NSResponder.deleteWordForward(_:)): .deleteWordForward
        case #selector(NSResponder.deleteToBeginningOfLine(_:)), #selector(NSResponder.deleteToBeginningOfParagraph(_:)): .deleteToBeginningOfLine
        case #selector(NSResponder.deleteToEndOfLine(_:)): .deleteToEndOfLine
        case #selector(NSResponder.deleteToEndOfParagraph(_:)): .deleteToEndOfParagraph
        case #selector(NSResponder.yank(_:)): .yank
        case #selector(NSResponder.transpose(_:)): .transpose
        case #selector(NSResponder.selectAll(_:)): .selectAll
        default: nil
        }
        if let cmd {
            controller?.mutateActiveTextEditor { $0.perform(cmd, layout: ctx.layout, atlas: compositor.atlas) }
            requestRender()
        }
    }

    // MARK: - Standard macOS Edit Menu Actions

    @objc public func copy(_ sender: Any?) {
        if let ed = controller?.readActiveTextEditor(), !ed.selectedText.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ed.selectedText, forType: .string)
            return
        }
        if let ti = controller?.textInputDelegate, ti.handleEditMenuAction(#selector(NSText.copy(_:))) {
            requestRender()
            return
        }
        _ = controller?.copyReadOnlySelection()
    }

    @objc public func cut(_ sender: Any?) {
        if let ed = controller?.readActiveTextEditor(), !ed.selectedText.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ed.selectedText, forType: .string)
            controller?.mutateActiveTextEditor { $0.perform(.deleteBackward) }
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        discardIMEIfNeeded()
        if let ti = controller?.textInputDelegate, ti.handleEditMenuAction(#selector(NSText.cut(_:))) {
            requestRender()
        }
    }

    @objc public func paste(_ sender: Any?) {
        if controller?.activeTextInputContext != nil {
            guard let raw = NSPasteboard.general.string(forType: .string), !raw.isEmpty else { return }
            let multiline = controller?.activeTextInputContext?.multiline ?? true
            let s = multiline ? raw : raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            controller?.mutateActiveTextEditor { $0.insertText(s) }
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        discardIMEIfNeeded()
        if let ti = controller?.textInputDelegate, ti.handleEditMenuAction(#selector(NSText.paste(_:))) {
            requestRender()
        }
    }

    @objc public override func selectAll(_ sender: Any?) {
        if controller?.activeTextInputContext != nil {
            controller?.mutateActiveTextEditor { $0.perform(.selectAll) }
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        if let ti = controller?.textInputDelegate, ti.handleEditMenuAction(#selector(NSResponder.selectAll(_:))) {
            requestRender()
            return
        }
        super.selectAll(sender)
    }

    @objc public func undo(_ sender: Any?) {
        if controller?.activeTextInputContext != nil {
            controller?.mutateActiveTextEditor { _ = $0.undo() }
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        if hasMarkedText() { inputContext?.discardMarkedText() }
        if let ti = controller?.textInputDelegate, ti.handleEditMenuAction(#selector(UndoManager.undo)) {
            requestRender()
        }
    }

    @objc public func redo(_ sender: Any?) {
        if controller?.activeTextInputContext != nil {
            controller?.mutateActiveTextEditor { _ = $0.redo() }
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        if hasMarkedText() { inputContext?.discardMarkedText() }
        if let ti = controller?.textInputDelegate, ti.handleEditMenuAction(#selector(UndoManager.redo)) {
            requestRender()
        }
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return false }
        if action == #selector(copy(_:)) {
            if let ed = controller?.readActiveTextEditor(), !ed.selectedText.isEmpty { return true }
            if let ti = controller?.textInputDelegate, ti.canPerformEditMenuAction(#selector(NSText.copy(_:))) { return true }
            return controller?.canCopyReadOnlySelection() ?? false
        }
        if controller?.activeTextInputContext != nil, let ed = controller?.readActiveTextEditor() {
            switch action {
            case #selector(cut(_:)):
                return !ed.selectedText.isEmpty
            case #selector(paste(_:)):
                return NSPasteboard.general.string(forType: .string) != nil
            case #selector(undo(_:)):
                return ed.canUndo
            case #selector(redo(_:)):
                return ed.canRedo
            case #selector(selectAll(_:)):
                return !ed.text.isEmpty
            default:
                return true
            }
        }
        if let ti = controller?.textInputDelegate {
            switch action {
            case #selector(cut(_:)), #selector(paste(_:)), #selector(selectAll(_:)):
                return ti.canPerformEditMenuAction(action)
            case #selector(undo(_:)), #selector(UndoManager.undo):
                return ti.canPerformEditMenuAction(#selector(UndoManager.undo))
            case #selector(redo(_:)), #selector(UndoManager.redo):
                return ti.canPerformEditMenuAction(#selector(UndoManager.redo))
            default:
                break
            }
        }
        return false
    }

    // MARK: - Lazy NSAccessibility Delegation

    public override func isAccessibilityElement() -> Bool { false }
    public override func accessibilityRole() -> NSAccessibility.Role? { controller?.accessibilityContainerRole ?? .group }
    public override func accessibilityLabel() -> String? { controller?.accessibilityPageTitle }
    public override func accessibilityChildren() -> [Any]? { axBridge.children() }
    public override func accessibilityHitTest(_ point: NSPoint) -> Any? { axBridge.hitTest(point) ?? self }
    public override var accessibilityFocusedUIElement: Any? { axBridge.focusedElement() ?? self }
    public override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] { axBridge.customRotors() }

    public func setKeyboardFocus(to elementID: String?) {
        focusIsKeyboardDriven = (elementID != nil)
        focusedElementID = elementID
        axBridge.postFocusChanged(for: elementID)
        requestRender()
    }

    public func performAccessibilityPress(regionID: String, actionID: String? = nil, centerPt: CGPoint) {
        let targetAction = actionID ?? regionID
        guard isActionAllowedByActiveModal(actionID: targetAction) else { return }
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu, !menu.isDismissing {
            applyContextMenuResult(menu.activateItem(forActionID: targetAction))
            return
        }
        focusedElementID = regionID
        controller?.handleAction(id: targetAction, pointPt: centerPt, modifiers: [], clickCount: 1)
        requestRender()
    }

    public func presentContextMenu(forActionID actionID: String, atViewPoint pt: CGPoint) -> Bool {
        guard isActionAllowedByActiveModal(actionID: actionID) else { return false }
        let hit = lastScene?.hitRegions.first(where: { $0.actionID == actionID || $0.id == actionID })
        guard let menu = controller?.contextMenu(at: pt, hit: hit, defaultMenu: nil), !menu.items.isEmpty else {
            return false
        }
        return openPureMetalContextMenu(menu: menu, at: pt)
    }

    public func performCarouselStep(sectionID: String, delta: Int) {
        controller?.handleCarouselStep(sectionID: sectionID, delta: delta)
        requestRender()
    }

    public func performSliderStep(actionID: String, delta: Int) {
        guard isActionAllowedByActiveModal(actionID: actionID) else { return }
        controller?.handleSliderStep(actionID: actionID, delta: delta)
        requestRender()
    }

    public func scrollElementToVisible(id elementID: String) -> Bool {
        guard let controller else { return false }
        let scrolled = controller.scrollRegionToVisible(regionID: elementID, viewportPt: bounds.size)
        if scrolled { requestRender() }
        return scrolled
    }

    public func accessibilityCustomActions(for actionID: String, supportsContextMenu: Bool) -> [NSAccessibilityCustomAction] {
        guard let controller, isActionAllowedByActiveModal(actionID: actionID) else { return [] }
        let explicit = controller.accessibilityCustomActions(for: actionID)
        if !explicit.isEmpty {
            return explicit.map { entry in
                NSAccessibilityCustomAction(name: entry.name) { [weak self] in
                    guard let self, self.isActionAllowedByActiveModal(actionID: actionID) else { return false }
                    return entry.handler()
                }
            }
        }
        let hit = lastScene?.hitRegions.first(where: { $0.actionID == actionID || $0.id == actionID })
        guard supportsContextMenu, let menu = controller.contextMenu(at: hit?.screenCenterPt ?? .zero, hit: hit, defaultMenu: nil) else { return [] }
        var actions: [NSAccessibilityCustomAction] = []
        for item in menu.items where !item.isSeparatorItem && !item.isHidden && !item.hasSubmenu && item.isEnabled && !item.title.isEmpty {
            let capturedAction = item.action
            let capturedTarget = item.target
            let capturedItem = item
            actions.append(NSAccessibilityCustomAction(name: item.title) { [weak self] in
                guard let self, self.isActionAllowedByActiveModal(actionID: actionID) else { return false }
                if let action = capturedAction {
                    NSApp.sendAction(action, to: capturedTarget, from: capturedItem)
                    return true
                }
                return false
            })
        }
        return actions
    }

    public func notifyAccessibilityLayoutChanged() {
        axBridge.postLayoutChanged()
    }

    public func postAccessibilityAnnouncement(_ message: String, priority: NSAccessibilityPriorityLevel = .medium) {
        axBridge.postAnnouncement(message, priority: priority)
    }

    // MARK: - NSDraggingDestination

    private func extractDragPayload(from info: NSDraggingInfo) -> (urls: [URL], strings: [String], pointPt: CGPoint) {
        let pb = info.draggingPasteboard
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: false]) as? [URL]) ?? []
        let strings = (pb.readObjects(forClasses: [NSString.self], options: nil) as? [String]) ?? []
        let pt = convert(info.draggingLocation, from: nil)
        return (urls, strings, pt)
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let controller, !controller.acceptedDragTypes.isEmpty else { return [] }
        let payload = extractDragPayload(from: sender)
        let op = controller.handleDragUpdated(urls: payload.urls, strings: payload.strings, pointPt: payload.pointPt)
        requestRender(immediateWake: true)
        return op
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let controller, !controller.acceptedDragTypes.isEmpty else { return [] }
        let payload = extractDragPayload(from: sender)
        let op = controller.handleDragUpdated(urls: payload.urls, strings: payload.strings, pointPt: payload.pointPt)
        requestRender()
        return op
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        controller?.handleDragExited()
        requestRender()
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let controller, !controller.acceptedDragTypes.isEmpty else { return false }
        let payload = extractDragPayload(from: sender)
        let ok = controller.handlePerformDrop(urls: payload.urls, strings: payload.strings, pointPt: payload.pointPt)
        requestRender(immediateWake: true)
        return ok
    }
}
#endif
