import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationTitleBoundaryTests: XCTestCase {
    func testTitleInputSelectionMatrix() async throws {
        let harness = AgentLoopHarness()
        await harness.start(title: nil)
        let oldFactory = AIChatViewModel.titleProvider
        let oldLanguage = UserDefaults.standard.object(forKey: "appLanguage")
        let oldGrouping = UserDefaults.standard.object(forKey: "autoGroupingEnabled")
        UserDefaults.standard.set("en", forKey: "appLanguage")
        UserDefaults.standard.set(false, forKey: "autoGroupingEnabled")
        var records: [[String: Any]] = []
        func user(_ text: String) -> ChatMessage { ChatMessage(role: .user, content: text) }
        func answer(_ text: String, blocks: [String] = []) -> ChatMessage {
            ChatMessage(role: .assistant, content: text,
                blocks: blocks.map { AssistantBlock(kind: .text, content: $0) })
        }
        let cases: [(String, [ChatMessage], [AgentMessage], [(name: String, args: [String: Any])])] = [
            ("ui-and-history-disagree", [user("UI user"), answer("UI content", blocks: ["UI block"])],
                [.init(role: .user, parts: [.text("history user")]), .init(role: .assistant, parts: [.text("history answer")])], []),
            ("ui-only", [user("UI user"), answer("UI content", blocks: ["UI block"])], [], []),
            ("history-only", [], [.init(role: .user, parts: [.text("history user")]), .init(role: .assistant, parts: [.text("history answer")])], []),
            ("multiple-text-blocks", [user("question"), answer("content", blocks: ["one", "two"])], [], []),
            ("empty-first-answer", [user("question"), answer("", blocks: []), answer("later", blocks: ["later block"])], [], []),
            ("empty-first-user", [user(""), answer("answer", blocks: ["block"])], [], []),
            ("whitespace-answer", [user("question"), answer(" ", blocks: [" "])], [], []),
            ("calls-before-text", [user("question"), answer("")], [], [("file_read", ["path": "/tmp/a"])]),
            ("nothing-to-title", [user("question")], [], []),
            ("latest-pair", [user("first"), answer("first content", blocks: ["first block"]), user("last"), answer("last content", blocks: ["last block"])], [], []),
            ("pending-latest-user", [user("first"), answer("first content", blocks: ["first block"]), user("last")], [], []),
            ("reminders-and-files", [user("hello<system-reminder>hidden</system-reminder><user-attached-files>x</user-attached-files>"), answer("reply", blocks: ["reply block"])], [], [])
        ]
        for (label, messages, history, calls) in cases {
            let id = await harness.fx.makeSession(modelId: harness.entries[0].model.id)
            let vm = harness.vm!
            vm.sessionId = id
            vm.messages = messages
            vm.agentHistory = history
            vm.titleGenAttempts = 0
            vm.isTitleGenerating = false
            let provider = ScriptedAgentProvider(model: harness.entries[0].model)
            provider.script(.reply([.textDelta("{\"title\":\"Recorded title\",\"category\":\"chat\"}"), .done(stopReason: .endTurn)]))
            AIChatViewModel.titleProvider = { _ in provider }
            vm.generateSessionTitleIfNeeded(toolEntries: calls)
            let finished = await harness.waitUntil { !vm.isTitleGenerating }
            XCTAssertTrue(finished, label)
            let row = await ChatStore.shared.getSession(id)
            records.append(["label": label, "title": (row?.title).map { $0 as Any } ?? NSNull(),
                "attempts": vm.titleGenAttempts, "generating": vm.isTitleGenerating,
                "requests": provider.requests.map { request in
                    ["system": request.systemPrompt ?? "", "max": request.maxTokens,
                     "messages": request.messages.map { AgentTranscript.parts($0.parts) }] as [String: Any]
                }])
        }
        AIChatViewModel.titleProvider = oldFactory
        UserDefaults.standard.set(oldLanguage, forKey: "appLanguage")
        UserDefaults.standard.set(oldGrouping, forKey: "autoGroupingEnabled")
        await harness.stop()
        let data = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), "c525080614c47e5d170e772e6e46a5b7334682aa3c2e1edf2b5f7452c3abf0bd")
        XCTAssertEqual(records.count, 12)
    }

    func testRegenerationErrorBoundary() async throws {
        let harness = AgentLoopHarness()
        await harness.start(title: nil)
        let oldFactory = AIChatViewModel.titleProvider
        let sid = harness.sid
        await harness.fx.append([
            RawMessage(id: UUID().uuidString, sessionId: sid, role: .user, parts: [.text("question")], createdAt: Date(timeIntervalSince1970: 1)),
            RawMessage(id: UUID().uuidString, sessionId: sid, role: .assistant, parts: [.text("answer")], createdAt: Date(timeIntervalSince1970: 2))
        ])
        var records: [[String: Any]] = []
        for reply in [String(repeating: "unparseable ", count: 80), "", "{\"title\":\"\\\"\\\"\"}", String(repeating: "漢字🙂", count: 100)] {
            let provider = ScriptedAgentProvider(model: harness.entries[0].model)
            provider.script(.reply([.textDelta(reply), .done(stopReason: .endTurn)]))
            AIChatViewModel.titleProvider = { _ in provider }
            do {
                try await AIChatViewModel.regenerateSessionTitle(sessionId: sid)
                let row = await ChatStore.shared.getSession(sid)
                records.append(["reply": reply, "title": (row?.title).map { $0 as Any } ?? NSNull()])
            } catch {
                let error = error as NSError
                records.append(["reply": reply, "domain": error.domain, "code": error.code, "description": error.localizedDescription])
            }
        }
        AIChatViewModel.titleProvider = oldFactory
        await harness.stop()
        let data = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), "38d9874d7cf3f2efd0ead1ea507d21819fdf97a1129edc22e983bb91577b28d2")
        XCTAssertEqual(records.count, 4)
    }

    func testMissingModelAndToolOnlyStoredReply() async throws {
        let savedLanguage = UserDefaults.standard.object(forKey: "appLanguage")
        UserDefaults.standard.set("en", forKey: "appLanguage")
        defer { UserDefaults.standard.set(savedLanguage, forKey: "appLanguage") }
        let harness = AgentLoopHarness()
        await harness.start(title: nil)
        let oldFactory = AIChatViewModel.titleProvider
        let provider = ScriptedAgentProvider(model: harness.entries[0].model)
        provider.script(.reply([.textDelta("{\"title\":\"Tool title\"}"), .done(stopReason: .endTurn)]))
        AIChatViewModel.titleProvider = { _ in provider }
        await harness.fx.append([
            RawMessage(id: UUID().uuidString, sessionId: harness.sid, role: .user, parts: [.text("question")], createdAt: Date(timeIntervalSince1970: 1)),
            RawMessage(id: UUID().uuidString, sessionId: harness.sid, role: .assistant,
                parts: [.toolUse(ToolUse(toolUseId: "call", name: "file_read", input: "{}", description: nil, thoughtSignature: nil))], createdAt: Date(timeIntervalSince1970: 2))
        ])
        try await AIChatViewModel.regenerateSessionTitle(sessionId: harness.sid)
        let toolTitle = await ChatStore.shared.getSession(harness.sid)?.title
        let id = await harness.fx.makeSession(modelId: "missing-model")
        let vm = harness.vm!
        vm.sessionId = id
        vm.messages = [ChatMessage(role: .user, content: "Fallback without a model"),
            ChatMessage(role: .assistant, content: "", blocks: [AssistantBlock(kind: .text, content: "reply")])]
        vm.titleGenAttempts = 0
        let empty = SharedProviderConfigSwap(ProviderGraph.config(instances: [], entries: [], groups: [], primary: nil))
        vm.generateSessionTitleIfNeeded(toolEntries: [])
        let finished = await harness.waitUntil { !vm.isTitleGenerating }
        XCTAssertTrue(finished)
        let noModelTitle = await ChatStore.shared.getSession(id)?.title
        let record: [String: Any] = ["toolOnlyTitle": toolTitle.map { $0 as Any } ?? NSNull(),
            "requests": provider.requests.map { $0.messages.map { AgentTranscript.parts($0.parts) } },
            "noModelTitle": noModelTitle.map { $0 as Any } ?? NSNull(), "attempts": vm.titleGenAttempts]
        empty.restore()
        AIChatViewModel.titleProvider = oldFactory
        await harness.stop()
        let bytes = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "434a1e7c53bdb45a8a369ab757124c097c484f9fa508c6af623d13f2465ed527")
    }
}
