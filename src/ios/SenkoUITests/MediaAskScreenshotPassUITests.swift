import XCTest

/// Ask Senko's screenshot pass for Photos and Videos on the chat panel (phase 4 Task 5), as
/// OfficeAskScreenshotPassUITests does for Slides and Sheets: each editor's panel open, collapsed (Senko just edited),
/// half (Updated by Senko, Undo) and full, in light, dark, the largest accessibility text size and Arabic. On the folded
/// iPhone Duo these are the outer display's sheet with the editor's and the panel's actions in the side rail. Both apps
/// also shoot a short window (a landscape phone's height; the Duo's outer display doesn't rotate) at the default and the
/// largest text size: Videos through its 400-point landscape seam (`-videosUITestResizeToggle`), Photos with the editor
/// laid out 400 points tall (`-imagesDebugEditorHeight 400`). Skipped unless TEST_RUNNER_SENKO_SHOT_DIR is set;
/// files are `ios-<app>-<state>-<variant>.png` there. The chat is scripted (`-imagesAskFake PICTURE`: a picture fills the
/// marquee; `-videosAskFake YES`: a fade into the first clip).
final class MediaAskScreenshotPassUITests: XCTestCase {
    private enum Kind: String { case photos, videos }
    private static let xxxl = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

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

    @MainActor func testPhotosLight() throws { try walk(.photos, variant: "light") }
    @MainActor func testPhotosDark() throws { try walk(.photos, variant: "dark", dark: true) }
    @MainActor func testPhotosAccessibilityXXXL() throws { try walk(.photos, variant: "axxxl", extra: Self.xxxl) }
    @MainActor func testPhotosArabic() throws { try walk(.photos, variant: "ar", language: "ar") }
    @MainActor func testVideosLight() throws { try walk(.videos, variant: "light") }
    @MainActor func testVideosDark() throws { try walk(.videos, variant: "dark", dark: true) }
    @MainActor func testVideosAccessibilityXXXL() throws { try walk(.videos, variant: "axxxl", extra: Self.xxxl) }
    @MainActor func testVideosArabic() throws { try walk(.videos, variant: "ar", language: "ar") }
    /// Photos has no landscape arrangement seam: the editor laid out 400 points tall (`-imagesDebugEditorHeight`) gives
    /// the panel the same short window.
    @MainActor func testPhotosLandscape() throws { try walk(.photos, variant: "landscape", landscape: true) }
    @MainActor func testPhotosLandscapeAccessibilityXXXL() throws {
        try walk(.photos, variant: "landscape-axxxl", landscape: true, extra: Self.xxxl)
    }
    @MainActor func testVideosLandscape() throws { try walk(.videos, variant: "landscape", landscape: true) }
    @MainActor func testVideosLandscapeAccessibilityXXXL() throws {
        try walk(.videos, variant: "landscape-axxxl", landscape: true, extra: Self.xxxl)
    }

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
    private func launch(_ kind: Kind, dark: Bool, language: String, extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar" : "en_US",
                                "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES", "-appearanceMode", dark ? "2" : "1"]
        switch kind {
        case .photos:
            app.launchArguments += ["-imagesTestFolder", UUID().uuidString, "-imagesTestFixture", "-imagesAskFake", "PICTURE"]
        case .videos:
            app.launchArguments += ["-videosUITestFixture", "YES", "-videosPlaybackSlow", "NO", "-videosAskFake", "YES",
                                    "-videosUITestNoSelection", "YES"]
        }
        app.launchArguments += extra
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30))
        production.tap()
        // Production's Videos | Images | Terminal switch (its titles are localized; by position in Arabic).
        let segments = any(app, "production.kind")
        if segments.waitForExistence(timeout: 10) {
            let title = kind == .photos ? "Photos" : "Videos"
            let button = segments.buttons[title]
            if button.exists { button.tap() } else { segments.buttons.element(boundBy: kind == .photos ? 1 : 0).tap() }
        }
        return app
    }

    @MainActor
    private func selectImagesTool(_ name: String, in app: XCUIApplication) {
        let tool = app.buttons["images.tool.\(name)"]
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        let strip = app.descendants(matching: .any)["images.tools"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        for _ in 0..<6 {
            if strip.frame.insetBy(dx: 8, dy: 0).contains(tool.frame) { break }
            let forward = tool.frame.midX > strip.frame.midX
            let distance = min(abs(tool.frame.midX - strip.frame.midX), strip.frame.width * 0.65) / strip.frame.width
            let x = forward ? 0.85 : 0.15
            strip.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.4)).press(forDuration: 0.05,
                thenDragTo: strip.coordinate(withNormalizedOffset: CGVector(dx: x + (forward ? -distance : distance), dy: 0.4)),
                withVelocity: 100, thenHoldForDuration: 0.1)
        }
        tool.tap()
    }

    /// Photos: the fixture image, a marquee over its middle, then the Move bar's Senko mark (the panel opens with the
    /// selection's chip). Videos: the fixture project, paused, and the header's Ask Senko.
    @MainActor
    private func openEditorAndPanel(_ kind: Kind, _ app: XCUIApplication, landscape: Bool, folder: String, variant: String) {
        let p = kind.rawValue
        switch kind {
        case .photos:
            let project = app.buttons["images.project.UI Test Image"]
            XCTAssertTrue(project.waitForExistence(timeout: 20))
            project.tap()
            let canvas = any(app, "images.canvas")
            XCTAssertTrue(canvas.waitForExistence(timeout: 10))
            // At the largest text sizes and in a short window the canvas is a short strip under the zoom bar, so a drag
            // can't draw a marquee there: the header's (rail's) Senko mark opens the panel with no selection instead.
            guard !variant.contains("axxxl"), !landscape else {
                shot(folder, "ios-\(p)-editor-\(variant)")
                let ask = app.buttons["images.ask"]
                XCTAssertTrue(ask.waitForExistence(timeout: 5))
                ask.tap()
                return
            }
            selectImagesTool("selection", in: app)
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).press(forDuration: 0.05,
                thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7)))
            XCTAssertTrue(any(app, "images.canvas.ants").waitForExistence(timeout: 5))
            selectImagesTool("move", in: app)
            let ask = app.buttons["images.move.ask"]
            XCTAssertTrue(ask.waitForExistence(timeout: 5))
            shot(folder, "ios-\(p)-editor-\(variant)")
            ask.tap()
        case .videos:
            let play = app.buttons["videos.transport.play"]
            XCTAssertTrue(play.waitForExistence(timeout: 30))
            XCTAssertTrue(eventually(15) { play.isEnabled })
            if landscape {
                app.buttons["videos.debug.resize"].tap()
                let timeline = any(app, "videos.timeline.panel")
                XCTAssertTrue(eventually(10) { timeline.frame.minX > play.frame.maxX || timeline.frame.maxX < play.frame.minX },
                              "landscape: the timeline beside the transport")
            }
            shot(folder, "ios-\(p)-editor-\(variant)")
            let open = app.buttons["videos.ask"]
            XCTAssertTrue(open.waitForExistence(timeout: 10))
            XCTAssertTrue(eventually(10) { open.isEnabled && open.isHittable })
            open.tap()
        }
    }

    @MainActor
    private func walk(_ kind: Kind, variant: String, dark: Bool = false, language: String = "en", landscape: Bool = false,
                      extra: [String] = []) throws {
        let folder = try folder()
        let p = kind == .photos ? "images" : "videos", name = kind.rawValue
        let app = launch(kind, dark: dark, language: language,
                         extra: extra + (!landscape ? [] : kind == .videos ? ["-videosUITestResizeToggle", "YES"]
                                                           : ["-imagesDebugEditorHeight", "400"]))
        openEditorAndPanel(kind, app, landscape: landscape, folder: folder, variant: variant)
        let panel = any(app, "\(p).ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-\(name)-open-\(variant)")

        let field = any(app, "\(p).ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(kind == .photos ? "Fill it with a flower" : "Add a fade")
        let send = app.buttons["\(p).ask.send"]
        _ = eventually(10) { app.keyboards.firstMatch.exists && send.isHittable }
        shot(folder, "ios-\(name)-typing-\(variant)")
        send.tap()

        // Collapsed: Senko has edited; the panel must leave the edit (and Videos' transport) in view.
        let grabber = any(app, "\(p).ask.grabber")
        XCTAssertTrue(eventually(40) { !self.any(app, "\(p).ask.stop").exists && self.any(app, "\(p).ask.expand").exists })
        _ = eventually(5) { app.keyboards.count == 0 }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot(folder, "ios-\(name)-collapsed-\(variant)")
        if kind == .videos { XCTAssertTrue(app.buttons["videos.transport.play"].isHittable, "Play in reach above the sheet") }

        // Half: Updated by Senko with Undo, and the answer (the grabber's value is localized in Arabic).
        let collapsedValue = grabber.value as? String
        any(app, "\(p).ask.expand").tap()
        _ = eventually(5) { (grabber.value as? String) != collapsedValue }
        _ = any(app, "\(p).ask.undo").waitForExistence(timeout: 10)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-\(name)-half-\(variant)")

        // Full.
        let expand = any(app, "\(p).ask.expand")
        if expand.exists { expand.tap() } else { grabber.swipeUp() }
        _ = eventually(5) { self.any(app, "\(p).ask.collapse").exists }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot(folder, "ios-\(name)-full-\(variant)")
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
