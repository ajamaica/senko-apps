import Foundation

/// Display width (1 or 2 cells) of one Unicode scalar.
///
/// The parser prints scalar by scalar, so combining marks, variation
/// selectors and ZWJ are width 1 here: each takes its own cell.
enum TerminalCharacterWidth {
    static func of(_ scalar: Unicode.Scalar) -> Int {
        let v = scalar.value
        if v < 0x1100 { return 1 }
        if isInWideTable(v) { return 2 }
        if v < 0x10000 && isWideSymbol(scalar) { return 2 }
        return 1
    }

    /// East Asian Wide and Fullwidth blocks, the emoji and pictograph planes
    /// U+1F000–U+1FAFF, and tag characters. Sorted, non-overlapping.
    private static let wideRanges: [ClosedRange<UInt32>] = [
        0x1100...0x115F,   // Hangul Jamo initial consonants
        0x2E80...0x303E,   // CJK radicals, Kangxi, ideographic description, CJK symbols
        0x3041...0x33FF,   // Hiragana, Katakana, Bopomofo, compatibility Jamo, CJK compatibility
        0x3400...0x4DBF,   // CJK extension A
        0x4E00...0x9FFF,   // CJK unified ideographs
        0xA000...0xA4CF,   // Yi
        0xA960...0xA97F,   // Hangul Jamo extended A
        0xAC00...0xD7A3,   // Hangul syllables
        0xF900...0xFAFF,   // CJK compatibility ideographs
        0xFE10...0xFE19,   // vertical forms
        0xFE30...0xFE6F,   // CJK compatibility forms, small form variants
        0xFF00...0xFF60,   // fullwidth forms
        0xFFE0...0xFFE6,   // fullwidth signs
        0x16FE0...0x18CFF, // Tangut and ideographic symbols
        0x1B000...0x1B2FF, // Kana supplement and extensions, Nushu
        0x1F000...0x1FAFF, // mahjong, cards, enclosed, emoji and pictographs
        0x20000...0x2FFFD, // CJK extensions B–F
        0x30000...0x3FFFD, // CJK extension G and later
        0xE0020...0xE007F, // tag characters
    ]

    private static func isInWideTable(_ v: UInt32) -> Bool {
        var low = 0
        var high = wideRanges.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let range = wideRanges[mid]
            if v < range.lowerBound {
                high = mid - 1
            } else if v > range.upperBound {
                low = mid + 1
            } else {
                return true
            }
        }
        return false
    }

    /// BMP symbols drawn as emoji: anything with default emoji presentation
    /// (⌚ ☕ ⚡ ✅ ✨ ⭐ …), plus emoji-capable symbols and dingbats in
    /// U+2600–U+27BF (☀ ❤ …), which terminals commonly show two cells wide.
    private static func isWideSymbol(_ scalar: Unicode.Scalar) -> Bool {
        let props = scalar.properties
        if props.isEmojiPresentation { return true }
        return (0x2600...0x27BF).contains(scalar.value) && props.isEmoji
    }
}
