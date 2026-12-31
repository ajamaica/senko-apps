import SwiftUI
import UIKit

/// Inline ```checkout card. Contract: src/shared/blocks/checkout/README.md.
final class CheckoutAttachment: HostedCardAttachment {
    let block: CheckoutBlock

    init(block: CheckoutBlock) {
        self.block = block
        super.init(language: CheckoutBlockRenderer.language, cardHeight: CheckoutCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        AnyView(CheckoutCardView(block: block, actions: cardActions()))
    }
}

enum CheckoutBlockRenderer: RichBlockRenderer {
    static let language = CheckoutBlock.language
    static let maxBytes = CheckoutBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        CheckoutBlock.parse(body).map(CheckoutAttachment.init(block:))
    }
}

/// Display logic of the checkout card, kept free of views so it can be tested (Android: CheckoutCardModel).
enum CheckoutCardModel {
    static let inlineItems = 3
    /// The note and the line under the total take up to two lines each.
    static let hostHeight: CGFloat = 20, noteHeight: CGFloat = 36, directHeight: CGFloat = 34, errorHeight: CGFloat = 16

    /// 12 vertical padding, header, shop, item rows, optional "and N more" and note, divider, total, the direct-pay line,
    /// the button and the error line.
    static func cardHeight(for block: CheckoutBlock) -> CGFloat {
        let rows = min(block.items.count, inlineItems) + (moreItems(block) > 0 ? 1 : 0)
        return 12 + ReceiptCardModel.headerHeight + hostHeight + ReceiptCardModel.itemHeight * CGFloat(rows)
            + (block.note != nil ? noteHeight : 0) + 9 + ReceiptCardModel.totalHeight + directHeight
            + SenkoControl.hitArea + errorHeight
    }

    static func heading(_ block: CheckoutBlock) -> String { block.title ?? AppLocalized("Ready to pay") }

    /// Kept items past the ones shown.
    static func moreItems(_ block: CheckoutBlock) -> Int { max(block.items.count - inlineItems, 0) }

    /// The stated total, or where the person will see it.
    static func totalText(_ block: CheckoutBlock, locale: Locale = .current) -> String {
        block.totalMinor.map { ReceiptCardModel.moneyText($0, currency: block.currency, locale: locale) }
            ?? AppLocalized("Total shown at checkout")
    }
}

/// The shop, the card's one trusted seller name. Left-to-right in every language: right-to-left layout would show
/// `1-shop.com` as `shop.com-1`. A long host loses its start, so the domain the person pays always shows.
struct CheckoutHostLine: View {
    let host: String

    var body: some View {
        Text(verbatim: host).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            .lineLimit(1).truncationMode(.head)
            .keepsLeftToRight()
    }
}

struct CheckoutCardView: View {
    let block: CheckoutBlock
    @ObservedObject var actions: RichCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "bag").foregroundStyle(SenkoColor.secondary)
                Text(CheckoutCardModel.heading(block)).senkoType(.body, emphasis: true).lineLimit(1)
            }
            .frame(height: ReceiptCardModel.headerHeight)
            CheckoutHostLine(host: block.host)
                .frame(height: CheckoutCardModel.hostHeight)
            ForEach(Array(block.items.prefix(CheckoutCardModel.inlineItems).enumerated()), id: \.offset) { _, item in
                ReceiptItemRow(item: item, currency: block.currency)
            }
            let more = CheckoutCardModel.moreItems(block)
            if more > 0 {
                Text(AppLocalized("and \(more) more")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .frame(height: ReceiptCardModel.itemHeight)
            }
            if let note = block.note {
                Text(note).senkoType(.footnote).lineLimit(2)
                    .frame(height: CheckoutCardModel.noteHeight, alignment: .leading)
            }
            Divider().padding(.vertical, 4)
            total
            Text(AppLocalized("You pay the shop directly. Senko never sees your card."))
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(2)
                .frame(height: CheckoutCardModel.directHeight, alignment: .leading)
            Button {
                Task { _ = await actions.openInBrowser(block.url) }
            } label: {
                Label(AppLocalized("Pay in browser"), systemImage: "creditcard").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary, size: .compact))
            .disabled(actions.busy)
            CardErrorLine(text: actions.lastError).lineLimit(1).frame(height: CheckoutCardModel.errorHeight, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }

    private var total: some View {
        HStack {
            Text(AppLocalized("Total")).senkoType(.body, emphasis: true)
            Spacer()
            if block.totalMinor != nil {
                Text(CheckoutCardModel.totalText(block)).senkoType(.body, emphasis: true).monospacedDigit()
            } else {
                Text(CheckoutCardModel.totalText(block)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
        }
        .lineLimit(1)
        .frame(height: ReceiptCardModel.totalHeight)
        .accessibilityElement(children: .combine)
    }
}
