import Foundation
import Combine

enum SessionBadgeState: String, Codable {
    case paused, iCloudSyncing, unread
}

@MainActor
final class SessionBadgeStore: ObservableObject {
    enum StampSource: String { case push, redetect, reconcile, repair, debugInject }

    static let shared = SessionBadgeStore()
    @Published private(set) var badgeStates = [String: [SessionBadgeState]]()
    private(set) var badgeTimestamps = [String: [SessionBadgeState: Date]]()

    private let stateKey = "sessionBadgeStates.v1"
    private let timestampKey = "sessionBadgeTimestamps.v1"
    private let log = AppLogger(category: "SessionBadgeStore")

    private init() {
        guard let data = UserDefaults.standard.data(forKey: stateKey),
              let saved = try? JSONDecoder().decode([String: [String]].self, from: data) else { return }
        for (id, rawStates) in saved {
            let queue = rawStates.compactMap(SessionBadgeState.init(rawValue:))
            if !queue.isEmpty { badgeStates[id] = queue }
        }
        if let data = UserDefaults.standard.data(forKey: timestampKey),
           let saved = try? JSONDecoder().decode([String: [String: Double]].self, from: data) {
            for (id, rawStamps) in saved {
                var known = [SessionBadgeState: Date]()
                for (raw, seconds) in rawStamps {
                    if let state = SessionBadgeState(rawValue: raw) {
                        known[state] = Date(timeIntervalSince1970: seconds)
                    }
                }
                if !known.isEmpty { badgeTimestamps[id] = known }
            }
        }
    }

    func topCornerBadge(for sessionId: String) -> SessionBadgeState? {
        badgeStates[sessionId]?.first { $0 != .unread }
    }

    func freshCornerBadgeSessionIds(within window: TimeInterval) -> Set<String> {
        let now = Date()
        return Set(badgeStates.compactMap { id, states in
            let fresh = states.contains { state in
                guard state != .unread, let entered = badgeTimestamps[id]?[state] else { return false }
                return !(now.timeIntervalSince(entered) > window)
            }
            return fresh ? id : nil
        })
    }

    func pushFront(_ state: SessionBadgeState, for sessionId: String,
                   restamp: Bool = true, source: StampSource = .push) {
        var queue = badgeStates[sessionId] ?? []
        queue.removeAll { $0 == state }
        queue.insert(state, at: 0)
        badgeStates[sessionId] = queue
        if restamp || badgeTimestamps[sessionId]?[state] == nil {
            let previous = badgeTimestamps[sessionId]?[state]?.timeIntervalSince1970
            let entered = Date()
            badgeTimestamps[sessionId, default: [:]][state] = entered
            log.info("[BadgeStamp] session=\(sessionId) state=\(state.rawValue) source=\(source.rawValue) enteredAt=\(entered.timeIntervalSince1970) previousAt=\(previous.map(String.init(describing:)) ?? "none") restamp=\(restamp)")
        }
        persist()
    }

    func remove(_ state: SessionBadgeState, for sessionId: String) {
        guard var queue = badgeStates[sessionId], queue.contains(state) else { return }
        queue.removeAll { $0 == state }
        if queue.isEmpty {
            badgeStates.removeValue(forKey: sessionId)
        } else {
            badgeStates[sessionId] = queue
        }
        badgeTimestamps[sessionId]?.removeValue(forKey: state)
        if badgeTimestamps[sessionId]?.isEmpty == true { badgeTimestamps.removeValue(forKey: sessionId) }
        persist()
    }

    func clearAll(for sessionId: String) {
        guard badgeStates.removeValue(forKey: sessionId) != nil else { return }
        badgeTimestamps.removeValue(forKey: sessionId)
        persist()
    }

    func reconcileInterruptedSessions(_ interrupted: Set<String>, entryDates: [String: Date] = [:],
                                      trigger: String = "unspecified") {
        var inserted = 0, removed = 0, tailStamps = 0, fallbackStamps = 0
        for id in interrupted where !(badgeStates[id]?.contains(.paused) ?? false) {
            badgeStates[id, default: []].insert(.paused, at: 0)
            if badgeTimestamps[id]?[.paused] == nil {
                badgeTimestamps[id, default: [:]][.paused] = entryDates[id] ?? Date()
                if entryDates[id] != nil { tailStamps += 1 } else { fallbackStamps += 1 }
            }
            inserted += 1
        }
        for id in Array(badgeStates.keys) where !interrupted.contains(id) {
            guard var queue = badgeStates[id], queue.contains(.paused) else { continue }
            queue.removeAll { $0 == .paused }
            if queue.isEmpty { badgeStates.removeValue(forKey: id) }
            else { badgeStates[id] = queue }
            badgeTimestamps[id]?.removeValue(forKey: .paused)
            removed += 1
        }
        if inserted + removed > 0 { persist() }
        log.info("[BadgeReconcile] trigger=\(trigger) interrupted=\(interrupted.count) added=\(inserted) removed=\(removed) tailStamps=\(tailStamps) fallbackStamps=\(fallbackStamps)")
    }

    func repairPollutedPausedStamps(entryDates: [String: Date]) {
        var repaired = 0
        for (id, tail) in entryDates {
            guard let entered = badgeTimestamps[id]?[.paused], entered.timeIntervalSince(tail) > 300 else { continue }
            badgeTimestamps[id]?[.paused] = tail
            log.info("[BadgeStamp] session=\(id) state=paused source=repair enteredAt=\(tail.timeIntervalSince1970) previousAt=\(entered.timeIntervalSince1970)")
            repaired += 1
        }
        if repaired > 0 { persist() }
        log.info("[BadgeRepair] checked=\(entryDates.count) repaired=\(repaired)")
    }

    #if DEBUG
    func debugSetBadge(_ state: SessionBadgeState, for sessionId: String, enteredAt: Date) {
        pushFront(state, for: sessionId, source: .debugInject)
        badgeTimestamps[sessionId, default: [:]][state] = enteredAt
        persist()
    }
    #endif

    private func persist() {
        var queues = [String: [String]]()
        for (id, queue) in badgeStates {
            let stored = queue.filter { $0 != .unread }.map(\.rawValue)
            if !stored.isEmpty { queues[id] = stored }
        }
        var timestamps = [String: [String: Double]]()
        for (id, stamps) in badgeTimestamps {
            var stored = [String: Double]()
            for (state, date) in stamps where state != .unread { stored[state.rawValue] = date.timeIntervalSince1970 }
            if !stored.isEmpty { timestamps[id] = stored }
        }
        if let data = try? JSONEncoder().encode(queues) { UserDefaults.standard.set(data, forKey: stateKey) }
        if let data = try? JSONEncoder().encode(timestamps) { UserDefaults.standard.set(data, forKey: timestampKey) }
    }
}
