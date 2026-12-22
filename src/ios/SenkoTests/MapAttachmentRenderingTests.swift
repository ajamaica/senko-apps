import XCTest
import UIKit
import SwiftUI
@testable import Senko

/// Renders ```map fences through the chat markdown renderer (`renderMarkdownBlocks`)
/// and checks which attachment kind ends up in the attributed string.
@MainActor
final class MapAttachmentRenderingTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/maps/fixtures/\(name)")
        return try String(contentsOf: root, encoding: .utf8)
    }

    private func attachments(forMarkdown markdown: String) -> [NSTextAttachment] {
        let rendered = renderMarkdownBlocks([BlockNode](markdown: markdown))
        var found: [NSTextAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            if let a = value as? NSTextAttachment { found.append(a) }
        }
        return found
    }

    private func mapFence(_ body: String) -> String {
        "Here is the route:\n\n```map\n\(body.trimmingCharacters(in: .whitespacesAndNewlines))\n```\n"
    }

    func testValidMapFenceRendersMapAttachment() throws {
        let found = attachments(forMarkdown: mapFence(try fixture("block_valid.json")))
        XCTAssertEqual(found.count, 1)
        let map = try XCTUnwrap(found.first as? MapAttachment)
        XCTAssertEqual(map.block.routes, ["senko://maps/r_0123456789ab.json"])
        XCTAssertEqual(map.block.pins.map(\.title), ["Zócalo", "Bellas Artes"])
    }

    func testForeignRefMapFenceStillRendersPinsOnlyMap() throws {
        let found = attachments(forMarkdown: mapFence(try fixture("block_foreign_ref.json")))
        let map = try XCTUnwrap(found.first as? MapAttachment)
        XCTAssertTrue(map.block.routes.isEmpty)
        XCTAssertEqual(map.block.pins.map(\.title), ["Zócalo"])
    }

    func testMapFenceLanguageIsCaseInsensitive() throws {
        let body = try fixture("block_valid.json").trimmingCharacters(in: .whitespacesAndNewlines)
        for lang in ["Map", "MAP"] {
            let found = attachments(forMarkdown: "```\(lang)\n\(body)\n```\n")
            XCTAssertTrue(found.first is MapAttachment, lang)
        }
    }

    func testPartialMapFenceFallsBackToCodeBlock() throws {
        let found = attachments(forMarkdown: mapFence(try fixture("block_partial.txt")))
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first is CodeBlockAttachment)
        XCTAssertFalse(found.first is MapAttachment)
    }

    func testInvalidJSONMapFenceFallsBackToCodeBlock() {
        let found = attachments(forMarkdown: mapFence("not json at all"))
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first is CodeBlockAttachment)
    }

    func testNonMapFenceWithMapJSONStaysCodeBlock() throws {
        let body = try fixture("block_valid.json")
        let found = attachments(forMarkdown: "```json\n\(body)\n```\n")
        XCTAssertTrue(found.first is CodeBlockAttachment)
    }

    func testMapAttachmentHasFixedCardHeight() throws {
        let block = try XCTUnwrap(MapBlock.parse(try fixture("block_valid.json")))
        let attachment = MapAttachment(block: block)
        let bounds = attachment.attachmentBounds(for: nil,
                                                 proposedLineFragment: CGRect(x: 0, y: 0, width: 320, height: 20),
                                                 glyphPosition: .zero, characterIndex: 0)
        XCTAssertEqual(bounds.width, 320)
        XCTAssertEqual(bounds.height, MapAttachment.cardHeight)
        let view = attachment.makeView(width: 320)
        XCTAssertEqual(view.frame.size, CGSize(width: 320, height: MapAttachment.cardHeight))
    }

    func testCardViewKeepsItsHostingControllerWithoutSafeArea() throws {
        let block = try XCTUnwrap(MapBlock.parse(try fixture("block_valid.json")))
        let container = try XCTUnwrap(MapAttachment(block: block).makeView(width: 320) as? CardContainerView)
        let host = try XCTUnwrap(container.host as? UIHostingController<AnyView>)
        XCTAssertTrue(host.view.superview === container)
        XCTAssertEqual(host.safeAreaRegions, [])
    }

    func testOpenPresentsFullScreenFromNearestViewController() throws {
        let block = try XCTUnwrap(MapBlock.parse(try fixture("block_valid.json")))
        let presenter = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = presenter
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let container = try XCTUnwrap(MapAttachment(block: block).makeView(width: 358) as? CardContainerView)
        presenter.view.addSubview(container)

        container.presentFullScreen(ChatMapFullScreenView(model: ChatMapModel(block: block)))

        // The view is wrapped with the card's source, so only the type's name can be checked.
        let presented = try XCTUnwrap(presenter.presentedViewController)
        XCTAssertTrue(String(describing: type(of: presented)).contains("ChatMapFullScreenView"))
        XCTAssertEqual(presented.modalPresentationStyle, .fullScreen)
        // Must not present from the card's own (detached) hosting controller.
        XCTAssertNil(container.host?.presentedViewController)
    }

    func testMapFenceKeepsFollowingCodeBlockIndexStable() throws {
        let valid = try fixture("block_valid.json").trimmingCharacters(in: .whitespacesAndNewlines)
        let partial = try fixture("block_partial.txt").trimmingCharacters(in: .whitespacesAndNewlines)
        func codeIndex(_ mapBody: String) -> Int? {
            attachments(forMarkdown: "```map\n\(mapBody)\n```\n\n```swift\nlet x = 1\n```\n")
                .compactMap { ($0 as? CodeBlockAttachment)?.language == "swift" ? ($0 as? CodeBlockAttachment)?.blockIndex : nil }
                .first
        }
        XCTAssertEqual(codeIndex(partial), 1)
        XCTAssertEqual(codeIndex(valid), 1)
    }
}
