import SwiftUI
import UIKit

@MainActor struct MCPFormSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var state: MCPFormState
    @State private var sideRail = WindowMetrics.hasSideRail()
    init(server: MCPServerConfig?) { _state = StateObject(wrappedValue: MCPFormState(server: server)) }
    var body: some View {
        NavigationStack {
            Form {
            Group {
                    Section {
                        TextField("Service name", text: $state.draft.name).disabled(state.draft.original != nil)
                            .accessibilityIdentifier("mcp.name")
                        TextField("Notes", text: $state.draft.note, axis: .vertical).lineLimit(2...4).accessibilityIdentifier("mcp.note")
                        Picker("Transport", selection: $state.draft.transport) {
                            ForEach(MCPDraft.Transport.allCases) { Text(verbatim: $0.rawValue).tag($0) }
                        }
                    }
                    .disabled(state.isAuthorizing)
                    Group {
                        if state.draft.transport == .stdio {
                            Section("Command") {
                                TextField("Executable", text: $state.draft.command)
                                TextField("Arguments", text: $state.draft.argsText)
                                TextField("Startup timeout (60 seconds)", text: $state.draft.startupTimeoutText).keyboardType(.numberPad).keepsLeftToRight()
                            }
                            MCPKeyValueSection(title: "Environment variables", pairs: $state.draft.env)
                        } else {
                            Section("Connection") {
                                HStack {
                                    TextField("Service URL", text: $state.draft.url).keyboardType(.URL).keepsLeftToRight().accessibilityIdentifier("mcp.url")
                                    MCPReferenceMenu(value: $state.draft.url, separator: "")
                                }
                                Picker("Authentication", selection: $state.draft.authMode) {
                                    Text("None").tag(MCPDraft.AuthMode.none)
                                    Text("OAuth (Client ID + Secret)").tag(MCPDraft.AuthMode.oauthStatic)
                                }
                            }
                            MCPKeyValueSection(title: "Headers", pairs: $state.draft.headers)
                            if state.draft.authMode == .oauthStatic { oauthFields }
                        }
                    }.disabled(state.isAuthorizing)
                    if state.isAuthorizing { HStack { SenkoSpinner(); Text("Authorizing…") } }
                    if let error = state.errorText { Text(verbatim: error).foregroundStyle(SenkoColor.ember) }

            }.listRowBackground(SenkoColor.surface)
        }
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .senkoNavigationTitle(state.draft.original == nil ? Text("Add service") : Text("Edit service"))
            .senkoSettingsChrome()
            .toolbar {
                if !sideRail {
                    ToolbarItem(placement: .cancellationAction) { cancelButton }.sharedBackgroundVisibility(.hidden)
                    ToolbarItem(placement: .primaryAction) { exportMenu }.sharedBackgroundVisibility(.hidden)
                }
            }
            .sideRailActions(sideRail) { cancelButton; exportMenu }
            .tracksSideRail($sideRail)
            .safeAreaInset(edge: .bottom) {
                Button {
                    if state.save() { dismiss() }
                } label: { Label("Save service", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 48) }
                    .buttonStyle(.senko(.primary)).disabled(!state.draft.canSave || state.isAuthorizing)
                    .accessibilityIdentifier("mcp.save").padding().background(SenkoColor.paper)
            }
            .overlay(alignment: .top) {
                if state.copiedToast { Text("Copied").padding().background(.regularMaterial, in: Capsule()).accessibilityAddTraits(.updatesFrequently) }
            }
            .sheet(isPresented: Binding(get: { state.shareURL != nil }, set: { if !$0 { state.cleanupShare() } }), onDismiss: state.cleanupShare) {
                if let url = state.shareURL { MCPShareController(url: url) }
            }
        }
        .onAppear { state.appear() }
        .onDisappear { state.cancel() }
    }
    private var cancelButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }.buttonStyle(.senkoCircle).accessibilityLabel("Cancel")
    }
    private var exportMenu: some View {
        Menu {
            Button("Copy JSON", systemImage: "doc.on.doc") {
                DispatchQueue.main.async { state.copyJSON() }
            }
            Button("Share JSON", systemImage: "square.and.arrow.up") {
                DispatchQueue.main.async { state.shareJSON() }
            }
        } label: { SenkoCircleLabel(symbol: "square.and.arrow.up") }
        .buttonStyle(.plain)
        .accessibilityLabel("Export service").disabled(!state.draft.canSave)
    }
    private var oauthFields: some View {
        Section {
            TextField("Client ID", text: $state.draft.oauthClientId)
            SecureField("Client secret", text: $state.draft.oauthClientSecret).textContentType(.oneTimeCode)
            TextField("Authorization URL", text: $state.draft.oauthAuthEndpoint).keyboardType(.URL).keepsLeftToRight()
            TextField("Token URL", text: $state.draft.oauthTokenEndpoint).keyboardType(.URL).keepsLeftToRight()
            TextField("Scopes", text: $state.draft.oauthScopes)
            TextField(MCPOAuthController.defaultRedirectURI, text: $state.draft.oauthRedirectURI).keyboardType(.URL).keepsLeftToRight()
                .accessibilityLabel("Redirect URL")
            Button { state.authorize() } label: {
                Label(state.isAuthorized ? "Authorize again" : "Authorize", systemImage: "person.badge.key")
            }.frame(minHeight: 48).disabled(!state.canAuthorize)
            if state.isAuthorized {
                Label("Authorized", systemImage: "checkmark.circle").foregroundStyle(SenkoColor.ember)
                Button("Sign out", systemImage: "rectangle.portrait.and.arrow.forward") { state.signOut() }.frame(minHeight: 48)
            }
        } header: { Text("OAuth") } footer: {
            Text("Register the redirect URL with the service. Leave it blank to use http://localhost:54546/callback. Secrets and tokens stay on this device and do not sync.")
        }
    }
}

private struct MCPKeyValueSection: View {
    let title: LocalizedStringKey
    @Binding var pairs: [MCPDraft.KeyValue]
    @State private var pending: UUID?
    var body: some View {
        Section {
            ForEach($pairs) { $pair in
                HStack {
                    VStack {
                        TextField("Key", text: $pair.key)
                        HStack {
                            TextField("Value", text: $pair.value)
                            MCPReferenceMenu(value: $pair.value)
                        }
                    }
                    Button {
                        if (pair.key + pair.value).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            pairs.removeAll { $0.id == pair.id }
                        } else { pending = pair.id }
                    } label: { Image(systemName: "trash").frame(width: 48, height: 48) }
                        .buttonStyle(.borderless).foregroundStyle(SenkoColor.ember).accessibilityLabel("Remove entry")
                }
            }.onDelete { pairs.remove(atOffsets: $0) }
            Button("Add entry", systemImage: "plus") { pairs.append(.init()) }.frame(minHeight: 48)
        } header: { Text(title) } footer: {
            Text("Use $$NAME to reference a variable from Settings.")
        }
        .alert("Remove entry?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { id in
            Button("Remove", role: .destructive) { pairs.removeAll { $0.id == id }; pending = nil }
            Button("Cancel", role: .cancel) { pending = nil }
        }
    }
}

// style: exception (System alerts, menus and lists: a system Menu of variables; nothing is drawn)
private struct MCPReferenceMenu: View {
    @ObservedObject private var environment = EnvVarStore.shared
    @Binding var value: String
    var separator = " "
    var body: some View {
        Menu {
            if environment.entries.isEmpty { Text("Add variables in Settings to reference them here.") }
            ForEach(environment.entries) { entry in
                Button { value = MCPDraft.appendingReference(entry.key, to: value, separator: separator) } label: {
                    Label(entry.key, systemImage: "text.badge.plus")
                }
            }
        } label: { Image(systemName: "text.badge.plus").frame(width: 48, height: 48) }
        .accessibilityLabel("Insert variable")
    }
}

private struct MCPShareController: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [SenkoShareSheet.sanitizedShareURL(url) ?? url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
