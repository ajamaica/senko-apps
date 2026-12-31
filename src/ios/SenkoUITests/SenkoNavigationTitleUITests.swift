import XCTest

@MainActor
final class SenkoNavigationTitleUITests: XCTestCase {
    private func open(_ identifier: String, arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES"]
        app.launchArguments += arguments
        app.launch()
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 25))
        button.tap()
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func title(_ name: String, in app: XCUIApplication) -> CGRect {
        let bar = app.navigationBars[name].firstMatch
        let label = bar.staticTexts[name].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 10))
        capture(app, name)
        let frame = label.frame
        assertCentered(frame, in: app, name: name)
        return frame
    }

    private func assertCentered(_ frame: CGRect, in app: XCUIApplication, name: String) {
        // The 466 × 678 Duo cover display reserves the right-hand rail outside the content.
        let isDuoCover = app.frame.size == CGSize(width: 466, height: 678)
        let center = isDuoCover ? app.frame.minX + 201 : app.frame.midX
        XCTAssertEqual(frame.midX, center, accuracy: 3, name)
    }

    func testProductionTitlesStayInOnePlace() {
        let app = open("home.production")
        var first: CGRect?
        // The Photos tab keeps its "images" id.
        for (name, id) in [("Videos", "videos"), ("Photos", "images"), ("Code", "code"), ("Terminal", "terminal")] {
            let tab = app.buttons["production.tab." + id]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            let frame = title(name, in: app)
            if let first {
                XCTAssertEqual(frame.midX, first.midX, accuracy: 2)
                XCTAssertEqual(frame.height, first.height, accuracy: 2)
            } else { first = frame }
        }
    }

    func testOfficeTitlesFollowTheSelectedLibrary() {
        let app = open("home.office")
        for (identifier, name) in [("docs", "Documents"), ("sheets", "Spreadsheets"), ("slides", "Presentations")] {
            let tab = app.buttons["office.tab." + identifier]
            XCTAssertTrue(tab.waitForExistence(timeout: 12))
            tab.tap()
            title(name, in: app)
        }
    }

    func testSettingsTitle() {
        let app = open("Settings")
        title("Settings", in: app)
    }

    func testChatTitleWithoutSpokenReplies() {
        let app = open("Start task", arguments: ["-voice.output.readRepliesAloud", "NO"])
        let button = app.buttons["Change model"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["Spoken reply settings"].exists)
        assertCentered(button.frame, in: app, name: "Change model")
    }

    func testModelPickerReturnsToChat() {
        let app = open("Start task", arguments: ["-voice.output.readRepliesAloud", "YES"])
        let button = app.buttons["Change model"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 12))
        let speaker = app.buttons["Spoken reply settings"].firstMatch
        XCTAssertTrue(speaker.waitForExistence(timeout: 5))
        XCTAssertTrue(speaker.isHittable)
        assertCentered(button.frame, in: app, name: "Change model")
        capture(app, "Chat")
        button.tap()
        title("Choose model", in: app)
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        app.buttons["picker.done"].tap()
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertTrue(button.isHittable)
        assertCentered(button.frame, in: app, name: "Change model")
        capture(app, "ChatBack")
    }

    func testFilesTitleTracksSelection() {
        let app = open("home.files")
        let normal = title("Files", in: app)
        app.buttons["files.select"].tap()
        let selection = title("0 selected", in: app)
        XCTAssertEqual(normal.midX, selection.midX, accuracy: 2)
        XCTAssertEqual(normal.height, selection.height, accuracy: 2)
        app.buttons["files.select"].tap()
        title("Files", in: app)
    }
}
