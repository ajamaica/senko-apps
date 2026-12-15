import SwiftUI
import UIKit

/// Inline map card for ```map fences.
final class MapAttachment: HostedCardAttachment {
    static let cardHeight: CGFloat = 220 + 28
    let block: MapBlock

    init(block: MapBlock) {
        self.block = block
        super.init(language: MapBlockRenderer.language, cardHeight: Self.cardHeight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let model = ChatMapModel(block: block, sessionId: context.sessionId)
        return AnyView(ChatMapCardView(model: model) { [weak container] in
            container?.presentFullScreen(ChatMapFullScreenView(model: model))
        })
    }
}

enum MapBlockRenderer: RichBlockRenderer {
    static let language = "map"
    static let maxBytes = MapBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        MapBlock.parse(body).map(MapAttachment.init(block:))
    }
}
