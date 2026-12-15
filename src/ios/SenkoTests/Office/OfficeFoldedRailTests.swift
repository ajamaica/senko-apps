import XCTest
@testable import Senko

/// The folded shell's rail (OfficeFoldedChrome): with the keyboard up, what doesn't fit above it goes into ⋯, so the
/// system never gathers the bar into its floating overflow capsule over the page.
final class OfficeFoldedRailTests: XCTestCase {
    // iPhone Duo's outer display: ✕ at y 260, a 48-point slot, so the tools start a step (60) under it.
    private let step: CGFloat = 60
    private let toolsTop: CGFloat = 320

    func testWithoutAKeyboardTheRailHoldsEveryTool() {
        XCTAssertEqual(OfficeFoldedRail.shown(toolsTop: toolsTop, step: step, keyboardTop: nil), [.undo, .redo, .ask, .share])
    }

    func testTheKeyboardMovesWhatItWouldCoverIntoMore() {
        // Room for two slots above the keyboard's bar: Undo, then ⋯.
        XCTAssertEqual(OfficeFoldedRail.shown(toolsTop: toolsTop, step: step, keyboardTop: 430), [.undo])
        // Room for four: Undo, Redo, Ask Senko, then ⋯.
        XCTAssertEqual(OfficeFoldedRail.shown(toolsTop: toolsTop, step: step, keyboardTop: 548), [.undo, .redo, .ask])
    }

    func testNoRoomLeavesOnlyMore() {
        XCTAssertEqual(OfficeFoldedRail.shown(toolsTop: toolsTop, step: step, keyboardTop: 340), [])
        XCTAssertEqual(OfficeFoldedRail.shown(toolsTop: toolsTop, step: step, keyboardTop: 200), [])
    }

    func testATallWindowNeverShowsMoreThanTheFourTools() {
        XCTAssertEqual(OfficeFoldedRail.shown(toolsTop: toolsTop, step: step, keyboardTop: 2000).count, 4)
    }
}
