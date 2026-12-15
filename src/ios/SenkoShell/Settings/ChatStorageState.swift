import Foundation
import Combine

struct StorageChat: Identifiable, Sendable {
    let id: String
    let title: String?
    let bytes: Int64
    init(id: String,title: String?,bytes: Int64 = 0) { self.id = id;self.title = title;self.bytes = bytes }
}
struct StorageOverview: Sendable {
    let environment: Int64
    let database: Int64
    let chats: [StorageChat]
    let incomplete: Bool
}
struct SessionMeasurement: Sendable {
    let bytes: Int64
    let incomplete: Bool
}

actor ChatFileStorage {
    private let sessions: URL
    private let environments: [URL]
    private let database: URL
    private let remove: @Sendable (URL) throws -> Void
    init(sessions: URL,environments: [URL],database: URL,
         remove: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        self.sessions = sessions;self.environments = environments;self.database = database;self.remove = remove
    }
    private nonisolated func valid(_ id: String) -> Bool {
        !id.isEmpty && id != "." && id != ".." && !id.contains("/") && !id.contains("\0")
    }
    nonisolated func workspace(id: String) -> URL {
        sessions.appendingPathComponent(valid(id) ? id : ".invalid-session",isDirectory: true)
    }
    private func metadata(_ url: URL) throws -> [FileAttributeKey: Any]? {
        do { return try FileManager.default.attributesOfItem(atPath: url.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return nil }
    }
    private func measureTree(_ url: URL) -> SessionMeasurement {
        do {
            guard let values = try metadata(url) else { return .init(bytes: 0,incomplete: false) }
            let kind = values[.type] as? FileAttributeType
            if kind == .typeSymbolicLink { return .init(bytes: 0,incomplete: false) }
            if kind == .typeRegular { return .init(bytes: (values[.size] as? NSNumber)?.int64Value ?? 0,incomplete: false) }
            guard kind == .typeDirectory else { return .init(bytes: 0,incomplete: false) }
            let children = try FileManager.default.contentsOfDirectory(at: url,includingPropertiesForKeys: nil,options: [.skipsHiddenFiles])
            var total: Int64 = 0
            var failed = false
            for child in children {
                let result = measureTree(child);total += result.bytes;failed = failed || result.incomplete
            }
            return .init(bytes: total,incomplete: failed)
        } catch { return .init(bytes: 0,incomplete: true) }
    }
    private func usableSessionsRoot() -> Bool {
        do {
            guard let attributes = try metadata(sessions) else { return true }
            return attributes[.type] as? FileAttributeType == .typeDirectory
        } catch { return false }
    }
    func workspaceExists(id: String) -> Bool {
        guard valid(id),usableSessionsRoot() else { return false }
        return (try? metadata(workspace(id: id)))?[.type] as? FileAttributeType == .typeDirectory
    }
    func measureSession(id: String) -> SessionMeasurement {
        guard valid(id),usableSessionsRoot() else { return .init(bytes: 0,incomplete: true) }
        return measureTree(workspace(id: id))
    }
    func measure(chats: [StorageChat]) -> StorageOverview {
        var incomplete = false
        let measured: [StorageChat] = chats.map { chat -> StorageChat in
            let result = measureSession(id: chat.id);incomplete = incomplete || result.incomplete
            return StorageChat(id: chat.id,title: chat.title,bytes: result.bytes)
        }
        let ordered = measured.sorted { left,right in
            if left.bytes == right.bytes { return left.id < right.id }
            return left.bytes > right.bytes
        }
        var environment: Int64 = 0
        for root in environments {
            let result = measureTree(root);environment += result.bytes;incomplete = incomplete || result.incomplete
        }
        let db = measureTree(database)
        return .init(environment: environment,database: db.bytes,chats: ordered,incomplete: incomplete || db.incomplete)
    }
    private func clearTree(_ url: URL) -> Bool {
        do {
            guard let attributes = try metadata(url) else { return true }
            let kind = attributes[.type] as? FileAttributeType
            // A symlink is never traversed. Removing the link itself cannot remove its target.
            if kind == .typeDirectory {
                let children = try FileManager.default.contentsOfDirectory(at: url,includingPropertiesForKeys: nil)
                var complete = true
                for child in children { if !clearTree(child) { complete = false } }
                guard complete else { return false }
            }
            try remove(url)
            return true
        } catch { return false }
    }
    func clear(id: String) -> SessionMeasurement {
        guard valid(id),usableSessionsRoot() else { return .init(bytes: 0,incomplete: true) }
        let root = workspace(id: id)
        let success = clearTree(root)
        let remaining = measureTree(root)
        return .init(bytes: remaining.bytes,incomplete: !success || remaining.incomplete)
    }
}

@MainActor final class StorageManagementViewModel: ObservableObject {
    @Published private(set) var overview: StorageOverview?
    let storage: ChatFileStorage
    private let loadChats: @Sendable () async -> [StorageChat]
    private var revision: UInt64 = 0
    init(storage: ChatFileStorage,loadChats: @escaping @Sendable () async -> [StorageChat]) {
        self.storage = storage;self.loadChats = loadChats
    }
    func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes,countStyle: .file) }
    func load() async {
        revision &+= 1;let ticket = revision
        let chats = await loadChats()
        guard ticket == revision,!Task.isCancelled else { return }
        let snapshot = await storage.measure(chats: chats)
        guard ticket == revision,!Task.isCancelled else { return }
        overview = snapshot
    }
    func clear(id: String) async -> SessionMeasurement {
        let result = await storage.clear(id: id)
        await load()
        return result
    }
    convenience init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-senko-storage-fixture") {
            let fixture = StorageSettingsFixture()
            self.init(storage: fixture.storage, loadChats: { await fixture.chats() })
            return
        }
        #endif
        let fm = FileManager.default
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.init(storage: ChatFileStorage(
            sessions: library.appendingPathComponent("SenkoChat/senko", isDirectory: true),
            environments: [SandboxKernel.shared.baseDirectory, documents.appendingPathComponent("alpine-rootfs")],
            database: LegacyStorageMigration.chatDatabase(in: library.appendingPathComponent("SenkoChat"))
        ), loadChats: {
            await ChatStore.shared.listSessions().map { StorageChat(id: $0.id, title: $0.title) }
        })
    }
}

#if DEBUG
private actor StorageSettingsFixture {
    nonisolated let storage: ChatFileStorage
    private let root: URL
    private var seeded = false

    init() {
        root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StorageSettingsFixture-v1", isDirectory: true)
        let fail = ProcessInfo.processInfo.arguments.contains("-senko-storage-fixture-failure")
        storage = ChatFileStorage(sessions: root.appendingPathComponent("sessions"),
            environments: [root.appendingPathComponent("runtime"), root.appendingPathComponent("alpine")],
            database: root.appendingPathComponent("db"), remove: { url in
                if fail && url.lastPathComponent == "visible" { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at: url)
            })
    }

    func chats() async -> [StorageChat] {
        if !seeded && ProcessInfo.processInfo.arguments.contains("-senko-storage-fixture-seed") {
            seeded = true
            do {
                if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
                for (path, count) in ["sessions/A/visible": 100, "sessions/A/.hidden": 30,
                    "sessions/A/nested/file": 40, "sessions/B/file": 70, "sessions/C/zero": 0,
                    "sessions/O/file": 23, "db": 7, "db-wal": 11, "db-shm": 13,
                    "runtime/file": 17, "external/keep": 31, "shared/keep": 31] {
                    let url = root.appendingPathComponent(path)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(repeating: 3, count: count).write(to: url)
                }
            } catch { assertionFailure("Storage fixture setup failed: \(error)") }
        }
        if ProcessInfo.processInfo.arguments.contains("-senko-storage-fixture-delay") {
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return [] }
        }
        if ProcessInfo.processInfo.arguments.contains("-senko-storage-fixture-empty") { return [] }
        return [.init(id: "A", title: "Fixture Alpha"), .init(id: "B", title: "Fixture Beta"), .init(id: "C", title: nil)]
    }
}
#endif
