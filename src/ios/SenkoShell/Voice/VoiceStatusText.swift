import Foundation

/// The words under the voice panel's controls. Each comes from the catalog.
enum VoiceStatusText {
    struct Input {
        var waitingForReply = false
        var replyPaused = false
        var synthesizing = false
        var speaking = false
        var permissionDenied = false
        var startError: String?
        /// `startError` is the interruption notice, which reads as itself, not as a failed start.
        var interrupted = false
        var editing = false
        /// Words are on their way to the recognizer, or the panel waits for them before listening or editing.
        var transcribing = false
        var state = VoiceInputViewModel.State.waiting
        var hasTranscript = false
    }

    static func label(_ input: Input) -> String {
        if input.waitingForReply {
            if input.replyPaused { return AppLocalized("Reply paused") }
            if input.synthesizing { return AppLocalized("Getting the reply ready") }
            if input.speaking { return AppLocalized("Senko is speaking") }
            return AppLocalized("Senko is thinking")
        }
        if input.permissionDenied { return AppLocalized("Microphone access is off") }
        if let error = input.startError {
            return input.interrupted ? error : AppLocalized("Microphone didn't start: \(error)")
        }
        if input.editing { return AppLocalized("Tap the mic to keep dictating") }
        if input.transcribing, input.state != .recording { return AppLocalized("Transcribing…") }
        switch input.state {
        case .recording: return AppLocalized("Listening…")
        case .result: return AppLocalized("Ready to send")
        case .waiting: return input.hasTranscript ? AppLocalized("Ready to send") : AppLocalized("Ready")
        }
    }

    /// The error line: what failed, and the seconds left when an automatic retry is coming.
    static func errorLine(error: String?, retryCountdown: Int?, canRetry: Bool) -> String? {
        if let retryCountdown {
            let waiting = AppLocalized("Trying again in \(retryCountdown) s")
            return error.map { "\($0) · \(waiting)" } ?? waiting
        }
        return error ?? (canRetry ? AppLocalized("Some of what you said wasn't transcribed") : nil)
    }

    /// The transcript and the live caption after it, skipping whichever is empty.
    static func visibleTranscript(_ transcript: String, caption: String) -> String {
        [transcript, caption].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
