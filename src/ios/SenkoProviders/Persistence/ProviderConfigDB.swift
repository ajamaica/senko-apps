import Foundation
import SQLite3

actor ProviderConfigDB {
    static let schemaVersion: Int32 = 2
    let database: ProviderSQLite
    private(set) var agentLoopReadFailed = false

    init(url: URL? = nil) throws {
        database = try ProviderSQLite(url: url ?? Self.defaultURL())
        ProviderDatabaseSchema.open(database)
    }
    static func defaultURL() -> URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat/provider-config.db")
    }
    static func ensureAgentLoopTable(db: OpaquePointer) {
        sqlite3_exec(db, ProviderDatabaseSchema.agentLoopSQL, nil, nil, nil)
    }
    static func ensureThinkingRulesTable(db: OpaquePointer) {
        sqlite3_exec(db, ProviderDatabaseSchema.rulesSQL, nil, nil, nil)
        sqlite3_exec(db, ProviderDatabaseSchema.ruleIndexSQL, nil, nil, nil)
    }
    func loadAllInstanceRows() -> [[String: Any]] {
        rows("SELECT \(ProviderDatabaseSchema.instanceColumns) FROM provider_instances ORDER BY sort_order ASC,created_at ASC") ?? []
    }
    func loadAllEntryRows() -> [[String: Any]] {
        rows("SELECT \(ProviderDatabaseSchema.entryColumns) FROM provider_model_entries ORDER BY provider_instance_id,sort_order ASC") ?? []
    }
    func loadAllGroupRows() -> [[String: Any]] { readGroups() }
    func instanceRow(id: String) -> [String: Any]? {
        if UUID(uuidString: id) == nil { return loadAllInstanceRows().first { $0["id"] as? String == id } }
        return rows("SELECT \(ProviderDatabaseSchema.instanceColumns) FROM provider_instances WHERE id=?", [id])?.first
    }
    func entryRow(id: String) -> [String: Any]? {
        if UUID(uuidString: id) == nil { return loadAllEntryRows().first { $0["id"] as? String == id } }
        return rows("SELECT \(ProviderDatabaseSchema.entryColumns) FROM provider_model_entries WHERE id=?", [id])?.first
    }
    func groupRow(id: String) -> [String: Any]? {
        if UUID(uuidString: id) == nil { return loadAllGroupRows().first { $0["id"] as? String == id } }
        return readGroups(id: id).first
    }
    private func readGroups(id: String? = nil) -> [[String: Any]] {
        ProviderDatabaseSchema.repairGroups(database)
        let suffix = id == nil ? " ORDER BY sort_order ASC" : " WHERE id=?"
        let values: [Any?] = id.map { [$0] } ?? []
        return rows("SELECT \(ProviderDatabaseSchema.groupColumns) FROM provider_model_groups" + suffix, values)
            ?? rows("SELECT \(ProviderDatabaseSchema.groupCoreColumns),'{}' AS removed_members_json,'{}' AS added_members_json FROM provider_model_groups" + suffix, values) ?? []
    }
    func rows(_ sql: String, _ values: [Any?] = []) -> [[String: Any]]? {
        database.query(sql, values, columns: ProviderDatabaseSchema.rowTypes)
    }
    func isEmpty() -> Bool { count("provider_instances") == 0 }
    func counts() -> (instances: Int, entries: Int, groups: Int) {
        (count("provider_instances"), count("provider_model_entries"), count("provider_model_groups"))
    }
    func count(_ table: String) -> Int {
        Int(database.query("SELECT COUNT(*) AS n FROM \(table)")?.first?["n"] as? String ?? "0") ?? 0
    }
    func localKV(_ key: String) -> String? {
        let text = database.query("SELECT value FROM provider_local_kv WHERE key=?", [key])?.first?["value"] as? String
        return text.flatMap { $0.isEmpty ? nil : $0 }
    }
    func setLegacyUuidMapKV(_ json: String) { database.execute("INSERT OR REPLACE INTO provider_local_kv(key,value) VALUES(?,?)", ["legacyUuidMap", json]) }
    func deleteInstanceRow(id: String) { database.execute("DELETE FROM provider_instances WHERE id=?", [id]) }
    func deleteEntryRow(id: String) { database.execute("DELETE FROM provider_model_entries WHERE id=?", [id]) }
    func deleteGroupRow(id: String) { database.execute("DELETE FROM provider_model_groups WHERE id=?", [id]) }
    static func encodeMemberTimestamps(_ map: [String: Date]) -> String {
        guard !map.isEmpty, let data = try? JSONSerialization.data(withJSONObject: map.mapValues(\.timeIntervalSince1970), options: [.sortedKeys]),
              let result = String(data: data, encoding: .utf8) else { return "{}" }
        return result
    }
    static func decodeMemberTimestamps(_ json: String?) -> [String: Date] {
        guard let json, let data = json.data(using: .utf8), let values = try? JSONDecoder().decode([String: Double].self, from: data) else { return [:] }
        return values.mapValues(Date.init(timeIntervalSince1970:))
    }
    func insert(_ table: String, columns: String, values: [Any?]) {
        let placeholders = Array(repeating: "?", count: values.count).joined(separator: ",")
        if table == "provider_instances" {
            // REPLACE deletes the parent before inserting; that would cascade into its models.
            let updates = columns.split(separator: ",").filter { $0 != "id" }.map { "\($0)=excluded.\($0)" }.joined(separator: ",")
            database.execute("INSERT INTO \(table)(\(columns)) VALUES(\(placeholders)) ON CONFLICT(id) DO UPDATE SET \(updates)", values)
        } else {
            database.execute("INSERT OR REPLACE INTO \(table)(\(columns)) VALUES(\(placeholders))", values)
        }
    }
    func sortValue(_ value: Int) -> Int { Int(Int32(truncatingIfNeeded: value)) }
    func readAgentLoop() -> (entries: [String], groups: [String]) {
        guard let result = database.query("SELECT kind,target_id FROM provider_agent_loop_ids ORDER BY sort_order ASC") else {
            agentLoopReadFailed = true
            return ([], [])
        }
        agentLoopReadFailed = false
        return (result.filter { $0["kind"] as? String == "entry" }.compactMap { $0["target_id"] as? String },
                result.filter { $0["kind"] as? String == "group" }.compactMap { $0["target_id"] as? String })
    }
}
