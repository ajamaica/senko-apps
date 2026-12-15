import AppIntents
import Foundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct ListSessionsIntent: AppIntent {
    static var title: LocalizedStringResource = "List Sessions"
    static var description = IntentDescription("Lists all Senko chat sessions with their titles and IDs.")
    static var openAppWhenRun = false

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let sessions = await ChatStore.shared.listSessions()
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        let now = Date()
        let value = sessions.isEmpty ? "No sessions found." : sessions.map {
            "\($0.title ?? "Untitled") (\(formatter.localizedString(for: $0.updatedAt, relativeTo: now))) — \($0.id)"
        }.joined(separator: "\n")
        let rows = sessions.prefix(SessionListSnippetView.maxRows).map {
            SessionListSnippetView.Row(id: $0.id, title: $0.title ?? "Untitled", updatedAt: $0.updatedAt,
                isRunning: SessionActivityTracker.shared.isActive($0.id))
        }
        return .result(value: value,
            dialog: IntentDialog(stringLiteral: sessions.isEmpty ? AppLocalized("No sessions found.") : AppLocalized("Here are your recent Senko sessions.")),
            view: SessionListSnippetView(rows: rows, totalCount: sessions.count))
    }
}
