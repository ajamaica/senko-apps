import XCTest
@testable import Senko

/// Input parsing edge cases beyond the characterization suite, and safe
/// literal embedding (browser-automation spec §2.2).
final class BrowserActionModelTests: XCTestCase {
    private func parse(_ json: String) -> BrowserActionInput? { BrowserActionInput.parse(from: json) }

    func testIntegersRejectBooleansHugeAndNonFinite() throws {
        let i = try XCTUnwrap(parse(#"{"action":"click","coordinate_x":true,"coordinate_y":1e300,"amount":-5,"tab_id":9223372036854775807,"max_depth":3.0000001}"#))
        XCTAssertNil(i.coordinateX, "a JSON boolean is not an integer")
        XCTAssertNil(i.coordinateY, "out of Int range")
        XCTAssertEqual(i.amount, -5)
        XCTAssertEqual(i.tabId, Int.max)
        XCTAssertNil(i.maxDepth)
    }

    func testAbsurdIntegersAreClamped() throws {
        let i = try XCTUnwrap(parse(#"{"action":"wait_for_dom_stable","timeout":-4,"viewport_width":99999999,"viewport_height":-1,"amount":5000000000,"coordinate_x":-9000000,"scroll_count":123456,"max_depth":40}"#))
        XCTAssertEqual(i.timeout, 0)
        XCTAssertEqual(i.viewportWidth, 8_192)
        XCTAssertEqual(i.viewportHeight, 0, "still rejected by set_viewport (must be > 0)")
        XCTAssertEqual(i.amount, 1_000_000)
        XCTAssertEqual(i.coordinateX, -1_000_000)
        XCTAssertEqual(i.scrollCount, 1_000)
        XCTAssertEqual(i.maxDepth, 40, "in-range values are untouched")
        let big = try XCTUnwrap(parse(#"{"action":"wait_for_dom_stable","timeout":999999999999}"#))
        XCTAssertEqual(big.timeout, 3_600)
    }

    func testBooleansRejectNumbersAndStrings() throws {
        let i = try XCTUnwrap(parse(#"{"action":"screenshot","full_page":1,"fuzzy":"true","reset":null}"#))
        XCTAssertNil(i.fullPage)
        XCTAssertNil(i.fuzzy)
        XCTAssertNil(i.viewportReset, "JSON null is absent")
    }

    func testNullFieldsAreAbsent() throws {
        let i = try XCTUnwrap(parse(#"{"action":"navigate","url":null,"keywords":null,"cookies":null,"direction":null}"#))
        XCTAssertNil(i.url); XCTAssertNil(i.keywords); XCTAssertNil(i.cookies); XCTAssertNil(i.direction)
    }

    func testCookiesWithANonObjectItemAreAbsent() throws {
        XCTAssertNil(try XCTUnwrap(parse(#"{"action":"set_cookies","cookies":[{"name":"a"},3]}"#)).cookies)
        XCTAssertNil(try XCTUnwrap(parse(#"{"action":"set_cookies","cookies":"[1]"}"#)).cookies)
    }

    func testHugeAndOddInputDoesNotCrash() {
        let big = String(repeating: "x", count: 2_000_000)
        XCTAssertEqual(parse("{\"action\":\"type\",\"selector\":\"#a\",\"text\":\"\(big)\"}")?.text?.count, 2_000_000)
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("null"))
        XCTAssertNil(parse("\"navigate\""))
        XCTAssertNil(parse(#"{"action":null}"#))
    }

    func testEffectiveUserAgent() {
        XCTAssertEqual(UserAgentProfile.custom.effectiveUserAgent(custom: "  "), UserAgentProfile.mobileUserAgent)
        XCTAssertEqual(UserAgentProfile.custom.effectiveUserAgent(custom: "X/1"), "X/1")
        XCTAssertEqual(UserAgentProfile.desktopSafari.effectiveUserAgent(custom: nil), UserAgentProfile.desktopUserAgent)
    }

    func testResultMemberwiseDefaults() {
        let r = BrowserActionResult(text: "t", success: false, base64Image: "b", imageFilePath: "/p", pageURL: "u")
        XCTAssertFalse(r.success); XCTAssertNil(r.tabId); XCTAssertNil(r.fetchedFileData); XCTAssertNil(r.fetchedFileName)
    }

    // MARK: - JSLiteral

    func testStringLiteralIsValidJSONAndRoundTrips() throws {
        let nasty = "a\"b\\c\nd\r\t\u{0}\u{1F}\u{7F}\u{2028}\u{2029}</script>'`${x}é😀"
        let lit = JSLiteral.string(nasty)
        XCTAssertFalse(lit.contains("\u{2028}"))
        XCTAssertFalse(lit.contains("\n"))
        let back = try JSONSerialization.jsonObject(with: Data(lit.utf8), options: [.fragmentsAllowed]) as? String
        XCTAssertEqual(back, nasty)
        XCTAssertEqual(JSLiteral.string(nil), "null")
    }

    func testNumericClamps() {
        XCTAssertEqual(JSLiteral.amount(Int.max), "1000000")
        XCTAssertEqual(JSLiteral.amount(Int.min), "-1000000")
        XCTAssertEqual(JSLiteral.coordinate(12), "12")
    }

    func testScriptsClampCounts() {
        XCTAssertTrue(BrowserUseJS.scrollAndCollect(direction: .down, amount: 1, scrollCount: 500, selector: nil, itemSelector: nil)
            .contains("var steps = 20;"))
        XCTAssertTrue(BrowserUseJS.scrollAndCollect(direction: .down, amount: 1, scrollCount: -3, selector: nil, itemSelector: nil)
            .contains("var steps = 1;"))
        XCTAssertTrue(BrowserUseJS.getBackbone(maxDepth: Int.max).contains("MAX_DEPTH = 64"))
        XCTAssertTrue(BrowserUseJS.getBackbone(maxDepth: 0).contains("MAX_DEPTH = 1"))
    }
}
