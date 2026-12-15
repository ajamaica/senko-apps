import Foundation

struct ChecklistItem: Equatable {
    var id: String?
    var title: String
    var done: Bool
    var due: Date?
    /// `due` was written as `YYYY-MM-DD`: cards show a date without a time.
    var dueDateOnly = false
}

/// Parsed ```checklist fenced block. Contract and limits: src/shared/blocks/checklist/README.md.
struct ChecklistBlock: Equatable {
    static let language = "checklist"
    static let maxBytes = 16_384, maxItems = 50, inlineItems = 12, maxTitle = 120, maxBlockTitle = 80
    static let remindersSource = "apple-reminders"

    var title: String?
    var source: String?
    var list: String?
    var items: [ChecklistItem]

    /// Card runs `apple-reminders complete` for at least one item (and shows the status row).
    var isRemindersBacked: Bool { source == Self.remindersSource && items.contains { $0.id != nil } }

    /// Item `index` is ticked through Reminders rather than the local store.
    func isRemote(_ index: Int) -> Bool {
        source == Self.remindersSource && items.indices.contains(index) && items[index].id != nil
    }

    private static func item(_ o: [String: Any], timeZone: TimeZone) -> ChecklistItem? {
        guard let title = (o["title"] as? String)?.trimmedTruncated(maxTitle) else { return nil }
        let dueText = o["due"] as? String
        let due = dueText.flatMap { CalendarBlockDates.parse($0, timeZone: timeZone) }
        return ChecklistItem(id: BlockJSON.nonEmpty(o["id"]), title: title, done: BlockJSON.bool(o["done"]) ?? false,
                             due: due, dueDateOnly: due != nil && dueText.map { CalendarBlockDates.isDateOnly($0, timeZone: timeZone) } == true)
    }

    static func parse(_ text: String, timeZone: TimeZone = .current) -> ChecklistBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes), let raw = obj["items"] as? [Any] else { return nil }
        // Order matters: drop non-objects, validate, then cap.
        let items = raw.compactMap { ($0 as? [String: Any]).flatMap { item($0, timeZone: timeZone) } }.prefix(maxItems)
        guard !items.isEmpty else { return nil }
        return ChecklistBlock(title: (obj["title"] as? String)?.trimmedTruncated(maxBlockTitle),
                              source: (obj["source"] as? String) == remindersSource ? remindersSource : nil,
                              list: (obj["list"] as? String)?.trimmedTruncated(maxBlockTitle), items: Array(items))
    }

    func jsonObject(timeZone: TimeZone = .current) -> [String: Any] {
        var obj: [String: Any] = [
            "v": 1,
            "items": items.map { i -> [String: Any] in
                var d: [String: Any] = ["title": i.title, "done": i.done]
                if let v = i.id { d["id"] = v }
                if let v = i.due {
                    d["due"] = i.dueDateOnly ? CalendarBlockDates.day(v, timeZone: timeZone)
                                             : CalendarBlockDates.format(v, timeZone: timeZone)
                }
                return d
            },
        ]
        if let title { obj["title"] = title }
        if let source { obj["source"] = source }
        if let list { obj["list"] = list }
        return obj
    }

    func body(timeZone: TimeZone = .current) -> String {
        BlockJSON.serialize(jsonObject(timeZone: timeZone))
    }

    func fencedMarkdown(timeZone: TimeZone = .current) -> String {
        "```checklist\n\(body(timeZone: timeZone))\n```"
    }

    /// Block for command output: drops blank items, then caps items and text, then drops trailing items
    /// until it fits `maxBytes`. nil when empty.
    static func fitting(_ items: [ChecklistItem], title: String?, source: String?, list: String?,
                        timeZone: TimeZone = .current) -> ChecklistBlock? {
        var capped = Array(items.compactMap { i -> ChecklistItem? in
            guard let t = i.title.trimmedTruncated(maxTitle) else { return nil }
            var copy = i
            copy.id = BlockJSON.nonEmpty(i.id)
            copy.title = t
            return copy
        }.prefix(maxItems))
        func make() -> ChecklistBlock {
            ChecklistBlock(title: title?.trimmedTruncated(maxBlockTitle), source: source,
                           list: list?.trimmedTruncated(maxBlockTitle), items: capped)
        }
        while !capped.isEmpty && make().body(timeZone: timeZone).utf8.count > maxBytes { capped.removeLast() }
        return capped.isEmpty ? nil : make()
    }
}
