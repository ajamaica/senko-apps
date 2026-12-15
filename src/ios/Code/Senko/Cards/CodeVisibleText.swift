import SwiftUI

/// Text from a command or a path, shown so that what the person reads is what runs. The characters drawn as typed are
/// an allowlist, the same as the command classifier's (`code/engine/src/visible.rs`): printable ASCII, line breaks,
/// letters and digits (Alphabetic, or a number category), and combining marks directly after one of those or after
/// another such mark, except the characters that draw as blank space (U+115F, U+1160, U+3164, U+FFA0, U+2800) and the
/// marks that draw nothing (variation selectors, the grapheme joiner, Mongolian free variation selectors, Khmer's
/// invisible vowels). Everything else (controls, bidi marks and isolates, zero-width and format characters, every space
/// but U+0020, symbols, emoji, private-use and unassigned code points) is drawn as an escape like `\u{202E}`, and a
/// command holding one always asks. `\r` and tabs show as `\r` and `\t`, a line break as `↵` before the break, and
/// trailing spaces as `␠`; the markers aren't letters, so the text can't hold one unescaped. Drawn left to right
/// (`codeVisibleLTR`), escapes in ember. Android twin: code/senko/cards/CodeVisibleText.kt.
enum CodeVisibleText {
    private static let newline = "↵"
    private static let trailingSpace = "␠"

    /// One piece of the shown text: as typed, or an escape.
    struct Piece: Equatable {
        let text: String
        let escape: Bool
    }

    static func pieces(_ text: String) -> [Piece] {
        var out: [Piece] = []
        // The run being built, appended in place (linear in the text's length).
        var run = ""
        var runEscape = false
        func add(_ s: String, _ escape: Bool) {
            if escape != runEscape, !run.isEmpty {
                out.append(Piece(text: run, escape: runEscape))
                run = ""
            }
            runEscape = escape
            run += s
        }

        let lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in lines.enumerated() {
            let scalars = Array(line)
            // Trailing ASCII spaces of the line.
            var end = scalars.count
            while end > 0, scalars[end - 1] == " " { end -= 1 }
            var base = false
            for scalar in scalars[..<end] {
                if let escape = escape(scalar, base: &base) { add(escape, true) } else { add(String(scalar), false) }
            }
            if end < scalars.count { add(String(repeating: trailingSpace, count: scalars.count - end), true) }
            if index < lines.count - 1 {
                add(newline, true)
                add("\n", false)
            }
        }
        if !run.isEmpty { out.append(Piece(text: run, escape: runEscape)) }
        return out
    }

    /// The shown text, plain.
    static func plain(_ text: String) -> String { pieces(text).map(\.text).joined() }

    /// The shown text with escapes in ember. Each run of right-to-left letters is set apart by left-to-right marks, so
    /// the characters between such runs never reorder (`cat א > ב` is not drawn `cat ב < א`): drawn left to right,
    /// what shows is in the order that runs. The marks are only in what is drawn.
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString()
        for piece in pieces(text) {
            var part = AttributedString(piece.escape ? piece.text : isolatingRightToLeft(piece.text))
            if piece.escape { part.foregroundColor = SenkoColor.ember }
            result += part
        }
        return result
    }

    private static let leftToRightMark: Unicode.Scalar = "\u{200E}"

    /// `text` with a left-to-right mark before and after every run of right-to-left letters (and the marks attached to
    /// them).
    static func isolatingRightToLeft(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isRightToLeft) else { return text }
        var out = String.UnicodeScalarView()
        var inRun = false
        for scalar in text.unicodeScalars {
            let mark = [.nonspacingMark, .spacingMark, .enclosingMark].contains(scalar.properties.generalCategory)
            let rtl = isRightToLeft(scalar) || (inRun && mark)
            if rtl != inRun { out.append(leftToRightMark); inRun = rtl }
            out.append(scalar)
        }
        if inRun { out.append(leftToRightMark) }
        return String(out)
    }

    /// The right-to-left scripts' blocks: Hebrew, Arabic, Syriac, Thaana, NKo, Samaritan, Mandaic and their supplements,
    /// the Hebrew and Arabic presentation forms, and the historic right-to-left blocks of the supplementary planes.
    private static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }

    /// Whether `text` holds a character that shows as an escape (other than line breaks and tabs).
    static func hasHidden(_ text: String) -> Bool {
        var base = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\t" || scalar == "\r" { base = false; continue }
            if escape(scalar, base: &base) != nil { return true }
        }
        return false
    }

    /// The escape for `scalar`, or nil when it shows as typed. `base`: whether the scalar before is one a combining
    /// mark can attach to (updated).
    private static func escape(_ scalar: Unicode.Scalar, base: inout Bool) -> String? {
        switch scalar {
        case "\r": base = false; return "\\r"
        case "\t": base = false; return "\\t"
        default: break
        }
        if (0x20...0x7E).contains(scalar.value) {
            base = scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)
            return nil
        }
        let properties = scalar.properties
        let shown: Bool
        switch properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark:
            shown = base && !drawsNothing(scalar)
        case .decimalNumber, .letterNumber, .otherNumber:
            shown = true
            base = true
        default:
            shown = properties.isAlphabetic && !invisibleLetters.contains(scalar.value)
            if shown { base = true }
        }
        if shown { return nil }
        base = false
        return code(scalar)
    }

    /// Letters that draw as blank space, and the braille blank.
    private static let invisibleLetters: Set<UInt32> = [0x115F, 0x1160, 0x3164, 0xFFA0, 0x2800]

    /// Marks that draw nothing even when attached: variation selectors, the grapheme joiner, Mongolian free variation
    /// selectors, Khmer's invisible vowels.
    private static func drawsNothing(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xFE00...0xFE0F, 0xE0100...0xE01EF, 0x034F, 0x180B...0x180F, 0x17B4, 0x17B5: true
        default: false
        }
    }

    private static func code(_ scalar: Unicode.Scalar) -> String {
        "\\u{" + String(format: scalar.value > 0xFFFF ? "%05X" : "%04X", scalar.value) + "}"
    }
}

extension View {
    /// Command and path text reads left to right, whatever the app's language.
    func codeVisibleLTR() -> some View { environment(\.layoutDirection, .leftToRight) }
}
