import CloudKit
import Foundation

private let migrationLogger = AppLogger(category: "iCloud")

// MARK: - Persisted state (§2.2)

enum MigrationStatus: String, Codable, Sendable {
    case pending
    case inProgress = "in_progress"
    case completed
    case failed
}

enum MigrationPhase: String, Codable, Sendable, CaseIterable {
    case detect, v1FullFetch, v2ZonesCreate, v2InitialPush, v1ZoneDelete, lock, completed
}

/// `migration-state.json`. Dates use the default `JSONEncoder` strategy
/// (seconds since 2001), as every shipped build wrote them.
struct MigrationState: Codable, Equatable, Sendable {
    var status: MigrationStatus
    var phase: MigrationPhase
    var startedAt: Date?
    var lastUpdatedAt: Date
    var progress: [String: Int]
    var lastError: String?
    var phaseFailureCount: Int

    init(status: MigrationStatus, phase: MigrationPhase, startedAt: Date?, lastUpdatedAt: Date,
         progress: [String: Int], lastError: String?, phaseFailureCount: Int) {
        self.status = status
        self.phase = phase
        self.startedAt = startedAt
        self.lastUpdatedAt = lastUpdatedAt
        self.progress = progress
        self.lastError = lastError
        self.phaseFailureCount = phaseFailureCount
    }

    static func fresh(at now: Date) -> MigrationState {
        MigrationState(status: .inProgress, phase: .detect, startedAt: now, lastUpdatedAt: now, progress: [:],
                       lastError: nil, phaseFailureCount: 0)
    }

    private enum CodingKeys: String, CodingKey {
        case status, phase, startedAt, lastUpdatedAt, progress, lastError, phaseFailureCount
    }

    /// Lenient: a missing or unknown value falls back instead of discarding
    /// the whole file, so files from any older build keep loading.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap(MigrationStatus.init(rawValue:)) ?? .pending
        phase = (try? c.decodeIfPresent(String.self, forKey: .phase)).flatMap(MigrationPhase.init(rawValue:)) ?? .detect
        startedAt = try? c.decodeIfPresent(Date.self, forKey: .startedAt)
        lastUpdatedAt = (try? c.decodeIfPresent(Date.self, forKey: .lastUpdatedAt)) ?? startedAt ?? Date(timeIntervalSinceReferenceDate: 0)
        progress = (try? c.decodeIfPresent([String: Int].self, forKey: .progress)) ?? [:]
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        phaseFailureCount = max(0, (try? c.decodeIfPresent(Int.self, forKey: .phaseFailureCount)) ?? 0)
    }
}

enum MigrationError: LocalizedError, Equatable {
    /// Not a failure: the phase waits for the next launch.
    case deferredUntilNextLaunch(remaining: Int)
    /// The v1 delete safeguard refused (counts toward the failure cap).
    case safeguard(String)

    var errorDescription: String? {
        switch self {
        // Older builds stored this wording as a failure; `runIfNeeded`
        // recognises "Deferred" and resumes them.
        case .deferredUntilNextLaunch(let remaining): return "Deferred until next launch (\(remaining) remaining)"
        case .safeguard(let message): return message
        }
    }
}

/// What the migration UI shows while a requested migration runs.
struct MigrationProgressSummary: Equatable, Sendable {
    var phase: MigrationPhase
    var status: MigrationStatus
    var pushDone: Int
    var pushTotal: Int
    var lastError: String?
    var isSuspended: Bool
}

// MARK: - Store seam

/// The chat store calls the migration makes. `ChatStore` conforms as is.
protocol MigrationStore: Actor {
    func markAllLocalForReupload(force: Bool)
    func countDirtyRecords() -> (total: Int, byType: [String: Int])
    func countDirtyV2ByPriority() -> (newCount: Int, migrationCount: Int)
    func clearMigrationBacklog() -> Int
    func clearAllPushedRecords() -> Int
    func countPushedRecords() -> Int
    func countBacklogBaseline() -> (sessions: Int, messages: Int, compactMarkers: Int, singletons: Int)
    func countLocalV2Eligible() -> Int
    func sessionCount() -> Int
}

extension ChatStore: MigrationStore {}

// MARK: - Engine (§8.1)

/// The opt-in v1 → v2 history migration: queue all local history for
/// upload, wait for it to drain, then delete this device's v1 zone behind a
/// safeguard. Main-actor; one run at a time.
@MainActor
final class MigrationEngine {
    static let shared = MigrationEngine()

    enum Key {
        static let status = "cloudSync.v2.migrationStatus"
        static let suspended = "cloudSync.v2.migrationSuspended"
        static let canceledRemaining = "cloudSync.v2.migrationCanceledRemaining"
        static let pushedCumulative = "cloudSync.v2.pushedCumulative"
    }

    nonisolated static let maxPhaseFailures = 5
    nonisolated static let coreStartWait: TimeInterval = 30
    nonisolated static let initialPushCoreWait: TimeInterval = 180
    nonisolated static let drainTimeout: TimeInterval = 30 * 60
    nonisolated static let drainPollInterval: TimeInterval = 2
    nonisolated static let cloudCountLimit = 10_000
    nonisolated static let progressKeyPrefix = "v2InitialPush."
    nonisolated static let dirtyRemainingKey = "v2InitialPush.dirtyRemaining"

    struct Dependencies {
        var store: @MainActor () -> any MigrationStore
        var zones: SyncZoneAdmin
        var defaults: UserDefaults
        var stateURL: URL
        var now: @MainActor () -> Date
        var sleep: @MainActor (TimeInterval) async throws -> Void
        var isSyncEnabled: @MainActor () -> Bool
        var isCoreRunning: @MainActor () -> Bool
        /// `SyncV2Bootstrap.startIfEnabled()`.
        var bootstrapSync: @MainActor () async -> Void
        /// Starts the core (the v2 zones are created on start).
        var startCore: @MainActor () async -> Void
        var sendNow: @MainActor () async -> Void
        var ownZoneName: @MainActor () -> String
        /// Skills and env items for the progress denominator.
        var extraRecordCounts: @MainActor () -> Int

        @MainActor static func live() -> Dependencies {
            let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            return Dependencies(
                store: { ChatStore.shared },
                zones: LiveSyncZoneAdmin(),
                defaults: .standard,
                stateURL: library.appendingPathComponent("SenkoChat/cloud-sync-v2/migration-state.json"),
                now: Date.init,
                sleep: { seconds in try await Task.sleep(nanoseconds: SyncCore.nanoseconds(seconds)) },
                isSyncEnabled: { SyncV2Bootstrap.isEnabled },
                isCoreRunning: { SyncCore.shared.isRunning },
                bootstrapSync: { await SyncV2Bootstrap.startIfEnabled() },
                startCore: { await SyncCore.shared.start() },
                sendNow: { await SyncCore.shared.sendNow(trigger: .migration) },
                ownZoneName: { DeviceIdentity.zoneName },
                extraRecordCounts: { SkillStore.shared.userSkills.count + EnvVarStore.shared.entries.count })
        }
    }

    private let deps: Dependencies
    private var isRunning = false
    /// Bumped by cancel and reset so a run in flight stops without writing.
    private var runToken = 0

    convenience init() {
        self.init(dependencies: .live())
    }

    init(dependencies: Dependencies) {
        deps = dependencies
    }

    private var defaults: UserDefaults { deps.defaults }

    // MARK: Status

    func currentStatus() -> MigrationStatus {
        defaults.string(forKey: Key.status).flatMap(MigrationStatus.init(rawValue:)) ?? .pending
    }

    private func setStatus(_ status: MigrationStatus) {
        defaults.set(status.rawValue, forKey: Key.status)
    }

    func isCanceledByUser() -> Bool {
        !SyncV2Bootstrap.isMigrationRequested(in: defaults) && defaults.integer(forKey: Key.canceledRemaining) > 0
    }

    func lastErrorIfFailed() -> String? {
        guard currentStatus() == .failed else { return nil }
        return loadState()?.lastError
    }

    /// Local history rows not yet counted as pushed.
    func unmigratedHistoryCount() async -> Int {
        let eligible = await deps.store().countLocalV2Eligible()
        return max(0, eligible - defaults.integer(forKey: Key.pushedCumulative))
    }

    func progressSummary() async -> MigrationProgressSummary? {
        guard SyncV2Bootstrap.isMigrationRequested(in: defaults) else { return nil }
        let status = currentStatus()
        guard status == .pending || status == .inProgress else { return nil }
        let store = deps.store()
        let done = await store.countPushedRecords()
        let base = await store.countBacklogBaseline()
        let files = max(0, defaults.integer(forKey: SyncDirtyLedger.BacklogKey.extraSessionFiles))
        let total = base.sessions + base.messages + base.compactMarkers + base.singletons + files + deps.extraRecordCounts()
        let state = loadState()
        return MigrationProgressSummary(phase: state?.phase ?? .detect, status: status, pushDone: done,
                                        pushTotal: max(total, done), lastError: state?.lastError,
                                        isSuspended: defaults.bool(forKey: Key.suspended))
    }

    // MARK: User actions

    /// Opts in (again). Keeps the backlog marker and scan cursor, so a
    /// resumed migration continues instead of restaging everything.
    func requestMigration() {
        SyncV2Bootstrap.setMigrationRequested(true, in: defaults)
        defaults.removeObject(forKey: Key.canceledRemaining)
        defaults.set(false, forKey: SyncDirtyLedger.BacklogKey.canceled)
        if var state = loadState() {
            state.status = .pending
            state.lastError = nil
            state.phaseFailureCount = 0
            if [.v1ZoneDelete, .lock, .completed].contains(state.phase) { state.phase = .v2InitialPush }
            state.lastUpdatedAt = deps.now()
            saveState(state)
        }
        setStatus(.pending)
        migrationLogger.info("[Migration] requested")
    }

    /// Stops the migration and drops the queued backlog; the user's own
    /// changes stay queued. The scan cursor is kept for a later resume.
    func cancelMigration() async {
        runToken += 1
        // Stop the backlog scan before dropping its rows, so it can't stage
        // another window afterwards.
        defaults.set(true, forKey: SyncDirtyLedger.BacklogKey.canceled)
        let dropped = await deps.store().clearMigrationBacklog()
        SyncV2Bootstrap.setMigrationRequested(false, in: defaults)
        defaults.set(dropped, forKey: Key.canceledRemaining)
        defaults.removeObject(forKey: Key.suspended)
        setStatus(.completed)
        if var state = loadState() {
            state.status = .completed
            state.lastUpdatedAt = deps.now()
            saveState(state)
        }
        migrationLogger.info("[Migration] canceled, dropped=\(dropped)")
    }

    /// Forgets all local migration bookkeeping. Never touches iCloud.
    func resetMigrationProgress() async {
        runToken += 1
        defaults.set(true, forKey: SyncDirtyLedger.BacklogKey.canceled)
        let store = deps.store()
        let dropped = await store.clearMigrationBacklog()
        let pushed = await store.clearAllPushedRecords()
        try? FileManager.default.removeItem(at: deps.stateURL)
        for key in [Key.status, SyncDirtyLedger.BacklogKey.initialMarked, SyncDirtyLedger.BacklogKey.cursor,
                    Key.pushedCumulative, SyncDirtyLedger.BacklogKey.extraSessionFiles, Key.canceledRemaining,
                    Key.suspended] {
            defaults.removeObject(forKey: key)
        }
        defaults.set(false, forKey: SyncDirtyLedger.BacklogKey.canceled)
        SyncV2Bootstrap.setMigrationRequested(false, in: defaults)
        migrationLogger.info("[Migration] reset, backlog=\(dropped) pushed=\(pushed)")
    }

    // MARK: Run

    /// Runs (or resumes) a requested migration. Returns at once while
    /// another run is active.
    func runIfNeeded() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        guard SyncV2Bootstrap.isMigrationRequested(in: defaults) else { return }
        // Cancel and reset bump the token; every await below re-checks it
        // before writing state, so a stopped run never rewrites the file.
        let token = runToken

        if deps.isSyncEnabled(), !deps.isCoreRunning() {
            await deps.bootstrapSync()
            await wait(upTo: Self.coreStartWait, step: 1) { deps.isCoreRunning() }
            guard token == runToken, SyncV2Bootstrap.isMigrationRequested(in: defaults) else { return }
        }

        var state = loadState()
        switch currentStatus() {
        case .completed:
            return
        case .failed:
            guard let error = state?.lastError, Self.isRecoverableLegacyFailure(error) else { return }
            var recovered = state ?? .fresh(at: deps.now())
            recovered.status = .pending
            recovered.phase = .v2InitialPush
            recovered.lastError = nil
            recovered.phaseFailureCount = 0
            saveState(recovered)
            setStatus(.pending)
            state = recovered
            migrationLogger.info("[Migration] resuming a run an older build marked failed")
        case .pending, .inProgress:
            break
        }
        // Without sync nothing would upload and the drain wait would run out;
        // the boot steps call this again once sync is on.
        guard deps.isSyncEnabled() else {
            migrationLogger.info("[Migration] waiting: iCloud sync is off")
            return
        }

        var current = state ?? .fresh(at: deps.now())
        current.status = .inProgress
        current.startedAt = current.startedAt ?? deps.now()
        current.lastUpdatedAt = deps.now()
        setStatus(.inProgress)
        saveState(current)

        while current.phase != .completed {
            guard token == runToken, SyncV2Bootstrap.isMigrationRequested(in: defaults) else { return }
            do {
                let next = try await run(current.phase, state: &current, token: token)
                guard token == runToken else { return }
                migrationLogger.info("[Migration] \(current.phase.rawValue) → \(next.rawValue)")
                current.phase = next
                current.phaseFailureCount = 0
                current.lastError = nil
                current.lastUpdatedAt = deps.now()
                saveState(current)
                defaults.removeObject(forKey: Key.suspended)
            } catch MigrationError.deferredUntilNextLaunch(let remaining) {
                guard token == runToken else { return }
                current.lastUpdatedAt = deps.now()
                saveState(current)
                defaults.set(true, forKey: Key.suspended)
                migrationLogger.info("[Migration] \(current.phase.rawValue) deferred, remaining=\(remaining)")
                return
            } catch {
                guard token == runToken else { return }
                current.phaseFailureCount += 1
                current.lastError = error.localizedDescription
                current.lastUpdatedAt = deps.now()
                migrationLogger.warning("[Migration] \(current.phase.rawValue) failed (\(current.phaseFailureCount)): \(error.localizedDescription)")
                if current.phaseFailureCount >= Self.maxPhaseFailures {
                    current.status = .failed
                    saveState(current)
                    setStatus(.failed)
                    return
                }
                saveState(current)
                let backoff = pow(2, Double(current.phaseFailureCount)) * 2
                do { try await deps.sleep(backoff) } catch { return }
            }
        }
        current.status = .completed
        current.lastUpdatedAt = deps.now()
        saveState(current)
        setStatus(.completed)
        defaults.removeObject(forKey: Key.suspended)
        migrationLogger.info("[Migration] completed")
    }

    /// Runs one phase and returns the next one.
    private func run(_ phase: MigrationPhase, state: inout MigrationState, token: Int) async throws -> MigrationPhase {
        switch phase {
        case .detect, .v1FullFetch:
            return .v2ZonesCreate
        case .v2ZonesCreate:
            await deps.startCore()
            return .v2InitialPush
        case .v2InitialPush:
            try await initialPush(state: &state, token: token)
            return .v1ZoneDelete
        case .v1ZoneDelete:
            try await deleteV1Zone(token: token)
            return .lock
        case .lock, .completed:
            return .completed
        }
    }

    /// Queues all local history, sends, and waits for the queue to drain.
    private func initialPush(state: inout MigrationState, token: Int) async throws {
        let store = deps.store()
        await store.markAllLocalForReupload(force: false)
        let counts = await store.countDirtyRecords().byType
        try checkRun(token)
        for (type, count) in counts {
            state.progress[Self.progressKeyPrefix + type] = count
        }
        saveState(state)
        await wait(upTo: Self.initialPushCoreWait, step: Self.drainPollInterval) { deps.isCoreRunning() }
        try checkRun(token)
        await deps.sendNow()

        let deadline = deps.now().addingTimeInterval(Self.drainTimeout)
        var remaining = await pendingUploads(store)
        while remaining > 0, deps.now() < deadline {
            // Sync switched off or the run was canceled: try again later.
            guard token == runToken, deps.isSyncEnabled() else { break }
            do { try await deps.sleep(Self.drainPollInterval) } catch { break }
            remaining = await pendingUploads(store)
        }
        try checkRun(token)
        guard remaining == 0 else {
            state.progress[Self.dirtyRemainingKey] = remaining
            throw MigrationError.deferredUntilNextLaunch(remaining: remaining)
        }
        state.progress.removeValue(forKey: Self.dirtyRemainingKey)
    }

    /// Rows a send can still pick up (unsendable types never drain).
    private func pendingUploads(_ store: any MigrationStore) async -> Int {
        let counts = await store.countDirtyV2ByPriority()
        return counts.newCount + counts.migrationCount
    }

    /// Deletes this device's v1 zone, but only when the v2 copy looks
    /// complete enough (§8.1 safeguard).
    private func deleteV1Zone(token: Int) async throws {
        let store = deps.store()
        let sessions = await store.sessionCount()
        let messages = await store.countBacklogBaseline().messages
        var cloudSessions: Int?
        if sessions > 0 {
            do {
                cloudSessions = try await deps.zones.countRecords(ofType: "SessionV2",
                                                                  inZone: ICloudSharedZoneTransport.sharedZoneName,
                                                                  key: "sessionId", limit: Self.cloudCountLimit)
            } catch let error where LegacyZoneTools.isMissingZoneOrItem(error) {
                cloudSessions = 0
            } catch {
                migrationLogger.warning("[Migration] cloud session count failed: \(error.localizedDescription)")
                cloudSessions = nil
            }
        }
        // The count can take a while; a cancel or reset meanwhile wins.
        try checkRun(token)
        switch Self.v1DeleteDecision(localSessions: sessions, localMessages: messages, cloudSessions: cloudSessions) {
        case .deferUntilNextLaunch(let remaining):
            throw MigrationError.deferredUntilNextLaunch(remaining: remaining)
        case .fail(let message):
            throw MigrationError.safeguard(message)
        case .deleteZone:
            do {
                try await LegacyZoneTools.deleteOwnZone(zoneName: deps.ownZoneName(), admin: deps.zones)
            } catch let error where LegacyZoneTools.isTransientCKError(error) {
                throw MigrationError.deferredUntilNextLaunch(remaining: 0)
            }
        }
    }

    enum V1DeleteDecision: Equatable, Sendable {
        case deleteZone
        case deferUntilNextLaunch(remaining: Int)
        case fail(String)
    }

    /// The safeguard. No local sessions but some messages means the database
    /// may be unreadable, so wait. An unknown cloud count waits too. A cloud
    /// copy with fewer than half the local sessions refuses.
    nonisolated static func v1DeleteDecision(localSessions: Int, localMessages: Int, cloudSessions: Int?) -> V1DeleteDecision {
        if localSessions <= 0 {
            return localMessages > 0 ? .deferUntilNextLaunch(remaining: localMessages) : .deleteZone
        }
        guard let cloud = cloudSessions else { return .deferUntilNextLaunch(remaining: localSessions) }
        if cloud < localSessions / 2 {
            return .fail("v2 cloud count (\(cloud)) far below local (\(localSessions)) — aborting v1 zone delete")
        }
        return .deleteZone
    }

    /// Failures older builds recorded for what is now a deferral.
    nonisolated static func isRecoverableLegacyFailure(_ error: String) -> Bool {
        error.contains("did not drain") || error.contains("Deferred")
    }

    // MARK: Helpers

    /// Throws once cancel or reset has replaced this run's token; the run
    /// loop then returns without writing state.
    private func checkRun(_ token: Int) throws {
        guard token == runToken else { throw CancellationError() }
    }

    private func wait(upTo seconds: TimeInterval, step: TimeInterval, until done: @MainActor () -> Bool) async {
        let deadline = deps.now().addingTimeInterval(seconds)
        while !done(), deps.now() < deadline {
            do { try await deps.sleep(step) } catch { return }
        }
    }

    func loadState() -> MigrationState? {
        guard let data = try? Data(contentsOf: deps.stateURL) else { return nil }
        do {
            return try JSONDecoder().decode(MigrationState.self, from: data)
        } catch {
            migrationLogger.warning("[Migration] state file unreadable: \(error.localizedDescription)")
            return nil
        }
    }

    private func saveState(_ state: MigrationState) {
        do {
            try FileManager.default.createDirectory(at: deps.stateURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: deps.stateURL, options: .atomic)
        } catch {
            migrationLogger.error("[Migration] state save failed: \(error.localizedDescription)")
        }
    }
}
