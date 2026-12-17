import SwiftUI

@MainActor struct ThinkingRuleEditorView: View {
    let instanceId: String
    let isNew: Bool
    let onSave: (ThinkingRuleDraft) async -> Bool
    let onDismiss: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ThinkingRuleDraft
    @StateObject private var submission: ThinkingRuleEditorSubmission

    init(instanceId: String, existing: ThinkingRule?, createsNew: Bool = false,
         submission: ThinkingRuleEditorSubmission? = nil,
         onSave: @escaping (ThinkingRuleDraft) async -> Bool, onDismiss: (() -> Void)? = nil) {
        self.instanceId = instanceId
        self.isNew = createsNew || existing == nil
        self.onSave = onSave
        self.onDismiss = onDismiss
        _draft = State(initialValue: ThinkingRuleDraft(existing: existing, createsNew: createsNew))
        _submission = StateObject(wrappedValue: submission ?? ThinkingRuleEditorSubmission())
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $draft.label).autocorrectionDisabled().accessibilityIdentifier("thinking.name")
                }
                Section {
                    Toggle("All models", isOn: $draft.allModels).accessibilityIdentifier("thinking.all-models")
                    if !draft.allModels { TextField("Model pattern", text: $draft.pattern).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("thinking.pattern") }
                } footer: {
                    if !draft.allModels { Text("Use * for any characters. Matching ignores case and treats dots and hyphens alike.") }
                }
                Section("Format") {
                    Picker("Format", selection: Binding(get: { draft.choice }, set: { if let choice = $0 { draft.replaceFormat(choice) } })) {
                        if draft.choice == nil { Text("Default").tag(ThinkingFormatChoice?.none) }
                        ForEach(ThinkingFormatChoice.allCases) { Text($0.title).tag(Optional($0)) }
                    }.accessibilityIdentifier("thinking.format")
                    if let choice = draft.choice {
                        DisclosureGroup("About this format") { Text(choice.explanation).foregroundStyle(SenkoColor.secondary) }
                        if [.booleanToggle, .extraBodyToggle, .customPath].contains(choice) {
                            TextField("Field path", text: $draft.path).keepsLeftToRight().textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("thinking.path")
                        }
                        if choice == .customPath {
                            TextField("High value", text: $draft.highValue).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("thinking.high-value")
                        }
                        if [.reasoningEffort, .reasoningEffortNested, .customPath].contains(choice) {
                            Toggle("Send off value", isOn: $draft.sendOffValue).accessibilityIdentifier("thinking.send-off")
                            if draft.sendOffValue { TextField("Off value", text: $draft.offValue).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("thinking.off-value") }
                        }
                    }
                }
                Section("Request preview") { Text(preview).senkoType(.caption).monospaced().textSelection(.enabled).accessibilityIdentifier("thinking.preview") }
            }
            .disabled(submission.isSaving)
            .senkoSettingsPage()
            .senkoNavigationTitle(Text(isNew ? AppLocalized("Add Rule") : AppLocalized("Edit Rule")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close).disabled(!submission.canDismiss) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) { if submission.isSaving { SenkoSpinner() } else { Text("Save") } }
                        .disabled(!draft.isValid || !submission.canDismiss).accessibilityIdentifier("thinking.save")
                }
            }
        }
        .interactiveDismissDisabled(!submission.canDismiss)
        .alert("Could not save changes", isPresented: $submission.showError) {
            Button("OK", role: .cancel) {}
        } message: { Text("Your edits are still here. Try saving again.") }
        .onAppear { submission.saveAction = save }
        .onDisappear { submission.saveAction = nil }
    }
    private var preview: String {
        var rule = draft.saveValue
        rule.scope = .allModels
        let context = ThinkingResolveContext(modelId: "example-model", supportsReasoning: true, level: .high,
            maxTokens: 8192, isOpenRouter: false, usesUnifiedReasoningEffort: false, isMistral: false,
            offEffort: draft.sendOffValue ? draft.offValue : nil, userRules: [rule])
        var body: [String: Any] = [:]
        ThinkingRuleResolver.apply(to: &body, ctx: context)
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
    private func close() {
        guard submission.canDismiss else { return }
        submission.phase = .closed
        finishDismissal()
    }
    private func save() {
        guard draft.isValid, submission.canDismiss else { return }
        let value = draft
        submission.phase = .saving
        Task { @MainActor in
            if await onSave(value) {
                submission.phase = .closed
                finishDismissal()
            } else { submission.phase = .failed }
        }
    }
    private func finishDismissal() { if let onDismiss { onDismiss() } else { dismiss() } }
}
