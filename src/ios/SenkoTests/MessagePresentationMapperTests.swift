import XCTest
@testable import Senko

/// Characterisation tests for the record → presentation mapping:
/// `RawMessage.toChatMessage` (DB row → UI bubble) and
/// `RawMessage.toAgentMessage` (DB row → agent history on session load).
@MainActor
final class MessagePresentationMapperTests: XCTestCase {

    // MARK: Fixtures

    private let created = Date(timeIntervalSince1970: 1_700_000_000)

    private func raw(_ role: MessageRole, _ parts: [ContentPart], reasoning: String? = nil) -> RawMessage {
        RawMessage(id: UUID().uuidString, sessionId: "s", role: role, parts: parts, createdAt: created,
                   tokenUsage: nil, reasoningContent: reasoning)
    }

    private let resolver: (MediaRef) -> URL = { URL(fileURLWithPath: "/media/\($0.relativePath)") }

    private func chat(_ message: RawMessage, showThinking: Bool = true) -> ChatMessage {
        message.toChatMessage(mediaResolver: resolver, showThinking: showThinking)
    }

    private func use(_ id: String, _ name: String, _ input: String, description: String? = nil) -> ContentPart {
        .toolUse(ToolUse(toolUseId: id, name: name, input: input, description: description, thoughtSignature: nil))
    }

    private func result(_ id: String, _ output: String, success: Bool = true, status: String? = nil,
                        mediaRef: MediaRef? = nil, snapshot: ToolSnapshot? = nil, pageURL: String? = nil) -> ContentPart {
        .toolResult(ToolResult(toolUseId: id, output: output, success: success, mediaRef: mediaRef,
                               snapshot: snapshot, pageURL: pageURL, status: status))
    }

    private func ref(_ path: String, mime: String = "image/png", linuxPath: String? = nil) -> MediaRef {
        MediaRef(id: path, relativePath: path, mimeType: mime, originalFileName: nil, linuxPath: linuxPath)
    }

    // MARK: User text

    func testPlainUserText() {
        let msg = chat(raw(.user, [.text("Hello there")]))
        XCTAssertEqual(msg.role, .user)
        XCTAssertEqual(msg.content, "Hello there")
        XCTAssertTrue(msg.blocks.isEmpty)
        XCTAssertTrue(msg.attachments.isEmpty)
        XCTAssertNil(msg.usage)
        XCTAssertNil(msg.error)
        XCTAssertEqual(msg.streamInterruptCount, 0)
    }

    func testMultipleUserTextPartsJoinWithNewlineAndSkipEmpty() {
        let msg = chat(raw(.user, [.text("one"), .text(""), .text("two")]))
        XCTAssertEqual(msg.content, "one\ntwo")
    }

    func testUserTextIsTrimmed() {
        XCTAssertEqual(chat(raw(.user, [.text("  padded  ")])).content, "padded")
    }

    func testUserTextStripsSystemRemindersAndAttachmentMarkers() {
        let text = "<system-reminder>hidden\nstuff</system-reminder>Look at this\n[attached image: /var/senko/attachments/uploads/a.png]\n\n\n[image omitted to save context — re-read /x]\nthanks"
        let msg = chat(raw(.user, [.text(text)]))
        XCTAssertEqual(msg.content, "Look at this\n\nthanks")
    }

    func testUserTextThatIsOnlyAReminderDisappears() {
        let msg = chat(raw(.user, [.text("<system-reminder>x</system-reminder>"), .text("real")]))
        XCTAssertEqual(msg.content, "real")
    }

    func testUserAttachmentsXMLFormat() {
        let text = """
        Please check
        <user-attached-files>
        <file path="/var/senko/attachments/uploads/photo.jpg" url="senko://attachments/uploads/photo.jpg" size="2048" modified="2024-01-02T03:04:05Z" />
        <file path="/var/senko/attachments/uploads/doc.pdf" size="10" />
        <file path="/var/senko/attachments/uploads/photo.jpg" size="1" />
        <file path="" size="5" />
        </user-attached-files>
        """
        let msg = chat(raw(.user, [.text(text)]))
        XCTAssertEqual(msg.content, "Please check")
        XCTAssertEqual(msg.attachments.map(\.path), [
            "/var/senko/attachments/uploads/photo.jpg",
            "/var/senko/attachments/uploads/doc.pdf",
        ], "deduplicated by path, empty paths dropped")
        XCTAssertEqual(msg.attachments[0].size, 2048)
        XCTAssertEqual(msg.attachments[0].modified, Date(timeIntervalSince1970: 1_704_164_645))
        XCTAssertEqual(msg.attachments[1].size, 10)
        XCTAssertEqual(msg.attachments[1].modified, created, "missing modified falls back to createdAt")
    }

    func testUserAttachmentsLegacyYAMLFormat() {
        let text = "Before<user-attached-files>\n- path: /var/senko/a.txt\n  size: 12\n  modified: 2024-01-02T03:04:05Z\n- path: /var/senko/b.txt\n  size: nope\n</user-attached-files>After"
        let msg = chat(raw(.user, [.text(text)]))
        XCTAssertEqual(msg.content, "BeforeAfter")
        XCTAssertEqual(msg.attachments.map(\.path), ["/var/senko/a.txt", "/var/senko/b.txt"])
        XCTAssertEqual(msg.attachments[0].size, 12)
        XCTAssertEqual(msg.attachments[0].modified, Date(timeIntervalSince1970: 1_704_164_645))
        XCTAssertEqual(msg.attachments[1].size, 0)
        XCTAssertEqual(msg.attachments[1].modified, created)
    }

    func testUserAttachmentsWithoutClosingTagStripToEnd() {
        let msg = chat(raw(.user, [.text("Keep me <user-attached-files><file path=\"/var/senko/a\" />")]))
        XCTAssertEqual(msg.content, "Keep me")
        XCTAssertTrue(msg.attachments.isEmpty, "no closing tag means no metadata is parsed")
    }

    func testUserMediaRefIsIgnored() {
        let msg = chat(raw(.user, [.text("pic"), .mediaRef(ref("a.png"))]))
        XCTAssertEqual(msg.content, "pic")
        XCTAssertTrue(msg.blocks.isEmpty)
    }

    func testAttachmentXMLIsNotParsedForAssistant() {
        let text = "Here <user-attached-files><file path=\"/var/senko/a\" /></user-attached-files>"
        let msg = chat(raw(.assistant, [.text(text)]))
        XCTAssertTrue(msg.attachments.isEmpty)
        XCTAssertEqual(msg.content, text)
    }

    // MARK: Assistant text and reasoning

    func testAssistantTextWithReasoning() {
        let msg = chat(raw(.assistant, [.text("The answer is 4.")], reasoning: "2+2"))
        XCTAssertEqual(msg.role, .assistant)
        XCTAssertEqual(msg.content, "The answer is 4.")
        XCTAssertEqual(msg.blocks.map(\.kind), [.thinking, .text])
        XCTAssertEqual(msg.blocks.map(\.content), ["2+2", "The answer is 4."])
        XCTAssertNil(msg.blocks[0].toolStatus)
    }

    func testReasoningHiddenWhenShowThinkingOff() {
        let msg = chat(raw(.assistant, [.text("A")], reasoning: "secret"), showThinking: false)
        XCTAssertEqual(msg.blocks.map(\.kind), [.text])
    }

    func testEmptyReasoningAddsNoThinkingBlock() {
        XCTAssertEqual(chat(raw(.assistant, [.text("A")], reasoning: "")).blocks.map(\.kind), [.text])
    }

    func testReasoningOnUserRowIsIgnored() {
        XCTAssertTrue(chat(raw(.user, [.text("A")], reasoning: "r")).blocks.isEmpty)
    }

    func testAssistantRemindersStrippedFromBlocksButNotContent() {
        let text = "Visible<system-reminder>hidden</system-reminder> tail"
        let msg = chat(raw(.assistant, [.text(text)]))
        XCTAssertEqual(msg.blocks.map(\.content), ["Visible tail"])
        XCTAssertEqual(msg.content, text, "content keeps the raw assistant text")
    }

    func testAssistantWhitespaceOnlyTextMakesNoBlock() {
        let msg = chat(raw(.assistant, [.text("<system-reminder>x</system-reminder>\n  ")]))
        XCTAssertTrue(msg.blocks.isEmpty)
        XCTAssertEqual(msg.content, "<system-reminder>x</system-reminder>\n  ")
    }

    func testLongAssistantTextSplitsIntoSeveralBlocksWithoutLosingText() {
        let paragraphs = (0..<60).map { "Paragraph \($0) " + String(repeating: "x", count: 90) }
        let text = paragraphs.joined(separator: "\n\n")
        XCTAssertGreaterThan(text.count, 4000)
        let msg = chat(raw(.assistant, [.text(text)]))
        XCTAssertGreaterThan(msg.blocks.count, 1)
        XCTAssertTrue(msg.blocks.allSatisfy { $0.kind == .text })
        XCTAssertEqual(msg.blocks.map(\.content).joined(separator: "\n\n"), text)
        XCTAssertEqual(msg.content, text)
        XCTAssertEqual(RawMessage.splitLongAssistantText(text), msg.blocks.map(\.content))
    }

    func testShortAssistantTextIsNotSplit() {
        let text = String(repeating: "y", count: 4000)
        XCTAssertEqual(RawMessage.splitLongAssistantText(text), [text])
        let unbreakable = String(repeating: "z", count: 4001)
        XCTAssertEqual(RawMessage.splitLongAssistantText(unbreakable), [unbreakable])
    }

    func testStripSystemReminders() {
        XCTAssertEqual(RawMessage.stripSystemReminders("no tags"), "no tags")
        XCTAssertEqual(RawMessage.stripSystemReminders("a<system-reminder>1</system-reminder>b<system-reminder>2\n3</system-reminder>c"), "abc")
        XCTAssertEqual(RawMessage.stripSystemReminders("a<system-reminder>unclosed"), "a<system-reminder>unclosed")
        XCTAssertEqual(RawMessage.stripSystemReminders("  <system-reminder>x</system-reminder>  "), "    ", "no trimming")
    }

    func testAssistantMediaRefBecomesImageBlock() {
        let msg = chat(raw(.assistant, [.mediaRef(ref("shots/a.png"))]))
        XCTAssertEqual(msg.blocks.count, 1)
        XCTAssertEqual(msg.blocks[0].kind, .text)
        XCTAssertEqual(msg.blocks[0].content, "")
        XCTAssertEqual(msg.blocks[0].imageFilePath, "/media/shots/a.png")
    }

    // MARK: Tool use and results

    func testToolUseKindsAndPlaceholders() {
        let parts: [ContentPart] = [
            use("1", "shell_execute", #"{"command":"ls -la"}"#, description: "List files"),
            use("2", "file_read", #"{"path":"/a.txt"}"#),
            use("3", "file_write", #"{"path":"/b.txt","content":"x"}"#),
            use("4", "file_edit", #"{"path":"/c.txt"}"#),
            use("5", "browser_use", #"{"action":"navigate","url":"https://a.example"}"#),
            use("6", "read_image", #"{"path":"/i.png"}"#),
            use("7", "memory_write", "{}"),
            use("8", "memory_get", "{}"),
            use("9", "web_search", #"{"q":"x"}"#),
            use("10", "shell_execute", "not json"),
            use("11", "file_read", #"{"path":5}"#),
        ]
        let msg = chat(raw(.assistant, parts))
        XCTAssertEqual(msg.blocks.map(\.kind), [
            .shellTool(command: "ls -la"),
            .fileReadTool(path: "/a.txt"),
            .fileWriteTool(path: "/b.txt"),
            .fileEditTool(path: "/c.txt"),
            .browserTool(action: "navigate"),
            .readImageTool(path: "/i.png"),
            .memoryTool(action: "memory_write"),
            .memoryTool(action: "memory_get"),
            .shellTool(command: "web_search"),
            .shellTool(command: ""),
            .fileReadTool(path: ""),
        ])
        XCTAssertEqual(msg.blocks.map(\.content), [
            "$ ls -la", "Reading /a.txt...", "Writing /b.txt...", "Editing /c.txt...", "Browser: navigate",
            "Reading image /i.png...", "Writing memory...", "Reading memory...", "web_search", "$ ", "Reading ...",
        ])
        XCTAssertTrue(msg.blocks.allSatisfy { $0.toolStatus == .running }, "unpaired tool uses stay running")
        XCTAssertEqual(msg.blocks.map { $0.toolUseId ?? "nil" }, (1...11).map { String($0) })
        XCTAssertEqual(msg.blocks[0].toolSummary, "List files")
        XCTAssertNil(msg.blocks[1].toolSummary)
        XCTAssertEqual(msg.blocks[0].toolInputArgs, #"{"command":"ls -la"}"#)
        XCTAssertEqual(msg.blocks[4].browserURL, "https://a.example")
        XCTAssertNil(msg.blocks[0].browserURL, "only browser blocks carry a URL")
        XCTAssertEqual(msg.content, "")
    }

    func testToolResultStatusMapping() {
        let parts: [ContentPart] = [
            use("a", "shell_execute", #"{"command":"a"}"#), result("a", "out a", success: true, status: "cancelled"),
            use("b", "shell_execute", #"{"command":"b"}"#), result("b", "out b", success: true, status: "failed"),
            use("c", "shell_execute", #"{"command":"c"}"#), result("c", "out c", success: false, status: "success"),
            use("d", "shell_execute", #"{"command":"d"}"#), result("d", "out d", success: true),
            use("e", "shell_execute", #"{"command":"e"}"#), result("e", "out e", success: false),
            use("f", "shell_execute", #"{"command":"f"}"#), result("f", "out f", success: false, status: "weird"),
        ]
        let msg = chat(raw(.assistant, parts))
        XCTAssertEqual(msg.blocks.map(\.toolStatus), [
            .cancelled, .failed(message: ""), .success, .success, .failed(message: ""), .failed(message: ""),
        ])
        XCTAssertEqual(msg.blocks.map(\.content), ["out a", "out b", "out c", "out d", "out e", "out f"])
        XCTAssertEqual(msg.content, "")
    }

    func testToolResultPairsWithTheLastMatchingBlock() {
        let parts: [ContentPart] = [
            use("dup", "shell_execute", #"{"command":"first"}"#),
            use("dup", "shell_execute", #"{"command":"second"}"#),
            result("dup", "done"),
        ]
        let msg = chat(raw(.assistant, parts))
        XCTAssertEqual(msg.blocks.map(\.content), ["$ first", "done"])
        XCTAssertEqual(msg.blocks.map(\.toolStatus), [.running, .success])
    }

    func testUnpairedToolResultFallsBackToText() {
        let msg = chat(raw(.user, [.text("hi"), result("x", "orphan output"), result("y", "second")]))
        XCTAssertEqual(msg.content, "hi\norphan output\nsecond")
        XCTAssertTrue(msg.blocks.isEmpty)
        XCTAssertEqual(chat(raw(.user, [result("x", "")])).content, "")
    }

    func testToolResultRestoresImagesAndBrowserURL() {
        let parts: [ContentPart] = [
            use("1", "browser_use", #"{"action":"navigate","url":"https://start.example"}"#),
            result("1", "loaded", mediaRef: ref("shot1.jpg"), pageURL: "https://final.example/page"),
            use("2", "browser_use", #"{"action":"get_readable"}"#),
            result("2", "text", snapshot: ToolSnapshot(type: .image, text: nil, mediaRef: ref("snap2.jpg"), duration: 0.5)),
            use("3", "browser_use", #"{"action":"click"}"#),
            result("3", "clicked", pageURL: ""),
            use("4", "shell_execute", #"{"command":"x"}"#),
            result("4", "y", mediaRef: ref("direct.png"), snapshot: ToolSnapshot(type: .image, text: nil, mediaRef: ref("ignored.png"), duration: nil)),
        ]
        let msg = chat(raw(.assistant, parts))
        XCTAssertEqual(msg.blocks.map(\.imageFilePath), ["/media/shot1.jpg", "/media/snap2.jpg", nil, "/media/direct.png"])
        XCTAssertEqual(msg.blocks.map(\.browserURL), [
            "https://final.example/page",
            "https://final.example/page", // inherits the previous pageURL
            "https://final.example/page", // an empty pageURL keeps the inherited one
            nil,
        ])
    }

    func testBrowserURLInheritanceAcrossNonBrowserBlocks() {
        let parts: [ContentPart] = [
            use("1", "browser_use", #"{"action":"navigate","url":"https://one.example"}"#),
            use("2", "shell_execute", #"{"command":"x"}"#),
            use("3", "browser_use", #"{"action":"screenshot"}"#),
            use("4", "browser_use", #"{"action":"navigate","url":""}"#),
        ]
        let msg = chat(raw(.assistant, parts))
        XCTAssertEqual(msg.blocks.map(\.browserURL), ["https://one.example", nil, "https://one.example", "https://one.example"])
    }

    func testToolUseAndToolResultAcrossRowsEachMapIndependently() {
        // Results normally arrive in the next (user) row. Each row is mapped on
        // its own, so the assistant row keeps its tool block running and the
        // tool-result row turns into fallback text; loadSession reconciles them.
        let assistant = chat(raw(.assistant, [.text("Let me check."), use("t", "file_read", #"{"path":"/x"}"#)]))
        XCTAssertEqual(assistant.blocks.map(\.kind), [.text, .fileReadTool(path: "/x")])
        XCTAssertEqual(assistant.blocks[1].toolStatus, .running)
        XCTAssertEqual(assistant.content, "Let me check.")
        let toolRow = raw(.user, [result("t", "file body")])
        XCTAssertTrue(toolRow.isToolResultOnly)
        XCTAssertEqual(chat(toolRow).content, "file body")
    }

    // MARK: Row metadata

    func testInterruptedStreamCountCarriesOver() {
        var message = raw(.assistant, [.text("partial")])
        message.streamInterruptCount = 3
        XCTAssertEqual(chat(message).streamInterruptCount, 3)
    }

    func testErrorInfoMapping() {
        var message = raw(.assistant, [.text("x")])
        message.errorInfo = "Rate limited (429)"
        XCTAssertEqual(chat(message).error, "Rate limited (429)")
        message.errorInfo = "  \n\t"
        XCTAssertNil(chat(message).error, "whitespace-only error is no error")
        message.errorInfo = ""
        XCTAssertNil(chat(message).error)
        message.errorInfo = " padded "
        XCTAssertEqual(chat(message).error, " padded ", "the error string is not trimmed")
    }

    func testTokenUsageMapping() {
        var message = raw(.assistant, [.text("x")])
        message.tokenUsage = StoredTokenUsage(inputTokens: 10, outputTokens: 20, cacheCreationTokens: 30, cacheReadTokens: 40, latestContextTokens: nil)
        var usage = try? XCTUnwrap(chat(message).usage)
        XCTAssertEqual(usage?.inputTokens, 10)
        XCTAssertEqual(usage?.outputTokens, 20)
        XCTAssertEqual(usage?.cacheCreationTokens, 30)
        XCTAssertEqual(usage?.cacheReadTokens, 40)
        XCTAssertEqual(usage?.latestContextTokens, 0)
        message.tokenUsage?.latestContextTokens = 77
        usage = chat(message).usage
        XCTAssertEqual(usage?.latestContextTokens, 77)
    }

    func testModelAttributionDoesNotAffectPresentation() {
        var plain = raw(.assistant, [.text("same")], reasoning: "r")
        plain.tokenUsage = StoredTokenUsage(inputTokens: 1, outputTokens: 2, cacheCreationTokens: 0, cacheReadTokens: 0, latestContextTokens: 3)
        var attributed = plain
        attributed.modelId = "claude-x"
        attributed.modelDisplayName = "Claude X"
        attributed.providerType = "anthropic"
        attributed.providerInstanceId = "inst-1"
        let a = chat(plain), b = chat(attributed)
        XCTAssertEqual(a.content, b.content)
        XCTAssertEqual(a.blocks.map(\.kind), b.blocks.map(\.kind))
        XCTAssertEqual(a.blocks.map(\.content), b.blocks.map(\.content))
        XCTAssertEqual(a.usage?.latestContextTokens, b.usage?.latestContextTokens)
        XCTAssertEqual(attributed.modelId, "claude-x")
        XCTAssertEqual(attributed.modelDisplayName, "Claude X")
        XCTAssertEqual(attributed.providerType, "anthropic")
        XCTAssertEqual(attributed.providerInstanceId, "inst-1")
    }

    // MARK: Bridge rows

    func testBridgeRowMapsToAHiddenChatMessage() {
        for text in RawMessage.internalBridgeTexts {
            let message = raw(.assistant, [.text(text)])
            XCTAssertTrue(message.isInternalBridge)
            let ui = chat(message)
            XCTAssertTrue(ui.isInternalBridge, "the UI sink filters this message out")
            XCTAssertEqual(ui.content, text)
        }
        let normal = chat(raw(.assistant, [.text("A real reply")]))
        XCTAssertFalse(normal.isInternalBridge)
        let userBridge = chat(raw(.user, [.text(RawMessage.internalBridgeText)]))
        XCTAssertFalse(userBridge.isInternalBridge)
    }

    // MARK: toAgentMessage

    func testAgentMessageTextToolUseAndReasoning() {
        let message = raw(.assistant, [
            .text("<system-reminder>kept</system-reminder>hi"),
            use("t1", "file_read", #"{"path":"/a","n":2,"nested":{"k":[true]}}"#),
            use("t2", "shell_execute", "not json"),
        ], reasoning: "because")
        let agent = message.toAgentMessage(mediaResolver: resolver)
        XCTAssertEqual(agent.role, .assistant)
        XCTAssertEqual(agent.reasoningContent, "because")
        XCTAssertFalse(agent.isInterrupted)
        XCTAssertNil(agent.dbMessageId)
        XCTAssertEqual(agent.parts.count, 3)
        guard case .text(let text) = agent.parts[0] else { return XCTFail("text") }
        XCTAssertEqual(text, "<system-reminder>kept</system-reminder>hi", "reminders stay in agent history")
        guard case .toolUse(let id, let name, let input) = agent.parts[1] else { return XCTFail("toolUse") }
        XCTAssertEqual(id, "t1")
        XCTAssertEqual(name, "file_read")
        XCTAssertEqual(input["path"] as? String, "/a")
        XCTAssertEqual(input["n"] as? Int, 2)
        XCTAssertEqual(((input["nested"] as? [String: Any])?["k"] as? [Bool]), [true])
        guard case .toolUse(_, _, let badInput) = agent.parts[2] else { return XCTFail("toolUse") }
        XCTAssertTrue(badInput.isEmpty, "unparseable input becomes an empty dictionary")
    }

    func testAgentMessageToolResultsAndMedia() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mapper-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00])
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D])
        let gif = Data([0x47, 0x49, 0x46, 0x38, 0x39])
        let webp = Data([0x52, 0x49, 0x46, 0x46, 0x00])
        let unknown = Data([0x00, 0x01, 0x02, 0x03])
        let tiny = Data([0xFF, 0xD8])
        for (name, data) in [("j", jpeg), ("p", png), ("g", gif), ("w", webp), ("u", unknown), ("t", tiny)] {
            try data.write(to: dir.appendingPathComponent(name))
        }
        let fileResolver: (MediaRef) -> URL = { dir.appendingPathComponent($0.relativePath) }

        let message = raw(.user, [
            .mediaRef(ref("p", mime: "image/png", linuxPath: "/var/senko/attachments/uploads/p.png")),
            .mediaRef(ref("missing")),
            result("r1", "ok"),
            result("r2", "bad", success: false, status: "success", mediaRef: ref("j", mime: "image/png", linuxPath: "/var/senko/browser/j.jpg")),
            result("r3", "x", mediaRef: ref("g")),
            result("r4", "x", mediaRef: ref("w")),
            result("r5", "x", mediaRef: ref("u", mime: "image/heic")),
            result("r6", "x", mediaRef: ref("t", mime: "image/x")),
            result("r7", "x", mediaRef: ref("missing", linuxPath: "/var/senko/gone.png")),
            result("r8", "x", snapshot: ToolSnapshot(type: .image, text: nil, mediaRef: ref("p"), duration: nil)),
        ])
        let agent = message.toAgentMessage(mediaResolver: fileResolver)
        XCTAssertEqual(agent.role, .user)
        XCTAssertNil(agent.reasoningContent)
        XCTAssertEqual(agent.parts.count, 9, "a missing mediaRef file is dropped")

        guard case .imageData(let data, let mime, let linux) = agent.parts[0] else { return XCTFail("imageData") }
        XCTAssertEqual(data, png)
        XCTAssertEqual(mime, "image/png")
        XCTAssertEqual(linux, "/var/senko/attachments/uploads/p.png")

        struct Expect { let id: String; let output: String; let isError: Bool; let data: Data?; let mime: String?; let linux: String? }
        let expected: [Expect] = [
            Expect(id: "r1", output: "ok", isError: false, data: nil, mime: nil, linux: nil),
            Expect(id: "r2", output: "bad", isError: true, data: jpeg, mime: "image/jpeg", linux: "/var/senko/browser/j.jpg"),
            Expect(id: "r3", output: "x", isError: false, data: gif, mime: "image/gif", linux: nil),
            Expect(id: "r4", output: "x", isError: false, data: webp, mime: "image/webp", linux: nil),
            Expect(id: "r5", output: "x", isError: false, data: unknown, mime: "image/heic", linux: nil),
            Expect(id: "r6", output: "x", isError: false, data: tiny, mime: "image/x", linux: nil),
            Expect(id: "r7", output: "x", isError: false, data: nil, mime: nil, linux: "/var/senko/gone.png"),
            Expect(id: "r8", output: "x", isError: false, data: nil, mime: nil, linux: nil),
        ]
        for (index, want) in expected.enumerated() {
            guard case .toolResult(let id, let name, let content, let isError, let imageData, let imageMime, let pageURL, let imageLinux) = agent.parts[index + 1] else {
                XCTFail("toolResult at \(index + 1)"); continue
            }
            XCTAssertEqual(id, want.id)
            XCTAssertEqual(name, "", "the tool name is not persisted with results")
            XCTAssertEqual(content, want.output)
            XCTAssertEqual(isError, want.isError, want.id)
            XCTAssertEqual(imageData, want.data, want.id)
            XCTAssertEqual(imageMime, want.mime, want.id)
            XCTAssertNil(pageURL, "pageURL is not carried into agent history")
            XCTAssertEqual(imageLinux, want.linux, want.id)
        }
    }
}
