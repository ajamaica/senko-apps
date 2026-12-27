import XCTest
@testable import Senko

/// The Office app shell's layout and visibility rules (docs/design/senko-style.md, "Office app shell").
@MainActor
final class OfficeShellRulesTests: XCTestCase {
    func testLayout() {
        XCTAssertEqual(OfficeShellLayout.resolve(width: 390, height: 844, regularWidth: false, hasSideRail: false, supportsWide: true), .phone)
        XCTAssertEqual(OfficeShellLayout.resolve(width: 466, height: 678, regularWidth: false, hasSideRail: true, supportsWide: true), .folded)
        XCTAssertEqual(OfficeShellLayout.resolve(width: 669, height: 951, regularWidth: true, hasSideRail: false, supportsWide: true), .wide)
        XCTAssertEqual(OfficeShellLayout.resolve(width: 932, height: 430, regularWidth: true, hasSideRail: false, supportsWide: true), .phone)   // landscape phone
        XCTAssertEqual(OfficeShellLayout.resolve(width: 669, height: 951, regularWidth: true, hasSideRail: false, supportsWide: false), .phone)  // Docs outside page mode
        XCTAssertEqual(OfficeShellLayout.resolve(width: 669, height: 951, regularWidth: true, hasSideRail: true, supportsWide: true), .wide)
    }

    func testRail() {
        XCTAssertEqual(OfficeShellRail.shown(toolsTop: 234, step: 60, keyboardTop: nil), [.undo, .redo, .ask])
        XCTAssertEqual(OfficeShellRail.shown(toolsTop: 234, step: 60, keyboardTop: 328), [.undo])
        XCTAssertEqual(OfficeShellRail.dropped(toolsTop: 234, step: 60, keyboardTop: 328), [.redo, .ask])
        XCTAssertEqual(OfficeShellRail.shown(toolsTop: 234, step: 60, keyboardTop: 420), [.undo, .redo, .ask])
        XCTAssertEqual(OfficeShellRail.shown(toolsTop: 234, step: 60, keyboardTop: 200), [])
        XCTAssertEqual(OfficeShellRail.askOpenTools(), [.undo])
    }

    func testDock() {
        XCTAssertTrue(OfficeShellRules.showsDock(layout: .phone, isEditingText: false, askOpen: false))
        XCTAssertFalse(OfficeShellRules.showsDock(layout: .folded, isEditingText: true, askOpen: false))   // also the hardware-keyboard case
        XCTAssertFalse(OfficeShellRules.showsDock(layout: .phone, isEditingText: false, askOpen: true))
        XCTAssertFalse(OfficeShellRules.showsDock(layout: .wide, isEditingText: false, askOpen: false))
        XCTAssertTrue(OfficeShellRules.showsDock(layout: .folded, isEditingText: false, askOpen: false))
        XCTAssertTrue(OfficeShellRules.panelIsSide(layout: .phone, width: 700))
        XCTAssertFalse(OfficeShellRules.panelIsSide(layout: .phone, width: 699))
        XCTAssertFalse(OfficeShellRules.panelIsSide(layout: .folded, width: 466))   // the folded Duo, however it is held
        XCTAssertFalse(OfficeShellRules.panelIsSide(layout: .wide, width: 900))
    }

    /// The keyboard bar: while text is edited, over a software keyboard, or for what has no other home. A hardware keyboard
    /// with nothing to show leaves no 60 pt strip.
    func testKeyboardBarRule() {
        XCTAssertFalse(OfficeShellRules.showsKeyboardBar(isEditingText: true, softwareKeyboardUp: false, dropped: [], hasAppTools: false))
        XCTAssertTrue(OfficeShellRules.showsKeyboardBar(isEditingText: true, softwareKeyboardUp: true, dropped: [], hasAppTools: false))
        XCTAssertTrue(OfficeShellRules.showsKeyboardBar(isEditingText: true, softwareKeyboardUp: false, dropped: [.ask], hasAppTools: false))
        XCTAssertTrue(OfficeShellRules.showsKeyboardBar(isEditingText: true, softwareKeyboardUp: false, dropped: [], hasAppTools: true))
        for up in [false, true] {
            for dropped in [[], [.ask], OfficeShellRail.Tool.allCases] as [[OfficeShellRail.Tool]] {
                for tools in [false, true] {
                    XCTAssertFalse(OfficeShellRules.showsKeyboardBar(isEditingText: false, softwareKeyboardUp: up, dropped: dropped,
                                                                     hasAppTools: tools), "\(up) \(dropped) \(tools)")
                }
            }
        }
    }
}
