import Foundation

/// Reads the memory folder away from the main actor. Writes never go through here:
/// every other writer (memory_write, revoke, Settings) commits on the main actor, so
/// the sheet commits there too, in one synchronous step, and cannot interleave.
actor SessionMemoryDisk {
    private let root: URL
    private let clock: @Sendable () -> Date

    init(root: URL, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.root = root
        self.clock = clock
    }

    // A fresh value per call, so a sheet left open past midnight names the new day.
    func context() -> [MemoryInspector.File] { MemoryInspectorFiles(root: root, now: clock()).context() }
}

/// A save whose starting text is older than the file. Nothing was written.
struct MemoryConflict: LocalizedError {
    let latest: String
    var errorDescription: String? {
        AppLocalized("This note changed while you were editing. The newest text is shown.")
    }
}

/// State of the chat memory sheet. Views read only what this publishes, so a
/// streaming reply never touches the disk.
@MainActor
final class SessionMemoryModel: ObservableObject {
    @Published private(set) var files: [MemoryInspector.File] = []
    @Published private(set) var hasLoaded = false
    /// Rows can name older text than the file until this settles.
    @Published private(set) var isBusy = false

    private let root: URL
    private let clock: @Sendable () -> Date
    private let load: @Sendable () async -> [MemoryInspector.File]
    private let didWrite: @MainActor (String) async -> Void
    private let center: NotificationCenter
    /// Current text of each write receipt the user has edited.
    private var edits: [UUID: String] = [:]
    /// Files open in a detail page that saved them; their rows stay until it closes.
    private var held: Set<String> = []
    private var loadToken = UUID()
    private var loading = false
    private var writes = 0
    private var closed = false
    private var observer: NSObjectProtocol?
    private var activityKey: [ActivityKey] = []
    private var activityCache: [MemoryInspector.Activity] = []
    /// How many times the activity list was rebuilt; tests read it.
    private(set) var activityBuilds = 0

    /// The values themselves: equal strings sharing storage compare in constant time,
    /// and a same-length change (a placeholder replaced by the result) still differs.
    private struct ActivityKey: Equatable {
        let id: UUID
        let output: String
        let arguments: String?
        let title: String?
    }

    init(root: URL = AIChatViewModel.senkoMemoryPersistentDir,
         clock: @escaping @Sendable () -> Date = { Date() },
         load: (@Sendable () async -> [MemoryInspector.File])? = nil,
         center: NotificationCenter = .default,
         didWrite: @escaping @MainActor (String) async -> Void = SessionMemoryModel.announce) {
        self.root = root
        self.clock = clock
        let disk = SessionMemoryDisk(root: root, clock: clock)
        self.load = load ?? { await disk.context() }
        self.center = center
        self.didWrite = didWrite
    }

    /// The sync record a write to this file changes.
    static func syncRecord(for name: String) -> (type: String, id: String) {
        name == "SOUL.md" ? ("SoulV2", "soul") : MemorySettingsFiles.record(for: name, isGlobal: name == "GLOBAL.md")
    }

    /// SOUL.md refreshes the soul cache; every other file tells the rest of the app.
    static func announce(_ name: String) async {
        if name == "SOUL.md" { SoulStore.refreshCache() }
        let record = syncRecord(for: name)
        await ChatStore.shared.markDirty(recordType: record.type, recordId: record.id)
        if name != "SOUL.md" { NotificationCenter.default.post(name: .memoryFilesDidChange, object: nil) }
    }

    func open() {
        closed = false
        guard observer == nil else { return }
        // memory_write, Settings and inbound sync all post this.
        observer = center.addObserver(forName: .memoryFilesDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.reload() }
            }
        }
    }

    /// The writes in flight still finish; only their results stop reaching the sheet.
    func close() {
        closed = true
        if let observer { center.removeObserver(observer) }
        observer = nil
        loadToken = UUID()
        loading = false
        settle()
    }

    func reload() async {
        guard !closed else { return }
        let token = UUID()
        loadToken = token
        loading = true
        settle()
        let loaded = await load()
        guard token == loadToken, !closed else { return }
        files = keepingHeldRows(loaded)
        hasLoaded = true
        loading = false
        settle()
    }

    /// Writes `text` only if the file still holds `base`, the text the editor started from.
    func saveFile(_ name: String, base: String, text: String) async throws {
        held.insert(name)
        try await write {
            let io = MemoryInspectorFiles(root: root, now: clock())
            // Throws for a file that is there but was not read: the editor showed it as empty.
            let current = try io.readForUpdate(name)
            guard current == base else { throw MemoryConflict(latest: current) }
            try io.save(name, text: text)
            return (name, ())
        }
    }

    /// A detail page that saved this file has closed.
    func release(_ name: String) {
        guard held.remove(name) != nil else { return }
        Task { await reload() }
    }

    func edit(_ id: UUID, original: String, text: String) async throws {
        try await write {
            let file = try MemoryInspectorFiles(root: root, now: clock()).mutate(edits[id] ?? original, replacement: text)
            edits[id] = text
            return (file, ())
        }
    }

    /// The message for the notice alert.
    func revoke(_ id: UUID, original: String) async throws -> String {
        let file = try await write {
            let file = try MemoryInspectorFiles(root: root, now: clock()).mutate(edits[id] ?? original, replacement: nil)
            return (file, file)
        }
        return AppLocalized("Removed from \(file)")
    }

    /// Rebuilt only when a memory block appears or changes, not on every streamed token.
    func activities(in messages: [ChatMessage]) -> [MemoryInspector.Activity] {
        var blocks: [AssistantBlock] = []
        var key: [ActivityKey] = []
        for block in messages.lazy.flatMap(\.blocks) {
            guard case .memoryTool = block.kind else { continue }
            blocks.append(block)
            key.append(ActivityKey(id: block.id, output: block.content,
                                   arguments: block.toolInputArgs, title: block.toolSummary))
        }
        if key != activityKey {
            activityKey = key
            activityBuilds += 1
            activityCache = blocks.compactMap { block in
                guard case .memoryTool(let action) = block.kind else { return nil }
                return MemoryInspector.Activity(id: block.id, action: action, title: block.toolSummary,
                                                output: block.content, arguments: block.toolInputArgs)
            }
        }
        return activityCache.map { item in
            var item = item
            if let edited = edits[item.id] { item.written = edited }
            return item
        }
    }

    /// The commit runs on the main actor with no suspension inside it, like every
    /// other memory writer. A refused commit still reloads, so the newest text shows.
    private func write<Result>(_ commit: () throws -> (file: String, result: Result)) async throws -> Result {
        writes += 1
        settle()
        defer {
            writes -= 1
            settle()
        }
        let outcome: (file: String, result: Result)
        do {
            outcome = try commit()
        } catch {
            await reload()
            throw error
        }
        await didWrite(outcome.file)
        await reload()
        return outcome.result
    }

    /// A held file that emptied keeps its row, now blank, where it was.
    private func keepingHeldRows(_ loaded: [MemoryInspector.File]) -> [MemoryInspector.File] {
        var merged = loaded
        for (index, old) in files.enumerated() where held.contains(old.name) && !merged.contains(where: { $0.name == old.name }) {
            merged.insert(MemoryInspector.File(name: old.name, daysAgo: old.daysAgo, text: ""), at: min(index, merged.count))
        }
        return merged
    }

    private func settle() {
        let busy = writes > 0 || loading
        if isBusy != busy { isBusy = busy }
    }
}
