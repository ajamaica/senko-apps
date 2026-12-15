import XCTest
@testable import Senko

/// Code's project tools on a real engine (Phase 3 Task 5): file_read sees the live buffer and its revision, file_edit and
/// file_write go through the engine as one undo step and refuse an old revision, paths outside the project and git's own
/// files are refused, file_search and file_delete exist, the tool list with the host attached, the stubs without it, and
/// the override holding with Apple's compact prompt. Android twin: code/senko/CodeAgentToolsTest.kt.
@MainActor
final class CodeAgentToolsTests: XCTestCase {
    private typealias S = AgentScript
    private var fx: CodeSenkoFixture!
    private var harness: AgentLoopHarness?

    override func setUp() async throws {
        fx = try CodeSenkoFixture(name: "CodeAgentToolsTests", guestVisible: false)
    }

    override func tearDown() async throws {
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

    /// The `revision=N` a tool answer carries.
    private func revision(_ text: String) -> UInt64? {
        guard let range = text.range(of: #"revision=(\d+)"#, options: .regularExpression) else { return nil }
        return UInt64(text[range].dropFirst("revision=".count))
    }

    private func results(_ vm: AIChatViewModel, id: String) -> [String] {
        vm.agentHistory.flatMap(\.parts).compactMap { part -> String? in
            if case .toolResult(let toolID, _, let content, _, _, _, _, _) = part, toolID == id { return content }
            return nil
        }
    }

    // MARK: Revisions

    /// An old revision writes nothing: `stale_revision` with a fresh one, buffer and disk as they were.
    func testStaleRevisionWritesNothing() async throws {
        let recent = try await fx.project("Stale", ["a.txt": "one\ntwo\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let read = await call(host, "file_read", ["path": "a.txt"])
        XCTAssertTrue(read.success, read.text)
        let r = try XCTUnwrap(revision(read.text), read.text)

        // The person types in the editor: r + 1.
        let index = try XCTUnwrap(model.activeIndex)
        let tab = model.tabs[index]
        let typed = try host.session.command(CodeCommandRequest(buffer: tab.buffer, revision: tab.revision,
                                                                selections: [CodeSel(caret: CodePos(line: 0, col: 0))],
                                                                command: .insert("x")))
        XCTAssertEqual(typed.revision, tab.revision + 1)
        let before = try host.session.wholeText(buffer: tab.buffer)
        // Task 7: typing within 10 s, or unsaved, makes an edit wait as a suggestion. The typing here is saved and past
        // the window, so the read token is what is checked.
        let session = host.session, buffer = tab.buffer
        _ = try await CodeWorkspaceModel.offMain { try session.save(buffer: buffer, force: true) }.get()
        host.pending.now = { .now + .seconds(60) }

        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "TWO", "revision": Int(r)])
        XCTAssertFalse(edit.success)
        XCTAssertTrue(edit.text.hasPrefix("stale_revision"), edit.text)
        let fresh = try XCTUnwrap(revision(edit.text), edit.text)
        XCTAssertNotEqual(fresh, r, "a new revision for the text as it is now")
        XCTAssertEqual(try host.session.wholeText(buffer: tab.buffer), before, "the buffer is unchanged")
        XCTAssertEqual(try host.session.info(buffer: tab.buffer).revision, tab.revision + 1)
        XCTAssertEqual(fx.text(recent, "a.txt"), "xone\ntwo\n", "nothing of Senko's reached the disk")

        let write = await call(host, "file_write", ["path": "a.txt", "content": "gone", "revision": Int(r)])
        XCTAssertTrue(write.text.hasPrefix("stale_revision"), write.text)
        XCTAssertEqual(fx.text(recent, "a.txt"), "xone\ntwo\n")
        XCTAssertEqual(try host.session.wholeText(buffer: tab.buffer), before)

        // The fresh revision works, and so does no revision at all (Apple's compact prompt sends none).
        let retried = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "TWO", "revision": Int(fresh)])
        XCTAssertTrue(retried.success, retried.text)
        XCTAssertEqual(fx.text(recent, "a.txt"), "xone\nTWO\n")
        let unknown = await call(host, "file_write", ["path": "a.txt", "content": "x", "revision": 12345])
        XCTAssertTrue(unknown.text.hasPrefix("stale_revision"), "an unknown revision is stale: \(unknown.text)")
    }

    /// I1: a file no tab holds. The engine starts every buffer at revision 0, so only Senko's read token tells an old
    /// read from a new one: a change on disk after the read makes the old revision stale.
    func testTablessFileChangedOnDiskIsStale() async throws {
        let recent = try await fx.project("Tabless", ["a.txt": "one\n"])
        let (_, host) = try await fx.workspace(recent)
        let read = await call(host, "file_read", ["path": "a.txt"])
        let r = try XCTUnwrap(revision(read.text), read.text)
        try Data("changed on disk\n".utf8).write(to: fx.root(recent).appendingPathComponent("a.txt"))
        let write = await call(host, "file_write", ["path": "a.txt", "content": "stale text\n", "revision": Int(r)])
        XCTAssertTrue(write.text.hasPrefix("stale_revision"), write.text)
        XCTAssertEqual(fx.text(recent, "a.txt"), "changed on disk\n", "the disk is untouched")
        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "changed", "new_string": "x", "revision": Int(r)])
        XCTAssertTrue(edit.text.hasPrefix("stale_revision"), edit.text)

        // The happy path: read again, write with that revision.
        let again = await call(host, "file_read", ["path": "a.txt"])
        let current = try XCTUnwrap(revision(again.text))
        XCTAssertNotEqual(current, r)
        let ok = await call(host, "file_write", ["path": "a.txt", "content": "new\n", "revision": Int(current)])
        XCTAssertTrue(ok.success, ok.text)
        XCTAssertEqual(fx.text(recent, "a.txt"), "new\n")
    }

    /// I1: a tab closed and opened again starts its engine revision over; the old read is still stale after a change.
    func testReopenedTabKeepsAnOldRevisionStale() async throws {
        let recent = try await fx.project("Reopen", ["a.txt": "one\n"])
        let (model, host) = try await fx.workspace(recent, open: ["a.txt"])
        let read = await call(host, "file_read", ["path": "a.txt"])
        let r = try XCTUnwrap(revision(read.text))
        let id = try XCTUnwrap(model.activeTab)
        await model.removeTab(id)
        try Data("two\n".utf8).write(to: fx.root(recent).appendingPathComponent("a.txt"))
        await model.open("a.txt")
        let edit = await call(host, "file_edit", ["path": "a.txt", "old_string": "two", "new_string": "three", "revision": Int(r)])
        XCTAssertTrue(edit.text.hasPrefix("stale_revision"), edit.text)
        XCTAssertEqual(fx.text(recent, "a.txt"), "two\n")
    }

    /// An edit of a file open in the editor: the buffer's revision moves by one, the tab follows, the file is saved, and
    /// one engine undo takes it back.
    func testEditGoesThroughEngineAsOneUndoStep() async throws {
        let recent = try await fx.project("Undo", ["src/a.swift": "let a = 1\nlet b = 2\nlet c = 3\n"])
        let (model, host) = try await fx.workspace(recent, open: ["src/a.swift"])
        let index = try XCTUnwrap(model.activeIndex)
        let tab = model.tabs[index]
        let r = tab.revision
        let first = await call(host, "file_read", ["path": "src/a.swift"])
        let token = try XCTUnwrap(revision(first.text))

        let edit = await call(host, "file_edit", ["path": "src/a.swift", "old_string": "let", "new_string": "var",
                                                   "replace_all": true, "revision": Int(token)])
        XCTAssertTrue(edit.success, edit.text)
        XCTAssertNotNil(revision(edit.text))
        XCTAssertEqual(model.tabs[index].revision, r + 1, "the tab took the engine's revision")
        XCTAssertFalse(model.tabs[index].dirty, "saved")
        XCTAssertEqual(fx.text(recent, "src/a.swift"), "var a = 1\nvar b = 2\nvar c = 3\n")
        XCTAssertNil(host.session.lastUserCommand(buffer: tab.buffer), "Senko's edit isn't the person typing")

        let undone = try host.session.undo(buffer: tab.buffer, revision: r + 1)
        XCTAssertEqual(try host.session.wholeText(buffer: tab.buffer), "let a = 1\nlet b = 2\nlet c = 3\n", "one undo step")
        model.engineEdited(buffer: tab.buffer, undone)
        XCTAssertEqual(model.tabs[index].revision, undone.revision)
    }

    /// file_read reads the buffer, not the disk: text the person typed and hasn't saved is what Senko sees, with its
    /// revision and kind.
    func testReadSeesUnsavedUserText() async throws {
        let recent = try await fx.project("Unsaved", ["notes.md": "hello\n"])
        let (model, host) = try await fx.workspace(recent, open: ["notes.md"])
        let index = try XCTUnwrap(model.activeIndex)
        let tab = model.tabs[index]
        _ = try host.session.command(CodeCommandRequest(buffer: tab.buffer, revision: tab.revision,
                                                        selections: [CodeSel(caret: CodePos(line: 0, col: 5))],
                                                        command: .insert(" world")))
        XCTAssertNotNil(host.session.lastUserCommand(buffer: tab.buffer), "typing is timed")
        XCTAssertEqual(fx.text(recent, "notes.md"), "hello\n", "not saved yet")
        let read = await call(host, "file_read", ["path": "notes.md"])
        XCTAssertTrue(read.success, read.text)
        XCTAssertTrue(read.text.contains("hello world"), read.text)
        XCTAssertTrue(read.text.contains(" | kind=text]"), read.text)
        XCTAssertNotNil(revision(read.text), read.text)

        // A file no tab has: opened for the read and closed again; a tab's buffer stays open.
        try Data("x\n".utf8).write(to: fx.root(recent).appendingPathComponent("other.txt"))
        let other = await call(host, "file_read", ["path": "other.txt"])
        XCTAssertTrue(other.success, other.text)
        XCTAssertTrue(host.session.editorHolds(buffer: tab.buffer))
        XCTAssertEqual(try host.session.wholeText(buffer: tab.buffer), "hello world\n", "the tab's buffer is still open")
    }

    /// The agent's open never closes a buffer the editor has, even when the editor opened it after the agent did.
    func testAgentNeverClosesTheEditorsBuffer() async throws {
        let recent = try await fx.project("Shared", ["a.txt": "a\n"])
        let (model, host) = try await fx.workspace(recent)
        let agent = try host.session.openForAgent(path: "a.txt")
        await model.open("a.txt")
        let tab = try XCTUnwrap(model.active)
        XCTAssertEqual(tab.buffer, agent.buffer, "one buffer per file")
        host.session.releaseAgent(buffer: agent.buffer)
        XCTAssertNoThrow(try host.session.info(buffer: tab.buffer), "the tab's buffer is still open")
    }

    // MARK: Paths

    /// `../x`, `/etc/hosts` and another guest folder are outside the project for every tool, and nothing is made.
    func testPathsOutsideProjectAreRefused() async throws {
        let recent = try await fx.project("Fenced", ["a.txt": "a\n"])
        let (_, host) = try await fx.workspace(recent)
        let before = try FileManager.default.contentsOfDirectory(atPath: fx.base.path).sorted()
        for path in ["../x", "/etc/hosts", "/var/senko/workspace/a", "src/../../x", "a\u{0}b"] {
            let calls: [(String, [String: Any])] = [
                ("file_read", ["path": path]),
                ("file_write", ["path": path, "content": "x"]),
                ("file_edit", ["path": path, "old_string": "a", "new_string": "b"]),
                ("file_search", ["pattern": "a", "include": [path]]),
                ("file_delete", ["path": path]),
            ]
            for (name, args) in calls {
                let result = await call(host, name, args)
                XCTAssertFalse(result.success, "\(name) \(path)")
                XCTAssertTrue(result.text.hasPrefix("outside_project"), "\(name) \(path): \(result.text)")
            }
        }
        XCTAssertNil(host.agentTools.broker.current, "nothing was asked")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fx.base.path).sorted(), before, "nothing was made")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fx.root(recent).path).sorted(), ["a.txt"])

        // Absolute under the guest root is the project.
        let guest = try XCTUnwrap(host.project.guestRoot)
        let inside = await call(host, "file_read", ["path": guest + "/a.txt"])
        XCTAssertTrue(inside.success, inside.text)
        XCTAssertEqual(host.agentTools.relative(guest), "")
        XCTAssertNil(host.agentTools.relative(guest + "2/a.txt"))
    }

    /// git's own files are never written by the file tools, by name or through a link; reading a protected one (its
    /// config) is refused by the engine too.
    func testGitInternalsAreNotWritten() async throws {
        let recent = try await fx.project("Gitty", ["a.txt": "a\n", ".git/config": "[core]\n", ".git/hooks/README": "hooks\n"])
        let (_, host) = try await fx.workspace(recent)
        let root = fx.root(recent)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("h").path, withDestinationPath: ".git/hooks")
        // By ruling (Phase 5 Task 10 fix round 1): the engine's open refuses git's protected names, reads included.
        let read = await call(host, "file_read", ["path": ".git/config"])
        XCTAssertFalse(read.success, read.text)
        for (name, args) in [("file_write", ["path": ".git/hooks/pre-commit", "content": "git push"]),
                             ("file_write", ["path": "h/pre-commit", "content": "git push"]),
                             ("file_write", ["path": ".GIT/config", "content": "x"]),
                             ("file_edit", ["path": ".git/config", "old_string": "core", "new_string": "x"]),
                             ("file_delete", ["path": ".git"])] as [(String, [String: Any])] {
            let result = await call(host, name, args)
            XCTAssertTrue(result.text.hasPrefix("git_internal"), "\(name) \(args): \(result.text)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(".git/hooks/pre-commit").path))
        XCTAssertEqual(fx.text(recent, ".git/config"), "[core]\n")
    }

    // MARK: Search and delete

    func testSearchAndDeleteToolsExist() async throws {
        let recent = try await fx.project("Search", [
            ".gitignore": "build/\n",
            "Sources/App.swift": "struct Widget {}\n",
            "Sources/Other.kt": "class Widget\n",
            "build/Gen.swift": "struct Widget {}\n",
            "src/a.swift": "a\n",
        ])
        let (model, host) = try await fx.workspace(recent, open: ["src/a.swift"])
        let found = await call(host, "file_search", ["pattern": "Widget", "include": ["*.swift"]])
        XCTAssertTrue(found.success, found.text)
        XCTAssertEqual(found.text, "Sources/App.swift:1: struct Widget {}", "include filters, ignored build/ is skipped")
        let regex = await call(host, "file_search", ["pattern": "W.dget", "regex": true, "include": "*.kt"])
        XCTAssertEqual(regex.text, "Sources/Other.kt:1: class Widget")
        let none = await call(host, "file_search", ["pattern": "nothing-here"])
        XCTAssertEqual(none.text, "No matches for nothing-here.")

        // Delete asks first; Allow moves it to the trash and the tab goes.
        let task = Task { await self.call(host, "file_delete", ["path": "src/a.swift"], id: "del1") }
        let asked = await waitUntil { host.agentTools.broker.current != nil }
        XCTAssertTrue(asked)
        let current = host.agentTools.broker.current
        XCTAssertEqual(current?.toolUseID, "del1")
        XCTAssertEqual(current?.kind, .deleteFile(path: "src/a.swift"))
        XCTAssertEqual(current?.detail, "src/a.swift")
        XCTAssertNotNil(current?.cardID, "bound to the host's card key (Task 7 fix round 1)")
        host.agentTools.broker.answer(toolUseID: "del1", allow: true)
        let deleted = await task.value
        XCTAssertTrue(deleted.success, deleted.text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fx.root(recent).appendingPathComponent("src/a.swift").path))
        XCTAssertFalse(model.tabs.contains { $0.path == "src/a.swift" }, "its tab closed")
        let names = Set(host.tools.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["file_search", "file_delete"]))
    }

    // MARK: Build machines

    /// Phase 4 Task 10 ruling (2026-11-29): a build machine asks every time, in every project; nothing is remembered,
    /// whatever an older settings file's `trustedBuildMachines` holds. (Phase 3's test asked once per project.)
    func testBuildMachineAsksEveryTime() async throws {
        let settings = CodeProjectSettingsStore(root: fx.base.appendingPathComponent("Settings", isDirectory: true))
        let first = try await fx.project("BuildA")
        let (_, a) = try await fx.workspace(first)
        a.useAgentToolsForTests(clock: ContinuousClock(), settings: settings)
        let mac = BuildMachine(name: "Mac Studio", host: "127.0.0.1", port: 22, user: "me", workFolder: "~/senko-builds")
        settings.update(first.id) { $0.trustedBuildMachines.insert(mac.id.uuidString) }
        var cards = 0
        for round in 0..<3 {
            let id = "b\(round)"
            // The dispatcher mints the call's card key and hands it over as it is (fix wave: never looked up again).
            let minted = a.beginCall(providerID: id, name: "build_machine_run")
            let task = Task { await a.agentTools.requestOncePerProject(buildMachine: mac, command: "make", key: minted) }
            if await waitUntil(timeout: 5, { a.currentCall(providerID: id).flatMap { a.cards.record($0)?.action?.state } == .ready }) {
                cards += 1
                let key = try XCTUnwrap(a.currentCall(providerID: id))
                a.actionCards.decline(key, version: a.cards.record(key)!.action!.version)
            }
            let answer = await task.value
            XCTAssertTrue(answer.contains("declined"), answer)
        }
        XCTAssertEqual(cards, 3, "every call asks")
    }

    // MARK: The chat's tools

    /// With the host attached: Code's three file tools in place of the chat's (with `revision`), its two own tools, each
    /// name once.
    func testToolListWithHost() async throws {
        let h = await scripted()
        h.seedUserTurn()
        let recent = try await fx.project("Listed")
        _ = try await fx.workspace(recent, loadVM: { _ in h.vm })
        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        let request = try XCTUnwrap(h.provider.requests.first)
        let names = request.toolNames
        XCTAssertEqual(names.count, Set(names).count, "each name once: \(names)")
        // Task 6b round 1 (C2): only the project's tools, and the shell when the runtime sees the project (this test
        // store's library it doesn't, so its host has no shell scope and no shell is offered).
        // Phase 4 Task 10 added its seven on purpose; Phase 5 Task 10 its three language-server questions.
        XCTAssertEqual(names, ["file_read", "file_write", "file_edit", "file_search", "file_delete", "git_status", "git_diff",
                               "git_commit", "git_push", "github_pr_create", "github_checks", "build_machine_run",
                               "lsp_diagnostics", "lsp_definition", "lsp_references"])
        for name in ["file_read", "file_write", "file_edit"] {
            let definition = try XCTUnwrap(request.tools.first { $0.name == name })
            XCTAssertTrue(definition.description.contains("project"), "Code's \(name)")
        }
        for name in ["file_write", "file_edit"] {
            XCTAssertNotNil(request.tools.first { $0.name == name }?.parameters["revision"], name)
        }
    }

    /// A Code chat whose project isn't open: file_search and file_delete as stubs ("isn't open"), and no file tools of the
    /// chat's own (Task 6b round 1, C2).
    func testStubsWhenProjectClosed() async throws {
        CodeEditorDocuments.register()
        let h = await scripted()
        h.seedUserTurn()
        h.vm.documentRef = DocumentRef(kind: "code", id: UUID().uuidString, name: "Away")
        h.provider.script(.reply(S.tool("t1", "file_search", ["tool_title": "s", "pattern": "x"]) + [S.toolUse]),
                          .reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        let request = try XCTUnwrap(h.provider.requests.first)
        XCTAssertTrue(request.toolNames.contains("file_search"))
        XCTAssertTrue(request.toolNames.contains("file_delete"))
        for name in ["file_read", "file_write", "file_edit", "shell_execute"] { XCTAssertFalse(request.toolNames.contains(name), name) }
        XCTAssertEqual(results(h.vm, id: "t1"), [AIChatViewModel.editorStubText])
    }

    /// Apple's compact prompt hides the editor surface, but a file_edit on a project file still goes through the engine
    /// (Code's answer, revision + 1), and file_search isn't offered.
    func testOverrideRoutesFileToolsInCompactMode() async throws {
        let h = await scripted()
        h.seedUserTurn()
        let recent = try await fx.project("Compact", ["a.txt": "alpha\n"])
        let (model, host) = try await fx.workspace(recent, loadVM: { _ in h.vm }, open: ["a.txt"])
        let index = try XCTUnwrap(model.activeIndex)
        let r = model.tabs[index].revision
        let guest = try XCTUnwrap(host.project.guestRoot)

        let apple = ProviderGraph.instance("Apple")
        let entry = ProviderGraph.entry(apple, model: AppleAI.localID)
        let group = ProviderGraph.group("Apple", members: [entry])
        let swap = SharedProviderConfigSwap(ProviderGraph.config(instances: [apple], entries: [entry], groups: [group], primary: group.id))
        defer { swap.restore() }
        let provider = h.provider
        h.vm.agentProviderOverride = { _ in provider }

        let tools = h.vm.makeAgentTools()
        XCTAssertFalse(tools.contains { $0.name == "file_search" }, "the editor's own tools are hidden")
        XCTAssertTrue(h.vm.replacedBuiltIn("file_edit"))
        h.provider.script(.reply(S.tool("e1", "file_edit", ["tool_title": "e", "path": guest + "/a.txt",
                                                            "old_string": "alpha", "new_string": "beta"]) + [S.toolUse]),
                          .reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        XCTAssertFalse(try XCTUnwrap(h.provider.requests.first).toolNames.contains("file_search"))
        let answer = try XCTUnwrap(results(h.vm, id: "e1").first)
        XCTAssertTrue(answer.contains("Edited a.txt"), answer)
        XCTAssertEqual(model.tabs[index].revision, r + 1, "through the engine")
        XCTAssertEqual(fx.text(recent, "a.txt"), "beta\n")
    }

    /// The scripted chat (`-codeAskFake YES`) reads and edits README.md through the project now.
    func testScriptedReadmeCallsReachTheProject() async throws {
        let recent = try await fx.project("Scripted", ["README.md": "# Scripted\n"])
        let (_, host) = try await fx.workspace(recent)
        let read = await call(host, "file_read", ["path": "README.md"])
        XCTAssertTrue(read.success, read.text)
        let edit = await call(host, "file_edit", ["path": "README.md", "old_string": "\n", "new_string": "\n\nEdited by Senko.\n"])
        XCTAssertTrue(edit.success, edit.text)
        XCTAssertEqual(fx.text(recent, "README.md"), "# Scripted\n\nEdited by Senko.\n")
    }

    /// Closing the workspace while a host tool's message is open ends it as `.stopped` (Task 1's open check).
    func testClosingTheWorkspaceMidRunEndsStopped() async throws {
        let h = await scripted()
        h.vm.kernelStatus = .booted
        let recent = try await fx.project("Closing", ["a.txt": "a\n"])
        let (model, host) = try await fx.workspace(recent, loadVM: { _ in h.vm })
        h.provider.script(.reply(S.tool("r1", "file_read", ["tool_title": "r", "path": "a.txt"]) + [S.toolUse]), .stall([]))
        h.vm.inputText = "look"
        h.vm.send()
        let second = await h.waitUntil(timeout: 20) { h.provider.requests.count >= 2 }
        XCTAssertTrue(second)
        XCTAssertEqual(host.beginsForTests, 1)
        await model.close(answered: true)
        let ended = await h.waitUntil(timeout: 20) { !host.outcomesForTests.isEmpty }
        XCTAssertTrue(ended)
        XCTAssertEqual(host.outcomesForTests, [.stopped])
    }

    /// Fix round 2: the revision a write answers is for the text Senko made. The person typing while Senko's save is
    /// written makes Senko's next write stale, and what they typed stays.
    func testTypingDuringSenkosSaveMakesTheNextWriteStale() async throws {
        let recent = try await fx.project("SaveRace", ["a.txt": "old\n"])
        let (_, host) = try await fx.workspace(recent, open: ["a.txt"])
        defer { CodeFileTools.beforeSaveForTests = nil }
        let read = await call(host, "file_read", ["path": "a.txt"])
        let r = try XCTUnwrap(revision(read.text))
        let session = host.session
        var typed = false
        CodeFileTools.beforeSaveForTests = { buffer in
            guard !typed else { return }
            typed = true
            let info = try? session.info(buffer: buffer)
            _ = try? session.command(CodeCommandRequest(buffer: buffer, revision: info?.revision ?? 0,
                                                        selections: [CodeSel(caret: CodePos(line: 0, col: 0))],
                                                        command: .insert("Z")))
        }
        let write = await call(host, "file_write", ["path": "a.txt", "content": "new\n", "revision": Int(r)])
        XCTAssertTrue(write.success, write.text)
        XCTAssertTrue(typed, "the person typed during the save")
        let token = try XCTUnwrap(revision(write.text))
        CodeFileTools.beforeSaveForTests = nil
        let buffer = try XCTUnwrap(host.workspace?.tabs.first { $0.path == "a.txt" }?.buffer)
        XCTAssertEqual(try session.wholeText(buffer: buffer), "Znew\n")
        // Past Task 7's typing window and saved, so the read token is what is checked (not the pending rule).
        _ = try await CodeWorkspaceModel.offMain { try session.save(buffer: buffer, force: true) }.get()
        host.pending.now = { .now + .seconds(60) }

        let next = await call(host, "file_write", ["path": "a.txt", "content": "overwrite\n", "revision": Int(token)])
        XCTAssertTrue(next.text.hasPrefix("stale_revision"), "the typing came after Senko's text: \(next.text)")
        XCTAssertEqual(try session.wholeText(buffer: buffer), "Znew\n", "the typing survives")
    }

    /// Links that lead out of the project are refused for every tool, whatever the link points at.
    func testLinksOutOfTheProjectAreRefused() async throws {
        let recent = try await fx.project("Linked", ["a.txt": "a\n"])
        let (_, host) = try await fx.workspace(recent)
        let root = fx.root(recent)
        let outside = fx.base.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("secret\n".utf8).write(to: outside.appendingPathComponent("s.txt"))
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("etc").path, withDestinationPath: "/etc")
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("out").path, withDestinationPath: outside.path)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("dangling").path,
                                                   withDestinationPath: outside.appendingPathComponent("nothing-yet").path)
        let calls: [(String, [String: Any])] = [
            ("file_read", ["path": "etc/hosts"]),
            ("file_read", ["path": "out/s.txt"]),
            ("file_write", ["path": "out/new.txt", "content": "x"]),
            ("file_write", ["path": "out/s.txt", "content": "x"]),
            ("file_write", ["path": "dangling", "content": "x"]),
            ("file_edit", ["path": "out/s.txt", "old_string": "secret", "new_string": "x"]),
            ("file_delete", ["path": "out/s.txt"]),
        ]
        for (name, args) in calls {
            let result = await call(host, name, args)
            XCTAssertTrue(result.text.hasPrefix("outside_project"), "\(name) \(args): \(result.text)")
        }
        XCTAssertNil(host.agentTools.broker.current)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), ["s.txt"])
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("s.txt"), encoding: .utf8), "secret\n")
    }

    /// The app going to the background closes the chat: an approval that waits is denied, even with no run going
    /// (`isProcessing` false), and nothing is deleted.
    func testBackgroundDeniesAWaitingApproval() async throws {
        let recent = try await fx.project("Backgrounded", ["a.txt": "a\n"])
        let vm = AIChatViewModel()
        let (_, host) = try await fx.workspace(recent, loadVM: { _ in vm })
        XCTAssertTrue(vm.editorHost === host)
        XCTAssertFalse(vm.isProcessing)
        let task = Task { await self.call(host, "file_delete", ["path": "a.txt"], id: "bg1") }
        let asked = await waitUntil { host.agentTools.broker.current?.toolUseID == "bg1" }
        XCTAssertTrue(asked)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        let denied = await waitUntil(timeout: 5) { host.agentTools.broker.current == nil }
        XCTAssertTrue(denied, "denied at once, not at the 10-minute timeout")
        if !denied { host.agentTools.broker.denyAll() }
        let result = await task.value
        XCTAssertTrue(result.text.hasPrefix("authorization_denied"), result.text)
        XCTAssertNil(host.agentTools.broker.current)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fx.root(recent).appendingPathComponent("a.txt").path))
    }

    /// A project whose folder the runtime can't see is told so in the prompt (here a test library).
    func testPromptSaysWhenThereIsNoShell() async throws {
        let recent = try await fx.project("NoShell")
        let (_, host) = try await fx.workspace(recent)
        XCTAssertNil(host.agentTools.shellRoot)
        XCTAssertTrue(host.promptSection.contains("shell_execute isn't available for this project"), host.promptSection)
        XCTAssertFalse(host.promptSection.contains("shell_execute runs in the project root"))
    }

    /// Every risk has its line for the person.
    func testEveryRiskExplainsItself() throws {
        try requireEnglishStrings()
        XCTAssertEqual(CodeRisk.allCases.map(\.explanation), [
            "This makes a git commit.", "This pushes to a remote.", "This opens a pull request.", "This deletes files.",
            "This rewrites git history.", "This installs packages.",
            "Senko can’t tell what this command does. Allow it only if you know what it does.",
        ])
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }
}
