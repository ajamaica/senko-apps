import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Trim in the clip's context bar: the row that takes the bar's place, a frame at a time beside the timeline.
@MainActor
final class VideosTrimRowTests: VideosHostedTestCase {
    /// The fixture's 6 s matte selected (frames 0 to 144), its row open.
    private func trimming(size: CGSize = phone, typeSize: DynamicTypeSize = .large,
                          direction: LayoutDirection = .leftToRight) async throws -> (VideosModel, SlidesHosting, UIWindow) {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model, size: size, typeSize: typeSize, direction: direction)
        try await open(model, window)
        return (model, hosting, window)
    }

    private func open(_ model: VideosModel, _ window: UIWindow) async throws {
        try press("videos.context.trim", in: window)
        try await settled(model, window)
        XCTAssertNotNil(hosting?.element("videos.trim", in: window))
    }

    private func settled(_ model: VideosModel, _ window: UIWindow) async throws {
        try await catchUp(window)
        try await wait { !model.busy }
        try await catchUp(window)
    }

    private func step(_ id: String, _ model: VideosModel, _ window: UIWindow, line: UInt = #line) async throws {
        let serial = model.askSerial
        try press("videos.trim.\(id)", in: window, line: line)
        try await wait({ model.askSerial != serial }, line: line)
        try await settled(model, window)
        XCTAssertNil(model.error, line: line)
    }

    private func edges(in window: UIWindow) throws -> UISegmentedControl {
        try XCTUnwrap(views(UISegmentedControl.self, in: window).first { $0.numberOfSegments == 2 })
    }

    private func choose(_ index: Int, _ model: VideosModel, _ window: UIWindow) async throws {
        let control = try edges(in: window)
        control.selectedSegmentIndex = index
        control.sendActions(for: .valueChanged)
        try await settled(model, window)
    }

    /// The matte's first frame and the one after its last.
    private func frames(_ model: VideosModel) -> [Int64] {
        guard let ref = model.clipRef(model.askMatte) else { return [] }
        return [ref.start / model.ticksPerFrame, ref.end / model.ticksPerFrame]
    }

    private func value(in window: UIWindow) -> String? { hosting?.element("videos.trim.value", in: window)?.accessibilityValue }

    /// The chip opens no form: its bar changes in place, the timeline and the strip stay, and Done goes back.
    func testTrimChangesTheBarInPlace() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        let timeline = try XCTUnwrap(hosting.element("videos.timeline.panel", in: window)).accessibilityFrame
        let strip = try XCTUnwrap(hosting.element("videos.tools", in: window)).accessibilityFrame
        try await open(model, window)
        XCTAssertNil(model.selectedCommand)
        XCTAssertFalse(model.formUp)
        XCTAssertNil(hosting.element("videos.context", in: window))
        XCTAssertEqual(hosting.element("videos.timeline.panel", in: window)?.accessibilityFrame, timeline)
        XCTAssertEqual(hosting.element("videos.tools", in: window)?.accessibilityFrame, strip)
        XCTAssertTrue(isOn("videos.tool.effects", in: window), "it locks nothing")
        XCTAssertTrue(isOn("videos.timeline.trim.out", in: window))
        XCTAssertEqual(try edges(in: window).selectedSegmentIndex, 0)
        XCTAssertEqual(model.frame, 0, "the clip's first frame shows")
        try press("videos.trim.done", in: window)
        XCTAssertNil(hosting.element("videos.trim", in: window))
        XCTAssertNotNil(hosting.element("videos.context", in: window))
    }

    /// A step trims one frame at once, and the playhead goes with the edge; Undo takes it back and the row follows.
    func testAStepTrimsAFrameAndMovesThePlayhead() async throws {
        let (model, hosting, window) = try await trimming()
        XCTAssertEqual(value(in: window), "00:00:00")
        XCTAssertFalse(isOn("videos.trim.earlier", in: window), "it starts at the start")
        try await step("later", model, window)
        XCTAssertEqual(frames(model), [1, 144])
        XCTAssertEqual(model.frame, 1)
        XCTAssertEqual(value(in: window), "−00:00:01")
        XCTAssertEqual(hosting.element("videos.trim.later", in: window)?.accessibilityLabel, "Trim start later")

        try await choose(1, model, window)
        XCTAssertEqual(model.frame, 143, "the last frame inside the clip")
        XCTAssertEqual(hosting.element("videos.trim.earlier", in: window)?.accessibilityLabel, "Trim end earlier")
        try await step("earlier", model, window)
        try await step("earlier", model, window)
        XCTAssertEqual(frames(model), [1, 142])
        XCTAssertEqual(model.frame, 141)
        XCTAssertEqual(value(in: window), "−00:00:03")
        try await step("later", model, window)
        XCTAssertEqual(frames(model), [1, 143])
        XCTAssertEqual(model.frame, 142)

        XCTAssertTrue(isOn("videos.undo", in: window))
        try press("videos.undo", in: window)
        try await wait { frames(model) == [1, 142] }
        try await settled(model, window)
        XCTAssertEqual(value(in: window), "−00:00:03")
        XCTAssertNotNil(hosting.element("videos.trim", in: window))
    }

    /// The steps stop where the grips do: a neighbour, unless later clips follow, and the clip's last frame.
    func testStepsStopAtTheGripsLimits() async throws {
        let (model, _, window) = try await trimming()
        // Later clips on every track follow a rippled edge: the title would be in their way.
        await model.run("edit.clear", ["clips": .array([.integer(try XCTUnwrap(model.overlays.first(where: \.isLayer)).clip)])])?.value
        try await settled(model, window)
        let ref = try XCTUnwrap(model.clipRef(model.askMatte))
        model.performClipAction(.duplicate, ref)
        try await wait { model.tracks.first?["items"].array.count == 2 }
        try await settled(model, window)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        try await settled(model, window)
        if hosting?.element("videos.trim", in: window) == nil { try await open(model, window) }
        try await choose(1, model, window)
        XCTAssertFalse(isOn("videos.trim.later", in: window), "the copy is right after it")
        XCTAssertTrue(isOn("videos.trim.earlier", in: window))

        func copy() -> Int64? { model.tracks.first?["items"].array.first { $0["clip"].int != model.askMatte }.map { $0["start"].int / model.ticksPerFrame } }
        try press("videos.timeline.ripple", in: window)
        XCTAssertTrue(model.timelineRipple)
        XCTAssertTrue(isOn("videos.trim.later", in: window), "later clips move along")
        try await step("later", model, window)
        XCTAssertEqual(copy(), 145)
        try await step("earlier", model, window)
        try await step("earlier", model, window)
        XCTAssertEqual(copy(), 143)
        XCTAssertEqual(frames(model), [0, 143])
        XCTAssertEqual(model.frame, 142)

        // The start with the later clips following: the clip stays where it starts and loses its first frame.
        try await choose(0, model, window)
        try await step("later", model, window)
        XCTAssertEqual(frames(model), [0, 142])
        XCTAssertEqual(copy(), 142)
        XCTAssertEqual(model.frame, 0)

        model.timelineTrim(clip: model.askMatte, edge: .out, delta: -141 * model.ticksPerFrame, ripple: false)
        try await wait { frames(model) == [0, 1] }
        try await settled(model, window)
        XCTAssertFalse(isOn("videos.trim.later", in: window), "one frame is left")
    }

    /// What the engine refuses (a clip on another track in the later clips' way) changes nothing, says why and leaves the row.
    func testARefusedStepLeavesTheRow() async throws {
        let (model, hosting, window) = try await trimming()
        try press("videos.timeline.ripple", in: window)
        try press("videos.trim.later", in: window)
        try await wait { model.error != nil }
        XCTAssertFalse(model.canStepTrim(1), "a held button stops there")
        model.error = nil
        try await settled(model, window)
        XCTAssertEqual(frames(model), [0, 144])
        XCTAssertEqual(model.frame, 0)
        XCTAssertNotNil(hosting.element("videos.trim", in: window))
        XCTAssertTrue(isOn("videos.trim.later", in: window))
    }

    /// Two presses in one go are one step: the second waits until the first has landed.
    func testOneStepAtATime() async throws {
        let (model, _, window) = try await trimming()
        try press("videos.trim.later", in: window, settles: false)
        try press("videos.trim.later", in: window, settles: false)
        try await wait { frames(model) == [1, 144] }
        try await settled(model, window)
        XCTAssertEqual(frames(model), [1, 144])
        XCTAssertTrue(isOn("videos.trim.later", in: window))
    }

    /// A step still on its way belongs to the clip and the edge it was made for, whatever the row is by then.
    func testAStepGoesWhereItWasMadeFor() async throws {
        let (model, _, window) = try await trimming()
        let title = try XCTUnwrap(model.overlays.first(where: \.isLayer)).clip
        let ref = try XCTUnwrap(model.clipRef(title))
        try press("videos.trim.later", in: window, settles: false)
        model.setTrimEdge(.out)
        try await wait { frames(model) == [1, 144] }
        try await settled(model, window)
        XCTAssertEqual(model.frame, 143, "the last frame, which was asked for after it")
        try await choose(0, model, window)
        try press("videos.trim.later", in: window, settles: false)
        model.trimRow = VideoTrimRow(clip: title, length: ref.end - ref.start)
        try await wait { frames(model) == [2, 144] }
        try await settled(model, window)
        let after = try XCTUnwrap(model.clipRef(title))
        XCTAssertEqual([after.start, after.end], [ref.start, ref.end])
        if model.trimRow == nil { try await open(model, window) }
        try press("videos.trim.later", in: window, settles: false)
        try press("videos.trim.done", in: window)
        try await wait { frames(model) == [3, 144] }
        XCTAssertNil(model.trimRow)
        XCTAssertNil(model.error)
    }

    /// What is asked for right after a step waits for it: Undo takes that step back, and Ask Senko finds it done.
    func testWhatComesAfterAStepWaitsForIt() async throws {
        let (model, _, window) = try await trimming()
        try await step("later", model, window)
        try press("videos.trim.later", in: window, settles: false)
        model.undo()
        try await settled(model, window)
        try await wait { model.snapshot["canRedo"].flag && !model.busy && model.titleQueue == nil }
        XCTAssertEqual(frames(model), [1, 144])
        try await settled(model, window)
        XCTAssertTrue(isOn("videos.undo", in: window))
        XCTAssertTrue(isOn("videos.trim.later", in: window))
        try press("videos.trim.later", in: window, settles: false)
        await model.prepareForAsk()
        XCTAssertEqual(frames(model), [2, 144])
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.error)
    }

    /// Undo and Redo move the edge, and the playhead stays with it: the last frame inside the clip, not the one after.
    func testThePlayheadFollowsUndoAndRedo() async throws {
        let (model, _, window) = try await trimming()
        func press(_ id: String, _ expected: [Int64], _ shown: Int64, line: UInt = #line) async throws {
            try self.press(id, in: window, line: line)
            try await wait({ frames(model) == expected }, line: line)
            try await settled(model, window)
            XCTAssertEqual(model.frame, shown, line: line)
            XCTAssertEqual(model.snapshot["sequence"]["playhead"].int / model.ticksPerFrame, shown, "the engine's", line: line)
        }
        try await choose(1, model, window)
        try await press("videos.trim.later", [0, 145], 144)
        try await press("videos.undo", [0, 144], 143)
        XCTAssertTrue(isOn("videos.redo", in: window), "the playhead costs no step")
        try await press("videos.redo", [0, 145], 144)
        try await choose(0, model, window)
        try await press("videos.trim.later", [1, 145], 1)
        try await press("videos.undo", [0, 145], 0)
    }

    /// Undo and Redo take a playhead that is somewhere else nowhere, and nor does a row that isn't shown.
    func testThePlayheadStaysWhereItWasPut() async throws {
        let (model, _, window) = try await trimming()
        func press(_ id: String, _ expected: [Int64], _ shown: Int64, line: UInt = #line) async throws {
            try self.press(id, in: window, line: line)
            try await wait({ frames(model) == expected }, line: line)
            try await settled(model, window)
            XCTAssertEqual(model.frame, shown, line: line)
            XCTAssertEqual(model.snapshot["sequence"]["playhead"].int / model.ticksPerFrame, shown, "the engine's", line: line)
        }
        try await press("videos.trim.later", [1, 144], 1)
        model.movePlayhead(to: 50)
        try await settled(model, window)
        try await press("videos.undo", [0, 144], 50)
        try await press("videos.redo", [1, 144], 50)

        // Unfolded, the row waits out of sight.
        resize(window, to: Self.wide)
        try await settled(model, window)
        XCTAssertNotNil(model.trimRow)
        try await press("videos.undo", [0, 144], 50)
        try await press("videos.redo", [1, 144], 50)
        model.movePlayhead(to: 1)
        try await settled(model, window)
        try await press("videos.undo", [0, 144], 1)

        // A step still on its way when the row goes out of sight.
        resize(window, to: Self.phone)
        model.movePlayhead(to: 50)
        try await settled(model, window)
        try self.press("videos.trim.later", in: window, settles: false)
        model.layoutMode = .wide
        try await wait { frames(model) == [1, 144] }
        try await wait { model.titleQueue == nil && !model.busy }
        XCTAssertEqual(model.frame, 50)
    }

    /// With the later clips following, a start step changes where the clip ends: End, chosen before it lands, shows the new last frame.
    func testTheOtherEdgeShowsWhereAStepLeftIt() async throws {
        let (model, _, window) = try await trimming()
        await model.run("edit.clear", ["clips": .array([.integer(try XCTUnwrap(model.overlays.first(where: \.isLayer)).clip)])])?.value
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        try await settled(model, window)
        try await open(model, window)
        try press("videos.timeline.ripple", in: window)
        try press("videos.trim.later", in: window, settles: false)
        model.setTrimEdge(.out)
        try await wait { frames(model) == [0, 143] }
        try await settled(model, window)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.frame, 142)
    }

    /// The sound linked to a clip is trimmed with it, so its room counts as well: its media's end, then a clip next to it.
    func testALinkedSoundStopsTheSteps() async throws {
        let (project, video, audio) = try VideoInspectorRulesTests.makeLinkedToneProject()
        let model = VideosModel()
        model.open(project)
        try await wait { model.open && !model.busy }
        addTeardownBlock { @MainActor in
            model.close()
            for _ in 0..<500 where model.open || model.busy { try? await Task.sleep(for: .milliseconds(20)) }
            try? FileManager.default.removeItem(at: project.root)
        }
        await model.run("timeline.select", ["clips": .array([video])])?.value
        let (hosting, window) = try await host(model)
        try await open(model, window)
        try await choose(1, model, window)
        func sound() -> [Int64] {
            guard let ref = model.clipRef(audio.int) else { return [] }
            return [ref.start / model.ticksPerFrame, ref.end / model.ticksPerFrame]
        }
        /// Off, and nothing goes out, so History and its Redo stay as they are.
        func stops(_ why: String, line: UInt = #line) async throws {
            let history = model.snapshot["history"], at = frames(model)
            XCTAssertFalse(isOn("videos.trim.later", in: window), why, line: line)
            model.stepTrim(1)
            try await wait({ model.titleQueue == nil && !model.busy }, line: line)
            try XCTUnwrap(hosting.element("videos.timeline.trim.out", in: window), line: line).accessibilityIncrement()
            try await settled(model, window)
            try await wait({ model.titleQueue == nil && !model.busy }, line: line)
            XCTAssertEqual(model.snapshot["history"], history, "\(why): no step", line: line)
            XCTAssertEqual(frames(model), at, line: line)
            XCTAssertNil(model.error, line: line)
        }
        XCTAssertEqual(sound(), [0, 144])
        try await stops("the sound has no more media")
        for _ in 0..<3 { try await step("earlier", model, window) }
        XCTAssertEqual(sound(), [0, 141])

        // Three frames of media are left, two of them before another sound.
        let item = try XCTUnwrap(model.clipItem(audio))["item"]
        await model.run("timeline.place", ["item": item, "track": .string("A1"), "time": .integer(143 * model.ticksPerFrame), "video": .bool(false), "audio": .bool(true)])?.value
        XCTAssertNil(model.error)
        await model.run("timeline.select", ["clips": .array([video])])?.value
        try await settled(model, window)
        if hosting.element("videos.trim", in: window) == nil { try await open(model, window) }
        try await choose(1, model, window)
        XCTAssertTrue(isOn("videos.trim.later", in: window))
        model.stepTrim(5)
        try await wait { frames(model) == [0, 143] }
        try await settled(model, window)
        XCTAssertEqual(sound(), [0, 143])
        XCTAssertEqual(model.frame, 142)
        try await stops("another sound is right after it")

        // With later clips following, only the media stops it.
        try press("videos.timeline.ripple", in: window)
        try await step("later", model, window)
        XCTAssertEqual(sound(), [0, 144])
        try await stops("its media's end, later clips following")
    }

    /// The row goes with its clip, and for whatever else opens.
    func testEachWayTheRowEnds() async throws {
        let (model, hosting, window) = try await trimming()
        let matte = model.askMatte, title = try XCTUnwrap(model.overlays.first(where: \.isLayer)).clip
        func ends(_ why: String, line: UInt = #line, _ action: () async throws -> Void) async throws {
            if hosting.element("videos.trim", in: window) == nil {
                await model.run("timeline.select", ["clips": .array([.integer(matte)])])?.value
                try await settled(model, window)
                try await open(model, window)
            }
            try await action()
            try await settled(model, window)
            XCTAssertNil(hosting.element("videos.trim", in: window), why, line: line)
            model.closeForms()
            try await settled(model, window)
            XCTAssertNil(hosting.element("videos.trim", in: window), "\(why): it stays closed", line: line)
        }
        try await ends("another clip") { await model.run("timeline.select", ["clips": .array([.integer(title)])])?.value }
        try await ends("no clip") { await model.run("timeline.select", ["clips": .array([])])?.value }
        try await ends("a tool") { try press("videos.tool.effects", in: window) }
        try await ends("Editing tools") { model.openTools() }
        try await ends("the Clip panel") { try press("videos.tool.clip", in: window) }
        try await ends("Media") { model.show(.media) }
        try await ends("Ask Senko") { model.openAsk() }
        model.closeAsk()
        try await ends("a voice-over") { model.recordingSince = Date() ; hosting.settle(window); model.recordingSince = nil }
        try await ends("the clip goes") { await model.run("edit.clear", ["clips": .array([.integer(matte)])])?.value }
    }

    /// Close ends it: the next project opens with its clip's own bar.
    func testCloseEndsTheRow() async throws {
        let (model, hosting, window) = try await trimming()
        let id = try XCTUnwrap(model.projectID)
        model.close()
        try await wait { !model.open && !model.busy }
        model.open(try XCTUnwrap(model.projects.first { $0.id == id }))
        try await wait { model.open && !model.busy }
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        try await settled(model, window)
        XCTAssertNil(hosting.element("videos.trim", in: window))
        XCTAssertNotNil(hosting.element("videos.context", in: window))
    }

    /// A cut leaves the clip's first half selected, shorter by what nobody trimmed: it ends the row, whichever way it is made,
    /// and so do its Undo and Redo.
    func testACutEndsTheRow() async throws {
        let (model, hosting, window) = try await trimming()
        func ended(_ why: String, _ expected: [Int64], line: UInt = #line) async throws {
            try await wait({ frames(model) == expected }, line: line)
            try await settled(model, window)
            XCTAssertNil(model.error, why, line: line)
            XCTAssertEqual(model.selectedClip["clip"].int, model.askMatte, why, line: line)
            XCTAssertNil(value(in: window), why, line: line)
            XCTAssertNil(model.trimRow, why, line: line)
            XCTAssertNotNil(hosting.element("videos.context", in: window), why, line: line)
            model.endTrimRow()
            try await settled(model, window)
        }
        let cuts: [(String, () throws -> Void)] = [
            ("the strip", { try self.press("videos.tool.split", in: window) }),
            ("the shortcut", { model.performShortcut(.split) }),
            ("the clip's menu", { model.performClipAction(.split, try XCTUnwrap(model.clipRef(model.askMatte))) }),
        ]
        for (index, (why, cut)) in cuts.enumerated() {
            if index > 0 { try await open(model, window) }
            model.movePlayhead(to: 50)
            try await settled(model, window)
            XCTAssertNotNil(hosting.element("videos.trim", in: window), "scrubbing leaves the row")
            try cut()
            try await ended(why, [0, 50])
            try await open(model, window)
            model.runEdit("edit.undo")
            try await ended("Undo after \(why)", [0, 144])
        }
        try await open(model, window)
        model.runEdit("edit.redo")
        try await ended("Redo", [0, 50])
    }

    /// It has its place only where there is a context bar; a fold there and back finds it as it was.
    func testAFoldKeepsTheRow() async throws {
        let (model, hosting, window) = try await trimming()
        try await step("later", model, window)
        try await choose(1, model, window)
        resize(window, to: Self.wide)
        XCTAssertEqual(model.layoutMode, .wide)
        XCTAssertNil(hosting.element("videos.trim", in: window))
        resize(window, to: Self.inner)
        XCTAssertEqual(model.layoutMode, .tabletop)
        try await settled(model, window)
        XCTAssertNotNil(hosting.element("videos.trim.done", in: window))
        resize(window, to: Self.phone)
        try await settled(model, window)
        XCTAssertEqual(try edges(in: window).selectedSegmentIndex, 1)
        XCTAssertEqual(value(in: window), "−00:00:01")

        // In wide Trim is the form, in the inspector.
        resize(window, to: Self.wide)
        model.openForm("timeline.trim")
        try await settled(model, window)
        XCTAssertNotNil(hosting.element("videos.form.timeline.trim.delta", in: window))
        model.closeForms()
        resize(window, to: Self.phone)
        try await settled(model, window)
        XCTAssertNil(hosting.element("videos.trim", in: window), "a tool ended it")
    }

    /// Every control in view and apart, 48 tall, on the narrowest phones and with the largest text.
    func testTheRowFits() async throws {
        let (model, hosting, window) = try await trimming(size: CGSize(width: 320, height: 640))
        for width in [320.0, 375, 382] {
            resize(window, to: CGSize(width: width, height: width == 320 ? 640 : 700))
            try await settled(model, window)
            try checkRow(width: width, in: window)
        }
        XCTAssertNotNil(value(in: window), "382 has room for the time")
        await hosting.tearDown()
        self.hosting = nil
        for width in [320.0, 375, 382] {
            let (hosting, window) = try await host(model, size: CGSize(width: width, height: 700), typeSize: .accessibility3)
            try await settled(model, window)
            try checkRow(width: width, in: window)
            await hosting.tearDown()
        }
    }

    private func checkRow(width: CGFloat, in window: UIWindow, line: UInt = #line) throws {
        func frame(_ id: String) throws -> CGRect { try XCTUnwrap(hosting?.element(id, in: window), "\(id) at \(width)", line: line).accessibilityFrame }
        let row = try frame("videos.trim"), done = try frame("videos.trim.done")
        let earlier = try frame("videos.trim.earlier"), later = try frame("videos.trim.later")
        let control = try edges(in: window), segments = control.convert(control.bounds, to: window)
        XCTAssertEqual(row.height, StudioShellMetrics.contextBar, accuracy: 1, "\(width)", line: line)
        XCTAssertGreaterThanOrEqual(segments.minX, 0, "\(width)", line: line)
        XCTAssertGreaterThanOrEqual(segments.width, 72, "\(width)", line: line)
        XCTAssertLessThanOrEqual(segments.maxX, earlier.minX + 0.5, "\(width)", line: line)
        for step in [earlier, later] {
            XCTAssertGreaterThanOrEqual(step.width, 44, "\(width)", line: line)
            XCTAssertGreaterThanOrEqual(step.height, 44, "\(width)", line: line)
        }
        XCTAssertLessThanOrEqual(earlier.maxX, later.minX + 0.5, "\(width)", line: line)
        XCTAssertLessThanOrEqual(later.maxX, done.minX + 0.5, "\(width)", line: line)
        XCTAssertLessThanOrEqual(done.maxX, width + 0.5, "Done in view at \(width)", line: line)
        XCTAssertGreaterThanOrEqual(done.width, 44, "\(width)", line: line)
        XCTAssertGreaterThanOrEqual(done.height, 44, "\(width)", line: line)
    }

    /// In Arabic the row mirrors, but time still runs left to right: Start before End, earlier before later.
    func testTimeRunsLeftToRightInArabic() async throws {
        let (_, hosting, window) = try await trimming(direction: .rightToLeft)
        func frame(_ id: String) throws -> CGRect { try XCTUnwrap(hosting.element(id, in: window), id).accessibilityFrame }
        let earlier = try frame("videos.trim.earlier"), later = try frame("videos.trim.later"), done = try frame("videos.trim.done")
        XCTAssertLessThan(earlier.midX, later.midX)
        XCTAssertLessThan(done.maxX, earlier.minX, "Done is at the end of the line")
        let control = try edges(in: window)
        XCTAssertEqual(control.effectiveUserInterfaceLayoutDirection, .leftToRight)
        XCTAssertGreaterThan(control.convert(control.bounds, to: window).minX, later.maxX)
    }
}
