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

    func testCollectionNavigationAndTypeaheadCPU() {
        typealias Nav = CollectionNavigation
        XCTAssertEqual(Nav.direction(forKeyCode: 123, isRTL: true), .right)
        XCTAssertEqual(Nav.direction(forKeyCode: 126, isRTL: true), .up)
        XCTAssertNil(Nav.direction(forKeyCode: 49))

        // Lists: enter from an edge, clamp or loop, skip disabled items, ignore the cross axis
        let off: (Int) -> Bool = { $0 == 0 || $0 == 2 }
        XCTAssertEqual(Nav.listIndex(from: nil, moving: .down, count: 5, isDisabled: off), 1)
        XCTAssertEqual(Nav.listIndex(from: 99, moving: .up, count: 5, isDisabled: off), 4, "A stale index enters like no index")
        XCTAssertEqual(Nav.listIndex(from: 1, moving: .down, count: 5, isDisabled: off), 3)
        XCTAssertEqual(Nav.listIndex(from: 1, moving: .up, count: 5, isDisabled: off), 1)
        XCTAssertEqual(Nav.listIndex(from: 1, moving: .up, count: 5, loop: true, isDisabled: off), 4)
        XCTAssertEqual(Nav.listIndex(from: 4, moving: .home, count: 5, isDisabled: off), 1)
        XCTAssertEqual(Nav.listIndex(from: 1, moving: .pageDown, count: 5, loop: true, pageRows: .max), 4, "Pages clamp")
        XCTAssertNil(Nav.listIndex(from: 1, moving: .up, count: 5, orientation: .horizontal))
        XCTAssertNil(Nav.listIndex(from: nil, moving: .down, count: 3, isDisabled: { _ in true }))
        XCTAssertNil(Nav.listIndex(from: 0, moving: .down, count: 0))
        for direction in [CollectionMoveDirection.left, .right, .up, .down, .home, .end, .pageUp, .pageDown] {
            XCTAssertNil(Nav.listIndex(from: 1, moving: direction, count: 3, loop: true, isDisabled: { _ in true }), "\(direction)")
            var selection = SelectionModel<Int>()
            selection.select(1)
            XCTAssertNil(selection.moveFocus(direction, count: 3, isDisabled: { _ in true }, idAt: { $0 }, indexOf: { $0 }), "\(direction)")
            XCTAssertEqual(selection.focusID, 1)
            XCTAssertEqual(Nav.listIndex(from: 1, moving: direction, count: 3, isDisabled: { $0 != 2 }), 2, "A disabled current never keeps focus")
        }

        // 3-column grid of 8: 0 1 2 / 3 4 5 / 6 7
        func grid(_ from: Int, _ direction: CollectionMoveDirection, rows: Bool = false, columns: Bool = false, wrap: Bool = true, page: Int = 10, off: Int? = nil) -> Int? {
            Nav.gridIndex(from: from, moving: direction, count: 8, columns: 3, pageRows: page, loopRows: rows, loopColumns: columns, wrapRow: wrap, isDisabled: { $0 == off })
        }
        XCTAssertEqual(grid(2, .right), 3)
        XCTAssertEqual(grid(2, .right, wrap: false), 2)
        XCTAssertEqual(grid(2, .right, columns: true, wrap: false), 0)
        XCTAssertEqual(grid(6, .left, columns: true, wrap: false), 7, "A short last row loops within itself")
        XCTAssertEqual(grid(7, .right, columns: true), 0)
        XCTAssertEqual(grid(5, .down), 5, "No item below in a short last row")
        XCTAssertEqual(grid(5, .down, rows: true), 2)
        XCTAssertEqual(grid(1, .up, rows: true), 7)
        XCTAssertEqual(grid(1, .down, off: 4), 7)
        XCTAssertEqual(grid(1, .pageDown, off: 7), 4, "A disabled landing backs up to the nearest enabled row")
        XCTAssertEqual(grid(1, .pageDown, page: 1, off: 4), 7)

        // Typeahead: 500 ms buffer, prefixes, repeated-letter cycling, disabled items, Space
        let labels = ["Apple", "Delete", "Avocado", "Duplicate", "Decline", "New Folder"]
        var state = TypeaheadState()
        func type(_ key: String, at now: Double, from index: Int?, modifiers: KeyModifiers = [], scope: String? = nil) -> Int? {
            state.handleKey(
                KeyEvent(keyCode: 0, characters: key, charactersIgnoringModifiers: key, modifiers: modifiers),
                now: now, scope: scope, count: labels.count, currentIndex: index, labelAt: { labels[$0] }, isDisabled: { $0 == 4 }
            )
        }
        XCTAssertEqual(state.timeoutSeconds, 0.5)
        XCTAssertEqual(type("D", at: 1.0, from: 0), 1)
        XCTAssertEqual(type("e", at: 1.4, from: 1), 1, "\"de\" keeps Delete, and disabled Decline never matches")
        XCTAssertEqual(state.query, "de")
        XCTAssertEqual(type("a", at: 2.0, from: 1), 2, "More than 500 ms later the query starts over")
        XCTAssertEqual(type("a", at: 2.2, from: 2), 0, "A repeated letter cycles")
        XCTAssertEqual(type("a", at: 2.4, from: 0), 2)
        XCTAssertEqual(type("d", at: 2.5, from: 2, scope: "other"), 3, "Another group starts over")
        XCTAssertNil(type("d", at: 3.0, from: 0, modifiers: [.command]))
        XCTAssertNil(type("\u{F700}", at: 3.0, from: 0))
        XCTAssertNil(type("\r", at: 3.0, from: 0))
        XCTAssertNil(type(" ", at: 5.0, from: 0), "Space never starts a query")
        for (i, key) in ["n", "e", "w", " ", "f"].enumerated() {
            XCTAssertEqual(type(key, at: 6.0 + Double(i) * 0.1, from: 0), 5)
        }
        XCTAssertEqual(type("a", at: 8.0, from: 5), 0)
        XCTAssertNil(type(" ", at: 8.1, from: 0))
        XCTAssertEqual(state.query, "a", "A Space matching no label stays available to activate the item")
    }

    func testComboboxCachedMatchesKeysAndPaletteIMEPrecedence() {
        nonisolated(unsafe) var titleReads = 0
        let options = (0..<30).map { ComboboxAtom.Option(id: "o\($0)", title: $0 == 20 ? "Export PNG" : "Command \($0)") }
        var combo = ComboboxBehavior(items: options, maxVisibleRows: 5) { titleReads += 1; return $0.title }
        combo.editor.insertText("export")
        XCTAssertEqual(combo.matchedIndices, [20])
        let readsAfterFilter = titleReads
        for _ in 0..<50 { _ = (combo.visibleSlice, combo.filteredItems, combo.visibleRange(maxRows: 5), combo.highlightedItem()) }
        combo.editor.perform(.moveLeft)
        combo.moveHighlight(by: 1)
        XCTAssertEqual(titleReads, readsAfterFilter, "Drawing, caret moves and list keys must not re-score")
        combo.items.append(.init(id: "new", title: "Export SVG"))
        XCTAssertEqual(combo.matchedIndices, [20, 30])

        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 126)), .handled)
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 36)), .submit(itemIndex: 30), "Up loops to the last match")
        combo.items.removeLast()
        XCTAssertEqual(combo.highlightedIndex, 0, "Fewer items must pull the highlight back onto a match")
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 36)), .submit(itemIndex: 20))
        combo.items.append(.init(id: "new", title: "Export SVG"))
        combo.highlightedIndex = 1
        combo.titleKey = { $0.id == "new" ? "Hidden" : $0.title }
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 36)), .submit(itemIndex: 20), "So must a narrower titleKey")
        combo.titleKey = { $0.title }
        combo.reset()
        XCTAssertEqual(combo.highlightedIndex, 0)
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 121)), .handled)
        XCTAssertEqual(combo.highlightedIndex, 5)
        XCTAssertEqual(combo.visibleRange(maxRows: 5), 1..<6)
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 119)), .handled)
        XCTAssertEqual(combo.visibleRange(maxRows: 3), 28..<31)
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 53)), .ignored)
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 123)), .ignored)
        combo.editor.insertText("zzz")
        XCTAssertTrue(combo.visibleRange(maxRows: 5).isEmpty)
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 125)), .handled)
        XCTAssertEqual(combo.handleKeyDown(KeyEvent(keyCode: 36)), .ignored)

        // Palette: Escape and Return settle an IME composition before dismissing or executing
        let palette = CommandPalette(commands: options)
        var executed: [String] = []
        palette.onExecute = { executed.append($0.id) }
        palette.togglePalette()
        palette.combobox.editor.setMarkedText("ex", selectedRangeRelative: 2..<2)
        XCTAssertTrue(palette.handleKeyDown(KeyEvent(keyCode: 53)))
        XCTAssertTrue(palette.isPaletteOpen && !palette.combobox.editor.hasMarkedText && palette.query.isEmpty)
        palette.combobox.editor.setMarkedText("ex", selectedRangeRelative: 2..<2)
        XCTAssertTrue(palette.handleKeyDown(KeyEvent(keyCode: 36)))
        XCTAssertTrue(palette.isPaletteOpen && executed.isEmpty && palette.query == "ex")
        XCTAssertTrue(palette.handleKeyDown(KeyEvent(keyCode: 36)))
        XCTAssertEqual(executed, ["o20"])
        XCTAssertFalse(palette.isPaletteOpen)
    }

    /// A native segmented control is one Tab stop that roves toward the segment on the pressed side in both layout
    /// directions, identically through live `NSEvent`s, `TestHarness`, `ZeroKitAgentInspect` and the raw resolver iOS uses.
    @MainActor
    func testSegmentedControlRovesIdenticallyAcrossHosts() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        for isRTL in [false, true] {
            let direction: NSUserInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
            let host = SegmentedHost()
            let harness = try TestHarness(controller: host, viewportPt: CGSize(width: 640, height: 420))
            harness.canvasView.userInterfaceLayoutDirection = direction
            let report = try ControlContracts.verifyFocusGroupContract(harness: harness, focusGroupID: "seg")
            XCTAssertTrue(report.passed, "\(report.failures)")
            XCTAssertEqual(try harness.pressTab(), "seg_1", "Tab enters at the selected segment")
            XCTAssertEqual(try harness.pressTab(), "after", "Tab leaves the group in one step")
            XCTAssertEqual(try harness.pressTab(backward: true), "seg_1")

            let scene = try harness.renderFrame().scene
            func midX(_ index: Int) throws -> CGFloat { try XCTUnwrap(scene.hitRegions.first { $0.id == "seg_\(index)" }).rectPt.midX }
            let onTheRight = isRTL ? 0 : 2
            XCTAssertGreaterThan(try midX(onTheRight), try midX(1))
            XCTAssertTrue(harness.pressKey(keyCode: 124))
            XCTAssertEqual(host.selected, onTheRight)
            XCTAssertEqual(harness.canvasView.focusedElementID, "seg_\(onTheRight)")
            XCTAssertFalse(harness.pressKey(keyCode: 121), "Page keys stay with the scroll view")

            var typeahead = TypeaheadState()
            let resolved = FocusCoordinator.resolveKey(KeyEvent(keyCode: 124), in: scene, focusedID: "seg_1", typeahead: &typeahead, now: 0, isRTL: isRTL)
            XCTAssertEqual(resolved?.region.id, "seg_\(onTheRight)")
            XCTAssertEqual(resolved?.activates, true)

            let inspected = SegmentedHost()
            let result = try ZeroKitAgentInspect.inspect(
                arguments: ["App", "--agent-inspect", "--size", "640x420", "--actions", #"[{"op":"key","key":"tab"},{"op":"key","key":"right"}]"#],
                makeController: { inspected },
                configure: { canvas, _, _ in canvas.userInterfaceLayoutDirection = direction }
            )
            XCTAssertEqual(inspected.selected, onTheRight)
            let log = try XCTUnwrap(result.report["actionLog"] as? [[String: Any]])
            let changes = try XCTUnwrap(log[1]["changes"] as? [[String: Any]])
            XCTAssertEqual(Set(changes.compactMap { $0["id"] as? String }), ["seg_1", "seg_\(onTheRight)"])
            XCTAssertEqual(changes.first { $0["id"] as? String == "seg_1" }?["isSelected"] as? [String: Bool], ["from": true, "to": false])

            // Live NSEvents: "d" then "e" within 500 ms builds one query; "d" alone steps to the next match
            func press(_ key: String, _ code: UInt16, at time: TimeInterval) throws {
                _ = try harness.renderFrame()
                harness.canvasView.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
                )))
            }
            harness.canvasView.setKeyboardFocus(to: "seg_1")
            host.selected = 1
            try press("d", 2, at: 10)
            XCTAssertEqual(host.selected, 2)
            host.selected = 1
            harness.canvasView.setKeyboardFocus(to: "seg_1")
            try press("d", 2, at: 20)
            try press("a", 0, at: 20.3)
            XCTAssertEqual(host.selected, 0)
        }
    }

    @MainActor
    func testChoiceGroupAtomMirrorsInRTL() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        for style in [ChoiceGroupAtom.Style.segmented, .tabs] {
            for isRTL in [false, true] {
                var group = ChoiceGroupBehavior(
                    groupID: "g", items: [.init(id: "a", label: "A"), .init(id: "b", label: "B"), .init(id: "c", label: "C")], selectedID: "b"
                )
                let harness = try TestHarness(viewportPt: CGSize(width: 400, height: 200), buildScene: { ctx, _, _, _, focusedID in
                    ctx.backdrop.style = .solid
                    ctx.backdrop.baseColor = ctx.palette.canvasBg
                    ChoiceGroupAtom.draw(into: ctx, behavior: group, rectPt: CGRect(x: 40, y: 40, width: 300, height: 32), style: style, focusedID: focusedID)
                }, onAction: { id in
                    if let item = group.itemID(forHitID: id) { _ = group.select(id: item) }
                })
                harness.canvasView.userInterfaceLayoutDirection = isRTL ? .rightToLeft : .leftToRight
                XCTAssertEqual(try harness.pressTab(), "g_b")
                XCTAssertTrue(harness.pressKey(keyCode: 124))
                XCTAssertEqual(group.selectedID, isRTL ? "a" : "c")

                let scene = try harness.renderFrame().scene
                func rect(_ id: String) throws -> CGRect { try XCTUnwrap(scene.hitRegions.first { $0.id == "g_\(id)" }).rectPt }
                let selected = try rect(group.selectedID)
                XCTAssertGreaterThan(selected.midX, try rect("b").midX, "Right Arrow must move visually right")
                XCTAssertEqual(selected.maxX, 337.5, accuracy: 0.01)
                XCTAssertTrue(scene.layerUI.joined().contains {
                    abs(CGFloat($0.rect.x) - selected.minX * 2) < 1 && abs(CGFloat($0.rect.z) - selected.width * 2) < 1
                }, "The indicator must sit under the selected item")
            }
        }
    }

    /// Space and Return reach the focused control through `TestHarness` exactly as through live `NSEvent`s.
    @MainActor
    func testHarnessSpaceAndReturnActivateLikeLiveKeyDown() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        func run(_ send: (TestHarness, String, UInt16) throws -> Void) throws -> [String] {
            var actions: [String] = []
            let harness = try TestHarness(viewportPt: CGSize(width: 400, height: 200), buildScene: { ctx, _, _, _, focusedID in
                ctx.backdrop.style = .solid
                ctx.backdrop.baseColor = ctx.palette.canvasBg
                for (i, label) in ["New", "New Folder"].enumerated() {
                    ctx.registerHit(HitRegion(
                        id: "item_\(i)", rectPt: CGRect(x: 20, y: 20 + i * 30, width: 200, height: 24), zOrder: 10,
                        role: .menuItem, label: label, focusGroupID: "menu"
                    ))
                }
                ButtonAtom.draw(into: ctx, id: "button", title: "Button", rectPt: CGRect(x: 20, y: 100, width: 120, height: 32), isFocused: focusedID == "button")
            }, onAction: { actions.append($0) })
            func press(_ key: String, _ code: UInt16) throws {
                _ = try harness.renderFrame()
                try send(harness, key, code)
            }
            harness.canvasView.setKeyboardFocus(to: "button")
            try press(" ", 49)
            try press("\r", 36)
            harness.canvasView.setKeyboardFocus(to: "item_0")
            try press(" ", 49)
            for (key, code) in [("n", 45), ("e", 14), ("w", 13), (" ", 49), ("f", 3)] as [(String, UInt16)] { try press(key, code) }
            XCTAssertEqual(harness.canvasView.focusedElementID, "item_1", "A Space inside a query extends it")
            try press("\r", 36)
            harness.canvasView.setKeyboardFocus(to: nil)
            try press(" ", 49)
            return actions
        }
        let expected = ["button", "button", "item_0", "item_1"]
        XCTAssertEqual(try run { harness, key, code in _ = harness.pressKey(keyCode: code, characters: key) }, expected)
        XCTAssertEqual(try run { harness, key, code in
            harness.canvasView.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 10, windowNumber: 0, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code
            )))
        }, expected)
    }

    @MainActor
    func testMarqueeGridCullsAndSelectsByIndex() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let grid = MarqueeSelectableGridBlueprint(tiles: (0..<100_000).map {
            .init(id: "t\($0)", title: "Tile", subtitle: "", accent: SIMD4(0, 0, 1, 1))
        })
        let ctx = RenderContext(atlas: try Compositor(device: device).atlas)
        let bounds = CGRect(x: 10, y: 20, width: 640, height: 400)
        ctx.beginFrame(viewportPt: CGSize(width: 700, height: 500), scale: 2, isLightMode: false)
        grid.draw(into: ctx, boundsPt: bounds, hoveredID: nil)
        let regions = ctx.finishScene().hitRegions
        let layout = FlexLayout.computeAutoGrid(
            itemCount: 60, minColumnWidth: 132, maxColumns: 6, gapX: 12, gapY: 12, aspectRatio: 1.32, in: bounds.insetBy(dx: 14, dy: 14)
        )
        XCTAssertEqual(grid.lastColumns, layout.columns)
        let visible = layout.rects.filter { $0.minY < bounds.maxY }
        XCTAssertEqual(regions.map(\.id), visible.indices.map { "t\($0)" }, "Every visible tile, and only those")
        for (region, expected) in zip(regions, visible) {
            XCTAssertEqual(region.rectPt.minX, expected.minX, accuracy: 0.001)
            XCTAssertEqual(region.rectPt.minY, expected.minY, accuracy: 0.001)
            XCTAssertEqual(region.rectPt.size, expected.size)
        }
        XCTAssertEqual(grid.lastItemFrames.count, regions.count)

        func click(_ index: Int, _ modifiers: KeyModifiers) {
            let rect = grid.lastItemFrames[index].rectPt
            XCTAssertTrue(grid.handlePointerDown(at: CGPoint(x: rect.midX, y: rect.midY), modifiers: modifiers))
        }
        click(1, [])
        click(6, [.shift])
        XCTAssertEqual(grid.selection.selectedIDs, Set((1...6).map { "t\($0)" }))
        click(3, [.command])
        XCTAssertEqual(grid.selection.selectedIDs, Set([1, 2, 4, 5, 6].map { "t\($0)" }))
        XCTAssertFalse(grid.selection.isMarqueeActive)
    }

    /// `changes` must mask both sides when the region was sensitive only before the action, and when only the input
    /// context, not the hit region, says the editor is secure.
    @MainActor
    func testAgentInspectChangesNeverLeakSecrets() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        func run(_ mode: SecretHost.Mode, _ actions: String, view: String = "full") throws -> (json: String, last: [[String: Any]]) {
            let result = try ZeroKitAgentInspect.inspect(
                arguments: ["App", "--agent-inspect", "--size", "480x320", "--view", view, "--actions", actions],
                makeController: { SecretHost(mode) }
            )
            let log = try XCTUnwrap(result.report["actionLog"] as? [[String: Any]])
            return (String(decoding: result.jsonData, as: UTF8.self), try XCTUnwrap(log.last?["changes"] as? [[String: Any]]))
        }
        func assertMasked(_ changes: [[String: Any]], _ id: String, line: UInt = #line) throws {
            let change = try XCTUnwrap(changes.first { $0["id"] as? String == id }, line: line)
            let value = try XCTUnwrap(change["value"] as? [String: String], line: line)
            XCTAssertTrue(value.values.allSatisfy { $0.allSatisfy { $0 == "•" } }, "\(value)", line: line)
            XCTAssertEqual(change["redacted"] as? Bool, true, line: line)
        }
        for mode in [SecretHost.Mode.flaggedUntilReveal, .secureActionUntilReveal] {
            let revealed = try run(mode, #"[{"op":"click","id":"reveal"}]"#)
            try assertMasked(revealed.last, "field")
            XCTAssertFalse(revealed.json.contains("OldSecret"), "\(mode)")
        }
        for view in ["full", "reading"] {
            let typed = try run(.secureContext, #"[{"op":"click","id":"field"},{"op":"type","text":"Hunter2Pin"}]"#, view: view)
            try assertMasked(typed.last, "field")
            XCTAssertFalse(typed.json.contains("Hunter2Pin"), "Unflagged region of a secure input context leaked in the \(view) view")
        }
        let closed = try run(.secureContext, #"[{"op":"click","id":"field"},{"op":"type","text":"Hunter2Pin"},{"op":"click","id":"reveal"}]"#)
        try assertMasked(closed.last, "field")
        XCTAssertFalse(closed.json.contains("Hunter2Pin"), "A context that was secure only before the action must still mask")
    }

    @MainActor
    func testAgentInspectDragAcceptanceTargetsAndChanges() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        func run(_ actions: String) throws -> (log: [[String: Any]], passed: Bool, controller: CanonicalAtomsContractController) {
            let controller = CanonicalAtomsContractController()
            let result = try ZeroKitAgentInspect.inspect(
                arguments: ["App", "--agent-inspect", "--size", "960x640", "--actions", actions], makeController: { controller }
            )
            return (try XCTUnwrap(result.report["actionLog"] as? [[String: Any]]), result.allInvariantsPassed, controller)
        }
        let refused = try run(#"[{"op":"drag","fromX":900,"fromY":600,"toX":200,"toY":180,"frames":2}]"#)
        XCTAssertEqual(refused.log[0]["accepted"] as? Bool, false)
        XCTAssertEqual(refused.log[0]["ok"] as? Bool, false)
        XCTAssertNil(refused.log[0]["changes"])
        XCTAssertFalse(refused.passed)
        XCTAssertEqual(refused.controller.dragCalls, 0, "A refused pointer-down must not be followed by a drag or release")

        let accepted = try run(#"[{"op":"drag","id":"atom_slider","dx":60,"dy":0,"frames":2},{"op":"drag","id":"missing","dx":5}]"#)
        XCTAssertEqual(accepted.log[0]["accepted"] as? Bool, true)
        XCTAssertGreaterThan(accepted.controller.slider.value, 0.6)
        let change = try XCTUnwrap((accepted.log[0]["changes"] as? [[String: Any]])?.first { $0["id"] as? String == "atom_slider" })
        let value = try XCTUnwrap(change["value"] as? [String: String])
        XCTAssertNotEqual(value["from"], value["to"])
        XCTAssertEqual(accepted.log[1]["errorCode"] as? String, RenderScene.AgentRefusalCode.elementNotFound.rawValue)

        let harness = try TestHarness(controller: CanonicalAtomsContractController(), viewportPt: CGSize(width: 960, height: 640))
        let slider = try XCTUnwrap(try harness.renderFrame().scene.hitRegions.first { $0.id == "atom_slider" }).rectPt
        XCTAssertTrue(harness.drag(from: CGPoint(x: slider.midX, y: slider.maxY - 10), to: CGPoint(x: slider.maxX, y: slider.midY)))
        XCTAssertFalse(harness.drag(from: CGPoint(x: 900, y: 600), to: .zero))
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
    var dragCalls = 0
    func handlePointerDrag(pointPt: CGPoint) {
        dragCalls += 1
        _ = slider.handlePointerDrag(to: pointPt, trackRect: lastSliderTrack)
    }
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
private final class SegmentedHost: ZeroKitPageController {
    var selected = 1
    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        ctx.backdrop.style = .solid
        ctx.backdrop.baseColor = ctx.palette.canvasBg
        MacOSControls.drawSegmentedControl(
            into: ctx, idPrefix: "seg", rectPt: CGRect(x: 40, y: 40, width: 300, height: 24),
            segments: ["Daily", "Weekly", "Detail"], selectedIndex: selected, focusedID: focusedID
        )
        ButtonAtom.draw(into: ctx, id: "after", title: "After", rectPt: CGRect(x: 40, y: 90, width: 120, height: 32), isFocused: focusedID == "after")
    }
    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if id.hasPrefix("seg_"), let index = Int(id.dropFirst(4)) { selected = index }
    }
}

/// One text field whose secret is flagged by its hit region, by a secure region sharing its actionID, or only by the
/// active input context. "reveal" ends that protection and changes the value.
@MainActor
private final class SecretHost: ZeroKitPageController {
    enum Mode { case flaggedUntilReveal, secureActionUntilReveal, secureContext }
    let mode: Mode
    var revealed = false
    var editor: TextEditorState
    var isEditing = false
    private var atlas: GlyphAtlas?
    private let fieldRect = CGRect(x: 40, y: 40, width: 200, height: 32)

    init(_ mode: Mode) {
        self.mode = mode
        editor = TextEditorState(text: mode == .secureContext ? "" : "OldSecret")
    }

    var activeTextInputContext: ActiveTextInputContext? {
        guard isEditing, let atlas else { return nil }
        let layout = TextEditorLayout.compute(
            text: editor.text, atlas: atlas, role: .regular, fontSizePt: 13, lineHeightPt: 18, maxWidthPt: 180, multiline: false
        )
        return ActiveTextInputContext(id: "field", rectPt: fieldRect, layout: layout, multiline: false, isSecure: true)
    }
    func readActiveTextEditor() -> TextEditorState? { isEditing ? editor : nil }
    func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { if isEditing { mutate(&editor) } }
    func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { false }
    func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?, pointerPt: CGPoint?) {
        atlas = ctx.atlas
        ctx.backdrop.style = .solid
        ctx.backdrop.baseColor = ctx.palette.canvasBg
        let sharesAction = mode == .secureActionUntilReveal && !revealed
        ctx.registerHit(HitRegion(
            id: "field", actionID: sharesAction ? "vault" : "field", rectPt: fieldRect, zOrder: 10, role: .textField, label: "Field",
            value: editor.text, isSecure: mode == .flaggedUntilReveal && !revealed
        ))
        if sharesAction {
            ctx.registerHit(HitRegion(id: "vault", rectPt: CGRect(x: 40, y: 160, width: 200, height: 32), zOrder: 10, role: .button, label: "Vault", isSecure: true))
        }
        ButtonAtom.draw(into: ctx, id: "reveal", title: "Reveal", rectPt: CGRect(x: 40, y: 100, width: 120, height: 32))
    }
    func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
        if id == "field" { isEditing = mode == .secureContext }
        if id == "reveal" {
            revealed = true
            isEditing = false
            editor.setText("Public", selectAll: false)
        }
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
