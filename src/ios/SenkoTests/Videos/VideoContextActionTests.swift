import XCTest
@testable import Senko

/// Videos V3 context bar and long-press menus (iOS): what each action sends, and when it is offered.
@MainActor
final class VideoContextActionTests: XCTestCase {
    /// 24 fps: one frame is 10 584 000 000 ticks.
    private let frame: Int64 = 10_584_000_000
    private var steps: [(id: String, params: [String: VideoJSON])] = []

    /// The matte (clip 1, 0–144 frames on V1, track 5) selected, the playhead at `playhead` frames; engine calls recorded.
    private func makeModel(playhead: Int64 = 12) -> VideosModel {
        steps = []
        let model = VideosModel()
        model.previewCalls = VideoPreviewCalls(overlays: { _ in .object(["items": .array([])]) }, run: { [weak self] in self?.steps += $0 })
        model.snapshot = .object([
            "revision": .integer(1),
            "sequence": .object([
                "playhead": .integer(playhead * frame), "durationFrames": .integer(144), "selection": .array([.integer(1)]),
                "settings": .object(["width": .integer(1280), "height": .integer(720), "frame_rate": .object(["num": .integer(24), "den": .integer(1)])]),
                "video": .array([.object(["id": .integer(5), "transitions": .array([]), "items": .array([
                    .object(["clip": .integer(1), "start": .integer(0), "end": .integer(144 * frame), "startFrame": .integer(0), "durationFrames": .integer(144)]),
                ])])]),
                "audio": .array([])])])
        model.commands = ["timeline.trim", "clip.speedDuration", "clip.audioGain", "effects.apply"].map {
            VideoCommand(id: $0, label: $0, supported: true, enabled: true, reason: nil, fields: [])
        }
        model.open = true
        return model
    }

    private func json(_ params: [String: VideoJSON]) -> VideoJSON { .object(params) }

    /// Ask Senko (V5): the context bar's last chip and the menu's last row send nothing to the engine; they open the Ask
    /// panel with their clip on its chip. The chip opens it at once; the menu's row first lets its popover go (`clipMenu`
    /// nil) and opens the panel 0.35 s later, so the field takes the keyboard once the menu has dismissed. While Ask holds
    /// the editor the editing keys are swallowed (V4 `editingBlocked`) and the chip still reopens the panel.
    func testAskActionsMapToOpenAsk() async throws {
        let ref = VideoClipRef(clip: 1, track: 5, start: 0, end: 144 * frame)
        XCTAssertEqual(VideoContextAction.allCases.last, .askSenko, "the chip is the bar's last item")
        XCTAssertEqual(VideoMenuAction.menuOrder.last, .askSenko, "the row is the menu's last")
        XCTAssertTrue(VideoMenuAction.askSenko.startsSection, "in a section of its own")
        XCTAssertTrue(VideoContextAction.askSenko.opensAsk)
        XCTAssertTrue(VideoMenuAction.askSenko.opensAsk)
        XCTAssertNil(VideoContextAction.askSenko.form)
        XCTAssertNil(VideoContextAction.askSenko.menuAction)
        XCTAssertTrue(VideoContextAction.askSenko.commands(selection: ref).isEmpty)
        XCTAssertTrue(VideoMenuAction.askSenko.commands(selection: ref).isEmpty)
        XCTAssertFalse(VideoContextAction.askSenko.isDestructive)
        for action in VideoContextAction.allCases where action != .askSenko { XCTAssertFalse(action.opensAsk, action.rawValue) }
        for action in VideoMenuAction.allCases where action != .askSenko { XCTAssertFalse(action.opensAsk, action.rawValue) }

        let model = makeModel()
        model.snapshot = Self.named(model.snapshot)
        model.setProjectIDForTesting(UUID())
        XCTAssertTrue(model.contextActionEnabled(.askSenko, ref))
        XCTAssertTrue(model.clipActionEnabled(.askSenko, ref))
        model.performContextAction(.askSenko, ref) { _ in XCTFail("Ask opens no form") }
        XCTAssertTrue(model.askOpen, "the chip opens the panel at once")
        XCTAssertEqual(model.askHost?.scope, .clip(id: 1, name: "Color Matte"))
        XCTAssertEqual(model.askHost?.state.chip?.label, "Clip · Color Matte")
        XCTAssertTrue(steps.isEmpty, "nothing reaches the engine")

        model.closeAsk()
        model.openClipMenu(1, preview: false)
        XCTAssertNotNil(model.clipMenu)
        model.performClipAction(.askSenko, ref)
        XCTAssertNil(model.clipMenu, "the menu goes first")
        XCTAssertFalse(model.askOpen, "the panel waits for the menu to dismiss")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(model.askOpen, "still waiting at 0.2 s")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(model.askOpen, "open after 0.35 s")
        XCTAssertEqual(model.askHost?.scope, .clip(id: 1, name: "Color Matte"))
        XCTAssertTrue(steps.isEmpty, "nothing reaches the engine")

        // Ask holds the editor: editing keys are swallowed; the chip still shows the panel.
        model.closeAsk()
        XCTAssertTrue(model.holdForAsk(model))
        XCTAssertEqual(model.shortcutOutcome(.split, typing: false), .swallow)
        XCTAssertEqual(model.shortcutOutcome(.markIn, typing: false), .swallow)
        XCTAssertTrue(model.contextActionEnabled(.askSenko, ref))
        XCTAssertFalse(model.contextActionEnabled(.split, ref))
        model.performContextAction(.askSenko, ref) { _ in }
        XCTAssertTrue(model.askOpen)
        model.releaseAsk(model)

        // A voice-over recording: nothing opens.
        model.closeAsk()
        model.recordingSince = Date()
        XCTAssertFalse(model.contextActionEnabled(.askSenko, ref))
        XCTAssertFalse(model.clipActionEnabled(.askSenko, ref))
        model.recordingSince = nil
        model.dropAsk()
    }

    /// The snapshot with the matte's media name, as the engine lists it.
    private static func named(_ snapshot: VideoJSON) -> VideoJSON {
        guard case .object(var root) = snapshot, case .object(var sequence) = root["sequence"],
              case .array(var video) = sequence["video"], case .object(var track) = video[0],
              case .array(var items) = track["items"], case .object(var item) = items[0] else { return snapshot }
        item["name"] = .string("Color Matte")
        items[0] = .object(item); track["items"] = .array(items); video[0] = .object(track)
        sequence["video"] = .array(video); root["sequence"] = .object(sequence)
        return .object(root)
    }

    func testActionsMapToCommands() {
        let ref = VideoClipRef(clip: 7, track: 5, start: 24 * frame, end: 96 * frame)
        let select = json(["clips": .array([.integer(7)])])
        func ids(_ action: VideoMenuAction) -> [String] { action.commands(selection: ref).map(\.id) }
        func params(_ action: VideoMenuAction) -> [VideoJSON] { action.commands(selection: ref).map { json($0.params) } }

        XCTAssertEqual(VideoMenuAction.allCases, [.cut, .copy, .paste, .duplicate, .delete, .split, .askSenko])
        XCTAssertEqual(ids(.cut), ["timeline.select", "edit.cut"])
        XCTAssertEqual(params(.cut), [select, json([:])])
        XCTAssertEqual(ids(.copy), ["timeline.select", "edit.copy"])
        XCTAssertEqual(params(.copy), [select, json([:])])
        XCTAssertEqual(ids(.paste), ["edit.paste"])
        XCTAssertEqual(params(.paste), [json([:])])
        // A copy of the clip right after it on its track (one "Copy (Insert)" step); FilmCraft's edit.duplicate copies a
        // Project-panel item instead.
        XCTAssertEqual(ids(.duplicate), ["timeline.move"])
        XCTAssertEqual(params(.duplicate), [json(["moves": .array([.object(["clip": .integer(7), "track": .integer(5), "time": .integer(96 * frame)])]),
                                                  "insert": .bool(true), "copy": .bool(true)])])
        XCTAssertEqual(ids(.delete), ["edit.clear"])
        XCTAssertEqual(params(.delete), [json(["clips": .array([.integer(7)])])])
        XCTAssertEqual(ids(.split), ["timeline.select", "sequence.addEdit"])
        XCTAssertEqual(params(.split), [select, json([:])])
        XCTAssertEqual(VideoMenuAction.allCases.filter(\.isDestructive), [.delete])
        XCTAssertEqual(Set(VideoMenuAction.menuOrder), Set(VideoMenuAction.allCases))

        XCTAssertEqual(VideoContextAction.allCases, [.split, .trim, .speed, .volume, .effects, .duplicate, .delete, .askSenko])
        for action in VideoContextAction.allCases {
            let sent = action.commands(selection: ref).map { [VideoJSON.string($0.id), json($0.params)] }
            if let menu = action.menuAction {
                XCTAssertNil(action.form, action.rawValue)
                XCTAssertEqual(sent, menu.commands(selection: ref).map { [VideoJSON.string($0.id), json($0.params)] }, action.rawValue)
            } else {
                XCTAssertTrue(sent.isEmpty, action.rawValue)
            }
        }
        XCTAssertEqual(VideoContextAction.split.menuAction, .split)
        XCTAssertEqual(VideoContextAction.duplicate.menuAction, .duplicate)
        XCTAssertEqual(VideoContextAction.delete.menuAction, .delete)
        XCTAssertNil(VideoContextAction.trim.form, "its row takes the bar's place")
        XCTAssertEqual(VideoContextAction.speed.form, "clip.speedDuration")
        XCTAssertEqual(VideoContextAction.volume.form, "clip.audioGain")
        XCTAssertEqual(VideoContextAction.effects.form, "effects.apply")
        XCTAssertEqual(VideoContextAction.allCases.filter(\.isDestructive), [.delete])
        for action in VideoContextAction.allCases { XCTAssertFalse(action.symbol.isEmpty) }
        for action in VideoMenuAction.allCases { XCTAssertFalse(action.symbol.isEmpty) }
    }

    func testPasteDisabledUntilCopy() {
        let model = makeModel()
        let ref = try! XCTUnwrap(model.selectedClipRef)
        XCTAssertEqual(ref, VideoClipRef(clip: 1, track: 5, start: 0, end: 144 * frame))
        XCTAssertFalse(model.clipActionEnabled(.paste, ref), "nothing cut or copied yet")
        XCTAssertTrue(model.clipActionEnabled(.copy, ref))
        // Paste while disabled sends nothing.
        model.performClipAction(.paste, ref)
        XCTAssertTrue(steps.isEmpty)
        model.performClipAction(.copy, ref)
        XCTAssertEqual(steps.map(\.id), ["timeline.select", "edit.copy"])
        XCTAssertTrue(model.clipActionEnabled(.paste, ref), "after a copy")
        steps = []
        model.performClipAction(.paste, ref)
        XCTAssertEqual(steps.map(\.id), ["edit.paste"])
        // A project opening starts a new session: Paste waits again. Cut fills it too.
        model.resetPreview()
        XCTAssertFalse(model.clipActionEnabled(.paste, ref))
        model.performClipAction(.cut, ref)
        XCTAssertTrue(model.clipActionEnabled(.paste, ref), "after a cut")
    }

    /// Split needs the playhead inside the clip; busy or recording disables the bar and the menus; forms need their command.
    func testGating() {
        let model = makeModel(playhead: 0)
        model.setProjectIDForTesting(UUID())
        let ref = try! XCTUnwrap(model.selectedClipRef)
        XCTAssertFalse(model.clipActionEnabled(.split, ref), "the playhead at the clip's start")
        XCTAssertFalse(model.contextActionEnabled(.split, ref))
        model.snapshot = makeModel(playhead: 60).snapshot
        XCTAssertTrue(model.contextActionEnabled(.split, ref))
        for action in VideoContextAction.allCases { XCTAssertTrue(model.contextActionEnabled(action, ref), action.rawValue) }
        model.busy = true
        // Ask Senko only shows its panel, so it stays reachable while work runs (testAskActionsMapToOpenAsk).
        for action in VideoContextAction.allCases where !action.opensAsk { XCTAssertFalse(model.contextActionEnabled(action, ref), "busy: \(action.rawValue)") }
        for action in VideoMenuAction.allCases where !action.opensAsk { XCTAssertFalse(model.clipActionEnabled(action, ref), "busy: \(action.rawValue)") }
        model.performClipAction(.delete, ref)
        XCTAssertTrue(steps.isEmpty, "nothing sent while busy")
        model.busy = false
        model.recordingSince = Date()
        XCTAssertFalse(model.contextActionEnabled(.delete, ref), "recording")
        model.openClipMenu(1, preview: false)
        XCTAssertNil(model.clipMenu, "no menu while recording")
        model.recordingSince = nil
        model.openClipMenu(1, preview: false)
        XCTAssertEqual(model.clipMenu, VideoClipMenuTarget(clip: 1, preview: false))
        // An action closes the menu; Delete is one command.
        model.performClipAction(.delete, ref)
        XCTAssertNil(model.clipMenu)
        XCTAssertEqual(steps.map(\.id), ["edit.clear"])
        model.commands = []
        XCTAssertFalse(model.contextActionEnabled(.speed, ref), "no form without its command")
    }

    /// While an action's commands are on their way, the bar and the menus wait: a second tap sends nothing.
    func testPendingBlocksSecondAction() {
        let model = makeModel()
        let ref = try! XCTUnwrap(model.selectedClipRef)
        model.clipActionPending = true
        XCTAssertFalse(model.clipActionEnabled(.duplicate, ref))
        XCTAssertFalse(model.contextActionEnabled(.delete, ref))
        model.performClipAction(.duplicate, ref)
        XCTAssertTrue(steps.isEmpty)
        model.clipActionPending = false
        model.performClipAction(.cut, ref)
        XCTAssertEqual(steps.map(\.id), ["timeline.select", "edit.cut"], "both steps in one call")
        XCTAssertFalse(model.clipActionPending)
    }

    /// The timeline toolbar's clip actions (wide): Split, Duplicate and Delete, live only with a clip selected, nothing
    /// locking the clips (a form, Ask Senko holding the editor) and no work running. They send the context bar's commands.
    func testClipActionsDisabledWithoutSelectionOrWhenLocked() {
        typealias Rules = VideoTimelineToolbarRules
        XCTAssertEqual(Rules.clipActions, [.split, .duplicate, .delete])
        XCTAssertTrue(Rules.clipActionsEnabled(selected: true, locked: false, busy: false))
        XCTAssertFalse(Rules.clipActionsEnabled(selected: false, locked: false, busy: false), "nothing selected")
        XCTAssertFalse(Rules.clipActionsEnabled(selected: true, locked: true, busy: false), "locked")
        XCTAssertFalse(Rules.clipActionsEnabled(selected: true, locked: false, busy: true), "busy")
        XCTAssertFalse(Rules.clipActionsEnabled(selected: false, locked: true, busy: true))
        let ref = VideoClipRef(clip: 7, track: 5, start: 24 * frame, end: 96 * frame)
        for action in Rules.clipActions {
            XCTAssertNil(action.form, action.rawValue)
            XCTAssertFalse(action.commands(selection: ref).isEmpty, action.rawValue)
        }
    }

    /// A clip action ends a title typing session first (its text is sent before the action's commands).
    func testActionEndsTitleTyping() {
        let model = makeModel()
        let ref = try! XCTUnwrap(model.selectedClipRef)
        model.beginTitleTyping(VideoTitleTarget(clip: 1, layer: 0), text: "Senko", inline: true)
        model.typeTitle("Senko!")
        model.performClipAction(.duplicate, ref)
        XCTAssertNil(model.titleEditing)
        XCTAssertEqual(steps.map(\.id), ["graphics.setText", "timeline.move"])
    }
}
