import XCTest
@testable import Senko

/// Finished messages are pre-rendered without a message (AIChatViewModel.cacheAttributedString); the view stamps
/// the message onto their cards so card actions don't fail with "Open the chat to use this card.".
@MainActor
final class CardContextStampTests: XCTestCase {
    private func cards(in s: NSAttributedString) -> [HostedCardAttachment] {
        var out: [HostedCardAttachment] = []
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { value, _, _ in
            if let card = value as? HostedCardAttachment { out.append(card) }
        }
        return out
    }

    func testPrebuiltCardsGetTheMessageAndItsActions() throws {
        let markdown = "Here:\n\n```contact\n{\"name\":\"Palacio de Bellas Artes\",\"phone\":\"+52 55 5512 2593\"}\n```\n"
        let prebuilt = renderMarkdownBlocks(MarkdownContent(markdown).blocks)
        let card = try XCTUnwrap(cards(in: prebuilt).first)
        XCTAssertNil(card.context.messageId, "the cache renders without a message")

        let messageId = UUID()
        prebuilt.stampCardContext(messageId: messageId)
        XCTAssertEqual(card.context.messageId, messageId)
        XCTAssertEqual(card.cardActions().messageId, messageId)

        // Restamping for another message rebuilds the actions for it.
        let other = UUID()
        prebuilt.stampCardContext(messageId: other)
        XCTAssertEqual(card.cardActions().messageId, other)
    }
}
