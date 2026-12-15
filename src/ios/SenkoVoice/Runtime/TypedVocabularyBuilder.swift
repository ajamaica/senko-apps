import Foundation

actor TypedVocabularyBuilder {
    static let shared = TypedVocabularyBuilder()
    private var building = false
    init() {}

    func buildIfNeeded(force: Bool = false) async {
        guard !building, let db = VoiceCorrectionDB.shared else { return }
        if !force, let value = await db.metaValue("vocab_last_build_time"), let time = Double(value),
           Date().timeIntervalSince1970 - time < 3600 { return }
        await build(force: force)
    }
    func build(force: Bool = false) async {
        guard !building, VoiceCorrectionCollectionConsent.collectionEnabled, let db = VoiceCorrectionDB.shared else { return }
        building = true
        defer { building = false }
        let stored = await db.metaValue("vocab_last_built_at")
        let cursor = force ? 0 : Double(stored ?? "") ?? 0
        let messages = await Self.fetchUserMessages(since: cursor)
        guard let normalizer = PhoneticNormalizerRegistry.normalizer(for: "zh") else { return }
        var newest = cursor
        var updates: [VoiceCorrectionDB.VocabularyUpdate] = []
        for message in messages {
            guard !Task.isCancelled, VoiceCorrectionCollectionConsent.collectionEnabled else { return }
            for (term, occurrences, tag) in VocabularyFilter.candidates(in: message.text) {
                guard case .accepted = VocabularyFilter.evaluate(term: term, posTag: tag) else { continue }
                let key = normalizer.normalize(term)
                guard !key.isEmpty else { continue }
                guard !Task.isCancelled, VoiceCorrectionCollectionConsent.collectionEnabled else { return }
                updates.append(.init(term: term, phoneticKey: key, locale: "zh", posTag: tag,
                    backgroundRank: BackgroundWordFrequency.shared.rank(of: term), occurrences: occurrences,
                    day: VoiceCorrectionDB.dayKey(from: message.timestamp)))
            }
            newest = max(newest, message.timestamp)
        }
        guard !Task.isCancelled, VoiceCorrectionCollectionConsent.collectionEnabled else { return }
        _ = await db.applyVocabularyBuild(updates, cursor: newest, builtAt: Date().timeIntervalSince1970) {
            VoiceCorrectionCollectionConsent.collectionEnabled
        }
    }
    struct SourceMessage { let text: String; let timestamp: Double }
    static func fetchUserMessages(since: Double) async -> [SourceMessage] {
        var result: [SourceMessage] = []
        for session in await ChatStore.shared.listSessions() {
            for message in await ChatStore.shared.loadMessages(sessionId: session.id) {
                guard message.role == .user, message.createdAt.timeIntervalSince1970 > since else { continue }
                let text = message.parts.compactMap { part -> String? in
                    if case .text(let text) = part { return text }; return nil
                }.joined()
                let cleaned = stripAttachmentMarkup(text).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { result.append(SourceMessage(text: cleaned, timestamp: message.createdAt.timeIntervalSince1970)) }
            }
        }
        return result.sorted { $0.timestamp < $1.timestamp }
    }
    static func stripAttachmentMarkup(_ raw: String) -> String {
        let raw = RawMessage.stripSystemReminders(raw)
        guard let start = raw.range(of: "<user-attached-files>"),
              let end = raw.range(of: "</user-attached-files>", range: start.upperBound..<raw.endIndex) else { return raw }
        var result = raw
        result.removeSubrange(start.lowerBound..<end.upperBound)
        return result
    }
}
