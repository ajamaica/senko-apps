import XCTest
@testable import Senko

/// A Code project's own chat on the shared editor chat (Phase 3 Task 1): the project's `DocumentRef` (kind "code", the
/// folder's id), one chat per project through `ViewModelCache`, rows in the chat list and search like any document chat,
/// the row's look, the chat-list route back to the project on Senko, settings in app data, the prompt section, the
/// per-request note (fresh, never saved), and the chat staying attached for the life of the workspace.
/// Android twin: code/senko/CodeEditorHostTest.kt.
@MainActor
final class CodeEditorHostTests: XCTestCase {
    private typealias S = AgentScript
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!
    private var coordinator: CodeCoordinator!
    private var models: [CodeWorkspaceModel] = []
    private var harness: AgentLoopHarness?
    private let sessions = SharedSessionFixture()

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeEditorHostTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
        coordinator = CodeCoordinator(store: store)
    }

    override func tearDown() async throws {
        for model in models { await model.close(answered: true) }
        models = []
        EditorDocumentCatalog.reset()
        await sessions.cleanUp()
        await harness?.stop()
        harness = nil
        await coordinator.closeAll()
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: Fixtures

    /// A library project `name` holding `files` (relative path: text).
    private func project(_ name: String = "Demo", _ files: [String: String] = [:]) async throws -> CodeRecent {
        let recent = try await coordinator.create(name: name)
        for (rel, text) in files {
            let url = store.library.appendingPathComponent(name).appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return recent
    }

    /// The project's workspace, loaded, with its Senko chat opened on `loadVM`.
    private func workspace(_ recent: CodeRecent, loadVM: ((DocumentRef) async -> AIChatViewModel)? = nil,
                           open path: String? = nil) async throws -> (CodeWorkspaceModel, CodeEditorHost) {
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: .seconds(60))
        models.append(model)
        model.senkoLoadVM = loadVM
        await model.load()
        if let path { await model.open(path) }
        let host = try XCTUnwrap(model.senko, "the workspace makes the project's host when it opens")
        await model.senkoOpening?.value
        return (model, host)
    }

    /// The harness's scripted chat, which every workspace's host attaches to.
    private func scripted() async -> AgentLoopHarness {
        let h = AgentLoopHarness()
        await h.start()
        harness = h
        return h
    }

    private func texts(_ message: AgentMessage) -> [String] {
        message.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }
    }

    /// The context note the request carried on its last user message.
    private func note(_ request: ScriptedAgentProvider.Request) -> String? {
        request.messages.last { $0.role == .user }.flatMap { texts($0).first { $0.contains(EditorContextNote.open) } }
    }

    private func folderList(_ name: String) throws -> [String] {
        let root = store.library.appendingPathComponent(name)
        let walk = FileManager.default.enumerator(atPath: root.path)
        return (walk?.allObjects as? [String] ?? []).sorted()
    }

    // MARK: Identity

    /// Kind "code", the project's id (uppercase uuid), its title as the name; a rename keeps the id and gives the new name.
    func testDocumentRefIsKindCodeWithProjectID() async throws {
        let recent = try await project("Demo")
        let project = CodeProject(recent: recent, hostRoot: store.library.appendingPathComponent("Demo"))
        XCTAssertEqual(CodeEditorHost.kind, "code")
        XCTAssertEqual(project.documentRef.kind, "code")
        XCTAssertEqual(project.documentRef.id, recent.id.raw.uuidString)
        XCTAssertEqual(project.documentRef.name, "Demo")
        XCTAssertEqual(project.guestRoot, "/var/senko/shared/Code/Demo")

        try await coordinator.renameProject(recent.id, to: "Renamed")
        let recents = try await coordinator.recents()
        let renamed = try XCTUnwrap(recents.first { $0.id == recent.id })
        let after = CodeProject(recent: renamed, hostRoot: store.library.appendingPathComponent("Renamed"))
        XCTAssertEqual(after.documentRef, project.documentRef, "a rename keeps the identity")
        XCTAssertEqual(after.documentRef.name, "Renamed", "and refreshes the name")
        XCTAssertEqual(after.guestRoot, "/var/senko/shared/Code/Renamed")

        let outside = CodeRecent(id: CodeProjectID(), title: "Outside", location: .bookmark(Data()), lastOpened: .now, isGit: false)
        XCTAssertNil(CodeProject(recent: outside, hostRoot: base).guestRoot, "the runtime can't see a bookmarked folder")

        let (_, host) = try await workspace(renamed, loadVM: { _ in AIChatViewModel() })
        XCTAssertEqual(host.documentRef, after.documentRef)
        XCTAssertEqual(host.documentRef.name, "Renamed")
        XCTAssertEqual(host.chat.ref, host.documentRef)
        XCTAssertEqual(host.tools.map(\.name), ["file_read", "file_write", "file_edit", "file_search", "file_delete", "git_status",
                                                "git_diff", "git_commit", "git_push", "github_pr_create", "github_checks",
                                                "build_machine_run", "lsp_diagnostics", "lsp_definition", "lsp_references"])
        let refused = await host.handle(name: "senko_unknown", argumentsJSON: "{}")
        XCTAssertFalse(refused.success, "a call to a tool Code doesn't list is refused")
        XCTAssertEqual(host.project.hostRoot.standardizedFileURL, store.library.appendingPathComponent("Renamed").standardizedFileURL)
    }

    /// One view model per project, however it is looked up; no row until the first send, then one row with the project's
    /// ref and title; another project has its own chat.
    func testOneChatPerProject() async throws {
        let load = ScriptedEditorChatProvider.loadVM(mode: "YES", app: "code", displayName: "Code") { _ in
            ScriptedEditorTurns.say(["ok"])
        }
        let first = try await project("Alpha-\(UUID().uuidString.prefix(6))")
        let (_, host) = try await workspace(first, loadVM: load)
        let ref = host.documentRef
        let vm = try XCTUnwrap(host.chat.vm)
        let again = await ViewModelCache.shared.vm(for: ref)
        XCTAssertTrue(vm === again, "the chat screen and the Senko tab share one view model")
        XCTAssertTrue(vm.editorHost === host)
        let before = await ChatStore.shared.newestSession(for: ref)
        XCTAssertNil(before, "no row until the first send")

        let sid = await vm.ensureSessionReturningId()
        sessions.adopt(sid)
        let row = await ChatStore.shared.newestSession(for: ref)
        XCTAssertEqual(row?.id, sid)
        XCTAssertEqual(row?.documentRef, ref)
        XCTAssertEqual(row?.title, first.title, "titled after the project")
        let found = await ViewModelCache.shared.vm(for: ref)
        XCTAssertTrue(found === vm)

        let second = try await project("Beta-\(UUID().uuidString.prefix(6))")
        let (_, other) = try await workspace(second, loadVM: load)
        XCTAssertNotEqual(other.documentRef, ref)
        XCTAssertFalse(try XCTUnwrap(other.chat.vm) === vm, "another project has its own chat")
    }

    /// A Code chat is an ordinary chat-list row: listed, and found by search.
    func testCodeChatsAppearInListAndSearch() async throws {
        let name = "Zephyr-\(UUID().uuidString.prefix(8))"
        let recent = try await project(name)
        let (_, host) = try await workspace(recent)
        let vm = try XCTUnwrap(host.chat.vm)
        let sid = await vm.ensureSessionReturningId()
        sessions.adopt(sid)
        let word = "quokka\(UUID().uuidString.prefix(6))"
        await sessions.append([RawMessage(id: UUID().uuidString, sessionId: sid, role: .user,
                                          parts: [.text("rename the \(word) helper")], createdAt: Date())])

        let listed = await ChatStore.shared.listSessions()
        XCTAssertEqual(listed.first { $0.id == sid }?.documentRef?.kind, "code")
        let byTitle = await ChatStore.shared.searchSessions(query: name)
        XCTAssertTrue(byTitle.contains { $0.session.id == sid }, "search finds it by the project's name")
        let byWord = await ChatStore.shared.searchSessions(query: word)
        XCTAssertTrue(byWord.contains { $0.session.id == sid }, "and by what was said in it")
    }

    func testRowLooksLikeCode() {
        XCTAssertEqual(DocumentSessionRow.symbol(for: "code"), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(DocumentSessionRow.appName(for: "code").key, "Code (app name)")
        XCTAssertEqual(DocumentSessionRow.symbol(for: "mystery"), "doc")
        XCTAssertEqual(DocumentSessionRow.appName(for: "mystery").key, "Docs", "unknown kinds still read as Docs")
    }

    // MARK: The chat list's route

    /// A "code" row opens its project (by id, renamed too) on Senko's panel; an id with no project says no, so the row
    /// opens as a plain chat.
    func testCatalogOpensProjectOrFallsBack() async throws {
        let recent = try await project("Routed", ["a.txt": "a"])
        // The project was left in the Code mode.
        try await coordinator.saveState(CodeProjectState(tabs: [], activeTab: nil, phoneTab: CodePhoneTab.code.rawValue), for: recent.id)
        let ref = CodeProject(recent: recent, hostRoot: base).documentRef

        CodeEditorDocuments.register()
        XCTAssertEqual(EditorDocumentCatalog.stubTools(for: "code").map(\.name), CodeAgentTools.stubDefinitions.map(\.name))
        XCTAssertFalse(EditorDocumentCatalog.open(DocumentRef(kind: "code", id: UUID().uuidString, name: "Gone")),
                       "the app's store has no such project")

        var shown: [URL] = []
        XCTAssertTrue(CodeEditorDocuments.open(ref, store: store) { shown.append($0) })
        XCTAssertEqual(shown.map(\.lastPathComponent), ["Routed"], "the library is asked for the project's folder")
        let (model, _) = try await workspace(recent)
        XCTAssertTrue(model.senkoOpen, "the workspace opens on Senko")
        XCTAssertEqual(model.phoneTab, .code, "over the mode it was left in")

        // A project already open goes to Senko in place.
        model.choose(.files)
        shown = []
        XCTAssertTrue(CodeEditorDocuments.open(DocumentRef(kind: "code", id: ref.id, name: "Old name"), store: store) { shown.append($0) })
        XCTAssertTrue(model.senkoOpen)
        XCTAssertEqual(model.phoneTab, .files)
        let attached = await CodeEditorDocuments.openAndAttach(ref, store: store) { shown.append($0) }
        XCTAssertTrue(attached === model.senko, "the ask route gets the project's attached host")

        XCTAssertFalse(CodeEditorDocuments.open(DocumentRef(kind: "code", id: UUID().uuidString, name: "x"), store: store) { shown.append($0) })
        XCTAssertFalse(CodeEditorDocuments.open(DocumentRef(kind: "code", id: "not-a-uuid", name: "x"), store: store) { shown.append($0) })
        XCTAssertFalse(CodeEditorDocuments.open(DocumentRef(kind: "docs", id: ref.id, name: "x"), store: store) { shown.append($0) })
        XCTAssertTrue(shown.isEmpty)
        let none = await CodeEditorDocuments.openAndAttach(DocumentRef(kind: "code", id: UUID().uuidString, name: "x"), store: store) { _ in }
        XCTAssertNil(none)
    }

    // MARK: Settings

    func testSettingsLiveInAppDataNotTheProject() async throws {
        let recent = try await project("Settled", ["README.md": "# Settled\n"])
        let files = try folderList("Settled")
        let settings = CodeProjectSettingsStore(root: store.appData)
        XCTAssertEqual(settings.settings(recent.id), CodeProjectSettings())

        settings.update(recent.id) { $0.trustedBuildMachines.insert("mac-studio") }
        let file = store.appData.appendingPathComponent(recent.id.raw.uuidString).appendingPathComponent("senko.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "senko.json is in app data, beside state.json")
        XCTAssertEqual(try folderList("Settled"), files, "nothing is written in the project folder")
        XCTAssertEqual(CodeProjectSettingsStore(root: store.appData).settings(recent.id).trustedBuildMachines, ["mac-studio"],
                       "kept across launches")
        let json = try String(contentsOf: file, encoding: .utf8)
        // Schema 2 (Phase 4): commit identity, remotes and run commands joined the file.
        XCTAssertTrue(json.contains("\"schema\":2"), json)

        // Phase 2's forget drops the project's app-data folder, settings with it.
        try await coordinator.forget(recent.id)
        settings.forget(recent.id)
        XCTAssertEqual(settings.settings(recent.id), CodeProjectSettings())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: Prompt

    /// The section is the shared text (one file for both apps) with the project's name and root.
    func testPromptMatchesTheSharedFixture() throws {
        // src/ios/SenkoTests/Code/this file → src/shared/code/senko/code-prompt.txt.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/code/senko/code-prompt.txt")
        let fixture = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .newlines)
        let recent = CodeRecent(id: CodeProjectID(), title: "Demo", location: .library(name: "Demo"), lastOpened: .now, isGit: false)
        let project = CodeProject(recent: recent, hostRoot: base)
        XCTAssertEqual(CodePrompt.section(project: project),
                       fixture.replacingOccurrences(of: "<title>", with: "Demo")
                           .replacingOccurrences(of: "<guestRoot>", with: "/var/senko/shared/Code/Demo"))
        let outside = CodeProject(recent: CodeRecent(id: CodeProjectID(), title: "Outside", location: .bookmark(Data()),
                                                     lastOpened: .now, isGit: false), hostRoot: base)
        XCTAssertTrue(CodePrompt.section(project: outside).hasPrefix("You are working in the Code project \"Outside\". The user sees"))
    }

    /// The system prompt carries Code's section while the project's host is attached, never after, and Apple's compact
    /// prompt leaves it out.
    func testPromptSectionIsTheHostsOnly() async throws {
        let h = await scripted()
        h.seedUserTurn()
        let recent = try await project("Prompted")
        let (model, host) = try await workspace(recent, loadVM: { _ in h.vm })
        XCTAssertTrue(h.vm.editorHost === host)
        // A test library: the runtime can't see it, so the prompt says there is no shell.
        let section = CodePrompt.section(project: host.project, shellAvailable: false)
        XCTAssertEqual(host.promptSection, section)

        do {
            let apple = ProviderGraph.instance("Apple")
            let entry = ProviderGraph.entry(apple, model: AppleAI.localID)
            let group = ProviderGraph.group("Apple", members: [entry])
            let swap = SharedProviderConfigSwap(ProviderGraph.config(instances: [apple], entries: [entry], groups: [group], primary: group.id))
            defer { swap.restore() }
            XCTAssertNil(h.vm.editorPromptFragment(), "Apple's compact prompt has no editor section")
        }

        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        XCTAssertTrue(try XCTUnwrap(h.provider.requests.last?.systemPrompt).contains(section))

        await model.close(answered: true)
        XCTAssertNil(h.vm.editorHost)
        h.seedUserTurn("again")
        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        try await h.vm.runAgentLoop()
        let after = try XCTUnwrap(h.provider.requests.last?.systemPrompt)
        XCTAssertFalse(after.contains(section), "the section goes with the host")
        XCTAssertTrue(after.contains("which isn't open right now"))
    }

    // MARK: Context note

    /// Each request carries the note as it is now (a moved cursor gives a new note); the saved user message has the
    /// typed text and "About: …", never the note; a long selection is cut to 4,000 characters plus the marker.
    func testContextNoteIsFreshAndNeverSaved() async throws {
        try requireEnglishStrings()
        let h = await scripted()
        h.vm.kernelStatus = .booted
        let line = String(repeating: "x", count: 49)
        let big = Array(repeating: line, count: 200).joined(separator: "\n")
        let recent = try await project("Noted", ["Sources/big.swift": big, "README.md": "# Noted\n"])
        let (model, host) = try await workspace(recent, loadVM: { _ in h.vm })
        await model.open("README.md")
        await model.open("Sources/big.swift")
        XCTAssertEqual(host.state.contextLine, "big.swift · line 1")

        // The whole file selected, put on the chip.
        let index = try XCTUnwrap(model.activeIndex)
        model.tabSet[index].selections = [CodeSel(anchor: CodePos(line: 0, col: 0), head: CodePos(line: 199, col: 49))]
        let chip = try XCTUnwrap(CodeContext.selection(in: model))
        XCTAssertEqual(chip.kind, .selection)
        XCTAssertEqual(chip.label, "big.swift:1–200")
        XCTAssertEqual(chip.range, 1...200)
        host.setChip(chip)
        XCTAssertEqual(host.state.chip?.label, "big.swift:1–200")

        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        h.vm.inputText = EditorChatSend.outgoingText("tidy this", chip: host.state.chip)
        h.vm.send()
        let first = await h.waitUntil(timeout: 20) { !h.vm.isProcessing && h.provider.requests.count == 1 }
        XCTAssertTrue(first)

        // The cursor moves; the chip goes (its ✕).
        model.tabSet[index].selections = [CodeSel(caret: CodePos(line: 4, col: 0))]
        host.state.onRemoveChip()
        XCTAssertNil(host.state.chip)
        h.provider.script(.reply(S.text("ok") + [S.endTurn]))
        h.vm.inputText = "and now?"
        h.vm.send()
        let second = await h.waitUntil(timeout: 20) { !h.vm.isProcessing && h.provider.requests.count == 2 }
        XCTAssertTrue(second)

        let one = try XCTUnwrap(note(h.provider.requests[0]))
        let two = try XCTUnwrap(note(h.provider.requests[1]))
        XCTAssertNotEqual(one, two, "each request has the note as it is then")
        XCTAssertTrue(one.contains("Project: Noted at /var/senko/shared/Code/Noted"), one)
        XCTAssertTrue(one.contains("Open file: Sources/big.swift, line 200 of 200"), one)
        XCTAssertTrue(one.contains("Other open files: README.md"), one)
        XCTAssertTrue(one.contains("Selected: Sources/big.swift:1-200\n```swift\n"), one)
        let fenced = try XCTUnwrap(one.components(separatedBy: "```swift\n").last?.components(separatedBy: "\n```").first)
        XCTAssertEqual(fenced.count, CodeContext.maxSelectionChars + "…[cut]".count)
        XCTAssertTrue(fenced.hasSuffix("…[cut]"))
        XCTAssertTrue(two.contains("Open file: Sources/big.swift, line 5 of 200"), two)
        XCTAssertFalse(two.contains("Selected:"), "the chip line goes with the chip")

        let rows = await h.rows()
        let users = rows.filter { $0.role == .user }.map { row in
            row.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined()
        }
        XCTAssertEqual(users.suffix(2), ["tidy this\n\n" + EditorChatSend.aboutLine("big.swift:1–200"), "and now?"])
        XCTAssertFalse(rows.flatMap(\.parts).contains { part in
            if case .text(let t) = part { return t.contains(EditorContextNote.open) || t.contains("Open file:") }
            return false
        }, "the note is never saved")
    }

    // MARK: Lifetime

    /// Switching phone tabs never detaches; the app going to the background detaches and coming back reattaches; closing
    /// the workspace detaches and stops a running turn.
    func testFailedLoadLetsTheChatGo() async throws {
        let h = await scripted()
        let recent = try await project("Failing", ["a.txt": "a"])
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: .seconds(60))
        models.append(model)
        model.senkoLoadVM = { _ in h.vm }
        var attachedDuringLoad = false
        model.loadPausedForTests = {
            await model.senkoOpening?.value
            attachedDuringLoad = h.vm.editorHost != nil
        }
        model.loadFailureForTests = CodeFailure.notOpen
        await model.load()
        XCTAssertTrue(attachedDuringLoad, "Senko was attached before the failure")
        XCTAssertNotNil(model.error)
        XCTAssertNil(model.senko, "a failed load keeps no host")
        XCTAssertNil(h.vm.editorHost, "and leaves nothing attached to the chat")
        XCTAssertNil(CodeEditorHost.live(recent.id), "nor in the chat list's registry")
        await model.scenePhaseChanged(.background)
        await model.scenePhaseChanged(.active)
        XCTAssertNil(h.vm.editorHost, "coming back to the foreground doesn't attach it again")
    }

    func testWorkspaceKeepsChatAttached() async throws {
        let h = await scripted()
        h.vm.kernelStatus = .booted
        let recent = try await project("Kept", ["a.txt": "a"])
        let (model, host) = try await workspace(recent, loadVM: { _ in h.vm })
        XCTAssertTrue(host.chat.isOpen)
        for tab in CodePhoneTab.allCases {
            model.choose(tab)
            XCTAssertTrue(h.vm.editorHost === host, "attached on \(tab)")
        }

        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        await model.scenePhaseChanged(.background)
        XCTAssertFalse(host.chat.isOpen)
        XCTAssertNil(h.vm.editorHost)
        await model.scenePhaseChanged(.active)
        await model.senkoOpening?.value
        XCTAssertTrue(host.chat.isOpen, "back from the background: attached again")
        XCTAssertTrue(h.vm.editorHost === host)

        h.provider.script(.stall([]))
        h.vm.inputText = "rename everything"
        h.vm.send()
        let started = await h.waitUntil(timeout: 20) { h.provider.requests.count >= 1 }
        XCTAssertTrue(started)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(h.vm.isProcessing)

        await model.close(answered: true)
        XCTAssertFalse(host.chat.isOpen)
        XCTAssertNil(h.vm.editorHost)
        let stopped = await h.waitUntil(timeout: 20) { !h.vm.isProcessing }
        XCTAssertTrue(stopped, "closing the workspace stops the turn")
        XCTAssertNil(CodeEditorHost.live(recent.id), "a closed workspace's host is no longer found")
    }
}
