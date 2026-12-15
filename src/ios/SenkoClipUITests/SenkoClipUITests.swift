import XCTest

@MainActor
final class SenkoClipUITests: XCTestCase {
    func testChatComposerAndSuggestion() {
        let app = XCUIApplication()
        app.launchEnvironment["_XCAppClipURL"] = "https://senko.computer/clip/chat"
        app.launch()
        let send = app.buttons["clip.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        XCTAssertFalse(send.isEnabled)
        app.buttons["Help me write a thank-you message"].tap()
        XCTAssertTrue(send.isEnabled)
        XCTAssertFalse(app.buttons["Get Senko for phone tasks and more"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Senko App Clip chat"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testUnsupportedInvocationRequiresExplicitChatChoice() {
        let app = XCUIApplication()
        app.launchEnvironment["_XCAppClipURL"] = "https://senko.computer/clip/pairs"
        app.launch()
        XCTAssertTrue(app.staticTexts["This demo link isn’t available"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["clip.send"].exists)
        app.buttons["Try Senko chat"].tap()
        XCTAssertTrue(app.buttons["clip.send"].waitForExistence(timeout: 5))
    }
}
