import CoreGraphics
import Foundation

/// Platform-neutral directional safe-area insets in points (`NSEdgeInsets` / `UIEdgeInsets` independent).
public struct DirectionalInsets: Equatable, Sendable {
    public var top: CGFloat
    public var leading: CGFloat
    public var bottom: CGFloat
    public var trailing: CGFloat

    public static let zero = DirectionalInsets(top: 0, leading: 0, bottom: 0, trailing: 0)

    public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    /// Returns the inset content rectangle inside `viewportPt`.
    public func insetRect(in viewportPt: CGSize) -> CGRect {
        let x = max(0, leading)
        let y = max(0, top)
        let w = max(0, viewportPt.width - leading - trailing)
        let h = max(0, viewportPt.height - top - bottom)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

/// Compatibility alias for `DirectionalInsets`.

/// Platform-neutral per-frame input state passed to `ZeroKitSceneController.buildScene(ctx:input:)`.
public struct ZeroKitFrameInput: Sendable {
    public let viewportPt: CGSize
    public let safeArea: DirectionalInsets
    public let scale: Float
    public let isLightMode: Bool
    public let hoveredID: String?
    public let focusedID: String?
    public let pressedID: String?
    public let pointerPt: CGPoint?

    public init(
        viewportPt: CGSize,
        safeArea: DirectionalInsets = .zero,
        scale: Float = 2.0,
        isLightMode: Bool = false,
        hoveredID: String? = nil,
        focusedID: String? = nil,
        pressedID: String? = nil,
        pointerPt: CGPoint? = nil
    ) {
        self.viewportPt = viewportPt
        self.safeArea = safeArea
        self.scale = scale
        self.isLightMode = isLightMode
        self.hoveredID = hoveredID
        self.focusedID = focusedID
        self.pressedID = pressedID
        self.pointerPt = pointerPt
    }
}

/// Unified cross-platform scene controller protocol living inside pure `ZeroKitCore` (zero AppKit / UIKit / SwiftUI).
///
/// Write your UI scene controller ONCE conforming to `ZeroKitSceneController` and attach it directly to:
/// - macOS: `canvasView.setSceneController(myController)` (`ZeroKitMac`)
/// - iOS / iPadOS: `iosCanvasView.setSceneController(myController)` (`ZeroKitIOS`)
/// - Headless tests: `TestHarness(controller: ZeroKitMacSceneControllerAdapter(myController))`
@MainActor
public protocol ZeroKitSceneController: AnyObject {
    /// Advances animations/physics by `dt` seconds. Return `false` once settled so the display link drops to `0 Hz`.
    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool

    /// Emits the frame's GPU primitives, text, symbols, and semantic `HitRegion`s into `ctx`.
    func buildScene(ctx: RenderContext, input: ZeroKitFrameInput)

    /// Dispatched when a registered `HitRegion` is clicked (macOS), tapped (iOS), or activated via keyboard/VoiceOver.
    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int)

    /// Optional raw pointer/touch down handler. Return `true` to claim drag tracking until pointer up.
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool
    func handlePointerDrag(pointPt: CGPoint)
    func handlePointerUp(pointPt: CGPoint, cancelled: Bool)

    /// Optional hover update (macOS mouse move / iPadOS pointer hover).
    func handleHover(id: String?, pointerPt: CGPoint?)

    /// Optional hardware/software key down handler. Return `true` if handled.
    func handleKeyDown(_ event: KeyEvent) -> Bool

    /// Optional platform-neutral scroll delta (trackpad, wheel, or touch scroll).
    func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize)

    /// Optional zoned horizontal scroll delta (forwarded when the pointer is over a registered horizontal `ScrollZone`).
    /// Defaults to forwarding `(deltaX, 0)` to `handleScroll(...)`.
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize)

    /// Optional semantic scroll-offset query (`CGPoint(x: scrollX.semanticTargetOffset, y: scrollY.semanticTargetOffset)`)
    /// used by VoiceOver `accessibilityScroll` to detect clamped boundaries and return `false` at limits.
    /// Return `nil` if the controller does not report semantic offsets (legacy dispatch fallback).
    func currentScrollOffsetPt() -> CGPoint?

    /// Optional accessibility page-scroll handler. Return `true` only when the scroll destination actually
    /// moved in the requested direction so VoiceOver plays native boundary feedback at clamped limits.
    func handleAccessibilityScroll(deltaX: Float, deltaY: Float, viewportPt: CGSize) -> Bool

    /// Optional pinch zoom (`magnificationDelta` = relative scale delta, `0` = no change).
    func handlePinch(magnificationDelta: Float, centerPt: CGPoint, began: Bool, ended: Bool)

    /// Minimum z-order when a modal overlay is active (gates background hits, focus, and VoiceOver).
    var modalMinZOrder: Int? { get }

    /// Optional VoiceOver adjustable increment/decrement handlers (`AXRole.slider`, `AXRole.carousel`).
    func handleAccessibilityIncrement(id: String)
    func handleAccessibilityDecrement(id: String)

    /// Optional multi-field `TextFieldGroup` hosted by this scene.
    /// When non-nil, macOS (`ZeroKitMacSceneControllerAdapter`) automatically wires IME,
    /// Tab/Shift-Tab focus routing, per-field VoiceOver text queries, and secure redaction.
    var textFieldGroup: TextFieldGroup? { get }
}

public extension ZeroKitSceneController {
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { false }
    func handlePointerDrag(pointPt: CGPoint) {}
    func handlePointerUp(pointPt: CGPoint, cancelled: Bool) {}
    func handleHover(id: String?, pointerPt: CGPoint?) {}
    func handleKeyDown(_ event: KeyEvent) -> Bool { false }
    func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {}
    func handleHorizontalScroll(zoneID: String, deltaX: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
        handleScroll(
            deltaX: deltaX,
            deltaY: 0,
            isGestureActive: isGestureActive,
            isGestureEnded: isGestureEnded,
            isMomentum: isMomentum,
            isDiscrete: isDiscrete,
            viewportPt: viewportPt
        )
    }
    func currentScrollOffsetPt() -> CGPoint? { nil }
    func handleAccessibilityScroll(deltaX: Float, deltaY: Float, viewportPt: CGSize) -> Bool {
        guard let before = currentScrollOffsetPt() else {
            // Static scenes (no `currentScrollOffsetPt()`) must return `false` so VoiceOver
            // does not falsely announce scrolling. Scrollable scenes without offset reporting
            // should override `handleAccessibilityScroll` directly.
            return false
        }
        handleScroll(
            deltaX: deltaX,
            deltaY: deltaY,
            isGestureActive: false,
            isGestureEnded: true,
            isMomentum: false,
            isDiscrete: true,
            viewportPt: viewportPt
        )
        guard let after = currentScrollOffsetPt() else {
            return false
        }
        if abs(deltaY) > 0.01 {
            let movedY = Float(after.y - before.y)
            return deltaY > 0 ? (movedY > 0.01) : (movedY < -0.01)
        }
        if abs(deltaX) > 0.01 {
            let movedX = Float(after.x - before.x)
            return deltaX > 0 ? (movedX > 0.01) : (movedX < -0.01)
        }
        return false
    }
    func handlePinch(magnificationDelta: Float, centerPt: CGPoint, began: Bool, ended: Bool) {}
    var modalMinZOrder: Int? { nil }
    func handleAccessibilityIncrement(id: String) {}
    func handleAccessibilityDecrement(id: String) {}
    var textFieldGroup: TextFieldGroup? { nil }
}
