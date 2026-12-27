import XCTest
@testable import Senko

/// The studio shell's layout and visibility rules (docs/design/senko-style.md, "Studio app shell").
final class StudioShellRulesTests: XCTestCase {
    private let tabletop = StudioForm.tabletop(upper: 320, flatTop: 336)

    func testTop() {
        XCTAssertEqual(StudioShellRules.top(form: .compact, hasSideRail: true), .folded)
        XCTAssertEqual(StudioShellRules.top(form: .compact, hasSideRail: false), .phone)
        XCTAssertEqual(StudioShellRules.top(form: tabletop, hasSideRail: true), .folded)
        XCTAssertEqual(StudioShellRules.top(form: .wide, hasSideRail: true), .wide)
        XCTAssertEqual(StudioShellRules.top(form: .landscape, hasSideRail: false), .wide)
    }
    func testPlacements() {
        XCTAssertEqual(StudioShellRules.tools(form: .compact), .strip)
        XCTAssertEqual(StudioShellRules.tools(form: tabletop), .strip)
        XCTAssertEqual(StudioShellRules.tools(form: .wide), .column)
        XCTAssertEqual(StudioShellRules.tools(form: .landscape), .rail)
        XCTAssertEqual(StudioShellRules.panel(form: .compact), .inPlace)
        XCTAssertEqual(StudioShellRules.panel(form: tabletop), .inPlace)
        XCTAssertEqual(StudioShellRules.panel(form: .wide), .inspector)
        XCTAssertEqual(StudioShellRules.panel(form: .landscape), .sheet)
    }
    func testStripHidesOnlyForTheSoftwareKeyboard() {
        XCTAssertTrue(StudioShellRules.showsStrip(form: .compact, keyboardUp: false))
        XCTAssertFalse(StudioShellRules.showsStrip(form: .compact, keyboardUp: true))
        XCTAssertFalse(StudioShellRules.showsStrip(form: .wide, keyboardUp: false))
        XCTAssertFalse(StudioShellRules.showsStrip(form: .landscape, keyboardUp: false))
    }
    func testAPanelThatReplacesTheWorkspaceTakesTheContextBarToo() {
        XCTAssertFalse(StudioShellRules.showsWorkspace(form: .compact, panel: .replacesWorkspace))
        XCTAssertFalse(StudioShellRules.showsContextBar(form: .compact, hasContext: true, panel: .replacesWorkspace))
        XCTAssertTrue(StudioShellRules.showsWorkspace(form: .compact, panel: .fromStage(limit: 280)))
        XCTAssertTrue(StudioShellRules.showsContextBar(form: .compact, hasContext: true, panel: nil))
        XCTAssertFalse(StudioShellRules.showsContextBar(form: .compact, hasContext: false, panel: nil))
        XCTAssertFalse(StudioShellRules.showsContextBar(form: .wide, hasContext: true, panel: nil))
        XCTAssertTrue(StudioShellRules.showsWorkspace(form: .wide, panel: .replacesWorkspace))
    }
    func testPanelHeight() {
        XCTAssertEqual(StudioShellRules.panelHeight(content: 200, room: 400, limit: 280, keyboardUp: false), 200)
        XCTAssertEqual(StudioShellRules.panelHeight(content: 500, room: 400, limit: 280, keyboardUp: false), 280)
        XCTAssertEqual(StudioShellRules.panelHeight(content: 500, room: 240, limit: nil, keyboardUp: false), 240)
        XCTAssertEqual(StudioShellRules.panelHeight(content: 500, room: 90, limit: nil, keyboardUp: true), 120)
        XCTAssertEqual(StudioShellRules.panelHeight(content: 200, room: -10, limit: nil, keyboardUp: false), 0)
    }
}
