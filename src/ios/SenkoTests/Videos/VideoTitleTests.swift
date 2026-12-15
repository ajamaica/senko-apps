import CoreGraphics
import XCTest
@testable import Senko

/// Videos V3 titles (iOS): typing is sent debounced as one undo step, an empty title deletes its layer, the Title panel's
/// controls write one command each, and a tap on a selected title starts typing only after the double-tap window. The
/// engine is a recorder (`VideosModel.previewCalls`); the view is the 1280 × 720 frame, so view points are sequence pixels.
@MainActor
final class VideoTitleTests: XCTestCase {
    private var steps: [(id: String, params: [String: VideoJSON])] = []
    private func commands(_ id: String) -> [VideoJSON] { steps.filter { $0.id == id }.map { .object($0.params) } }
    private let size = CGSize(width: 1280, height: 720)
    private let target = VideoTitleTarget(clip: 7, layer: 0)

    private static func points(_ points: [(Double, Double)]) -> VideoJSON { .array(points.map { .array([.number($0.0), .number($0.1)]) }) }

    /// The fixture's "Senko" title (clip 7, its text layer is effect 2) over nothing else.
    private static let title: VideoJSON = .object([
        "kind": .string("layer"), "clip": .integer(7), "track": .string("V2"), "layer": .integer(0), "effectIndex": .integer(2),
        "name": .string("Senko"), "text": .string("Senko"), "locked": .bool(false),
        "quad": points([(640, 300), (850, 300), (850, 360), (640, 360)]),
        "matrix": .array([1, 0, 0, 1, 0, 0].map { .number($0) }), "parent": .array([1, 0, 0, 1, 0, 0].map { .number($0) }),
        "pivot": .array([.number(640), .number(360)]), "position": .array([.number(640), .number(360)]),
        "anchor": .array([.number(0), .number(0)]), "scale": .number(100), "scaleWidth": .number(100), "rotation": .number(0),
        "animated": .object(["position": .bool(false), "scale": .bool(false), "rotation": .bool(false)]), "path": .array([])])

    private static let snapshot: VideoJSON = .object([
        "revision": .integer(1),
        "sequence": .object([
            "playhead": .integer(0), "durationFrames": .integer(144), "selection": .array([.integer(7)]),
            "settings": .object(["width": .integer(1280), "height": .integer(720), "frame_rate": .object(["num": .integer(24), "den": .integer(1)])]),
            "video": .array([.object(["items": .array([.object([
                "clip": .integer(7), "durationFrames": .integer(48),
                "effects": .array([.object(["effect": .string("motion")]), .object(["effect": .string("opacity")]),
                                   .object(["effect": .string("graphic_text"),
                                            "params": .object(["text": .object(["value": .string("Senko")]), "size": .object(["value": .number(72)])])])])])])])])])])

    private func makeModel() async -> VideosModel {
        steps = []
        let model = VideosModel()
        model.previewCalls = VideoPreviewCalls(
            overlays: { time in
                .object(["revision": .integer(1), "time": .integer(time), "frame": .array([.integer(1280), .integer(720)]), "items": .array([Self.title])])
            },
            run: { [weak self] in self?.steps += $0 })
        model.snapshot = Self.snapshot
        await model.refreshOverlays()
        return model
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    func testSnapshotFindsTheTextLayer() async {
        let model = await makeModel()
        XCTAssertEqual(model.titleEffectIndex(target), 2, "layer 0 is the clip's third effect")
        XCTAssertEqual(model.firstTitle(in: model.snapshotClip(7)), target)
        XCTAssertEqual(model.titleParam(target, "size"), .number(72))
        XCTAssertNil(model.titleEffectIndex(VideoTitleTarget(clip: 7, layer: 1)), "no second layer")
    }

    /// Five changes inside the debounce send one `graphics.setText` with the latest text; ending sends the one change
    /// still waiting. The session's first command starts its undo step (merge false: a typing session never merges into
    /// the one before it), the rest merge into it.
    func testTypingCoalescesToOneSetTextStream() async throws {
        let model = await makeModel()
        model.beginTitleTyping(target, text: "Senko", inline: true)
        for text in ["Senko ", "Senko i", "Senko is", "Senko is h", "Senko is he"] { model.typeTitle(text) }
        XCTAssertTrue(steps.isEmpty, "nothing is sent while typing goes on")
        await wait(VideosModel.titleDebounce + 0.3)
        var sets = commands("graphics.setText")
        XCTAssertEqual(sets.count, 1, "\(steps.map(\.id))")
        XCTAssertEqual(sets.first?["text"], .string("Senko is he"))
        XCTAssertEqual(sets.first?["clip"], .integer(7))
        XCTAssertEqual(sets.first?["layer"], .integer(0))
        XCTAssertEqual(sets.first?["merge"], .bool(false), "the session's first command opens its undo step")
        model.typeTitle("Senko is here")
        model.endTitleEditing()
        sets = commands("graphics.setText")
        XCTAssertEqual(sets.count, 2, "ending sends the change still waiting")
        XCTAssertEqual(sets.last?["text"], .string("Senko is here"))
        XCTAssertEqual(sets.last?["merge"], .bool(true), "and merges into the session's step")
        XCTAssertNil(model.titleEditing)
        await wait(VideosModel.titleDebounce + 0.2)
        XCTAssertEqual(steps.count, 2, "the cancelled debounce sends nothing more")
    }

    /// Ending with nothing changed sends nothing.
    func testUnchangedSessionSendsNothing() async {
        let model = await makeModel()
        model.beginTitleTyping(target, text: "Senko", inline: true)
        model.typeTitle("Senko!")
        model.typeTitle("Senko")
        model.endTitleEditing()
        XCTAssertTrue(steps.isEmpty, "\(steps.map(\.id))")
    }

    /// An empty title on end deletes its layer (one more undo step) and leaves nothing selected.
    func testEmptyTitleDeletesLayer() async {
        let model = await makeModel()
        model.previewTarget = .layer(clip: 7, layer: 0)
        model.beginTitleTyping(target, text: "Senko", inline: true)
        model.typeTitle("")
        await wait(VideosModel.titleDebounce + 0.3)
        XCTAssertEqual(commands("graphics.setText").first?["text"], .string(""), "the empty text shows while typing")
        model.endTitleEditing()
        XCTAssertEqual(steps.map(\.id), ["graphics.setText", "graphics.deleteLayer"])
        XCTAssertEqual(commands("graphics.deleteLayer").first?["clip"], .integer(7))
        XCTAssertEqual(commands("graphics.deleteLayer").first?["layer"], .integer(0))
        XCTAssertNil(model.previewTarget)
        XCTAssertNil(model.titleEditing)
    }

    /// The Size slider writes once, on release: one `graphics.set` with the one property.
    func testSizeSliderSendsOneSet() async throws {
        let model = await makeModel()
        var gate = VideoReleaseGate()
        func commit(_ value: Double?) { if let value { model.setTitleProp(target, "size", .number(value)) } }
        gate.began(72)
        for _ in [80.0, 120, 160] { XCTAssertFalse(gate.changed(), "held while the thumb moves") }
        XCTAssertTrue(steps.isEmpty)
        commit(gate.ended(160))
        let sets = commands("graphics.set")
        XCTAssertEqual(sets.count, 1, "\(steps.map(\.id))")
        XCTAssertEqual(sets.first?["props"].object, ["size": .number(160)], "one property")
        XCTAssertEqual(sets.first?["layer"], .integer(0))
        // A drag that ends where it began writes nothing; a change with no drag is written (later, by the slider).
        gate.began(160)
        commit(gate.ended(160))
        XCTAssertEqual(steps.count, 1)
        XCTAssertTrue(gate.changed())
    }

    /// Duration: one `timeline.trim` of the clip's end by the difference, in whole frames.
    func testDurationTrimsTheEnd() async {
        let model = await makeModel()
        model.setTitleDuration(target, seconds: 3)
        let trims = commands("timeline.trim")
        XCTAssertEqual(trims.count, 1)
        XCTAssertEqual(trims.first?["edge"], .string("out"))
        XCTAssertEqual(trims.first?["mode"], .string("regular"))
        XCTAssertEqual(trims.first?["delta"], .integer(24 * model.ticksPerFrame), "48 → 72 frames")
    }

    /// A tap on the selected title starts typing once the double-tap window passes; the first tap of a double tap never
    /// opens the field, and a tap outside the field ends the typing.
    func testTapOnSelectedTitleStartsTypingAfterDoubleTapWindow() async {
        let model = await makeModel()
        let inside = CGPoint(x: 745, y: 330)
        model.previewTap(at: inside, in: size)
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0))
        await wait(VideosModel.previewDoubleTap + 0.2)
        XCTAssertNil(model.titleEditing, "the first tap only selects")
        model.previewTap(at: inside, in: size)
        XCTAssertNil(model.titleEditing, "not before the double-tap window closes")
        await wait(VideosModel.previewDoubleTap + 0.2)
        XCTAssertEqual(model.titleEditing?.target, target)
        XCTAssertEqual(model.titleEditing?.inline, true)
        XCTAssertEqual(model.titleEditing?.text, "Senko")
        // A tap outside the field ends the typing and does nothing else.
        model.previewTap(at: CGPoint(x: 100, y: 100), in: size)
        XCTAssertNil(model.titleEditing)
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0), "the title stays selected")
        // A double tap on the selected title: no field.
        await wait(VideosModel.previewDoubleTap + 0.2)
        model.previewTap(at: inside, in: size)
        model.previewTap(at: inside, in: size)
        await wait(VideosModel.previewDoubleTap + 0.2)
        XCTAssertNil(model.titleEditing, "a double tap plays or pauses, it never types")
        XCTAssertTrue(steps.isEmpty, "\(steps.map(\.id))")
    }

    /// Play while typing: the pending text is sent once, then the typing ends.
    func testPlayWhileTypingSendsPendingTextOnce() async {
        let model = await makeModel()
        model.beginTitleTyping(target, text: "Senko", inline: true)
        model.typeTitle("Hi")
        model.togglePlay()
        XCTAssertNil(model.titleEditing)
        XCTAssertEqual(commands("graphics.setText").map(\.["text"]), [.string("Hi")])
        await wait(VideosModel.titleDebounce + 0.2)
        XCTAssertEqual(steps.count, 1, "sent once")
    }

    /// I1: a session that starts before the last one's text reached the snapshot starts from that text, not the stale
    /// snapshot or overlay, on both paths: inline then the panel's field, and Return then a new tap on the title.
    func testNewSessionStartsFromTextNotYetInSnapshot() async {
        var model = await makeModel()
        model.beginTitleTyping(target, text: "Senko", inline: true)
        model.typeTitle("Hello")
        model.endTitleEditing() // the inline field's blur as the panel's field takes the keyboard
        model.beginTitleTyping(target, text: model.titleParam(target, "text").text, inline: false)
        XCTAssertEqual(model.titleEditing?.text, "Hello", "the panel's field starts from the text sent, not the snapshot's Senko")
        model.typeTitle("Hello!")
        model.endTitleEditing()
        XCTAssertEqual(commands("graphics.setText").map(\.["text"]), [.string("Hello"), .string("Hello!")])

        model = await makeModel()
        let inside = CGPoint(x: 745, y: 330)
        model.previewTap(at: inside, in: size)
        await wait(VideosModel.previewDoubleTap + 0.2)
        model.beginTitleTyping(target, text: "Senko", inline: true)
        model.typeTitle("Hello")
        model.endTitleEditing() // Return
        model.previewTap(at: inside, in: size) // the overlays still read Senko
        await wait(VideosModel.previewDoubleTap + 0.2)
        XCTAssertEqual(model.titleEditing?.text, "Hello", "the re-tap starts from the text sent")
        model.endTitleEditing()
        XCTAssertEqual(commands("graphics.setText").count, 1, "nothing reverts it")
    }

    /// m2: another title command between two sends (or any revision change) opens a new step: the next send is
    /// `merge:false` again.
    func testInterleavedCommandReopensTheStep() async {
        let model = await makeModel()
        model.beginTitleTyping(target, text: "Senko", inline: false)
        model.typeTitle("A")
        await wait(VideosModel.titleDebounce + 0.3)
        model.setTitleProp(target, "size", .number(90))
        model.typeTitle("AB")
        await wait(VideosModel.titleDebounce + 0.3)
        model.typeTitle("ABC")
        await wait(VideosModel.titleDebounce + 0.3)
        // Another edit moves the revision.
        var snapshot = model.snapshot.object; snapshot["revision"] = .integer(2); model.snapshot = .object(snapshot)
        model.typeTitle("ABCD")
        model.endTitleEditing()
        XCTAssertEqual(commands("graphics.setText").map(\.["merge"]), [.bool(false), .bool(false), .bool(true), .bool(false)],
                       "\(steps.map(\.id))")
    }

    /// m4: a color pick still waiting is written when Done closes the project, once.
    func testCloseWritesPendingColor() async {
        let model = await makeModel()
        model.setTitlePropLater(target, "fill_color", .string("#000000"))
        XCTAssertTrue(steps.isEmpty, "waiting for the picks to stop")
        model.close()
        XCTAssertEqual(commands("graphics.set").first?["props"].object, ["fill_color": .string("#000000")])
        await wait(VideosModel.titleDebounce + 0.2)
        XCTAssertEqual(commands("graphics.set").count, 1, "written once")
    }

    /// A1: a one-tap edit while a title is typed (the tool strip's Split, the Clip panel's Delete, a form's Apply, the
    /// keyframe diamond) writes the typed text first, so the cut or the edit lands on a clip that already holds it.
    func testSplitAfterTypingWritesTextFirst() async {
        let model = await makeModel()
        model.beginTitleTyping(target, text: "Senko", inline: true)
        model.typeTitle("Hello")
        model.runEdit("sequence.addEdit")
        XCTAssertEqual(steps.map(\.id), ["graphics.setText", "sequence.addEdit"], "the text goes before the cut")
        XCTAssertEqual(commands("graphics.setText").first?["text"], .string("Hello"))
        XCTAssertNil(model.titleEditing, "the session ended")
        await wait(VideosModel.titleDebounce + 0.2)
        XCTAssertEqual(commands("graphics.setText").count, 1, "the debounce does not send it again")
        // The panel's Text field types while the diamond is tapped: the text, then the keyframe.
        steps = []
        model.previewTarget = .layer(clip: 7, layer: 0)
        model.beginTitleTyping(target, text: "Hello", inline: false)
        model.typeTitle("Hello!")
        model.togglePreviewKeyframe()
        XCTAssertEqual(steps.map(\.id), ["graphics.setText", "effects.addKeyframe"])
        // Delete and a form's Apply go the same way.
        steps = []
        model.beginTitleTyping(target, text: "Hello!", inline: true)
        model.typeTitle("Bye")
        model.runAllEdits([(id: "edit.clear", params: [:])])
        XCTAssertEqual(steps.map(\.id), ["graphics.setText", "edit.clear"])
    }

    /// m3: Redo and the frame steps end the typing first (its text is sent before they act).
    func testRedoAndFrameStepEndTyping() async {
        let model = await makeModel()
        model.beginTitleTyping(target, text: "Senko", inline: true)
        model.typeTitle("Hi")
        model.redo()
        XCTAssertNil(model.titleEditing)
        XCTAssertEqual(steps.first?.id, "graphics.setText")
        model.beginTitleTyping(target, text: "Hi", inline: true)
        model.typeTitle("Hi!")
        model.stepFrame(1)
        XCTAssertNil(model.titleEditing)
        XCTAssertEqual(commands("graphics.setText").last?["text"], .string("Hi!"))
    }
}

/// The merge rule against FilmCraft (no recorder): session A sends twice, session B once; one Undo takes back B, the next
/// all of A.
@MainActor
final class VideoTitleEngineTests: XCTestCase {
    func testTwoSessionsAreTwoUndoSteps() async throws {
        let project = try VideoPlaybackFixture.make(frame: 6)
        defer { try? FileManager.default.removeItem(at: project.root) }
        let model = VideosModel()
        model.open(project)
        func settled() async -> Bool { await VideoPlaybackFixture.wait(15) { model.open && !model.busy && model.titleQueue == nil } }
        do { let ok = await settled(); XCTAssertTrue(ok, model.error ?? "open timed out") }
        let clip = try XCTUnwrap(model.snapshot["sequence"]["video"].array.flatMap { $0["items"].array }.first { model.firstTitle(in: $0) != nil })
        let target = try XCTUnwrap(model.firstTitle(in: clip))
        func text() -> String { model.titleParam(target, "text").text }
        XCTAssertEqual(text(), "Senko")

        model.beginTitleTyping(target, text: text(), inline: false)
        model.typeTitle("A1")
        do { let ok = await VideoPlaybackFixture.wait(10) { text() == "A1" && !model.busy }; XCTAssertTrue(ok) }
        model.typeTitle("A2")
        model.endTitleEditing()
        do { let ok = await VideoPlaybackFixture.wait(10) { text() == "A2" }; XCTAssertTrue(ok) }
        do { let ok = await settled(); XCTAssertTrue(ok) }
        model.beginTitleTyping(target, text: text(), inline: false)
        model.typeTitle("B1")
        model.endTitleEditing()
        do { let ok = await VideoPlaybackFixture.wait(10) { text() == "B1" }; XCTAssertTrue(ok) }
        do { let ok = await settled(); XCTAssertTrue(ok) }

        model.undo()
        do { let ok = await VideoPlaybackFixture.wait(10) { text() == "A2" && !model.busy }; XCTAssertTrue(ok, "one Undo takes back session B: \(text())") }
        model.undo()
        do { let ok = await VideoPlaybackFixture.wait(10) { text() == "Senko" && !model.busy }; XCTAssertTrue(ok, "the next takes back all of session A: \(text())") }
        XCTAssertNil(model.error)

        model.close()
        _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
    }

    /// A1 against FilmCraft: type a title, tap Split at once (inside the debounce). The typed text is written before the
    /// cut, so the half under the playhead (the one the person is looking at) reads it, not the old text. B2: Redo after
    /// typing does not run on the redo stack the typing emptied (no engine error).
    func testSplitRightAfterTypingKeepsTextOnBothHalves() async throws {
        let project = try VideoPlaybackFixture.make(frame: 24)
        defer { try? FileManager.default.removeItem(at: project.root) }
        let model = VideosModel()
        model.open(project)
        func settled() async -> Bool { await VideoPlaybackFixture.wait(15) { model.open && !model.busy && model.titleQueue == nil } }
        do { let ok = await settled(); XCTAssertTrue(ok, model.error ?? "open timed out") }
        func titles() -> [VideoJSON] { model.snapshot["sequence"]["video"].array.flatMap { $0["items"].array }.filter { model.firstTitle(in: $0) != nil } }
        let clip = try XCTUnwrap(titles().first)
        let target = try XCTUnwrap(model.firstTitle(in: clip))
        model.run("timeline.select", ["clips": .array([clip["clip"]])])
        do { let ok = await settled(); XCTAssertTrue(ok) }

        // B2: an Undo leaves a redo step; typing then clears it, so the Redo after it must not run.
        model.beginTitleTyping(target, text: "Senko", inline: false)
        model.typeTitle("Undone")
        model.endTitleEditing()
        do { let ok = await settled(); XCTAssertTrue(ok) }
        model.undo()
        do { let ok = await VideoPlaybackFixture.wait(10) { model.snapshot["canRedo"].flag && !model.busy }; XCTAssertTrue(ok) }
        model.beginTitleTyping(target, text: model.titleText(target), inline: false)
        model.typeTitle("Senko 2")
        model.redo()
        do { let ok = await settled(); XCTAssertTrue(ok) }
        XCTAssertNil(model.error, "Redo after typing skipped the emptied redo stack")
        XCTAssertEqual(model.titleParam(target, "text").text, "Senko 2")

        model.beginTitleTyping(target, text: model.titleText(target), inline: true)
        model.typeTitle("Hello")
        model.runEdit("sequence.addEdit")
        do { let ok = await VideoPlaybackFixture.wait(15) { titles().count == 2 && !model.busy && model.titleQueue == nil }; XCTAssertTrue(ok, model.error ?? "no split") }
        let playhead = model.snapshot["sequence"]["playhead"].int
        let texts = titles().map { clip in model.firstTitle(in: clip).map { model.titleParam($0, "text").text } ?? "" }
        XCTAssertEqual(texts, ["Hello", "Hello"], "both halves hold the typed text")
        let right = try XCTUnwrap(titles().first { $0["start"].int == playhead }, "a half starts at the playhead")
        XCTAssertEqual(model.firstTitle(in: right).map { model.titleParam($0, "text").text }, "Hello", "the half under the playhead")
        XCTAssertNil(model.error)

        model.close()
        _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
    }
}
