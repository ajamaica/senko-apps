import Foundation

/// Writes `crash-yyyyMMdd-HHmmss.log` files into `Library/Logs` and keeps the
/// newest few.
///
/// The name is a contract: `LoggingManager` tags `crash-` files for the
/// "Crash reports" section and reads the date back out of the stem in the
/// current time zone. Two reports in the same second do not overwrite each
/// other; the later one moves forward a second so its stem still parses.
struct CrashReportStore {
    static let prefix = "crash-"
    static let maxReports = 20

    let directory: URL
    var fileManager: FileManager = .default

    static func fileName(for date: Date) -> String {
        "\(prefix)\(stemFormatter.string(from: date)).log"
    }

    /// Parses the date out of a report name; `nil` for anything else.
    static func date(fromFileName name: String) -> Date? {
        guard name.hasPrefix(prefix), name.hasSuffix(".log") else { return nil }
        let stem = name.dropFirst(prefix.count).dropLast(".log".count)
        return stemFormatter.date(from: String(stem))
    }

    /// Writes a report dated `date`, then prunes. Returns the file written.
    @discardableResult
    func write(_ text: String, date: Date) -> URL? {
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var stamp = date
        var url = directory.appendingPathComponent(Self.fileName(for: stamp))
        // A report already holds this second: take the next free one.
        var attempts = 0
        while fileManager.fileExists(atPath: url.path), attempts < 120 {
            stamp = stamp.addingTimeInterval(1)
            url = directory.appendingPathComponent(Self.fileName(for: stamp))
            attempts += 1
        }
        guard (try? Data(text.utf8).write(to: url, options: .atomic)) != nil else { return nil }
        prune()
        return url
    }

    func append(_ text: String, to url: URL) {
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(text.utf8))
    }

    /// Report files, oldest first (the stem sorts chronologically).
    func reports() -> [URL] {
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .filter { $0.hasPrefix(Self.prefix) && $0.hasSuffix(".log") }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    /// Keeps the newest `maxReports` crash reports. Other `.log` files, such
    /// as the daily running logs, are left alone; age-based pruning stays with
    /// `LoggingManager`.
    func prune() {
        let all = reports()
        guard all.count > Self.maxReports else { return }
        for url in all.dropLast(Self.maxReports) {
            try? fileManager.removeItem(at: url)
        }
    }

    private static let stemFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()
}
