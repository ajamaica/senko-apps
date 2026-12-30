import SwiftUI
import XCTest
@testable import Senko

/// Task 7 fix round 1 on a real engine: what the approval card shows is what runs (I1), Accept, Reject and Undo are
/// single-shot (I3), cards are keyed per tool call by the host, not by the provider's id (I4), and the editor draws each
/// line's text on its own row (a). Android twin: code/senko/cards/CodeCardsFixTest.kt.
@MainActor
final class CodeCardsFixTests: XCTestCase {
    private var fx: CodeSenkoFixture!

    override func setUp() async throws {
        fx = try CodeSenkoFixture(name: "CodeCardsFixTests", guestVisible: false)
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
        EditorDocumentCatalog.reset()
    }

    private func call(_ host: CodeEditorHost, _ name: String, _ args: [String: Any], id: String) async -> EditorHostToolResult {
        await EditorToolCall.$id.withValue(id) { await host.handle(name: name, argumentsJSON: codeArgs(args)) }
    }

    private func buffer(_ model: CodeWorkspaceModel, _ path: String) throws -> UInt64 {
        try XCTUnwrap(model.tabs.first { $0.path == path }?.buffer)
    }

    @discardableResult
    private func type(_ host: CodeEditorHost, _ buffer: UInt64, _ text: String, line: UInt32 = 0, col: UInt32 = 0) throws -> CodeCommandResult {
        let info = try host.session.info(buffer: buffer)
        return try host.session.command(CodeCommandRequest(buffer: buffer, revision: info.revision,
                                                           selections: [CodeSel(caret: CodePos(line: line, col: col))],
                                                           command: .insert(text)))
    }

    // MARK: I1: what the card shows is what runs

    func testInvisibleCharactersShowAsEscapes() {
        XCTAssertEqual(CodeVisibleText.plain("echo hi \u{202E}hsup tig"), "echo hi \\u{202E}hsup tig")
        XCTAssertEqual(CodeVisibleText.plain("gi\u{200B}t\u{2066}x\u{2069}"), "gi\\u{200B}t\\u{2066}x\\u{2069}")
        XCTAssertEqual(CodeVisibleText.plain("ls\u{00A0}-la\u{3000}"), "ls\\u{00A0}-la\\u{3000}")
        XCTAssertEqual(CodeVisibleText.plain("\u{FEFF}a\u{7}b\u{1B}[0m\u{85}"), "\\u{FEFF}a\\u{0007}b\\u{001B}[0m\\u{0085}")
        XCTAssertEqual(CodeVisibleText.plain("a\r\nb\tc"), "a\\r↵\nb\\tc", "\\r, newlines and tabs show")
        XCTAssertEqual(CodeVisibleText.plain("rm -rf build  \nls "), "rm -rf build␠␠↵\nls␠", "trailing whitespace is marked")
        XCTAssertEqual(CodeVisibleText.plain("x↵␠\\u{1}"), "x\\u{21B5}\\u{2420}\\u{1}", "the markers themselves are escaped")
        XCTAssertEqual(CodeVisibleText.plain("echo héllo wörld"), "echo héllo wörld", "ordinary text is as typed")
        XCTAssertTrue(CodeVisibleText.hasHidden("a\u{202E}b"))
        XCTAssertFalse(CodeVisibleText.hasHidden("echo héllo\n"))
    }

    /// Fix round 2: the characters drawn as typed are an allowlist (printable ASCII, tab, line breaks, letters, digits
    /// and combining marks attached to one), the same as the classifier's; everything else is an escape, and the
    /// engine makes such a command ask.
    func testOnlyTheVisibleSetShowsAsTyped() async throws {
        let (_, host) = try await fx.workspace(try await fx.project("Visible"))
        let escaped: [(String, String)] = [
            ("\u{202E}", "\\u{202E}"), ("\u{200B}", "\\u{200B}"), ("\u{00A0}", "\\u{00A0}"), ("\u{0600}", "\\u{0600}"),
            ("\u{06DD}", "\\u{06DD}"), ("\u{070F}", "\\u{070F}"), ("\u{08E2}", "\\u{08E2}"), ("\u{110BD}", "\\u{110BD}"),
            ("\u{13430}", "\\u{13430}"), ("\u{1BCA0}", "\\u{1BCA0}"), ("\u{E0100}", "\\u{E0100}"), ("\u{2800}", "\\u{2800}"),
            ("\u{3164}", "\\u{3164}"), ("\u{E000}", "\\u{E000}"), ("\u{0378}", "\\u{0378}"), ("\u{1F600}", "\\u{1F600}"),
            ("\u{2713}", "\\u{2713}"),
        ]
        for (character, escape) in escaped {
            XCTAssertEqual(CodeVisibleText.plain("echo x\(character)y"), "echo x\(escape)y", escape)
            XCTAssertTrue(CodeVisibleText.hasHidden("echo \(character)"), escape)
            XCTAssertTrue(try host.session.classify("echo x\(character)y").contains(.unparsed), "\(escape) asks")
        }
        XCTAssertEqual(CodeVisibleText.plain("echo x\u{E0100}"), "echo x\\u{E0100}", "a mark that draws nothing, attached")
        XCTAssertEqual(CodeVisibleText.plain("echo x\u{FE0F}\u{034F}"), "echo x\\u{FE0F}\\u{034F}")
        XCTAssertEqual(CodeVisibleText.plain("echo \u{0301}x"), "echo \\u{0301}x", "a mark with nothing to attach to")
        for plain in ["echo é", "echo 日本", "echo مرحبا", "echo e\u{0301}", "echo e\u{0301}\u{0323}", "echo ٣"] {
            XCTAssertEqual(CodeVisibleText.plain(plain), plain)
            XCTAssertFalse(CodeVisibleText.hasHidden(plain), plain)
            XCTAssertEqual(try host.session.classify(plain), [], plain)
        }
    }

    /// The approval card and the banner draw the escaped command, the whole of it.
    func testApprovalCardShowsTheEscapedCommand() {
        let request = CodeApprovalRequest(toolUseID: "k", kind: .shell([.unparsed]), detail: "echo \u{202E}x  ")
        XCTAssertEqual(CodeApprovalCardView.shown(request), "echo \\u{202E}x␠␠")
        let path = CodeApprovalRequest(toolUseID: "k", kind: .deleteFile(path: "a\u{202E}b.txt"), detail: "a\u{202E}b.txt")
        XCTAssertFalse(CodeApprovalCardView(card: CodeApprovalCard(request: path, decision: nil), waiting: true) { _ in }
            .title.unicodeScalars.contains { $0.value == 0x202E }, "a path is escaped in the title too")
    }

    // MARK: N1: the command is read before Allow

    /// Allow waits until the command was on screen from its top down; the end shown first doesn't count; a request
    /// with no command is on at once; Deny always is.
    func testAllowWaitsForTheWholeCommand() {
        let visible = CGRect(x: 0, y: 100, width: 300, height: 400)
        XCTAssertEqual(CodeOnScreen(CGRect(x: 0, y: 450, width: 300, height: 900), in: visible),
                       CodeOnScreen(top: true, bottom: false, any: true), "a tall command's top")
        XCTAssertEqual(CodeOnScreen(CGRect(x: 0, y: 520, width: 300, height: 40), in: visible), .off,
                       "laid out below the visible bounds (prefetched) isn't on screen")
        XCTAssertEqual(CodeOnScreen(CGRect(x: 0, y: 150, width: 300, height: 100), in: visible), .whole)

        let screen = CodeApprovalScreen()
        screen.command("k", at: CodeOnScreen(top: false, bottom: true, any: true))
        XCTAssertFalse(screen.read.contains("k"), "the end first (the list followed the bottom) doesn't count")
        screen.command("k", at: CodeOnScreen(top: true, bottom: false, any: true))
        XCTAssertFalse(screen.read.contains("k"), "the top alone")
        screen.command("k", at: CodeOnScreen(top: false, bottom: true, any: true))
        XCTAssertTrue(screen.read.contains("k"), "top, then the end")
        screen.command("s", at: .whole)
        XCTAssertTrue(screen.read.contains("s"), "a short command, all on screen at once")

        let request = CodeApprovalRequest(toolUseID: "k", kind: .shell([.unparsed]), detail: "echo hi")
        let card = CodeApprovalCard(request: request, decision: nil)
        XCTAssertFalse(CodeApprovalCardView(card: card, waiting: true, commandRead: false) { _ in }.allowEnabled)
        XCTAssertTrue(CodeApprovalCardView(card: card, waiting: true, commandRead: true) { _ in }.allowEnabled)
        XCTAssertTrue(CodeApprovalCardView(card: card, waiting: true) { _ in }.allowEnabled, "no command to read")
    }

    /// A row of a list, and a card in it as SwiftUI draws one: centred, so above the row's top while the row is too short.
    @MainActor
    private final class ProbeRow: NSObject, UICollectionViewDelegate, MessageListViewport {
        let window: UIWindow
        let list: UICollectionView
        let row: UICollectionViewCell
        let content: UIView
        let command: CodeScreenProbe.ProbeView
        var visible: CGRect
        private(set) var reports: [CodeOnScreen] = []
        /// When each report came.
        private(set) var times: [Date] = []

        /// The card fills its content, `height` tall, in a row that is still `rowHeight` tall.
        init(command rect: CGRect, card height: CGFloat = 160, inset: CGFloat = 0, rowHeight: CGFloat = 44, visible: CGFloat) throws {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
            window.isHidden = false
            list = UICollectionView(frame: window.bounds, collectionViewLayout: UICollectionViewFlowLayout())
            row = UICollectionViewCell(frame: CGRect(x: 0, y: 0, width: 300, height: rowHeight))
            content = UIView(frame: CGRect(x: 0, y: (rowHeight - height) / 2, width: 300, height: height))
            command = CodeScreenProbe.ProbeView(frame: rect)
            self.visible = CGRect(x: 0, y: 0, width: 300, height: visible)
            super.init()
            list.delegate = self
            window.addSubview(list)
            list.addSubview(row)
            row.contentView.addSubview(content)
            let card = CodeScreenProbe.ProbeView(frame: content.bounds.insetBy(dx: 0, dy: inset))
            card.isCard = true
            content.addSubview(card)
            command.report = { [weak self] in self?.reports.append($0); self?.times.append(Date()) }
            content.addSubview(command)
        }

        func visibleContentRect() -> CGRect { visible }
        func reveal(_ rect: CGRect) {}
        var endSeen: Bool { reports.contains(where: \.bottom) }
        func close() { window.isHidden = true }
    }

    private func pause(_ milliseconds: Int = 200) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    /// When a row gets its height, its content then takes its place, and nothing has to scroll, the command counts as on
    /// screen soon after: no hint to scroll on a card that is all there.
    func testACommandIsReadWhenItsRowIsMeasuredWithoutAScroll() async throws {
        let at = try ProbeRow(command: CGRect(x: 10, y: 40, width: 280, height: 40), visible: 600)
        defer { at.close() }
        try await pause()
        at.row.frame.size.height = 160
        try await pause()
        XCTAssertFalse(at.endSeen, "drawn outside its row: its place isn't known yet")
        let placed = Date()
        at.content.frame.origin.y = 0
        try await pause(500)
        XCTAssertEqual(at.reports.last, .whole)
        XCTAssertLessThan(try XCTUnwrap(at.times.last).timeIntervalSince(placed), 0.25)
    }

    /// The row has its new height while its content is still drawn too high: a command far down the card is inside the row and
    /// inside the visible bounds there, though its end belongs below them. However late the content moves, it isn't read.
    func testACommandDrawnTooHighIsNotRead() async throws {
        for wait in [nil, 0, 200] as [Int?] {
            let at = try ProbeRow(command: CGRect(x: 10, y: 70, width: 280, height: 40), visible: 90)
            defer { at.close() }
            try await pause()
            at.row.frame.size.height = 160
            if let wait { try await pause(wait) }
            at.content.frame.origin.y = 0
            try await pause()
            XCTAssertFalse(at.endSeen, "its end is at 110, 90 shows; moved after \(wait.map(String.init) ?? "nothing")")
            XCTAssertEqual(at.reports.last, CodeOnScreen(top: true, bottom: false, any: true))
        }
    }

    /// A growth so small that the card stays inside its row's margins: only a layout that keeps still is judged.
    func testASmallGrowthIsJudgedWhenItIsOver() async throws {
        let at = try ProbeRow(command: CGRect(x: 10, y: 70, width: 280, height: 40), inset: 10, rowHeight: 148, visible: 106)
        defer { at.close() }
        // At its old size the end was at 104. In place it is at 110, 106 shows.
        at.row.frame.size.height = 160
        try await pause(0)
        at.content.frame.origin.y = 0
        try await pause()
        XCTAssertFalse(at.endSeen)
        XCTAssertEqual(at.reports.last, CodeOnScreen(top: true, bottom: false, any: true))
    }

    /// A part with no size has no place: the end of a long command isn't read before it is laid out.
    func testAnEmptyPartIsNotRead() async throws {
        XCTAssertEqual(CodeOnScreen(CGRect(x: 0, y: 40, width: 0, height: 0), in: CGRect(x: 0, y: 0, width: 300, height: 300)), .off)
        let at = try ProbeRow(command: CGRect(x: 10, y: 40, width: 0, height: 0), card: 500, rowHeight: 500, visible: 300)
        defer { at.close() }
        try await pause()
        XCTAssertFalse(at.reports.contains { $0.top || $0.bottom || $0.any })
        at.command.frame.size = CGSize(width: 280, height: 440)
        try await pause()
        XCTAssertFalse(at.endSeen)
        XCTAssertEqual(at.reports.last, CodeOnScreen(top: true, bottom: false, any: true))
    }

    /// A real SwiftUI card gains a notice while the end of its command is under the keyboard, and the keyboard gives some room
    /// back: when its row is measured again, SwiftUI still draws it in its old place for a moment, where the end would show.
    func testACardThatGrowsIsReadInItsNewPlaceOnly() async throws {
        struct Card: View {
            let grown: Bool
            let report: (CodeOnScreen) -> Void
            var body: some View {
                VStack(spacing: 0) {
                    if grown { Color.clear.frame(height: 60) }
                    Color.clear.frame(height: 100)
                    Color.clear.frame(height: 40).background { CodeScreenProbe(report: report) }
                }
                .background { CodeScreenProbe(card: true, report: { _ in }) }
            }
        }
        // The command's end is at 140, with the notice at 200.
        let at = try ProbeRow(command: .zero, rowHeight: 140, visible: 130)
        defer { at.close() }
        at.content.removeFromSuperview()
        var reports: [CodeOnScreen] = []
        func show(grown: Bool) {
            at.row.contentConfiguration = UIHostingConfiguration { Card(grown: grown) { reports.append($0) } }.margins(.all, 0)
        }
        show(grown: false)
        try await pause(400)
        let topOnly = CodeOnScreen(top: true, bottom: false, any: true)
        XCTAssertEqual(reports.last, topOnly)
        show(grown: true)
        at.visible.size.height = 180
        at.row.frame.size.height = 200
        try await pause(400)
        XCTAssertFalse(reports.contains(where: \.bottom))
        XCTAssertEqual(reports.last, topOnly)
        // The keyboard goes.
        at.visible.size.height = 600
        at.list.contentOffset.y = 1
        try await pause(400)
        XCTAssertEqual(reports.last, .whole)
    }

    // MARK: D: a project's first chat keeps its cards

    /// A new project's first chat: the chat gets its session on the first send (iOS has no draft id; the id the cards
    /// are tagged with is the persisted one). An edit card with Undo and a waiting suggestion survive the host being
    /// detached and attached again (backgrounding, reopening the project), and still work.
    func testFirstChatCardsSurviveReattach() async throws {
        let recent = try await fx.project("First", ["a.txt": "a1\na2\n", "b.txt": "b1\nb2\n"])
        var sessions: [String] = []
        defer { for id in sessions { Task { await ChatStore.shared.deleteSessionLocalOnly(id) } } }
        let load: (DocumentRef) async -> AIChatViewModel = { ref in
            let vm = AIChatViewModel()
            vm.documentRef = ref
            return vm
        }
        let (model, host) = try await fx.workspace(recent, loadVM: load, open: ["a.txt", "b.txt"])
        let vm = try XCTUnwrap(host.chat.vm)
        XCTAssertNil(vm.sessionId, "a brand-new chat has no session yet")
        let sessionID = await vm.ensureSessionReturningId() // the first send
        sessions.append(sessionID)
        XCTAssertEqual(host.chatSessionID, sessionID)

        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "a2", "new_string": "A2"], id: "first-edit")
        let editKey = try XCTUnwrap(host.cards.keys(forProvider: "first-edit").last)
        XCTAssertEqual(host.cards.record(editKey)?.sessionID, sessionID, "tagged with the persisted id")
        let b = try buffer(model, "b.txt")
        try type(host, b, "x")
        host.pending.now = { .now + .seconds(1) }
        let edit = await call(host, "file_edit", ["path": "b.txt", "old_string": "b2", "new_string": "B2"], id: "first-pending")
        XCTAssertTrue(edit.text.hasPrefix("pending_suggestion:"), edit.text)
        XCTAssertEqual(host.pending.all.count, 1)
        let newest = await ChatStore.shared.newestSession(for: host.documentRef)?.id
        XCTAssertEqual(newest, sessionID, "the id a reattach prunes by is the same one")

        // Detach and attach again: the workspace closes and the project opens again on the same store.
        await model.close(answered: true)
        let (_, again) = try await fx.workspace(recent, loadVM: load, open: ["a.txt", "b.txt"])
        try await Task.sleep(for: .milliseconds(300)) // the attach's prune runs in a task
        let card = try XCTUnwrap(again.cards.record(editKey)?.diff, "the edit card is still there")
        XCTAssertTrue(card.undoable, "with its Undo")
        XCTAssertEqual(again.pending.all.count, 1, "the waiting suggestion is still there")
        await again.undoCard(editKey)
        XCTAssertEqual(again.cards.record(editKey)?.diff?.state, .undone, "Undo still works")
        XCTAssertEqual(fx.text(recent, "a.txt"), "a1\na2\n")
        let pendingID = try XCTUnwrap(again.pending.all.first?.id)
        let outcome = await again.pending.accept(pendingID)
        if case .applied = outcome {} else { XCTFail("Accept still works: \(outcome)") }
    }

    // MARK: I3: single-shot

    /// Two Accepts at once (the card and the editor bar): one application, the card says Accepted.
    func testAcceptIsSingleShot() async throws {
        let recent = try await fx.project("Accept2", ["a.txt": "one\ntwo\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        try type(host, b, "x")
        // new contains old: a second application would match again.
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "two two"], id: "e1")
        let id = try XCTUnwrap(host.pending.all.first?.id)
        // The second tap comes while the first Accept is saving (its edit already in).
        var second: CodePendingSuggestions.Outcome?
        CodeFileTools.beforeSaveForTests = { _ in
            guard second == nil else { return }
            second = await host.pending.accept(id)
            host.pending.reject(id)
        }
        defer { CodeFileTools.beforeSaveForTests = nil }
        let first = await host.pending.accept(id)
        guard case .applied = first else { return XCTFail("the first Accept applies: \(first)") }
        XCTAssertEqual(second, .ignored, "the second tap does nothing")
        XCTAssertEqual(try host.session.wholeText(buffer: b), "xone\ntwo two\n", "applied once")
        let key = try XCTUnwrap(host.cards.keys(forProvider: "e1").first)
        XCTAssertEqual(host.cards.record(key)?.diff?.state, .accepted)
    }

    /// Two Undos at once: the file is taken back once, and the card says Undone (not refused).
    func testUndoIsSingleShot() async throws {
        let recent = try await fx.project("Undo2", ["a.txt": "a1\na2\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let b = try buffer(model, "a.txt")
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "a2", "new_string": "A2"], id: "e1")
        let key = try XCTUnwrap(host.cards.keys(forProvider: "e1").first)
        async let one: Void = host.undoCard(key)
        async let two: Void = host.undoCard(key)
        _ = await (one, two)
        XCTAssertEqual(try host.session.wholeText(buffer: b), "a1\na2\n")
        XCTAssertEqual(host.cards.record(key)?.diff?.state, .undone)
        // And the panel's Undo can't run twice either.
        host.beginMessage()
        _ = await call(host, "file_edit", ["path": "a.txt", "old_string": "a1", "new_string": "A1"], id: "e2")
        host.endMessage(.completed)
        await host.messageUndoCheck?.value
        let revision = try host.session.info(buffer: b).revision
        async let m1: Void = host.undoMessage()
        async let m2: Void = host.undoMessage()
        _ = await (m1, m2)
        XCTAssertEqual(try host.session.wholeText(buffer: b), "a1\na2\n")
        XCTAssertEqual(try host.session.info(buffer: b).revision, revision + 1, "one write")
        XCTAssertEqual(host.state.undo, .none)
    }

    // MARK: I4: keyed per call by the host

    /// Two calls in different turns with the same provider id (`call_0`, as llama.cpp-style servers send): each row keeps
    /// its own card, and the older row never shows the newer call's live Allow/Deny.
    func testRepeatedProviderIDsKeepTheirOwnCards() async throws {
        let recent = try await fx.project("Repeat", ["a.txt": "a1\n", "b.txt": "b1\n"])
        let vm = AIChatViewModel()
        let (_, host) = try await fx.workspace(recent, loadVM: { _ in vm })
        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "a1", "new_string": "A1"], id: "call_0")
        XCTAssertTrue(edit.success, edit.text)
        // A later turn: the same id, a delete that waits for the person.
        let asking = Task { await self.call(host, "file_delete", ["path": "b.txt"], id: "call_0") }
        let waiting = await waitUntil { host.agentTools.broker.current != nil }
        XCTAssertTrue(waiting)

        // The transcript: two rows with the same provider id, in order.
        let first = AssistantBlock(kind: .fileEditTool(path: "a.txt"), content: "", toolStatus: .success, toolUseId: "call_0")
        let second = AssistantBlock(kind: .fileEditTool(path: "b.txt"), content: "", toolStatus: .running, toolUseId: "call_0")
        vm.messages = [ChatMessage(role: .assistant, content: "", blocks: [first]),
                       ChatMessage(role: .user, content: "again"),
                       ChatMessage(role: .assistant, content: "", blocks: [second])]
        let older = try XCTUnwrap(host.cardRecord(for: first, in: vm.messages))
        let newer = try XCTUnwrap(host.cardRecord(for: second, in: vm.messages))
        XCTAssertEqual(older.diff?.path, "a.txt", "the old row keeps its own diff card")
        XCTAssertNil(older.approval, "and never shows the new request")
        XCTAssertNotNil(newer.approval)
        XCTAssertNil(newer.diff)
        let current = try XCTUnwrap(host.agentTools.broker.current)
        XCTAssertEqual(newer.approval?.request, current, "the answer binds to the new row's request")
        let key = try XCTUnwrap(current.cardID, "requests carry the host's card id")
        XCTAssertNotNil(EditorToolCardLookup.of(vm).find(first), "the lookup finds the old row's card")
        host.answer(current, allow: false)
        _ = await asking.value
        XCTAssertEqual(host.cards.record(key)?.approval?.decision, false)
        XCTAssertEqual(fx.text(recent, "b.txt"), "b1\n")
    }

    // MARK: (a) Drawing

    /// Each line's text is drawn centred on its row (the gutter's), also the last line and the empty line after a
    /// trailing newline, where TextKit's layout fragment is taller than one line.
    func testTextSitsOnItsRow() async throws {
        let recent = try await fx.project("Draw", ["a.txt": "first\nsecond\n", "b.txt": "x\ny"])
        let (model, _) = try await fx.workspace(recent, open: ["a.txt"])
        for path in ["a.txt", "b.txt"] {
            await model.open(path)
            let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
            model.connect(view)
            view.layoutIfNeeded()
            XCTAssertGreaterThan(view.lineCount, 1, path)
            for line in 0..<view.lineCount {
                let mid = try XCTUnwrap(view.textMidY(line), "\(path) line \(line)")
                XCTAssertEqual(mid, view.y(ofLine: line) + view.lineHeight / 2, accuracy: 1.5, "\(path) line \(line)")
            }
            model.disconnect(view)
        }
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }
}
