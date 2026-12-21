import CryptoKit
import SwiftUI

private struct IntegrationIcon: View {
    let id: String
    var fallback = "link"

    var body: some View {
        SenkoRowGlyph {
            if let icon = UIImage(named: "integration_\(id)") {
                Image(uiImage: icon)
                    .resizable().scaledToFit()
                    .frame(width: SenkoIconSize.large, height: SenkoIconSize.large)
            } else {
                Image(systemName: fallback).senkoIcon(SenkoIconSize.control)
            }
        }
        .foregroundStyle(SenkoColor.ink)
        .accessibilityHidden(true)
    }
}

struct ChatConnection: Decodable, Identifiable {
    let id: String
    var status: String
    let name: String
    let summary: String
    var category: String? = nil
    var keywords: String? = nil
    var featured: Bool? = nil

    var isValid: Bool {
        id.wholeMatch(of: /[a-z][a-z0-9_]{0,63}/) != nil && !name.isEmpty && !summary.isEmpty
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func matching(_ services: [Self], search: String, filter: String = "all") -> [Self] {
        let terms = words(search)
        if terms.isEmpty {
            return services.filter { service in
                switch filter {
                case "popular": service.featured != false || service.status != "available"
                case "linked": service.status != "available"
                case "all": true
                default: service.category == filter
                }
            }.sorted { $0.status != "available" && $1.status == "available" }
        }
        let query = terms.joined()
        // Keep server popularity order within a rank. Search always spans every category.
        return services.compactMap { service -> (Int, Self)? in
            let name = words(service.name).joined()
            if name == query { return (0, service) }
            if name.hasPrefix(query) { return (1, service) }
            if name.contains(query) { return (2, service) }
            let keywords = words(service.keywords ?? "")
            if keywords.contains(query) { return (3, service) }
            let fields = [service.name, service.keywords ?? "", service.category ?? "", service.summary]
            let text = fields.joined(separator: " ").lowercased()
            return terms.allSatisfy { text.contains($0) } ? (4, service) : nil
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    var stateText: LocalizedStringKey {
        switch status {
        case "connected": "Connected"
        case "pending": "Finish signing in, then return to Senko."
        case "paused": "Paused by your plan. Disconnect another app or upgrade to resume."
        case "disabled": "Senko online tools are unavailable."
        case "available": "Sign in with your account"
        default: "Disconnect and sign in again."
        }
    }
}

struct ChatDirectory: Decodable {
    var services: [ChatConnection] = []
    var used: Int?
    var limit: Int?

    var atLimit: Bool {
        guard let used, let limit else { return false }
        return used >= limit
    }
}
struct ChatConnectLink: Decodable {
    let url: URL

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let text = try values.decode(String.self, forKey: .url)
        guard text.hasPrefix("https://connect.composio.dev/"), let link = URL(string: text),
              link.host == "connect.composio.dev", link.path.count > 1 else {
            throw SenkoAccountError.invalidResponse
        }
        url = link
    }

    private enum CodingKeys: String, CodingKey { case url }
}
private struct ChatDisconnectResult: Decodable { let removed: Bool }

struct IntegrationsView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var session = SenkoSessionStore.shared
    @State private var directory = ChatDirectory()
    @State private var showPlans = false
    private var connections: [ChatConnection] { directory.services }
    @State private var loadingConnections = false
    @State private var connectionFailed = false
    @State private var pendingRemoval: ChatConnection?

    @State private var selectedFilter = "popular"
    @State private var displayLimit = 8

    private var matchedConnections: [ChatConnection] {
        ChatConnection.matching(connections, search: search, filter: selectedFilter)
    }

    private var visibleConnections: [ChatConnection] {
        Array(matchedConnections.prefix(displayLimit))
    }

    private var connectionFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SenkoSpace.s8) {
                filterChip("popular", AppLocalized("Popular"))
                filterChip("all", AppLocalized("All (\(connections.count))"))
                filterChip("linked", AppLocalized("My apps"))
                ForEach(Set(connections.compactMap(\.category)).sorted(), id: \.self) { category in
                    filterChip(category, category)
                }
            }
        }
    }

    private func filterChip(_ key: String, _ title: String) -> some View {
        SenkoChip(value: title, isSelected: selectedFilter == key) {
            selectedFilter = key
            displayLimit = 8
        }.emberSelected()
    }

    private func updateConnections(_ service: ChatConnection? = nil) async {
        guard session.isSignedIn else { directory = ChatDirectory(); return }
        guard !loadingConnections else { return }
        loadingConnections = true
        defer { loadingConnections = false }
        connectionFailed = false
        do {
            if let service {
                let path = "v1/integrations/\(service.id)"
                if service.status == "available" {
                    let link: ChatConnectLink
                    do {
                        link = try await SenkoAPIClient.post(path + "/connect")
                    } catch SenkoAccountError.http(402) {
                        // Capacity can change on another device while this screen is open.
                        try await refreshDirectory()
                        return
                    }
                    try Task.checkCancellation()
                    if let index = connections.firstIndex(where: { $0.id == service.id }) {
                        directory.services[index].status = "pending"
                        directory.used = directory.used.map { $0 + 1 }
                    }
                    openURL(link.url) { accepted in
                        if !accepted { connectionFailed = true }
                    }
                    return
                }
                let result: ChatDisconnectResult = try await SenkoAPIClient.post(path + "/disconnect")
                guard result.removed else { throw SenkoAccountError.invalidResponse }
            }
            try await refreshDirectory()
        } catch SenkoAccountError.http(404) where service == nil {
            directory = ChatDirectory()
        } catch {
            if !Task.isCancelled { connectionFailed = true }
        }
    }

    private func refreshDirectory() async throws {
        var current: ChatDirectory = try await SenkoAPIClient.get("v1/integrations")
        try Task.checkCancellation()
        current.services = current.services.filter(\.isValid)
        directory = current
    }

    @ViewBuilder private var connectedServices: some View {
        if !connections.isEmpty || connectionFailed {
            Section {
                if let used = directory.used {
                    if let limit = directory.limit {
                        Text("\(used) of \(limit) connections used").senkoType(.body, emphasis: true)
                        if directory.atLimit {
                            Text("Pending sign-ins count toward your limit. Disconnect an app or upgrade for more connections. Plus includes 5. Pro and Max are unlimited.")
                                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            Button("View plans") { showPlans = true }.buttonStyle(.senko(.secondary, size: .compact))
                        }
                    } else {
                        Text("Unlimited connections").senkoType(.body, emphasis: true)
                    }
                }
                if !connections.isEmpty && search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    connectionFilters
                    if selectedFilter == "linked" && matchedConnections.isEmpty {
                        Text("No linked apps yet. Choose an app in Popular or All to sign in.")
                            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                }
                if !visibleConnections.isEmpty {
                    Text("Composio stores your authorization and may log requests and results. Review the permissions before granting access. They may cover more than Senko uses.")
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                ForEach(visibleConnections) { service in
                    VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                        HStack(spacing: SenkoSpace.s8) {
                            IntegrationIcon(id: service.id)
                            Text(service.name).senkoType(.body, emphasis: true)
                        }
                        Text(service.summary).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        if service.status != "available" || !directory.atLimit {
                            Text(service.stateText).senkoType(.caption, emphasis: true)
                        }
                        if service.status == "available" {
                            if !directory.atLimit {
                                Button { Task { await updateConnections(service) } } label: {
                                    Label("Connect \(service.name)", systemImage: "link")
                                }.buttonStyle(.senko(.primary, size: .compact))
                            }
                        } else {
                            Button { pendingRemoval = service } label: {
                                Label("Disconnect \(service.name)", systemImage: "link")
                            }.buttonStyle(.senko(.secondary, size: .compact))
                        }
                    }.padding(.vertical, SenkoSpace.s8)
                }
                if matchedConnections.count > displayLimit {
                    Button { displayLimit += 8 } label: {
                        Label("Show more apps", systemImage: "chevron.down")
                    }.buttonStyle(.senko(.secondary, size: .compact))
                }
                if connectionFailed {
                    Text("Couldn’t update connections. Check again.").senkoType(.caption)
                }
                Button { Task { await updateConnections() } } label: {
                    Label("Check connections", systemImage: "arrow.clockwise")
                }.buttonStyle(.senko(.secondary, size: .compact))
                if loadingConnections { SenkoSpinner() }
            } header: {
                Text("Sign in for Senko chats")
            }.listRowBackground(SenkoColor.surface).disabled(loadingConnections)
        }
    }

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
            connectedServices
            Section {
                ForEach(visibleIntegrations) { integration in
                    NavigationLink {
                        IntegrationDetailView(integration: integration)
                    } label: {
                        HStack(spacing: 14) {
                            IntegrationIcon(id: integration.id, fallback: integration.symbol)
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
                else if visibleIntegrations.isEmpty && visibleConnections.isEmpty { Text("No matching integrations") }
            } header: {
                if !connections.isEmpty && !visibleIntegrations.isEmpty { Text("Manual setup") }
            } footer: {
                if !visibleIntegrations.isEmpty {
                    Text("Connect your own accounts so Senko can work with the services you use.")
                }
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome(editorRole: close == nil)
        .sheet(isPresented: $showPlans, onDismiss: { Task { await updateConnections() } }) { SenkoSubscriptionSheet() }
        .onChange(of: search) { _, _ in displayLimit = 8 }
        .task(id: session.isSignedIn) { await updateConnections() }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active { Task { await updateConnections() } }
        }
        .confirmationDialog("Disconnect this account?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { service in
            Button("Disconnect \(service.name)", role: .destructive) {
                Task { await updateConnections(service) }
            }
        } message: { _ in
            Text("This removes the Composio connection and requests revocation. Manually saved tokens stay in place.")
        }
        .modifier(IntegrationsSheetClose(close: close))
        // At the top, not in the bottom toolbar, where it floated over the last rows on iPhone.
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find an integration")
        .tint(SenkoColor.ember).senkoNavigationTitle(Text("Integrations"))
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
                } icon: { IntegrationIcon(id: integration.id, fallback: integration.symbol) }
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
        .senkoNavigationTitle(Text(integration.name))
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
