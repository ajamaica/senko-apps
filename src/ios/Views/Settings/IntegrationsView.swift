import CryptoKit
import SwiftUI

struct IntegrationsView: View {
    /// Set when the screen is its own stacked sheet (Code's Connect GitHub): it gets a ✕ (in iPhone Duo's side rail when
    /// that shows) and no editor toolbar role. Nil, as from Settings, changes nothing.
    var close: (() -> Void)? = nil
    @ObservedObject private var environment = EnvVarStore.shared
    private let integrations = ServiceIntegration.catalog
    @State private var search = ""
    /// Code's scopes notice on the GitHub row: the scopes the saved classic token lacks (Code on only).
    @State private var githubMissing: CodeGitHubIntegrationNotice.Missing?
    private var visibleIntegrations: [ServiceIntegration] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return integrations.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Section {
                ForEach(visibleIntegrations) { integration in
                    NavigationLink {
                        IntegrationDetailView(integration: integration)
                    } label: {
                        HStack(spacing: 14) {
                            SenkoRowGlyph(integration.symbol).foregroundStyle(SenkoColor.ink)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(integration.name).senkoType(.body, emphasis: true)
                                Text(integration.summary).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                                Text(IntegrationEnvironment.key(for: integration, store: environment) == nil ? "Connect account" : "Token saved")
                                    .senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ember)
                            }.padding(.vertical, 8)
                        }
                    }
                    if integration.id == "github", let githubMissing {
                        CodeGitHubScopesNotice(scopes: githubMissing.scopes, tokenURL: githubMissing.url)
                            .padding(.vertical, 6)
                    }
                }
                if integrations.isEmpty { Text("Integrations couldn’t load. Please reopen Senko.") }
                else if visibleIntegrations.isEmpty { Text("No matching integrations") }
            } footer: {
                Text("Connect your own accounts so Senko can work with the services you use.")
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome(editorRole: close == nil)
        .modifier(IntegrationsSheetClose(close: close))
        // At the top, not in the bottom toolbar, where it floated over the last rows on iPhone.
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find an integration")
        .tint(SenkoColor.ember).navigationTitle("Integrations")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: CodeGitHubIntegrationNotice.tokenFingerprint(integrations, store: environment)) {
            githubMissing = await CodeGitHubIntegrationNotice.missing(integrations, store: environment)
        }
    }
}

/// The ✕ of Integrations shown as its own sheet; nothing when it is a pushed Settings page.
private struct IntegrationsSheetClose: ViewModifier {
    let close: (() -> Void)?

    func body(content: Content) -> some View {
        if let close {
            content.senkoSheetClose(accessibilityID: "settings.integrations.close", action: close)
        } else {
            content
        }
    }
}

@MainActor
enum IntegrationEnvironment {
    static func key(for integration: ServiceIntegration, store: EnvVarStore) -> String? {
        var values: [String: String] = [:]
        for entry in store.entries where integration.credentialKeys.contains(entry.key) {
            values[entry.key] = store.value(forKey: entry.key)
        }
        return integration.effectiveKey(values: values)
    }

    /// Restore the previous values if either half of a server/token pair fails to save.
    static func save(_ values: [String: String], store: EnvVarStore, name: String) throws {
        for key in values.keys where store.entries.filter({ $0.key == key }).count > 1 {
            throw ServiceIntegration.ConnectionError("Resolve duplicate environment variables in Advanced before connecting.")
        }
        let originalEntries = store.entries.filter { values[$0.key] != nil }
        let originals = Dictionary(uniqueKeysWithValues: values.keys.map { ($0, store.value(forKey: $0)) })
        for (key, value) in values {
            if let entry = originalEntries.first(where: { $0.key == key }) { store.update(id: entry.id, key: key, value: value) }
            else { store.add(key: key, value: value, note: "\(name) · Integrations") }
        }
        let persisted = store.allAsDict()
        guard values.allSatisfy({ persisted[$0.key] == $0.value }) else {
            for key in values.keys {
                if let entry = store.entries.first(where: { $0.key == key }) {
                    if let old = originals[key] ?? nil { store.update(id: entry.id, key: key, value: old) }
                    else { store.delete(id: entry.id) }
                }
            }
            throw ServiceIntegration.ConnectionError("Couldn’t save the connection. Check Environment Variables before trying again.")
        }
    }

    static func enableSkill(_ integration: ServiceIntegration, store: SkillStore) throws {
        if !store.skills.contains(where: { $0.id == integration.skillID }) {
            guard let directory = Bundle.main.resourceURL?.appendingPathComponent("integrations"),
                  let content = try? String(contentsOf: directory.appendingPathComponent(integration.skillPath), encoding: .utf8) else {
                throw ServiceIntegration.ConnectionError("The connection was saved, but its skill couldn’t load. Try enabling it again.")
            }
            try store.importSkill(content: content)
        }
        store.setEnabled(integration.skillID, enabled: true)
    }
}

private struct IntegrationDetailView: View {
    let integration: ServiceIntegration
    @ObservedObject private var environment = EnvVarStore.shared
    @ObservedObject private var skills = SkillStore.shared
    @State private var token = ""
    @State private var server = ""
    @State private var allowHTTP = false
    @State private var loadedServer = false
    @State private var busy = false
    @State private var enableSkillOnConnect = true
    @State private var login: String?
    @State private var checkedFingerprint: String?
    @State private var error: String?
    @State private var confirmDisconnect = false

    private var activeKey: String? { IntegrationEnvironment.key(for: integration, store: environment) }
    private var savedToken: String? { activeKey.flatMap { environment.value(forKey: $0) } }
    private var savedServer: String { integration.serverURLKey.flatMap { environment.value(forKey: $0) } ?? "" }
    private var fingerprint: String? { savedToken.map { SHA256.hash(data: Data(($0 + "\n" + savedServer).utf8)).map { String(format: "%02x", $0) }.joined() } }
    private var verifiedLogin: String? { checkedFingerprint == fingerprint ? login : nil }
    private var skillEnabled: Bool { skills.skills.first { $0.id == integration.skillID }?.isEnabled == true }
    private var matchingEntries: [EnvVarEntry] { environment.entries.filter { integration.environmentKeys.contains($0.key) } }

    var body: some View {
        Form {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verifiedLogin.map { "Connected · \($0)" } ?? (savedToken == nil ? "Connect your account" : "Token saved"))
                            .senkoType(.headline)
                        Text(integration.summary).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                } icon: { Image(systemName: integration.symbol).foregroundStyle(SenkoColor.ember) }
                .padding(.vertical, 6)
                if savedToken != nil {
                    Button { check(replacing: false) } label: {
                        Label("Check saved connection", systemImage: "checkmark.shield")
                    }.disabled(busy)
                }
            }.listRowBackground(SenkoColor.surface)

            Section {
                if integration.serverURLKey != nil {
                    TextField("Server address", text: $server)
                        .keyboardType(.URL).keepsLeftToRight().textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
                    Text("Use the address you open in your browser, such as http://homeassistant.local:8123. To change servers, paste a token for the new server.")
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    if server.lowercased().hasPrefix("http:") || savedServer.lowercased().hasPrefix("http:") {
                        Toggle("Allow HTTP on my trusted network", isOn: $allowHTTP).disabled(busy)
                        Text("HTTP sends your access token without encryption. Use HTTPS for remote access.")
                            .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    }
                }
                SecureField(savedToken == nil ? "Paste access token" : "Paste a new token", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .privacySensitive().disabled(busy).accessibilityIdentifier("integration.token")
                Link(destination: integration.tokenURL) { Label(integration.id == "home_assistant" ? "How to create a token" : "Create a token on \(integration.name)", systemImage: "arrow.up.forward.square") }
                DisclosureGroup("Choose access") {
                    Text(integration.permissionsHelp).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                }
                if savedToken == nil {
                    Toggle("Enable \(integration.name) skill", isOn: $enableSkillOnConnect).disabled(busy)
                }
                Button { check(replacing: true) } label: {
                    HStack {
                        Text(savedToken == nil ? "Connect \(integration.name)" : "Verify & replace token").fontWeight(.semibold)
                        Spacer()
                        if busy { SenkoSpinner() } else { Image(systemName: "arrow.forward") }
                    }.frame(minHeight: 32)
                }.disabled(busy || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("integration.connect")
            } header: {
                Text(savedToken == nil ? "Access token" : "Replace token")
            } footer: {
                Text("Your token is checked directly with \(integration.name), then saved in Environment Variables. Existing sync and backup settings apply.")
            }.listRowBackground(SenkoColor.surface)

            if let error {
                Section { Label(error, systemImage: "exclamationmark.circle").senkoType(.body).foregroundStyle(SenkoColor.ember) }
                    .listRowBackground(SenkoColor.surface)
            }

            if savedToken != nil || skills.skills.contains(where: { $0.id == integration.skillID }) {
                Section {
                    Toggle("\(integration.name) skill", isOn: Binding(get: { skillEnabled }, set: { enabled in
                        do {
                            if enabled { try IntegrationEnvironment.enableSkill(integration, store: skills) }
                            else { skills.setEnabled(integration.skillID, enabled: false) }
                        } catch { self.error = error.localizedDescription }
                    })).disabled(busy || (savedToken == nil && !skillEnabled))
                } footer: {
                    Text("Gives Senko instructions for \(integration.name) tasks. Access is controlled by your token’s permissions.")
                }.listRowBackground(SenkoColor.surface)
            }

            Section {
                DisclosureGroup("Advanced") {
                    if let activeKey { LabeledContent("Environment variable", value: activeKey).senkoType(.body) }
                    NavigationLink { EnvironmentVariablesView() } label: { Label("Environment variables", systemImage: "terminal") }
                        .disabled(busy)
                    Text("These are the same variables used by device tools. Changes here or in Advanced apply to both screens.")
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                }
                if !matchingEntries.isEmpty {
                    Button("Disconnect \(integration.name)", role: .destructive) { confirmDisconnect = true }.disabled(busy)
                    Link(integration.id == "home_assistant" ? "Token management guide" : "Manage tokens on \(integration.name)", destination: integration.manageURL)
                }
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome().tint(SenkoColor.ember)
        .navigationTitle(integration.name).navigationBarTitleDisplayMode(.inline)
        .onAppear { if !loadedServer { server = savedServer; loadedServer = true } }
        .confirmationDialog("Disconnect \(integration.name)?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Remove saved tokens", role: .destructive) {
                for entry in matchingEntries { environment.delete(id: entry.id) }
                skills.setEnabled(integration.skillID, enabled: false)
                token = ""; server = ""; login = nil; checkedFingerprint = nil
                error = matchingEntries.isEmpty ? nil : "Some variables couldn’t be removed. Check Environment Variables."
            }
        } message: {
            Text("Removes \(matchingEntries.map(\.key).joined(separator: ", ")) from Environment Variables and disables the \(integration.name) skill. Running tools may retain their current environment. Revoke the token on \(integration.name) to end its access everywhere.")
        }
    }

    private func check(replacing: Bool) {
        let previousFingerprint = fingerprint
        let candidate = replacing ? token : (savedToken ?? "")
        let candidateServer = replacing ? server : savedServer
        let previousServer = savedServer
        busy = true; error = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let clean = try ServiceIntegration.cleanToken(candidate)
                let normalizedServer = integration.serverURLKey == nil ? "" : try IntegrationConnectionClient.serverURL(candidateServer, allowHTTP: allowHTTP).absoluteString
                let account = try await IntegrationConnectionClient().check(integration: integration, token: clean, server: normalizedServer, allowHTTP: allowHTTP)
                guard fingerprint == previousFingerprint, savedServer == previousServer else {
                    throw ServiceIntegration.ConnectionError("Your environment variables changed during this check. Please try again.")
                }
                if replacing {
                    let key = activeKey ?? integration.credentialKeys[0]
                    let entries = matchingEntries.filter { $0.key == key }
                    guard entries.count <= 1 else { throw ServiceIntegration.ConnectionError("There are duplicate variables. Resolve them in Advanced before connecting.") }
                    var values = [key: clean]
                    if let serverKey = integration.serverURLKey { values[serverKey] = normalizedServer }
                    try IntegrationEnvironment.save(values, store: environment, name: integration.name)
                    if integration.serverURLKey != nil { server = normalizedServer }
                    token = ""
                }
                login = account; checkedFingerprint = fingerprint
                if replacing && previousFingerprint == nil && enableSkillOnConnect {
                    try IntegrationEnvironment.enableSkill(integration, store: skills)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
