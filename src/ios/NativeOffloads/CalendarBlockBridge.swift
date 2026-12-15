//
//  CalendarBlockBridge.swift
//  SenkoApp
//
//  Swift side of apple-calendar / apple-reminders `--block`: turns the commands'
//  dictionaries into ```agenda / ```checklist blocks. Called synchronously from
//  CalendarTool on a guest (non-main) thread; pure, no shared state.
//  Contracts: src/shared/blocks/agenda/README.md, src/shared/blocks/checklist/README.md.
//

import CoreGraphics
import Foundation

@objc public class CalendarBlockBridge: NSObject {
    /// `events` are `event_to_dict` dictionaries. Draft: ids dropped, first event only.
    /// Returns the fenced block, or "" when nothing can be shown (a draft without a valid event).
    @objc public static func agendaBlock(forEvents events: [NSDictionary], draft: Bool) -> String {
        AgendaBlock.fitting(agendaEvents(from: events, draft: draft, timeZone: .current), title: nil, draft: draft)?
            .fencedMarkdown() ?? ""
    }

    /// `reminders` are the reminders-list dictionaries; `list` is the filtered list name when exactly one matched.
    @objc public static func checklistBlock(forReminders reminders: [NSDictionary], list: String?) -> String {
        checklist(from: reminders, list: list, timeZone: .current)?.fencedMarkdown() ?? ""
    }

    /// `#RRGGBB` of a calendar color in sRGB, or nil.
    @objc public static func hexColor(_ color: CGColor?) -> String? {
        guard let color, let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: srgb, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 3 else { return nil }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c[0]), byte(c[1]), byte(c[2]))
    }

    static func agendaEvents(from dicts: [NSDictionary], draft: Bool, timeZone: TimeZone) -> [AgendaEvent] {
        dicts.compactMap { d -> AgendaEvent? in
            guard let title = d["title"] as? String,
                  !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let startText = d["start"] as? String,
                  let parsedStart = CalendarBlockDates.parse(startText, timeZone: timeZone) else { return nil }
            let allDay = (d["is_all_day"] as? Bool) ?? false
            var start = parsedStart
            var end = (d["end"] as? String).flatMap { CalendarBlockDates.parse($0, timeZone: timeZone) }
            if allDay {
                // EventKit reports 00:00 of the first day to 23:59:59 of the last; the block wants both midnights.
                start = CalendarBlockDates.startOfDay(parsedStart, timeZone: timeZone)
                end = CalendarBlockDates.startOfDay(end ?? parsedStart, timeZone: timeZone)
            }
            return AgendaEvent(id: draft ? nil : d["id"] as? String, title: title, start: start,
                               end: end.map { max($0, start) }, allDay: allDay,
                               location: d["location"] as? String, calendar: d["calendar"] as? String,
                               color: d["calendar_color"] as? String).truncated()
        }
    }

    static func checklist(from reminders: [NSDictionary], list: String?, timeZone: TimeZone) -> ChecklistBlock? {
        let items = reminders.compactMap { d -> ChecklistItem? in
            guard let title = d["title"] as? String else { return nil }
            // `due_date_only` is a --block-only hint: the reminder's due date has no time of day.
            return ChecklistItem(id: d["id"] as? String, title: title, done: (d["completed"] as? Bool) ?? false,
                                 due: (d["due"] as? String).flatMap { CalendarBlockDates.parse($0, timeZone: timeZone) },
                                 dueDateOnly: (d["due_date_only"] as? Bool) ?? false)
        }
        let lists = Set(reminders.compactMap { $0["list"] as? String }.filter { !$0.isEmpty })
        let name = list ?? (lists.count == 1 ? lists.first : nil)
        return ChecklistBlock.fitting(items, title: name, source: ChecklistBlock.remindersSource, list: name, timeZone: timeZone)
    }

    /// All-day span for `create --all-day`: `--start` / `--end` name the first and last day (inclusive).
    /// Like EventKit reports all-day events: 00:00 of the first day to 23:59:59 of the last.
    static func allDayRange(firstDay: Date, lastDay: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let start = calendar.startOfDay(for: firstDay)
        let lastStart = calendar.startOfDay(for: lastDay)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: lastStart) ?? lastStart.addingTimeInterval(86_400)
        return (start, nextDay.addingTimeInterval(-1))
    }

    /// ObjC entry for `allDayRange` in the current calendar: `[start, end]`.
    @objc public static func allDayRange(forFirstDay firstDay: Date, lastDay: Date) -> [Date] {
        let r = allDayRange(firstDay: firstDay, lastDay: lastDay, calendar: .current)
        return [r.start, r.end]
    }

    /// Why `create --dry-run --block` omits the draft card, or nil when the card can add the event as is.
    /// The card's Add passes only title, times, location, calendar and all-day.
    @objc public static func draftBlockOmissionReason(withRecurrence recurrence: Bool, alarm: Bool, notes: Bool) -> String? {
        guard recurrence || alarm || notes else { return nil }
        return "agenda_block omitted: the card can only add simple events (no --recur, --alarm or --notes). "
            + "Run create without --dry-run to save this event."
    }
}
