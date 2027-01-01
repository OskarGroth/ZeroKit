import CoreGraphics
import Foundation
import Metal
import XCTest
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitAutomation
import ZeroKitMac
import ZeroKitUI
import simd

final class SuperspaceSynergyTests: XCTestCase {

    // MARK: - Helpers

    private func makeSolidTexture(
        device: MTLDevice,
        width: Int,
        height: Int,
        bgra: (UInt8, UInt8, UInt8, UInt8)
    ) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            let o = i * 4
            pixels[o] = bgra.0
            pixels[o + 1] = bgra.1
            pixels[o + 2] = bgra.2
            pixels[o + 3] = bgra.3
        }
        pixels.withUnsafeBytes { raw in
            tex.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: width * 4
            )
        }
        return tex
    }

    private func sampleRGBA(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let w = image.width
        let h = image.height
        let cx = max(0, min(w - 1, x))
        let cy = max(0, min(h - 1, y))
        var rgba = [UInt8](repeating: 0, count: 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return (0, 0, 0, 0)
        }
        ctx.draw(image, in: CGRect(x: -cx, y: -(h - 1 - cy), width: w, height: h))
        return (rgba[0], rgba[1], rgba[2], rgba[3])
    }

    private final class DeinitTracker {
        let onDeinit: () -> Void
        init(_ onDeinit: @escaping () -> Void) { self.onDeinit = onDeinit }
        deinit { onDeinit() }
    }

    // MARK: - 1. ctx.addTexture(...)

    @MainActor
    func testAddTextureAlphaModesSquircleClippingAndGlassRefraction() throws {
        let dev = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let compositor = try Compositor(device: dev)
        let ctx = RenderContext(atlas: compositor.atlas)
        let vp = CGSize(width: 240, height: 140)

        // 1) Fully transparent texture (alpha=0) — must NOT bleed card tint over green background
        let clearTex = try makeSolidTexture(device: dev, width: 32, height: 32, bgra: (255, 0, 0, 0))
        // 2) BGRX texture with alpha=0 rendered with `.opaque` — must show bright blue
        let bgrxTex = try makeSolidTexture(device: dev, width: 32, height: 32, bgra: (240, 40, 20, 0))
        // 3) Premultiplied 50% red (B=0, G=0, R=128, A=128) — un-premultiplied cleanly without dark fringe
        let premulRed = try makeSolidTexture(device: dev, width: 32, height: 32, bgra: (0, 0, 128, 128))
        // 4) Opaque yellow rounded quad with squircle radius=18pt
        let yellowTex = try makeSolidTexture(device: dev, width: 64, height: 32, bgra: (20, 230, 240, 255))

        ctx.beginFrame(viewportPt: vp, scale: 1.0, isLightMode: false, time: 0)
        ctx.skipDefaultBackdrop = true
        ctx.clearColor = SIMD4<Float>(0.10, 0.70, 0.20, 1.0) // bright green canvas background

        ctx.addTexture(clearTex, in: CGRect(x: 10, y: 10, width: 40, height: 40), radiusPt: 8, alphaMode: .premultiplied)
        ctx.addTexture(bgrxTex, in: CGRect(x: 60, y: 10, width: 40, height: 40), radiusPt: 0, contentMode: .stretch, alphaMode: .opaque)
        ctx.addTexture(premulRed, in: CGRect(x: 110, y: 10, width: 40, height: 40), radiusPt: 0, contentMode: .stretch, alphaMode: .premultiplied)
        ctx.addTexture(yellowTex, in: CGRect(x: 160, y: 10, width: 60, height: 60), radiusPt: 18, contentMode: .fill, alphaMode: .opaque)
        // Floating Liquid Glass on `.glassChrome` over textures triggers blur pyramid automatically
        ctx.addLiquidGlass(CGRect(x: 10, y: 80, width: 120, height: 40), radiusPt: 16, layer: .glassChrome)

        let scene = ctx.finishScene()
        XCTAssertTrue(scene.needsBlurPyramid)
        XCTAssertEqual(scene.layerCards[RenderLayer.cards.rawValue].count, 4)

        let (img, _) = try compositor.encodeOffscreen(scene: scene)

        // Transparent quad leaves green canvas untouched
        let pClear = sampleRGBA(img, x: 30, y: 30)
        XCTAssertGreaterThan(Int(pClear.g), 140, "Transparent addTexture must not bleed opaque card tint")
        XCTAssertLessThan(Int(pClear.b), 90)

        // BGRX `.opaque` quad renders blue even though source texture alpha byte was 0
        let pOpaque = sampleRGBA(img, x: 80, y: 30)
        XCTAssertGreaterThan(Int(pOpaque.b), 200, "BGRX .opaque mode must ignore zero alpha")
        XCTAssertLessThan(Int(pOpaque.g), 80)

        // Premultiplied 50% red over green blends cleanly (red ~128..160, not darkened by double premul!)
        let pPremul = sampleRGBA(img, x: 130, y: 30)
        XCTAssertGreaterThan(Int(pPremul.r), 110, "Premultiplied alpha must un-premultiply cleanly before straight-alpha blend")

        // Rounded yellow quad: center is yellow, outer corner (161, 11) is clipped to green background
        let pCenter = sampleRGBA(img, x: 190, y: 40)
        let pCorner = sampleRGBA(img, x: 161, y: 11)
        XCTAssertGreaterThan(Int(pCenter.r), 200)
        XCTAssertGreaterThan(Int(pCenter.g), 200)
        XCTAssertLessThan(Int(pCorner.r), 80, "Squircle radiusPt must clip outer corner cleanly")
        XCTAssertGreaterThan(Int(pCorner.g), 140)
    }

    @MainActor
    func testAddTextureFitStretchFlipYAndRetainedRefsLifecycle() throws {
        let dev = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let compositor = try Compositor(device: dev)
        let ctx = RenderContext(atlas: compositor.atlas)
        let tex = try makeSolidTexture(device: dev, width: 200, height: 100, bgra: (255, 255, 255, 255))

        // Verify `.fit` centers a 2:1 texture inside a 100x100 box as 100x50 at y=25, and `flipY` flips UV y/w.
        ctx.beginFrame(viewportPt: CGSize(width: 200, height: 200), scale: 2.0, isLightMode: false, time: 0)
        ctx.addTexture(
            tex,
            in: CGRect(x: 0, y: 0, width: 100, height: 100),
            contentMode: .fit,
            flipY: true,
            nearestSampling: true
        )
        let fitScene = ctx.finishScene()
        let fitCmd = try XCTUnwrap(fitScene.layerCards[RenderLayer.cards.rawValue].first)
        XCTAssertEqual(fitCmd.instance.rect.x, 0, accuracy: 0.5)
        XCTAssertEqual(fitCmd.instance.rect.y, 50, accuracy: 0.5)   // 25pt * 2x
        XCTAssertEqual(fitCmd.instance.rect.z, 200, accuracy: 0.5)  // 100pt * 2x
        XCTAssertEqual(fitCmd.instance.rect.w, 100, accuracy: 0.5)  // 50pt * 2x
        XCTAssertEqual(fitCmd.instance.uvRect.y, 1.0, accuracy: 1e-4)
        XCTAssertEqual(fitCmd.instance.uvRect.w, 0.0, accuracy: 1e-4)
        XCTAssertEqual(fitCmd.instance.params3.z, 1.0, accuracy: 1e-4, "nearestSampling must set params3.z")

        // Verify `.fill` composes aspectFillUV even when an explicit `uvRect` is supplied (2:1 tex in 100x100 -> x in [0.25, 0.75])
        ctx.beginFrame(viewportPt: CGSize(width: 200, height: 200), scale: 1.0, isLightMode: false, time: 0)
        ctx.addTexture(tex, in: CGRect(x: 0, y: 0, width: 100, height: 100), contentMode: .fill, uvRect: SIMD4<Float>(0, 0, 1, 1))
        let fillScene = ctx.finishScene()
        let fillCmd = try XCTUnwrap(fillScene.layerCards[RenderLayer.cards.rawValue].first)
        XCTAssertEqual(fillCmd.instance.uvRect.x, 0.25, accuracy: 1e-4)
        XCTAssertEqual(fillCmd.instance.uvRect.z, 0.75, accuracy: 1e-4)

        // Verify finishScene() stays idempotent while releaseFrameResources() drops retainedRefs immediately.
        let releasedAfterGPU = expectation(description: "retainedRef released after GPU completion")
        var didReleaseGPU = false
        autoreleasepool {
            let token = DeinitTracker {
                didReleaseGPU = true
                releasedAfterGPU.fulfill()
            }
            ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
            ctx.addTexture(tex, in: CGRect(x: 0, y: 0, width: 64, height: 64), retainedRefs: [token])
            let s1 = ctx.finishScene()
            let s2 = ctx.finishScene()
            XCTAssertEqual(s1.totalCards, s2.totalCards, "finishScene() must remain idempotent")
            ctx.releaseFrameResources()
            XCTAssertFalse(didReleaseGPU, "retainedRef must remain alive while RenderScene holds it")
            _ = try? compositor.encodeOffscreen(scene: s1)
        }
        wait(for: [releasedAfterGPU], timeout: 2.0)

        // Verify uncommitted / aborted frames drop retainedRefs IMMEDIATELY after releaseFrameResources().
        var didReleaseAborted = false
        autoreleasepool {
            let token = DeinitTracker { didReleaseAborted = true }
            ctx.beginFrame(viewportPt: CGSize(width: 64, height: 64), scale: 1.0, isLightMode: false, time: 0)
            ctx.addTexture(tex, in: CGRect(x: 0, y: 0, width: 64, height: 64), retainedRefs: [token])
            _ = ctx.finishScene()
            ctx.releaseFrameResources()
        }
        XCTAssertTrue(didReleaseAborted, "Aborted / uncommitted frame must release retainedRefs immediately after releaseFrameResources()")
    }

    // MARK: - 2. Theme-Driven MacOSControlMetrics & Theme.monochrome

    @MainActor
    func testThemedMacOSControlMetricsAndMonochromeContrast() throws {
        let dev = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let compositor = try Compositor(device: dev)
        let ctx = RenderContext(atlas: compositor.atlas)

        // 1. Default Theme.apple uses translucent semantic control fills that lift cleanly over BOTH
        //    #1E1E1E window backgrounds (~49/255) AND elevated dark cards (`surfaceElevated`),
        //    while keeping pure white foreground glyphs/labels on Apple System Blue.
        ctx.theme = .apple
        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 200), scale: 2.0, isLightMode: false, time: 0)
        let appleDark = MacOSControlMetrics.resolved(for: ctx)
        XCTAssertNil(appleDark.palette)
        let darkOverWindow = 30.0 / 255.0 * (1.0 - appleDark.controlFill.w) + appleDark.controlFill.x * appleDark.controlFill.w
        XCTAssertEqual(darkOverWindow, 49.0 / 255.0, accuracy: 0.015, "Dark controlFill over #1E1E1E must composite to ~49/255")
        let darkCardLum = ctx.palette.surfaceElevated.x
        let darkOverCard = darkCardLum * (1.0 - appleDark.controlFill.w) + appleDark.controlFill.x * appleDark.controlFill.w
        XCTAssertGreaterThan(darkOverCard - darkCardLum, 0.055, "Dark controlFill must stay visibly distinct over elevated cards (not 1/255 invisible)")
        let darkSwitchOverCard = darkCardLum * (1.0 - appleDark.switchTrackOff.w) + appleDark.switchTrackOff.x * appleDark.switchTrackOff.w
        XCTAssertGreaterThan(darkSwitchOverCard - darkCardLum, 0.09, "Dark OFF switch track must stand out crisply over elevated cards")
        XCTAssertGreaterThan(Theme.relativeLuminance(appleDark.accentForeground), 0.9, "Apple Dark System Blue must use white foreground ink")

        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 200), scale: 2.0, isLightMode: true, time: 0)
        let appleLight = MacOSControlMetrics.resolved(for: ctx)
        XCTAssertGreaterThan(Theme.relativeLuminance(appleLight.accentForeground), 0.9, "Apple Light System Blue must use white foreground ink")
        XCTAssertGreaterThan(Theme.relativeLuminance(appleLight.foregroundColor(on: appleLight.checkboxOnFill)), 0.9, "Apple Light checked checkbox must use white checkmark")

        // 2. Theme.monochrome derives ceramic Obsidian Dark / Opal Light surfaces & preserves neutral accents
        //    EVEN when macOS supplies a live blue systemAccentColor!
        let liveBlueAccent = SIMD4<Float>(0.10, 0.45, 1.0, 1.0)
        ctx.theme = .monochrome
        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 200), scale: 2.0, isLightMode: false, time: 0, systemAccentColor: liveBlueAccent)
        let monoDark = MacOSControlMetrics.resolved(for: ctx)
        XCTAssertNotNil(monoDark.palette)
        XCTAssertGreaterThan(Theme.relativeLuminance(monoDark.accentBlue), 0.75, "Dark Monochrome accent must stay bright ceramic even with live blue systemAccentColor")
        XCTAssertLessThan(abs(monoDark.accentBlue.x - monoDark.accentBlue.z), 0.05, "Monochrome accent must remain neutral, not overridden by blue system accent")
        XCTAssertLessThan(Theme.relativeLuminance(monoDark.accentForeground), 0.1, "Bright accent must flip accentForeground to dark ink")
        XCTAssertGreaterThanOrEqual(Theme.contrastRatio(monoDark.accentForeground, monoDark.accentBlue), 7.0)
        // Bright ON switch track flips thumb to dark ceramic for contrast
        XCTAssertLessThan(Theme.relativeLuminance(monoDark.thumbFillOn), 0.15)

        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 200), scale: 2.0, isLightMode: true, time: 0, systemAccentColor: liveBlueAccent)
        let monoLight = MacOSControlMetrics.resolved(for: ctx)
        XCTAssertLessThan(Theme.relativeLuminance(monoLight.accentBlue), 0.05, "Light Monochrome accent must stay deep obsidian ink even with live blue systemAccentColor")
        XCTAssertGreaterThan(Theme.relativeLuminance(monoLight.accentForeground), 0.9, "Dark accent must flip accentForeground to white")
        XCTAssertGreaterThanOrEqual(Theme.contrastRatio(monoLight.accentForeground, monoLight.accentBlue), 7.0)

        // 3. Partial per-call ControlSurfaceTokens merge with Theme controlSurfaces without discarding unrelated tokens
        let themeAccent = SIMD4<Float>(0.85, 0.85, 0.88, 1.0)
        let themeLabel = SIMD4<Float>(0.92, 0.92, 0.94, 1.0)
        let customControlFill = SIMD4<Float>(0.21, 0.22, 0.24, 1.0)
        let customTrackOff = SIMD4<Float>(0.15, 0.16, 0.18, 1.0)
        ctx.theme = Theme(
            id: "custom_partial",
            displayName: "Custom Partial",
            darkControlSurfaces: ControlSurfaceTokens(labelPrimary: themeLabel, accent: themeAccent)
        )
        ctx.beginFrame(viewportPt: CGSize(width: 300, height: 200), scale: 2.0, isLightMode: false, time: 0)
        let merged = MacOSControlMetrics.resolved(for: ctx, surfaces: ControlSurfaceTokens(controlFill: customControlFill, trackOff: customTrackOff))
        XCTAssertEqual(merged.controlFill, customControlFill)
        XCTAssertEqual(merged.trackOff, customTrackOff)
        XCTAssertEqual(merged.accentBlue, themeAccent, "Partial per-call surfaces must preserve Theme accent")
        XCTAssertEqual(merged.labelPrimary, themeLabel, "Partial per-call surfaces must preserve Theme labelPrimary")
        // Custom bright accentPressed still yields readable dark foreground via foregroundColor(on:)
        let brightPressed = SIMD4<Float>(0.95, 0.95, 0.96, 1.0)
        XCTAssertGreaterThanOrEqual(Theme.contrastRatio(merged.foregroundColor(on: brightPressed), brightPressed), 7.0)

        // 4. Every built-in Theme preset guarantees readable UI control contrast (>= 3.0:1 Apple HIG
        //    on vibrant saturated accents, >= 4.5:1 strict WCAG AA under Increase Contrast).
        for preset in Theme.allPresets {
            ctx.theme = preset
            for light in [false, true] {
                ctx.beginFrame(viewportPt: CGSize(width: 240, height: 120), scale: 2.0, isLightMode: light, time: 0)
                let m = MacOSControlMetrics.resolved(for: ctx)
                XCTAssertGreaterThanOrEqual(
                    Theme.contrastRatio(m.foregroundColor(on: m.accentBlue), m.accentBlue),
                    3.0,
                    "Preset \(preset.id) (light=\(light)) must maintain >= 3.0:1 resting accent contrast"
                )
                XCTAssertGreaterThanOrEqual(
                    Theme.contrastRatio(m.foregroundColor(on: m.accentBluePressed), m.accentBluePressed),
                    3.0,
                    "Preset \(preset.id) (light=\(light)) must maintain >= 3.0:1 pressed accent contrast"
                )
                ctx.beginFrame(viewportPt: CGSize(width: 240, height: 120), scale: 2.0, isLightMode: light, time: 0, increaseContrast: true)
                let mHC = MacOSControlMetrics.resolved(for: ctx)
                XCTAssertGreaterThanOrEqual(
                    Theme.contrastRatio(mHC.foregroundColor(on: mHC.accentBlue), mHC.accentBlue),
                    4.5,
                    "Preset \(preset.id) (light=\(light), increaseContrast) must maintain >= 4.5:1 WCAG AA contrast"
                )
            }
        }

        // 5. Stateless MacOSControls.draw* emits cleanly under Theme.monochrome
        ctx.theme = .monochrome
        ctx.beginFrame(viewportPt: CGSize(width: 360, height: 220), scale: 2.0, isLightMode: false, time: 0)
        MacOSControls.drawPushButton(into: ctx, id: "b1", rectPt: CGRect(x: 16, y: 16, width: 100, height: 24), title: "Apply", style: .borderedProminent)
        MacOSControls.drawSwitch(into: ctx, id: "sw1", origin: CGPoint(x: 16, y: 52), label: "Ceramic", isOn: true)
        MacOSControls.drawSlider(into: ctx, id: "sl1", rectPt: CGRect(x: 16, y: 88, width: 160, height: 16), value: 0.65)
        MacOSControls.drawSegmentedControl(into: ctx, idPrefix: "seg", rectPt: CGRect(x: 16, y: 118, width: 180, height: 24), segments: ["Obsidian", "Opal"], selectedIndex: 0)
        MacOSControls.drawPopUpButton(into: ctx, id: "pop1", rectPt: CGRect(x: 16, y: 154, width: 140, height: 24), selectedTitle: "Monochrome")
        let scene = ctx.finishScene()
        XCTAssertGreaterThanOrEqual(scene.hitRegions.count, 6)
    }

    // MARK: - 3. Cross-Platform Multi-Field TextFieldGroup + Inspector Redaction

    @MainActor
    private final class MultiFieldTestController: ZeroKitPageController {
        let group = TextFieldGroup([
            (TextFieldDescriptor(id: "host", label: "Host", placeholder: "localhost"), "studio.local"),
            (TextFieldDescriptor(id: "pairing_url", label: "Pairing URL", placeholder: "https://...", redactInInspector: true), "https://pair.local/?token=SECRET99"),
            (TextFieldDescriptor(id: "disabled_field", label: "Disabled", isEnabled: false), "nope"),
            (TextFieldDescriptor(id: "password", label: "Password", isSecure: true), "hunter2")
        ])
        var submitted: [(String, String)] = []

        init() {
            group.onSubmit = { [weak self] id, text in
                self?.submitted.append((id, text))
            }
        }

        func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }

        func buildScene(
            ctx: RenderContext,
            viewportPt: CGSize,
            scale: Float,
            isLightMode: Bool,
            hoveredID: String?,
            focusedID: String?,
            pointerPt: CGPoint?
        ) {
            ctx.backdrop.style = .solid
            var y: CGFloat = 20
            for f in group.fields {
                TextInputAtom.draw(
                    into: ctx,
                    group: group,
                    id: f.id,
                    rectPt: CGRect(x: 20, y: y, width: 280, height: 32),
                    isHovered: hoveredID == f.id
                )
                y += 44
            }
        }

        func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
            _ = group.handleAction(id: id)
        }

        // Single-line ZeroKitTextInputHosting auto-wiring: activeTextInputContext, read/mutate,
        // textEditorContext(forRegionID:), and handleAccessibilityFocusChanged all wire automatically!
        var textFieldGroup: TextFieldGroup? { group }
        func handleTextInputSubmit() { group.submitFocused() }
    }

    @MainActor
    func testTextFieldGroupFocusTabSecureAndInspectorRedaction() throws {
        let controller = MultiFieldTestController()
        let group = controller.group

        // 1. Focus & Tab cycling skips disabled fields
        XCTAssertTrue(group.focus("host"))
        XCTAssertEqual(group.focusedFieldID, "host")
        XCTAssertTrue(group.handleTab(shift: false))
        XCTAssertEqual(group.focusedFieldID, "pairing_url")
        XCTAssertTrue(group.handleTab(shift: false))
        XCTAssertEqual(group.focusedFieldID, "password", "Disabled field must be skipped on Tab")
        XCTAssertTrue(group.handleTab(shift: true))
        XCTAssertEqual(group.focusedFieldID, "pairing_url")

        // 2. Secure field masks displayText & strips CRLF grapheme clusters while preserving undo (no undo loop!); redactInInspector stays visible in live UI
        XCTAssertEqual(group.displayText(for: "password"), "•••••••")
        XCTAssertEqual(group.displayText(for: "pairing_url"), "https://pair.local/?token=SECRET99")
        group.mutateEditor(id: "password") {
            let end = $0.utf16Length
            $0.setSelection(utf16Range: end..<end, anchor: end)
            $0.insertText("\r\nextra")
        }
        XCTAssertFalse(group.text(for: "password").unicodeScalars.contains { $0 == "\n" || $0 == "\r" }, "CRLF single grapheme cluster must be normalized out of single-line fields")
        XCTAssertEqual(group.text(for: "password"), "hunter2 extra")
        group.mutateEditor(id: "password") { _ = $0.undo() }
        XCTAssertEqual(group.text(for: "password"), "hunter2", "Undo after CRLF normalization must revert cleanly to pre-edit value without infinite loop")
        group.mutateEditor(id: "password") { _ = $0.redo() }
        XCTAssertEqual(group.text(for: "password"), "hunter2 extra", "Redo after CRLF normalization must remain intact")
        group.setText("hunter2", for: "password")

        // 2b. ActiveTextInputContext carries fail-closed isSecure & redactInInspector even if a field is omitted from a frame
        XCTAssertTrue(group.focus("password"))
        let dev = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let compositor = try Compositor(device: dev)
        let ctx = RenderContext(atlas: compositor.atlas)
        ctx.beginFrame(viewportPt: CGSize(width: 340, height: 240), scale: 2.0, isLightMode: false, time: 0)
        controller.buildScene(ctx: ctx, viewportPt: CGSize(width: 340, height: 240), scale: 2.0, isLightMode: false, hoveredID: nil, focusedID: group.focusedFieldID, pointerPt: nil)
        let scene = ctx.finishScene()
        XCTAssertEqual(controller.activeTextInputContext?.isSecure, true)
        XCTAssertTrue(group.focus("pairing_url"))
        XCTAssertEqual(controller.activeTextInputContext?.redactInInspector, true)

        // 3. Submit callback fires for focused field
        group.submitFocused()
        XCTAssertEqual(controller.submitted.last?.0, "pairing_url")

        // 4. RenderScene.dumpSceneJSON() redacts BOTH isSecure and redactInInspector, never plain host
        let treeJSON = scene.dumpSceneJSON()
        XCTAssertTrue(treeJSON.contains("studio.local"), "Plain field value should remain visible")
        XCTAssertFalse(treeJSON.contains("SECRET99"), "redactInInspector field must never leak into dumpSceneJSON")
        XCTAssertFalse(treeJSON.contains("hunter2"), "isSecure field must never leak into dumpSceneJSON")

        // Per-field VoiceOver context lookup works for unfocused fields too
        XCTAssertNotNil(controller.textEditorContext(forRegionID: "host"))
        XCTAssertNotNil(controller.textEditorContext(forRegionID: "password"))

        // 5. End-to-end ZeroKitAgentInspect redacts both pairing_url (redactInInspector) and password (isSecure)
        //    AND redacts the exported screenshot pixels over pairing_url
        let tmpShot = FileManager.default.temporaryDirectory.appendingPathComponent("zk_redacted_\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmpShot) }
        let actionsJSON = #"[{"op":"click","id":"pairing_url"},{"op":"type","text":"&k=TOPSECRET"}]"#
        let report = try ZeroKitAgentInspect.inspect(
            arguments: ["--agent-inspect", "--screenshot", tmpShot.path, "--actions", actionsJSON],
            defaultSize: CGSize(width: 340, height: 240),
            device: dev,
            makeController: { controller }
        )
        let jsonStr = String(data: report.jsonData, encoding: .utf8) ?? ""
        XCTAssertFalse(jsonStr.contains("SECRET99"), "Initial pairing_url value must be redacted in ZeroKitAgentInspect")
        XCTAssertFalse(jsonStr.contains("TOPSECRET"), "Typed text into redactInInspector field must be redacted in ZeroKitAgentInspect")
        XCTAssertFalse(jsonStr.contains("hunter2"), "Secure password must be redacted in ZeroKitAgentInspect")
        XCTAssertTrue(jsonStr.contains("studio.local"), "Non-sensitive host field should remain visible in ZeroKitAgentInspect")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpShot.path), "Redacted screenshot must be written")
        // Verify redactScreenshotIfNeeded paints an opaque uniform redaction bar over pairing_url rect
        let redactedImg = try ZeroKitAgentInspect.redactScreenshotIfNeeded(report.finalSnapshot.image, scene: report.finalSnapshot.scene)
        let pRedacted = sampleRGBA(redactedImg, x: 100, y: 160) // y=64..96pt * 2x -> 128..192px
        XCTAssertLessThan(Int(pRedacted.r), 35)
        XCTAssertLessThan(Int(pRedacted.g), 35)
        XCTAssertLessThan(Int(pRedacted.b), 40)
    }

    @MainActor
    func testButtonAtomOpticalCenteringMetrics() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available")
        }
        let compositor = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        let ctx = RenderContext(atlas: compositor.atlas)
        let vp = CGSize(width: 220, height: 80)
        let btnRect = CGRect(x: 30, y: 20, width: 160, height: 34)

        // Verify exact cap-height optical centering math across roles and font sizes
        for sizePt: CGFloat in [11, 12.5, 13, 15] {
            let ctFont = NSFont.systemFont(ofSize: sizePt, weight: .semibold) as CTFont
            let ascent = Float(CTFontGetAscent(ctFont))
            let capH = Float(CTFontGetCapHeight(ctFont))
            let yOrigin = ctx.centeredTextOriginY(centerYPt: btnRect.midY, role: .semibold, sizePt: sizePt, applyTextScale: false)
            let baselineY = yOrigin + ascent
            let capMidY = baselineY - capH * 0.5
            XCTAssertEqual(capMidY, Float(btnRect.midY), accuracy: 0.01, "Cap-height midpoint must match btnRect.midY for \(sizePt)pt")
        }

        // Render an all-caps + SF Symbol primary ButtonAtom and verify white foreground pixels are optically centered inside btnRect
        ctx.beginFrame(viewportPt: vp, scale: 2.0, isLightMode: true, time: 0)
        ctx.addRect(CGRect(origin: .zero, size: vp), radiusPt: 0, fill: SIMD4(1, 1, 1, 1), layer: .baseChrome)
        ButtonAtom.draw(
            into: ctx,
            id: "opt_center_btn",
            title: "DEPLOY",
            symbol: "bolt.fill",
            variant: .primary,
            rectPt: btnRect,
            isHovered: false,
            isFocused: false
        )
        let (img, _) = try compositor.encodeOffscreen(scene: ctx.finishScene())

        // Scan inner button region (2x pixels) for white foreground pixels (R > 200 && G > 200 && B > 200)
        guard let dp = img.dataProvider, let data = dp.data, let ptr = CFDataGetBytePtr(data) else {
            XCTFail("Missing pixel data")
            return
        }
        let bpr = img.bytesPerRow
        let x0 = Int((btnRect.minX + 6) * 2), x1 = Int((btnRect.maxX - 6) * 2)
        let y0 = Int((btnRect.minY + 4) * 2), y1 = Int((btnRect.maxY - 4) * 2)
        var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
        for y in y0..<y1 {
            for x in x0..<x1 {
                let off = y * bpr + x * 4
                let r = ptr[off], g = ptr[off + 1], b = ptr[off + 2]
                if r > 200 && g > 200 && b > 200 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        XCTAssertLessThan(minX, maxX, "ButtonAtom foreground glyphs must render inside primary button")
        let fgMidXPt = CGFloat(minX + maxX) * 0.25
        let fgMidYPt = CGFloat(minY + maxY) * 0.25
        XCTAssertEqual(fgMidXPt, btnRect.midX, accuracy: 1.25, "ButtonAtom icon+label must be horizontally centered inside btnRect")
        XCTAssertEqual(fgMidYPt, btnRect.midY, accuracy: 0.75, "ButtonAtom icon+label must be vertically centered inside btnRect")

        // Text-aware optical centering keeps Latin baseline aligned even when CJK/Emoji fallback glyphs expand line ascent
        let ct13 = NSFont.systemFont(ofSize: 13, weight: .medium) as CTFont
        let cap13 = Float(CTFontGetCapHeight(ct13))
        for sample in ["Deploy", "ABC漢", "ABC😃"] {
            let shaped = compositor.atlas.shapeLine(text: sample, role: .medium, sizePt: 13, scale: 2.0)
            let yOrigin = ctx.centeredTextOriginY(text: sample, centerYPt: btnRect.midY, role: .medium, sizePt: 13, applyTextScale: false)
            let baselineY = yOrigin + shaped.ascentPt
            let capMidY = baselineY - cap13 * 0.5
            XCTAssertEqual(capMidY, Float(btnRect.midY), accuracy: 0.05, "Fallback-font sample '\(sample)' cap-height midpoint must match btnRect.midY")
        }
    }
}
