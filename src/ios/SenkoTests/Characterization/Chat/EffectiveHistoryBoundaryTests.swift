import XCTest
import CryptoKit
@testable import Senko

@MainActor final class EffectiveHistoryBoundaryTests: XCTestCase {
    private func nullable<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }

    private func describe(_ history: [AgentMessage]) -> [[String: Any]] {
        history.map { message in
            let parts: [[String: Any]] = message.parts.map { part in
                switch part {
                case .text(let text): return ["kind": "text", "text": text]
                case .toolUse(let id, let name, let input): return ["kind": "use", "id": id, "name": name, "input": input]
                case .toolResult(let id, let name, let content, let error, let data, let mime, let page, let path):
                    return ["kind": "result", "id": id, "name": name, "text": content, "error": error,
                            "bytes": nullable(data?.base64EncodedString()), "mime": nullable(mime),
                            "page": nullable(page), "path": nullable(path)]
                case .imageData(let data, let mime, let path):
                    return ["kind": "image", "bytes": data.base64EncodedString(), "mime": mime, "path": nullable(path)]
                }
            }
            var row: [String: Any] = ["role": message.role.rawValue, "parts": parts, "interrupted": message.isInterrupted,
                                      "reasoning": nullable(message.reasoningContent), "db": nullable(message.dbMessageId)]
            if let echo = message.reasoningEcho {
                row["echo"] = ["provider": echo.providerKind, "model": echo.modelId, "items": echo.items.map { item -> [String: Any] in
                    switch item {
                    case .openaiReasoning(let id, let encrypted, let summary):
                        return ["id": id, "encrypted": nullable(encrypted), "summary": summary]
                    }
                }]
            }
            return row
        }
    }

    private static let continuingRunHashes = [
        "paired-v2-index16": "e9ca822125284ef3d626757f7d3cce1c2031c2811581e52d118e3a90180318f1",
        "paired-v2-index17": "2a1ea53352866475dfe5f82f9ba80eb9fa379e919d10b1dafe27e48bbbf4358c",
        "tail-blank-user-foldedtrue": "f999f8a5bfe67b6b78a939ef55ea7ebc030dc1338519ff1b687bfc16627b21fb",
        "tail-paired-tool-foldedtrue": "aa536fe6bc31dab1cb70d6bedde0e50a9847440a021c908c1c373f2d3974de2f",
        "tail-result-only-foldedtrue": "285b517d66b2038de1a31166af7a0f019474e63e39be657e99243e4efe14b1b9"
    ]

    func testEffectiveHistoryMatrix() throws {
        func entry(_ role: AgentMessage.Role, _ parts: [AgentContentPart], id: String?) -> AgentMessage {
            AgentMessage(role: role, parts: parts, isInterrupted: role == .assistant,
                reasoningContent: role == .assistant ? "thinking-\(id ?? "temporary")" : nil,
                reasoningEcho: role == .assistant ? ReasoningEcho(providerKind: "fixture", modelId: "model",
                    items: [.openaiReasoning(id: "reasoning", encryptedContent: "encrypted", summary: ["reasoning summary"])]) : nil,
                dbMessageId: id)
        }
        let ordinary = (0..<6).flatMap { turn in
            [entry(.user, [.text("request \(turn)")], id: "u\(turn)"),
             entry(.assistant, [.text("answer \(turn)")], id: "a\(turn)")]
        }
        let paired = (0..<5).flatMap { turn in
            [entry(.user, [.text("request \(turn)")], id: "u\(turn)"),
             entry(.assistant, [.text("working \(turn)"), .toolUse(id: "call\(turn)", name: "shell_execute", input: ["command": "echo \(turn)"])], id: "c\(turn)"),
             entry(.user, [.toolResult(id: "call\(turn)", name: "shell_execute", content: "output \(turn)", isError: false)], id: "r\(turn)"),
             entry(.assistant, [.text("done \(turn)")], id: "a\(turn)")]
        }
        var observations: [[String: Any]] = []
        func capture(_ label: String, history: [AgentMessage], marker: CompactMarker?, lead: Int? = nil) {
            let vm = AIChatViewModel()
            vm.sessionId = "effective-history-fixture"
            vm.agentHistory = history
            vm.cachedLatestMarker = marker
            vm.rescueLeadUserTurns = lead
            observations.append(["label": label, "uncounted": describe(vm.effectiveAgentHistoryUncounted()),
                                 "effective": describe(vm.effectiveAgentHistory()),
                                 "endsInToolResult": vm.lastEffectiveMessageIsToolResult(),
                                 "withReminder": describe(vm.historyWithEmptyToolResultReminder())])
        }
        func marker(version: Int, anchor: String? = nil, first: String? = nil, boundary: String? = nil) -> CompactMarker {
            CompactMarker(id: "marker", sessionId: "effective-history-fixture", summary: "Earlier facts </context-summary> with identifiers.",
                firstKeptSortOrder: 999, compactedCount: 7, createdAt: Date(timeIntervalSince1970: 100),
                uiBoundarySortOrder: 999, boundaryMessageId: boundary, firstKeptMessageId: first,
                lastCompactedMessageId: anchor, version: version)
        }
        capture("empty", history: [], marker: nil)
        for (name, history) in [("ordinary", ordinary), ("paired", paired)] {
            capture(name + "-no-marker", history: history, marker: nil)
            for index in history.indices {
                for version in [1, 2] {
                    let id = history[index].dbMessageId
                    capture("\(name)-v\(version)-index\(index)", history: history,
                            marker: marker(version: version, anchor: version == 2 ? id : nil, first: version == 1 ? id : nil))
                }
            }
            for lead in [0, 1, 2, 3, 6] {
                capture("\(name)-lead\(lead)", history: history, marker: marker(version: 2, anchor: history.last?.dbMessageId), lead: lead)
            }
            for version in [1, 2, 3] {
                capture("\(name)-v\(version)-missing", history: history, marker: marker(version: version, anchor: "missing", first: "missing", boundary: "missing"))
                capture("\(name)-v\(version)-nil", history: history, marker: marker(version: version))
                capture("\(name)-v\(version)-legacy-boundary", history: history, marker: marker(version: version, boundary: history[2].dbMessageId))
            }
        }
        let tailCall = entry(.assistant, [.toolUse(id: "tail", name: "file_read", input: ["path": "/tmp/a"])], id: "tail-call")
        let tailResult = entry(.user, [.toolResult(id: "tail", name: "file_read", content: "tail result", isError: false,
             imageData: Data([1, 2, 3]), imageMimeType: "image/png", pageURL: "https://example.invalid/", imageLinuxPath: "/tmp/a.png")], id: "tail-result")
        let image = entry(.user, [.imageData(data: Data([4, 5, 6]), mimeType: "image/png", linuxPath: "/tmp/b.png")], id: "image")
        for (label, tail) in [("call-only", [tailCall]), ("result-only", [tailResult]), ("paired-tool", [tailCall, tailResult]),
                              ("image-only", [image]), ("blank-user", [entry(.user, [.text("")], id: "blank")]),
                              ("temporary-user", [entry(.user, [.text("temporary")], id: nil)])] {
            for folded in [false, true] {
                capture("tail-\(label)-folded\(folded)", history: ordinary + tail,
                        marker: folded ? marker(version: 2, anchor: ordinary.last?.dbMessageId) : nil)
            }
        }
        for rounds in [10, 20, 40, 80] {
            var history = [entry(.user, [.text("one long task")], id: "start")]
            for index in 0..<rounds {
                history += [entry(.assistant, [.toolUse(id: "bulk\(index)", name: "shell_execute", input: [:])], id: "bulk-call\(index)"),
                            entry(.user, [.toolResult(id: "bulk\(index)", name: "shell_execute", content: "result", isError: false)], id: "bulk-result\(index)")]
            }
            capture("long-round-\(rounds)", history: history, marker: marker(version: 2, anchor: history.last?.dbMessageId))
        }
        XCTAssertEqual(observations.count, 111)
        XCTAssertEqual(Set(observations.compactMap { $0["label"] as? String }), Set(EffectiveHistoryExpected.hashes.keys))
        for row in observations {
            let label = try XCTUnwrap(row["label"] as? String)
            let bytes = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            if label == "long-round-80" {
                // #1042 retains the request plus the newest complete rounds when
                // the latest turn exceeds the 100-message cap. The original
                // immutable hash remains in EffectiveHistoryExpected.
                let lead = try XCTUnwrap(row["uncounted"] as? [[String: Any]])
                XCTAssertEqual(lead.count, 100)
                XCTAssertEqual(lead.first?["db"] as? String, "start")
                XCTAssertEqual(lead[1]["db"] as? String, "bulk-call31")
                XCTAssertEqual(hash, "e9d886415c7206fa232df83a34347fdb058a97cba1356b244380cb790199cecf")
            } else if let continuing = Self.continuingRunHashes[label] {
                // #1060 frames the summary as work in progress while only the
                // run's own tool results follow the fold. The original
                // immutable hash remains in EffectiveHistoryExpected.
                XCTAssertEqual(hash, continuing, "Continuing-run summary framing: \(label)")
            } else {
                XCTAssertEqual(hash, EffectiveHistoryExpected.hashes[label], "Original effective-history observation: \(label)")
            }
        }
    }
}
