import AVFoundation
import CoreGraphics
import Foundation
import Metal
import XCTest
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitMac
import ZeroKitUI
import ZeroKitBlocks
import ZeroKitTestKit
import simd

/// Behavioral & contract verification suite for ZeroKit's shared interaction kernel,
/// headless Base UI control behaviors, copy-and-own Atoms, multiline text, external video bridge,
/// and multi-scene `ZeroKitAgentInspect.inspectScenes`.
final class ZeroKitInteractionContractsTests: XCTestCase {
    // MARK: - Pure-Core Headless Behaviors (CPU-Only, Zero Metal Required)

    func testSliderBehaviorInverseGeometryDragCancelAndKeyboard() {
        var slider = SliderBehavior(id: "exposure", value: 0.5, range: 0...1, step: 0.1, largeStep: 0.25, knobWidthPt: 24)
        let track = CGRect(x: 20, y: 40, width: 224, height: 6)

        // Clicking exact center of the knob at 0%, 50%, and 100% must produce ZERO value jump!
        for target: Float in [0.0, 0.5, 1.0] {
            slider.value = target
            let knob = slider.knobRect(in: track)
            let mapped = slider.normalizedValue(forPointerX: knob.midX, in: track)
            XCTAssertEqual(mapped, target, accuracy: 1e-4, "Endpoint click on knob center jumped value at \(target)")
        }

        // Drag + Escape cancel restores pre-drag value
        slider.value = 0.4
        XCTAssertTrue(slider.handlePointerDown(at: CGPoint(x: track.minX + 180, y: track.midY), trackRect: track))
        XCTAssertGreaterThan(slider.value, 0.7)
        XCTAssertTrue(slider.handleKeyDown(KeyEvent(keyCode: 53), isFocused: true))
        XCTAssertFalse(slider.isDragging)
        XCTAssertEqual(slider.value, 0.4, accuracy: 1e-4)

        // Keyboard arrows, Shift large step, Home, End
        XCTAssertTrue(slider.handleKeyDown(KeyEvent(keyCode: 124), isFocused: true))
        XCTAssertEqual(slider.value, 0.5, accuracy: 1e-4)
        XCTAssertTrue(slider.handleKeyDown(KeyEvent(keyCode: 124, modifiers: [.shift]), isFocused: true))
        XCTAssertEqual(slider.value, 0.75, accuracy: 1e-4)
        XCTAssertTrue(slider.handleKeyDown(KeyEvent(keyCode: 115), isFocused: true))
        XCTAssertEqual(slider.value, 0.0, accuracy: 1e-4)
        XCTAssertTrue(slider.handleKeyDown(KeyEvent(keyCode: 119), isFocused: true))
        XCTAssertEqual(slider.value, 1.0, accuracy: 1e-4)
    }

    func testToggleChoiceGroupDisclosureAndComboboxBehaviorsCPU() {
        // ToggleBehavior (.off / .on / .mixed)
        var toggle = ToggleBehavior(id: "chk", state: .mixed)
        XCTAssertEqual(toggle.state.axValueString, "2")
        XCTAssertTrue(toggle.handleKeyDown(KeyEvent(keyCode: 49, characters: " "), isFocused: true))
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(toggle.toggle())
        XCTAssertEqual(toggle.state, .off)

        // ChoiceGroupBehavior skips disabled items & supports Home/End + typeahead
        var group = ChoiceGroupBehavior(
            groupID: "mode",
            items: [
                .init(id: "alpha", label: "Alpha"),
                .init(id: "beta", label: "Beta", isDisabled: true),
                .init(id: "gamma", label: "Gamma"),
                .init(id: "delta", label: "Delta")
            ],
            selectedID: "alpha"
        )
        let step1 = group.handleKeyDown(KeyEvent(keyCode: 124), focusedHitID: "mode_alpha")
        XCTAssertTrue(step1.handled)
        XCTAssertEqual(step1.newFocusedHitID, "mode_gamma", "Disabled 'beta' must be skipped")
        XCTAssertEqual(group.selectedID, "gamma")
        let typeahead = group.handleKeyDown(KeyEvent(keyCode: 2, characters: "d", charactersIgnoringModifiers: "d"), focusedHitID: "mode_gamma")
        XCTAssertTrue(typeahead.handled)
        XCTAssertEqual(typeahead.newFocusedHitID, "mode_delta")

        // DisclosureBehavior spring settle
        var disc = DisclosureBehavior(id: "advanced", isExpanded: false)
        XCTAssertTrue(disc.handleKeyDown(KeyEvent(keyCode: 124), isFocused: true))
        XCTAssertTrue(disc.isExpanded)
        XCTAssertFalse(disc.step(dt: 1 / 120.0, reduceMotion: true))
        XCTAssertEqual(disc.progress, 1.0, accuracy: 1e-4)

        // ComboboxBehavior fuzzy search + scrolling past maxVisibleRows
        struct Item: Identifiable, Sendable { let id: String; let title: String }
        let items = (0..<15).map { Item(id: "cmd_\($0)", title: $0 == 12 ? "Export Retina PNG" : "Command \($0)") }
        var combo = ComboboxBehavior(items: items, maxVisibleRows: 5) { $0.title }
        XCTAssertEqual(combo.visibleSlice.items.count, 5)
        for _ in 0..<8 { combo.moveHighlight(by: 1) }
        XCTAssertEqual(combo.highlightedIndex, 8)
        XCTAssertGreaterThan(combo.visibleSlice.startIndex, 0, "Highlight beyond maxVisibleRows must advance scroll window")
        combo.editor.insertText("erpn") // fuzzy subsequence for "Export Retina PNG"
        XCTAssertEqual(combo.filteredItems.first?.id, "cmd_12")
    }

    func testOverlayManagerAnchoredPopoverShrinkAndAlignment() {
        let vp = CGSize(width: 400, height: 300)
        let anchor = CGRect(x: 180, y: 140, width: 40, height: 24)
        // Oversized popover (600x400) inside 400x300 viewport must SHRINK cleanly inside safe insets
        let p = OverlayManager.anchoredPopoverRect(
            anchor: anchor,
            size: CGSize(width: 600, height: 400),
            viewport: vp,
            preferredEdge: .bottom,
            alignment: .start,
            edgeInsetPt: 12
        )
        XCTAssertLessThanOrEqual(p.rectPt.maxX, vp.width - 12 + 0.5)
        XCTAssertLessThanOrEqual(p.rectPt.maxY, vp.height - 12 + 0.5)
        XCTAssertGreaterThanOrEqual(p.rectPt.minX, 12 - 0.5)
        XCTAssertGreaterThanOrEqual(p.rectPt.minY, 12 - 0.5)
        XCTAssertLessThan(p.rectPt.height, 400)
    }

    // MARK: - Full Metal + AX + Contract Suite

    @MainActor
    func testMultilineTextFieldControllerAndContract() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let atlas = GlyphAtlas(device: device)
        let tf = ZeroKitTextFieldController(regionID: "notes", allowsNewlines: true)
        let report = ControlContracts.verifyMultilineTextContract(controller: tf, atlas: atlas, widthPt: 160)
        XCTAssertTrue(report.passed, "Multiline text contract failed: \(report.failures)")

        // Verify contentHeightPt grows with wrapped lines and vertical scroll clamps cleanly
        tf.syncExternalText("Wrapped paragraph line one\nWrapped paragraph line two\nWrapped paragraph line three", force: true)
        let h = tf.contentHeightPt(forWidth: 160, atlas: atlas)
        XCTAssertGreaterThan(h, 40)
        tf.handleVerticalScroll(deltaY: -40)
        XCTAssertGreaterThanOrEqual(tf.verticalScrollPt, 0)
    }

    @MainActor
    func testVideoTextureProviderExternalAttachmentAndNonLoopingSlot() {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let provider = VideoTextureProvider(device: device)
        let dummyURL = URL(fileURLWithPath: "/tmp/nonexistent_zerokit_video.mp4")
        let extItem = AVPlayerItem(url: dummyURL)
        let extPlayer = AVPlayer(playerItem: extItem)

        provider.attachExternal(slotKey: "create_preview", mediaID: "clip_1", player: extPlayer, item: extItem)
        XCTAssertEqual(provider.activeMediaID(for: "create_preview"), "clip_1")
        XCTAssertEqual(provider.attachedOutputCount(for: "create_preview"), 1)
        XCTAssertTrue(provider.player(for: "create_preview") === extPlayer)

        // Detaching external slot removes our output without stripping the caller's AVPlayerItem
        provider.stop(slotKey: "create_preview")
        XCTAssertNil(provider.activeMediaID(for: "create_preview"))
        XCTAssertTrue(extPlayer.currentItem === extItem)
    }

    @MainActor
    func testCanonicalAtomsFocusContractsDynamicTypeAndMultiSceneAgentInspect() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }

        let controller = CanonicalAtomsContractController()
        let harness = try TestHarness(controller: controller, viewportPt: CGSize(width: 960, height: 640))

        // 1. Slider contract (VoiceOver increment/decrement + keyboard arrows + pointer drag)
        let sliderReport = try ControlContracts.verifySliderContract(harness: harness, id: "atom_slider") {
            controller.slider.value
        }
        XCTAssertTrue(sliderReport.passed, "Slider contract failed: \(sliderReport.failures)")

        // 2. Roving focus group contract (3 segments collapse to 1 Tab stop; arrows rove inside)
        let fgReport = try ControlContracts.verifyFocusGroupContract(harness: harness, focusGroupID: "atom_tabs")
        XCTAssertTrue(fgReport.passed, "Focus group contract failed: \(fgReport.failures)")

        // 3. Dynamic Type contract across 1.0x and 1.65x text scales
        let dtReport = try ControlContracts.verifyDynamicTypeContract(harness: harness, scales: [1.0, 1.65])
        XCTAssertTrue(dtReport.passed, "Dynamic Type contract failed: \(dtReport.failures)")

        // 4. Multi-scene ZeroKitAgentInspect.inspectScenes (--scene all + --scene atoms --hover atom_btn + numeric AX export)
        let multi = try ZeroKitAgentInspect.inspectScenes(
            [
                ZeroKitAgentInspect.SceneSpec(name: "atoms", makeController: { CanonicalAtomsContractController() }),
                ZeroKitAgentInspect.SceneSpec(name: "gallery", makeController: { ComponentsGalleryContractHost() })
            ],
            arguments: ["--agent-inspect", "--scene", "all"]
        )
        XCTAssertEqual(multi.sceneResults.count, 2)
        XCTAssertTrue(multi.allInvariantsPassed)

        let hoveredAtoms = try ZeroKitAgentInspect.inspectScenes(
            [ZeroKitAgentInspect.SceneSpec(name: "atoms", makeController: { CanonicalAtomsContractController() })],
            arguments: ["--agent-inspect", "--scene", "atoms", "--hover", "atom_btn"]
        )
        XCTAssertTrue(hoveredAtoms.allInvariantsPassed)
        let atomsReport = try XCTUnwrap(hoveredAtoms.sceneResults["atoms"]?.report)
        let hitRegions = try XCTUnwrap(atomsReport["hitRegions"] as? [[String: Any]])
        let sliderDTO = try XCTUnwrap(hitRegions.first(where: { ($0["id"] as? String) == "atom_slider" }))
        XCTAssertNotNil(sliderDTO["numericValue"], "AgentInspect must export structured numericValue for sliders")
        XCTAssertNotNil(sliderDTO["numericRange"], "AgentInspect must export structured numericRange for sliders")

        // 5. CommandPalette uses real TextEditorState + focus restore on Escape
        let palette = CommandPalette(commands: [
            .init(id: "new_doc", title: "New Document", shortcut: "⌘N", symbol: "doc.badge.plus"),
            .init(id: "prefs", title: "Preferences", shortcut: "⌘,", symbol: "gearshape")
        ])
        var restoredFocus: String?
        palette.onRestoreFocus = { restoredFocus = $0 }
        palette.togglePalette(savedFocusID: "trigger_btn")
        XCTAssertTrue(palette.isPaletteOpen)
        XCTAssertTrue(palette.handleKeyDown(KeyEvent(keyCode: 14, characters: "e", charactersIgnoringModifiers: "e")))
        XCTAssertEqual(palette.query, "e")
        XCTAssertTrue(palette.handleKeyDown(KeyEvent(keyCode: 53))) // Escape
        XCTAssertEqual(restoredFocus, "trigger_btn")
    }
}

@MainActor
private final class CanonicalAtomsContractController: ZeroKitPageController {
    var slider = SliderBehavior(id: "atom_slider", value: 0.45, range: 0...1, step: 0.1)
    var toggle = ToggleBehavior(id: "atom_switch", isOn: true)
    var checkbox = ToggleBehavior(id: "atom_check", state: .mixed)
    var tabs = ChoiceGroupBehavior(
        groupID: "atom_tabs",
        items: [
            .init(id: "one", label: "Metal"),
            .init(id: "two", label: "Glass"),
            .init(id: "three", label: "Shaders")
        ],
        selectedID: "one"
    )
    var disclosure = DisclosureBehavior(id: "atom_disc", isExpanded: true)
    var editor = TextEditorState(text: "Line 1\nLine 2 wrapped text")
    var overlays = OverlayManager()
    var lastSliderTrack: CGRect = .zero

    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
        let a = disclosure.step(dt: dt, reduceMotion: true)
        let b = overlays.step(dt: dt, reduceMotion: true)
        return a || b
    }

    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        ctx.backdrop.style = BackdropStyle.solid.rawValue
        ctx.backdrop.baseColor = ctx.palette.canvasBg
        ctx.drawsDefaultFocusRing = true

        ButtonAtom.draw(into: ctx, id: "atom_btn", title: "Primary Action", symbol: "bolt.fill", variant: .primary, rectPt: CGRect(x: 24, y: 24, width: 160, height: 36), isHovered: hoveredID == "atom_btn", isFocused: focusedID == "atom_btn")
        ToggleAtom.drawSwitch(into: ctx, behavior: toggle, label: "120 Hz Metal", rectPt: CGRect(x: 24, y: 76, width: 260, height: 32), isHovered: hoveredID == toggle.id, isFocused: focusedID == toggle.id)
        ToggleAtom.drawCheckbox(into: ctx, behavior: checkbox, label: "Mixed Checkbox", rectPt: CGRect(x: 24, y: 120, width: 220, height: 24), isHovered: hoveredID == checkbox.id, isFocused: focusedID == checkbox.id)
        lastSliderTrack = SliderAtom.draw(into: ctx, behavior: slider, label: "Blur Strength", rectPt: CGRect(x: 24, y: 160, width: 280, height: 42), isHovered: hoveredID == slider.id, isFocused: focusedID == slider.id)
        ChoiceGroupAtom.draw(into: ctx, behavior: tabs, rectPt: CGRect(x: 24, y: 220, width: 280, height: 32), style: .tabs, hoveredID: hoveredID, focusedID: focusedID)
        _ = TextInputAtom.draw(into: ctx, id: "atom_textarea", editor: editor, placeholder: "Multiline notes...", rectPt: CGRect(x: 24, y: 270, width: 280, height: 76), multiline: true, isFocused: focusedID == "atom_textarea")
        _ = DisclosureAtom.draw(into: ctx, behavior: disclosure, title: "Advanced", originPt: CGPoint(x: 340, y: 24), widthPt: 260, expandedBodyHeightPt: 52, isHovered: hoveredID == disclosure.id, isFocused: focusedID == disclosure.id) { bodyR in
            ctx.drawText("Disclosure body content", xPt: Float(bodyR.minX), yPt: Float(bodyR.minY + 8), role: .regular, sizePt: 12, color: ctx.palette.textSecondary)
        }
        _ = DialogPopoverAtom.drawToast(into: ctx, title: "Saved to Metal", viewportPt: viewportPt, progress: 1.0)
    }

    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if id == toggle.id { _ = toggle.toggle() }
        if id == checkbox.id { _ = checkbox.toggle() }
        if id == disclosure.id { _ = disclosure.toggle() }
        if let itemID = tabs.itemID(forHitID: id) { _ = tabs.select(id: itemID) }
    }

    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
        slider.handlePointerDown(at: pointPt, trackRect: lastSliderTrack)
    }
    func handlePointerDrag(pointPt: CGPoint) { _ = slider.handlePointerDrag(to: pointPt, trackRect: lastSliderTrack) }
    func handlePointerUp(pointPt: CGPoint) { _ = slider.handlePointerUp() }
    func handleSliderStep(actionID: String, delta: Int) {
        if actionID == slider.id { _ = slider.stepBy(delta) }
    }
    func handleKeyDown(_ event: KeyEvent) -> Bool {
        slider.handleKeyDown(event, isFocused: true)
    }
}

@MainActor
private final class ComponentsGalleryContractHost: ZeroKitPageController {
    let gallery = ComponentsGalleryBlueprint()
    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { gallery.step(dt: dt, reduceMotion: true) }
    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        ctx.backdrop.style = BackdropStyle.solid.rawValue
        ctx.backdrop.baseColor = ctx.palette.canvasBg
        gallery.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 12, dy: 12), hoveredID: hoveredID, focusedID: focusedID)
    }
    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) { _ = gallery.handleAction(id: id) }
    func handleSliderStep(actionID: String, delta: Int) { _ = gallery.handleSliderStep(id: actionID, delta: delta) }
}
