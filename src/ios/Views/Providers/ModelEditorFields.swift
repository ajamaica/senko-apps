import SwiftUI

/// Native controls over one draft; saving and persistence belong to the owner.
struct ModelEditorFields: View {
    let custom: Bool
    let providerName: String
    let contextPlaceholder: String
    let baseThinking: Bool?
    let baseTokenLimit: Int?
    let exceedsLimit: Bool
    @Binding var draft: ModelEditorPolicy.Draft
    @State private var confirmThinking = false

    private let inputs: [(LocalizedStringKey, Int)] = [("Image input", 0), ("PDF input", 1), ("Audio input", 2), ("Video input", 3)]
    private let outputs: [(LocalizedStringKey, Int)] = [("Image output", 4), ("Audio output", 5)]

    var body: some View {
        Section("Identity") {
            fieldRow("Model ID") {
                if custom {
                    TextField("model-id", text: $draft.modelId, axis: .vertical)
                        .senkoType(.headline, plain: true).monospaced()
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Model ID")
                        .accessibilityIdentifier("model-editor.id")
                } else {
                    Text(draft.modelId).senkoType(.headline, plain: true).monospaced().textSelection(.enabled)
                }
            }
            fieldRow("Display Name") {
                TextField("Display name", text: $draft.displayName)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Display Name")
                    .accessibilityIdentifier("model-editor.name")
            }
            LabeledContent("Provider", value: providerName)
            if custom { LabeledContent("Type") { Text("Custom").senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.warning) } }
        }
        Section {
            numberField("Context Window", placeholder: contextPlaceholder, value: $draft.contextWindowText, id: "context")
            VStack(alignment: .leading, spacing: 4) {
                numberField("Max Output Tokens", placeholder: baseTokenLimit.map(String.init) ?? AppLocalized("Default"), value: $draft.maxTokensText, id: "tokens")
                if exceedsLimit, let limit = baseTokenLimit {
                    Label(String(localized: "Above the provider's reported limit of \(limit) — the API may reject requests."), systemImage: "exclamationmark.triangle.fill")
                        .senkoType(.caption).foregroundStyle(SenkoColor.warning)
                        .accessibilityIdentifier("model-editor.limit-warning")
                }
            }
            if custom {
                Toggle(AppLocalized("Thinking"), isOn: $draft.thinking).accessibilityIdentifier("model-editor.thinking")
            } else {
                LabeledContent(AppLocalized("Thinking")) {
                    if draft.thinking {
                        Label(AppLocalized("Supported"), systemImage: "checkmark.circle.fill").foregroundStyle(SenkoColor.success)
                            .accessibilityIdentifier("model-editor.thinking-supported")
                    } else if baseThinking == false {
                        Text(AppLocalized("Not Supported")).foregroundStyle(SenkoColor.secondary)
                    } else {
                        HStack(spacing: SenkoSpace.s8) {
                            Text(AppLocalized("Unknown")).foregroundStyle(SenkoColor.secondary)
                            Button { confirmThinking = true } label: { Label(AppLocalized("Force Enable"), systemImage: "brain") }
                                .buttonStyle(.senko(.secondary, size: .compact))
                                .accessibilityIdentifier("model-editor.force-thinking")
                                .alert(AppLocalized("Force Enable Thinking"), isPresented: $confirmThinking) {
                                    Button(AppLocalized("Enable"), role: .destructive) { draft.thinking = true }
                                        .accessibilityIdentifier("model-editor.confirm-thinking")
                                    Button(AppLocalized("Cancel"), role: .cancel) {}
                                } message: {
                                    Text(AppLocalized("The provider hasn't said whether this model supports thinking. Turning it on anyway may make requests fail. If that happens, turn it off again or retry."))
                                }
                        }
                    }
                }
            }
        } header: { Text(AppLocalized("Capabilities")) }
        footer: {
            Text(AppLocalized(custom
                ? "Context window and max output tokens in tokens. Leave empty for default."
                : "Leave Context Window empty to use auto-detected value. Leave Max Output Tokens empty to follow the provider default."))
        }
        Section {
            Toggle("Hidden", isOn: $draft.hidden).accessibilityIdentifier("model-editor.hidden")
        } footer: { Text("Hidden models won't appear in the model picker.") }
        Section {
            modalityRows(inputs)
        } header: { Text("Input Modality") }
        footer: { Text("Text input is always enabled. Configure which additional input modalities this model supports.") }
        Section {
            modalityRows(outputs)
        } header: { Text("Output Modality") }
        footer: { Text("Enable for models that generate images (e.g. gpt-image-1, dall-e-3, flux) or audio (e.g. TTS models). Text output is always enabled.") }
    }

    private func numberField(_ title: String, placeholder: String, value: Binding<String>, id: String) -> some View {
        fieldRow(LocalizedStringKey(title)) {
            TextField(placeholder, text: value).keyboardType(.numberPad).keepsLeftToRight()
                .multilineTextAlignment(.trailing).frame(maxWidth: 120)
                .accessibilityLabel(AppLocalized(String.LocalizationValue(stringLiteral: title)))
                .accessibilityIdentifier("model-editor.\(id)")
        }
    }

    private func fieldRow<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).foregroundStyle(SenkoColor.secondary)
            Spacer(minLength: 12)
            content()
        }
        .accessibilityElement(children: .contain)
    }

    private func modalityRows(_ fields: [(LocalizedStringKey, Int)]) -> some View {
        ForEach(fields, id: \.1) { title, index in
            Toggle(title, isOn: $draft.modalities[index]).accessibilityIdentifier("model-editor.modality.\(index)")
        }
    }
}
