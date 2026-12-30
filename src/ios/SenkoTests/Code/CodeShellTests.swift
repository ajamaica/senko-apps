import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Code in the studio app shell: the modes and Senko's panel over them, the bar's commands, the Project menu, and what each
/// slot shows on a phone and beside the folded Duo's rail. Every hosted test names its own size, insets and rail.
@MainActor
final class CodeShellTests: XCTestCase {
    private var fx: CodeSenkoFixture!
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        fx = try CodeSenkoFixture(name: "CodeShellTests", guestVisible: false)
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws {
        await hosting?.tearDown()
        await fx?.tearDown()
        hosting = nil
        fx = nil
    }

    // MARK: Fixtures

    private static let phone = CGSize(width: 390, height: 844)
    private static let phoneInsets = UIEdgeInsets(top: 47, left: 0, bottom: 34, right: 0)
    private static let folded = CGSize(width: 466, height: 678)

    /// The workspace on a phone, or beside the folded Duo's rail.
    private func hosted(_ model: CodeWorkspaceModel, rail: Bool = false, direction: LayoutDirection = .leftToRight) -> UIWindow {
        let size = rail ? Self.folded : Self.phone
        return hosting.host(CodeWorkspaceView(model: model, sideRailOverride: rail) {}.environment(\.windowSize, size)
                                .environment(\.layoutDirection, direction),
                            width: size.width, height: size.height, insets: rail ? .duoFolded : Self.phoneInsets)
    }

    /// The workspace on a wide window, once it has taken its layout: an iPad's, or the open Duo's held upright, which is 669
    /// wide.
    private func wide(_ model: CodeWorkspaceModel, width: CGFloat = 1194, rail: Bool = false,
                      direction: LayoutDirection = .leftToRight, line: UInt = #line) async throws -> UIWindow {
        // Never on its side: a phone would turn such a window upright.
        let size = CGSize(width: width, height: max(width, 951))
        let window = hosting.host(CodeWorkspaceView(model: model, sideRailOverride: rail) {}.environment(\.windowSize, size)
                                      .environment(\.layoutDirection, direction),
                                  width: size.width, height: size.height, insets: rail ? .duoFolded : .zero)
        try await wait("wide", { hosting.settle(window, turns: 1); return model.layout == .wide }, line: line)
        hosting.settle(window)
        return window
    }

    /// Half a second in which what the window and the hinge report in turns of their own arrives too.
    private func rest(_ window: UIWindow) async throws {
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(50))
            hosting.settle(window, turns: 1)
        }
    }

    private func editor(in window: UIWindow) -> CodeTextView? {
        hosting.elements(in: window).lazy.compactMap { $0 as? CodeTextView }.first
    }

    /// The commands of `model` with an editor of their own, as the workspace connects them.
    private func commands(_ model: CodeWorkspaceModel) -> (CodeCommands, CodeTextView) {
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        let commands = CodeCommands(model: model)
        commands.connect(view)
        commands.followModes()
        return (commands, view)
    }

    private func tool(_ id: String, _ commands: CodeCommands, line: UInt = #line) throws -> SenkoToolStrip.Item {
        try XCTUnwrap(commands.shellTools.first { $0.id == id }, id, line: line)
    }

    private func frame(_ id: String, in window: UIWindow, line: UInt = #line) throws -> CGRect {
        try XCTUnwrap(hosting.element(id, in: window), id, line: line).accessibilityFrame
    }

    @nonobjc private func wait(_ what: String, _ done: () -> Bool, line: UInt = #line) async throws {
        // Stops at the first yes. `done` may settle the window, which takes 0.4 s, so it is never asked again after that.
        let end = Date().addingTimeInterval(30)
        while !done() {
            guard Date() < end else { return XCTFail(what, line: line) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func tap(_ id: String, in window: UIWindow, line: UInt = #line) throws {
        XCTAssertTrue(try XCTUnwrap(hosting.element(id, in: window), id, line: line).accessibilityActivate(), id, line: line)
    }

    /// Waits for `id` to show, or with `gone` to have gone.
    private func wait(for id: String, gone: Bool = false, in window: UIWindow, line: UInt = #line) async throws {
        try await wait(gone ? "\(id) goes" : "\(id) shows", { hosting.settle(window, turns: 1); return (hosting.element(id, in: window) == nil) == gone },
                       line: line)
    }

    private func canUndo(in window: UIWindow) -> Bool {
        hosting.element("code.workspace.undo", in: window)?.accessibilityTraits.contains(.notEnabled) == false
    }

    /// Opens the Project menu and taps one of its rows.
    private func chooseInMenu(_ id: String, in window: UIWindow, line: UInt = #line) async throws {
        try tap("code.workspace.title", in: window, line: line)
        try await wait(for: id, in: window, line: line)
        try tap(id, in: window, line: line)
        try await wait("the menu goes", { hosting.settle(window, turns: 1); return hosting.element("code.workspace.menu.close", in: window) == nil },
                       line: line)
    }

    /// Taps the button `title` of the alert on screen.
    private func answerAlert(_ title: String, in window: UIWindow, line: UInt = #line) async throws {
        try await wait("the alert shows", { window.rootViewController?.presentedViewController is UIAlertController }, line: line)
        let alert = try XCTUnwrap(window.rootViewController?.presentedViewController as? UIAlertController, line: line)
        let button = try XCTUnwrap(alert.actions.first { $0.title == title }, title, line: line)
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let handler = try XCTUnwrap(button.value(forKey: "handler") as AnyObject?, line: line)
        alert.dismiss(animated: false)
        unsafeBitCast(handler, to: Handler.self)(button)
    }

    // MARK: The modes and Senko

    func testANewProjectOpensOnSenko() async throws {
        let recent = try await fx.project("New", ["a.swift": "a\n"])
        XCTAssertTrue(CodeWorkspaceModel(project: recent, coordinator: fx.coordinator).senkoOpen, "before it has loaded, too")
        let (model, _) = try await fx.workspace(recent)
        XCTAssertTrue(model.senkoOpen)
        XCTAssertEqual(model.phoneTab, .code, "over the editor")
    }

    /// A state saved before the shell named Senko as a tab. It opens as the panel over Code, and nothing else about the state
    /// is lost; the panel is saved beside the mode from then on.
    func testSavedSenkoTabLoadsAsSenkoOpenOverCode() async throws {
        let old = try await fx.project("Old", ["a.swift": "a\n"])
        let tab = CodeTabState(path: "a.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 1))], scrollLine: 0)
        try fx.store.saveState(CodeProjectState(tabs: [tab], activeTab: 0, phoneTab: "senko"), for: old.id)
        let (model, _) = try await fx.workspace(old)
        XCTAssertTrue(model.senkoOpen)
        XCTAssertEqual(model.phoneTab, .code)
        XCTAssertEqual(model.active?.path, "a.swift", "the file is open under it")

        let git = try await fx.project("Git", ["a.swift": "a\n"])
        try fx.store.saveState(CodeProjectState(phoneTab: "git"), for: git.id)
        let (second, _) = try await fx.workspace(git)
        XCTAssertFalse(second.senkoOpen, "another saved tab opens with the panel closed")
        XCTAssertEqual(second.phoneTab, .git)

        second.senkoOpen = true
        await second.close(answered: true)
        let saved = fx.store.state(for: git.id)
        XCTAssertEqual(CodeStateSaver.phoneTab(saved), .git, "the mode under the panel is kept")
        XCTAssertTrue(CodeStateSaver.senkoOpen(saved), "and that the panel was open")
    }

    func testChoosingAModeClosesSenko() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Modes", ["a.swift": "a\n"]))
        let (commands, view) = commands(model)
        defer { withExtendedLifetime(view) {} }
        XCTAssertEqual(commands.shellTools.map(\.id), ["code.tab.files", "code.tab.code", "code.tab.git", "code.tab.run"])
        for (id, mode) in [("code.tab.files", CodePhoneTab.files), ("code.tab.code", .code), ("code.tab.git", .git), ("code.tab.run", .run)] {
            model.senkoOpen = true
            try tool(id, commands).action()
            XCTAssertFalse(model.senkoOpen, id)
            XCTAssertEqual(model.phoneTab, mode, id)
            XCTAssertEqual(commands.shellTools.filter(\.selected).map(\.id), [id])
        }
        // Ask Senko opens the panel over the mode, and puts it away over the same one.
        let bar = commands.shellCommands {}
        bar.ask()
        XCTAssertTrue(model.senkoOpen)
        XCTAssertTrue(commands.shellCommands {}.askOpen)
        XCTAssertTrue(commands.shellCommands {}.askCovers, "the shell keeps above the panel's keyboard")
        bar.ask()
        XCTAssertFalse(model.senkoOpen)
        XCTAssertEqual(model.phoneTab, .run, "back to the mode it covered")
    }

    func testNoModeSelectedWhileSenkoIsOpen() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("None", ["a.swift": "a\n"]))
        let (commands, view) = commands(model)
        defer { withExtendedLifetime(view) {} }
        for mode in [CodePhoneTab.files, .code, .git, .run] {
            model.choose(mode)
            XCTAssertEqual(commands.shellTools.filter(\.selected).count, 1, "\(mode)")
            model.senkoOpen = true
            XCTAssertEqual(commands.shellTools.count, 4)
            XCTAssertTrue(commands.shellTools.allSatisfy { !$0.selected && $0.enabled }, "\(mode)")
        }
    }

    /// Search is over the modes on a phone, and a mode chosen takes its place, also after SwiftUI has made the workspace's view
    /// again: that makes commands nobody keeps, which must not take over what the mode closes.
    func testAChosenModeClosesSearchAfterOtherCommandsWereMade() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Search", ["a.swift": "a\n"]))
        model.choose(.files)
        let window = hosted(model)
        try await wait(for: "code.files.search", in: window)
        try tap("code.files.search", in: window)
        try await wait(for: "code.search.query", in: window)
        _ = CodeCommands(model: model)
        // As a tile does; not tapped, as Search has the keyboard and the strip may be hidden for it.
        model.choose(.git)
        try await wait(for: "code.search.query", gone: true, in: window)
        XCTAssertEqual(model.phoneTab, .git)
    }

    /// The editor under the other modes is the one the person left: the same view, caret and place.
    func testTheEditorSurvivesFilesAndSenko() async throws {
        let text = (1...300).map { "let line\($0) = \($0)\n" }.joined()
        let (model, _) = try await fx.workspace(try await fx.project("Keep", ["a.swift": text]), open: ["a.swift"])
        model.choose(.code)
        let window = hosted(model)
        func editor() -> CodeTextView? { hosting.elements(in: window).lazy.compactMap { $0 as? CodeTextView }.first }
        try await wait("the editor shows") { hosting.settle(window, turns: 1); return editor().map { $0.bounds.height > 0 } == true }
        let view = try XCTUnwrap(editor())
        let caret = [CodeSel(caret: CodePos(line: 120, col: 3))]
        view.selections = caret
        view.scroll(toLine: 110)
        hosting.settle(window)
        let place = view.contentOffset.y
        XCTAssertGreaterThan(place, 0)

        model.choose(.files)
        try await wait("Files shows") { hosting.settle(window); return isSelected("code.tab.files", in: window) }
        try tap("code.workspace.ask", in: window)
        try await wait(for: "code.senko.panel", in: window)
        try tap("code.tab.code", in: window)
        try await wait("Code shows") { hosting.settle(window); return isSelected("code.tab.code", in: window) }
        XCTAssertTrue(editor() === view, "not made again")
        XCTAssertTrue(model.view === view)
        XCTAssertEqual(view.selections, caret)
        XCTAssertEqual(view.contentOffset.y, place, accuracy: 0.5)
    }

    /// Escape acts on what is on screen: the editor's cards go with it, and a find it left open doesn't take the key.
    func testEscapeSkipsWhatTheEditorTookWithIt() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Escape", ["a.swift": "a\n"]), open: ["a.swift"])
        let (commands, view) = commands(model)
        defer { withExtendedLifetime(view) {} }
        model.choose(.code)
        commands.run(.find)
        XCTAssertTrue(commands.find.isOpen)
        commands.run(.projectSearch)
        XCTAssertEqual(commands.stage, .search)
        let escape = UIKeyCommand(title: "", action: #selector(UIResponder.resignFirstResponder), input: UIKeyCommand.inputEscape,
                                  propertyList: CodeKeyCommands.escape)
        commands.perform(key: escape)
        XCTAssertEqual(commands.stage, .code, "the first Escape closes Search")
        XCTAssertTrue(commands.find.isOpen)
        commands.perform(key: escape)
        XCTAssertFalse(commands.find.isOpen)

        let window = hosted(model)
        try await wait("the editor shows") { hosting.settle(window, turns: 1); return canUndo(in: window) }
        let tab = try XCTUnwrap(model.active)
        model.hover = CodeHoverShown(tab: tab.id, revision: tab.revision, pos: CodePos(line: 0, col: 0), diagnostics: [], loading: true)
        model.choose(.files)
        try await wait("the card goes") { hosting.settle(window, turns: 1); return model.hover == nil }
    }

    // MARK: Wide

    /// The mode column holds what the stage can show, and Files over it, which shows and hides the pane beside the stage.
    func testWideModesAreCodeGitRunAndFilesToggles() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Modes", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        let window = try await wide(model)
        try await wait(for: "code.tab.files", in: window)
        try await wait(for: "code.files.tree", in: window)
        let column = try ["code.tab.files", "code.tab.code", "code.tab.git", "code.tab.run"].map { try frame($0, in: window) }
        for place in column {
            XCTAssertGreaterThanOrEqual(place.minX, 0)
            XCTAssertLessThanOrEqual(place.maxX, CodeLayout.modeColumn)
        }
        XCTAssertEqual(column.map(\.minY), column.map(\.minY).sorted(), "Files first")
        func shows() -> [String] { ["files", "code", "git", "run"].filter { isSelected("code.tab.\($0)", in: window) } }
        XCTAssertEqual(shows(), ["files", "code"])
        XCTAssertGreaterThanOrEqual(try frame("code.files.tree", in: window).minX, CodeLayout.modeColumn)

        for mode in ["git", "run", "code"] {
            try tap("code.tab.\(mode)", in: window)
            try await wait("\(mode) shows") { hosting.settle(window, turns: 1); return shows() == ["files", mode] }
            XCTAssertEqual(model.phoneTab.rawValue, mode)
        }
        try tap("code.tab.files", in: window)
        try await wait(for: "code.files.tree", gone: true, in: window)
        XCTAssertEqual(shows(), ["code"], "the stage shows what it did")
        XCTAssertTrue(model.panes.filesHidden)
        let text = try XCTUnwrap(editor(in: window))
        XCTAssertEqual(text.convert(text.bounds, to: window).minX, CodeLayout.modeColumn, accuracy: 0.5, "no strip is left beside it")
        try tap("code.tab.git", in: window)
        try await wait("Git shows") { hosting.settle(window, turns: 1); return shows() == ["git"] }
        try tap("code.tab.files", in: window)
        try await wait(for: "code.files.tree", in: window)
        XCTAssertEqual(shows(), ["files", "git"])
        XCTAssertFalse(hosting.ids(in: window).contains { $0.hasPrefix("code.pane.") && !$0.hasPrefix("code.pane.divider") }, "no tabs in the middle")
    }

    func testChoosingGitKeepsSenkosColumn() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Column", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        model.senkoOpen = true
        let window = try await wide(model)
        try await wait(for: "code.senko.panel", in: window)
        for mode in ["git", "run", "code"] {
            try tap("code.tab.\(mode)", in: window)
            try await wait("\(mode) shows") { hosting.settle(window, turns: 1); return isSelected("code.tab.\(mode)", in: window) }
            XCTAssertTrue(model.senkoOpen, mode)
            let panel = try frame("code.senko.panel", in: window)
            XCTAssertEqual(panel.maxX, 1194, accuracy: 0.5, mode)
            XCTAssertEqual(panel.width, 378, accuracy: 0.5, mode)
        }
        XCTAssertTrue(canUndo(in: window), "Senko beside the editor takes nothing from it")
    }

    /// Too narrow for the column beside a 360 editor: the panel is in the stage's place, beside Files.
    func testSenkoFillsTheStageWhenItsColumnDoesNotFit() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Fill", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        model.senkoOpen = true
        let window = try await wide(model, width: 669)
        try await wait(for: "code.senko.panel", in: window)
        XCTAssertEqual(model.layout, .wide)
        let panel = try frame("code.senko.panel", in: window), tree = try frame("code.files.tree", in: window)
        XCTAssertGreaterThanOrEqual(panel.minX, tree.maxX)
        XCTAssertEqual(panel.maxX, 669, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(panel.width, 360)
        XCTAssertFalse(isSelected("code.tab.code", in: window), "no mode shows")
        XCTAssertTrue(isSelected("code.tab.files", in: window), "Files does")
        XCTAssertFalse(canUndo(in: window))
        try tap("code.workspace.ask", in: window)
        try await wait(for: "code.senko.panel", gone: true, in: window)
        XCTAssertTrue(isSelected("code.tab.code", in: window))
    }

    func testChoosingAModeClosesSenkoWhereItFillsTheStage() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Close", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        let window = try await wide(model, width: 669)
        for mode in ["git", "run", "code"] {
            model.senkoOpen = true
            try await wait(for: "code.senko.panel", in: window)
            try tap("code.tab.\(mode)", in: window)
            try await wait(for: "code.senko.panel", gone: true, in: window)
            XCTAssertFalse(model.senkoOpen, mode)
            XCTAssertTrue(isSelected("code.tab.\(mode)", in: window), mode)
        }
    }

    func testAskButtonShowsAndHidesTheColumn() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Ask", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        let window = try await wide(model)
        try await wait("the editor shows") { hosting.settle(window, turns: 1); return editor(in: window) != nil && model.layout == .wide }
        try await wait(for: "code.senko.panel", gone: true, in: window)
        let text = try XCTUnwrap(editor(in: window))
        func edge() -> CGFloat { text.convert(text.bounds, to: window).maxX }
        XCTAssertEqual(edge(), 1194, accuracy: 0.5, "the editor has the room")
        try tap("code.workspace.ask", in: window)
        try await wait(for: "code.senko.panel", in: window)
        XCTAssertTrue(isSelected("code.workspace.ask", in: window))
        XCTAssertLessThanOrEqual(edge(), try frame("code.senko.panel", in: window).minX + 0.5)
        try tap("code.workspace.ask", in: window)
        try await wait(for: "code.senko.panel", gone: true, in: window)
        XCTAssertEqual(edge(), 1194, accuracy: 0.5)
        XCTAssertTrue(editor(in: window) === text)
    }

    /// Files or Search takes the column's room on an iPad held upright. What is being typed in stays in front: Senko closes
    /// over the editor's keyboard, and covers the stage when its own field has the keyboard, or nothing has.
    func testWhatIsTypedInStaysInFrontWhenTheColumnStopsFitting() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Typing", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        model.panes.filesHidden = true
        let window = try await wide(model, width: 834)
        let text = try XCTUnwrap(editor(in: window))
        func openBesideTheEditor() async throws {
            if text.commandHost?.search.shown == true { text.commandHost?.closeSearch() }
            model.panes.filesHidden = true
            model.senkoOpen = true
            try await wait(for: "code.senko.field", in: window)
            try await rest(window)
            XCTAssertFalse(model.senkoCoversStage, "Senko has a column")
        }

        try await openBesideTheEditor()
        XCTAssertTrue(text.becomeFirstResponder())
        text.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        try tap("code.tab.files", in: window)
        try await wait(for: "code.files.tree", in: window)
        try await rest(window)
        XCTAssertFalse(model.senkoOpen)
        XCTAssertTrue(isSelected("code.tab.code", in: window))
        XCTAssertTrue(text.isFirstResponder, "the keyboard stays")
        XCTAssertEqual(text.markedTextRange.flatMap { text.text(in: $0) }, "にほ", "the composition goes on")

        try await openBesideTheEditor()
        XCTAssertTrue(text.becomeFirstResponder())
        text.commandHost?.run(.projectSearch)
        try await wait(for: "code.search.query", in: window)
        try await rest(window)
        XCTAssertFalse(model.senkoOpen, "Search from the editor's keyboard")
        XCTAssertTrue(isSelected("code.tab.code", in: window))

        for typing in [true, false] {
            try await openBesideTheEditor()
            window.endEditing(true)
            if typing { XCTAssertTrue(try XCTUnwrap(hosting.element("code.senko.field", in: window)).accessibilityActivate()) }
            try await rest(window)
            XCTAssertFalse(text.isFirstResponder)
            try tap("code.tab.files", in: window)
            try await wait(for: "code.files.tree", in: window)
            try await rest(window)
            XCTAssertTrue(model.senkoOpen, "its field has the keyboard: \(typing)")
            XCTAssertTrue(model.senkoCoversStage)
            XCTAssertNotNil(window.codeFirstResponder, "the shortcuts work")
        }
    }

    /// The find bar and Git's commit form are typed in too: Files takes the column's room, and they stay in front.
    func testAFieldOfTheStageStaysInFrontWhenTheColumnStopsFitting() async throws {
        let recent = try await fx.project("Fields", ["a.swift": "a\n"])
        try CodeGitFixtures.initRepository(at: fx.root(recent))
        let (model, _) = try await fx.workspace(recent, open: ["a.swift"])
        model.choose(.code)
        model.panes.filesHidden = true
        let window = try await wide(model, width: 834)
        let commands = try XCTUnwrap(editor(in: window)?.commandHost)
        await model.git?.refresh()
        await model.git?.stageAll()
        for (mode, id) in [(CodePhoneTab.code, "code.find.query"), (.git, "code.git.commitMessage")] {
            model.panes.filesHidden = true
            model.choose(mode)
            model.senkoOpen = true
            if mode == .code { commands.run(.find) }
            func field() -> UIView? {
                hosting.elements(in: window).lazy.compactMap { $0 as? UIView }.first { $0.accessibilityIdentifier == id && $0 is UITextInput }
            }
            try await wait(for: "code.senko.field", in: window)
            try await wait(id, { hosting.settle(window, turns: 1); return field() != nil })
            try await rest(window)
            XCTAssertFalse(model.senkoCoversStage, "Senko has a column")
            let typed = try XCTUnwrap(field())
            XCTAssertTrue(typed.isFirstResponder || typed.becomeFirstResponder(), id)
            try tap("code.tab.files", in: window)
            try await wait(for: "code.files.tree", in: window)
            try await rest(window)
            XCTAssertFalse(model.senkoOpen, id)
            XCTAssertTrue(typed.isFirstResponder, id)
        }
    }

    /// Going to the background, a window may be laid out at another size for its picture. What it does to the panes there is
    /// nothing the person did: Senko's column is as it was on the return. A size that stays applies then.
    func testABackgroundSizeLeavesSenkoOpen() async throws {
        let method = try XCTUnwrap(class_getInstanceMethod(UIScene.self, #selector(getter: UIScene.activationState)))
        let original = method_getImplementation(method)
        var state = UIScene.ActivationState.foregroundActive
        let getter: @convention(block) (AnyObject) -> Int = { _ in state.rawValue }
        let replacement = imp_implementationWithBlock(getter)
        method_setImplementation(method, replacement)
        defer { method_setImplementation(method, original); imp_removeBlock(replacement) }

        let (model, _) = try await fx.workspace(try await fx.project("Away", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        model.senkoOpen = true
        let scene = Phase()
        let window = hosting.host(Phased(scene: scene, content: CodeWorkspaceView(model: model, sideRailOverride: false) {}),
                                  width: 1194, height: 1194, insets: .zero)
        try await wait("wide") { hosting.settle(window, turns: 1); return model.layout == .wide && editor(in: window) != nil }
        try await wait(for: "code.senko.panel", in: window)
        try await rest(window)
        let text = try XCTUnwrap(editor(in: window)), column = try frame("code.senko.panel", in: window)
        XCTAssertTrue(text.becomeFirstResponder())
        func show(_ width: CGFloat, _ now: UIScene.ActivationState) async throws {
            state = now
            window.frame = CGRect(x: 0, y: 0, width: width, height: 1194)
            scene.phase = now == .foregroundActive ? .active : .inactive
            try await rest(window)
        }

        try await show(834, .background)
        XCTAssertTrue(model.senkoOpen, "no one closed it")
        XCTAssertFalse(model.senkoCoversStage)
        XCTAssertTrue(text.isFirstResponder)
        try await show(1194, .foregroundActive)
        try await rest(window)
        XCTAssertTrue(model.senkoOpen)
        // It ends at the editor's keyboard now, so only its place across the window is the same.
        let back = try frame("code.senko.panel", in: window)
        XCTAssertEqual(back.minX, column.minX, accuracy: 0.5, "its column is back")
        XCTAssertEqual(back.width, column.width, accuracy: 0.5)

        // The window really is narrower on the return: what is being typed in stays in front.
        try await show(834, .background)
        XCTAssertTrue(model.senkoOpen)
        try await show(834, .foregroundActive)
        try await wait("the size applies") { hosting.settle(window, turns: 1); return !model.senkoOpen }
        XCTAssertTrue(text.isFirstResponder)
    }

    @Observable final class Phase { var phase = ScenePhase.active }

    private struct Phased<Content: View>: View {
        let scene: Phase
        let content: Content
        var body: some View { content.environment(\.scenePhase, scene.phase) }
    }

    /// Senko's panel goes with its field's keyboard, from its column or from over the stage: the workspace has the keys again
    /// (⌘S, ⌘P).
    func testHidingSenkoGivesTheKeysBack() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Back", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        for (width, button) in [(CGFloat(1194), "code.workspace.ask"), (669, "code.workspace.ask"), (669, "code.senko.minimize")] {
            model.senkoOpen = true
            let window = try await wide(model, width: width)
            try await wait(for: "code.senko.field", in: window)
            try await rest(window)
            XCTAssertTrue(try XCTUnwrap(hosting.element("code.senko.field", in: window)).accessibilityActivate())
            try await rest(window)
            XCTAssertFalse(window.codeFirstResponder is CodeKeyHostView, "the field has the keyboard")
            XCTAssertNotNil(window.codeFirstResponder)
            try tap(button, in: window)
            try await wait(for: "code.senko.panel", gone: true, in: window)
            try await rest(window)
            XCTAssertTrue(window.codeFirstResponder is CodeKeyHostView, "\(width) \(button)")
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    func testFilesPaneIsOnTheLeadingSideRightToLeft() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Right", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        model.senkoOpen = true
        let window = try await wide(model, direction: .rightToLeft)
        try await wait(for: "code.senko.panel", in: window)
        let tree = try frame("code.files.tree", in: window), panel = try frame("code.senko.panel", in: window)
        XCTAssertGreaterThanOrEqual(try frame("code.tab.files", in: window).minX, 1194 - CodeLayout.modeColumn)
        XCTAssertEqual(tree.maxX, 1194 - CodeLayout.modeColumn, accuracy: 2)
        XCTAssertGreaterThan(tree.minX, panel.maxX)
        XCTAssertEqual(panel.minX, 0, accuracy: 0.5)
        let divider = try frame("code.pane.divider.files", in: window)
        XCTAssertEqual(divider.midX, tree.minX, accuracy: 2, "its divider is on the stage's side")
        XCTAssertEqual(try frame("code.pane.divider.senko", in: window).midX, panel.maxX, accuracy: 2)
    }

    /// Wide, folded and wide again: the editor is the same one, with its caret, its place and its Undo, and the panes keep
    /// the widths they were given.
    func testFoldKeepsTabsCaretAndPaneWidths() async throws {
        let text = (1...300).map { "let line\($0) = \($0)\n" }.joined()
        let (model, _) = try await fx.workspace(try await fx.project("Fold", ["a.swift": text, "b.swift": "b\n"]), open: ["b.swift", "a.swift"])
        model.choose(.code)
        model.panes = CodePanes(files: 300, senko: 340)
        let window = try await wide(model)
        try await wait("the editor shows") { hosting.settle(window, turns: 1); return canUndo(in: window) && editor(in: window) != nil }
        let view = try XCTUnwrap(editor(in: window))
        let caret = [CodeSel(caret: CodePos(line: 120, col: 3))]
        view.selections = [CodeSel(caret: CodePos(line: 120, col: 0))]
        view.insertText("abc")
        view.scroll(toLine: 110)
        hosting.settle(window)
        let place = view.contentOffset.y
        XCTAssertGreaterThan(place, 0)
        XCTAssertEqual(view.selections, caret)

        for size in [CGSize(width: 466, height: 951), CGSize(width: 1194, height: 1194)] {
            window.frame = CGRect(origin: .zero, size: size)
            let layout: CodeLayoutMode = size.width < 600 ? .phone : .wide
            try await wait("\(layout) shows") { hosting.settle(window, turns: 2); return model.layout == layout }
            try await rest(window)
            XCTAssertEqual(model.tabs.map(\.path), ["b.swift", "a.swift"])
            XCTAssertEqual(model.active?.path, "a.swift")
            XCTAssertTrue(editor(in: window) === view, "\(layout): not made again")
            XCTAssertEqual(view.selections, caret, "\(layout)")
            XCTAssertEqual(view.contentOffset.y, place, accuracy: 0.5, "\(layout)")
            XCTAssertEqual(view.undoManager?.canUndo, true, "\(layout)")
            XCTAssertTrue(canUndo(in: window), "\(layout)")
        }
        XCTAssertEqual(model.panes, CodePanes(files: 300, senko: 340))
        XCTAssertEqual(try frame("code.files.tree", in: window).width, 300, accuracy: 2)
        try tap("code.workspace.undo", in: window)
        try await wait("Undo takes back what was typed before the folds") {
            view.selections == [CodeSel(caret: CodePos(line: 120, col: 0))]
        }
    }

    /// Files and Search have no bar of their own while the pane is hidden, nor Go to file in Git and Run: the mode column has
    /// them there. Never two at once.
    func testGoToFileAndSearchAlwaysHaveOneButton() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Find", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        for width in [CGFloat(1194), 669] {
            model.panes.filesHidden = false
            let window = try await wide(model, width: width)
            func count(_ id: String) -> Int {
                hosting.elements(in: window).filter { SlidesHosting.identifier($0) == id && $0.accessibilityTraits.contains(.button) }.count
            }
            try await wait(for: "code.files.tree", in: window)
            for hidden in [false, true] {
                model.panes.filesHidden = hidden
                for mode in [CodePhoneTab.code, .git, .run] {
                    model.choose(mode)
                    try await wait("\(mode) shows") { hosting.settle(window, turns: 4); return isSelected("code.tab.\(mode.rawValue)", in: window) }
                    XCTAssertEqual(count("code.workspace.quickOpen"), 1, "Go to file: \(width) \(mode), Files hidden \(hidden)")
                    XCTAssertEqual(count("code.files.search"), 1, "Search: \(width) \(mode), Files hidden \(hidden)")
                }
            }
            // Search opens in the Files pane's place, and closing it brings back what was there.
            try tap("code.files.search", in: window)
            try await wait(for: "code.search.query", in: window)
            XCTAssertEqual(count("code.files.search"), 0)
            XCTAssertFalse(isSelected("code.tab.files", in: window))
            try tap("code.search.close", in: window)
            try await wait(for: "code.search.query", gone: true, in: window)
            XCTAssertTrue(model.panes.filesHidden)
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// The open Duo held half open like a book: a long title ends at the fold, and no pane or button crosses it.
    func testALongTitleStopsAtTheFold() async throws {
        UserDefaults.standard.set("partiallyOpen", forKey: "debug.hingePosture")
        defer { UserDefaults.standard.removeObject(forKey: "debug.hingePosture") }
        let name = "A project with a name far too long for half of a window"
        let (model, _) = try await fx.workspace(try await fx.project(name, ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let window = try await wide(model, width: 669, rail: true, direction: direction)
            try await wait(for: "code.tab.files", in: window)
            let fold = try XCTUnwrap(CodeLayout.fold(posture: .partiallyOpen, size: window.bounds.size)).rect.minX
            for filesHidden in [false, true] {
                model.panes.filesHidden = filesHidden
                try await rest(window)
                for id in ["code.workspace.title", "code.workspace.close", "code.workspace.undo", "code.workspace.ask", "code.tab.files",
                           "code.files.tree", "code.workspace.quickOpen"] {
                    guard let place = hosting.element(id, in: window)?.accessibilityFrame else {
                        XCTAssertTrue(filesHidden, "\(id) is there")
                        continue
                    }
                    XCTAssertFalse(place.minX < fold - 0.5 && place.maxX > fold + 0.5, "\(id) at \(place), Files hidden \(filesHidden), \(direction)")
                }
                XCTAssertNil(hosting.element("code.pane.divider.files", in: window), "nothing to drag at the fold")
                let title = try frame("code.workspace.title", in: window)
                XCTAssertGreaterThan(title.width, 150, "it has the room up to the fold")
                let text = try XCTUnwrap(editor(in: window)), box = text.convert(text.bounds, to: window)
                XCTAssertFalse(box.minX < fold - 0.5 && box.maxX > fold + 0.5, "the editor at \(box), Files hidden \(filesHidden), \(direction)")
            }
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// The editor has the keyboard while the window unfolds: UIKit may say nothing new about it, and the panes end at it all
    /// the same. A frame that doesn't reach the screen's bottom takes no room: an undocked keyboard, or one from before the fold.
    func testUnfoldingWithTheKeyboardUp() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Unfold", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        let window = try await wide(model, width: 669)
        func fold(_ width: CGFloat, height: CGFloat = 951) async throws {
            window.frame = CGRect(x: 0, y: 0, width: width, height: height)
            let layout: CodeLayoutMode = width < 600 ? .phone : .wide
            try await wait("\(layout)") { hosting.settle(window, turns: 2); return model.layout == layout }
            try await rest(window)
        }
        func keyboard(_ frame: CGRect?) {
            NotificationCenter.default.post(name: frame == nil ? UIResponder.keyboardWillHideNotification : UIResponder.keyboardWillChangeFrameNotification,
                                            object: nil, userInfo: frame.map { [UIResponder.keyboardFrameEndUserInfoKey: $0] })
            hosting.settle(window)
        }
        func foot() throws -> CGFloat { try frame("code.terminal.slot", in: window).maxY }
        try await fold(466)
        keyboard(CGRect(x: 0, y: 600, width: 466, height: 351))
        XCTAssertNil(hosting.element("code.tab.git", in: window), "the strip is hidden for it")
        try await fold(669)
        XCTAssertEqual(try foot(), 600, accuracy: 1, "the panes end at the keyboard")
        keyboard(nil)
        XCTAssertEqual(try foot(), 951, accuracy: 1)
        keyboard(CGRect(x: 0, y: 600, width: 669, height: 351))
        XCTAssertEqual(try foot(), 600, accuracy: 1)
        let screen = window.screen.bounds
        keyboard(CGRect(x: 0, y: screen.maxY - 400, width: screen.width, height: 300))
        XCTAssertEqual(try foot(), 951, accuracy: 1, "it ends above the screen's bottom")
        // An iPad's window can hang below the screen (Stage Manager): the keyboard ends above the window's bottom there.
        try await fold(669, height: screen.height + 300)
        keyboard(CGRect(x: 0, y: screen.maxY - 300, width: screen.width, height: 300))
        XCTAssertEqual(try foot(), screen.maxY - 300, accuracy: 1, "a docked keyboard over a window that hangs below the screen")
        keyboard(nil)
        try await fold(466)
        XCTAssertNotNil(hosting.element("code.tab.git", in: window), "nothing of it is left")
    }

    // MARK: The bar

    /// The bar's Undo follows what is shown, not when the text view connects, which nothing tells the bar: on a phone after a
    /// binary file, on wide after Git, which takes the editor away.
    func testUndoIsOnAgainOnceTheEditorIsBack() async throws {
        let files = ["a.swift": "a\n", "b.bin": "\u{0}\u{1}\u{0}"]
        let (model, _) = try await fx.workspace(try await fx.project("Back", files), open: ["a.swift", "b.bin"])
        XCTAssertEqual(model.active?.kind, .binary)
        model.choose(.code)
        let phone = hosted(model)
        try await wait("Undo is off") { hosting.settle(phone, turns: 1); return hosting.element("code.workspace.undo", in: phone) != nil && !canUndo(in: phone) }
        model.activate(try XCTUnwrap(model.tabs.first).id)
        try await wait("Undo is on after the binary file") { hosting.settle(phone, turns: 1); return canUndo(in: phone) }
        phone.isHidden = true
        phone.rootViewController = nil

        let (second, _) = try await fx.workspace(try await fx.project("Wide", ["a.swift": "a\n"]), open: ["a.swift"])
        second.choose(.git)
        let size = CGSize(width: 1210, height: 834)
        let wide = hosting.host(CodeWorkspaceView(model: second, sideRailOverride: false) {}.environment(\.windowSize, size),
                                width: size.width, height: size.height, insets: .zero)
        try await wait("wide shows Git") {
            hosting.settle(wide, turns: 1)
            return second.layout == .wide && hosting.element("code.workspace.undo", in: wide) != nil && !canUndo(in: wide)
        }
        second.choose(.code)
        try await wait("Undo is on after Git") { hosting.settle(wide, turns: 1); return canUndo(in: wide) }
    }

    func testUndoIsDisabledOutsideTheCodeMode() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Undo", ["a.swift": "a\n"]), open: ["a.swift"])
        let (commands, view) = commands(model)
        defer { withExtendedLifetime(view) {} }
        model.choose(.code)
        XCTAssertTrue(commands.shellCommands {}.canUndo)
        XCTAssertTrue(commands.shellCommands {}.canRedo)
        for mode in [CodePhoneTab.files, .git, .run] {
            model.choose(mode)
            XCTAssertFalse(commands.shellCommands {}.canUndo, "\(mode)")
            XCTAssertFalse(commands.shellCommands {}.canRedo, "\(mode)")
        }
        model.choose(.code)
        model.senkoOpen = true
        XCTAssertFalse(commands.shellCommands {}.canUndo, "under Senko's panel")
        XCTAssertFalse(commands.shellCommands {}.canRedo)
    }

    /// Git's stage bar stays 48 tall at the largest text size: all icons there, the branch too, which is still spoken.
    func testGitBarKeepsItsHeightAtTheLargestTextSize() async throws {
        let recent = try await fx.project("Bar", ["a.swift": "a\n"])
        try CodeGitFixtures.initRepository(at: fx.root(recent))
        let (model, _) = try await fx.workspace(recent, open: ["a.swift"])
        let git = try XCTUnwrap(model.git)
        await git.refresh()
        let branch = try XCTUnwrap(git.status?.branch)
        func height(_ view: some View, _ size: DynamicTypeSize) -> CGFloat {
            UIHostingController(rootView: view.dynamicTypeSize(size))
                .sizeThatFits(in: CGSize(width: Self.folded.width - UIEdgeInsets.duoFolded.right, height: .greatestFiniteMagnitude)).height
        }
        XCTAssertGreaterThan(height(SenkoStageBar { CodeGitAction(git: git, kind: .branch, circle: false) }, .accessibility5), 48,
                             "the name would make it taller")
        for size in [DynamicTypeSize.large, .accessibility1, .accessibility5] {
            XCTAssertEqual(height(CodeGitBar(git: git), size), StudioShellMetrics.stageBar, accuracy: 0.5, "\(size)")
        }

        let window = hosting.host(CodeGitBar(git: git), width: 382, height: 120, typeSize: .accessibility5, safeArea: false, insets: .zero)
        try await wait(for: "code.git.branchPicker", in: window)
        XCTAssertEqual(hosting.element("code.git.branchPicker", in: window)?.accessibilityLabel, "Branch \(branch)")
        for id in ["code.git.branchPicker", "code.git.pull", "code.git.push"] {
            XCTAssertLessThanOrEqual(try frame(id, in: window).width, 48.5, "\(id) is a circle")
        }
    }

    /// Folded beside the Duo's rail, every mode has the same four things there: Git's and Run's own actions are in the stage
    /// bar, and nothing of the workspace reaches under the rail.
    func testGitAndRunAddNothingToTheRail() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Rail", ["a.swift": "a\n", ".git/HEAD": "ref: refs/heads/main\n"]),
                                                open: ["a.swift"])
        model.choose(.code)
        let window = hosted(model, rail: true)
        let edge = Self.folded.width - UIEdgeInsets.duoFolded.right
        let expected: Set = ["code.workspace.close", "code.workspace.undo", "code.workspace.redo", "code.workspace.ask"]
        for mode in [CodePhoneTab.code, .files, .git, .run] {
            model.choose(mode)
            try await wait("\(mode) shows") { hosting.settle(window); return isSelected("code.tab.\(mode.rawValue)", in: window) }
            let controls = hosting.elements(in: window).filter {
                $0.accessibilityTraits.contains(.button) && $0.accessibilityFrame.width > 0 && $0.accessibilityFrame.maxX > edge + 0.5
            }
            XCTAssertEqual(Set(controls.compactMap(SlidesHosting.identifier)), expected, "\(mode)")
            XCTAssertTrue(controls.allSatisfy { $0.accessibilityFrame.minX >= edge - 0.5 }, "\(mode): nothing crosses into the rail")
        }
    }

    /// The file tabs keep off the rail, which is on the right in every language: in right-to-left they start beside it.
    func testFileTabsKeepOffTheRail() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Tabs", ["a.swift": "a\n"]), open: ["a.swift"])
        model.choose(.code)
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let window = hosted(model, rail: true, direction: direction)
            try await wait(for: "code.tabs", in: window)
            let tabs = try frame("code.tabs", in: window)
            let scroll = try XCTUnwrap(scrollView(at: CGPoint(x: tabs.midX, y: tabs.midY), in: window))
            let shown = scroll.convert(scroll.bounds, to: window)
            XCTAssertLessThanOrEqual(shown.maxX, Self.folded.width - UIEdgeInsets.duoFolded.right + 0.5, "\(direction)")
            XCTAssertGreaterThan(shown.width, 300, "it keeps the strip's width")
        }
    }

    /// Nothing of Senko's empty panel takes touches under the rail but its own two buttons: neither its scroll view nor its
    /// paper, which no view of UIKit's shows. What lies under it there gets them.
    func testSenkosEmptyPanelLeavesTheRailItsTouches() async throws {
        struct Under: UIViewRepresentable {
            let view: UIView
            func makeUIView(context: Context) -> UIView { view }
            func updateUIView(_ view: UIView, context: Context) {}
        }
        let (_, host) = try await fx.workspace(try await fx.project("Under", ["a.swift": "a\n"]))
        let under = UIView()
        under.backgroundColor = UIColor(patternImage: UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { drawing in
            UIColor.black.setFill()
            drawing.fill(CGRect(x: 0, y: 0, width: 2, height: 4))
        })
        let window = hosting.host(ZStack {
            Under(view: under).ignoresSafeArea()
            CodeSenkoView(host: host, minimize: {}, sideRail: true)
        }, width: Self.folded.width, height: Self.folded.height, insets: .duoFolded)
        try await wait(for: "code.senko.empty", in: window)
        let panel = try frame("code.senko.panel", in: window)
        let own = try ["code.senko.model", "code.senko.minimize"].map { try frame($0, in: window).insetBy(dx: -8, dy: -8) }
        let x = Self.folded.width - UIEdgeInsets.duoFolded.right / 2
        let points = stride(from: panel.minY + 4, to: panel.maxY, by: 20).map { CGPoint(x: x, y: $0) }
            .filter { point in !own.contains { $0.contains(point) } }
        XCTAssertGreaterThan(points.count, 10)
        for point in points { XCTAssertTrue(window.hitTest(point, with: nil) === under, "\(point)") }
        XCTAssertFalse(window.hitTest(CGPoint(x: panel.minX + 20, y: panel.midY), with: nil) === under, "the panel has its own touches")
        // Its paper is drawn over what is under it, and stops at the rail.
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertEqual(try inks(image, in: CGRect(x: panel.minX + 4, y: panel.midY, width: 12, height: 12)), 1, "paper")
        XCTAssertGreaterThan(try inks(image, in: CGRect(x: x, y: panel.maxY - 20, width: 12, height: 12)), 1, "the rail's own ground")
    }

    /// Beside the rail, Senko's panel ends at its own keyboard, with the composer over it.
    func testSenkosPanelEndsAtItsKeyboard() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Keys", ["a.swift": "a\n"]), open: ["a.swift"])
        model.senkoOpen = true
        let window = hosted(model, rail: true)
        try await wait(for: "code.senko.field", in: window)
        let before = try frame("code.senko.panel", in: window)
        var keyboard: CGRect?
        let frames = NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
            .sink { keyboard = $0.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect }
        defer { frames.cancel() }
        let field = try XCTUnwrap(hosting.elements(in: window).lazy.compactMap { $0 as? UITextView }
            .first { $0.accessibilityIdentifier == "code.senko.field" })
        // A bar of its own, so something comes up with a hardware keyboard attached too.
        let bar: CGFloat = 60
        field.inputAccessoryView = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: bar))
        XCTAssertTrue(field.accessibilityActivate())
        defer { field.resignFirstResponder() }
        try await wait("the keyboard") { keyboard != nil }
        hosting.settle(window, turns: 20)
        let top = try XCTUnwrap(keyboard).minY
        XCTAssertLessThan(top, before.maxY, "the keyboard comes up over the panel")
        let panel = try frame("code.senko.panel", in: window)
        // The test process counts the bar's height twice from its second keyboard on.
        XCTAssertLessThanOrEqual(panel.maxY, top + 1)
        XCTAssertGreaterThanOrEqual(panel.maxY, top - bar - 1)
        XCTAssertEqual(panel.minY, before.minY, accuracy: 0.5)
        XCTAssertLessThanOrEqual(try frame("code.senko.composer", in: window).maxY, top)
    }

    private func scrollView(at point: CGPoint, in window: UIWindow) -> UIView? {
        var hit = window.hitTest(point, with: nil)
        while let view = hit, !(view is UIScrollView) { hit = view.superview }
        return hit
    }

    /// Folded, Senko's model and Minimize are on the rail between ✕ and Undo: drawn there, not only in the accessibility tree
    /// (the shell draws none of its zones under the rail).
    func testSenkoHasItsButtonsOnTheRail() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Minimize", ["a.swift": "a\n"]), open: ["a.swift"])
        model.senkoOpen = true
        let window = hosted(model, rail: true)
        try await wait(for: "code.senko.minimize", in: window)
        hosting.settle(window)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        // The workspace's own circles stay drawn there too: the panel's paper keeps to its box.
        let circles = ["code.workspace.close", "code.senko.model", "code.senko.minimize", "code.workspace.undo"]
        var last: CGRect?
        for id in circles {
            let place = try frame(id, in: window)
            XCTAssertGreaterThanOrEqual(place.minX, Self.folded.width - UIEdgeInsets.duoFolded.right - 0.5, id)
            XCTAssertGreaterThan(try inks(image, in: place), 1, "\(id) is drawn")
            if let last { XCTAssertGreaterThanOrEqual(place.minY, last.maxY - 0.5, "\(id) is under the one before") }
            last = place
        }
        // And they take their touches: a scroll view that touches the safe area's edge runs on under the rail, unseen.
        try await wait(for: "code.senko.empty", in: window)
        for id in circles {
            let place = try frame(id, in: window)
            XCTAssertNil(scrollView(at: CGPoint(x: place.midX, y: place.midY), in: window), "\(id) is under a scroll view")
        }
        let panel = try frame("code.senko.panel", in: window), strip = try frame("code.tab.files", in: window)
        XCTAssertLessThanOrEqual(panel.maxY, strip.minY + 0.5, "the strip stays under the panel")
        let edge = Self.folded.width - UIEdgeInsets.duoFolded.right
        XCTAssertGreaterThan(try inks(image, in: CGRect(x: edge - 2, y: panel.midY, width: 4, height: 1)), 1, "the hairline beside the rail")

        try tap("code.senko.minimize", in: window)
        XCTAssertFalse(model.senkoOpen)
        try await wait(for: "code.senko.panel", gone: true, in: window)
    }

    /// How many colours are in `rect` of `image`: one where nothing is drawn.
    private func inks(_ image: UIImage, in rect: CGRect) throws -> Int {
        let area = rect.applying(CGAffineTransform(scaleX: image.scale, y: image.scale)).integral
        let part = try XCTUnwrap(image.cgImage?.cropping(to: area))
        var data = [UInt32](repeating: 0, count: part.width * part.height)
        data.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: part.width, height: part.height, bitsPerComponent: 8,
                      bytesPerRow: part.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        }
        return Set(data).count
    }

    private func isSelected(_ id: String, in window: UIWindow) -> Bool {
        hosting.element(id, in: window)?.accessibilityTraits.contains(.selected) ?? false
    }

    // MARK: The slots

    /// A request that waits shows over the strip in whatever mode is up, and its button brings Senko's panel to it.
    func testApprovalBannerShowsAboveTheStripAndOpensSenko() async throws {
        let (model, host) = try await fx.workspace(try await fx.project("Ask", ["a.swift": "a\n"]))
        model.choose(.files)
        let window = hosted(model)
        XCTAssertNil(hosting.element("code.approve.banner", in: window), "nothing waits yet")
        let asking = Task {
            await EditorToolCall.$id.withValue("del1") { await host.handle(name: "file_delete", argumentsJSON: codeArgs(["path": "a.swift"])) }
        }
        try await wait("the request waits") { host.agentTools.broker.current != nil }
        let request = try XCTUnwrap(host.agentTools.broker.current)
        try await wait("the banner shows") { hosting.settle(window); return hosting.element("code.approve.banner", in: window) != nil }
        let banner = try frame("code.approve.banner", in: window), strip = try frame("code.tab.files", in: window)
        XCTAssertLessThanOrEqual(banner.maxY, strip.minY + 0.5)
        XCTAssertGreaterThan(banner.minY, Self.phone.height / 2, "at the bottom, over the strip")

        // As if its card had been scrolled away from since it came: showing it asks for the scroll again.
        let key = request.cardID ?? request.toolUseID
        host.approvalScreen.revealed.insert(key)
        XCTAssertTrue(try XCTUnwrap(hosting.element("code.approve.banner.show", in: window)).accessibilityActivate())
        XCTAssertTrue(model.senkoOpen)
        XCTAssertFalse(host.approvalScreen.revealed.contains(key), "its card is to be brought into view")
        XCTAssertEqual(model.phoneTab, .files, "the mode is kept under the panel")
        try await wait("the panel shows") { hosting.settle(window); return hosting.element("code.senko.panel", in: window) != nil }

        host.agentTools.broker.answer(toolUseID: "del1", allow: false)
        _ = await asking.value
    }

    func testStatusLineOrderAndPath() async throws {
        let path = "Sources/Features/Settings/Appearance/Views/CodeStatusLineView.swift"
        var shown = 0
        func line(_ width: CGFloat) -> UIWindow {
            hosting.host(CodeStatusLine(language: "Swift", caret: CodePos(line: 11, col: 4), readOnly: false, path: path,
                                        showInFiles: { shown += 1 }, problems: .init(errors: 2)),
                         width: width, height: 60, safeArea: false, insets: .zero)
        }
        let ids = ["code.status.problems", "code.editor.status.caret", "code.editor.status.language"]
        let roomy = line(1200)
        let whole = try ids.map { try frame($0, in: roomy).width }
        // The path's own width: its button fills whatever room there is.
        let fullPath = try frame("path", in: hosting.host(Text(verbatim: path).senkoType(.caption).fixedSize().accessibilityIdentifier("path"),
                                                          width: 1200, height: 60, safeArea: false, insets: .zero))
        XCTAssertGreaterThan(try frame("code.status.path", in: roomy).width, fullPath.width, "all of it, with room")

        let window = line(380)
        let frames = try ids.map { try frame($0, in: window) }
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.width, whole[index], accuracy: 0.5, "\(ids[index]) is whole")
            XCTAssertGreaterThanOrEqual(frame.minX, -0.5)
            XCTAssertLessThanOrEqual(frame.maxX, 380.5)
        }
        let cut = try frame("code.status.path", in: window)
        XCTAssertGreaterThanOrEqual(cut.width, CodeStatusLine.leastPath - 0.5)
        XCTAssertLessThan(cut.width, fullPath.width, "the path is what gives way: cut, while the rest is whole")
        XCTAssertEqual(([cut] + frames).map(\.minX), ([cut] + frames).map(\.minX).sorted(), "path, problems, caret, language")
        XCTAssertEqual(hosting.element("code.status.path", in: window)?.accessibilityLabel, path, "VoiceOver reads all of it")

        let narrow = line(240)
        let folder = try frame("code.status.path", in: narrow)
        XCTAssertLessThan(folder.width, CodeStatusLine.leastPath, "no room for the text: its folder alone")
        XCTAssertGreaterThanOrEqual(folder.minX, -0.5)
        XCTAssertLessThanOrEqual(folder.maxX, try frame(ids[0], in: narrow).minX)
        XCTAssertEqual(hosting.element("code.status.path", in: narrow)?.accessibilityLabel, path)
        try tap("code.status.path", in: narrow)
        XCTAssertEqual(shown, 1, "it still shows the file in Files")
        for id in ids { XCTAssertLessThanOrEqual(try frame(id, in: narrow).maxX, 240.5, id) }
        // Whether the edits are saved is under the project's name.
        for window in [window, narrow] {
            let labels = Set(hosting.elements(in: window).compactMap(\.accessibilityLabel))
            XCTAssertTrue(labels.isDisjoint(with: ["Saved", "Edited", "Not saved"]), "\(labels)")
        }
    }

    func testGoToFileEndsTheTabStrip() async throws {
        let names = (1...8).map { "File\($0).swift" }
        let (model, _) = try await fx.workspace(try await fx.project("Tabs", Dictionary(uniqueKeysWithValues: names.map { ($0, "a\n") })))
        var asked = 0
        let window = hosting.host(CodeTabStrip(model: model) { asked += 1 }, width: 390, height: 100, safeArea: false, insets: .zero)
        let alone = try frame("code.workspace.quickOpen", in: window)
        XCTAssertGreaterThan(alone.maxX, 390 - 2 * alone.width, "at the end with no tab open")
        XCTAssertLessThanOrEqual(alone.maxX, 390.5)

        for name in names { await model.open(name) }
        XCTAssertEqual(model.tabs.count, names.count)
        hosting.settle(window)
        let button = try frame("code.workspace.quickOpen", in: window)
        XCTAssertEqual(button.minX, alone.minX, accuracy: 0.5, "more tabs than fit leave it where it is")
        XCTAssertLessThanOrEqual(try frame("code.tabs", in: window).maxX, button.minX + 0.5, "the tabs scroll beside it")
        XCTAssertTrue(try XCTUnwrap(hosting.element("code.workspace.quickOpen", in: window)).accessibilityActivate())
        XCTAssertEqual(asked, 1)
    }

    func testKeyboardBarCarriesDroppedRailTools() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Keys", ["a.swift": "a\n"]), open: ["a.swift"])
        let (commands, view) = commands(model)
        defer { withExtendedLifetime(view) {} }
        model.choose(.code)
        let bar = CodeKeyboardBar(commands: commands)
        let keys = bar.keyIDs
        XCTAssertEqual(bar.pinnedIDs, ["code.keys.hideKeyboard"], "the rail has the rest")
        bar.show(dropped: [.ask])
        XCTAssertEqual(bar.pinnedIDs, ["code.keys.ask", "code.keys.hideKeyboard"])
        XCTAssertEqual(bar.keyIDs, keys, "the scrolling keys are as they were")
        func ask(_ view: UIView) -> UIButton? {
            if let button = view as? UIButton, button.accessibilityIdentifier == "code.keys.ask" { return button }
            return view.subviews.lazy.compactMap(ask).first
        }
        let button = try XCTUnwrap(ask(bar))
        XCTAssertEqual(button.accessibilityLabel, "Ask Senko")
        XCTAssertNotNil(button.configuration?.image)
        button.sendActions(for: .primaryActionTriggered)
        XCTAssertTrue(model.senkoOpen)
        // Undo and Redo are keys of the bar already: neither comes twice.
        bar.show(dropped: [.undo, .redo, .ask])
        XCTAssertEqual(bar.pinnedIDs, ["code.keys.ask", "code.keys.hideKeyboard"])
        bar.show(dropped: [])
        XCTAssertEqual(bar.pinnedIDs, ["code.keys.hideKeyboard"])
    }

    // MARK: What Git and Run ask

    /// The question comes by itself when a fetch, pull or push fails. With the Project menu open it waits for it, and shows
    /// once it has gone.
    func testTheHostKeyQuestionComesAfterTheProjectMenu() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Key", ["a.swift": "a\n", ".git/HEAD": "ref: refs/heads/main\n"]))
        let git = try XCTUnwrap(model.git)
        model.choose(.git)
        let window = hosted(model)
        try tap("code.workspace.title", in: window)
        try await wait(for: "code.workspace.menu.close", in: window)
        git.hostKey = .unknown(BuildMachineHostKey(host: "github.com", port: 22, fingerprint: "SHA256:f"))
        hosting.settle(window, turns: 20)
        XCTAssertNotNil(hosting.element("code.workspace.menu.close", in: window), "the menu stays up")
        XCTAssertNil(hosting.element("code.machines.hostKey", in: window))
        try tap("code.workspace.menu.close", in: window)
        try await wait(for: "code.machines.hostKey", in: window)
        XCTAssertNotNil(git.hostKey)
        git.dismissHostKey()
        try await wait(for: "code.machines.hostKey", gone: true, in: window)
    }

    /// A question of Git's or Run's holds the menu's way only where it can show.
    func testAQuestionWaitsForItsMode() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Asks", ["a.swift": "a\n"]))
        let (commands, view) = commands(model)
        defer { withExtendedLifetime(view) {} }
        let git = try XCTUnwrap(model.git), run = try XCTUnwrap(model.run)
        let modes = [CodePhoneTab.files, .code, .git, .run]
        func asking() -> [CodePhoneTab] { modes.filter { model.choose($0); return commands.modeAsks } }
        for layout in [CodeLayoutMode.phone, .wide] {
            model.layout = layout
            XCTAssertEqual(asking(), [], "\(layout)")
            git.choosingBranch = true
            XCTAssertEqual(asking(), [.git], "\(layout)")
            git.choosingBranch = false
            run.editing = .new(CodeRunCommand(label: "Build", command: "make"), needsEdit: false)
            XCTAssertEqual(asking(), [.run], "\(layout)")
            run.editing = nil
        }
        model.layout = .phone
        git.choosingBranch = true
        model.choose(.git)
        model.senkoOpen = true
        XCTAssertFalse(commands.modeAsks, "Git is under Senko's panel")
    }

    // MARK: The Project menu

    /// Rename in the menu: a name that can't be used is refused aloud and the menu's field told; one taken while the project
    /// was open is found out once it is let go.
    func testARenameThatFailsSaysSo() async throws {
        let recent = try await fx.project("Named", ["a.swift": "a\n"])
        let (model, _) = try await fx.workspace(recent)
        let name = model.title
        await model.rename("up/down")
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.renamesRefused, 1)
        XCTAssertEqual(model.title, name)
        model.error = nil

        await model.rename("Next")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.renamesRefused, 1)
        XCTAssertEqual(model.title, "Next")
        try FileManager.default.createDirectory(at: fx.store.library.appendingPathComponent("Next"), withIntermediateDirectories: true)
        await model.close(answered: true)
        do {
            try await model.finishLeaving()
            XCTFail("the folder kept its name")
        } catch { XCTAssertEqual(error as? CodeFailure, .nameTaken) }
        XCTAssertEqual(fx.store.recent(recent.id)?.title, name)
        XCTAssertEqual(fx.text(recent, "a.swift"), "a\n")
    }

    /// A folder renamed in Files, opened from a library row that still has its old name: nobody asked for a name here, so
    /// leaving says nothing.
    func testAFolderRenamedInFilesIsNoFailedRename() async throws {
        let recent = try await fx.project("Row", ["a.swift": "a\n"])
        let moved = "Moved-\(UUID().uuidString.prefix(8))"
        try FileManager.default.moveItem(at: fx.root(recent), to: fx.store.library.appendingPathComponent(moved))
        let (model, _) = try await fx.workspace(recent, open: ["a.swift"])
        XCTAssertEqual(model.title, recent.title, "the row's name")
        XCTAssertEqual(fx.store.recent(recent.id)?.title, moved, "the folder's own, found as it opened")
        await model.close(answered: true)
        try await model.finishLeaving()
        XCTAssertEqual(fx.store.recent(recent.id)?.title, moved)
    }

    /// Delete, from the menu to the folder: asked about first, then the workspace closes, edits and all, and the files go once
    /// the screen that opened the project has let go too.
    func testDeleteRemovesTheProjectOnceItIsLetGo() async throws {
        let recent = try await fx.project("Delete", ["a.swift": "a\n"]), other = try await fx.project("Other", ["b.swift": "b\n"])
        let opener = CodeProjectOpener(coordinator: fx.coordinator)
        let opened = try await opener.open(recent.id)
        XCTAssertTrue(opened)
        let (model, _) = try await fx.workspace(recent, open: ["a.swift"])
        model.choose(.code)
        var left = 0
        let window = hosting.host(CodeWorkspaceView(model: model, sideRailOverride: false) { left += 1 }.environment(\.windowSize, Self.phone),
                                  width: Self.phone.width, height: Self.phone.height, insets: Self.phoneInsets)
        try await wait("the editor shows") { hosting.settle(window, turns: 1); return canUndo(in: window) }
        model.perform(.insert("X"))
        XCTAssertEqual(model.active?.dirty, true)

        try await chooseInMenu("code.workspace.menu.delete", in: window)
        try await answerAlert("Cancel", in: window)
        try await wait("the alert goes") { hosting.settle(window, turns: 1); return window.rootViewController?.presentedViewController == nil }
        XCTAssertEqual(left, 0)
        XCTAssertNil(model.removal)

        try await chooseInMenu("code.workspace.menu.delete", in: window)
        try await answerAlert("Delete", in: window)
        try await wait("the workspace is left") { left == 1 }
        XCTAssertNil(model.unsaved, "the edits go with the files, unasked")
        XCTAssertNotNil(fx.text(recent, "a.swift"), "still there while the opener holds it")
        await opener.close()
        try await model.finishLeaving()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fx.root(recent).path))
        XCTAssertNil(fx.store.recent(recent.id))
        XCTAssertEqual(fx.text(other, "b.swift"), "b\n")
        XCTAssertNotNil(fx.store.recent(other.id))
    }

    /// Remove from recents: Cancel on unsaved changes keeps the project open and forgets what was asked; done, the folder stays.
    func testRemoveFromRecentsStopsAtUnsavedChanges() async throws {
        let folder = fx.base.appendingPathComponent("Picked", isDirectory: true), file = folder.appendingPathComponent("a.swift")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("a\n".utf8).write(to: file)
        let recent = try await fx.coordinator.openFolder(folder)
        let opener = CodeProjectOpener(coordinator: fx.coordinator)
        let opened = try await opener.open(recent.id)
        XCTAssertTrue(opened)
        let (model, _) = try await fx.workspace(recent, open: ["a.swift"])
        model.choose(.code)
        var left = 0
        let window = hosting.host(CodeWorkspaceView(model: model, sideRailOverride: false) { left += 1 }.environment(\.windowSize, Self.phone),
                                  width: Self.phone.width, height: Self.phone.height, insets: Self.phoneInsets)
        try await wait("the editor shows") { hosting.settle(window, turns: 1); return canUndo(in: window) }
        model.perform(.insert("X"))
        // Changed on disk meanwhile: the last save can't settle it, so closing asks.
        try Data("theirs, longer\n".utf8).write(to: file)

        try await chooseInMenu("code.workspace.menu.forget", in: window)
        try await wait("closing asks") { hosting.settle(window, turns: 1); return model.unsaved == .project }
        XCTAssertEqual(model.removal, .forget)
        let cancelled = await model.resolveUnsaved(.cancel)
        XCTAssertFalse(cancelled)
        XCTAssertNil(model.removal, "the next ✕ only closes")
        XCTAssertEqual(left, 0)
        XCTAssertNotNil(fx.store.recent(recent.id))
        try await wait("the question goes") { hosting.settle(window, turns: 1); return window.rootViewController?.presentedViewController == nil }

        try await chooseInMenu("code.workspace.menu.forget", in: window)
        try await wait("closing asks again") { hosting.settle(window, turns: 1); return model.unsaved == .project }
        let discarded = await model.resolveUnsaved(.discard)
        XCTAssertTrue(discarded)
        await opener.close()
        try await model.finishLeaving()
        XCTAssertNil(fx.store.recent(recent.id))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "theirs, longer\n", "the folder and its files stay")
    }

    /// A folder opened in place isn't the app's to delete: its menu takes it off the recents, and says that.
    func testLinkedFolderHasNoDelete() async throws {
        var deleted = 0, forgotten = 0
        let actions = CodeShellActions(delete: { deleted += 1 }, forget: { forgotten += 1 })
        let forget = "code.workspace.menu.forget"

        let folder = fx.base.appendingPathComponent("Linked", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("a\n".utf8).write(to: folder.appendingPathComponent("a.swift"))
        let (linked, _) = try await fx.workspace(try await fx.coordinator.openFolder(folder))
        let (commands, view) = commands(linked)
        defer { withExtendedLifetime(view) {} }
        let menu = commands.shellMenu(actions)
        XCTAssertNil(menu.delete)
        XCTAssertNil(menu.appSection, "Code has no section of its own")
        XCTAssertEqual(menu.projectRows.last?.id, forget)
        menu.projectRows.last?.action()
        XCTAssertEqual(forgotten, 1)

        let (own, _) = try await fx.workspace(try await fx.project("Own", ["a.swift": "a\n"]))
        let (others, second) = self.commands(own)
        defer { withExtendedLifetime(second) {} }
        let library = others.shellMenu(actions)
        XCTAssertFalse(library.projectRows.contains { $0.id == forget })
        library.delete?()
        XCTAssertEqual(deleted, 1)
        XCTAssertEqual(forgotten, 1)
    }

    /// The person's own tap on Run, with the command and its target in front of them, is the only way a run starts.
    func testRunStartsOnlyFromTheRunView() async throws {
        let (model, _) = try await fx.workspace(try await fx.project("Run", ["a.swift": "a\n", "Makefile": "all:\n\techo made\n"]),
                                                open: ["a.swift"])
        let (commands, view) = commands(model)
        defer { withExtendedLifetime(view) {} }
        let run = try XCTUnwrap(model.run)
        for senko in [true, false] {
            for mode in [CodePhoneTab.files, .code, .git, .run] {
                model.choose(mode)
                model.senkoOpen = senko
                let tools = commands.shellTools, rows = commands.shellMenu(CodeShellActions(delete: {}, forget: {})).projectRows
                XCTAssertFalse((tools.map(\.id) + rows.map(\.id)).contains("code.run.start"))
                XCTAssertEqual(tools.count, 4)
                XCTAssertFalse(rows.isEmpty)
                XCTAssertFalse(commands.shellColumnTools.contains { $0.id == "code.run.start" })
                tools.forEach { $0.action() }
                rows.forEach { $0.action() }
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(run.state, .idle)
        XCTAssertNil(run.current)
        XCTAssertTrue(run.history.isEmpty)
    }
}
