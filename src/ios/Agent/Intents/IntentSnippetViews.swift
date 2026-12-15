import AppIntents
import SwiftUI

/// Snippet cards shown by Siri and Shortcuts under an intent's spoken dialog.
/// The dialog stays a short sentence; the card carries the detail plus an
/// "Open in Senko" button, so the user can jump into the session without the
/// intent itself forcing the app to the foreground (automations stay silent).

/// "Open in Senko": runs `OpenSessionIntent` for the given session, as a secondary Style action.
private func openInSenko(sessionId: String, title: String) -> some View {
    Button(intent: OpenSessionIntent(session: SessionEntity(id: sessionId, displayName: title, modelId: ""))) {
        Label("Open in Senko", systemImage: "arrow.up.forward.app")
            .frame(maxWidth: .infinity)
    }
    .buttonStyle(.senko(.secondary))
}

/// Card for Get Session Status.
struct SessionStatusSnippetView: View {
    let sessionId: String
    let title: String
    let modelName: String
    let isRunning: Bool
    let lastMessage: String
    let lastTool: String
    let updatedAt: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .senkoType(.headline)
                    .lineLimit(2)
                    .readsInOwnDirection(title)
                Spacer(minLength: SenkoSpace.s8)
                SenkoBadge(isRunning ? "Running" : "Idle", tone: isRunning ? .ember : .neutral)
            }

            HStack(spacing: 6) {
                Image(systemName: "cpu")
                Text(modelName)
                Text(verbatim: "·")
                Text(updatedAt, format: .relative(presentation: .named))
            }
            .senkoType(.caption)
            .foregroundStyle(SenkoColor.secondary)
            .lineLimit(1)

            if !lastTool.isEmpty {
                Label(lastTool, systemImage: "wrench.and.screwdriver")
                    .senkoType(.caption).monospaced()
                    .foregroundStyle(SenkoColor.secondary)
                    .lineLimit(1)
            }

            if !lastMessage.isEmpty {
                Text(lastMessage)
                    .senkoType(.body)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .readsInOwnDirection(lastMessage)
            }

            openInSenko(sessionId: sessionId, title: title)
        }
        .padding()
    }
}

/// Card for List Sessions: the most recent sessions, each tappable to open.
struct SessionListSnippetView: View {
    struct Row: Identifiable {
        let id: String
        let title: String
        let updatedAt: Date
        let isRunning: Bool
    }

    static let maxRows = 5

    let rows: [Row]
    let totalCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text("No sessions found.")
                    .senkoType(.body)
                    .foregroundStyle(SenkoColor.secondary)
                    .padding(.vertical, 8)
            }
            ForEach(rows) { row in
                Button(intent: OpenSessionIntent(session: SessionEntity(id: row.id, displayName: row.title, modelId: ""))) {
                    HStack(spacing: 8) {
                        Image(systemName: row.isRunning ? "circle.dotted.circle" : "bubble")
                            .foregroundStyle(row.isRunning ? SenkoColor.ember : SenkoColor.secondary)
                        Text(row.title)
                            .senkoType(.headline, plain: true)
                            .lineLimit(1)
                            .readsInOwnDirection(row.title)
                        Spacer(minLength: 8)
                        Text(row.updatedAt, format: .relative(presentation: .named))
                            .senkoType(.caption)
                            .foregroundStyle(SenkoColor.secondary)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if row.id != rows.last?.id {
                    Divider()
                }
            }
            if totalCount > rows.count {
                Text("And \(totalCount - rows.count) more")
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .padding(.top, 6)
            }
        }
        .padding()
    }
}

/// Card for Send Prompt: what was sent, where, and a way into the session.
struct SendPromptSnippetView: View {
    let sessionId: String
    let modelName: String
    let status: String
    let prompt: String

    private var isRunning: Bool { status == "Running" }

    private var statusText: LocalizedStringKey {
        switch status {
        case "Running": return "Running"
        case "Failed": return "Failed"
        default: return "Completed"
        }
    }

    /// Done is success, running is active (ember), failed is error (creator Q11).
    private var statusTone: SenkoBadge.Tone {
        switch status {
        case "Running": return .ember
        case "Failed": return .error
        default: return .success
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(modelName, systemImage: "cpu")
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .lineLimit(1)
                Spacer(minLength: SenkoSpace.s8)
                SenkoBadge(statusText, tone: statusTone)
            }

            if !prompt.isEmpty {
                Text(prompt)
                    .senkoType(.body)
                    .lineLimit(3)
            }

            // "unknown" means the session record was never created — nothing to open.
            if sessionId != "unknown" {
                openInSenko(sessionId: sessionId, title: "")
            }
        }
        .padding()
    }
}
