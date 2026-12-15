import Foundation

/// A bounded, credential-free projection of the phone agent for its paired Watch.
enum SenkoWatchProtocol {
    static let version = 1
    static let contextKey = "senko.watch.v1"
    static let maximumPromptLength = 2_000
    static let maximumMessageBytes = 60_000

    struct Command: Codable, Sendable {
        enum Action: String, Codable, Sendable { case refresh, submit, cancel }
        var version = SenkoWatchProtocol.version
        var id = UUID().uuidString
        var createdAt = Date()
        let action: Action
        var prompt: String = ""
        var sessionID: String?
        var runID: String?

        func validate(now: Date = Date()) throws {
            guard version == SenkoWatchProtocol.version else { throw Failure("Update Senko on both devices.") }
            guard UUID(uuidString: id) != nil else { throw Failure("Invalid request. Please try again.") }
            guard createdAt <= now.addingTimeInterval(30), createdAt > now.addingTimeInterval(-120) else {
                throw Failure("This request expired. Check the chat on your iPhone before sending again.")
            }
            if action == .submit {
                guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      prompt.count <= maximumPromptLength, prompt.utf8.count <= 8_000 else {
                    throw Failure("Keep your task between 1 and 2,000 characters.")
                }
            }
        }
    }

    struct Run: Codable, Identifiable, Sendable {
        enum State: String, Codable, Sendable { case starting, running, completed, stopped, interrupted, failed }
        let id: String
        var sessionID: String?
        var prompt: String
        var state: State = .starting
        /// The reply as plain words: markdown signs removed, each card as one line. Siri speaks this.
        var reply = ""
        /// The reply laid out for the Watch. nil for a failure, a notice, or a task saved before this existed.
        var blocks: [Block]?
        var updatedAt = Date()
        var isActive: Bool { state == .starting || state == .running }
    }

    /// One piece of a reply. The iPhone parses the markdown and the cards; the Watch only draws.
    struct Block: Codable, Sendable, Equatable {
        enum Kind: String, Codable, Sendable { case text, heading, item, quote, code, rule, card }
        var kind: Kind
        /// The words of a text, heading, item or quote.
        var spans: [Span]?
        /// A list item's sign ("•", "3."). nil for a task item, which has `done`.
        var marker: String?
        var done: Bool?
        /// How deep a list item is nested, from 0.
        var indent: Int?
        var code: String?
        var card: Card?
    }

    struct Span: Codable, Sendable, Equatable {
        static let bold = 1, italic = 2, code = 4, strike = 8, link = 16
        var text: String
        /// A sum of the values above. nil for plain words.
        var style: Int?
    }

    /// A chat card cut down to what fits a wrist. Every card type uses these same few parts.
    struct Card: Codable, Sendable, Equatable {
        /// An SF Symbol name. Empty with an empty `label` for a plain group of rows (a markdown table row).
        var icon = ""
        /// What kind of card this is: "Weather", "Checklist".
        var label = ""
        var title: String?
        /// The one figure the card is about, shown large: a temperature, a price, a score.
        var value: String?
        var detail: String?
        /// A moment to count down to. The Watch keeps the remaining time current.
        var target: Date?
        var rows: [Row]?
        var note: String?
    }

    struct Row: Codable, Sendable, Equatable {
        var label: String
        var value: String?
        /// Set for a checklist item.
        var done: Bool?
        /// Set for a choice: what to send as the follow-up when it is tapped.
        var send: String?
        /// Set for a clock: a time zone name. The Watch shows the time there now.
        var zone: String?
    }

    struct Conversation: Codable, Identifiable, Sendable {
        let id: String
        let title: String
        let preview: String
    }

    struct QuickTask: Codable, Identifiable, Sendable {
        let id: String
        let title: String
        let icon: String
        let prompt: String
        static let defaults: [Self] = [
            .init(id: "agenda", title: "My schedule", icon: "calendar", prompt: "Show my upcoming calendar events for today."),
            .init(id: "reminder", title: "Remind me", icon: "bell", prompt: "Help me set a reminder. Ask me what to remember and when."),
            .init(id: "home", title: "My home", icon: "lightbulb", prompt: "Show my available HomeKit scenes. Ask which one to run before activating it.")
        ]
    }

    struct Snapshot: Codable, Sendable {
        var version = SenkoWatchProtocol.version
        var updatedAt = Date()
        var runs: [Run] = []
        var conversations: [Conversation] = []
        var quickTasks: [QuickTask] = QuickTask.defaults
        var notice: String?
        var blocked = false

        func bounded() -> Self {
            var result = self
            // Reserve room for the reply envelope. JSON escaping and Unicode can
            // make a character-count limit alone exceed WatchConnectivity's budget.
            while ((try? JSONEncoder().encode(result).count) ?? Int.max) > maximumMessageBytes - 4_000 {
                // Older tasks fall back to their plain reply before anything is dropped.
                if let index = result.runs.indices.last(where: { $0 > 0 && result.runs[$0].blocks != nil }) {
                    result.runs[index].blocks = nil
                } else if !result.conversations.isEmpty { result.conversations.removeLast() }
                else if result.runs.count > 1 { result.runs.removeLast() }
                else if !result.runs.isEmpty {
                    result.runs[0].prompt = String(decoding: result.runs[0].prompt.utf8.prefix(1_000), as: UTF8.self)
                    result.runs[0].reply = String(decoding: result.runs[0].reply.utf8.prefix(4_000), as: UTF8.self)
                    result.runs[0].blocks = nil
                    result.quickTasks = QuickTask.defaults
                    result.notice = result.notice.map { String($0.prefix(500)) }
                } else { result.quickTasks = QuickTask.defaults; break }
            }
            return result
        }
    }

    struct Reply: Codable, Sendable {
        var snapshot: Snapshot
        var error: String?
        var acceptedRunID: String?
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

/// Save acceptance before any agent work. A lost acknowledgement must never replay a task.
/// Interrupted runs are displayed for review, never automatically resumed.
struct SenkoWatchLedger {
    private(set) var runs: [SenkoWatchProtocol.Run]
    let url: URL

    init(url: URL) throws {
        self.url = url
        if FileManager.default.fileExists(atPath: url.path) {
            runs = try JSONDecoder().decode([SenkoWatchProtocol.Run].self, from: Data(contentsOf: url))
        } else { runs = [] }
        for index in runs.indices where runs[index].isActive {
            runs[index].state = .interrupted
            if runs[index].reply.isEmpty {
                runs[index].reply = "Interrupted. Open this chat on your iPhone to review what finished."
            }
        }
        try save()
    }

    mutating func accept(_ command: SenkoWatchProtocol.Command, now: Date = Date()) throws -> Bool {
        try command.validate(now: now)
        guard !runs.contains(where: { $0.id == command.id }) else { return false }
        // Commands older than two minutes are invalid, so receipts outside this
        // window may be bounded without allowing a stale task to run again.
        runs = runs.filter { $0.isActive || $0.updatedAt > now.addingTimeInterval(-300) }
            + runs.filter { !$0.isActive && $0.updatedAt <= now.addingTimeInterval(-300) }.suffix(20)
        runs.append(.init(id: command.id, sessionID: command.sessionID, prompt: command.prompt))
        try save()
        return true
    }

    mutating func update(_ run: SenkoWatchProtocol.Run) throws {
        guard let index = runs.firstIndex(where: { $0.id == run.id }) else { return }
        runs[index] = run
        try save()
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try JSONEncoder().encode(runs).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try JSONEncoder().encode(runs).write(to: url, options: .atomic)
        #endif
    }
}
