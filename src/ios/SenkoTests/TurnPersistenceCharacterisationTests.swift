import XCTest
@testable import Senko

/// Characterisation of how a finished agent turn becomes a stored row:
/// `buildRawMessage` (part mapping, usage, attribution), `persistAgentMessage`
/// (write + baseline bump) and `persistErrorInfo` (error_info on the latest
/// persisted assistant row, or an error-carrier row).
@MainActor
final class TurnPersistenceCharacterisationTests: XCTestCase {
    private typealias G = ProviderGraph
    private var fx: SharedSessionFixture!
    private var swap: SharedProviderConfigSwap?

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        fx = SharedSessionFixture()
    }

    override func tearDown() async throws {
        await fx.cleanUp()
        swap?.restore()
        swap = nil
        fx = nil
    }

    private func vmWithSession() async -> (AIChatViewModel, String) {
        let sid = await fx.makeSession()
        let vm = AIChatViewModel()
        vm.sessionId = sid
        return (vm, sid)
    }

    /// XCTUnwrap for an awaited value (its autoclosure can't hold `await`).
    private func req<T>(_ value: T?, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        try XCTUnwrap(value, file: file, line: line)
    }

    private func object(_ json: String) -> NSDictionary? {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? NSDictionary
    }

    // MARK: buildRawMessage

    func testPartsMapToStoredPartsWithSignaturesStatusesAndSnapshots() async throws {
        let (vm, sid) = await vmWithSession()
        let shot = MediaRef(id: "m", relativePath: "\(sid)/browser/s.png", mimeType: "image/png", originalFileName: nil)
        let longURL = "https://example.com/" + String(repeating: "a", count: 600)
        let msg = AgentMessage(role: .user, parts: [
            .text("hello"),
            .toolUse(id: "t1", name: "shell_execute", input: ["command": "ls", "tool_title": "List files"]),
            .toolUse(id: "t2", name: "file_read", input: ["path": "/x"]),
            .toolResult(id: "t1", name: "shell_execute", content: "out", isError: false),
            .toolResult(id: "t2", name: "file_read", content: "bad", isError: true),
            .toolResult(id: "t3", name: "browser_use", content: "shot", isError: false, imageData: Data([1, 2]),
                        pageURL: longURL),
            .toolResult(id: "t4", name: "browser_use", content: "no image", isError: false),
            .toolResult(id: "t5", name: "shell_execute", content: "stopped", isError: true),
        ])
        let snapshots: [String: (toolName: String, snapshot: ToolSnapshot)] = [
            "t1": ("shell_execute", ToolSnapshot(type: .text, text: "tail", mediaRef: nil, duration: 0.25)),
            "t3": ("browser_use", ToolSnapshot(type: .image, text: nil, mediaRef: shot, duration: nil)),
            "t4": ("browser_use", ToolSnapshot(type: .image, text: nil, mediaRef: shot, duration: nil)),
        ]
        let raw = try req(await vm.buildRawMessage(msg, snapshots: snapshots, thoughtSignatures: ["t1": "sig"],
                                                         toolStatuses: ["t5": "cancelled"]))

        XCTAssertEqual(raw.sessionId, sid)
        XCTAssertEqual(raw.role, .user)
        XCTAssertEqual(raw.parts.count, 8)
        XCTAssertEqual(raw.parts[0], .text("hello"))
        guard case .toolUse(let t1) = raw.parts[1], case .toolUse(let t2) = raw.parts[2] else {
            return XCTFail("tool uses expected")
        }
        XCTAssertEqual(t1.toolUseId, "t1")
        XCTAssertEqual(t1.name, "shell_execute")
        XCTAssertEqual(object(t1.input), ["command": "ls", "tool_title": "List files"])
        XCTAssertEqual(t1.description, "List files")
        XCTAssertEqual(t1.thoughtSignature, "sig")
        XCTAssertNil(t2.description)
        XCTAssertNil(t2.thoughtSignature)

        let results: [ToolResult] = raw.parts.compactMap { if case .toolResult(let r) = $0 { return r }; return nil }
        XCTAssertEqual(results.map(\.toolUseId), ["t1", "t2", "t3", "t4", "t5"])
        XCTAssertEqual(results.map(\.status), ["success", "failed", "success", "success", "cancelled"])
        XCTAssertEqual(results.map(\.success), [true, false, true, true, false])
        XCTAssertEqual(results[0].snapshot?.duration, 0.25)
        XCTAssertNil(results[0].mediaRef)
        XCTAssertEqual(results[2].mediaRef, shot, "image data → snapshot media is replayable")
        XCTAssertNil(results[3].mediaRef, "snapshot media alone is display-only")
        XCTAssertEqual(results[3].snapshot?.mediaRef, shot)
        XCTAssertEqual(results[2].pageURL?.count, 511, "truncateURL rounds the halves down")
        XCTAssertTrue(results[2].pageURL?.contains("…[truncated]…") ?? false)
        XCTAssertNil(results[1].pageURL)
        XCTAssertNil(raw.tokenUsage)
        XCTAssertNil(raw.reasoningContent)
        XCTAssertEqual(raw.streamInterruptCount, 0)
        XCTAssertNil(raw.modelId)
    }

    func testImageDataIsSavedAsSessionMedia() async throws {
        let (vm, sid) = await vmWithSession()
        let msg = AgentMessage(role: .user, parts: [.imageData(data: Data([0x89, 0x50, 0x4E, 0x47]), mimeType: "image/png",
                                                              linuxPath: "/var/senko/attachments/uploads/p.png")])
        let raw = try req(await vm.buildRawMessage(msg))
        guard case .mediaRef(let ref) = raw.parts[0] else { return XCTFail("media expected") }
        XCTAssertEqual(ref.mimeType, "image/png")
        XCTAssertEqual(ref.linuxPath, "/var/senko/attachments/uploads/p.png")
        XCTAssertTrue(ref.relativePath.hasPrefix(sid))
        let url = await ChatStore.shared.senkoBaseURL.appendingPathComponent(ref.relativePath)
        XCTAssertEqual(try? Data(contentsOf: url), Data([0x89, 0x50, 0x4E, 0x47]))
    }

    func testUsageReasoningInterruptsAndAttributionAreRecorded() async throws {
        let inst = G.instance("Attr")
        let entry = G.entry(inst, model: "attr-\(UUID().uuidString.prefix(6))")
        swap = SharedProviderConfigSwap(G.config(instances: [inst], entries: [entry]))
        let (vm, _) = await vmWithSession()
        var msg = AgentMessage(role: .assistant, parts: [.text("a")])
        msg.reasoningContent = "own"
        let usage = TokenUsage(inputTokens: 7, outputTokens: 3, cacheCreationTokens: 2, cacheReadTokens: 1,
                               latestContextTokens: 10)

        let raw = try req(await vm.buildRawMessage(msg, tokenUsage: usage, reasoningContent: "override",
                                                         streamInterruptCount: 2, modelEntryId: entry.id))
        XCTAssertEqual(raw.role, .assistant)
        XCTAssertEqual(raw.tokenUsage, StoredTokenUsage(inputTokens: 7, outputTokens: 3, cacheCreationTokens: 2,
                                                        cacheReadTokens: 1, latestContextTokens: 10))
        XCTAssertEqual(raw.reasoningContent, "override")
        XCTAssertEqual(raw.streamInterruptCount, 2)
        XCTAssertEqual(raw.modelId, entry.model.id)
        XCTAssertEqual(raw.modelDisplayName, entry.model.displayName)
        XCTAssertEqual(raw.providerType, "apple")
        XCTAssertEqual(raw.providerInstanceId, inst.id)
        XCTAssertNil(raw.errorInfo)

        let fallback = try req(await vm.buildRawMessage(msg, modelEntryId: "not-an-entry"))
        XCTAssertEqual(fallback.reasoningContent, "own", "the message's own reasoning is the fallback")
        XCTAssertNil(fallback.modelId)
        XCTAssertNil(fallback.modelDisplayName)
        XCTAssertNil(fallback.providerType)
        XCTAssertNil(fallback.providerInstanceId)
    }

    func testEachBuildGetsAFreshId() async throws {
        let (vm, _) = await vmWithSession()
        let msg = AgentMessage(role: .user, parts: [.text("x")])
        let a = try req(await vm.buildRawMessage(msg))
        let b = try req(await vm.buildRawMessage(msg))
        XCTAssertNotEqual(a.id, b.id)
    }

    // MARK: persistAgentMessage

    func testPersistWritesTheRowAndBumpsTheReloadBaseline() async throws {
        let inst = G.instance("Attr")
        let entry = G.entry(inst, model: "persist-\(UUID().uuidString.prefix(6))")
        swap = SharedProviderConfigSwap(G.config(instances: [inst], entries: [entry]))
        let (vm, sid) = await vmWithSession()
        vm.lastKnownDbSortOrder = 4
        vm.lastKnownDbCount = 5
        let usage = TokenUsage(inputTokens: 1, outputTokens: 2, cacheCreationTokens: 3, cacheReadTokens: 4,
                               latestContextTokens: 8)
        let msg = AgentMessage(role: .assistant, parts: [.text("stored"), .toolUse(id: "t", name: "shell_execute",
                                                                                 input: ["command": "ls"])])
        let id = try req(await vm.persistAgentMessage(msg, tokenUsage: usage, thoughtSignatures: ["t": "s"],
                                                           reasoningContent: "r", streamInterruptCount: 1,
                                                           modelEntryId: entry.id))
        let stored = await fx.stored(sid)
        XCTAssertEqual(stored.map(\.id), [id])
        let row = stored[0]
        XCTAssertEqual(row.role, .assistant)
        XCTAssertEqual(row.parts.first, .text("stored"))
        guard case .toolUse(let use) = row.parts[1] else { return XCTFail() }
        XCTAssertEqual(use.thoughtSignature, "s")
        XCTAssertEqual(row.tokenUsage?.latestContextTokens, 8)
        XCTAssertEqual(row.tokenUsage?.cacheReadTokens, 4)
        XCTAssertEqual(row.reasoningContent, "r")
        XCTAssertEqual(row.streamInterruptCount, 1)
        XCTAssertEqual(row.modelId, entry.model.id)
        XCTAssertEqual(row.providerType, "apple")
        XCTAssertEqual(vm.lastKnownDbSortOrder, 5)
        XCTAssertEqual(vm.lastKnownDbCount, 6)
    }

    /// Pinned: the store drops an assistant row with nothing echoable, but
    /// persistAgentMessage still returns an id and bumps the baseline.
    func testEmptyAssistantIsNotStoredButStillCountsAsPersisted() async {
        let (vm, sid) = await vmWithSession()
        let id = await vm.persistAgentMessage(AgentMessage(role: .assistant, parts: [.text("")]))
        XCTAssertNotNil(id)
        let stored = await fx.stored(sid)
        XCTAssertTrue(stored.isEmpty)
        XCTAssertEqual(vm.lastKnownDbSortOrder, 1)
        XCTAssertEqual(vm.lastKnownDbCount, 1)
    }

    // MARK: persistErrorInfo

    func testErrorIsWrittenOnTheLatestPersistedAssistantRowAndCleared() async throws {
        let (vm, sid) = await vmWithSession()
        let first = try req(await vm.persistAgentMessage(AgentMessage(role: .assistant, parts: [.text("one")])))
        let second = try req(await vm.persistAgentMessage(AgentMessage(role: .assistant, parts: [.text("two")])))
        vm.agentHistory = [
            AgentMessage(role: .assistant, parts: [.text("one")], dbMessageId: first),
            AgentMessage(role: .assistant, parts: [.text("two")], dbMessageId: second),
            AgentMessage(role: .assistant, parts: [.text("in flight")]),
            AgentMessage(role: .user, parts: [.text("u")], dbMessageId: "user-row"),
        ]
        await vm.persistErrorInfo("boom")
        var stored = await fx.stored(sid)
        XCTAssertEqual(stored.map(\.errorInfo), [nil, "boom"])
        XCTAssertEqual(vm.agentHistory.count, 4)

        await vm.persistErrorInfo(nil)
        stored = await fx.stored(sid)
        XCTAssertEqual(stored.map(\.errorInfo), [nil, nil])
    }

    func testClearingWithNothingPersistedDoesNothing() async {
        let (vm, sid) = await vmWithSession()
        await vm.persistErrorInfo(nil)
        XCTAssertTrue(vm.agentHistory.isEmpty)
        let stored = await fx.stored(sid)
        XCTAssertTrue(stored.isEmpty)
        XCTAssertEqual(vm.lastKnownDbCount, 0)
    }

    func testDraftWithoutSessionDoesNothing() async {
        let vm = AIChatViewModel()
        await vm.persistErrorInfo("boom")
        XCTAssertTrue(vm.agentHistory.isEmpty)
        XCTAssertNil(vm.sessionId)
    }

    /// Pinned: the error-carrier row has empty parts, which the store's
    /// empty-assistant filter drops, so the error never reaches the DB even
    /// though the carrier is added to history with a dbMessageId.
    func testEarlyFailureCarrierIsAddedToHistoryButNotStored() async throws {
        let (vm, sid) = await vmWithSession()
        vm.agentHistory = [AgentMessage(role: .user, parts: [.text("q")], dbMessageId: "u1")]
        await vm.persistErrorInfo("bad key")
        XCTAssertEqual(vm.agentHistory.count, 2)
        let carrier = vm.agentHistory[1]
        XCTAssertEqual(carrier.role, .assistant)
        XCTAssertTrue(carrier.parts.isEmpty)
        XCTAssertNotNil(carrier.dbMessageId)
        let stored = await fx.stored(sid)
        XCTAssertTrue(stored.isEmpty)
        XCTAssertEqual(vm.lastKnownDbCount, 1)

        // A second error now targets the carrier's (missing) row.
        await vm.persistErrorInfo("again")
        XCTAssertEqual(vm.agentHistory.count, 2)
    }
}
