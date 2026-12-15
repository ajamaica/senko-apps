import XCTest
import SwiftUI
import UIKit
@testable import Senko

/// In-file find and project search with the replace preview (Phase 2 Task 10) on the real engine: find runs SE_FIND on
/// the live buffer and highlights at UTF-16 columns, replace and replace all are one undo step each, project search
/// flushes dirty tabs first and drops a cancelled query's pages, and a project replace skips every file that moved on
/// since the preview. Android twins: test code/CodeSearchModelTest.kt and androidTest code/CodeSearchTest.kt.
@MainActor
final class CodeSearchTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeSearchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: Fixtures

    /// A project with `files`, `open` opened in the Code tab, a text view and the commands connected to it.
    private func workspace(_ files: [String: String], open: String?, backend: ((CodeCoordinator) -> CodeSearchBackend)? = nil,
                           autosaveDelay: Duration = .seconds(60)) async throws -> (CodeWorkspaceModel, CodeTextView, CodeCommands) {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        for (rel, text) in files { try write(rel, text) }
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: autosaveDelay)
        addTeardownBlock { await model.close() }
        await model.load()
        if let open { await model.open(open) }
        model.phoneTab = .code
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        let commands = CodeCommands(model: model, searchBackend: backend?(coordinator) ?? coordinator)
        commands.connect(view)
        return (model, view, commands)
    }

    private func url(_ rel: String) -> URL {
        store.library.appendingPathComponent("demo").appendingPathComponent(rel)
    }

    /// Writes `rel` and dates it a minute back, out of the 2 s margin a search gives files written while it starts.
    private func write(_ rel: String, _ text: String) throws {
        try FileManager.default.createDirectory(at: url(rel).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url(rel))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: url(rel).path)
    }

    private func disk(_ rel: String) throws -> String { try String(contentsOf: url(rel), encoding: .utf8) }

    private func engineText(_ model: CodeWorkspaceModel) throws -> String {
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        let info = try session.info(buffer: tab.buffer)
        return try session.lines(buffer: tab.buffer, first: 0, count: info.lineCount).lines.map(\.text).joined(separator: "\n")
    }

    private func caret(_ view: CodeTextView, line: UInt32, col: UInt32) {
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: line, col: col), to: CodeTextPosition(line: line, col: col))
    }

    private func waitUntil(timeout: Double = 10, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(condition())
    }

    /// Runs the search for `pattern` and waits for its last page.
    private func runSearch(_ search: CodeSearchModel, _ pattern: String, regex: Bool = false) async throws {
        search.query.pattern = pattern
        search.query.regex = regex
        search.run()
        try await waitUntil { !search.running }
    }

    // MARK: In-file find

    func testFindHighlightsUnsavedText() async throws {
        let (model, view, commands) = try await workspace(["a.txt": "😀 needle\n日本 needle\nمرحبا needle\nhay"], open: "a.txt")
        // Typed, not saved: find reads the live buffer.
        caret(view, line: 3, col: 3)
        view.insertText(" needle")
        XCTAssertTrue(model.active?.dirty == true)
        XCTAssertFalse(try disk("a.txt").contains("hay needle"))

        commands.run(.find)
        let find = commands.find
        XCTAssertTrue(find.isOpen)
        XCTAssertFalse(find.showsReplace)
        find.query = "needle"
        await find.refresh()
        XCTAssertNil(find.error)
        XCTAssertEqual(find.matches.map(\.start), [CodePos(line: 0, col: 3), CodePos(line: 1, col: 3),
                                                   CodePos(line: 2, col: 6), CodePos(line: 3, col: 4)])
        XCTAssertEqual(find.countText, AppLocalized("\(1) of \(4)"))
        // The view draws every match; each highlight covers exactly "needle" after the emoji (a surrogate pair), CJK
        // and Arabic, because both sides count UTF-16 units.
        XCTAssertEqual(view.findMatches.count, 4)
        view.layoutIfNeeded()
        for match in find.matches {
            let range = CodeTextRange(match.start, match.end)
            XCTAssertEqual(view.text(in: range), "needle", "line \(match.start.line)")
            let rect = view.findHighlightRect(match)
            let left = view.caretRect(for: CodeTextPosition(match.start)).midX
            let right = view.caretRect(for: CodeTextPosition(match.end)).midX
            XCTAssertEqual(rect.minX, left, accuracy: 1)
            XCTAssertEqual(rect.maxX, right, accuracy: 1)
            XCTAssertGreaterThan(rect.minX, view.caretRect(for: CodeTextPosition(line: match.start.line, col: 0)).midX)
        }
        // ↓ / ↑ step through them and select the current one.
        find.next()
        XCTAssertEqual(find.current, 1)
        XCTAssertEqual(view.selections, [CodeSel(anchor: CodePos(line: 1, col: 3), head: CodePos(line: 1, col: 9))])
        find.previous()
        find.previous()
        XCTAssertEqual(find.current, 3, "previous wraps to the last")
        // Typing changes the buffer: the matches follow it.
        caret(view, line: 3, col: 0)
        view.insertText("needle ")
        await find.refresh()
        XCTAssertEqual(find.matches.count, 5)
        find.close()
        XCTAssertFalse(find.isOpen)
        XCTAssertTrue(view.findMatches.isEmpty)
    }

    func testFindReplaceAllIsOneUndo() async throws {
        let (model, view, commands) = try await workspace(["a.swift": "let fetchA = 1\nlet fetchB = fetchA"], open: "a.swift")
        commands.run(.replace)
        let find = commands.find
        XCTAssertTrue(find.showsReplace)
        // Regex captures expand per match (the engine's own expansion).
        find.regex = true
        find.query = #"fetch(\w)"#
        find.replacement = "load$1"
        await find.refresh()
        XCTAssertEqual(find.matches.map(\.replacement), ["loadA", "loadB", "loadA"])
        // Replace one: the current match, then the next one is current.
        await find.replaceOne()
        XCTAssertEqual(try engineText(model), "let loadA = 1\nlet fetchB = fetchA")
        XCTAssertEqual(find.matches.count, 2)
        model.undo()
        XCTAssertEqual(try engineText(model), "let fetchA = 1\nlet fetchB = fetchA", "one replace is one undo step")
        await find.refresh()
        await find.replaceAll()
        XCTAssertEqual(try engineText(model), "let loadA = 1\nlet loadB = loadA")
        XCTAssertTrue(find.matches.isEmpty)
        XCTAssertTrue(model.active?.dirty == true)
        XCTAssertEqual(view.displayedText(line: 1), "let loadB = loadA", "the view shows the replaced text")
        model.undo()
        XCTAssertEqual(try engineText(model), "let fetchA = 1\nlet fetchB = fetchA", "replace all is one undo step")
    }

    func testFindFieldKeepsFocus() async throws {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        try write("a.swift", "let needle = 1\nneedle()\n")
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let screen = CodeWorkspaceView(model: model)
        window.rootViewController = UIHostingController(rootView: screen)
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
            await model.close()
        }
        try await waitUntil { !model.loading }
        await model.open("a.swift")
        model.phoneTab = .code
        try await waitUntil { Self.find(CodeTextView.self, in: window) != nil }
        let text = try XCTUnwrap(Self.find(CodeTextView.self, in: window))
        XCTAssertTrue(text.becomeFirstResponder())

        // ⌘F from the editor: the find field takes the keys and keeps them while typing (the key host and the editor
        // never take them back).
        let editorKeys = try XCTUnwrap(text.keyCommands)
        let commandF = try XCTUnwrap(editorKeys.first { $0.input == "f" && $0.modifierFlags == .command })
        XCTAssertFalse(commandF.attributes.contains(.disabled))
        text.performCodeShortcut(commandF)
        try await waitUntil { (window.codeFirstResponder as? UIView)?.accessibilityIdentifier == "code.find.query" }
        let field = try XCTUnwrap(window.codeFirstResponder as? CodeSearchTextField)
        field.insertText("need")
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(field.isFirstResponder, "typing keeps the find field focused")
        let commands = try XCTUnwrap(text.commandHost)
        XCTAssertEqual(commands.find.query, "need")
        try await waitUntil { commands.find.matches.count == 2 }

        // Shortcuts work from the field: ⌘F again keeps it there, Return steps, Escape closes find.
        let keys = try XCTUnwrap(field.keyCommands)
        field.performCodeShortcut(try XCTUnwrap(keys.first { $0.input == "f" && $0.modifierFlags == .command }))
        commands.keyReleased()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertTrue(field.delegate?.textFieldShouldReturn?(field) == false)
        XCTAssertEqual(commands.find.current, 1, "Return goes to the next match")
        field.performCodeShortcut(try XCTUnwrap(keys.first { $0.input == "\r" && $0.modifierFlags == .shift }))
        XCTAssertEqual(commands.find.current, 0, "Shift+Return goes back")
        // ⌘P from the field reaches the workspace too.
        field.performCodeShortcut(try XCTUnwrap(keys.first { $0.input == "p" && $0.modifierFlags == .command }))
        XCTAssertTrue(commands.quickOpen)
        commands.quickOpen = false
        commands.keyReleased()
        field.performCodeShortcut(try XCTUnwrap(keys.first { $0.input == UIKeyCommand.inputEscape }))
        XCTAssertFalse(commands.find.isOpen)
        try await waitUntil { window.codeFirstResponder is CodeTextView }
    }

    /// The search pane's field takes the keys and keeps them while typing; Return searches and puts the keyboard away
    /// (the workspace's key host has the keys again), so the results show.
    func testSearchFieldKeepsFocusAndReturnShowsResults() async throws {
        let (_, view, commands) = try await workspace(["a.swift": "let needle = 1\n"], open: nil)
        defer { withExtendedLifetime(view) {} }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let search = commands.search
        window.rootViewController = UIHostingController(rootView: VStack(spacing: 0) {
            CodeSearchPane(search: search, commands: commands, open: { _ in }, close: { search.hide() })
            CodeKeyHost(commands: commands).frame(width: 0, height: 0)
        })
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        commands.run(.projectSearch)
        XCTAssertTrue(search.shown)
        try await waitUntil { (window.codeFirstResponder as? UIView)?.accessibilityIdentifier == "code.search.query" }
        let field = try XCTUnwrap(window.codeFirstResponder as? CodeSearchTextField)
        field.insertText("needle")
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(field.isFirstResponder, "typing keeps the search field focused")
        XCTAssertEqual(search.query.pattern, "needle")
        XCTAssertEqual(field.delegate?.textFieldShouldReturn?(field), false)
        try await waitUntil { !search.running && search.results.count == 1 }
        try await waitUntil { window.codeFirstResponder is CodeKeyHostView }
        XCTAssertFalse(field.isFirstResponder, "Return put the keyboard away")
    }

    func testFindDropsCompositionBeforeReplacing() async throws {
        let (model, view, commands) = try await workspace(["a.txt": "one two"], open: "a.txt")
        defer { withExtendedLifetime(view) {} }
        commands.run(.replace)
        let find = commands.find
        find.query = "two"
        await find.refresh()
        // A replacement still being composed never reaches the engine: only committed text is the replacement.
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        let field = CodeSearchTextField(frame: CGRect(x: 0, y: 0, width: 200, height: 44))
        window.addSubview(field)
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        field.onText = { find.replacement = $0 }
        XCTAssertTrue(field.becomeFirstResponder())
        field.insertText("x")
        field.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(find.replacement, "x")
        await find.replaceAll()
        XCTAssertEqual(try engineText(model), "one x")
    }

    // MARK: Project search

    func testProjectSearchFlushesDirtyTabsFirst() async throws {
        let (model, view, commands) = try await workspace(["a.txt": "hay\n", "b.txt": "nothing\n"], open: "a.txt")
        caret(view, line: 0, col: 3)
        view.insertText(" needle")
        XCTAssertTrue(model.active?.dirty == true)
        XCTAssertFalse(try disk("a.txt").contains("needle"), "autosave hasn't run yet")
        let search = commands.search
        try await runSearch(search, "needle")
        XCTAssertEqual(search.results.map(\.path), ["a.txt"])
        XCTAssertEqual(search.results.first?.matches.first?.preview, "hay needle")
        XCTAssertEqual(try disk("a.txt"), "hay needle\n")
        XCTAssertTrue(model.active?.dirty == false)
        XCTAssertEqual(search.summary, "1 result in 1 file", "each count takes its plural")
    }

    func testNewQueryCancelsOld() async throws {
        var spy: CodeSearchSpy!
        let (_, _, commands) = try await workspace(["a.txt": "needle\n", "z.txt": "other\n"], open: nil) { coordinator in
            spy = CodeSearchSpy(coordinator, holding: "needle")
            return spy
        }
        let search = commands.search
        search.query.pattern = "needle"
        search.run()
        try await waitUntil { spy.started == 1 }
        // A new query while the first is still out: the old one is cancelled and only the new one's pages show.
        search.query.pattern = "other"
        search.run()
        try await waitUntil { !search.running && spy.started == 2 }
        XCTAssertGreaterThanOrEqual(spy.cancels, 1, "the new query cancelled the old one")
        XCTAssertEqual(search.results.map(\.path), ["z.txt"])
        // The old search's pages arrive late (it was held back): they are dropped.
        spy.release()
        try await waitUntil { spy.finished == 2 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(search.results.map(\.path), ["z.txt"], "no page of the old query shows")
        XCTAssertFalse(search.running)
    }

    func testTruncatedNotice() async throws {
        let (_, _, commands) = try await workspace(["many.txt": String(repeating: "a ", count: 10_050)], open: nil)
        let search = commands.search
        try await runSearch(search, "a")
        XCTAssertTrue(search.truncated)
        XCTAssertEqual(search.results.flatMap(\.matches).count, 10_000)
        XCTAssertEqual(search.summary, AppLocalized("Showing the first 10,000 matches"))
    }

    /// A file reached through a link is never read: the search says how many were skipped, in a quiet line. (The
    /// engine counts a link met at the moment of a read, which a test can't time from here: the last page's count is
    /// added by the spy; the link itself is real, and its target's text never shows.)
    func testSearchSaysHowManyFilesWereSkipped() async throws {
        let outside = base.appendingPathComponent("outside.txt")
        try Data("needle outside".utf8).write(to: outside)
        var spy: CodeSearchSpy?
        let (_, _, commands) = try await workspace(["a.txt": "needle here"], open: nil, backend: { coordinator in
            let made = CodeSearchSpy(coordinator)
            made.skipped = 1
            spy = made
            return made
        })
        _ = spy
        try FileManager.default.createSymbolicLink(at: url("link.txt"), withDestinationURL: outside)
        let search = commands.search
        try await runSearch(search, "needle")
        XCTAssertEqual(search.results.map(\.path), ["a.txt"], "nothing from outside")
        XCTAssertEqual(search.skipped, 1)
        XCTAssertEqual(search.skippedNote, AppLocalized("Files skipped because they are reached through a link: \(1)"))
    }

    func testBadRegexShowsInlineError() async throws {
        let (_, view, commands) = try await workspace(["a.txt": "x(y"], open: "a.txt")
        defer { withExtendedLifetime(view) {} }
        commands.run(.find)
        commands.find.regex = true
        commands.find.query = "x("
        await commands.find.refresh()
        XCTAssertNotNil(commands.find.error)
        XCTAssertTrue(commands.find.matches.isEmpty)
        commands.find.regex = false
        await commands.find.refresh()
        XCTAssertNil(commands.find.error)
        XCTAssertEqual(commands.find.matches.count, 1)

        let search = commands.search
        try await runSearch(search, "x(", regex: true)
        XCTAssertEqual(search.error, AppLocalized("That pattern isn’t a valid regular expression."))
        XCTAssertTrue(search.results.isEmpty)
        try await runSearch(search, "x(", regex: false)
        XCTAssertNil(search.error)
        XCTAssertEqual(search.results.count, 1)
    }

    func testReplacePreviewShowsBeforeAndAfter() async throws {
        let (_, _, commands) = try await workspace(["a.ts": "😀 fetchNotes(fetchTask)\n", "b.ts": "x\n"], open: nil)
        let search = commands.search
        search.replacement = "load$1"
        try await runSearch(search, #"fetch(\w+)"#, regex: true)
        let plan = search.preview(replacement: "load$1")
        XCTAssertEqual(Set(plan.files.keys), ["a.ts"])
        let lines = search.previewLines(for: "a.ts", replacement: "load$1")
        XCTAssertEqual(lines.map(\.before), ["😀 fetchNotes(fetchTask)"])
        XCTAssertEqual(lines.map(\.after), ["😀 loadNotes(loadTask)"])
        XCTAssertEqual(lines.first?.afterRanges, [NSRange(location: 3, length: 9), NSRange(location: 13, length: 8)])
    }

    // MARK: Project replace

    func testReplaceSkipsFilesChangedSincePreview() async throws {
        let (model, view, commands) = try await workspace(["A.txt": "needle a\n", "B.txt": "needle b\n", "C.txt": "needle c\n",
                                                           "D.txt": "needle d\n"], open: "A.txt")
        let search = commands.search
        try await runSearch(search, "needle")
        XCTAssertEqual(search.results.map(\.path), ["A.txt", "B.txt", "C.txt", "D.txt"])
        let plan = search.preview(replacement: "pin")
        XCTAssertNotNil(plan.files["A.txt"]?.revision, "an open file is stamped with its revision")
        XCTAssertNotNil(plan.files["B.txt"]?.disk, "a closed file with its time and size")

        // After the preview: A is typed in, C rewritten on disk, D deleted.
        caret(view, line: 0, col: 8)
        view.insertText("!")
        try write("C.txt", "needle c, rewritten\n")
        try FileManager.default.removeItem(at: url("D.txt"))

        let report = try await search.apply(plan)
        XCTAssertEqual(report.replaced, ["B.txt"])
        XCTAssertEqual(report.skipped, ["A.txt", "C.txt", "D.txt"])
        // Each skipped file says why (Task 12): typed in and rewritten are changed, deleted is gone.
        XCTAssertEqual(report.skipped(.changed), ["A.txt", "C.txt"])
        XCTAssertEqual(report.skipped(.gone), ["D.txt"])
        XCTAssertEqual(CodeSearchPane.skippedSentence(.gone, paths: report.skipped(.gone)),
                       "Skipped 1 file deleted since the preview: D.txt")
        XCTAssertEqual(try disk("B.txt"), "pin b\n")
        XCTAssertEqual(try disk("C.txt"), "needle c, rewritten\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url("D.txt").path))
        XCTAssertEqual(try engineText(model), "needle a!\n")
        // A's undo stack is unchanged: one undo takes back the typing, not a replace.
        model.undo()
        XCTAssertEqual(try engineText(model), "needle a\n")
    }

    func testReplaceInOpenFileIsOneUndo() async throws {
        let (model, view, commands) = try await workspace(["a.txt": "needle 1\nneedle 2\n", "b.txt": "needle 3\n"], open: "a.txt")
        let search = commands.search
        try await runSearch(search, "needle")
        let plan = search.preview(replacement: "pin")
        // Only a.txt: b.txt's checkbox is off.
        let report = try await search.apply(plan.including(["a.txt"]))
        XCTAssertEqual(report, CodeReplaceReport(replaced: ["a.txt"], skipped: []))
        XCTAssertEqual(try engineText(model), "pin 1\npin 2\n")
        XCTAssertEqual(try disk("b.txt"), "needle 3\n", "an unchecked file is left alone")
        XCTAssertTrue(model.active?.dirty == true, "an open file changes as unsaved edits")
        XCTAssertEqual(view.displayedText(line: 1), "pin 2")
        // The tab took the new revision: typing works without a stale retry, and one undo restores the replace.
        model.undo()
        XCTAssertEqual(try engineText(model), "needle 1\nneedle 2\n")
        XCTAssertEqual(view.displayedText(line: 0), "needle 1")
    }

    // MARK: Fix round 1

    /// A read-only closed file (a line over 64 KiB) and a file deleted before Replace are skipped and listed; the batch
    /// never fails, and the open file still changes.
    func testReplaceSkipsReadOnlyAndVanishedClosedFiles() async throws {
        let long = "needle " + String(repeating: "x", count: 70_000) + "\n"
        let (model, _, commands) = try await workspace(["a.txt": "needle a\n", "b.txt": "needle b\n", "long.txt": long,
                                                        "gone.txt": "needle g\n"], open: "a.txt")
        let search = commands.search
        try await runSearch(search, "needle")
        XCTAssertEqual(search.results.map(\.path), ["a.txt", "b.txt", "gone.txt", "long.txt"])
        let plan = search.preview(replacement: "pin")
        try FileManager.default.removeItem(at: url("gone.txt"))
        let report = try await search.apply(plan)
        XCTAssertEqual(report.replaced, ["a.txt", "b.txt"])
        XCTAssertEqual(report.skipped, ["gone.txt", "long.txt"])
        // Not "changed since the preview" (Task 12): one is gone, the other can't be edited.
        XCTAssertEqual(report.skipped(.gone), ["gone.txt"])
        XCTAssertEqual(report.skipped(.readOnly), ["long.txt"])
        XCTAssertEqual(report.skipped(.changed), [])
        XCTAssertEqual(CodeSearchPane.skippedSentence(.readOnly, paths: ["src/long.txt"]),
                       "Skipped 1 file that can’t be edited: long.txt")
        XCTAssertEqual(try disk("b.txt"), "pin b\n")
        XCTAssertEqual(try disk("long.txt"), long, "the read-only file is untouched")
        XCTAssertEqual(try engineText(model), "pin a\n")
    }

    /// Replace right after typing the replacement (before the 150 ms refresh) uses what was just typed; after an edit in
    /// the editor, it replaces the match where it is now.
    func testReplaceOneUsesTheReplacementJustTypedAndTheLiveBuffer() async throws {
        let (model, view, commands) = try await workspace(["a.swift": "let fetchA = 1\nlet fetchB = 2"], open: "a.swift")
        commands.run(.replace)
        let find = commands.find
        find.regex = true
        find.query = #"fetch(\w)"#
        await find.refresh()
        XCTAssertEqual(find.matches.first?.replacement, "")
        find.replacement = "load$1"
        await find.replaceOne()
        XCTAssertEqual(try engineText(model), "let loadA = 1\nlet fetchB = 2")
        // The buffer moves on before the matches do: the next replace finds them again first.
        caret(view, line: 1, col: 0)
        view.insertText("x ")
        await find.replaceOne()
        XCTAssertEqual(try engineText(model), "let loadA = 1\nx let loadB = 2")
    }

    /// Preview and Replace use the query the results came from; while the shown query differs, Preview is off.
    func testPreviewUsesTheQueryTheResultsCameFrom() async throws {
        let (_, _, commands) = try await workspace(["a.txt": "needle other\n"], open: nil)
        let search = commands.search
        try await runSearch(search, "needle")
        XCTAssertTrue(search.canPreview(replacement: "pin"))
        search.query.pattern = "other"
        XCTAssertFalse(search.canPreview(replacement: "pin"), "the results are for another query")
        let plan = search.preview(replacement: "pin")
        XCTAssertEqual(plan.query.pattern, "needle")
        let report = try await search.apply(plan)
        XCTAssertEqual(report.replaced, ["a.txt"])
        XCTAssertEqual(try disk("a.txt"), "pin other\n")
    }

    /// A file whose modification time is at or after the search started (changed while it ran) gets no stamp, so
    /// Replace skips it.
    func testFileChangedDuringSearchIsSkipped() async throws {
        let (_, _, commands) = try await workspace(["a.txt": "needle a\n", "c.txt": "needle c\n"], open: nil)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url("c.txt").path)
        let search = commands.search
        try await runSearch(search, "needle")
        let plan = search.preview(replacement: "pin")
        XCTAssertNotNil(plan.files["a.txt"]?.disk)
        XCTAssertNil(plan.files["c.txt"]?.disk, "changed during the search")
        let report = try await search.apply(plan)
        XCTAssertEqual(report, CodeReplaceReport(replaced: ["a.txt"], skipped: ["c.txt"]))
        XCTAssertEqual(try disk("c.txt"), "needle c\n")
    }

    /// Capped results (10,000 matches) can be previewed but not replaced.
    func testTruncatedResultsCannotBeReplaced() async throws {
        let (_, _, commands) = try await workspace(["many.txt": String(repeating: "a ", count: 10_050)], open: nil)
        let search = commands.search
        try await runSearch(search, "a")
        let plan = search.preview(replacement: "b")
        XCTAssertTrue(plan.truncated)
        do {
            _ = try await search.apply(plan)
            XCTFail("a capped result set is never replaced")
        } catch {}
        XCTAssertFalse(try disk("many.txt").contains("b"))
    }

    /// A closed file that a tab opens while the closed-file replace runs takes the replaced buffer's revision.
    func testTabOpenedDuringReplaceTakesTheNewRevision() async throws {
        var spy: CodeSearchSpy!
        let (model, view, commands) = try await workspace(["a.txt": "x\n", "b.txt": "needle b\n"], open: "a.txt") { coordinator in
            spy = CodeSearchSpy(coordinator)
            return spy
        }
        defer { withExtendedLifetime(view) {} }
        let search = commands.search
        try await runSearch(search, "needle")
        spy.beforeReplace = { await model.open("b.txt") }
        let report = try await search.apply(search.preview(replacement: "pin"))
        XCTAssertEqual(report.replaced, ["b.txt"])
        XCTAssertEqual(model.active?.path, "b.txt")
        XCTAssertEqual(try engineText(model), "pin b\n")
        let info = try XCTUnwrap(model.session?.info(buffer: XCTUnwrap(model.active?.buffer)))
        XCTAssertEqual(model.active?.revision, info.revision, "the tab is at the buffer's revision")
        XCTAssertTrue(model.active?.dirty == true)
        XCTAssertEqual(view.displayedText(line: 0), "pin b")
        // Typing goes straight in at that revision.
        caret(view, line: 0, col: 0)
        view.insertText("!")
        XCTAssertEqual(try engineText(model), "!pin b\n")
    }

    /// A clean tab whose file changed on disk is read again before the search, so the preview and the replace use the
    /// same text.
    func testProjectSearchReloadsACleanTabChangedOnDisk() async throws {
        let (model, _, commands) = try await workspace(["a.txt": "needle old\n"], open: "a.txt")
        try write("a.txt", "needle new, longer\n")
        let search = commands.search
        try await runSearch(search, "needle")
        XCTAssertEqual(try engineText(model), "needle new, longer\n", "the tab was read again")
        XCTAssertEqual(search.results.first?.matches.first?.preview, "needle new, longer")
        let report = try await search.apply(search.preview(replacement: "pin"))
        XCTAssertEqual(report.replaced, ["a.txt"])
        XCTAssertEqual(try engineText(model), "pin new, longer\n")
    }

    /// A flush that fails shows the save-failed notice on its tab, and the search still runs on the files on disk.
    func testFailedFlushShowsNoticeAndSearchesDisk() async throws {
        let (model, view, commands) = try await workspace(["dir/a.txt": "needle disk\n"], open: "dir/a.txt")
        caret(view, line: 0, col: 0)
        view.insertText("needle typed ")
        let dir = url("dir").path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir) }
        let search = commands.search
        try await runSearch(search, "needle")
        guard case .saveFailed? = model.active?.notice else { return XCTFail("the save-failed notice shows") }
        XCTAssertEqual(search.results.first?.matches.map(\.preview), ["needle disk"], "the search read the file on disk")
        XCTAssertNil(search.preview(replacement: "pin").files["dir/a.txt"]?.revision, "an unsaved tab is never replaced")
    }

    // MARK: Fix round 2

    /// A file modified within 2 s before the search started (a coarse clock may round a write during it down) gets no
    /// stamp.
    func testFileChangedJustBeforeSearchIsSkipped() async throws {
        let (_, _, commands) = try await workspace(["a.txt": "needle a\n", "c.txt": "needle c\n"], open: nil)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-1)], ofItemAtPath: url("c.txt").path)
        let search = commands.search
        try await runSearch(search, "needle")
        let plan = search.preview(replacement: "pin")
        XCTAssertNotNil(plan.files["a.txt"]?.disk)
        XCTAssertNil(plan.files["c.txt"]?.disk)
        let report = try await search.apply(plan)
        XCTAssertEqual(report, CodeReplaceReport(replaced: ["a.txt"], skipped: ["c.txt"]))
    }

    /// A closed file that a tab opens and edits while the closed-file replace runs is skipped (its unsaved edits stay).
    func testFileOpenedAndEditedDuringReplaceIsSkipped() async throws {
        var spy: CodeSearchSpy!
        let (model, view, commands) = try await workspace(["a.txt": "x\n", "b.txt": "needle b\n", "c.txt": "needle c\n"],
                                                          open: "a.txt") { coordinator in
            spy = CodeSearchSpy(coordinator)
            return spy
        }
        let search = commands.search
        try await runSearch(search, "needle")
        spy.beforeReplace = {
            await model.open("b.txt")
            view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 0, col: 0), to: CodeTextPosition(line: 0, col: 0))
            view.insertText("typed ")
        }
        let report = try await search.apply(search.preview(replacement: "pin"))
        XCTAssertEqual(report, CodeReplaceReport(replaced: ["c.txt"], skipped: ["b.txt"]))
        XCTAssertEqual(try engineText(model), "typed needle b\n", "the edits in the tab stay, unreplaced")
        XCTAssertEqual(try disk("c.txt"), "pin c\n")
    }

    /// While the replace runs, Cancel and closing Search are refused; it finishes and its report shows.
    func testReplaceCannotBeCancelledAndAlwaysReports() async throws {
        var spy: CodeSearchSpy!
        let (_, _, commands) = try await workspace(["b.txt": "needle b\n"], open: nil) { coordinator in
            spy = CodeSearchSpy(coordinator)
            return spy
        }
        let search = commands.search
        search.show()
        try await runSearch(search, "needle")
        search.replacement = "pin"
        search.openPreview()
        let gate = Task<Void, Never> { while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) } }
        spy.gate = gate
        let applying = Task { await search.applyPreview() }
        try await waitUntil { search.applying }
        search.cancelPreview()
        search.hide()
        XCTAssertNotNil(search.plan, "nothing closes the preview while it replaces")
        XCTAssertTrue(search.shown)
        gate.cancel()
        await applying.value
        XCTAssertFalse(search.applying)
        XCTAssertNil(search.plan)
        XCTAssertEqual(search.report, CodeReplaceReport(replaced: ["b.txt"], skipped: []))
        XCTAssertEqual(try disk("b.txt"), "pin b\n")
    }

    private static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let found = view as? T { return found }
        for sub in view.subviews { if let found = find(type, in: sub) { return found } }
        return nil
    }
}

/// The real coordinator, counting searches started, finished and cancelled; a search for `held` waits until `release`.
private final class CodeSearchSpy: CodeSearchBackend, @unchecked Sendable {
    let base: CodeCoordinator
    let held: String
    private let lock = NSLock()
    private var startedCount = 0
    private var finishedCount = 0
    private var cancelCount = 0
    private var released = false
    var started: Int { lock.withLock { startedCount } }
    var finished: Int { lock.withLock { finishedCount } }
    var cancels: Int { lock.withLock { cancelCount } }
    /// Runs on the main actor before the closed files go to the engine (a tab opened meanwhile).
    nonisolated(unsafe) var beforeReplace: (@MainActor () async -> Void)?
    /// When set, the closed-file step waits for it.
    nonisolated(unsafe) var gate: Task<Void, Never>?
    /// When set, a last page adds this many skipped files (the engine counts only a link met at the moment of a read).
    nonisolated(unsafe) var skipped: Int?

    init(_ base: CodeCoordinator, holding held: String = "") {
        self.base = base
        self.held = held
    }

    func release() { lock.withLock { released = true } }

    func search(_ query: CodeQuery, replacement: String?, in id: CodeProjectID) async -> AsyncThrowingStream<CodeSearchPage, Error> {
        lock.withLock { startedCount += 1 }
        if query.pattern == held {
            // Not cancellable: the page must still arrive after the newer query, as a slow search's would.
            while !lock.withLock({ released }) { try? await Task.sleep(for: .milliseconds(20)) }
        }
        let pages = await base.search(query, replacement: replacement, in: id)
        let (stream, continuation) = AsyncThrowingStream<CodeSearchPage, Error>.makeStream()
        Task {
            do { for try await page in pages { continuation.yield(page) } } catch {}
            if let skipped = self.skipped { continuation.yield(CodeSearchPage(matches: [], truncated: false, skipped: skipped)) }
            self.lock.withLock { self.finishedCount += 1 }
            continuation.finish()
        }
        return stream
    }

    func cancelSearch(_ id: CodeProjectID) async {
        lock.withLock { cancelCount += 1 }
        await base.cancelSearch(id)
    }

    func diskStamps(_ paths: [String], in id: CodeProjectID) async -> [String: CodeDiskStamp] {
        await base.diskStamps(paths, in: id)
    }

    func replaceAll(_ query: CodeQuery, with replacement: String, files: [String: CodeDiskStamp],
                    in id: CodeProjectID, openNow: @escaping @Sendable (String) async -> CodeOpenFile?) async throws -> CodeReplaceReport {
        if let beforeReplace { await beforeReplace() }
        if let gate { await gate.value }
        return try await base.replaceAll(query, with: replacement, files: files, in: id, openNow: openNow)
    }
}
