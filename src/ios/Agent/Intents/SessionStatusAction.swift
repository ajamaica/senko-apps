import AppIntents
import Foundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct GetSessionStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Session Status"
    static var description = IntentDescription("Gets the current status of a Senko session, including whether the agent is still running, the latest message, and last tool call.")
    static var openAppWhenRun = false
    static var isDiscoverable = false
    @Parameter(title: "Session ID") var sessionID: String

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<SessionStatus> & ProvidesDialog & ShowsSnippetView {
        let stored = await ChatStore.shared.getSession(sessionID)
        let running = SessionActivityTracker.shared.isActive(sessionID)
        let title = stored?.title ?? "Untitled"
        let updated = stored?.updatedAt ?? Date()
        var model = stored?.modelId ?? "unknown"
        let providers = ProviderConfigStore.shared
        if let binding = providers.binding(for: sessionID) {
            let reference: String
            switch binding.primarySource {
            case .group(_, let resolved): reference = resolved
            case .directEntry(let entry, let key): reference = key ?? entry
            }
            if let entry = providers.entry(for: reference) { model = entry.model.displayName }
        }
        var message = ""
        var tool = ""
        if let vm = ViewModelCache.shared.get(for: sessionID) {
            let last = vm.messages.last { $0.role == .assistant && !$0.isInternalBridge }
            let blocks = last?.blocks ?? []
            let text = blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n")
            message = text.isEmpty ? last?.content ?? "" : text
            if let block = blocks.last(where: { $0.toolStatus != nil }) {
                tool = block.toolSummary ?? block.toolDescription
            }
        } else {
            // Only the session list carries the last message; a single fetched session does not.
            message = await ChatStore.shared.listSessions().first { $0.id == sessionID }?.lastMessage ?? ""
        }
        let value = SessionStatus(sessionId: sessionID, title: title, modelName: model, isRunning: running,
            lastMessage: message, lastTool: tool, updatedAt: updated)
        return .result(value: value,
            dialog: IntentDialog(stringLiteral: running ? AppLocalized("\(title) is still running.") : AppLocalized("\(title) is not running.")),
            view: SessionStatusSnippetView(sessionId: sessionID, title: title, modelName: model, isRunning: running,
                lastMessage: message, lastTool: tool, updatedAt: updated))
    }
}

struct SessionStatus: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Session Status", numericFormat: "Session Status")
    static var defaultQuery = SessionStatusQuery()
    var id: String { sessionId }
    @Property(title: "Session ID") var sessionId: String
    @Property(title: "Title") var title: String
    @Property(title: "Model") var modelName: String
    @Property(title: "Is Running") var isRunning: Bool
    @Property(title: "Last Message") var lastMessage: String
    @Property(title: "Last Tool") var lastTool: String
    @Property(title: "Updated At") var updatedAt: Date
    init(sessionId: String, title: String, modelName: String, isRunning: Bool, lastMessage: String, lastTool: String, updatedAt: Date) {
        self.sessionId = sessionId; self.title = title; self.modelName = modelName
        self.isRunning = isRunning; self.lastMessage = lastMessage; self.lastTool = lastTool; self.updatedAt = updatedAt
    }
    var displayRepresentation: DisplayRepresentation {
        .init(title: "\(title)", subtitle: "\(isRunning ? AppLocalized("Running") : AppLocalized("Idle")) · \(modelName)")
    }
}
struct SessionStatusQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SessionStatus] { [] }
}
