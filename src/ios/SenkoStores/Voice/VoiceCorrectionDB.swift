import Foundation
import SQLite3

struct ConfusionRow: Sendable {
    let id: String
    let phoneticKey: String
    let variants: [String]
    let correctedTerm: String
    let locale: String
    let frequency: Int
    let negativeFeedbackCount: Int
    let confidence: Double
    let lastSeen: Double
    var source: String = "asr_transcript"
}

struct VocabularyRow: Sendable {
    let id: String
    let term: String
    let phoneticKey: String
    let locale: String
    let posTag: String?
    let frequency: Int
    let distinctDays: Int
    let backgroundRank: Int?
    let lastSeen: Double
    let source: String
}

/// Actor-owned storage for learned speech corrections. Column names and row
/// formats are shared with existing installations, backups, and diagnostics.
actor VoiceCorrectionDB {
    static let schemaVersion: Int32 = 1
    static let shared: VoiceCorrectionDB? = {
        do { return try VoiceCorrectionDB(url: defaultURL()) }
        catch {
            AppLogger(category: "VoiceCorrectionDB").error("Voice learning storage unavailable: \(error)")
            return nil
        }
    }()

    private let connection: LearningConnection
    private let location: URL
    private static let confusionColumns = "id, original_phonetic_key, original_variants, corrected_term, locale, frequency, negative_feedback_count, confidence, last_seen, source"
    private static let vocabularyColumns = "id, term, phonetic_key, locale, pos_tag, frequency, distinct_days, background_rank, last_seen, source"
    private static let adminTables: Set<String> = ["confusion_dictionary", "typed_vocabulary", "correction_events"]

    init(url: URL? = nil) throws {
        let url = url ?? Self.defaultURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        location = url
        connection = try LearningConnection(url: url)
    }

    static func defaultURL() -> URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat", isDirectory: true)
            .appendingPathComponent("voice-correction.db")
    }

    static func confidence(frequency: Int32, negative: Int32) -> Double {
        let positive = Double(max(0, frequency))
        let total = positive + 2 * Double(max(0, negative))
        return total == 0 ? 0.5 : positive / total
    }

    static func dayKey(from timestamp: Double) -> String {
        guard timestamp != 0 else { return "" }
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    static func encodeVariants(_ variants: [String]) -> String {
        guard let data = try? JSONEncoder().encode(variants) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    static func decodeVariants(_ text: String) -> [String] {
        (try? JSONDecoder().decode([String].self, from: Data(text.utf8))) ?? []
    }

    func dbPath() -> String { location.path }
    func userVersion() -> Int32 { Int32(clamping: read("PRAGMA user_version").first?.first?.integer ?? -1) }

    func upsertConfusion(phoneticKey: String, originalVariant: String, correctedTerm: String,
                         locale: String, contextSample: String?, asrProvider: String,
                         source: String = "asr_transcript") {
        write {
            try connection.transaction {
                let match = try connection.run("SELECT \(Self.confusionColumns) FROM confusion_dictionary WHERE original_phonetic_key = ? AND corrected_term = ? AND locale = ? LIMIT 1",
                                               [.text(phoneticKey), .text(correctedTerm), .text(locale)]).first
                let now = LearningValue.real(Date().timeIntervalSince1970)
                if let match {
                    let old = Self.confusion(match)
                    var variants = old.variants
                    if !variants.contains(originalVariant) { variants.append(originalVariant) }
                    try connection.run("UPDATE confusion_dictionary SET original_variants = ?, frequency = ?, confidence = ?, last_seen = ?, context_before_sample = ?, archived_at = NULL WHERE id = ?",
                                       [.text(Self.encodeVariants(variants)), .number(old.frequency + 1),
                                        .real(Self.confidence(frequency: Int32(clamping: old.frequency + 1), negative: Int32(clamping: old.negativeFeedbackCount))),
                                        now, .optional(contextSample), .text(old.id)])
                } else {
                    try connection.run("INSERT INTO confusion_dictionary (id, original_phonetic_key, original_variants, corrected_term, locale, frequency, negative_feedback_count, confidence, context_before_sample, asr_provider, source, last_seen) VALUES (?, ?, ?, ?, ?, 1, 0, 1.0, ?, ?, ?, ?)",
                                       [.text(UUID().uuidString), .text(phoneticKey), .text(Self.encodeVariants([originalVariant])),
                                        .text(correctedTerm), .text(locale), .optional(contextSample), .text(asrProvider), .text(source), now])
                }
            }
        }
    }

    func lookupConfusion(phoneticKeys: [String], locale: String, minConfidence: Double, limit: Int) -> [ConfusionRow] {
        guard !phoneticKeys.isEmpty else { return [] }
        return read("SELECT \(Self.confusionColumns) FROM confusion_dictionary WHERE original_phonetic_key IN (\(Self.slots(phoneticKeys.count))) AND locale = ? AND archived_at IS NULL AND confidence >= ? ORDER BY confidence DESC, frequency DESC LIMIT ?",
                    phoneticKeys.map(LearningValue.text) + [.text(locale), .real(minConfidence), .number(limit)]).map(Self.confusion)
    }

    struct VocabularyUpdate: Sendable {
        let term: String
        let phoneticKey: String
        let locale: String
        let posTag: String?
        let backgroundRank: Int?
        let occurrences: Int
        let day: String
    }

    func upsertVocabulary(term: String, phoneticKey: String, locale: String, posTag: String?,
                          backgroundRank: Int?, occurrences: Int, day: String) {
        write {
            try connection.transaction {
                try upsertVocabularyRow(VocabularyUpdate(term: term, phoneticKey: phoneticKey, locale: locale,
                    posTag: posTag, backgroundRank: backgroundRank, occurrences: occurrences, day: day))
            }
        }
    }

    /// Learning counts and the replay cursor are one commit. A revoked permit,
    /// cancellation or SQLite failure rolls back every increment in this build.
    func applyVocabularyBuild(_ updates: [VocabularyUpdate], cursor: Double, builtAt: Double,
                              shouldContinue: @Sendable () -> Bool) -> Bool {
        do {
            try connection.transaction {
                func checkPermit() throws {
                    guard !Task.isCancelled, shouldContinue() else { throw CancellationError() }
                }
                try checkPermit()
                for update in updates {
                    try checkPermit()
                    try upsertVocabularyRow(update)
                }
                try checkPermit()
                for (key, value) in [("vocab_last_built_at", cursor), ("vocab_last_build_time", builtAt)] {
                    try connection.run("INSERT INTO correction_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                                       [.text(key), .text(String(value))])
                }
                try checkPermit()
            }
            return true
        } catch is CancellationError { return false }
        catch { report(error); return false }
    }

    private func upsertVocabularyRow(_ update: VocabularyUpdate) throws {
        let term = update.term, phoneticKey = update.phoneticKey, locale = update.locale
        let posTag = update.posTag, backgroundRank = update.backgroundRank, occurrences = update.occurrences, day = update.day
        let match = try connection.run("SELECT \(Self.vocabularyColumns) FROM typed_vocabulary WHERE term = ? AND locale = ? LIMIT 1",
                                       [.text(term), .text(locale)]).first
        let now = LearningValue.real(Date().timeIntervalSince1970)
        if let match {
            let old = Self.vocabulary(match)
            let days = old.distinctDays + (Self.dayKey(from: old.lastSeen) == day ? 0 : 1)
            try connection.run("UPDATE typed_vocabulary SET frequency = ?, distinct_days = ?, last_seen = ?, pos_tag = ?, background_rank = ?, archived_at = NULL WHERE id = ?",
                               [.number(old.frequency + occurrences), .number(days), now, .optional(posTag),
                                backgroundRank.map(LearningValue.number) ?? .null, .text(old.id)])
        } else {
            try connection.run("INSERT INTO typed_vocabulary (id, term, phonetic_key, locale, pos_tag, frequency, distinct_days, background_rank, last_seen, source) VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?, 'typed')",
                               [.text(UUID().uuidString), .text(term), .text(phoneticKey), .text(locale), .optional(posTag),
                                .number(occurrences), backgroundRank.map(LearningValue.number) ?? .null, now])
        }
    }

    func lookupVocabulary(phoneticKeys: [String], locale: String, limit: Int) -> [VocabularyRow] {
        guard !phoneticKeys.isEmpty else { return [] }
        return read("SELECT \(Self.vocabularyColumns) FROM typed_vocabulary WHERE phonetic_key IN (\(Self.slots(phoneticKeys.count))) AND locale = ? AND archived_at IS NULL ORDER BY frequency DESC LIMIT ?",
                    phoneticKeys.map(LearningValue.text) + [.text(locale), .number(limit)]).map(Self.vocabulary)
    }

    func metaValue(_ key: String) -> String? {
        read("SELECT value FROM correction_meta WHERE key = ?", [.text(key)]).first?.first?.string
    }

    func setMetaValue(_ key: String, _ value: String) {
        write { try connection.run("INSERT INTO correction_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(key), .text(value)]) }
    }

    func recordCorrectionEvent(original: String, corrected: String, outcome: String, sourceSummary: String?) {
        write {
            try connection.run("INSERT INTO correction_events (id, created_at, original, corrected, outcome, source_summary) VALUES (?, ?, ?, ?, ?, ?)",
                               [.text(UUID().uuidString), .real(Date().timeIntervalSince1970), .text(original), .text(corrected), .text(outcome), .optional(sourceSummary)])
        }
    }

    func correctionEventCounts(sinceDays: Int) -> [String: Int] {
        let cutoff = Date().timeIntervalSince1970 - Double(sinceDays) * 86400
        return Dictionary(uniqueKeysWithValues: read("SELECT outcome, COUNT(*) FROM correction_events WHERE created_at >= ? GROUP BY outcome", [.real(cutoff)]).map { ($0[0].string ?? "", $0[1].integer) })
    }

    func allConfusion(orderBy: String, locale: String?, limit: Int) -> [ConfusionRow] {
        let order = orderBy == "frequency" ? "frequency" : (["lastSeen", "last_seen"].contains(orderBy) ? "last_seen" : "confidence")
        let filter = locale == nil ? "" : " WHERE locale = ?"
        return read("SELECT \(Self.confusionColumns) FROM confusion_dictionary\(filter) ORDER BY \(order) DESC LIMIT ?",
                    (locale.map { [LearningValue.text($0)] } ?? []) + [.number(limit)]).map(Self.confusion)
    }

    func allVocabulary(orderBy: String, limit: Int) -> [VocabularyRow] {
        let order = ["lastSeen", "last_seen"].contains(orderBy) ? "last_seen" : "frequency"
        return read("SELECT \(Self.vocabularyColumns) FROM typed_vocabulary ORDER BY \(order) DESC LIMIT ?", [.number(limit)]).map(Self.vocabulary)
    }

    func rowCount(table: String) -> Int {
        guard Self.adminTables.contains(table) else { return 0 }
        return read("SELECT COUNT(*) FROM \(table)").first?.first?.integer ?? 0
    }

    @discardableResult
    func clearTable(_ table: String) -> Bool {
        guard Self.adminTables.contains(table) else { return false }
        do { try connection.run("DELETE FROM \(table)"); return true }
        catch { report(error); return false }
    }

    private func read(_ sql: String, _ values: [LearningValue] = []) -> [[LearningValue]] {
        do { return try connection.run(sql, values) }
        catch { report(error); return [] }
    }

    private func write<T>(_ operation: () throws -> T) {
        do { _ = try operation() } catch { report(error) }
    }

    private func report(_ error: Error) {
        AppLogger(category: "VoiceCorrectionDB").error("Voice learning storage operation failed: \(error)")
    }

    private static func slots(_ count: Int) -> String { Array(repeating: "?", count: count).joined(separator: ",") }

    private static func confusion(_ row: [LearningValue]) -> ConfusionRow {
        ConfusionRow(id: row[0].string ?? "", phoneticKey: row[1].string ?? "", variants: decodeVariants(row[2].string ?? ""),
                     correctedTerm: row[3].string ?? "", locale: row[4].string ?? "", frequency: row[5].integer,
                     negativeFeedbackCount: row[6].integer, confidence: row[7].double, lastSeen: row[8].double,
                     source: row[9].string ?? "asr_transcript")
    }

    private static func vocabulary(_ row: [LearningValue]) -> VocabularyRow {
        VocabularyRow(id: row[0].string ?? "", term: row[1].string ?? "", phoneticKey: row[2].string ?? "",
                      locale: row[3].string ?? "", posTag: row[4].string, frequency: row[5].integer,
                      distinctDays: row[6].integer, backgroundRank: row[7].isNull ? nil : row[7].integer,
                      lastSeen: row[8].double, source: row[9].string ?? "typed")
    }
}

private enum LearningValue {
    case null, text(String), number(Int), real(Double)
    static func optional(_ value: String?) -> Self { value.map(Self.text) ?? .null }
    var isNull: Bool { if case .null = self { return true }; return false }
    var string: String? { if case let .text(value) = self { return value }; return nil }
    var integer: Int { if case let .number(value) = self { return value }; return 0 }
    var double: Double {
        switch self { case let .real(value): return value; case let .number(value): return Double(value); default: return 0 }
    }
}

/// All use is confined to the owning actor, including statement lifetimes.
private final class LearningConnection {
    private var handle: OpaquePointer?
    private struct Failure: Error { let code: Int32 }

    init(url: URL) throws {
        do { try open(url) }
        catch let error as Failure where error.code == SQLITE_CORRUPT || error.code == SQLITE_NOTADB {
            // Only confirmed corruption permits recovery. Locks, permissions,
            // full disks, and migration errors must never destroy learning data.
            close()
            for suffix in ["", "-wal", "-shm"] {
                let path = url.path + suffix
                if FileManager.default.fileExists(atPath: path) { try FileManager.default.removeItem(atPath: path) }
            }
            do { try open(url) } catch { close(); throw error }
        } catch { close(); throw error }
    }

    deinit { close() }
    private func close() { if let handle { sqlite3_close(handle) }; handle = nil }

    private func open(_ url: URL) throws {
        let status = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard status == SQLITE_OK else { throw Failure(code: status) }
        sqlite3_busy_timeout(handle, 1000)
        try run("PRAGMA auto_vacuum = INCREMENTAL")
        try run("PRAGMA journal_mode = WAL")
        try run("PRAGMA synchronous = NORMAL")
        let version = try run("PRAGMA user_version").first?.first?.integer ?? 0
        try transaction {
            for (table, column, definition) in [
                ("confusion_dictionary", "archived_at", "REAL DEFAULT NULL"),
                ("typed_vocabulary", "archived_at", "REAL DEFAULT NULL"),
                ("confusion_dictionary", "source", "TEXT NOT NULL DEFAULT 'asr_transcript'")
            ] {
                let columns = try run("PRAGMA table_info(\(table))").compactMap { $0[1].string }
                if !columns.isEmpty && !columns.contains(column) { try run("ALTER TABLE \(table) ADD COLUMN \(column) \(definition)") }
            }
            if version < Int(VoiceCorrectionDB.schemaVersion) {
                for statement in Self.schema { try run(statement) }
                try run("PRAGMA user_version = 1")
            }
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try body(); try run("COMMIT") }
        catch { _ = try? run("ROLLBACK"); throw error }
    }

    @discardableResult
    func run(_ sql: String, _ values: [LearningValue] = []) throws -> [[LearningValue]] {
        var statement: OpaquePointer?
        let preparation = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard preparation == SQLITE_OK else { throw Failure(code: preparation) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case .null: status = sqlite3_bind_null(statement, index)
            case let .number(value): status = sqlite3_bind_int64(statement, index, Int64(value))
            case let .real(value): status = sqlite3_bind_double(statement, index, value)
            case let .text(value):
                status = value.withCString { sqlite3_bind_text(statement, index, $0, Int32(value.utf8.count), transient) }
            }
            guard status == SQLITE_OK else { throw Failure(code: status) }
        }
        var result: [[LearningValue]] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return result }
            guard status == SQLITE_ROW else { throw Failure(code: status) }
            result.append((0..<sqlite3_column_count(statement)).map { index in
                switch sqlite3_column_type(statement, index) {
                case SQLITE_INTEGER: return .number(Int(sqlite3_column_int64(statement, index)))
                case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, index))
                case SQLITE_TEXT:
                    let count = Int(sqlite3_column_bytes(statement, index))
                    return .text(String(decoding: UnsafeBufferPointer(start: sqlite3_column_text(statement, index), count: count), as: UTF8.self))
                default: return .null
                }
            })
        }
    }

    private static let schema = [
        """
        CREATE TABLE IF NOT EXISTS confusion_dictionary (
          id TEXT PRIMARY KEY, original_phonetic_key TEXT NOT NULL, original_variants TEXT NOT NULL,
          corrected_term TEXT NOT NULL, locale TEXT NOT NULL, frequency INTEGER NOT NULL DEFAULT 1,
          negative_feedback_count INTEGER NOT NULL DEFAULT 0, confidence REAL NOT NULL DEFAULT 0.5,
          context_before_sample TEXT, asr_provider TEXT NOT NULL DEFAULT '',
          source TEXT NOT NULL DEFAULT 'asr_transcript', last_seen REAL NOT NULL, archived_at REAL,
          device_id TEXT, last_synced_at REAL)
        """,
        "CREATE INDEX IF NOT EXISTS idx_confusion_phonetic ON confusion_dictionary(original_phonetic_key)",
        "CREATE INDEX IF NOT EXISTS idx_confusion_locale ON confusion_dictionary(locale)",
        "CREATE INDEX IF NOT EXISTS idx_confusion_confidence ON confusion_dictionary(confidence DESC)",
        """
        CREATE TABLE IF NOT EXISTS typed_vocabulary (
          id TEXT PRIMARY KEY, term TEXT NOT NULL, phonetic_key TEXT NOT NULL, locale TEXT NOT NULL,
          pos_tag TEXT, frequency INTEGER NOT NULL DEFAULT 1, distinct_days INTEGER NOT NULL DEFAULT 1,
          background_rank INTEGER, last_seen REAL NOT NULL, source TEXT NOT NULL DEFAULT 'typed', archived_at REAL)
        """,
        "CREATE INDEX IF NOT EXISTS idx_vocab_phonetic ON typed_vocabulary(phonetic_key)",
        "CREATE TABLE IF NOT EXISTS correction_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)",
        """
        CREATE TABLE IF NOT EXISTS correction_events (
          id TEXT PRIMARY KEY, created_at REAL NOT NULL, original TEXT NOT NULL,
          corrected TEXT NOT NULL, outcome TEXT NOT NULL, source_summary TEXT)
        """,
        "CREATE INDEX IF NOT EXISTS idx_events_created ON correction_events(created_at DESC)"
    ]
}
