import WebKit
import XCTest
@testable import Senko

/// The clean-room `execute_js` wrapper and stringifier, called directly
/// (browser-automation spec §4.11, §13 "Existing", R1). These are the 23
/// normaliser cases that the retired source-scraping test covered, now
/// against `BrowserJSReturn` on a real page.
@MainActor
final class BrowserJSReturnTests: XCTestCase {
    private static var page: BrowserFixturePage?

    private func page() async throws -> BrowserFixturePage {
        if let p = Self.page { return p }
        let p = try await BrowserFixturePage(
            "<html><body style='margin:0'><div id=d style='width:100px;height:50px'>hello</div><div>two</div></body></html>")
        Self.page = p
        return p
    }

    override class func tearDown() {
        MainActor.assumeIsolated { page?.close(); page = nil }
        super.tearDown()
    }

    private func run(_ script: String) async throws -> String {
        let web = try await page().manager.webView
        let value = try await web.callAsyncJavaScript(BrowserJSReturn.wrap(script), arguments: [:], in: nil,
                                                      contentWorld: .page)
        return BrowserJSReturn.stringify(value)
    }

    private func sorted(_ s: String) -> String {
        guard let v = try? JSONSerialization.jsonObject(with: Data(s.utf8), options: [.fragmentsAllowed]),
              let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
        else { return s }
        return String(decoding: d, as: UTF8.self)
    }

    private static let rect1234 = #"{"bottom":6,"height":4,"left":1,"right":4,"top":2,"width":3,"x":1,"y":2}"#

    func testDOMRects() async throws {
        let direct = try await run("return document.getElementById('d').getBoundingClientRect();")
        XCTAssertEqual(sorted(direct), #"{"bottom":50,"height":50,"left":0,"right":100,"top":0,"width":100,"x":0,"y":0}"#)
        let constructed = try await run("return new DOMRect(1,2,3,4);")
        XCTAssertEqual(sorted(constructed), Self.rect1234)
        let inArray = try await run("return [new DOMRect(1,2,3,4)];")
        XCTAssertEqual(sorted(inArray), "[\(Self.rect1234)]")
        let inObject = try await run("return {r: new DOMRect(1,2,3,4)};")
        XCTAssertEqual(sorted(inObject), "{\"r\":\(Self.rect1234)}")
        let readOnly = try await run("return new DOMRectReadOnly(5,6,7,8);")
        XCTAssertEqual(sorted(readOnly), #"{"bottom":14,"height":8,"left":5,"right":12,"top":6,"width":7,"x":5,"y":6}"#)
    }

    func testOrdinaryValues() async throws {
        let plain = try await run("return {a:1,b:'x'};")
        XCTAssertEqual(sorted(plain), #"{"a":1,"b":"x"}"#)
        let array = try await run("return [1,2,3];")
        XCTAssertEqual(array, "[1,2,3]")
        let nested = try await run("return {o:{p:[1,{q:2}]}};")
        XCTAssertEqual(sorted(nested), #"{"o":{"p":[1,{"q":2}]}}"#)
        let string = try await run("return 'plain string';")
        XCTAssertEqual(string, "plain string")
        let number = try await run("return 42;")
        XCTAssertEqual(number, "42")
        let bool = try await run("return true;")
        XCTAssertEqual(bool, "true")
        let null = try await run("return null;")
        XCTAssertEqual(null, "null")
        let none = try await run("var x = 1;")
        XCTAssertEqual(none, "null")
        let stringified = try await run("return JSON.stringify({count:3});")
        XCTAssertEqual(stringified, #"{"count":3}"#)
    }

    func testAwaitAndEarlyReturn() async throws {
        let awaited = try await run("const v = await Promise.resolve({ok:1}); return v;")
        XCTAssertEqual(awaited, #"{"ok":1}"#)
        let early = try await run("if (true) { return {early:1}; } return {late:1};")
        XCTAssertEqual(early, #"{"early":1}"#)
        let trailingComment = try await run("return 7 // no newline after this comment")
        XCTAssertEqual(trailingComment, "7")
    }

    func testRobustness() async throws {
        let circular = try await run("var a={}; a.self=a; a.n=1; return a;")
        XCTAssertEqual(sorted(circular), #"{"n":1,"self":"[circular]"}"#)
        let shared = try await run("var s={k:1}; return {a:s,b:s};")
        XCTAssertEqual(sorted(shared), #"{"a":{"k":1},"b":{"k":1}}"#, "a repeated (non-cyclic) reference is not circular")
        let error = try await run("return new Error('boom');")
        let e = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(error.utf8)) as? [String: Any])
        XCTAssertEqual(e.keys.sorted(), ["message", "name", "stack"])
        XCTAssertEqual(e["message"] as? String, "boom")
        let date = try await run("return new Date(0);")
        XCTAssertEqual(date, "1970-01-01T00:00:00.000Z")
        let nonFinite = try await run("return {n: NaN, i: Infinity, m: -Infinity, b: 10n};")
        XCTAssertEqual(sorted(nonFinite), #"{"b":"10","i":"Infinity","m":"-Infinity","n":"NaN"}"#)
        let node = try await run("return document.getElementById('d');")
        XCTAssertEqual(sorted(node), #"{"id":"d","nodeName":"DIV","text":"hello"}"#)
        let list = try await run("return document.querySelectorAll('div');")
        XCTAssertEqual(sorted(list), #"[{"id":"d","nodeName":"DIV","text":"hello"},{"id":null,"nodeName":"DIV","text":"two"}]"#)
        let deep = try await run("var o={},c=o; for(var i=0;i<50;i++){c.n={};c=c.n;} return o;")
        XCTAssertEqual(deep.components(separatedBy: "{\"n\":").count - 1, 32)
        XCTAssertTrue(deep.contains("\"[max depth]\""))
        let omitted = try await run("return {f(){}, s: Symbol('x'), k: 1, u: undefined, arr: [function(){}, 2]};")
        XCTAssertEqual(sorted(omitted), #"{"arr":[null,2],"k":1,"u":null}"#)
        let set = try await run("return new Set([1,2]);")
        XCTAssertEqual(set, "[1,2]")
        let bigIterable = try await run("return new Set(Array.from({length: 1500}, (_, i) => i));")
        XCTAssertEqual(try (JSONSerialization.jsonObject(with: Data(bigIterable.utf8)) as? [Any])?.count, 1000)
        let window = try await run("return window;")
        XCTAssertFalse(window.isEmpty, "the whole window object is bounded, not a hang or crash")
    }

    func testThrownErrorPropagates() async throws {
        let web = try await page().manager.webView
        do {
            _ = try await web.callAsyncJavaScript(BrowserJSReturn.wrap("throw new Error('user threw');"),
                                                  arguments: [:], in: nil, contentWorld: .page)
            XCTFail("expected an exception")
        } catch {
            let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? "\(error)"
            XCTAssertTrue(message.contains("user threw"), message)
        }
    }

    // MARK: - Native stringifier

    func testStringify() {
        XCTAssertEqual(BrowserJSReturn.stringify(nil), "null")
        XCTAssertEqual(BrowserJSReturn.stringify(NSNull()), "null")
        XCTAssertEqual(BrowserJSReturn.stringify("s"), "s")
        XCTAssertEqual(BrowserJSReturn.stringify(NSNumber(value: 3)), "3")
        XCTAssertEqual(BrowserJSReturn.stringify(NSNumber(value: true)), "true")
        XCTAssertEqual(BrowserJSReturn.stringify(["a": Double.nan]), #"{"a":null}"#)
        XCTAssertEqual(BrowserJSReturn.stringify([Double.infinity, 1.5]), "[null,1.5]")
        XCTAssertEqual(BrowserJSReturn.stringify(["u": "a/b"]), #"{"u":"a/b"}"#)
        XCTAssertEqual(BrowserJSReturn.stringify(Date(timeIntervalSince1970: 0)), "\"1970-01-01T00:00:00Z\"")
        XCTAssertEqual(BrowserJSReturn.stringify([URL(string: "https://x.test")!]), #"["https://x.test"]"#)
        var deep: Any = 1
        for _ in 0..<70 { deep = [deep] }
        let s = BrowserJSReturn.stringify(deep)
        XCTAssertTrue(s.contains("[truncated: nesting deeper than 64 levels]"), s)
        XCTAssertEqual(s.components(separatedBy: "[").count - 1, 65 + 1)
    }
}
