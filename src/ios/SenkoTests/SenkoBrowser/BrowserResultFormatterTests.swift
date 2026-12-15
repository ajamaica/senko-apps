import XCTest
@testable import Senko

/// Result-formatting goldens from fixed script dictionaries (browser-
/// automation spec §13 item 2). Expected text matches the shipped wording
/// pinned by `BrowserPageScriptsCharacterizationTests`.
final class BrowserResultFormatterTests: XCTestCase {
    private func text(_ json: String) -> String { BrowserResultFormatter.result(fromScript: json).text }

    func testClick() {
        XCTAssertEqual(text(##"{"clicked":true,"tag":"BUTTON","text":"Press me"}"##), "Clicked <BUTTON>\n  Text: Press me")
        XCTAssertEqual(text(##"{"clicked":true,"tag":"A","text":"","x":20,"y":21}"##), "Clicked <A>\n  Position: (20, 21)")
        let long = String(repeating: "z", count: 300)
        XCTAssertEqual(text("{\"clicked\":true,\"tag\":\"P\",\"text\":\"\(long)\"}"),
                       "Clicked <P>\n  Text: " + String(repeating: "z", count: 200))
    }

    func testTypedHoveredScrolled() {
        XCTAssertEqual(text(##"{"typed":true,"selector":"#q","length":3}"##), "Typed 3 chars into #q")
        XCTAssertEqual(text(##"{"hovered":true,"tag":"LI","text":"x"}"##), "Hovered <LI>\n  Text: x")
        XCTAssertEqual(text(##"{"scrolled":true,"direction":"down","amount":300,"scrollY":300,"scrollHeight":5000,"viewportHeight":844}"##),
                       "Scrolled down 300px\n  Scroll Y: 300\n  Page height: 5000\n  Viewport height: 844")
        XCTAssertEqual(text(##"{"scrolled":true,"direction":"up","amount":50,"element":"div#small","scrollTop":0,"scrollHeight":1000,"clientHeight":100,"otherScrollable":["a"],"hint":"h"}"##),
                       "Scrolled up 50px\n  Page height: 1000")
    }

    func testTextWithTitleAndCaps() {
        XCTAssertEqual(text(##"{"title":"T","text":"body","length":4,"source":"main"}"##), "Title: T\nText (4 chars):\nbody")
        XCTAssertEqual(text(##"{"text":"Heading","length":7}"##), "Text (7 chars):\nHeading")
        let long = String(repeating: "a", count: 15_000)
        let out = text("{\"title\":\"\",\"text\":\"\(long)\",\"length\":15000}")
        XCTAssertEqual(out, "Text (15000 chars):\n" + String(repeating: "a", count: 10_000))
    }

    func testFoundElements() {
        let json = ##"{"count":25,"shown":2,"elements":[{"index":0,"tag":"A","id":null,"className":"it","text":"Item 0","href":"https://x.test/p","rect":{"x":0,"y":0,"width":1,"height":1,"pageX":0,"pageY":0,"visible":true}},{"index":1,"tag":"DIV","id":"d","className":null,"text":"","href":null,"rect":{}}]}"##
        XCTAssertEqual(text(json), "Found 25 element(s) (showing 2):\n  [0] <A> \"Item 0\" → https://x.test/p\n  [1] <DIV> #d")
    }

    func testGenericSortedKeys() {
        XCTAssertEqual(text(##"{"url":"u","forms":2,"title":"T","flag":false,"ratio":1.5,"nothing":null,"list":[1,"a/b"]}"##),
                       "  flag: false\n  forms: 2\n  list: [1,\"a/b\"]\n  nothing: null\n  ratio: 1.5\n  title: T\n  url: u")
    }

    func testCollected() {
        let json = ##"{"itemsCollected":2,"totalItemsSeen":5,"scrollSteps":1,"scrollPosition":800,"itemSelector":"li","items":["one","a\n\n\n\nb"]}"##
        XCTAssertEqual(text(json), "Collected 2 unique items (5 total seen) over 1 scroll steps\n  Item selector: li\n  Final scroll position: 800\n\n[1] one\n[2] a\n\nb")
    }

    func testBackboneRendering() {
        let json = ##"{"nodeCount":3,"depth":2,"merged":1,"backbone":[{"tag":"NAV","id":"n","cls":"a b","sel":"#n","role":"navigation","rect":"0,0 10x10","pageXY":"0,0","children":[{"tag":"A","sel":"#n > a","text":"Home","href":"/h","rect":"1,1 5x5","pageXY":"1,1"},{"tag":"INPUT","sel":"input","img":"1x1 s","input":"text ph=x","rect":"2,2 3x3","pageXY":"2,2"}]}]}"##
        XCTAssertEqual(text(json), """
        Page backbone: 3 nodes, depth 2, 1 merged
        <NAV> #n .a.b [navigation] | #n | 0,0 10x10
          <A> | #n > a | 1,1 5x5
            "Home"
            → /h
          <INPUT> | input | 2,2 3x3
            img: 1x1 s
            input: text ph=x
        """)
    }

    func testBackboneNestingCap() {
        var node: [String: Any] = ["tag": "B", "sel": "b", "rect": "r"]
        for _ in 0..<100 { node = ["tag": "D", "sel": "d", "rect": "r", "children": [node]] }
        let out = BrowserResultFormatter.text(for: ["backbone": [node], "nodeCount": 101, "depth": 101, "merged": 0])
        XCTAssertEqual(out.components(separatedBy: "<D>").count - 1, 64)
        XCTAssertTrue(out.contains("nesting deeper than 64 levels not shown"))
    }

    func testErrorsAndJunk() {
        let e = BrowserResultFormatter.result(fromScript: ##"{"error":"Element not found: #x"}"##)
        XCTAssertFalse(e.success); XCTAssertEqual(e.text, "Error: Element not found: #x")
        XCTAssertFalse(BrowserResultFormatter.result(fromScript: nil).success)
        XCTAssertEqual(BrowserResultFormatter.result(fromScript: "plain").text, "plain")
        // Wrong types never trap.
        XCTAssertEqual(text(##"{"clicked":true,"tag":5,"x":"1","y":null}"##), "Clicked <?>")
        XCTAssertEqual(text(##"{"scrolled":true,"amount":1.7976931348623157e308}"##), "Scrolled down 1.7976931348623157e+308px")
        XCTAssertEqual(text(##"{"clicked":1,"tag":"A"}"##), "  clicked: 1\n  tag: A", "a number is not the boolean flag")
    }

    func testDOMChangeLine() {
        XCTAssertEqual(BrowserResultFormatter.domChangeLine(nil), "")
        XCTAssertEqual(BrowserResultFormatter.domChangeLine(["mutations": 0]), "DOM: no changes detected")
        let line = BrowserResultFormatter.domChangeLine([
            "mutations": 9, "startURL": "a", "url": "b", "added": ["LI": 3, "DIV": 5, "P": 1],
            "removed": 2, "attributes": 1, "texts": 0, "newTexts": ["x", "y", "z", "w"], "title": "T",
        ])
        XCTAssertEqual(line, "DOM: 9 mutations; navigated to b; added 5 DIV, 3 LI, 1 P; removed 2 nodes; 1 attribute and 0 text updates; new text: x | y | z; title: T")
    }
}
