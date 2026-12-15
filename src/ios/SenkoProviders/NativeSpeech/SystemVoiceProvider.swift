import AVFoundation
import Foundation
import Speech

final class SystemVoiceProvider: NSObject, VoiceProviderCapable {
    static let builtinProviderId = "__builtin_system_speech__"
    static let shared = SystemVoiceProvider()
    static let providerInstance = ProviderInstance(id: builtinProviderId, label: AppLocalized("System"), providerType: .openAI,
                                                  credentialType: .apiKey, isEnabled: true, createdAt: Date(timeIntervalSince1970: 0))
    private let locale: Locale
    private let services: NativeSpeechServices
    private let cacheLock = NSLock()
    private var recognizers: [String: NativeSpeechRecognizer] = [:]

    init(locale: Locale = Locale(identifier: "zh-CN")) {
        self.locale = locale
        services = .live
        super.init()
    }

    init(locale: Locale = Locale(identifier: "zh-CN"), services: NativeSpeechServices) {
        self.locale = locale
        self.services = services
        super.init()
    }

    var supportsVoiceInput: Bool { services.authorizationStatus() == .authorized }
    var supportsVoiceOutput: Bool { true }
    static var speechAuthStatus: SFSpeechRecognizerAuthorizationStatus { SFSpeechRecognizer.authorizationStatus() }

    @discardableResult
    static func ensureSpeechAuthorization() async -> Bool {
        if speechAuthStatus == .authorized { return true }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    private func recognizer(for language: String?) -> NativeSpeechRecognizer? {
        let selected = NativeSpeechLocalePolicy.resolve(language, fallback: locale, supported: services.supportedLocales())
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let cached = recognizers[selected.identifier] { return cached }
        let created = services.makeRecognizer(selected)
        recognizers[selected.identifier] = created
        return created
    }

    func prewarm(language: String?) {
        guard services.authorizationStatus() == .authorized else { return }
        _ = recognizer(for: language)
    }

    func transcribe(_ request: VoiceInputRequest) async throws -> VoiceInputResponse {
        try Task.checkCancellation()
        guard services.authorizationStatus() == .authorized else { throw VoiceProviderError.unsupported(AppLocalized("Allow speech recognition in Settings to transcribe audio.")) }
        guard let recognizer = recognizer(for: request.language), recognizer.isAvailable() else { throw VoiceProviderError.unsupported(AppLocalized("Speech recognition is unavailable for this language.")) }
        guard request.audioData.count > 44 else { throw VoiceProviderError.noAudioData }
        let url = services.temporaryDirectory.appendingPathComponent("voice_input_" + UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        do { try request.audioData.write(to: url, options: .atomic) }
        catch { throw VoiceProviderError.parseError(AppLocalized("The recording could not be prepared for speech recognition.")) }
        guard await services.validateAudio(url) else { throw VoiceProviderError.noAudioData }
        try Task.checkCancellation()
        let supported = recognizer.supportsOnDevice()
        let input = NativeSpeechRecognitionRequest(url: url, onDevice: (request.onDeviceRecognition ?? supported) && supported, prompt: request.prompt)
        let operation = NativeRecognitionOperation()
        let text = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                operation.completion.attach(continuation)
                guard !operation.completion.isFinished else { return }
                operation.completion.retain(services.schedule(8) { operation.timeout() })
                guard !operation.completion.isFinished else { return }
                operation.completion.retain(recognizer.start(input) { operation.receive($0) })
            }
        } onCancel: { operation.completion.finish(.failure(CancellationError())) }
        return VoiceInputResponse(text: text, language: nil, duration: nil)
    }

    static func resolveVoice(request: VoiceOutputRequest, fallbackLocale: Locale) -> AVSpeechSynthesisVoice? {
        if let identifier = request.model ?? request.voice, identifier.contains("."), let voice = AVSpeechSynthesisVoice(identifier: identifier) { return voice }
        return AVSpeechSynthesisVoice(language: fallbackLocale.identifier) ?? AVSpeechSynthesisVoice(language: "zh-CN")
    }

    func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        try Task.checkCancellation()
        let operation = NativeSynthesisOperation()
        let factory = services.makeSynthesizer
        let fallback = locale
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                operation.completion.attach(continuation)
                Task { @MainActor in
                    guard !operation.completion.isFinished else { return }
                    let renderer = factory()
                    operation.completion.retain(NativeSpeechCancellation { Task { @MainActor in renderer.stop() } })
                    guard !operation.completion.isFinished else { return }
                    let utterance = AVSpeechUtterance(string: request.input)
                    let speed = request.speed.flatMap { $0.isNaN ? nil : $0 } ?? 1
                    utterance.rate = max(0.0625, min(1, speed / 4)) * AVSpeechUtteranceMaximumSpeechRate
                    utterance.pitchMultiplier = SystemVoicePreferences.pitch
                    utterance.volume = SystemVoicePreferences.volume
                    utterance.voice = Self.resolveVoice(request: request, fallbackLocale: fallback)
                    renderer.write(utterance) { operation.receive($0) }
                }
            }
        } onCancel: { operation.cancel() }
    }

    static func sampleText(forLanguage langCode: String?) -> String {
        let language = langCode?.lowercased() ?? ""
        if language.hasPrefix("zh") { return "你好，这是 Senko 的语音测试。" }
        if language.hasPrefix("ja") { return "こんにちは、これは Senko の音声テストです。" }
        if language.hasPrefix("ko") { return "안녕하세요, Senko 음성 테스트입니다." }
        return "Hi! This is Senko testing this voice."
    }
}
