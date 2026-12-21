import Foundation
import SQLite3
import XCTest
@testable import Senko

/// Shared plumbing for the black-box characterization suites.
///
/// These suites pin what the app writes and prints, so a clean-room rewrite
/// can be checked against them. Helpers here only observe (SQLite rows, files,
/// JSON) or drive public/internal entry points; none of them restate how the
/// code under test computes its results.
enum CharDB {
    static var library: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    }

    static var senkoChat: URL { library.appendingPathComponent("SenkoChat", isDirectory: true) }

    static func rows(_ sql: String, at url: URL) -> [[String?]] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [[String?]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let n = sqlite3_column_count(stmt)
            out.append((0..<n).map { col in
                sqlite3_column_type(stmt, col) == SQLITE_NULL
                    ? nil : String(cString: sqlite3_column_text(stmt, col))
            })
        }
        return out
    }

    @discardableResult
    static func exec(_ sql: String, at url: URL) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return false }
        defer { sqlite3_close(db) }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    /// `PRAGMA table_info` rendered as `name type notnull default pk`, in column order.
    static func columns(_ table: String, at url: URL) -> [String] {
        rows("PRAGMA table_info(\(table))", at: url).map { r in
            [r[1] ?? "", r[2] ?? "", r[3] ?? "", r[4] ?? "NULL", r[5] ?? ""].joined(separator: " ")
        }
    }

    static func indexNames(_ table: String, at url: URL) -> [String] {
        rows("SELECT name FROM sqlite_master WHERE type='index' AND tbl_name='\(table)' AND name NOT LIKE 'sqlite_autoindex%' ORDER BY name",
             at: url).compactMap { $0.first ?? nil }
    }
}

enum CharJSON {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func object(_ text: String) -> [String: Any]? {
        object(Data(text.utf8))
    }

    static func any(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    static func sortedKeys(_ dict: [String: Any]?) -> [String] {
        (dict ?? [:]).keys.sorted()
    }
}

/// Runs the `senko-config` native tool exactly as the guest would: argv in,
/// bytes on stdout/stderr and an exit code out. The tool blocks its calling
/// thread until main-actor work (and the confirmation sheet) resolves, so it
/// runs on a background queue while the test keeps the main actor free and
/// plays the user's part at the sheet.
@MainActor
enum ConfigCLI {
    enum Sheet {
        /// Do not touch the sheet (reads, or requests expected to fail before it).
        case untouched
        /// Tap Apply with every row left on.
        case approveAll
        /// Tap Apply with the given per-row toggles.
        case approve([Bool])
        /// Tap Cancel.
        case cancel
    }

    struct Result {
        var exit: Int32
        var stdout: String
        var stderr: String
        /// Rows the sheet showed, as (verb, path, old, new), when one appeared.
        var sheetRows: [(verb: String, path: String, old: String, new: String)] = []
        var sheetCaption: String?

        var json: [String: Any]? { CharJSON.object(stdout) }
    }

    static func run(_ args: [String], stdin: String? = nil, sheet: Sheet = .untouched,
                    timeout: TimeInterval = 30) async -> Result {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("senko-config-cli-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let outURL = dir.appendingPathComponent("out")
        let errURL = dir.appendingPathComponent("err")
        let inURL = dir.appendingPathComponent("in")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        FileManager.default.createFile(atPath: inURL.path, contents: Data((stdin ?? "").utf8))
        let outFD = open(outURL.path, O_WRONLY)
        let errFD = open(errURL.path, O_WRONLY)
        let inFD = open(inURL.path, O_RDONLY)

        let call = NativeToolCall(tool: ConfigTool.name, argv: [ConfigTool.name] + args,
                                  stdin: inFD, stdout: outFD, stderr: errFD)
        final class Box: @unchecked Sendable { var code: Int32?; let lock = NSLock() }
        let box = Box()
        DispatchQueue.global(qos: .userInitiated).async {
            let code = ConfigTool.run(call)
            box.lock.withLock { box.code = code }
        }

        var result = Result(exit: -1, stdout: "", stderr: "")
        let gate = ConfigConfirmationGate.shared
        var answered = false
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let done = box.lock.withLock { box.code }
            if let done { result.exit = done; break }
            if !answered, let pending = gate.pending {
                result.sheetRows = pending.items.map { ($0.verb, $0.path, $0.oldDisplay, $0.newDisplay) }
                result.sheetCaption = pending.caption
                switch sheet {
                case .untouched:
                    break
                case .approveAll:
                    answered = true
                    gate.userApprove(items: pending.items)
                case .approve(let toggles):
                    answered = true
                    var items = pending.items
                    for i in items.indices where i < toggles.count { items[i].isApproved = toggles[i] }
                    gate.userApprove(items: items)
                case .cancel:
                    answered = true
                    gate.userReject()
                }
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        close(outFD); close(errFD); close(inFD)
        result.stdout = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
        result.stderr = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
        return result
    }
}

enum CharTemp {
    static func directory(_ label: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("char-\(label)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Generic-password Keychain lookups by service/account, used to observe
/// where a store put a secret without going through the store's own reader.
enum CharKeychain {
    static func data(service: String, account: String, synchronizable: Bool? = nil) -> Data? {
        firstMatch(item(service: service, account: account, synchronizable: synchronizable), returning: kSecReturnData) as? Data
    }

    static func attributes(service: String, account: String) -> [String: Any]? {
        firstMatch(item(service: service, account: account), returning: kSecReturnAttributes) as? [String: Any]
    }

    static func delete(service: String, account: String) {
        SenkoKeychain.delete(stringKeyed(item(service: service, account: account)))
    }

    /// The generic-password item at service/account. With `synchronizable` nil it matches the
    /// iCloud-synced copy and the device-only copy alike.
    private static func item(service: String, account: String, synchronizable: Bool? = nil) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: synchronizable.map { $0 as Any } ?? kSecAttrSynchronizableAny,
        ]
    }

    /// The first item matching `query`, returned as `returnKey` asks (data or attributes).
    private static func firstMatch(_ query: [CFString: Any], returning returnKey: CFString) -> AnyObject? {
        var query = stringKeyed(query)
        query[returnKey as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SenkoKeychain.copyMatching(query, &out) == errSecSuccess ? out : nil
    }

    private static func stringKeyed(_ dict: [CFString: Any]) -> [String: Any] {
        Dictionary(uniqueKeysWithValues: dict.map { ($0.key as String, $0.value) })
    }
}
