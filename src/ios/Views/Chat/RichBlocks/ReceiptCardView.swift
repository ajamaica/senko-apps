import SwiftUI
import UIKit

/// Tip and people chosen on one receipt card (owned by the attachment; never saved or sent).
@MainActor
final class ReceiptCardState: ObservableObject {
    let block: ReceiptBlock
    @Published var tipHundredths: Int64
    @Published var people: Int

    init(block: ReceiptBlock) {
        self.block = block
        tipHundredths = block.tipHundredths
        people = block.split
    }

    var totals: ReceiptTotals { ReceiptMath.totals(block, tipHundredths: tipHundredths, split: people) }
}

/// Inline ```receipt card. Contract: src/shared/blocks/receipt/README.md.
final class ReceiptAttachment: HostedCardAttachment {
    let block: ReceiptBlock
    private var state: ReceiptCardState?

    init(block: ReceiptBlock) {
        self.block = block
        super.init(language: ReceiptBlockRenderer.language, cardHeight: ReceiptCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let state = self.state ?? ReceiptCardState(block: block)
        self.state = state
        return AnyView(ReceiptCardView(state: state) { [weak container] in
            container?.presentFullScreen(ReceiptFullScreenView(state: state))
        })
    }
}

enum ReceiptBlockRenderer: RichBlockRenderer {
    static let language = ReceiptBlock.language
    static let maxBytes = ReceiptBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ReceiptBlock.parse(body).map(ReceiptAttachment.init(block:))
    }
}

/// Display logic of the receipt card, kept free of views so it can be tested (Android: ReceiptCardModel).
enum ReceiptCardModel {
    static let inlineItems = 5
    static let headerHeight: CGFloat = 32, itemHeight: CGFloat = 22, sumHeight: CGFloat = 20
    /// The tip row holds the 48 Style value chips.
    static let controlHeight: CGFloat = 36, totalHeight: CGFloat = 28, tipHeight: CGFloat = 48
    private static let standardTips: [Int64] = [0, 1000, 1500, 1800, 2000]

    /// Tip choices in hundredths: 0, 10, 15, 18, 20 % plus the block's initial tip when it is not one of them.
    static func tipChoices(_ block: ReceiptBlock) -> [Int64] {
        Array(Set(standardTips + [block.tipHundredths])).sorted()
    }

    /// Header, item rows, optional "All items", divider, subtotal, optional tax, tip row, total, people row, padding.
    static func cardHeight(for block: ReceiptBlock) -> CGFloat {
        12 + headerHeight + itemHeight * CGFloat(min(block.items.count, inlineItems))
            + (block.items.count > inlineItems ? itemHeight : 0) + 8 + sumHeight
            + (block.taxHundredths != nil ? sumHeight : 0) + tipHeight + totalHeight + controlHeight
    }

    /// Up to `places` decimals of `value / 10^places`, without trailing zeros (`1250, 3` → `1.25`).
    private static func trimmed(_ value: Int64, places: Int) -> String {
        var scale: Int64 = 1
        for _ in 0..<places { scale *= 10 }
        let whole = value / scale
        var fraction = String(value % scale)
        fraction = String(repeating: "0", count: places - fraction.count) + fraction
        while fraction.hasSuffix("0") { fraction.removeLast() }
        return fraction.isEmpty ? "\(whole)" : "\(whole).\(fraction)"
    }

    /// Percent in hundredths as text with up to two decimals, no trailing zeros, plus `%` (`16%`, `8.25%`).
    static func percentText(_ hundredths: Int64) -> String { trimmed(hundredths, places: 2) + "%" }

    /// Quantity in thousandths, shown after `×` when it is not 1 (`2`, `1.25`).
    static func qtyText(_ qtyMilli: Int64) -> String? { qtyMilli == 1000 ? nil : trimmed(qtyMilli, places: 3) }

    /// Locale number format with the block's fraction digits, and its currency when present.
    static func moneyText(_ minor: Int64, block: ReceiptBlock, locale: Locale = .current) -> String {
        moneyText(minor, currency: block.currency, locale: locale)
    }

    /// Locale number format with `currency`'s fraction digits, and its symbol when there is one.
    static func moneyText(_ minor: Int64, currency: String?, locale: Locale = .current) -> String {
        let decimals = ReceiptBlock.decimals(currency)
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = currency != nil ? .currency : .decimal
        if let code = currency { f.currencyCode = code }
        f.minimumFractionDigits = decimals
        f.maximumFractionDigits = decimals
        let value = NSDecimalNumber(mantissa: minor.magnitude, exponent: Int16(-decimals), isNegative: minor < 0)
        return f.string(from: value) ?? "\(value)"
    }
}

/// One item: name, quantity when it is not 1, line amount. Also the checkout card's row.
struct ReceiptItemRow: View {
    let item: ReceiptItem
    let currency: String?
    /// Taller with larger text, for a card whose height follows its content.
    var grows = false

    var body: some View {
        HStack(spacing: 6) {
            Text(item.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let qty = ReceiptCardModel.qtyText(item.qtyMilli) {
                Text(verbatim: "× \(qty)").foregroundStyle(SenkoColor.secondary)
            }
            Text(ReceiptCardModel.moneyText(item.line, currency: currency)).monospacedDigit()
        }
        .senkoType(.footnote)
        .frame(height: grows ? nil : ReceiptCardModel.itemHeight)
        .frame(minHeight: ReceiptCardModel.itemHeight)
    }
}

/// Subtotal, tax, tip choices, total and the people stepper; shared by the card and the full screen.
private struct ReceiptSummary: View {
    @ObservedObject var state: ReceiptCardState

    var body: some View {
        let block = state.block, totals = state.totals
        VStack(spacing: 0) {
            row(AppLocalized("Subtotal"), ReceiptCardModel.moneyText(totals.subtotal, block: block))
            if let tax = block.taxHundredths {
                let percent = ReceiptCardModel.percentText(tax)
                row(block.taxIncluded ? AppLocalized("Tax included (\(percent))") : AppLocalized("Tax (\(percent))"),
                    ReceiptCardModel.moneyText(totals.tax, block: block))
            }
            HStack(spacing: 6) {
                Text(AppLocalized("Tip")).senkoType(.footnote)
                // Every choice shows at the default size; the row scrolls only when larger text needs more room.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(ReceiptCardModel.tipChoices(block), id: \.self) { choice in
                            SenkoChip(value: ReceiptCardModel.percentText(choice), isSelected: choice == state.tipHundredths) {
                                state.tipHundredths = choice
                            }
                        }
                    }
                }
                Text(ReceiptCardModel.moneyText(totals.tip, block: block)).senkoType(.footnote).monospacedDigit()
            }
            .frame(height: ReceiptCardModel.tipHeight)
            HStack {
                Text(AppLocalized("Total")).senkoType(.body, emphasis: true)
                Spacer()
                Text(ReceiptCardModel.moneyText(totals.total, block: block)).senkoType(.body, emphasis: true).monospacedDigit()
            }
            .frame(height: ReceiptCardModel.totalHeight)
            HStack(spacing: 8) {
                Button { state.people -= 1 } label: { Image(systemName: "minus.circle") }
                    .disabled(state.people <= 1)
                    .accessibilityLabel(AppLocalized("Fewer people"))
                Text(AppLocalized("People: \(state.people)")).senkoType(.footnote).monospacedDigit()
                Button { state.people += 1 } label: { Image(systemName: "plus.circle") }
                    .disabled(state.people >= ReceiptBlock.maxSplit)
                    .accessibilityLabel(AppLocalized("More people"))
                Spacer()
                if state.people > 1 {
                    Text(AppLocalized("Each: \(ReceiptCardModel.moneyText(totals.each, block: block))"))
                        .senkoType(.footnote, emphasis: true).monospacedDigit().lineLimit(1)
                }
            }
            .buttonStyle(.borderless)
            .frame(height: ReceiptCardModel.controlHeight)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(SenkoColor.secondary).lineLimit(1)
            Spacer()
            Text(value).monospacedDigit()
        }
        .senkoType(.footnote)
        .frame(height: ReceiptCardModel.sumHeight)
    }
}

struct ReceiptCardView: View {
    @ObservedObject var state: ReceiptCardState
    let onOpen: () -> Void

    var body: some View {
        let block = state.block
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "receipt").foregroundStyle(SenkoColor.secondary)
                Text(block.title ?? AppLocalized("Receipt")).senkoType(.body, emphasis: true).lineLimit(1)
            }
            .frame(height: ReceiptCardModel.headerHeight)
            ForEach(Array(block.items.prefix(ReceiptCardModel.inlineItems).enumerated()), id: \.offset) { _, item in
                ReceiptItemRow(item: item, currency: block.currency)
            }
            if block.items.count > ReceiptCardModel.inlineItems {
                Button(action: onOpen) {
                    Text(AppLocalized("All items (\(block.items.count))")).senkoType(.footnote).foregroundStyle(SenkoColor.ember)
                }
                .buttonStyle(.plain)
                .frame(height: ReceiptCardModel.itemHeight)
            }
            Divider().padding(.vertical, 4)
            ReceiptSummary(state: state)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }
}

struct ReceiptFullScreenView: View {
    @ObservedObject var state: ReceiptCardState

    var body: some View {
        let block = state.block
        NavigationStack {
            ScrollView {
                VStack(spacing: SenkoSpace.s16) {
                    // What there is to pay, large: the total, and each person's share once it is split.
                    VStack(spacing: SenkoSpace.s4) {
                        Text(AppLocalized("Total")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        Text(ReceiptCardModel.moneyText(state.totals.total, block: block)).senkoType(.display, emphasis: true)
                            .monospacedDigit().lineLimit(1).senkoFit(.most)
                        if state.people > 1 {
                            Text(AppLocalized("Each: \(ReceiptCardModel.moneyText(state.totals.each, block: block))"))
                                .senkoType(.body).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, SenkoSpace.s8)
                    .richCardDetailPanel()
                    .accessibilityElement(children: .combine)
                    VStack(spacing: 0) {
                        ForEach(Array(block.items.enumerated()), id: \.offset) { _, item in
                            ReceiptItemRow(item: item, currency: block.currency)
                        }
                        Divider().padding(.vertical, 4)
                        ReceiptSummary(state: state)
                    }
                    .richCardDetailPanel()
                }
                .richCardDetailMargins()
            }
            .senkoNavigationTitle(Text(block.title ?? AppLocalized("Receipt")))
            .richCardDetailBar()
        }
    }
}
