import Foundation

private let trackerLogger = AppLogger(category: "iCloud")

/// Session-file changes waiting to become ledger marks (icloud-sync spec §7.2).
///
/// The runtime's host-mount observer reports verified writes and deletes;
/// each send drains them into `sync_dirty_records` as `SessionFile` marks.
actor SessionFileChangeTracker {
    static let shared = SessionFileChangeTracker()

    enum Operation: Sendable { case upsert, delete }

    struct PendingChange: Sendable, Equatable {
        var op: Operation
        /// Wall-clock time the change was recorded.
        var lastTouched: Date
        /// Reported by the mount observer (the file system confirmed it).
        var verified: Bool
        /// Monotonic time of the observation; a newer one wins.
        var observedAtNs: UInt64
    }

    /// Subfolders of a session whose files sync.
    nonisolated static let syncedSubdirectories: Set<String> = ["workspace", "attachments", "browser", "offloads"]
    /// The guest path of the session folder inside the runtime.
    nonisolated static let guestSessionRoot = "/var/senko/"
    nonisolated static let mtimeSlack: TimeInterval = 1
    nonisolated static let unverifiedLifetime: TimeInterval = 30

    private var pending: [String: [String: PendingChange]] = [:]
    private let now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    // MARK: Path resolution

    /// The session-relative path of `rawPath`, or nil when it is not a synced
    /// session file. Accepts the guest form `/var/senko/<rest>` and the host
    /// forms `<base>/<sid>/<rest>` and `/private<base>/<sid>/<rest>` (plain
    /// prefixes, no symlink resolution). `<rest>` must contain `/` and start
    /// with a synced subfolder, and no component may be hidden (dot-named):
    /// the full scan and export skip those (`SessionFileScan.isHidden`).
    nonisolated static func resolveSessionRelative(rawPath: String, sessionId: String, senkoBaseURL: URL) -> String? {
        let hostRoot = senkoBaseURL.path + "/" + sessionId + "/"
        let rest: Substring
        if rawPath.hasPrefix(guestSessionRoot) {
            rest = rawPath.dropFirst(guestSessionRoot.count)
        } else if !sessionId.isEmpty, rawPath.hasPrefix(hostRoot) {
            rest = rawPath.dropFirst(hostRoot.count)
        } else if !sessionId.isEmpty, rawPath.hasPrefix("/private" + hostRoot) {
            rest = rawPath.dropFirst(("/private" + hostRoot).count)
        } else {
            return nil
        }
        guard let slash = rest.firstIndex(of: "/"), syncedSubdirectories.contains(String(rest[..<slash])),
              rest.index(after: slash) < rest.endIndex, !SessionFileScan.isHidden(rest) else { return nil }
        return String(rest)
    }

    // MARK: Recording

    /// Records changes. `op` 0 = write, anything else = delete. Paths that are
    /// not synced session files are ignored; an observation older than the
    /// one already pending for the same file is ignored.
    func recordBatch(_ items: [(sid: String, rawPath: String, op: Int, tsNs: UInt64)],
                     senkoBaseURL: URL, verified: Bool = false) {
        let touched = now()
        for item in items {
            guard let relative = Self.resolveSessionRelative(rawPath: item.rawPath, sessionId: item.sid,
                                                             senkoBaseURL: senkoBaseURL) else { continue }
            let change = PendingChange(op: item.op == 0 ? .upsert : .delete, lastTouched: touched,
                                       verified: verified, observedAtNs: item.tsNs)
            if let existing = pending[item.sid]?[relative], existing.observedAtNs > item.tsNs { continue }
            pending[item.sid, default: [:]][relative] = change
        }
    }

    // MARK: Draining

    /// Removes and returns one session's pending changes (used before an
    /// explicit delete in the file browser).
    func drainSession(_ sessionId: String) -> [String: PendingChange] {
        pending.removeValue(forKey: sessionId) ?? [:]
    }

    /// Removes and returns what is ready to send: verified changes and
    /// deletes always; an unverified write once its file is missing or its
    /// mtime has caught up with the recorded time (1 s slack). An unverified
    /// write that never catches up is dropped after 30 s.
    func drainAllWithMtimeFilter(senkoBaseURL: URL) -> [String: [String: PendingChange]] {
        let current = now()
        var ready: [String: [String: PendingChange]] = [:]
        for (sid, changes) in pending {
            var kept: [String: PendingChange] = [:]
            for (relative, change) in changes {
                if change.verified || change.op == .delete {
                    ready[sid, default: [:]][relative] = change
                    continue
                }
                let url = senkoBaseURL.appendingPathComponent(sid).appendingPathComponent(relative)
                let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
                if let mtime, mtime < change.lastTouched.addingTimeInterval(-Self.mtimeSlack) {
                    if current.timeIntervalSince(change.lastTouched) <= Self.unverifiedLifetime {
                        kept[relative] = change
                    }
                } else {
                    ready[sid, default: [:]][relative] = change
                }
            }
            pending[sid] = kept.isEmpty ? nil : kept
        }
        return ready
    }

    /// Drains ready changes into the ledger as `SessionFile` marks.
    func drainIntoLedger(senkoBaseURL: URL, store: any SyncCoreStore) async {
        let ready = drainAllWithMtimeFilter(senkoBaseURL: senkoBaseURL)
        for (sid, changes) in ready {
            for (relative, change) in changes.sorted(by: { $0.key < $1.key }) {
                await store.markDirty(recordType: "SessionFile", recordId: "\(sid):\(relative)",
                                      operation: change.op == .delete ? "delete" : "upsert", priority: 0)
            }
        }
    }
}

// MARK: - Runtime mount hook

/// Called by the runtime's host-mount observer (on its own queue) with the
/// changed files under writable mounts. Changes under the Senko session root
/// are recorded as verified session-file changes; changes under `skills/` owe
/// the skill store a rescan.
func recordRuntimeMountChanges(_ changes: [RuntimeMountObserver.Change]) {
    let base = ChatStore.shared.senkoBaseURL.resolvingSymlinksInPath().standardizedFileURL
    let items = SessionMountChangeRouter.route(changes, resolvedBase: base, observedAtNs: DispatchTime.now().uptimeNanoseconds)
    if !items.sessionChanges.isEmpty {
        let batch = items.sessionChanges
        Task { await SessionFileChangeTracker.shared.recordBatch(batch, senkoBaseURL: base, verified: true) }
    }
    if items.touchesSkills {
        Task { @MainActor in SkillFilesystemNotifier.shared.markDirty() }
    }
}

/// Pure routing of mount changes, split out for tests.
enum SessionMountChangeRouter {
    struct Routed {
        var sessionChanges: [(sid: String, rawPath: String, op: Int, tsNs: UInt64)] = []
        var touchesSkills = false
    }

    /// Session ids are plain tokens: ASCII letters, digits, `_` and `-`.
    static func isValidSessionId(_ id: Substring) -> Bool {
        !id.isEmpty && id.unicodeScalars.allSatisfy {
            ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x41 && $0.value <= 0x5A)
                || ($0.value >= 0x61 && $0.value <= 0x7A) || $0 == "_" || $0 == "-"
        }
    }

    static func route(_ changes: [RuntimeMountObserver.Change], resolvedBase: URL, observedAtNs: UInt64) -> Routed {
        var routed = Routed()
        let root = resolvedBase.path + "/"
        for change in changes where change.path.hasPrefix(root) {
            let rest = change.path.dropFirst(root.count)
            let first = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            if first == "skills" {
                routed.touchesSkills = true
                continue
            }
            guard isValidSessionId(first),
                  SessionFileChangeTracker.resolveSessionRelative(rawPath: change.path, sessionId: String(first),
                                                                   senkoBaseURL: resolvedBase) != nil
            else { continue }
            routed.sessionChanges.append((sid: String(first), rawPath: change.path, op: change.deleted ? 1 : 0,
                                          tsNs: observedAtNs))
        }
        return routed
    }
}

// MARK: - Skills notifier

/// Owes the skill store one rescan after skill files changed on disk
/// (§7.2). The rescan runs at the end of an agent turn, on scene changes, or
/// 60 s after the first change at the latest.
@MainActor
final class SkillFilesystemNotifier {
    static let shared = SkillFilesystemNotifier()

    nonisolated static let fallbackDelay: TimeInterval = 60

    private(set) var rescanOwed = false
    private var fallback: Task<Void, Never>?
    private let rescan: @MainActor () -> Void

    init(rescan: @escaping @MainActor () -> Void = { SkillStore.shared.rescanAndMarkChangedSkillsDirty() }) {
        self.rescan = rescan
    }

    func markDirty() {
        rescanOwed = true
        guard fallback == nil else { return }
        fallback = Task { [weak self] in
            try? await Task.sleep(nanoseconds: SyncCore.nanoseconds(Self.fallbackDelay))
            guard !Task.isCancelled else { return }
            self?.drainIfDirty(reason: "fallback-60s")
        }
    }

    func drainIfDirty(reason: String) {
        fallback?.cancel()
        fallback = nil
        guard rescanOwed else { return }
        rescanOwed = false
        trackerLogger.info("[SkillNotifier] rescan reason=\(reason)")
        rescan()
    }

    /// Like `drainIfDirty`, but the rescan runs on a later main-actor turn so
    /// the caller (a scene-phase handler) returns at once.
    func drainIfDirtyAsync(reason: String) {
        guard rescanOwed else { return }
        Task { @MainActor [weak self] in self?.drainIfDirty(reason: reason) }
    }
}
