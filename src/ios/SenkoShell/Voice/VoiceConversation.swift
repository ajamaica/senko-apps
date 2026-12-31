import Combine
import Foundation

/// What a conversation does to reply speech. Only a conversation may write it: plain dictation never does.
@MainActor
protocol VoiceConversationOutput: AnyObject {
    func prepareForConversation()
    func muteReplies()
}

@MainActor
final class SharedVoiceConversationOutput: VoiceConversationOutput {
    nonisolated init() {}

    func prepareForConversation() {
        let output = VoiceOutputState.shared
        if output.isMuted { output.isMuted = false }
        if !output.isEnabled { output.isEnabled = true }
    }

    func muteReplies() { VoiceOutputState.shared.isMuted = true }
}

/// Turn-taking in the voice panel: listen, send what was said, wait for the reply to finish, listen again.
/// The panel feeds it `Context`; the capture itself stays in the view model.
@MainActor
final class VoiceConversation: ObservableObject {
    struct Context: Equatable {
        var assistantBusy = false
        var assistantError: String?
        var sceneActive = true
        /// The chat's browser covers the chat: what is said there is not for Senko.
        var browserOpen = false
        var inputIsEmpty = true
        var outputIdle = true
        /// The `voice.conversational` setting.
        var conversationSetting = true
        /// The host gave a send closure. Office does not, so it only ever dictates.
        var hostCanSend = false
    }

    enum CaptureAction: Equatable { case pause, finish, pauseAndMute, voiceTap, listenAfterTranscription }

    static let relistenDelay: TimeInterval = 0.9
    /// A capture that ended with nothing to send listens again after this blip.
    static let quietRelistenDelay: TimeInterval = 0.3
    /// Quiet ends in a row that relisten before the conversation pauses instead.
    static let maxQuietRelistens = 2
    /// A send that hasn't started a reply by then started none, and the conversation pauses.
    static let replyWatchdogDelay: TimeInterval = 5

    @Published private(set) var isRunning = false
    @Published private(set) var isWaitingForReply = false

    private(set) var context = Context()
    private var replyStarted = false
    private var relistenTask: Task<Void, Never>?
    private var quietRelistenTask: Task<Void, Never>?
    private var replyWatchdog: Task<Void, Never>?
    private var quietRelistens = 0
    /// The draft when the turn began, before anything was heard; nil when no turn did.
    private var draftBeforeTurn: String?
    private var events: AnyCancellable?
    private let input: VoiceInputViewModel
    private let output: any VoiceConversationOutput
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    init(input: VoiceInputViewModel, output: any VoiceConversationOutput = SharedVoiceConversationOutput(),
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.input = input
        self.output = output
        self.sleep = sleep
        events = input.captureEvents.sink { [weak self] in self?.captureEvent($0) }
    }

    /// Conversation mode applies only where a turn can actually be sent.
    var isConversational: Bool { context.conversationSetting && context.hostCanSend }

    static func captureAction(transcribing: Bool, recording: Bool, conversational: Bool, running: Bool) -> CaptureAction {
        // Plain dictation keeps the words on their way and listens again once they land.
        if transcribing, !recording { return conversational ? .pause : .listenAfterTranscription }
        if !conversational, recording { return .finish }
        if running || recording { return .pauseAndMute }
        return .voiceTap
    }

    func update(_ new: Context) {
        let old = context
        context = new
        if isRunning, new.conversationSetting != old.conversationSetting || !new.hostCanSend { pause() }
        if isRunning, new.browserOpen { pause() }
        if new.assistantBusy, isWaitingForReply {
            replyStarted = true
            cancelReplyWatchdog()
        }
        if new.assistantError != nil, new.assistantError != old.assistantError, isWaitingForReply { pause() }
        // A permission prompt makes the scene inactive too; the capture it serves is still wanted.
        if old.sceneActive, !new.sceneActive, !input.isRequestingPermission {
            // Plain dictation's queued listen or edit must not act while the person is away.
            input.dropQueuedAction()
            if isRunning { pause() }
        }
        evaluateRelisten()
    }

    // MARK: Taps

    func captureButtonTapped() {
        // Editing has stopped the mic and the label invites a tap: end it, then take the turn as usual.
        if input.isEditingTranscript {
            input.endEditing(resume: false)
            voiceTap()
            return
        }
        switch Self.captureAction(transcribing: input.isTranscribing, recording: input.state == .recording,
                                  conversational: isConversational, running: isRunning) {
        case .pause: pause()
        case .finish: input.handleMainButtonTap()
        case .pauseAndMute:
            pause()
            output.muteReplies()
        case .voiceTap: voiceTap()
        case .listenAfterTranscription: input.run(afterTranscription: .listen)
        }
    }

    func voiceTap() {
        quietRelistens = 0
        if input.state == .recording {
            input.handleMainButtonTap()
        } else if isConversational {
            startCapture()
        } else {
            input.handleMainButtonTap()
        }
    }

    /// A conversation pauses for editing. Plain dictation keeps its words: the editor opens once they land.
    func beginEditing() {
        guard isConversational else {
            if input.state == .recording || input.isTranscribing {
                input.run(afterTranscription: .edit)
            } else {
                input.beginEditing()
            }
            return
        }
        pause()
        input.beginEditing()
    }

    /// Before the settings sheet: a conversation pauses; plain dictation stops the mic and keeps every word.
    /// A tap's queued listen is dropped too, so the mic can't start behind the sheet when the words land.
    func holdForSettings() {
        if isConversational {
            pause()
        } else {
            input.dropQueuedAction()
            input.finishListening()
        }
    }

    /// Stops the turn. It does not mute: only the capture button's pause does.
    func pause() {
        cancelTimers()
        isRunning = false
        isWaitingForReply = false
        replyStarted = false
        input.cancelTranscription()
        input.stopListening()
        input.conversationalCapture = false
    }

    /// The panel is going away while another one drives the view model: drop only this controller's turn.
    func detach() {
        cancelTimers()
        isRunning = false
        isWaitingForReply = false
        replyStarted = false
    }

    private func cancelTimers() {
        relistenTask?.cancel()
        relistenTask = nil
        quietRelistenTask?.cancel()
        quietRelistenTask = nil
        cancelReplyWatchdog()
        quietRelistens = 0
    }

    // MARK: From the view model

    func captureEvent(_ event: VoiceInputViewModel.CaptureEvent) {
        switch event {
        case .startRefused, .startFailed, .interrupted, .transcriptionFailed:
            if isRunning { pause() }
        case .endedWithoutUtterance(let reason):
            captureEndedQuietly(reason)
        }
    }

    /// Nothing was sent, so no reply will bring the mic back. A blip listens again, a few times in a row at most;
    /// nobody speaking until the idle timer ends the turn.
    private func captureEndedQuietly(_ reason: VoiceInputViewModel.NoUtteranceReason) {
        guard isRunning, !isWaitingForReply else { return }
        guard reason != .idle, quietRelistens < Self.maxQuietRelistens else {
            pause()
            return
        }
        quietRelistens += 1
        quietRelistenTask?.cancel()
        let sleep = sleep
        quietRelistenTask = Task { [weak self] in
            do { try await sleep(Self.quietRelistenDelay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.quietRelistenDelayEnded()
        }
    }

    private func quietRelistenDelayEnded() {
        quietRelistenTask = nil
        guard isRunning, !isWaitingForReply, input.state != .recording, !input.isEditingTranscript else { return }
        guard canStart else {
            pause()
            return
        }
        startCapture()
    }

    /// Output changes are held until the mic really runs, so a refused start leaves reply settings as they were.
    func stateChanged(_ state: VoiceInputViewModel.State) {
        if state == .recording, isRunning { output.prepareForConversation() }
    }

    /// `send` returns whether a turn started, or nil when the words were not said to Senko (the browser covers the chat).
    func utteranceFinished(setInput: (String) -> Void, send: ((String) -> Bool?)?) {
        if context.browserOpen { return dropHeard(setInput) }
        let text = input.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConversational, isRunning, !isWaitingForReply, !context.assistantBusy, !input.isEditingTranscript,
              context.sceneActive, !text.isEmpty, let send else { return }
        isWaitingForReply = true
        replyStarted = false
        quietRelistens = 0
        input.stopListening()
        setInput(text)
        let started = send(text)
        guard started == true else {
            pause()
            if started == nil { dropHeard(setInput) }
            return
        }
        startReplyWatchdog()
    }

    /// Takes what this turn heard out of the draft again, or it would go out with the next spoken message.
    private func dropHeard(_ setInput: (String) -> Void) {
        guard let draft = draftBeforeTurn else { return }
        draftBeforeTurn = nil
        input.setTranscript(draft)
        setInput(draft)
    }

    private func startReplyWatchdog() {
        cancelReplyWatchdog()
        let sleep = sleep
        replyWatchdog = Task { [weak self] in
            do { try await sleep(Self.replyWatchdogDelay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.replyWatchdogEnded()
        }
    }

    private func cancelReplyWatchdog() {
        replyWatchdog?.cancel()
        replyWatchdog = nil
    }

    private func replyWatchdogEnded() {
        replyWatchdog = nil
        guard isWaitingForReply, !replyStarted, !context.assistantBusy else { return }
        pause()
    }

    func consumeVoiceEntry(_ mode: VoiceModePreference) {
        guard mode.enteredFromText, context.sceneActive else { return }
        mode.enteredFromText = false
        guard context.inputIsEmpty, !context.assistantBusy, !isRunning, input.state != .recording else { return }
        voiceTap()
    }

    // MARK: Listening again

    private var canStart: Bool { !context.assistantBusy && context.outputIdle && context.sceneActive && !context.browserOpen }

    private func startCapture() {
        guard canStart else { return }
        // A refused start must not leave a turn running with the mic off. Re-read the mic first: Settings may have
        // changed it while this panel was away.
        input.refreshMicrophoneAccess()
        guard !input.permissionDenied else {
            input.handleMainButtonTap()
            return
        }
        isRunning = true
        draftBeforeTurn = input.transcript
        input.conversationalCapture = true
        input.handleMainButtonTap()
    }

    private var shouldRelisten: Bool {
        isRunning && isWaitingForReply && replyStarted && !context.assistantBusy && context.outputIdle
            && context.inputIsEmpty && context.sceneActive
    }

    private func evaluateRelisten() {
        guard shouldRelisten else {
            relistenTask?.cancel()
            relistenTask = nil
            return
        }
        guard relistenTask == nil else { return }
        let sleep = sleep
        relistenTask = Task { [weak self] in
            do { try await sleep(Self.relistenDelay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.relistenDelayEnded()
        }
    }

    private func relistenDelayEnded() {
        relistenTask = nil
        guard shouldRelisten, context.assistantError == nil else { return }
        isWaitingForReply = false
        replyStarted = false
        startCapture()
    }
}
