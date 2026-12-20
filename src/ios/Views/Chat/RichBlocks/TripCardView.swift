import SwiftUI
import UIKit

/// Inline ```trip card. Contract: src/shared/blocks/trip/README.md.
final class TripAttachment: HostedCardAttachment {
    let block: TripBlock

    init(block: TripBlock) {
        self.block = block
        super.init(language: TripBlockRenderer.language, cardHeight: TripCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let block = block
        let actions = cardActions()
        return AnyView(TripCardView(block: block) { [weak container] in
            container?.presentFullScreen(TripFullScreenView(block: block, actions: actions))
        })
    }
}

enum TripBlockRenderer: RichBlockRenderer {
    static let language = TripBlock.language
    static let maxBytes = TripBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        TripBlock.parse(body).map(TripAttachment.init(block:))
    }
}

/// Display logic of the trip card, kept free of views so it can be tested (Android: TripCardModel).
enum TripCardModel {
    static let headerHeight: CGFloat = 44, dayHeight: CGFloat = 22, rowHeight: CGFloat = 26, maxRows = 3

    /// The first day on or after `today` (both `YYYY-MM-DD`), else the first day (contract "Shown day").
    static func shownDay(_ dates: [String], today: String) -> Int { dates.firstIndex { $0 >= today } ?? 0 }

    static func today(timeZone: TimeZone = .current) -> String { CalendarBlockDates.day(Date(), timeZone: timeZone) }

    /// Inline rows: as many as the longest day has items, at most 3 (so the height never depends on today).
    static func rows(_ block: TripBlock) -> Int { min(maxRows, block.days.map(\.items.count).max() ?? 0) }

    /// 12 vertical padding + header + day line + rows, plus the 28 "See full itinerary" footer.
    static func cardHeight(for block: TripBlock) -> CGFloat {
        12 + headerHeight + dayHeight + rowHeight * CGFloat(rows(block)) + 28
    }

    /// A `YYYY-MM-DD` day shown as a date (never shifted between zones).
    static func dateText(_ day: String) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return day }
        return TrackCardModel.timeText(.day(year: p[0], month: p[1], day: p[2]))
    }

    static func dateRange(_ block: TripBlock) -> String {
        let first = block.days.first!.date, last = block.days.last!.date
        return first == last ? dateText(first) : "\(dateText(first)) – \(dateText(last))"
    }

    static func dayTitle(_ day: TripDay) -> String { [dateText(day.date), day.label].compactMap { $0 }.joined(separator: " · ") }

    static func symbol(_ kind: TripKind) -> String {
        switch kind {
        case .flight: return "airplane"
        case .train: return "tram.fill"
        case .bus: return "bus.fill"
        case .car: return "car.fill"
        case .hotel: return "bed.double.fill"
        case .food: return "fork.knife"
        case .activity: return "figure.hiking"
        case .event: return "ticket.fill"
        case .note: return "note.text"
        }
    }
}

struct TripCardView: View {
    let block: TripBlock
    let onOpen: () -> Void

    var body: some View {
        let shown = block.days[TripCardModel.shownDay(block.days.map(\.date), today: TripCardModel.today())]
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "suitcase.rolling.fill").foregroundStyle(SenkoColor.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(block.title ?? AppLocalized("Trip")).senkoType(.body, emphasis: true).lineLimit(1)
                    Text(verbatim: "\(TripCardModel.dateRange(block)) · \(AppLocalized("Days: \(block.days.count) · Plans: \(block.itemCount)"))")
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: TripCardModel.headerHeight)
            Text(TripCardModel.dayTitle(shown)).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ember).lineLimit(1)
                .frame(height: TripCardModel.dayHeight)
            ForEach(Array(shown.items.prefix(TripCardModel.rows(block)).enumerated()), id: \.offset) { _, item in
                HStack(spacing: 6) {
                    Text(item.time ?? "").senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.secondary).frame(width: 44, alignment: .leading)
                    SenkoRowGlyph(TripCardModel.symbol(item.kind), size: SenkoIconSize.small, width: .control).foregroundStyle(SenkoColor.secondary)
                    Text(item.title).senkoType(.footnote).lineLimit(1)
                }
                .frame(height: TripCardModel.rowHeight)
            }
            Spacer(minLength: 0)
            Text(AppLocalized("See full itinerary")).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ember).frame(height: 28)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(AppLocalized("Open itinerary"))
    }
}

struct TripFullScreenView: View {
    let block: TripBlock
    @ObservedObject var actions: RichCardActions
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            RichCardDetailList {
                // The trip at a glance: its dates large, over its name.
                Section {
                    VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                        Text(TripCardModel.dateRange(block)).senkoType(.title, emphasis: true)
                        if let title = block.title { Text(title).senkoType(.footnote).foregroundStyle(SenkoColor.secondary) }
                    }
                    .padding(.vertical, SenkoSpace.s8)
                    .accessibilityElement(children: .combine)
                    if actions.lastError != nil { CardErrorLine(text: actions.lastError) }
                }
                ForEach(Array(block.days.enumerated()), id: \.offset) { _, day in
                    Section(TripCardModel.dayTitle(day)) {
                        ForEach(Array(day.items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .top, spacing: 10) {
                                SenkoRowGlyph(TripCardModel.symbol(item.kind), width: .large).foregroundStyle(SenkoColor.secondary).padding(.top, 2)
                                VStack(alignment: .leading, spacing: 2) {
                                    if let range = item.timeRange { Text(range).senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.secondary) }
                                    Text(item.title).senkoType(.body, emphasis: true)
                                    if let detail = item.detail { Text(detail).senkoType(.footnote) }
                                    if let address = item.address { Text(address).senkoType(.footnote).foregroundStyle(SenkoColor.secondary) }
                                    if item.mapsURL != nil || item.url != nil {
                                        // Side by side; stacked at the accessibility sizes so both stay whole.
                                        let layout = typeSize.isAccessibilitySize
                                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: SenkoSpace.s6))
                                            : AnyLayout(HStackLayout(spacing: SenkoSpace.s12))
                                        layout {
                                            if let maps = item.mapsURL {
                                                // direction: absolute (road-sign/Maps directions glyph, same in RTL locales)
                                                Button { open(maps) } label: { Label(AppLocalized("Directions"), systemImage: "arrow.triangle.turn.up.right.diamond") }
                                            }
                                            if let url = item.url {
                                                Button { open(url) } label: { Label(AppLocalized("Link"), systemImage: "safari") }
                                            }
                                        }
                                        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                                        .padding(.top, 2)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .senkoNavigationTitle(Text(block.title ?? AppLocalized("Trip")))
            .richCardDetailBar()
        }
    }

    /// The chat presents links behind this sheet, so close it first; a failure then shows on the next open.
    private func open(_ url: URL) {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            _ = await actions.open(url)
        }
    }
}
