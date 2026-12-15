import AVFoundation
import Foundation
import Speech

/// `apple-speech`: speech recognition from the microphone or an audio file.
enum SpeechTool {
    static let name = "apple-speech"

    static let help = """
        apple-speech - Speech recognition (audio → text)

        USAGE:
          apple-speech <command> [options]

        COMMANDS:
          transcribe   Transcribe from system mic or an audio file
          languages    List available speech recognition locales
          status       Report whether speech recognition is permitted and available

        OPTIONS:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"
          --source <mic|path>  Source is system mic (default) or audio file path
          --duration <seconds> Recording duration for mic source (default: 10, max: 60)
          --language <locale>  Recognition locale (default: auto, e.g. en-US, zh-CN)
          --on-device          Force on-device recognition

        EXAMPLES:
          apple-speech transcribe --duration 5
          apple-speech transcribe --source mic --duration 5
          apple-speech transcribe --source /var/senko/attachments/meeting.m4a
          apple-speech transcribe --language zh-CN --duration 15
          apple-speech transcribe --on-device
          apple-speech languages
          apple-speech status

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        switch command {
        case "transcribe": return transcribe(call)
        case "languages": return languages(call)
        case "status": return status(call)
        default:
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: transcribe, languages, status. Use --help for details.")
        }
    }

    private static func statusName(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized: "authorized"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not_determined"
        @unknown default: "unknown"
        }
    }

    private static func status(_ call: NativeToolCall) -> Int32 {
        let recognizer = SFSpeechRecognizer()
        return call.ok("status", [
            "authorization_status": statusName(SFSpeechRecognizer.authorizationStatus()),
            "is_available": recognizer?.isAvailable ?? false,
            "locale": recognizer?.locale.identifier ?? "unknown",
            "supports_on_device": recognizer?.supportsOnDeviceRecognition ?? false,
        ])
    }

    private static func languages(_ call: NativeToolCall) -> Int32 {
        let items = SFSpeechRecognizer.supportedLocales()
            .map { locale -> [String: String] in
                let id = locale.identifier
                return ["locale": id, "display_name": Locale.current.localizedString(forIdentifier: id) ?? id]
            }
            .sorted { $0["locale"]! < $1["locale"]! }
        return call.ok("languages", ["locales": items, "count": items.count])
    }

    // MARK: - transcribe

    /// Serializes authorization requests so two commands can't race the system dialog.
    private static let authQueue = DispatchQueue(label: "com.usesenko.speech.auth")

    private static func isMic(_ source: String?) -> Bool {
        guard let source, !source.isEmpty else { return true }
        return ["mic", "system-mic", "system_mic", "microphone"]
            .contains(source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Host path of the audio file named by `--source`.
    private static func audioFilePath(_ call: NativeToolCall, _ source: String) -> String? {
        let candidate = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.isEmpty { return nil }
        return RustNativeInvocation.current != nil ? call.hostPath(candidate) : candidate
    }

    /// Latest recognition result, shared between the recognizer's callbacks and the waiting handler.
    private final class Recognition: @unchecked Sendable {
        var text: String?
        var segments: [[String: Any]]?
        var isFinal = false
        var error: Error?
        let done = DispatchSemaphore(value: 0)

        func fail(_ error: Error) {
            self.error = error
            done.signal()
        }

        func handle(_ result: SFSpeechRecognitionResult?, _ error: Error?) {
            if let error { return fail(error) }
            guard let result else { return }
            text = result.bestTranscription.formattedString
            segments = result.bestTranscription.segments.map {
                ["substring": $0.substring, "timestamp": $0.timestamp, "duration": $0.duration, "confidence": $0.confidence]
            }
            isFinal = result.isFinal
            if result.isFinal { done.signal() }
        }
    }

    private static func transcribe(_ call: NativeToolCall) -> Int32 {
        var authStatus = SFSpeechRecognizer.authorizationStatus()
        if authStatus == .notDetermined {
            authQueue.sync {
                // Another command may have resolved it while this one waited.
                authStatus = SFSpeechRecognizer.authorizationStatus()
                guard authStatus == .notDetermined else { return }
                let done = DispatchSemaphore(value: 0)
                var newStatus = SFSpeechRecognizerAuthorizationStatus.notDetermined
                SFSpeechRecognizer.requestAuthorization { status in
                    newStatus = status
                    done.signal()
                }
                _ = done.wait(timeout: .now() + 30)
                authStatus = newStatus
            }
        }
        guard authStatus == .authorized else {
            return call.fail("transcribe", .authorizationDenied, "Speech recognition not authorized (status: \(statusName(authStatus))). "
                + "To grant access, open Settings > Privacy & Security > Speech Recognition "
                + "and enable Senko.", exit: NativeTool.Exit.authDenied)
        }

        let sourceArg = call.value("--source")
        if call.has("--source") && sourceArg == nil {
            return call.usage("transcribe", "--source requires a value: mic or an audio file path.")
        }
        let micSource = isMic(sourceArg)
        var filePath: String?
        if !micSource, let sourceArg {
            let normalized = sourceArg.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalized == "audio-file" || normalized == "audio_file" {
                return call.usage("transcribe", "When --source is an audio file, pass the file path directly (e.g. --source /var/senko/attachments/audio.m4a).")
            }
            var isDirectory: ObjCBool = false
            guard let path = audioFilePath(call, sourceArg),
                  FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
                return call.usage("transcribe", "Audio file not found: \(sourceArg)")
            }
            filePath = path
        }

        var duration = call.value("--duration").map { ($0 as NSString).doubleValue } ?? 10
        if duration <= 0 { duration = 10 }
        if duration > 60 { duration = 60 }
        let onDevice = call.has("--on-device")

        let recognizer = call.value("--language").map { SFSpeechRecognizer(locale: Locale(identifier: $0)) } ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            return call.fail("transcribe", .notAvailable, "Speech recognizer not available for the specified locale.",
                             exit: NativeTool.Exit.notAvailable)
        }
        let useOnDevice = onDevice && recognizer.supportsOnDeviceRecognition

        let recognition = Recognition()
        let timedOut: Bool
        if let filePath {
            let url = URL(fileURLWithPath: filePath)
            // SFSpeechURLRecognitionRequest raises on Speech's own queue (fatal,
            // uncatchable here) for a file with no audio track, so refuse it first.
            let loaded = NativeTool.run(seconds: 60) { () async -> (duration: Double, hasAudio: Bool)? in
                guard let asset = try? await AVURLAsset(url: url).load(.duration, .tracks) else { return nil }
                return (CMTimeGetSeconds(asset.0), asset.1.contains { $0.mediaType == .audio })
            }
            guard let info = loaded ?? nil, info.hasAudio, info.duration.isFinite, info.duration > 0 else {
                return call.fail("transcribe", .notAvailable, "Audio file contains no decodable audio track.",
                                 exit: NativeTool.Exit.notAvailable)
            }
            let timeout = min(300, max(30, info.duration + 20))
            DispatchQueue.main.async {
                let request = SFSpeechURLRecognitionRequest(url: url)
                request.shouldReportPartialResults = true
                if useOnDevice { request.requiresOnDeviceRecognition = true }
                recognizer.recognitionTask(with: request) { recognition.handle($0, $1) }
            }
            timedOut = recognition.done.wait(timeout: .now() + timeout) != .success
        } else {
            DispatchQueue.main.async {
                recordFromMic(recognizer, onDevice: useOnDevice, duration: duration, into: recognition)
            }
            timedOut = recognition.done.wait(timeout: .now() + duration + 10) != .success
        }

        if timedOut && recognition.text == nil {
            return call.fail("transcribe", .internalError, "Recognition timed out before receiving results.")
        }
        if let error = recognition.error, recognition.text == nil {
            return call.fail("transcribe", .internalError, error.localizedDescription)
        }
        return call.ok("transcribe", [
            "text": recognition.text ?? "",
            "segments": recognition.segments ?? [],
            "locale": recognizer.locale.identifier,
            "is_final": recognition.isFinal,
            "source": micSource ? "mic" : (sourceArg ?? "mic"),
            "source_type": micSource ? "mic" : "audio_file",
            "duration_seconds": micSource ? duration : 0,
            "on_device": useOnDevice ? 1 : 0, // printed as a number
        ])
    }

    /// Records `duration` seconds from the microphone into a recognition task.
    /// Runs on the main thread.
    private static func recordFromMic(_ recognizer: SFSpeechRecognizer, onDevice: Bool, duration: TimeInterval,
                                      into recognition: Recognition) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)

        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if onDevice { request.requiresOnDeviceRecognition = true }
        recognizer.recognitionTask(with: request) { recognition.handle($0, $1) }

        let input = engine.inputNode
        // The input bus format, not outputFormat(forBus:): the two disagree when
        // the route runs at a non-48k rate, and installTap rejects the output one.
        let format = input.inputFormat(forBus: 0)
        // 0 channels / 0 Hz means the mic isn't ours (backgrounded, route
        // changing). installTap raises an ObjC exception for it rather than
        // returning an error, which would kill the app.
        guard format.channelCount > 0, format.sampleRate > 0 else {
            return recognition.fail(NSError(domain: "SenkoSpeech", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Microphone input unavailable (0 channels / 0 Hz). "
                    + "The app may be in the background or another app holds the mic.",
            ]))
        }
        // It can still raise with a valid-looking format, so catch it.
        let tapInstalled = SenkoCatchObjCException({
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        }, nil)
        guard tapInstalled else {
            return recognition.fail(NSError(domain: "SenkoSpeech", code: -4, userInfo: [
                NSLocalizedDescriptionKey: "Failed to attach the microphone tap "
                    + "(audio engine rejected the input format).",
            ]))
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            return recognition.fail(error)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            engine.stop()
            input.removeTap(onBus: 0)
            request.endAudio()
            // Give recognition a moment to finalize.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { recognition.done.signal() }
        }
    }
}
