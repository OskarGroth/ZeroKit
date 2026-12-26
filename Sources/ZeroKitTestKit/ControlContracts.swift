#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitMac

/// Reusable executable interaction contracts ("Base UI + shadcn/ui verification gate").
///
/// Any human or AI agent who copies a component via `zerokit add` and customizes its Metal shaders
/// or layout can run these contracts inside `swift test` to prove keyboard navigation, roving focus,
/// VoiceOver adjustment, Dynamic Type scaling, overlay focus restoration, and multiline wrapping
/// remain intact.
/// Compatibility alias for `ControlContracts`.
public typealias ZeroKitControlContracts = ControlContracts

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

    /// Verifies a rendered slider (`id`) end-to-end across:
    /// 1. `AXRole.slider` registration & enabled state
    /// 2. VoiceOver `accessibilityPerformIncrement` / `accessibilityPerformDecrement` actually mutating value
    /// 3. Keyboard arrow stepping (`Right` / `Left`) when focused
    /// 4. Pointer drag toward the trailing edge increasing value
    public static func verifySliderContract(
        harness: ZeroKitTestHarness,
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
        let axElements = harness.canvasView.axBridge.children()
        func findAX(_ list: [Any]) -> ZeroKitAXElement? {
            for item in list {
                if let leaf = item as? ZeroKitAXElement, leaf.regionID == region.id { return leaf }
                if let container = item as? NSAccessibilityElement, let kids = container.accessibilityChildren(), let found = findAX(kids) {
                    return found
                }
            }
            return nil
        }
        if let axEl = findAX(axElements) {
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

        return ContractReport(contractName: "slider:\(id)", failures: failures)
    }

    /// Verifies WAI-ARIA / Base UI roving focus group contract:
    /// - Multiple enabled items share `focusGroupID`
    /// - `FocusCoordinator.tabStops` collapses the entire group to exactly ONE Tab stop
    /// - `moveWithinFocusGroup` moves to a distinct sibling inside the group
    public static func verifyFocusGroupContract(
        harness: ZeroKitTestHarness,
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
        harness: ZeroKitTestHarness,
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
            if ZeroKitPixelOracle.averageLuminance(in: img) < 0.001 {
                failures.append("Blank framebuffer at textScale=\(s).")
            }
            glyphQuadsByScale.append(metrics.glyphQuads)
            avgGlyphHeightByScale.append(averageTextGlyphHeightPx(in: scene))
            imagesByScale.append(img)
        }
        if glyphQuadsByScale.allSatisfy({ $0 == 0 }) {
            failures.append("Zero glyphs rendered across all Dynamic Type scales.")
        } else if imagesByScale.count >= 2, let firstScale = scales.first, let lastScale = scales.last, firstScale != lastScale {
            let mae = ZeroKitPixelOracle.meanAbsoluteError(between: imagesByScale[0], and: imagesByScale[imagesByScale.count - 1]) ?? 0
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
