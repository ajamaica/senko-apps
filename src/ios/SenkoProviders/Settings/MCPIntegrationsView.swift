import SwiftUI

@MainActor struct MCPIntegrationsView: View {
    @ObservedObject private var store = MCPStore.shared
    @StateObject private var state: MCPListState
    init(initialEditServerId: String? = nil) {
        _state = StateObject(wrappedValue: MCPListState(initialEditServerId: initialEditServerId))
    }
    var body: some View {
        List {
            Group {
                if store.userServers.isEmpty && store.restoredForReview.isEmpty {
                    ContentUnavailableView {
                        Label { Text("Connect a service") } icon: { SenkoMark.image(size: .display) }
                    } description: { Text("Add a service or import its JSON configuration to give Senko more tools.") }
                }
                ForEach(store.userServers) { server in
                    Button { state.presentation = .edit(server.id) } label: {
                        HStack(spacing: 12) {
                            Circle().fill(server.enabled ? SenkoColor.ember : SenkoColor.secondary).frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(verbatim: server.id).senkoType(.headline)
                                    Spacer()
                                    Text(verbatim: server.isHTTP ? "HTTP" : server.isSTDIO ? "STDIO" : "—")
                                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                                }
                                Text(verbatim: server.transportSummary).senkoType(.caption).lineLimit(1).truncationMode(.middle)
                                Text(server.enabled ? "Enabled" : "Disabled").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            }
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("mcp.server." + server.id)
                    .accessibilityAction(named: Text("View tools")) { state.presentation = .tools(server.id) }
                    .contextMenu { Button("View tools", systemImage: "wrench.and.screwdriver") { state.presentation = .tools(server.id) } }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button("View tools", systemImage: "wrench.and.screwdriver") { state.presentation = .tools(server.id) }.tint(SenkoColor.ember)
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            // Refused when servers.json could not be read: the service stays, and the user is told.
                            if !store.delete(id: server.id) { SenkoToast.show(AppLocalized("Couldn't read this file")) }
                        }
                    }
                }

                // Restored services wait here, off, until the user reviews and turns each on.
                ForEach(store.restoredForReview) { server in
                    MCPRestoredRow(server: server) { state.presentation = .review(server) }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { store.discardRestored(server.id) }
                        }
                }
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoNavigationTitle(Text("Connected services"))
        .senkoSettingsChrome()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add service", systemImage: "plus") { state.presentation = .add }
                    Button("Import JSON", systemImage: "square.and.arrow.down") { state.presentation = .importJSON }
                } label: { SenkoCircleLabel(symbol: "plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("Add service").accessibilityIdentifier("mcp.add")
            }.sharedBackgroundVisibility(.hidden)
        }
        .sheet(item: $state.presentation) { route in
            switch route {
            case .add: MCPFormSheet(server: nil)
            case .importJSON: MCPJSONImportSheet()
            case .edit(let id):
                if let server = store.userServers.first(where: { $0.id == id }) { MCPFormSheet(server: server) }
            case .tools(let id): MCPToolsSheet(serverName: id)
            case .review(let server): MCPRestoreReviewSheet(server: server)
            }
        }
        .onAppear { state.appear() }
        .onDisappear { state.cancel() }
    }
}
