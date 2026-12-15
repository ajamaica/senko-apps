import Foundation

/// Date helpers for the agenda and checklist blocks.
/// Contract: src/shared/blocks/agenda/README.md ("Date value").
enum CalendarBlockDates {
    /// A contract date value: `YYYY-MM-DD` (local midnight in `timeZone`) or a date-time with
    /// optional offset. Nil when invalid.
    static func parse(_ text: String, timeZone: TimeZone = .current) -> Date? {
        LenientTime.parse(text, timeZone: timeZone, allowDateOnly: true)
    }

    /// True when `text` is a valid date value written as `YYYY-MM-DD`.
    static func isDateOnly(_ text: String, timeZone: TimeZone = .current) -> Bool {
        text.utf8.count == 10 && parse(text, timeZone: timeZone) != nil
    }

    /// `2026-10-01T15:00:00-06:00` (`Z` for offset 0), in `timeZone`.
    static func format(_ date: Date, timeZone: TimeZone = .current) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = timeZone
        return iso.string(from: date)
    }

    /// `2026-10-01`, in `timeZone`.
    static func day(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func startOfDay(_ date: Date, timeZone: TimeZone = .current) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal.startOfDay(for: date)
    }
}

/// JSON value readers shared by the agenda and checklist parsers (contract: agenda README, "Parsing rules").
enum BlockJSON {
    /// A bool that is really a JSON boolean (not a number).
    static func bool(_ v: Any?) -> Bool? {
        guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
        return n.boolValue
    }

    /// Top level `v`: absent, or a JSON number equal to 1 (`1` and `1.0`; never a boolean).
    static func versionIsValid(_ obj: [String: Any]) -> Bool {
        guard let raw = obj["v"] else { return true }
        return WeatherBlock.number(raw) == 1
    }

    /// A non-empty string kept as written.
    static func nonEmpty(_ v: Any?) -> String? {
        (v as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The body as one complete JSON object within `maxBytes`, else nil.
    static func object(_ text: String, maxBytes: Int) -> [String: Any]? {
        guard text.utf8.count <= maxBytes,
              let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              versionIsValid(obj) else { return nil }
        return obj
    }

    static func serialize(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
            ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

struct AgendaEvent: Equatable {
    var id: String?
    var title: String
    var start: Date
    var end: Date?
    var allDay: Bool
    var location: String?
    var calendar: String?
    /// `#RRGGBB`, upper-case.
    var color: String?

    /// Copy with text fields trimmed and cut to the contract limits, empty strings dropped.
    func truncated() -> AgendaEvent {
        var e = self
        e.title = title.trimmedTruncated(AgendaBlock.maxTitle) ?? ""
        e.id = BlockJSON.nonEmpty(id)
        e.location = location?.trimmedTruncated(AgendaBlock.maxLocation)
        e.calendar = calendar?.trimmedTruncated(AgendaBlock.maxCalendar)
        e.color = color.flatMap(AgendaBlock.normalizedColor)
        return e
    }
}

/// Parsed ```agenda fenced block. Contract and limits: src/shared/blocks/agenda/README.md.
struct AgendaBlock: Equatable {
    static let language = "agenda"
    static let maxBytes = 16_384, maxEvents = 50, inlineEvents = 8
    static let maxTitle = 120, maxBlockTitle = 80, maxLocation = 200, maxCalendar = 60

    var title: String?
    var events: [AgendaEvent]
    var draft: Bool

    private static func event(_ o: [String: Any], timeZone: TimeZone) -> AgendaEvent? {
        guard let title = (o["title"] as? String)?.trimmedTruncated(maxTitle),
              let start = (o["start"] as? String).flatMap({ CalendarBlockDates.parse($0, timeZone: timeZone) })
        else { return nil }
        let end = (o["end"] as? String).flatMap { CalendarBlockDates.parse($0, timeZone: timeZone) }.map { max($0, start) }
        return AgendaEvent(id: BlockJSON.nonEmpty(o["id"]), title: title, start: start, end: end,
                           allDay: BlockJSON.bool(o["all_day"]) ?? false,
                           location: (o["location"] as? String)?.trimmedTruncated(maxLocation),
                           calendar: (o["calendar"] as? String)?.trimmedTruncated(maxCalendar),
                           color: (o["color"] as? String).flatMap(normalizedColor))
    }

    static func parse(_ text: String, timeZone: TimeZone = .current) -> AgendaBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes), let raw = obj["events"] as? [Any] else { return nil }
        // Order matters: drop non-objects, validate, then cap.
        let valid = raw.compactMap { ($0 as? [String: Any]).flatMap { event($0, timeZone: timeZone) } }
        let title = (obj["title"] as? String)?.trimmedTruncated(maxBlockTitle)
        if BlockJSON.bool(obj["draft"]) == true {
            guard raw.count == 1, var only = valid.first else { return nil }
            only.id = nil
            return AgendaBlock(title: title, events: [only], draft: true)
        }
        guard raw.isEmpty || !valid.isEmpty else { return nil }
        return AgendaBlock(title: title, events: Array(valid.prefix(maxEvents)), draft: false)
    }

    /// `#` + 6 ASCII hex digits (either case), upper-cased; nil otherwise. No trimming.
    static func normalizedColor(_ s: String) -> String? {
        let scalars = Array(s.unicodeScalars)
        guard scalars.count == 7, scalars[0] == "#" else { return nil }
        let hex = scalars.dropFirst().allSatisfy { (0x30...0x39).contains($0.value) || (0x41...0x46).contains($0.value) || (0x61...0x66).contains($0.value) }
        return hex ? s.uppercased() : nil
    }

    func jsonObject(timeZone: TimeZone = .current) -> [String: Any] {
        var obj: [String: Any] = [
            "v": 1,
            "draft": draft,
            "events": events.map { e -> [String: Any] in
                var d: [String: Any] = ["title": e.title, "start": CalendarBlockDates.format(e.start, timeZone: timeZone), "all_day": e.allDay]
                if let v = e.end { d["end"] = CalendarBlockDates.format(v, timeZone: timeZone) }
                if let v = e.id { d["id"] = v }
                if let v = e.location { d["location"] = v }
                if let v = e.calendar { d["calendar"] = v }
                if let v = e.color { d["color"] = v }
                return d
            },
        ]
        if let title { obj["title"] = title }
        return obj
    }

    /// The JSON between the fences (what `maxBytes` measures).
    func body(timeZone: TimeZone = .current) -> String {
        BlockJSON.serialize(jsonObject(timeZone: timeZone))
    }

    func fencedMarkdown(timeZone: TimeZone = .current) -> String {
        "```agenda\n\(body(timeZone: timeZone))\n```"
    }

    /// Block for command output: caps events and text, drops trailing events until it fits `maxBytes`.
    /// nil for a draft without an event (a list with no events is valid: "No events").
    static func fitting(_ events: [AgendaEvent], title: String?, draft: Bool, timeZone: TimeZone = .current) -> AgendaBlock? {
        var list = Array(events.map { e -> AgendaEvent in
            var t = e.truncated()
            if draft { t.id = nil }
            return t
        }.filter { !$0.title.isEmpty }.prefix(draft ? 1 : maxEvents))
        if draft && list.isEmpty { return nil }
        let cappedTitle = title?.trimmedTruncated(maxBlockTitle)
        func make() -> AgendaBlock { AgendaBlock(title: cappedTitle, events: list, draft: draft) }
        while !list.isEmpty && make().body(timeZone: timeZone).utf8.count > maxBytes { list.removeLast() }
        if list.isEmpty && !events.isEmpty { return nil }
        return make()
    }

    /// `apple-calendar create` arguments built from the displayed event (contract "`create` arguments").
    static func createArgs(for event: AgendaEvent, timeZone: TimeZone = .current) -> [String] {
        var args = ["create", "--title", event.title]
        if event.allDay {
            args += ["--start", CalendarBlockDates.day(event.start, timeZone: timeZone),
                     "--end", CalendarBlockDates.day(max(event.end ?? event.start, event.start), timeZone: timeZone)]
        } else {
            let end = event.end ?? event.start.addingTimeInterval(3600)
            args += ["--start", CalendarBlockDates.format(event.start, timeZone: timeZone),
                     "--end", CalendarBlockDates.format(end, timeZone: timeZone)]
        }
        if let location = event.location { args += ["--location", location] }
        if let calendar = event.calendar { args += ["--calendar", calendar] }
        if event.allDay { args.append("--all-day") }
        return args
    }

    /// The new event id from `create` output: `data.id` (envelope) or `id`; a non-empty string or a positive number.
    static func createdEventId(fromOutput output: String) -> String? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any] else { return nil }
        let payload = (obj["data"] as? [String: Any]) ?? obj
        if let s = payload["id"] as? String { return s.isEmpty ? nil : s }
        if let n = WeatherBlock.number(payload["id"]), n > 0 { return (payload["id"] as? NSNumber)?.stringValue }
        return nil
    }

    /// Calendar app at the event's start: `calshow:<whole seconds since 2001-01-01>`.
    static func calshowURL(for date: Date) -> URL {
        URL(string: "calshow:\(Int(date.timeIntervalSinceReferenceDate.rounded(.down)))")!
    }
}
