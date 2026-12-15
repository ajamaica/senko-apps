import XCTest

final class SenkoWidgetUITests: XCTestCase {
    @MainActor
    func testWidgetGalleryShowsSenkoLayouts() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES", "-homeTaskPinsV1", "event,reminder"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.alerts.buttons["Open"].exists { springboard.alerts.buttons["Open"].tap() }
        app.terminate()
        XCUIDevice.shared.press(.home)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(forDuration: 1.5)
        let editButton = springboard.buttons["Edit"]
        if editButton.waitForExistence(timeout: 3) { editButton.tap() }
        let add = springboard.buttons["Add Widget"]
        if add.waitForExistence(timeout: 3) { add.tap() }
        else {
            let plural = springboard.buttons["Add Widgets"]
            XCTAssertTrue(plural.waitForExistence(timeout: 3), springboard.debugDescription)
            plural.tap()
        }
        let search = springboard.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), springboard.debugDescription)
        search.tap()
        search.typeText("Senko")
        let result = springboard.staticTexts["Senko"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5), springboard.debugDescription)
        result.tap()
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Senko widget gallery"
        attachment.lifetime = .keepAlways
        self.add(attachment)
        let addWidget = springboard.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Add Widget")).firstMatch
        XCTAssertTrue(addWidget.waitForExistence(timeout: 5), springboard.debugDescription)
        let preview = springboard.buttons["Senko, Senko"].firstMatch
        preview.swipeLeft()
        let medium = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        medium.name = "Senko medium widget"
        medium.lifetime = .keepAlways
        self.add(medium)
        addWidget.tap()
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 5) { done.tap() }

    }
}
