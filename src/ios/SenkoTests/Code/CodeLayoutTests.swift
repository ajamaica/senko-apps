import XCTest
import SwiftUI
@testable import Senko

/// The workspace's layouts (Phase 2 Task 11): phone tabs or three panes from `CodeLayout` (pinned by
/// src/shared/code/ui/layout-cases.json, which Android's CodeLayoutTest reads too), folds kept clear of controls, the
/// Duo's side rail, and the state that survives a fold, a layout flip or a process restart. Android twins:
/// test code/CodeLayoutTest.kt and androidTest code/CodeWideLayoutTest.kt.
@MainActor
final class CodeLayoutTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeLayoutTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    /// Hosted unit tests don't start XCUITest's accessibility automation; without it SwiftUI exposes no accessibility
    /// nodes to find controls by id (as SlidesHosting does; a private API, tests only).
    private func exposeAccessibility() {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        guard let handle = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL),
              let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") else { return }
        let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
        let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
        let previous = enabled()
        enable(1)
        addTeardownBlock { enable(previous); dlclose(handle) }
    }

    // MARK: Fixtures

    private struct Case {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let idiom: UIUserInterfaceIdiom
        let accessibility: Bool
        let fold: CodeFold?
        let posture: String?
        let filesOpen: Bool
        let files: CGFloat?
        let senko: CGFloat?
        let expect: [String: Any]
    }

    private func cases() throws -> [Case] {
        // src/ios/SenkoTests/Code/this file → src/shared/code/ui/layout-cases.json.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/code/ui/layout-cases.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let rows = try XCTUnwrap(json["cases"] as? [[String: Any]])
        return rows.map { row in
            let fold = (row["fold"] as? [String: Any]).map { f in
                CodeFold(rect: CGRect(x: f["left"] as! Double, y: f["top"] as! Double,
                                      width: (f["right"] as! Double) - (f["left"] as! Double),
                                      height: (f["bottom"] as! Double) - (f["top"] as! Double)),
                         vertical: f["vertical"] as! Bool, halfOpened: f["halfOpened"] as! Bool)
            }
            return Case(name: row["name"] as! String, width: row["width"] as! Double, height: row["height"] as! Double,
                        idiom: row["idiom"] as? String == "pad" ? .pad : .phone, accessibility: row["accessibility"] as! Bool,
                        fold: fold, posture: row["posture"] as? String, filesOpen: row["filesOpen"] as? Bool ?? true,
                        files: (row["filesWidth"] as? Double).map { CGFloat($0) }, senko: (row["senkoWidth"] as? Double).map { CGFloat($0) },
                        expect: row["expect"] as! [String: Any])
        }
    }

    private func project(_ files: [String: String], name: String = "demo") async throws -> (CodeCoordinator, CodeRecent) {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: name)
        for (rel, text) in files { try write(rel, text, project: name) }
        return (coordinator, recent)
    }

    private func write(_ rel: String, _ text: String, project: String = "demo") throws {
        let url = store.library.appendingPathComponent(project).appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func disk(_ rel: String) throws -> String {
        try String(contentsOf: store.library.appendingPathComponent("demo").appendingPathComponent(rel), encoding: .utf8)
    }

    /// The workspace screen in a window of `size` (nil: the scene's own size, the folded Duo here).
    private func hosted(_ model: CodeWorkspaceModel, size: CGSize? = nil, typeSize: DynamicTypeSize = .large) throws -> UIWindow {
        exposeAccessibility()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        if let size { window.frame = CGRect(origin: .zero, size: size) }
        window.rootViewController = UIHostingController(rootView: CodeWorkspaceView(model: model).environment(\.dynamicTypeSize, typeSize))
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in
            window.isHidden = true
            await model.close()
        }
        return window
    }

    private func waitUntil(timeout: Double = 10, _ message: @autoclosure () -> String = "", _ condition: () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(condition(), message(), file: file, line: line)
    }

    private static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews { if let found = find(type, in: sub) { return found } }
        return nil
    }

    /// Accessibility elements under `root` with their identifiers (SwiftUI's own elements included).
    private static func elements(_ root: NSObject) -> [(id: String, frame: CGRect, object: NSObject)] {
        var out: [(String, CGRect, NSObject)] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.responds(to: Selector(("accessibilityIdentifier"))),
               let id = object.value(forKey: "accessibilityIdentifier") as? String, !id.isEmpty {
                out.append((id, object.accessibilityFrame, object))
            }
            if let view = object as? UIView { view.subviews.forEach { walk($0, depth + 1) } }
            for child in object.accessibilityElements ?? [] { if let child = child as? NSObject { walk(child, depth + 1) } }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for index in 0..<count { if let child = object.accessibilityElement(at: index) as? NSObject { walk(child, depth + 1) } }
            }
        }
        walk(root, 0)
        return out
    }

    // MARK: Tests

    func testLayoutMatchesSharedCases() throws {
        let all = try cases()
        XCTAssertGreaterThanOrEqual(all.count, 30)
        for row in all {
            if row.posture == "partiallyOpen" {
                XCTAssertEqual(CodeLayout.fold(posture: .partiallyOpen, size: CGSize(width: row.width, height: row.height)), row.fold,
                               "\(row.name): the fold iOS derives from the hinge posture")
            }
            let mode = CodeLayout.mode(width: row.width, height: row.height, idiom: row.idiom, accessibility: row.accessibility,
                                       fold: row.fold)
            XCTAssertEqual(mode.rawValue, row.expect["mode"] as? String, row.name)
            guard mode == .wide else { continue }
            let columns = CodeLayout.columns(width: row.width, filesOpen: row.filesOpen, files: row.files, senko: row.senko, fold: row.fold)
            XCTAssertEqual(columns.files, row.expect["files"] as? Double, "\(row.name): files")
            XCTAssertEqual(columns.editor, row.expect["editor"] as? Double, "\(row.name): editor")
            XCTAssertEqual(columns.senko, row.expect["senko"] as? Double, "\(row.name): senko")
            if row.fold == nil {
                XCTAssertGreaterThanOrEqual(columns.editor, CodeLayout.editorMin, "\(row.name): the editor keeps its room")
            }
            // The columns and their gaps fill the window.
            let used = columns.files + columns.filesGap + columns.editor + (columns.senko > 0 ? columns.senkoGap + columns.senko : 0)
            XCTAssertEqual(used, row.width, "\(row.name): the panes fill the width")
        }
        // The default Files width when unfolded, the 200 to 360 range, and Senko at max(320, width / 3).
        XCTAssertEqual(CodeLayout.columns(width: 1600, filesOpen: true).files, 260)
        XCTAssertEqual(CodeLayout.columns(width: 1600, filesOpen: true).senko, 533)
        XCTAssertEqual(CodeLayout.columns(width: 1600, filesOpen: true, files: 120).files, 200)
        XCTAssertEqual(CodeLayout.columns(width: 1600, filesOpen: true, files: 900).files, 360)
    }

    /// The panes beside the mode column (iOS): Files, the editor and Senko in what it leaves of the window. Files hidden is
    /// nothing at all, and the give-way order is `columns`' own.
    func testStudioColumnsCases() {
        XCTAssertEqual(CodeLayout.modeColumn, 60)
        let rows: [(width: CGFloat, filesOpen: Bool, files: CGFloat, editor: CGFloat, senko: CGFloat)] = [
            (1134, true, 260, 494, 378), (891, true, 209, 360, 320), (609, true, 248, 360, 0), (891, false, 0, 570, 320),
            (609, false, 0, 609, 0), (807, true, 260, 546, 0), (807, false, 0, 486, 320),
        ]
        for row in rows {
            let columns = CodeLayout.studioColumns(width: row.width, filesOpen: row.filesOpen)
            let name = "\(row.width), Files \(row.filesOpen ? "open" : "hidden")"
            XCTAssertEqual(columns.files, row.files, "\(name): files")
            XCTAssertEqual(columns.editor, row.editor, "\(name): editor")
            XCTAssertEqual(columns.senko, row.senko, "\(name): senko")
            XCTAssertEqual(columns.filesGap, row.filesOpen ? CodeLayout.divider : 0, "\(name): no divider for a hidden pane")
            XCTAssertEqual(columns.files + columns.filesGap + columns.editor + (columns.senko > 0 ? columns.senkoGap + columns.senko : 0),
                           row.width, "\(name): the panes fill the width")
        }
        // Saved widths are kept while there is room.
        let saved = CodeLayout.studioColumns(width: 1300, filesOpen: true, files: 300, senko: 400)
        XCTAssertEqual([saved.files, saved.editor, saved.senko], [300, 598, 400])

        // A book fold: Files ends at it, and what follows starts after it.
        let fold = CodeFold(rect: CGRect(x: 567, y: 0, width: 0, height: 834), vertical: true, halfOpened: true)
        let book = CodeLayout.studioColumns(width: 1134, filesOpen: true, fold: fold)
        XCTAssertEqual([book.files, book.editor, book.senko], [567, 566, 0], "Senko does not fit beside a 360 editor there")
        XCTAssertFalse(book.filesDrags, "the divider at the fold doesn't drag")
        let hidden = CodeLayout.studioColumns(width: 1134, filesOpen: false, fold: fold)
        XCTAssertEqual([hidden.files, hidden.editor, hidden.senko], [0, 567, 566], "the editor ends at the fold, Senko has the other page")
        XCTAssertFalse(hidden.senkoDrags)
    }

    func testNoControlSitsOnTheHinge() throws {
        let folded = try cases().filter { $0.fold != nil }
        XCTAssertGreaterThanOrEqual(folded.count, 6, "Fold and Duo cases, book and tabletop")
        for row in folded {
            let fold = try XCTUnwrap(row.fold)
            let mode = CodeLayout.mode(width: row.width, height: row.height, idiom: row.idiom, accessibility: row.accessibility, fold: fold)
            let columns = CodeLayout.columns(width: row.width, filesOpen: row.filesOpen, files: row.files, senko: row.senko, fold: fold)
            // A fold with no width (a flexible display) is still a line no control may sit across.
            let hinge = fold.rect
            let controls = CodeLayout.controls(mode: mode, columns: columns, width: row.width, height: row.height, fold: fold)
            XCTAssertFalse(controls.isEmpty)
            for control in controls {
                let across = fold.vertical ? control.minX < hinge.maxX && control.maxX > hinge.minX
                    : control.minY < hinge.maxY && control.maxY > hinge.minY
                XCTAssertFalse(across, "\(row.name): \(control) sits on the fold \(hinge)")
            }
            if fold.isBook, mode == .wide {
                XCTAssertFalse(row.filesOpen ? columns.filesDrags : columns.senkoDrags, "\(row.name): the divider at the fold doesn't drag")
            }
            if fold.isTabletop { XCTAssertEqual(mode, .phone, "\(row.name): tabletop keeps the phone tabs") }
        }
    }

    /// Plan review focus 3: type in tab 2 of 3 beside Senko with a composition open, fold before autosave fires. The tabs, the
    /// active tab, the caret, the composition and the keyboard stay, so Senko's panel, which would cover them, closes; the
    /// half-converted text never reaches the engine or the disk; the typed text is on disk after the flush.
    func testFoldMidTypingKeepsTextTabsAndCursor() async throws {
        let (coordinator, recent) = try await project(["a.swift": "let a = 1\n", "b.swift": "let b = 2\n", "c.swift": "let c = 3\n"])
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: .seconds(60))
        // Unfolded: the wide panes.
        let window = try hosted(model, size: CGSize(width: 951, height: 669))
        try await waitUntil { !model.loading }
        await model.open("a.swift")
        await model.open("b.swift")
        await model.open("c.swift")
        let second = try XCTUnwrap(model.tabs.first { $0.path == "b.swift" })
        model.activate(second.id)
        try await waitUntil { model.layout == .wide }
        // A project opens on Senko: show the editor, with Senko beside it.
        model.choose(.code)
        model.panes.filesHidden = true
        model.senkoOpen = true
        try await waitUntil("Senko has a column") {
            Self.find(CodeTextView.self, in: window) != nil && Self.elements(window).contains { $0.id == "code.senko.panel" }
                && !model.senkoCoversStage
        }
        let wideText = try XCTUnwrap(Self.find(CodeTextView.self, in: window))
        XCTAssertTrue(wideText.becomeFirstResponder())
        wideText.selectedTextRange = wideText.textRange(from: CodeTextPosition(line: 0, col: 9), to: CodeTextPosition(line: 0, col: 9))
        wideText.insertText(" + 1")
        wideText.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(try disk("b.swift"), "let b = 2\n", "autosave hasn't fired")

        // Fold: the folded Duo's outer display.
        window.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        try await waitUntil { model.layout == .phone }
        XCTAssertEqual(model.tabs.map(\.path), ["a.swift", "b.swift", "c.swift"])
        XCTAssertEqual(model.active?.path, "b.swift")
        XCTAssertEqual(model.active?.selections, [CodeSel(caret: CodePos(line: 0, col: 13))], "the caret stays after the typed text")
        let session = try XCTUnwrap(model.session)
        let buffer = try XCTUnwrap(model.active?.buffer)
        let line = try XCTUnwrap(session.lines(buffer: buffer, first: 0, count: 1).lines.first?.text)
        XCTAssertEqual(line, "let b = 2 + 1", "the composition never reached the engine")

        // The phone shows the same editor, still being typed in; the flush puts the typed text on disk, and the state is saved.
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(model.senkoOpen, "Senko isn't over what is being typed in")
        XCTAssertTrue(Self.find(CodeTextView.self, in: window) === wideText)
        XCTAssertTrue(wideText.isFirstResponder, "the keyboard stays")
        XCTAssertEqual(wideText.markedTextRange.flatMap { wideText.text(in: $0) }, "にほ", "the composition goes on")
        await model.scenePhaseChanged(.background)
        XCTAssertEqual(try disk("b.swift"), "let b = 2 + 1\n")
        let saved = store.state(for: recent.id)
        XCTAssertEqual(saved.tabs.map(\.path), ["a.swift", "b.swift", "c.swift"])
        XCTAssertEqual(saved.activeTab, 1)
        XCTAssertEqual(saved.tabs[1].selections, [CodeSel(caret: CodePos(line: 0, col: 13))])
        XCTAssertEqual(saved.phoneTab, "code")
    }

    func testProcessRestartRestoresState() async throws {
        let (coordinator, recent) = try await project(["a.swift": (1...200).map { "line \($0)" }.joined(separator: "\n"),
                                                       "b.swift": "b\n", "src/c.swift": "c\n"])
        // A state written by an earlier run: three tabs (c.swift's file is gone now), cursors, a scroll line, recency,
        // pane widths, the Git tab.
        let caret = CodeSel(anchor: CodePos(line: 120, col: 2), head: CodePos(line: 120, col: 5))
        try store.saveState(CodeProjectState(
            tabs: [CodeTabState(path: "a.swift", selections: [caret], scrollLine: 110, lastUsed: 40),
                   CodeTabState(path: "gone.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 0))], scrollLine: 0, lastUsed: 41),
                   CodeTabState(path: "b.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 1))], scrollLine: 0, lastUsed: 12)],
            activeTab: 0, expandedFolders: ["src"], paneWidths: ["files": 300, "senko": 400], recentFiles: ["a.swift"],
            phoneTab: "git", filesHidden: true), for: recent.id)

        // A new process: a new coordinator over the same store.
        await coordinator.closeAll()
        let restarted = CodeCoordinator(store: store)
        addTeardownBlock { await restarted.closeAll() }
        let model = CodeWorkspaceModel(project: recent, coordinator: restarted, stateDelay: .milliseconds(50))
        addTeardownBlock { await model.close() }
        await model.load()
        XCTAssertEqual(model.tabs.map(\.path), ["a.swift", "b.swift"], "the tab whose file is gone is dropped")
        XCTAssertEqual(model.droppedAtRestore, ["gone.swift"], "with a notice")
        XCTAssertEqual(model.active?.path, "a.swift")
        XCTAssertEqual(model.active?.selections, [caret])
        XCTAssertEqual(model.active?.scrollLine, 110)
        XCTAssertEqual(model.tabs.first { $0.path == "b.swift" }?.selections, [CodeSel(caret: CodePos(line: 0, col: 1))])
        XCTAssertEqual(model.panes, CodePanes(files: 300, senko: 400, filesHidden: true))
        XCTAssertEqual(model.phoneTab, .git)
        XCTAssertFalse(model.senkoOpen)
        XCTAssertEqual(model.tree.expanded, ["src"])
        let a = try XCTUnwrap(model.tabs.first { $0.path == "a.swift" })
        let b = try XCTUnwrap(model.tabs.first { $0.path == "b.swift" })
        XCTAssertGreaterThan(a.lastUsed, b.lastUsed, "recency comes back, so the tab limit closes the right tab")

        // Changes are saved on their own (debounced), and a further restart has them.
        model.dismissRestoreNotice()
        model.panes.files = 320
        model.choose(.files)
        model.activate(b.id)
        try await waitUntil { self.store.state(for: recent.id).phoneTab == "files" }
        await model.close()
        let saved = store.state(for: recent.id)
        XCTAssertEqual(saved.tabs.map(\.path), ["a.swift", "b.swift"])
        XCTAssertEqual(saved.activeTab, 1)
        XCTAssertEqual(saved.paneWidths["files"], 320)
        XCTAssertEqual(saved.tabs.first { $0.path == "a.swift" }?.scrollLine, 110)
        XCTAssertGreaterThan(saved.tabs[1].lastUsed ?? 0, saved.tabs[0].lastUsed ?? 0)
    }

    /// A load that never finished never overwrites the saved state with an empty one.
    func testUnfinishedLoadNeverOverwritesState() async throws {
        let (coordinator, recent) = try await project(["a.swift": "a\n"])
        let state = CodeProjectState(tabs: [CodeTabState(path: "a.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 0))], scrollLine: 0)],
                                     activeTab: 0, phoneTab: "code")
        try store.saveState(state, for: recent.id)
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, stateDelay: .milliseconds(10))
        model.choose(.files)
        await model.scenePhaseChanged(.background)
        await model.close()
        await model.load()
        XCTAssertEqual(store.state(for: recent.id), state)
    }

    func testGitHeadNamesTheBranch() async throws {
        XCTAssertEqual(CodeStore.branch(head: "ref: refs/heads/main\n"), "main")
        XCTAssertEqual(CodeStore.branch(head: "ref: refs/heads/feat/x"), "feat/x")
        XCTAssertEqual(CodeStore.branch(head: "1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b\n"), "1a2b3c4")
        XCTAssertNil(CodeStore.branch(head: "garbage"))
        // The open project's branch, read from .git/HEAD; the workspace shows it.
        let (coordinator, recent) = try await project(["a.swift": "a\n", ".git/HEAD": "ref: refs/heads/tidepool\n"])
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        addTeardownBlock { await model.close() }
        await model.load()
        XCTAssertEqual(model.gitBranch, "tidepool")
    }

    /// Review fix P1: a debounced write and a background flush in flight together land in order (the newest last), and
    /// a write that failed is retried by the next flush.
    func testStateSaverWritesNewestLastAndRetriesAFailedWrite() async throws {
        let source = SaverSource()
        let writer = SaverWriter()
        let saver = CodeStateSaver(delay: .seconds(60), snapshot: { CodeProjectState(phoneTab: source.tab) }) { state in
            try await writer.write(state)
        }
        saver.start(saved: CodeProjectState(phoneTab: "a"))
        writer.hold = "b"
        source.tab = "b"
        let first = Task { await saver.flush() }
        try await waitUntil { writer.held != nil }
        source.tab = "c"
        let second = Task { await saver.flush() }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(writer.written, [], "the second flush waits for the first write")
        writer.held?.resume()
        await first.value
        await second.value
        XCTAssertEqual(writer.written, ["b", "c"], "the newest state lands last")

        writer.failNext = true
        source.tab = "d"
        await saver.flush()
        XCTAssertEqual(writer.written, ["b", "c"])
        await saver.flush()
        XCTAssertEqual(writer.written, ["b", "c", "d"], "the failed write is retried")
    }

    /// Review fix P2: a background flush while `load()` is suspended after the coordinator open (tabs half restored,
    /// state not yet watched) leaves the saved state alone.
    func testBackgroundFlushDuringLoadLeavesSavedStateAlone() async throws {
        let (coordinator, recent) = try await project(["a.swift": "a\n", "b.swift": "b\n"])
        let state = CodeProjectState(tabs: [CodeTabState(path: "a.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 1))], scrollLine: 0),
                                            CodeTabState(path: "b.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 0))], scrollLine: 0)],
                                     activeTab: 1, phoneTab: "code")
        try store.saveState(state, for: recent.id)
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, stateDelay: .milliseconds(10))
        addTeardownBlock { await model.close() }
        var paused = false
        model.loadPausedForTests = {
            paused = true
            await model.scenePhaseChanged(.background)
        }
        await model.load()
        XCTAssertTrue(paused, "load paused after the coordinator open")
        XCTAssertEqual(store.state(for: recent.id), state, "the background flush mid-load wrote nothing")
        XCTAssertEqual(model.tabs.map(\.path), ["a.swift", "b.swift"])
        XCTAssertEqual(model.active?.path, "b.swift")
    }

    /// Review fix P5: sizes the Duo reports while the app is away (its switcher snapshot at the inner display's 951 × 669)
    /// never reach the layout; a real change while away applies once the app is back and nothing newer came.
    func testLayoutIgnoresSizesWhileInactive() {
        var gate = CodeWindowSizeGate()
        let folded = CGSize(width: 466, height: 678), snapshot = CGSize(width: 951, height: 669)
        XCTAssertTrue(gate.observe(folded, active: true))
        XCTAssertEqual(gate.applied, folded)
        XCTAssertFalse(gate.observe(snapshot, active: false))
        XCTAssertFalse(gate.observe(folded, active: false))
        XCTAssertEqual(gate.applied, folded, "the background pass never applied")
        gate.becameActive()
        XCTAssertFalse(gate.settle(), "back with the same size: nothing to apply")
        XCTAssertEqual(gate.applied, folded)
        // Away, the background snapshot, then the real change: it applies after the return.
        XCTAssertFalse(gate.observe(snapshot, active: false))
        let unfolded = CGSize(width: 669, height: 951)
        XCTAssertFalse(gate.observe(unfolded, active: false))
        gate.becameActive()
        XCTAssertTrue(gate.settle())
        XCTAssertEqual(gate.applied, unfolded)
        // A size delivered while active applies at once, and settle then leaves it alone.
        gate.becameActive()
        XCTAssertTrue(gate.observe(folded, active: true))
        XCTAssertFalse(gate.settle())
        XCTAssertEqual(gate.applied, folded)
    }

    /// Review fix P3: a divider drag's width: toward the end widens Files, toward the start widens Senko, right-to-left
    /// mirrors both, and the result stays in range.
    func testDividerDragWidth() {
        let files = CodeLayout.filesMin...CodeLayout.filesMax
        XCTAssertEqual(CodePaneDivider.width(start: 260, translation: 40, grows: .towardEnd, rightToLeft: false, range: files), 300)
        XCTAssertEqual(CodePaneDivider.width(start: 260, translation: 40, grows: .towardEnd, rightToLeft: true, range: files), 220)
        XCTAssertEqual(CodePaneDivider.width(start: 260, translation: -200, grows: .towardEnd, rightToLeft: false, range: files), 200)
        XCTAssertEqual(CodePaneDivider.width(start: 260, translation: 400, grows: .towardEnd, rightToLeft: false, range: files), 360)
        let senko: ClosedRange<CGFloat> = 320...600
        XCTAssertEqual(CodePaneDivider.width(start: 400, translation: -50, grows: .towardStart, rightToLeft: false, range: senko), 450)
        XCTAssertEqual(CodePaneDivider.width(start: 400, translation: -50, grows: .towardStart, rightToLeft: true, range: senko), 350)
        XCTAssertEqual(CodePaneDivider.width(start: 400, translation: 200, grows: .towardStart, rightToLeft: false, range: senko), 320)
    }

    /// The unfolded Duo turned sideways (951 × 669) left an empty band under every wide pane: the workspace kept SwiftUI's
    /// keyboard room for a keyboard frame that was only the hardware keyboard's bar. The panes keep up only for a real
    /// software keyboard over them; a bar, a hidden or hiding keyboard and none at all leave them at the bottom.
    func testKeyboardRoomOnlyForASoftwareKeyboard() {
        let content = CGRect(x: 0, y: 0, width: 951, height: 649)  // above a 20 pt home indicator
        XCTAssertEqual(CodeLayout.keyboardInset(keyboard: nil, container: content), 0, "no keyboard")
        XCTAssertEqual(CodeLayout.keyboardInset(keyboard: CGRect(x: 0, y: 600, width: 951, height: 69), container: content), 0,
                       "a hardware keyboard's bar, reported as a full-width keyboard frame")
        XCTAssertEqual(CodeLayout.keyboardInset(keyboard: CGRect(x: 0, y: 669, width: 951, height: 320), container: content), 0,
                       "a keyboard below the window (hiding)")
        XCTAssertEqual(CodeLayout.keyboardInset(keyboard: .zero, container: content), 0, "a floating keyboard reports none")
        XCTAssertEqual(CodeLayout.keyboardInset(keyboard: CGRect(x: 0, y: 349, width: 951, height: 320), container: content), 300,
                       "a software keyboard: its overlap with the content, the home indicator's room not counted twice")
        XCTAssertEqual(CodeLayout.keyboardInset(keyboard: CGRect(x: 0, y: 0, width: 951, height: 669), container: content), 649,
                       "never more than the content")
    }

    /// A keyboard takes room only while it is docked at the screen's bottom. Where the window ends says nothing: an iPad's can
    /// hang below the screen (Stage Manager) or end well above it.
    func testOnlyADockedKeyboardCounts() {
        let screen = CGRect(x: 0, y: 0, width: 1194, height: 834)
        func docked(_ y: CGFloat, _ height: CGFloat, screen: CGRect = screen) -> Bool {
            CodeLayout.isSoftwareKeyboard(CGRect(x: 0, y: y, width: screen.width, height: height), screen: screen)
        }
        XCTAssertTrue(docked(434, 400))
        XCTAssertTrue(docked(433.5, 400), "but for rounding")
        XCTAssertFalse(docked(765, 69), "a hardware keyboard's bar")
        XCTAssertFalse(docked(834, 400), "hidden, below the screen")
        XCTAssertFalse(docked(300, 400), "undocked")
        XCTAssertFalse(CodeLayout.isSoftwareKeyboard(.zero, screen: screen), "floating")
        XCTAssertFalse(docked(378, 300, screen: CGRect(x: 0, y: 0, width: 669, height: 951)), "the folded Duo's, once it is open")
    }

    /// Review fix I2: in book posture on the unfolded Duo (fold down the middle), no control's real frame crosses the
    /// fold: the bar's title and actions, the restore notice, the panes' buttons and dividers.
    func testBookPostureKeepsRealControlsOffTheFold() async throws {
        UserDefaults.standard.set("partiallyOpen", forKey: "debug.hingePosture")
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: "debug.hingePosture") }
        let (coordinator, recent) = try await project(["a.swift": "a\n"])
        try store.saveState(CodeProjectState(tabs: [CodeTabState(path: "a.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 0))], scrollLine: 0),
                                                    CodeTabState(path: "gone.swift", selections: [CodeSel(caret: CodePos(line: 0, col: 0))], scrollLine: 0)],
                                             activeTab: 0, phoneTab: "code"), for: recent.id)
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        let size = CGSize(width: 669, height: 951)
        // The unfolded Duo's portrait display. A smaller screen (the folded Duo, which CI runs) gives the window its own
        // insets and side rail, so the panes can't meet a fold down the window's middle there.
        let screen = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first).bounds
        try XCTSkipIf(screen.width < size.width || screen.height < size.height,
                      "needs a display that holds the 669×951 unfolded window; this one is \(screen.size)")
        let window = try hosted(model, size: size)
        try await waitUntil { !model.loading && model.layout == .wide }
        let fold = try XCTUnwrap(CodeLayout.fold(posture: .partiallyOpen, size: size))
        let needed: Set<String> = ["code.workspace.title", "code.workspace.close", "code.workspace.ask", "code.workspace.restoreNotice",
                                   "code.workspace.quickOpen", "code.tab.files", "code.tab.code", "code.files.search"]
        let end = Date().addingTimeInterval(10)
        while !Set(Self.elements(window).map(\.id)).isSuperset(of: needed), Date() < end { try await Task.sleep(for: .milliseconds(100)) }
        let found = Self.elements(window).filter { $0.id.hasPrefix("code.") && $0.frame.width > 0 }
        XCTAssertTrue(Set(found.map(\.id)).isSuperset(of: needed), "missing \(needed.subtracting(found.map(\.id)))")
        let line = window.convert(fold.rect, to: nil).minX
        // Rows that scroll sideways (the Files tool row, the tab strip, the keyboard bar) report their content's frames, and
        // the part past their pane's edge is clipped, never on screen: they are judged by their row.
        let scrolled = ["code.files.search", "code.files.newFile", "code.files.newFolder", "code.tabs.tab.", "code.keys."]
        for element in found where element.id != "code.workspace" && !scrolled.contains(where: { element.id.hasPrefix($0) }) {
            XCTAssertFalse(element.frame.minX < line - 0.5 && element.frame.maxX > line + 0.5,
                           "\(element.id) at \(element.frame) crosses the fold at x = \(line)")
        }
    }

    /// Review round 2, item 1: the library's cover owns the open workspace. Tearing the cover down (App Lock, Production
    /// closed) while the Terminal covers the workspace still closes the project: the last edit saved, the state written,
    /// the hold given back.
    func testTearingDownTheCoverClosesTheProjectWithTheTerminalUp() async throws {
        let (coordinator, recent) = try await project(["a.swift": "let a = 1\n"])
        var open: CodeOpenWorkspace? = CodeOpenWorkspace(model: CodeWorkspaceModel(project: recent, coordinator: coordinator,
                                                                                     autosaveDelay: .seconds(60)))
        let model = try XCTUnwrap(open?.model)
        exposeAccessibility()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: CodeWorkspaceView(model: model))
        window.makeKeyAndVisible()
        try await waitUntil { !model.loading }
        await model.open("a.swift")
        model.choose(.code)
        try await waitUntil { Self.find(CodeTextView.self, in: window) != nil }
        let text = try XCTUnwrap(Self.find(CodeTextView.self, in: window))
        text.selectedTextRange = text.textRange(from: CodeTextPosition(line: 0, col: 9), to: CodeTextPosition(line: 0, col: 9))
        text.insertText(" + 1")
        let session = try XCTUnwrap(model.session)
        XCTAssertEqual(session.holders, 1, "the workspace holds the project")

        // Run › Open Terminal: the Terminal covers the workspace.
        model.choose(.run)
        let end = Date().addingTimeInterval(10)
        while Self.elements(window).first(where: { $0.id == "code.run.openTerminal" }) == nil, Date() < end {
            try await Task.sleep(for: .milliseconds(100))
        }
        let button = try XCTUnwrap(Self.elements(window).first { $0.id == "code.run.openTerminal" }?.object)
        XCTAssertTrue(button.accessibilityActivate())
        try await waitUntil("the Terminal covers the workspace") { window.rootViewController?.presentedViewController != nil }
        XCTAssertEqual(session.holders, 1, "presenting the Terminal closed nothing")

        // The cover goes (its window too), the Terminal still up.
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
        open = nil
        try await waitUntil("the hold was given back") { session.holders == 0 }
        XCTAssertEqual(try disk("a.swift"), "let a = 1 + 1\n", "the last edit was saved on the way out")
        XCTAssertEqual(store.state(for: recent.id).tabs.map(\.path), ["a.swift"], "the state was written")
    }

    /// Review round 3, item 2: the library torn down with the workspace cover up (no `onDismiss`) gives back every hold
    /// it took: the opener's and the workspace's.
    func testTearingDownTheLibraryGivesEveryHoldBack() async throws {
        let (coordinator, recent) = try await project(["a.swift": "a\n"])
        exposeAccessibility()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        var window: UIWindow? = UIWindow(windowScene: scene)
        window?.rootViewController = UIHostingController(rootView: CodeLibraryView(coordinator: coordinator))
        window?.makeKeyAndVisible()
        let row = "code.project.demo"
        let end = Date().addingTimeInterval(10)
        while Self.elements(try XCTUnwrap(window)).first(where: { $0.id == row }) == nil, Date() < end {
            try await Task.sleep(for: .milliseconds(100))
        }
        let open = try XCTUnwrap(Self.elements(try XCTUnwrap(window)).first { $0.id == row }?.object, "the project's row")
        XCTAssertTrue(open.accessibilityActivate())
        // Opened: the opener's hold and the workspace's.
        let (session, _) = try await coordinator.open(recent.id)
        try await coordinator.close(recent.id)
        try await waitUntil("the opener and the workspace hold it") { session.holders == 2 }

        // The library goes with its cover still up.
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        try await waitUntil("every hold was given back") { session.holders == 0 }
    }

    /// Review round 3, item 3: an open of a project waits for a close of that project already running, so the new
    /// workspace loads the state and text the old one's final flush wrote, and its buffers survive that close.
    func testOpenWaitsForAnInFlightCloseOfTheSameProject() async throws {
        let (coordinator, recent) = try await project(["a.swift": "let a = 1\n"])
        let first = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: .seconds(60), stateDelay: .seconds(60))
        await first.load()
        await first.open("a.swift")
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        first.connect(view)
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 0, col: 9), to: CodeTextPosition(line: 0, col: 9))
        view.insertText(" + 1")

        // A's close starts (as the old library's teardown starts it); B opens the same project at once.
        let closing = Task { await first.close() }
        await Task.yield()
        let second = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        addTeardownBlock { await second.close() }
        await second.load()
        await closing.value

        XCTAssertEqual(second.tabs.map(\.path), ["a.swift"], "B restored the tabs A's close wrote")
        let session = try XCTUnwrap(second.session)
        let buffer = try XCTUnwrap(second.active?.buffer)
        let info = try session.info(buffer: buffer)
        let text = try session.lines(buffer: buffer, first: 0, count: info.lineCount).lines.map(\.text).joined(separator: "\n")
        XCTAssertEqual(text, "let a = 1 + 1\n", "B reads what A's final flush saved, from a buffer A's close left alone")
    }

    /// Review round 2, item 2: on a book fold with an accessibility text size (phone layout before the fold), the bar's
    /// title and ✕ and the tab strip's Go to file keep their full size and stay off the fold.
    func testPhoneOnBookKeepsBarActionsWhole() async throws {
        UserDefaults.standard.set("partiallyOpen", forKey: "debug.hingePosture")
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: "debug.hingePosture") }
        let (coordinator, recent) = try await project(["a.swift": "a\n"])
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        let size = CGSize(width: 669, height: 951)
        let window = try hosted(model, size: size, typeSize: .accessibility5)
        try await waitUntil { !model.loading }
        model.choose(.code)
        let fold = try XCTUnwrap(CodeLayout.fold(posture: .partiallyOpen, size: size))
        let ids = ["code.workspace.quickOpen", "code.workspace.title", "code.workspace.close"]
        let end = Date().addingTimeInterval(10)
        while !Set(Self.elements(window).map(\.id)).isSuperset(of: ids), Date() < end { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(model.layout, .phone)
        // It really runs on a book fold: the phone layout (its tool strip) keeps to the side before it.
        let strip = try XCTUnwrap(Self.elements(window).first { $0.id == "code.tabs.modes" }?.frame, "the tool strip")
        XCTAssertLessThanOrEqual(strip.maxX, fold.rect.minX + 0.5, "the phone layout ends at the fold: \(strip)")
        for id in ids {
            let frame = try XCTUnwrap(Self.elements(window).first { $0.id == id }?.frame, id)
            XCTAssertGreaterThanOrEqual(frame.width, 44, "\(id) keeps its size: \(frame)")
            XCTAssertFalse(frame.minX < fold.rect.minX && frame.maxX > fold.rect.maxX, "\(id) at \(frame) crosses the fold")
        }
    }

    /// Review round 2, item 3: only a scene in the foreground and active counts as active for the layout.
    func testSceneStateMapsToActive() {
        XCTAssertTrue(CodeWindowSizeGate.isActive(.foregroundActive))
        XCTAssertFalse(CodeWindowSizeGate.isActive(.foregroundInactive))
        XCTAssertFalse(CodeWindowSizeGate.isActive(.background))
        XCTAssertFalse(CodeWindowSizeGate.isActive(.unattached))
        XCTAssertTrue(CodeWindowSizeGate.isActive(nil), "no window yet: nothing to hold back")
    }

    /// iPad sizes in a hosted window (the 27.1 simulator runtime has no iPad): landscape shows three panes with both
    /// dividers; portrait has no room for the Senko column, whose panel fills the stage.
    func testWideWindowAtIPadSizes() async throws {
        let (coordinator, recent) = try await project(["a.swift": "a\n"])
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        model.senkoOpen = true
        let window = try hosted(model, size: CGSize(width: 1210, height: 834))
        try await waitUntil { !model.loading && model.layout == .wide }
        XCTAssertFalse(model.senkoInMiddle)
        let wanted: Set<String> = ["code.pane.divider.files", "code.pane.divider.senko", "code.tab.code", "code.senko.panel",
                                   "code.tab.files", "code.workspace.quickOpen"]
        let end = Date().addingTimeInterval(10)
        while !Set(Self.elements(window).map(\.id)).isSuperset(of: wanted), Date() < end { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(wanted.subtracting(Self.elements(window).map(\.id)), [], "three panes, both dividers, Go to file beside the tabs")
        // The Files divider resizes (VoiceOver's adjust, 20 pt a step) and the width is kept with the project.
        let divider = try XCTUnwrap(Self.elements(window).first { $0.id == "code.pane.divider.files" }?.object)
        divider.accessibilityIncrement()
        try await waitUntil { model.panes.files == 280 }
        await model.saver.flush()
        XCTAssertEqual(store.state(for: recent.id).paneWidths["files"], 280)

        window.frame = CGRect(x: 0, y: 0, width: 834, height: 1210)
        try await waitUntil { model.senkoInMiddle }
        // The panel is where the editor was, with its Minimize; the column had none.
        try await waitUntil { Set(Self.elements(window).map(\.id)).contains("code.senko.minimize") }
        XCTAssertTrue(model.senkoOpen)
        XCTAssertEqual(model.layout, .wide)
    }
}

/// A snapshot source the state saver tests change (Observation tracks it like the model's own state).
@MainActor @Observable
private final class SaverSource {
    var tab = "a"
}

/// What a state saver test's writer saw, and whether its next write hangs or fails.
@MainActor
private final class SaverWriter {
    var written: [String?] = []
    var hold: String?
    var held: CheckedContinuation<Void, Never>?
    var failNext = false

    func write(_ state: CodeProjectState) async throws {
        if state.phoneTab == hold { await withCheckedContinuation { held = $0 } }
        if failNext {
            failNext = false
            throw CodeFailure.storage("disk full")
        }
        written.append(state.phoneTab)
    }
}
