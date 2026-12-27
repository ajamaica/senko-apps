import XCTest

/// Ask Senko in the Sheets editor on the chat panel (phase 3 Task 5): the panel opens at half on the spreadsheet's own
/// chat, a message edits the selection through the live editor, the panel collapses while Senko edits, and its Undo
/// takes the message back; closed and reopened it shows the earlier messages; the cell menu opens it with the selection
/// on its chip. A ```spreadsheet card in chat opens the file in Sheets at its sheet. The chat model is scripted
/// (`-sheetsAskFake YES`: it writes "Senko" in the selection's first cell). `SENKO_SHOT_DIR`
/// (TEST_RUNNER_SENKO_SHOT_DIR) also saves the screenshots; `SENKO_SHOT_THEME` (TEST_RUNNER_SENKO_SHOT_THEME) "dark"
/// takes them in the dark Theme.
final class OfficeSheetsAskUITests: XCTestCase {
    private static let sheets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("shared/sheets")

    private var theme: String { ProcessInfo.processInfo.environment["SENKO_SHOT_THEME"] == "dark" ? "dark" : "light" }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func cellValue(_ app: XCUIApplication, _ a1: String) -> String {
        let cell = any(app, "sheets.cell.\(a1)")
        guard cell.waitForExistence(timeout: 10) else { return "<missing>" }
        return cell.value as? String ?? ""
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

    /// A new spreadsheet in its own Documents test folder, on the scripted chat (`fake` NOMODEL: no model set up).
    @MainActor
    private func openNewSpreadsheet(_ extra: [String] = [], fake: String = "YES") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-officeHardwareKeyboard", "NO",
                                "-permissionWelcomeCompletedV2", "YES", "-sheetsAskFake", fake,
                                "-appearanceMode", theme == "dark" ? "2" : "1",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        let sheetsTab = app.descendants(matching: .any).matching(identifier: "office.kind").firstMatch.buttons["Sheets"]
        XCTAssertTrue(sheetsTab.waitForExistence(timeout: 10))
        sheetsTab.tap()
        app.buttons["office.add"].tap()
        XCTAssertTrue(app.buttons["office.add.newSpreadsheet"].waitForExistence(timeout: 5))
        app.buttons["office.add.newSpreadsheet"].tap()
        XCTAssertTrue(any(app, "sheets.nameBox").waitForExistence(timeout: 15))
        return app
    }

    /// Text on screen containing `text` (the panel's transcript draws the chat's own message cells).
    @MainActor
    private func transcriptText(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    /// The sheet collapses while Senko edits: once the message has ended, back to half so Updated and Undo show.
    @MainActor
    private func expandAfterTheEdit(_ app: XCUIApplication) {
        XCTAssertTrue(eventually(30) { self.any(app, "sheets.ask.updated").exists || (self.any(app, "sheets.ask.expand").exists
                                                                                 && !self.any(app, "sheets.ask.stop").exists) })
        if !any(app, "sheets.ask.undo").exists, any(app, "sheets.ask.expand").exists { any(app, "sheets.ask.expand").tap() }
    }

    /// Close, back to Documents (each launch has its own Documents test folder).
    @MainActor
    private func done(_ app: XCUIApplication) {
        let done = app.officeClose
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.buttons["office.sheet.Spreadsheet.xlsx"].waitForExistence(timeout: 20))
    }

    /// Final review I4: with no model set up, a send offers "Open AI Settings" (icon and label, 44 pt) at the top of the
    /// panel's conversation; it closes the editor first, then Settings › Providers opens. Android twin:
    /// SheetsAskFlowTest's no-model test.
    @MainActor
    func testWithNoModelThePanelOffersAISettings() {
        let app = openNewSpreadsheet(fake: "NOMODEL")
        app.buttons["office.ask"].tap()
        XCTAssertTrue(any(app, "sheets.ask.panel").waitForExistence(timeout: 10))
        let field = any(app, "sheets.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Write my name here")
        app.buttons["sheets.ask.send"].tap()
        let settings = app.buttons["sheets.ask.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "no model: the panel offers AI settings")
        XCTAssertEqual(settings.label, "Open AI Settings")
        XCTAssertGreaterThanOrEqual(settings.frame.height, 44 - 0.5)
        let transcript = any(app, "sheets.ask.transcript")
        XCTAssertLessThanOrEqual(settings.frame.maxY, transcript.frame.minY + 1, "at the top of the conversation")
        shot("p3-sheets-nomodel-\(theme)")
        settings.tap()
        XCTAssertTrue(eventually(20) { !self.any(app, "sheets.nameBox").exists }, "the editor closes first")
        XCTAssertFalse(any(app, "sheets.ask.panel").exists)
    }

    @MainActor
    func testAskSenkoEditsTheSelectionAndUndoTakesItBack() {
        let app = openNewSpreadsheet()

        // Phones (the Office app shell): the title names the spreadsheet, and Ask Senko is in the document bar above the
        // formula bar, or on Duo's side rail beside the sheet.
        let title = any(app, "office.title")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the title row")
        XCTAssertTrue(title.label.contains("Spreadsheet"), title.label)
        let ask = app.buttons["office.ask"]
        let nameBox = any(app, "sheets.nameBox")
        XCTAssertTrue(ask.exists, "Ask Senko is in the shell")
        let onRail = ask.frame.minX >= any(app, "sheets.grid").frame.maxX
        XCTAssertTrue(onRail || ask.frame.maxY <= nameBox.frame.minY, "on the rail or above the formula bar: \(ask.frame)")
        XCTAssertEqual(app.officeClose.label, "Close")
        any(app, "sheets.cell.B2").tap()
        XCTAssertTrue(eventually { self.any(app, "sheets.nameBox").label == "Cell B2" })
        shot("r4f-phone-\(theme)")

        // The formula bar's Senko mark opens the chat panel at half, with no chip.
        app.buttons["office.ask"].tap()
        let panel = any(app, "sheets.ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        let grabber = any(app, "sheets.ask.grabber")
        if !isPad {
            XCTAssertTrue(grabber.waitForExistence(timeout: 5))
            XCTAssertEqual(grabber.value as? String, "Half height", "the panel opens at half")
        }
        XCTAssertFalse(any(app, "sheets.ask.chip").exists, "the formula bar opens the panel empty")
        XCTAssertTrue(any(app, "sheets.ask.context").label.contains("Sheet1 · B2"), any(app, "sheets.ask.context").label)
        XCTAssertEqual(any(app, "sheets.ask.minimize").label, "Minimize Ask Senko")
        // The editor's own Undo stays reachable while the panel is open (on Duo, in the side rail).
        XCTAssertTrue(app.buttons["office.undo"].exists, "the editor's Undo stays")
        shot("p3-sheets-panel-\(theme)")
        let field = any(app, "sheets.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Write my name here")
        app.buttons["sheets.ask.send"].tap()

        // The edit arrives through the editor; the panel collapses while Senko edits.
        if !isPad {
            XCTAssertTrue(eventually { grabber.value as? String == "Collapsed" }, "the panel collapses while Senko edits")
        }
        XCTAssertTrue(app.officeClose.isEnabled, "Close stays usable while Ask runs")
        XCTAssertTrue(eventually(30) { self.cellValue(app, "B2") == "Senko" }, cellValue(app, "B2"))
        XCTAssertTrue(eventually(20) { !self.any(app, "sheets.ask.stop").exists }, "the message ends")
        XCTAssertTrue(eventually(5) { !app.keyboards.firstMatch.exists }, "Senko's edit puts the keyboard away so the edit shows (empty draft; Task 6)")
        if !isPad, grabber.value as? String == "Collapsed" { any(app, "sheets.ask.expand").tap() }
        let undo = any(app, "sheets.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "Updated by Senko, with Undo")
        XCTAssertTrue(any(app, "sheets.ask.updated").exists)
        XCTAssertTrue(transcriptText(app, containing: "Senko in the selected cell").waitForExistence(timeout: 10), "Senko says what it did")
        XCTAssertFalse(any(app, "sheets.agentNote").exists, "the panel's Undo, not the editor's note")
        shot("p3-sheets-answer-\(theme)")

        // The panel's Undo takes the message back.
        undo.tap()
        XCTAssertTrue(eventually { self.cellValue(app, "B2") == "" }, cellValue(app, "B2"))
        XCTAssertTrue(eventually { !self.any(app, "sheets.ask.undo").exists }, "Undo is spent")

        // Again, then close the panel: no separate note for Senko's edit; reopened, the earlier messages show.
        field.tap()
        field.typeText("Write it again")
        app.buttons["sheets.ask.send"].tap()
        XCTAssertTrue(eventually(30) { self.cellValue(app, "B2") == "Senko" }, cellValue(app, "B2"))
        XCTAssertTrue(eventually(20) { !self.any(app, "sheets.ask.stop").exists }, "the message ends")
        any(app, "sheets.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists }, "Minimize hides the panel")
        XCTAssertFalse(any(app, "sheets.agentNote").waitForExistence(timeout: 2), "Senko's Ask edits show no editor note")
        app.buttons["office.ask"].tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        // At half the transcript shows the tail of the latest exchange; the earlier messages fold into the pill.
        let earlier = any(app, "sheets.ask.earlier")
        XCTAssertTrue(earlier.waitForExistence(timeout: 10), "reopened, the chat still has its earlier messages")
        earlier.tap()
        XCTAssertTrue(transcriptText(app, containing: "Write it again").waitForExistence(timeout: 10),
                      "the latest message, once the panel has the room")
        any(app, "sheets.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists })

        // The cell menu offers Ask Senko too (with the Senko mark), with the selection on the chip.
        any(app, "sheets.cell.B2").press(forDuration: 0.8)
        let menuItem = any(app, "sheets.menu.askSenko")
        XCTAssertTrue(menuItem.waitForExistence(timeout: 8), "Ask Senko in the cell menu")
        shot("r4b-menu-\(theme)")
        menuItem.tap()
        let chip = any(app, "sheets.ask.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the selection's chip")
        XCTAssertTrue(chip.staticTexts.firstMatch.label.contains("Sheet1 · B2"), chip.staticTexts.firstMatch.label)
        any(app, "sheets.ask.chip.remove").tap()
        XCTAssertTrue(eventually { !chip.exists }, "the chip can be removed")
        any(app, "sheets.ask.minimize").tap()
        XCTAssertTrue(eventually { !panel.exists })

        // The editor's Undo takes Senko's second edit back like any other step.
        app.buttons["office.undo"].tap()
        XCTAssertTrue(eventually { self.cellValue(app, "B2") == "" }, "the editor's Undo undoes the agent's edit")
        done(app)
    }

    /// Spec §7: the panel is usable at the largest text size: the field and Send stay above the keyboard, and Undo is
    /// reachable once Senko has edited.
    @MainActor
    func testAskSenkoAtTheLargestTextSize() {
        let app = openNewSpreadsheet(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        let open = isPad ? any(app, "office.ask") : app.buttons["office.ask"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        XCTAssertTrue(open.isHittable, "Ask Senko at AX XL")
        open.tap()
        let field = any(app, "sheets.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Write my name")
        // XCUITest's typing can flip the simulator's hardware-keyboard availability: UIKit then hides the software
        // keyboard (UIKeyboardImpl hardwareKeyboardAvailabilityChanged → hideKeyboard) and shows it again about 2 s
        // later, with no responder change in the app (traced with a DEBUG responder and keyboard-notification log, fix round 1). Wait for the keyboard to be back up,
        // then the composer must be above it.
        XCTAssertTrue(eventually(10) { app.keyboards.firstMatch.exists }, "the keyboard is up")
        let send = app.buttons["sheets.ask.send"]
        XCTAssertTrue(eventually(5) { field.isHittable && send.isHittable }, "the composer and Send above the keyboard")
        shot("p3-sheets-axxl-typing-\(theme)")
        send.tap()
        XCTAssertTrue(eventually(30) { self.cellValue(app, "A1") == "Senko" }, cellValue(app, "A1"))
        expandAfterTheEdit(app)
        let undo = any(app, "sheets.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 20))
        XCTAssertTrue(undo.isHittable, "Undo reachable at AX XL")
        shot("p3-sheets-axxl-\(theme)")
        XCTAssertTrue(any(app, "sheets.ask.minimize").isHittable)
        any(app, "sheets.ask.minimize").tap()
        XCTAssertTrue(eventually { !self.any(app, "sheets.ask.panel").exists })
        done(app)
    }

    /// A ```spreadsheet card in chat: Open shows the file in Sheets, at the card's sheet (here the
    /// hidden "Archive", which shows while it is open).
    @MainActor
    func testTheSpreadsheetCardOpensTheFileAtItsSheet() {
        let app = XCUIApplication()
        let card = #"{"v":1,"path":"/var/senko/shared/Documents/f10-sizes.xlsx","title":"f10-sizes","sheets":3,"sheet":"Archive","range":"A1:C3","preview":[["Region","Q1","Q2"],["North","120","135"],["South","98","110"]]}"#
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-officeHardwareKeyboard", "NO",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-appearanceMode", theme == "dark" ? "2" : "1",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)",
                                "-officeDocumentsTestSeed", Self.sheets.appendingPathComponent("files/f10-sizes.xlsx").path,
                                "-officeTestChatMarkdown", #"Here is your spreadsheet.\n\n```spreadsheet\n"# + card + #"\n```\n"#]
        app.launch()
        let sheet = any(app, "office.test.chatMarkdown")
        XCTAssertTrue(sheet.waitForExistence(timeout: 30))
        let text = sheet.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot("r4b-card-\(theme)")
        // Cards are hosted in the Markdown text view, which doesn't expose their controls: Open sits
        // at the card's bottom right (one line, then the 88 + 8 + 3 × 22 + 2 pt card).
        let nameBox = any(app, "sheets.nameBox")
        for _ in 0..<5 where !nameBox.exists {
            sheet.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: text.frame.maxX - sheet.frame.minX - 40, dy: text.frame.minY - sheet.frame.minY + 173))
                .tap()
            _ = nameBox.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(nameBox.waitForExistence(timeout: 15), "Open shows the file in Sheets")
        let archive = app.buttons["sheets.tab.Archive"]
        XCTAssertTrue(eventually { archive.exists && archive.isSelected }, "at the card's sheet")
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
