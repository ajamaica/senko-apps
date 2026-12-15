import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/score/fixtures (Android: ScoreBlockTest).
final class ScoreBlockTests: XCTestCase {
    private func ms(_ d: Date?) -> Int64? { d.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } }
    private func int(_ v: Any) -> Int? { (v as? NSNumber)?.intValue }

    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("score") {
            let b = ScoreBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.sport.rawValue, e.fixtureString("sport"), c.name)
            XCTAssertEqual(block.league, e.fixtureString("league"), c.name)
            XCTAssertEqual(block.status.rawValue, e.fixtureString("status"), c.name)
            XCTAssertEqual(block.clock, e.fixtureString("clock"), c.name)
            XCTAssertEqual(block.venue, e.fixtureString("venue"), c.name)
            XCTAssertEqual(block.sourceURL?.absoluteString, e.fixtureString("source_url"), c.name)
            XCTAssertEqual(ms(block.start), (e["start_ms"] as? NSNumber)?.int64Value, c.name)
            XCTAssertEqual(ms(block.checkedAt), (e["checked_at_ms"] as? NSNumber)?.int64Value, c.name)
            for (key, team) in [("home", block.home), ("away", block.away)] {
                let t = try XCTUnwrap(e[key] as? [Any], c.name)
                XCTAssertEqual(team.name, t[0] as? String, "\(c.name) \(key)")
                XCTAssertEqual(team.abbr, t[1] as? String, "\(c.name) \(key)")
                XCTAssertEqual(team.score, int(t[2]), "\(c.name) \(key)")
            }
            let periods = try XCTUnwrap(e["periods"] as? [[Any]], c.name)
            XCTAssertEqual(block.periods.count, periods.count, c.name)
            for (k, p) in periods.enumerated() where k < block.periods.count {
                XCTAssertEqual(block.periods[k], ScorePeriod(label: p[0] as? String ?? "", home: int(p[1]), away: int(p[2])), "\(c.name) period \(k)")
            }
            let events = try XCTUnwrap(e["events"] as? [[Any]], c.name)
            XCTAssertEqual(block.events.count, events.count, c.name)
            for (k, v) in events.enumerated() where k < block.events.count {
                XCTAssertEqual(block.events[k], ScoreEvent(time: v[0] as? String, team: (v[1] as? String).flatMap(ScoreSide.init(rawValue:)),
                                                           text: v[2] as? String ?? ""), "\(c.name) event \(k)")
            }
            XCTAssertEqual(block.winner?.rawValue, e.fixtureString("winner"), c.name)
            XCTAssertEqual(block.refreshPrompt, e.fixtureString("refresh"), c.name)
        }
    }

    func testLayout() throws {
        var live = try XCTUnwrap(ScoreBlock.parse(#"{"status":"live","clock":"67'","home":{"name":"H"},"away":{"name":"A"}}"#))
        XCTAssertEqual(ScoreCardModel.cardHeight(for: live), 12 + 28 + 64 + 16 + 48)
        XCTAssertEqual(ScoreCardModel.statusLabel(live), "\(AppLocalized("Live")) · 67'")
        let scheduled = try XCTUnwrap(ScoreBlock.parse(#"{"status":"scheduled","home":{"name":"H"},"away":{"name":"A"},"start":"2026-10-12T20:20:00Z"}"#))
        XCTAssertTrue(ScoreCardModel.showsStart(scheduled))
        XCTAssertEqual(ScoreCardModel.cardHeight(for: scheduled), 12 + 28 + 64 + 20 + 16 + 48)
        live.status = .final
        XCTAssertFalse(ScoreCardModel.showsStart(live))
        XCTAssertEqual(ScoreCardModel.cell(nil), "-")
        XCTAssertEqual(ScoreCardModel.cell(7), "7")
        XCTAssertEqual(live.home.label, "H")
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "score") == ScoreBlockRenderer.self)
    }
}
