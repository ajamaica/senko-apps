import CoreGraphics
import XCTest
@testable import Senko

/// Videos V3 on-preview handles (iOS): one gesture commits exactly one engine command, a project change or playback
/// cancels it. The engine is a recorder (`VideosModel.previewCalls`); the view is the 1280 × 720 frame itself, so view
/// points are sequence pixels.
@MainActor
final class VideoPreviewModelTests: XCTestCase {
    private final class Engine {
        var revision: Int64 = 1
        var items: [VideoJSON] = []
        var fetches = 0
        var steps: [(id: String, params: [String: VideoJSON])] = []
        func commands(_ id: String) -> [VideoJSON] { steps.filter { $0.id == id }.map { .object($0.params) } }
    }

    private let size = CGSize(width: 1280, height: 720)

    private static func points(_ points: [(Double, Double)]) -> VideoJSON { .array(points.map { .array([.number($0.0), .number($0.1)]) }) }

    /// The fixture's "Senko" title: point text whose origin (baseline, left) is at (640, 360).
    private static func title(scale: Double = 100, scaleWidth: Double = 100) -> VideoJSON {
        .object(["kind": .string("layer"), "clip": .integer(7), "track": .string("V2"), "layer": .integer(0), "effectIndex": .integer(2),
                 "name": .string("Senko"), "text": .string("Senko"), "locked": .bool(false),
                 "quad": points([(640, 300), (850, 300), (850, 360), (640, 360)]),
                 "matrix": .array([1, 0, 0, 1, 0, 0].map { .number($0) }), "parent": .array([1, 0, 0, 1, 0, 0].map { .number($0) }),
                 "pivot": .array([.number(640), .number(360)]), "position": .array([.number(640), .number(360)]),
                 "anchor": .array([.number(0), .number(0)]), "scale": .number(scale), "scaleWidth": .number(scaleWidth), "rotation": .number(0),
                 "animated": .object(["position": .bool(false), "scale": .bool(false), "rotation": .bool(false)]), "path": .array([])])
    }

    private static func matte() -> VideoJSON {
        .object(["kind": .string("clip"), "clip": .integer(3), "track": .string("V1"),
                 "quad": points([(0, 0), (1280, 0), (1280, 720), (0, 720)]),
                 "matrix": .array([1, 0, 0, 1, 0, 0].map { .number($0) }), "parent": .array([1, 0, 0, 1, 0, 0].map { .number($0) }),
                 "pivot": .array([.number(640), .number(360)]), "position": .array([.number(640), .number(360)]),
                 "anchor": .array([.number(640), .number(360)]), "sourceSize": .array([.integer(1280), .integer(720)]), "adjustment": .bool(false),
                 "scale": .number(100), "scaleWidth": .number(100), "rotation": .number(0),
                 "animated": .object(["position": .bool(false), "scale": .bool(false), "rotation": .bool(false)]), "path": .array([])])
    }

    private func snapshot(revision: Int64, selection: [Int64]) -> VideoJSON {
        .object(["revision": .integer(revision),
                 "sequence": .object(["playhead": .integer(0), "durationFrames": .integer(0), "selection": .array(selection.map(VideoJSON.integer)),
                                      "settings": .object(["width": .integer(1280), "height": .integer(720),
                                                           "frame_rate": .object(["num": .integer(24), "den": .integer(1)])]),
                                      "video": .array([])])])
    }

    private func makeModel(_ items: [VideoJSON], selection: [Int64]) async -> (VideosModel, Engine) {
        let engine = Engine()
        engine.items = items
        let model = VideosModel()
        model.previewCalls = VideoPreviewCalls(
            overlays: { time in
                engine.fetches += 1
                return .object(["revision": .integer(engine.revision), "time": .integer(time), "frame": .array([.integer(1280), .integer(720)]),
                                "items": .array(engine.items)])
            },
            run: { engine.steps += $0 })
        model.snapshot = snapshot(revision: 1, selection: selection)
        await model.refreshOverlays()
        XCTAssertEqual(model.overlays.count, items.count)
        return (model, engine)
    }

    private func drag(_ model: VideosModel, from start: CGPoint, through points: [CGPoint], end: Bool = true) {
        model.previewTouchBegan(at: start, in: size)
        for p in points { model.previewTouchMoved(to: p, in: size) }
        if end, let last = points.last { model.previewTouchEnded(at: last, in: size) }
    }

    func testLayerMoveSendsOneGraphicsSet() async throws {
        let (model, engine) = await makeModel([Self.title(), Self.matte()], selection: [7])
        drag(model, from: CGPoint(x: 745, y: 330), through: [CGPoint(x: 770, y: 330), CGPoint(x: 800, y: 330), CGPoint(x: 845, y: 330)])
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0), "a drag on the title selects it")
        let sets = engine.commands("graphics.set")
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(engine.steps.count, 1, "one command per gesture: \(engine.steps.map(\.id))")
        XCTAssertEqual(sets.first?["clip"], .integer(7))
        XCTAssertEqual(sets.first?["layer"], .integer(0))
        let position = try XCTUnwrap(sets.first?["props"]["position"].array)
        XCTAssertEqual(sets.first?["props"].object.count, 1, "position only")
        XCTAssertEqual(position[0].double, 740, accuracy: 0.001)
        XCTAssertEqual(position[1].double, 360, accuracy: 0.001)
        XCTAssertNil(model.previewDrag)
        XCTAssertEqual(model.previewQuad?.first?.x ?? 0, 740, accuracy: 0.001, "the moved outline stays until new overlays arrive")
    }

    func testClipScaleSendsOneSetParam() async throws {
        let (model, engine) = await makeModel([Self.matte()], selection: [3])
        model.previewTouchBegan(at: CGPoint(x: 300, y: 200), in: size)
        model.previewTouchEnded(at: CGPoint(x: 300, y: 200), in: size)
        XCTAssertEqual(model.previewTarget, .clip(3))
        XCTAssertTrue(model.previewToolActive)
        // The bottom-right corner, halfway towards the pivot (the frame centre).
        drag(model, from: CGPoint(x: 1280, y: 720), through: [CGPoint(x: 1200, y: 675), CGPoint(x: 960, y: 540)])
        let set = engine.commands("effects.setParam")
        XCTAssertEqual(set.count, 1)
        XCTAssertEqual(engine.steps.count, 1, "\(engine.steps.map(\.id))")
        XCTAssertEqual(set.first?["clip"], .integer(3))
        XCTAssertEqual(set.first?["effect"], .string("motion"))
        XCTAssertEqual(set.first?["param"], .string("scale"))
        XCTAssertEqual(set.first?["value"].double ?? 0, 50, accuracy: 0.001)
        XCTAssertEqual(model.previewProperty, .scale, "the keyframe diamond follows the scaled property")
    }

    func testNonUniformLayerScaleKeepsRatio() async throws {
        let (model, engine) = await makeModel([Self.title(scale: 50, scaleWidth: 100)], selection: [7])
        model.previewTarget = .layer(clip: 7, layer: 0)
        // The top-right corner, twice as far from the pivot (640, 360).
        drag(model, from: CGPoint(x: 850, y: 300), through: [CGPoint(x: 900, y: 290), CGPoint(x: 1060, y: 240)], end: false)
        XCTAssertEqual(model.previewChip, (1.0).formatted(.percent.precision(.fractionLength(0))), "the chip reads the new scale")
        model.previewTouchEnded(at: CGPoint(x: 1060, y: 240), in: size)
        XCTAssertEqual(model.previewChip, "420 × 120 px", "after release: the scaled outline's size")
        let sets = engine.commands("graphics.set")
        XCTAssertEqual(sets.count, 1)
        let props = try XCTUnwrap(sets.first?["props"])
        XCTAssertEqual(props["scale"].double, 100, accuracy: 0.001)
        XCTAssertEqual(props["scale_width"].double, 200, accuracy: 0.001, "both scales take the same factor")
        XCTAssertEqual(props.object.count, 2)
    }

    func testGestureCancelsOnRevisionChange() async throws {
        let (model, engine) = await makeModel([Self.title(), Self.matte()], selection: [7])
        drag(model, from: CGPoint(x: 745, y: 330), through: [CGPoint(x: 780, y: 330), CGPoint(x: 820, y: 330)], end: false)
        XCTAssertNotNil(model.previewDrag)
        XCTAssertEqual(engine.fetches, 1)
        // The agent edits the project mid-drag.
        engine.revision = 2
        model.snapshot = snapshot(revision: 2, selection: [7])
        await model.previewSnapshotChanged()
        XCTAssertNil(model.previewDrag, "the gesture is cancelled")
        XCTAssertEqual(engine.fetches, 2, "the overlays are read again")
        model.previewTouchMoved(to: CGPoint(x: 860, y: 330), in: size)
        model.previewTouchEnded(at: CGPoint(x: 860, y: 330), in: size)
        XCTAssertTrue(engine.steps.isEmpty, "nothing is committed: \(engine.steps.map(\.id))")
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0), "the selection stays")
        XCTAssertNil(model.previewDrag)
    }

    /// N3: a second gesture started while the model's own commit is still on its way survives that commit's revision (the
    /// "own revision" rule) and commits too, from the gesture's revision moved on by the commit alone.
    func testFollowUpGestureAfterOwnCommitIsKept() async throws {
        let (model, engine) = await makeModel([Self.title(), Self.matte()], selection: [7])
        drag(model, from: CGPoint(x: 745, y: 330), through: [CGPoint(x: 770, y: 330), CGPoint(x: 800, y: 330)])
        XCTAssertEqual(engine.commands("graphics.set").count, 1, "the first gesture commits")
        // The follow-up starts before the first commit's revision lands.
        drag(model, from: CGPoint(x: 100, y: 600), through: [CGPoint(x: 120, y: 600), CGPoint(x: 160, y: 600)], end: false)
        XCTAssertNotNil(model.previewDrag, "the follow-up is live")
        // The model's own commit lands: revision 1 → 2, written by the model itself.
        model.noteOwnRevision(before: .integer(1), after: .integer(2))
        engine.revision = 2
        model.snapshot = snapshot(revision: 2, selection: [7])
        await model.previewSnapshotChanged()
        XCTAssertNotNil(model.previewDrag, "the model's own commit does not cancel the follow-up")
        model.previewTouchEnded(at: CGPoint(x: 160, y: 600), in: size)
        XCTAssertEqual(engine.commands("effects.setParam").count, 1, "the follow-up commits: \(engine.steps.map(\.id))")
        XCTAssertNotNil(model.previewHeld, "its outline holds until the overlays catch up")
    }

    /// N2: the preview commit's base is the revision the model's own title settle produced, not the snapshot's after the
    /// queue drains. The agent's edit landing between the settle and the commit drops the commit and reverts the drawing.
    func testAgentEditBetweenSettleAndCommitDropsCommit() async throws {
        let (model, engine) = await makeModel([Self.title(), Self.matte()], selection: [7])
        model.previewCalls = VideoPreviewCalls(
            overlays: { time in
                engine.fetches += 1
                return .object(["revision": .integer(engine.revision), "time": .integer(time), "frame": .array([.integer(1280), .integer(720)]),
                                "items": .array(engine.items)])
            },
            run: { [unowned model] steps in
                engine.steps += steps
                guard steps.contains(where: { $0.id == "graphics.setText" }) else { return }
                // The model's own text lands (1 → 2); then the agent edits the project (2 → 3).
                model.noteOwnRevision(before: .integer(1), after: .integer(2))
                model.snapshot = self.snapshot(revision: 2, selection: [7])
                model.snapshot = self.snapshot(revision: 3, selection: [7])
            })
        // The Title panel's field is being typed (not inline: a drag on the picture doesn't end it).
        model.beginTitleTyping(VideoTitleTarget(clip: 7, layer: 0), text: "Senko", inline: false)
        model.typeTitle("Senko!")
        drag(model, from: CGPoint(x: 100, y: 600), through: [CGPoint(x: 120, y: 600), CGPoint(x: 160, y: 600)])
        XCTAssertEqual(engine.commands("graphics.setText").count, 1, "the title settles first")
        XCTAssertTrue(engine.commands("effects.setParam").isEmpty, "the agent's edit drops the commit: \(engine.steps.map(\.id))")
        XCTAssertNil(model.previewHeld, "the drawing is reverted")
        // Without the agent, the same settle keeps the commit (its own revision is the base).
        let (clean, cleanEngine) = await makeModel([Self.title(), Self.matte()], selection: [7])
        clean.previewCalls = VideoPreviewCalls(
            overlays: { _ in .object(["items": .array(cleanEngine.items)]) },
            run: { [unowned clean] steps in
                cleanEngine.steps += steps
                guard steps.contains(where: { $0.id == "graphics.setText" }) else { return }
                clean.noteOwnRevision(before: .integer(1), after: .integer(2))
                clean.snapshot = self.snapshot(revision: 2, selection: [7])
            })
        clean.beginTitleTyping(VideoTitleTarget(clip: 7, layer: 0), text: "Senko", inline: false)
        clean.typeTitle("Senko!")
        drag(clean, from: CGPoint(x: 100, y: 600), through: [CGPoint(x: 120, y: 600), CGPoint(x: 160, y: 600)])
        XCTAssertEqual(cleanEngine.commands("effects.setParam").count, 1, "\(cleanEngine.steps.map(\.id))")
    }

    /// I1: every open, create and close starts the engine's revisions at 1 again, so the own-revision run of the project
    /// before means nothing. The first drag after a reopen is kept, and an agent edit in the new project still cancels a
    /// gesture whose revision happens to sit inside the old run.
    func testReopenClearsTheOwnRevisionRun() async throws {
        let (model, engine) = await makeModel([Self.title(), Self.matte()], selection: [7])
        // Project A: the model's own commands took it from 1 to 4.
        for revision: Int64 in 1...3 { model.noteOwnRevision(before: .integer(revision), after: .integer(revision + 1)) }
        // A closes and B opens (resetPreview is what open, create and close run); B starts at revision 1.
        model.resetPreview()
        engine.revision = 1
        model.snapshot = snapshot(revision: 1, selection: [7])
        await model.refreshOverlays()
        drag(model, from: CGPoint(x: 745, y: 330), through: [CGPoint(x: 770, y: 330), CGPoint(x: 800, y: 330)])
        XCTAssertEqual(engine.commands("graphics.set").count, 1, "the first drag in B is kept")
        // In B a drag starts at 2, then the agent moves B to 4 (A's old run ended at 4).
        engine.revision = 2
        model.snapshot = snapshot(revision: 2, selection: [7])
        await model.refreshOverlays()
        drag(model, from: CGPoint(x: 100, y: 600), through: [CGPoint(x: 120, y: 600), CGPoint(x: 160, y: 600)], end: false)
        XCTAssertNotNil(model.previewDrag)
        engine.revision = 4
        model.snapshot = snapshot(revision: 4, selection: [7])
        await model.previewSnapshotChanged()
        XCTAssertNil(model.previewDrag, "the agent's edit cancels it: A's run is gone")
    }

    /// I3: the rule's production wiring. The model's own commands go through the real engine (`run` →
    /// `executeKeepingPreview`, which notes each revision they make): a value computed before them still stands and a
    /// preview commit at it lands; after a close and a reopen (revisions start at 1 again) the first drag is kept.
    func testOwnCommandsThroughTheEngineKeepTheGesture() async throws {
        let model = VideosModel()
        func idle() async { while model.busy { try? await Task.sleep(for: .milliseconds(20)) } }
        await model.perform { model.snapshot = try await model.worker.createFixture(); model.open = true; try await model.update() }?.value
        let projects = try await model.worker.list()
        let project = try XCTUnwrap(projects.first { $0.title == "Transport fixture" })
        defer { try? FileManager.default.removeItem(at: project.root) }
        model.close(); await idle()
        model.open(project); await idle()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot["revision"], .integer(1), "an open starts at revision 1")
        let matte = model.snapshot["sequence"]["video"].array[0]["items"].array[0]["clip"]
        let before = model.snapshot["revision"]
        await model.run("timeline.select", ["clips": .array([matte])])?.value
        XCTAssertNotEqual(model.snapshot["revision"], before)
        XCTAssertTrue(model.previewStands(before), "the model's own select keeps a value computed before it")
        var landed: Bool?
        model.runPreviewSteps([(id: "timeline.select", params: ["clips": .array([])])], revision: before) { landed = $0 }
        for _ in 0..<500 where landed == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(landed, true, "a preview commit at that revision is written")
        // Close and open again: revisions restart at 1; the first drag on the picture is kept and written.
        model.close(); await idle()
        model.open(project); await idle()
        XCTAssertEqual(model.snapshot["revision"], .integer(1))
        await model.refreshOverlays()
        drag(model, from: CGPoint(x: 745, y: 330), through: [CGPoint(x: 770, y: 330), CGPoint(x: 800, y: 330), CGPoint(x: 845, y: 330)])
        for _ in 0..<500 where model.snapshot["revision"] == .integer(1) || model.busy { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotEqual(model.snapshot["revision"], .integer(1), "the drag was written")
        XCTAssertTrue(model.snapshot["canUndo"].flag)
        model.close(); await idle()
    }

    func testPlayCancelsGesture() async throws {
        let (model, engine) = await makeModel([Self.title(), Self.matte()], selection: [7])
        drag(model, from: CGPoint(x: 745, y: 330), through: [CGPoint(x: 780, y: 330), CGPoint(x: 820, y: 330)], end: false)
        XCTAssertNotNil(model.previewDrag)
        model.togglePlay()
        XCTAssertNil(model.previewDrag)
        model.previewTouchMoved(to: CGPoint(x: 900, y: 330), in: size)
        model.previewTouchEnded(at: CGPoint(x: 900, y: 330), in: size)
        XCTAssertTrue(engine.steps.isEmpty, "\(engine.steps.map(\.id))")
    }

    /// Rotation is committed as the snapped absolute angle, never a fed-back snapped value.
    func testLayerRotateCommitsSnappedAngle() async throws {
        let (model, engine) = await makeModel([Self.title()], selection: [7])
        model.previewTarget = .layer(clip: 7, layer: 0)
        let knob = try XCTUnwrap(VideoPreviewGeometry.handles(quad: Self.titleQuad)[.rotate])
        let pivot = CGPoint(x: 640, y: 360), radius = hypot(knob.x - pivot.x, knob.y - pivot.y)
        let start = atan2(Double(knob.y - pivot.y), Double(knob.x - pivot.x))
        let path = (1...18).map { step -> CGPoint in
            let a = start + Double(step) * 5 * .pi / 180
            return CGPoint(x: Double(pivot.x) + radius * cos(a), y: Double(pivot.y) + radius * sin(a))
        }
        drag(model, from: knob, through: path, end: false)
        XCTAssertEqual(model.previewChip, Measurement(value: 90, unit: UnitAngle.degrees).formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0)))))
        model.previewTouchEnded(at: path.last!, in: size)
        let sets = engine.commands("graphics.set")
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(sets.first?["props"]["rotation"].double ?? 0, 90, accuracy: 0.001)
    }

    /// Locked (pinned / rolling) layers show the box but take no drag; adjustment clips are never hit.
    func testLockedLayerAndAdjustmentClip() async throws {
        var locked = Self.title().object
        locked["locked"] = .bool(true)
        var adjustment = Self.matte().object
        adjustment["adjustment"] = .bool(true)
        let (model, engine) = await makeModel([.object(locked), .object(adjustment)], selection: [])
        model.previewTouchBegan(at: CGPoint(x: 745, y: 330), in: size)
        model.previewTouchEnded(at: CGPoint(x: 745, y: 330), in: size)
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0), "a tap selects a locked layer")
        try await Task.sleep(for: .milliseconds(450))
        drag(model, from: CGPoint(x: 745, y: 330), through: [CGPoint(x: 800, y: 330), CGPoint(x: 845, y: 330)])
        XCTAssertTrue(engine.commands("graphics.set").isEmpty, "a locked layer does not move")
        model.previewTouchBegan(at: CGPoint(x: 100, y: 600), in: size)
        model.previewTouchEnded(at: CGPoint(x: 100, y: 600), in: size)
        XCTAssertNil(model.previewTarget, "the adjustment clip is not hit: the tap clears the selection")
    }

    /// M8: a layer inside a graphic clip scaled to 200% about the frame centre (`parent` = Motion). A drag of +100 view px
    /// (= sequence px here) moves the layer 50 canvas px; a rotation turns the outline about the pivot.
    func testLayerInScaledClipMovesThroughParent() async throws {
        var layer = Self.title().object
        let parent: [Double] = [2, 0, 0, 2, -640, -360]
        layer["parent"] = .array(parent.map { .number($0) })
        layer["matrix"] = .array(parent.map { .number($0) })
        // Canvas quad (640…850, 300…360) through the parent; the pivot is parent · (640, 360) = (640, 360).
        layer["quad"] = Self.points([(640, 240), (1060, 240), (1060, 360), (640, 360)])
        let (model, engine) = await makeModel([.object(layer)], selection: [7])
        drag(model, from: CGPoint(x: 850, y: 300), through: [CGPoint(x: 900, y: 300), CGPoint(x: 950, y: 300)])
        let sets = engine.commands("graphics.set")
        XCTAssertEqual(sets.count, 1)
        let position = try XCTUnwrap(sets.first?["props"]["position"].array)
        XCTAssertEqual(position[0].double, 690, accuracy: 0.001, "+100 sequence px is +50 canvas px at 200%")
        XCTAssertEqual(position[1].double, 360, accuracy: 0.001)
        // A quarter turn: the outline turns about the pivot (its bottom-left corner stays put).
        let turned = VideosModel.rotated([CGPoint(x: 640, y: 240), CGPoint(x: 1060, y: 240), CGPoint(x: 1060, y: 360), CGPoint(x: 640, y: 360)],
                                         by: 90, about: CGPoint(x: 640, y: 360), parent: VideoAffine(json: parent))
        XCTAssertEqual(turned[3].x, 640, accuracy: 0.001); XCTAssertEqual(turned[3].y, 360, accuracy: 0.001)
        XCTAssertEqual(turned[0].x, 760, accuracy: 0.001, "the top-left corner swings clockwise to the right")
        XCTAssertEqual(turned[0].y, 360, accuracy: 0.001)
    }

    /// M3: a clip whose Motion scales width apart has no corner scaling (one `scale` command would squash it).
    func testNonUniformClipHasNoCornerScale() async throws {
        var clip = Self.matte().object
        clip["scaleWidth"] = .number(150)
        let (model, engine) = await makeModel([.object(clip)], selection: [3])
        model.previewTarget = .clip(3)
        XCTAssertFalse(model.previewScalable(try XCTUnwrap(model.previewItem)))
        let handles = VideoPreviewOverlay.visibleHandles(VideoPreviewGeometry.handles(quad: Self.frameQuad), editable: true, scalable: false)
        XCTAssertEqual(Array(handles.keys), [.rotate], "only the knob")
        drag(model, from: CGPoint(x: 1280, y: 720), through: [CGPoint(x: 1200, y: 675), CGPoint(x: 960, y: 540)])
        XCTAssertFalse(engine.commands("effects.setParam").contains { $0["param"] == .string("scale") }, "\(engine.steps.map(\.params))")
    }

    /// M7: after scaling a layer apart in width, the diamond keys `scale` and `scale_width`.
    func testDiamondKeysBothScalesOfNonUniformLayer() async throws {
        let (model, engine) = await makeModel([Self.title(scale: 50, scaleWidth: 100)], selection: [7])
        model.previewTarget = .layer(clip: 7, layer: 0)
        drag(model, from: CGPoint(x: 850, y: 300), through: [CGPoint(x: 900, y: 290), CGPoint(x: 1060, y: 240)])
        engine.steps = []
        model.togglePreviewKeyframe()
        XCTAssertEqual(engine.steps.map(\.id), ["effects.addKeyframe", "effects.addKeyframe"])
        XCTAssertEqual(engine.steps.map { $0.params["param"] }, [.string("scale"), .string("scale_width")])
        XCTAssertEqual(engine.steps.first?.params["effect"], .integer(2))
    }

    /// I1: the chip row (chip, 4 pt, 44 pt diamond) stays inside the picture.
    func testChipRowStaysInsidePicture() {
        let picture = CGRect(x: 0, y: 10, width: 400, height: 225)
        let chip = CGSize(width: 90, height: 22)
        func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> [CGPoint] {
            [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)]
        }
        func inside(_ row: VideoPreviewOverlay.ChipRow, _ name: String) {
            XCTAssertTrue(picture.contains(row.frame), "\(name): \(row.frame) leaves \(picture)")
            XCTAssertEqual(row.frame.width, 90 + 4 + 44, accuracy: 0.001)
        }
        // Centred on the box. 22 pt under it the diamond would cover the bottom-right corner's circle, so the row sits
        // below every handle's 22 pt circle instead (top 110 + 22).
        let centred = VideoPreviewOverlay.chipRow(corners: box(150, 80, 250, 110), knob: CGPoint(x: 200, y: 56), picture: picture, chip: chip, diamond: true)
        inside(centred, "centred")
        XCTAssertEqual(centred.frame.minY, 132, accuracy: 0.001)
        XCTAssertEqual(centred.frame.midX, 200, accuracy: 0.001)
        // A wide box: 22 pt under it, the diamond is clear of the corners.
        let wide = VideoPreviewOverlay.chipRow(corners: box(40, 60, 360, 110), knob: CGPoint(x: 200, y: 36), picture: picture, chip: chip, diamond: true)
        XCTAssertEqual(wide.frame.midY, 132, accuracy: 0.001)
        XCTAssertEqual(centred.chip.x, centred.frame.minX + 45, accuracy: 0.001)
        XCTAssertEqual(centred.diamond?.x ?? 0, centred.frame.maxX - 22, accuracy: 0.001)
        // Lower third: no room below, so above the rotate knob.
        let lower = VideoPreviewOverlay.chipRow(corners: box(120, 180, 280, 215), knob: CGPoint(x: 200, y: 156), picture: picture, chip: chip, diamond: true)
        inside(lower, "lower third")
        XCTAssertLessThanOrEqual(lower.frame.maxY, 150, "above the knob (top 150)")
        // Right edge: clamped left into the picture.
        let right = VideoPreviewOverlay.chipRow(corners: box(340, 60, 398, 90), knob: CGPoint(x: 369, y: 36), picture: picture, chip: chip, diamond: true)
        inside(right, "right edge")
        XCTAssertEqual(right.frame.maxX, 400, accuracy: 0.001)
        // A locked layer: the chip alone.
        let alone = VideoPreviewOverlay.chipRow(corners: box(0, 60, 40, 90), knob: nil, picture: picture, chip: chip, diamond: false)
        XCTAssertNil(alone.diamond)
        XCTAssertEqual(alone.frame.minX, 0, accuracy: 0.001)
    }

    /// A3: the keyframe diamond's 44 pt square never comes within the 22 pt hit circle of a corner (spread as the handles
    /// are) or the knob, so a corner drag scales and a corner tap never keys: a phone-sized title (63 × 26 pt on a 402 pt
    /// iPhone), a thin box, a box at the picture's bottom, and a clip filling the picture.
    func testChipRowClearsHandleSlop() {
        let picture = CGRect(x: 0, y: 0, width: 402, height: 226)
        let chip = CGSize(width: 70, height: 22)
        func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> [CGPoint] {
            [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)]
        }
        func check(_ corners: [CGPoint], _ name: String, expectsDiamond: Bool = true) {
            let handles = VideoPreviewGeometry.handles(quad: corners)
            let row = VideoPreviewOverlay.chipRow(corners: corners, knob: handles[.rotate], picture: picture, chip: chip, diamond: true)
            XCTAssertTrue(picture.insetBy(dx: -0.001, dy: -0.001).contains(row.frame), "\(name): \(row.frame) leaves the picture")
            guard let centre = row.diamond else { XCTAssertFalse(expectsDiamond, "\(name): the diamond was dropped"); return }
            let square = CGRect(x: centre.x - 22, y: centre.y - 22, width: 44, height: 44)
            for (handle, p) in handles {
                let dx = max(square.minX - p.x, 0, p.x - square.maxX), dy = max(square.minY - p.y, 0, p.y - square.maxY)
                XCTAssertGreaterThanOrEqual(hypot(dx, dy), VideoPreviewGeometry.hitSlop - 0.001, "\(name): the diamond covers \(handle)")
                // And a press on the handle itself is the handle's, not the diamond's.
                XCTAssertFalse(square.contains(p), "\(name): \(handle) under the diamond")
            }
        }
        check(box(170, 100, 233, 126), "phone title")
        check(box(100, 110, 300, 112), "thin")
        check(box(170, 190, 233, 216), "at the bottom")
        check(box(0, 0, 402, 226), "full-frame clip")
        check(box(10, 60, 50, 80), "left edge")
    }

    /// A2 (spec §4.3): a clip selected on the timeline shows its handles while paused, and the preview follows each new
    /// timeline selection (a title clip: its text layer), so the handles and the context bar act on the same clip. The
    /// selection a project opens with shows nothing until it changes.
    func testTimelineSelectShowsHandles() async throws {
        let (model, _) = await makeModel([Self.title(), Self.matte()], selection: [7])
        func select(_ clips: [Int64], revision: Int64) async {
            var next = snapshot(revision: revision, selection: clips)
            next = Self.withClips(next)
            model.snapshot = next
            await model.refreshOverlays()
        }
        XCTAssertNil(model.previewTarget, "opening with a selection shows no handles yet")
        await select([3], revision: 2)
        XCTAssertEqual(model.previewTarget, .clip(3), "the matte picked on the timeline")
        XCTAssertTrue(model.previewToolActive)
        await select([7], revision: 3)
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0), "a title clip selects its text layer")
        XCTAssertTrue(model.previewToolActive)
        // A tap on the matte on the preview, then the timeline picks the title again: the preview follows.
        model.previewTarget = .clip(3)
        await select([7], revision: 4)
        XCTAssertEqual(model.previewTarget, .clip(3), "no change in the timeline selection: the preview's own choice stays")
        await select([3], revision: 5)
        await select([7], revision: 6)
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0))
        await select([], revision: 7)
        XCTAssertNil(model.previewTarget, "nothing selected: no handles")
    }

    /// N1: tapping the tile of the clip that is already selected (the one the project opened with, or one whose handles a
    /// tap on empty picture put away) is a pick: its handles show although the selection does not change.
    func testTapOnSelectedTileShowsHandles() async throws {
        let (model, engine) = await makeModel([Self.title(), Self.matte()], selection: [7])
        XCTAssertNil(model.previewTarget, "the opening selection shows nothing")
        model.selectFromTimeline(.integer(7))
        XCTAssertEqual(engine.commands("timeline.select").count, 1)
        model.snapshot = Self.withClips(snapshot(revision: 2, selection: [7]))
        await model.refreshOverlays()
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0))
        XCTAssertTrue(model.previewToolActive)
        // The handles put away by a tap on empty picture (here: cleared), the same tile again brings them back.
        model.previewTarget = nil
        model.selectFromTimeline(.integer(7))
        model.snapshot = Self.withClips(snapshot(revision: 3, selection: [7]))
        await model.refreshOverlays()
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0))
    }

    /// The snapshot with clip 7 (the title: Motion, Opacity, a text layer) and clip 3 (the matte) on the timeline.
    private static func withClips(_ snapshot: VideoJSON) -> VideoJSON {
        guard case var .object(root) = snapshot, case var .object(sequence) = root["sequence"] else { return snapshot }
        sequence["video"] = .array([
            .object(["items": .array([.object(["clip": .integer(3), "effects": .array([.object(["effect": .string("motion")])])])])]),
            .object(["items": .array([.object(["clip": .integer(7), "effects": .array([
                .object(["effect": .string("motion")]), .object(["effect": .string("opacity")]), .object(["effect": .string("graphic_text")])])])])])])
        root["sequence"] = .object(sequence)
        return .object(root)
    }

    /// B3: a tap right after a frame step, before the overlays are read at the new playhead, selects nothing (it would
    /// pick an item of the last frame).
    func testTapOnStaleOverlaysSelectsNothing() async throws {
        let (model, engine) = await makeModel([Self.title(), Self.matte()], selection: [])
        model.snapshot = snapshot(revision: 2, selection: [])
        model.previewTap(at: CGPoint(x: 745, y: 330), in: size)
        XCTAssertNil(model.previewTarget, "stale overlays: no selection")
        try await Task.sleep(for: .seconds(VideosModel.previewDoubleTap + 0.2))
        XCTAssertTrue(engine.steps.isEmpty, "\(engine.steps.map(\.id))")
        await model.refreshOverlays()
        model.previewTap(at: CGPoint(x: 745, y: 330), in: size)
        XCTAssertEqual(model.previewTarget, .layer(clip: 7, layer: 0), "fresh again: the tap selects")
    }

    // MARK: Masks and effect points (Task 6)

    /// The matte at half size: its matrix maps source px (1280 × 720) to sequence px at 0.5, so 1 view point (= 1 sequence
    /// px here) is 2 source px.
    private static func halfMatte() -> VideoJSON {
        var clip = matte().object
        clip["matrix"] = .array([0.5, 0, 0, 0.5, 0, 0].map { .number($0) })
        clip["quad"] = points([(0, 0), (640, 0), (640, 360), (0, 360)])
        return .object(clip)
    }

    /// An ellipse mask as `masks.add` makes it (centre 640,360, radii 320 × 180, source px): vertex 0 on top.
    private static let ellipse: [(p: (Double, Double), out: (Double, Double))] = [
        ((640, 180), (176, 0)), ((960, 360), (0, 99)), ((640, 540), (-176, 0)), ((320, 360), (0, -99)),
    ]

    private func shapeSnapshot(revision: Int64) -> VideoJSON {
        func pair(_ p: (Double, Double)) -> VideoJSON { .array([.number(p.0), .number(p.1)]) }
        let vertices = Self.ellipse.map { v -> VideoJSON in
            .object(["p": pair(v.p), "in": pair((-v.out.0, -v.out.1)), "out": pair(v.out)])
        }
        var snapshot = self.snapshot(revision: revision, selection: [3]).object
        var sequence = snapshot["sequence"]!.object
        sequence["video"] = .array([.object(["items": .array([.object([
            "clip": .integer(3), "start": .integer(0), "sourceIn": .integer(0), "duration": .integer(1000),
            "effects": .array([.object(["effect": .string("spherize"), "params": .object(["center": .object(["value": pair((400, 300))])])]),
                               .object(["effect": .string("opacity"), "params": .object([:])])]),
        ])])])])
        snapshot["sequence"] = .object(sequence)
        snapshot["masks"] = .object(["masks": .array([.object(["clip": .integer(3), "effect": .integer(1), "mask": .integer(0), "selected": .bool(true),
                                                               "path": .object(["closed": .bool(true), "vertices": .array(vertices)])])])])
        snapshot["effects"] = .array([.object(["id": .string("spherize"), "paramInfo": .array([
            .object(["id": .string("radius"), "type": .string("float"), "default": .number(600)]),
            .object(["id": .string("center"), "type": .string("point"), "default": .array([.null, .null])]),
            .object(["id": .string("offset"), "type": .string("point"), "default": .array([.number(0), .number(0)])]),
        ])])])
        return .object(snapshot)
    }

    private func makeShapeModel() async -> (VideosModel, Engine) {
        let (model, engine) = await makeModel([Self.title(), Self.halfMatte()], selection: [3])
        model.snapshot = shapeSnapshot(revision: 1)
        return (model, engine)
    }

    func testVertexDragSendsOneMoveVertexInSourcePixels() async throws {
        let (model, engine) = await makeShapeModel()
        model.showMaskOnPreview(clip: 3, effect: 1, mask: 0)
        XCTAssertTrue(model.previewToolActive)
        // Vertex 0 is at source (640, 180) = view (320, 90); 10 view points right is 20 source px.
        drag(model, from: CGPoint(x: 320, y: 90), through: [CGPoint(x: 325, y: 90), CGPoint(x: 330, y: 90)], end: false)
        XCTAssertEqual(model.previewMask?.vertices[0].p.x ?? 0, 660, accuracy: 0.001, "the drawing follows the finger")
        XCTAssertTrue(engine.steps.isEmpty, "nothing is written while the finger moves")
        model.previewTouchEnded(at: CGPoint(x: 330, y: 90), in: size)
        XCTAssertEqual(engine.steps.count, 1, "one command per gesture: \(engine.steps.map(\.id))")
        let move = try XCTUnwrap(engine.commands("masks.moveVertex").first)
        XCTAssertEqual(move["clip"], .integer(3)); XCTAssertEqual(move["effect"], .integer(1)); XCTAssertEqual(move["mask"], .integer(0))
        XCTAssertEqual(move["vertex"], .integer(0)); XCTAssertEqual(move["handle"], .string("point"))
        XCTAssertEqual(move["to"].array.map(\.double), [660, 180])
        XCTAssertEqual(model.previewMaskVertex, 0, "the dragged vertex is selected: its tangents show")
        XCTAssertEqual(model.previewTarget, .mask(clip: 3, effect: 1, mask: 0))
        XCTAssertEqual(model.previewMask?.vertices[0].p.x ?? 0, 660, accuracy: 0.001, "the moved vertex holds until the next revision")

        // Its outgoing tangent ends at source (816, 180) = view (408, 90): 10 points down writes `out`, `to` in source px.
        engine.revision = 2
        model.snapshot = shapeSnapshot(revision: 2)
        await model.previewSnapshotChanged()
        engine.steps = []
        drag(model, from: CGPoint(x: 408, y: 90), through: [CGPoint(x: 408, y: 95), CGPoint(x: 408, y: 100)])
        let tangent = try XCTUnwrap(engine.commands("masks.moveVertex").first)
        XCTAssertEqual(engine.steps.count, 1)
        XCTAssertEqual(tangent["handle"], .string("out"))
        XCTAssertEqual(tangent["to"].array.map(\.double), [816, 200])
    }

    func testInsideDragSendsTranslate() async throws {
        let (model, engine) = await makeShapeModel()
        model.showMaskOnPreview(clip: 3, effect: 1, mask: 0)
        // Inside the ellipse (view centre 320, 180): +10, +5 view points = +20, +10 source px.
        drag(model, from: CGPoint(x: 320, y: 180), through: [CGPoint(x: 326, y: 182), CGPoint(x: 330, y: 185)])
        XCTAssertEqual(engine.steps.map(\.id), ["masks.translate"])
        let translate = try XCTUnwrap(engine.commands("masks.translate").first)
        XCTAssertEqual(translate["mask"], .integer(0)); XCTAssertEqual(translate["effect"], .integer(1))
        XCTAssertEqual(translate["delta"].array.map(\.double), [20, 10])
        XCTAssertNil(model.previewMaskVertex)

        // Outside the mask (on the title): nothing moves; layers and clips are not hit while a mask shows.
        engine.revision = 2
        model.snapshot = shapeSnapshot(revision: 2)
        await model.previewSnapshotChanged()
        engine.steps = []
        drag(model, from: CGPoint(x: 745, y: 330), through: [CGPoint(x: 780, y: 330), CGPoint(x: 820, y: 330)])
        XCTAssertTrue(engine.steps.isEmpty, "\(engine.steps.map(\.id))")
        model.previewTouchBegan(at: CGPoint(x: 745, y: 330), in: size)
        model.previewTouchEnded(at: CGPoint(x: 745, y: 330), in: size)
        XCTAssertEqual(model.previewTarget, .mask(clip: 3, effect: 1, mask: 0), "a tap outside keeps the mask")
        model.endPreviewShape()
        XCTAssertNil(model.previewTarget, "closing the form puts the mask away")
    }

    func testPointDragSendsSourcePixels() async throws {
        let (model, engine) = await makeShapeModel()
        model.showPointsOnPreview(clip: 3, effect: 0)
        XCTAssertEqual(model.previewTarget, .point(clip: 3, effect: 0, param: "center"))
        XCTAssertEqual(model.previewPointParams(clip: 3, effect: 0), ["center"], "an offset gets no crosshair")
        // Centre (400, 300) source px = view (200, 150); 10 points right = +20 source px.
        drag(model, from: CGPoint(x: 200, y: 150), through: [CGPoint(x: 205, y: 150), CGPoint(x: 210, y: 150)], end: false)
        XCTAssertEqual(model.previewPointValue("center")?.x ?? 0, 420, accuracy: 0.001)
        model.previewTouchEnded(at: CGPoint(x: 210, y: 150), in: size)
        XCTAssertEqual(engine.steps.map(\.id), ["effects.setParam"])
        let set = try XCTUnwrap(engine.commands("effects.setParam").first)
        XCTAssertEqual(set["clip"], .integer(3)); XCTAssertEqual(set["effect"], .integer(0)); XCTAssertEqual(set["param"], .string("center"))
        XCTAssertEqual(set["value"].array.map(\.double), [420, 300])
        // Motion's Position is the clip box's, not a crosshair; its Anchor Point is one.
        XCTAssertFalse(VideosModel.isPreviewPoint(.object(["id": .string("position"), "type": .string("point"), "default": .array([.null, .null])]), effect: "motion"))
        XCTAssertTrue(VideosModel.isPreviewPoint(.object(["id": .string("anchor"), "type": .string("point"), "default": .array([.null, .null])]), effect: "motion"))
    }

    /// Playback or a project change in the middle of a mask or point drag writes nothing.
    func testShapeGesturesCancelOnPlayAndRevisionChange() async throws {
        let (model, engine) = await makeShapeModel()
        model.showMaskOnPreview(clip: 3, effect: 1, mask: 0)
        drag(model, from: CGPoint(x: 320, y: 90), through: [CGPoint(x: 325, y: 90), CGPoint(x: 330, y: 90)], end: false)
        XCTAssertNotNil(model.previewShape)
        model.togglePlay()
        XCTAssertNil(model.previewShape, "play cancels the vertex drag")
        model.previewTouchMoved(to: CGPoint(x: 340, y: 90), in: size)
        model.previewTouchEnded(at: CGPoint(x: 340, y: 90), in: size)
        XCTAssertTrue(engine.steps.isEmpty, "\(engine.steps.map(\.id))")
        XCTAssertEqual(model.previewMask?.vertices[0].p.x ?? 0, 640, accuracy: 0.001, "the drawing goes back")

        let (points, pointEngine) = await makeShapeModel()
        points.showPointsOnPreview(clip: 3, effect: 0)
        drag(points, from: CGPoint(x: 200, y: 150), through: [CGPoint(x: 205, y: 150), CGPoint(x: 210, y: 150)], end: false)
        XCTAssertNotNil(points.previewShape)
        // The agent edits the project mid-drag.
        pointEngine.revision = 2
        points.snapshot = shapeSnapshot(revision: 2)
        await points.previewSnapshotChanged()
        XCTAssertNil(points.previewShape, "a revision change cancels the point drag")
        points.previewTouchMoved(to: CGPoint(x: 220, y: 150), in: size)
        points.previewTouchEnded(at: CGPoint(x: 220, y: 150), in: size)
        XCTAssertTrue(pointEngine.steps.isEmpty, "\(pointEngine.steps.map(\.id))")
        XCTAssertEqual(points.previewPointValue("center")?.x ?? 0, 400, accuracy: 0.001)
    }

    /// Hit priority on a mask: the selected vertex's tangent, then a vertex, then the inside.
    func testMaskHitPriority() {
        let vertices = Self.ellipse.map { VideoMaskVertex(p: CGPoint(x: $0.p.0, y: $0.p.1), tIn: CGPoint(x: -$0.out.0, y: -$0.out.1), tOut: CGPoint(x: $0.out.0, y: $0.out.1)) }
        XCTAssertEqual(VideoPreviewGeometry.maskHit(CGPoint(x: 645, y: 182), vertices: vertices, closed: true, selected: nil), .vertex(0))
        XCTAssertEqual(VideoPreviewGeometry.maskHit(CGPoint(x: 816, y: 185), vertices: vertices, closed: true, selected: 0), .tangent(0, .out))
        XCTAssertNil(VideoPreviewGeometry.maskHit(CGPoint(x: 816, y: 185), vertices: vertices, closed: true, selected: nil), "tangents show only on the selected vertex")
        XCTAssertEqual(VideoPreviewGeometry.maskHit(CGPoint(x: 640, y: 360), vertices: vertices, closed: true, selected: 0), .inside)
        XCTAssertNil(VideoPreviewGeometry.maskHit(CGPoint(x: 50, y: 50), vertices: vertices, closed: true, selected: 0))
    }

    private static let frameQuad = [CGPoint(x: 0, y: 0), CGPoint(x: 1280, y: 0), CGPoint(x: 1280, y: 720), CGPoint(x: 0, y: 720)]
    private static let titleQuad = [CGPoint(x: 640, y: 300), CGPoint(x: 850, y: 300), CGPoint(x: 850, y: 360), CGPoint(x: 640, y: 360)]
}
