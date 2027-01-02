#if os(macOS)
import AppKit
import Metal
import XCTest
@_spi(ZeroKitGPU) @testable import ZeroKitCore
@testable import ZeroKitMac

@MainActor
private final class CustomChromeTestController: ZeroKitPageController {
    let stoplights = ZeroKitWindowStoplights()
    weak var hostWindow: NSWindow?
    var dragRegion = CGRect(x: 200, y: 0, width: 400, height: 52)
    var buttonRect = CGRect(x: 110, y: 10, width: 32, height: 32)
    var modalMinZOrder: Int?
    var buttonClickCount = 0

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        stoplights.step(dt: dt, reduceMotion: false)
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if id == "tb:testButton" {
            buttonClickCount += 1
        }
    }

    func isWindowDragRegion(pointPt: CGPoint) -> Bool {
        dragRegion.contains(pointPt)
    }

    func buildScene(
        ctx: RenderContext,
        viewportPt: CGSize,
        scale: Float,
        isLightMode: Bool,
        hoveredID: String?,
        focusedID: String?,
        pointerPt: CGPoint?
    ) {
        ctx.addRect(
            CGRect(origin: .zero, size: viewportPt),
            fill: isLightMode
                ? SIMD4<Float>(0.94, 0.95, 0.97, 1.0)
                : SIMD4<Float>(0.06, 0.14, 0.32, 1.0),
            layer: .baseChrome
        )
        ctx.registerHit(HitRegion(
            id: "ax-tb-testButton",
            actionID: "tb:testButton",
            rectPt: buttonRect,
            zOrder: 60,
            role: .button,
            label: "Test Button"
        ))
        stoplights.buildScene(
            ctx: ctx,
            window: hostWindow,
            isLightMode: isLightMode,
            pointerPt: pointerPt,
            layer: .shellMenuOverlay,
            zOrder: 6000
        )
    }
}

@MainActor
final class ZeroKitWindowChromeTests: XCTestCase {
    func testChromeStyleGeometryAndDefaults() {
        let style = ZeroKitWindowChromeStyle.macOSUnified
        XCTAssertEqual(style.topBarHeightPt, 52)
        XCTAssertEqual(style.stoplightOriginPt, CGPoint(x: 19, y: 19))
        XCTAssertEqual(style.stoplightDiameterPt, 14)
        XCTAssertEqual(style.stoplightPitchPt, 23)
        XCTAssertTrue(style.showsCustomStoplights)

        let frames = style.stoplightFramesPt
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames[0], CGRect(x: 19, y: 19, width: 14, height: 14))
        XCTAssertEqual(frames[1], CGRect(x: 42, y: 19, width: 14, height: 14))
        XCTAssertEqual(frames[2], CGRect(x: 65, y: 19, width: 14, height: 14))
        XCTAssertEqual(style.stoplightGroupRectPt, CGRect(x: 15, y: 15, width: 68, height: 22))

        let custom = ZeroKitWindowChromeStyle(
            cornerRadiusPt: 18,
            topBarHeightPt: 44,
            stoplightOriginPt: CGPoint(x: 14, y: 15),
            stoplightDiameterPt: 12,
            stoplightPitchPt: 20,
            showsCustomStoplights: false
        )
        XCTAssertEqual(custom.cornerRadiusPt, 18)
        XCTAssertEqual(custom.stoplightFramesPt[2], CGRect(x: 54, y: 15, width: 12, height: 12))
        XCTAssertFalse(custom.showsCustomStoplights)
    }

    func testEnableCustomWindowChromePreservesTransparentRoundedBackingAndNativeActions() throws {
        let win = ZeroKitWindow(contentRect: NSRect(x: 120, y: 120, width: 800, height: 560), title: "Custom Chrome Test")
        let cv = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 560))
        let controller = CustomChromeTestController()
        controller.hostWindow = win
        cv.controller = controller
        win.contentView = cv
        win.primaryCanvasView = cv

        let style = ZeroKitWindowChromeStyle(cornerRadiusPt: 22, topBarHeightPt: 52)
        win.enableCustomWindowChrome(style)

        XCTAssertTrue(win.hasCustomWindowChrome)
        XCTAssertFalse(win.hasUnifiedToolbarChrome)
        XCTAssertNil(win.toolbar)
        XCTAssertFalse(win.isOpaque)
        XCTAssertEqual(win.backgroundColor, .clear)
        XCTAssertTrue(win.hasShadow)
        XCTAssertTrue(win.isMovable)
        XCTAssertTrue(win.showsCustomStoplights)
        XCTAssertEqual(win.customStoplightFramesPt(), style.stoplightFramesPt)
        XCTAssertEqual(cv.layer?.cornerRadius, 22)
        XCTAssertEqual(cv.layer?.cornerCurve, .continuous)
        XCTAssertEqual(cv.layer?.masksToBounds, true)
        XCTAssertFalse(cv.mouseDownCanMoveWindow)

        // Attempt to stomp window opacity/color directly or via canvas behindWindowMode: must stay transparent!
        win.isOpaque = true
        win.backgroundColor = .black
        cv.behindWindowMode = .opaque
        XCTAssertFalse(win.isOpaque)
        XCTAssertEqual(win.backgroundColor, .clear)

        // Native traffic lights must be hidden while floating, and passthrough drag blocker mounted inside NSTitlebarView.
        for btn: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            XCTAssertEqual(win.standardWindowButton(btn)?.isHidden, true)
        }
        let tbView = try XCTUnwrap(win.standardWindowButton(.closeButton)?.superview)
        let blocker = tbView.subviews.first { $0 is ZeroKitTitlebarDragBlockerView }
        XCTAssertNotNil(blocker)
        XCTAssertEqual(blocker?.isHidden, false)
        XCTAssertEqual(blocker?.mouseDownCanMoveWindow, false)
        XCTAssertNil(blocker?.hitTest(NSPoint(x: 10, y: 10)))

        // Standard window actions & macOS Window > Move & Resize tiling stay enabled while isMovable == true.
        for sel in [
            #selector(NSWindow.performClose(_:)),
            #selector(NSWindow.performZoom(_:)),
            #selector(NSWindow.performMiniaturize(_:)),
            #selector(NSWindow.toggleFullScreen(_:))
        ] {
            let item = NSMenuItem(title: "", action: sel, keyEquivalent: "")
            XCTAssertTrue(win.validateUserInterfaceItem(item), "Expected \(sel) to remain valid")
        }

        // acceptsFirstMouse returns true for empty titlebar drag region and false for toolbar buttons / stoplights.
        let dragEvent = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 300, y: win.frame.height - 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: win.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        XCTAssertTrue(cv.acceptsFirstMouse(for: dragEvent))

        let buttonEvent = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 120, y: win.frame.height - 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: win.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1
        ))
        XCTAssertFalse(cv.acceptsFirstMouse(for: buttonEvent))

        // Disabling custom chrome cleanly restores native buttons and opaque backing.
        win.disableCustomWindowChrome()
        XCTAssertFalse(win.hasCustomWindowChrome)
        XCTAssertFalse(win.showsCustomStoplights)
        XCTAssertTrue(win.customStoplightFramesPt().isEmpty)
        XCTAssertEqual(cv.layer?.cornerRadius, 0)
        XCTAssertEqual(cv.layer?.masksToBounds, false)
        XCTAssertNil(tbView.subviews.first { $0 is ZeroKitTitlebarDragBlockerView })
        XCTAssertEqual(win.standardWindowButton(.closeButton)?.isHidden, false)
        XCTAssertTrue(win.isOpaque)
        win.close()
    }

    func testWindowStoplightsHitRegionsAnimationAndOffscreenRender() throws {
        let win = ZeroKitWindow(contentRect: NSRect(x: 120, y: 120, width: 480, height: 240), title: "Stoplights Render Test")
        let style = ZeroKitWindowChromeStyle(cornerRadiusPt: 22, topBarHeightPt: 52)
        win.enableCustomWindowChrome(style)

        let cv = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
        let controller = CustomChromeTestController()
        controller.hostWindow = win
        cv.controller = controller
        win.contentView = cv

        // Build scene with pointer inside stoplight group -> triggers hover animation and emits 3 AX regions.
        let ctx = cv.renderContext
        let vp = CGSize(width: 480, height: 240)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false)
        controller.buildScene(
            ctx: ctx,
            viewportPt: vp,
            scale: 2.0,
            isLightMode: false,
            hoveredID: nil,
            focusedID: nil,
            pointerPt: CGPoint(x: 26, y: 26)
        )
        let scene = ctx.finishScene()

        let stoplightRegions = scene.hitRegions.filter { $0.actionID.hasPrefix(ZeroKitWindowStoplights.actionPrefix) }
        XCTAssertEqual(stoplightRegions.count, 3)
        XCTAssertTrue(stoplightRegions.allSatisfy { $0.role == .button && !$0.isInteractive && $0.isEnabled })
        XCTAssertTrue(ZeroKitWindowStoplights.containsGroup(pointPt: CGPoint(x: 26, y: 26), window: win))
        XCTAssertFalse(ZeroKitWindowStoplights.containsGroup(pointPt: CGPoint(x: 260, y: 26), window: win))

        // Step hover animation to 1.0 under reduceMotion=true: returns true on arrival frame so final settled frame draws, then false once settled.
        XCTAssertTrue(controller.stoplights.step(dt: 1.0 / 60.0, reduceMotion: true))
        XCTAssertEqual(controller.stoplights.groupHoverAlpha, 1.0, accuracy: 0.001)
        XCTAssertFalse(controller.stoplights.step(dt: 1.0 / 60.0, reduceMotion: true))

        for isLight in [false, true] {
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: isLight)
            controller.buildScene(
                ctx: ctx,
                viewportPt: vp,
                scale: 2.0,
                isLightMode: isLight,
                hoveredID: nil,
                focusedID: nil,
                pointerPt: CGPoint(x: 26, y: 26)
            )
            let renderScene = ctx.finishScene()
            let offscreen = try XCTUnwrap(
                cv.compositor.encodeOffscreenTexture(scene: renderScene, widthPx: 960, heightPx: 480)
            )
            // Read back pixel at close stoplight center (26pt * 2 = 52px, 26pt * 2 = 52px)
            var px: [UInt8] = [0, 0, 0, 0]
            offscreen.texture.getBytes(
                &px,
                bytesPerRow: 4,
                from: MTLRegionMake2D(52, 52, 1, 1),
                mipmapLevel: 0
            )
            // Texture is BGRA8; red close stoplight (or Graphite) must be opaque and distinct from the clear blue/gray bg.
            XCTAssertEqual(px[3], 255, "Stoplight pixel must be opaque (lightMode=\(isLight))")
            XCTAssertGreaterThan(Int(px[2]), 100, "Close stoplight red channel should be visible (lightMode=\(isLight))")
        }

        // Hiding window buttons suppresses custom stoplight rendering cleanly.
        win.nativeWindowButtonsVisible = false
        XCTAssertFalse(win.showsCustomStoplights)
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false)
        controller.buildScene(
            ctx: ctx,
            viewportPt: vp,
            scale: 2.0,
            isLightMode: false,
            hoveredID: nil,
            focusedID: nil,
            pointerPt: CGPoint(x: 26, y: 26)
        )
        let hiddenScene = ctx.finishScene()
        XCTAssertTrue(hiddenScene.hitRegions.filter { $0.actionID.hasPrefix(ZeroKitWindowStoplights.actionPrefix) }.isEmpty)
        win.close()
    }

    func testModalOwnershipVoiceOverPressFullScreenNoneAndVisibilityCancellation() throws {
        // 1. Preserve explicit .fullScreenNone without creating invalid mutually exclusive collectionBehavior.
        let nonFSWin = ZeroKitWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 420), title: "No FullScreen")
        nonFSWin.collectionBehavior = [.fullScreenNone]
        nonFSWin.enableCustomWindowChrome(.macOSUnified)
        XCTAssertTrue(nonFSWin.collectionBehavior.contains(.fullScreenNone))
        XCTAssertFalse(nonFSWin.collectionBehavior.contains(.fullScreenPrimary))
        nonFSWin.close()

        // 2. Stoplights yield to active modal / context menu, cancel capture if hidden mid-press,
        //    and support VoiceOver accessibilityPerformPress while staying excluded from Tab loops.
        let win = ZeroKitWindow(contentRect: NSRect(x: 120, y: 120, width: 640, height: 420), title: "Modal & AX Stoplights")
        let cv = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        let controller = CustomChromeTestController()
        controller.hostWindow = win
        // Deliberately mark entire top bar as draggable to verify interactive scene hits still win!
        controller.dragRegion = CGRect(x: 0, y: 0, width: 640, height: 52)
        cv.controller = controller
        win.contentView = cv
        win.enableCustomWindowChrome(.macOSUnified)

        // Build and install a scene so cv.lastScene has the interactive toolbar button and stoplights, and AX bridge is synced.
        func installCurrentScene() {
            let ctx = cv.renderContext
            let vp = CGSize(width: 640, height: 420)
            ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: false)
            controller.buildScene(
                ctx: ctx,
                viewportPt: vp,
                scale: 2.0,
                isLightMode: false,
                hoveredID: nil,
                focusedID: nil,
                pointerPt: CGPoint(x: 26, y: 26)
            )
            cv.installSceneForTesting(ctx.finishScene())
        }
        installCurrentScene()

        // Interactive toolbar button inside an otherwise-draggable top bar must NOT accept first mouse as a drag.
        let btnEvt = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 122, y: win.frame.height - 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: win.windowNumber,
            context: nil,
            eventNumber: 10,
            clickCount: 1,
            pressure: 1
        ))
        XCTAssertFalse(cv.acceptsFirstMouse(for: btnEvt))

        // Stoplight group must NOT accept first mouse as a drag even when controller.dragRegion covers x=0..640.
        let stoplightEvt = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 26, y: win.frame.height - 26),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: win.windowNumber,
            context: nil,
            eventNumber: 11,
            clickCount: 1,
            pressure: 1
        ))
        XCTAssertFalse(cv.acceptsFirstMouse(for: stoplightEvt))

        // When a modal owns the window (activeModalMinZOrder != nil), stoplight mouseDown must NOT capture.
        controller.modalMinZOrder = 4000
        win.sendEvent(stoplightEvt)
        XCTAssertNil(win.trackedStoplight, "Stoplights must yield while an active modal owns the window")

        // Clear modal: mouseDown on close stoplight captures; hiding buttons mid-press cancels capture cleanly.
        controller.modalMinZOrder = nil
        win.sendEvent(stoplightEvt)
        XCTAssertEqual(win.trackedStoplight, .close)
        win.nativeWindowButtonsVisible = false
        XCTAssertNil(win.trackedStoplight, "Hiding custom stoplights must cancel any in-flight press capture")
        win.nativeWindowButtonsVisible = true

        // VoiceOver AX element for Close stoplight must allow accessibilityPerformPress and execute cleanly.
        installCurrentScene()
        let axChildren = (cv.accessibilityChildren() as? [ZeroKitAXElement]) ?? []
        let closeAX = try XCTUnwrap(axChildren.first { $0.regionID == "ax-\(ZeroKitWindowStoplights.closeActionID)" })
        XCTAssertTrue(closeAX.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformPress)))

        // While modal owns the window, VoiceOver press on a stoplight is blocked.
        controller.modalMinZOrder = 4000
        XCTAssertFalse(closeAX.accessibilityPerformPress())
        controller.modalMinZOrder = nil

        // When no modal owns the window, VoiceOver press routes cleanly to window.performClose(_:).
        final class CloseSpyDelegate: NSObject, NSWindowDelegate {
            var closeRequested = false
            func windowShouldClose(_ sender: NSWindow) -> Bool {
                closeRequested = true
                return false
            }
        }
        let closeSpy = CloseSpyDelegate()
        win.delegate = closeSpy
        XCTAssertTrue(closeAX.accessibilityPerformPress())
        XCTAssertTrue(closeSpy.closeRequested)
        win.delegate = nil

        // Replacing contentView clears the old contentView's corner mask AND prevents invisible stoplight capture.
        let replacement = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        win.contentView = replacement
        XCTAssertEqual(cv.layer?.cornerRadius, 0)
        XCTAssertEqual(cv.layer?.masksToBounds, false)
        XCTAssertEqual(replacement.layer?.cornerRadius, ZeroKitWindowChromeStyle.macOSUnified.cornerRadiusPt)
        win.sendEvent(stoplightEvt)
        XCTAssertNil(win.trackedStoplight, "Unrendered stoplights on a plain NSView must never capture clicks")

        // Two-canvas regression: modal or context menu on sibling canvas B blocks VoiceOver stoplight press on canvas A.
        let multiWin = ZeroKitWindow(contentRect: NSRect(x: 120, y: 120, width: 640, height: 420), title: "Multi-Canvas Modal")
        let multiRoot = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        let canvasA = try ZeroKitCanvasView(frame: multiRoot.bounds)
        let ctrlA = CustomChromeTestController()
        ctrlA.hostWindow = multiWin
        canvasA.controller = ctrlA
        multiRoot.addSubview(canvasA)

        let canvasB = try ZeroKitCanvasView(frame: NSRect(x: 220, y: 100, width: 320, height: 220))
        let ctrlB = CustomChromeTestController()
        ctrlB.hostWindow = multiWin
        canvasB.controller = ctrlB
        multiRoot.addSubview(canvasB)

        multiWin.contentView = multiRoot
        multiWin.enableCustomWindowChrome(.macOSUnified)

        let ctxA = canvasA.renderContext
        ctxA.beginFrame(viewportPt: CGSize(width: 640, height: 420), scale: 2.0, isLightMode: false)
        ctrlA.buildScene(ctx: ctxA, viewportPt: CGSize(width: 640, height: 420), scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: CGPoint(x: 26, y: 26))
        canvasA.installSceneForTesting(ctxA.finishScene())

        let axA = (canvasA.accessibilityChildren() as? [ZeroKitAXElement]) ?? []
        let closeAXA = try XCTUnwrap(axA.first { $0.regionID == "ax-\(ZeroKitWindowStoplights.closeActionID)" })

        // Sibling canvas B opens a modal -> blocks BOTH VoiceOver (stoplights + ordinary buttons) AND full down/up click on canvas A!
        ctrlB.modalMinZOrder = 4000
        XCTAssertFalse(closeAXA.accessibilityPerformPress(), "Modal on sibling canvas B must block VoiceOver stoplight activation on canvas A")
        let btnAXA = try XCTUnwrap(axA.first { $0.regionID == "ax-tb-testButton" })
        XCTAssertFalse(btnAXA.accessibilityPerformPress(), "Modal on sibling canvas B must block VoiceOver activation of ordinary controls on canvas A")
        let clickOnButtonADown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 122, y: multiWin.frame.height - 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: multiWin.windowNumber,
            context: nil,
            eventNumber: 12,
            clickCount: 1,
            pressure: 1
        ))
        let clickOnButtonAUp = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: NSPoint(x: 122, y: multiWin.frame.height - 20),
            modifierFlags: [],
            timestamp: 0.05,
            windowNumber: multiWin.windowNumber,
            context: nil,
            eventNumber: 13,
            clickCount: 1,
            pressure: 0
        ))
        multiWin.sendEvent(clickOnButtonADown)
        multiWin.sendEvent(clickOnButtonAUp)
        XCTAssertEqual(ctrlA.buttonClickCount, 0, "Modal on sibling canvas B must block full click lifecycle reaching canvas A")
        XCTAssertFalse(canvasA.acceptsFirstMouse(for: clickOnButtonADown))
        ctrlB.modalMinZOrder = nil

        // Sibling canvas B opens a context menu -> blocks VoiceOver close on canvas A, and outside click dismisses it!
        let dummyMenu = NSMenu()
        dummyMenu.addItem(NSMenuItem(title: "Test", action: nil, keyEquivalent: ""))
        canvasB.openAnchoredGlassMenu(dummyMenu, anchorRectPt: CGRect(x: 10, y: 10, width: 80, height: 24))
        XCTAssertTrue(canvasB.hasActiveContextMenuBlocking)
        XCTAssertFalse(closeAXA.accessibilityPerformPress(), "Context menu on sibling canvas B must block VoiceOver stoplight activation on canvas A")
        multiWin.sendEvent(clickOnButtonADown)
        XCTAssertFalse(canvasB.hasActiveContextMenuBlocking, "Outside click targeting sibling canvas A must dismiss canvas B's context menu")
        XCTAssertFalse(multiWin.hasBlockingModalOrContextMenu())
        canvasB.dismissContextMenu(animated: false)

        // AppKit view occluding stoplights blocks both pointer capture and VoiceOver press — including directly on a FLIPPED contentView!
        final class OpaqueCoverView: NSView {
            override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
        }
        let flippedWin = ZeroKitWindow(contentRect: NSRect(x: 120, y: 120, width: 640, height: 420), title: "Flipped Occluder")
        let flippedCanvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        let flippedCtrl = CustomChromeTestController()
        flippedCtrl.hostWindow = flippedWin
        flippedCanvas.controller = flippedCtrl
        flippedWin.contentView = flippedCanvas
        flippedWin.enableCustomWindowChrome(.macOSUnified)
        let fCtx = flippedCanvas.renderContext
        fCtx.beginFrame(viewportPt: CGSize(width: 640, height: 420), scale: 2.0, isLightMode: false)
        flippedCtrl.buildScene(ctx: fCtx, viewportPt: CGSize(width: 640, height: 420), scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: nil, pointerPt: CGPoint(x: 26, y: 26))
        flippedCanvas.installSceneForTesting(fCtx.finishScene())
        // Flipped canvas: top-left corner is y = 0..60 (NOT height-60..height)!
        let flippedCover = OpaqueCoverView(frame: NSRect(x: 0, y: 0, width: 120, height: 60))
        flippedCanvas.addSubview(flippedCover)
        let flippedCloseClick = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 26, y: flippedWin.frame.height - 26),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: flippedWin.windowNumber,
            context: nil,
            eventNumber: 14,
            clickCount: 1,
            pressure: 1
        ))
        let flippedAX = (flippedCanvas.accessibilityChildren() as? [ZeroKitAXElement])?.first { $0.regionID == "ax-\(ZeroKitWindowStoplights.closeActionID)" }
        flippedWin.sendEvent(flippedCloseClick)
        XCTAssertNil(flippedWin.trackedStoplight, "Occluding subview on a flipped ZeroKitCanvasView contentView must block stoplight capture")
        XCTAssertEqual(flippedAX?.accessibilityPerformPress(), false, "Occluding subview on a flipped ZeroKitCanvasView contentView must block VoiceOver stoplight press")
        flippedCover.removeFromSuperview()
        flippedWin.close()

        // Opacity-0 stoplight suppression: ctx.withOpacity(0) must emit zero stoplight HitRegions.
        let zeroOpCtx = canvasA.renderContext
        zeroOpCtx.beginFrame(viewportPt: CGSize(width: 640, height: 420), scale: 2.0, isLightMode: false)
        zeroOpCtx.withOpacity(0.0) {
            ctrlA.stoplights.buildScene(ctx: zeroOpCtx, window: multiWin, isLightMode: false, pointerPt: CGPoint(x: 26, y: 26))
        }
        let zeroOpScene = zeroOpCtx.finishScene()
        XCTAssertTrue(zeroOpScene.hitRegions.filter { $0.actionID.hasPrefix(ZeroKitWindowStoplights.actionPrefix) }.isEmpty, "ctx.withOpacity(0) must not emit actionable stoplights")

        // Higher-zOrder NON-interactive scene overlay covering a stoplight must block activation.
        let occCtx = canvasA.renderContext
        occCtx.beginFrame(viewportPt: CGSize(width: 640, height: 420), scale: 2.0, isLightMode: false)
        ctrlA.stoplights.buildScene(ctx: occCtx, window: multiWin, isLightMode: false, pointerPt: CGPoint(x: 26, y: 26), zOrder: 6000)
        occCtx.registerHit(HitRegion(
            id: "ax-overlay-scrim",
            actionID: "overlay:scrim",
            rectPt: CGRect(x: 0, y: 0, width: 120, height: 60),
            zOrder: 7000,
            role: .group,
            label: "Scrim",
            isEnabled: true,
            isInteractive: false
        ))
        canvasA.installSceneForTesting(occCtx.finishScene())
        let closeClickA = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 26, y: multiWin.frame.height - 26),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: multiWin.windowNumber,
            context: nil,
            eventNumber: 15,
            clickCount: 1,
            pressure: 1
        ))
        multiWin.sendEvent(closeClickA)
        XCTAssertNil(multiWin.trackedStoplight, "Higher-zOrder non-interactive overlay must block stoplight capture")

        // Hidden canvas blocks cached VoiceOver element press; plain NSWindow also rejects stoplight AX press.
        canvasA.isHidden = true
        XCTAssertFalse(closeAXA.accessibilityPerformPress(), "Hidden canvas must block cached VoiceOver stoplight press")
        canvasA.isHidden = false

        let plainWin = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        plainWin.isReleasedWhenClosed = false
        let plainCanvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let plainCtx = plainCanvas.renderContext
        plainCtx.beginFrame(viewportPt: CGSize(width: 400, height: 300), scale: 1.0, isLightMode: false)
        plainCtx.registerHit(HitRegion(
            id: "ax-\(ZeroKitWindowStoplights.closeActionID)",
            actionID: ZeroKitWindowStoplights.closeActionID,
            rectPt: CGRect(x: 19, y: 19, width: 14, height: 14),
            zOrder: 6000,
            role: .button,
            label: "Close",
            isEnabled: true,
            isInteractive: false
        ))
        plainCanvas.installSceneForTesting(plainCtx.finishScene())
        plainWin.contentView = plainCanvas
        let plainAX = (plainCanvas.accessibilityChildren() as? [ZeroKitAXElement])?.first { $0.regionID == "ax-\(ZeroKitWindowStoplights.closeActionID)" }
        XCTAssertEqual(plainAX?.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.accessibilityPerformPress)), false)
        XCTAssertEqual(plainAX?.accessibilityPerformPress(), false)
        plainWin.close()

        // Clipped-out stoplight HitRegion must never capture clicks.
        let clippedCtx = canvasA.renderContext
        clippedCtx.beginFrame(viewportPt: CGSize(width: 640, height: 420), scale: 2.0, isLightMode: false)
        clippedCtx.registerHit(HitRegion(
            id: "ax-\(ZeroKitWindowStoplights.closeActionID)",
            actionID: ZeroKitWindowStoplights.closeActionID,
            rectPt: CGRect(x: 19, y: 19, width: 14, height: 14),
            clipRectPt: CGRect(x: 200, y: 200, width: 100, height: 100),
            zOrder: 6000,
            role: .button,
            label: "Close",
            isEnabled: true,
            isInteractive: false
        ))
        canvasA.installSceneForTesting(clippedCtx.finishScene())
        multiWin.sendEvent(closeClickA)
        XCTAssertNil(multiWin.trackedStoplight, "Clipped-out stoplight must never capture clicks")

        // Prior transparent backing is preserved on disableCustomWindowChrome().
        let glassWin = ZeroKitWindow(contentRect: NSRect(x: 120, y: 120, width: 400, height: 300), title: "Glass Restore")
        glassWin.isOpaque = false
        glassWin.backgroundColor = .clear
        glassWin.enableCustomWindowChrome(.macOSUnified)
        glassWin.disableCustomWindowChrome()
        XCTAssertFalse(glassWin.isOpaque)
        XCTAssertEqual(glassWin.backgroundColor, .clear)

        win.close()
        multiWin.close()
        glassWin.close()
    }
}
#endif
