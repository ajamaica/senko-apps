import XCTest

/// Opts into the fixed DEBUG cache fixture through the actual Settings route.
/// These rows are synthetic; this suite makes no live ChatStore persistence claim.
@MainActor
final class ChatStorageUITests: XCTestCase {
    private func launch(failure: Bool = false, seed: Bool = true, delay: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                                "-senko-storage-fixture"]
        if seed { app.launchArguments.append("-senko-storage-fixture-seed") }
        if failure { app.launchArguments.append("-senko-storage-fixture-failure") }
        if delay { app.launchArguments.append("-senko-storage-fixture-delay") }
        app.launch()
        return app
    }

    func testLoadingDoesNotInventEmptyChatsOrZeroSizes() {
        let app = launch(delay: true)
        openStorage(app)
        // The Style spinner is a plain element with the "In progress" label, not a system progress indicator.
        XCTAssertTrue(app.otherElements["storage.loading"].exists)
        XCTAssertFalse(app.staticTexts["No chats yet"].exists)
        XCTAssertFalse(app.buttons["storage.chat.A"].exists)
        XCTAssertTrue(app.buttons["storage.chat.A"].waitForExistence(timeout: 10))
    }

    private func openStorage(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        for title in ["Advanced", "Storage"] {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            for _ in 0..<10 where !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.isHittable)
            row.tap()
        }
        XCTAssertTrue(app.navigationBars["Storage"].waitForExistence(timeout: 10))
    }

    func testCancelClearAndRelaunchThroughSettings() {
        continueAfterFailure = false
        var app = launch()
        openStorage(app)
        let alpha = app.buttons["storage.chat.A"]
        XCTAssertTrue(alpha.waitForExistence(timeout: 10))
        XCTAssertTrue(alpha.label.contains("140"))
        alpha.tap()
        XCTAssertTrue(app.buttons["storage.browse"].waitForExistence(timeout: 5))
        app.buttons["storage.browse"].tap()
        XCTAssertTrue(app.backButton.waitForExistence(timeout: 5))
        app.backButton.tap()
        app.buttons["storage.clear"].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["storage.browse"].exists)
        app.buttons["storage.clear"].tap()
        app.alerts.buttons["Clear chat files"].tap()
        XCTAssertTrue(app.staticTexts["No Senko files"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["storage.clear"].isEnabled)
        app.backButton.tap()
        XCTAssertTrue(app.buttons["storage.chat.A"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["storage.chat.B"].exists)
        app.terminate()
        app = launch(seed: false)
        openStorage(app)
        XCTAssertTrue(app.buttons["storage.chat.A"].waitForExistence(timeout: 10))
        app.buttons["storage.chat.A"].tap()
        XCTAssertTrue(app.staticTexts["No Senko files"].waitForExistence(timeout: 5))
        app.backButton.tap()
        app.buttons["storage.chat.B"].tap()
        XCTAssertTrue(app.buttons["storage.browse"].waitForExistence(timeout: 5))
    }

    func testCleanupFailureRetainsMeasuredBytesAndScope() {
        continueAfterFailure = false
        let app = launch(failure: true)
        openStorage(app)
        XCTAssertTrue(app.buttons["storage.chat.A"].waitForExistence(timeout: 10))
        app.buttons["storage.chat.A"].tap()
        app.buttons["storage.clear"].tap()
        app.alerts.buttons["Clear chat files"].tap()
        let incomplete = app.staticTexts["Some files could not be read or deleted. Shown sizes may be incomplete."]
        XCTAssertTrue(incomplete.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["storage.browse"].label.contains("100"))
        XCTAssertTrue(app.staticTexts["Deletes this chat’s files and keeps the conversation."].exists)
    }
}
