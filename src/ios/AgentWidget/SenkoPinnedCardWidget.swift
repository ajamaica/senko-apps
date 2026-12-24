import SwiftUI
import WidgetKit

private struct SenkoPinnedCardEntry: TimelineEntry {
    let date: Date
    let card: SenkoPinnedCard?
}

private struct SenkoPinnedCardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SenkoPinnedCardEntry { .init(date: .now, card: Self.sample) }
    func snapshot(for configuration: SenkoPinnedCardConfigurationIntent, in context: Context) async -> SenkoPinnedCardEntry {
        context.isPreview ? placeholder(in: context) : entry(for: configuration)
    }
    func timeline(for configuration: SenkoPinnedCardConfigurationIntent, in context: Context) async -> Timeline<SenkoPinnedCardEntry> {
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }

    /// The chosen card while it is still pinned, else the card pinned last.
    private func entry(for configuration: SenkoPinnedCardConfigurationIntent) -> SenkoPinnedCardEntry {
        let cards = SenkoPinnedCardStore.cards()
        let chosen = configuration.card.flatMap { picked in cards.first { $0.id == picked.id } }
        return .init(date: .now, card: chosen ?? cards.first)
    }

    private static let sample = SenkoPinnedCard(
        id: "sample", language: "weather", title: "Lisbon", symbol: "cloud.sun.fill", headline: "21°", caption: "Partly cloudy",
        rows: [.init(label: "Sat", value: "23° / 15°"), .init(label: "Sun", value: "22° / 14°"), .init(label: "Mon", value: "19° / 13°")],
        asOf: nil, sessionId: nil, pinnedAt: .now)
}

struct SenkoPinnedCardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: SenkoPinnedCardStore.kind, intent: SenkoPinnedCardConfigurationIntent.self,
                               provider: SenkoPinnedCardProvider()) { entry in
            SenkoWidgetFamilyReader { family in
                SenkoPinnedCardFace(card: entry.card, family: family)
                    .widgetURL(entry.card?.link ?? URL(string: "senko://cards"))
            }
        }
        .configurationDisplayName("Pinned Card")
        .description("Shows a card you pinned from a Senko chat.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// A pinned card as a widget draws it: what the card is about on top, its one large line at the bottom, and its rows
/// beside (medium) or below (large) that line.
struct SenkoPinnedCardFace: View {
    let card: SenkoPinnedCard?
    let family: WidgetFamily
    @Environment(\.colorScheme) private var scheme
    private var palette: SenkoWidgetPalette { .init(scheme) }

    var body: some View {
        Group {
            if let card {
                switch family {
                case .systemSmall: small(card)
                case .systemMedium: medium(card)
                default: large(card)
                }
            } else {
                empty
            }
        }
        .foregroundStyle(palette.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(palette.paper, for: .widget)
    }

    // MARK: Families

    /// The caption gives way before the date does: a price or a score is only as good as its time.
    private func small(_ card: SenkoPinnedCard) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(card)
            Spacer(minLength: 8)
            ViewThatFits(in: .vertical) {
                lead(card, detail: true, stamp: true)
                lead(card, detail: card.asOf == nil, stamp: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func medium(_ card: SenkoPinnedCard) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                header(card)
                Spacer(minLength: 8)
                lead(card, detail: true, stamp: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if !card.rows.isEmpty {
                SenkoWidgetRule(color: palette.rule, vertical: true)
                rows(card, limit: 4, cap: 40).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func large(_ card: SenkoPinnedCard) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                header(card)
                lead(card, detail: true, stamp: false)
            }
            .accessibilityElement(children: .combine)
            if !card.rows.isEmpty {
                SenkoWidgetRule(color: palette.rule).padding(.top, 14)
                rows(card, limit: card.asOf == nil ? 7 : 6, cap: 44)
            }
            Spacer(minLength: 0)
            if let asOf = card.asOf { stamp(asOf).padding(.top, 6) }
        }
    }

    // MARK: Pieces

    /// The card's symbol and title. A card whose large line is its title (a recipe) shows the symbol alone.
    private func header(_ card: SenkoPinnedCard) -> some View {
        HStack(spacing: 6) {
            Image(systemName: card.symbol).font(.system(.footnote, weight: .semibold)).foregroundStyle(palette.ember).widgetAccentable()
            if card.title != card.headline {
                Text(card.title).font(.system(.footnote, weight: .semibold)).foregroundStyle(palette.muted).lineLimit(1)
            }
        }
    }

    /// The large line, its caption and the date the data was checked.
    private func lead(_ card: SenkoPinnedCard, detail: Bool, stamp showsStamp: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            headline(card)
            if detail, let caption = card.caption ?? fallbackCaption(card) {
                Text(caption).font(.system(.footnote, weight: .medium)).lineLimit(family == .systemSmall ? 1 : 2)
            }
            if showsStamp, let asOf = card.asOf { stamp(asOf).padding(.top, 2) }
        }
    }

    /// A figure (a temperature, a price, a count) is set large; a line of words is set as a heading and may wrap.
    @ViewBuilder private func headline(_ card: SenkoPinnedCard) -> some View {
        if Self.isFigure(card.headline) {
            Text(card.headline)
                .font(.system(size: family == .systemLarge ? 52 : family == .systemMedium ? 42 : 38, weight: .semibold))
                .tracking(-0.6).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        } else {
            Text(card.headline)
                .font(.system(family == .systemSmall ? .headline : .title3, weight: .semibold))
                .lineLimit(family == .systemLarge ? 2 : 3).minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The small widget has no rows: a card without a caption (a checklist) shows its first row there instead.
    private func fallbackCaption(_ card: SenkoPinnedCard) -> String? {
        family == .systemSmall ? card.rows.first?.label : nil
    }

    private func stamp(_ asOf: Date) -> some View {
        Text("As of \(Self.stampText(asOf))").font(.caption2).foregroundStyle(palette.muted).lineLimit(1).minimumScaleFactor(0.8)
    }

    /// Ruled rows: a label and its value, or a label alone (a checklist item, an ingredient). The rows share the height
    /// they are given, up to `cap` each, so a medium widget's rows end level with its large line.
    private func rows(_ card: SenkoPinnedCard, limit: Int, cap: CGFloat) -> some View {
        let shown = Array(card.rows.prefix(limit).enumerated())
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown, id: \.offset) { index, row in
                if index > 0 { SenkoWidgetRule(color: palette.rule) }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.label).foregroundStyle(row.value.isEmpty ? palette.ink : palette.muted).lineLimit(1)
                    if !row.value.isEmpty {
                        Spacer(minLength: 0)
                        Text(row.value).fontWeight(.medium).monospacedDigit().lineLimit(1).layoutPriority(1)
                    }
                }
                .font(family == .systemLarge ? .subheadline : .footnote)
                .frame(maxWidth: .infinity, maxHeight: cap, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 0) {
            SenkoWidgetHeader(title: "Pinned Card")
            Spacer(minLength: 8)
            Image(systemName: "pin").font(.title3).foregroundStyle(palette.ember).widgetAccentable().padding(.bottom, 6)
                .accessibilityHidden(true)
            Text("Pin a card from a Senko chat to see it here.").font(.footnote).foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Rules

    /// A short line with a digit in it: "21°", "$187.42", "2 of 5".
    static func isFigure(_ headline: String) -> Bool {
        headline.count <= 9 && headline.contains(where: \.isNumber)
    }

    /// Today's time alone; an older check carries its day.
    static func stampText(_ date: Date, calendar: Calendar = .current) -> String {
        calendar.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
