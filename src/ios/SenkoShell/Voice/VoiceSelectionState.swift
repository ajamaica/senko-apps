import Combine

@MainActor
final class VoiceSelectionStore: ObservableObject {
    static let shared = VoiceSelectionStore()

    @Published var inputEntryId: String? = nil
    @Published var outputEntryId: String? = nil

    private init() {}
}

@MainActor
final class VoiceModePreference: ObservableObject {
    static let shared = VoiceModePreference()

    @Published var isVoiceActive = false
    @Published var enteredFromText = false
    @Published var isCapturing = false

    private init() {}
}
