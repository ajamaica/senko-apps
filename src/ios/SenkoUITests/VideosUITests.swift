import XCTest

/// Videos transport: the Play button as a progress ring while the preview prepares, and the ready
/// band behind the ruler after a pause. `-videosUITestFixture YES` opens a fresh 6 s project
/// (DEBUG seam); no menus are opened (XCUITest crashes querying while a SwiftUI Menu is open).
final class VideosUITests: XCTestCase {
    private static let shots = ProcessInfo.processInfo.environment["VIDEOS_UI_SHOTS"]

    @MainActor
    func testTransportShowsRingWhilePreparing() {
        continueAfterFailure = false
        let app = launch(slow: true)
        let play = app.buttons["videos.transport.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor { play.isEnabled && play.label == "Play preview" })
        snap(app, "paused")
        play.tap()
        XCTAssertTrue(waitFor(10) { play.label == "Cancel preview" }, "label \(play.label)")
        XCTAssertTrue(waitFor(10) { ((play.value as? String) ?? "").contains("%") && ((play.value as? String) ?? "").hasPrefix("Preparing preview") }, "value \(String(describing: play.value))")
        XCTAssertTrue(app.descendants(matching: .any)["videos.status"].waitForExistence(timeout: 5), "Preparing preview… caption")
        XCTAssertTrue(waitFor(10) { !((play.value as? String) ?? "").hasSuffix(" 0%") }, "the ring fills")
        XCTAssertTrue(app.buttons["videos.transport.previous"].isEnabled, "the editor stays usable while preparing")
        snap(app, "preparing-ring")
        // Still preparing right before the tap (the seam holds ~30 s), so this tap cancels.
        XCTAssertEqual(play.label, "Cancel preview")
        play.tap()
        XCTAssertTrue(waitFor(10) { play.label == "Play preview" }, "tapping the ring cancels; label \(play.label)")
        XCTAssertFalse(app.descendants(matching: .any)["videos.status"].exists)
    }

    @MainActor
    func testReadyBandAppearsAfterPause() {
        continueAfterFailure = false
        let app = launch(slow: false)
        let play = app.buttons["videos.transport.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor { play.isEnabled && play.label == "Play preview" })
        play.tap()
        XCTAssertTrue(waitFor(10) { play.label == "Pause preview" && (play.value as? String) == "Playing" }, "label \(play.label) value \(String(describing: play.value))")
        XCTAssertTrue(app.descendants(matching: .any)["videos.timeline.ready"].waitForExistence(timeout: 5), "the live band while playing")
        snap(app, "playing")
        play.tap()
        XCTAssertTrue(waitFor(10) { play.label == "Play preview" && play.isEnabled })
        let band = app.descendants(matching: .any)["videos.timeline.ready"]
        XCTAssertTrue(band.waitForExistence(timeout: 10), "the ready band shows what is cached")
        XCTAssertFalse(band.frame.isEmpty)
        snap(app, "ready-band")
    }

    /// The shell's bar on a phone: an icon-only Close button, Undo, Redo and Ask Senko, and the title, whose Project menu has
    /// Share, the length and the format.
    @MainActor
    func testBarShowsCloseAndTheTitlesMenu() {
        continueAfterFailure = false
        let app = launch(slow: false)
        XCTAssertTrue(app.buttons["videos.transport.play"].waitForExistence(timeout: 30))
        for id in ["videos.editor.done", "videos.undo", "videos.redo", "videos.ask", "videos.editor.title"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), id)
        }
        XCTAssertEqual(app.buttons["videos.editor.done"].label, "Close")
        XCTAssertEqual(app.buttons["videos.editor.done"].staticTexts.count, 0)
        XCTAssertTrue(app.buttons["videos.editor.done"].isHittable)
        XCTAssertLessThanOrEqual(app.buttons["videos.editor.done"].frame.width, app.buttons["videos.editor.done"].frame.height + 1,
                                "Close has no extra horizontal padding")
        let title = app.buttons["videos.editor.title"]
        XCTAssertTrue(waitFor { title.label == "Transport fixture, Saved" }, "title \(title.label)")
        for tool in ["media", "clip", "split", "effects", "audio", "tools"] {
            XCTAssertTrue(app.buttons["videos.tool.\(tool)"].exists, tool)
        }
        snap(app, "header")
        openProjectMenu(app)
        XCTAssertTrue(app.buttons["videos.projectMenu.share"].isEnabled)
        snap(app, "project-menu")
        let info = projectMenuRow("videos.projectMenu.info", in: app)
        info.tap()
        XCTAssertTrue(waitFor(5) { info.value as? String == "Expanded" })
        for line in ["0:06", "1280 × 720 · 24 fps"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", line)).firstMatch.exists, line)
        }
        closeProjectMenu(app)
    }

    /// A 375pt phone with "Updated by Senko" up: the notice floats over the monitor and the first clip is inside the
    /// timeline panel (I1).
    @MainActor
    func testTimelineShowsTracksWithBanner() {
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestSenkoUpdate", "YES", "-videosDebugEditorWidth", "375"])
        let banner = app.descendants(matching: .any)["videos.editor.senkoBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 30))
        let panel = app.descendants(matching: .any)["videos.timeline.panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let clip = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Color Matte")).firstMatch
        XCTAssertTrue(clip.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(clip.frame.minY, panel.frame.minY - 0.5, "clip \(clip.frame) panel \(panel.frame)")
        XCTAssertLessThanOrEqual(clip.frame.maxY, panel.frame.maxY + 0.5, "clip \(clip.frame) panel \(panel.frame)")
        let monitor = app.descendants(matching: .any)["videos.monitor"]
        XCTAssertLessThanOrEqual(banner.frame.maxY, monitor.frame.maxY, "the notice covers the monitor, not the timeline")
        XCTAssertLessThanOrEqual(panel.frame.width, 375)
        // The same ids as Android (final review I4).
        XCTAssertTrue(app.buttons["videos.editor.senkoBanner.dismiss"].exists)
        for id in ["videos.timeline.zoomOut", "videos.timeline.fit", "videos.timeline.zoomIn"] { XCTAssertTrue(app.buttons[id].exists, id) }
        snap(app, "banner-375")
    }

    /// A short phone (375 × 667pt) with nothing selected and the banner up: the compact timeline has no hint row and its
    /// status shares the zoom row, so the second track is inside the panel (re-review N1).
    @MainActor
    func testShortPhoneShowsTwoTracks() {
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestSenkoUpdate", "YES", "-videosUITestNoSelection", "YES",
                                              "-videosDebugEditorWidth", "375", "-videosDebugEditorHeight", "667"])
        XCTAssertTrue(app.descendants(matching: .any)["videos.editor.senkoBanner"].waitForExistence(timeout: 30))
        let panel = app.descendants(matching: .any)["videos.timeline.panel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Tap a clip to edit it. Hold, then drag to move it."].exists, "no hint on the compact timeline")
        for name in ["Color Matte", "Senko"] {
            let clip = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "\(name),")).firstMatch
            XCTAssertTrue(clip.waitForExistence(timeout: 5), name)
            XCTAssertFalse(clip.isSelected, "\(name) is not selected")
            XCTAssertLessThanOrEqual(clip.frame.maxY, panel.frame.maxY + 0.5, "\(name) \(clip.frame) panel \(panel.frame)")
        }
        snap(app, "short-667")
    }

    /// Tap the title, rename in the Project menu's name field: the bar shows the new name, saved.
    @MainActor
    func testRenameFromTitle() {
        continueAfterFailure = false
        let app = launch(slow: false)
        let title = app.buttons["videos.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor { title.isEnabled && title.label == "Transport fixture, Saved" }, "title \(title.label)")
        openProjectMenu(app)
        let field = app.textFields["videos.projectMenu.name"]
        XCTAssertEqual(field.value as? String, "Transport fixture")
        field.tap()
        field.typeText(" 2\n")
        closeProjectMenu(app)
        XCTAssertTrue(waitFor { title.label == "Transport fixture 2, Saved" }, "title \(title.label)")
        XCTAssertTrue(app.buttons["videos.undo"].isEnabled, "a rename is undoable")
        snap(app, "renamed")
    }

    /// Screenshot tour (runs only with `VIDEOS_UI_SHOTS`): the bar, the Project menu and the "Updated by Senko"
    /// banner. `VIDEOS_TOUR_LANG` (en/de), `VIDEOS_TOUR_WIDTH` (points; `-videosDebugEditorWidth`),
    /// `VIDEOS_TOUR_NAME` (file prefix), `VIDEOS_TOUR_ORIENTATION` (landscape/portrait).
    @MainActor
    func testChromeTour() throws {
        let env = ProcessInfo.processInfo.environment
        guard Self.shots != nil else { throw XCTSkip("VIDEOS_UI_SHOTS not set") }
        let lang = env["VIDEOS_TOUR_LANG"] ?? "en", name = env["VIDEOS_TOUR_NAME"] ?? "tour"
        switch env["VIDEOS_TOUR_ORIENTATION"] {
        case "landscape": XCUIDevice.shared.orientation = .landscapeLeft
        case "portrait": XCUIDevice.shared.orientation = .portrait
        default: break
        }
        var extra = ["-videosUITestSenkoUpdate", "YES"]
        if let width = env["VIDEOS_TOUR_WIDTH"] { extra += ["-videosDebugEditorWidth", width] }
        let app = launch(slow: false, language: lang, extra: extra)
        let title = app.buttons["videos.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor { title.isEnabled })
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("\(name)-header")
        if let folder = Self.shots {
            try? app.debugDescription.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-tree.txt"), atomically: true, encoding: .utf8)
        }
        openProjectMenu(app)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("\(name)-menu")
        closeProjectMenu(app)
        XCTAssertTrue(app.descendants(matching: .any)["videos.editor.senkoBanner"].exists, "the seam holds the banner")
    }

    /// The control language's forms (VIDEOS_UI_SHOTS): each opened by `-videosUITestOpen`, then the eyedropper armed on
    /// the Tint effect's color and a tap on the preview picking a color.
    @MainActor
    func testFormsTour() throws {
        guard Self.shots != nil else { throw XCTSkip("VIDEOS_UI_SHOTS not set") }
        // VIDEOS_TOUR_LANG (de, …) and VIDEOS_TOUR_FORMS (comma separated) narrow the tour, e.g. a German pass.
        let env = ProcessInfo.processInfo.environment
        let lang = env["VIDEOS_TOUR_LANG"] ?? "en", prefix = lang == "en" ? "" : "\(lang)-"
        let forms = env["VIDEOS_TOUR_FORMS"].map { $0.split(separator: ",").map(String.init) }
            ?? ["media", "clip", "effects.setParam", "masks.add", "masks.set", "mixer.setStrip", "clip.audioGain", "title",
                "file.newColorMatte", "timeline.trim", "timeline.move"]
        for form in forms {
            let app = launch(slow: false, language: lang, extra: ["-videosUITestOpen", form])
            let up = form == "media" ? app.descendants(matching: .any)["videos.panel.header"] : formClose(app)
            XCTAssertTrue(up.waitForExistence(timeout: 30), form)
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            shot("\(prefix)form-\(form)")
            if form == "effects.setParam" {
                let dropper = app.buttons["videos.form.effects.setParam.black.eyedropper"]
                reveal(dropper, in: app)
                dropper.tap()
                XCTAssertTrue(app.descendants(matching: .any)["videos.preview.sampling"].waitForExistence(timeout: 5))
                RunLoop.current.run(until: Date().addingTimeInterval(1.5))
                shot("\(prefix)form-effects-eyedropper")
            }
            app.terminate()
        }
    }

    /// The eyedropper: arming shows the monitor's crosshair state, Cancel disarms it with nothing changed, and a tap on the
    /// preview picks a color (a change Apply can write) and disarms it.
    @MainActor
    func testEyedropperPicksFromPreviewAndCancels() {
        let app = launch(slow: false, extra: ["-videosUITestOpen", "effects.setParam"])
        let dropper = app.buttons["videos.form.effects.setParam.black.eyedropper"]
        XCTAssertTrue(formClose(app).waitForExistence(timeout: 30))
        reveal(dropper, in: app)
        let apply = app.buttons["studio.panel.apply"], sampling = app.descendants(matching: .any)["videos.preview.sampling"]
        XCTAssertFalse(apply.isEnabled, "nothing changed yet")
        dropper.tap()
        XCTAssertTrue(sampling.waitForExistence(timeout: 5), "the monitor shows the crosshair state")
        app.buttons["videos.preview.sampling.cancel"].tap()
        XCTAssertTrue(waitFor(5) { !sampling.exists }, "Cancel disarms")
        XCTAssertFalse(apply.isEnabled, "Cancel picks nothing")
        dropper.tap()
        XCTAssertTrue(sampling.waitForExistence(timeout: 5))
        app.descendants(matching: .any)["videos.monitor"].coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7)).tap()
        XCTAssertTrue(waitFor(5) { !sampling.exists }, "a tap on the preview picks and disarms")
        XCTAssertTrue(waitFor(5) { apply.isEnabled }, "the picked color is a change to apply")
        shot("form-effects-picked")
    }

    // MARK: V3 on-preview handles

    /// A point on the monitor's picture, in the fixture's 1280 × 720 sequence pixels.
    @MainActor
    private func picturePoint(_ app: XCUIApplication, x: CGFloat, y: CGFloat) -> XCUICoordinate {
        let monitor = app.descendants(matching: .any)["videos.monitor"].frame
        let s = min(monitor.width / 1280, monitor.height / 720)
        let left = monitor.midX - 640 * s, top = monitor.midY - 360 * s
        return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: left + x * s, dy: top + y * s))
    }

    /// The paused fixture, ready for preview gestures (overlays read).
    @MainActor
    private func launchPaused(_ extra: [String] = []) -> XCUIApplication {
        let app = launch(slow: false, extra: extra)
        let play = app.buttons["videos.transport.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor { play.isEnabled && play.label == "Play preview" })
        XCTAssertTrue(app.descendants(matching: .any)["videos.monitor"].waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        return app
    }

    /// The "Senko" title's box is about x 640–852, baseline 360 (point text from its baseline-left origin).
    @MainActor
    private func tapTitle(_ app: XCUIApplication) -> XCUIElement {
        picturePoint(app, x: 746, y: 334).tap()
        let box = app.descendants(matching: .any)["videos.preview.box"]
        XCTAssertTrue(box.waitForExistence(timeout: 5), "tapping the title selects it")
        // Past the double-tap window, so the next tap is a new one.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        return box
    }

    @MainActor
    func testTapTitleShowsHandles() {
        continueAfterFailure = false
        let app = launchPaused()
        let box = tapTitle(app)
        for handle in ["topLeft", "topRight", "bottomRight", "bottomLeft", "rotate"] {
            XCTAssertTrue(app.descendants(matching: .any)["videos.preview.handle.\(handle)"].exists, handle)
        }
        XCTAssertTrue(app.descendants(matching: .any)["videos.preview.chip"].exists)
        XCTAssertTrue(app.buttons["videos.preview.keyframe"].exists)
        XCTAssertTrue((box.value as? String ?? "").hasSuffix(" px"), "chip \(String(describing: box.value))")
        let clip = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Senko,")).firstMatch
        XCTAssertTrue(waitFor(5) { clip.exists && clip.isSelected }, "the title clip is selected on the timeline")
        snap(app, "v3-title-selected")
    }

    /// The engine moved the title (not just the held outline): after the commit, taps read fresh overlays — the old spot
    /// no longer hits the title, the new one does. One Undo moves it back (and Redo becomes available).
    @MainActor
    func testDragTitleMovesIt() {
        continueAfterFailure = false
        let app = launchPaused()
        let box = tapTitle(app)
        XCTAssertEqual(box.label, "Senko")
        let before = box.frame
        let centre = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        centre.press(forDuration: 0.1, thenDragTo: centre.withOffset(CGVector(dx: 80, dy: 0)))
        XCTAssertTrue(waitFor(10) { box.exists && box.frame.midX > before.midX + 40 }, "moved \(before.midX) → \(box.frame.midX)")
        let after = box.frame
        snap(app, "v3-title-moved")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func tap(_ p: CGPoint) { origin.withOffset(CGVector(dx: p.x, dy: p.y)).tap(); RunLoop.current.run(until: Date().addingTimeInterval(0.6)) }
        /// Taps until the selected box is (or is not) the title; the overlays refresh after the commit lands.
        func selects(_ p: CGPoint, title: Bool) -> Bool { waitFor(10) { tap(p); return box.exists && (box.label == "Senko") == title } }
        XCTAssertTrue(selects(CGPoint(x: before.midX, y: before.midY), title: false), "the old spot is no longer the title: \(box.label) \(box.frame)")
        XCTAssertTrue(selects(CGPoint(x: after.midX, y: after.midY), title: true), "the title is where it was dropped")
        XCTAssertEqual(box.frame.midX, after.midX, accuracy: 2, "the engine's box matches the dropped outline")
        let undo = app.buttons["videos.undo"], redo = app.buttons["videos.redo"]
        XCTAssertFalse(redo.isEnabled)
        undo.tap()
        XCTAssertTrue(waitFor(10) { redo.isEnabled }, "the move is an undo step")
        XCTAssertTrue(waitFor(10) { box.exists && box.label == "Senko" && abs(box.frame.midX - before.midX) < 2 },
                      "one Undo moves the title back: \(box.frame.midX), was \(before.midX)")
    }

    @MainActor
    func testDragOnAnimatedWritesKeyframe() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestAnimatedTitle", "YES"])
        let box = tapTitle(app)
        let dots = app.descendants(matching: .any).matching(identifier: "videos.preview.path.dot")
        XCTAssertTrue(waitFor(5) { dots.count == 2 }, "two position keyframes: \(dots.count)")
        snap(app, "v3-motion-path")
        let centre = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        centre.press(forDuration: 0.1, thenDragTo: centre.withOffset(CGVector(dx: 80, dy: 0)))
        XCTAssertTrue(waitFor(10) { dots.count == 3 }, "a keyframe at the playhead: \(dots.count)")
        XCTAssertTrue(waitFor(5) { app.buttons["videos.preview.keyframe"].isSelected }, "the diamond is filled")
        snap(app, "v3-motion-path-keyed")
        let undo = app.buttons["videos.undo"]
        XCTAssertTrue(waitFor(10) { undo.isEnabled })
        undo.tap()
        XCTAssertTrue(waitFor(10) { dots.count == 2 }, "one Undo restores: \(dots.count)")
    }

    @MainActor
    func testDoubleTapPlaysAndPauses() {
        continueAfterFailure = false
        let app = launchPaused()
        let play = app.buttons["videos.transport.play"]
        picturePoint(app, x: 300, y: 600).doubleTap()
        XCTAssertTrue(waitFor(10) { play.label == "Pause preview" || play.label == "Cancel preview" }, "label \(play.label)")
        XCTAssertFalse(app.descendants(matching: .any)["videos.preview.box"].exists, "no handles while playing")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        picturePoint(app, x: 300, y: 600).doubleTap()
        XCTAssertTrue(waitFor(10) { play.label == "Play preview" }, "label \(play.label)")
    }

    @MainActor
    func testBannerHiddenWhileHandlesShow() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestSenkoUpdate", "YES"])
        let banner = app.descendants(matching: .any)["videos.editor.senkoBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        _ = tapTitle(app)
        XCTAssertTrue(waitFor(5) { !banner.exists }, "the notice card would cover the handles")
        snap(app, "v3-banner-hidden")
        // Playing hides the handles: the notice comes back.
        picturePoint(app, x: 300, y: 600).doubleTap()
        XCTAssertTrue(waitFor(10) { banner.exists }, "the banner returns once the tool is put away")
    }

    // MARK: Banner Undo for a whole agent run (V5 Task 9)

    /// History's rows after the banner's Undo: how many are undone (redo) and which row is current.
    @MainActor
    private func historyState(_ app: XCUIApplication) -> (current: Int, undone: Int, rows: Int) {
        openHistory(app)
        var current = -1, undone = 0, index = 0
        while historyRow(app, index).exists {
            let row = historyRow(app, index)
            if row.isSelected { current = index }
            if row.value as? String == "Undone" { undone += 1 }
            index += 1
        }
        app.buttons["videos.history.done"].tap()
        XCTAssertTrue(waitFor(5) { !historyRow(app, 0).exists })
        return (current, undone, index)
    }

    /// `-videosUITestSenkoUpdate 3`: the agent cuts the matte three times (three History steps) while the banner is up.
    /// The banner's Undo takes the whole run back in one jump: one matte again, the three steps undone.
    @MainActor
    func testBannerUndoRevertsWholeAgentRun() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestSenkoUpdate", "3", "-videosUITestNoSelection", "YES"])
        let banner = app.descendants(matching: .any)["videos.editor.senkoBanner"]
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(waitFor(30) { mattes.count == 4 && banner.exists }, "mattes \(mattes.count)")
        XCTAssertTrue(app.staticTexts["Updated by Senko"].exists)
        let undo = app.buttons["videos.editor.senkoBanner.undo"]
        XCTAssertTrue(waitFor(10) { undo.isEnabled }); undo.tap()
        XCTAssertTrue(waitFor(15) { mattes.count == 1 }, "the clip count is back: \(mattes.count)")
        XCTAssertFalse(banner.exists)
        let history = historyState(app)
        XCTAssertEqual(history.undone, 3, "all three agent steps are undone")
        XCTAssertEqual(history.current, history.rows - 4, "the current row is the one before the run")
    }

    /// `-videosUITestSenkoUpdate "2,own,1"`: two agent cuts, the person's own cut (which ends the banner), one more agent
    /// cut (the banner again). Its Undo takes back only that last step.
    @MainActor
    func testBannerUndoAfterOwnEditOnlyLastStep() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestSenkoUpdate", "2,own,1", "-videosUITestNoSelection", "YES"])
        let banner = app.descendants(matching: .any)["videos.editor.senkoBanner"]
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(waitFor(30) { mattes.count == 5 && banner.exists }, "mattes \(mattes.count)")
        let undo = app.buttons["videos.editor.senkoBanner.undo"]
        XCTAssertTrue(waitFor(10) { undo.isEnabled }); undo.tap()
        XCTAssertTrue(waitFor(15) { mattes.count == 4 }, "only the last cut is undone: \(mattes.count)")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(mattes.count, 4, "the own cut and the earlier agent cuts stay")
        let history = historyState(app)
        XCTAssertEqual(history.undone, 1)
        XCTAssertEqual(history.current, history.rows - 2)
    }

    /// Screenshot (VIDEOS_UI_SHOTS): the title held mid-rotation, its chip reading 45° (`-videosUITestRotateShot`).
    @MainActor
    func testRotateChipShot() throws {
        guard Self.shots != nil else { throw XCTSkip("VIDEOS_UI_SHOTS not set") }
        let app = launchPaused(["-videosUITestRotateShot", "YES"])
        let chip = app.descendants(matching: .any)["videos.preview.chip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        XCTAssertEqual(chip.label, "45°")
        snap(app, "v3-rotate-chip")
    }

    // MARK: V3 masks and effect points

    /// Create mask (its centre and size wait in a collapsed "Exact values") makes an ellipse and opens Mask controls with
    /// the mask on the preview: four vertices; dragging vertex 0 moves it (and shows its tangents); one Undo puts it back.
    @MainActor
    func testMaskVerticesOnPreview() {
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestOpen", "masks.add"])
        let create = app.buttons["studio.panel.apply"]
        XCTAssertTrue(create.waitForExistence(timeout: 30))
        reveal(app.descendants(matching: .any)["videos.form.exactValues"].firstMatch, in: app)
        XCTAssertFalse(app.descendants(matching: .any)["videos.form.masks.add.center.x"].exists, "collapsed")
        XCTAssertTrue(waitFor { create.isEnabled })
        create.tap()
        let any = app.descendants(matching: .any)
        let vertices = (0..<4).map { any["videos.preview.mask.vertex.\($0)"] }
        XCTAssertTrue(vertices[0].waitForExistence(timeout: 20), "Mask controls opens with the new mask on the preview")
        XCTAssertTrue(vertices.allSatisfy(\.exists), "an ellipse has four vertices")
        XCTAssertTrue(any["videos.preview.mask.path"].exists)
        XCTAssertFalse(any["videos.preview.mask.out.0"].exists, "no tangents until a vertex is chosen")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let before = vertices[0].frame
        let start = vertices[0].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 24)))
        XCTAssertTrue(waitFor(10) { abs(vertices[0].frame.midY - (before.midY + 24)) < 4 }, "moved \(before.midY) → \(vertices[0].frame.midY)")
        // Past the commit's refresh: the engine holds the move (not only the drawing).
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(vertices[0].frame.midY, before.midY + 24, accuracy: 4, "the engine's vertex is where it was dropped")
        XCTAssertTrue(any["videos.preview.mask.out.0"].exists && any["videos.preview.mask.in.0"].exists, "the dragged vertex shows its tangents")
        snap(app, "v3-mask-tangents")
        let undo = app.buttons["videos.undo"], redo = app.buttons["videos.redo"]
        XCTAssertFalse(redo.isEnabled)
        undo.tap()
        XCTAssertTrue(waitFor(10) { redo.isEnabled }, "the move is an undo step")
        XCTAssertTrue(waitFor(10) { vertices[0].exists && abs(vertices[0].frame.midY - before.midY) < 2 },
                      "one Undo moves the vertex back (the mask stays): \(vertices[0].frame.midY), was \(before.midY)")
    }

    /// Mask controls leaves the editor's bar reachable (the mask is edited on the preview above the panel): Close closes the
    /// form with the project, with no error.
    @MainActor
    func testDoneClosesMaskControls() {
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestOpen", "masks.set"])
        let any = app.descendants(matching: .any)
        let close = formClose(app)
        XCTAssertTrue(any["videos.preview.mask.vertex.0"].waitForExistence(timeout: 30), "the mask shows on the preview")
        XCTAssertTrue(close.exists)
        app.buttons["videos.editor.done"].tap()
        XCTAssertTrue(waitFor(10) { !close.exists }, "Done closes the form")
        XCTAssertTrue(app.buttons["videos.add"].waitForExistence(timeout: 10), "back in the library")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(app.alerts.firstMatch.exists, "no error")
        XCTAssertFalse(close.exists)
    }

    /// The Project menu opens over Mask controls, which has nothing to lose, and Project settings opens in its place.
    @MainActor
    func testProjectMenuTakesTheFormsPlace() {
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestOpen", "masks.set"])
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any["videos.preview.mask.vertex.0"].waitForExistence(timeout: 30), "the mask shows on the preview")
        XCTAssertTrue(any["videos.panel.masks.set"].exists)
        openProjectMenu(app)
        XCTAssertTrue(app.buttons["videos.projectMenu.share"].isEnabled)
        projectMenuRow("videos.menu.settings", in: app).tap()
        XCTAssertTrue(any["videos.panel.sequence.settings"].waitForExistence(timeout: 10), "Project settings")
        XCTAssertFalse(any["videos.panel.masks.set"].exists)
        XCTAssertFalse(app.textFields["videos.projectMenu.name"].exists)
        XCTAssertFalse(any["videos.preview.mask.vertex.0"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists, "no error")
    }

    /// Effect controls of an effect with a point (Spherize's centre): a crosshair on the preview, the X/Y sliders in a
    /// collapsed "Exact values"; a crosshair drag writes the point.
    @MainActor
    func testExactValuesCollapsed() {
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestOpen", "effects.setParam", "-videosUITestEffect", "spherize"])
        let any = app.descendants(matching: .any)
        let exact = app.buttons["videos.form.exactValues"], x = any["videos.form.effects.setParam.center.x"]
        XCTAssertTrue(formClose(app).waitForExistence(timeout: 30))
        reveal(exact, in: app)
        XCTAssertFalse(x.exists, "Exact values starts collapsed")
        let crosshair = any["videos.preview.point.center"]
        XCTAssertTrue(crosshair.waitForExistence(timeout: 10), "the centre is a crosshair on the preview")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        snap(app, "v3-crosshair")
        let before = crosshair.frame
        let start = crosshair.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 40, dy: 0)))
        XCTAssertTrue(waitFor(10) { abs(crosshair.frame.midX - (before.midX + 40)) < 4 }, "moved \(before.midX) → \(crosshair.frame.midX)")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(crosshair.frame.midX, before.midX + 40, accuracy: 4, "the engine holds the new centre")
        exact.tap()
        // The sliders open below the rows the panel shows.
        reveal(x, in: app)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        snap(app, "v3-exact-values")
    }

    // MARK: V3 titles

    /// Media ▸ Title adds a title at the playhead, opens the Title panel and types on the preview with "Title" selected:
    /// typing replaces it, Done writes it (the box reads the engine's text), and one Undo takes the typing back.
    @MainActor
    func testAddTitleStartsInlineEditing() {
        continueAfterFailure = false
        let app = launchPaused()
        let any = app.descendants(matching: .any)
        // Wide windows list the media in the inspector's Media tab (no Media tool there).
        let mediaTab = app.buttons["videos.inspector.tab.media"]
        if mediaTab.exists { mediaTab.tap() } else { app.buttons["videos.tool.media"].tap() }
        let prefix = mediaTab.exists ? "videos.mediaColumn" : "videos.media"
        let add = app.buttons["\(prefix).title"]
        // Create sits under the project's media: scroll the list to it.
        let list = app.collectionViews.containing(.button, identifier: "\(prefix).photos").firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        for _ in 0..<5 where !(add.exists && add.isHittable) { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let field = app.textFields["videos.preview.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "the new title is typed on the preview")
        XCTAssertTrue(any["videos.panel.title"].waitForExistence(timeout: 10), "the Title panel opens")
        XCTAssertTrue(waitFor(5) { app.keyboards.count > 0 }, "the field has the keyboard")
        XCTAssertEqual(field.value as? String, "Title")
        XCTAssertFalse(any["videos.preview.handle.rotate"].exists, "no handles while typing")
        XCTAssertEqual(app.textFields["videos.panel.title.text"].value as? String, "Title", "the panel's Text reads the same title")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        snap(app, "v3-title-inline")
        field.typeText("Hello")
        XCTAssertTrue(waitFor(5) { (field.value as? String) == "Hello" }, "typing replaces the placeholder: \(String(describing: field.value))")
        app.buttons["videos.preview.titleDone"].tap()
        let box = any["videos.preview.box"]
        XCTAssertTrue(waitFor(10) { !field.exists && box.exists && box.label == "Hello" }, "the engine reads Hello: \(box.label)")
        let undo = app.buttons["videos.undo"], redo = app.buttons["videos.redo"]
        XCTAssertTrue(waitFor(10) { undo.isEnabled })
        undo.tap()
        XCTAssertTrue(waitFor(10) { redo.isEnabled && box.exists && box.label == "Title" }, "one Undo restores Title: \(box.label)")
    }

    /// A1: typing on the preview (no form open, so the tool strip stays live, above the keyboard), then the Split tool: the
    /// typed text is in the cut title, so the half under the playhead reads it.
    @MainActor
    func testSplitRightAfterTypingKeepsText() {
        continueAfterFailure = false
        let app = launchPaused()
        _ = tapTitle(app)
        // A tap on the selected title types it once the double-tap window passes.
        picturePoint(app, x: 746, y: 334).tap()
        let field = app.textFields["videos.preview.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the title is typed on the preview")
        XCTAssertTrue(waitFor(5) { app.keyboards.count > 0 })
        field.typeText("!")
        let typed = field.value as? String ?? ""
        XCTAssertTrue(typed.contains("!"), typed)
        // The strip is away while the keyboard is up; the clip's bar is there, and waits while the debounced text is on its
        // way (XCUITest is slower than the 0.4 s debounce; the race inside it is
        // VideoTitleTests.testSplitAfterTypingWritesTextFirst and the FilmCraft test beside it).
        XCTAssertFalse(app.buttons["videos.tool.split"].exists)
        let split = app.buttons["videos.context.split"]
        XCTAssertTrue(waitFor(10) { split.exists && split.isEnabled })
        // By coordinate: XCUITest's element tap does not reach the bar while the keyboard is up.
        split.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // Two title tiles on V2 now (a tile keeps the name the title was made with).
        let halves = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                                          "videos.timeline.clip.", "Senko"))
        XCTAssertTrue(waitFor(15) { halves.count == 2 }, "split: \(halves.count)")
        // The half under the playhead (the one on the picture) reads the typed text: its box's label is the engine's text.
        let box = app.descendants(matching: .any)["videos.preview.box"]
        let reads = waitFor(15) {
            if box.exists, box.label == typed { return true }
            if !app.textFields["videos.preview.titleField"].exists { picturePoint(app, x: 746, y: 334).tap() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            return box.exists && box.label == typed
        }
        XCTAssertTrue(reads, "the half under the playhead reads \(typed): \(box.exists ? box.label : "no box")")
    }

    /// The Title panel's color: a swatch writes the layer's fill once (one undo step).
    @MainActor
    func testTitlePanelChangesColor() {
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestOpen", "title"])
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any["videos.panel.title.text"].waitForExistence(timeout: 30), "the Title panel opens on the fixture's title")
        for id in ["font", "style", "size"] { reveal(any["videos.panel.title.\(id)"], in: app) }
        let color = any["videos.panel.title.color"]
        let white = color.buttons["White"], black = color.buttons["Black"]
        reveal(black, in: app)
        XCTAssertTrue(white.isSelected, "the title starts white")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        snap(app, "v3-title-panel")
        let redo = app.buttons["videos.redo"]
        XCTAssertFalse(redo.isEnabled)
        black.tap()
        XCTAssertTrue(waitFor(5) { black.isSelected })
        // Past the write and its refresh, then a fresh panel (no picked color held in its state): it reads the engine.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        app.buttons["studio.panel.close"].tap()
        XCTAssertTrue(waitFor(10) { !color.exists }, "the panel closes")
        app.buttons["videos.tool.clip"].tap()
        let row = app.buttons["videos.clip.title"]
        XCTAssertTrue(any["videos.panel.clip"].waitForExistence(timeout: 10), "the clip's panel")
        reveal(row, in: app)
        row.tap()
        XCTAssertTrue(any["videos.panel.title.text"].waitForExistence(timeout: 10))
        reveal(black, in: app)
        XCTAssertTrue(waitFor(5) { black.isSelected && !white.isSelected }, "the engine's fill is black")
        app.buttons["videos.undo"].tap()
        XCTAssertTrue(waitFor(10) { redo.isEnabled && white.isSelected && !black.isSelected }, "one Undo restores white")
        for id in ["align", "background", "duration"] { reveal(any["videos.panel.title.\(id)"], in: app) }
    }

    // MARK: Timeline (V3 task 10)

    /// A clip on the timeline by where it starts (its label reads "<name>, starts <timecode>, <n> frames").
    @MainActor
    private func timelineClip(_ app: XCUIApplication, starts timecode: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                                                             "videos.timeline.clip.", "starts \(timecode),")).firstMatch
    }
    @MainActor
    private func frames(_ element: XCUIElement) -> Int {
        guard element.exists, let match = element.label.firstMatch(of: /(\d+) frames/) else { return -1 }
        return Int(match.1) ?? -1
    }

    /// Zoomed to 16× the sequence scrolls: the last clip (8 screens away) comes into reach, and no "Showing …" window or
    /// hint remains.
    @MainActor
    func testTimelineScrollsWholeSequence() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestSplit", "YES"])
        let showing = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Showing")).firstMatch
        XCTAssertFalse(showing.exists, "no bounded window")
        let first = timelineClip(app, starts: "00:00:00")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let zoomIn = app.buttons["videos.timeline.zoomIn"]
        for _ in 0..<4 { zoomIn.tap(); RunLoop.current.run(until: Date().addingTimeInterval(0.3)) }
        XCTAssertFalse(zoomIn.isEnabled, "16× is the top")
        let last = timelineClip(app, starts: "00:03:00")
        XCTAssertFalse(last.exists && last.isHittable, "the last clip starts off-screen at 16×")
        let panel = app.descendants(matching: .any)["videos.timeline.panel"]
        let rowY = first.frame.midY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<30 where !(last.exists && last.isHittable) {
            origin.withOffset(CGVector(dx: panel.frame.maxX - 30, dy: rowY))
                .press(forDuration: 0.01, thenDragTo: origin.withOffset(CGVector(dx: panel.frame.maxX - 230, dy: rowY)), withVelocity: .fast, thenHoldForDuration: 0)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        snap(app, "v3-timeline-zoomed-scroll")
        XCTAssertTrue(last.exists && last.isHittable, "scrolled to the last clip: \(last.exists) \(last.frame)")
        XCTAssertFalse(showing.exists)
    }

    /// V4: a layout-mode change keeps the timeline's zoom and scroll (they live on the model). The DEBUG resize seam
    /// (`videos.debug.resize`: the editor at most 400 tall) switches the folded Duo (466 × 678; its outer display does not
    /// rotate the interface) compact ↔ landscape for real; the DEBUG probe `videos.debug.timelineState` reads the mode,
    /// the zoom and the leading frame.
    @MainActor
    func testZoomAndScrollSurviveModeChange() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestSplit", "YES", "-videosUITestTimelineProbe", "YES", "-videosUITestResizeToggle", "YES"])
        let resize = app.buttons["videos.debug.resize"]
        XCTAssertTrue(resize.waitForExistence(timeout: 5))
        let probe = app.descendants(matching: .any)["videos.debug.timelineState"]
        XCTAssertTrue(probe.waitForExistence(timeout: 10))
        func state() -> (mode: String, zoom: String, leading: Int) {
            let parts = Dictionary(uniqueKeysWithValues: ((probe.value as? String) ?? "").split(separator: " ").compactMap { pair -> (String, String)? in
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                return kv.count == 2 ? (kv[0], kv[1]) : nil
            })
            return (parts["mode"] ?? "", parts["zoom"] ?? "", Int(parts["leading"] ?? "") ?? -1)
        }
        XCTAssertTrue(waitFor { state().mode == "compact" }, "starts compact: \(state())")
        let zoomIn = app.buttons["videos.timeline.zoomIn"]
        for _ in 0..<3 { zoomIn.tap(); RunLoop.current.run(until: Date().addingTimeInterval(0.3)) }
        XCTAssertEqual(state().zoom, "8")
        let first = timelineClip(app, starts: "00:00:00")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let panel = app.descendants(matching: .any)["videos.timeline.panel"]
        let rowY = first.frame.midY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<3 {
            origin.withOffset(CGVector(dx: panel.frame.maxX - 30, dy: rowY))
                .press(forDuration: 0.01, thenDragTo: origin.withOffset(CGVector(dx: panel.frame.maxX - 200, dy: rowY)), withVelocity: .slow, thenHoldForDuration: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let before = state()
        XCTAssertGreaterThan(before.leading, 0, "scrolled: \(before)")
        resize.tap()
        XCTAssertTrue(waitFor { state().mode == "landscape" }, "resized to landscape: \(state())")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(state().zoom, before.zoom, "landscape keeps the zoom")
        XCTAssertEqual(state().leading, before.leading, "landscape keeps the leading frame")
        resize.tap()
        XCTAssertTrue(waitFor { state().mode == "compact" }, "back to compact: \(state())")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(state().zoom, before.zoom, "compact again keeps the zoom")
        XCTAssertEqual(state().leading, before.leading, "compact again keeps the leading frame")
    }

    /// Dragging the selected clip's Out grip 40 points left shortens it (one `timeline.trim`); one Undo restores it.
    @MainActor
    func testTrimOutEdgeShortensClip() {
        continueAfterFailure = false
        let app = launchPaused()
        let matte = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                                         "videos.timeline.clip.", "Color Matte,")).firstMatch
        XCTAssertTrue(matte.waitForExistence(timeout: 10))
        matte.tap()
        XCTAssertTrue(waitFor(10) { matte.isSelected })
        let grip = app.descendants(matching: .any)["videos.timeline.trim.out"]
        XCTAssertTrue(grip.waitForExistence(timeout: 10))
        let before = frames(matte)
        XCTAssertEqual(before, 144)
        let start = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -40, dy: 0)))
        XCTAssertTrue(waitFor(10) { frames(matte) > 0 && frames(matte) < before }, "shorter: \(matte.label)")
        let undo = app.buttons["videos.undo"], redo = app.buttons["videos.redo"]
        XCTAssertTrue(waitFor(10) { undo.isEnabled })
        undo.tap()
        XCTAssertTrue(waitFor(10) { redo.isEnabled && frames(matte) == before }, "one Undo restores: \(matte.label)")
    }

    /// Hold 0.35 s, then drag: the title clip follows the finger and lands later (one `timeline.move`); one Undo restores.
    @MainActor
    func testHoldDragMovesClip() {
        continueAfterFailure = false
        let app = launchPaused()
        let title = timelineClip(app, starts: "00:00:00")
        let senko = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
                                                                        "videos.timeline.clip.", "Senko,")).firstMatch
        XCTAssertTrue(senko.waitForExistence(timeout: 10) && title.exists)
        let id = senko.identifier
        let start = senko.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 0)))
        let moved = app.descendants(matching: .any)[id]
        XCTAssertTrue(waitFor(10) { moved.exists && !moved.label.contains("starts 00:00:00,") }, "moved later: \(moved.label)")
        app.buttons["videos.undo"].tap()
        XCTAssertTrue(waitFor(10) { moved.exists && moved.label.contains("starts 00:00:00,") }, "one Undo: \(moved.label)")
    }

    /// iPad, the Title panel open in the inspector (the timeline stays in view): the playhead head still scrubs, but a clip
    /// tap does not select (clips, trims, moves and transition chips wait for the form).
    @MainActor
    func testIPadFormKeepsScrubbing() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestOpen", "title"])
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any["videos.panel.title"].waitForExistence(timeout: 30))
        let head = any["videos.timeline.playhead"]
        XCTAssertTrue(head.waitForExistence(timeout: 10))
        let before = head.value as? String
        let grab = head.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grab.press(forDuration: 0.05, thenDragTo: grab.withOffset(CGVector(dx: 120, dy: 0)))
        XCTAssertTrue(waitFor(10) { (head.value as? String) != before }, "the head scrubbed: \(String(describing: head.value))")
        let matte = any.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "videos.timeline.clip.", "Color Matte,")).firstMatch
        XCTAssertTrue(matte.exists)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: matte.frame.maxX - 30, dy: matte.frame.midY)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertFalse(matte.isSelected, "selection waits for the form")
        snap(app, "v3-ipad-form-scrub")
    }

    /// The grip wins its whole 48-point column: a drag from its centre, at a cut with a "+" chip beside it, trims (and adds
    /// no transition).
    @MainActor
    func testTrimGripCentreBesideAddChip() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestSplit", "YES"])
        let any = app.descendants(matching: .any)
        let first = timelineClip(app, starts: "00:00:00")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(5) { first.isSelected })
        let grip = any["videos.timeline.trim.out"], add = app.buttons["videos.timeline.addTransition.out"]
        XCTAssertTrue(grip.waitForExistence(timeout: 10) && add.waitForExistence(timeout: 5), "a cut with its \"+\"")
        XCTAssertFalse(grip.frame.intersects(add.frame), "the \"+\" sits outside the grip's column: \(grip.frame) \(add.frame)")
        XCTAssertEqual(grip.frame.width, 48, accuracy: 0.5)
        let start = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -40, dy: 0)))
        XCTAssertTrue(waitFor(10) { frames(first) > 0 && frames(first) < 72 }, "trimmed: \(first.label)")
        XCTAssertFalse(any["videos.panel.transition"].exists, "no transition panel")
        XCTAssertFalse(any.matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.timeline.transition.")).firstMatch.exists,
                       "no transition added")
    }

    /// A selected title's box comes back after a ruler scrub within the title (the overlays are read at the new frame).
    @MainActor
    func testBoxReturnsAfterRulerScrub() {
        continueAfterFailure = false
        let app = launchPaused()
        _ = tapTitle(app)
        let handle = app.descendants(matching: .any)["videos.preview.handle.rotate"]
        XCTAssertTrue(handle.exists)
        let head = app.descendants(matching: .any)["videos.timeline.playhead"]
        XCTAssertTrue(head.exists)
        let before = head.value as? String
        // On the ruler beside the head (outside its 44-point region), a few frames on: the title still shows (frames 0–47).
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: head.frame.midX + 30, dy: head.frame.midY))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: head.frame.midX + 45, dy: head.frame.midY)))
        XCTAssertTrue(waitFor(10) { (head.value as? String) != before }, "the playhead moved: \(String(describing: head.value))")
        XCTAssertTrue(waitFor(10) { handle.exists }, "the box is back after the scrub")
        snap(app, "v3-box-after-scrub")
    }

    /// With ripple on, trimming the first clip's end pulls the clip after it earlier (no gap); one Undo puts it back.
    @MainActor
    func testRippleTrimMovesLaterClip() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestSplit", "YES"])
        let first = timelineClip(app, starts: "00:00:00"), second = timelineClip(app, starts: "00:03:00")
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(5) { first.isSelected })
        let secondID = second.identifier
        let ripple = app.buttons["videos.timeline.ripple"]
        ripple.tap()
        XCTAssertTrue(waitFor(5) { ripple.isSelected }, "the toggle is on")
        let grip = app.descendants(matching: .any)["videos.timeline.trim.out"]
        XCTAssertTrue(grip.waitForExistence(timeout: 10))
        let start = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -40, dy: 0)))
        let later = app.descendants(matching: .any)[secondID]
        XCTAssertTrue(waitFor(10) { later.exists && later.label.contains("starts 00:02:") }, "the next clip moved earlier: \(later.label)")
        XCTAssertLessThan(frames(first), 72)
        XCTAssertEqual(frames(later), 72, "a ripple trim moves it, it doesn't shorten it")
        snap(app, "v3-timeline-ripple")
        app.buttons["videos.undo"].tap()
        XCTAssertTrue(waitFor(10) { later.exists && later.label.contains("starts 00:03:00,") && frames(first) == 72 }, "one Undo: \(later.label)")
    }

    /// "+" at the selected clip's cut adds a transition (a chip) and opens its panel; the duration typed in the panel is
    /// one step: the chip reads it, and one Undo restores the default length.
    @MainActor
    func testAddTransitionAndChangeDuration() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestSplit", "YES"])
        let any = app.descendants(matching: .any)
        let add = app.buttons["videos.timeline.addTransition.out"]
        XCTAssertTrue(add.waitForExistence(timeout: 10), "the first clip's end joins the second")
        XCTAssertFalse(app.buttons["videos.timeline.addTransition.in"].exists, "nothing before the first clip")
        snap(app, "v3-timeline-add-transition")
        add.tap()
        XCTAssertTrue(any["videos.panel.transition"].waitForExistence(timeout: 20), "the Transition panel opens")
        // The panel is in the timeline's place: the field shows the length until it closes.
        let field = app.textFields["videos.panel.transition.duration.value"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let before = Int(((field.value as? String) ?? "").prefix(while: \.isNumber)) ?? 0
        XCTAssertGreaterThan(before, 0, "\(String(describing: field.value))")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        snap(app, "v3-transition-panel")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "12\n")
        let undo = app.buttons["videos.undo"]
        XCTAssertTrue(waitFor(10) { (field.value as? String)?.hasPrefix("12") == true && undo.isEnabled }, "typed: \(String(describing: field.value))")
        for id in ["videos.panel.transition.remove", "videos.panel.transition.type.cross_dissolve"] { reveal(any[id].firstMatch, in: app) }
        app.buttons["studio.panel.close"].tap()
        XCTAssertTrue(waitFor(10) { !any["videos.panel.transition"].exists })
        let chip = any.matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.timeline.transition.")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "a chip on the cut")
        XCTAssertFalse(add.exists, "the cut has its transition now")
        XCTAssertTrue(waitFor(10) { frames(chip) == 12 }, "the chip reads 12 frames: \(chip.label)")
        undo.tap()
        XCTAssertTrue(waitFor(10) { frames(chip) == before }, "one Undo restores \(before): \(chip.label)")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        snap(app, "v3-transition-chip")
    }

    // MARK: Context bar and long-press menus (V3 task 12)

    /// The clips on the timeline whose label starts with `name` (each tile's label reads "<name>, starts …, <n> frames").
    @MainActor
    private func clips(_ app: XCUIApplication, named name: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "videos.timeline.clip.", "\(name),"))
    }

    /// The matte selected: the bar shows over the tool strip; Duplicate puts a copy right after it (the engine's sequence
    /// has two mattes, the copy at 6 s); one Undo takes the copy away.
    @MainActor
    func testContextBarDuplicateAddsClip() {
        continueAfterFailure = false
        let app = launchPaused()
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(mattes.firstMatch.waitForExistence(timeout: 10))
        mattes.firstMatch.tap()
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.isSelected })
        let bar = app.descendants(matching: .any)["videos.context"]
        let strip = app.descendants(matching: .any)["videos.tools"], panel = app.descendants(matching: .any)["videos.timeline.panel"]
        let clipRow = mattes.firstMatch.frame
        let wide = app.descendants(matching: .any)["videos.inspector"].exists
        // Landscape: the tools in a rail (taller than wide).
        let rail = strip.frame.height > strip.frame.width
        var duplicateID = "videos.context.duplicate"
        if wide || rail {
            // Wide and landscape: no context bar; the timeline's toolbar has Split, Duplicate and Delete above the tracks.
            XCTAssertFalse(bar.exists, "no context bar in wide or landscape")
            for action in ["split", "duplicate", "delete"] {
                let button = app.buttons["videos.timeline.\(action)"]
                XCTAssertTrue(button.waitForExistence(timeout: 5), action)
                XCTAssertGreaterThanOrEqual(button.frame.minY, panel.frame.minY - 1, "\(action) \(button.frame) panel \(panel.frame)")
                XCTAssertLessThan(button.frame.maxY, clipRow.minY, "\(action) \(button.frame) above the clips \(clipRow)")
            }
            duplicateID = "videos.timeline.duplicate"
        } else {
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            for action in ["split", "trim", "speed", "volume", "effects", "duplicate", "delete"] {
                XCTAssertTrue(app.buttons["videos.context.\(action)"].exists, action)
            }
            // A phone: a 48-point row right above the tool strip, clear of the timeline panel (its grips and "+").
            XCTAssertEqual(strip.frame.minY - panel.frame.maxY, 48, accuracy: 1, "panel \(panel.frame) strip \(strip.frame)")
            XCTAssertLessThanOrEqual(bar.frame.maxY, strip.frame.minY + 1, "bar \(bar.frame) strip \(strip.frame)")
            XCTAssertGreaterThanOrEqual(bar.frame.minY, panel.frame.maxY - 1, "bar \(bar.frame) panel \(panel.frame)")
        }
        snap(app, UIDevice.current.userInterfaceIdiom == .pad ? "v3-context-bar-ipad" : "v3-context-bar")
        let duplicate = app.buttons[duplicateID]
        XCTAssertTrue(waitFor(10) { duplicate.isEnabled })
        duplicate.tap()
        XCTAssertTrue(waitFor(10) { mattes.count == 2 }, "two mattes: \(mattes.count)")
        XCTAssertTrue(clips(app, named: "Color Matte").matching(NSPredicate(format: "label CONTAINS %@", "starts 00:06:00,")).firstMatch.exists,
                      "the copy starts where the matte ends")
        let undo = app.buttons["videos.undo"]
        XCTAssertTrue(waitFor(10) { undo.isEnabled })
        undo.tap()
        XCTAssertTrue(waitFor(10) { mattes.count == 1 }, "one Undo: \(mattes.count)")
    }

    /// Trim in the context bar (phones): one tap trims a frame, a held button goes on, the edge under the playhead; each frame
    /// is an Undo step. Done brings the clip's actions back.
    @MainActor
    func testTrimRowStepsAndRepeatsWhileHeld() throws {
        continueAfterFailure = false
        let app = launchPaused()
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(mattes.firstMatch.waitForExistence(timeout: 10))
        mattes.firstMatch.tap()
        let trim = app.buttons["videos.context.trim"]
        guard trim.waitForExistence(timeout: 5) else { throw XCTSkip("no context bar in wide or landscape") }
        XCTAssertTrue(waitFor(10) { trim.isEnabled })
        trim.tap()
        let later = app.buttons["videos.trim.later"], done = app.buttons["videos.trim.done"]
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        func starts(_ time: String) -> Bool { mattes.firstMatch.label.contains("starts \(time),") }
        later.tap()
        XCTAssertTrue(waitFor(10) { starts("00:00:01") }, mattes.firstMatch.label)
        later.press(forDuration: 3)
        XCTAssertTrue(waitFor(10) { !starts("00:00:01") && !starts("00:00:02") }, "held, it goes on: \(mattes.firstMatch.label)")
        // It stops when let go.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let held = mattes.firstMatch.label
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(mattes.firstMatch.label, held)
        snap(app, "trim-row")
        app.buttons["videos.undo"].tap()
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.label != held }, "a frame back")
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(app.descendants(matching: .any)["videos.context"].waitForExistence(timeout: 5))
    }

    /// Wide's "+ Media" stays on the timeline's toolbar once the timeline has clips (the fixture's); a phone has the strip's
    /// Media instead. There is no empty slot; the dashed "+" after the first video track's last clip moves the playhead to the sequence's end and opens Media.
    @MainActor
    func testAddMediaPillPresentAfterFirstClip() {
        continueAfterFailure = false
        let app = launchPaused()
        let wide = isWide(app)
        let pill = app.buttons[wide ? "videos.timeline.addMedia" : "videos.tool.media"]
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "Media in reach")
        XCTAssertTrue(pill.isHittable)
        XCTAssertEqual(pill.label, wide ? "Add media" : "Media")
        XCTAssertEqual(app.buttons["videos.timeline.addMedia"].exists, wide, "one place for it")
        XCTAssertGreaterThanOrEqual(pill.frame.height, 44)
        XCTAssertFalse(app.buttons["videos.timeline.addSlot"].exists, "no empty slot once there are clips")
        for id in ["videos.timeline.zoomOut", "videos.timeline.fit", "videos.timeline.zoomIn", "videos.timeline.ripple"] {
            XCTAssertTrue(app.buttons[id].exists, id)
        }
        let end = app.buttons["videos.timeline.addEnd"]
        XCTAssertTrue(end.waitForExistence(timeout: 5), "+ after the last clip")
        XCTAssertGreaterThanOrEqual(end.frame.width, 44)
        snap(app, "t4-toolbar-with-clips")
        end.tap()
        let timecode = app.descendants(matching: .any)["videos.timecode"]
        XCTAssertTrue(waitFor(10) {
            let words = timecode.label.split(separator: " ")
            return words.count == 4 && words[1] == words[3]
        }, "the playhead at the end: \(timecode.label)")
        let mediaTab = app.buttons["videos.inspector.tab.media"]
        XCTAssertTrue(waitFor(10) { mediaTab.exists ? mediaTab.isSelected : app.buttons["videos.media.photos"].exists }, "Media opens")
        snap(app, "t4-add-end-media")
        // The strip's Media opens the same panel.
        if !mediaTab.exists {
            app.buttons["videos.panel.close"].tap()
            XCTAssertTrue(waitFor(10) { !app.buttons["videos.media.photos"].exists })
            pill.tap()
            XCTAssertTrue(app.buttons["videos.media.photos"].waitForExistence(timeout: 10), "Media opens")
        }
    }

    @MainActor
    func testSecondTrackKeepsItsDestinationWhenMediaOpens() {
        continueAfterFailure = false
        let app = launch(slow: false)
        XCTAssertTrue(app.buttons["videos.transport.play"].waitForExistence(timeout: 30))
        let secondTrack = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", "videos.timeline.addEnd.", "Video 2")).firstMatch
        XCTAssertTrue(secondTrack.waitForExistence(timeout: 10), "V2 has its own add control")
        XCTAssertTrue(waitFor(10) { secondTrack.isEnabled })
        secondTrack.tap()
        let mediaTab = app.buttons["videos.inspector.tab.media"]
        let prefix = mediaTab.exists ? "videos.mediaColumn" : "videos.media"
        let track = app.buttons["\(prefix).track"]
        XCTAssertTrue(track.waitForExistence(timeout: 10))
        XCTAssertEqual(track.value as? String, "Video 2")
        XCTAssertTrue(app.buttons["\(prefix).audio"].exists, "audio has a dedicated file picker")
        snap(app, "media-second-track-audio")
    }

    /// The last V1 clip selected: the "+" tile keeps its whole 44-point target clear of that clip's Out grip, and a tap
    /// near the tile's grip-side edge moves the playhead to the sequence's end and opens Media.
    @MainActor
    func testAddEndTileClearsTheSelectedOutGrip() {
        continueAfterFailure = false
        let app = launchPaused()
        let matte = clips(app, named: "Color Matte").firstMatch
        XCTAssertTrue(matte.waitForExistence(timeout: 10))
        matte.tap()
        XCTAssertTrue(waitFor(10) { matte.isSelected })
        let grip = app.descendants(matching: .any)["videos.timeline.trim.out"]
        let end = app.buttons["videos.timeline.addEnd"]
        XCTAssertTrue(grip.waitForExistence(timeout: 10) && end.waitForExistence(timeout: 5))
        XCTAssertEqual(grip.frame.width, 48, accuracy: 0.5, "the grip is unchanged")
        XCTAssertGreaterThanOrEqual(end.frame.width, 44)
        XCTAssertFalse(end.frame.intersects(grip.frame), "the grip covers none of the tile: \(grip.frame) \(end.frame)")
        snap(app, "t9b-add-end-selected")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: end.frame.minX + 4, dy: end.frame.midY)).tap()
        let timecode = app.descendants(matching: .any)["videos.timecode"]
        XCTAssertTrue(waitFor(10) {
            let words = timecode.label.split(separator: " ")
            return words.count == 4 && words[1] == words[3]
        }, "the playhead at the end: \(timecode.label)")
        let mediaTab = app.buttons["videos.inspector.tab.media"]
        XCTAssertTrue(waitFor(10) { mediaTab.exists ? mediaTab.isSelected : app.buttons["videos.media.photos"].exists }, "Media opens")
    }

    /// A2 (spec §4.3): a clip picked on the timeline shows its handles on the paused preview, and the preview follows the
    /// timeline to the next clip, so the context bar and the handles act on the same clip.
    @MainActor
    func testTimelineSelectShowsPreviewHandles() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestNoSelection", "YES"])
        let box = app.descendants(matching: .any)["videos.preview.box"]
        let matte = clips(app, named: "Color Matte").firstMatch
        XCTAssertTrue(matte.waitForExistence(timeout: 10))
        XCTAssertFalse(box.exists, "nothing selected yet")
        matte.tap()
        XCTAssertTrue(waitFor(10) { matte.isSelected && box.exists && box.label == "Clip" }, "the matte's box: \(box.label)")
        XCTAssertTrue(app.descendants(matching: .any)["videos.preview.handle.rotate"].exists)
        XCTAssertTrue(app.buttons["videos.preview.keyframe"].exists)
        snap(app, UIDevice.current.userInterfaceIdiom == .pad ? "v3-timeline-select-handles-ipad" : "v3-timeline-select-handles")
        let title = clips(app, named: "Senko").firstMatch
        title.tap()
        XCTAssertTrue(waitFor(10) { title.isSelected && box.exists && box.label == "Senko" }, "the preview follows the timeline: \(box.label)")
        snap(app, "v3-timeline-select-title")
    }

    /// N1: the clip a project opens with is selected but shows no handles; tapping its (already highlighted) tile is a pick,
    /// so its handles show.
    @MainActor
    func testTapOnSelectedTileShowsHandles() {
        continueAfterFailure = false
        let app = launchPaused()
        let box = app.descendants(matching: .any)["videos.preview.box"]
        let selected = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND selected == true", "videos.timeline.clip."))
        XCTAssertTrue(waitFor(10) { selected.count == 1 }, "the project opens with one clip selected: \(selected.count)")
        XCTAssertFalse(box.exists, "the opening selection shows no handles")
        let tile = selected.firstMatch, name = tile.label.components(separatedBy: ",").first ?? ""
        tile.tap()
        XCTAssertTrue(waitFor(10) { box.exists }, "a tap on the selected tile shows its handles")
        XCTAssertTrue(box.label == name || box.label == "Clip", "the box is the tapped clip's: \(box.label) vs \(name)")
    }

    /// A3: on a phone the title's box is small (about 63 × 18 pt). The keyframe diamond sits clear of its corners, so a drag
    /// from the bottom-right corner scales the title and adds no keyframe.
    @MainActor
    func testCornerDragScalesSmallTitle() {
        continueAfterFailure = false
        let app = launchPaused()
        let box = tapTitle(app)
        let corner = app.descendants(matching: .any)["videos.preview.handle.bottomRight"]
        let diamond = app.buttons["videos.preview.keyframe"]
        XCTAssertTrue(corner.exists && diamond.exists)
        // The handle's 22 pt hit circle and the diamond's 44 pt square do not meet.
        let c = corner.frame.center, d = diamond.frame
        let gap = hypot(max(d.minX - c.x, 0, c.x - d.maxX), max(d.minY - c.y, 0, c.y - d.maxY))
        XCTAssertGreaterThanOrEqual(gap, 21.5, "diamond \(d) corner \(c)")
        snap(app, "v3-diamond-clear-of-corner")
        let before = box.frame
        let start = corner.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 50, dy: 14)))
        XCTAssertTrue(waitFor(10) { box.exists && box.frame.width > before.width + 20 }, "scaled: \(before.width) → \(box.frame.width)")
        XCTAssertTrue(waitFor(5) { diamond.exists })
        XCTAssertFalse(diamond.isSelected, "no keyframe was added")
        XCTAssertFalse(app.descendants(matching: .any)["videos.preview.path.dot"].exists, "position stays static")
        snap(app, "v3-corner-scaled")
    }

    /// Held 0.35 s and lifted in place, a clip opens its menu (Paste waits for a Cut or Copy); Delete removes the clip and one
    /// Undo brings it back.
    @MainActor
    func testLongPressMenuDeleteRemovesClip() {
        continueAfterFailure = false
        let app = launchPaused()
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(mattes.firstMatch.waitForExistence(timeout: 10))
        mattes.firstMatch.press(forDuration: 0.8)
        let delete = app.buttons["videos.menu.delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "the menu opened")
        for action in ["cut", "copy", "paste", "duplicate", "split", "delete"] { XCTAssertTrue(app.buttons["videos.menu.\(action)"].exists, action) }
        XCTAssertFalse(app.buttons["videos.menu.paste"].isEnabled, "nothing cut or copied yet")
        snap(app, "v3-menu-timeline")
        delete.tap()
        XCTAssertTrue(waitFor(10) { mattes.count == 0 }, "the matte is gone: \(mattes.count)")
        XCTAssertFalse(delete.exists, "the menu closed")
        let undo = app.buttons["videos.undo"]
        XCTAssertTrue(waitFor(10) { undo.isEnabled })
        undo.tap()
        XCTAssertTrue(waitFor(10) { mattes.count == 1 }, "one Undo brings it back")
    }

    /// Hold, then move: a move as before (one `timeline.move`), and no menu.
    @MainActor
    func testHoldThenMoveOpensNoMenu() {
        continueAfterFailure = false
        let app = launchPaused()
        let senko = clips(app, named: "Senko").firstMatch
        XCTAssertTrue(senko.waitForExistence(timeout: 10))
        let id = senko.identifier
        let start = senko.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 0)))
        let moved = app.descendants(matching: .any)[id]
        XCTAssertTrue(waitFor(10) { moved.exists && !moved.label.contains("starts 00:00:00,") }, "moved later: \(moved.label)")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertFalse(app.buttons["videos.menu.delete"].exists, "no menu after a move")
    }

    /// A slow nudge of about 9 points on the selected title, a pause and a lift: one move (one Undo puts it back), no menu.
    @MainActor
    func testPreviewNudgeThenHoldMovesWithoutMenu() {
        continueAfterFailure = false
        let app = launchPaused()
        let box = tapTitle(app)
        let before = box.frame
        let centre = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        centre.press(forDuration: 0.05, thenDragTo: centre.withOffset(CGVector(dx: 9, dy: 0)), withVelocity: XCUIGestureVelocity(30),
                     thenHoldForDuration: 0.8)
        XCTAssertTrue(waitFor(10) { box.exists && box.frame.midX > before.midX + 4 }, "moved \(before.midX) → \(box.frame.midX)")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertFalse(app.buttons["videos.menu.copy"].exists, "no menu after a move")
        let undo = app.buttons["videos.undo"], redo = app.buttons["videos.redo"]
        XCTAssertFalse(redo.isEnabled)
        undo.tap()
        XCTAssertTrue(waitFor(10) { redo.isEnabled && box.exists && abs(box.frame.midX - before.midX) < 2 },
                      "one Undo puts it back: \(box.frame.midX), was \(before.midX)")
    }

    /// Held in place on the selected title on the preview: its clip's menu, pointing at the box. Copy fills the clipboard,
    /// so the next menu offers Paste.
    @MainActor
    func testPreviewLongPressMenu() {
        continueAfterFailure = false
        let app = launchPaused()
        let box = tapTitle(app)
        box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        let copy = app.buttons["videos.menu.copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "the menu opened on the preview")
        XCTAssertFalse(app.buttons["videos.menu.paste"].isEnabled)
        snap(app, "v3-menu-preview")
        copy.tap()
        XCTAssertTrue(waitFor(10) { !copy.exists })
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(waitFor(10) { box.exists }, "the box is back")
        box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.8)
        let paste = app.buttons["videos.menu.paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        XCTAssertTrue(paste.isEnabled, "Paste after a Copy")
    }

    /// The New video sheet (VIDEOS_UI_SHOTS): + then New Video, tapped by coordinate (no queries while the menu is open).
    @MainActor
    func testNewVideoSheetShot() throws {
        guard Self.shots != nil else { throw XCTSkip("VIDEOS_UI_SHOTS not set") }
        let app = launch(slow: false, fixture: false)
        let add = app.buttons["videos.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        let center = add.frame.center
        add.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        shot("form-new-menu")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: center.x - 110, dy: center.y + 10)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        shot("form-new")
        XCTAssertTrue(app.descendants(matching: .any)["videos.panel.header"].waitForExistence(timeout: 10))
    }

    // MARK: Wide inspector (V4)

    /// The DEBUG probe's `key=value` pairs (`-videosUITestTimelineProbe YES`).
    @MainActor
    private func probe(_ app: XCUIApplication) -> [String: String] {
        let value = (app.descendants(matching: .any)["videos.debug.timelineState"].value as? String) ?? ""
        return Dictionary(value.split(separator: " ").compactMap { pair -> (String, String)? in
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return kv.count == 2 ? (kv[0], kv[1]) : nil
        }, uniquingKeysWith: { a, _ in a })
    }

    /// The open form's own way out, in the shell's panel, the inspector or a sheet: Close, or Cancel for a command.
    @MainActor
    private func formClose(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["studio.panel.close", "studio.panel.cancel"])).firstMatch
    }

    /// Scrolls the open form until `element` can be touched: its list is lazy, and shows a few rows at a time.
    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, line: UInt = #line) {
        let inspector = app.descendants(matching: .any)["videos.inspector"]
        for _ in 0..<30 where !(element.exists && element.isHittable) {
            let lists = app.collectionViews.allElementsBoundByIndex
            guard let list = inspector.exists ? lists.first(where: { inspector.frame.contains($0.frame.center) && $0.isHittable }) : lists.last(where: \.isHittable)
            else { break }
            dragUp(list)
        }
        XCTAssertTrue(element.exists, "\(element)", line: line)
    }

    /// Drags a list up by its leading margin: over a row the drag may start on a control (a menu), which doesn't scroll.
    @MainActor
    private func dragUp(_ list: XCUIElement) {
        func margin(_ dy: CGFloat) -> XCUICoordinate {
            list.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: dy)).withOffset(CGVector(dx: 8, dy: 0))
        }
        margin(0.85).press(forDuration: 0.1, thenDragTo: margin(0.3), withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Taps the DEBUG layout toggle.
    @MainActor
    private func toggleLayout(_ app: XCUIApplication) { app.buttons["videos.debug.toggleCompact"].tap() }

    /// The fixture, paused, in the wide arrangement on any simulator (`-videosDebugWideMinWidth 300`), its inspector 200
    /// points wide (`-videosDebugWideInspectorWidth 200`) so the folded Duo's 382-point editor fits it: the monitor keeps
    /// a real column (74 points) and nothing runs under the system side rail. `wide: false`: the seams are set but the
    /// test starts compact (`-videosUITestForceCompact YES`).
    @MainActor
    private func launchWide(_ extra: [String] = [], wide: Bool = true) -> XCUIApplication {
        let app = launchPaused(["-videosDebugWideMinWidth", "300", "-videosDebugWideInspectorWidth", "200"] + extra)
        if wide { XCTAssertTrue(app.descendants(matching: .any)["videos.inspector"].waitForExistence(timeout: 10), "wide shows the inspector") }
        return app
    }

    /// Wide: Effects opens its form in the inspector's Properties tab beside the preview (no sheet), Gaussian blur is
    /// picked there, and the timeline's clips stay in view and hittable.
    @MainActor
    func testWideFormOpensInInspector() {
        continueAfterFailure = false
        let app = launchWide()
        let inspector = app.descendants(matching: .any)["videos.inspector"]
        let effects = app.buttons["videos.tool.effects"]
        XCTAssertTrue(waitFor(10) { effects.isEnabled })
        effects.tap()
        let cancel = inspector.buttons["studio.panel.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "the form is in the inspector")
        XCTAssertTrue(app.buttons["videos.inspector.tab.properties"].isSelected, "a form selects Properties")
        XCTAssertEqual(app.buttons.matching(identifier: "studio.panel.cancel").count, 1, "no panel or sheet beside it")
        XCTAssertTrue(inspector.frame.contains(cancel.frame.center), "Cancel \(cancel.frame) inspector \(inspector.frame)")
        let menu = inspector.buttons["videos.form.effects.apply.effect"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let gaussian = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Gaussian blur")).firstMatch
        XCTAssertTrue(gaussian.waitForExistence(timeout: 5))
        gaussian.tap()
        XCTAssertTrue(waitFor(5) { ((menu.value as? String) ?? "").localizedCaseInsensitiveContains("Gaussian") }, "picked: \(String(describing: menu.value))")
        XCTAssertTrue(cancel.exists, "still in the inspector")
        let matte = clips(app, named: "Color Matte").firstMatch
        XCTAssertTrue(matte.exists && matte.isHittable, "the timeline stays in view: \(matte.frame)")
        snap(app, "v4-wide-form-inspector")
    }

    /// Wide: Media lists the import and create actions, Properties the selected clip, History the steps (one of them
    /// current).
    @MainActor
    func testWideInspectorTabsSwitch() {
        continueAfterFailure = false
        let app = launchWide()
        let any = app.descendants(matching: .any)
        let media = app.buttons["videos.inspector.tab.media"], properties = app.buttons["videos.inspector.tab.properties"]
        let history = app.buttons["videos.inspector.tab.history"]
        XCTAssertTrue(properties.isSelected, "Properties first")
        XCTAssertGreaterThanOrEqual(media.frame.height, 44)
        media.tap()
        XCTAssertTrue(waitFor(5) { media.isSelected })
        XCTAssertTrue(app.buttons["videos.mediaColumn.photos"].waitForExistence(timeout: 5), "Media lists the imports")
        properties.tap()
        XCTAssertTrue(waitFor(5) { properties.isSelected })
        XCTAssertTrue(any["videos.inspector.clip"].waitForExistence(timeout: 5), "Properties shows the selected clip")
        XCTAssertFalse(app.buttons["videos.mediaColumn.photos"].exists)
        history.tap()
        XCTAssertTrue(waitFor(5) { history.isSelected })
        let base = any["videos.history.row.0"].firstMatch
        XCTAssertTrue(base.waitForExistence(timeout: 5), "History lists the steps")
        // The fixture's own setup steps are listed too: one row, the last, is the current step.
        let current = any.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", "videos.history.row.", "Current step"))
        XCTAssertEqual(current.count, 1, "one current step")
        snap(app, "v4-wide-inspector-history")
    }

    /// Wide, nothing selected: Properties shows the project (name, size, frame rate, length and its settings); a clip
    /// selected shows its header (picture, name, place), then Sound, Timing (the Speed slider) and Effects.
    @MainActor
    func testWideInspectorProjectThenClipHeader() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestNoSelection", "YES"])
        let any = app.descendants(matching: .any)
        XCTAssertTrue(app.buttons["videos.inspector.tab.properties"].isSelected, "the fixture has clips: Properties")
        let project = any["videos.inspector.project"]
        XCTAssertTrue(project.waitForExistence(timeout: 10), "nothing selected: the project's summary")
        for row in ["name", "size", "frameRate", "length"] { XCTAssertTrue(any["videos.inspector.project.\(row)"].exists, row) }
        XCTAssertTrue(any["videos.inspector.project.size"].label.contains("1280 × 720"), any["videos.inspector.project.size"].label)
        snap(app, "t5-wide-project-summary")
        // The short inspector's list is lazy: scroll to its settings button.
        let settings = app.buttons["videos.inspector.project.settings"]
        for _ in 0..<4 where !(settings.exists && settings.isHittable) { project.swipeUp(velocity: .slow) }
        XCTAssertTrue(settings.exists && settings.isEnabled, "Project settings")
        // Its settings open in place (the project settings form), and closing it brings the summary back.
        settings.tap()
        XCTAssertTrue(any["videos.inspector"].buttons["studio.panel.cancel"].waitForExistence(timeout: 10), "the settings form in the inspector")
        formClose(app).tap()
        XCTAssertTrue(project.waitForExistence(timeout: 10), "closed: the summary again")
        let mattes = clips(app, named: "Color Matte")
        mattes.firstMatch.tap()
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.isSelected })
        let header = any["videos.clip.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 5), "the clip's header")
        XCTAssertTrue(header.label.contains("Color Matte") && header.label.contains("V1 · 00:00:00 – 00:06:00"), header.label)
        XCTAssertFalse(project.exists)
        // The short inspector's clip list is lazy: drag it a row at a time until each row is there.
        let list = any["videos.inspector.clip"]
        func reveal(_ element: XCUIElement) {
            for _ in 0..<12 where !(element.exists && element.isHittable) {
                list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                    .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)), withVelocity: .slow, thenHoldForDuration: 0.3)
            }
        }
        let speed = any["videos.clip.speed"]
        reveal(speed)
        XCTAssertTrue(speed.exists, "Speed is a slider")
        reveal(app.buttons["videos.clip.speedOptions"])
        XCTAssertTrue(app.buttons["videos.clip.speedOptions"].exists)
        reveal(app.buttons["videos.clip.askSenko"])
        XCTAssertTrue(app.buttons["videos.clip.askSenko"].exists, "Ask Senko stays in the clip's Properties")
        snap(app, "t5-wide-clip-header")
    }

    /// Wide: a new project (no clips) opens on Media, with Photos, Files and Record and the empty project media box;
    /// Properties shows the project.
    @MainActor
    func testWideNewProjectOpensOnMedia() {
        continueAfterFailure = false
        let app = launchWide()
        app.buttons["videos.editor.done"].tap()
        let add = app.buttons["videos.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "the project list")
        add.tap()
        app.buttons["videos.add.new"].tap()
        let create = app.buttons["videos.new.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()
        XCTAssertTrue(app.descendants(matching: .any)["videos.inspector"].waitForExistence(timeout: 15), "wide")
        let media = app.buttons["videos.inspector.tab.media"]
        XCTAssertTrue(waitFor(10) { media.isSelected }, "a new project opens on Media")
        for id in ["photos", "files", "record"] {
            let tile = app.buttons["videos.mediaColumn.\(id)"]
            XCTAssertTrue(tile.waitForExistence(timeout: 5), id)
            XCTAssertGreaterThanOrEqual(tile.frame.height, 44, id)
        }
        XCTAssertEqual(app.buttons["videos.mediaColumn.record"].label, "Record voice-over")
        XCTAssertTrue(app.descendants(matching: .any)["videos.mediaColumn.empty"].exists, "the empty box")
        snap(app, "t5-wide-new-project-media")
        app.buttons["videos.inspector.tab.properties"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["videos.inspector.project"].waitForExistence(timeout: 5), "the project's summary")
        snap(app, "t5-wide-new-project-properties")
    }

    /// Landscape (the 400-point seam): no context bar; Split, Duplicate and Delete on the timeline's toolbar, and the
    /// rail's Clip opens the Clip list with Speed.
    @MainActor
    func testLandscapeClipActionsOnToolbar() {
        continueAfterFailure = false
        let app = launchPaused(["-videosUITestResizeToggle", "YES"])
        app.buttons["videos.debug.resize"].tap()
        let strip = app.descendants(matching: .any)["videos.tools"]
        XCTAssertTrue(waitFor(10) { strip.frame.height > strip.frame.width }, "landscape: the tool rail")
        let mattes = clips(app, named: "Color Matte")
        if !mattes.firstMatch.isSelected { mattes.firstMatch.tap() }
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.isSelected })
        XCTAssertFalse(app.descendants(matching: .any)["videos.context"].exists, "no context bar in landscape")
        for action in ["split", "duplicate", "delete"] { XCTAssertTrue(app.buttons["videos.timeline.\(action)"].waitForExistence(timeout: 5), action) }
        snap(app, "t5-landscape-toolbar")
        app.buttons["videos.tool.clip"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["videos.clip.header"].waitForExistence(timeout: 10), "the Clip sheet")
        XCTAssertTrue(app.descendants(matching: .any)["videos.clip.speed"].exists, "Speed in the Clip list")
        snap(app, "t5-landscape-clip-sheet")
    }

    /// Phone: the Media sheet has the Import from tiles; the Clip sheet the header, Sound, Timing and Effects.
    @MainActor
    func testPhoneMediaAndClipSheets() {
        continueAfterFailure = false
        let app = launchPaused()
        app.buttons["videos.tool.media"].tap()
        for id in ["photos", "files", "record"] { XCTAssertTrue(app.buttons["videos.media.\(id)"].waitForExistence(timeout: 5), id) }
        snap(app, "t5-phone-media-sheet")
        app.buttons["videos.panel.close"].tap()
        XCTAssertTrue(waitFor(10) { !app.buttons["videos.media.photos"].exists })
        let mattes = clips(app, named: "Color Matte")
        if !mattes.firstMatch.isSelected { mattes.firstMatch.tap() }
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.isSelected })
        app.buttons["videos.tool.clip"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["videos.clip.header"].waitForExistence(timeout: 10))
        reveal(app.descendants(matching: .any)["videos.clip.speed"], in: app)
        snap(app, "t5-phone-clip-sheet")
    }

    /// Wide: the Media tool gives way to the inspector's Media tab; History is a tab, not a row of the Project menu.
    @MainActor
    func testWideHasNoMediaTool() {
        continueAfterFailure = false
        let app = launchWide()
        XCTAssertTrue(app.buttons["videos.inspector.tab.media"].exists)
        XCTAssertFalse(app.buttons["videos.tool.media"].exists, "no Media tool in wide")
        XCTAssertTrue(app.buttons["videos.tool.clip"].exists && app.buttons["videos.tool.effects"].exists)
    }

    /// Audio gain open in the inspector with 6 typed (not committed: no return), then the layout goes compact (DEBUG
    /// `videos.debug.toggleCompact`): the same form is in the panel and its field still reads 6.
    @MainActor
    func testFormSurvivesWideToCompact() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES"])
        let any = app.descendants(matching: .any), inspector = any["videos.inspector"]
        // Wide has no context bar: the clip's Properties open Audio gain (the bar's Volume).
        app.buttons["videos.inspector.tab.properties"].tap()
        let volume = inspector.buttons["Audio gain"]
        XCTAssertTrue(inspector.descendants(matching: .any)["videos.inspector.clip"].waitForExistence(timeout: 10))
        // The row sits low in the clip's list (a lazy list: it exists once scrolled to).
        for _ in 0..<6 where !(volume.exists && volume.isHittable) { inspector.swipeUp(velocity: .slow) }
        XCTAssertTrue(waitFor(10) { volume.isEnabled && volume.isHittable }, "Audio gain in the clip's Properties")
        volume.tap()
        let field = app.textFields["videos.form.clip.audioGain.db.value"]
        XCTAssertTrue(inspector.buttons["studio.panel.cancel"].waitForExistence(timeout: 10), "the form opens in the inspector")
        reveal(field, in: app)
        field.tap()
        XCTAssertTrue(waitFor(5) { app.keyboards.count > 0 })
        let shown = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: shown.count + 2) + "6")
        XCTAssertTrue(waitFor(5) { (field.value as? String) == "6" }, "typed: \(String(describing: field.value))")
        toggleLayout(app)
        XCTAssertTrue(waitFor(10) { !inspector.exists }, "compact: no inspector")
        XCTAssertTrue(any["videos.panel.clip.audioGain"].waitForExistence(timeout: 10), "the form is in the panel")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(waitFor(5) { ((field.value as? String) ?? "").hasPrefix("6") }, "the typing survives: \(String(describing: field.value))")
        snap(app, "v4-form-wide-to-compact")
    }

    /// A form in wide with a change to lose: the tool column is disabled (not just untouchable), so VoiceOver cannot activate
    /// it either; with nothing to lose it stays live. The media list and the clip's actions wait for any form.
    @MainActor
    func testGatedToolsAreDisabledForVoiceOver() {
        continueAfterFailure = false
        let app = launchWide()
        let split = app.buttons["videos.tool.split"], inspector = app.descendants(matching: .any)["videos.inspector"]
        XCTAssertTrue(waitFor(10) { split.isEnabled }, "live with no form")
        app.buttons["videos.tool.effects"].tap()
        XCTAssertTrue(formClose(app).waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(5) { split.isEnabled }, "nothing to lose yet")
        inspector.buttons["videos.form.effects.apply.effect"].tap()
        let gaussian = app.buttons.matching(NSPredicate(format: "label ==[c] %@", "Gaussian blur")).firstMatch
        XCTAssertTrue(gaussian.waitForExistence(timeout: 5))
        gaussian.tap()
        XCTAssertTrue(waitFor(5) { !split.isEnabled }, "a change waits for Cancel or Apply")
        app.buttons["videos.inspector.tab.media"].tap()
        XCTAssertFalse(app.buttons["videos.mediaColumn.photos"].isEnabled, "and the media list")
        app.buttons["videos.inspector.tab.properties"].tap()
        formClose(app).tap()
        XCTAssertTrue(waitFor(10) { split.isEnabled }, "closing the form brings them back")
        XCTAssertTrue(app.buttons["videos.inspector.tab.properties"].isSelected, "the tab is kept")
        XCTAssertTrue(app.descendants(matching: .any)["videos.inspector.clip"].waitForExistence(timeout: 5), "Properties returns to the clip")
        // Editing tools gate the timeline toolbar's clip actions, and lose nothing when another tool takes their place.
        let duplicate = app.buttons["videos.timeline.duplicate"]
        XCTAssertTrue(waitFor(5) { duplicate.isEnabled })
        app.buttons["videos.tool.tools"].tap()
        XCTAssertTrue(app.buttons["studio.panel.close"].waitForExistence(timeout: 10), "the tools are in the inspector")
        XCTAssertTrue(waitFor(5) { !duplicate.isEnabled && split.isEnabled }, "the tools gate the toolbar alone")
        formClose(app).tap()
        XCTAssertTrue(waitFor(10) { duplicate.isEnabled }, "Close brings it back")
    }

    /// Wide: Editing tools › All editing commands › a command opened in the inspector, then compact: the panel shows the
    /// same form.
    @MainActor
    func testToolsPushedFormSurvivesWideToCompact() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES"])
        let inspector = app.descendants(matching: .any)["videos.inspector"]
        app.buttons["videos.tool.tools"].tap()
        XCTAssertTrue(app.buttons["studio.panel.close"].waitForExistence(timeout: 10))
        let all = app.descendants(matching: .any)["videos.tools.page.allCommands"].firstMatch
        // The list is lazy in the short inspector: scroll until the row is there.
        // Swipe only until the row is loaded (the list's end holds Import a timeline, which a swipe could tap); the tap
        // scrolls it into view.
        // The tools' own list: the one inside the inspector's frame.
        let list = inspector.collectionViews.allElementsBoundByIndex.first { inspector.frame.contains($0.frame.center) }
        XCTAssertNotNil(list)
        // A row at a time (a swipe's momentum carries the short list past the row).
        for _ in 0..<30 where !(all.exists && all.isHittable) {
            guard let list else { break }
            dragUp(list)
        }
        XCTAssertTrue(all.exists, "All editing commands")
        all.tap()
        XCTAssertTrue(app.buttons["studio.panel.back"].waitForExistence(timeout: 10), "the page shows in place, in the inspector")
        XCTAssertTrue(inspector.frame.contains(app.buttons["studio.panel.back"].frame.center))
        // The first command in the list (in place of the list, the form).
        // The lists under the page are still there, out of reach.
        XCTAssertTrue(waitFor(10) { inspector.cells.allElementsBoundByIndex.contains(where: \.isHittable) })
        // By its top: the short inspector may cut the row.
        inspector.cells.allElementsBoundByIndex.first(where: \.isHittable)?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        let form = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.panel.tools/cmd:")).firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 10), "the form is in the inspector")
        XCTAssertTrue(inspector.frame.contains(form.frame.center))
        let id = form.identifier
        toggleLayout(app)
        XCTAssertTrue(waitFor(10) { !inspector.exists }, "compact")
        XCTAssertTrue(app.descendants(matching: .any)[id].waitForExistence(timeout: 10), "the panel shows the same form \(id)")
        XCTAssertTrue(app.buttons["studio.panel.cancel"].isHittable)
        snap(app, "v4-tools-pushed-compact")
    }

    /// Wide: Editing tools › Keyframe graph with a keyframe chosen and its frame moved but not applied (the
    /// page's choices once lived in view state). Another inspector tab, then compact, keep the keyframe and the unapplied frame.
    @MainActor
    func testToolsKeyframeDraftSurvivesTabAndWideToCompact() {
        continueAfterFailure = false
        // The fixture's matte selected with a Tint, its Effect controls open: closed, the clip stays selected.
        let app = launchWide(["-videosUITestLayoutToggle", "YES", "-videosUITestOpen", "effects.setParam"])
        let any = app.descendants(matching: .any), inspector = any["videos.inspector"]
        let close = app.buttons["studio.panel.cancel"]
        XCTAssertTrue(close.waitForExistence(timeout: 30)); close.tap()
        let toolsButton = app.buttons["videos.tool.tools"]
        XCTAssertTrue(waitFor(10) { toolsButton.isEnabled }); toolsButton.tap()
        XCTAssertTrue(app.buttons["studio.panel.close"].waitForExistence(timeout: 10))
        let page = any["videos.tools.page.keyframes"].firstMatch
        reveal(page, in: app); page.tap()
        XCTAssertTrue(app.buttons["studio.panel.back"].waitForExistence(timeout: 10), "the page in place, in the inspector")
        let add = app.buttons["videos.tools.keyframes.add"]
        reveal(add, in: app)
        XCTAssertTrue(waitFor(10) { add.isEnabled }); add.tap()
        // Its row is "Source frame <n>" (`videos.tools.keyframes.key.<n>`), n the playhead's source frame.
        let key = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.tools.keyframes.key.")).firstMatch
        XCTAssertTrue(waitFor(10) { key.exists }, "a keyframe at the playhead")
        reveal(key, in: app); key.tap()
        let field = app.textFields["videos.tools.keyframes.frame"], next = app.buttons["videos.tools.keyframes.frame.next"]
        reveal(next, in: app)
        let chosen = (field.value as? String) ?? ""
        for _ in 0..<3 { next.tap() }
        XCTAssertTrue(waitFor(5) { (field.value as? String) != chosen }, "moved from \(chosen)")
        let moved = (field.value as? String) ?? ""
        app.buttons["videos.inspector.tab.media"].tap()
        XCTAssertTrue(waitFor(5) { !field.exists })
        app.buttons["videos.inspector.tab.properties"].tap()
        XCTAssertTrue(app.buttons["studio.panel.back"].waitForExistence(timeout: 10), "the page again")
        // The new host starts at the top of the page: scroll down to the keyframe's fields.
        reveal(next, in: app)
        XCTAssertTrue(field.exists, "another tab keeps the chosen keyframe")
        XCTAssertEqual(field.value as? String, moved, "and its unapplied frame")
        toggleLayout(app)
        XCTAssertTrue(waitFor(10) { !inspector.exists }, "compact")
        XCTAssertTrue(app.buttons["studio.panel.back"].waitForExistence(timeout: 10), "the page in the panel")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        reveal(next, in: app)
        XCTAssertTrue(field.exists, "the panel shows the same keyframe")
        XCTAssertTrue(waitFor(5) { (field.value as? String) == moved }, "its unapplied frame: \(String(describing: field.value))")
        snap(app, "v4-tools-keyframe-draft-compact")
    }

    /// The Title panel's Text typed in one layout and finished in the other: one typing session, so one Undo takes all of
    /// it back. `startCompact`: compact → wide (else wide → compact); the layout goes back to compact for Undo.
    @MainActor
    private func titleTypingSurvivesModeChange(startCompact: Bool) {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES", "-videosUITestTimelineProbe", "YES", "-videosUITestOpen", "title"]
                             + (startCompact ? ["-videosUITestForceCompact", "YES"] : []), wide: !startCompact)
        let field = app.textFields["videos.panel.title.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        let original = (field.value as? String) ?? ""
        XCTAssertFalse(original.isEmpty)
        field.tap()
        XCTAssertTrue(waitFor(5) { app.keyboards.count > 0 })
        field.typeText("AB")
        XCTAssertTrue(waitFor(5) { ((field.value as? String) ?? "").contains("AB") }, "typed: \(String(describing: field.value))")
        let inspector = app.descendants(matching: .any)["videos.inspector"]
        let session = probe(app)["typing"] ?? "none"
        XCTAssertNotEqual(session, "none", "typing in a session")
        toggleLayout(app)
        XCTAssertTrue(waitFor(10) { inspector.exists == startCompact }, "the layout changed")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(probe(app)["typing"], session, "the same typing session")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(5) { app.keyboards.count > 0 }, "the field has the keyboard again")
        field.typeText("C")
        XCTAssertTrue(waitFor(5) { ((field.value as? String) ?? "").contains("ABC") }, "kept typing: \(String(describing: field.value))")
        field.typeText("\n")
        if startCompact { toggleLayout(app); XCTAssertTrue(waitFor(10) { !inspector.exists }) }
        let undo = app.buttons["videos.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10)); XCTAssertTrue(waitFor(10) { undo.isEnabled })
        undo.tap()
        XCTAssertTrue(waitFor(10) { (field.value as? String) == original }, "one Undo takes the whole typing back: \(String(describing: field.value))")
    }

    @MainActor
    func testTitleTypingSurvivesWideToCompact() { titleTypingSurvivesModeChange(startCompact: false) }

    @MainActor
    func testTitleTypingSurvivesCompactToWide() { titleTypingSurvivesModeChange(startCompact: true) }

    /// Compact → wide with Effect controls on a point effect (Spherize): the crosshair stays on the preview (read from the
    /// model through the DEBUG probe, as the folded Duo's wide monitor is 18 points wide).
    @MainActor
    func testPointsSurviveCompactToWide() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES", "-videosUITestForceCompact", "YES", "-videosUITestOpen", "effects.setParam",
                              "-videosUITestEffect", "spherize", "-videosUITestTimelineProbe", "YES"], wide: false)
        // The model's preview shape (the probe): the folded Duo's wide monitor is too narrow to draw the crosshair.
        XCTAssertTrue(waitFor(30) { probe(app)["shape"] == "point" }, "the crosshair shows: \(probe(app))")
        toggleLayout(app)
        XCTAssertTrue(app.descendants(matching: .any)["videos.inspector"].waitForExistence(timeout: 10), "wide")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(probe(app)["shape"], "point", "the crosshair stays")
        XCTAssertTrue(app.descendants(matching: .any)["videos.inspector"].buttons["studio.panel.cancel"].exists, "the form is inline")
    }

    /// Compact → wide with Mask controls: the mask stays drawn on the preview.
    @MainActor
    func testMaskSurvivesCompactToWide() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES", "-videosUITestForceCompact", "YES", "-videosUITestOpen", "masks.set",
                              "-videosUITestTimelineProbe", "YES"], wide: false)
        XCTAssertTrue(app.descendants(matching: .any)["videos.preview.mask.path"].waitForExistence(timeout: 30), "the mask shows")
        XCTAssertEqual(probe(app)["shape"], "mask")
        toggleLayout(app)
        XCTAssertTrue(app.descendants(matching: .any)["videos.inspector"].waitForExistence(timeout: 10), "wide")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(probe(app)["shape"], "mask", "the mask stays")
        XCTAssertTrue(app.descendants(matching: .any)["videos.preview.mask.path"].exists, "and is drawn")
    }

    /// Wide → compact with Effect controls on a point effect: the crosshair stays.
    @MainActor
    func testPointsSurviveWideToCompact() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES", "-videosUITestOpen", "effects.setParam", "-videosUITestEffect", "spherize",
                              "-videosUITestTimelineProbe", "YES"])
        XCTAssertTrue(waitFor(30) { probe(app)["shape"] == "point" }, "the crosshair shows: \(probe(app))")
        toggleLayout(app)
        XCTAssertTrue(waitFor(10) { !app.descendants(matching: .any)["videos.inspector"].exists }, "compact")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(probe(app)["shape"], "point", "the crosshair stays")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.preview.point.")).firstMatch.exists,
                      "and is drawn on the compact monitor")
    }

    /// Wide → compact with Mask controls: the mask stays.
    @MainActor
    func testMaskSurvivesWideToCompact() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES", "-videosUITestOpen", "masks.set", "-videosUITestTimelineProbe", "YES"])
        XCTAssertTrue(waitFor(30) { probe(app)["shape"] == "mask" }, "the mask shows: \(probe(app))")
        toggleLayout(app)
        XCTAssertTrue(waitFor(10) { !app.descendants(matching: .any)["videos.inspector"].exists }, "compact")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(probe(app)["shape"], "mask", "the mask stays")
        XCTAssertTrue(app.descendants(matching: .any)["videos.preview.mask.path"].exists, "and is drawn on the compact monitor")
    }

    /// Mask controls closed, then Effect controls on a point effect opened right away (wide: Properties returns to the
    /// clip, whose Effect controls is a tap away): the closed form's teardown never clears the new form's crosshair.
    @MainActor
    func testClosingMaskKeepsTheNextFormsPoints() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestOpen", "masks.set", "-videosUITestEffect", "spherize", "-videosUITestTimelineProbe", "YES"])
        XCTAssertTrue(waitFor(30) { probe(app)["shape"] == "mask" }, "the mask shows: \(probe(app))")
        formClose(app).tap()
        XCTAssertTrue(waitFor(10) { probe(app)["shape"] == "none" }, "closing takes the mask away: \(probe(app))")
        let list = app.descendants(matching: .any)["videos.inspector.clip"]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "Properties returns to the clip")
        let controls = app.buttons["Effect controls"]
        for _ in 0..<12 where !(controls.exists && controls.isHittable) {
            dragUp(list)
        }
        XCTAssertTrue(controls.exists && controls.isHittable, "Effect controls")
        controls.tap()
        XCTAssertTrue(waitFor(10) { probe(app)["shape"] == "point" }, "Effect controls shows the crosshair: \(probe(app))")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(probe(app)["shape"], "point", "and keeps it")
    }

    /// The eyedropper armed in the inspector, then compact: still armed, and a tap on the (now full) monitor picks.
    @MainActor
    func testEyedropperSurvivesWideToCompact() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES", "-videosUITestOpen", "effects.setParam", "-videosUITestTimelineProbe", "YES"])
        let dropper = app.buttons["videos.form.effects.setParam.black.eyedropper"]
        XCTAssertTrue(formClose(app).waitForExistence(timeout: 30))
        reveal(dropper, in: app)
        dropper.tap()
        XCTAssertTrue(waitFor(5) { probe(app)["sampling"] != "none" }, "armed: \(probe(app))")
        let armed = probe(app)["sampling"]
        toggleLayout(app)
        XCTAssertTrue(waitFor(10) { !app.descendants(matching: .any)["videos.inspector"].exists }, "compact")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(probe(app)["sampling"], armed, "still armed")
        app.descendants(matching: .any)["videos.monitor"].coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7)).tap()
        XCTAssertTrue(waitFor(5) { probe(app)["sampling"] == "none" }, "the tap picked and disarmed")
        XCTAssertTrue(waitFor(5) { app.buttons["studio.panel.apply"].isEnabled }, "the picked color is a change to apply")
    }

    /// The eyedropper armed in the compact panel, then wide: still armed.
    @MainActor
    func testEyedropperSurvivesCompactToWide() {
        continueAfterFailure = false
        let app = launchWide(["-videosUITestLayoutToggle", "YES", "-videosUITestForceCompact", "YES", "-videosUITestOpen", "effects.setParam",
                              "-videosUITestTimelineProbe", "YES"], wide: false)
        let dropper = app.buttons["videos.form.effects.setParam.black.eyedropper"]
        XCTAssertTrue(formClose(app).waitForExistence(timeout: 30))
        reveal(dropper, in: app)
        dropper.tap()
        XCTAssertTrue(waitFor(5) { probe(app)["sampling"] != "none" }, "armed: \(probe(app))")
        let armed = probe(app)["sampling"]
        toggleLayout(app)
        XCTAssertTrue(app.descendants(matching: .any)["videos.inspector"].waitForExistence(timeout: 10), "wide")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(probe(app)["sampling"], armed, "still armed")
    }

    // MARK: History (V4)

    /// The fixture closed and opened again from the list: History is per editor session, so it starts at "Opened".
    @MainActor
    private func reopenFixture(_ app: XCUIApplication) {
        let close = app.buttons["videos.editor.done"]
        XCTAssertTrue(close.waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor(15) { close.isEnabled })
        close.tap()
        let project = app.buttons["videos.project.Transport fixture"]
        XCTAssertTrue(project.waitForExistence(timeout: 15))
        XCTAssertTrue(waitFor(10) { project.isEnabled })
        project.tap()
        XCTAssertTrue(app.buttons["videos.transport.play"].waitForExistence(timeout: 30))
        XCTAssertTrue(waitFor(15) { app.buttons["videos.tool.tools"].isEnabled })
    }

    /// The bar's title opens the Project menu.
    @MainActor
    private func openProjectMenu(_ app: XCUIApplication, line: UInt = #line) {
        let title = app.buttons["videos.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), line: line)
        title.tap()
        XCTAssertTrue(app.textFields["videos.projectMenu.name"].waitForExistence(timeout: 5), "the Project menu opens", line: line)
    }

    /// The open Project menu's row or tile `id`, scrolled into reach.
    @MainActor
    private func projectMenuRow(_ id: String, in app: XCUIApplication, line: UInt = #line) -> XCUIElement {
        let row = app.buttons[id]
        XCTAssertTrue(row.waitForExistence(timeout: 5), id, line: line)
        for _ in 0..<4 where !row.isHittable { app.swipeUp(velocity: .slow) }
        return row
    }

    @MainActor
    private func closeProjectMenu(_ app: XCUIApplication, line: UInt = #line) {
        let close = app.buttons["videos.projectMenu.close"]
        // Wide: a popover, which a tap outside closes.
        if close.exists { close.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap() }
        XCTAssertTrue(app.textFields["videos.projectMenu.name"].waitForNonExistence(timeout: 5), line: line)
    }

    /// Rows by id among any elements: the current one is a selected row, not a button.
    private func historyRow(_ app: XCUIApplication, _ index: Int) -> XCUIElement {
        app.descendants(matching: .any)["videos.history.row.\(index)"].firstMatch
    }

    @MainActor
    private func openHistory(_ app: XCUIApplication) {
        XCTAssertTrue(waitFor(15) { app.buttons["videos.tool.tools"].isEnabled }, "no work is running")
        openProjectMenu(app)
        projectMenuRow("videos.menu.history", in: app).tap()
        XCTAssertTrue(historyRow(app, 0).waitForExistence(timeout: 5))
    }

    /// A freshly opened project: the sheet lists only the base row, and it is the current one.
    @MainActor
    func testHistoryEmptyAfterOpen() {
        continueAfterFailure = false
        let app = launch(slow: false)
        reopenFixture(app)
        openHistory(app)
        let base = historyRow(app, 0)
        XCTAssertEqual(base.label, "Opened")
        XCTAssertTrue(base.isSelected, "the base row is the current step")
        XCTAssertFalse(historyRow(app, 1).exists, "no steps yet")
        snap(app, "v4-history-empty")
        app.buttons["videos.history.done"].tap()
        XCTAssertTrue(waitFor(5) { !historyRow(app, 0).exists })
    }

    /// Two splits, then History › the first split: the second is undone in one jump (greyed, still listed), the timeline
    /// loses the clip it made, and Redo can bring it back.
    @MainActor
    func testHistorySheetJumpsBack() {
        continueAfterFailure = false
        let app = launch(slow: false)
        reopenFixture(app)
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(mattes.firstMatch.waitForExistence(timeout: 10))
        mattes.firstMatch.tap()
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.isSelected })
        let tiles = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.timeline.clip."))
        let split = app.buttons["videos.tool.split"], next = app.buttons["videos.transport.next"]
        let start = tiles.count
        XCTAssertTrue(waitFor(10) { split.isEnabled }); split.tap()
        XCTAssertTrue(waitFor(15) { tiles.count > start }, "first split: \(tiles.count)")
        let afterOne = tiles.count
        for _ in 0..<6 { XCTAssertTrue(waitFor(10) { next.isEnabled }); next.tap() }
        XCTAssertTrue(waitFor(10) { split.isEnabled }); split.tap()
        XCTAssertTrue(waitFor(15) { tiles.count > afterOne }, "second split: \(tiles.count)")

        openHistory(app)
        let first = historyRow(app, 1), second = historyRow(app, 2)
        XCTAssertEqual([historyRow(app, 0).label, first.label, second.label], ["Opened", "Split", "Split"])
        XCTAssertTrue(second.isSelected, "the last split is the current step")
        snap(app, "v4-history-sheet")
        first.tap()
        XCTAssertTrue(waitFor(15) { first.isSelected }, "the first split is current")
        XCTAssertTrue(second.exists, "the undone step stays listed")
        XCTAssertEqual(second.value as? String, "Undone")
        snap(app, "v4-history-jumped")
        app.buttons["videos.history.done"].tap()
        XCTAssertTrue(waitFor(15) { tiles.count == afterOne }, "one clip fewer: \(tiles.count)")
        XCTAssertTrue(waitFor(10) { app.buttons["videos.redo"].isEnabled }, "Redo brings the second split back")
    }

    // MARK: Tabletop (V4)

    /// The paused fixture on a half-open fold: debug posture `partiallyOpen`, and `-videosDebugTabletopAnyWindow` takes
    /// the crease as the window's midline on whichever display shows (the Duo simulator boots folded; the iPad's crease
    /// runs across its middle). Returns the crease's y on screen.
    @MainActor
    private func launchTabletop(_ extra: [String] = []) -> (XCUIApplication, CGFloat) {
        XCUIDevice.shared.orientation = .portrait
        let app = launchPaused(["-debug.hingePosture", "partiallyOpen", "-videosDebugTabletopAnyWindow", "YES",
                                "-videosUITestTimelineProbe", "YES"] + extra)
        XCTAssertTrue(waitFor(10) { probe(app)["mode"] == "tabletop" }, "tabletop: \(probe(app))")
        return (app, app.windows.firstMatch.frame.midY)
    }

    /// Tabletop: the monitor fills the upright half and ends 8 points above the crease; the timeline panel starts 8 below
    /// it, so a selected title's handles never reach the hinge.
    @MainActor
    func testTabletopKeepsHandlesOffTheCrease() {
        continueAfterFailure = false
        let (app, crease) = launchTabletop()
        _ = tapTitle(app)
        let any = app.descendants(matching: .any)
        let monitor = any["videos.monitor"].frame, panel = any["videos.timeline.panel"].frame
        XCTAssertLessThanOrEqual(monitor.maxY, crease - 8 + 0.5, "monitor \(monitor) crease \(crease)")
        XCTAssertGreaterThanOrEqual(monitor.height, 120, "the monitor fills the upright half: \(monitor)")
        XCTAssertGreaterThanOrEqual(panel.minY, crease + 8 - 0.5, "timeline panel \(panel) crease \(crease)")
        XCTAssertGreaterThanOrEqual(app.buttons["videos.transport.play"].frame.minY, crease + 8 - 0.5, "the transport lies on the flat half")
        XCTAssertGreaterThanOrEqual(any["videos.tools"].frame.minY, crease + 8 - 0.5, "the tool strip lies on the flat half")
        let handles = any.matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.preview.handle."))
        XCTAssertGreaterThanOrEqual(handles.count, 5, "the title's handles show")
        for handle in handles.allElementsBoundByIndex {
            XCTAssertLessThanOrEqual(handle.frame.maxY, crease - 8 + 0.5, "\(handle.identifier) \(handle.frame) crease \(crease)")
        }
        XCTAssertEqual(probe(app)["mode"], "tabletop")
        snap(app, "v4-tabletop-title")
    }

    /// Tabletop with the keyboard up (`-videosDebugKeyboardHeight 300`, the Duo's hardware keyboard raises none): typing a
    /// title on the preview keeps the arrangement, and the field stays in view above the keyboard.
    @MainActor
    func testTabletopKeyboardKeepsMode() {
        continueAfterFailure = false
        let (app, crease) = launchTabletop(["-videosDebugKeyboardHeight", "300"])
        _ = tapTitle(app)
        // A tap on the selected title types it once the double-tap window passes.
        picturePoint(app, x: 746, y: 334).tap()
        let field = app.textFields["videos.preview.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the title is typed on the preview")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(probe(app)["mode"], "tabletop", "typing keeps tabletop")
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(field.isHittable, "the field is in view: \(field.frame)")
        XCTAssertGreaterThanOrEqual(field.frame.minY, window.minY, "field \(field.frame)")
        XCTAssertLessThanOrEqual(field.frame.maxY, window.maxY - 300, "the field sits above the keyboard: \(field.frame)")
        XCTAssertNotEqual(probe(app)["typing"], "none", "a typing session is open")
        // Nothing of the flat half lies over the preview being typed on.
        let any = app.descendants(matching: .any), monitor = any["videos.monitor"].frame
        XCTAssertTrue(monitor.contains(field.frame.center), "field \(field.frame) on the monitor \(monitor)")
        XCTAssertLessThanOrEqual(monitor.maxY, crease - 8 + 0.5, "monitor \(monitor) crease \(crease)")
        for flat in [any["videos.timeline.panel"].frame, app.buttons["videos.transport.play"].frame] {
            XCTAssertGreaterThanOrEqual(flat.minY, monitor.maxY, "\(flat) stays below the monitor \(monitor)")
        }
        XCTAssertFalse(any["videos.tools"].exists, "the strip gives the keyboard its room")
        snap(app, "v4-tabletop-typing")
    }

    /// Tabletop: a form is in the panel on the flat half, whole under the crease and over the strip.
    @MainActor
    func testTabletopFormStaysBelowCrease() {
        continueAfterFailure = false
        let (app, crease) = launchTabletop()
        let audio = app.buttons["videos.tool.audio"]
        XCTAssertTrue(waitFor(10) { audio.isEnabled })
        audio.tap()
        let any = app.descendants(matching: .any), panel = any["videos.panel.mixer.setStrip"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "the Audio form is in the panel")
        XCTAssertGreaterThanOrEqual(panel.frame.minY, crease + 8 - 0.5, "panel \(panel.frame) crease \(crease)")
        XCTAssertLessThanOrEqual(any["videos.monitor"].frame.maxY, crease - 8 + 0.5)
        XCTAssertLessThanOrEqual(panel.frame.maxY, any["videos.tools"].frame.minY + 0.5, "the strip stays in reach")
        XCTAssertEqual(probe(app)["mode"], "tabletop")
        snap(app, "v4-tabletop-form-panel")
    }

    /// Tabletop: Project settings opens as a sheet no taller than the flat half, so its top stays 8 below the crease and the
    /// whole monitor shows above it (the sheet's height is measured from the screen's bottom, past the area's safe inset).
    @MainActor
    func testTabletopSettingsSheetStaysBelowCrease() {
        continueAfterFailure = false
        let (app, crease) = launchTabletop(["-videosUITestOpen", "sequence.settings"])
        let any = app.descendants(matching: .any), sheet = any["videos.debug.formSheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 30), "the settings open as a sheet")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let top = sheet.frame.minY, monitor = any["videos.monitor"].frame
        XCTAssertGreaterThanOrEqual(top, crease + 8 - 0.5, "sheet top \(top) crease \(crease) \(String(describing: sheet.value))")
        XCTAssertLessThanOrEqual(monitor.maxY, top, "the monitor \(monitor) shows whole above the sheet")
        XCTAssertEqual(probe(app)["mode"], "tabletop")
        snap(app, "v4-tabletop-form")
    }

    /// Tabletop: History (the Project menu's) opens as a sheet no taller than the flat half (V4 final review M3), its top 8 below
    /// the crease and the whole monitor above it.
    @MainActor
    func testTabletopHistorySheetStaysBelowCrease() {
        continueAfterFailure = false
        let (app, crease) = launchTabletop(["-videosUITestOpen", "history"])
        XCTAssertTrue(historyRow(app, 0).waitForExistence(timeout: 10), "History opens")
        let any = app.descendants(matching: .any), sheet = any["videos.debug.historySheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the History sheet's probe")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let top = sheet.frame.minY, monitor = any["videos.monitor"].frame
        XCTAssertGreaterThanOrEqual(top, crease + 8 - 0.5, "sheet top \(top) crease \(crease) \(String(describing: sheet.value))")
        XCTAssertLessThanOrEqual(monitor.maxY, top, "the monitor \(monitor) shows whole above the sheet")
        XCTAssertEqual(probe(app)["mode"], "tabletop")
        snap(app, "v4-tabletop-history-sheet")
        app.buttons["videos.history.done"].tap()
    }

    /// The phone's History sheet after five steps, raised to its full height: the current (last) row clears the home
    /// indicator (V4 final review M3; the list keeps the bottom safe inset).
    @MainActor
    func testHistorySheetLastRowClearsHomeIndicator() {
        continueAfterFailure = false
        let app = launch(slow: false, extra: ["-videosUITestTimelineProbe", "YES"])
        // Reopened, so History starts at "Opened" (the fixture's own setup steps are gone).
        reopenFixture(app)
        XCTAssertTrue(waitFor(10) { probeSafeBottom(app) >= 0 }, "the probe's safe inset: \(probe(app))")
        let window = app.windows.firstMatch.frame, inset = probeSafeBottom(app)
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(mattes.firstMatch.waitForExistence(timeout: 10))
        mattes.firstMatch.tap()
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.isSelected })
        let split = app.buttons["videos.tool.split"], next = app.buttons["videos.transport.next"]
        for _ in 0..<5 {
            for _ in 0..<4 { XCTAssertTrue(waitFor(10) { next.isEnabled }); next.tap() }
            XCTAssertTrue(waitFor(10) { split.isEnabled }); split.tap()
        }
        openHistory(app)
        let last = historyRow(app, 5)
        XCTAssertTrue(last.waitForExistence(timeout: 10), "five steps")
        snap(app, "v4-history-5-edits-open")
        XCTAssertTrue(waitFor(10) { last.isSelected }, "the last step is current")
        // The list to its end (a swipe: no row takes it as a tap, so no jump).
        app.descendants(matching: .any)["videos.history"].swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        snap(app, "v4-history-5-edits")
        XCTAssertTrue(last.isSelected, "no row took the swipe as a jump")
        XCTAssertGreaterThan(inset, 0, "a home indicator inset")
        XCTAssertLessThanOrEqual(last.frame.maxY, window.maxY - inset + 0.5, "the last row \(last.frame) clears the home indicator (\(inset))")
    }

    /// The window's bottom safe inset, from the probe's `safeBottom`.
    @MainActor
    private func probeSafeBottom(_ app: XCUIApplication) -> CGFloat {
        CGFloat(Double(probe(app)["safeBottom"] ?? "") ?? -1)
    }

    /// Tabletop with a keyboard up (`-videosDebugKeyboardHeight 300`: the Duo simulator shows no software keyboard): the
    /// Title panel keeps its field and its buttons between the picture and the keyboard.
    @MainActor
    func testTabletopFormStaysAboveTheKeyboard() {
        continueAfterFailure = false
        // Not `launchPaused`: the transport gives its room to the keyboard.
        let app = launch(slow: false, extra: ["-debug.hingePosture", "partiallyOpen", "-videosDebugTabletopAnyWindow", "YES",
                                              "-videosUITestTimelineProbe", "YES", "-videosUITestOpen", "title", "-videosDebugKeyboardHeight", "300"])
        let field = app.textFields["videos.panel.title.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "the Title panel")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let monitor = app.descendants(matching: .any)["videos.monitor"].frame, keys = app.windows.firstMatch.frame.maxY - 300
        for element in [field, app.buttons["studio.panel.close"]] {
            XCTAssertTrue(element.isHittable, "\(element) \(element.frame)")
            XCTAssertGreaterThanOrEqual(element.frame.minY, monitor.maxY - 0.5, "under the picture")
            XCTAssertLessThanOrEqual(element.frame.maxY, keys + 0.5, "over the keyboard")
        }
        XCTAssertEqual(probe(app)["mode"], "tabletop")
        snap(app, "v4-tabletop-form-keyboard")
    }

    /// The keyboard seam with a real software keyboard rising (the Duo simulator shows one when a test types): the seam
    /// steps aside instead of adding up, so typing a title in the phone column keeps compact (it would flip to landscape).
    @MainActor
    func testKeyboardSeamStepsAsideForRealKeyboard() {
        continueAfterFailure = false
        let app = launchPaused(["-videosDebugKeyboardHeight", "300", "-videosUITestTimelineProbe", "YES"])
        XCTAssertTrue(waitFor(10) { probe(app)["mode"] == "compact" }, "compact: \(probe(app))")
        _ = tapTitle(app)
        picturePoint(app, x: 746, y: 334).tap()
        let field = app.textFields["videos.preview.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the title is typed on the preview")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(probe(app)["mode"], "compact", "typing keeps compact")
        XCTAssertTrue(field.isHittable, "the field is in view: \(field.frame)")
    }

    // MARK: V4 keyboard shortcuts (hardware keys through `typeKey`)

    /// Every clip tile on the timeline.
    @MainActor
    private func allClips(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.timeline.clip."))
    }
    /// The playhead's frame (its value reads "Frame <n> of <total>").
    @MainActor
    private func playheadFrame(_ app: XCUIApplication) -> Int {
        let head = app.descendants(matching: .any)["videos.timeline.playhead"]
        guard head.exists, let value = head.value as? String, let match = value.firstMatch(of: /Frame (\d+) of/) else { return -1 }
        return Int(match.1) ?? -1
    }

    /// Whether `typeKey` reaches the app at all, probed where the key host cannot interfere: the Project menu's name
    /// field (a sheet is presented, so the host waits and never takes the keys; what was typed is deleted afterwards). On the
    /// iPhone Duo simulator (Xcode 27.1, headless) XCTest's hardware key events reach the app process but no responder,
    /// not even this field, so the key tests skip there; wherever keys arrive they run in full and a host bug fails them.
    @MainActor
    private func requireHardwareKeys(_ app: XCUIApplication) throws {
        openProjectMenu(app)
        let field = app.textFields["videos.projectMenu.name"]
        field.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let before = field.value as? String ?? ""
        field.typeKey("x", modifierFlags: [])
        let reached = waitFor(3) { (field.value as? String ?? "") != before }
        if reached {
            field.typeKey(.delete, modifierFlags: [])
            XCTAssertTrue(waitFor(3) { (field.value as? String ?? "") == before }, "the name is as it was")
        }
        closeProjectMenu(app)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        if !reached { throw XCTSkip("typeKey reaches no responder on this simulator (the name field stayed \"\(before)\")") }
    }

    @MainActor
    func testSpacePlaysAndPauses() throws {
        continueAfterFailure = false
        let app = launchPaused()
        try requireHardwareKeys(app)
        let play = app.buttons["videos.transport.play"]
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(waitFor(10) { play.label == "Pause preview" }, "Space plays: \(play.label)")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(waitFor(10) { play.label == "Play preview" && play.isEnabled }, "Space pauses: \(play.label)")
    }

    /// S cuts the selected clip at the playhead (one more tile); one ⌘Z puts it back.
    @MainActor
    func testSSplitsAtPlayhead() throws {
        continueAfterFailure = false
        let app = launchPaused()
        try requireHardwareKeys(app)
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(mattes.firstMatch.waitForExistence(timeout: 10))
        if !mattes.firstMatch.isSelected { mattes.firstMatch.tap() }
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.isSelected })
        let before = allClips(app).count
        app.typeKey("s", modifierFlags: [])
        XCTAssertTrue(waitFor(10) { allClips(app).count == before + 1 }, "S splits: \(allClips(app).count) of \(before)")
        XCTAssertEqual(mattes.count, 2)
        let undo = app.buttons["videos.undo"]
        XCTAssertTrue(waitFor(10) { undo.isEnabled })
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitFor(10) { allClips(app).count == before }, "one ⌘Z restores: \(allClips(app).count) of \(before)")
    }

    /// I marks the in point at the playhead, ⇧→ moves a second on, O marks the out point: both flags show on the ruler, in
    /// order; ⌥X clears both.
    @MainActor
    func testIAndOMarkRange() throws {
        continueAfterFailure = false
        let app = launchPaused()
        try requireHardwareKeys(app)
        let any = app.descendants(matching: .any)
        let marksIn = any["videos.timeline.in"], marksOut = any["videos.timeline.out"]
        XCTAssertFalse(marksIn.exists || marksOut.exists, "nothing marked as the project opens")
        let start = playheadFrame(app)
        XCTAssertGreaterThanOrEqual(start, 0)
        app.typeKey("i", modifierFlags: [])
        XCTAssertTrue(marksIn.waitForExistence(timeout: 10), "I marks the in point")
        XCTAssertEqual(marksIn.label, "In point")
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: .shift)
        XCTAssertTrue(waitFor(10) { playheadFrame(app) == start + 24 }, "⇧→ steps a second: \(playheadFrame(app))")
        app.typeKey("o", modifierFlags: [])
        XCTAssertTrue(marksOut.waitForExistence(timeout: 10), "O marks the out point")
        XCTAssertEqual(marksOut.label, "Out point")
        XCTAssertGreaterThan(marksOut.frame.midX, marksIn.frame.midX)
        snap(app, "v4-in-out")
        app.typeKey("x", modifierFlags: .option)
        XCTAssertTrue(waitFor(10) { !marksIn.exists && !marksOut.exists }, "⌥X clears both")
    }

    @MainActor
    func testArrowsStepFrames() throws {
        continueAfterFailure = false
        let app = launchPaused()
        try requireHardwareKeys(app)
        let start = playheadFrame(app)
        XCTAssertGreaterThanOrEqual(start, 0)
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(waitFor(10) { playheadFrame(app) == start + 1 }, "→: \(playheadFrame(app))")
        app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(waitFor(10) { playheadFrame(app) == start }, "←: \(playheadFrame(app))")
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: .shift)
        XCTAssertTrue(waitFor(10) { playheadFrame(app) == start + 24 }, "⇧→ is a second at 24 fps: \(playheadFrame(app))")
        app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: .shift)
        XCTAssertTrue(waitFor(10) { playheadFrame(app) == start }, "⇧←: \(playheadFrame(app))")
    }

    /// Typing "S " on the preview's title field types it: no split, no playback.
    @MainActor
    func testKeysGoToInlineTitle() throws {
        continueAfterFailure = false
        let app = launchPaused()
        try requireHardwareKeys(app)
        _ = tapTitle(app)
        picturePoint(app, x: 746, y: 334).tap()
        let field = app.textFields["videos.preview.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the title is typed on the preview")
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let before = allClips(app).count
        let typed = field.value as? String ?? ""
        field.typeKey("s", modifierFlags: .shift)
        field.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(waitFor(5) { ((field.value as? String) ?? "").contains("S ") }, "the field reads \(String(describing: field.value)) (was \(typed))")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(allClips(app).count, before, "no split")
        XCTAssertEqual(app.buttons["videos.transport.play"].label, "Play preview", "Space typed a space, never played")
    }

    // MARK: Ask Senko (V5; the chat panel since phase 4 Task 4)

    @MainActor
    private func askElement(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// The paused fixture with the scripted chat (`-videosAskFake YES`: a fade into V1's first clip, then "I added a fade at
    /// the start."; `slow`: 2 s between the script's events and a fade out after the fade in, so a test acts between
    /// Senko's two steps; `long`: a reply of many lines).
    @MainActor
    private func launchAsk(_ extra: [String] = [], fake: String = "YES") -> XCUIApplication {
        launchPaused(["-videosAskFake", fake] + extra)
    }

    private func transitions(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "videos.timeline.transition."))
    }

    /// The bar's Ask Senko opens the chat panel.
    @MainActor
    @discardableResult
    private func openAskFromHeader(_ app: XCUIApplication) -> XCUIElement {
        let open = app.buttons["videos.ask"]
        XCTAssertTrue(open.waitForExistence(timeout: 10), "Ask Senko is in the bar")
        XCTAssertTrue(waitFor(10) { open.isEnabled && open.isHittable })
        XCTAssertEqual(open.label, "Ask Senko")
        open.tap()
        let panel = askElement(app, "videos.ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "the panel opens")
        return panel
    }

    /// Types `text` into the panel's field and sends it.
    @MainActor
    private func sendAsk(_ app: XCUIApplication, _ text: String) {
        let field = askElement(app, "videos.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
        let send = app.buttons["videos.ask.send"]
        XCTAssertTrue(waitFor(5) { send.isEnabled })
        send.tap()
    }

    /// Text on screen containing `text` (the panel's transcript draws the chat's own message cells).
    @MainActor
    private func transcriptText(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    /// The sheet's grabber reads its detent ("Collapsed", "Half height", "Full height"); nil beside the editor.
    @MainActor
    private func detent(_ app: XCUIApplication) -> String? {
        let grabber = askElement(app, "videos.ask.grabber")
        return grabber.exists ? grabber.value as? String : nil
    }

    /// The collapsed sheet keeps the transport (and, with `head`, the playhead) in reach, above it.
    @MainActor
    private func assertTransportAboveTheSheet(_ app: XCUIApplication, _ when: String, head checksHead: Bool = true) {
        let play = app.buttons["videos.transport.play"], head = askElement(app, "videos.timeline.playhead")
        let panel = askElement(app, "videos.ask.panel")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        snap(app, "v5-ask-transport-\(when.replacingOccurrences(of: ", ", with: "-"))")
        XCTAssertTrue(play.isHittable, "\(when): Play in reach: \(play.frame) panel \(panel.frame)")
        XCTAssertLessThanOrEqual(play.frame.maxY, panel.frame.minY + 1, "\(when): Play above the sheet: \(play.frame) \(panel.frame)")
        if checksHead { XCTAssertTrue(head.isHittable, "\(when): the playhead in reach: \(head.frame) panel \(panel.frame)") }
    }

    /// History's labels in order (the Project menu › History on a phone; the inspector's History tab on wide), then the sheet closes.
    @MainActor
    private func historyLabels(_ app: XCUIApplication) -> [String] {
        openHistory(app)
        var labels: [String] = []
        var index = 0
        while historyRow(app, index).exists { labels.append(historyRow(app, index).label); index += 1 }
        snap(app, "v5-ask-history")
        app.buttons["videos.history.done"].tap()
        XCTAssertTrue(waitFor(5) { !historyRow(app, 0).exists })
        return labels
    }

    /// The bar's mark opens the chat panel at half (nothing selected: no chip). "Add a fade" → Send: the panel
    /// collapses while Senko edits and Done stays usable; the fade is one History step ("Senko edit"); the panel's Undo
    /// takes it back. Closed and reopened, the panel shows the earlier messages.
    @MainActor
    func testAskSenkoEditsAndUndoes() {
        continueAfterFailure = false
        let app = launchAsk(["-videosUITestNoSelection", "YES"])
        XCTAssertEqual(transitions(app).count, 0, "the fixture has no transition")
        openAskFromHeader(app)
        // The Duo's outer display is a phone: the sheet.
        XCTAssertTrue(askElement(app, "videos.ask.grabber").waitForExistence(timeout: 5), "the phone's sheet")
        XCTAssertEqual(detent(app), "Half height", "the panel opens at half")
        let context = askElement(app, "videos.ask.context")
        XCTAssertTrue(context.waitForExistence(timeout: 5) && context.label.contains("Whole sequence"), "the project and the playhead: \(context.label)")
        XCTAssertFalse(askElement(app, "videos.ask.chip").exists, "nothing selected: no chip")
        snap(app, "v5-ask-panel-compact")
        sendAsk(app, "Add a fade")
        XCTAssertTrue(waitFor(20) { detent(app) == "Collapsed" }, "the panel collapses while Senko edits")
        XCTAssertTrue(app.buttons["videos.editor.done"].isEnabled, "Done stays usable while Ask runs")
        XCTAssertTrue(waitFor(30) { !askElement(app, "videos.ask.stop").exists }, "the message ends")
        XCTAssertTrue(waitFor(10) { transitions(app).count == 1 }, "the fade is on the timeline: \(transitions(app).count)")
        if detent(app) == "Collapsed" { askElement(app, "videos.ask.expand").tap() }
        let undo = askElement(app, "videos.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "Updated by Senko, with Undo")
        XCTAssertTrue(askElement(app, "videos.ask.updated").exists)
        XCTAssertTrue(transcriptText(app, containing: "fade at the start").waitForExistence(timeout: 10), "Senko says what it did")
        snap(app, "v5-ask-updated")
        askElement(app, "videos.ask.minimize").tap()
        XCTAssertTrue(waitFor(5) { !askElement(app, "videos.ask.panel").exists }, "Minimize hides the panel")
        // The fixture's own setup steps come first; Senko's message is one step after them.
        let labels = historyLabels(app)
        XCTAssertEqual(labels.last, "Senko edit", "\(labels)")
        XCTAssertEqual(labels.filter { $0 == "Senko edit" }.count, 1, "one Senko step: \(labels)")
        openAskFromHeader(app)
        XCTAssertTrue(transcriptText(app, containing: "Add a fade").waitForExistence(timeout: 10),
                      "reopened, the panel shows the earlier messages")
        let again = askElement(app, "videos.ask.undo")
        XCTAssertTrue(again.waitForExistence(timeout: 10), "Undo is still offered"); again.tap()
        XCTAssertTrue(waitFor(10) { !askElement(app, "videos.ask.undo").exists }, "Undo is spent")
        XCTAssertTrue(waitFor(10) { transitions(app).count == 0 }, "Undo took the fade back: \(transitions(app).count)")
        askElement(app, "videos.ask.minimize").tap()
        XCTAssertTrue(waitFor(5) { !askElement(app, "videos.ask.panel").exists })
    }

    /// Wide (the inspector beside the preview): no context bar; the clip's actions are on the toolbar and in Properties.
    @MainActor
    private func isWide(_ app: XCUIApplication) -> Bool { app.descendants(matching: .any)["videos.inspector"].exists }

    /// The selected clip's Ask Senko: the context bar's chip, or in wide the clip's Properties row (`videos.clip.askSenko`,
    /// the same clip scope), brought into view; in landscape (no context bar) the Clip sheet's row.
    @MainActor
    private func clipAskSenko(_ app: XCUIApplication) -> XCUIElement {
        let strip = app.descendants(matching: .any)["videos.tools"]
        if !isWide(app), strip.exists, strip.frame.height > strip.frame.width {
            app.buttons["videos.tool.clip"].tap()
            let row = app.buttons["videos.clip.askSenko"]
            _ = row.waitForExistence(timeout: 5)
            for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
            return row
        }
        guard isWide(app) else {
            // The phone bar scrolls its actions; Ask Senko is last, so bring it on screen.
            let chip = app.buttons["videos.context.askSenko"]
            let bar = app.descendants(matching: .any)["videos.context"]
            _ = chip.waitForExistence(timeout: 5)
            for _ in 0..<4 where chip.exists && chip.frame.maxX > app.frame.maxX { bar.swipeLeft(velocity: .slow) }
            return chip
        }
        let tab = app.buttons["videos.inspector.tab.properties"]
        if tab.exists, !tab.isSelected { tab.tap() }
        let inspector = app.descendants(matching: .any)["videos.inspector"]
        let row = inspector.buttons["videos.clip.askSenko"]
        _ = row.waitForExistence(timeout: 5)
        for _ in 0..<4 where !(row.exists && row.isHittable) { inspector.swipeUp(velocity: .slow) }
        return row
    }

    /// The selected clip's context bar ends with Ask Senko (the mark): the panel's chip names the clip.
    @MainActor
    func testAskFromContextBarScopesToClip() {
        continueAfterFailure = false
        let app = launchAsk()
        let mattes = clips(app, named: "Color Matte")
        XCTAssertTrue(mattes.firstMatch.waitForExistence(timeout: 10))
        if !mattes.firstMatch.isSelected { mattes.firstMatch.tap() }
        XCTAssertTrue(waitFor(10) { mattes.firstMatch.isSelected })
        let chip = clipAskSenko(app)
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "Ask Senko is in the context bar (wide: the clip's Properties)")
        XCTAssertEqual(chip.label, "Ask Senko")
        if !isWide(app) {
            let delete = app.buttons["videos.context.delete"]
            XCTAssertGreaterThan(chip.frame.minX, delete.frame.minX, "the bar's last item")
        }
        chip.tap()
        XCTAssertTrue(askElement(app, "videos.ask.panel").waitForExistence(timeout: 10))
        let scope = askElement(app, "videos.ask.chip")
        XCTAssertTrue(scope.waitForExistence(timeout: 5), "the clip's chip")
        XCTAssertEqual(scope.staticTexts.firstMatch.label, "Clip · Color Matte", "the chip names the clip")
        snap(app, "v5-ask-context-chip")
    }

    /// In and out marked, nothing selected: the chip reads the range; its ✕ takes it away (the message is about the whole
    /// sequence; nothing is deselected).
    @MainActor
    func testAskFromRangeShowsRangeChip() {
        continueAfterFailure = false
        let app = launchAsk(["-videosUITestNoSelection", "YES", "-videosUITestInOut", "24,72"])
        XCTAssertTrue(askElement(app, "videos.timeline.in").waitForExistence(timeout: 10), "the in point is marked")
        openAskFromHeader(app)
        let chip = askElement(app, "videos.ask.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the range's chip")
        XCTAssertEqual(chip.staticTexts.firstMatch.label, "In–Out · 0:01–0:03", "the chip reads the range")
        snap(app, "v5-ask-range-chip")
        askElement(app, "videos.ask.chip.remove").tap()
        XCTAssertTrue(waitFor(5) { !askElement(app, "videos.ask.chip").exists }, "the chip goes")
        let context = askElement(app, "videos.ask.context")
        XCTAssertTrue(waitFor(5) { context.label.contains("Whole sequence") }, "the message is about the whole sequence: \(context.label)")
        XCTAssertTrue(askElement(app, "videos.timeline.in").exists, "the marks stay")
    }

    /// A long reply on a phone: Senko's edit collapses the sheet, which keeps the transport, the ruler and the playhead in
    /// reach above it; expanded, the reply's newest lines and Undo show (final fix T1, T3, on the panel).
    @MainActor
    func testLongReplyKeepsTransportInReach() {
        continueAfterFailure = false
        longReplyKeepsTransportInReach(launchAsk(["-videosUITestNoSelection", "YES"], fake: "long"), "portrait")
    }

    /// The same on a landscape phone (the landscape arrangement): the monitor leaves the collapsed sheet's height free, so
    /// the transport under it stays above the sheet (phase 4 plan, "Videos landscape").
    @MainActor
    func testLongReplyKeepsTransportInReachInLandscape() {
        continueAfterFailure = false
        let app = launchLandscapeAsk(fake: "long")
        longReplyKeepsTransportInReach(app, "landscape", head: false)
    }

    /// The scripted fixture in the landscape arrangement: the editor laid out 400 points tall (`videos.debug.resize`, a
    /// window resize without a relaunch), monitor and transport in a column beside the timeline. (The Duo simulator's
    /// outer display doesn't rotate.)
    @MainActor
    private func launchLandscapeAsk(fake: String) -> XCUIApplication {
        let app = launchAsk(["-videosUITestNoSelection", "YES", "-videosUITestResizeToggle", "YES"], fake: fake)
        app.buttons["videos.debug.resize"].tap()
        let play = app.buttons["videos.transport.play"], panel = app.descendants(matching: .any)["videos.timeline.panel"]
        XCTAssertTrue(waitFor(10) { panel.frame.minX > play.frame.maxX }, "landscape: the timeline beside the transport")
        return app
    }

    @MainActor
    /// `head`: the playhead is in reach too (a portrait phone; the cramped landscape test window keeps the ruler under the
    /// collapsed sheet, and Play and the frame steps are the transport there).
    private func longReplyKeepsTransportInReach(_ app: XCUIApplication, _ name: String, head: Bool = true) {
        openAskFromHeader(app)
        sendAsk(app, "Add a fade")
        XCTAssertTrue(waitFor(20) { detent(app) == "Collapsed" }, "Senko's edit collapses the sheet")
        XCTAssertTrue(waitFor(30) { !askElement(app, "videos.ask.stop").exists }, "the message ends")
        XCTAssertTrue(waitFor(5) { app.keyboards.count == 0 }, "the keyboard went with the collapse")
        XCTAssertEqual(detent(app), "Collapsed")
        assertTransportAboveTheSheet(app, name, head: head)
        snap(app, "v5-ask-long-reply-\(name)")
        askElement(app, "videos.ask.expand").tap()
        let undo = askElement(app, "videos.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "Updated by Senko, with Undo")
        XCTAssertTrue(undo.isHittable, "Undo in reach: \(undo.frame)")
        XCTAssertTrue(transcriptText(app, containing: "Line 14").waitForExistence(timeout: 10), "the reply's newest line")
        snap(app, "v5-ask-long-reply-expanded-\(name)")
    }

    /// Done while Senko works: the message stops, settles and the editor closes (no error); the project reopens.
    @MainActor
    func testDoneMidRunStopsAskAndCloses() {
        continueAfterFailure = false
        let app = launchAsk(fake: "slow")
        openAskFromHeader(app)
        sendAsk(app, "Add a fade")
        XCTAssertTrue(askElement(app, "videos.ask.stop").waitForExistence(timeout: 5), "Senko works")
        let done = app.buttons["videos.editor.done"]
        XCTAssertTrue(waitFor(5) { done.isEnabled }, "Done stays usable while Ask runs")
        done.tap()
        let project = app.buttons["videos.project.Transport fixture"]
        XCTAssertTrue(project.waitForExistence(timeout: 30), "the editor closed")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no error")
        XCTAssertFalse(askElement(app, "videos.ask.panel").exists, "the panel went with the editor")
        XCTAssertTrue(waitFor(10) { project.isEnabled })
        project.tap()
        XCTAssertTrue(app.buttons["videos.transport.play"].waitForExistence(timeout: 30), "the project reopens")
        XCTAssertFalse(askElement(app, "videos.ask.panel").exists)
        XCTAssertFalse(app.alerts.firstMatch.exists, "no error")
    }

    /// While Senko works the transport stays live and in reach above the collapsed sheet: Senko's first step collapses
    /// it (and puts the keyboard away); between that step and the next the ruler scrubs and Play plays, and the next step
    /// landing stops playback (the picture is stale). (Clip gestures wait, as under a form: the same `clipsLocked` path
    /// testIPadFormKeepsScrubbing covers.)
    @MainActor
    func testTransportStaysLiveDuringAsk() {
        continueAfterFailure = false
        transportStaysLiveDuringAsk(launchAsk(["-videosUITestNoSelection", "YES"], fake: "slow"), "portrait")
    }

    /// The same on a landscape phone.
    @MainActor
    func testTransportStaysLiveDuringAskInLandscape() {
        continueAfterFailure = false
        let app = launchLandscapeAsk(fake: "slow")
        transportStaysLiveDuringAsk(app, "landscape", scrubs: false)
    }

    @MainActor
    /// `scrubs`: the playhead is in reach above the sheet and scrubs (a portrait phone; see longReplyKeepsTransportInReach).
    private func transportStaysLiveDuringAsk(_ app: XCUIApplication, _ name: String, scrubs: Bool = true) {
        let play = app.buttons["videos.transport.play"]
        let head = askElement(app, "videos.timeline.playhead")
        XCTAssertTrue(head.waitForExistence(timeout: 10))
        openAskFromHeader(app)
        sendAsk(app, "Add fades")
        XCTAssertTrue(askElement(app, "videos.ask.stop").waitForExistence(timeout: 5), "Senko works")
        XCTAssertTrue(waitFor(30) { transitions(app).count == 1 }, "Senko's first step (the fade in)")
        XCTAssertTrue(waitFor(10) { detent(app) == "Collapsed" && app.keyboards.count == 0 }, "the sheet collapsed, the keyboard went")
        XCTAssertTrue(askElement(app, "videos.ask.stop").exists, "Senko still works")
        assertTransportAboveTheSheet(app, "\(name), running", head: scrubs)
        snap(app, "v5-ask-running-\(name)")
        if scrubs {
            // The ruler scrubs while Senko works.
            let before = head.value as? String
            let grab = head.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            grab.press(forDuration: 0.05, thenDragTo: grab.withOffset(CGVector(dx: 60, dy: 0)))
            XCTAssertTrue(waitFor(10) { (head.value as? String) != before }, "the head scrubbed: \(String(describing: head.value))")
        }
        // Play plays while Senko still works (its next step lands about 8 s after the first)...
        XCTAssertTrue(waitFor(5) { play.isEnabled }, "Play stays usable")
        XCTAssertEqual(transitions(app).count, 1, "Senko's next step hasn't landed yet")
        play.tap()
        XCTAssertTrue(waitFor(5) { play.label == "Pause preview" }, "Play plays: \(play.label)")
        // ...and Senko's next step stops it: the picture would be stale.
        XCTAssertTrue(waitFor(40) { transitions(app).count == 2 }, "the fade out is on the timeline")
        XCTAssertTrue(waitFor(10) { play.label == "Play preview" }, "the step stopped playback: \(play.label)")
        // The monitor shows the frame the playhead reads (no stale picture).
        let monitor = askElement(app, "videos.monitor")
        XCTAssertTrue(waitFor(10) { playheadFrame(app) >= 0 && monitor.label.hasSuffix("frame \(playheadFrame(app))") },
                      "monitor \(monitor.label), playhead \(playheadFrame(app))")
        XCTAssertTrue(waitFor(30) { !askElement(app, "videos.ask.stop").exists }, "the message ends")
        XCTAssertEqual(detent(app), "Collapsed")
        assertTransportAboveTheSheet(app, "\(name), updated", head: scrubs)
        snap(app, "v5-ask-play-stopped-\(name)")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no error")
    }

    /// Tabletop smoke (the debug posture on the Duo, plan decision: the shared placement): the panel opens as the sheet,
    /// and collapsed it keeps the transport on the flat half in reach.
    @MainActor
    func testAskPanelOnTabletop() {
        continueAfterFailure = false
        let (app, crease) = launchTabletop(["-videosAskFake", "YES", "-videosUITestNoSelection", "YES", "-videosUITestOpen", "ask"])
        let panel = askElement(app, "videos.ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 15), "the panel opens")
        let grabber = askElement(app, "videos.ask.grabber")
        XCTAssertTrue(grabber.waitForExistence(timeout: 5), "as the phone's sheet")
        snap(app, "v5-ask-panel-tabletop")
        // A fling down from the grabber collapses the sheet (EditorChatSheetMetrics.snap).
        for _ in 0..<3 where detent(app) != "Collapsed" {
            let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 240)), withVelocity: .fast, thenHoldForDuration: 0)
            _ = waitFor(3) { detent(app) == "Collapsed" }
        }
        XCTAssertEqual(detent(app), "Collapsed")
        let play = app.buttons["videos.transport.play"]
        XCTAssertGreaterThanOrEqual(play.frame.minY, crease, "the transport lies on the flat half")
        assertTransportAboveTheSheet(app, "tabletop", head: false)
        play.tap()
        XCTAssertTrue(waitFor(5) { play.label == "Pause preview" }, "Play plays: \(play.label)")
        play.tap()
    }

    /// A title being typed, then the context bar's Ask Senko and a message: the typed text is written first, as its own
    /// step, and Senko's step comes after it.
    @MainActor
    func testAskSettlesTypingFirst() {
        continueAfterFailure = false
        let app = launchAsk()
        _ = tapTitle(app)
        picturePoint(app, x: 746, y: 334).tap()
        let field = app.textFields["videos.preview.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the title is typed on the preview")
        XCTAssertTrue(waitFor(5) { app.keyboards.count > 0 })
        field.typeText("!")
        let typed = field.value as? String ?? ""
        XCTAssertTrue(typed.contains("!"), typed)
        let chip = clipAskSenko(app)
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the title's clip shows its context bar (wide: its Properties)")
        XCTAssertTrue(waitFor(10) { chip.isEnabled })
        chip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(askElement(app, "videos.ask.panel").waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(10) { !field.exists }, "typing ended")
        sendAsk(app, "Add a fade")
        XCTAssertTrue(waitFor(30) { transitions(app).count == 1 }, "Senko's fade landed")
        XCTAssertTrue(waitFor(30) { !askElement(app, "videos.ask.stop").exists }, "the message ends")
        askElement(app, "videos.ask.minimize").tap()
        XCTAssertTrue(waitFor(5) { !askElement(app, "videos.ask.panel").exists })
        let labels = historyLabels(app)
        XCTAssertEqual(Array(labels.suffix(2)), ["Edit title text", "Senko edit"], "the typed text is its own step, then Senko's: \(labels)")
        XCTAssertEqual(labels.filter { $0 == "Senko edit" }.count, 1, "\(labels)")
        let box = app.descendants(matching: .any)["videos.preview.box"]
        let reads = waitFor(15) {
            if box.exists, box.label == typed { return true }
            picturePoint(app, x: 746, y: 334).tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            return box.exists && box.label == typed
        }
        XCTAssertTrue(reads, "the title reads \(typed): \(box.exists ? box.label : "no box")")
    }

    /// Wide (the DEBUG width seam) and back to compact: the panel stays open across the switch and its field keeps the
    /// text being typed (the chat's draft).
    @MainActor
    func testPanelSurvivesLayoutSwitch() {
        continueAfterFailure = false
        let app = launchWide(["-videosAskFake", "YES", "-videosUITestLayoutToggle", "YES", "-videosUITestOpen", "ask"])
        let panel = askElement(app, "videos.ask.panel")
        XCTAssertTrue(panel.waitForExistence(timeout: 15), "the panel opens")
        if app.buttons["videos.ask"].exists { XCTAssertEqual(app.buttons["videos.ask"].label, "Ask Senko") }
        let inspector = app.descendants(matching: .any)["videos.inspector"]
        XCTAssertTrue(inspector.exists, "the inspector stays")
        snap(app, "v5-ask-panel-wide")
        let field = askElement(app, "videos.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Add a fade")
        toggleLayout(app)
        XCTAssertTrue(waitFor(10) { !inspector.exists }, "compact")
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "the panel survives")
        XCTAssertTrue(waitFor(5) { (askElement(app, "videos.ask.field").value as? String) == "Add a fade" },
                      "the field keeps its text: \(String(describing: askElement(app, "videos.ask.field").value))")
        snap(app, "v5-ask-panel-wide-to-compact")
        toggleLayout(app)
        XCTAssertTrue(inspector.waitForExistence(timeout: 10), "wide again")
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "the panel survives")
        XCTAssertEqual(askElement(app, "videos.ask.field").value as? String, "Add a fade")
    }

    /// No model set up: a send offers "Open AI Settings" at the top of the panel's conversation; it closes the editor
    /// first (Ask stopped, the project saved), then Settings › Providers opens.
    @MainActor
    func testWithNoModelThePanelOffersAISettings() {
        continueAfterFailure = false
        let app = launchAsk(fake: "NOMODEL")
        openAskFromHeader(app)
        sendAsk(app, "Add a fade")
        let settings = app.buttons["videos.ask.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "no model: the panel offers AI settings")
        XCTAssertEqual(settings.label, "Open AI Settings")
        settings.tap()
        XCTAssertTrue(waitFor(20) { !app.buttons["videos.editor.done"].exists }, "the editor closes first")
        XCTAssertFalse(askElement(app, "videos.ask.panel").exists)
    }

    private func shot(_ name: String) {
        guard let folder = Self.shots else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    @MainActor
    private func launch(slow: Bool, language: String = "en", extra: [String] = [], fixture: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "de" ? "de_DE" : "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-videosUITestFixture", fixture ? "YES" : "NO",
                                "-videosPlaybackSlow", slow ? "YES" : "NO"] + extra
        // `TEST_RUNNER_VIDEOS_UI_WIDE=1`: the whole run in the wide arrangement (the iPad's), on any simulator.
        if ProcessInfo.processInfo.environment["VIDEOS_UI_WIDE"] != nil, !app.launchArguments.contains("-videosDebugWideMinWidth") {
            app.launchArguments += ["-videosDebugWideMinWidth", "300", "-videosDebugWideInspectorWidth", "200"]
        }
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30)); production.tap()
        // The segment's title is localized ("Videos" in English and German).
        let kind = app.descendants(matching: .any).matching(identifier: "production.kind").firstMatch
        if kind.waitForExistence(timeout: 10) {
            let videos = kind.buttons["Videos"]
            if videos.exists { videos.tap() } else { kind.buttons.element(boundBy: 0).tap() }
        }
        return app
    }

    private func waitFor(_ seconds: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }

    @MainActor
    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        if let folder = Self.shots { try? shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")) }
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
