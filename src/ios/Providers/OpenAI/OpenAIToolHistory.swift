import Foundation

/// Repairs the transport identities and adjacency of already-flattened chat
/// messages. The original message payloads, including synthetic images, survive.
enum OpenAIToolHistory {
    static let maximumIDLength = 40

    enum Diagnostic: Equatable {
        case renamed(Int)
        case duplicateReply(String)
        case missingReply(id: String, name: String)
        case orphanReplies([String])
    }

    /// Reserve input identities before allocating suffixes. Otherwise a generated
    /// `x-2` can steal a later call's identity, or an unrelated orphan reply.
    private struct Identities {
        var occupied: Set<String> = []
        var lastSuffix: [String: Int] = [:]
        var pending: [String: String] = [:]
        var renamed = 0

        init(_ messages: [[String: Any]]) {
            for message in messages {
                switch message["role"] as? String {
                case "assistant":
                    for call in message["tool_calls"] as? [[String: Any]] ?? [] {
                        if let id = call["id"] as? String { occupied.insert(id) }
                    }
                case "tool":
                    if let id = message["tool_call_id"] as? String { occupied.insert(id) }
                default: break
                }
            }
        }

        mutating func declare(_ raw: String) -> String {
            let id: String
            if let previous = lastSuffix[raw] {
                var suffix = previous
                var candidate: String
                repeat {
                    suffix += 1
                    let ending = "-\(suffix)"
                    candidate = String(raw.prefix(max(0, OpenAIToolHistory.maximumIDLength - ending.count))) + ending
                } while occupied.contains(candidate)
                id = candidate
                lastSuffix[raw] = suffix
                occupied.insert(id)
                renamed += 1
            } else {
                id = raw
                lastSuffix[raw] = 1
            }
            // Preserve the existing last-declaration pairing rule for ambiguous
            // histories with repeated raw IDs before their replies.
            pending[raw] = id
            return id
        }
    }

    static func repair(_ messages: [[String: Any]],
                       report: (Diagnostic) -> Void = { _ in }) -> [[String: Any]] {
        var identities = Identities(messages)
        var body: [[String: Any]] = []
        var replies: [String: [String: Any]] = [:]
        var duplicates: [String] = []
        body.reserveCapacity(messages.count)

        for var message in messages {
            let role = message["role"] as? String
            if role == "assistant", let calls = message["tool_calls"] as? [[String: Any]], !calls.isEmpty {
                message["tool_calls"] = calls.map { call in
                    guard let raw = call["id"] as? String else { return call }
                    var updated = call
                    updated["id"] = identities.declare(raw)
                    return updated
                }
                body.append(message)
            } else if role == "tool", let raw = message["tool_call_id"] as? String {
                var id = raw
                if let renamed = identities.pending[raw], renamed != raw {
                    id = renamed
                    message["tool_call_id"] = renamed
                }
                if replies[id] == nil { replies[id] = message }
                else { duplicates.append(id) }
            } else {
                body.append(message)
            }
        }

        // Keep the original diagnostic phases: renames, duplicate replies,
        // missing replies in call order, then unclaimed reply IDs.
        if identities.renamed > 0 { report(.renamed(identities.renamed)) }
        duplicates.forEach { report(.duplicateReply($0)) }
        var output: [[String: Any]] = []
        output.reserveCapacity(messages.count)
        for message in body {
            output.append(message)
            guard message["role"] as? String == "assistant" else { continue }
            for call in message["tool_calls"] as? [[String: Any]] ?? [] {
                guard let id = call["id"] as? String else { continue }
                if let reply = replies.removeValue(forKey: id) {
                    output.append(reply)
                } else {
                    let name = (call["function"] as? [String: Any])?["name"] as? String ?? "unknown"
                    report(.missingReply(id: id, name: name))
                    output.append([
                        "role": "tool", "tool_call_id": id,
                        "content": "Tool execution result is unavailable (history was truncated or interrupted).",
                    ])
                }
            }
        }
        if !replies.isEmpty { report(.orphanReplies(replies.keys.sorted())) }
        return output
    }
}
