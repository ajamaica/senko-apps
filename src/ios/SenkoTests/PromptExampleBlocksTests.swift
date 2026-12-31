import XCTest
@testable import Senko

/// The example blocks the system prompt teaches (src/shared/blocks/prompt_examples; Android:
/// PromptExampleBlocksTest) must parse under the current contracts and be the text the prompt embeds.
final class PromptExampleBlocksTests: XCTestCase {
    private var sharedRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func example(_ name: String) throws -> String {
        try String(contentsOf: sharedRoot.appendingPathComponent("shared/blocks/prompt_examples/\(name).json"),
                   encoding: .utf8)
    }

    func testChoicesExampleParses() throws {
        let b = try XCTUnwrap(ChoicesBlock.parse(example("choices")))
        XCTAssertEqual(b.options.count, 2)
        XCTAssertEqual(b.options[1].send, b.options[1].label)
    }

    func testChartExampleParses() throws {
        let spec = try XCTUnwrap(ChartBlock.parse(example("chart")))
        XCTAssertEqual(spec.series.count, 1)
        XCTAssertEqual(spec.series[0].points.count, 2)
    }

    func testChecklistExampleParses() throws {
        let b = try XCTUnwrap(ChecklistBlock.parse(example("checklist")))
        XCTAssertEqual(b.items.map(\.title), ["Charger", "Passport"])
        XCTAssertEqual(b.items.map(\.done), [true, false])
    }

    func testTrackExampleParses() throws {
        let b = try XCTUnwrap(TrackBlock.parse(example("track")))
        XCTAssertEqual(b.status, .inTransit)
        XCTAssertEqual(b.events.count, 1)
        XCTAssertNotNil(b.sourceURL)
        XCTAssertEqual(b.eta, .day(year: 2026, month: 10, day: 3))
    }

    func testCountdownExampleParses() throws {
        let b = try XCTUnwrap(CountdownBlock.parse(example("countdown")))
        XCTAssertEqual(b.kind, .event)
        XCTAssertNotNil(b.note)
    }

    func testContactExampleParses() throws {
        let b = try XCTUnwrap(ContactBlock.parse(example("contact")))
        XCTAssertNotNil(b.dialURL)
        XCTAssertNotNil(b.mapsURL)
        XCTAssertNotNil(b.url)
    }

    func testTableExampleParses() throws {
        let b = try XCTUnwrap(TableBlock.parse(example("table")))
        XCTAssertEqual(b.columns.count, 3)
        XCTAssertEqual(b.rows.count, 2)
        XCTAssertEqual(b.highlight, 0)
    }

    func testRecipeExampleParses() throws {
        let b = try XCTUnwrap(RecipeBlock.parse(example("recipe")))
        XCTAssertEqual(b.ingredients.count, 2)
        XCTAssertEqual(b.steps.count, 2)
    }

    func testClockExampleParses() throws {
        let b = try XCTUnwrap(ClockBlock.parse(example("clock")))
        XCTAssertEqual(b.places.count, 3)
        XCTAssertNil(b.places[0].zoneID)
    }

    func testArtifactExampleParses() throws {
        let b = try XCTUnwrap(ArtifactBlock.parse(example("artifact")))
        XCTAssertEqual(b.kind, .web)
        XCTAssertEqual(b.openURL?.absoluteString, "senko://workspace/trip/index.html")
    }

    func testReceiptExampleParses() throws {
        let b = try XCTUnwrap(ReceiptBlock.parse(example("receipt")))
        XCTAssertEqual(b.items.count, 2)
        XCTAssertEqual(ReceiptMath.totals(b).subtotal, 6100)
    }

    func testCheckoutExampleParses() throws {
        let b = try XCTUnwrap(CheckoutBlock.parse(example("checkout")))
        XCTAssertEqual(b.host, "shop.example.com")
        XCTAssertEqual(b.totalMinor, 5150)
    }

    func testScoreExampleParses() throws {
        let b = try XCTUnwrap(ScoreBlock.parse(example("score")))
        XCTAssertEqual(b.status, .live)
        XCTAssertEqual(b.home.score, 2)
        XCTAssertNotNil(b.checkedAt)
    }

    func testStockExampleParses() throws {
        let b = try XCTUnwrap(StockBlock.parse(example("stock")))
        XCTAssertEqual(b.direction, .down)
        XCTAssertEqual(b.points.count, 2)
    }

    func testTripExampleParses() throws {
        let b = try XCTUnwrap(TripBlock.parse(example("trip")))
        XCTAssertEqual(b.days.count, 1)
        XCTAssertNotNil(b.days[0].items[1].mapsURL)
    }

    private func source(_ path: String) throws -> String {
        try String(contentsOf: sharedRoot.appendingPathComponent(path), encoding: .utf8)
    }

    private func shape(_ name: String) throws -> String {
        try example(name).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private let cardNames = ["choices", "chart", "checklist", "track", "countdown", "contact", "table", "recipe", "clock",
                             "artifact", "receipt", "checkout", "score", "stock", "trip"]

    /// The prompt names every card and when to write it; `senko-cards` holds each shape, with the shared example.
    func testPromptNamesEveryCardAndSenkoCardsHoldsTheExamples() throws {
        let prompt = AgentPrompt.base(identity: "", modelCount: 1)
        XCTAssertEqual(CardReference.names, cardNames)
        for name in cardNames {
            let card = try XCTUnwrap(CardReference.cards.first { $0.name == name })
            XCTAssertEqual(card.example, try shape(name), name)
            XCTAssertTrue(prompt.contains("\(name) ("), "\(name) is missing from the prompt's card list")
            XCTAssertTrue(CardReference.help.contains("  \(name)"), name)
        }
        XCTAssertTrue(prompt.contains("`senko-cards <name>...` prints a card's exact JSON shape"))
        XCTAssertTrue(prompt.contains("apple-homekit list --block"))
        // The two cards written most often keep their shape in the prompt.
        for name in ["choices", "artifact"] {
            let inline = "```\(name) " + (try shape(name)) + "```"
            XCTAssertTrue(prompt.contains(inline), name)
        }
    }

    /// Senko fills the cart and stops: the person pays on the shop's page.
    func testPromptStopsBeforePayment() {
        let prompt = AgentPrompt.base(identity: "", modelCount: 1)
        XCTAssertTrue(prompt.contains("stop before a payment method is chosen"))
        XCTAssertTrue(prompt.contains("leave the browser alone until the user answers"))
    }

    func testSenkoCardsPrintsACardAsARealFencedBlock() throws {
        let text = try CardReference.text(for: ["track", "clock"]).get()
        let track = "```track\n" + (try shape("track")) + "\n```\n"
        XCTAssertTrue(text.contains(track))
        XCTAssertTrue(text.contains("`checked_at` = the time you performed the lookup (now); `source_url` = the page you actually read"))
        XCTAssertTrue(text.contains("```clock\n"))
        XCTAssertFalse(text.contains("```chart"))
        let all = try CardReference.text(for: ["all"]).get()
        for name in cardNames { XCTAssertTrue(all.contains("```\(name)\n"), name) }
        guard case .failure(let unknown) = CardReference.text(for: ["chart", "poster"]) else { return XCTFail("poster is not a card") }
        XCTAssertEqual(unknown.names, ["poster"])
        XCTAssertTrue(NativeToolCatalog.names(code: false).contains("senko-cards"))
    }

    func testPromptTeachesWeatherForOtherPlaces() throws {
        let src = try source("ios/Agent/Chat/AgentPrompt.swift")
        XCTAssertTrue(src.contains("apple-weather report --block --lat LAT --lng LNG --label NAME"))
        XCTAssertTrue(src.contains("apple-maps search --query"))
        XCTAssertTrue(src.contains("`--label` only names the place at those coordinates"))
    }

    /// The prompt says what senko-docs is for and the rules its help cannot enforce; the help has the rest.
    func testPromptTeachesSenkoDocs() throws {
        let prompt = AgentPrompt.base(identity: "", modelCount: 1)
        for rule in ["senko-docs: Word documents in /var/senko/shared/Documents. Run senko-docs --help.",
                     "Write Markdown or ops to a file with file_write first; stdin is not supported.",
                     "ids are positional, so outline again before editing other blocks after an insert or delete",
                     "After create, edit or append, paste the `card` field from the output into your reply exactly as given."] {
            XCTAssertTrue(prompt.contains(rule), rule)
        }
        for detail in ["--from-markdown", "12,000 characters", "border_bottom", "insert_after"] {
            XCTAssertTrue(DocsCommand.help.contains(detail), "senko-docs --help must keep \(detail), which the prompt no longer states")
        }
    }
}
