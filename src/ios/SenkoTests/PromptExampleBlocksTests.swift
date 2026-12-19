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

    func testPromptEmbedsTheExamplesAndAdvertisesHome() throws {
        let src = try String(contentsOf: sharedRoot.appendingPathComponent("ios/Agent/Chat/AgentPrompt.swift"),
                             encoding: .utf8)
        for name in ["choices", "chart", "checklist", "track", "countdown", "contact", "table", "recipe", "clock", "artifact", "receipt", "score", "stock", "trip"] {
            let escaped = try example(name).replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            XCTAssertTrue(src.contains("```\(name) \(escaped)```"), "\(name) example missing from prompt")
        }
        XCTAssertTrue(src.contains("apple-homekit list --block"))
    }

    func testPromptTeachesWeatherForOtherPlaces() throws {
        let src = try String(contentsOf: sharedRoot.appendingPathComponent("ios/Agent/Chat/AgentPrompt.swift"),
                             encoding: .utf8)
        XCTAssertTrue(src.contains("apple-weather report --block --lat LAT --lng LNG --label NAME"))
        XCTAssertTrue(src.contains("apple-maps search --query"))
        XCTAssertTrue(src.contains("`--label` only names the place at those coordinates"))
    }

    func testPromptExplainsTrackProvenanceFields() throws {
        let src = try String(contentsOf: sharedRoot.appendingPathComponent("ios/Agent/Chat/AgentPrompt.swift"),
                             encoding: .utf8)
        XCTAssertTrue(src.contains("`checked_at` = the time you performed the lookup (now); `source_url` = the page you actually read"))
    }

    func testPromptTeachesSenkoDocs() throws {
        let src = try String(contentsOf: sharedRoot.appendingPathComponent("ios/Agent/Chat/AgentPrompt.swift"),
                             encoding: .utf8)
        let line = "senko-docs: Word documents in /var/senko/shared/Documents. list, create <name> [--template blank|letter|resume|report] "
            + "[--from-markdown <file>], read <name> (Markdown with <!-- b:ID --> block ids), outline, edit <name> --ops <file> "
            + "(JSON ops insert_after/replace/delete/set_style/set_run_props/set_para_props/set_list/set_table_props/insert_image by block id; re-read when it says the document changed), "
            + "append <name> --markdown <file>, export --to pdf|md, open. Write Markdown or ops to a file with file_write first; "
            + "stdin is not supported. Markdown: # ## ### headings, **bold**, *italic*, ~~strike~~, `code`, - / * / 1. lists (nested by indent, 2 or 4 spaces), - [ ] / - [x] checklists, | tables | with alignment, --- is a page break (use set_para_props border_bottom for a horizontal rule). "
            + "For a document longer than a few pages, outline it (ids with a short preview per block) and read --blocks <ids> for only the blocks you change; a long read stops after 12,000 characters and gives `next`: continue with read --from <next>. edit returns `changed`, the new ids of the blocks it touched; ids are positional, so outline again before editing other blocks after an insert or delete. "
            + "After create, edit or append, paste the `card` field from the output into your reply exactly as given. "
        XCTAssertTrue(src.contains("\"" + line + "\""), "the senko-docs line is missing from the system prompt")
    }
}
