import XCTest

/// The history's conversation and group actions as the user sees them —
/// pin, rename, duplicate, move to group, export, lock, selection toolbar and
/// group options — recorded before the ContentView PR CV4 rewrite and
/// compared after it. Uses the `--uitest-history` fixtures (three "History
/// test" chats) and cleans up what it creates.
@MainActor
final class SessionActionsUITests: XCTestCase {
    private var app: XCUIApplication!
    private var log: [String] = []

    private func launch() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO", "--uitest-history"]
        app.launch()
    }

    private var rows: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "History conversation "))
    }

    private func openHistory() {
        launch()
        XCTAssertTrue(app.buttons["Open history"].waitForExistence(timeout: 30))
        app.buttons["Open history"].tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        let search = app.textFields["Search history"]
        search.tap()
        search.typeText("History test\n")
        sleep(1)
        deleteCopies()
    }

    /// Duplicates a failed earlier run left behind (the fixtures only reset the originals).
    private func deleteCopies() {
        for _ in 0..<5 {
            let copy = rows.matching(NSPredicate(format: "label CONTAINS '(Copy)'")).firstMatch
            guard copy.exists else { return }
            copy.swipeLeft()
            guard app.buttons["Delete"].waitForExistence(timeout: 3) else { return }
            app.buttons["Delete"].tap()
            if app.buttons["history.delete.confirm"].waitForExistence(timeout: 5) { app.buttons["history.delete.confirm"].tap() }
            sleep(1)
        }
    }

    private func settle(_ seconds: UInt32 = 1) { sleep(seconds) }

    /// The visible history rows' labels, top to bottom.
    private func record(_ step: String) {
        settle()
        let labels = rows.allElementsBoundByIndex.filter { $0.exists }.sorted { $0.frame.minY < $1.frame.minY }.map { $0.label }
        log.append("\(step): \(labels)")
    }

    private func row(_ title: String) -> XCUIElement {
        rows.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func more(_ title: String) {
        let target = row(title)
        XCTAssertTrue(target.waitForExistence(timeout: 5), "row \(title)")
        target.swipeLeft()
        let more = app.buttons["Conversation actions"].exists ? app.buttons["Conversation actions"] : app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(app.navigationBars["Conversation actions"].waitForExistence(timeout: 5))
    }

    private func texts(_ predicate: String) -> [String] {
        app.staticTexts.matching(NSPredicate(format: predicate)).allElementsBoundByIndex.filter { $0.exists }.map { $0.label }
    }

    /// Keep this in a fresh app process: opening a preview first initializes
    /// WebKit and hides the WebsiteDataStoreIO crash seen when deleting chats.
    func testDeletingChatsBeforeOpeningBrowserOrPreview() throws {
        launch()
        continueAfterFailure = false
        XCTAssertTrue(app.buttons["Open history"].waitForExistence(timeout: 30))
        app.buttons["Open history"].tap()
        for title in ["Alpha", "Beta", "Gamma"] {
            let chat = row(title)
            XCTAssertTrue(chat.waitForExistence(timeout: 5))
            chat.swipeLeft()
            app.buttons["Delete"].tap()
            let confirm = app.buttons["history.delete.confirm"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: confirm)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
            confirm.tap()
            XCTAssertTrue(chat.waitForNonExistence(timeout: 10))
            // Removing the row precedes the asynchronous website-data cleanup.
            settle(2)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertTrue(app.buttons["Close history"].exists)
        }
    }

    func testConversationActions() throws {
        openHistory()
        record("start")

        more("Alpha")
        log.append("actions: \(app.buttons.allElementsBoundByIndex.filter { $0.exists }.map { $0.label }.filter { ["Rename chat", "Regenerate title", "Duplicate", "Move to group", "Export", "Lock conversation", "Remove conversation lock", "Sync conversation", "Restore from iCloud", "Done"].contains($0) })")
        app.buttons["Rename chat"].tap()
        let field = app.textFields["Session title"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        log.append("rename field: \(String(describing: field.value))")
        field.tap()
        field.press(forDuration: 1.0)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        field.typeText("History test Renamed")
        app.buttons["Save"].tap()
        record("renamed Alpha")

        more("Gamma")
        app.buttons["Duplicate"].tap()
        settle(2)
        record("duplicated Gamma")

        more("Renamed")
        app.buttons["Lock conversation"].tap()
        settle(2)
        record("locked Renamed")
        more("Renamed")
        log.append("lock offers unlock: \(app.buttons["Remove conversation lock"].exists)")
        app.navigationBars["Conversation actions"].buttons["Done"].tap()

        // Clean up the duplicate.
        let copies = rows.matching(NSPredicate(format: "label CONTAINS 'Gamma'"))
        if copies.count > 1 {
            copies.element(boundBy: 1).swipeLeft()
            app.buttons["Delete"].tap()
            if app.buttons["history.delete.confirm"].waitForExistence(timeout: 5) { app.buttons["history.delete.confirm"].tap() }
        }
        record("after cleanup")
        XCTAssertEqual(log.joined(separator: "\n"), Self.conversationGolden)
    }

    func testSelectionToolbarAndGroups() throws {
        openHistory()
        row("Alpha").press(forDuration: 0.7)
        XCTAssertTrue(app.buttons["Move"].waitForExistence(timeout: 5))
        row("Beta").tap()
        log.append("toolbar: \(["Export", "Move", "Force Sync", "Delete"].map { "\($0)=\(app.buttons[$0].exists ? (app.buttons[$0].isEnabled ? "on" : "off") : "absent")" })")
        log.append("selected: \(texts("label ENDSWITH ' selected'"))")

        app.buttons["Export"].tap()
        XCTAssertTrue(app.buttons["Plain Text"].waitForExistence(timeout: 5))
        app.buttons["Plain Text"].tap()
        XCTAssertTrue(app.navigationBars["Export Preview"].waitForExistence(timeout: 15))
        log.append("export two: \(texts("label IN {'Format', 'Plain Text', 'Sessions', '2', 'Messages'}")) copy=\(app.buttons["Copy"].exists)")
        // The sheet's close is the shared ✕ circle: in the bar, or in the Duo side rail when that shows.
        app.buttons["export.preview.done"].tap()
        settle()
        log.append("after export, selecting: \(app.buttons["Move"].exists) \(texts("label ENDSWITH ' selected'"))")

        if !app.buttons["Move"].exists {
            row("Alpha").press(forDuration: 0.7)
            row("Beta").tap()
        }
        app.buttons["Move"].tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
        log.append("picker: \(app.navigationBars.firstMatch.identifier)")
        let name = app.textFields["New Group Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("UITest Group")
        app.buttons["Create"].tap()
        settle(2)
        log.append("after move, selecting: \(app.buttons["Move"].exists)")
        record("grouped")

        app.buttons["history.filters"].tap()
        let group = app.buttons["UITest Group"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        group.tap()
        record("group filter")
        app.buttons["Group options"].tap()
        log.append("group options: \(["Pin group", "Unpin group", "Rename group", "New conversation in group", "Remove group, keep conversations", "Delete group & conversations"].filter { app.buttons[$0].exists })")
        app.buttons["Delete group & conversations"].tap()
        XCTAssertTrue(app.buttons["history.delete.cancel"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["history.delete.confirm"].exists)
        log.append("delete group sheet: \(texts("label BEGINSWITH 'Delete ' AND label ENDSWITH 'chats?'"))")
        app.buttons["history.delete.cancel"].tap()
        settle()
        app.buttons["Group options"].tap()
        app.buttons["Remove group, keep conversations"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        log.append("dissolve alert: \(app.alerts.firstMatch.label) \(app.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map { $0.label })")
        app.alerts.firstMatch.buttons["Dissolve"].tap()
        settle(2)
        app.buttons["history.filters"].tap()
        XCTAssertTrue(app.buttons["Ungrouped"].waitForExistence(timeout: 5))
        log.append("group after dissolve: \(app.buttons["UITest Group"].exists)")
        XCTAssertEqual(log.joined(separator: "\n"), Self.selectionGolden)
    }

    static let conversationGolden = """
        start: ["History test Gamma, A saved conversation for history navigation.", "History test Beta, A saved conversation for history navigation.", "History test Alpha, A saved conversation for history navigation."]
        actions: ["Done", "Rename chat", "Regenerate title", "Duplicate", "Move to group", "Export", "Lock conversation"]
        rename field: Optional(History test Alpha)
        renamed Alpha: ["History test Renamed, A saved conversation for history navigation.", "History test Gamma, A saved conversation for history navigation.", "History test Beta, A saved conversation for history navigation."]
        duplicated Gamma: ["History test Renamed, A saved conversation for history navigation.", "History test Gamma, A saved conversation for history navigation.", "History test Beta, A saved conversation for history navigation."]
        locked Renamed: ["History test Renamed, A saved conversation for history navigation.", "History test Gamma, A saved conversation for history navigation.", "History test Beta, A saved conversation for history navigation."]
        lock offers unlock: true
        after cleanup: ["History test Renamed, A saved conversation for history navigation.", "History test Gamma, A saved conversation for history navigation.", "History test Beta, A saved conversation for history navigation."]
        """
    static let selectionGolden = """
        toolbar: ["Export=on", "Move=on", "Force Sync=absent", "Delete=on"]
        selected: ["2 selected"]
        export two: ["Format", "Plain Text", "Sessions", "2", "Messages", "2"] copy=false
        after export, selecting: true ["2 selected"]
        picker: Move 2 to Group
        after move, selecting: false
        grouped: ["History test Gamma, A saved conversation for history navigation.", "History test Beta, A saved conversation for history navigation., UITest Group", "History test Alpha, A saved conversation for history navigation., UITest Group"]
        group filter: ["History test Beta, A saved conversation for history navigation., UITest Group", "History test Alpha, A saved conversation for history navigation., UITest Group"]
        group options: ["Pin group", "Rename group", "New conversation in group", "Remove group, keep conversations", "Delete group & conversations"]
        delete group sheet: ["Delete 2 chats?"]
        dissolve alert: Dissolve Group? ["Dissolve Group?", "2 sessions will move back to the main list. No session will be deleted."]
        group after dissolve: false
        """
}
