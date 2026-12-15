import XCTest

@MainActor
final class SkillsSettingsUITests: XCTestCase {
    private func openSkills(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        for title in ["Advanced", "Skills"] {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
            for _ in 0..<8 where !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.tap()
        }
    }

    private func findFixture(_ name: String, in app: XCUIApplication) {
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(name + "\n")
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 10))
    }

    func testPasteImportPersistsAfterRelaunch() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        let name = "skills-ui-\(UUID().uuidString.lowercased())"
        app.launch()
        openSkills(app)
        app.buttons["Add skill"].tap()
        XCTAssertTrue(app.buttons["Import skill"].waitForExistence(timeout: 5))
        app.buttons["Import skill"].tap()
        XCTAssertTrue(app.buttons["Choose File…"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls.buttons["File"].isSelected)
        app.segmentedControls.buttons["Paste"].tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("---\nname: \(name)\ndescription: Inert local fixture\nunknown: preserve\n---\nNo commands. Test text only.")
        app.buttons["Import"].tap()
        findFixture(name, in: app)
        app.terminate()
        app.launch()
        openSkills(app)
        findFixture(name, in: app)
        // Delete only this test's UUID fixture using the ordinary detail confirmation.
        app.staticTexts[name].tap()
        let remove = app.buttons["Delete Skill"]
        for _ in 0..<8 where !remove.isHittable { app.swipeUp() }
        remove.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertFalse(app.staticTexts[name].exists)
    }
}
