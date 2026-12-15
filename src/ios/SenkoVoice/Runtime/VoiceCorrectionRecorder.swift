import Foundation

actor VoiceCorrectionRecorder {
    static let shared = VoiceCorrectionRecorder()
    init() {}
    func recordEdit(before: String, after: String, locale: String = "zh", asrProvider: String = "", source: String = "asr_transcript") async {
        #if !DEBUG
        guard VoiceCorrectionCollectionConsent.collectionEnabled, VoiceCorrectionDB.shared != nil else { return }
        #endif
        let old = before.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = after.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !old.isEmpty, !new.isEmpty, old != new, let normalizer = PhoneticNormalizerRegistry.normalizer(for: locale) else { return }
        let oldSentences = SentenceSplitter.split(old), newSentences = SentenceSplitter.split(new)
        let spans = oldSentences.count == newSentences.count ? Array(zip(oldSentences, newSentences)) : [(old, new)]
        for (previous, edited) in spans where previous != edited {
            let length = max(previous.count, edited.count)
            for pair in VoiceCorrectionDiff.tokenPairs(from: previous, to: edited) {
                guard !Task.isCancelled else { return }
                let key = normalizer.normalize(pair.from)
                let verdict = CorrectionAdmission.judge(from: pair.from, to: pair.to, normalizer: normalizer, sentenceLength: length)
                #if DEBUG
                await VoiceCorrectionTrace.shared.recordManualEdit(source: source, locale: locale, before: old, after: new,
                    from: pair.from, to: pair.to, fromPhoneticKey: key, toPhoneticKey: normalizer.normalize(pair.to),
                    admitted: verdict.isAdmitted, reason: verdict.reason, sentenceLen: length)
                #endif
                guard verdict.isAdmitted, !key.isEmpty, VoiceCorrectionCollectionConsent.collectionEnabled,
                      let db = VoiceCorrectionDB.shared else { continue }
                await db.upsertConfusion(phoneticKey: key, originalVariant: pair.from, correctedTerm: pair.to, locale: locale,
                    contextSample: String(previous.prefix(50)), asrProvider: asrProvider, source: source)
            }
        }
    }
    func recordSuggestionAccepted(original: String, corrected: String, summary: String) async {
        guard !Task.isCancelled, VoiceCorrectionCollectionConsent.collectionEnabled, let db = VoiceCorrectionDB.shared else { return }
        await db.recordCorrectionEvent(original: original, corrected: corrected, outcome: "accepted", sourceSummary: summary)
    }
}
