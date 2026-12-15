import Foundation

/// Turns a written term into a phonetic key, so that words that sound alike
/// (ASR homophone mistakes) compare equal or close. Voice spec §10.1.
protocol PhoneticNormalizer: Sendable {
    /// Base language this normalizer serves (lowercased, e.g. "zh").
    var locale: String { get }
    /// Phonetic key for `text`; "" when there is nothing to key.
    func normalize(_ text: String) -> String
}

/// Mandarin keys: toneless pinyin with every space removed. Latin letters and
/// digits pass through lowercased, so mixed text such as "iPhone手机" keys to
/// "iphoneshouji".
final class PinyinNormalizer: PhoneticNormalizer {
    static let shared = PinyinNormalizer()

    let locale = "zh"

    private init() {}

    func normalize(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let latin = trimmed.applyingTransform(.mandarinToLatin, reverse: false) ?? trimmed
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        return String(plain.lowercased().filter { !($0 == " " || $0 == "\t" || $0.isNewline) })
    }

    /// 1 for identical keys, 0 when exactly one side is empty, otherwise
    /// 1 − edit distance / longer length (in characters).
    static func similarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty && b.isEmpty { return 1 }
        if a.isEmpty || b.isEmpty { return 0 }
        if a == b { return 1 }
        let lhs = Array(a), rhs = Array(b)
        let longest = max(lhs.count, rhs.count)
        return 1 - Double(levenshtein(lhs, rhs)) / Double(longest)
    }

    /// Edit distance (insert, delete, substitute; each costs 1).
    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        // A shared prefix or suffix never changes the distance; dropping it keeps
        // small edits inside long texts cheap (the table below is O(n·m) time).
        var start = 0
        while start < a.count, start < b.count, a[start] == b[start] { start += 1 }
        var tail = 0
        while tail < a.count - start, tail < b.count - start,
              a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        if start > 0 || tail > 0 {
            return levenshteinTable(Array(a[start..<(a.count - tail)]), Array(b[start..<(b.count - tail)]))
        }
        return levenshteinTable(a, b)
    }

    private static func levenshteinTable(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let above = row[j]
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                row[j] = min(above + 1, row[j - 1] + 1, diagonal + cost)
                diagonal = above
            }
        }
        return row[b.count]
    }
}

/// Picks the phonetic normalizer for a recognizer locale. Only Chinese has one;
/// callers must degrade gracefully on nil.
enum PhoneticNormalizerRegistry {
    /// Lowercased base language: "zh-Hans-CN" and "ZH_tw" both give "zh".
    static func normalizedLocaleKey(_ locale: String) -> String {
        let lowered = locale.lowercased()
        let base = lowered.split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        return base.map(String.init) ?? ""
    }

    static func normalizer(for locale: String) -> (any PhoneticNormalizer)? {
        switch normalizedLocaleKey(locale) {
        case PinyinNormalizer.shared.locale: return PinyinNormalizer.shared
        default: return nil
        }
    }
}
