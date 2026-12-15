import XCTest

@MainActor
final class FoldersSettingsUITests: XCTestCase {
    private func launchAdvanced() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        app.buttons["Settings"].tap()
        let advanced = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Advanced")).firstMatch
        for _ in 0..<5 where !advanced.isHittable { app.swipeUp() }
        XCTAssertTrue(advanced.waitForExistence(timeout: 10))
        advanced.tap()
        return app
    }

    private func open(_ label: String, in app: XCUIApplication) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        for _ in 0..<5 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
    }

    func testSharedVisibilityCancelThenSaveAndRestore() {
        let app = launchAdvanced()
        open("Shared folders", in: app)
        open("Shared", in: app)
        let toggle = app.switches["Show in Files app"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let original = toggle.value as? String
        toggle.tap()
        app.backButton.tap()
        open("Shared", in: app)
        XCTAssertEqual(toggle.value as? String, original, "Back must discard the visibility draft")
        toggle.tap()
        app.buttons["Save"].tap()
        open("Shared", in: app)
        XCTAssertNotEqual(toggle.value as? String, original)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Shared visibility saved"
        attachment.lifetime = .keepAlways
        add(attachment)
        toggle.tap()
        app.buttons["Save"].tap()
        open("Shared", in: app)
        XCTAssertEqual(toggle.value as? String, original, "The test restores the user's initial value")
    }

    func testConnectOpensNativeFolderPickerAndCancelKeepsSettings() {
        let app = launchAdvanced()
        open("External folders", in: app)
        let connect = app.buttons["Connect folder"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        connect.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(app.navigationBars["External folders"].waitForExistence(timeout: 5))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "External folders after picker cancel"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
