import XCTest
@testable import Senko

final class RichCardSummaryTests: XCTestCase {
    private let stock = #"{"v":1,"symbol":"AAPL","name":"Apple Inc.","price":227.52,"change":-1.84,"change_percent":-0.8,"currency":"USD","checked_at":"2026-10-12T10:00:00Z","stats":[{"label":"Open","value":"229.10"}]}"#

    func testAStockCardReadsAsItsPriceAndChange() throws {
        let block = try XCTUnwrap(StockBlock.parse(stock))
        let summary = try XCTUnwrap(RichCardSummary.make(language: "stock", body: stock))
        XCTAssertEqual(summary.title, "AAPL")
        XCTAssertEqual(summary.headline, StockCardModel.priceText(block))
        XCTAssertEqual(summary.caption, StockCardModel.changeText(block))
        XCTAssertEqual(summary.rows, [.init(label: "Open", value: "229.10")])
        XCTAssertEqual(summary.asOf, block.checkedAt)
        XCTAssertTrue(summary.text.hasPrefix("AAPL\n\(StockCardModel.priceText(block))"))
    }

    func testACardWithNoSummaryOrABrokenBodyHasNone() {
        XCTAssertNil(RichCardSummary.make(language: "map", body: "{}"))
        XCTAssertNil(RichCardSummary.make(language: "stock", body: "{"))
    }

    func testEveryPromptExampleWithAFullScreenHasASummary() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../shared/blocks").standardizedFileURL
        var checked = 0
        for language in ["agenda", "chart", "checklist", "health", "home", "receipt", "recipe", "score", "sense", "stock", "table", "track", "trip", "weather"] {
            for file in ["\(language)/fixtures/valid.json", "prompt_examples/\(language).json"] {
                guard let data = try? Data(contentsOf: root.appendingPathComponent(file)) else { continue }
                let bodies: [String]
                if let list = try? JSONSerialization.jsonObject(with: data) as? [Any] {
                    bodies = try list.map { item in
                        let value = (item as? [String: Any])?["block"] ?? (item as? [String: Any])?["body"] ?? item
                        if let text = value as? String { return text }
                        return String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
                    }
                } else {
                    bodies = [String(decoding: data, as: UTF8.self)]
                }
                for body in bodies where RichBlockRegistry.attachment(language: language, body: body, context: RichBlockContext()) != nil {
                    let summary = try XCTUnwrap(RichCardSummary.make(language: language, body: body), "\(language): \(body.prefix(80))")
                    XCTAssertFalse(summary.title.isEmpty, language)
                    XCTAssertFalse(summary.headline.isEmpty, language)
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 10)
    }
}

final class SenkoPinnedCardStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "SenkoPinnedCardStoreTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func card(_ subject: String, headline: String = "1", asOf: Date? = nil, pinnedAt: Date = Date(timeIntervalSince1970: 0)) -> SenkoPinnedCard {
        SenkoPinnedCard(id: SenkoPinnedCard.identifier(language: "stock", subject: subject), language: "stock", title: subject,
                        symbol: "chart.line.uptrend.xyaxis", headline: headline, caption: nil, rows: [], asOf: asOf, sessionId: "s1", pinnedAt: pinnedAt)
    }

    func testTheSameSubjectKeepsOneIdWhateverItsCase() {
        XCTAssertEqual(SenkoPinnedCard.identifier(language: "stock", subject: "AAPL"), SenkoPinnedCard.identifier(language: "stock", subject: "aapl"))
        XCTAssertNotEqual(SenkoPinnedCard.identifier(language: "stock", subject: "AAPL"), SenkoPinnedCard.identifier(language: "weather", subject: "AAPL"))
    }

    func testPinningAgainReplacesThePinAndPutsItFirst() {
        SenkoPinnedCardStore.pin(card("AAPL"), in: defaults)
        SenkoPinnedCardStore.pin(card("MSFT"), in: defaults)
        SenkoPinnedCardStore.pin(card("AAPL", headline: "2"), in: defaults)
        XCTAssertEqual(SenkoPinnedCardStore.cards(in: defaults).map(\.title), ["AAPL", "MSFT"])
        XCTAssertEqual(SenkoPinnedCardStore.cards(in: defaults).first?.headline, "2")
        SenkoPinnedCardStore.unpin(card("AAPL").id, in: defaults)
        XCTAssertEqual(SenkoPinnedCardStore.cards(in: defaults).map(\.title), ["MSFT"])
    }

    func testOnlyTheNewestPinsAreKept() {
        for index in 0..<(SenkoPinnedCardStore.maxCards + 3) { SenkoPinnedCardStore.pin(card("S\(index)"), in: defaults) }
        let kept = SenkoPinnedCardStore.cards(in: defaults)
        XCTAssertEqual(kept.count, SenkoPinnedCardStore.maxCards)
        XCTAssertEqual(kept.first?.title, "S\(SenkoPinnedCardStore.maxCards + 2)")
    }

    func testARefreshedCardUpdatesItsPinAndAnOlderOneDoesNot() {
        let noon = Date(timeIntervalSince1970: 1_000_000)
        SenkoPinnedCardStore.pin(card("MSFT"), in: defaults)
        SenkoPinnedCardStore.pin(card("AAPL", headline: "1", asOf: noon), in: defaults)
        SenkoPinnedCardStore.pin(card("NVDA"), in: defaults)

        XCTAssertFalse(SenkoPinnedCardStore.refresh(card("AAPL", headline: "old", asOf: noon.addingTimeInterval(-60)), in: defaults))
        XCTAssertFalse(SenkoPinnedCardStore.refresh(card("TSLA", headline: "x", asOf: noon), in: defaults), "not pinned")
        XCTAssertTrue(SenkoPinnedCardStore.refresh(card("AAPL", headline: "2", asOf: noon.addingTimeInterval(60), pinnedAt: noon), in: defaults))

        let cards = SenkoPinnedCardStore.cards(in: defaults)
        XCTAssertEqual(cards.map(\.title), ["NVDA", "AAPL", "MSFT"], "a refresh keeps the pin's place")
        XCTAssertEqual(cards[1].headline, "2")
        XCTAssertEqual(cards[1].pinnedAt, Date(timeIntervalSince1970: 0), "and its pin date")
    }

    func testAPinOpensItsChat() {
        XCTAssertEqual(card("AAPL").link.absoluteString, "senko://session/s1")
        var loose = card("AAPL")
        loose.sessionId = nil
        XCTAssertEqual(loose.link.absoluteString, "senko://cards")
    }
}
