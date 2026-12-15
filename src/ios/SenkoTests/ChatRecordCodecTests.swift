import XCTest
@testable import Senko

/// Characterisation tests for the chat record codecs: the JSON stored in
/// `messages.parts_json` and `messages.token_usage`, plus the Codable shape of
/// the other record structs, and the `part_flags` bitmask.
///
/// About key order: production writes these columns with a plain
/// `JSONEncoder()`, and Foundation emits keyed containers in hash order, which
/// changes from one encode to the next. Nothing that reads the columns can
/// depend on key order (the part_flags substring test is the only raw-text
/// reader, and it matches `"type":"…"` alone). So the byte-exact goldens are
/// taken with `.sortedKeys`. They pin key names, value encoding, string
/// escaping (including `\/`), number and date encoding, and nil omission. A
/// second check asserts that the production encoder produces the same JSON
/// object.
final class ChatRecordCodecTests: XCTestCase {

    // MARK: Helpers

    private func sortedJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try XCTUnwrap(String(data: encoder.encode(value), encoding: .utf8))
    }

    private func jsonObject(_ data: Data) throws -> NSObject {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? NSObject)
    }

    /// Golden check plus round trip: encoding matches the fixture byte for
    /// byte, the production encoder yields the same object, and decoding the
    /// fixture then encoding again reproduces it.
    private func assertGolden<T: Codable & Equatable>(
        _ value: T, _ fixture: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertEqual(try sortedJSON(value), fixture, "sorted-key encoding", file: file, line: line)

        let production = try JSONEncoder().encode(value)
        XCTAssertEqual(try jsonObject(production), try jsonObject(Data(fixture.utf8)),
                       "production encoder must emit the same JSON object", file: file, line: line)

        let decoded = try JSONDecoder().decode(T.self, from: Data(fixture.utf8))
        XCTAssertEqual(decoded, value, "decode(fixture) == value", file: file, line: line)
        XCTAssertEqual(try sortedJSON(decoded), fixture, "decode → encode round trip", file: file, line: line)
    }

    private let fullRef = MediaRef(
        id: "m1", relativePath: "media/a b.png", mimeType: "image/png",
        originalFileName: "Fotó 1.png", linuxPath: "/var/senko/attachments/uploads/a b.png")
    private let bareRef = MediaRef(
        id: "m2", relativePath: "media/x.jpg", mimeType: "image/jpeg", originalFileName: nil)
    private let fixedDate = Date(timeIntervalSinceReferenceDate: 1000.5)

    // MARK: ContentPart

    func testTextPartGolden() throws {
        try assertGolden(ContentPart.text("hello"), #"{"type":"text","value":"hello"}"#)
    }

    func testEmptyTextPartGolden() throws {
        try assertGolden(ContentPart.text(""), #"{"type":"text","value":""}"#)
    }

    func testUnicodeAndEscapedTextPartGolden() throws {
        try assertGolden(
            ContentPart.text("héllo 🦊 狐 \"q\" \\ /path\n\ttab \u{0001}"),
            #"{"type":"text","value":"héllo 🦊 狐 \"q\" \\ \/path\n\ttab \u0001"}"#)
    }

    func testMediaRefPartWithAllFieldsGolden() throws {
        try assertGolden(
            ContentPart.mediaRef(fullRef),
            #"{"type":"mediaRef","value":{"id":"m1","linuxPath":"\/var\/senko\/attachments\/uploads\/a b.png","mimeType":"image\/png","originalFileName":"Fotó 1.png","relativePath":"media\/a b.png"}}"#)
    }

    func testMediaRefPartOmitsNilFields() throws {
        try assertGolden(
            ContentPart.mediaRef(bareRef),
            #"{"type":"mediaRef","value":{"id":"m2","mimeType":"image\/jpeg","relativePath":"media\/x.jpg"}}"#)
    }

    func testToolUsePartWithNestedJSONInputGolden() throws {
        let use = ToolUse(
            toolUseId: "tu_1", name: "shell_execute",
            input: #"{"command":"ls -la /tmp","opts":{"deep":[1,2,{"k":"ü"}]}}"#,
            description: "List temp", thoughtSignature: "sig==")
        try assertGolden(
            ContentPart.toolUse(use),
            #"{"type":"toolUse","value":{"description":"List temp","input":"{\"command\":\"ls -la \/tmp\",\"opts\":{\"deep\":[1,2,{\"k\":\"ü\"}]}}","name":"shell_execute","thoughtSignature":"sig==","toolUseId":"tu_1"}}"#)
    }

    func testToolUsePartWithEmptyInputAndNoOptionals() throws {
        let use = ToolUse(toolUseId: "tu_2", name: "memory_get", input: "", description: nil, thoughtSignature: nil)
        try assertGolden(
            ContentPart.toolUse(use),
            #"{"type":"toolUse","value":{"input":"","name":"memory_get","toolUseId":"tu_2"}}"#)
    }

    func testToolResultPartWithTextSnapshotGolden() throws {
        let result = ToolResult(
            toolUseId: "tu_1", output: "ok\n", success: true, mediaRef: nil,
            snapshot: ToolSnapshot(type: .text, text: "last line", mediaRef: nil, duration: 1.25),
            pageURL: nil, status: "success")
        try assertGolden(
            ContentPart.toolResult(result),
            #"{"type":"toolResult","value":{"output":"ok\n","snapshot":{"duration":1.25,"text":"last line","type":"text"},"status":"success","success":true,"toolUseId":"tu_1"}}"#)
    }

    func testToolResultPartWithImageSnapshotAndPageURLGolden() throws {
        let result = ToolResult(
            toolUseId: "tu_3", output: "", success: false, mediaRef: bareRef,
            snapshot: ToolSnapshot(type: .image, text: nil, mediaRef: bareRef, duration: nil),
            pageURL: "https://example.com/a?b=1&c=ü", status: "cancelled")
        try assertGolden(
            ContentPart.toolResult(result),
            #"{"type":"toolResult","value":{"mediaRef":{"id":"m2","mimeType":"image\/jpeg","relativePath":"media\/x.jpg"},"output":"","pageURL":"https:\/\/example.com\/a?b=1&c=ü","snapshot":{"mediaRef":{"id":"m2","mimeType":"image\/jpeg","relativePath":"media\/x.jpg"},"type":"image"},"status":"cancelled","success":false,"toolUseId":"tu_3"}}"#)
    }

    func testLegacyToolResultWithoutStatusGolden() throws {
        let result = ToolResult(toolUseId: "tu_4", output: "x", success: true, mediaRef: nil, snapshot: nil, pageURL: nil, status: nil)
        try assertGolden(
            ContentPart.toolResult(result),
            #"{"type":"toolResult","value":{"output":"x","success":true,"toolUseId":"tu_4"}}"#)
    }

    func testPartsArrayGolden() throws {
        let parts: [ContentPart] = [
            .text("a"),
            .toolUse(ToolUse(toolUseId: "t", name: "n", input: "{}", description: nil, thoughtSignature: nil)),
        ]
        try assertGolden(parts, #"[{"type":"text","value":"a"},{"type":"toolUse","value":{"input":"{}","name":"n","toolUseId":"t"}}]"#)
    }

    func testDecodeAcceptsAnyKeyOrder() throws {
        // Rows on disk were written in hash order, so "value" often comes first.
        let json = #"[{"value":"hi","type":"text"},{"value":{"relativePath":"r","id":"i","mimeType":"m"},"type":"mediaRef"}]"#
        let parts = try JSONDecoder().decode([ContentPart].self, from: Data(json.utf8))
        XCTAssertEqual(parts, [.text("hi"), .mediaRef(MediaRef(id: "i", relativePath: "r", mimeType: "m", originalFileName: nil))])
    }

    func testDecodeRejectsUnknownPartType() {
        let json = #"{"type":"image","value":"x"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(ContentPart.self, from: Data(json.utf8)))
    }

    func testDecodeRejectsMismatchedValueShape() {
        XCTAssertThrowsError(try JSONDecoder().decode(ContentPart.self, from: Data(#"{"type":"text","value":{"a":1}}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(ContentPart.self, from: Data(#"{"type":"toolUse","value":"x"}"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(ContentPart.self, from: Data(#"{"type":"text"}"#.utf8)))
    }

    func testDecodeIgnoresUnknownExtraKeys() throws {
        let json = #"{"type":"toolResult","extra":1,"value":{"output":"o","success":false,"toolUseId":"t","future":"x"}}"#
        let part = try JSONDecoder().decode(ContentPart.self, from: Data(json.utf8))
        XCTAssertEqual(part, .toolResult(ToolResult(toolUseId: "t", output: "o", success: false, mediaRef: nil, snapshot: nil, pageURL: nil, status: nil)))
    }

    // MARK: token_usage column

    func testStoredTokenUsageGolden() throws {
        try assertGolden(
            StoredTokenUsage(inputTokens: 1200, outputTokens: 34, cacheCreationTokens: 0, cacheReadTokens: 900, latestContextTokens: 2100),
            #"{"cacheCreationTokens":0,"cacheReadTokens":900,"inputTokens":1200,"latestContextTokens":2100,"outputTokens":34}"#)
    }

    func testStoredTokenUsageWithoutLatestContextGolden() throws {
        try assertGolden(
            StoredTokenUsage(inputTokens: 1, outputTokens: 2, cacheCreationTokens: 3, cacheReadTokens: 4, latestContextTokens: nil),
            #"{"cacheCreationTokens":3,"cacheReadTokens":4,"inputTokens":1,"outputTokens":2}"#)
    }

    // MARK: Other record structs (Codable shape, default date strategy)

    func testRawMessageCodableShape() throws {
        var message = RawMessage(id: "r1", sessionId: "s1", role: .assistant, parts: [.text("hi")],
                                 createdAt: fixedDate, tokenUsage: nil, reasoningContent: "think")
        message.modelId = "gpt-5"
        message.providerType = "openAI"
        message.errorInfo = "boom"
        message.streamInterruptCount = 2
        message.sortOrder = 7
        try assertGolden(
            message,
            #"{"createdAt":1000.5,"errorInfo":"boom","id":"r1","modelId":"gpt-5","parts":[{"type":"text","value":"hi"}],"providerType":"openAI","reasoningContent":"think","role":"assistant","sessionId":"s1","sortOrder":7,"streamInterruptCount":2}"#)
    }

    func testRawMessageDefaults() throws {
        let message = RawMessage(id: "r2", sessionId: "s1", role: .user, parts: [], createdAt: fixedDate)
        XCTAssertNil(message.tokenUsage)
        XCTAssertNil(message.reasoningContent)
        XCTAssertEqual(message.streamInterruptCount, 0)
        XCTAssertEqual(message.sortOrder, 0)
        XCTAssertNil(message.errorInfo)
        XCTAssertNil(message.modelId)
        XCTAssertNil(message.modelDisplayName)
        XCTAssertNil(message.providerType)
        XCTAssertNil(message.providerInstanceId)
        try assertGolden(
            message,
            #"{"createdAt":1000.5,"id":"r2","parts":[],"role":"user","sessionId":"s1","sortOrder":0,"streamInterruptCount":0}"#)
    }

    func testCompactMarkerCodableShape() throws {
        let marker = CompactMarker(id: "c1", sessionId: "s1", summary: "sum", firstKeptSortOrder: 4, compactedCount: 3,
                                   createdAt: fixedDate, uiBoundarySortOrder: nil, boundaryMessageId: nil,
                                   firstKeptMessageId: "r9", lastCompactedMessageId: "r8", version: 2)
        XCTAssertEqual(
            try sortedJSON(marker),
            #"{"compactedCount":3,"createdAt":1000.5,"firstKeptMessageId":"r9","firstKeptSortOrder":4,"id":"c1","lastCompactedMessageId":"r8","sessionId":"s1","summary":"sum","version":2}"#)
        let legacy = CompactMarker(id: "c0", sessionId: "s", summary: "", firstKeptSortOrder: 0, compactedCount: 0,
                                   createdAt: fixedDate, uiBoundarySortOrder: 1, boundaryMessageId: "b",
                                   firstKeptMessageId: nil, lastCompactedMessageId: nil)
        XCTAssertEqual(legacy.version, 1)
    }

    func testChatFolderCodableShape() throws {
        let folder = ChatFolder(id: "f1", name: "Work", icon: nil, color: "ember", origin: "ai", sortIndex: 2,
                                pinnedAt: fixedDate, desc: nil, createdAt: fixedDate, updatedAt: fixedDate)
        try assertGolden(
            folder,
            #"{"color":"ember","createdAt":1000.5,"id":"f1","name":"Work","origin":"ai","pinnedAt":1000.5,"sortIndex":2,"updatedAt":1000.5}"#)
        let defaults = ChatFolder(name: "x")
        XCTAssertEqual(defaults.origin, "manual")
        XCTAssertEqual(defaults.sortIndex, 0)
        XCTAssertFalse(defaults.isPinned)
        XCTAssertTrue(folder.isPinned)
    }

    func testChatSessionCodableShapeAndCheapEquality() throws {
        let session = ChatSession(id: "s1", title: "T", category: nil, modelId: "m", createdAt: fixedDate, updatedAt: fixedDate,
                                  lastMessage: "last", source: nil, lastSyncedAt: nil, remoteDeviceId: nil,
                                  remoteDeviceName: nil, pinnedAt: nil, folderId: "f1")
        XCTAssertEqual(
            try sortedJSON(session),
            #"{"createdAt":1000.5,"folderId":"f1","id":"s1","lastMessage":"last","modelId":"m","title":"T","updatedAt":1000.5}"#)
        XCTAssertTrue(session.isFiled)
        XCTAssertFalse(session.isPinned)
        XCTAssertFalse(session.isRemote)

        // Equality ignores lastMessage / modelId / createdAt, compares the rest.
        var other = session
        other.lastMessage = "something else entirely"
        XCTAssertEqual(session, other)
        XCTAssertEqual(session.hashValue, other.hashValue)
        other.folderId = nil
        XCTAssertNotEqual(session, other)
        var renamed = session
        renamed.title = "U"
        XCTAssertNotEqual(session, renamed)
        let differentModel = ChatSession(id: "s1", title: "T", category: nil, modelId: "other", createdAt: Date(), updatedAt: fixedDate,
                                         lastMessage: "last", source: nil, lastSyncedAt: nil, remoteDeviceId: nil,
                                         remoteDeviceName: nil, pinnedAt: nil, folderId: "f1")
        XCTAssertEqual(session, differentModel)
    }

    func testToolResultURLTruncation() {
        XCTAssertEqual(ToolResult.truncateURL("short"), "short")
        let long = String(repeating: "a", count: 300) + String(repeating: "b", count: 300)
        let truncated = ToolResult.truncateURL(long)
        let marker = "…[truncated]…"
        let keep = (512 - marker.count) / 2
        XCTAssertEqual(truncated, String(repeating: "a", count: keep) + marker + String(repeating: "b", count: keep))
        XCTAssertEqual(ToolResult.truncateURL("abcdefghij", maxLength: 10), "abcdefghij")
    }

    // MARK: part_flags

    func testPartFlagBitValues() {
        XCTAssertEqual(ChatStore.partFlagHasText, 1)
        XCTAssertEqual(ChatStore.partFlagHasToolUse, 2)
    }

    func testPartFlagsFromDecodedPartsTable() {
        let use = ContentPart.toolUse(ToolUse(toolUseId: "t", name: "n", input: "{}", description: nil, thoughtSignature: nil))
        let result = ContentPart.toolResult(ToolResult(toolUseId: "t", output: "o", success: true, mediaRef: nil, snapshot: nil, pageURL: nil, status: nil))
        let media = ContentPart.mediaRef(bareRef)
        let table: [([ContentPart], Int)] = [
            ([], 0),
            ([.text("hi")], 1),
            ([.text("")], 1),           // an empty text part still sets the bit
            ([use], 2),
            ([.text("a"), use], 3),
            ([use, .text("a"), .text("b"), use], 3),
            ([result], 0),
            ([media], 0),
            ([media, result], 0),
            ([media, .text("caption")], 1),
            ([result, use], 2),
        ]
        for (parts, expected) in table {
            XCTAssertEqual(ChatStore.partFlags(for: parts), expected, "\(parts)")
        }
    }

    func testPartFlagsFromJSONMatchesDecodedPathForProductionEncoding() throws {
        let use = ContentPart.toolUse(ToolUse(toolUseId: "t", name: "n", input: #"{"type":"text"}"#, description: nil, thoughtSignature: nil))
        let samples: [[ContentPart]] = [
            [], [.text("x")], [use], [.text("x"), use], [.mediaRef(fullRef)],
            [.toolResult(ToolResult(toolUseId: "t", output: "o", success: true, mediaRef: nil, snapshot: nil, pageURL: nil, status: nil))],
        ]
        for parts in samples {
            let json = try XCTUnwrap(String(data: JSONEncoder().encode(parts), encoding: .utf8))
            // The tool input embeds `"type":"text"` but escaped, so it never
            // matches the raw substring test.
            XCTAssertEqual(ChatStore.partFlags(fromPartsJSON: json), ChatStore.partFlags(for: parts), json)
        }
    }

    func testPartFlagsFromJSONSubstringTable() {
        let table: [(String, Int)] = [
            ("", 0),
            ("[]", 0),
            (#"[{"type":"text","value":"a"}]"#, 1),
            (#"[{"value":"a","type":"text"}]"#, 1),
            (#"[{"type":"toolUse","value":{}}]"#, 2),
            (#"[{"type":"text"},{"type":"toolUse"}]"#, 3),
            (#"[{"type": "text"}]"#, 0),        // spaced JSON never matched the LIKE either
            (#"[{"type":"toolResult","value":{}}]"#, 0),
            (#"[{"type":"mediaRef","value":{}}]"#, 0),
            (#"[{"type":"textual"}]"#, 0),      // the closing quote is part of the pattern
        ]
        for (json, expected) in table {
            XCTAssertEqual(ChatStore.partFlags(fromPartsJSON: json), expected, json)
        }
    }

    func testPartFlagsSQLExpressionGolden() {
        XCTAssertEqual(
            ChatStore.partFlagsSQLExpr("rm.parts_json"),
            #"((CASE WHEN rm.parts_json LIKE '%"type":"text"%' THEN 1 ELSE 0 END) | (CASE WHEN rm.parts_json LIKE '%"type":"toolUse"%' THEN 2 ELSE 0 END))"#)
        XCTAssertEqual(
            ChatStore.partFlagsSQLExpr("?4"),
            #"((CASE WHEN ?4 LIKE '%"type":"text"%' THEN 1 ELSE 0 END) | (CASE WHEN ?4 LIKE '%"type":"toolUse"%' THEN 2 ELSE 0 END))"#)
    }

    // MARK: Record predicates

    func testIsToolResultOnly() {
        let result = ContentPart.toolResult(ToolResult(toolUseId: "t", output: "o", success: true, mediaRef: nil, snapshot: nil, pageURL: nil, status: nil))
        func raw(_ role: MessageRole, _ parts: [ContentPart]) -> RawMessage {
            RawMessage(id: "i", sessionId: "s", role: role, parts: parts, createdAt: fixedDate)
        }
        XCTAssertTrue(raw(.user, [result]).isToolResultOnly)
        XCTAssertTrue(raw(.user, [result, result]).isToolResultOnly)
        XCTAssertFalse(raw(.user, []).isToolResultOnly)
        XCTAssertFalse(raw(.user, [result, .text("x")]).isToolResultOnly)
        XCTAssertFalse(raw(.assistant, [result]).isToolResultOnly)
    }

    func testIsInterruptedTailTable() {
        let result = ContentPart.toolResult(ToolResult(toolUseId: "t", output: "o", success: true, mediaRef: nil, snapshot: nil, pageURL: nil, status: nil))
        let use = ContentPart.toolUse(ToolUse(toolUseId: "t", name: "n", input: "{}", description: nil, thoughtSignature: nil))
        let stop = ContentPart.text("Note: The user stopped the previous response. Continue.")
        let table: [(MessageRole, [ContentPart], Bool)] = [
            (.user, [], false),
            (.user, [result], true),
            (.user, [result, result], true),
            (.user, [result, .text("x")], false),
            (.user, [stop], true),
            (.user, [stop, .text("more")], false),
            (.user, [.text("hello")], false),
            (.user, [use], false),
            (.assistant, [], false),
            (.assistant, [.text("done")], false),
            (.assistant, [.text("calling"), use], true),
            (.assistant, [stop], false),
            (.assistant, [result], false),
        ]
        for (role, parts, expected) in table {
            XCTAssertEqual(ChatStore.isInterruptedTail(role: role, parts: parts), expected, "\(role) \(parts)")
        }
    }

    func testInternalBridgeRecognition() {
        XCTAssertEqual(RawMessage.internalBridgeTexts.count, 2)
        XCTAssertEqual(RawMessage.internalBridgeTexts.first, RawMessage.internalBridgeText)
        XCTAssertTrue(RawMessage.internalBridgeText.hasPrefix("(Interrupted mid-task by a new user message."))
        for text in RawMessage.internalBridgeTexts {
            XCTAssertTrue(RawMessage.isInternalBridgeText(text))
            XCTAssertTrue(RawMessage.isInternalBridgeText("  \n" + text + "\n "))
            XCTAssertFalse(RawMessage.isInternalBridgeText(text + " extra"))
            XCTAssertTrue(RawMessage(id: "b", sessionId: "s", role: .assistant, parts: [.text(text)], createdAt: fixedDate).isInternalBridge)
            XCTAssertFalse(RawMessage(id: "b", sessionId: "s", role: .user, parts: [.text(text)], createdAt: fixedDate).isInternalBridge)
            XCTAssertFalse(RawMessage(id: "b", sessionId: "s", role: .assistant, parts: [.text(text), .text("x")], createdAt: fixedDate).isInternalBridge)
        }
        XCTAssertTrue(RawMessage.isInternalBridgeText("(Interrupted mid-task to handle your new message. Will return to the prior task after.)"))
        XCTAssertFalse(RawMessage.isInternalBridgeText(""))
        XCTAssertFalse(RawMessage(id: "b", sessionId: "s", role: .assistant, parts: [], createdAt: fixedDate).isInternalBridge)
    }
}
