import XCTest

final class AppleProviderUITests: XCTestCase {
    @MainActor
    func testAppleSetupDoesNotAskForCredentials() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        addUIInterruptionMonitor(withDescription: "System dialogs") { alert in
            for title in ["Cancel", "Don’t Allow", "Don't Allow", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.alerts.buttons["Cancel"].exists { springboard.alerts.buttons["Cancel"].tap() }
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()
        let connection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "AI connection")).firstMatch
        XCTAssertTrue(connection.waitForExistence(timeout: 10))
        connection.tap()
        let custom = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Custom providers")).firstMatch
        for _ in 0..<4 where !custom.isHittable { app.swipeUp() }
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        custom.tap()
        XCTAssertTrue(app.navigationBars["Custom providers"].waitForExistence(timeout: 5))
        if app.buttons["Add provider"].exists { app.buttons["Add provider"].firstMatch.tap() }
        else {
            app.navigationBars.buttons.element(boundBy: app.navigationBars.buttons.count - 1).tap()
            app.buttons["Add Provider"].firstMatch.tap()
        }
        let apple = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Apple Intelligence")).firstMatch
        XCTAssertTrue(apple.waitForExistence(timeout: 5))
        apple.tap()
        // The status section sits above the Add button; check it before scrolling it away.
        XCTAssertTrue(app.staticTexts["Private Cloud Compute"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertFalse(app.buttons["Sign in with Apple"].exists)
        // When Apple Intelligence is unavailable (e.g. CI simulators) the status section grows and the
        // lazy list does not create the Add row until it scrolls into view.
        let addButton = app.buttons["Add Apple Intelligence"]
        for _ in 0..<4 where !addButton.exists { app.swipeUp() }
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Apple provider availability and no-key setup"
        capture.lifetime = .keepAlways
        add(capture)
    }
}
