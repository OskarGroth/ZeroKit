#if os(macOS)
import AppKit
import Foundation
import QuartzCore
import ZeroKitCore

/// Behind-window desktop blending mode for `ZeroKitCanvasView`.
public enum ZeroKitBehindWindowMode: Equatable, Sendable {
    /// Default: 100% opaque Metal canvas (a single root `NSView`, zero behind-window WindowServer compositing).
    case opaque

    /// Public macOS API: mounts `NSGlassEffectView` (macOS 26+) or `NSVisualEffectView` (macOS 14–25)
    /// behind the transparent `CAMetalLayer`. App Store safe, 0 TCC permissions.
    case systemDesktopGlass

    /// Private QuartzCore `CABackdropLayer` (`windowServerAware = true`) + `CAFilter` (`gaussianBlur`
    /// + `colorSaturate`) directly inside the backing `CALayer` tree: strictly a single root `NSView` total,
    /// custom live blur radius & saturation, 0 TCC permissions, with automatic fallback to
    /// `.systemDesktopGlass` if private selectors are unavailable.
    case caBackdropLayer(blurRadius: CGFloat = 24, saturation: CGFloat = 1.65)

    /// Programmable `SurfaceMaterial` applied directly behind the window via `CABackdropLayer` +
    /// `CAFilter` (`gaussianBlur`, `colorSaturate`, `colorBrightness`) + two-stage CoreUI
    /// `compositingFilter` luminosity/tint layers, keeping strictly a single root `NSView` total and piggybacking
    /// live `tracksLuma` luminance reporting.
    case material(SurfaceMaterial)

    /// Transparent borderless Metal overlay over the live macOS desktop (used by Full-Window Live Shatter).
    /// Keeps `metalLayer.isOpaque = false` and `window.backgroundColor = .clear` regardless of `reduceTransparency`.
    case transparentOverlay

    public var isTranslucent: Bool {
        if case .opaque = self { return false }
        return true
    }
}

/// Safe runtime factory for private QuartzCore `CABackdropLayer` + `CAFilter` chains.
/// Returns `nil` gracefully if any private class or selector is unavailable on a future macOS release.
@MainActor
public enum ZeroKitCABackdropFactory {
    public static var isAvailable: Bool {
        guard let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              let fCls = NSClassFromString("CAFilter") as? NSObject.Type else {
            return false
        }
        let test = cls.init()
        return test.responds(to: NSSelectorFromString("setWindowServerAware:"))
            && fCls.responds(to: NSSelectorFromString("filterWithType:"))
    }

    /// True if QuartzCore `CABackdropLayer` supports WindowServer-driven `tracksLuma` luminance callbacks.
    public static var supportsLumaTracking: Bool {
        guard let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return false }
        let test = cls.init()
        return test.responds(to: NSSelectorFromString("setTracksLuma:"))
    }

    private static func setBoolSelector(_ selName: String, _ value: Bool, on layer: CALayer) -> Bool {
        let sel = NSSelectorFromString(selName)
        guard layer.responds(to: sel) else { return false }
        typealias SetBoolFn = @convention(c) (AnyObject, Selector, Bool) -> Void
        let imp = layer.method(for: sel)
        let fn = unsafeBitCast(imp, to: SetBoolFn.self)
        fn(layer, sel, value)
        return true
    }

    public static func makeBackdropLayer(blurRadius: CGFloat, saturation: CGFloat) -> CALayer? {
        makeBackdropLayer(blurRadius: blurRadius, saturation: saturation, brightness: 0)
    }

    public static func makeBackdropLayer(blurRadius: CGFloat, saturation: CGFloat, brightness: CGFloat) -> CALayer? {
        guard let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return nil }
        let layer = cls.init()
        guard setBoolSelector("setWindowServerAware:", true, on: layer) else { return nil }

        // Downscale backdrop capture slightly for crisp, low-cost 120Hz WindowServer blur
        if layer.responds(to: NSSelectorFromString("setScale:")) {
            layer.setValue(0.5, forKey: "scale")
        }
        if layer.responds(to: NSSelectorFromString("setAllowsInPlaceFiltering:")) {
            layer.setValue(true, forKey: "allowsInPlaceFiltering")
        }
        layer.masksToBounds = true
        layer.actions = ZeroKitCanvasView.disabledLayerActions

        updateFilters(on: layer, blurRadius: blurRadius, saturation: saturation, brightness: brightness)
        return layer
    }

    /// Creates an invisible `captureOnly = true` `CABackdropLayer` that solely samples live WindowServer
    /// behind-window luminance (`tracksLuma = true`) with zero extra blur cost and zero Screen Recording permissions.
    public static func makeLumaProbeLayer(windowServerAware: Bool = true) -> CALayer? {
        guard let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return nil }
        let layer = cls.init()
        guard layer.responds(to: NSSelectorFromString("setTracksLuma:")) else { return nil }
        if windowServerAware {
            _ = setBoolSelector("setWindowServerAware:", true, on: layer)
        }
        _ = setBoolSelector("setCaptureOnly:", true, on: layer)
        if layer.responds(to: NSSelectorFromString("setScale:")) {
            layer.setValue(0.25, forKey: "scale")
        }
        layer.masksToBounds = true
        layer.actions = ZeroKitCanvasView.disabledLayerActions
        return layer
    }

    /// Enables or disables live WindowServer `tracksLuma` reporting on `layer`, attaching or clearing `delegate`.
    @discardableResult
    public static func configureLumaTracking(
        on layer: CALayer,
        enabled: Bool,
        delegate: CALayerDelegate?,
        windowServerAware: Bool? = nil
    ) -> Bool {
        if let aware = windowServerAware {
            _ = setBoolSelector("setWindowServerAware:", aware, on: layer)
        }
        guard setBoolSelector("setTracksLuma:", enabled, on: layer) else { return false }
        layer.delegate = enabled ? delegate : nil
        return true
    }

    /// Restricts `CABackdropLayer.tracksLuma` sampling strictly to `rectPt` (in `layer.bounds` points),
    /// or resets to full-layer sampling when `rectPt == nil` or empty.
    @discardableResult
    public static func setLumaSubrect(_ rectPt: CGRect?, on layer: CALayer) -> Bool {
        let sel = NSSelectorFromString("setLumaSubrect:")
        guard layer.responds(to: sel) else { return false }
        let target: CGRect
        if let r = rectPt,
           r.origin.x.isFinite, r.origin.y.isFinite, r.size.width.isFinite, r.size.height.isFinite,
           r.size.width > 1, r.size.height > 1 {
            target = r
        } else {
            target = .zero
        }
        layer.setValue(NSValue(rect: target), forKey: "lumaSubrect")
        return true
    }

    public static func updateFilters(on layer: CALayer, blurRadius: CGFloat, saturation: CGFloat) {
        updateFilters(on: layer, blurRadius: blurRadius, saturation: saturation, brightness: 0)
    }

    public static func updateFilters(on layer: CALayer, blurRadius: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        guard let fCls = NSClassFromString("CAFilter") as? NSObject.Type else { return }
        let sel = NSSelectorFromString("filterWithType:")
        guard fCls.responds(to: sel) else { return }

        typealias MakeFilterFn = @convention(c) (AnyObject, Selector, NSString) -> AnyObject?
        let imp = fCls.method(for: sel)
        let makeFilter = unsafeBitCast(imp, to: MakeFilterFn.self)

        var filters: [Any] = []
        if let blur = makeFilter(fCls, sel, "gaussianBlur" as NSString) as? NSObject {
            blur.setValue(max(0, blurRadius), forKey: "inputRadius")
            blur.setValue(true, forKey: "inputNormalizeEdges")
            filters.append(blur)
        }
        if let sat = makeFilter(fCls, sel, "colorSaturate" as NSString) as? NSObject {
            sat.setValue(max(0, saturation), forKey: "inputAmount")
            filters.append(sat)
        }
        if abs(brightness) > 0.001, let bright = makeFilter(fCls, sel, "colorBrightness" as NSString) as? NSObject {
            bright.setValue(max(-1, min(1, brightness)), forKey: "inputAmount")
            filters.append(bright)
        }
        layer.filters = filters
    }
}

/// Receives live WindowServer luminance callbacks (`CABackdropLayer.tracksLuma = true`) across the
/// composition gap with finite clamping, hysteresis polarity switching (preventing flicker on mid-tone
/// wallpapers), and change deadband filtering (preserving `0 Hz` idle when the backdrop is static).
@MainActor
public final class ZeroKitBackdropLumaObserver: NSObject, CALayerDelegate {
    /// Minimum luminance change required to invoke `onChange` (preserves `0 Hz` idle).
    public var deadband: Float = 0.015
    /// Luminance threshold to switch polarity from dark (`false`) to light (`true`).
    public var darkToLightThreshold: Float = 0.58
    /// Luminance threshold to switch polarity from light (`true`) to dark (`false`).
    public var lightToDarkThreshold: Float = 0.46

    /// When `false`, all incoming `backdropLayer(_:didChangeLuma:)` and `ingestLuma(_:)` samples are rejected
    /// so late in-flight WindowServer callbacks can never repopulate state after tracking is disabled.
    public var isEnabled: Bool = true

    /// Optional active layer filter: when non-nil, ignores late callbacks from any previously detached `CALayer`.
    public weak var activeLayer: CALayer?

    public private(set) var currentLuma: Float?
    public private(set) var isLightBackdrop: Bool = false

    public var onChange: ((_ luma: Float, _ isLightBackdrop: Bool) -> Void)?

    public init(initialIsLight: Bool = false, onChange: ((_ luma: Float, _ isLightBackdrop: Bool) -> Void)? = nil) {
        self.isLightBackdrop = initialIsLight
        self.onChange = onChange
        super.init()
    }

    /// Processes a luminance sample `[0...1]` directly (called by `CABackdropLayer` or unit tests).
    public func ingestLuma(_ rawLuma: CGFloat) {
        guard isEnabled, rawLuma.isFinite else { return }
        let clamped = Float(max(0, min(1, rawLuma)))
        let nextLight: Bool
        if isLightBackdrop {
            nextLight = clamped > lightToDarkThreshold
        } else {
            nextLight = clamped >= darkToLightThreshold
        }
        let polarityChanged = (currentLuma == nil) || (nextLight != isLightBackdrop)
        let lumaChanged = currentLuma.map { abs(clamped - $0) >= deadband } ?? true
        guard polarityChanged || lumaChanged else { return }
        currentLuma = clamped
        isLightBackdrop = nextLight
        onChange?(clamped, nextLight)
    }

    public func reset(isLight: Bool = false) {
        currentLuma = nil
        isLightBackdrop = isLight
    }

    @objc(backdropLayer:didChangeLuma:)
    public func backdropLayer(_ layer: CALayer, didChangeLuma luma: CGFloat) {
        guard isEnabled else { return }
        if let active = activeLayer, active !== layer { return }
        ingestLuma(luma)
    }
}

/// Non-interactive pass-through wrapper around public macOS 26+ `NSGlassEffectView` / macOS 14–25
/// `NSVisualEffectView` so all pointer/keyboard events go directly to `ZeroKitCanvasView`.
@MainActor
internal final class PassThroughDesktopGlassView: NSView {
    private let backingView: NSView

    override init(frame frameRect: NSRect) {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: frameRect.size))
            glass.style = .regular
            glass.cornerRadius = 0
            self.backingView = glass
        } else {
            let vev = NSVisualEffectView(frame: NSRect(origin: .zero, size: frameRect.size))
            vev.blendingMode = .behindWindow
            vev.material = .hudWindow
            vev.state = .active
            self.backingView = vev
        }
        super.init(frame: frameRect)
        wantsLayer = true
        backingView.autoresizingMask = [.width, .height]
        addSubview(backingView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
#endif
