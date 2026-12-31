import Foundation

/// Identifies the physical or character key trigger for a `KeyChord`.
/// Compatibility aliases for shortcut router types.

public enum KeyTrigger: Hashable, Sendable {
    /// Lowercased `charactersIgnoringModifiers` match (e.g. `"k"`, `"z"`, `"1"`, `","`).
    case character(String)
    /// Exact macOS hardware keyCode (e.g. `53` = Escape, `36` = Return, `48` = Tab, `49` = Space).
    case keyCode(UInt16)
}

/// Canonical keyboard shortcut chord with exact modifier matching and macOS badge formatting.
public struct KeyChord: Hashable, Sendable {
    public let trigger: KeyTrigger
    public let modifiers: KeyModifiers

    private static let relevantModifiers: KeyModifiers = [.command, .option, .control, .shift]

    /// Maps US-shifted ASCII symbols reported by `NSEvent.charactersIgnoringModifiers` (which still applies Shift!)
    /// back to their unshifted base key so `.cmdShift("1")`, `.cmdShift("/")`, `.cmdShift("=")` match real AppKit events.
    private static let shiftedToUnshifted: [String: String] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5",
        "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\",
        ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`"
    ]

    public init(trigger: KeyTrigger, modifiers: KeyModifiers = []) {
        switch trigger {
        case .character(let ch):
            self.trigger = .character(ch.lowercased())
        case .keyCode(let code):
            self.trigger = .keyCode(code)
        }
        self.modifiers = modifiers.intersection(Self.relevantModifiers)
    }

    public static func key(_ char: String, modifiers: KeyModifiers = []) -> KeyChord {
        KeyChord(trigger: .character(char), modifiers: modifiers)
    }

    public static func cmd(_ char: String) -> KeyChord {
        KeyChord(trigger: .character(char), modifiers: [.command])
    }

    public static func cmdShift(_ char: String) -> KeyChord {
        KeyChord(trigger: .character(char), modifiers: [.command, .shift])
    }

    public static func cmdOpt(_ char: String) -> KeyChord {
        KeyChord(trigger: .character(char), modifiers: [.command, .option])
    }

    public static let escape = KeyChord(trigger: .keyCode(53))
    public static let returnKey = KeyChord(trigger: .keyCode(36))
    public static let tab = KeyChord(trigger: .keyCode(48))
    public static let shiftTab = KeyChord(trigger: .keyCode(48), modifiers: [.shift])
    public static let space = KeyChord(trigger: .keyCode(49))
    public static let backspace = KeyChord(trigger: .keyCode(51))
    public static let forwardDelete = KeyChord(trigger: .keyCode(117))
    public static let leftArrow = KeyChord(trigger: .keyCode(123))
    public static let rightArrow = KeyChord(trigger: .keyCode(124))
    public static let downArrow = KeyChord(trigger: .keyCode(125))
    public static let upArrow = KeyChord(trigger: .keyCode(126))

    /// Returns `true` when `event` matches both the trigger and exact modifier set.
    public func matches(_ event: KeyEvent) -> Bool {
        let evMods = event.modifiers.intersection(Self.relevantModifiers)
        guard evMods == modifiers else { return false }
        switch trigger {
        case .keyCode(let code):
            return event.keyCode == code
        case .character(let target):
            let primary = event.charactersIgnoringModifiers.lowercased()
            let candidate = !primary.isEmpty ? primary : event.characters.lowercased()
            if candidate == target { return true }
            if evMods.contains(.shift), let unshifted = Self.shiftedToUnshifted[candidate], unshifted == target {
                return true
            }
            return false
        }
    }

    /// Standard Apple menu-bar glyph string (e.g. `"⌘K"`, `"⇧⌘Z"`, `"⌥⌘I"`, `"⎋"`).
    public var displayBadge: String {
        var out = ""
        if modifiers.contains(.control) { out.append("⌃") }
        if modifiers.contains(.option) { out.append("⌥") }
        if modifiers.contains(.shift) { out.append("⇧") }
        if modifiers.contains(.command) { out.append("⌘") }
        switch trigger {
        case .character(let ch):
            out.append(ch == " " ? "Space" : ch.uppercased())
        case .keyCode(let code):
            switch code {
            case 53: out.append("⎋")
            case 36: out.append("↩")
            case 48: out.append("⇥")
            case 49: out.append("Space")
            case 51: out.append("⌫")
            case 117: out.append("⌦")
            case 123: out.append("←")
            case 124: out.append("→")
            case 125: out.append("↓")
            case 126: out.append("↑")
            default: out.append("#\(code)")
            }
        }
        return out
    }
}

/// Metadata describing a registered keyboard shortcut (suitable for Command Palettes & shortcut cheatsheets).
public struct ShortcutDescriptor: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: String
    public let chord: KeyChord
    public let scope: String
    public let priority: Int
    public let allowDuringTextEditing: Bool
    public let allowRepeat: Bool

    public init(
        id: String,
        title: String,
        category: String = "General",
        chord: KeyChord,
        scope: String = "global",
        priority: Int = 0,
        allowDuringTextEditing: Bool? = nil,
        allowRepeat: Bool = false
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.chord = chord
        self.scope = scope
        self.priority = priority
        // Default safely: only Escape fires automatically during text editing so global bindings
        // like ⌘A / ⌘Z / ⌃A / ⌃E never hijack an active text field unless explicitly opted in.
        self.allowDuringTextEditing = allowDuringTextEditing ?? (chord == .escape)
        self.allowRepeat = allowRepeat
    }
}

/// Platform-pure declarative keyboard shortcut router with layered scopes, text-input gating,
/// dynamic enablement predicates, conflict detection, and Command Palette introspection.
public final class ShortcutRouter {
    private struct Binding {
        var descriptor: ShortcutDescriptor
        var isEnabled: (() -> Bool)?
        var action: () -> Void
    }

    private var bindings: [Binding] = []

    public init() {}

    /// Registers or replaces a shortcut binding by `descriptor.id`.
    public func register(
        _ descriptor: ShortcutDescriptor,
        isEnabled: (() -> Bool)? = nil,
        action: @escaping () -> Void
    ) {
        let entry = Binding(descriptor: descriptor, isEnabled: isEnabled, action: action)
        if let idx = bindings.firstIndex(where: { $0.descriptor.id == descriptor.id }) {
            bindings[idx] = entry
        } else {
            bindings.append(entry)
        }
    }

    /// Convenience registration overload.
    public func register(
        id: String,
        title: String,
        category: String = "General",
        chord: KeyChord,
        scope: String = "global",
        priority: Int = 0,
        allowDuringTextEditing: Bool? = nil,
        allowRepeat: Bool = false,
        isEnabled: (() -> Bool)? = nil,
        action: @escaping () -> Void
    ) {
        let desc = ShortcutDescriptor(
            id: id,
            title: title,
            category: category,
            chord: chord,
            scope: scope,
            priority: priority,
            allowDuringTextEditing: allowDuringTextEditing,
            allowRepeat: allowRepeat
        )
        register(desc, isEnabled: isEnabled, action: action)
    }

    public func unregister(id: String) {
        bindings.removeAll { $0.descriptor.id == id }
    }

    public func unregister(scope: String) {
        bindings.removeAll { $0.descriptor.scope == scope }
    }

    public func removeAll() {
        bindings.removeAll(keepingCapacity: true)
    }

    /// Returns descriptors for Command Palettes / cheatsheets. When `activeScopes` is provided,
    /// walks scopes in precedence order and deduplicates chords shadowed by higher-precedence scopes.
    public func descriptors(activeScopes: [String]? = nil) -> [ShortcutDescriptor] {
        guard let scopes = activeScopes else {
            return bindings.map(\.descriptor)
        }
        var seenChords = Set<KeyChord>()
        var result: [ShortcutDescriptor] = []
        for scope in scopes {
            let scopeBindings = bindings
                .filter { $0.descriptor.scope == scope && ($0.isEnabled?() ?? true) }
                .sorted { $0.descriptor.priority > $1.descriptor.priority }
            for b in scopeBindings {
                if seenChords.insert(b.descriptor.chord).inserted {
                    result.append(b.descriptor)
                }
            }
        }
        return result
    }

    /// Detects duplicate key chords registered inside the same `scope`.
    public func conflicts(inScope scope: String = "global") -> [(chord: KeyChord, ids: [String])] {
        var byChord: [KeyChord: [String]] = [:]
        for b in bindings where b.descriptor.scope == scope {
            byChord[b.descriptor.chord, default: []].append(b.descriptor.id)
        }
        return byChord
            .filter { $0.value.count > 1 }
            .map { (chord: $0.key, ids: $0.value) }
    }

    /// Returns the winning enabled shortcut descriptor for `event` without invoking its action.
    public func matchingDescriptor(
        _ event: KeyEvent,
        activeScopes: [String] = ["global"],
        isEditingText: Bool = false
    ) -> ShortcutDescriptor? {
        for scope in activeScopes {
            var bestBinding: Binding?
            for b in bindings where b.descriptor.scope == scope {
                let d = b.descriptor
                if event.isRepeat && !d.allowRepeat { continue }
                if isEditingText && !d.allowDuringTextEditing { continue }
                if let pred = b.isEnabled, !pred() { continue }
                guard d.chord.matches(event) else { continue }
                if let currentBest = bestBinding {
                    if d.priority > currentBest.descriptor.priority {
                        bestBinding = b
                    }
                } else {
                    bestBinding = b
                }
            }
            if let winner = bestBinding {
                return winner.descriptor
            }
        }
        return nil
    }

    /// Dispatches `event` across `activeScopes` (ordered highest-to-lowest precedence, e.g. `["modal", "global"]`).
    /// Returns the executed shortcut `id`, or `nil` if no matching enabled shortcut applied.
    @discardableResult
    public func dispatch(
        _ event: KeyEvent,
        activeScopes: [String] = ["global"],
        isEditingText: Bool = false
    ) -> String? {
        for scope in activeScopes {
            var bestBinding: Binding?
            for b in bindings where b.descriptor.scope == scope {
                let d = b.descriptor
                if event.isRepeat && !d.allowRepeat { continue }
                if isEditingText && !d.allowDuringTextEditing { continue }
                if let pred = b.isEnabled, !pred() { continue }
                guard d.chord.matches(event) else { continue }
                if let currentBest = bestBinding {
                    if d.priority > currentBest.descriptor.priority {
                        bestBinding = b
                    }
                } else {
                    bestBinding = b
                }
            }
            if let winner = bestBinding {
                winner.action()
                return winner.descriptor.id
            }
        }
        return nil
    }
}
