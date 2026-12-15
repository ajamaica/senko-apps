import Foundation

/// Past backup runs, newest first, in `Application Support/BackupHistory/history.json`.
/// Records older than 30 days are pruned. Decoding tolerates missing fields so
/// the file survives app updates in both directions.
@MainActor
final class BackupHistory: ObservableObject {
    static let shared = BackupHistory()
    static let retention: TimeInterval = 30 * 24 * 60 * 60
    static let maxSkippedEntries = 500

    enum Status: String, Codable {
        case running, succeeded, completedWithIssues, failed
    }

    struct SkippedEntry: Codable, Equatable, Hashable {
        var path: String
        var size: Int64
        var sessionTitle: String?

        var fileName: String { (path as NSString).lastPathComponent }
    }

    struct Destination: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        var succeeded: Bool
        var detail: String?
        var kind: String?
        var path: String?

        init(id: UUID = UUID(), name: String, succeeded: Bool, detail: String? = nil, kind: String? = nil, path: String? = nil) {
            self.id = id
            self.name = name
            self.succeeded = succeeded
            self.detail = detail
            self.kind = kind
            self.path = path
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            id = c.lenient(UUID.self, "id") ?? UUID()
            name = c.lenient(String.self, "name") ?? ""
            succeeded = c.lenient(Bool.self, "succeeded") ?? false
            detail = c.lenient(String.self, "detail")
            kind = c.lenient(String.self, "kind")
            path = c.lenient(String.self, "path")
        }
    }

    struct LogLine: Codable, Equatable, Identifiable {
        var id = UUID()
        var at = Date()
        var message: String
        var isProblem = false
        var isTransient = false

        init(message: String, isProblem: Bool = false, isTransient: Bool = false, at: Date = Date()) {
            self.message = message
            self.isProblem = isProblem
            self.isTransient = isTransient
            self.at = at
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            id = c.lenient(UUID.self, "id") ?? UUID()
            at = c.lenientDate("at") ?? Date(timeIntervalSince1970: 0)
            message = c.lenient(String.self, "message") ?? ""
            isProblem = c.lenient(Bool.self, "isProblem") ?? false
            isTransient = c.lenient(Bool.self, "isTransient") ?? false
        }
    }

    struct Record: Codable, Equatable, Identifiable {
        var id = UUID()
        var backupId = ""
        var startedAt: Date
        var finishedAt: Date?
        var status: Status
        var categories: [String] = []
        var encrypted = false
        var totalBytes: Int64 = 0
        var skippedFiles = 0
        var skippedEntries: [SkippedEntry] = []
        var packageName: String?
        var destinations: [Destination] = []
        var log: [LogLine] = []
        var errorMessage: String?

        init(startedAt: Date = Date(), status: Status = .running, categories: [String] = [], encrypted: Bool = false) {
            self.startedAt = startedAt
            self.status = status
            self.categories = categories
            self.encrypted = encrypted
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            guard let started = c.lenientDate("startedAt"),
                  let status = c.lenient(String.self, "status").flatMap(Status.init(rawValue:)) else {
                throw BackupError.unreadablePackage("history record")
            }
            startedAt = started
            self.status = status
            id = c.lenient(UUID.self, "id") ?? UUID()
            backupId = c.lenient(String.self, "backupId") ?? ""
            finishedAt = c.lenientDate("finishedAt")
            categories = c.lenient([String].self, "categories") ?? []
            encrypted = c.lenient(Bool.self, "encrypted") ?? false
            totalBytes = c.lenientInt64("totalBytes") ?? 0
            skippedFiles = c.lenientInt64("skippedFiles").map(Int.init) ?? 0
            skippedEntries = c.lenient([SkippedEntry].self, "skippedEntries") ?? []
            packageName = c.lenient(String.self, "packageName")
            destinations = c.lenient([Destination].self, "destinations") ?? []
            log = c.lenient([LogLine].self, "log") ?? []
            errorMessage = c.lenient(String.self, "errorMessage")
        }

        var duration: TimeInterval? { finishedAt.map { $0.timeIntervalSince(startedAt) } }
        var succeededDestinations: Int { destinations.filter(\.succeeded).count }
    }

    @Published private(set) var records: [Record] = []
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BackupHistory/history.json")
        load()
    }

    func record(id: UUID) -> Record? { records.first { $0.id == id } }

    // MARK: - Lifecycle of a run

    /// Opens a record before the export starts; the backup id comes later.
    @discardableResult
    func begin(categories: [BackupCategory], encrypted: Bool) -> UUID {
        prune()
        let record = Record(categories: categories.map(\.rawValue), encrypted: encrypted)
        records.insert(record, at: 0)
        save()
        return record.id
    }

    func update(_ id: UUID, _ change: (inout Record) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        save()
    }

    func setBackupId(_ id: UUID, backupId: String) { update(id) { $0.backupId = backupId } }

    /// Adds a log line: an identical repeat is dropped and a transient previous
    /// line is replaced.
    func append(_ id: UUID, _ line: BackupProgressLine, isProblem: Bool = false) {
        update(id) { record in
            if let last = record.log.last {
                if last.message == line.text && last.isTransient == line.isTransient { return }
                if last.isTransient { record.log.removeLast() }
            }
            record.log.append(LogLine(message: line.text, isProblem: isProblem, isTransient: line.isTransient))
        }
    }

    func finish(_ id: UUID, result: BackupExportResult, packageName: String, destinations: [Destination]) {
        update(id) { record in
            record.backupId = result.backupId
            record.finishedAt = Date()
            record.status = destinations.contains { !$0.succeeded } ? .completedWithIssues : .succeeded
            record.totalBytes = result.totalBytes
            record.skippedFiles = result.skippedFiles
            record.skippedEntries = result.skipped.sorted { $0.size > $1.size }.prefix(Self.maxSkippedEntries).map {
                SkippedEntry(path: $0.path, size: $0.size,
                             sessionTitle: BackupExporter.sessionId(ofPath: $0.path).flatMap { result.sessionTitles[$0] })
            }
            record.packageName = packageName
            record.destinations = destinations
            record.encrypted = result.encrypted
        }
    }

    /// A failure, or a user Stop (recorded without the error styling).
    func fail(_ id: UUID, message: String, stopped: Bool = false) {
        update(id) { record in
            record.finishedAt = Date()
            record.status = .failed
            record.errorMessage = message
            record.log.append(LogLine(message: message, isProblem: !stopped))
        }
    }

    func remove(_ id: UUID) {
        records.removeAll { $0.id == id }
        save()
    }

    /// Runs left `running` by a process that died become failed.
    func reconcileInterrupted() {
        var changed = false
        for index in records.indices where records[index].status == .running {
            records[index].status = .failed
            records[index].finishedAt = records[index].finishedAt ?? Date()
            records[index].errorMessage = Self.interruptedMessage
            changed = true
        }
        if changed { save() }
    }

    static var interruptedMessage: String { AppLocalized("Interrupted: the app closed before the backup finished.") }

    // MARK: - Storage

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        // One bad record must not lose the others.
        let values = (try? BackupJSON.decode([BackupJSONValue].self, from: data)) ?? []
        records = values.compactMap { value in
            (try? JSONEncoder().encode(value)).flatMap { try? BackupJSON.decode(Record.self, from: $0) }
        }
        prune()
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-Self.retention)
        let before = records.count
        records.removeAll { ($0.finishedAt ?? $0.startedAt) < cutoff }
        if records.count != before { save() }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try BackupJSON.encode(records).write(to: fileURL, options: .atomic)
        } catch {
            AppLogger(category: "Backup").error("[Backup] history save failed: \(error.localizedDescription)")
        }
    }
}
