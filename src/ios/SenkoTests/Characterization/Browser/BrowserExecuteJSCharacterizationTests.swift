import XCTest
@testable import Senko

/// `execute_js` result normalisation and text, ported from the retired
/// `Standalone/BrowserUseDOMRectCloneTests.swift` (which scraped the wrapper
/// out of the source file). Same 23 cases, now through the real action on a
/// fixture page, compared byte for byte where the output is deterministic
/// (browser-automation spec §4.11; §13 "Existing").
@MainActor
final class BrowserExecuteJSCharacterizationTests: XCTestCase {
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

    private func js(_ script: String) async throws -> BrowserActionResult {
        try await page().run("{\"action\":\"execute_js\",\"script\":\(JSONArg.quote(script))}")
    }

    private func text(_ script: String, file: StaticString = #filePath, line: UInt = #line) async throws -> String {
        let r = try await js(script)
        XCTAssertTrue(r.success, r.text, file: file, line: line)
        return r.text
    }

    /// JSON text re-serialised with sorted keys, so object key order (which
    /// JSONSerialization does not fix) doesn't matter.
    private func sorted(_ s: String) -> String {
        guard let v = try? JSONSerialization.jsonObject(with: Data(s.utf8), options: [.fragmentsAllowed]),
              let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed]) else { return s }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: - DOM types that used to vanish or crash

    func testDOMRectDirect() async throws {
        let v1 = try await text("return document.getElementById('d').getBoundingClientRect();")
        XCTAssertEqual(sorted(v1),
                       #"{"bottom":50,"height":50,"left":0,"right":100,"top":0,"width":100,"x":0,"y":0}"#)
    }

    func testDOMRectConstructed() async throws {
        let v2 = try await text("return new DOMRect(1,2,3,4);")
        XCTAssertEqual(sorted(v2),
                       #"{"bottom":6,"height":4,"left":1,"right":4,"top":2,"width":3,"x":1,"y":2}"#)
    }

    func testArrayOfDOMRect() async throws {
        let v3 = try await text("return [new DOMRect(1,2,3,4)];")
        XCTAssertEqual(sorted(v3),
                       #"[{"bottom":6,"height":4,"left":1,"right":4,"top":2,"width":3,"x":1,"y":2}]"#)
    }

    func testNestedDOMRect() async throws {
        let v4 = try await text("return {r: new DOMRect(1,2,3,4)};")
        XCTAssertEqual(sorted(v4),
                       #"{"r":{"bottom":6,"height":4,"left":1,"right":4,"top":2,"width":3,"x":1,"y":2}}"#)
    }

    func testDOMRectReadOnly() async throws {
        let v5 = try await text("return new DOMRectReadOnly(5,6,7,8);")
        XCTAssertEqual(sorted(v5),
                       #"{"bottom":14,"height":8,"left":5,"right":12,"top":6,"width":7,"x":5,"y":6}"#)
    }

    // MARK: - Ordinary returns are untouched

    func testPlainObject() async throws {
        let v6 = try await text("return {a:1,b:'x'};")
        XCTAssertEqual(sorted(v6), #"{"a":1,"b":"x"}"#)
    }

    func testArray() async throws {
        let v7 = try await text("return [1,2,3];")
        XCTAssertEqual(v7, "[1,2,3]")
    }

    func testNestedPlain() async throws {
        let v8 = try await text("return {o:{p:[1,{q:2}]}};")
        XCTAssertEqual(sorted(v8), #"{"o":{"p":[1,{"q":2}]}}"#)
    }

    func testStringVerbatim() async throws {
        let v9 = try await text("return 'plain string';")
        XCTAssertEqual(v9, "plain string")
    }

    func testNumber() async throws {
        let v10 = try await text("return 42;")
        XCTAssertEqual(v10, "42")
    }

    func testBool() async throws {
        let v11 = try await text("return true;")
        XCTAssertEqual(v11, "true")
    }

    func testNull() async throws {
        let v12 = try await text("return null;")
        XCTAssertEqual(v12, "null")
    }

    func testNoReturn() async throws {
        let v13 = try await text("var x = 1;")
        XCTAssertEqual(v13, "null")
    }

    func testStringifiedJSONPassesThrough() async throws {
        let v14 = try await text("return JSON.stringify({count:3});")
        XCTAssertEqual(v14, #"{"count":3}"#)
    }

    // MARK: - await and early return

    func testAwait() async throws {
        let v15 = try await text("const v = await Promise.resolve({ok:1}); return v;")
        XCTAssertEqual(v15, #"{"ok":1}"#)
    }

    func testEarlyReturn() async throws {
        let v16 = try await text("if (true) { return {early:1}; } return {late:1};")
        XCTAssertEqual(v16, #"{"early":1}"#)
    }

    // MARK: - Robustness

    func testCircular() async throws {
        let v17 = try await text("var a={}; a.self=a; a.n=1; return a;")
        XCTAssertEqual(sorted(v17), #"{"n":1,"self":"[circular]"}"#)
    }

    func testErrorObject() async throws {
        let raw = try await text("return new Error('boom');")
        let v = try XCTUnwrap(CharJSON.object(raw))
        XCTAssertEqual(v.keys.sorted(), ["message", "name", "stack"])
        XCTAssertEqual(v["name"] as? String, "Error")
        XCTAssertEqual(v["message"] as? String, "boom")
    }

    func testDate() async throws {
        let v18 = try await text("return new Date(0);")
        XCTAssertEqual(v18, "1970-01-01T00:00:00.000Z")
    }

    func testNonFiniteNumbers() async throws {
        let v19 = try await text("return {n: NaN, i: Infinity, m: -Infinity, b: 10n};")
        XCTAssertEqual(sorted(v19),
                       #"{"b":"10","i":"Infinity","m":"-Infinity","n":"NaN"}"#)
    }

    func testDOMNode() async throws {
        let v20 = try await text("return document.getElementById('d');")
        XCTAssertEqual(sorted(v20),
                       #"{"id":"d","nodeName":"DIV","text":"hello"}"#)
    }

    func testNodeList() async throws {
        let v21 = try await text("return document.querySelectorAll('div');")
        XCTAssertEqual(sorted(v21),
                       #"[{"id":"d","nodeName":"DIV","text":"hello"},{"id":null,"nodeName":"DIV","text":"two"}]"#)
    }

    func testDepthCap() async throws {
        let t = try await text("var o={},c=o; for(var i=0;i<50;i++){c.n={};c=c.n;} return o;")
        XCTAssertEqual(t.components(separatedBy: "{\"n\":").count - 1, 32)
        XCTAssertTrue(t.contains("\"[max depth]\""))
    }

    func testThrownErrorSurfacesAsToolError() async throws {
        let r = try await js("throw new Error('user threw');")
        XCTAssertFalse(r.success)
        XCTAssertEqual(r.text, "Error: JavaScript error: Error: user threw")
    }

    // MARK: - Beyond the port

    func testFunctionsAndSymbolsOmitted() async throws {
        let v22 = try await text("return {f(){}, s: Symbol('x'), k: 1, u: undefined};")
        XCTAssertEqual(sorted(v22), #"{"k":1,"u":null}"#)
    }

    func testErrorKeyIsNotFailure() async throws {
        let r = try await js("return {error:'nope'};")
        XCTAssertTrue(r.success)
        XCTAssertEqual(r.text, #"{"error":"nope"}"#)
    }

    func testEmptyScript() async throws {
        let r = try await page().run(#"{"action":"execute_js","script":""}"#)
        XCTAssertEqual(r.text, "Error: execute_js requires 'script'")
        XCTAssertFalse(r.success)
    }

    func testStringifyHelper() {
        XCTAssertEqual(BrowserUseManager.stringifyJSReturn(nil), "null")
        XCTAssertEqual(BrowserUseManager.stringifyJSReturn("s"), "s")
        XCTAssertEqual(BrowserUseManager.stringifyJSReturn(NSNumber(value: 3)), "3")
        XCTAssertEqual(BrowserUseManager.stringifyJSReturn(["a": Double.nan]), #"{"a":null}"#)
        var deep: Any = 1
        for _ in 0..<70 { deep = [deep] }
        let s = BrowserUseManager.stringifyJSReturn(deep)
        XCTAssertTrue(s.contains("[truncated: nesting deeper than 64 levels]"), s)
        XCTAssertEqual(s.components(separatedBy: "[").count - 1, 65 + 1)
    }
}
