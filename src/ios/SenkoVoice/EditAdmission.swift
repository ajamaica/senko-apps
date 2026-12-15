import Foundation

/// Decides whether a hand-made edit span looks like an ASR mistake worth
/// learning (homophone, digit form, acronym, Latin sound-alike) or an ordinary
/// rewrite. Voice spec §10.11. Pure; reason tags carry no user text.
enum CorrectionAdmission {
    enum Config {
        /// Minimum phonetic-key similarity for a homophone.
        static let phoneticSimilarity = 0.6
        /// Largest share of the sentence an edit may touch.
        static let maxEditLocality = 0.6
        /// Longest span, in characters, that counts as a term. A term may be the whole
        /// sentence (a word typed alone and then fixed), so the locality guard skips it
        /// and the sound checks decide. Counted in Characters; Android counts UTF-16
        /// units, which only differs outside the Basic Multilingual Plane.
        static let maxTermLength = 6
        /// The shorter key must be below this fraction of the longer one for an acronym.
        static let maxAcronymLengthFraction = 0.9
        /// Minimum consonant-skeleton similarity for Latin sound-alikes.
        static let latinSkeletonSimilarity = 0.30
    }

    enum Verdict: Equatable, Sendable {
        case homophone(similarity: Double)
        case digitNormalization
        case acronym
        case latinPhonetic
        case reword(similarity: Double)
        case reorder
        case tooGlobal(locality: Double)

        var isAdmitted: Bool {
            switch self {
            case .homophone, .digitNormalization, .acronym, .latinPhonetic: return true
            case .reword, .reorder, .tooGlobal: return false
            }
        }

        /// Privacy-safe tag for logs and debug tooling.
        var reason: String {
            switch self {
            case .homophone(let s): return "homophone(sim=\(Self.fixed(s)))"
            case .digitNormalization: return "digit_norm"
            case .acronym: return "acronym"
            case .latinPhonetic: return "latin_phonetic"
            case .reword(let s): return "reword(sim=\(Self.fixed(s)))"
            case .reorder: return "reorder"
            case .tooGlobal(let l): return "too_global(loc=\(Self.fixed(l)))"
            }
        }

        private static func fixed(_ value: Double) -> String { String(format: "%.2f", value) }
    }

    /// Judges one edit span. `sentenceLength` is the length of the sentence the
    /// span came from; 0 treats the span as covering the whole sentence.
    static func judge(from rawFrom: String, to rawTo: String,
                      normalizer: any PhoneticNormalizer, sentenceLength: Int) -> Verdict {
        let from = rawFrom.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = rawTo.trimmingCharacters(in: .whitespacesAndNewlines)

        let spanLength = max(from.count, to.count)
        if spanLength > Config.maxTermLength {
            let locality = sentenceLength > 0 ? Double(spanLength) / Double(sentenceLength) : 1
            if locality > Config.maxEditLocality { return .tooGlobal(locality: locality) }
        }

        if isPureReorder(from, to) { return .reorder }

        let fromKey = normalizer.normalize(from)
        let toKey = normalizer.normalize(to)
        let similarity = PinyinNormalizer.similarity(fromKey, toKey)
        if !fromKey.isEmpty && similarity >= Config.phoneticSimilarity {
            return .homophone(similarity: similarity)
        }

        if isDigitTermNormalization(from, to) { return .digitNormalization }

        if isAcronymRelated(fromKey, toKey) { return .acronym }

        if isLatinOrigin(from) && isLatinOrigin(to) && isLatinPhoneticSimilar(fromKey, toKey) {
            return .latinPhonetic
        }

        return .reword(similarity: similarity)
    }

    /// Same non-whitespace characters in a different order.
    static func isPureReorder(_ a: String, _ b: String) -> Bool {
        guard a != b else { return false }
        return characterBag(a) == characterBag(b)
    }

    /// One side spells a number with Chinese numerals, the other with ASCII digits.
    static func isDigitTermNormalization(_ a: String, _ b: String) -> Bool {
        func hasChineseNumeral(_ s: String) -> Bool { s.contains { VoiceLexicon.chineseNumerals.contains($0) } }
        func hasDigit(_ s: String) -> Bool { s.contains(where: VoiceLexicon.isASCIIDigit) }
        func oneWay(_ words: String, _ digits: String) -> Bool {
            hasChineseNumeral(words) && hasDigit(digits) && !hasChineseNumeral(digits)
        }
        return oneWay(a, b) || oneWay(b, a)
    }

    /// The shorter key is clearly shorter and appears, in order, inside the longer one
    /// (e.g. "ms" inside "mediaserver").
    static func isAcronymRelated(_ a: String, _ b: String) -> Bool {
        let (short, long) = a.count <= b.count ? (Array(a), Array(b)) : (Array(b), Array(a))
        guard !short.isEmpty, short.count < long.count else { return false }
        guard Double(short.count) / Double(long.count) < Config.maxAcronymLengthFraction else { return false }
        var index = long.startIndex
        for ch in short {
            guard let found = long[index...].firstIndex(of: ch) else { return false }
            index = long.index(after: found)
        }
        return true
    }

    /// Written in Latin script: ASCII letters, digits, whitespace and `-_.` only,
    /// with at least one letter.
    static func isLatinOrigin(_ s: String) -> Bool {
        var sawLetter = false
        for ch in s {
            if VoiceLexicon.isASCIILetter(ch) {
                sawLetter = true
            } else if VoiceLexicon.isASCIIDigit(ch) || ch.isWhitespace || ch == "-" || ch == "_" || ch == "." {
                continue
            } else {
                return false
            }
        }
        return sawLetter
    }

    /// Latin keys that sound alike: the same number of vowel groups, and consonant
    /// skeletons that share a consonant in one position and are close enough.
    static func isLatinPhoneticSimilar(_ a: String, _ b: String) -> Bool {
        let lhs = a.lowercased(), rhs = b.lowercased()
        let groups = vowelGroupCount(lhs)
        guard groups > 0, groups == vowelGroupCount(rhs) else { return false }
        let skeletonA = Array(lhs.filter { !isVowel($0) })
        let skeletonB = Array(rhs.filter { !isVowel($0) })
        guard !skeletonA.isEmpty, !skeletonB.isEmpty else { return false }
        let sharesPosition = zip(skeletonA, skeletonB).contains { $0 == $1 }
        guard sharesPosition else { return false }
        return PinyinNormalizer.similarity(String(skeletonA), String(skeletonB)) >= Config.latinSkeletonSimilarity
    }

    // MARK: - Private

    private static func characterBag(_ s: String) -> [Character: Int] {
        var bag: [Character: Int] = [:]
        for ch in s where !ch.isWhitespace { bag[ch, default: 0] += 1 }
        return bag
    }

    private static func isVowel(_ c: Character) -> Bool { "aeiou".contains(c) }

    private static func vowelGroupCount(_ s: String) -> Int {
        var count = 0
        var inGroup = false
        for ch in s {
            if isVowel(ch) {
                if !inGroup { count += 1 }
                inGroup = true
            } else {
                inGroup = false
            }
        }
        return count
    }
}
