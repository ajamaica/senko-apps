import AVFoundation
import Foundation

/// What a chat exposes to the controller that reads its replies aloud.
///
/// The published flags stay on the chat so views keep observing them there;
/// the controller reads and writes them through this protocol. The chat is
/// also what registers with `VoiceOutputState`, so the global capsule's
/// actions reach it.
@MainActor
protocol ReplySpeechHost: SpeechControlling {
    var sessionId: String? { get }
    /// True when an audio workspace plays the replies itself.
    var usesExternalSpeechPlayback: Bool { get }
    /// The global read-replies switch.
    var speakEnabled: Bool { get set }
    var isReadingAloud: Bool { get set }
    var speechPaused: Bool { get set }
    var speechSpeed: Float { get set }
}

/// Reads one chat's replies aloud, on the System synthesizer or the cloud
/// TTS queue.
///
/// Engine choice is fixed per reply, so a provider change mid-reply can't
/// leave two engines speaking. Stopping is scoped to this chat where it can
/// be: the cloud queue is shared by every open chat, and one chat starting a
/// reply must not drop another's speech.
@MainActor
final class ReplySpeechController {

    private weak var host: (any ReplySpeechHost)?
    private let synthesizer = AVSpeechSynthesizer()
    private lazy var finishDelegate: SpeechFinishedDelegate = {
        let delegate = SpeechFinishedDelegate()
        delegate.onIdle = { [weak self] in self?.finishIfIdle() }
        return delegate
    }()

    /// The engine this reply uses, decided on first use: true for cloud TTS.
    private var replyEngineIsCloud: Bool?

    /// Set once this turn (one send, across every agent-loop iteration) has
    /// cleared the previous turn's speech. Per turn, not per iteration:
    /// clearing on each iteration cut off the previous iteration mid-sentence.
    private var clearedPreviousTurn = false

    init(host: any ReplySpeechHost) {
        self.host = host
    }

    // MARK: Turn lifecycle

    /// A new send: pick the engine afresh and arm the one-time clear. The
    /// previous reply keeps playing until the new one has text.
    func beginTurn() {
        replyEngineIsCloud = nil
        clearedPreviousTurn = false
    }

    /// On the turn's first text: drop what this chat still has queued.
    func clearPreviousTurnOnce() {
        guard !clearedPreviousTurn else { return }
        clearedPreviousTurn = true
        stopForThisSession()
    }

    // MARK: Engine

    /// True when a cloud TTS model is selected rather than the System voice.
    /// The first read in a reply fixes the choice for the rest of it.
    var usesCloudEngine: Bool {
        if let chosen = replyEngineIsCloud { return chosen }
        let cloud = !(VoiceProviderResolver.outputProvider(sessionId: host?.sessionId) is SystemVoiceProvider)
        replyEngineIsCloud = cloud
        return cloud
    }

    /// Reply audio is allowed: read-replies on and not muted, no workspace
    /// playing it instead, and the mic not capturing (no echo, no session
    /// fight).
    private var canSpeakNow: Bool {
        guard let host else { return false }
        return !host.usesExternalSpeechPlayback && VoiceOutputState.shared.canPlay && !VoiceModePreference.shared.isCapturing
    }

    /// Declares the reply-TTS audio intent: the coordinator applies the
    /// playback profile (audible on silent, ducking others) in full, instead
    /// of inheriting the keep-alive track's mix-with-others profile.
    static func beginPlaybackSession() {
        AudioSessionCoordinator.shared.begin(.replyTTS)
    }

    // MARK: Speaking

    /// Queues `rawText` after whatever is already speaking.
    func enqueue(_ rawText: String) {
        let text = VoiceTextSanitizer.sanitize(rawText)
        guard canSpeakNow, !text.isEmpty else {
            VoiceLog.log("speakQueued SKIP — speakEnabled=\(host?.speakEnabled ?? false) isCapturing=\(AudioSessionCoordinator.shared.isCapturing) empty=\(text.isEmpty)")
            return
        }
        play(text, interrupting: false)
    }

    /// Speaks `rawText` now, cutting off the current System utterance. The
    /// "Read Selection" action is its only caller, so a temporary mute is
    /// lifted first.
    func speakNow(_ rawText: String) {
        let text = VoiceTextSanitizer.sanitize(rawText)
        liftMuteForExplicitRequest()
        guard canSpeakNow, !text.isEmpty else { return }
        play(text, interrupting: true)
    }

    private func play(_ text: String, interrupting: Bool) {
        markReading(registerActive: true)
        Self.beginPlaybackSession()
        if usesCloudEngine {
            VoiceOutputPlayer.shared.enqueue(text, sessionId: host?.sessionId ?? "")
            return
        }
        if BackgroundKeepAliveManager.shared.backgroundSpeakEnabled {
            BackgroundKeepAliveManager.shared.stopSilentAudio()
        }
        synthesizer.delegate = finishDelegate
        if interrupting, synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .word)
        }
        // The synthesizer queues successive utterances itself.
        synthesizer.speak(utterance(for: text))
    }

    /// Reads a whole reply from the start, replacing what this chat is
    /// playing. Turns read-replies on and lifts a temporary mute, because the
    /// user asked for it. The caller disables this while the reply streams.
    func readFromStart(_ message: ChatMessage) {
        // Only what the reply says: thinking, notes and tool output are not read.
        let fullText = message.blocks.filter { $0.kind == .text }.map(\.content)
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullText.isEmpty, let host else { return }

        stopForThisSession()
        if !host.speakEnabled {
            host.speakEnabled = true
            VoiceOutputPreferences.isEnabled = true
        }
        // [T-readaloud-menu-force-unmute] `canSpeakNow` folds in the mute, so
        // enabling alone left every queued unit silently dropped.
        liftMuteForExplicitRequest()
        host.isReadingAloud = true
        for unit in SpeechSegmenter.segments(of: fullText) { enqueue(unit) }
    }

    /// [T-readaloud-menu-force-unmute] Clears the temporary mute for an
    /// explicit read-aloud request. Mute silences automatic reply speech; it
    /// shouldn't veto a tap on "read this". `isEnabled` is left alone, so a
    /// user who switched read-replies off stays off. Same as
    /// `SelectableMarkdownView.activateReadAloudState()`.
    private func liftMuteForExplicitRequest() {
        // Checked first: assigning an unchanged value would still run the property's observers.
        guard VoiceOutputState.shared.isMuted else { return }
        VoiceLog.log("explicit read request — clearing the temporary mute")
        VoiceOutputState.shared.isMuted = false
    }

    private func utterance(for text: String) -> AVSpeechUtterance {
        let keepAlive = BackgroundKeepAliveManager.shared
        let utterance = AVSpeechUtterance(string: text)
        // A System voice the user picked is used for every language; without
        // one, the voice follows the text's language as it always has.
        if let voiceId = VoiceProviderResolver.resolvedSystemOutputVoiceId(),
           let picked = AVSpeechSynthesisVoice(identifier: voiceId) {
            utterance.voice = picked
        } else {
            let language = text.range(of: #"\p{Han}"#, options: .regularExpression) != nil ? "zh-CN" : "en-US"
            utterance.voice = keepAlive.voiceForLanguage(language)
        }
        let rate = keepAlive.speechRate * VoiceOutputPreferences.speedMultiplier
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, rate))
        utterance.pitchMultiplier = SystemVoicePreferences.pitch
        utterance.volume = SystemVoicePreferences.volume
        return utterance
    }

    // MARK: Dynamic TTS window

    /// Speaks what is ready of `buffer` and returns the rest to keep
    /// buffering.
    ///
    /// The System engine speaks each batch as it comes. For cloud TTS:
    ///   * when nothing is playing, the first batch goes at once (latency);
    ///   * otherwise text waits until it reaches the player's recommended
    ///     size, which grows with buffered audio;
    ///   * an eligible batch is cut on a paragraph if one fits, so a paragraph
    ///     is one request and one timbre, else on a sentence
    ///     (`SpeechSegmenter.coherentCutIndex`);
    ///   * `force` (stream end, a tool starting) sends everything.
    /// Read-replies is checked live, so turning it off mid-reply drops the
    /// rest.
    func feed(_ buffer: String, force: Bool) -> String {
        let pending = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pending.isEmpty else { return "" }
        guard canSpeakNow else {
            VoiceLog.log("feedDynamicTTS DROP — read-replies off (speakEnabled=\(host?.speakEnabled ?? false) capturing=\(VoiceModePreference.shared.isCapturing))")
            return ""
        }
        guard usesCloudEngine else {
            enqueue(pending)
            return ""
        }

        let player = VoiceOutputPlayer.shared
        let minChars = player.recommendedMinChars
        let idle = !player.hasPendingAudio
        if force {
            VoiceLog.log("dyn-window FLUSH(force) len=\(pending.count)")
            enqueue(pending)
            return ""
        }
        guard idle || pending.count >= minChars else {
            VoiceLog.log("dyn-window HOLD len=\(pending.count) < minChars=\(minChars)")
            return pending
        }

        let cut = SpeechSegmenter.coherentCutIndex(in: pending, minChars: idle ? 1 : minChars, maxChars: VoiceOutputPlayer.maxBatchChars)
        let batch = pending[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = pending[cut...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !batch.isEmpty else {
            VoiceLog.log("dyn-window HOLD(no-boundary) len=\(pending.count)")
            return pending
        }
        VoiceLog.log("dyn-window FLUSH len=\(batch.count) (of \(pending.count)) minChars=\(minChars) idle=\(idle) leftover=\(rest.count)")
        enqueue(batch)
        return rest
    }

    // MARK: Playback controls

    func setSpeed(_ speed: Float) {
        VoiceOutputPreferences.speedMultiplier = speed
        host?.speechSpeed = speed
        // Cloud audio re-rates while playing; a System utterance already
        // queued keeps its rate, and the next one picks it up.
        VoiceOutputPlayer.shared.setRate(speed)
        syncToGlobal()
    }

    /// The next speed step, wrapping around.
    func nextSpeed() {
        let steps = VoiceOutputPreferences.speedSteps
        let current = steps.firstIndex(of: VoiceOutputPreferences.speedMultiplier) ?? 0
        setSpeed(steps[(current + 1) % steps.count])
    }

    /// Pauses or resumes both engines.
    func togglePause() {
        guard let host else { return }
        if host.speechPaused {
            if synthesizer.isPaused { synthesizer.continueSpeaking() }
            VoiceOutputPlayer.shared.resume()
        } else {
            if synthesizer.isSpeaking { synthesizer.pauseSpeaking(at: .word) }
            VoiceOutputPlayer.shared.pause()
        }
        host.speechPaused.toggle()
        syncToGlobal()
    }

    /// Stops everything, on every chat's queue, and ends the reply-TTS
    /// audio intent.
    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        VoiceOutputPlayer.shared.stopAll()
        markStopped()
        AudioSessionCoordinator.shared.end(.replyTTS)
        syncToGlobal()
    }

    /// Stops this chat's speech only: its units leave the shared cloud queue,
    /// other chats' stay. The System synthesizer has no per-chat queue and
    /// stops outright.
    func stopForThisSession() {
        synthesizer.stopSpeaking(at: .immediate)
        VoiceOutputPlayer.shared.stopSession(host?.sessionId ?? "")
        markStopped()
        if !usesCloudEngine {
            // The System engine shares the intent with no one. The cloud
            // player ends it itself once its whole queue is idle; ending it
            // here would cut another chat's audio.
            AudioSessionCoordinator.shared.end(.replyTTS)
        }
        syncToGlobal()
    }

    /// Turns read-replies off and stops, optionally resetting the speed.
    func disable(resetSpeed: Bool) {
        stop()
        host?.speakEnabled = false
        VoiceOutputPreferences.isEnabled = false
        if resetSpeed {
            VoiceOutputPreferences.speedMultiplier = 1.0
            host?.speechSpeed = 1.0
        }
    }

    /// A media attachment took the audio session. The coordinator already
    /// stopped the cloud queue; this stops the System voice, without resuming.
    func handlePreemption() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        host?.isReadingAloud = false
        host?.speechPaused = false
    }

    /// Clears the reading state once neither engine has anything left.
    func finishIfIdle() {
        guard !synthesizer.isSpeaking, !synthesizer.isPaused,
              !VoiceOutputPlayer.shared.isPlaying, !VoiceOutputPlayer.shared.isSynthesizing,
              let host else { return }
        host.isReadingAloud = false
        host.speechPaused = false
        if VoiceOutputState.shared.activeController === host { syncToGlobal() }
    }

    // MARK: Global state

    /// Mirrors this chat's reading state to `VoiceOutputState` for the
    /// home-screen capsule, optionally making this chat the one its actions
    /// reach.
    func syncToGlobal(registerActive: Bool = false) {
        guard let host else { return }
        if registerActive { VoiceOutputState.shared.registerActive(host) }
        VoiceOutputState.shared.syncState(reading: host.isReadingAloud, paused: host.speechPaused, speed: host.speechSpeed)
    }

    private func markReading(registerActive: Bool) {
        host?.isReadingAloud = true
        syncToGlobal(registerActive: registerActive)
    }

    private func markStopped() {
        host?.speechPaused = false
        host?.isReadingAloud = false
    }
}
