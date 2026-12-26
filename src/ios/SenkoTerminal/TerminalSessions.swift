import Combine
import Foundation
import UIKit

/// One terminal the person keeps: a name and when it was last used. The shell
/// and its screen live in `TerminalSession` while the app runs.
struct TerminalRecord: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    var createdAt: Date
    var lastUsedAt: Date
    /// The folder its shell starts in (a path inside the environment), for a terminal that belongs to a Code project.
    /// Nil starts where every shell does.
    var directory: String?
}

/// What a kept terminal needs from the runtime. `live` is the app's
/// `SandboxKernel`; tests substitute their own.
struct KeptTerminalHost: Sendable {
    /// Boots the runtime if needed; returns a failure reason, or nil when booted.
    var ensureBooted: @MainActor @Sendable () async -> String?
    /// Starts the shell (blocking; called off the main thread). Does nothing if it already runs.
    var start: @Sendable (_ id: String, _ directory: String?, _ columns: UInt16, _ rows: UInt16,
                          _ output: @escaping @Sendable (Data) -> Void, _ onExit: @escaping @Sendable () -> Void) throws -> Void
    var isAlive: @Sendable (_ id: String) -> Bool
    var send: @Sendable (_ id: String, Data) -> Void
    var setSize: @Sendable (_ id: String, _ columns: Int32, _ rows: Int32) -> Void
    var stop: @Sendable (_ id: String) -> Void
    /// Copies the user's custom environment variables into the next shell.
    var snapshotEnvironment: @Sendable () -> Void

    static let live = KeptTerminalHost(
        ensureBooted: TerminalRuntime.live.ensureBooted,
        start: { id, directory, columns, rows, output, onExit in
            try SandboxKernel.shared.startKeptTerminal(id: id, directory: directory, columns: columns, rows: rows,
                                                       output: output, onExit: onExit)
        },
        isAlive: { SandboxKernel.shared.isKeptTerminalAlive(id: $0) },
        send: { SandboxKernel.shared.sendInput($1, toKeptTerminal: $0) },
        setSize: { SandboxKernel.shared.setKeptTerminalSize(id: $0, columns: $1, rows: $2) },
        stop: { SandboxKernel.shared.stopKeptTerminal(id: $0) },
        snapshotEnvironment: TerminalRuntime.live.snapshotEnvironment)
}

/// What a terminal showed, kept as plain lines so it can be shown again after a
/// relaunch. Text, not the bytes the shell sent: replaying bytes would replay
/// their cursor moves and screen switches too, and those overwrite the lines
/// they were meant to restore.
enum TerminalSnapshot {
    static let maximumLines = 2_000

    /// The primary screen and its scrollback, oldest line first. A full-screen
    /// program (an editor, a pager) draws on the other screen and is left out.
    static func lines(of emulator: TerminalEmulator, limit: Int = maximumLines) -> [String] {
        let buffer = emulator.primaryBuffer
        var lines = (buffer.scrollback + buffer.grid).map(text)
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        return Array(lines.suffix(max(1, limit)))
    }

    private static func text(_ row: [TerminalCell]) -> String {
        var line = String(row.lazy.filter { !$0.isWideTrailer }.map(\.character))
        while line.last == " " { line.removeLast() }
        return line
    }

    /// What to print into a new screen: the saved lines, then a dim line marking
    /// where the old shell ended. Printed at the screen's real width, long lines
    /// wrap instead of being cut off.
    static func replay(of lines: [String], marker: String) -> Data {
        guard !lines.isEmpty else { return Data() }
        // Control characters could still act on the screen; a saved line is text only.
        let safe = lines.map { String($0.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }.map(Character.init)) }
        return Data((safe.joined(separator: "\r\n") + "\r\n\u{1B}[2m\(marker)\u{1B}[0m\r\n").utf8)
    }
}

/// One kept terminal while the app runs: its screen, its shell and its saved
/// output. The shell keeps running when the screen closes.
@MainActor
final class TerminalSession: ObservableObject {
    let id: String
    let emulator = TerminalEmulator()
    /// Where the shell starts (`TerminalRecord.directory`).
    private let directory: String?
    @Published private(set) var isRunning = false

    private let host: KeptTerminalHost
    /// Saved lines not yet printed: they wait for the screen's real size.
    private var pendingRestore: (lines: [String], marker: String)?
    private var size: (columns: UInt16, rows: UInt16) = (80, 24)
    private var starting: Task<String?, Never>?
    /// Bumped by `end`: a start that began before it must not leave a shell behind.
    private var startGeneration = 0
    /// Runs when the shell starts or ends.
    var onStateChange: (() -> Void)?

    init(id: String, host: KeptTerminalHost, directory: String? = nil, saved: [String] = [], restoredMarker: String = "") {
        self.id = id
        self.directory = directory
        self.host = host
        if !saved.isEmpty { pendingRestore = (saved, restoredMarker) }
        // Programs ask the terminal questions (cursor position, device type) and wait
        // for the answer. Answer from here, so a shell whose screen is closed still gets one.
        emulator.onResponse = { data in host.send(id, data) }
    }

    /// The lines to save: what is on screen, or the saved lines if they were never shown.
    var savedLines: [String] { pendingRestore?.lines ?? TerminalSnapshot.lines(of: emulator) }

    /// Prints the saved lines, once. Called when the screen has its size, and at
    /// the latest before a shell starts, so its prompt comes after them.
    func restoreIfNeeded() {
        guard let pending = pendingRestore else { return }
        pendingRestore = nil
        emulator.feed(TerminalSnapshot.replay(of: pending.lines, marker: pending.marker))
    }

    /// Starts the shell unless it runs. Returns a failure reason, or nil.
    @discardableResult
    func startIfNeeded() async -> String? {
        if host.isAlive(id) { isRunning = true; return nil }
        if let starting { return await starting.value }
        let host = host, id = id, directory = directory
        let relay = Self.makeRelay(for: self)
        let generation = startGeneration
        let task = Task { @MainActor [weak self] () -> String? in
            if let failure = await host.ensureBooted() { return failure }
            // Ended or deleted while the environment was starting: start nothing.
            guard let self, self.startGeneration == generation else { return nil }
            self.restoreIfNeeded()
            host.snapshotEnvironment()
            let size = self.size
            do {
                try await Task.detached(priority: .userInitiated) {
                    try host.start(id, directory, size.columns, size.rows, { relay.append($0) }, { [weak self] in
                        Task { @MainActor in self?.shellEnded() }
                    })
                }.value
            } catch {
                return error.localizedDescription
            }
            // Ended while the shell was being created: it must not stay behind.
            guard self.startGeneration == generation else { host.stop(id); return nil }
            // The screen may have been sized while the shell was starting.
            host.setSize(id, Int32(self.size.columns), Int32(self.size.rows))
            self.isRunning = true
            self.onStateChange?()
            return nil
        }
        starting = task
        // The screen that asked prints a failure; nothing is written here.
        let failure = await task.value
        starting = nil
        return failure
    }

    /// Nonisolated on purpose: the relay calls `active` on the worker that appends
    /// output, and a closure formed in main-actor code would trap there.
    private nonisolated static func makeRelay(for session: TerminalSession) -> RuntimeTerminalOutput {
        RuntimeTerminalOutput(active: { true }, receive: { [weak session] data in
            MainActor.assumeIsolated { session?.receive(data) }
        })
    }

    private func receive(_ data: Data) {
        emulator.feed(data)
    }

    private func shellEnded() {
        guard !host.isAlive(id) else { return }
        isRunning = false
        onStateChange?()
    }

    func send(_ data: Data) {
        guard !data.isEmpty else { return }
        host.send(id, data)
    }

    /// The screen reports its size after resizing the emulator, so the saved
    /// lines can now be printed at the width they will be read at.
    func resize(columns: Int32, rows: Int32) {
        size = (UInt16(clamping: max(1, columns)), UInt16(clamping: max(1, rows)))
        restoreIfNeeded()
        host.setSize(id, columns, rows)
    }

    /// Ends the shell, including one that is still starting. The screen and its saved output stay.
    func end() {
        startGeneration += 1
        host.stop(id)
        isRunning = false
        onStateChange?()
    }

    /// The runtime a terminal screen talks to. The screen neither starts a
    /// second shell nor stops this one when it closes.
    var screenRuntime: TerminalRuntime {
        let host = host, id = id
        return TerminalRuntime(
            prepare: { 1 },
            isActive: { _ in true },
            setOutput: { _, _ in },
            snapshotEnvironment: {},
            ensureBooted: { [weak self] in await self?.startIfNeeded() },
            start: { _, _ in },
            stop: { _ in },
            send: { host.send(id, $0) },
            setSize: { [weak self] columns, rows in
                Task { @MainActor in self?.resize(columns: columns, rows: rows) }
            },
            didStart: TerminalRuntime.live.didStart)
    }
}

/// The person's terminals: the list, the live sessions and what is saved of each.
@MainActor
final class TerminalSessions: ObservableObject {
    static let shared = TerminalSessions(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Terminals", isDirectory: true))

    @Published private(set) var records: [TerminalRecord] = []
    private var live: [String: TerminalSession] = [:]
    private let directory: URL
    private let host: KeptTerminalHost
    private var observers = Set<AnyCancellable>()

    init(directory: URL, host: KeptTerminalHost = .live, notifications: NotificationCenter = .default) {
        self.directory = directory
        self.host = host
        load()
        // The app can be ended from the background without warning: save what is on screen first.
        notifications.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.saveOutput() } }
            .store(in: &observers)
    }

    /// Most recently used first.
    var sorted: [TerminalRecord] { records.sorted { $0.lastUsedAt > $1.lastUsedAt } }

    func isRunning(_ id: String) -> Bool { live[id]?.isRunning == true || host.isAlive(id) }

    @discardableResult
    func create(now: Date = Date()) -> TerminalRecord {
        let record = TerminalRecord(id: UUID().uuidString.lowercased(), title: nextTitle(), createdAt: now, lastUsedAt: now)
        records.append(record)
        save()
        return record
    }

    /// A Code project's own terminal: named after the project, its shell starting in the project's folder. Made on
    /// first use and found again by that folder, so the project keeps its shell and what it showed.
    func terminal(forProject title: String, directory: String, now: Date = Date()) -> TerminalRecord {
        if let existing = records.first(where: { $0.directory == directory }) { return existing }
        let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let record = TerminalRecord(id: UUID().uuidString.lowercased(), title: trimmed.isEmpty ? nextTitle() : trimmed,
                                    createdAt: now, lastUsedAt: now, directory: directory)
        records.append(record)
        save()
        return record
    }

    /// The terminal Home opens: the one used last, or a first one.
    func mostRecent() -> TerminalRecord { sorted.first ?? create() }

    func rename(_ id: String, to title: String) {
        let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !trimmed.isEmpty, let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].title = trimmed
        save()
    }

    func delete(_ id: String) {
        live.removeValue(forKey: id)?.end()
        host.stop(id)
        records.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: outputURL(id))
        save()
    }

    /// Ends the shell but keeps the terminal and its saved output.
    func end(_ id: String) {
        live[id]?.end()
        host.stop(id)
        saveOutput()
        objectWillChange.send()
    }

    /// Moves a terminal to the top of the list. Call when the person opens it.
    func markUsed(_ id: String, now: Date = Date()) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].lastUsedAt = now
        save()
    }

    func title(of id: String) -> String? { records.first { $0.id == id }?.title }

    /// The live session for a terminal, made on first use with its saved output
    /// replayed. Safe to call while a view is being built: it publishes nothing.
    func session(for id: String) -> TerminalSession? {
        guard records.contains(where: { $0.id == id }) else { return nil }
        if let existing = live[id] { return existing }
        let saved = (try? Data(contentsOf: outputURL(id))).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        let session = TerminalSession(id: id, host: host, directory: records.first { $0.id == id }?.directory, saved: saved,
                                      restoredMarker: AppLocalized("Earlier session ended. New shell below."))
        session.onStateChange = { [weak self] in
            // Off the current update: a shell can start while its screen is being built.
            DispatchQueue.main.async { self?.objectWillChange.send() }
        }
        live[id] = session
        return session
    }

    /// Writes what every live terminal shows, so it can be shown again after a relaunch.
    func saveOutput() {
        guard !live.isEmpty else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (id, session) in live {
            guard let data = try? JSONEncoder().encode(session.savedLines) else { continue }
            try? data.write(to: outputURL(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    // MARK: Storage

    private var indexURL: URL { directory.appendingPathComponent("terminals.json") }
    private func outputURL(_ id: String) -> URL { directory.appendingPathComponent("\(id).lines.json") }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? JSONDecoder().decode([TerminalRecord].self, from: data) else { return }
        records = saved
    }

    private func save() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// "Terminal", then "Terminal 2", "Terminal 3": the lowest number not in use.
    private func nextTitle() -> String {
        let taken = Set(records.map(\.title))
        let first = AppLocalized("Terminal")
        if !taken.contains(first) { return first }
        var number = 2
        while taken.contains(AppLocalized("Terminal \(number)")) { number += 1 }
        return AppLocalized("Terminal \(number)")
    }
}
