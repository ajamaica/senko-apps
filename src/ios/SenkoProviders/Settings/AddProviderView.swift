import SwiftUI

@MainActor struct AddProviderView: View {
    @StateObject private var session: ProviderSetupSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealKey = false
    @State private var confirmingExit = false
    @State private var showVoice = false
    @State private var showOptions = false
    @State private var showManual = false

    init(connectOpenAI: Bool = false, services: ProviderSetupSession.Services? = nil) {
        _session = StateObject(wrappedValue: ProviderSetupSession(connectOpenAI: connectOpenAI, services: services ?? .live))
    }
    var body: some View {
        Group {
            if let added = session.added {
                ProviderAddedModelsView(instance: added, onDone: { dismiss() })
            } else {
                Form {
                    switch session.draft.stage {
                    case .service: services
                    case .method: methods
                    case .account: account
                    }
                    if let error = session.error { Text(error).foregroundStyle(SenkoColor.error).textSelection(.enabled) }
                }.senkoSettingsPage()
            }
        }
        .senkoNavigationTitle(Text(session.added != nil ? AppLocalized("Choose model") : session.draft.stage == .service ? AppLocalized("Add provider") : session.draft.type?.displayName ?? AppLocalized("Add provider")))
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if session.added != nil { Button("Done") { dismiss() } }
                else if session.draft.stage != .service {
                    Button { session.back() } label: { Label("Back", systemImage: "chevron.backward") }.accessibilityIdentifier("setup.back")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if session.added == nil { Button("Cancel", action: exit).accessibilityIdentifier("setup.cancel") }
            }
        }
        .interactiveDismissDisabled(session.dirty && session.added == nil)
        .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: session.draft.stage)
        .confirmationDialog("Keep or discard these provider edits?", isPresented: $confirmingExit, titleVisibility: .visible) {
            if session.canSave { Button("Save & Exit") { session.save() } }
            Button("Discard Changes", role: .destructive) { session.abandon(); dismiss() }
            Button("Keep Editing", role: .cancel) { }
        }
        .sheet(item: $session.deviceLogin, onDismiss: {
            if session.authenticatedAt == nil { session.abandon() }
        }) { login in
            KimiDeviceLoginSheet(instanceId: login.id) { session.deviceCompleted(id: login.id, success: $0) }
        }
    }
    private var services: some View {
        Group {
            Section {
                ForEach(ProviderType.allCases.filter { ![.openAIResponses, .antigravity, .unsupported].contains($0) }) { type in
                    Button { session.choose(type) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(type.displayName, systemImage: type == .apple ? "apple.logo" : "network")
                            Text(serviceSummary(type)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        }.frame(minHeight: 48)
                    }.accessibilityIdentifier("setup.provider." + type.rawValue)
                        .accessibilityElement(children: .combine)
                }
            }
            Section {
                Button { showVoice.toggle() } label: {
                    disclosureLabel("Voice services", symbol: "waveform", expanded: showVoice)
                }.accessibilityIdentifier("setup.voice-services")
                if showVoice {
                    ForEach(VoiceProviderTemplate.all) { template in
                        Button {
                            session.draft.selectVoice(type: template.providerType, name: template.name, endpoint: template.baseURL, appendVersion: template.appendV1)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(template.name, systemImage: template.symbol)
                                Text(template.capability).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                                if let note = template.note { Text(note).senkoType(.caption).foregroundStyle(SenkoColor.secondary) }
                            }.frame(minHeight: 48)
                        }.accessibilityIdentifier("setup.voice." + template.id)
                    }
                }
            }
        }
    }
    private var methods: some View {
        Section {
            if let type = session.draft.type {
                ForEach(ProviderSetupDraft.methods(type), id: \.rawValue) { method in
                    Button { session.draft.credential = method } label: {
                        Label(method == .apiKey ? "Use an API key" : "Sign in", systemImage: method == .apiKey ? "key" : "person.crop.circle")
                            .frame(minHeight: 48)
                    }.accessibilityIdentifier("setup.method." + method.rawValue)
                }
            }
        }
    }
    @ViewBuilder private var account: some View {
        if session.draft.type == .apple { AppleProviderSetupView(onAdded: session.acceptApple) }
        else {
            Section {
                TextField("Name", text: Binding(get: { session.draft.name }, set: { session.draft.editName($0) })).autocorrectionDisabled().accessibilityIdentifier("setup.name")
            }
            if session.draft.credential == .apiKey {
                Section {
                    HStack {
                        Group {
                            if revealKey { TextField("API Key", text: $session.draft.key) }
                            else { SecureField("API Key", text: $session.draft.key) }
                        }.textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("setup.key")
                        Button { revealKey.toggle() } label: { Image(systemName: revealKey ? "eye.slash" : "eye").frame(width: 48, height: 48) }
                            .buttonStyle(.borderless).accessibilityLabel(revealKey ? "Hide API key" : "Show API key")
                    }
                    Button { showOptions.toggle() } label: {
                        disclosureLabel("Connection options", symbol: "slider.horizontal.3", expanded: showOptions)
                    }.accessibilityIdentifier("setup.options")
                    if showOptions { endpoint(manual: false) }
                    save
                }
            } else {
                Section {
                    if let date = session.authenticatedAt {
                        Label("Authenticated", systemImage: "checkmark.circle")
                        if let token = session.maskedToken { Text(token).senkoType(.caption).textSelection(.enabled) }
                        Text(date, format: .dateTime).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        save
                    } else {
                        Button(action: session.signIn) {
                            HStack { Label("Sign in", systemImage: "person.crop.circle"); if session.busy { Spacer(); SenkoSpinner() } }.frame(minHeight: 48)
                        }.disabled(session.busy).accessibilityIdentifier("setup.sign-in")
                        if session.draft.type != .antigravity {
                            Button { showManual.toggle() } label: {
                                disclosureLabel("Use a token instead", symbol: "key", expanded: showManual)
                            }.accessibilityIdentifier("setup.manual")
                            if showManual {
                                endpoint(manual: true)
                                SecureField("Bearer token", text: $session.draft.bearer).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("setup.bearer")
                                save
                            }
                        }
                    }
                }
            }
        }
    }
    private func disclosureLabel(_ title: LocalizedStringKey, symbol: String, expanded: Bool) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            disclosureChevron(expanded: expanded).senkoType(.caption).accessibilityHidden(true)
        }.frame(minHeight: 48)
    }
    @ViewBuilder private func endpoint(manual: Bool) -> some View {
        TextField(endpointPlaceholder, text: $session.draft.endpoint).keyboardType(.URL).keepsLeftToRight().textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("setup.endpoint")
        if !manual {
            if !session.draft.voice && session.draft.type != .gemini {
                Toggle("Auto Append \"/v1\"", isOn: $session.draft.appendVersion).accessibilityIdentifier("setup.append-v1")
            }
            if !session.draft.voice && [.openAI, .openAIResponses].contains(session.draft.type) {
                Picker("API Format", selection: $session.draft.responses) {
                    Text("Chat Completions").tag(false)
                    Text("Responses API").tag(true)
                }.accessibilityIdentifier("setup.responses")
            }
        }
    }
    private var save: some View {
        Button(action: session.save) { Label("Save", systemImage: "checkmark").frame(minHeight: 48) }
            .disabled(!session.canSave).accessibilityIdentifier("setup.save")
    }
    private func exit() {
        if session.dirty { confirmingExit = true }
        else { session.abandon(); dismiss() }
    }
    private var endpointPlaceholder: String {
        switch session.draft.type {
        case .anthropic: "https://api.anthropic.com"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .openRouter: "https://openrouter.ai/api"
        case .xAI: "https://api.x.ai"
        case .kimiCode: "https://api.kimi.com/coding"
        default: "https://api.openai.com"
        }
    }
    private func serviceSummary(_ type: ProviderType) -> LocalizedStringKey {
        switch type {
        case .openAI: "OpenAI and compatible services"
        case .anthropic: "Anthropic and compatible services"
        case .apple: "On-device intelligence"
        default: "Connect your account"
        }
    }
}
