import SwiftUI
import UIKit

/// Inline ```stock card. Contract: src/shared/blocks/stock/README.md.
final class StockAttachment: HostedCardAttachment {
    let block: StockBlock

    init(block: StockBlock) {
        self.block = block
        super.init(language: StockBlockRenderer.language, cardHeight: StockCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let block = block
        let actions = cardActions()
        return AnyView(StockCardView(block: block, actions: actions) { [weak container] in
            container?.presentFullScreen(StockFullScreenView(block: block, actions: actions))
        })
    }
}

enum StockBlockRenderer: RichBlockRenderer {
    static let language = StockBlock.language
    static let maxBytes = StockBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        StockBlock.parse(body).map(StockAttachment.init(block:))
    }
}

/// Display logic of the stock card, kept free of views so it can be tested (Android: StockCardModel).
enum StockCardModel {
    static let headerHeight: CGFloat = 36, priceHeight: CGFloat = 34, changeHeight: CGFloat = 20, chartHeight: CGFloat = 48

    static func hasChart(_ block: StockBlock) -> Bool { block.points.count >= 2 }

    /// 12 vertical padding + header + price + change + optional chart + 16 error line, plus the footer.
    static func cardHeight(for block: StockBlock) -> CGFloat {
        12 + headerHeight + priceHeight + changeHeight + (hasChart(block) ? chartHeight : 0) + 16 + footerHeight
    }

    /// Holds the 48 Style Refresh button.
    static let footerHeight: CGFloat = 48

    /// Point values scaled to 0...1 between the lowest and highest value (all 0.5 when they are equal).
    static func normalized(_ block: StockBlock) -> [Double] {
        let values = block.points.map(\.value)
        guard let lo = values.min(), let hi = values.max() else { return [] }
        return hi == lo ? values.map { _ in 0.5 } : values.map { ($0 - lo) / (hi - lo) }
    }

    private static func formatter(_ block: StockBlock, currency: Bool, locale: Locale) -> NumberFormatter {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = currency && block.currency != nil ? .currency : .decimal
        if currency, let code = block.currency { f.currencyCode = code }
        f.minimumFractionDigits = block.decimals
        f.maximumFractionDigits = block.decimals
        return f
    }

    static func priceText(_ block: StockBlock, locale: Locale = .current) -> String {
        formatter(block, currency: true, locale: locale).string(from: NSNumber(value: block.price)) ?? "\(block.price)"
    }

    /// `▲ +1.84 (+0.80%)` with whichever values exist.
    static func changeText(_ block: StockBlock, locale: Locale = .current) -> String {
        let arrow: String
        switch block.direction {
        case .up: arrow = "▲"
        case .down: arrow = "▼"
        case .flat: arrow = "■"
        }
        let number = formatter(block, currency: false, locale: locale)
        let change = block.change.map { ($0 > 0 ? "+" : "") + (number.string(from: NSNumber(value: $0)) ?? "\($0)") }
        let percentFormat = NumberFormatter()
        percentFormat.locale = locale
        percentFormat.numberStyle = .decimal
        percentFormat.minimumFractionDigits = 2
        percentFormat.maximumFractionDigits = 2
        let percent = block.changePercent.map { ($0 > 0 ? "+" : "") + (percentFormat.string(from: NSNumber(value: $0)) ?? "\($0)") + "%" }
        let body: String
        switch (change, percent) {
        case let (c?, p?): body = "\(c) (\(p))"
        case let (c?, nil): body = c
        case let (nil, p?): body = p
        default: body = ""
        }
        return body.isEmpty ? arrow : "\(arrow) \(body)"
    }

    static func symbol(_ kind: StockKind) -> String {
        switch kind {
        case .stock: return "chart.line.uptrend.xyaxis"
        case .crypto: return "bitcoinsign.circle"
        case .index: return "chart.bar.xaxis"
        case .fund: return "chart.pie"
        case .fx: return "dollarsign.arrow.circlepath"
        }
    }

    static func marketLabel(_ market: StockMarket) -> String {
        switch market {
        case .open: return AppLocalized("Market open")
        case .closed: return AppLocalized("Market closed")
        case .pre: return AppLocalized("Pre-market")
        case .post: return AppLocalized("After hours")
        }
    }
}

private extension StockDirection {
    var tint: Color {
        switch self {
        case .up: return SenkoColor.success
        case .down: return SenkoColor.error
        case .flat: return SenkoColor.secondary
        }
    }
}

struct StockSparkline: View {
    let block: StockBlock
    var lineWidth: CGFloat = 2

    var body: some View {
        let values = StockCardModel.normalized(block)
        GeometryReader { geo in
            Path { path in
                guard values.count >= 2 else { return }
                for (i, v) in values.enumerated() {
                    let p = CGPoint(x: geo.size.width * CGFloat(i) / CGFloat(values.count - 1), y: geo.size.height * (1 - CGFloat(v)))
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
            }
            .stroke(block.direction.tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

private struct StockHeader: View {
    let block: StockBlock
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: StockCardModel.symbol(block.kind)).foregroundStyle(SenkoColor.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(block.symbol).senkoType(.body, emphasis: true).lineLimit(1)
                if let name = block.name { Text(name).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if let market = block.market {
                SenkoBadge(verbatim: StockCardModel.marketLabel(market), tone: .neutral)
            }
        }
    }
}

struct StockCardView: View {
    let block: StockBlock
    @ObservedObject var actions: RichCardActions
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                StockHeader(block: block).frame(height: StockCardModel.headerHeight)
                Text(StockCardModel.priceText(block)).senkoType(.title, emphasis: true).monospacedDigit().lineLimit(1)
                    .frame(height: StockCardModel.priceHeight)
                Text(StockCardModel.changeText(block)).senkoType(.body, emphasis: true).monospacedDigit()
                    .foregroundStyle(block.direction.tint).lineLimit(1).frame(height: StockCardModel.changeHeight)
                if StockCardModel.hasChart(block) {
                    ZStack(alignment: .topTrailing) {
                        StockSparkline(block: block).frame(height: 40)
                        if let range = block.range { Text(range).senkoType(.micro).foregroundStyle(SenkoColor.secondary) }
                    }
                    .padding(.vertical, 4)
                    .frame(height: StockCardModel.chartHeight)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(AppLocalized("Open quote details"))
            VStack(alignment: .leading, spacing: 0) {
                CardErrorLine(text: actions.lastError).lineLimit(1).frame(height: 16, alignment: .leading)
                HStack {
                    Text(AppLocalized("As of \(TrackCardModel.instantText(block.checkedAt))")).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    Spacer()
                    RichCardRefresh(prompt: block.refreshPrompt, actions: actions)
                }
                .frame(height: StockCardModel.footerHeight)
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 12)
        .chatRichCardSurface()
    }
}

struct StockFullScreenView: View {
    let block: StockBlock
    @ObservedObject var actions: RichCardActions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RichCardDetailList {
                Section {
                    VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                        StockHeader(block: block)
                        Text(StockCardModel.priceText(block)).senkoType(.display, emphasis: true).monospacedDigit()
                            .lineLimit(1).senkoFit(.most).padding(.top, SenkoSpace.s8)
                        Text(StockCardModel.changeText(block)).senkoType(.headline).monospacedDigit().foregroundStyle(block.direction.tint)
                        Text(AppLocalized("As of \(TrackCardModel.instantText(block.checkedAt))")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    }
                    .padding(.vertical, SenkoSpace.s8)
                    .accessibilityElement(children: .combine)
                    if actions.lastError != nil { CardErrorLine(text: actions.lastError) }
                }
                if StockCardModel.hasChart(block) {
                    Section(block.range ?? "") {
                        // style: exception (Markdown and code: the price line is chart data)
                        StockSparkline(block: block, lineWidth: 3).frame(height: 220).padding(.vertical, 8)
                    }
                }
                let rows = (block.exchange.map { [StockStat(label: AppLocalized("Exchange"), value: $0)] } ?? []) + block.stats
                if !rows.isEmpty {
                    Section {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, stat in
                            HStack {
                                Text(stat.label).foregroundStyle(SenkoColor.secondary)
                                Spacer()
                                Text(stat.value).monospacedDigit()
                            }
                        }
                    }
                }
                if let url = block.sourceURL {
                    Section {
                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(400))
                                _ = await actions.open(url)
                            }
                        } label: {
                            Label(AppLocalized("Open quote page"), systemImage: "safari")
                        }
                    }
                }
            }
            .senkoNavigationTitle(Text(block.symbol))
            .richCardDetailBar {
                RichCardRefresh(prompt: block.refreshPrompt, actions: actions) { dismiss() }
            }
        }
    }
}
