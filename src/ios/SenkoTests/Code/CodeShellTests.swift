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
    private func hosted(_ model: CodeWorkspaceModel, rail: Bool = false) -> UIWindow {
        let size = rail ? Self.folded : Self.phone
        return hosting.host(CodeWorkspaceView(model: model, sideRailOverride: rail) {}.environment(\.windowSize, size),
                            width: size.width, height: size.height, insets: rail ? .duoFolded : Self.phoneInsets)
    }

    /// The commands of `model` with an editor of their own, as the workspace connects them.
    private func commands(_ model: CodeWorkspaceModel) -> (CodeCommands, CodeTextView) {
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        let commands = CodeCommands(model: model)
        commands.connect(view)
        return (commands, view)
    }

    private func tool(_ id: String, _ commands: CodeCommands, line: UInt = #line) throws -> SenkoToolStrip.Item {
        try XCTUnwrap(commands.shellTools.first { $0.id == id }, id, line: line)
    }

    private func frame(_ id: String, in window: UIWindow, line: UInt = #line) throws -> CGRect {
        try XCTUnwrap(hosting.element(id, in: window), id, line: line).accessibilityFrame
    }

    @nonobjc private func wait(_ what: String, _ done: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(done(), what, line: line)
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

    // MARK: The bar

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
        func line(_ width: CGFloat) -> UIWindow {
            hosting.host(CodeStatusLine(language: "Swift", caret: CodePos(line: 11, col: 4), readOnly: false, path: path,
                                        problems: .init(errors: 2, warnings: 1)),
                         width: width, height: 60, safeArea: false, insets: .zero)
        }
        let ids = ["code.status.problems", "code.editor.status.caret", "code.editor.status.language"]
        let roomy = line(1200)
        let whole = try ids.map { try frame($0, in: roomy).width }
        let fullPath = try frame("code.status.path", in: roomy)

        let window = line(380)
        let frames = try ids.map { try frame($0, in: window) }
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.width, whole[index], accuracy: 0.5, "\(ids[index]) is whole")
            XCTAssertGreaterThanOrEqual(frame.minX, -0.5)
            XCTAssertLessThanOrEqual(frame.maxX, 380.5)
        }
        let shown = try frame("code.status.path", in: window)
        XCTAssertGreaterThanOrEqual(shown.width, CodeStatusLine.leastPath - 0.5)
        XCTAssertLessThan(shown.width, fullPath.width, "the path is what gives way")
        XCTAssertEqual(([shown] + frames).map(\.minX), ([shown] + frames).map(\.minX).sorted(), "path, problems, caret, language")
        XCTAssertEqual(hosting.element("code.status.path", in: window)?.accessibilityLabel, path, "VoiceOver reads all of it")

        let narrow = line(240)
        XCTAssertNil(hosting.element("code.status.path", in: narrow), "no room for it")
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

    // MARK: The Project menu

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
