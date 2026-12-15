import XCTest

/// The sheet `senko-machines` shows before a command runs on a build machine (the fixture `-styleTourPrompt
/// confirmation-machine`, DEBUG only): Run once stays off until the end of the command has been on screen.
final class MachineConfirmationUITests: XCTestCase {
    func testRunOnceWaitsForTheWholeCommand() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-styleTourPrompt", "confirmation-machine"]
        app.launch()
        let run = app.buttons["confirmation.allow"]
        XCTAssertTrue(run.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["confirmation.deny"].isEnabled, "no is always there")
        let code = app.staticTexts["confirmation.code"]
        XCTAssertTrue(code.exists)
        XCTAssertFalse(run.isEnabled, "off while the command's end is below the fold")
        // Dragged from the sheet's own text (the command's middle can sit under the buttons): the sheet grows, then scrolls.
        let subject = app.staticTexts["Studio Mac"]
        for _ in 0..<4 where !run.isEnabled {
            subject.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.staticTexts["confirmation.title"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -3)))
        }
        if let folder = ProcessInfo.processInfo.environment["CODE_GATE_SHOTS"] {
            try? XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("machine-sheet-read.png"))
        }
        XCTAssertTrue(run.isEnabled, "the whole command was on screen")
    }
}
