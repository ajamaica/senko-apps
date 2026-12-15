import SwiftUI
import XCTest
@testable import Senko

/// Videos V2 chrome (iOS): the layout rule and the header rules against the shared tables, rename, Share, the title
/// row's detail and save state, and the tool tint.
@MainActor
final class VideosChromeTests: XCTestCase {
    private var model: VideosModel?
    private var project: VideoProject?

    override func tearDown() async throws {
        if let model {
            _ = model.playback.stop()
            _ = await VideoPlaybackFixture.wait(10) { !model.busy }
            if model.open {
                model.close()
                _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
            }
        }
        if let project { try? FileManager.default.removeItem(at: project.root) }
        model = nil; project = nil
    }

    /// Opens a fresh 4 s fixture (VideoPlaybackFixture) in a new model.
    private func openFixture() async throws -> VideosModel {
        let project = try VideoPlaybackFixture.make(frame: 6)
        self.project = project
        let model = VideosModel()
        self.model = model
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(10) { model.open && !model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        return model
    }

    func testLayoutCases() throws {
        let cases = try SlidesSharedCases.json("shared/videos/ui/layout-cases.json").array
        XCTAssertGreaterThanOrEqual(cases.count, 17)
        for c in cases {
            // `crease` (absent: the device lies flat) and `keyboard` (absent: 0) are optional; the height input is the
            // visible height plus the keyboard's.
            let crease: CGFloat? = if case .number(let y) = c["crease"] { CGFloat(y) } else { nil }
            let height = VideosLayout.layoutHeight(visible: c["height"].number, keyboard: c["keyboard"].number)
            let mode = VideosLayout.mode(width: c["width"].number, height: height, accessibility: c["accessibility"].flag, crease: crease)
            let expected: VideosLayoutMode = switch c["expect"].text {
            case "wide": .wide
            case "landscape": .landscape
            case "tabletop": .tabletop
            default: .compact
            }
            XCTAssertEqual(mode, expected, c["name"].text)
            // The wide top row (monitor and transport beside the inspector), where a row gives it.
            if case .number(let row) = c["wideTopRow"] {
                let width = c["width"].number, height = c["height"].number
                let monitor = VideosLayout.wideMonitorHeight(column: VideosLayout.wideMonitorColumn(width: width), height: height)
                XCTAssertEqual(VideosLayout.wideTopHeight(monitor: monitor, height: height), CGFloat(row), accuracy: 0.5, c["name"].text)
            }
            // Tabletop's split ([upper, flatTop]), where a row gives it: `height` is the visible height.
            if let crease, case .array(let split) = c["tabletopSplit"] {
                let got = VideosLayout.tabletopSplit(crease: crease, visible: c["height"].number, keyboard: c["keyboard"].number)
                XCTAssertEqual([got.upper, got.flatTop], split.map { CGFloat($0.number) }, c["name"].text)
            }
            // Whether tabletop's flat half scrolls, where a row gives it (decided at rest: the keyboard counted in).
            if let crease, case .bool(let scrolls) = c["tabletopFlatScrolls"] {
                XCTAssertEqual(VideosLayout.tabletopFlatScrolls(height: height, crease: crease, accessibility: c["accessibility"].flag), scrolls, c["name"].text)
            }
        }
    }

    /// The height input is the visible height plus the keyboard's, so typing never changes the arrangement (B6).
    func testKeyboardDoesNotFlipWide() {
        XCTAssertEqual(VideosLayout.layoutHeight(visible: 420, keyboard: 400), 820)
        XCTAssertEqual(VideosLayout.mode(width: 1180, height: VideosLayout.layoutHeight(visible: 420, keyboard: 400), accessibility: false, crease: nil), .wide)
        XCTAssertEqual(VideosLayout.mode(width: 1180, height: 420, accessibility: false, crease: nil), .landscape, "without the keyboard term it would flip")
    }

    /// The keyboard term: a bottom inset over 100 is an on-screen keyboard (the home indicator, a hardware keyboard's
    /// shortcut bar are not); the DEBUG seam's height wins when set.
    func testKeyboardHeightFromBottomInset() {
        XCTAssertEqual(VideosLayout.keyboardHeight(bottomInset: 0, debug: nil), 0)
        XCTAssertEqual(VideosLayout.keyboardHeight(bottomInset: 34, debug: nil), 0)
        XCTAssertEqual(VideosLayout.keyboardHeight(bottomInset: 100, debug: nil), 0)
        XCTAssertEqual(VideosLayout.keyboardHeight(bottomInset: 101, debug: nil), 101)
        XCTAssertEqual(VideosLayout.keyboardHeight(bottomInset: 336, debug: nil), 336)
        XCTAssertEqual(VideosLayout.keyboardHeight(bottomInset: 34, debug: 300), 300)
        XCTAssertEqual(VideosLayout.keyboardHeight(bottomInset: 336, debug: 0), 336, "a zero seam is off")
    }

    /// Tabletop comes before wide, needs 160 above the crease and 140 below it, and ignores accessibility text.
    func testTabletopThresholds() {
        XCTAssertEqual(VideosLayout.mode(width: 1000, height: 700, accessibility: false, crease: 160), .tabletop)
        XCTAssertEqual(VideosLayout.mode(width: 1000, height: 700, accessibility: false, crease: 159), .wide)
        XCTAssertEqual(VideosLayout.mode(width: 1000, height: 700, accessibility: false, crease: 560), .tabletop)
        XCTAssertEqual(VideosLayout.mode(width: 1000, height: 700, accessibility: false, crease: 561), .wide)
        XCTAssertEqual(VideosLayout.mode(width: 600, height: 900, accessibility: true, crease: 450), .tabletop)
        // The wide threshold is a parameter (the `-videosDebugWideMinWidth` seam); the default stays 700.
        XCTAssertEqual(VideosLayout.mode(width: 466, height: 678, accessibility: false, crease: nil, minWidth: 300), .wide)
        XCTAssertEqual(VideosLayout.mode(width: 466, height: 678, accessibility: false, crease: nil), .compact)
    }

    /// The crease comes from WindowMetrics' rule (half-open, the inner display in landscape): the window's midline, from
    /// the area's top. Flat or folded: none.
    func testCreaseFromPosture() {
        let window = CGSize(width: 951, height: 669), area = CGRect(x: 0, y: 60, width: 951, height: 609)
        XCTAssertEqual(VideosLayout.crease(posture: .partiallyOpen, windowSize: window, frameInWindow: area) ?? -1, 669 / 2 - 60, accuracy: 0.01)
        XCTAssertNil(VideosLayout.crease(posture: .fullyOpen, windowSize: window, frameInWindow: area))
        XCTAssertNil(VideosLayout.crease(posture: .unavailable, windowSize: window, frameInWindow: area))
    }

    /// Wide: tool column (60) | monitor column | inspector (320), with 12 around and between them.
    func testWideMonitorColumn() {
        XCTAssertEqual(VideosLayout.wideToolColumn, 60)
        XCTAssertEqual(VideosLayout.wideInspectorWidth, 320)
        XCTAssertEqual(VideosLayout.wideMonitorColumn(width: 1180), 752)
        XCTAssertEqual(VideosLayout.wideMonitorColumn(width: 300), 0)
    }

    /// The DEBUG inspector width seam (`-videosDebugWideInspectorWidth`): unset, the inspector is the shipping 320; the mask
    /// UI test's 200 on the folded Duo's 382-point editor leaves the monitor a real 74-point column.
    func testWideInspectorWidthSeam() {
        XCTAssertNil(UserDefaults.standard.object(forKey: "videosDebugWideInspectorWidth"))
        XCTAssertEqual(VideosLayout.debugWideInspectorWidth, 320)
        XCTAssertEqual(VideosLayout.wideMonitorColumn(width: 382, inspector: 200), 74)
        XCTAssertEqual(VideosLayout.wideMonitorColumn(width: 382), 0, "the shipping inspector leaves none")
    }

    /// The viewer bar keeps the sequence's length while both timecodes and the transport (140) fit with 8-point gaps;
    /// narrower, the length goes first.
    func testViewerBarShowsLengthWhileItFits() {
        XCTAssertEqual(VideosLayout.transportSlot, 44)
        XCTAssertEqual(VideosLayout.viewerTransportWidth, 3 * VideosLayout.transportSlot + 8)
        XCTAssertTrue(VideosLayout.viewerBarShowsLength(width: 276, timecode: 60))
        XCTAssertFalse(VideosLayout.viewerBarShowsLength(width: 275, timecode: 60))
        XCTAssertTrue(VideosLayout.viewerBarShowsLength(width: 358, timecode: 60), "a phone's bar")
        XCTAssertFalse(VideosLayout.viewerBarShowsLength(width: 200, timecode: 60), "a narrow landscape column")
    }

    /// Tour item 7: the notice card covers the monitor's column only; in wide windows it starts past the tool column and
    /// ends where the monitor does, before the inspector (its 12pt paddings included). On a half-open fold it sits over
    /// the monitor in the upper half. Android twin noticeFrameCoversTheMonitorColumn.
    func testNoticeFrameCoversTheMonitorColumn() {
        XCTAssertEqual(VideosLayout.noticeFrame(mode: .compact, width: 402).x, 0)
        XCTAssertEqual(VideosLayout.noticeFrame(mode: .compact, width: 402).width, 402)
        XCTAssertEqual(VideosLayout.noticeFrame(mode: .landscape, width: 800).width, 800 * 0.42 + 24, accuracy: 0.01)
        let wide = VideosLayout.noticeFrame(mode: .wide, width: 1194)
        XCTAssertEqual(wide.x + 12, 12 + 60 + 12, "it starts where the monitor does")
        XCTAssertEqual(wide.x + wide.width - 12, 84 + VideosLayout.wideMonitorColumn(width: 1194), accuracy: 0.01)
        XCTAssertEqual(wide.x + wide.width, 1194 - 12 - 320, accuracy: 0.01, "never over the inspector")
        XCTAssertEqual(VideosLayout.noticeFrame(mode: .tabletop, width: 951).x, 0)
        XCTAssertEqual(VideosLayout.noticeFrame(mode: .tabletop, width: 951).width, 951)
    }

    /// The notice floats 8pt below the monitor's top edge (the monitor sits 8pt down when compact, 12pt otherwise; on a
    /// half-open fold, 12pt down in the upper half).
    func testNoticeFloatsBelowTheMonitorTop() {
        XCTAssertEqual(VideosLayout.noticeTop(mode: .compact), 16)
        XCTAssertEqual(VideosLayout.noticeTop(mode: .landscape), 20)
        XCTAssertEqual(VideosLayout.noticeTop(mode: .wide), 20)
        XCTAssertEqual(VideosLayout.noticeTop(mode: .tabletop), 20)
    }

    /// Tour item 12: the engine's "Mask (n)" reads in the app's language (English here); other names stay as they are.
    func testDefaultNames() {
        XCTAssertEqual(VideoDefaultNames.mask("Mask (3)"), "Mask (3)")
        XCTAssertEqual(VideoDefaultNames.mask("Face"), "Face")
        XCTAssertEqual(VideoDefaultNames.mask("My Mask (3)"), "My Mask (3)")
        XCTAssertEqual(VideoDefaultNames.engineNewText, "New Text")
    }

    /// Every iOS case of header-cases.json through EditorHeaderRules, with the label measured here (system font, body
    /// semibold) as the bar draws it; the measurement must agree with the case's `labelWidth` expectation.
    func testHeaderCases() throws {
        let cases = try SlidesSharedCases.json("shared/videos/ui/header-cases.json").array.filter { $0["platform"].text == "ios" }
        XCTAssertGreaterThanOrEqual(cases.count, 10)
        func item(_ name: String) -> EditorHeaderItem? {
            switch name { case "undo": .undo; case "redo": .redo; case "share": .share; case "more": .more; case "ask": .ask; default: nil }
        }
        for c in cases {
            let name = c["name"].text, width = CGFloat(c["width"].number)
            let all = c["items"].array.compactMap { item($0.text) }
            XCTAssertEqual(all, VideosChrome.headerItems, name)
            XCTAssertEqual(EditorHeaderRules.items(all, width: width), c["expectItems"].array.compactMap { item($0.text) }, name)
            let tabled = EditorHeaderRules.doneShowsLabel(width: width, labelWidth: CGFloat(c["labelWidth"].number), itemCount: all.count)
            XCTAssertEqual(tabled, c["expectDoneLabel"].flag, "\(name) (table label width)")
            if c["measure"].flag {
                let measured = EditorHeaderRules.doneLabelWidth(c["doneLabel"].text)
                XCTAssertEqual(measured, CGFloat(c["labelWidth"].number), accuracy: 1, "\(name): measured \(measured)")
                XCTAssertEqual(EditorHeaderRules.doneShowsLabel(width: width, labelWidth: measured, itemCount: all.count),
                               c["expectDoneLabel"].flag, "\(name) (measured \(measured))")
            }
        }
    }

    /// Ask Senko in the header (V5): between Redo and Share; Redo folds first, Share stays; the wide pill shows only where
    /// the bar has room.
    func testAskHeaderRules() {
        XCTAssertEqual(VideosChrome.headerItems, [.undo, .redo, .ask, .share, .more])
        XCTAssertEqual(EditorHeaderRules.items(VideosChrome.headerItems, width: 360), [.undo, .ask, .share, .more])
        XCTAssertEqual(EditorHeaderRules.items(VideosChrome.headerItems, width: 402), VideosChrome.headerItems)
        XCTAssertTrue(VideosChrome.showsAskPill(wide: true, headerWidth: 1024))
        XCTAssertFalse(VideosChrome.showsAskPill(wide: true, headerWidth: 382))
        XCTAssertFalse(VideosChrome.showsAskPill(wide: false, headerWidth: 1024))
    }

    /// A landscape phone with Ask Senko's sheet open (phase 4 plan, "Videos landscape"): the monitor column leaves the
    /// collapsed sheet's reach free at the foot (the monitor going down to 48 for it), so the transport under the monitor
    /// stays above the sheet and in reach. Closed (no reserve), the monitor is as before, at least 80.
    func testLandscapeMonitorLeavesTheCollapsedSheet() {
        let transport = VideosLayout.viewerBarHeight
        for height: CGFloat in [300, 322, 337, 360, 400] {
            for reserve: CGFloat in [96, 120, 150, 189] where height - reserve >= VideosLayout.landscapeAskMonitorMin + transport {
                let monitor = VideosLayout.landscapeMonitorHeight(height: height, column: 840 * 0.42, askReserve: reserve)
                XCTAssertGreaterThanOrEqual(monitor, VideosLayout.landscapeAskMonitorMin)
                XCTAssertLessThanOrEqual(monitor + transport + reserve, height + 0.01, "the transport above the sheet at \(height), reserve \(reserve)")
            }
        }
        let room = VideosLayout.landscapeTransportRoom
        XCTAssertEqual(VideosLayout.landscapeMonitorHeight(height: 390, column: 354, askReserve: 0), min(390 - room, 354 * 9 / 16))
        XCTAssertEqual(VideosLayout.landscapeMonitorHeight(height: 300, column: 354, askReserve: 0), 300 - room)
        XCTAssertEqual(VideosLayout.landscapeMonitorHeight(height: 180, column: 354, askReserve: 0), 80, "closed: at least 80")
        XCTAssertEqual(VideosLayout.landscapeMonitorHeight(height: 390, column: 354, askReserve: 120), 390 - room - 120)
        XCTAssertEqual(VideosLayout.landscapeMonitorHeight(height: 322, column: 354, askReserve: 189), 48, "open: down to 48")
    }

    func testRenameValidation() async throws {
        let model = try await openFixture()
        let original = model.projectTitle
        XCTAssertEqual(original, "Playback fixture")
        let revision = model.snapshot["revision"]
        // Blank: nothing changes and nothing is called.
        await model.rename("   \n ")
        XCTAssertEqual(model.projectTitle, original)
        XCTAssertEqual(model.snapshot["revision"], revision)
        // The same name (after trimming) is skipped: no undo step, the same revision.
        await model.rename("  \(original) ")
        XCTAssertEqual(model.snapshot["revision"], revision)
        // Long: trimmed and cut to 80 characters by grapheme, then to 80 scalars by whole characters (the adapter's
        // cut), so the family emoji (7 scalars) stays whole.
        let family = "👨‍👩‍👧‍👦"
        let long = "  " + String(repeating: "a", count: 70) + family + String(repeating: "b", count: 20) + "  "
        XCTAssertEqual(VideosChrome.validTitle(long), String(repeating: "a", count: 70) + family + "bbb")
        XCTAssertEqual(VideosChrome.validTitle(String(repeating: "a", count: 79) + family), String(repeating: "a", count: 79))
        XCTAssertEqual(VideosChrome.validTitle(String(repeating: "c", count: 100)), String(repeating: "c", count: 80))
        XCTAssertNil(VideosChrome.validTitle(" \t "))
        await model.rename(long)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.projectTitle, String(repeating: "a", count: 70) + family + "bbb")
        XCTAssertNotEqual(model.snapshot["revision"], revision)
        XCTAssertTrue(model.snapshot["canUndo"].flag, "a rename is an undoable edit")
        await model.rename("Holiday cut")
        XCTAssertEqual(model.projectTitle, "Holiday cut")
        // The library lists the new name once the project closes.
        model.close()
        let closed = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
        XCTAssertTrue(closed)
        XCTAssertTrue(model.projects.contains { $0.id == project?.id && $0.title == "Holiday cut" })
    }

    func testRenameKeepsPlaying() async throws {
        let model = try await openFixture()
        model.togglePlay()
        let playing = await VideoPlaybackFixture.wait(5) { model.playback.phase == .playing }
        XCTAssertTrue(playing, "phase \(model.playback.phase)")
        let stills = await model.worker.previewLog.count
        await model.rename("Renamed while playing")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.projectTitle, "Renamed while playing")
        XCTAssertEqual(model.playback.phase, .playing, "a rename is picture-neutral")
        let log = await model.worker.previewLog
        XCTAssertEqual(log.count, stills, "a rename renders no still")
    }

    func testShareMenuStates() async throws {
        let model = try await openFixture()
        XCTAssertEqual(model.shareFormats, [.h264, .prores, .mjpeg, .dnxhr, .gif, .wav, .project])
        XCTAssertTrue(model.canShare)
        for format in VideoShareFormat.allCases { XCTAssertTrue(model.isShareAvailable(format), format.rawValue) }
        // An empty sequence: no rendered formats, the project bundle still.
        let full = model.snapshot
        var root = full.object, sequence = full["sequence"].object
        sequence["durationFrames"] = .integer(0); root["sequence"] = .object(sequence)
        model.snapshot = .object(root)
        for format in VideoShareFormat.allCases where format.isVideo { XCTAssertFalse(model.isShareAvailable(format), format.rawValue) }
        XCTAssertTrue(model.isShareAvailable(.project))
        // Busy (an edit, an export): Share is unavailable as a whole.
        model.busy = true
        XCTAssertFalse(model.canShare)
        XCTAssertFalse(model.isShareAvailable(.project))
        model.busy = false
        model.progress = 0.4
        XCTAssertFalse(model.canShare, "an export is running")
        model.progress = nil
        model.snapshot = full
        XCTAssertEqual(VideoShareFormat.allCases.map(\.testID).last, "videos.share.project")
    }

    func testTitleDetail() {
        XCTAssertEqual(VideosChrome.titleDetail(frames: 360, rateNum: 30, rateDen: 1, width: 1920, height: 1080), "0:12 · 1920 × 1080 · 30 fps")
        XCTAssertEqual(VideosChrome.titleDetail(frames: 0, rateNum: 24, rateDen: 1, width: 1080, height: 1920), "0:00 · 1080 × 1920 · 24 fps")
        XCTAssertEqual(VideosChrome.titleDetail(frames: 111_639, rateNum: 30_000, rateDen: 1_001, width: 1280, height: 720), "1:02:05 · 1280 × 720 · 29.97 fps")
    }

    func testTitleDetailFromSnapshot() async throws {
        let model = try await openFixture()
        // The fixture: 4 s at 24 fps, 320 × 180.
        XCTAssertEqual(model.titleDetail, "0:04 · 320 × 180 · 24 fps")
    }

    func testSaveStateText() async throws {
        XCTAssertEqual(EditorHeaderRules.saveStateText(busy: false, saved: true, failed: false), "Saved")
        XCTAssertEqual(EditorHeaderRules.saveStateText(busy: true, saved: true, failed: false), "Editing…")
        XCTAssertEqual(EditorHeaderRules.saveStateText(busy: false, saved: false, failed: false), "Editing…")
        XCTAssertEqual(EditorHeaderRules.saveStateText(busy: false, saved: true, failed: true), "Not saved")
        let model = try await openFixture()
        let state = model.saveState
        XCTAssertEqual(EditorHeaderRules.saveStateText(busy: state.busy, saved: state.saved, failed: state.failed), "Saved")
        // A real edit (not a playhead move, M2) shows Editing… while it runs.
        model.run("file.newColorMatte", ["color": .string("#AF451F"), "seconds": .integer(1)])
        XCTAssertTrue(model.saveState.busy, "Editing… while the edit runs")
        let done = await VideoPlaybackFixture.wait(5) { !model.busy }
        XCTAssertTrue(done)
        XCTAssertEqual(model.saveState.saved, true)
    }

    func testToolTint() {
        XCTAssertEqual(VideosChrome.toolTint(selected: true, enabled: true), SenkoColor.ember)
        XCTAssertEqual(VideosChrome.toolTint(selected: false, enabled: true), SenkoColor.ink)
        XCTAssertEqual(VideosChrome.toolTint(selected: false, enabled: false), SenkoColor.secondary.opacity(0.45))
        XCTAssertNotEqual(VideosChrome.toolTint(selected: false, enabled: true), SenkoColor.ember, "tools are ink, not ember")
    }

    /// The agent (senko-videos) adds a 1 s matte to the open project, as the agent tool does, and posts the change.
    private func agentEdit(_ model: VideosModel) async throws {
        let project = try XCTUnwrap(project)
        let library = try VideosWorker.directory()
        let inspected = try JSONDecoder().decode(VideoJSON.self, from: VideoSession.agent(["inspect", project.id.uuidString], library: library))
        let version = inspected["version"].text.isEmpty ? inspected["output"]["version"] : inspected["version"]
        let request = try String(decoding: VideoJSON.object(["version": version, "id": .string("file.newColorMatte"), "params": .object(["color": .string("#2040c0"), "seconds": .integer(1)])]).data(), as: UTF8.self)
        _ = try VideoSession.agent(["run", project.id.uuidString, request], library: library)
        let before = model.snapshot["revision"]
        NotificationCenter.default.post(name: .senkoVideosChanged, object: nil)
        let shown = await VideoPlaybackFixture.wait(5) { model.senkoUpdate && !model.busy && model.snapshot["revision"] != before }
        XCTAssertTrue(shown, "the banner shows after the agent's edit")
    }

    /// The agent changed the open project: "Updated by Senko" shows.
    func testExternalChangeShowsSenkoBanner() async throws {
        let model = try await openFixture()
        XCTAssertFalse(model.senkoUpdate)
        let media = model.media.count
        try await agentEdit(model)
        XCTAssertEqual(model.media.count, media + 1)
        model.dismissSenkoUpdate()
        XCTAssertFalse(model.senkoUpdate)
    }

    /// The person's own edits never raise the banner, even when a change notice arrives after them.
    func testOwnEditKeepsBannerHidden() async throws {
        let model = try await openFixture()
        model.run("file.newColorMatte", ["color": .string("#AF451F"), "seconds": .integer(1)])
        let edited = await VideoPlaybackFixture.wait(5) { !model.busy }
        XCTAssertTrue(edited)
        NotificationCenter.default.post(name: .senkoVideosChanged, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        _ = await VideoPlaybackFixture.wait(5) { !model.busy }
        XCTAssertFalse(model.senkoUpdate)
    }

    /// Another edit after the agent's ends the banner, so its Undo can't take back the person's edit; selection keeps it.
    func testSenkoBannerEndsOnOwnEdit() async throws {
        let model = try await openFixture()
        try await agentEdit(model)
        let clip = try XCTUnwrap(model.tracks.flatMap { $0["items"].array }.first)["clip"]
        model.run("timeline.select", ["clips": .array([clip])])
        _ = await VideoPlaybackFixture.wait(5) { !model.busy && model.selectedClip != .null }
        XCTAssertTrue(model.senkoUpdate, "selecting is not an edit")
        let media = model.media.count
        model.run("file.newColorMatte", ["color": .string("#AF451F"), "seconds": .integer(1)])
        _ = await VideoPlaybackFixture.wait(5) { !model.busy }
        XCTAssertEqual(model.media.count, media + 1)
        XCTAssertFalse(model.senkoUpdate, "an own edit dismisses the banner")
        model.undoSenkoUpdate()
        _ = await VideoPlaybackFixture.wait(5) { !model.busy }
        XCTAssertEqual(model.media.count, media + 1, "a stale banner Undo does nothing")
    }

    /// The banner's Undo takes the agent's change back (one history with the agent).
    func testSenkoBannerUndo() async throws {
        let model = try await openFixture()
        let media = model.media.count
        try await agentEdit(model)
        XCTAssertEqual(model.media.count, media + 1)
        model.undoSenkoUpdate()
        XCTAssertFalse(model.senkoUpdate)
        let undone = await VideoPlaybackFixture.wait(5) { !model.busy && model.media.count == media }
        XCTAssertTrue(undone, "media \(model.media.count), was \(media)")
        XCTAssertNil(model.error)
    }

    // MARK: Banner Undo for a whole agent run (V5 Task 9)

    private func past(_ model: VideosModel) -> Int { model.snapshot["history"]["past"].array.count }

    /// Three agent steps while the banner is up: its Undo takes all three back in one History jump.
    func testBannerUndoRevertsWholeAgentRun() async throws {
        let model = try await openFixture()
        let media = model.media.count, start = past(model)
        for _ in 0..<3 { try await agentEdit(model) }
        XCTAssertEqual(model.media.count, media + 3)
        XCTAssertEqual(past(model), start + 3)
        model.undoSenkoUpdate()
        XCTAssertFalse(model.senkoUpdate)
        let undone = await VideoPlaybackFixture.wait(10) { !model.busy && model.media.count == media }
        XCTAssertTrue(undone, "media \(model.media.count), was \(media)")
        XCTAssertEqual(past(model), start, "History is back where the run started")
        XCTAssertEqual(model.snapshot["history"]["redo"].array.count, 3, "the run's steps are redo steps")
        XCTAssertNil(model.error)
    }

    /// An own edit between agent steps ends the run: the banner that comes back takes back only the agent step after it.
    func testBannerUndoAfterOwnEditOnlyLastStep() async throws {
        let model = try await openFixture()
        let media = model.media.count
        try await agentEdit(model)
        try await agentEdit(model)
        model.run("file.newColorMatte", ["color": .string("#AF451F"), "seconds": .integer(1)])
        _ = await VideoPlaybackFixture.wait(5) { !model.busy }
        XCTAssertFalse(model.senkoUpdate, "an own edit dismisses the banner")
        let beforeLast = past(model)
        try await agentEdit(model)
        XCTAssertEqual(model.media.count, media + 4)
        model.undoSenkoUpdate()
        let undone = await VideoPlaybackFixture.wait(10) { !model.busy && model.media.count == media + 3 }
        XCTAssertTrue(undone, "media \(model.media.count), want \(media + 3)")
        XCTAssertEqual(past(model), beforeLast, "only the agent's last step is undone")
        XCTAssertNil(model.error)
    }

    /// A full History (50 steps): `past` stops growing, so the run is counted by `history.serial`; the jump still lands
    /// right before the run.
    func testBannerUndoOnAFullHistory() async throws {
        let model = try await openFixture()
        let fill = (0..<49).map { _ in (id: "file.newColorMatte", params: ["color": VideoJSON.string("#AF451F"), "seconds": .integer(1)]) }
        await model.runAll(fill)?.value
        XCTAssertEqual(past(model), 49)
        let media = model.media.count
        for _ in 0..<3 { try await agentEdit(model) }
        XCTAssertEqual(past(model), VideoSenkoRun.historyLimit, "History is full")
        model.undoSenkoUpdate()
        let undone = await VideoPlaybackFixture.wait(10) { !model.busy && model.media.count == media }
        XCTAssertTrue(undone, "media \(model.media.count), was \(media)")
        XCTAssertEqual(past(model), VideoSenkoRun.historyLimit - 3)
        XCTAssertNil(model.error)
    }

    /// The run's bookkeeping: agent pushes add up while the banner is up; a jump only when every step since the run began
    /// is the agent's and still on History; else one Undo.
    func testSenkoRunRules() {
        typealias H = VideoSenkoRun.History
        // A fresh run: 3 pushes from past 4 (serial 10).
        var run = VideoSenkoRun.next(nil, from: H(past: 4, serial: 10), to: H(past: 5, serial: 11))
        run = VideoSenkoRun.next(run, from: H(past: 5, serial: 11), to: H(past: 7, serial: 13))
        XCTAssertEqual(run.steps, 3)
        XCTAssertEqual(run.undo(at: H(past: 7, serial: 13)), .jump(4))
        // One agent step: plain Undo (as before).
        XCTAssertEqual(VideoSenkoRun.next(nil, from: H(past: 4, serial: 10), to: H(past: 5, serial: 11)).undo(at: H(past: 5, serial: 11)), .undoLast)
        // A step nobody counted (serial moved on): one Undo.
        XCTAssertEqual(run.undo(at: H(past: 8, serial: 14)), .undoLast)
        // The agent undid within the run (past fell without a push): the run is no longer clean.
        let undid = VideoSenkoRun.next(run, from: H(past: 7, serial: 13), to: H(past: 6, serial: 13))
        XCTAssertEqual(undid.undo(at: H(past: 6, serial: 13)), .undoLast)
        // An undo and a push in one sync: past stays, serial +1.
        let mixed = VideoSenkoRun.next(run, from: H(past: 7, serial: 13), to: H(past: 7, serial: 14))
        XCTAssertEqual(mixed.undo(at: H(past: 7, serial: 14)), .undoLast)
        // No push (only editor state moved): nothing to add.
        XCTAssertEqual(VideoSenkoRun.next(run, from: H(past: 7, serial: 13), to: H(past: 7, serial: 13)).undo(at: H(past: 7, serial: 13)), .jump(4))
    }

    /// History capped at 50: `past` stays 50 while the serial grows. A run still on History jumps to `past - steps`; a
    /// run whose first steps fell off the bottom falls back to one Undo.
    func testSenkoRunOnAFullHistory() {
        typealias H = VideoSenkoRun.History
        let limit = VideoSenkoRun.historyLimit
        XCTAssertEqual(limit, 50)
        var run = VideoSenkoRun.next(nil, from: H(past: 48, serial: 100), to: H(past: 49, serial: 101))
        run = VideoSenkoRun.next(run, from: H(past: 49, serial: 101), to: H(past: 50, serial: 102))
        run = VideoSenkoRun.next(run, from: H(past: 50, serial: 102), to: H(past: 50, serial: 103))
        XCTAssertEqual(run.steps, 3)
        XCTAssertEqual(run.undo(at: H(past: 50, serial: 103)), .jump(47), "senkoFirstPast (48) moved down by the one trimmed step")
        // Already full when it began: still a jump.
        let full = VideoSenkoRun.next(nil, from: H(past: 50, serial: 200), to: H(past: 50, serial: 205))
        XCTAssertEqual(full.undo(at: H(past: 50, serial: 205)), .jump(45))
        // 52 agent steps: the run's first two fell off the bottom, so the jump target is gone: one Undo.
        let long = VideoSenkoRun.next(nil, from: H(past: 10, serial: 300), to: H(past: 50, serial: 352))
        XCTAssertEqual(long.steps, 52)
        XCTAssertEqual(long.undo(at: H(past: 50, serial: 352)), .undoLast)
        // Exactly the whole History: row 0 is the state before the run.
        let whole = VideoSenkoRun.next(nil, from: H(past: 0, serial: 0), to: H(past: 50, serial: 50))
        XCTAssertEqual(whole.undo(at: H(past: 50, serial: 50)), .jump(0))
    }

    /// At the cap, the agent undoing one of its steps and pushing another in one sync keeps the counts of a plain trim:
    /// rows 1–48 the person's, 49–50 the agent's. The rows below no longer match, so the run is unclean and the banner's
    /// Undo is one step (a jump to 47 would take back the person's step 48).
    func testSenkoRunAgentUndoAtTheCap() {
        typealias H = VideoSenkoRun.History
        let own = (1...48).map { "Own \($0)" }
        var run = VideoSenkoRun.next(nil, from: H(labels: own, serial: 48), to: H(labels: own + ["A1"], serial: 49))
        run = VideoSenkoRun.next(run, from: H(labels: own + ["A1"], serial: 49), to: H(labels: own + ["A1", "A2"], serial: 50))
        XCTAssertEqual(run.undo(at: H(labels: own + ["A1", "A2"], serial: 50)), .jump(48))
        // A plain trim (one push at the cap): the old rows slide down by one.
        let trimmed = Array(own.dropFirst()) + ["A1", "A2", "A3"]
        let plain = VideoSenkoRun.next(run, from: H(labels: own + ["A1", "A2"], serial: 50), to: H(labels: trimmed, serial: 51))
        XCTAssertEqual(plain.undo(at: H(labels: trimmed, serial: 51)), .jump(47))
        // Undo A2 and push A3 in one sync: still 50 rows, serial +1, but the rows didn't slide.
        let mixed = own + ["A1", "A3"]
        let undid = VideoSenkoRun.next(run, from: H(labels: own + ["A1", "A2"], serial: 50), to: H(labels: mixed, serial: 51))
        XCTAssertEqual(undid.steps, 3)
        XCTAssertEqual(undid.undo(at: H(labels: mixed, serial: 51)), .undoLast)
        // Below the cap the rows must stay as they were too.
        XCTAssertEqual(VideoSenkoRun.next(nil, from: H(labels: ["a", "b"], serial: 2), to: H(labels: ["a", "x", "c"], serial: 3))
            .undo(at: H(labels: ["a", "x", "c"], serial: 3)), .undoLast)
        XCTAssertEqual(H(.object(["history": .object(["past": .array([.string("Split")]), "serial": .integer(3)])])), H(labels: ["Split"], serial: 3))
    }

    /// A jump the editor refuses (a clip action on its way) keeps the banner and its Undo; once free, Undo takes the run back.
    func testBannerUndoKeptWhenJumpRefused() async throws {
        let model = try await openFixture()
        let media = model.media.count
        for _ in 0..<2 { try await agentEdit(model) }
        model.clipActionPending = true
        model.undoSenkoUpdate()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(model.senkoUpdate, "the banner stays")
        XCTAssertEqual(model.media.count, media + 2, "nothing undone")
        model.clipActionPending = false
        model.undoSenkoUpdate()
        let undone = await VideoPlaybackFixture.wait(10) { !model.busy && model.media.count == media }
        XCTAssertTrue(undone, "media \(model.media.count), was \(media)")
        XCTAssertFalse(model.senkoUpdate)
    }

    /// A rename while the model is busy waits for it instead of being dropped.
    func testRenameQueuedWhileBusy() async throws {
        let model = try await openFixture()
        model.run("playhead.set", ["frame": .integer(3)])
        XCTAssertTrue(model.busy)
        await model.rename("Queued name")
        XCTAssertEqual(model.projectTitle, "Queued name")
        XCTAssertNil(model.error)
    }

    /// Two renames queued behind busy work: only the latest name lands (Android's queue, ruling M4).
    func testRenameLatestWins() async throws {
        let model = try await openFixture()
        model.run("playhead.set", ["frame": .integer(3)])
        XCTAssertTrue(model.busy)
        let first = Task { await model.rename("First name") }
        let second = Task { await model.rename("Second name") }
        await first.value; await second.value
        XCTAssertEqual(model.projectTitle, "Second name")
        XCTAssertNil(model.error)
        // Nothing stays queued: a later busy spell renames nothing.
        model.run("playhead.set", ["frame": .integer(4)])
        _ = await VideoPlaybackFixture.wait(10) { !model.busy }
        XCTAssertEqual(model.projectTitle, "Second name")
    }

    /// The phone column's monitor leaves the timeline its header, ruler and two tracks (I1; same numbers as Android).
    func testCompactMonitorHeight() {
        XCTAssertEqual(VideosLayout.compactMonitorHeight(width: 360, height: 520), 336 * 9 / 16, accuracy: 0.01)
        XCTAssertEqual(VideosLayout.compactMonitorHeight(width: 500, height: 450), 450 - VideosLayout.viewerBarHeight - 24 - 212, accuracy: 0.01)
        XCTAssertEqual(VideosLayout.compactMonitorHeight(width: 360, height: 300), 120, accuracy: 0.01)
        XCTAssertEqual(VideosLayout.compactMonitorHeight(width: 424, height: 2000), 400 * 9 / 16, accuracy: 0.01)
        for h in stride(from: 300, through: 1400, by: 50) {
            let m = VideosLayout.compactMonitorHeight(width: 375, height: CGFloat(h))
            XCTAssertTrue(m == 120 || CGFloat(h) - m - VideosLayout.viewerBarHeight - 24 >= VideosLayout.compactTimelineMin - 0.01, "\(h)")
        }
    }

    /// "Editing…" only for work that changes the project (M2): a frame step or a selection keeps "Saved".
    func testSaveStateIgnoresPlayheadMoves() async throws {
        for id in ["playhead.set", "playhead.step", "timeline.select", "project.select"] { XCTAssertFalse(VideosChrome.commandEdits(id), id) }
        for id in ["edit.undo", "sequence.addEdit", "file.newColorMatte", "edit.clear"] { XCTAssertTrue(VideosChrome.commandEdits(id), id) }
        let model = try await openFixture()
        model.run("playhead.step", ["frames": .integer(1)])
        XCTAssertTrue(model.busy)
        XCTAssertFalse(model.saveState.busy, "a frame step is not an edit")
        _ = await VideoPlaybackFixture.wait(10) { !model.busy }
        model.run("file.newColorMatte", ["color": .string("#AF451F"), "seconds": .integer(1)])
        XCTAssertTrue(model.saveState.busy, "an edit is")
        _ = await VideoPlaybackFixture.wait(10) { !model.busy }
        XCTAssertFalse(model.saveState.busy)
    }

    /// ⋯ › Delete: the folder goes, the library no longer lists it, the editor closes.
    func testDeleteOpenProject() async throws {
        let model = try await openFixture()
        let project = try XCTUnwrap(project)
        await model.deleteOpenProject()?.value
        XCTAssertNil(model.error)
        XCTAssertFalse(model.open)
        XCTAssertFalse(FileManager.default.fileExists(atPath: project.root.path))
        XCTAssertFalse(model.projects.contains { $0.id == project.id })
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: VideosWorker.directory().path).filter { $0.hasPrefix(".deleting-") }
        XCTAssertEqual(leftovers, [])
    }
    // MARK: V4 wide inspector

    /// The inspector's tabs: Media, Properties, History with their ids and icons, drawn by the shared EditorPanelTabs.
    func testInspectorTabs() {
        XCTAssertEqual(VideoInspectorTab.allCases, [.media, .properties, .history])
        XCTAssertEqual(VideoInspectorTab.allCases.map(\.testID),
                       ["videos.inspector.tab.media", "videos.inspector.tab.properties", "videos.inspector.tab.history"])
        XCTAssertEqual(VideoInspectorTab.allCases.map(\.symbol), ["photo.on.rectangle", "slider.horizontal.3", "clock.arrow.circlepath"])
        XCTAssertEqual(VideoInspectorTab.allCases.map(\.title), ["Media", "Properties", "History"])
    }

    /// Wide shows tools, History, forms and the Media/Clip panels inline (no sheet); Share stays a sheet everywhere.
    func testWideKeepsOnlyShareAsSheet() {
        for host in [VideoInspectorRules.Host.tools, .history, .command, .panel] {
            XCTAssertFalse(VideoInspectorRules.isSheet(host, mode: .wide), "\(host)")
            for mode in [VideosLayoutMode.compact, .landscape, .tabletop] { XCTAssertTrue(VideoInspectorRules.isSheet(host, mode: mode), "\(host) \(mode)") }
        }
        for mode in [VideosLayoutMode.compact, .wide, .landscape, .tabletop] { XCTAssertTrue(VideoInspectorRules.isSheet(.share, mode: mode)) }
    }

    /// Properties hosts the open form first (a command form, which covers the Title and Transition panels), then the tools
    /// list, then the selected clip, else the project's summary.
    func testPropertiesContentOrder() {
        XCTAssertEqual(VideoInspectorRules.properties(command: true, tools: true, clip: true), .command)
        XCTAssertEqual(VideoInspectorRules.properties(command: false, tools: true, clip: true), .tools)
        XCTAssertEqual(VideoInspectorRules.properties(command: false, tools: false, clip: true), .clip)
        XCTAssertEqual(VideoInspectorRules.properties(command: false, tools: false, clip: false), .project)
    }

    /// Entering wide: an open History sheet becomes the History tab, a form or the tools the Properties tab, the Media
    /// panel the Media tab and the Clip panel Properties; with nothing up the tab is kept.
    func testTabOnEnteringWide() {
        typealias R = VideoInspectorRules
        XCTAssertEqual(R.tabEnteringWide(current: .media, history: true, form: false, panel: nil), .history)
        XCTAssertEqual(R.tabEnteringWide(current: .media, history: false, form: true, panel: nil), .properties)
        XCTAssertEqual(R.tabEnteringWide(current: .history, history: false, form: false, panel: .media), .media)
        XCTAssertEqual(R.tabEnteringWide(current: .media, history: false, form: false, panel: .clip), .properties)
        XCTAssertEqual(R.tab(for: .media), .media)
        XCTAssertEqual(R.tab(for: .clip), .properties)
        XCTAssertEqual(R.tabEnteringWide(current: .history, history: false, form: false, panel: nil), .history)
    }

    /// The wide top row (monitor and transport beside the inspector) is at least half the workspace, so the inspector
    /// has room for a form even when the monitor column is narrow (an unfolded fold); a large monitor sets it.
    /// Tabletop's flat half scrolls (transport and timeline; the context bar and tool strip stay pinned) at large text,
    /// or when, at rest, it is shorter than the transport, the context bar, the strip and the timeline's header row.
    func testTabletopFlatHalfScrolls() {
        XCTAssertEqual(VideosLayout.tabletopFlatMin, VideosLayout.viewerBarHeight + 12 + 48 + 64 + 64)
        XCTAssertFalse(VideosLayout.tabletopFlatScrolls(height: 534, crease: 229, accessibility: false), "the Duo's 297")
        XCTAssertTrue(VideosLayout.tabletopFlatScrolls(height: 534, crease: 229, accessibility: true))
        XCTAssertTrue(VideosLayout.tabletopFlatScrolls(height: 700, crease: 560, accessibility: false), "a crease near the 140 minimum")
        XCTAssertFalse(VideosLayout.tabletopFlatScrolls(height: 700, crease: 456, accessibility: false), "exactly 236")
        XCTAssertTrue(VideosLayout.tabletopFlatScrolls(height: 700, crease: 457, accessibility: false), "235, one under")
    }

    func testWideTopRowHeight() {
        XCTAssertEqual(VideosLayout.wideTopHeight(monitor: 346, height: 760), 346 + VideosLayout.viewerBarHeight)
        XCTAssertEqual(VideosLayout.wideTopHeight(monitor: 120, height: 600), 300)
    }

    /// The viewer panel's 48-point bar (timecode, transport, length) replaces the 72 points every formula kept for the
    /// transport row: where the monitor's height is linear in that allowance, it grows by exactly 24.
    func testViewerBarHeightUsedByWideAndCompactMonitorHeights() {
        let bar = VideosLayout.viewerBarHeight
        XCTAssertEqual(bar, 48)
        // Wide: 0.55 of the height less the bar (a wide column, so the 16:9 cap does not bind).
        XCTAssertEqual(VideosLayout.wideMonitorHeight(column: 2000, height: 1000), 1000 * 0.55 - bar, accuracy: 0.01)
        XCTAssertEqual(VideosLayout.wideMonitorHeight(column: 2000, height: 1000) - (1000 * 0.55 - 72), 24, accuracy: 0.01)
        XCTAssertEqual(VideosLayout.wideTopHeight(monitor: 500, height: 600), 500 + bar)
        // Compact: the timeline's room binds (height - bar - 24 - timeline minimum).
        XCTAssertEqual(VideosLayout.compactMonitorHeight(width: 500, height: 450), 450 - bar - 24 - 212, accuracy: 0.01)
        XCTAssertEqual(VideosLayout.compactMonitorHeight(width: 500, height: 450) - (450 - 72 - 24 - 212), 24, accuracy: 0.01)
        // Landscape: the column keeps the bar and its gaps under the monitor.
        XCTAssertEqual(VideosLayout.landscapeTransportRoom, bar + 64)
        XCTAssertEqual(VideosLayout.landscapeMonitorHeight(height: 300, column: 354, askReserve: 0) - (300 - 136), 24, accuracy: 0.01)
        // Tabletop: the flat half's least room starts with the bar.
        XCTAssertEqual(VideosLayout.tabletopFlatMin, bar + 12 + 48 + 64 + 64)
    }

    /// Tabletop: the upright half ends 8 above the crease, the flat half starts 8 below it. With the keyboard up the flat
    /// half keeps 220 above it (the Photos rule), the upright half giving way down to the 160 tabletop needs above the
    /// crease. A form's sheet is never taller than the flat half.
    func testTabletopSplit() {
        let split = VideosLayout.tabletopSplit(crease: 400, visible: 900, keyboard: 0)
        XCTAssertEqual(split.upper, 392)
        XCTAssertEqual(split.flatTop, 408)
        // A keyboard that leaves the flat half its room changes nothing.
        XCTAssertEqual(VideosLayout.tabletopSplit(crease: 400, visible: 800, keyboard: 300), split)
        // Squeezed: 500 visible, 220 of them for the flat half.
        let squeezed = VideosLayout.tabletopSplit(crease: 450, visible: 500, keyboard: 400)
        XCTAssertEqual(squeezed.upper, 264)
        XCTAssertEqual(squeezed.flatTop, 280)
        XCTAssertEqual(500 - squeezed.flatTop, VideosLayout.tabletopTypingRoom)
        // Never below the 160 above the crease, so the preview being typed on stays in view.
        let floor = VideosLayout.tabletopSplit(crease: 229, visible: 234, keyboard: 300)
        XCTAssertEqual(floor.upper, 152)
        XCTAssertEqual(floor.flatTop, 168)
        // A detent counts from the bottom safe inset (as the area does) and the sheet floats 8 above it: the Duo's 534-pt
        // area with flatTop 237 gets 289, so the sheet's top lands on flatTop (297 put it 8 higher, 331 a further 34).
        XCTAssertEqual(VideosLayout.tabletopSheetHeight(areaHeight: 534, flatTop: 237), 289)
        XCTAssertEqual(VideosLayout.tabletopSheetHeight(areaHeight: 534, flatTop: 530), 0, "never negative")
        // A keyboard lifts a sheet by its height: the typing detent gives that back (the top stays on flatTop), never
        // under 120 (V4 final review M4).
        XCTAssertEqual(VideosLayout.tabletopTypingSheetHeight(cap: 289, keyboard: 100), 189)
        XCTAssertEqual(VideosLayout.tabletopTypingSheetHeight(cap: 289, keyboard: 300), 120)
    }

    /// A form's unsaved values outlive its view while the same form stays open (a mode change moves it between the sheet
    /// and the inspector), and are dropped once another form, or none, is open. Keys are scoped by form ("<form>/<key>"),
    /// so a new form's values written before the editor notices the change are kept.
    func testFormDraftsFollowTheOpenForm() {
        let drafts = VideoFormDrafts()
        drafts.open("clip.audioGain")
        XCTAssertNil(drafts.value(for: "clip.audioGain/params", as: [String: VideoJSON].self))
        drafts.set("clip.audioGain/params", ["db": VideoJSON.number(6)])
        drafts.open("clip.audioGain")
        XCTAssertEqual(drafts.value(for: "clip.audioGain/params", as: [String: VideoJSON].self), ["db": .number(6)])
        drafts.set("clip.audioGain/chosen", Optional<String>.none)
        XCTAssertEqual(drafts.value(for: "clip.audioGain/chosen", as: String?.self), .some(nil))
        drafts.set("masks.set/started", true)
        drafts.open("masks.set")
        XCTAssertNil(drafts.value(for: "clip.audioGain/params", as: [String: VideoJSON].self), "the old form's values go")
        XCTAssertEqual(drafts.value(for: "masks.set/started", as: Bool.self), true, "the new form's early values stay")
        drafts.set("tools/x/params", 1)
        drafts.open("tools")
        XCTAssertEqual(drafts.value(for: "tools/x/params", as: Int.self), 1, "a form pushed in Editing tools belongs to it")
        drafts.open(nil)
        XCTAssertNil(drafts.value(for: "tools/x/params", as: Int.self))
    }

    /// The open form owns what it shows: a close or a replacement bumps the generation and ends the closing form's mask or
    /// points at once; a shape the next form already shows is never cleared by the old one; the same form staying open
    /// (moving between its sheet and the inspector, another tab) bumps nothing. Editing tools count as a form.
    func testFormChangeEndsOnlyItsOwnShape() {
        let model = VideosModel()
        model.selectedCommand = VideosModel.transitionPanelCommand
        let closing = model.formGeneration
        model.previewTarget = .mask(clip: 1, effect: 0, mask: 0); model.previewShapeOwner = closing
        model.selectedCommand = VideosModel.transitionPanelCommand
        XCTAssertEqual(model.formGeneration, closing, "the same form: nothing changes")
        XCTAssertNotNil(model.previewTarget)
        model.selectedCommand = VideosModel.titlePanelCommand
        XCTAssertEqual(model.formGeneration, closing + 1)
        XCTAssertNil(model.previewTarget, "the replaced form's mask goes with it")
        model.previewTarget = .point(clip: 1, effect: 1, param: "center"); model.previewShapeOwner = model.formGeneration
        model.endPreviewShape(owner: closing)
        XCTAssertEqual(model.previewTarget, .point(clip: 1, effect: 1, param: "center"), "the closed form never clears the next one's points")
        model.toolsOpen = true
        XCTAssertEqual(model.formGeneration, closing + 2, "Editing tools are a form change too")
        XCTAssertNil(model.previewTarget)
        model.selectedCommand = nil; model.toolsOpen = false
    }

    /// Drafts: removing and dropping keys, typing kept apart and dropped with its form, and which fields have the keyboard.
    func testFormDraftsTypingAndFocus() {
        let drafts = VideoFormDrafts()
        drafts.setTyping("clip.audioGain/typing.db", "6")
        XCTAssertEqual(drafts.typing("clip.audioGain/typing.db", as: String.self), "6")
        drafts.open("clip.audioGain")
        XCTAssertEqual(drafts.typing("clip.audioGain/typing.db", as: String.self), "6", "the same form keeps it")
        drafts.open(nil)
        XCTAssertNil(drafts.typing("clip.audioGain/typing.db", as: String.self))
        let field = UUID()
        XCTAssertFalse(drafts.anyFocused)
        drafts.setFocused("titlePanel.text", field, true)
        XCTAssertTrue(drafts.anyFocused)
        drafts.setFocused("titlePanel.text", field, false)
        XCTAssertFalse(drafts.anyFocused)
        drafts.set("tools/cmd:a/params", 1); drafts.set("tools/tools.chosen", 2)
        drafts.drop(prefix: "tools/cmd:")
        XCTAssertNil(drafts.value(for: "tools/cmd:a/params", as: Int.self))
        drafts.remove("tools/tools.chosen")
        XCTAssertNil(drafts.value(for: "tools/tools.chosen", as: Int.self))
    }
}

