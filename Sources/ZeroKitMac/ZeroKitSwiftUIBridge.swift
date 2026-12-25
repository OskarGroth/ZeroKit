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

    public func makeNSView(context: Context) -> NSView {
        do {
            let view = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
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
        canvas.isLightMode = isLightMode
        canvas.requestRender()
    }
}

/// Frameless modern macOS window hosting a single `ZeroKitCanvasView` with zero AppKit UI controls.
@MainActor
public final class ZeroKitWindow: NSWindow {
    private var lastAppliedCornerRadius: Float = -1
    private var lastAppliedNativeButtonsVisible: Bool?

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
        self.backgroundColor = NSColor(red: 0.048, green: 0.052, blue: 0.064, alpha: 1.0)
        self.minSize = NSSize(width: 600, height: 520)
        self.center()
    }

    public override func sendEvent(_ event: NSEvent) {
        // When native traffic lights are hidden for custom Metal window chrome (e.g., historical eras),
        // AppKit's NSTitlebarContainerView sits above `contentView` across the top ~28pt strip and
        // swallows clicks on our Metal-rendered close/minimize/zoom controls into a titlebar drag.
        // Route the full mouseDown -> mouseDragged -> mouseUp button tracking lifecycle to `ZeroKitCanvasView`!
        if let cv = Self.findCanvasView(in: contentView) {
            if cv.isTrackingButton {
                if event.type == .leftMouseDragged {
                    cv.mouseDragged(with: event)
                    return
                } else if event.type == .leftMouseUp {
                    cv.mouseUp(with: event)
                    return
                }
            }
            if event.type == .leftMouseDown,
               lastAppliedNativeButtonsVisible == false {
                let pt = cv.convert(event.locationInWindow, from: nil)
                if pt.y <= 44,
                   let hit = cv.lastScene?.hitTest(pointPt: pt),
                   hit.isInteractive,
                   hit.role != .group {
                    cv.mouseDown(with: event)
                    return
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

    /// Adapts the outer macOS `NSWindow` corner radius, corner curve, native traffic-light visibility,
    /// and window opacity cleanly for custom window chrome or frameless skins.
    public func applyWindowChrome(
        cornerRadius: Float,
        isContinuous: Bool = true,
        showNativeButtons: Bool = true,
        isOpaque: Bool = true
    ) {
        if lastAppliedNativeButtonsVisible != showNativeButtons {
            lastAppliedNativeButtonsVisible = showNativeButtons
            let alpha: CGFloat = showNativeButtons ? 1.0 : 0.0
            for btnType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                if let btn = standardWindowButton(btnType) {
                    btn.alphaValue = alpha
                    btn.isHidden = !showNativeButtons
                }
            }
        }

        if abs(cornerRadius - lastAppliedCornerRadius) > 0.15 {
            lastAppliedCornerRadius = cornerRadius
            if isOpaque {
                self.isOpaque = true
                self.backgroundColor = NSColor(red: 0.048, green: 0.052, blue: 0.064, alpha: 1.0)
                if let layer = contentView?.layer {
                    layer.cornerRadius = 0
                    layer.masksToBounds = false
                }
                if let frameLayer = contentView?.superview?.layer {
                    frameLayer.cornerRadius = CGFloat(cornerRadius)
                    frameLayer.cornerCurve = isContinuous ? .continuous : .circular
                }
            } else {
                self.isOpaque = false
                self.backgroundColor = .clear
                if let layer = contentView?.layer {
                    layer.cornerRadius = CGFloat(cornerRadius)
                    layer.cornerCurve = isContinuous ? .continuous : .circular
                    layer.masksToBounds = true
                }
                if let frameLayer = contentView?.superview?.layer {
                    frameLayer.cornerRadius = CGFloat(cornerRadius)
                    frameLayer.cornerCurve = isContinuous ? .continuous : .circular
                    frameLayer.masksToBounds = true
                }
                self.invalidateShadow()
            }
        }
    }
}
#endif
