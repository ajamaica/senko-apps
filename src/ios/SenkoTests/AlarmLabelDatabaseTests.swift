import XCTest
import SQLite3
@testable import Senko

final class AlarmLabelDatabaseTests: XCTestCase {
    private var root: URL!
    private var file: URL { root.appendingPathComponent("alarm-labels.db") }
    private let now = Date(timeIntervalSince1970: 1_700_000_100)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("alarm-label-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func sql(_ text: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK)
    }
    private func rows(_ text: String) -> [[String?]] {
        var db: OpaquePointer?, statement: OpaquePointer?
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { XCTFail("Unable to open fixture database"); return [] }
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        guard sqlite3_prepare_v2(db, text, -1, &statement, nil) == SQLITE_OK else { XCTFail("Unable to query fixture database"); return [] }
        var values: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            values.append((0..<sqlite3_column_count(statement)).map { col in sqlite3_column_text(statement, col).map { String(cString: $0) } })
        }
        return values
    }
    private func store() -> AlarmLabelDatabase { AlarmLabelDatabase(fileURL: file, now: { self.now }) }

    func testSchemaWALAndIntegerTimestampMatchExistingFormat() {
        let store = store()
        store.save("Wake", for: "ABC")
        XCTAssertEqual(rows("PRAGMA table_info(alarm_labels)"), [
            ["0", "alarm_id", "TEXT", "0", nil, "1"],
            ["1", "label", "TEXT", "1", nil, "0"],
            ["2", "created_at", "INTEGER", "0", nil, "0"],
        ])
        XCTAssertEqual(rows("PRAGMA journal_mode"), [["wal"]])
        XCTAssertEqual(rows("PRAGMA user_version"), [["0"]])
        XCTAssertEqual(rows("SELECT created_at,typeof(created_at) FROM alarm_labels"), [["1700000100", "integer"]])
    }
    func testReplaceUTF8QuotesAndEmptyLabel() {
        let store = store()
        store.save("Wake", for: "ABC")
        store.save("中文 🐈 ' quote", for: "ABC")
        store.save("", for: "missing")
        store.save("", for: "ABC")
        XCTAssertEqual(store.labels(), ["ABC": "中文 🐈 ' quote"])
    }
    func testExistingFileAndNullableTimestampAreReadWithoutMigration() throws {
        try sql("CREATE TABLE alarm_labels(alarm_id TEXT PRIMARY KEY,label TEXT NOT NULL,created_at INTEGER); INSERT INTO alarm_labels VALUES('A','Tea',1700000000),('B','Run',NULL),(NULL,'skip',NULL)")
        let store = store()
        XCTAssertEqual(store.labels(), ["A": "Tea", "B": "Run"])
        XCTAssertEqual(rows("PRAGMA user_version"), [["0"]])
    }
    func testPruneKeepsLiveAndRecentRowsAndUsesStrictSixtySecondBoundary() throws {
        let store = store()
        try sql("INSERT INTO alarm_labels VALUES('live','Keep',1),('old','Remove',1700000039),('edge','Keep',1700000040),('new','Keep',1700000100),('null','Remove',NULL)")
        store.prune(keeping: ["live"], snapshotTime: now)
        XCTAssertEqual(store.labels(), ["live": "Keep", "edge": "Keep", "new": "Keep"])
        store.prune(keeping: [], snapshotTime: now.addingTimeInterval(61))
        XCTAssertTrue(store.labels().isEmpty)
    }
    func testPruneUsesBoundIDsAndDeleteIsExact() throws {
        let store = store()
        let id = "quoted' OR 1=1 --"
        store.save("Keep", for: id)
        store.save("Other", for: "other")
        store.prune(keeping: [id], snapshotTime: now.addingTimeInterval(120))
        XCTAssertEqual(store.labels(), [id: "Keep"])
        store.remove("missing")
        XCTAssertEqual(store.labels(), [id: "Keep"])
        store.remove(id)
        XCTAssertTrue(store.labels().isEmpty)
    }
    func testReopenPreservesLabels() {
        do { let store = store(); store.save("Across launch", for: "A") }
        XCTAssertEqual(store().labels(), ["A": "Across launch"])
    }
    func testOpenFailureIsInertAndReportedWithoutLabels() {
        var failures: [String] = []
        let store = AlarmLabelDatabase(fileURL: root, report: { operation, code in failures.append("\(operation):\(code)") })
        store.save("PRIVATE LABEL", for: "A")
        store.remove("A"); store.prune(keeping: [], snapshotTime: now)
        XCTAssertTrue(store.labels().isEmpty)
        XCTAssertFalse(failures.isEmpty)
        XCTAssertFalse(failures.joined().contains("PRIVATE LABEL"))
    }
    func testStatementFailuresAreReportedWithoutLabelText() throws {
        var failures: [String] = []
        let store = AlarmLabelDatabase(fileURL: file, report: { operation, code in failures.append("\(operation):\(code)") })
        try sql("DROP TABLE alarm_labels")
        store.save("PRIVATE LABEL", for: "PRIVATE ID")
        XCTAssertTrue(store.labels().isEmpty)
        store.remove("PRIVATE ID")
        store.prune(keeping: [], snapshotTime: now)
        XCTAssertEqual(failures.count, 4)
        XCTAssertFalse(failures.joined().contains("PRIVATE"))
    }
    func testConcurrentWritesAndPrunesKeepNewRows() {
        let store = store()
        DispatchQueue.concurrentPerform(iterations: 100) { index in
            store.save("Label \(index)", for: String(index))
            store.prune(keeping: [], snapshotTime: self.now)
            _ = store.labels()
        }
        XCTAssertEqual(store.labels().count, 100)
    }
}
