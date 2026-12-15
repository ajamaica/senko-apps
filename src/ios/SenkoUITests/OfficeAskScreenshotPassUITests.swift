import XCTest

/// Ask Senko's screenshot pass for Slides and Sheets on the chat panel (phase 3 Task 6): each editor's panel at half,
/// collapsed (Senko just edited) and full, in light and dark, at the largest accessibility text size and in Arabic.
/// On the folded iPhone Duo these are the outer display's sheet with its actions in the side rail. Skipped unless
/// TEST_RUNNER_SENKO_SHOT_DIR is set; files are `ios-<app>-<state>-<variant>.png` there. The chat is scripted
/// (`-slidesAskFake` / `-sheetsAskFake`).
final class OfficeAskScreenshotPassUITests: XCTestCase {
    private enum Kind: String { case slides, sheets }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func folder() throws -> String {
        guard let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"] else {
            throw XCTSkip("screenshot pass: set TEST_RUNNER_SENKO_SHOT_DIR")
        }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return folder
    }

    @MainActor func testSlidesLight() throws { try walk(.slides, variant: "light") }
    @MainActor func testSlidesDark() throws { try walk(.slides, variant: "dark", dark: true) }
    @MainActor func testSheetsLight() throws { try walk(.sheets, variant: "light") }
    @MainActor func testSheetsDark() throws { try walk(.sheets, variant: "dark", dark: true) }
    @MainActor func testSlidesAccessibilityXXXL() throws {
        try walk(.slides, variant: "axxxl", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }
    @MainActor func testSheetsAccessibilityXXXL() throws {
        try walk(.sheets, variant: "axxxl", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }
    @MainActor func testSlidesArabic() throws { try walk(.slides, variant: "ar", language: "ar") }
    @MainActor func testSheetsArabic() throws { try walk(.sheets, variant: "ar", language: "ar") }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor
    private func eventually(_ timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    @MainActor
    private func walk(_ kind: Kind, variant: String, dark: Bool = false, language: String = "en", extra: [String] = []) throws {
        let folder = try folder()
        let p = kind.rawValue
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar" : "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                                kind == .slides ? "-slidesAskFake" : "-sheetsAskFake", "YES",
                                "-appearanceMode", dark ? "2" : "1",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        let tab = any(app, kind == .slides ? "office.tab.slides" : "office.tab.sheets")
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        XCTAssertTrue(app.buttons["office.add"].waitForExistence(timeout: 10))
        app.buttons["office.add"].tap()
        let new = app.buttons[kind == .slides ? "office.add.newPresentation" : "office.add.newSpreadsheet"]
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        let ready = kind == .slides ? app.buttons["slides.editor.done"] : any(app, "sheets.nameBox")
        if !ready.waitForExistence(timeout: 8), new.exists { new.tap() }
        XCTAssertTrue(ready.waitForExistence(timeout: 20))
        if kind == .sheets {
            // A cell a few rows down, so the collapsed panel's room over the grid shows.
            let cell = any(app, "sheets.cell.B6")
            XCTAssertTrue(cell.waitForExistence(timeout: 10))
            cell.tap()
        } else {
            let objects = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'slides.canvas.object.'"))
            XCTAssertTrue(eventually(20) { objects.count >= 1 })
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-\(p)-editor-\(variant)")

        app.buttons["\(p).ask"].tap()
        let panel = any(app, "\(p).ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-\(p)-open-\(variant)")

        let field = any(app, "\(p).ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(kind == .slides ? "Add a box that says Senko" : "Write my name here")
        _ = eventually(10) { app.keyboards.firstMatch.exists && app.buttons["\(p).ask.send"].isHittable }
        shot(folder, "ios-\(p)-typing-\(variant)")
        app.buttons["\(p).ask.send"].tap()

        // Collapsed: Senko has edited the document; the panel must leave the edit in view.
        let grabber = any(app, "\(p).ask.grabber")
        XCTAssertTrue(eventually(30) { !self.any(app, "\(p).ask.stop").exists && self.any(app, "\(p).ask.expand").exists })
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot(folder, "ios-\(p)-collapsed-\(variant)")
        print("grabber at collapsed shot: \(grabber.value as? String ?? "-")")

        // Half: Updated by Senko with Undo, and the answer.
        // Collapsed after the edit, so Expand goes to half (the grabber's value is localized in Arabic).
        let collapsedValue = grabber.value as? String
        any(app, "\(p).ask.expand").tap()
        _ = eventually(5) { (grabber.value as? String) != collapsedValue }
        _ = any(app, "\(p).ask.undo").waitForExistence(timeout: 10)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-\(p)-half-\(variant)")

        // Full.
        let expand = any(app, "\(p).ask.expand")
        if expand.exists { expand.tap() } else { grabber.swipeUp() }
        _ = eventually(5) { self.any(app, "\(p).ask.collapse").exists }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-\(p)-full-\(variant)")
        print("grabber at full shot: \(grabber.value as? String ?? "-")")
    }

    private func shot(_ folder: String, _ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
