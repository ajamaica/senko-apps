import XCTest
import Foundation
import SwiftUI
@testable import Senko

/// The Phase 2 final-review fixes on iOS, on the real engine: autosave across a rescan that closes tabs (C1), one live
/// workspace per project (I1), remove from recents of an open project (I2), retried failed saves (I3), conflicted
/// edits kept and recovered on every close path (I4), no typing while closing (I5), the unsaved dialog dismissed
/// (I6), deleted projects and trash really removed (I7), keyboard-made changes not announced (I8), and the minor
/// fixes. Android twin: androidTest code/CodeFixWaveTest.kt.
@MainActor
final class CodeFixWaveTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeFixWaveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: Fixtures

    private func coordinator() -> CodeCoordinator {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        return coordinator
    }

    private func project(_ coordinator: CodeCoordinator, _ files: [String: String]) async throws -> CodeRecent {
        let recent = try await coordinator.create(name: "demo")
        for (rel, text) in files { try write(rel, text) }
        return recent
    }

    private func write(_ rel: String, _ text: String) throws {
        let url = store.library.appendingPathComponent("demo").appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func disk(_ rel: String) throws -> String {
        try String(contentsOf: store.library.appendingPathComponent("demo").appendingPathComponent(rel), encoding: .utf8)
    }

    private func workspace(_ coordinator: CodeCoordinator, _ recent: CodeRecent, open paths: [String] = [],
                           autosaveDelay: Duration = .seconds(3_600)) async -> (CodeWorkspaceModel, CodeTextView) {
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: autosaveDelay)
        addTeardownBlock { await model.close() }
        await model.load()
        for path in paths { await model.open(path) }
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        return (model, view)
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

    // MARK: Critical

    /// C1: a save whose rescan closes a later tab (its file deleted outside the editor) neither traps nor skips a dirty
    /// tab.
    func testAutosaveSurvivesARescanThatClosesAnotherTab() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["src/a.swift": "a\n", "src/b.swift": "b\n", "src/c.swift": "c\n"])
        let (model, view) = await workspace(coordinator, recent, open: ["src/a.swift", "src/b.swift", "src/c.swift"])
        XCTAssertEqual(model.tabs.count, 3)
        // a and c dirty, b clean; b's file goes from disk.
        model.activate(model.tabs[0].id)
        caret(view, line: 0, col: 0)
        view.insertText("A")
        model.activate(model.tabs[2].id)
        caret(view, line: 0, col: 0)
        view.insertText("C")
        try FileManager.default.removeItem(at: store.library.appendingPathComponent("demo/src/b.swift"))
        try await model.flush()
        XCTAssertEqual(model.tabs.map(\.path), ["src/a.swift", "src/c.swift"], "the clean tab of the deleted file closed")
        XCTAssertEqual(try disk("src/a.swift"), "Aa\n")
        XCTAssertEqual(try disk("src/c.swift"), "Cc\n", "the dirty tab after the closed one was saved too")
        XCTAssertFalse(model.tabs.contains(where: \.dirty))
    }

    // MARK: Important

    /// I1: one live workspace per project; a second window's open is refused until the first lets go.
    func testSecondWindowOnAnOpenProjectIsRefused() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a"])
        let first = CodeProjectOpener(coordinator: coordinator)
        let second = CodeProjectOpener(coordinator: coordinator)
        let opened = try await first.open(recent.id)
        XCTAssertTrue(opened)
        do {
            _ = try await second.open(recent.id)
            XCTFail("a second open of a live project is refused")
        } catch {
            XCTAssertEqual(error as? CodeFailure, .openElsewhere)
            XCTAssertFalse(CodeFailure.openElsewhere.message.isEmpty)
        }
        await first.close()
        let reopened = try await second.open(recent.id)
        XCTAssertTrue(reopened, "free again once the first window closed")
        await second.close()
        XCTAssertFalse(CodeLiveWorkspaces.isLive(recent.id))
    }

    /// I2: Remove from recents of a project a workspace holds is refused, and nothing is lost.
    func testForgetRefusesAHeldProject() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a"])
        _ = try await coordinator.open(recent.id)
        do {
            try await coordinator.forget(recent.id)
            XCTFail("forgetting a held project is refused")
        } catch {
            XCTAssertEqual(error as? CodeFailure, .inUse)
        }
        let open = await coordinator.openProjects
        XCTAssertEqual(open, [recent.id], "the project stays open")
        let recents = try await coordinator.recents()
        XCTAssertEqual(recents.map(\.id), [recent.id])
        try await coordinator.close(recent.id)
        try await coordinator.forget(recent.id)
        let after = try await coordinator.recents()
        XCTAssertTrue(after.isEmpty)
    }

    /// I3: a failed save stays pending; ⌘S (saveNow) and Try again save it once writing works again.
    func testFailedSaveIsRetried() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["sub/a.txt": "one\n"])
        let (model, view) = await workspace(coordinator, recent, open: ["sub/a.txt"])
        let folder = store.library.appendingPathComponent("demo/sub"), file = folder.appendingPathComponent("a.txt")
        caret(view, line: 0, col: 0)
        view.insertText("X")
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        addTeardownBlock {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
        try? await model.flush()
        XCTAssertEqual(model.notice, .saveFailed)
        XCTAssertTrue(model.autosave.hasPending, "kept pending, so a background flush tries again")
        // Nothing pending must not stop ⌘S: a second failure leaves it pending again.
        try? await model.saveNow()
        XCTAssertEqual(model.notice, .saveFailed)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        await model.retrySave()
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.active?.dirty, false)
        XCTAssertEqual(try disk("sub/a.txt"), "Xone\n")
    }

    /// I4: a close nobody answered (the cover torn down) keeps conflicted edits in the engine, and the next workspace
    /// of the project takes them back; the recovery copy it wrote goes once they are back.
    func testUnansweredCloseKeepsConflictedEditsForTheNextWorkspace() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "one\n"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt"])
        caret(view, line: 0, col: 0)
        view.insertText("X")
        try write("a.txt", "two\n")
        try? await model.flush()
        XCTAssertEqual(model.notice, .diskChanged)
        await model.close()
        XCTAssertEqual(try disk("a.txt"), "two\n", "nothing was written over the other change")
        let copies = await coordinator.recoveries(in: recent.id)
        XCTAssertEqual(Array(copies.keys), ["a.txt"])
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(copies["a.txt"]), encoding: .utf8), "Xone\n")
        XCTAssertFalse(try XCTUnwrap(copies["a.txt"]).path.hasPrefix(store.library.path), "never inside the project")

        let (next, _) = await workspace(coordinator, recent, open: ["a.txt"])
        XCTAssertEqual(try engineText(next), "Xone\n", "the edits came back from the engine")
        XCTAssertEqual(next.active?.dirty, true)
        try? await next.flush()
        XCTAssertEqual(next.notice, .diskChanged, "and still ask about the file on disk")
        try await waitUntil { await coordinator.recoveries(in: recent.id).isEmpty }
    }

    /// I4: when the app dies before the next open, the recovery copy is offered on the file's tab: Keep mine puts the
    /// edits back (saved by autosave); Discard drops the copy.
    func testRecoveryCopyIsOfferedAfterTheAppWentAway() async throws {
        let first = coordinator()
        let recent = try await project(first, ["a.txt": "one\n", "b.txt": "bee\n"])
        var (model, view) = await workspace(first, recent, open: ["a.txt", "b.txt"])
        for path in ["a.txt", "b.txt"] {
            await model.open(path)
            caret(view, line: 0, col: 0)
            view.insertText("X")
        }
        try write("a.txt", "two\n")
        try write("b.txt", "bea\n")
        try? await model.flush()
        await model.close()
        // The process dies: the engine's buffers are gone.
        await first.closeAll()

        let restarted = coordinator()
        (model, view) = await workspace(restarted, recent)
        XCTAssertEqual(model.active?.path, "a.txt")
        XCTAssertEqual(model.notice, .recovered)
        XCTAssertEqual(model.tabs.first { $0.path == "b.txt" }?.notice, .recovered)
        XCTAssertEqual(try engineText(model), "two\n", "the file as it is on disk until the person chooses")
        await model.keepMine()
        XCTAssertNil(model.notice)
        XCTAssertEqual(try engineText(model), "Xone\n")
        try await model.flush()
        XCTAssertEqual(try disk("a.txt"), "Xone\n")

        let b = try XCTUnwrap(model.tabs.first { $0.path == "b.txt" })
        model.activate(b.id)
        await model.reload()
        XCTAssertNil(model.notice)
        XCTAssertEqual(try engineText(model), "bea\n")
        try await waitUntil { await restarted.recoveries(in: recent.id).isEmpty }
    }

    /// I5: once a close has started, keys typed meanwhile reach neither the engine nor the disk.
    func testTypingDuringCloseIsRefused() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "one\n"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt"])
        caret(view, line: 0, col: 0)
        let closing = Task { await model.close() }
        await Task.yield()
        XCTAssertTrue(model.closed)
        XCTAssertTrue(view.readOnly, "the view takes no keys before the close's first wait")
        view.insertText("late")
        model.perform(.insert("late"))
        await closing.value
        XCTAssertEqual(try disk("a.txt"), "one\n")
    }

    /// I6: the unsaved dialog going away without an answer counts as Cancel: commands run again, and the next ✕ asks
    /// again.
    func testUnsavedDialogDismissedIsCancel() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "one\n"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt"])
        let commands = CodeCommands(model: model)
        commands.connect(view)
        caret(view, line: 0, col: 0)
        view.insertText("X")
        try write("a.txt", "two\n")
        let closed = await model.requestClose()
        XCTAssertFalse(closed)
        XCTAssertEqual(model.unsaved, .project)
        XCTAssertFalse(commands.canRun(.save))
        let shown = CodeWorkspaceView.unsavedShown(model)
        XCTAssertTrue(shown.wrappedValue)
        shown.wrappedValue = false
        XCTAssertNil(model.unsaved)
        XCTAssertTrue(commands.canRun(.quickOpen))
        let again = await model.requestClose()
        XCTAssertFalse(again)
        XCTAssertEqual(model.unsaved, .project, "the next ✕ asks again")
    }

    /// I7: deleting a project removes its files from this device; its trash and state go with it.
    func testDeleteProjectRemovesItsFiles() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a", "src/b.txt": "b"])
        let (model, _) = await workspace(coordinator, recent)
        XCTAssertTrue(model.deleteEntry("a.txt"))
        let bin = store.trash.appendingPathComponent(recent.id.raw.uuidString)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bin.path))
        await model.close()
        try await coordinator.deleteProject(recent.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.library.appendingPathComponent("demo").path))
        let projects = store.trash.appendingPathComponent("Projects")
        XCTAssertTrue(((try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? []).isEmpty,
                      "the folder is removed, not kept in a trash")
        XCTAssertFalse(FileManager.default.fileExists(atPath: bin.path), "the project's own trash went too")
    }

    /// I7: files deleted in a project more than 30 days ago are purged at library load; newer ones stay.
    func testTrashPurgeDropsOldFiles() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["old.txt": "o", "new.txt": "n"])
        let (model, _) = await workspace(coordinator, recent)
        XCTAssertTrue(model.deleteEntry("old.txt"))
        XCTAssertTrue(model.deleteEntry("new.txt"))
        await model.close()
        try await coordinator.close(recent.id)
        let folder = store.trash.appendingPathComponent(recent.id.raw.uuidString).appendingPathComponent("demo")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), ["old.txt", "new.txt"])
        store.purgeTrash(now: Date())
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), ["old.txt", "new.txt"])
        store.purgeTrash(now: Date().addingTimeInterval(31 * 86_400))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        // A held project's trash is never purged.
        store.purgeTrash(keeping: [recent.id], now: Date().addingTimeInterval(400 * 86_400))
        // Forgetting the project drops its trash.
        try await coordinator.forget(recent.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path))
    }

    /// I8: the keyboard's own typing isn't announced to `inputDelegate`; a host change (a bar key, paste) is.
    func testOnlyHostChangesAreAnnouncedToTheKeyboard() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "abc"])
        let (_, view) = await workspace(coordinator, recent, open: ["a.txt"])
        let spy = CodeInputSpy()
        view.inputDelegate = spy
        caret(view, line: 0, col: 3)
        spy.events = []
        view.insertText("d")
        view.deleteBackward()
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        view.unmarkText()
        XCTAssertFalse(spy.events.contains("textWillChange"), "\(spy.events)")
        view.perform(.insertTab)
        XCTAssertTrue(spy.events.contains("textWillChange"))
        XCTAssertTrue(spy.events.contains("textDidChange"))
    }

    /// A tap elsewhere commits the composition (as Android does); a host command still drops it.
    func testTapCommitsCompositionAndCommandsDropIt() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "abc"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt"])
        caret(view, line: 0, col: 3)
        view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0))
        view.commitMarkedText()
        XCTAssertNil(view.markedTextRange)
        XCTAssertEqual(try engineText(model), "abc日本")
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        view.perform(.insertTab)
        XCTAssertFalse(try engineText(model).contains("にほ"))
    }

    // MARK: Round 2

    /// A recovered tab after a kill: the workspace of the next launch, with `a.txt` offered as recovered ("Xone").
    private func recoveredWorkspace(_ files: [String: String] = ["a.txt": "one\n"],
                                    change: (String, String) = ("a.txt", "two\n")) async throws
        -> (CodeCoordinator, CodeRecent, CodeWorkspaceModel, CodeTextView) {
        let first = coordinator()
        let recent = try await project(first, files)
        let (model, view) = await workspace(first, recent, open: [change.0])
        caret(view, line: 0, col: 0)
        view.insertText("X")
        try write(change.0, change.1)
        try? await model.flush()
        await model.close()
        await first.closeAll()
        let restarted = coordinator()
        let (next, nextView) = await workspace(restarted, recent)
        return (restarted, recent, next, nextView)
    }

    /// N1: typing in a recovered tab before answering its banner never saves over the copy or throws it away.
    func testTypingInARecoveredTabKeepsTheCopy() async throws {
        let (coordinator, recent, model, view) = try await recoveredWorkspace()
        XCTAssertEqual(model.notice, .recovered)
        caret(view, line: 0, col: 0)
        view.insertText("Z")
        try? await model.flush()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.notice, .recovered, "still waiting for an answer")
        XCTAssertEqual(try disk("a.txt"), "two\n")
        let copies = await coordinator.recoveries(in: recent.id)
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(copies["a.txt"]), encoding: .utf8), "Xone\n")
        await model.keepMine()
        XCTAssertEqual(try engineText(model), "Xone\n")
    }

    /// N1: the file of a recovered tab changing on disk reloads it, and the copy and its question stay.
    func testDiskChangeInARecoveredTabKeepsTheCopy() async throws {
        let (coordinator, recent, model, _) = try await recoveredWorkspace()
        try write("a.txt", "three\n")
        await model.foregrounded()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.notice, .recovered)
        XCTAssertEqual(try engineText(model), "three\n")
        let copies = await coordinator.recoveries(in: recent.id)
        XCTAssertNotNil(copies["a.txt"])
    }

    /// N2: a rescan that reloads several clean tabs checks each again right before its reload: one typed in meanwhile
    /// keeps its edits and asks.
    func testRescanReloadSkipsATabTypedInMeanwhile() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a\n", "b.txt": "b\n"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt", "b.txt"])
        let b = try XCTUnwrap(model.tabs.first { $0.path == "b.txt" })
        try write("a.txt", "a2\n")
        try write("b.txt", "b2\n")
        var typed = false
        model.absorbWillReopenForTests = { _ in
            guard !typed else { return }
            typed = true
            model.activate(b.id)
            self.caret(view, line: 0, col: 0)
            view.insertText("B")
        }
        await model.foregrounded()
        XCTAssertTrue(typed)
        model.activate(b.id)
        XCTAssertEqual(try engineText(model), "Bb\n", "the keystroke typed during the first reload is kept")
        XCTAssertEqual(model.notice, .diskChanged)
        let a = try XCTUnwrap(model.tabs.first { $0.path == "a.txt" })
        model.activate(a.id)
        XCTAssertEqual(try engineText(model), "a2\n", "the clean tab reloaded")
    }

    /// N3: Remove from recents asks first when the project has kept unsaved edits or recovery copies; never silent.
    func testForgetAsksFirstWithKeptEdits() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "one\n"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt"])
        var asks = await coordinator.forgetDiscardsEdits(recent.id)
        XCTAssertFalse(asks, "nothing kept: no question")
        caret(view, line: 0, col: 0)
        view.insertText("X")
        try write("a.txt", "two\n")
        try? await model.flush()
        await model.close()
        asks = await coordinator.forgetDiscardsEdits(recent.id)
        XCTAssertTrue(asks, "kept buffers and a copy: ask")
        // A reconnect to another folder never forgets a recent that still has kept edits.
        let other = base.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        _ = try await coordinator.reconnect(recent.id, to: other)
        let recents = try await coordinator.recents()
        XCTAssertTrue(recents.contains { $0.id == recent.id })
        // After the question, Remove from recents goes ahead.
        try await coordinator.forget(recent.id)
        asks = await coordinator.forgetDiscardsEdits(recent.id)
        XCTAssertFalse(asks)
    }

    /// N4: recovered edits of a file deleted on disk survive the next launch: the tab comes back offering them, and
    /// Keep mine writes the file again.
    func testRecoveredEditsOfADeletedFileSurvive() async throws {
        let first = coordinator()
        let recent = try await project(first, ["a.txt": "one\n", "b.txt": "b\n"])
        var (model, view) = await workspace(first, recent, open: ["a.txt"])
        caret(view, line: 0, col: 0)
        view.insertText("X")
        try FileManager.default.removeItem(at: store.library.appendingPathComponent("demo/a.txt"))
        await model.foregrounded()
        XCTAssertEqual(model.notice, .deletedOnDisk)
        await model.scenePhaseChanged(.background)
        await first.closeAll()
        let restarted = coordinator()
        (model, view) = await workspace(restarted, recent)
        let copies = await restarted.recoveries(in: recent.id)
        XCTAssertNotNil(copies["a.txt"], "the copy survives the launch")
        XCTAssertEqual(model.active?.path, "a.txt")
        XCTAssertEqual(model.notice, .recovered)
        XCTAssertFalse(model.droppedAtRestore.contains("a.txt"), "not reported as dropped")
        await model.keepMine()
        try await model.flush()
        XCTAssertEqual(try disk("a.txt"), "Xone\n")
    }

    /// N4: a recovery copy whose file can't be opened stays, and the failure is still shown after the load.
    func testFailedOpenKeepsTheCopyAndTheError() async throws {
        let (restartedFirst, recent, model, _) = try await recoveredWorkspace()
        await model.close()
        await restartedFirst.closeAll()
        let file = store.library.appendingPathComponent("demo/a.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let again = coordinator()
        let (next, _) = await workspace(again, recent)
        XCTAssertNotNil(next.error, "the open's failure is shown")
        let copies = await again.recoveries(in: recent.id)
        XCTAssertNotNil(copies["a.txt"], "kept for the next try")
    }

    /// Android re-review A: Discard on the project's unsaved dialog drops only the edits it was about, never another
    /// tab's unanswered recovered edits.
    func testProjectDiscardKeepsOtherTabsRecoveredCopies() async throws {
        let (coordinator, recent, model, view) = try await recoveredWorkspace(["a.txt": "one\n", "b.txt": "b\n"])
        await model.open("b.txt")
        caret(view, line: 0, col: 0)
        view.insertText("B")
        try write("b.txt", "b2\n")
        let closed = await model.requestClose()
        XCTAssertFalse(closed)
        let discarded = await model.resolveUnsaved(.discard)
        XCTAssertTrue(discarded)
        try await Task.sleep(for: .milliseconds(100))
        let copies = await coordinator.recoveries(in: recent.id)
        XCTAssertNotNil(copies["a.txt"], "a.txt's banner was never answered")
    }

    /// Android re-review B: Replace all (and undo/redo) can't edit a recovered tab before its banner is answered, so a
    /// later close never writes disk text plus that edit over the copy.
    func testReplaceAllInARecoveredTabIsRefused() async throws {
        let (coordinator, recent, model, view) = try await recoveredWorkspace()
        let commands = CodeCommands(model: model)
        commands.connect(view)
        let find = commands.find
        find.open(replace: true)
        find.query = "two"
        find.replacement = "zzz"
        await find.refresh()
        await find.replaceAll()
        XCTAssertFalse(model.undo())
        XCTAssertEqual(try engineText(model), "two\n")
        XCTAssertEqual(model.active?.dirty, false)
        await model.close()
        let copies = await coordinator.recoveries(in: recent.id)
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(copies["a.txt"]), encoding: .utf8), "Xone\n")
    }

    /// Android re-review C: recovery copies follow a rename or move, and go with an in-app delete.
    func testRecoveryCopiesFollowRenameAndDelete() async throws {
        let (coordinator, recent, model, _) = try await recoveredWorkspace(["src/a.txt": "one\n"], change: ("src/a.txt", "two\n"))
        XCTAssertTrue(model.renameEntry("src/a.txt", to: "c.txt"))
        var copies = await coordinator.recoveries(in: recent.id)
        XCTAssertEqual(Array(copies.keys), ["src/c.txt"])
        await model.keepMine()
        XCTAssertEqual(model.active?.path, "src/c.txt")
        XCTAssertEqual(try engineText(model), "Xone\n")
        // A copy of a file under a deleted folder goes with it, open in a tab or not.
        _ = try await coordinator.recoveryURL(for: "src/d.txt", in: recent.id)
        XCTAssertTrue(model.deleteEntry("src"))
        try await Task.sleep(for: .milliseconds(100))
        copies = await coordinator.recoveries(in: recent.id)
        XCTAssertTrue(copies.isEmpty)
    }

    // MARK: Round 3

    /// Re-review i2: a close kept unsaved edits to a file deleted on disk; the next open offers them as recovered (copy
    /// intact), makes no empty file and shows no false "changed on disk"; Keep mine writes the file again.
    func testKeptEditsOfADeletedFileAreOfferedWithoutAFalseConflict() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "one\n"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt"])
        caret(view, line: 0, col: 0)
        view.insertText("X")
        let file = store.library.appendingPathComponent("demo/a.txt")
        try FileManager.default.removeItem(at: file)
        await model.foregrounded()
        XCTAssertEqual(model.notice, .deletedOnDisk)
        await model.close()

        let (next, _) = await workspace(coordinator, recent)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(next.active?.path, "a.txt")
        XCTAssertEqual(next.notice, .recovered, "offered, not a disk conflict")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "no empty file made over the kept edits")
        let copies = await coordinator.recoveries(in: recent.id)
        XCTAssertNotNil(copies["a.txt"], "the copy stays until the answer")
        await next.keepMine()
        try? await next.flush()
        XCTAssertEqual(try disk("a.txt"), "Xone\n")
        XCTAssertNil(next.notice)
    }

    /// Re-review i6: an unreadable recovery index is moved aside, not read as empty and overwritten.
    func testUnreadableRecoveryIndexIsKeptAside() throws {
        let id = CodeProjectID()
        let folder = store.recoveryFolder(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bytes = Data("{broken".utf8)
        try bytes.write(to: folder.appendingPathComponent("index.json"))
        XCTAssertTrue(store.recoveries(in: id).isEmpty)
        _ = try store.recoveryURL(for: "a.txt", in: id)
        let aside = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("index-unreadable") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(aside[0])), bytes)
    }

    // MARK: Minor

    /// M1: a clone whose poll fails is cancelled in the engine (nobody else holds its id).
    func testCloneCancelledWhenItsPollFails() async throws {
        let cloner = FailingPollCloner()
        let coordinator = CodeCoordinator(store: store, cloner: cloner, pollInterval: .milliseconds(1))
        do {
            for try await _ in await coordinator.clone(url: "https://example.com/x.git", name: "x") {}
            XCTFail("the poll's failure ends the clone")
        } catch {}
        XCTAssertEqual(cloner.cancelled, [7])
    }

    /// M4: dragging one handle past the other flips the selection instead of collapsing it.
    func testHandleDragPastTheOtherEndKeepsTheAnchor() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "0123456789"])
        let (_, view) = await workspace(coordinator, recent, open: ["a.txt"])
        view.selections = [CodeSel(anchor: CodePos(line: 0, col: 2), head: CodePos(line: 0, col: 5))]
        view.beginHandleDrag(fromStart: true)
        view.moveHandle(to: CodePos(line: 0, col: 4))
        view.moveHandle(to: CodePos(line: 0, col: 8))
        XCTAssertEqual(view.selections, [CodeSel(anchor: CodePos(line: 0, col: 5), head: CodePos(line: 0, col: 8))])
    }

    /// M5, M6: in a read-only file, Select All works and Copy takes a long line whole, without the drawn marker.
    func testCopyOfACutLineIsWhole() async throws {
        let coordinator = coordinator()
        let long = String(repeating: "abcdefghij", count: 7_000)
        let recent = try await project(coordinator, ["min.js": long])
        let (model, view) = await workspace(coordinator, recent, open: ["min.js"])
        XCTAssertEqual(model.active?.kind, .readOnly)
        XCTAssertTrue(view.displayedText(line: 0)?.hasSuffix(CodeTextContentManager.longLineMarker) ?? false)
        XCTAssertTrue(view.canPerformAction(#selector(UIResponderStandardEditActions.selectAll(_:)), withSender: nil))
        view.selectAll(nil)
        XCTAssertEqual(view.selections.first?.start, CodePos(line: 0, col: 0))
        view.copy(nil)
        XCTAssertEqual(UIPasteboard.general.string, long)
    }

    /// M7: a refresh that finds a changed line drops the lines kept outside it, so they are read again.
    func testStyleRefreshDropsLinesPastTheVisibleOnes() throws {
        var version = 0
        let cache = CodeLineCache(lineCount: 100, page: 50) { first, count in
            (first..<first + count).map { CodeStyledLine(text: "l\($0) v\(version)", spans: []) }
        }
        cache.prefetch(0...10)
        XCTAssertEqual(cache.line(60)?.text, "l60 v0")
        version = 1
        XCTAssertTrue(cache.refresh(0...10))
        XCTAssertEqual(cache.line(60)?.text, "l60 v1", "a line below the refresh is read again")
    }

    /// M8: a reload whose open fails closes the tab instead of leaving it on a closed buffer.
    func testReloadThatCannotOpenClosesTheTab() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a\n", "b.txt": "b\n"])
        let (model, _) = await workspace(coordinator, recent, open: ["b.txt", "a.txt"])
        let file = store.library.appendingPathComponent("demo/a.txt")
        try write("a.txt", "changed\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        await model.foregrounded()
        XCTAssertEqual(model.tabs.map(\.path), ["b.txt"])
        XCTAssertNotNil(model.error)
    }

    /// M9: a paste the engine refuses (a line over its limit) says so.
    func testRefusedPasteSaysWhy() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt"])
        caret(view, line: 0, col: 1)
        view.insertText(String(repeating: "x", count: 70_000))
        XCTAssertEqual(model.error, CodeFailure.limit.message)
        XCTAssertEqual(try engineText(model), "a")
    }

    /// M10: a change to the recent files alone is saved.
    func testRecentFilesAloneAreSaved() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a", "b.txt": "b"])
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, stateDelay: .milliseconds(20))
        addTeardownBlock { await model.close() }
        await model.load()
        await model.open("a.txt")
        let tab = try XCTUnwrap(model.activeTab)
        _ = await model.closeTab(tab)
        try await waitUntil { self.store.state(for: recent.id).recentFiles == ["a.txt"] && self.store.state(for: recent.id).tabs.isEmpty }
        XCTAssertTrue(model.deleteEntry("a.txt"))
        try await waitUntil { self.store.state(for: recent.id).recentFiles.isEmpty }
    }

    /// M11: a registry that can't be read is kept aside before it is replaced.
    func testUnreadableRegistryIsKeptAside() throws {
        try FileManager.default.createDirectory(at: store.appData, withIntermediateDirectories: true)
        let bytes = Data("{not json".utf8)
        try bytes.write(to: store.appData.appendingPathComponent("registry.json"))
        XCTAssertEqual(try store.recents(), [])
        _ = try store.create(name: "fresh")
        XCTAssertEqual(try Data(contentsOf: store.appData.appendingPathComponent("registry-unreadable.json")), bytes)
        XCTAssertEqual(try store.recents().map(\.title), ["fresh"])
    }

    /// M12: a new or renamed name with a slash, or `.` / `..`, is refused before it reaches the engine.
    func testEntryNamesWithSlashesAreRefused() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a"])
        let (model, _) = await workspace(coordinator, recent)
        for name in ["x/y", "../escape", "..", "."] {
            model.error = nil
            let made = await model.createEntry(named: name, in: "", dir: false)
            XCTAssertFalse(made, name)
            XCTAssertEqual(model.error, CodeFailure.invalidName.message)
            XCTAssertFalse(model.renameEntry("a.txt", to: name), name)
        }
        XCTAssertEqual(try disk("a.txt"), "a")
    }

    // MARK: Engine API

    /// Failures are decided by the engine's code, never its English message.
    func testFailuresMapByCode() async throws {
        func mapped(_ code: String, _ status: UInt32 = CodeNative.Status.invalid) -> CodeFailure? {
            CodeFailure.from(CodeNative.BridgeError(status: status, code: code, message: "anything")) as? CodeFailure
        }
        XCTAssertEqual(mapped("exists"), .nameTaken)
        XCTAssertEqual(mapped("readOnly"), .readOnly)
        XCTAssertEqual(mapped("binary"), .binary)
        XCTAssertEqual(mapped("badPath"), .invalidPath)
        XCTAssertEqual(mapped("escapes"), .invalidPath)
        XCTAssertEqual(mapped("busy"), .busy)
        XCTAssertNil(mapped("already exists path read-only"), "the message text is not read")
        // On the engine: a file that exists is `exists`.
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a"])
        let (session, _) = try await coordinator.open(recent.id)
        XCTAssertThrowsError(try session.create("a.txt", dir: false)) { XCTAssertEqual($0 as? CodeFailure, .nameTaken) }
        XCTAssertThrowsError(try session.open(path: "../x")) { XCTAssertEqual($0 as? CodeFailure, .invalidPath) }
        try await coordinator.close(recent.id)
    }

    /// Undo puts the caret where the engine says the step ended, and reads only the changed lines again.
    func testUndoTakesTheEnginesCaret() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "one\ntwo\nthree"])
        let (model, view) = await workspace(coordinator, recent, open: ["a.txt"])
        caret(view, line: 1, col: 3)
        view.insertText("!")
        caret(view, line: 0, col: 0)
        XCTAssertTrue(model.undo())
        XCTAssertEqual(try engineText(model), "one\ntwo\nthree")
        XCTAssertEqual(view.selections.first?.head.line, 1, "the caret goes to the undone change, not the old caret")
        XCTAssertEqual(model.active?.selections, view.selections)
    }

    /// Restored tabs other than the active one are read on their first activation.
    func testOnlyTheActiveRestoredTabIsOpened() async throws {
        let coordinator = coordinator()
        let recent = try await project(coordinator, ["a.txt": "a", "b.txt": "b"])
        try store.saveState(CodeProjectState(tabs: [CodeTabState(path: "a.txt", selections: [CodeSel(caret: CodePos(line: 0, col: 0))], scrollLine: 0),
                                                    CodeTabState(path: "b.txt", selections: [CodeSel(caret: CodePos(line: 0, col: 1))], scrollLine: 0)],
                                             activeTab: 0), for: recent.id)
        let (model, _) = await workspace(coordinator, recent)
        XCTAssertEqual(model.tabs.map(\.path), ["a.txt", "b.txt"])
        XCTAssertNotEqual(model.tabs[0].buffer, 0)
        XCTAssertEqual(model.tabs[1].buffer, 0, "not read yet")
        let b = model.tabs[1].id
        model.activate(b)
        await model.opened(b)
        XCTAssertNotEqual(model.tabs[1].buffer, 0)
        XCTAssertEqual(try engineText(model), "b")
        XCTAssertEqual(model.active?.selections, [CodeSel(caret: CodePos(line: 0, col: 1))])
    }

    /// Project search streams the engine job's matches (the same as before, in path order).
    func testProjectSearchStreams() async throws {
        let coordinator = coordinator()
        var files: [String: String] = [:]
        for index in 0..<30 { files[String(format: "f%02d.txt", index)] = "needle \(index)\n" }
        let recent = try await project(coordinator, files)
        _ = try await coordinator.open(recent.id)
        var pages = 0, matches: [CodeSearchMatch] = []
        for try await page in await coordinator.search(CodeQuery(pattern: "needle"), replacement: nil, in: recent.id) {
            pages += 1
            matches += page.matches
        }
        XCTAssertGreaterThanOrEqual(pages, 1)
        XCTAssertEqual(matches.map(\.path), files.keys.sorted())
        try await coordinator.close(recent.id)
    }

    // MARK: Plumbing

    private func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor () async -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while await !condition() {
            guard Date() < end else { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Records which `UITextInputDelegate` calls the text view makes.
private final class CodeInputSpy: NSObject, UITextInputDelegate {
    var events: [String] = []
    func selectionWillChange(_ textInput: UITextInput?) { events.append("selectionWillChange") }
    func selectionDidChange(_ textInput: UITextInput?) { events.append("selectionDidChange") }
    func textWillChange(_ textInput: UITextInput?) { events.append("textWillChange") }
    func textDidChange(_ textInput: UITextInput?) { events.append("textDidChange") }
    #if !targetEnvironment(macCatalyst)
    func conversationContext(_ context: UIConversationContext?, didChange textInput: UITextInput?) {}
    #endif
}

/// A clone that starts as id 7 and whose first poll fails.
private final class FailingPollCloner: CodeCloneStarter, @unchecked Sendable {
    private let lock = NSLock()
    private var cancels: [UInt64] = []
    var cancelled: [UInt64] { lock.withLock { cancels } }

    func start(url: String, parent: URL, name: String, depth: UInt32) throws -> UInt64 { 7 }
    func poll(_ clone: UInt64) throws -> CodeCloneState { throw CodeFailure.storage("poll") }
    func cancel(_ clone: UInt64) { lock.withLock { cancels.append(clone) } }
}
