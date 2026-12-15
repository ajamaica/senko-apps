import XCTest

/// Run only on a freshly seeded isolated simulator; this test persists an icon.
@MainActor
final class AssistantIdentitySettingsUITests: XCTestCase {
    func testEmojiCancelSaveAndRelaunchPersistence() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        app.launch()
        try openIdentity(app)
        let save = app.buttons["Save"]
        try XCTSkipIf(save.isEnabled, "Fixture must have an unpadded name and clean identity")
        try openEmoji(app)
        let input = app.textFields["identity.emoji.input"]
        let original = input.value as? String
        try XCTSkipIf(original == "🐳", "Use a fresh isolated non-whale identity fixture")
        app.buttons["🐳"].tap()
        app.buttons["Cancel"].tap()
        XCTAssertFalse(save.isEnabled)
        try openEmoji(app)
        XCTAssertEqual(input.value as? String, original)
        app.buttons["🐳"].tap()
        app.buttons["identity.emoji.set"].tap()
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertFalse(save.isEnabled)
        app.terminate()
        app.launch()
        try openIdentity(app)
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        try openEmoji(app)
        XCTAssertEqual(app.textFields["identity.emoji.input"].value as? String, "🐳")
        app.buttons["Cancel"].tap()
    }

    private func openIdentity(_ app: XCUIApplication) throws {
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20))
        app.buttons["Settings"].tap()
        try tapSettingsRow("Advanced", in: app)
        try tapSettingsRow("Assistant identity", in: app)
        XCTAssertTrue(app.navigationBars["Assistant identity"].waitForExistence(timeout: 5))
    }

    private func openEmoji(_ app: XCUIApplication) throws {
        app.buttons["Change icon"].tap()
        app.buttons["Choose Emoji…"].tap()
        XCTAssertTrue(app.textFields["identity.emoji.input"].waitForExistence(timeout: 5))
    }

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
}
