import UIKit
import XCTest

/// Ask Senko in the Docs editor on the chat panel (phase 5 Task 3; ports Draft with Senko's UI tests): the top bar's
/// Senko mark opens the panel at half on the document's own chat, a message edits the document live through the editor,
/// the panel collapses while Senko edits and the editor refuses typing meanwhile, the panel's Undo takes the message
/// back; closed and reopened it shows the earlier messages; the keyboard bar and the format sheet open it with the
/// selection on its chip, and the page above it stays visible; Done mid-message stops, saves and closes; with no model
/// it offers AI Settings. The chat model is scripted (`-docsAskFake YES`: it reads the outline, then adds "Next steps
/// from Senko" after the last block, or rewrites the chip's first block as "Rewritten by Senko"). `SENKO_SHOT_DIR`
/// (TEST_RUNNER_SENKO_SHOT_DIR) also saves the screenshots; `SENKO_SHOT_THEME` "dark" takes them in the dark Theme.
final class OfficeDocsAskUITests: XCTestCase {
    private var theme: String { ProcessInfo.processInfo.environment["SENKO_SHOT_THEME"] == "dark" ? "dark" : "light" }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func eventually(_ timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    @MainActor private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The page's text as the canvas reports it.
    @MainActor
    private func text(_ canvas: XCUIElement) -> String {
        (canvas.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// A new blank document in its own Documents test folder, on the scripted chat (`fake` NOMODEL: no model set up).
    @MainActor
    private func openBlank(_ app: XCUIApplication, fake: String = "YES") -> XCUIElement {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-docsAskFake", fake,
                                "-appearanceMode", theme == "dark" ? "2" : "1",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()
        let canvas = any(app, "office.editor.canvas")
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        return canvas
    }

    /// Text on screen containing `text` (the panel's transcript draws the chat's own message cells).
    @MainActor
    private func transcriptText(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    /// Puts the keyboard away (the keyboard bar's Hide Keyboard): on iPhone Duo's side rail the top bar's items overflow
    /// into More while the keyboard takes the rail's lower half.
    @MainActor
    private func hideKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.firstMatch.exists else { return }
        let hide = app.buttons["Hide Keyboard"]
        if hide.waitForExistence(timeout: 3) { hide.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard went down")
    }

    @MainActor
    private func send(_ app: XCUIApplication, _ message: String) {
        let field = any(app, "docs.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(message)
        app.buttons["docs.ask.send"].tap()
    }

    /// Final review I4's twin: with no model set up, a send offers "Open AI Settings" at the top of the panel's
    /// conversation; it closes the editor first.
    @MainActor
    func testWithNoModelThePanelOffersAISettings() {
        let app = XCUIApplication()
        _ = openBlank(app, fake: "NOMODEL")
        app.buttons["office.ask"].tap()
        XCTAssertTrue(any(app, "docs.ask.panel").waitForExistence(timeout: 10))
        send(app, "Add next steps")
        let settings = app.buttons["docs.ask.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "no model: the panel offers AI settings")
        XCTAssertEqual(settings.label, "Open AI Settings")
        XCTAssertGreaterThanOrEqual(settings.frame.height, 44 - 0.5)
        shot("p5-docs-nomodel-\(theme)")
        settings.tap()
        XCTAssertTrue(eventually(20) { !self.any(app, "office.editor.canvas").exists }, "the editor closes first")
        XCTAssertFalse(any(app, "docs.ask.panel").exists)
    }

    /// Ports testDraftWithSenkoKeepsAndUndoes: the top bar opens the panel at half with no chip, a send edits the page
    /// live (the panel collapses, the editor refuses typing while Senko edits), the panel's Undo takes it back; closed and
    /// reopened the earlier messages show; with the tool panel open, Ask Senko opens once that has gone, with the
    /// selection on its chip.
    @MainActor
    func testAskSenkoEditsTheDocumentAndUndoTakesItBack() {
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Agenda")
        hideKeyboard(app)
        let entry = app.buttons["office.ask"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, "Ask Senko")
        XCTAssertTrue(entry.isEnabled)
        shot("p5-docs-entry-\(theme)")
        entry.tap()

        let panel = any(app, "docs.ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        let grabber = any(app, "docs.ask.grabber")
        if !isPad {
            XCTAssertTrue(grabber.waitForExistence(timeout: 5))
            XCTAssertEqual(grabber.value as? String, "Half height", "the panel opens at half")
        }
        XCTAssertFalse(any(app, "docs.ask.chip").exists, "the top bar opens the panel empty")
        XCTAssertEqual(any(app, "docs.ask.minimize").label, "Minimize Ask Senko")
        XCTAssertTrue(app.officeClose.exists, "the editor's Close stays reachable")
        shot("p5-docs-panel-\(theme)")
        send(app, "Add next steps")

        // The edit arrives through the editor; the panel collapses while Senko edits, and the page refuses typing.
        if !isPad {
            XCTAssertTrue(eventually { grabber.value as? String == "Collapsed" }, "the panel collapses while Senko edits")
        }
        XCTAssertTrue(eventually(30) { self.text(canvas).contains("Next steps from Senko") }, text(canvas))
        let stop = app.buttons["docs.ask.stop"]
        if stop.exists {
            XCTAssertFalse(app.buttons["office.undo"].isEnabled, "the editor's Undo waits while Senko edits")
            canvas.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 3), stop.exists {
                app.typeText("Z")
                XCTAssertFalse(text(canvas).contains("Z"), "typing is refused while Senko edits: \(text(canvas))")
            }
        }
        XCTAssertTrue(eventually(30) { !stop.exists }, "the message ends")
        XCTAssertEqual(text(canvas), "Agenda\nNext steps from Senko")
        if !isPad, grabber.value as? String == "Collapsed" { any(app, "docs.ask.expand").tap() }
        let undo = any(app, "docs.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "Updated by Senko, with Undo")
        XCTAssertTrue(any(app, "docs.ask.updated").exists)
        XCTAssertTrue(transcriptText(app, containing: "I changed the document").waitForExistence(timeout: 10), "Senko says what it did")
        XCTAssertFalse(any(app, "office.editor.agentBanner").exists, "the panel's Undo, not the editor's banner")
        shot("p5-docs-answer-\(theme)")

        // The panel's Undo takes the message back.
        undo.tap()
        XCTAssertTrue(eventually { self.text(canvas) == "Agenda" }, text(canvas))
        XCTAssertTrue(eventually { !self.any(app, "docs.ask.undo").exists }, "Undo is spent")

        // Again, then close the panel; reopened, the earlier messages show.
        send(app, "Add them again")
        XCTAssertTrue(eventually(30) { self.text(canvas).contains("Next steps from Senko") }, text(canvas))
        XCTAssertTrue(eventually(30) { !stop.exists }, "the message ends")
        any(app, "docs.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists }, "✕ closes the panel")
        XCTAssertFalse(any(app, "office.editor.agentBanner").waitForExistence(timeout: 2), "Ask's edits show no banner")
        hideKeyboard(app)   // ✕ gave the page the keyboard back
        entry.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        let earlier = any(app, "docs.ask.earlier")
        XCTAssertTrue(earlier.waitForExistence(timeout: 10), "reopened, the chat still has its earlier messages")
        any(app, "docs.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists })

        // The editor's Undo takes Senko's second message back in one step, and the undo is saved.
        app.buttons["office.undo"].tap()
        XCTAssertTrue(eventually { self.text(canvas) == "Agenda" }, "the editor's Undo undoes the message: \(text(canvas))")

        // With the tool panel open: it steps aside, then Ask Senko's panel opens, with the selected word on the chip.
        canvas.tap()
        canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 34)).doubleTap()
        hideKeyboard(app)
        app.officeTool("format").tap()
        let panelClose = app.buttons["office.panel.close"]
        XCTAssertTrue(panelClose.waitForExistence(timeout: 5))
        // On Duo's outer screen the tool panel reaches over the rail's Ask Senko: closed first, as a person would.
        if app.officeToolPanelCovers(entry) {
            panelClose.tap()
            XCTAssertTrue(panelClose.waitForNonExistence(timeout: 5))
        }
        entry.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "the panel opens over the tools")
        XCTAssertFalse(app.buttons["office.panel.close"].exists, "the tool panel closed first")
        let chip = any(app, "docs.ask.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the selection's chip")
        XCTAssertTrue(chip.staticTexts.firstMatch.label.hasPrefix("Selection · 1 word"), chip.staticTexts.firstMatch.label)
        any(app, "docs.ask.chip.remove").tap()
        XCTAssertTrue(eventually { !chip.exists }, "the chip can be removed")
        any(app, "docs.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists })

        app.officeClose.tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertEqual(text(canvas), "Agenda", "the undo was saved")
        app.officeClose.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
    }

    /// Review Focus 2 in the app: Done while Senko edits stops the message, saves Senko's edit and closes.
    @MainActor
    func testDoneMidMessageStopsSavesAndCloses() {
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Agenda")
        hideKeyboard(app)
        app.buttons["office.ask"].tap()
        XCTAssertTrue(any(app, "docs.ask.panel").waitForExistence(timeout: 10))
        send(app, "Add next steps")
        XCTAssertTrue(eventually(30) { self.text(canvas).contains("Next steps from Senko") }, text(canvas))
        XCTAssertTrue(app.buttons["docs.ask.stop"].exists, "still running")
        app.officeClose.tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "Done closes mid-message")
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertEqual(text(canvas), "Agenda\nNext steps from Senko", "saved with Senko's edit")
        app.officeClose.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
    }

    /// Ports testThePageAboveTheDraftCardStaysVisible: with a word selected and the keyboard up, the keyboard bar's
    /// Senko mark opens the panel with the word on its chip, and the page above the panel still shows its text.
    @MainActor
    func testThePageAboveThePanelStaysVisible() throws {
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("The quarterly meeting covered many topics, including the budget for next year, the hiring plan "
                        + "for the engineering team, the new office space that we are planning to rent downtown, and the "
                        + "timeline for the product launch in the spring.")
        // A word on the first line, selected.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 60, dy: 34)).doubleTap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let line = CGRect(x: canvas.frame.minX, y: canvas.frame.minY, width: canvas.frame.width, height: 120)
        let ink = { () -> Int in
            let shot = XCUIScreen.main.screenshot().image
            return Self.darkPixels(in: CGRect(x: 20, y: line.minY, width: canvas.frame.width - 40, height: line.height), of: shot)
        }
        let before = ink()
        XCTAssertGreaterThan(before, 200, "the first line is drawn")

        let entry = app.officeAsk
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, "Ask Senko")
        entry.tap()
        let panel = any(app, "docs.ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        let chip = any(app, "docs.ask.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the keyboard bar puts the selection on the chip")
        XCTAssertTrue(chip.staticTexts.firstMatch.label.hasPrefix("Selection · 1 word"), chip.staticTexts.firstMatch.label)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot("p5-docs-chip-\(theme)")
        // Task 4: the selection's edit menu (Cut, Copy…) goes with the page's focus; it would cover the selected line.
        XCTAssertFalse(app.menuItems["Copy"].exists || app.buttons["Copy"].exists, "the page's edit menu closed")
        XCTAssertLessThan(line.maxY, panel.frame.minY, "the selected line is above the panel")
        XCTAssertGreaterThan(ink(), before / 2, "the selected line is still drawn above the panel")

        // The chip's word is what Senko rewrites.
        send(app, "Make it stronger")
        XCTAssertTrue(eventually(30) { self.text(canvas).hasPrefix("Rewritten by Senko") }, text(canvas))
        XCTAssertTrue(eventually(30) { !app.buttons["docs.ask.stop"].exists }, "the message ends")
        any(app, "docs.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists })
    }

    /// Pixels darker than 110 in every channel within `rect` (points) of `image`.
    private static func darkPixels(in rect: CGRect, of image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 0 }
        let scale = CGFloat(cg.width) / image.size.width
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
            .integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let crop = cg.cropping(to: pixels) else { return 0 }
        var bytes = [UInt8](repeating: 0, count: crop.width * crop.height * 4)
        let context = CGContext(data: &bytes, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        return stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] < 110 && bytes[$0 + 1] < 110 && bytes[$0 + 2] < 110 }.count
    }

    private func shot(_ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}
