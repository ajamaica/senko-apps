import SwiftUI
import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/checkout/fixtures (Android: CheckoutBlockTest).
final class CheckoutBlockTests: XCTestCase {
    private func int64(_ v: Any?) -> Int64? { (v as? NSNumber)?.int64Value }

    func testFixtureCases() throws {
        let cases = try SharedBlockFixtures.blockCases("checkout")
        XCTAssertGreaterThanOrEqual(cases.count, 29)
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
    }

    /// The height the list gives the card, in a row of `width`, with text at `size`.
    @MainActor private func listHeight(_ block: CheckoutBlock, width: CGFloat, _ size: UIContentSizeCategory) -> CGFloat {
        SenkoType.appSizeCategory = { size }
        return CheckoutAttachment(block: block).attachmentBounds(
            for: nil, proposedLineFragment: CGRect(x: 0, y: 0, width: width, height: 20), glyphPosition: .zero, characterIndex: 0).height
    }

    @MainActor func testTheCardGrowsWithTheText() throws {
        let saved = SenkoType.appSizeCategory
        defer { SenkoType.appSizeCategory = saved }
        let block = try XCTUnwrap(CheckoutBlock.parse(#"{"url":"https://sauce-demo.myshopify.com/c","title":"Bronze sandals","items":[{"name":"Bronze sandals","price":39.99}],"total":39.99,"currency":"GBP","note":"Shipping is added after you enter your address"}"#))
        let heights = [.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge].map { listHeight(block, width: 350, $0) }
        XCTAssertGreaterThan(heights[1], heights[0])
        XCTAssertGreaterThan(heights[2], heights[1] * 1.5)
        XCTAssertGreaterThan(listHeight(block, width: 250, .large), heights[0], "a narrower row wraps more")
    }

    /// At every size, in a wide and a narrow row: the list's height is the drawn card's, the promise and the button's
    /// label take the lines their whole text needs, and all rows fit in the card.
    @MainActor func testNothingOfThePromiseOrTheButtonIsCut() throws {
        let saved = SenkoType.appSizeCategory
        defer { SenkoType.appSizeCategory = saved }
        let block = try XCTUnwrap(CheckoutBlock.parse(#"{"url":"https://sauce-demo.myshopify.com/c","title":"Bronze sandals","items":[{"name":"Bronze sandals","price":39.99}],"total":1239.99,"currency":"GBP","note":"Shipping is added after you enter your address"}"#))
        func drawn(_ view: some View, _ width: CGFloat, _ size: UIContentSizeCategory) -> CGFloat {
            UIHostingController(rootView: view.environment(\.dynamicTypeSize, DynamicTypeSize(senkoCategory: size)))
                .sizeThatFits(in: CGSize(width: width, height: 10_000)).height
        }
        func needed(_ text: String, _ width: CGFloat, emphasis: Bool, _ size: UIContentSizeCategory) -> CGFloat {
            (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                                            attributes: [.font: SenkoType.caption.uiFont(emphasis: emphasis, sizeCategory: size)],
                                            context: nil).height
        }
        for size: UIContentSizeCategory in [.large, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge] {
            for width: CGFloat in [350, 204] {
                let height = listHeight(block, width: width, size)
                let card = CheckoutCardView(block: block, actions: RichCardActions(language: "checkout", messageId: nil, isHistory: false) { _ in .opened })
                XCTAssertEqual(drawn(card.fixedSize(horizontal: false, vertical: true), width, size), height, accuracy: 1)
                let inner = width - 24
                let promise = drawn(CheckoutDirectLine(), inner, size)
                XCTAssertGreaterThanOrEqual(promise, needed("You pay the shop directly. Senko never sees your card.", inner, emphasis: false, size) - 2)
                XCTAssertEqual(drawn(CheckoutDirectLine(error: "Open the chat to use this card."), inner, size), promise)
                let label = drawn(CheckoutPayLabel().senkoType(.caption, emphasis: true), inner - 40, size)
                XCTAssertGreaterThanOrEqual(label, needed("Pay in browser", inner - 40, emphasis: true, size) - 2)
                let host = drawn(CheckoutHostLine(host: block.host), inner, size)
                XCTAssertGreaterThan(height, promise + label + host * 4, "every row has its own room")
            }
        }
    }

    /// Nothing is left empty under the button: 6 of padding and the 4 of its touch area.
    @MainActor func testTheHeightMatchesTheContentAtTheDefaultSize() throws {
        let saved = SenkoType.appSizeCategory
        defer { SenkoType.appSizeCategory = saved }
        let bare = try XCTUnwrap(CheckoutBlock.parse(#"{"url":"https://shop.example.com/c"}"#))
        let height = listHeight(bare, width: 400, .large)
        XCTAssertEqual(height, CheckoutCardModel.leastHeight(for: bare), accuracy: 6)
        let items = (1...12).map { #"{"name":"i\#($0)","price":1}"# }.joined(separator: ",")
        let full = try XCTUnwrap(CheckoutBlock.parse(#"{"url":"https://shop.example.com/c","items":[\#(items)],"note":"Hi"}"#))
        XCTAssertEqual(listHeight(full, width: 400, .large) - height, ReceiptCardModel.itemHeight * 5, accuracy: 1,
                       "three items, the \"more\" row and the note")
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
