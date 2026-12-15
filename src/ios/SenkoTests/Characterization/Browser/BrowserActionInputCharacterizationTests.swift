import XCTest
@testable import Senko

/// The agent-facing `browser_use` vocabulary: action raw values and order,
/// input parsing, UA profiles and the result type
/// (browser-automation spec §2.1–§2.3, §3.1; scenario 1).
final class BrowserActionInputCharacterizationTests: XCTestCase {

    func testActionsInSchemaOrder() {
        XCTAssertEqual(BrowserAction.allCases.map(\.rawValue), [
            "navigate", "screenshot", "click", "type", "get_text", "scroll", "get_page_info", "execute_js",
            "find_elements", "hover", "get_readable", "set_user_agent", "set_viewport", "get_backbone", "fetch",
            "new_tab", "close_tab", "list_tabs", "get_cookies", "set_cookies", "scroll_and_collect",
            "wait_for_dom_stable",
        ])
    }

    private func parse(_ json: String) -> BrowserActionInput? { BrowserActionInput.parse(from: json) }

    func testRejectedInputs() {
        XCTAssertNil(parse("not json"))
        XCTAssertNil(parse("[]"))
        XCTAssertNil(parse("{}"))
        XCTAssertNil(parse("{\"action\":\"teleport\"}"))
        XCTAssertNil(parse("{\"action\":\"Navigate\"}"))
        XCTAssertNil(parse("{\"action\":3}"))
    }

    func testEveryFieldParsed() throws {
        let i = try XCTUnwrap(parse("""
        {"action":"scroll_and_collect","url":"u","selector":"s","text":"t","coordinate_x":1,"coordinate_y":2,
         "direction":"up","amount":300,"script":"return 1","user_agent":"desktop_safari","max_depth":3,"tab_id":2,
         "scroll_count":7,"item_selector":"li","keywords":["a"],"fuzzy":false,"timeout":4,
         "viewport_width":800,"viewport_height":600,"reset":true,"full_page":true,
         "cookies":[{"name":"n","value":"v"}]}
        """))
        XCTAssertEqual(i.action, .scrollAndCollect)
        XCTAssertEqual(i.url, "u"); XCTAssertEqual(i.selector, "s"); XCTAssertEqual(i.text, "t")
        XCTAssertEqual(i.coordinateX, 1); XCTAssertEqual(i.coordinateY, 2)
        XCTAssertEqual(i.direction, .up); XCTAssertEqual(i.amount, 300); XCTAssertEqual(i.script, "return 1")
        XCTAssertEqual(i.userAgent, .desktopSafari); XCTAssertEqual(i.maxDepth, 3); XCTAssertEqual(i.tabId, 2)
        XCTAssertEqual(i.scrollCount, 7); XCTAssertEqual(i.itemSelector, "li"); XCTAssertEqual(i.keywords, ["a"])
        XCTAssertEqual(i.fuzzy, false); XCTAssertEqual(i.timeout, 4)
        XCTAssertEqual(i.viewportWidth, 800); XCTAssertEqual(i.viewportHeight, 600)
        XCTAssertEqual(i.viewportReset, true); XCTAssertEqual(i.fullPage, true)
        XCTAssertEqual(i.cookies?.count, 1)
        XCTAssertEqual(i.cookies?.first?["name"] as? String, "n")
    }

    func testMissingAndWrongTypedFieldsAreAbsent() throws {
        let i = try XCTUnwrap(parse("""
        {"action":"click","coordinate_x":12.5,"coordinate_y":"3","direction":"left","user_agent":"chrome",
         "amount":null,"tab_id":1.0,"url":5,"selector":["a"]}
        """))
        XCTAssertNil(i.coordinateX, "fractional number")
        XCTAssertNil(i.coordinateY, "numeric string")
        XCTAssertNil(i.direction)
        XCTAssertNil(i.userAgent)
        XCTAssertNil(i.amount)
        XCTAssertEqual(i.tabId, 1, "an integral JSON number is accepted")
        XCTAssertNil(i.url)
        XCTAssertNil(i.selector)
        XCTAssertNil(i.keywords)
        XCTAssertNil(i.cookies)
        XCTAssertNil(i.fullPage)
    }

    func testKeywordForms() throws {
        XCTAssertEqual(try XCTUnwrap(parse("{\"action\":\"get_cookies\",\"keywords\":\"a  b\\nc\"}")).keywords, ["a", "b", "c"])
        XCTAssertEqual(try XCTUnwrap(parse("{\"action\":\"get_cookies\",\"keywords\":[\" a \",\"\",\"\\tb\"]}")).keywords, ["a", "b"])
        XCTAssertNil(try XCTUnwrap(parse("{\"action\":\"get_cookies\",\"keywords\":[\" \",\"\"]}")).keywords)
        XCTAssertNil(try XCTUnwrap(parse("{\"action\":\"get_cookies\",\"keywords\":\"  \\n \"}")).keywords)
        XCTAssertNil(try XCTUnwrap(parse("{\"action\":\"get_cookies\",\"keywords\":[1,2]}")).keywords)
    }

    func testCookieForms() throws {
        let fromString = try XCTUnwrap(parse(#"{"action":"set_cookies","cookies":"  [{\"name\":\"a\",\"value\":\"1\"}]  "}"#))
        XCTAssertEqual(fromString.cookies?.first?["value"] as? String, "1")
        XCTAssertNil(try XCTUnwrap(parse(#"{"action":"set_cookies","cookies":"garbage"}"#)).cookies)
        XCTAssertNil(try XCTUnwrap(parse(#"{"action":"set_cookies","cookies":"{\"name\":\"a\"}"}"#)).cookies)
        XCTAssertNil(try XCTUnwrap(parse(#"{"action":"set_cookies","cookies":""}"#)).cookies)
        XCTAssertEqual(try XCTUnwrap(parse(#"{"action":"set_cookies","cookies":[]}"#)).cookies?.count, 0)
    }

    func testMemberwiseScreenshotRequest() {
        let i = BrowserActionInput(action: .screenshot, url: nil, selector: nil, text: nil, coordinateX: nil,
                                   coordinateY: nil, direction: nil, amount: nil, script: nil, userAgent: nil,
                                   maxDepth: nil, tabId: nil)
        XCTAssertEqual(i.action, .screenshot)
        XCTAssertNil(i.fullPage)
    }

    func testUserAgentProfiles() {
        XCTAssertEqual(UserAgentProfile(rawValue: "mobile_safari"), .mobileSafari)
        XCTAssertEqual(UserAgentProfile.mobileSafari.userAgentString,
                       "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1")
        XCTAssertEqual(UserAgentProfile.desktopSafari.userAgentString,
                       "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15")
        XCTAssertNil(UserAgentProfile.custom.userAgentString)
        XCTAssertEqual([UserAgentProfile.mobileSafari, .desktopSafari, .custom].map { "\($0.viewportSize.width)x\($0.viewportSize.height)" },
                       ["390x844", "1280x800", "390x844"])
        XCTAssertEqual([UserAgentProfile.mobileSafari, .desktopSafari, .custom].map(\.displayName),
                       ["Mobile Safari", "Desktop Safari", "Custom"])
        XCTAssertEqual([UserAgentProfile.mobileSafari, .desktopSafari, .custom].map(\.icon),
                       ["iphone", "desktopcomputer", "pencil.line"])
    }

    func testResultErrorPrefix() {
        let e = BrowserActionResult.error("boom")
        XCTAssertEqual(e.text, "Error: boom")
        XCTAssertFalse(e.success)
        let ok = BrowserActionResult(text: "x")
        XCTAssertTrue(ok.success)
        XCTAssertNil(ok.base64Image); XCTAssertNil(ok.imageFilePath); XCTAssertNil(ok.pageURL); XCTAssertNil(ok.tabId)
    }

    func testMiddleTruncation() {
        let long = String(repeating: "a", count: 22) + "MIDDLE" + String(repeating: "z", count: 10)
        XCTAssertEqual(long.middleTruncated(), String(repeating: "a", count: 22) + "…" + String(repeating: "z", count: 10))
        XCTAssertEqual("short.zip".middleTruncated(), "short.zip")
    }

    @MainActor
    func testNamesUsedByOtherCode() {
        XCTAssertEqual(BrowserUseManager.printMessageHandlerName, "senkoPrint")
        XCTAssertEqual(BrowserTabPoolRegistry.globalTabCap, 8)
    }
}
