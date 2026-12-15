import Foundation

actor VoiceCorrectionEngine {
    static let shared = VoiceCorrectionEngine()
    private let sources: [any CorrectionSignalSource]
    private let strategy: any CorrectionStrategy
    private let now: @Sendable () -> Date
    private struct CacheKey: Hashable { let locale: String; let key: String }
    private struct Cached { let time: Date; let sequence: UInt64; let candidates: [CorrectionCandidate] }
    private var cache: [CacheKey: Cached] = [:]
    private var sequence: UInt64 = 0

    init(sources: [any CorrectionSignalSource] = [ConfusionDictionarySource(), TypedVocabularySource()], strategy: any CorrectionStrategy = LLMCorrectionStrategy()) {
        self.sources = sources; self.strategy = strategy; self.now = { Date() }
    }
    init(sources: [any CorrectionSignalSource], strategy: any CorrectionStrategy, clock: @escaping @Sendable () -> Date) {
        self.sources = sources; self.strategy = strategy; self.now = clock
    }
    struct Suggestion: Sendable {
        let original: String
        let corrected: String
        let hasChange: Bool
        let modelGroupUsed: String
        let durationMs: Int
        let rejectedReason: String?
        let diffSummary: String
        let appliedPairs: [(from: String, to: String)]
    }
    static func warmUp() {
        Task.detached(priority: .utility) {
            _ = TextSegmenter.shared.segment("语音校对已经准备就绪")
            _ = PinyinNormalizer.shared.normalize("语音")
        }
    }
    private func keys(for tokens: [String], locale: String) -> [String] {
        guard let normalizer = PhoneticNormalizerRegistry.normalizer(for: locale) else { return [] }
        var seen: Set<String> = []
        return tokens.filter { $0.count >= 2 }.map { normalizer.normalize($0) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    private func score(_ candidate: CorrectionCandidate) -> Double {
        let weight = sources.first { $0.sourceIdentifier == candidate.sourceIdentifier }?.defaultWeight ?? 0.5
        return weight * candidate.confidence
    }
    private func fuse(_ candidates: [CorrectionCandidate]) -> [CorrectionCandidate] {
        struct Identity: Hashable { let key: String; let term: String }
        var best: [Identity: CorrectionCandidate] = [:]
        for candidate in candidates {
            let id = Identity(key: candidate.phoneticKey, term: candidate.term)
            if let old = best[id], score(old) >= score(candidate) { continue }
            best[id] = candidate
        }
        return Array(best.values.sorted {
            let a = score($0), b = score($1)
            if a != b { return a > b }
            if $0.phoneticKey != $1.phoneticKey { return $0.phoneticKey < $1.phoneticKey }
            return $0.term < $1.term
        }.prefix(VoiceCorrectionConfig.maxCandidates))
    }
    private func retrieve(keys: [String], locale: String) async -> (candidates: [CorrectionCandidate], cacheHit: Bool) {
        let started = Date()
        let date = now()
        var values: [CorrectionCandidate] = [], missing: [String] = []
        for key in keys {
            let id = CacheKey(locale: locale, key: key)
            if let stored = cache[id], date.timeIntervalSince(stored.time) < 300 {
                values += stored.candidates
            } else { cache.removeValue(forKey: id); missing.append(key) }
        }
        let cacheHit = !keys.isEmpty && missing.isEmpty
        if !missing.isEmpty {
            let requested = missing
            let found = await withTaskGroup(of: [CorrectionCandidate].self) { group in
                for source in sources {
                    group.addTask { await source.lookupCandidates(forPhoneticKeys: requested, locale: locale, limit: VoiceCorrectionConfig.maxCandidates) }
                }
                var results: [CorrectionCandidate] = []
                for await batch in group { results += batch }
                return results
            }
            // Cache each key independently, including misses. Locale is part of the
            // identity because persisted learning rows are scoped by locale.
            let fetchedAt = now()
            for key in missing {
                let matches = found.filter { $0.phoneticKey == key }
                sequence &+= 1
                cache[CacheKey(locale: locale, key: key)] = Cached(time: fetchedAt, sequence: sequence, candidates: matches)
                values += matches
            }
            while cache.count > 200, let oldest = cache.min(by: { $0.value.sequence < $1.value.sequence })?.key {
                cache.removeValue(forKey: oldest)
            }
        }
        let ms = Self.milliseconds(since: started)
        if ms > VoiceCorrectionConfig.retrievalBudgetMs { AppLogger(category: "VoiceCorrection").debug("Candidate retrieval took \(ms) ms") }
        return (fuse(values), cacheHit)
    }
    func retrieveCandidates(for transcript: String, locale: String) async -> [CorrectionCandidate] {
        await retrieve(keys: keys(for: TextSegmenter.shared.segment(transcript), locale: locale), locale: locale).candidates
    }
    func correct(transcript: String, locale: String = "zh", context: ConversationContext = .empty, persistEvent: Bool = true, trigger: String = "auto") async -> Suggestion {
        let started = Date()
        func unchanged(_ reason: String?, group: String = "none") -> Suggestion {
            Suggestion(original: transcript, corrected: transcript, hasChange: false, modelGroupUsed: group,
                durationMs: Self.milliseconds(since: started), rejectedReason: reason, diffSummary: "", appliedPairs: [])
        }
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return unchanged("empty_input") }
        let tokens = TextSegmenter.shared.segment(transcript)
        let phoneticKeys = keys(for: tokens, locale: locale)
        let retrieved = await retrieve(keys: phoneticKeys, locale: locale)
        #if DEBUG
        let sink = PromptDiagnosticsSink()
        let prompt = LLMCorrectionStrategy.buildPrompt(transcript: transcript, candidates: retrieved.candidates, context: context, diagnostics: sink)
        let normalizer = PhoneticNormalizerRegistry.normalizer(for: locale)
        let traceID = await VoiceCorrectionTrace.shared.begin(trigger: trigger, locale: locale, transcript: transcript,
            segmentedTokens: tokens, phoneticKeys: phoneticKeys,
            candidates: retrieved.candidates.map { c in
                VoiceCorrectionTrace.CandidateInfo(token: tokens.first { normalizer?.normalize($0) == c.phoneticKey } ?? "",
                    phoneticKey: c.phoneticKey, term: c.term, source: c.sourceIdentifier, confidence: c.confidence,
                    fusedScore: score(c), evidence: c.evidence)
            }, retrievalMs: Self.milliseconds(since: started), retrievalCacheHit: retrieved.cacheHit,
            scannedMessageCount: context.mining.scannedMessageCount,
            digestTerms: context.mining.digestScores.map { .init(term: $0.term, score: $0.score, count: $0.count, backgroundRank: $0.backgroundRank) },
            digestChars: (context.rareTermsDigest ?? "").count,
            excerpts: context.mining.excerpts.map { .init(role: $0.role, newestIndex: $0.newestIndex, kind: $0.kind, text: $0.text, chars: $0.chars) },
            excerptChars: context.recentExcerpts.joined(separator: "\n").count, contextBuildMs: context.mining.buildMs,
            promptVocabTerms: sink.vocabTerms, promptConfusionLines: sink.confusionLines, blockChars: sink.blockChars, prompt: prompt)
        #endif
        let suggestion: Suggestion
        #if DEBUG
        var attemptedText: String?
        #endif
        do {
            let strategy = self.strategy
            let outcome = try await withCorrectionTimeout(ms: VoiceCorrectionConfig.correctionBudgetMs) {
                try await strategy.correct(transcript: transcript, candidates: retrieved.candidates, context: context, locale: locale)
            }
            try Task.checkCancellation()
            #if DEBUG
            attemptedText = outcome.correctedText
            #endif
            if outcome.correctedText == transcript { suggestion = unchanged(nil, group: outcome.modelGroupUsed) }
            else if VoiceCorrectionDiff.charChangeRatio(from: transcript, to: outcome.correctedText) > VoiceCorrectionConfig.maxCharChangeRatio {
                suggestion = unchanged("diff_too_large", group: outcome.modelGroupUsed)
            } else {
                let pairs = VoiceCorrectionDiff.tokenPairs(from: transcript, to: outcome.correctedText).map { (from: $0.from, to: $0.to) }
                let summary = pairs.map { "\($0.from)→\($0.to)" }.joined(separator: "，")
                if persistEvent, VoiceCorrectionCollectionConsent.collectionEnabled, let db = VoiceCorrectionDB.shared {
                    await db.recordCorrectionEvent(original: transcript, corrected: outcome.correctedText, outcome: "suggested", sourceSummary: summary)
                }
                suggestion = Suggestion(original: transcript, corrected: outcome.correctedText, hasChange: true,
                    modelGroupUsed: outcome.modelGroupUsed, durationMs: Self.milliseconds(since: started), rejectedReason: nil,
                    diffSummary: summary, appliedPairs: pairs)
            }
        } catch is CorrectionTimeoutError { suggestion = unchanged("llm_timeout") }
        catch { suggestion = unchanged("llm_error:\(error)") }
        #if DEBUG
        await VoiceCorrectionTrace.shared.finish(id: traceID, corrected: attemptedText ?? suggestion.corrected, changed: suggestion.hasChange,
            appliedPairs: suggestion.appliedPairs, rejectedReason: suggestion.rejectedReason,
            modelGroup: suggestion.modelGroupUsed, totalMs: suggestion.durationMs)
        #endif
        return suggestion
    }
    func dryRun(transcript: String, locale: String = "zh", context: ConversationContext = .empty) async -> (tokens: [String], candidates: [CorrectionCandidate], prompt: String) {
        let tokens = TextSegmenter.shared.segment(transcript)
        let candidates = await retrieveCandidates(for: transcript, locale: locale)
        return (tokens, candidates, LLMCorrectionStrategy.buildPrompt(transcript: transcript, candidates: candidates, context: context))
    }
    private static func milliseconds(since start: Date) -> Int { max(0, Int(Date().timeIntervalSince(start) * 1000)) }
}

struct CorrectionTimeoutError: Error {}

/// A task group would wait for a provider that ignores cancellation. This gate
/// resumes the caller exactly once, independently of either worker's cooperation.
private final class CorrectionRace<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var result: Result<T, Error>?
    private var tasks: [Task<Void, Never>] = []
    func install(_ continuation: CheckedContinuation<T, Error>) {
        lock.lock()
        if let result { lock.unlock(); continuation.resume(with: result) }
        else { self.continuation = continuation; lock.unlock() }
    }
    func install(_ tasks: [Task<Void, Never>]) {
        lock.lock()
        let done = result != nil
        if !done { self.tasks = tasks }
        lock.unlock()
        if done { tasks.forEach { $0.cancel() } }
    }
    func finish(_ result: Result<T, Error>) {
        lock.lock()
        guard self.result == nil else { lock.unlock(); return }
        self.result = result
        let continuation = self.continuation, tasks = self.tasks
        self.continuation = nil; self.tasks = []
        lock.unlock()
        tasks.forEach { $0.cancel() }
        continuation?.resume(with: result)
    }
}
func withCorrectionTimeout<T: Sendable>(ms: Int, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    let race = CorrectionRace<T>()
    return try await withTaskCancellationHandler {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            race.install(continuation)
            let worker = Task {
                do { try Task.checkCancellation(); race.finish(.success(try await work())) }
                catch { race.finish(.failure(error)) }
            }
            let timer = Task {
                do {
                    let milliseconds = UInt64(max(0, ms))
                    try await Task.sleep(nanoseconds: min(milliseconds, UInt64.max / 1_000_000) * 1_000_000)
                    race.finish(.failure(CorrectionTimeoutError()))
                } catch { /* The work or caller already completed the race. */ }
            }
            race.install([worker, timer])
        }
    } onCancel: { race.finish(.failure(CancellationError())) }
}
