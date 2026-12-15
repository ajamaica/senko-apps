import XCTest

/// The WordCraft editor prototype (D2b): today's Docs editor with the WordCraft canvas in place of
/// the text view, opened only with `-docsWordCraftPrototype <file>`. Android: DocsCanvasPrototypeTest.kt.
final class DocsCanvasPrototypeUITests: XCTestCase {
    /// src/ios/SenkoUITests/… → the repository root.
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private static let fixture = root.appendingPathComponent("src/shared/docs/prototype/d2b-rich.docx")

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-permissionWelcomeCompletedV2", "YES",
                                "-docsWordCraftPrototype", Self.fixture.path] + extra
        app.launch()
        return app
    }

    private func canvasText(_ canvas: XCUIElement) -> String { canvas.value as? String ?? "" }

    private func wait(_ timeout: TimeInterval = 20, for condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    /// Lets the session finish the engine calls a gesture queued.
    private func settle() { RunLoop.current.run(until: Date().addingTimeInterval(1)) }

    /// Opens the fixture, taps into its text, types a word, and reads the document back from WordCraft
    /// (`WD_INSPECT`, through the canvas's value); then Undo (the Docs top bar's) takes it out again.
    @MainActor
    func testTypingAWordReachesWordCraft() {
        continueAfterFailure = false
        let app = launch()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 30))
        XCTAssertTrue(wait { self.canvasText(canvas).contains("Seattle Coffee Culture") }, canvasText(canvas))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 150)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        settle()
        app.typeText("Zebra")
        XCTAssertTrue(wait { self.canvasText(canvas).contains("Zebra") }, canvasText(canvas))
        let undo = app.buttons["office.editor.undo"]
        XCTAssertTrue(wait { undo.isEnabled })
        undo.tap()
        XCTAssertTrue(wait { !self.canvasText(canvas).contains("Zebra") }, canvasText(canvas))
    }

    /// The screenshots for the user's U-8 decision (TEST_RUNNER_DOCS_D2B_SHOTS=1 only; the caller sets the
    /// simulator's appearance and passes it as DOCS_D2B_APPEARANCE).
    @MainActor
    func testScreenshotsForTheUser() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["DOCS_D2B_SHOTS"] != nil, "screenshots on request only")
        let prefix = "ios-\(environment["DOCS_D2B_DEVICE"] ?? "iphone")-\(environment["DOCS_D2B_APPEARANCE"] ?? "light")"
        let folder = Self.root.appendingPathComponent("build/ui-shots/docs-d2b")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func shot(_ name: String) {
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(prefix)-\(name).png"))
        }
        let app = launch()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 30))
        XCTAssertTrue(wait { self.canvasText(canvas).contains("Seattle Coffee Culture") })
        tour(app, canvas, shot: shot)

        // Japanese marked text: the debug hook (`-docsPrototypeCompose`) calls setMarkedText as the Japanese
        // keyboard does (the simulator has no Japanese keyboard enabled).
        app.terminate()
        let ja = launch(["-docsPrototypeCompose", "にほんご"])
        let jaCanvas = ja.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(jaCanvas.waitForExistence(timeout: 30))
        XCTAssertTrue(wait { self.canvasText(jaCanvas).contains("Seattle Coffee Culture") })
        let lineY = CGFloat(Double(ProcessInfo.processInfo.environment["DOCS_D2B_LINE_Y"] ?? "140") ?? 140)
        jaCanvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: jaCanvas.frame.width * 0.93, dy: lineY)).tap()
        XCTAssertTrue(wait { jaCanvas.label == "Composing にほんご" }, jaCanvas.label)
        shot("6-japanese-marked")
    }

    /// D2's final screenshots from the real entry point (DOCS_D2_FINAL_SHOTS=1 only): Home's Office tile, the
    /// documents list, a tap on the document's row, and the Docs editor it opens (WordCraft, the default).
    @MainActor
    func testFinalShotsFromTheDocumentsList() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["DOCS_D2_FINAL_SHOTS"] != nil, "screenshots on request only")
        let prefix = "ios-\(environment["DOCS_D2B_DEVICE"] ?? "iphone")-\(environment["DOCS_D2B_APPEARANCE"] ?? "light")-final"
        let folder = Self.root.appendingPathComponent("build/ui-shots/docs-d2b")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func shot(_ name: String) {
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(prefix)-\(name).png"))
        }
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-officeDocumentsTestFolder", "office-d2-tour-\(UUID().uuidString)",
                                "-officeDocumentsTestSeed", Self.fixture.path]
        app.launch()
        let office = app.buttons["home.office"]
        XCTAssertTrue(office.waitForExistence(timeout: 30))
        office.tap()
        let row = app.buttons["office.document.d2b-rich"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shot("0-documents")
        row.tap()
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 30))
        XCTAssertTrue(wait(30) { self.canvasText(canvas).contains("Seattle Coffee Culture") }, canvasText(canvas))
        tour(app, canvas, shot: shot)
    }

    /// The states of the approved shots: the top, a caret with the keyboard, a selected word, a typed sentence made
    /// Heading 1 from the format sheet (or the ribbon) and a bold word.
    @MainActor
    private func tour(_ app: XCUIApplication, _ canvas: XCUIElement, shot: (String) -> Void) {
        let environment = ProcessInfo.processInfo.environment
        shot("1-top")

        // The second body paragraph's line (page points scale with the window's width).
        let lineY = CGFloat(Double(environment["DOCS_D2B_LINE_Y"] ?? "140") ?? 140)
        func at(_ x: CGFloat) -> XCUICoordinate {
            canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: canvas.frame.width * x, dy: lineY))
        }

        at(0.5).tap()
        settle()
        shot("2-caret-keyboard")

        at(0.3).doubleTap()
        settle()
        shot("3-word-selected")

        // A new sentence after the paragraph, made Heading 1 (the format sheet's or the ribbon's Styles);
        // then a word of the paragraph made bold (the keyboard bar's or the ribbon's Bold).
        at(0.93).tap()
        settle()
        app.typeText("\nA new sentence typed on WordCraft.")
        XCTAssertTrue(wait { self.canvasText(canvas).contains("A new sentence typed on WordCraft.") })
        let heading = app.buttons["office.format.style.Heading1"]
        if app.officeTool("office.editor.format").exists {
            app.officeTool("office.editor.format").tap()
            app.segmentedControls["office.format.tab"].buttons["Styles"].tap()
            XCTAssertTrue(heading.waitForExistence(timeout: 5))
            heading.tap()
            settle()
            shot("5-format-sheet")
            app.buttons["office.format.close"].tap()
        } else {
            app.descendants(matching: .any)["office.ribbon.tab.styles"].tap()
            XCTAssertTrue(heading.waitForExistence(timeout: 5))
            heading.tap()
            app.descendants(matching: .any)["office.ribbon.tab.home"].tap()
        }
        settle()
        at(0.3).doubleTap()
        settle()
        let bar = app.buttons["office.editor.bold"]
        (bar.exists && bar.isHittable ? bar : app.buttons["office.format.bold"]).tap()
        settle()
        shot("4-typed-bold-heading1")
    }

    // MARK: Pinch to zoom

    /// The canvas's zoom over the fit, from the title row's DEBUG probe (`-officeTestExposeZoom YES`).
    private func pinchZoom(_ app: XCUIApplication) -> Double? {
        let value = app.buttons["office.editor.title"].value as? String ?? ""
        return value.split(separator: " ").first { $0.hasPrefix("pinch=") }.flatMap { Double($0.dropFirst("pinch=".count)) }
    }

    /// A pinch out zooms the page in; then a tap places the caret and typing goes in there, at the zoom.
    @MainActor
    func testPinchingInThenTappingPlacesTheCaretAndTypes() {
        continueAfterFailure = false
        let app = launch(["-officeTestExposeZoom", "YES"])
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 30))
        XCTAssertTrue(wait { self.canvasText(canvas).contains("Seattle Coffee Culture") }, canvasText(canvas))
        XCTAssertEqual(pinchZoom(app) ?? 0, 1, accuracy: 0.01, "the fit to the width at first")
        canvas.pinch(withScale: 2, velocity: 1)
        XCTAssertTrue(wait { (self.pinchZoom(app) ?? 1) > 1.4 }, "zoomed in: \(String(describing: pinchZoom(app)))")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        settle()
        app.typeText("Zebra")
        XCTAssertTrue(wait { self.canvasText(canvas).contains("Zebra") }, canvasText(canvas))
        XCTAssertGreaterThan(pinchZoom(app) ?? 1, 1.4, "typing keeps the zoom")
    }

    /// What the canvas shows now, to tell whether a drag moved the page.
    private func canvasPixels(_ canvas: XCUIElement) -> Data {
        settle()
        return canvas.screenshot().pngRepresentation
    }

    /// One finger drags the page, as in a web page or a spreadsheet: up and down at the fit, and every way zoomed in.
    @MainActor
    func testOneFingerDragScrollsThePage() {
        continueAfterFailure = false
        let app = launch(["-officeTestExposeZoom", "YES"])
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 30))
        XCTAssertTrue(wait { self.canvasText(canvas).contains("Seattle Coffee Culture") }, canvasText(canvas))
        func drag(from: CGVector, to: CGVector) {
            canvas.coordinate(withNormalizedOffset: from)
                .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: to), withVelocity: .default,
                       thenHoldForDuration: 0)
        }
        var before = canvasPixels(canvas)
        drag(from: CGVector(dx: 0.5, dy: 0.75), to: CGVector(dx: 0.5, dy: 0.35))
        var after = canvasPixels(canvas)
        XCTAssertNotEqual(before, after, "one finger scrolls the page down at the fit")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "a drag isn't a tap that starts typing")

        canvas.pinch(withScale: 2, velocity: 1)
        XCTAssertTrue(wait { (self.pinchZoom(app) ?? 1) > 1.4 }, "zoomed in: \(String(describing: pinchZoom(app)))")
        before = canvasPixels(canvas)
        drag(from: CGVector(dx: 0.3, dy: 0.5), to: CGVector(dx: 0.8, dy: 0.5))
        after = canvasPixels(canvas)
        XCTAssertNotEqual(before, after, "one finger pans the page sideways zoomed in")
        before = after
        drag(from: CGVector(dx: 0.5, dy: 0.75), to: CGVector(dx: 0.5, dy: 0.35))
        after = canvasPixels(canvas)
        XCTAssertNotEqual(before, after, "one finger scrolls the page down zoomed in")
    }

    /// Pinch to zoom's screenshots (DOCS_ZOOM_SHOTS=1 only; the caller sets the simulator's appearance and passes it
    /// as DOCS_D2B_APPEARANCE): the fit, about 2x the fit after a pinch, and a caret with typed text at that zoom. The
    /// zoom the pinch reached is written beside them for the captions.
    @MainActor
    func testZoomScreenshots() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["DOCS_ZOOM_SHOTS"] != nil, "screenshots on request only")
        let prefix = "ios-\(environment["DOCS_D2B_DEVICE"] ?? "iphone")-\(environment["DOCS_D2B_APPEARANCE"] ?? "light")"
        let folder = Self.root.appendingPathComponent("build/ui-shots/docs-zoom")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func shot(_ name: String) {
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(prefix)-\(name).png"))
        }
        let app = launch(["-officeTestExposeZoom", "YES"])
        let canvas = app.descendants(matching: .any)["office.editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 30))
        XCTAssertTrue(wait { self.canvasText(canvas).contains("Seattle Coffee Culture") })
        shot("1-fit")
        canvas.pinch(withScale: 2, velocity: 1)
        XCTAssertTrue(wait { (self.pinchZoom(app) ?? 1) > 1.4 })
        shot("2-zoom")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        settle()
        app.typeText(" Zoomed in.")
        XCTAssertTrue(wait { self.canvasText(canvas).contains("Zoomed in.") })
        shot("3-zoom-typed")
        let zoom = String(format: "%.2f", pinchZoom(app) ?? 0)
        try? Data("\(zoom)\n".utf8).write(to: folder.appendingPathComponent("\(prefix)-zoom.txt"))
    }
}
