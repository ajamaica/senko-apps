import SwiftUI
import UIKit

/// Inline ```table card. Contract: src/shared/blocks/table/README.md.
final class TableBlockAttachment: HostedCardAttachment {
    let block: TableBlock

    init(block: TableBlock) {
        self.block = block
        super.init(language: TableBlockRenderer.language, cardHeight: TableCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let block = block
        return AnyView(TableCardView(block: block) { [weak container] in
            container?.presentFullScreen(TableFullScreenView(block: block))
        })
    }
}

enum TableBlockRenderer: RichBlockRenderer {
    static let language = TableBlock.language
    static let maxBytes = TableBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        TableBlock.parse(body).map(TableBlockAttachment.init(block:))
    }
}

/// Display logic of the table card, kept free of views so it can be tested (Android: TableCardModel).
enum TableCardModel {
    static let inlineRows = 5, inlineColumns = 4
    static let titleHeight: CGFloat = 32, rowHeight: CGFloat = 28

    static func visibleRows(_ block: TableBlock) -> Int { min(block.rows.count, inlineRows) }
    static func visibleColumns(_ block: TableBlock) -> Int { min(block.columns.count, inlineColumns) }

    /// Rows or columns are hidden inline, so the card shows a "see all" line.
    static func hasMore(_ block: TableBlock) -> Bool {
        block.rows.count > inlineRows || block.columns.count > inlineColumns
    }

    /// Title row + header + inline rows + optional "see all" line + 8 bottom padding.
    static func cardHeight(for block: TableBlock) -> CGFloat {
        titleHeight + rowHeight * CGFloat(1 + visibleRows(block)) + (hasMore(block) ? rowHeight : 0) + 8
    }

    static func heading(_ block: TableBlock) -> String { block.title ?? AppLocalized("Table") }
}

private struct TableInlineRow: View {
    let cells: [String]
    let header: Bool
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(cell)
                    .font(header ? SenkoType.caption.font(emphasis: true) : SenkoType.footnote.font())
                    .foregroundStyle(header ? SenkoColor.secondary : SenkoColor.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: TableCardModel.rowHeight)
        .background(highlighted ? SenkoColor.ember.opacity(0.12) : .clear)
    }
}

struct TableCardView: View {
    let block: TableBlock
    let onOpen: () -> Void

    var body: some View {
        let cols = TableCardModel.visibleColumns(block)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "tablecells").foregroundStyle(SenkoColor.secondary)
                Text(TableCardModel.heading(block)).senkoType(.body, emphasis: true).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: TableCardModel.titleHeight)
            TableInlineRow(cells: Array(block.columns.prefix(cols)), header: true, highlighted: false)
                .overlay(alignment: .bottom) { Divider() }
            ForEach(0..<TableCardModel.visibleRows(block), id: \.self) { r in
                TableInlineRow(cells: Array(block.rows[r].prefix(cols)), header: false, highlighted: r == block.highlight)
            }
            if TableCardModel.hasMore(block) {
                Text(AppLocalized("See full table (\(block.rows.count) × \(block.columns.count))"))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.ember).lineLimit(1)
                    .frame(height: TableCardModel.rowHeight)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(AppLocalized("Open table"))
    }
}

struct TableFullScreenView: View {
    let block: TableBlock
    private let cellWidth: CGFloat = 140

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ForEach(Array(block.columns.enumerated()), id: \.offset) { _, header in
                            Text(header).senkoType(.body, emphasis: true).frame(width: cellWidth, alignment: .leading)
                                .padding(.horizontal, 6).padding(.vertical, 8)
                        }
                    }
                    Divider()
                    ForEach(Array(block.rows.enumerated()), id: \.offset) { r, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell).senkoType(.headline, plain: true).frame(width: cellWidth, alignment: .leading)
                                    .padding(.horizontal, 6).padding(.vertical, 8)
                                    // Fill the row's height so a highlighted row's band is even across cells.
                                    .frame(maxHeight: .infinity)
                                    .background(r == block.highlight ? SenkoColor.ember.opacity(0.12) : .clear)
                            }
                        }
                    }
                }
                .padding(SenkoSpace.s10)
                .senkoCard()
                .richCardDetailMargins()
            }
            .senkoNavigationTitle(Text(TableCardModel.heading(block)))
            .richCardDetailBar()
        }
    }
}
