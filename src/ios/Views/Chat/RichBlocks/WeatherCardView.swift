import SwiftUI
import UIKit
import WeatherKit

/// Inline card for ```weather fences. Contract: src/shared/blocks/weather/README.md.
final class WeatherAttachment: HostedCardAttachment {
    let block: WeatherBlock

    init(block: WeatherBlock) {
        self.block = block
        super.init(language: WeatherBlockRenderer.language, cardHeight: WeatherCardLayout.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let block = block
        let actions = cardActions()
        return AnyView(WeatherCardView(block: block, actions: actions) { [weak container] in
            container?.presentFullScreen(WeatherFullScreenView(block: block, actions: actions))
        })
    }
}

enum WeatherBlockRenderer: RichBlockRenderer {
    static let language = "weather"
    static let maxBytes = WeatherBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        WeatherBlock.parse(body).map(WeatherAttachment.init(block:))
    }
}

private func locationTitle(_ block: WeatherBlock) -> String {
    block.location?.name ?? AppLocalized("My location")
}

struct WeatherCardView: View {
    let block: WeatherBlock
    @ObservedObject var actions: RichCardActions
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            WeatherHeaderView(block: block, showStrip: true)
                .frame(height: WeatherCardLayout.bodyHeight(for: block))
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(AppLocalized("Opens the full forecast"))
            HStack(spacing: 8) {
                WeatherAttributionView().layoutPriority(1)
                CardErrorLine(text: actions.lastError).lineLimit(1)
                Spacer(minLength: 0)
                RichCardRefresh(prompt: block.refreshPrompt, actions: actions)
            }
            .padding(.horizontal, 10)
            .frame(height: WeatherCardLayout.footerHeight)
        }
        .chatRichCardSurface()
    }
}

/// Location, current conditions and (inline) the every-3-hours strip.
struct WeatherHeaderView: View {
    let block: WeatherBlock
    let showStrip: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                if let c = block.current {
                    Image(systemName: c.condition.symbolName(isDay: c.isDay ?? true))
                        .symbolRenderingMode(.multicolor).senkoIcon(SenkoIconSize.display)
                    Text(WeatherFormat.temperature(c.tempC))
                        .senkoType(.display, emphasis: true).monospacedDigit()
                } else if let d = block.daily.first {
                    Image(systemName: d.condition.symbolName(isDay: true))
                        .symbolRenderingMode(.multicolor).senkoIcon(SenkoIconSize.display)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(locationTitle(block)).senkoType(.headline).lineLimit(1)
                    Text((block.current?.condition ?? block.daily.first?.condition ?? .unknown).label)
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    Text(detailLine).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if showStrip && !block.hourly.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(WeatherCardLayout.inlineHours(block).enumerated()), id: \.offset) { _, h in
                        VStack(spacing: 4) {
                            Text(h.time.formatted(.dateTime.hour())).senkoType(.micro).foregroundStyle(SenkoColor.secondary)
                            Image(systemName: h.condition.symbolName(isDay: WeatherCardLayout.isDay(h.time, in: block)))
                                .symbolRenderingMode(.multicolor).senkoIcon(SenkoIconSize.inline).frame(height: 22)
                            Text(WeatherFormat.temperature(h.tempC)).senkoType(.caption).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(12)
    }

    private var detailLine: String {
        var parts: [String] = []
        if let f = block.current?.feelsC { parts.append(AppLocalized("Feels like \(WeatherFormat.temperature(f))")) }
        if let d = block.daily.first {
            parts.append(AppLocalized("H:\(WeatherFormat.temperature(d.highC)) L:\(WeatherFormat.temperature(d.lowC))"))
        }
        return parts.joined(separator: " · ")
    }
}

struct WeatherFullScreenView: View {
    let block: WeatherBlock
    @ObservedObject var actions: RichCardActions
    @Environment(\.dismiss) private var dismiss
    private let unit = WeatherFormat.preferredTemperatureUnit()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SenkoSpace.s16) {
                    VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                        WeatherHeaderView(block: block, showStrip: false)
                        if !block.alerts.isEmpty { WeatherAlertsView(alerts: block.alerts) }
                    }
                    .richCardDetailPanel()
                    if let spec = WeatherCharts.temperature(block, unit: unit) {
                        RichChartView(spec: spec, interactive: true).frame(height: 220).richCardDetailPanel()
                    }
                    if let spec = WeatherCharts.precipitation(block) {
                        RichChartView(spec: spec, interactive: true).frame(height: 160).richCardDetailPanel()
                    }
                    if !block.daily.isEmpty { WeatherDailyList(days: block.daily).richCardDetailPanel() }
                    WeatherDetailsGrid(block: block).richCardDetailPanel()
                    CardErrorLine(text: actions.lastError)
                    WeatherAttributionView()
                }
                .richCardDetailMargins()
            }
            .senkoNavigationTitle(Text(locationTitle(block)))
            .richCardDetailBar {
                RichCardRefresh(prompt: block.refreshPrompt, actions: actions) { dismiss() }
            }
        }
    }
}

/// WeatherKit attribution required by Apple wherever its data is shown: the
/// Apple Weather mark plus a link to the legal data-sources page. Falls back
/// to the " Weather" text mark and the published legal URL when the service
/// attribution can't be fetched (offline, auth failure), so it never disappears.
struct WeatherAttributionView: View {
    static let fallbackLegalURL = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!

    @Environment(\.colorScheme) private var colorScheme
    @State private var attribution: WeatherAttribution?

    var body: some View {
        Link(destination: attribution?.legalPageURL ?? Self.fallbackLegalURL) {
            HStack(spacing: 6) {
                mark
                Label(AppLocalized("Data sources"), systemImage: "info.circle")
                    .senkoType(.micro)
                    .foregroundStyle(SenkoColor.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityLabel(AppLocalized("Apple Weather, data sources"))
        .task { attribution = await WeatherAttributionCache.shared.attribution() }
    }

    @ViewBuilder private var mark: some View {
        // style: exception (Third-party attribution marks: Apple's required Weather mark; its logo glyph exists only in the system font)
        let textMark = Text(verbatim: "\u{F8FF}Weather").font(.caption.weight(.semibold)).foregroundStyle(SenkoColor.ink)
        if let attribution {
            AsyncImage(url: colorScheme == .dark ? attribution.combinedMarkDarkURL : attribution.combinedMarkLightURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit().frame(height: 12)
                } else {
                    textMark
                }
            }
        } else {
            textMark
        }
    }
}

/// One `WeatherService.attribution` fetch per launch; retried after a failure.
actor WeatherAttributionCache {
    static let shared = WeatherAttributionCache()
    private var cached: WeatherAttribution?

    func attribution() async -> WeatherAttribution? {
        if let cached { return cached }
        cached = try? await WeatherService.shared.attribution
        return cached
    }
}

private struct WeatherAlertsView: View {
    let alerts: [WeatherBlock.Alert]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(alerts.enumerated()), id: \.offset) { _, a in
                Label(a.summary, systemImage: "exclamationmark.triangle.fill")
                    .senkoType(.body)
                    .foregroundStyle(color(a.severity))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(color(a.severity).opacity(0.12), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            }
        }
    }

    private func color(_ severity: String) -> Color {
        switch severity {
        case "extreme", "severe": return SenkoColor.error
        default: return SenkoColor.warning   // moderate and the rest
        }
    }
}

private struct WeatherDailyList: View {
    let days: [WeatherBlock.Day]

    var body: some View {
        let span = WeatherCardLayout.span(days)
        VStack(alignment: .leading, spacing: 10) {
            Text(AppLocalized("10-day forecast")).senkoType(.headline)
            ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                HStack(spacing: 10) {
                    Text(WeatherFormat.dayLabel(d.date)).frame(width: 56, alignment: .leading).lineLimit(1)
                    Image(systemName: d.condition.symbolName(isDay: true)).symbolRenderingMode(.multicolor).frame(width: 28)
                    Text(d.precipChance.flatMap { $0 >= 0.1 ? WeatherFormat.percent($0) : nil } ?? "")
                        // style: exception (Markdown and code: rich-card data colour)
                        .senkoType(.caption).foregroundStyle(.blue).frame(width: 40)
                    Text(WeatherFormat.temperature(d.lowC)).foregroundStyle(SenkoColor.secondary).monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                    WeatherRangeBar(fractions: span.map { WeatherCardLayout.rangeFractions(low: d.lowC, high: d.highC, in: $0) } ?? (0, 1))
                    Text(WeatherFormat.temperature(d.highC)).monospacedDigit().frame(width: 44, alignment: .leading)
                }
            }
        }
    }
}

private struct WeatherRangeBar: View {
    let fractions: (start: Double, end: Double)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(SenkoColor.secondary.opacity(0.2))
                Capsule()
                    // style: exception (Markdown and code: rich-card data colour)
                    .fill(LinearGradient(colors: [.teal, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, geo.size.width * (fractions.end - fractions.start)))
                    .offset(x: geo.size.width * fractions.start)
            }
        }
        .frame(height: 6)
    }
}

private struct WeatherDetailsGrid: View {
    let block: WeatherBlock

    private struct Item { var title: String; var symbol: String; var value: String }

    private var items: [Item] {
        var out: [Item] = []
        if let c = block.current {
            if let w = c.windKmh {
                let dir = c.windDeg.map { " " + WeatherFormat.compass($0) } ?? ""
                out.append(Item(title: AppLocalized("Wind"), symbol: "wind", value: WeatherFormat.wind(w) + dir))
            }
            if let uv = c.uv { out.append(Item(title: AppLocalized("UV index"), symbol: "sun.max", value: "\(uv)")) }
            if let h = c.humidity { out.append(Item(title: AppLocalized("Humidity"), symbol: "humidity", value: WeatherFormat.percent(h))) }
        }
        if let d = block.daily.first {
            if let r = d.sunrise {
                out.append(Item(title: AppLocalized("Sunrise"), symbol: "sunrise", value: r.formatted(date: .omitted, time: .shortened)))
            }
            if let s = d.sunset {
                out.append(Item(title: AppLocalized("Sunset"), symbol: "sunset", value: s.formatted(date: .omitted, time: .shortened)))
            }
        }
        return out
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 4) {
                    Label(item.title, systemImage: item.symbol).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    Text(item.value).senkoType(.title).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            }
        }
    }
}
