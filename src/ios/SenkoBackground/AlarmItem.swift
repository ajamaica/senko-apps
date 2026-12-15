//
//  AlarmItem.swift
//  SenkoApp
//
//  One row of the alarm list, read from the typed values AlarmOffloadBridge.listAlarms returns.
//

import Foundation

struct AlarmItem: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let scheduleType: String
    let fireDate: Date?
    let relativeTime: String?
    let countdownSeconds: Int?
    let state: String
    let repeatDays: [String]

    /// `repeat_days` tokens, which are a data format, in the order of the calendar's weekday symbols.
    private static let dayTokens = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let workWeek = ["Mon", "Tue", "Wed", "Thu", "Fri"]

    init(dict: [String: Any]) {
        id = dict["id"] as? String ?? UUID().uuidString
        label = dict["label"] as? String ?? ""
        countdownSeconds = dict["countdown_seconds"] as? Int
        scheduleType = dict["schedule_type"] as? String ?? (countdownSeconds == nil ? "fixed" : "timer")
        fireDate = (dict["fire_date"] as? String).flatMap(Self.parseDate)
        relativeTime = dict["time"] as? String
        state = dict["state"] as? String ?? "unknown"
        repeatDays = dict["repeat_days"] as? [String] ?? []
    }

    init(record: AlarmBridgeEntry) {
        id = record.id
        label = record.label ?? ""
        countdownSeconds = record.countdownSeconds
        scheduleType = record.scheduleType ?? (countdownSeconds == nil ? "fixed" : "timer")
        fireDate = record.fireDate.flatMap(Self.parseDate)
        relativeTime = record.time
        state = record.state.rawValue
        repeatDays = record.repeatDays ?? []
    }

    private static func parseDate(_ text: String) -> Date? {
        let parser = ISO8601DateFormatter()
        if let date = parser.date(from: text) { return date }
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return parser.date(from: text)
    }

    var displayTime: String {
        switch scheduleType {
        case "fixed": fireDate.map { Self.format($0, "HH:mm") } ?? "--:--"
        case "relative": relativeTime ?? "--:--"
        case "timer": Self.countdownText(countdownSeconds)
        default: "--:--"
        }
    }

    var subtitle: String {
        switch scheduleType {
        case "fixed":
            guard let fireDate else { return "" }
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            return formatter.string(from: fireDate)
        case "relative": return AppLocalized("Daily")
        case "timer": return AppLocalized("Timer")
        default: return ""
        }
    }

    var weekdayLabel: String? {
        switch scheduleType {
        case "relative": repeatLabel
        case "fixed": fireDate.map { Self.format($0, "EEE") }
        default: nil
        }
    }

    private var repeatLabel: String? {
        if repeatDays.isEmpty { return nil }
        if repeatDays.count == 7 { return AppLocalized("Everyday") }
        if repeatDays == Self.workWeek { return AppLocalized("Weekdays") }
        if Set(repeatDays) == ["Sat", "Sun"], repeatDays.count == 2 { return AppLocalized("Weekends") }
        if repeatDays.count == 1 { return Self.dayName(repeatDays[0]) }
        return Self.dayTokens.filter(repeatDays.contains).map(Self.dayName).joined(separator: ", ")
    }

    private static func dayName(_ token: String) -> String {
        let symbols = Calendar.current.shortWeekdaySymbols
        guard let index = dayTokens.firstIndex(of: token), symbols.indices.contains(index) else { return token }
        return symbols[index]
    }

    private static func countdownText(_ seconds: Int?) -> String {
        guard let seconds, seconds >= 0 else { return "0:00" }
        let (minutes, rest) = seconds.quotientAndRemainder(dividingBy: 60)
        guard minutes >= 60 else { return String(format: "%02ld:%02ld", minutes, rest) }
        return String(format: "%ld:%02ld:%02ld", minutes / 60, minutes % 60, rest)
    }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// One heading of the list. `id` comes from the title; a week also carries its year, because the
/// same dates can come round again.
struct AlarmSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let alarms: [AlarmItem]

    /// Undated items first, as given, then one section per calendar week of the fire date.
    static func build(_ alarms: [AlarmItem], now: Date, calendar: Calendar) -> [AlarmSection] {
        var sections: [AlarmSection] = []
        let undated = alarms.filter { $0.fireDate == nil }
        if !undated.isEmpty {
            let title = AppLocalized("Repeating & Timers")
            sections.append(AlarmSection(id: title, title: title, alarms: undated))
        }
        let weeks = Dictionary(grouping: alarms.filter { $0.fireDate != nil }) { item in
            weekStart(of: item.fireDate ?? now, calendar)
        }
        let thisWeek = weekStart(of: now, calendar)
        let nextWeek = calendar.date(byAdding: .day, value: 7, to: thisWeek).map { weekStart(of: $0, calendar) }
        for (start, items) in weeks.sorted(by: { $0.key < $1.key }) {
            let title = if start == thisWeek {
                AppLocalized("This Week")
            } else if start == nextWeek {
                AppLocalized("Next Week")
            } else {
                rangeTitle(from: start, calendar)
            }
            let year = calendar.component(.yearForWeekOfYear, from: start)
            let dated = items.sorted { ($0.fireDate ?? now) < ($1.fireDate ?? now) }
            sections.append(AlarmSection(id: "\(title) \(year)", title: title, alarms: dated))
        }
        return sections
    }

    private static func weekStart(of date: Date, _ calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private static func rangeTitle(from start: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "M/d"
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        return "\(formatter.string(from: start)) – \(formatter.string(from: end))"
    }
}
