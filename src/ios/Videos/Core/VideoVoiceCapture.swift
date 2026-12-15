import AVFoundation
import Speech
import Foundation

@MainActor final class VideoVoiceCapture {
    private var recorder: AVAudioRecorder?
    private var file: URL?
    func start() async throws {
        let granted = await withCheckedContinuation { continuation in AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) } }
        guard granted else { throw VideoSession.Failure(message: AppLocalized("Allow microphone access in Settings to record a voice-over.")) }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Senko-voice-\(UUID().uuidString).wav") // l10n-ok: a file name
        do {
            let recorder = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false])
            guard recorder.prepareToRecord(), recorder.record() else { throw VideoSession.Failure(message: AppLocalized("The microphone could not start recording.")) }
            self.recorder = recorder; file = url
        } catch { try? session.setActive(false, options: .notifyOthersOnDeactivation); try? FileManager.default.removeItem(at: url); throw error }
    }
    func stop() -> URL? {
        recorder?.stop(); recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let result = file; file = nil; return result
    }
    func discard() { if let file = stop() { try? FileManager.default.removeItem(at: file) } }
}

@MainActor final class VideoSpeech {
    private var recognizer: SFSpeechRecognizer?
    private var requestID = UUID()
    private var recognition: SFSpeechRecognitionTask?
    private var completion: CheckedContinuation<[VideoJSON], Error>?
    private var watchdog: Task<Void, Never>?
    func cancel() { recognition?.cancel(); finish(.failure(CancellationError())) }
    func transcribe(_ url: URL, locale: Locale, offset: Double) async throws -> [VideoJSON] {
        let permission = await withCheckedContinuation { continuation in SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) } }
        guard permission == .authorized else { throw VideoSession.Failure(message: AppLocalized("Allow speech recognition in Settings to transcribe media.")) }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw VideoSession.Failure(message: AppLocalized("On-device speech recognition is unavailable for this language. Install its speech support in system settings and try again.")) }
        self.recognizer = recognizer
        let id = UUID(); requestID = id
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = false
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                completion = continuation
                watchdog = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(90))
                    if !Task.isCancelled { self.recognition?.cancel(); self.finish(.failure(VideoSession.Failure(message: AppLocalized("Speech recognition timed out. Try a shorter range.")))) }
                }
                recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
                    let words = result?.bestTranscription.segments.map { segment -> VideoJSON in
                        .object(["text": .string(segment.substring), "start": .integer(Int64(((offset + segment.timestamp) * 254_016_000_000).rounded())), "end": .integer(Int64(((offset + segment.timestamp + max(0.001, segment.duration)) * 254_016_000_000).rounded())), "confidence": .number(Double(segment.confidence)), "speaker": .integer(0)])
                    }
                    let final = result?.isFinal ?? false
                    let message = error?.localizedDescription
                    Task { @MainActor in
                        guard let self, self.requestID == id else { return }
                        if final, let words { self.finish(.success(words)) }
                        else if let message { self.finish(.failure(VideoSession.Failure(message: message))) }
                    }
                }
            }
        } onCancel: { Task { @MainActor in self.cancel() } }
    }
    private func finish(_ result: Result<[VideoJSON], Error>) {
        guard let completion else { return }
        self.completion = nil; watchdog?.cancel(); watchdog = nil; recognition = nil; recognizer = nil; requestID = UUID()
        completion.resume(with: result)
    }
}
