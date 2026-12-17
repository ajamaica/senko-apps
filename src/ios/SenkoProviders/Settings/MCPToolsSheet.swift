import SwiftUI

@MainActor struct MCPToolsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var state: MCPToolsState
    @State private var refreshTask: Task<Void, Never>?
    init(serverName: String, refreshTools: @escaping (String) async throws -> [MCPStore.MCPToolInfo] = {
        try await MCPStore.shared.refreshTools(server: $0)
    }) {
        _state = StateObject(wrappedValue: MCPToolsState(serverName: serverName, refreshTools: refreshTools))
    }
    var body: some View {
        NavigationStack {
            List {
                if state.isLoading {
                    HStack(spacing: SenkoSpace.s8) { SenkoSpinner(); Text("Loading tools…") }
                } else if let error = state.errorText {
                    Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }.foregroundStyle(SenkoColor.ember)
                } else if state.tools.isEmpty {
                    SenkoSectionEmpty("No tools available", systemImage: "wrench.and.screwdriver")
                } else {
                    ForEach(state.tools) { tool in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: tool.name).senkoType(.headline, plain: true).monospaced()
                            Text(verbatim: tool.description).foregroundStyle(SenkoColor.secondary).lineLimit(3)
                        }.frame(minHeight: 48).accessibilityElement(children: .combine)
                    }
                }
            }
            .senkoNavigationTitle(Text(verbatim: state.serverName))
            .senkoSettingsPage()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        refreshTask?.cancel()
                        refreshTask = Task { await state.refresh() }
                    }.disabled(state.isLoading).accessibilityIdentifier("mcp.tools.refresh")
                }
            }
        }
        .task { await state.refresh() }
        .onDisappear { refreshTask?.cancel(); refreshTask = nil; state.cancel() }
    }
}
