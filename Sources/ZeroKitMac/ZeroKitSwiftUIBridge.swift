#if os(macOS)
import AppKit
import SwiftUI
import ZeroKitCore

/// Thin SwiftUI bridge allowing incremental adoption of ZeroKit inside existing SwiftUI apps
/// AND enabling side-by-side Metal vs. SwiftUI live benchmarks in the same window.
public struct ZeroKitCanvasRepresentable: NSViewRepresentable {
    public let controller: ZeroKitPageController
    public var isLightMode: Bool
    public var onCanvasReady: ((ZeroKitCanvasView) -> Void)?

    public init(
        controller: ZeroKitPageController,
        isLightMode: Bool = false,
        onCanvasReady: ((ZeroKitCanvasView) -> Void)? = nil
    ) {
        self.controller = controller
        self.isLightMode = isLightMode
        self.onCanvasReady = onCanvasReady
    }

    public func makeNSView(context: Context) -> ZeroKitCanvasView {
        let view = try! ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.controller = controller
        view.isLightMode = isLightMode
        onCanvasReady?(view)
        return view
    }

    public func updateNSView(_ nsView: ZeroKitCanvasView, context: Context) {
        if nsView.controller !== controller {
            nsView.controller = controller
        }
        nsView.isLightMode = isLightMode
        nsView.requestRender()
    }
}

/// Frameless modern macOS window hosting a single `ZeroKitCanvasView` with zero AppKit UI controls.
@MainActor
public final class ZeroKitWindow: NSWindow {
    private var lastAppliedEraCornerRadius: Float = -1
    private var lastAppliedNativeButtonsAlpha: Float = -1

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
        self.backgroundColor = NSColor(red: 0.048, green: 0.052, blue: 0.064, alpha: 1.0)
        self.minSize = NSSize(width: 600, height: 520)
        self.center()
    }

    /// Exact live frames of macOS's native close/miniaturize/zoom buttons converted into `view`'s coordinate space,
    /// so ZeroKit's era-morphing Metal stoplights align to 0.0 px with native macOS chrome (zero double-vision!).
    public func nativeStoplightFrames(in view: NSView) -> [CGRect] {
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        var result: [CGRect] = []
        result.reserveCapacity(3)
        for t in types {
            if let btn = standardWindowButton(t), let sup = btn.superview {
                result.append(view.convert(btn.frame, from: sup))
            }
        }
        return result
    }

    /// Adapts the real outer macOS `NSWindow` corner radius and native traffic-light visibility
    /// continuously across all 6 Apple UI eras (1984 0pt -> 1997 0pt -> 2001/2007 5.5pt -> 2014 6pt -> 2026 16pt).
    public func applyEraChrome(eraProgress: Float, timeline: AppleUIEraTimeline = .macOS) {
        let w = AppleUIEra.semanticWeights(for: eraProgress, timeline: timeline)
        let targetRadius = w.w84 * 0.0 + w.w97 * 0.0 + w.w01 * 5.5 + w.w07 * 5.5 + w.w12 * 6.0 + w.w14 * 6.0 + w.w26 * 16.0
        let isModern = eraProgress >= AppleUIEra.identityThreshold

        // Clean instant handoff at identityThreshold (zero double-vision ghosting over native buttons!)
        let nativeAlpha: Float = isModern ? 1.0 : 0.0
        if abs(nativeAlpha - lastAppliedNativeButtonsAlpha) > 0.01 {
            lastAppliedNativeButtonsAlpha = nativeAlpha
            for btnType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                if let btn = standardWindowButton(btnType) {
                    btn.alphaValue = CGFloat(nativeAlpha)
                    btn.isHidden = (nativeAlpha <= 0.01)
                }
            }
        }

        if abs(targetRadius - lastAppliedEraCornerRadius) > 0.15 {
            lastAppliedEraCornerRadius = targetRadius
            if isModern {
                self.isOpaque = true
                self.backgroundColor = NSColor(red: 0.048, green: 0.052, blue: 0.064, alpha: 1.0)
                if let layer = contentView?.layer {
                    layer.cornerRadius = 0
                    layer.masksToBounds = false
                }
                if let frameLayer = contentView?.superview?.layer {
                    frameLayer.cornerRadius = 16.0
                    frameLayer.cornerCurve = .continuous
                }
            } else {
                self.isOpaque = false
                self.backgroundColor = .clear
                if let layer = contentView?.layer {
                    layer.cornerRadius = CGFloat(targetRadius)
                    layer.cornerCurve = (w.w26 > 0.5) ? .continuous : .circular
                    layer.masksToBounds = true
                }
                if let frameLayer = contentView?.superview?.layer {
                    frameLayer.cornerRadius = CGFloat(targetRadius)
                    frameLayer.cornerCurve = (w.w26 > 0.5) ? .continuous : .circular
                    frameLayer.masksToBounds = true
                }
                self.invalidateShadow()
            }
        }
    }
}
#endif
