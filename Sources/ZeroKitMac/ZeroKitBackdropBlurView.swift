#if os(macOS)
import AppKit
import Foundation
import QuartzCore
import ZeroKitCore
import simd

/// Pure-AppKit WindowServer Gaussian blur backdrop view (`CABackdropLayer` + `CAFilter` `gaussianBlur` /
/// `inputNormalizeEdges` / `colorSaturate` at `scale = 0.5`), with optional top-to-bottom feathered
/// `CAGradientLayer` mask, darkening scrim, tint, and live Reduce Transparency opaque fallback.
///
/// Designed for surfaces where a `.transparentOverlay` `ZeroKitCanvasView` floats over AppKit video,
/// `CALayerHost`, or live desktop wallpapers with zero `NSVisualEffectView` material wash or SwiftUI overhead.
@MainActor
public final class ZeroKitBackdropBlurView: NSView {
    /// Swift 6 strict-concurrency-safe notification observer token owner (no non-Sendable access in nonisolated `deinit`).
    private final class ObserverToken: @unchecked Sendable {
        let center: NotificationCenter
        let token: NSObjectProtocol
        init(center: NotificationCenter, token: NSObjectProtocol) {
            self.center = center
            self.token = token
        }
        deinit {
            center.removeObserver(token)
        }
    }

    /// Gaussian blur radius in points (default `30`, matching Apple's progressive caption/menu-bar blur).
    public var blurRadius: CGFloat {
        didSet { rebuildFilters() }
    }

    /// Backdrop color saturation multiplier (default `1.4`; set `1.0` for neutral).
    public var saturation: CGFloat {
        didSet { rebuildFilters() }
    }

    /// Additive backdrop brightness adjustment in `[-1, 1]` (default `0`; maps to `CAFilter` `colorBrightness`).
    public var brightness: CGFloat = 0 {
        didSet { rebuildFilters() }
    }

    /// Corner radius in points for the backdrop view and dual `RimLayer` strokes (default `0`).
    public var cornerRadius: CGFloat = 0 {
        didSet { updateLayerTree() }
    }

    /// Whether corners use Apple G2 continuous supercircle curves (`true`) or circular arcs (`false`).
    public var continuousCorners: Bool = true {
        didSet { updateLayerTree() }
    }

    /// Whether the host window is currently active (`false` displays `appliedMaterial?.inactiveFill` when set).
    public var isWindowActive: Bool = true {
        didSet {
            if isWindowActive != oldValue {
                updateLayerTree()
            }
        }
    }

    /// Most recently applied `SurfaceMaterial`, if configured via `apply(_:cornerRadius:isWindowActive:)`.
    public private(set) var appliedMaterial: SurfaceMaterial?

    /// WindowServer backdrop downsampling scale in `(0.1, 1.0]` (default `0.5`).
    public var backdropScale: CGFloat {
        didSet { applyBackdropScale() }
    }

    /// Optional top Y coordinate (in flipped view points) where the feathered blur band begins (`nil` = full bounds).
    public var featherStartPt: CGFloat? {
        didSet {
            liveResizeMaskRefSize = nil
            needsLayout = true
        }
    }

    /// Optional Y coordinate (in flipped view points) where the feathered blur reaches 100% opacity (`nil` = full bounds).
    public var featherFullPt: CGFloat? {
        didSet {
            liveResizeMaskRefSize = nil
            needsLayout = true
        }
    }

    /// Optional uniform translucent tint composited inside the blur band (e.g. `NSColor.black.withAlphaComponent(0.12)`).
    public var tintColor: NSColor? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tintLayer.backgroundColor = tintColor?.cgColor
            CATransaction.commit()
            needsLayout = true
        }
    }

    /// Optional progressive darkening gradient alpha reaching full strength at `featherFullPt` (0 = disabled).
    public var darkeningScrimAlpha: CGFloat {
        didSet {
            updateDarkeningColors()
            needsLayout = true
        }
    }

    /// Opaque fallback color shown automatically when macOS Reduce Transparency is enabled (or `CABackdropLayer` is unavailable).
    public var reduceTransparencyFallbackColor: NSColor {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            solidFallbackLayer.backgroundColor = reduceTransparencyFallbackColor.cgColor
            CATransaction.commit()
        }
    }

    /// Optional test/preview override for `NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency`.
    public var reduceTransparencyOverride: Bool? {
        didSet {
            needsLayout = true
            updateLayerTree()
        }
    }

    /// Returns `true` if `CABackdropLayer` + `CAFilter` live blur is currently active and visible
    /// (neither Reduce Transparency nor inactive-window fallback is hiding the blur).
    public var isLiveBlurActive: Bool {
        let inactiveFallback = !isWindowActive && appliedMaterial != nil
        return backdropLayer != nil && !effectiveReduceTransparency && !inactiveFallback
    }

    /// When `true`, enables WindowServer `CABackdropLayer.tracksLuma` luminance reporting across the composition gap
    /// so overlaid Metal canvases can drive adaptive vibrancy (`onLumaChanged`) with zero Screen Recording permissions.
    public var tracksLuma: Bool = false {
        didSet {
            if tracksLuma != oldValue {
                syncLumaTracking()
            }
        }
    }

    /// When `true`, sets `windowServerAware = true` on `CABackdropLayer` to sample content behind the window (desktop/apps).
    public var windowServerAware: Bool = false {
        didSet {
            if windowServerAware != oldValue {
                syncLumaTracking()
            }
        }
    }

    /// Most recent live luminance `[0.0...1.0]` reported by `CABackdropLayer` when `tracksLuma == true`.
    public var currentLuma: Float? { lumaObserver.currentLuma }

    /// Hysteresis-stabilized backdrop polarity (`true` = bright backdrop, `false` = dark backdrop).
    public var isLightBackdrop: Bool? { currentLuma == nil ? nil : lumaObserver.isLightBackdrop }

    /// Invoked whenever `tracksLuma` reports a significant luminance or polarity change.
    public var onLumaChanged: ((_ luma: Float, _ isLightBackdrop: Bool) -> Void)?

    /// Invoked whenever live luminance tracking is cleared (e.g., `tracksLuma = false` or Reduce Transparency enabled).
    public var onLumaCleared: (() -> Void)?

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private var lastSyncedTracksLumaEnabled: Bool?
    private var lastSyncedWindowServerAware: Bool?

    private let blurContainer = CALayer()
    private let backdropLayer: CALayer?
    private let luminosityLayer = CALayer()
    private let tintLayer = CALayer()
    private let darkeningGradient = CAGradientLayer()
    private let innerRimLayer = CALayer()
    private let outerRimLayer = CALayer()
    private let solidFallbackLayer = CALayer()
    private let maskGradient = CAGradientLayer()
    private let lumaObserver = ZeroKitBackdropLumaObserver()
    private var ownedObserverToken: ObserverToken?
    private var windowObserverTokens: [ObserverToken] = []
    private var hasExplicitWindowActiveOverride: Bool = false
    private var liveResizeMaskRefSize: CGSize?
    /// `true` while `ZeroKitBackdropBlurView` is stretching its pre-rasterized feathered `CAGradientLayer`
    /// mask on the GPU via `CATransform3D` during `inLiveResize` to sustain 120 Hz window resize.
    public private(set) var isUsingLiveResizeMaskStretch: Bool = false

    public init(
        frame: NSRect = .zero,
        blurRadius: CGFloat = 30,
        saturation: CGFloat = 1.4,
        backdropScale: CGFloat = 0.5,
        featherStartPt: CGFloat? = nil,
        featherFullPt: CGFloat? = nil,
        tintColor: NSColor? = nil,
        darkeningScrimAlpha: CGFloat = 0,
        reduceTransparencyFallbackColor: NSColor = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1.0)
    ) {
        self.blurRadius = blurRadius.isFinite ? max(0, blurRadius) : 30
        self.saturation = saturation.isFinite ? max(0, saturation) : 1.4
        self.backdropScale = backdropScale.isFinite ? max(0.1, min(1.0, backdropScale)) : 0.5
        self.featherStartPt = featherStartPt
        self.featherFullPt = featherFullPt
        self.tintColor = tintColor
        self.darkeningScrimAlpha = darkeningScrimAlpha.isFinite ? max(0, min(1, darkeningScrimAlpha)) : 0
        self.reduceTransparencyFallbackColor = reduceTransparencyFallbackColor

        if let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type,
           let filters = Self.makeFilters(radius: self.blurRadius, saturation: self.saturation) {
            let layer = cls.init()
            layer.masksToBounds = true
            layer.filters = filters
            self.backdropLayer = layer
        } else {
            self.backdropLayer = nil
        }

        super.init(frame: frame)

        wantsLayer = true
        layer?.masksToBounds = true

        // NOTE: `isFlipped == true` already flips the view's backing layer coordinate space (top=0 -> bottom=H).
        // Do NOT set `blurContainer.isGeometryFlipped = true`, which would double-flip child `CAGradientLayer`s upside-down!
        blurContainer.masksToBounds = true
        if let backdropLayer {
            applyBackdropScale()
            if backdropLayer.responds(to: NSSelectorFromString("setAllowsInPlaceFiltering:")) {
                backdropLayer.setValue(true, forKey: "allowsInPlaceFiltering")
            }
            blurContainer.addSublayer(backdropLayer)
        }
        luminosityLayer.isHidden = true
        blurContainer.addSublayer(luminosityLayer)
        tintLayer.backgroundColor = tintColor?.cgColor
        blurContainer.addSublayer(tintLayer)

        darkeningGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        darkeningGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        updateDarkeningColors()
        blurContainer.addSublayer(darkeningGradient)

        innerRimLayer.backgroundColor = NSColor.clear.cgColor
        innerRimLayer.isHidden = true
        outerRimLayer.backgroundColor = NSColor.clear.cgColor
        outerRimLayer.isHidden = true

        maskGradient.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor]
        maskGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        maskGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        maskGradient.anchorPoint = .zero
        maskGradient.position = .zero

        solidFallbackLayer.backgroundColor = reduceTransparencyFallbackColor.cgColor

        layer?.addSublayer(blurContainer)
        // Place solidFallbackLayer as a sibling OUTSIDE blurContainer so Reduce Transparency is 100% opaque
        // without being partially transparent through the feather mask.
        layer?.addSublayer(solidFallbackLayer)
        layer?.addSublayer(innerRimLayer)
        layer?.addSublayer(outerRimLayer)

        let center = NSWorkspace.shared.notificationCenter
        let rawToken = center.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.needsLayout = true
                self?.updateLayerTree()
            }
        }
        self.ownedObserverToken = ObserverToken(center: center, token: rawToken)
        self.lumaObserver.onChange = { [weak self] luma, isLight in
            self?.onLumaChanged?(luma, isLight)
        }

        updateLayerTree()
    }

    /// Synchronizes observer + `CABackdropLayer` luma tracking state with `tracksLuma && isLiveBlurActive`.
    /// Returns `true` when previously cached luminance state was cleared (callers must fire `onLumaCleared`
    /// only after closing any active `CATransaction` to prevent re-entrant layer-tree corruption).
    @discardableResult
    private func syncLumaTrackingState(force: Bool = false) -> Bool {
        let shouldTrack = tracksLuma && isLiveBlurActive
        if !force,
           lastSyncedTracksLumaEnabled == shouldTrack,
           lastSyncedWindowServerAware == windowServerAware {
            return false
        }
        lastSyncedTracksLumaEnabled = shouldTrack
        lastSyncedWindowServerAware = windowServerAware

        let hadLuma = (lumaObserver.currentLuma != nil)
        lumaObserver.isEnabled = shouldTrack
        lumaObserver.activeLayer = shouldTrack ? backdropLayer : nil
        if let backdropLayer {
            _ = ZeroKitCABackdropFactory.configureLumaTracking(
                on: backdropLayer,
                enabled: shouldTrack,
                delegate: shouldTrack ? lumaObserver : nil,
                windowServerAware: windowServerAware
            )
        }
        if !shouldTrack {
            lumaObserver.reset()
            return hadLuma
        }
        return false
    }

    private func syncLumaTracking(force: Bool = false) {
        if syncLumaTrackingState(force: force) {
            onLumaCleared?()
        }
    }

    /// Feeds a synthetic luminance sample `[0...1]` into the internal observer (for deterministic unit tests).
    /// Ignored whenever tracking is disabled, Reduce Transparency is active, or the live blur backdrop is hidden.
    public func ingestLumaSampleForTesting(_ rawLuma: CGFloat) {
        guard tracksLuma && isLiveBlurActive else { return }
        lumaObserver.ingestLuma(rawLuma)
    }

    /// Invokes the observer's `backdropLayer(_:didChangeLuma:)` delegate method directly (for testing late-callback rejection).
    public func simulateLateBackdropCallbackForTesting(_ rawLuma: CGFloat) {
        lumaObserver.backdropLayer(backdropLayer ?? CALayer(), didChangeLuma: rawLuma)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported for ZeroKitBackdropBlurView")
    }

    public override var isFlipped: Bool { true }

    /// Pure visual backdrop — never intercepts mouse clicks or hover events.
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObserverTokens.removeAll()
        guard let win = window else { return }
        if !hasExplicitWindowActiveOverride {
            isWindowActive = win.isKeyWindow
        }
        let nc = NotificationCenter.default
        let becomeToken = nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: win, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hasExplicitWindowActiveOverride = false
                self.isWindowActive = true
            }
        }
        let resignToken = nc.addObserver(forName: NSWindow.didResignKeyNotification, object: win, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hasExplicitWindowActiveOverride = false
                self.isWindowActive = false
            }
        }
        windowObserverTokens = [
            ObserverToken(center: nc, token: becomeToken),
            ObserverToken(center: nc, token: resignToken)
        ]
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateLayerTree()
    }

    public override func layout() {
        super.layout()
        updateLayerTree()
    }

    public override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        if blurContainer.mask === maskGradient,
           maskGradient.bounds.width > 0.5,
           maskGradient.bounds.height > 0.5 {
            liveResizeMaskRefSize = maskGradient.bounds.size
        } else {
            liveResizeMaskRefSize = nil
        }
    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        liveResizeMaskRefSize = nil
        isUsingLiveResizeMaskStretch = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        maskGradient.transform = CATransform3DIdentity
        CATransaction.commit()
        updateLayerTree()
    }

    private func applyBackdropScale() {
        guard let backdropLayer else { return }
        let clamped = backdropScale.isFinite ? max(0.1, min(1.0, backdropScale)) : 0.5
        if backdropLayer.responds(to: NSSelectorFromString("setScale:")) {
            backdropLayer.setValue(clamped, forKey: "scale")
        }
    }

    /// Applies a pure-`ZeroKitCore` `SurfaceMaterial` recipe onto this `CABackdropLayer` view,
    /// configuring `CAFilter` (`gaussianBlur`, `colorSaturate`, `colorBrightness`), two-stage CoreUI
    /// `luminosityLayer` + `tintLayer` (`compositingFilter`), dual Control Center `RimLayer` strokes,
    /// and automatic inactive-window / Reduce Transparency fallbacks.
    public func apply(
        _ material: SurfaceMaterial,
        cornerRadius: CGFloat? = nil,
        isWindowActive: Bool? = nil
    ) {
        self.appliedMaterial = material
        if let r = cornerRadius, r.isFinite {
            self.cornerRadius = max(0, r)
        }
        self.continuousCorners = material.continuousCorners
        if let active = isWindowActive {
            self.hasExplicitWindowActiveOverride = true
            self.isWindowActive = active
        } else if let win = window {
            self.hasExplicitWindowActiveOverride = false
            self.isWindowActive = win.isKeyWindow
        }
        self.blurRadius = CGFloat(material.blurRadiusPt)
        self.saturation = CGFloat(material.saturation)
        self.brightness = CGFloat(material.brightness)
        self.tintColor = Self.nsColor(material.tintFill)
        let rt = material.reduceTransparencyFill
        self.reduceTransparencyFallbackColor = Self.nsColor(SIMD4<Float>(rt.x, rt.y, rt.z, 1.0))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        luminosityLayer.backgroundColor = Self.nsColor(material.luminosityFill).cgColor
        luminosityLayer.compositingFilter = material.luminosityBlend.caCompositingFilterName
        tintLayer.backgroundColor = Self.nsColor(material.tintFill).cgColor
        tintLayer.compositingFilter = material.tintBlend.caCompositingFilterName

        innerRimLayer.borderColor = Self.nsColor(material.innerRim).cgColor
        innerRimLayer.borderWidth = CGFloat(material.innerRimWidthPt)
        outerRimLayer.borderColor = Self.nsColor(material.outerRim).cgColor
        outerRimLayer.borderWidth = CGFloat(material.outerRimWidthPt)
        CATransaction.commit()

        updateLayerTree()
    }

    private static func nsColor(_ rgba: SIMD4<Float>) -> NSColor {
        NSColor(
            srgbRed: CGFloat(max(0, min(1, rgba.x.isFinite ? rgba.x : 0))),
            green: CGFloat(max(0, min(1, rgba.y.isFinite ? rgba.y : 0))),
            blue: CGFloat(max(0, min(1, rgba.z.isFinite ? rgba.z : 0))),
            alpha: CGFloat(max(0, min(1, rgba.w.isFinite ? rgba.w : 0)))
        )
    }

    private func rebuildFilters() {
        guard let backdropLayer else { return }
        let safeR = blurRadius.isFinite ? max(0, blurRadius) : 30
        let safeS = saturation.isFinite ? max(0, saturation) : 1.4
        let safeB = brightness.isFinite ? max(-1, min(1, brightness)) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.filters = Self.makeFilters(radius: safeR, saturation: safeS, brightness: safeB)
        CATransaction.commit()
    }

    private func updateDarkeningColors() {
        let a = darkeningScrimAlpha.isFinite ? max(0, min(1, darkeningScrimAlpha)) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        darkeningGradient.colors = [
            NSColor.clear.cgColor,
            NSColor.black.withAlphaComponent(a).cgColor,
            NSColor.black.withAlphaComponent(a).cgColor
        ]
        CATransaction.commit()
    }

    private func updateLayerTree() {
        let reduceTrans = effectiveReduceTransparency
        let useInactiveFallback = !isWindowActive && appliedMaterial != nil
        let useFallback = reduceTrans || backdropLayer == nil || useInactiveFallback

        let validStart: CGFloat? = featherStartPt.flatMap { $0.isFinite ? max(0, $0) : nil }
        let validFull: CGFloat? = featherFullPt.flatMap { $0.isFinite ? max(0, $0) : nil }
        let hasFeather = (validStart != nil && validFull != nil)

        let startY = validStart ?? 0
        let w = bounds.width.isFinite ? max(0, bounds.width) : 0
        let h = bounds.height.isFinite ? max(0, bounds.height - startY) : 0
        let rect = CGRect(x: 0, y: startY, width: w, height: h)
        let effCornerRadius = cornerRadius.isFinite ? max(0, min(cornerRadius, min(w, h) * 0.5)) : 0
        let curve: CALayerCornerCurve = continuousCorners ? .continuous : .circular

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        layer?.cornerRadius = effCornerRadius
        layer?.cornerCurve = curve
        blurContainer.frame = rect
        blurContainer.cornerRadius = effCornerRadius
        blurContainer.cornerCurve = curve
        backdropLayer?.frame = blurContainer.bounds
        luminosityLayer.frame = blurContainer.bounds
        tintLayer.frame = blurContainer.bounds
        darkeningGradient.frame = blurContainer.bounds
        solidFallbackLayer.frame = rect
        solidFallbackLayer.cornerRadius = effCornerRadius
        solidFallbackLayer.cornerCurve = curve
        if useFallback {
            if !reduceTrans, useInactiveFallback, let mat = appliedMaterial {
                solidFallbackLayer.backgroundColor = Self.nsColor(mat.inactiveFill).cgColor
            } else {
                solidFallbackLayer.backgroundColor = reduceTransparencyFallbackColor.cgColor
            }
        }

        let showDarkening = !useFallback && darkeningScrimAlpha > 0.001
        let showLuminosity = !useFallback && (appliedMaterial?.luminosityFill.w ?? 0) > 0.001
        let showTint = !useFallback && tintColor != nil

        blurContainer.isHidden = useFallback
        backdropLayer?.isHidden = useFallback
        luminosityLayer.isHidden = !showLuminosity
        tintLayer.isHidden = !showTint
        darkeningGradient.isHidden = !showDarkening
        solidFallbackLayer.isHidden = !useFallback
        let didClearLuma = syncLumaTrackingState()

        if let mat = appliedMaterial {
            let showInner = mat.innerRimWidthPt > 0.01 && mat.innerRim.w > 0.001
            let showOuter = mat.outerRimWidthPt > 0.01 && mat.outerRim.w > 0.001
            innerRimLayer.isHidden = !showInner
            outerRimLayer.isHidden = !showOuter
            let outerInset = showOuter ? CGFloat(mat.outerRimWidthPt) : 0
            innerRimLayer.frame = rect.insetBy(dx: outerInset, dy: outerInset)
            innerRimLayer.cornerRadius = max(0, effCornerRadius - outerInset)
            innerRimLayer.cornerCurve = curve
            outerRimLayer.frame = rect
            outerRimLayer.cornerRadius = effCornerRadius
            outerRimLayer.cornerCurve = curve
        } else {
            innerRimLayer.isHidden = true
            outerRimLayer.isHidden = true
        }

        if !useFallback, hasFeather, let fStart = validStart, let fFull = validFull, h > 0.5 {
            let stopFrac = min(1.0, max(0.01, (fFull - fStart) / h))
            let locations: [NSNumber] = [0.0, NSNumber(value: Double(stopFrac)), 1.0]
            if showDarkening {
                darkeningGradient.locations = locations
            }
            if inLiveResize,
               let ref = liveResizeMaskRefSize,
               ref.width > 0.5, ref.height > 0.5,
               w > 0.5,
               blurContainer.mask === maskGradient {
                // 120 Hz live-resize fast path: GPU-stretch the existing mask texture instead of
                // mutating CAGradientLayer bounds/locations (which forces WindowServer mask re-rasterization).
                maskGradient.transform = CATransform3DMakeScale(w / ref.width, h / ref.height, 1.0)
                isUsingLiveResizeMaskStretch = true
            } else {
                maskGradient.transform = CATransform3DIdentity
                maskGradient.bounds = CGRect(origin: .zero, size: blurContainer.bounds.size)
                maskGradient.position = .zero
                maskGradient.locations = locations
                if blurContainer.mask !== maskGradient {
                    blurContainer.mask = maskGradient
                }
                if inLiveResize, w > 0.5, h > 0.5 {
                    liveResizeMaskRefSize = CGSize(width: w, height: h)
                }
                isUsingLiveResizeMaskStretch = false
            }
        } else {
            isUsingLiveResizeMaskStretch = false
            maskGradient.transform = CATransform3DIdentity
            if blurContainer.mask != nil {
                blurContainer.mask = nil
            }
            if showDarkening {
                darkeningGradient.locations = [0.0, 1.0, 1.0]
            }
        }

        CATransaction.commit()
        if didClearLuma {
            onLumaCleared?()
        }
    }

    /// Creates WindowServer `CAFilter` Gaussian blur (`inputNormalizeEdges = true`) + optional `colorSaturate`.
    public static func makeFilters(radius: CGFloat = 30, saturation: CGFloat = 1.4) -> [NSObject]? {
        makeFilters(radius: radius, saturation: saturation, brightness: 0)
    }

    /// Creates WindowServer `CAFilter` Gaussian blur (`inputNormalizeEdges = true`) + optional `colorSaturate`
    /// + optional `colorBrightness`.
    public static func makeFilters(radius: CGFloat, saturation: CGFloat, brightness: CGFloat) -> [NSObject]? {
        let make = NSSelectorFromString("filterWithType:")
        guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
              filterClass.responds(to: make) else { return nil }
        func filter(_ type: String) -> NSObject? {
            filterClass.perform(make, with: type)?.takeUnretainedValue() as? NSObject
        }
        guard let blur = filter("gaussianBlur") else { return nil }
        blur.setValue(max(0, radius), forKey: "inputRadius")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        var out = [blur]
        if abs(saturation - 1.0) > 0.001, let sat = filter("colorSaturate") {
            sat.setValue(max(0, saturation), forKey: "inputAmount")
            out.append(sat)
        }
        if abs(brightness) > 0.001, let bright = filter("colorBrightness") {
            bright.setValue(max(-1, min(1, brightness)), forKey: "inputAmount")
            out.append(bright)
        }
        return out
    }
}
#endif
