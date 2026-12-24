import UIKit
import XCTest

/// Office tile → Documents: create from a template, rename, delete; and the editor round trip.
final class OfficeDocumentsUITests: XCTestCase {
    @MainActor
    func testCreateRenamePreviewAndDeleteADocument() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()

        let office = app.buttons["home.office"]
        XCTAssertTrue(office.waitForExistence(timeout: 30))
        office.tap()

        let newDocument = app.buttons["office.empty.new"]
        XCTAssertTrue(newDocument.waitForExistence(timeout: 10))
        newDocument.tap()

        let letter = app.buttons["office.template.letter"]
        XCTAssertTrue(letter.waitForExistence(timeout: 10))
        letter.tap()

        // Creating opens the document in the editor; close it and find it in the list.
        let editorDone = app.buttons["office.editor.done"]
        XCTAssertTrue(editorDone.waitForExistence(timeout: 10))
        editorDone.tap()
        let row = app.buttons["office.document.Letter"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))

        row.press(forDuration: 1.0)
        let rename = app.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.tap()
        let field = app.textFields["office.rename.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        // The field is focused with the old title; clear it, then type the new one.
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "Cover Letter")
        app.buttons["office.rename.save"].tap()
        let renamed = app.buttons["office.document.Cover Letter"]
        XCTAssertTrue(renamed.waitForExistence(timeout: 10))

        renamed.swipeLeft()
        let delete = app.buttons["office.row.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
    }

    /// Design spec §11: new document → type → bold → Done → reopen → the text is there.
    @MainActor
    func testTypeFormatCloseAndReopenADocument() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()

        let office = app.buttons["home.office"]
        XCTAssertTrue(office.waitForExistence(timeout: 30))
        office.tap()
        let newDocument = app.buttons["office.empty.new"]
        XCTAssertTrue(newDocument.waitForExistence(timeout: 10))
        newDocument.tap()
        let blank = app.buttons["office.template.blank"]
        XCTAssertTrue(blank.waitForExistence(timeout: 10))
        blank.tap()

        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        app.typeText("Hello ")
        let bold = app.buttons["office.editor.bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        bold.tap()
        XCTAssertEqual(bold.value as? String, "On")
        app.typeText("world")
        let titleLabel = app.buttons["office.editor.title"].label
        XCTAssertTrue(titleLabel.contains("Editing") || titleLabel.contains("Saved"), titleLabel)

        app.buttons["office.editor.done"].tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertEqual((canvas.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), "Hello world")
        app.buttons["office.editor.done"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
    }

    /// Home sheet → center the paragraph → close and reopen → still centered.
    @MainActor
    func testParagraphFormattingSurvivesReopening() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()

        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()

        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        app.typeText("Centered")
        app.officeTool("office.editor.format").tap()
        let center = app.buttons["office.format.center"]
        XCTAssertTrue(center.waitForExistence(timeout: 5))
        center.tap()
        XCTAssertEqual(center.value as? String, "On")
        app.buttons["office.format.close"].tap()

        app.buttons["office.editor.done"].tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(center.waitForExistence(timeout: 5))
        XCTAssertEqual(center.value as? String, "On")
    }

    /// The format sheet yields to other top-bar actions and to the keyboard.
    @MainActor
    func testFormatSheetGetsOutOfTheWay() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()

        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()

        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        let close = app.buttons["office.format.close"]
        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))

        app.buttons["office.editor.more"].tap()
        app.buttons["Document Info"].tap()
        XCTAssertTrue(app.staticTexts["Words"].waitForExistence(timeout: 5))
        XCTAssertFalse(close.exists)
        // The editor's own Done is still in the tree behind the info sheet.
        app.buttons.matching(NSPredicate(format: "label == 'Done' AND identifier != 'office.editor.done'"))
            .firstMatch.tap()

        // The title row's rename waits for the sheet too, rather than being dropped.
        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        app.buttons["office.editor.title"].tap()
        XCTAssertTrue(app.textFields["office.rename.field"].waitForExistence(timeout: 5))
        XCTAssertFalse(close.exists)
        app.buttons["Cancel"].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.textFields["office.rename.field"])
        waitForExpectations(timeout: 5)

        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        canvas.tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: close)
        waitForExpectations(timeout: 5)
    }

    /// Bullets from the keyboard bar; Return on an empty item ends the list.
    @MainActor
    func testBulletsStartAndEndWithReturn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()

        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()

        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        let bullets = app.buttons["office.editor.bullets"]
        XCTAssertTrue(bullets.waitForExistence(timeout: 5))
        bullets.tap()
        app.typeText("Apples\nPears")
        XCTAssertEqual(bullets.value as? String, "On")
        app.typeText("\n\nDone")
        XCTAssertEqual(bullets.value as? String, "Off")
        XCTAssertEqual((canvas.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), "Apples\nPears\nDone")
    }

    /// Insert tab → Page Break → close and reopen → the break is still there.
    @MainActor
    func testAPageBreakFromTheInsertTabSurvivesReopening() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()

        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()

        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        app.typeText("First")
        app.officeTool("office.editor.format").tap()
        let insertTab = app.segmentedControls["office.format.tab"].buttons["Insert"]
        XCTAssertTrue(insertTab.waitForExistence(timeout: 5))
        insertTab.tap()
        let pageBreak = app.buttons["office.insert.pagebreak"]
        XCTAssertTrue(pageBreak.waitForExistence(timeout: 5))
        pageBreak.tap()
        // WordCraft's text of the page: the break after "First" (the old editor added two empty paragraphs).
        XCTAssertTrue(waitFor(canvas, value: "First\u{0C}"), String(describing: canvas.value))
        app.buttons["office.format.close"].tap()

        app.buttons["office.editor.done"].tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(canvas, value: "First\u{0C}"), String(describing: canvas.value))
    }

    /// Tables (SPEC.md "Table editing"): in a cell, type; Tab goes to the next cell with its text selected and
    /// Shift+Tab to the previous one (WordCraft's Tab and Shift+Tab); one Undo reverts a burst; Done, reopen.
    @MainActor
    func testTypingInTableCellsSurvivesReopening() {
        continueAfterFailure = false
        // src/ios/SenkoUITests/… → src/shared/docs/fixtures/06-table.docx, copied into the empty test folder.
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("shared/docs/fixtures/06-table.docx")
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)",
                                "-officeDocumentsTestSeed", fixture.path]
        app.launch()

        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        let row = app.buttons["office.document.06-table"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        // The canvas reads a table's rows, a tab between cells.
        let original = "Shops\nShop\tSince\nVictrola\t2000\n\tempty left\n"
        XCTAssertTrue(waitFor(canvas, value: original), String(describing: canvas.value))

        // A tap below the text puts the caret in the paragraph after the table; Up goes into its last row.
        canvas.tap()
        app.typeKey(XCUIKeyboardKey.upArrow, modifierFlags: [])
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: .shift)      // the row above's last cell, "2000"
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: .shift)      // its first cell, "Victrola"
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])          // "2000", selected
        app.typeText("1999")
        let replaced = "Shops\nShop\tSince\nVictrola\t1999\n\tempty left\n"
        XCTAssertTrue(waitFor(canvas, value: replaced), String(describing: canvas.value))
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: .shift)      // the caret at "Victrola"'s start
        app.typeText("Old ")
        let typed = "Shops\nShop\tSince\nOld Victrola\t1999\n\tempty left\n"
        XCTAssertTrue(waitFor(canvas, value: typed), String(describing: canvas.value))
        // One Undo reverts the burst exactly.
        let undo = app.buttons["office.editor.undo"]
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertTrue(waitFor(canvas, value: replaced), String(describing: canvas.value))
        // Redo is in the phone's top bar (the editors' shared shell).
        app.buttons["office.editor.redo"].firstMatch.tap()
        XCTAssertTrue(waitFor(canvas, value: typed), String(describing: canvas.value))

        app.buttons["office.editor.done"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(canvas, value: typed, timeout: 10), String(describing: canvas.value))
    }

    /// Insert › Table 2 × 2 (SPEC.md "Table editing" rule 7), type in it, add a row from the Insert tab's Table
    /// commands (the phone's place for the ribbon's Table tab), reopen.
    @MainActor
    func testInsertATableTypeAndAddARowFromTheTableCommands() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Team")
        XCTAssertTrue(waitFor(canvas, value: "Team"), String(describing: canvas.value))
        insertTwoByTwo(app)

        // The caret is in the first cell.
        app.typeText("Name")
        app.typeKey(XCUIKeyboardKey.tab, modifierFlags: [])
        app.typeText("Role")
        XCTAssertTrue(waitFor(canvas, prefix: "Team\nName\tRole\n\t\n"), String(describing: canvas.value))
        app.officeTool("office.editor.format").tap()
        let tabs = app.segmentedControls["office.format.tab"]
        XCTAssertTrue(tabs.buttons["Insert"].waitForExistence(timeout: 5))
        tabs.buttons["Insert"].tap()
        let rowBelow = app.buttons["office.ribbon.table.rowBelow"]
        XCTAssertTrue(rowBelow.waitForExistence(timeout: 5), "the Table commands show while the caret is in a table")
        rowBelow.tap()
        app.buttons["office.format.close"].tap()
        XCTAssertTrue(waitFor(canvas, prefix: "Team\nName\tRole\n\t\n\t\n"), "three rows now: \(String(describing: canvas.value))")
        // WordCraft puts the caret in the new row's cell under the one it was in, as Word does.
        app.typeText("Lead")
        let typed = "Team\nName\tRole\n\tLead\n\t\n"
        XCTAssertTrue(waitFor(canvas, prefix: typed), String(describing: canvas.value))

        app.buttons["office.editor.done"].tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(canvas, prefix: typed, timeout: 10), String(describing: canvas.value))
    }

    /// Final review Important 1 (the old editor's rule; WordCraft lacks it, so expected to fail): in a new document, Insert › Table puts the
    /// table first; Return at the start of its first cell makes a paragraph above it, where the title is typed.
    @MainActor
    func testReturnAtTheStartOfATableThatStartsTheDocumentMakesRoomForATitle() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.officeTool("office.editor.format").tap()
        let insertTab = app.segmentedControls["office.format.tab"].buttons["Insert"]
        XCTAssertTrue(insertTab.waitForExistence(timeout: 5))
        insertTab.tap()
        app.buttons["office.insert.table"].firstMatch.tap()
        let insert = app.buttons["office.insert.table.insert"]
        XCTAssertTrue(insert.waitForExistence(timeout: 5))
        insert.tap()
        // 3 × 3 at first: empty rows.
        XCTAssertTrue(waitFor(canvas, prefix: "\t\t\n\t\t\n\t\t"), String(describing: canvas.value))

        // The caret is at the start of the first (empty) cell: Return goes above the table.
        // WordCraft doesn't do this yet: Return splits the cell's paragraph, and table.splitTable refuses the first row
        // (task D4 report). The test stays so it fails as soon as WordCraft makes the room.
        XCTExpectFailure("WordCraft: Return at the start of a table that starts the document stays in the cell")
        app.typeText("\n")
        app.typeText("Title")
        XCTAssertTrue(waitFor(canvas, prefix: "Title\n\t\t\n"), String(describing: canvas.value))
        if let folder = ProcessInfo.processInfo.environment["SENKO_SHOT_DIR"] {
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("final-ios-title-above-table.png"))
        }

        app.buttons["office.editor.done"].tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(canvas, prefix: "Title\n\t\t\n", timeout: 10), "the title is saved above the table")
    }

    /// Find keeps the keyboard: Return after Next goes to the next match and never edits the document.
    @MainActor
    func testReturnInTheFindBarNeverEditsTheDocument() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        app.typeText("Lead one\nlead two")
        // WordCraft capitalizes a paragraph's first letter as Word does; the text lands a moment after typing.
        XCTAssertTrue(waitFor(canvas, value: "Lead one\nLead two"), String(describing: canvas.value))
        let text = canvas.value as? String

        app.officeTool("office.editor.find").tap()
        let field = app.textFields["office.find.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("lead")
        let status = app.staticTexts["office.find.status"]
        app.buttons["office.find.next"].tap()
        // WordCraft answers off the main thread: the status follows a moment later.
        XCTAssertTrue(waitFor(status, label: "1 of 2"), status.label)
        field.typeText("\n")
        XCTAssertTrue(waitFor(status, label: "2 of 2"), "Return goes to the next match: \(status.label)")
        field.typeText("\n")
        XCTAssertTrue(waitFor(status, label: "1 of 2"), status.label)
        XCTAssertEqual(canvas.value as? String, text, "the document is unchanged")
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true)
        app.buttons["office.find.done"].tap()
        XCTAssertEqual(canvas.value as? String, text)
    }

    /// A ```document card's Open shows the editor (src/shared/blocks/document/README.md "Card"); an
    /// agent append then lands as "Updated by Senko" with Undo (SPEC "Agent tool" F.4). The card is
    /// rendered by the DEBUG chat-free Markdown sheet and the append comes from the DEBUG hook, so no
    /// model is called.
    @MainActor
    func testDocumentCardOpensTheEditor() throws {
        continueAfterFailure = false
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("shared/docs/fixtures/03-paragraph-props.docx")
        let card = #"{"v":1,"path":"/var/senko/shared/Documents/03-paragraph-props.docx","title":"03-paragraph-props","#
            + #""preview":"A heading, a centred paragraph and a quote, as Word writes them.","words":12}"#
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)",
                                "-officeDocumentsTestSeed", fixture.path,
                                // XCUIApplication loses what follows a line break in an argument; the hook reads `\n` as one.
                                "-officeTestChatMarkdown", #"Here is your document.\n\n```document\n"# + card + #"\n```\n"#,
                                "-officeTestAgentAppend", "## Added by Senko",
                                "-offloadPermission.senko-docs", "1"]
        app.launch()

        // Cards are hosted inside the Markdown text view, which doesn't expose their controls to
        // XCUITest: wait for the sheet's text, then tap Open relative to it.
        let sheet = app.descendants(matching: .any)["office.test.chatMarkdown"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 30))
        let text = sheet.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        shot("t3-document-card")
        let title = app.buttons["office.editor.title"]
        // Open sits at the card's bottom right: 40 pt in from the text's right edge and 141 pt below
        // its top (one line, then the 132 pt card). The card's view can be placed a moment after the
        // text, so tap again until the editor shows.
        for _ in 0..<5 where !title.exists {
            sheet.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: text.frame.maxX - sheet.frame.minX - 40, dy: text.frame.minY - sheet.frame.minY + 141))
                .tap()
            _ = title.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(title.label.contains("03-paragraph-props"), title.label)

        // The append asks for the Documents permission (Ask Once), over the open editor.
        let allow = app.buttons["permission.allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 15))
        shot("t3-permission-over-editor")
        allow.tap()

        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        let banner = app.descendants(matching: .any)["office.editor.agentBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        XCTAssertTrue((canvas.value as? String)?.contains("Added by Senko") == true, String(describing: canvas.value))
        shot("t3-updated-by-senko")
        app.buttons["office.editor.agentUndo"].tap()
        XCTAssertFalse((canvas.value as? String)?.contains("Added by Senko") == true, "Undo takes the agent's edit back")
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))
        app.buttons["office.editor.done"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
    }

    // MARK: Phase 5 layouts (plan rulings 7–9, Review Focus 1)

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// Phase 6 Task 4 (SPEC "Wide layout, ribbon, shortcuts and pointer" 7): the shortcuts work in the phone
    /// layout too, whenever a hardware keyboard is attached; the keyboard bar shows what they did.
    @MainActor
    func testHardwareShortcutsWorkInThePhoneLayout() throws {
        #if targetEnvironment(simulator)
        if UIDevice.current.userInterfaceIdiom == .phone {
            throw XCTSkip("""
                On the iPhone simulator XCUITest doesn't reliably deliver hardware keys while the software keyboard \
                is up (in failing runs the press never reached the app). The shortcuts are covered by the hosted \
                OfficeShortcutTests (testTheKeyboardBarShowsWhatAKeyDid, testEveryShortcutDoesWhatItsButtonDoes), \
                the iPad's OfficeWideUITests and the device checklist.
                """)
        }
        #endif
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Keys")
        let bold = app.buttons["office.editor.bold"]
        let bullets = app.buttons["office.editor.bullets"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        XCTAssertEqual(bold.value as? String, "Off")
        XCTAssertEqual(bullets.value as? String, "Off")
        canvas.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(waitFor(bold, value: "On"), "⌘B: Bold is On")
        canvas.typeKey("l", modifierFlags: [.command, .shift])
        XCTAssertTrue(waitFor(bullets, value: "On"), "⌘⇧L: Bullets is On")
        canvas.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(waitFor(bold, value: "Off"), "⌘B again: Bold is Off")
        shot("t4-phone-shortcuts")
    }

    /// Review M5 and re-review O1 (plan ruling 16): with the phone's format sheet open, the page has
    /// resigned focus for the sheet, so ⌘B waits; closing the sheet gives the focus back.
    @MainActor
    func testTheOpenFormatSheetHoldsShortcutsBack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Keys")
        app.officeTool("office.editor.format").tap()
        let sheetBold = app.buttons["office.format.bold"]
        XCTAssertTrue(sheetBold.waitForExistence(timeout: 5))
        XCTAssertEqual(sheetBold.value as? String, "Off")
        app.typeKey("b", modifierFlags: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(sheetBold.value as? String, "Off", "⌘B waits while the sheet is open")
        shot("t4-phone-sheet-holds-shortcuts")
        // Closing the sheet gives the page its focus back (re-review O1): its keyboard bar is up again with
        // no tap on the page. That ⌘B then works on the focused page is pinned by the hosted
        // OfficeShortcutTests.testClosingTheFormatSheetGivesTheShortcutsBack: on the iPhone simulator,
        // XCUITest's hardware ⌘B isn't delivered reliably while the software keyboard is up (Task 4 report).
        app.buttons["office.format.close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["office.editor.bold"].waitForExistence(timeout: 5), "the page has the keyboard again")
        shot("t4-phone-sheet-closed-focus-back")
    }

    private func waitFor(_ element: XCUIElement, label: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && element.label == label { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return element.exists && element.label == label
    }

    private func waitFor(_ element: XCUIElement, value: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.value as? String == value { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return element.value as? String == value
    }

    /// Review C-1: a double tap selects a word and shows the edit menu; Copy, then ⌘V at the end, pastes it.
    @MainActor
    func testTheEditMenuCopiesAndPastesOnWordCraft() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Alpha beta")
        XCTAssertTrue(waitFor(canvas, value: "Alpha beta"), String(describing: canvas.value))
        // The first word of the first line (the page's top margin, then the line).
        canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 34)).doubleTap()
        let copy = app.menuItems["Copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "the edit menu shows over the selected word")
        XCTAssertTrue(app.menuItems["Cut"].exists)
        let environment = ProcessInfo.processInfo.environment
        if environment["DOCS_D2_FINAL_SHOTS"] != nil {
            let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("build/ui-shots/docs-d2b")
            let name = "ios-iphone-\(environment["DOCS_D2B_APPEARANCE"] ?? "light")-final-7-edit-menu.png"
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent(name))
        }
        copy.tap()
        // A press at the line's end puts the caret there and shows the menu again: Paste.
        canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: canvas.frame.width * 0.9, dy: 34)).press(forDuration: 0.8)
        let paste = app.menuItems["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "Paste is offered at the caret")
        paste.tap()
        // A double tap selects the word and its space, as in Word.
        XCTAssertTrue(waitFor(canvas, value: "Alpha betaAlpha "), String(describing: canvas.value))
    }

    /// Launches into a new Blank document and returns its canvas.
    @MainActor
    private func openBlank(_ app: XCUIApplication) -> XCUIElement {
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        app.buttons["office.template.blank"].tap()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        return canvas
    }

    /// Waits until exactly one of the format sheet and the format panel is up; returns whether it is the panel.
    @MainActor
    private func formatShowsOnce(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let sheet = app.descendants(matching: .any)["office.format.sheet"]
        let panel = app.descendants(matching: .any)["office.format.panel"]
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if sheet.exists != panel.exists {
                // Still exactly one a moment later (not mid-swap).
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                if sheet.exists != panel.exists { return panel.exists }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("sheet \(sheet.exists), panel \(panel.exists): want exactly one", file: file, line: line)
        return panel.exists
    }

    /// 3T Task 3: the page stopped about 60 pt above the keyboard bar.
    @MainActor
    func testThePageReachesTheKeyboardBar() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        let bold = app.buttons["office.editor.bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the software keyboard shows")
        app.typeText("Gap")
        shot("t2-no-gap-portrait")
        XCTAssertGreaterThanOrEqual(canvas.frame.maxY, bold.frame.minY - 1,
                                    "the page runs to the bar: canvas \(canvas.frame), bold \(bold.frame)")
    }

    /// The title row renames the document (with nothing over the page).
    @MainActor
    func testTheTitleRowRenames() {
        continueAfterFailure = false
        let app = XCUIApplication()
        _ = openBlank(app)
        let title = app.buttons["office.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        XCTAssertTrue(app.textFields["office.rename.field"].waitForExistence(timeout: 5), "the title opens Rename")
    }

    /// Ruling 8: in a window at least 700 wide, Format is a panel beside the page, and typing goes on.
    @MainActor
    func testLandscapeShowsTheFormatPanelBesideThePage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        let title = app.buttons["office.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        app.officeTool("office.editor.format").tap()
        let panel = app.descendants(matching: .any)["office.format.panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["office.format.sheet"].exists)
        // min(width − 320 − safe areas, 671.8): the page starts at the left safe edge, and an iPhone's
        // landscape safe areas are the same on both sides.
        let left = canvas.frame.minX
        let expected = min(app.windows.firstMatch.frame.width - 320 - 2 * left, 671.8)
        XCTAssertEqual(canvas.frame.width, expected, accuracy: 2, "canvas \(canvas.frame), panel \(panel.frame)")
        canvas.tap()
        app.typeText("x")
        XCTAssertTrue(panel.exists, "typing keeps the panel")
        XCTAssertEqual((canvas.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), "x")
        shot("t2-landscape-panel")
    }

    /// Review Focus 1: the open sheet becomes the panel and back; the caret in the cell and its text stay.
    @MainActor
    func testRotatingWithTheSheetOpenMovesItBesideThePageAndKeepsTheCell() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        insertTwoByTwo(app)
        app.typeText("Kept")
        XCTAssertTrue(waitFor(canvas, prefix: "Kept\t\n"), String(describing: canvas.value))
        shot("t2-portrait-cell")

        app.officeTool("office.editor.format").tap()
        XCTAssertFalse(formatShowsOnce(app), "the sheet in portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(formatShowsOnce(app), "the panel in landscape")
        XCTAssertTrue((canvas.value as? String)?.hasPrefix("Kept\t\n") == true)
        shot("t2-rotated-sheet-to-panel")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertFalse(formatShowsOnce(app), "the sheet again in portrait")
        // Closing the sheet gives the page its focus back with the caret where it was, in the cell.
        app.buttons["office.format.close"].tap()
        app.typeText("!")
        XCTAssertTrue(waitFor(canvas, prefix: "Kept!\t\n"), String(describing: canvas.value))

        app.buttons["office.editor.done"].tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(canvas, prefix: "Kept!\t\n", timeout: 10), String(describing: canvas.value))
    }

    /// Final review M2, as Android: the open Format tab goes with Format between the sheet and the
    /// panel, a new opening starts on Home, and Insert › Table leaves the panel open.
    @MainActor
    func testTheFormatTabFollowsRotationAndANewOpeningStartsOnHome() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.officeTool("office.editor.format").tap()
        let tabs = app.segmentedControls["office.format.tab"]
        XCTAssertTrue(tabs.buttons["Insert"].waitForExistence(timeout: 5))
        tabs.buttons["Insert"].tap()
        XCTAssertTrue(tabs.buttons["Insert"].isSelected)

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(formatShowsOnce(app), "the panel in landscape")
        XCTAssertTrue(tabs.buttons["Insert"].isSelected, "the panel opens on the sheet's tab")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertFalse(formatShowsOnce(app), "the sheet again in portrait")
        XCTAssertTrue(tabs.buttons["Insert"].isSelected, "the sheet keeps the panel's tab")

        app.buttons["office.format.close"].tap()
        XCTAssertTrue(tabs.waitForNonExistence(timeout: 5))
        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(tabs.buttons["Home"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabs.buttons["Home"].isSelected, "a new opening starts on Home")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(formatShowsOnce(app), "the panel in landscape")
        tabs.buttons["Insert"].tap()
        app.buttons["office.insert.table"].firstMatch.tap()
        app.buttons["office.insert.table.insert"].tap()
        XCTAssertTrue(app.buttons["office.ribbon.table.rowBelow"].waitForExistence(timeout: 5), "the caret is in the new table")
        XCTAssertTrue(app.descendants(matching: .any)["office.format.panel"].exists, "Insert › Table leaves the panel open")
    }

    /// Inserts a 2 × 2 table from the Insert tab; the caret is then in its first cell (WordCraft's `insert.table`).
    @MainActor
    private func insertTwoByTwo(_ app: XCUIApplication) {
        app.officeTool("office.editor.format").tap()
        let insertTab = app.segmentedControls["office.format.tab"].buttons["Insert"]
        XCTAssertTrue(insertTab.waitForExistence(timeout: 5))
        insertTab.tap()
        app.buttons["office.insert.table"].firstMatch.tap()
        for id in ["office.insert.table.rows", "office.insert.table.columns"] {
            let stepper = app.steppers[id]
            XCTAssertTrue(stepper.waitForExistence(timeout: 5))
            stepper.buttons.element(boundBy: 0).tap()
        }
        app.buttons["office.insert.table.insert"].tap()
        // The phone's sheet closes and gives the page its focus back.
        XCTAssertTrue(app.descendants(matching: .any)["office.format.sheet"].waitForNonExistence(timeout: 5))
    }

    /// Waits until the element's value starts with `prefix` (WordCraft answers off the main thread).
    private func waitFor(_ element: XCUIElement, prefix: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (element.value as? String)?.hasPrefix(prefix) == true { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return (element.value as? String)?.hasPrefix(prefix) == true
    }

    /// Task 2 re-review, on WordCraft: Format over a table cell, closed (and the phone turned with it open), gives
    /// the page its focus back with the caret where it was in the cell; typing goes on there.
    @MainActor
    func testTheCaretStaysInTheCellThroughFormatAndRotation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        insertTwoByTwo(app)
        app.typeText("Kept")
        for (typed, expected, rotate) in [("!", "Kept!", false), ("?", "Kept!?", true), ("<", "Kept!?<", false)] {
            app.officeTool("office.editor.format").tap()
            XCTAssertFalse(formatShowsOnce(app))
            if rotate {
                XCUIDevice.shared.orientation = .landscapeLeft
                XCTAssertTrue(formatShowsOnce(app))
                XCUIDevice.shared.orientation = .portrait
                XCTAssertFalse(formatShowsOnce(app))
            }
            app.buttons["office.format.close"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["office.format.sheet"].waitForNonExistence(timeout: 5))
            app.typeText(typed)
            XCTAssertTrue(waitFor(canvas, prefix: expected + "\t\n"), String(describing: canvas.value))
        }
    }

    /// Task 2 re-review Minor 1: an action asked for while Format is up (Share › Word Document) closes
    /// it and still runs. On a phone Share is inside ⋯ (Ask Senko phase 5 ruling R6).
    @MainActor
    func testShareRightAfterFormatStillOpens() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Share me")
        app.officeTool("office.editor.format").tap()
        if app.buttons["office.editor.share"].exists {
            app.buttons["office.editor.share"].tap()
        } else {
            XCTAssertTrue(app.descendants(matching: .any)["office.format.sheet"].waitForExistence(timeout: 5))
            app.buttons["office.editor.more"].tap()
            // A submenu inside ⋯: its row shows by its label.
            let share = app.buttons.matching(NSPredicate(format: "identifier == 'office.editor.more.share' OR label == 'Share'")).firstMatch
            XCTAssertTrue(share.waitForExistence(timeout: 5), "Share inside ⋯ on a phone: \(app.debugDescription)")
            share.tap()
        }
        let word = app.buttons["Word Document"]
        XCTAssertTrue(word.waitForExistence(timeout: 5))
        word.tap()
        let sheet = app.descendants(matching: .any)["office.format.sheet"]
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Format stepped aside")
        // The share sheet (DocumentExportView) came up.
        let activity = app.otherElements["ActivityListView"]
        XCTAssertTrue(activity.waitForExistence(timeout: 10) || app.buttons["Close"].waitForExistence(timeout: 2),
                      app.debugDescription)
        shot("t4-share-after-format")
    }

    /// Final review, parked 4: Rename and Redo from ⋯ while the format sheet is open wait for the sheet,
    /// then give the page its focus back (its keyboard bar is up again with no tap on the page).
    @MainActor
    func testRenameAndRedoAfterFormatGiveThePageItsFocusBack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Focus")
        let bar = app.buttons["office.editor.bold"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let sheet = app.descendants(matching: .any)["office.format.sheet"]

        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5), "the sheet took the page's focus")
        app.buttons["office.editor.more"].tap()
        app.buttons["Rename"].firstMatch.tap()
        let field = app.textFields["office.rename.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "Rename: the page has its focus back")
        shot("final-phone-rename-focus-back")

        app.buttons["office.editor.undo"].tap()
        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        // Redo is in the phone's top bar (the editors' shared shell): like Undo beside it, it acts with the sheet up.
        app.buttons["office.editor.redo"].firstMatch.tap()
        XCTAssertTrue(sheet.exists, "Redo leaves the format sheet up")
        XCTAssertFalse(app.buttons["office.editor.redo"].firstMatch.isEnabled, "Redo did its step")
    }

    /// Runs XCUITest's audit (plan ruling 16) on what is on screen now and fails with every finding.
    /// Skipped: UITextView's own text reported as missing the text trait (the system's view), and
    /// the system keyboard's own unidentified keys and QuickType slots (an empty slot has no label).
    @MainActor
    private func audit(_ app: XCUIApplication, _ state: String, file: StaticString = #filePath, line: UInt = #line) throws {
        shot("t4-audit-\(state)")
        // The system keyboard's own elements (its keys and QuickType slots), by what they are rather than
        // where: an unidentified element of ours over a keyboard without a QuickType row is still
        // reported (Task 4 review Minor 5).
        let keyboard = app.keyboards.firstMatch
        var keyboardFrames: [CGRect] = []
        if keyboard.exists, let snapshot = try? keyboard.snapshot() {
            func collect(_ node: any XCUIElementSnapshot) {
                keyboardFrames.append(node.frame)
                node.children.forEach(collect)
            }
            collect(snapshot)
        }
        var found: [String] = []
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion, .elementDetection, .trait]) { issue in
            if issue.element?.identifier == "office.editor.canvas", issue.auditType == .trait { return true }
            // The keyboard's suggestion to paste what an earlier test copied: the system's, unlabelled.
            if issue.element?.identifier == "RecentPaste" { return true }
            if let element = issue.element, element.identifier.isEmpty,
               element.elementType == .key || keyboardFrames.contains(element.frame)
                || Self.isQuickTypeSlot(element, over: keyboard) { return true }
            found.append("\(issue.auditType.rawValue) \(issue.compactDescription) | id \(issue.element?.identifier ?? "-") "
                         + "| label \(issue.element?.label ?? "-") | type \(issue.element?.elementType.rawValue ?? 0) "
                         + "| frame \(issue.element?.frame ?? .zero)")
            return true
        }
        XCTAssertEqual(found, [], "\(state):\n" + found.joined(separator: "\n"), file: file, line: line)
    }

    /// A QuickType slot: the system shows them as unlabelled, unidentified buttons, each a third of the
    /// keyboard's width, in the row at its top edge; XCUITest doesn't list them under the keyboard.
    @MainActor
    private static func isQuickTypeSlot(_ element: XCUIElement, over keyboard: XCUIElement) -> Bool {
        guard keyboard.exists, element.elementType == .button, element.label.isEmpty else { return false }
        let slot = element.frame, keys = keyboard.frame
        // On the keyboard's top edge, or its top row when the frame XCUITest gives includes the QuickType row.
        let resting = abs(slot.maxY - keys.minY) <= 2 || abs(slot.minY - keys.minY) <= 2
        return resting && slot.height <= 50 && abs(slot.width - keys.width / 3) <= 2
            && slot.minX >= keys.minX - 1 && slot.maxX <= keys.maxX + 1
    }

    /// SPEC "Accessibility" 5 (plan ruling 16): the Documents screen, the editor, the format
    /// sheet's tabs and its Table commands pass XCUITest's audit for descriptions, hit regions,
    /// element detection and traits. `.contrast` is left out (the page is a fixed white document),
    /// and so are `.dynamicType` and `.textClipped` (the bars use fixed sizes, and zooming the
    /// canvas is out of scope). The find bar, Ask Senko's panel and the format panel are in the next test (each
    /// test has 180 s).
    @MainActor
    func testOfficeScreensPassTheAccessibilityAudit() throws {
        // Every state is audited, so one finding doesn't hide the next.
        continueAfterFailure = true
        let app = XCUIApplication()
        let canvas = openBlank(app)

        // 1. Documents with one document.
        canvas.tap()
        app.typeText("Audit")
        app.buttons["office.editor.done"].tap()
        let row = app.buttons["office.document.Untitled"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        try audit(app, "documents")

        // 2. The editor, with the keyboard bar.
        row.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        XCTAssertTrue(app.buttons["office.editor.bold"].waitForExistence(timeout: 5))
        try audit(app, "editor")

        // 3. The format sheet's tabs.
        app.officeTool("office.editor.format").tap()
        let tabs = app.segmentedControls["office.format.tab"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        try audit(app, "format-home")
        tabs.buttons["Insert"].tap()
        try audit(app, "format-insert")
        tabs.buttons["Styles"].tap()
        try audit(app, "format-styles")

        // 4. The caret in a table: the Insert tab's Table commands.
        app.buttons["office.format.close"].tap()
        canvas.tap()
        insertTwoByTwo(app)
        app.typeText("Cell")
        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(tabs.buttons["Insert"].waitForExistence(timeout: 5))
        tabs.buttons["Insert"].tap()
        XCTAssertTrue(app.buttons["office.ribbon.table.rowAbove"].waitForExistence(timeout: 5))
        try audit(app, "format-table")
    }

    /// The find bar, Ask Senko's panel and landscape with the format panel (see the test above).
    @MainActor
    func testOfficeFindAskAndPanelPassTheAccessibilityAudit() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments += ["-docsAskFake", "YES"]
        let canvas = openBlank(app)
        canvas.tap()
        app.typeText("Audit")

        // 5. The find bar.
        app.officeTool("office.editor.find").tap()
        XCTAssertTrue(app.textFields["office.find.field"].waitForExistence(timeout: 5))
        try audit(app, "find")
        app.buttons["office.find.done"].tap()

        // 6. Ask Senko's panel.
        canvas.tap()
        let ask = app.buttons["office.editor.draft"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        ask.tap()
        XCTAssertTrue(app.descendants(matching: .any)["docs.ask.field"].waitForExistence(timeout: 10))
        try audit(app, "ask")
        app.descendants(matching: .any)["docs.ask.minimize"].firstMatch.tap()

        // 7. Landscape with the panel.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.officeTool("office.editor.format").waitForExistence(timeout: 5))
        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(app.descendants(matching: .any)["office.format.panel"].waitForExistence(timeout: 5))
        try audit(app, "landscape-panel")
    }

    // MARK: Task 6: localization (Review Focus 2)

    /// German at phone width: the bars, the Table commands, the format tabs and Ask Senko's panel
    /// stay on screen and tappable, with the glossary's words (scripts/office/glossary.json).
    @MainActor
    func testTheEditorInGermanKeepsEveryBarButtonOnScreen() {
        walkTheEditor(language: "de", locale: "de_DE")
    }

    /// The same walk in Russian (long words, four plural forms): Ask Senko's panel at phone width
    /// (Task 4 ruling 4) and the screenshots for review.
    @MainActor
    func testTheEditorInRussianKeepsEveryBarButtonOnScreen() {
        walkTheEditor(language: "ru", locale: "ru_RU")
    }

    /// The same walk in Japanese (no spaces to wrap at, CJK fonts).
    @MainActor
    func testTheEditorInJapaneseKeepsEveryBarButtonOnScreen() {
        walkTheEditor(language: "ja", locale: "ja_JP")
    }

    /// Every one of `ids` that is on screen is hittable and inside the window; returns the ones checked.
    @MainActor
    @discardableResult
    private func assertOnScreen(_ app: XCUIApplication, _ ids: [String], _ state: String, scrolls: Bool = false,
                                file: StaticString = #filePath, line: UInt = #line) -> [String] {
        let window = app.windows.firstMatch.frame
        var checked: [String] = []
        for id in ids {
            let element = app.descendants(matching: .any)[id].firstMatch
            guard element.exists else { continue }
            // A system menu taller than a landscape window scrolls: only its visible items are checked.
            if scrolls, !element.isHittable { continue }
            // A command the sheet's scroll leaves partly under the window's edge (longer labels wrap to more rows):
            // scrolled into view, as a person would.
            if scrolls, !window.contains(element.frame.integral.insetBy(dx: 1, dy: 1)) {
                let sheet = app.descendants(matching: .any)["office.format.sheet"].firstMatch
                for _ in 0..<3 where sheet.exists && !window.contains(element.frame.integral.insetBy(dx: 1, dy: 1)) {
                    sheet.swipeUp(velocity: .slow)
                }
            }
            checked.append(id)
            XCTAssertTrue(element.isHittable, "\(state): \(id) (\(element.label)) is not hittable", file: file, line: line)
            XCTAssertTrue(window.contains(element.frame.integral.insetBy(dx: 1, dy: 1)),
                          "\(state): \(id) (\(element.label)) at \(element.frame) is outside \(window)", file: file, line: line)
            // Cut text is measured as drawn elsewhere: the accessibility label is never cut, so it can't show it
            // (OfficeLocalizedLayoutTests for the UIKit bars; the decision heights and the tab width below).
        }
        return checked
    }

    @MainActor
    private func walkTheEditor(language: String, locale: String) {
        continueAfterFailure = false
        let german = language == "de"
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-docsAskFake", "YES",
                                "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)"]
        app.launch()
        XCTAssertTrue(app.buttons["home.office"].waitForExistence(timeout: 30))
        app.buttons["home.office"].tap()
        XCTAssertTrue(app.buttons["office.empty.new"].waitForExistence(timeout: 10))
        shot("t6-ios-\(language)-documents-empty")
        app.buttons["office.empty.new"].tap()
        XCTAssertTrue(app.buttons["office.template.blank"].waitForExistence(timeout: 10))
        shot("t6-ios-\(language)-templates")
        app.buttons["office.template.blank"].tap()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        let done = app.buttons["office.editor.done"]
        if german { XCTAssertEqual(done.label, "Schließen") }  // the ✕ (Close), as Slides and Sheets
        canvas.tap()
        app.typeText("Tagesordnung\n")
        let row = ["office.editor.bold", "office.editor.italic", "office.editor.underline", "office.editor.strike",
                   "office.editor.bullets", "office.editor.draft"]
        XCTAssertGreaterThanOrEqual(assertOnScreen(app, row + ["office.editor.done", "office.editor.title"], "body").count, 6)
        shot("t6-ios-\(language)-keyboard-row")

        // The format sheet's four tabs, by their names in the language.
        app.officeTool("office.editor.format").tap()
        let tabs = app.segmentedControls["office.format.tab"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertEqual(tabs.buttons.count, 4)
        if german {
            // "Formatvorlagen" doesn't fit beside the header's buttons: the tabs take a row of their own.
            XCTAssertGreaterThan(tabs.frame.width, app.windows.firstMatch.frame.width - 60, "the tabs are cut beside the buttons")
            XCTAssertTrue(tabs.buttons["Start"].exists, tabs.debugDescription)
            XCTAssertTrue(tabs.buttons["Formatvorlagen"].exists, tabs.debugDescription)
        }
        for index in 0..<4 {
            tabs.buttons.element(boundBy: index).tap()
            XCTAssertTrue(tabs.buttons.element(boundBy: index).isHittable)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(tabs.frame))
            shot("t6-ios-\(language)-format-\(["home", "insert", "styles", "more"][index])")
        }
        let insertTab = tabs.buttons.element(boundBy: 1)
        if german { XCTAssertEqual(insertTab.label, "Einfügen") }
        insertTab.tap()
        app.buttons["office.insert.table"].tap()
        for id in ["office.insert.table.rows", "office.insert.table.columns"] {
            let stepper = app.steppers[id]
            XCTAssertTrue(stepper.waitForExistence(timeout: 5))
            stepper.buttons.element(boundBy: 0).tap()
        }
        shot("t6-ios-\(language)-insert-table")
        app.buttons["office.insert.table.insert"].tap()

        // The caret in a table: the keyboard row stays, and the Insert tab has the Table commands.
        XCTAssertTrue(app.descendants(matching: .any)["office.format.sheet"].waitForNonExistence(timeout: 5))
        app.typeText("Name")
        XCTAssertEqual(assertOnScreen(app, row, "cell").count, row.count)
        app.officeTool("office.editor.format").tap()
        XCTAssertTrue(insertTab.waitForExistence(timeout: 5))
        insertTab.tap()
        let rowAbove = app.buttons["office.ribbon.table.rowAbove"]
        XCTAssertTrue(rowAbove.waitForExistence(timeout: 5))
        let tableCommands = ["office.ribbon.table.rowAbove", "office.ribbon.table.rowBelow", "office.ribbon.table.columnLeft",
                             "office.ribbon.table.columnRight", "office.ribbon.table.deleteRow",
                             "office.ribbon.table.deleteColumn", "office.ribbon.table.deleteTable"]
        assertOnScreen(app, tableCommands, "Table commands", scrolls: true)
        shot("t6-ios-\(language)-table-commands")

        // The same in landscape, beside the page.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(formatShowsOnce(app), "the panel in landscape")
        assertOnScreen(app, tableCommands, "Table commands, landscape", scrolls: true)
        shot("t6-ios-\(language)-table-commands-landscape")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertFalse(formatShowsOnce(app), "the sheet again in portrait")
        app.buttons["office.format.close"].tap()
        XCUIDevice.shared.orientation = .portrait
        app.buttons["office.editor.done"].tap()

        // The Documents list, then Ask Senko's panel in the document.
        // A new blank document's first title is "Untitled" in the language ("Ohne Titel").
        let document = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'office.document.'")).firstMatch
        XCTAssertTrue(document.waitForExistence(timeout: 10))
        if german { XCTAssertEqual(document.identifier, "office.document.Ohne Titel") }
        shot("t6-ios-\(language)-documents")
        document.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        canvas.tap()
        let askButton = app.buttons["office.editor.draft"]
        XCTAssertTrue(askButton.waitForExistence(timeout: 5))
        if german { XCTAssertEqual(askButton.label, "Senko fragen") }
        askButton.tap()
        let field = app.descendants(matching: .any)["docs.ask.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        assertOnScreen(app, ["docs.ask.field", "docs.ask.send", "docs.ask.attach", "docs.ask.minimize"], "Ask Senko's panel")
        shot("t6-ios-\(language)-ask-panel")
        field.tap()
        field.typeText("Next steps")
        app.buttons["docs.ask.send"].tap()
        let edited = NSPredicate(format: "value CONTAINS 'Next steps from Senko'")
        expectation(for: edited, evaluatedWith: canvas)
        waitForExpectations(timeout: 30)
        XCTAssertTrue(app.buttons["docs.ask.stop"].waitForNonExistence(timeout: 30), "the message ends")
        shot("t6-ios-\(language)-ask-answer")
        app.descendants(matching: .any)["docs.ask.minimize"].firstMatch.tap()

        // The document card in a chat (its word count is a plural).
        app.terminate()
        let cardJSON = #"{"v":1,"path":"/var/senko/shared/Documents/Plan.docx","title":"Plan","#
            + #""preview":"Q3 plan.","words":21}"#
        let chat = XCUIApplication()
        chat.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-launchScreen", "3",
                                 "-permissionWelcomeCompletedV2", "YES",
                                 "-officeDocumentsTestFolder", "office-uitest-\(UUID().uuidString)",
                                 "-officeTestChatMarkdown", #"Senko.\n\n```document\n"# + cardJSON + #"\n```\n"#]
        chat.launch()
        let sheet = chat.descendants(matching: .any)["office.test.chatMarkdown"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 30))
        XCTAssertTrue(sheet.textViews.firstMatch.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot("t6-ios-\(language)-document-card")
    }

    private func shot(_ name: String) {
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

private extension XCUIElement {
    /// Waits until the element can take a tap (a card button is disabled while the answer streams).
    func waitForHittable(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if exists && isHittable && isEnabled { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return false
    }
}
