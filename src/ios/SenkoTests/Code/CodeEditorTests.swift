import XCTest
import Foundation
import SwiftUI
@testable import Senko

/// The iOS editor on the real engine (Phase 2 Task 6): `CodeTextView` typing through `CodeWorkspaceModel` into
/// `SE_COMMAND`, IME marked text kept local, autosave, files changed on disk, and read-only, binary and minified files.
/// Android twin: androidTest code/CodeEditorTest.kt.
@MainActor
final class CodeEditorTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeEditorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: Fixtures

    /// A project with `files` (relative path: bytes), its workspace loaded, and a text view connected to it.
    private func workspace(_ files: [String: Data], open path: String,
                           autosaveDelay: Duration = .seconds(2)) async throws -> (CodeWorkspaceModel, CodeTextView) {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        for (rel, bytes) in files {
            let url = store.library.appendingPathComponent("demo").appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url)
        }
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: autosaveDelay)
        addTeardownBlock { await model.close() }
        await model.load()
        await model.open(path)
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        return (model, view)
    }

    private func disk(_ rel: String) throws -> String {
        try String(contentsOf: store.library.appendingPathComponent("demo").appendingPathComponent(rel), encoding: .utf8)
    }

    private func rewrite(_ rel: String, _ text: String) throws {
        try Data(text.utf8).write(to: store.library.appendingPathComponent("demo").appendingPathComponent(rel))
    }

    /// The active buffer's text as the engine has it.
    private func engineText(_ model: CodeWorkspaceModel) throws -> String {
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        let info = try session.info(buffer: tab.buffer)
        return try session.lines(buffer: tab.buffer, first: 0, count: info.lineCount).lines.map(\.text).joined(separator: "\n")
    }

    private func caret(_ view: CodeTextView, line: UInt32, col: UInt32) {
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: line, col: col),
                                                to: CodeTextPosition(line: line, col: col))
    }

    // MARK: Tests

    /// The engine's `linkInPath` (a folder on the way to the file, or the file, became a link between its check and its
    /// write; nothing written): the save shows the plain notice, the edits stay in the buffer unsaved, and Try again
    /// saves once the folders are as they should be. Create and rename show the same plain reason. (A link already
    /// there when the save starts is the engine's `pathChanged`, and create/rename resolve names through links inside
    /// the project: only a race gives `linkInPath`, so the save's answer is injected here.)
    func testLinkInPathKeepsTheTextAndSaysWhy() async throws {
        let (model, view) = try await workspace(["sub/a.txt": Data("abc".utf8)], open: "sub/a.txt", autosaveDelay: .seconds(60))
        caret(view, line: 0, col: 3)
        view.insertText("d")
        model.saveAnswerForTests = CodeFailure.from(CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "linkInPath",
                                                                            message: "m"))
        try? await model.saveNow()
        XCTAssertEqual(model.active?.notice, .linkInPath)
        XCTAssertEqual(model.active?.dirty, true, "the text stays unsaved")
        XCTAssertEqual(try engineText(model), "abcd")
        XCTAssertEqual(try disk("sub/a.txt"), "abc", "nothing written")
        XCTAssertTrue(CodeWorkspaceModel.cannotSave(try XCTUnwrap(model.active)), "kept in a recovery copy when the app leaves")
        // Fixed on disk: Try again saves, and the notice goes.
        model.saveAnswerForTests = nil
        await model.retrySave()
        XCTAssertNil(model.active?.notice)
        XCTAssertEqual(try disk("sub/a.txt"), "abcd")
        // Open, create, rename, delete and replace-all: the same plain reason in their alert.
        let linkInPath = CodeFailure.from(CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "linkInPath", message: "m"))
        XCTAssertEqual(linkInPath as? CodeFailure, .linkInPath)
        XCTAssertEqual(CodeFailure.message(for: linkInPath), AppLocalized("A folder on the way is now a link, so Code left this file alone."))
        XCTAssertEqual(CodeNotice.linkInPath.accessibilityID, "code.editor.linkInPath")
    }

    func testMarkedTextNeverReachesEngine() async throws {
        let (model, view) = try await workspace(["a.txt": Data("abc".utf8), "b.txt": Data("other".utf8)], open: "a.txt")
        caret(view, line: 0, col: 3)
        view.insertText("d")
        XCTAssertEqual(try engineText(model), "abcd")
        XCTAssertEqual(view.displayedText(line: 0), "abcd", "TextKit lays out the changed line")

        // Composition, then an autosave flush: the engine and the disk have the committed text only.
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        XCTAssertEqual(view.text(in: try XCTUnwrap(view.markedTextRange)), "にほ")
        XCTAssertEqual(view.displayedText(line: 0), "abcdにほ", "marked text is drawn over its line")
        try await model.flush()
        XCTAssertEqual(try engineText(model), "abcd")
        XCTAssertEqual(try disk("a.txt"), "abcd")
        XCTAssertNotNil(view.markedTextRange, "a flush leaves the composition alone")

        // A tab switch drops the composition; nothing reaches the engine.
        let first = try XCTUnwrap(model.activeTab)
        await model.open("b.txt")
        XCTAssertNil(view.markedTextRange)
        model.activate(first)
        XCTAssertNil(view.markedTextRange)
        XCTAssertEqual(try engineText(model), "abcd")

        // Losing focus drops it too.
        caret(view, line: 0, col: 4)
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        _ = view.resignFirstResponder()
        XCTAssertNil(view.markedTextRange)
        try await model.flush()
        XCTAssertFalse(try engineText(model).contains("にほ"))
        XCTAssertFalse(try disk("a.txt").contains("にほ"))

        // A finished composition commits once, as one undo step.
        caret(view, line: 0, col: 4)
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(try engineText(model), "abcd")
        view.unmarkText()
        XCTAssertNil(view.markedTextRange)
        XCTAssertEqual(try engineText(model), "abcd日本")
        XCTAssertEqual(view.selections, [CodeSel(caret: CodePos(line: 0, col: 6))])
        model.undo()
        XCTAssertEqual(try engineText(model), "abcd")

        // Arabic, a right-to-left script: columns stay UTF-16 units.
        caret(view, line: 0, col: 4)
        view.insertText("مرحبا")
        XCTAssertEqual(try engineText(model), "abcdمرحبا")
        XCTAssertEqual(view.selections, [CodeSel(caret: CodePos(line: 0, col: 9))])
        let end = try XCTUnwrap(view.selectedTextRange?.end as? CodeTextPosition)
        XCTAssertEqual(end.pos, CodePos(line: 0, col: 9))
        XCTAssertEqual(view.offset(from: view.beginningOfDocument, to: end), 9)
        // A surrogate pair is two columns.
        view.insertText("😀")
        XCTAssertEqual(view.selections, [CodeSel(caret: CodePos(line: 0, col: 11))])
        XCTAssertEqual(try engineText(model), "abcdمرحبا😀")
    }

    func testAutosaveWaitsTwoSecondsAfterLastKey() async throws {
        let clock = CodeTestClock()
        var saves: [Duration] = []
        let autosave = CodeAutosave(delay: .seconds(2), clock: clock) { saves.append(clock.now.offset) }

        autosave.touched()                               // 0 s
        await clock.advance(to: .milliseconds(1_500))
        autosave.touched()                               // 1.5 s
        await clock.advance(to: .seconds(3))
        autosave.touched()                               // 3 s
        await clock.advance(to: .milliseconds(4_900))
        XCTAssertEqual(saves, [], "nothing saves while keys keep coming")
        await clock.advance(to: .seconds(5))
        XCTAssertEqual(saves, [.seconds(5)])
        await clock.advance(to: .seconds(10))
        XCTAssertEqual(saves, [.seconds(5)], "one save for the run")

        // A flush with nothing pending saves nothing; one with a pending key saves at once.
        try await autosave.flush()
        XCTAssertEqual(saves.count, 1)
        autosave.touched()
        try await autosave.flush()
        XCTAssertEqual(saves.count, 2)
        await clock.advance(to: .seconds(20))
        XCTAssertEqual(saves.count, 2, "the flushed save isn't repeated by the timer")
    }

    func testBackgroundFlushesAutosave() async throws {
        let (model, view) = try await workspace(["notes.md": Data("# notes\n".utf8)], open: "notes.md")
        caret(view, line: 1, col: 0)
        view.insertText("k")
        XCTAssertEqual(try disk("notes.md"), "# notes\n", "autosave waits")
        await model.scenePhaseChanged(.background)
        XCTAssertEqual(try disk("notes.md"), "# notes\nk")
        XCTAssertEqual(model.active?.dirty, false)
    }

    func testDiskChangeWhileDirtyAsks() async throws {
        // A long autosave delay: no timed save may land before `foregrounded` on a slow runner.
        let (model, view) = try await workspace(["a.txt": Data("one\n".utf8), "c.txt": Data("l0\nl1\nl2\n".utf8)],
                                                open: "a.txt", autosaveDelay: .seconds(3_600))
        // Dirty, then the file changes under it: ask, and leave the disk alone.
        caret(view, line: 0, col: 0)
        view.insertText("X")
        try rewrite("a.txt", "two two\n")
        await model.foregrounded()
        XCTAssertEqual(model.notice, .diskChanged)
        XCTAssertEqual(try disk("a.txt"), "two two\n")
        XCTAssertEqual(try engineText(model), "Xone\n")

        // Keep mine writes the buffer.
        await model.keepMine()
        XCTAssertNil(model.notice)
        XCTAssertEqual(try disk("a.txt"), "Xone\n")
        XCTAssertEqual(model.active?.dirty, false)

        // Dirty again, changed again: Reload brings back the disk's text.
        caret(view, line: 0, col: 0)
        view.insertText("Y")
        try rewrite("a.txt", "three\n")
        await model.foregrounded()
        XCTAssertEqual(model.notice, .diskChanged)
        await model.reload()
        XCTAssertNil(model.notice)
        XCTAssertEqual(try engineText(model), "three\n")
        XCTAssertEqual(model.active?.dirty, false)
        XCTAssertEqual(try disk("a.txt"), "three\n")

        // A clean buffer reloads without asking and keeps the cursor's line.
        await model.open("c.txt")
        caret(view, line: 2, col: 1)
        try rewrite("c.txt", "n0\nn1\nn2\nn3\n")
        await model.foregrounded()
        XCTAssertNil(model.notice)
        XCTAssertEqual(try engineText(model), "n0\nn1\nn2\nn3\n")
        XCTAssertEqual(view.selections.first?.head.line, 2)
    }

    func testReadOnlyAndBinaryNotices() async throws {
        let big = String(repeating: String(repeating: "x", count: 99) + "\n", count: 17 * 1024 * 1024 / 100 + 1024)
        let minified = "var a=1;" + String(repeating: "function f(b){return b+1};", count: 5 * 1024 * 1024 / 26)
        let (model, view) = try await workspace(["bin.dat": Data([0x89, 0x50, 0x00, 0x01, 0x00, 0x02]),
                                                 "big.log": Data(big.utf8), "min.js": Data(minified.utf8)],
                                                open: "bin.dat")
        // Binary: the empty state, no editor.
        XCTAssertEqual(model.notice, .binary)
        XCTAssertEqual(model.notice?.accessibilityID, "code.editor.binary")
        XCTAssertFalse(model.showsEditor)

        // Over 16 MiB: read-only, with its reason, and typing changes nothing.
        await model.open("big.log")
        guard case .readOnly(let reason)? = model.notice else { return XCTFail("big.log isn't read-only") }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertEqual(model.notice?.accessibilityID, "code.editor.readOnly")
        XCTAssertTrue(model.showsEditor)
        XCTAssertTrue(view.readOnly)
        let before = try XCTUnwrap(model.active?.revision)
        caret(view, line: 0, col: 0)
        view.insertText("z")
        view.deleteBackward()
        XCTAssertEqual(model.active?.revision, before)
        XCTAssertEqual(try XCTUnwrap(model.session).lines(buffer: XCTUnwrap(model.active).buffer, first: 0, count: 1).lines.first?.text,
                       String(repeating: "x", count: 99))
        XCTAssertEqual(model.active?.dirty, false)

        // A 5 MiB single line: opens and scrolls in under a second, drawn cut short with the marker.
        let start = ContinuousClock.now
        await model.open("min.js")
        view.layoutIfNeeded()
        view.contentOffset = CGPoint(x: 4_000, y: 0)
        view.layoutIfNeeded()
        view.contentOffset = CGPoint(x: 0, y: 0)
        view.layoutIfNeeded()
        let elapsed = ContinuousClock.now - start
        XCTAssertLessThan(elapsed, .seconds(1), "opening the minified file took \(elapsed)")
        guard case .readOnly? = model.notice else { return XCTFail("a line over 64 KiB opens read-only") }
        let shown = try XCTUnwrap(view.displayedText(line: 0))
        XCTAssertTrue(shown.hasPrefix(String(minified.prefix(100))))
        XCTAssertTrue(shown.hasSuffix(CodeTextContentManager.longLineMarker))
        XCTAssertEqual(shown.utf16.count, CodeTextContentManager.maxDrawnColumns + CodeTextContentManager.longLineMarker.utf16.count)
        XCTAssertGreaterThan(view.contentSize.width, view.bounds.width)
    }

    /// ✕ with a tab changed on disk under unsaved edits: nothing closes until asked. Cancel keeps it all, Save my version
    /// writes the buffer and closes, Discard closes and leaves the disk alone.
    func testCloseWithUnsavedEditsAsks() async throws {
        let (model, view) = try await workspace(["a.txt": Data("one\n".utf8)], open: "a.txt", autosaveDelay: .seconds(3_600))
        caret(view, line: 0, col: 0)
        view.insertText("X")
        try rewrite("a.txt", "theirs\n")
        await model.foregrounded()
        XCTAssertEqual(model.notice, .diskChanged)
        let session = try XCTUnwrap(model.session)
        let buffer = try XCTUnwrap(model.active?.buffer)

        let closed = await model.requestClose()
        XCTAssertFalse(closed)
        XCTAssertEqual(model.unsaved, .project)
        XCTAssertNoThrow(try session.info(buffer: buffer), "the buffer stays open")
        XCTAssertEqual(try disk("a.txt"), "theirs\n")

        let cancelled = await model.resolveUnsaved(.cancel)
        XCTAssertFalse(cancelled)
        XCTAssertNil(model.unsaved)
        XCTAssertEqual(try engineText(model), "Xone\n")

        _ = await model.requestClose()
        let saved = await model.resolveUnsaved(.saveMine)
        XCTAssertTrue(saved)
        XCTAssertEqual(try disk("a.txt"), "Xone\n")
        XCTAssertThrowsError(try session.info(buffer: buffer), "closed after saving")
    }

    func testDiscardOnCloseLeavesTheDisk() async throws {
        let (model, view) = try await workspace(["a.txt": Data("one\n".utf8)], open: "a.txt", autosaveDelay: .seconds(3_600))
        caret(view, line: 0, col: 0)
        view.insertText("X")
        try rewrite("a.txt", "theirs\n")
        await model.foregrounded()
        let session = try XCTUnwrap(model.session)
        let buffer = try XCTUnwrap(model.active?.buffer)
        let closed = await model.requestClose()
        XCTAssertFalse(closed)
        let discarded = await model.resolveUnsaved(.discard)
        XCTAssertTrue(discarded)
        XCTAssertEqual(try disk("a.txt"), "theirs\n")
        XCTAssertThrowsError(try session.info(buffer: buffer))
    }

    /// A tab whose save fails isn't closed: Save my version that fails again keeps it, with its banner; once the folder
    /// can be written, Save my version writes it and closes the tab.
    func testCloseTabWithAFailedSaveAsks() async throws {
        let (model, view) = try await workspace(["sub/a.txt": Data("one\n".utf8)], open: "sub/a.txt",
                                                autosaveDelay: .seconds(3_600))
        let folder = store.library.appendingPathComponent("demo/sub")
        let file = folder.appendingPathComponent("a.txt")
        caret(view, line: 0, col: 0)
        view.insertText("X")
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        addTeardownBlock {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
        // A failed save makes the flush fail, so autosave keeps it pending (tried again on ⌘S and in the background).
        var flushFailed = false
        do { try await model.flush() } catch { flushFailed = true }
        XCTAssertTrue(flushFailed)
        XCTAssertTrue(model.autosave.hasPending)
        guard case .saveFailed? = model.notice else { return XCTFail("the save should fail, got \(String(describing: model.notice))") }
        let id = try XCTUnwrap(model.activeTab)

        let closed = await model.closeTab(id)
        XCTAssertFalse(closed)
        XCTAssertEqual(model.unsaved, .tab(id))
        let failedAgain = await model.resolveUnsaved(.saveMine)
        XCTAssertFalse(failedAgain)
        XCTAssertEqual(model.tabs.count, 1)
        guard case .saveFailed? = model.notice else { return XCTFail("the banner stays") }
        XCTAssertEqual(try engineText(model), "Xone\n")

        // The failed save is still pending: once the folder is writable again, closing the tab retries it, which saves,
        // so the tab closes without asking.
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        let closedNow = await model.closeTab(id)
        XCTAssertTrue(closedNow)
        XCTAssertNil(model.unsaved)
        XCTAssertTrue(model.tabs.isEmpty)
        XCTAssertEqual(try disk("sub/a.txt"), "Xone\n")
    }

    /// Flushes that wait on one save never start a second save while another runs.
    func testFlushesNeverOverlapSaves() async throws {
        var running = 0, most = 0, saves = 0
        var gates: [CheckedContinuation<Void, Never>] = []
        let autosave = CodeAutosave(delay: .seconds(3_600)) {
            running += 1
            most = max(most, running)
            saves += 1
            await withCheckedContinuation { gates.append($0) }
            running -= 1
        }
        func settle() async {
            for _ in 0..<20 {
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        func finishSave() async {
            while gates.isEmpty { await Task.yield() }
            gates.removeFirst().resume()
            await settle()
        }
        autosave.touched()
        let a = Task { try await autosave.flush() }
        await settle()
        XCTAssertEqual(saves, 1)
        autosave.touched()
        let b = Task { try await autosave.flush() }
        let c = Task { try await autosave.flush() }
        await settle()
        await finishSave()                // save 1 ends; one waiter starts save 2
        XCTAssertEqual(saves, 2)
        autosave.touched()
        let d = Task { try await autosave.flush() }
        await settle()
        XCTAssertEqual(saves, 2, "a flush waits for the running save")
        await finishSave()                // save 2 ends; d starts save 3
        XCTAssertEqual(saves, 3)
        await finishSave()
        for task in [a, b, c, d] { try await task.value }
        XCTAssertEqual(most, 1, "saves never overlap")
        XCTAssertEqual(saves, 3)
    }

    /// UITextInput offsets on a 150,000-line file: from the start to a caret near the end and back, reading only a few
    /// pages and keeping the cache bounded.
    func testOffsetsOnALargeFileStayBounded() async throws {
        let text = (0..<150_000).map { "line \($0)" }.joined(separator: "\n")
        let (_, view) = try await workspace(["big.txt": Data(text.utf8)], open: "big.txt")
        let cache = try XCTUnwrap(view.cache)
        view.layoutIfNeeded()
        caret(view, line: 149_990, col: 3)
        let before = cache.fetches

        let start = try XCTUnwrap(view.selectedTextRange?.start)
        let offset = view.offset(from: view.beginningOfDocument, to: start)
        let back = try XCTUnwrap(view.position(from: view.beginningOfDocument, offset: offset) as? CodeTextPosition)
        XCTAssertEqual(back.pos, CodePos(line: 149_990, col: 3))
        let backward = try XCTUnwrap(view.position(from: start, offset: -offset) as? CodeTextPosition)
        XCTAssertEqual(backward.pos, CodePos(line: 0, col: 0))
        XCTAssertLessThanOrEqual(cache.fetches - before, 2, "only the pages at the two ends are read")
        XCTAssertLessThanOrEqual(cache.cachedLines, cache.keepLimit + cache.page)

        // Steps across a line break stay exact, as the tokenizer needs.
        let endOfLine = CodeTextPosition(line: 149_990, col: 11)
        let next = try XCTUnwrap(view.position(from: endOfLine, offset: 1) as? CodeTextPosition)
        XCTAssertEqual(next.pos, CodePos(line: 149_991, col: 0))
        XCTAssertEqual(view.offset(from: endOfLine, to: next), 1)
        let previous = try XCTUnwrap(view.position(from: next, offset: -1) as? CodeTextPosition)
        XCTAssertEqual(previous.pos, endOfLine.pos)

        // Reading every page in turn keeps the cache bounded.
        for line in stride(from: UInt32(0), to: 150_000, by: 997) { _ = cache.line(line) }
        XCTAssertLessThanOrEqual(cache.cachedLines, cache.keepLimit + cache.page)
    }

    /// One offset rule both ways, in UTF-16 units, over blank lines, short lines and lines holding surrogate pairs and
    /// Arabic: a small step round-trips exactly when it ends on a character's edge, and one that would end inside a
    /// pair stops at the pair's edge in its direction; positions 0 to 5,000 lines away round-trip; offsets grow in
    /// document order across the 64-line window's edge.
    func testOffsetsRoundTripAndStayMonotonic() async throws {
        func line(_ i: Int) -> String {
            if i % 3 == 0 { return "" }
            if i % 7 == 1 { return "😀 مرحبا 😀" }
            if i % 5 == 2 { return "x" }
            return "line \(i)"
        }
        let text = (0..<6_000).map(line).joined(separator: "\n")
        let (_, view) = try await workspace(["mixed.txt": Data(text.utf8)], open: "mixed.txt")
        func at(_ l: Int, _ c: Int) -> CodeTextPosition { CodeTextPosition(line: UInt32(l), col: UInt32(c)) }
        func onBoundary(_ p: CodeTextPosition) -> Bool {
            let s = line(Int(p.line)) as NSString
            return p.col == 0 || Int(p.col) >= s.length || s.rangeOfComposedCharacterSequence(at: Int(p.col)).location == Int(p.col)
        }

        // Small steps from a plain line, a blank line, and from just after the first 😀 on an emoji line (106).
        XCTAssertEqual(line(106), "😀 مرحبا 😀")
        for start in [at(100, 3), at(102, 0), at(106, 2), at(106, 11)] {
            for n in -70...70 {
                let landed = try XCTUnwrap(view.position(from: start, offset: n) as? CodeTextPosition)
                XCTAssertTrue(onBoundary(landed), "\(start) + \(n) landed inside a character at \(landed)")
                let back = view.offset(from: start, to: landed)
                if back != n {
                    // Only a snap out of a surrogate pair, one unit further in the step's direction.
                    XCTAssertEqual(back, n + (n > 0 ? 1 : -1), "\(start) + \(n) → \(landed)")
                }
            }
        }
        // UTF-16 units: the emoji line is 11 long; a step into 😀 stops at its edge, in the step's direction.
        XCTAssertEqual(view.offset(from: at(106, 0), to: at(106, 11)), 11)
        XCTAssertEqual((view.position(from: at(106, 0), offset: 1) as? CodeTextPosition)?.pos, CodePos(line: 106, col: 2))
        XCTAssertEqual((view.position(from: at(106, 2), offset: -1) as? CodeTextPosition)?.pos, CodePos(line: 106, col: 0))
        XCTAssertEqual((view.position(from: at(106, 11), offset: -1) as? CodeTextPosition)?.pos, CodePos(line: 106, col: 9))
        XCTAssertEqual((view.position(from: at(106, 0), offset: 2) as? CodeTextPosition)?.pos, CodePos(line: 106, col: 2))
        XCTAssertEqual(view.offset(from: at(106, 0), to: at(106, 2)), 2)

        // Positions 0, 1, 2, 10, 64, 65 and 5,000 lines away, both ways.
        let origin = at(106, 2)
        for distance in [0, 1, 2, 10, 64, 65, 5_000] {
            // The end of the target line's first character (a boundary: never inside a pair).
            let text = line(106 + distance) as NSString
            let target = at(106 + distance, text.length == 0 ? 0 : text.rangeOfComposedCharacterSequence(at: 0).upperBound)
            let forward = view.offset(from: origin, to: target)
            XCTAssertEqual((view.position(from: origin, offset: forward) as? CodeTextPosition)?.pos, target.pos, "\(distance) lines")
            let backward = view.offset(from: target, to: origin)
            XCTAssertEqual(backward, -forward)
            XCTAssertEqual((view.position(from: target, offset: backward) as? CodeTextPosition)?.pos, origin.pos, "\(distance) back")
        }

        // Offsets grow in document order, across the window's edge too.
        var previous = Int.min
        for l in 107...(106 + 70) {
            for col in Array(Set([0, (line(l) as NSString).length])).sorted() {
                let offset = view.offset(from: origin, to: at(l, col))
                XCTAssertGreaterThan(offset, previous, "line \(l) col \(col)")
                previous = offset
            }
        }
        let lastNear = view.offset(from: origin, to: at(106 + 64, (line(106 + 64) as NSString).length))
        let firstFar = view.offset(from: origin, to: at(106 + 65, 0))
        XCTAssertGreaterThan(firstFar, lastNear)
        XCTAssertGreaterThan(firstFar, 65 * (CodeTextContentManager.maxDrawnColumns + 100), "far offsets exceed any near one")
    }

    /// The system tokenizer finds whole words on lines where emoji, Devanagari vowel signs or Arabic diacritics come
    /// before the word (UTF-16 offsets, as it counts), and double tap selects that word.
    func testTokenizerFindsWordsAfterEmojiAndMarks() async throws {
        let lines = ["😀 hello world", "नमस्ते दुनिया test", "مَرْحَبًا بِالْعَالَمِ"]
        let (_, view) = try await workspace(["words.txt": Data(lines.joined(separator: "\n").utf8)], open: "words.txt")
        func inside(_ line: Int, _ word: String) -> CodeTextPosition {
            let text = lines[line] as NSString
            let start = text.range(of: word).location
            // One character into the word: on a character's edge.
            let col = text.rangeOfComposedCharacterSequence(at: start).upperBound
            return CodeTextPosition(line: UInt32(line), col: UInt32(col))
        }
        for (line, word) in [(0, "world"), (0, "hello"), (1, "test"), (1, "दुनिया"), (2, "بِالْعَالَمِ")] {
            let position = inside(line, word)
            let range = view.tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.forward))
                ?? view.tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.backward))
            let found = try XCTUnwrap(range, "no word at \(word)")
            XCTAssertEqual(view.text(in: found), word)
        }

        // Double tap's path selects "world" whole.
        XCTAssertTrue(view.selectWord(at: inside(0, "world")))
        XCTAssertEqual(view.text(in: try XCTUnwrap(view.selectedTextRange)), "world")
        let start = (lines[0] as NSString).range(of: "world").location
        XCTAssertEqual(view.selections, [CodeSel(anchor: CodePos(line: 0, col: UInt32(start)),
                                                 head: CodePos(line: 0, col: UInt32(start + 5)))])
    }

    /// SwiftUI can start the workspace's load twice: one hold is taken, and closing gives it back, so the library can
    /// rename the project afterwards.
    func testConcurrentLoadsTakeOneHold() async throws {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "twice")
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        async let first: Void = model.load()
        async let second: Void = model.load()
        _ = await (first, second)
        XCTAssertEqual(model.session?.holders, 1)
        await model.close()
        XCTAssertEqual(model.session?.holders, 0)
        try await coordinator.renameProject(recent.id, to: "renamed")
    }

    /// Backspace in a line's indentation steps back one indent, and an empty pair goes together, however the keyboard
    /// asks: `deleteBackward` at a caret; UIKit's own way (it selects the character before the caret, then calls
    /// `deleteBackward`); or a replace of that character with nothing. A character the person selected is only itself.
    func testBackspaceKeepsTheEnginesRulesHoweverTheKeyboardAsks() async throws {
        let (model, view) = try await workspace(["a.py": Data("def f():\n            x\n".utf8)], open: "a.py")
        let range = { (line: UInt32, from: UInt32, to: UInt32) in
            try XCTUnwrap(view.textRange(from: CodeTextPosition(line: line, col: from), to: CodeTextPosition(line: line, col: to)))
        }
        caret(view, line: 1, col: 12)
        view.deleteBackward()
        XCTAssertEqual(try engineText(model), "def f():\n        x\n")

        // UIKit: select the character before the caret, then deleteBackward, in one turn.
        view.selectedTextRange = try range(1, 7, 8)
        view.deleteBackward()
        XCTAssertEqual(try engineText(model), "def f():\n    x\n")
        XCTAssertEqual(view.selections, [CodeSel(caret: CodePos(line: 1, col: 4))])

        view.replace(try range(1, 3, 4), withText: "")
        XCTAssertEqual(try engineText(model), "def f():\nx\n")
        XCTAssertEqual(view.selections, [CodeSel(caret: CodePos(line: 1, col: 0))])

        caret(view, line: 1, col: 1)
        view.insertText("(")
        XCTAssertEqual(try engineText(model), "def f():\nx()\n")
        view.selectedTextRange = try range(1, 1, 2)
        view.deleteBackward()
        XCTAssertEqual(try engineText(model), "def f():\nx\n")

        // A selection the person made a while ago: Backspace removes what is selected, no more.
        caret(view, line: 1, col: 0)
        view.insertText("    ")
        XCTAssertEqual(try engineText(model), "def f():\n    x\n")
        view.selectedTextRange = try range(1, 3, 4)
        try await Task.sleep(for: .milliseconds(50))
        view.deleteBackward()
        XCTAssertEqual(try engineText(model), "def f():\n   x\n")
    }

    func testEmptyFileAndLastLineWithoutNewline() async throws {
        let (model, view) = try await workspace(["empty.txt": Data(), "tail.txt": Data("a\nb".utf8)], open: "empty.txt")
        XCTAssertEqual(view.cache?.lineCount, 1)
        XCTAssertEqual(view.endOfDocument as? CodeTextPosition, CodeTextPosition(line: 0, col: 0))
        view.insertText("\n")
        XCTAssertEqual(try engineText(model), "\n")
        XCTAssertEqual(view.selections, [CodeSel(caret: CodePos(line: 1, col: 0))])
        view.insertText("x")
        XCTAssertEqual(view.displayedText(line: 1), "x")
        XCTAssertEqual(view.displayedText(line: 0), "")
        view.deleteBackward()
        view.deleteBackward()
        XCTAssertEqual(try engineText(model), "")

        await model.open("tail.txt")
        XCTAssertEqual(view.endOfDocument as? CodeTextPosition, CodeTextPosition(line: 1, col: 1))
        XCTAssertEqual(view.text(in: view.textRange(from: view.beginningOfDocument, to: view.endOfDocument)!), "a\nb")
        XCTAssertEqual(view.offset(from: view.beginningOfDocument, to: view.endOfDocument), 3)
        view.selectedTextRange = view.textRange(from: view.endOfDocument, to: view.endOfDocument)
        view.insertText("c")
        XCTAssertEqual(try engineText(model), "a\nbc")
    }
}

/// A clock tests move by hand: sleepers wake when `advance` passes their deadline.
final class CodeTestClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private struct Sleeper {
        let id: UUID
        let deadline: Instant
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var current = Instant(offset: .zero)
    private var sleepers: [Sleeper] = []

    var now: Instant { lock.withLock { current } }
    var minimumResolution: Duration { .zero }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                enum Outcome { case cancelled, ready, waiting }
                let outcome = lock.withLock { () -> Outcome in
                    if Task.isCancelled { return .cancelled }
                    if deadline <= current { return .ready }
                    sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return .waiting
                }
                switch outcome {
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .ready: continuation.resume()
                case .waiting: break
                }
            }
        } onCancel: {
            let sleeper = lock.withLock { () -> Sleeper? in
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return sleepers.remove(at: index)
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves the time to `offset`, wakes the sleepers due by then and lets them run.
    @MainActor
    func advance(to offset: Duration) async {
        let due = lock.withLock { () -> [Sleeper] in
            current = Instant(offset: offset)
            let due = sleepers.filter { $0.deadline <= current }
            sleepers.removeAll { $0.deadline <= current }
            return due
        }
        for sleeper in due { sleeper.continuation.resume() }
        // A woken sleeper hops back to the main actor through the global executor: give it real time to get there.
        for _ in 0..<25 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(2))
        }
    }
}
