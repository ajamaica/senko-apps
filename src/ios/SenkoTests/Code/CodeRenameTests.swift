import XCTest
import Foundation
import UIKit
@testable import Senko

/// Phase 5 iOS-C (Task 8b): rename through the engine's two steps. The current name comes from the buffer; Preview shows
/// the engine's preview whole; Rename stays off until the list's end was on screen, while anything is unlisted, and for a
/// second after the content changes; it applies once, by the preview's handle only; every refusal explains itself
/// (`stale` names the files and, for a closed one, says "Sync and restart" updates the machine's copy; `applyIncomplete`
/// names what was left changed); an applied open buffer shows the engine's answer as one undo step. The server side is
/// scripted (`FakeEditsBackend`); the buffers are the real engine's. Android twin: androidTest code/CodeRenameTest.kt.
@MainActor
final class CodeRenameTests: XCTestCase {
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

    static let twoFiles = """
    {"preview":"p1","files":[
     {"path":"app.py","op":"edit","open":true,"edits":2,"more":false,"changes":[
      {"start":{"line":2,"col":0},"end":{"line":2,"col":6},"old":"helper","new":"assist"},
      {"start":{"line":3,"col":0},"end":{"line":3,"col":6},"old":"helper","new":"assist"}]},
     {"path":"lib/util.py","op":"edit","open":false,"edits":1,"more":false,"changes":[
      {"start":{"line":0,"col":4},"end":{"line":0,"col":10},"old":"helper","new":"assist"}]}],
     "fileCount":2,"editCount":3,"truncated":false,"unlisted":0}
    """

    /// A rename sheet on app.py's `helper` (line 2), prepared, with the new name typed.
    private func renaming(_ fake: FakeEditsBackend, name: String = "assist") async throws -> (CodeWorkspaceModel, CodeRenameModel, CodeCommands, CodeTextView) {
        if fake.answers["prepareRename"] == nil {
            fake.answers["prepareRename"] = { _ in #"{"range":{"start":{"line":2,"character":0},"end":{"line":2,"character":6}},"placeholder":"server‮name"}"# }
        }
        if fake.answers["rename"] == nil { fake.answers["rename"] = { _ in #"{"edit":"h1"}"# } }
        let (model, view, commands) = try await workspace(fake)
        commands.run(.rename)
        let rename = try XCTUnwrap(model.renaming, "F2's command opens the sheet")
        let ready = await waitFor { rename.phase == .input }
        XCTAssertTrue(ready, "\(rename.phase)")
        rename.gate.useClockForTests({ [unowned self] in self.clock })
        rename.newName = name
        return (model, rename, commands, view)
    }

    private func previewed(_ rename: CodeRenameModel) async throws -> Int {
        await rename.requestPreview()
        XCTAssertEqual(rename.phase, .preview)
        return rename.gate.version
    }

    /// The sheet laid the preview out, its end came on screen, and a second passed.
    private func readAndArm(_ rename: CodeRenameModel, version: Int) {
        rename.gate.laidOut(version: version)
        rename.gate.endVisibility(true, version: version)
        clock += .milliseconds(1_001)
    }

    func testF2OpensRename() async throws {
        let fake = FakeEditsBackend()
        fake.answers["prepareRename"] = { _ in #"{"range":{"start":{"line":2,"character":0},"end":{"line":2,"character":6}}}"# }
        let (model, view, commands) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        let keys = CodeKeyCommands.commands(for: commands)
        let f2 = try XCTUnwrap(keys.first { $0.input == UIKeyCommand.f2 && $0.modifierFlags.isEmpty }, "F2 is listed")
        XCTAssertFalse(f2.attributes.contains(.disabled))
        XCTAssertEqual(CodeShortcuts.label(try XCTUnwrap(CodeShortcuts.listed(.rename))), "F2")
        commands.perform(key: f2)
        let rename = try XCTUnwrap(model.renaming)
        let ready = await waitFor { rename.phase == .input }
        XCTAssertTrue(ready)
        XCTAssertEqual(fake.kinds, ["prepareRename"])
    }

    func testRenameShowsPreviewCounts() async throws {
        let fake = FakeEditsBackend()
        fake.preview = { _ in .success(Self.twoFiles) }
        let (_, rename, _, view) = try await renaming(fake)
        defer { withExtendedLifetime(view) {} }
        XCTAssertEqual(rename.currentName, "helper", "the current name is the buffer's")
        XCTAssertEqual(rename.placeholder, "server\\u{202E}name", "the server's placeholder is plain text, its bidi override shown")
        _ = try await previewed(rename)
        XCTAssertTrue(fake.requests.contains { $0.contains("\"newName\":\"assist\"") }, "the person's text")
        XCTAssertEqual(fake.previews, [#"{"edit":"h1"}"#], "the held edit's handle only")
        let preview = try XCTUnwrap(rename.gate.preview)
        XCTAssertEqual(preview.fileCount, 2)
        XCTAssertEqual(preview.editCount, 3)
        XCTAssertEqual(preview.files.map(\.path), ["app.py", "lib/util.py"])
        XCTAssertEqual(preview.files[0].changes.map(\.new), ["assist", "assist"])
    }

    func testApplyWaitsForTheListsEndAndOneSecondAfterAChange() async throws {
        let fake = FakeEditsBackend()
        fake.preview = { _ in .success(Self.twoFiles) }
        let (_, rename, _, view) = try await renaming(fake)
        defer { withExtendedLifetime(view) {} }
        let version = try await previewed(rename)
        XCTAssertFalse(rename.gate.changed, "a first preview isn't a change")
        XCTAssertFalse(rename.gate.canApply(version: version), "not before it was laid out")
        rename.gate.laidOut(version: version)
        clock += .seconds(5)
        XCTAssertFalse(rename.gate.canApply(version: version), "not before the list's end was on screen")
        XCTAssertEqual(rename.gate.hold(version: version), .readToEnd)
        rename.gate.endVisibility(true, version: version)
        XCTAssertTrue(rename.gate.canApply(version: version))
        // The content changes (a new preview): read again, and a second's wait again.
        rename.newName = "assist2"
        let next = try await previewed(rename)
        XCTAssertTrue(rename.gate.changed, "this changed: review it again")
        rename.gate.laidOut(version: next)
        rename.gate.endVisibility(true, version: next)
        clock += .milliseconds(900)
        XCTAssertFalse(rename.gate.canApply(version: next), "not within a second of the change")
        XCTAssertEqual(rename.gate.hold(version: next), .wait)
        clock += .milliseconds(200)
        XCTAssertTrue(rename.gate.canApply(version: next))
        XCTAssertFalse(rename.gate.canApply(version: version), "an old version's tap does nothing")
        await rename.apply(version: version)
        XCTAssertEqual(fake.applies, [], "nothing was applied")
    }

    func testApplyIsOffWhileAnythingIsUnlisted() async throws {
        let fake = FakeEditsBackend()
        fake.preview = { _ in .success(Self.twoFiles.replacingOccurrences(of: #""truncated":false,"unlisted":0"#, with: #""truncated":true,"unlisted":3"#)) }
        let (_, rename, _, view) = try await renaming(fake)
        defer { withExtendedLifetime(view) {} }
        let version = try await previewed(rename)
        readAndArm(rename, version: version)
        XCTAssertFalse(rename.gate.canApply(version: version))
        XCTAssertEqual(rename.gate.hold(version: version), .unlisted(3))
        await rename.apply(version: version)
        XCTAssertEqual(fake.applies, [], "a preview that left changes unlisted is never sent to apply")
    }

    func testDoubleTapAppliesOnceByTheHandleOnly() async throws {
        let fake = FakeEditsBackend()
        fake.preview = { _ in .success(Self.twoFiles) }
        fake.applyDelay = 0.3
        let (_, rename, _, view) = try await renaming(fake)
        defer { withExtendedLifetime(view) {} }
        let version = try await previewed(rename)
        readAndArm(rename, version: version)
        async let first: Void = rename.apply(version: version)
        async let second: Void = rename.apply(version: version)
        _ = await (first, second)
        XCTAssertEqual(fake.applies, [#"{"preview":"p1"}"#], "once, and only the preview's handle")
        XCTAssertEqual(rename.phase, .done)
        await rename.apply(version: version)
        XCTAssertEqual(fake.applies.count, 1, "single shot")
        XCTAssertEqual(fake.lifecycle, [], "nothing planned, started or stopped")
    }

    func testAnAppliedBufferShowsTheEnginesAnswerAsOneUndoStep() async throws {
        let fake = FakeEditsBackend()
        fake.preview = { _ in .success(Self.twoFiles) }
        let (model, rename, _, view) = try await renaming(fake)
        defer { withExtendedLifetime(view) {} }
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        // The engine's apply, as it does it: the open buffer edited as one step of the person's.
        fake.apply = { _ in
            let result = try? session.edit(buffer: tab.buffer, revision: tab.revision,
                                           edits: [CodeTextEdit(start: CodePos(line: 2, col: 0), end: CodePos(line: 2, col: 6), text: "assist"),
                                                   CodeTextEdit(start: CodePos(line: 3, col: 0), end: CodePos(line: 3, col: 6), text: "assist")],
                                           origin: .user)
            return .success("{\"files\":[{\"path\":\"app.py\",\"revision\":\(result?.revision ?? 0),\"buffer\":\(tab.buffer)},{\"path\":\"lib/util.py\",\"revision\":0}]}")
        }
        let version = try await previewed(rename)
        readAndArm(rename, version: version)
        await rename.apply(version: version)
        XCTAssertEqual(rename.phase, .done)
        let now = try XCTUnwrap(model.active)
        XCTAssertEqual(now.revision, try session.info(buffer: tab.buffer).revision, "the tab takes the engine's revision")
        XCTAssertTrue(now.dirty)
        XCTAssertEqual(view.cache?.line(2)?.text, "assist()", "the editor shows the new text")
        XCTAssertTrue(model.undo())
        XCTAssertEqual(try session.wholeText(buffer: tab.buffer), CodeNavigationTests.files["app.py"], "one undo step puts it back")
    }

    /// Closing the sheet while an apply runs: the apply isn't the sheet's (the button starts a task the sheet doesn't own),
    /// so it finishes and the workspace absorbs its answer all the same.
    func testClosingTheSheetDuringAnApplyStillAbsorbsIt() async throws {
        let fake = FakeEditsBackend()
        fake.preview = { _ in .success(Self.twoFiles) }
        fake.applyDelay = 0.4
        let (model, rename, _, view) = try await renaming(fake)
        defer { withExtendedLifetime(view) {} }
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        fake.apply = { _ in
            let result = try? session.edit(buffer: tab.buffer, revision: tab.revision,
                                           edits: [CodeTextEdit(start: CodePos(line: 2, col: 0), end: CodePos(line: 2, col: 6), text: "assist")],
                                           origin: .user)
            return .success("{\"files\":[{\"path\":\"app.py\",\"revision\":\(result?.revision ?? 0),\"buffer\":\(tab.buffer)}]}")
        }
        let version = try await previewed(rename)
        readAndArm(rename, version: version)
        // As the Rename button does it: a task of its own.
        let applying = Task { await rename.apply(version: version) }
        try await Task.sleep(for: .milliseconds(100))
        // Final review M2: while it applies the sheet stays up (no swipe, Cancel or ✕), so a partial apply's notice is
        // seen; it can close again once the apply has answered.
        XCTAssertFalse(rename.canClose, "held while applying")
        // The sheet goes anyway (the workspace closing ends in this).
        model.renaming = nil
        await applying.value
        XCTAssertTrue(rename.canClose)
        XCTAssertEqual(fake.applies.count, 1)
        XCTAssertEqual(model.active?.revision, try session.info(buffer: tab.buffer).revision, "absorbed though the sheet closed")
        XCTAssertEqual(view.cache?.line(2)?.text, "assist()")
    }

    func testRenameStaleShowsTryAgain() async throws {
        let fake = FakeEditsBackend()
        var previews = 0
        fake.preview = { _ in
            previews += 1
            if previews == 1 {
                return .failure(CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "stale", message: "x",
                                                       detail: CodeFailureDetail(paths: ["lib/util.py"])))
            }
            return .success(Self.twoFiles)
        }
        let (_, rename, _, view) = try await renaming(fake)
        defer { withExtendedLifetime(view) {} }
        await rename.requestPreview()
        guard case .refused(let message, let code, let retry) = rename.phase else { return XCTFail("\(rename.phase)") }
        XCTAssertEqual(code, "stale")
        XCTAssertTrue(retry, "Try again")
        XCTAssertTrue(message.contains("lib/util.py"), message)
        XCTAssertTrue(message.contains("Sync and restart"), "a closed file: its copy on the machine is older")
        await rename.tryAgain()
        XCTAssertEqual(rename.phase, .preview, "asked anew")
        XCTAssertEqual(fake.kinds.filter { $0 == "rename" }.count, 2)
        XCTAssertTrue(rename.gate.changed, "shown as changed")
    }

    func testApplyIncompleteNamesTheFilesLeftChanged() async throws {
        let fake = FakeEditsBackend()
        fake.preview = { _ in .success(Self.twoFiles) }
        fake.apply = { _ in .failure(CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "applyIncomplete", message: "x",
                                                            detail: CodeFailureDetail(paths: ["lib/util.py"]))) }
        let (_, rename, _, view) = try await renaming(fake)
        defer { withExtendedLifetime(view) {} }
        let version = try await previewed(rename)
        readAndArm(rename, version: version)
        await rename.apply(version: version)
        guard case .refused(let message, let code, _) = rename.phase else { return XCTFail("\(rename.phase)") }
        XCTAssertEqual(code, "applyIncomplete")
        XCTAssertTrue(message.contains("lib/util.py"), message)
        XCTAssertTrue(message.contains("put back"), message)
        XCTAssertFalse(message.contains("nothing was changed"), "never 'nothing changed'")
        XCTAssertFalse(message.lowercased().contains("done"), "never 'done'")
    }

    func testEachRefusalShowsItsExplanation() {
        let codes = ["stale", "previewTruncated", "tooLarge", "deletesFiles", "linkInPath", "badPath", "applyIncomplete", "outsideProject",
                     "protectedPath", "exists", "notFile", "binary", "limit", "badEdit", "busy", "badRequest", "noServer", "io"]
        var seen: [String: String] = [:]
        for code in codes {
            let refusal = CodeEditRefusal(code: code, paths: ["src/a.py"], unlisted: 4)
            let message = refusal.message(closedPaths: ["src/a.py"])
            XCTAssertFalse(message.isEmpty, code)
            XCTAssertFalse(message.contains("%"), "\(code): no format left in \(message)")
            seen[code] = message
        }
        XCTAssertEqual(seen["deletesFiles"], "This change would delete files; Code doesn’t delete files for a language server.")
        for code in ["stale", "linkInPath", "applyIncomplete", "exists", "limit"] {
            XCTAssertTrue(seen[code]?.contains("src/a.py") == true, "\(code) names the file: \(seen[code] ?? "")")
        }
        XCTAssertTrue(seen["stale"]?.contains("Sync and restart") == true)
        XCTAssertFalse(CodeEditRefusal(code: "stale", paths: ["src/a.py"]).message(closedPaths: []).contains("Sync and restart"),
                       "an open file's change needs only another try")
        XCTAssertTrue(seen["previewTruncated"]?.contains("smaller parts") == true)
        XCTAssertNotEqual(seen["badPath"], seen["io"])
        XCTAssertEqual(Set(seen.values).count, seen.count, "each its own words")
    }

    func testPreviewNamesCreatesAndRenamesWithBothPaths() async throws {
        let json = """
        {"preview":"p9","files":[{"path":"old.py","op":"rename","newPath":"pkg/new.py","open":true,"edits":0,"more":false,"changes":[]},
        {"path":"pkg/made.py","op":"create","open":false,"edits":1,"more":false,"changes":[{"start":{"line":0,"col":0},"end":{"line":0,"col":0},"old":"","new":"x = 1\\n"}]}],
        "fileCount":2,"editCount":1,"truncated":false,"unlisted":0}
        """
        let preview = try JSONDecoder().decode(CodeEditPreview.self, from: Data(json.utf8))
        XCTAssertEqual(preview.files[0].op, .rename)
        XCTAssertEqual(preview.files[0].newPath, "pkg/new.py")
        XCTAssertEqual(preview.files[1].op, .create)
        XCTAssertTrue(preview.listedWhole)
        XCTAssertFalse(preview.isOnlyEdits(of: "old.py"), "a format never takes a rename or a create")
        // A long change is drawn whole, in pieces that join back to it exactly (it scrolls with the sheet, never cut).
        let long = (1...130).map { "line \($0) \u{202E}" }.joined(separator: "\n")
        XCTAssertEqual(CodeEditPreviewDisplay.pieces(long).count, 4)
        XCTAssertEqual(CodeEditPreviewDisplay.pieces(long).joined(), long)
        XCTAssertEqual(CodeEditPreviewDisplay.pieces("assist"), ["assist"])
        // Final fix wave (ruling 6): a cut never splits a grapheme: a flag, a skin-tone emoji, a joined family and Hangul
        // jamo at the cut stay whole in the first piece; joined, the pieces are the text that applies.
        let filler = String(repeating: "a", count: CodeEditPreviewDisplay.chunkCharacters - 1)
        for cluster in ["\u{1F1EF}\u{1F1F5}", "\u{1F44D}\u{1F3FD}", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\u{1100}\u{1161}\u{11A8}"] {
            let text = filler + cluster + "b"
            let pieces = CodeEditPreviewDisplay.pieces(text)
            XCTAssertEqual(pieces, [filler + cluster, "b"], "\(cluster.unicodeScalars.map { String($0.value, radix: 16) })")
            XCTAssertEqual(pieces.joined(), text)
        }
        // The display: one header per file, a place and two sides per change, the text escaped once.
        let display = CodeEditPreviewDisplay(CodeEditPreview(preview: "p", files: [CodeEditPreview.File(path: "a\u{202E}.py", changes: [
            CodeEditPreview.Change(start: CodePos(line: 0, col: 0), end: CodePos(line: 0, col: 1), old: "", new: long)])]))
        guard case .file(_, _, let path, _, _, _) = display.items[0].row else { return XCTFail() }
        XCTAssertEqual(path, "a\\u{202E}.py")
        let texts = display.items.compactMap { if case .text(_, _, _, _, let shown) = $0.row { return shown } else { return nil } }
        XCTAssertEqual(texts.count, 4, "the new side in four pieces; the empty old side has none")
        XCTAssertEqual(texts.joined(), CodeVisibleText.plain(long), "joined, exactly the escaped text")
    }

    func testRenamedOpenFileTabFollowsIt() async throws {
        let fake = FakeEditsBackend()
        let (model, view, _) = try await workspace(fake)
        defer { withExtendedLifetime(view) {} }
        let tab = try XCTUnwrap(model.active)
        let preview = CodeEditPreview(preview: "p", files: [CodeEditPreview.File(path: "app.py", op: .rename, newPath: "main.py", open: true)])
        model.absorbApplied(CodeApplyAnswer(files: [CodeApplyAnswer.File(path: "main.py", revision: tab.revision, buffer: tab.buffer)]),
                            preview: preview)
        XCTAssertEqual(model.active?.path, "main.py")
    }
}
