import SwiftUI
import UIKit

/// Inline ```spreadsheet card (`senko-sheets` create, edit and export): the file's name, its sheet
/// count and a small preview of the changed cells, with Open, which shows the file in Sheets at
/// that sheet. Contract: src/shared/blocks/spreadsheet/README.md.
final class SpreadsheetAttachment: HostedCardAttachment {
    static func height(for card: SheetsCard.Card) -> CGFloat {
        card.preview.isEmpty ? 88 : 88 + 8 + CGFloat(card.preview.count) * 22 + 2
    }

    let card: SheetsCard.Card

    init(card: SheetsCard.Card) {
        self.card = card
        super.init(language: SpreadsheetBlockRenderer.language, cardHeight: Self.height(for: card))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        AnyView(SpreadsheetCardView(card: card, actions: cardActions()))
    }
}

enum SpreadsheetBlockRenderer: RichBlockRenderer {
    static let language = SheetsCard.language
    static let maxBytes = SheetsCard.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        SheetsCard.parse(body).map(SpreadsheetAttachment.init(card:))
    }
}

/// The card's words and Open, kept free of views so they can be tested.
enum SpreadsheetCardModel {
    /// "3 sheets · Q1!A1:D5" (as Android); nil hides the line.
    static func detail(_ card: SheetsCard.Card) -> String? {
        var parts: [String] = []
        if let sheets = card.sheets { parts.append(AppLocalized("\(sheets) sheets")) }
        if let sheet = card.sheet { parts.append(card.range.map { "\(sheet)!\($0)" } ?? sheet) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static var missing: String { AppLocalized("This spreadsheet is no longer in Documents.") }

    /// The card's file when it is still a spreadsheet directly in Documents.
    @MainActor static func file(_ card: SheetsCard.Card) -> URL? {
        guard let name = SheetsCard.fileName(card.path) else { return nil }
        let url = OfficeEnvironment.documentsURL.appendingPathComponent(name)
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true ? url : nil
    }

    /// Open: the file in Sheets, at the card's sheet. In a chat, through the card's `openURL` action
    /// with the `senko://` link (the chat routes a spreadsheet in Documents to Sheets); outside a
    /// chat (a standalone Markdown preview), directly. False when the file is gone.
    @discardableResult
    @MainActor static func open(_ card: SheetsCard.Card, actions: RichCardActions) async -> Bool {
        guard let url = file(card) else { return false }
        if let sheet = card.sheet { OfficeOpenDocuments.requestSheet(sheet, for: url) }
        if actions.messageId != nil, let link = URL(string: card.link) {
            _ = await actions.open(link)
        } else {
            DeepLinkCoordinator.shared.requestDocument(url, from: actions.sessionId)
        }
        return true
    }
}

struct SpreadsheetCardView: View {
    let card: SheetsCard.Card
    @ObservedObject var actions: RichCardActions
    /// Open found the file gone.
    @State private var missing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "tablecells.fill")
                    .senkoIcon(SenkoIconSize.control)
                    .foregroundStyle(SenkoColor.secondary)
                    .accessibilityHidden(true)
                Text(card.title)
                    .senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .frame(height: 22)
            if !card.preview.isEmpty { preview }
            HStack(spacing: 8) {
                if missing {
                    Text(SpreadsheetCardModel.missing).senkoType(.caption).foregroundStyle(SenkoColor.error).lineLimit(2)
                        .accessibilityIdentifier("spreadsheet.card.detail")
                } else if let detail = SpreadsheetCardModel.detail(card) {
                    Text(detail).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                        .accessibilityIdentifier("spreadsheet.card.detail")
                }
                CardErrorLine(text: actions.lastError)
                Spacer(minLength: 0)
                Button {
                    Task { missing = !(await SpreadsheetCardModel.open(card, actions: actions)) }
                } label: {
                    Label { Text(AppLocalized("Open")) } icon: { Image(systemName: "arrow.up.forward").senkoIcon(SenkoIconSize.small) }
                        .senkoType(.footnote, emphasis: true)
                }
                .buttonStyle(.senko(.secondary, size: .inCard))
                .controlSize(.small)
                .disabled(actions.busy)
                .accessibilityIdentifier("spreadsheet.card.open")
                .accessibilityHint(Text(AppLocalized("Opens the spreadsheet in Senko Sheets")))
            }
            .frame(height: 30)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spreadsheet.card")
    }

    /// The first rows of the changed range, as a small grid.
    private var preview: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(Array(card.preview.enumerated()), id: \.offset) { r, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, text in
                        Text(text)
                            .senkoType(.caption, emphasis: r == 0).monospacedDigit()
                            .foregroundStyle(SenkoColor.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22, alignment: .leading)
                            .overlay(Rectangle().stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                    }
                }
            }
        }
        .background(SenkoColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sm).stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(card.preview.map { $0.filter { !$0.isEmpty }.joined(separator: ", ") }.joined(separator: "; ")))
        .accessibilityIdentifier("spreadsheet.card.preview")
    }
}
