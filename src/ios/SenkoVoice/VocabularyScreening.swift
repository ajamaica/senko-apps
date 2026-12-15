import Foundation

/// The bundled list of common Chinese words (`zh_background_wordfreq.txt`).
/// A term on the list is everyday language; a term missing from it may be a
/// name, product or jargon worth learning. Voice spec §2.2, §10.9.
final class BackgroundWordFrequency: Sendable {
    static let shared = BackgroundWordFrequency()

    static let resourceName = "zh_background_wordfreq"

    /// Value of the file's `# version: N` line; 0 when the file is missing.
    let version: Int
    private let ranks: [String: Int]

    private convenience init() {
        let text = Self.bundledURL().flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        self.init(contents: text)
    }

    /// Parses the list format: `#` comments, `# version: N`, then `<term> <rank>` lines.
    init(contents: String) {
        var version = 0
        var ranks: [String: Int] = [:]
        for rawLine in contents.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if body.lowercased().hasPrefix("version:"),
                   let value = Int(body.dropFirst("version:".count).trimmingCharacters(in: .whitespaces)) {
                    version = value
                }
                continue
            }
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count == 2, let rank = Int(fields[1]) else { continue }
            let term = String(fields[0])
            if let existing = ranks[term], existing <= rank { continue }
            ranks[term] = rank
        }
        self.version = version
        self.ranks = ranks
    }

    /// Rank of `term` on the list (1 = most common), or nil when it is not listed.
    func rank(of term: String) -> Int? { ranks[term] }

    var count: Int { ranks.count }

    private static func bundledURL() -> URL? {
        let bundles = [Bundle(for: BackgroundWordFrequency.self), Bundle.main]
        for bundle in bundles {
            if let url = bundle.url(forResource: resourceName, withExtension: "txt") { return url }
        }
        return nil
    }
}

/// Screens words the user typed for the typed-vocabulary table. Voice spec §10.9.
enum VocabularyFilter {
    /// Score points behind an accepted term, as shown by the debug tooling.
    struct ScoreBreakdown: Equatable, Sendable {
        /// 2 when the term is off the background list or ranked beyond the threshold.
        let backgroundRank: Int
        /// 2 for proper-noun POS tags (person, place, organisation, other).
        let posTag: Int
        /// 1 when the term contains an ASCII letter or digit.
        let hasLatinOrDigit: Int
        /// 1 for terms of 2–6 characters.
        let lengthOk: Int

        var total: Int { backgroundRank + posTag + hasLatinOrDigit + lengthOk }
    }

    enum Verdict: Equatable, Sendable {
        case accepted(score: Int, breakdown: ScoreBreakdown)
        case rejected(reason: String)
    }

    static let minLength = 2
    static let maxLength = 12
    static let minScore = 2
    /// Background ranks above this count as uncommon.
    static let backgroundRankThreshold = 3000
    static let properNounTags: Set<String> = ["nr", "ns", "nz", "nt"]

    static func evaluate(term: String, posTag: String?) -> Verdict {
        evaluate(term: term, posTag: posTag, rank: { BackgroundWordFrequency.shared.rank(of: $0) })
    }

    static func evaluate(term: String, posTag: String?, rank: (String) -> Int?) -> Verdict {
        if isStopWord(term) { return .rejected(reason: "stopword_blacklist") }
        let length = term.count
        if length < minLength { return .rejected(reason: "too_short") }
        if length > maxLength { return .rejected(reason: "too_long") }
        if !hasLexicalContent(term) { return .rejected(reason: "no_lexical_content") }

        let backgroundRank = rank(term)
        let breakdown = ScoreBreakdown(
            backgroundRank: (backgroundRank.map { $0 > backgroundRankThreshold } ?? true) ? 2 : 0,
            posTag: posTag.map { properNounTags.contains($0) } == true ? 2 : 0,
            hasLatinOrDigit: term.contains(where: VoiceLexicon.isASCIIAlphanumeric) ? 1 : 0,
            lengthOk: (2...6).contains(length) ? 1 : 0)
        let score = breakdown.total
        guard score >= minScore else { return .rejected(reason: "low_score(\(score))") }
        return .accepted(score: score, breakdown: breakdown)
    }

    /// Distinct tokens of `text` with their occurrence counts and the last POS tag
    /// seen, in first-appearance order. Falls back to untagged segments when the
    /// tagger returns nothing (non-Chinese text).
    static func candidates(in text: String) -> [(String, Int, String?)] {
        let segmenter = TextSegmenter.shared
        var tokens: [(String, String?)] = segmenter.posTag(text).map { ($0.token, Optional($0.tag)) }
        if tokens.isEmpty { tokens = segmenter.segment(text).map { ($0, nil) } }

        var order: [String] = []
        var counts: [String: Int] = [:]
        var tags: [String: String?] = [:]
        for (raw, tag) in tokens {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { continue }
            if counts[token] == nil { order.append(token) }
            counts[token, default: 0] += 1
            tags.updateValue(tag, forKey: token)
        }
        return order.map { ($0, counts[$0] ?? 0, tags[$0] ?? nil) }
    }

    static func isStopWord(_ term: String) -> Bool {
        VoiceLexicon.chineseFunctionWords.contains(term)
            || VoiceLexicon.englishFunctionWords.contains(term.lowercased())
    }

    /// False when the term is only ASCII digits, punctuation and whitespace.
    static func hasLexicalContent(_ term: String) -> Bool {
        term.unicodeScalars.contains { scalar in
            let isDigit = scalar.isASCII && CharacterSet.decimalDigits.contains(scalar)
            return !(isDigit
                     || CharacterSet.punctuationCharacters.contains(scalar)
                     || CharacterSet.whitespacesAndNewlines.contains(scalar))
        }
    }
}
