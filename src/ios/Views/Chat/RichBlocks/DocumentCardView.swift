import SwiftUI
import UIKit

/// Inline ```document card: a Word document in the Documents folder with an Open button.
/// Contract: src/shared/blocks/document/README.md ("Card").
final class DocumentAttachment: HostedCardAttachment {
    /// The 30 pt footer became the 48 Style Open button: the card grows by the difference so the two-line preview
    /// (44 pt) keeps its room.
    static let height: CGFloat = 132 - 30 + SenkoControl.hitArea

    let block: DocumentBlock

    init(block: DocumentBlock) {
        self.block = block
        super.init(language: DocumentBlockRenderer.language, cardHeight: Self.height)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        AnyView(DocumentCardView(block: block, actions: cardActions()))
    }
}

enum DocumentBlockRenderer: RichBlockRenderer {
    static let language = DocumentBlock.language
    static let maxBytes = DocumentBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        DocumentBlock.parse(body).map(DocumentAttachment.init(block:))
    }
}

/// Display text of the document card, kept free of views so it can be tested.
enum DocumentBlockModel {
    /// "N words" ("1 word" for one, through the catalog's plural forms); nil hides the line.
    static func wordsText(_ words: Int?) -> String? {
        guard let words else { return nil }
        return AppLocalized("\(words) words")
    }

    /// Open: in a chat, the card's `openURL` action with the `senko://` link (the chat routes a
    /// .docx in Documents to the editor). Outside a chat (a standalone Markdown preview), the
    /// editor opens directly.
    @MainActor static func open(_ block: DocumentBlock, actions: RichCardActions) async {
        if actions.messageId != nil, let link = block.link {
            _ = await actions.open(link)
        } else if let url = OfficeLinks.cardDocument(path: block.path) {
            DeepLinkCoordinator.shared.requestDocument(url, from: actions.sessionId)
        }
    }
}

struct DocumentCardView: View {
    let block: DocumentBlock
    @ObservedObject var actions: RichCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(SenkoColor.secondary)
                    .accessibilityHidden(true)
                Text(block.title)
                    .senkoType(.body, emphasis: true)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(height: 22)
            Text(block.preview ?? "")
                .senkoType(.footnote)
                .foregroundStyle(SenkoColor.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 8) {
                if let words = DocumentBlockModel.wordsText(block.words) {
                    Text(words).senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                }
                CardErrorLine(text: actions.lastError)
                Spacer(minLength: 0)
                Button {
                    Task { await DocumentBlockModel.open(block, actions: actions) }
                } label: {
                    Label(AppLocalized("Open"), systemImage: "arrow.up.forward.square")
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .disabled(actions.busy)
                .accessibilityIdentifier("document.card.open")
                .accessibilityHint(Text(AppLocalized("Opens the document in Senko Docs")))
            }
            // The 48 Style button; the card is taller by what the button adds, so the preview keeps its two lines (44 pt).
            .frame(height: SenkoControl.hitArea)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("document.card")
    }
}
