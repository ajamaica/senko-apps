import XCTest

final class ModelGroupSettingsUITests: XCTestCase {
    @MainActor
    func testContextLimitSurvivesRelaunch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SENKO_MODEL_SETTINGS_DISPOSABLE"] == "1", "Dedicated disposable app required")
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        let name = "Context test \(UUID().uuidString)"
        func openGroups() {
            let settings = app.buttons["Settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 30))
            settings.tap()
            let connection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "AI connection")).firstMatch
            XCTAssertTrue(connection.waitForExistence(timeout: 10))
            connection.tap()
            let groups = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Model groups")).firstMatch
            for _ in 0..<6 where !groups.isHittable { app.swipeUp() }
            XCTAssertTrue(groups.waitForExistence(timeout: 10))
            groups.tap()
        }
        app.launch()
        openGroups()
        app.buttons["models.addMenu"].tap()
        app.buttons["New Group"].tap()
        app.alerts.textFields.firstMatch.tap()
        app.alerts.textFields.firstMatch.typeText(name)
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
        let toggle = app.switches["Limit context size"]
        for _ in 0..<6 where !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.exists)
        toggle.tap()
        let limit = app.sliders["Context limit"]
        XCTAssertTrue(limit.waitForExistence(timeout: 5))
        XCTAssertEqual(limit.value as? String, "128K")
        app.terminate()
        app.launch()
        openGroups()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.tap()
        for _ in 0..<6 where !limit.isHittable { app.swipeUp() }
        XCTAssertTrue(limit.exists)
        XCTAssertEqual(limit.value as? String, "128K")
        let delete = app.buttons["Delete Group"]
        for _ in 0..<6 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        app.alerts.buttons["Delete"].tap()
    }
}
