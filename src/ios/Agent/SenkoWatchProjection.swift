import Foundation

/// Turns a chat reply into what the Watch draws: formatted text and compact cards.
///
/// The Watch has no markdown parser and no card views, and a card's JSON can be many times the
/// size of a Watch message. So the phone parses the reply with the chat's own parser and sends
/// the result: text with its styles, and each card reduced to a title, a figure and a few rows.
enum SenkoWatchProjection {
    typealias Block = SenkoWatchProtocol.Block
    typealias Span = SenkoWatchProtocol.Span
    typealias Card = SenkoWatchProtocol.Card
    typealias Row = SenkoWatchProtocol.Row

    struct Reply: Equatable {
        var blocks: [Block]
        /// The same reply as plain words, for Siri and for a Watch that cannot draw blocks.
        var plain: String
    }

    /// Characters of text a reply may carry. A longer reply ends with a line pointing to the iPhone.
    static let textBudget = 6_000
    static let maximumBlocks = 120
    static let continuesNote = "The rest is on your iPhone."

    static func project(_ markdown: String, now: Date = Date()) -> Reply {
        var builder = Builder(now: now)
        builder.add(MarkdownContent(markdown).blocks, indent: 0, quoted: false)
        var blocks: [Block] = []
        var used = 0
        for block in builder.blocks {
            let cost = Self.cost(of: block)
            if blocks.count >= maximumBlocks || used + cost > textBudget {
                if blocks.count < maximumBlocks, let part = cut(block, to: textBudget - used - 8) { blocks.append(part) }
                blocks.append(.init(kind: .text, spans: [.init(text: continuesNote, style: Span.italic)]))
                break
            }
            used += cost
            blocks.append(block)
        }
        return Reply(blocks: blocks, plain: blocks.map(plain(of:)).filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    /// A reply or a chat preview as plain words.
    static func plainText(_ markdown: String) -> String { project(markdown).plain }

    /// The start of a text or code block that is too long to send whole. A card is never cut.
    private static func cut(_ block: Block, to room: Int) -> Block? {
        guard room >= 80 else { return nil }
        var part = block
        if block.kind == .code, let code = block.code {
            part.code = String(code.prefix(room - 1)) + "…"
            return part
        }
        guard block.kind != .card, block.kind != .rule, let spans = block.spans else { return nil }
        var left = room - 1
        var kept: [Span] = []
        for span in spans where left > 0 {
            kept.append(.init(text: String(span.text.prefix(left)), style: span.style))
            left -= span.text.count
        }
        guard !kept.isEmpty else { return nil }
        kept[kept.count - 1].text += "…"
        part.spans = kept
        return part
    }

    private static func cost(of block: Block) -> Int {
        var count = (block.spans ?? []).reduce(0) { $0 + $1.text.count } + (block.code?.count ?? 0)
        if let card = block.card {
            count += [card.label, card.title, card.value, card.detail, card.note].compactMap { $0?.count }.reduce(0, +)
            for row in card.rows ?? [] { count += row.label.count + (row.value?.count ?? 0) + (row.send?.count ?? 0) }
        }
        return count + 8
    }

    private static func plain(of block: Block) -> String {
        switch block.kind {
        case .rule: return ""
        case .code: return block.code ?? ""
        case .card:
            guard let card = block.card else { return "" }
            let head = [card.label, card.title, card.value, card.detail].compactMap { $0 }.filter { !$0.isEmpty }
            let rows = (card.rows ?? []).prefix(4).map { [$0.label, $0.value].compactMap { $0 }.joined(separator: " ") }
            return (head + rows).joined(separator: ", ")
        case .text, .heading, .item, .quote:
            let text = (block.spans ?? []).map(\.text).joined()
            return [block.marker, text].compactMap { $0 }.joined(separator: " ")
        }
    }

    // MARK: Markdown

    private struct Builder {
        let now: Date
        var blocks: [Block] = []

        mutating func add(_ nodes: [BlockNode], indent: Int, quoted: Bool) {
            for node in nodes { add(node, indent: indent, quoted: quoted) }
        }

        mutating func add(_ node: BlockNode, indent: Int, quoted: Bool) {
            switch node {
            case .paragraph(let content):
                text(content, kind: quoted ? .quote : .text)
            case .heading(_, let content):
                text(content, kind: .heading)
            case .blockquote(let children):
                add(children, indent: indent, quoted: true)
            case .bulletedList(_, let items):
                for item in items { self.item(item.children, marker: "•", done: nil, indent: indent) }
            case .numberedList(_, let start, let items):
                for (offset, item) in items.enumerated() {
                    self.item(item.children, marker: "\(start + offset).", done: nil, indent: indent)
                }
            case .taskList(_, let items):
                for item in items { self.item(item.children, marker: nil, done: item.isCompleted, indent: indent) }
            case .codeBlock(let info, let content):
                code(language: info, content: content)
            case .htmlBlock(let content), .mathBlock(let content):
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { blocks.append(.init(kind: .code, code: String(trimmed.prefix(600)))) }
            case .table(_, let rows):
                table(rows)
            case .thematicBreak:
                blocks.append(.init(kind: .rule))
            }
        }

        private mutating func text(_ content: [InlineNode], kind: Block.Kind) {
            let spans = SenkoWatchProjection.spans(content)
            if !spans.isEmpty { blocks.append(.init(kind: kind, spans: spans)) }
        }

        /// The item's first paragraph carries the marker. Anything else in it follows, one level in.
        private mutating func item(_ children: [BlockNode], marker: String?, done: Bool?, indent: Int) {
            var rest = children[...]
            var spans: [Span] = []
            if case .paragraph(let content)? = rest.first {
                spans = SenkoWatchProjection.spans(content)
                rest = rest.dropFirst()
            }
            blocks.append(.init(kind: .item, spans: spans, marker: marker, done: done, indent: min(indent, 3)))
            add(Array(rest), indent: indent + 1, quoted: false)
        }

        private mutating func code(language info: String?, content: String) {
            let language = info?.split(whereSeparator: \.isWhitespace).first.map { $0.lowercased() }
            if let language, RichBlockRegistry.renderer(for: language) != nil {
                blocks.append(.init(kind: .card, card: WatchCards.card(language: language, body: content, now: now)))
                return
            }
            let trimmed = content.trimmingCharacters(in: .newlines)
            guard !trimmed.isEmpty else { return }
            let cut = trimmed.count > 600 ? String(trimmed.prefix(600)) + "…" : trimmed
            blocks.append(.init(kind: .code, code: cut))
        }

        /// A table is too wide for a wrist: each row becomes a group, its first cell the title and
        /// the others listed under their column headers.
        private mutating func table(_ rows: [RawTableRow]) {
            guard let header = rows.first else { return }
            let headers = header.cells.map { SenkoWatchProjection.words($0.content) }
            let body = rows.dropFirst()
            for row in body.prefix(12) {
                let cells = row.cells.map { SenkoWatchProjection.words($0.content) }
                guard let first = cells.first, cells.contains(where: { !$0.isEmpty }) else { continue }
                let details = zip(headers, cells).dropFirst().compactMap { header, cell in
                    cell.isEmpty ? nil : Row(label: header, value: cell)
                }
                blocks.append(.init(kind: .card, card: Card(title: first.isEmpty ? nil : first, rows: details)))
            }
            if body.count > 12 {
                blocks.append(.init(kind: .text, spans: [.init(text: "\(body.count - 12) more rows on your iPhone.", style: Span.italic)]))
            }
        }
    }

    /// Inline nodes as styled runs. Neighbours with the same style are joined.
    static func spans(_ nodes: [InlineNode]) -> [Span] {
        var out: [Span] = []
        func append(_ text: String, _ style: Int) {
            guard !text.isEmpty else { return }
            if let last = out.last, (last.style ?? 0) == style {
                out[out.count - 1].text += text
            } else {
                out.append(.init(text: text, style: style == 0 ? nil : style))
            }
        }
        func walk(_ nodes: [InlineNode], _ style: Int) {
            for node in nodes {
                switch node {
                case .text(let text): append(text, style)
                case .softBreak: append(" ", style)
                case .lineBreak: append("\n", style)
                case .code(let text), .inlineMath(let text): append(text, style | Span.code)
                case .html: break
                case .emphasis(let children): walk(children, style | Span.italic)
                case .strong(let children): walk(children, style | Span.bold)
                case .strikethrough(let children): walk(children, style | Span.strike)
                case .link(_, let children): walk(children, style | Span.link)
                case .image(_, let children): walk(children, style | Span.italic)
                }
            }
        }
        walk(nodes, 0)
        return out
    }

    static func words(_ nodes: [InlineNode]) -> String {
        spans(nodes).map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Cards

/// Each registered card as a `SenkoWatchProtocol.Card`.
///
/// Cards whose figures are computed or range-checked (choices, health, table, receipt) are read with
/// the chat's own parsers, so both devices show the same values. The other readers are lenient: the
/// Watch shows what it can read and points to the iPhone for the rest.
enum WatchCards {
    typealias Card = SenkoWatchProtocol.Card
    typealias Row = SenkoWatchProtocol.Row

    static let onPhoneNote = "See this card on your iPhone."

    static func card(language: String, body: String, now: Date = Date()) -> Card {
        let (icon, label) = identity[language] ?? ("rectangle.on.rectangle", language.capitalized)
        var card = Card(icon: icon, label: label)
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              fill(&card, language: language, body: body, json: JSON(object), now: now) else {
            // Still being written, cut off, or a shape this reader does not know.
            card.note = onPhoneNote
            return card
        }
        return card
    }

    private static let identity: [String: (String, String)] = [
        "map": ("map", "Map"), "choices": ("list.bullet", "Choose"), "chart": ("chart.bar", "Chart"),
        "weather": ("cloud.sun", "Weather"), "agenda": ("calendar", "Calendar"),
        "checklist": ("checklist", "Checklist"), "health": ("heart", "Health"),
        "track": ("shippingbox", "Tracking"), "home": ("house", "Home"),
        "document": ("doc.text", "Document"), "spreadsheet": ("tablecells", "Spreadsheet"),
        "image-project": ("photo", "Image"), "slide-project": ("rectangle.on.rectangle", "Presentation"),
        "countdown": ("timer", "Countdown"), "contact": ("mappin.and.ellipse", "Place"),
        "table": ("tablecells", "Table"), "recipe": ("fork.knife", "Recipe"), "clock": ("clock", "Clock"),
        "artifact": ("macwindow", "App"), "receipt": ("creditcard", "Receipt"),
        "checkout": ("bag", "Checkout"),
        "score": ("sportscourt", "Score"), "stock": ("chart.line.uptrend.xyaxis", "Market"),
        "trip": ("suitcase", "Trip"), "sense": ("iphone.radiowaves.left.and.right", "Sensors")
    ]

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private static func fill(_ card: inout Card, language: String, body: String, json: JSON, now: Date) -> Bool {
        switch language {
        case "weather":
            let current = json.object("current")
            let days = json.objects("daily").filter { $0.number("high_c") != nil && $0.number("low_c") != nil }
            guard current?.number("temp_c") != nil || !days.isEmpty else { return false }
            card.title = json.object("location")?.string("name")
            if let current, let temp = current.number("temp_c") {
                let condition = current.string("condition") ?? "unknown"
                card.icon = weatherIcon(condition, isDay: current.bool("is_day") ?? true)
                card.value = temperature(temp)
                var parts = condition == "unknown" ? [] : [words(condition)]
                if let day = days.first, let high = day.number("high_c"), let low = day.number("low_c") {
                    parts.append("H \(temperature(high)) L \(temperature(low))")
                }
                card.detail = parts.isEmpty ? nil : parts.joined(separator: " · ")
            }
            card.rows = days.dropFirst(current == nil ? 0 : 1).prefix(4).compactMap { day in
                guard let high = day.number("high_c"), let low = day.number("low_c") else { return nil }
                let name = day.string("date").flatMap(instant).map { $0.date.formatted(.dateTime.weekday(.wide)) }
                return Row(label: name ?? day.string("date") ?? "", value: "\(temperature(high)) / \(temperature(low))")
            }
            card.note = json.objects("alerts").first?.string("summary", cut: 160)

        case "agenda":
            guard json.has("events") else { return false }
            let events = json.objects("events").filter { $0.string("title") != nil }
            let draft = json.bool("draft") == true
            card.title = json.string("title") ?? (draft ? "New event" : nil)
            card.detail = draft ? "Not saved yet. Confirm on your iPhone." : (events.isEmpty ? "Nothing scheduled." : nil)
            cap(&card, events.map { event in
                var time = event.string("start").flatMap(instant).map { when($0, now: now) }
                if event.bool("all_day") == true { time = time.map { "\($0), all day" } ?? "All day" }
                return Row(label: event.string("title", cut: 120) ?? "", value: time)
            }, to: 6)

        case "checklist":
            let items = json.objects("items").filter { $0.string("title") != nil }
            guard !items.isEmpty else { return false }
            card.title = json.string("title")
            let done = items.filter { $0.bool("done") == true }.count
            card.detail = "\(done) of \(items.count) done"
            cap(&card, items.map { Row(label: $0.string("title", cut: 120) ?? "", done: $0.bool("done") == true) }, to: 10)

        case "choices":
            guard let block = ChoicesBlock.parse(body) else { return false }
            card.title = block.prompt
            // Picking several needs a selection the Watch does not keep; those are answered on the iPhone.
            card.rows = block.options.map { Row(label: $0.label, send: block.multi ? nil : $0.send) }
            if block.multi { card.note = "Choose several on your iPhone." }

        case "chart":
            let unit = json.object("y")?.string("unit", cut: 16)
            let series: [(name: String?, points: [(x: String, y: Double)])] = json.objects("series").prefix(4).map { one in
                let points: [(x: String, y: Double)] = one.array("points").compactMap { point in
                    guard let pair = point as? [Any], pair.count == 2, let y = JSON.number(pair[1]) else { return nil }
                    if let text = pair[0] as? String { return (instant(text).map { when($0, now: now) } ?? text, y) }
                    if let x = JSON.number(pair[0]) { return (number(x), y) }
                    return nil
                }
                return (one.string("name", cut: 40), points)
            }.filter { !$0.points.isEmpty }
            guard !series.isEmpty else { return false }
            card.title = json.string("title")
            card.detail = json.object("y")?.string("label", cut: 40)
            func figure(_ y: Double) -> String { [number(y), unit].compactMap { $0 }.joined(separator: " ") }
            if series.count == 1 {
                let points = series[0].points
                card.rows = points.suffix(5).map { Row(label: $0.x, value: figure($0.y)) }
                if points.count > 5 { card.note = "Latest 5 of \(points.count). The chart is on your iPhone." }
            } else {
                card.rows = series.enumerated().map { index, one in
                    Row(label: one.name ?? "Series \(index + 1)", value: one.points.last.map { figure($0.y) })
                }
                card.note = "Latest values. The chart is on your iPhone."
            }

        case "map":
            let pins = json.objects("pins").filter { $0.string("title") != nil }
            let routes = json.array("routes").count
            guard !pins.isEmpty || routes > 0 else { return false }
            if routes > 0 { card.detail = routes == 1 ? "Route" : "\(routes) routes" }
            cap(&card, pins.map { Row(label: $0.string("title") ?? "", value: $0.string("subtitle")) }, to: 6)
            card.note = card.note ?? "The map is on your iPhone."

        case "health":
            guard let block = HealthBlock.parse(body) else { return false }
            let rows: [Row] = block.metrics.compactMap { metric in
                guard let value = metric.headline, let name = healthNames[metric.key] else { return nil }
                let unit = metric.key == .steps ? nil : metric.key.unit
                return Row(label: name, value: [number(value, digits: metric.key.decimals), unit].compactMap { $0 }.joined(separator: " "))
            }
            guard !rows.isEmpty else { return false }
            let rings = [("Move", block.rings?.move), ("Exercise", block.rings?.exercise), ("Stand", block.rings?.stand)]
                .compactMap { name, ring in
                    ring.map { Row(label: name, value: "\(number($0.value, digits: 0)) / \(number($0.goal, digits: 0))") }
                }
            card.rows = rings + rows

        case "track":
            guard let id = json.string("id", cut: 64) else { return false }
            let flight = json.string("kind") == "flight"
            card.icon = flight ? "airplane" : "shippingbox"
            card.title = json.string("carrier", cut: 40) ?? (flight ? "Flight" : "Parcel")
            card.value = words(json.string("status") ?? "unknown")
            let route = [json.string("from"), json.string("to")].compactMap { $0 }
            card.detail = route.isEmpty ? nil : route.joined(separator: " → ")
            var rows: [Row] = []
            if let eta = json.string("eta").flatMap(instant) { rows.append(Row(label: "Expected", value: when(eta, now: now))) }
            let events = json.objects("events").filter { $0.string("text") != nil }
            let newest = events.max { ($0.string("time").flatMap(instant)?.date ?? .distantPast) < ($1.string("time").flatMap(instant)?.date ?? .distantPast) }
            if let newest, let text = newest.string("text", cut: 200) {
                rows.append(Row(label: text, value: newest.string("time").flatMap(instant).map { when($0, now: now) }))
            }
            card.rows = rows
            card.note = id

        case "home":
            let accessories = json.objects("accessories").filter { $0.string("name") != nil }
            let scenes = json.array("scenes").compactMap { $0 as? String }
            guard !accessories.isEmpty || !scenes.isEmpty else { return false }
            card.title = json.string("room", cut: 60) ?? json.string("home", cut: 60)
            cap(&card, accessories.map { Row(label: $0.string("name", cut: 60) ?? "", value: homeState($0)) }, to: 8)
            if accessories.isEmpty { card.detail = scenes.prefix(4).joined(separator: ", ") }
            card.note = card.note ?? "Controls are on your iPhone."

        case "document":
            guard let path = json.string("path", cut: 400) else { return false }
            card.title = json.string("title", cut: 120) ?? stem(path)
            card.detail = json.string("preview", cut: 160)
            if let words = json.number("words") { card.note = words == 1 ? "1 word" : "\(number(words, digits: 0)) words" }

        case "spreadsheet":
            guard let path = json.string("path", cut: 400) else { return false }
            card.title = json.string("title", cut: 120) ?? stem(path)
            let sheets = json.number("sheets").map { $0 == 1 ? "1 sheet" : "\(number($0, digits: 0)) sheets" }
            let parts = [sheets, json.string("sheet", cut: 31)].compactMap { $0 }
            card.detail = parts.isEmpty ? nil : parts.joined(separator: " · ")

        case "image-project":
            guard let title = json.string("title", cut: 120) else { return false }
            card.title = title
            if let width = json.number("width"), let height = json.number("height") {
                if let width = count(width), let height = count(height) { card.detail = "\(width) × \(height)" }
            }

        case "slide-project":
            guard let title = json.string("title", cut: 120) else { return false }
            card.title = title
            if let slides = json.number("slides").flatMap(count) { card.detail = slides == 1 ? "1 slide" : "\(slides) slides" }

        case "countdown":
            guard let title = json.string("title"), let target = json.string("target").flatMap(instant) else { return false }
            card.icon = json.string("kind") == "timer" ? "timer" : "calendar.badge.clock"
            card.title = title
            card.target = target.date
            card.detail = when(target, now: now)
            card.note = json.string("note", cut: 120)

        case "contact":
            guard let name = json.string("name") else { return false }
            let person = json.string("kind") == "person"
            card.icon = person ? "person.crop.circle" : "mappin.and.ellipse"
            card.label = person ? "Contact" : "Place"
            card.title = name
            card.detail = json.string("subtitle")
            card.rows = [("Phone", "phone"), ("Email", "email"), ("Address", "address"), ("Hours", "hours")].compactMap { label, key in
                json.string(key, cut: 200).map { Row(label: label, value: $0) }
            }

        case "table":
            guard let block = TableBlock.parse(body) else { return false }
            card.title = block.title
            card.detail = block.columns.filter { !$0.isEmpty }.joined(separator: " · ")
            cap(&card, block.rows.map { row in
                let rest = row.dropFirst().filter { !$0.isEmpty }
                return Row(label: row.first.flatMap { $0.isEmpty ? nil : $0 } ?? "—", value: rest.isEmpty ? nil : rest.joined(separator: " · "))
            }, to: 8)

        case "recipe":
            guard let title = json.string("title") else { return false }
            card.title = title
            let facts = [json.string("servings", cut: 40), json.string("time", cut: 40)].compactMap { $0 }
            card.detail = facts.isEmpty ? nil : facts.joined(separator: " · ")
            let ingredients = strings(json.array("ingredients"), cut: 120)
            let steps = strings(json.array("steps"), cut: 240)
            card.rows = ingredients.prefix(12).map { Row(label: $0, done: false) }
                + steps.prefix(10).enumerated().map { Row(label: "\($0 + 1). \($1)") }
            if ingredients.count > 12 || steps.count > 10 { card.note = "The whole recipe is on your iPhone." }

        case "clock":
            let places: [Row] = json.objects("places").prefix(6).compactMap { place in
                let name = place.string("tz", cut: 64)
                if place.has("tz"), name.flatMap(TimeZone.init(identifier:)) == nil { return nil }
                let zone = name ?? TimeZone.current.identifier
                let city = zone.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") }
                return Row(label: place.string("label", cut: 40) ?? city ?? zone, zone: zone)
            }
            guard !places.isEmpty else { return false }
            card.title = json.string("title")
            card.rows = places

        case "artifact":
            guard let title = json.string("title") else { return false }
            card.title = title
            card.detail = json.string("description", cut: 200)
            card.note = "Open it on your iPhone."

        case "checkout":
            guard let block = CheckoutBlock.parse(body) else { return false }
            card.title = block.title ?? "Ready to pay"
            card.detail = "\u{2066}\(block.host)\u{2069}" // left-to-right on a right-to-left watch too
            card.note = "Pay on your iPhone."

        case "receipt":
            guard let block = ReceiptBlock.parse(body) else { return false }
            let totals = ReceiptMath.totals(block)
            func money(_ minor: Int64) -> String { ReceiptCardModel.moneyText(minor, block: block) }
            card.title = block.title
            card.value = money(totals.total)
            card.detail = block.split > 1 ? "\(money(totals.each)) each for \(block.split)" : nil
            var rows = block.items.prefix(6).map { item in
                Row(label: ReceiptCardModel.qtyText(item.qtyMilli).map { "\(item.name) × \($0)" } ?? item.name, value: money(item.line))
            }
            if block.items.count > 6 { rows.append(Row(label: "\(block.items.count - 6) more items")) }
            if !block.taxIncluded, totals.tax > 0 { rows.append(Row(label: "Tax", value: money(totals.tax))) }
            if totals.tip > 0 { rows.append(Row(label: "Tip", value: money(totals.tip))) }
            card.rows = rows

        case "score":
            guard let home = json.object("home"), let away = json.object("away"),
                  let homeName = home.string("abbr", cut: 6) ?? home.string("name", cut: 24),
                  let awayName = away.string("abbr", cut: 6) ?? away.string("name", cut: 24) else { return false }
            card.title = json.string("league", cut: 40)
            if let homeScore = home.number("score"), let awayScore = away.number("score") {
                card.value = "\(homeName) \(number(homeScore)) – \(number(awayScore)) \(awayName)"
            } else {
                card.value = "\(homeName) vs \(awayName)"
            }
            let status = json.string("status") ?? "unknown"
            var parts = status == "unknown" ? [] : [words(status)]
            if let clock = json.string("clock", cut: 16) { parts.append(clock) }
            if status == "scheduled", let start = json.string("start").flatMap(instant) { parts.append(when(start, now: now)) }
            card.detail = parts.isEmpty ? nil : parts.joined(separator: " · ")
            card.note = json.string("venue")

        case "stock":
            guard let symbol = json.string("symbol", cut: 12), let price = json.number("price") else { return false }
            let code = json.string("currency", cut: 3)
            card.title = symbol
            card.value = money(price, code)
            let change = json.number("change")
            let percent = json.number("change_percent")
            if let direction = change ?? percent {
                card.icon = direction < 0 ? "chart.line.downtrend.xyaxis" : "chart.line.uptrend.xyaxis"
            }
            let parts = [change.map { signed($0) }, percent.map { "\(signed($0))%" }].compactMap { $0 }
            card.detail = parts.isEmpty ? nil : parts.joined(separator: " · ")
            card.rows = json.objects("stats").prefix(4).compactMap { stat in
                guard let label = stat.string("label", cut: 24), let value = stat.string("value", cut: 24) else { return nil }
                return Row(label: label, value: value)
            }
            card.note = json.string("name", cut: 60)

        case "trip":
            var rows: [Row] = []
            for day in json.objects("days").prefix(14) {
                let date = day.string("date").flatMap(instant).map { $0.date.formatted(.dateTime.month(.abbreviated).day()) }
                for item in day.objects("items") {
                    guard let title = item.string("title") else { continue }
                    let moment = [date ?? day.string("label", cut: 40), item.string("time", cut: 5)].compactMap { $0 }
                    rows.append(Row(label: title, value: moment.isEmpty ? nil : moment.joined(separator: " · ")))
                }
            }
            guard !rows.isEmpty else { return false }
            card.title = json.string("title")
            cap(&card, rows, to: 8)

        case "sense":
            var rows: [Row] = []
            for (key, label) in [("activity", "Activity"), ("motion", "Motion"), ("orientation", "Position"), ("proximity", "Proximity")] {
                if let value = json.string(key, cut: 40) { rows.append(Row(label: label, value: words(value))) }
            }
            if let heading = json.number("heading_deg") { rows.append(Row(label: "Heading", value: "\(number(heading, digits: 0))°")) }
            if let pressure = json.number("pressure_hpa") { rows.append(Row(label: "Pressure", value: "\(number(pressure)) hPa")) }
            if let altitude = json.number("altitude_m") { rows.append(Row(label: "Altitude", value: "\(number(altitude, digits: 0)) m")) }
            if let light = json.number("light_lux") { rows.append(Row(label: "Light", value: "\(number(light, digits: 0)) lux")) }
            guard !rows.isEmpty else { return false }
            card.detail = json.string("time").flatMap(instant).map { when($0, now: now) }
            card.rows = rows

        default:
            return false
        }
        return true
    }

    // MARK: Parts

    private static let healthNames: [HealthMetricKey: String] = [
        .steps: "Steps", .activeEnergy: "Active energy", .exerciseMinutes: "Exercise", .sleepHours: "Sleep",
        .restingHeartRate: "Resting heart rate", .heartRate: "Heart rate", .hrv: "Heart rate variability",
        .weight: "Weight"
    ]

    private static func weatherIcon(_ condition: String, isDay: Bool) -> String {
        switch condition {
        case "clear", "mostly_clear": isDay ? "sun.max" : "moon.stars"
        case "partly_cloudy": isDay ? "cloud.sun" : "cloud.moon"
        case "cloudy": "cloud"
        case "fog": "cloud.fog"
        case "drizzle": "cloud.drizzle"
        case "rain": "cloud.rain"
        case "heavy_rain": "cloud.heavyrain"
        case "sleet": "cloud.sleet"
        case "snow": "cloud.snow"
        case "hail": "cloud.hail"
        case "thunderstorm": "cloud.bolt.rain"
        case "windy": "wind"
        default: "cloud.sun"
        }
    }

    private static func homeState(_ accessory: JSON) -> String? {
        guard accessory.bool("reachable") == true else { return "No response" }
        if let lock = accessory.string("lock") { return words(lock) }
        if accessory.bool("power") == false { return "Off" }
        if let brightness = accessory.number("brightness") { return "On · \(number(brightness, digits: 0))%" }
        if accessory.bool("power") == true { return "On" }
        if let current = accessory.number("current_temp_c") {
            let target = accessory.number("target_temp_c").map { " → \(temperature($0))" } ?? ""
            return temperature(current) + target
        }
        return accessory.number("target_temp_c").map(temperature)
    }

    /// Keeps the first `limit` rows and says how many were left out.
    private static func cap(_ card: inout Card, _ rows: [Row], to limit: Int) {
        card.rows = Array(rows.prefix(limit))
        if rows.count > limit { card.note = "\(rows.count - limit) more on your iPhone." }
    }

    private static func strings(_ values: [Any], cut: Int) -> [String] {
        values.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.count > cut ? String($0.prefix(cut - 1)) + "…" : $0 }
    }

    /// A whole count from card text, or nil when it is not one. Never traps on a huge number.
    private static func count(_ value: Double) -> Int? {
        value == value.rounded(.down) && (0...1_000_000).contains(value) ? Int(value) : nil
    }

    private static func stem(_ path: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return name.split(separator: ".").count > 1 ? name.split(separator: ".").dropLast().joined(separator: ".") : name
    }

    /// `in_transit` → "In transit".
    static func words(_ value: String) -> String {
        let text = value.replacingOccurrences(of: "_", with: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func number(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)))
    }

    private static func signed(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).sign(strategy: .always(includingZero: false)))
    }

    private static func money(_ value: Double, _ code: String?) -> String {
        guard let code, code.count == 3 else { return value.formatted(.number.precision(.fractionLength(2))) }
        return value.formatted(.currency(code: code))
    }

    /// In the unit of the phone's region, without the letter: "18°".
    static func temperature(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    struct Instant { var date: Date; var dateOnly: Bool }

    private static let instantFormats = [
        "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd'T'HH:mmXXXXX",
        "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"
    ]

    /// A day (`YYYY-MM-DD`, local midnight) or a date-time, as the card contracts write them.
    static func instant(_ text: String) -> Instant? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.isLenient = false
        if text.count == 10 {
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: text).map { Instant(date: $0, dateOnly: true) }
        }
        for format in instantFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return Instant(date: date, dateOnly: false) }
        }
        return nil
    }

    /// Short and absolute: the time alone today, otherwise the day too.
    static func when(_ instant: Instant, now: Date) -> String {
        if instant.dateOnly { return instant.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
        if Calendar.current.isDate(instant.date, inSameDayAs: now) { return instant.date.formatted(.dateTime.hour().minute()) }
        return instant.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

/// A JSON object read without coercion: a string is never a number, a boolean is never a number.
private struct JSON {
    let values: [String: Any]
    init(_ values: [String: Any]) { self.values = values }

    func has(_ key: String) -> Bool { values[key] != nil && !(values[key] is NSNull) }

    /// Trimmed and cut; nil when missing, not a string, or blank.
    func string(_ key: String, cut: Int = 80) -> String? {
        guard let text = (values[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return String(text.prefix(cut))
    }

    func number(_ key: String) -> Double? { values[key].flatMap(Self.number) }

    static func number(_ value: Any) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue.isFinite ? number.doubleValue : nil
    }

    func bool(_ key: String) -> Bool? {
        guard let number = values[key] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    func array(_ key: String) -> [Any] { values[key] as? [Any] ?? [] }
    func object(_ key: String) -> JSON? { (values[key] as? [String: Any]).map(JSON.init) }
    func objects(_ key: String) -> [JSON] { array(key).compactMap { ($0 as? [String: Any]).map(JSON.init) } }
}
