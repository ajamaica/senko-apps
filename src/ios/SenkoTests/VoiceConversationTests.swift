import XCTest
@testable import Senko

/// Voice spec §8 and G20: turn-taking and the panel's rules, without a view.
@MainActor
final class VoiceConversationTests: XCTestCase {
    private var h: VoiceHarness!
    private var output: RecordingOutput!
    private var conversation: VoiceConversation!
    private var language: SavedVoiceLanguage!
    private var vm: VoiceInputViewModel { h.viewModel }

    override func tearDown() async throws {
        language.restore()
    }

    override func setUp() async throws {
        language = SavedVoiceLanguage()
        h = VoiceHarness()
        output = RecordingOutput()
        let clock = h.clock
        conversation = VoiceConversation(input: h.viewModel, output: output, sleep: { try await clock.sleep($0) })
        conversation.update(chat())
    }

    private func chat(busy: Bool = false, error: String? = nil, active: Bool = true, inputEmpty: Bool = true,
                      outputIdle: Bool = true, setting: Bool = true, canSend: Bool = true) -> VoiceConversation.Context {
        VoiceConversation.Context(assistantBusy: busy, assistantError: error, sceneActive: active, inputIsEmpty: inputEmpty,
                                  outputIdle: outputIdle, conversationSetting: setting, hostCanSend: canSend)
    }

    /// Starts listening and tells the controller the mic runs, as the panel's observation does.
    private func listen() async {
        conversation.voiceTap()
        await voiceTestYield()
        conversation.stateChanged(vm.state)
    }

    /// One utterance sent, with the reply running.
    private func sendUtterance() async {
        await listen()
        vm.setTranscript("hello")
        conversation.utteranceFinished(setInput: { _ in }, send: { _ in true })
        vm.clearAndRearm()
        conversation.update(chat(busy: true))
    }

    // MARK: Bug 8: dictation has no output side effects

    func testAHostWithoutSendIsPlainDictationAndNeverWritesOutput() async {
        conversation.update(chat(canSend: false))
        XCTAssertFalse(conversation.isConversational)
        await listen()
        XCTAssertEqual(vm.state, .recording)
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(vm.conversationalCapture)
        conversation.captureButtonTapped()
        await voiceTestYield()
        XCTAssertFalse(h.engine.isRunning, "a tap finishes dictation")
        XCTAssertEqual(output.prepared, 0)
        XCTAssertEqual(output.mutes, 0)
    }

    func testTheSettingOffAlsoDictates() async {
        conversation.update(chat(setting: false))
        await listen()
        XCTAssertFalse(conversation.isRunning)
        XCTAssertEqual(output.prepared, 0)
    }

    func testRepliesAreOnlyTurnedOnOnceTheMicRuns() async {
        h.access = .denied
        await listen()
        XCTAssertEqual(output.prepared, 0, "a refused start leaves reply settings alone")
        XCTAssertFalse(conversation.isRunning)
        h.access = .granted
        await listen()
        XCTAssertEqual(output.prepared, 1)
        XCTAssertTrue(vm.conversationalCapture)
    }

    // MARK: Bug 1 at the panel

    func testCaptureTapWhileEditingEndsEditingAndListens() async {
        vm.setTranscript("draft")
        conversation.beginEditing()
        conversation.captureButtonTapped()
        await voiceTestYield()
        XCTAssertFalse(vm.isEditingTranscript)
        XCTAssertEqual(vm.state, .recording)
        XCTAssertTrue(conversation.isRunning)
    }

    func testCaptureTapWhileEditingLeavesAnAttemptAlone() async {
        await h.handOff()
        vm.setTranscript("draft")
        vm.beginEditing()
        conversation.captureButtonTapped()
        await voiceTestYield()
        XCTAssertTrue(vm.isTranscribing, "a tap to resume is not a tap to cancel")
    }

    // MARK: Capture matrix

    func testCaptureActions() {
        typealias C = VoiceConversation
        XCTAssertEqual(C.captureAction(transcribing: true, recording: false, conversational: true, running: false), .pause)
        XCTAssertEqual(C.captureAction(transcribing: true, recording: false, conversational: false, running: false),
                       .listenAfterTranscription, "plain dictation keeps the words on their way")
        XCTAssertEqual(C.captureAction(transcribing: true, recording: true, conversational: false, running: false), .finish)
        XCTAssertEqual(C.captureAction(transcribing: false, recording: true, conversational: false, running: false), .finish)
        XCTAssertEqual(C.captureAction(transcribing: false, recording: true, conversational: true, running: true), .pauseAndMute)
        XCTAssertEqual(C.captureAction(transcribing: false, recording: false, conversational: true, running: true), .pauseAndMute)
        XCTAssertEqual(C.captureAction(transcribing: false, recording: false, conversational: true, running: false), .voiceTap)
        XCTAssertEqual(C.captureAction(transcribing: false, recording: false, conversational: false, running: false), .voiceTap)
    }

    func testPauseAlsoMutes() async {
        await listen()
        conversation.captureButtonTapped()
        XCTAssertFalse(conversation.isRunning)
        XCTAssertEqual(output.mutes, 1)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertFalse(vm.conversationalCapture)
    }

    func testOpeningTheBrowserPausesAndKeepsTheMicOff() async {
        await listen()
        var covered = chat()
        covered.browserOpen = true
        conversation.update(covered)
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(output.mutes, 0, "replies still speak later")
        await listen()
        XCTAssertFalse(conversation.isRunning, "nothing starts it behind the page")
        conversation.update(chat())
        XCTAssertFalse(conversation.isRunning, "the person starts it again")
        await listen()
        XCTAssertTrue(conversation.isRunning)
    }

    /// The panel hears of the open browser first, then of the words.
    func testWordsThatLandAfterTheBrowserOpenedDoNotStayInTheDraft() async {
        await listen()
        var covered = chat()
        covered.browserOpen = true
        conversation.update(covered)
        vm.setTranscript("yes, go ahead")
        var draft: String? = "yes, go ahead"
        conversation.utteranceFinished(setInput: { draft = $0 }, send: { _ in XCTFail("sent"); return true })
        XCTAssertEqual(vm.transcript, "")
        XCTAssertEqual(draft, "")
    }

    // MARK: Turns

    func testAFinalUtteranceStopsListeningAndSendsTheTrimmedText() async {
        await listen()
        vm.setTranscript("  hello \n")
        var set: String?
        var sent: String?
        conversation.utteranceFinished(setInput: { set = $0 }, send: { sent = $0; return true })
        XCTAssertEqual(set, "hello")
        XCTAssertEqual(sent, "hello")
        XCTAssertTrue(conversation.isWaitingForReply)
        XCTAssertFalse(h.engine.isRunning)
    }

    func testARefusedSendPauses() async {
        await listen()
        vm.setTranscript("hello")
        conversation.utteranceFinished(setInput: { _ in }, send: { _ in false })
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(conversation.isWaitingForReply)
    }

    func testAnUtteranceIsNotSentWhenItShouldNotBe() async {
        await listen()
        vm.setTranscript("hello")
        var sends = 0
        let send: (String) -> Bool = { _ in sends += 1; return true }
        conversation.update(chat(busy: true))
        conversation.utteranceFinished(setInput: { _ in }, send: send)
        conversation.update(chat())
        vm.setTranscript("   ")
        conversation.utteranceFinished(setInput: { _ in }, send: send)
        vm.setTranscript("hello")
        conversation.utteranceFinished(setInput: { _ in }, send: nil)
        XCTAssertEqual(sends, 0)
    }

    func testListeningResumesAfterTheReplyAndPlayback() async {
        await sendUtterance()
        conversation.update(chat(outputIdle: false))
        await h.clock.advance(2)
        XCTAssertFalse(h.engine.isRunning, "playback is still going")
        conversation.update(chat())
        await voiceTestYield()
        await h.clock.advance(0.5)
        XCTAssertFalse(h.engine.isRunning)
        await h.clock.advance(0.5)
        XCTAssertTrue(h.engine.isRunning)
        XCTAssertFalse(conversation.isWaitingForReply)
    }

    func testRelistenWaitsForAReplyThatActuallyStarted() async {
        await listen()
        vm.setTranscript("hello")
        conversation.utteranceFinished(setInput: { _ in }, send: { _ in true })
        vm.clearAndRearm()
        await h.clock.advance(2)
        XCTAssertFalse(h.engine.isRunning)
    }

    func testRelistenIsCancelledWhenThingsChangeDuringTheDelay() async {
        await sendUtterance()
        conversation.update(chat())
        await h.clock.advance(0.5)
        conversation.update(chat(inputEmpty: false))
        await h.clock.advance(2)
        XCTAssertFalse(h.engine.isRunning, "the person started typing")
        XCTAssertEqual(h.engine.starts, 1)
    }

    func testPausingDuringTheDelayStopsTheRelisten() async {
        await sendUtterance()
        conversation.update(chat())
        conversation.pause()
        await h.clock.advance(2)
        XCTAssertEqual(h.engine.starts, 1)
    }

    func testAnAssistantErrorWhileWaitingPauses() async {
        await sendUtterance()
        conversation.update(chat(error: "boom"))
        XCTAssertFalse(conversation.isRunning)
    }

    func testAStaleAssistantErrorDoesNotPauseTheNextTurn() async {
        conversation.update(chat(error: "old"))
        await listen()
        vm.setTranscript("hello")
        conversation.utteranceFinished(setInput: { _ in }, send: { _ in true })
        conversation.update(chat(busy: true, error: "old"))
        XCTAssertTrue(conversation.isRunning)
    }

    func testCaptureFailuresPauseARunningConversation() async {
        await listen()
        vm.voiceActivityInterrupted()
        XCTAssertFalse(conversation.isRunning)
        await listen()
        XCTAssertTrue(conversation.isRunning)
        h.recognizer.answer(.failure(VoiceProviderError.authError))
        await h.handOff()
        XCTAssertFalse(conversation.isRunning)
    }

    func testACaptureFailureLeavesPlainDictationAlone() async {
        conversation.update(chat(canSend: false))
        await h.handOff()
        h.engine.startError = ConversationStartFailed()
        conversation.voiceTap()
        await voiceTestYield()
        XCTAssertTrue(vm.isTranscribing)
    }

    // MARK: Review pass: a refused start never leaves the turn running

    func testAStillDeniedMicrophoneNeverStartsATurn() async {
        h.access = .denied
        vm.prepare()
        XCTAssertTrue(vm.permissionDenied)
        // Back in voice mode with the mic still off: permissionDenied doesn't change, so no observer would fire.
        conversation.voiceTap()
        await voiceTestYield()
        XCTAssertFalse(conversation.isRunning)
        XCTAssertEqual(h.engine.starts, 0)
        XCTAssertEqual(h.shown, [.micPermissionDenied], "the person is told why")
    }

    func testTheSameStartFailureTwiceStopsTheTurnBothTimes() async {
        h.engine.startError = ConversationStartFailed()
        for _ in 0..<2 {
            conversation.voiceTap()
            await voiceTestYield()
            XCTAssertFalse(conversation.isRunning)
        }
        XCTAssertEqual(h.engine.starts, 2)
        XCTAssertEqual(output.prepared, 0)
    }

    func testAMicrophoneGrantedInSettingsIsReadBeforeStarting() async {
        h.access = .denied
        vm.prepare()
        h.access = .granted
        conversation.voiceTap()
        await voiceTestYield()
        XCTAssertTrue(conversation.isRunning)
        XCTAssertTrue(h.engine.isRunning)
    }

    // MARK: Review pass: quiet ends

    /// A 0.1 s segment, under the conversational gate. The yield lets the relisten start its wait.
    private func quietSegment() async {
        vm.voiceActivityDidStart()
        vm.voiceActivityDidEnd(audioData: VoiceHarness.wav(seconds: 0.1), reason: .silenceDetected)
        await voiceTestYield()
    }

    func testATinySegmentListensAgainWithoutMuting() async {
        await listen()
        await quietSegment()
        XCTAssertFalse(h.engine.isRunning)
        await h.clock.advance(VoiceConversation.quietRelistenDelay + 0.1)
        XCTAssertTrue(conversation.isRunning)
        XCTAssertTrue(h.engine.isRunning, "listening again")
        XCTAssertEqual(h.engine.starts, 2)
        XCTAssertEqual(output.mutes, 0)
    }

    func testQuietEndsInARowPauseWithoutMuting() async {
        await listen()
        for _ in 0..<VoiceConversation.maxQuietRelistens {
            await quietSegment()
            await h.clock.advance(VoiceConversation.quietRelistenDelay + 0.1)
            XCTAssertTrue(h.engine.isRunning)
        }
        await quietSegment()
        await h.clock.advance(1)
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(output.mutes, 0)
        XCTAssertEqual(h.engine.starts, 1 + VoiceConversation.maxQuietRelistens)
    }

    func testAnEmptyRecognitionListensAgain() async {
        await listen()
        h.recognizer.answer(.success(""))
        await h.handOff(seconds: 1, reason: .silenceDetected)
        await voiceTestYield()
        await h.clock.advance(VoiceConversation.quietRelistenDelay + 0.1)
        XCTAssertTrue(conversation.isRunning)
        XCTAssertTrue(h.engine.isRunning)
        XCTAssertEqual(output.mutes, 0)
    }

    func testTheIdleTimeoutPausesWithoutMuting() async {
        await listen()
        await h.clock.advance(vm.idlePauseInterval + 1)
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(output.mutes, 0, "the next tap starts a turn; it doesn't pause and mute")
        XCTAssertEqual(VoiceConversation.captureAction(transcribing: false, recording: false, conversational: true,
                                                       running: conversation.isRunning), .voiceTap)
    }

    func testASentUtteranceResetsTheQuietCount() async {
        await listen()
        await quietSegment()
        await h.clock.advance(VoiceConversation.quietRelistenDelay + 0.1)
        await quietSegment()
        await h.clock.advance(VoiceConversation.quietRelistenDelay + 0.1)
        vm.setTranscript("hello")
        conversation.utteranceFinished(setInput: { _ in }, send: { _ in true })
        vm.clearAndRearm()
        conversation.update(chat(busy: true))
        conversation.update(chat())
        await voiceTestYield()
        await h.clock.advance(1)
        XCTAssertTrue(h.engine.isRunning)
        await quietSegment()
        await h.clock.advance(VoiceConversation.quietRelistenDelay + 0.1)
        XCTAssertTrue(h.engine.isRunning, "a fresh run of quiet ends")
    }

    // MARK: Review pass: a send that starts no reply

    func testASendThatStartsNoReplyPausesWithoutMuting() async {
        await listen()
        vm.setTranscript("/help")
        conversation.utteranceFinished(setInput: { _ in }, send: { _ in true })
        vm.clearAndRearm()
        await voiceTestYield()
        await h.clock.advance(VoiceConversation.replyWatchdogDelay - 0.5)
        XCTAssertTrue(conversation.isWaitingForReply)
        await h.clock.advance(1)
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(conversation.isWaitingForReply)
        XCTAssertEqual(output.mutes, 0)
    }

    func testAReplyThatStartsKeepsTheTurn() async {
        await sendUtterance()
        await h.clock.advance(VoiceConversation.replyWatchdogDelay + 1)
        XCTAssertTrue(conversation.isRunning)
        XCTAssertTrue(conversation.isWaitingForReply)
    }

    // MARK: Review pass: plain dictation keeps its words

    func testAPlainTapWhileTranscribingListensOnceTheWordsLand() async {
        conversation.update(chat(canSend: false))
        await h.handOff()
        conversation.captureButtonTapped()
        await voiceTestYield()
        XCTAssertTrue(vm.isTranscribing, "the tap doesn't cancel")
        XCTAssertEqual(h.engine.starts, 0)
        XCTAssertEqual(VoiceStatusText.label(.init(transcribing: vm.afterTranscription != nil)), AppLocalized("Transcribing…"))
        h.recognizer.finish(.success("first"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "first")
        XCTAssertTrue(h.engine.isRunning)
    }

    func testPlainEditWhileListeningKeepsTheWords() async {
        conversation.update(chat(canSend: false))
        await listen()
        h.engine.flushedAudio = VoiceHarness.wav(seconds: 0.6)
        h.recognizer.answer(.success("said"))
        vm.setTranscript("before")
        conversation.beginEditing()
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "before said")
        XCTAssertTrue(vm.isEditingTranscript)
    }

    func testPlainSettingsFinishesInsteadOfCancelling() async {
        conversation.update(chat(canSend: false))
        await h.handOff()
        await listen()
        conversation.holdForSettings()
        await voiceTestYield()
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertTrue(vm.isTranscribing)
        h.recognizer.finish(.success("kept"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "kept")
    }

    /// Plain dictation with words on their way and a tap queued to listen once they land.
    private func queueListenWhileTranscribing() async {
        conversation.update(chat(canSend: false))
        await h.handOff()
        conversation.captureButtonTapped()
        await voiceTestYield()
        XCTAssertEqual(vm.afterTranscription, .listen)
    }

    func testSettingsDropsAQueuedListenButKeepsTheWords() async {
        await queueListenWhileTranscribing()
        conversation.holdForSettings()
        XCTAssertNil(vm.afterTranscription)
        XCTAssertTrue(vm.isTranscribing, "the words still on their way are kept")
        h.recognizer.finish(.success("kept"))
        await voiceTestYield()
        await h.clock.advance(1)
        XCTAssertEqual(vm.transcript, "kept")
        XCTAssertEqual(h.engine.starts, 0, "no mic behind the settings sheet")
    }

    func testEditReplacesAQueuedListen() async {
        await queueListenWhileTranscribing()
        conversation.beginEditing()
        XCTAssertEqual(vm.afterTranscription, .edit)
        h.recognizer.finish(.success("kept"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "kept")
        XCTAssertTrue(vm.isEditingTranscript)
        XCTAssertEqual(h.engine.starts, 0)
    }

    func testLeavingTheSceneDropsAQueuedListen() async {
        await queueListenWhileTranscribing()
        conversation.update(chat(active: false, canSend: false))
        XCTAssertNil(vm.afterTranscription)
        h.recognizer.finish(.success("kept"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "kept")
        XCTAssertEqual(h.engine.starts, 0)
    }

    func testStoppingDropsAQueuedListen() async {
        await queueListenWhileTranscribing()
        vm.stopListening()
        h.recognizer.finish(.success("kept"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "kept")
        XCTAssertEqual(h.engine.starts, 0)
    }

    func testAFreshStartDropsAQueuedListen() async {
        await queueListenWhileTranscribing()
        vm.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertEqual(h.engine.starts, 1)
        XCTAssertNil(vm.afterTranscription)
        vm.finishListening()
        await voiceTestYield()
        h.recognizer.finish(.success("kept"))
        await voiceTestYield()
        await h.clock.advance(1)
        XCTAssertEqual(h.engine.starts, 1, "the old queued listen doesn't start the mic again")
    }

    func testAConversationStillPausesForSettings() async {
        await h.handOff()
        await listen()
        conversation.holdForSettings()
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(vm.isTranscribing)
        XCTAssertEqual(output.mutes, 0)
    }

    // MARK: Scene

    func testLeavingTheScenePauses() async {
        await listen()
        conversation.update(chat(active: false))
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(h.engine.isRunning)
    }

    func testThePermissionPromptIsNotLeaving() async {
        h.access = .undetermined
        h.holdMicRequest = true
        conversation.voiceTap()
        await voiceTestYield()
        conversation.update(chat(active: false))
        XCTAssertTrue(conversation.isRunning, "the prompt deactivated the scene")
        h.heldMicRequest?.resume(returning: true)
        await voiceTestYield()
        XCTAssertEqual(h.engine.starts, 1)
    }

    func testChangingTheSettingPauses() async {
        await listen()
        conversation.update(chat(setting: false))
        XCTAssertFalse(conversation.isRunning)
        XCTAssertFalse(h.engine.isRunning)
    }

    func testStartNeedsAnIdleAssistantAndOutput() async {
        conversation.update(chat(busy: true))
        conversation.voiceTap()
        conversation.update(chat(outputIdle: false))
        conversation.voiceTap()
        await voiceTestYield()
        XCTAssertEqual(h.engine.starts, 0)
        XCTAssertFalse(conversation.isRunning)
    }

    // MARK: Entry from text

    func testVoiceEntryIsConsumedOnceAndStartsListening() async {
        let mode = VoiceModePreference.shared
        let saved = mode.enteredFromText
        defer { mode.enteredFromText = saved }
        mode.enteredFromText = true
        conversation.consumeVoiceEntry(mode)
        await voiceTestYield()
        XCTAssertFalse(mode.enteredFromText)
        XCTAssertEqual(h.engine.starts, 1)
    }

    func testVoiceEntryWithTextInTheComposerOnlyConsumes() async {
        let mode = VoiceModePreference.shared
        let saved = mode.enteredFromText
        defer { mode.enteredFromText = saved }
        conversation.update(chat(inputEmpty: false))
        mode.enteredFromText = true
        conversation.consumeVoiceEntry(mode)
        await voiceTestYield()
        XCTAssertFalse(mode.enteredFromText)
        XCTAssertEqual(h.engine.starts, 0)
    }

    func testVoiceEntryWaitsForAnActiveScene() {
        let mode = VoiceModePreference.shared
        let saved = mode.enteredFromText
        defer { mode.enteredFromText = saved }
        conversation.update(chat(active: false))
        mode.enteredFromText = true
        conversation.consumeVoiceEntry(mode)
        XCTAssertTrue(mode.enteredFromText)
    }

    func testDetachingLeavesTheViewModelToTheNewPanel() async {
        await listen()
        conversation.detach()
        XCTAssertFalse(conversation.isRunning)
        XCTAssertTrue(h.engine.isRunning)
    }
}

private struct ConversationStartFailed: LocalizedError {
    var errorDescription: String? { "no input" }
}

/// Panel text, paste, correction and the speech menu.
@MainActor
final class VoicePanelRulesTests: XCTestCase {
    // MARK: Bug 10: paste

    private func english(words: Int) -> String { Array(repeating: "word", count: words).joined(separator: " ") }

    func testLongPasteThresholds() {
        XCTAssertTrue(VoiceTextPaste.isLong(english(words: 1_001)))
        XCTAssertFalse(VoiceTextPaste.isLong(english(words: 1_000)))
        XCTAssertTrue(VoiceTextPaste.isLong(String(repeating: "语", count: 1_201)))
        XCTAssertFalse(VoiceTextPaste.isLong(String(repeating: "语", count: 1_200)))
    }

    func testAFailedWriteAppendsInsteadOfHandingOverAMissingFile() {
        XCTAssertEqual(VoiceTextPaste.destination(for: english(words: 1_001), hasFileHandler: true, write: { _ in nil }), .append)
    }

    func testAWrittenFileIsHandedOver() throws {
        let destination = VoiceTextPaste.destination(for: english(words: 1_001), hasFileHandler: true)
        guard case .file(let url) = destination else { return XCTFail("expected a file") }
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNotNil(url.lastPathComponent.wholeMatch(of: /pasted_[0-9a-f]{8}\.txt/))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), english(words: 1_001))
    }

    func testWithoutAFileHandlerLongTextAppendsAndNothingIsWritten() {
        var wrote = false
        let result = VoiceTextPaste.destination(for: english(words: 1_001), hasFileHandler: false, write: { _ in wrote = true; return nil })
        XCTAssertEqual(result, .append)
        XCTAssertFalse(wrote)
    }

    // MARK: Bug 12: countdown in the error line

    func testTheErrorLineFollowsTheCountdown() {
        let five = VoiceStatusText.errorLine(error: "Offline", retryCountdown: 5, canRetry: false)
        let four = VoiceStatusText.errorLine(error: "Offline", retryCountdown: 4, canRetry: false)
        XCTAssertEqual(five, "Offline · " + AppLocalized("Trying again in \(5) s"))
        XCTAssertNotEqual(five, four)
        XCTAssertEqual(VoiceStatusText.errorLine(error: "Offline", retryCountdown: nil, canRetry: false), "Offline")
        XCTAssertNil(VoiceStatusText.errorLine(error: nil, retryCountdown: nil, canRetry: false))
        XCTAssertNotNil(VoiceStatusText.errorLine(error: nil, retryCountdown: nil, canRetry: true), "Retry always has a reason beside it")
        XCTAssertNotNil(VoiceStatusText.errorLine(error: nil, retryCountdown: 2, canRetry: false), "capture cleared the error; the wait still shows")
    }

    // MARK: Bug 9: catalog

    func testStatusStringsAreLocalized() throws {
        let keys = ["Reply paused", "Getting the reply ready", "Senko is speaking", "Senko is thinking", "Transcribing…",
                    "Muted", "Preparing audio", "Reading reply", "Replies on", "Replies off"]
        // Every catalog locale besides English.
        let locales = ["ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]
        for locale in locales {
            let path = try XCTUnwrap(Bundle.main.path(forResource: locale, ofType: "lproj"), locale)
            let bundle = try XCTUnwrap(Bundle(path: path), locale)
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "\u{1}", table: nil)
                XCTAssertNotEqual(value, "\u{1}", "\(key) in \(locale)")
                if locale == "es" { XCTAssertNotEqual(value, key, key) }
            }
        }
    }

    // MARK: Status

    func testReplyStatesComeFirst() {
        var input = VoiceStatusText.Input(waitingForReply: true, permissionDenied: true)
        XCTAssertEqual(VoiceStatusText.label(input), AppLocalized("Senko is thinking"))
        input.speaking = true
        XCTAssertEqual(VoiceStatusText.label(input), AppLocalized("Senko is speaking"))
        input.synthesizing = true
        XCTAssertEqual(VoiceStatusText.label(input), AppLocalized("Getting the reply ready"))
        input.replyPaused = true
        XCTAssertEqual(VoiceStatusText.label(input), AppLocalized("Reply paused"))
    }

    func testIdleLabels() {
        XCTAssertEqual(VoiceStatusText.label(.init()), AppLocalized("Ready"))
        XCTAssertEqual(VoiceStatusText.label(.init(hasTranscript: true)), AppLocalized("Ready to send"))
        XCTAssertEqual(VoiceStatusText.label(.init(state: .recording)), AppLocalized("Listening…"))
        XCTAssertEqual(VoiceStatusText.label(.init(editing: true, state: .result)), AppLocalized("Tap the mic to keep dictating"))
        XCTAssertEqual(VoiceStatusText.label(.init(permissionDenied: true)), AppLocalized("Microphone access is off"))
        XCTAssertEqual(VoiceStatusText.label(.init(transcribing: true)), AppLocalized("Transcribing…"))
        XCTAssertEqual(VoiceStatusText.label(.init(transcribing: true, state: .recording)), AppLocalized("Listening…"))
        XCTAssertEqual(VoiceStatusText.label(.init(startError: "no input")), AppLocalized("Microphone didn't start: \("no input")"))
    }

    func testVisibleTranscriptSkipsEmpties() {
        XCTAssertEqual(VoiceStatusText.visibleTranscript("a", caption: "b"), "a b")
        XCTAssertEqual(VoiceStatusText.visibleTranscript("", caption: "b"), "b")
        XCTAssertEqual(VoiceStatusText.visibleTranscript("a", caption: ""), "a")
        XCTAssertEqual(VoiceStatusText.visibleTranscript("", caption: ""), "")
    }

    // MARK: Speech menu

    func testSpeechStatus() {
        typealias M = ChatSpeechMenu
        XCTAssertEqual(M.status(muted: true, synthesizing: true, reading: true, enabled: true), AppLocalized("Muted"))
        XCTAssertEqual(M.status(muted: false, synthesizing: true, reading: true, enabled: true), AppLocalized("Preparing audio"))
        XCTAssertEqual(M.status(muted: false, synthesizing: false, reading: true, enabled: true), AppLocalized("Reading reply"))
        XCTAssertEqual(M.status(muted: false, synthesizing: false, reading: false, enabled: true), AppLocalized("Replies on"))
        XCTAssertEqual(M.status(muted: false, synthesizing: false, reading: false, enabled: false), AppLocalized("Replies off"))
    }

    func testSpeedLabels() {
        XCTAssertEqual(ChatSpeechMenu.speedLabel(1), "1×")
        XCTAssertEqual(ChatSpeechMenu.speedLabel(1.25), "1.25×")
    }

    // MARK: Keyboard

    private final class CountingWindow: UIWindow {
        var ended = 0
        override func endEditing(_ force: Bool) -> Bool {
            ended += 1
            return true
        }
    }

    func testTheKeyboardIsReleasedInThePanelsOwnWindow() {
        let box = VoiceWindowBox()
        let reader = VoiceWindowReader.ReaderView(box: box)
        let panel = CountingWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let other = CountingWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        panel.addSubview(reader)
        XCTAssertTrue(box.window === panel, "the panel finds the window it is in")
        VoiceKeyboardRelease.perform(on: box.window)
        XCTAssertEqual(panel.ended, 1)
        XCTAssertEqual(other.ended, 0)
        reader.removeFromSuperview()
        XCTAssertNil(box.window)
    }

    func testThePanelDoesNotKeepItsWindowAlive() {
        let box = VoiceWindowBox()
        let reader = VoiceWindowReader.ReaderView(box: box)
        weak var gone: UIWindow?
        autoreleasepool {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
            window.addSubview(reader)
            gone = window
            XCTAssertNotNil(box.window)
        }
        XCTAssertNil(gone, "a closed scene's window is freed")
        XCTAssertNil(box.window)
    }

    // MARK: Correction

    private final class Seen: @unchecked Sendable {
        var transcripts: [String] = []
        var accepted: [VoiceTranscriptCorrector.Result] = []
    }

    @MainActor
    private final class Outcome {
        var applied: String?
        var notices: [VoiceTranscriptCorrector.Notice] = []
    }

    private nonisolated static func fixed(_ text: String) -> VoiceTranscriptCorrector.Result {
        .init(original: text, corrected: "the cat", hasChange: true, summary: "a→b", rejectedReason: nil)
    }

    private func makeCorrector(gate: ScriptedRecognizer, seen: Seen, outcome: Outcome,
                               answer: @escaping @Sendable (String) -> VoiceTranscriptCorrector.Result = fixed) -> VoiceTranscriptCorrector {
        VoiceTranscriptCorrector(engine: .init(
            correct: { transcript, _, _ in
                seen.transcripts.append(transcript)
                _ = try? await gate.transcribe(VoiceRecognitionAudio(data: Data(), language: "", onDevice: nil))
                return answer(transcript)
            },
            recordAccepted: { seen.accepted.append($0) },
            notify: { outcome.notices.append($0) }))
    }

    private func start(_ corrector: VoiceTranscriptCorrector, on viewModel: VoiceInputViewModel, _ outcome: Outcome) async {
        corrector.run(on: viewModel, context: Senko.ConversationContext()) { outcome.applied = $0 }
        await voiceTestYield()
    }

    func testCorrectionSendsTrimmedTextAppliesAndRecords() async {
        let h = VoiceHarness(), gate = ScriptedRecognizer(), seen = Seen(), outcome = Outcome()
        let corrector = makeCorrector(gate: gate, seen: seen, outcome: outcome)
        h.viewModel.setTranscript("  teh cat ")
        await start(corrector, on: h.viewModel, outcome)
        XCTAssertTrue(corrector.isRunning)
        gate.finish(.success(""))
        await voiceTestYield()
        XCTAssertEqual(seen.transcripts, ["teh cat"])
        XCTAssertEqual(outcome.applied, "the cat")
        XCTAssertEqual(seen.accepted.map(\.corrected), ["the cat"])
        XCTAssertFalse(corrector.isRunning)
    }

    func testCorrectionIsDiscardedWhenTheTranscriptChanged() async {
        let h = VoiceHarness(), gate = ScriptedRecognizer(), seen = Seen(), outcome = Outcome()
        let corrector = makeCorrector(gate: gate, seen: seen, outcome: outcome)
        h.viewModel.setTranscript("teh cat")
        await start(corrector, on: h.viewModel, outcome)
        h.viewModel.setTranscript("teh cat sat")
        gate.finish(.success(""))
        await voiceTestYield()
        XCTAssertNil(outcome.applied)
        XCTAssertTrue(seen.accepted.isEmpty)
    }

    func testOnlyWhitespaceChangingDoesNotDiscard() async {
        let h = VoiceHarness(), gate = ScriptedRecognizer(), seen = Seen(), outcome = Outcome()
        let corrector = makeCorrector(gate: gate, seen: seen, outcome: outcome)
        h.viewModel.setTranscript("teh cat")
        await start(corrector, on: h.viewModel, outcome)
        h.viewModel.setTranscript("teh cat ")
        gate.finish(.success(""))
        await voiceTestYield()
        XCTAssertEqual(outcome.applied, "the cat")
    }

    func testCorrectionIsDiscardedWhenEditingStarted() async {
        let h = VoiceHarness(), gate = ScriptedRecognizer(), seen = Seen(), outcome = Outcome()
        let corrector = makeCorrector(gate: gate, seen: seen, outcome: outcome)
        h.viewModel.setTranscript("teh cat")
        await start(corrector, on: h.viewModel, outcome)
        h.viewModel.beginEditing()
        gate.finish(.success(""))
        await voiceTestYield()
        XCTAssertNil(outcome.applied)
    }

    func testCorrectionPublishesNothingAfterCancel() async {
        let h = VoiceHarness(), gate = ScriptedRecognizer(), seen = Seen(), outcome = Outcome()
        let corrector = makeCorrector(gate: gate, seen: seen, outcome: outcome)
        h.viewModel.setTranscript("teh cat")
        await start(corrector, on: h.viewModel, outcome)
        corrector.cancel()
        XCTAssertFalse(corrector.isRunning)
        gate.finish(.success(""))
        await voiceTestYield()
        XCTAssertNil(outcome.applied)
        XCTAssertTrue(outcome.notices.isEmpty)
    }

    func testCorrectionNotices() async {
        for (reason, expected) in [("llm_timeout", VoiceTranscriptCorrector.Notice.failed), ("llm_error:x", .failed),
                                   ("diff_too_large", .nothingToFix)] {
            let h = VoiceHarness(), gate = ScriptedRecognizer(), seen = Seen(), outcome = Outcome()
            gate.answer(.success(""))
            let corrector = makeCorrector(gate: gate, seen: seen, outcome: outcome) {
                .init(original: $0, corrected: $0, hasChange: false, summary: "", rejectedReason: reason)
            }
            h.viewModel.setTranscript("text")
            await start(corrector, on: h.viewModel, outcome)
            XCTAssertEqual(outcome.notices, [expected], reason)
        }
    }

    func testCorrectionSkipsEmptyAndEditing() {
        let h = VoiceHarness(), gate = ScriptedRecognizer(), seen = Seen(), outcome = Outcome()
        let corrector = makeCorrector(gate: gate, seen: seen, outcome: outcome)
        h.viewModel.setTranscript("   ")
        corrector.run(on: h.viewModel, context: Senko.ConversationContext()) { _ in }
        XCTAssertFalse(corrector.isRunning)
        h.viewModel.setTranscript("text")
        h.viewModel.beginEditing()
        corrector.run(on: h.viewModel, context: Senko.ConversationContext()) { _ in }
        XCTAssertFalse(corrector.isRunning)
    }
}
