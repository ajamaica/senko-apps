import SwiftUI

@MainActor struct ProviderInstanceDetailView: View {
    let instanceId: String
    @ObservedObject private var store = ProviderConfigStore.shared
    @StateObject private var activity = ProviderDetailActivity()
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var endpoint = ""
    @State private var userAgent = ""
    @State private var apiKey = ""
    @State private var tokenDraft = ""
    @State private var loaded = false
    @State private var revealKey = false
    @State private var credentialRevision = 0
    @State private var presentation: Presentation?
    @State private var thinkingRequest: ThinkingRuleEditorRequest?
    @State private var deletion: Deletion?
    @State private var exportFolder: URL?
    private var instance: ProviderInstance? { store.instance(for: instanceId) }
    private enum Presentation: Identifiable {
        case choice, custom, model(ModelEntry), token, kimi, share(URL), failure(String)
        var id: String {
            switch self {
            case .choice: "choice"
            case .custom: "custom"
            case .model(let entry): "model:" + entry.id
            case .token: "token"
            case .kimi: "kimi"
            case .share(let url): url.absoluteString
            case .failure: "failure"
            }
        }
    }
    private enum Deletion { case provider, model(String) }
    var body: some View {
        Group {
            if let instance { form(instance) }
            else { SenkoSectionEmpty("Provider not found", systemImage: "questionmark.folder") }
        }
        .senkoNavigationTitle(Text(instance?.label ?? AppLocalized("Provider")))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: export) { SenkoCircleLabel(symbol: "square.and.arrow.up") }.buttonStyle(.senkoCircle).accessibilityLabel("Export").disabled(instance == nil).accessibilityIdentifier("provider.export")
            }.sharedBackgroundVisibility(.hidden)
        }
        .task { loadDrafts() }
        .onChange(of: instance?.customBaseURL) { previous, current in
            // External conversions must not be undone by a stale open draft.
            if loaded, endpoint.trimmingCharacters(in: .whitespacesAndNewlines) == (previous ?? "") { endpoint = current ?? "" }
        }
        .onChange(of: instance?.customUserAgent) { previous, current in
            if loaded, userAgent.trimmingCharacters(in: .whitespacesAndNewlines) == (previous ?? "") { userAgent = current ?? "" }
        }
        .onDisappear {
            if loaded { commit(.endpoint(endpoint)); commit(.userAgent(userAgent)) }
            activity.cancelAll()
        }
        .sheet(item: $presentation, onDismiss: clearExport) { destination($0) }
        .sheet(item: $thinkingRequest) { request in
            ThinkingRuleEditorView(instanceId: instanceId, existing: request.rule, createsNew: request.isNew) { draft in
                await commitThinkingRule(draft, read: { await store.thinkingRules(for: instanceId) }, write: { rule, order in
                    await store.saveThinkingRule(rule, instanceId: instanceId, sortOrder: order)
                })
            }
        }
        .confirmationDialog("Confirm deletion", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let target = deletion else { return }
                deletion = nil
                switch target {
                case .provider: activity.cancelAll(); store.removeInstance(instanceId); dismiss()
                case .model(let id): store.removeEntry(id)
                }
            }
            Button("Cancel", role: .cancel) { deletion = nil }
        }
    }
    private func form(_ provider: ProviderInstance) -> some View {
        Form {
            Group {
                Section { Button { presentation = .choice } label: { Label("Use in new chats", systemImage: "bubble.left.and.bubble.right") } }
                Section("Label") {
                    TextField("Name", text: $label).autocorrectionDisabled().accessibilityIdentifier("provider.label")
                        .onChange(of: label) { _, value in if loaded { commit(.label(value)) } }
                }
                if provider.providerType == .apple { AppleProviderStatusSection() }
                else {
                    credentials(provider)
                    Section("Custom API Base") {
                        TextField(endpointPlaceholder(provider.providerType), text: $endpoint).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).keepsLeftToRight()
                            .accessibilityIdentifier("provider.endpoint").onSubmit { commit(.endpoint(endpoint)) }
                        Toggle("Auto Append \"/v1\"", isOn: binding(provider.appendV1Suffix, ProviderDetailSetting.appendVersion)).accessibilityIdentifier("provider.append-v1")
                    }
                    if provider.supportsCustomUserAgent {
                        Section("User-Agent") {
                            TextField("Default", text: $userAgent).senkoType(.headline, plain: true).monospaced().textInputAutocapitalization(.never).autocorrectionDisabled()
                                .onSubmit { commit(.userAgent(userAgent)) }.accessibilityIdentifier("provider.user-agent")
                        }
                    }
                }
                if provider.supportsAzureMode {
                    Section("API Format") {
                        Picker("API Format", selection: binding(provider.providerType == .openAIResponses, ProviderDetailSetting.responses)) {
                            Text("Chat Completions").tag(false); Text("Responses API").tag(true)
                        }.accessibilityIdentifier("provider.api-format")
                        Toggle("Azure OpenAI", isOn: binding(provider.azureMode, ProviderDetailSetting.azure)).accessibilityIdentifier("provider.azure")
                    }
                }
                if provider.supportsImageEndpointSetting {
                    Section {
                        Picker("Image Endpoint", selection: binding(provider.imageEndpointMode, ProviderDetailSetting.imageEndpoint)) {
                            Text("Auto").tag(ImageEndpointMode.auto)
                            Text("/images/generations").tag(ImageEndpointMode.imagesGenerations)
                            Text("/chat/completions").tag(ImageEndpointMode.chatCompletions)
                        }.accessibilityIdentifier("provider.image-endpoint")
                    } footer: {
                        Text("Auto chooses an image endpoint for the model.")
                        if let resolved = provider.imageEndpointResolved { Text(resolved == .imagesGenerations ? "/images/generations" : "/chat/completions") }
                    }
                }
                if provider.credentialType == .oauth && provider.providerType != .antigravity {
                    Section("Manual Token") {
                        let configured = ProviderKeychainHelper.loadOAuthString(instanceId: instanceId, account: "manual-oauth-token") != nil
                        if configured { Label("Configured", systemImage: "checkmark.circle") }
                        Button { tokenDraft = ""; presentation = .token } label: { Label(configured ? "Change Token" : "Set Manual Bearer Token", systemImage: "key") }.accessibilityIdentifier("provider.manual-token")
                        if configured {
                            Button(role: .destructive) { ProviderKeychainHelper.deleteOAuthString(instanceId: instanceId, account: "manual-oauth-token"); credentialRevision += 1 } label: { Label("Remove token", systemImage: "trash") }.accessibilityIdentifier("provider.remove-token")
                        }
                    }
                }
                Section("Status") { Toggle("Enabled", isOn: binding(provider.isEnabled, ProviderDetailSetting.enabled)).accessibilityIdentifier("provider.enabled") }
                ThinkingRulesSection(instanceId: instanceId, sampleModelId: store.entries(for: instanceId).first?.baseModel.id, editorRequest: $thinkingRequest)
                modelSection
                if provider.providerType != .apple {
                    Section { Button { presentation = .custom } label: { Label("Add custom model", systemImage: "plus") } }
                }
                if store.hasVoiceModels(for: instanceId) {
                    Section {
                        NavigationLink { ShadowVoiceProviderDetailView(instanceId: instanceId) } label: {
                            HStack { Label("Voice services", systemImage: "waveform"); if store.isVoiceShadowDisabled(instanceId) { Spacer(); Text("Hidden").foregroundStyle(SenkoColor.secondary) } }
                        }
                    }
                }
                Section { Button(role: .destructive) { deletion = .provider } label: { Label("Delete Provider", systemImage: "trash") }.accessibilityIdentifier("provider.delete") }

            }.listRowBackground(SenkoColor.surface)
        }.senkoSettingsChrome()
    }
    private func credentials(_ provider: ProviderInstance) -> some View {
        Section("Authentication") {
            if provider.credentialType == .apiKey {
                HStack {
                    ZStack(alignment: .leading) {
                        TextField("API Key", text: Binding(get: { apiKey }, set: saveAPIKey)).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .foregroundStyle(revealKey ? SenkoColor.ink : Color.clear)
                            .accessibilityIdentifier("provider.api-key")
                        if !revealKey { Text(String(repeating: "•", count: apiKey.count)).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
                    }.privacySensitive()
                    Button { revealKey.toggle() } label: { Image(systemName: revealKey ? "eye.slash" : "eye").frame(width: 48, height: 48) }
                        .buttonStyle(.borderless).accessibilityLabel(revealKey ? "Hide API key" : "Show API key").accessibilityIdentifier("provider.reveal-key")
                }
                .contextMenu { if !apiKey.isEmpty { Button { UIPasteboard.general.string = apiKey } label: { Label("Copy", systemImage: "doc.on.doc") } } }
            } else {
                let _ = credentialRevision + activity.revision + Int(store.authRevision)
                let account = ProviderDetailAccount.read(provider)
                Label(account.statusText, systemImage: account.connected ? "checkmark.circle" : "person.crop.circle")
                if account.connected {
                    Button {
                        activity.start(.tokenCopy) {
                            let token = try await account.copyToken()
                            try Task.checkCancellation()
                            if let token, !token.isEmpty { UIPasteboard.general.string = token }
                            return .init()
                        }
                    } label: { Label("Copy Token", systemImage: "doc.on.doc") }.disabled(activity.running.contains(.tokenCopy))
                    Button(role: .destructive) {
                        activity.cancel(.authentication); activity.cancel(.tokenCopy); account.logout(); credentialRevision += 1
                    } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.forward") }
                } else {
                    Button {
                        if account.deviceCode { presentation = .kimi }
                        else { activity.start(.authentication) { try await account.login(); return .init() } }
                    } label: {
                        HStack { Label(AppLocalized(String.LocalizationValue(stringLiteral: account.signInTitle)), systemImage: "person.crop.circle"); if activity.running.contains(.authentication) { SenkoSpinner() } }
                    }.disabled(activity.running.contains(.authentication))
                }
            }
        }
    }
    private var modelSection: some View {
        Section {
            ForEach(store.entries(for: instanceId)) { entry in
                HStack {
                    Button { presentation = .model(entry) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.model.displayName).foregroundStyle(entry.isHidden ? SenkoColor.secondary : SenkoColor.ink)
                            Text(entry.model.id).senkoType(.caption).monospaced().foregroundStyle(SenkoColor.secondary)
                            if entry.isCustom { Text("Custom").senkoType(.caption) }
                            modalityLabels(entry)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain).accessibilityIdentifier("provider.model." + entry.id)
                    Button {
                        if var current = store.entry(for: entry.id) { current.isHidden.toggle(); store.updateEntry(current) }
                    } label: { Image(systemName: entry.isHidden ? "eye.slash" : "eye").frame(width: 48, height: 48) }
                        .buttonStyle(.borderless).accessibilityLabel(entry.isHidden ? "Show model" : "Hide model").accessibilityIdentifier("provider.hide." + entry.id)
                    Button(role: .destructive) { deletion = .model(entry.id) } label: { Image(systemName: "trash").frame(width: 48, height: 48) }
                        .buttonStyle(.borderless).accessibilityLabel("Delete Model").accessibilityIdentifier("provider.remove." + entry.id)
                }.contextMenu {
                    Button { UIPasteboard.general.string = "entry:" + entry.compositeKey; SenkoToast.show(AppLocalized("Copied")) } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
            }
        } header: {
            HStack {
                Text("Models"); Spacer()
                Button(action: refreshModels) { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(activity.running.contains(.modelRefresh)).accessibilityIdentifier("provider.refresh")
                if activity.running.contains(.modelRefresh) { SenkoSpinner() }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let source = activity.source { Text(String(format: AppLocalized("Loaded from %@"), source)) }
                ForEach(Array(activity.warnings.enumerated()), id: \.offset) { Text($0.element) }
                if let error = activity.error {
                    let lines = error.components(separatedBy: .newlines)
                    Text((Array(lines.prefix(4)) + (lines.count > 4 ? ["…"] : [])).joined(separator: "\n")).foregroundStyle(SenkoColor.error)
                    Text("You can add a model ID manually.")
                }
            }
        }
    }
    private func modalityLabels(_ entry: ModelEntry) -> some View {
        let flags = entry.model.modalityOverride ?? entry.model.capabilities.supportedModalities
        let badges: [(ModelModality, String, String, Bool)] = [(.imageInput,"photo","Image input",false),(.pdfInput,"doc","PDF input",false),(.audioInput,"mic","Audio input",false),(.videoInput,"video","Video input",false),(.imageOutput,"photo.badge.plus","Image output",true),(.audioOutput,"speaker.wave.2","Audio output",true),(.videoOutput,"video.badge.plus","Video output",true)]
        return HStack {
            ForEach(badges.indices, id: \.self) { i in
                if flags.contains(badges[i].0) { Image(systemName: badges[i].1).foregroundStyle(badges[i].3 ? SenkoColor.ember : SenkoColor.secondary).accessibilityLabel(AppLocalized(String.LocalizationValue(stringLiteral: badges[i].2))) }
            }
        }.senkoType(.caption)
    }
    @ViewBuilder private func destination(_ target: Presentation) -> some View {
        switch target {
        case .choice:
            if let instance { NavigationStack { ProviderAddedModelsView(instance: instance, onDone: { presentation = nil }, justAdded: false).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { presentation = nil } } } } }
        case .custom: AddCustomModelSheet(instanceId: instanceId)
        case .model(let entry): ModelEntryDetailSheet(entry: entry)
        case .kimi: KimiDeviceLoginSheet(instanceId: instanceId) { _ in credentialRevision += 1 }
        case .token:
            NavigationStack {
                Form { SecureField("Bearer token", text: $tokenDraft).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("provider.token-draft") }
                    .senkoNavigationTitle(Text("Manual Token")).toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { presentation = nil } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button { ProviderKeychainHelper.saveOAuthString(ProviderDetailSetting.manualToken(tokenDraft), instanceId: instanceId, account: "manual-oauth-token"); credentialRevision += 1; presentation = nil } label: { Label("Save", systemImage: "checkmark") }.disabled(ProviderDetailSetting.manualToken(tokenDraft).isEmpty)
                        }
                    }
            }.presentationDetents([.medium])
        case .share(let url): ProviderShareSheet(url: url).presentationDetents([.medium])
        case .failure(let error): Text(error).textSelection(.enabled).padding().presentationDetents([.medium])
        }
    }
    private func saveAPIKey(_ value: String) {
        apiKey = value
        if let key = ProviderDetailSetting.optionalText(value) { ProviderKeychainHelper.saveAPIKey(key, instanceId: instanceId) }
        else { ProviderKeychainHelper.deleteAPIKey(instanceId: instanceId) }
    }
    private func loadDrafts() {
        guard !loaded, let instance else { return }
        label = instance.label; endpoint = instance.customBaseURL ?? ""; userAgent = instance.customUserAgent ?? ""
        apiKey = ProviderKeychainHelper.loadAPIKey(instanceId: instanceId) ?? ""
        loaded = true
    }
    private func commit(_ change: ProviderDetailSetting) { change.commit(id: instanceId, read: { store.instance(for: $0) }, write: { store.updateInstance($0) }) }
    private func binding<T>(_ current: T, _ event: @escaping (T) -> ProviderDetailSetting) -> Binding<T> { .init(get: { current }, set: { commit(event($0)) }) }
    private func refreshModels() {
        commit(.endpoint(endpoint))
        guard let instance else { return }
        activity.start(.modelRefresh) {
            let result = try await store.refreshModelsResult(for: instance)
            return .init(source: result?.source, warnings: result?.warnings ?? [])
        }
    }
    private func export() {
        guard let instance, let json = store.exportInstanceJSON(instanceId) else { return }
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            exportFolder = folder
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
            let name = String(instance.label.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "_" })
            let url = folder.appendingPathComponent((name.isEmpty ? "provider" : name) + ".json")
            try json.write(to: url, atomically: true, encoding: .utf8)
            presentation = .share(url)
        } catch { clearExport(); presentation = .failure(error.localizedDescription) }
    }
    private func clearExport() { if let exportFolder { try? FileManager.default.removeItem(at: exportFolder) }; exportFolder = nil }
    private func endpointPlaceholder(_ type: ProviderType) -> String {
        switch type {
        case .anthropic: "https://api.anthropic.com"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .openRouter: "https://openrouter.ai/api"
        case .xAI: "https://api.x.ai"
        case .kimiCode: "https://api.kimi.com/coding"
        default: "https://api.openai.com"
        }
    }
}

struct ProviderShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { .init(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}
