import WebKit
import XCTest
@testable import Senko

/// Clean-room page scripts and formatter on real fixture pages: the
/// formatter matches the text the manager produces for the same page
/// (parity, until B2 moves the manager onto the formatter), the support
/// scripts behave, and hostile selectors / text cannot break out of their
/// literals.
@MainActor
final class BrowserPageScriptTests: XCTestCase {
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

    private func expression(_ p: BrowserFixturePage, _ js: String) async throws -> BrowserActionResult {
        let value = try await p.eval(js)
        return BrowserResultFormatter.result(fromScript: value)
    }

    private func body(_ p: BrowserFixturePage, _ js: String) async throws -> BrowserActionResult {
        let v = try await p.manager.webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
        return BrowserResultFormatter.result(fromScript: v)
    }

    /// The manager's text without the settle line it appends.
    private func managerText(_ p: BrowserFixturePage, _ json: String) async throws -> String {
        let r = try await p.run(json)
        return r.text.components(separatedBy: "\n").filter { !$0.hasPrefix("DOM:") && !$0.hasPrefix("[URL Changed]") }
            .joined(separator: "\n")
    }

    // MARK: - Parity with the manager's formatting

    func testReadOnlyActionsMatchManagerText() async throws {
        let cases: [(String, String, String)] = [
            (BrowserFixtureHTML.elements, #"{"action":"find_elements","selector":".it"}"#, BrowserUseJS.findElements(selector: ".it")),
            (BrowserFixtureHTML.elements, ##"{"action":"get_text","selector":"#h"}"##, BrowserUseJS.getText(selector: "#h")),
            (BrowserFixtureHTML.elements, ##"{"action":"get_text","selector":"#nope"}"##, BrowserUseJS.getText(selector: "#nope")),
            (BrowserFixtureHTML.readable, #"{"action":"get_text"}"#, BrowserUseJS.getText(selector: nil)),
            (BrowserFixtureHTML.readable, #"{"action":"get_readable"}"#, BrowserUseJS.getReadable()),
            (BrowserFixtureHTML.longReadable, #"{"action":"get_readable"}"#, BrowserUseJS.getReadable()),
            (BrowserFixtureHTML.info, #"{"action":"get_page_info"}"#, BrowserUseJS.getPageInfo()),
            (BrowserFixtureHTML.backbone, #"{"action":"get_backbone"}"#, BrowserUseJS.getBackbone(maxDepth: 5)),
            (BrowserFixtureHTML.backbone, #"{"action":"get_backbone","max_depth":1}"#, BrowserUseJS.getBackbone(maxDepth: 1)),
            (BrowserFixtureHTML.events, ##"{"action":"hover","selector":"#target"}"##, BrowserUseJS.hover(selector: "#target")),
            (BrowserFixtureHTML.events, ##"{"action":"click","selector":"#off"}"##, BrowserUseJS.click(selector: "#off")),
        ]
        for (html, json, script) in cases {
            let p = try await page(html)
            let expected = try await managerText(p, json)
            let mine = try await expression(p, script)
            XCTAssertEqual(mine.text, expected, json)
        }
    }

    func testMutatingActionsMatchManagerText() async throws {
        // The settle after each manager action only adds the DOM line, which the comparison leaves out.
        let savedPoll = BrowserUseManager.settlePollMilliseconds
        BrowserUseManager.settlePollMilliseconds = 20
        defer { BrowserUseManager.settlePollMilliseconds = savedPoll }
        let cases: [(String, String, String, Bool)] = [
            (BrowserFixtureHTML.events, ##"{"action":"click","selector":"#target"}"##, BrowserUseJS.click(selector: "#target"), false),
            (BrowserFixtureHTML.events, #"{"action":"click","coordinate_x":20,"coordinate_y":20}"#, BrowserUseJS.clickCoordinate(x: 20, y: 20), false),
            (BrowserFixtureHTML.events, ##"{"action":"type","selector":"#field","text":"hé!"}"##, BrowserUseJS.type(selector: "#field", text: "hé!"), false),
            (BrowserFixtureHTML.tall, #"{"action":"scroll","amount":300}"#, BrowserUseJS.scroll(direction: .down, amount: 300, selector: nil), true),
            (BrowserFixtureHTML.panes, #"{"action":"scroll"}"#, BrowserUseJS.scroll(direction: .down, amount: 500, selector: nil), true),
            (BrowserFixtureHTML.duplicates, #"{"action":"scroll_and_collect","scroll_count":3}"#,
             BrowserUseJS.scrollAndCollect(direction: .down, amount: 500, scrollCount: 3, selector: nil, itemSelector: nil), true),
        ]
        for (html, json, script, isBody) in cases {
            let viaManager = try await page(html)
            let expected = try await managerText(viaManager, json)
            let fresh = try await page(html)
            let mine = isBody ? try await body(fresh, script) : try await expression(fresh, script)
            XCTAssertEqual(mine.text, expected, json)
        }
    }

    // MARK: - Hostile input

    func testSelectorsAndTextCannotEscapeTheirLiterals() async throws {
        let p = try await page(BrowserFixtureHTML.events)
        _ = try await p.eval("window.__pwned = false; 0")
        let hostile = "'); window.__pwned = true; ('\" + (window.__pwned = true) + \"\u{2028}</script>"
        let found = try await expression(p, BrowserUseJS.click(selector: hostile))
        XCTAssertFalse(found.success)
        XCTAssertTrue(found.text.hasPrefix("Error: Invalid selector: "), found.text)
        let typed = try await expression(p, BrowserUseJS.type(selector: "#field", text: hostile))
        XCTAssertTrue(typed.success, typed.text)
        let value = try await p.eval("Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').get.call(document.getElementById('field'))") as? String
        XCTAssertEqual(value, hostile, "typed verbatim")
        let pwned = try await p.eval("window.__pwned") as? Bool
        XCTAssertEqual(pwned, false)
    }

    func testMalformedSelectorIsAnErrorNotAnException() async throws {
        let p = try await page(BrowserFixtureHTML.panes)
        for script in [BrowserUseJS.hover(selector: "##"), BrowserUseJS.getText(selector: "a[") , BrowserUseJS.findElements(selector: ":::")] {
            let r = try await expression(p, script)
            XCTAssertFalse(r.success)
            XCTAssertTrue(r.text.hasPrefix("Error: Invalid selector: "), r.text)
        }
        let scrolled = try await body(p, BrowserUseJS.scroll(direction: .down, amount: 10, selector: "[["))
        XCTAssertTrue(scrolled.text.hasPrefix("Error: Invalid selector: "), scrolled.text)
        let collected = try await body(p, BrowserUseJS.scrollAndCollect(direction: .down, amount: 10, scrollCount: 1, selector: nil, itemSelector: "[["))
        XCTAssertEqual(collected.text, "Error: Invalid item_selector: [[")
    }

    func testFindElementsRects() async throws {
        let p = try await page(BrowserFixtureHTML.elements)
        let raw = try await p.eval(BrowserUseJS.findElements(selector: "#last")) as? String
        let d = try XCTUnwrap(BrowserResultFormatter.dictionary(from: raw))
        let el = try XCTUnwrap((d["elements"] as? [[String: Any]])?.first)
        let rect = try XCTUnwrap(el["rect"] as? [String: Any])
        XCTAssertEqual(rect["visible"] as? Bool, false, "below the fold")
        XCTAssertEqual(rect["pageY"] as? Int, 40 + 24 * 20 + 3000)
    }

    // MARK: - Support scripts

    func testDOMChangeRecorder() async throws {
        let p = try await page(BrowserFixtureHTML.panes)
        _ = try await p.eval(BrowserUseJS.domChangeInstall())
        _ = try await p.eval("var d=document.createElement('div'); d.textContent='A brand new line'; document.body.appendChild(d); d.setAttribute('x','1'); 0")
        try await Task.sleep(nanoseconds: 100_000_000)
        let count = try await p.eval(BrowserUseJS.domChangeCount()) as? Int
        XCTAssertEqual(count, 2)
        let summaryRaw = try await p.eval(BrowserUseJS.domChangeRead())
        let summary = BrowserResultFormatter.dictionary(from: summaryRaw)
        XCTAssertEqual(BrowserResultFormatter.domChangeLine(summary),
                       "DOM: 2 mutations; added 1 DIV; 1 attribute and 0 text updates; new text: A brand new line")
        let gone = try await p.eval(BrowserUseJS.domChangeCount()) as? Int
        XCTAssertEqual(gone, -1)
        let idle = try await page(BrowserFixtureHTML.panes)
        _ = try await idle.eval(BrowserUseJS.domChangeInstall())
        let quietRaw = try await idle.eval(BrowserUseJS.domChangeRead())
        let quiet = BrowserResultFormatter.dictionary(from: quietRaw)
        XCTAssertEqual(BrowserResultFormatter.domChangeLine(quiet), "DOM: no changes detected")
    }

    func testStableCounter() async throws {
        let p = try await page(BrowserFixtureHTML.panes)
        _ = try await p.eval(BrowserUseJS.domStableInstall())
        _ = try await p.eval("document.body.appendChild(document.createElement('i')); document.body.setAttribute('y','2'); 0")
        try await Task.sleep(nanoseconds: 100_000_000)
        let first = try await p.eval(BrowserUseJS.domStableRead()) as? Int
        XCTAssertEqual(first, 2)
        let second = try await p.eval(BrowserUseJS.domStableRead()) as? Int
        XCTAssertEqual(second, 0, "read resets")
        _ = try await p.eval(BrowserUseJS.domStableDisconnect())
        let gone = try await p.eval(BrowserUseJS.domStableRead()) as? Int
        XCTAssertEqual(gone, -1)
    }

    func testMetadataAndHeights() async throws {
        let p = try await page(BrowserFixtureHTML.tall)
        let metaRaw = try await p.eval(BrowserUseJS.pageMetadata())
        let meta = try XCTUnwrap(BrowserResultFormatter.dictionary(from: metaRaw))
        XCTAssertEqual(meta["pageHeight"] as? Int, 5000)
        XCTAssertEqual(meta["scrollY"] as? Int, 0)
        XCTAssertEqual(meta["url"] as? String, "https://fixture.senko.test/page.html")
        let h = try await p.eval(BrowserUseJS.fullPageHeight()) as? Int
        XCTAssertEqual(h, 5000)
        let lazy = try await page(BrowserFixtureHTML.backbone)
        let flipped = try await lazy.manager.webView.callAsyncJavaScript(BrowserUseJS.eagerLazyImages(), arguments: [:],
                                                                           in: nil, contentWorld: .page) as? Int
        XCTAssertEqual(flipped, 1)
    }

    func testFetchInPage() async throws {
        let p = try await page(BrowserFixtureHTML.panes)
        let ok = try await p.manager.webView.callAsyncJavaScript(
            BrowserUseJS.fetch(url: "data:text/plain;base64,aGVsbG8="), arguments: [:], in: nil, contentWorld: .page)
        let d = try XCTUnwrap(BrowserResultFormatter.dictionary(from: ok))
        XCTAssertEqual(d["base64"] as? String, "aGVsbG8=")
        XCTAssertEqual(d["size"] as? Int, 5)
        XCTAssertEqual(d["contentType"] as? String, "text/plain")
        let tooBig = try await p.manager.webView.callAsyncJavaScript(
            BrowserUseJS.fetch(url: "data:text/plain;base64,aGVsbG8=", maxBytes: 2), arguments: [:], in: nil, contentWorld: .page)
        XCTAssertTrue(BrowserResultFormatter.result(fromScript: tooBig).text.hasPrefix("Error: Response too large"))
    }

    func testViewportMetaScriptPinsWidth() async throws {
        let p = try await page(BrowserFixtureHTML.panes)
        _ = try await p.eval(BrowserUseJS.viewportMetaUserScript(width: 1280))
        let content = try await p.eval("Array.from(document.querySelectorAll('meta[name=viewport]')).map(m => m.content).join('|')") as? String
        XCTAssertEqual(content, "width=1280, initial-scale=1, user-scalable=yes")
        _ = try await p.eval(BrowserUseJS.releaseKeyboard())
        _ = try await p.eval(BrowserUseJS.dispatchResize())
    }
}
