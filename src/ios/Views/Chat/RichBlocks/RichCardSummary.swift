import Foundation

/// A card as lines of text: what its widget shows and what Share and Copy send. Built from the card's fence language
/// and body with the same display rules the card draws with.
struct RichCardSummary: Equatable {
    /// What the card is about (a city, a ticker, a game): one pin per subject, replaced when the card is refreshed.
    var subject: String
    var title: String
    var symbol: String
    var headline: String
    var caption: String?
    var rows: [SenkoPinnedCard.Row] = []
    var asOf: Date?

    /// The card's pin, as the widget stores it.
    func pinned(language: String, sessionId: String?, at date: Date = .now) -> SenkoPinnedCard {
        SenkoPinnedCard(id: SenkoPinnedCard.identifier(language: language, subject: subject), language: language, title: title,
                        symbol: symbol, headline: headline, caption: caption, rows: Array(rows.prefix(8)), asOf: asOf,
                        sessionId: sessionId, pinnedAt: date)
    }

    /// The card as plain text: title, headline, caption, then a line per row.
    var text: String {
        var lines = [title]
        if headline != title { lines.append(headline) }
        if let caption { lines.append(caption) }
        lines += rows.map { $0.value.isEmpty ? $0.label : "\($0.label): \($0.value)" }
        if let asOf { lines.append(AppLocalized("As of \(TrackCardModel.instantText(asOf))")) }
        return lines.joined(separator: "\n")
    }

    /// nil for a language with no summary (a map, a document) or a body that is not a valid block.
    static func make(language: String, body: String, now: Date = .now) -> RichCardSummary? {
        switch language {
        case WeatherBlockRenderer.language: return WeatherBlock.parse(body).flatMap(weather)
        case StockBlockRenderer.language: return StockBlock.parse(body).map(stock)
        case ScoreBlockRenderer.language: return ScoreBlock.parse(body).map(score)
        case TrackBlockRenderer.language: return TrackBlock.parse(body).map(track)
        case AgendaBlockRenderer.language: return AgendaBlock.parse(body).flatMap { agenda($0, now: now) }
        case ChecklistBlockRenderer.language: return ChecklistBlock.parse(body).map { checklist($0, body: body) }
        case HealthBlockRenderer.language: return HealthBlock.parse(body).flatMap(health)
        case HomeBlockRenderer.language: return HomeBlock.parse(body).map(home)
        case ReceiptBlockRenderer.language: return ReceiptBlock.parse(body).map(receipt)
        case CheckoutBlockRenderer.language: return CheckoutBlock.parse(body).map(checkout)
        case RecipeBlockRenderer.language: return RecipeBlock.parse(body).map(recipe)
        case SenseBlockRenderer.language: return SenseBlock.parse(body).flatMap(sense)
        case TableBlockRenderer.language: return TableBlock.parse(body).map(table)
        case ChartBlockRenderer.language: return ChartBlock.parse(body).flatMap(chart)
        case TripBlockRenderer.language: return TripBlock.parse(body).flatMap(trip)
        default: return nil
        }
    }

    private typealias Row = SenkoPinnedCard.Row

    private static func weather(_ block: WeatherBlock) -> RichCardSummary? {
        let name = block.location?.name ?? AppLocalized("My location")
        let days = block.daily.prefix(4).map {
            Row(label: WeatherFormat.dayLabel($0.date), value: "\(WeatherFormat.temperature($0.highC)) / \(WeatherFormat.temperature($0.lowC))")
        }
        if let current = block.current {
            return RichCardSummary(subject: name, title: name, symbol: current.condition.symbolName(isDay: current.isDay ?? true),
                                   headline: WeatherFormat.temperature(current.tempC), caption: current.condition.label, rows: days,
                                   asOf: current.time)
        }
        guard let today = block.daily.first, let first = days.first else { return nil }
        return RichCardSummary(subject: name, title: name, symbol: today.condition.symbolName(isDay: true), headline: first.value,
                               caption: today.condition.label, rows: Array(days.dropFirst()))
    }

    private static func stock(_ block: StockBlock) -> RichCardSummary {
        RichCardSummary(subject: block.symbol, title: block.symbol, symbol: StockCardModel.symbol(block.kind),
                        headline: StockCardModel.priceText(block), caption: StockCardModel.changeText(block),
                        rows: block.stats.map { Row(label: $0.label, value: $0.value) }, asOf: block.checkedAt)
    }

    private static func score(_ block: ScoreBlock) -> RichCardSummary {
        let game = "\(block.away.label) \(ScoreCardModel.cell(block.away.score)) – \(ScoreCardModel.cell(block.home.score)) \(block.home.label)"
        return RichCardSummary(subject: "\(block.away.name)|\(block.home.name)", title: block.league ?? "\(block.away.label) – \(block.home.label)",
                               symbol: ScoreCardModel.symbol(block.sport), headline: game, caption: ScoreCardModel.statusLabel(block),
                               rows: block.events.map { Row(label: [$0.time, $0.text].compactMap { $0 }.joined(separator: " "), value: "") },
                               asOf: block.checkedAt)
    }

    private static func track(_ block: TrackBlock) -> RichCardSummary {
        RichCardSummary(subject: block.id, title: block.carrier ?? block.id, symbol: block.kind == .flight ? "airplane" : "shippingbox.fill",
                        headline: TrackCardModel.label(block.status), caption: TrackCardModel.etaText(block) ?? block.route,
                        rows: block.events.map { Row(label: $0.text, value: TrackCardModel.instantText($0.time)) }, asOf: block.checkedAt)
    }

    /// The event that is on or comes next leads; the ones after it follow.
    private static func agenda(_ block: AgendaBlock, now: Date) -> RichCardSummary? {
        let events = block.events.sorted { $0.start < $1.start }
        let from = events.firstIndex { ($0.end ?? $0.start) >= now } ?? 0
        guard events.indices.contains(from) else { return nil }
        let heading = AgendaFormat.heading(block, now: now)
        return RichCardSummary(subject: block.title ?? "agenda", title: heading, symbol: "calendar", headline: events[from].title,
                               caption: AgendaFormat.timeText(events[from], showDay: true),
                               rows: events[(from + 1)...].map { Row(label: $0.title, value: AgendaFormat.timeText($0, showDay: AgendaFormat.spansDays(block))) })
    }

    /// Counts the ticks made on the card as well as the ones the block came with; the open items follow.
    private static func checklist(_ block: ChecklistBlock, body: String) -> RichCardSummary {
        let ticks = ChecklistTickStore.shared.overrides(forBody: body)
        let done = block.items.indices.map { ticks[$0] ?? block.items[$0].done }
        let open = block.items.indices.filter { !done[$0] }.map { block.items[$0] }
        let heading = ChecklistFormat.heading(block)
        return RichCardSummary(subject: heading, title: heading, symbol: "checklist",
                               headline: AppLocalized("\(done.filter { $0 }.count) of \(done.count)"),
                               rows: open.map { Row(label: $0.title, value: ChecklistFormat.dueText($0) ?? "") })
    }

    private static func health(_ block: HealthBlock) -> RichCardSummary? {
        guard let first = block.metrics.first else { return nil }
        return RichCardSummary(subject: "health", title: AppLocalized("Health"), symbol: "heart.fill", headline: HealthCardLayout.headline(first),
                               caption: first.key.title,
                               rows: block.metrics.dropFirst().map { Row(label: $0.key.title, value: HealthCardLayout.headline($0)) })
    }

    private static func home(_ block: HomeBlock) -> RichCardSummary {
        let place = [block.home, block.room].compactMap { $0 }.joined(separator: " · ")
        let title = place.isEmpty ? AppLocalized("Home") : place
        let rows = block.accessories.map { Row(label: $0.name, value: homeSummary($0)) }
        return RichCardSummary(subject: title, title: title, symbol: "house.fill", headline: rows.first?.label ?? title,
                               caption: rows.first?.value, rows: Array(rows.dropFirst()))
    }

    private static func receipt(_ block: ReceiptBlock) -> RichCardSummary {
        let title = block.title ?? AppLocalized("Receipt")
        return RichCardSummary(subject: title, title: title, symbol: "receipt",
                               headline: ReceiptCardModel.moneyText(ReceiptMath.totals(block).total, block: block), caption: AppLocalized("Total"),
                               rows: block.items.map { Row(label: $0.name, value: ReceiptCardModel.moneyText($0.line, block: block)) })
    }

    private static func checkout(_ block: CheckoutBlock) -> RichCardSummary {
        let title = CheckoutCardModel.heading(block)
        return RichCardSummary(subject: title, title: title, symbol: "bag", headline: block.host)
    }

    private static func recipe(_ block: RecipeBlock) -> RichCardSummary {
        RichCardSummary(subject: block.title, title: block.title, symbol: "fork.knife", headline: block.title, caption: block.meta,
                        rows: block.ingredients.map { Row(label: $0, value: "") })
    }

    private static func sense(_ block: SenseBlock) -> RichCardSummary? {
        let readings = block.readings
        guard let first = readings.first else { return nil }
        return RichCardSummary(subject: "sense", title: AppLocalized("Sensors"), symbol: "dot.radiowaves.left.and.right",
                               headline: SenseFormat.text(block, first), caption: first.title,
                               rows: readings.dropFirst().map { Row(label: $0.title, value: SenseFormat.text(block, $0)) }, asOf: block.time)
    }

    /// The highlighted row leads, else the first; each row reads as its first two cells.
    private static func table(_ block: TableBlock) -> RichCardSummary {
        let heading = TableCardModel.heading(block)
        let rows = block.rows.map { Row(label: $0.first ?? "", value: $0.count > 1 ? $0[1] : "") }
        let lead = block.highlight.flatMap { rows.indices.contains($0) ? $0 : nil } ?? 0
        guard rows.indices.contains(lead) else {
            return RichCardSummary(subject: heading, title: heading, symbol: "tablecells", headline: heading)
        }
        return RichCardSummary(subject: heading, title: heading, symbol: "tablecells", headline: rows[lead].label,
                               caption: rows[lead].value.isEmpty ? nil : rows[lead].value,
                               rows: rows.enumerated().filter { $0.offset != lead }.map(\.element))
    }

    /// The first series' latest value leads; the values before it follow, newest first.
    private static func chart(_ spec: ChartSpec) -> RichCardSummary? {
        let plot = ChartPlot(spec: spec)
        let cells = ChartDataTable.cells(plot: plot, xLabel: spec.xLabel).dropFirst().filter { $0.count > 1 }
        guard let last = cells.last else { return nil }
        let title = spec.title ?? AppLocalized("Chart")
        return RichCardSummary(subject: title, title: title, symbol: "chart.xyaxis.line", headline: last[1], caption: last[0],
                               rows: cells.dropLast().reversed().map { Row(label: $0[0], value: $0[1]) })
    }

    /// The day the card shows (today's, else the next, else the first) and its stops.
    private static func trip(_ block: TripBlock) -> RichCardSummary? {
        guard !block.days.isEmpty else { return nil }
        let day = block.days[TripCardModel.shownDay(block.days.map(\.date), today: TripCardModel.today())]
        let title = block.title ?? AppLocalized("Trip")
        return RichCardSummary(subject: title, title: title, symbol: "suitcase.fill", headline: TripCardModel.dayTitle(day),
                               caption: TripCardModel.dateRange(block),
                               rows: day.items.map { Row(label: $0.title, value: $0.timeRange ?? "") })
    }
}

/// Pins made from the app. Keeps the pinned ids in memory, so a card drawn in a chat costs one set lookup unless its
/// language has a pin.
enum RichCardPins {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: [String: String]?

    /// Pinned id to language.
    private static var pins: [String: String] {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let made = Dictionary(SenkoPinnedCardStore.cards().map { ($0.id, $0.language) }, uniquingKeysWith: { first, _ in first })
        cached = made
        return made
    }

    private static func forget() {
        lock.lock(); cached = nil; lock.unlock()
    }

    static func isPinned(language: String, summary: RichCardSummary) -> Bool {
        pins[SenkoPinnedCard.identifier(language: language, subject: summary.subject)] != nil
    }

    /// Pins the card, or takes its pin away. Returns whether it is pinned now.
    @discardableResult
    static func toggle(language: String, summary: RichCardSummary, sessionId: String?) -> Bool {
        let card = summary.pinned(language: language, sessionId: sessionId)
        let wasPinned = pins[card.id] != nil
        if wasPinned { SenkoPinnedCardStore.unpin(card.id) } else { SenkoPinnedCardStore.pin(card) }
        forget()
        return !wasPinned
    }

    /// A card was drawn in a chat: when the same card is pinned and this one carries newer data (it was refreshed), the
    /// widget gets it.
    static func noteDrawn(language: String, body: String, sessionId: String?) {
        guard pins.values.contains(language), let summary = RichCardSummary.make(language: language, body: body), summary.asOf != nil,
              isPinned(language: language, summary: summary) else { return }
        SenkoPinnedCardStore.refresh(summary.pinned(language: language, sessionId: sessionId))
    }
}
