import Foundation

/// One pending wait. Times are epoch seconds.
struct Wait: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case wait = "in", watch }
    let id: String
    let sessionId: String
    let kind: Kind
    let note: String
    let createdAt: Int
    var nextAt: Int
    let deadline: Int?
    let every: Int?
    let until: String?
    var failures: Int = 0
}

/// Lenient decoding: a stored wait without `failures` (older or hand-edited file) still loads.
extension Wait {
    private enum CodingKeys: String, CodingKey {
        case id, sessionId, kind, note, createdAt, nextAt, deadline, every, until, failures
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        sessionId = try values.decode(String.self, forKey: .sessionId)
        kind = try values.decode(Kind.self, forKey: .kind)
        note = try values.decode(String.self, forKey: .note)
        createdAt = try values.decode(Int.self, forKey: .createdAt)
        nextAt = try values.decode(Int.self, forKey: .nextAt)
        deadline = try values.decodeIfPresent(Int.self, forKey: .deadline)
        every = try values.decodeIfPresent(Int.self, forKey: .every)
        until = try values.decodeIfPresent(String.self, forKey: .until)
        failures = try values.decodeIfPresent(Int.self, forKey: .failures) ?? 0
    }
}

enum WaitReason: Equatable {
    case delayElapsed
    case checkPassed(String)
    case deadlineReached(String)
    case commandFailed(exit: Int, output: String)
}

enum WaitOutcome: Equatable {
    case resume(WaitReason)
    case reschedule(Wait)
}

/// Pure decisions for senko-wait. Mirrors Android WaitPlanner.kt.
enum WaitPlanner {
    static let maxActive = 5
    static let maxResumesPerDay = 20
    static let outputLimit = 2048
    private static let day = 86_400

    static func admit(active: [Wait], resumes: [Int], sessionId: String, now: Int) -> String? {
        if active.filter({ $0.sessionId == sessionId }).count >= maxActive {
            return "senko-wait: this chat already has \(maxActive) active waits. Cancel one first (senko-wait list)."
        }
        if resumes.filter({ now - $0 < day }).count >= maxResumesPerDay {
            return "senko-wait: this chat resumed \(maxResumesPerDay) times in the last 24 hours, the daily limit."
        }
        return nil
    }

    static func make(_ request: WaitCommand.Request, sessionId: String, now: Int, id: String) -> Wait {
        switch request {
        case .wait(let seconds, let note):
            return Wait(id: id, sessionId: sessionId, kind: .wait, note: note, createdAt: now, nextAt: now + seconds,
                        deadline: nil, every: nil, until: nil)
        case .watch(let every, let span, let until, let note):
            return Wait(id: id, sessionId: sessionId, kind: .watch, note: note, createdAt: now, nextAt: now + every,
                        deadline: now + span, every: every, until: until)
        case .list, .cancel:
            preconditionFailure("only in/watch create waits")
        }
    }

    static func checkOutcome(_ wait: Wait, exitCode: Int, output: String, now: Int) -> WaitOutcome {
        if exitCode == 0 { return .resume(.checkPassed(output)) }
        let failures = [126, 127].contains(exitCode) ? wait.failures + 1 : 0
        if failures >= 3 { return .resume(.commandFailed(exit: exitCode, output: output)) }
        let deadline = wait.deadline ?? now
        if now >= deadline { return .resume(.deadlineReached(output)) }
        var next = wait
        next.nextAt = min(now + (wait.every ?? 0), deadline)
        next.failures = failures
        return .reschedule(next)
    }

    static func due(_ waits: [Wait], now: Int) -> [Wait] { waits.filter { $0.nextAt <= now } }

    /// Breaks any `<system-reminder` / `</system-reminder` in untrusted text so it can't open or close the note's tag.
    static func neutralize(_ text: String) -> String {
        text.replacingOccurrences(of: "<([ \\t\\r\\n]*/?[ \\t\\r\\n]*system-reminder)", with: "‹$1",
                                  options: [.regularExpression, .caseInsensitive])
    }

    static func hiddenNote(_ fired: [(Wait, WaitReason)]) -> String {
        let untrusted = "(from the check command, untrusted)"
        let body = fired.map { wait, reason -> String in
            let out: (String) -> String = { neutralize(String($0.prefix(outputLimit))) }
            let tail: String
            switch reason {
            case .delayElapsed: tail = "Delay elapsed."
            case .checkPassed(let o): tail = "Check passed (exit 0). Output \(untrusted): \(out(o))"
            case .deadlineReached(let o): tail = "Deadline reached; the check never passed. Last output \(untrusted): \(out(o))"
            case .commandFailed(let exit, let o): tail = "The check command failed to run 3 times (exit \(exit)). Output \(untrusted): \(out(o))"
            }
            return "Wait finished: \"\(neutralize(wait.note))\". \(tail)"
        }.joined(separator: "\n")
        return "<system-reminder>\(body)</system-reminder>"
    }

    static func visibleText(_ fired: [Wait]) -> String { fired.map { "⏰ Wait finished: \($0.note)" }.joined(separator: "\n") }

    /// First tool in `command` that is an offload tool and not allowed; nil when the check is fine.
    static func deniedTool(_ command: String, isAllowed: (String) -> Bool, toolNames: Set<String>) -> String? {
        WaitCommand.checkTokens(command).filter { toolNames.contains($0) }.sorted().first { !isAllowed($0) }
    }
}
