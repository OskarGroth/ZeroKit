import CoreGraphics
import Foundation

/// Cross-platform keyboard hint for pure-Metal text inputs (mapped to `UIKeyboardType` on iOS).
public enum TextFieldKeyboardKind: Sendable, Equatable {
    case `default`
    case url
    case email
    case number
    case ascii
    case webSearch
}

/// Cross-platform return-key hint for pure-Metal text inputs (mapped to `UIReturnKeyType` on iOS).
public enum TextFieldReturnKeyKind: Sendable, Equatable {
    case `default`
    case done
    case go
    case next
    case search
    case send
}

/// Declarative descriptor for a single focusable text input inside a `TextFieldGroup`.
public struct TextFieldDescriptor: Sendable, Equatable {
    public let id: String
    public var label: String
    public var placeholder: String
    public var multiline: Bool
    /// When `true`, masks rendered text and AX values with `"•"`, uses `.secureTextField` AX subrole /
    /// `isSecureTextEntry`, blocks Copy/Cut, and redacts `--agent-inspect` output.
    public var isSecure: Bool
    /// When `true`, keeps the field visible in the live UI while redacting its value and typing traces
    /// in `--agent-inspect` / `dumpSceneJSON()` (ideal for pairing URLs, API tokens, or secrets).
    public var redactInInspector: Bool
    public var isSearchField: Bool
    public var isEnabled: Bool
    public var fontSizePt: CGFloat
    public var fontRole: FontRole
    public var keyboardKind: TextFieldKeyboardKind
    public var returnKeyKind: TextFieldReturnKeyKind

    public init(
        id: String,
        label: String,
        placeholder: String = "",
        multiline: Bool = false,
        isSecure: Bool = false,
        redactInInspector: Bool = false,
        isSearchField: Bool = false,
        isEnabled: Bool = true,
        fontSizePt: CGFloat = 13.0,
        fontRole: FontRole = .regular,
        keyboardKind: TextFieldKeyboardKind = .default,
        returnKeyKind: TextFieldReturnKeyKind = .default
    ) {
        self.id = id
        self.label = label
        self.placeholder = placeholder
        // Secure fields are strictly single-line so password masking and IME behavior stay invariant.
        self.multiline = isSecure ? false : multiline
        self.isSecure = isSecure
        self.redactInInspector = redactInInspector
        self.isSearchField = isSearchField
        self.isEnabled = isEnabled
        self.fontSizePt = fontSizePt
        self.fontRole = fontRole
        self.keyboardKind = keyboardKind
        self.returnKeyKind = returnKeyKind
    }

    public var axRole: AXRole {
        if isSearchField { return .searchField }
        if multiline && !isSecure { return .textArea }
        return .textField
    }
}

/// Recorded per-frame rendered geometry and text layout for a field inside `TextFieldGroup`.
public struct TextFieldRenderedGeometry: Sendable {
    public let rectPt: CGRect
    public let layout: TextEditorLayout
    public let trailingInsetPt: CGFloat
    public let textPadXPt: CGFloat
    public let textPadYPt: CGFloat?

    public init(
        rectPt: CGRect,
        layout: TextEditorLayout,
        trailingInsetPt: CGFloat = 0,
        textPadXPt: CGFloat = 10,
        textPadYPt: CGFloat? = nil
    ) {
        self.rectPt = rectPt
        self.layout = layout
        self.trailingInsetPt = trailingInsetPt
        self.textPadXPt = textPadXPt
        self.textPadYPt = textPadYPt
    }
}

/// Cross-platform, pure-`ZeroKitCore` multi-field text input manager for forms, modals, and workspaces.
///
/// Owns an ordered registry of `TextFieldDescriptor`s, per-field `TextEditorState`s, focus/Tab routing,
/// per-field rendered IME geometry, secure password masking (`isSecure`), and optional inspector-only
/// redaction (`redactInInspector`) so controllers on both macOS (`ZeroKitCanvasView`) and iOS
/// (`ZeroKitIOSCanvasView`) never need to hand-multiplex multiple text fields or build a second AX bridge.
public final class TextFieldGroup {
    private var orderedIDs: [String] = []
    private var descriptors: [String: TextFieldDescriptor] = [:]
    private var editors: [String: TextEditorState] = [:]
    private var geometries: [String: TextFieldRenderedGeometry] = [:]

    public private(set) var focusedFieldID: String?

    /// Fired whenever any field's text changes (`(fieldID, newText)`).
    public var onTextChanged: ((String, String) -> Void)?
    /// Fired whenever focus moves to a different field or clears (`newFocusedFieldID`).
    public var onFocusChanged: ((String?) -> Void)?
    /// Fired when a single-line field is submitted via Return/Enter (`(fieldID, currentText)`).
    public var onSubmit: ((String, String) -> Void)?

    public init(_ fields: [(descriptor: TextFieldDescriptor, initialText: String)] = []) {
        for entry in fields {
            register(entry.descriptor, initialText: entry.initialText)
        }
    }

    /// Ordered field descriptors in registration (Tab) order.
    public var fields: [TextFieldDescriptor] {
        orderedIDs.compactMap { descriptors[$0] }
    }

    /// Currently focused field descriptor, if any.
    public var focusedDescriptor: TextFieldDescriptor? {
        guard let id = focusedFieldID else { return nil }
        return descriptors[id]
    }

    @inline(__always)
    private static func containsNewlineScalar(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
    }

    @inline(__always)
    private static func normalizeSingleLine(_ text: String) -> String {
        guard containsNewlineScalar(text) else { return text }
        return text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    /// Registers or updates a field descriptor. Existing editor text is preserved unless `initialText`
    /// is provided for a newly registered field.
    public func register(_ descriptor: TextFieldDescriptor, initialText: String = "") {
        if descriptors[descriptor.id] == nil {
            orderedIDs.append(descriptor.id)
            let normalized = descriptor.multiline ? initialText : Self.normalizeSingleLine(initialText)
            editors[descriptor.id] = TextEditorState(text: normalized)
        } else if !descriptor.multiline, var existing = editors[descriptor.id], Self.containsNewlineScalar(existing.text) {
            existing.setText(Self.normalizeSingleLine(existing.text), selectAll: false)
            editors[descriptor.id] = existing
        }
        descriptors[descriptor.id] = descriptor
        if !descriptor.isEnabled && focusedFieldID == descriptor.id {
            blur()
        }
    }

    /// Replaces the ordered field list while preserving existing `TextEditorState` for retained IDs.
    public func syncFields(_ newFields: [TextFieldDescriptor], initialTexts: [String: String] = [:]) {
        let keepSet = Set(newFields.map(\.id))
        for oldID in orderedIDs where !keepSet.contains(oldID) {
            descriptors.removeValue(forKey: oldID)
            editors.removeValue(forKey: oldID)
            geometries.removeValue(forKey: oldID)
        }
        orderedIDs = newFields.map(\.id)
        for desc in newFields {
            descriptors[desc.id] = desc
            if editors[desc.id] == nil {
                let raw = initialTexts[desc.id] ?? ""
                editors[desc.id] = TextEditorState(text: desc.multiline ? raw : Self.normalizeSingleLine(raw))
            } else if !desc.multiline, var existing = editors[desc.id], Self.containsNewlineScalar(existing.text) {
                existing.setText(Self.normalizeSingleLine(existing.text), selectAll: false)
                editors[desc.id] = existing
            }
        }
        if let fid = focusedFieldID, descriptors[fid]?.isEnabled != true {
            blur()
        }
    }

    /// Removes a field by ID, clearing focus if it was active.
    public func removeField(id: String) {
        orderedIDs.removeAll { $0 == id }
        descriptors.removeValue(forKey: id)
        editors.removeValue(forKey: id)
        geometries.removeValue(forKey: id)
        if focusedFieldID == id {
            focusedFieldID = nil
            onFocusChanged?(nil)
        }
    }

    public func descriptor(for id: String) -> TextFieldDescriptor? {
        descriptors[id]
    }

    public func contains(id: String) -> Bool {
        descriptors[id] != nil
    }

    public func text(for id: String) -> String {
        editors[id]?.text ?? ""
    }

    /// Display/AX text for `id`: returns bullet-masked string when `isSecure == true`.
    public func displayText(for id: String) -> String {
        let raw = text(for: id)
        guard descriptors[id]?.isSecure == true else { return raw }
        return raw.isEmpty ? "" : String(repeating: "•", count: raw.utf16.count)
    }

    public func editorState(for id: String) -> TextEditorState? {
        editors[id]
    }

    public func readActiveEditor() -> TextEditorState? {
        guard let id = focusedFieldID else { return nil }
        return editors[id]
    }

    public func setText(_ newText: String, for id: String, selectAll: Bool = false) {
        guard var ed = editors[id] else { return }
        let normalized = (descriptors[id]?.multiline == true) ? newText : Self.normalizeSingleLine(newText)
        let prev = ed.text
        ed.setText(normalized, selectAll: selectAll)
        editors[id] = ed
        if ed.text != prev {
            onTextChanged?(id, ed.text)
        }
    }

    public func mutateEditor(id: String, _ mutate: (inout TextEditorState) -> Void) {
        guard var ed = editors[id] else { return }
        let prev = ed.text
        mutate(&ed)
        // Enforce single-line invariant on non-multiline / secure fields using unicode scalars
        // (so CRLF single grapheme clusters cannot bypass normalization) without duplicating undo snapshots.
        if descriptors[id]?.multiline != true {
            ed.normalizeSingleLinePreservingUndo()
        }
        editors[id] = ed
        if ed.text != prev {
            onTextChanged?(id, ed.text)
        }
    }

    public func mutateActiveEditor(_ mutate: (inout TextEditorState) -> Void) {
        guard let id = focusedFieldID else { return }
        mutateEditor(id: id, mutate)
    }

    /// Moves focus to `id` (or blurs when `id == nil` or disabled/unregistered).
    @discardableResult
    public func focus(_ id: String?, selectAll: Bool = false) -> Bool {
        if let prevID = focusedFieldID, prevID != id {
            if var prevEd = editors[prevID], prevEd.hasMarkedText {
                prevEd.unmarkText()
                editors[prevID] = prevEd
            }
        }
        guard let targetID = id, let desc = descriptors[targetID], desc.isEnabled else {
            let changed = (focusedFieldID != nil)
            focusedFieldID = nil
            if changed { onFocusChanged?(nil) }
            return false
        }
        let changed = (focusedFieldID != targetID)
        focusedFieldID = targetID
        if selectAll, var ed = editors[targetID] {
            ed.perform(.selectAll)
            editors[targetID] = ed
        }
        if changed { onFocusChanged?(targetID) }
        return true
    }

    public func blur() {
        _ = focus(nil)
    }

    /// Advances focus to the next enabled field in registration order.
    @discardableResult
    public func focusNext(wrap: Bool = true, selectAll: Bool = false) -> String? {
        let enabled = orderedIDs.filter { descriptors[$0]?.isEnabled == true }
        guard !enabled.isEmpty else { return nil }
        guard let cur = focusedFieldID, let idx = enabled.firstIndex(of: cur) else {
            _ = focus(enabled[0], selectAll: selectAll)
            return focusedFieldID
        }
        let nextIdx = idx + 1
        if nextIdx < enabled.count {
            _ = focus(enabled[nextIdx], selectAll: selectAll)
            return focusedFieldID
        } else if wrap {
            _ = focus(enabled[0], selectAll: selectAll)
            return focusedFieldID
        }
        return nil
    }

    /// Moves focus to the previous enabled field in registration order.
    @discardableResult
    public func focusPrevious(wrap: Bool = true, selectAll: Bool = false) -> String? {
        let enabled = orderedIDs.filter { descriptors[$0]?.isEnabled == true }
        guard !enabled.isEmpty else { return nil }
        guard let cur = focusedFieldID, let idx = enabled.firstIndex(of: cur) else {
            _ = focus(enabled.last, selectAll: selectAll)
            return focusedFieldID
        }
        let prevIdx = idx - 1
        if prevIdx >= 0 {
            _ = focus(enabled[prevIdx], selectAll: selectAll)
            return focusedFieldID
        } else if wrap {
            _ = focus(enabled[enabled.count - 1], selectAll: selectAll)
            return focusedFieldID
        }
        return nil
    }

    /// Handles Tab / Shift-Tab focus traversal between fields in this group.
    /// Returns `true` when focus moved within the group.
    @discardableResult
    public func handleTab(shift: Bool, wrap: Bool = true, selectAll: Bool = true) -> Bool {
        guard focusedFieldID != nil else { return false }
        let target = shift
            ? focusPrevious(wrap: wrap, selectAll: selectAll)
            : focusNext(wrap: wrap, selectAll: selectAll)
        return target != nil
    }

    /// Triggers the `onSubmit` callback for the currently focused field.
    public func submitFocused() {
        guard let id = focusedFieldID else { return }
        onSubmit?(id, text(for: id))
    }

    /// Records the rendered frame & `TextEditorLayout` for `id` during `buildScene` so IME candidate
    /// placement, click-to-caret, and VoiceOver text geometry stay exact per field.
    public func recordRenderedLayout(
        id: String,
        rectPt: CGRect,
        layout: TextEditorLayout,
        trailingInsetPt: CGFloat = 0,
        textPadXPt: CGFloat = 10,
        textPadYPt: CGFloat? = nil
    ) {
        geometries[id] = TextFieldRenderedGeometry(
            rectPt: rectPt,
            layout: layout,
            trailingInsetPt: trailingInsetPt,
            textPadXPt: textPadXPt,
            textPadYPt: textPadYPt
        )
    }

    public func renderedGeometry(for id: String) -> TextFieldRenderedGeometry? {
        geometries[id]
    }

    /// Builds a calibrated `HitRegion` for `id` with exact role (`.textField` / `.textArea` / `.searchField`),
    /// secure masking (`isSecure`), optional inspector-only redaction (`redactInInspector`), focus state, and I-beam cursor.
    public func hitRegion(
        for id: String,
        rectPt: CGRect,
        clipRectPt: CGRect? = nil,
        zOrder: Int = 25,
        groupID: String? = nil
    ) -> HitRegion {
        let desc = descriptors[id]
        let isSec = desc?.isSecure ?? false
        let val = displayText(for: id)
        return HitRegion(
            id: id,
            rectPt: rectPt,
            clipRectPt: clipRectPt,
            zOrder: zOrder,
            role: desc?.axRole ?? .textField,
            label: desc?.label ?? id,
            value: val,
            groupID: groupID,
            isFocused: focusedFieldID == id,
            isEnabled: desc?.isEnabled ?? true,
            cursor: .iBeam,
            isSecure: isSec,
            redactInInspector: desc?.redactInInspector ?? false
        )
    }
}
