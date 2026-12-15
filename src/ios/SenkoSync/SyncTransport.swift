import Foundation

// The contract between the sync core and a transport (icloud-sync spec §4.0).
// iCloud (`ICloudSharedZoneTransport`) is the only transport.

/// Why the core asked for a send. Logged by the transport.
enum SyncSendTrigger: String, Sendable {
    case scheduledDebounce, manual, migration, retry, foregroundTimer
}

/// Why the core asked for a fetch. Logged by the transport.
enum SyncFetchTrigger: String, Sendable {
    case startup, foregroundTimer, manual, retry, migration
}

/// What a transport can do. The raw value is reported by the debug RPC.
struct SyncTransportCapabilities: OptionSet, Sendable {
    let rawValue: Int

    init(rawValue: Int) { self.rawValue = rawValue }

    /// Incremental fetches driven by a change token.
    static let deltaFetch = SyncTransportCapabilities(rawValue: 1 << 0)
    /// Inbound changes are pushed to the device. iCloud does not do this.
    static let pushObserve = SyncTransportCapabilities(rawValue: 1 << 1)
    /// Records may carry file assets.
    static let assets = SyncTransportCapabilities(rawValue: 1 << 2)
    /// The transport persists its own sync state across launches.
    static let persistence = SyncTransportCapabilities(rawValue: 1 << 3)
    /// The server detects conflicting writes and returns its copy.
    static let conflictDetection = SyncTransportCapabilities(rawValue: 1 << 4)
}

enum SyncTransportError: Error, LocalizedError, Equatable {
    /// The transport is not started (or was stopped or restarted while the
    /// call waited).
    case notStarted
    /// A send is already awaiting completion; the caller retries later.
    case sendInFlight
    /// An explicit fetch is already running.
    case fetchInFlight
    /// A query hit its page limit with pages still left.
    case queryIncomplete(recordType: String, pages: Int)

    var errorDescription: String? {
        switch self {
        case .notStarted: return "sync transport not started"
        case .sendInFlight: return "send in flight"
        case .fetchInFlight: return "fetch in flight"
        case .queryIncomplete(let type, let pages): return "\(type) query still had pages left after \(pages) pages"
        }
    }
}

/// A sync transport. All state is main-actor.
@MainActor
protocol SyncTransport: AnyObject {
    var name: String { get }
    var capabilities: SyncTransportCapabilities { get }
    /// The server's throttle deadline: no send should start before it.
    var retryAfter: Date? { get }

    /// Sets the callback that receives inbound batches. The core hooks it up
    /// before `start()`.
    func observe(_ handler: @escaping @MainActor @Sendable (SyncInboundBatch) -> Void)
    /// Idempotent.
    func start() async throws
    func stop()
    /// Sends records and deletes; returns one or more outcomes per record.
    func send(_ batch: SyncOutboundBatch, trigger: SyncSendTrigger) async throws -> [SyncOutcome]
    /// Incremental fetch: everything that arrived during one fetch.
    func fetchChanges(trigger: SyncFetchTrigger) async throws -> SyncInboundBatch
    /// Forgets the sync state and fetches everything again.
    func fullFetch(trigger: SyncFetchTrigger) async throws -> SyncInboundBatch
    /// A send that only deletes.
    func delete(_ ids: [SyncRecordID], trigger: SyncSendTrigger) async throws -> [SyncOutcome]
}

extension SyncTransport {
    func delete(_ ids: [SyncRecordID], trigger: SyncSendTrigger) async throws -> [SyncOutcome] {
        try await send(SyncOutboundBatch(records: [], deletes: ids), trigger: trigger)
    }
}
