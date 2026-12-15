import XCTest
@testable import Senko

/// Unit tests for `TurnRecordBuilder` and `TurnErrorTarget`, with media
/// saving and attribution injected.
@MainActor
final class TurnRecordBuilderTests: XCTestCase {

    private func builder(saved: @escaping (Data, String, String?) -> MediaRef = { _, mime, path in
        MediaRef(id: "m", relativePath: "s/attachments/m", mimeType: mime, originalFileName: nil, linuxPath: path)
    }, attribution: TurnAttribution? = nil) -> TurnRecordBuilder {
        var b = TurnRecordBuilder(sessionId: "s", saveImage: { saved($0, $1, $2) }, attribution: { _ in attribution })
        b.newRowId = { "row-1" }
        b.now = { Date(timeIntervalSince1970: 42) }
        return b
    }

    func testRowFieldsComeFromTheMessageAndOptions() async {
        var message = AgentMessage(role: .user, parts: [.text("hi")])
        message.reasoningContent = "mine"
        let row = await builder().record(for: message)
        XCTAssertEqual(row.id, "row-1")
        XCTAssertEqual(row.sessionId, "s")
        XCTAssertEqual(row.role, .user)
        XCTAssertEqual(row.createdAt, Date(timeIntervalSince1970: 42))
        XCTAssertEqual(row.parts, [.text("hi")])
        XCTAssertEqual(row.reasoningContent, "mine")
        XCTAssertEqual(row.streamInterruptCount, 0)
        XCTAssertNil(row.tokenUsage)
        XCTAssertEqual(row.sortOrder, 0)
        XCTAssertNil(row.errorInfo)
    }

    /// A picture-only message whose picture could not be saved is stored with a note saying so, never empty.
    func testAPictureThatCouldNotBeSavedLeavesANote() async {
        var b = TurnRecordBuilder(sessionId: "s", saveImage: { _, _, _ in nil }, attribution: { _ in nil })
        b.newRowId = { "row-1" }
        let row = await b.record(for: AgentMessage(role: .user, parts: [.imageData(data: Data([1]), mimeType: "image/png")]))
        XCTAssertEqual(row.parts, [.text(TurnRecordBuilder.unsavedPictureNote)])
        let mixed = await b.record(for: AgentMessage(role: .user, parts: [
            .text("look"), .imageData(data: Data([1]), mimeType: "image/png"),
        ]))
        XCTAssertEqual(mixed.parts, [.text("look"), .text(TurnRecordBuilder.unsavedPictureNote)])
    }

    func testImagesAreSavedInPartOrder() async {
        var calls: [String] = []
        let b = builder(saved: { _, mime, path in
            calls.append(mime)
            return MediaRef(id: mime, relativePath: "r/\(mime)", mimeType: mime, originalFileName: nil, linuxPath: path)
        })
        let message = AgentMessage(role: .user, parts: [
            .imageData(data: Data([1]), mimeType: "image/png"),
            .text("between"),
            .imageData(data: Data([2]), mimeType: "image/jpeg", linuxPath: "/var/senko/x.jpg"),
        ])
        let row = await b.record(for: message)
        XCTAssertEqual(calls, ["image/png", "image/jpeg"])
        guard case .mediaRef(let first) = row.parts[0], case .mediaRef(let second) = row.parts[2] else {
            return XCTFail("media parts expected")
        }
        XCTAssertEqual(first.mimeType, "image/png")
        XCTAssertNil(first.linuxPath)
        XCTAssertEqual(second.linuxPath, "/var/senko/x.jpg")
    }

    func testAttributionIsOnlyAppliedWithAnEntryId() async {
        let source = TurnAttribution(modelId: "m", displayName: "M", providerType: nil, providerInstanceId: "i")
        let b = builder(attribution: source)
        let message = AgentMessage(role: .assistant, parts: [.text("a")])
        let none = await b.record(for: message)
        XCTAssertNil(none.modelId)
        var options = TurnRecordOptions()
        options.modelEntryId = "e"
        let attributed = await b.record(for: message, options: options)
        XCTAssertEqual(attributed.modelId, "m")
        XCTAssertEqual(attributed.modelDisplayName, "M")
        XCTAssertNil(attributed.providerType)
        XCTAssertEqual(attributed.providerInstanceId, "i")
    }

    func testJSONAndUsageHelpers() {
        XCTAssertEqual(TurnRecordBuilder.json([:]), "{}")
        XCTAssertEqual(TurnRecordBuilder.json(["k": 1]), #"{"k":1}"#)
        let usage = TokenUsage(inputTokens: 1, outputTokens: 2, cacheCreationTokens: 3, cacheReadTokens: 4,
                               latestContextTokens: 0)
        XCTAssertEqual(TurnRecordBuilder.stored(usage),
                       StoredTokenUsage(inputTokens: 1, outputTokens: 2, cacheCreationTokens: 3, cacheReadTokens: 4,
                                        latestContextTokens: 0))
    }

    func testAttributionLookUp() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("attr-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ProviderConfigStore(fileURL: url)
        let inst = ProviderGraph.instance("I", type: .gemini)
        let entry = ProviderGraph.entry(inst, model: "gem")
        store.applyConfig(ProviderGraph.config(instances: [inst], entries: [entry]))
        XCTAssertEqual(TurnAttribution.lookUp(entryId: entry.id, in: store),
                       TurnAttribution(modelId: "gem", displayName: "Display gem", providerType: "gemini",
                                       providerInstanceId: inst.id))
        XCTAssertNil(TurnAttribution.lookUp(entryId: "nope", in: store))
    }

    func testErrorTarget() {
        let history = [
            AgentMessage(role: .assistant, parts: [], dbMessageId: "a1"),
            AgentMessage(role: .assistant, parts: []),
            AgentMessage(role: .user, parts: [], dbMessageId: "u1"),
        ]
        XCTAssertEqual(TurnErrorTarget.choose(error: "e", history: history, hasSession: true), .row("a1"))
        XCTAssertEqual(TurnErrorTarget.choose(error: nil, history: history, hasSession: false), .row("a1"),
                       "a stored row is cleared even without a session")
        XCTAssertEqual(TurnErrorTarget.choose(error: "e", history: [], hasSession: true), .carrierRow)
        XCTAssertEqual(TurnErrorTarget.choose(error: nil, history: [], hasSession: true), .none)
        XCTAssertEqual(TurnErrorTarget.choose(error: "e", history: [], hasSession: false), .none)
    }
}
