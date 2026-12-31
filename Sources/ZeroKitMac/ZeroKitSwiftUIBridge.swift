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

    /// Controls whether macOS's native close/miniaturize/zoom traffic lights are visible.
    public var nativeWindowButtonsVisible: Bool = true {
        didSet {
            guard nativeWindowButtonsVisible != oldValue else { return }
            let alpha: CGFloat = nativeWindowButtonsVisible ? 1.0 : 0.0
            for btnType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                if let btn = standardWindowButton(btnType) {
                    btn.alphaValue = alpha
                    btn.isHidden = !nativeWindowButtonsVisible
                }
            }
        }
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

    /// Configures a full-bleed unified-toolbar macOS 26/27 window frame (empty `NSToolbar` with
    /// `toolbarStyle = .unified`, `showsBaselineSeparator = false`, transparent titlebar, hidden title,
    /// and `.fullSizeContentView`) while intercepting clicks/double-clicks in the top `bandHeightPt`
    /// strip whenever a Metal toolbar control or open popover/modal sits under the pointer.
    /// Native close/miniaturize/zoom traffic lights and empty drag regions continue to work natively.
    public func enableUnifiedToolbarChrome(
        bandHeightPt: CGFloat = 52,
        toolbarIdentifier: NSToolbar.Identifier = NSToolbar.Identifier("ZeroKitUnifiedToolbar")
    ) {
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
            ensureTitlebarContainerAboveContent()
        }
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

    public override func resignKey() {
        isInterceptingTitlebarPointer = false
        super.resignKey()
    }

    public override func sendEvent(_ event: NSEvent) {
        // AppKit's NSTitlebarContainerView sits above `contentView` across the top titlebar/toolbar band and
        // intercepts clicks/double-clicks on Metal top-bar controls or open popovers into a window drag/zoom.
        // Route the full mouseDown -> mouseDragged -> mouseUp lifecycle to `ZeroKitCanvasView` whenever an
        // interactive Metal control or active modal owns the titlebar point, while preserving native traffic lights.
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
