#if os(macOS)
import AppKit
import Foundation
import ZeroKitCore

/// Optional active text editor descriptor returned by a page controller so `ZeroKitCanvasView`'s
/// native `NSTextInputClient` can drive CJK IME, dead keys, dictation, undo/redo, and Edit menus
/// with zero `NSTextView` instances.
public struct ActiveTextInputContext {
    public let id: String
    public let rectPt: CGRect
    public let layout: TextEditorLayout
    public let multiline: Bool
    public let trailingInsetPt: CGFloat

    public init(id: String, rectPt: CGRect, layout: TextEditorLayout, multiline: Bool, trailingInsetPt: CGFloat = 0) {
        self.id = id
        self.rectPt = rectPt
        self.layout = layout
        self.multiline = multiline
        self.trailingInsetPt = trailingInsetPt
    }
}

/// Primary interface for a Metal-first ZeroKit surface.
@MainActor
public protocol ZeroKitPageController: AnyObject {
    /// Steps springs and animations at `dt`. Returns `true` if another frame is needed.
    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool

    /// Pure per-frame draw-list + hit/AX builder.
    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    )

    /// Click or VoiceOver press on a hit region ID.
    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int)

    /// Pointer down/drag/up for custom interactions (text selection, splitters, sliders).
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool
    func handlePointerDrag(pointPt: CGPoint)
    func handlePointerUp(pointPt: CGPoint)

    /// Hover updates (drives 3D tilt & hover springs).
    func handleHover(id: String?, pointerPt: CGPoint?)

    /// Vertical & horizontal scroll events (after unified H/V axis disambiguation).
    func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize)
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize)
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool, cancelled: Bool, viewportPt: CGSize)

    /// Called when the host window loses focus, resigns key, or an active interaction must be cleanly aborted.
    func cancelActiveGestures()

    /// Trackpad magnification pinch gesture (`phase`: began/changed/ended).
    func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double)

    /// Non-text keyboard shortcuts (`⌘K`, `⌘1..5`, arrows, Tab, Escape). Returns `true` if handled.
    func handleKeyDown(_ event: KeyEvent) -> Bool

    /// Active pure-Metal text editor hooks for `NSTextInputClient`.
    var activeTextInputContext: ActiveTextInputContext? { get }
    func readActiveTextEditor() -> TextEditorState?
    func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void)
    func handleTextInputSubmit()

    /// Whether a video stream is actively playing (allows 30 Hz idle video pacing).
    var hasActiveVideo: Bool { get }

    /// Optional custom cursor override for hover/drag (defaults to semantic role-based cursor).
    func preferredCursor(for hoveredID: String?, pointPt: CGPoint) -> NSCursor?

    /// Returns `true` when clicking at `pointPt` should drag the window via `window.performDrag(with:)`.
    func isWindowDragRegion(pointPt: CGPoint) -> Bool

    /// Optional hook to expose a specific text editor state by AX region ID (for VoiceOver text queries).
    func textEditorContext(forRegionID id: String) -> (state: TextEditorState, ctx: ActiveTextInputContext)?

    /// Called when macOS accessibility display preferences change.
    func handleSystemPreferencesChanged(reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool)

    /// True when a modal overlay (e.g. Command Palette) is trapping focus/VoiceOver above background chrome.
    var isModalOverlayOpen: Bool { get }

    /// Optional read-only text selection copy hook (e.g. Lab 3 Markdown document selection) for `⌘C` / Edit menu / right-click.
    func canCopyReadOnlySelection() -> Bool
    func copyReadOnlySelection() -> Bool

    /// Optional custom native macOS `NSMenu` for right-click context menus.
    func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu?

    /// Optional hook for macOS trackpad Force Click / 3-finger tap (`quickLook(with:)`) dictionary Look Up.
    func handleQuickLook(at pointPt: CGPoint) -> Bool

    /// Optional hook called at the top of a `CADisplayLink` vblank tick *before* rendering,
    /// allowing vblank-synced programmatic window geometry sweeps without re-entrancy.
    /// Returns `true` if a synchronous resize frame was already presented for this tick.
    func prepareVBlankWindowFrame(now: CFTimeInterval) -> Bool

    /// Optional hook to scroll a virtualized list / document so an accessibility element becomes fully visible.
    func scrollRegionToVisible(regionID: String) -> Bool

    /// Called immediately after a frame has finished `step + buildScene + finishScene + Metal encode`
    /// so stress benchmarks record frame-matched total main-thread app work (independent of HUD visibility).
    func didCommitFrame(totalAppWorkMs: Double, cpuEncodeMs: Double, gpuExecMs: Double?)
}

public extension ZeroKitPageController {
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { false }
    func handlePointerDrag(pointPt: CGPoint) {}
    func handlePointerUp(pointPt: CGPoint) {}
    func handleHover(id: String?, pointerPt: CGPoint?) {}
    func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {}
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {}
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool, cancelled: Bool, viewportPt: CGSize) {
        handleHorizontalScroll(zoneID: zoneID, deltaX: deltaX, isPrecise: isPrecise, began: began, ended: ended || cancelled, viewportPt: viewportPt)
    }
    func cancelActiveGestures() {}
    func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {}
    func handleKeyDown(_ event: KeyEvent) -> Bool { false }
    var activeTextInputContext: ActiveTextInputContext? { nil }
    func readActiveTextEditor() -> TextEditorState? { nil }
    func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) {}
    func handleTextInputSubmit() {}
    var hasActiveVideo: Bool { false }
    func preferredCursor(for hoveredID: String?, pointPt: CGPoint) -> NSCursor? { nil }
    func isWindowDragRegion(pointPt: CGPoint) -> Bool { false }
    func textEditorContext(forRegionID id: String) -> (state: TextEditorState, ctx: ActiveTextInputContext)? {
        guard let ctx = activeTextInputContext, ctx.id == id, let st = readActiveTextEditor() else { return nil }
        return (st, ctx)
    }
    func handleSystemPreferencesChanged(reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool) {}
    var isModalOverlayOpen: Bool { false }
    func canCopyReadOnlySelection() -> Bool { false }
    func copyReadOnlySelection() -> Bool { false }
    func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? { defaultMenu }
    func handleQuickLook(at pointPt: CGPoint) -> Bool { false }
    func prepareVBlankWindowFrame(now: CFTimeInterval) -> Bool { false }
    func scrollRegionToVisible(regionID: String) -> Bool { false }
    func didCommitFrame(totalAppWorkMs: Double, cpuEncodeMs: Double, gpuExecMs: Double?) {}
}

/// macOS SF Symbols rasterizer plugged into `ZeroKitCore.GlyphAtlas` without importing AppKit in Core.
public enum MacSymbolRasterizer {
    public static let rasterizer: SymbolRasterizer = { name, pointSize, role, scale in
        let weight: NSFont.Weight
        switch role {
        case .regular, .italic, .mono: weight = .regular
        case .medium, .monoMedium, .serifMedium: weight = .medium
        case .semibold: weight = .semibold
        case .bold: weight = .bold
        case .heavy: weight = .heavy
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else {
            return nil
        }
        let ptSize = img.size
        guard ptSize.width > 0.5, ptSize.height > 0.5 else { return nil }
        let pixW = max(2, Int(ceil(ptSize.width * scale)))
        let pixH = max(2, Int(ceil(ptSize.height * scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixW,
            pixelsHigh: pixH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: pixW * 4,
            bitsPerPixel: 32
        ) else { return nil }
        rep.size = ptSize
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(origin: .zero, size: ptSize), from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}

/// Process resident memory (RSS) & Mach `phys_footprint` reader for live telemetry.
public enum ProcessTelemetry {
    public static func memoryUsageMB() -> (rssMB: Double, footprintMB: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return (0, 0) }
        let rss = Double(info.resident_size) / (1024.0 * 1024.0)
        let foot = Double(info.phys_footprint) / (1024.0 * 1024.0)
        return (rss, foot)
    }
}
#endif
