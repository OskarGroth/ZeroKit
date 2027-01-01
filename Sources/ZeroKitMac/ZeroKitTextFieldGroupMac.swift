#if os(macOS)
import AppKit
import Foundation
import ZeroKitCore

/// macOS `ZeroKitPageController` convenience bindings for `ZeroKitCore.TextFieldGroup`.
///
/// Forward your controller's `activeTextInputContext`, `readActiveTextEditor()`,
/// `mutateActiveTextEditor(_:)`, `textEditorContext(forRegionID:)`, `handleTextInputSubmit()`,
/// and `handleAccessibilityFocusChanged(to:)` straight to these methods to get full multi-field
/// CJK IME, Tab/Shift-Tab focus routing, VoiceOver per-field text queries, secure password masking,
/// and `--agent-inspect` redaction with zero boilerplate.
public extension TextFieldGroup {

    /// Active `ActiveTextInputContext` for the currently focused field.
    /// For sensitive (`isSecure` / `redactInInspector`) fields, returns a fail-closed zero-rect context
    /// even before the first layout frame so Copy/Cut/AX/Inspector never fail open on programmatic focus.
    var activeTextInputContext: ActiveTextInputContext? {
        guard let id = focusedFieldID,
              let desc = descriptor(for: id) else { return nil }
        if let geom = renderedGeometry(for: id) {
            return ActiveTextInputContext(
                id: id,
                rectPt: geom.rectPt,
                layout: geom.layout,
                multiline: desc.multiline,
                trailingInsetPt: geom.trailingInsetPt,
                isSecure: desc.isSecure,
                redactInInspector: desc.redactInInspector,
                textPadXPt: geom.textPadXPt,
                textPadYPt: geom.textPadYPt
            )
        }
        guard desc.isSecure || desc.redactInInspector else { return nil }
        let fallbackLayout = TextEditorLayout.empty(
            role: desc.fontRole,
            fontSizePt: desc.fontSizePt,
            lineHeightPt: Float(desc.fontSizePt * 1.25)
        )
        return ActiveTextInputContext(
            id: id,
            rectPt: .zero,
            layout: fallbackLayout,
            multiline: desc.multiline,
            trailingInsetPt: 0,
            isSecure: desc.isSecure,
            redactInInspector: desc.redactInInspector
        )
    }

    /// Per-field VoiceOver / `ZeroKitAccessibilityBridge` text context lookup by `HitRegion.id`.
    func textEditorContext(forRegionID id: String) -> (state: TextEditorState, ctx: ActiveTextInputContext)? {
        guard let desc = descriptor(for: id),
              let state = editorState(for: id),
              let geom = renderedGeometry(for: id) else { return nil }
        let ctx = ActiveTextInputContext(
            id: id,
            rectPt: geom.rectPt,
            layout: geom.layout,
            multiline: desc.multiline,
            trailingInsetPt: geom.trailingInsetPt,
            isSecure: desc.isSecure,
            redactInInspector: desc.redactInInspector,
            textPadXPt: geom.textPadXPt,
            textPadYPt: geom.textPadYPt
        )
        return (state, ctx)
    }

    /// Synchronizes `TextFieldGroup` focus when `ZeroKitCanvasView` updates `focusedElementID`
    /// (via click, Tab/Shift-Tab, or VoiceOver focus). Moving focus to a non-field ID blurs the group.
    func handleFocusChanged(to elementID: String?) {
        if let id = elementID, contains(id: id) {
            _ = focus(id)
        } else {
            blur()
        }
    }

    /// Handles clicking/activating a region ID: focuses the field if registered and returns `true`.
    @discardableResult
    func handleAction(id: String, selectAll: Bool = false) -> Bool {
        guard contains(id: id) else { return false }
        return focus(id, selectAll: selectAll)
    }

    /// Cycles focus across registered fields on Tab / Shift-Tab and updates `focusedElementID` in lockstep.
    @discardableResult
    func handleTabKey(shift: Bool, wrap: Bool = true, focusedElementID: inout String?) -> Bool {
        guard handleTab(shift: shift, wrap: wrap, selectAll: true) else { return false }
        focusedElementID = focusedFieldID
        return true
    }
}
#endif
