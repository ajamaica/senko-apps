import XCTest
import Foundation
import UIKit
@testable import Senko

/// Phase 5 iOS-C (Task 9b): code actions, organize imports and format. Actions list with the ones Code can't run disabled
/// and their reason (an action that only runs a server command is one: there is no "run anyway"); a chosen action's edit
/// is previewed whole and applied through the rename gate; Format sends the file's own indent and is applied with no
/// sheet only when its preview is exactly this one file, edited in place, with nothing unlisted. The server side is
/// scripted (`FakeEditsBackend`). Android twin: androidTest code/CodeActionsTest.kt.
@MainActor
final class CodeActionsTests: XCTestCase {
    private struct NoList: Error {}

    private var harness: CodeSenkoFixture?
    private var clock: Duration = .zero

    override func tearDown() async throws {
        await harness?.tearDown()
        harness = nil
    }

    private func workspace(_ fake: FakeEditsBackend) async throws -> (CodeWorkspaceModel, CodeTextView, CodeCommands) {
        let made = try await codeEditsWorkspace(self, fake)
        harness = made.harness
        return (made.model, made.view, made.commands)
    }

    func waitFor(_ timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    static let actions = """
    [{"title":"Run the fake fix","kind":"quickfix","unavailable":"runsCommand"},
     {"title":"Extract variable","kind":"refactor.extract","edit":"e2"},
     {"title":"Insert missing import","kind":"quickfix","isPreferred":true,"edit":"e1","commandSkipped":true},
     {"title":"Not now \\u202Egnorts","disabled":"Needs a selection \\u202Eevil"},
     {"title":"Resolve me","kind":"quickfix","action":"a1"}]
    """

    static func onePreview(_ path: String = "app.py", op: String = "edit", newPath: String? = nil, unlisted: Int = 0, extra: String = "") -> String {
        let renamed = newPath.map { ",\"newPath\":\"\($0)\"" } ?? ""
        return """
        {"preview":"p1","files":[{"path":"\(path)","op":"\(op)"\(renamed),"open":true,"edits":1,"more":false,"changes":[
         {"start":{"line":0,"col":0},"end":{"line":0,"col":0},"old":"","new":"import os\\n"}]}\(extra)],
         "fileCount":\(extra.isEmpty ? 1 : 2),"editCount":\(extra.isEmpty ? 1 : 2),"truncated":\(unlisted > 0),"unlisted":\(unlisted)}
        """
    }

    private func listed(_ model: CodeWorkspaceModel) async throws -> (CodeActionsModel, [CodeCodeAction]) {
        let actions = try XCTUnwrap(model.codeActions)
        let loaded = await waitFor { if case .list = actions.phase { return true } else { return false } }
        XCTAssertTrue(loaded, "\(actions.phase)")
        guard case .list(let list) = actions.phase else { throw NoList() }
        return (actions, list)
    }

    func testCommandPeriodOpensActions() async throws {
        let fake = FakeEditsBackend()
        fake.answers["codeActions"] = { _ in Self.actions }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        let keys = CodeKeyCommands.commands(for: commands)
        let key = try XCTUnwrap(keys.first { $0.input == "." && $0.modifierFlags == .command })
        XCTAssertFalse(key.attributes.contains(.disabled))
        commands.perform(key: key)
        let (_, list) = try await listed(model)
        XCTAssertEqual(list.map(\.title), ["Insert missing import", "Resolve me", "Extract variable", "Run the fake fix", "Not now \u{202E}gnorts"],
                       "preferred, then quick fixes, then the rest; the ones Code can't run last")
        XCTAssertTrue(fake.requests.contains { $0.contains("\"codeActions\"") && $0.contains("\"only\":[]") })
    }

    func testCommandOnlyActionIsDisabledWithItsReason() async throws {
        let fake = FakeEditsBackend()
        fake.answers["codeActions"] = { _ in Self.actions }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.codeActions)
        let (actions, list) = try await listed(model)
        let command = try XCTUnwrap(list.first { $0.title == "Run the fake fix" })
        XCTAssertFalse(command.choosable)
        XCTAssertEqual(command.reason, "This action only runs a command on the language server, and Code never runs those.")
        await actions.choose(command)
        XCTAssertEqual(fake.previews, [], "nothing previewed, nothing run")
        XCTAssertFalse(fake.kinds.contains("codeActionResolve"))
        let disabled = try XCTUnwrap(list.first { $0.disabled != nil })
        XCTAssertFalse(disabled.choosable)
        XCTAssertEqual(disabled.reason, "Not available: Needs a selection \\u{202E}evil", "the server's reason, plain")
        XCTAssertEqual(disabled.shownTitle, "Not now \\u{202E}gnorts")
    }

    func testQuickFixPreviewsAndAppliesOnceByTheHandle() async throws {
        let fake = FakeEditsBackend()
        fake.answers["codeActions"] = { _ in Self.actions }
        fake.preview = { _ in .success(Self.onePreview()) }
        fake.applyDelay = 0.2
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.codeActions)
        let (actions, list) = try await listed(model)
        actions.gate.useClockForTests({ [unowned self] in self.clock })
        let fix = list[0]
        XCTAssertTrue(fix.commandSkipped, "its command is skipped (and said so)")
        await actions.choose(fix)
        XCTAssertEqual(actions.phase, .preview(fix))
        XCTAssertEqual(fake.previews, [#"{"edit":"e1"}"#])
        let version = actions.gate.version
        XCTAssertFalse(actions.gate.canApply(version: version), "not before read and armed")
        actions.gate.laidOut(version: version)
        actions.gate.endVisibility(true, version: version)
        clock += .seconds(1)
        async let first: Void = actions.apply(version: version)
        async let second: Void = actions.apply(version: version)
        _ = await (first, second)
        XCTAssertEqual(fake.applies, [#"{"preview":"p1"}"#], "once, by the handle only")
        XCTAssertEqual(actions.phase, .done)
        XCTAssertEqual(fake.lifecycle, [], "nothing planned, started or stopped")
    }

    func testResolvedActionIsPreviewed() async throws {
        let fake = FakeEditsBackend()
        fake.answers["codeActions"] = { _ in Self.actions }
        fake.answers["codeActionResolve"] = { _ in #"{"title":"Resolve me","kind":"quickfix","edit":"e3"}"# }
        fake.preview = { _ in .success(Self.onePreview()) }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.codeActions)
        let (actions, list) = try await listed(model)
        await actions.choose(try XCTUnwrap(list.first { $0.title == "Resolve me" }))
        XCTAssertTrue(fake.requests.contains { $0.contains("\"codeActionResolve\":{\"handle\":\"a1\"}") })
        XCTAssertEqual(fake.previews, [#"{"edit":"e3"}"#])
        // A resolve that comes back command-only is disabled with its reason, never run.
        fake.answers["codeActionResolve"] = { _ in #"{"title":"Resolve me","unavailable":"runsCommand"}"# }
        commands.run(.codeActions)
        let (again, relisted) = try await listed(model)
        await again.choose(try XCTUnwrap(relisted.first { $0.title == "Resolve me" }))
        guard case .refused(let message, let code, _) = again.phase else { return XCTFail("\(again.phase)") }
        XCTAssertEqual(code, "runsCommand")
        XCTAssertTrue(message.contains("never runs"), message)
    }

    func testOrganizeImportsDisabledWithReason() async throws {
        let fake = FakeEditsBackend()
        fake.refusals["organizeImports"] = "noServer"
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.organizeImports)
        let actions = try XCTUnwrap(model.codeActions)
        let refused = await waitFor { if case .refused = actions.phase { return true } else { return false } }
        XCTAssertTrue(refused)
        guard case .refused(let message, _, let retry) = actions.phase else { return XCTFail() }
        XCTAssertEqual(message, "Not supported by Pyright.")
        XCTAssertFalse(retry)
        XCTAssertEqual(fake.kinds, ["organizeImports"])
        XCTAssertEqual(CodeShortcuts.match(key: "o", modifiers: [.alt, .shift], platform: "ios"), .organizeImports)
    }

    // MARK: Format

    func testFormatShortcutSendsTheFilesIndentAndAppliesWithoutASheet() async throws {
        let fake = FakeEditsBackend()
        fake.answers["format"] = { _ in #"{"edit":"f1"}"# }
        fake.preview = { _ in .success(Self.onePreview()) }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        let keys = CodeKeyCommands.commands(for: commands)
        let key = try XCTUnwrap(keys.first { $0.input == "f" && $0.modifierFlags == [.alternate, .shift] })
        commands.perform(key: key)
        let applied = await waitFor { !fake.applies.isEmpty }
        XCTAssertTrue(applied, "applied through the engine's apply")
        XCTAssertTrue(fake.requests.contains { $0.contains("\"format\":{\"insertSpaces\":true,\"tabSize\":4}") }, "Python: four spaces")
        XCTAssertEqual(fake.previews, [#"{"edit":"f1"}"#])
        XCTAssertEqual(fake.applies, [#"{"preview":"p1"}"#])
        XCTAssertNil(model.codeActions)
        XCTAssertNil(model.renaming, "no sheet")
        XCTAssertEqual(CodeIndent.settings(forLanguage: "go").insertSpaces, false)
        XCTAssertEqual(CodeIndent.settings(forLanguage: "typescript").tabSize, 2)
    }

    func testFormatWithAMultiFileCreateOrRenamePreviewIsRefused() async throws {
        let other = #",{"path":"lib/util.py","op":"edit","open":false,"edits":1,"more":false,"changes":[]}"#
        let cases = [("two files", Self.onePreview(extra: other)), ("a create", Self.onePreview(op: "create")),
                     ("a rename", Self.onePreview(op: "rename", newPath: "main.py")), ("unlisted", Self.onePreview(unlisted: 2)),
                     ("another file", Self.onePreview("lib/util.py"))]
        for (name, preview) in cases {
            let fake = FakeEditsBackend()
            fake.answers["format"] = { _ in #"{"edit":"f1"}"# }
            fake.preview = { _ in .success(preview) }
            let (model, view, commands) = try await workspace(fake)
            commands.run(.formatDocument)
            let noticed = await waitFor { model.intelligenceNotice != nil }
            XCTAssertTrue(noticed, name)
            XCTAssertEqual(fake.applies, [], "\(name): nothing applied")
            XCTAssertTrue(model.intelligenceNotice?.message.contains("beyond this file") == true, "\(name): \(model.intelligenceNotice?.message ?? "")")
            withExtendedLifetime(view) {}
            await model.close(answered: true)
            await harness?.tearDown()
            harness = nil
        }
    }

    func testFormatForAMovedBufferIsDropped() async throws {
        let fake = FakeEditsBackend()
        fake.answers["format"] = { _ in #"{"edit":"f1"}"# }
        fake.preview = { _ in .success(Self.onePreview()) }
        fake.delay = { kind in kind == "format" ? 0.4 : 0 }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.formatDocument)
        try await Task.sleep(for: .milliseconds(50))
        view.insertText("x")
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(fake.previews, [], "an answer for an older revision is dropped quietly")
        XCTAssertNil(model.intelligenceNotice)
    }

    func testAlreadyFormattedSaysSoQuietly() async throws {
        let fake = FakeEditsBackend()
        fake.answers["format"] = { _ in "null" }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        commands.run(.formatDocument)
        let noticed = await waitFor { model.intelligenceNotice != nil }
        XCTAssertTrue(noticed)
        XCTAssertEqual(model.intelligenceNotice?.offersServer, false)
        XCTAssertEqual(fake.previews, [])
    }

    // MARK: The gutter's lightbulb

    func testLightbulbOnDiagnosticLine() async throws {
        let fake = FakeEditsBackend()
        let commandOnly = #"[{"title":"Run the fake fix","kind":"quickfix","unavailable":"runsCommand"}]"#
        fake.answers["codeActions"] = { json in
            let line = ((try? JSONSerialization.jsonObject(with: json) as? [String: Any])?["pos"] as? [String: Any])?["line"] as? Int
            return line == 2 ? Self.actions : commandOnly
        }
        let (model, view, _) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        // The caret on line 3 (index 2, `helper()`): asked once for that line, after the pause.
        XCTAssertNil(model.lightbulb, "nothing before the pause")
        let shown = await waitFor { model.lightbulb?.line == 2 }
        XCTAssertTrue(shown, "a line with actions to choose shows the lightbulb")
        let asked = fake.requests.filter { $0.contains("\"codeActions\"") }
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].contains("\"pos\":{\"col\":0,\"line\":2}") && asked[0].contains("\"end\":{\"col\":8,\"line\":2}"), asked[0])
        // A tap opens the same list ⌘. opens.
        XCTAssertEqual(view.lightbulbLine, 2, "drawn in the text view, on its line")
        model.openLightbulb()
        let list = try XCTUnwrap(model.codeActions)
        XCTAssertEqual(list.purpose, .actions)
        // The list asks for exactly the range the lightbulb's own question used (the whole line), not the caret.
        let listed = await waitFor { fake.requests.filter { $0.contains("\"codeActions\"") }.count == 2 }
        XCTAssertTrue(listed)
        XCTAssertEqual(fake.requests.filter { $0.contains("\"codeActions\"") }.last, asked[0], "the same range")
        model.codeActions = nil
        // Another line, whose only action runs a server command: no lightbulb.
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 3, col: 1), to: CodeTextPosition(line: 3, col: 1))
        XCTAssertNil(model.lightbulb, "it goes with the caret's line")
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertNil(model.lightbulb, "nothing to choose: no lightbulb")
        // Typing: never asked per keystroke.
        let before = fake.kinds.filter { $0 == "codeActions" }.count
        for character in ["a", "b", "c", "d", "e"] { view.insertText(character) }
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertLessThanOrEqual(fake.kinds.filter { $0 == "codeActions" }.count - before, 1, "one ask after the typing paused")
        XCTAssertEqual(fake.lifecycle, [])
    }

    func testNoLightbulbWithoutAServer() async throws {
        let fake = FakeEditsBackend()
        fake.answers["codeActions"] = { _ in Self.actions }
        let made = try await codeEditsWorkspace(self, fake, running: false)
        harness = made.harness
        try await Task.sleep(for: .milliseconds(800))
        XCTAssertNil(made.model.lightbulb)
        XCTAssertEqual(fake.kinds, [], "nothing asked")
        withExtendedLifetime(made.view) {}
    }

    // MARK: The lightbulb in the text view (fix round 2)

    /// The button follows every scroll (placed in the gutter's own layout pass) and goes when its line leaves the screen;
    /// its 44-point target sits in its own lane, clear of the line numbers.
    func testLightbulbFollowsScrollingAndLeavesWithItsLine() throws {
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
        let lines = (0..<200).map { CodeStyledLine(text: "line \($0)", spans: [], styled: true) }
        view.cache = CodeLineCache(lineCount: 200) { first, n in Array(lines[Int(first)..<min(200, Int(first + n))]) }
        let narrow = view.gutterWidth
        view.showsLightbulbLane = true
        view.layoutIfNeeded()
        XCTAssertEqual(view.gutterWidth, narrow + CodeTextView.lightbulbLane, accuracy: 0.5, "the lane costs its width of text")
        view.lightbulbLine = 5
        view.layoutIfNeeded()
        let button = view.lightbulbButton
        func onItsLine() -> Bool {
            !button.isHidden && abs(button.frame.midY - (view.y(ofLine: 5) + view.lineHeight / 2)) < 1
                && button.frame.minX >= view.contentOffset.x - 0.5 && button.frame.maxX <= view.contentOffset.x + CodeTextView.lightbulbLane + 0.5
        }
        XCTAssertTrue(onItsLine(), "\(button.frame)")
        XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        XCTAssertEqual(button.accessibilityLabel, "Code actions for line 6")
        // VoiceOver (final fix wave, ruling 5): the text view is one accessibility element, so the bulb is reached as
        // its custom action, named with the line, present only while a bulb shows; it does what the tap does.
        var opened = 0
        view.onLightbulb = { opened += 1 }
        let action = try XCTUnwrap(view.accessibilityCustomActions?.first)
        XCTAssertEqual(view.accessibilityCustomActions?.map(\.name), ["Code actions for line 6"])
        XCTAssertEqual(action.actionHandler?(action), true)
        XCTAssertEqual(opened, 1)
        // Scrolled a little (and sideways): still on its line, still in the lane.
        view.contentOffset = CGPoint(x: 30, y: view.y(ofLine: 2))
        view.layoutIfNeeded()
        XCTAssertTrue(onItsLine(), "\(button.frame) offset \(view.contentOffset)")
        // Its line scrolled off the top: gone.
        view.contentOffset = CGPoint(x: 0, y: view.y(ofLine: 60))
        view.layoutIfNeeded()
        XCTAssertTrue(button.isHidden, "its line is off screen")
        // No server: no lane, no button.
        view.contentOffset = .zero
        view.showsLightbulbLane = false
        view.layoutIfNeeded()
        XCTAssertTrue(button.isHidden)
        XCTAssertEqual(view.gutterWidth, narrow, accuracy: 0.5)
        XCTAssertEqual(view.accessibilityCustomActions ?? [], [], "no bulb, no action")
        view.showsLightbulbLane = true
        XCTAssertEqual(view.accessibilityCustomActions?.map(\.name), ["Code actions for line 6"])
        view.lightbulbLine = nil
        XCTAssertEqual(view.accessibilityCustomActions ?? [], [], "the bulb went, so did its action")
    }
}
