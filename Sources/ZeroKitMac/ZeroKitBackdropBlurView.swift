#if os(macOS)
import AppKit
import Foundation
import QuartzCore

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

    /// Returns `true` if `CABackdropLayer` + `CAFilter` live blur is currently active (and Reduce Transparency is off).
    public var isLiveBlurActive: Bool {
        backdropLayer != nil && !effectiveReduceTransparency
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

    private var effectiveReduceTransparency: Bool {
        reduceTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    private let blurContainer = CALayer()
    private let backdropLayer: CALayer?
    private let tintLayer = CALayer()
    private let darkeningGradient = CAGradientLayer()
    private let solidFallbackLayer = CALayer()
    private let maskGradient = CAGradientLayer()
    private let lumaObserver = ZeroKitBackdropLumaObserver()
    private var ownedObserverToken: ObserverToken?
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
            blurContainer.addSublayer(backdropLayer)
        }
        tintLayer.backgroundColor = tintColor?.cgColor
        blurContainer.addSublayer(tintLayer)

        darkeningGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        darkeningGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        updateDarkeningColors()
        blurContainer.addSublayer(darkeningGradient)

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

    private func syncLumaTracking() {
        guard let backdropLayer else { return }
        lumaObserver.activeLayer = tracksLuma ? backdropLayer : nil
        _ = ZeroKitCABackdropFactory.configureLumaTracking(
            on: backdropLayer,
            enabled: tracksLuma,
            delegate: tracksLuma ? lumaObserver : nil,
            windowServerAware: windowServerAware
        )
        if !tracksLuma {
            lumaObserver.reset()
        }
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported for ZeroKitBackdropBlurView")
    }

    public override var isFlipped: Bool { true }

    /// Pure visual backdrop — never intercepts mouse clicks or hover events.
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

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

    private func rebuildFilters() {
        guard let backdropLayer else { return }
        let safeR = blurRadius.isFinite ? max(0, blurRadius) : 30
        let safeS = saturation.isFinite ? max(0, saturation) : 1.4
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.filters = Self.makeFilters(radius: safeR, saturation: safeS)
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
        let useFallback = reduceTrans || backdropLayer == nil

        let validStart: CGFloat? = featherStartPt.flatMap { $0.isFinite ? max(0, $0) : nil }
        let validFull: CGFloat? = featherFullPt.flatMap { $0.isFinite ? max(0, $0) : nil }
        let hasFeather = (validStart != nil && validFull != nil)

        let startY = validStart ?? 0
        let w = bounds.width.isFinite ? max(0, bounds.width) : 0
        let h = bounds.height.isFinite ? max(0, bounds.height - startY) : 0
        let rect = CGRect(x: 0, y: startY, width: w, height: h)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        blurContainer.frame = rect
        backdropLayer?.frame = blurContainer.bounds
        tintLayer.frame = blurContainer.bounds
        darkeningGradient.frame = blurContainer.bounds
        solidFallbackLayer.frame = rect

        let showDarkening = !useFallback && darkeningScrimAlpha > 0.001
        let showTint = !useFallback && tintColor != nil

        blurContainer.isHidden = useFallback
        backdropLayer?.isHidden = useFallback
        tintLayer.isHidden = !showTint
        darkeningGradient.isHidden = !showDarkening
        solidFallbackLayer.isHidden = !useFallback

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
    }

    /// Creates WindowServer `CAFilter` Gaussian blur (`inputNormalizeEdges = true`) + optional `colorSaturate`.
    public static func makeFilters(radius: CGFloat = 30, saturation: CGFloat = 1.4) -> [NSObject]? {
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
        return out
    }
}
#endif
