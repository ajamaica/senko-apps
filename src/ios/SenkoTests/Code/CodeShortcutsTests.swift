import XCTest
import SwiftUI
import UIKit
@testable import Senko

/// Senko Code's keyboard bar and hardware shortcuts (Phase 2 Task 9) on the real engine: the table equals
/// src/shared/code/shortcuts/cases.json, the bar follows src/shared/code/ui/keyboard-bar.json, key commands carry
/// localized titles with later phases disabled, and bar keys and shortcuts run through the workspace (SE_COMMAND,
/// SE_UNDO, the tab paths). Android twins: test code/CodeShortcutsTest.kt and androidTest code/CodeKeysDeviceTest.kt.
@MainActor
final class CodeShortcutsTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeShortcutsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: Fixtures

    /// A shared file under src/shared/code (the same bytes the app bundles).
    private func shared(_ path: String) throws -> [String: Any] {
        // src/ios/SenkoTests/Code/this file → src/shared/code/<path>.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/code/\(path)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// A project with `files`, `open` opened, a text view and the commands connected to it.
    private func workspace(_ files: [String: String], open: String) async throws -> (CodeWorkspaceModel, CodeTextView, CodeCommands) {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        for (rel, text) in files {
            let url = store.library.appendingPathComponent("demo").appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        addTeardownBlock { await model.close() }
        await model.load()
        await model.open(open)
        // The Code tab is up (load shows Files when the project had no tabs).
        model.phoneTab = .code
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        let commands = CodeCommands(model: model)
        commands.connect(view)
        return (model, view, commands)
    }

    private func engineText(_ model: CodeWorkspaceModel) throws -> String {
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        let info = try session.info(buffer: tab.buffer)
        return try session.lines(buffer: tab.buffer, first: 0, count: info.lineCount).lines.map(\.text).joined(separator: "\n")
    }

    private func caret(_ view: CodeTextView, line: UInt32, col: UInt32) {
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: line, col: col), to: CodeTextPosition(line: line, col: col))
    }

    private func modifiers(_ names: [String]) -> Set<CodeShortcuts.Modifier> {
        Set(names.compactMap(CodeShortcuts.Modifier.init(rawValue:)))
    }

    private func command(_ commands: [UIKeyCommand], input: String, flags: UIKeyModifierFlags) -> UIKeyCommand? {
        commands.first { $0.input == input && $0.modifierFlags == flags }
    }

    // MARK: The shared table

    func testShortcutsMatchSharedCases() throws {
        let cases = try XCTUnwrap(try shared("shortcuts/cases.json")["shortcuts"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        XCTAssertEqual(CodeShortcuts.all.count, cases.count, "the bundled table is the shared file")
        var chords = Set<String>()
        for entry in cases {
            let key = try XCTUnwrap(entry["key"] as? String)
            let mods = try XCTUnwrap(entry["modifiers"] as? [String])
            let raw = try XCTUnwrap(entry["command"] as? String)
            let command = try XCTUnwrap(CodeCommandID(rawValue: raw), "\(raw) is a CodeCommandID")
            let platforms = (entry["platforms"] as? [String]) ?? ["ios", "android"]
            XCTAssertEqual(Set(mods).count, mods.count)
            XCTAssertEqual(modifiers(mods).count, mods.count, "\(mods) are known modifiers")
            for platform in platforms {
                XCTAssertEqual(CodeShortcuts.match(key: key, modifiers: modifiers(mods), platform: platform), command,
                               "\(entry["id"] ?? "") on \(platform)")
                XCTAssertTrue(chords.insert("\(platform) \(key) \(mods.sorted())").inserted, "\(key) \(mods) is used twice on \(platform)")
            }
            if !platforms.contains("android") {
                XCTAssertNil(CodeShortcuts.match(key: key, modifiers: modifiers(mods), platform: "android"))
            }
            if let input = CodeKeyCommands.input(key) { XCTAssertFalse(input.isEmpty) } else { XCTFail("\(key) has no iOS input") }
        }
        // Every shortcut in the brief's order, each once (alternates aside).
        let listed = CodeShortcuts.all.filter { !$0.hidden }.map(\.command)
        XCTAssertEqual(listed, [.quickOpen, .commandPalette, .projectSearch, .find, .replace, .toggleComment, .moveLineUp, .moveLineDown,
                                .duplicateLine, .selectNextMatch, .indent, .outdent, .save, .closeTab, .nextTab, .previousTab, .undo,
                                .redo, .goToDefinition, .findReferences, .rename, .codeActions, .formatDocument, .organizeImports,
                                .askSenko])
    }

    func testPaletteFilterMatchesSharedCases() throws {
        let cases = try XCTUnwrap(try shared("shortcuts/cases.json")["palette"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for entry in cases {
            let query = try XCTUnwrap(entry["query"] as? String), title = try XCTUnwrap(entry["title"] as? String)
            let found = CodePaletteFilter.score(query, title)
            if let score = entry["score"] as? Int {
                XCTAssertEqual(found?.score, score, "\(query) in \(title)")
                XCTAssertEqual(found?.hits, try XCTUnwrap(entry["hits"] as? [Int]), "\(query) in \(title)")
            } else {
                XCTAssertNil(found, "\(query) doesn't match \(title)")
            }
        }
        // The palette lists every command; a query keeps the matches, best first.
        XCTAssertEqual(CodePaletteFilter.filter("", CodeCommandID.allCases), CodeCommandID.allCases)
        XCTAssertEqual(CodePaletteFilter.filter("toggle comment", CodeCommandID.allCases).first, .toggleComment)
    }

    // MARK: Key commands

    func testKeyCommandsListLocalizedTitlesAndDisableLaterPhases() async throws {
        let (_, view, host) = try await workspace(["a.swift": "let x = 1\n"], open: "a.swift")
        defer { withExtendedLifetime(view) {} }
        let commands = CodeKeyCommands.commands(for: host)
        XCTAssertFalse(commands.isEmpty)
        for key in commands {
            let id = try XCTUnwrap(CodeKeyCommands.command(of: key), "\(key.title) carries its command")
            XCTAssertEqual(key.title, CodeShortcuts.title(id))
            XCTAssertEqual(key.discoverabilityTitle, key.title)
            // From the String Catalog (AppLocalized), not a literal: the key is in Localizable.xcstrings.
            XCTAssertNotEqual(Bundle.main.localizedString(forKey: key.title, value: "\u{1}missing", table: nil), "\u{1}missing",
                              "\(key.title) is in the String Catalog")
        }
        // Phase 5's language-server keys are listed and run (each says so itself when no server runs): F12, ⇧F12, F2,
        // ⌘., ⌥⇧F, ⌥⇧O. Nothing is held back as a later phase any more.
        XCTAssertTrue(CodeShortcuts.unavailable.isEmpty)
        let server: [(String, UIKeyModifierFlags, CodeCommandID)] = [(UIKeyCommand.f12, [], .goToDefinition), (UIKeyCommand.f12, .shift, .findReferences),
                                                                     (UIKeyCommand.f2, [], .rename), (".", .command, .codeActions),
                                                                     ("f", [.alternate, .shift], .formatDocument), ("o", [.alternate, .shift], .organizeImports)]
        for (input, flags, id) in server {
            let key = try XCTUnwrap(command(commands, input: input, flags: flags), "\(input) \(flags) is listed")
            XCTAssertEqual(CodeKeyCommands.command(of: key), id)
            XCTAssertEqual(key.attributes.contains(.disabled), !host.canRun(id), "\(input) \(flags) follows canRun")
        }
        let now: [(String, UIKeyModifierFlags)] = [("/", .command), ("p", .command), ("p", [.command, .shift]), ("d", .command),
                                                   (UIKeyCommand.inputUpArrow, .alternate), (UIKeyCommand.inputDownArrow, [.alternate, .shift]),
                                                   ("]", .command), ("w", .command),
                                                   ("f", .command), ("f", [.command, .alternate]), ("f", [.command, .shift]),
                                                   ("k", .command)]
        for (input, flags) in now {
            let key = try XCTUnwrap(command(commands, input: input, flags: flags), "\(input) is listed")
            XCTAssertFalse(key.attributes.contains(.disabled), "\(input) \(flags) is enabled")
            XCTAssertTrue(key.wantsPriorityOverSystemBehavior)
        }
        // ⌘Z and ⇧⌘Z are UIKit's own (EngineUndoManager), never a second key command.
        XCTAssertNil(command(commands, input: "z", flags: .command))
        XCTAssertNil(command(commands, input: "z", flags: [.command, .shift]))
        // Alternates work but aren't listed in the overlay.
        XCTAssertEqual(command(commands, input: "}", flags: [.command, .shift])?.attributes.contains(.hidden), true)
        XCTAssertEqual(command(commands, input: "]", flags: [.command, .shift])?.attributes.contains(.hidden), false)
    }

    func testShortcutsRunThroughTheWorkspace() async throws {
        let minified = "var a=1;" + String(repeating: "function f(b){return b+1};", count: 70 * 1024 / 26)
        let (model, view, commands) = try await workspace(["a.swift": "let x = 1\nlet y = 2", "b.swift": "b", "min.js": minified],
                                                          open: "a.swift")
        caret(view, line: 0, col: 0)
        commands.runKey(.toggleComment, input: "/")
        commands.keyReleased()
        XCTAssertEqual(try engineText(model), "// let x = 1\nlet y = 2")
        commands.runKey(.moveLineDown, input: UIKeyCommand.inputDownArrow)
        commands.keyReleased()
        XCTAssertEqual(try engineText(model), "let y = 2\n// let x = 1")
        // Two quick presses of ⌘/ (each released) both run: toggled off and on again. The key-up comes to the text
        // view (`pressesEnded`), which ends the press.
        commands.runKey(.toggleComment, input: "/")
        view.pressesEnded([], with: nil)
        commands.runKey(.toggleComment, input: "/")
        commands.keyReleased()
        XCTAssertEqual(try engineText(model), "let y = 2\n// let x = 1")
        // A held ⌘/ (deliveries without a key-up) toggles once.
        commands.runKey(.toggleComment, input: "/")
        commands.runKey(.toggleComment, input: "/")
        commands.runKey(.toggleComment, input: "/")
        commands.keyReleased()
        XCTAssertEqual(try engineText(model), "let y = 2\nlet x = 1")
        // ⌘Z through the view's undo manager (EngineUndoManager → SE_UNDO).
        view.undoManager?.undo()
        XCTAssertEqual(try engineText(model), "let y = 2\n// let x = 1")

        // ⌘P and ⌘⇧P open their sheets; ⌘⇧] and ⌘⇧[ go through the tabs; ⌘W closes through the close path.
        commands.runKey(.quickOpen, input: "p")
        commands.keyReleased()
        XCTAssertTrue(commands.quickOpen)
        commands.quickOpen = false
        commands.runKey(.commandPalette, input: "p")
        commands.keyReleased()
        XCTAssertTrue(commands.palette)
        commands.palette = false
        await model.open("b.swift")
        XCTAssertEqual(model.active?.path, "b.swift")
        commands.runKey(.nextTab, input: "]")
        commands.keyReleased()
        XCTAssertEqual(model.active?.path, "a.swift", "next wraps to the first tab")
        commands.runKey(.previousTab, input: "[")
        commands.keyReleased()
        XCTAssertEqual(model.active?.path, "b.swift")
        commands.runKey(.closeTab, input: "w")
        commands.keyReleased()
        try await waitUntil { model.tabs.count == 1 }
        XCTAssertEqual(model.active?.path, "a.swift")
        // ⌘S is the autosave flush: the edit is on disk now.
        commands.runKey(.save, input: "s")
        commands.keyReleased()
        try await waitUntil { model.active?.dirty == false }
        XCTAssertEqual(try String(contentsOf: store.library.appendingPathComponent("demo/a.swift"), encoding: .utf8),
                       "let y = 2\n// let x = 1")

        // A read-only tab: editing commands are off, moving and tabs still work.
        await model.open("min.js")
        guard case .readOnly? = model.notice else { return XCTFail("min.js is read-only") }
        XCTAssertFalse(commands.canRun(.toggleComment))
        XCTAssertFalse(commands.canRun(.parenOpen))
        XCTAssertFalse(commands.canRun(.undo))
        XCTAssertTrue(commands.canRun(.caretRight))
        XCTAssertTrue(commands.canRun(.closeTab))
        let keys = CodeKeyCommands.commands(for: commands)
        XCTAssertEqual(command(keys, input: "/", flags: .command)?.attributes.contains(.disabled), true)
        // The Files tab: nothing edits the tab behind it.
        await model.open("a.swift")
        model.phoneTab = .files
        XCTAssertFalse(commands.canRun(.toggleComment))
        XCTAssertFalse(commands.canRun(.caretLeft))
        XCTAssertTrue(commands.canRun(.quickOpen))
    }

    func testWorkspaceShortcutsWorkWithNoTabOpen() async throws {
        let (model, view, commands) = try await workspace(["a.swift": "x"], open: "a.swift")
        defer { withExtendedLifetime(view) {} }
        let closed = await model.closeTab(try XCTUnwrap(model.activeTab))
        XCTAssertTrue(closed)
        XCTAssertNil(model.active)
        // The workspace's key host lists the shortcuts; quick open and the palette run, edits don't.
        let host = CodeKeyHostView(frame: .zero)
        host.commands = commands
        XCTAssertTrue(host.canBecomeFirstResponder)
        let keys = try XCTUnwrap(host.keyCommands)
        XCTAssertEqual(command(keys, input: "p", flags: [.command, .shift])?.attributes.contains(.disabled), false)
        XCTAssertEqual(command(keys, input: "p", flags: .command)?.attributes.contains(.disabled), false)
        XCTAssertEqual(command(keys, input: "/", flags: .command)?.attributes.contains(.disabled), true)
        host.performCodeShortcut(try XCTUnwrap(command(keys, input: "p", flags: [.command, .shift])))
        XCTAssertTrue(commands.palette)
        commands.palette = false
        commands.keyReleased()
        host.performCodeShortcut(try XCTUnwrap(command(keys, input: "p", flags: .command)))
        XCTAssertTrue(commands.quickOpen)
    }

    /// The real workspace in a key window: with no tab the key host has first responder; with a tab, the text view takes
    /// it, and after Hide keyboard the key host has it again.
    func testKeyHostTakesTheKeysInAWindow() async throws {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        try Data("let x = 1\n".utf8).write(to: store.library.appendingPathComponent("demo/a.swift"))
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: CodeWorkspaceView(model: model))
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
            await model.close()
        }
        // A fresh workspace with no tab (the Files tab): nothing takes the keys, so the key host does.
        try await waitUntil { !model.loading }
        XCTAssertNil(model.active)
        try await waitUntil { window.codeFirstResponder is CodeKeyHostView }

        // A tab in the editor: the text view takes the keyboard; Hide keyboard gives the keys back to the host.
        await model.open("a.swift")
        model.phoneTab = .code
        try await waitUntil { Self.textView(in: window) != nil }
        let text = try XCTUnwrap(Self.textView(in: window))
        XCTAssertTrue(text.becomeFirstResponder())
        XCTAssertTrue(window.codeFirstResponder is CodeTextView)
        let hide = try XCTUnwrap(text.keyboardBar?.hideButton)
        hide.sendActions(for: .primaryActionTriggered)
        try await waitUntil { window.codeFirstResponder is CodeKeyHostView }
    }

    private static func textView(in view: UIView) -> CodeTextView? {
        if let text = view as? CodeTextView { return text }
        for sub in view.subviews { if let found = textView(in: sub) { return found } }
        return nil
    }

    func testKeyPressesRunOncePerHoldAndAgainAfterRelease() {
        var presses = CodeKeyPresses()
        XCTAssertTrue(presses.shouldRun("w", repeats: false, now: 10))
        XCTAssertFalse(presses.shouldRun("w", repeats: false, now: 10.5), "held: a repeat")
        XCTAssertFalse(presses.shouldRun("w", repeats: false, now: 10.6), "still held")
        presses.released()
        XCTAssertTrue(presses.shouldRun("w", repeats: false, now: 10.65), "a second press right after the release runs")
        XCTAssertTrue(presses.shouldRun("x", repeats: false, now: 10.66), "another key runs")
        XCTAssertTrue(presses.shouldRun(UIKeyCommand.inputDownArrow, repeats: true, now: 11), "repeating commands repeat")
        XCTAssertTrue(presses.shouldRun(UIKeyCommand.inputDownArrow, repeats: true, now: 11.1))
        // A key-up that never arrived: a delivery long after the last is a new press.
        XCTAssertTrue(presses.shouldRun("x", repeats: false, now: 12))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition())
    }

    // MARK: The keyboard bar

    func testKeyboardBarFollowsSharedOrderAndHidesPhase5() async throws {
        let rows = try XCTUnwrap(try shared("ui/keyboard-bar.json")["keys"] as? [[String: Any]])
        XCTAssertEqual(CodeKeyboardBarLayout.all.map(\.id), rows.compactMap { $0["id"] as? String }, "the bundled bar is the shared file")
        XCTAssertEqual(rows.compactMap { $0["id"] as? String },
                       ["tab", "braceOpen", "braceClose", "parenOpen", "parenClose", "bracketOpen", "bracketClose", "quote",
                        "semicolon", "left", "right", "up", "down", "undo", "redo", "find", "definition", "hover"])
        for row in rows {
            let id = try XCTUnwrap(row["id"] as? String)
            let raw = (row["command"] as? String) ?? id
            XCTAssertNotNil(CodeCommandID(rawValue: raw), "\(id) runs a CodeCommandID")
            XCTAssertTrue((row["insert"] == nil) != (row["command"] == nil), "\(id) inserts or runs a command")
            if row["close"] != nil { XCTAssertNotNil(row["insert"], "\(id): a closer goes with an insert") }
        }
        let (_, view, commands) = try await workspace(["a.swift": ""], open: "a.swift")
        defer { withExtendedLifetime(view) {} }
        let bar = CodeKeyboardBar(commands: commands)
        // Keys of this phase whose command runs here (go to definition since iOS-C).
        let expected = rows.filter { ($0["phase"] as? Int ?? 0) <= CodeShortcuts.phase }
            .filter { CodeCommandID(rawValue: ($0["command"] as? String) ?? ($0["id"] as? String ?? "")).map(CodeShortcuts.isAvailable) ?? false }
            .compactMap { $0["id"] as? String }
        XCTAssertEqual(bar.keyIDs, expected)
        XCTAssertTrue(bar.keyIDs.contains("definition"), "Go to definition (iOS-C)")
        XCTAssertTrue(bar.keyIDs.contains("hover"), "the Info key (Phase 5)")
        XCTAssertEqual(bar.button(for: "find")?.isEnabled, true, "Find runs (Task 10)")
        XCTAssertNotNil(bar.hideButton)
    }

    func testEveryBarKeyHasIconAndLabel() async throws {
        let (_, _, commands) = try await workspace(["a.swift": ""], open: "a.swift")
        let bar = CodeKeyboardBar(commands: commands)
        // Laid out at a phone's width in a right-to-left window (the layout direction trait, as Arabic sets it).
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let container = UIWindow(windowScene: scene)
        container.frame = CGRect(x: 0, y: 0, width: 390, height: CodeKeyboardBar.height)
        container.traitOverrides.layoutDirection = .rightToLeft
        container.isHidden = false
        defer { container.isHidden = true }
        bar.frame = container.bounds
        container.addSubview(bar)
        container.layoutIfNeeded()
        XCTAssertEqual(bar.traitCollection.layoutDirection, .rightToLeft, "the bar sits in a right-to-left layout")
        XCTAssertEqual(bar.effectiveUserInterfaceLayoutDirection, .leftToRight, "and keeps left to right itself")
        for key in CodeKeyboardBarLayout.all {
            XCTAssertNotNil(CodeKeyboardBar.icon(key.ios), "\(key.ios) draws")
        }
        for id in bar.keyIDs + ["hideKeyboard"] {
            let button = try XCTUnwrap(id == "hideKeyboard" ? bar.hideButton : bar.button(for: id))
            XCTAssertNotNil(button.configuration?.image, "\(id) has an icon")
            XCTAssertNil(button.configuration?.title, "\(id) has no visible text")
            XCTAssertFalse((button.accessibilityLabel ?? "").isEmpty, "\(id) has a label")
            XCTAssertEqual(button.accessibilityIdentifier, "code.keys.\(id)")
            XCTAssertGreaterThanOrEqual(button.bounds.width, 44, "\(id) is 44 pt wide")
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44, "\(id) is 44 pt tall")
        }
        // Left to right in every layout direction: Tab, then the brackets in order; Hide keyboard at the right end.
        func x(_ id: String) throws -> CGFloat { try XCTUnwrap(id == "hideKeyboard" ? bar.hideButton : bar.button(for: id)).convert(CGPoint.zero, to: bar).x }
        XCTAssertLessThan(try x("tab"), try x("braceOpen"))
        XCTAssertLessThan(try x("parenOpen"), try x("parenClose"))
        XCTAssertLessThan(try x("braceOpen"), try x("hideKeyboard"))
        XCTAssertGreaterThan(try x("hideKeyboard"), 390 - 60)
        XCTAssertEqual(bar.button(for: "parenOpen")?.accessibilityLabel, AppLocalized("Open parenthesis"))
        XCTAssertEqual(bar.button(for: "tab")?.accessibilityLabel, AppLocalized("Tab (key)"))
    }

    func testBarInsertsPairAndMovesCaret() async throws {
        let (model, view, commands) = try await workspace(["a.swift": "foo"], open: "a.swift")
        let bar = CodeKeyboardBar(commands: commands)
        func tap(_ id: String) { bar.button(for: id)?.sendActions(for: .primaryActionTriggered) }
        // Before an identifier, where a typed ( would not close: the bar puts the pair in, caret inside.
        caret(view, line: 0, col: 0)
        let revision = try XCTUnwrap(model.active?.revision)
        tap("parenOpen")
        XCTAssertEqual(try engineText(model), "()foo")
        XCTAssertEqual(view.selections, [CodeSel(caret: CodePos(line: 0, col: 1))], "the caret sits inside")
        XCTAssertGreaterThan(try XCTUnwrap(model.active?.revision), revision, "through SE_COMMAND")
        // A closer is one character; typed before the one already there, it steps over it.
        tap("parenClose")
        XCTAssertEqual(try engineText(model), "()foo")
        XCTAssertEqual(view.selections.first?.head, CodePos(line: 0, col: 2))
        // Arrows move the caret through the view's selection path (the tab keeps it).
        tap("left")
        tap("left")
        XCTAssertEqual(view.selections.first?.head, CodePos(line: 0, col: 0))
        XCTAssertEqual(model.active?.selections.first?.head, CodePos(line: 0, col: 0))
        tap("bracketOpen")
        XCTAssertEqual(try engineText(model), "[]()foo")
        // Undo and redo are the engine's: the pair was one step.
        tap("undo")
        XCTAssertEqual(try engineText(model), "()foo")
        tap("redo")
        XCTAssertEqual(try engineText(model), "[]()foo")
        // With a selection, an opening key wraps it and keeps it selected.
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 0, col: 4), to: CodeTextPosition(line: 0, col: 7))
        tap("quote")
        XCTAssertEqual(try engineText(model), "[]()\"foo\"")
        XCTAssertEqual(view.selections, [CodeSel(anchor: CodePos(line: 0, col: 5), head: CodePos(line: 0, col: 8))])
        // Tab: the indent unit at the caret; with a selection, Indent.
        caret(view, line: 0, col: 2)
        tap("tab")
        XCTAssertEqual(try engineText(model), "[]  ()\"foo\"")
        XCTAssertEqual(view.selections.first?.head, CodePos(line: 0, col: 4))
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 0, col: 0), to: CodeTextPosition(line: 0, col: 2))
        tap("tab")
        XCTAssertEqual(try engineText(model), "    []  ()\"foo\"")
    }

    func testBarKeyDuringCompositionDiscardsMarkedText() async throws {
        let (model, view, commands) = try await workspace(["a.swift": "x"], open: "a.swift")
        let bar = CodeKeyboardBar(commands: commands)
        caret(view, line: 0, col: 1)
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        bar.button(for: "bracketOpen")?.sendActions(for: .primaryActionTriggered)
        XCTAssertNil(view.markedTextRange, "the composition is dropped, as for every host-made change")
        XCTAssertEqual(try engineText(model), "x[]", "no half-converted text reaches the engine")
    }
}
