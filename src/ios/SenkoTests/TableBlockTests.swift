import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/table/fixtures (Android: TableBlockTest).
final class TableBlockTests: XCTestCase {
    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("table") {
            let b = TableBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.title, e.fixtureString("title"), c.name)
            XCTAssertEqual(block.columns, e["columns"] as? [String], c.name)
            XCTAssertEqual(block.rows, e["rows"] as? [[String]], c.name)
            XCTAssertEqual(block.highlight, (e["highlight"] as? NSNumber)?.intValue, c.name)
        }
    }

    func testNumberCases() throws {
        for entry in try SharedBlockFixtures.cases("table", "number_cases.json") {
            let c = try XCTUnwrap(entry as? [Any])
            let n = try XCTUnwrap(c[0] as? NSNumber).doubleValue
            XCTAssertEqual(TableBlock.numberText(n), c[1] as? String, "number \(n)")
        }
    }

    func testInlineLayout() throws {
        let small = try XCTUnwrap(TableBlock.parse(#"{"columns":["A","B"],"rows":[["1","2"]]}"#))
        XCTAssertFalse(TableCardModel.hasMore(small))
        XCTAssertEqual(TableCardModel.cardHeight(for: small), 32 + 28 * 2 + 8)
        let wide = try XCTUnwrap(TableBlock.parse(#"{"columns":["A","B","C","D","E"],"rows":[["1"],["2"],["3"],["4"],["5"],["6"]]}"#))
        XCTAssertTrue(TableCardModel.hasMore(wide))
        XCTAssertEqual(TableCardModel.visibleColumns(wide), 4)
        XCTAssertEqual(TableCardModel.visibleRows(wide), 5)
        XCTAssertEqual(TableCardModel.cardHeight(for: wide), 32 + 28 * 6 + 28 + 8)
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "TABLE") == TableBlockRenderer.self)
    }
}
