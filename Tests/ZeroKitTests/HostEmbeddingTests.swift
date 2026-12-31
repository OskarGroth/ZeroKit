#if os(macOS)
import AppKit
import AVFoundation
import Metal
import XCTest
@testable import ZeroKitCore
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

@MainActor
private final class MinimalTextController: ZeroKitPageController {
    var editor = TextEditorState(text: "Hello")
    var isEditing = false

    var activeTextInputContext: ActiveTextInputContext? {
        guard isEditing else { return nil }
        return nil
    }

    func readActiveTextEditor() -> TextEditorState? {
        isEditing ? editor : nil
    }

    func mutateActiveTextEditor(_ body: (inout TextEditorState) -> Void) {
        guard isEditing else { return }
        body(&editor)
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
        ctx.addRect(
            CGRect(origin: .zero, size: viewportPt),
            fill: SIMD4<Float>(0.15, 0.25, 0.45, 1.0),
            layer: .baseChrome
        )
    }
}

@MainActor
final class HostEmbeddingTests: XCTestCase {

    // 1. managesWindowAppearance opt-out preserves host NSWindow opacity & backgroundColor
    func testManagesWindowAppearanceOptOutPreservesHostWindow() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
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

    // 2. Undo/Redo responder chain fallback to host UndoManager & upstream responder + title restoration
    func testUndoRedoFallbackToHostUndoManagerAndTitleRestoration() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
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

        // No active ZeroKit text input -> delegates to host UndoManager
        XCTAssertTrue(canvas.validateMenuItem(undoItem))
        XCTAssertEqual(undoItem.title, delegate.customUndoManager.undoMenuItemTitle)
        XCTAssertFalse(canvas.validateMenuItem(redoItem))

        canvas.undo(nil)
        XCTAssertEqual(hostValue, 1, "ZeroKitCanvasView.undo(_:) must fall back to host UndoManager when no text editor is active")

        XCTAssertTrue(canvas.validateMenuItem(redoItem))
        XCTAssertEqual(redoItem.title, delegate.customUndoManager.redoMenuItemTitle)
        canvas.redo(nil)
        XCTAssertEqual(hostValue, 2, "ZeroKitCanvasView.redo(_:) must fall back to host UndoManager when no text editor is active")

        // Activate ZeroKit text editor -> Undo targets editor and resets menu title away from host action name
        ctrl.isEditing = true
        ctrl.editor.insertText(" World")
        XCTAssertEqual(ctrl.editor.text, "Hello World")
        XCTAssertTrue(canvas.validateMenuItem(undoItem))
        XCTAssertFalse(undoItem.title.contains("Change Value"), "Active ZeroKit text editor must reset stale host undo menu title")

        canvas.undo(nil)
        XCTAssertEqual(ctrl.editor.text, "Hello", "Active ZeroKit text editor must receive undo instead of host UndoManager")
        XCTAssertEqual(hostValue, 2, "Host UndoManager must remain untouched while ZeroKit text editor handles undo")

        // Upstream custom responder implementing undo(_:) directly takes priority over window UndoManager
        ctrl.isEditing = false
        let customContainer = TestUpstreamUndoContainerView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        win.contentView = customContainer
        customContainer.addSubview(canvas)

        XCTAssertTrue(canvas.validateMenuItem(undoItem))
        XCTAssertEqual(undoItem.title, "Undo Custom Container")
        canvas.undo(nil)
        XCTAssertEqual(customContainer.undoCount, 1)
    }

    // 3. isKeyboardFocusable controls acceptsFirstResponder and resigns active focus
    func testIsKeyboardFocusableControlsAcceptsFirstResponder() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), device: dev)
        win.contentView = canvas

        XCTAssertTrue(canvas.isKeyboardFocusable)
        XCTAssertTrue(canvas.acceptsFirstResponder)
        XCTAssertTrue(win.makeFirstResponder(canvas))
        XCTAssertTrue(win.firstResponder === canvas)

        canvas.isKeyboardFocusable = false
        XCTAssertFalse(canvas.acceptsFirstResponder)
        XCTAssertFalse(canvas.canBecomeKeyView, "Non-focusable canvas must be excluded from AppKit Tab key-view traversal")
        XCTAssertFalse(win.firstResponder === canvas, "Disabling isKeyboardFocusable must resign active first responder")
        _ = win.makeFirstResponder(canvas)
        XCTAssertFalse(win.firstResponder === canvas, "Non-focusable canvas must refuse programmatic makeFirstResponder")
    }

    // 5. External glass backdrop is copied & bound to sceneTex for sharp modes (SurfaceMaterial blur<2 & ClearControlLens)
    func testExternalGlassBackdropBoundToSceneTexForSharpModes() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let comp = try Compositor(device: dev)

        // Create a 256x256 external backdrop filled with bright magenta (BGRA: B=255, G=0, R=255, A=255)
        let extDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 256, height: 256, mipmapped: false)
        extDesc.usage = [.shaderRead]
        extDesc.storageMode = .shared
        let extTex = try XCTUnwrap(dev.makeTexture(descriptor: extDesc))
        var bytes = [UInt8](repeating: 0, count: 256 * 256 * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i + 0] = 255 // B
            bytes[i + 1] = 0   // G
            bytes[i + 2] = 255 // R
            bytes[i + 3] = 255 // A
        }
        extTex.replace(
            region: MTLRegionMake2D(0, 0, 256, 256),
            mipmapLevel: 0,
            withBytes: bytes,
            bytesPerRow: 256 * 4
        )

        let ctx = RenderContext(atlas: comp.atlas)

        // A. Mode 1 only -> does NOT require sharp externalSceneTex
        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.externalGlassBackdropSizePx = SIMD2<Float>(256, 256)
        ctx.addLiquidGlass(CGRect(x: 10, y: 10, width: 100, height: 60), radiusPt: 12, layer: .glassChrome)
        let mode1Scene = ctx.finishScene()
        XCTAssertFalse(mode1Scene.needsSharpSceneTexture, "Mode 1 Liquid Glass alone must not trigger sharp externalSceneTex allocation")

        // B. Mode 12 SurfaceMaterial with blurRadiusPt == 0 samples sceneTex directly -> must sample bright magenta from extTex
        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.externalGlassBackdropSizePx = SIMD2<Float>(256, 256)
        ctx.externalGlassBackdropOffsetPx = SIMD2<Float>(32, 32)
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
        ctx.addMaterial(CGRect(x: 10, y: 10, width: 100, height: 60), radiusPt: 8, material: sharpMat, layer: .glassChrome)
        let matScene = ctx.finishScene()
        XCTAssertTrue(matScene.needsSharpSceneTexture)

        let (matTex, _) = try XCTUnwrap(comp.encodeOffscreenTexture(scene: matScene, widthPx: 120, heightPx: 80, waitUntilCompleted: true))
        var samplePixel = [UInt8](repeating: 0, count: 4)
        matTex.getBytes(&samplePixel, bytesPerRow: 4, from: MTLRegionMake2D(60, 40, 1, 1), mipmapLevel: 0)
        // BGRA8Unorm: B > 200, G < 30, R > 200, A > 240
        XCTAssertGreaterThan(samplePixel[0], 200, "SurfaceMaterial(blur=0) blue channel must come from externalGlassBackdropTexture")
        XCTAssertLessThan(samplePixel[1], 30, "SurfaceMaterial(blur=0) green channel must stay low from external magenta backdrop")
        XCTAssertGreaterThan(samplePixel[2], 200, "SurfaceMaterial(blur=0) red channel must come from externalGlassBackdropTexture")
        XCTAssertGreaterThan(samplePixel[3], 240)

        // C. Mode 7 ClearControlLens samples sceneTex directly -> must refract bright magenta from extTex
        ctx.beginFrame(viewportPt: CGSize(width: 120, height: 80), scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0, 0, 0, 0)
        ctx.externalGlassBackdropTexture = extTex
        ctx.externalGlassBackdropSizePx = SIMD2<Float>(256, 256)
        ctx.externalGlassBackdropOffsetPx = SIMD2<Float>(32, 32)
        ctx.addClearGlassLens(CGRect(x: 10, y: 10, width: 100, height: 60), radiusPt: 20, layer: .glassChrome)
        let lensScene = ctx.finishScene()
        XCTAssertTrue(lensScene.needsSharpSceneTexture)

        let (lensTex, _) = try XCTUnwrap(comp.encodeOffscreenTexture(scene: lensScene, widthPx: 120, heightPx: 80, waitUntilCompleted: true))
        lensTex.getBytes(&samplePixel, bytesPerRow: 4, from: MTLRegionMake2D(60, 40, 1, 1), mipmapLevel: 0)
        XCTAssertGreaterThan(samplePixel[0], 170, "ClearControlLens blue channel must refract externalGlassBackdropTexture")
        XCTAssertLessThan(samplePixel[1], 60, "ClearControlLens green channel must reflect external magenta backdrop")
        XCTAssertGreaterThan(samplePixel[2], 170, "ClearControlLens red channel must refract externalGlassBackdropTexture")
    }

    // 6. Configurable preferredMaximumDrawableCount & enablesDrawableDrainSkip survive resize transitions
    func testPreferredMaximumDrawableCountSurvivesLiveResize() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), device: dev)

        XCTAssertEqual(canvas.preferredMaximumDrawableCount, 2)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 2)
        XCTAssertTrue(canvas.enablesDrawableDrainSkip)

        canvas.preferredMaximumDrawableCount = 3
        XCTAssertEqual(canvas.preferredMaximumDrawableCount, 3)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 3)

        canvas.isProgrammaticLiveResize = true
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 3)
        canvas.isProgrammaticLiveResize = false
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 3, "Ending programmatic live resize must restore preferredMaximumDrawableCount (3), not hardcoded 2")

        canvas.viewWillStartLiveResize()
        canvas.viewDidEndLiveResize()
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 3, "Ending live resize must restore preferredMaximumDrawableCount (3), not hardcoded 2")

        // Clamping bounds
        canvas.preferredMaximumDrawableCount = 1
        XCTAssertEqual(canvas.preferredMaximumDrawableCount, 2)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 2)
        canvas.preferredMaximumDrawableCount = 9
        XCTAssertEqual(canvas.preferredMaximumDrawableCount, 3)
        XCTAssertEqual(canvas.metalLayer.maximumDrawableCount, 3)
    }

    // 7. Non-blocking GPU-only offscreen render and side-effect-free captureHeadlessTexture
    func testNonBlockingOffscreenTextureAndCaptureHeadlessTexture() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
        let canvas = try ZeroKitCanvasView(frame: NSRect(x: 0, y: 0, width: 200, height: 120), device: dev)
        let ctrl = MinimalTextController()
        canvas.controller = ctrl

        XCTAssertNil(canvas.lastScene)
        let initialGen = canvas.sceneGeneration

        // Submit 6 consecutive non-blocking GPU-only captures to verify inflightSemaphore signaling never deadlocks
        for _ in 0..<6 {
            let tex = try XCTUnwrap(canvas.captureHeadlessTexture(scaleOverride: 1.0, waitUntilCompleted: false))
            XCTAssertEqual(tex.width, 200)
            XCTAssertEqual(tex.height, 120)
            XCTAssertEqual(tex.storageMode, .private, "Non-blocking captureHeadlessTexture must allocate GPU-only .private texture")
        }
        XCTAssertNil(canvas.lastScene, "captureHeadlessTexture must not mutate canvas.lastScene")
        XCTAssertEqual(canvas.sceneGeneration, initialGen, "captureHeadlessTexture must not mutate canvas.sceneGeneration")
    }

    // 9. VideoTextureProvider remote/HLS looping, stalling, and isActivelyPlaying behavior
    func testVideoTextureProviderRemoteHLSAndLocalLoopingConfig() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { return }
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

        // Pausing an owned looping slot accurately reflects in hasActivePlayingVideo
        provider.stop(slotKey: "local")
        hlsPlayer.pause()
        XCTAssertFalse(provider.hasActivePlayingVideo, "Paused owned looping slot must report hasActivePlayingVideo == false")

        // Remote non-looping URL uses actionAtItemEnd = .pause and waits to minimize stalling
        provider.start(slotKey: "hls_once", mediaID: "hls_2", url: hlsURL, loop: false, isMuted: true)
        let oncePlayer = try XCTUnwrap(provider.player(for: "hls_once"))
        XCTAssertEqual(oncePlayer.actionAtItemEnd, .pause)
        XCTAssertTrue(oncePlayer.automaticallyWaitsToMinimizeStalling)

        provider.stopAll()
        XCTAssertNil(provider.player(for: "hls"))
        XCTAssertNil(provider.player(for: "hls_once"))
    }
}
#endif
