import Foundation
import SQLite3
import XCTest
@testable import Senko

final class VoiceCorrectionStoreTests: XCTestCase {
    private var directory: URL!
    private var url: URL { directory.appendingPathComponent("voice-correction.db") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    func testConfidenceClampsNegativeFrequency() {
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: -4, negative: 1), 0)
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: -4, negative: 0), 0.5)
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: -4, negative: -1), 0.5)
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: .min, negative: .max), 0)
        XCTAssertEqual(VoiceCorrectionDB.confidence(frequency: .max, negative: .max), 1.0 / 3.0)
    }

    func testReopenPreservesLearningAndCursor() async throws {
        let writer = try VoiceCorrectionDB(url: url)
        await writer.upsertConfusion(phoneticKey: "example", originalVariant: "exampel", correctedTerm: "example",
                                     locale: "en", contextSample: "an exampel", asrProvider: "provider", source: "text_input")
        await writer.upsertVocabulary(term: "Senko", phoneticKey: "senko", locale: "en", posTag: "name",
                                     backgroundRank: 100, occurrences: 3, day: "2026-01-01")
        await writer.setMetaValue("vocab_last_built_at", "456")
        let reader = try VoiceCorrectionDB(url: url)
        let confusion = await reader.allConfusion(orderBy: "frequency", locale: nil, limit: 100)
        let vocabulary = await reader.allVocabulary(orderBy: "frequency", limit: 100)
        let cursor = await reader.metaValue("vocab_last_built_at")
        XCTAssertEqual(confusion.map(\.variants), [["exampel"]])
        XCTAssertEqual(confusion.map(\.source), ["text_input"])
        XCTAssertEqual(vocabulary.map(\.term), ["Senko"])
        XCTAssertEqual(vocabulary.map(\.frequency), [3])
        XCTAssertEqual(cursor, "456")
    }

    func testVocabularyRevivalRetainsIdentityAndOriginalKey() async throws {
        let db = try VoiceCorrectionDB(url: url)
        await db.upsertVocabulary(term: "Senko", phoneticKey: "first", locale: "en", posTag: "name",
                                  backgroundRank: 12, occurrences: 1, day: "2026-01-01")
        let before = await db.allVocabulary(orderBy: "frequency", limit: 10)
        XCTAssertTrue(CharDB.exec("UPDATE typed_vocabulary SET archived_at = 123", at: url))
        let hidden = await db.lookupVocabulary(phoneticKeys: ["first"], locale: "en", limit: 10)
        XCTAssertTrue(hidden.isEmpty)
        await db.upsertVocabulary(term: "Senko", phoneticKey: "second", locale: "en", posTag: nil,
                                  backgroundRank: nil, occurrences: 2, day: "2026-01-01")
        let after = await db.lookupVocabulary(phoneticKeys: ["first"], locale: "en", limit: 10)
        XCTAssertEqual(after.map(\.id), before.map(\.id))
        XCTAssertEqual(after.map(\.frequency), [3])
        XCTAssertNil(after.first?.backgroundRank)
        XCTAssertNil(after.first?.posTag)
    }

    func testAdminListsArchivedRowsButLookupsDoNot() async throws {
        let db = try VoiceCorrectionDB(url: url)
        await db.upsertConfusion(phoneticKey: "a", originalVariant: "a", correctedTerm: "A",
                                 locale: "en", contextSample: nil, asrProvider: "")
        XCTAssertTrue(CharDB.exec("UPDATE confusion_dictionary SET archived_at = 123", at: url))
        let listed = await db.allConfusion(orderBy: "lastSeen", locale: "en", limit: 10)
        let lookup = await db.lookupConfusion(phoneticKeys: ["a"], locale: "en", minConfidence: 0, limit: 10)
        XCTAssertEqual(listed.count, 1)
        XCTAssertTrue(lookup.isEmpty)
    }

    func testOrderAndTableArgumentsCannotExecuteSQL() async throws {
        let db = try VoiceCorrectionDB(url: url)
        await db.upsertVocabulary(term: "O'Reilly", phoneticKey: "o'reilly", locale: "en", posTag: nil,
                                  backgroundRank: nil, occurrences: 1, day: "2026-01-01")
        let rows = await db.allVocabulary(orderBy: "frequency; DROP TABLE typed_vocabulary; --", limit: 10)
        XCTAssertEqual(rows.map(\.term), ["O'Reilly"])
        let refused = await db.clearTable("typed_vocabulary; DROP TABLE correction_meta;")
        XCTAssertFalse(refused)
        let count = await db.rowCount(table: "typed_vocabulary")
        XCTAssertEqual(count, 1)
        let found = await db.lookupVocabulary(phoneticKeys: ["o'reilly"], locale: "en", limit: 10)
        XCTAssertEqual(found.count, 1)
    }

    func testFutureSchemaVersionAndUnknownColumnsSurvive() async throws {
        let db = try VoiceCorrectionDB(url: url)
        await db.setMetaValue("future", "keep")
        XCTAssertTrue(CharDB.exec("ALTER TABLE typed_vocabulary ADD COLUMN future_note TEXT DEFAULT 'keep'; PRAGMA user_version = 7", at: url))
        let reopened = try VoiceCorrectionDB(url: url)
        let version = await reopened.userVersion()
        let meta = await reopened.metaValue("future")
        XCTAssertEqual(version, 7)
        XCTAssertEqual(meta, "keep")
        XCTAssertTrue(CharDB.columns("typed_vocabulary", at: url).contains("future_note TEXT 0 'keep' 0"))
    }

    func testUnavailablePathDoesNotRemoveExistingDirectory() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let marker = url.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: marker)
        XCTAssertThrowsError(try VoiceCorrectionDB(url: url))
        XCTAssertEqual(try Data(contentsOf: marker), Data("keep".utf8))
    }

    func testLockedDatabaseDoesNotLoseRows() async throws {
        let db = try VoiceCorrectionDB(url: url)
        await db.setMetaValue("keep", "original")
        var blocker: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &blocker), SQLITE_OK)
        defer { sqlite3_exec(blocker, "ROLLBACK", nil, nil, nil); sqlite3_close(blocker) }
        XCTAssertEqual(sqlite3_exec(blocker, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        XCTAssertThrowsError(try VoiceCorrectionDB(url: url))
        XCTAssertEqual(CharDB.rows("SELECT value FROM correction_meta WHERE key = 'keep'", at: url), [["original"]])
    }

    func testSeparateActorsDoNotLoseConcurrentLearning() async throws {
        let first = try VoiceCorrectionDB(url: url)
        let second = try VoiceCorrectionDB(url: url)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<30 {
                group.addTask {
                    let db = index.isMultiple(of: 2) ? first : second
                    await db.upsertConfusion(phoneticKey: "a", originalVariant: "a", correctedTerm: "A",
                                             locale: "en", contextSample: nil, asrProvider: "test")
                }
            }
        }
        let rows = await first.allConfusion(orderBy: "frequency", locale: nil, limit: 100)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.frequency, 30)
    }
}
