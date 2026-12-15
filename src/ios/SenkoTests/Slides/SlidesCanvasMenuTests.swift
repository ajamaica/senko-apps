import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The canvas's object menu as UIKit gets it (spec §5.2): ids, words, the standard Paste, Delete destructive, states from
/// the engine; no menu while a draw tool is on; the input view's interaction follows it. Android twin: SlidesFlowTest's menu tests.
@MainActor
final class SlidesCanvasMenuTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    private func flatten(_ elements: [UIMenuElement]) -> [UIMenuElement] {
        elements.flatMap { ($0 as? UIMenu).map { [$0] + flatten($0.children) } ?? [$0] }
    }

    /// Every element carries its id, the Paste UICommand and the Arrange UIMenu included: UIMenuElement conforms to
    /// UIAccessibilityIdentification in the iOS 27 SDK, so XCUITest reaches all of them (pre-flight C2).
    func testTheElementsCarryTheirIdsWordsAndStates() async throws {
        let model = try await hosting.model(textBox: true)
        let elements = SlidesCanvasMenu.elements(SlideContextMenu.items(kind: .shape, onObject: true), model: model, router: SlidesRouter())
        let all = flatten(elements)
        XCTAssertEqual(all.map(\.accessibilityIdentifier), ["slides.menu.cut", "slides.menu.copy", "slides.menu.paste", "slides.menu.duplicate",
                                                           "slides.menu.delete", "slides.menu.arrange", "slides.menu.front", "slides.menu.forward",
                                                           "slides.menu.backward", "slides.menu.back", "slides.menu.group", "slides.menu.ungroup",
                                                           "slides.menu.edittext", "slides.menu.alttext", "slides.menu.asksenko"])
        let actions = all.compactMap { $0 as? UIAction }
        XCTAssertEqual(actions.map(\.title), ["Cut", "Copy", "Duplicate", "Delete", "Bring to Front", "Bring Forward", "Send Backward", "Send to Back",
                                             "Group", "Ungroup", "Edit Text", "Alt Text", "Ask Senko"])
        let paste = try XCTUnwrap(all.compactMap { $0 as? UICommand }.first, "Paste is the menu's one UICommand")
        XCTAssertEqual(paste.action, #selector(UIResponderStandardEditActions.paste(_:)), "the standard paste: no Allow Paste question")
        XCTAssertEqual(paste.title, "Paste")
        let arrange = try XCTUnwrap(elements.compactMap { $0 as? UIMenu }.first)
        XCTAssertEqual(arrange.title, "Arrange")
        XCTAssertEqual(arrange.accessibilityIdentifier, "slides.menu.arrange")
        XCTAssertTrue(actions.first { $0.accessibilityIdentifier == "slides.menu.delete" }!.attributes.contains(.destructive))
        XCTAssertFalse(actions.first { $0.accessibilityIdentifier == "slides.menu.cut" }!.attributes.contains(.disabled), "a selected box can be cut")
        // States are the engine's own (the engine enables Ungroup for a lone box, as the ribbon's Arrange ▾ shows it).
        for item in actions {
            guard let action = SlideContextMenu.Action.allCases.first(where: { $0.id == item.accessibilityIdentifier }),
                  let command = action.command else { continue }
            XCTAssertEqual(item.attributes.contains(.disabled), !model.enabled(command), action.rawValue)
        }
        // While a task runs nothing can run: every engine item is disabled (Edit Text too).
        model.busy = true
        let busy = flatten(SlidesCanvasMenu.elements(SlideContextMenu.items(kind: .shape, onObject: true), model: model, router: SlidesRouter()))
        model.busy = false
        XCTAssertEqual(busy.compactMap { ($0 as? UIAction).flatMap { $0.attributes.contains(.disabled) ? nil : $0.accessibilityIdentifier } }, [],
                       "a busy model disables every item")
        for action in SlideContextMenu.Action.allCases { XCTAssertNotNil(UIImage(systemName: SlidesCanvasMenu.symbol(action)), action.rawValue) }
        XCTAssertNotNil(actions.first { $0.accessibilityIdentifier == "slides.menu.asksenko" }?.image, "Ask Senko shows the Senko mark")
    }

    func testNoMenuWhileDrawing() async throws {
        let model = try await hosting.model(textBox: true)
        XCTAssertNotNil(SlidesCanvasMenu.configuration(model: model, router: SlidesRouter(), at: CGPoint(x: 10, y: 10), tolerance: 4, presses: .init()))
        model.touchTool = SlideCanvas.Tool.pen.touchTool
        XCTAssertNil(SlidesCanvasMenu.configuration(model: model, router: SlidesRouter(), at: CGPoint(x: 10, y: 10), tolerance: 4, presses: .init()),
                     "a long press while drawing is ink, not a menu")
        let view = SlidesCanvasInputView(frame: .zero)
        XCTAssertTrue(view.hasMenuInteraction)
        view.menuEnabled = false
        XCTAssertFalse(view.hasMenuInteraction, "a draw tool removes the long-press interaction, so it can't cancel a stroke")
        view.menuEnabled = true
        XCTAssertTrue(view.hasMenuInteraction)
        XCTAssertTrue(view.accessibilityElementsHidden, "VoiceOver uses the canvas's object list instead")
    }

    /// Pre-flight D11 and review I2: a touch asks for the keys only when something else holds them (an ordinary touch, the
    /// host already holding them, changes no DeckScreen state), and it takes them only from the editor's own inputs (the
    /// speaker notes, a field in a sheet the editor presents) or from nothing — never from a text field elsewhere on screen.
    func testATouchTakesTheKeysOnlyFromTheEditor() throws {
        // The app's window: a composer under the editor, which is presented over it (not full screen, so the composer stays
        // on screen), with the slide's input view, its notes field and a sheet of its own.
        let app = UIViewController()
        let composer = UITextField(frame: CGRect(x: 10, y: 10, width: 200, height: 40))
        app.view.addSubview(composer)
        let window = hosting.host(EmptyView(), width: 800, height: 600)
        window.rootViewController = app
        hosting.settle(window)
        let editor = UIViewController()
        editor.modalPresentationStyle = .formSheet
        let input = SlidesCanvasInputView(frame: CGRect(x: 0, y: 100, width: 300, height: 200))
        let notes = UITextField(frame: CGRect(x: 0, y: 320, width: 300, height: 40))
        editor.view.addSubview(input)
        editor.view.addSubview(notes)
        app.present(editor, animated: false)
        hosting.settle(window)
        XCTAssertTrue(input.editorController === editor, "the editor is the outermost controller the canvas is in")
        let sheet = UIViewController()
        let field = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        sheet.view.addSubview(field)
        editor.present(sheet, animated: false)
        hosting.settle(window)

        XCTAssertEqual(DeckCanvas.touchReclaim(firstResponder: SlidesKeyCommandHost.HostView(frame: .zero), editor: editor), .none, "the host has them")
        XCTAssertEqual(DeckCanvas.touchReclaim(firstResponder: nil, editor: editor), .reclaim, "nothing has them")
        XCTAssertEqual(DeckCanvas.touchReclaim(firstResponder: notes, editor: editor), .resignAndReclaim, "the speaker notes are the editor's")
        XCTAssertEqual(DeckCanvas.touchReclaim(firstResponder: field, editor: editor), .resignAndReclaim, "so is a sheet it presents")
        XCTAssertEqual(DeckCanvas.touchReclaim(firstResponder: composer, editor: editor), .none, "a composer elsewhere keeps its keys")
        let offScreen = UITextField(frame: CGRect(x: -2048, y: -2048, width: 100, height: 40))
        app.view.addSubview(offScreen)
        XCTAssertEqual(DeckCanvas.touchReclaim(firstResponder: offScreen, editor: editor), .reclaim, "one off screen is free")
        editor.dismiss(animated: false)
        hosting.settle(window)

        // End to end, with real first responders: the composer keeps the keys and nothing is reclaimed …
        var reclaims = 0
        XCTAssertTrue(composer.becomeFirstResponder())
        DeckCanvas.touched(from: input, reclaim: { reclaims += 1 })
        XCTAssertTrue(composer.isFirstResponder, "a touch on the slide never takes a composer's keys")
        XCTAssertEqual(reclaims, 0)
        // … while the notes give them up and the host is asked to take them.
        XCTAssertTrue(notes.becomeFirstResponder())
        DeckCanvas.touched(from: input, reclaim: { reclaims += 1 })
        XCTAssertFalse(notes.isFirstResponder, "the notes gave the keys up")
        XCTAssertEqual(reclaims, 1)
        editor.dismiss(animated: false)
    }

    // MARK: The input view

    private final class Recorder {
        var phases: [SlidesCanvasInputView.Phase] = []
        var touches = 0
        var pans: [UIGestureRecognizer.State] = []
        var pastes = 0
    }

    private func inputView(_ recorder: Recorder) -> SlidesCanvasInputView {
        let view = SlidesCanvasInputView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        view.onStroke = { phase, _, _ in recorder.phases.append(phase) }
        view.onTouch = { _ in recorder.touches += 1 }
        view.onPan = { _, state in recorder.pans.append(state) }
        view.onPaste = { recorder.pastes += 1 }
        return view
    }

    /// Review M4/M5: one finger strokes; a second touch, the menu, a pan, a pinch or a cancelled touch ends the stroke
    /// without a gesture. Every touch that lands is a canvas touch, the second finger of a pan or pinch included.
    func testTheInputViewStrokesAndCancels() {
        let recorder = Recorder()
        let view = inputView(recorder)
        let finger = UITouch()
        view.touchesBegan([finger], with: nil)
        view.touchesMoved([finger], with: nil)
        view.touchesEnded([finger], with: nil)
        XCTAssertEqual(recorder.phases, [.began, .moved, .ended])

        recorder.phases = []
        view.touchesBegan([finger], with: nil)
        view.touchesBegan([UITouch()], with: nil)
        view.touchesEnded([finger], with: nil)
        XCTAssertEqual(recorder.phases, [.began, .cancelled], "a second finger cancels the stroke; its end commits nothing")
        XCTAssertEqual(recorder.touches, 3, "every touch is a canvas touch, the second finger of a pan or pinch too")

        recorder.phases = []
        view.touchesBegan([finger], with: nil)
        _ = view.contextMenuInteraction(view.menuInteraction, configurationForMenuAtLocation: .zero)
        XCTAssertEqual(recorder.phases, [.began, .cancelled], "the menu cancels the stroke")

        recorder.phases = []
        view.touchesBegan([finger], with: nil)
        view.pan(.began, by: .zero)
        XCTAssertEqual(recorder.phases, [.began, .cancelled], "a pan cancels the stroke")
        XCTAssertEqual(recorder.pans, [.began])

        recorder.phases = []
        view.touchesBegan([finger], with: nil)
        view.pinch(.began, scale: 1)
        XCTAssertEqual(recorder.phases, [.began, .cancelled], "a pinch cancels the stroke")

        recorder.phases = []
        view.touchesBegan([finger], with: nil)
        view.touchesCancelled([UITouch()], with: nil)
        XCTAssertEqual(recorder.phases, [.began], "another touch's cancel (a palm the system drops) leaves the stroke")
        view.touchesCancelled([finger], with: nil)
        XCTAssertEqual(recorder.phases, [.began, .cancelled])
        view.cancelStroke()
        XCTAssertEqual(recorder.phases, [.began, .cancelled], "no stroke, nothing to cancel")
    }

    /// Review M1 (palm rejection): a finger or palm landing while the Pencil draws is ignored; another touch of the
    /// stroke's own type cancels it; the Pencil starts a stroke even with a palm resting. Pan and pinch never count the Pencil.
    func testAPalmNeverCancelsThePencil() {
        typealias View = SlidesCanvasInputView
        XCTAssertEqual(View.start(tracking: .pencil, new: .direct, sameTypeDown: 1), .ignore, "a palm while the Pencil draws")
        XCTAssertEqual(View.start(tracking: .pencil, new: .direct, sameTypeDown: 2), .ignore, "two palms")
        XCTAssertEqual(View.start(tracking: .pencil, new: .pencil, sameTypeDown: 2), .cancel)
        XCTAssertEqual(View.start(tracking: .direct, new: .direct, sameTypeDown: 2), .cancel, "a second finger")
        XCTAssertEqual(View.start(tracking: nil, new: .pencil, sameTypeDown: 1), .track, "the Pencil with a palm resting")
        XCTAssertEqual(View.start(tracking: .direct, new: .pencil, sameTypeDown: 1), .replace,
                       "palm then Pencil: the palm's stroke ends and the Pencil's begins at once")
        XCTAssertEqual(View.start(tracking: nil, new: .direct, sameTypeDown: 1), .track)
        XCTAssertEqual(View.start(tracking: nil, new: .direct, sameTypeDown: 2), .cancel, "two fingers land together: no stroke")
        let view = SlidesCanvasInputView(frame: .zero)
        for recognizer in [view.panRecognizer!, view.pinchRecognizer!] as [UIGestureRecognizer] {
            XCTAssertFalse(recognizer.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.pencil.rawValue)), "\(recognizer)")
            XCTAssertTrue(recognizer.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.direct.rawValue)), "\(recognizer)")
        }
    }

    /// Review M2: two fingers pan while they pinch; the menu's long press runs alongside neither.
    func testPanAndPinchRunTogether() {
        let view = SlidesCanvasInputView(frame: .zero)
        XCTAssertTrue(view.gestureRecognizer(view.panRecognizer, shouldRecognizeSimultaneouslyWith: view.pinchRecognizer))
        XCTAssertTrue(view.gestureRecognizer(view.pinchRecognizer, shouldRecognizeSimultaneouslyWith: view.panRecognizer))
        XCTAssertFalse(view.gestureRecognizer(view.panRecognizer, shouldRecognizeSimultaneouslyWith: UILongPressGestureRecognizer()))
        XCTAssertTrue(view.panRecognizer.delegate === view && view.pinchRecognizer.delegate === view)
    }

    /// Review M4: the view's standard Paste follows `canPaste` and runs `onPaste`; the menu's Paste item follows the engine.
    func testPasteFollowsTheClipboard() async throws {
        let recorder = Recorder()
        let view = inputView(recorder)
        let paste = #selector(UIResponderStandardEditActions.paste(_:))
        view.canPaste = { false }
        XCTAssertFalse(view.canPerformAction(paste, withSender: nil))
        view.canPaste = { true }
        XCTAssertTrue(view.canPerformAction(paste, withSender: nil))
        view.paste(nil)
        XCTAssertEqual(recorder.pastes, 1)

        let model = try await hosting.model(textBox: true)
        func pasteItem() -> UICommand? {
            flatten(SlidesCanvasMenu.elements(SlideContextMenu.items(kind: .none, onObject: false), model: model, router: SlidesRouter()))
                .compactMap { $0 as? UICommand }.first
        }
        XCTAssertEqual(pasteItem()?.attributes.contains(.disabled), !model.enabled("edit.paste"))
        await model.command("edit.copy")
        XCTAssertNil(model.error)
        XCTAssertTrue(model.enabled("edit.paste"), "a copied box can be pasted")
        XCTAssertEqual(pasteItem()?.attributes.contains(.disabled), false, "…so the menu's Paste is on")
    }

    // MARK: The deferred menu

    /// Review M4: the deferred element's work, as the configuration wires it: the press selects through the engine, then
    /// the items are the new selection's (a box: its full menu; empty slide area: Paste only).
    func testTheDeferredMenuListsWhatThePressSelected() async throws {
        let model = try await hosting.model(textBox: true)
        let box = model.state["slide"]["shapes"].array.last!["box"].array.map(\.number)
        let centre = CGPoint(x: box[0] + box[2] / 2, y: box[1] + box[3] / 2)
        let presses = SlidesCanvasMenu.Presses(), other = SlidesCanvasMenu.Presses()
        let earlier = presses.press(), elsewhere = other.press()
        XCTAssertNotNil(SlidesCanvasMenu.configuration(model: model, router: SlidesRouter(), at: centre, tolerance: 4, presses: presses))
        XCTAssertFalse(earlier.isCurrent, "a configuration is a new press on its canvas")
        XCTAssertTrue(elsewhere.isCurrent, "…and leaves another canvas's press alone")
        let onBox = await SlidesCanvasMenu.load(model: model, router: SlidesRouter(), at: centre, tolerance: 4, press: presses.press())
        let onBoxIDs: [String] = flatten(onBox).compactMap(\.accessibilityIdentifier)
        XCTAssertTrue(onBoxIDs.contains("slides.menu.delete") && onBoxIDs.contains("slides.menu.edittext"), "\(onBoxIDs)")
        XCTAssertEqual(model.state["document"]["selection"]["text"], .null)
        let onEmpty = await SlidesCanvasMenu.load(model: model, router: SlidesRouter(), at: CGPoint(x: 1, y: 1), tolerance: 4, press: presses.press())
        XCTAssertEqual(onEmpty.map(\.accessibilityIdentifier), ["slides.menu.paste", "slides.menu.asksenko"])
        XCTAssertEqual(model.selected, [], "empty area selected nothing")
    }

    /// Review I1: a press whose wait is overtaken by a newer press, or by the menu ending, never selects; its menu is empty.
    func testAStalePressSelectsNothing() async throws {
        let model = try await hosting.model(textBox: true)
        let selected = model.selected
        XCTAssertFalse(selected.isEmpty)
        let presses = SlidesCanvasMenu.Presses()
        let overtakers: [(String, @MainActor () -> Void)] = [("a newer press", { presses.press() }),
                                                             ("the menu ending", { presses.invalidate() })]
        for (name, overtake) in overtakers {
            model.busy = true
            let token = presses.press()
            // A press on empty slide area: had it run, it would clear the selection.
            let task = Task { await SlidesCanvasMenu.load(model: model, router: SlidesRouter(), at: CGPoint(x: 1, y: 1), tolerance: 4, press: token) }
            try await Task.sleep(for: .milliseconds(100))
            overtake()
            model.busy = false
            let items = await task.value
            XCTAssertEqual(items.count, 0, name)
            XCTAssertEqual(model.selected, selected, "\(name): the stale press didn't touch the selection")
        }
        // A cancelled wait is stale too, and returns at once instead of spinning.
        model.busy = true
        let task = Task { await SlidesCanvasMenu.select(model: model, at: CGPoint(x: 1, y: 1), tolerance: 4) }
        task.cancel()
        let kind = await task.value
        model.busy = false
        XCTAssertNil(kind)
        XCTAssertEqual(model.selected, selected)
    }

    /// Review M3: when the model stays busy past the wait, the menu is Paste and Ask Senko only and nothing was selected.
    func testABusyModelPastTheWaitGivesPasteAndAskSenkoOnly() async throws {
        let model = try await hosting.model(textBox: true)
        let selected = model.selected
        model.busy = true
        let items = await SlidesCanvasMenu.load(model: model, router: SlidesRouter(), at: CGPoint(x: 1, y: 1), tolerance: 4,
                                                press: SlidesCanvasMenu.Presses().press(), timeout: .milliseconds(150))
        model.busy = false
        XCTAssertEqual(items.map(\.accessibilityIdentifier), ["slides.menu.paste", "slides.menu.asksenko"], "Paste and Ask Senko only")
        XCTAssertEqual(model.selected, selected, "no selectAt ran")
    }

    /// Ruling 25 + the Task 3 carry: the engine decides what a press selects; a press on a text box (which the engine's tap
    /// puts under a caret) leaves the box selected without the caret, so the menu's Cut, Copy and Delete act on the box,
    /// and the menu's Delete removes it. A press on empty slide area selects nothing and offers Paste only.
    func testAPressOnATextBoxSelectsTheBoxAndTheMenusDeleteRemovesIt() async throws {
        let model = try await hosting.model(textBox: true)
        let shapes = model.state["slide"]["shapes"].array
        let box = try XCTUnwrap(shapes.last)["box"].array.map(\.number)
        let emptyKind = await SlidesCanvasMenu.select(model: model, at: CGPoint(x: 1, y: 1), tolerance: 4)
        let empty = try XCTUnwrap(emptyKind, "a live press")
        XCTAssertNil(model.error)
        XCTAssertEqual(empty, SlideSelectionFormat.Kind.none, "empty area selects nothing")
        XCTAssertEqual(SlideContextMenu.items(kind: empty, onObject: empty != SlideSelectionFormat.Kind.none), [SlideContextMenu.Item(action: .paste), SlideContextMenu.Item(action: .askSenko)])

        let pressed = await SlidesCanvasMenu.select(model: model, at: CGPoint(x: box[0] + box[2] / 2, y: box[1] + box[3] / 2), tolerance: 4)
        let kind = try XCTUnwrap(pressed)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.state["document"]["selection"]["text"], .null, "no caret: the box itself is selected")
        XCTAssertEqual(model.selected, [shapes.last!["id"]])
        XCTAssertEqual(kind, .shape)
        let elements = flatten(SlidesCanvasMenu.elements(SlideContextMenu.items(kind: kind, onObject: true), model: model, router: SlidesRouter()))
        let delete = try XCTUnwrap(elements.first { $0.accessibilityIdentifier == "slides.menu.delete" } as? UIAction)
        XCTAssertFalse(delete.attributes.contains(.disabled), "Delete acts on the box")

        SlidesCanvasMenu.run(.delete, model: model, router: SlidesRouter())
        for _ in 0..<100 where model.state["slide"]["shapes"].array.count == shapes.count || model.busy {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.state["slide"]["shapes"].array.count, shapes.count - 1, "the menu's Delete removed the box")
        XCTAssertFalse(model.state["slide"]["shapes"].array.contains { $0["id"] == shapes.last!["id"] })
    }

    /// The input layer over the slide leaves VoiceOver's object list (and the UI tests' object ids) alone, and the slide
    /// box carries `slides.canvas.slide` without renaming the objects in it.
    func testTheSlideKeepsItsObjectIds() async throws {
        let model = try await hosting.model(textBox: true)
        let window = hosting.host(DeckCanvas(model: model), width: 800, height: 600)
        let ids = hosting.ids(in: window)
        let objects = model.state["slide"]["shapes"].array.map { "slides.canvas.object.\(Int($0["id"].number))" }
        XCTAssertFalse(objects.isEmpty)
        XCTAssertTrue(Set(objects).isSubset(of: ids), "the objects keep their ids: \(ids.sorted())")
        let slide = try XCTUnwrap(hosting.element("slides.canvas.slide", in: window), "\(ids.sorted())")
        // The slide box itself (16:9, inset in the area), not the whole canvas area: UI tests press points on it.
        let frame = slide.accessibilityFrame
        let frames = hosting.elements(in: window).filter { SlidesHosting.identifier($0)?.hasPrefix("slides.canvas") == true }
            .map { "\(SlidesHosting.identifier($0)!) \($0.accessibilityFrame)" }
        XCTAssertEqual(frame.width / max(1, frame.height), 16 / 9, accuracy: 0.05, "\(frames)")
        XCTAssertLessThan(frame.width, 800)
    }

    /// A press inside a multi-selection keeps it (so Group works from the menu); the engine isn't asked.
    func testAPressInsideAMultiSelectionKeepsIt() async throws {
        let model = try await hosting.model(textBox: true)
        await model.insertTextBox("Second")
        XCTAssertNil(model.error)
        let ids = model.state["slide"]["shapes"].array.suffix(2).map { $0["id"] }
        await model.command("edit.select", ["ids": .array(ids)])
        XCTAssertEqual(Set(model.selected), Set(ids))
        let box = model.state["slide"]["shapes"].array.last!["box"].array.map(\.number)
        let pressed = await SlidesCanvasMenu.select(model: model, at: CGPoint(x: box[0] + box[2] / 2, y: box[1] + box[3] / 2), tolerance: 4)
        let kind = try XCTUnwrap(pressed)
        XCTAssertEqual(Set(model.selected), Set(ids), "the multi-selection is kept")
        XCTAssertNotEqual(kind, SlideSelectionFormat.Kind.none)
        XCTAssertTrue(model.enabled("arrange.group"), "…so Group works from the menu")
    }
}
