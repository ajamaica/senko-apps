import XCTest
@testable import Senko

@MainActor
final class HealthCardTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let mx = TimeZone(identifier: "America/Mexico_City")!

    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/health/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func valid() throws -> HealthBlock { try XCTUnwrap(HealthBlock.parse(try fixture("valid.json"))) }

    func testHealthIsRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "health") == HealthBlockRenderer.self)
        XCTAssertTrue(RichBlockRegistry.renderer(for: "HEALTH") == HealthBlockRenderer.self)
        XCTAssertEqual(HealthBlockRenderer.maxBytes, 32768)
    }

    func testValidBodyBuildsFixedHeightCardWithRings() throws {
        let card = try XCTUnwrap(RichBlockRegistry.attachment(language: "health", body: try fixture("valid.json"),
                                                              context: RichBlockContext()) as? HealthAttachment)
        XCTAssertEqual(card.cardHeight, 228)   // the footer holds the 48 Style Refresh button
        XCTAssertEqual(card.language, "health")
    }

    func testCardWithoutRingsIsShorter() {
        let block = HealthBlock(rangeStart: nil, rangeEnd: nil,
                                metrics: [HealthMetric(key: .steps, total: 1, latest: nil, series: [])], rings: nil)
        XCTAssertEqual(HealthAttachment(block: block).cardHeight, 164)
        XCTAssertEqual(HealthCardLayout.bodyHeight(for: block), 108)
    }

    func testOversizePartialAndMalformedFallBackToCode() throws {
        for name in ["oversize.json", "partial.txt", "malformed.json"] {
            XCTAssertNil(RichBlockRegistry.attachment(language: "health", body: try fixture(name), context: RichBlockContext()), name)
        }
    }

    func testRendersThroughChatMarkdown() throws {
        let rendered = renderMarkdownBlocks([BlockNode](markdown: "```health\n\(try fixture("valid.json"))\n```\n"))
        var found: [NSTextAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { v, _, _ in
            if let a = v as? NSTextAttachment { found.append(a) }
        }
        XCTAssertTrue(found.first is HealthAttachment)
    }

    func testFormatting() {
        XCTAssertEqual(HealthFormat.string(61234, key: .steps, locale: us), "61,234")
        XCTAssertEqual(HealthFormat.string(7.5, key: .sleepHours, locale: us), "7.5 h")
        XCTAssertEqual(HealthFormat.string(8, key: .sleepHours, locale: us), "8 h")
        XCTAssertEqual(HealthFormat.string(58, key: .restingHeartRate, locale: us), "58 bpm")
        XCTAssertEqual(HealthFormat.string(2950, key: .activeEnergy, locale: us), "2,950 kcal")
        XCTAssertEqual(HealthFormat.string(45, key: .hrv, locale: us), "45 ms")
        XCTAssertEqual(HealthFormat.string(30, key: .exerciseMinutes, locale: us), "30 min")
    }

    func testWeightFollowsLocaleUnit() {
        XCTAssertTrue(HealthFormat.string(72.4, key: .weight, locale: us).contains("lb"))
        XCTAssertFalse(HealthFormat.string(72.4, key: .weight, locale: us).contains("kg"))
        XCTAssertTrue(HealthFormat.string(72.4, key: .weight, locale: Locale(identifier: "de_DE")).contains("kg"))
        XCTAssertEqual(HealthFormat.weightUnit(locale: us), .pounds)
        XCTAssertEqual(HealthFormat.weightUnit(locale: Locale(identifier: "es_MX")), .kilograms)
    }

    func testTilesAreFirstFourMetricsInOrder() throws {
        let block = try valid()
        XCTAssertEqual(HealthCardLayout.tiles(block).map(\.key), [.steps, .activeEnergy, .sleepHours, .restingHeartRate])
        let tileText = HealthCardLayout.tiles(block).map { HealthCardLayout.headline($0, locale: us) }
        XCTAssertEqual(tileText, ["61,234", "2,950 kcal", "7.5 h", "58 bpm"])
        XCTAssertEqual(HealthCardLayout.headline(block.metrics[4], locale: us).hasSuffix("lb"), true)
    }

    func testChartSpecPerMetric() throws {
        let block = try valid()
        let steps = try XCTUnwrap(HealthCharts.spec(block, metric: block.metrics[0], locale: us, timeZone: mx))
        XCTAssertEqual(steps.kind, .bar)
        XCTAssertEqual(steps.yUnit, "steps")
        XCTAssertEqual(steps.series[0].points.count, 7)
        XCTAssertEqual(steps.series[0].points[0].y, 8012)
        let sleep = try XCTUnwrap(HealthCharts.spec(block, metric: block.metrics[2], locale: us, timeZone: mx))
        XCTAssertEqual(sleep.kind, .line)
        XCTAssertEqual(sleep.yUnit, "h")
        XCTAssertNil(HealthCharts.spec(block, metric: block.metrics[4], locale: us, timeZone: mx), "weight has no series")
    }

    func testWeightChartIsConvertedToLocaleUnit() throws {
        let metric = HealthMetric(key: .weight, total: nil, latest: 80,
                                  series: [HealthPoint(day: "2026-10-01", value: 80)])
        let block = HealthBlock(rangeStart: nil, rangeEnd: nil, metrics: [metric], rings: nil)
        let pounds = try XCTUnwrap(HealthCharts.spec(block, metric: metric, locale: us, timeZone: mx))
        XCTAssertEqual(pounds.yUnit, UnitMass.pounds.symbol)
        XCTAssertEqual(pounds.series[0].points[0].y, 176.37, accuracy: 0.01)
        let kg = try XCTUnwrap(HealthCharts.spec(block, metric: metric, locale: Locale(identifier: "de_DE"), timeZone: mx))
        XCTAssertEqual(kg.yUnit, UnitMass.kilograms.symbol)
        XCTAssertEqual(kg.series[0].points[0].y, 80, accuracy: 0.0001)
    }

    func testRefreshPromptUsesBlockDays() throws {
        XCTAssertEqual(try valid().refreshPrompt, "Refresh my health dashboard for the last 7 days.")
        var one = try valid()
        one.rangeStart = "2026-10-01"; one.rangeEnd = "2026-10-01"
        XCTAssertEqual(one.refreshPrompt, "Refresh my health dashboard for the last 1 day.")
    }
}
