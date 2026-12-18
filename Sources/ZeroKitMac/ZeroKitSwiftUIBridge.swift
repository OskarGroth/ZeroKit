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
}
#endif
