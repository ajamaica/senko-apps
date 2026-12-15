import SwiftUI

/// Settings for the voice panel, opened from its gear button.
struct VoiceSettingsSheet: View {
    @ObservedObject var viewModel: VoiceInputViewModel
    @ObservedObject var corrector: VoiceTranscriptCorrector
    /// Hosts that can't send a turn offer dictation only.
    let showsConversation: Bool
    let onCorrect: () -> Void

    @AppStorage("voice.conversational") private var conversational = true
    @ObservedObject private var consent = VoiceCorrectionCollectionConsent.shared
    @State private var askingConsent = false
    @Environment(\.dismiss) private var dismiss

    private var canCorrect: Bool { !viewModel.transcript.isEmpty && !viewModel.isEditingTranscript }

    var body: some View {
        NavigationStack {
            List {
                if showsConversation {
                    Section {
                        Toggle(isOn: $conversational) { icon("Conversation mode", "bubble.left.and.bubble.right") }
                    } footer: {
                        Text("Senko sends what you say when you stop talking, reads the reply aloud, then listens again.")
                    }
                }
                Section {
                    Picker(selection: $viewModel.language) {
                        ForEach(VoiceLanguages.options) { option in
                            Text(verbatim: option.label).tag(option.code)
                        }
                    } label: {
                        icon("Recognition language", "globe")
                    }
                    .pickerStyle(.navigationLink)
                }
                if canCorrect {
                    Section("Improve transcript") {
                        Button(action: correctTapped) {
                            HStack(spacing: 12) {
                                SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                                Text("Correct with Senko").foregroundStyle(SenkoColor.ink)
                                Spacer(minLength: 0)
                                if corrector.isRunning { SenkoSpinner() }
                            }
                        }
                        .disabled(corrector.isRunning)
                        .accessibilityLabel("Correct the transcript with AI")
                        .accessibilityIdentifier("chat.voice.correct")
                    }
                }
                Section("Advanced") {
                    NavigationLink {
                        UnifiedModelPicker(config: .voiceInput())
                    } label: {
                        icon("Recognition model", "cpu")
                    }
                }
            }
            .senkoSettingsPage()
            .navigationTitle("Voice settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { VoiceDoneLabel() }
                }
            }
            .alert("Keep transcript fixes on this device?", isPresented: $askingConsent) {
                Button("Turn on") {
                    consent.isEnabled = true
                    consent.hasPrompted = true
                    onCorrect()
                }
                Button("Not now", role: .cancel) {
                    consent.hasPrompted = true
                    onCorrect()
                }
            } message: {
                Text("Senko can remember your fixes to recognize your words better. Nothing is uploaded. Change this anytime in Settings › Permissions.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func correctTapped() {
        if consent.hasPrompted { onCorrect() } else { askingConsent = true }
    }

    private func icon(_ title: LocalizedStringKey, _ systemImage: String) -> some View {
        Label {
            Text(title).foregroundStyle(SenkoColor.ink)
        } icon: {
            Image(systemName: systemImage).senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember)
        }
    }
}
