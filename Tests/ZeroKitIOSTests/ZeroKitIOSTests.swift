#if os(iOS)
import CoreGraphics
import Foundation
import Metal
import SwiftUI
import UIKit
import XCTest
@testable import ZeroKitCore
@testable import ZeroKitIOS

@MainActor
final class ZeroKitIOSTests: XCTestCase {
    private final class MockSceneController: ZeroKitSceneController {
        var pointerDownPoints: [CGPoint] = []
        var scrollDeltas: [(Float, Float, Bool)] = []
        var modalZ: Int? = nil

        var modalMinZOrder: Int? { modalZ }

        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

        func buildScene(ctx: RenderContext, input: ZeroKitFrameInput) {
            ctx.registerHit(HitRegion(
                id: "btn_1",
                rectPt: CGRect(x: 20, y: 20, width: 120, height: 44),
                zOrder: 10,
                role: .button,
                label: "Action"
            ))
        }

        func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}

        func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
            pointerDownPoints.append(pointPt)
            return false
        }

        func handleScroll(deltaX: Float, deltaY: Float, isGestureActive: Bool, isGestureEnded: Bool, isMomentum: Bool, isDiscrete: Bool, viewportPt: CGSize) {
            scrollDeltas.append((deltaX, deltaY, isGestureEnded))
        }
    }

    private final class SpyInputDelegate: NSObject, UITextInputDelegate {
        var textWillChangeCount = 0
        var textDidChangeCount = 0
        var selectionWillChangeCount = 0
        var selectionDidChangeCount = 0

        func selectionWillChange(_ textInput: (any UITextInput)?) { selectionWillChangeCount += 1 }
        func selectionDidChange(_ textInput: (any UITextInput)?) { selectionDidChangeCount += 1 }
        func textWillChange(_ textInput: (any UITextInput)?) { textWillChangeCount += 1 }
        func textDidChange(_ textInput: (any UITextInput)?) { textDidChangeCount += 1 }
        @available(iOS 18.4, *)
        func conversationContext(_ context: UIConversationContext?, didChange textInput: (any UITextInput)?) {}
    }

    func testLifecycleGPUSuspensionAndForegroundResume() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let pool = try CompositorSharedResources.makeIsolated(for: dev)
        let canvas = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), sharedPool: pool)
        let texPool = canvas.sharedTexturePool

        XCTAssertFalse(texPool.isGPUWorkSuspended)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertTrue(texPool.isGPUWorkSuspended, "Entering background must suspend shared TexturePool GPU submissions")

        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertFalse(texPool.isGPUWorkSuspended, "willEnterForeground must resume shared TexturePool GPU submissions")

        // Pool-lifetime lifecycle observer must keep working even after the last canvas view is deallocated
        let detachedPool = try CompositorSharedResources.makeIsolated(for: dev)
        let detachedTexPool = detachedPool.sharedTexturePool()
        do {
            let tempCanvas = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), sharedPool: detachedPool)
            XCTAssertFalse(tempCanvas.sharedTexturePool.isGPUWorkSuspended)
        }
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertTrue(detachedPool.isGPUWorkSuspended && detachedTexPool.isGPUWorkSuspended, "Background suspension must still fire when all canvas views are released")
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertFalse(detachedPool.isGPUWorkSuspended || detachedTexPool.isGPUWorkSuspended, "Foreground resume must still fire when all canvas views are released")

        // Attaching a fresh foreground canvas reconciles an already-suspended pool back to active
        detachedPool.suspendGPUWork()
        XCTAssertTrue(detachedPool.isGPUWorkSuspended)
        _ = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), sharedPool: detachedPool)
        XCTAssertFalse(detachedPool.isGPUWorkSuspended, "New foreground canvas must reconcile a previously suspended pool")
    }

    func testNonEditingKeyboardFocusModalDismissAndStaticAXScroll() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let pool = try CompositorSharedResources.makeIsolated(for: dev)
        let canvas = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), sharedPool: pool)
        let sc = MockSceneController()
        canvas.setSceneController(sc)

        // Hardware keyboard navigation focus works without a textInputDelegate, and keeps software keyboard hidden
        XCTAssertTrue(canvas.canBecomeFirstResponder)
        XCTAssertNotNil(canvas.inputView, "Non-editing canvas must supply an empty inputView so software keyboard stays hidden")

        // Static scene without currentScrollOffsetPt() must report false to VoiceOver accessibilityScroll
        XCTAssertFalse(canvas.accessibilityScroll(.down), "Static scene must not falsely report VoiceOver scroll success")

        // Modal outside-tap route reaches sceneController.handlePointerDown so OverlayManager can dismiss modals
        sc.modalZ = 100
        let adapter = try XCTUnwrap(canvas.controller as? ZeroKitIOSSceneControllerAdapter)
        _ = adapter.handleModalOutsideTap(at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(sc.pointerDownPoints.count, 1)

        // Scroll forwarding reaches cross-platform scene controller
        adapter.handleScroll(deltaX: 0, deltaY: 42, isGestureActive: true, isGestureEnded: false, isMomentum: false, isDiscrete: false, viewportPt: canvas.bounds.size)
        XCTAssertEqual(sc.scrollDeltas.count, 1)
        XCTAssertEqual(sc.scrollDeltas[0].1, 42, accuracy: 0.01)
    }

    /// A claimed control touch must end through `handleTouchEnded` alone. Falling through to `handleTap` as well
    /// toggled a tapped switch twice, back to where it started.
    func testClaimedTouchDoesNotAlsoActivateTap() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        final class FakeTouch: UITouch {
            let point: CGPoint
            init(_ point: CGPoint) { self.point = point; super.init() }
            override func location(in view: UIView?) -> CGPoint { point }
            override var timestamp: TimeInterval { 1 }
        }
        final class ClaimingController: ZeroKitIOSPageController {
            var claims = true
            var claimIsPassive = false
            var events: [String] = []
            func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, safeArea: UIEdgeInsets, scale: Float, isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {
                ctx.registerHit(HitRegion(id: "sw", rectPt: CGRect(x: 20, y: 20, width: 120, height: 44), zOrder: 10, role: .toggle, label: "Switch"))
            }
            func handleTap(id: String, pointPt: CGPoint) { events.append("tap") }
            func handleTouchBegan(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval) -> Bool { claims }
            func handleTouchEnded(id: ObjectIdentifier, pointPt: CGPoint, time: CFTimeInterval, cancelled: Bool) { events.append(cancelled ? "cancelled" : "ended") }
            func claimedTouchAllowsTap(id: ObjectIdentifier, pointPt: CGPoint) -> Bool { claimIsPassive }
        }
        let canvas = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), sharedPool: CompositorSharedResources.makeIsolated(for: dev))
        let ctrl = ClaimingController()
        canvas.controller = ctrl
        let ctx = RenderContext(atlas: canvas.compositor.atlas)
        ctx.beginFrame(viewportPt: canvas.bounds.size, scale: 2, isLightMode: false, time: 0)
        ctrl.buildScene(ctx: ctx, viewportPt: canvas.bounds.size, safeArea: .zero, scale: 2, isLightMode: false, activeTouchPt: nil, pressedID: nil)
        canvas.lastScene = ctx.finishScene()

        func tap() -> [String] {
            ctrl.events = []
            let touch = FakeTouch(CGPoint(x: 60, y: 40))
            canvas.touchesBegan([touch], with: nil)
            canvas.touchesEnded([touch], with: nil)
            return ctrl.events
        }
        XCTAssertEqual(tap(), ["ended"], "A claimed control touch must not also tap")
        ctrl.claimIsPassive = true
        XCTAssertEqual(tap(), ["ended", "tap"], "Passive scroll claims opt back into the tap")
        ctrl.claims = false
        XCTAssertEqual(tap(), ["tap"])
    }

    func testTextInputCharacterRangeVerticalNavMultilineSelectionAndSecureIME() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let pool = try CompositorSharedResources.makeIsolated(for: dev)
        let canvas = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), sharedPool: pool)

        let group = TextFieldGroup()
        let notesText = "Hello 🚀\nSecond line\nThird line"
        group.register(TextFieldDescriptor(id: "notes", label: "Notes", placeholder: "Notes", multiline: true), initialText: notesText)
        group.register(TextFieldDescriptor(id: "pin", label: "PIN", placeholder: "PIN", isSecure: true))
        group.focus("notes")

        // Lay out the multiline field so layout.lines + renderedGeometry are populated
        let layout = TextEditorLayout.compute(
            text: notesText,
            atlas: canvas.compositor.atlas,
            role: .regular,
            fontSizePt: 15,
            lineHeightPt: 20,
            maxWidthPt: 240,
            multiline: true
        )
        group.recordRenderedLayout(id: "notes", rectPt: CGRect(x: 20, y: 40, width: 260, height: 120), layout: layout)

        let bridge = ZeroKitIOSTextFieldGroupDelegate(group: group, canvasView: canvas)
        final class TextHostCtrl: ZeroKitIOSPageController {
            let delegate: ZeroKitIOSTextInputDelegate
            init(delegate: ZeroKitIOSTextInputDelegate) { self.delegate = delegate }
            var textInputDelegate: ZeroKitIOSTextInputDelegate? { delegate }
            func step(dt: Float, viewportPt: CGSize, safeArea: UIEdgeInsets, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, viewportPt: CGSize, safeArea: UIEdgeInsets, scale: Float, isLightMode: Bool, activeTouchPt: CGPoint?, pressedID: String?) {}
            func handleTap(id: String, pointPt: CGPoint) {}
        }
        let hostCtrl = TextHostCtrl(delegate: bridge)
        canvas.controller = hostCtrl

        // 1. Editing canvas returns nil inputView so UIKit presents the normal software keyboard
        XCTAssertNil(canvas.inputView)

        // 2. characterRange(at:) returns non-empty enclosing composed-character range (including 2-unit emoji)
        let emojiCaret = bridge.caretRectInViewPt(forUTF16Offset: 6) // start of 🚀
        let charRange = try XCTUnwrap(canvas.characterRange(at: CGPoint(x: emojiCaret.minX + 1, y: emojiCaret.midY)) as? ZeroKitIOSTextRange)
        XCTAssertGreaterThan(charRange.nsRange.length, 0, "characterRange(at:) must return an enclosing non-empty composed range")

        // 3. Vertical navigation moves to line 2 instead of shifting horizontally by 1 UTF-16 unit
        let startPos = ZeroKitIOSTextPosition(offset: 1)
        let downPos = try XCTUnwrap(canvas.position(from: startPos, in: .down, offset: 1) as? ZeroKitIOSTextPosition)
        XCTAssertGreaterThan(downPos.offset, 8, "Moving .down 1 line must jump past the first line newline")

        // 4. Multiline selectionRects(for:) emits per-line rectangles (one per visual line)
        let multiRange = ZeroKitIOSTextRange(location: 2, length: 20)
        let selRects = canvas.selectionRects(for: multiRange)
        XCTAssertGreaterThanOrEqual(selRects.count, 2, "Multiline selection must emit distinct per-line rects")
        XCTAssertGreaterThan(selRects[0].rect.width, 10, "Line 1 selection rect must span line text, not a 2pt caret strip")

        // 4b. Soft-wrapped line selection starting at wrap boundary must NOT emit a phantom fragment on the previous line
        let wrappedText = "alpha beta gamma delta epsilon zeta eta theta"
        group.register(TextFieldDescriptor(id: "wrap", label: "Wrap", placeholder: "", multiline: true), initialText: wrappedText)
        group.focus("wrap")
        let wrapLayout = TextEditorLayout.compute(
            text: wrappedText,
            atlas: canvas.compositor.atlas,
            role: .regular,
            fontSizePt: 15,
            lineHeightPt: 20,
            maxWidthPt: 90,
            multiline: true
        )
        XCTAssertGreaterThanOrEqual(wrapLayout.lines.count, 2, "Narrow maxWidthPt must trigger soft wrapping")
        group.recordRenderedLayout(id: "wrap", rectPt: CGRect(x: 20, y: 40, width: 120, height: 120), layout: wrapLayout)
        let wrapBoundary = wrapLayout.lines[1].utf16Range.lowerBound
        let wrapFrags = bridge.selectionFragmentsInViewPt(forUTF16Range: NSRange(location: wrapBoundary, length: 5))
        XCTAssertEqual(wrapFrags.count, 1, "Selection starting at a soft-wrap boundary must only emit a fragment on line 2, never a phantom fragment on line 1")
        XCTAssertTrue(wrapFrags[0].containsStart)
        XCTAssertTrue(wrapFrags[0].containsEnd)

        // 4c. Hard-newline selections preserve UIKit containsStart & containsEnd markers (a\nb, newline-only, empty paragraph, trailing newline)
        let hardText = "a\nb"
        group.register(TextFieldDescriptor(id: "hard", label: "Hard", placeholder: "", multiline: true), initialText: hardText)
        group.focus("hard")
        let hardLayout = TextEditorLayout.compute(text: hardText, atlas: canvas.compositor.atlas, role: .regular, fontSizePt: 15, lineHeightPt: 20, maxWidthPt: 200, multiline: true)
        group.recordRenderedLayout(id: "hard", rectPt: CGRect(x: 20, y: 40, width: 200, height: 120), layout: hardLayout)
        let abNewline = bridge.selectionFragmentsInViewPt(forUTF16Range: NSRange(location: 0, length: 2))
        XCTAssertEqual(abNewline.count, 1)
        XCTAssertTrue(abNewline[0].containsStart)
        XCTAssertTrue(abNewline[0].containsEnd, "Selection ending right after a hard newline must mark containsEnd on that line")
        let nlOnly = bridge.selectionFragmentsInViewPt(forUTF16Range: NSRange(location: 1, length: 1))
        XCTAssertEqual(nlOnly.count, 1)
        XCTAssertTrue(nlOnly[0].containsStart)
        XCTAssertTrue(nlOnly[0].containsEnd, "Newline-only selection must mark both containsStart and containsEnd")

        let emptyParaText = "a\n\nb"
        group.register(TextFieldDescriptor(id: "emptypara", label: "EP", placeholder: "", multiline: true), initialText: emptyParaText)
        group.focus("emptypara")
        let epLayout = TextEditorLayout.compute(text: emptyParaText, atlas: canvas.compositor.atlas, role: .regular, fontSizePt: 15, lineHeightPt: 20, maxWidthPt: 200, multiline: true)
        group.recordRenderedLayout(id: "emptypara", rectPt: CGRect(x: 20, y: 40, width: 200, height: 120), layout: epLayout)
        let epFrags = bridge.selectionFragmentsInViewPt(forUTF16Range: NSRange(location: 0, length: 3))
        XCTAssertEqual(epFrags.count, 2)
        XCTAssertTrue(epFrags.first?.containsStart == true)
        XCTAssertTrue(epFrags.last?.containsEnd == true)

        let trailText = "a\n"
        group.register(TextFieldDescriptor(id: "trail", label: "Trail", placeholder: "", multiline: true), initialText: trailText)
        group.focus("trail")
        let trailLayout = TextEditorLayout.compute(text: trailText, atlas: canvas.compositor.atlas, role: .regular, fontSizePt: 15, lineHeightPt: 20, maxWidthPt: 200, multiline: true)
        group.recordRenderedLayout(id: "trail", rectPt: CGRect(x: 20, y: 40, width: 200, height: 120), layout: trailLayout)
        let trailFrags = bridge.selectionFragmentsInViewPt(forUTF16Range: NSRange(location: 0, length: 2))
        XCTAssertEqual(trailFrags.count, 1)
        XCTAssertTrue(trailFrags[0].containsStart)
        XCTAssertTrue(trailFrags[0].containsEnd)

        // 5. Secure-field setMarkedText notifies inputDelegate cleanly without injecting provisional text
        group.focus("pin")
        canvas.refreshTextInputTraits()
        let spy = SpyInputDelegate()
        canvas.inputDelegate = spy
        canvas.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(group.editorState(for: "pin")?.text, "", "Secure field must never store provisional marked text")
        XCTAssertGreaterThan(spy.textWillChangeCount, 0)
        XCTAssertGreaterThan(spy.textDidChangeCount, 0)
    }

    func testSwiftUIRepresentableRestoresSystemAppearanceOnNilOverride() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let pool = try CompositorSharedResources.makeIsolated(for: dev)
        let canvas = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 320, height: 200), sharedPool: pool)
        XCTAssertTrue(canvas.followSystemAppearance)
        canvas.followSystemAppearance = false
        canvas.isLightMode = false
        // Simulate representable transition back to nil override
        canvas.followSystemAppearance = true
        canvas.syncAppearanceFromTraitCollection()
        XCTAssertTrue(canvas.followSystemAppearance)
    }

    func testSceneControllerAdapterSyncsKeyboardFocusAndSecureTraits() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let pool = try CompositorSharedResources.makeIsolated(for: dev)
        let canvas = try ZeroKitIOSCanvasView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), sharedPool: pool)

        final class FormSceneCtrl: ZeroKitSceneController {
            let group = TextFieldGroup()
            var textFieldGroup: TextFieldGroup? { group }
            init() {
                group.register(TextFieldDescriptor(id: "email", label: "Email", placeholder: "", keyboardKind: .email))
                group.register(TextFieldDescriptor(id: "secret", label: "Password", placeholder: "", isSecure: true))
            }
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func buildScene(ctx: RenderContext, input: ZeroKitFrameInput) {}
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
                switch id {
                case "focus_email": group.focus("email")
                case "focus_secret": group.focus("secret")
                case "blur": group.focus(nil)
                default: break
                }
            }
        }

        let sc = FormSceneCtrl()
        canvas.setSceneController(sc)
        let adapter = try XCTUnwrap(canvas.controller as? ZeroKitIOSSceneControllerAdapter)

        // Initially unfocused -> empty inputView & non-secure
        XCTAssertNotNil(canvas.inputView)
        XCTAssertFalse(canvas.isSecureTextEntry)

        // Focusing normal email field via scene controller action exposes software keyboard & email traits
        adapter.handleTap(id: "focus_email", pointPt: CGPoint(x: 40, y: 40))
        XCTAssertNil(canvas.inputView, "Focusing a field must switch inputView to nil so software keyboard appears")
        XCTAssertEqual(canvas.keyboardType, .emailAddress)
        XCTAssertFalse(canvas.isSecureTextEntry)

        // Switching directly from ordinary to secure field updates traits cleanly
        adapter.handleTap(id: "focus_secret", pointPt: CGPoint(x: 40, y: 90))
        XCTAssertNil(canvas.inputView)
        XCTAssertTrue(canvas.isSecureTextEntry, "Switching to secure field must enable isSecureTextEntry")

        // Blurring restores empty inputView & clears secure trait
        adapter.handleTap(id: "blur", pointPt: CGPoint(x: 10, y: 10))
        XCTAssertNotNil(canvas.inputView, "Blurring all fields must restore empty inputView")
        XCTAssertFalse(canvas.isSecureTextEntry)
    }
}
#endif
