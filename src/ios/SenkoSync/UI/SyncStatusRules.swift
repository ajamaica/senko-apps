import Foundation

// Pure rules behind the two iCloud sync screens (icloud-sync spec §10), kept
// apart from the views so tests can pin them.

// MARK: - File size cap

/// The session-file size choices. 256 KB is stored as 262,144 bytes, the
/// others as whole MiB.
enum SyncFileSizeChoice: Int, CaseIterable, Identifiable, Sendable {
    case kb256 = 262_144
    case mb1 = 1_048_576
    case mb4 = 4_194_304
    case mb16 = 16_777_216
    case mb64 = 67_108_864

    var id: Int { rawValue }
    var bytes: Int { rawValue }

    var label: String {
        ByteCountFormatter.string(fromByteCount: Int64(rawValue), countStyle: .memory)
    }

    /// The choice that shows a stored cap: under 1 MiB reads as 256 KB;
    /// otherwise the value is rounded to MiB and the largest choice not above
    /// it is used, so a value no choice matches still selects one.
    init(storedBytes: Int) {
        let mib = 1_048_576
        guard storedBytes >= mib else {
            self = .kb256
            return
        }
        // Compared in MiB as Double, so a huge stored value can't overflow.
        let mibs = (Double(storedBytes) / Double(mib)).rounded()
        self = Self.allCases.last { Double($0.bytes / mib) <= mibs } ?? .mb1
    }
}

// MARK: - Engine state

/// What the status row says about the engine, in precedence order.
enum SyncEngineStatus: Equatable, Sendable {
    case off
    /// The user paused uploads.
    case paused(until: Date)
    /// Waiting out the launch delay.
    case startingIn(Date)
    /// On, but the core has not started yet.
    case starting
    /// iCloud asked us to slow down.
    case throttled(until: Date)
    case running

    static func resolve(enabled: Bool, now: Date, pausedUntil: Date?, bootDelayUntil: Date?, isRunning: Bool,
                        throttledUntil: Date?) -> SyncEngineStatus {
        guard enabled else { return .off }
        if let pausedUntil, pausedUntil > now { return .paused(until: pausedUntil) }
        if let bootDelayUntil, bootDelayUntil > now { return .startingIn(bootDelayUntil) }
        if !isRunning { return .starting }
        if let throttledUntil, throttledUntil > now { return .throttled(until: throttledUntil) }
        return .running
    }

    var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }
}

// MARK: - Rates and estimates

enum SyncFormat {
    /// Records per second as shown: 0 below 0.05, one decimal below 10,
    /// whole numbers above.
    static func rate(_ perSecond: Double, locale: Locale = .current) -> String {
        guard perSecond.isFinite, perSecond >= 0.05 else { return 0.formatted(.number.locale(locale)) }
        if perSecond < 10 {
            return perSecond.formatted(.number.precision(.fractionLength(1)).rounded(rule: .toNearestOrAwayFromZero).locale(locale))
        }
        return Int(perSecond.rounded()).formatted(.number.locale(locale))
    }

    /// Whole hours a migration of `records` might take; at least one.
    static func migrationHours(records: Int) -> Int {
        max(1, records / 3000)
    }

    /// Percent of `done` over `total`, with `done` capped at `total`.
    static func percent(done: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        return Int(Double(min(max(done, 0), total)) / Double(total) * 100)
    }
}

/// Time left for the queued records at the recent rate.
enum SyncETA: Equatable, Sendable {
    case done
    /// Too slow to estimate.
    case unknown
    case underMinute
    case minutes(Int)
    case hours(Int)
    case days(Int)

    static func estimate(remaining: Int, ratePerSecond: Double) -> SyncETA {
        guard remaining > 0 else { return .done }
        guard ratePerSecond.isFinite, ratePerSecond >= 0.05 else { return .unknown }
        let seconds = Double(remaining) / ratePerSecond
        switch seconds {
        case ..<60: return .underMinute
        case ..<3600: return .minutes(Int((seconds / 60).rounded(.up)))
        case ..<86_400: return .hours(Int((seconds / 3600).rounded(.up)))
        default: return .days(Int(min((seconds / 86_400).rounded(.up), 999)))
        }
    }
}

// MARK: - Status sheet state

/// Everything the status sheet shows, gathered by one refresh.
struct SyncSheetState: Equatable {
    var enabled = false
    var engine: SyncEngineStatus = .off
    var transportNames: [String] = []
    var network: SyncCore.NetworkClass = .other
    var throttleLabel = ""
    var ratePerSecond: Double = 0
    var pendingNew = 0
    var pendingBacklog = 0
    var sentThisSession = 0
    var receivedThisSession = 0
    var lastSendAt: Date?
    var lastFetchAt: Date?
    var summary: MigrationProgressSummary?
    var migrationRequested = false
    var failure: String?
    var canceledByUser = false
    var canceledRemaining = 0
    var eligibleHistory = 0

    /// Everything a send can still pick up, user changes and backlog.
    var pendingTotal: Int { pendingNew + pendingBacklog }

    var showsHistoryOffer: Bool {
        enabled && summary == nil && !migrationRequested && failure == nil && !canceledByUser && eligibleHistory > 0
    }

    var showsRecovery: Bool {
        enabled && summary == nil && (failure != nil || canceledByUser)
    }

    var eta: SyncETA {
        guard let summary else { return .unknown }
        return .estimate(remaining: max(0, summary.pushTotal - summary.pushDone), ratePerSecond: ratePerSecond)
    }
}

// MARK: - Zone delete flow

/// Deleting a zone takes two confirmations. The system zone can't be deleted.
struct ZoneDeleteFlow: Equatable {
    enum Step: Equatable {
        case idle
        case firstConfirm(LegacyZoneTools.ZoneInfo)
        case finalConfirm(LegacyZoneTools.ZoneInfo)
    }

    /// How strongly the final step warns.
    enum Severity: Equatable {
        case standard
        /// This device's own v1 zone.
        case thisDevice
        /// A `senko-*` zone: every device stops syncing until it is re-uploaded.
        case activeSync
    }

    private(set) var step: Step = .idle

    var pendingZone: LegacyZoneTools.ZoneInfo? {
        switch step {
        case .idle: return nil
        case .firstConfirm(let zone), .finalConfirm(let zone): return zone
        }
    }

    static func canDelete(_ zone: LegacyZoneTools.ZoneInfo) -> Bool { zone.kind != .system }

    static func severity(of zone: LegacyZoneTools.ZoneInfo) -> Severity {
        if zone.kind == .v2 { return .activeSync }
        if zone.isOwn { return .thisDevice }
        return .standard
    }

    mutating func request(_ zone: LegacyZoneTools.ZoneInfo) {
        guard Self.canDelete(zone) else { return }
        step = .firstConfirm(zone)
    }

    mutating func confirmFirst() {
        guard case .firstConfirm(let zone) = step else { return }
        step = .finalConfirm(zone)
    }

    /// The zone to delete, only after both confirmations.
    mutating func confirmFinal() -> LegacyZoneTools.ZoneInfo? {
        guard case .finalConfirm(let zone) = step else { return nil }
        step = .idle
        return zone
    }

    mutating func cancel() {
        step = .idle
    }
}
