import Foundation
import Speech

/// The locales the system recognizer offers, and the app's choice among them.
enum VoiceLanguages {
    struct Option: Identifiable, Hashable, Sendable {
        let code: String
        let label: String
        let shortLabel: String
        var id: String { code }
    }

    private static let lastUsedKey = "voice.recognition.lastLanguage"
    private static let fallback = "en-US"
    private static let supported = SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted()

    static var lastUsed: String {
        get {
            let saved = UserDefaults.standard.string(forKey: lastUsedKey) ?? ""
            return supported.contains(saved) ? saved : systemDefault
        }
        set { UserDefaults.standard.set(newValue, forKey: lastUsedKey) }
    }

    static var systemDefault: String {
        if let match = Locale.preferredLanguages.lazy.compactMap({ bestSupportedMatch(for: $0, in: supported) }).first {
            return match
        }
        if supported.contains(fallback) { return fallback }
        return supported.first ?? fallback
    }

    /// The device's preferred languages first, then every other locale by id.
    static var options: [Option] {
        var seen = Set<String>()
        let preferred = Locale.preferredLanguages.compactMap { bestSupportedMatch(for: $0, in: supported) }
        let codes = (preferred + supported).filter { seen.insert($0).inserted }
        return (codes.isEmpty ? [fallback] : codes).map(option(for:))
    }

    static func option(for code: String) -> Option {
        Option(code: code, label: label(for: code), shortLabel: shortLabel(for: code))
    }

    /// Exact, then language and region, then the language's likely region, then any locale of the language.
    static func bestSupportedMatch(for requested: String, in supported: [String]) -> String? {
        let parts = requested.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let language = parts.first?.lowercased() else { return nil }
        func find(_ wanted: String) -> String? {
            supported.first { $0.compare(wanted, options: .caseInsensitive) == .orderedSame }
        }
        if let exact = find(requested) { return exact }
        if let region = parts.dropFirst().last(where: isRegion), let match = find(language + "-" + region) {
            return match
        }
        let likely = Locale.Language(identifier: language).maximalIdentifier
            .split(separator: "-").map(String.init).dropFirst().last(where: isRegion)
        if let likely, let match = find(language + "-" + likely) { return match }
        return supported.sorted().first {
            let code = $0.lowercased()
            return code == language || code.hasPrefix(language + "-")
        }
    }

    private static func isRegion(_ part: String) -> Bool {
        part.count == 2 && part.allSatisfy(\.isLetter)
    }

    private static func label(for code: String) -> String {
        if let name = Locale.current.localizedString(forIdentifier: code) { return name }
        let language = String(code.prefix { $0 != "-" && $0 != "_" })
        return Locale.current.localizedString(forLanguageCode: language) ?? code
    }

    private static func shortLabel(for code: String) -> String {
        switch code.prefix(2).lowercased() {
        case "zh": "中"
        case "ja": "日"
        case "ko": "한"
        case let language: language.uppercased()
        }
    }
}
