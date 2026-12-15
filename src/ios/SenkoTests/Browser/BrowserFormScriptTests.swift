import WebKit
import XCTest
@testable import Senko

/// The fill_form and submit-intent page scripts on src/shared/browser/fixtures/forms.html in a real web view, case by
/// case from fill-form-cases.json and submit-intent-cases.json. Android twin: androidTest browser/BrowserFormScriptTest.kt.
@MainActor
final class BrowserFormScriptTests: XCTestCase {
    private var pool: BrowserTabPool!
    private var manager: BrowserUseManager!

    override func setUp() async throws {
        pool = BrowserTabPool()
        manager = pool.createTab(id: 1, inUse: false, restore: false).manager
        // A phone-sized viewport, so a click by point finds the element there.
        manager.webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        try await loadForms()
    }

    override func tearDown() async throws {
        for t in pool?.tabs ?? [] { _ = pool.closeTab(id: t.id) }
        manager = nil; pool = nil
    }

    // MARK: Fixtures

    private static func shared(_ path: String, file: StaticString = #filePath) throws -> Data {
        var dir = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent("src/shared/browser/" + path)
            if FileManager.default.fileExists(atPath: candidate.path) { return try Data(contentsOf: candidate) }
            dir = dir.deletingLastPathComponent()
        }
        throw NSError(domain: "BrowserFormScriptTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(path) not found"])
    }

    private func loadForms() async throws {
        let html = String(decoding: try Self.shared("fixtures/forms.html"), as: UTF8.self)
        manager.webView.loadHTMLString(html, baseURL: URL(string: "https://forms.example/"))
        var ready = false
        for _ in 0..<100 where !ready {
            try await Task.sleep(nanoseconds: 50_000_000)
            ready = ((try? await js("document.getElementById('h-go') !== null")) as? Bool) == true
        }
        XCTAssertTrue(ready, "forms.html loaded")
        // Counts submits and the events the fill fires, so "never submits" and "input + change" are checked.
        _ = try await js("""
            window.__t = { submits: 0, input: 0, change: 0 };
            document.addEventListener('submit', function (e) { window.__t.submits++; e.preventDefault(); }, true);
            document.addEventListener('input', function () { window.__t.input++; }, true);
            document.addEventListener('change', function () { window.__t.change++; }, true);
            true
            """)
    }

    private func js(_ script: String) async throws -> Any? {
        try await BrowserScript.evaluate(script, in: manager.webView, deadline: 5)
    }

    private func object(_ data: Data) throws -> Any { try JSONSerialization.jsonObject(with: data) }

    // MARK: fill_form

    func testFillFormCases() async throws {
        let cases = try XCTUnwrap(try object(Self.shared("fixtures/fill-form-cases.json")) as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        var filled = 0
        for c in cases {
            let name = try XCTUnwrap(c["case"] as? String)
            let fields = try XCTUnwrap(c["fields"] as? [[String: String]]).map {
                BrowserFillField(field: $0["field"] ?? "", value: $0["value"] ?? "")
            }
            let raw = try await js(BrowserUseJS.fillFormScript(fields: fields)) as? String
            let results = try XCTUnwrap(BrowserFillResult.decode(raw), name)
            let expected = try XCTUnwrap(c["expected"] as? [[String: String]]).map {
                BrowserFillResult(field: $0["field"] ?? "", result: $0["result"] ?? "", value: $0["value"])
            }
            XCTAssertEqual(results, expected, name)
            filled += expected.filter { $0.result == "filled" }.count
        }
        let countsValue = try await js("JSON.stringify(window.__t)")
        let counts = try XCTUnwrap(countsValue as? String)
        let t = try XCTUnwrap(try object(Data(counts.utf8)) as? [String: Int])
        XCTAssertEqual(t["submits"], 0, "fill_form never submits")
        XCTAssertEqual(t["input"], filled, "one input event per filled field")
        XCTAssertEqual(t["change"], filled, "one change event per filled field")
        let untouched = try await js("[ '#c-pass', '#d-card', '#d-name' ].map(function (s) { return document.querySelector(s).value; }).join('')")
        XCTAssertEqual(untouched as? String, "", "refused fields keep their value")
        let hash = try await js("location.hash")
        XCTAssertEqual(hash as? String, "", "no navigation")
    }

    /// Each filled field gets a brief outline that goes away again.
    func testFillOutlinesThenRestores() async throws {
        _ = try await js(BrowserUseJS.fillFormScript(fields: [BrowserFillField(field: "Title", value: "Hi")]))
        let during = try await js("document.getElementById('g-title').style.outlineStyle")
        XCTAssertEqual(during as? String, "solid")
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let after = try await js("document.getElementById('g-title').style.outlineStyle")
        XCTAssertEqual(after as? String, "")
    }

    // MARK: submit intent

    func testSubmitIntentCases() async throws {
        let file = try XCTUnwrap(try object(Self.shared("fixtures/submit-intent-cases.json")) as? [String: Any])
        let cases = try XCTUnwrap(file["cases"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let name = try XCTUnwrap(c["case"] as? String)
            let selector = try XCTUnwrap(c["selector"] as? String)
            let input: BrowserActionInput
            switch c["action"] as? String {
            case "click": input = Self.input(.click, selector: selector)
            case "type_enter": input = Self.input(.type, selector: selector, text: "hello\n")
            default: XCTFail("unknown action in \(name)"); continue
            }
            let expected = try XCTUnwrap(c["expected"] as? [String: Any])
            let intent = await manager.submitIntent(for: input)
            XCTAssertEqual(intent, BrowserSubmitIntent(submits: expected["submits"] as? Bool ?? false,
                                                       sensitive: expected["sensitive"] as? Bool ?? false,
                                                       label: expected["label"] as? String), name)
        }
        let countsValue = try await js("JSON.stringify(window.__t)")
        let counts = try XCTUnwrap(countsValue as? String)
        XCTAssertTrue(counts.contains("\"submits\":0"), "submit intent never submits")
    }

    /// Only a click, or a type that ends with Enter, has an intent; a click by point reads the element there.
    func testSubmitIntentOnlyForClickAndEnter() async throws {
        let plainType = await manager.submitIntent(for: Self.input(.type, selector: "#b-email", text: "hello"))
        XCTAssertNil(plainType)
        let read = await manager.submitIntent(for: Self.input(.getText, selector: "#b-send"))
        XCTAssertNil(read)
        _ = try await js("document.getElementById('c-signin').scrollIntoView(); true")
        let centreValue = try await js("""
            (function () { var r = document.getElementById('c-signin').getBoundingClientRect();
            return JSON.stringify({ x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) }); })()
            """)
        let centre = try XCTUnwrap(centreValue as? String)
        let point = try XCTUnwrap(try object(Data(centre.utf8)) as? [String: Int])
        let byPoint = await manager.submitIntent(for: BrowserActionInput(
            action: .click, url: nil, selector: nil, text: nil, coordinateX: point["x"], coordinateY: point["y"],
            direction: nil, amount: nil, script: nil, userAgent: nil, maxDepth: nil, tabId: nil))
        XCTAssertEqual(byPoint, BrowserSubmitIntent(submits: true, sensitive: true, label: "Sign in"))
        let missing = await manager.submitIntent(for: Self.input(.click, selector: "#nothing-here"))
        XCTAssertEqual(missing, BrowserSubmitIntent(submits: false, sensitive: false, label: nil))
    }

    /// browser_use type with text ending in "\n" (ruling R11): the break is dropped, Enter's keys fire with keyCode 13,
    /// and an input in a form submits; a textarea gets no submit. The value is a valid email: requestSubmit runs the
    /// form's validation, so an invalid one would fire no submit event.
    func testTypeEnterSubmitsInputButNotTextarea() async throws {
        _ = try await js("window.__keys = []; document.addEventListener('keydown', function (e) { window.__keys.push(e.key + ':' + e.code + ':' + e.keyCode); }, true); true")
        let blocked = try await js(BrowserUseJS.type(selector: "#b-email", text: "hello\n")) as? String
        XCTAssertTrue(blocked?.contains("\"pressedEnter\":true,\"submitted\":false") == true, "validation stopped it: \(blocked ?? "nil")")
        let blockedCount = try await js("String(window.__t.submits)")
        XCTAssertEqual(blockedCount as? String, "0")
        let typed = try await js(BrowserUseJS.type(selector: "#b-email", text: "ada@example.com\n")) as? String
        XCTAssertTrue(typed?.contains("\"pressedEnter\":true,\"submitted\":true") == true, typed ?? "nil")
        let afterInput = try await js("window.__t.submits + '|' + document.getElementById('b-email').value + '|' + (window.__keys.indexOf('Enter:Enter:13') !== -1)")
        XCTAssertEqual(afterInput as? String, "1|ada@example.com|true")
        let area = try await js(BrowserUseJS.type(selector: "#b-message", text: "hi\r\n")) as? String
        XCTAssertTrue(area?.contains("\"submitted\":false") == true, area ?? "nil")
        let afterArea = try await js("window.__t.submits + '|' + document.getElementById('b-message').value")
        XCTAssertEqual(afterArea as? String, "1|hi", "a textarea gets no submit")
        let plain = try await js(BrowserUseJS.type(selector: "#g-title", text: "no enter")) as? String
        XCTAssertFalse(plain?.contains("pressedEnter") ?? true)
        let cancelled = try await js("""
            document.getElementById('h-q').addEventListener('keydown', function (e) { if (e.key === 'Enter') e.preventDefault(); });
            true
            """)
        XCTAssertEqual(cancelled as? Bool, true)
        _ = try await js(BrowserUseJS.type(selector: "#h-q", text: "jobs\n"))
        let afterCancel = try await js("String(window.__t.submits)")
        XCTAssertEqual(afterCancel as? String, "1", "a page that cancels Enter's keydown keeps the form")
    }

    private static func input(_ action: BrowserAction, selector: String?, text: String? = nil) -> BrowserActionInput {
        BrowserActionInput(action: action, url: nil, selector: selector, text: text, coordinateX: nil, coordinateY: nil,
                           direction: nil, amount: nil, script: nil, userAgent: nil, maxDepth: nil, tabId: nil)
    }
}
