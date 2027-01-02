#if os(iOS)
import CoreGraphics
import Foundation
import Metal
import ObjectiveC.runtime
import QuartzCore
import SwiftUI
import UIKit
import ZeroKitCore

/// Pool-lifetime iOS lifecycle observer attached via Objective-C associated object to `CompositorSharedResources`
/// so background GPU suspension & foreground resume survive even when all `ZeroKitIOSCanvasView` instances are temporarily deallocated.
private final class ZeroKitIOSPoolLifecycleObserver: NSObject {
    private static var assocKey: UInt8 = 0
    private weak var pool: CompositorSharedResources?

    private init(pool: CompositorSharedResources) {
        self.pool = pool
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(onDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(onDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func onDidEnterBackground() {
        pool?.suspendGPUWork()
    }

    @objc private func onWillEnterForeground() {
        pool?.resumeGPUWork()
    }

    @objc private func onDidBecomeActive() {
        pool?.resumeGPUWork()
    }

    static func attachIfNeeded(to pool: CompositorSharedResources) {
        if objc_getAssociatedObject(pool, &assocKey) != nil {
            return
        }
        let observer = ZeroKitIOSPoolLifecycleObserver(pool: pool)
        objc_setAssociatedObject(pool, &assocKey, observer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
}

/// Optional UIKit keyboard/IME text input delegate for pure-Metal iOS text fields backed by `ZeroKitCore.TextEditorState`.
@MainActor
public protocol ZeroKitIOSTextInputDelegate: AnyObject {
    var hasText: Bool { get }
    func insertText(_ text: String)
    func deleteBackward()
    var keyboardType: UIKeyboardType { get }
    var returnKeyType: UIReturnKeyType { get }
    /// When `true`, requests secure text entry (`UITextInputTraits.isSecureTextEntry`),
    /// masks `UITextInput.text(in:)` output, and blocks `copy(_:)` / `cut(_:)` edit menu actions.
    var isSecureTextEntry: Bool { get }
    func handleReturnKey()
}

public extension ZeroKitIOSTextInputDelegate {
    var keyboardType: UIKeyboardType { .default }
    var returnKeyType: UIReturnKeyType { .default }
    var isSecureTextEntry: Bool { false }
    func handleReturnKey() {}
}

/// Thin iOS controller protocol paired with `ZeroKitIOSCanvasView` (a single Metal-backed `UIView` with zero UIKit widgets).
@MainActor
public protocol ZeroKitIOSPageController: AnyObject {
    func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool
    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        safeArea: UIEdgeInsets,
        scale: Float,
        isLightMode: Bool,
        activeTouchPt: CGPoint?,
        pressedID: String?
    )
    func handleTap(id: String, pointPt: CGPoint)
    func handleTouchBegan(pointPt: CGPoint, time: CFTimeInterval) -> Bool
    func handleTouchMoved(pointPt: CGPoint, time: CFTimeInterval)
    func handleTouchEnded(pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool)
    func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool
    func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval)
    func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool)
    /// Asked once, just before `handleTouchEnded`, when a claimed touch lifts without moving.
    ///
    /// The default `false` means the claim consumed the touch: it ends through `handleTouchEnded` alone, so a control
    /// that acts on release never also receives `handleTap`. Return `true` only when the claim was passive tracking
    /// (e.g. arresting a scroll) and the `HitRegion` underneath should still activate.
    func claimedTouchAllowsTap(id: ObjectIdentifier, pointPt: CGPoint) -> Bool
    func shouldAllowPinch(at pointPt: CGPoint) -> Bool
    func handlePinch(delta: Float, centerPt: CGPoint, began: Bool, ended: Bool)
    func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize)
    func handleModalOutsideTap(at pointPt: CGPoint) -> Bool
    var modalMinZOrder: Int? { get }
    var textInputDelegate: ZeroKitIOSTextInputDelegate? { get }
    func handleHover(id: String?, pointerPt: CGPoint?)
    func handleKeyDown(_ event: KeyEvent) -> Bool
    func handleAccessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool
    func handleAccessibilityIncrement(id: String)
    func handleAccessibilityDecrement(id: String)
    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)]
}

public extension ZeroKitIOSPageController {
    func handleTouchBegan(pointPt: CGPoint, time: CFTimeInterval) -> Bool { false }
    func handleTouchMoved(pointPt: CGPoint, time: CFTimeInterval) {}
    func handleTouchEnded(pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {}
    func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool {
        handleTouchBegan(pointPt: pointPt, time: time)
    }
    func handleTouchMoved(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) {
        handleTouchMoved(pointPt: pointPt, time: time)
    }
    func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) {
        handleTouchEnded(pointPt: pointPt, time: time, cancelled: cancelled)
    }
    func claimedTouchAllowsTap(id: ObjectIdentifier, pointPt: CGPoint) -> Bool { false }
    func shouldAllowPinch(at pointPt: CGPoint) -> Bool { false }
    func handlePinch(delta: Float, centerPt: CGPoint, began: Bool, ended: Bool) {}
    func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {}
    func handleModalOutsideTap(at pointPt: CGPoint) -> Bool { false }
    var modalMinZOrder: Int? { nil }
    var textInputDelegate: ZeroKitIOSTextInputDelegate? { nil }
    func handleHover(id: String?, pointerPt: CGPoint?) {}
    func handleKeyDown(_ event: KeyEvent) -> Bool { false }
    func handleAccessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool { false }
    func handleAccessibilityIncrement(id: String) {}
    func handleAccessibilityDecrement(id: String) {}
    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)] { [] }
}

/// Installs iOS native `UIFontDescriptor.withDesign` resolution into `FontRegistry`
/// so `FontDescriptor.system(design: .monospaced / .serif / .rounded)` resolves genuine
/// Apple SF Mono, New York, and SF Pro Rounded while keeping `ZeroKitCore` 100% UIKit-free.
public enum IOSFontResolver {
    private static func nearestUIFontWeight(_ weight: CGFloat) -> UIFont.Weight {
        let candidates: [UIFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        return candidates.min(by: { abs($0.rawValue - weight) < abs($1.rawValue - weight) }) ?? .regular
    }

    public static func installIfNeeded() {
        FontRegistry.installPlatformSystemFontResolver { design, weight, sizePt in
            let uiWeight = nearestUIFontWeight(weight)
            let base = UIFont.systemFont(ofSize: sizePt, weight: uiWeight)
            let uiDesign: UIFontDescriptor.SystemDesign
            switch design {
            case .default: uiDesign = .default
            case .monospaced: uiDesign = .monospaced
            case .serif: uiDesign = .serif
            case .rounded: uiDesign = .rounded
            }
            if uiDesign == .default {
                return base as CTFont
            }
            if let designed = base.fontDescriptor.withDesign(uiDesign) {
                return UIFont(descriptor: designed, size: sizePt) as CTFont
            }
            return nil
        }
    }
}

/// Native iOS SF Symbol rasterizer bridging UIKit's SF Symbol vector engine into `GlyphAtlas`.
public enum IOSSymbolRasterizer {
    private static func uiWeight(for role: FontRole) -> UIImage.SymbolWeight {
        switch role {
        case .medium, .serifMedium, .monoMedium: return .medium
        case .semibold, .serifSemibold: return .semibold
        case .bold, .serifBold: return .bold
        case .heavy: return .heavy
        case .regular, .italic, .mono, .serifRegular: return .regular
        }
    }

    private static func uiColor(from c: SIMD4<Float>) -> UIColor {
        UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w))
    }

    @Sendable public static func rasterizer(_ name: String, _ pointSize: CGFloat, _ role: FontRole, _ scale: CGFloat) -> CGImage? {
        styledRasterizer(name, pointSize, role, scale, .monochrome)
    }

    @Sendable public static func styledRasterizer(
        _ name: String,
        _ pointSize: CGFloat,
        _ role: FontRole,
        _ scale: CGFloat,
        _ mode: CanvasSymbolRenderingMode
    ) -> CGImage? {
        let baseCfg = UIImage.SymbolConfiguration(pointSize: pointSize, weight: uiWeight(for: role), scale: .medium)
        let cfg: UIImage.SymbolConfiguration
        switch mode {
        case .monochrome:
            cfg = baseCfg.applying(UIImage.SymbolConfiguration.preferringMonochrome())
        case .hierarchical(let primary):
            cfg = baseCfg.applying(UIImage.SymbolConfiguration(hierarchicalColor: uiColor(from: primary)))
        case .palette(let colors):
            let uiColors = colors.isEmpty ? [UIColor.label] : colors.map(uiColor(from:))
            cfg = baseCfg.applying(UIImage.SymbolConfiguration(paletteColors: uiColors))
        case .multicolor:
            cfg = baseCfg.applying(UIImage.SymbolConfiguration.preferringMulticolor())
        }
        guard let sym = UIImage(systemName: name, withConfiguration: cfg) else { return nil }
        let sz = sym.size
        guard sz.width > 0 && sz.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1.0, scale)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: sz, format: format)
        let img = renderer.image { _ in
            if case .monochrome = mode {
                UIColor.white.set()
                sym.withRenderingMode(.alwaysTemplate).draw(in: CGRect(origin: .zero, size: sz))
            } else {
                sym.draw(in: CGRect(origin: .zero, size: sz))
            }
        }
        return img.cgImage
    }
}

/// Single `UIView` Metal host for iOS / iPadOS (120 Hz ProMotion `CADisplayLink`, true 0 Hz idle,
/// Display P3 `CAMetalLayer`, direct touch routing, and lazy `UIAccessibilityElement` projection).
@MainActor
public final class ZeroKitIOSCanvasView: UIView, UIGestureRecognizerDelegate, UITextInput, UIEditMenuInteractionDelegate {
    public override class var layerClass: AnyClass { CAMetalLayer.self }
    public var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    public let compositor: Compositor
    public let renderContext: RenderContext
    /// Opt-in automatic 16-bit half-float EDR on XDR iPhone/iPad Pro displays (`potentialEDRHeadroom > 1.05`).
    /// Defaults to `false` on iOS because iOS `CAMetalLayer` treats `.rgba16Float` EDR drawables as linear-light,
    /// whereas ZeroKit's UI shaders render gamma-encoded Display P3 (keeping `.bgra8Unorm` + `Display P3` avoids
    /// double-gamma washout and halves framebuffer bandwidth at 120 Hz ProMotion).
    public var autoEnableEDROnXDRDisplays: Bool = false {
        didSet {
            if autoEnableEDROnXDRDisplays != oldValue {
                syncDisplayEDRHeadroom(requestRedraw: true)
            }
        }
    }
    private var isSyncingAutoEDR: Bool = false
    private var hasExplicitEDROverride: Bool = false

    /// Liquid Glass opacity / tint amount (`0.0` = Clear, `0.5` = Default, `1.0` = Max Tinted).
    public var glassTintAmount: Float = 0.5 {
        didSet {
            if abs(glassTintAmount - oldValue) > 0.001 {
                requestRender(immediateWake: true)
            }
        }
    }

    /// Opt-in Extended Dynamic Range (`.rgba16Float`) for custom linear-light HDR passes on iOS/iPadOS.
    /// Defaults to `false` (`.bgra8Unorm` + `CGColorSpace.displayP3`) so gamma-encoded ZeroKit UI stays color-accurate.
    public var enableEDR: Bool = false {
        didSet {
            if !isSyncingAutoEDR {
                hasExplicitEDROverride = true
            }
            if enableEDR != oldValue {
                applyColorFormatConfiguration()
                if !isSyncingAutoEDR {
                    requestRender(immediateWake: true)
                }
            }
        }
    }
    /// Strongly retained adapter when using `setSceneController(_:)`.
    private var retainedSceneAdapter: ZeroKitIOSSceneControllerAdapter?
    /// Attaches a pure-`ZeroKitCore` `ZeroKitSceneController` directly to this iOS canvas view.
    public func setSceneController(_ sceneController: ZeroKitSceneController?) {
        let prev = retainedSceneAdapter
        prev?.hostView = nil
        if let sc = sceneController {
            let adapter = ZeroKitIOSSceneControllerAdapter(sc)
            retainedSceneAdapter = adapter
            controller = adapter
            adapter.hostView = self
        } else {
            retainedSceneAdapter = nil
            controller = nil
            refreshTextInputTraits()
        }
    }
    internal weak var _inputDelegate: UITextInputDelegate?
    internal lazy var _tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    internal var _markedTextStyle: [NSAttributedString.Key: Any]?
    internal var editMenuInteraction: UIEditMenuInteraction?
    internal var hoveredElementID: String?
    public internal(set) var focusedElementID: String?
    internal var focusTypeahead = TypeaheadState()
    internal var lastHoverPt: CGPoint?
    internal var cachedAXElementsByID: [String: UIAccessibilityElement] = [:]
    /// Per-view slow-motion / time-scale debugging multiplier (`1.0` = real-time, `1.0 / 3.0` = 3× slow-mo).
    /// Multiplies with process-wide `ZeroKitDebug.animationTimeScale` inside the display-link step loop.
    public var debugTimeScale: Float = 1.0
    /// Combined clamped time-scale (`debugTimeScale * ZeroKitDebug.animationTimeScale`) applied at each display-link tick.
    public var effectiveAnimationTimeScale: Float {
        let clampedView: Float = debugTimeScale.isFinite ? max(0.01, min(10.0, debugTimeScale)) : 1.0
        return max(0.005, min(10.0, clampedView * ZeroKitDebug.animationTimeScale))
    }
    public weak var controller: ZeroKitIOSPageController? {
        didSet {
            let oldID = oldValue.map { ObjectIdentifier($0) }
            let newID = controller.map { ObjectIdentifier($0) }
            if oldID != newID {
                cancelActiveGestures(for: oldValue)
                focusedElementID = nil
                if let adapter = retainedSceneAdapter, controller !== adapter {
                    retainedSceneAdapter = nil
                }
                pendingAccessibilityPageScrolled = false
                pendingAccessibilityPageScrolledDeadline = 0
                explicitSecureTextEntryOverride = nil
                explicitSecureTextEntryDelegateID = nil
                lastScene = nil
                lastCompletedScene = nil
                inFlightScenes.removeAll(keepingCapacity: true)
                interactionSuspendedByGPUFailure = false
                sceneGeneration &+= 1
                controllerEpoch &+= 1
                cachedAXElements = nil
                cachedAXElementsByID.removeAll(keepingCapacity: true)
                requestRender(immediateWake: true)
            }
        }
    }
    internal var controllerEpoch: UInt64 = 0

    /// Optional custom Metal render-pass hooks (`preGlass`, `postGlass`, `overlay`), forwarded to `compositor.renderHooks`.
    public var renderHooks: CompositorRenderHooks {
        get { compositor.renderHooks }
        set { compositor.renderHooks = newValue }
    }

    public var onAppearanceDidChange: ((Bool) -> Void)?
    public var isLightMode: Bool = false {
        didSet {
            if oldValue != isLightMode {
                onAppearanceDidChange?(isLightMode)
                requestRender(immediateWake: true)
            }
        }
    }
    public var followSystemAppearance: Bool = true
    public internal(set) var lastScene: RenderScene?
    public var lastMetrics: PerfMetrics { compositor.lastMetrics }
    public private(set) var currentFPS: Double = 0
    public private(set) var isIdleSuspended: Bool = false
    private var recentFrameTimestamps: [CFTimeInterval] = []

    private var displayLink: CADisplayLink?
    private var isDirty: Bool = true
    private var isRenderingFrame: Bool = false
    private var lastTickTime: CFTimeInterval = 0
    private var lastPhysicsStepTime: CFTimeInterval = 0
    private var lastActivityTime: CFTimeInterval = CACurrentMediaTime()
    private var startTime: CFTimeInterval = CACurrentMediaTime()
    private var idleReclaimWorkItem: DispatchWorkItem?

    private struct TrackedTouch {
        var downPt: CGPoint
        var currentPt: CGPoint
        var pressedID: String?
        var claimed: Bool
        var tapDisqualified: Bool = false
        var modalMinZOrderAtBegan: Int?
    }
    private var trackedTouches: [ObjectIdentifier: TrackedTouch] = [:]
    private var lastObservedModalMinZOrder: Int?
    private var primaryTouchID: ObjectIdentifier?
    private var activeTouchPt: CGPoint?
    private var pressedHitID: String?
    private var pinchRecognizer: UIPinchGestureRecognizer?
    private var lastPinchScale: CGFloat = 1.0
    private var isPinchActive: Bool = false
    private var pinchCancelledByModal: Bool = false
    public private(set) var reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled
    public private(set) var reduceTransparency: Bool = UIAccessibility.isReduceTransparencyEnabled
    public private(set) var increaseContrast: Bool = UIAccessibility.isDarkerSystemColorsEnabled
    private let selectionFeedback = UISelectionFeedbackGenerator()
    private let lightImpactFeedback = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpactFeedback = UIImpactFeedbackGenerator(style: .medium)
    private let notificationFeedback = UINotificationFeedbackGenerator()

    public func triggerSelectionHaptic() { selectionFeedback.selectionChanged() }
    public func triggerImpactHaptic(heavy: Bool = false) {
        if heavy { mediumImpactFeedback.impactOccurred() } else { lightImpactFeedback.impactOccurred() }
    }
    public func triggerNotificationHaptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        notificationFeedback.notificationOccurred(type)
    }

    /// Posts a live VoiceOver announcement on iOS/iPadOS (e.g. "Row deleted", "Filter applied", "Zoom 200%").
    public func announceForAccessibility(_ message: String) {
        guard !message.isEmpty else { return }
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    // MARK: - UIKeyInput (Native iOS Software & Hardware Keyboard Bridge)

    /// Allows hardware keyboard navigation (`Tab`, arrows, `Return`/`Space`) even on non-editing scenes,
    /// while returning an empty `inputView` when no `textInputDelegate` is active so the software keyboard stays hidden.
    public override var canBecomeFirstResponder: Bool { controller != nil }
    private lazy var emptyKeyboardInputView = UIView(frame: .zero)
    public override var inputView: UIView? {
        controller?.textInputDelegate == nil ? emptyKeyboardInputView : nil
    }
    public var hasText: Bool { controller?.textInputDelegate?.hasText ?? false }
    public var keyboardType: UIKeyboardType {
        get { controller?.textInputDelegate?.keyboardType ?? .default }
        set { _ = newValue }
    }
    public var returnKeyType: UIReturnKeyType {
        get { controller?.textInputDelegate?.returnKeyType ?? .default }
        set { _ = newValue }
    }
    internal var explicitSecureTextEntryOverride: Bool? = nil
    internal var explicitSecureTextEntryDelegateID: ObjectIdentifier? = nil
    private var pendingAccessibilityPageScrolled: Bool = false
    private var pendingAccessibilityPageScrolledDeadline: CFTimeInterval = 0

    internal var effectiveSecureTextEntry: Bool {
        let delegate = controller?.textInputDelegate
        if delegate?.isSecureTextEntry == true {
            // A delegate declaring itself secure can never be weakened by a prior `false` override.
            return true
        }
        let currentID = delegate.map { ObjectIdentifier($0) }
        if explicitSecureTextEntryDelegateID == currentID, let ov = explicitSecureTextEntryOverride {
            return ov
        }
        return false
    }

    public var isSecureTextEntry: Bool {
        get { effectiveSecureTextEntry }
        set {
            let prev = effectiveSecureTextEntry
            explicitSecureTextEntryDelegateID = controller?.textInputDelegate.map { ObjectIdentifier($0) }
            explicitSecureTextEntryOverride = newValue
            if isFirstResponder && prev != effectiveSecureTextEntry {
                reloadInputViews()
            }
        }
    }

    /// Call after switching between normal and secure `textInputDelegate`s while retaining first responder
    /// so UIKit re-queries `UITextInputTraits` (`isSecureTextEntry`, `keyboardType`, `autocorrectionType`).
    public func refreshTextInputTraits() {
        let currentID = controller?.textInputDelegate.map { ObjectIdentifier($0) }
        if explicitSecureTextEntryDelegateID != currentID {
            explicitSecureTextEntryOverride = nil
            explicitSecureTextEntryDelegateID = nil
        }
        if isFirstResponder {
            reloadInputViews()
        }
    }

    public var autocorrectionType: UITextAutocorrectionType {
        get { effectiveSecureTextEntry ? .no : .default }
        set { _ = newValue }
    }
    public var spellCheckingType: UITextSpellCheckingType {
        get { effectiveSecureTextEntry ? .no : .default }
        set { _ = newValue }
    }

    public func insertText(_ text: String) {
        if text == "\n" {
            controller?.textInputDelegate?.handleReturnKey()
        } else {
            controller?.textInputDelegate?.insertText(text)
        }
        requestRender(immediateWake: true)
    }

    public func deleteBackward() {
        controller?.textInputDelegate?.deleteBackward()
        requestRender(immediateWake: true)
    }

    @objc private func handleIOSAccessibilityChange() {
        reduceMotion = UIAccessibility.isReduceMotionEnabled
        reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        increaseContrast = UIAccessibility.isDarkerSystemColorsEnabled
        requestRender(immediateWake: true)
    }

    private var cachedAXElements: [UIAccessibilityElement]?
    private var cachedAXGeneration: UInt64 = 0
    private var sceneGeneration: UInt64 = 0
    private var isBackgrounded: Bool = false
    private var isAppActive: Bool = true
    public private(set) var consecutiveCommandBufferErrors: Int = 0
    private var lastCompletedScene: RenderScene?
    private var inFlightScenes: [UInt64: RenderScene] = [:]
    private var interactionSuspendedByGPUFailure: Bool = false
    private var lastGPURecoveryProbeTime: CFTimeInterval = 0
    private var lastIndirectScrollTranslation: CGPoint = .zero
    private var isIndirectScrollActive: Bool = false
    internal private(set) var ignoreIndirectScrollUntilBegan: Bool = false
    private var directScrollTouchID: ObjectIdentifier? = nil
    private var lastDirectScrollPt: CGPoint = .zero

    /// App-extension-safe lookup of initial `UIApplication.State` without hard-crashing in `.appex` targets.
    private static func currentAppLifecycleState() -> (isBackgrounded: Bool, isActive: Bool) {
        if Bundle.main.bundleURL.pathExtension == "appex" {
            return (false, true)
        }
        let sharedSel = NSSelectorFromString("sharedApplication")
        guard UIApplication.responds(to: sharedSel),
              let app = UIApplication.perform(sharedSel)?.takeUnretainedValue() as? UIApplication else {
            return (false, true)
        }
        let st = app.applicationState
        return (st == .background, st != .background && st != .inactive)
    }

    /// Shared GPU pool (`GlyphAtlas`, `MTLCommandQueue`, compiled PSOs, and shared `TexturePool`) backing this canvas.
    public var sharedPool: CompositorSharedResources { compositor.resources }

    /// Convenience accessor for the cross-canvas shared `TexturePool` attached to `sharedPool`.
    public var sharedTexturePool: TexturePool { compositor.resources.sharedTexturePool() }

    public init(
        frame: CGRect = .zero,
        device: MTLDevice? = nil,
        shaderOverride: ShaderLibraryOverride? = nil,
        sharedPool: CompositorSharedResources? = nil
    ) throws {
        let comp: Compositor
        let dev: MTLDevice
        if let pool = sharedPool {
            comp = try Compositor(resources: pool, symbolRasterizer: IOSSymbolRasterizer.rasterizer)
            dev = pool.device
        } else {
            guard let resolvedDev = device ?? MTLCreateSystemDefaultDevice() else {
                throw CompositorError.failedToCreateCommandQueue
            }
            comp = try Compositor(device: resolvedDev, symbolRasterizer: IOSSymbolRasterizer.rasterizer, shaderOverride: shaderOverride)
            dev = resolvedDev
        }
        IOSFontResolver.installIfNeeded()
        comp.atlas.installStyledSymbolRasterizerIfAbsent(IOSSymbolRasterizer.styledRasterizer)
        self.compositor = comp
        self.renderContext = RenderContext(atlas: comp.atlas)
        super.init(frame: frame)

        isOpaque = true
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = false

        metalLayer.device = dev
        applyColorFormatConfiguration()
        metalLayer.framebufferOnly = true
        metalLayer.maximumDrawableCount = 3
        metalLayer.isOpaque = true

        syncAppearanceFromTraitCollection()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (self: ZeroKitIOSCanvasView, _) in
            self.syncAppearanceFromTraitCollection()
            self.requestRender(immediateWake: true)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(handleIOSAccessibilityChange), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleIOSAccessibilityChange), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleIOSAccessibilityChange), name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAppWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAppDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAppWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAppDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleMemoryWarning), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handlePowerStateChange), name: .NSProcessInfoPowerStateDidChange, object: nil)
        let lifecycle = Self.currentAppLifecycleState()
        isBackgrounded = lifecycle.isBackgrounded
        isAppActive = lifecycle.isActive
        ZeroKitIOSPoolLifecycleObserver.attachIfNeeded(to: compositor.resources)
        if isBackgrounded {
            compositor.resources.suspendGPUWork()
        } else {
            compositor.resources.resumeGPUWork()
        }

        compositor.onCommandBufferError = { [weak self] submissionID, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inFlightScenes.removeValue(forKey: submissionID)
                guard self.controller != nil, self.isAppActive, !self.isBackgrounded else { return }
                guard self.compositor.lastMetrics.submissionID == submissionID else { return }
                if self.consecutiveCommandBufferErrors < 3 {
                    self.consecutiveCommandBufferErrors += 1
                    self.requestRender(immediateWake: true)
                } else {
                    // Retry budget exhausted: cancel all active touches/pinches/scrolls and suspend raw
                    // interaction until a subsequent live GPU frame completes, preventing both stranded
                    // touch tracking and interaction with unrendered controller geometry.
                    self.cancelActiveGestures(for: self.controller)
                    self.lastScene = self.lastCompletedScene
                    self.interactionSuspendedByGPUFailure = true
                    self.sceneGeneration &+= 1
                    self.cachedAXElements = nil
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

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        pinch.delegate = self
        pinch.cancelsTouchesInView = false
        pinch.delaysTouchesBegan = false
        pinch.delaysTouchesEnded = false
        addGestureRecognizer(pinch)
        pinchRecognizer = pinch

        let indirectScroll = UIPanGestureRecognizer(target: self, action: #selector(onIndirectScroll(_:)))
        indirectScroll.allowedScrollTypesMask = .all
        indirectScroll.allowedTouchTypes = []
        indirectScroll.cancelsTouchesInView = false
        addGestureRecognizer(indirectScroll)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(onHover(_:)))
        addGestureRecognizer(hover)

        let editMenu = UIEditMenuInteraction(delegate: self)
        addInteraction(editMenu)
        self.editMenuInteraction = editMenu
    }

    private func applyColorFormatConfiguration() {
        compositor.enableEDR = enableEDR
        if enableEDR {
            metalLayer.pixelFormat = .rgba16Float
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.extendedDisplayP3) ?? CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            #if !targetEnvironment(simulator)
            metalLayer.wantsExtendedDynamicRangeContent = true
            if #available(iOS 26.0, *) {
                metalLayer.preferredDynamicRange = .high
            }
            #endif
        } else {
            metalLayer.pixelFormat = .bgra8Unorm
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            #if !targetEnvironment(simulator)
            metalLayer.wantsExtendedDynamicRangeContent = false
            if #available(iOS 26.0, *) {
                metalLayer.preferredDynamicRange = .standard
            }
            #endif
        }
    }

    private func syncDisplayEDRHeadroom(requestRedraw: Bool) {
        #if !targetEnvironment(simulator)
        if autoEnableEDROnXDRDisplays && !hasExplicitEDROverride {
            let potEDR = Float(window?.screen.potentialEDRHeadroom ?? 1.0)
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
        #endif
        if requestRedraw {
            requestRender(immediateWake: true)
        }
    }

    @objc private func onHover(_ gr: UIHoverGestureRecognizer) {
        switch gr.state {
        case .began, .changed:
            let pt = gr.location(in: self)
            lastHoverPt = pt
            let hit = lastScene?.hitTest(pointPt: pt, minZOrder: controller?.modalMinZOrder)
            hoveredElementID = hit?.id
            controller?.handleHover(id: hit?.id, pointerPt: pt)
            requestRender(immediateWake: true)
        case .ended, .cancelled, .failed:
            if hoveredElementID != nil || lastHoverPt != nil {
                hoveredElementID = nil
                lastHoverPt = nil
                controller?.handleHover(id: nil, pointerPt: nil)
                requestRender(immediateWake: true)
            }
        default:
            break
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        displayLink?.invalidate()
    }

    @objc private func handleAppWillResignActive() {
        isAppActive = false
        displayLink?.isPaused = true
        isIdleSuspended = true
    }

    @objc private func handleAppDidEnterBackground() {
        isAppActive = false
        isBackgrounded = true
        displayLink?.isPaused = true
        isIdleSuspended = true
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        compositor.enterIdleMemoryReclaim()
        compositor.resources.suspendGPUWork()
    }

    @objc private func handleAppWillEnterForeground() {
        isBackgrounded = false
        compositor.resources.resumeGPUWork()
        if window != nil {
            setupDisplayLinkIfNeeded()
            if isAppActive {
                requestRender(immediateWake: true)
            }
        }
    }

    @objc private func handleAppDidBecomeActive() {
        isAppActive = true
        isBackgrounded = false
        compositor.resources.resumeGPUWork()
        if window != nil {
            setupDisplayLinkIfNeeded()
            requestRender(immediateWake: true)
        }
    }

    @objc private func handlePowerStateChange() {
        displayLink?.preferredFrameRateRange = Self.preferredDisplayLinkRange()
    }

    @objc private func onIndirectScroll(_ gr: UIPanGestureRecognizer) {
        guard !interactionSuspendedByGPUFailure else {
            ignoreIndirectScrollUntilBegan = true
            isIndirectScrollActive = false
            lastIndirectScrollTranslation = .zero
            return
        }
        if controller?.modalMinZOrder != nil {
            ignoreIndirectScrollUntilBegan = true
            lastIndirectScrollTranslation = .zero
            if isIndirectScrollActive {
                isIndirectScrollActive = false
                controller?.handleScroll(deltaX: 0, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
                requestRender(immediateWake: true)
            }
            return
        }
        let trans = gr.translation(in: self)
        switch gr.state {
        case .began:
            ignoreIndirectScrollUntilBegan = false
            isIndirectScrollActive = true
            lastIndirectScrollTranslation = trans
        case .changed:
            guard !ignoreIndirectScrollUntilBegan else { return }
            isIndirectScrollActive = true
            let dx = Float(trans.x - lastIndirectScrollTranslation.x)
            let dy = Float(trans.y - lastIndirectScrollTranslation.y)
            lastIndirectScrollTranslation = trans
            if abs(dx) > 0.01 || abs(dy) > 0.01 {
                controller?.handleScroll(deltaX: -dx, deltaY: -dy, isGestureActive: true, isGestureEnded: false, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
                requestRender(immediateWake: true)
            }
        case .ended, .cancelled, .failed:
            let wasActive = isIndirectScrollActive && !ignoreIndirectScrollUntilBegan
            ignoreIndirectScrollUntilBegan = false
            isIndirectScrollActive = false
            lastIndirectScrollTranslation = .zero
            if wasActive {
                controller?.handleScroll(deltaX: 0, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
                requestRender(immediateWake: true)
            }
        default:
            break
        }
    }

    @objc private func handleMemoryWarning() {
        compositor.enterIdleMemoryReclaim()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()
            compositor.enterIdleMemoryReclaim()
        } else {
            syncAppearanceFromTraitCollection()
            syncDisplayEDRHeadroom(requestRedraw: false)
            setupDisplayLinkIfNeeded()
            (controller as? ZeroKitIOSSceneControllerAdapter)?.syncTextInputFocusIfNeeded()
            requestRender(immediateWake: true)
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        requestRender(immediateWake: true)
    }

    public override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        requestRender(immediateWake: true)
    }

    internal func syncAppearanceFromTraitCollection() {
        guard followSystemAppearance else { return }
        let light = (traitCollection.userInterfaceStyle == .light)
        if light != isLightMode {
            isLightMode = light
        }
    }

    private func currentScale() -> Float {
        Float(max(1.0, window?.screen.scale ?? UIScreen.main.scale))
    }

    private func syncLayerGeometry() -> (scale: Float, pxW: Int, pxH: Int) {
        let scale = currentScale()
        contentScaleFactor = CGFloat(scale)
        metalLayer.contentsScale = CGFloat(scale)
        let pxW = max(2, Int((bounds.width * CGFloat(scale)).rounded()))
        let pxH = max(2, Int((bounds.height * CGFloat(scale)).rounded()))
        let targetSize = CGSize(width: pxW, height: pxH)
        if metalLayer.drawableSize != targetSize {
            metalLayer.drawableSize = targetSize
        }
        return (scale, pxW, pxH)
    }

    private static func preferredDisplayLinkRange() -> CAFrameRateRange {
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            return CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        return CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    }

    private func setupDisplayLinkIfNeeded() {
        guard displayLink == nil, window != nil else { return }
        let dl = CADisplayLink(target: self, selector: #selector(onDisplayLink(_:)))
        dl.preferredFrameRateRange = Self.preferredDisplayLinkRange()
        dl.add(to: .main, forMode: .common)
        self.displayLink = dl
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    public func requestRender(immediateWake: Bool = false) {
        let wasIdle = isIdleSuspended
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        isDirty = true
        guard isAppActive && !isBackgrounded else { return }
        isIdleSuspended = false
        lastActivityTime = CACurrentMediaTime()
        setupDisplayLinkIfNeeded()
        if let dl = displayLink, dl.isPaused {
            let now = CACurrentMediaTime()
            lastTickTime = now
            lastPhysicsStepTime = now
            compositor.timingRing.resetPresentedBaseline()
            dl.preferredFrameRateRange = Self.preferredDisplayLinkRange()
            dl.isPaused = false
        }
        if immediateWake && wasIdle && window != nil && isAppActive && !isBackgrounded && !isRenderingFrame && bounds.width > 1 && bounds.height > 1 {
            let geom = syncLayerGeometry()
            isDirty = false
            if !renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale) {
                isDirty = true
            }
        }
    }

    @objc private func onDisplayLink(_ link: CADisplayLink) {
        guard isAppActive, !isBackgrounded, bounds.width > 1, bounds.height > 1, !isRenderingFrame else { return }
        let now = CACurrentMediaTime()
        let dt = lastTickTime > 0 ? Float(max(1.0 / 240.0, min(1.0 / 20.0, now - lastTickTime))) : (1.0 / 120.0)
        lastTickTime = now

        let rawPhysDt = lastPhysicsStepTime > 0 ? Float(max(1.0 / 240.0, min(1.0 / 20.0, now - lastPhysicsStepTime))) : dt
        lastPhysicsStepTime = now
        let physDt = ZeroKitDebug.scaledPhysicsDelta(rawPhysDt, viewScale: debugTimeScale)

        let ctrlAnimating = controller?.step(dt: physDt, viewportPt: bounds.size, safeArea: safeAreaInsets, now: now) ?? false
        let needsFrame = isDirty || ctrlAnimating || (lastScene?.isAnimating ?? false) || pendingAccessibilityPageScrolled

        if !needsFrame {
            if (now - lastActivityTime) >= 0.45 {
                link.isPaused = true
                isIdleSuspended = true
                currentFPS = 0
                recentFrameTimestamps.removeAll(keepingCapacity: true)
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.isIdleSuspended else { return }
                    self.compositor.enterIdleMemoryReclaim()
                }
                idleReclaimWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
            }
            return
        }

        let geom = syncLayerGeometry()
        isDirty = false
        let published = renderSingleFrame(dt: physDt, scale: geom.scale)
        if !published {
            isDirty = true
        } else if pendingAccessibilityPageScrolled && (!ctrlAnimating || now >= pendingAccessibilityPageScrolledDeadline) {
            pendingAccessibilityPageScrolled = false
            UIAccessibility.post(notification: .pageScrolled, argument: nil)
        }
        if ctrlAnimating || (lastScene?.isAnimating ?? false) {
            lastActivityTime = now
        }
    }

    @discardableResult
    private func renderSingleFrame(dt: Float, scale: Float) -> Bool {
        guard isAppActive, !isBackgrounded, !isRenderingFrame, bounds.width > 1, bounds.height > 1 else { return false }
        isRenderingFrame = true
        defer { isRenderingFrame = false }

        let now = CACurrentMediaTime()
        let time = Float(now - startTime)
        let buildSignpost = ZeroKitSignposts.beginFrameBuild()
        _ = compositor.wakeFromIdleMemoryReclaim()
        compositor.atlas.beginFrame()
        let isRTL = (effectiveUserInterfaceLayoutDirection == .rightToLeft)
        let textScale = Float(max(0.85, min(2.0, UIFontMetrics.default.scaledValue(for: 17.0) / 17.0)))
        let iosEDRHeadroom: Float = {
            guard enableEDR else { return 1.0 }
            #if targetEnvironment(simulator)
            return 1.0
            #else
            let cur = Float(window?.screen.currentEDRHeadroom ?? 1.0)
            return cur.isFinite ? max(1.0, cur) : 1.0
            #endif
        }()
        let iosWindowKey: Bool = {
            guard isAppActive else { return false }
            if let ws = window?.windowScene {
                return ws.activationState == .foregroundActive
            }
            return true
        }()
        let iosSystemAccent: SIMD4<Float>? = {
            guard let tc = tintColor?.resolvedColor(with: traitCollection) else { return nil }
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard tc.getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.01 else { return nil }
            return SIMD4<Float>(Float(r), Float(g), Float(b), Float(a))
        }()
        renderContext.beginFrame(
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLightMode,
            time: time,
            isRTL: isRTL,
            leadingSafeAreaPt: isRTL ? safeAreaInsets.right : safeAreaInsets.left,
            trailingSafeAreaPt: isRTL ? safeAreaInsets.left : safeAreaInsets.right,
            topSafeAreaPt: safeAreaInsets.top,
            isWindowKey: iosWindowKey,
            textScale: textScale,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion,
            glassTintAmount: glassTintAmount,
            systemAccentColor: iosSystemAccent,
            edrHeadroom: iosEDRHeadroom
        )
        renderContext.activeModalMinZOrder = controller?.modalMinZOrder
        renderContext.pressedElementID = pressedHitID
        renderContext.pointerPositionPt = activeTouchPt
        controller?.buildScene(
            ctx: renderContext,
            viewportPt: bounds.size,
            safeArea: safeAreaInsets,
            scale: scale,
            isLightMode: isLightMode,
            activeTouchPt: activeTouchPt,
            pressedID: pressedHitID
        )
        var scene = renderContext.finishScene()
        renderContext.releaseFrameResources()
        ZeroKitSignposts.endFrameBuild(
            buildSignpost,
            uiInstances: scene.totalUIInstances,
            cards: scene.totalQuads,
            glyphQuads: scene.totalGlyphQuads
        )

        let tWait0 = CACurrentMediaTime()
        let acquireSignpost = ZeroKitSignposts.beginDrawableAcquire()
        guard let drawable = metalLayer.nextDrawable() else {
            ZeroKitSignposts.endDrawableAcquire(acquireSignpost, acquired: false)
            ZeroKitSignposts.emitDropped(reason: "drawable_unavailable")
            scene.releaseGeometryStorage()
            isDirty = true
            return false
        }
        ZeroKitSignposts.endDrawableAcquire(acquireSignpost, acquired: true)
        let waitMs = (CACurrentMediaTime() - tWait0) * 1000.0
        let expectedVsyncMs = 1000.0 / Double(max(60, window?.screen.maximumFramesPerSecond ?? 120))
        let metrics = compositor.encode(
            scene: scene,
            drawable: drawable,
            presentsWithTransaction: false,
            drawableWaitMs: waitMs,
            expectedVsyncMs: expectedVsyncMs
        )
        scene.releaseGeometryStorage()
        guard metrics.wasSubmitted else {
            isDirty = true
            return false
        }
        // Only publish `lastScene` and invalidate AX after GPU submission succeeds, preventing ghost-click desync.
        // (`consecutiveCommandBufferErrors` and `lastCompletedScene` are committed strictly on GPU completion.)
        inFlightScenes[metrics.submissionID] = scene
        if inFlightScenes.count > 6 {
            let minKeep = metrics.submissionID > 4 ? metrics.submissionID - 4 : 0
            inFlightScenes = inFlightScenes.filter { $0.key >= minKeep }
        }
        lastScene = scene
        sceneGeneration &+= 1
        cachedAXElements = nil
        reconcileModalTouchGating(timestamp: CACurrentMediaTime())
        let tNow = CACurrentMediaTime()
        recentFrameTimestamps.append(tNow)
        let cutoff = tNow - 0.5
        while let first = recentFrameTimestamps.first, first < cutoff {
            recentFrameTimestamps.removeFirst()
        }
        if recentFrameTimestamps.count >= 2,
           let first = recentFrameTimestamps.first,
           let last = recentFrameTimestamps.last,
           last > first {
            currentFPS = Double(recentFrameTimestamps.count - 1) / (last - first)
        }
        return true
    }

    private func cancelActiveGestures(for targetController: ZeroKitIOSPageController?) {
        let ts = CACurrentMediaTime()
        for (tid, tr) in trackedTouches where tr.claimed {
            targetController?.handleTouchEnded(id: tid, pointPt: tr.currentPt, time: ts, cancelled: true)
        }
        trackedTouches.removeAll()
        primaryTouchID = nil
        activeTouchPt = nil
        pressedHitID = nil
        hoveredElementID = nil
        lastHoverPt = nil
        if isPinchActive {
            isPinchActive = false
            pinchCancelledByModal = false
            lastPinchScale = 1.0
            if let gr = pinchRecognizer, gr.isEnabled {
                gr.isEnabled = false
                gr.isEnabled = true
            }
            targetController?.handlePinch(delta: 0, centerPt: .zero, began: false, ended: true)
        }
        if directScrollTouchID != nil || isIndirectScrollActive {
            directScrollTouchID = nil
            isIndirectScrollActive = false
            ignoreIndirectScrollUntilBegan = true
            lastIndirectScrollTranslation = .zero
            targetController?.handleScroll(deltaX: 0, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
        } else {
            ignoreIndirectScrollUntilBegan = true
            lastIndirectScrollTranslation = .zero
        }
    }

    // MARK: - Direct Single-UIView Simultaneous Multi-Touch & Pinch Routing

    private func reconcileModalTouchGating(timestamp: CFTimeInterval) {
        let minZ = controller?.modalMinZOrder
        defer { lastObservedModalMinZOrder = minZ }
        guard let mz = minZ else { return }
        let modalRaised = (lastObservedModalMinZOrder == nil) || (mz > lastObservedModalMinZOrder!)
        guard modalRaised else { return }
        var cancelledIDs: [ObjectIdentifier] = []
        for (tid, tr) in trackedTouches {
            let originZ = tr.modalMinZOrderAtBegan ?? Int.min
            if originZ < mz {
                if tr.claimed {
                    controller?.handleTouchEnded(id: tid, pointPt: tr.currentPt, time: timestamp, cancelled: true)
                } else if directScrollTouchID == tid {
                    directScrollTouchID = nil
                    controller?.handleScroll(deltaX: 0, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
                }
                cancelledIDs.append(tid)
            }
        }
        for tid in cancelledIDs {
            trackedTouches.removeValue(forKey: tid)
        }
        if !cancelledIDs.isEmpty {
            if let pid = primaryTouchID, trackedTouches[pid] == nil {
                primaryTouchID = trackedTouches.keys.first
                activeTouchPt = primaryTouchID.flatMap { trackedTouches[$0]?.currentPt }
                pressedHitID = primaryTouchID.flatMap { trackedTouches[$0]?.pressedID }
            }
        }
        if isPinchActive {
            isPinchActive = false
            pinchCancelledByModal = true
            lastPinchScale = 1.0
            if let gr = pinchRecognizer, gr.isEnabled {
                gr.isEnabled = false
                gr.isEnabled = true
            }
            controller?.handlePinch(delta: 0, centerPt: .zero, began: false, ended: true)
        }
        ignoreIndirectScrollUntilBegan = true
        lastIndirectScrollTranslation = .zero
        if isIndirectScrollActive {
            isIndirectScrollActive = false
            controller?.handleScroll(deltaX: 0, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
        }
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === pinchRecognizer {
            let pt = touch.location(in: self)
            if let minZ = controller?.modalMinZOrder, lastScene?.hitTest(pointPt: pt, minZOrder: minZ) == nil {
                return false
            }
            return controller?.shouldAllowPinch(at: pt) ?? false
        }
        return true
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinchRecognizer {
            guard gestureRecognizer.numberOfTouches >= 2 else { return false }
            let p0 = gestureRecognizer.location(ofTouch: 0, in: self)
            let p1 = gestureRecognizer.location(ofTouch: 1, in: self)
            if let minZ = controller?.modalMinZOrder {
                guard lastScene?.hitTest(pointPt: p0, minZOrder: minZ) != nil,
                      lastScene?.hitTest(pointPt: p1, minZOrder: minZ) != nil else {
                    return false
                }
            }
            return (controller?.shouldAllowPinch(at: p0) ?? false) && (controller?.shouldAllowPinch(at: p1) ?? false)
        }
        return true
    }

    @objc private func onPinch(_ gr: UIPinchGestureRecognizer) {
        guard !interactionSuspendedByGPUFailure else { return }
        reconcileModalTouchGating(timestamp: CACurrentMediaTime())
        let center = gr.location(in: self)
        switch gr.state {
        case .began:
            if let minZ = controller?.modalMinZOrder, lastScene?.hitTest(pointPt: center, minZOrder: minZ) == nil {
                pinchCancelledByModal = true
                isPinchActive = false
                return
            }
            pinchCancelledByModal = false
            isPinchActive = true
            lastPinchScale = max(0.05, gr.scale)
            // Permanently disqualify all participating pinch touches from tap dispatch on lift
            for tid in trackedTouches.keys {
                if let pt = trackedTouches[tid]?.currentPt,
                   (controller?.shouldAllowPinch(at: pt) ?? false) {
                    trackedTouches[tid]?.pressedID = nil
                    trackedTouches[tid]?.tapDisqualified = true
                }
            }
            if let pid = primaryTouchID, trackedTouches[pid]?.tapDisqualified == true {
                pressedHitID = nil
            }
            controller?.handlePinch(delta: 0, centerPt: center, began: true, ended: false)
            requestRender(immediateWake: true)
        case .changed:
            guard isPinchActive && !pinchCancelledByModal else { return }
            for tid in trackedTouches.keys {
                if let pt = trackedTouches[tid]?.currentPt,
                   (controller?.shouldAllowPinch(at: pt) ?? false) {
                    trackedTouches[tid]?.pressedID = nil
                    trackedTouches[tid]?.tapDisqualified = true
                }
            }
            let curScale = max(0.05, gr.scale)
            let ratio = curScale / max(0.05, lastPinchScale)
            lastPinchScale = curScale
            let logDelta = Float(log2(ratio))
            // Deliver clean, domain-neutral log2(scaleRatio) pinch deltas to the controller.
            let clampedDelta = max(-1.0, min(1.0, logDelta))
            controller?.handlePinch(delta: clampedDelta, centerPt: center, began: false, ended: false)
            requestRender(immediateWake: true)
        case .ended, .cancelled, .failed:
            let shouldEmitEnd = isPinchActive && !pinchCancelledByModal
            isPinchActive = false
            pinchCancelledByModal = false
            lastPinchScale = 1.0
            if shouldEmitEnd {
                controller?.handlePinch(delta: 0, centerPt: center, began: false, ended: true)
                requestRender(immediateWake: true)
            }
        default:
            break
        }
    }

    private func probeGPURecoveryIfNeeded() {
        let now = CACurrentMediaTime()
        if now - lastGPURecoveryProbeTime >= 0.5 {
            lastGPURecoveryProbeTime = now
            requestRender(immediateWake: true)
        }
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !interactionSuspendedByGPUFailure else {
            probeGPURecoveryIfNeeded()
            return
        }
        focusedElementID = nil
        if !isFirstResponder && controller != nil && controller?.textInputDelegate == nil {
            _ = becomeFirstResponder()
        }
        reconcileModalTouchGating(timestamp: touches.first?.timestamp ?? CACurrentMediaTime())
        let minZ = controller?.modalMinZOrder
        for touch in touches {
            let tid = ObjectIdentifier(touch)
            let pt = touch.location(in: self)
            let hit = lastScene?.hitTest(pointPt: pt, minZOrder: minZ)
            let claimed: Bool
            if minZ != nil && hit == nil {
                // Allow tapping a modal scrim to dismiss OverlayManager modals while isolating background controls.
                _ = controller?.handleModalOutsideTap(at: pt)
                claimed = false
            } else {
                claimed = controller?.handleTouchBegan(id: tid, pointPt: pt, time: touch.timestamp) ?? false
            }
            trackedTouches[tid] = TrackedTouch(
                downPt: pt,
                currentPt: pt,
                pressedID: hit?.id,
                claimed: claimed,
                modalMinZOrderAtBegan: minZ
            )
            if primaryTouchID == nil {
                primaryTouchID = tid
                activeTouchPt = pt
                pressedHitID = hit?.id
            }
        }
        requestRender(immediateWake: true)
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !interactionSuspendedByGPUFailure else { return }
        reconcileModalTouchGating(timestamp: touches.first?.timestamp ?? CACurrentMediaTime())
        for touch in touches {
            let tid = ObjectIdentifier(touch)
            guard var tr = trackedTouches[tid] else { continue }
            let pt = touch.location(in: self)
            let prevPt = tr.currentPt
            tr.currentPt = pt
            if hypot(pt.x - tr.downPt.x, pt.y - tr.downPt.y) > 8 {
                tr.pressedID = nil
                tr.tapDisqualified = true
            }
            trackedTouches[tid] = tr
            if tid == primaryTouchID {
                activeTouchPt = pt
                pressedHitID = tr.pressedID
            }
            if tr.claimed {
                controller?.handleTouchMoved(id: tid, pointPt: pt, time: touch.timestamp)
            } else if tr.tapDisqualified, !isPinchActive, tr.modalMinZOrderAtBegan == nil, controller?.modalMinZOrder == nil, trackedTouches.count == 1 {
                if directScrollTouchID == nil {
                    directScrollTouchID = tid
                    lastDirectScrollPt = prevPt
                }
                if directScrollTouchID == tid {
                    let dx = Float(lastDirectScrollPt.x - pt.x)
                    let dy = Float(lastDirectScrollPt.y - pt.y)
                    lastDirectScrollPt = pt
                    if abs(dx) > 0.01 || abs(dy) > 0.01 {
                        controller?.handleScroll(deltaX: dx, deltaY: dy, isGestureActive: true, isGestureEnded: false, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
                    }
                }
            }
        }
        requestRender(immediateWake: true)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !interactionSuspendedByGPUFailure else { return }
        reconcileModalTouchGating(timestamp: touches.first?.timestamp ?? CACurrentMediaTime())
        for touch in touches {
            let tid = ObjectIdentifier(touch)
            guard let tr = trackedTouches.removeValue(forKey: tid) else { continue }
            let pt = touch.location(in: self)
            let wasTap = hypot(pt.x - tr.downPt.x, pt.y - tr.downPt.y) <= 8
            let allowsTap = !tr.claimed || (controller?.claimedTouchAllowsTap(id: tid, pointPt: pt) ?? false)
            if tr.claimed {
                controller?.handleTouchEnded(id: tid, pointPt: pt, time: touch.timestamp, cancelled: false)
            } else if directScrollTouchID == tid {
                directScrollTouchID = nil
                controller?.handleScroll(deltaX: 0, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
            }
            if allowsTap, !tr.tapDisqualified, !isPinchActive, wasTap, let id = tr.pressedID {
                let minZ = controller?.modalMinZOrder
                if let currentHit = lastScene?.hitTest(pointPt: pt, minZOrder: minZ),
                   currentHit.id == id || currentHit.actionID == id {
                    controller?.handleTap(id: currentHit.actionID, pointPt: pt)
                }
            }
            if tid == primaryTouchID {
                primaryTouchID = trackedTouches.keys.first
                activeTouchPt = primaryTouchID.flatMap { trackedTouches[$0]?.currentPt }
                pressedHitID = primaryTouchID.flatMap { trackedTouches[$0]?.pressedID }
            }
        }
        requestRender(immediateWake: true)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let tid = ObjectIdentifier(touch)
            guard let tr = trackedTouches.removeValue(forKey: tid) else { continue }
            let pt = touch.location(in: self)
            if tr.claimed {
                controller?.handleTouchEnded(id: tid, pointPt: pt, time: touch.timestamp, cancelled: true)
            } else if directScrollTouchID == tid {
                directScrollTouchID = nil
                controller?.handleScroll(deltaX: 0, deltaY: 0, isGestureActive: false, isGestureEnded: true, isMomentum: false, isDiscrete: false, viewportPt: bounds.size)
            }
            if tid == primaryTouchID {
                primaryTouchID = trackedTouches.keys.first
                activeTouchPt = primaryTouchID.flatMap { trackedTouches[$0]?.currentPt }
                pressedHitID = primaryTouchID.flatMap { trackedTouches[$0]?.pressedID }
            }
        }
        requestRender(immediateWake: true)
    }

    // MARK: - Container-Aware iOS VoiceOver Projection (Persistent Element Identity + Activate/Scroll)

    public override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard let ctrl = controller else { return false }
        let handled = ctrl.handleAccessibilityScroll(direction)
        if handled {
            pendingAccessibilityPageScrolled = true
            pendingAccessibilityPageScrolledDeadline = CACurrentMediaTime() + 0.35
            requestRender(immediateWake: true)
        }
        return handled
    }

    public override var accessibilityElements: [Any]? {
        get {
            guard let scene = lastScene else { return [] }
            if let cached = cachedAXElements, cachedAXGeneration == sceneGeneration {
                return cached
            }
            let minZ = controller?.modalMinZOrder

            final class InteractiveAXElement: UIAccessibilityElement {
                weak var host: ZeroKitIOSCanvasView?
                var regionID: String
                var actionID: String
                var expectedEpoch: UInt64
                var isAdjustable: Bool

                init(container: Any, host: ZeroKitIOSCanvasView, regionID: String, actionID: String, expectedEpoch: UInt64, isAdjustable: Bool) {
                    self.host = host
                    self.regionID = regionID
                    self.actionID = actionID
                    self.expectedEpoch = expectedEpoch
                    self.isAdjustable = isAdjustable
                    super.init(accessibilityContainer: container)
                }

                private func liveRegion() -> (ctrl: ZeroKitIOSPageController, region: HitRegion, visibleFrame: CGRect)? {
                    guard let host, host.controllerEpoch == expectedEpoch,
                          let ctrl = host.controller, let scene = host.lastScene else { return nil }
                    let currentMinZ = ctrl.modalMinZOrder
                    guard let live = scene.hitRegions.first(where: { $0.id == regionID && $0.isEnabled && $0.isInteractive }),
                          (currentMinZ == nil || live.zOrder >= currentMinZ!) else { return nil }
                    let boundsPt = live.screenBoundingRectPt
                    let vis = live.clipRectPt.map { boundsPt.intersection($0) } ?? boundsPt
                    guard !vis.isNull, vis.width >= 1, vis.height >= 1 else { return nil }
                    return (ctrl, live, vis)
                }

                override func accessibilityActivate() -> Bool {
                    guard let (ctrl, live, vis) = liveRegion() else { return false }
                    switch live.role {
                    case .staticText, .heading, .image, .group, .progressIndicator:
                        return false
                    default:
                        break
                    }
                    ctrl.handleTap(id: live.actionID, pointPt: CGPoint(x: vis.midX, y: vis.midY))
                    host?.requestRender(immediateWake: true)
                    return true
                }

                override func accessibilityIncrement() {
                    guard isAdjustable, let (ctrl, live, _) = liveRegion() else { return }
                    ctrl.handleAccessibilityIncrement(id: live.actionID)
                    host?.requestRender(immediateWake: true)
                }

                override func accessibilityDecrement() {
                    guard isAdjustable, let (ctrl, live, _) = liveRegion() else { return }
                    ctrl.handleAccessibilityDecrement(id: live.actionID)
                    host?.requestRender(immediateWake: true)
                }
            }

            // Order elements by semantic AXContainer landmarks first (matching macOS VoiceOver grouping), then standalone regions.
            // Preserve disabled elements so VoiceOver announces `.notEnabled` controls instead of silently dropping them.
            var orderedRegions: [HitRegion] = []
            orderedRegions.reserveCapacity(scene.hitRegions.count)
            var seenIDs = Set<String>()
            for container in scene.axContainers {
                for region in scene.hitRegions where region.groupID == container.id {
                    if let minZ, region.zOrder < minZ { continue }
                    if seenIDs.insert(region.id).inserted {
                        orderedRegions.append(region)
                    }
                }
            }
            for region in scene.hitRegions {
                if let minZ, region.zOrder < minZ { continue }
                if seenIDs.insert(region.id).inserted {
                    orderedRegions.append(region)
                }
            }

            var built: [UIAccessibilityElement] = []
            built.reserveCapacity(orderedRegions.count)
            var nextCache: [String: UIAccessibilityElement] = [:]
            nextCache.reserveCapacity(orderedRegions.count)

            for region in orderedRegions {
                let boundsPt = region.screenBoundingRectPt
                let visibleFrame = region.clipRectPt.map { boundsPt.intersection($0) } ?? boundsPt
                guard !visibleFrame.isNull, visibleFrame.width >= 1, visibleFrame.height >= 1 else { continue }

                let isAdj = (region.role == .slider || region.role == .carousel)
                let el: UIAccessibilityElement
                if let reused = cachedAXElementsByID[region.id] as? InteractiveAXElement,
                   reused.expectedEpoch == controllerEpoch {
                    reused.host = self
                    reused.regionID = region.id
                    reused.actionID = region.actionID
                    reused.isAdjustable = isAdj
                    el = reused
                } else {
                    el = InteractiveAXElement(
                        container: self,
                        host: self,
                        regionID: region.id,
                        actionID: region.actionID,
                        expectedEpoch: controllerEpoch,
                        isAdjustable: isAdj
                    )
                }
                el.accessibilityIdentifier = region.id
                el.accessibilityLabel = region.label
                if region.isSecure {
                    el.accessibilityValue = region.value.map { $0.isEmpty ? "" : String(repeating: "•", count: $0.count) }
                } else {
                    el.accessibilityValue = region.value
                }
                el.accessibilityHint = region.help
                el.accessibilityFrameInContainerSpace = visibleFrame
                if let actions = controller?.accessibilityCustomActions(for: region.actionID), !actions.isEmpty {
                    let expectedEpoch = controllerEpoch
                    let targetRegionID = region.id
                    let targetActionID = region.actionID
                    el.accessibilityCustomActions = actions.map { spec in
                        let actionName = spec.name
                        return UIAccessibilityCustomAction(name: actionName) { [weak self] _ in
                            guard let self, self.controllerEpoch == expectedEpoch,
                                  let ctrl = self.controller, let liveScene = self.lastScene else { return false }
                            let currentMinZ = ctrl.modalMinZOrder
                            guard let liveRegion = liveScene.hitRegions.first(where: {
                                $0.id == targetRegionID && $0.actionID == targetActionID && $0.isEnabled && $0.isInteractive
                            }), (currentMinZ == nil || liveRegion.zOrder >= currentMinZ!) else { return false }
                            let b = liveRegion.screenBoundingRectPt
                            let v = liveRegion.clipRectPt.map { b.intersection($0) } ?? b
                            guard !v.isNull, v.width >= 1, v.height >= 1 else { return false }
                            guard let liveSpec = ctrl.accessibilityCustomActions(for: targetActionID).first(where: { $0.name == actionName }) else {
                                return false
                            }
                            let handled = liveSpec.handler()
                            if handled { self.requestRender(immediateWake: true) }
                            return handled
                        }
                    }
                } else {
                    el.accessibilityCustomActions = nil
                }
                var traits: UIAccessibilityTraits = []
                switch region.role {
                case .button, .popUpButton, .disclosure, .menuItem:
                    traits = region.isSelected ? [.button, .selected] : [.button]
                case .tab, .radioButton, .pageDot:
                    traits = region.isSelected ? [.button, .selected] : [.button]
                case .toggle, .toggleChip:
                    traits = region.isSelected ? [.button, .selected] : [.button]
                case .slider, .carousel:
                    traits = [.adjustable]
                case .link:
                    traits = [.link]
                case .image:
                    traits = [.image]
                case .progressIndicator:
                    traits = [.updatesFrequently]
                case .heading:
                    traits = [.header]
                case .staticText:
                    traits = [.staticText]
                case .searchField:
                    traits = [.searchField, .allowsDirectInteraction]
                case .textField, .textArea:
                    traits = [.allowsDirectInteraction]
                default:
                    traits = []
                }
                if !region.isEnabled {
                    traits.insert(.notEnabled)
                }
                el.accessibilityTraits = traits
                built.append(el)
                nextCache[region.id] = el
            }
            cachedAXElementsByID = nextCache
            cachedAXElements = built
            cachedAXGeneration = sceneGeneration
            return built
        }
        set {}
    }

    private var lastVirtualizedAXRange: Range<Int>?
    private var lastVirtualizedAXAnnouncementTime: CFTimeInterval = 0
    public private(set) var lastVirtualizedAXAnnouncementText: String?

    /// Announces the currently visible range of a virtualized list/table/document to iOS VoiceOver
    /// (e.g. `"Showing rows 420 to 465 of 100,000"`), debounced so 120 Hz ProMotion scrolling never floods speech.
    @discardableResult
    public func announceVirtualizedListRange(
        visibleRange: Range<Int>,
        totalCount: Int,
        itemNoun: String = "rows",
        debounceInterval: TimeInterval = 0.45,
        forceForTesting: Bool = false
    ) -> String? {
        guard totalCount > 0, !visibleRange.isEmpty else { return nil }
        guard forceForTesting || UIAccessibility.isVoiceOverRunning else { return nil }
        let clampedLo = max(0, min(totalCount - 1, visibleRange.lowerBound))
        let clampedHi = max(clampedLo + 1, min(totalCount, visibleRange.upperBound))
        let clamped = clampedLo..<clampedHi
        let now = CACurrentMediaTime()
        if !forceForTesting {
            if lastVirtualizedAXRange == clamped { return nil }
            if (now - lastVirtualizedAXAnnouncementTime) < debounceInterval { return nil }
        }
        lastVirtualizedAXRange = clamped
        lastVirtualizedAXAnnouncementTime = now
        let fmt = NumberFormatter()
        fmt.numberStyle = .decimal
        let loStr = fmt.string(from: NSNumber(value: clamped.lowerBound + 1)) ?? "\(clamped.lowerBound + 1)"
        let hiStr = fmt.string(from: NSNumber(value: clamped.upperBound)) ?? "\(clamped.upperBound)"
        let totStr = fmt.string(from: NSNumber(value: totalCount)) ?? "\(totalCount)"
        let message = "Showing \(itemNoun) \(loStr) to \(hiStr) of \(totStr)"
        lastVirtualizedAXAnnouncementText = message
        UIAccessibility.post(notification: .announcement, argument: message)
        return message
    }
}

/// Drop-in SwiftUI bridge for embedding a `ZeroKitIOSCanvasView` selectively inside an existing iOS app.
public struct ZeroKitIOSCanvasRepresentable: UIViewRepresentable {
    public let controller: ZeroKitIOSPageController
    public var isLightMode: Bool?

    public init(controller: ZeroKitIOSPageController, isLightMode: Bool? = nil) {
        self.controller = controller
        self.isLightMode = isLightMode
    }

    public func makeUIView(context: Context) -> UIView {
        do {
            let view = try ZeroKitIOSCanvasView(frame: .zero)
            view.controller = controller
            if let light = isLightMode {
                view.followSystemAppearance = false
                view.isLightMode = light
            }
            return view
        } catch {
            let label = UILabel()
            label.text = "Metal GPU unavailable: \(error.localizedDescription)"
            label.textAlignment = .center
            label.numberOfLines = 0
            label.textColor = .secondaryLabel
            return label
        }
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        guard let canvas = uiView as? ZeroKitIOSCanvasView else { return }
        canvas.controller = controller
        if let light = isLightMode {
            canvas.followSystemAppearance = false
            canvas.isLightMode = light
        } else if !canvas.followSystemAppearance {
            canvas.followSystemAppearance = true
            canvas.syncAppearanceFromTraitCollection()
        }
        canvas.requestRender()
    }
}
#endif
