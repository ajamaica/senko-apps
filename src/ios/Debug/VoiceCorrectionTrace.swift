#if DEBUG
import Foundation

actor VoiceCorrectionTrace {
    static let shared = VoiceCorrectionTrace()
    struct ScoredTerm: Sendable {
        let term: String
        let score: Int
        let count: Int?
        let backgroundRank: Int?
    }

    struct CandidateInfo: Sendable {
        let token: String
        let phoneticKey: String
        let term: String
        let source: String
        let confidence: Double
        let fusedScore: Double
        let evidence: String
    }

    struct MessageExcerpt: Sendable {
        let role: String
        let newestIndex: Int
        let kind: String
        let text: String
        let chars: Int
    }

    struct Entry: Sendable {
        let id: Int
        let at: Date
        let trigger: String
        let locale: String
        let transcript: String
        let segmentedTokens: [String]
        let phoneticKeys: [String]
        let candidates: [CandidateInfo]
        let retrievalMs: Int
        let retrievalCacheHit: Bool
        let scannedMessageCount: Int
        let digestTerms: [ScoredTerm]
        let digestChars: Int
        let excerpts: [MessageExcerpt]
        let excerptChars: Int
        let contextBuildMs: Int
        let promptVocabTerms: [String]
        let promptConfusionLines: [String]
        let blockChars: [String: Int]
        let prompt: String
        var corrected: String? = nil
        var changed: Bool? = nil
        var appliedPairs: [[String: String]]? = nil
        var rejectedReason: String? = nil
        var modelGroup: String? = nil
        var totalMs: Int? = nil
    }

    struct ManualEdit: Sendable {
        let id: Int
        let at: Date
        let source: String
        let locale: String
        let before: String
        let after: String
        let from: String
        let to: String
        let fromPhoneticKey: String
        let toPhoneticKey: String
        let admitted: Bool
        let reason: String
        let sentenceLen: Int
        let precedingRunID: Int?
    }

    private var runs: [Entry] = []
    private var manualEdits: [ManualEdit] = []
    private var runSequence = 0
    private var editSequence = 0

    func begin(trigger: String, locale: String, transcript: String,
               segmentedTokens: [String], phoneticKeys: [String], candidates: [CandidateInfo],
               retrievalMs: Int, retrievalCacheHit: Bool, scannedMessageCount: Int,
               digestTerms: [ScoredTerm], digestChars: Int, excerpts: [MessageExcerpt],
               excerptChars: Int, contextBuildMs: Int, promptVocabTerms: [String],
               promptConfusionLines: [String], blockChars: [String: Int], prompt: String) -> Int {
        runSequence += 1
        let record = Entry(id: runSequence, at: Date(), trigger: trigger, locale: locale,
                           transcript: transcript, segmentedTokens: segmentedTokens,
                           phoneticKeys: phoneticKeys, candidates: candidates,
                           retrievalMs: retrievalMs, retrievalCacheHit: retrievalCacheHit,
                           scannedMessageCount: scannedMessageCount, digestTerms: digestTerms,
                           digestChars: digestChars, excerpts: excerpts, excerptChars: excerptChars,
                           contextBuildMs: contextBuildMs, promptVocabTerms: promptVocabTerms,
                           promptConfusionLines: promptConfusionLines, blockChars: blockChars,
                           prompt: String(prompt.prefix(8000)))
        runs.append(record)
        if runs.count > 40 { runs.removeFirst(runs.count - 40) }
        return record.id
    }

    func finish(id: Int, corrected: String, changed: Bool, appliedPairs: [(from: String, to: String)],
                rejectedReason: String?, modelGroup: String, totalMs: Int) {
        guard let index = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[index].corrected = corrected
        runs[index].changed = changed
        runs[index].appliedPairs = appliedPairs.map { ["from": $0.from, "to": $0.to] }
        runs[index].rejectedReason = rejectedReason
        runs[index].modelGroup = modelGroup
        runs[index].totalMs = totalMs
    }

    func recent(limit: Int, sinceID: Int?) -> [Entry] {
        let matching = runs.filter { entry in sinceID.map { entry.id > $0 } ?? true }
        return Array(matching.suffix(max(0, limit)))
    }

    func clear() {
        runs.removeAll(keepingCapacity: true)
        manualEdits.removeAll(keepingCapacity: true)
    }

    func count() -> Int {
        runs.count
    }

    func recordManualEdit(source: String, locale: String, before: String, after: String,
                          from: String, to: String, fromPhoneticKey: String, toPhoneticKey: String,
                          admitted: Bool, reason: String, sentenceLen: Int) {
        let comparison = before.trimmingCharacters(in: .whitespacesAndNewlines)
        let preceding = runs.last { entry in
            entry.transcript.trimmingCharacters(in: .whitespacesAndNewlines) == comparison
                || entry.corrected?.trimmingCharacters(in: .whitespacesAndNewlines) == comparison
        }?.id
        editSequence += 1
        let record = ManualEdit(id: editSequence, at: Date(), source: source, locale: locale,
                                before: before, after: after, from: from, to: to,
                                fromPhoneticKey: fromPhoneticKey, toPhoneticKey: toPhoneticKey,
                                admitted: admitted, reason: reason, sentenceLen: sentenceLen,
                                precedingRunID: preceding)
        manualEdits.append(record)
        if manualEdits.count > 120 { manualEdits.removeFirst(manualEdits.count - 120) }
    }

    func recentManualEdits(limit: Int, admittedOnly: Bool?) -> [ManualEdit] {
        let matching = manualEdits.filter { edit in admittedOnly.map { edit.admitted == $0 } ?? true }
        return Array(matching.suffix(max(0, limit)))
    }

}
#endif
