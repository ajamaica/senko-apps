import XCTest

/// The file browser's chrome and selection flow, on the `--uitest-files` fixture folder.
@MainActor
final class FileBrowserUITests: XCTestCase {
    /// The fixture's nine top-level entries, none hidden.
    private let fixtureCount = 9

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO",
                                "-fileBrowser.showHidden", "NO", "--uitest-files"]
        app.launch()
        XCTAssertTrue(app.buttons["files.close"].waitForExistence(timeout: 30))
        XCTAssertTrue(row("README.md", app).waitForExistence(timeout: 10))
        return app
    }

    /// A row's label also carries its size and date.
    private func row(_ name: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
    }

    private func enterSelection(_ app: XCUIApplication) {
        app.buttons["files.select"].tap()
        XCTAssertTrue(app.staticTexts["0 selected"].waitForExistence(timeout: 5))
    }

    private func count(_ number: Int, _ app: XCUIApplication) -> XCUIElement {
        app.staticTexts["\(number) selected"]
    }

    func testToolbarContractsAndHeader() {
        let app = launch()
        let header = app.staticTexts.matching(NSPredicate(format: "label == %@", "Files")).firstMatch
        XCTAssertTrue(header.exists)
        XCTAssertEqual(app.buttons["files.close"].label, "Close files")
        XCTAssertEqual(app.buttons["files.select"].label, "Select")
        XCTAssertFalse(app.buttons["files.options"].label.isEmpty)

        app.buttons["files.options"].tap()
        XCTAssertTrue(app.buttons["Import files"].waitForExistence(timeout: 5))
        app.buttons["Sort by"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Date modified"].waitForExistence(timeout: 5))
    }

    func testCloseDismissesTheBrowser() {
        let app = launch()
        app.buttons["files.close"].tap()
        XCTAssertTrue(app.buttons["files.select"].waitForNonExistence(timeout: 5))
    }

    func testSelectionFlowAndBatchActions() {
        let app = launch()
        enterSelection(app)
        let copy = app.buttons["Copy to…"]
        let move = app.buttons["Move to…"]
        XCTAssertEqual(app.buttons["files.select"].label, "Done")
        XCTAssertFalse(app.buttons["files.options"].isEnabled)
        XCTAssertFalse(copy.isEnabled)
        XCTAssertFalse(move.isEnabled)

        row("README.md", app).tap()
        XCTAssertTrue(count(1, app).waitForExistence(timeout: 5))
        XCTAssertTrue(copy.isEnabled)
        XCTAssertTrue(move.isEnabled)

        row("README.md", app).tap()
        XCTAssertTrue(count(0, app).waitForExistence(timeout: 5))
        XCTAssertFalse(copy.isEnabled)
        XCTAssertFalse(move.isEnabled)

        app.buttons["Select all"].tap()
        XCTAssertTrue(count(fixtureCount, app).waitForExistence(timeout: 5))

        app.buttons["files.select"].tap()
        XCTAssertTrue(app.buttons["files.options"].isEnabled)
        enterSelection(app)
    }

    func testBreadcrumbsHaveWideTargetsAndNavigate() {
        let app = launch()
        row("a", app).tap()
        let crumb = app.buttons["a"]
        XCTAssertTrue(app.staticTexts["This folder is empty"].waitForExistence(timeout: 5))
        XCTAssertTrue(crumb.exists)
        XCTAssertGreaterThanOrEqual(crumb.frame.width, 48)
        XCTAssertGreaterThanOrEqual(crumb.frame.height, 48)

        app.buttons["senko"].tap()
        XCTAssertTrue(row("README.md", app).waitForExistence(timeout: 5))
    }
}
