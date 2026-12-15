import Foundation

/// Tool name → symbol and label shown in the Live Activity and notifications.
enum LiveActivityToolTable {
    struct Entry {
        let symbol: String
        /// English source string, also the localization key.
        let labelKey: String.LocalizationValue
    }

    static let fallback = Entry(symbol: "ellipsis.circle", labelKey: "Working")

    static func entry(for tool: String) -> Entry {
        switch tool {
        case "browser", "browser_use": return Entry(symbol: "globe", labelKey: "Browser")
        case "shell", "shell_execute": return Entry(symbol: "terminal", labelKey: "Shell")
        case "file_read": return Entry(symbol: "doc.text", labelKey: "Read File")
        case "file_write": return Entry(symbol: "doc.text.fill", labelKey: "Write File")
        case "file_edit": return Entry(symbol: "pencil.line", labelKey: "Edit File")
        case "file_search": return Entry(symbol: "magnifyingglass", labelKey: "Search Files")
        case "file_delete": return Entry(symbol: "trash", labelKey: "Delete File")
        case "read_image": return Entry(symbol: "photo", labelKey: "Read Image")
        // Senko Code's git, GitHub and build-machine tools (Phase 4 Task 10).
        case "git_status": return Entry(symbol: "arrow.triangle.branch", labelKey: "Git Status")
        case "git_diff": return Entry(symbol: "plus.forwardslash.minus", labelKey: "Git Diff")
        case "git_commit": return Entry(symbol: "checkmark.seal", labelKey: "Git Commit")
        case "git_push": return Entry(symbol: "arrow.up.circle", labelKey: "Git Push")
        case "github_pr_create": return Entry(symbol: "arrow.triangle.pull", labelKey: "Open Pull Request")
        case "github_checks": return Entry(symbol: "checklist", labelKey: "GitHub Checks")
        case "build_machine_run": return Entry(symbol: "server.rack", labelKey: "Run on Build Machine")
        // Senko Code's language-server questions (Phase 5 Task 10).
        case "lsp_diagnostics": return Entry(symbol: "exclamationmark.triangle", labelKey: "Check Problems")
        case "lsp_definition": return Entry(symbol: "arrow.forward.to.line", labelKey: "Find Definition")
        case "lsp_references": return Entry(symbol: "point.3.connected.trianglepath.dotted", labelKey: "Find References")
        case "memory": return Entry(symbol: "brain.head.profile", labelKey: "Memory")
        case "text": return Entry(symbol: "bubble", labelKey: "Responding")
        case "thinking": return Entry(symbol: "lightbulb.max", labelKey: "Thinking…")
        case "code_interpret": return Entry(symbol: "chevron.left.forwardslash.chevron.right", labelKey: "Running code")
        default: return fallback
        }
    }

    static func symbol(for tool: String) -> String { entry(for: tool).symbol }

    static func label(for tool: String) -> String { AppLocalized(entry(for: tool).labelKey) }

    /// `streaming` is a sentinel the chat area uses; everything else is shown
    /// as given (a command line, a URL, …).
    static func status(for raw: String) -> String {
        raw == "streaming" ? AppLocalized("Streaming") : raw
    }

    /// Status line stored in a session snapshot.
    static func snapshotStatus(toolName: String, toolStatus: String) -> String {
        guard !toolName.isEmpty else { return AppLocalized("Working...") }
        let label = label(for: toolName)
        guard !toolStatus.isEmpty else { return label }
        return "\(label) · \(status(for: toolStatus))"
    }
}

/// Pure transformations of the content state. No ActivityKit, no singletons.
enum LiveActivityContent {
    static let completedSymbol = "checkmark.circle.fill"
    static let neutralSymbol = "circle.dashed"
    static let lastMessageLimit = 120

    struct AudioStamp: Equatable {
        var isPlaying = false
        var isLoaded = false
        var title = ""
    }

    /// One-line preview of a finished session's reply.
    static func collapsedLastMessage(_ text: String) -> String {
        if RawMessage.isInternalBridgeText(text) {
            return AppLocalized("Task interrupted by a new message")
        }
        let flat = text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(flat.prefix(lastMessageLimit))
    }

    /// Marks a snapshot as finished.
    static func completed(_ snapshot: LiveSessionSnapshot, lastMessage: String) -> LiveSessionSnapshot {
        var copy = snapshot
        copy.isCompleted = true
        copy.toolIcon = completedSymbol
        copy.toolStatus = AppLocalized("Completed")
        copy.lastMessage = collapsedLastMessage(lastMessage)
        return copy
    }

    static func placeholderSnapshot(sessionId: String) -> LiveSessionSnapshot {
        LiveSessionSnapshot(sessionId: sessionId, title: AppLocalized("Agent Task"),
                            toolIcon: LiveActivityToolTable.fallback.symbol,
                            toolStatus: AppLocalized("Working..."), loopIteration: 0)
    }

    /// Builds the carousel from the caller's sessions and the completed
    /// snapshots the manager is holding.
    ///
    /// - Input sessions survive only while `isActive` says so and they are not
    ///   excluded; when `preferKept` is set a held completed snapshot replaces
    ///   the live one.
    /// - Held snapshots for sessions missing from the input are appended, even
    ///   when their session is no longer active: a run leaves the tracker
    ///   before it is marked completed, so the refresh that follows the mark
    ///   must still carry it.
    /// - Only after that are held snapshots whose session is no longer active
    ///   pruned (the pruned map is returned).
    static func merge(input: [LiveSessionSnapshot],
                      kept: [String: LiveSessionSnapshot],
                      preferKept: Bool,
                      isActive: (String) -> Bool,
                      excluded: Set<String>) -> (sessions: [LiveSessionSnapshot], kept: [String: LiveSessionSnapshot]) {
        let shownKept = kept.filter { !excluded.contains($0.key) }
        var result: [LiveSessionSnapshot] = []
        var seen = Set<String>()
        for snap in input where isActive(snap.sessionId) && !excluded.contains(snap.sessionId) {
            guard seen.insert(snap.sessionId).inserted else { continue }
            if preferKept, let held = shownKept[snap.sessionId] {
                result.append(held)
            } else {
                result.append(snap)
            }
        }
        for id in shownKept.keys.sorted() where !seen.contains(id) {
            if let held = shownKept[id] { result.append(held) }
            seen.insert(id)
        }
        let prunedKept = shownKept.filter { isActive($0.key) }
        return (result, prunedKept)
    }

    static func runningCount(_ sessions: [LiveSessionSnapshot]) -> Int {
        sessions.filter { !$0.isCompleted }.count
    }

    /// Applies the audio fields and, in privacy mode, the redaction. Pure and
    /// idempotent, so it can be applied again right before a push.
    static func stamped(_ state: AgentActivityAttributes.ContentState, audio: AudioStamp,
                        privacy: Bool) -> AgentActivityAttributes.ContentState {
        var result = state
        result.isAudioPlaying = audio.isPlaying
        result.isAudioLoaded = audio.isLoaded
        result.audioTitle = audio.title
        result.privacyMode = privacy
        guard privacy else { return result }
        // Nothing a chat says (titles, tool names, replies) reaches the Lock Screen.
        result.latestToolIcon = result.allCompleted ? completedSymbol : neutralSymbol
        result.minimalShowsTool = false
        result.sessions = result.sessions.map { snapshot in
            var redacted = snapshot
            redacted.title = AppLocalized("Agent Task")
            if snapshot.isCompleted {
                redacted.toolIcon = completedSymbol
                redacted.toolStatus = ""
                redacted.lastMessage = AppLocalized("Completed")
            } else {
                redacted.toolIcon = neutralSymbol
                redacted.toolStatus = AppLocalized("Working…")
                redacted.lastMessage = ""
            }
            return redacted
        }
        return result
    }

    static let emptyState = AgentActivityAttributes.ContentState(
        activeSessionCount: 0, sessions: [], carouselIndex: 0, soulName: "")
}
