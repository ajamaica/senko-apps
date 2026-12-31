import SwiftUI
import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/checkout/fixtures (Android: CheckoutBlockTest).
final class CheckoutBlockTests: XCTestCase {
    private func int64(_ v: Any?) -> Int64? { (v as? NSNumber)?.int64Value }

    func testFixtureCases() throws {
        let cases = try SharedBlockFixtures.blockCases("checkout")
        XCTAssertGreaterThanOrEqual(cases.count, 22)
        for c in cases {
            let b = CheckoutBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.url.absoluteString, e.fixtureString("url"), c.name)
            XCTAssertEqual(block.host, e.fixtureString("host"), c.name)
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
            XCTAssertEqual(block.totalMinor, int64(e["total_minor"]), c.name)
            XCTAssertEqual(block.note, e.fixtureString("note"), c.name)
        }
    }

    func testURLIsTrimmedAndSchemeIsCaseInsensitive() throws {
        let block = try XCTUnwrap(CheckoutBlock.parse(#"{"url":"  HTTPS://Shop.example.com:443/c?a=1#pay \n"}"#))
        XCTAssertEqual(block.url.absoluteString, "HTTPS://Shop.example.com:443/c?a=1#pay")
        XCTAssertEqual(block.host, "shop.example.com")
    }

    func testOwnHosts() {
        for host in ["senko.computer", "usesenko.com", "a.senko.computer", "a.b.usesenko.com"] {
            XCTAssertTrue(CheckoutBlock.isOwnHost(host), host)
        }
        for host in ["mysenko.computer", "myusesenko.com", "usesenko.com.evil.example", "shop.example.com"] {
            XCTAssertFalse(CheckoutBlock.isOwnHost(host), host)
        }
    }

    func testLargestBody() throws {
        let head = #"{"url":"https://a.example/c","x":""#, tail = #""}"#
        let room = CheckoutBlock.maxBytes - head.utf8.count - tail.utf8.count
        XCTAssertNotNil(CheckoutBlock.parse(head + String(repeating: "x", count: room) + tail), "exactly 4096 bytes")
        XCTAssertNil(CheckoutBlock.parse(head + String(repeating: "x", count: room + 1) + tail))
    }

    func testCardModel() throws {
        let url = #""url":"https://shop.example.com/c""#
        let bare = try XCTUnwrap(CheckoutBlock.parse("{\(url)}"))
        XCTAssertEqual(CheckoutCardModel.heading(bare), "Ready to pay")
        XCTAssertEqual(CheckoutCardModel.totalText(bare), "Total shown at checkout")
        XCTAssertEqual(CheckoutCardModel.moreItems(bare), 0)

        let items = (1...12).map { #"{"name":"i\#($0)","price":1}"# }.joined(separator: ",")
        let full = try XCTUnwrap(CheckoutBlock.parse(#"{\#(url),"title":"Coffee order","items":[\#(items)],"total":51.5,"currency":"USD","note":"Hi"}"#))
        XCTAssertEqual(CheckoutCardModel.heading(full), "Coffee order")
        XCTAssertEqual(CheckoutCardModel.totalText(full, locale: Locale(identifier: "en_US")), "$51.50")
        XCTAssertEqual(CheckoutCardModel.moreItems(full), 7, "ten kept, three shown")

        // Three item rows, the "more" row and the note are what the full card adds.
        XCTAssertEqual(CheckoutCardModel.cardHeight(for: full) - CheckoutCardModel.cardHeight(for: bare),
                       ReceiptCardModel.itemHeight * 4 + CheckoutCardModel.noteHeight)
    }

    func testSummaryNamesTheShop() throws {
        let titled = try XCTUnwrap(RichCardSummary.make(language: "checkout", body: #"{"url":"https://shop.example.com/c","title":"Coffee order"}"#))
        XCTAssertEqual(titled.title, "Coffee order")
        XCTAssertEqual(titled.headline, "shop.example.com")
        let bare = try XCTUnwrap(RichCardSummary.make(language: "checkout", body: #"{"url":"https://shop.example.com/c"}"#))
        XCTAssertEqual(bare.title, "Ready to pay")
        XCTAssertNil(RichCardSummary.make(language: "checkout", body: #"{"url":"http://shop.example.com/c"}"#))
    }

    /// Bidi rules would show `1-shop.com` as `shop.com-1` in Arabic; the line must draw the same in both directions.
    @MainActor
    func testHostDrawsTheSameInRightToLeft() throws {
        func drawn(_ view: some View, _ direction: LayoutDirection) throws -> Data {
            let renderer = ImageRenderer(content: view.environment(\.layoutDirection, direction))
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        let host = "1-shop.example.com"
        XCTAssertEqual(try drawn(CheckoutHostLine(host: host), .rightToLeft), try drawn(CheckoutHostLine(host: host), .leftToRight))
        XCTAssertNotEqual(try drawn(Text(verbatim: host), .rightToLeft), try drawn(Text(verbatim: host), .leftToRight),
                          "plain text is reordered, so this test can fail")
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "CHECKOUT") == CheckoutBlockRenderer.self)
        XCTAssertNotNil(RichBlockRegistry.attachment(language: "checkout", body: #"{"url":"https://a.example/c"}"#, context: RichBlockContext()))
    }

    func testNotInGroupChat() {
        XCTAssertFalse(PeopleChatSenko.cardLanguages.contains("checkout"))
    }
}
