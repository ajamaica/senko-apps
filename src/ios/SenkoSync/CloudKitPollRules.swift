import CloudKit
import Foundation

extension ICloudSharedZoneTransport {
    nonisolated static let pollInterval: TimeInterval = 120

    nonisolated static let pollWatchdog: TimeInterval = 90

    nonisolated static let pollPageSize = 200

    nonisolated static let maxQueryPages = 500

    nonisolated static let recentFetchLastAtKey = "cloudSync.v2.recentFetchLastAt"

    nonisolated static let pushedCumulativeKey = "cloudSync.v2.pushedCumulative"

    nonisolated static let senkoZonesSeededKey = "cloudSync.v2.senkoZonesSeeded"

    nonisolated static func anchoredKey(_ type: String) -> String {
        return "cloudSync.v2.configAnchored." + type
    }

    nonisolated static func anchorPendingCountKey(_ type: String) -> String {
        return "cloudSync.v2.configAnchorPendingCount." + type
    }

    nonisolated static let recentPollPlan: [(String, String)] = [
        ("SessionV2", "createdAt"),
        ("MessageV2", "createdAt"),
        ("CompactMarkerV2", "createdAt"),
        ("SessionFileV2", "updatedAt"),
        ("FolderV2", "updatedAt"),
        ("SkillV2", "updatedAt"),
        ("ProviderConfigV2", "updatedAt"),
        ("ProviderInstanceV3", "updatedAt"),
        ("ProviderModelEntryV3", "updatedAt"),
        ("ProviderModelGroupV3", "updatedAt"),
        ("ProviderThinkingRuleV3", "updatedAt"),
        ("MCPServersV2", "updatedAt"),
        ("MCPServerItem", "updatedAt"),
        ("EnvVarItem", "updatedAt"),
        ("SoulV2", "updatedAt"),
        ("MemoryGlobalV2", "updatedAt"),
        ("MemoryDailyV2", "updatedAt"),
    ]

    nonisolated static let configTypes: [String] = [
        "ProviderInstanceV3",
        "ProviderModelEntryV3",
        "ProviderModelGroupV3",
        "ProviderThinkingRuleV3",
        "ProviderConfigV2",
        "MCPServersV2",
        "MCPServerItem",
        "EnvVarItem",
        "FolderV2",
    ]

    nonisolated static let providerAnchorTypes: [String] = [
        "ProviderInstanceV3",
        "ProviderModelEntryV3",
        "ProviderModelGroupV3",
        "ProviderConfigV2",
        "ProviderThinkingRuleV3",
    ]

    nonisolated static func recentPollCutoff(for type: String, now: Date, defaults: UserDefaults) -> Date {
        if configTypes.contains(type) {
            return defaults.bool(forKey: anchoredKey(type)) ? now.addingTimeInterval(-604_800) : .distantPast
        }
        let oldest = now.addingTimeInterval(-86_400)
        let previous = defaults.double(forKey: recentFetchLastAtKey)
        guard previous.isFinite, previous > 0 else { return oldest }
        let clamped = Date(timeIntervalSince1970: min(previous, now.timeIntervalSince1970))
        return max(oldest, clamped.addingTimeInterval(-300))
    }

    nonisolated static func applyConfigAnchoring(fetchedByType: [String: Int], failedTypes: Set<String>,
                                                 providerDBReady: Bool, defaults: UserDefaults) {
        for type in configTypes {
            if defaults.bool(forKey: anchoredKey(type)) || failedTypes.contains(type) { continue }
            if !providerDBReady && providerAnchorTypes.contains(type) { continue }
            let pendingKey = anchorPendingCountKey(type)
            let fetched = fetchedByType[type] ?? 0
            if let earlier = defaults.object(forKey: pendingKey) as? Int, earlier == fetched {
                defaults.set(true, forKey: anchoredKey(type))
                defaults.removeObject(forKey: pendingKey)
            } else {
                defaults.set(fetched, forKey: pendingKey)
            }
        }
    }

    nonisolated static func resetProviderConfigAnchors(defaults: UserDefaults = .standard) {
        for type in providerAnchorTypes {
            defaults.removeObject(forKey: anchoredKey(type))
            defaults.removeObject(forKey: anchorPendingCountKey(type))
        }
    }

    nonisolated static func fetchBackoff(consecutiveFailures: Int) -> TimeInterval {
        switch consecutiveFailures {
        case ...1: return 120
        case 2: return 300
        case 3: return 600
        case 4: return 1_200
        default: return 1_800
        }
    }

    nonisolated static func recentPollRequest(type: String, sortKey: String, cutoff: Date) -> SyncQueryRequest? {
        guard let zone = zoneName(forRecordType: type) else { return nil }
        return SyncQueryRequest(recordType: type, zoneName: zone,
            predicate: cutoff == .distantPast
                ? NSPredicate(value: true)
                : NSPredicate(format: "%K > %@", sortKey, cutoff as NSDate),
            sortKey: sortKey, limit: pollPageSize)
    }

    nonisolated static func sessionPullRequests(sessionId: String) -> [SyncQueryRequest] {
        let matchingSession = NSPredicate(format: "sessionId == %@", sessionId)
        return ["SessionV2", "MessageV2", "CompactMarkerV2"].map { type in
            SyncQueryRequest(recordType: type, zoneName: sharedZoneName,
                predicate: matchingSession, sortKey: nil, limit: CKQueryOperation.maximumResults)
        }
    }

    nonisolated static func queryAndDecode(_ database: SyncCloudDatabase, _ request: SyncQueryRequest,
                                           followCursors: Bool,
                                           maxPages: Int = maxQueryPages) async throws -> [(CKRecord, PortableRecord?)] {
        var collected: [(CKRecord, PortableRecord?)] = []
        var continuation: SyncQueryCursor?
        var fetchedPages = 0
        while true {
            let page = try await database.queryPage(request, cursor: continuation)
            fetchedPages += 1
            collected.append(contentsOf: page.records.map { ($0, decode($0)) })
            guard followCursors, let next = page.cursor else { return collected }
            guard fetchedPages < max(1, maxPages) else {
                throw SyncTransportError.queryIncomplete(recordType: request.recordType, pages: fetchedPages)
            }
            continuation = next
        }
    }

    static func seedSenkoZonesIfNeeded() async {
        _ = await seedSenkoZonesIfNeeded(defaults: .standard) {
            await ChatStore.shared.requeuePushedRecordsForUpload()
        }
    }

    @discardableResult
    static func seedSenkoZonesIfNeeded(defaults: UserDefaults, requeue: () async -> Int?) async -> Bool {
        guard !defaults.bool(forKey: senkoZonesSeededKey) else { return false }
        guard await requeue() != nil else { return false }
        defaults.set(true, forKey: senkoZonesSeededKey)
        return true
    }

}
