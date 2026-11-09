import Foundation

/// 词典 mode, like Dictionary.app: typing anywhere starts a search.
public enum TypeToSearch {
    /// Key codes never redirected: Return, Tab, Space, Delete, Esc, Enter, arrows, Home/End/PgUp/PgDn, F-keys.
    static let reserved: Set<UInt16> = [36, 48, 49, 51, 53, 76, 117, 115, 119, 116, 121, 123, 124, 125, 126,
                                        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113]

    /// Whether a keyDown should move focus to the search field and be typed there.
    /// - Parameters:
    ///   - command/control/option: modifier state (⌥ alone is allowed: it types characters like é).
    ///   - textFocused: a text view or field already has the keyboard.
    public static func shouldRedirect(characters: String?, keyCode: UInt16, command: Bool, control: Bool,
                                      lookupMode: Bool, textFocused: Bool) -> Bool {
        guard lookupMode, !textFocused, !command, !control, !reserved.contains(keyCode) else { return false }
        guard let c = characters, let u = c.unicodeScalars.first, c.unicodeScalars.count == 1 else { return false }
        // Function-key range (arrows etc. arrive as private-use scalars) and control characters.
        if (0xF700...0xF8FF).contains(u.value) || CharacterSet.controlCharacters.contains(u) { return false }
        if CharacterSet.whitespacesAndNewlines.contains(u) { return false }
        return true
    }

    /// Clipboard text that is a passage to read rather than a term to look up: more than 3 words,
    /// more than one non-empty line, or a run of 8+ CJK characters (Chinese has no spaces).
    public static func isPassage(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.split(whereSeparator: \.isNewline).filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).count > 1 { return true }
        if t.split(whereSeparator: { $0.isWhitespace }).count > 3 { return true }
        return t.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }.count >= 8
    }

    /// Clipboard text for a ⌘V lookup: one line (runs of whitespace/newlines → one space), trimmed,
    /// capped at 100 characters; nil when nothing is left.
    public static func pasteQuery(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let t = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !t.isEmpty else { return nil }
        return String(t.prefix(100))
    }

    /// What ⌘V should do on the 词典 page. Always replace the old query (Dictionary.app), never append.
    public enum LookupPaste: Equatable {
        case lookup(String)
        case reading(String)
        case none
    }

    public static func lookupPaste(from raw: String?) -> LookupPaste {
        if isPassage(raw), let raw { return .reading(raw) }
        if let t = pasteQuery(raw) { return .lookup(t) }
        return .none
    }
}
