#if os(macOS)
import AppKit
import SwiftUI
import ZeroKitCore

/// Thin SwiftUI bridge allowing incremental adoption of ZeroKit inside existing SwiftUI apps
/// AND enabling side-by-side Metal vs. SwiftUI live benchmarks in the same window.
public struct ZeroKitCanvasRepresentable: NSViewRepresentable {
    public let controller: ZeroKitPageController
    public var isLightMode: Bool
    /// Optional explicit override for `ZeroKitCanvasView.managesWindowAppearance`.
    /// When `nil` (default), initializes the canvas to `false` (non-mutating for embedded SwiftUI views)
    /// and preserves any customization made inside `onCanvasReady` across subsequent SwiftUI updates.
    public var managesWindowAppearance: Bool?
    /// Optional explicit override for `ZeroKitCanvasView.isKeyboardFocusable`.
    /// When `nil` (default), preserves the canvas default (`true`) and any customization made inside `onCanvasReady`.
    public var isKeyboardFocusable: Bool?
    public var onCanvasReady: ((ZeroKitCanvasView) -> Void)?

    public init(
        controller: ZeroKitPageController,
        isLightMode: Bool = false,
        managesWindowAppearance: Bool? = nil,
        isKeyboardFocusable: Bool? = nil,
        onCanvasReady: ((ZeroKitCanvasView) -> Void)? = nil
    ) {
        self.controller = controller
        self.isLightMode = isLightMode
        self.managesWindowAppearance = managesWindowAppearance
        self.isKeyboardFocusable = isKeyboardFocusable
        self.onCanvasReady = onCanvasReady
    }

    public func makeNSView(context: Context) -> NSView {
        do {
            let view = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            // Embedded SwiftUI views should not mutate the hosting SwiftUI NSWindow by default.
            view.managesWindowAppearance = managesWindowAppearance ?? false
            if let focusable = isKeyboardFocusable {
                view.isKeyboardFocusable = focusable
            }
            view.controller = controller
            view.isLightMode = isLightMode
            onCanvasReady?(view)
            return view
        } catch {
            let fallback = NSTextField(labelWithString: "Metal GPU unavailable: \(error.localizedDescription)")
            fallback.alignment = .center
            fallback.textColor = .secondaryLabelColor
            return fallback
        }
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        guard let canvas = nsView as? ZeroKitCanvasView else { return }
        if canvas.controller !== controller {
            canvas.controller = controller
        }
        if let manages = managesWindowAppearance, canvas.managesWindowAppearance != manages {
            canvas.managesWindowAppearance = manages
        }
        if let focusable = isKeyboardFocusable, canvas.isKeyboardFocusable != focusable {
            canvas.isKeyboardFocusable = focusable
        }
        canvas.isLightMode = isLightMode
        canvas.requestRender()
    }
}

/// Minimal empty `NSToolbarDelegate` retained by `ZeroKitWindow` when unified full-bleed toolbar chrome is enabled.
private final class ZeroKitEmptyUnifiedToolbarDelegate: NSObject, NSToolbarDelegate {
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
}

/// Frameless modern macOS window hosting a single `ZeroKitCanvasView` with zero AppKit UI controls.
@MainActor
public final class ZeroKitWindow: NSWindow {
    private var unifiedToolbarDelegate: ZeroKitEmptyUnifiedToolbarDelegate?
    private var isInterceptingTitlebarPointer: Bool = false

    // MARK: - Custom Window Chrome State (Zero NSToolbar + Native WindowServer Shadow & Rim)

    /// Active custom chrome configuration (`nil` when using standard/unified toolbar AppKit chrome).
    /// Configure via `enableCustomWindowChrome(_:)` and `disableCustomWindowChrome()`.
    public private(set) var customChromeStyle: ZeroKitWindowChromeStyle? {
        didSet {
            guard customChromeStyle != oldValue else { return }
            if customChromeStyle != nil {
                installCustomChromeObserversIfNeeded()
                applyCustomWindowShape()
            } else {
                teardownCustomChrome()
            }
            requestTopCanvasRender()
        }
    }

    /// `true` when custom ZeroKit window chrome (`enableCustomWindowChrome(_:)`) is active.
    public var hasCustomWindowChrome: Bool { customChromeStyle != nil }

    /// Optional primary `ZeroKitCanvasView` hint used as a fallback if the topmost canvas cannot be discovered.
    public weak var primaryCanvasView: ZeroKitCanvasView?

    /// Live stoplight hover/press state owned by `ZeroKitWindow` in custom chrome mode so press-track-release
    /// and inactive-window hover match native macOS without injecting stoplights into the keyboard Tab loop.
    public private(set) var isStoplightGroupHovered: Bool = false
    public private(set) var trackedStoplight: ZeroKitWindowStoplightKind?
    public private(set) var isTrackedStoplightInside: Bool = false

    private weak var titlebarDragBlocker: ZeroKitTitlebarDragBlockerView?
    private weak var stoplightTrackingHost: ZeroKitStoplightHoverTrackingView?
    private weak var forwardedBlockingCanvas: ZeroKitCanvasView?
    private nonisolated(unsafe) var customChromeObservers: [NSObjectProtocol] = []
    private var suppressNativeTitlebarDoubleClick: Bool = false
    private var didPerformDragInEvent: Bool = false
    private var priorCustomChromeIsOpaque: Bool?
    private var priorCustomChromeBackgroundColor: NSColor?
    private var addedFullScreenPrimaryForCustomChrome: Bool = false

    /// Controls whether window close/miniaturize/zoom buttons (native in unified mode, or pure-Metal
    /// in custom chrome mode) are visible.
    public var nativeWindowButtonsVisible: Bool = true {
        didSet {
            guard nativeWindowButtonsVisible != oldValue else { return }
            if hasCustomWindowChrome {
                if !showsCustomStoplights {
                    trackedStoplight = nil
                    isTrackedStoplightInside = false
                }
                syncCustomStoplightTrackingHost()
                requestTopCanvasRender()
            } else {
                let alpha: CGFloat = nativeWindowButtonsVisible ? 1.0 : 0.0
                for btnType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                    if let btn = standardWindowButton(btnType) {
                        btn.alphaValue = alpha
                        btn.isHidden = !nativeWindowButtonsVisible
                    }
                }
            }
        }
    }

    /// `true` when pure-Metal custom stoplights should render and accept hits (hidden in Full Screen).
    public var showsCustomStoplights: Bool {
        guard let style = customChromeStyle else { return false }
        return style.showsCustomStoplights && nativeWindowButtonsVisible && !styleMask.contains(.fullScreen)
    }

    /// Transparent backing lock while custom window chrome is active so embedded `ZeroKitCanvasView`
    /// instances cannot paint an opaque solid background behind the continuous corner mask.
    public override var isOpaque: Bool {
        get { super.isOpaque }
        set { super.isOpaque = hasCustomWindowChrome ? false : newValue }
    }

    public override var backgroundColor: NSColor! {
        get { super.backgroundColor }
        set { super.backgroundColor = hasCustomWindowChrome ? .clear : newValue }
    }

    /// Height in points of the top titlebar/toolbar interception band when `enableUnifiedToolbarChrome` is active.
    public var unifiedToolbarBandHeightPt: CGFloat = 0
    /// `true` once `enableUnifiedToolbarChrome(bandHeightPt:)` has installed an empty unified `NSToolbar`
    /// for native macOS 26/27 window corners, shadow, and traffic-light alignment.
    public private(set) var hasUnifiedToolbarChrome: Bool = false

    public init(contentRect: NSRect, title: String) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.title = title
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = false
        self.isReleasedWhenClosed = false
        self.backgroundColor = .windowBackgroundColor
        self.minSize = NSSize(width: 600, height: 520)
        self.center()
        self.ensureTitlebarContainerAboveContent()
    }

    deinit {
        for observer in customChromeObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Enables zero-`NSToolbar` custom window chrome with configurable continuous corners and pure-Metal
    /// stoplights while retaining macOS's native active/inactive drop shadow, WindowServer specular outer
    /// rim, outside-edge perimeter resize, `Window > Move & Resize` tiling, and Full Screen menu bar reveal.
    public func enableCustomWindowChrome(_ style: ZeroKitWindowChromeStyle = .macOSUnified) {
        if hasUnifiedToolbarChrome {
            disableUnifiedToolbarChrome()
        }
        if !hasCustomWindowChrome {
            priorCustomChromeIsOpaque = super.isOpaque
            priorCustomChromeBackgroundColor = super.backgroundColor
        }
        styleMask.insert(.fullSizeContentView)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovable = true
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        if !collectionBehavior.contains(.fullScreenPrimary)
            && !collectionBehavior.contains(.fullScreenAuxiliary)
            && !collectionBehavior.contains(.fullScreenNone) {
            collectionBehavior.insert(.fullScreenPrimary)
            addedFullScreenPrimaryForCustomChrome = true
        }
        if customChromeStyle == style {
            installCustomChromeObserversIfNeeded()
            applyCustomWindowShape()
        } else {
            customChromeStyle = style
        }
    }

    /// Disables custom window chrome and restores standard AppKit titlebar controls and opaque backing.
    public func disableCustomWindowChrome() {
        customChromeStyle = nil
    }

    /// Re-applies the continuous corner mask on `contentView.layer`, native titlebar visibility,
    /// stoplight hover tracking area, and refreshes the native WindowServer drop shadow.
    public func applyCustomWindowShape() {
        guard let style = customChromeStyle else { return }
        let isFS = styleMask.contains(.fullScreen)
        let targetR: CGFloat = isFS ? 0 : style.cornerRadiusPt
        super.isOpaque = false
        super.backgroundColor = .clear
        hasShadow = true
        syncCustomNativeTitlebarVisibility()
        if let cv = contentView {
            cv.wantsLayer = true
            if let layer = cv.layer {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.cornerRadius = targetR
                layer.cornerCurve = .continuous
                layer.masksToBounds = !isFS && targetR > 0
                CATransaction.commit()
            }
        }
        syncCustomStoplightTrackingHost()
        invalidateShadow()
    }

    /// Returns the custom Metal stoplight frames in top-left window coordinates when custom stoplights
    /// are visible, or `[]` when hidden or in Full Screen.
    public func customStoplightFramesPt() -> [CGRect] {
        guard showsCustomStoplights, let style = customChromeStyle else { return [] }
        return style.stoplightFramesPt
    }

    /// Requests a redraw on the active topmost `ZeroKitCanvasView` (and `primaryCanvasView` if distinct).
    public func requestTopCanvasRender(immediateWake: Bool = true) {
        let top = activeTopCanvasView()
        top?.requestRender(immediateWake: immediateWake)
        if let primary = primaryCanvasView, primary !== top {
            primary.requestRender(immediateWake: immediateWake)
        }
    }

    private func installCustomChromeObserversIfNeeded() {
        guard customChromeObservers.isEmpty else { return }
        let nc = NotificationCenter.default
        let names: [NSNotification.Name] = [
            NSWindow.didEnterFullScreenNotification,
            NSWindow.didExitFullScreenNotification,
            NSWindow.didEndLiveResizeNotification
        ]
        for name in names {
            let obs = nc.addObserver(forName: name, object: self, queue: .main) { [weak self] notif in
                MainActor.assumeIsolated {
                    guard let self, self.hasCustomWindowChrome else { return }
                    if notif.name == NSWindow.didEndLiveResizeNotification {
                        self.invalidateShadow()
                    } else {
                        self.applyCustomWindowShape()
                        self.requestTopCanvasRender()
                    }
                }
            }
            customChromeObservers.append(obs)
        }
    }

    private func teardownCustomChrome() {
        for observer in customChromeObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        customChromeObservers.removeAll()
        titlebarDragBlocker?.removeFromSuperview()
        titlebarDragBlocker = nil
        stoplightTrackingHost?.removeFromSuperview()
        stoplightTrackingHost = nil
        isStoplightGroupHovered = false
        trackedStoplight = nil
        isTrackedStoplightInside = false
        forwardedBlockingCanvas = nil
        if addedFullScreenPrimaryForCustomChrome {
            collectionBehavior.remove(.fullScreenPrimary)
            addedFullScreenPrimaryForCustomChrome = false
        }
        if let cv = contentView, let layer = cv.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.cornerRadius = 0
            layer.masksToBounds = false
            CATransaction.commit()
        }
        let alpha: CGFloat = nativeWindowButtonsVisible ? 1.0 : 0.0
        for btnType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            if let btn = standardWindowButton(btnType) {
                btn.alphaValue = alpha
                btn.isHidden = !nativeWindowButtonsVisible
            }
        }
        super.isOpaque = priorCustomChromeIsOpaque ?? true
        super.backgroundColor = priorCustomChromeBackgroundColor ?? .windowBackgroundColor
        priorCustomChromeIsOpaque = nil
        priorCustomChromeBackgroundColor = nil
        ensureTitlebarContainerAboveContent()
        invalidateShadow()
    }

    private func syncCustomNativeTitlebarVisibility() {
        guard hasCustomWindowChrome else { return }
        let shouldHideNative = !styleMask.contains(.fullScreen)
        for btn: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            if let control = standardWindowButton(btn) {
                if control.isHidden != shouldHideNative {
                    control.isHidden = shouldHideNative
                }
                if !shouldHideNative && control.alphaValue < 0.99 {
                    control.alphaValue = 1.0
                }
            }
        }
        guard let tbView = standardWindowButton(.closeButton)?.superview,
              tbView !== contentView,
              tbView !== contentView?.superview,
              tbView.superview != nil else { return }

        if shouldHideNative {
            let blocker: ZeroKitTitlebarDragBlockerView
            if let existing = titlebarDragBlocker, existing.superview === tbView {
                blocker = existing
            } else {
                titlebarDragBlocker?.removeFromSuperview()
                let created = ZeroKitTitlebarDragBlockerView(frame: tbView.bounds)
                created.autoresizingMask = [.width, .height]
                tbView.addSubview(created)
                titlebarDragBlocker = created
                blocker = created
            }
            if blocker.frame != tbView.bounds {
                blocker.frame = tbView.bounds
            }
            if blocker.isHidden {
                blocker.isHidden = false
            }
        } else {
            titlebarDragBlocker?.isHidden = true
        }
    }

    private func syncCustomStoplightTrackingHost() {
        guard let cv = contentView, let style = customChromeStyle, showsCustomStoplights else {
            if isStoplightGroupHovered { isStoplightGroupHovered = false }
            if trackedStoplight != nil {
                trackedStoplight = nil
                isTrackedStoplightInside = false
            }
            stoplightTrackingHost?.removeFromSuperview()
            stoplightTrackingHost = nil
            return
        }
        let host: ZeroKitStoplightHoverTrackingView
        if let existing = stoplightTrackingHost, existing.superview === cv {
            host = existing
        } else {
            stoplightTrackingHost?.removeFromSuperview()
            let created = ZeroKitStoplightHoverTrackingView(frame: .zero)
            created.autoresizingMask = cv.isFlipped ? [.maxXMargin, .maxYMargin] : [.maxXMargin, .minYMargin]
            created.onHoverChanged = { [weak self] inside in
                guard let self else { return }
                if self.isStoplightGroupHovered != inside {
                    self.isStoplightGroupHovered = inside
                    self.requestTopCanvasRender()
                }
            }
            cv.addSubview(created)
            stoplightTrackingHost = created
            host = created
        }
        let groupTopLeft = style.stoplightGroupRectPt
        let frameInCV: NSRect = cv.isFlipped
            ? groupTopLeft
            : NSRect(
                x: groupTopLeft.minX,
                y: cv.bounds.height - groupTopLeft.maxY,
                width: groupTopLeft.width,
                height: groupTopLeft.height
            )
        if host.frame != frameInCV {
            host.frame = frameInCV
        }
    }

    private func activeTopCanvasView() -> ZeroKitCanvasView? {
        if let topmost = Self.findTopmostCanvasView(in: contentView) {
            return topmost
        }
        if let primary = primaryCanvasView, primary.window === self, !primary.isHiddenOrHasHiddenAncestor {
            return primary
        }
        return nil
    }

    /// Finds the frontmost visible `ZeroKitCanvasView` whose bounds contain `windowPt`
    /// (and whose controller accepts hit-testing at that point), falling back to `activeTopCanvasView()`.
    private func canvasView(atWindowPoint windowPt: NSPoint) -> ZeroKitCanvasView? {
        if let containing = Self.findTopmostCanvasView(in: contentView, containingWindowPoint: windowPt) {
            return containing
        }
        return activeTopCanvasView()
    }

    /// Returns the frontmost visible `ZeroKitCanvasView` currently owning the window via an open
    /// modal, popover, or context menu, if any.
    internal func blockingModalOrContextMenuCanvas() -> ZeroKitCanvasView? {
        Self.findBlockingModalOrContextMenuCanvas(in: contentView)
    }

    /// Returns `true` when any visible `ZeroKitCanvasView` currently owns the window via an open
    /// modal, popover, or context menu (so custom window stoplights must yield to modal/menu dismissal).
    internal func hasBlockingModalOrContextMenu() -> Bool {
        blockingModalOrContextMenuCanvas() != nil
    }

    private static func actionID(for kind: ZeroKitWindowStoplightKind) -> String {
        switch kind {
        case .close: return ZeroKitWindowStoplights.closeActionID
        case .minimize: return ZeroKitWindowStoplights.minimizeActionID
        case .zoom: return ZeroKitWindowStoplights.zoomActionID
        }
    }

    /// Hit-tests `contentView` using coordinates properly converted into `contentView.superview`'s
    /// coordinate space (required by `NSView.hitTest(_:)` so flipped content views aren't Y-mirrored).
    private func hitTestContentView(atWindowPoint windowPt: NSPoint) -> NSView? {
        guard let root = contentView else { return nil }
        let ptInSuperview = root.superview?.convert(windowPt, from: nil) ?? windowPt
        return root.hitTest(ptInSuperview)
    }

    /// Verifies that `canvas` is frontmost & unoccluded at `windowPt`, and that its current `lastScene`
    /// contains a visible, unclipped, enabled stoplight `HitRegion` for `actionID` without any higher-zOrder
    /// visible region (interactive or non-interactive) sitting on top of it.
    internal func canActivateRenderedStoplight(
        actionID targetAction: String,
        in canvas: ZeroKitCanvasView,
        atWindowPoint windowPt: NSPoint
    ) -> Bool {
        guard showsCustomStoplights,
              !canvas.isHiddenOrHasHiddenAncestor,
              canvas.window === self,
              let hitView = hitTestContentView(atWindowPoint: windowPt),
              hitView === canvas,
              let scene = canvas.lastScene else { return false }
        let localPt = canvas.convert(windowPt, from: nil)
        guard let region = scene.hitRegions.last(where: { r in
            guard r.actionID == targetAction, r.isEnabled, r.rawBodyScale > 0.001 else { return false }
            let visibleRect = r.clipRectPt.map { r.screenBoundingRectPt.intersection($0) } ?? r.screenBoundingRectPt
            return !visibleRect.isNull && visibleRect.width > 0 && visibleRect.height > 0 && visibleRect.contains(localPt)
        }) else { return false }
        let occludedByHigherRegion = scene.hitRegions.contains { other in
            guard other.zOrder > region.zOrder, other.rawBodyScale > 0.001 else { return false }
            let otherVis = other.clipRectPt.map { other.screenBoundingRectPt.intersection($0) } ?? other.screenBoundingRectPt
            return !otherVis.isNull && otherVis.width > 0 && otherVis.height > 0 && otherVis.contains(localPt)
        }
        if occludedByHigherRegion {
            return false
        }
        return true
    }

    /// Verifies that the frontmost unoccluded `ZeroKitCanvasView` at `windowPt` actually rendered the
    /// matching visible, unclipped, enabled stoplight `HitRegion` in its current `lastScene`.
    private func hasRenderedStoplight(_ kind: ZeroKitWindowStoplightKind, atWindowPoint windowPt: NSPoint) -> Bool {
        guard let cv = hitTestContentView(atWindowPoint: windowPt) as? ZeroKitCanvasView else { return false }
        return canActivateRenderedStoplight(actionID: Self.actionID(for: kind), in: cv, atWindowPoint: windowPt)
    }

    private static func findBlockingModalOrContextMenuCanvas(in view: NSView?) -> ZeroKitCanvasView? {
        guard let view, !view.isHidden else { return nil }
        for sub in view.subviews.reversed() {
            if let found = findBlockingModalOrContextMenuCanvas(in: sub) { return found }
        }
        if let cv = view as? ZeroKitCanvasView,
           cv.controller?.modalMinZOrder != nil
            || cv.controller?.isModalOverlayOpen == true
            || cv.hasActiveContextMenuBlocking {
            return cv
        }
        return nil
    }

    private func topLeftWindowPoint(from eventLocationInWindow: NSPoint) -> CGPoint {
        CGPoint(x: eventLocationInWindow.x, y: frame.height - eventLocationInWindow.y)
    }

    private func customStoplight(atTopLeftPoint pt: CGPoint) -> ZeroKitWindowStoplightKind? {
        guard showsCustomStoplights, let style = customChromeStyle else { return nil }
        let frames = style.stoplightFramesPt
        for kind in ZeroKitWindowStoplightKind.allCases where frames[kind.rawValue].contains(pt) {
            switch kind {
            case .close where !styleMask.contains(.closable): continue
            case .minimize where !styleMask.contains(.miniaturizable): continue
            case .zoom where !styleMask.contains(.resizable) && !collectionBehavior.contains(.fullScreenPrimary): continue
            default: return kind
            }
        }
        return nil
    }

    private func activateCustomStoplight(_ kind: ZeroKitWindowStoplightKind, modifiers: NSEvent.ModifierFlags) {
        let actionID: String
        switch kind {
        case .close: actionID = ZeroKitWindowStoplights.closeActionID
        case .minimize: actionID = ZeroKitWindowStoplights.minimizeActionID
        case .zoom: actionID = ZeroKitWindowStoplights.zoomActionID
        }
        var mods: KeyModifiers = []
        if modifiers.contains(.option) { mods.insert(.option) }
        if modifiers.contains(.shift) { mods.insert(.shift) }
        if modifiers.contains(.command) { mods.insert(.command) }
        if modifiers.contains(.control) { mods.insert(.control) }
        _ = ZeroKitWindowStoplights.handleAction(actionID, window: self, modifiers: mods)
    }

    /// Configures a full-bleed unified-toolbar macOS 26/27 window frame (empty `NSToolbar` with
    /// `toolbarStyle = .unified`, `showsBaselineSeparator = false`, transparent titlebar, hidden title,
    /// and `.fullSizeContentView`) while intercepting clicks/double-clicks in the top `bandHeightPt`
    /// strip whenever a Metal toolbar control or open popover/modal sits under the pointer.
    /// Native close/miniaturize/zoom traffic lights and empty drag regions continue to work natively.
    public func enableUnifiedToolbarChrome(
        bandHeightPt: CGFloat = 52,
        toolbarIdentifier: NSToolbar.Identifier = NSToolbar.Identifier("ZeroKitUnifiedToolbar")
    ) {
        if hasCustomWindowChrome {
            disableCustomWindowChrome()
        }
        styleMask.insert(.fullSizeContentView)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        if #available(macOS 11.0, *) {
            toolbarStyle = .unified
        }
        let delegate = unifiedToolbarDelegate ?? ZeroKitEmptyUnifiedToolbarDelegate()
        unifiedToolbarDelegate = delegate
        let tb = NSToolbar(identifier: toolbarIdentifier)
        tb.delegate = delegate
        tb.displayMode = .iconOnly
        tb.showsBaselineSeparator = false
        toolbar = tb
        unifiedToolbarBandHeightPt = max(28, bandHeightPt)
        hasUnifiedToolbarChrome = true
        ensureTitlebarContainerAboveContent()
    }

    public override var contentView: NSView? {
        didSet {
            if hasCustomWindowChrome {
                if oldValue !== contentView {
                    trackedStoplight = nil
                    isTrackedStoplightInside = false
                }
                if let old = oldValue, old !== contentView, let oldLayer = old.layer {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    oldLayer.cornerRadius = 0
                    oldLayer.masksToBounds = false
                    CATransaction.commit()
                }
                applyCustomWindowShape()
            } else {
                ensureTitlebarContainerAboveContent()
            }
        }
    }

    public override func layoutIfNeeded() {
        super.layoutIfNeeded()
        if hasCustomWindowChrome {
            syncCustomNativeTitlebarVisibility()
        }
    }

    public override func performZoom(_ sender: Any?) {
        if suppressNativeTitlebarDoubleClick { return }
        super.performZoom(sender)
    }

    public override func zoom(_ sender: Any?) {
        if suppressNativeTitlebarDoubleClick { return }
        super.zoom(sender)
    }

    public override func performMiniaturize(_ sender: Any?) {
        if suppressNativeTitlebarDoubleClick { return }
        super.performMiniaturize(sender)
    }

    public override func miniaturize(_ sender: Any?) {
        if suppressNativeTitlebarDoubleClick { return }
        super.miniaturize(sender)
    }

    public override func deminiaturize(_ sender: Any?) {
        super.deminiaturize(sender)
        if hasCustomWindowChrome {
            applyCustomWindowShape()
        }
    }

    public override func performDrag(with event: NSEvent) {
        didPerformDragInEvent = true
        super.performDrag(with: event)
    }

    /// Keeps AppKit's `NSTitlebarContainerView` both frontmost in `NSThemeFrame.subviews` (for mouse
    /// hit-testing of native traffic lights) and composited above full-bleed `CAMetalLayer` content views
    /// (so native close/miniaturize/zoom traffic lights never clip or flicker during live resize).
    private func ensureTitlebarContainerAboveContent() {
        guard let titlebarContainer = standardWindowButton(.closeButton)?.superview?.superview else { return }
        if let themeFrame = titlebarContainer.superview, themeFrame.subviews.last !== titlebarContainer {
            themeFrame.addSubview(titlebarContainer, positioned: .above, relativeTo: nil)
        }
        titlebarContainer.wantsLayer = true
        if (titlebarContainer.layer?.zPosition ?? 0) < 100 {
            titlebarContainer.layer?.zPosition = 100
        }
    }

    /// Removes the empty unified `NSToolbar` installed by `enableUnifiedToolbarChrome`.
    public func disableUnifiedToolbarChrome() {
        toolbar = nil
        unifiedToolbarDelegate = nil
        unifiedToolbarBandHeightPt = 0
        hasUnifiedToolbarChrome = false
        isInterceptingTitlebarPointer = false
    }

    /// Pure routing predicate deciding whether `ZeroKitWindow.sendEvent` should intercept a `.leftMouseDown`
    /// inside the top titlebar band and forward it directly to `ZeroKitCanvasView` instead of letting
    /// AppKit's `NSTitlebarContainerView` swallow the click/double-click into a window drag or zoom.
    public static func shouldInterceptTitlebarMouseDown(
        at pointPt: CGPoint,
        bandHeightPt: CGFloat,
        scene: RenderScene?,
        activeModalMinZOrder: Int?,
        nativeButtonsVisible: Bool,
        stoplightFramesPt: [CGRect],
        isWindowDragRegion: Bool
    ) -> Bool {
        guard bandHeightPt > 0, pointPt.y >= 0, pointPt.y <= bandHeightPt else { return false }
        // Never steal clicks intended for visible native close/miniaturize/zoom traffic lights
        // unless an active modal/popover is covering the window.
        if nativeButtonsVisible && activeModalMinZOrder == nil {
            for frame in stoplightFramesPt where frame.insetBy(dx: -2, dy: -2).contains(pointPt) {
                return false
            }
        }
        // Any open modal, sheet, context menu, or popover owns the entire window including the titlebar band
        // (clicking titlebar whitespace dismisses the popover instead of dragging/zooming the window!).
        if activeModalMinZOrder != nil {
            return true
        }
        // Interactive Metal control inside the titlebar/toolbar band (tabs, buttons, search pills, etc.)
        if let hit = scene?.hitTest(pointPt: pointPt, minZOrder: nil),
           hit.isInteractive,
           hit.role != .group {
            return true
        }
        // Controller explicitly marked this titlebar point non-draggable (e.g. disabled control or titlebar shield)
        if !isWindowDragRegion {
            return true
        }
        return false
    }

    public override func becomeKey() {
        super.becomeKey()
        if hasCustomWindowChrome { requestTopCanvasRender() }
    }

    public override func resignKey() {
        isInterceptingTitlebarPointer = false
        forwardedBlockingCanvas = nil
        if trackedStoplight != nil {
            trackedStoplight = nil
            isTrackedStoplightInside = false
        }
        super.resignKey()
        if hasCustomWindowChrome { requestTopCanvasRender() }
    }

    public override func becomeMain() {
        super.becomeMain()
        if hasCustomWindowChrome { requestTopCanvasRender() }
    }

    public override func resignMain() {
        super.resignMain()
        if hasCustomWindowChrome { requestTopCanvasRender() }
    }

    public override func sendEvent(_ event: NSEvent) {
        // Custom ZeroKit window chrome path (zero NSToolbar + pure-Metal stoplights + native shadow & rim).
        if let style = customChromeStyle {
            if let fwd = forwardedBlockingCanvas {
                switch event.type {
                case .leftMouseDragged:
                    fwd.mouseDragged(with: event)
                    return
                case .leftMouseUp:
                    forwardedBlockingCanvas = nil
                    fwd.mouseUp(with: event)
                    return
                case .leftMouseDown:
                    forwardedBlockingCanvas = nil
                default:
                    break
                }
            }

            if let tracked = trackedStoplight {
                if !showsCustomStoplights || hasBlockingModalOrContextMenu() {
                    trackedStoplight = nil
                    isTrackedStoplightInside = false
                    requestTopCanvasRender()
                } else {
                    let pt = topLeftWindowPoint(from: event.locationInWindow)
                    let frames = style.stoplightFramesPt
                    switch event.type {
                    case .leftMouseDragged:
                        let inside = frames[tracked.rawValue].contains(pt)
                        if inside != isTrackedStoplightInside {
                            isTrackedStoplightInside = inside
                            requestTopCanvasRender()
                        }
                        return
                    case .leftMouseUp:
                        let inside = frames[tracked.rawValue].contains(pt)
                        let stillValid = showsCustomStoplights
                            && !hasBlockingModalOrContextMenu()
                            && customStoplight(atTopLeftPoint: pt) == tracked
                            && hasRenderedStoplight(tracked, atWindowPoint: event.locationInWindow)
                        trackedStoplight = nil
                        isTrackedStoplightInside = false
                        requestTopCanvasRender()
                        if inside && stillValid {
                            activateCustomStoplight(tracked, modifiers: event.modifierFlags)
                        }
                        return
                    default:
                        break
                    }
                }
            }

            switch event.type {
            case .flagsChanged:
                requestTopCanvasRender()

            case .leftMouseDown:
                // Cross-canvas modal/menu ownership: if a sibling ZeroKitCanvasView owns a modal or context
                // menu and this click targets a different view, dismiss the context menu or forward the full
                // mouseDown -> mouseDragged -> mouseUp lifecycle to the blocking canvas (or consume it) so
                // an underlying sibling canvas cannot start a drag or fire controls behind the modal.
                if let blockingCanvas = blockingModalOrContextMenuCanvas() {
                    let hitView = hitTestContentView(atWindowPoint: event.locationInWindow)
                    let targetsBlocking = hitView.map { $0 === blockingCanvas || $0.isDescendant(of: blockingCanvas) } ?? false
                    if !targetsBlocking {
                        if blockingCanvas.hasActiveContextMenuBlocking {
                            blockingCanvas.dismissContextMenu()
                        } else {
                            let localPt = blockingCanvas.convert(event.locationInWindow, from: nil)
                            if blockingCanvas.bounds.contains(localPt) {
                                forwardedBlockingCanvas = blockingCanvas
                                blockingCanvas.mouseDown(with: event)
                            }
                        }
                        return
                    }
                }

                let topLeftPt = topLeftWindowPoint(from: event.locationInWindow)
                if !hasBlockingModalOrContextMenu(),
                   let kind = customStoplight(atTopLeftPoint: topLeftPt),
                   hasRenderedStoplight(kind, atWindowPoint: event.locationInWindow) {
                    trackedStoplight = kind
                    isTrackedStoplightInside = true
                    isStoplightGroupHovered = true
                    requestTopCanvasRender()
                    return
                }

                // Inactive click in the custom top bar: let AppKit natively activate & focus the window first.
                // Empty titlebar drag regions accept first mouse via `ZeroKitCanvasView.acceptsFirstMouse(for:)`
                // (with fallback to `performDrag` if a non-ZeroKit view sits on top); inactive toolbar buttons
                // briefly guard `isMovable = false` around `super.sendEvent` so `NSThemeFrame` never moves the window.
                if !isKeyWindow, event.clickCount == 1, topLeftPt.y >= 0, topLeftPt.y <= style.topBarHeightPt,
                   let cv = canvasView(atWindowPoint: event.locationInWindow) {
                    let pt = cv.convert(event.locationInWindow, from: nil)
                    let hitsInteractiveControl: Bool = {
                        guard let hit = cv.lastScene?.hitTest(pointPt: pt, minZOrder: cv.activeModalMinZOrder) else {
                            return false
                        }
                        return hit.isInteractive && hit.role != .group
                    }()
                    let isDragRegion = !hasBlockingModalOrContextMenu()
                        && !hitsInteractiveControl
                        && !ZeroKitWindowStoplights.containsGroup(pointPt: topLeftPt, window: self)
                        && (cv.controller?.isWindowDragRegion(pointPt: pt) ?? false)
                    if isDragRegion {
                        let originBefore = frame.origin
                        didPerformDragInEvent = false
                        super.sendEvent(event)
                        if !didPerformDragInEvent && frame.origin == originBefore && (NSEvent.pressedMouseButtons & 1) != 0 {
                            performDrag(with: event)
                        }
                        return
                    } else {
                        let prevMovable = isMovable
                        isMovable = false
                        defer { isMovable = prevMovable }
                        super.sendEvent(event)
                        return
                    }
                }

            case .leftMouseUp where event.clickCount >= 2 && !styleMask.contains(.fullScreen):
                suppressNativeTitlebarDoubleClick = true
                defer { suppressNativeTitlebarDoubleClick = false }
                super.sendEvent(event)
                return

            default:
                break
            }

            super.sendEvent(event)
            return
        }

        // Legacy unified-toolbar interception path (NSToolbar + native traffic lights).
        if let cv = Self.findCanvasView(in: contentView) {
            if isInterceptingTitlebarPointer || cv.isTrackingButton {
                if event.type == .leftMouseDragged {
                    cv.mouseDragged(with: event)
                    return
                } else if event.type == .leftMouseUp {
                    isInterceptingTitlebarPointer = false
                    cv.mouseUp(with: event)
                    return
                }
            }
            if event.type == .leftMouseDown {
                // Always clear any stale capture before evaluating a fresh mouse-down.
                isInterceptingTitlebarPointer = false
                let effectiveBandH: CGFloat = hasUnifiedToolbarChrome
                    ? max(unifiedToolbarBandHeightPt, 28)
                    : (nativeWindowButtonsVisible == false ? 44 : 0)
                if effectiveBandH > 0 {
                    let pt = cv.convert(event.locationInWindow, from: nil)
                    let nativeButtonsVisible = nativeWindowButtonsVisible
                    let stoplights = nativeButtonsVisible ? nativeStoplightFrames(in: cv) : []
                    let isDrag = cv.controller?.isWindowDragRegion(pointPt: pt) ?? true
                    if Self.shouldInterceptTitlebarMouseDown(
                        at: pt,
                        bandHeightPt: effectiveBandH,
                        scene: cv.lastScene,
                        activeModalMinZOrder: cv.activeModalMinZOrder,
                        nativeButtonsVisible: nativeButtonsVisible,
                        stoplightFramesPt: stoplights,
                        isWindowDragRegion: isDrag
                    ) {
                        isInterceptingTitlebarPointer = true
                        cv.mouseDown(with: event)
                        return
                    }
                }
            }
        }
        super.sendEvent(event)
    }

    private static func findTopmostCanvasView(in view: NSView?) -> ZeroKitCanvasView? {
        guard let view, !view.isHidden else { return nil }
        for sub in view.subviews.reversed() {
            if let found = findTopmostCanvasView(in: sub) { return found }
        }
        return view as? ZeroKitCanvasView
    }

    private static func findTopmostCanvasView(in view: NSView?, containingWindowPoint windowPt: NSPoint) -> ZeroKitCanvasView? {
        guard let view, !view.isHidden else { return nil }
        for sub in view.subviews.reversed() {
            if let found = findTopmostCanvasView(in: sub, containingWindowPoint: windowPt) { return found }
        }
        if let cv = view as? ZeroKitCanvasView {
            let localPt = cv.convert(windowPt, from: nil)
            if cv.bounds.contains(localPt), (cv.controller?.hitTestContains(pointPt: localPt) ?? true) {
                return cv
            }
        }
        return nil
    }

    private static func findCanvasView(in view: NSView?) -> ZeroKitCanvasView? {
        guard let view else { return nil }
        if let cv = view as? ZeroKitCanvasView { return cv }
        for sub in view.subviews {
            if let found = findCanvasView(in: sub) { return found }
        }
        return nil
    }

    /// Exact live frames of macOS's native close/miniaturize/zoom buttons converted into `view`'s coordinate space,
    /// so custom Metal traffic lights can align to 0.0 px with native macOS chrome.
    /// Computes each button's top-anchored Y offset directly from its titlebar superview when `view` is flipped
    /// and aligned to the window's top edge, avoiding mid-resize jumps before `NSThemeFrame` repositions
    /// `NSTitlebarContainerView`.
    public func nativeStoplightFrames(in view: NSView) -> [CGRect] {
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        var result: [CGRect] = []
        result.reserveCapacity(3)
        let viewTopInWin = view.isFlipped
            ? view.convert(CGPoint.zero, to: nil).y
            : view.convert(CGPoint(x: 0, y: view.bounds.maxY), to: nil).y
        let rawTopGap = frame.height - viewTopInWin
        let useTopAnchoredY = view.isFlipped
            && abs(view.bounds.origin.y) < 0.01
            && !styleMask.contains(.fullScreen)
            && rawTopGap >= -1.5 && rawTopGap <= 1.5
        for t in types {
            if let btn = standardWindowButton(t), let sup = btn.superview {
                var converted = view.convert(btn.frame, from: sup)
                if useTopAnchoredY && sup.bounds.height > 0 {
                    let topInsetInTitlebar = sup.isFlipped
                        ? btn.frame.minY
                        : (sup.bounds.height - btn.frame.maxY)
                    converted.origin.y = topInsetInTitlebar - rawTopGap
                }
                result.append(converted)
            }
        }
        return result
    }
}
#endif
