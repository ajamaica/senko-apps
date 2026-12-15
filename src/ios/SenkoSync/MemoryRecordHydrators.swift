import CryptoKit
import Foundation

// Hydrators for the memory files (icloud-sync spec §6.11): `GLOBAL.md`
// (`MemoryGlobalV2`) and the daily logs `yyyy-MM-dd.md` (`MemoryDailyV2`).

/// One day's log as entries keyed by timestamp. A day can hold two entries
/// with the same timestamp (two devices wrote at the same second); the
/// second and later ones are keyed `<timestamp>#<n>`, where `n` is a stable
/// digest of the content (R7), so re-reading or re-merging the same file
/// always yields the same keys. The suffix never reaches the file: every
/// block is written with its plain timestamp.
struct MemoryDailyLog: Equatable {
    /// Timestamp key → content.
    private(set) var entries: [String: String] = [:]
    /// Blocks in file order, as (plain timestamp, content).
    private(set) var blocks: [(timestamp: String, content: String)] = []

    static func == (lhs: MemoryDailyLog, rhs: MemoryDailyLog) -> Bool { lhs.entries == rhs.entries }

    init() {}

    /// Parses the daily-log text format (§3.4). Text before the first marker
    /// and blocks with an empty body are dropped. A block identical to one
    /// already read (same timestamp and content) is read once.
    init(text: String) {
        var parsed: [(timestamp: String, body: [String])] = []
        for rawLine in text.components(separatedBy: "\n") {
            if let marker = Self.marker(in: rawLine) {
                parsed.append((marker, []))
            } else if !parsed.isEmpty {
                parsed[parsed.count - 1].body.append(rawLine)
            }
        }
        for block in parsed {
            let content = block.body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !content.isEmpty, insert(timestamp: block.timestamp, content: content) != nil {
                blocks.append((block.timestamp, content))
            }
        }
    }

    /// The timestamp of a marker line (`<!-- … -->`), else nil.
    static func marker(in line: String) -> String? {
        let trimmed = line.hasSuffix("\r") ? String(line.dropLast()) : line
        guard trimmed.hasPrefix("<!-- "), trimmed.hasSuffix(" -->"), trimmed.count >= 9 else { return nil }
        return String(trimmed.dropFirst(5).dropLast(4))
    }

    /// The plain timestamp of a key: everything before a `#<digits>` suffix.
    static func plainTimestamp(_ key: String) -> String {
        guard let hash = key.lastIndex(of: "#") else { return key }
        let suffix = key[key.index(after: hash)...]
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && $0.isNumber }) else { return key }
        return String(key[..<hash])
    }

    /// A content digest in 0..<100,000,000: the first 8 bytes of SHA-256 of
    /// the UTF-8 content, big-endian, modulo 10^8. Stable across launches and
    /// devices.
    static func conflictSuffix(_ content: String) -> UInt64 {
        let digest = SHA256.hash(data: Data(content.utf8))
        let value = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return value % 100_000_000
    }

    /// Adds one entry by the union rule. Returns the key it was stored under,
    /// or nil when nothing was added: the same content already sits under
    /// this timestamp (with or without a suffix), or its conflict key is
    /// taken.
    @discardableResult
    mutating func insert(timestamp: String, content: String) -> String? {
        let plain = Self.plainTimestamp(timestamp)
        if entries.contains(where: { Self.plainTimestamp($0.key) == plain && $0.value == content }) { return nil }
        guard entries[timestamp] != nil else {
            entries[timestamp] = content
            return timestamp
        }
        var n = Self.conflictSuffix(content)
        // A digest collision with different content: probe the next free key
        // rather than drop an entry.
        for _ in 0..<16 {
            let key = "\(plain)#\(n)"
            if entries[key] == nil {
                entries[key] = content
                return key
            }
            n = (n + 1) % 100_000_000
        }
        return nil
    }

    /// Merges a peer's entries. Returns how many were added.
    mutating func union(_ remote: [(timestamp: String, content: String)]) -> Int {
        remote.reduce(0) { $0 + (insert(timestamp: $1.timestamp, content: $1.content) == nil ? 0 : 1) }
    }

    /// The file text: newest key first (string order), each block as the
    /// marker line with the plain timestamp, the body, a newline; blocks
    /// joined by one extra newline.
    var serialized: String {
        entries.keys.sorted(by: >).map { key in
            "<!-- \(Self.plainTimestamp(key)) -->\n\(entries[key]!)\n"
        }.joined(separator: "\n")
    }

    /// `entriesJson` for the outbound record: the blocks in file order with
    /// their plain timestamps.
    var entriesJSON: String {
        let array = blocks.map { ["timestamp": $0.timestamp, "content": $0.content] }
        guard let data = try? JSONSerialization.data(withJSONObject: array, options: [.sortedKeys]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Entries from an inbound `entriesJson`; nil when it isn't a JSON array.
    /// Items without a string timestamp and non-empty content are skipped, as
    /// are timestamps that would break the marker line.
    static func remoteEntries(_ json: String) -> [(timestamp: String, content: String)]? {
        guard let array = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [Any] else { return nil }
        return array.compactMap { item in
            guard let object = item as? [String: Any], let timestamp = object["timestamp"] as? String,
                  let raw = object["content"] as? String else { return nil }
            let content = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty, !timestamp.isEmpty, !timestamp.contains("\n"), !timestamp.contains("\r"),
                  !timestamp.contains("-->") else { return nil }
            return (timestamp, content)
        }
    }
}

@MainActor
enum MemoryRecordHydrators {
    static let globalId = SyncedMemoryGlobal.singletonId
    nonisolated static let dailyWindowDays = 30

    static func register(into hydrators: SyncCoreHydrators, directory: @escaping @Sendable () -> URL) {
        hydrators.register(
            recordType: SyncedRecordTypes.memoryGlobal.recordType,
            builder: { id in
                guard id == globalId else { return nil }
                return buildGlobal(directory: directory())
            },
            merger: { record in
                guard let text = record.string("contentMarkdown") else { return }
                if mergeGlobal(text, remoteClock: record.lwwClock, directory: directory()) { announce() }
            })
        hydrators.register(
            recordType: SyncedRecordTypes.memoryDaily.recordType,
            builder: { id in buildDaily(day: id, directory: directory(), now: Date()) },
            merger: { record in
                guard let json = record.string("entriesJson") else { return }
                if mergeDaily(day: record.id.id, entriesJson: json, directory: directory()) { announce() }
            })
    }

    private static func announce() {
        NotificationCenter.default.post(name: .memoryFilesDidChange, object: nil)
    }

    // MARK: - GLOBAL.md

    nonisolated static func buildGlobal(directory: URL) -> PortableRecord? {
        let url = directory.appendingPathComponent(MemoryText.globalFileName)
        // The guest can write the memory folder: a link there is never read or uploaded.
        guard let text = GuestFolderFile.text(at: url),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let mtime = HydratorFiles.mtime(url) else { return nil }
        return SyncedRecordTypes.memoryGlobal.buildPortable(SyncedMemoryGlobal(contentMarkdown: text, updatedAt: mtime))
    }

    /// Identical content → nothing; a local file at least as new as the remote
    /// clock → kept; otherwise written, with its mtime set to the remote clock
    /// so the scanner doesn't push it back. Returns whether it wrote.
    @discardableResult
    nonisolated static func mergeGlobal(_ text: String, remoteClock: Date, directory: URL) -> Bool {
        let url = directory.appendingPathComponent(MemoryText.globalFileName)
        let fm = FileManager.default
        let read = GuestFolderFile.read(at: url)
        // A local file that is there but was not read (too large) may be newer: keep it.
        if read.blocksUpdate { return false }
        if case .bytes(let local) = read {
            if local == Data(text.utf8) { return false }
            if let mtime = HydratorFiles.mtime(url), mtime >= remoteClock { return false }
        }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            // A link at the name is replaced, never written through.
            try GuestFolderFile.write(Data(text.utf8), to: url)
            try fm.setAttributes([.modificationDate: remoteClock], ofItemAtPath: url.path)
            return true
        } catch {
            hydratorLog.warning("[iCloud] MemoryGlobalV2 write failed: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Daily logs

    /// The record for `day`, or nil for a malformed key, a day older than 30
    /// days, a missing or empty file, or a file with no entries.
    nonisolated static func buildDaily(day: String, directory: URL, now: Date) -> PortableRecord? {
        guard HydratorIDs.isDayKey(day), isWithinWindow(day, now: now) else { return nil }
        let url = directory.appendingPathComponent("\(day).md")
        guard let text = GuestFolderFile.text(at: url), let mtime = HydratorFiles.mtime(url) else { return nil }
        let log = MemoryDailyLog(text: text)
        guard !log.blocks.isEmpty else { return nil }
        return SyncedRecordTypes.memoryDaily.buildPortable(SyncedMemoryDaily(id: day, entriesJson: log.entriesJSON,
                                                                             updatedAt: mtime))
    }

    nonisolated static func isWithinWindow(_ day: String, now: Date) -> Bool {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day) else { return false }
        let calendar = Calendar.current
        guard let cutoff = calendar.date(byAdding: .day, value: -dailyWindowDays, to: calendar.startOfDay(for: now)) else {
            return false
        }
        return date >= cutoff
    }

    /// Unions the peer's entries into the local day. No write when nothing
    /// was added to an existing file, or when the result holds no entries.
    /// The written file keeps the write time as its mtime (not backdated), so
    /// the scanner pushes the merged day back. Returns whether it wrote.
    @discardableResult
    nonisolated static func mergeDaily(day: String, entriesJson: String, directory: URL) -> Bool {
        guard HydratorIDs.isDayKey(day), let remote = MemoryDailyLog.remoteEntries(entriesJson) else { return false }
        let url = directory.appendingPathComponent("\(day).md")
        let read = GuestFolderFile.read(at: url)
        if read.blocksUpdate { return false }  // Never rebuilt from empty: it holds entries nobody read.
        var existing: String?
        if case .bytes(let data) = read {
            guard let text = String(data: data, encoding: .utf8) else { return false }
            existing = text
        }
        var log = MemoryDailyLog(text: existing ?? "")
        let added = log.union(remote)
        if added == 0, existing != nil { return false }
        guard !log.entries.isEmpty else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try GuestFolderFile.write(Data(log.serialized.utf8), to: url)
            return true
        } catch {
            hydratorLog.warning("[iCloud] MemoryDailyV2 write failed: \(error.localizedDescription)")
            return false
        }
    }
}
