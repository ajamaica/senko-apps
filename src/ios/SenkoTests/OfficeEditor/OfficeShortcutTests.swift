import UIKit
import XCTest
@testable import Senko

/// Phase 6 Task 4 (SPEC "Wide layout, ribbon, shortcuts and pointer" 7; plan rulings 9–12, 16 and 17;
/// Review Focus 2): every shortcut in `shortcuts/cases.json` (`OfficeShortcuts.all`) reaches the WordCraft page
/// through its own key command, or the standard action iPadOS's main menu binds, and does exactly what its
/// button does.
@MainActor
final class OfficeShortcutTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var windows: [UIWindow] = []
    private var documents: [String: Data] = [:]

    override func setUp() async throws {
        try requireEnglishStrings()
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
    }

    override func tearDown() async throws {
        windows.forEach { $0.isHidden = true }
        windows = []
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    // MARK: Fixture

    /// "Para one", "Para two", a 2 × 2 table (A B / C D) and an empty last paragraph.
    private static let fixture = "Para one\n\nPara two\n\n| A | B |\n|---|---|\n| C | D |\n\n"

    /// The `.docx` made from `markdown`, built once per test: every editor a test opens on the same text starts
    /// from the same bytes, each in a file of its own.
    private func document(_ markdown: String) async throws -> Data {
        if let built = documents[markdown] { return built }
        let built = try await WordCraftTestEditor.docx(markdown: markdown)
        documents[markdown] = built
        return built
    }

    /// `markdown` in the editor, its page shown and focused.
    private func open(_ markdown: String) async throws -> (OfficeEditorModel, DocsCanvasView) {
        let url = try store.create(title: "Doc", template: try await document(markdown))
        let model = try await WordCraftTestEditor.open(url, store: store)
        let (window, canvas) = WordCraftTestEditor.showCanvas(model)
        windows.append(window)
        XCTAssertTrue(canvas.becomeFirstResponder())
        await settle(model)
        return (model, canvas)
    }

    /// WordCraft's queued calls finish and the run loop turns.
    private func settle(_ model: OfficeEditorModel) async {
        await model.wordcraft?.idle()
        for _ in 0..<3 { spinRunLoop(0.01) }
        await model.wordcraft?.idle()
    }

    /// The fixture with the selection a shortcut acts on: "one⏎Para" across both body paragraphs.
    /// Undo gets one typed word first; Redo gets that word undone.
    private func openFixture(for command: OfficeCommand) async throws -> (OfficeEditorModel, DocsCanvasView) {
        let (model, canvas) = try await open(Self.fixture)
        let session = try XCTUnwrap(model.wordcraft)
        session.select(anchor: DocsPos(path: [0], off: 5), focus: DocsPos(path: [1], off: 4))
        await settle(model)
        // Each command gets something to act on, so a key that reaches nothing can fail (review I2):
        // Decrease Indent starts from an indented selection, Normal from Heading 1, Align Left from centered text.
        switch command {
        case .outdent: model.perform(.indent)
        case .alignLeft: model.perform(.alignCenter)
        case .normal: model.perform(.heading1)
        default: break
        }
        await settle(model)
        if command == .undo || command == .redo {
            session.select(anchor: DocsPos(path: [1], off: 4), focus: DocsPos(path: [1], off: 4))
            session.insert("Word")
            await settle(model)
            if command == .redo {
                model.perform(.undo)
                await settle(model)
            }
        }
        return (model, canvas)
    }

    /// What a shortcut or a button did.
    private struct Outcome: Equatable {
        var markdown: String
        var format: OfficeEditorModel.SelectionFormat
        var depthChange: Int
        var anchor: DocsPos
        var focus: DocsPos
        var findRequested: Bool
        var couldPerform: Bool
        var changedDocument: Bool
    }

    private func outcome(_ command: OfficeCommand, _ act: (OfficeEditorModel, DocsCanvasView) throws -> Void) async throws -> Outcome {
        let (model, canvas) = try await openFixture(for: command)
        let depth = model.undoDepth
        let could = model.canPerform(command)
        let before = try await WordCraftTestEditor.markdown(model)
        let formatBefore = model.format
        // Alignment and indents don't show in Markdown: WordCraft's revision says whether the document changed.
        let revisionBefore = model.wordcraft?.revision
        try act(model, canvas)
        await settle(model)
        let after = try await WordCraftTestEditor.markdown(model)
        let session = try XCTUnwrap(model.wordcraft)
        return Outcome(markdown: after, format: model.format, depthChange: model.undoDepth - depth, anchor: session.anchor,
                       focus: session.focus, findRequested: model.findRequested, couldPerform: could,
                       changedDocument: after != before || model.format != formatBefore || session.revision != revisionBefore)
    }

    // MARK: Pressing a key

    private static let standardActions: [String: Selector] = [
        "b": #selector(UIResponderStandardEditActions.toggleBoldface(_:)),
        "i": #selector(UIResponderStandardEditActions.toggleItalics(_:)),
        "u": #selector(UIResponderStandardEditActions.toggleUnderline(_:)),
        "f": #selector(UIResponderStandardEditActions.find(_:)),
    ]

    private static func input(_ key: OfficeShortcuts.Key) -> String { key.key == "tab" ? "\t" : key.key }

    /// The responder's key command for `key`, if it has one.
    private func keyCommand(_ key: OfficeShortcuts.Key, on responder: UIResponder) -> UIKeyCommand? {
        let flags = OfficeKeyCommands.flags(key.modifiers)
        return responder.keyCommands?.first { $0.input == Self.input(key) && $0.modifierFlags == flags }
    }

    /// Presses `key` as UIKit dispatches it: the page's key command (unless disabled or refused by
    /// `canPerformAction`), or else the standard action iPadOS's main menu binds to it.
    private func press(_ key: OfficeShortcuts.Key, on canvas: DocsCanvasView, file: StaticString = #filePath, line: UInt = #line) {
        if let command = keyCommand(key, on: canvas), let action = command.action {
            guard !command.attributes.contains(.disabled), canvas.canPerformAction(action, withSender: command) else { return }
            canvas.perform(action, with: command)
            return
        }
        guard OfficeKeyCommands.flags(key.modifiers) == .command, let action = Self.standardActions[key.key] else {
            XCTFail("⌘\(key.key) \(key.modifiers) reaches nothing", file: file, line: line)
            return
        }
        if canvas.canPerformAction(action, withSender: nil) { canvas.perform(action, with: nil) }
    }

    /// Whether a command that runs changes the document (find and select all don't).
    private func changes(_ command: OfficeCommand) -> Bool {
        ![.find, .selectAll, .nextCell, .previousCell].contains(command)
    }

    // MARK: Review Focus 2

    /// Review Focus 2: each iOS key of each page shortcut (hidden alternates too) gives the same document, the
    /// same format, the same undo steps, the same selection and the same refusals as its button.
    func testEveryShortcutDoesWhatItsButtonDoes() async throws {
        var checked = 0
        for shortcut in OfficeShortcuts.all where !shortcut.native && shortcut.scope == .anywhere {
            for key in shortcut.keys where key.platforms.contains("ios") {
                let label = "\(shortcut.command) \(key.key)+\(key.modifiers.map(\.rawValue).sorted())"
                let byKey = try await outcome(shortcut.command) { _, canvas in press(key, on: canvas) }
                let byButton = try await outcome(shortcut.command) { model, _ in model.perform(shortcut.command) }
                XCTAssertEqual(byKey.markdown, byButton.markdown, "\(label): the document")
                XCTAssertEqual(byKey.format, byButton.format, "\(label): the format")
                XCTAssertEqual(byKey.depthChange, byButton.depthChange, "\(label): the undo steps")
                XCTAssertEqual(byKey.anchor, byButton.anchor, "\(label): the selection")
                XCTAssertEqual(byKey.focus, byButton.focus, "\(label): the selection")
                XCTAssertEqual(byKey.findRequested, byButton.findRequested, "\(label): find")
                XCTAssertTrue(byButton.couldPerform, "\(label): runs here")
                if shortcut.command == .find { XCTAssertTrue(byKey.findRequested, "\(label): opens find") }
                switch shortcut.command {
                case .undo: XCTAssertEqual(byKey.depthChange, -1, "\(label): one step back")
                case .redo: XCTAssertEqual(byKey.depthChange, 1, "\(label): one step again")
                default:
                    if !changes(shortcut.command) {
                        XCTAssertFalse(byKey.changedDocument, "\(label): nothing changed")
                    } else {
                        XCTAssertTrue(byKey.changedDocument, "\(label): the document changed")
                    }
                }
                checked += 1
            }
        }
        XCTAssertEqual(checked, 22, "every non-native iOS key of the page")
    }

    /// The refusals (SPEC 7 "Same as the button"): the key command shows disabled, and pressing it changes nothing.
    func testRefusedShortcutsAreDisabledAndChangeNothing() async throws {
        let (fresh, canvas) = try await open("Fresh")
        let undo = try XCTUnwrap(OfficeShortcuts.all.first { $0.command == .undo }?.keys.first)
        let keyCommand = try XCTUnwrap(keyCommand(undo, on: canvas), "a key command")
        XCTAssertTrue(keyCommand.attributes.contains(.disabled), "Undo with nothing to undo is disabled")
        XCTAssertFalse(fresh.canPerform(.undo))
        let before = try await WordCraftTestEditor.markdown(fresh)
        press(undo, on: canvas)
        await settle(fresh)
        let awaited36 = try await WordCraftTestEditor.markdown(fresh)
        XCTAssertEqual(awaited36, before, "nothing changed")
        XCTAssertFalse(fresh.canUndo)
    }

    /// Numbering is a command like Bullets (final review parked 1): the button runs `perform(.numbering)`,
    /// which toggles a numbered list.
    func testNumberingIsACommandLikeBullets() async throws {
        let (model, _) = try await open("Item")
        try await WordCraftTestEditor.select(model, block: 0, from: 1, to: 1)
        XCTAssertTrue(model.canPerform(.numbering))
        model.perform(.numbering)
        await settle(model)
        XCTAssertEqual(model.format.list, .number)
        model.perform(.numbering)
        await settle(model)
        XCTAssertNil(model.format.list, "a second press takes the numbering off")
        XCTAssertEqual(OfficeShortcuts.all.first { $0.command == .numbering }?.keys, [], "no shortcut of its own")
    }

    /// The ⌘-hold overlay: every non-native iOS key of the page is a key command with its localized title, the
    /// alternates are hidden, and no two listed commands share a key.
    func testEveryShortcutIsDiscoverableWithALocalizedTitle() async throws {
        let (_, canvas) = try await open(Self.fixture)
        for shortcut in OfficeShortcuts.all where !shortcut.native && shortcut.scope == .anywhere {
            for key in shortcut.keys where key.platforms.contains("ios") {
                let label = "\(shortcut.command) \(key.key)"
                let command = try XCTUnwrap(keyCommand(key, on: canvas), "\(label): a key command")
                let title = AppLocalized(String.LocalizationValue(stringLiteral: shortcut.title))
                XCTAssertFalse(title.isEmpty, label)
                XCTAssertEqual(command.discoverabilityTitle, title, label)
                XCTAssertEqual(command.title, title, label)
                XCTAssertEqual(command.attributes.contains(.hidden), key.hidden, "\(label): only alternates are hidden")
                XCTAssertTrue(command.wantsPriorityOverSystemBehavior, label)
            }
        }
        let listed = (canvas.keyCommands ?? []).filter { !$0.attributes.contains(.hidden) && $0.action == #selector(DocsCanvasView.performOfficeShortcut(_:)) }
        var seen = Set<String>()
        for command in listed {
            let id = "\(command.input ?? "")+\(command.modifierFlags.rawValue)"
            XCTAssertTrue(seen.insert(id).inserted, "two listed commands on \(id)")
        }
        // The standard actions iPadOS's main menu binds run the same commands.
        for action in Self.standardActions.values {
            XCTAssertTrue(canvas.canPerformAction(action, withSender: nil), "\(action)")
        }
    }

    /// The standard actions (⌘B, ⌘I, ⌘U and ⌘F from iPadOS's main menu, ⌥⌘F) do what the buttons do.
    func testTheStandardActionsRunTheirCommands() async throws {
        let actions: [(Selector, OfficeCommand)] = [
            (#selector(UIResponderStandardEditActions.toggleBoldface(_:)), .bold),
            (#selector(UIResponderStandardEditActions.toggleItalics(_:)), .italic),
            (#selector(UIResponderStandardEditActions.toggleUnderline(_:)), .underline),
            (#selector(UIResponderStandardEditActions.find(_:)), .find),
            (#selector(UIResponderStandardEditActions.findAndReplace(_:)), .find),
        ]
        for (action, command) in actions {
            let label = "\(action)"
            let byAction = try await outcome(command) { _, canvas in
                XCTAssertTrue(canvas.canPerformAction(action, withSender: nil), label)
                canvas.perform(action, with: nil)
            }
            let byButton = try await outcome(command) { model, _ in model.perform(command) }
            XCTAssertEqual(byAction, byButton, label)
        }
    }

    /// The phone layout's keyboard bar shows what a key did, even when only the typing style changed
    /// (a collapsed caret).
    func testTheKeyboardBarShowsWhatAKeyDid() async throws {
        func value(_ id: String, in view: UIView) -> String? {
            if view.accessibilityIdentifier == id { return view.accessibilityValue }
            // A toolbar's buttons are its items' custom views (subviews only once it is on screen).
            let items = (view as? UIToolbar)?.items?.compactMap(\.customView) ?? []
            for subview in view.subviews + items { if let found = value(id, in: subview) { return found } }
            return nil
        }
        let bold = try XCTUnwrap(OfficeShortcuts.all.first { $0.command == .bold }?.keys.first)
        let bullets = try XCTUnwrap(OfficeShortcuts.all.first { $0.command == .bullets }?.keys.first)
        let (model, canvas) = try await open("Keys")
        try await WordCraftTestEditor.select(model, block: 0, from: 4, to: 4)
        let bar = model.keyboardBar
        XCTAssertEqual(value("office.editor.bold", in: bar), "Off")
        press(bold, on: canvas)
        await settle(model)
        XCTAssertEqual(value("office.editor.bold", in: bar), "On", "⌘B at a caret")
        press(bullets, on: canvas)
        await settle(model)
        XCTAssertEqual(value("office.editor.bullets", in: bar), "On", "⌘⇧L")
    }

    /// Review I1: during a composition (marked text) the keys are the input method's. ⌘U, ⌘], ⌘B and ⌘Z
    /// change nothing, by the key command or the standard action, and the marked text stays.
    func testShortcutsLeaveACompositionToTheInputMethod() async throws {
        func key(_ command: OfficeCommand) throws -> OfficeShortcuts.Key {
            try XCTUnwrap(OfficeShortcuts.all.first { $0.command == command }?.keys.first)
        }
        let (model, canvas) = try await open(Self.fixture)
        let session = try XCTUnwrap(model.wordcraft)
        session.select(anchor: DocsPos(path: [0], off: 1), focus: DocsPos(path: [0], off: 1))
        session.insert("Word")
        await settle(model)
        XCTAssertTrue(model.canPerform(.undo))
        canvas.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertNotNil(canvas.markedTextRange)
        XCTAssertTrue(model.isComposing)
        let before = try await WordCraftTestEditor.markdown(model), depth = model.undoDepth
        for command in [OfficeCommand.underline, .indent, .bold, .undo] {
            let pressed = try key(command)
            let keyCommand = try XCTUnwrap(keyCommand(pressed, on: canvas))
            press(pressed, on: canvas)
            // Delivered anyway (another path): still nothing.
            canvas.performOfficeShortcut(keyCommand)
        }
        XCTAssertFalse(canvas.canPerformAction(#selector(UIResponderStandardEditActions.toggleUnderline(_:)), withSender: nil))
        canvas.toggleUnderline(nil)
        await settle(model)
        XCTAssertNotNil(canvas.markedTextRange, "the composition stays")
        XCTAssertEqual(model.undoDepth, depth, "nothing recorded")
        canvas.unmarkText()
        await settle(model)
        let awaited35 = try await WordCraftTestEditor.markdown(model).contains("か")
        XCTAssertTrue(awaited35, "the composition is committed as typed")
        XCTAssertNotEqual(before, "")
        XCTAssertTrue(model.canPerform(.underline) && canvas.canPerformAction(
            #selector(UIResponderStandardEditActions.toggleUnderline(_:)), withSender: nil), "the keys come back")
    }

    /// Review M1: one press delivered by both paths (key command and standard action) runs once; a
    /// held key (the same path, repeating) runs every time, Undo included.
    func testOnePressRunsOnceAndAHeldKeyRepeats() async throws {
        let (model, canvas) = try await open(Self.fixture)
        try await WordCraftTestEditor.select(model, block: 0, from: 0, to: 4)
        let bold = try XCTUnwrap(keyCommand(try XCTUnwrap(OfficeShortcuts.all.first { $0.command == .bold }?.keys.first), on: canvas))
        var depth = model.undoDepth
        canvas.performOfficeShortcut(bold)
        canvas.toggleBoldface(nil)            // the same press, by the other path
        await settle(model)
        XCTAssertEqual(model.undoDepth, depth + 1, "one press, one toggle")
        XCTAssertTrue(model.traits.contains(.bold))
        spinRunLoop(0.06)   // a separate press
        canvas.toggleBoldface(nil)            // a second delivery by the same path (the iPad's
        canvas.toggleBoldface(nil)            // shortcuts bar and main menu) is that press too
        await settle(model)
        XCTAssertEqual(model.undoDepth, depth + 2, "two more deliveries within one press: one toggle")
        XCTAssertFalse(model.traits.contains(.bold))
        model.perform(.bold)
        await settle(model)
        model.perform(.italic)
        await settle(model)
        depth = model.undoDepth
        let undo = try XCTUnwrap(keyCommand(try XCTUnwrap(OfficeShortcuts.all.first { $0.command == .undo }?.keys.first), on: canvas))
        canvas.performOfficeShortcut(undo)    // a held ⌘Z: repeats back to back
        canvas.performOfficeShortcut(undo)
        await settle(model)
        XCTAssertEqual(model.undoDepth, depth - 2, "both repeats undo")
        XCTAssertFalse(model.traits.contains(.bold))
    }

    /// Re-review O1 (plan ruling 16): the phone's format sheet takes the page's focus, and gives it back
    /// when it closes, so the shortcuts work again at once.
    func testClosingTheFormatSheetGivesTheShortcutsBack() async throws {
        let bold = try XCTUnwrap(OfficeShortcuts.all.first { $0.command == .bold }?.keys.first)
        // The queue's hook: only when no action waited for the sheet (find, Draft or a picker take focus).
        let queue = OfficeFormatQueue(grace: 60)
        var closed = 0
        queue.closedWithNothingQueued = { closed += 1 }
        queue.sheetAppeared()
        queue.sheetDismissed()
        XCTAssertEqual(closed, 1, "closed with nothing queued")
        queue.sheetAppeared()
        var ran = false
        queue.run(formatOpen: true, asPanel: false, leave: {}, sheetWanted: { false }) { ran = true }
        queue.sheetDismissed()
        XCTAssertTrue(ran)
        XCTAssertEqual(closed, 1, "a queued action takes the focus itself")

        let (model, canvas) = try await open(Self.fixture)
        try await WordCraftTestEditor.select(model, block: 0, from: 3, to: 3)
        model.showFormat()
        await settle(model)
        XCTAssertFalse(canvas.isFirstResponder, "the sheet took the page's focus")
        model.showingFormat = false
        model.formatSheetClosed()
        await settle(model)
        XCTAssertTrue(canvas.isFirstResponder, "the page has it back")
        XCTAssertEqual(model.wordcraft?.focus, DocsPos(path: [0], off: 3), "with its caret")
        let pageKey = try XCTUnwrap(keyCommand(bold, on: canvas))
        XCTAssertTrue(canvas.canPerformAction(pageKey.action!, withSender: pageKey), "⌘B works on the page")

        // Format that became the side panel (a rotation) keeps focus where it is: nothing to give back.
        model.showingFormat = true
        let before = canvas.isFirstResponder
        model.formatSheetClosed()
        XCTAssertEqual(canvas.isFirstResponder, before)
        model.showingFormat = false
    }

    /// Final review, parked 4: an action that waited for the sheet but takes no focus of its own gives it
    /// back: Redo once it ran; Share, Rename and Document Info once the sheet they opened closes.
    func testActionsThatTakeNoFocusGiveItBackAfterTheSheet() {
        let queue = OfficeFormatQueue(grace: 60)
        var closed = 0
        queue.closedWithNothingQueued = { closed += 1 }

        queue.sheetAppeared()
        var ran = false
        queue.run(formatOpen: true, asPanel: false, leave: {}, sheetWanted: { false }, focus: .back) { ran = true }
        queue.sheetDismissed()
        XCTAssertTrue(ran)
        XCTAssertEqual(closed, 1, "Redo: the focus goes back once it ran")

        queue.sheetAppeared()
        queue.run(formatOpen: true, asPanel: false, leave: {}, sheetWanted: { false }, focus: .backAfterSheet) {}
        queue.sheetDismissed()
        XCTAssertEqual(closed, 1, "Share: not while its sheet is up")
        queue.otherSheetDismissed()
        XCTAssertEqual(closed, 2, "Share: once its sheet closed")
        queue.otherSheetDismissed()
        XCTAssertEqual(closed, 2, "only once")

        // With one that takes the focus itself in the same wait, that one keeps it.
        queue.sheetAppeared()
        queue.run(formatOpen: true, asPanel: false, leave: {}, sheetWanted: { false }, focus: .back) {}
        queue.run(formatOpen: false, asPanel: false, leave: {}, sheetWanted: { false }) {}
        queue.sheetDismissed()
        queue.otherSheetDismissed()
        XCTAssertEqual(closed, 2, "Find took it")

        // No sheet in the way: the page kept its focus, nothing to give back.
        queue.run(formatOpen: false, asPanel: false, leave: {}, sheetWanted: { false }, focus: .backAfterSheet) {}
        queue.otherSheetDismissed()
        XCTAssertEqual(closed, 2)
    }

    /// Final review, parked 4: the sheet closing while Find is open gives the focus to the find field, and
    /// the sheet closing because the window crossed into the page view leaves the soft keyboard down.
    func testTheSheetClosingGivesFindItsFieldAndTheCrossingNoKeyboard() async throws {
        let (model, canvas) = try await open(Self.fixture)
        model.showingFind = true
        model.showFormat()
        await settle(model)
        let requests = model.findFocusRequest
        model.showingFormat = false
        model.formatSheetClosed()
        await settle(model)
        XCTAssertEqual(model.findFocusRequest, requests + 1, "the find field asks for the focus")
        XCTAssertFalse(canvas.isFirstResponder, "not the page")
        model.showingFind = false

        // Into the page view without a hardware keyboard.
        model.showFormat()
        await settle(model)
        model.formatCloseKeepsKeyboardDown = true
        model.showingFormat = false
        model.formatSheetClosed()
        await settle(model)
        XCTAssertFalse(canvas.isFirstResponder, "no soft keyboard over the page view")
        // With a hardware keyboard the page has it back, so the shortcuts work.
        model.showFormat()
        await settle(model)
        model.formatCloseKeepsKeyboardDown = false
        model.showingFormat = false
        model.formatSheetClosed()
        await settle(model)
        XCTAssertTrue(canvas.isFirstResponder)
    }

    /// ⌘K (links aren't editable here), ⌘⇧B and ⌘⌥4 aren't Office shortcuts.
    func testUnboundKeysPassThrough() async throws {
        let (_, canvas) = try await open(Self.fixture)
        let body = canvas.keyCommands ?? []
        for (input, flags) in [("k", UIKeyModifierFlags.command), ("b", [.command, .shift]), ("4", [.command, .alternate])] {
            XCTAssertFalse(body.contains { $0.input == input && $0.modifierFlags == flags }, "body \(input)")
        }
        XCTAssertEqual(OfficeKeyCommands.flags([.primary, .alt, .shift]), [.command, .alternate, .shift])
    }
}
