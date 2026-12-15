import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class OpenAIToolHistoryTests: XCTestCase {
    private let missing = "Tool execution result is unavailable (history was truncated or interrupted)."
    private func call(_ id: String, name: String = "run") -> [String: Any] {
        ["id": id, "type": "function", "function": ["name": name, "arguments": "{\"x\":1}"]]
    }
    private func assistant(_ ids: [String]) -> [String: Any] {
        ["role": "assistant", "tool_calls": ids.map { call($0) }, "content": NSNull(), "reasoning_content": "think"]
    }
    private func reply(_ id: String, _ content: String) -> [String: Any] {
        ["role": "tool", "tool_call_id": id, "content": content, "extra": ["kept": true]]
    }
    private func pairs(_ ids: [String]) -> [[String: Any]] {
        ids.enumerated().flatMap { [assistant([$0.element]), reply($0.element, "result-\($0.offset)")] }
    }
    private func ids(_ messages: [[String: Any]]) -> [String] {
        messages.flatMap { ($0["tool_calls"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }
    }
    private func contents(_ messages: [[String: Any]]) -> [String] {
        messages.filter { $0["role"] as? String == "tool" }.compactMap { $0["content"] as? String }
    }
    private func equal(_ left: [[String: Any]], _ right: [[String: Any]], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(NSArray(array: left), NSArray(array: right), file: file, line: line)
    }

    func testEmptyHistory() { equal(OpenAIToolHistory.repair([]), []) }

    func testNormalPairsAndOpaquePayloadsRemainUnchanged() {
        let input = pairs(["one", "two"])
        var diagnostics: [OpenAIToolHistory.Diagnostic] = []
        equal(OpenAIToolHistory.repair(input, report: { diagnostics.append($0) }), input)
        XCTAssertTrue(diagnostics.isEmpty)
    }

    func testRepeatedPairsUseMatchingSuffixes() {
        let output = OpenAIToolHistory.repair(pairs(["x", "x", "x"]))
        XCTAssertEqual(ids(output), ["x", "x-2", "x-3"])
        XCTAssertEqual(output.compactMap { $0["tool_call_id"] as? String }, ["x", "x-2", "x-3"])
        XCTAssertEqual(contents(output), ["result-0", "result-1", "result-2"])
    }

    func testGeneratedIdentityCannotStealLaterRawIdentity() {
        let output = OpenAIToolHistory.repair(pairs(["x", "x", "x-2"]))
        XCTAssertEqual(ids(output), ["x", "x-3", "x-2"])
        XCTAssertEqual(contents(output), ["result-0", "result-1", "result-2"])
    }

    func testGeneratedIdentityCannotStealEarlierRawIdentity() {
        let output = OpenAIToolHistory.repair(pairs(["x-2", "x", "x"]))
        XCTAssertEqual(ids(output), ["x-2", "x", "x-3"])
        XCTAssertEqual(contents(output), ["result-0", "result-1", "result-2"])
    }

    func testSkipsSeveralReservedSuffixes() {
        let output = OpenAIToolHistory.repair(pairs(["x", "x", "x-2", "x-3", "x", "x-5"]))
        XCTAssertEqual(ids(output), ["x", "x-4", "x-2", "x-3", "x-6", "x-5"])
        XCTAssertEqual(contents(output), (0..<6).map { "result-\($0)" })
    }

    func testTruncatedGeneratedIdsCannotCollide() {
        let first = String(repeating: "a", count: 40)
        let second = String(repeating: "a", count: 39) + "b"
        let output = OpenAIToolHistory.repair(pairs([first, second, first, second]))
        XCTAssertEqual(ids(output), [first, second, String(repeating: "a", count: 38) + "-2",
                                     String(repeating: "a", count: 38) + "-3"])
        XCTAssertEqual(contents(output), (0..<4).map { "result-\($0)" })
    }

    func testOrphanRawReplyCannotCaptureRenamedCall() {
        let input = [assistant(["x"]), reply("x", "first"), assistant(["x"]),
                     reply("x-2", "unrelated"), reply("x", "second")]
        var diagnostics: [OpenAIToolHistory.Diagnostic] = []
        let output = OpenAIToolHistory.repair(input, report: { diagnostics.append($0) })
        XCTAssertEqual(ids(output), ["x", "x-3"])
        XCTAssertEqual(contents(output), ["first", "second"])
        XCTAssertEqual(diagnostics, [.renamed(1), .orphanReplies(["x-2"])])
    }

    func testUnicodeSuffixesRespectGraphemeCap() {
        let raw = String(repeating: "👩🏽‍💻", count: 40)
        let output = OpenAIToolHistory.repair(pairs(Array(repeating: raw, count: 12)))
        let allocated = ids(output)
        XCTAssertEqual(allocated[0], raw)
        XCTAssertTrue(allocated.allSatisfy { $0.count == 40 })
        XCTAssertEqual(allocated[9], String(raw.prefix(37)) + "-10")
        XCTAssertEqual(Set(allocated).count, 12)
        XCTAssertEqual(contents(output), (0..<12).map { "result-\($0)" })
    }

    func testEmptyIdsStillPairAndRename() {
        let output = OpenAIToolHistory.repair(pairs(["", "", "-2"]))
        XCTAssertEqual(ids(output), ["", "-3", "-2"])
        XCTAssertEqual(contents(output), ["result-0", "result-1", "result-2"])
    }

    func testCanonicalUnicodeEquivalenceUsesSameIdentity() {
        let output = OpenAIToolHistory.repair(pairs(["é", "e\u{301}"]))
        XCTAssertEqual(ids(output), ["é", "e\u{301}-2"])
        XCTAssertEqual(contents(output), ["result-0", "result-1"])
    }

    func testEquivalentReplyIdentityRetainsOriginalByteSpelling() {
        let input = [assistant(["e\u{301}"]), reply("é", "result")]
        let output = OpenAIToolHistory.repair(input)
        equal(output, input)
        XCTAssertEqual(Array((output[1]["tool_call_id"] as! String).utf8), Array("é".utf8))
    }

    func testUniqueOverlengthRawIdentityIsPreserved() {
        let raw = String(repeating: "z", count: 60)
        let output = OpenAIToolHistory.repair(pairs([raw, raw]))
        XCTAssertEqual(ids(output), [raw, String(repeating: "z", count: 38) + "-2"])
        XCTAssertEqual(contents(output), ["result-0", "result-1"])
    }

    func testRepliesMoveNextToCallsInDeclarationOrder() {
        let user: [String: Any] = ["role": "user", "content": "queued"]
        let input = [reply("b", "B"), assistant(["a", "b"]), user, reply("a", "A")]
        equal(OpenAIToolHistory.repair(input), [assistant(["a", "b"]), reply("a", "A"), reply("b", "B"), user])
    }

    func testSyntheticImageUserMessageStaysInBodyOrder() {
        let image: [String: Any] = ["role": "user", "content": [["type": "image_url",
                         "image_url": ["url": "data:image/png;base64,AAAA"]]]]
        let input = [assistant(["a", "b"]), reply("a", "A"), image, reply("b", "B")]
        equal(OpenAIToolHistory.repair(input), [assistant(["a", "b"]), reply("a", "A"), reply("b", "B"), image])
    }

    func testDuplicateRepliesKeepFirstCompletePayload() {
        let output = OpenAIToolHistory.repair([assistant(["x"]), reply("x", "first"), reply("x", "second")])
        equal(output, [assistant(["x"]), reply("x", "first")])
    }

    func testMissingReplyAndSortedOrphanDiagnostics() {
        var diagnostics: [OpenAIToolHistory.Diagnostic] = []
        let output = OpenAIToolHistory.repair([assistant(["x"]), reply("z", "Z"), reply("a", "A")],
                                              report: { diagnostics.append($0) })
        XCTAssertEqual(contents(output), [missing])
        XCTAssertEqual(diagnostics, [.missingReply(id: "x", name: "run"), .orphanReplies(["a", "z"])])
    }

    func testAmbiguousRepeatedDeclarationStillUsesLastDeclarationForReplies() {
        var diagnostics: [OpenAIToolHistory.Diagnostic] = []
        let output = OpenAIToolHistory.repair([assistant(["x", "x"]), reply("x", "first"), reply("x", "second")],
                                              report: { diagnostics.append($0) })
        XCTAssertEqual(ids(output), ["x", "x-2"])
        XCTAssertEqual(contents(output), [missing, "first"])
        XCTAssertEqual(diagnostics, [.renamed(1), .duplicateReply("x-2"), .missingReply(id: "x", name: "run")])
    }

    func testPendingMappingSurvivesUnrelatedMessagesAndReplies() {
        let user: [String: Any] = ["role": "user", "content": "later"]
        let input = pairs(["x", "x"]) + [user, reply("x", "duplicate")]
        var diagnostics: [OpenAIToolHistory.Diagnostic] = []
        let output = OpenAIToolHistory.repair(input, report: { diagnostics.append($0) })
        XCTAssertEqual(contents(output), ["result-0", "result-1"])
        XCTAssertEqual(diagnostics, [.renamed(1), .duplicateReply("x-2")])
        equal([output.last!], [user])
    }

    func testMalformedFieldsRemainOpaque() {
        let input: [[String: Any]] = [
            ["role": "tool"], ["role": "tool", "tool_call_id": 3, "content": "keep"],
            ["role": "assistant", "tool_calls": "wrong"], ["role": "assistant", "tool_calls": []],
            ["role": "assistant", "tool_calls": [["id": 4, "function": NSNull()], ["unknown": true]]],
            ["role": "assistant", "tool_calls": [NSNull(), "invalid"]],
            ["role": "user", "tool_calls": [call("ignored")]], ["role": 7], ["arbitrary": true],
        ]
        equal(OpenAIToolHistory.repair(input), input)
    }

    func testMissingFunctionNameDiagnosticDefaultsToUnknown() {
        var diagnostics: [OpenAIToolHistory.Diagnostic] = []
        _ = OpenAIToolHistory.repair([["role": "assistant", "tool_calls": [["id": "x", "function": 4]]]],
                                    report: { diagnostics.append($0) })
        XCTAssertEqual(diagnostics, [.missingReply(id: "x", name: "unknown")])
    }

    func testRepairIsIdempotentForRepairedCollisionHistory() {
        let output = OpenAIToolHistory.repair(pairs(["x", "x-2", "x", "x-3", "x"]))
        equal(OpenAIToolHistory.repair(output), output)
    }

    func testInvocationStateDoesNotLeakAcrossRequests() {
        for _ in 0..<100 {
            XCTAssertEqual(ids(OpenAIToolHistory.repair(pairs(["x", "x"]))), ["x", "x-2"])
        }
    }
}
