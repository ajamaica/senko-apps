import XCTest
@testable import Senko

final class SenkoWatchProjectionTests: XCTestCase {
    private typealias Span = SenkoWatchProtocol.Span

    private func example(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("shared/blocks/prompt_examples/\(name).json"), encoding: .utf8)
    }

    func testMarkdownSignsBecomeStyles() {
        let reply = SenkoWatchProjection.project("## Plan\n\nBuy **milk** and *eggs*, see `list.txt` or [the shop](https://example.com).")
        XCTAssertEqual(reply.blocks.map(\.kind), [.heading, .text])
        XCTAssertEqual(reply.blocks[0].spans, [.init(text: "Plan")])
        XCTAssertEqual(reply.blocks[1].spans, [
            .init(text: "Buy "), .init(text: "milk", style: Span.bold), .init(text: " and "),
            .init(text: "eggs", style: Span.italic), .init(text: ", see "), .init(text: "list.txt", style: Span.code),
            .init(text: " or "), .init(text: "the shop", style: Span.link), .init(text: ".")
        ])
        XCTAssertEqual(reply.plain, "Plan\nBuy milk and eggs, see list.txt or the shop.")
        XCTAssertFalse(reply.plain.contains("*"))
    }

    func testListsKeepMarkersTicksAndNesting() {
        let reply = SenkoWatchProjection.project("3. First\n4. Second\n   - Inner\n\n- [x] Done\n- [ ] Open")
        XCTAssertEqual(reply.blocks.map(\.kind), [.item, .item, .item, .item, .item])
        XCTAssertEqual(reply.blocks.map(\.marker), ["3.", "4.", "•", nil, nil])
        XCTAssertEqual(reply.blocks.map(\.indent), [0, 0, 1, 0, 0])
        XCTAssertEqual(reply.blocks.map(\.done), [nil, nil, nil, true, false])
    }

    func testCodeQuoteAndRule() {
        let reply = SenkoWatchProjection.project("> Careful\n\n---\n\n```swift\nlet a = 1\n```")
        XCTAssertEqual(reply.blocks.map(\.kind), [.quote, .rule, .code])
        XCTAssertEqual(reply.blocks[2].code, "let a = 1")
    }

    func testMarkdownTableBecomesOneGroupPerRow() {
        let reply = SenkoWatchProjection.project("| Model | Price |\n|---|---|\n| Pixel | 799 |\n| iPhone | 829 |")
        XCTAssertEqual(reply.blocks.map(\.kind), [.card, .card])
        XCTAssertEqual(reply.blocks[0].card?.title, "Pixel")
        XCTAssertEqual(reply.blocks[0].card?.rows, [.init(label: "Price", value: "799")])
        XCTAssertEqual(reply.blocks[0].card?.label, "")
    }

    func testCardFenceIsACardNotJSON() throws {
        let body = try example("checklist")
        let reply = SenkoWatchProjection.project("Here you go:\n\n```checklist\n\(body)\n```\n\nAnything else?")
        XCTAssertEqual(reply.blocks.map(\.kind), [.text, .card, .text])
        let card = try XCTUnwrap(reply.blocks[1].card)
        XCTAssertEqual(card.label, "Checklist")
        XCTAssertEqual(card.title, "Packing")
        XCTAssertEqual(card.detail, "1 of 2 done")
        XCTAssertEqual(card.rows, [.init(label: "Charger", done: true), .init(label: "Passport", done: false)])
        XCTAssertFalse(reply.plain.contains("{"))
        XCTAssertTrue(reply.plain.contains("Packing"))
    }

    func testCardWrittenOnOneLineIsStillACard() throws {
        let reply = SenkoWatchProjection.project("```choices \(try example("choices"))```")
        let card = try XCTUnwrap(reply.blocks.first?.card)
        XCTAssertEqual(card.title, "Which flight should I book?")
        XCTAssertEqual(card.rows, [
            .init(label: "8:05 AM · 120 EUR", send: "Book the 8:05 flight"),
            .init(label: "1:30 PM · 95 EUR", send: "1:30 PM · 95 EUR")
        ])
    }

    func testEveryPromptExampleFillsItsCard() throws {
        for name in ["artifact", "chart", "checklist", "choices", "clock", "contact", "countdown", "receipt",
                     "recipe", "score", "stock", "table", "track", "trip"] {
            let card = WatchCards.card(language: name, body: try example(name))
            XCTAssertNotEqual(card.note, WatchCards.onPhoneNote, name)
            XCTAssertFalse(card.label.isEmpty, name)
            XCTAssertFalse(card.icon.isEmpty, name)
            XCTAssertTrue(card.title != nil || card.value != nil || !(card.rows ?? []).isEmpty, name)
        }
    }

    func testCardFigures() throws {
        let checkout = WatchCards.card(language: "checkout", body: #"{"url":"https://Shop.example.com/c","title":"Coffee order","total":51.5}"#)
        XCTAssertEqual(checkout.title, "Coffee order")
        XCTAssertEqual(checkout.detail, "\u{2066}shop.example.com\u{2069}")
        XCTAssertEqual(checkout.note, "Pay on your iPhone.")
        XCTAssertEqual(WatchCards.card(language: "checkout", body: #"{"url":"https://usesenko.com/c"}"#).note, WatchCards.onPhoneNote)

        let score = WatchCards.card(language: "score", body: try example("score"))
        XCTAssertEqual(score.value, "AME 2 – 1 CHI")
        XCTAssertEqual(score.title, "Liga MX")
        XCTAssertEqual(score.detail, "Live · 67'")

        let clock = WatchCards.card(language: "clock", body: try example("clock"))
        XCTAssertEqual(clock.rows?.map(\.label), ["Here", "Tokyo", "New York"])
        XCTAssertEqual(clock.rows?.map(\.zone), [TimeZone.current.identifier, "Asia/Tokyo", "America/New_York"])

        let countdown = WatchCards.card(language: "countdown", body: try example("countdown"))
        XCTAssertEqual(countdown.target, ISO8601DateFormatter().date(from: "2026-10-24T07:45:00-06:00"))
        XCTAssertEqual(countdown.note, "Gate closes 07:15")

        // 2 × 14.5 + 32 = 61; tax 8.25 % and tip 18 % of that; split in two.
        let receipt = WatchCards.card(language: "receipt", body: #"{"items":[{"name":"Pasta","qty":2,"price":14.5},{"name":"Wine","price":32}],"tax_percent":8.25,"tip_percent":18,"split":2}"#)
        XCTAssertEqual(receipt.value, "77.01")
        XCTAssertEqual(receipt.detail, "38.50 each for 2")
        XCTAssertEqual(receipt.rows?.first, .init(label: "Pasta × 2", value: "29.00"))

        let weather = WatchCards.card(language: "weather", body: #"{"v":1,"location":{"name":"Mexico City"},"current":{"condition":"rain","temp_c":18.2,"is_day":true},"daily":[{"date":"2026-10-01","high_c":23,"low_c":12},{"date":"2026-10-02","high_c":21,"low_c":11}],"alerts":[{"summary":"Heavy rain warning"}]}"#)
        XCTAssertEqual(weather.title, "Mexico City")
        XCTAssertEqual(weather.icon, "cloud.rain")
        XCTAssertEqual(weather.value, WatchCards.temperature(18.2))
        XCTAssertEqual(weather.rows?.count, 1)
        XCTAssertEqual(weather.note, "Heavy rain warning")

        let home = WatchCards.card(language: "home", body: #"{"v":1,"room":"Living Room","accessories":[{"name":"Lamp","reachable":true,"power":true,"brightness":70},{"name":"Door","reachable":true,"lock":"locked"},{"name":"Fan","reachable":false}]}"#)
        XCTAssertEqual(home.rows, [.init(label: "Lamp", value: "On · 70%"), .init(label: "Door", value: "Locked"), .init(label: "Fan", value: "No response")])
    }

    func testCardStillBeingWrittenPointsToThePhone() {
        let reply = SenkoWatchProjection.project("Checking.\n\n```weather\n{\"v\":1,\"location\":{\"na")
        XCTAssertEqual(reply.blocks.map(\.kind), [.text, .card])
        XCTAssertEqual(reply.blocks[1].card?.label, "Weather")
        XCTAssertEqual(reply.blocks[1].card?.note, WatchCards.onPhoneNote)
        XCTAssertFalse(reply.plain.contains("{"))
    }

    func testCardFiguresMatchTheChatCards() {
        // A number far outside any range is refused, never converted.
        let huge = WatchCards.card(language: "receipt", body: #"{"items":[{"name":"Lunch","price":10}],"split":1e100}"#)
        XCTAssertEqual(huge.value, "10.00")
        XCTAssertNil(huge.detail)
        XCTAssertNil(WatchCards.card(language: "image-project", body: #"{"title":"Poster","width":1e100,"height":2}"#).detail)
        XCTAssertNil(WatchCards.card(language: "slide-project", body: #"{"title":"Deck","slides":1e100}"#).detail)

        // Each charge is rounded as the chat card rounds it.
        let small = WatchCards.card(language: "receipt", body: #"{"items":[{"name":"Mint","price":0.05}],"tax_percent":10,"tip_percent":10}"#)
        XCTAssertEqual(small.value, "0.05")

        // A cumulative metric without a total is the sum of its days.
        let health = WatchCards.card(language: "health", body: #"{"v":1,"metrics":[{"key":"steps","series":[["2026-11-01",3000],["2026-11-02",4000]]}]}"#)
        XCTAssertEqual(health.rows?.first?.label, "Steps")
        XCTAssertEqual(health.rows?.first?.value, WatchCards.number(7000, digits: 0))

        let table = WatchCards.card(language: "table", body: #"{"columns":["Item","Dose"],"rows":[["A",0.004]]}"#)
        XCTAssertEqual(table.rows, [.init(label: "A", value: "0.004")])

        // Several answers cannot be picked on the Watch, so the options are read-only.
        let multi = WatchCards.card(language: "choices", body: #"{"multi":true,"options":[{"label":"Red"},{"label":"Blue"}]}"#)
        XCTAssertEqual(multi.rows, [.init(label: "Red"), .init(label: "Blue")])
        XCTAssertEqual(multi.note, "Choose several on your iPhone.")
    }

    func testOneVeryLongParagraphKeepsItsStart() throws {
        let reply = SenkoWatchProjection.project(String(repeating: "word ", count: 3_000))
        XCTAssertEqual(reply.blocks.count, 2)
        let text = try XCTUnwrap(reply.blocks.first?.spans?.first?.text)
        XCTAssertTrue(text.hasPrefix("word word"))
        XCTAssertTrue(text.hasSuffix("…"))
        XCTAssertGreaterThan(text.count, 5_000)
        XCTAssertLessThanOrEqual(text.count, SenkoWatchProjection.textBudget)
        XCTAssertTrue(reply.plain.hasPrefix("word word"))
    }

    func testOtherCodeStaysCode() {
        let reply = SenkoWatchProjection.project("```json\n{\"a\":1}\n```")
        XCTAssertEqual(reply.blocks.map(\.kind), [.code])
    }

    func testLongReplyEndsWithAPointerAndFitsAMessage() throws {
        let paragraph = String(repeating: "word ", count: 60)
        let reply = SenkoWatchProjection.project(Array(repeating: paragraph, count: 80).joined(separator: "\n\n"))
        XCTAssertEqual(reply.blocks.last?.spans?.first?.text, SenkoWatchProjection.continuesNote)
        XCTAssertLessThan(reply.blocks.count, 30)

        var run = SenkoWatchProtocol.Run(id: UUID().uuidString, prompt: "Long")
        SenkoWatchBridge.setReply(of: &run, to: Array(repeating: paragraph, count: 80).joined(separator: "\n\n"))
        XCTAssertLessThanOrEqual(run.reply.count, 2_000)
        var snapshot = SenkoWatchProtocol.Snapshot()
        snapshot.runs = (0..<6).map { _ in var copy = run; copy.reply = run.reply; return copy }
        let bounded = snapshot.bounded()
        XCTAssertLessThan(try JSONEncoder().encode(bounded).count, SenkoWatchProtocol.maximumMessageBytes - 4_000)
        XCTAssertNotNil(bounded.runs.first?.blocks, "the newest task keeps its formatting")
    }

    func testRunSavedBeforeBlocksStillDecodes() throws {
        let old = #"[{"id":"A","prompt":"Hi","state":"completed","reply":"Hello","updatedAt":0}]"#
        let runs = try JSONDecoder().decode([SenkoWatchProtocol.Run].self, from: Data(old.utf8))
        XCTAssertNil(runs.first?.blocks)
        XCTAssertEqual(runs.first?.reply, "Hello")
    }
}
