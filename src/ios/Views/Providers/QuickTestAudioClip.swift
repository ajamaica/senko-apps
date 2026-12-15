import AVFoundation

/// Keeps speech synthesis alive until completion and owns all intermediate files.
@MainActor enum QuickTestAudioClip {
    static func convert(_ file: URL) throws -> Data { try SpeechClipSink.wav(from: file) }

    static func render(_ text: String) async throws -> Data {
        let writer = AVSpeechSynthesizer()
        let sink = SpeechClipSink()
        let timeout = Task {
            try await Task.sleep(for: .seconds(15))
            sink.finish(.failure(ProbeRequestError("No audio was synthesized for the test clip.")))
            writer.stopSpeaking(at: .immediate)
        }
        defer { timeout.cancel(); writer.stopSpeaking(at: .immediate) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard sink.begin(continuation) else { return }
                let speech = AVSpeechUtterance(string: text)
                speech.voice = AVSpeechSynthesisVoice(language: "en-US")
                writer.write(speech) { buffer in sink.receive(buffer) }
            }
        } onCancel: {
            sink.finish(.failure(CancellationError()))
        }
    }
}

/// Callbacks may arrive off the main thread. One lock serializes file writes and
/// completion; the terminal result is retained if cancellation beats begin().
private final class SpeechClipSink: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
    private var file: AVAudioFile?
    private var continuation: CheckedContinuation<Data, Error>?
    private var terminal: Result<Data, Error>?

    func begin(_ value: CheckedContinuation<Data, Error>) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let terminal { value.resume(with: terminal); return false }
        continuation = value
        return true
    }
    func finish(_ result: Result<Data, Error>) {
        lock.lock(); defer { lock.unlock() }
        complete(result)
    }
    private func complete(_ result: Result<Data, Error>) {
        guard terminal == nil else { return }
        terminal = result
        file = nil
        try? FileManager.default.removeItem(at: fileURL)
        continuation?.resume(with: result)
        continuation = nil
    }
    func receive(_ buffer: AVAudioBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard terminal == nil, let pcm = buffer as? AVAudioPCMBuffer else { return }
        do {
            if pcm.frameLength > 0 {
                if file == nil { file = try AVAudioFile(forWriting: fileURL, settings: pcm.format.settings,
                    commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved) }
                try file?.write(from: pcm)
            } else {
                file = nil // close before reading, including container headers
                complete(.success(try Self.wav(from: fileURL)))
            }
        } catch { complete(.failure(error)) }
    }

    /// Feed a single continuous source stream and drain the converter's tail.
    static func wav(from source: URL) throws -> Data {
        let input = try AVAudioFile(forReading: source)
        guard input.length > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount(input.length)),
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input.processingFormat, to: target),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 4096) else {
            throw ProbeRequestError("No audio was synthesized for the test clip.")
        }
        try input.read(into: pcm)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: destination) }
        var file: AVAudioFile? = try AVAudioFile(forWriting: destination, settings: target.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        var supplied = false
        while true {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                state.pointee = supplied ? .endOfStream : .haveData
                defer { supplied = true }
                return supplied ? nil : pcm
            }
            if let error { throw error }
            if output.frameLength > 0 { try file?.write(from: output) }
            if status == .endOfStream { break }
            if status == .error || output.frameLength == 0 { throw ProbeRequestError("Couldn't convert the test clip.") }
        }
        file = nil
        return try Data(contentsOf: destination)
    }
}
