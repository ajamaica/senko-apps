import Foundation

/// Recognizes a leading <think> section across content fragments. Plain replies
/// stay verbatim; replies with a think prefix trim only the visible body's edges.
struct ThinkPrefixDecoder {
    private enum Phase { case prefix, reasoning, body }
    private var phase = Phase.prefix
    private var pending = ""
    private var trimsBody = false
    private var needsLeadingTrim = false

    mutating func consume(_ fragment: String) -> (thinking: String, visible: String) {
        pending += fragment
        if phase == .prefix {
            let significant = pending.drop(while: { $0.isWhitespace })
            if significant.isEmpty || (significant.count < 7 && "<think>".hasPrefix(significant)) {
                return ("", "")
            }
            if significant.hasPrefix("<think>") {
                pending = String(significant.dropFirst(7))
                phase = .reasoning
                trimsBody = true
                needsLeadingTrim = true
            } else {
                phase = .body
            }
        }

        var thinking = ""
        if phase == .reasoning {
            if let close = pending.range(of: "</think>") {
                thinking = String(pending[..<close.lowerBound])
                pending = String(pending[close.upperBound...])
                phase = .body
            } else {
                // Preserve the eight-character tail used by the live stream so
                // both split tags and thinking-delta boundaries stay compatible.
                let count = max(0, pending.count - 8)
                let ready = String(pending.prefix(count))
                pending.removeFirst(count)
                return (ready, "")
            }
        }

        guard trimsBody else {
            let visible = pending
            pending = ""
            return (thinking, visible)
        }
        if needsLeadingTrim {
            pending = String(pending.drop(while: { $0.isWhitespace }))
            guard !pending.isEmpty else { return (thinking, "") }
            needsLeadingTrim = false
        }
        guard let last = pending.lastIndex(where: { !$0.isWhitespace }) else { return (thinking, "") }
        let end = pending.index(after: last)
        let visible = String(pending[..<end])
        pending = String(pending[end...])
        return (thinking, visible)
    }

    mutating func finishTurn() -> (thinking: String, visible: String) {
        let tail = pending
        pending = ""
        switch phase {
        case .prefix:
            phase = .body
            return ("", tail)
        case .reasoning:
            return (tail, "")
        case .body:
            return ("", trimsBody ? "" : tail)
        }
    }

    mutating func resolveAtToolBoundary() -> (thinking: String, visible: String) {
        guard phase == .prefix, !pending.isEmpty else { return ("", "") }
        phase = .body
        let visible = pending
        pending = ""
        return ("", visible)
    }
}
