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
    public let isSecure: Bool
    public let redactInInspector: Bool

    public init(
        id: String,
        rectPt: CGRect,
        layout: TextEditorLayout,
        multiline: Bool,
        trailingInsetPt: CGFloat = 0,
        isSecure: Bool = false,
        redactInInspector: Bool = false
    ) {
        self.id = id
        self.rectPt = rectPt
        self.layout = layout
        self.multiline = multiline
        self.trailingInsetPt = trailingInsetPt
        self.isSecure = isSecure
        self.redactInInspector = redactInInspector
    }
}

/// Optional UTF-16 IME and Cocoa text-editing delegate for custom pure-Metal text inputs
/// alongside ZeroKit's built-in `ActiveTextInputContext` + `TextEditorState`.
@MainActor
public protocol ZeroKitTextInputDelegate: AnyObject {
    func insertText(_ string: String, replacementRange: NSRange)
    func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange)
    func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange, clauses: [MarkedClauseSpan])
    func unmarkText()
    func discardMarkedText()
    func selectedRange() -> NSRange
    func markedRange() -> NSRange
    func hasMarkedText() -> Bool
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString?
    func firstRectInViewPt(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> CGRect
    func characterIndexInViewPt(for pointPt: CGPoint) -> Int
    func handleEditorCommand(_ selector: Selector) -> Bool
    func handleEditMenuAction(_ selector: Selector) -> Bool
    func canPerformEditMenuAction(_ selector: Selector) -> Bool
    var activeTextRegionID: String? { get }
    var textFieldRectPt: CGRect? { get }
    var currentText: String { get }
    func setSelectedRange(_ range: NSRange)
    func replaceAllText(_ text: String)
    func handleSubmit() -> Bool
}

public extension ZeroKitTextInputDelegate {
    func setMarkedText(_ string: String, selectedRange: NSRange, replacementRange: NSRange, clauses: [MarkedClauseSpan]) {
        setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }
    func handleEditMenuAction(_ selector: Selector) -> Bool { false }
    func canPerformEditMenuAction(_ selector: Selector) -> Bool { false }
    var activeTextRegionID: String? { nil }
    var textFieldRectPt: CGRect? { nil }
    var currentText: String { "" }
    func setSelectedRange(_ range: NSRange) {}
    func replaceAllText(_ text: String) {}
    func handleSubmit() -> Bool { false }
}

/// Scroll indicator geometry reported by a `ZeroKitPageController` to drive the pure-Metal macOS overlay scrollbar.
public struct ScrollIndicatorState: Equatable, Sendable {
    public var offset: Float
    public var contentExtent: Float
    public var viewportExtent: Float
    public var topInsetPt: CGFloat
    public var bottomInsetPt: CGFloat

    public init(
        offset: Float,
        contentExtent: Float,
        viewportExtent: Float,
        topInsetPt: CGFloat = 0,
        bottomInsetPt: CGFloat = 0
    ) {
        self.offset = offset
        self.contentExtent = contentExtent
        self.viewportExtent = viewportExtent
        self.topInsetPt = topInsetPt
        self.bottomInsetPt = bottomInsetPt
    }

    public init(
        offset: CGFloat,
        contentExtent: CGFloat,
        viewportExtent: CGFloat,
        topInsetPt: CGFloat = 0,
        bottomInsetPt: CGFloat = 0
    ) {
        self.offset = Float(offset)
        self.contentExtent = Float(contentExtent)
        self.viewportExtent = Float(viewportExtent)
        self.topInsetPt = topInsetPt
        self.bottomInsetPt = bottomInsetPt
    }
}

public extension ScrollAxisState {
    /// AppKit `NSEvent.Phase` convenience wrapper around `applyScrollInput(...)`.
    @MainActor
    mutating func applyScrollInput(
        delta: Float,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        allowBounce: Bool = true,
        now: CFAbsoluteTime? = nil
    ) {
        let ts = now ?? ScrollAxisState.activeEventTimestamp ?? ProcessInfo.processInfo.systemUptime
        let isTouchMayBegin = phase == .mayBegin
        let isTouchActive = phase == .began || phase == .changed
        let isTouchEnded = phase == .ended || phase == .cancelled
        let isMomentum = momentumPhase == .began || momentumPhase == .changed
        let isMomentumEnded = momentumPhase == .ended || momentumPhase == .cancelled
        let isDiscrete = (phase == [] && momentumPhase == [])
        applyScrollInput(
            delta: delta,
            isTouchActive: isTouchActive,
            isTouchEnded: isTouchEnded,
            isMomentum: isMomentum,
            isMomentumEnded: isMomentumEnded,
            isDiscrete: isDiscrete,
            isTouchMayBegin: isTouchMayBegin,
            allowBounce: allowBounce,
            now: ts
        )
    }

    /// AppKit `NSEvent.Phase` convenience wrapper around `applyShelfScrollWithAlignedSnap(...)`.
    /// Projects finger-lift release momentum onto aligned shelf stops in ONE continuous glide while
    /// preserving native edge rubber-band bounce.
    @MainActor
    mutating func applyShelfScrollWithAlignedSnap(
        delta: Float,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        cardStridePt: Float,
        stops: [Float]? = nil,
        now: CFAbsoluteTime? = nil
    ) {
        let ts = now ?? ScrollAxisState.activeEventTimestamp ?? ProcessInfo.processInfo.systemUptime
        let isTouchMayBegin = phase == .mayBegin
        let isTouchActive = phase == .began || phase == .changed
        let isTouchEnded = phase == .ended
        let isTouchCancelled = phase == .cancelled
        let isMomentum = momentumPhase == .began || momentumPhase == .changed
        let isMomentumEnded = momentumPhase == .ended || momentumPhase == .cancelled
        let isDiscrete = (phase == [] && momentumPhase == [])
        applyShelfScrollWithAlignedSnap(
            delta: delta,
            isTouchMayBegin: isTouchMayBegin,
            isTouchActive: isTouchActive,
            isTouchEnded: isTouchEnded,
            isTouchCancelled: isTouchCancelled,
            isMomentum: isMomentum,
            isMomentumEnded: isMomentumEnded,
            isDiscrete: isDiscrete,
            cardStridePt: cardStridePt,
            stops: stops,
            now: ts
        )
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
    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize)
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize)
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool, cancelled: Bool, viewportPt: CGSize)
    func handleHorizontalScroll(zoneID: String, deltaX: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize)
    /// Optional AppKit `NSEvent` keyDown hook (receives live `focusedElementID` inout before default Tab/Space handling).
    func handleNativeKeyDown(_ event: NSEvent, focusedElementID: inout String?) -> Bool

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
    func scrollRegionToVisible(regionID: String, viewportPt: CGSize) -> Bool

    /// Called immediately after a frame has finished `step + buildScene + finishScene + Metal encode`
    /// so stress benchmarks record frame-matched total main-thread app work (independent of HUD visibility).
    func didCommitFrame(totalAppWorkMs: Double, cpuEncodeMs: Double, gpuExecMs: Double?)

    // MARK: - Optional Extended Desktop Shell, Modal, Overlay, Scrollbar & AX Hooks

    var accessibilityPageTitle: String? { get }
    var accessibilityContainerRole: NSAccessibility.Role { get }
    var textInputDelegate: ZeroKitTextInputDelegate? { get }
    func handleResignFirstResponder()
    func handleAccessibilityFocusChanged(to elementID: String?)
    var minimumTopSafeAreaPt: CGFloat { get }
    var topScrollEdgeScrollOffsetY: CGFloat? { get }
    var topScrollEdgeBarHeightPt: CGFloat { get }
    func handleCommandSelector(_ selector: Selector, focusedElementID: inout String?) -> Bool
    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)]
    /// Optional VoiceOver custom rotors (e.g. `.headings`, `.links`, `.textFields`, `.custom("Shapes")`).
    var accessibilityCustomRotors: [ZeroKitAXRotorKind] { get }
    /// Optional explicit ordered `HitRegion.id` list for a rotor kind. Return `nil` to auto-match by `AXRole`.
    func accessibilityRotorTargetIDs(for kind: ZeroKitAXRotorKind) -> [String]?
    func handleCarouselStep(sectionID: String, delta: Int)
    func handleSliderStep(actionID: String, delta: Int)
    var modalMinZOrder: Int? { get }
    var verticalScrollIndicatorState: ScrollIndicatorState? { get }
    func handleVerticalScrollIndicatorDrag(toOffset offset: Float, viewportPt: CGSize)
    func handleVisibilityChanged(isVisible: Bool)
    var hasLiveOverlayHosts: Bool { get }
    func hitTestContains(pointPt: CGPoint) -> Bool
    var ignoresSafeAreaHoverExclusion: Bool { get }
    var behindWindowBackdropSpec: (rectPt: CGRect, cornerRadiusPt: CGFloat)? { get }
    func syncLiveOverlayHosts(mirrorContainer: NSView, sceneContainer: NSView, scene: RenderScene)
    func teardownLiveOverlayHosts(mirrorContainer: NSView?, sceneContainer: NSView?)
    func hasNewVideoFrame(at hostTime: CFTimeInterval) -> Bool
    var prefersPureMetalContextMenu: Bool { get }

    // MARK: - Optional macOS Drag-and-Drop Hooks

    /// Pasteboard types this controller accepts for drag-and-drop (e.g. `[.fileURL, .string]`).
    /// Empty by default (canvas does not register as a drop target unless opted in).
    var acceptedDragTypes: [NSPasteboard.PasteboardType] { get }
    func handleDragUpdated(urls: [URL], strings: [String], pointPt: CGPoint) -> NSDragOperation
    func handleDragExited()
    func handlePerformDrop(urls: [URL], strings: [String], pointPt: CGPoint) -> Bool
}

public extension ZeroKitPageController {
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { false }
    func handlePointerDrag(pointPt: CGPoint) {}
    func handlePointerUp(pointPt: CGPoint) {}
    func handleHover(id: String?, pointerPt: CGPoint?) {}
    func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {}
    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
        let isMomentum = momentumPhase != []
        let began = (phase == .began || phase == .mayBegin)
        let ended = (phase == .ended || phase == .cancelled || momentumPhase == .ended || momentumPhase == .cancelled)
        if !isPrecise {
            handleVerticalScroll(deltaY: deltaY, isPrecise: false, began: false, ended: false, viewportPt: viewportPt)
        } else {
            let cancelled = (phase == .cancelled || momentumPhase == .cancelled)
            if !cancelled && (abs(deltaY) > 0.001 || began) {
                handleVerticalScroll(deltaY: deltaY, isPrecise: true, began: began && !isMomentum, ended: false, viewportPt: viewportPt)
            }
            if ended {
                handleVerticalScroll(deltaY: 0, isPrecise: true, began: false, ended: true, viewportPt: viewportPt)
            }
        }
    }
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {}
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool, cancelled: Bool, viewportPt: CGSize) {
        handleHorizontalScroll(zoneID: zoneID, deltaX: deltaX, isPrecise: isPrecise, began: began, ended: ended || cancelled, viewportPt: viewportPt)
    }
    func handleHorizontalScroll(zoneID: String, deltaX: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {
        let isMomentum = momentumPhase != []
        let cancelled = (phase == .cancelled || momentumPhase == .cancelled)
        let began = (phase == .began) && !isMomentum
        let ended = (phase == .ended || phase == .cancelled || momentumPhase == .ended || momentumPhase == .cancelled)
        handleHorizontalScroll(zoneID: zoneID, deltaX: deltaX, isPrecise: isPrecise, began: began, ended: ended, isMomentum: isMomentum, cancelled: cancelled, viewportPt: viewportPt)
    }
    func handleNativeKeyDown(_ event: NSEvent, focusedElementID: inout String?) -> Bool { false }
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
    func scrollRegionToVisible(regionID: String, viewportPt: CGSize) -> Bool {
        scrollRegionToVisible(regionID: regionID)
    }
    func didCommitFrame(totalAppWorkMs: Double, cpuEncodeMs: Double, gpuExecMs: Double?) {}

    var accessibilityPageTitle: String? { nil }
    var accessibilityContainerRole: NSAccessibility.Role { .group }
    var textInputDelegate: ZeroKitTextInputDelegate? { nil }
    func handleResignFirstResponder() {}
    func handleAccessibilityFocusChanged(to elementID: String?) {}
    var minimumTopSafeAreaPt: CGFloat { 0 }
    var topScrollEdgeScrollOffsetY: CGFloat? { nil }
    var topScrollEdgeBarHeightPt: CGFloat { 52 }
    func handleCommandSelector(_ selector: Selector, focusedElementID: inout String?) -> Bool { false }
    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)] { [] }
    func handleCarouselStep(sectionID: String, delta: Int) {}
    func handleSliderStep(actionID: String, delta: Int) {}
    var modalMinZOrder: Int? { nil }
    var verticalScrollIndicatorState: ScrollIndicatorState? { nil }
    func handleVerticalScrollIndicatorDrag(toOffset offset: Float, viewportPt: CGSize) {}
    func handleVisibilityChanged(isVisible: Bool) {}
    var hasLiveOverlayHosts: Bool { false }
    func hitTestContains(pointPt: CGPoint) -> Bool { true }
    var ignoresSafeAreaHoverExclusion: Bool { false }
    var behindWindowBackdropSpec: (rectPt: CGRect, cornerRadiusPt: CGFloat)? { nil }
    func syncLiveOverlayHosts(mirrorContainer: NSView, sceneContainer: NSView, scene: RenderScene) {}
    func teardownLiveOverlayHosts(mirrorContainer: NSView?, sceneContainer: NSView?) {}
    func hasNewVideoFrame(at hostTime: CFTimeInterval) -> Bool { true }
    var prefersPureMetalContextMenu: Bool { true }
    var accessibilityCustomRotors: [ZeroKitAXRotorKind] { [.headings, .links, .textFields] }
    func accessibilityRotorTargetIDs(for kind: ZeroKitAXRotorKind) -> [String]? { nil }
    var acceptedDragTypes: [NSPasteboard.PasteboardType] { [] }
    func handleDragUpdated(urls: [URL], strings: [String], pointPt: CGPoint) -> NSDragOperation { [] }
    func handleDragExited() {}
    func handlePerformDrop(urls: [URL], strings: [String], pointPt: CGPoint) -> Bool { false }
}

/// Installs macOS native `NSFontDescriptor.withDesign` resolution into `ZeroKitFontRegistry`
/// so `ZeroKitFontDescriptor.system(design: .monospaced / .serif / .rounded)` resolves genuine
/// Apple SF Mono, New York, and SF Pro Rounded while keeping `ZeroKitCore` 100% AppKit-free.
public enum MacFontResolver {
    private static func nearestNSFontWeight(_ weight: CGFloat) -> NSFont.Weight {
        let candidates: [NSFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        return candidates.min(by: { abs($0.rawValue - weight) < abs($1.rawValue - weight) }) ?? .regular
    }

    public static func installIfNeeded() {
        ZeroKitFontRegistry.installPlatformSystemFontResolver { design, weight, sizePt in
            let nsWeight = nearestNSFontWeight(weight)
            let base = NSFont.systemFont(ofSize: sizePt, weight: nsWeight)
            let nsDesign: NSFontDescriptor.SystemDesign
            switch design {
            case .default: nsDesign = .default
            case .monospaced: nsDesign = .monospaced
            case .serif: nsDesign = .serif
            case .rounded: nsDesign = .rounded
            }
            if nsDesign == .default {
                return base as CTFont
            }
            if let designed = base.fontDescriptor.withDesign(nsDesign),
               let resolved = NSFont(descriptor: designed, size: sizePt) {
                return resolved as CTFont
            }
            return nil
        }
    }
}

/// macOS SF Symbols rasterizer plugged into `ZeroKitCore.GlyphAtlas` without importing AppKit in Core.
public enum MacSymbolRasterizer {
    private static func nsWeight(for role: FontRole) -> NSFont.Weight {
        switch role {
        case .regular, .italic, .mono, .serifRegular: return .regular
        case .medium, .monoMedium, .serifMedium: return .medium
        case .semibold, .serifSemibold: return .semibold
        case .bold, .serifBold: return .bold
        case .heavy: return .heavy
        }
    }

    private static func nsColor(from c: SIMD4<Float>) -> NSColor {
        NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w))
    }

    public static let rasterizer: SymbolRasterizer = { name, pointSize, role, scale in
        styledRasterizer(name, pointSize, role, scale, .monochrome)
    }

    public static let styledRasterizer: StyledSymbolRasterizer = { name, pointSize, role, scale, mode in
        let baseCfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: nsWeight(for: role))
        let cfg: NSImage.SymbolConfiguration
        switch mode {
        case .monochrome:
            cfg = baseCfg.applying(.preferringMonochrome())
        case .hierarchical(let primary):
            cfg = baseCfg.applying(NSImage.SymbolConfiguration(hierarchicalColor: nsColor(from: primary)))
        case .palette(let colors):
            let nsColors = colors.isEmpty ? [NSColor.labelColor] : colors.map(nsColor(from:))
            cfg = baseCfg.applying(NSImage.SymbolConfiguration(paletteColors: nsColors))
        case .multicolor:
            cfg = baseCfg.applying(.preferringMulticolor())
        }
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

/// Adapter bridging a pure-`ZeroKitCore` `ZeroKitSceneController` onto macOS `ZeroKitPageController`.
/// Write your scene once in `ZeroKitCore` and host it identically on macOS and iOS.
@MainActor
public final class ZeroKitMacSceneControllerAdapter: ZeroKitPageController {
    public let sceneController: ZeroKitSceneController
    private var lastPointerPt: CGPoint = .zero

    public init(_ sceneController: ZeroKitSceneController) {
        self.sceneController = sceneController
    }

    public func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        sceneController.step(dt: dt, viewportPt: viewportPt, now: now)
    }

    public func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        let insets = ZeroKitEdgeInsets(
            top: ctx.topSafeAreaPt,
            leading: ctx.leadingSafeAreaPt,
            bottom: 0,
            trailing: ctx.trailingSafeAreaPt
        )
        let input = ZeroKitFrameInput(
            viewportPt: viewportPt,
            safeArea: insets,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hoveredID,
            focusedID: focusedID,
            pressedID: ctx.pressedElementID,
            pointerPt: pointerPt
        )
        sceneController.buildScene(ctx: ctx, input: input)
    }

    public func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        sceneController.handleAction(id: id, pointPt: pointPt, modifiers: modifiers, clickCount: clickCount)
    }

    public func handleHover(id: String?, pointerPt: CGPoint?) {
        if let pt = pointerPt { lastPointerPt = pt }
        sceneController.handleHover(id: id, pointerPt: pointerPt)
    }

    public func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        lastPointerPt = pointPt
        return sceneController.handlePointerDown(pointPt: pointPt, clickCount: clickCount, modifiers: modifiers)
    }

    public func handlePointerDrag(pointPt: CGPoint) {
        lastPointerPt = pointPt
        sceneController.handlePointerDrag(pointPt: pointPt)
    }

    public func handlePointerUp(pointPt: CGPoint) {
        lastPointerPt = pointPt
        sceneController.handlePointerUp(pointPt: pointPt, cancelled: false)
    }

    public func cancelActiveGestures() {
        sceneController.handlePointerUp(pointPt: lastPointerPt, cancelled: true)
    }

    public func handleKeyDown(_ event: KeyEvent) -> Bool {
        sceneController.handleKeyDown(event)
    }

    public func handleVerticalScroll(
        deltaY: Float,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        isPrecise: Bool,
        viewportPt: CGSize
    ) {
        sceneController.handleScroll(
            deltaX: 0,
            deltaY: deltaY,
            isGestureActive: phase == .began || phase == .changed,
            isGestureEnded: phase == .ended || phase == .cancelled,
            isMomentum: momentumPhase == .began || momentumPhase == .changed,
            isDiscrete: !isPrecise && phase == [] && momentumPhase == [],
            viewportPt: viewportPt
        )
    }

    public func handleHorizontalScroll(
        zoneID: String,
        deltaX: Float,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        isPrecise: Bool,
        viewportPt: CGSize
    ) {
        sceneController.handleScroll(
            deltaX: deltaX,
            deltaY: 0,
            isGestureActive: phase == .began || phase == .changed,
            isGestureEnded: phase == .ended || phase == .cancelled,
            isMomentum: momentumPhase == .began || momentumPhase == .changed,
            isDiscrete: !isPrecise && phase == [] && momentumPhase == [],
            viewportPt: viewportPt
        )
    }

    public func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {
        sceneController.handlePinch(
            magnificationDelta: magnificationDelta,
            centerPt: lastPointerPt,
            began: phase == .began,
            ended: phase == .ended || phase == .cancelled
        )
    }

    public var modalMinZOrder: Int? { sceneController.modalMinZOrder }

    public func handleSliderStep(actionID: String, delta: Int) {
        guard delta != 0 else { return }
        let steps = (delta == Int.min) ? 32 : min(32, abs(delta))
        for _ in 0..<steps {
            if delta > 0 {
                sceneController.handleAccessibilityIncrement(id: actionID)
            } else {
                sceneController.handleAccessibilityDecrement(id: actionID)
            }
        }
    }

    public func handleCarouselStep(sectionID: String, delta: Int) {
        guard delta != 0 else { return }
        let steps = (delta == Int.min) ? 32 : min(32, abs(delta))
        for _ in 0..<steps {
            if delta > 0 {
                sceneController.handleAccessibilityIncrement(id: sectionID)
            } else {
                sceneController.handleAccessibilityDecrement(id: sectionID)
            }
        }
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
