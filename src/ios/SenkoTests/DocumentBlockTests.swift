import XCTest
@testable import Senko

/// The ```document card in chat (src/shared/blocks/document/README.md), pinned by its shared fixtures.
/// Android mirror: DocumentBlockTest.kt (Task 5).
final class DocumentBlockTests: XCTestCase {
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/blocks/document/fixtures")

    private func fixture(_ name: String) throws -> String {
        try String(contentsOf: Self.folder.appendingPathComponent(name), encoding: .utf8)
    }

    @MainActor private func card(_ body: String) -> DocumentAttachment? {
        RichBlockRegistry.attachment(language: "document", body: body, context: RichBlockContext()) as? DocumentAttachment
    }

    @MainActor func testEverySharedCaseThroughTheRegistry() throws {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(fixture("cases.json").utf8)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 40)
        for c in cases {
            let name = c["name"] as! String
            let body = c["body"] as! String
            XCTAssertEqual(DocumentBlock.parse(body) != nil, c["valid"] as! Bool, name)
            guard c["valid"] as! Bool else {
                XCTAssertNil(card(body), "\(name) renders as a code block")
                continue
            }
            let block = try XCTUnwrap(card(body)?.block, name)
            XCTAssertEqual(block.title, c["title"] as? String, name)
            XCTAssertEqual(block.preview, c["preview"] as? String, name)
            XCTAssertEqual(block.words, c["words"] as? Int, name)
            XCTAssertEqual(block.link?.absoluteString, c["link"] as? String, name)
        }
    }

    @MainActor func testValidAndMinimalFixtures() throws {
        try requireEnglishStrings()
        let valid = try XCTUnwrap(DocumentBlock.parse(fixture("valid.json")))
        XCTAssertEqual(valid, DocumentBlock(path: "/var/senko/shared/Documents/Q3 Report.docx", title: "Q3 Report",
                                            preview: "Revenue grew…", words: 523))
        XCTAssertEqual(valid.link?.absoluteString, "senko://shared/Documents/Q3%20Report.docx")
        XCTAssertEqual(DocumentBlockModel.wordsText(523), "523 words")
        XCTAssertEqual(DocumentBlockModel.wordsText(1), "1 word")
        XCTAssertNil(DocumentBlockModel.wordsText(nil))
        let minimal = try XCTUnwrap(DocumentBlock.parse(fixture("minimal.json")))
        XCTAssertEqual(minimal, DocumentBlock(path: "/var/senko/shared/Documents/Notes.docx", title: "Notes", preview: nil, words: nil))
    }

    @MainActor func testMaxBytesIs4096() {
        XCTAssertEqual(DocumentBlock.maxBytes, 4096)
        XCTAssertEqual(DocumentBlockRenderer.maxBytes, 4096)
        let head = #"{"v":1,"path":"/var/senko/shared/Documents/a.docx","pad":""#
        let tail = #""}"#
        let fits = head + String(repeating: "x", count: 4096 - head.utf8.count - tail.utf8.count) + tail
        XCTAssertEqual(fits.utf8.count, 4096)
        XCTAssertNotNil(card(fits))
        let over = head + String(repeating: "x", count: 4097 - head.utf8.count - tail.utf8.count) + tail
        XCTAssertEqual(over.utf8.count, 4097)
        XCTAssertNil(card(over))
    }

    @MainActor func testTheRendererIsRegisteredWithAFixedHeight() throws {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "document") == DocumentBlockRenderer.self)
        XCTAssertTrue(RichBlockRegistry.renderer(for: "DOCUMENT") == DocumentBlockRenderer.self)
        XCTAssertEqual(DocumentBlockRenderer.language, DocsCard.language)
        let attachment = try XCTUnwrap(card(fixture("valid.json")))
        XCTAssertEqual(attachment.cardHeight, 150)   // the footer holds the 48 Style Open button
        XCTAssertEqual(attachment.language, "document")
    }
}
