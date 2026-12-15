import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/receipt/fixtures (Android: ReceiptBlockTest).
final class ReceiptBlockTests: XCTestCase {
    private func int64(_ v: Any?) -> Int64? { (v as? NSNumber)?.int64Value }

    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("receipt") {
            let b = ReceiptBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.title, e.fixtureString("title"), c.name)
            XCTAssertEqual(block.currency, e.fixtureString("currency"), c.name)
            XCTAssertEqual(block.decimals, (e["decimals"] as? NSNumber)?.intValue, c.name)
            let items = try XCTUnwrap(e["items"] as? [[Any]], c.name)
            XCTAssertEqual(block.items.count, items.count, c.name)
            for (k, it) in items.enumerated() where k < block.items.count {
                let item = block.items[k]
                XCTAssertEqual(item.name, it[0] as? String, "\(c.name) #\(k)")
                XCTAssertEqual(item.qtyMilli, int64(it[1]), "\(c.name) #\(k)")
                XCTAssertEqual(item.priceMinor, int64(it[2]), "\(c.name) #\(k)")
                XCTAssertEqual(item.line, int64(it[3]), "\(c.name) #\(k)")
            }
            XCTAssertEqual(block.taxHundredths, int64(e["tax_h"]), c.name)
            XCTAssertEqual(block.taxIncluded, e["tax_included"] as? Bool, c.name)
            XCTAssertEqual(block.tipHundredths, int64(e["tip_h"]), c.name)
            XCTAssertEqual(block.split, (e["split"] as? NSNumber)?.intValue, c.name)
            let t = ReceiptMath.totals(block)
            XCTAssertEqual(t, ReceiptTotals(subtotal: int64(e["subtotal"]) ?? -1, tax: int64(e["tax"]) ?? -1, tip: int64(e["tip"]) ?? -1,
                                            total: int64(e["total"]) ?? -1, each: int64(e["each"]) ?? -1), c.name)
            for (k, a) in try XCTUnwrap(e["adjust"] as? [[Any]], c.name).enumerated() {
                let at = ReceiptMath.totals(block, tipHundredths: int64(a[0]), split: (a[1] as? NSNumber)?.intValue)
                XCTAssertEqual([at.tip, at.total, at.each], [int64(a[2]), int64(a[3]), int64(a[4])].compactMap { $0 }, "\(c.name) adjust #\(k)")
            }
        }
    }

    func testDivCases() throws {
        for entry in try SharedBlockFixtures.cases("receipt", "div_cases.json") {
            let c = try XCTUnwrap(entry as? [Any])
            XCTAssertEqual(ReceiptMath.div(try XCTUnwrap(int64(c[0])), try XCTUnwrap(int64(c[1]))), int64(c[2]), "\(c)")
        }
    }

    func testScaledCases() throws {
        for entry in try SharedBlockFixtures.cases("receipt", "scaled_cases.json") {
            let c = try XCTUnwrap(entry as? [Any])
            let x = try XCTUnwrap(c[0] as? NSNumber).doubleValue
            let places = try XCTUnwrap(c[1] as? NSNumber).intValue
            XCTAssertEqual(ReceiptMath.scaled(x, places: places), int64(c[2]), "\(c)")
        }
    }

    func testDisplayHelpers() throws {
        var b = try XCTUnwrap(ReceiptBlock.parse(#"{"items":[{"name":"A","price":1}],"tip_percent":12.5,"tax_percent":8.25}"#))
        XCTAssertEqual(ReceiptCardModel.tipChoices(b), [0, 1000, 1250, 1500, 1800, 2000])
        XCTAssertEqual(ReceiptCardModel.percentText(825), "8.25%")
        XCTAssertEqual(ReceiptCardModel.percentText(1600), "16%")
        XCTAssertEqual(ReceiptCardModel.percentText(0), "0%")
        XCTAssertNil(ReceiptCardModel.qtyText(1000))
        XCTAssertEqual(ReceiptCardModel.qtyText(1250), "1.25")
        XCTAssertEqual(ReceiptCardModel.qtyText(2000), "2")
        XCTAssertEqual(ReceiptCardModel.cardHeight(for: b), 12 + 32 + 22 + 8 + 20 + 20 + 48 + 28 + 36)
        b.tipHundredths = 1500
        XCTAssertEqual(ReceiptCardModel.tipChoices(b), [0, 1000, 1500, 1800, 2000])
        let usd = try XCTUnwrap(ReceiptBlock.parse(#"{"currency":"USD","items":[{"name":"A","price":1}]}"#))
        XCTAssertEqual(ReceiptCardModel.moneyText(123_456, block: usd, locale: Locale(identifier: "en_US")), "$1,234.56")
    }

    @MainActor
    func testStateRecomputesTotals() throws {
        let b = try XCTUnwrap(ReceiptBlock.parse(#"{"items":[{"name":"A","price":100}],"split":2}"#))
        let state = ReceiptCardState(block: b)
        XCTAssertEqual(state.totals.each, 5000)
        state.tipHundredths = 2000
        state.people = 4
        XCTAssertEqual(state.totals.total, 12000)
        XCTAssertEqual(state.totals.each, 3000)
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "receipt") == ReceiptBlockRenderer.self)
    }
}
