import SwiftUI
import UIKit

/// Inline ```artifact card. Contract: src/shared/blocks/artifact/README.md.
final class ArtifactAttachment: HostedCardAttachment {
    let block: ArtifactBlock

    init(block: ArtifactBlock) {
        self.block = block
        super.init(language: ArtifactBlockRenderer.language, cardHeight: ArtifactCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        AnyView(ArtifactCardView(block: block, actions: cardActions()))
    }
}

enum ArtifactBlockRenderer: RichBlockRenderer {
    static let language = ArtifactBlock.language
    static let maxBytes = ArtifactBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ArtifactBlock.parse(body).map(ArtifactAttachment.init(block:))
    }
}

/// Display logic of the artifact card, kept free of views so it can be tested (Android: ArtifactCardModel).
enum ArtifactCardModel {
    /// 12 vertical padding + 48 header + 16 error line, plus 36 for a description.
    static func cardHeight(for block: ArtifactBlock) -> CGFloat {
        12 + 48 + 16 + (block.description != nil ? 36 : 0)
    }

    static func symbol(_ kind: ArtifactKind) -> String {
        switch kind {
        case .web: return "globe"
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .document: return "doc.richtext"
        case .text: return "doc.text"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .file: return "doc"
        }
    }
}

struct ArtifactCardView: View {
    let block: ArtifactBlock
    @ObservedObject var actions: RichCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: ArtifactCardModel.symbol(block.kind))
                    .senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ember).frame(width: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(block.title).senkoType(.body, emphasis: true).lineLimit(1)
                    Text(block.subtitle).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Button {
                    if let url = block.openURL { Task { _ = await actions.open(url) } }
                } label: {
                    Label(AppLocalized("Open"), systemImage: "arrow.up.forward.square")
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .disabled(actions.busy)
            }
            .frame(height: 48)
            if let description = block.description {
                Text(description).senkoType(.footnote).lineLimit(2).frame(height: 36, alignment: .topLeading)
            }
            CardErrorLine(text: actions.lastError).lineLimit(1).frame(height: 16, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }
}
