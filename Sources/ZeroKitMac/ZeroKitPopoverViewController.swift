#if os(macOS)
import AppKit
import Foundation
import ZeroKitCore

/// Reusable pure-AppKit + ZeroKit `NSViewController` host for `NSPopover`, menu bar panels, and floating sheets.
///
/// Solves the 3 recurring popover integration pitfalls automatically:
/// 1. Configures `ZeroKitCanvasView` with `.transparentOverlay` (or custom `behindWindowMode`).
/// 2. Optionally makes `canvasView` first responder in `viewDidAppear()` (`autoBecomeFirstResponder = true`)
///    so keyboard `Tab` navigation, Escape dismiss, and default-action Return work immediately on open.
/// 3. Provides coalesced, re-entrancy-safe `updatePreferredContentSize(_:)` / `updatePreferredHeight(_:)`
///    that preserves live external width changes, optionally syncs `hostingPopover?.contentSize`, and invokes
///    `onPreferredContentSizeChanged` + `onRequestDismiss`.
@MainActor
open class ZeroKitPopoverViewController: NSViewController {
    public let pageController: any ZeroKitPageController
    public private(set) var canvasView: ZeroKitCanvasView?

    /// When `true` (default), promotes `canvasView` to first responder in `viewDidAppear()` if `isKeyboardFocusable` is `true`.
    public var autoBecomeFirstResponder: Bool = true

    private var hasExplicitManagesWindowAppearance: Bool = false
    private var hasExplicitIsKeyboardFocusable: Bool = false
    private var isSyncingFromCanvasFactory: Bool = false

    /// Controls whether the hosted `ZeroKitCanvasView` updates its owning window's opacity/background (defaults to `true` for standalone popovers).
    /// When using a custom `canvasFactory`, the factory's setting is preserved unless this property is explicitly set.
    public var managesWindowAppearance: Bool = true {
        didSet {
            if !isSyncingFromCanvasFactory {
                hasExplicitManagesWindowAppearance = true
            }
            canvasView?.managesWindowAppearance = managesWindowAppearance
        }
    }

    /// Controls whether the hosted `ZeroKitCanvasView` accepts first responder / Tab focus (defaults to `true`).
    /// When using a custom `canvasFactory`, the factory's setting is preserved unless this property is explicitly set.
    public var isKeyboardFocusable: Bool = true {
        didSet {
            if !isSyncingFromCanvasFactory {
                hasExplicitIsKeyboardFocusable = true
            }
            canvasView?.isKeyboardFocusable = isKeyboardFocusable
        }
    }

    /// Behind-window translucency mode applied to the hosted `ZeroKitCanvasView` (defaults to `.transparentOverlay`).
    public var behindWindowMode: ZeroKitBehindWindowMode

    /// Minimum allowed dynamic height in points when calling `updatePreferredContentSize` / `updatePreferredHeight`.
    public var minContentHeightPt: CGFloat = 24

    /// Maximum allowed dynamic height in points when calling `updatePreferredContentSize` / `updatePreferredHeight`.
    public var maxContentHeightPt: CGFloat = 1200

    /// Optional weak reference to the owning `NSPopover` so `contentSize` stays locked in sync when height changes.
    public weak var hostingPopover: NSPopover?

    /// Optional WindowServer Gaussian blur view mounted directly behind `canvasView`.
    /// When supplied, `loadView()` hosts `[backdropBlurView, canvasView]` inside a container view and automatically
    /// forwards `backdropBlurView`'s `tracksLuma` readings into `canvasView.setExternalBehindWindowLuma(...)`.
    public let backdropBlurView: ZeroKitBackdropBlurView?

    /// Optional callback invoked whenever a new `preferredContentSize` is committed.
    public var onPreferredContentSizeChanged: ((NSSize) -> Void)?

    /// Optional callback invoked when `requestDismiss()` is called (e.g. close the owning `NSPopover`).
    public var onRequestDismiss: (() -> Void)?

    /// Optional shared GPU pool (`CompositorSharedResources`) so popovers reuse the main window's `GlyphAtlas`, PSOs, and `TexturePool`.
    public let sharedPool: CompositorSharedResources?

    /// Optional factory to supply a custom-configured `ZeroKitCanvasView` (e.g. with domain shaders / `CompositorRenderHooks`).
    private let canvasFactory: ((NSRect) throws -> ZeroKitCanvasView)?

    private var pendingSizePt: NSSize?
    private var hasPendingDeferredCommit: Bool = false

    public init(
        controller: any ZeroKitPageController,
        initialSize: NSSize,
        autoBecomeFirstResponder: Bool = true,
        behindWindowMode: ZeroKitBehindWindowMode = .transparentOverlay,
        hostingPopover: NSPopover? = nil,
        backdropBlurView: ZeroKitBackdropBlurView? = nil,
        sharedPool: CompositorSharedResources? = nil,
        canvasFactory: ((NSRect) throws -> ZeroKitCanvasView)? = nil,
        onPreferredContentSizeChanged: ((NSSize) -> Void)? = nil,
        onRequestDismiss: (() -> Void)? = nil
    ) {
        self.pageController = controller
        self.autoBecomeFirstResponder = autoBecomeFirstResponder
        self.behindWindowMode = behindWindowMode
        self.hostingPopover = hostingPopover
        self.backdropBlurView = backdropBlurView
        self.sharedPool = sharedPool
        self.canvasFactory = canvasFactory
        self.onPreferredContentSizeChanged = onPreferredContentSizeChanged
        self.onRequestDismiss = onRequestDismiss
        let safeW = initialSize.width.isFinite ? max(1, initialSize.width) : 320
        let safeH = initialSize.height.isFinite ? max(1, initialSize.height) : 180
        let clamped = NSSize(width: safeW, height: safeH)
        super.init(nibName: nil, bundle: nil)
        self.preferredContentSize = clamped
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported for ZeroKitPopoverViewController")
    }

    open override func loadView() {
        let size = preferredContentSize
        let frame = NSRect(origin: .zero, size: size)
        let cv: ZeroKitCanvasView
        do {
            if let factory = canvasFactory {
                cv = try factory(frame)
            } else {
                cv = try ZeroKitCanvasView(frame: frame, sharedPool: sharedPool)
            }
        } catch {
            // Graceful fallback view if Metal device is unavailable in a headless CI environment.
            let fallback = NSView(frame: frame)
            fallback.autoresizingMask = [.width, .height]
            self.view = fallback
            return
        }
        let usedFactory = (canvasFactory != nil)
        isSyncingFromCanvasFactory = true
        if !usedFactory || hasExplicitManagesWindowAppearance {
            cv.managesWindowAppearance = managesWindowAppearance
        } else {
            managesWindowAppearance = cv.managesWindowAppearance
        }
        if !usedFactory || hasExplicitIsKeyboardFocusable {
            cv.isKeyboardFocusable = isKeyboardFocusable
        } else {
            isKeyboardFocusable = cv.isKeyboardFocusable
        }
        isSyncingFromCanvasFactory = false
        cv.behindWindowMode = behindWindowMode
        cv.frame = frame
        cv.autoresizingMask = [.width, .height]
        cv.controller = pageController
        self.canvasView = cv

        if let blurView = backdropBlurView {
            let container = NSView(frame: frame)
            container.autoresizingMask = [.width, .height]
            blurView.frame = frame
            blurView.autoresizingMask = [.width, .height]
            container.addSubview(blurView)
            container.addSubview(cv)

            // Forward live behind-window luminance readings and clear events from blurView into canvasView
            // while preserving any caller-supplied `onLumaChanged` / `onLumaCleared` callbacks.
            let existingHandler = blurView.onLumaChanged
            blurView.onLumaChanged = { [weak cv] luma, isLight in
                cv?.setExternalBehindWindowLuma(luma, isLightBackdrop: isLight)
                existingHandler?(luma, isLight)
            }
            let existingCleared = blurView.onLumaCleared
            blurView.onLumaCleared = { [weak cv] in
                cv?.setExternalBehindWindowLuma(nil)
                existingCleared?()
            }
            if let existingLuma = blurView.currentLuma, let existingLight = blurView.isLightBackdrop {
                cv.setExternalBehindWindowLuma(existingLuma, isLightBackdrop: existingLight)
            }
            self.view = container
        } else {
            self.view = cv
        }
    }

    open override func viewDidAppear() {
        super.viewDidAppear()
        if let cv = canvasView {
            if autoBecomeFirstResponder && cv.isKeyboardFocusable {
                view.window?.makeFirstResponder(cv)
            }
            cv.requestRender(immediateWake: true)
        }
    }

    private func applyCommittedSize(_ size: NSSize) {
        self.preferredContentSize = size
        if let popover = hostingPopover {
            popover.contentSize = size
        } else if isViewLoaded && view.window == nil {
            view.setFrameSize(size)
        }
        onPreferredContentSizeChanged?(size)
    }

    /// Updates `preferredContentSize` cleanly from `buildScene(...)` or state changes with finite clamping,
    /// anti-thrash hysteresis (`> 0.5pt`), and coalesced async main-queue commit by default so mutating
    /// AppKit popover layout never re-enters a live Metal draw pass.
    public func updatePreferredContentSize(_ size: NSSize, deferToNextRunLoop: Bool = true) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        let minH = minContentHeightPt.isFinite ? max(1, minContentHeightPt) : 24
        let maxH = maxContentHeightPt.isFinite ? max(minH, maxContentHeightPt) : 1200
        let clamped = NSSize(
            width: ceil(max(1, size.width)),
            height: ceil(max(minH, min(maxH, size.height)))
        )
        let reference = pendingSizePt ?? preferredContentSize
        guard abs(clamped.width - reference.width) > 0.5 ||
              abs(clamped.height - reference.height) > 0.5 else {
            return
        }
        if deferToNextRunLoop {
            pendingSizePt = clamped
            guard !hasPendingDeferredCommit else { return }
            hasPendingDeferredCommit = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasPendingDeferredCommit = false
                if let target = self.pendingSizePt {
                    self.pendingSizePt = nil
                    self.applyCommittedSize(target)
                }
            }
        } else {
            pendingSizePt = nil
            applyCommittedSize(clamped)
        }
    }

    /// Convenience height-only sync preserving the live `preferredContentSize.width` (or any pending width update).
    public func updatePreferredHeight(_ heightPt: CGFloat, deferToNextRunLoop: Bool = true) {
        let liveWidth = (pendingSizePt ?? preferredContentSize).width
        let width = (liveWidth.isFinite && liveWidth > 0) ? liveWidth : 320
        updatePreferredContentSize(NSSize(width: width, height: heightPt), deferToNextRunLoop: deferToNextRunLoop)
    }

    /// Requests dismissal of the hosting popover or sheet via `onRequestDismiss` (falling back to `hostingPopover?.performClose` / `presentingViewController`).
    public func requestDismiss() {
        if let onRequestDismiss {
            onRequestDismiss()
        } else if let popover = hostingPopover {
            popover.performClose(nil)
        } else {
            presentingViewController?.dismiss(self)
        }
    }
}
#endif
