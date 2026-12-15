import XCTest
@testable import Senko

/// Page scripts and their result text, on local fixture pages through
/// `BrowserUseManager.execute(action:)`: click/hover/type event order,
/// find_elements, get_text, get_readable, scroll, scroll_and_collect,
/// get_page_info, get_backbone and wait_for_dom_stable
/// (browser-automation spec §4.4–§4.14, §4.19; scenarios 2–9).
///
/// Layout numbers (rects, scroll offsets) are what this fixture produces in a
/// 390×844 mobile-profile web view; viewport-size readings that depend on the
/// simulator's window are not pinned.
@MainActor
final class BrowserPageScriptsCharacterizationTests: XCTestCase {
    private var pages: [BrowserFixturePage] = []

    override func tearDown() {
        for p in pages { p.close() }
        pages = []
    }

    private func page(_ html: String) async throws -> BrowserFixturePage {
        let p = try await BrowserFixturePage(html)
        pages.append(p)
        return p
    }

    // MARK: - click / hover / type (scenario 8)

    func testClickTextsAndEventOrder() async throws {
        let p = try await page(BrowserFixtureHTML.events)
        var r = try await p.run(##"{"action":"click","selector":"#target"}"##)
        XCTAssertEqual(r.text, "Clicked <BUTTON>\n  Text: Press me\nDOM: no changes detected")
        XCTAssertTrue(r.success)
        XCTAssertNotNil(r.imageFilePath, "a UI snapshot is taken after visual actions")
        XCTAssertNil(r.base64Image, "the snapshot is not sent to the model")
        r = try await p.run(#"{"action":"click","coordinate_x":20,"coordinate_y":20}"#)
        XCTAssertEqual(r.text, "Clicked <BUTTON>\n  Position: (20, 20)\n  Text: Press me\nDOM: no changes detected")
        let log = try await p.eval("JSON.stringify(window.__log)") as? String
        let once = #""mouseover","mouseenter*","mousemove","mousedown","mouseup","click","mouseleave*","mouseout""#
        XCTAssertEqual(log, "[\(once),\(once)]", "* = does not bubble")
    }

    func testClickErrors() async throws {
        let p = try await page(BrowserFixtureHTML.events)
        var r = try await p.run(##"{"action":"click","selector":"#off"}"##)
        XCTAssertEqual(r.text, "Error: Element is disabled")
        XCTAssertFalse(r.success)
        r = try await p.run(##"{"action":"click","selector":"#nope"}"##)
        XCTAssertEqual(r.text, "Error: Element not found: #nope")
        r = try await p.run(#"{"action":"click"}"#)
        XCTAssertEqual(r.text, "Error: click requires 'selector' or 'coordinate_x'/'coordinate_y'")
    }

    func testHoverOrder() async throws {
        let p = try await page(BrowserFixtureHTML.events)
        let r = try await p.run(##"{"action":"hover","selector":"#target"}"##)
        XCTAssertEqual(r.text, "Hovered <BUTTON>\n  Text: Press me\nDOM: no changes detected")
        let log = try await p.eval("JSON.stringify(window.__log)") as? String
        XCTAssertEqual(log, #"["mouseenter","mouseover"]"#, "both bubble; no mousemove")
    }

    func testTypeReplacesThroughNativeSetterWithPerCharacterEvents() async throws {
        let p = try await page(BrowserFixtureHTML.events)
        let r = try await p.run(##"{"action":"type","selector":"#field","text":"hé!"}"##)
        XCTAssertEqual(r.text, "Typed 3 chars into #field\nDOM: no changes detected")
        let log = try await p.eval("JSON.stringify(window.__flog)") as? String
        XCTAssertEqual(log, #"["keydown","keypress","input:h","keyup","keydown","keypress","input:é","keyup","keydown","keypress","input:!","keyup","change","blur","focusout","focusout"]"#,
                       "the instance setter is bypassed; change, then blur and focusout")
        let value = try await p.eval("Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').get.call(document.getElementById('field'))") as? String
        XCTAssertEqual(value, "hé!")
        let again = try await p.run(##"{"action":"type","selector":"#field","text":"x"}"##)
        XCTAssertTrue(again.success)
        let replaced = try await p.eval("Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').get.call(document.getElementById('field'))") as? String
        XCTAssertEqual(replaced, "x", "replaced, not appended")
        let missing = try await p.run(##"{"action":"type","selector":"#field"}"##)
        XCTAssertFalse(missing.success)
    }

    // MARK: - find_elements / get_text (scenario 4)

    func testFindElements() async throws {
        let p = try await page(BrowserFixtureHTML.elements)
        let r = try await p.run(#"{"action":"find_elements","selector":".it"}"#)
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "Found 25 element(s) (showing 20):")
        guard lines.count == 21 else { return XCTFail("expected 21 lines:\n\(r.text)") }
        XCTAssertEqual(lines[1], "  [0] <A> \"Item 0\" → https://fixture.senko.test/p/0?q=1")
        XCTAssertEqual(lines[20], "  [19] <A> \"Item 19\" → https://fixture.senko.test/p/19?q=1")
        XCTAssertFalse(r.text.contains("visible"), "rects are not rendered (R8)")
        let missing = try await p.run(#"{"action":"find_elements"}"#)
        XCTAssertEqual(missing.text, "Error: find_elements requires 'selector'")
    }

    func testGetText() async throws {
        let p = try await page(BrowserFixtureHTML.elements)
        var r = try await p.run(##"{"action":"get_text","selector":"#h"}"##)
        XCTAssertEqual(r.text, "Text (7 chars):\nHeading")
        r = try await p.run(##"{"action":"get_text","selector":"#nope"}"##)
        XCTAssertEqual(r.text, "Error: Element not found: #nope")
    }

    // MARK: - get_readable (scenario 5)

    func testReadableSelectionOrder() async throws {
        let p = try await page(BrowserFixtureHTML.readable)
        let r = try await p.run(#"{"action":"get_readable"}"#)
        XCTAssertEqual(r.text, "Text (14 chars):\nMain body text", "hidden article skipped; main before .content; whitespace collapsed")
        let body = try await p.run(#"{"action":"get_text"}"#)
        XCTAssertEqual(body.text, "Text (31 chars):\nContent div text\nMain body text")
    }

    func testReadableLengthCaps() async throws {
        let p = try await page(BrowserFixtureHTML.longReadable)
        let r = try await p.run(#"{"action":"get_readable"}"#)
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "Text (15000 chars):", "script keeps 15,000")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[1].count, 10_000, "rendered text cut at 10,000 (R8)")
    }

    // MARK: - scroll (scenario 6)

    func testWindowScroll() async throws {
        let p = try await page(BrowserFixtureHTML.tall)
        let r = try await p.run(#"{"action":"scroll","amount":300}"#)
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(Array(lines.prefix(3)), ["Scrolled down 300px", "  Scroll Y: 300", "  Page height: 5000"])
        XCTAssertTrue(lines[3].hasPrefix("  Viewport height: "))
        XCTAssertEqual(lines.last, "DOM: no changes detected")
        let up = try await p.run(#"{"action":"scroll","direction":"up","amount":100}"#)
        XCTAssertTrue(up.text.hasPrefix("Scrolled up 100px\n  Scroll Y: 200\n"), up.text)
    }

    func testNestedPanes() async throws {
        let p = try await page(BrowserFixtureHTML.panes)
        let r = try await p.run(#"{"action":"scroll"}"#)
        XCTAssertEqual(r.text, "Scrolled down 500px\n  Page height: 2000\nDOM: no changes detected",
                       "the larger pane scrolls; element name and hint are not shown (R8)")
        let big = try await p.eval("document.getElementById('big').scrollTop") as? Int
        XCTAssertEqual(big, 500)
        let small = try await p.eval("document.getElementById('small').scrollTop") as? Int
        XCTAssertEqual(small, 0)
        let sel = try await p.run(##"{"action":"scroll","selector":"#small","direction":"up","amount":50}"##)
        XCTAssertEqual(sel.text, "Scrolled up 50px\n  Page height: 1000\nDOM: no changes detected")
        let none = try await p.run(##"{"action":"scroll","selector":"#none"}"##)
        XCTAssertEqual(none.text, "Error: Element not found: #none")
    }

    // MARK: - scroll_and_collect (scenario 7)

    func testCollectVirtualList() async throws {
        let p = try await page(BrowserFixtureHTML.virtualList)
        let r = try await p.run(#"{"action":"scroll_and_collect","scroll_count":50}"#)
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Collected 50 unique items (110 total seen) over 2 scroll steps")
        XCTAssertEqual(lines[1], "  Item selector: article")
        XCTAssertTrue(lines[2].hasPrefix("  Final scroll position: "))
        XCTAssertEqual(lines[3], "")
        XCTAssertEqual(lines[4], "[1] Post number 0")
        XCTAssertEqual(lines[53], "[50] Post number 49")
        XCTAssertEqual(lines.last, "DOM: no changes detected")
    }

    func testCollectDedupesOnFirst80Characters() async throws {
        let p = try await page(BrowserFixtureHTML.duplicates)
        let r = try await p.run(#"{"action":"scroll_and_collect","scroll_count":3}"#)
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Collected 1 unique items (10 total seen) over 1 scroll steps")
        XCTAssertEqual(lines[1], "  Item selector: li")
        XCTAssertEqual(lines[4], "[1] " + String(repeating: "x", count: 80) + " tail 0")
    }

    func testCollectTotalCap() async throws {
        let p = try await page(BrowserFixtureHTML.huge)
        let r = try await p.run(#"{"action":"scroll_and_collect","scroll_count":2}"#)
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "Collected 61 unique items (140 total seen) over 1 scroll steps")
        let items = lines.filter { $0.hasPrefix("[") }
        XCTAssertEqual(items.count, 61)
        XCTAssertEqual(items[0].count, "[1] ".count + 500, "each item stored cut to 500")
        let total = items.map { $0.drop(while: { $0 != " " }).dropFirst().count }.reduce(0, +)
        XCTAssertEqual(total, 30_000)
        XCTAssertEqual(items.last, "[61] ", "the cut leaves an empty last item")
    }

    // MARK: - get_page_info

    func testPageInfoKeys() async throws {
        let p = try await page(BrowserFixtureHTML.info)
        let r = try await p.run(#"{"action":"get_page_info"}"#)
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(lines.map { String($0.split(separator: ":").first ?? "") },
                       ["  forms", "  images", "  links", "  readyState", "  scrollHeight", "  scrollY", "  title", "  url",
                        "  viewportHeight", "  viewportWidth"])
        XCTAssertEqual(Array(lines.prefix(4)), ["  forms: 2", "  images: 1", "  links: 1", "  readyState: complete"])
        XCTAssertEqual(lines[5], "  scrollY: 0")
        XCTAssertEqual(lines[6], "  title: Info Page")
        XCTAssertEqual(lines[7], "  url: https://fixture.senko.test/page.html")
    }

    // MARK: - get_backbone (scenario 3)

    static let backboneGolden = """
    Page backbone: 10 nodes, depth 2, 0 merged
    <SECTION> #grid | #grid | 0,154 390x120
      <DIV> .card | #grid > div:nth-of-type(1) | 0,154 110x100
        "Card one"
      <DIV> .card | #grid > div:nth-of-type(2) | 120,154 110x100
        "Card two"
      <DIV> .card | #grid > div:nth-of-type(3) | 240,154 110x100
        "Card three"
    <FORM> | form | 0,274 390x80
      <INPUT> | form > input | 0,274 200x30
        input: text val=Ann ph=Your name
      <BUTTON> | form > button | 200,274 80x30
        "Send"
    <P> | article > p | 2,52 386x60
      "Article body text"
    <IMG> | img | 0,370 50x50
      img: 0x0 data:image/gif;base64,R0lGODlhAQABAAAAACw=
    <A> | #nav > a:nth-of-type(1) | 0,14 80x30
      "Home"
      → /home
    """

    func testBackboneGolden() async throws {
        let p = try await page(BrowserFixtureHTML.backbone)
        let deep = try await p.run(#"{"action":"get_backbone"}"#)
        XCTAssertEqual(deep.text, Self.backboneGolden,
                       "grid becomes a group; the 6×6 icon and the javascript: link are dropped")
        let two = try await p.run(#"{"action":"get_backbone","max_depth":2}"#)
        XCTAssertEqual(two.text, Self.backboneGolden)
        let one = try await p.run(#"{"action":"get_backbone","max_depth":1}"#)
        XCTAssertFalse(one.text.contains("\n  <"), "children beyond depth 1 dropped")
    }

    // MARK: - wait_for_dom_stable (scenario 9)

    func testWaitForStable() async throws {
        let p = try await page(BrowserFixtureHTML.settling)
        let start = Date()
        let r = try await p.run(#"{"action":"wait_for_dom_stable"}"#)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertTrue(r.success)
        XCTAssertTrue(r.text.hasPrefix("DOM stable after "), r.text)
        XCTAssertTrue(r.text.contains(" total mutations"), r.text)
        XCTAssertTrue(r.text.hasSuffix(" samples)"), r.text)
    }

    /// A falling but non-zero mutation rate counts as settled: a stable run
    /// is "count ≤ previous count", not "count == 0".
    func testFallingRateSettles() async throws {
        let p = try await page(BrowserFixtureHTML.slowing)
        let r = try await p.run(#"{"action":"wait_for_dom_stable","timeout":6}"#)
        XCTAssertTrue(r.text.hasPrefix("DOM stable after "), r.text)
        XCTAssertTrue(r.text.contains("gradient settled at "), r.text)
    }

    func testWaitTimesOut() async throws {
        let p = try await page(BrowserFixtureHTML.restless)
        let r = try await p.run(#"{"action":"wait_for_dom_stable","timeout":2}"#)
        XCTAssertTrue(r.success)
        XCTAssertTrue(r.text.hasPrefix("DOM wait timed out after 2.0s (still changing, "), r.text)
        XCTAssertTrue(r.text.hasSuffix(" samples)"), r.text)
    }
}
