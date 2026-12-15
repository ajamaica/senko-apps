import XCTest

/// Ask Senko's screenshot pass for Docs on the chat panel (phase 5 Task 4), modelled on OfficeAskScreenshotPassUITests:
/// the editor, the panel on open, typing with the keyboard up, collapsed (Senko just edited), half and full, in light
/// and dark, at the largest accessibility text size and in Arabic; in light also the panel's Undo and the selection chip.
/// On the folded iPhone Duo these are the outer display's sheet with ✕ and the model in the side rail. Skipped unless
/// TEST_RUNNER_SENKO_SHOT_DIR is set; files are `ios-docs-<state>-<variant>.png` there. The chat is scripted
/// (`-docsAskFake YES`). Landscape skips where the simulator doesn't rotate the window (the Duo's outer display).
final class OfficeDocsAskScreenshotPassUITests: XCTestCase {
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

    @MainActor func testDocsLight() throws { try walk(variant: "light", extras: true) }
    @MainActor func testDocsDark() throws { try walk(variant: "dark", dark: true) }
    @MainActor func testDocsAccessibilityXXXL() throws {
        try walk(variant: "axxxl", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }
    @MainActor func testDocsArabic() throws { try walk(variant: "ar", language: "ar") }
    @MainActor func testDocsLandscape() throws { try walk(variant: "landscape", landscape: true) }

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
    private func hideKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        // By id: the label is localized (Arabic).
        let hide = app.buttons["office.editor.hideKeyboard"]
        if hide.waitForExistence(timeout: 3) { hide.tap() }
        _ = app.keyboards.firstMatch.waitForNonExistence(timeout: 5)
    }

    @MainActor
    private func walk(variant: String, dark: Bool = false, language: String = "en", extra: [String] = [],
                      extras: Bool = false, landscape: Bool = false) throws {
        let folder = try folder()
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar" : "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES", "-docsAskFake", "YES",
                                "-appearanceMode", dark ? "2" : "1",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + extra
        app.launch()
        if landscape {
            XCUIDevice.shared.orientation = .landscapeLeft
            addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            let frame = app.windows.firstMatch.frame
            guard frame.width > frame.height else {
                throw XCTSkip("this simulator doesn't rotate the window (\(frame.size))")
            }
        }
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()
        let canvas = any(app, "office.editor.canvas")
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        app.typeText("Team offsite\nWe meet on Friday at the lake house. Bring a laptop and walking shoes.\n"
                     + "Agenda\nMorning: the plan for next year. Afternoon: the hiring plan.")
        hideKeyboard(app)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-docs-editor-\(variant)")

        let entry = app.buttons["office.editor.topDraft"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        let panel = any(app, "docs.ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-docs-open-\(variant)")

        let field = any(app, "docs.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Add next steps")
        _ = eventually(10) { app.keyboards.firstMatch.exists && app.buttons["docs.ask.send"].isHittable }
        shot(folder, "ios-docs-typing-\(variant)")
        app.buttons["docs.ask.send"].tap()

        // Collapsed: Senko has edited the document; the panel must leave the edit in view.
        let grabber = any(app, "docs.ask.grabber")
        XCTAssertTrue(eventually(30) { (canvas.value as? String ?? "").contains("Next steps from Senko") })
        XCTAssertTrue(eventually(30) { !self.any(app, "docs.ask.stop").exists && self.any(app, "docs.ask.expand").exists })
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot(folder, "ios-docs-collapsed-\(variant)")

        // Half: Updated by Senko with Undo, and the answer.
        let collapsedValue = grabber.value as? String
        any(app, "docs.ask.expand").tap()
        _ = eventually(5) { (grabber.value as? String) != collapsedValue }
        _ = any(app, "docs.ask.undo").waitForExistence(timeout: 10)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-docs-half-\(variant)")

        // Full.
        let expand = any(app, "docs.ask.expand")
        if expand.exists { expand.tap() } else { grabber.swipeUp() }
        _ = eventually(5) { self.any(app, "docs.ask.collapse").exists }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-docs-full-\(variant)")
        guard extras else { return }

        // The panel's Undo takes the message back (at half, the page in view above it).
        any(app, "docs.ask.collapse").tap()
        _ = eventually(5) { !self.any(app, "docs.ask.collapse").exists || (grabber.value as? String) == "Half height" }
        let undo = any(app, "docs.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        undo.tap()
        XCTAssertTrue(eventually { !(canvas.value as? String ?? "").contains("Next steps from Senko") })
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-docs-undo")

        // The selection chip: a word selected, the keyboard bar's Ask Senko.
        any(app, "docs.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists })
        canvas.tap()
        canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 34)).doubleTap()
        let bar = app.buttons["office.editor.draft"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        bar.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        XCTAssertTrue(any(app, "docs.ask.chip").waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot(folder, "ios-docs-chip")

        // The editor after the panel's ✕: the phone bar (Share inside More) with the keyboard back.
        any(app, "docs.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists })
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-docs-after-close")
        hideKeyboard(app)
        app.buttons["office.editor.more"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-docs-more-menu")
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
