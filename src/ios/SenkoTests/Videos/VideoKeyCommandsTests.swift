import XCTest
import UIKit
@testable import Senko

/// V4 hardware keyboard: the table mirrors src/shared/videos/ui/shortcuts.json (Android reads it too), every key passes
/// while a text field has the keys, editing keys are swallowed while blocked, and each key sends its one command.
@MainActor
final class VideoKeyCommandsTests: XCTestCase {
    /// 24 fps: one frame is 10 584 000 000 ticks.
    private let frame: Int64 = 10_584_000_000
    private var steps: [(id: String, params: [String: VideoJSON])] = []

    /// The matte (clip 1, 0–144 frames on V1) selected (or nothing), the playhead at `playhead`; engine calls recorded.
    private func makeModel(playhead: Int64 = 12, selected: Bool = true, fps: Int64 = 24, extra: [String: VideoJSON] = [:]) -> VideosModel {
        steps = []
        let model = VideosModel()
        model.previewCalls = VideoPreviewCalls(overlays: { _ in .object(["items": .array([])]) }, run: { [weak self] in self?.steps += $0 })
        var snapshot: [String: VideoJSON] = [
            "revision": .integer(1), "canUndo": .bool(true), "canRedo": .bool(false),
            "sequence": .object([
                "playhead": .integer(playhead * frame), "durationFrames": .integer(144),
                "selection": .array(selected ? [.integer(1)] : []),
                "settings": .object(["width": .integer(1280), "height": .integer(720), "frame_rate": .object(["num": .integer(fps), "den": .integer(1)])]),
                "video": .array([.object(["id": .integer(5), "transitions": .array([]), "items": .array([
                    .object(["clip": .integer(1), "start": .integer(0), "end": .integer(144 * frame), "startFrame": .integer(0), "durationFrames": .integer(144)]),
                ])])]),
                "audio": .array([])])]
        for (key, value) in extra { snapshot[key] = value }
        model.snapshot = .object(snapshot)
        model.frame = playhead
        model.open = true
        return model
    }

    // MARK: Table

    func testShortcutTableMatchesSharedJSON() throws {
        let json = try SlidesSharedCases.json("shared/videos/ui/shortcuts.json")
        let rows = json["shortcuts"].array
        XCTAssertEqual(rows.count, VideoShortcutAction.allCases.count)
        let expected = rows.map { row in
            [row["id"].text, row["keys"].array.map(\.text).joined(separator: " "), String(row["editing"].flag), String(row["repeats"].flag),
             row["title"].text]
        }
        let actual = VideoShortcuts.all.map { item in
            [item.action.rawValue, item.keys.map(\.spec).joined(separator: " "), String(item.action.editing), String(item.action.repeats), item.title]
        }
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(VideoShortcuts.all.map(\.action), VideoShortcutAction.allCases, "one row per action, in the enum's order")

        // The brief's table.
        func keys(_ action: VideoShortcutAction) -> [String] { VideoShortcuts.all.first { $0.action == action }?.keys.map(\.spec) ?? [] }
        XCTAssertEqual(keys(.playPause), ["space"])
        XCTAssertEqual(keys(.split), ["s", "primary+b"])
        XCTAssertEqual(keys(.clearInOut), ["alt+x"])
        XCTAssertEqual(keys(.redo), ["primary+shift+z"])
        XCTAssertEqual(keys(.delete), ["backspace", "delete"])
        XCTAssertEqual(keys(.secondBack), ["shift+left"])
        XCTAssertEqual(Set(VideoShortcutAction.allCases.filter(\.editing)), [.split, .markIn, .markOut, .clearInOut, .delete])
        XCTAssertEqual(Set(VideoShortcutAction.allCases.filter(\.repeats)),
                       [.stepBackJ, .frameBack, .frameForward, .secondBack, .secondForward, .undo, .redo, .zoomIn, .zoomOut])

        XCTAssertEqual(VideoShortcuts.match(key: "s", modifiers: []), .split)
        XCTAssertEqual(VideoShortcuts.match(key: "b", modifiers: [.primary]), .split)
        XCTAssertEqual(VideoShortcuts.match(key: "z", modifiers: [.primary, .shift]), .redo)
        XCTAssertEqual(VideoShortcuts.match(key: "delete", modifiers: []), .delete)
        XCTAssertEqual(VideoShortcuts.match(key: "x", modifiers: [.alt]), .clearInOut)
        XCTAssertNil(VideoShortcuts.match(key: "x", modifiers: []))
        XCTAssertNil(VideoShortcuts.match(key: "s", modifiers: [.primary]))

        // One key command per key but ⌦ (UIKit can't name it; `pressesBegan` reads it). Space is " " (Photos' rule); the
        // first key of an action and every ⌘ chord are listed with the localized title, other alternates hidden.
        let commands = VideoKeyCommandHost.HostView.shortcutKeyCommands()
        let keyed = VideoShortcuts.all.flatMap { item in item.keys.enumerated().map { (item, $0.offset, $0.element) } }.filter { $0.2.key != "delete" }
        XCTAssertEqual(commands.count, keyed.count)
        for (command, (item, index, key)) in zip(commands, keyed) {
            XCTAssertEqual(command.propertyList as? String, item.action.rawValue, key.spec)
            XCTAssertEqual(command.input, VideoKeyCommandHost.HostView.input(key.key), key.spec)
            XCTAssertEqual(command.modifierFlags, OfficeKeyCommands.flags(key.modifiers), key.spec)
            XCTAssertEqual(command.repeatBehavior, item.action.repeats ? .repeatable : .nonRepeatable, key.spec)
            if VideoShortcuts.isHidden(key, index: index) {
                XCTAssertNil(command.discoverabilityTitle, key.spec)
                XCTAssertTrue(command.attributes.contains(.hidden), key.spec)
            } else {
                XCTAssertEqual(command.discoverabilityTitle, String(localized: String.LocalizationValue(item.title)), key.spec)
            }
        }
        XCTAssertEqual(VideoKeyCommandHost.HostView.input("space"), " ")
        XCTAssertEqual(VideoKeyCommandHost.HostView.input("left"), UIKeyCommand.inputLeftArrow)
        XCTAssertTrue(commands.contains { $0.input == "b" && $0.modifierFlags == .command && $0.discoverabilityTitle != nil }, "⌘B is in the ⌘ overlay")

        // docs/design/videos-ios/shortcuts.md lists every id.
        var dir = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
        while dir.path != "/", !FileManager.default.fileExists(atPath: dir.appendingPathComponent("docs/design/videos-ios").path) {
            dir = dir.deletingLastPathComponent()
        }
        let doc = try String(contentsOf: dir.appendingPathComponent("docs/design/videos-ios/shortcuts.md"), encoding: .utf8)
        for item in VideoShortcuts.all { XCTAssertTrue(doc.contains("`\(item.action.rawValue)`"), "shortcuts.md lists \(item.action.rawValue)") }
    }

    // MARK: Outcome

    /// Brief name `shortcutPassesWhileTyping` (XCTest runs only `test…` methods).
    func testShortcutPassesWhileTyping() {
        for action in VideoShortcutAction.allCases {
            for blocked in [false, true] {
                XCTAssertEqual(VideoShortcuts.outcome(action, typing: true, editingBlocked: blocked, canUndo: true, canRedo: true, hasSelection: true),
                               .pass, action.rawValue)
            }
        }
        // The host: a focused text field on screen takes every key, and no key commands are offered meanwhile.
        let model = makeModel()
        let host = VideoKeyCommandHost.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        XCTAssertEqual(host.outcome(.split), .run)
        XCTAssertFalse(host.keyCommands?.isEmpty ?? true)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let scene else { return XCTFail("no window scene") }
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        let field = UITextField(frame: CGRect(x: 10, y: 20, width: 200, height: 40))
        root.view.addSubview(field)
        root.view.addSubview(host)
        XCTAssertTrue(field.becomeFirstResponder())
        XCTAssertEqual(host.keyCommands?.count ?? 0, 0)
        for action in VideoShortcutAction.allCases { XCTAssertEqual(host.outcome(action), .pass, action.rawValue) }
        XCTAssertFalse(host.perform(.split))
        XCTAssertTrue(steps.isEmpty, "nothing reached the engine")
    }

    func testEditingSwallowedWhileFormOpen() {
        for action in VideoShortcutAction.allCases {
            let outcome = VideoShortcuts.outcome(action, typing: false, editingBlocked: true, canUndo: true, canRedo: true, hasSelection: true)
            XCTAssertEqual(outcome, action.editing ? .swallow : .run, action.rawValue)
        }
        XCTAssertEqual(VideoShortcuts.outcome(.undo, typing: false, editingBlocked: false, canUndo: false, canRedo: true, hasSelection: true), .swallow)
        XCTAssertEqual(VideoShortcuts.outcome(.redo, typing: false, editingBlocked: false, canUndo: true, canRedo: false, hasSelection: true), .swallow)

        // The model: a form (or Editing tools) open blocks the editing keys; playback and zoom keys still run.
        let model = makeModel()
        XCTAssertFalse(model.editingBlocked)
        model.selectedCommand = VideoCommand(id: "effects.apply", label: "Effects", supported: true, enabled: true, reason: nil, fields: [])
        XCTAssertTrue(model.formOpen)
        XCTAssertTrue(model.editingBlocked)
        XCTAssertEqual(model.shortcutOutcome(.split, typing: false), .swallow)
        XCTAssertEqual(model.shortcutOutcome(.markIn, typing: false), .swallow)
        XCTAssertEqual(model.shortcutOutcome(.delete, typing: false), .swallow)
        XCTAssertEqual(model.shortcutOutcome(.frameForward, typing: false), .run)
        XCTAssertEqual(model.shortcutOutcome(.undo, typing: false), .run, "Undo follows the header's button, which a form leaves enabled")
        model.selectedCommand = nil
        model.toolsOpen = true
        XCTAssertEqual(model.shortcutOutcome(.split, typing: false), .swallow)
        model.toolsOpen = false
        model.busy = true
        XCTAssertEqual(model.shortcutOutcome(.split, typing: false), .swallow)
        XCTAssertEqual(model.shortcutOutcome(.undo, typing: false), .swallow, "the header's Undo is disabled while busy")
        model.busy = false
        model.recordingSince = Date()
        XCTAssertEqual(model.shortcutOutcome(.clearInOut, typing: false), .swallow)
        model.recordingSince = nil
        model.performShortcut(.split)
        XCTAssertEqual(steps.map(\.id), ["sequence.addEdit"])
    }

    func testDeleteWithoutSelectionPasses() {
        XCTAssertEqual(VideoShortcuts.outcome(.delete, typing: false, editingBlocked: false, canUndo: true, canRedo: true, hasSelection: false), .pass)
        XCTAssertEqual(VideoShortcuts.outcome(.delete, typing: false, editingBlocked: false, canUndo: true, canRedo: true, hasSelection: true), .run)
        let model = makeModel(selected: false)
        XCTAssertEqual(model.shortcutOutcome(.delete, typing: false), .pass)
        let selected = makeModel()
        XCTAssertEqual(selected.shortcutOutcome(.delete, typing: false), .run)
        selected.performShortcut(.delete)
        XCTAssertEqual(steps.map(\.id), ["edit.clear"])
        XCTAssertEqual(steps.first.map { VideoJSON.object($0.params) }, .object(["clips": .array([.integer(1)])]))
    }

    func testSecondStepUsesSequenceFps() {
        XCTAssertEqual(VideoShortcuts.stepFrames(.secondForward, fps: 25), 25)
        XCTAssertEqual(VideoShortcuts.stepFrames(.secondBack, fps: 25), -25)
        XCTAssertEqual(VideoShortcuts.stepFrames(.frameForward, fps: 25), 1)
        XCTAssertEqual(VideoShortcuts.stepFrames(.frameBack, fps: 25), -1)
        XCTAssertEqual(VideoShortcuts.stepFrames(.stepBackJ, fps: 25), -1)
        XCTAssertNil(VideoShortcuts.stepFrames(.split, fps: 25))
        XCTAssertEqual(makeModel(fps: 25).shortcutStepFrames(.secondForward), 25)
        XCTAssertEqual(makeModel(fps: 30).shortcutStepFrames(.secondBack), -30)
    }

    /// The host's own key commands run their action (what a press delivers): S splits once, ⌫ deletes, a held ⌘Z's
    /// second delivery by the menu's Edit › Undo within 0.25 s is dropped, and a swallowed key is still taken.
    func testKeyCommandsRunThroughHost() {
        let model = makeModel()
        let host = VideoKeyCommandHost.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        let commands = VideoKeyCommandHost.HostView.shortcutKeyCommands()
        func command(_ input: String, _ flags: UIKeyModifierFlags = []) -> UIKeyCommand? {
            commands.first { $0.input == input && $0.modifierFlags == flags }
        }
        let split = command("s")
        XCTAssertNotNil(split)
        XCTAssertTrue(host.canPerformAction(#selector(VideoKeyCommandHost.HostView.performVideoShortcut(_:)), withSender: split))
        host.performVideoShortcut(split)
        XCTAssertEqual(steps.map(\.id), ["sequence.addEdit"])
        host.performVideoShortcut(command("\u{8}"))
        XCTAssertEqual(steps.map(\.id), ["sequence.addEdit", "edit.clear"])
        typealias Host = VideoKeyCommandHost.HostView
        let last = (action: VideoShortcutAction.undo, path: Host.Path.keyCommand, time: 10.0)
        XCTAssertTrue(Host.isSecondDelivery(.undo, via: .standardAction, last: last, now: 10.1))
        XCTAssertFalse(Host.isSecondDelivery(.undo, via: .keyCommand, last: last, now: 10.1), "a held key's repeat runs")
        XCTAssertFalse(Host.isSecondDelivery(.undo, via: .standardAction, last: last, now: 11))
        // A form open: S is taken (so it never reaches the system) and runs nothing.
        model.toolsOpen = true
        XCTAssertTrue(host.canPerformAction(#selector(VideoKeyCommandHost.HostView.performVideoShortcut(_:)), withSender: split))
        XCTAssertTrue(host.perform(.split))
        XCTAssertEqual(steps.count, 2)
        // Nothing selected: ⌫ passes on.
        let empty = makeModel(selected: false)
        host.model = empty
        XCTAssertFalse(host.canPerformAction(#selector(VideoKeyCommandHost.HostView.performVideoShortcut(_:)), withSender: command("\u{8}")))
        XCTAssertFalse(host.perform(.delete))
    }

    /// Every key command the host offers runs its action through `performVideoShortcut` (what a press delivers), each on a
    /// fresh editor: the engine step it sends, or its effect on the model. ⌦ (`pressesBegan` only) is checked by hand.
    func testEveryKeyCommandDispatches() throws {
        let marked: [String: VideoJSON] = ["inPoint": .integer(24 * frame), "outPoint": .null, "canRedo": .bool(true)]
        let selector = #selector(VideoKeyCommandHost.HostView.performVideoShortcut(_:))
        var covered = Set<VideoShortcutAction>()
        for command in VideoKeyCommandHost.HostView.shortcutKeyCommands() {
            let action = try XCTUnwrap((command.propertyList as? String).flatMap(VideoShortcutAction.init(rawValue:)))
            let name = "\(action.rawValue) (\(command.input ?? ""))"
            let model = makeModel(playhead: 60, extra: marked)
            if action == .pause { _ = model.playback.begin(at: 60) }
            if action == .zoomFit { model.setTimelineZoom(4, keepingFrameAt: 60) }
            let host = VideoKeyCommandHost.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
            host.model = model
            XCTAssertTrue(host.canPerformAction(selector, withSender: command), name)
            host.performVideoShortcut(command)
            func sent(_ id: String, _ params: [String: VideoJSON] = [:]) {
                XCTAssertEqual(steps.map(\.id), [id], name)
                XCTAssertEqual(steps.first.map { VideoJSON.object($0.params) }, .object(params), name)
            }
            switch action {
            case .playPause, .play: XCTAssertTrue(model.isPlaying, name)
            case .pause: XCTAssertFalse(model.isPlaying, name)
            case .stepBackJ, .frameBack: sent("playhead.step", ["frames": .integer(-1)])
            case .frameForward: sent("playhead.step", ["frames": .integer(1)])
            case .secondBack: sent("playhead.step", ["frames": .integer(-24)])
            case .secondForward: sent("playhead.step", ["frames": .integer(24)])
            case .split: sent("sequence.addEdit")
            case .markIn: sent("markers.markIn", ["time": .integer(60 * frame), "target": .string("program")])
            case .markOut: sent("markers.markOut", ["time": .integer(60 * frame), "target": .string("program")])
            case .clearInOut: sent("markers.clearInOut", ["target": .string("program")])
            case .undo: sent("edit.undo")
            case .redo: sent("edit.redo")
            case .delete: sent("edit.clear", ["clips": .array([.integer(1)])])
            case .zoomIn: XCTAssertEqual(model.timelineZoom, 2, name); XCTAssertTrue(steps.isEmpty, name)
            case .zoomOut: XCTAssertEqual(model.timelineZoom, 0.5, name); XCTAssertTrue(steps.isEmpty, name)
            case .zoomFit: XCTAssertEqual(model.timelineZoom, 1, name); XCTAssertTrue(steps.isEmpty, name)
            }
            if model.isPlaying { _ = model.playback.stop() }
            covered.insert(action)
        }
        XCTAssertEqual(covered, Set(VideoShortcutAction.allCases), "every action has a key command")

        // Edit › Undo / Redo (standard actions): the host is their target while they would run, and they run once.
        let model = makeModel(extra: marked)
        let host = VideoKeyCommandHost.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        let undo = #selector(VideoKeyCommandHost.HostView.undo(_:)), redo = #selector(VideoKeyCommandHost.HostView.redo(_:))
        XCTAssertTrue(host.target(forAction: undo, withSender: nil) as? UIView === host)
        XCTAssertTrue(host.target(forAction: redo, withSender: nil) as? UIView === host)
        host.undo(nil)
        XCTAssertEqual(steps.map(\.id), ["edit.undo"])
        let busy = makeModel(extra: marked)
        busy.busy = true
        host.model = busy
        XCTAssertNil(host.target(forAction: undo, withSender: nil), "the header's Undo is disabled while busy: no target")
    }

    /// While a title is typed the host never reclaims the keys; once the session ends it does.
    func testNoReclaimWhileTypingTitle() async throws {
        let model = makeModel()
        model.titleEditing = VideoTitleEditing(target: VideoTitleTarget(clip: 1, layer: 0), session: 1, text: "Hi", sent: "Hi", inline: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        let host = VideoKeyCommandHost.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        window.rootViewController?.view.addSubview(host)   // didMoveToWindow asks for a reclaim
        host.reclaim()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(host.isFirstResponder, "typing keeps the keys")
        model.titleEditing = nil
        host.reclaim()
        for _ in 0..<40 where !host.isFirstResponder { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(host.isFirstResponder)
    }

    // MARK: Commands

    /// I and O mark the program at the playhead (ticks); ⌥X clears both, and does nothing when nothing is marked.
    func testMarksSendProgramTimes() {
        let model = makeModel(playhead: 12)
        model.performShortcut(.markIn)
        model.performShortcut(.markOut)
        XCTAssertEqual(steps.map(\.id), ["markers.markIn", "markers.markOut"])
        let expected = VideoJSON.object(["time": .integer(12 * frame), "target": .string("program")])
        XCTAssertEqual(steps.map { VideoJSON.object($0.params) }, [expected, expected])
        model.performShortcut(.clearInOut)
        XCTAssertEqual(steps.count, 2, "nothing marked: nothing to clear")
        let marked = makeModel(extra: ["inPoint": .integer(24 * frame), "outPoint": .null])
        marked.performShortcut(.clearInOut)
        XCTAssertEqual(steps.map(\.id), ["markers.clearInOut"])
        XCTAssertEqual(steps.first.map { VideoJSON.object($0.params) }, .object(["target": .string("program")]))
        XCTAssertEqual(marked.inOutFrames.in, 24)
        XCTAssertNil(marked.inOutFrames.out)
    }

    /// ⌘= / ⌘− double and halve the zoom keeping the playhead's distance from the leading edge; ⌘0 fits.
    func testZoomKeysKeepThePlayhead() {
        let model = makeModel(playhead: 60)
        model.timelineLeadingFrame = 40
        let request = model.timelineScrollRequest
        model.performShortcut(.zoomIn)
        XCTAssertEqual(model.timelineZoom, 2)
        XCTAssertEqual(model.timelineLeadingFrame, 50, "60 − (60 − 40) × 1 / 2")
        XCTAssertGreaterThan(model.timelineScrollRequest, request, "the timeline scrolls to the new leading frame")
        model.performShortcut(.zoomOut)
        XCTAssertEqual(model.timelineZoom, 1)
        model.performShortcut(.zoomIn)
        model.performShortcut(.zoomIn)
        XCTAssertEqual(model.timelineZoom, 4)
        model.performShortcut(.zoomFit)
        XCTAssertEqual(model.timelineZoom, 1)
        XCTAssertTrue(steps.isEmpty, "zoom is view state")
    }
}
