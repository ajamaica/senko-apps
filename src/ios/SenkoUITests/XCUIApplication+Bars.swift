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

    /// An Office editor's one Ask Senko: in the keyboard bar while the keyboard covers Duo's rail, else in the shell's bar,
    /// rail or ribbon.
    var officeAsk: XCUIElement {
        let covered = buttons["office.keyboard.ask"].firstMatch
        return covered.waitForExistence(timeout: 1) ? covered : buttons["office.ask"].firstMatch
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
