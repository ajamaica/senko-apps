import XCTest
@testable import Senko

/// Behaviour the independent rewrites dropped and that was put back. Each case
/// pins a value users see, so a later rewrite cannot lose it silently.
final class RewriteBehaviourRegressionTests: XCTestCase {
    private func model(_ id: String) -> LLMModel { LLMModel(id: id, displayName: id, provider: "custom") }

    func testOutputModalityKeywordsCoverUncataloguedMediaModels() {
        XCTAssertEqual(LLMModel.inferOutputModality(id: "gpt-5-image", displayName: ""), .imageOutput)
        XCTAssertEqual(LLMModel.inferOutputModality(id: "gemini-3.8-flash-image-preview", displayName: ""), .imageOutput)
        XCTAssertEqual(LLMModel.inferOutputModality(id: "acme-img-gen", displayName: ""), .imageOutput)
        XCTAssertEqual(LLMModel.inferOutputModality(id: "gpt-audio-mini", displayName: ""), .audioOutput)
        XCTAssertEqual(LLMModel.inferOutputModality(id: "acme-video-generation", displayName: ""), .videoOutput)
        XCTAssertNil(LLMModel.inferOutputModality(id: "plain-chat", displayName: ""))
    }

    func testDedicatedVoiceKeywords() {
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "acme-transcribing", displayName: ""), [.audioInput, .textOutput])
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "speech2text-large", displayName: ""), [.audioInput, .textOutput])
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "text2speech-1", displayName: ""), [.textInput, .audioOutput])
        XCTAssertEqual(LLMModel.inferDedicatedVoiceModality(id: "acme-voice-output", displayName: ""), [.textInput, .audioOutput])
    }

    func testGrok3FallbackWindowStaysSmall() {
        XCTAssertEqual(model("grok-3-mini").contextWindowTokens, 131_072)
        XCTAssertEqual(model("grok-4").contextWindowTokens, 256_000)
    }

    func testDisplayNameKeepsAbbreviationsUpperCase() {
        XCTAssertEqual(modelDisplayName(from: "qwen-vl-max"), "Qwen VL Max")
        XCTAssertEqual(modelDisplayName(from: "sdxl/base-xl-fp16"), "Sdxl Base XL FP16")
        XCTAssertEqual(modelDisplayName(from: "gpt-4o"), "GPT 4o")
    }

    func testSpokenTextDropsTableRulesAndKeepsParagraphBreaks() {
        XCTAssertEqual(VoiceTextSanitizer.sanitize("a | b\n--- | ---\n1 | 2"), "a b\n\n1 2")
        XCTAssertEqual(VoiceTextSanitizer.sanitize("a | b\n:--- | ---:\n1 | 2"), "a b\n\n1 2")
        XCTAssertEqual(VoiceTextSanitizer.sanitize("Para.\n\n- first"), "Para.\n\nfirst")
        XCTAssertTrue(VoiceTextSanitizer.sanitize("| https://a.com/x|next |").hasSuffix("next"))
    }

    func testToolRowsNameTheFileAndFallBackToContent() {
        XCTAssertEqual(AssistantBlock(kind: .fileReadTool(path: "/var/senko/work/notes.txt"), content: "").toolDescription, "notes.txt")
        XCTAssertEqual(AssistantBlock(kind: .fileEditTool(path: "/var/senko/work"), content: "").toolDescription, "Edit file")
        XCTAssertEqual(AssistantBlock(kind: .shellTool(command: ""), content: "$ ls -la\nfile").toolDescription, "ls -la")
        XCTAssertEqual(AssistantBlock(kind: .browserTool(action: ""), content: "Browser: open page\nmore").toolDescription, "open page")
        XCTAssertEqual(AssistantBlock(kind: .shellTool(command: "pwd"), content: "$ ls").toolDescription, "pwd")
    }

    func testAttachmentLinkAcceptsThePreRenameGuestRoot() {
        let old = AttachmentMeta(path: "/var/minis/attachments/uploads/x.jpg", size: 1, modified: Date())
        let current = AttachmentMeta(path: "/var/senko/attachments/uploads/x.jpg", size: 1, modified: Date())
        XCTAssertEqual(old.senkoURL, "senko://attachments/uploads/x.jpg")
        XCTAssertEqual(current.senkoURL, "senko://attachments/uploads/x.jpg")
    }

    func testAttachmentLegacyRootBoundariesPreserveRawSuffixes() {
        let paths = [
            ("/var/minis", "/var/senko"), ("/var/minis/", "senko://"),
            ("/var/minis/../x.jpg", "senko://../x.jpg"),
            ("/var/minis/a%2Fb.png", "senko://a%2Fb.png"),
            ("/var/minisx/a.jpg", "/var/minisx/a.jpg"),
            ("//var/minis/", "//var/minis/"), ("/var/Minis/", "/var/Minis/"),
        ]
        for (path, expected) in paths {
            XCTAssertEqual(AttachmentMeta(path: path, size: 0, modified: Date()).senkoURL, expected)
        }
    }

    func testBridgeNoteCarriedOnlyByATextBlockStaysHidden() {
        for text in RawMessage.internalBridgeTexts {
            let block = AssistantBlock(kind: .text, content: text)
            XCTAssertTrue(ChatMessage(role: .assistant, content: "", blocks: [block]).isInternalBridge)
            XCTAssertTrue(ChatMessage(role: .assistant, content: text).isInternalBridge)
            XCTAssertFalse(ChatMessage(role: .user, content: "", blocks: [block]).isInternalBridge)
            XCTAssertFalse(ChatMessage(role: .assistant, content: "Done.", blocks: [block]).isInternalBridge)
            let second = AssistantBlock(kind: .text, content: "More")
            XCTAssertFalse(ChatMessage(role: .assistant, content: "", blocks: [block, second]).isInternalBridge)
            let thinking = AssistantBlock(kind: .thinking, content: text)
            XCTAssertFalse(ChatMessage(role: .assistant, content: "", blocks: [thinking]).isInternalBridge)
        }
    }

    func testFileLinkSubPathsMayNotClimbAboveTheirFolder() {
        for inside in ["notes.txt", "a/b/c.txt", "a/../b.txt", "./a.txt", "a/./b/../c", "a//b", "..hidden", "a/..b/c", ""] {
            XCTAssertTrue(senkoSubPathStaysBelowRoot(inside), inside)
        }
        for outside in ["..", "../x", "a/../../x", "./../x", "a/b/../../../x", "//../x", "../SenkoConfig/mcp-servers/s.json"] {
            XCTAssertFalse(senkoSubPathStaysBelowRoot(outside), outside)
        }
    }

    func testCommonFolderLinkCannotClimbOutOfItsFolder() throws {
        let folder = AIChatViewModel.senkoSharedPersistentDir
        let name = "climb-\(UUID().uuidString).txt"
        let outside = folder.deletingLastPathComponent().appendingPathComponent(name)
        let inside = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: outside)
        try Data("x".utf8).write(to: inside)
        defer { try? FileManager.default.removeItem(at: outside); try? FileManager.default.removeItem(at: inside) }
        XCTAssertNil(resolveSenkoFileURL(url: try XCTUnwrap(URL(string: "senko://shared/../\(name)")), sessionID: nil))
        XCTAssertNil(resolveSenkoFileURL(url: try XCTUnwrap(URL(string: "senko://shared/%2E%2E/\(name)")), sessionID: nil))
        XCTAssertEqual(resolveSenkoFileURL(url: try XCTUnwrap(URL(string: "senko://shared/\(name)")), sessionID: nil)?.lastPathComponent, name)
    }

    func testSearchPreviewDropsReminderBeforeTheAttachedFilesBlock() async {
        typealias F = ChatStoreFixtures
        let fx = ChatStoreFixture()
        let session = await fx.store.createSession(modelId: "m", title: "Reminders")
        await fx.store.appendMessages([
            F.message(session.id, .user, [.text("zebra first <system-reminder>about <user-attached-files></system-reminder> zebra last")], at: 1, id: "r1"),
            F.message(session.id, .user, [.text("zebra top\n\n<system-reminder>note</system-reminder>\n\n<user-attached-files>\na.png\n</user-attached-files>\n\nzebra end")], at: 2, id: "r2"),
        ])
        let hits = await fx.store.searchMessages(keywords: ["zebra"])
        let snippets = Dictionary(uniqueKeysWithValues: hits.map { ($0.messageId, $0.snippet) })
        XCTAssertEqual(snippets["r1"]?.contains("zebra last"), true)
        XCTAssertEqual(snippets["r1"]?.contains("system-reminder"), false)
        XCTAssertEqual(snippets["r2"]?.contains("zebra end"), true)
        XCTAssertEqual(snippets["r2"]?.contains("user-attached-files"), false)
        await fx.tearDown()
    }

    func testSearchPreviewLabelsForToolCalls() async {
        typealias F = ChatStoreFixtures
        let fx = ChatStoreFixture()
        let session = await fx.store.createSession(modelId: "m", title: "Tools")
        await fx.store.appendMessages([
            F.message(session.id, .assistant, [F.toolUse("browser_use", #"{"action":"click"}"#)], at: 1, id: "t1"),
            F.message(session.id, .assistant, [F.toolUse("browser_use", #"{"url":"https://example.com/zebra"}"#)], at: 2, id: "t2"),
            F.message(session.id, .assistant, [F.toolUse("memory_write", #"{"content":"likes zebra tea"}"#)], at: 3, id: "t3"),
            F.message(session.id, .assistant, [F.toolUse("memory_get", #"{"keywords":["zebra","tea"]}"#)], at: 4, id: "t4"),
            F.message(session.id, .assistant, [F.toolUse("shell_execute", #"{"command":""}"#)], at: 5, id: "t5"),
        ])
        let hits = await fx.store.searchMessages(keywords: ["e"])
        let snippets = Dictionary(uniqueKeysWithValues: hits.map { ($0.messageId, $0.snippet) })
        XCTAssertEqual(snippets["t1"], "browser_use click")
        XCTAssertEqual(snippets["t2"], "browse https://example.com/zebra")
        XCTAssertEqual(snippets["t3"], "memory_write: likes zebra tea")
        XCTAssertEqual(snippets["t4"], "memory_get: zebra, tea")
        XCTAssertEqual(snippets["t5"], "🔧 shell_execute")
        await fx.tearDown()
    }
}
