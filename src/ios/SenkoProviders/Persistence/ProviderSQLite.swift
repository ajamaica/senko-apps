import Foundation
import SQLite3

// Owned by one ProviderConfigDB actor. Opening and closing also stay with this owner.
final class ProviderSQLite: @unchecked Sendable {
    let handle: OpaquePointer
    private var statements: [String: OpaquePointer]?
    private let logger = AppLogger(category: "ProviderDatabase")
    enum Column { case text, optionalText, map, boolean, integer, optionalInteger, real, optionalReal, nullableText }
    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var opened: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard status == SQLITE_OK, let opened else {
            if let opened { sqlite3_close(opened) }
            throw NSError(domain: "ProviderDatabase", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Could not open the provider database."])
        }
        handle = opened
    }
    deinit {
        for statement in statements?.values ?? Dictionary<String, OpaquePointer>().values { sqlite3_finalize(statement) }
        sqlite3_close(handle)
    }
    func beginStatementBatch() { statements = [:] }
    func endStatementBatch() {
        for statement in statements?.values ?? Dictionary<String, OpaquePointer>().values { sqlite3_finalize(statement) }
        statements = nil
    }
    private func release(_ statement: OpaquePointer) {
        if statements == nil { sqlite3_finalize(statement) }
        else { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
    }

    @discardableResult func execute(_ sql: String, _ values: [Any?] = []) -> Bool {
        guard let statement = prepare(sql, values) else { return false }
        defer { release(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else { report(); return false }
        return true
    }

    func query(_ sql: String, _ values: [Any?] = [], columns: [String: Column] = [:]) -> [[String: Any]]? {
        guard let statement = prepare(sql, values) else { return nil }
        defer { release(statement) }
        var result: [[String: Any]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: [String: Any] = [:]
            for index in 0..<sqlite3_column_count(statement) {
                let key = String(cString: sqlite3_column_name(statement, index))
                let isNull = sqlite3_column_type(statement, index) == SQLITE_NULL
                let text = sqlite3_column_text(statement, index).map { String(cString: $0) }
                switch columns[key] ?? .text {
                case .text: row[key] = text ?? ""
                case .map: row[key] = text ?? "{}"
                case .optionalText: row[key] = (text.flatMap { $0.isEmpty ? nil : $0 } as String?) as Any
                case .nullableText: if let text { row[key] = text }
                case .boolean: row[key] = sqlite3_column_int(statement, index) != 0
                case .integer: row[key] = Int(sqlite3_column_int(statement, index))
                case .optionalInteger: row[key] = (isNull ? nil : Int(sqlite3_column_int64(statement, index))) as Int? as Any
                case .real: row[key] = sqlite3_column_double(statement, index)
                case .optionalReal: row[key] = (isNull ? nil : sqlite3_column_double(statement, index)) as Double? as Any
                }
            }
            result.append(row)
        }
        return result
    }

    private func prepare(_ sql: String, _ values: [Any?]) -> OpaquePointer? {
        var prepared = statements?[sql]
        if prepared == nil {
            guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else { report(); return nil }
            if statements != nil { statements?[sql] = prepared }
        }
        guard let statement = prepared else { return nil }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let text as String:
                _ = text.withCString { sqlite3_bind_text(statement, index, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            case let number as Bool: sqlite3_bind_int(statement, index, number ? 1 : 0)
            case let number as Int: sqlite3_bind_int64(statement, index, Int64(number))
            case let number as Double: sqlite3_bind_double(statement, index, number)
            default: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }
    private func report() { logger.error("Provider database operation failed: \(String(cString: sqlite3_errmsg(handle)))") }
}
