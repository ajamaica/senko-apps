import Foundation

/// A command typed on the terminal's prompt for the user to review (a
/// `senko://open_terminal?init_command=…` link, or the command a tool sheet
/// shows). It is only ever typed, never run: the text is cut at its first line
/// break or control character (C0, DEL, C1, U+2028, U+2029), so nothing in it
/// can act as Return or start an escape sequence; format characters and
/// variation selectors are dropped; a tab and every other character that draws
/// as blank (other spaces, fillers, the braille blank, other default-ignorable
/// code points) is a space, every run of spaces is one, and the ends are
/// trimmed, so padding cannot push part of the command out of sight. At most `linkLimit` scalars for a link (what a screen shows) and
/// `inAppLimit` for the app's own callers, ending in "…" when cut. The user
/// presses Return.
enum TerminalPrefill {
    static let linkLimit = 256
    static let inAppLimit = 1_024

    /// How the confirmation shows a link's command: printable ASCII as it is,
    /// every other character as its code (`⟨U+00E9⟩`), so nothing in it can be
    /// blank, invisible, a look-alike or reorder the line.
    static func displayed(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            if (0x20...0x7E).contains(scalar.value) { out.unicodeScalars.append(scalar) } else { out += code(scalar) }
        }
        return out
    }

    /// Whether a command has anything outside printable ASCII.
    static func hasNonASCII(_ text: String) -> Bool { text.unicodeScalars.contains { !(0x20...0x7E).contains($0.value) } }

    static func code(_ scalar: Unicode.Scalar) -> String { String(format: "⟨U+%04X⟩", scalar.value) }

    /// A character that draws as nothing or as blank space: spaces other than
    /// U+0020, default-ignorable code points (fillers, joiners, variation
    /// selectors), format and control characters, line and paragraph
    /// separators, and the braille blank.
    static func isBlankOrInvisible(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        switch properties.generalCategory {
        case .format, .control, .lineSeparator, .paragraphSeparator: return true
        case .spaceSeparator: return scalar.value != 0x20
        default: return properties.isDefaultIgnorableCodePoint || properties.isVariationSelector || scalar.value == 0x2800
        }
    }

    /// The cleaned one-line command, or nil when nothing is left.
    static func clean(_ text: String?, limit: Int = linkLimit) -> String? {
        guard let text else { return nil }
        var kept = String.UnicodeScalarView()
        var space = false
        for scalar in text.unicodeScalars {
            let properties = scalar.properties
            if endsLine(scalar) && scalar != "\t" { break }
            // Format characters and variation selectors draw nothing: dropped.
            if properties.generalCategory == .format || properties.isVariationSelector { continue }
            // A tab and anything else that draws as blank is a space.
            if scalar == "\t" || scalar == " " || isBlankOrInvisible(scalar) {
                space = !kept.isEmpty
                continue
            }
            if space { kept.append(" ") }
            space = false
            kept.append(scalar)
        }
        guard !kept.isEmpty else { return nil }
        if kept.count > limit {
            kept = String.UnicodeScalarView(kept.prefix(limit - 1))
            kept.append("…")
        }
        return String(kept)
    }

    /// What the terminal sends for `text`: the cleaned line, inside paste
    /// brackets when the shell turned bracketed paste on. Never a terminator.
    static func input(_ text: String?, bracketedPaste: Bool) -> String? {
        guard let line = clean(text, limit: inAppLimit) else { return nil }
        return bracketedPaste ? "\u{1B}[200~" + line + "\u{1B}[201~" : line
    }

    private static func endsLine(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029: return true
        default: return false
        }
    }
}
