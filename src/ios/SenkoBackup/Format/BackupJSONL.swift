import Foundation

/// Appends one compact JSON object per line to `<base>.jsonl`, rolling over to
/// `<base>-0002.jsonl`, `-0003`… when the next line would pass the shard cap.
/// A stream that never receives a line leaves no file behind.
final class BackupJSONLWriter {
    static let defaultShardCap = 64 * 1024 * 1024

    let directory: URL
    let base: String
    let shardCap: Int
    private(set) var shardNames: [String] = []
    private(set) var totalBytes: Int64 = 0
    private(set) var recordCount = 0
    private var handle: FileHandle?
    private var currentShardBytes = 0
    private let encoder = BackupJSON.encoder()

    init(directory: URL, base: String, shardCap: Int = BackupJSONLWriter.defaultShardCap) {
        self.directory = directory
        self.base = base
        self.shardCap = shardCap
    }

    deinit { try? handle?.close() }

    var isEmpty: Bool { recordCount == 0 }

    /// Writes `{"t": type, "v": version, "d": payload}`.
    func write<P: Encodable>(_ type: BackupRecordType, version: Int = 1, _ payload: P) throws {
        try writeLine(encoder.encode(BackupEnvelope(t: type.rawValue, v: version, d: payload)))
    }

    /// Writes a bare object (the file index uses no envelope).
    func writeObject<P: Encodable>(_ object: P) throws {
        try writeLine(encoder.encode(object))
    }

    private func writeLine(_ json: Data) throws {
        var line = json
        line.append(0x0A)
        if handle == nil || (currentShardBytes > 0 && currentShardBytes + line.count > shardCap) {
            try openNextShard()
        }
        try handle?.write(contentsOf: line)
        currentShardBytes += line.count
        totalBytes += Int64(line.count)
        recordCount += 1
    }

    private func openNextShard() throws {
        try handle?.close()
        let index = shardNames.count + 1
        let name = index == 1 ? "\(base).jsonl" : String(format: "%@-%04d.jsonl", locale: Locale(identifier: "en_US_POSIX"), base, index)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        shardNames.append(name)
        currentShardBytes = 0
    }

    func close() throws {
        try handle?.close()
        handle = nil
    }
}

/// Reads a JSONL stream (all of its shards, in name order) line by line
/// without loading whole files.
enum BackupJSONLReader {
    /// `<base>.jsonl` first, then `<base>-NNNN.jsonl` in numeric order (then any
    /// other `<base>-*.jsonl` by name). A plain name sort would be wrong: `-`
    /// sorts before `.`, which put `messages-0002` ahead of `messages`.
    static func shardURLs(directory: URL, base: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let first = "\(base).jsonl"
        func key(_ name: String) -> (Int, Int, String) {
            if name == first { return (0, 0, name) }
            let middle = name.dropFirst(base.count + 1).dropLast(".jsonl".count)
            if let number = Int(middle), middle.allSatisfy(\.isASCII) { return (1, number, name) }
            return (2, 0, name)
        }
        return names.filter { $0 == first || ($0.hasPrefix("\(base)-") && $0.hasSuffix(".jsonl")) }
            .sorted { key($0) < key($1) }
            .map { directory.appendingPathComponent($0) }
    }

    /// Calls `body` with each non-empty line of every shard.
    static func forEachLine(directory: URL, base: String, _ body: (Data) throws -> Void) throws {
        for url in shardURLs(directory: directory, base: base) {
            try forEachLine(in: url, body)
        }
    }

    static func forEachLine(in url: URL, _ body: (Data) throws -> Void) throws {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        var pending = Data()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: 1 << 20) ?? Data() }
            if chunk.isEmpty { break }
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 0x0A) {
                let line = pending[start..<newline]
                if !line.allSatisfy({ $0 == 0x20 || $0 == 0x0D || $0 == 0x09 }) { try body(Data(line)) }
                start = pending.index(after: newline)
            }
            pending = Data(pending[start...])
        }
        if !pending.allSatisfy({ $0 == 0x20 || $0 == 0x0D || $0 == 0x09 }) { try body(pending) }
    }

    /// Decodes every envelope; lines that don't parse are counted and skipped.
    static func envelopes(directory: URL, base: String, _ body: (BackupRawEnvelope) throws -> Void) throws -> Int {
        var unreadable = 0
        let decoder = JSONDecoder()
        try forEachLine(directory: directory, base: base) { line in
            guard let envelope = try? decoder.decode(BackupRawEnvelope.self, from: line) else {
                unreadable += 1
                return
            }
            try body(envelope)
        }
        return unreadable
    }
}
