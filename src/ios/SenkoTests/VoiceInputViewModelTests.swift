import Combine
import XCTest
@testable import Senko

/// A scripted microphone.
@MainActor
final class FakeVoiceEngine: VoiceCaptureEngine {
    weak var delegate: (any VoiceActivityDelegate)?
    var conversationalCapture = false
    var maxSegmentSeconds: Double = 0
    var isRunning = false
    var isSpeaking = false
    var runningDuration: TimeInterval = 0
    var startError: (any Error)?
    var starts = 0
    var stops = 0
    var flushes = 0
    var rawFlushes = 0
    /// What a flush hands over. Like the real engine, it arrives on a later main-queue turn.
    var flushedAudio: Data?
    /// Engine calls and deliveries, in order.
    var log: [String] = []

    func start() throws {
        starts += 1
        log.append("start")
        if let startError { throw startError }
        isRunning = true
    }

    func stop() {
        stops += 1
        log.append("stop")
        isRunning = false
    }

    func flush() {
        flushes += 1
        log.append("flush")
        guard let audio = flushedAudio else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.log.append("deliver")
                self.delegate?.voiceActivityDidEnd(audioData: audio, reason: .manualFlush)
            }
        }
    }

    func flushRawFallback() -> Bool {
        rawFlushes += 1
        return false
    }
}

/// Virtual time: sleepers wait until `advance` passes their deadline.
final class ManualVoiceClock: @unchecked Sendable {
    private struct Sleeper {
        let id: Int
        let deadline: TimeInterval
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private var now: TimeInterval = 0
    private var nextId = 0
    private var sleepers: [Sleeper] = []

    func sleep(_ seconds: TimeInterval) async throws {
        let id = nextSleeperId()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                add(Sleeper(id: id, deadline: currentTime + seconds, continuation: continuation))
            }
        } onCancel: {
            cancel(id)
        }
    }

    private var currentTime: TimeInterval { lock.withLock { now } }

    private var timeToNextSleeper: TimeInterval {
        lock.withLock { () -> TimeInterval in
            guard let next = sleepers.map(\.deadline).min() else { return .infinity }
            return max(0.25, next - now)
        }
    }

    private func nextSleeperId() -> Int {
        lock.withLock {
            nextId += 1
            return nextId
        }
    }

    private func add(_ sleeper: Sleeper) {
        lock.withLock { sleepers.append(sleeper) }
    }

    private func cancel(_ id: Int) {
        let found: Sleeper? = lock.withLock {
            guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
            return sleepers.remove(at: index)
        }
        found?.continuation.resume(throwing: CancellationError())
    }

    /// Moves in small steps, so a timer rescheduled by another one wakes in the same call. `skippingQuietTime` goes
    /// straight to the next waiting timer (or to the end when none waits) instead of stepping through empty time.
    @MainActor
    func advance(_ seconds: TimeInterval, skippingQuietTime: Bool = false) async {
        var left = seconds
        repeat {
            let step = min(left, skippingQuietTime ? timeToNextSleeper : 0.25)
            left -= step
            let due: [Sleeper] = lock.withLock {
                now += step
                let ready = sleepers.filter { $0.deadline <= now + 0.0001 }
                sleepers.removeAll { $0.deadline <= now + 0.0001 }
                return ready
            }
            due.forEach { $0.continuation.resume() }
            await voiceTestYield()
        } while left > 0
    }
}

/// Lets main-actor work and fake recognizers run. Those hop off the main actor, so a loaded machine needs real time.
@MainActor
func voiceTestYield() async {
    for _ in 0..<20 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(25))
    for _ in 0..<20 { await Task.yield() }
}

/// One recognizer whose every call waits for a scripted answer, in order.
final class ScriptedRecognizer: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<String, any Error>] = []
    private var languages: [String] = []
    private var immediate: [Result<String, any Error>] = []

    var callCount: Int { lock.withLock { languages.count } }
    var seenLanguages: [String] { lock.withLock { languages } }

    /// Queues an answer the next call gets without waiting.
    func answer(_ result: Result<String, any Error>) {
        lock.withLock { immediate.append(result) }
    }

    func transcribe(_ audio: VoiceRecognitionAudio) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let next: Result<String, any Error>? = lock.withLock {
                languages.append(audio.language)
                if immediate.isEmpty {
                    waiting.append(continuation)
                    return nil
                }
                return immediate.removeFirst()
            }
            if let next { continuation.resume(with: next) }
        }
    }

    /// Answers the oldest call still waiting.
    func finish(_ result: Result<String, any Error>) {
        let continuation: CheckedContinuation<String, any Error>? = lock.withLock { waiting.isEmpty ? nil : waiting.removeFirst() }
        continuation?.resume(with: result)
    }
}

@MainActor
final class FakeVoiceCaptions: VoiceCaptionSession {
    var appended = 0
    var stopped = false
    func append(pcmData: Data, sampleRate: Double) { appended += 1 }
    func stop() { stopped = true }
}

/// The recognition language is a real default; tests that change it put it back.
@MainActor
final class SavedVoiceLanguage {
    private static let key = "voice.recognition.lastLanguage"
    private let saved = UserDefaults.standard.object(forKey: SavedVoiceLanguage.key)

    func restore() {
        if let saved { UserDefaults.standard.set(saved, forKey: Self.key) } else { UserDefaults.standard.removeObject(forKey: Self.key) }
    }
}

/// Collects a view model's capture events.
@MainActor
final class CaptureEventLog {
    private(set) var events: [VoiceInputViewModel.CaptureEvent] = []
    private var subscription: AnyCancellable?

    init(_ viewModel: VoiceInputViewModel) {
        subscription = viewModel.captureEvents.sink { [weak self] in self?.events.append($0) }
    }
}

/// Builds a view model on fakes and keeps them at hand.
@MainActor
final class VoiceHarness {
    let engine = FakeVoiceEngine()
    let clock = ManualVoiceClock()
    let recognizer = ScriptedRecognizer()
    var routes: [VoiceRecognizerRoute] = []
    var access = VoiceMicrophoneAccess.granted
    var micAnswer = true
    var speechAnswer = true
    var heldMicRequest: CheckedContinuation<Bool, Never>?
    var holdMicRequest = false
    var shown: [VoiceInputFailure] = []
    var edits: [(String, String, String)] = []
    var capturing = false
    var replyStops = 0
    var captions: FakeVoiceCaptions?
    var captionEvents: (@MainActor @Sendable (VoiceCaptionEvent) -> Void)?
    lazy var viewModel = make()

    func make() -> VoiceInputViewModel {
        let engine = engine
        let clock = clock
        let recognizer = recognizer
        let system = VoiceRecognizerRoute(id: "system", isSystem: true, model: nil) {
            { try await recognizer.transcribe($0) }
        }
        return VoiceInputViewModel(dependencies: VoiceInputDependencies(
            makeEngine: { engine },
            microphoneAccess: { [unowned self] in access },
            requestMicrophone: { [unowned self] in
                if holdMicRequest {
                    return await withCheckedContinuation { heldMicRequest = $0 }
                }
                return micAnswer
            },
            requestSpeech: { [unowned self] in speechAnswer },
            ensureProviderGroups: {},
            candidates: { [unowned self] _ in routes },
            systemRoute: { system },
            onDevicePreference: { nil },
            prewarmSystemRecognizer: { _ in },
            stopReplyAudio: { [unowned self] in replyStops += 1 },
            startCaptions: { [unowned self] _, onEvent in
                captionEvents = onEvent
                let session = FakeVoiceCaptions()
                captions = session
                return session
            },
            sleep: { try await clock.sleep($0) },
            showFailure: { [unowned self] in shown.append($0) },
            recordEdit: { [unowned self] in edits.append(($0, $1, $2)) },
            setCapturing: { [unowned self] in capturing = $0 }
        ))
    }

    /// A cloud route answered by `recognizer`-like closures.
    func route(_ id: String, system: Bool = false, _ transcribe: @escaping VoiceRecognizerRoute.Transcribe) -> VoiceRecognizerRoute {
        VoiceRecognizerRoute(id: id, isSystem: system, model: id) { transcribe }
    }

    func startCapturing() async {
        viewModel.handleMainButtonTap()
        await voiceTestYield()
    }

    static func wav(seconds: Double, rate: UInt32 = 16000) -> Data {
        let dataBytes = UInt32((Double(rate) * seconds).rounded()) * 2
        var data = Data("RIFF".utf8)
        func le32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func le16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        le32(36 + dataBytes)
        data.append(Data("WAVEfmt ".utf8))
        le32(16)
        le16(1)
        le16(1)
        le32(rate)
        le32(rate * 2)
        le16(2)
        le16(16)
        data.append(Data("data".utf8))
        le32(dataBytes)
        data.append(Data(count: Int(dataBytes)))
        return data
    }

    /// Hands a long-enough utterance to the recognizer.
    func handOff(seconds: Double = 3, reason: SegmentEndReason = .maxLengthReached) async {
        viewModel.voiceActivityDidEnd(audioData: Self.wav(seconds: seconds), reason: reason)
        await voiceTestYield()
    }
}

private struct StartFailed: LocalizedError {
    var errorDescription: String? { "no input" }
}

private let offline = URLError(.notConnectedToInternet)

/// Voice spec §7, §17.3 G18 and the delta's section 7, on fakes.
@MainActor
final class VoiceInputViewModelTests: XCTestCase {
    private var h: VoiceHarness!
    private var language: SavedVoiceLanguage!
    private var vm: VoiceInputViewModel { h.viewModel }

    override func setUp() async throws {
        language = SavedVoiceLanguage()
        h = VoiceHarness()
    }

    override func tearDown() async throws {
        language.restore()
    }

    // MARK: Bug 1: capture while editing

    func testTappingCaptureWhileEditingEndsEditingAndTheNextSegmentCounts() async {
        vm.setTranscript("draft")
        vm.beginEditing()
        vm.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertFalse(vm.isEditingTranscript)
        XCTAssertEqual(vm.state, .recording)
        h.recognizer.answer(.success("more"))
        await h.handOff()
        XCTAssertEqual(vm.transcript, "draft more")
    }

    // MARK: Bug 2: countdown and a send

    func testSendCancelsTheRetryCountdownAndForgetsTheAudio() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        XCTAssertEqual(vm.retryCountdown, 5)
        vm.clearAndRearm()
        XCTAssertNil(vm.retryCountdown)
        await h.clock.advance(6)
        XCTAssertEqual(h.recognizer.callCount, 1, "no second attempt after the send")
        XCTAssertEqual(vm.transcript, "")
        XCTAssertFalse(vm.canManualRetry)
    }

    func testResetCancelsTheRetryCountdown() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        vm.reset(clearTranscript: false)
        await h.clock.advance(6)
        XCTAssertEqual(h.recognizer.callCount, 1)
        XCTAssertNil(vm.retryCountdown)
    }

    func testAConversationPauseKeepsTheCountdownSoTheWordsStillLand() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        let conversation = VoiceConversation(input: vm, output: RecordingOutput())
        conversation.pause()
        XCTAssertEqual(vm.retryCountdown, 5)
        h.recognizer.answer(.success("kept words"))
        await h.clock.advance(6)
        XCTAssertEqual(vm.transcript, "kept words")
    }

    func testSendClearsTheErrorsOfTheTextItTook() async {
        h.recognizer.answer(.failure(VoiceProviderError.authError))
        await h.handOff()
        h.engine.startError = StartFailed()
        await h.startCapturing()
        XCTAssertNotNil(vm.startError)
        h.recognizer.answer(.failure(VoiceProviderError.authError))
        await h.handOff()
        XCTAssertNotNil(vm.transcribeError)
        XCTAssertNotNil(vm.startError)
        vm.clearAndRearm()
        XCTAssertNil(vm.transcribeError)
        XCTAssertNil(vm.startError)
    }

    func testResetClearsBothErrors() async {
        h.engine.startError = StartFailed()
        await h.startCapturing()
        h.recognizer.answer(.failure(VoiceProviderError.authError))
        await h.handOff()
        XCTAssertNotNil(vm.transcribeError)
        XCTAssertNotNil(vm.startError)
        vm.reset(clearTranscript: false)
        XCTAssertNil(vm.transcribeError)
        XCTAssertNil(vm.startError)
    }

    // MARK: Bug 3: retry state lasts one retry

    func testNextUtteranceAfterASuccessfulRetryGetsItsOwnCountdown() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        h.recognizer.answer(.success("first"))
        await h.clock.advance(6)
        XCTAssertEqual(vm.transcript, "first")
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        XCTAssertEqual(vm.retryCountdown, 5, "not treated as a failed retry")
        XCTAssertFalse(vm.canManualRetry)
    }

    func testCountdownCountsDownThenRetriesOnce() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        var seen: [Int] = [vm.retryCountdown ?? -1]
        for _ in 0..<4 {
            await h.clock.advance(1)
            seen.append(vm.retryCountdown ?? -1)
        }
        XCTAssertEqual(seen, [5, 4, 3, 2, 1])
        h.recognizer.answer(.failure(offline))
        await h.clock.advance(1)
        XCTAssertEqual(h.recognizer.callCount, 2)
        XCTAssertNil(vm.retryCountdown)
        XCTAssertTrue(vm.canManualRetry, "a transient failure on the retry waits for the person")
        h.recognizer.answer(.success("back"))
        vm.manualRetry()
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "back")
        XCTAssertFalse(vm.canManualRetry)
    }

    func testTransientFailuresAreNotToastedButNonTransientOnesForgetTheAudio() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        XCTAssertTrue(h.shown.isEmpty)
        XCTAssertEqual(vm.lastFailure?.logTag, "transcribeFailed")
        h.recognizer.answer(.failure(VoiceProviderError.authError))
        await h.clock.advance(6)
        XCTAssertEqual(h.shown.count, 1)
        XCTAssertFalse(vm.canManualRetry)
    }

    func testRetryFiringDuringEditingWaitsForTheRetryButton() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        vm.beginEditing()
        await h.clock.advance(6)
        XCTAssertEqual(h.recognizer.callCount, 1, "the editor would drop the result")
        XCTAssertTrue(vm.canManualRetry)
        vm.manualRetry()
        await voiceTestYield()
        XCTAssertEqual(h.recognizer.callCount, 1, "not while editing")
        vm.endEditing(resume: false)
        h.recognizer.answer(.success("saved"))
        vm.manualRetry()
        await voiceTestYield()
        XCTAssertEqual(h.recognizer.callCount, 2)
    }

    func testASecondFailedSegmentJoinsTheKeptAudio() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff(seconds: 3)
        h.recognizer.answer(.failure(offline))
        await h.handOff(seconds: 4)
        XCTAssertEqual(vm.retryCountdown, 5, "the running countdown carries on")
        h.recognizer.answer(.success("both"))
        await h.clock.advance(6)
        XCTAssertEqual(h.recognizer.callCount, 3, "one retry covers both segments")
        XCTAssertEqual(vm.transcript, "both")
    }

    func testRetryKeepsTheLanguageTheAudioWasSpokenIn() async {
        vm.language = "es-MX"
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        vm.language = "en-US"
        h.recognizer.answer(.success("hola"))
        await h.clock.advance(6)
        XCTAssertEqual(h.recognizer.seenLanguages, ["es-MX", "es-MX"])
    }

    // MARK: Bug 4: in-flight count per attempt

    func testACancelledAttemptNeverTouchesALaterAttemptsCount() async {
        await h.handOff()
        XCTAssertTrue(vm.isTranscribing)
        vm.cancelTranscription()
        XCTAssertFalse(vm.isTranscribing)
        await h.handOff()
        XCTAssertTrue(vm.isTranscribing)
        h.recognizer.finish(.success("stale"))
        await voiceTestYield()
        XCTAssertTrue(vm.isTranscribing, "the old attempt returned; the new one still runs")
        XCTAssertEqual(vm.transcript, "")
        h.recognizer.finish(.success("fresh"))
        await voiceTestYield()
        XCTAssertFalse(vm.isTranscribing)
        XCTAssertEqual(vm.transcript, "fresh")
    }

    func testACancelledAttemptReportsNothing() async {
        await h.handOff()
        vm.cancelTranscription()
        h.recognizer.finish(.failure(offline))
        await voiceTestYield()
        XCTAssertNil(vm.transcribeError)
        XCTAssertNil(vm.lastFailure)
        XCTAssertNil(vm.retryCountdown)
    }

    // MARK: Bug 5: captions end with their utterance

    private func captionShowing() async {
        await h.startCapturing()
        vm.voiceActivityDidCapture(pcmData: Data(count: 8), sampleRate: 16000)
        h.captionEvents?(.partial("hel"))
        XCTAssertEqual(vm.liveTranscript, "hel")
    }

    func testCaptionStaysWhileARecognizerWorksThenClearsOnSuccess() async {
        await captionShowing()
        await h.handOff(reason: .silenceDetected)
        XCTAssertEqual(vm.liveTranscript, "hel")
        h.recognizer.finish(.success("hello"))
        await voiceTestYield()
        XCTAssertEqual(vm.liveTranscript, "")
    }

    func testCaptionClearsOnFailure() async {
        await captionShowing()
        await h.handOff(reason: .silenceDetected)
        h.recognizer.finish(.failure(VoiceProviderError.authError))
        await voiceTestYield()
        XCTAssertEqual(vm.liveTranscript, "")
    }

    func testCaptionClearsOnEmptyResult() async {
        await captionShowing()
        await h.handOff(reason: .silenceDetected)
        h.recognizer.finish(.success(""))
        await voiceTestYield()
        XCTAssertEqual(vm.liveTranscript, "")
        XCTAssertEqual(vm.lastFailure?.logTag, "noSpeechRecognized")
    }

    func testCaptionClearsWhenTheProviderReportsACancel() async {
        await captionShowing()
        await h.handOff(reason: .silenceDetected)
        h.recognizer.finish(.failure(URLError(.cancelled)))
        await voiceTestYield()
        XCTAssertEqual(vm.liveTranscript, "")
        XCTAssertNil(vm.transcribeError, "a cancel reports nothing")
    }

    func testCaptionClearsWhenASendOvertakesTheAttempt() async {
        await captionShowing()
        await h.handOff(reason: .silenceDetected)
        vm.clearAndRearm()
        XCTAssertEqual(vm.liveTranscript, "")
        h.recognizer.finish(.success("late"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "")
    }

    func testCaptionClearsWhenTheUtteranceIsTooShort() async {
        await captionShowing()
        await h.handOff(seconds: 1, reason: .silenceDetected)
        XCTAssertEqual(vm.liveTranscript, "")
    }

    func testCaptionsStopAfterTheRecognizerEnds() async {
        await captionShowing()
        h.captionEvents?(.ended)
        let session = h.captions
        vm.voiceActivityDidCapture(pcmData: Data(count: 8), sampleRate: 16000)
        XCTAssertEqual(session?.appended, 1, "unavailable for the rest of this capture")
        XCTAssertEqual(vm.liveTranscript, "hel", "the text stays")
    }

    func testAStaleCaptionCallbackIsIgnored() async {
        await captionShowing()
        let old = h.captionEvents
        vm.stopListening()
        old?(.partial("ghost"))
        XCTAssertEqual(vm.liveTranscript, "")
    }

    /// Fails to compile if the delegate's parameter types differ, which a default implementation would otherwise hide:
    /// the view model's method would then never be called and captions would silently stop.
    func testCaptureCallbackIsTheDelegateRequirement() async {
        await h.startCapturing()
        let delegate: any VoiceActivityDelegate = vm
        let capture: (Data, Double) -> Void = delegate.voiceActivityDidCapture(pcmData:sampleRate:)
        capture(Data(count: 8), 16000)
        XCTAssertEqual(h.captions?.appended, 1, "reached through the protocol, not just the concrete method")
    }

    func testCaptionsOnlyRunForTheSystemRecognizer() async {
        h.routes = [h.route("cloud") { _ in "" }]
        vm.refreshInputProvider()
        await h.startCapturing()
        vm.voiceActivityDidCapture(pcmData: Data(count: 8), sampleRate: 16000)
        XCTAssertNil(h.captions)
    }

    // MARK: Bug 6: reset drops pending audio

    func testResetDropsPendingAudioAndTheForceFlush() async {
        await h.handOff(seconds: 1, reason: .manualFlush)
        vm.reset(clearTranscript: false)
        await h.clock.advance(6)
        XCTAssertEqual(h.recognizer.callCount, 0)
    }

    func testPendingAudioIsForceFlushedAfterFiveSeconds() async {
        await h.handOff(seconds: 1, reason: .manualFlush)
        await h.clock.advance(4.5)
        XCTAssertEqual(h.recognizer.callCount, 0)
        await h.clock.advance(1)
        XCTAssertEqual(h.recognizer.callCount, 1)
    }

    func testASegmentArrivingAfterASendIsDropped() async {
        await h.startCapturing()
        vm.clearAndRearm()
        await h.handOff()
        XCTAssertEqual(h.recognizer.callCount, 0)
    }

    func testAnAttemptInFlightAtResetNeverLands() async {
        await h.handOff()
        vm.reset(clearTranscript: false)
        XCTAssertFalse(vm.isTranscribing)
        h.recognizer.finish(.success("hidden"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "")
    }

    // MARK: Bug 7: microphone state refresh

    func testGrantingTheMicrophoneInSettingsClearsTheFlag() async {
        h.access = .denied
        vm.prepare()
        XCTAssertTrue(vm.permissionDenied)
        h.access = .granted
        vm.refreshMicrophoneAccess()
        XCTAssertFalse(vm.permissionDenied)
    }

    func testASceneActivatingRefreshesTheMicrophoneState() async {
        h.access = .denied
        vm.prepare()
        h.access = .granted
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
        await voiceTestYield()
        XCTAssertFalse(vm.permissionDenied)
    }

    // MARK: Bug 11: one report per failure

    func testAFailureWhileEditingShowsOneToast() async {
        await h.handOff()
        vm.beginEditing()
        h.recognizer.finish(.failure(VoiceProviderError.authError))
        await voiceTestYield()
        XCTAssertEqual(h.shown.map(\.logTag), ["transcribeFailed"])
    }

    func testASuccessWhileEditingReportsTheDrop() async {
        await h.handOff()
        vm.setTranscript("mine")
        vm.beginEditing()
        h.recognizer.finish(.success("late"))
        await voiceTestYield()
        XCTAssertEqual(h.shown.map(\.logTag), ["droppedWhileEditing"])
        XCTAssertEqual(vm.transcript, "mine")
    }

    // MARK: Fail-over and stickiness

    func testFailoverMovesOnAndTheWinnerGoesFirstNextTime() async {
        let calls = LockedCalls()
        h.routes = [
            h.route("a") { _ in calls.add("a"); throw VoiceProviderError.authError },
            h.route("b") { _ in calls.add("b"); return "hi" },
        ]
        vm.refreshInputProvider()
        await h.handOff()
        XCTAssertEqual(vm.transcript, "hi")
        XCTAssertNil(vm.transcribeError)
        await h.handOff()
        XCTAssertEqual(calls.all, ["a", "b", "b"])
    }

    func testAllRoutesUnbuildableIsNoUsableProvider() async {
        h.routes = [VoiceRecognizerRoute(id: "x", isSystem: false, model: nil) { nil }]
        vm.refreshInputProvider()
        await h.handOff()
        XCTAssertEqual(vm.lastFailure, .noUsableProvider)
        XCTAssertNotNil(vm.transcribeError)
    }

    func testAConsentRefusalCountsAsThatRouteFailing() async {
        h.routes = [
            h.route("a") { _ in throw AIDataSharingError.permissionRequired },
            h.route("b") { _ in "ok" },
        ]
        vm.refreshInputProvider()
        await h.handOff()
        XCTAssertEqual(vm.transcript, "ok")
    }

    func testStickyClearsWhenItLeavesTheCandidates() async {
        h.routes = [
            h.route("sys", system: true) { _ in throw VoiceProviderError.authError },
            h.route("cloud") { _ in "x" },
        ]
        vm.refreshInputProvider()
        await h.handOff()
        await h.startCapturing()
        XCTAssertEqual(h.engine.maxSegmentSeconds, 300, "sticky on the cloud route")
        vm.stopListening()
        h.routes = [h.route("sys", system: true) { _ in "x" }, h.route("other") { _ in "x" }]
        vm.refreshInputProvider()
        await h.startCapturing()
        XCTAssertEqual(h.engine.maxSegmentSeconds, 59, "the sticky route left, so the first candidate leads again")
    }

    func testTheLanguageIsFixedAtHandOff() async {
        vm.language = "es-MX"
        await h.handOff()
        vm.language = "en-US"
        h.recognizer.finish(.success("hola"))
        await voiceTestYield()
        XCTAssertEqual(h.recognizer.seenLanguages, ["es-MX"])
    }

    func testASuccessfulEmptyAttemptClearsTheOldError() async {
        h.recognizer.answer(.failure(VoiceProviderError.authError))
        await h.handOff()
        XCTAssertNotNil(vm.transcribeError)
        h.recognizer.answer(.success(""))
        await h.handOff()
        XCTAssertNil(vm.transcribeError)
    }

    // MARK: Caps

    private func assertSegmentCap(routes: [VoiceRecognizerRoute], expected: Double, line: UInt = #line) async {
        h.routes = routes
        vm.refreshInputProvider()
        await h.startCapturing()
        XCTAssertEqual(h.engine.maxSegmentSeconds, expected, line: line)
    }

    func testSystemCapIs59Seconds() async {
        await assertSegmentCap(routes: [], expected: 59)
    }

    func testCloudCapIs300SecondsAlsoForMeetings() async {
        vm.recordingSessionLimit = 7_200
        await assertSegmentCap(routes: [h.route("cloud") { _ in "x" }], expected: 300)
    }

    func testTheCapFollowsTheStickyRoute() async {
        h.routes = [
            h.route("cloud") { _ in throw VoiceProviderError.authError },
            h.route("sys", system: true) { _ in "ok" },
        ]
        vm.refreshInputProvider()
        await h.handOff()
        await h.startCapturing()
        XCTAssertEqual(h.engine.maxSegmentSeconds, 59)
    }

    // MARK: Timers

    func testIdleTimeoutStopsListeningAndReadsTheIntervalLive() async {
        vm.idlePauseInterval = 10
        await h.startCapturing()
        vm.idlePauseInterval = 100
        await h.clock.advance(10.5)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(vm.state, .waiting)
        XCTAssertFalse(h.capturing)
    }

    func testIdleTimerWaitsWhileSpeechIsActive() async {
        vm.idlePauseInterval = 10
        await h.startCapturing()
        h.engine.isSpeaking = true
        await h.clock.advance(11)
        XCTAssertTrue(h.engine.isRunning)
        h.engine.isSpeaking = false
        await h.clock.advance(11)
        XCTAssertFalse(h.engine.isRunning)
    }

    func testSessionLimitIsReadAtEachStart() async {
        vm.recordingSessionLimit = 20
        await h.startCapturing()
        vm.recordingSessionLimit = 500
        vm.idlePauseInterval = 1_000
        await h.clock.advance(21)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(h.engine.flushes, 1)
    }

    func testBackgroundStopsAfterFifteenSeconds() async {
        await h.startCapturing()
        vm.enteredBackground()
        await h.clock.advance(14)
        XCTAssertTrue(h.engine.isRunning)
        await h.clock.advance(2)
        XCTAssertFalse(h.engine.isRunning)
    }

    func testReturningToForegroundCancelsTheBackgroundStop() async {
        await h.startCapturing()
        vm.enteredBackground()
        vm.returnedToForeground()
        await h.clock.advance(16)
        XCTAssertTrue(h.engine.isRunning)
    }

    func testMeetingsKeepRecordingInBackground() async {
        vm.keepsRecordingInBackground = true
        vm.idlePauseInterval = 1_000
        await h.startCapturing()
        vm.enteredBackground()
        await h.clock.advance(16)
        XCTAssertTrue(h.engine.isRunning)
    }

    func testNoTimerFiresAfterStopping() async {
        await h.startCapturing()
        vm.stopListening()
        let flushes = h.engine.flushes
        await h.clock.advance(301, skippingQuietTime: true)
        XCTAssertEqual(h.engine.flushes, flushes)
    }

    // MARK: Start, stop, permissions

    func testCaptureAllowedFalseNeverStarts() async {
        vm.captureAllowed = { false }
        await h.startCapturing()
        XCTAssertEqual(h.engine.starts, 0)
        XCTAssertFalse(h.capturing)
    }

    func testStartingClearsErrorsButNotManualRetry() async {
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        h.recognizer.answer(.failure(offline))
        await h.clock.advance(6)
        XCTAssertTrue(vm.canManualRetry)
        await h.startCapturing()
        XCTAssertNil(vm.transcribeError)
        XCTAssertNil(vm.lastFailure)
        XCTAssertTrue(vm.canManualRetry)
    }

    func testAFailedStartReleasesTheAudioSessionAndTheFlag() async {
        h.engine.startError = StartFailed()
        await h.startCapturing()
        XCTAssertEqual(h.engine.stops, 1, "a part-way start must not leave the capture session held")
        XCTAssertFalse(h.capturing)
        XCTAssertEqual(vm.startError, "no input")
        XCTAssertEqual(vm.state, .waiting)
        XCTAssertEqual(vm.lastFailure?.logTag, "startFailed")
    }

    func testSpeechRefusalShowsForTheSystemRecognizerAndTheMicStillStarts() async {
        h.speechAnswer = false
        await h.startCapturing()
        XCTAssertEqual(h.shown.map(\.logTag), ["speechPermissionDenied"])
        XCTAssertTrue(h.engine.isRunning)
    }

    func testSpeechRefusalIsSilentForACloudRecognizer() async {
        h.routes = [h.route("cloud") { _ in "x" }]
        vm.refreshInputProvider()
        h.speechAnswer = false
        await h.startCapturing()
        XCTAssertTrue(h.shown.isEmpty)
    }

    func testDeniedMicrophoneNeverStarts() async {
        h.access = .denied
        await h.startCapturing()
        XCTAssertTrue(vm.permissionDenied)
        XCTAssertEqual(h.shown.map(\.logTag), ["micPermissionDenied"])
        XCTAssertEqual(h.engine.starts, 0)
    }

    func testRefusingThePromptSetsDenied() async {
        h.access = .undetermined
        h.micAnswer = false
        await h.startCapturing()
        XCTAssertTrue(vm.permissionDenied)
        XCTAssertEqual(h.engine.starts, 0)
        XCTAssertFalse(vm.isRequestingPermission)
    }

    func testStoppingDuringThePermissionPromptMeansTheMicNeverStarts() async {
        h.access = .undetermined
        h.holdMicRequest = true
        await h.startCapturing()
        XCTAssertTrue(vm.isRequestingPermission)
        vm.reset(clearTranscript: false)
        h.heldMicRequest?.resume(returning: true)
        await voiceTestYield()
        XCTAssertEqual(h.engine.starts, 0)
        XCTAssertFalse(h.capturing)
    }

    func testASecondTapDuringThePromptStartsOnce() async {
        h.access = .undetermined
        h.holdMicRequest = true
        await h.startCapturing()
        vm.handleMainButtonTap()
        h.heldMicRequest?.resume(returning: true)
        await voiceTestYield()
        XCTAssertEqual(h.engine.starts, 1)
    }

    func testFinishingFlushesPendingAudioBelowTheGate() async {
        await h.startCapturing()
        await h.handOff(seconds: 1, reason: .manualFlush)
        vm.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertEqual(h.recognizer.callCount, 1)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(vm.state, .waiting)
    }

    func testFinishingWithoutSpeechUsesTheRawFallbackAfterOneSecond() async {
        await h.startCapturing()
        h.engine.runningDuration = 1.5
        vm.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertEqual(h.engine.rawFlushes, 1)
    }

    func testADoubleTapOnFinishFlushesOnce() async {
        await h.startCapturing()
        vm.handleMainButtonTap()
        vm.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertEqual(h.engine.flushes, 1)
        XCTAssertEqual(h.engine.starts, 1)
    }

    func testResetBetweenFlushAndStopLeavesNothingBehind() async {
        await h.startCapturing()
        vm.handleMainButtonTap()
        vm.reset(clearTranscript: false)
        await h.handOff(reason: .manualFlush)
        await voiceTestYield()
        XCTAssertEqual(h.recognizer.callCount, 0)
        XCTAssertFalse(h.engine.isRunning)
    }

    func testALateSpeechStartAfterStoppingIsNotRecording() async {
        await h.startCapturing()
        vm.stopListening()
        vm.voiceActivityDidStart()
        XCTAssertEqual(vm.state, .waiting)
    }

    func testStoppingAnIdleViewModelLeavesAnotherPanelsCaptureFlag() async {
        h.capturing = true
        vm.stopListening()
        vm.reset(clearTranscript: false)
        XCTAssertTrue(h.capturing)
        XCTAssertEqual(h.engine.stops, 0, "and doesn't end a capture session it doesn't hold")
    }

    func testInterruptionKeepsPendingWordsAndStops() async {
        await h.startCapturing()
        await h.handOff(seconds: 1, reason: .manualFlush)
        h.engine.isRunning = false
        vm.voiceActivityInterrupted()
        XCTAssertEqual(vm.state, .waiting)
        XCTAssertFalse(h.capturing)
        await voiceTestYield()
        XCTAssertEqual(h.recognizer.callCount, 1)
    }

    func testAClosedViewModelStopsItsEngine() async {
        var viewModel: VoiceInputViewModel? = h.make()
        viewModel?.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertTrue(h.engine.isRunning)
        viewModel = nil
        await voiceTestYield()
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertFalse(h.capturing)
    }

    func testACountdownDoesNotOutliveItsViewModel() async {
        var viewModel: VoiceInputViewModel? = h.make()
        h.recognizer.answer(.failure(offline))
        viewModel?.voiceActivityDidEnd(audioData: VoiceHarness.wav(seconds: 3), reason: .maxLengthReached)
        await voiceTestYield()
        XCTAssertEqual(viewModel?.retryCountdown, 5)
        weak var weakViewModel = viewModel
        viewModel = nil
        await voiceTestYield()
        XCTAssertNil(weakViewModel)
        await h.clock.advance(6)
        XCTAssertEqual(h.recognizer.callCount, 1)
    }

    // MARK: Editing and learning

    func testEndingAnEditRecordsItOnceWithTheNormalizedLocale() {
        vm.language = "zh-CN"
        vm.setTranscript("before")
        vm.beginEditing()
        vm.setTranscript("after")
        vm.endEditing(resume: false)
        XCTAssertEqual(h.edits.count, 1)
        XCTAssertEqual(h.edits.first?.0, "before")
        XCTAssertEqual(h.edits.first?.1, "after")
        XCTAssertEqual(h.edits.first?.2, "zh")
        XCTAssertEqual(vm.state, .waiting)
    }

    func testAnUnchangedOrEmptiedEditRecordsNothing() {
        vm.setTranscript("same")
        vm.beginEditing()
        vm.endEditing(resume: false)
        vm.beginEditing()
        vm.setTranscript("")
        vm.endEditing(resume: false)
        XCTAssertTrue(h.edits.isEmpty)
    }

    func testResumeStartsCaptureImmediately() {
        vm.setTranscript("x")
        vm.beginEditing()
        vm.endEditing(resume: true)
        XCTAssertEqual(vm.state, .recording)
    }

    // MARK: Utterances

    func testUtterancesJoinWithASpaceAndEachFiresOnce() async {
        var sent: [String] = []
        vm.onTranscript = { sent.append($0) }
        h.recognizer.answer(.success("a"))
        await h.handOff()
        h.recognizer.answer(.success("b"))
        await h.handOff()
        XCTAssertEqual(vm.transcript, "a b")
        XCTAssertEqual(sent, ["a", "a b"])
        XCTAssertEqual(vm.finalUtteranceToken, 2)
    }

    func testIsTranscribingCoversTheTextBeingApplied() async {
        var whileApplying: Bool?
        vm.onTranscript = { [unowned self] _ in whileApplying = vm.isTranscribing }
        h.recognizer.answer(.success("a"))
        await h.handOff()
        XCTAssertEqual(whileApplying, true)
        XCTAssertFalse(vm.isTranscribing)
    }

    func testOneUtterancePerTap() async {
        await h.startCapturing()
        h.recognizer.answer(.success("done"))
        await h.handOff(reason: .silenceDetected)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(vm.state, .waiting)
    }

    func testAMaxLengthSegmentKeepsCapturing() async {
        await h.startCapturing()
        h.recognizer.answer(.success("part"))
        await h.handOff(reason: .maxLengthReached)
        XCTAssertTrue(h.engine.isRunning)
        XCTAssertEqual(vm.state, .recording)
    }

    // MARK: Panels

    func testAPanelTakingOverForgetsTheLastChatsAudio() async {
        let first = UUID()
        vm.panelAppeared(first)
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        vm.panelAppeared(UUID())
        await h.clock.advance(6)
        XCTAssertEqual(h.recognizer.callCount, 1, "must not land in the next chat's composer")
        XCTAssertFalse(vm.panelDisappeared(first), "the old panel no longer drives capture")
    }

    func testTheCurrentPanelLeaving() {
        let panel = UUID()
        vm.panelAppeared(panel)
        XCTAssertTrue(vm.panelDisappeared(panel))
    }

    // MARK: WAV

    func testMergeWorksOnDataSlices() throws {
        var buffer = Data(repeating: 9, count: 3)
        buffer.append(VoiceHarness.wav(seconds: 0.01))
        let slice = buffer.dropFirst(3)
        XCTAssertEqual(VoiceInputViewModel.wavDurationSeconds(slice), 0.01, accuracy: 0.0001)
        let merged = try XCTUnwrap(VoiceInputViewModel.mergeWavSegments([slice, slice]))
        XCTAssertEqual(VoiceInputViewModel.wavDurationSeconds(merged), 0.02, accuracy: 0.0001)
    }

    func testAHeaderWithoutAByteRateHasNoDuration() {
        XCTAssertEqual(VoiceInputViewModel.wavDurationSeconds(Data(count: 60)), 0)
    }

    func testSizeFieldsSaturate() {
        XCTAssertEqual(VoiceWavSegments.sizeField(Int(UInt32.max) + 10), UInt32.max)
        XCTAssertEqual(VoiceWavSegments.sizeField(12), 12)
    }

    func testWaveformHandlesUnalignedAndNonFiniteSamples() {
        var bytes = Data(count: 1)
        [Float.nan, 1, 1, 1].withUnsafeBufferPointer { bytes.append(Data(buffer: $0)) }
        let levels = VoiceWavSegments.waveformLevels(bytes.dropFirst())
        XCTAssertEqual(levels.count, 20)
        XCTAssertEqual(levels[0], 0.04)
        XCTAssertEqual(levels[1], 0.95)
    }

    // MARK: Review pass: quiet ends are events

    func testQuietEndsAreReportedEveryTime() async {
        let log = CaptureEventLog(vm)
        vm.conversationalCapture = true
        await h.startCapturing()
        vm.voiceActivityDidStart()
        vm.voiceActivityDidEnd(audioData: VoiceHarness.wav(seconds: 0.1), reason: .silenceDetected)
        XCTAssertEqual(log.events, [.endedWithoutUtterance(.discarded)], "a 0.1 s segment can't reach the toast, but it is reported")
        XCTAssertTrue(h.shown.isEmpty)

        h.recognizer.answer(.success(""))
        await h.startCapturing()
        await h.handOff(seconds: 1, reason: .silenceDetected)
        XCTAssertEqual(log.events.last, .endedWithoutUtterance(.noSpeech))

        await h.startCapturing()
        await h.clock.advance(31)
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(log.events.last, .endedWithoutUtterance(.idle))
    }

    func testStartRefusalsAndFailuresAreEventsEvenWhenNothingChanges() async {
        let log = CaptureEventLog(vm)
        h.access = .denied
        vm.handleMainButtonTap()
        vm.handleMainButtonTap()
        XCTAssertEqual(log.events, [.startRefused, .startRefused], "permissionDenied stayed true the second time")
        h.access = .granted
        h.engine.startError = StartFailed()
        await h.startCapturing()
        await h.startCapturing()
        XCTAssertEqual(log.events.suffix(2), [.startFailed, .startFailed], "the same startError twice")
        vm.captureAllowed = { false }
        vm.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertEqual(log.events.last, .startRefused)
    }

    func testInterruptionAndRecognitionFailuresAreEvents() async {
        let log = CaptureEventLog(vm)
        await h.startCapturing()
        vm.voiceActivityInterrupted()
        h.recognizer.answer(.failure(offline))
        await h.handOff()
        XCTAssertEqual(log.events, [.interrupted, .transcriptionFailed])
    }

    // MARK: Review pass: the interruption has its own status

    func testTheInterruptionReadsAsItself() async {
        await h.startCapturing()
        vm.voiceActivityInterrupted()
        XCTAssertTrue(vm.startErrorIsInterruption)
        let label = VoiceStatusText.label(.init(startError: vm.startError, interrupted: vm.startErrorIsInterruption))
        XCTAssertEqual(label, VoiceInputViewModel.interruptedMessage)
        XCTAssertFalse(label.hasPrefix(AppLocalized("Microphone didn't start: \("")")))
        h.engine.startError = StartFailed()
        await h.startCapturing()
        XCTAssertFalse(vm.startErrorIsInterruption)
    }

    // MARK: Review pass: finishing drains the flushed segment

    func testFinishingSendsTheFlushedSegmentAtOnceEvenBelowTheGate() async {
        await h.startCapturing()
        h.engine.flushedAudio = VoiceHarness.wav(seconds: 0.5)
        h.recognizer.answer(.success("short"))
        vm.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertEqual(h.engine.log.prefix(2), ["start", "flush"], "the flush comes before the mic stops")
        XCTAssertTrue(h.engine.log.contains("deliver"))
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertEqual(h.recognizer.callCount, 1, "sent at once, not after the 5 s force flush")
        XCTAssertEqual(vm.transcript, "short")
    }

    func testALateFinalSegmentAfterTheMicStoppedStillGoes() async {
        await h.startCapturing()
        h.recognizer.answer(.success("late"))
        vm.handleMainButtonTap()
        await voiceTestYield()
        XCTAssertFalse(h.engine.isRunning)
        vm.voiceActivityDidEnd(audioData: VoiceHarness.wav(seconds: 0.4), reason: .manualFlush)
        await voiceTestYield()
        XCTAssertEqual(h.recognizer.callCount, 1)
        XCTAssertEqual(vm.transcript, "late")
    }

    func testTheGraceEndsSoALaterShortSegmentIsGatedAgain() async {
        await h.startCapturing()
        vm.handleMainButtonTap()
        await voiceTestYield()
        await h.clock.advance(VoiceInputViewModel.finalSegmentGrace + 0.1)
        vm.voiceActivityDidEnd(audioData: VoiceHarness.wav(seconds: 0.4), reason: .manualFlush)
        await voiceTestYield()
        XCTAssertEqual(h.recognizer.callCount, 0)
    }

    // MARK: Review pass: plain dictation keeps its words

    func testFinishListeningKeepsWhatIsBeingTranscribed() async {
        await h.handOff()
        await h.startCapturing()
        vm.finishListening()
        await voiceTestYield()
        XCTAssertFalse(h.engine.isRunning)
        XCTAssertTrue(vm.isTranscribing)
        h.recognizer.finish(.success("kept"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "kept")
    }

    func testListeningAfterTranscriptionWaitsForTheWords() async {
        await h.handOff()
        vm.run(afterTranscription: .listen)
        await voiceTestYield()
        XCTAssertEqual(h.engine.starts, 0)
        XCTAssertEqual(vm.afterTranscription, .listen)
        h.recognizer.finish(.success("first"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "first")
        XCTAssertTrue(h.engine.isRunning)
        XCTAssertNil(vm.afterTranscription)
    }

    func testEditingAfterTranscriptionKeepsTheLastWords() async {
        await h.startCapturing()
        h.engine.flushedAudio = VoiceHarness.wav(seconds: 3)
        vm.run(afterTranscription: .edit)
        await voiceTestYield()
        XCTAssertFalse(vm.isEditingTranscript, "the editor waits for the words")
        XCTAssertEqual(h.recognizer.callCount, 1)
        h.recognizer.finish(.success("last words"))
        await voiceTestYield()
        XCTAssertEqual(vm.transcript, "last words")
        XCTAssertTrue(vm.isEditingTranscript)
        XCTAssertTrue(h.shown.isEmpty, "nothing dropped while editing")
    }

    func testAnActionWithNothingToWaitForRunsAfterTheGrace() async {
        await h.startCapturing()
        vm.run(afterTranscription: .edit)
        await voiceTestYield()
        XCTAssertFalse(vm.isEditingTranscript)
        await h.clock.advance(VoiceInputViewModel.finalSegmentGrace + 0.1)
        XCTAssertTrue(vm.isEditingTranscript)
    }

    func testCancellingTranscriptionDropsTheWaitingAction() async {
        await h.handOff()
        vm.run(afterTranscription: .listen)
        vm.cancelTranscription()
        await voiceTestYield()
        XCTAssertNil(vm.afterTranscription)
        XCTAssertEqual(h.engine.starts, 0)
    }

    // MARK: Review pass: the capture flag

    func testSpeechClaimsTheFlagItLaterClears() {
        XCTAssertFalse(h.capturing)
        vm.voiceActivityDidStart()
        XCTAssertTrue(h.capturing, "the flag it clears is one it set")
        vm.voiceActivityInterrupted()
        XCTAssertFalse(h.capturing)
    }

    // MARK: Review pass: providers are built when needed

    func testOnlyTheRouteThatAnswersIsBuilt() async {
        var builds: [String] = []
        let recognizer = h.recognizer
        func counted(_ id: String) -> VoiceRecognizerRoute {
            VoiceRecognizerRoute(id: id, isSystem: false, model: id) {
                builds.append(id)
                return { try await recognizer.transcribe($0) }
            }
        }
        h.routes = [counted("a"), counted("b")]
        vm.refreshInputProvider()
        h.recognizer.answer(.success("one"))
        await h.handOff()
        XCTAssertEqual(builds, ["a"])
        h.recognizer.answer(.failure(VoiceProviderError.authError))
        h.recognizer.answer(.success("two"))
        await h.handOff()
        XCTAssertEqual(builds, ["a", "a", "b"], "the next route is built only after the first one fails")
        XCTAssertEqual(vm.transcript, "one two")
    }
}

private final class LockedCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    var all: [String] { lock.withLock { calls } }
    func add(_ call: String) { lock.withLock { calls.append(call) } }
}

@MainActor
final class RecordingOutput: VoiceConversationOutput {
    var prepared = 0
    var mutes = 0
    func prepareForConversation() { prepared += 1 }
    func muteReplies() { mutes += 1 }
}
