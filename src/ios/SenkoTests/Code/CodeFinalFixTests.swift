import XCTest
import SwiftUI
@testable import Senko

/// The Phase 3 final fix wave on iOS: a Code conversation's prompt carries no memory, skills or MCP notes (S1); Senko's
/// delete keeps unsaved edits (I4); file tool results reach the model as the file has them and the diff card shows hidden
/// characters (I5); card lines, counts and command output read left to right in Arabic (I3); the waiting-suggestion
/// outline reads the buffer off the main thread (I6); the card store is capped and saved in the background (I7); cards
/// are measured again after the chat comes back (I2). Android twin: code/CodeFinalFixTest.kt.
@MainActor
final class CodeFinalFixTests: XCTestCase {
    private typealias S = AgentScript
    private var fx: CodeSenkoFixture!
    private var harness: AgentLoopHarness?

    override func setUp() async throws {
        fx = try CodeSenkoFixture(name: "CodeFinalFixTests", guestVisible: false)
    }

    override func tearDown() async throws {
        ShellScopeRegistry.lookupForTests = nil
        ShellScopeRegistry.resetForTests()
        await fx.tearDown()
        fx = nil
        EditorDocumentCatalog.reset()
        await harness?.stop()
        harness = nil
    }

    private func scripted() async -> AgentLoopHarness {
        let h = AgentLoopHarness()
        await h.start()
        harness = h
        return h
    }

    private func call(_ host: CodeEditorHost, _ name: String, _ args: [String: Any], id: String = "t1") async -> EditorHostToolResult {
        await EditorToolCall.$id.withValue(id) { await host.handle(name: name, argumentsJSON: codeArgs(args)) }
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    // MARK: S1: no memory in a Code conversation's prompt

    /// A Code conversation, known only by its stored kind (nothing registered, no document loaded, as after a relaunch),
    /// gets no GLOBAL.md, no daily notes, no skills list and no MCP notes, and the memory-off status line; an ordinary
    /// chat's prompt still has its memory. A store that can't answer counts as Code.
    func testCodeConversationPromptCarriesNoMemory() async throws {
        let marker = "t-final-s1-\(UUID().uuidString.prefix(8))"
        let memory = AIChatViewModel.senkoMemoryPersistentDir
        try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
        let global = memory.appendingPathComponent(MemoryText.globalFileName)
        let saved = try? Data(contentsOf: global)
        defer {
            if let saved { try? saved.write(to: global) } else { try? FileManager.default.removeItem(at: global) }
        }
        try Data("Remember: \(marker)\n".utf8).write(to: global)

        let h = await scripted()
        h.vm.memoryEnabled = true
        ShellScopeRegistry.resetForTests()
        h.vm.documentRef = nil
        let session = h.sid
        // The ordinary chat first: its memory is in the prompt.
        ShellScopeRegistry.lookupForTests = { id in id == session ? "chat" : nil }
        h.seedUserTurn("hi")
        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        let ordinary = try XCTUnwrap(h.provider.requests.last?.systemPrompt)
        XCTAssertTrue(ordinary.contains(marker), "an ordinary chat keeps its memory")
        XCTAssertTrue(ordinary.contains("Memory status: ENABLED"))

        // The same view model, its stored kind now `code` (registry empty).
        ShellScopeRegistry.resetForTests()
        ShellScopeRegistry.lookupForTests = { id in id == session ? "code" : nil }
        h.seedUserTurn("again")
        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        let code = try XCTUnwrap(h.provider.requests.last?.systemPrompt)
        XCTAssertFalse(code.contains(marker), "no GLOBAL.md in a Code conversation")
        XCTAssertFalse(code.contains("<memory source="), "no memory fragment")
        XCTAssertFalse(code.contains("<available_skills>"), "no skills list")
        XCTAssertFalse(code.contains("## MCP servers"), "no MCP notes")
        XCTAssertTrue(withoutClock(code).hasSuffix("\n\nMemory is not available in this conversation."), "the one Code memory line closes it")
        XCTAssertFalse(code.contains("Memory status:"), "not the memory-off line: the user didn't turn memory off")
        XCTAssertFalse(code.contains("/memory slash command"))
        XCTAssertFalse(code.contains("memory_get / memory_write are in your tool list"))
        // The ordinary chat's closing line is the same one as before, byte for byte, memory on and off.
        XCTAssertTrue(withoutClock(ordinary).hasSuffix(AgentPrompt.memoryStatus(enabled: true)))

        // Fail closed: a store that can't answer.
        struct ReadError: Error {}
        ShellScopeRegistry.resetForTests()
        ShellScopeRegistry.lookupForTests = { _ in throw ReadError() }
        h.seedUserTurn("third")
        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        let failed = try XCTUnwrap(h.provider.requests.last?.systemPrompt)
        XCTAssertFalse(failed.contains(marker), "a store error counts as Code")
        XCTAssertTrue(withoutClock(failed).hasSuffix("\n\nMemory is not available in this conversation."))

        // An ordinary chat with memory off keeps the memory-off line.
        ShellScopeRegistry.resetForTests()
        ShellScopeRegistry.lookupForTests = { id in id == session ? "chat" : nil }
        h.vm.memoryEnabled = false
        h.seedUserTurn("fourth")
        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        let off = try XCTUnwrap(h.provider.requests.last?.systemPrompt)
        XCTAssertTrue(withoutClock(off).hasSuffix(AgentPrompt.memoryStatus(enabled: false)), "an ordinary chat's memory-off line is unchanged")
        XCTAssertFalse(off.contains("Memory is not available in this conversation."))
    }

    // MARK: I4: delete keeps unsaved edits

    /// A tab whose edits can't be saved (the file changed on disk) is never closed by Senko's delete: `unsaved_changes`,
    /// nothing asked, the tab and its recovery copy stay. A plain dirty tab is saved first, so its typing reaches the trash.
    func testDeleteKeepsUnsavedEdits() async throws {
        let recent = try await fx.project("Delete", ["src/a.txt": "one\n", "src/b.txt": "bee\n"])
        let (model, host) = try await fx.workspace(recent, open: ["src/a.txt"])
        let index = try XCTUnwrap(model.activeIndex)
        let tab = model.tabs[index]
        let typed = try host.session.command(CodeCommandRequest(buffer: tab.buffer, revision: tab.revision,
                                                                selections: [CodeSel(caret: CodePos(line: 0, col: 0))], command: .insert("mine ")))
        model.engineEdited(buffer: tab.buffer, typed)
        // The file changes on disk under the dirty tab (a formatter Senko ran).
        try Data("formatted\n".utf8).write(to: fx.root(recent).appendingPathComponent("src/a.txt"))
        await model.foregrounded()
        let dirty = try XCTUnwrap(model.tabs.first { $0.path == "src/a.txt" })
        XCTAssertTrue(dirty.dirty)
        XCTAssertEqual(dirty.notice, .diskChanged)
        await model.writeRecoveries([dirty])
        XCTAssertNotNil(fx.store.recoveries(in: recent.id)["src/a.txt"], "a recovery copy exists")

        for path in ["src/a.txt", "src"] {
            let refused = await call(host, "file_delete", ["path": path], id: "del-\(path)")
            XCTAssertFalse(refused.success, refused.text)
            XCTAssertTrue(refused.text.hasPrefix("unsaved_changes"), refused.text)
            XCTAssertTrue(host.agentTools.broker.askedForTests.isEmpty, "nothing is asked")
        }
        XCTAssertTrue(model.tabs.contains { $0.path == "src/a.txt" && $0.dirty }, "the tab and its typing stay")
        XCTAssertNotNil(fx.store.recoveries(in: recent.id)["src/a.txt"], "and its recovery copy")
        XCTAssertEqual(fx.text(recent, "src/a.txt"), "formatted\n")
        XCTAssertEqual(try host.session.wholeText(buffer: dirty.buffer), "mine one\n")

        // A plain dirty tab: saved, then asked, then deleted; what was typed is what went to the trash.
        await model.open("src/b.txt")
        let b = try XCTUnwrap(model.tabs.first { $0.path == "src/b.txt" })
        let typedB = try host.session.command(CodeCommandRequest(buffer: b.buffer, revision: b.revision,
                                                                 selections: [CodeSel(caret: CodePos(line: 0, col: 0))], command: .insert("typed ")))
        model.engineEdited(buffer: b.buffer, typedB)
        let task = Task { await self.call(host, "file_delete", ["path": "src/b.txt"], id: "del-b") }
        let asked = await waitUntil { host.agentTools.broker.current != nil }
        XCTAssertTrue(asked)
        XCTAssertEqual(fx.text(recent, "src/b.txt"), "typed bee\n", "saved before the question")
        host.agentTools.broker.answer(toolUseID: "del-b", allow: true)
        let deleted = await task.value
        XCTAssertTrue(deleted.success, deleted.text)
        XCTAssertNil(fx.text(recent, "src/b.txt"))
    }

    // MARK: I5: tool results as the file has them

    /// `file_read` → `file_edit` through the chat: the model reads `"code_block"`, ESC and BEL as the file holds them, so
    /// an edit that copies a read line changes only what it meant to change.
    func testReadEditRoundTripKeepsTheFileByteForByte() async throws {
        let original = "title \"code_block\": 1\nbell\u{07} esc\u{1B}[31m red\nlast\n"
        let recent = try await fx.project("RoundTrip", ["a.md": original])
        let h = await scripted()
        let (_, host) = try await fx.workspace(recent, loadVM: { _ in h.vm })
        host.pending.now = { .now + .seconds(60) }
        XCTAssertTrue(h.vm.isCodeConversationNow)
        h.provider.script(.reply(S.tool("r1", "file_read", ["tool_title": "t", "path": "a.md"]) + [S.toolUse]))
        var readText: String?
        h.provider.onRequest = { number in
            guard number == 2 else { return }
            readText = h.vm.agentHistory.flatMap(\.parts).compactMap { part -> String? in
                if case .toolResult(let id, _, let content, _, _, _, _, _) = part, id == "r1" { return content }
                return nil
            }.first
            let lines = (readText ?? "").components(separatedBy: "\n")
            let first = lines.first { $0.contains("_block") } ?? "missing"
            let second = lines.first { $0.contains("bell") } ?? "missing"
            h.provider.script(.reply(S.tool("e1", "file_edit", ["tool_title": "t", "path": "a.md", "old_string": first,
                                                                "new_string": first + " edited"])
                                     + S.tool("e2", "file_edit", ["tool_title": "t", "path": "a.md", "old_string": second,
                                                                  "new_string": second + "!"]) + [S.toolUse]),
                              .reply(S.text("done") + [S.endTurn]))
        }
        h.seedUserTurn("edit it")
        try await h.vm.runAgentLoop()
        let read = try XCTUnwrap(readText)
        XCTAssertTrue(read.contains("title \"code_block\": 1"), "no word joiner in what the model read: \(read.debugDescription)")
        XCTAssertTrue(read.contains("bell\u{07} esc\u{1B}[31m red"), "ESC and BEL as the file has them")
        let expected = "title \"code_block\": 1 edited\nbell\u{07} esc\u{1B}[31m red!\nlast\n"
        let saved = await waitUntil { self.fx.text(recent, "a.md") == expected }
        XCTAssertTrue(saved, (fx.text(recent, "a.md") ?? "nil").debugDescription)
        XCTAssertEqual(Data((fx.text(recent, "a.md") ?? "").utf8), Data(expected.utf8))
    }

    /// The diff card draws code lines through `CodeVisibleText`: an invisible character in an edit shows as an ember
    /// escape.
    func testDiffLinesShowHiddenCharacters() throws {
        let hidden = CodeHunk(oldStart: 0, newStart: 0, old: ["key"], new: ["k\u{2060}ey"], before: [], after: [])
        let plain = CodeHunk(oldStart: 0, newStart: 0, old: ["key"], new: ["kxey"], before: [], after: [])
        let withEscape = try Self.emberPixels(CodeHunkView(hunk: hidden))
        let without = try Self.emberPixels(CodeHunkView(hunk: plain))
        XCTAssertGreaterThan(withEscape, without + 20, "the word joiner is drawn as an escape")
    }

    // MARK: I3: left to right in Arabic

    /// In Arabic, a hunk's code lines, the `+N −N` counts, a command's output lines and the transcript read left to right
    /// as in the editor: the text starts at the left, `+` before `−`.
    func testCodeTextReadsLeftToRightInArabic() throws {
        let line = String(repeating: "M", count: 12)
        let hunk = CodeHunk(oldStart: 0, newStart: 0, old: [], new: [line], before: [], after: [])
        let width: CGFloat = 320
        let hunkInk = try XCTUnwrap(Self.inkCenter(CodeHunkView(hunk: hunk), width: width))
        XCTAssertLessThan(hunkInk, width / 2, "the code line starts at the left")
        let tailInk = try XCTUnwrap(Self.inkCenter(CodeCommandTail(lines: [line, line]), width: width))
        XCTAssertLessThan(tailInk, width / 2, "the command's output starts at the left")
        let transcriptInk = try XCTUnwrap(Self.inkCenter(CodeTranscriptBody(command: line, text: line), width: width))
        XCTAssertLessThan(transcriptInk, width / 2, "the transcript starts at the left")
        let (added, removed) = try Self.countsCenters(CodeDiffCounts(added: 12, removed: 3), width: 160)
        XCTAssertLessThan(try XCTUnwrap(added), try XCTUnwrap(removed), "+N before −N")
    }

    /// Minor: an approval card's command keeps its order with right-to-left letters in it (`cat א > ב` is not drawn
    /// `cat ב < א`): each right-to-left run is set apart by left-to-right marks, and only on the card, never in the text.
    func testRightToLeftLettersInACommandKeepTheirOrder() {
        let shown = String(CodeVisibleText.attributed("cat א > ב").characters)
        XCTAssertEqual(shown, "cat \u{200E}א\u{200E} > \u{200E}ב\u{200E}")
        XCTAssertEqual(CodeVisibleText.plain("cat א > ב"), "cat א > ב", "plain text (labels, the classifier's view) unchanged")
        XCTAssertEqual(String(CodeVisibleText.attributed("echo שלום").characters), "echo \u{200E}שלום\u{200E}",
                       "a word stays whole")
        XCTAssertEqual(String(CodeVisibleText.attributed("ls -la").characters), "ls -la")
    }

    // MARK: I6: the outline off the main thread

    /// The waiting-suggestion outline reads the buffer off the main actor, and a result for an older revision is dropped.
    func testPendingOutlineReadsOffTheMainThread() async throws {
        let recent = try await fx.project("Outline", ["a.txt": "one\ntwo\nthree\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let index = try XCTUnwrap(model.activeIndex)
        let buffer = model.tabs[index].buffer
        // Typing now makes Senko's edit wait.
        let info = try host.session.info(buffer: buffer)
        _ = try host.session.command(CodeCommandRequest(buffer: buffer, revision: info.revision,
                                                        selections: [CodeSel(caret: CodePos(line: 0, col: 0))], command: .insert("x")))
        host.pending.now = { .now + .seconds(2) }
        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "three", "new_string": "THREE"])
        XCTAssertTrue(edit.text.hasPrefix("pending_suggestion"), edit.text)
        model.outlineReadsForTests = []
        model.refreshPendingOutline()
        let drawn = await waitUntil { model.pendingOutline == [2..<3] }
        XCTAssertTrue(drawn, "outline \(model.pendingOutline)")
        XCTAssertFalse(model.outlineReadsForTests.isEmpty)
        XCTAssertFalse(model.outlineReadsForTests.contains(true), "no buffer read on the main thread")
    }

    // MARK: I2: cards measured again after the chat comes back

    /// The app going to the background closes the chat (its rows fall back to plain tool rows); coming back attaches it
    /// again and has every card's row measured again, so a card never draws over the footer below it.
    func testCardsAreMeasuredAgainAfterTheChatReattaches() async throws {
        let recent = try await fx.project("Remeasure", ["a.txt": "a\n"])
        let h = await scripted()
        let (model, host) = try await fx.workspace(recent, loadVM: { _ in h.vm })
        let card = host.cards.mint(providerID: "card-row", family: "shell", sessionID: nil)
        host.cards.update(card, sessionID: nil) {
            $0.approval = CodeApprovalCard(request: CodeApprovalRequest(toolUseID: "card-row", kind: .shell([.unparsed]), detail: "x", cardID: card),
                                           decision: false)
        }
        _ = host.cards.mint(providerID: "plain-row", family: "read", sessionID: nil)
        host.chat.close()
        XCTAssertNil(h.vm.editorHost)
        var posted: [String] = []
        let watch = NotificationCenter.default.addObserver(forName: .editorToolCardChanged, object: nil, queue: nil) { note in
            if let id = note.object as? String { MainActor.assumeIsolated { posted.append(id) } }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        await model.scenePhaseChanged(.active)
        await model.senkoOpening?.value
        XCTAssertTrue(h.vm.editorHost === host)
        let measured = await waitUntil { posted.contains("card-row") }
        XCTAssertTrue(measured, "posted \(posted)")
        XCTAssertFalse(posted.contains("plain-row"), "a row with no card is the plain row either way")
    }

    // MARK: I7: the card store

    /// 600 calls keep the newest 500 records (and any with a waiting approval or suggestion); diff details are kept for
    /// the newest 100 only, the older ones read "no longer kept"; the file is written off the main thread, once a burst ends.
    func testCardStoreIsCappedAndSavedInTheBackground() async throws {
        let folder = fx.base.appendingPathComponent("cards-\(UUID().uuidString)", isDirectory: true)
        let store = CodeCardStore(folder: folder)
        let hunk = CodeHunk(oldStart: 0, newStart: 0, old: ["a"], new: ["b"], before: [], after: [])
        var keys: [String] = []
        for n in 0..<600 {
            let key = store.mint(providerID: "p\(n)", family: "edit", sessionID: "s")
            keys.append(key)
            store.update(key, sessionID: "s") {
                $0.diff = CodeDiffCard(path: "f\(n).txt", hunks: [hunk], added: 1, removed: 1, truncated: false,
                                       revisionAfter: 1, state: .applied)
            }
        }
        // The oldest call has an approval still waiting: it stays.
        store.update(keys[0], sessionID: "s") {
            $0.approval = CodeApprovalCard(request: CodeApprovalRequest(toolUseID: "p0", kind: .shell([.unparsed]), detail: "x", cardID: keys[0]))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("cards.json").path),
                       "nothing written during the burst")
        await store.flush()
        XCTAssertEqual(store.savesOnMainForTests, 0, "written off the main thread")
        let reloaded = CodeCardStore(folder: folder)
        XCTAssertLessThanOrEqual(reloaded.records.count, CodeCardStore.maxRecords + 1)
        XCTAssertNotNil(reloaded.record(keys[0]), "the waiting approval's record stays")
        XCTAssertNil(reloaded.record(keys[1]), "the oldest others go")
        XCTAssertNotNil(reloaded.record(keys[599]))
        XCTAssertEqual(reloaded.record(keys[599])?.diff?.hunks.count, 1, "the newest keep their details")
        XCTAssertEqual(reloaded.record(keys[500])?.diff?.hunks.count, 1)
        let old = try XCTUnwrap(reloaded.record(keys[300])?.diff)
        XCTAssertTrue(old.hunks.isEmpty, "older diff cards lose their details")
        XCTAssertEqual(old.detailsDropped, true)
        XCTAssertFalse(old.hasHunks)
    }
}

// MARK: - Pixels

extension CodeFinalFixTests {
    /// `view` drawn at `width` in light mode, right to left (Arabic).
    private static func image(_ view: some View, width: CGFloat, rtl: Bool = true) throws -> CGImage {
        let renderer = ImageRenderer(content: view
            .frame(width: width)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: rtl ? "ar" : "en"))
            .environment(\.colorScheme, .light)
            .background(Color.white))
        renderer.scale = 1
        return try XCTUnwrap(renderer.cgImage)
    }

    private static func pixels(_ cg: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let context = CGContext(data: &data, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return data
    }

    /// The mean x of the dark (ink) pixels, or nil when there are none.
    static func inkCenter(_ view: some View, width: CGFloat) throws -> CGFloat? {
        let cg = try image(view, width: width)
        let data = pixels(cg)
        var sum = 0, count = 0
        for y in 0..<cg.height {
            for x in 0..<cg.width {
                let i = (y * cg.width + x) * 4
                let lum = 0.299 * Double(data[i]) + 0.587 * Double(data[i + 1]) + 0.114 * Double(data[i + 2])
                if lum < 70 { sum += x; count += 1 }
            }
        }
        return count == 0 ? nil : CGFloat(sum) / CGFloat(count)
    }

    /// The mean x of the green (added) and the red (removed) pixels.
    static func countsCenters(_ view: some View, width: CGFloat) throws -> (CGFloat?, CGFloat?) {
        let cg = try image(view, width: width)
        let data = pixels(cg)
        var green = (0, 0), red = (0, 0)
        for y in 0..<cg.height {
            for x in 0..<cg.width {
                let i = (y * cg.width + x) * 4
                let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2])
                if g > r + 15, g > b + 30, g < 200 { green.0 += x; green.1 += 1 }
                if r > g + 60, r > b + 60 { red.0 += x; red.1 += 1 }
            }
        }
        return (green.1 == 0 ? nil : CGFloat(green.0) / CGFloat(green.1), red.1 == 0 ? nil : CGFloat(red.0) / CGFloat(red.1))
    }

    /// How many pixels are close to the light-mode ember.
    static func emberPixels(_ view: some View) throws -> Int {
        let cg = try image(view, width: 320, rtl: false)
        let data = pixels(cg)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(SenkoColor.ember).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        var count = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            let dr = abs(CGFloat(data[i]) / 255 - r), dg = abs(CGFloat(data[i + 1]) / 255 - g), db = abs(CGFloat(data[i + 2]) / 255 - b)
            if dr < 0.12, dg < 0.12, db < 0.12 { count += 1 }
        }
        return count
    }

    /// The prompt without the clock line main's prompt closes with (`AgentPrompt.runtime`), so the memory line before it
    /// can be checked as the prompt's own closing text.
    private func withoutClock(_ prompt: String) -> String {
        guard let range = prompt.range(of: "\n\nApproximate local time: ", options: .backwards) else { return prompt }
        return String(prompt[..<range.lowerBound])
    }
}
