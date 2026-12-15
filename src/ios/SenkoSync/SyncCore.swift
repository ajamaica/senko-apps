import Foundation
import Network

private let coreLogger = AppLogger(category: "iCloud")

/// The dirty ledger as the core needs it. `ChatStore` conforms as is.
protocol SyncCoreStore: Actor {
    func loadDirtyRecords(v2Only: Bool) -> [ChatStore.DirtyRecord]
    func clearDirtyRecord(recordName: String)
    func countDirtyV2ByPriority() -> (newCount: Int, migrationCount: Int)
    func countDirtyRecords() -> (total: Int, byType: [String: Int])
    func markDirty(recordType: String, recordId: String, operation: String, priority: Int)
}

extension ChatStore: SyncCoreStore {}

/// The sync engine's core (icloud-sync spec §5): the outbound loop from the
/// dirty ledger to the transports, the inbound path into the hydrators, and
/// the pause, hold and throttle gates. Main-actor.
@MainActor
final class SyncCore: ObservableObject {
    static let shared = SyncCore()

    enum NetworkClass: String, Sendable { case wifi, cellular, other }

    nonisolated static let pausedUntilKey = "cloudSync.v2.pausedUntil"
    nonisolated static let echoTTL: TimeInterval = 30
    nonisolated static let defaultSendDelay: TimeInterval = 3
    nonisolated static let retryDelay: TimeInterval = 10
    nonisolated static let inboundChunkSize = 25
    nonisolated static let inboundChunkPause: TimeInterval = 0.05
    nonisolated static let applyChunkSize = 50
    nonisolated static let rateWindow: TimeInterval = 60

    // MARK: Dependencies

    struct Dependencies {
        var store: () -> any SyncCoreStore
        var hydrators: SyncCoreHydrators
        var registry: SyncableTypeRegistry
        var defaults: UserDefaults
        var now: () -> Date
        /// Moves tracked session-file changes into the ledger before a send.
        var drainFileChanges: () async -> Void
        /// Waits before a scheduled send. Tests replace it.
        var sleep: (TimeInterval) async throws -> Void
        var notificationCenter: NotificationCenter
        var monitorsNetwork: Bool
        /// Transport used for Force Pull when none is registered.
        var makeQueryTransport: @MainActor () -> ICloudSharedZoneTransport
        /// Registers record types and hydrators without starting sync, so
        /// Force Pull can decode and apply records while sync is off.
        var prepareForQueryOnly: @MainActor () async -> Void

        @MainActor static func live() -> Dependencies {
            Dependencies(
                store: { ChatStore.shared },
                hydrators: .shared,
                registry: .shared,
                defaults: .standard,
                now: Date.init,
                drainFileChanges: {
                    await SessionFileChangeTracker.shared.drainIntoLedger(senkoBaseURL: ChatStore.shared.senkoBaseURL,
                                                                          store: ChatStore.shared)
                },
                sleep: { seconds in try await Task.sleep(nanoseconds: SyncCore.nanoseconds(seconds)) },
                notificationCenter: .default,
                monitorsNetwork: true,
                makeQueryTransport: { ICloudSharedZoneTransport() },
                prepareForQueryOnly: {
                    SyncedTypesBootstrap.registerAll()
                    await ChatStoreSyncHydrators.registerAll()
                })
        }
    }

    private let deps: Dependencies

    // MARK: Observable state (§5.8)

    @Published private(set) var isRunning = false
    @Published var bootDelayUntil: Date?
    @Published private(set) var lastSendAt: Date?
    @Published private(set) var lastFetchAt: Date?
    @Published private(set) var totalSent = 0
    @Published private(set) var totalReceived = 0
    /// Set by the sync detail sheet while it is visible.
    @Published var userOnSyncSheet = false
    /// Set by the app shell on scene-phase changes.
    @Published var isAppInBackground = false
    @Published private(set) var networkClass: NetworkClass = .other
    /// Throttle gate: no send starts before it. In memory only.
    @Published private(set) var nextEarliestSendAt: Date?
    @Published private(set) var transports: [any SyncTransport] = []
    /// The post-stop hold (R8): a short send hold kept apart from the user's
    /// pause, in memory only.
    @Published private(set) var sendHoldUntil: Date?

    // MARK: Private state

    private var generation = 0
    /// The start in progress, if any. A later `start()` waits for it.
    private var startTask: Task<Void, Never>?
    /// Bumped by every `stop()`. A start request remembers it, so a stop
    /// that lands while the request waits cancels the request.
    private var stopCount = 0
    private var isSending = false
    private var scheduledSend: Task<Void, Never>?
    /// Delay of the send currently scheduled (nil when none). Tests read it.
    private(set) var scheduledSendDelay: TimeInterval?
    private var echo: [SyncRecordID: Date] = [:]
    private var sentLog: [(at: Date, count: Int)] = []
    private var loggedUnknownFieldSets: Set<String> = []
    private var inboundTail: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?

    convenience init() {
        self.init(dependencies: .live())
    }

    init(dependencies: Dependencies) {
        deps = dependencies
    }

    nonisolated static func nanoseconds(_ seconds: TimeInterval) -> UInt64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return UInt64(min(seconds, 86_400 * 7) * 1_000_000_000)
    }

    // MARK: - Transports

    /// Adds a transport; a second one with the same name is ignored.
    func register(_ transport: any SyncTransport) {
        guard !transports.contains(where: { $0.name == transport.name }) else { return }
        transports.append(transport)
    }

    // MARK: - Start / stop (§5.2)

    /// Idempotent. A call while an earlier start is still running waits for
    /// it and then starts again if that one ended without running (a stop
    /// came in between), so a disable/enable during a slow start still ends
    /// running.
    ///
    /// A request that is cancelled, or overtaken by a `stop()`, while it
    /// waits never starts the transports.
    func start() async {
        let stopsAtRequest = stopCount
        while let inFlight = startTask { await inFlight.value }
        guard !Task.isCancelled, stopCount == stopsAtRequest else {
            coreLogger.info("[SyncCore] start request dropped: stopped or cancelled while waiting")
            return
        }
        guard !isRunning else { return }
        let task = Task { @MainActor [weak self] in
            await self?.performStart()
            self?.startTask = nil
        }
        startTask = task
        await task.value
    }

    private func performStart() async {
        generation += 1
        let gen = generation
        for transport in transports {
            transport.observe { [weak self] batch in self?.enqueueInbound(batch) }
            do {
                try await transport.start()
            } catch {
                coreLogger.error("[SyncCore] transport \(transport.name) failed to start: \(error.localizedDescription)")
            }
            guard gen == generation else { return }
        }
        isRunning = true
        startNetworkMonitor()
        coreLogger.info("[SyncCore] started transports=\(transports.map(\.name))")
        scheduleSend(delay: 2)
    }

    func stop() {
        generation += 1
        stopCount += 1
        cancelScheduledSend()
        for transport in transports { transport.stop() }
        isRunning = false
        pathMonitor?.cancel()
        pathMonitor = nil
        coreLogger.info("[SyncCore] stopped")
    }

    private func startNetworkMonitor() {
        guard deps.monitorsNetwork, pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let cls: NetworkClass = path.usesInterfaceType(.cellular) ? .cellular : .wifi
            Task { @MainActor in self?.networkClass = cls }
        }
        monitor.start(queue: DispatchQueue(label: "com.usesenko.sync.path", qos: .utility))
        pathMonitor = monitor
    }

    // MARK: - Pause, hold, throttle (§5.6)

    /// The user's pause deadline. A past value reads as not paused.
    var pausedUntil: Date? {
        let raw = deps.defaults.double(forKey: Self.pausedUntilKey)
        guard raw.isFinite, raw > 0 else { return nil }
        let date = Date(timeIntervalSince1970: raw)
        return date > deps.now() ? date : nil
    }

    /// Pauses sends (not inbound) for `duration`. Persisted.
    func pause(for duration: TimeInterval) {
        guard duration.isFinite, duration > 0 else { return }
        deps.defaults.set(deps.now().addingTimeInterval(duration).timeIntervalSince1970, forKey: Self.pausedUntilKey)
        objectWillChange.send()
    }

    /// Ends the user's pause and sends in a second.
    func resume() {
        deps.defaults.removeObject(forKey: Self.pausedUntilKey)
        objectWillChange.send()
        scheduleSend(delay: 1)
    }

    /// The post-stop hold after an agent turn (R8). It holds sends like a
    /// pause, but never overwrites or clears the user's pause.
    func holdSends(for duration: TimeInterval) {
        guard duration.isFinite, duration > 0 else { return }
        sendHoldUntil = deps.now().addingTimeInterval(duration)
    }

    /// Ends the post-stop hold and sends in a second. The user's pause, if
    /// any, still applies.
    func releaseSendHold() {
        guard sendHoldUntil != nil else { return }
        sendHoldUntil = nil
        scheduleSend(delay: 1)
    }

    /// The later of the user's pause and the post-stop hold, if in the future.
    private var sendsHeldUntil: Date? {
        let now = deps.now()
        let hold = sendHoldUntil.flatMap { $0 > now ? $0 : nil }
        switch (pausedUntil, hold) {
        case let (p?, h?): return max(p, h)
        case let (p?, nil): return p
        case let (nil, h?): return h
        default: return nil
        }
    }

    private func raiseGate(_ date: Date?) {
        guard let date else { return }
        if let gate = nextEarliestSendAt, gate >= date { return }
        nextEarliestSendAt = date
    }

    /// Base 5 s × 4 in the background, × 1 while the sync sheet is open,
    /// else × 3; doubled on cellular.
    var currentSendDelay: TimeInterval {
        let factor: Double = isAppInBackground ? 4 : (userOnSyncSheet ? 1 : 3)
        return 5 * factor * (networkClass == .cellular ? 2 : 1)
    }

    var throttleLabel: String {
        let base = isAppInBackground ? "1/4× (bg)" : (userOnSyncSheet ? "1×" : "1/3×")
        return networkClass == .cellular ? base + " · cellular ½" : base
    }

    /// Records sent in the last 60 s, per second.
    var recentRatePerSecond: Double {
        let cutoff = deps.now().addingTimeInterval(-Self.rateWindow)
        return Double(sentLog.filter { $0.at >= cutoff }.reduce(0) { $0 + $1.count }) / Self.rateWindow
    }

    // MARK: - Outbound (§5.3)

    /// Sends after `delay`, replacing any send already scheduled.
    func scheduleSend(delay: TimeInterval = SyncCore.defaultSendDelay) {
        cancelScheduledSend()
        let wait = delay.isFinite ? max(0, delay) : Self.defaultSendDelay
        scheduledSendDelay = wait
        let sleep = deps.sleep
        scheduledSend = Task { [weak self] in
            do { try await sleep(wait) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.scheduledSend = nil
            self.scheduledSendDelay = nil
            await self.sendNow(trigger: .scheduledDebounce)
        }
    }

    private func cancelScheduledSend() {
        scheduledSend?.cancel()
        scheduledSend = nil
        scheduledSendDelay = nil
    }

    func sendNow(trigger: SyncSendTrigger) async {
        guard isRunning, !transports.isEmpty else {
            coreLogger.debug("[SyncCore] send skipped (\(trigger.rawValue)): not running")
            return
        }
        let now = deps.now()
        if let held = sendsHeldUntil {
            scheduleSend(delay: max(held.timeIntervalSince(now) + 1, 60))
            return
        }
        if let gate = nextEarliestSendAt, gate > now {
            scheduleSend(delay: gate.timeIntervalSince(now) + 0.5)
            return
        }
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }
        let gen = generation
        let store = deps.store()

        await deps.drainFileChanges()
        let rows = await store.loadDirtyRecords(v2Only: true)
        guard gen == generation, !rows.isEmpty else { return }

        var batch = SyncOutboundBatch()
        for row in rows {
            guard deps.registry.isRegistered(row.recordType) else { continue }
            // A row queued before its category was switched off stays queued
            // (it sends again if the switch comes back on) but doesn't go out.
            guard UploadPolicy.allowsRecordType(row.recordType) else { continue }
            if row.operation == "delete" {
                batch.deletes.append(SyncRecordID(type: row.recordType, id: row.recordId))
            } else if let record = await deps.hydrators.buildPortable(recordType: row.recordType, id: row.recordId) {
                batch.records.append(record)
            } else if deps.hydrators.hasBuilder(recordType: row.recordType) {
                // The local record is gone: nothing to upload.
                await store.clearDirtyRecord(recordName: SyncRecordID(type: row.recordType, id: row.recordId).recordName)
            }
        }
        guard gen == generation, !batch.isEmpty else { return }

        let stampedAt = deps.now()
        for id in batch.records.map(\.id) + batch.deletes { echo[id] = stampedAt }
        coreLogger.info("[SyncCore] send \(trigger.rawValue) records=\(batch.records.count) deletes=\(batch.deletes.count)")

        var retryNeeded = false
        for transport in transports {
            do {
                let outcomes = try await transport.send(batch, trigger: trigger)
                if await apply(outcomes, store: store) { retryNeeded = true }
            } catch {
                retryNeeded = true
                coreLogger.warning("[SyncCore] \(transport.name) send failed: \(error.localizedDescription)")
                if let seconds = ICloudSharedZoneTransport.retryAfterSeconds(of: error) {
                    raiseGate(deps.now().addingTimeInterval(seconds))
                }
            }
            raiseGate(transport.retryAfter)
        }
        guard gen == generation, isRunning else { return }

        let after = deps.now()
        if retryNeeded {
            if let gate = nextEarliestSendAt, gate > after {
                scheduleSend(delay: max(gate.timeIntervalSince(after) + 0.5, Self.retryDelay))
            } else {
                scheduleSend(delay: Self.retryDelay)
            }
        } else {
            let left = await store.countDirtyV2ByPriority()
            if left.newCount + left.migrationCount > 0, gen == generation, isRunning {
                scheduleSend(delay: currentSendDelay)
            }
        }
    }

    /// Applies send outcomes (§5.3.1). Returns whether a retry is needed.
    private func apply(_ outcomes: [SyncOutcome], store: any SyncCoreStore) async -> Bool {
        var retry = false
        var sent = 0
        var sawSuccessOrConflict = false
        for outcome in outcomes {
            switch outcome {
            case .success(let id):
                echo[id] = deps.now()
                await store.clearDirtyRecord(recordName: id.recordName)
                sent += 1
                sawSuccessOrConflict = true
            case .conflict(_, let serverRecord):
                sawSuccessOrConflict = true
                retry = true
                await applyInOrder(SyncInboundBatch(records: [serverRecord]), mode: .conflictEcho)
            case .transientFailure(_, let wait):
                retry = true
                if let wait = ICloudSharedZoneTransport.sanitizedRetryAfter(wait) {
                    raiseGate(deps.now().addingTimeInterval(wait))
                }
            case .permanentFailure(let id, let reason):
                coreLogger.error("[SyncCore] dropping \(id.recordName): \(reason)")
                await store.clearDirtyRecord(recordName: id.recordName)
            }
        }
        if sawSuccessOrConflict { lastSendAt = deps.now() }
        if sent > 0 {
            totalSent += sent
            let now = deps.now()
            sentLog.append((now, sent))
            sentLog.removeAll { now.timeIntervalSince($0.at) > Self.rateWindow }
        }
        return retry
    }

    // MARK: - Inbound (§5.5)

    enum InboundMode {
        /// A transport delivered it: counted, own echoes skipped.
        case received
        /// The server copy of a send conflict: not counted, not echo-filtered.
        case conflictEcho
        /// Force Pull replay: counted, not echo-filtered (the local copy was
        /// just cleared, so a recent own send must still be applied).
        case replay
    }

    /// Queues an inbound batch behind the ones before it, so batches are
    /// applied one at a time and in arrival order.
    func enqueueInbound(_ batch: SyncInboundBatch, mode: InboundMode = .received) {
        let previous = inboundTail
        inboundTail = Task { [weak self] in
            await previous?.value
            await self?.processInbound(batch, mode: mode)
        }
    }

    /// Queues `batch` and waits until it (and everything before it) is applied.
    func applyInOrder(_ batch: SyncInboundBatch, mode: InboundMode = .received) async {
        enqueueInbound(batch, mode: mode)
        await inboundTail?.value
    }

    /// Waits until every queued inbound batch is applied.
    func waitForInbound() async {
        while let tail = inboundTail {
            await tail.value
            if inboundTail == tail { inboundTail = nil }
        }
    }

    /// Applies one batch. Callers go through `enqueueInbound` /
    /// `applyInOrder` so batches never interleave at the chunk pauses.
    func processInbound(_ batch: SyncInboundBatch, mode: InboundMode = .received) async {
        guard !batch.isEmpty else { return }
        let now = deps.now()
        if mode != .conflictEcho {
            lastFetchAt = now
            totalReceived += batch.records.count + batch.deletes.count
        }
        echo = echo.filter { now.timeIntervalSince($0.value) < Self.echoTTL }

        var applied = false
        var index = 0
        while index < batch.records.count {
            if index > 0 { try? await deps.sleep(Self.inboundChunkPause) }
            let end = min(index + Self.inboundChunkSize, batch.records.count)
            for record in batch.records[index..<end] {
                guard let metadata = deps.registry.metadata(for: record.id.type) else { continue }
                if let minimum = record.minimumCompatibleVersion, minimum > metadata.version {
                    coreLogger.warning("[SyncCore] \(record.id.recordName) needs schema \(minimum); blocked")
                    continue
                }
                if mode == .received, let stamped = echo[record.id], now.timeIntervalSince(stamped) < Self.echoTTL {
                    continue
                }
                logUnknownFields(record)
                await deps.hydrators.mergeRemote(record)
                applied = true
            }
            index = end
        }
        for id in batch.deletes {
            guard deps.registry.isRegistered(id.type) else { continue }
            await deps.hydrators.applyRemoteDeletion(id)
            applied = true
        }
        if applied { deps.notificationCenter.post(name: .cloudSyncDidFetchChanges, object: nil) }
    }

    private func logUnknownFields(_ record: PortableRecord) {
        guard !record.unknownFields.isEmpty else { return }
        let key = record.id.type + "|" + record.unknownFields.keys.sorted().joined(separator: ",")
        guard loggedUnknownFieldSets.insert(key).inserted else { return }
        coreLogger.info("[SyncCore] \(record.id.type) carries unknown fields: \(record.unknownFields.keys.sorted())")
    }

    // MARK: - Fetch entry points (§5.7)

    func fetchNow(trigger: SyncFetchTrigger) async {
        guard isRunning else { return }
        for transport in transports where transport.capabilities.contains(.deltaFetch) {
            do {
                let batch = try await transport.fetchChanges(trigger: trigger)
                await applyInOrder(batch)
            } catch {
                coreLogger.warning("[SyncCore] \(transport.name) fetch failed: \(error.localizedDescription)")
            }
        }
    }

    /// Re-downloads everything through each transport. Never deletes local
    /// records on the basis of what came back.
    func fullFetchAndReconcile(trigger: SyncFetchTrigger) async {
        guard isRunning else { return }
        for transport in transports {
            do {
                let batch = try await transport.fullFetch(trigger: trigger)
                await applyInOrder(batch)
            } catch {
                coreLogger.warning("[SyncCore] \(transport.name) full fetch failed: \(error.localizedDescription)")
            }
        }
    }

    /// Force Pull: one session's records from iCloud, not applied.
    func fetchSessionPortables(sessionId: String) async -> ([PortableRecord], Error?) {
        let transport: ICloudSharedZoneTransport
        if let registered = transports.compactMap({ $0 as? ICloudSharedZoneTransport }).first {
            transport = registered
        } else {
            // Sync is off: register the types (decode drops unregistered
            // ones) and the mergers (applyPortables needs them) first.
            await deps.prepareForQueryOnly()
            transport = deps.makeQueryTransport()
        }
        do {
            return (try await transport.fetchSessionPortables(sessionId: sessionId), nil)
        } catch {
            return ([], error)
        }
    }

    /// Pushes records through the inbound path in chunks of 50.
    func applyPortables(_ records: [PortableRecord], transportName: String) async {
        coreLogger.info("[SyncCore] applying \(records.count) records from \(transportName)")
        var index = 0
        while index < records.count {
            let end = min(index + Self.applyChunkSize, records.count)
            await applyInOrder(SyncInboundBatch(records: Array(records[index..<end])), mode: .replay)
            index = end
        }
    }

    func dirtySummary() async -> (total: Int, byType: [String: Int]) {
        await deps.store().countDirtyRecords()
    }
}
