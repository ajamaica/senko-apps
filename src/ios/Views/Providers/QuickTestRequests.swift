import Foundation
import AVFoundation

@MainActor extension TestSession {
    convenience init(entry: ModelEntry) {
        let flags = entry.model.modalityOverride ?? entry.model.capabilities.supportedModalities
        let kinds = ModelProbeKind.plan(image: flags.contains(.imageOutput), speech: flags.contains(.audioOutput),
                                       transcription: flags.contains(.audioInput), text: flags.contains(.textOutput))
        self.init(kinds: kinds) { try await Self.performTestStatic($0, entry: entry) }
    }

    static func performTestStatic(_ kind: ModelProbeKind, entry: ModelEntry,
                                  clip: @MainActor () async throws -> Data = { try await QuickTestAudioClip.render(ProbeRequestText.transcription) }) async throws -> TestRun.State {
        try Task.checkCancellation()
        switch kind {
        case .text, .imageGen:
            let provider = try await LLMProviderFactory.makeProvider(for: entry)
            if kind == .text {
                let reply = try await provider.sendMessage(messages: [.init(role: .user, content: ProbeRequestText.greeting)],
                    systemPrompt: nil, maxTokens: 128, temperature: nil)
                return .text(ProbeRequestText.nonempty(reply.text, placeholder: "(empty reply)"))
            }
            guard let images = provider as? OpenAIProvider else {
                throw ProbeRequestError("This model's provider doesn't support image generation via Quick Test.")
            }
            let reply = try await images.generateImage(prompt: ProbeRequestText.picture, n: 1, size: "1024x1024", quality: nil)
            guard let image = reply.mediaAttachments.first(where: { $0.type == .image }) else { throw ProbeRequestError("No image was returned.") }
            return .image(image.data)
        case .speechOut:
            let data: Data
            if VoiceProviderResolver.isSystemEntry(entry.providerInstanceId) {
                let id = VoiceProviderResolver.selectedSystemVoiceId(entry.id) ?? entry.model.id
                let language = AVSpeechSynthesisVoice(identifier: id)?.language
                data = try await SystemVoiceProvider.shared.synthesize(.init(input: SystemVoiceProvider.sampleText(forLanguage: language),
                    model: id, voice: id, speed: nil, responseFormat: .wav))
            } else {
                guard let instance = ProviderConfigStore.shared.instance(for: entry.providerInstanceId),
                      let voice = VoiceProviderFactory.make(for: instance), voice.supportsVoiceOutput else {
                    throw ProbeRequestError("This model can't be used for speech output.")
                }
                try await AIDataSharingConsent.require(forVoice: voice)
                data = try await voice.synthesize(.init(input: ProbeRequestText.speech, model: entry.model.id,
                                                       voice: entry.model.id, speed: nil, responseFormat: .mp3))
            }
            guard !data.isEmpty else { throw ProbeRequestError("No audio was returned.") }
            return .audio(data)
        case .transcription:
            guard let instance = ProviderConfigStore.shared.instance(for: entry.providerInstanceId),
                  let voice = VoiceProviderFactory.make(for: instance), voice.supportsVoiceInput else {
                throw ProbeRequestError("This model can't be used for transcription.")
            }
            let audio = try await clip()
            try Task.checkCancellation()
            try await AIDataSharingConsent.require(forVoice: voice)
            let reply = try await voice.transcribe(.init(audioData: audio, model: entry.model.id, language: "en",
                responseFormat: .json, prompt: nil, resolvedModel: entry.model))
            return .transcript(spoken: ProbeRequestText.transcription,
                               heard: ProbeRequestText.nonempty(reply.text, placeholder: "(empty transcription)"))
        }
    }
}

enum ProbeRequestText {
    static let greeting = "Hi! I'm setting you up in Senko. Say hello back in one short, friendly sentence."
    static let picture = "A friendly cute mascot logo for an app called Senko, minimalist, centered, soft colors"
    static let speech = "Hi! This is Senko testing text to speech."
    static let transcription = "Hello from Senko, testing speech to text."
    static func nonempty(_ text: String, placeholder: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AppLocalized(String.LocalizationValue(stringLiteral: placeholder)) : trimmed
    }
}
struct ProbeRequestError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { AppLocalized(String.LocalizationValue(stringLiteral: message)) }
}
