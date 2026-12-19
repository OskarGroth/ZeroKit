#if os(macOS)
import AppKit
import Foundation
import QuartzCore

/// Behind-window desktop blending mode for `ZeroKitCanvasView`.
public enum ZeroKitBehindWindowMode: Equatable, Sendable {
    /// Default: 100% opaque Metal canvas (`1 NSView`, zero behind-window WindowServer compositing).
    case opaque

    /// Public macOS API: mounts `NSGlassEffectView` (macOS 26+) or `NSVisualEffectView` (macOS 14–25)
    /// behind the transparent `CAMetalLayer`. App Store safe, 0 TCC permissions.
    case systemDesktopGlass

    /// Private QuartzCore `CABackdropLayer` (`windowServerAware = true`) + `CAFilter` (`gaussianBlur`
    /// + `colorSaturate`) directly inside the backing `CALayer` tree: strictly `1 NSView` total,
    /// custom live blur radius & saturation, 0 TCC permissions, with automatic fallback to
    /// `.systemDesktopGlass` if private selectors are unavailable.
    case caBackdropLayer(blurRadius: CGFloat = 24, saturation: CGFloat = 1.65)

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

    public static func makeBackdropLayer(blurRadius: CGFloat, saturation: CGFloat) -> CALayer? {
        guard let cls = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return nil }
        let layer = cls.init()
        let awareSel = NSSelectorFromString("setWindowServerAware:")
        guard layer.responds(to: awareSel) else { return nil }

        typealias SetBoolFn = @convention(c) (AnyObject, Selector, Bool) -> Void
        let awareImp = layer.method(for: awareSel)
        let setAware = unsafeBitCast(awareImp, to: SetBoolFn.self)
        setAware(layer, awareSel, true)

        // Downscale backdrop capture slightly for crisp, low-cost 120Hz WindowServer blur
        if layer.responds(to: NSSelectorFromString("setScale:")) {
            layer.setValue(0.5, forKey: "scale")
        }
        layer.masksToBounds = true
        layer.actions = ZeroKitCanvasView.disabledLayerActions

        updateFilters(on: layer, blurRadius: blurRadius, saturation: saturation)
        return layer
    }

    public static func updateFilters(on layer: CALayer, blurRadius: CGFloat, saturation: CGFloat) {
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
        layer.filters = filters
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
