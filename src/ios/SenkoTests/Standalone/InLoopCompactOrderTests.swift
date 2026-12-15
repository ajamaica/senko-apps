import CryptoKit
import Foundation

// Reconstructed from frozen reduced-model observations. See the provenance
// exception and scope in docs/cleanroom/ios/compact-order-test-independent.md.
enum Role {
    case user
    case assistant
    case compactDivider
    case systemInfo
}

final class Msg {
    let id = UUID()
    let role: Role
    var blocks: [String]
    var content: String
    var isCompactedHistory: Bool
    var isAwaitingModelResponse: Bool

    init(_ role: Role, blocks: [String] = [], content: String = "", compacted: Bool = false, awaiting: Bool = false) {
        self.role = role
        self.blocks = blocks
        self.content = content
        isCompactedHistory = compacted
        isAwaitingModelResponse = awaiting
    }
}

func inLoopAnchorId(_ messages: [Msg]) -> UUID? {
    var chosen: UUID?
    for message in messages where !message.isCompactedHistory {
        switch message.role {
        case .user, .assistant: chosen = message.id
        case .compactDivider, .systemInfo: break
        }
    }
    return chosen
}

func applyCompactBefore(_ messages: inout [Msg], anchorId: UUID) {
    let retained = messages.filter { $0.role != .compactDivider }
    let insertion = retained.firstIndex { $0.id == anchorId }.map { $0 + 1 } ?? retained.count
    var rebuilt: [Msg] = []
    for (position, item) in retained.enumerated() {
        if position < insertion {
            switch item.role {
            case .user, .assistant: item.isCompactedHistory = true
            case .compactDivider, .systemInfo: break
            }
        }
        rebuilt.append(item)
    }
    rebuilt.insert(Msg(.compactDivider, content: "N messages compacted"), at: insertion)
    messages = rebuilt
}

var failures = 0
func check(_ label: String, _ actual: Bool, _ expected: Bool) {
    guard actual != expected else { return }
    failures += 1
    print("FAILED: \(label)")
}
func dividerIdx(_ m: [Msg]) -> Int? {
    for index in m.indices where m[index].role == .compactDivider { return index }
    return nil
}
func makeRunningState() -> (msgs: [Msg], runMsgId: UUID) {
    let request = Msg(.user, content: "Owned request")
    let running = Msg(.assistant, blocks: ["Owned active tool"], awaiting: true)
    return ([request, running], running.id)
}

func ownedRoleName(_ role: Role) -> String {
    switch role {
    case .user: return "user"
    case .assistant: return "assistant"
    case .compactDivider: return "compactDivider"
    case .systemInfo: return "systemInfo"
    }
}
func ownedObserveOrder(_ row: [String: Any], recordIdentifiers: ([String: Any]) -> Void = { _ in })
    -> [String: Any]
{
    let inputs = row["messages"] as! [[String: Any]]
    let roles: [String: Role] = [
        "user": .user, "assistant": .assistant, "compactDivider": .compactDivider, "systemInfo": .systemInfo,
    ]
    let original = inputs.map { value in
        Msg(
            roles[value["role"] as! String]!, blocks: value["blocks"] as! [String],
            content: value["content"] as! String,
            compacted: value["compacted"] as! Bool, awaiting: value["awaiting"] as! Bool)
    }
    var messages = original
    var raw: [[String: Any]] = []
    func snapshot() -> [String: Any] {
        let anchor = inLoopAnchorId(messages)
        raw.append([
            "ids": messages.map { $0.id.uuidString }, "anchor": anchor?.uuidString as Any? ?? NSNull(),
        ])
        return [
            "anchorIndex": anchor.flatMap { id in messages.firstIndex { $0.id == id } } as Any? ?? NSNull(),
            "dividerIndex": dividerIdx(messages) as Any? ?? NSNull(),
            "idsUnique": Set(messages.map(\.id)).count == messages.count,
            "messages": messages.map { item -> [String: Any] in
                let index = original.firstIndex { $0 === item }
                return [
                    "role": ownedRoleName(item.role), "blocks": item.blocks, "content": item.content,
                    "compacted": item.isCompactedHistory, "awaiting": item.isAwaitingModelResponse,
                    "originalObjectIndex": index as Any? ?? NSNull(),
                    "originalIDIndex": original.firstIndex { $0.id == item.id } as Any? ?? NSNull(),
                ]
            },
        ]
    }
    var states = [snapshot()]
    let anchor: UUID?
    switch row["anchor"] as! String {
    case "derived": anchor = inLoopAnchorId(messages)
    case "first": anchor = messages.first?.id
    case "last": anchor = messages.last?.id
    default: anchor = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    }
    if let anchor {
        applyCompactBefore(&messages, anchorId: anchor)
        states.append(snapshot())
        applyCompactBefore(&messages, anchorId: anchor)
        states.append(snapshot())
    }
    recordIdentifiers([
        "originalIDs": original.map { $0.id.uuidString },
        "selectedAnchor": anchor?.uuidString as Any? ?? NSNull(), "states": raw,
    ])
    return ["states": states, "applied": anchor != nil]
}

// The fixture helper above is independently authored; original helper text is not a contract.
let ownedFixture = makeRunningState()
check(
    "owned running fixture identifies its active message",
    ownedFixture.msgs.last?.id == ownedFixture.runMsgId, true)
check("owned running fixture marks waiting", ownedFixture.msgs.last?.isAwaitingModelResponse == true, true)

do {
    let location =
        ProcessInfo.processInfo.environment["OWNED_ORDER_CONTRACTS"].map { URL(fileURLWithPath: $0) }
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
            "InLoopCompactOrderContracts.json")
    let bytes = try Data(contentsOf: location)
    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    guard digest == "245a035e19d8646456a882307e87caf1fd1311a2a9da870bcefccc6f4e682c03" else {
        throw NSError(domain: "OwnedCompactionFixture", code: 1)
    }
    let payload = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
    let rows = payload["cases"] as! [[String: Any]]
    let expected = payload["expected"] as! [String: Any]
    check("fixture count", rows.count == 3440 && expected.count == 3440, true)
    for row in rows {
        let name = row["name"] as! String
        guard let frozen = expected[name] else { throw NSError(domain: "OwnedCompactionFixture", code: 2) }
        let observed = ownedObserveOrder(row)
        let actualBytes = try JSONSerialization.data(withJSONObject: observed, options: [.sortedKeys])
        let expectedBytes = try JSONSerialization.data(withJSONObject: frozen, options: [.sortedKeys])
        check(name, actualBytes == expectedBytes, true)
    }
    print("OWNED_COMPACT_ORDER_REPLAY cases=\(rows.count) failures=\(failures)")
} catch {
    failures += 1
    print("Owned fixture failure: \(error)")
}
exit(failures == 0 ? 0 : 1)
