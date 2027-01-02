#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
@_spi(ZeroKitGPU) import ZeroKitAutomation
@_spi(ZeroKitGPU) import ZeroKitCore
import ZeroKitUI
import ZeroKitMac

/// Reusable executable interaction contracts ("Base UI + shadcn/ui verification gate").
///
/// Any human or AI agent who copies a component via `zerokit add` and customizes its Metal shaders
/// or layout can run these contracts inside `swift test` to prove keyboard navigation, roving focus,
/// VoiceOver adjustment, Dynamic Type scaling, overlay focus restoration, and multiline wrapping
/// remain intact.
/// Compatibility alias for `ControlContracts`.

@MainActor
public enum ControlContracts {
    public struct ContractReport: Sendable {
        public let contractName: String
        public let passed: Bool
        public let failures: [String]

        public init(contractName: String, failures: [String]) {
            self.contractName = contractName
            self.passed = failures.isEmpty
            self.failures = failures
        }
    }

    private static func axElement(regionID: String, in elements: [Any]) -> ZeroKitAXElement? {
        for item in elements {
            if let leaf = item as? ZeroKitAXElement, leaf.regionID == regionID { return leaf }
            if let container = item as? NSAccessibilityElement, let children = container.accessibilityChildren(),
               let found = axElement(regionID: regionID, in: children) {
                return found
            }
        }
        return nil
    }

    /// Verifies a rendered slider (`id`) end-to-end across:
    /// 1. `AXRole.slider` registration & enabled state
    /// 2. VoiceOver `accessibilityPerformIncrement` / `accessibilityPerformDecrement` actually mutating value
    /// 3. Keyboard arrow stepping (`Right` / `Left`) when focused
    /// 4. Pointer drag toward the trailing edge increasing value
    /// 5. An interrupted drag (`cancelActiveGestures`) restoring the pre-drag value
    public static func verifySliderContract(
        harness: TestHarness,
        id: String,
        readValue: () -> Float
    ) throws -> ContractReport {
        var failures: [String] = []
        let (_, scene, _) = try harness.renderFrame()
        guard let region = scene.hitRegions.last(where: { $0.id == id || $0.actionID == id }) else {
            return ContractReport(contractName: "slider:\(id)", failures: ["Slider region '\(id)' not emitted in RenderScene."])
        }
        if region.role != .slider {
            failures.append("Expected AXRole.slider for '\(id)', got \(region.role.rawValue).")
        }
        if !region.isEnabled {
            failures.append("Slider '\(id)' is disabled; contract requires an enabled slider.")
        }

        // 1. VoiceOver increment / decrement via real NSAccessibility bridge
        if let axEl = axElement(regionID: region.id, in: harness.canvasView.axBridge.children()) {
            let beforeInc = readValue()
            let incOK = axEl.accessibilityPerformIncrement()
            let afterInc = readValue()
            if !incOK || afterInc <= beforeInc + 1e-5 {
                failures.append("VoiceOver accessibilityPerformIncrement on '\(id)' did not increase value (\(beforeInc) -> \(afterInc)).")
            }
            let decOK = axEl.accessibilityPerformDecrement()
            let afterDec = readValue()
            if !decOK || afterDec >= afterInc - 1e-5 {
                failures.append("VoiceOver accessibilityPerformDecrement on '\(id)' did not decrease value (\(afterInc) -> \(afterDec)).")
            }
        } else {
            failures.append("No NSAccessibility element projected for slider '\(id)'.")
        }

        // 2. Keyboard arrow stepping when focused
        harness.canvasView.setKeyboardFocus(to: region.id)
        let beforeKey = readValue()
        let keyRight = harness.pressKey(keyCode: 124)
        let afterRight = readValue()
        if !keyRight || afterRight <= beforeKey + 1e-5 {
            failures.append("Focused Right Arrow on slider '\(id)' did not increase value (\(beforeKey) -> \(afterRight)).")
        }
        let keyLeft = harness.pressKey(keyCode: 123)
        let afterLeft = readValue()
        if !keyLeft || afterLeft >= afterRight - 1e-5 {
            failures.append("Focused Left Arrow on slider '\(id)' did not decrease value (\(afterRight) -> \(afterLeft)).")
        }

        // 3. Pointer drag toward trailing edge
        let startPt = CGPoint(x: region.rectPt.minX + region.rectPt.width * 0.2, y: region.rectPt.midY)
        let endPt = CGPoint(x: region.rectPt.minX + region.rectPt.width * 0.85, y: region.rectPt.midY)
        _ = harness.controller?.handlePointerDown(pointPt: startPt, clickCount: 1, modifiers: [])
        let atStart = readValue()
        harness.controller?.handlePointerDrag(pointPt: endPt)
        harness.controller?.handlePointerUp(pointPt: endPt)
        let atEnd = readValue()
        if atEnd <= atStart + 1e-5 {
            failures.append("Pointer drag across slider '\(id)' did not increase value (\(atStart) -> \(atEnd)).")
        }

        // 4. Interrupted drag rolls back
        _ = harness.controller?.handlePointerDown(pointPt: startPt, clickCount: 1, modifiers: [])
        harness.controller?.cancelActiveGestures()
        let afterCancel = readValue()
        if abs(afterCancel - atEnd) > 1e-5 {
            failures.append("Cancelled drag on slider '\(id)' did not restore its value (\(atEnd) -> \(afterCancel)).")
        }

        return ContractReport(contractName: "slider:\(id)", failures: failures)
    }

    /// Verifies that feeding the track rect a slider skin returned straight into `behavior` hit-tests the thumb
    /// exactly where the skin drew it, vertically centered on the track, so pressing the center of the drawn thumb
    /// never moves the value.
    ///
    /// - Parameter render: Draws `behavior` with the skin under test and returns, in points, the thumb rect it
    ///   emitted and the track rect its draw call returned.
    public static func verifySliderGeometryContract(
        behavior: SliderBehavior,
        values: [Float] = [0, 0.25, 0.5, 0.75, 1],
        render: (SliderBehavior) throws -> (thumb: CGRect, trackRect: CGRect)?
    ) rethrows -> ContractReport {
        var failures: [String] = []
        for value in values {
            var slider = behavior
            slider.setNormalized(value)
            let before = slider.value
            guard let (thumb, trackRect) = try render(slider) else {
                failures.append("No thumb rendered at \(value).")
                continue
            }
            let expected = slider.knobRect(in: trackRect)
            if abs(thumb.midX - expected.midX) > 0.01 || abs(thumb.width - expected.width) > 0.01 {
                failures.append("Thumb at \(value) drawn at midX \(thumb.midX) width \(thumb.width); behavior expects \(expected.midX) width \(expected.width).")
            }
            if abs(thumb.midY - trackRect.midY) > 0.5 {
                failures.append("Thumb at \(value) drawn at midY \(thumb.midY); the track is centered on \(trackRect.midY).")
            }
            let span = slider.range.upperBound - slider.range.lowerBound
            if !slider.handlePointerDown(at: CGPoint(x: thumb.midX, y: thumb.midY), trackRect: trackRect)
                || abs(slider.value - before) > span * 1e-6 {
                failures.append("Pressing the thumb center at \(value) moved the value \(before) -> \(slider.value).")
            }
        }
        return ContractReport(contractName: "sliderGeometry:\(behavior.id)", failures: failures)
    }

    /// Verifies a draggable switch end-to-end: a tap toggles exactly once, a drag commits whichever side of
    /// halfway it is released on, and an interrupted drag changes nothing.
    ///
    /// - Parameters:
    ///   - trackRect: Rendered switch track, in points.
    ///   - travelPt: Distance the thumb slides between off and on.
    public static func verifySwitchContract(
        harness: TestHarness,
        id: String,
        trackRect: CGRect,
        travelPt: CGFloat,
        readValue: () -> Bool
    ) throws -> ContractReport {
        var failures: [String] = []
        _ = try harness.renderFrame()
        guard let controller = harness.controller else {
            return ContractReport(contractName: "switch:\(id)", failures: ["Harness has no controller."])
        }
        let center = CGPoint(x: trackRect.midX, y: trackRect.midY)

        func check(_ name: String, dragFraction: CGFloat?, cancelled: Bool = false, expected: (Bool) -> Bool) throws {
            let before = readValue()
            guard controller.handlePointerDown(pointPt: center, clickCount: 1, modifiers: []) else {
                failures.append("\(name): pointer-down on switch '\(id)' was not claimed.")
                return
            }
            var end = center
            if let dragFraction {
                end.x += (before ? -1 : 1) * travelPt * dragFraction
                controller.handlePointerDrag(pointPt: end)
                _ = try harness.renderFrame()
            }
            if readValue() != before { failures.append("\(name): switch '\(id)' changed value before release.") }
            if cancelled { controller.cancelActiveGestures() } else { controller.handlePointerUp(pointPt: end) }
            if readValue() != expected(before) {
                failures.append("\(name): switch '\(id)' went \(before) -> \(readValue()).")
            }
            _ = try harness.renderFrame()
        }

        try check("tap", dragFraction: nil) { !$0 }
        try check("tap back", dragFraction: nil) { !$0 }
        try check("drag past halfway", dragFraction: 0.75) { !$0 }
        try check("drag short of halfway", dragFraction: 0.25) { $0 }
        try check("cancelled drag", dragFraction: 1, cancelled: true) { $0 }
        try check("cancelled tap", dragFraction: nil, cancelled: true) { $0 }
        return ContractReport(contractName: "switch:\(id)", failures: failures)
    }

    /// Verifies a resize handle through the live controller: a drag commits, Escape and an interruption both restore
    /// the pre-drag size (and the later release commits nothing), and a double-click restores the default size. The
    /// handle must also be a Tab stop that the arrows, Shift+arrows, and VoiceOver resize.
    ///
    /// - Parameters:
    ///   - handleID: Hit region of the handle.
    ///   - deltaPt: Drag distance; the resulting size must stay within the handle's limits.
    public static func verifyResizeContract(
        harness: TestHarness,
        handleID: String,
        axis: SplitAxis = .horizontal,
        deltaPt: CGFloat = 24,
        defaultPt: CGFloat,
        readValue: () -> CGFloat
    ) throws -> ContractReport {
        var failures: [String] = []
        guard let controller = harness.controller else {
            return ContractReport(contractName: "resize:\(handleID)", failures: ["Harness has no controller."])
        }
        func check(_ step: String, clickCount: Int = 1, drags: Bool = true, end: (CGPoint) -> Void, expected: (CGFloat) -> CGFloat) throws {
            guard let handle = try harness.renderFrame().scene.hitRegions.last(where: { $0.id == handleID }) else {
                failures.append("\(step): no hit region for the handle.")
                return
            }
            let start = CGPoint(x: handle.rectPt.midX, y: handle.rectPt.midY)
            let before = readValue()
            guard controller.handlePointerDown(pointPt: start, clickCount: clickCount, modifiers: []) else {
                failures.append("\(step): pointer-down on the handle was not claimed.")
                return
            }
            var point = start
            if drags {
                if axis == .horizontal { point.x += deltaPt } else { point.y += deltaPt }
                controller.handlePointerDrag(pointPt: point)
                if abs(readValue() - before - deltaPt) > 0.01 { failures.append("\(step): size did not follow the pointer (\(before) -> \(readValue())).") }
            }
            end(point)
            controller.handlePointerUp(pointPt: point)
            if abs(readValue() - expected(before)) > 0.01 { failures.append("\(step): size went \(before) -> \(readValue()), expected \(expected(before)).") }
        }
        try check("drag", end: { _ in }) { $0 + deltaPt }
        try check("escape", end: { _ in
            if !harness.pressKey(keyCode: 53) { failures.append("escape: a live drag must consume Escape.") }
        }) { $0 }
        try check("interruption", end: { _ in controller.cancelActiveGestures() }) { $0 }
        try check("double-click", clickCount: 2, drags: false, end: { _ in }) { _ in defaultPt }

        // Keyboard and VoiceOver
        let scene = try harness.renderFrame().scene
        guard let stop = FocusCoordinator.tabStops(in: scene, minZOrder: harness.canvasView.activeModalMinZOrder).first(where: { $0.id == handleID }) else {
            failures.append("The handle is not a Tab stop.")
            return ContractReport(contractName: "resize:\(handleID)", failures: failures)
        }
        if stop.role != .slider || stop.numericValue == nil || stop.numericRange == nil {
            failures.append("The handle must be a slider with a numeric value and range, got \(stop.role.rawValue).")
        }
        let initial = readValue()
        func expect(_ step: String, handled: Bool, _ holds: (CGFloat) -> Bool) {
            if !handled || !holds(readValue()) { failures.append("\(step): size went to \(readValue()) from an initial \(initial).") }
        }
        let (growKey, shrinkKey): (UInt16, UInt16) = axis == .horizontal ? (124, 123) : (125, 126)
        harness.canvasView.setKeyboardFocus(to: handleID)
        expect("arrow", handled: harness.pressKey(keyCode: growKey)) { $0 > initial }
        let stepPt = readValue() - initial
        expect("arrow back", handled: harness.pressKey(keyCode: shrinkKey)) { abs($0 - initial) < 0.01 }
        expect("Shift+arrow", handled: harness.pressKey(keyCode: growKey, modifiers: [.shift])) { $0 > initial + stepPt }
        expect("Shift+arrow back", handled: harness.pressKey(keyCode: shrinkKey, modifiers: [.shift])) { abs($0 - initial) < 0.01 }
        harness.canvasView.setKeyboardFocus(to: nil)
        if harness.pressKey(keyCode: growKey), readValue() != initial { failures.append("An unfocused handle must ignore the arrows.") }
        _ = try harness.renderFrame()
        if let element = axElement(regionID: handleID, in: harness.canvasView.axBridge.children()) {
            expect("VoiceOver increment", handled: element.accessibilityPerformIncrement()) { $0 > initial }
            expect("VoiceOver decrement", handled: element.accessibilityPerformDecrement()) { abs($0 - initial) < 0.01 }
        } else {
            failures.append("No NSAccessibility element projected for the handle.")
        }
        return ContractReport(contractName: "resize:\(handleID)", failures: failures)
    }

    /// Verifies WAI-ARIA / Base UI roving focus group contract:
    /// - Multiple enabled items share `focusGroupID`
    /// - `FocusCoordinator.tabStops` collapses the entire group to exactly ONE Tab stop
    /// - `moveWithinFocusGroup` moves to a distinct sibling inside the group
    public static func verifyFocusGroupContract(
        harness: TestHarness,
        focusGroupID: String
    ) throws -> ContractReport {
        var failures: [String] = []
        let (_, scene, _) = try harness.renderFrame()
        let members = FocusCoordinator.focusableRegions(
            in: scene,
            minZOrder: harness.canvasView.activeModalMinZOrder
        ).filter { $0.focusGroupID == focusGroupID }
        if members.count < 2 {
            return ContractReport(
                contractName: "focusGroup:\(focusGroupID)",
                failures: ["Expected at least 2 focusable regions with focusGroupID='\(focusGroupID)', found \(members.count)."]
            )
        }
        let stops = FocusCoordinator.tabStops(
            in: scene,
            minZOrder: harness.canvasView.activeModalMinZOrder
        ).filter { $0.focusGroupID == focusGroupID }
        if stops.count != 1 {
            failures.append("Roving focus group '\(focusGroupID)' must collapse to 1 Tab stop, got \(stops.count).")
        }
        if let first = stops.first {
            let moved = FocusCoordinator.moveWithinFocusGroup(
                in: scene,
                currentID: first.id,
                delta: 1,
                minZOrder: harness.canvasView.activeModalMinZOrder
            )
            if moved == nil || moved?.id == first.id {
                failures.append("Roving arrow (+1) from '\(first.id)' inside '\(focusGroupID)' did not advance to another item.")
            }
        }
        return ContractReport(contractName: "focusGroup:\(focusGroupID)", failures: failures)
    }

    /// Verifies Dynamic Type responsiveness across multiple text scales (e.g. `1.0` and `1.65`)
    /// with zero invariant violations and non-blank Metal output at every scale.
    public static func verifyDynamicTypeContract(
        harness: TestHarness,
        scales: [Float] = [1.0, 1.65]
    ) throws -> ContractReport {
        var failures: [String] = []
        let originalOverride = harness.canvasView.textScaleOverride
        defer { harness.canvasView.textScaleOverride = originalOverride }
        var glyphQuadsByScale: [Int] = []
        var avgGlyphHeightByScale: [Float] = []
        var imagesByScale: [CGImage] = []
        func averageTextGlyphHeightPx(in scene: RenderScene) -> Float {
            var sum: Double = 0
            var count = 0
            for buckets in [scene.layerGlyphs, scene.layerVibrantLighterGlyphs, scene.layerVibrantDarkerGlyphs] {
                for layerList in buckets {
                    for group in layerList {
                        for g in group where g.flags.x < 0.5 && g.rect.w > 1 {
                            sum += Double(g.rect.w)
                            count += 1
                        }
                    }
                }
            }
            return count > 0 ? Float(sum / Double(count)) : 0
        }
        for s in scales {
            harness.canvasView.textScaleOverride = s
            let (img, scene, metrics) = try harness.renderFrame()
            let audit = try harness.auditInvariants()
            if !audit.passed {
                failures.append("Invariants failed at textScale=\(s): \(audit.violations.joined(separator: "; "))")
            }
            if PixelOracle.averageLuminance(in: img) < 0.001 {
                failures.append("Blank framebuffer at textScale=\(s).")
            }
            glyphQuadsByScale.append(metrics.glyphQuads)
            avgGlyphHeightByScale.append(averageTextGlyphHeightPx(in: scene))
            imagesByScale.append(img)
        }
        if glyphQuadsByScale.allSatisfy({ $0 == 0 }) {
            failures.append("Zero glyphs rendered across all Dynamic Type scales.")
        } else if imagesByScale.count >= 2, let firstScale = scales.first, let lastScale = scales.last, firstScale != lastScale {
            let mae = PixelOracle.meanAbsoluteError(between: imagesByScale[0], and: imagesByScale[imagesByScale.count - 1]) ?? 0
            if mae < 1e-4 {
                failures.append("Rendered pixels were identical across Dynamic Type scales \(firstScale) and \(lastScale) — textScale was ignored.")
            }
            let h0 = avgGlyphHeightByScale[0]
            let h1 = avgGlyphHeightByScale[avgGlyphHeightByScale.count - 1]
            let scaleRatio = max(firstScale, lastScale) / max(0.01, min(firstScale, lastScale))
            if scaleRatio >= 1.25 && h0 > 0 && h1 > 0 {
                let glyphRatio = max(h0, h1) / min(h0, h1)
                if glyphRatio < 1.10 {
                    failures.append(String(format: "Emitted text glyph heights did not scale across Dynamic Type %.2fx -> %.2fx (avg %.1fpx -> %.1fpx; check drawText applyTextScale: true).", firstScale, lastScale, h0, h1))
                }
            }
        }
        return ContractReport(contractName: "dynamicType", failures: failures)
    }

    /// Verifies that a multiline `ZeroKitTextFieldController` wraps text across multiple visual lines,
    /// navigates vertically with `moveDown:` / `moveUp:`, and positions IME candidate rects on the active wrapped line.
    public static func verifyMultilineTextContract(
        controller: ZeroKitTextFieldController,
        atlas: GlyphAtlas,
        widthPt: CGFloat = 180
    ) -> ContractReport {
        var failures: [String] = []
        let prevAllow = controller.allowsNewlines
        let prevText = controller.text
        defer {
            controller.allowsNewlines = prevAllow
            controller.syncExternalText(prevText, force: true)
        }
        controller.allowsNewlines = true
        controller.syncExternalText("ZeroKit direct to Metal wrapped multiline paragraph test line one and two", force: true)
        controller.beginEditing(selectAll: false)

        let ctx = RenderContext(atlas: atlas)
        let fieldRect = CGRect(x: 10, y: 10, width: widthPt, height: 96)
        let textRect = fieldRect.insetBy(dx: 8, dy: 8)
        controller.drawTextContents(
            into: ctx,
            fieldRect: fieldRect,
            textRect: textRect,
            textColor: SIMD4(1, 1, 1, 1),
            placeholderColor: SIMD4(0.5, 0.5, 0.5, 1),
            selectionColor: SIMD4(0, 0.5, 1, 0.3),
            caretColor: SIMD4(0, 0.5, 1, 1)
        )
        guard let layout = controller.lastLayout, layout.lines.count >= 2 else {
            return ContractReport(contractName: "multilineText", failures: ["Expected wrapped layout with >= 2 visual lines at width \(widthPt)pt."])
        }
        _ = controller.handleEditorCommand(#selector(NSResponder.moveToBeginningOfDocument(_:)))
        let rectLine0 = controller.firstRectInViewPt(forCharacterRange: NSRange(location: controller.editorState.caretUTF16, length: 0), actualRange: nil)
        let movedDown = controller.handleEditorCommand(#selector(NSResponder.moveDown(_:)))
        let caretLine1 = controller.editorState.caretUTF16
        let rectLine1 = controller.firstRectInViewPt(forCharacterRange: NSRange(location: caretLine1, length: 0), actualRange: nil)
        if !movedDown || caretLine1 == 0 {
            failures.append("moveDown: did not advance caret onto visual line 1.")
        }
        if rectLine1.minY <= rectLine0.minY + 1 {
            failures.append("firstRectInViewPt did not track wrapped line Y (\(rectLine0.minY) -> \(rectLine1.minY)).")
        }
        let movedUp = controller.handleEditorCommand(#selector(NSResponder.moveUp(_:)))
        if !movedUp || controller.editorState.caretUTF16 != 0 {
            failures.append("moveUp: did not return caret to visual line 0 (got offset \(controller.editorState.caretUTF16)).")
        }
        return ContractReport(contractName: "multilineText", failures: failures)
    }
}
#endif
