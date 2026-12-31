import Foundation

public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let shift   = KeyModifiers(rawValue: 1 << 0)
    public static let control = KeyModifiers(rawValue: 1 << 1)
    public static let option  = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)
}

public struct KeyEvent: Equatable, Sendable {
    public let keyCode: UInt16
    public let characters: String
    public let charactersIgnoringModifiers: String
    public let modifiers: KeyModifiers
    public let isRepeat: Bool

    public init(
        keyCode: UInt16,
        characters: String = "",
        charactersIgnoringModifiers: String = "",
        modifiers: KeyModifiers = [],
        isRepeat: Bool = false
    ) {
        self.keyCode = keyCode
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }
}
