import XCTest

extension XCUIApplication {
    /// iPhone Duo's outer display puts bar items in a rail beside the content, outside
    /// the navigation bar element, so `navigationBars.buttons` finds nothing there.
    /// UIKit gives the native back button this identifier in every layout. Screens with
    /// their own Back button (Settings' Advanced page, Assistant identity, the introduction)
    /// don't have it; tap those with `buttons["Back"]`.
    var backButton: XCUIElement { buttons["BackButton"].firstMatch }

    /// One of Docs' bottom tool bar's buttons (Format, Insert, Styles, Find). A docked keyboard covers the bar, so after
    /// typing this closes the keyboard first (the keyboard bar's Hide Keyboard), as a person would.
    func officeTool(_ id: String) -> XCUIElement {
        let tool = buttons[id].firstMatch
        let hide = buttons["office.editor.hideKeyboard"].firstMatch
        // The keyboard can still be on its way up (the page takes its focus back after a sheet closes): wait a moment
        // for its bar rather than reading a bar that is about to be covered.
        if hide.waitForExistence(timeout: 1) { hide.tap() }
        _ = tool.waitForExistence(timeout: 5)
        return tool
    }
}
