import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/fixtures/fence_repair_cases.json (Android: RichBlockFencesTest).
final class RichBlockFencesTests: XCTestCase {
    func testRepairCases() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/fixtures/fence_repair_cases.json")
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let languages = Set(try XCTUnwrap(obj["languages"] as? [String]))
        for (i, c) in try XCTUnwrap(obj["cases"] as? [[String]]).enumerated() {
            let repaired = RichBlockFences.repair(c[0], languages: languages)
            XCTAssertEqual(repaired, c[1], "case \(i)")
            XCTAssertEqual(RichBlockFences.repair(repaired, languages: languages), repaired, "case \(i) is idempotent")
        }
    }

    func testOneLineCardRendersAsCard() {
        XCTAssertTrue(RichBlockFences.registeredLanguages.contains("score"))
        let blocks = MarkdownContent(#"```score {"home":{"name":"H","score":1},"away":{"name":"A","score":0}}```"#).blocks
        guard case .codeBlock(let info, let content)? = blocks.first else { return XCTFail("expected a fenced block, got \(blocks)") }
        XCTAssertEqual(info, "score")
        XCTAssertNotNil(ScoreBlock.parse(content))
    }
}
