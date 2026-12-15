#if DEBUG
import Foundation

@MainActor
enum VoiceCorrectionDebugRPC {
    private static func string(_ name: String, _ params: [String: Any]) throws -> String {
        guard let value = params[name] as? String else { throw DebugRPCErr(-32602, "Missing required param: \(name)") }
        return value
    }
    private static func database(_ message: String = "voice-correction.db unavailable") throws -> VoiceCorrectionDB {
        guard let db = VoiceCorrectionDB.shared else { throw DebugRPCErr(-32603, message) }
        return db
    }
    private static func nullable<T>(_ value: T?) -> Any { value as Any? ?? NSNull() }
    private static func elapsed(_ start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }
    private static func confusion(_ row: ConfusionRow) -> [String: Any] {
        ["id": row.id, "originalPhoneticKey": row.phoneticKey, "originalVariants": row.variants,
         "correctedTerm": row.correctedTerm, "locale": row.locale, "frequency": row.frequency,
         "negativeFeedbackCount": row.negativeFeedbackCount, "confidence": row.confidence,
         "lastSeen": row.lastSeen, "source": row.source]
    }
    private static func vocabulary(_ row: VocabularyRow) -> [String: Any] {
        ["id": row.id, "term": row.term, "phoneticKey": row.phoneticKey, "locale": row.locale,
         "posTag": nullable(row.posTag), "frequency": row.frequency, "distinctDays": row.distinctDays,
         "backgroundRank": nullable(row.backgroundRank), "lastSeen": row.lastSeen, "source": row.source]
    }
    static func confusionList(params: [String: Any]) async throws -> [String: Any] {
        let rows = await (try database()).allConfusion(orderBy: params["orderBy"] as? String ?? "confidence", locale: params["locale"] as? String, limit: params["limit"] as? Int ?? 50)
        return ["count": rows.count, "rows": rows.map(confusion)]
    }
    static func vocabularyList(params: [String: Any]) async throws -> [String: Any] {
        let rows = await (try database()).allVocabulary(orderBy: params["orderBy"] as? String ?? "frequency", limit: params["limit"] as? Int ?? 50)
        return ["count": rows.count, "rows": rows.map(vocabulary)]
    }
    static func lookup(params: [String: Any]) async throws -> [String: Any] {
        let db = try database()
        let term = try string("term", params), locale = params["locale"] as? String ?? "zh"
        let key = PhoneticNormalizerRegistry.normalizer(for: locale)?.normalize(term) ?? ""
        let confusions = await db.lookupConfusion(phoneticKeys: [key], locale: locale, minConfidence: 0, limit: 50)
        let words = await db.lookupVocabulary(phoneticKeys: [key], locale: locale, limit: 50)
        return ["term": term, "phoneticKey": key, "confusionMatches": confusions.map(confusion), "vocabularyMatches": words.map(vocabulary)]
    }
    static func stats(params: [String: Any]) async throws -> [String: Any] {
        let db = try database(), path = await db.dbPath()
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
        let result: [String: Any] = ["dbPath": path, "dbSizeBytes": size, "schemaVersion": VoiceCorrectionDB.schemaVersion,
                                    "userVersion": await db.userVersion(), "confusionRows": await db.rowCount(table: "confusion_dictionary"),
                                    "vocabularyRows": await db.rowCount(table: "typed_vocabulary"), "correctionEvents": await db.rowCount(table: "correction_events")]
        return result
    }
    private static func context(_ params: [String: Any]) -> ConversationContext {
        if let messages = params["messages"] as? [[String: Any]], !messages.isEmpty {
            let sources: [CorrectionSourceMessage] = messages.compactMap { message in
                guard let text = message["text"] as? String, !text.isEmpty else { return nil }
                return CorrectionSourceMessage(role: message["role"] as? String == "assistant" ? .assistant : .user,
                                               text: TypedVocabularyBuilder.stripAttachmentMarkup(text))
            }
            return CorrectionContextBuilder.build(messages: sources)
        }
        return ConversationContext(lastUserMessage: (params["lastUserMessage"] as? String).map { ConversationContextTruncator.truncate($0).text },
                                   lastAgentReply: (params["lastAgentReply"] as? String).map { ConversationContextTruncator.truncate($0).text })
    }
    static func dryRunCorrection(params: [String: Any]) async throws -> [String: Any] {
        let transcript = try string("transcript", params), locale = params["locale"] as? String ?? "zh"
        let ctx = context(params), start = Date()
        let response = await VoiceCorrectionEngine.shared.dryRun(transcript: transcript, locale: locale, context: ctx)
        let duration = elapsed(start)
        var grouped: [[String: Any]] = []
        let normalizer = PhoneticNormalizerRegistry.normalizer(for: locale)
        for token in response.tokens where !token.isEmpty {
                let key = normalizer?.normalize(token) ?? ""
                let matches = response.candidates.filter { $0.phoneticKey == key }
                if !matches.isEmpty {
                    grouped.append(["token": token, "phoneticKey": key, "matches": matches.map { ["term": $0.term, "confidence": $0.confidence, "source": $0.sourceIdentifier, "evidence": $0.evidence] as [String: Any] }])
                }
        }
        return ["segmentedTokens": response.tokens, "candidateCount": response.candidates.count, "candidates": grouped,
                "assembledPrompt": response.prompt, "retrievalMs": duration, "retrievalBudgetMs": VoiceCorrectionConfig.retrievalBudgetMs]
    }
    static func runCorrection(params: [String: Any]) async throws -> [String: Any] {
        let transcript = try string("transcript", params)
        let result = await VoiceCorrectionEngine.shared.correct(transcript: transcript, locale: params["locale"] as? String ?? "zh", context: context(params), persistEvent: false, trigger: "debug")
        return ["original": result.original, "corrected": result.corrected, "diffApplied": result.hasChange,
                "diffSummary": result.diffSummary, "modelGroupUsed": result.modelGroupUsed, "durationMs": result.durationMs,
                "rejectedReason": nullable(result.rejectedReason)]
    }
    static func simulateVocabularyFilter(params: [String: Any]) async throws -> [String: Any] {
        let text = try string("text", params)
        let words = VocabularyFilter.candidates(in: text)
        let rows: [[String: Any]] = words.map { term, occurrences, tag in
            var row: [String: Any] = ["term": term, "occurrences": occurrences, "posTag": tag ?? ""]
            switch VocabularyFilter.evaluate(term: term, posTag: tag) {
            case .rejected(let reason): row["rejected"] = true; row["reason"] = reason
            case .accepted(let score, let detail):
                row["rejected"] = false; row["score"] = score
                row["backgroundRank"] = nullable(BackgroundWordFrequency.shared.rank(of: term))
                row["breakdown"] = ["backgroundRank": detail.backgroundRank, "posTag": detail.posTag, "hasLatinOrDigit": detail.hasLatinOrDigit, "lengthOk": detail.lengthOk]
            }
            return row
        }
        return ["count": rows.count, "candidates": rows, "backgroundListVersion": BackgroundWordFrequency.shared.version]
    }
    static func rebuildVocabulary(params: [String: Any]) async throws -> [String: Any] {
        let start = Date()
        await TypedVocabularyBuilder.shared.build(force: params["force"] as? Bool ?? true)
        let db = try database("db unavailable")
        return ["ok": true, "durationMs": elapsed(start), "vocabularyRows": await db.rowCount(table: "typed_vocabulary")]
    }
    static func metrics(params: [String: Any]) async throws -> [String: Any] {
        let db = try database("db unavailable"), days = params["sinceDays"] as? Int ?? 30
        let counts = await db.correctionEventCounts(sinceDays: days)
        let suggested = counts["suggested"] ?? 0, accepted = counts["accepted"] ?? 0
        let reverted = counts["reverted"] ?? 0, decisions = accepted + reverted
        let pairs = await db.allConfusion(orderBy: "confidence", locale: nil, limit: 10)
        return ["sinceDays": days, "suggestedCount": suggested, "acceptedCount": accepted, "revertedCount": reverted,
                "acceptanceRate": decisions > 0 ? Double(accepted) / Double(decisions) : 0,
                "topConfusionPairs": pairs.map { ["original": $0.variants.first ?? "", "corrected": $0.correctedTerm, "frequency": $0.frequency, "confidence": $0.confidence] as [String: Any] }]
    }
    static func vocabularyStats(params: [String: Any]) async throws -> [String: Any] {
        let db = try database("db unavailable")
        let rows = await db.allVocabulary(orderBy: "frequency", limit: params["sample"] as? Int ?? 5000)
        var histogram: [String: Int] = [:], singleton = 0, outside = 0
        var noiseClasses: [String: Int] = [:], noiseExamples: [String: [String]] = [:]
        for row in rows {
            let term = row.term.lowercased()
            let noiseClass: String?
            if row.term.range(of: "^[0-9a-fA-F]{4,}$", options: .regularExpression) != nil && row.term.contains(where: { $0.isNumber }) {
                noiseClass = "hexLike"
            } else if ["2f", "3a", "3d", "3f", "5d"].contains(where: term.hasPrefix) {
                noiseClass = "urlEncoded"
            } else if ["uploads", "image", "images", "attachments", "png", "jpg", "jpeg", "file", "files", "tmp", "var", "documents", "library"].contains(term) {
                noiseClass = "pathFragment"
            } else {
                noiseClass = nil
            }
            if let noiseClass {
                noiseClasses[noiseClass, default: 0] += 1
                if noiseExamples[noiseClass, default: []].count < 12 { noiseExamples[noiseClass, default: []].append(row.term) }
            }
            let bucket: String
            switch row.frequency { case ...1: bucket = "1"; case 2...3: bucket = "2-3"; case 4...10: bucket = "4-10"; case 11...50: bucket = "11-50"; case 51...200: bucket = "51-200"; default: bucket = "200+" }
            histogram[bucket, default: 0] += 1
            if row.frequency == 1 { singleton += 1 }
            if row.backgroundRank == nil { outside += 1 }
        }
        return ["totalRows": await db.rowCount(table: "typed_vocabulary"), "sampled": rows.count, "frequencyHistogram": histogram,
                "singleOccurrence": singleton, "outOfBackgroundVocabulary": outside, "noiseClasses": noiseClasses, "noiseExamples": noiseExamples,
                "backgroundListVersion": BackgroundWordFrequency.shared.version]
    }
    private static func limit(_ params: [String: Any], default value: Int) throws -> Int {
        let count = params["limit"] as? Int ?? value
        guard count >= 0 else { throw DebugRPCErr(-32602, "limit must be non-negative") }
        return count
    }
    static func traceList(params: [String: Any]) async throws -> [String: Any] {
        let rows = await VoiceCorrectionTrace.shared.recent(limit: try limit(params, default: 10), sinceID: params["sinceID"] as? Int)
        return ["count": rows.count, "totalRetained": await VoiceCorrectionTrace.shared.count(), "runs": rows.map { trace($0, includePrompt: params["includePrompt"] as? Bool ?? false) }]
    }
    private static func trace(_ row: VoiceCorrectionTrace.Entry, includePrompt: Bool) -> [String: Any] {
        var result: [String: Any] = ["id": row.id, "at": row.at.timeIntervalSince1970, "trigger": row.trigger, "locale": row.locale,
                                     "transcript": row.transcript, "segmentedTokens": row.segmentedTokens, "phoneticKeys": row.phoneticKeys]
        let candidates: [[String: Any]] = row.candidates.map { ["token": $0.token, "phoneticKey": $0.phoneticKey, "term": $0.term, "source": $0.source, "confidence": $0.confidence, "fusedScore": $0.fusedScore, "evidence": $0.evidence] }
        result["retrieval"] = ["ms": row.retrievalMs, "cacheHit": row.retrievalCacheHit, "candidateCount": candidates.count, "candidates": candidates]
        let terms: [[String: Any]] = row.digestTerms.map { ["term": $0.term, "score": $0.score, "count": nullable($0.count), "backgroundRank": nullable($0.backgroundRank)] }
        let excerpts: [[String: Any]] = row.excerpts.map { ["role": $0.role, "newestIndex": $0.newestIndex, "kind": $0.kind, "text": $0.text, "chars": $0.chars] }
        result["contextMining"] = ["scannedMessages": row.scannedMessageCount, "digestTerms": terms, "digestChars": row.digestChars, "excerpts": excerpts, "excerptChars": row.excerptChars, "buildMs": row.contextBuildMs]
        result["promptEvidence"] = ["vocabTerms": row.promptVocabTerms, "confusionLines": row.promptConfusionLines, "blockChars": row.blockChars]
        result["verdict"] = ["corrected": nullable(row.corrected), "changed": nullable(row.changed), "appliedPairs": row.appliedPairs ?? [], "rejectedReason": nullable(row.rejectedReason), "modelGroup": nullable(row.modelGroup), "totalMs": nullable(row.totalMs)]
        if includePrompt { result["prompt"] = row.prompt }
        return result
    }
    static func traceManualEdits(params: [String: Any]) async throws -> [String: Any] {
        let edits = await VoiceCorrectionTrace.shared.recentManualEdits(limit: try limit(params, default: 30), admittedOnly: params["admittedOnly"] as? Bool)
        let rows: [[String: Any]] = edits.map { row in
            ["id": row.id, "at": row.at.timeIntervalSince1970, "source": row.source, "locale": row.locale,
             "before": row.before, "after": row.after, "from": row.from, "to": row.to,
             "fromPhoneticKey": row.fromPhoneticKey, "toPhoneticKey": row.toPhoneticKey, "phoneticKeyMatch": row.fromPhoneticKey == row.toPhoneticKey,
             "admitted": row.admitted, "reason": row.reason, "sentenceLen": row.sentenceLen, "precedingRunID": nullable(row.precedingRunID)]
        }
        return ["count": rows.count, "edits": rows]
    }
    static func traceClear(params: [String: Any]) async throws -> [String: Any] {
        await VoiceCorrectionTrace.shared.clear()
        return ["ok": true]
    }
    static func injectConfusionRecord(params: [String: Any]) async throws -> [String: Any] {
        let db = try database(), original = try string("original", params), corrected = try string("corrected", params)
        let locale = params["locale"] as? String ?? "zh"
        guard let normalizer = PhoneticNormalizerRegistry.normalizer(for: locale) else { throw DebugRPCErr(-32602, "no phonetic normalizer for locale \(locale)") }
        let key = normalizer.normalize(original)
        await db.upsertConfusion(phoneticKey: key, originalVariant: original, correctedTerm: corrected, locale: locale, contextSample: "(debug-injected)", asrProvider: "debug")
        return ["ok": true, "phoneticKey": key, "original": original, "corrected": corrected]
    }
    static func recordManualEdit(params: [String: Any]) async throws -> [String: Any] {
        let before = try string("before", params), after = try string("after", params), source = params["source"] as? String ?? "text_input"
        await VoiceCorrectionRecorder.shared.recordEdit(before: before, after: after, locale: params["locale"] as? String ?? "zh", source: source)
        return ["ok": true, "before": before, "after": after, "source": source, "consentEnabled": VoiceCorrectionCollectionConsent.shared.isEnabled]
    }
    static func clearTable(params: [String: Any]) async throws -> [String: Any] {
        let db = try database(), table = try string("table", params)
        guard params["confirm"] as? Bool == true else { throw DebugRPCErr(-32602, "refusing to clear \(table) without confirm:true") }
        return ["ok": await db.clearTable(table), "table": table]
    }
}
#endif
