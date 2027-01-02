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
/// Optional AppKit file/pasteboard drag-and-drop delegate on `ZeroKitCanvasView` so apps can accept Finder
/// drags without wrapping `ZeroKitCanvasView` in a custom `NSView`. All coordinates are top-left ZeroKit points.
@MainActor
public protocol ZeroKitFileDropDelegate: AnyObject {
    func canvasView(_ canvasView: ZeroKitCanvasView, dragUpdated urls: [URL], strings: [String], at pointPt: CGPoint) -> NSDragOperation
    func canvasViewDragExited(_ canvasView: ZeroKitCanvasView)
    func canvasView(_ canvasView: ZeroKitCanvasView, performDrop urls: [URL], strings: [String], at pointPt: CGPoint) -> Bool
}

public extension ZeroKitFileDropDelegate {
    func canvasViewDragExited(_ canvasView: ZeroKitCanvasView) {}
}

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
    private var materialLuminosityLayer: CALayer?
    private var materialTintLayer: CALayer?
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
    /// or private QuartzCore `CABackdropLayer` + `CAFilter` inside a single root `NSView`).
    public var behindWindowMode: ZeroKitBehindWindowMode = .opaque {
        didSet {
            if behindWindowMode != oldValue {
                applyBehindWindowMode()
                requestRender()
            }
        }
    }

    /// When `true` (default, for standalone ZeroKit windows), `behindWindowMode` updates the hosting
    /// `NSWindow`'s `isOpaque`, `backgroundColor`, and shadow. Set to `false` when embedding one or
    /// more canvases inside an existing AppKit/SwiftUI window so the host retains window ownership.
    public var managesWindowAppearance: Bool = true {
        didSet {
            if managesWindowAppearance != oldValue && managesWindowAppearance {
                applyBehindWindowMode()
            }
        }
    }

    /// True if any private `CABackdropLayer` (behind-window backdrop or invisible luma probe) is currently active.
    public var isUsingPrivateCABackdropLayer: Bool { caBackdropLayer != nil || lumaProbeLayer != nil }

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

    /// Optional subrect in ZeroKit top-left canvas points restricting `CABackdropLayer.tracksLuma` sampling
    /// to a specific floating control (e.g. a pill or toolbar) instead of averaging the entire window.
    /// Pass `nil` to sample the full canvas bounds.
    public var behindWindowLumaSubrectPt: CGRect? = nil {
        didSet {
            if behindWindowLumaSubrectPt != oldValue {
                applyBehindWindowLumaSubrect()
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
            if let retained = retainedSceneAdapter, controller !== retained {
                retainedSceneAdapter = nil
            }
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
                lastCompletedScene = nil
                inFlightScenes.removeAll(keepingCapacity: true)
                interactionSuspendedByGPUFailure = false
                sceneGeneration &+= 1
                axBridge.invalidateAll()
                refreshDraggedTypes()
                if controller != nil {
                    requestRender()
                } else {
                    isDirty = false
                    pauseDisplayLinkForIdle()
                }
            }
        }
    }

    private var retainedSceneAdapter: ZeroKitMacSceneControllerAdapter?
    public private(set) var consecutiveCommandBufferErrors: Int = 0
    private var lastCompletedScene: RenderScene?
    private var inFlightScenes: [UInt64: RenderScene] = [:]
    internal var interactionSuspendedByGPUFailure: Bool = false
    private var lastGPURecoveryProbeTime: CFTimeInterval = 0
    private var isMagnificationActive: Bool = false
    private var ignoreMagnificationUntilBegan: Bool = false
    /// Attaches a pure-`ZeroKitCore` `ZeroKitSceneController` directly to this macOS canvas view.
    public func setSceneController(_ sceneController: ZeroKitSceneController?) {
        let outgoingAdapter = retainedSceneAdapter
        if let sc = sceneController {
            let adapter = ZeroKitMacSceneControllerAdapter(sc)
            retainedSceneAdapter = adapter
            controller = adapter
        } else {
            controller = nil
            retainedSceneAdapter = nil
        }
        _ = outgoingAdapter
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
    /// When `true` (default), automatically switches to `.rgba16Float` Extended Dynamic Range (EDR)
    /// when attached to an XDR display (`maximumPotentialExtendedDynamicRangeColorComponentValue > 1.05`)
    /// so macOS 27 Liquid Glass specular rim catchlights gleam above 1.0 SDR white while remaining
    /// `.bgra8Unorm` on standard SDR displays. Explicitly assigning `enableEDR` overrides auto-detection.
    public var autoEnableEDROnXDRDisplays: Bool = true {
        didSet {
            if autoEnableEDROnXDRDisplays != oldValue {
                syncDisplayEDRHeadroom(requestRedraw: true)
            }
        }
    }
    private var isSyncingAutoEDR: Bool = false
    private var hasExplicitEDROverride: Bool = false

    /// Enables 16-bit half-float Extended Dynamic Range (EDR / HDR) rendering on XDR MacBook Pro
    /// and Pro Display XDR panels (`pixelFormat = .rgba16Float`, `wantsExtendedDynamicRangeContent = true`).
    /// SDR colors remain 100% identical while HDR values (`RGB > 1.0`) glow above SDR white.
    public var enableEDR: Bool = false {
        didSet {
            if !isSyncingAutoEDR {
                hasExplicitEDROverride = true
            }
            guard enableEDR != oldValue else { return }
            applyEDRMetalLayerConfiguration()
            if !isSyncingAutoEDR {
                requestRender(immediateWake: true)
            }
        }
    }

    private func applyEDRMetalLayerConfiguration() {
        compositor.enableEDR = enableEDR
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.pixelFormat = enableEDR ? .rgba16Float : .bgra8Unorm
        metalLayer.wantsExtendedDynamicRangeContent = enableEDR
        if #available(macOS 26.0, *) {
            metalLayer.preferredDynamicRange = enableEDR ? .high : .standard
        }
        metalLayer.colorspace = CGColorSpace(name: enableEDR ? CGColorSpace.extendedDisplayP3 : CGColorSpace.displayP3)
        CATransaction.commit()
    }

    private func resolvedDisplayEDRHeadroom() -> Float {
        guard enableEDR else { return 1.0 }
        let scr = window?.screen ?? NSScreen.main
        let curEDR = Float(scr?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0)
        return curEDR.isFinite ? max(1.0, curEDR) : 1.0
    }

    private func syncDisplayEDRHeadroom(requestRedraw: Bool) {
        if autoEnableEDROnXDRDisplays && !hasExplicitEDROverride {
            let scr = window?.screen ?? NSScreen.main
            let potEDR = Float(scr?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0)
            let shouldEnable = potEDR.isFinite && potEDR > 1.05
            if shouldEnable != enableEDR {
                isSyncingAutoEDR = true
                enableEDR = shouldEnable
                isSyncingAutoEDR = false
                if requestRedraw {
                    requestRender(immediateWake: true)
                }
                return
            }
        }
        if requestRedraw {
            requestRender()
        }
    }
    public var isLightMode: Bool = false {
        didSet {
            if isLightMode != oldValue { requestRender() }
        }
    }

    /// Optional passive hardware telemetry & frame-lifecycle hooks (zero extra CADisplayLink or CAMetalLayer).
    public var onFramePresented: (@Sendable (_ presentedTime: CFTimeInterval, _ targetTimestamp: CFTimeInterval) -> Void)?
    public var onFrameCommitted: ((_ canvas: ZeroKitCanvasView, _ targetTimestamp: CFTimeInterval, _ willEnterIdle: Bool) -> Void)?
    public var onIdleStateChanged: ((_ isIdle: Bool) -> Void)?
    /// Optional pre-frame vblank hook. Return `true` if a synchronous frame was already presented for this tick.
    public var onBeforeFrameRender: ((_ now: CFTimeInterval) -> Bool)?
    /// Optional post-commit metrics hook invoked after `step + buildScene + Metal encode`.
    public var onDidCommitFrame: ((_ totalAppWorkMs: Double, _ metrics: PerfMetrics) -> Void)?

    public private(set) var reduceMotion: Bool = false
    public private(set) var reduceTransparency: Bool = false
    /// Optional test/preview override for `NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency`.
    public var reduceTransparencyOverride: Bool? = nil {
        didSet {
            if reduceTransparencyOverride != oldValue {
                refreshSystemAccessibilityPreferences(notifyController: false)
                applyBehindWindowMode()
                requestRender()
            }
        }
    }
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
    /// Unified pointer state machine shared by live mouse events, `TestHarness`, and `--agent-inspect`.
    public let pointerTracker = ZeroKitPointerTracker()
    /// Hardware input-to-presentation latency ring (`NSEvent.timestamp` -> `MTLDrawable.presentedTime`).
    public let inputLatencyTracker = ZeroKitInputLatencyTracker()
    /// Persistent fail-closed sensitivity registry carried across scene transitions for inspector/screenshot redaction.
    internal var sensitivityRegistry = ZeroKitSensitivityRegistry()
    /// Semantic ID of the button/control currently pressed while the pointer remains inside its bounds.
    public var pressedElementID: String? { pointerTracker.pressedElementID }
    /// True while a mouseDown-to-mouseUp button press tracking session is active.
    public var isTrackingButton: Bool { pointerTracker.isTrackingButton }
    /// True ONLY when focus came from keyboard/VoiceOver navigation (prevents sticky focus rings on mouse click).
    public internal(set) var focusIsKeyboardDriven: Bool = false
    /// Visual focus ring ID passed to `buildScene`: matches macOS HIG where mouse clicks on
    /// buttons/tabs/controls never leave sticky blue focus rings — focus rings appear ONLY on
    /// keyboard/VoiceOver navigation (`focusIsKeyboardDriven`) or inside an active text input field.
    public var visibleFocusedElementID: String? {
        guard isKeyboardFocusable else { return nil }
        if focusIsKeyboardDriven { return focusedElementID }
        if let activeTextID = controller?.activeTextInputContext?.id, activeTextID == focusedElementID {
            return activeTextID
        }
        return nil
    }
    public var focusedElementID: String? {
        didSet {
            if !isKeyboardFocusable, focusedElementID != nil {
                focusedElementID = nil
                return
            }
            if focusedElementID != oldValue {
                controller?.handleAccessibilityFocusChanged(to: focusedElementID)
                axBridge.notifyFocusChanged()
            }
        }
    }
    private var focusTypeahead = TypeaheadState()
    /// Minimum zOrder of any open modal overlay (pure-Metal context menu or controller modal popover).
    public var activeModalMinZOrder: Int? {
        if activeContextMenu != nil { return 9100 }
        if let z = controller?.modalMinZOrder { return z }
        if controller?.isModalOverlayOpen == true { return 190 }
        return nil
    }
    /// When `true` (e.g. floating HUD bar), clicking controls never steals first responder from the active page.
    public var refusesFirstResponderOnMouseDown: Bool = false
    /// Controls whether this canvas participates in AppKit first-responder and Tab key-view traversal (`acceptsFirstResponder`).
    /// Set to `false` for decorative canvases or embedded surfaces where the host window owns keyboard focus.
    public var isKeyboardFocusable: Bool = true {
        didSet {
            if !isKeyboardFocusable {
                focusIsKeyboardDriven = false
                discardIMEIfNeeded()
                if window?.firstResponder === self {
                    window?.makeFirstResponder(nil)
                }
                if focusedElementID != nil {
                    focusedElementID = nil
                }
            }
        }
    }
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
    internal var hasActiveContextMenuBlocking: Bool {
        if let menu = activeContextMenu { return !menu.isDismissing }
        return false
    }
    internal var activeContextMenu: ZeroKitContextMenuOverlay?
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

    /// Preferred `CAMetalLayer.maximumDrawableCount` at rest (`2` or `3`, clamped to `2...3`).
    /// Defaults to `2` to save 15–45 MB of Retina IOSurface memory at rest (dynamically bumped to `3`
    /// during live resize). Set to `3` to prioritize triple-buffered scroll smoothness over idle VRAM.
    public var preferredMaximumDrawableCount: Int = 2 {
        didSet {
            let clamped = clampedPreferredDrawableCount
            if preferredMaximumDrawableCount != clamped {
                preferredMaximumDrawableCount = clamped
            }
            if clamped >= 3 {
                pendingDrawableDrainSkip = false
            }
            if !effectiveLiveResize {
                metalLayer.maximumDrawableCount = clamped
            } else {
                metalLayer.maximumDrawableCount = max(clamped, 3)
            }
        }
    }

    private var clampedPreferredDrawableCount: Int {
        max(2, min(3, preferredMaximumDrawableCount))
    }

    /// Enables the 2-drawable queue drain recovery heuristic (skipping 1 display-link tick when
    /// `nextDrawable()` stalls > 0.5× vsync while frame work is fast). Automatically inactive when
    /// `metalLayer.maximumDrawableCount >= 3`. Set to `false` to never drop ticks on 2-drawable rings.
    public var enablesDrawableDrainSkip: Bool = true {
        didSet {
            if !enablesDrawableDrainSkip {
                pendingDrawableDrainSkip = false
            }
        }
    }

    /// Set `true` during a programmatic window-resize sweep so `CAMetalLayer.presentsWithTransaction`
    /// stays latched continuously (matching manual `inLiveResize`) instead of toggling per frame.
    public var isProgrammaticLiveResize: Bool = false {
        didSet {
            guard isProgrammaticLiveResize != oldValue else { return }
            if isProgrammaticLiveResize {
                syncPresentRestoreGen &+= 1
                metalLayer.maximumDrawableCount = max(clampedPreferredDrawableCount, 3)
                metalLayer.presentsWithTransaction = true
                requestRender()
            } else {
                if !inLiveResize {
                    metalLayer.presentsWithTransaction = false
                    metalLayer.maximumDrawableCount = clampedPreferredDrawableCount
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
    internal var caretBlinkStartTime: CFTimeInterval = CACurrentMediaTime()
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
    private var hasPendingLiveResizePresent: Bool = false
    private var lastVideoDrawTime: CFTimeInterval = 0
    private var recentFrameTimestamps: [CFTimeInterval] = []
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
    public override var mouseDownCanMoveWindow: Bool {
        if let zkw = window as? ZeroKitWindow, zkw.hasCustomWindowChrome {
            return false
        }
        return super.mouseDownCanMoveWindow
    }
    public override var acceptsFirstResponder: Bool { isKeyboardFocusable }
    public override func becomeFirstResponder() -> Bool {
        isKeyboardFocusable && super.becomeFirstResponder()
    }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if behindWindowMode == .transparentOverlay { return true }
        if let event,
           let zkw = window as? ZeroKitWindow,
           zkw.hasCustomWindowChrome,
           !zkw.hasBlockingModalOrContextMenu() {
            let winTopLeft = CGPoint(x: event.locationInWindow.x, y: zkw.frame.height - event.locationInWindow.y)
            guard !ZeroKitWindowStoplights.containsGroup(pointPt: winTopLeft, window: zkw) else {
                return super.acceptsFirstMouse(for: event)
            }
            let pt = convert(event.locationInWindow, from: nil)
            if let hit = lastScene?.hitTest(pointPt: pt, minZOrder: nil),
               hit.isInteractive,
               hit.role != .group {
                return super.acceptsFirstMouse(for: event)
            }
            if controller?.isWindowDragRegion(pointPt: pt) == true {
                return true
            }
        }
        return super.acceptsFirstMouse(for: event)
    }

    /// Shared GPU pool (`GlyphAtlas`, `MTLCommandQueue`, compiled PSOs, and shared `TexturePool`) backing this canvas.
    public var sharedPool: CompositorSharedResources { compositor.resources }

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
        guard !isRenderingFrame, !compositor.isEncodingFrameGraph, let ctrl = controller, bounds.width > 1, bounds.height > 1 else {
            return nil
        }
        isRenderingFrame = true
        defer { isRenderingFrame = false }
        let now = CACurrentMediaTime()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame(now: now)
        let scale = lastScene?.scale ?? Float(window?.backingScaleFactor ?? (metalLayer.contentsScale > 0 ? metalLayer.contentsScale : (NSScreen.main?.backingScaleFactor ?? 2.0)))
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let topSafe = max(safeAreaInsets.top, ctrl.minimumTopSafeAreaPt)
        let textScale = Float(max(0.85, min(1.85, NSFont.preferredFont(forTextStyle: .body).pointSize / 13.0)))
        let sysAccent: SIMD4<Float>? = followSystemAccent ? readSystemAccentColor() : nil
        let tempCtx = RenderContext(atlas: compositor.atlas)
        tempCtx.theme = renderContext.theme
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
            pressedElementID: pressedElementID,
            pointerPositionPt: pointerPt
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
        sharedPool: CompositorSharedResources? = nil
    ) throws {
        let comp: Compositor
        let dev: MTLDevice
        if let pool = sharedPool {
            comp = try Compositor(resources: pool, symbolRasterizer: MacSymbolRasterizer.rasterizer)
            dev = pool.device
        } else {
            guard let resolvedDev = device ?? MTLCreateSystemDefaultDevice() else {
                throw CompositorError.failedToCreateCommandQueue
            }
            comp = try Compositor(device: resolvedDev, symbolRasterizer: MacSymbolRasterizer.rasterizer, shaderOverride: shaderOverride)
            dev = resolvedDev
        }
        comp.atlas.installStyledSymbolRasterizerIfAbsent(MacSymbolRasterizer.styledRasterizer)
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

        MacFontResolver.installIfNeeded()
        refreshSystemAccessibilityPreferences(notifyController: false)

        compositor.onCommandBufferError = { [weak self] submissionID, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inFlightScenes.removeValue(forKey: submissionID)
                guard self.controller != nil else { return }
                guard self.compositor.lastMetrics.submissionID == submissionID else { return }
                if self.consecutiveCommandBufferErrors < 3 {
                    self.consecutiveCommandBufferErrors += 1
                    self.requestRender(immediateWake: true)
                } else {
                    // Retry budget exhausted for this unrendered submission: cancel any active drag/scroll/menu/IME
                    // and suspend raw interaction until a subsequent live GPU frame completes, so neither stranded
                    // gestures nor stale controller geometry from the failed frame can mutate state.
                    self.dismissContextMenu(animated: false)
                    self.cancelActivePointerAndScrollTracking(for: self.controller)
                    self.discardIMEIfNeeded(for: self.controller)
                    self.hoveredElementID = nil
                    self.lastScene = self.lastCompletedScene
                    self.interactionSuspendedByGPUFailure = true
                    self.sceneGeneration &+= 1
                    if let recovered = self.lastCompletedScene {
                        self.axBridge.syncNotifications(for: recovered)
                    } else {
                        self.axBridge.invalidateAll()
                    }
                }
            }
        }
        compositor.onLiveSubmissionCompleted = { [weak self] submissionID in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.consecutiveCommandBufferErrors = 0
                self.interactionSuspendedByGPUFailure = false
                if let completed = self.inFlightScenes.removeValue(forKey: submissionID) {
                    self.lastCompletedScene = completed
                }
                if !self.inFlightScenes.isEmpty {
                    self.inFlightScenes = self.inFlightScenes.filter { $0.key > submissionID }
                }
            }
        }
        compositor.onDrawablePresented = { [weak self] presentedTime, submissionID in
            self?.inputLatencyTracker.recordPresentation(submissionID: submissionID, presentedTimestamp: presentedTime)
        }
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

    private var backdropCopyEncodedInCurrentFrame = false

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
                      let blit = cmdBuf.makeBlitCommandEncoder() else { return }
                guard let dst = pub.ensureTexture(device: self.compositor.device, widthPx: copyW, heightPx: copyH, pixelFormat: sTex.pixelFormat) else {
                    blit.endEncoding()
                    pub.clear()
                    return
                }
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
                self.backdropCopyEncodedInCurrentFrame = true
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

    /// Optional standalone AppKit drag-and-drop delegate (takes priority over `controller` drag hooks when set).
    public weak var fileDropDelegate: ZeroKitFileDropDelegate? {
        didSet { refreshDraggedTypes() }
    }

    /// Additional pasteboard drag types registered on this canvas view (merged with `controller?.acceptedDragTypes`;
    /// defaults to `[.fileURL]` automatically when `fileDropDelegate != nil` and both arrays are empty).
    public var acceptedDropTypes: [NSPasteboard.PasteboardType] = [] {
        didSet { refreshDraggedTypes() }
    }

    // Outbound cross-app drag session state (`NSDraggingSource`)
    internal var activeOutboundDragMask: NSDragOperation = [.copy]
    internal var activeOutboundDragEnded: ((NSDragOperation, CGPoint) -> Void)?

    // Throttled off-screen virtualized list VoiceOver announcement state
    internal var lastVirtualizedAXRange: Range<Int>?
    internal var lastVirtualizedAXAnnouncementTime: CFTimeInterval = 0
    public internal(set) var lastVirtualizedAXAnnouncementText: String?

    /// Re-registers accepted drag-and-drop pasteboard types from `controller.acceptedDragTypes` and `acceptedDropTypes`.
    public func refreshDraggedTypes() {
        unregisterDraggedTypes()
        var merged: [NSPasteboard.PasteboardType] = controller?.acceptedDragTypes ?? []
        for t in acceptedDropTypes where !merged.contains(t) {
            merged.append(t)
        }
        if merged.isEmpty && fileDropDelegate != nil {
            merged = [.fileURL]
        }
        if !merged.isEmpty {
            registerForDraggedTypes(merged)
        }
    }

    /// Converts an AppKit window-space point (bottom-left origin, e.g. `event.locationInWindow` or `NSDraggingInfo.draggingLocation`)
    /// into ZeroKit's top-left canvas point space (`isFlipped == true`), avoiding `isFlipped == false` coordinate traps.
    public func windowPointToCanvasPt(_ windowPoint: NSPoint) -> CGPoint {
        convert(windowPoint, from: nil)
    }

    /// Converts a macOS screen-space point (`NSEvent.mouseLocation`) into ZeroKit's top-left canvas point space (`nil` if detached from a window).
    public func screenPointToCanvasPt(_ screenPoint: NSPoint) -> CGPoint? {
        guard let win = window else { return nil }
        return convert(win.convertPoint(fromScreen: screenPoint), from: nil)
    }

    public func cancelActiveInteractionsForModal() {
        dismissContextMenu(animated: false)
        cancelActivePointerAndScrollTracking()
        if hasMarkedText() {
            inputContext?.discardMarkedText()
        }
    }

    @discardableResult
    internal func dismissStaleContextMenuIfBlockedByModal() -> Bool {
        guard activeContextMenu != nil else { return false }
        let currentModalZ = controller?.modalMinZOrder ?? (controller?.isModalOverlayOpen == true ? 190 : 0)
        if currentModalZ > contextMenuOriginModalZOrder {
            dismissContextMenu(animated: false)
            return true
        }
        return false
    }

    internal func isActionAllowedByActiveModal(actionID: String) -> Bool {
        guard let minZ = activeModalMinZOrder else { return true }
        guard let region = lastScene?.hitRegions.first(where: { $0.actionID == actionID || $0.id == actionID }) else { return false }
        return region.zOrder >= minZ
    }

    private func cancelActivePointerAndScrollTracking(for targetController: ZeroKitPageController? = nil) {
        let ctrl = targetController ?? controller
        let hadPress = pointerTracker.isTrackingButton
        let wasDragging = pointerTracker.isPointerDragging
        let hadActiveScroll = scrollGestureDispatchedBegan || isStatelessScrollActive
        let hadMomentumScroll = isMomentumScrollActive
        let prevScrollLock = scrollAxisLock
        pointerTracker.reset()
        isDraggingScroller = false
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
        if isMagnificationActive {
            isMagnificationActive = false
            ignoreMagnificationUntilBegan = true
            ctrl?.handlePinch(magnificationDelta: 0, phase: .ended, timestamp: CACurrentMediaTime())
        } else {
            ignoreMagnificationUntilBegan = true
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
            targetController?.mutateActiveTextEditor { $0.setMarkedText("", selectedRangeRelative: 0..<0) }
            inputContext?.discardMarkedText()
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        // Never steal hits from visible native close/miniaturize/zoom traffic lights in full-bleed windows
        // (unless a modal overlay currently owns the window), even if mounted in a plain NSWindow.
        if activeModalMinZOrder == nil,
           let win = window,
           win.styleMask.contains(.fullSizeContentView) {
            for btnType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                if let btn = win.standardWindowButton(btnType),
                   !btn.isHidden,
                   btn.alphaValue > 0.05,
                   let sup = btn.superview {
                    let btnFrameLocal = convert(btn.frame, from: sup)
                    if btnFrameLocal.insetBy(dx: -2, dy: -2).contains(local) {
                        return nil
                    }
                }
            }
        }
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
        syncDisplayEDRHeadroom(requestRedraw: false)
        applyBehindWindowMode()
        requestRender()
    }

    private func refreshSystemAccessibilityPreferences(notifyController: Bool) {
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        reduceTransparency = reduceTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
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

    private func removeMaterialOverlayLayers() {
        materialLuminosityLayer?.removeFromSuperlayer()
        materialLuminosityLayer = nil
        materialTintLayer?.removeFromSuperlayer()
        materialTintLayer = nil
    }

    private func invalidateInputCharacterCoordinatesIfNeeded() {
        // Check cheap O(1) editor/delegate properties first to avoid triggering layout-producing
        // `activeTextInputContext` getters on scroll/move when no text input is active.
        guard controller?.readActiveTextEditor() != nil
            || controller?.textInputDelegate != nil
            || controller?.activeTextInputContext != nil else {
            return
        }
        inputContext?.invalidateCharacterCoordinates()
    }

    private func applyBehindWindowMode() {
        let wasOpaque = metalLayer.isOpaque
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
            removeMaterialOverlayLayers()
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            metalLayer.isOpaque = true
            let ownsWindowChrome = (window as? ZeroKitWindow)?.hasCustomWindowChrome == true
            if managesWindowAppearance && !ownsWindowChrome {
                window?.isOpaque = true
                if case .material(let mat) = behindWindowMode {
                    let c = mat.reduceTransparencyFill
                    window?.backgroundColor = NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1.0)
                } else {
                    window?.backgroundColor = NSColor(red: 0.048, green: 0.052, blue: 0.064, alpha: 1.0)
                }
            }

        case .transparentOverlay:
            if let bd = caBackdropLayer {
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: bd, enabled: false, delegate: nil)
                bd.removeFromSuperlayer()
                caBackdropLayer = nil
            }
            removeMaterialOverlayLayers()
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            metalLayer.isOpaque = false
            if managesWindowAppearance {
                window?.isOpaque = false
                window?.backgroundColor = .clear
            }

        case .systemDesktopGlass:
            if let bd = caBackdropLayer {
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: bd, enabled: false, delegate: nil)
                bd.removeFromSuperlayer()
                caBackdropLayer = nil
            }
            removeMaterialOverlayLayers()
            mountSystemDesktopGlassIfNeeded()
            metalLayer.isOpaque = false
            if managesWindowAppearance {
                window?.isOpaque = false
                window?.backgroundColor = .clear
            }

        case .caBackdropLayer(let blurRadius, let saturation):
            removeMaterialOverlayLayers()
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            if let existing = caBackdropLayer {
                ZeroKitCABackdropFactory.updateFilters(on: existing, blurRadius: blurRadius, saturation: saturation)
                existing.frame = bounds
                existing.isHidden = false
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
            if managesWindowAppearance {
                window?.isOpaque = false
                window?.backgroundColor = .clear
            }

        case .material(let mat):
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            let windowActive = window?.isKeyWindow ?? true
            if let existing = caBackdropLayer {
                ZeroKitCABackdropFactory.updateFilters(
                    on: existing,
                    blurRadius: CGFloat(mat.blurRadiusPt),
                    saturation: CGFloat(mat.saturation),
                    brightness: CGFloat(mat.brightness)
                )
                existing.frame = bounds
                existing.isHidden = !windowActive
            } else if let created = ZeroKitCABackdropFactory.makeBackdropLayer(
                blurRadius: CGFloat(mat.blurRadiusPt),
                saturation: CGFloat(mat.saturation),
                brightness: CGFloat(mat.brightness)
            ) {
                created.frame = bounds
                created.zPosition = 0
                created.isHidden = !windowActive
                rootLayer.insertSublayer(created, below: metalLayer)
                caBackdropLayer = created
            } else {
                mountSystemDesktopGlassIfNeeded()
            }

            let lumLayer: CALayer
            if let existingLum = materialLuminosityLayer {
                lumLayer = existingLum
            } else {
                let created = CALayer()
                created.actions = Self.disabledLayerActions
                created.zPosition = 0.2
                rootLayer.insertSublayer(created, below: metalLayer)
                materialLuminosityLayer = created
                lumLayer = created
            }
            lumLayer.frame = bounds
            let lumCol = mat.luminosityFill
            lumLayer.backgroundColor = NSColor(srgbRed: CGFloat(lumCol.x), green: CGFloat(lumCol.y), blue: CGFloat(lumCol.z), alpha: CGFloat(lumCol.w)).cgColor
            lumLayer.compositingFilter = mat.luminosityBlend.caCompositingFilterName
            lumLayer.isHidden = !windowActive || lumCol.w <= 0.001

            let tintLayer: CALayer
            if let existingTint = materialTintLayer {
                tintLayer = existingTint
            } else {
                let created = CALayer()
                created.actions = Self.disabledLayerActions
                created.zPosition = 0.4
                rootLayer.insertSublayer(created, below: metalLayer)
                materialTintLayer = created
                tintLayer = created
            }
            tintLayer.frame = bounds
            if windowActive {
                let tc = mat.tintFill
                tintLayer.backgroundColor = NSColor(srgbRed: CGFloat(tc.x), green: CGFloat(tc.y), blue: CGFloat(tc.z), alpha: CGFloat(tc.w)).cgColor
                tintLayer.compositingFilter = mat.tintBlend.caCompositingFilterName
                tintLayer.isHidden = tc.w <= 0.001
            } else {
                let ic = mat.inactiveFill
                tintLayer.backgroundColor = NSColor(srgbRed: CGFloat(ic.x), green: CGFloat(ic.y), blue: CGFloat(ic.z), alpha: CGFloat(ic.w)).cgColor
                tintLayer.compositingFilter = nil
                tintLayer.isHidden = false
            }

            metalLayer.isOpaque = false
            if managesWindowAppearance {
                window?.isOpaque = false
                window?.backgroundColor = .clear
            }
        }

        CATransaction.commit()
        syncBehindWindowLumaTracking()
        if managesWindowAppearance && wasOpaque != metalLayer.isOpaque {
            window?.invalidateShadow()
        }
    }

    private func applyBehindWindowLumaSubrect() {
        guard tracksBehindWindowLuma else { return }
        if let bd = caBackdropLayer {
            _ = ZeroKitCABackdropFactory.setLumaSubrect(behindWindowLumaSubrectPt, on: bd)
        } else if let probe = lumaProbeLayer {
            _ = ZeroKitCABackdropFactory.setLumaSubrect(behindWindowLumaSubrectPt, on: probe)
        }
    }

    private func syncBehindWindowLumaTracking() {
        let effectiveMode: ZeroKitBehindWindowMode = (behindWindowMode == .transparentOverlay)
            ? .transparentOverlay
            : (reduceTransparency ? .opaque : behindWindowMode)
        // App Store safety: `.systemDesktopGlass` is the documented public-API-only desktop glass mode;
        // never silently instantiate a private `CABackdropLayer` luma probe under `.systemDesktopGlass`.
        let allowsPrivateLumaProbe = (effectiveMode != .systemDesktopGlass)
        let shouldTrack = tracksBehindWindowLuma && effectiveMode.isTranslucent && allowsPrivateLumaProbe

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if !shouldTrack {
            behindWindowLumaObserver.isEnabled = false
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
            behindWindowLumaObserver.isEnabled = true
            behindWindowLumaObserver.activeLayer = bd
            _ = ZeroKitCABackdropFactory.configureLumaTracking(on: bd, enabled: true, delegate: behindWindowLumaObserver)
            _ = ZeroKitCABackdropFactory.setLumaSubrect(behindWindowLumaSubrectPt, on: bd)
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
                behindWindowLumaObserver.isEnabled = true
                behindWindowLumaObserver.activeLayer = probe
                _ = ZeroKitCABackdropFactory.configureLumaTracking(on: probe, enabled: true, delegate: behindWindowLumaObserver)
                _ = ZeroKitCABackdropFactory.setLumaSubrect(behindWindowLumaSubrectPt, on: probe)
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
        NotificationCenter.default.addObserver(self, selector: #selector(handleScreenParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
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
        syncDisplayEDRHeadroom(requestRedraw: false)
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
        guard changed, window != nil else { return }
        if effectiveLiveResize {
            // During active live resize (manual drag or programmatic sweep), AppKit calls `setFrameSize`
            // BEFORE `NSThemeFrame` repositions `NSTitlebarContainerView` (so traffic lights are still at
            // the previous window height). Because `ZeroKitCanvasView` overrides `makeBackingLayer()`,
            // AppKit invokes `layout()` (not `updateLayer()`) synchronously on every resize step right
            // after `NSThemeFrame` finishes positioning the titlebar — so deferring `presentAtomically`
            // to `layout()` keeps Metal and native stoplights locked together with 0.0 px jump and zero pause.
            hasPendingLiveResizePresent = true
            needsLayout = true
        } else {
            hasPendingLiveResizePresent = false
            presentAtomically(reason: .liveResize)
        }
    }

    public override func layout() {
        super.layout()
        if window != nil && (effectiveLiveResize || hasPendingLiveResizePresent) {
            if presentAtomically(reason: .liveResize) {
                hasPendingLiveResizePresent = false
            }
        }
    }

    public override func updateLayer() {
        if window != nil && hasPendingLiveResizePresent {
            if presentAtomically(reason: .liveResize) {
                hasPendingLiveResizePresent = false
            }
        }
    }

    public override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        lastSyncResizeSizePx = (0, 0)
        metalLayer.maximumDrawableCount = max(clampedPreferredDrawableCount, 3)
        metalLayer.presentsWithTransaction = true
    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        if !isProgrammaticLiveResize {
            metalLayer.presentsWithTransaction = false
            metalLayer.maximumDrawableCount = clampedPreferredDrawableCount
            let scale = currentBackingScale()
            let pxW = max(4, Int((bounds.width * CGFloat(scale)).rounded()))
            let pxH = max(4, Int((bounds.height * CGFloat(scale)).rounded()))
            compositor.trimOversizedTargets(currentPxW: pxW, currentPxH: pxH)
        }
        invalidateInputCharacterCoordinatesIfNeeded()
        requestRender(immediateWake: true)
    }

    @objc private func handleBackingChange() {
        presentAtomically(reason: .backingChange)
        invalidateInputCharacterCoordinatesIfNeeded()
    }

    @objc private func handleScreenChange() {
        // Rebind CADisplayLink to the new display's refresh rate (e.g. 60Hz <-> 120Hz ProMotion)
        // and adapt EDR pixel format when moving between XDR and SDR displays.
        syncDisplayEDRHeadroom(requestRedraw: false)
        let wasPaused = displayLink?.isPaused ?? true
        stopDisplayLink()
        setupDisplayLinkIfNeeded()
        displayLink?.isPaused = wasPaused
        if !presentAtomically(reason: .backingChange) {
            requestRender(immediateWake: true)
        }
        invalidateInputCharacterCoordinatesIfNeeded()
    }

    @objc private func handleScreenParametersChanged() {
        syncDisplayEDRHeadroom(requestRedraw: true)
    }

    @objc private func handleWindowMove() {
        invalidateInputCharacterCoordinatesIfNeeded()
    }

    @objc private func handleKeyWindowChange() {
        if window?.isKeyWindow == false {
            dismissContextMenu(animated: false)
            cancelActivePointerAndScrollTracking()
        } else {
            glassTintAmount = Self.readSystemGlassTintAmount()
        }
        if case .material = behindWindowMode {
            applyBehindWindowMode()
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
        if let lum = materialLuminosityLayer, lum.frame != targetBounds {
            lum.frame = targetBounds
        }
        if let tint = materialTintLayer, tint.frame != targetBounds {
            tint.frame = targetBounds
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
            metalLayer.maximumDrawableCount = max(clampedPreferredDrawableCount, 3)
        }
        metalLayer.presentsWithTransaction = true
        let submitted = renderSingleFrame(dt: stepDt, scale: geom.scale, presentsWithTransaction: true)
        if submitted {
            lastSyncResizeSizePx = (geom.pxW, geom.pxH)
            lastSyncResizeTime = CACurrentMediaTime()
            if reason == .liveResize {
                hasPendingLiveResizePresent = false
                synchronousResizeFrames += 1
                invalidateInputCharacterCoordinatesIfNeeded()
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
                self.metalLayer.maximumDrawableCount = self.clampedPreferredDrawableCount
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
    internal func syncCaretBlinkTimer() {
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
                if case .material = behindWindowMode {
            applyBehindWindowMode()
        }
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
            if enablesDrawableDrainSkip && metalLayer.maximumDrawableCount <= 2 {
                let vsyncMs = (link.targetTimestamp > link.timestamp)
                    ? (link.targetTimestamp - link.timestamp) * 1000.0
                    : 8.333
                ZeroKitSignposts.emitDropped(
                    reason: "drain_skip",
                    missedFrames: 1,
                    vsyncMs: vsyncMs
                )
                return
            }
        }

        if onBeforeFrameRender?(now) == true {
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

        guard controller != nil else {
            isDirty = false
            pauseDisplayLinkForIdle()
            return
        }
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        isDirty = false
        if !renderSingleFrame(dt: physDt, scale: geom.scale, presentsWithTransaction: false) {
            if controller != nil {
                isDirty = true
            }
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
        let buildSignpost = ZeroKitSignposts.beginFrameBuild()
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
            pressedElementID: pressedElementID,
            pointerPositionPt: pointerPt,
            edrHeadroom: resolvedDisplayEDRHeadroom()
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
            renderContext.externalGlassBackdropScale = src.scale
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
            menu.draw(
                into: renderContext,
                viewportPt: bounds.size,
                transparentOverlayBackdrop: behindWindowMode == .transparentOverlay
            )
        }
        var scene = renderContext.finishScene()
        renderContext.releaseFrameResources()
        ZeroKitSignposts.endFrameBuild(
            buildSignpost,
            uiInstances: scene.totalUIInstances,
            cards: scene.totalCards,
            glyphQuads: scene.totalGlyphQuads
        )
        lastSceneBuildMs = (CACurrentMediaTime() - tBuild0) * 1000.0
        syncBehindWindowBackdropCard(for: ctrl)
        let deferHide = syncLiveOverlayHostsIfNeeded(for: ctrl, scene: scene, synchronousTransaction: effectiveSyncPresent)

        overlayHideGen &+= 1
        let hideGen = overlayHideGen
        let tDrawable0 = CACurrentMediaTime()
        let acquireSignpost = ZeroKitSignposts.beginDrawableAcquire()
        guard let drawable = metalLayer.nextDrawable() else {
            ZeroKitSignposts.endDrawableAcquire(acquireSignpost, acquired: false)
            ZeroKitSignposts.emitDropped(reason: "drawable_unavailable")
            scene.releaseGeometryStorage()
            isDirty = true
            return false
        }
        ZeroKitSignposts.endDrawableAcquire(acquireSignpost, acquired: true)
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
        let priorBackdropTex = sharedBackdropPublisher?.texture
        let prevBackdropCopyEncoded = backdropCopyEncodedInCurrentFrame
        backdropCopyEncodedInCurrentFrame = false
        let m = compositor.encode(
            scene: scene,
            drawable: drawable,
            presentsWithTransaction: effectiveSyncPresent,
            drawableWaitMs: drawableWaitMs,
            expectedVsyncMs: vsyncMs,
            isIdleFinalFrame: isFinalIdleFrame
        )
        let didEncodeBackdropCopy = backdropCopyEncodedInCurrentFrame
        backdropCopyEncodedInCurrentFrame = prevBackdropCopyEncoded
        // Release transient GPU arrays on `scene` immediately after encode copies them to Metal ring
        // buffers so `renderContext`'s backing arrays remain uniquely referenced (zero 120 Hz COW churn!).
        scene.releaseGeometryStorage()
        guard m.wasSubmitted else {
            if sharedBackdropPublisher?.texture !== priorBackdropTex {
                sharedBackdropPublisher?.clear()
            }
            isDirty = true
            return false
        }
        // Only publish `lastScene` and advance hit-testing / Accessibility AFTER GPU submission succeeds,
        // preventing ghost-click desync between what is rendered on screen and what handles pointer/AX events.
        // (`consecutiveCommandBufferErrors` and `lastCompletedScene` are committed strictly on GPU completion.)
        let recordedScene = recordSceneSensitivity(scene)
        inFlightScenes[m.submissionID] = recordedScene
        inputLatencyTracker.bindPendingInput(toSubmissionID: m.submissionID)
        if inFlightScenes.count > 6 {
            let minKeep = m.submissionID > 4 ? m.submissionID - 4 : 0
            inFlightScenes = inFlightScenes.filter { $0.key >= minKeep }
        }
        lastScene = recordedScene
        sceneGeneration &+= 1
        syncCaretBlinkTimer()
        if didEncodeBackdropCopy, let pub = sharedBackdropPublisher, window != nil {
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
        onDidCommitFrame?(totalAppWorkMs, m)
        let targetTs = displayLink?.targetTimestamp ?? (CACurrentMediaTime() + (vsyncMs / 1000.0))
        onFrameCommitted?(self, targetTs, isFinalIdleFrame)
        // Drawable-queue drain recovery: if nextDrawable() stalled > 0.5*vsync while frame work
        // was fast (< 0.7*vsync), skip 1 display-link tick to drain the 2-drawable queue immediately.
        let latestGpuMs = m.gpuTimingValid ? m.gpuExecMs : m.lastCompletedGpuMs
        let frameWorkMs = m.cpuEncodeMs + latestGpuMs
        if enablesDrawableDrainSkip && metalLayer.maximumDrawableCount <= 2
            && !presentsWithTransaction && !isFinalIdleFrame
            && drawableWaitMs > (0.5 * vsyncMs) && frameWorkMs < (0.7 * vsyncMs) {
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

    /// Optional Dynamic Type text scale override (primarily for deterministic testing & `ControlContracts`).
    public var textScaleOverride: Float? = nil

    /// Headless deterministic snapshot of the current controller at the current viewport & scale.
    public func captureHeadlessSnapshot(scaleOverride: Float? = nil, timeOverride: Float? = nil) throws -> (image: CGImage, scene: RenderScene, metrics: PerfMetrics) {
        guard !isRenderingFrame, !compositor.isEncodingFrameGraph else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        isRenderingFrame = true
        defer { isRenderingFrame = false }
        let scale = scaleOverride ?? currentBackingScale()
        let size = bounds.width > 10 ? bounds.size : CGSize(width: 1280, height: 820)
        guard scale.isFinite, scale >= 0.5, scale <= 4.0,
              size.width.isFinite, size.height.isFinite,
              size.width >= 1, size.height >= 1,
              size.width <= 8192, size.height <= 8192,
              size.width * CGFloat(scale) <= 16384,
              size.height * CGFloat(scale) <= 16384 else {
            throw CompositorError.failedToCreateOffscreenTarget
        }
        let now = CACurrentMediaTime()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame(now: now)
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let topSafe = max(safeAreaInsets.top, controller?.minimumTopSafeAreaPt ?? 0)
        let systemTextScale = Float(max(0.85, min(1.85, NSFont.preferredFont(forTextStyle: .body).pointSize / 13.0)))
        let textScale = textScaleOverride.map { max(0.5, min(2.5, $0)) } ?? systemTextScale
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
            pressedElementID: pressedElementID,
            pointerPositionPt: pointerPt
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
            renderContext.externalGlassBackdropScale = src.scale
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
            menu.draw(
                into: renderContext,
                viewportPt: size,
                transparentOverlayBackdrop: behindWindowMode == .transparentOverlay
            )
        }
        let scene = recordSceneSensitivity(renderContext.finishScene())
        renderContext.releaseFrameResources()
        lastScene = scene
        sceneGeneration &+= 1
        syncCaretBlinkTimer()
        let prevBackdropCopyEncoded = backdropCopyEncodedInCurrentFrame
        backdropCopyEncodedInCurrentFrame = false
        let (img, metrics): (CGImage, PerfMetrics)
        let didEncodeBackdropCopy: Bool
        do {
            (img, metrics) = try compositor.encodeOffscreen(scene: scene)
            didEncodeBackdropCopy = backdropCopyEncodedInCurrentFrame
            backdropCopyEncodedInCurrentFrame = prevBackdropCopyEncoded
        } catch {
            backdropCopyEncodedInCurrentFrame = prevBackdropCopyEncoded
            sharedBackdropPublisher?.clear()
            throw error
        }
        if didEncodeBackdropCopy, let pub = sharedBackdropPublisher {
            pub.publish(widthPx: img.width, heightPx: img.height, scale: scale, publisherFrameInWindowPt: convert(bounds, to: nil))
        }
        return (img, scene, metrics)
    }

    /// Headless full-scene GPU-only offscreen render returning an `MTLTexture` without CPU readback.
    /// Builds a temporary `RenderScene` without mutating `lastScene`, `hitRegions`, or `sharedBackdropPublisher`.
    /// When `waitUntilCompleted` is `false` (default), returns a `.private` texture scheduled on `compositor.commandQueue`
    /// without blocking the CPU — ideal for transition snapshots consumed on the same command queue.
    public func captureHeadlessTexture(
        scaleOverride: Float? = nil,
        timeOverride: Float? = nil,
        pixelFormat: MTLPixelFormat? = nil,
        waitUntilCompleted: Bool = false
    ) -> MTLTexture? {
        guard let ctrl = controller, !isRenderingFrame, !compositor.isEncodingFrameGraph else { return nil }
        isRenderingFrame = true
        defer { isRenderingFrame = false }
        let rawScale = scaleOverride ?? currentBackingScale()
        guard rawScale.isFinite, rawScale > 0 else { return nil }
        let scale = max(1.0, min(8.0, rawScale))
        let size = bounds.width > 10 ? bounds.size : CGSize(width: 1280, height: 820)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let rawPxW = (Float(size.width) * scale).rounded()
        let rawPxH = (Float(size.height) * scale).rounded()
        guard rawPxW.isFinite, rawPxH.isFinite, rawPxW >= 1, rawPxH >= 1, rawPxW <= 16384, rawPxH <= 16384 else { return nil }
        let pxW = max(4, Int(rawPxW))
        let pxH = max(4, Int(rawPxH))
        let fmt = pixelFormat ?? (enableEDR ? .rgba16Float : .bgra8Unorm)
        guard fmt == .bgra8Unorm || fmt == .rgba16Float else { return nil }
        let shouldRestoreIdle = isIdleSuspended
            || window == nil
            || isHiddenOrHasHiddenAncestor
            || (window?.isMiniaturized == true)
            || (window?.occlusionState.contains(.visible) == false)
        let now = CACurrentMediaTime()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame(now: now)
        let isRTL = userInterfaceLayoutDirection == .rightToLeft
        let topSafe = max(safeAreaInsets.top, ctrl.minimumTopSafeAreaPt)
        let systemTextScale = Float(max(0.85, min(1.85, NSFont.preferredFont(forTextStyle: .body).pointSize / 13.0)))
        let textScale = textScaleOverride.map { max(0.5, min(2.5, $0)) } ?? systemTextScale
        let sysAccent: SIMD4<Float>? = followSystemAccent ? readSystemAccentColor() : nil
        let tempCtx = RenderContext(atlas: compositor.atlas)
        tempCtx.theme = renderContext.theme
        tempCtx.followSystemAccent = followSystemAccent
        tempCtx.beginFrame(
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
            pressedElementID: pressedElementID,
            pointerPositionPt: pointerPt,
            edrHeadroom: resolvedDisplayEDRHeadroom()
        )
        tempCtx.activeModalMinZOrder = activeModalMinZOrder
        if let src = sharedBackdropSource,
           src !== sharedBackdropPublisher,
           let tex = src.texture,
           src.deviceRegistryID == compositor.device.registryID,
           src.validSizePx.x > 1, src.validSizePx.y > 1 {
            tempCtx.externalGlassBackdropTexture = tex
            tempCtx.externalGlassBackdropSizePx = src.validSizePx
            tempCtx.externalGlassBackdropOffsetPx = src.consumerOffsetPx(consumerFrameInWindowPt: convert(bounds, to: nil))
            tempCtx.externalGlassBackdropScale = src.scale
        }
        ctrl.buildScene(
            ctx: tempCtx,
            viewportPt: size,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hoveredElementID,
            focusedID: visibleFocusedElementID,
            pointerPt: pointerPt
        )
        if !tempCtx.didConfigureScrollEdgeEffect, let scrollY = ctrl.topScrollEdgeScrollOffsetY {
            tempCtx.configureTopScrollEdgeEffect(
                scrollOffsetY: scrollY,
                barHeightPt: ctrl.topScrollEdgeBarHeightPt
            )
        }
        drawPureMetalOverlayScroller(into: tempCtx, isLightMode: isLightMode, isRTL: isRTL)
        if let menu = activeContextMenu {
            menu.draw(
                into: tempCtx,
                viewportPt: size,
                transparentOverlayBackdrop: behindWindowMode == .transparentOverlay
            )
        }
        let scene = tempCtx.finishScene()
        tempCtx.releaseFrameResources()
        let result = compositor.encodeOffscreenTexture(
            scene: scene,
            widthPx: pxW,
            heightPx: pxH,
            pixelFormat: fmt,
            waitUntilCompleted: waitUntilCompleted,
            isolateFromLiveCanvas: true
        )?.texture
        if shouldRestoreIdle {
            compositor.enterIdleMemoryReclaim()
        }
        return result
    }

    /// Testable helper to inject a synthesized scene for Accessibility / hit-test verification.
    public func installSceneForTesting(_ scene: RenderScene) {
        lastScene = recordSceneSensitivity(scene)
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

    internal func computeOverlayScrollerGeometry(isRTL: Bool) -> (track: CGRect, bgTrack: CGRect, knob: CGRect, hit: CGRect, maxOff: Float)? {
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
        let trackW: CGFloat = 14.0
        let hitW: CGFloat = 17.0

        let systemTrailing = isRTL ? safeAreaInsets.left : safeAreaInsets.right
        let safeTrailing = systemTrailing.isFinite ? max(0, systemTrailing) : 0
        let stateTrailing = state.trailingInsetPt.isFinite ? max(0, state.trailingInsetPt) : 0
        let trailingInset = min(max(0, bounds.width - hitW), max(safeTrailing, stateTrailing))

        let knobX: CGFloat = isRTL
            ? min(max(0, bounds.width - knobW), trailingInset + edgeMargin)
            : max(0, bounds.width - trailingInset - edgeMargin - knobW)
        let bgTrackX: CGFloat = isRTL
            ? min(max(0, bounds.width - trackW), trailingInset + 1.0)
            : max(0, bounds.width - trailingInset - trackW - 1.0)
        let hitX: CGFloat = isRTL
            ? min(max(0, bounds.width - hitW), trailingInset)
            : max(0, bounds.width - trailingInset - hitW)

        let trackRect = CGRect(x: knobX, y: trackY, width: knobW, height: trackH)
        let bgTrackRect = CGRect(x: bgTrackX, y: trackY - 2, width: trackW, height: trackH + 4)

        let maxOff = max(1.0, state.contentExtent - state.viewportExtent)
        let proportion = CGFloat(max(0.05, min(1.0, state.viewportExtent / state.contentExtent)))
        let fraction = CGFloat(max(0, min(1, state.offset / maxOff)))
        let knobH = max(32, min(trackH, trackH * proportion))
        let travel = max(0, trackH - knobH)
        let knobRect = CGRect(x: knobX, y: trackY + travel * fraction, width: knobW, height: knobH)

        let hitRect = CGRect(x: hitX, y: trackY - 2, width: hitW, height: trackH + 4)

        lastScrollerTrackRectPt = trackRect
        lastScrollerKnobRectPt = knobRect
        lastScrollerHitRectPt = hitRect
        return (trackRect, bgTrackRect, knobRect, hitRect, maxOff)
    }

    internal func drawPureMetalOverlayScroller(into ctx: RenderContext, isLightMode: Bool, isRTL: Bool) {
        guard let geom = computeOverlayScrollerGeometry(isRTL: isRTL) else { return }
        let style = NSScroller.preferredScrollerStyle
        let effectiveAlpha = (style == .legacy) ? 1.0 : scrollerAlpha
        guard effectiveAlpha > 0.005 else { return }

        let hoverT = scrollerHoverProgress
        ctx.withLayer(.overlay) {
            if hoverT > 0.01 || style == .legacy {
                let trackStrength = (style == .legacy) ? Float(1.0) : hoverT
                let trackFill = isLightMode
                    ? SIMD4<Float>(0.0, 0.0, 0.0, 0.055 * trackStrength * effectiveAlpha)
                    : SIMD4<Float>(1.0, 1.0, 1.0, 0.065 * trackStrength * effectiveAlpha)
                let trackBorder = isLightMode
                    ? SIMD4<Float>(0.0, 0.0, 0.0, 0.06 * trackStrength * effectiveAlpha)
                    : SIMD4<Float>(1.0, 1.0, 1.0, 0.07 * trackStrength * effectiveAlpha)
                ctx.addRect(geom.bgTrack, radiusPt: Float(geom.bgTrack.width * 0.5), fill: trackFill, border: trackBorder, borderWidthPt: 0.5, layer: .overlay)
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

    internal func updateOverlayScrollerHover(at pt: CGPoint) -> Bool {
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

    internal func syncOverlayScroller(flash: Bool) {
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

    internal func handleOverlayScrollerMouseDown(at pt: CGPoint) -> Bool {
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

    private var isTransparentOverlayCanvas: Bool {
        if behindWindowMode == .transparentOverlay { return true }
        if let scene = lastScene, scene.clearColor.w < 0.5 { return true }
        return false
    }

    @discardableResult
    public func openPureMetalContextMenu(menu nsMenu: NSMenu, at pt: CGPoint, openedViaControlClick: Bool = false) -> Bool {
        guard !isTransparentOverlayCanvas, isKeyboardFocusable else { return false }
        guard let overlay = ZeroKitContextMenuOverlay(menu: nsMenu, anchorPt: pt, openedViaControlClick: openedViaControlClick) else {
            return false
        }
        if isKeyboardFocusable && !refusesFirstResponderOnMouseDown {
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

    /// Computes the vertical origin (`yPt`, top-left coordinates) for an anchored glass menu, automatically
    /// flipping above `anchorRectPt` when opening below would overflow `viewportHeightPt - marginPt` and clamping
    /// cleanly inside `[marginPt, max(marginPt, viewportHeightPt - menuHeightPt - marginPt)]`.
    public static func computeAnchoredMenuY(
        anchorRectPt: CGRect,
        menuHeightPt: CGFloat,
        viewportHeightPt: CGFloat,
        openAbove: Bool = false,
        marginPt: CGFloat = 12
    ) -> CGFloat {
        let maxY = max(marginPt, viewportHeightPt - menuHeightPt - marginPt)
        let belowY = anchorRectPt.maxY + 4
        let aboveY = anchorRectPt.minY - menuHeightPt - 6
        if openAbove {
            return max(marginPt, min(maxY, aboveY))
        }
        if belowY + menuHeightPt + marginPt > viewportHeightPt {
            if aboveY >= marginPt {
                return min(maxY, aboveY)
            }
            return max(marginPt, min(maxY, belowY))
        }
        return max(marginPt, min(maxY, belowY))
    }

    /// Returns `true` when `menu` should fall back to native AppKit `NSMenu` (window-escaping) because
    /// submenu nesting exceeds 2 levels, the menu exceeds the current viewport height, the canvas is non-focusable
    /// (`isKeyboardFocusable == false`, so native `NSMenu` owns keyboard navigation), or the canvas is a
    /// transparent overlay (`behindWindowMode == .transparentOverlay` or transparent `clearColor`) where
    /// `sceneTex` contains no sibling-view backdrop pixels for pure-Metal Liquid Glass frosting.
    public func shouldUseNativeMenuFallback(for menu: NSMenu) -> Bool {
        let fit = ZeroKitContextMenuOverlay.measureMenuFit(menu: menu, viewportPt: bounds.size)
        guard fit.hasRows else { return false }
        if isTransparentOverlayCanvas || !isKeyboardFocusable { return true }
        var visited = Set<ObjectIdentifier>()
        let tooDeep = Self.menuDepth(menu, visited: &visited) > 2
        return tooDeep || !fit.fitsAllCommands
    }

    private func prepareForNativeMenuPresentation() {
        dismissContextMenu(animated: false)
        if hoveredElementID != nil {
            hoveredElementID = nil
            controller?.handleHover(id: nil, pointerPt: nil)
        }
        cancelActivePointerAndScrollTracking()
        NSCursor.arrow.set()
        updateLayer()
    }

    /// Unified context-menu presentation helper across right-click, Control-click, and AX invocation:
    /// renders in pure Metal when preferred and within viewport/depth limits, or falls back cleanly to
    /// window-escaping native AppKit `NSMenu` otherwise.
    @discardableResult
    internal func presentContextMenuOrNative(
        _ menu: NSMenu,
        at pt: CGPoint,
        event: NSEvent? = nil,
        openedViaControlClick: Bool = false
    ) -> Bool {
        let fit = ZeroKitContextMenuOverlay.measureMenuFit(menu: menu, viewportPt: bounds.size)
        guard fit.hasRows else { return false }
        let useMetal = (controller?.prefersPureMetalContextMenu != false) && !shouldUseNativeMenuFallback(for: menu)
        if useMetal, openPureMetalContextMenu(menu: menu, at: pt, openedViaControlClick: openedViaControlClick) {
            return true
        }
        prepareForNativeMenuPresentation()
        if let event {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            _ = menu.popUp(positioning: nil, at: NSPoint(x: pt.x, y: pt.y), in: self)
        }
        requestRender()
        return true
    }

    /// Opens an RTL-aware, auto-flipping and viewport-clamped pure-Metal Liquid Glass menu anchored to `anchorRectPt`.
    /// Automatically flips above the anchor (or clamps within `[12, bounds.height - rootHeightPt - 12]`) when
    /// opening below would clip off the bottom edge, and falls back to native AppKit `NSMenu.popUp` (at the
    /// unclamped anchor edge so AppKit can position it across window bounds) when submenu nesting exceeds 2 levels
    /// OR when the menu exceeds the viewport height.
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

        if (controller?.prefersPureMetalContextMenu == false) || shouldUseNativeMenuFallback(for: menu) {
            guard window != nil else { return false }
            menu.update()
            let nativeAnchorY = openAbove ? (anchorRectPt.minY - menu.size.height) : anchorRectPt.maxY
            prepareForNativeMenuPresentation()
            _ = menu.popUp(positioning: nil, at: NSPoint(x: x, y: nativeAnchorY), in: self)
            requestRender()
            return true
        }
        let y = Self.computeAnchoredMenuY(
            anchorRectPt: anchorRectPt,
            menuHeightPt: fit.rootHeightPt,
            viewportHeightPt: bounds.height,
            openAbove: openAbove
        )
        return openPureMetalContextMenu(menu: menu, at: CGPoint(x: x, y: y))
    }

    internal func applyContextMenuResult(_ result: ZeroKitContextMenuOverlay.EventResult) {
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

    @discardableResult
    internal func recordSceneSensitivity(_ scene: RenderScene) -> RenderScene {
        let activeText = controller?.activeTextInputContext
        let delegate = controller?.textInputDelegate
        sensitivityRegistry.record(
            scene: scene,
            activeTextInputID: activeText?.id,
            activeTextInputIsSensitive: (activeText?.isSecure == true || activeText?.redactInInspector == true),
            delegateIsSecure: delegate?.isSecure == true,
            delegateRegionID: delegate?.activeTextRegionID,
            delegateIdentity: delegate.map { UInt(bitPattern: ObjectIdentifier($0)) },
            focusedElementID: focusedElementID
        )
        // Propagate resolved historical sensitivity IDs AND active sensitive editor/delegate geometry
        // onto the returned scene so standalone callers of `scene.dumpSceneJSON()` and
        // `ZeroKitAgentInspect.redactScreenshotIfNeeded(_, scene:)` fail closed even without hit regions.
        var enriched = scene
        if !sensitivityRegistry.knownSensitiveIDs.isEmpty {
            enriched.inspectorRedactedRegionIDs.formUnion(sensitivityRegistry.knownSensitiveIDs)
        }
        func validRedactionRect(_ r: CGRect?) -> CGRect? {
            guard let r, !r.isNull, !r.isEmpty,
                  r.minX.isFinite, r.minY.isFinite, r.width.isFinite, r.height.isFinite,
                  r.width > 0, r.height > 0 else { return nil }
            return r
        }
        func hasMatchingSceneGeometry(id: String) -> Bool {
            (enriched.hitRegions + enriched.suppressedHitRegions).contains { r in
                (r.id == id || r.actionID == id) && validRedactionRect(r.conservativeRedactionRectPt) != nil
            }
        }
        if let activeText {
            let editorSens = activeText.isSecure || activeText.redactInInspector || sensitivityRegistry.isIDSensitive(activeText.id, in: enriched)
            if editorSens {
                if let r = validRedactionRect(activeText.rectPt) {
                    enriched.inspectorRedactedRectsPt.append(r)
                } else if !hasMatchingSceneGeometry(id: activeText.id) {
                    enriched.hasUnresolvedSensitiveGeometry = true
                }
            }
        }
        if let delegate {
            let delSens = sensitivityRegistry.isDelegateSensitive(
                delegateIsSecure: delegate.isSecure,
                delegateRegionID: delegate.activeTextRegionID,
                delegateIdentity: UInt(bitPattern: ObjectIdentifier(delegate)),
                in: enriched
            )
            if delSens {
                if let r = validRedactionRect(delegate.textFieldRectPt) {
                    enriched.inspectorRedactedRectsPt.append(r)
                } else if let rid = delegate.activeTextRegionID, hasMatchingSceneGeometry(id: rid) {
                    // Covered by matching scene region geometry.
                } else {
                    enriched.hasUnresolvedSensitiveGeometry = true
                }
            }
        }
        return enriched
    }

    internal func probeGPURecoveryIfNeeded() {
        let now = CACurrentMediaTime()
        if now - lastGPURecoveryProbeTime >= 0.5 {
            lastGPURecoveryProbeTime = now
            requestRender(immediateWake: true)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        inputLatencyTracker.markInput(timestamp: event.timestamp)
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        if case .material = behindWindowMode {
            applyBehindWindowMode()
        }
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
            if isKeyboardFocusable && !refusesFirstResponderOnMouseDown {
                window?.makeFirstResponder(self)
            }
            if presentContextMenuOrNative(menu, at: pt, event: event, openedViaControlClick: true) {
                return
            }
        }
        if isKeyboardFocusable && !refusesFirstResponderOnMouseDown {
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
        let preHit = lastScene?.hitTest(pointPt: pt, minZOrder: activeModalMinZOrder)
        if let hit = preHit, focusedElementID != hit.id, hasMarkedText() {
            controller?.textInputDelegate?.unmarkText()
            inputContext?.discardMarkedText()
            controller?.mutateActiveTextEditor { $0.unmarkText() }
        }
        let outcome = pointerTracker.pointerDown(at: pt, clickCount: event.clickCount, modifiers: mods, on: self)
        switch outcome {
        case .claimedByController:
            recordInteractiveControlClick(at: pt, timestamp: event.timestamp, window: window)
            syncCaretBlinkTimer()
        case .trackingHit, .dispatchedImmediateAction:
            if let hit = preHit {
                if hit.role != .group {
                    recordInteractiveControlClick(at: pt, timestamp: event.timestamp, window: window)
                } else if event.clickCount == 1 {
                    clearInteractiveControlClick()
                }
            }
            syncCaretBlinkTimer()
        case .windowDragRegion:
            handleWindowDragClick(with: event, pointPt: pt)
        case .missed:
            break
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        guard !interactionSuspendedByGPUFailure else { return }
        if isKeyboardFocusable && !refusesFirstResponderOnMouseDown {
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
                if isKeyboardFocusable {
                    focusedElementID = h.id
                }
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

        if let finalMenu = controller?.contextMenu(at: pt, hit: hit, defaultMenu: defaultMenu),
           !finalMenu.items.isEmpty,
           presentContextMenuOrNative(finalMenu, at: pt, event: event) {
            return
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
        guard !interactionSuspendedByGPUFailure else { return }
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
        if pointerTracker.isTrackingButton || pointerTracker.isPointerDragging {
            pointerTracker.pointerMove(to: pt, on: self)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        guard !interactionSuspendedByGPUFailure else { return }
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
        _ = pointerTracker.pointerUp(at: pt, cancelled: false, on: self)
    }

    public override func scrollWheel(with event: NSEvent) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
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
        invalidateInputCharacterCoordinatesIfNeeded()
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
        guard !interactionSuspendedByGPUFailure else {
            recognizer.magnification = 0
            ignoreMagnificationUntilBegan = true
            probeGPURecoveryIfNeeded()
            return
        }
        let phase: NSEvent.Phase
        switch recognizer.state {
        case .began:
            ignoreMagnificationUntilBegan = false
            isMagnificationActive = true
            phase = .began
        case .changed:
            guard !ignoreMagnificationUntilBegan else {
                recognizer.magnification = 0
                return
            }
            isMagnificationActive = true
            phase = .changed
        case .ended, .cancelled:
            let wasActive = isMagnificationActive && !ignoreMagnificationUntilBegan
            isMagnificationActive = false
            ignoreMagnificationUntilBegan = false
            guard wasActive else {
                recognizer.magnification = 0
                return
            }
            phase = .ended
        default: return
        }
        let delta = Float(recognizer.magnification)
        recognizer.magnification = 0
        controller?.handlePinch(magnificationDelta: delta, phase: phase, timestamp: CACurrentMediaTime())
        requestRender()
    }

    private func cycleKeyboardFocus(backward: Bool) -> Bool {
        guard let scene = lastScene else { return false }
        guard let nextID = FocusCoordinator.nextTabFocus(
            in: scene,
            currentID: focusedElementID,
            backward: backward,
            minZOrder: activeModalMinZOrder,
            requireVisibleGeometry: true
        ) else {
            return false
        }
        setKeyboardFocus(to: nextID)
        _ = scrollElementToVisible(id: nextID)
        return true
    }

    /// Moves focus inside the focused control's roving `focusGroupID` for an arrow, Home/End or typed letter, activating
    /// tabs and radio buttons. The one path behind live `keyDown`, `ZeroKitAgentInspect` and `TestHarness`.
    package func roveFocus(with event: KeyEvent, in scene: RenderScene, now: Double) -> Bool {
        guard let focusedElementID, let next = FocusCoordinator.resolveKey(
            event,
            in: scene,
            focusedID: focusedElementID,
            typeahead: &focusTypeahead,
            now: now,
            isRTL: userInterfaceLayoutDirection == .rightToLeft,
            minZOrder: activeModalMinZOrder
        ) else { return false }
        setKeyboardFocus(to: next.region.id)
        _ = scrollElementToVisible(id: next.region.id)
        if next.activates {
            controller?.handleAction(id: next.region.actionID, pointPt: next.region.screenCenterPt, modifiers: [], clickCount: 1)
        }
        return true
    }

    /// Presses the keyboard-focused control for Space or Return. Shared by live `keyDown` and `TestHarness`, which call
    /// it only after `roveFocus` declines the key, so a Space that extends a typeahead query never activates.
    package func activateFocus(with event: KeyEvent, in scene: RenderScene) -> Bool {
        guard focusIsKeyboardDriven, event.keyCode == 36 || event.keyCode == 49, let focusedElementID,
              let region = scene.hitRegions.first(where: { r in
                  guard r.id == focusedElementID && r.isEnabled else { return false }
                  if let minZ = activeModalMinZOrder, r.zOrder < minZ { return false }
                  return true
              }) else { return false }
        performAccessibilityPress(regionID: region.id, actionID: region.actionID, centerPt: region.screenCenterPt)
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
        guard isKeyboardFocusable else {
            return super.performKeyEquivalent(with: event)
        }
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
        if interactionSuspendedByGPUFailure {
            probeGPURecoveryIfNeeded()
            return super.performKeyEquivalent(with: event)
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
            if isKeyboardFocusable {
                window?.makeFirstResponder(self)
            }
            if case .material = behindWindowMode {
            applyBehindWindowMode()
        }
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
        guard isKeyboardFocusable else {
            super.keyDown(with: event)
            return
        }
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        inputLatencyTracker.markInput(timestamp: event.timestamp)
        if !dismissStaleContextMenuIfBlockedByModal(), let menu = activeContextMenu {
            if !menu.isDismissing {
                applyContextMenuResult(menu.handleKeyDown(event))
            }
            return
        }
        if case .material = behindWindowMode {
            applyBehindWindowMode()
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
        // Roving focus-group arrow / Home / End / typeahead navigation (Base UI / WAI-ARIA composite widget contract)
        if activeText == nil, let scene = lastScene, roveFocus(with: keyEv, in: scene, now: event.timestamp) {
            requestRender(immediateWake: true)
            return
        }
        // Space or Return activates the keyboard-focused button/tab/toggle when not editing text
        if activeText == nil, let scene = lastScene, activateFocus(with: keyEv, in: scene) {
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

    internal func ensureActiveEditorCaretVisible() {
        guard let ctx = controller?.activeTextInputContext else { return }
        let padX: Float = 24
        let padY: Float = ctx.multiline ? 20 : 12
        let vpW = max(24, Float(ctx.rectPt.width - ctx.trailingInsetPt) - padX)
        let vpH = max(18, Float(ctx.rectPt.height) - padY)
        controller?.mutateActiveTextEditor { editor in
            let displayText = ctx.isSecure ? String(repeating: "•", count: editor.text.utf16.count) : editor.text
            let updatedLayout = TextEditorLayout.compute(
                text: displayText,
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

}

// MARK: - Unified Interaction Target Conformance

extension ZeroKitCanvasView: ZeroKitInteractionTarget {
    public var currentScene: RenderScene? { lastScene }
    public var viewportPt: CGSize { bounds.size }
    public var activeTextInputElementID: String? { controller?.activeTextInputContext?.id }
    public var isActiveTextInputSecure: Bool {
        let activeText = controller?.activeTextInputContext
        let delegate = controller?.textInputDelegate
        return sensitivityRegistry.isActiveInputSensitive(
            scene: lastScene,
            activeTextInputID: activeText?.id,
            activeTextInputIsSensitive: (activeText?.isSecure == true || activeText?.redactInInspector == true),
            delegateIsSecure: delegate?.isSecure == true,
            delegateRegionID: delegate?.activeTextRegionID,
            delegateIdentity: delegate.map { UInt(bitPattern: ObjectIdentifier($0)) },
            focusedElementID: focusedElementID
        )
    }

    public func setDriverPointer(_ pt: CGPoint?, hoveredID: String?) {
        pointerPt = pt
        hoveredElementID = hoveredID
    }

    public func clearKeyboardFocusRing() {
        focusIsKeyboardDriven = false
    }

    public func isWindowDragRegion(pointPt: CGPoint) -> Bool {
        controller?.isWindowDragRegion(pointPt: pointPt) ?? false
    }

    public func dispatchPointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        controller?.handlePointerDown(pointPt: pointPt, clickCount: clickCount, modifiers: modifiers) ?? false
    }

    public func dispatchPointerDrag(pointPt: CGPoint) {
        controller?.handlePointerDrag(pointPt: pointPt)
    }

    public func dispatchPointerUp(pointPt: CGPoint, cancelled: Bool) {
        if cancelled {
            controller?.cancelActiveGestures()
        } else {
            controller?.handlePointerUp(pointPt: pointPt)
        }
    }

    public func dispatchHover(id: String?, pointerPt: CGPoint?) {
        controller?.handleHover(id: id, pointerPt: pointerPt)
    }

    public func dispatchAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        controller?.handleAction(id: id, pointPt: pointPt, modifiers: modifiers, clickCount: clickCount)
    }

    public func requestDriverRender(immediateWake: Bool) {
        requestRender(immediateWake: immediateWake)
    }

    /// Executes a complete click (`pointerDown` + `pointerUp`) through the shared `pointerTracker`.
    @discardableResult
    public func dispatchUnifiedClick(
        at pointPt: CGPoint,
        clickCount: Int = 1,
        modifiers: KeyModifiers = []
    ) -> Bool {
        pointerTracker.click(at: pointPt, clickCount: clickCount, modifiers: modifiers, on: self)
    }

    /// Executes a smooth multi-step drag through the shared `pointerTracker`.
    @discardableResult
    public func dispatchUnifiedDrag(
        from startPt: CGPoint,
        to endPt: CGPoint,
        steps: Int = 12,
        modifiers: KeyModifiers = [],
        onStep: ((_ stepIndex: Int, _ totalSteps: Int, _ pointPt: CGPoint) -> Void)? = nil
    ) -> Bool {
        pointerTracker.drag(from: startPt, to: endPt, steps: steps, modifiers: modifiers, on: self, onStep: onStep)
    }

    /// Dispatches a synthetic pinch-to-zoom phase event for headless tests and `--agent-inspect`.
    public func dispatchPinch(
        magnificationDelta: Float,
        centerPt: CGPoint,
        phase: NSEvent.Phase,
        timestamp: CFTimeInterval = CACurrentMediaTime()
    ) {
        pointerPt = centerPt
        if let adapter = controller as? ZeroKitMacSceneControllerAdapter {
            adapter.setPointerLocationForPinch(centerPt)
        }
        controller?.handlePinch(magnificationDelta: magnificationDelta, phase: phase, timestamp: timestamp)
        requestRender(immediateWake: true)
    }
}
#endif
