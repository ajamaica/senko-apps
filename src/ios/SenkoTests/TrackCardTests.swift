import XCTest
@testable import Senko

@MainActor
final class TrackCardTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let en = Locale(identifier: "en_US")

    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/track/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func block(_ name: String) throws -> TrackBlock { try XCTUnwrap(TrackBlock.parse(fixture(name))) }

    func testTrackIsRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "track") == TrackBlockRenderer.self)
        XCTAssertTrue(RichBlockRegistry.renderer(for: "Track") == TrackBlockRenderer.self)
        XCTAssertEqual(TrackBlockRenderer.maxBytes, 16_384)
    }

    func testValidBlockGetsFixedHeightFromParsedRows() throws {
        let card = try XCTUnwrap(RichBlockRegistry.attachment(language: "track", body: fixture("valid.json"),
                                                              context: RichBlockContext()))
        XCTAssertTrue(card is TrackAttachment)
        XCTAssertEqual(card.cardHeight, 194)   // 12 + 40 + 20 + 20 + 38 + 64
    }

    func testHeightLeavesOutMissingRows() throws {
        XCTAssertEqual(TrackAttachment.height(for: try block("flight.json")), 156)   // no events row
        let minimal = try XCTUnwrap(TrackBlock.parse(#"{"id":"X1","checked_at":"2026-10-01T09:12:00Z"}"#))
        XCTAssertEqual(TrackAttachment.height(for: minimal), 116)
    }

    func testInvalidBodiesFallBackToCode() throws {
        for name in ["partial.txt", "missing_checked_at.json", "oversize.json"] {
            XCTAssertNil(RichBlockRegistry.attachment(language: "track", body: try fixture(name), context: RichBlockContext()), name)
        }
    }

    func testStatusRolesAndLabels() {
        XCTAssertEqual(TrackCardModel.role(.delivered), .positive)
        XCTAssertEqual(TrackCardModel.role(.landed), .positive)
        XCTAssertEqual(TrackCardModel.role(.delayed), .warning)
        XCTAssertEqual(TrackCardModel.role(.exception), .warning)
        XCTAssertEqual(TrackCardModel.role(.cancelled), .negative)
        XCTAssertEqual(TrackCardModel.role(.unknown), .neutral)
        for s in [TrackStatus.scheduled, .inTransit, .outForDelivery, .departed] {
            XCTAssertEqual(TrackCardModel.role(s), .active, s.rawValue)
        }
        // Every status has its own non-empty label.
        let labels = TrackStatus.allCases.map(TrackCardModel.label)
        XCTAssertEqual(Set(labels).count, TrackStatus.allCases.count)
        XCTAssertFalse(labels.contains(""))
        XCTAssertEqual(TrackCardModel.label(.inTransit), "In transit")
    }

    func testDayEtaShowsDateWithoutTimeAndNeverShifts() {
        let day = TrackTime.day(year: 2026, month: 10, day: 3)
        for zone in ["Pacific/Kiritimati", "UTC", "Pacific/Pago_Pago"] {
            XCTAssertEqual(TrackCardModel.timeText(day, locale: en, timeZone: TimeZone(identifier: zone)!), "Oct 3, 2026", zone)
        }
    }

    func testInstantEtaAndAsOfShowTimeInDeviceZone() throws {
        let flight = try block("flight.json")   // eta 2026-10-02T00:40:00Z, checked_at 2026-10-01T09:12:00.250Z
        let mx = TimeZone(identifier: "America/Mexico_City")!
        XCTAssertEqual(TrackCardModel.etaText(flight, locale: en, timeZone: utc)?.contains("12:40"), true)
        XCTAssertEqual(TrackCardModel.etaText(flight, locale: en, timeZone: utc)?.contains("Oct 2, 2026"), true)
        XCTAssertEqual(TrackCardModel.etaText(flight, locale: en, timeZone: mx)?.contains("Oct 1, 2026"), true)
        let asOf = TrackCardModel.asOfText(flight, locale: en, timeZone: utc)
        XCTAssertTrue(asOf.contains("Oct 1, 2026") && asOf.contains("9:12"), asOf)
    }

    func testNoEtaMeansNoEtaText() throws {
        let minimal = try XCTUnwrap(TrackBlock.parse(#"{"id":"X1","checked_at":"2026-10-01T09:12:00Z"}"#))
        XCTAssertNil(TrackCardModel.etaText(minimal))
    }

    func testTimelineIsNewestFirstWithLatestMarked() throws {
        let b = try block("valid.json")
        let rows = TrackCardModel.timeline(b)
        XCTAssertEqual(rows.map(\.event.text), ["Departed facility", "Processed at hub", "Picked up"])
        XCTAssertEqual(rows.map(\.isLatest), [true, false, false])
        XCTAssertTrue(zip(rows, rows.dropFirst()).allSatisfy { $0.event.time > $1.event.time })
        XCTAssertTrue(TrackCardModel.timeline(try block("flight.json")).isEmpty)
    }

    func testEventSubtitleJoinsPlaceAndTime() throws {
        let rows = TrackCardModel.timeline(try block("valid.json"))
        let withPlace = TrackCardModel.eventSubtitle(rows[0].event, locale: en, timeZone: utc)
        XCTAssertTrue(withPlace.hasPrefix("Leipzig · Sep 30, 2026"), withPlace)
        let noPlace = TrackCardModel.eventSubtitle(rows[2].event, locale: en, timeZone: utc)
        XCTAssertTrue(noPlace.hasPrefix("Sep 29, 2026") && !noPlace.contains("·"), noPlace)
    }

    func testRefreshPromptAndFallbackWithoutCarrier() throws {
        XCTAssertEqual(try block("valid.json").refreshPrompt,
                       "Check the latest status of DHL JD014600006281230704 and show it as a track card.")
        XCTAssertEqual(try block("flight.json").refreshPrompt.hasPrefix("Check the latest status of "), true)
        let noCarrier = try XCTUnwrap(TrackBlock.parse(#"{"id":"X1","checked_at":"2026-10-01T09:12:00Z"}"#))
        XCTAssertEqual(noCarrier.refreshPrompt, "Check the latest status of X1 and show it as a track card.")
    }

    func testOnlyParsedSourceURLIsOffered() throws {
        XCTAssertEqual(try block("valid.json").sourceURL?.host, "www.dhl.com")
        XCTAssertNil(try block("lenient.json").sourceURL)   // javascript: dropped by the parser
    }
}
