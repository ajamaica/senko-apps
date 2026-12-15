import CloudKit
import Foundation

private let transportLogger = AppLogger(category: "iCloud")

/// The iCloud transport (icloud-sync spec §4): CKSyncEngine on the private
/// database of `iCloud.com.usesenko.app`, three shared zones, a record cache
/// that keeps server copies, a recent-window query poll and Force Pull.
///
/// All state is main-actor. Engine callbacks arrive through
/// `SyncEngineEventSink`; queries and decoding run off the main actor.
@MainActor
final class ICloudSharedZoneTransport: SyncTransport, SyncEngineEventSink {
    let name = "iCloud"
    let capabilities: SyncTransportCapabilities = [.deltaFetch, .assets, .persistence, .conflictDetection]
    /// Server throttle deadline. Only ever raised.
    private(set) var retryAfter: Date?

    nonisolated static let echoTTL: TimeInterval = 30
    nonisolated static let inboundChunkSize = 50
    /// Times one record may be handed to the engine within one send pass
    /// (first try plus conflict / recreate retries), so a record that keeps
    /// failing can't loop inside a pass.
    nonisolated static let maxAttemptsPerPass = 3

    // MARK: Dependencies

    struct Dependencies {
        var database: SyncCloudDatabase
        var makeEngine: SyncEngineFactory
        /// `Library/SenkoChat/cloud-sync-v2`; nil keeps nothing on disk.
        var stateDirectory: URL?
        var defaults: UserDefaults
        var markPushed: @Sendable ([String]) async -> Void
        var providerDatabaseReady: @MainActor () -> Bool
        var now: () -> Date
        /// Runs the poll at start and every 120 s. Tests drive it by hand.
        var runsPoll: Bool
        var cacheFlushDelay: TimeInterval

        static func live() -> Dependencies {
            let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
            return Dependencies(
                database: LiveSyncCloudDatabase(containerIdentifier: containerIdentifier),
                makeEngine: LiveSyncEngine.factory(containerIdentifier: containerIdentifier),
                stateDirectory: library.appendingPathComponent("SenkoChat/cloud-sync-v2", isDirectory: true),
                defaults: .standard,
                markPushed: { names in await ChatStore.shared.markRecordsPushed(names) },
                providerDatabaseReady: { ProviderConfigStore.shared.db != nil },
                now: Date.init,
                runsPoll: true,
                cacheFlushDelay: 2)
        }
    }

    private let deps: Dependencies
    let cache: SyncRecordCache

    // MARK: State

    private var started = false
    /// Bumped on every start and stop; engine events and in-flight calls of
    /// an older generation don't touch the current state.
    private var generation = 0
    private var engine: SyncEngineControlling?
    private var observer: (@MainActor @Sendable (SyncInboundBatch) -> Void)?

    /// Saves waiting for the engine to take them, in order.
    private var queuedSaves: [CKRecord] = []
    private var queuedDeletes: [CKRecord.ID] = []
    /// The portable record behind each queued or in-flight save.
    private var portables: [String: PortableRecord] = [:]
    private var passAttempts: [String: Int] = [:]
    /// Record names already recreated after `unknownItem` in this process.
    private var unknownItemRecreated: Set<String> = []
    /// Record names this device saved, for the 30 s own-echo filter.
    private var savedEcho: [String: Date] = [:]

    /// The caller's wait for one engine call. Resumed exactly once: by the
    /// engine call finishing, or by `end(_:)` when the call's generation
    /// stops, whichever comes first. The engine call itself keeps running;
    /// its late events are ignored by generation.
    ///
    /// Main-actor: `wait()` checks for a result and stores its continuation
    /// in one step that `end(_:)` can't interleave with. (Off the main actor,
    /// an `end` landing between the two left the caller waiting forever.)
    @MainActor
    private final class EngineWait {
        private var continuation: CheckedContinuation<Error?, Never>?
        private var result: Error??

        func wait() async -> Error? {
            if let result { return result }
            return await withCheckedContinuation { continuation = $0 }
        }

        func end(_ error: Error?) {
            guard result == nil else { return }
            result = .some(error)
            continuation?.resume(returning: error)
            continuation = nil
        }
    }

    @MainActor
    private final class SendContext {
        let generation: Int
        let wait = EngineWait()
        var outcomes: [SyncOutcome] = []
        var awaiting: Set<String> = []
        init(generation: Int) { self.generation = generation }
    }

    @MainActor
    private final class FetchContext {
        let generation: Int
        let wait = EngineWait()
        var records: [PortableRecord] = []
        var deletes: [SyncRecordID] = []
        init(generation: Int) { self.generation = generation }
    }

    /// Runs `operation` and waits for it or for `wait` to be ended early.
    private func run(_ operation: @escaping @MainActor () async throws -> Void, until wait: EngineWait) async -> Error? {
        Task { @MainActor in
            do {
                try await operation()
                wait.end(nil)
            } catch {
                wait.end(error)
            }
        }
        return await wait.wait()
    }

    private var activeSend: SendContext?
    private var activeFetch: FetchContext?

    private var pollStartedAt: Date?
    private var pollToken: UUID?
    private var consecutivePollFailures = 0
    private var pollTimer: DispatchSourceTimer?

    convenience init() {
        self.init(dependencies: .live())
    }

    init(dependencies: Dependencies) {
        deps = dependencies
        cache = SyncRecordCache(fileURL: dependencies.stateDirectory?.appendingPathComponent("etag-cache.plist"),
                                flushDelay: dependencies.cacheFlushDelay)
    }

    var isStarted: Bool { started }

    private var stateFileURL: URL? { deps.stateDirectory?.appendingPathComponent("state-v2.bin") }

    // MARK: - Lifecycle (§4.1)

    func observe(_ handler: @escaping @MainActor @Sendable (SyncInboundBatch) -> Void) {
        observer = handler
    }

    func start() async throws {
        guard !started else { return }
        started = true
        generation += 1
        let gen = generation
        cache.loadInBackground()

        let engine = deps.makeEngine(readStateFile(), self, gen)
        self.engine = engine
        engine.addPendingZoneSaves(Self.zoneNames)
        // The dirty ledger is the source of truth for what to send; pending
        // record changes left in the engine state by an earlier process have
        // no record behind them here.
        engine.removeAllPendingRecordChanges()

        let zoneErrors = await deps.database.saveZones(Self.zoneNames)
        for (zone, error) in zoneErrors.sorted(by: { $0.key < $1.key }) {
            transportLogger.warning("[iCloud] zone \(zone) create failed: \(error.localizedDescription)")
        }
        guard gen == generation else { return }
        do {
            try await engine.sendChanges()
        } catch {
            transportLogger.warning("[iCloud] initial send failed: \(Self.describe(error))")
        }
        guard gen == generation else { return }
        startPolling()
        transportLogger.info("[iCloud] transport started gen=\(gen)")
    }

    func stop() {
        guard started || engine != nil else { return }
        started = false
        generation += 1
        detachInFlightCalls()
        clearQueues()
        engine = nil
        pollTimer?.cancel()
        pollTimer = nil
        transportLogger.info("[iCloud] transport stopped")
    }

    /// Ends waiting send/fetch calls (they throw `notStarted`). Records an
    /// explicit fetch already received are handed to the observer first: the
    /// engine has advanced its token past them.
    private func detachInFlightCalls() {
        if let send = activeSend {
            activeSend = nil
            send.wait.end(SyncTransportError.notStarted)
        }
        if let fetch = activeFetch {
            activeFetch = nil
            deliver(fetch.records, fetch.deletes)
            fetch.wait.end(SyncTransportError.notStarted)
        }
    }

    private func clearQueues() {
        queuedSaves.removeAll()
        queuedDeletes.removeAll()
        portables.removeAll()
        passAttempts.removeAll()
    }

    private func readStateFile() -> Data? {
        guard let url = stateFileURL else { return nil }
        return try? Data(contentsOf: url)
    }

    private func writeStateFile(_ data: Data) {
        guard let url = stateFileURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            transportLogger.error("[iCloud] state write failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Send (§4.2)

    func send(_ batch: SyncOutboundBatch, trigger: SyncSendTrigger) async throws -> [SyncOutcome] {
        guard started, let engine else { throw SyncTransportError.notStarted }
        guard activeSend == nil else { throw SyncTransportError.sendInFlight }

        // Leftovers of an earlier failed send are rebuilt from the ledger.
        engine.removeAllPendingRecordChanges()
        clearQueues()

        let built = Self.buildOutbound(batch, cache: cache.records)
        guard !built.records.isEmpty || !built.deletes.isEmpty else { return [] }
        let context = SendContext(generation: generation)
        activeSend = context
        defer {
            if activeSend === context { activeSend = nil }
            cache.scheduleFlush()
        }
        queuedSaves = built.records
        queuedDeletes = built.deletes
        portables = built.portables
        context.awaiting = Set(built.saveIDs.map(\.recordName) + built.deletes.map(\.recordName))
        engine.addPendingDeletes(built.deletes)
        engine.addPendingSaves(built.saveIDs)
        transportLogger.info("[iCloud] send trigger=\(trigger.rawValue) saves=\(built.records.count) deletes=\(built.deletes.count)")

        // A restart (fullFetch) or stop ends this wait at once, so the core's
        // send flag clears even if the old engine's call is still running.
        if let error = await run({ try await engine.sendChanges() }, until: context.wait) {
            guard activeSend === context else { throw SyncTransportError.notStarted }
            handleSendError(error, context: context, engine: engine)
            if !context.outcomes.isEmpty { return context.outcomes }
            throw error
        }
        guard activeSend === context else { throw SyncTransportError.notStarted }
        return context.outcomes
    }

    private func handleSendError(_ error: Error, context: SendContext, engine: SyncEngineControlling) {
        transportLogger.error("[iCloud] send failed: \(Self.describe(error))")
        raiseThrottle(retryAfterSeconds: Self.retryAfterSeconds(of: error))
        guard let code = (error as? CKError)?.code, Self.dropsUnsentSavesOnEngineError(code) else { return }
        let unsent = queuedSaves.filter { context.awaiting.contains($0.recordID.recordName) }
        guard !unsent.isEmpty else { return }
        let names = Set(unsent.map(\.recordID.recordName))
        engine.removePendingSaves(unsent.map(\.recordID))
        queuedSaves.removeAll { names.contains($0.recordID.recordName) }
        for name in names { portables[name] = nil }
        transportLogger.info("[iCloud] dropped \(names.count) unsent saves after \(code.rawValue)")
    }

    // MARK: - Engine callbacks

    func engineNextBatch(generation gen: Int) -> SyncEngineBatch? {
        guard gen == generation else { return nil }
        func eligible(_ name: String) -> Bool { passAttempts[name, default: 0] < Self.maxAttemptsPerPass }
        let saves = queuedSaves.filter { eligible($0.recordID.recordName) }
        let deletes = queuedDeletes.filter { eligible($0.recordName) }
        guard !saves.isEmpty || !deletes.isEmpty else { return nil }
        let cut = Self.cutBatch(records: saves, deletes: deletes)
        let taken = Set(cut.records.map(\.recordID.recordName) + cut.deletes.map(\.recordName))
        queuedSaves.removeAll { taken.contains($0.recordID.recordName) }
        queuedDeletes.removeAll { taken.contains($0.recordName) }
        for name in taken { passAttempts[name, default: 0] += 1 }
        return SyncEngineBatch(saves: cut.records, deletes: cut.deletes)
    }

    func engineEvent(_ event: SyncEngineEvent, generation gen: Int) {
        let current = gen == generation
        switch event {
        case .stateUpdate(let data):
            if current { writeStateFile(data) }
        case .accountChange:
            // R9: only the record cache is cleared; ledger, anchors and
            // engine state stay.
            transportLogger.warning("[iCloud] account changed; record cache cleared")
            cache.removeAll()
        case .willSend:
            if current { passAttempts.removeAll() }
        case .zonesDeleted(let zones):
            transportLogger.warning("[iCloud] server deleted zones: \(zones.map(\.zoneName).joined(separator: ","))")
        case .fetched(let modified, let deleted):
            handleFetched(modified: modified, deleted: deleted, generation: gen)
        case let .sent(saved, failedSaves, deleted, failedDeletes):
            handleSent(saved: saved, failedSaves: failedSaves, deleted: deleted, failedDeletes: failedDeletes,
                       current: current)
        }
    }

    // MARK: - Outcomes (§4.7)

    private func record(_ outcome: SyncOutcome, name: String) {
        guard let context = activeSend, context.generation == generation else { return }
        context.outcomes.append(outcome)
        context.awaiting.remove(name)
    }

    private func handleSent(saved: [CKRecord], failedSaves: [(record: CKRecord, error: CKError)],
                            deleted: [CKRecord.ID], failedDeletes: [(id: CKRecord.ID, error: CKError)],
                            current: Bool) {
        let now = deps.now()
        var pushed: [String] = []
        for record in saved {
            let name = record.recordID.recordName
            cache.store(record)
            savedEcho[name] = now
            pushed.append(name)
            // A stopped or replaced engine's success must not touch the
            // current send's state (its portable drives conflict retries).
            guard current else { continue }
            unknownItemRecreated.remove(name)
            portables[name] = nil
            self.record(.success(Self.parseRecordName(name)), name: name)
        }
        if !pushed.isEmpty {
            let markPushed = deps.markPushed
            Task { await markPushed(pushed) }
            let defaults = deps.defaults
            defaults.set(defaults.integer(forKey: Self.pushedCumulativeKey).addingSaturating(pushed.count),
                         forKey: Self.pushedCumulativeKey)
        }
        for id in deleted {
            cache.remove(id)
            if current { record(.success(Self.parseRecordName(id.recordName)), name: id.recordName) }
        }
        // Failures of a stopped or replaced engine are rebuilt from the ledger.
        guard current else { return }
        for (failed, error) in failedSaves { handleFailedSave(failed, error: error) }
        for (id, error) in failedDeletes { handleFailedDelete(id, error: error) }
    }

    private func handleFailedSave(_ failed: CKRecord, error: CKError) {
        let name = failed.recordID.recordName
        let id = Self.parseRecordName(name)
        let server = error.serverRecord
        let decodedServer = server.flatMap { Self.decode($0) }
        let disposition = Self.failedSaveDisposition(code: error.code, serverRecordDecodes: decodedServer != nil,
                                                     unknownItemRecreateAlreadyAttempted: unknownItemRecreated.contains(name))
        switch disposition {
        case .conflictRetry:
            guard let server, let decodedServer else { return }
            cache.store(server)
            record(.conflict(id, serverRecord: decodedServer), name: name)
            requeue(Self.conflictRetryRecord(server: server, overlaying: failed, portable: portables[name]))
        case .transientRetry:
            let wait = Self.retryAfterSeconds(of: error)
            raiseThrottle(retryAfterSeconds: wait)
            record(.transientFailure(id, retryAfter: wait), name: name)
            if error.code == .zoneNotFound || error.code == .userDeletedZone {
                engine?.addPendingZoneSaves([failed.recordID.zoneID.zoneName])
            }
            // No second try inside this pass; the engine's next pass or the
            // core's next send retries it.
            passAttempts[name] = Self.maxAttemptsPerPass
            requeue(failed)
        case .recreateFresh:
            cache.remove(failed.recordID)
            unknownItemRecreated.insert(name)
            record(.transientFailure(id, retryAfter: nil), name: name)
            requeue(Self.freshRecreateRecord(from: failed))
        case .permanent:
            portables[name] = nil
            transportLogger.error("[iCloud] save failed permanently \(Self.escapeForLog(name)): \(error.code.rawValue) \(error.localizedDescription)")
            record(.permanentFailure(id, reason: error.localizedDescription), name: name)
        }
    }

    private func handleFailedDelete(_ recordID: CKRecord.ID, error: CKError) {
        let name = recordID.recordName
        let id = Self.parseRecordName(name)
        switch error.code {
        case .unknownItem, .zoneNotFound, .userDeletedZone:
            // Already gone on the server: the delete did what it should.
            cache.remove(recordID)
            record(.success(id), name: name)
        case let code where Self.isTransientCKErrorCode(code):
            let wait = Self.retryAfterSeconds(of: error)
            raiseThrottle(retryAfterSeconds: wait)
            record(.transientFailure(id, retryAfter: wait), name: name)
            passAttempts[name] = Self.maxAttemptsPerPass
            if !queuedDeletes.contains(recordID) { queuedDeletes.append(recordID) }
            engine?.addPendingDeletes([recordID])
        default:
            record(.permanentFailure(id, reason: error.localizedDescription), name: name)
        }
    }

    private func requeue(_ record: CKRecord) {
        let name = record.recordID.recordName
        queuedSaves.removeAll { $0.recordID.recordName == name }
        queuedSaves.append(record)
        engine?.addPendingSaves([record.recordID])
    }

    // MARK: - Inbound (§4.5)

    private func handleFetched(modified: [CKRecord], deleted: [CKRecord.ID], generation gen: Int) {
        let now = deps.now()
        savedEcho = savedEcho.filter { now.timeIntervalSince($0.value) < Self.echoTTL }
        var records: [PortableRecord] = []
        for record in modified {
            guard Self.zoneNames.contains(record.recordID.zoneID.zoneName) else { continue }
            if savedEcho[record.recordID.recordName] != nil { continue }
            cache.store(record)
            if let portable = Self.decode(record, now: now) { records.append(portable) }
        }
        var deletes: [SyncRecordID] = []
        for id in deleted {
            cache.remove(id)
            if let parsed = SyncRecordID(recordName: id.recordName) { deletes.append(parsed) }
        }
        if let fetch = activeFetch, fetch.generation == gen {
            fetch.records.append(contentsOf: records)
            fetch.deletes.append(contentsOf: deletes)
        } else {
            deliver(records, deletes)
        }
    }

    /// Hands records to the observer in chunks of 50, then one batch with
    /// every delete.
    private func deliver(_ records: [PortableRecord], _ deletes: [SyncRecordID]) {
        guard let observer else { return }
        var index = 0
        while index < records.count {
            let end = min(index + Self.inboundChunkSize, records.count)
            observer(SyncInboundBatch(records: Array(records[index..<end])))
            index = end
        }
        if !deletes.isEmpty { observer(SyncInboundBatch(deletes: deletes)) }
    }

    // MARK: - Explicit fetches (§4.8)

    func fetchChanges(trigger: SyncFetchTrigger) async throws -> SyncInboundBatch {
        guard started, let engine else { throw SyncTransportError.notStarted }
        guard activeFetch == nil else { throw SyncTransportError.fetchInFlight }
        let context = FetchContext(generation: generation)
        activeFetch = context
        defer {
            if activeFetch === context { activeFetch = nil }
            cache.scheduleFlush()
        }
        if let error = await run({ try await engine.fetchChanges() }, until: context.wait) {
            guard activeFetch === context || context.generation == generation else { throw SyncTransportError.notStarted }
            raiseThrottle(retryAfterSeconds: Self.retryAfterSeconds(of: error))
            if activeFetch === context {
                // The token may have moved past what arrived; don't lose it.
                activeFetch = nil
                deliver(context.records, context.deletes)
            }
            throw error
        }
        guard activeFetch === context else { throw SyncTransportError.notStarted }
        transportLogger.info("[iCloud] fetch trigger=\(trigger.rawValue) records=\(context.records.count) deletes=\(context.deletes.count)")
        return SyncInboundBatch(records: context.records, deletes: context.deletes)
    }

    func fullFetch(trigger: SyncFetchTrigger) async throws -> SyncInboundBatch {
        transportLogger.info("[iCloud] full fetch trigger=\(trigger.rawValue): resetting engine state")
        stop()
        if let url = stateFileURL { try? FileManager.default.removeItem(at: url) }
        try await start()
        return try await fetchChanges(trigger: trigger)
    }

    // MARK: - Force Pull (§4.9)

    func fetchSessionPortables(sessionId: String) async throws -> [PortableRecord] {
        var out: [PortableRecord] = []
        for request in Self.sessionPullRequests(sessionId: sessionId) {
            let fetched = try await Self.queryAndDecode(deps.database, request, followCursors: true)
            for (record, portable) in fetched {
                cache.store(record)
                if let portable { out.append(portable) }
            }
        }
        cache.scheduleFlush()
        return out
    }

    // MARK: - Recent-window poll (§4.6)

    private func startPolling() {
        guard deps.runsPoll else { return }
        Task { await runRecentPoll() }
        pollTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + Self.pollInterval, repeating: Self.pollInterval)
        timer.setEventHandler { [weak self] in
            Task { @MainActor in await self?.runRecentPoll() }
        }
        timer.resume()
        pollTimer = timer
    }

    func runRecentPoll() async {
        let now = deps.now()
        guard started else { return }
        if let since = pollStartedAt, now.timeIntervalSince(since) < Self.pollWatchdog { return }
        if let gate = retryAfter, gate > now { return }
        let gen = generation
        let token = UUID()
        pollStartedAt = now
        pollToken = token
        defer {
            if pollToken == token {
                pollStartedAt = nil
                pollToken = nil
            }
        }

        var collected: [PortableRecord] = []
        var counts: [String: Int] = [:]
        var failed: Set<String> = []
        for (type, sortKey) in Self.recentPollPlan {
            let cutoff = Self.recentPollCutoff(for: type, now: now, defaults: deps.defaults)
            guard let request = Self.recentPollRequest(type: type, sortKey: sortKey, cutoff: cutoff) else { continue }
            do {
                let fetched = try await Self.queryAndDecode(deps.database, request, followCursors: cutoff == .distantPast)
                guard gen == generation else { return }
                for (record, portable) in fetched {
                    cache.store(record)
                    if let portable { collected.append(portable) }
                }
                counts[type] = fetched.count
            } catch {
                guard gen == generation else { return }
                failed.insert(type)
                raiseThrottle(retryAfterSeconds: Self.retryAfterSeconds(of: error))
                transportLogger.warning("[iCloud] poll \(type) failed: \(Self.describe(error))")
            }
        }

        deps.defaults.set(now.timeIntervalSince1970, forKey: Self.recentFetchLastAtKey)
        Self.applyConfigAnchoring(fetchedByType: counts, failedTypes: failed,
                                  providerDBReady: deps.providerDatabaseReady(), defaults: deps.defaults)
        deliver(collected, [])

        var runFailed = !failed.isEmpty
        if let engine {
            do {
                try await engine.fetchChanges()
            } catch {
                runFailed = true
                raiseThrottle(retryAfterSeconds: Self.retryAfterSeconds(of: error))
                transportLogger.warning("[iCloud] poll token fetch failed: \(Self.describe(error))")
            }
        }
        guard gen == generation else { return }
        if runFailed {
            consecutivePollFailures += 1
            raiseThrottle(until: deps.now().addingTimeInterval(Self.fetchBackoff(consecutiveFailures: consecutivePollFailures)))
        } else {
            consecutivePollFailures = 0
        }
        cache.scheduleFlush()
    }

    // MARK: - Throttle and errors

    private func raiseThrottle(retryAfterSeconds seconds: TimeInterval?) {
        guard let seconds else { return }
        raiseThrottle(until: deps.now().addingTimeInterval(seconds))
    }

    private func raiseThrottle(until deadline: Date) {
        if let current = retryAfter, current >= deadline { return }
        retryAfter = deadline
    }

    /// The longest safe retry-after on the error or any of its per-item errors.
    nonisolated static func retryAfterSeconds(of error: Error) -> TimeInterval? {
        guard let ck = error as? CKError else { return nil }
        var values = [sanitizedRetryAfter(ck.retryAfterSeconds)]
        for item in (ck.partialErrorsByItemID ?? [:]).values {
            values.append(sanitizedRetryAfter((item as? CKError)?.retryAfterSeconds))
        }
        return values.compactMap { $0 }.max()
    }

    /// Error summary for logs: the code, and for a partial failure the item
    /// counts by code with up to five samples.
    nonisolated static func describe(_ error: Error) -> String {
        guard let ck = error as? CKError else { return error.localizedDescription }
        var text = "CKError \(ck.code.rawValue) \(ck.localizedDescription)"
        if let partial = ck.partialErrorsByItemID, !partial.isEmpty {
            var counts: [Int: Int] = [:]
            var samples: [String] = []
            for (key, item) in partial {
                let code = (item as? CKError)?.code.rawValue ?? -1
                counts[code, default: 0] += 1
                if samples.count < 5 {
                    let name = (key as? CKRecord.ID)?.recordName ?? String(describing: key)
                    samples.append("\(escapeForLog(name))=\(code)")
                }
            }
            let summary = counts.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: ",")
            text += " items[\(summary)] samples[\(samples.joined(separator: " "))]"
        }
        return text
    }
}
