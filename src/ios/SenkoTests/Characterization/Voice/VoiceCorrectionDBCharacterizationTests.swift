import SQLite3
import XCTest
@testable import Senko

/// Voice spec §10.2 / §17.3 G14: the `voice-correction.db` schema (it must
/// stay readable in place), its migrations and self-heal, and the actor's
/// upsert/lookup/meta/event operations, all on a temporary file.
final class VoiceCorrectionDBCharacterizationTests: XCTestCase {
    private var dir: URL!
    private var url: URL { dir.appendingPathComponent("voice-correction.db") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vcdb-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testDefaultLocationAndSchemaVersion() {
        XCTAssertTrue(VoiceCorrectionDB.defaultURL().path.hasSuffix("Library/SenkoChat/voice-correction.db"),
                      VoiceCorrectionDB.defaultURL().path)
        XCTAssertEqual(VoiceCorrectionDB.schemaVersion, 1)
    }

    func testFreshSchema() async throws {
        let db = try VoiceCorrectionDB(url: url)
        let version = await db.userVersion()
        XCTAssertEqual(version, 1)
        let path = await db.dbPath()
        XCTAssertEqual(path, url.path)

        XCTAssertEqual(CharDB.rows("PRAGMA journal_mode", at: url).first?.first ?? nil, "wal")
        XCTAssertEqual(CharDB.rows("PRAGMA auto_vacuum", at: url).first?.first ?? nil, "2", "INCREMENTAL")
        XCTAssertEqual(CharDB.columns("confusion_dictionary", at: url), [
            "id TEXT 0 NULL 1",
            "original_phonetic_key TEXT 1 NULL 0",
            "original_variants TEXT 1 NULL 0",
            "corrected_term TEXT 1 NULL 0",
            "locale TEXT 1 NULL 0",
            "frequency INTEGER 1 1 0",
            "negative_feedback_count INTEGER 1 0 0",
            "confidence REAL 1 0.5 0",
            "context_before_sample TEXT 0 NULL 0",
            "asr_provider TEXT 1 '' 0",
            "source TEXT 1 'asr_transcript' 0",
            "last_seen REAL 1 NULL 0",
            "archived_at REAL 0 NULL 0",
            "device_id TEXT 0 NULL 0",
            "last_synced_at REAL 0 NULL 0",
        ])
        XCTAssertEqual(CharDB.columns("typed_vocabulary", at: url), [
            "id TEXT 0 NULL 1",
            "term TEXT 1 NULL 0",
            "phonetic_key TEXT 1 NULL 0",
            "locale TEXT 1 NULL 0",
            "pos_tag TEXT 0 NULL 0",
            "frequency INTEGER 1 1 0",
            "distinct_days INTEGER 1 1 0",
            "background_rank INTEGER 0 NULL 0",
            "last_seen REAL 1 NULL 0",
            "source TEXT 1 'typed' 0",
            "archived_at REAL 0 NULL 0",
        ])
        XCTAssertEqual(CharDB.columns("correction_meta", at: url), ["key TEXT 0 NULL 1", "value TEXT 1 NULL 0"])
        XCTAssertEqual(CharDB.columns("correction_events", at: url), [
            "id TEXT 0 NULL 1", "created_at REAL 1 NULL 0", "original TEXT 1 NULL 0",
            "corrected TEXT 1 NULL 0", "outcome TEXT 1 NULL 0", "source_summary TEXT 0 NULL 0",
        ])
        XCTAssertEqual(CharDB.indexNames("confusion_dictionary", at: url),
                       ["idx_confusion_confidence", "idx_confusion_locale", "idx_confusion_phonetic"])
        XCTAssertEqual(CharDB.indexNames("typed_vocabulary", at: url), ["idx_vocab_phonetic"])
        XCTAssertEqual(CharDB.indexNames("correction_events", at: url), ["idx_events_created"])
    }

    func testV0DatabaseGainsMissingColumnsAndKeepsRows() async throws {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK)
        sqlite3_exec(handle, """
            CREATE TABLE confusion_dictionary (id TEXT PRIMARY KEY, original_phonetic_key TEXT NOT NULL,
              original_variants TEXT NOT NULL, corrected_term TEXT NOT NULL, locale TEXT NOT NULL,
              frequency INTEGER NOT NULL DEFAULT 1, negative_feedback_count INTEGER NOT NULL DEFAULT 0,
              confidence REAL NOT NULL DEFAULT 0.5, context_before_sample TEXT, asr_provider TEXT NOT NULL DEFAULT '',
              last_seen REAL NOT NULL, device_id TEXT, last_synced_at REAL);
            CREATE TABLE typed_vocabulary (id TEXT PRIMARY KEY, term TEXT NOT NULL, phonetic_key TEXT NOT NULL,
              locale TEXT NOT NULL, pos_tag TEXT, frequency INTEGER NOT NULL DEFAULT 1,
              distinct_days INTEGER NOT NULL DEFAULT 1, background_rank INTEGER, last_seen REAL NOT NULL,
              source TEXT NOT NULL DEFAULT 'typed');
            INSERT INTO confusion_dictionary (id, original_phonetic_key, original_variants, corrected_term, locale, last_seen)
              VALUES ('old', 'zhangshan', '["张山"]', '张三', 'zh', 1);
            """, nil, nil, nil)
        sqlite3_close(handle)

        let db = try VoiceCorrectionDB(url: url)
        let version = await db.userVersion()
        XCTAssertEqual(version, 1)
        XCTAssertTrue(CharDB.columns("confusion_dictionary", at: url).contains("archived_at REAL 0 NULL 0"))
        XCTAssertTrue(CharDB.columns("confusion_dictionary", at: url).contains("source TEXT 1 'asr_transcript' 0"))
        XCTAssertTrue(CharDB.columns("typed_vocabulary", at: url).contains("archived_at REAL 0 NULL 0"))
        XCTAssertEqual(CharDB.rows("SELECT id, source, archived_at FROM confusion_dictionary", at: url),
                       [["old", "asr_transcript", nil]])
        let rows = await db.lookupConfusion(phoneticKeys: ["zhangshan"], locale: "zh", minConfidence: 0.3, limit: 5)
        XCTAssertEqual(rows.map(\.correctedTerm), ["张三"])
    }

    func testCorruptFileRecoveryLeavesAnEmptyUsableDatabase() async throws {
        try Data(repeating: 0x42, count: 4096).write(to: url)
        try Data("junk".utf8).write(to: URL(fileURLWithPath: url.path + "-wal"))
        let db = try VoiceCorrectionDB(url: url)
        let count = await db.rowCount(table: "confusion_dictionary")
        XCTAssertEqual(count, 0)
        let version = await db.userVersion()
        XCTAssertEqual(version, 1)
        await db.setMetaValue("recovered", "yes")
        let value = await db.metaValue("recovered")
        XCTAssertEqual(value, "yes")
    }

    /// §10.2 / G14: a corrupt file should be thrown away and recreated empty.
    func testCorruptFileShouldBeRecreatedEmpty() async throws {
        try Data(repeating: 0x42, count: 4096).write(to: url)
        let db = try VoiceCorrectionDB(url: url)
        let version = await db.userVersion()
        XCTAssertEqual(version, 1)
    }

    func testConfusionUpsertAndLookup() async throws {
        let db = try VoiceCorrectionDB(url: url)
        await db.upsertConfusion(phoneticKey: "zhangshan", originalVariant: "张山", correctedTerm: "张三",
                                 locale: "zh", contextSample: "张山说", asrProvider: "p1")
        await db.upsertConfusion(phoneticKey: "zhangshan", originalVariant: "张山", correctedTerm: "张三",
                                 locale: "zh", contextSample: nil, asrProvider: "p2")
        await db.upsertConfusion(phoneticKey: "zhangshan", originalVariant: "章山", correctedTerm: "张三",
                                 locale: "zh", contextSample: nil, asrProvider: "p2", source: "text_input")
        let rows = await db.lookupConfusion(phoneticKeys: ["zhangshan", "nope"], locale: "zh", minConfidence: 0.3, limit: 10)
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.frequency, 3)
        XCTAssertEqual(row.variants, ["张山", "章山"])
        XCTAssertEqual(row.confidence, 1.0)
        XCTAssertEqual(row.negativeFeedbackCount, 0)
        XCTAssertEqual(row.locale, "zh")
        XCTAssertEqual(CharDB.rows("SELECT original_variants, context_before_sample, asr_provider, source FROM confusion_dictionary", at: url),
                       [["[\"张山\",\"章山\"]", nil, "p1", "asr_transcript"]],
                       "variants as JSON; the context sample is replaced (NULL when nil)")
        let other = await db.lookupConfusion(phoneticKeys: ["zhangshan"], locale: "en", minConfidence: 0, limit: 10)
        XCTAssertEqual(other.count, 0, "same locale only")
        let none = await db.lookupConfusion(phoneticKeys: [], locale: "zh", minConfidence: 0, limit: 10)
        XCTAssertEqual(none.count, 0)
    }

    func testLookupExcludesArchivedAndLowConfidenceAndOrders() async throws {
        let db = try VoiceCorrectionDB(url: url)
        for (key, term) in [("a", "A"), ("b", "B"), ("c", "C")] {
            await db.upsertConfusion(phoneticKey: key, originalVariant: key, correctedTerm: term, locale: "zh",
                                     contextSample: nil, asrProvider: "")
        }
        await db.upsertConfusion(phoneticKey: "b", originalVariant: "b", correctedTerm: "B", locale: "zh",
                                 contextSample: nil, asrProvider: "")
        CharDB.exec("UPDATE confusion_dictionary SET confidence = 0.2 WHERE corrected_term = 'C'", at: url)
        CharDB.exec("UPDATE confusion_dictionary SET archived_at = 5 WHERE corrected_term = 'A'", at: url)
        let rows = await db.lookupConfusion(phoneticKeys: ["a", "b", "c"], locale: "zh", minConfidence: 0.3, limit: 10)
        XCTAssertEqual(rows.map(\.correctedTerm), ["B"])
        // Upserting an archived row un-archives it.
        await db.upsertConfusion(phoneticKey: "a", originalVariant: "a", correctedTerm: "A", locale: "zh",
                                 contextSample: nil, asrProvider: "")
        let again = await db.lookupConfusion(phoneticKeys: ["a", "b"], locale: "zh", minConfidence: 0.3, limit: 10)
        XCTAssertEqual(again.map(\.correctedTerm), ["A", "B"], "confidence DESC then frequency DESC")
        let limited = await db.lookupConfusion(phoneticKeys: ["a", "b"], locale: "zh", minConfidence: 0.3, limit: 1)
        XCTAssertEqual(limited.count, 1)
    }

    func testConfidenceFormula() {
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: 3, negative: 1), 0.6, accuracy: 1e-9)
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: 1, negative: 0), 1.0)
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: 0, negative: 0), 0.5)
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: 2, negative: -4), 1.0, "negatives clamp to 0")
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: 0, negative: 2), 0.0)
    }

    func testVocabularyUpsertAndDistinctDays() async throws {
        let db = try VoiceCorrectionDB(url: url)
        let today = VoiceCorrectionDB.dayKey(from: Date().timeIntervalSince1970)
        await db.upsertVocabulary(term: "Senko", phoneticKey: "senko", locale: "zh", posTag: "nz",
                                  backgroundRank: nil, occurrences: 2, day: today)
        await db.upsertVocabulary(term: "Senko", phoneticKey: "senko", locale: "zh", posTag: nil,
                                  backgroundRank: 4000, occurrences: 3, day: today)
        var rows = await db.lookupVocabulary(phoneticKeys: ["senko"], locale: "zh", limit: 5)
        XCTAssertEqual(rows.map(\.frequency), [5])
        XCTAssertEqual(rows.map(\.distinctDays), [1], "same day")
        XCTAssertEqual(rows.first?.posTag, nil)
        XCTAssertEqual(rows.first?.backgroundRank, 4000)
        XCTAssertEqual(rows.first?.source, "typed")
        await db.upsertVocabulary(term: "Senko", phoneticKey: "senko", locale: "zh", posTag: nil,
                                  backgroundRank: nil, occurrences: 1, day: "2000-01-01")
        rows = await db.lookupVocabulary(phoneticKeys: ["senko"], locale: "zh", limit: 5)
        XCTAssertEqual(rows.map(\.distinctDays), [2], "a different day increments")
        // No frequency/day threshold at retrieval (R7): a single sighting is returned.
        await db.upsertVocabulary(term: "Rare", phoneticKey: "rare", locale: "zh", posTag: nil,
                                  backgroundRank: nil, occurrences: 1, day: today)
        let once = await db.lookupVocabulary(phoneticKeys: ["rare"], locale: "zh", limit: 5)
        XCTAssertEqual(once.map(\.frequency), [1])
    }

    func testDayKey() {
        XCTAssertEqual(VoiceCorrectionDB.dayKey(from: 0), "")
        let noon = DateComponents(calendar: .current, year: 2026, month: 3, day: 9, hour: 12).date!
        XCTAssertEqual(VoiceCorrectionDB.dayKey(from: noon.timeIntervalSince1970), "2026-03-09")
    }

    func testMetaEventsAndAdmin() async throws {
        let db = try VoiceCorrectionDB(url: url)
        var meta = await db.metaValue("vocab_last_built_at")
        XCTAssertNil(meta)
        await db.setMetaValue("vocab_last_built_at", "12.5")
        await db.setMetaValue("vocab_last_built_at", "13")
        meta = await db.metaValue("vocab_last_built_at")
        XCTAssertEqual(meta, "13")

        await db.recordCorrectionEvent(original: "a", corrected: "b", outcome: "suggested", sourceSummary: "a→b")
        await db.recordCorrectionEvent(original: "a", corrected: "b", outcome: "accepted", sourceSummary: nil)
        await db.recordCorrectionEvent(original: "a", corrected: "b", outcome: "accepted", sourceSummary: nil)
        CharDB.exec("INSERT INTO correction_events (id, created_at, original, corrected, outcome) VALUES ('old', 1, 'x', 'y', 'accepted')", at: url)
        let counts = await db.correctionEventCounts(sinceDays: 7)
        XCTAssertEqual(counts, ["suggested": 1, "accepted": 2])

        let n = await db.rowCount(table: "correction_events")
        XCTAssertEqual(n, 4)
        let bogus = await db.rowCount(table: "sqlite_master")
        XCTAssertEqual(bogus, 0, "table whitelist")
        let cleared = await db.clearTable("correction_events")
        XCTAssertTrue(cleared)
        let refused = await db.clearTable("x")
        XCTAssertFalse(refused)
        let after = await db.rowCount(table: "correction_events")
        XCTAssertEqual(after, 0)
    }

    func testAdminListingOrderAndLocaleFilter() async throws {
        let db = try VoiceCorrectionDB(url: url)
        await db.upsertConfusion(phoneticKey: "a", originalVariant: "a", correctedTerm: "A", locale: "zh", contextSample: nil, asrProvider: "")
        await db.upsertConfusion(phoneticKey: "b", originalVariant: "b", correctedTerm: "B", locale: "en", contextSample: nil, asrProvider: "")
        await db.upsertConfusion(phoneticKey: "b", originalVariant: "b", correctedTerm: "B", locale: "en", contextSample: nil, asrProvider: "")
        let byFreq = await db.allConfusion(orderBy: "frequency", locale: nil, limit: 10)
        XCTAssertEqual(byFreq.map(\.correctedTerm), ["B", "A"])
        let zhOnly = await db.allConfusion(orderBy: "frequency", locale: "zh", limit: 10)
        XCTAssertEqual(zhOnly.map(\.correctedTerm), ["A"])
        XCTAssertEqual(zhOnly.first?.source, "asr_transcript")
    }

    func testVariantsCodec() {
        XCTAssertEqual(VoiceCorrectionDB.decodeVariants(VoiceCorrectionDB.encodeVariants(["张山", "a\"b"])), ["张山", "a\"b"])
        XCTAssertEqual(VoiceCorrectionDB.decodeVariants("not json"), [])
    }
}
