import AVFoundation
import Foundation
import Speech

struct NativeSpeechRecognitionRequest: Sendable {
    let url: URL
    let onDevice: Bool
    let prompt: String?
}

enum NativeSpeechRecognitionEvent: Sendable {
    case transcript(String, final: Bool)
    case failure(String)
}

struct NativeSpeechRecognizer {
    let isAvailable: () -> Bool
    let supportsOnDevice: () -> Bool
    let start: (NativeSpeechRecognitionRequest, @escaping @Sendable (NativeSpeechRecognitionEvent) -> Void) -> NativeSpeechCancellation
}

struct NativeSpeechSynthesizer: Sendable {
    let write: @MainActor @Sendable (AVSpeechUtterance, @escaping @Sendable (AVAudioBuffer) -> Void) -> Void
    let stop: @MainActor @Sendable () -> Void
}

struct NativeSpeechServices {
    var authorizationStatus: () -> SFSpeechRecognizerAuthorizationStatus
    var supportedLocales: () -> [Locale]
    var makeRecognizer: (Locale) -> NativeSpeechRecognizer?
    var validateAudio: (URL) async -> Bool
    var schedule: (TimeInterval, @escaping @Sendable () -> Void) -> NativeSpeechCancellation
    var makeSynthesizer: @MainActor @Sendable () -> NativeSpeechSynthesizer
    var temporaryDirectory: URL

    static var live: NativeSpeechServices {
        NativeSpeechServices(
            authorizationStatus: SFSpeechRecognizer.authorizationStatus,
            supportedLocales: { Array(SFSpeechRecognizer.supportedLocales()) },
            makeRecognizer: { locale in
                guard let recognizer = SFSpeechRecognizer(locale: locale) else { return nil }
                return NativeSpeechRecognizer(isAvailable: { recognizer.isAvailable }, supportsOnDevice: { recognizer.supportsOnDeviceRecognition }, start: { input, callback in
                    let request = SFSpeechURLRecognitionRequest(url: input.url)
                    request.shouldReportPartialResults = true
                    request.requiresOnDeviceRecognition = input.onDevice
                    request.addsPunctuation = true
                    request.taskHint = .dictation
                    if let prompt = input.prompt { request.contextualStrings = [prompt] }
                    let task = recognizer.recognitionTask(with: request) { result, error in
                        if let result { callback(.transcript(result.bestTranscription.formattedString, final: result.isFinal)) }
                        if let error { callback(.failure(error.localizedDescription)) }
                    }
                    return NativeSpeechCancellation { task.cancel() }
                })
            },
            validateAudio: NativeSpeechAudioValidation.hasPlayableTrack,
            schedule: { seconds, callback in
                let task = Task {
                    do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
                    catch { return }
                    guard !Task.isCancelled else { return }
                    callback()
                }
                return NativeSpeechCancellation { task.cancel() }
            },
            makeSynthesizer: {
                let renderer = AVSpeechSynthesizer()
                return NativeSpeechSynthesizer(write: { utterance, callback in renderer.write(utterance, toBufferCallback: callback) },
                                               stop: { renderer.stopSpeaking(at: .immediate) })
            },
            temporaryDirectory: FileManager.default.temporaryDirectory)
    }
}

enum NativeSpeechAudioValidation {
    static func hasPlayableTrack(_ url: URL) async -> Bool {
        do {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard !tracks.isEmpty else { return false }
            let duration = try await asset.load(.duration).seconds
            return duration.isFinite && duration > 0
        } catch { return false }
    }
}

enum NativeSpeechLocalePolicy {
    static func resolve(_ language: String?, fallback: Locale, supported: [Locale]) -> Locale {
        guard let language, !language.isEmpty else { return fallback }
        let code = language.lowercased()
        return supported.first { $0.identifier.lowercased() == code }
            ?? supported.first { $0.identifier.lowercased().hasPrefix(code) }
            ?? fallback
    }
}
