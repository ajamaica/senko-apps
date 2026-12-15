import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/countdown/fixtures (Android: CountdownBlockTest).
final class CountdownBlockTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("countdown") {
            let b = CountdownBlock.parse(c.body, timeZone: utc)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.title, e.fixtureString("title"), c.name)
            XCTAssertEqual(block.kind.rawValue, e.fixtureString("kind"), c.name)
            XCTAssertEqual(block.note, e.fixtureString("note"), c.name)
            XCTAssertEqual(Int64((block.target.timeIntervalSince1970 * 1000).rounded()), (e["target_ms"] as? NSNumber)?.int64Value, c.name)
            XCTAssertEqual(block.targetIsDay, e["target_is_day"] as? Bool, c.name)
        }
    }

    func testRemainingCases() throws {
        for entry in try SharedBlockFixtures.cases("countdown", "remaining_cases.json") {
            let c = try XCTUnwrap(entry as? [Any])
            let ms = try XCTUnwrap(c[0] as? NSNumber).int64Value
            XCTAssertEqual(CountdownCardModel.remainingText(milliseconds: ms), c[1] as? String, "ms \(ms)")
        }
    }

    func testRemainingFromBlockAndNow() throws {
        let b = try XCTUnwrap(CountdownBlock.parse(#"{"title":"T","target":"2026-10-10T12:00:00Z","kind":"timer"}"#))
        let target = b.target
        XCTAssertEqual(CountdownCardModel.remainingText(b, now: target.addingTimeInterval(-90)), "1m 30s")
        XCTAssertNil(CountdownCardModel.remainingText(b, now: target))
        XCTAssertEqual(CountdownCardModel.headline(b, now: target), AppLocalized("Time's up"))
    }

    func testOversizeBodyIsInvalid() {
        let pad = String(repeating: "x", count: CountdownBlock.maxBytes)
        XCTAssertNil(CountdownBlock.parse(#"{"title":"T","target":"2026-10-10T12:00:00Z","pad":"\#(pad)"}"#))
    }

    func testCardHeightGrowsWithNote() throws {
        var b = try XCTUnwrap(CountdownBlock.parse(#"{"title":"T","target":"2026-10-10T12:00:00Z"}"#))
        let plain = CountdownCardModel.cardHeight(for: b)
        b.note = "n"
        XCTAssertEqual(CountdownCardModel.cardHeight(for: b), plain + 18)
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "Countdown") == CountdownBlockRenderer.self)
    }
}
