import XCTest
import UIKit
@testable import Senko

/// Renders ```agenda / ```checklist fences through the chat markdown renderer.
@MainActor
final class AgendaChecklistRenderingTests: XCTestCase {
    private func fixture(_ type: String, _ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/\(type)/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func attachments(_ lang: String, _ body: String) -> [NSTextAttachment] {
        let markdown = "Here:\n\n```\(lang)\n\(body.trimmingCharacters(in: .whitespacesAndNewlines))\n```\n"
        let rendered = renderMarkdownBlocks([BlockNode](markdown: markdown))
        var found: [NSTextAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if let a = value as? NSTextAttachment { found.append(a) }
        }
        return found
    }

    func testAgendaFenceRendersAgendaCard() throws {
        let card = try XCTUnwrap(attachments("agenda", try fixture("agenda", "valid.json")).first as? AgendaAttachment)
        XCTAssertEqual(card.block.events.count, 4)
        XCTAssertEqual(card.cardHeight, AgendaAttachment.cardHeight(for: card.block))
        XCTAssertEqual(card.language, "agenda")
    }

    func testChecklistFenceRendersChecklistCard() throws {
        let card = try XCTUnwrap(attachments("Checklist", try fixture("checklist", "local.json")).first as? ChecklistAttachment)
        XCTAssertEqual(card.block.items.count, 3)
        XCTAssertEqual(card.cardHeight, ChecklistAttachment.cardHeight(for: card.block))
    }

    func testInvalidBodiesStayCodeBlocks() throws {
        for (lang, type, name) in [("agenda", "agenda", "partial.txt"), ("agenda", "agenda", "future_version.json"),
                                   ("checklist", "checklist", "empty_items.json"), ("checklist", "checklist", "oversize.json")] {
            let found = attachments(lang, try fixture(type, name))
            XCTAssertFalse(found.contains { $0 is HostedCardAttachment }, "\(type)/\(name)")
        }
    }
}
