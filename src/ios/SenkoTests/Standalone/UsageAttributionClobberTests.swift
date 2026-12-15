import CryptoKit
import Foundation
import SQLite3

// Public behavior frozen before authorship; original SQL bodies were not displayed.
let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
let brokenSQL = "UPDATE messages SET parts_json=?1, model_id=?2 WHERE id=?3"
let fixedSQL = "UPDATE messages SET parts_json=?1, model_id=COALESCE(?2,model_id) WHERE id=?3"
var failures = 0
var checks = 0

func check(_ condition: Bool, _ label: String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAILED: \(label)")
    }
}
func equal(_ actual: String?, _ expected: String?, _ label: String) {
    check(actual == expected, label)
}
func makeDB() -> OpaquePointer {
    var database: OpaquePointer?
    guard sqlite3_open(":memory:", &database) == SQLITE_OK, let database else {
        fatalError("Owned attribution database could not open")
    }
    let schema = """
        CREATE TABLE messages (
          id TEXT PRIMARY KEY,
          parts_json TEXT,
          model_id TEXT,
          model_display_name TEXT,
          provider_type TEXT,
          provider_instance_id TEXT
        );
        INSERT INTO messages(id) VALUES ('m1');
        """
    guard sqlite3_exec(database, schema, nil, nil, nil) == SQLITE_OK else {
        sqlite3_close(database)
        fatalError("Owned attribution schema could not initialize")
    }
    return database
}
func column(_ db: OpaquePointer, _ col: String) -> String? {
    guard
        ["id", "parts_json", "model_id", "model_display_name", "provider_type", "provider_instance_id"]
            .contains(col)
    else { return nil }
    var query: OpaquePointer?
    guard sqlite3_prepare_v2(db, "SELECT \(col) FROM messages WHERE id='m1'", -1, &query, nil) == SQLITE_OK
    else { return nil }
    defer { sqlite3_finalize(query) }
    guard sqlite3_step(query) == SQLITE_ROW, sqlite3_column_type(query, 0) != SQLITE_NULL,
        let bytes = sqlite3_column_text(query, 0)
    else { return nil }
    return String(cString: bytes)
}
func merge(_ db: OpaquePointer, sql: String, partsJson: String, modelId: String?) {
    var update: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &update, nil) == SQLITE_OK else {
        check(false, "owned merge preparation")
        return
    }
    defer { sqlite3_finalize(update) }
    _ = partsJson.withCString { sqlite3_bind_text(update, 1, $0, -1, SQLITE_TRANSIENT) }
    if let modelId {
        _ = modelId.withCString { sqlite3_bind_text(update, 2, $0, -1, SQLITE_TRANSIENT) }
    } else {
        sqlite3_bind_null(update, 2)
    }
    _ = "m1".withCString { sqlite3_bind_text(update, 3, $0, -1, SQLITE_TRANSIENT) }
    check(sqlite3_step(update) == SQLITE_DONE, "owned merge execution")
}

let ownedUsageFields = [
    "parts_json", "model_id", "model_display_name", "provider_type", "provider_instance_id",
]
func ownedUsageSnapshot(_ db: OpaquePointer) -> [String: Any] {
    Dictionary(uniqueKeysWithValues: ownedUsageFields.map { ($0, column(db, $0) as Any? ?? NSNull()) })
}
func ownedObserveUsage(_ row: [String: Any]) -> [String: Any] {
    let db = makeDB()
    defer { sqlite3_close(db) }
    let filename = sqlite3_db_filename(db, "main").map { String(cString: $0) } ?? ""
    guard filename.isEmpty else { return ["precondition": "in-memory database required"] }
    var statement: OpaquePointer?
    let command =
        "UPDATE messages SET parts_json=?,model_id=?,model_display_name=?,provider_type=?,provider_instance_id=?"
    let prepared = sqlite3_prepare_v2(db, command, -1, &statement, nil)
    guard prepared == SQLITE_OK else { return ["prepare": prepared] }
    let initial = row["initial"] as! [String: Any]
    for (index, key) in ownedUsageFields.enumerated() {
        if let value = initial[key] as? String {
            _ = value.withCString { sqlite3_bind_text(statement, Int32(index + 1), $0, -1, SQLITE_TRANSIENT) }
        } else {
            sqlite3_bind_null(statement, Int32(index + 1))
        }
    }
    let seeded = sqlite3_step(statement)
    sqlite3_finalize(statement)
    guard seeded == SQLITE_DONE else { return ["seed": seeded] }
    let failuresBefore = failures
    var snapshots = [ownedUsageSnapshot(db)]
    for step in row["steps"] as! [[String: Any]] {
        merge(
            db, sql: step["sql"] as? String ?? (step["variant"] as! String == "fixed" ? fixedSQL : brokenSQL),
            partsJson: step["parts"] as! String, modelId: step["model"] as? String)
        snapshots.append(ownedUsageSnapshot(db))
    }
    return ["snapshots": snapshots, "newFailures": failures - failuresBefore]
}

// Explicit independently authored controls, followed by the complete frozen replay.
let ownedControl = makeDB()
merge(ownedControl, sql: brokenSQL, partsJson: "[]", modelId: "owned-control")
merge(ownedControl, sql: fixedSQL, partsJson: "[]", modelId: nil)
equal(column(ownedControl, "model_id"), "owned-control", "missing incoming attribution preserves prior model")
merge(ownedControl, sql: brokenSQL, partsJson: "[]", modelId: nil)
equal(column(ownedControl, "model_id"), nil, "legacy clobber control remains distinguishable")
sqlite3_close(ownedControl)

do {
    let location =
        ProcessInfo.processInfo.environment["OWNED_USAGE_CONTRACTS"].map { URL(fileURLWithPath: $0) }
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
            "UsageAttributionContracts.json")
    let bytes = try Data(contentsOf: location)
    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    guard digest == "f1883e02e58fe81924d18fc5ff5d4fa55d312a40a7420eaf6a8f6ef56dc52f32" else {
        throw NSError(domain: "OwnedUsageFixture", code: 1)
    }
    let payload = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
    let rows = payload["cases"] as! [[String: Any]]
    let expected = payload["expected"] as! [String: Any]
    check(rows.count == 1304 && expected.count == 1304, "frozen fixture count")
    for row in rows {
        let name = row["name"] as! String
        guard let frozen = expected[name] else { throw NSError(domain: "OwnedUsageFixture", code: 2) }
        let observed = ownedObserveUsage(row)
        let actualBytes = try JSONSerialization.data(withJSONObject: observed, options: [.sortedKeys])
        let expectedBytes = try JSONSerialization.data(withJSONObject: frozen, options: [.sortedKeys])
        check(actualBytes == expectedBytes, name)
    }
    print("OWNED_USAGE_ATTRIBUTION_REPLAY cases=\(rows.count) failures=\(failures)")
} catch {
    failures += 1
    print("Owned usage fixture failure: \(error)")
}
exit(failures == 0 ? 0 : 1)
