import SwiftUI

@MainActor struct AddCustomModelSheet: View {
    let instanceId: String
    @ObservedObject private var store = ProviderConfigStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var modelId = ""
    @State private var displayName = ""
    @State private var contextText = ""
    @State private var thinking = false
    @State private var imageInput = false
    @State private var pdfInput = false
    @State private var audioInput = false
    @State private var videoInput = false
    @State private var imageOutput = false
    @State private var audioOutput = false
    @State private var duplicateMessage: String?

    // Horizontal whitespace only (every Unicode space separator), never line breaks.
    private static let blanks = CharacterSet.whitespaces
    private var instance: ProviderInstance? { store.instance(for: instanceId) }
    private var trimmedId: String { modelId.trimmingCharacters(in: Self.blanks) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Identity") {
                    TextField("Model ID", text: $modelId)
                        .senkoType(.headline, plain: true).monospaced()
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: modelId) { duplicateMessage = nil }
                    TextField("Display name", text: $displayName)
                        .autocorrectionDisabled()
                }
                Section("Capabilities") {
                    TextField("Context Window", text: $contextText)
                        .keyboardType(.numberPad)
                        .keepsLeftToRight()
                    Toggle("Thinking", isOn: $thinking)
                    Toggle("Image input", isOn: $imageInput)
                    Toggle("PDF input", isOn: $pdfInput)
                    Toggle("Audio input", isOn: $audioInput)
                    Toggle("Video input", isOn: $videoInput)
                    Toggle("Image output", isOn: $imageOutput)
                    Toggle("Audio output", isOn: $audioOutput)
                }
                if let duplicateMessage {
                    Text(duplicateMessage).foregroundStyle(SenkoColor.error)
                }
            }
            .senkoSettingsPage()
            .senkoNavigationTitle(Text("Add custom model"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: add) { Label("Add", systemImage: "plus") }
                        .disabled(trimmedId.isEmpty)
                }
            }
            .onAppear {
                guard let modality = instance?.providerType.defaultModality else { return }
                imageInput = modality.contains(.imageInput)
                audioInput = modality.contains(.audioInput)
                videoInput = modality.contains(.videoInput)
                imageOutput = modality.contains(.imageOutput)
                audioOutput = modality.contains(.audioOutput)
            }
        }
    }

    private func add() {
        guard let instance else { return }
        let id = trimmedId
        guard !id.isEmpty else { return }
        var modality: ModelModality = [.textInput, .textOutput]
        let switches: [(Bool, ModelModality)] = [
            (imageInput, .imageInput), (pdfInput, .pdfInput), (audioInput, .audioInput),
            (videoInput, .videoInput), (imageOutput, .imageOutput), (audioOutput, .audioOutput),
        ]
        for (isOn, kind) in switches where isOn { modality.insert(kind) }
        let label = instance.label.trimmingCharacters(in: Self.blanks)
        let provider = label.isEmpty ? instance.providerType.displayName : label
        // The display name is kept as typed; only a blank one falls back to the id.
        let name = displayName.trimmingCharacters(in: Self.blanks).isEmpty ? id : displayName
        let context = Int(contextText.trimmingCharacters(in: Self.blanks))
        let model = LLMModel(id: id, displayName: name, provider: provider, modalityOverride: modality,
                             contextWindow: context, supportsReasoning: thinking)
        if store.addEntry(ModelEntry(providerInstanceId: instanceId, model: model, isCustom: true)) {
            dismiss()
        } else {
            duplicateMessage = String(format: AppLocalized("Model already exists: %@"), id)
        }
    }
}
