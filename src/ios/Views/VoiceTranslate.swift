import Foundation
import NaturalLanguage
import SwiftUI
import Translation

// MARK: - Turns

/// One exchange in a voice conversation. In Translate, side 0 is the first
/// language (right bubble) and side 1 the second (left bubble). In Talk to
/// Senko, side 0 is the person and side 1 is Senko.
struct VoiceTurn: Identifiable, Equatable {
    enum State: Equatable { case translating, done, failed }

    let id: UUID
    var side: Int
    var sourceLanguage: String
    var targetLanguage: String
    var sourceText: String
    var translatedText: String?
    var state: State
    var usedFallback: Bool

    init(id: UUID = UUID(), side: Int, sourceLanguage: String, targetLanguage: String, sourceText: String,
         translatedText: String? = nil, state: State = .translating, usedFallback: Bool = false) {
        self.id = id
        self.side = side
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.state = state
        self.usedFallback = usedFallback
    }

    /// Plain-text transcript for Copy and Share: "Language: original → translation" per turn.
    static func export(_ turns: [VoiceTurn], label: (String) -> String = VoiceLanguageNames.name) -> String {
        turns.map { turn in
            var line = label(turn.sourceLanguage) + ": " + turn.sourceText
            if let translated = turn.translatedText?.trimmingCharacters(in: .whitespacesAndNewlines), !translated.isEmpty {
                line += "\n" + label(turn.targetLanguage) + ": " + translated
            }
            return line
        }.joined(separator: "\n\n")
    }
}

// MARK: - Direction

/// Decides which side actually spoke. Speech is captured in the selected side's
/// language, but people don't always wait their turn; when the text is clearly
/// in the other language, the turn belongs to the other side.
enum VoiceTurnDirection {
    static let flipConfidence = 0.8

    static func resolve(selected: Int, first: String, second: String, hypotheses: [String: Double]) -> Int {
        let firstKey = nlKey(for: first), secondKey = nlKey(for: second)
        guard firstKey != secondKey else { return selected }
        let otherKey = selected == 0 ? secondKey : firstKey
        return (hypotheses[otherKey] ?? 0) > flipConfidence ? 1 - selected : selected
    }

    /// Hypotheses limited to the two conversation languages.
    static func hypotheses(for text: String, first: String, second: String) -> [String: Double] {
        let recognizer = NLLanguageRecognizer()
        let keys = [nlKey(for: first), nlKey(for: second)]
        recognizer.languageConstraints = keys.map { NLLanguage(rawValue: $0) }
        recognizer.processString(text)
        return Dictionary(uniqueKeysWithValues: recognizer.languageHypotheses(withMaximum: 2).map { ($0.key.rawValue, $0.value) })
    }

    /// NaturalLanguage keys are language codes, except Chinese, which is split by script.
    static func nlKey(for code: String) -> String {
        let language = Locale.Language(identifier: code)
        let base = language.languageCode?.identifier ?? String(code.prefix(2)).lowercased()
        guard base == "zh" else { return base }
        if let script = language.script?.identifier { return script == "Hant" ? "zh-Hant" : "zh-Hans" }
        let region = language.region?.identifier ?? ""
        return ["TW", "HK", "MO"].contains(region) ? "zh-Hant" : "zh-Hans"
    }
}

// MARK: - Languages

enum VoiceLanguageNames {
    /// Region-aware display name, e.g. "Spanish (Spain)".
    static func name(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code)
            ?? Locale.current.localizedString(forLanguageCode: Locale.Language(identifier: code).languageCode?.identifier ?? code)
            ?? code
    }

    /// Whether two codes are the same language, ignoring region ("en-US" and "en-GB").
    static func sameLanguage(_ a: String, _ b: String) -> Bool {
        VoiceTurnDirection.nlKey(for: a) == VoiceTurnDirection.nlKey(for: b)
    }
}

enum VoiceLanguageCatalog {
    /// Speech languages that on-device translation also supports. Until the
    /// translation list loads (or if nothing matches) every speech language is
    /// offered; the cloud model covers the rest. The current choices always stay.
    static func translateOptions(speech: [VoiceLanguages.Option], translatable: [String], keeping kept: [String]) -> [VoiceLanguages.Option] {
        guard !translatable.isEmpty else { return speech }
        let keys = Set(translatable.map(VoiceTurnDirection.nlKey(for:)))
        let filtered = speech.filter { keys.contains(VoiceTurnDirection.nlKey(for: $0.code)) || kept.contains($0.code) }
        return filtered.isEmpty ? speech : filtered
    }
}

extension VoiceLanguageCatalog {
    /// The current choice first, then alphabetical by display name.
    static func pickerOrder(_ options: [VoiceLanguages.Option], selected: String) -> [VoiceLanguages.Option] {
        let sorted = options.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        return sorted.filter { $0.code == selected } + sorted.filter { $0.code != selected }
    }
}

/// "Enter text" in the bubble's own language, like Apple Translate.
enum VoiceEnterTextPlaceholder {
    static let table: [String: String] = [
        "ja": "テキストを入力", "es": "Introducir texto", "en": "Enter text", "fr": "Saisir du texte",
        "de": "Text eingeben", "it": "Inserisci testo", "pt": "Inserir texto", "zh-Hans": "输入文本",
        "zh-Hant": "輸入文字", "ko": "텍스트 입력", "ru": "Введите текст", "ar": "أدخل النص",
        "hi": "पाठ दर्ज करें", "id": "Masukkan teks", "th": "ป้อนข้อความ", "tr": "Metin girin",
        "pl": "Wpisz tekst", "ro": "Introduceți text", "nl": "Tekst invoeren", "ms": "Masukkan teks",
        "fil": "Maglagay ng text", "tl": "Maglagay ng text", "vi": "Nhập văn bản",
        "af": "Voer teks in",
        "sq": "Fut tekst",
        "be": "Увядзіце тэкст",
        "bg": "Въведете текст",
        "bn": "লেখা লিখুন",
        "ca": "Introdueix text",
        "hr": "Unesite tekst",
        "cs": "Zadejte text",
        "da": "Indtast tekst",
        "eo": "Enigu tekston",
        "et": "Sisesta tekst",
        "fi": "Kirjoita tekstiä",
        "gl": "Introducir texto",
        "ka": "შეიყვანეთ ტექსტი",
        "el": "Εισαγάγετε κείμενο",
        "gu": "ટેક્સ્ટ દાખલ કરો",
        "ht": "Antre tèks",
        "he": "הזן טקסט",
        "hu": "Írjon be szöveget",
        "is": "Sláðu inn texta",
        "ga": "Cuir téacs isteach",
        "kn": "ಪಠ್ಯವನ್ನು ನಮೂದಿಸಿ",
        "lv": "Ievadiet tekstu",
        "lt": "Įveskite tekstą",
        "mk": "Внесете текст",
        "mt": "Daħħal it-test",
        "mr": "मजकूर प्रविष्ट करा",
        "no": "Skriv inn tekst",
        "nb": "Skriv inn tekst",
        "fa": "متن را وارد کنید",
        "sk": "Zadajte text",
        "sl": "Vnesite besedilo",
        "sv": "Ange text",
        "sw": "Ingiza maandishi",
        "ta": "உரையை உள்ளிடவும்",
        "te": "వచనాన్ని నమోదు చేయండి",
        "uk": "Введіть текст",
        "ur": "متن درج کریں",
        "cy": "Rhowch destun",
        "am": "ጽሑፍ ያስገቡ",
        "eu": "Idatzi testua",
        "sr": "Унесите текст",
        "ml": "ടെക്സ്റ്റ് നൽകുക",
        "pa": "ਟੈਕਸਟ ਦਰਜ ਕਰੋ",
        "ne": "पाठ प्रविष्ट गर्नुहोस्",
        "si": "පෙළ ඇතුළත් කරන්න",
        "km": "បញ្ចូលអត្ថបទ",
        "lo": "ປ້ອນຂໍ້ຄວາມ",
        "my": "စာသားထည့်ပါ",
    ]

    static func text(for code: String) -> String {
        // Normalize presentation lookup only; never change the model's language code.
        let normalized = code.replacingOccurrences(of: "_", with: "-")
        let locale = Locale.Components(identifier: normalized).languageComponents
        let base = locale.languageCode?.identifier.lowercased() ?? ""
        if base == "zh" {
            let traditional = locale.script?.identifier == "Hant"
                || (locale.script == nil && ["TW", "HK", "MO"].contains(locale.region?.identifier ?? ""))
            return table[traditional ? "zh-Hant" : "zh-Hans"]!
        }
        let key = ["iw": "he", "in": "id", "ji": "yi" ][base] ?? base
        return table[key] ?? String(localized: "Enter text")
    }
}

// MARK: - On-device translation

/// Runs Apple's on-device translation for both directions of a conversation.
/// The view hosts one `.translationTask` per direction; each task drains its
/// own queue. Unsupported pairs and failures throw so callers can fall back.
///
/// A pair whose languages aren't on the device yet also throws (`needsDownload` is set, so the tab can offer it):
/// nothing a person says or types opens the system's download sheet. It opened on every turn and every typed preview
/// until it was accepted. Only `download()`, the tab's Download button, asks for it.
@MainActor
final class VoiceTranslator: ObservableObject {
    enum Failure: Error { case unsupported, unavailable }

    @Published private(set) var forward: TranslationSession.Configuration?
    @Published private(set) var backward: TranslationSession.Configuration?
    /// The current pair is supported on the device but a language has to be downloaded first.
    @Published private(set) var needsDownload = false
    /// The user's Download is in progress (the system's sheet is up).
    @Published private(set) var downloading = false

    private struct Request {
        let id: UUID
        let text: String
        /// The user's Download: prepare the session (the system's sheet), translate nothing.
        var prepareOnly = false
    }
    private var completions: [UUID: CheckedContinuation<String, Error>] = [:]
    private var queues: [Bool: [Request]] = [:]
    private var wakes: [Bool: AsyncStream<Void>.Continuation] = [:]
    private var runs: [Bool: UUID] = [:]
    private var prepared: Set<Bool> = []
    private var languages: (String, String)?
    private var supported: [String] = []

    init() {
        Task { [weak self] in
            let languages = await LanguageAvailability().supportedLanguages.map(\.maximalIdentifier)
            guard let self, !languages.isEmpty else { return }
            supported = languages
            rebuild()
        }
    }

    /// Speech uses regional locales ("es-MX") that translation may only know in
    /// another region ("es-ES"); pick the closest language translation supports.
    static func translationLanguage(for code: String, supported: [String]) -> String {
        let key = VoiceTurnDirection.nlKey(for: code)
        let candidates = supported.filter { VoiceTurnDirection.nlKey(for: $0) == key }
        guard !candidates.isEmpty else { return code }
        let region = Locale.Language(identifier: code).region
        return candidates.first { Locale.Language(identifier: $0).region == region } ?? candidates[0]
    }

    func configure(first: String, second: String) {
        guard languages?.0 != first || languages?.1 != second else { return }
        languages = (first, second)
        rebuild()
    }

    private func rebuild() {
        guard let (first, second) = languages else { return }
        failAll()
        prepared.removeAll()
        let a = Locale.Language(identifier: Self.translationLanguage(for: first, supported: supported))
        let b = Locale.Language(identifier: Self.translationLanguage(for: second, supported: supported))
        forward = TranslationSession.Configuration(source: a, target: b)
        backward = TranslationSession.Configuration(source: b, target: a)
        needsDownload = false
        Task { [weak self] in
            // Known before the first turn, so the offer shows up front and not after a turn went to the cloud.
            let status = await LanguageAvailability().status(from: a, to: b)
            guard let self, self.forward?.source == a, self.forward?.target == b else { return }
            self.needsDownload = Self.needsDownload(status)
        }
    }

    /// Supported but not installed: the one state the Download offer is for.
    nonisolated static func needsDownload(_ status: LanguageAvailability.Status) -> Bool { status == .supported }

    /// The Download button: asks the system for its download sheet, once, then checks again. The other direction uses
    /// the same two languages, so one download serves both.
    func download() async {
        guard !downloading, let configuration = forward, let from = configuration.source else { return }
        downloading = true
        defer { downloading = false }
        for _ in 0..<20 where wakes[true] == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard wakes[true] != nil else { return }
        let id = UUID()
        _ = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            completions[id] = continuation
            queues[true, default: []].append(Request(id: id, text: "", prepareOnly: true))
            wakes[true]?.yield()
        }
        let status = await LanguageAvailability().status(from: from, to: configuration.target)
        guard forward?.source == from, forward?.target == configuration.target else { return }
        needsDownload = Self.needsDownload(status)
    }

    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        guard let languages, Set([source, target]) == Set([languages.0, languages.1]) else { throw Failure.unavailable }
        let isForward = source == languages.0
        guard let configuration = isForward ? forward : backward,
              let from = configuration.source else { throw Failure.unavailable }
        let status = await LanguageAvailability().status(from: from, to: configuration.target)
        guard status != .unsupported else { throw Failure.unsupported }
        // Not on the device yet: the caller falls back (the cloud model) and the tab offers the download. Translating
        // now would open the system's sheet in the middle of a conversation.
        // The languages changed while the status was read (a typed preview outlives a language switch): this answer is
        // about the old pair, and must not hide or show the new pair's offer.
        try Task.checkCancellation()
        guard (isForward ? forward : backward) == configuration else { throw Failure.unavailable }
        needsDownload = Self.needsDownload(status)
        guard !needsDownload else { throw Failure.unavailable }
        // The direction's task may still be starting right after the languages change.
        for _ in 0..<20 where wakes[isForward] == nil { try await Task.sleep(for: .milliseconds(100)) }
        guard wakes[isForward] != nil else { throw Failure.unavailable }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                completions[id] = continuation
                queues[isForward, default: []].append(Request(id: id, text: text))
                wakes[isForward]?.yield()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.completions.removeValue(forKey: id)?.resume(throwing: CancellationError())
                self?.queues[isForward]?.removeAll { $0.id == id }
            }
        }
    }

    /// Lifetime of one `.translationTask`. Requests reach it only for languages already on the device (`translate`), so
    /// preparing shows nothing; the user's Download (`prepareOnly`) is what shows the system's sheet.
    func run(_ session: TranslationSession, forward isForward: Bool) async {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let run = UUID()
        runs[isForward] = run
        wakes[isForward] = continuation
        defer {
            // A replacement session for this direction may already be running.
            if runs[isForward] == run {
                wakes[isForward] = nil
                runs[isForward] = nil
                for request in queues.removeValue(forKey: isForward) ?? [] { completions.removeValue(forKey: request.id)?.resume(throwing: CancellationError()) }
            }
        }
        for await _ in stream {
            while !Task.isCancelled, runs[isForward] == run, !(queues[isForward] ?? []).isEmpty {
                let request = queues[isForward]!.removeFirst()
                guard completions[request.id] != nil else { continue }
                do {
                    if request.prepareOnly {
                        try await session.prepareTranslation()
                        prepared.insert(isForward)
                        completions.removeValue(forKey: request.id)?.resume(returning: "")
                        continue
                    }
                    if !prepared.contains(isForward) {
                        try await session.prepareTranslation()
                        guard completions[request.id] != nil, runs[isForward] == run else { continue }
                        prepared.insert(isForward)
                    }
                    let response = try await session.translate(request.text)
                    completions.removeValue(forKey: request.id)?.resume(returning: response.targetText)
                } catch {
                    completions.removeValue(forKey: request.id)?.resume(throwing: error)
                }
            }
            if Task.isCancelled { return }
        }
    }

    private func failAll() {
        let pending = completions.values
        completions.removeAll()
        queues.removeAll()
        pending.forEach { $0.resume(throwing: Failure.unavailable) }
    }
}
