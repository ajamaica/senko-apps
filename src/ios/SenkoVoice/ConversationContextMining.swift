import Foundation

/// Character budgets for the correction prompt. The debug tooling reads these.
enum CorrectionContextBudget {
    /// Everything mined from the conversation (digest + excerpts).
    static let messageContextTotal = 5000
    static let rareDigest = 200
    static let messageExcerpts = 4800
    /// Older messages contribute at most this much.
    static let perMessageExcerpt = 600
    /// The two newest messages contribute at most this much each.
    static let groundingExcerpt = 500
    /// Prompt block of learned confusion evidence lines.
    static let confusionBlock = 800
    /// Prompt block of typed-vocabulary terms.
    static let vocabBlock = 400

    /// How many of the newest messages are scanned.
    static let maxScannedMessages = 12
    /// Characters read from the start of each scanned message.
    static let maxScannedCharsPerMessage = 2000
    /// The newest messages taken as grounding (leading sentences, not just rare ones).
    static let groundingMessageCount = 2
    /// Excerpt collection stops once the remaining budget is this small.
    static let minimumExcerptRemainder = 80
}

/// One chat turn handed to the context builder.
struct CorrectionSourceMessage: Equatable, Sendable {
    enum Role: String, Sendable {
        case user
        case assistant

        /// Label shown to the correction model.
        var label: String {
            switch self {
            case .user: return "用户"
            case .assistant: return "AI"
            }
        }
    }

    let role: Role
    let text: String

    init(role: Role, text: String) {
        self.role = role
        self.text = text
    }
}

/// Conversation evidence for a correction run. Voice spec §10.8.
struct ConversationContext: Equatable, Sendable {
    /// A digest term, with how it scored.
    struct MinedTerm: Equatable, Sendable {
        let term: String
        let score: Int
        /// Occurrences in the scanned messages.
        let count: Int
        /// Background-list rank, nil when the term is not listed.
        let backgroundRank: Int?
    }

    /// One excerpt line and where it came from.
    struct MinedExcerpt: Equatable, Sendable {
        /// `user` or `assistant`.
        let role: String
        /// 0 is the newest message.
        let newestIndex: Int
        /// "grounding" for the newest messages (leading sentences), "rare" otherwise.
        let kind: String
        let text: String
        var chars: Int { text.count }
    }

    /// What the builder looked at. Diagnostic only: ignored by `==` and `isEmpty`.
    struct Mining: Equatable, Sendable {
        var scannedMessageCount = 0
        var digestScores: [MinedTerm] = []
        var excerpts: [MinedExcerpt] = []
        var buildMs = 0
    }

    /// Legacy two-field context.
    var lastUserMessage: String?
    var lastAgentReply: String?
    /// Rare terms from the conversation, joined by an ideographic comma.
    var rareTermsDigest: String?
    /// Excerpt lines, oldest first.
    var recentExcerpts: [String]
    var mining: Mining

    init(lastUserMessage: String? = nil,
         lastAgentReply: String? = nil,
         rareTermsDigest: String? = nil,
         recentExcerpts: [String] = [],
         mining: Mining = Mining()) {
        self.lastUserMessage = lastUserMessage
        self.lastAgentReply = lastAgentReply
        self.rareTermsDigest = rareTermsDigest
        self.recentExcerpts = recentExcerpts
        self.mining = mining
    }

    static let empty = ConversationContext()

    var isEmpty: Bool {
        Self.blank(lastUserMessage) && Self.blank(lastAgentReply) && Self.blank(rareTermsDigest)
            && recentExcerpts.isEmpty
    }

    static func == (lhs: ConversationContext, rhs: ConversationContext) -> Bool {
        lhs.lastUserMessage == rhs.lastUserMessage
            && lhs.lastAgentReply == rhs.lastAgentReply
            && lhs.rareTermsDigest == rhs.rareTermsDigest
            && lhs.recentExcerpts == rhs.recentExcerpts
    }

    private static func blank(_ s: String?) -> Bool { s?.isEmpty ?? true }
}

/// Scores how unusual a segmented term is (0–100). High scores mark names,
/// identifiers and rare words worth showing to the correction model.
enum RareContentScorer {
    /// Terms at or above this go into the rare-term digest.
    static let digestThreshold = 40
    /// A sentence holding a term at or above this is worth quoting from an older message.
    static let strongThreshold = 60
    static let maxTermLength = 24

    static func score(term rawTerm: String, rank: (String) -> Int?) -> Int {
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.count <= maxTermLength else { return 0 }
        let chars = Array(term)
        let cjk = chars.filter(VoiceLexicon.isCJK)
        guard !cjk.isEmpty || chars.contains(where: { $0.isLetter }) else { return 0 }
        if rank(term) != nil { return 0 }

        let asciiLetters = chars.filter(VoiceLexicon.isASCIILetter)
        if !asciiLetters.isEmpty {
            if !cjk.isEmpty { return 90 }
            if chars.contains(where: VoiceLexicon.isASCIIDigit) { return 90 }
            if looksLikeIdentifier(chars, letters: asciiLetters) { return 90 }
            return 20
        }

        guard !cjk.isEmpty else { return 0 }
        if cjk.count == 1 {
            return VoiceLexicon.commonHanzi.contains(cjk[0]) ? 0 : 75
        }
        let rare = cjk.filter { !VoiceLexicon.commonHanzi.contains($0) }.count
        return 40 + Int((50 * Double(rare) / Double(cjk.count)).rounded())
    }

    /// camelCase / interior capitals, ALL CAPS, or joined with `-_./`.
    private static func looksLikeIdentifier(_ chars: [Character], letters: [Character]) -> Bool {
        if chars.dropFirst().contains(where: VoiceLexicon.isASCIIUppercase) { return true }
        if letters.count >= 2 && letters.allSatisfy(VoiceLexicon.isASCIIUppercase) { return true }
        return chars.contains { "-_./".contains($0) }
    }
}

/// Builds the conversation context for a correction run: a digest of rare terms
/// and budgeted excerpts from the newest messages. Voice spec §10.8.
enum CorrectionContextBuilder {
    typealias RankProvider = (String) -> Int?

    /// `messages` are in chat order (oldest first).
    static func build(messages: [CorrectionSourceMessage],
                      rankProvider: RankProvider = { BackgroundWordFrequency.shared.rank(of: $0) }) -> ConversationContext {
        let started = Date()
        let newestFirst = Array(messages.reversed().prefix(CorrectionContextBudget.maxScannedMessages))
        guard !newestFirst.isEmpty else { return .empty }

        var termsByKey: [String: TermTally] = [:]
        var termOrder: [String] = []
        var scanned: [ScannedMessage] = []

        for message in newestFirst {
            let text = String(message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(CorrectionContextBudget.maxScannedCharsPerMessage))
            var sentences: [ScannedSentence] = []
            if !text.isEmpty {
                for sentence in SentenceSplitter.split(text) {
                    var strongest = 0
                    for token in TextSegmenter.shared.segment(sentence) {
                        let display = token.trimmingCharacters(in: .whitespacesAndNewlines)
                        let score = RareContentScorer.score(term: display, rank: rankProvider)
                        guard score >= RareContentScorer.digestThreshold else { continue }
                        strongest = max(strongest, score)
                        let key = display.lowercased()
                        if var tally = termsByKey[key] {
                            tally.score = max(tally.score, score)
                            tally.count += 1
                            termsByKey[key] = tally
                        } else {
                            termsByKey[key] = TermTally(display: display, score: score, count: 1)
                            termOrder.append(key)
                        }
                    }
                    let strong = strongest >= RareContentScorer.strongThreshold ? strongest : 0
                    sentences.append(ScannedSentence(text: sentence, strongScore: strong))
                }
            }
            scanned.append(ScannedMessage(role: message.role, sentences: sentences))
        }

        let (digest, digestTerms) = makeDigest(termOrder.compactMap { termsByKey[$0] }, rank: rankProvider)
        let excerpts = makeExcerpts(scanned)

        return ConversationContext(
            rareTermsDigest: digest,
            recentExcerpts: excerpts.reversed().map(\.text),
            mining: .init(scannedMessageCount: newestFirst.count,
                          digestScores: digestTerms,
                          excerpts: excerpts.reversed(),
                          buildMs: elapsedMilliseconds(since: started)))
    }

    // MARK: - Private

    private struct TermTally {
        let display: String
        var score: Int
        var count: Int
    }

    private struct ScannedSentence {
        let text: String
        let strongScore: Int
    }

    private struct ScannedMessage {
        let role: CorrectionSourceMessage.Role
        let sentences: [ScannedSentence]
    }

    private static let digestSeparator = "、"

    /// Whole milliseconds since `start`, clamped so a clock change can neither
    /// go negative nor overflow the Int conversion.
    private static func elapsedMilliseconds(since start: Date) -> Int {
        let ms = Date().timeIntervalSince(start) * 1000
        guard ms.isFinite, ms > 0 else { return 0 }
        return ms < Double(Int.max) ? Int(ms) : Int.max
    }

    private static func makeDigest(_ tallies: [TermTally],
                                   rank: RankProvider) -> (String?, [ConversationContext.MinedTerm]) {
        let ranked = tallies.enumerated().sorted { lhs, rhs in
            let a = lhs.element, b = rhs.element
            if a.score != b.score { return a.score > b.score }
            if a.count != b.count { return a.count > b.count }
            if a.display.count != b.display.count { return a.display.count > b.display.count }
            return lhs.offset < rhs.offset
        }.map(\.element)

        var picked: [TermTally] = []
        var used = 0
        for tally in ranked {
            let cost = tally.display.count + (picked.isEmpty ? 0 : digestSeparator.count)
            guard used + cost <= CorrectionContextBudget.rareDigest else { continue }
            picked.append(tally)
            used += cost
        }
        guard !picked.isEmpty else { return (nil, []) }
        let terms = picked.map { ConversationContext.MinedTerm(term: $0.display, score: $0.score, count: $0.count,
                                         backgroundRank: rank($0.display)) }
        return (picked.map(\.display).joined(separator: digestSeparator), terms)
    }

    /// Excerpts newest first; the caller reverses them for rendering.
    private static func makeExcerpts(_ messages: [ScannedMessage]) -> [ConversationContext.MinedExcerpt] {
        var remaining = CorrectionContextBudget.messageExcerpts
        var excerpts: [ConversationContext.MinedExcerpt] = []

        for (index, message) in messages.enumerated() {
            guard remaining > CorrectionContextBudget.minimumExcerptRemainder else { break }
            let grounding = index < CorrectionContextBudget.groundingMessageCount
            let header = "【\(message.role.label)·\(positionLabel(index))】"
            let messageCap = grounding ? CorrectionContextBudget.groundingExcerpt : CorrectionContextBudget.perMessageExcerpt
            let cap = min(messageCap, remaining - header.count)
            guard cap > 0 else { break }

            let eligible = grounding ? message.sentences : message.sentences.filter { $0.strongScore > 0 }
            var body = ""
            for sentence in eligible {
                if body.count + sentence.text.count <= cap {
                    body += sentence.text
                } else {
                    if body.isEmpty { body = String(sentence.text.prefix(cap - 1)) + "…" }
                    break
                }
            }
            guard !body.isEmpty else { continue }

            let line = header + body
            remaining -= line.count
            excerpts.append(.init(role: message.role.rawValue, newestIndex: index,
                                  kind: grounding ? "grounding" : "rare", text: line))
        }
        return excerpts
    }

    private static func positionLabel(_ newestIndex: Int) -> String {
        newestIndex == 0 ? "最新" : "前\(newestIndex)条"
    }
}
