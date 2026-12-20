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
            SenkoPinnedCardWidgetView(entry: entry)
        }
        .configurationDisplayName("Pinned Card")
        .description("Shows a card you pinned from a Senko chat.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct SenkoPinnedCardWidgetView: View {
    let entry: SenkoPinnedCardEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    private var ember: Color { scheme == .dark ? Color(red: 1, green: 0.67, blue: 0.49) : Color(red: 0.70, green: 0.25, blue: 0.10) }
    private var paper: Color { scheme == .dark ? Color(red: 0.13, green: 0.12, blue: 0.10) : Color(red: 0.97, green: 0.95, blue: 0.91) }

    var body: some View {
        Group {
            if let card = entry.card {
                switch family {
                case .systemSmall: summary(card)
                case .systemMedium:
                    HStack(alignment: .top, spacing: 16) {
                        summary(card).frame(maxWidth: .infinity, alignment: .leading)
                        if !card.rows.isEmpty { rows(card, limit: 4).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                default:
                    VStack(alignment: .leading, spacing: 14) {
                        summary(card)
                        if !card.rows.isEmpty {
                            Divider()
                            rows(card, limit: 8)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(paper, for: .widget)
        .widgetURL(entry.card?.link ?? URL(string: "senko://cards"))
    }

    private func summary(_ card: SenkoPinnedCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: card.symbol).font(.subheadline).foregroundStyle(ember).widgetAccentable()
                Text(card.title).font(.system(.subheadline, weight: .medium)).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(card.headline).font(.system(family == .systemSmall ? .title : .largeTitle, design: .rounded, weight: .semibold))
                .monospacedDigit().lineLimit(2).minimumScaleFactor(0.5)
            if let caption = card.caption {
                Text(caption).font(.footnote).foregroundStyle(.secondary).lineLimit(family == .systemSmall ? 1 : 2)
            }
            if let asOf = card.asOf {
                Text("As of \(asOf.formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func rows(_ card: SenkoPinnedCard, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(card.rows.prefix(limit).enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.label).font(.footnote).foregroundStyle(row.value.isEmpty ? .primary : .secondary).lineLimit(1)
                    if !row.value.isEmpty {
                        Spacer(minLength: 0)
                        Text(row.value).font(.footnote).monospacedDigit().lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image("SenkoMark").resizable().scaledToFit().frame(width: 26, height: 26).widgetAccentable()
                Text("Pinned Card").font(.system(.headline, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text("Pin a card from a Senko chat to see it here.").font(.subheadline).foregroundStyle(.secondary)
                .frame(maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
