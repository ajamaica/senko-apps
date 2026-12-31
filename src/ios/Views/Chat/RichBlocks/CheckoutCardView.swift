import SwiftUI
import UIKit

/// Inline ```checkout card. Contract: src/shared/blocks/checkout/README.md.
final class CheckoutAttachment: HostedCardAttachment {
    let block: CheckoutBlock
    private var measured: (width: CGFloat, size: DynamicTypeSize, height: CGFloat)?

    init(block: CheckoutBlock) {
        self.block = block
        super.init(language: CheckoutBlockRenderer.language, cardHeight: CheckoutCardModel.leastHeight(for: block))
    }

    /// As drawn in this row at the text size in use: the line on who sees the card number is never cut.
    override func height(forWidth width: CGFloat) -> CGFloat {
        // Text is laid out on the main thread; `cardHeight` stands in anywhere else, and before there is a width.
        guard Thread.isMainThread, width > 0 else { return cardHeight }
        return MainActor.assumeIsolated {
            let size = CheckoutCardModel.textSize
            if let measured, measured.width == width, measured.size == size { return measured.height }
            let height = CheckoutCardModel.cardHeight(for: block, width: width)
            measured = (width, size, height)
            return height
        }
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
    static let hostHeight: CGFloat = 20

    /// The height of the rows with one line each at the default text size: 12 vertical padding, header, shop, item rows,
    /// optional "and N more" and note, divider, total, the direct-pay line and the button.
    static func leastHeight(for block: CheckoutBlock) -> CGFloat {
        let rows = min(block.items.count, inlineItems) + (moreItems(block) > 0 ? 1 : 0) + (block.note != nil ? 1 : 0)
        return 12 + ReceiptCardModel.headerHeight + hostHeight + ReceiptCardModel.itemHeight * CGFloat(rows + 1)
            + 9 + ReceiptCardModel.totalHeight + SenkoControl.hitArea
    }

    /// The size the app draws text at.
    @MainActor static var textSize: DynamicTypeSize {
        DynamicTypeSize(senkoCategory: SenkoType.appSizeCategory?() ?? UITraitCollection.current.preferredContentSizeCategory)
    }

    /// The card itself laid out at `width`, so its height is what is drawn.
    @MainActor static func cardHeight(for block: CheckoutBlock, width: CGFloat) -> CGFloat {
        let actions = RichCardActions(language: CheckoutBlock.language, messageId: nil, isHistory: false) { _ in .opened }
        let card = CheckoutCardView(block: block, actions: actions)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.dynamicTypeSize, textSize)
        return ceil(UIHostingController(rootView: card).sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height)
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

/// The promise of the card: whole at every text size, on as many lines as it takes. An error of the button takes its
/// place, so the card keeps its height.
struct CheckoutDirectLine: View {
    var error: String?

    var body: some View {
        let failed = error?.isEmpty == false
        Text(AppLocalized("You pay the shop directly. Senko never sees your card."))
            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(failed ? 0 : 1)
            .accessibilityHidden(failed)
            .overlay(alignment: .topLeading) { CardErrorLine(text: error) }
    }
}

/// "Pay in browser" with its icon beside it, or above it once the two don't fit on one line.
struct CheckoutPayLabel: View {
    var body: some View {
        let title = AppLocalized("Pay in browser")
        ViewThatFits(in: .horizontal) {
            Label(title, systemImage: "creditcard").lineLimit(1)
            VStack(spacing: SenkoSpace.s4) {
                Image(systemName: "creditcard").accessibilityHidden(true)
                Text(title).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Every row is as tall as its text, and the least height is the one at the default size (`cardHeight` measures it).
struct CheckoutCardView: View {
    let block: CheckoutBlock
    @ObservedObject var actions: RichCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "bag").foregroundStyle(SenkoColor.secondary)
                Text(CheckoutCardModel.heading(block)).senkoType(.body, emphasis: true).lineLimit(1)
            }
            .frame(minHeight: ReceiptCardModel.headerHeight)
            CheckoutHostLine(host: block.host)
                .frame(minHeight: CheckoutCardModel.hostHeight)
            ForEach(Array(block.items.prefix(CheckoutCardModel.inlineItems).enumerated()), id: \.offset) { _, item in
                ReceiptItemRow(item: item, currency: block.currency, grows: true)
            }
            let more = CheckoutCardModel.moreItems(block)
            if more > 0 {
                Text(AppLocalized("and \(more) more")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .frame(minHeight: ReceiptCardModel.itemHeight)
            }
            if let note = block.note {
                Text(note).senkoType(.footnote).lineLimit(2)
                    .frame(minHeight: ReceiptCardModel.itemHeight, alignment: .leading)
            }
            Divider().padding(.vertical, 4)
            total
            CheckoutDirectLine(error: actions.lastError)
                .padding(.vertical, SenkoSpace.s4)
            Button {
                Task { _ = await actions.openInBrowser(block.url) }
            } label: {
                CheckoutPayLabel()
            }
            .buttonStyle(.senko(.primary, size: .compact))
            .disabled(actions.busy)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }

    /// The amount goes under "Total" when both don't fit on one line: what there is to pay is never cut or split.
    private var total: some View {
        ViewThatFits(in: .horizontal) {
            HStack { totalParts }.lineLimit(1)
            VStack(alignment: .leading, spacing: 0) { totalParts }
        }
        .frame(minHeight: ReceiptCardModel.totalHeight)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var totalParts: some View {
        Text(AppLocalized("Total")).senkoType(.body, emphasis: true)
        Spacer(minLength: 0)
        if block.totalMinor != nil {
            Text(CheckoutCardModel.totalText(block)).senkoType(.body, emphasis: true).monospacedDigit()
        } else {
            Text(CheckoutCardModel.totalText(block)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        }
    }
}
