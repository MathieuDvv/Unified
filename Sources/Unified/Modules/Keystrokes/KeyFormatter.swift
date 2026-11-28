import AppKit

/// Turns key presses into bubble text, following Inputter's rules:
/// - Shortcuts (⌃, ⌥ or ⌘ held): modifier names joined with " + ", in the
///   order Control, Option, Shift, Command, e.g. "Shift ⇧ + Command ⌘ + K".
///   Single letters are uppercased.
/// - Special keys (Return, Esc, Backspace, arrows...) replace the bubble
///   with their label instead of piling up.
/// - Anything else is typed text and accumulates.
enum KeyFormatter {
    enum Output: Equatable {
        /// Replace the bubble with this (shortcut or special key).
        case replace(String)
        /// Append to the typed text.
        case type(String)
        /// Nothing worth showing (e.g. a lone function key with no label).
        case ignore
    }

    static func format(keyCode: UInt16, characters: String, charactersIgnoringModifiers: String,
                       modifiers: NSEvent.ModifierFlags) -> Output {
        // ⌥ and ⇧ alone type characters (é, @, A…), so they only make a
        // shortcut together with a special key (⇧⇥, ⌥←).
        let isShortcut = modifiers.contains(.command) || modifiers.contains(.control)
            || (!modifiers.isDisjoint(with: [.option, .shift]) && special[keyCode] != nil)

        if isShortcut {
            guard let key = keyLabel(keyCode: keyCode, characters: charactersIgnoringModifiers) else { return .ignore }
            var parts: [String] = []
            if modifiers.contains(.control) { parts.append("Control ⌃") }
            if modifiers.contains(.option) { parts.append("Option ⌥") }
            if modifiers.contains(.shift) { parts.append("Shift ⇧") }
            if modifiers.contains(.command) { parts.append("Command ⌘") }
            return .replace((parts + [key]).joined(separator: " + "))
        }
        if let label = special[keyCode] { return .replace(label) }
        let typed = characters.filter { !isPrivateUse($0) && !$0.isNewline }
        return typed.isEmpty ? .ignore : .type(typed)
    }

    /// Label for the non-modifier key of a shortcut.
    private static func keyLabel(keyCode: UInt16, characters: String) -> String? {
        if keyCode == 49 { return "Space ␣" }
        if let label = special[keyCode] { return label }
        if let fn = functionKeys[keyCode] { return fn }
        let chars = characters.filter { !isPrivateUse($0) }
        guard !chars.isEmpty else { return nil }
        return chars.count == 1 && chars.first!.isLetter ? chars.uppercased() : chars
    }

    /// Keys that show as a label on their own.
    private static let special: [UInt16: String] = [
        36: "Return ⏎", 76: "Return ⏎", 53: "Esc ⎋", 51: "Backspace ⌫", 117: "Delete ⌦", 48: "Tab ⇥",
        126: "Up ↑", 125: "Down ↓", 123: "Left ←", 124: "Right →",
    ]

    private static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    /// AppKit encodes arrows, F-keys etc. as private-use characters.
    private static func isPrivateUse(_ c: Character) -> Bool {
        c.unicodeScalars.contains { (0xE000...0xF8FF).contains($0.value) }
    }
}
