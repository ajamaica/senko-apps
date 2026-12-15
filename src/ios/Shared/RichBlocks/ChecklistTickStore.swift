import CryptoKit
import Foundation

/// Local tick state for checklists. Contract: src/shared/blocks/checklist/README.md ("Ticking").
protocol ChecklistTickStoring: AnyObject {
    /// Stored ticks for this block body: item index → done.
    func overrides(forBody body: String) -> [Int: Bool]
    func set(_ done: Bool, index: Int, body: String)
}

/// `UserDefaults`-backed store: `[sha256(body): ["a": lastUsed, "d": [index: done]]]`, ≤ 500 blocks (LRU).
final class ChecklistTickStore: ChecklistTickStoring, @unchecked Sendable {
    static let shared = ChecklistTickStore()
    static let maxBlocks = 500
    static let defaultsKey = "senko.checklist.ticks.v1"

    private let defaults: UserDefaults
    private let key: String
    private let now: () -> Date
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard, key: String = defaultsKey, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.key = key
        self.now = now
    }

    static func blockKey(_ body: String) -> String {
        SHA256.hash(data: Data(body.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func load() -> [String: [String: Any]] {
        (defaults.dictionary(forKey: key) as? [String: [String: Any]]) ?? [:]
    }

    func overrides(forBody body: String) -> [Int: Bool] {
        lock.lock(); defer { lock.unlock() }
        var blocks = load()
        let k = Self.blockKey(body)
        guard var entry = blocks[k] else { return [:] }
        entry["a"] = now().timeIntervalSince1970  // reading counts as use
        blocks[k] = entry
        defaults.set(blocks, forKey: key)
        let ticks = (entry["d"] as? [String: Bool]) ?? [:]
        return Dictionary(uniqueKeysWithValues: ticks.compactMap { i, v in Int(i).map { ($0, v) } })
    }

    func set(_ done: Bool, index: Int, body: String) {
        lock.lock(); defer { lock.unlock() }
        var blocks = load()
        let k = Self.blockKey(body)
        var ticks = (blocks[k]?["d"] as? [String: Bool]) ?? [:]
        ticks[String(index)] = done
        blocks[k] = ["a": now().timeIntervalSince1970, "d": ticks]
        if blocks.count > Self.maxBlocks {
            let oldest = blocks.filter { $0.key != k }
                .sorted { (($0.value["a"] as? Double) ?? 0) < (($1.value["a"] as? Double) ?? 0) }
                .prefix(blocks.count - Self.maxBlocks)
                .map(\.key)
            for old in oldest { blocks[old] = nil }
        }
        defaults.set(blocks, forKey: key)
    }
}
