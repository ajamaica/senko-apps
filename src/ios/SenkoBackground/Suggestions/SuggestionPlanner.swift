import Foundation

enum SuggestionKind: String, Codable, CaseIterable {
    case tomorrowBrief = "tomorrow-brief"
    case makeRoutine = "make-routine"
    case pickUp = "pick-up"
    case tryThis = "try-this"
}

struct PlannedSuggestion: Codable, Equatable {
    var kind: SuggestionKind
    var fireAt: Date
    var taskId: String?
    var sessionId: String?
    var sessionTitle: String?
    var eventCount: Int?
    var usualHour: Int?
    var usualMinute: Int?
}

struct SuggestionInputs {
    var now: Date
    var calendar: Calendar
    var enabled: Set<SuggestionKind>
    /// Start-of-day to number of events that day; nil means no calendar access.
    var eventCounts: [Date: Int]?
    var taskUses: [String: [Date]]
    var routineCandidates: Set<String>
    var lastChat: LastChat?
    var lastUse: Date
    var tryThisCandidates: [String]

    struct LastChat {
        var id: String
        var title: String
        var lastMessageAt: Date
        var endedOpen: Bool
    }
}

struct SuggestionHistory: Codable, Equatable {
    struct Delivery: Codable, Equatable {
        var kind: SuggestionKind
        var fireAt: Date
        var key: String?
        var tapped = false
        var settled = false
    }

    var deliveries: [Delivery] = []
    var misses: [String: Int] = [:]
    var pausedUntil: [String: Date] = [:]

    /// Fire times are compared in whole seconds: a `Date` that went through `timeIntervalSince1970`
    /// (notification userInfo, request ids) can differ from the stored one below a second.
    static func wholeSeconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.down))
    }

    /// What a delivery remembers about its target: the task for routines and try-this, the chat for pick-up.
    static func key(kind: SuggestionKind, taskId: String?, sessionId: String?) -> String? {
        switch kind {
        case .makeRoutine, .tryThis: return taskId
        case .pickUp: return sessionId
        case .tomorrowBrief: return nil
        }
    }

    /// Whether a delivery of `kind` at `fireAt` (whole seconds) is recorded.
    func contains(kind: SuggestionKind, fireAt: Date) -> Bool {
        deliveries.contains { $0.kind == kind && Self.wholeSeconds($0.fireAt) == Self.wholeSeconds(fireAt) }
    }

    /// Marks the delivery of `kind` at `fireAt` as tapped, adding it when the scheduler has not recorded it yet.
    mutating func markTapped(kind: SuggestionKind, fireAt: Date, key: String?) {
        if let index = deliveries.firstIndex(where: {
            $0.kind == kind && Self.wholeSeconds($0.fireAt) == Self.wholeSeconds(fireAt)
        }) {
            deliveries[index].tapped = true
        } else {
            deliveries.append(.init(kind: kind, fireAt: fireAt, key: key, tapped: true))
        }
    }
}

enum SuggestionPlanner {
    static let horizonDays = 14
    private static let windowStart = 9 * 60
    private static let windowEnd = 21 * 60

    /// Marks past deliveries as hits or misses and pauses a kind after two misses in a row.
    static func settle(_ history: SuggestionHistory, now: Date) -> SuggestionHistory {
        var result = history
        let order = result.deliveries.indices
            .filter { !result.deliveries[$0].settled && result.deliveries[$0].fireAt < now }
            .sorted { result.deliveries[$0].fireAt < result.deliveries[$1].fireAt }
        for index in order {
            let delivery = result.deliveries[index]
            let raw = delivery.kind.rawValue
            let hit = delivery.tapped || now.timeIntervalSince(delivery.fireAt) <= 24 * 3600
            if hit {
                result.misses[raw] = 0
            } else {
                let count = (result.misses[raw] ?? 0) + 1
                if count >= 2 {
                    result.pausedUntil[raw] = now.addingTimeInterval(30 * 86_400)
                    result.misses[raw] = 0
                } else {
                    result.misses[raw] = count
                }
            }
            result.deliveries[index].settled = true
        }
        return result
    }

    private struct Candidate {
        var suggestion: PlannedSuggestion
        /// Latest fire time a displaced suggestion may move to; nil means it is dropped instead.
        var movableUntil: Date?
    }

    static func plan(_ inputs: SuggestionInputs, history: SuggestionHistory) -> [PlannedSuggestion] {
        let cal = inputs.calendar
        let now = inputs.now
        let today = cal.startOfDay(for: now)
        let horizonEnd = cal.date(byAdding: .day, value: horizonDays, to: today)!

        func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: today)! }
        func dayIndex(_ date: Date) -> Int {
            cal.dateComponents([.day], from: today, to: cal.startOfDay(for: date)).day ?? 0
        }
        func minutes(_ date: Date) -> Int {
            let c = cal.dateComponents([.hour, .minute], from: date)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        func time(onDayOffset offset: Int, minutes: Int) -> Date {
            cal.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day(offset))!
        }
        func allowed(_ kind: SuggestionKind, at fireAt: Date) -> Bool {
            guard inputs.enabled.contains(kind) else { return false }
            if let until = history.pausedUntil[kind.rawValue], until > fireAt { return false }
            return fireAt > now
        }

        var candidates: [Candidate] = []

        // tomorrow-brief: 20:00 on day d when day d+1 has at least two events, at most two in any 7 days.
        if let counts = inputs.eventCounts {
            var briefDays = history.deliveries.filter { $0.kind == .tomorrowBrief }.map { dayIndex($0.fireAt) }
            for d in 0..<horizonDays {
                let fireAt = time(onDayOffset: d, minutes: 20 * 60)
                guard allowed(.tomorrowBrief, at: fireAt) else { continue }
                let count = counts[day(d + 1)] ?? 0
                guard count >= 2 else { continue }
                let fits = (d - 6...d).allSatisfy { start in
                    briefDays.filter { $0 >= start && $0 < start + 7 }.count < 2
                }
                guard fits else { continue }
                briefDays.append(d)
                candidates.append(Candidate(
                    suggestion: PlannedSuggestion(kind: .tomorrowBrief, fireAt: fireAt, eventCount: count),
                    movableUntil: nil))
            }
        }

        // make-routine: tomorrow, one hour after the usual time, clamped into the window.
        let recentCutoff = now.addingTimeInterval(-14 * 86_400)
        for taskId in inputs.routineCandidates.sorted() {
            let uses = (inputs.taskUses[taskId] ?? []).filter { $0 >= recentCutoff && $0 <= now }
            guard uses.count >= 3 else { continue }
            guard !history.deliveries.contains(where: { $0.kind == .makeRoutine && $0.key == taskId }) else { continue }
            let sorted = uses.map(minutes).sorted()
            let mid = sorted.count / 2
            let usual = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
            let fireMinutes = min(max(usual + 60, windowStart), windowEnd)
            let fireAt = time(onDayOffset: 1, minutes: fireMinutes)
            guard allowed(.makeRoutine, at: fireAt) else { continue }
            candidates.append(Candidate(
                suggestion: PlannedSuggestion(
                    kind: .makeRoutine, fireAt: fireAt, taskId: taskId,
                    usualHour: usual / 60, usualMinute: usual % 60),
                movableUntil: horizonEnd))
        }

        // pick-up: 24 h after the last message, moved into the window, valid for 3 days.
        if let chat = inputs.lastChat, chat.endedOpen,
           !history.deliveries.contains(where: { $0.kind == .pickUp && $0.key == chat.id }) {
            let raw = chat.lastMessageAt.addingTimeInterval(24 * 3600)
            let rawMinutes = minutes(raw)
            var fireAt = raw
            if raw <= now {
                // Already overdue: the next moment inside the window after now, in whole seconds.
                let soon = Date(timeIntervalSince1970: now.addingTimeInterval(3600).timeIntervalSince1970.rounded(.down))
                if minutes(now) >= windowEnd {
                    fireAt = time(onDayOffset: dayIndex(now) + 1, minutes: windowStart)
                } else if dayIndex(soon) > dayIndex(now) || minutes(soon) > windowEnd {
                    fireAt = time(onDayOffset: dayIndex(now), minutes: windowEnd)
                } else if minutes(soon) < windowStart {
                    fireAt = time(onDayOffset: dayIndex(now), minutes: windowStart)
                } else {
                    fireAt = soon
                }
            } else if rawMinutes < windowStart {
                fireAt = time(onDayOffset: dayIndex(raw), minutes: windowStart)
            } else if rawMinutes > windowEnd {
                fireAt = time(onDayOffset: dayIndex(raw) + 1, minutes: windowStart)
            }
            let validUntil = chat.lastMessageAt.addingTimeInterval(3 * 86_400)
            if fireAt <= validUntil, allowed(.pickUp, at: fireAt) {
                candidates.append(Candidate(
                    suggestion: PlannedSuggestion(
                        kind: .pickUp, fireAt: fireAt, sessionId: chat.id, sessionTitle: chat.title),
                    movableUntil: validUntil))
            }
        }

        // try-this: first idea the day after opting in (anchored to inputs.lastUse, never reset on app open),
        // then every 5 days after the last try-this delivery (with a second slot 7 days later), at 11:00.
        // If a higher-priority suggestion takes that day, a try-this may slide up to 3 days rather than vanishing.
        if !inputs.tryThisCandidates.isEmpty {
            let lastTryThis = history.deliveries.filter { $0.kind == .tryThis }.map(\.fireAt).max()
            let anchorDay = cal.startOfDay(for: lastTryThis ?? inputs.lastUse)
            let initialOffset = lastTryThis == nil ? 1 : 5
            let nextGap = lastTryThis == nil ? 5 : 7
            let rawFirst = cal.date(bySettingHour: 11, minute: 0, second: 0,
                                    of: cal.date(byAdding: .day, value: initialOffset, to: anchorDay)!)!
            let firstFireAt: Date
            if rawFirst > now {
                firstFireAt = rawFirst
            } else {
                let todayEleven = time(onDayOffset: 0, minutes: 11 * 60)
                firstFireAt = todayEleven > now ? todayEleven : time(onDayOffset: 1, minutes: 11 * 60)
            }
            let firstDay = cal.startOfDay(for: firstFireAt)
            let secondFireAt = cal.date(bySettingHour: 11, minute: 0, second: 0,
                                        of: cal.date(byAdding: .day, value: nextGap, to: firstDay)!)!
            let slots = [firstFireAt, secondFireAt]
            for (slot, fireAt) in slots.enumerated() where slot < inputs.tryThisCandidates.count {
                let taskId = inputs.tryThisCandidates[slot]
                guard allowed(.tryThis, at: fireAt), fireAt < horizonEnd else { continue }
                let alreadyFired = history.deliveries.contains {
                    $0.kind == .tryThis && cal.isDate($0.fireAt, inSameDayAs: fireAt)
                }
                guard !alreadyFired else { continue }
                let slideLimit = min(cal.date(byAdding: .day, value: 3, to: fireAt)!, horizonEnd)
                candidates.append(Candidate(
                    suggestion: PlannedSuggestion(kind: .tryThis, fireAt: fireAt, taskId: taskId),
                    movableUntil: slideLimit))
            }
        }

        // One per day, by priority; displaced routines and pick-ups move to the next free day.
        let priority: [SuggestionKind: Int] = [.tomorrowBrief: 0, .makeRoutine: 1, .pickUp: 2, .tryThis: 3]
        var occupied = Set(history.deliveries
            .filter { $0.fireAt >= today && $0.fireAt <= now }
            .map { dayIndex($0.fireAt) })
        var pending = candidates
        var planned: [PlannedSuggestion] = []
        for d in 0..<horizonDays {
            let todays = pending.filter { dayIndex($0.suggestion.fireAt) == d }
                .sorted { (priority[$0.suggestion.kind] ?? 9) < (priority[$1.suggestion.kind] ?? 9) }
            guard !todays.isEmpty else { continue }
            pending.removeAll { dayIndex($0.suggestion.fireAt) == d }
            var losers = todays
            if !occupied.contains(d) {
                planned.append(losers.removeFirst().suggestion)
                occupied.insert(d)
            }
            for loser in losers {
                guard let limit = loser.movableUntil,
                      let moved = cal.date(byAdding: .day, value: 1, to: loser.suggestion.fireAt),
                      moved <= limit, dayIndex(moved) < horizonDays else { continue }
                var next = loser
                next.suggestion.fireAt = moved
                pending.append(next)
            }
        }
        return planned.sorted { $0.fireAt < $1.fireAt }
    }
}
