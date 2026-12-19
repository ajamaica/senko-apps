import XCTest
import CryptoKit

final class SenkoHomeUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testSidebarAppsAndHistoryFilters() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                                "-cloudSync.v2.enabled", "NO", "--uitest-history"]
        app.launch()
        let window = app.windows.firstMatch
        try XCTSkipUnless(min(window.frame.width, window.frame.height) >= 600, "Needs a wide sidebar")
        let apps = app.buttons["sidebar.apps"]
        XCTAssertTrue(apps.waitForExistence(timeout: 20))
        let camera = app.buttons["sidebar.home.camera"]
        XCTAssertFalse(camera.exists)
        let filters = app.buttons["history.filters"]
        let filterY = filters.frame.minY
        apps.tap()
        for tool in ["camera", "browser", "files", "voice", "office", "production"] {
            XCTAssertTrue(app.buttons["sidebar.home." + tool].waitForExistence(timeout: 3))
        }
        let menu = XCTAttachment(screenshot: app.screenshot())
        menu.name = "Sidebar apps"
        menu.lifetime = .keepAlways
        add(menu)
        app.buttons["sidebar.home.browser"].tap()
        XCTAssertTrue(app.textFields["browser.address"].waitForExistence(timeout: 10))
        app.buttons["Close browser"].tap()
        XCTAssertTrue(camera.waitForNonExistence(timeout: 5))
        XCTAssertEqual(filters.frame.minY, filterY, accuracy: 1)
        let search = app.textFields["Search conversations and messages"]
        search.tap()
        search.typeText("Gamma")
        filters.tap()
        app.buttons["Pinned only"].tap()
        app.buttons["Ungrouped"].tap()
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
        app.buttons["history.clearFilters"].tap()
        XCTAssertEqual(search.value as? String, "Gamma")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "History conversation "))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("Gamma"))
        app.buttons["Clear search"].tap()
        rows.firstMatch.tap()
        XCTAssertTrue(app.buttons["Home"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Home"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Start task"].waitForExistence(timeout: 5))
        XCTAssertFalse(camera.exists)
    }

    @MainActor
    func testWideHomeAndChatKeepInputsBesideHistory() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                                "-cloudSync.v2.enabled", "NO", "--uitest-history"]
        app.launch()
        let locationPermission = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .alerts.buttons["Allow While Using App"]
        if locationPermission.waitForExistence(timeout: 3) { locationPermission.tap() }
        let window = app.windows.firstMatch
        try XCTSkipUnless(min(window.frame.width, window.frame.height) >= 600,
                          "Requires an unfolded Duo or a wide iPad window")
        let home = app.buttons["Home"].firstMatch
        let start = app.buttons["Start task"]
        XCTAssertTrue(home.waitForExistence(timeout: 30), "History stays in the left column")
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(start.frame.minX, home.frame.maxX, "Home input stays in the right column")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "History conversation ")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(tapWhenHittable(row))
        let field = app.textViews.firstMatch
        let attach = app.buttons["chat.composer.attach"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))

        XCTAssertTrue(tapWhenHittable(field))
        field.typeText("Duo draft")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(home.isHittable, "History remains beside the chat while typing")
        XCTAssertGreaterThan(field.frame.minX, home.frame.maxX)
        XCTAssertGreaterThan(attach.frame.minX, home.frame.maxX)
        XCTAssertLessThanOrEqual(attach.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        XCTAssertTrue((field.value as? String)?.contains("Duo draft") == true)
    }

    /// Capture the real UI for listing assets and purchase-review preparation.
    @MainActor
    func testCaptureStoreScreenshots() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SENKO_CAPTURE_SCREENSHOTS"] == "1", "Opt-in App Store asset capture")
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        app.buttons["Explore tasks"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
        capture("02-explore")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        capture("01-home")
        app.buttons["Settings"].tap()
        let plans = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Find your plan", "View plans")).firstMatch
        XCTAssertTrue(plans.waitForExistence(timeout: 20))
        plans.tap()
        XCTAssertTrue(app.staticTexts["Senko plans"].waitForExistence(timeout: 10))
        capture("03-subscription-plans-preview")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Top up"].waitForExistence(timeout: 10))
        app.buttons["Top up"].tap()
        XCTAssertTrue(app.staticTexts["A one-time boost for chat."].waitForExistence(timeout: 10))
        capture("04-top-up-preview")
    }

    /// Billing data can resize the header and recycle rows between separate
    /// exists/frame queries. Read each row from one immutable accessibility
    /// snapshot and require stable geometry before synthesizing its tap.
    @MainActor
    private func tapSettingsRow(_ title: String, in app: XCUIApplication) throws {
        let appFrame = app.frame
        let navigationFrame = app.navigationBars.firstMatch.frame
        let top = max(appFrame.minY + 60, navigationFrame.maxY + 4)
        let appViewport = CGRect(x: appFrame.minX + 16, y: top,
                                 width: appFrame.width - 32, height: appFrame.maxY - 34 - top)
        func context(in snapshot: XCUIElementSnapshot) -> (row: CGRect?, viewport: CGRect?) {
            var firstViewport: CGRect?
            func find(in node: XCUIElementSnapshot, viewport: CGRect?) -> (CGRect, CGRect)? {
                var clipped = viewport
                if [.scrollView, .collectionView, .table].contains(node.elementType) {
                    let intersection = (viewport ?? appViewport).intersection(node.frame)
                    guard !intersection.isNull && !intersection.isEmpty else { return nil }
                    clipped = intersection
                    if firstViewport == nil { firstViewport = intersection }
                }
                if node.elementType == .button, node.label.hasPrefix(title), let clipped {
                    return (node.frame, clipped)
                }
                for child in node.children {
                    if let result = find(in: child, viewport: clipped) { return result }
                }
                return nil
            }
            if let (row, viewport) = find(in: snapshot, viewport: nil) {
                return (row, viewport)
            }
            return (nil, firstViewport)
        }
        // The iPad Settings sheet clips rows inside its collection view even
        // when their accessibility frames remain inside the application window.
        for attempt in 0..<16 {
            let current = context(in: try app.snapshot())
            guard let viewport = current.viewport else { break }
            if let frame = current.row, !frame.isEmpty,
               viewport.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                Thread.sleep(forTimeInterval: 0.25)
                let settled = context(in: try app.snapshot())
                guard let row = settled.row, let visible = settled.viewport,
                      abs(frame.midY - row.midY) < 1,
                      visible.contains(CGPoint(x: row.midX, y: row.midY)) else { continue }
                let origin = app.frame.origin
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: row.midX - origin.x, dy: row.midY - origin.y)).tap()
                return
            }
            let scrollDown = current.row.map { !$0.isEmpty && $0.midY < viewport.minY }
                ?? (attempt >= 8)
            let origin = app.frame.origin
            // Scroll from the list margin: a center drag can be captured by
            // a custom font slider and change its value instead of scrolling.
            func point(_ fraction: CGFloat) -> XCUICoordinate {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                    dx: viewport.minX + 8 - origin.x,
                    dy: viewport.minY + viewport.height * fraction - origin.y))
            }
            point(scrollDown ? 0.25 : 0.75).press(forDuration: 0.05,
                thenDragTo: point(scrollDown ? 0.75 : 0.25),
                withVelocity: .slow, thenHoldForDuration: 0)
        }
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Missing settings row: \(title)"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTFail("Settings row is not visible: \(title)")
    }

    /// Menu items and freshly scrolled rows exist before they accept taps, and a
    /// tap during that animation is dropped. Wait for hittability, then tap.
    @MainActor
    private func tapWhenHittable(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        guard XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed else { return false }
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
    }

    /// SwiftUI exposes both a labelled row and a nested UISwitch. Target the
    /// native control, not an estimated point near the edge of the whole row.
    @MainActor
    private func flipSwitch(_ toggle: XCUIElement) -> String? {
        let original = toggle.value as? String
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        // Only the switch flips a Toggle; a tap at the row's centre lands on its label.
        // Use the nested native switch when it is exposed at control size, otherwise
        // the trailing edge of the row, where the switch is drawn.
        let knob = toggle.switches.firstMatch
        if knob.exists, !knob.frame.isEmpty, knob.frame.width < toggle.frame.width / 2 {
            knob.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", original == "1" ? "0" : "1"), object: toggle)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 5), .completed,
                       "The notification switch changes after one tap")
        return toggle.value as? String
    }

    /// iOS can expose a visible native menu item with a {-1, -1} activation
    /// point. Use its settled, fully onscreen frame; callers verify navigation.
    @MainActor
    private func tapMenuItem(_ item: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        // Back-to-back snapshots can match mid-animation; require the same onscreen
        // frame across successive polls before tapping.
        var previous: CGRect?
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let frame = try? item.snapshot().frame, !frame.isEmpty,
                  app.frame.contains(frame) else { previous = nil; return false }
            defer { previous = frame }
            return previous == frame
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [settled], timeout: 5), .completed)
        let frame = try item.snapshot().frame
        let origin = app.frame.origin
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - origin.x, dy: frame.midY - origin.y)).tap()
    }

    @MainActor
    private func useLocalSkillCatalog(in app: XCUIApplication) throws {
        // ZIP containing SKILL.md with name: uitest-web-search. The application
        // still decodes the catalog, checks SHA-256, and imports the real ZIP.
        let archive = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAAAAAAIVBs8Uf3cAAAAHAAAAAIAAAAU0tJTEwubWQtLS0KbmFtZTogdWl0ZXN0LXdlYi1zZWFyY2gKZGVzY3JpcHRpb246IExvY2FsIGNhdGFsb2cgVUkgdGVzdCBmaXh0dXJlCi0tLQoKVXNlIHRoaXMgZml4dHVyZSBvbmx5IGZvciBVSSB0ZXN0cy4KUEsBAhQDFAAAAAAAAAAhUGzxR/dwAAAAcAAAAAgAAAAAAAAAAAAAAIABAAAAAFNLSUxMLm1kUEsFBgAAAAABAAEANgAAAJYAAAAAAA=="))
        let hash = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        let catalog: [String: Any] = ["skills": [
            ["id": "uitest-android", "name": "Android", "description": "Android fixture",
             "compatibility": "", "sha256": hash],
            ["id": "uitest-web-search", "name": "Web search", "description": "Search fixture",
             "compatibility": "", "sha256": hash]
        ]]
        app.launchArguments.append("--uitest-skill-catalog")
        app.launchEnvironment["UITEST_SKILL_CATALOG_JSON"] = String(decoding: try JSONSerialization.data(withJSONObject: catalog), as: UTF8.self)
        app.launchEnvironment["UITEST_SKILL_ARCHIVE_BASE64"] = archive.base64EncodedString()
    }

    @MainActor
    func testHistorySurvivesNavigationAndDeleteConfirmation() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                                "-cloudSync.v2.enabled", "NO", "--uitest-history"]
        app.launch()
        XCTAssertTrue(app.buttons["Open history"].waitForExistence(timeout: 30))
        app.buttons["Open history"].tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "History conversation "))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        let search = app.textFields["Search history"]
        search.tap()
        search.typeText("History test")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<2 {
            XCTAssertTrue(tapWhenHittable(rows.firstMatch))
            let back = app.backButton
            XCTAssertTrue(back.waitForExistence(timeout: 10))
            back.tap()
            XCTAssertTrue(app.buttons["Close history"].waitForExistence(timeout: 5))
            XCTAssertEqual(search.value as? String, "History test")
        }
        let row = app.buttons[rows.firstMatch.identifier]
        let originalFrame = row.frame
        row.press(forDuration: 0.7)
        XCTAssertTrue(app.buttons["Move"].waitForExistence(timeout: 5))
        XCTAssertTrue(row.isSelected)
        XCTAssertEqual(row.frame.height, originalFrame.height, accuracy: 1, "Long press keeps row geometry stable")
        XCTAssertEqual(row.frame.minY, originalFrame.minY, accuracy: 1, "Selection controls do not shift the list")
        let selected = XCTAttachment(screenshot: app.screenshot())
        selected.name = "History selection"
        selected.lifetime = .keepAlways
        add(selected)
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Delete chat?"].waitForExistence(timeout: 5))
        let confirmation = XCTAttachment(screenshot: app.screenshot())
        confirmation.name = "Delete above history"
        confirmation.lifetime = .keepAlways
        add(confirmation)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Close history"].waitForExistence(timeout: 5))
        XCTAssertTrue(row.isSelected, "Cancel preserves selection")
        app.buttons["Done"].tap()
        XCTAssertEqual(search.value as? String, "History test", "Done must not trigger Clear search")

        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Delete chat?"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Close history"].waitForExistence(timeout: 5))
        XCTAssertTrue(row.exists, "Cancelling swipe deletion keeps the chat")
        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Delete chat?"].waitForExistence(timeout: 5))
        XCTAssertTrue(tapWhenHittable(app.buttons["history.delete.confirm"]))
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Close history"].exists)

        rows.element(boundBy: 0).press(forDuration: 0.7)
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["2 selected"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Delete 2 chats?"].waitForExistence(timeout: 5))
        XCTAssertTrue(tapWhenHittable(app.buttons["history.delete.confirm"]))
        XCTAssertTrue(app.staticTexts["Your history"].waitForExistence(timeout: 5))
        XCTAssertTrue(rows.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Close history"].exists)
        XCTAssertEqual(search.value as? String, "History test")
    }

    @MainActor
    func testHistoryPullFromListClosesAndCanReopen() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        let open = app.buttons["Open history"]
        XCTAssertTrue(open.waitForExistence(timeout: 30))
        open.tap()
        let title = app.staticTexts["Your history"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        // Begin inside the list, well below the drawer's dedicated handle.
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 280)))
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Close history"].exists)
    }

    @MainActor
    func testHomeInputsOpenDirectlyAndCameraCanBeCancelled() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        addUIInterruptionMonitor(withDescription: "Camera access") { alert in
            if alert.buttons["Allow"].exists { alert.buttons["Allow"].tap(); return true }
            if alert.buttons["OK"].exists { alert.buttons["OK"].tap(); return true }
            return false
        }
        app.launch()
        let camera = app.buttons["home.camera"]
        XCTAssertTrue(camera.waitForExistence(timeout: 30), "Home shows the camera input")
        XCTAssertTrue(app.buttons["home.browser"].exists, "Home shows the browser input")
        XCTAssertTrue(app.buttons["home.production"].exists, "Home shows Production (videos, images, terminal)")
        func selected(_ element: XCUIElement) -> Bool {
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "selected == true"), object: element)], timeout: 5) == .completed
        }
        XCTAssertTrue(tapWhenHittable(camera, timeout: 10), "Camera input accepts taps")
        let close = app.buttons["camera.close"]
        // The camera permission alert only reaches the interruption monitor on
        // the next interaction, so nudge the app once if the camera is slow.
        if !close.waitForExistence(timeout: 10) {
            app.swipeUp()
            _ = close.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(close.exists, "Camera opens")
        let translate = app.buttons["Translate"]
        XCTAssertTrue(translate.waitForExistence(timeout: 5), "Camera offers Translate")
        translate.tap()
        XCTAssertTrue(selected(translate), "Translate mode selects")
        // Review fields appear only after taking or choosing a photo.
        XCTAssertFalse(app.textFields["camera.translationLanguage"].exists, "No review fields before a photo")
        let measure = app.buttons["Measure"]
        measure.tap()
        XCTAssertTrue(selected(measure), "Measure mode selects")
        XCTAssertTrue(app.buttons["Choose a photo"].waitForExistence(timeout: 5), "Camera offers Choose a photo")
        XCTAssertTrue(app.buttons["Take photo"].exists, "Camera offers Take photo")
        XCTAssertFalse(app.buttons["camera.usePhoto"].exists, "No Use photo before a photo")
        close.tap()
        XCTAssertTrue(camera.waitForExistence(timeout: 5), "Camera closes back to Home")
        XCTAssertTrue(tapWhenHittable(app.buttons["home.browser"], timeout: 10), "Browser input accepts taps")
        XCTAssertTrue(app.textFields["browser.address"].waitForExistence(timeout: 10), "Browser opens")
        if ["", "Enter a website"].contains(app.textFields["browser.address"].value as? String ?? "") {
            // A blank tab has no welcome card; the address bar is the call to action.
            XCTAssertTrue(app.textFields["browser.address"].isHittable, "An empty browser offers a next action")
            XCTAssertFalse(app.buttons["Ask about this page"].exists, "Page actions wait for a page")
        }
        app.buttons["Close browser"].tap()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 5), "Browser closes back to Home")
        XCTAssertTrue(tapWhenHittable(production, timeout: 10), "Production accepts taps")
        let kind = app.descendants(matching: .any).matching(identifier: "production.kind").firstMatch.buttons["Terminal"]
        XCTAssertTrue(kind.waitForExistence(timeout: 10), "Production shows its Terminal segment"); kind.tap()
        // The first run creates Terminal. Subsequent runs can open the same saved terminal.
        let existing = app.buttons["production.terminal.Terminal"]
        let terminal = existing.waitForExistence(timeout: 2) ? existing : app.buttons["production.terminal"]
        XCTAssertTrue(tapWhenHittable(terminal, timeout: 10), "The Terminal row accepts taps")
        XCTAssertTrue(app.navigationBars["Terminal"].waitForExistence(timeout: 15), "Terminal opens")
    }

    @MainActor
    func testWidgetAndChatMicShareCompactVoiceComposer() throws {
        let app = XCUIApplication()
        // The voice widget's link carries the App Group key; a made-up one stands in for it here.
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                                "-widget.linkKey", "uitest-made-up-widget-link-key-0123456789"]
        addUIInterruptionMonitor(withDescription: "Voice permissions") { alert in
            for title in ["Allow", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        app.launch()
        app.open(try XCTUnwrap(URL(string: "senko://action/voice_chat?key=uitest-made-up-widget-link-key-0123456789")))
        let capture = app.buttons["chat.voice.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.buttons["Voice settings"].exists)
        let widget = XCTAttachment(screenshot: app.screenshot())
        widget.name = "Compact voice from widget"
        widget.lifetime = .keepAlways
        add(widget)
        app.buttons["Switch to text input"].tap()
        XCTAssertFalse(capture.exists)
        let draft = app.textViews.firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        draft.typeText("Keep this draft")
        app.buttons["Voice input"].tap()
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Keep this draft"].exists)
        app.buttons["Voice settings"].tap()
        XCTAssertTrue(app.switches["Conversation mode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Recognition language"].exists)
    }

    @MainActor
    func testHomeTaskPickerReplacesShortcutAndPreparesDraft() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        let explore = app.buttons["Explore tasks"]
        XCTAssertTrue(explore.waitForExistence(timeout: 30))
        explore.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        for title in ["Add an event", "Find a contact", "Set a reminder", "Find my location", "Check the weather", "Validate JSON"] {
            search.tap()
            search.typeText(title)
            let remove = app.buttons["Remove \(title) from Home"]
            if remove.exists { remove.tap() }
            search.buttons["Clear text"].tap()
        }
        for title in ["Add an event", "Set a reminder", "Find my location", "Check the weather"] {
            search.tap()
            search.typeText(title)
            app.buttons["Add \(title) to Home"].tap()
            search.buttons["Clear text"].tap()
        }
        search.tap()
        search.typeText("JSON")
        let add = app.buttons["Add Validate JSON to Home"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.buttons["Add an event"].waitForExistence(timeout: 5))
        try XCTUnwrap(app.buttons.matching(identifier: "Add an event").allElementsBoundByIndex.last).tap()
        XCTAssertTrue(app.buttons["Remove Validate JSON from Home"].waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Task picker searched and pinned"
        capture.lifetime = .keepAlways
        self.add(capture)
        app.buttons["Use now"].tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue((app.textViews.firstMatch.value as? String ?? "").contains("JSON"))
    }

    @MainActor
    func testHomeBrowserAddressAndTabs() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(tapWhenHittable(app.buttons["home.browser"], timeout: 30))
        let address = app.textFields["browser.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let before = XCTAttachment(screenshot: app.screenshot())
        before.name = "Browser from Home"
        before.lifetime = .keepAlways
        add(before)
        XCTAssertTrue(app.buttons["browser.askSenko"].exists)
        address.tap()
        address.typeText("example.com")
        XCTAssertTrue(app.buttons["Clear address"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["browser.suggestion.ask"].waitForExistence(timeout: 5))
        let suggestions = XCTAttachment(screenshot: app.screenshot())
        suggestions.name = "Browser suggestions"
        suggestions.lifetime = .keepAlways
        add(suggestions)
        app.buttons["Clear address"].tap()
        XCTAssertEqual(address.value as? String, "Search or enter address")
        app.buttons["Dismiss keyboard"].tap()
        app.buttons["browser.tabs"].tap()
        XCTAssertTrue(app.buttons["New tab"].waitForExistence(timeout: 5))
        app.buttons["New tab"].tap()
        XCTAssertTrue(app.buttons["2 open tabs"].waitForExistence(timeout: 5))
        app.buttons["browser.tabs"].tap()
        let closeButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "browser.closeTab."))
        XCTAssertTrue(closeButtons.firstMatch.waitForExistence(timeout: 5))
        let tabs = XCTAttachment(screenshot: app.screenshot())
        tabs.name = "Browser tabs from Home"
        tabs.lifetime = .keepAlways
        add(tabs)
        closeButtons.allElementsBoundByIndex.last?.tap()
        app.navigationBars["Tabs"].buttons["Close"].tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        app.buttons["browser.menu"].tap()
        XCTAssertTrue(app.buttons["Bookmarks"].waitForExistence(timeout: 5))
        let menu = XCTAttachment(screenshot: app.screenshot())
        menu.name = "Browser menu"
        menu.lifetime = .keepAlways
        add(menu)
        app.buttons["browser.settings"].tap()
        XCTAssertTrue(app.navigationBars["Browser settings"].waitForExistence(timeout: 5))
        for title in ["Browser identity", "Page size", "Website data"] {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            app.backButton.tap()
            XCTAssertTrue(app.navigationBars["Browser settings"].waitForExistence(timeout: 5))
        }
        app.buttons["Close"].tap()
        XCTAssertTrue(tapWhenHittable(app.buttons["Close browser"], timeout: 5))
        XCTAssertTrue(app.buttons["home.browser"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testComputerBrowserAndTerminalControls() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Start task"].waitForExistence(timeout: 30))
        app.buttons["Start task"].tap()
        XCTAssertTrue(app.buttons["More options"].waitForExistence(timeout: 10))
        app.buttons["More options"].tap()
        XCTAssertTrue(app.navigationBars["Chat options"].waitForExistence(timeout: 5))
        let options = XCTAttachment(screenshot: app.screenshot())
        options.name = "Chat options sheet"
        options.lifetime = .keepAlways
        add(options)
        app.buttons["Browser"].tap()
        XCTAssertTrue(app.textFields["browser.address"].waitForExistence(timeout: 10))
        app.buttons["browser.tabs"].tap()
        XCTAssertTrue(app.buttons["New tab"].waitForExistence(timeout: 5))
        app.buttons["New tab"].tap()
        XCTAssertTrue(app.buttons["browser.tabs"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["browser.tabs"].isEnabled, "Manual tabs must not lock controls as agent-owned")
        app.buttons["browser.tabs"].tap()
        let closeButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "browser.closeTab."))
        XCTAssertTrue(closeButtons.firstMatch.waitForExistence(timeout: 5))
        let closeTab = app.buttons[try XCTUnwrap(closeButtons.allElementsBoundByIndex.last).identifier]
        let browser = XCTAttachment(screenshot: app.screenshot())
        browser.name = "Browser tabs"
        browser.lifetime = .keepAlways
        add(browser)
        closeTab.tap()
        XCTAssertFalse(closeTab.exists)
        app.navigationBars["Tabs"].buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Tabs"].waitForNonExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.buttons["More options"].tap()
        app.buttons["Terminal"].tap()
        XCTAssertTrue(app.navigationBars["Terminal"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Terminal options"].exists)
        let terminal = XCTAttachment(screenshot: app.screenshot())
        terminal.name = "Terminal keyboard controls"
        terminal.lifetime = .keepAlways
        add(terminal)
        app.buttons["Terminal options"].tap()
        XCTAssertTrue(app.buttons["Browse files"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Clear screen"].exists)
    }

    @MainActor
    func testCustomProviderSetupUsesProgressiveDisclosure() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        let ready = NSPredicate(format: "hittable == true")
        expectation(for: ready, evaluatedWith: settings)
        waitForExpectations(timeout: 20)
        settings.tap()
        let connection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "AI connection")).firstMatch
        XCTAssertTrue(connection.waitForExistence(timeout: 10))
        connection.tap()
        let custom = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Custom providers")).firstMatch
        for _ in 0..<4 where !custom.isHittable { app.swipeUp() }
        XCTAssertTrue(custom.isHittable)
        custom.tap()
        XCTAssertTrue(app.navigationBars["Custom providers"].waitForExistence(timeout: 5))
        if app.buttons["Add provider"].exists {
            app.buttons["Add provider"].firstMatch.tap()
        } else {
            app.navigationBars.buttons.element(boundBy: app.navigationBars.buttons.count - 1).tap()
            app.buttons["Add Provider"].tap()
        }
        let openAI = app.buttons.matching(NSPredicate(format: "label == %@", "OpenAI, OpenAI and compatible services")).firstMatch
        XCTAssertTrue(openAI.waitForExistence(timeout: 5))
        openAI.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Use an API key")).firstMatch.tap()
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["https://api.openai.com"].exists)
        let options = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Connection options")).firstMatch
        options.tap()
        let serverAddress = app.textFields["https://api.openai.com"]
        for _ in 0..<4 where !serverAddress.exists { app.swipeUp() }
        XCTAssertTrue(serverAddress.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Custom provider connection options"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Custom providers"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAIConnectionLeadsWithSenkoAndKeepsCustomProvidersReachable() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "AI connection")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["AI connection"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Recommended"].exists)
        XCTAssertFalse(app.buttons["Model groups"].exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Senko AI connection"
        capture.lifetime = .keepAlways
        add(capture)
        let custom = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Custom providers")).firstMatch
        for _ in 0..<3 where !custom.isHittable { app.swipeUp() }
        XCTAssertTrue(custom.isHittable)
        custom.tap()
        XCTAssertTrue(app.navigationBars["Custom providers"].waitForExistence(timeout: 5))
        app.backButton.tap()
        XCTAssertTrue(app.navigationBars["AI connection"].waitForExistence(timeout: 5))
        app.backButton.tap()
        let advanced = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Advanced")).firstMatch
        for _ in 0..<5 where !advanced.isHittable { app.swipeUp() }
        advanced.tap()
        let groups = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Model groups")).firstMatch
        for _ in 0..<5 where !groups.isHittable { app.swipeUp() }
        XCTAssertTrue(groups.isHittable)
        XCTAssertFalse(app.buttons["Providers"].exists)
        XCTAssertFalse(app.buttons["Custom providers"].exists)
    }

    @MainActor
    func testNativeSkillCatalogSearchAndFileImport() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        try useLocalSkillCatalog(in: app)
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        try tapSettingsRow("Advanced", in: app)
        try tapSettingsRow("Skills", in: app)
        let browseSkills = app.buttons["Browse skills"]
        let catalogDone = app.descendants(matching: .any).matching(identifier: "skills.catalogDone").firstMatch
        app.buttons["Add skill"].tap()
        try tapMenuItem(browseSkills, in: app)
        // A tap during the menu's presentation can be dropped, leaving the menu open.
        // Retry only then: if the menu closed without opening the catalog, that is a bug.
        if !catalogDone.waitForExistence(timeout: 10), browseSkills.exists {
            try tapMenuItem(browseSkills, in: app)
        }
        XCTAssertTrue(catalogDone.waitForExistence(timeout: 10), "Catalog opens from the Add skill menu")
        // Identifiers, not labels: row labels combine every child's accessibility text.
        func catalogElement(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "skills.catalog.\(id)").firstMatch
        }
        XCTAssertTrue(catalogElement("uitest-android").waitForExistence(timeout: 10), "Fixture catalog loads")
        let search = app.searchFields.element(boundBy: app.searchFields.count - 1)
        XCTAssertTrue(search.waitForExistence(timeout: 5), "Catalog has a search field")
        search.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Catalog search must have keyboard focus")
        search.typeText("web search")
        let result = catalogElement("uitest-web-search")
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Search finds the Web search fixture")
        result.tap()
        XCTAssertTrue(app.navigationBars["Web search"].waitForExistence(timeout: 5), "Skill detail opens")
        let action = app.descendants(matching: .any).matching(identifier: "skills.install").firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), "Skill detail offers install")
        action.tap()
        XCTAssertTrue(app.alerts["Skill installed"].waitForExistence(timeout: 40), "Fixture skill installs")
        app.alerts.buttons["Done"].tap()
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Native skill catalog"
        capture.lifetime = .keepAlways
        add(capture)
        if app.buttons["close"].exists { app.buttons["close"].tap() }
        else if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5), "Catalog returns after install")
        app.buttons["Done"].tap()
        app.buttons["Add skill"].tap()
        let importFile = app.buttons["Import skill"]
        XCTAssertTrue(importFile.waitForExistence(timeout: 5), "Add skill menu offers skill import")
        try tapMenuItem(importFile, in: app)
        XCTAssertTrue(app.buttons["Choose File…"].waitForExistence(timeout: 5), "File import sheet opens")
        XCTAssertEqual(app.segmentedControls.buttons["File"].isSelected, true)
        app.buttons["Cancel"].tap()
    }

    @MainActor
    func testIdentityToneChangesCanBeReviewedAndDiscarded() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        let advanced = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Advanced")).firstMatch
        for _ in 0..<5 where !advanced.isHittable { app.swipeUp() }
        advanced.tap()
        let identity = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Assistant identity")).firstMatch
        for _ in 0..<5 where !identity.isHittable { app.swipeUp() }
        identity.tap()
        XCTAssertTrue(app.navigationBars["Assistant identity"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Change icon"].exists)
        XCTAssertEqual(app.keyboards.count, 0)
        let tone = app.descendants(matching: .any).matching(identifier: "identity.tone").firstMatch
        let original = tone.value as? String
        let choice = original == "Direct and brief" ? "Warm" : "Direct"
        let expected = choice == "Warm" ? "Warm and clear" : "Direct and brief"
        app.buttons[choice].tap()
        XCTAssertEqual(tone.value as? String, expected)
        XCTAssertTrue(app.buttons["Save"].isEnabled)
        app.buttons["Back"].tap()
        app.buttons["Keep editing"].tap()
        XCTAssertEqual(tone.value as? String, expected)
        app.buttons["Back"].tap()
        app.buttons["Discard changes"].tap()
        XCTAssertTrue(app.navigationBars["Advanced settings"].waitForExistence(timeout: 5))
        identity.tap()
        XCTAssertEqual(tone.value as? String, original)
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Assistant identity"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testAdvancedDestinationsAndEditorsRemainReachable() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        let advanced = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Advanced")).firstMatch
        for _ in 0..<5 where !advanced.isHittable { app.swipeUp() }
        advanced.tap()
        XCTAssertTrue(app.navigationBars["Advanced settings"].waitForExistence(timeout: 5))
        let destinations = [ "Alarms", "Device environment", "Browser settings", "Model groups", "Skills", "Assistant identity", "Memory", "Connected services", "Environment variables", "Storage", "Shared folders", "External folders", "iCloud sync", "Logs"]
        for title in destinations {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            for _ in 0..<6 where !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.isHittable, "Missing Advanced destination: \(title)")
            row.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8), "Incorrect destination title: \(title)")
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = "Advanced - \(title)"
            capture.lifetime = .keepAlways
            add(capture)
            if title == "Environment variables" {
                app.buttons["Add variable"].tap()
                XCTAssertTrue(app.navigationBars["Add variable"].waitForExistence(timeout: 5))
                XCTAssertFalse(app.buttons["Add"].isEnabled)
                app.buttons["Cancel"].tap()
            }
            app.backButton.tap()
        }
    }

    @MainActor
    func testBackupOffersNativeStorageWithoutServerOrEncryptionSetup() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        let backup = app.buttons["Backup & restore"]
        for _ in 0..<4 where !backup.isHittable { app.swipeUp() }
        backup.tap()
        XCTAssertTrue(app.navigationBars["Backup & Restore"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "iCloud Drive").firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(identifier: "File").firstMatch.exists)
        XCTAssertFalse(app.switches["Encrypt Backup"].exists)
        XCTAssertFalse(app.buttons["Add Server"].exists)
        app.segmentedControls.buttons["Restore"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "iCloud Drive").firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(identifier: "File").firstMatch.exists)
        XCTAssertFalse(app.buttons["Browse Other Servers…"].exists)
    }

    @MainActor
    func testBackgroundKeepsNotificationChoiceAndSpeechControls() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        let background = app.buttons["Background activity"]
        for _ in 0..<3 where !background.isHittable { app.swipeUp() }
        background.tap()
        XCTAssertTrue(app.navigationBars["Background activity"].waitForExistence(timeout: 5))
        // During push/pop transitions the outgoing screen's switch can still be in
        // the hierarchy; always act on the one that is actually on screen.
        func notificationsSwitch() -> XCUIElement {
            let matches = app.switches.matching(identifier: "background.taskNotifications")
            for _ in 0..<3 {
                if let visible = matches.allElementsBoundByIndex.first(where: { $0.isHittable }) { return visible }
                app.swipeUp()
            }
            return matches.firstMatch
        }
        var notifications = notificationsSwitch()
        let original = notifications.value as? String
        XCTAssertNotNil(original)
        let updated = flipSwitch(notifications)
        XCTAssertEqual(updated, original == "1" ? "0" : "1", "Task notifications toggles")
        app.backButton.tap()
        if !tapWhenHittable(background) { background.tap() }
        XCTAssertTrue(app.navigationBars["Background activity"].waitForExistence(timeout: 5))
        notifications = notificationsSwitch()
        XCTAssertEqual(notifications.value as? String, updated, "Choice persists after reopening")
        XCTAssertEqual(flipSwitch(notifications), original, "Task notifications toggles back")
        let device = app.buttons["background.deviceNotifications"]
        for _ in 0..<3 where !device.isHittable { app.swipeUp() }
        XCTAssertTrue(device.exists)
        let speech = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Speech playback")).firstMatch
        for _ in 0..<4 where !speech.isHittable { app.swipeUp() }
        speech.tap()
        XCTAssertTrue(app.navigationBars["Speech playback"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.sliders.count >= 3)
    }

    @MainActor
    func testPermissionsExplainsAndPersistsAccessRules() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        let permissions = app.buttons["Permissions"]
        for _ in 0..<3 where !permissions.isHittable { app.swipeUp() }
        permissions.tap()
        XCTAssertTrue(app.navigationBars["Permissions"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Set All Bypass"].exists)
        let calendar = app.buttons["permission.rule.apple-calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
        calendar.tap()
        let original = (0...2).first { app.buttons["permission.choice.\($0)"].isSelected }
        XCTAssertNotNil(original)
        app.buttons["permission.choice.2"].tap()
        XCTAssertTrue(app.buttons["permission.choice.2"].isSelected)
        app.backButton.tap()
        calendar.tap()
        XCTAssertTrue(app.buttons["permission.choice.2"].isSelected)
        if let original { app.buttons["permission.choice.\(original)"].tap() }
    }

    @MainActor
    func testAppearanceThemePersistsThroughRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        func open() throws {
            app.launch()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
            app.buttons["Settings"].tap()
            try tapSettingsRow("Appearance", in: app)
            XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 5))
        }
        // Native XCTest leaves the picker label empty; System uniquely scopes
        // this segmented control without colliding with the icon choices.
        func picker() -> XCUIElement {
            let matches = app.segmentedControls.containing(.button, identifier: "System")
            XCTAssertEqual(matches.count, 1)
            return matches.firstMatch
        }
        try open()
        for label in ["System", "Light", "Dark"] {
            XCTAssertTrue(picker().buttons[label].waitForExistence(timeout: 5))
            picker().buttons[label].tap()
            XCTAssertTrue(picker().buttons[label].isSelected)
        }
        app.terminate()
        try open()
        XCTAssertTrue(picker().buttons["Dark"].isSelected)
        picker().buttons["System"].tap()
        XCTAssertTrue(picker().buttons["System"].isSelected)
        app.terminate()
    }

    @MainActor
    func testAppearanceThreeFontsPersistAndReset() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        func open() throws {
            app.launch()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
            app.buttons["Settings"].tap()
            try tapSettingsRow("Appearance", in: app)
            XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 5))
        }
        func scroll(up: Bool) {
            // The cell's left margin is outside every custom slider. A center
            // swipe can change a font instead of scrolling this native List.
            let frame = app.frame
            let navigation = app.navigationBars["Appearance"].frame
            // The Home collection remains in the hierarchy behind the sheet.
            // Only the Appearance list contains its own navigation bar's center.
            let collections = app.collectionViews.allElementsBoundByIndex.filter {
                $0.frame.contains(CGPoint(x: navigation.midX, y: navigation.midY))
            }
            XCTAssertEqual(collections.count, 1)
            guard let collection = collections.first else { return }
            let viewport = collection.frame.intersection(frame)
            let top = max(viewport.minY, navigation.maxY) + 70
            let bottom = viewport.maxY - 70
            let cells = collection.cells.allElementsBoundByIndex.filter { $0.frame.midY > top && $0.frame.midY < bottom }
            let x = (cells.map { $0.frame.minX }.min() ?? viewport.minX + 16) + 8
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: x - frame.minX, dy: (up ? bottom : top) - frame.minY))
            let end = origin.withOffset(CGVector(dx: x - frame.minX, dy: (up ? top : bottom) - frame.minY))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
        func reach(_ element: XCUIElement, description: String) throws -> XCUIElement {
            for attempt in 0..<16 {
                if element.exists, element.isHittable {
                    let frame = element.frame
                    Thread.sleep(forTimeInterval: 0.2)
                    if element.exists, element.isHittable,
                       abs(element.frame.midY - frame.midY) < 1 { return element }
                }
                if element.exists, element.frame.midY < app.navigationBars.firstMatch.frame.maxY {
                    scroll(up: false)
                } else if !element.exists, attempt >= 8 {
                    scroll(up: false)
                } else {
                    scroll(up: true)
                }
            }
            XCTFail("Missing appearance control: \(description)")
            throw NSError(domain: "AppearanceControls", code: 1)
        }
        func font(_ label: String, _ value: String) throws -> XCUIElement {
            try reach(app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@ AND value == %@", label, value)).firstMatch,
                description: "\(label), \(value)")
        }
        try open()
        if app.buttons["Reset to Defaults"].exists {
            try reach(app.buttons["Reset to Defaults"], description: "Reset to Defaults").tap()
        }
        for label in ["Chat Input", "Message Text", "App text"] {
            let slider = try font(label, "Default")
            slider.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
            XCTAssertTrue(try font(label, "Medium").isHittable)
        }
        app.terminate()
        try open()
        for label in ["Chat Input", "Message Text", "App text"] {
            XCTAssertTrue(try font(label, "Medium").isHittable)
        }
        try reach(app.buttons["Reset to Defaults"], description: "Reset to Defaults").tap()
        for label in ["Chat Input", "Message Text", "App text"] {
            XCTAssertTrue(try font(label, "Default").isHittable)
        }
        XCTAssertFalse(app.buttons["Reset to Defaults"].exists)
        app.terminate()
    }

    @MainActor
    func testAppearanceKeepsLanguageAndChatPreferencesReachable() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        try tapSettingsRow("Appearance", in: app)
        XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Light (Legacy)"].exists)
        XCTAssertFalse(app.staticTexts["Dark (Legacy)"].exists)
        try tapSettingsRow("Language", in: app)
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["English"].exists)
        app.backButton.tap()
        XCTAssertFalse(app.buttons["Chat preferences"].exists)
        app.backButton.tap()
        try tapSettingsRow("Chat preferences", in: app)
        XCTAssertTrue(app.navigationBars["Chat preferences"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Auto-Grouping"].exists)
    }

    @MainActor
    func testIPadOpensIndependentChatWindows() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Multiple windows require iPadOS")
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Start task"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Start task"].firstMatch.tap()
        let firstComposer = app.textViews.firstMatch
        XCTAssertTrue(firstComposer.waitForExistence(timeout: 10))
        firstComposer.tap()
        firstComposer.typeText("First window draft")
        app.buttons["More options"].firstMatch.tap()
        let newWindow = app.buttons["New chat window"]
        XCTAssertTrue(newWindow.waitForExistence(timeout: 5))
        newWindow.tap()
        let emptyComposer = app.textViews.matching(NSPredicate(format: "NOT (value CONTAINS %@)", "First window draft")).firstMatch
        XCTAssertTrue(emptyComposer.waitForExistence(timeout: 15))
        emptyComposer.tap()
        emptyComposer.typeText("Second window draft")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Second window draft")).firstMatch.exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Independent iPad chat window"
        capture.lifetime = .keepAlways
        add(capture)
        let firstDraft = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "First window draft"))
        XCTAssertEqual(firstDraft.count, 1, "The first window must retain its draft")
        app.buttons["More options"].firstMatch.tap()
        XCTAssertTrue(app.buttons["New chat"].waitForExistence(timeout: 5))
        app.buttons["New chat"].tap()
        let secondDraft = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "Second window draft"))
        expectation(for: NSPredicate { _, _ in secondDraft.count == 0 }, evaluatedWith: app)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(firstDraft.count, 1, "New chat must affect only the focused window")
    }

    @MainActor
    func testIPadComposerSurvivesRotationAndOptionsRemainReachable() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Start task"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.textViews.count, 0)
        XCTAssertEqual(app.keyboards.count, 0)
        app.buttons["Start task"].tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.textViews.count, 1)
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText("iPad rotation draft")
        if app.buttons["Continue"].exists { app.buttons["Continue"].tap() }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let landscape = orientation == .landscapeLeft
            let rotated = NSPredicate { _, _ in
                landscape ? app.frame.width > app.frame.height : app.frame.height > app.frame.width
            }
            expectation(for: rotated, evaluatedWith: app)
            waitForExpectations(timeout: 10)
            let draft = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", "iPad rotation draft")).firstMatch
            XCTAssertTrue(draft.waitForExistence(timeout: 10))
            XCTAssertEqual(app.textViews.count, 1)
            XCTAssertTrue(draft.isHittable)
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = orientation == .portrait ? "iPad portrait composer" : "iPad landscape composer"
            capture.lifetime = .keepAlways
            add(capture)
        }
        app.buttons["More options"].tap()
        XCTAssertTrue(app.navigationBars["Chat options"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Browser"].isHittable)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "iPad chat options"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testHomeToolGridAndCompactPlanLink() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL",
                               "-fontSettings.appBaseScale", "0", "-senkoSubscriptionBannerDismissedV1", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["home.camera"].waitForExistence(timeout: 30))
        let tools = ["camera", "browser", "files", "voice", "office", "production"].map {
            app.buttons["home.\($0)"].frame
        }
        for frame in tools {
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 48)
        }
        for column in 0..<3 {
            XCTAssertEqual(tools[column].midX, tools[column + 3].midX, accuracy: 1)
            XCTAssertLessThanOrEqual(tools[column].maxY, tools[column + 3].minY)
        }
        for row in [0, 3] {
            XCTAssertLessThanOrEqual(tools[row].maxX, tools[row + 1].minX)
            XCTAssertLessThanOrEqual(tools[row + 1].maxX, tools[row + 2].minX)
        }

        let plans = app.buttons["Find your plan"]
        let dismiss = app.buttons["Dismiss subscription invitation"]
        for _ in 0..<5 where !plans.isHittable { app.swipeUp() }
        XCTAssertTrue(plans.isHittable)
        XCTAssertTrue(dismiss.isHittable)
        XCTAssertFalse(plans.frame.intersects(dismiss.frame))
        plans.tap()
        XCTAssertTrue(app.staticTexts["Senko plans"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testHomeOpensOneChatComposerBeforeTyping() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        let start = app.buttons["Start task"]
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        XCTAssertEqual(app.textViews.count, 0)
        XCTAssertEqual(app.keyboards.count, 0)
        start.tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.textViews.count, 1)
        app.textViews.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let send = app.buttons["chat.composer.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.isEnabled)
        let initialSize = send.frame.size
        app.textViews.firstMatch.typeText("Test draft")
        XCTAssertTrue((app.textViews.firstMatch.value as? String)?.contains("Test draft") == true)
        XCTAssertTrue(send.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "chat.composer.send").count, 1)
        XCTAssertEqual(send.frame.size, initialSize)
        XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
    }

    @MainActor
    func testEverydayNavigationKeepsAdvancedControlsReachable() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["More tools"].exists)
        XCTAssertTrue(app.buttons["Set a reminder"].exists)
        app.buttons["Open history"].tap()
        XCTAssertTrue(app.staticTexts["Your history"].waitForExistence(timeout: 5))
        app.buttons["Close history"].tap()
        XCTAssertTrue(app.buttons["Start task"].waitForExistence(timeout: 5))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let advanced = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Advanced")).firstMatch
        for _ in 0..<5 where !advanced.isHittable { app.swipeUp() }
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        advanced.tap()
        XCTAssertTrue(app.navigationBars["Advanced settings"].waitForExistence(timeout: 5))
        app.buttons["Back"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let about = app.buttons["About Senko"]
        for _ in 0..<5 where !about.isHittable { app.swipeUp() }
        about.tap()
        XCTAssertTrue(app.navigationBars["About Senko"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Links"].exists)
        app.backButton.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Start task"].waitForExistence(timeout: 5))
    }
    @MainActor
    func testExploreStaysBesideAWrappedShortcut() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                               "-homeTaskPinsV1", "document", "-fontSettings.appBaseScale", "0",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let explore = app.buttons["Explore tasks"]
        let shortcut = app.buttons["Summarize a document"]
        XCTAssertTrue(explore.waitForExistence(timeout: 30))
        XCTAssertTrue(shortcut.exists)
        let pin = shortcut.frame
        let plus = explore.frame
        XCTAssertGreaterThan(pin.height, plus.height)
        XCTAssertGreaterThanOrEqual(plus.width, 48)
        XCTAssertGreaterThanOrEqual(plus.height, 48)
        XCTAssertLessThanOrEqual(pin.maxX, plus.minX)
        XCTAssertEqual(pin.midY, plus.midY, accuracy: 1)
    }

    @MainActor
    func testStarterOpensAnEditableDraftWithoutSending() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launchArguments += ["-homeTaskPinsV1", "event,reminder"]
        app.launch()
        let start = app.buttons["Start task"]
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        guard start.isEnabled else { throw XCTSkip("Draft navigation requires configured AI access.") }
        app.buttons["Add an event"].tap()
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 10))
        let prompt = "Add an event to my calendar. Ask me for the title, date, time, and time zone before creating it."
        let composer = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", prompt)).firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Change model"].exists)
        XCTAssertFalse(app.buttons["Stop"].exists)
    }

    @MainActor
    func testIntroductionFinishesAtHomeAndPermissionsRemainInSettings() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["See what unfolds"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.example.0"].exists)
        captureOnboarding("01-idea")
        app.buttons["See what unfolds"].tap()
        XCTAssertTrue(app.buttons["Keep going"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.example.2"].exists)
        captureOnboarding("02-answers")
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["See what unfolds"].waitForExistence(timeout: 5))
        app.buttons["See what unfolds"].tap()
        app.buttons["Keep going"].tap()
        XCTAssertTrue(app.staticTexts["Make it yours."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["onboarding.example.4"].exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        captureOnboarding("03-plan")
        app.buttons["Try your first idea"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["MAKE YOURSELF AT HOME"].exists)
        app.buttons["Settings"].tap()
        XCTAssertFalse(app.buttons["Welcome to Senko"].exists)
        XCTAssertFalse(app.buttons["Permission setup"].exists)
        let permissions = app.buttons["Permissions"]
        for _ in 0..<5 where !permissions.isHittable { app.swipeUp() }
        XCTAssertTrue(permissions.waitForExistence(timeout: 5))
        permissions.tap()
        XCTAssertTrue(app.navigationBars["Permissions"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func captureOnboarding(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "identity-onboarding-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testIntroductionCanBeSkippedImmediately() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 20))
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.terminate()
        // Remove the forced first-run override to verify the persisted completion flag.
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["See what unfolds"].exists)
    }

    /// Use the native launch trait, not Senko's local font slider. Compare actual
    /// text geometry so a root pinned to `.large` cannot pass this regression.
    @MainActor
    func testSystemAccessibility5ReflowsHomeAndKeepsAppearanceSettingsReachable() throws {
        let app = XCUIApplication()
        let common = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                      "-permissionWelcomeCompletedV2", "YES", "-fontSettings.appBaseScale", "0",
                      "-fontSettings.chatInputScale", "0", "-fontSettings.messageBaseScale", "0"]
        app.launchArguments = common + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        let heading = app.buttons["home.camera"].staticTexts["Camera"]
        XCTAssertTrue(heading.waitForExistence(timeout: 30))
        let defaultHeight = heading.frame.height
        app.terminate()
        app.launchArguments = common + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(heading.waitForExistence(timeout: 30))
        // SwiftUI exposes the combined icon-and-label bounds here. The icon
        // stays fixed while the text grows, so the total need not grow by 50%.
        XCTAssertGreaterThan(heading.frame.height, defaultHeight)
        let camera = app.buttons["home.camera"]
        let browser = app.buttons["home.browser"]
        XCTAssertTrue(camera.exists)
        XCTAssertTrue(browser.exists)
        XCTAssertGreaterThanOrEqual(browser.frame.minY, camera.frame.maxY,
                                    "Tools stack vertically at accessibility sizes")
        XCTAssertTrue(app.buttons["Settings"].isHittable)
        app.buttons["Settings"].tap()
        try tapSettingsRow("Appearance", in: app)
        let fontSize = app.staticTexts["Font Size"]
        for _ in 0..<12 {
            if fontSize.exists && fontSize.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(fontSize.isHittable, "Font preferences remain reachable in the sheet")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "system-accessibility5-appearance"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testIntroductionSupportsLargeText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                               "-permissionWelcomeCompletedV2", "NO",
                               "-fontSettings.appBaseScale", "3"]
        app.launch()
        for label in ["See what unfolds", "Keep going", "Try your first idea"] {
            let next = app.buttons[label]
            XCTAssertTrue(next.waitForExistence(timeout: 20))
            XCTAssertTrue(next.isHittable, "Navigation remains accessible with large text")
            captureOnboarding("large-text-" + label)
            next.tap()
        }
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testIntroductionLocalizesGermanAndJapanese() throws {
        for (locale, actions, heading) in [
            ("de", ["Entdecke die Möglichkeiten", "Weiter geht’s", "Idee ausprobieren"], "Denk es.\nMach es."),
            ("ja", ["広がる可能性を見る", "次へ進む", "アイデアを試す"], "思いついたら。\nつくろう。")
        ] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(\(locale))", "-AppleLocale", locale,
                                   "-launchScreen", "3", "-permissionWelcomeCompletedV2", "NO"]
            app.launch()
            XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 20))
            XCTAssertFalse(app.staticTexts["Think it.\nMake it."].exists)
            for (page, label) in actions.enumerated() {
                let next = app.buttons[label]
                XCTAssertTrue(next.waitForExistence(timeout: 10))
                XCTAssertTrue(next.isHittable)
                captureOnboarding("\(locale)-\(page + 1)")
                next.tap()
            }
            app.terminate()
        }
    }

    @MainActor
    func testHistoryOrganizationStaysInNewInterface() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES",
                                "-cloudSync.v2.enabled", "NO", "--uitest-history"]
        app.launch()
        XCTAssertTrue(app.buttons["Open history"].waitForExistence(timeout: 20))
        app.buttons["Open history"].tap()
        XCTAssertTrue(app.staticTexts["Your history"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Organize conversations"].exists)
        XCTAssertTrue(app.textFields["Search history"].exists)
        app.buttons["history.filters"].tap()
        app.buttons["Pinned only"].tap()
        app.buttons["Done"].tap()
        app.buttons["history.clearFilters"].tap()
        XCTAssertFalse(app.buttons["Select"].exists)
        let firstConversation = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "History conversation ")).firstMatch
        guard firstConversation.waitForExistence(timeout: 5) else {
            throw XCTSkip("History needs a saved conversation for gesture checks")
        }
        let conversation = app.buttons[firstConversation.identifier]
        conversation.swipeRight()
        let pin = app.buttons["Pin"].firstMatch
        let unpin = app.buttons["Unpin"].firstMatch
        XCTAssertTrue(pin.exists || unpin.exists)
        let wasPinned = unpin.exists
        if wasPinned { unpin.tap() } else { pin.tap() }
        conversation.swipeRight()
        if wasPinned { pin.tap() } else { unpin.tap() }
        conversation.swipeLeft()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        let swipe = XCTAttachment(screenshot: app.screenshot())
        swipe.name = "History swipe actions"
        swipe.lifetime = .keepAlways
        add(swipe)
        conversation.swipeRight()
        conversation.press(forDuration: 0.7)
        XCTAssertTrue(app.buttons["Move"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Export"].exists)
        XCTAssertTrue(app.buttons["Delete"].exists)
        let selection = XCTAttachment(screenshot: app.screenshot())
        selection.name = "History selection actions"
        selection.lifetime = .keepAlways
        add(selection)
        app.buttons["Done"].tap()
        XCTAssertFalse(app.buttons["Conversation actions"].exists)
        conversation.swipeLeft()
        let actions = app.buttons["Conversation actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        if actions.exists {
            if !actions.isHittable { app.swipeUp() }
            actions.tap()
            XCTAssertTrue(app.buttons["Move to group"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Duplicate"].exists)
            XCTAssertTrue(app.buttons["Rename chat"].exists)
            app.buttons["Rename chat"].tap()
            XCTAssertTrue(app.textFields["Session title"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.navigationBars["Rename chat"].exists)
            XCTAssertFalse(app.staticTexts["Category"].exists)
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.staticTexts["Your history"].waitForExistence(timeout: 5))
        }
    }

}

extension SenkoHomeUITests {
    @MainActor
    private func stage3App() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    private func stage3Open(_ name: String, in app: XCUIApplication) throws {
        XCTAssertTrue(tapWhenHittable(app.buttons["Settings"]))
        try tapSettingsRow(name, in: app)
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 8))
    }

    @MainActor
    private func stage3Reveal(_ query: XCUIElementQuery, in app: XCUIApplication) throws -> XCUIElement {
        for attempt in 0..<16 {
            if let element = query.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                return element
            }
            let navigation = try XCTUnwrap(
                app.navigationBars.allElementsBoundByIndex.first(where: { $0.isHittable }),
                "A visible navigation bar is required to identify the current Stage 3 settings list"
            ).frame
            let candidates = app.collectionViews.allElementsBoundByIndex.filter {
                $0.frame.contains(CGPoint(x: navigation.midX, y: navigation.midY))
            }
            XCTAssertEqual(candidates.count, 1, "Identify the current sheet list, not Home behind it")
            guard let list = candidates.first else { throw NSError(domain: "Stage3UI", code: 2) }
            let viewport = list.frame.intersection(app.frame)
            let top = max(viewport.minY, navigation.maxY) + 70
            let bottom = viewport.maxY - 70
            let cells = list.cells.allElementsBoundByIndex.filter { $0.frame.midY > top && $0.frame.midY < bottom }
            let marginX = (cells.map { $0.frame.minX }.min() ?? viewport.minX + 16) + 8
            let origin = app.coordinate(withNormalizedOffset: .zero)
            func margin(_ fraction: CGFloat) -> XCUICoordinate {
                origin.withOffset(CGVector(dx: marginX - app.frame.minX,
                                           dy: top + (bottom - top) * fraction - app.frame.minY))
            }
            // Only the list's left margin is dragged; never start on sliders.
            let downward = attempt >= 8
            margin(downward ? 0.25 : 0.75).press(forDuration: 0.05,
                thenDragTo: margin(downward ? 0.75 : 0.25),
                withVelocity: .slow, thenHoldForDuration: 0)
        }
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = "Stage 3 missing control"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("No visible control matched the recorded Stage 3 selector")
        throw NSError(domain: "Stage3UI", code: 1)
    }

    @MainActor
    private func stage3Switch(_ title: String, in app: XCUIApplication) throws -> XCUIElement {
        try stage3Reveal(app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", title)), in: app)
    }

    @MainActor
    private func stage3Set(_ title: String, to enabled: Bool, in app: XCUIApplication) throws {
        let toggle = try stage3Switch(title, in: app)
        let expected = enabled ? "1" : "0"
        if toggle.value as? String != expected { XCTAssertEqual(flipSwitch(toggle), expected) }
        XCTAssertEqual(toggle.value as? String, expected)
    }

    @MainActor
    func testStage3PermissionAllChoicesPersistAcrossRelaunch() throws {
        let app = stage3App()
        try stage3Open("Permissions", in: app)
        for level in 0...2 {
            let rule = try stage3Reveal(app.buttons.matching(identifier: "permission.rule.apple-calendar"), in: app)
            XCTAssertTrue(tapWhenHittable(rule))
            let choice = try stage3Reveal(app.buttons.matching(identifier: "permission.choice.\(level)"), in: app)
            XCTAssertTrue(tapWhenHittable(choice))
            XCTAssertTrue(choice.isSelected)
            app.terminate(); app.launch()
            XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
            try stage3Open("Permissions", in: app)
            let reopened = try stage3Reveal(app.buttons.matching(identifier: "permission.rule.apple-calendar"), in: app)
            XCTAssertTrue(tapWhenHittable(reopened))
            XCTAssertTrue(app.buttons["permission.choice.\(level)"].isSelected)
            XCTAssertTrue(tapWhenHittable(app.backButton))
        }
        // Leave a documented non-default compatibility fixture for upgrade.
        let calendar = try stage3Reveal(app.buttons.matching(identifier: "permission.rule.apple-calendar"), in: app)
        XCTAssertTrue(tapWhenHittable(calendar))
        XCTAssertTrue(tapWhenHittable(app.buttons["permission.choice.1"]))
        XCTAssertTrue(app.buttons["permission.choice.1"].isSelected)
    }

    @MainActor
    func testStage3ConsentPersistsAndClearCancelDoesNotClaimSuccess() throws {
        let app = stage3App()
        try stage3Open("Permissions", in: app)
        try stage3Set("Learn from voice corrections", to: false, in: app)
        try stage3Set("Learn from voice corrections", to: true, in: app)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        try stage3Open("Permissions", in: app)
        XCTAssertEqual(try stage3Switch("Learn from voice corrections", in: app).value as? String, "1")
        let clear = try stage3Reveal(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Clear saved corrections")), in: app)
        XCTAssertTrue(tapWhenHittable(clear))
        XCTAssertTrue(app.staticTexts["Remove saved voice corrections?"].waitForExistence(timeout: 5))
        let cancel = app.buttons.matching(identifier: "Cancel").firstMatch
        if cancel.exists && cancel.isHittable {
            XCTAssertTrue(tapWhenHittable(cancel))
        } else {
            // On the observed iOS 27 phone this is a popover, with cancellation
            // by outside dismissal and no visible Cancel button.
            app.navigationBars["Permissions"]
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
            object: app.staticTexts["Remove saved voice corrections?"])
        XCTAssertEqual(XCTWaiter().wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertFalse(app.alerts["Corrections removed"].exists)
        XCTAssertEqual(try stage3Switch("Learn from voice corrections", in: app).value as? String, "1")
        try stage3Set("Learn from voice corrections", to: false, in: app)
        XCTAssertFalse(app.alerts["Corrections removed"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Stage 3 consent off after clear cancel"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        try stage3Open("Permissions", in: app)
        XCTAssertEqual(try stage3Switch("Learn from voice corrections", in: app).value as? String, "0")
    }

    @MainActor
    func testStage3BackgroundOwnerEffectsAndSpeechResetThroughRealControls() throws {
        let app = stage3App()
        try stage3Open("Background activity", in: app)
        try stage3Set("Continue tasks in background", to: false, in: app)
        try stage3Set("Background audio", to: false, in: app)
        try stage3Set("Continue tasks in background", to: true, in: app)
        XCTAssertEqual(try stage3Switch("Background audio", in: app).value as? String, "1")
        try stage3Set("Continue tasks in background", to: false, in: app)
        XCTAssertEqual(try stage3Switch("Background audio", in: app).value as? String, "1")
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30))
        try stage3Open("Background activity", in: app)
        XCTAssertEqual(try stage3Switch("Continue tasks in background", in: app).value as? String, "0")
        XCTAssertEqual(try stage3Switch("Background audio", in: app).value as? String, "1")
        try tapSettingsRow("Speech playback", in: app)
        XCTAssertTrue(app.navigationBars["Speech playback"].waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(app.sliders.count, 3)
        let rate = app.sliders.element(boundBy: 0)
        XCTAssertTrue(rate.isHittable)
        let original = rate.value as? String
        rate.adjust(toNormalizedSliderPosition: 0.8)
        if rate.value as? String == original { rate.adjust(toNormalizedSliderPosition: 0.2) }
        XCTAssertNotEqual(rate.value as? String, original)
        let reset = try stage3Reveal(app.buttons.matching(NSPredicate(format: "label == %@", "Reset to Defaults")), in: app)
        XCTAssertTrue(tapWhenHittable(reset))
        let speed = try stage3Reveal(app.staticTexts.matching(NSPredicate(format: "label == %@", "0.50")), in: app)
        XCTAssertTrue(speed.exists)
        XCTAssertGreaterThanOrEqual(app.staticTexts.matching(identifier: "1.0").count, 2)
        let preview = try stage3Reveal(app.buttons.matching(NSPredicate(format: "label == %@", "Preview voice")), in: app)
        XCTAssertTrue(tapWhenHittable(preview))
        XCTAssertTrue(tapWhenHittable(app.backButton))
        XCTAssertTrue(app.navigationBars["Background activity"].exists)
    }
}
