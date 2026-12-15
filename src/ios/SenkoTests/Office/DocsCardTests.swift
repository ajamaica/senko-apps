import XCTest
@testable import Senko

/// The `document` card (src/shared/blocks/document/README.md), pinned by its fixtures.
/// Android mirror: DocsCardTest.kt.
final class DocsCardTests: XCTestCase {
    private static let folder = OfficeFixtures.root.deletingLastPathComponent().appendingPathComponent("blocks/document/fixtures")

    private func fixture(_ name: String) throws -> String {
        try String(contentsOf: Self.folder.appendingPathComponent(name), encoding: .utf8)
    }

    func testSharedCases() throws {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(fixture("cases.json").utf8)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        let names = Set(cases.compactMap { $0["name"] as? String })
        for required in ["dot-dot", "subfolder", "workspace", "upper-case extension", "4096 bytes", "4097 bytes", "v 2"] {
            XCTAssertTrue(names.contains(required), required)
        }
        for c in cases {
            let name = c["name"] as! String
            let card = DocsCard.parse(c["body"] as! String)
            guard c["valid"] as! Bool else {
                XCTAssertNil(card, name)
                continue
            }
            guard let card else { XCTFail("\(name) should be valid"); continue }
            XCTAssertEqual(card.title, c["title"] as? String, name)
            XCTAssertEqual(card.preview, c["preview"] as? String, name)
            XCTAssertEqual(card.words, c["words"] as? Int, name)
            XCTAssertEqual(card.link, c["link"] as? String, name)
        }
    }

    func testValidAndMinimalFixtures() throws {
        let valid = try XCTUnwrap(DocsCard.parse(fixture("valid.json")))
        XCTAssertEqual(valid, DocsCard.Card(path: "/var/senko/shared/Documents/Q3 Report.docx", title: "Q3 Report",
                                            preview: "Revenue grew…", words: 523))
        XCTAssertEqual(valid.link, "senko://shared/Documents/Q3%20Report.docx")
        XCTAssertEqual(DocsCard.parse(try fixture("minimal.json")),
                       DocsCard.Card(path: "/var/senko/shared/Documents/Notes.docx", title: "Notes", preview: nil, words: nil))
    }


    func testFenceTextIsExact() {
        // The body's plain text as the core gives it (WD_OUTLINE's plainText): paragraphs and cells, joined by spaces.
        let plainText = "Say \"hi\" to\\all Café\u{1} end"
        XCTAssertEqual(DocsCard.fence(path: "/var/senko/shared/Documents/A.docx", title: " A ", plainText: plainText),
                       "```document\n{\"v\":1,\"path\":\"/var/senko/shared/Documents/A.docx\",\"title\":\"A\","
                       + "\"preview\":\"Say \\\"hi\\\" to\\\\all Café\\u0001 end\",\"words\":5}\n```")
        XCTAssertEqual(DocsCard.fence(path: "/var/senko/shared/Documents/Empty.docx", title: "", plainText: ""),
                       "```document\n{\"v\":1,\"path\":\"/var/senko/shared/Documents/Empty.docx\",\"title\":\"Empty\",\"words\":0}\n```")
    }

    func testFenceOutputParsesBackUnderEveryRule() throws {
        let long = String(repeating: "word ", count: 100) + "😀" + String(repeating: "x", count: 200)
        let texts = ["", "Plain body text", "Say \"hi\" to\\all\u{7} end", long, "Café 😀 \u{2028} tabs\tand\nlines"]
        let titles = ["Report", "  padded  ", "", String(repeating: "t", count: 119) + " 😀😀", "\"quoted\" \\ \u{7}"]
        for text in texts {
            for title in titles {
                let path = "/var/senko/shared/Documents/Doc.docx"
                let fence = DocsCard.fence(path: path, title: title, plainText: text)
                XCTAssertTrue(fence.hasPrefix("```\(DocsCard.language)\n") && fence.hasSuffix("\n```"))
                let body = String(fence.dropFirst(12).dropLast(4))
                XCTAssertFalse(body.contains("\n"))
                let card = try XCTUnwrap(DocsCard.parse(body), title)
                XCTAssertEqual(card.path, path)
                XCTAssertEqual(card.words, DocsCard.words(plainText: text))
                XCTAssertLessThanOrEqual(card.preview?.unicodeScalars.count ?? 0, 280)
                XCTAssertLessThanOrEqual(card.title.unicodeScalars.count, 120)
            }
        }
    }
}
