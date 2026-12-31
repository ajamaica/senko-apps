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

    // MARK: - Card and password values

    /// Fields with a typed value and what the snapshot says about each one. The placeholder (`f0`, `f1`, ...) tells them
    /// apart: a test id would itself be read by the rule. Android twin: androidTest browser/BrowserFormScriptTest.kt.
    private typealias TypedField = (html: String, value: String, expected: String)

    /// A page that also asks for a card number, so its expiry fields are the card's.
    private static let cardPageFields: [TypedField] = [
        ("<input type='text' name='q'", "coffee", "text val=coffee"),
        ("<input type='password'", "hunter2", "password val=(hidden)"),
        ("<input type='text' autocomplete='current-password'", "hunter2", "text val=(hidden)"),
        ("<input type='text' autocomplete='section-a new-password'", "hunter2", "text val=(hidden)"),
        ("<input type='tel' autocomplete='cc-number'", "4242424242424242", "tel val=(hidden)"),
        ("<input type='text' name='cardnumber'", "4242 4242", "text val=(hidden)"),
        ("<input type='text' id='cvc'", "123", "text val=(hidden)"),
        ("<input type='text' name='csc'", "123", "text val=(hidden)"),
        ("<input type='text' name='exp-month'", "12", "text val=(hidden)"),
        ("<input type='text' name='expYear'", "2031", "text val=(hidden)"),
        ("<input type='text' id='card_expiry'", "12/31", "text val=(hidden)"),
        ("<input type='text' name='expiration'", "12/31", "text val=(hidden)"),
        ("<input type='text' name='Security_Code'", "123", "text val=(hidden)"),
        ("<input type='text' name='ccnum'", "4242", "text val=(hidden)"),
        ("<input type='text' autocomplete='one-time-code'", "482913", "text val=(hidden)"),
        ("<input type='text' name='user[password]'", "hunter2", "text val=(hidden)"),
        ("<input type='email' name='email'", "a@b.co", "email val=a@b.co"),
        ("<input type='email' id='forgot-password-email'", "a@b.co", "email val=a@b.co"),
        ("<input type='text' name='experience'", "5 years", "text val=5 years"),
        ("<input type='text' name='expMM'", "12", "text val=(hidden)"),
        ("<input type='text' name='expiry'", "12/31", "text val=(hidden)"),
        ("<input type='text' name='exp_years'", "7", "text val=7"),
        ("<input type='text' name='txtCcNum'", "4242", "text val=(hidden)"),
        ("<input type='text' name='billingCCNumber'", "4242", "text val=(hidden)"),
        ("<input type='submit' name='pay-by-card'", "Pay by card", "submit val=Pay by card"),
        ("<input type='password'", "", "password"),
        ("<input type='text' name='cardnumber'", "", "text"),
    ]

    /// A page with no card number field: an expiry date there can be a passport's.
    private static let otherPageFields: [TypedField] = [
        ("<input type='text' name='cc-exp'", "12/31", "text val=(hidden)"),
        ("<input type='text' name='ccexp'", "1231", "text val=(hidden)"),
        ("<input type='text' name='cc_month'", "12", "text val=(hidden)"),
        ("<input type='text' name='inputCcExp'", "12/31", "text val=(hidden)"),
        ("<input type='text' name='verification_value'", "123", "text val=(hidden)"),
        ("<input type='text' name='expiry'", "12/31", "text val=12/31"),
        ("<input type='text' name='passport_expiry'", "2031-05-01", "text val=2031-05-01"),
        ("<input type='text' name='acc_number'", "99881", "text val=99881"),
        ("<input type='text' name='accNumber'", "99882", "text val=99882"),
        ("<input type='text' name='success_num'", "3", "text val=3"),
        ("<input type='radio' name='card_type'", "visa", "radio val=visa"),
    ]

    private func typedPage(_ typedFields: [TypedField]) async throws -> BrowserFixturePage {
        let fields = typedFields.enumerated().map {
            "\($1.html) placeholder='f\($0)' style='display:block;width:200px;height:24px;margin:4px'>"
        }
        let p = try await page(BrowserFixtureHTML.reset + "<body>\(fields.joined())</body>")
        for (i, field) in typedFields.enumerated() {
            _ = try await p.eval("document.querySelector('[placeholder=f\(i)]').value = '\(field.value)'; true")
        }
        return p
    }

    /// The snapshot's JSON, after checking what it says about each of `typedFields`.
    @discardableResult
    private func checkBackbone(_ p: BrowserFixturePage, _ typedFields: [TypedField]) async throws -> String {
        let value = try await p.eval(BrowserUseJS.getBackbone(maxDepth: 5))
        let raw = try XCTUnwrap(value as? String)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        var inputs: Set<String> = []
        func collect(_ nodes: [[String: Any]]) {
            for n in nodes {
                if let input = n["input"] as? String { inputs.insert(input) }
                collect(n["children"] as? [[String: Any]] ?? [])
            }
        }
        collect(try XCTUnwrap(root["backbone"] as? [[String: Any]]))
        for (i, field) in typedFields.enumerated() {
            XCTAssertTrue(inputs.contains("\(field.expected) ph=f\(i)"),
                          "\(field.html): \(inputs.first { $0.hasSuffix(" ph=f\(i)") } ?? "missing")")
        }
        return raw
    }

    func testBackboneHidesCardAndPasswordValues() async throws {
        let p = try await typedPage(Self.cardPageFields)
        let raw = try await checkBackbone(p, Self.cardPageFields)
        for secret in ["hunter2", "4242", "482913", "2031"] {
            XCTAssertFalse(raw.contains(secret), secret)
        }
        // What the agent reads is made from the same tree.
        let text = try await p.run(#"{"action":"get_backbone"}"#).text
        XCTAssertTrue(text.contains("val=(hidden)"), text)
        XCTAssertFalse(text.contains("hunter2"), text)
    }

    /// Without a card number field, only names that say "card" or "cc" make an expiry date the card's.
    func testBackboneKeepsOtherExpiryDatesReadable() async throws {
        try await checkBackbone(try await typedPage(Self.otherPageFields), Self.otherPageFields)
    }

    /// A password field that "show password" turned into a text field stays hidden when its name says what it is.
    func testBackboneHidesAShownPassword() async throws {
        let p = try await page(BrowserFixtureHTML.reset
            + "<body><input type='password' name='password' value='hunter2' style='width:200px;height:24px'></body>")
        _ = try await p.eval("document.querySelector('input').type = 'text'; true")
        let value = try await p.eval(BrowserUseJS.getBackbone(maxDepth: 5))
        let raw = try XCTUnwrap(value as? String)
        XCTAssertTrue(raw.contains("text val=(hidden)"), raw)
        XCTAssertFalse(raw.contains("hunter2"), raw)
    }

    /// fill_form refuses exactly the fields whose value the snapshot hides.
    func testFillFormRefusesTheFieldsTheSnapshotHides() async throws {
        for typedFields in [Self.cardPageFields, Self.otherPageFields] {
            let p = try await typedPage(typedFields)
            let targets = typedFields.enumerated().filter {
                !$1.value.isEmpty && !$1.html.contains("'submit'") && !$1.html.contains("'radio'")
            }
            let fields = targets.map { BrowserFillField(field: "[placeholder=f\($0.offset)]", value: "x") }
            let raw = try await p.eval(BrowserUseJS.fillFormScript(fields: fields)) as? String
            let results = try XCTUnwrap(BrowserFillResult.decode(raw))
            XCTAssertEqual(results.count, targets.count)
            for (target, result) in zip(targets, results) {
                XCTAssertEqual(result.result != BrowserFillResult.filled, target.element.expected.hasSuffix("(hidden)"),
                               "\(target.element.html): \(result.result)")
            }
        }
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
