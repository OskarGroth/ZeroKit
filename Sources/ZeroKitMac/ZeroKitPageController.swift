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
    public let textPadXPt: CGFloat
    public let textPadYPt: CGFloat?

    public init(
        id: String,
        rectPt: CGRect,
        layout: TextEditorLayout,
        multiline: Bool,
        trailingInsetPt: CGFloat = 0,
        isSecure: Bool = false,
        redactInInspector: Bool = false,
        textPadXPt: CGFloat = 12,
        textPadYPt: CGFloat? = nil
    ) {
        self.id = id
        self.rectPt = rectPt
        self.layout = layout
        self.multiline = multiline
        self.trailingInsetPt = trailingInsetPt
        self.isSecure = isSecure
        self.redactInInspector = redactInInspector
        self.textPadXPt = textPadXPt
        self.textPadYPt = textPadYPt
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
    var isSecure: Bool { get }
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
    var isSecure: Bool { false }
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
    /// Distance in points from the trailing edge (right in LTR, left in RTL) reserved for trailing chrome
    /// such as an inspector or side panel, shifting the overlay scrollbar track, knob, and hit area inward.
    public var trailingInsetPt: CGFloat

    public init(
        offset: Float,
        contentExtent: Float,
        viewportExtent: Float,
        topInsetPt: CGFloat = 0,
        bottomInsetPt: CGFloat = 0
    ) {
        self.init(
            offset: offset,
            contentExtent: contentExtent,
            viewportExtent: viewportExtent,
            topInsetPt: topInsetPt,
            bottomInsetPt: bottomInsetPt,
            trailingInsetPt: 0
        )
    }

    public init(
        offset: Float,
        contentExtent: Float,
        viewportExtent: Float,
        topInsetPt: CGFloat = 0,
        bottomInsetPt: CGFloat = 0,
        trailingInsetPt: CGFloat
    ) {
        self.offset = offset
        self.contentExtent = contentExtent
        self.viewportExtent = viewportExtent
        self.topInsetPt = topInsetPt
        self.bottomInsetPt = bottomInsetPt
        self.trailingInsetPt = trailingInsetPt
    }

    public init(
        offset: CGFloat,
        contentExtent: CGFloat,
        viewportExtent: CGFloat,
        topInsetPt: CGFloat = 0,
        bottomInsetPt: CGFloat = 0
    ) {
        self.init(
            offset: offset,
            contentExtent: contentExtent,
            viewportExtent: viewportExtent,
            topInsetPt: topInsetPt,
            bottomInsetPt: bottomInsetPt,
            trailingInsetPt: 0
        )
    }

    public init(
        offset: CGFloat,
        contentExtent: CGFloat,
        viewportExtent: CGFloat,
        topInsetPt: CGFloat = 0,
        bottomInsetPt: CGFloat = 0,
        trailingInsetPt: CGFloat
    ) {
        self.offset = Float(offset)
        self.contentExtent = Float(contentExtent)
        self.viewportExtent = Float(viewportExtent)
        self.topInsetPt = topInsetPt
        self.bottomInsetPt = bottomInsetPt
        self.trailingInsetPt = trailingInsetPt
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

// MARK: - Modular Capability Protocols for macOS ZeroKit Surfaces

/// Core 3-method rendering and action contract for a macOS ZeroKit surface.
@MainActor
public protocol ZeroKitMacSceneHost: AnyObject {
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
}

/// Optional pointer, hover, cursor, and window-drag capabilities.
@MainActor
public protocol ZeroKitPointerInputHandling: AnyObject {
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool
    func handlePointerDrag(pointPt: CGPoint)
    func handlePointerUp(pointPt: CGPoint)
    func handleHover(id: String?, pointerPt: CGPoint?)
    func cancelActiveGestures()
    func preferredCursor(for hoveredID: String?, pointPt: CGPoint) -> NSCursor?
    func isWindowDragRegion(pointPt: CGPoint) -> Bool
}

public extension ZeroKitPointerInputHandling {
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { false }
    func handlePointerDrag(pointPt: CGPoint) {}
    func handlePointerUp(pointPt: CGPoint) {}
    func handleHover(id: String?, pointerPt: CGPoint?) {}
    func cancelActiveGestures() {}
    func preferredCursor(for hoveredID: String?, pointPt: CGPoint) -> NSCursor? { nil }
    func isWindowDragRegion(pointPt: CGPoint) -> Bool { false }
}

/// Optional trackpad/wheel scroll, pinch-zoom, scroll-to-visible, and overlay scrollbar capabilities.
@MainActor
public protocol ZeroKitScrollInputHandling: AnyObject {
    /// Handles vertical scroll input from trackpad or mouse wheel.
    ///
    /// - Parameter deltaY: Already sign-normalized by `ZeroKitCanvasView` from `NSEvent.scrollingDeltaY`
    ///   (honoring the user's macOS Natural vs. Traditional scrolling preference): positive `deltaY` scrolls
    ///   downward (increases `ScrollAxisState.offset`). Pass `delta: deltaY` directly into
    ///   `ScrollAxisState.applyScrollInput` — do **not** negate it again.
    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize)
    /// Handles horizontal scroll input inside a registered horizontal scroll zone.
    ///
    /// - Parameter deltaX: Already sign-normalized by `ZeroKitCanvasView` from `NSEvent.scrollingDeltaX`
    ///   (positive `deltaX` scrolls right / increases `ScrollAxisState.offset`). Pass `delta: deltaX`
    ///   directly (or scaled by `-1` only for explicit RTL layout inversion).
    func handleHorizontalScroll(zoneID: String, deltaX: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize)
    func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double)
    func scrollRegionToVisible(regionID: String, viewportPt: CGSize) -> Bool
    var verticalScrollIndicatorState: ScrollIndicatorState? { get }
    func handleVerticalScrollIndicatorDrag(toOffset offset: Float, viewportPt: CGSize)
}

public extension ZeroKitScrollInputHandling {
    func handleVerticalScroll(deltaY: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {}
    func handleHorizontalScroll(zoneID: String, deltaX: Float, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase, isPrecise: Bool, viewportPt: CGSize) {}
    func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {}
    func scrollRegionToVisible(regionID: String, viewportPt: CGSize) -> Bool { false }
    var verticalScrollIndicatorState: ScrollIndicatorState? { nil }
    func handleVerticalScrollIndicatorDrag(toOffset offset: Float, viewportPt: CGSize) {}
}

/// Optional keyboard shortcuts, responder commands, modal gating, context menus, Quick Look, and read-only copy.
@MainActor
public protocol ZeroKitKeyboardInputHandling: AnyObject {
    func handleKeyDown(_ event: KeyEvent) -> Bool
    func handleNativeKeyDown(_ event: NSEvent, focusedElementID: inout String?) -> Bool
    func handleCommandSelector(_ selector: Selector, focusedElementID: inout String?) -> Bool
    func handleResignFirstResponder()
    var isModalOverlayOpen: Bool { get }
    var modalMinZOrder: Int? { get }
    func canCopyReadOnlySelection() -> Bool
    func copyReadOnlySelection() -> Bool
    func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu?
    var prefersPureMetalContextMenu: Bool { get }
    func handleQuickLook(at pointPt: CGPoint) -> Bool
}

public extension ZeroKitKeyboardInputHandling {
    func handleKeyDown(_ event: KeyEvent) -> Bool { false }
    func handleNativeKeyDown(_ event: NSEvent, focusedElementID: inout String?) -> Bool { false }
    func handleCommandSelector(_ selector: Selector, focusedElementID: inout String?) -> Bool { false }
    func handleResignFirstResponder() {}
    var isModalOverlayOpen: Bool { false }
    var modalMinZOrder: Int? { nil }
    func canCopyReadOnlySelection() -> Bool { false }
    func copyReadOnlySelection() -> Bool { false }
    func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? { defaultMenu }
    var prefersPureMetalContextMenu: Bool { true }
    func handleQuickLook(at pointPt: CGPoint) -> Bool { false }
}

/// Optional pure-Metal text input hosting (`TextFieldGroup`, `ActiveTextInputContext`, or custom `ZeroKitTextInputDelegate`).
///
/// For multi-field forms, override `var textFieldGroup: TextFieldGroup?` alone and all 4 editor hooks
/// (`activeTextInputContext`, `readActiveTextEditor`, `mutateActiveTextEditor`, `textEditorContext(forRegionID:)`)
/// wire automatically with zero boilerplate.
@MainActor
public protocol ZeroKitTextInputHosting: AnyObject {
    var textFieldGroup: TextFieldGroup? { get }
    var activeTextInputContext: ActiveTextInputContext? { get }
    func readActiveTextEditor() -> TextEditorState?
    func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void)
    func handleTextInputSubmit()
    func textEditorContext(forRegionID id: String) -> (state: TextEditorState, ctx: ActiveTextInputContext)?
    var textInputDelegate: ZeroKitTextInputDelegate? { get }
}

public extension ZeroKitTextInputHosting {
    var textFieldGroup: TextFieldGroup? { nil }
    var activeTextInputContext: ActiveTextInputContext? { textFieldGroup?.activeTextInputContext }
    func readActiveTextEditor() -> TextEditorState? { textFieldGroup?.readActiveEditor() }
    func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { textFieldGroup?.mutateActiveEditor(mutate) }
    func handleTextInputSubmit() {
        _ = textFieldGroup?.submitFocused()
    }
    func textEditorContext(forRegionID id: String) -> (state: TextEditorState, ctx: ActiveTextInputContext)? {
        if let group = textFieldGroup, let resolved = group.textEditorContext(forRegionID: id) {
            return resolved
        }
        guard let ctx = activeTextInputContext, ctx.id == id, let st = readActiveTextEditor() else { return nil }
        return (st, ctx)
    }
    var textInputDelegate: ZeroKitTextInputDelegate? { nil }
}

/// Optional VoiceOver metadata, focus callbacks, custom actions/rotors, adjustable controls, and AX display prefs.
@MainActor
public protocol ZeroKitAccessibilityHosting: AnyObject {
    var accessibilityPageTitle: String? { get }
    var accessibilityContainerRole: NSAccessibility.Role { get }
    func handleAccessibilityFocusChanged(to elementID: String?)
    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)]
    var accessibilityCustomRotors: [ZeroKitAXRotorKind] { get }
    func accessibilityRotorTargetIDs(for kind: ZeroKitAXRotorKind) -> [String]?
    func handleAdjustableStep(groupID: String, delta: Int)
    func handleSliderStep(actionID: String, delta: Int)
    func handleSystemPreferencesChanged(reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool)
}

public extension ZeroKitAccessibilityHosting {
    var accessibilityPageTitle: String? { nil }
    var accessibilityContainerRole: NSAccessibility.Role { .group }
    func handleAccessibilityFocusChanged(to elementID: String?) {
        if let hosting = self as? ZeroKitTextInputHosting {
            hosting.textFieldGroup?.handleFocusChanged(to: elementID)
        }
    }
    func accessibilityCustomActions(for actionID: String) -> [(name: String, handler: () -> Bool)] { [] }
    var accessibilityCustomRotors: [ZeroKitAXRotorKind] { [.headings, .links, .textFields] }
    func accessibilityRotorTargetIDs(for kind: ZeroKitAXRotorKind) -> [String]? { nil }
    func handleAdjustableStep(groupID: String, delta: Int) {}
    func handleSliderStep(actionID: String, delta: Int) {}
    func handleSystemPreferencesChanged(reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool) {}
}

/// Optional macOS desktop shell hooks (titlebar safe area, scroll-edge pocket, backdrop, live overlay hosts, video cadence).
@MainActor
public protocol ZeroKitDesktopChromeHosting: AnyObject {
    var minimumTopSafeAreaPt: CGFloat { get }
    var topScrollEdgeScrollOffsetY: CGFloat? { get }
    var topScrollEdgeBarHeightPt: CGFloat { get }
    var behindWindowBackdropSpec: (rectPt: CGRect, cornerRadiusPt: CGFloat)? { get }
    var ignoresSafeAreaHoverExclusion: Bool { get }
    func hitTestContains(pointPt: CGPoint) -> Bool
    func handleVisibilityChanged(isVisible: Bool)
    var hasLiveOverlayHosts: Bool { get }
    func syncLiveOverlayHosts(mirrorContainer: NSView, sceneContainer: NSView, scene: RenderScene)
    func teardownLiveOverlayHosts(mirrorContainer: NSView?, sceneContainer: NSView?)
    var hasActiveVideo: Bool { get }
    func hasNewVideoFrame(at hostTime: CFTimeInterval) -> Bool
}

public extension ZeroKitDesktopChromeHosting {
    var minimumTopSafeAreaPt: CGFloat { 0 }
    var topScrollEdgeScrollOffsetY: CGFloat? { nil }
    var topScrollEdgeBarHeightPt: CGFloat { 52 }
    var behindWindowBackdropSpec: (rectPt: CGRect, cornerRadiusPt: CGFloat)? { nil }
    var ignoresSafeAreaHoverExclusion: Bool { false }
    func hitTestContains(pointPt: CGPoint) -> Bool { true }
    func handleVisibilityChanged(isVisible: Bool) {}
    var hasLiveOverlayHosts: Bool { false }
    func syncLiveOverlayHosts(mirrorContainer: NSView, sceneContainer: NSView, scene: RenderScene) {}
    func teardownLiveOverlayHosts(mirrorContainer: NSView?, sceneContainer: NSView?) {}
    var hasActiveVideo: Bool { false }
    func hasNewVideoFrame(at hostTime: CFTimeInterval) -> Bool { true }
}

/// Optional macOS drag-and-drop hooks.
@MainActor
public protocol ZeroKitDragDropHosting: AnyObject {
    /// Pasteboard types this controller accepts for drag-and-drop (e.g. `[.fileURL, .string]`).
    /// Empty by default (canvas does not register as a drop target unless opted in).
    var acceptedDragTypes: [NSPasteboard.PasteboardType] { get }
    func handleDragUpdated(urls: [URL], strings: [String], pointPt: CGPoint) -> NSDragOperation
    func handleDragExited()
    func handlePerformDrop(urls: [URL], strings: [String], pointPt: CGPoint) -> Bool
}

public extension ZeroKitDragDropHosting {
    var acceptedDragTypes: [NSPasteboard.PasteboardType] { [] }
    func handleDragUpdated(urls: [URL], strings: [String], pointPt: CGPoint) -> NSDragOperation { [] }
    func handleDragExited() {}
    func handlePerformDrop(urls: [URL], strings: [String], pointPt: CGPoint) -> Bool { false }
}

/// Composed macOS controller interface hosted by `ZeroKitCanvasView`.
///
/// Only the 3 `ZeroKitMacSceneHost` methods (`step`, `buildScene`, `handleAction`) are required;
/// every other capability protocol ships clean default implementations.
@MainActor
public protocol ZeroKitPageController:
    ZeroKitMacSceneHost,
    ZeroKitPointerInputHandling,
    ZeroKitScrollInputHandling,
    ZeroKitKeyboardInputHandling,
    ZeroKitTextInputHosting,
    ZeroKitAccessibilityHosting,
    ZeroKitDesktopChromeHosting,
    ZeroKitDragDropHosting {}

/// Installs macOS native `NSFontDescriptor.withDesign` resolution into `FontRegistry`
/// so `FontDescriptor.system(design: .monospaced / .serif / .rounded)` resolves genuine
/// Apple SF Mono, New York, and SF Pro Rounded while keeping `ZeroKitCore` 100% AppKit-free.
public enum MacFontResolver {
    private static func nearestNSFontWeight(_ weight: CGFloat) -> NSFont.Weight {
        let candidates: [NSFont.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        return candidates.min(by: { abs($0.rawValue - weight) < abs($1.rawValue - weight) }) ?? .regular
    }

    public static func installIfNeeded() {
        FontRegistry.installPlatformSystemFontResolver { design, weight, sizePt in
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
        let insets = DirectionalInsets(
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
        sceneController.handleHorizontalScroll(
            zoneID: zoneID,
            deltaX: deltaX,
            isGestureActive: phase == .began || phase == .changed,
            isGestureEnded: phase == .ended || phase == .cancelled,
            isMomentum: momentumPhase == .began || momentumPhase == .changed,
            isDiscrete: !isPrecise && phase == [] && momentumPhase == [],
            viewportPt: viewportPt
        )
    }

    internal func setPointerLocationForPinch(_ pointPt: CGPoint) {
        lastPointerPt = pointPt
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
    public var textFieldGroup: TextFieldGroup? { sceneController.textFieldGroup }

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

    public func handleAdjustableStep(groupID: String, delta: Int) {
        guard delta != 0 else { return }
        let steps = (delta == Int.min) ? 32 : min(32, abs(delta))
        for _ in 0..<steps {
            if delta > 0 {
                sceneController.handleAccessibilityIncrement(id: groupID)
            } else {
                sceneController.handleAccessibilityDecrement(id: groupID)
            }
        }
    }
}
#endif
