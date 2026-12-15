import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/stock/fixtures (Android: StockBlockTest).
final class StockBlockTests: XCTestCase {
    private func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }
    private func dbl(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("stock") {
            let b = StockBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.kind.rawValue, e.fixtureString("kind"), c.name)
            XCTAssertEqual(block.symbol, e.fixtureString("symbol"), c.name)
            XCTAssertEqual(block.name, e.fixtureString("name"), c.name)
            XCTAssertEqual(block.exchange, e.fixtureString("exchange"), c.name)
            XCTAssertEqual(block.currency, e.fixtureString("currency"), c.name)
            XCTAssertEqual(block.range, e.fixtureString("range"), c.name)
            XCTAssertEqual(block.market?.rawValue, e.fixtureString("market"), c.name)
            XCTAssertEqual(block.sourceURL?.absoluteString, e.fixtureString("source_url"), c.name)
            XCTAssertEqual(block.price, dbl(e["price"]), c.name)
            XCTAssertEqual(block.change, dbl(e["change"]), c.name)
            XCTAssertEqual(block.changePercent, dbl(e["change_percent"]), c.name)
            XCTAssertEqual(ms(block.checkedAt), (e["checked_at_ms"] as? NSNumber)?.int64Value, c.name)
            let points = try XCTUnwrap(e["points"] as? [[Any]], c.name)
            XCTAssertEqual(block.points.map { ms($0.time) }, points.compactMap { ($0[0] as? NSNumber)?.int64Value }, c.name)
            XCTAssertEqual(block.points.map(\.value), points.compactMap { dbl($0[1]) }, c.name)
            let stats = try XCTUnwrap(e["stats"] as? [[String]], c.name)
            XCTAssertEqual(block.stats, stats.map { StockStat(label: $0[0], value: $0[1]) }, c.name)
            XCTAssertEqual(block.direction.rawValue, e.fixtureString("direction"), c.name)
            XCTAssertEqual(block.decimals, (e["decimals"] as? NSNumber)?.intValue, c.name)
            XCTAssertEqual(block.refreshPrompt, e.fixtureString("refresh"), c.name)
        }
    }

    func testChartHeightAndText() throws {
        let one = try XCTUnwrap(StockBlock.parse(#"{"symbol":"X","price":1,"checked_at":"2026-10-12T12:00:00Z","points":[["2026-10-12T12:00:00Z",1]]}"#))
        XCTAssertEqual(StockCardModel.cardHeight(for: one), 12 + 36 + 34 + 20 + 16 + 48)
        var two = try XCTUnwrap(StockBlock.parse(#"{"symbol":"X","price":1,"checked_at":"2026-10-12T12:00:00Z","points":[["2026-10-12T11:00:00Z",2],["2026-10-12T12:00:00Z",4],["2026-10-12T12:30:00Z",3]]}"#))
        XCTAssertEqual(StockCardModel.cardHeight(for: two), 12 + 36 + 34 + 20 + 48 + 16 + 48)
        XCTAssertEqual(StockCardModel.normalized(two), [0, 1, 0.5])
        two.points = two.points.map { StockPoint(time: $0.time, value: 7) }
        XCTAssertEqual(StockCardModel.normalized(two), [0.5, 0.5, 0.5])
        let us = Locale(identifier: "en_US")
        let aapl = try XCTUnwrap(StockBlock.parse(#"{"symbol":"AAPL","currency":"USD","price":227.52,"change":-1.84,"change_percent":-0.8,"checked_at":"2026-10-12T12:00:00Z"}"#))
        XCTAssertEqual(StockCardModel.priceText(aapl, locale: us), "$227.52")
        XCTAssertEqual(StockCardModel.changeText(aapl, locale: us), "▼ -1.84 (-0.80%)")
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "stock") == StockBlockRenderer.self)
    }
}
