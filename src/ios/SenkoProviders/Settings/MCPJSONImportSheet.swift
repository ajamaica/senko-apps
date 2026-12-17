import SwiftUI

@MainActor struct MCPJSONImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = MCPImportDraft()
    @State private var committed = false
    var body: some View {
        NavigationStack {
            Form {
                Section("JSON configuration") {
                    TextEditor(text: $draft.text).senkoType(.headline, plain: true).monospaced()
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .frame(minHeight: 220).accessibilityLabel("JSON configuration").accessibilityIdentifier("mcp.import.text")
                }
                if let error = draft.errorMessage { Text(verbatim: error).foregroundStyle(SenkoColor.ember) }
                if !draft.parsed.isEmpty {
                    Section {
                        Text("Services to import: \(draft.parsed.count)")
                        ForEach(draft.parsed) { server in
                            Label {
                                HStack { Text(verbatim: server.id); Spacer(); Text(verbatim: server.isSTDIO ? "STDIO" : "HTTP").foregroundStyle(SenkoColor.secondary) }
                            } icon: { Image(systemName: server.isSTDIO ? "terminal" : "network") }
                        }
                    }
                }
            }
            .senkoNavigationTitle(Text("Import services"))
            .senkoSettingsPage()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button {
                    guard !committed else { return }
                    if draft.parsed.isEmpty { draft.parse(using: MCPStore.shared.parseImport) }
                    else if draft.commit(using: MCPStore.shared.commitImport) { committed = true; dismiss() }
                } label: {
                    Label(draft.parsed.isEmpty ? "Preview import" : "Import services", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.senko())
                    .disabled(committed || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("mcp.import.action").padding().background(SenkoColor.paper)
            }
        }
    }
}
