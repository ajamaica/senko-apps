import XCTest

extension XCUIApplication {
    /// iPhone Duo's outer display puts bar items in a rail beside the content, outside
    /// the navigation bar element, so `navigationBars.buttons` finds nothing there.
    /// UIKit gives the native back button this identifier in every layout. Screens with
    /// their own Back button (Settings' Advanced page, Assistant identity, the introduction)
    /// don't have it; tap those with `buttons["Back"]`.
    var backButton: XCUIElement { buttons["BackButton"].firstMatch }

    /// One of an Office editor's tool buttons: a group of the app shell's dock by its name ("format", "cells"), or a
    /// bottom tool bar's button by its whole identifier (an editor not on the shell yet). A docked keyboard covers
    /// both, so after typing this closes the keyboard first (the keyboard bar's Hide Keyboard), as a person would.
    func officeTool(_ id: String) -> XCUIElement {
        let tool = buttons[id.contains(".") ? id : "office.dock." + id].firstMatch
        let hide = buttons["office.keyboard.hide"].firstMatch
        // The keyboard can still be on its way up (the page takes its focus back after a sheet closes): wait a moment
        // for its bar rather than reading a bar that is about to be covered.
        if hide.waitForExistence(timeout: 1) { hide.tap() }
        _ = tool.waitForExistence(timeout: 5)
        return tool
    }

    /// An Office editor's Close, in the shell's bar or on Duo's side rail.
    var officeClose: XCUIElement { buttons["office.close"] }

    /// Turns the device sideways and returns whether an Office editor's tool panel belongs beside the content then: from a
    /// window 700 wide (docs/design/senko-style.md, "Office app shell"). The folded Duo's display doesn't turn, in any app:
    /// its window stays 466 wide, so the panel stays a sheet there.
    func turnSideways(file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let window = windows.firstMatch
        let foldedDuo = window.frame.size == CGSize(width: 466, height: 678)
        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(foldedDuo ? 2 : 8)
        while window.frame.width <= window.frame.height, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let size = window.frame.size
        XCTAssertTrue(size.width > size.height || foldedDuo, "the window turns: \(size)", file: file, line: line)
        return size.width >= 700
    }

    /// An Office editor's one Ask Senko: in the keyboard bar while the keyboard covers Duo's rail, else in the shell's bar,
    /// rail or ribbon.
    var officeAsk: XCUIElement {
        let covered = buttons["office.keyboard.ask"].firstMatch
        return covered.waitForExistence(timeout: 1) ? covered : buttons["office.ask"].firstMatch
    }

    /// Scrolls a keyboard bar's formatting row until its button `id` is whole beside the shell's cluster, as a person would.
    /// Does nothing for a button that isn't in the row or already is whole.
    func showInKeyboardRow(_ id: String) {
        let row = scrollViews["office.keyboard.row"].firstMatch
        let button = row.buttons[id].firstMatch
        for _ in 0..<4 where button.exists && !row.frame.insetBy(dx: -1, dy: -1).contains(button.frame) {
            if button.frame.midX > row.frame.midX { row.swipeLeft(velocity: .slow) } else { row.swipeRight(velocity: .slow) }
        }
    }

    /// Whether the open tool panel's sheet is over `element`, as over Duo's lower rail buttons: XCUITest still calls such
    /// a button hittable.
    func officeToolPanelCovers(_ element: XCUIElement) -> Bool {
        let close = buttons["office.panel.close"].firstMatch
        return close.exists && element.frame.midY > close.frame.minY - 16 && element.frame.midY < frame.maxY
            && close.frame.minY > frame.height / 4
    }

    /// Opens an Office editor's find bar from the Document menu.
    func openOfficeFind() {
        openOfficeDocumentMenu()
        let find = buttons["office.menu.find"].firstMatch
        for _ in 0..<4 where !(find.exists && find.isHittable) { swipeUp(velocity: .slow) }
        find.tap()
    }

    /// Opens the Office app shell's Document menu from the title.
    func openOfficeDocumentMenu() {
        let title = buttons["office.title"].firstMatch
        _ = title.waitForExistence(timeout: 5)
        title.tap()
        _ = textFields["office.menu.name"].waitForExistence(timeout: 5)
    }

    /// The open Document menu's row `id` (or one of its buttons), scrolled into reach.
    func menuRow(_ id: String) -> XCUIElement {
        let row = descendants(matching: .any)[id].firstMatch
        _ = row.waitForExistence(timeout: 2)
        for _ in 0..<8 where !(row.exists && row.isHittable) { swipeUp(velocity: .slow) }
        return row
    }

    /// Renames the document in the Document menu's name field, and closes the menu.
    func renameOfficeDocument(to name: String) {
        openOfficeDocumentMenu()
        let field = textFields["office.menu.name"]
        field.tap()
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + name + "\n")
        buttons["office.menu.close"].firstMatch.tap()
        _ = field.waitForNonExistence(timeout: 5)
    }
}

extension XCUIElement {
    /// Scrolls this element up in short drags (a swipe throws a tile past a low panel) until `target` is there, hittable
    /// and wholly inside `bounds`.
    @MainActor
    func scroll(to target: XCUIElement, in bounds: CGRect, drags: Int = 12) {
        for _ in 0..<drags where !(target.exists && target.isHittable && bounds.contains(target.frame)) {
            coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }
}
