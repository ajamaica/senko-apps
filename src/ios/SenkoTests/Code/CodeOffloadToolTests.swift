import XCTest
@testable import Senko

/// `senko-code` in the main chat (Phase 3 Task 9): the main chat's agent lists Code projects, opens one on Senko and
/// hands a task to Senko inside that project's own conversation. The hand-off is a user message in the project's chat
/// and nothing else: the main chat's session, its active id and its history stay as they were, and the project's chat
/// is never reached from a Code conversation's own shell. Android twin: code/senko/CodeOffloadToolTest.kt (Task 10).
@MainActor
final class CodeOffloadToolTests: XCTestCase {
    private typealias S = AgentScript
    private var fx: CodeSenkoFixture!
    private var h: AgentLoopHarness!
    private var savedLevel: Any?
    private var savedEnvironment: CodeOffloadBridge.Environment!
    /// Folders the tool was asked to show (the library's route).
    private var shown: [URL] = []
    private let levelKey = "offloadPermission.senko-code"

    override func setUp() async throws {
        fx = try CodeSenkoFixture(name: "CodeOffloadToolTests", guestVisible: false)
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
        savedLevel = UserDefaults.standard.object(forKey: levelKey)
        savedEnvironment = CodeOffloadBridge.environment
        shown = []
    }

    override func tearDown() async throws {
        CodeOffloadBridge.environment = savedEnvironment
        if let savedLevel { UserDefaults.standard.set(savedLevel, forKey: levelKey) } else { UserDefaults.standard.removeObject(forKey: levelKey) }
        await fx.tearDown()
        fx = nil
        await h.stop()
        h = nil
    }

    // MARK: Fixtures

    /// The tool on the fixture's store; showing a project opens its workspace on the harness's chat (what the library
    /// does in the app).
    private func useFixture(foreground: Bool = true) {
        CodeOffloadBridge.environment = CodeOffloadBridge.Environment(
            coordinator: fx.coordinator, store: fx.store, isForeground: { foreground },
            show: { [weak self] url, _ in
                guard let self else { return }
                shown.append(url)
                Task { @MainActor in
                    guard let recent = try? await self.fx.coordinator.recents().first(where: { self.fx.root($0).lastPathComponent == url.lastPathComponent }) else { return }
                    _ = try? await self.fx.workspace(recent, loadVM: { [h = self.h!] _ in h.vm })
                }
            },
            attachTimeout: .seconds(20))
    }

    private func level(_ value: OffloadPermissionLevel) {
        OffloadPermissionManager.shared.setPermissionLevel(value, for: "senko-code")
    }

    private func call(_ args: [String], session: String? = nil) async -> (exit: Int?, envelope: NSDictionary?, help: String?) {
        let result = await CodeOffloadBridge.execute(args, session: session)
        return (result["exit"] as? Int, result["json"] as? NSDictionary, result["help"] as? String)
    }

    private func code(_ envelope: NSDictionary?) -> String? { (envelope?["error"] as? NSDictionary)?["code"] as? String }
    private func message(_ envelope: NSDictionary?) -> String { (envelope?["error"] as? NSDictionary)?["message"] as? String ?? "" }
    private func data(_ envelope: NSDictionary?) -> NSDictionary? { envelope?["data"] as? NSDictionary }

    private func texts(_ rows: [RawMessage], role: MessageRole = .user) -> [String] {
        rows.filter { $0.role == role }.map { row in
            row.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined()
        }
    }

    private func shell(_ command: String, session: String, backgroundCheck: Bool = false) async throws -> String {
        try await Task.detached { try SandboxKernel.shared.boot() }.value
        await ExecutionCoordinator.shared.mountForSession(session)
        return try await ExecutionCoordinator.shared.execute(sessionId: session, command: command, timeout: 30,
                                                             backgroundCheck: backgroundCheck,
                                                             lineCallback: { @Sendable _ in }, pidCallback: { @Sendable _ in }).output
    }

    // MARK: Help and list

    /// Help is the brief's text, needs no permission (Not Allowed set), and the guest shell reaches it by name.
    func testHelpNeedsNoPermission() async throws {
        useFixture()
        level(.notAllowed)
        XCTAssertEqual(CodeAgentTool.name, "senko-code")
        XCTAssertEqual(CodeAgentTool.help, """
        senko-code — Senko Code projects in /var/senko/shared/Code
          list
          open <project>
          ask <project> --task <text>
        A project is a name from list. ask opens the project in Senko Code and gives the task
        to Senko there, in that project's own conversation, where the user reviews the changes.
        Don't edit project files from this chat. Requires the Code permission. Paste the returned card.
        """)
        for args in [[], ["--help"], ["help"], ["ask", "--help"]] {
            let result = await call(args)
            XCTAssertEqual(result.exit, 0, "\(args)")
            XCTAssertEqual(result.help, CodeAgentTool.help, "\(args)")
        }
        let output = try await shell("senko-code --help 2>&1", session: h.sid)
        XCTAssertTrue(output.contains("senko-code — Senko Code projects in /var/senko/shared/Code"), output)
        XCTAssertNil(OffloadPermissionManager.shared.pendingRequest, "help asks nothing")
    }

    /// Names, paths, last opened and whether a project has a chat; no permission needed; a bookmarked folder says where
    /// it is in plain English; nothing else of the project is read.
    func testListShowsProjects() async throws {
        useFixture()
        level(.notAllowed)
        let alpha = try await fx.project("Alpha", ["secret.txt": "token=abc"])
        let beta = try await fx.project("Beta")
        let ref = DocumentRef(kind: "code", id: beta.id.raw.uuidString, name: beta.title)
        let chat = await ChatStore.shared.createSession(modelId: "t9-model", title: beta.title, documentRef: ref).id
        h.fx.adopt(chat)

        let result = await call(["list"])
        XCTAssertEqual(result.exit, 0)
        let projects = try XCTUnwrap(data(result.envelope)?["projects"] as? [NSDictionary])
        let byName = Dictionary(uniqueKeysWithValues: projects.map { ($0["name"] as? String ?? "", $0) })
        let a = try XCTUnwrap(byName[alpha.title]), b = try XCTUnwrap(byName[beta.title])
        XCTAssertEqual(a["path"] as? String, "/var/senko/shared/Code/" + alpha.title)
        XCTAssertEqual(a["hasChat"] as? Bool, false)
        XCTAssertEqual(b["hasChat"] as? Bool, true, "the project's chat-list row counts")
        XCTAssertNotNil(a["lastOpened"] as? String)
        XCTAssertEqual(Set(a.allKeys as? [String] ?? []), ["name", "path", "lastOpened", "hasChat"], "names and paths only")
        let text = DocsOffloadBridge.outputText(result.envelope ?? [:], compact: true, quiet: false)
        XCTAssertFalse(text.contains("token=abc"), "nothing of the project's files")
        XCTAssertNil(OffloadPermissionManager.shared.pendingRequest)

        // A folder opened from Files has no path in the runtime.
        let outside = fx.base.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        _ = try await fx.coordinator.openFolder(outside)
        let again = await call(["list"])
        let rows = try XCTUnwrap(data(again.envelope)?["projects"] as? [NSDictionary])
        XCTAssertEqual(rows.first { $0["name"] as? String == "Outside" }?["path"] as? String, "(outside Senko's Linux runtime)")
        let extra = await call(["list", "extra"])
        XCTAssertEqual(code(extra.envelope), "invalid_args")
    }

    // MARK: Refusals

    func testUnknownProjectIsNotFound() async throws {
        useFixture()
        level(.bypass)
        let known = try await fx.project("Known")
        for args in [["open", "Nope"], ["ask", "Nope", "--task", "fix it"]] {
            let result = await call(args)
            XCTAssertEqual(code(result.envelope), "not_found", "\(args)")
            XCTAssertTrue(message(result.envelope).contains(known.title), "the message lists the names: \(message(result.envelope))")
        }
        XCTAssertTrue(shown.isEmpty, "nothing opened")
    }

    func testTaskTooLongIsInvalid() async throws {
        useFixture()
        level(.bypass)
        let recent = try await fx.project("Long")
        let long = String(repeating: "a", count: CodeOffloadBridge.maxTaskCharacters + 1)
        XCTAssertEqual(CodeOffloadBridge.maxTaskCharacters, 8_000)
        for args in [["ask", recent.title, "--task", long], ["ask", recent.title, "--task", ""], ["ask", recent.title],
                     ["ask", recent.title, "--task", "x", "--env", "A=B"], ["open", recent.title, "--task", "x"]] {
            let result = await call(args)
            XCTAssertEqual(code(result.envelope), "invalid_args", "\(args.map { $0.prefix(20) })")
        }
        XCTAssertTrue(shown.isEmpty)
        XCTAssertNil(OffloadPermissionManager.shared.pendingRequest, "an invalid call asks nothing")
    }

    /// A senko-wait background check can't open or ask (its permission isn't Allow), and nothing is sent; the guest's
    /// shell refuses it before the tool runs. With the app in the background the tool doesn't open Code either.
    func testAskRefusedInBackground() async throws {
        useFixture()
        level(.askOnce)
        let recent = try await fx.project("Background")
        let output = try await shell("senko-code ask \(recent.title) --task 'fix it'", session: h.sid, backgroundCheck: true)
        XCTAssertTrue(output.contains("authorization_denied"), output)
        XCTAssertTrue(output.contains("background check"), output)
        XCTAssertTrue(shown.isEmpty, "nothing opened")
        XCTAssertNil(OffloadPermissionManager.shared.pendingRequest, "and nothing asked")

        UserDefaults.standard.removeObject(forKey: levelKey)
        let unset = try await shell("senko-code open \(recent.title)", session: h.sid, backgroundCheck: true)
        XCTAssertTrue(unset.contains("authorization_denied"), "an unset level is Ask Once here, not Allow: \(unset)")

        useFixture(foreground: false)
        level(.bypass)
        let away = await call(["ask", recent.title, "--task", "fix it"])
        XCTAssertEqual(code(away.envelope), "busy")
        XCTAssertTrue(shown.isEmpty)
        XCTAssertTrue(h.vm.messages.isEmpty)
    }

    /// Not Allowed: exit 4, authorization_denied; nothing opened, no chat session made for the project.
    func testPermissionDenialWritesNothing() async throws {
        useFixture()
        level(.notAllowed)
        let recent = try await fx.project("Denied")
        let ref = DocumentRef(kind: "code", id: recent.id.raw.uuidString, name: recent.title)
        for args in [["open", recent.title], ["ask", recent.title, "--task", "fix it"]] {
            let result = await call(args)
            XCTAssertEqual(result.exit, 4, "\(args)")
            XCTAssertEqual(code(result.envelope), "authorization_denied", "\(args)")
        }
        XCTAssertTrue(shown.isEmpty)
        XCTAssertNil(CodeEditorHost.live(recent.id))
        let session = await ChatStore.shared.newestSession(for: ref)
        XCTAssertNil(session, "no session created")
        XCTAssertTrue(h.vm.messages.isEmpty)
    }

    // MARK: The hand-off

    /// `ask` opens the project on Senko, then sends the task as one user message in the project's own chat (kind
    /// "code", the chat its row opens) with Code's host attached; the main chat's session and the active id don't
    /// change; the output is a `code-project` card. A second ask while the first runs queues in the project's chat.
    /// The person's draft and attachments in that chat stay theirs.
    func testAskHandsOffToProjectConversation() async throws {
        useFixture()
        level(.bypass)
        // The fixture names it "senko-<8 hex>".
        let recent = try await fx.project("senko", ["README.md": "# senko\n"])
        let ref = DocumentRef(kind: "code", id: recent.id.raw.uuidString, name: recent.title)
        let main = await h.fx.makeSession(title: "Main chat")
        let activeBefore = AIChatViewModel.activeSessionId
        // The project's chat has no session yet: the hand-off makes it, as a first send does.
        h.vm.sessionId = nil
        h.vm.inputText = "my own draft"
        // A card action the person took in the project's chat stays theirs, never in front of the hand-off.
        h.vm.pendingCardActionNotes = ["[Card action: Accept]"]
        h.provider.script(.stall([]))

        let first = await call(["ask", recent.title, "--task", "fix the blank chat"], session: main)
        XCTAssertEqual(first.exit, 0, message(first.envelope))
        XCTAssertEqual(shown.map(\.lastPathComponent), [recent.title], "the project was opened")
        let out = try XCTUnwrap(data(first.envelope))
        XCTAssertEqual(out["status"] as? String, "sent")
        XCTAssertEqual(out["id"] as? String, recent.id.raw.uuidString)
        XCTAssertEqual(out["name"] as? String, recent.title)
        let card = try XCTUnwrap(out["card"] as? String)
        XCTAssertTrue(card.hasPrefix("```code-project\n") && card.hasSuffix("\n```"), card)
        let body = String(card.dropFirst("```code-project\n".count).dropLast("\n```".count))
        let parsed = try XCTUnwrap(CodeProjectCard.parse(body))
        XCTAssertEqual(parsed, CodeProjectCard(id: recent.id.raw.uuidString, name: recent.title, task: "fix the blank chat"))
        XCTAssertEqual(Set(out.allKeys as? [String] ?? []), ["id", "name", "status", "task", "card"],
                       "nothing of the project's files or chat comes back")

        let host = try XCTUnwrap(CodeEditorHost.live(recent.id))
        XCTAssertTrue(h.vm.editorHost === host, "sent with Code's host attached")
        let started = await h.waitUntil(timeout: 20) { h.provider.requests.count >= 1 }
        XCTAssertTrue(started)
        XCTAssertTrue(h.provider.requests[0].toolNames.contains("file_search"), "the request carries Code's tools")
        XCTAssertEqual(h.vm.inputText, "my own draft", "the person's draft stays")
        XCTAssertEqual(h.vm.pendingCardActionNotes, ["[Card action: Accept]"], "and their card notes")
        let stored = await ChatStore.shared.newestSession(for: ref)
        let session = try XCTUnwrap(stored, "the project's chat-list row")
        h.fx.adopt(session.id)
        XCTAssertEqual(session.documentRef?.kind, "code")
        let users = texts(await h.fx.stored(session.id))
        XCTAssertEqual(users.count, 1)
        XCTAssertEqual(users.first, "From the main chat: fix the blank chat")
        XCTAssertTrue(users.first?.hasSuffix("fix the blank chat") == true)

        let mainRows = await h.fx.stored(main)
        XCTAssertTrue(mainRows.isEmpty, "the main chat's own session holds nothing new")
        XCTAssertEqual(AIChatViewModel.activeSessionId, activeBefore, "the active chat doesn't change")
        let mainSession = await ChatStore.shared.getSession(main)
        XCTAssertNil(mainSession?.documentRef, "the main chat stays an ordinary chat")

        // A second ask while the first turn runs waits in the project's chat.
        XCTAssertTrue(h.vm.isProcessing)
        let second = await call(["ask", recent.title, "--task", "and add a test"], session: main)
        XCTAssertEqual(data(second.envelope)?["status"] as? String, "queued")
        XCTAssertEqual(h.vm.promptQueue.map(\.text), ["From the main chat: and add a test"])
        XCTAssertTrue(h.vm.promptQueue.allSatisfy { $0.attachments.isEmpty }, "no attachments ride along")
        XCTAssertEqual(h.provider.requests.count, 1, "nothing ran on the main chat's behalf")
        let mainAfter = await h.fx.stored(main)
        XCTAssertTrue(mainAfter.isEmpty)
    }

    /// `--task --help` is a task; `--help` elsewhere is help.
    func testTaskThatIsHelpIsATask() async throws {
        useFixture()
        level(.bypass)
        XCTAssertFalse(CodeOffloadBridge.wantsHelp(["ask", "p", "--task", "--help"]))
        XCTAssertTrue(CodeOffloadBridge.wantsHelp(["ask", "p", "--help"]))
        XCTAssertTrue(CodeOffloadBridge.wantsHelp(["--help", "--task", "x"]))
        XCTAssertTrue(CodeOffloadBridge.wantsHelp([]))
        let result = await call(["ask", "Nope", "--task", "--help"])
        XCTAssertNil(result.help, "not help")
        XCTAssertEqual(code(result.envelope), "not_found", "it went on as an ask")
    }

    /// The project opened but its chat never attached: `unavailable`, and the model is told the task wasn't sent.
    func testChatThatNeverAttachesIsUnavailable() async throws {
        level(.bypass)
        let recent = try await fx.project("Slow")
        CodeOffloadBridge.environment = CodeOffloadBridge.Environment(
            coordinator: fx.coordinator, store: fx.store, isForeground: { true },
            show: { [weak self] url, _ in self?.shown.append(url) }, attachTimeout: .milliseconds(300))
        let ref = DocumentRef(kind: "code", id: recent.id.raw.uuidString, name: recent.title)
        let result = await call(["ask", recent.title, "--task", "fix it"])
        XCTAssertEqual(code(result.envelope), "unavailable")
        XCTAssertTrue(message(result.envelope).contains("wasn't sent"), message(result.envelope))
        XCTAssertFalse(message(result.envelope).contains("couldn't open"), "the project did open")
        XCTAssertEqual(shown.count, 1)
        let session = await ChatStore.shared.newestSession(for: ref)
        XCTAssertNil(session)
        let gone = await call(["open", "Nope"])
        XCTAssertEqual(code(gone.envelope), "not_found")
    }

    /// A hand-off parked behind the project chat's compaction question is `queued`, not `sent`; a chat already waiting
    /// on that question takes nothing.
    func testHandOffHeldForCompactionIsQueued() async throws {
        useFixture()
        level(.bypass)
        let recent = try await fx.project("Full")
        // The project is open and its chat attached first (attaching reloads the chat, which resets its context reading).
        let opened = await call(["open", recent.title])
        XCTAssertEqual(opened.exit, 0, message(opened.envelope))
        let attached = await h.waitUntil(timeout: 20) { CodeEditorHost.live(recent.id)?.chat.isOpen == true && h.vm.editorHost != nil }
        XCTAssertTrue(attached)
        try? await Task.sleep(for: .milliseconds(300))
        h.vm.autoCompactEnabled = false
        // The person's own composer in the project's chat.
        h.vm.inputText = "my own draft"
        h.vm.pendingCardActionNotes = ["[Card action: Accept]"]
        h.vm.pendingTurnSourceNote = "my note"
        let window = h.vm.effectiveContextWindow(for: h.entries[0].model)
        let threshold = ContextPolicy(contextWindow: window).compactThreshold
        // The chat is near its limit (the prompt and tools alone, as a fresh chat measures them).
        h.vm.contextReading = nil
        h.vm.requestOverheadTokens = threshold + 1000
        XCTAssertEqual(h.vm.checkContextBeforeSend(), .needsCompact)
        XCTAssertTrue(h.vm.compactionCanRelieve())
        let result = await call(["ask", recent.title, "--task", "fix it"])
        XCTAssertEqual(result.exit, 0, message(result.envelope))
        XCTAssertEqual(data(result.envelope)?["status"] as? String, "queued", "held for the person's answer")
        XCTAssertTrue(h.vm.showCompactBeforeSendPrompt)
        XCTAssertEqual(h.vm.pendingSendText, "From the main chat: fix it")
        XCTAssertTrue(h.provider.requests.isEmpty, "nothing ran")
        XCTAssertEqual(h.vm.inputText, "my own draft", "the composer is the person's while the question waits")
        let again = await call(["ask", recent.title, "--task", "and this"])
        XCTAssertEqual(code(again.envelope), "busy")
        XCTAssertTrue(message(again.envelope).contains("Nothing was sent"))

        // Cancel on the question drops the hand-off; the person's draft, files, card notes and note stay theirs.
        h.vm.cancelCompactBeforeSend()
        XCTAssertFalse(h.vm.showCompactBeforeSendPrompt)
        XCTAssertNil(h.vm.pendingSendText)
        XCTAssertFalse(h.vm.pendingSendIsHandOff)
        XCTAssertEqual(h.vm.inputText, "my own draft", "Cancel doesn't put the main chat's task in the composer")
        XCTAssertTrue(h.vm.attachments.isEmpty)
        XCTAssertEqual(h.vm.pendingCardActionNotes, ["[Card action: Accept]"])
        XCTAssertEqual(h.vm.pendingTurnSourceNote, "my note")
        XCTAssertTrue(h.provider.requests.isEmpty, "nothing ran")

        // An ordinary parked send still comes back to the composer on Cancel (unchanged).
        h.vm.pendingSendText = "typed by the person"
        h.vm.showCompactBeforeSendPrompt = true
        h.vm.cancelCompactBeforeSend()
        XCTAssertEqual(h.vm.inputText, "typed by the person")
    }

    /// A held hand-off whose question went away without a button (the pane hid, the layout flipped, the chat closed)
    /// leaves nothing stuck: the person's own parked message comes back on Cancel, a new ask is taken, and a reload
    /// clears what was parked.
    func testDismissedHandOffQuestionLeavesNothingStuck() async throws {
        useFixture()
        level(.bypass)
        let recent = try await fx.project("Dismissed")
        let opened = await call(["open", recent.title])
        XCTAssertEqual(opened.exit, 0, message(opened.envelope))
        let attached = await h.waitUntil(timeout: 20) { CodeEditorHost.live(recent.id)?.chat.isOpen == true && h.vm.editorHost != nil }
        XCTAssertTrue(attached)
        try? await Task.sleep(for: .milliseconds(300))
        h.vm.autoCompactEnabled = false
        let threshold = ContextPolicy(contextWindow: h.vm.effectiveContextWindow(for: h.entries[0].model)).compactThreshold
        h.vm.contextReading = nil
        h.vm.requestOverheadTokens = threshold + 1000

        let first = await call(["ask", recent.title, "--task", "fix it"])
        XCTAssertEqual(data(first.envelope)?["status"] as? String, "queued")
        XCTAssertTrue(h.vm.pendingSendIsHandOff)
        // The question goes away without a button, as its binding does when the composer leaves the screen.
        h.vm.showCompactBeforeSendPrompt = false

        // A new ask isn't blocked by the stale hand-off: it is held in its place.
        let again = await call(["ask", recent.title, "--task", "and this"])
        XCTAssertEqual(again.exit, 0, message(again.envelope))
        XCTAssertEqual(data(again.envelope)?["status"] as? String, "queued")
        XCTAssertEqual(h.vm.pendingSendText, "From the main chat: and this")
        h.vm.showCompactBeforeSendPrompt = false

        // The person's own message parks over it; Cancel gives it back to them.
        h.vm.inputText = "my own message"
        h.vm.send()
        XCTAssertTrue(h.vm.showCompactBeforeSendPrompt)
        XCTAssertEqual(h.vm.pendingSendText, "my own message")
        XCTAssertFalse(h.vm.pendingSendIsHandOff, "a send the person parks is theirs")
        h.vm.cancelCompactBeforeSend()
        XCTAssertEqual(h.vm.inputText, "my own message", "Cancel returns the person's message")

        // While the person's own message is parked (question dismissed), an ask doesn't take its place.
        h.vm.send()
        h.vm.showCompactBeforeSendPrompt = false
        let blocked = await call(["ask", recent.title, "--task", "third"])
        XCTAssertEqual(code(blocked.envelope), "busy")
        XCTAssertEqual(h.vm.pendingSendText, "my own message", "the person's parked message stays")

        // A reload clears what was parked, the question showing or not.
        h.vm.pendingSendIsHandOff = true
        await h.vm.loadSession()
        XCTAssertNil(h.vm.pendingSendText)
        XCTAssertFalse(h.vm.pendingSendIsHandOff)
        XCTAssertTrue(h.provider.requests.isEmpty, "nothing ran")
    }

    // MARK: The card

    func testCardParseRejectsBadInput() throws {
        let id = UUID().uuidString
        XCTAssertNotNil(CodeProjectCard.parse(#"{"id":"\#(id)","name":"senko","task":"fix it"}"#))
        XCTAssertNotNil(CodeProjectCard.parse(#"{"id":"\#(id)","name":"senko"}"#), "open has no task")
        let padded = #"{"id":"\#(id)","name":"senko","task":""# + String(repeating: "a", count: 4097) + #""}"#
        XCTAssertNil(CodeProjectCard.parse(padded), "over 4,096 bytes")
        let exact = #"{"id":"\#(id)","name":"senko","task":"x"}"#
        let filler = String(repeating: " ", count: 4097 - exact.utf8.count)
        XCTAssertEqual((exact + filler).utf8.count, 4097)
        XCTAssertNil(CodeProjectCard.parse(exact + filler), "4,097 bytes")
        XCTAssertNil(CodeProjectCard.parse(#"{"id":"not-a-project","name":"senko"}"#), "unknown id")
        XCTAssertNil(CodeProjectCard.parse(#"{"id":"","name":"senko"}"#))
        XCTAssertNil(CodeProjectCard.parse(#"{"id":"\#(id)","name":""}"#))
        XCTAssertNil(CodeProjectCard.parse(#"{"name":"senko"}"#))
        XCTAssertNil(CodeProjectCard.parse("not json"))
        XCTAssertEqual(CodeProjectRenderer.language, "code-project")
        XCTAssertEqual(CodeProjectRenderer.maxBytes, 4096)
        XCTAssertNil(RichBlockRegistry.attachment(language: "code-project", body: exact + filler, context: RichBlockContext()))
        let made = RichBlockRegistry.attachment(language: "code-project", body: exact, context: RichBlockContext())
        XCTAssertEqual(made?.cardHeight, 112)
        // A long task is cut in the card, which stays under the renderer's limit.
        let fence = CodeProjectCard.fence(id: id, name: "senko", task: String(repeating: "é", count: 8_000))
        XCTAssertLessThanOrEqual(fence.utf8.count, 4096 + 30)
        let cut = String(fence.dropFirst("```code-project\n".count).dropLast("\n```".count))
        XCTAssertNotNil(CodeProjectCard.parse(cut))
    }

    // MARK: Containment

    /// senko-code is a host tool: a Code conversation's own shell never reaches it (the dispatch gate's empty
    /// allowlist); an ordinary chat does.
    func testCodeConversationShellRefusesSenkoCode() async throws {
        XCTAssertFalse(NativeToolGate.ownedSessionAllowlist.contains("senko-code"))
        let ref = DocumentRef(kind: "code", id: UUID().uuidString, name: "Contained")
        let contained = await ChatStore.shared.createSession(modelId: "t9-model", title: "Contained", documentRef: ref).id
        h.fx.adopt(contained)
        await ExecutionCoordinator.shared.mountForSession(contained)
        let refusal = NativeToolGate.refusal(handler: "senko-code", sessionId: contained)
        XCTAssertTrue(refusal?.hasPrefix("unavailable: senko-code") == true, refusal ?? "nil")
        XCTAssertNil(NativeToolGate.refusal(handler: "senko-code", sessionId: h.sid), "an ordinary chat has it")
    }
}
