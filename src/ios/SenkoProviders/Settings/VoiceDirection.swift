import Foundation

/// Which half of a voice conversation a model or group serves.
///
/// The voice resolver and the voice pickers use it to tell dedicated voice
/// models (speech-to-text or text-to-speech only) from multimodal chat models.
/// Not to be confused with `ProviderGroupDefaults.VoiceDirection`.
enum VoiceDirection: Equatable, Sendable {
    case input
    case output

    private static let inputs: ModelModality = [.textInput, .imageInput, .pdfInput, .audioInput, .videoInput]
    private static let outputs: ModelModality = [.textOutput, .imageOutput, .audioOutput, .videoOutput]

    /// True for a dedicated voice model in this direction: speech-to-text
    /// takes audio and nothing else; text-to-speech produces only audio and
    /// does not listen.
    func isVoiceModel(_ model: LLMModel) -> Bool {
        let modalities = model.capabilities.supportedModalities
        switch self {
        case .input:
            return modalities.intersection(Self.inputs) == .audioInput
        case .output:
            return modalities.intersection(Self.outputs) == .audioOutput && !modalities.contains(.audioInput)
        }
    }

    /// Explains which models a voice picker offers for this direction.
    var filterNote: String {
        switch self {
        case .input: AppLocalized("Shows speech-to-text models and chat models that accept audio.")
        case .output: AppLocalized("Shows text-to-speech models and chat models that can speak.")
        }
    }
}
