import AVFoundation
import Combine
import Foundation

/// A value snapshot separates roster policy from Apple's installed-voice service.
struct SystemVoiceRecord: Sendable, Equatable {
    enum Quality: Int, Sendable { case premium, enhanced, standard }
    let identifier: String
    let name: String
    let language: String
    let quality: Quality
    let gender: String?
    let isNovelty: Bool

    init(identifier: String, name: String, language: String, quality: Quality = .standard,
         gender: String? = nil, isNovelty: Bool = false) {
        self.identifier = identifier
        self.name = name
        self.language = language
        self.quality = quality
        self.gender = gender
        self.isNovelty = isNovelty
    }

    init(_ voice: AVSpeechSynthesisVoice) {
        identifier = voice.identifier
        name = voice.name
        language = voice.language
        switch voice.quality {
        case .premium: quality = .premium
        case .enhanced: quality = .enhanced
        default: quality = .standard
        }
        if #available(iOS 17.0, macOS 14.0, *) {
            isNovelty = voice.voiceTraits.contains(.isNoveltyVoice)
            switch voice.gender {
            case .male: gender = AppLocalized("Male voice")
            case .female: gender = AppLocalized("Female voice")
            default: gender = nil
            }
        } else {
            isNovelty = voice.identifier.hasPrefix("com.apple.speech.synthesis.voice.")
            gender = nil
        }
    }
}

enum SystemVoiceCatalogRules {
    static func languageCode(_ language: String) -> String {
        language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
    }

    static func allowedLanguages(preferred: [String]) -> Set<String> {
        let ui: Set<String> = ["de", "en", "es", "fil", "fr", "id", "ja", "ko", "ms", "pl", "pt", "ro", "ru", "th", "tr", "zh"]
        return ui.union(preferred.map(languageCode))
    }

    static func select(_ voices: [SystemVoiceRecord], allowed: Set<String>) -> [SystemVoiceRecord] {
        voices.filter { !$0.isNovelty && !$0.identifier.lowercased().contains("eloquence") && allowed.contains(languageCode($0.language)) }
            .sorted { left, right in
                if left.quality != right.quality { return left.quality.rawValue < right.quality.rawValue }
                if left.language != right.language { return left.language < right.language }
                return left.name < right.name
            }
    }

    static func label(_ voice: SystemVoiceRecord, locale: Locale = .current) -> String {
        let language = (locale.localizedString(forLanguageCode: languageCode(voice.language)) ?? voice.language).capitalized
        let detail = [language, voice.gender].compactMap { $0 }.joined(separator: ", ")
        let stars = voice.quality == .premium ? " ★★★" : (voice.quality == .enhanced ? " ★★" : "")
        return "\(voice.name) (\(detail))\(stars)"
    }
}

@MainActor
enum SystemVoiceCatalog {
    static func allowedLanguageCodes() -> Set<String> {
        SystemVoiceCatalogRules.allowedLanguages(preferred: Locale.preferredLanguages)
    }

    static func filteredAndSortedVoices() -> [AVSpeechSynthesisVoice] {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let selected = SystemVoiceCatalogRules.select(voices.map(SystemVoiceRecord.init), allowed: allowedLanguageCodes())
        let lookup = Dictionary(voices.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        return selected.compactMap { lookup[$0.identifier] }
    }

    static func displayName(for voice: AVSpeechSynthesisVoice) -> String {
        SystemVoiceCatalogRules.label(SystemVoiceRecord(voice))
    }

    static func ttsModels() -> [LLMModel] {
        filteredAndSortedVoices().map { voice in
            LLMModel(id: voice.identifier, displayName: displayName(for: voice), provider: SystemVoiceProvider.builtinProviderId,
                     modalityOverride: .audioOutput)
        }
    }

    static func entry(forCompositeId id: String) -> ModelEntry? {
        let provider = SystemVoiceProvider.builtinProviderId
        guard id == provider || id.hasPrefix(provider + "/") else { return nil }
        let suffix = id == provider ? "" : String(id.dropFirst(provider.count + 1))
        let modelID: String
        let label: String
        let modality: ModelModality
        if suffix.contains(".") {
            modelID = suffix
            modality = .audioOutput
            if let installed = AVSpeechSynthesisVoice(identifier: suffix) {
                label = displayName(for: installed)
            } else {
                let parts = suffix.split(separator: ".")
                let name = parts.last.map(String.init) ?? suffix
                let language = parts.dropLast().last.map(String.init) ?? ""
                let identity = language.isEmpty ? name : "\(name) (\(language))"
                label = "\(identity) · \(AppLocalized("not installed"))"
            }
        } else {
            switch suffix {
            case "system-tts", "output":
                modelID = "system-tts"; label = AppLocalized("System Voice (Auto)"); modality = .audioOutput
            case "system-asr-online":
                modelID = suffix; label = AppLocalized("System Recognition (Online)"); modality = .audioInput
            case "system-asr-offline":
                modelID = suffix; label = AppLocalized("System Recognition (Offline)"); modality = .audioInput
            default:
                modelID = "system-asr"; label = AppLocalized("System Speech Recognition"); modality = .audioInput
            }
        }
        return ModelEntry(providerInstanceId: provider,
                          model: LLMModel(id: modelID, displayName: label, provider: provider, modalityOverride: modality), isHidden: true)
    }

    static func startObservingVoiceChanges() { SystemVoiceRoster.shared.startObserving() }
}

@MainActor
final class SystemVoiceRoster: ObservableObject {
    static let shared = SystemVoiceRoster()
    @Published var revision = 0
    private var observer: NSObjectProtocol?
    private init() {}

    func startObserving() {
        guard observer == nil else { return }
        if #available(iOS 17.0, macOS 14.0, *) {
            observer = NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.revision += 1 }
            }
        }
    }
}

enum SystemVoicePreferences {
    private static func read(_ key: String) -> Float {
        (UserDefaults.standard.object(forKey: key) as? NSNumber)?.floatValue ?? 1
    }
    static var pitch: Float {
        get { read("speechPitch") }
        set { UserDefaults.standard.set(newValue, forKey: "speechPitch") }
    }
    static var volume: Float {
        get { read("speechVolume") }
        set { UserDefaults.standard.set(newValue, forKey: "speechVolume") }
    }
}
