import SwiftUI

@MainActor struct SessionMCPsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = MCPStore.shared
    @StateObject private var state: MCPSessionState
    @State private var reviewing: MCPServerConfig?
    init(sessionId: String?, ensureSessionId: (() async -> String)? = nil) {
        _state = StateObject(wrappedValue: MCPSessionState(sessionId: sessionId, ensureSessionId: ensureSessionId))
    }
    var body: some View {
        let _ = store.sessionOverrideVersion
        let scope = state.filteredServers
        let allEnabled = !scope.isEmpty && scope.allSatisfy(state.isEnabled)
        NavigationStack {
            List {
                if store.userServers.isEmpty && store.restoredForReview.isEmpty {
                    ContentUnavailableView {
                        Label { Text("Connect a service") } icon: { SenkoMark.image(size: .display) }
                    } description: { Text("Add services in Settings to use their tools in this chat.") }
                } else if scope.isEmpty && store.restoredForReview.isEmpty {
                    ContentUnavailableView.search(text: state.searchQuery)
                } else {
                    ForEach(scope) { server in
                        Toggle(isOn: Binding(get: { state.isEnabled(server) }, set: { state.setOverride(server, $0) })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: server.id)
                                if let note = server.note { Text(verbatim: note).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(2) }
                            }.frame(minHeight: 48)
                        }.accessibilityLabel(server.id).accessibilityIdentifier("mcp.toggle." + server.id)
                    }
                    // A restored service is turned on only after its review, here as in Settings.
                    ForEach(store.restoredForReview.filter { state.searchQuery.isEmpty || $0.id.localizedCaseInsensitiveContains(state.searchQuery) }) { server in
                        MCPRestoredRow(server: server) { reviewing = server }
                    }
                }
            }
            .searchable(text: $state.searchQuery, prompt: "Search services")
            .senkoNavigationTitle(Text("Chat services"))
            .senkoSettingsPage()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { state.applyToAll(scope, enabled: !allEnabled) } label: {
                        Label(allEnabled ? "Disable all" : "Enable all", systemImage: allEnabled ? "minus.circle" : "checkmark.circle")
                    }.disabled(scope.isEmpty).accessibilityIdentifier("mcp.bulk")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(item: $reviewing) { MCPRestoreReviewSheet(server: $0) }
        .onAppear { state.activate(); store.load() }
        .onDisappear { state.cancel() }
    }
}
