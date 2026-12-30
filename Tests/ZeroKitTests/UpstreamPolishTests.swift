import AppKit
import CoreGraphics
import Metal
import XCTest
@testable @_spi(ZeroKitGPU) import ZeroKitCore
@testable import ZeroKitMac
@testable import ZeroKitUI

final class UpstreamPolishTests: XCTestCase {

    // MARK: - 1. MorphGroup & HeroTransition live spring retuning + isSettled(id:)

    func testMorphGroupAndHeroTransitionLiveRetuningAndIsSettled() {
        let fastClose = MorphGroup(response: 0.45, dampingFraction: 0.90)
        let slowBaseline = MorphGroup(response: 0.45, dampingFraction: 0.90)

        let openRect = CGRect(x: 100, y: 100, width: 320, height: 220)
        let closedRect = CGRect(x: 100, y: 100, width: 80, height: 36)

        // Untracked IDs report settled
        XCTAssertTrue(fastClose.isSettled(id: "popover"))
        XCTAssertTrue(fastClose.isSettled)

        // Seed both groups identically at closedRect, then start springing toward openRect
        fastClose.beginFrame()
        slowBaseline.beginFrame()
        _ = fastClose.resolve(id: "popover", targetRect: closedRect, targetRadiusPt: 18, targetOpacity: 0.0)
        _ = slowBaseline.resolve(id: "popover", targetRect: closedRect, targetRadiusPt: 18, targetOpacity: 0.0)
        XCTAssertTrue(fastClose.isSettled(id: "popover"))

        fastClose.beginFrame()
        slowBaseline.beginFrame()
        _ = fastClose.resolve(id: "popover", targetRect: openRect, targetRadiusPt: 14, targetOpacity: 1.0)
        _ = slowBaseline.resolve(id: "popover", targetRect: openRect, targetRadiusPt: 14, targetOpacity: 1.0)
        XCTAssertFalse(fastClose.isSettled(id: "popover"))
        XCTAssertFalse(fastClose.isSettled)

        // Advance 4 frames together so both build identical non-zero position & velocity
        for _ in 0..<4 {
            _ = fastClose.step(dt: 1.0 / 120.0)
            _ = slowBaseline.step(dt: 1.0 / 120.0)
        }
        let velBefore = fastClose.velocity(for: "popover")
        XCTAssertNotNil(velBefore)
        XCTAssertGreaterThan(velBefore!.dw, 50.0, "Spring should have active velocity before retuning")

        // Live-retune `fastClose` to a much snappier asymmetric spring; position & velocity must be preserved!
        fastClose.response = 0.14
        fastClose.dampingFraction = 0.94
        let velAfter = fastClose.velocity(for: "popover")
        XCTAssertEqual(velAfter!.dw, velBefore!.dw, accuracy: 1e-3, "Live retuning must preserve velocity")

        // Step both for 0.18s: the retuned track must advance significantly closer to openRect than slowBaseline
        for _ in 0..<22 {
            _ = fastClose.step(dt: 1.0 / 120.0)
            _ = slowBaseline.step(dt: 1.0 / 120.0)
        }
        let fastFrame = fastClose.resolve(id: "popover", targetRect: openRect, targetRadiusPt: 14, targetOpacity: 1.0)
        let slowFrame = slowBaseline.resolve(id: "popover", targetRect: openRect, targetRadiusPt: 14, targetOpacity: 1.0)
        XCTAssertGreaterThan(
            fastFrame.rect.width,
            slowFrame.rect.width + 25.0,
            "Live-retuned MorphGroup track must respond faster than unretuned baseline (\(fastFrame.rect.width) vs \(slowFrame.rect.width))"
        )

        // Test NaN/Inf/sub-minimum & extreme damping clamping safety + verify clamped write actually retunes active track!
        fastClose.setTiming(response: .nan, dampingFraction: -.infinity)
        XCTAssertTrue(fastClose.response.isFinite && fastClose.response >= 0.05)
        XCTAssertTrue(fastClose.dampingFraction.isFinite && fastClose.dampingFraction >= 0.2)

        let clampedGroup = MorphGroup(response: 1.2, dampingFraction: 0.9)
        let unretunedSlow = MorphGroup(response: 1.2, dampingFraction: 0.9)
        clampedGroup.beginFrame()
        unretunedSlow.beginFrame()
        _ = clampedGroup.resolve(id: "c", targetRect: closedRect)
        _ = unretunedSlow.resolve(id: "c", targetRect: closedRect)
        clampedGroup.beginFrame()
        unretunedSlow.beginFrame()
        _ = clampedGroup.resolve(id: "c", targetRect: openRect)
        _ = unretunedSlow.resolve(id: "c", targetRect: openRect)
        // Clamped below 0.05 and above 2.0: must still retune existing track AND remain unconditionally stable!
        clampedGroup.response = 0.001
        clampedGroup.dampingFraction = 5.0
        XCTAssertEqual(clampedGroup.response, 0.05, accuracy: 1e-5)
        XCTAssertEqual(clampedGroup.dampingFraction, 2.0, accuracy: 1e-5)
        for _ in 0..<24 {
            _ = clampedGroup.step(dt: 1.0 / 120.0)
            _ = unretunedSlow.step(dt: 1.0 / 120.0)
        }
        let clampedFrame = clampedGroup.resolve(id: "c", targetRect: openRect)
        let slowRefFrame = unretunedSlow.resolve(id: "c", targetRect: openRect)
        XCTAssertTrue(clampedFrame.rect.width.isFinite && clampedFrame.rect.width >= closedRect.width, "Extreme clamped damping must remain finite and non-divergent")
        XCTAssertGreaterThan(clampedFrame.rect.width, slowRefFrame.rect.width + 40.0, "Clamped response=0.001->0.05 must actually retune existing tracks!")

        // Step to settlement with fast timing -> isSettled(id:) and isSettled must become true
        fastClose.setTiming(response: 0.14, dampingFraction: 0.96)
        for _ in 0..<240 {
            if !fastClose.step(dt: 1.0 / 120.0) { break }
        }
        XCTAssertTrue(fastClose.isSettled(id: "popover"), "Track should settle cleanly")
        XCTAssertTrue(fastClose.isSettled, "Group should report settled once all tracks settle")

        // Verify HeroTransition live retuning preserves flight and accelerates convergence
        let heroFast = HeroTransition(response: 0.50, dampingFraction: 0.90)
        let heroSlow = HeroTransition(response: 0.50, dampingFraction: 0.90)
        heroFast.present(id: "card", fromRect: closedRect, fromRadiusPt: 10, toRect: openRect, toRadiusPt: 16)
        heroSlow.present(id: "card", fromRect: closedRect, fromRadiusPt: 10, toRect: openRect, toRadiusPt: 16)
        for _ in 0..<4 {
            _ = heroFast.step(dt: 1.0 / 120.0)
            _ = heroSlow.step(dt: 1.0 / 120.0)
        }
        heroFast.setTiming(response: 0.15, dampingFraction: 0.92)
        for _ in 0..<20 {
            _ = heroFast.step(dt: 1.0 / 120.0)
            _ = heroSlow.step(dt: 1.0 / 120.0)
        }
        XCTAssertGreaterThan(
            heroFast.flight(for: "card")?.progress ?? 0,
            (heroSlow.flight(for: "card")?.progress ?? 0) + 0.15,
            "HeroTransition live retuning must accelerate active flights"
        )
    }

    // MARK: - 2. Stateless / Immediate-Mode MacOSControls + Popover Glass Layering

    func testMacOSControlsStatelessEntryPointsGlassLayerAndSpringStateStore() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let store = ControlStateStore()
        let vp = CGSize(width: 520, height: 340)

        // Frame 1: Draw all stateless MacOSControls including an `.overlay` popover switch + slider with active lift
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0)
        _ = MacOSControls.drawPushButton(into: ctx, id: "btn_ok", rectPt: CGRect(x: 20, y: 20, width: 96, height: 24), title: "Apply", style: .borderedProminent, isFocused: true)
        _ = MacOSControls.drawSwitch(into: ctx, id: "sw_base", rectPt: CGRect(x: 20, y: 60, width: 120, height: 28), isOn: true, isPressed: true, state: store, layer: .baseChrome)
        _ = MacOSControls.drawSwitch(into: ctx, id: "sw_popover", rectPt: CGRect(x: 20, y: 100, width: 120, height: 28), isOn: true, liftProgress: 0.9, isPressed: true, layer: .overlay)
        _ = MacOSControls.drawSwitch(into: ctx, id: "sw_menu", rectPt: CGRect(x: 20, y: 250, width: 120, height: 28), isOn: true, liftProgress: 0.85, isPressed: true, layer: .menuOverlay)
        _ = MacOSControls.drawSwitch(into: ctx, id: "sw_disabled", rectPt: CGRect(x: 20, y: 140, width: 120, height: 28), isOn: false, liftProgress: 1.0, isPressed: true, isEnabled: false, layer: .baseChrome)
        _ = MacOSControls.drawCheckbox(into: ctx, id: "chk_1", origin: CGPoint(x: 20, y: 180), label: "Enable HDR", state: .on, isFocused: true)
        _ = MacOSControls.drawRadioButton(into: ctx, id: "rad_1", origin: CGPoint(x: 20, y: 210), label: "Auto", isSelected: true, groupID: "mode")
        _ = MacOSControls.drawSegmentedControl(into: ctx, idPrefix: "seg", rectPt: CGRect(x: 180, y: 20, width: 200, height: 24), segments: ["One", "Two", "Three"], selectedIndex: 1)
        _ = MacOSControls.drawSlider(into: ctx, id: "sld_popover", rectPt: CGRect(x: 180, y: 64, width: 200, height: 16), value: 0.6, isDragging: true, isFocused: true, layer: .overlay)
        _ = MacOSControls.drawPopUpButton(into: ctx, id: "pop_1", rectPt: CGRect(x: 180, y: 100, width: 150, height: 24), selectedTitle: "Display P3", isOpen: true, isFocused: true)
        _ = MacOSControls.drawStepper(into: ctx, idPrefix: "stp", origin: CGPoint(x: 180, y: 140), label: "Count", isEnabled: false)
        MacOSControls.drawProgressBar(into: ctx, rectPt: CGRect(x: 180, y: 182, width: 160, height: 12), progress: 0.65)
        MacOSControls.drawSpinner(into: ctx, rectPt: CGRect(x: 360, y: 180, width: 16, height: 16), phaseSeconds: 0.25)
        let scene = ctx.finishScene()

        // Hit regions registered cleanly with proper roles, focus, expansion, & enabled flags
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "btn_ok" && $0.role == .button && $0.isFocused }))
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "sw_base" && $0.role == .toggle }))
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "sw_disabled" && !$0.isEnabled }))
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "chk_1" && $0.isFocused }))
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "seg_1" && $0.isSelected }))
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "sld_popover" && $0.role == .slider && $0.isFocused && $0.numericRange == 0.0...1.0 }))
        let popHit = scene.hitRegions.first(where: { $0.id == "pop_1" })
        XCTAssertEqual(popHit?.role, .popUpButton)
        XCTAssertEqual(popHit?.isExpanded, true)
        XCTAssertEqual(popHit?.isFocused, true)
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "stp_inc" && !$0.isEnabled }))
        XCTAssertNotNil(scene.hitRegions.first(where: { $0.id == "stp_dec" && !$0.isEnabled }))

        // Popover & menu-overlay lifted glass lenses MUST stay on their own post-sceneTex layer
        let overlayLenses = scene.layerUI[RenderLayer.overlay.rawValue].filter { Int($0.params0.z.rounded()) == 7 }
        XCTAssertEqual(overlayLenses.count, 2, "Popover controls on .overlay must place LiftLayer lenses on .overlay (found \(overlayLenses.count))")
        let menuLenses = scene.layerUI[RenderLayer.menuOverlay.rawValue].filter { Int($0.params0.z.rounded()) == 7 }
        XCTAssertEqual(menuLenses.count, 1, "Menu-overlay switch must place its LiftLayer lens on .menuOverlay")
        let glassChromeLenses = scene.layerUI[RenderLayer.glassChrome.rawValue].filter { Int($0.params0.z.rounded()) == 7 }
        XCTAssertEqual(glassChromeLenses.count, 1, "Base-chrome pressed switch must place its LiftLayer lens on .glassChrome (and disabled switch must not emit one)")

        // Verify SpringStateStore stays strictly within [0, 1] across all 120 Hz frames and settles to 0 Hz idle
        _ = store.resolveSwitchProgress(id: "sw_base", isOn: false, reduceMotion: false)
        _ = store.resolveLift(id: "sw_base", isLifted: false, reduceMotion: false)
        XCTAssertFalse(store.isSettled)
        var settled = false
        for _ in 0..<240 {
            let stillMoving = store.step(dt: 1.0 / 120.0)
            let pVal = store.resolveSwitchProgress(id: "sw_base", isOn: false, reduceMotion: false)
            let lVal = store.resolveLift(id: "sw_base", isLifted: false, reduceMotion: false)
            XCTAssertTrue(pVal >= 0.0 && pVal <= 1.0, "SpringStateStore switch progress must stay strictly within [0, 1] (got \(pVal))")
            XCTAssertTrue(lVal >= 0.0 && lVal <= 1.0, "SpringStateStore lift progress must stay strictly within [0, 1] (got \(lVal))")
            if !stillMoving {
                settled = true
                break
            }
        }
        XCTAssertTrue(settled && store.isSettled, "SpringStateStore must settle cleanly to 0 Hz idle")

        // Verify full GPU render of all stateless controls succeeds cleanly AND lifted `.overlay` switch
        // preserves its popover backing instead of punching a 100% transparent hole down to blue sceneTex!
        let (img, _) = try comp.encodeOffscreen(scene: scene)
        XCTAssertEqual(img.width, 1040)
        XCTAssertEqual(img.height, 680)

        let ovVP = CGSize(width: 160, height: 100)
        ctx.beginFrame(viewportPt: ovVP, scale: 2.0, isLightMode: true, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4(0.0, 0.1, 0.9, 1.0) // vivid blue sceneTex behind popover
        ctx.addRect(CGRect(x: 0, y: 0, width: 160, height: 100), fill: SIMD4(0.0, 0.1, 0.9, 1.0), layer: .baseChrome)
        ctx.addRect(CGRect(x: 20, y: 16, width: 120, height: 68), radiusPt: 12, fill: SIMD4(0.95, 0.15, 0.10, 1.0), layer: .overlay) // red popover surface
        _ = MacOSControls.drawSwitch(into: ctx, id: "sw_ov_px", rectPt: CGRect(x: 50, y: 36, width: 54, height: 24), isOn: false, liftProgress: 1.0, isPressed: true, layer: .overlay)
        let ovScene = ctx.finishScene()
        let (ovImg, _) = try comp.encodeOffscreen(scene: ovScene)
        // Sample center of lifted switch thumb on red popover (encodeOffscreen produces BGRA8 bytes):
        // must retain strong red/white popover backing (NOT punched through to pure blue sceneTex!)
        let ovBytes = ovImg.dataProvider!.data! as Data
        let pxX = Int(70 * 2), pxY = Int(48 * 2)
        let off = (pxY * ovImg.width + pxX) * 4
        let bPx = Float(ovBytes[off]) / 255.0
        let rPx = Float(ovBytes[off + 2]) / 255.0
        XCTAssertGreaterThan(rPx, 0.35, "Lifted .overlay switch must preserve popover/thumb backing instead of punching through to blue sceneTex (R=\(rPx), B=\(bPx))")

        // Verify `.promotedCard` routes its lifted lens to `.glassChrome` when `compositePromotedCardIntoBlurPyramid == true`
        ctx.beginFrame(viewportPt: ovVP, scale: 2.0, isLightMode: true, time: 0)
        ctx.compositePromotedCardIntoBlurPyramid = true
        _ = MacOSControls.drawSwitch(into: ctx, id: "sw_promo", rectPt: CGRect(x: 50, y: 36, width: 54, height: 24), isOn: true, liftProgress: 1.0, isPressed: true, layer: .promotedCard)
        let promoScene = ctx.finishScene()
        let promoGlassLenses = promoScene.layerUI[RenderLayer.glassChrome.rawValue].filter { Int($0.params0.z.rounded()) == 7 }
        XCTAssertEqual(promoGlassLenses.count, 1, ".promotedCard switch with compositePromotedCardIntoBlurPyramid must route LiftLayer lens to .glassChrome")
    }

    // MARK: - 3. XDR EDR (.rgba16Float) safety for CompositorRenderHooks

    func testCompositorFormatPipelineCacheTextureCacheAndXDRPassContext() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        let pipelineCache = CompositorFormatPipelineCache()
        let textureCache = CompositorFormatTextureCache()

        // Minimal valid solid shader library for pipeline-cache verification
        let msl = """
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 testHookVert(uint vid [[vertex_id]]) {
            float2 p[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
            return float4(p[vid], 0, 1);
        }
        fragment float4 testHookFrag() {
            return float4(0.2, 0.4, 0.8, 1.0);
        }
        """
        let lib = try dev.makeLibrary(source: msl, options: nil)
        let vFn = try XCTUnwrap(lib.makeFunction(name: "testHookVert"))
        let fFn = try XCTUnwrap(lib.makeFunction(name: "testHookFrag"))

        var observedFormats: [MTLPixelFormat] = []
        var observedIsEDR: [Bool] = []
        var buildCount = 0
        var scratchFormats: [MTLPixelFormat] = []
        var scratchObjects: [ObjectIdentifier] = []

        comp.renderHooks.postGlass = { pass in
            observedFormats.append(pass.activePixelFormat)
            observedIsEDR.append(pass.isEDR)
            XCTAssertTrue(pass.validateTargetFormat(pass.activePixelFormat, label: "TestHook"))

            if let scratch = textureCache.scratchTexture(matching: pass, label: "TestScratch") {
                scratchFormats.append(scratch.pixelFormat)
                scratchObjects.append(ObjectIdentifier(scratch))
            }
            guard let pso = try? pipelineCache.pipeline(for: pass, build: { fmt in
                buildCount += 1
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = vFn
                d.fragmentFunction = fFn
                d.colorAttachments[0].pixelFormat = fmt
                return try dev.makeRenderPipelineState(descriptor: d)
            }) else { return 0 }

            let rpd = pass.makeLoadRenderPassDescriptor()
            guard let enc = pass.commandBuffer.makeRenderCommandEncoder(descriptor: rpd) else { return 0 }
            enc.setRenderPipelineState(pso)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            return 1
        }

        func makeScene(size: CGSize) -> RenderScene {
            ctx.beginFrame(viewportPt: size, scale: 2.0, isLightMode: false, time: 0)
            ctx.addLiquidGlass(CGRect(x: 16, y: 16, width: 80, height: 32), radiusPt: 16, layer: .glassChrome)
            return ctx.finishScene()
        }

        let s1 = makeScene(size: CGSize(width: 120, height: 80))
        // 1. SDR render (2 frames -> 1 pipeline build, scratch texture reused!)
        comp.enableEDR = false
        _ = try comp.encodeOffscreen(scene: s1)
        _ = try comp.encodeOffscreen(scene: s1)
        // 2. XDR half-float render (2 frames -> 2nd pipeline build for .rgba16Float, scratch reallocated with .rgba16Float!)
        comp.enableEDR = true
        _ = try comp.encodeOffscreenHalfFloat(scene: s1)
        _ = try comp.encodeOffscreenHalfFloat(scene: s1)

        XCTAssertEqual(observedFormats, [.bgra8Unorm, .bgra8Unorm, .rgba16Float, .rgba16Float])
        XCTAssertEqual(observedIsEDR, [false, false, true, true])
        XCTAssertEqual(pipelineCache.count, 2, "Cache must hold one compiled PSO per pixel format")
        XCTAssertEqual(buildCount, 2, "Pipeline builder must run once per unique pixel format")
        XCTAssertEqual(scratchFormats, [.bgra8Unorm, .bgra8Unorm, .rgba16Float, .rgba16Float])
        XCTAssertEqual(scratchObjects[0], scratchObjects[1], "Scratch texture must be reused across identical SDR frames")
        XCTAssertNotEqual(scratchObjects[1], scratchObjects[2], "Scratch texture must reallocate on SDR -> XDR pixel-format transition")
        XCTAssertEqual(scratchObjects[2], scratchObjects[3], "Scratch texture must be reused across identical XDR frames")

        // 3. Resize reallocation check
        let s2 = makeScene(size: CGSize(width: 180, height: 110))
        _ = try comp.encodeOffscreenHalfFloat(scene: s2)
        XCTAssertNotEqual(scratchObjects[3], scratchObjects[4], "Scratch texture must reallocate on viewport resize")

        // 4. Concurrent pipeline cache miss must compile strictly once and respect clear()
        pipelineCache.clear()
        XCTAssertEqual(pipelineCache.count, 0)
        var concurrentBuilds = 0
        let group = DispatchGroup()
        let q = DispatchQueue(label: "zerokit.test.pso.concurrent", attributes: .concurrent)
        for _ in 0..<8 {
            group.enter()
            q.async {
                _ = try? pipelineCache.pipeline(for: .rgba16Float, device: dev) { fmt in
                    concurrentBuilds += 1
                    let d = MTLRenderPipelineDescriptor()
                    d.vertexFunction = vFn
                    d.fragmentFunction = fFn
                    d.colorAttachments[0].pixelFormat = fmt
                    return try dev.makeRenderPipelineState(descriptor: d)
                }
                group.leave()
            }
        }
        group.wait()
        XCTAssertEqual(concurrentBuilds, 1, "Concurrent pipeline misses for the same (device, pixelFormat) must compile strictly once")
        XCTAssertEqual(pipelineCache.count, 1)
    }

    // MARK: - 4. Full-bleed unified-toolbar ZeroKitWindow chrome helper

    @MainActor
    func testZeroKitWindowUnifiedToolbarChromeAndTitlebarInterception() throws {
        let win = ZeroKitWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560), title: "Test")
        XCTAssertFalse(win.hasUnifiedToolbarChrome)
        XCTAssertNil(win.toolbar)

        win.enableUnifiedToolbarChrome(bandHeightPt: 52)
        XCTAssertTrue(win.hasUnifiedToolbarChrome)
        XCTAssertEqual(win.unifiedToolbarBandHeightPt, 52)
        XCTAssertNotNil(win.toolbar)
        XCTAssertEqual(win.toolbar?.showsBaselineSeparator, false)
        XCTAssertEqual(win.titleVisibility, .hidden)
        XCTAssertTrue(win.titlebarAppearsTransparent)
        XCTAssertTrue(win.styleMask.contains(.fullSizeContentView))
        if #available(macOS 11.0, *) {
            XCTAssertEqual(win.toolbarStyle, .unified)
        }

        // Build a synthetic scene with a top-bar Metal button + background drag shield
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: comp.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 800, height: 560), scale: 2.0, isLightMode: true, time: 0)
        ctx.registerHit(HitRegion(id: "toolbar_bg", rectPt: CGRect(x: 0, y: 0, width: 800, height: 52), zOrder: 300, role: .group, label: "Toolbar", isInteractive: false))
        ctx.registerHit(HitRegion(id: "toolbar_tab_0", rectPt: CGRect(x: 320, y: 8, width: 84, height: 36), zOrder: 330, role: .tab, label: "Grid"))
        let scene = ctx.finishScene()

        let stoplights = [
            CGRect(x: 16, y: 18, width: 12, height: 12),
            CGRect(x: 36, y: 18, width: 12, height: 12),
            CGRect(x: 56, y: 18, width: 12, height: 12)
        ]

        // 1. Native traffic light click must pass through to AppKit when no modal is open
        XCTAssertFalse(ZeroKitWindow.shouldInterceptTitlebarMouseDown(
            at: CGPoint(x: 22, y: 24),
            bandHeightPt: 52,
            scene: scene,
            activeModalMinZOrder: nil,
            nativeButtonsVisible: true,
            stoplightFramesPt: stoplights,
            isWindowDragRegion: false
        ))

        // 2. Click / double-click on Metal toolbar tab inside the 52pt band MUST be intercepted
        XCTAssertTrue(ZeroKitWindow.shouldInterceptTitlebarMouseDown(
            at: CGPoint(x: 350, y: 24),
            bandHeightPt: 52,
            scene: scene,
            activeModalMinZOrder: nil,
            nativeButtonsVisible: true,
            stoplightFramesPt: stoplights,
            isWindowDragRegion: false
        ))

        // 3. Empty draggable toolbar whitespace must pass through to AppKit for native drag/double-click zoom
        XCTAssertFalse(ZeroKitWindow.shouldInterceptTitlebarMouseDown(
            at: CGPoint(x: 180, y: 24),
            bandHeightPt: 52,
            scene: scene,
            activeModalMinZOrder: nil,
            nativeButtonsVisible: true,
            stoplightFramesPt: stoplights,
            isWindowDragRegion: true
        ))

        // 4. When a modal/popover is open, ANY click inside the 52pt band (even whitespace!) MUST be intercepted
        XCTAssertTrue(ZeroKitWindow.shouldInterceptTitlebarMouseDown(
            at: CGPoint(x: 180, y: 24),
            bandHeightPt: 52,
            scene: scene,
            activeModalMinZOrder: 9100,
            nativeButtonsVisible: true,
            stoplightFramesPt: stoplights,
            isWindowDragRegion: true
        ))

        // 4b. Non-draggable titlebar shield / disabled toolbar button (`isWindowDragRegion == false`, only `.group` hit) MUST be intercepted
        XCTAssertTrue(ZeroKitWindow.shouldInterceptTitlebarMouseDown(
            at: CGPoint(x: 180, y: 24),
            bandHeightPt: 52,
            scene: scene,
            activeModalMinZOrder: nil,
            nativeButtonsVisible: true,
            stoplightFramesPt: stoplights,
            isWindowDragRegion: false
        ))

        // 5. Points below the 52pt titlebar band do not need interception
        XCTAssertFalse(ZeroKitWindow.shouldInterceptTitlebarMouseDown(
            at: CGPoint(x: 350, y: 80),
            bandHeightPt: 52,
            scene: scene,
            activeModalMinZOrder: 9100,
            nativeButtonsVisible: true,
            stoplightFramesPt: stoplights,
            isWindowDragRegion: false
        ))

        win.disableUnifiedToolbarChrome()
        XCTAssertFalse(win.hasUnifiedToolbarChrome)
        XCTAssertNil(win.toolbar)
    }
}
