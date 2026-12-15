import Foundation

/// Foundation-only schedule values also serve as the test seam for calendar choice.
enum AlarmScheduleValue: Sendable {
    case none
    case fixed(Date)
    case relative(hour: Int, minute: Int, weekdays: [Locale.Weekday]?)
    case unknown
}

struct AlarmScheduleChoice: Sendable {
    let schedule: AlarmScheduleValue
    let repeatMode: String

    init(fireDate: Date, repeatMode: String, calendar: Calendar = .current) {
        let mode = repeatMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard mode == "daily" || mode == "weekdays" else {
            self.repeatMode = "none"; schedule = .fixed(fireDate)
            return
        }
        self.repeatMode = mode
        schedule = .relative(hour: calendar.component(.hour, from: fireDate), minute: calendar.component(.minute, from: fireDate),
                             weekdays: mode == "daily" ? Self.days : [.monday, .tuesday, .wednesday, .thursday, .friday])
    }

    static let days: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
    static let dayTokens = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
}

struct AlarmBridgeCreation: Sendable {
    enum Kind: Sendable { case schedule(repeatMode: String), timer(seconds: Int) }
    let id: String
    let label: String
    let kind: Kind

    var object: [String: Any] {
        var value: [String: Any] = ["id": id, "label": label]
        switch kind {
        case .schedule(let mode): value["type"] = "schedule"; value["repeat"] = mode
        case .timer(let seconds): value["type"] = "timer"; value["duration_seconds"] = seconds
        }
        return value
    }
}

struct AlarmBridgeEntry: Sendable {
    enum State: String, Sendable { case scheduled, countdown, paused, alerting, unknown }
    let id: String
    let label: String?
    let state: State
    let countdownSeconds: Int?
    let scheduleType: String?
    let fireDate: String?
    let time: String?
    let repeatDays: [String]?

    init(id: UUID, state: State, countdown: TimeInterval?, schedule: AlarmScheduleValue, label: String?, hasCountdown: Bool? = nil) {
        self.id = id.uuidString
        self.state = state
        self.label = label.flatMap { $0.isEmpty ? nil : $0 }
        countdownSeconds = countdown.flatMap { Int(exactly: $0.rounded(.towardZero)) }
        var type: String?, date: String?, time: String?, days: [String]?
        switch schedule {
        case .none: type = (hasCountdown ?? (countdown != nil)) ? "timer" : nil
        case .unknown: type = "unknown"
        case .fixed(let value):
            type = "fixed"
            date = ISO8601DateFormatter().string(from: value)
        case .relative(let hour, let minute, let weekly):
            type = "relative"
            time = String(format: "%02d:%02d", hour, minute)
            if let weekly {
                days = zip(AlarmScheduleChoice.days, AlarmScheduleChoice.dayTokens).compactMap { weekly.contains($0.0) ? $0.1 : nil }
            }
        }
        scheduleType = type; fireDate = date; self.time = time; repeatDays = days
    }

    var object: [String: Any] {
        var value: [String: Any] = ["id": id, "state": state.rawValue]
        value["label"] = label; value["countdown_seconds"] = countdownSeconds
        value["schedule_type"] = scheduleType; value["fire_date"] = fireDate
        value["time"] = time; value["repeat_days"] = repeatDays
        return value
    }
}
