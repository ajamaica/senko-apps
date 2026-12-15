import XCTest

final class MemoryManagementSettingsUITests: XCTestCase {
    @MainActor
    private func openMemory(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 25))
        app.buttons["Settings"].tap()
        let advanced = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Advanced")).firstMatch
        for _ in 0..<6 where !advanced.isHittable { app.swipeUp() }
        advanced.tap()
        let memory = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Memory")).firstMatch
        for _ in 0..<6 where !memory.isHittable { app.swipeUp() }
        memory.tap()
        XCTAssertTrue(app.navigationBars["Memory"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testEmptyGlobalSaveDiscardAndRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES", "-memorySettingsFixture"]
        app.launch()
        openMemory(app)
        XCTAssertTrue(app.staticTexts["No saved preferences yet. Open this file to add them."].exists)
        let global = app.buttons["memory.file.GLOBAL.md"]
        global.swipeLeft()
        XCTAssertFalse(app.buttons["Delete"].exists)
        global.tap()
        let editor = app.textViews["memory.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(editor.frame.height, 100)
        XCTAssertTrue(app.buttons["memory.save"].isEnabled)
        editor.tap()
        editor.typeText("Fixture preferences\nUse metric units.\n")
        app.buttons["memory.save"].tap()
        app.backButton.tap()
        XCTAssertTrue(app.staticTexts["Fixture preferences"].exists)
        app.buttons["memory.file.GLOBAL.md"].tap()
        editor.tap()
        editor.typeText("UNSAVED")
        app.backButton.tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["memory.file.GLOBAL.md"].tap()
        XCTAssertFalse((editor.value as? String ?? "").contains("UNSAVED"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Memory global editor"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.terminate()
        app.launch()
        openMemory(app)
        app.buttons["memory.file.GLOBAL.md"].tap()
        XCTAssertEqual(editor.value as? String, "Fixture preferences\nUse metric units.\n")
        app.backButton.tap()
        app.buttons["memory.file.notes.md"].tap()
        XCTAssertEqual(editor.value as? String, "Keep sibling\n日本語\n")
        app.backButton.tap()
        let daily = app.buttons["memory.file.2026-10-19.md"]
        daily.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertFalse(daily.exists)
        XCTAssertTrue(app.buttons["memory.file.GLOBAL.md"].exists)
        app.buttons["memory.file.notes.md"].tap()
        XCTAssertEqual(editor.value as? String, "Keep sibling\n日本語\n")
    }
}
