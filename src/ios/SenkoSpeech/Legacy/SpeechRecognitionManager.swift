import Combine
import Foundation
import Speech

/// Compatibility state for composer callers. Capture belongs to VoiceInputViewModel.
@MainActor final class SpeechRecognitionManager: ObservableObject {
    static let shared = SpeechRecognitionManager()
    enum State: Equatable { case idle, recording }
    enum SpeechProvider: String, CaseIterable, Identifiable {
        case system = "iOS System"
        var id: String { rawValue }
        var icon: String { "apple.logo" }
    }
    private(set) var availableLocales: [Locale]
    @Published private(set) var state: State = .idle
    @Published var recognizedText: String = ""
    @Published private(set) var audioLevels: [Float] = Array(repeating: 0, count: 40)
    @Published var locale: Locale {
        didSet { UserDefaults.standard.set(locale.identifier, forKey: "SpeechRecognitionLocale") }
    }
    @Published var provider: SpeechProvider = .system
    @Published var showLanguagePicker: Bool = false
    private(set) var pendingRecordingRestart = false
    static let inputModePreferenceKey = "composerInputModePreference"
    private init() {
        let supported = SFSpeechRecognizer.supportedLocales()
        let preferences = Locale.preferredLanguages.map { Locale(identifier: $0).language.languageCode }
        func priority(_ locale: Locale) -> Int {
            preferences.firstIndex(of: locale.language.languageCode) ?? preferences.count
        }
        func name(_ locale: Locale) -> String { locale.localizedString(forIdentifier: locale.identifier)?.capitalized ?? locale.identifier }
        availableLocales = supported.sorted {
            if priority($0) != priority($1) { return priority($0) < priority($1) }
            return name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending
        }
        if let saved = UserDefaults.standard.string(forKey: "SpeechRecognitionLocale"), let match = availableLocales.first(where: { $0.identifier == saved }) {
            locale = match
        } else {
            locale = availableLocales.first { $0.language.languageCode == Locale.current.language.languageCode } ?? Locale(identifier: "en-US")
        }
    }
    static func saveInputModePreference(_ mode: String) {
        if UserDefaults.standard.string(forKey: inputModePreferenceKey) != mode { UserDefaults.standard.set(mode, forKey: inputModePreferenceKey) }
    }
    func displayName(for loc: Locale) -> String { loc.localizedString(forIdentifier: loc.identifier)?.capitalized ?? loc.identifier }
    func setLanguage(_ newLocale: Locale) { locale = newLocale }
    func stopRecording() {
        // This compatibility object has no recording entry point or audio-session ownership.
        guard state == .recording else { return }
        state = .idle
        pendingRecordingRestart = false
    }
}
