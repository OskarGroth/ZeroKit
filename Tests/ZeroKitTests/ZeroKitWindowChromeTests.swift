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

        // Step hover animation to 1.0 under reduceMotion=true and verify offscreen Metal render paints all 3 colored circles.
        _ = controller.stoplights.step(dt: 1.0 / 60.0, reduceMotion: true)
        XCTAssertEqual(controller.stoplights.groupHoverAlpha, 1.0, accuracy: 0.001)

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
}
#endif
