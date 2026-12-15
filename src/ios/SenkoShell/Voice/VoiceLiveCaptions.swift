import AVFoundation
import Speech

enum VoiceCaptionEvent: Sendable {
    case partial(String)
    /// The recognizer finished or failed: no more captions in this capture.
    case ended
}

@MainActor
protocol VoiceCaptionSession: AnyObject {
    func append(pcmData: Data, sampleRate: Double)
    func stop()
}

/// On-device partial results over the captured buffers. Display only: the text sent on is the transcriber's.
@MainActor
final class VoiceLiveCaptions: VoiceCaptionSession {
    private let request = SFSpeechAudioBufferRecognitionRequest()
    /// Held for the life of the task it runs.
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var stopped = false

    /// nil when captions can't run here: no Speech permission, or no on-device recognizer for `language`.
    static func start(language: String, onEvent: @escaping @MainActor @Sendable (VoiceCaptionEvent) -> Void) -> VoiceLiveCaptions? {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { return nil }
        let captions = VoiceLiveCaptions()
        captions.recognizer = recognizer
        captions.request.requiresOnDeviceRecognition = true
        captions.request.shouldReportPartialResults = true
        captions.task = recognizer.recognitionTask(with: captions.request) { [weak captions] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = error != nil || result?.isFinal == true
            Task { @MainActor in
                guard let captions, !captions.stopped else { return }
                if let text { onEvent(.partial(text)) }
                if ended { onEvent(.ended) }
            }
        }
        return captions
    }

    func append(pcmData: Data, sampleRate: Double) {
        guard !stopped, sampleRate.isFinite, sampleRate > 0,
              let buffer = Self.buffer(pcmData: pcmData, sampleRate: sampleRate) else { return }
        request.append(buffer)
    }

    func stop() {
        stopped = true
        request.endAudio()
        task?.cancel()
        task = nil
    }

    /// 32-bit float mono samples into a buffer. The bytes need not be aligned.
    private static func buffer(pcmData: Data, sampleRate: Double) -> AVAudioPCMBuffer? {
        let frames = pcmData.count / MemoryLayout<Float>.size
        guard frames > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        _ = pcmData.copyBytes(to: UnsafeMutableBufferPointer(start: samples, count: frames))
        return buffer
    }
}
