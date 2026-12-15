import AVFoundation

/// `apple-speak`: text-to-speech with AVSpeechSynthesizer.
enum SpeakTool {
    static let name = "apple-speak"

    static let help = """
        apple-speak - Speak text aloud with the system's speech synthesizer

        USAGE:
          apple-speak <command> [options]

          A command is required.

        COMMANDS:
          speak     Speak the text of --text, or the text piped in on stdin. Returns
                    when the speech has finished, after 60 seconds at the latest (the
                    speech then carries on)
          voices    List the installed voices
          stop      Stop what is being spoken

        SPEAK OPTIONS:
          --text <string>       Text to speak (without it, the text is read from stdin)
          --voice <lang>        Language tag of the voice, such as en-US or fr-FR.
                                Without it the language is chosen from the text (Chinese
                                when it contains Chinese characters, otherwise en-US) and
                                the voice is the one picked for that language in Senko's
                                speech settings, else the system's voice for it
          --rate <0.0-1.0>      Speaking rate, from slowest to fastest
          --pitch <0.5-2.0>     Pitch of the voice
          --volume <0.0-1.0>    Loudness

          Rate, pitch and volume default to the values saved in Senko's speech
          settings; only when none is saved, to 0.5, 1.0 and 1.0. A value outside its
          range is pulled to the nearest end.

        VOICES OPTIONS:
          --language <prefix>   Only voices whose language starts with this, such as en
          --quality <level>     Only voices of this quality: default, enhanced or premium

        OPTIONS FOR EVERY COMMAND:
          --help, -h            Print this help and exit with status 0; runs nothing else
          --compact             Print the JSON on one line, not indented with sorted keys
          -q, --quiet           Print only "data" ({} if none); on failure only "error"

        EXAMPLES:
          apple-speak speak --text "The download has finished"
          echo "Dinner is ready" | apple-speak speak
          apple-speak speak --text "Good morning" --voice en-GB --rate 0.4
          apple-speak voices --language en
          apple-speak voices --language en --quality premium
          apple-speak stop

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        switch call.subcommand {
        case "speak": return speak(call)
        case "voices": return voices(call)
        case "stop":
            // Same serial queue as speak, so a stop issued while a speak is still
            // configuring its session runs after that setup. Synchronous so we
            // don't report "stopped" before the synthesizer is told to stop.
            Speech.queue.sync { _ = Speech.synthesizer.stopSpeaking(at: .immediate) }
            return call.ok("stop", ["status": "stopped"])
        case nil:
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        case let other?:
            _ = call.help(help)
            return call.usage(other, "Unknown command '\(other)'. Valid commands: speak, stop, voices. Use --help for details.")
        }
    }

    private static func speak(_ call: NativeToolCall) -> Int32 {
        guard let text = call.value("--text") ?? call.readStdin(), !text.isEmpty else {
            _ = call.help(help)
            return call.usage("speak", "No text provided. Use --text or pipe text via stdin.")
        }

        // User settings (same keys as BackgroundKeepAliveManager); CLI options override them.
        let defaults = UserDefaults.standard
        // --rate is 0-1 normalized and mapped onto the utterance range; the saved rate is already in it.
        let rate = call.value("--rate").map {
            AVSpeechUtteranceMinimumSpeechRate
                + clamp(floatValue($0), 0, 1) * (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate)
        } ?? savedFloat(defaults, "speechRate") ?? AVSpeechUtteranceDefaultSpeechRate
        let pitch = call.value("--pitch").map { clamp(floatValue($0), 0.5, 2) } ?? savedFloat(defaults, "speechPitch") ?? 1
        let volume = call.value("--volume").map { clamp(floatValue($0), 0, 1) } ?? savedFloat(defaults, "speechVolume") ?? 1

        // --voice wins; otherwise detect the language and use the user's voice for it.
        let voiceArgument = call.value("--voice")
        let language = voiceArgument ?? detectLanguage(text)
        let voice = voiceArgument.map { AVSpeechSynthesisVoice(language: $0) } ?? preferredVoice(language)

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = rate
        utterance.pitchMultiplier = pitch
        utterance.volume = volume

        // The local reference keeps this invocation's delegate alive for the whole
        // command; it is published to the synthesizer only on `Speech.queue`.
        let delegate = SpeechDelegate()
        // Session setup and speak run on a serial queue, not main: setCategory and
        // setActive wait on mediaserverd over XPC, and a slow daemon on the main
        // thread trips the scene-update watchdog. Serial keeps category → active →
        // speak ordered across invocations; the wait below sequences the command.
        nonisolated(unsafe) let pending = utterance
        Speech.queue.async {
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
            } catch {
                NSLog("apple-speak: failed to set audio session category: %@", error as NSError)
            }
            do {
                try session.setActive(true)
            } catch {
                NSLog("apple-speak: failed to activate audio session: %@", error as NSError)
            }
            Speech.publish(delegate)
            Speech.synthesizer.speak(pending)
        }

        let finished = delegate.semaphore.wait(timeout: .now() + 60) == .success
        let length = (text as NSString).length
        let shown = length > 100 ? (text as NSString).substring(to: 100) + "..." : text
        return call.ok("speak", [
            "text": shown,
            "voice": voice?.language ?? language,
            "rate": rate,
            "characters": length,
            "status": finished ? "completed" : "timeout",
        ] as [String: Any])
    }

    private static func voices(_ call: NativeToolCall) -> Int32 {
        let languageFilter = call.value("--language")
        let qualityFilter = call.value("--quality")
        var items: [[String: Any]] = []
        for voice in AVSpeechSynthesisVoice.speechVoices() {
            if let languageFilter, !voice.language.hasPrefix(languageFilter) { continue }
            let quality = switch voice.quality {
            case .enhanced: "enhanced"
            case .premium: "premium"
            default: "default"
            }
            if let qualityFilter, quality != qualityFilter { continue }
            let gender = switch voice.gender {
            case .male: "male"
            case .female: "female"
            default: "unspecified"
            }
            items.append(["id": voice.identifier, "name": voice.name, "language": voice.language,
                          "quality": quality, "gender": gender])
        }
        return call.ok("voices", ["voices": items, "count": items.count])
    }

    /// "zh-CN" when the text has Chinese characters, otherwise "en-US".
    private static func detectLanguage(_ text: String) -> String {
        text.range(of: "\\p{Han}", options: .regularExpression) != nil ? "zh-CN" : "en-US"
    }

    /// The voice the user picked for the language (speechVoiceZh / speechVoiceEn),
    /// else the system default for it.
    private static func preferredVoice(_ language: String) -> AVSpeechSynthesisVoice? {
        let key = language.hasPrefix("zh") ? "speechVoiceZh" : "speechVoiceEn"
        if let identifier = UserDefaults.standard.string(forKey: key), !identifier.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            return voice
        }
        return AVSpeechSynthesisVoice(language: language)
    }

    private static func savedFloat(_ defaults: UserDefaults, _ key: String) -> Float? {
        switch defaults.object(forKey: key) {
        case let number as NSNumber: number.floatValue
        case let text as String: floatValue(text)
        default: nil
        }
    }

    /// `-[NSString floatValue]`: leading number or 0.
    private static func floatValue(_ text: String) -> Float { (text as NSString).floatValue }

    private static func clamp(_ value: Float, _ low: Float, _ high: Float) -> Float { fmaxf(low, fminf(high, value)) }
}

/// The shared synthesizer and the queue that owns every synthesizer and audio
/// session call.
private enum Speech {
    static let synthesizer = AVSpeechSynthesizer()
    static let queue = DispatchQueue(label: "com.usesenko.speakoffload.session")

    // The synthesizer holds its delegate unsafely, and a callback for the previous
    // utterance may still be in flight, so the outgoing delegate is retired one
    // generation instead of released. Only touched on `queue`, which orders the
    // release against every other synthesizer access.
    nonisolated(unsafe) private static var active: SpeechDelegate?
    nonisolated(unsafe) private static var retired: SpeechDelegate?

    /// Call on `queue`.
    static func publish(_ delegate: SpeechDelegate) {
        retired = active
        active = delegate
        synthesizer.delegate = delegate
    }
}

private final class SpeechDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        semaphore.signal()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        semaphore.signal()
    }
}
