import AVFoundation
import CoreGraphics
import Foundation
import Metal
import XCTest
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitMac
import ZeroKitUI
import ZeroKitBlocks
import ZeroKitShowcaseKit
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

        // Release commits against the pre-drag value; Escape / interruption rolls back; idle is ignored
        XCTAssertEqual(SliderBehavior(id: "d", value: 0).knobWidthPt, 20, "Default thumb must match the native macOS 27 slider")
        XCTAssertEqual(slider.handlePointerUp(), .ignored)
        XCTAssertTrue(slider.handlePointerDown(at: CGPoint(x: slider.knobRect(in: track).midX, y: track.midY), trackRect: track))
        XCTAssertEqual(slider.handlePointerUp(), .committed(valueChanged: false), "Pressing the thumb in place must not count as a change")
        XCTAssertTrue(slider.handlePointerDown(at: CGPoint(x: track.minX + 180, y: track.midY), trackRect: track))
        XCTAssertTrue(slider.handlePointerDown(at: CGPoint(x: track.minX + 40, y: track.midY), trackRect: track), "Repeated down keeps the original rollback value")
        let cancelled = slider.handlePointerUp(cancelled: true)
        XCTAssertTrue(cancelled.isCancelled && cancelled.valueChanged && !cancelled.isCommitted)
        XCTAssertEqual(slider.value, 0.5, accuracy: 1e-6)
        XCTAssertTrue(slider.handlePointerDown(at: CGPoint(x: track.minX + 40, y: track.midY), trackRect: track))
        XCTAssertTrue(slider.handlePointerDrag(to: CGPoint(x: track.minX + 180, y: track.midY), trackRect: track))
        let committed = slider.handlePointerUp()
        XCTAssertTrue(committed.isCommitted && committed.valueChanged && committed.handled)

        // Drag + Escape cancel restores pre-drag value
        slider.value = 0.4
        XCTAssertTrue(slider.handlePointerDown(at: CGPoint(x: track.minX + 180, y: track.midY), trackRect: track))
        XCTAssertGreaterThan(slider.value, 0.7)
        XCTAssertTrue(slider.handleKeyDown(KeyEvent(keyCode: 53), isFocused: false), "Escape cancels a mouse drag that never took key focus")
        XCTAssertFalse(slider.isDragging)
        XCTAssertEqual(slider.handlePointerUp(), .ignored, "Release after Escape must not commit")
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

        // Raising `step` past `largeStep` must not turn Shift+arrow into a sub-step move that snaps back
        slider.largeStep = 0.1
        slider.step = 0.25
        slider.value = 0.5
        XCTAssertTrue(slider.handleKeyDown(KeyEvent(keyCode: 124, modifiers: [.shift]), isFocused: true))
        XCTAssertEqual(slider.value, 0.75, accuracy: 1e-6)
    }

    func testToggleChoiceGroupDisclosureAndComboboxBehaviorsCPU() throws {
        // ToggleBehavior (.off / .on / .mixed)
        var toggle = ToggleBehavior(id: "chk", state: .mixed)
        XCTAssertEqual(toggle.state.axValueString, "2")
        XCTAssertTrue(toggle.handleKeyDown(KeyEvent(keyCode: 49, characters: " "), isFocused: true))
        XCTAssertEqual(toggle.state, .on)
        XCTAssertTrue(toggle.toggle())
        XCTAssertEqual(toggle.state, .off)

        // Pointer lifecycle: tap, cross-axis jitter, drag either side of halfway, cancel, disabled mid-press
        let sw = CGRect(x: 100, y: 20, width: 54, height: 24)
        let mid = CGPoint(x: sw.midX, y: sw.midY)
        let travel = MacOSControls.switchThumbTravelPt
        XCTAssertEqual(travel, 18)
        func drag(_ t: inout ToggleBehavior, dx: CGFloat, dy: CGFloat = 0) {
            XCTAssertTrue(t.handlePointerDown(at: mid, hitRect: sw))
            t.handlePointerDrag(to: CGPoint(x: mid.x + dx, y: mid.y + dy), travelPt: travel)
        }
        XCTAssertEqual(toggle.handlePointerUp(), .ignored)
        XCTAssertFalse(toggle.handlePointerDown(at: mid, hitRect: sw, clipRect: CGRect(x: 0, y: 0, width: 50, height: 50)), "Clipped switches must not claim")
        drag(&toggle, dx: 2, dy: 9)
        XCTAssertTrue(toggle.isPressed && !toggle.isDragging && toggle.dragProgress == nil)
        XCTAssertEqual(toggle.handlePointerUp(), .committed(valueChanged: true), "Vertical jitter is still a tap")
        XCTAssertTrue(toggle.isOn)
        drag(&toggle, dx: -4.5)
        XCTAssertEqual(try XCTUnwrap(toggle.dragProgress), 0.75, accuracy: 1e-5)
        XCTAssertEqual(toggle.handlePointerUp(), .committed(valueChanged: false))
        XCTAssertTrue(toggle.isOn && !toggle.isPressed)
        drag(&toggle, dx: -13.5)
        XCTAssertTrue(toggle.isOn, "State must not change before release")
        XCTAssertEqual(toggle.handlePointerUp(), .committed(valueChanged: true))
        XCTAssertFalse(toggle.isOn)
        drag(&toggle, dx: 18)
        XCTAssertEqual(toggle.handlePointerUp(cancelled: true), .cancelled(valueChanged: false))
        XCTAssertTrue(!toggle.isOn && toggle.dragProgress == nil && !toggle.isPressed)
        drag(&toggle, dx: 18)
        toggle.isDisabled = true
        XCTAssertTrue(toggle.handlePointerUp().isCancelled)
        XCTAssertFalse(toggle.isOn)

        // Presentation store pins to the drag at 0 Hz, then settles from the release position
        let store = ControlStateStore()
        XCTAssertEqual(store.resolveSwitchProgress(id: "sw", isOn: false), 0)
        XCTAssertEqual(store.resolveSwitchProgress(id: "sw", isOn: false, dragProgress: 0.7), 0.7, accuracy: 1e-6)
        XCTAssertFalse(store.step(dt: 1 / 120), "A held thumb must not keep the display link awake")
        XCTAssertEqual(store.resolveSwitchProgress(id: "sw", isOn: true), 0.7, accuracy: 1e-6)
        XCTAssertTrue(store.step(dt: 1 / 120))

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

    /// Presses the thumb each skin actually emitted through the track rect it actually returned, so neither can drift
    /// from `SliderBehavior`.
    @MainActor
    func testRenderedSliderThumbMatchesBehaviorGeometry() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let ctx = RenderContext(atlas: GlyphAtlas(device: device))
        func render(knobWidthPt: CGFloat, thumbHeightPx: ClosedRange<Float> = 32...40, _ draw: () -> CGRect) -> (thumb: CGRect, trackRect: CGRect)? {
            ctx.beginFrame(viewportPt: CGSize(width: 400, height: 120), scale: 2, isLightMode: false, time: 0)
            let trackRect = draw()
            let match = ctx.finishScene().layerUI[RenderLayer.baseChrome.rawValue].last {
                thumbHeightPx.contains($0.rect.w) && abs($0.rect.z - Float(knobWidthPt) * 2) < 0.01
            }
            return match.map { (CGRect(x: CGFloat($0.rect.x) / 2, y: CGFloat($0.rect.y) / 2, width: CGFloat($0.rect.z) / 2, height: CGFloat($0.rect.w) / 2), trackRect) }
        }

        let rect = CGRect(x: 24, y: 40, width: 224, height: 16)
        let native = SliderBehavior(id: "native", value: 0)
        let nativeReport = ControlContracts.verifySliderGeometryContract(behavior: native) { slider in
            render(knobWidthPt: 20) {
                let track = MacOSControls.drawSlider(into: ctx, id: slider.id, rectPt: rect, value: slider.normalized)
                XCTAssertEqual(track, CGRect(x: 24, y: 45, width: 224, height: 6), "Must return the drawn track, not the hit region")
                return track
            }
        }
        XCTAssertTrue(nativeReport.passed, "\(nativeReport.failures)")

        for era in AppleUIEra.allCases {
            for tickCount in [0, 6] {
                ctx.setEraProgress(era.progress)
                let knob = ctx.eraMacSliderKnobWidthPt(hasTicks: tickCount > 0)
                let report = ControlContracts.verifySliderGeometryContract(behavior: SliderBehavior(id: "era", value: 0, knobWidthPt: knob)) { slider in
                    // Snow Leopard's ticked thumb is a short shield with a separate downward tip.
                    render(knobWidthPt: knob, thumbHeightPx: tickCount > 0 ? 17...40 : 32...40) {
                        ctx.setEraProgress(era.progress)
                        return ctx.eraMacSlider(id: slider.id, rect: rect, value: slider.normalized, tickCount: tickCount)
                    }
                }
                XCTAssertTrue(report.passed, "\(era), \(tickCount) ticks: \(report.failures)")
            }
        }
        ctx.setEraProgress(AppleUIEra.maxProgress)

        for knob: CGFloat in [12, 20, 24, 44] {
            let slider = SliderBehavior(id: "atom", value: 0, range: -2...6, knobWidthPt: knob)
            let report = ControlContracts.verifySliderGeometryContract(behavior: slider) { slider in
                render(knobWidthPt: knob) {
                    SliderAtom.draw(into: ctx, behavior: slider, label: "Atom", rectPt: CGRect(x: rect.minX, y: 30, width: rect.width, height: 42))
                }
            }
            XCTAssertTrue(report.passed, "knob \(knob): \(report.failures)")
        }
    }

    /// First-party blocks: one switch value path, and slider cancels that restore app state, not just a float.
    @MainActor
    func testBlockSwitchDragAndSliderRollback() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }

        // Switch drag + tap through a live host
        let host = ComponentsGalleryContractHost()
        let harness = try TestHarness(controller: host, viewportPt: CGSize(width: 960, height: 900))
        let (_, scene, _) = try harness.renderFrame()
        let row = try XCTUnwrap(scene.hitRegions.first { $0.id == "zk_cg_sw_ticker" }).rectPt
        let track = CGRect(x: row.maxX - 54, y: row.midY - 12, width: 54, height: 24)
        let report = try ControlContracts.verifySwitchContract(
            harness: harness, id: "zk_cg_sw_ticker", trackRect: track, travelPt: MacOSControls.switchThumbTravelPt
        ) { host.gallery.liveTabularCounter }
        XCTAssertTrue(report.passed, "\(report.failures)")

        let ctx = RenderContext(atlas: GlyphAtlas(device: device))
        func frame(_ draw: (CGRect) -> Void) -> RenderScene {
            ctx.beginFrame(viewportPt: CGSize(width: 800, height: 900), scale: 2, isLightMode: false, time: 0)
            ctx.glassTintAmount = 0.3
            draw(CGRect(x: 0, y: 0, width: 800, height: 900))
            return ctx.finishScene()
        }
        func point(_ id: String, _ fraction: CGFloat, in scene: RenderScene) throws -> CGPoint {
            let r = try XCTUnwrap(scene.hitRegions.first { $0.id == id }).rectPt
            return CGPoint(x: r.minX + r.width * fraction, y: r.midY)
        }

        // Settings: cancelling restores the `nil` "follow System" override and tells the host
        let settings = SettingsWindowBlueprint()
        var tints: [Float?] = []
        settings.onGlassTintChanged = { tints.append($0) }
        let settingsScene = frame { settings.draw(into: ctx, boundsPt: $0) }
        XCTAssertTrue(settings.handlePointerDown(at: try point("settings_slider_glass", 0.6, in: settingsScene)))
        XCTAssertTrue(settings.handlePointerDown(at: try point("settings_slider_glass", 0.8, in: settingsScene)))
        XCTAssertGreaterThan(try XCTUnwrap(settings.glassTintOverride), 0.7)
        XCTAssertTrue(settings.handleKeyDown(KeyEvent(keyCode: 53)))
        XCTAssertNil(settings.glassTintOverride, "A repeated pointer-down must not replace the System rollback state")
        XCTAssertEqual(settings.prefs.glassOpacity, 0.3, accuracy: 1e-5)
        XCTAssertEqual(tints.count, 3)
        XCTAssertNil(try XCTUnwrap(tints.last))
        settings.glassTintOverride = 0.5
        XCTAssertTrue(settings.handlePointerDown(at: try point("settings_slider_glass", 0.8, in: frame { settings.draw(into: ctx, boundsPt: $0) })))
        settings.handlePointerUp(cancelled: true)
        XCTAssertEqual(settings.glassTintOverride, 0.5)
        XCTAssertTrue(settings.handlePointerDown(at: try point("settings_slider_glass", 0.8, in: settingsScene)))
        settings.handlePointerUp()
        XCTAssertGreaterThan(try XCTUnwrap(settings.glassTintOverride), 0.7)

        // SplitView: cancel leaves undo *and* redo untouched; commit records one step
        let split = SplitView()
        split.toggleSidebar()
        split.undo()
        let splitScene = frame { split.draw(into: ctx, boundsPt: $0, hoveredID: nil) }
        let far = try point("inspector_slider_exposure", 0.9, in: splitScene)
        XCTAssertTrue(split.handlePointerDown(at: far))
        XCTAssertGreaterThan(split.state.exposure, 0.8)
        split.handlePointerUp(cancelled: true)
        XCTAssertEqual(split.state.exposure, 0.5)
        XCTAssertEqual(split.history.undoCount, 0)
        XCTAssertEqual(split.history.redoCount, 1, "A cancelled drag must not discard redo")
        XCTAssertTrue(split.handlePointerDown(at: far))
        split.handlePointerUp()
        XCTAssertEqual(split.history.undoCount, 1)
        XCTAssertTrue(split.undo())
        XCTAssertEqual(split.state.exposure, 0.5)

        // FormControls: slider and switch both roll back; status text is only formatted when a drag ends
        let form = FormControlsBlueprint()
        let formScene = frame { form.draw(into: ctx, boundsPt: $0) }
        let idleStatus = form.statusMessage
        XCTAssertTrue(form.handlePointerDown(at: try point("form.slider.blur", 0.5, in: formScene)))
        form.handlePointerDrag(to: try point("form.slider.blur", 0.1, in: formScene))
        XCTAssertLessThan(form.blurIntensity, 0.2)
        XCTAssertEqual(form.statusMessage, idleStatus)
        form.handlePointerUp(cancelled: true)
        XCTAssertEqual(form.blurIntensity, 0.65, accuracy: 1e-6)
        XCTAssertEqual(form.statusMessage, "Glass Frost: 65%")
        form.blurStep = 0.25
        form.setBlurIntensity(0.5)
        XCTAssertTrue(form.handleKeyDown(KeyEvent(keyCode: 124, modifiers: [.shift]), focusedID: "form.slider.blur"))
        XCTAssertEqual(form.blurIntensity, 0.75, accuracy: 1e-6)
        XCTAssertTrue(form.handlePointerDown(at: try point("form.toggle.launch", 0.5, in: formScene)))
        form.handlePointerUp(cancelled: true)
        XCTAssertTrue(form.launchAtLogin)
        XCTAssertTrue(form.handlePointerDown(at: try point("form.toggle.launch", 0.5, in: formScene)))
        form.handlePointerUp()
        XCTAssertFalse(form.launchAtLogin)

        // FormControls: a switch hidden mid-press never commits, even if redrawn visible before release
        for collapses in [true, false] {
            form.isDisclosureExpanded = true
            _ = form.step(dt: 1.0 / 60.0, reduceMotion: true)
            let expanded = frame { form.draw(into: ctx, boundsPt: $0) }
            XCTAssertTrue(form.handlePointerDown(at: try point("form.toggle.stats", 0.95, in: expanded)))
            if collapses {
                form.isDisclosureExpanded = false
            } else {
                _ = frame { form.draw(into: ctx, boundsPt: CGRect(x: 0, y: 0, width: $0.width, height: 60)) }
                _ = frame { form.draw(into: ctx, boundsPt: $0) } // Reappearing before release must not revive the press
            }
            form.handlePointerUp()
            XCTAssertFalse(form.showFrameStats, "collapses: \(collapses)")
        }

        // Kanban: Escape returns the card to its slot, and the later release drops nothing
        let board = KanbanBoardBlueprint()
        let boardScene = frame { board.draw(into: ctx, boundsPt: $0, hoveredID: nil, focusedID: nil) }
        let before = board.state
        XCTAssertFalse(board.handleKeyDown(KeyEvent(keyCode: 53)), "Escape without a drag stays available to the host")
        XCTAssertTrue(board.handlePointerDown(at: try point("kb_card_kb_1", 0.5, in: boardScene)))
        let target = try point("kb_card_kb_4", 0.5, in: boardScene)
        board.handlePointerDrag(to: target)
        XCTAssertTrue(board.handleKeyDown(KeyEvent(keyCode: 53)))
        XCTAssertNil(board.draggingCardID)
        board.handlePointerDrag(to: target)
        board.handlePointerUp()
        XCTAssertEqual(board.state, before)
        XCTAssertTrue(board.handlePointerDown(at: try point("kb_card_kb_1", 0.5, in: boardScene)))
        board.handlePointerDrag(to: target)
        board.handlePointerUp()
        XCTAssertNotEqual(board.state, before, "The same drag commits without Escape")
    }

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
        ctx.backdrop.style = .solid
        ctx.backdrop.baseColor = ctx.palette.canvasBg
        ctx.drawsDefaultFocusRing = true

        ButtonAtom.draw(into: ctx, id: "atom_btn", title: "Primary Action", symbol: "bolt.fill", variant: .primary, rectPt: CGRect(x: 24, y: 24, width: 160, height: 36), isHovered: hoveredID == "atom_btn", isFocused: focusedID == "atom_btn")
        ToggleAtom.drawSwitch(into: ctx, behavior: toggle, label: "120 Hz Metal", rectPt: CGRect(x: 24, y: 76, width: 260, height: 32), isFocused: focusedID == toggle.id)
        ToggleAtom.drawCheckbox(into: ctx, behavior: checkbox, label: "Mixed Checkbox", rectPt: CGRect(x: 24, y: 120, width: 220, height: 24), isFocused: focusedID == checkbox.id)
        lastSliderTrack = SliderAtom.draw(into: ctx, behavior: slider, label: "Blur Strength", rectPt: CGRect(x: 24, y: 160, width: 280, height: 42), isFocused: focusedID == slider.id)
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
    func handlePointerUp(pointPt: CGPoint) { slider.handlePointerUp() }
    func cancelActiveGestures() { slider.handlePointerUp(cancelled: true) }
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
        ctx.backdrop.style = .solid
        ctx.backdrop.baseColor = ctx.palette.canvasBg
        gallery.draw(into: ctx, boundsPt: CGRect(origin: .zero, size: viewportPt).insetBy(dx: 12, dy: 12), hoveredID: hoveredID, focusedID: focusedID)
    }
    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) { _ = gallery.handleAction(id: id) }
    func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool { gallery.handlePointerDown(at: pointPt) }
    func handlePointerDrag(pointPt: CGPoint) { gallery.handlePointerDrag(to: pointPt) }
    func handlePointerUp(pointPt: CGPoint) { gallery.handlePointerUp() }
    func cancelActiveGestures() { gallery.handlePointerUp(cancelled: true) }
    func handleSliderStep(actionID: String, delta: Int) { _ = gallery.handleSliderStep(id: actionID, delta: delta) }
}
