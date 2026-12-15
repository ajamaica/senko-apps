import Foundation
import OSLog

/// Reads Senko's own runtime log for `senko-debug logs`, in every build.
///
/// Two sources, both local to this app: the unified log entries this process
/// wrote (`OSLogStore`, current process only), and the daily
/// `Library/Logs/senko-yyyy-MM-dd.log` files that `LoggingManager` writes
/// when file logging is on. Each source is filtered and trimmed on its own,
/// so a quiet unified log doesn't hide the file and vice versa.
enum SenkoLogReader {
    static let defaultLimit = 200
    static let maxLimit = 2000
    static let defaultMinutes = 10

    struct Query {
        var limit: Int
        var minutes: Int
        var grep: String?

        /// Zero or negative values fall back to the defaults; `limit` is capped.
        init(limit: Int, minutes: Int, grep: String?) {
            self.limit = min(limit > 0 ? limit : SenkoLogReader.defaultLimit, SenkoLogReader.maxLimit)
            self.minutes = minutes > 0 ? minutes : SenkoLogReader.defaultMinutes
            let trimmed = grep?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.grep = (trimmed?.isEmpty ?? true) ? nil : trimmed
        }

        func matches(_ text: String) -> Bool {
            guard let grep else { return true }
            return text.range(of: grep, options: .caseInsensitive) != nil
        }
    }

    /// The tool payload: `query`, `unifiedLog` and `logFile` sections.
    static func read(_ query: Query, now: Date = Date()) -> [String: Any] {
        var payload: [String: Any] = [
            "query": [
                "limit": query.limit,
                "minutes": query.minutes,
                "grep": query.grep.map { $0 as Any } ?? NSNull(),
            ],
        ]
        payload["unifiedLog"] = unifiedLog(query, now: now)
        payload["logFile"] = logFile(query, now: now)
        return payload
    }

    // MARK: - Unified log

    private static func unifiedLog(_ query: Query, now: Date) -> [String: Any] {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let since = store.position(date: now.addingTimeInterval(-Double(query.minutes) * 60))
            var kept: [[String: Any]] = []
            for case let entry as OSLogEntryLog in try store.getEntries(at: since) {
                let line = "\(entry.subsystem) \(entry.category) \(entry.composedMessage)"
                guard query.matches(line) else { continue }
                kept.append([
                    "time": timestamp(entry.date),
                    "level": levelName(entry.level),
                    "subsystem": entry.subsystem,
                    "category": entry.category,
                    "message": entry.composedMessage,
                ])
                // Keep a sliding window so memory stays bounded on a busy log.
                if kept.count > query.limit * 2 { kept.removeFirst(kept.count - query.limit) }
            }
            let entries = Array(kept.suffix(query.limit))
            return ["available": true, "count": entries.count, "entries": entries]
        } catch {
            return ["available": false, "error": error.localizedDescription, "count": 0, "entries": []]
        }
    }

    private static func levelName(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        default: "undefined"
        }
    }

    // MARK: - Log file

    /// Yesterday's file first, then today's, so a window that crosses
    /// midnight reads in order.
    private static func logFile(_ query: Query, now: Date) -> [String: Any] {
        let calendar = Calendar.current
        let days = [calendar.date(byAdding: .day, value: -1, to: now), now].compactMap { $0 }
        let files = days.map { DiagnosticsFiles.logsDirectory.appendingPathComponent("senko-\(dayStamp($0)).log") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else {
            return ["available": false, "reason": "File logging is off or has not written today", "count": 0, "lines": []]
        }
        var lines: [String] = []
        for file in files {
            for line in tailLines(of: file, maxBytes: 2 * 1024 * 1024) where query.matches(line) {
                lines.append(line)
            }
        }
        let kept = Array(lines.suffix(query.limit))
        return ["available": true, "files": files.map(\.lastPathComponent), "count": kept.count, "lines": kept]
    }

    /// The last `maxBytes` of a file as lines; a partial first line is dropped.
    private static func tailLines(of url: URL, maxBytes: Int) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
        var lines = String(decoding: data, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }

    // MARK: - Formatting

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
    }

    /// Matches `LoggingManager`'s daily file names (local time).
    private static func dayStamp(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
