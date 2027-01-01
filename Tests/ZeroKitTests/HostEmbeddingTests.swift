#if os(macOS)
import AppKit
import AVFoundation
import Metal
import XCTest
@_spi(ZeroKitGPU) @testable import ZeroKitCore
@testable import ZeroKitMac

private final class TestHostWindowUndoDelegate: NSObject, NSWindowDelegate {
    let customUndoManager = UndoManager()
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        customUndoManager
    }
}

private final class TestUpstreamUndoContainerView: NSView {
    var undoCount = 0
    var redoCount = 0
    var canUndoCustom = true
    var canRedoCustom = false

    @objc func undo(_ sender: Any?) {
        undoCount += 1
    }

    @objc func redo(_ sender: Any?) {
        redoCount += 1
    }
}

extension TestUpstreamUndoContainerView: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(undo(_:)) {
            menuItem.title = "Undo Custom Container"
            return canUndoCustom
        }
        if menuItem.action == #selector(redo(_:)) {
            menuItem.title = "Redo Custom Container"
            return canRedoCustom
        }
        return false
    }
}

private final class TestValidatorlessUndoDelegate: NSObject, NSWindowDelegate {
    var undoCount = 0
    var redoCount = 0

    @objc func undo(_ sender: Any?) {
        undoCount += 1
    }

    @objc func redo(_ sender: Any?) {
        redoCount += 1
    }
}

private final class TestDocumentUndoTarget: NSDocument {
    var undoCount = 0
    var redoCount = 0

    @objc func undo(_ sender: Any?) {
        undoCount += 1
    }

    @objc func redo(_ sender: Any?) {
        redoCount += 1
    }
}

@MainActor
private final class MinimalTextController: ZeroKitPageController {
    var editor = TextEditorState(text: "Hello")
    var isEditing = false
    var drawsGlass = false
    var lastHandledCommandKey: String?
    var onBuildScene: (() -> Void)?

    var activeTextInputContext: ActiveTextInputContext? { nil }

    func readActiveTextEditor() -> TextEditorState? {
        isEditing ? editor : nil
    }

    func mutateActiveTextEditor(_ body: (inout TextEditorState) -> Void) {
        guard isEditing else { return }
        body(&editor)
    }

    func handleKeyDown(_ event: KeyEvent) -> Bool {
        if event.modifiers.contains(.command) {
            lastHandledCommandKey = event.charactersIgnoringModifiers
            return true
        }
        return false
    }

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}

    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        onBuildScene?()
        ctx.addRect(
            CGRect(origin: .zero, size: viewportPt),
            fill: SIMD4<Float>(0.15, 0.25, 0.45, 1.0),
            layer: .baseChrome
        )
        if drawsGlass {
            ctx.addLiquidGlass(
                CGRect(x: 12, y: 12, width: max(20, viewportPt.width - 24), height: max(20, viewportPt.height - 24)),
                radiusPt: 10,
                layer: .glassChrome
            )
        }
    }
}

@MainActor
final class HostEmbeddingTests: XCTestCase {

    private func requireMetalDevice() throws -> MTLDevice {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("Metal GPU unavailable on this host")
        }
        return dev
    }

    // 1. managesWindowAppearance opt-out preserves host NSWindow opacity & backgroundColor
    func testManagesWindowAppearanceOptOutPreservesHostWindow() throws {
        let dev = try requireMetalDevice()
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let hostBg = NSColor.systemPink
        win.isOpaque = true
        win.backgroundColor = hostBg

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        win.contentView = container

        let embedded = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 200, height: 100), device: dev)
        embedded.managesWindowAppearance = false
        embedded.behindWindowMode = .transparentOverlay
        container.addSubview(embedded)

        XCTAssertFalse(embedded.metalLayer.isOpaque, "Embedded transparent overlay must still make its own metalLayer transparent")
        XCTAssertTrue(win.isOpaque, "managesWindowAppearance == false must not mutate host window.isOpaque")
        XCTAssertEqual(win.backgroundColor, hostBg, "managesWindowAppearance == false must not mutate host window.backgroundColor")

        embedded.behindWindowMode = .opaque
        XCTAssertTrue(embedded.metalLayer.isOpaque)
        XCTAssertTrue(win.isOpaque)
        XCTAssertEqual(win.backgroundColor, hostBg)

        // Default managesWindowAppearance == true remains backwards-compatible for standalone windows
        let standalone = try ZeroKitCanvasView(frame: NSRect(x: 200, y: 0, width: 200, height: 100), device: dev)
        standalone.behindWindowMode = .transparentOverlay
        container.addSubview(standalone)
        XCTAssertFalse(win.isOpaque, "Default managesWindowAppearance == true should still update window.isOpaque")
        XCTAssertEqual(win.backgroundColor, .clear)
    }

    // 2. Undo/Redo responder chain fallback to host UndoManager, upstream responder, window delegate & GPU suspension scoping
    func testUndoRedoFallbackToHostUndoManagerAndTitleRestoration() throws {
        let dev = try requireMetalDevice()
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let delegate = TestHostWindowUndoDelegate()
        win.delegate = delegate

        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), device: dev)
        let ctrl = MinimalTextController()
        canvas.controller = ctrl
        win.contentView = canvas

        var hostValue = 1
        func setHostValue(_ next: Int) {
            let prev = hostValue
            hostValue = next
            delegate.customUndoManager.registerUndo(withTarget: delegate) { _ in
                setHostValue(prev)
            }
            delegate.customUndoManager.setActionName("Change Value")
        }
        setHostValue(2)

        let undoItem = NSMenuItem(title: "Undo", action: #selector(ZeroKitCanvasView.undo(_:)), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: #selector(ZeroKitCanvasView.redo(_:)), keyEquivalent: "Z")

        // No active ZeroKit text input -> delegates to host UndoManager (even if canvas GPU is suspended)
        canvas.interactionSuspendedByGPUFailure = true
        XCTAssertTrue(canvas.validateMenuItem(undoItem), "Host UndoManager must remain available even if embedded canvas GPU is suspended")
        XCTAssertEqual(undoItem.title, delegate.customUndoManager.undoMenuItemTitle)
        XCTAssertFalse(canvas.validateMenuItem(redoItem))

        canvas.undo(nil)
        XCTAssertEqual(hostValue, 1, "ZeroKitCanvasView.undo(_:) must fall back to host UndoManager when no text editor is active")

        XCTAssertTrue(canvas.validateMenuItem(redoItem))
        XCTAssertEqual(redoItem.title, delegate.customUndoManager.redoMenuItemTitle)
        canvas.redo(nil)
        XCTAssertEqual(hostValue, 2, "ZeroKitCanvasView.redo(_:) must fall back to host UndoManager when no text editor is active")
        canvas.interactionSuspendedByGPUFailure = false

        // Activate ZeroKit text editor -> Undo targets editor and resets menu title away from host action name
        ctrl.isEditing = true
        ctrl.editor.insertText(" World")
        XCTAssertEqual(ctrl.editor.text, "Hello World")
        XCTAssertTrue(canvas.validateMenuItem(undoItem))
        XCTAssertFalse(undoItem.title.contains("Change Value"), "Active ZeroKit text editor must reset stale host undo menu title")

        // GPU suspension still blocks canvas-owned text editing undo
        canvas.interactionSuspendedByGPUFailure = true
        XCTAssertFalse(canvas.validateMenuItem(undoItem), "GPU suspension must still gate active ZeroKit text editor undo")
        canvas.interactionSuspendedByGPUFailure = false

        canvas.undo(nil)
        XCTAssertEqual(ctrl.editor.text, "Hello", "Active ZeroKit text editor must receive undo instead of host UndoManager")
        XCTAssertEqual(hostValue, 2, "Host UndoManager must remain untouched while ZeroKit text editor handles undo")

        // Upstream custom responder implementing undo(_:) / redo(_:) with validator
        ctrl.isEditing = false
        let customContainer = TestUpstreamUndoContainerView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        win.contentView = customContainer
        customContainer.addSubview(canvas)

        XCTAssertTrue(canvas.validateMenuItem(undoItem))
        XCTAssertEqual(undoItem.title, "Undo Custom Container")
        XCTAssertFalse(canvas.validateMenuItem(redoItem), "Disabled upstream redo validator must return false")
        canvas.undo(nil)
        XCTAssertEqual(customContainer.undoCount, 1)

        // Window delegate without a validator resets stale menu title and receives undo/redo
        canvas.removeFromSuperview()
        win.contentView = canvas
        let validatorlessDelegate = TestValidatorlessUndoDelegate()
        win.delegate = validatorlessDelegate
        undoItem.title = "Undo Stale Action"
        XCTAssertTrue(canvas.validateMenuItem(undoItem))
        XCTAssertFalse(undoItem.title.contains("Stale"), "Validator-less upstream target must not inherit stale menu title")
        canvas.undo(nil)
        canvas.redo(nil)
        XCTAssertEqual(validatorlessDelegate.undoCount, 1)
        XCTAssertEqual(validatorlessDelegate.redoCount, 1)
        withExtendedLifetime(validatorlessDelegate) {}

        // NSDocument (NSObject subclass, not NSResponder) via NSWindowController receives undo/redo
        win.delegate = nil
        let doc = TestDocumentUndoTarget()
        let wc = NSWindowController(window: win)
        wc.document = doc
        XCTAssertTrue(canvas.validateMenuItem(undoItem))
        canvas.undo(nil)
        canvas.redo(nil)
        XCTAssertEqual(doc.undoCount, 1)
        XCTAssertEqual(doc.redoCount, 1)
        withExtendedLifetime(wc) {}
    }

    // 3. isKeyboardFocusable controls acceptsFirstResponder, Tab loop, programmatic focus, and Command key equivalents
    func testIsKeyboardFocusableControlsAcceptsFirstResponderAndShortcuts() throws {
        let dev = try requireMetalDevice()
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), device: dev)
        let ctrl = MinimalTextController()
        canvas.controller = ctrl
        win.contentView = canvas

        XCTAssertTrue(canvas.isKeyboardFocusable)
        XCTAssertTrue(canvas.acceptsFirstResponder)
        XCTAssertTrue(win.makeFirstResponder(canvas))
        XCTAssertTrue(win.firstResponder === canvas)

        let axCtx = RenderContext(atlas: canvas.compositor.atlas)
        axCtx.beginFrame(viewportPt: CGSize(width: 320, height: 240), scale: 1.0, isLightMode: false, time: 0)
        axCtx.registerHit(HitRegion(
            id: "btn.demo",
            actionID: "btn.demo",
            rectPt: CGRect(x: 20, y: 20, width: 100, height: 32),
            role: .button,
            label: "Demo"
        ))
        canvas.installSceneForTesting(axCtx.finishScene())
        canvas.setKeyboardFocus(to: "btn.demo")
        XCTAssertEqual(canvas.focusedElementID, "btn.demo")
        XCTAssertNotNil(canvas.axBridge.focusedElement())

        canvas.isKeyboardFocusable = false
        XCTAssertFalse(canvas.acceptsFirstResponder)
        XCTAssertFalse(canvas.canBecomeKeyView, "Non-focusable canvas must be excluded from AppKit Tab key-view traversal")
        XCTAssertFalse(win.firstResponder === canvas, "Disabling isKeyboardFocusable must resign active first responder")
        XCTAssertNil(canvas.focusedElementID, "Disabling isKeyboardFocusable must clear focusedElementID")
        XCTAssertNil(canvas.axBridge.focusedElement(), "Non-focusable canvas must not report an AX focused element")
        XCTAssertNil(canvas.accessibilityFocusedUIElement, "Non-focusable canvas must not report accessibilityFocusedUIElement")
        canvas.setKeyboardFocus(to: "btn.demo")
        XCTAssertNil(canvas.focusedElementID, "Non-focusable canvas must ignore setKeyboardFocus(to:)")
        canvas.performAccessibilityPress(regionID: "btn.demo", centerPt: CGPoint(x: 50, y: 36))
        XCTAssertNil(canvas.focusedElementID, "Non-focusable canvas must not assign focus on accessibility press")
        var postedFocusNotifications = 0
        canvas.axBridge.onNotificationPosted = { notification, _ in
            if notification == .focusedUIElementChanged {
                postedFocusNotifications += 1
            }
        }
        canvas.focusedElementID = "btn.demo"
        XCTAssertNil(canvas.focusedElementID, "Direct focusedElementID writes must be rejected when isKeyboardFocusable == false")
        XCTAssertEqual(postedFocusNotifications, 0, "Rejected focusedElementID write must not emit AX focus notifications")
        canvas.axBridge.onNotificationPosted = nil
        if let click = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: canvas.convert(CGPoint(x: 50, y: 36), to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: win.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ) {
            canvas.mouseDown(with: click)
            XCTAssertNil(canvas.focusedElementID, "Mouse click on non-focusable canvas must not assign focusedElementID")
            XCTAssertNil(canvas.axBridge.focusedElement(), "Mouse click on non-focusable canvas must not create AX focus")
        }
        _ = win.makeFirstResponder(canvas)
        XCTAssertFalse(win.firstResponder === canvas, "Non-focusable canvas must refuse programmatic makeFirstResponder")

        // Non-focusable canvas must fall back to native NSMenu so keyboard navigation still works
        let menu = NSMenu(title: "Test")
        menu.addItem(withTitle: "Action", action: nil, keyEquivalent: "")
        XCTAssertTrue(canvas.shouldUseNativeMenuFallback(for: menu), "Non-focusable canvas must route context menus to native NSMenu fallback")
        XCTAssertFalse(canvas.openPureMetalContextMenu(menu: menu, at: CGPoint(x: 40, y: 40)), "Non-focusable canvas must refuse modal pure-Metal context menus")

        if let cmdF = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: win.windowNumber,
            context: nil,
            characters: "f",
            charactersIgnoringModifiers: "f",
            isARepeat: false,
            keyCode: 3
        ) {
            XCTAssertFalse(canvas.performKeyEquivalent(with: cmdF), "Non-focusable canvas must not intercept host Command shortcuts")
            XCTAssertNil(ctrl.lastHandledCommandKey)
        }
    }

    // 5. External glass backdrop: patterned multi-scale sampling, sharp modes, and zero allocation for frosted Modes 4/10
    func testExternalGlassBackdropPatternedMultiScaleAndSharpThreshold() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)

        // Patterned 256x256 2x publisher texture:
        // Left half [0..<128): bright cyan (BGRA: B=255, G=255, R=0, A=255)
        // Right half [128..<256): bright orange (BGRA: B=0, G=128, R=255, A=255)
        let extDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 256, height: 256, mipmapped: false)
        extDesc.usage = [.shaderRead]
        extDesc.storageMode = dev.zkCPUAccessibleTextureStorageMode
        let extTex = try XCTUnwrap(dev.makeTexture(descriptor: extDesc))
        var bytes = [UInt8](repeating: 0, count: 256 * 256 * 4)
        for y in 0..<256 {
            for x in 0..<256 {
                let idx = (y * 256 + x) * 4
                if x < 128 {
                    bytes[idx + 0] = 255 // B
                    bytes[idx + 1] = 255 // G
                    bytes[idx + 2] = 0   // R
                    bytes[idx + 3] = 255 // A
                } else {
                    bytes[idx + 0] = 0   // B
                    bytes[idx + 1] = 128 // G
                    bytes[idx + 2] = 255 // R
                    bytes[idx + 3] = 255 // A
                }
            }
        }
        extTex.replace(
            region: MTLRegionMake2D(0, 0, 256, 256),
            mipmapLevel: 0,
            withBytes: bytes,
            bytesPerRow: 256 * 4
        )

        let ctx = RenderContext(atlas: comp.atlas)

        // A. Mode 1 only -> needsSharpSceneTexture == false
        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.externalGlassBackdropSizePx = SIMD2<Float>(256, 256)
        ctx.addLiquidGlass(CGRect(x: 10, y: 10, width: 100, height: 60), radiusPt: 12, layer: .glassChrome)
        XCTAssertFalse(ctx.finishScene().needsSharpSceneTexture)

        // B. Mode 4 / Mode 10 with default frost 0.18 (> 0.125) -> needsSharpSceneTexture == false; low frost 0.05 -> true
        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.addLiquidMetaball(
            rectA: CGRect(x: 10, y: 10, width: 40, height: 40),
            radiusAPt: 12,
            rectB: CGRect(x: 40, y: 10, width: 40, height: 40),
            radiusBPt: 12,
            layer: .glassChrome
        )
        XCTAssertFalse(ctx.finishScene().needsSharpSceneTexture, "Default frost 0.18 metaball must not allocate sharp externalSceneTex")

        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.addLiquidMetaball(
            rectA: CGRect(x: 10, y: 10, width: 40, height: 40),
            radiusAPt: 12,
            rectB: CGRect(x: 40, y: 10, width: 40, height: 40),
            radiusBPt: 12,
            tint: SIMD4<Float>(0, 0, 0, 0.05),
            layer: .glassChrome
        )
        XCTAssertTrue(ctx.finishScene().needsSharpSceneTexture, "Crystal-low frost (< 0.125) metaball must request sharp externalSceneTex")

        // Mode 10 LiquidField frost boundary: default 0.18 -> false; crystal 0.05 -> true
        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.addLiquidField(
            boundsPt: CGRect(x: 0, y: 0, width: 120, height: 80),
            shapes: [(centerPt: SIMD2<Float>(60, 40), halfSizePt: SIMD2<Float>(24, 16), radiusPt: 12, angleRad: 0)],
            frost: 0.18,
            layer: .glassChrome
        )
        XCTAssertFalse(ctx.finishScene().needsSharpSceneTexture, "Default frost 0.18 LiquidField must not allocate sharp externalSceneTex")

        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.addLiquidField(
            boundsPt: CGRect(x: 0, y: 0, width: 120, height: 80),
            shapes: [(centerPt: SIMD2<Float>(60, 40), halfSizePt: SIMD2<Float>(24, 16), radiusPt: 12, angleRad: 0)],
            frost: 0.05,
            layer: .glassChrome
        )
        XCTAssertTrue(ctx.finishScene().needsSharpSceneTexture, "Crystal-low frost (< 0.125) LiquidField must request sharp externalSceneTex")

        // C. Cross-scale 1x consumer reading a 2x publisher (128pt wide = 256px at 2x):
        // x=32pt should sample left half (cyan), x=96pt should sample right half (orange)!
        ctx.beginFrame(viewportPt: CGSize(width: 128, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.externalGlassBackdropSizePx = SIMD2<Float>(256, 256)
        ctx.externalGlassBackdropOffsetPx = .zero
        ctx.externalGlassBackdropScale = 2.0
        let sharpMat = SurfaceMaterial(
            blurRadiusPt: 0.0,
            saturation: 1.0,
            brightness: 0.0,
            refraction: 0.0,
            noiseGrain: 0.0,
            luminosityFill: .zero,
            tintFill: .zero,
            innerRim: .zero,
            outerRim: .zero
        )
        ctx.addMaterial(CGRect(x: 0, y: 0, width: 128, height: 80), radiusPt: 0, material: sharpMat, layer: .glassChrome)
        let matScene = ctx.finishScene()
        XCTAssertTrue(matScene.needsSharpSceneTexture)

        let (matTex, _) = try XCTUnwrap(comp.encodeOffscreenTexture(scene: matScene, widthPx: 128, heightPx: 80, waitUntilCompleted: true))
        var leftPx = [UInt8](repeating: 0, count: 4)
        var rightPx = [UInt8](repeating: 0, count: 4)
        matTex.getBytes(&leftPx, bytesPerRow: 4, from: MTLRegionMake2D(32, 40, 1, 1), mipmapLevel: 0)
        matTex.getBytes(&rightPx, bytesPerRow: 4, from: MTLRegionMake2D(96, 40, 1, 1), mipmapLevel: 0)
        // Left = cyan (B~255, G~255, R~0); Right = orange (B~0, G~128, R~255)
        XCTAssertGreaterThan(leftPx[0], 200, "Left half must sample cyan blue channel")
        XCTAssertGreaterThan(leftPx[1], 200, "Left half must sample cyan green channel")
        XCTAssertLessThan(leftPx[2], 30, "Left half must sample cyan low red channel")
        XCTAssertLessThan(rightPx[0], 30, "Right half of 1x consumer must reach 2x publisher's orange half (scale ratio)")
        XCTAssertGreaterThan(rightPx[2], 200, "Right half must sample orange red channel")

        // D. Mode 7 ClearGlassLens samples sceneTex directly across cross-scale external backdrop
        ctx.beginFrame(viewportPt: CGSize(width: 128, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.externalGlassBackdropSizePx = SIMD2<Float>(256, 256)
        ctx.externalGlassBackdropOffsetPx = .zero
        ctx.externalGlassBackdropScale = 2.0
        ctx.addClearGlassLens(CGRect(x: 4, y: 10, width: 120, height: 60), radiusPt: 20, layer: .glassChrome)
        let lensScene = ctx.finishScene()
        XCTAssertTrue(lensScene.needsSharpSceneTexture)

        let (lensTex, _) = try XCTUnwrap(comp.encodeOffscreenTexture(scene: lensScene, widthPx: 128, heightPx: 80, waitUntilCompleted: true))
        lensTex.getBytes(&leftPx, bytesPerRow: 4, from: MTLRegionMake2D(36, 40, 1, 1), mipmapLevel: 0)
        lensTex.getBytes(&rightPx, bytesPerRow: 4, from: MTLRegionMake2D(92, 40, 1, 1), mipmapLevel: 0)
        XCTAssertGreaterThan(leftPx[0], 170, "ClearGlassLens left half must refract cyan blue channel from external backdrop")
        XCTAssertGreaterThan(leftPx[1], 170, "ClearGlassLens left half must refract cyan green channel from external backdrop")
        XCTAssertLessThan(leftPx[2], 70, "ClearGlassLens left half must keep low red channel from cyan backdrop")
        XCTAssertLessThan(rightPx[0], 70, "ClearGlassLens right half must refract orange low blue channel from external backdrop")
        XCTAssertGreaterThan(rightPx[2], 170, "ClearGlassLens right half must refract orange red channel from external backdrop")

        // E. Cross-scale 1x frosted blur over repeating 4px black/white stripes on a 2x publisher must average to ~mid-gray (zero stripe aliasing)
        var stripeBytes = [UInt8](repeating: 0, count: 256 * 256 * 4)
        for y in 0..<256 {
            for x in 0..<256 {
                let idx = (y * 256 + x) * 4
                let v: UInt8 = ((x / 2) % 2 == 0) ? 255 : 0
                stripeBytes[idx + 0] = v
                stripeBytes[idx + 1] = v
                stripeBytes[idx + 2] = v
                stripeBytes[idx + 3] = 255
            }
        }
        let stripeTex = try XCTUnwrap(dev.makeTexture(descriptor: extDesc))
        stripeTex.replace(region: MTLRegionMake2D(0, 0, 256, 256), mipmapLevel: 0, withBytes: stripeBytes, bytesPerRow: 256 * 4)
        ctx.beginFrame(viewportPt: CGSize(width: 128, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.externalGlassBackdropTexture = stripeTex
        ctx.externalGlassBackdropSizePx = SIMD2<Float>(256, 256)
        ctx.externalGlassBackdropOffsetPx = .zero
        ctx.externalGlassBackdropScale = 2.0
        let blurMat = SurfaceMaterial(
            blurRadiusPt: 8.0,
            saturation: 1.0,
            brightness: 0.0,
            refraction: 0.0,
            noiseGrain: 0.0,
            luminosityFill: .zero,
            tintFill: .zero,
            innerRim: .zero,
            outerRim: .zero
        )
        ctx.addMaterial(CGRect(x: 0, y: 0, width: 128, height: 80), radiusPt: 0, material: blurMat, layer: .glassChrome)
        let stripeScene = ctx.finishScene()
        let (blurredTex, _) = try XCTUnwrap(comp.encodeOffscreenTexture(scene: stripeScene, widthPx: 128, heightPx: 80, waitUntilCompleted: true))
        var midPx = [UInt8](repeating: 0, count: 4)
        blurredTex.getBytes(&midPx, bytesPerRow: 4, from: MTLRegionMake2D(64, 40, 1, 1), mipmapLevel: 0)
        XCTAssertGreaterThan(midPx[0], 95, "Cross-scale 2x->1x blur over 4px stripes must average to gray (not alias to black)")
        XCTAssertLessThan(midPx[0], 165, "Cross-scale 2x->1x blur over 4px stripes must average to gray (not alias to white)")
    }

    // 6. Configurable preferredMaximumDrawableCount, enablesDrawableDrainSkip, and overlapping live-resize guard
    func testPreferredMaximumDrawableCountAndOverlappingResizeGuards() throws {
        let dev = try requireMetalDevice()
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), device: dev)

        XCTAssertEqual(canvas.preferredMaximumDrawableCount, 2)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 2)
        XCTAssertTrue(canvas.enablesDrawableDrainSkip)

        canvas.preferredMaximumDrawableCount = 3
        XCTAssertEqual(canvas.preferredMaximumDrawableCount, 3)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 3)

        // Ending manual live resize while programmatic live resize is active must NOT clear presentsWithTransaction
        canvas.isProgrammaticLiveResize = true
        canvas.viewWillStartLiveResize()
        canvas.viewDidEndLiveResize()
        XCTAssertTrue(canvas.metalLayer.presentsWithTransaction, "viewDidEndLiveResize must not clear presentsWithTransaction during active programmatic live resize")
        canvas.isProgrammaticLiveResize = false
        XCTAssertFalse(canvas.metalLayer.presentsWithTransaction)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 3, "Ending live resize must restore preferredMaximumDrawableCount (3)")

        // Clamping bounds & drain-skip toggle
        canvas.preferredMaximumDrawableCount = 1
        XCTAssertEqual(canvas.preferredMaximumDrawableCount, 2)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 2)
        canvas.enablesDrawableDrainSkip = false
        XCTAssertFalse(canvas.enablesDrawableDrainSkip)
        canvas.preferredMaximumDrawableCount = 9
        XCTAssertEqual(canvas.preferredMaximumDrawableCount, 3)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 3)
    }

    // 7. Non-blocking GPU-only capture: publisher isolation, unsafe input guards, and idle state preservation
    func testNonBlockingOffscreenCaptureIsolationAndValidation() throws {
        let dev = try requireMetalDevice()
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 200, height: 120), device: dev)
        let ctrl = MinimalTextController()
        ctrl.drawsGlass = true
        canvas.controller = ctrl

        let publisher = ZeroKitBackdropShare()
        canvas.sharedBackdropPublisher = publisher
        let initialPubGen = publisher.generation

        // Unsafe inputs must return nil cleanly without trapping
        XCTAssertNil(canvas.captureHeadlessTexture(scaleOverride: .nan, waitUntilCompleted: false))
        XCTAssertNil(canvas.captureHeadlessTexture(scaleOverride: .infinity, waitUntilCompleted: false))
        XCTAssertNil(canvas.captureHeadlessTexture(scaleOverride: 1.0, pixelFormat: .r8Unorm, waitUntilCompleted: false))

        let initialGen = canvas.sceneGeneration
        // Multipass glass capture on a publisher canvas must NOT overwrite publisher texture or bump generation
        let tex = try XCTUnwrap(canvas.captureHeadlessTexture(scaleOverride: 1.0, waitUntilCompleted: false))
        XCTAssertEqual(tex.width, 200)
        XCTAssertEqual(tex.height, 120)
        XCTAssertEqual(tex.storageMode, .private)
        XCTAssertNil(publisher.texture, "captureHeadlessTexture must not trigger sharedBackdropPublisher blit hook")
        XCTAssertEqual(publisher.generation, initialPubGen)
        XCTAssertNil(canvas.lastScene, "captureHeadlessTexture must not mutate canvas.lastScene")
        XCTAssertEqual(canvas.sceneGeneration, initialGen)

        // Calling enterIdleMemoryReclaim while async capture may still be in flight must not crash or corrupt subsequent renders
        canvas.compositor.enterIdleMemoryReclaim()
        let syncTex = try XCTUnwrap(canvas.captureHeadlessTexture(scaleOverride: 1.0, waitUntilCompleted: true))
        XCTAssertEqual(syncTex.width, 200)
        XCTAssertEqual(syncTex.height, 120)
        XCTAssertNil(canvas.compositor.snapshotSceneTexture(), "Isolated captureHeadlessTexture must not populate live snapshotSceneTexture()")

        // Public synchronous multipass encodeOffscreenTexture populates snapshotSceneTexture(),
        // and a subsequent single-pass encodeOffscreenTexture must invalidate it (never return obsolete pixels).
        let snapCtx = RenderContext(atlas: canvas.compositor.atlas)
        snapCtx.beginFrame(viewportPt: CGSize(width: 200, height: 120), scale: 1.0, isLightMode: false, time: 0)
        snapCtx.addLiquidGlass(CGRect(x: 12, y: 12, width: 176, height: 96), radiusPt: 10, layer: .glassChrome)
        let multiScene = snapCtx.finishScene()
        XCTAssertNotNil(canvas.compositor.encodeOffscreenTexture(scene: multiScene, widthPx: 200, heightPx: 120, waitUntilCompleted: true))
        XCTAssertNotNil(canvas.compositor.snapshotSceneTexture())

        snapCtx.beginFrame(viewportPt: CGSize(width: 200, height: 120), scale: 1.0, isLightMode: false, time: 0)
        snapCtx.addRect(CGRect(x: 0, y: 0, width: 200, height: 120), fill: SIMD4<Float>(0.2, 0.3, 0.4, 1.0), layer: .baseChrome)
        let singleScene = snapCtx.finishScene()
        XCTAssertNotNil(canvas.compositor.encodeOffscreenTexture(scene: singleScene, widthPx: 200, heightPx: 120, waitUntilCompleted: true))
        XCTAssertNil(canvas.compositor.snapshotSceneTexture(), "Single-pass encodeOffscreenTexture after multipass must invalidate stale snapshotSceneTexture()")

        // Reentrant headless capture & idle reclaim triggered from a render hook during encoding must be safely guarded
        var reentrantCaptureSucceeded = false
        var hookInvoked = false
        canvas.compositor.renderHooks.background = { [weak canvas] _ in
            hookInvoked = true
            if let canvas {
                canvas.compositor.enterIdleMemoryReclaim()
                if canvas.captureHeadlessTexture(scaleOverride: 1.0, waitUntilCompleted: false) != nil {
                    reentrantCaptureSucceeded = true
                }
            }
            return 0
        }
        let guardedTex = try XCTUnwrap(canvas.captureHeadlessTexture(scaleOverride: 1.0, waitUntilCompleted: true))
        canvas.compositor.renderHooks.background = nil
        XCTAssertTrue(hookInvoked)
        XCTAssertFalse(reentrantCaptureSucceeded, "Reentrant captureHeadlessTexture inside a render hook must return nil")
        XCTAssertEqual(guardedTex.width, 200)

        // Reentrant captureHeadlessTexture invoked directly from buildScene must also return nil without recursing
        var buildSceneReentrantSucceeded = false
        var buildSceneCount = 0
        ctrl.onBuildScene = { [weak canvas] in
            buildSceneCount += 1
            if let canvas, canvas.captureHeadlessTexture(scaleOverride: 1.0, waitUntilCompleted: false) != nil {
                buildSceneReentrantSucceeded = true
            }
        }
        let buildGuardedTex = try XCTUnwrap(canvas.captureHeadlessTexture(scaleOverride: 1.0, waitUntilCompleted: true))
        ctrl.onBuildScene = nil
        XCTAssertEqual(buildSceneCount, 1, "Reentrant captureHeadlessTexture from buildScene must not recurse")
        XCTAssertFalse(buildSceneReentrantSucceeded)
        XCTAssertEqual(buildGuardedTex.width, 200)

        // Deallocating a compositor with an outstanding async GPU submission must safely serialize shared atlas reclaim on the main thread
        let isolatedPool = try CompositorSharedResources.makeIsolated(for: dev)
        do {
            let tempComp = try Compositor(resources: isolatedPool)
            let tempCtx = RenderContext(atlas: tempComp.atlas)
            tempCtx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
            tempCtx.drawText("Teardown", xPt: 8, yPt: 8, sizePt: 13, color: SIMD4<Float>(1, 1, 1, 1), layer: .baseChrome)
            let tempScene = tempCtx.finishScene()
            XCTAssertNotNil(tempComp.encodeOffscreenTexture(scene: tempScene, widthPx: 120, heightPx: 80, waitUntilCompleted: false))
        }
        // Pump main runloop briefly so GPU completion + main-thread idle atlas reclaim execute cleanly
        let deadline = Date(timeIntervalSinceNow: 0.5)
        while !isolatedPool.poolStats().isAtlasVolatile && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertTrue(isolatedPool.poolStats().isAtlasVolatile, "Shared pool must reclaim atlas on the main thread once final compositor's GPU work finishes")
    }

    // 8. Mode 1 drawsOuterBevel: false suppresses 0.5pt outer dark bevel outside rect while preserving interior glass
    func testLiquidGlassDrawsOuterBevelToggle() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)

        func renderPill(drawsOuterBevel: Bool) throws -> MTLTexture {
            ctx.beginFrame(viewportPt: CGSize(width: 80, height: 40), scale: 2.0, isLightMode: true, time: 0)
            ctx.skipDefaultBackdrop = true
            ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
            ctx.addLiquidGlass(
                CGRect(x: 10, y: 10, width: 60, height: 20),
                radiusPt: 10,
                drawsOuterBevel: drawsOuterBevel,
                layer: .glassChrome
            )
            let scene = ctx.finishScene()
            return try XCTUnwrap(comp.encodeOffscreenTexture(scene: scene, widthPx: 160, heightPx: 80, waitUntilCompleted: true)).texture
        }

        let withBevel = try renderPill(drawsOuterBevel: true)
        let withoutBevel = try renderPill(drawsOuterBevel: false)

        // At 2x scale, rect x=[20, 140), y=[20, 60). Pixel x=19 (center 19.5 -> dPt=+0.25pt) is inside the
        // 0.5pt outer dark bevel band; pixel x=80, y=40 is dead center inside the pill.
        var outerWith = [UInt8](repeating: 0, count: 4)
        var outerWithout = [UInt8](repeating: 0, count: 4)
        var centerWithout = [UInt8](repeating: 0, count: 4)
        withBevel.getBytes(&outerWith, bytesPerRow: 4, from: MTLRegionMake2D(19, 40, 1, 1), mipmapLevel: 0)
        withoutBevel.getBytes(&outerWithout, bytesPerRow: 4, from: MTLRegionMake2D(19, 40, 1, 1), mipmapLevel: 0)
        withoutBevel.getBytes(&centerWithout, bytesPerRow: 4, from: MTLRegionMake2D(80, 40, 1, 1), mipmapLevel: 0)

        XCTAssertGreaterThan(outerWith[3], 25, "Default drawsOuterBevel: true should render outer dark bevel pixels at dPt=+0.25pt")
        XCTAssertLessThanOrEqual(outerWithout[3], 4, "drawsOuterBevel: false must suppress outer dark bevel outside rect (leaving at most subpixel AA)")
        XCTAssertGreaterThan(Int(outerWith[3]) - Int(outerWithout[3]), 20)
        XCTAssertGreaterThan(centerWithout[3], 100, "drawsOuterBevel: false must still render the interior Liquid Glass face")
    }

    // 9. VideoTextureProvider remote/HLS looping, buffering, hidden EOF handling, and teardown
    func testVideoTextureProviderRemoteHLSAndLocalLoopingConfig() throws {
        let dev = try requireMetalDevice()
        let provider = VideoTextureProvider(device: dev)

        // Local file URL keeps AVQueuePlayer (gapless AVPlayerLooper) and automaticallyWaitsToMinimizeStalling == false
        let localURL = URL(fileURLWithPath: "/tmp/nonexistent_local_loop.mp4")
        provider.start(slotKey: "local", mediaID: "local_1", url: localURL, loop: true, isMuted: true)
        let localPlayer = try XCTUnwrap(provider.player(for: "local"))
        XCTAssertTrue(localPlayer is AVQueuePlayer, "Local looping video must preserve AVQueuePlayer + AVPlayerLooper for gapless loops")
        XCTAssertFalse(localPlayer.automaticallyWaitsToMinimizeStalling)

        // Remote HLS URL uses single AVPlayer (not AVQueuePlayer), actionAtItemEnd = .none, waits to minimize stalling
        let hlsURL = try XCTUnwrap(URL(string: "https://example.com/live/stream.m3u8"))
        provider.start(slotKey: "hls", mediaID: "hls_1", url: hlsURL, loop: true, isMuted: true)
        let hlsPlayer = try XCTUnwrap(provider.player(for: "hls"))
        XCTAssertFalse(hlsPlayer is AVQueuePlayer, "Remote/HLS looping video must use single AVPlayer instead of AVPlayerLooper")
        XCTAssertEqual(hlsPlayer.actionAtItemEnd, .none)
        XCTAssertTrue(hlsPlayer.automaticallyWaitsToMinimizeStalling, "Remote/HLS streams must allow AVFoundation stall buffering")

        // Posting AVPlayerItemDidPlayToEndTime while hidden must not crash and must stay paused until visible again
        provider.stop(slotKey: "local")
        provider.setWindowVisible(false)
        if let item = hlsPlayer.currentItem {
            NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
        }
        XCTAssertFalse(provider.hasActivePlayingVideo)
        provider.setWindowVisible(true)

        // Overlapping offscreen + visibility suspensions in BOTH orders must preserve playback intent
        provider.setSlotOffscreenPaused("hls", paused: true)
        provider.setWindowVisible(false)
        XCTAssertFalse(provider.hasActivePlayingVideo)
        provider.setWindowVisible(true)
        XCTAssertFalse(provider.hasActivePlayingVideo, "Must remain paused while still offscreen")
        provider.setSlotOffscreenPaused("hls", paused: false)
        XCTAssertTrue(provider.hasActivePlayingVideo, "Clearing offscreen+visibility suspensions must resume playback")

        provider.setWindowVisible(false)
        provider.setSlotOffscreenPaused("hls", paused: true)
        provider.setSlotOffscreenPaused("hls", paused: false)
        XCTAssertFalse(provider.hasActivePlayingVideo, "Must remain paused while window is still hidden")
        provider.setWindowVisible(true)
        XCTAssertTrue(provider.hasActivePlayingVideo, "Clearing visibility+offscreen suspensions in reverse order must resume playback")

        // Pausing an owned looping slot accurately reflects in hasActivePlayingVideo AND stays paused across hide/show
        hlsPlayer.pause()
        XCTAssertFalse(provider.hasActivePlayingVideo, "Paused owned looping slot must report hasActivePlayingVideo == false")
        provider.setWindowVisible(false)
        provider.setWindowVisible(true)
        XCTAssertFalse(provider.hasActivePlayingVideo, "Explicit caller pause must not be overridden by window visibility toggle")

        // Calling player.play() directly afterward must reconcile playback intent across subsequent hide/show cycles
        hlsPlayer.play()
        XCTAssertTrue(provider.hasActivePlayingVideo, "Direct player.play() must restore active playback state")
        provider.setWindowVisible(false)
        XCTAssertFalse(provider.hasActivePlayingVideo)
        provider.setWindowVisible(true)
        XCTAssertTrue(provider.hasActivePlayingVideo, "Reconciled direct player.play() must resume after subsequent hide/show")

        // Explicit provider.pause(slotKey:) while already suspended must clear playback intent so resuming visibility stays paused
        provider.setWindowVisible(false)
        provider.pause(slotKey: "hls")
        provider.setWindowVisible(true)
        XCTAssertFalse(provider.hasActivePlayingVideo, "pause(slotKey:) while suspended must keep slot paused when visibility returns")

        // Explicit provider.resume(slotKey:) while suspended must restore playback once visibility returns
        provider.setWindowVisible(false)
        provider.resume(slotKey: "hls")
        XCTAssertFalse(provider.hasActivePlayingVideo, "resume(slotKey:) while hidden must wait for visibility")
        provider.setWindowVisible(true)
        XCTAssertTrue(provider.hasActivePlayingVideo, "resume(slotKey:) while hidden must start playback when visibility returns")

        // Remote non-looping URL uses actionAtItemEnd = .pause and waits to minimize stalling
        provider.start(slotKey: "hls_once", mediaID: "hls_2", url: hlsURL, loop: false, isMuted: true)
        let oncePlayer = try XCTUnwrap(provider.player(for: "hls_once"))
        XCTAssertEqual(oncePlayer.actionAtItemEnd, .pause)
        XCTAssertTrue(oncePlayer.automaticallyWaitsToMinimizeStalling)

        provider.stopAll()
        XCTAssertNil(provider.player(for: "hls"))
        XCTAssertNil(provider.player(for: "hls_once"))
    }

    // 10. ZeroKitPopoverViewController preserves canvasFactory customizations unless explicitly overridden
    func testPopoverWrapperPreservesCanvasFactorySettings() throws {
        let dev = try requireMetalDevice()
        let ctrl = MinimalTextController()
        let popVC = ZeroKitPopoverViewController(
            controller: ctrl,
            initialSize: NSSize(width: 240, height: 160),
            canvasFactory: { frame in
                let cv = try ZeroKitCanvasView(frame: frame, device: dev)
                cv.managesWindowAppearance = false
                cv.isKeyboardFocusable = false
                return cv
            }
        )
        popVC.loadView()
        let cv = try XCTUnwrap(popVC.canvasView)
        XCTAssertFalse(cv.managesWindowAppearance, "ZeroKitPopoverViewController default must not overwrite canvasFactory managesWindowAppearance")
        XCTAssertFalse(cv.isKeyboardFocusable, "ZeroKitPopoverViewController default must not overwrite canvasFactory isKeyboardFocusable")
        XCTAssertFalse(popVC.managesWindowAppearance)
        XCTAssertFalse(popVC.isKeyboardFocusable)
    }

    // 11. Issue #86: 1:1 icon sprites snap to whole backing pixels and use nearest sampling outside transforms
    func testIconSprite1To1PixelSnappingAndNearestSampling() throws {
        let dev = try requireMetalDevice()
        let comp = try Compositor(device: dev)
        let ctx = RenderContext(atlas: comp.atlas)

        // 16x16 premultiplied BGRA icon texture: 1px solid white vertical stroke at x=4,
        // plus a single cyan marker pixel at (x=10, y=1) to verify flipY accuracy.
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 16, height: 16, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = dev.zkCPUAccessibleTextureStorageMode
        let iconTex = try XCTUnwrap(dev.makeTexture(descriptor: desc))
        var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
        for y in 0..<16 {
            let idx = (y * 16 + 4) * 4
            bytes[idx + 0] = 255
            bytes[idx + 1] = 255
            bytes[idx + 2] = 255
            bytes[idx + 3] = 255
        }
        let markerIdx = (1 * 16 + 10) * 4
        bytes[markerIdx + 0] = 255 // B
        bytes[markerIdx + 1] = 255 // G
        bytes[markerIdx + 2] = 0   // R
        bytes[markerIdx + 3] = 255 // A
        iconTex.replace(region: MTLRegionMake2D(0, 0, 16, 16), mipmapLevel: 0, withBytes: bytes, bytesPerRow: 16 * 4)

        // A. Native 1:1 sprite on fractional backing pixels (12.75pt = 25.5px, 10.25pt = 20.5px at 2x)
        // must snap to (26, 21, 16, 16), use nearest sampling, and render a razor-sharp 1px stroke.
        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 40), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.addIconSprite(CGRect(x: 12.75, y: 10.25, width: 8.0, height: 8.0), texture: iconTex, layer: .overlay)
        let sceneA = ctx.finishScene()
        let cmdA = try XCTUnwrap(sceneA.layerCards[RenderLayer.overlay.rawValue].first)
        XCTAssertEqual(cmdA.instance.rect, SIMD4<Float>(26, 21, 16, 16))
        XCTAssertEqual(cmdA.instance.params3.z, 1.0, "Native 1:1 icon sprite must automatically enable nearest sampling")

        let (texA, _) = try XCTUnwrap(comp.encodeOffscreenTexture(scene: sceneA, widthPx: 128, heightPx: 80, waitUntilCompleted: true))
        var leftNeighbor = [UInt8](repeating: 0, count: 4)
        var strokePx = [UInt8](repeating: 0, count: 4)
        var rightNeighbor = [UInt8](repeating: 0, count: 4)
        texA.getBytes(&leftNeighbor, bytesPerRow: 4, from: MTLRegionMake2D(29, 28, 1, 1), mipmapLevel: 0)
        texA.getBytes(&strokePx, bytesPerRow: 4, from: MTLRegionMake2D(30, 28, 1, 1), mipmapLevel: 0)
        texA.getBytes(&rightNeighbor, bytesPerRow: 4, from: MTLRegionMake2D(31, 28, 1, 1), mipmapLevel: 0)
        XCTAssertEqual(leftNeighbor[3], 0, "1:1 snapped sprite must not bleed bilinear alpha left of stroke")
        XCTAssertEqual(strokePx[3], 255, "1:1 snapped sprite stroke pixel must remain 100% opaque")
        XCTAssertEqual(strokePx[0], 255)
        XCTAssertEqual(rightNeighbor[3], 0, "1:1 snapped sprite must not bleed bilinear alpha right of stroke")

        // B. flipY: true on snapped 1:1 sprite with sub-pixel size mismatch (15.5px -> 16px)
        // center-snaps (25.5 - 0.25 = 25.25 -> 25, 20.5 - 0.25 = 20.25 -> 20) and maps row y=1 to row y=14 (20 + 14 = 34)
        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 40), scale: 2.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.addIconSprite(CGRect(x: 12.75, y: 10.25, width: 7.75, height: 7.75), texture: iconTex, flipY: true, layer: .overlay)
        let sceneFlip = ctx.finishScene()
        let cmdFlip = try XCTUnwrap(sceneFlip.layerCards[RenderLayer.overlay.rawValue].first)
        XCTAssertEqual(cmdFlip.instance.rect, SIMD4<Float>(25, 20, 16, 16), "Sub-pixel size mismatch (< 0.75px) must center-snap to whole backing pixels at native texture size")
        XCTAssertEqual(cmdFlip.instance.params3.z, 1.0)
        let (texFlip, _) = try XCTUnwrap(comp.encodeOffscreenTexture(scene: sceneFlip, widthPx: 128, heightPx: 80, waitUntilCompleted: true))
        var flippedMarker = [UInt8](repeating: 0, count: 4)
        texFlip.getBytes(&flippedMarker, bytesPerRow: 4, from: MTLRegionMake2D(25 + 10, 20 + 14, 1, 1), mipmapLevel: 0)
        XCTAssertEqual(flippedMarker[0], 255)
        XCTAssertEqual(flippedMarker[1], 255)
        XCTAssertEqual(flippedMarker[2], 0)
        XCTAssertEqual(flippedMarker[3], 255)

        // Fractional sub-canvas offset also snaps the combined backing-pixel origin cleanly
        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 40), scale: 2.0, isLightMode: false, time: 0)
        ctx.withSubCanvas(offsetPt: CGPoint(x: 2.25, y: 1.75)) {
            ctx.addIconSprite(CGRect(x: 5.5, y: 3.5, width: 8.0, height: 8.0), texture: iconTex, layer: .overlay)
        }
        let sceneSub = ctx.finishScene()
        let cmdSub = try XCTUnwrap(sceneSub.layerCards[RenderLayer.overlay.rawValue].first)
        XCTAssertEqual(cmdSub.instance.rect, SIMD4<Float>(16, 11, 16, 16))
        XCTAssertEqual(cmdSub.instance.params3.z, 1.0)

        // Preserve original 7-arg function reference source compatibility
        let origRef: (CGRect, MTLTexture, Float, Bool, Bool, CGRect?, RenderLayer?) -> Void = ctx.addIconSprite
        _ = origRef

        // C. Scaled sprites, rigid-body transforms, 3D card transforms, and snapToPixels: false stay bilinear & unsnapped
        ctx.beginFrame(viewportPt: CGSize(width: 64, height: 40), scale: 2.0, isLightMode: false, time: 0)
        ctx.addIconSprite(CGRect(x: 12.75, y: 10.25, width: 12.0, height: 12.0), texture: iconTex, layer: .overlay)
        ctx.withRigidBody(offsetPt: CGPoint(x: 0.25, y: 0), pivotPt: CGPoint(x: 16, y: 14), angleRad: 0.1, scale: 1.0) {
            ctx.addIconSprite(CGRect(x: 12.75, y: 10.25, width: 8.0, height: 8.0), texture: iconTex, layer: .overlay)
        }
        ctx.withCardTransform(inCardRect: CGRect(x: 0, y: 0, width: 64, height: 40), hoverAmount: 1.0, tiltNorm: SIMD2<Float>(0.5, 0)) {
            ctx.addIconSprite(CGRect(x: 12.75, y: 10.25, width: 8.0, height: 8.0), texture: iconTex, layer: .overlay)
        }
        ctx.addIconSprite(CGRect(x: 12.75, y: 10.25, width: 8.0, height: 8.0), texture: iconTex, snapToPixels: false, layer: .overlay)
        let sceneB = ctx.finishScene()
        let cmdsB = sceneB.layerCards[RenderLayer.overlay.rawValue]
        XCTAssertEqual(cmdsB.count, 4)
        XCTAssertEqual(cmdsB[0].instance.params3.z, 0.0, "Scaled icon sprite must stay on bilinear filtering")
        XCTAssertEqual(cmdsB[0].instance.rect.x, 25.5, accuracy: 0.001)
        XCTAssertEqual(cmdsB[1].instance.params3.z, 0.0, "Icon sprite inside withRigidBody must stay on bilinear filtering")
        XCTAssertEqual(cmdsB[2].instance.params3.z, 0.0, "Icon sprite inside withCardTransform must stay on bilinear filtering")
        XCTAssertEqual(cmdsB[2].instance.rect.x, 25.5, accuracy: 0.001)
        XCTAssertEqual(cmdsB[3].instance.params3.z, 0.0, "snapToPixels: false must opt out of auto nearest sampling")
        XCTAssertEqual(cmdsB[3].instance.rect.x, 25.5, accuracy: 0.001)
    }

    // 12. Issue #93 (item 3): ScrollIndicatorState.trailingInsetPt shifts overlay scrollbar track, knob, and hit area cleanly
    func testOverlayScrollerTrailingInsetGeometryRenderAndHitTesting() throws {
        @MainActor
        final class ScrollIndicatorTestController: ZeroKitPageController {
            var scrollState: ScrollIndicatorState?
            var draggedOffsets: [Float] = []
            var verticalScrollIndicatorState: ScrollIndicatorState? { scrollState }
            func handleVerticalScrollIndicatorDrag(toOffset offset: Float, viewportPt: CGSize) {
                draggedOffsets.append(offset)
                scrollState?.offset = offset
            }
            func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
            func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {}
            func buildScene(
                ctx: RenderContext,
                viewportPt: CGSize,
                scale: Float,
                isLightMode: Bool,
                hoveredID: String?,
                focusedID: String?,
                pointerPt: CGPoint?
            ) {}
        }

        // Preserve unapplied 5-argument initializer function references for both Float and CGFloat overloads
        let float5Ref: (Float, Float, Float, CGFloat, CGFloat) -> ScrollIndicatorState = ScrollIndicatorState.init(offset:contentExtent:viewportExtent:topInsetPt:bottomInsetPt:)
        let cgFloat5Ref: (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) -> ScrollIndicatorState = ScrollIndicatorState.init(offset:contentExtent:viewportExtent:topInsetPt:bottomInsetPt:)
        let defaultFloatState = float5Ref(0, 1200, 400, 0, 0)
        let defaultCGFloatState = cgFloat5Ref(0, 1200, 400, 0, 0)
        XCTAssertEqual(defaultFloatState.trailingInsetPt, 0)
        XCTAssertEqual(defaultCGFloatState.trailingInsetPt, 0)
        XCTAssertEqual(defaultFloatState, defaultCGFloatState)

        let dev = try requireMetalDevice()
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 400), device: dev)
        let ctrl = ScrollIndicatorTestController()
        canvas.controller = ctrl

        // Baseline (trailingInsetPt == 0) in LTR & RTL
        ctrl.scrollState = ScrollIndicatorState(offset: Float(0), contentExtent: Float(1200), viewportExtent: Float(400))
        let baseLTR = try XCTUnwrap(canvas.computeOverlayScrollerGeometry(isRTL: false))
        let baseRTL = try XCTUnwrap(canvas.computeOverlayScrollerGeometry(isRTL: true))
        XCTAssertEqual(baseLTR.hit.maxX, 800, accuracy: 0.001)
        XCTAssertEqual(baseLTR.bgTrack.maxX, 799, accuracy: 0.001)
        XCTAssertEqual(baseLTR.knob.maxX, 797, accuracy: 0.001)
        XCTAssertEqual(baseRTL.hit.minX, 0, accuracy: 0.001)
        XCTAssertEqual(baseRTL.bgTrack.minX, 1, accuracy: 0.001)
        XCTAssertEqual(baseRTL.knob.minX, 3, accuracy: 0.001)

        // Positive trailingInsetPt = 260 shifts knob, hover background track, and hit rect inward by 260 pt
        let inset: CGFloat = 260
        ctrl.scrollState = ScrollIndicatorState(offset: CGFloat(0), contentExtent: CGFloat(1200), viewportExtent: CGFloat(400), trailingInsetPt: inset)
        let insetLTR = try XCTUnwrap(canvas.computeOverlayScrollerGeometry(isRTL: false))
        let insetRTL = try XCTUnwrap(canvas.computeOverlayScrollerGeometry(isRTL: true))
        XCTAssertEqual(insetLTR.hit.minX, baseLTR.hit.minX - inset, accuracy: 0.001)
        XCTAssertEqual(insetLTR.bgTrack.minX, baseLTR.bgTrack.minX - inset, accuracy: 0.001)
        XCTAssertEqual(insetLTR.knob.minX, baseLTR.knob.minX - inset, accuracy: 0.001)
        XCTAssertEqual(insetRTL.hit.minX, baseRTL.hit.minX + inset, accuracy: 0.001)
        XCTAssertEqual(insetRTL.bgTrack.minX, baseRTL.bgTrack.minX + inset, accuracy: 0.001)
        XCTAssertEqual(insetRTL.knob.minX, baseRTL.knob.minX + inset, accuracy: 0.001)

        // Negative, NaN, and non-finite insets fall back safely to 0; oversized finite insets clamp inside bounds
        for invalid in [CGFloat(-40), .nan, .infinity, -.infinity] {
            ctrl.scrollState = ScrollIndicatorState(offset: Float(0), contentExtent: Float(1200), viewportExtent: Float(400), trailingInsetPt: invalid)
            let gLTR = try XCTUnwrap(canvas.computeOverlayScrollerGeometry(isRTL: false))
            XCTAssertEqual(gLTR.hit.minX, baseLTR.hit.minX, accuracy: 0.001, "Invalid trailingInsetPt \(invalid) must fall back to 0")
        }
        ctrl.scrollState = ScrollIndicatorState(offset: Float(0), contentExtent: Float(1200), viewportExtent: Float(400), trailingInsetPt: 2000)
        let clampedLTR = try XCTUnwrap(canvas.computeOverlayScrollerGeometry(isRTL: false))
        let clampedRTL = try XCTUnwrap(canvas.computeOverlayScrollerGeometry(isRTL: true))
        XCTAssertGreaterThanOrEqual(clampedLTR.hit.minX, 0)
        XCTAssertLessThanOrEqual(clampedLTR.hit.maxX, 800)
        XCTAssertGreaterThanOrEqual(clampedLTR.bgTrack.minX, clampedLTR.hit.minX)
        XCTAssertLessThanOrEqual(clampedLTR.bgTrack.maxX, clampedLTR.hit.maxX)
        XCTAssertGreaterThanOrEqual(clampedLTR.knob.minX, clampedLTR.bgTrack.minX)
        XCTAssertLessThanOrEqual(clampedLTR.knob.maxX, clampedLTR.bgTrack.maxX)
        XCTAssertGreaterThanOrEqual(clampedRTL.hit.minX, 0)
        XCTAssertLessThanOrEqual(clampedRTL.hit.maxX, 800)
        XCTAssertGreaterThanOrEqual(clampedRTL.bgTrack.minX, clampedRTL.hit.minX)
        XCTAssertLessThanOrEqual(clampedRTL.bgTrack.maxX, clampedRTL.hit.maxX)

        // Hover, click-to-scrub, and pure-Metal overlay rendering honor trailingInsetPt in LTR and RTL
        ctrl.scrollState = ScrollIndicatorState(offset: Float(0), contentExtent: Float(1200), viewportExtent: Float(400), trailingInsetPt: inset)
        canvas.userInterfaceLayoutDirection = .leftToRight
        canvas.syncOverlayScroller(flash: true)
        for _ in 0..<20 { canvas.stepAnimationsForTesting(dt: 1.0 / 60.0) }

        // Outer right edge (inside 260pt trailing sidebar) must NOT hover or capture clicks
        let outerRightPt = CGPoint(x: 792, y: 200)
        XCTAssertFalse(canvas.updateOverlayScrollerHover(at: outerRightPt), "Outer trailing chrome region must not trigger scrollbar hover")
        XCTAssertFalse(canvas.handleOverlayScrollerMouseDown(at: outerRightPt), "Outer trailing chrome region must not capture scrollbar clicks")
        XCTAssertTrue(ctrl.draggedOffsets.isEmpty)

        // Inset 17pt hit rect must hover, emit both bgTrack + knob rects at inset coordinates, and scrub on click
        let insetLTRPt = CGPoint(x: insetLTR.hit.midX, y: 260)
        XCTAssertTrue(canvas.updateOverlayScrollerHover(at: insetLTRPt), "Inset hit rect must trigger scrollbar hover")
        for _ in 0..<20 { canvas.stepAnimationsForTesting(dt: 1.0 / 60.0) }
        let hoveredLTR = try XCTUnwrap(canvas.computeOverlayScrollerGeometry(isRTL: false))
        let ctx = RenderContext(atlas: canvas.compositor.atlas)
        ctx.beginFrame(viewportPt: canvas.bounds.size, scale: 1.0, isLightMode: false, time: 0)
        canvas.drawPureMetalOverlayScroller(into: ctx, isLightMode: false, isRTL: false)
        let scrollerScene = ctx.finishScene()
        let overlayRects = scrollerScene.layerUI[RenderLayer.overlay.rawValue]
        XCTAssertEqual(overlayRects.count, 2, "Hovered overlay scroller must emit both bgTrack and knob rects")
        XCTAssertEqual(CGFloat(overlayRects[0].rect.x), hoveredLTR.bgTrack.minX, accuracy: 0.01, "Rendered hover track X must honor trailingInsetPt")
        XCTAssertEqual(CGFloat(overlayRects[1].rect.x), hoveredLTR.knob.minX, accuracy: 0.01, "Rendered knob X must honor trailingInsetPt")

        XCTAssertTrue(canvas.handleOverlayScrollerMouseDown(at: insetLTRPt), "Click inside inset hit rect must begin scrollbar drag/scrub")
        XCTAssertFalse(ctrl.draggedOffsets.isEmpty, "Clicking inset track outside knob must scrub controller offset")
        XCTAssertGreaterThan(ctrl.draggedOffsets[0], 0)

        // RTL: outer left edge must not hit, inset left-side hit rect must hit
        canvas.userInterfaceLayoutDirection = .rightToLeft
        XCTAssertFalse(canvas.handleOverlayScrollerMouseDown(at: CGPoint(x: 8, y: 260)), "RTL outer trailing edge must not capture scrollbar clicks")
        XCTAssertTrue(canvas.handleOverlayScrollerMouseDown(at: CGPoint(x: insetRTL.hit.midX, y: 260)), "RTL inset hit rect must capture scrollbar clicks")
    }
}
#endif
