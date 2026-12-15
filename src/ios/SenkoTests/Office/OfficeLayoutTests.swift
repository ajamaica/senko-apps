import XCTest
@testable import Senko

/// The editor's layout rules (plan rulings 6, 7 and 9; SPEC "Accessibility" 3),
/// pinned by layout/cases.json. Android mirror: OfficeLayoutTest.kt.
final class OfficeLayoutTests: XCTestCase {
    private func root() throws -> [String: Any] {
        try XCTUnwrap(OfficeFixtures.json("layout/cases.json") as? [String: Any])
    }

    func testChromeCases() throws {
        let cases = try XCTUnwrap(try root()["chrome"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 14)
        for c in cases {
            let i = c["input"] as! [String: Any], e = c["expected"] as! [String: Any], name = c["name"] as! String
            let chrome = OfficeLayout.chrome(.init(
                width: i["width"] as! Double, height: i["height"] as! Double, keyboard: i["keyboard"] as! Double,
                textWidthTwips: i["textWidthTwips"] as! Int, editingCell: i["editingCell"] as! Bool,
                formatOpen: i["formatOpen"] as! Bool, saveError: i["saveError"] as! Bool))
            XCTAssertEqual(chrome.pageColumnWidth, e["pageColumnWidth"] as! Double, accuracy: 0.001, name)
            XCTAssertEqual(chrome.formatAsSidePanel, e["formatAsSidePanel"] as! Bool, name)
            XCTAssertEqual(chrome.showsTitleRow, e["showsTitleRow"] as! Bool, name)
            XCTAssertEqual(chrome.cellBar.rawValue, e["cellBar"] as! String, name)
            XCTAssertEqual(chrome.draftCardWidth, e["draftCardWidth"] as! Double, accuracy: 0.001, name)
        }
    }

    func testResizeCases() throws {
        let cases = try XCTUnwrap(try root()["resize"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 6)
        for c in cases {
            let drawn = c["drawn"] as! Double, larger = c["larger"] as! Bool, column = c["column"] as! Double
            XCTAssertEqual(OfficeLayout.resizeStep(drawn: drawn, larger: larger, column: column),
                           c["expected"] as! Double, accuracy: 0.001, "\(drawn) \(larger) \(column)")
        }
    }

    func testThePageColumnFollowsTheTextWidth() {
        XCTAssertEqual(OfficeLayout.pageColumnWidth(available: 2000, textWidthTwips: 9360), 671.8, accuracy: 0.001)
        XCTAssertEqual(OfficeLayout.pageColumnWidth(available: 2000, textWidthTwips: 12960), 914.8, accuracy: 0.001)
        XCTAssertEqual(OfficeLayout.pageColumnWidth(available: 300, textWidthTwips: 9360), 300, accuracy: 0.001,
                       "never wider than the room")
        XCTAssertEqual(OfficeLayout.pageColumnWidth(available: 2000, textWidthTwips: 720), 320, accuracy: 0.001, "the minimum")
    }

    func testPageCases() throws {
        let cases = try XCTUnwrap(try root()["page"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 20)
        for c in cases {
            let i = c["input"] as! [String: Any], e = c["expected"] as! [String: Any], name = c["name"] as! String
            let p = i["page"] as! [String: Any]
            let chrome = OfficeLayout.chrome(.init(
                width: i["width"] as! Double, height: i["height"] as! Double, keyboard: i["keyboard"] as! Double,
                textWidthTwips: i["textWidthTwips"] as! Int, editingCell: i["editingCell"] as! Bool,
                formatOpen: i["formatOpen"] as! Bool, saveError: i["saveError"] as! Bool,
                wideClass: i["wideClass"] as! Bool,
                page: .init(width: p["width"] as! Int, left: p["left"] as! Int, right: p["right"] as! Int),
                hardwareKeyboard: i["hardwareKeyboard"] as! Bool))
            XCTAssertEqual(chrome.mode.rawValue, e["mode"] as! String, name)
            XCTAssertEqual(chrome.pageColumnWidth, e["pageColumnWidth"] as! Double, accuracy: 0.001, name)
            XCTAssertEqual(chrome.formatAsSidePanel, e["formatAsSidePanel"] as! Bool, name)
            XCTAssertEqual(chrome.showsTitleRow, e["showsTitleRow"] as! Bool, name)
            XCTAssertEqual(chrome.cellBar.rawValue, e["cellBar"] as! String, name)
            XCTAssertEqual(chrome.showsKeyboardBar, e["showsKeyboardBar"] as! Bool, name)
            if let expected = e["page"] as? [String: Any] {
                guard let frame = chrome.page else { XCTFail("\(name): no page frame"); continue }
                let fields: [(String, Double)] = [
                    ("zoom", frame.zoom), ("sheetX", frame.sheetX), ("sheetWidth", frame.sheetWidth),
                    ("textLeft", frame.textLeft), ("textRight", frame.textRight), ("textTop", frame.textTop)]
                for (key, value) in fields {
                    XCTAssertEqual(value, expected[key] as! Double, accuracy: 0.001, "\(name) \(key)")
                }
            } else {
                XCTAssertNil(chrome.page, name)
            }
        }
    }

    func testWideCases() throws {
        let cases = try XCTUnwrap(try root()["wide"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 8)
        for c in cases {
            let width = c["width"] as! Double, height = c["height"] as! Double
            XCTAssertEqual(OfficeLayout.isWideWindow(width: width, height: height), c["expected"] as! Bool, "\(width) × \(height)")
        }
    }

    func testOldChromeCasesStayInThePhoneLayout() throws {
        let cases = try XCTUnwrap(try root()["chrome"] as? [[String: Any]])
        for c in cases {
            let i = c["input"] as! [String: Any], name = c["name"] as! String
            let chrome = OfficeLayout.chrome(.init(
                width: i["width"] as! Double, height: i["height"] as! Double, keyboard: i["keyboard"] as! Double,
                textWidthTwips: i["textWidthTwips"] as! Int, editingCell: i["editingCell"] as! Bool,
                formatOpen: i["formatOpen"] as! Bool, saveError: i["saveError"] as! Bool))
            XCTAssertEqual(chrome.mode, .phone, name)
            XCTAssertNil(chrome.page, name)
            XCTAssertTrue(chrome.showsKeyboardBar, name)
        }
    }

    func testTheZoomRoundsDownAndStopsAtOne() {
        XCTAssertEqual(OfficeLayout.zoom(width: 2000, page: OfficeLayout.letterPage), 1, "never above 1:1")
        XCTAssertEqual(OfficeLayout.zoom(width: 874, page: OfficeLayout.letterPage), 0.99, accuracy: 1e-12, "826 of 826.2")
        XCTAssertEqual(OfficeLayout.zoom(width: 667, page: OfficeLayout.letterPage), 0.74, accuracy: 1e-12)
        XCTAssertEqual(OfficeLayout.zoom(width: 668, page: OfficeLayout.letterPage), 0.75, accuracy: 1e-12)
        XCTAssertEqual(OfficeLayout.minPageZoom, 0.75)
    }
}
