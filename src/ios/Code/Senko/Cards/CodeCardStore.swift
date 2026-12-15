import Foundation
import Observation

/// One project's cards and pending suggestions, kept in `<app data>/<project id>/cards.json` beside Phase 2's state (so
/// `CodeStore.forget` removes them with the project), entries keyed by tool-use id and tagged with their chat session.
/// Command transcripts are kept beside it (`transcripts/`, the last 50, each at most 256 KiB). A folder of nil keeps
/// everything in memory (tests). A card is drawn only from here; a row whose id isn't here is today's tool row. Android
/// twin: code/senko/cards/CodeCardStore.kt.
@MainActor @Observable
final class CodeCardStore {
    static let maxTranscripts = 50
    static let maxTranscriptBytes = 256 * 1024
    /// The newest records kept (by the order the host saw the calls), besides the ones still in use (a waiting approval
    /// or suggestion, an Undo Senko can still do with the engine, an action running).
    static let maxRecords = 500
    /// The newest diff cards that keep their changes' lines; older ones say their details are no longer kept.
    static let detailedDiffs = 100
    /// How long a burst of changes waits before one background write.
    static let saveDelay: Duration = .milliseconds(400)

    private(set) var records: [String: CodeCardRecord] = [:]
    /// Suggestions waiting for the person, oldest first.
    private(set) var pending: [CodePendingSuggestions.Pending] = []
    /// What Undo needs to take an edit back with the engine's own undo: only while the buffer Senko edited is still the
    /// one open (same session, same buffer, nothing typed since). Never kept on disk.
    @ObservationIgnored private(set) var live: [String: LiveEdit] = [:]

    @ObservationIgnored let folder: URL?
    private var url: URL? { folder?.appendingPathComponent("cards.json") }
    private var transcripts: URL? { folder?.appendingPathComponent("transcripts", isDirectory: true) }

    struct LiveEdit: Equatable {
        let session: ObjectIdentifier
        let buffer: UInt64
        let afterDigest: Data
    }

    private struct File: Codable {
        var version = 1
        var records: [String: CodeCardRecord] = [:]
        var pending: [CodePendingSuggestions.Pending] = []
    }

    init(folder: URL?) {
        self.folder = folder
        guard let url, let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return }
        records = file.records
        pending = file.pending
        // An approval with no answer from an earlier launch never got one: it was a no.
        for (id, record) in records where record.approval != nil && record.approval?.decision == nil {
            records[id]?.approval?.decision = false
        }
        // A card that waited for the person (or was being carried out) when the app ended does nothing now: it shows
        // Check again, which builds it from what is true now (`CodeActionCards.refresh`).
        for (id, record) in records {
            guard let state = record.action?.state, state == .ready || state == .working else { continue }
            records[id]?.action?.state = .restored
        }
    }

    // MARK: Records

    func record(_ toolUseID: String) -> CodeCardRecord? { records[toolUseID] }

    /// Changes the record under card key `key` (made if missing, tagged with `sessionID` when given), saves, and has its
    /// row drawn again.
    func update(_ key: String, sessionID: String?, _ change: (inout CodeCardRecord) -> Void) {
        var record = records[key] ?? CodeCardRecord()
        if let sessionID { record.sessionID = sessionID }
        change(&record)
        records[key] = record.isEmpty && record.providerID == nil ? nil : record
        save()
        // A waiting approval brings its own top into view (`CodeApprovalCardView`); the list doesn't follow the bottom.
        let waiting = (record.approval.map { $0.decision == nil } ?? false) || record.action?.state == .ready
        NotificationCenter.default.post(name: .editorToolCardChanged, object: record.providerID ?? key,
                                        userInfo: waiting ? [MessageListBlockResize.keepsPosition: true] : nil)
    }

    // MARK: Keys

    /// A new card key for one tool call the host is about to run (`providerID`: the row's tool-use id; `family`: its
    /// kind family). Every call the host sees gets one, cards or not, so rows find their call by rank.
    func mint(providerID: String, family: String, sessionID: String?) -> String {
        let key = UUID().uuidString
        nextSeq = max(nextSeq, (records.values.compactMap(\.seq).max() ?? 0) + 1)
        records[key] = CodeCardRecord(sessionID: sessionID, providerID: providerID, family: family, seq: nextSeq)
        nextSeq += 1
        save()
        return key
    }

    @ObservationIgnored private var nextSeq = 0

    /// The card keys of calls with this provider id, oldest first.
    func keys(forProvider providerID: String) -> [String] {
        records.filter { $0.value.providerID == providerID }
            .sorted { ($0.value.seq ?? 0) < ($1.value.seq ?? 0) }.map(\.key)
    }

    /// The newest call's record with this provider id.
    func latest(forProvider providerID: String) -> CodeCardRecord? { keys(forProvider: providerID).last.flatMap { records[$0] } }

    /// The key of the call a row names: provider id and family, `rank` calls back from the newest.
    func key(provider providerID: String, family: String, rank: Int) -> String? {
        let keys = keys(forProvider: providerID).filter { records[$0]?.family == family }
        guard rank >= 0, rank < keys.count else { return nil }
        return keys[keys.count - 1 - rank]
    }

    // MARK: Work in progress

    /// Card keys (and suggestion ids) an action is running for: their buttons are off, and a second tap does nothing.
    private(set) var busy: Set<String> = []

    /// Starts work on `id`; false when work on it already runs (the caller does nothing).
    func begin(_ id: String) -> Bool { busy.insert(id).inserted }

    func end(_ id: String) { busy.remove(id) }

    /// Drops the entries of chats other than `sessionID` (the project's one chat; a deleted chat's cards go). Entries
    /// with no session (written before the chat had one) stay.
    func prune(keeping sessionID: String?) {
        // No session found (none yet, or the lookup failed): nothing is dropped.
        guard let sessionID else { return }
        let kept = records.filter { $0.value.sessionID == nil || $0.value.sessionID == sessionID }
        guard kept.count != records.count else { return }
        records = kept
        pending = pending.filter { kept[$0.cardID] != nil }
        save()
    }

    func setLive(_ toolUseID: String, _ edit: LiveEdit?) { live[toolUseID] = edit }

    // MARK: Pending

    func setPending(_ list: [CodePendingSuggestions.Pending]) {
        pending = list
        save()
    }

    // MARK: Transcripts

    /// Keeps `text` (its last 256 KiB) as transcript `id`; the oldest go past 50.
    func saveTranscript(_ id: String, _ text: String) {
        guard let transcripts else { memoryTranscripts[id] = Self.capped(text); return }
        try? FileManager.default.createDirectory(at: transcripts, withIntermediateDirectories: true)
        try? Data(Self.capped(text).utf8).write(to: transcripts.appendingPathComponent(id + ".txt"), options: .atomic)
        let files = (try? FileManager.default.contentsOfDirectory(at: transcripts, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard files.count > Self.maxTranscripts else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(files.count - Self.maxTranscripts) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func transcript(_ id: String) -> String? {
        guard let transcripts else { return memoryTranscripts[id] }
        return try? String(contentsOf: transcripts.appendingPathComponent(id + ".txt"), encoding: .utf8)
    }

    @ObservationIgnored private var memoryTranscripts: [String: String] = [:]

    /// The last 256 KiB of `text`, cut at a character.
    static func capped(_ text: String) -> String {
        let bytes = Array(text.utf8)
        guard bytes.count > maxTranscriptBytes else { return text }
        var start = bytes.count - maxTranscriptBytes
        // Not in the middle of a character: skip continuation bytes.
        while start < bytes.count, bytes[start] & 0xC0 == 0x80 { start += 1 }
        return String(decoding: bytes[start...], as: UTF8.self)
    }

    // MARK: Saving

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var unsaved = false
    #if DEBUG
    /// Tests: writes that ran on the main thread.
    @ObservationIgnored private(set) var savesOnMainForTests = 0
    #endif
    /// One writer for every project's store, in order: a later snapshot never lands before an earlier one.
    private static let writer = DispatchQueue(label: "com.usesenko.code.cards", qos: .utility)

    /// A write after the burst of changes ends (`saveDelay`), off the main thread.
    private func save() {
        guard url != nil else { return }
        unsaved = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            await self.write()
        }
    }

    /// Writes what is pending now and waits for it (the project closing, the app leaving the foreground).
    func flush() async {
        saveTask?.cancel()
        saveTask = nil
        await write()
    }

    private func write() async {
        guard let url, let folder else { return }
        if unsaved {
            unsaved = false
            trim()
        }
        let file = File(records: records, pending: pending)
        let onMain: Bool = await withCheckedContinuation { done in
            Self.writer.async {
                let onMain = Thread.isMainThread
                if let data = try? JSONEncoder().encode(file) {
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try? data.write(to: url, options: .atomic)
                }
                done.resume(returning: onMain)
            }
        }
        #if DEBUG
        if onMain { savesOnMainForTests += 1 }
        #else
        _ = onMain
        #endif
    }

    /// Keeps the store small: the newest `maxRecords` records and those still in use; diff lines only for the newest
    /// `detailedDiffs` diff cards (and those in use). Rows whose card changed are measured again.
    private func trim() {
        let inUse = Set(pending.map(\.cardID)).union(busy).union(live.keys)
            .union(records.filter { $0.value.approval.map { $0.decision == nil } ?? false }.map(\.key))
            .union(records.filter { [.ready, .working, .restored].contains($0.value.action?.state) }.map(\.key))
        let newestFirst = records.sorted { ($0.value.seq ?? 0, $0.key) > ($1.value.seq ?? 0, $1.key) }.map(\.key)
        var changed: [String] = []
        if records.count > Self.maxRecords {
            let kept = Set(newestFirst.prefix(Self.maxRecords)).union(inUse)
            for key in newestFirst where !kept.contains(key) {
                if let provider = records[key]?.providerID { changed.append(provider) }
                records[key] = nil
            }
        }
        var detailed = 0
        for key in newestFirst {
            guard let diff = records[key]?.diff, !diff.hunks.isEmpty else { continue }
            if inUse.contains(key) { continue }
            if detailed < Self.detailedDiffs { detailed += 1; continue }
            records[key]?.diff?.hunks = []
            records[key]?.diff?.detailsDropped = true
            if let provider = records[key]?.providerID { changed.append(provider) }
        }
        for provider in Set(changed) { NotificationCenter.default.post(name: .editorToolCardChanged, object: provider) }
    }
}
